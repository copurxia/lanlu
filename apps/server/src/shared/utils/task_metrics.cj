package lanlu.shared.utils

import std.collection.*
import std.sync.*
import std.time.*
import stdx.encoding.json.stream.*

/**
 * 任务延迟直方图（毫秒）。
 *
 * 所有读写都由 TaskMetrics 的同一把互斥锁串行化，本类自身不加锁，
 * 因此只能在 TaskMetrics 的 synchronized 块内调用。
 */
public class TaskLatencyHistogram {
    private let bounds: Array<Int64>
    private let counts: Array<Int64>
    private var total: Int64 = 0
    private var sum: Int64 = 0
    private var maxValue: Int64 = 0

    public init(bounds: Array<Int64>) {
        this.bounds = bounds
        this.counts = Array<Int64>(bounds.size + 1, {_ => 0})
    }

    public func observe(valueMillis: Int64): Unit {
        var idx = 0
        while (idx < bounds.size && valueMillis > bounds[idx]) {
            idx += 1
        }
        counts[idx] = counts[idx] + 1
        total += 1
        sum += valueMillis
        if (valueMillis > maxValue) {
            maxValue = valueMillis
        }
    }

    public func count(): Int64 {
        return total
    }

    public func sumMillis(): Int64 {
        return sum
    }

    public func maxMillis(): Int64 {
        return maxValue
    }

    public func writeJson(w: JsonWriter): Unit {
        w.startObject()
        w.writeName("count").writeValue(total)
        w.writeName("sum_ms").writeValue(sum)
        w.writeName("max_ms").writeValue(maxValue)
        w.writeName("avg_ms").writeValue(if (total > 0) { sum / total } else { 0 })
        w.writeName("buckets")
        w.startObject()
        for (i in 0..bounds.size) {
            w.writeName("le_${bounds[i]}").writeValue(counts[i])
        }
        w.writeName("le_inf").writeValue(counts[bounds.size])
        w.endObject()
        w.endObject()
    }
}

/**
 * 调度器可观测性指标注册表。
 *
 * 设计约束：
 * - 纯观测：只做计数 / 计时 / 快照，不改变任何调度语义（不引入重试、租约、限流）。
 * - 线程安全：所有写入走同一把互斥锁。指标事件频率是「每次领取 / 每次任务终态 / 每次 IO 异常」，
 *   远低于任务日志写入量，不构成热点。
 * - 零外部依赖：不引入 prometheus / statsd，指标通过 JSON 端点与周期结构化日志暴露。
 *
 * 指标命名约定：`name{label=value}`，标签直接拼进 key，避免为观测引入新的数据结构。
 */
public class TaskMetrics {
    private static let mutex: Mutex = Mutex()
    private static let counters: HashMap<String, Int64> = HashMap<String, Int64>()
    private static let gauges: HashMap<String, Int64> = HashMap<String, Int64>()
    private static let histograms: HashMap<String, TaskLatencyHistogram> = HashMap<String, TaskLatencyHistogram>()
    private static let processStartedAtMs: Int64 = DateTime.now().toUnixTimeStamp().toMilliseconds()

    // 默认延迟分桶（毫秒）：覆盖 claim（毫秒级）到长任务（分钟级）
    private static let defaultBounds: Array<Int64> = [
        5, 20, 50, 100, 250, 500, 1000, 2500, 5000, 15000, 30000, 60000, 300000, 900000
    ]

    // 序列数上限：任务类型可能来自动态注册（插件 / wasm），为避免 key 无限增长，
    // 超过上限后新 key 直接丢弃并单独计数，已有 key 继续累加。
    private static let maxSeries: Int64 = 512
    private static var droppedSeries: Int64 = 0

    public static func nowMs(): Int64 {
        return DateTime.now().toUnixTimeStamp().toMilliseconds()
    }

    public static func uptimeMs(): Int64 {
        return nowMs() - processStartedAtMs
    }

