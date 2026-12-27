package lanlu.contexts.task.application

import std.collection.*
import std.sync.*
import stdx.log.*
import lanlu.contexts.task.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.contexts.system.application.*
import lanlu.shared.utils.*

/**
 * Single owner of TaskPool scheduling state.
 *
 * 调度模型（Postgres 即队列，at-least-once + 幂等 + fencing）：
 * 1. 领取：一条 UPDATE ... FOR UPDATE SKIP LOCKED 把 pending 置为 running，同时写入
 *    lease_token/lease_owner/lease_expires_at 并自增 attempts。领取即持租约。
 * 2. 续租：独立心跳线程定期为「本进程仍持有」的任务续租。worker 线程可能被
 *    libvips/libarchive/ffmpeg 长时间阻塞，所以续租不能放在 worker 里。
 * 3. 回收：租约过期的 running 任务重新排队（attempts 已自增，耗尽后进死信），
 *    不再像旧实现那样「启动时把全部非终态任务判死」。
 * 4. 终态：worker 用 ThreadLocal 里的租约令牌做 fenced 写入，租约被回收后写入影响 0 行。
 * 5. 派发：事件驱动 + 空领取指数退避。旧实现「claim 空 → 立刻再 claim」的自旋闭环
 *    实测产生约 2.5k 次/秒数据库事务，这里用退避窗口彻底消除。
 * 6. 公平：按 task_type 限流（避免单一类型占满全局并发）+ 优先级老化（等待越久越优先）。
 */
public class TaskPoolCoordinator {
    /** 租约时长：必须明显大于心跳间隔，否则心跳抖动会误判租约过期。 */
    private static let leaseSeconds: Int64 = 120
    private static let heartbeatIntervalMillis: Int64 = 20000
    private static let leaseReconcileIntervalMillis: Int64 = 30000
    /** 空领取退避：200ms 起步，指数增长，封顶 5s。空闲时数据库压力从 2.5k tx/s 降到 <1 q/s。 */
    private static let emptyClaimBaseMillis: Int64 = 200
    private static let emptyClaimMaxMillis: Int64 = 5000
    /** 本进程仍持有但租约已过期：宽限这么久之后才强制回收（fencing 保证不会写坏状态）。 */
    private static let localExpiredGraceMillis: Int64 = 600000
    private static let reconcileBatchSize: Int32 = 200
    private static let maxClaimTypesPerCycle: Int64 = 6

    private let mailbox: TaskPoolMailbox

    private let lifecycleMutex: Mutex
    private var isRunning: Bool
    private var loopStarted: Bool
    private var shutdownRequested: Bool
    private var loopFuture: Option<Future<Unit>>
    private var heartbeatFuture: Option<Future<Unit>>
    private var heartbeatStopRequested: Bool
    private var wakeupScheduled: Bool
    private var wakeupTimer: Option<Timer>

    private var maxWorkers: Int32
    private var currentWorkers: Int32
    private var workerSeq: Int32
    private var activeWorkers: HashMap<Int64, Int32>
    private var activeTaskTypes: HashMap<Int64, String>
    private var lastLeaseReconcileAtMs: Int64
    private var emptyClaimStreak: Int64
    private var nextClaimAtMs: Int64
    private var expiredSeenAt: HashMap<Int64, Int64>

    private let registry: TaskRunnerRegistry
    private let pipeline: TaskExecutionPipeline
    private var executor: Option<TaskWorkerExecutor>

    public init() {
        mailbox = TaskPoolMailbox()

        lifecycleMutex = Mutex()
        isRunning = false
        loopStarted = false
        shutdownRequested = false
        loopFuture = Option<Future<Unit>>.None
        heartbeatFuture = Option<Future<Unit>>.None
        heartbeatStopRequested = false
        wakeupScheduled = false
        wakeupTimer = Option<Timer>.None

        maxWorkers = 2
        currentWorkers = 0
        workerSeq = 0
        activeWorkers = HashMap<Int64, Int32>()
        activeTaskTypes = HashMap<Int64, String>()
        lastLeaseReconcileAtMs = 0
        emptyClaimStreak = 0
        nextClaimAtMs = 0
        expiredSeenAt = HashMap<Int64, Int64>()

        registry = TaskRunnerRegistry()
        pipeline = TaskExecutionPipeline(registry)
        executor = Option<TaskWorkerExecutor>.None
        executor = Some(TaskWorkerExecutor(
            pipeline,
            { result: TaskWorkerResult => this.enqueue(TaskPoolEvent.WorkerFinished(result.taskId, result.workerId)) },
            { => this.enqueue(TaskPoolEvent.TaskAvailable) },
            { => this.enqueue(TaskPoolEvent.TaskAvailable) }
        ))
        loadMaxWorkersConfig()
    }

