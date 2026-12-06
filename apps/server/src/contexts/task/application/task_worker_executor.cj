package lanlu.contexts.task.application

import lanlu.contexts.task.*
import lanlu.contexts.task.domain.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.contexts.system.application.*
import lanlu.infrastructure.kv.*
import lanlu.shared.utils.*
import std.time.*

/**
 * Owns worker spawning and per-worker lifecycle.
 */
public class TaskWorkerExecutor {
    private let pipeline: TaskExecutionPipeline
    private let onComplete: TaskWorkerCompletion
    private let notifyTaskAvailable: TaskNotifier
    private let requestDispatch: TaskNotifier

    public init(
        pipeline: TaskExecutionPipeline,
        onComplete: TaskWorkerCompletion,
        notifyTaskAvailable: TaskNotifier,
        requestDispatch: TaskNotifier
    ) {
        this.pipeline = pipeline
        this.onComplete = onComplete
        this.notifyTaskAvailable = notifyTaskAvailable
        this.requestDispatch = requestDispatch
    }

    public func start(task: TaskData, workerId: Int32): Unit {
        let taskData = task
        let id = workerId
        spawn {
            runWorker(taskData, id)
        }
    }

    private func runWorker(task: TaskData, workerId: Int32): Unit {
        let logger = getLogger("taskpool")
        let workerStartedAt = MonoTime.now()
        let taskType = if (task.taskType.trimAscii().size > 0) { task.taskType } else { "unknown" }
        let groupId = task.groupId.trimAscii()
        let kvStore = TaskKVService.getStore()
        if (groupId.size > 0) {
            kvStore.acquireGroup(groupId)
        }

        // 绑定本次领取到的租约：终态写入靠它做 fencing，心跳线程靠它知道要续哪些租约。
        // 令牌按 taskId 绑定，回调型 runner 去写「别的任务」时不会误用。
        TaskLeaseRegistry.bindCurrentThread(task.id, task.leaseToken)

        logger.debug(
            "TaskPool worker executing",
            ("worker", workerId.toString()),
            ("task_id", task.id.toString()),
            ("task_type", task.taskType)
        )

        try {
            try {
                let context = createTaskRunnerContext(kvStore)
                pipeline.run(task, workerId, context)
                TaskMetrics.incCounter("taskpool_worker_total{result=returned,type=${taskType}}")
            } catch (e: Exception) {
                TaskIO.appendLog(task.id, "ERROR: task worker crashed before runner completed: ${e.message}")
                TaskMetrics.incCounter("taskpool_worker_total{result=crashed,type=${taskType}}")
                // 失败可能只是被重排回 pending（可重试），此时不能激活依赖任务。
                let _ = TaskModel.failTask(task.id, "Task worker crashed: ${e.message}")
                let latest = TaskDao.getTaskDataById(task.id)
                if (TaskStatus.fromDb(latest.status).isTerminal()) {
                    triggerDependentTasks(task.id)
                } else {
                    logger.warn("任务崩溃后已重新排队，暂不激活依赖任务", ("task_id", task.id.toString()),
                        ("status", latest.status))
                }
            }
        } finally {
            // 观测：worker 占用时长（含排队无关的执行时长），用于判断并发上限是否设得过低
            TaskMetrics.observeSince("taskpool_worker_duration_ms{type=${taskType}}", workerStartedAt)
            if (groupId.size > 0) {
                kvStore.releaseGroup(groupId)
            }
            TaskLeaseRegistry.clearCurrentThread(task.id)
            onComplete(TaskWorkerResult(task.id, workerId))
        }
    }

    private func createTaskRunnerContext(kvStore: TaskKVStore): TaskRunnerContext {
        let paths = TaskRunnerPaths(
            cachePath: SystemSettingsService.getPath("CACHE_PATH"),
            assetPath: SystemSettingsService.getPath("ASSET_PATH"),
            pluginPath: SystemSettingsService.getPath("PLUGIN_PATH")
        )
        return TaskRunnerContext(paths, notifyTaskAvailable, requestDispatch, kvStore)
    }

    private func triggerDependentTasks(completedTaskId: Int64): Unit {
        let waitingTasks = TaskDao.getTasksWaitingFor(completedTaskId)
        if (waitingTasks.size == 0) {
            return
        }
        for (waitingTask in waitingTasks) {
            TaskDao.activateWaitingTask(waitingTask.id)
        }
        notifyTaskAvailable()
    }
}