    /**
     * 计数器自增。delta 允许为 0 或负数（用于抵消型统计），但常规调用保持默认 1。
     */
    public static func incCounter(name: String, delta!: Int64 = 1): Unit {
        if (name.size == 0) {
            return
        }
        synchronized(mutex) {
            if (!counters.contains(name)) {
                if (counters.size >= maxSeries) {
                    droppedSeries += 1
                    return
                }
            }
            counters[name] = (counters.get(name) ?? 0) + delta
        }
    }

    /**
     * 瞬时值（gauge）：最后一次写入覆盖前值。
     */
    public static func setGauge(name: String, value: Int64): Unit {
        if (name.size == 0) {
            return
        }
        synchronized(mutex) {
            if (!gauges.contains(name)) {
                if (gauges.size >= maxSeries) {
                    droppedSeries += 1
                    return
                }
            }
            gauges[name] = value
        }
    }

    /**
     * 观测一个毫秒级延迟样本。
     */
    public static func observe(name: String, valueMillis: Int64): Unit {
        if (name.size == 0) {
            return
        }
        synchronized(mutex) {
            if (!histograms.contains(name)) {
                if (histograms.size >= maxSeries) {
                    droppedSeries += 1
                    return
                }
            }
            getOrCreateHistogram(name).observe(valueMillis)
        }
    }

    /**
     * 观测从 start 到当前的耗时，避免调用方各自写 MonoTime 差值。
     */
    public static func observeSince(name: String, start: MonoTime): Unit {
        observe(name, (MonoTime.now() - start).toMilliseconds())
    }

    public static func counterValue(name: String): Int64 {
        synchronized(mutex) {
            return counters.get(name) ?? 0
        }
    }

    public static func gaugeValue(name: String): Int64 {
        synchronized(mutex) {
            return gauges.get(name) ?? 0
        }
    }

    public static func histogramCount(name: String): Int64 {
        synchronized(mutex) {
            match (histograms.get(name)) {
                case Some(h) => return h.count()
                case None => return 0
            }
        }
    }

    /**
     * 仅测试/诊断使用：清空全部指标。
     */
    public static func resetAll(): Unit {
        synchronized(mutex) {
            counters.clear()
            gauges.clear()
            histograms.clear()
            droppedSeries = 0
        }
    }

    /**
     * 把全部指标写成 JSON 对象（供 /api/admin/taskpool/metrics 使用）。
     */
    public static func writeJson(w: JsonWriter): Unit {
        synchronized(mutex) {
            w.startObject()
            w.writeName("uptime_ms").writeValue(uptimeMs())
            w.writeName("dropped_series").writeValue(droppedSeries)
            w.writeName("counters")
            w.startObject()
            for ((name, value) in counters) {
                w.writeName(name).writeValue(value)
            }
            w.endObject()
            w.writeName("gauges")
            w.startObject()
            for ((name, value) in gauges) {
                w.writeName(name).writeValue(value)
            }
            w.endObject()
            w.writeName("histograms")
            w.startObject()
            for ((name, hist) in histograms) {
                w.writeName(name)
                hist.writeJson(w)
            }
            w.endObject()
            w.endObject()
        }
    }

    /**
     * 单行摘要（供周期结构化日志使用）：gauge 在前，counter 在后。
     */
    public static func summaryLine(): String {
        synchronized(mutex) {
            var line = "dropped_series=${droppedSeries} "
            for ((name, value) in gauges) {
                line = line + "${name}=${value} "
            }
            for ((name, value) in counters) {
                line = line + "${name}=${value} "
            }
            for ((name, hist) in histograms) {
                line = line + "${name}.count=${hist.count()} ${name}.max_ms=${hist.maxMillis()} "
            }
            return line.trimAscii()
        }
    }

    private static func getOrCreateHistogram(name: String): TaskLatencyHistogram {
        match (histograms.get(name)) {
            case Some(hist) => return hist
            case None =>
                let hist = TaskLatencyHistogram(TaskMetrics.defaultBounds)
                histograms[name] = hist
                return hist
        }
    }
}