    public func start(): Bool {
        let shouldStartLoop = synchronized(lifecycleMutex) {
            if (isRunning) {
                false
            } else {
                isRunning = true
                shutdownRequested = false
                heartbeatStopRequested = false
                let shouldStart = !loopStarted
                if (shouldStart) {
                    loopStarted = true
                }
                shouldStart
            }
        }

        if (shouldStartLoop) {
            let future = spawn {
                runEventLoop()
            }
            let heartbeat = spawn {
                runHeartbeatLoop()
            }
            synchronized(lifecycleMutex) {
                loopFuture = Some(future)
                heartbeatFuture = Some(heartbeat)
            }
        }

        let logger = getLogger("taskpool")
        logger.info(
            "TaskPool starting",
            ("max_workers", maxWorkers.toString()),
            ("lease_seconds", TaskPoolCoordinator.leaseSeconds.toString()),
            ("heartbeat_interval_ms", TaskPoolCoordinator.heartbeatIntervalMillis.toString())
        )
        TaskMetrics.setGauge("taskpool_max_workers", Int64(maxWorkers))
        enqueue(TaskPoolEvent.Start)
        return true
    }

    public func stop(): Unit {
        let shouldStop = synchronized(lifecycleMutex) {
            if (!isRunning) {
                false
            } else {
                isRunning = false
                heartbeatStopRequested = true
                true
            }
        }
        if (!shouldStop) {
            return
        }
        synchronized(lifecycleMutex) {
            match (wakeupTimer) {
                case Some(timer) =>
                    timer.cancel()
                    wakeupTimer = Option<Timer>.None
                case None => ()
            }
            wakeupScheduled = false
        }
        enqueue(TaskPoolEvent.Shutdown)
    }

    public func isServiceRunning(): Bool {
        return synchronized(lifecycleMutex) {
            isRunning
        }
    }

    public func isCoordinatorLoopAlive(): Bool {
        let futureOpt = synchronized(lifecycleMutex) {
            loopFuture
        }
        match (futureOpt) {
            case Some(future) =>
                try {
                    match (future.tryGet()) {
                        case Some(_) => return false
                        case None => return true
                    }
                } catch (_: Exception) {
                    return false
                }
            case None => return false
        }
    }

    public func notifyTaskAvailable(): Unit {
        if (!isServiceRunning()) {
            return
        }
        enqueue(TaskPoolEvent.TaskAvailable)
    }

    public func safetyTick(): Unit {
        if (!isServiceRunning()) {
            return
        }
        enqueue(TaskPoolEvent.SafetyTick)
    }

    public func reloadMaxWorkersConfig(): Unit {
        if (!isServiceRunning()) {
            loadMaxWorkersConfig()
            return
        }
        enqueue(TaskPoolEvent.ReloadMaxWorkersConfig)
    }

    public func supportedTaskTypes(): Array<String> {
        return registry.supportedTaskTypes()
    }

    private func enqueue(event: TaskPoolEvent): Unit {
        mailbox.put(event)
    }

    private func runEventLoop(): Unit {
        while (true) {
            let shouldContinue = handleEvent(mailbox.take())
            if (!shouldContinue) {
                markLoopStopped()
                return
            }
        }
    }

    private func markLoopStopped(): Unit {
        synchronized(lifecycleMutex) {
            loopStarted = false
            loopFuture = Option<Future<Unit>>.None
        }
        TaskMetrics.setGauge("taskpool_event_loop_alive", 0)
        TaskMetrics.setGauge("taskpool_claim_in_progress", 0)
        TaskMetrics.incCounter("taskpool_event_loop_stopped_total")
    }

