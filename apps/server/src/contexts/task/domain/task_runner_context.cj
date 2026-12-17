package lanlu.contexts.task.domain

/**
 * 任务通知回调类型
 */
public type TaskNotifier = () -> Unit

public class UploadChunkCommitResult {
    public var inserted: Bool = false
    public var uploadedChunkCount: Int64 = 0
    public var writtenOffset: Int64 = 0
    public var updatedProgress: Bool = false
    public var updatedTimeoutTs: Bool = false

    public init() {}
}

/**
 * TaskRunner 运行时路径配置
 */
public class TaskRunnerPaths {
    public let cachePath: String
    public let assetPath: String
    public let pluginPath: String

    public init(
        cachePath!: String = "",
        assetPath!: String = "",
        pluginPath!: String = ""
    ) {
        this.cachePath = cachePath
        this.assetPath = assetPath
        this.pluginPath = pluginPath
    }
}

/**
 * Task 组 KV 存储接口
 *
 * 具体实现放在 services/dao 层，避免 models <-> dao 循环依赖。
 */
public interface TaskKVStore {
    func acquireGroup(groupId: String): Unit
    func releaseGroup(groupId: String): Unit
    func set(groupId: String, key: String, value: String, ttlSeconds: Int64): Bool
    func get(groupId: String, key: String): Option<String>
    func getMulti(groupId: String, keys: Array<String>): Array<Option<String>>
    func delete(groupId: String, key: String): Bool
    func deleteGroup(groupId: String): Unit
    func setMulti(groupId: String, keys: Array<String>, values: Array<String>, ttlSeconds: Int64): Bool
    func insertIfAbsent(groupId: String, key: String, value: String, ttlSeconds: Int64): Bool
    func increment(groupId: String, key: String, delta: Int64, ttlSeconds: Int64): Int64
    func commitUploadChunk(
        groupId: String,
        chunkKey: String,
        chunkValue: String,
        newOffset: Int64,
        uploadedProgress: Int64,
        shouldUpdateProgress: Bool,
        shouldUpdateTimeoutTs: Bool,
        nowTs: Int64,
        ttlSeconds: Int64
    ): UploadChunkCommitResult
    func hasGroup(groupId: String): Bool
    func getKeys(groupId: String): Array<String>
}

/**
 * TaskRunner 上下文，包含运行时所需的所有依赖
 */
public class TaskRunnerContext {
    public let paths: TaskRunnerPaths
    public let notifyTaskAvailable: TaskNotifier
    public let requestDispatch: TaskNotifier
    public let kvStore: TaskKVStore

    public init(
        paths: TaskRunnerPaths,
        notifyTaskAvailable: TaskNotifier,
        requestDispatch: TaskNotifier,
        kvStore: TaskKVStore
    ) {
        this.paths = paths
        this.notifyTaskAvailable = notifyTaskAvailable
        this.requestDispatch = requestDispatch
        this.kvStore = kvStore
    }
}
