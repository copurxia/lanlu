package lanlu.shared.utils

import std.convert.*
import std.time.*

/**
 * 任务时间戳解析工具。
 *
 * 背景（Cangjie 1.2.0 + 本仓驱动实测）：
 * - `DateTime.tryParse(s)` 只接受带时区偏移的 ISO 串，例如 `2026-12-06T08:28:30.123456+08:00`；
 * - `DateTime.parse(s, fmt)` 的小数秒占位符 `S` 最多 3 位，遇到 Postgres 的 6 位微秒会直接报错；
 * - 驱动 `normalizeTextValue`（packages/postgresql-driver/src/row.cj）会把 timestamp 列的
 *   首个空格替换为 `T`，因此应用实际拿到的是 `2026-12-06T08:28:30.564044`（**无时区偏移**），
 *   timestamptz 列则是 `2026-07-14T06:52:35.23705+08`。
 *
 * 直接对这些值调用 `DateTime.tryParse` **必然失败**，任何依赖它的「时长计算 / 年龄判断」
 * 都会静默退化成 0 或 false。本工具提供统一入口：
 * - 秒级基准用 `DateTime.parse` 解析；
 * - 小数秒单独按整数换算成毫秒，避免 `S` 位数限制，同时保留毫秒精度。
 */
public class TaskTimeUtils {
    private static let dbSecondFormat: String = "yyyy-MM-dd HH:mm:ss"

    /**
     * 解析 DB 时间戳文本为 DateTime（**秒级精度**），失败返回 None。
     * 需要毫秒精度请用 ageMillisSince。
     */
    public static func parseDbTimestamp(value: String): Option<DateTime> {
        let raw = value.trimAscii()
        if (raw.size == 0) {
            return Option<DateTime>.None
        }

        // 1) 已经是带时区偏移的 ISO（进程内 DateTime.now().toString() 写入的值）
        match (DateTime.tryParse(raw)) {
            case Some(parsed) => return Some(parsed)
            case None => ()
        }

        // 2) DB 文本：截掉小数秒与时区后缀，再把 T 还原成空格，按秒级格式解析（本地时区）
        var head = raw.split(".")[0].split("+")[0].split("Z")[0].trimAscii()
        let dateTimeParts = head.split("T")
        if (dateTimeParts.size == 2) {
            head = dateTimeParts[0] + " " + dateTimeParts[1]
        }
        try {
            return Some(DateTime.parse(head, dbSecondFormat))
        } catch (_: Exception) {
            return Option<DateTime>.None
        }
    }

    /**
     * 计算 DB 时间戳到现在的毫秒数（毫秒精度），无法解析时返回 None。
     */
    public static func ageMillisSince(value: String): Option<Int64> {
        let raw = value.trimAscii()
        if (raw.size == 0) {
            return Option<Int64>.None
        }

        // ISO 串本身带小数秒与偏移，tryParse 已是毫秒精度，无需再补偿
        match (DateTime.tryParse(raw)) {
            case Some(parsed) => return Some((DateTime.now() - parsed).toMilliseconds())
            case None => ()
        }

        match (parseDbTimestamp(raw)) {
            case Some(base) =>
                // base 只有秒级精度：扣掉被截掉的小数秒，还原真实起点
                return Some((DateTime.now() - base).toMilliseconds() - fractionMillis(raw))
            case None => return Option<Int64>.None
        }
    }

    /**
     * 把时间戳里的小数秒换算成毫秒（0~999）。
     * 纯整数运算，规避 DateTime 格式串 `S` 最多 3 位的限制。
     */
    private static func fractionMillis(raw: String): Int64 {
        let parts = raw.split(".")
        if (parts.size < 2) {
            return 0
        }
        let frac = parts[1].split("+")[0].split("Z")[0].split(" ")[0].trimAscii()
        if (frac.size == 0) {
            return 0
        }
        var value: Int64 = 0
        try {
            value = Int64.parse(frac)
        } catch (_: Exception) {
            return 0
        }
        // 位数多于 3：除掉多余的位；少于 3：补齐到毫秒
        var scale: Int64 = 1
        var digits = frac.size
        while (digits > 3) {
            scale *= 10
            digits -= 1
        }
        if (scale > 1) {
            return value / scale
        }
        var pad: Int64 = 1
        var shortDigits = frac.size
        while (shortDigits < 3) {
            pad *= 10
            shortDigits += 1
        }
        return value * pad
    }
}