    private func handleEvent(event: TaskPoolEvent): Bool {
        // 观测：事件循环心跳 + 事件分布。isCoordinatorLoopAlive() 至今没有任何调用方，
        // 这里的心跳 gauge 是判断「事件循环卡死」与「没有事件可处理」的唯一在线信号。
        TaskMetrics.setGauge("taskpool_event_loop_alive", 1)
        TaskMetrics.setGauge("taskpool_event_loop_last_tick_ms", TaskMetrics.nowMs())
        TaskMetrics.incCounter("taskpool_event_total{event=${eventName(event)}}")
        match (event) {
            case Start =>
                // 启动不再把非终态任务整队判死：上一进程遗留的 running 任务会在租约过期后
                // 被回收器重新排队，pending 任务原样保留。
                reconcileExpiredLeases()
                dispatchUntilFull()
                return true
            case TaskAvailable =>
                dispatchUntilFull()
                return true
            case SafetyTick =>
                reconcileExpiredLeases()
                dispatchUntilFull()
                return true
            case ClaimCompleted(tasks) =>
                // 兼容旧事件：当前实现改为同步领取，不再产生该事件。
                startClaimedTasks(tasks)
                if (shutdownRequested && currentWorkers == 0) {
                    return false
                }
                return true
            case WorkerFinished(taskId, workerId) =>
                handleWorkerFinished(taskId, workerId)
                if (shutdownRequested && currentWorkers == 0) {
                    getLogger("taskpool").debug("TaskPool coordinator stopped after workers drained")
                    return false
                }
                dispatchUntilFull()
                return true
            case ReloadMaxWorkersConfig =>
                reloadMaxWorkersConfigNow()
                dispatchUntilFull()
                return true
            case ReconcileRequested =>
                reconcileExpiredLeases()
                dispatchUntilFull()
                return true
            case Shutdown =>
                shutdownRequested = true
                if (currentWorkers == 0) {
                    getLogger("taskpool").debug("TaskPool coordinator stopped")
                    return false
                }
                getLogger("taskpool").debug(
                    "TaskPool coordinator waiting for workers before stop",
                    ("current_workers", currentWorkers.toString())
                )
                return true
        }
    }

    private func loadMaxWorkersConfig(): Unit {
        let workersInt = SystemSettingsService.getInt("MAX_CONCURRENT_JOBS")
        maxWorkers = if (workersInt > 0) {
            workersInt
        } else {
            2
        }
        if (maxWorkers < 1) {
            maxWorkers = 1
        }
        TaskMetrics.setGauge("taskpool_max_workers", Int64(maxWorkers))
    }

    /**
     * 单类型并发上限：只有一种类型在跑时不限制（避免白白浪费槽位），
     * 多种类型并存时默认每种最多占 60% 并发，可用 MAX_CONCURRENT_JOBS_PER_TYPE 覆盖。
     */
    private func loadPerTypeCap(): Int32 {
        let configured = SystemSettingsService.getInt("MAX_CONCURRENT_JOBS_PER_TYPE")
        if (configured > 0) {
            return configured
        }
        let share = (maxWorkers * 6 + 9) / 10
        return if (share < 1) { 1 } else { share }
    }

    private func eventName(event: TaskPoolEvent): String {
        match (event) {
            case Start => return "start"
            case TaskAvailable => return "task_available"
            case SafetyTick => return "safety_tick"
            case ClaimCompleted(_) => return "claim_completed"
            case WorkerFinished(_, _) => return "worker_finished"
            case ReloadMaxWorkersConfig => return "reload_max_workers"
            case ReconcileRequested => return "reconcile_requested"
            case Shutdown => return "shutdown"
        }
    }

    private func reloadMaxWorkersConfigNow(): Unit {
        let logger = getLogger("taskpool")
        let oldMaxWorkers = maxWorkers
        loadMaxWorkersConfig()
        logger.debug(
            "TaskPool config reloaded",
            ("old_max_workers", oldMaxWorkers.toString()),
            ("new_max_workers", maxWorkers.toString())
        )
    }

    /**
     * 派发主循环：把空槽位填满，直到没有可领的任务或进入退避窗口。
     *
     * 关键点：领取是同步的（旧实现 spawn 出去再靠 ClaimCompleted 事件回调，
     * 空领取时又立刻触发下一轮领取，形成无退避自旋）。这里空领取后进入退避窗口，
     * 窗口内不再发任何领取查询，只由定时唤醒或新事件重新驱动。
     */
    private func dispatchUntilFull(): Unit {
        if (!isServiceRunning()) {
            TaskMetrics.incCounter("taskpool_dispatch_total{result=not_running}")
            return
        }

        while (true) {
            let available = maxWorkers - currentWorkers
            if (available <= 0) {
                TaskMetrics.incCounter("taskpool_dispatch_total{result=saturated}")
                return
            }

            let nowMs = TaskMetrics.nowMs()
            if (nowMs < nextClaimAtMs) {
                TaskMetrics.incCounter("taskpool_dispatch_total{result=backoff}")
                scheduleWakeup(nextClaimAtMs - nowMs)
                return
            }

            TaskMetrics.setGauge("taskpool_claim_in_progress", 1)
            let claimed = claimTasks(available)
            TaskMetrics.setGauge("taskpool_claim_in_progress", 0)

            if (claimed.size == 0) {
                emptyClaimStreak += 1
                let shift = if (emptyClaimStreak > 6) { 5 } else { emptyClaimStreak - 1 }
                var delay = emptyClaimBaseMillis
                var i = 0
                while (i < shift) {
                    delay = delay * 2
                    i += 1
                }
                if (delay > emptyClaimMaxMillis) {
                    delay = emptyClaimMaxMillis
                }
                nextClaimAtMs = TaskMetrics.nowMs() + delay
                TaskMetrics.setGauge("taskpool_empty_claim_streak", emptyClaimStreak)
                TaskMetrics.setGauge("taskpool_next_claim_delay_ms", delay)
                TaskMetrics.incCounter("taskpool_dispatch_total{result=empty_backoff}")
                scheduleWakeup(delay)
                return
            }

            emptyClaimStreak = 0
            nextClaimAtMs = 0
            TaskMetrics.setGauge("taskpool_empty_claim_streak", 0)
            TaskMetrics.setGauge("taskpool_next_claim_delay_ms", 0)
            startClaimedTasks(claimed)
        }
    }

    /**
     * 延迟唤醒：退避窗口结束后重新驱动一次派发。
     * 同一时刻只允许一个唤醒定时器在排队；使用 std.sync.Timer 避免每次退避都 spawn 一个
     * sleep 满时长的 cjthread，并在停止时取消未触发的 Timer。
     */
    private func scheduleWakeup(delayMs: Int64): Unit {
        let waitMs = if (delayMs < 10) { 10 } else { delayMs }
        let shouldSchedule = synchronized(lifecycleMutex) {
            if (!isRunning || wakeupScheduled) {
                false
            } else {
                wakeupScheduled = true
                true
            }
        }
        if (!shouldSchedule) {
            return
        }
        let timer = Timer.once(Duration.millisecond * waitMs, {
            =>
            synchronized(lifecycleMutex) {
                wakeupScheduled = false
                wakeupTimer = Option<Timer>.None
            }
            this.enqueue(TaskPoolEvent.TaskAvailable)
        })
        synchronized(lifecycleMutex) {
            if (wakeupScheduled) {
                wakeupTimer = Some(timer)
            } else {
                // Timer 在登记前已触发（极小概率），无需再保留句柄。
                timer.cancel()
            }
        }
    }

    /**
     * 按类型限流地领取任务。
     *
     * 先用一条只读聚合查询拿到「现在有哪些类型可领、各有多少」，
     * 再按类型并发上限分配槽位。若所有类型都已饱和或队列为空，直接返回空列表，
     * 连一次写事务都不发 —— 这是消除空转的关键。
     */
    private func claimTasks(available: Int32): ArrayList<TaskData> {
        let logger = getLogger("taskpool")
        var claimed = ArrayList<TaskData>()

        let counts = TaskDao.getClaimableTypeCounts()
        if (counts.size == 0) {
            TaskMetrics.incCounter("taskpool_claim_plan_total{result=no_claimable}")
            return claimed
        }

        // 只有「当前确实有多个类型在跑」时才启用按类型限流。
        // 若只看「有多少类型可领」，一个跑得飞快、瞬间完成的类型也会把慢类型压到 60% 并发，
        // 白白浪费槽位（实测排队 1701ms vs 执行 193ms，槽位是最稀缺资源）。
        var activeByType = HashMap<String, Int32>()
        for ((taskId, _) in activeWorkers) {
            let taskType = activeTaskTypes.get(taskId) ?? ""
            if (taskType.size > 0) {
                activeByType[taskType] = (activeByType.get(taskType) ?? 0) + 1
            }
        }

        var perTypeCap = maxWorkers
        if (activeByType.size >= 2) {
            perTypeCap = loadPerTypeCap()
            if (perTypeCap > maxWorkers) {
                perTypeCap = maxWorkers
            }
            if (perTypeCap < 1) {
                perTypeCap = 1
            }
        }
        TaskMetrics.setGauge("taskpool_per_type_cap", Int64(perTypeCap))

        var plan = ArrayList<(String, Int32)>()
        var remaining = available
        var plannedTypes: Int64 = 0
        for ((taskType, claimable) in counts) {
            if (remaining <= 0 || plannedTypes >= TaskPoolCoordinator.maxClaimTypesPerCycle) {
                break
            }
            if (claimable <= 0 || taskType.size == 0) {
                continue
            }
            let active = activeByType.get(taskType) ?? 0
            let room = perTypeCap - active
            if (room <= 0) {
                TaskMetrics.incCounter("taskpool_claim_plan_total{result=type_saturated,type=${taskType}}")
                continue
            }
            var take = room
            if (take > Int32(claimable)) {
                take = Int32(claimable)
            }
            if (take > remaining) {
                take = remaining
            }
            if (take <= 0) {
                continue
            }
            plan.add((taskType, take))
            remaining -= take
            plannedTypes += 1
        }

        // 只有一种类型可领时，把剩余槽位全部给它，避免限流把并发白白浪费掉。
        if (remaining > 0 && counts.size == 1) {
            let taskType = counts[0][0]
            let claimable = counts[0][1]
            var already: Int32 = 0
            var foundIdx: Int64 = -1
            var idx: Int64 = 0
            for ((plannedType, plannedCount) in plan) {
                if (plannedType == taskType) {
                    already = plannedCount
                    foundIdx = idx
                }
                idx += 1
            }
            var extra = remaining
            let headroom = Int32(claimable) - already
            if (extra > headroom) {
                extra = headroom
            }
            if (extra > 0) {
                if (foundIdx >= 0) {
                    plan[foundIdx] = (taskType, already + extra)
                } else {
                    plan.add((taskType, extra))
                }
                remaining -= extra
            }
        }

        if (plan.size == 0) {
            TaskMetrics.incCounter("taskpool_claim_plan_total{result=all_types_saturated}")
            return claimed
        }
        TaskMetrics.incCounter("taskpool_claim_plan_total{result=planned}")

        for ((taskType, take) in plan) {
            let tasks = TaskDao.claimPendingTasksWithLease(
                take,
                taskType,
                TaskLeaseRegistry.ownerId(),
                TaskPoolCoordinator.leaseSeconds
            )
            for (task in tasks) {
                claimed.add(task)
            }
            if (tasks.size == 0) {
                logger.debug("按类型领取为空", ("task_type", taskType), ("limit", take.toString()))
            }
        }
        return claimed
    }

    private func startClaimedTasks(tasks: ArrayList<TaskData>): Unit {
        if (tasks.size == 0) {
            TaskMetrics.setGauge("taskpool_current_workers", Int64(currentWorkers))
            TaskMetrics.setGauge("taskpool_active_workers", Int64(activeWorkers.size))
            return
        }
        let logger = getLogger("taskpool")
        let workerExecutor = match (executor) {
            case Some(e) => e
            case None => return
        }

        for (task in tasks) {
            observeQueueWait(task)
            if (activeWorkers.contains(task.id)) {
                // 本进程已有该任务的 worker 在跑：归还刚领到的租约，
                // 否则这一行会带着新租约却无人执行，只能等租约过期才被回收。
                logger.error(
                    "double-claim detected: task already has an active worker, releasing claim",
                    ("task_id", task.id.toString()),
                    ("task_type", task.taskType)
                )
                TaskMetrics.incCounter("taskpool_dispatch_total{result=double_claim}")
                let _ = TaskDao.releaseClaim(task.id, task.leaseToken, 30, "重复领取，已归还等待重新调度")
                continue
            }
            currentWorkers += 1
            let workerId = workerSeq
            workerSeq += 1
            activeWorkers[task.id] = workerId
            activeTaskTypes[task.id] = task.taskType
            workerExecutor.start(task, workerId)
            TaskMetrics.incCounter("taskpool_dispatch_total{result=started}")
        }
        TaskMetrics.setGauge("taskpool_current_workers", Int64(currentWorkers))
        TaskMetrics.setGauge("taskpool_active_workers", Int64(activeWorkers.size))
    }

    /**
     * 观测任务从创建到被领取的排队时长（created_at → claim）。
     * 用来区分「任务跑得慢」和「任务排得久」这两类完全不同的瓶颈。
     */
    private func observeQueueWait(task: TaskData): Unit {
        if (task.createdAt.trimAscii().size == 0) {
            return
        }
        match (TaskTimeUtils.ageMillisSince(task.createdAt)) {
            case Some(waitMs) =>
                if (waitMs >= 0) {
                    let taskType = if (task.taskType.trimAscii().size > 0) { task.taskType } else { "unknown" }
                    TaskMetrics.observe("task_queue_wait_ms{type=${taskType}}", waitMs)
                }
            case None =>
                TaskMetrics.incCounter("task_timestamp_parse_failed_total{site=queue_wait}")
        }
    }

    private func handleWorkerFinished(taskId: Int64, workerId: Int32): Unit {
        let logger = getLogger("taskpool")
        if (taskId <= 0) {
            logger.warn("TaskPool worker finished with invalid task id", ("worker", workerId.toString()))
            TaskMetrics.incCounter("taskpool_worker_finished_total{result=invalid_task_id}")
            return
        }

        match (activeWorkers.get(taskId)) {
            case Some(activeWorkerId) =>
                if (activeWorkerId != workerId) {
                    logger.warn(
                        "Ignore stale TaskPool worker completion",
                        ("worker", workerId.toString()),
                        ("active_worker", activeWorkerId.toString()),
                        ("task_id", taskId.toString())
                    )
                    TaskMetrics.incCounter("taskpool_worker_finished_total{result=stale}")
                    return
                }
                let _ = activeWorkers.remove(taskId)
                let _ = activeTaskTypes.remove(taskId)
            case None =>
                logger.warn(
                    "Ignore duplicate or unknown TaskPool worker completion",
                    ("worker", workerId.toString()),
                    ("task_id", taskId.toString()),
                    ("current_workers", currentWorkers.toString())
                )
                TaskMetrics.incCounter("taskpool_worker_finished_total{result=unknown_task}")
                return
        }

        if (currentWorkers > 0) {
            currentWorkers -= 1
        } else {
            logger.warn(
                "TaskPool worker accounting underflow avoided",
                ("worker", workerId.toString()),
                ("task_id", taskId.toString())
            )
            TaskMetrics.incCounter("taskpool_worker_finished_total{result=accounting_underflow}")
        }
        TaskMetrics.incCounter("taskpool_worker_finished_total{result=released}")
        TaskMetrics.setGauge("taskpool_current_workers", Int64(currentWorkers))
        TaskMetrics.setGauge("taskpool_active_workers", Int64(activeWorkers.size))
        // 释放该任务常驻的 TaskIO 日志句柄，避免 fd 长期占用
        TaskIO.closeHandle(taskId)
        logger.debug(
            "TaskPool worker released",
            ("worker", workerId.toString()),
            ("task_id", taskId.toString()),
            ("current_workers", currentWorkers.toString())
        )
    }

    /**
     * 心跳线程：为本进程仍持有的全部租约续租。
     *
     * 必须独立于 worker 线程：runner 会在 libvips / libarchive / ffmpeg 里阻塞数十秒甚至数分钟，
     * 把续租放在 worker 里等于没有续租。续租影响 0 行说明租约已被回收，
     * 立即打上「租约丢失」标记，让 worker 在检查点放弃并让终态写入被 fencing 拒绝。
     */
    private func runHeartbeatLoop(): Unit {
        let logger = getLogger("taskpool")
        while (true) {
            sleep(Duration.millisecond * TaskPoolCoordinator.heartbeatIntervalMillis)
            let shouldContinue = synchronized(lifecycleMutex) {
                isRunning && !heartbeatStopRequested
            }
            if (!shouldContinue) {
                break
            }
            let snapshot = TaskLeaseRegistry.activeSnapshot()
            TaskMetrics.setGauge("taskpool_lease_active", snapshot.size)
            if (snapshot.size == 0) {
                continue
            }
            TaskMetrics.incCounter("taskpool_heartbeat_run_total")
            for ((taskId, token) in snapshot) {
                let ok = TaskDao.heartbeatLease(taskId, token, TaskPoolCoordinator.leaseSeconds)
                if (!ok) {
                    TaskLeaseRegistry.markLeaseLost(taskId)
                    logger.warn(
                        "租约续租失败，任务可能已被回收或重新排队",
                        ("task_id", taskId.toString())
                    )
                }
            }
        }
        logger.debug("TaskPool heartbeat loop stopped")
    }

    /**
     * 租约回收器：把租约过期的 running 任务重新排队，次数耗尽后转死信。
     *
     * 与旧实现的本质区别：
     * - 判据是数据库里的 lease_expires_at（由心跳续租维持），不再依赖必然失败的
     *   DateTime.tryParse(时间戳)，因此真正生效；
     * - 动作是重新排队而不是判死，任务不会因为一次进程抖动就永久失败；
     * - 本进程仍持有该任务（心跳线程可能卡住）时先宽限，宽限期满才强制回收，
     *   回收后旧 worker 的终态写入会被 fencing 拒绝，不会写坏状态。
     */
    private func reconcileExpiredLeases(): Unit {
        let logger = getLogger("taskpool")
        if (!shouldRunLeaseReconcile()) {
            return
        }
        TaskMetrics.setGauge("taskpool_lease_reconcile_last_ms", TaskMetrics.nowMs())
        TaskMetrics.incCounter("taskpool_lease_reconcile_run_total")

        let expired = TaskDao.getExpiredLeaseTasks(TaskPoolCoordinator.reconcileBatchSize)
        TaskMetrics.incCounter("taskpool_lease_expired_scanned_total", delta: expired.size)
        if (expired.size == 0) {
            pruneExpiredSeen(ArrayList<Int64>())
            return
        }

        let nowMs = TaskMetrics.nowMs()
        var seenNow = ArrayList<Int64>()
        for (task in expired) {
            if (task.id <= 0) {
                continue
            }
            seenNow.add(task.id)
            let taskType = if (task.taskType.trimAscii().size > 0) { task.taskType } else { "unknown" }
            let locallyActive = activeWorkers.contains(task.id) || TaskLeaseRegistry.isActiveLocally(task.id)
            if (locallyActive) {
                let firstSeen = expiredSeenAt.get(task.id) ?? nowMs
                if (!expiredSeenAt.contains(task.id)) {
                    expiredSeenAt[task.id] = firstSeen
                }
                if ((nowMs - firstSeen) < TaskPoolCoordinator.localExpiredGraceMillis) {
                    TaskMetrics.incCounter("taskpool_lease_reconcile_total{result=skipped_local_active}")
                    logger.warn(
                        "本进程仍持有该任务但租约已过期（心跳可能异常），宽限期内不回收",
                        ("task_id", task.id.toString()),
                        ("task_type", taskType),
                        ("lease_expires_at", task.leaseExpiresAt)
                    )
                    continue
                }
                logger.error(
                    "本进程任务租约长时间过期，强制重新排队（旧 worker 的终态写入将被 fencing 拒绝）",
                    ("task_id", task.id.toString()),
                    ("task_type", taskType),
                    ("expired_for_ms", (nowMs - firstSeen).toString())
                )
                TaskLeaseRegistry.markLeaseLost(task.id)
            }

            let attempts = if (task.attempts > 0) { task.attempts } else { 1 }
            let maxAttempts = if (task.maxAttempts > 0) { task.maxAttempts } else { TaskRetryPolicy.defaultMaxAttempts() }
            var handled = false
            if (attempts >= maxAttempts) {
                let message = TaskRetryPolicy.deadMessage("lease_expired", attempts, maxAttempts)
                handled = TaskDao.deadLetterExpiredLease(task.id, message, task.lastError, "lease_expired")
                if (handled) {
                    TaskMetrics.incCounter("taskpool_lease_reconcile_total{result=dead_letter}")
                    TaskMetrics.incCounter("task_dead_letter_total{reason=lease_expired,type=${taskType}}")
                    TaskIO.appendLog(task.id, "ERROR: 租约过期且重试次数耗尽，已转入死信")
                    logger.error(
                        "租约过期任务转入死信",
                        ("task_id", task.id.toString()),
                        ("task_type", taskType),
                        ("attempts", attempts.toString()),
                        ("max_attempts", maxAttempts.toString())
                    )
                }
            } else {
                let delay = TaskRetryPolicy.backoffSeconds(attempts)
                let message = TaskRetryPolicy.retryMessage("lease_expired", attempts, maxAttempts, delay)
                handled = TaskDao.requeueExpiredLease(task.id, message, delay)
                if (handled) {
                    TaskMetrics.incCounter("taskpool_lease_reconcile_total{result=requeued}")
                    TaskMetrics.incCounter("task_retry_total{reason=lease_expired,type=${taskType}}")
                    TaskIO.appendLog(task.id, "WARN: 租约过期（worker 失联），已重新排队等待重试")
                    logger.warn(
                        "租约过期任务已重新排队",
                        ("task_id", task.id.toString()),
                        ("task_type", taskType),
                        ("attempts", attempts.toString()),
                        ("max_attempts", maxAttempts.toString()),
                        ("delay_seconds", delay.toString())
                    )
                }
            }

            if (handled) {
                let _ = expiredSeenAt.remove(task.id)
                if (!locallyActive) {
                    triggerDependentTasksIfTerminal(task.id)
                }
            } else {
                TaskMetrics.incCounter("taskpool_lease_reconcile_total{result=write_failed}")
            }
        }
        pruneExpiredSeen(seenNow)
    }

    /**
     * 清理已经不再过期的观测记录，避免 expiredSeenAt 无限增长。
     */
    private func pruneExpiredSeen(seenNow: ArrayList<Int64>): Unit {
        if (expiredSeenAt.size == 0) {
            return
        }
        var keep = HashSet<Int64>()
        for (taskId in seenNow) {
            keep.add(taskId)
        }
        var stale = ArrayList<Int64>()
        for ((taskId, _) in expiredSeenAt) {
            if (!keep.contains(taskId)) {
                stale.add(taskId)
            }
        }
        for (taskId in stale) {
            let _ = expiredSeenAt.remove(taskId)
        }
    }

    /**
     * 死信是终态，需要让等待它的依赖任务继续流转；重新排队不是终态，不能激活依赖。
     */
    private func triggerDependentTasksIfTerminal(taskId: Int64): Unit {
        let latest = TaskDao.getTaskDataById(taskId)
        if (latest.id == 0 || !TaskStatus.fromDb(latest.status).isTerminal()) {
            return
        }
        triggerDependentTasks(taskId)
    }

    private func triggerDependentTasks(completedTaskId: Int64): Unit {
        let logger = getLogger("taskpool")
        let completedTask = TaskDao.getTaskDataById(completedTaskId)
        if (completedTask.id == 0) {
            return
        }

        let waitingTasks = TaskDao.getTasksWaitingFor(completedTaskId)
        if (waitingTasks.size == 0) {
            return
        }

        logger.debug(
            "触发依赖任务",
            ("completed_id", completedTaskId.toString()),
            ("waiting_count", waitingTasks.size.toString())
        )

        for (waitingTask in waitingTasks) {
            TaskDao.activateWaitingTask(waitingTask.id)
            logger.debug(
                "激活等待任务",
                ("id", waitingTask.id.toString()),
                ("wait_for_status", completedTask.status)
            )
        }
        enqueue(TaskPoolEvent.TaskAvailable)
    }

    private func shouldRunLeaseReconcile(): Bool {
        let nowMs = TaskMetrics.nowMs()
        if ((nowMs - lastLeaseReconcileAtMs) < TaskPoolCoordinator.leaseReconcileIntervalMillis) {
            return false
        }
        lastLeaseReconcileAtMs = nowMs
        return true
    }
}
