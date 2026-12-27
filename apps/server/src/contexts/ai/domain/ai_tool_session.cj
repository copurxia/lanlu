package lanlu.contexts.ai.domain

import std.collection.*
import std.io.ByteBuffer
import stdx.encoding.json.stream.*
import lanlu.contexts.user.domain.TokenPermissionCatalog
import lanlu.shared.utils.JsonCodec

/**
 * 工具分组摘要：分组键、中文标题/描述与当前注册表中该分组的工具名列表。
 */
public class AiToolGroupSummary {
    public let key: String
    public let title: String
    public let description: String
    public let toolNames: Array<String>

    public init(key: String, title: String, description: String, toolNames: Array<String>) {
        this.key = key
        this.title = title
        this.description = description
        this.toolNames = toolNames
    }
}

/**
 * 单次助手对话的工具会话：负责工具分组展示与延迟加载。
 *
 * - 工具数 <= threshold：全部工具直接暴露；
 * - 工具数 > threshold：初始仅暴露核心只读（read）分组的工具与 lanlu_load_tools 元工具，
 *   模型按需调用 lanlu_load_tools 加载其他分组/工具，加载后才在后续轮次暴露并允许执行。
 *
 * 所有分组与工具都来自已按令牌权限过滤后的 registry，加载器不会绕过权限。
 */
public class AiToolSession {
    public static let loaderToolName: String = "lanlu_load_tools"
    public static let lazyThreshold: Int64 = 16
    public static let coreGroup: String = "read"

    private let registry: AiToolRegistry
    private let lazy: Bool
    private let orderedSpecs: Array<AiToolSpec>
    private let active: HashSet<String>
    private let loader: AiToolSpec

    public init(registry: AiToolRegistry, threshold: Int64) {
        this.registry = registry
        this.orderedSpecs = AiToolSession.sortByGroup(registry.list())
        this.lazy = this.orderedSpecs.size > threshold
        this.active = HashSet<String>()
        if (this.lazy) {
            for (spec in this.orderedSpecs) {
                if (AiToolSession.groupOf(spec.name) == coreGroup) {
                    this.active.add(spec.name)
                }
            }
        } else {
            for (spec in this.orderedSpecs) {
                this.active.add(spec.name)
            }
        }
        this.loader = AiToolSession.buildLoaderSpec()
    }

    public static func create(registry: AiToolRegistry): AiToolSession {
        AiToolSession(registry, lazyThreshold)
    }

    public static func shouldDefer(totalTools: Int64): Bool {
        totalTools > lazyThreshold
    }

    /** 工具名到分组键的映射（未知工具归入 system）。 */
    public static func groupOf(toolName: String): String {
        TokenPermissionCatalog.toolPermission(toolName)
    }

    public func isLazy(): Bool {
        this.lazy
    }

    /** 当前已激活（不含 loader）的工具数量。 */
    public func activeCount(): Int64 {
        this.active.size
    }

    /** 本轮应发送给模型的工具列表：已激活工具 + 延迟加载模式下的 loader。 */
    public func availableTools(): Array<AiToolSpec> {
        let out = ArrayList<AiToolSpec>()
        for (spec in this.orderedSpecs) {
            if (this.active.contains(spec.name)) {
                out.add(spec)
            }
        }
        if (this.lazy) {
            out.add(this.loader)
        }
        out.toArray()
    }

    /** 当前是否允许执行指定工具。 */
    public func canExecute(name: String): Bool {
        if (this.lazy && name == loaderToolName) {
            return true
        }
        this.active.contains(name)
    }

    public func isLoader(name: String): Bool {
        this.lazy && name == loaderToolName
    }

    /** 当前注册表中存在工具的可用分组（按权限目录顺序）。 */
    public func groupSummaries(): Array<AiToolGroupSummary> {
        let out = ArrayList<AiToolGroupSummary>()
        for (def in TokenPermissionCatalog.definitions()) {
            let names = ArrayList<String>()
            for (spec in this.orderedSpecs) {
                if (AiToolSession.groupOf(spec.name) == def.key) {
                    names.add(spec.name)
                }
            }
            if (names.size > 0) {
                out.add(AiToolGroupSummary(def.key, def.labelZh, def.descriptionZh, names.toArray()))
            }
        }
        out.toArray()
    }

    public func availableGroupKeys(): Array<String> {
        let out = ArrayList<String>()
        for (s in this.groupSummaries()) {
            out.add(s.key)
        }
        out.toArray()
    }

    /**
     * 解析 loader 参数并加载分组/工具。
     * 支持 {"groups":["write","users"]}、{"group":"write"}、{"tools":["lanlu_users"]}、{"tool":"..."}，
     * 也兼容逗号分隔字符串。只加载 registry 中存在的工具（即已按令牌权限过滤后的范围）。
     */
    public func loadFromArguments(argumentsJson: String): AiToolResult {
        if (!this.lazy) {
            return AiToolResult.ok("当前未启用延迟加载，所有可用工具已直接提供。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let groupTokens = AiToolSession.extractTokens(args, "groups", "group")
        let toolTokens = AiToolSession.extractTokens(args, "tools", "tool")
        if (groupTokens.size == 0 && toolTokens.size == 0) {
            return AiToolResult.error("请至少指定一个分组（groups）或工具（tools）。可用分组：" + this.describeGroups())
        }
        let loadedGroups = ArrayList<String>()
        let loadedTools = ArrayList<String>()
        let unknownItems = ArrayList<String>()
        for (rawGroup in groupTokens) {
            let key = rawGroup.trimAscii().toAsciiLower()
            var matched = 0
            for (spec in this.orderedSpecs) {
                if (AiToolSession.groupOf(spec.name) == key) {
                    matched += 1
                    this.active.add(spec.name)
                }
            }
            if (matched > 0) {
                loadedGroups.add(key)
            } else {
                unknownItems.add(rawGroup.trimAscii())
            }
        }
        for (rawTool in toolTokens) {
            let name = rawTool.trimAscii()
            match (this.registry.get(name)) {
                case Some(_) =>
                    loadedTools.add(name)
                    this.active.add(name)
                case None => unknownItems.add(name)
            }
        }
        var text = ""
        if (loadedGroups.size > 0) {
            text += "已加载分组：" + String.join(loadedGroups.toArray(), delimiter: "、") + "\n"
        }
        if (loadedTools.size > 0) {
            text += "已加载工具：" + String.join(loadedTools.toArray(), delimiter: "、") + "\n"
        }
        if (unknownItems.size > 0) {
            text += "以下分组或工具不存在或当前令牌无权使用，未加载：" + String.join(unknownItems.toArray(), delimiter: "、") + "\n"
        }
        text += "当前已加载工具数：" + (this.active.size + 1).toString() + "（含 " + loaderToolName + "）。"
        if (loadedGroups.size > 0 || loadedTools.size > 0) {
            return AiToolResult.ok(text + "\n已加载的工具现在可以直接调用；可用分组：" + this.describeGroups())
        }
        AiToolResult.error(text + "\n可用分组：" + this.describeGroups())
    }

    private func describeGroups(): String {
        var out = ""
        for (s in this.groupSummaries()) {
            if (out.size > 0) {
                out += "；"
            }
            out += s.key + "（" + s.title + "）"
        }
        out
    }

    private static func extractTokens(args: HashMap<String, String>, arrayKey: String, singleKey: String): Array<String> {
        let out = ArrayList<String>()
        match (args.get(arrayKey)) {
            case Some(v) => AiToolSession.parseTokenList(v, out)
            case None => ()
        }
        if (out.size == 0) {
            match (args.get(singleKey)) {
                case Some(v) => AiToolSession.parseTokenList(v, out)
                case None => ()
            }
        }
        out.toArray()
    }

    private static func parseTokenList(raw: String, out: ArrayList<String>): Unit {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0 || trimmed == "null") {
            return
        }
        if (trimmed.toArray()[0] == 91u8) {
            try {
                let buf = ByteBuffer()
                unsafe { buf.write(trimmed.rawData()) }
                let r = JsonReader(buf)
                if (r.peek() == Some(BeginArray)) {
                    r.startArray()
                    while (r.peek() != EndArray) {
                        let bytes = r.readValueBytes()
                        let rawVal = String.fromUtf8(bytes).trimAscii()
                        if (rawVal.size >= 2 && rawVal.toArray()[0] == 34u8) {
                            let token = decodeString(rawVal).trimAscii()
                            if (token.size > 0) {
                                out.add(token)
                            }
                        }
                    }
                    r.endArray()
                    return
                }
            } catch (_: Exception) {}
        }
        for (part in trimmed.split(",")) {
            let token = part.trimAscii()
            if (token.size > 0) {
                out.add(token)
            }
        }
    }

    private static func decodeString(raw: String): String {
        try {
            JsonCodec.decode<String>(raw)
        } catch (_: Exception) {
            raw[1..raw.size - 1]
        }
    }

    private static func groupRank(groupKey: String): Int64 {
        let defs = TokenPermissionCatalog.definitions()
        for (i in 0..defs.size) {
            if (defs[i].key == groupKey) {
                return i
            }
        }
        999
    }

    private static func isBefore(a: AiToolSpec, b: AiToolSpec): Bool {
        let ra = AiToolSession.groupRank(AiToolSession.groupOf(a.name))
        let rb = AiToolSession.groupRank(AiToolSession.groupOf(b.name))
        if (ra != rb) {
            return ra < rb
        }
        a.name.compare(b.name) == Ordering.LT
    }

    private static func sortByGroup(specs: Array<AiToolSpec>): Array<AiToolSpec> {
        let arr = specs
        for (i in 0..arr.size) {
            var minIdx = i
            for (j in (i + 1)..arr.size) {
                if (AiToolSession.isBefore(arr[j], arr[minIdx])) {
                    minIdx = j
                }
            }
            if (minIdx != i) {
                let tmp = arr[i]
                arr[i] = arr[minIdx]
                arr[minIdx] = tmp
            }
        }
        arr
    }

    private static func buildLoaderSpec(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"groups\":{\"type\":\"array\",\"items\":{\"type\":\"string\"},\"description\":\"要加载的工具分组键，可一次传多个，例如 [\\\"write\\\",\\\"categories\\\"]\"},\"tools\":{\"type\":\"array\",\"items\":{\"type\":\"string\"},\"description\":\"要加载的具体工具名，例如 [\\\"lanlu_tankoubon_create\\\"]\"}},\"required\":[]}"
        let description = "延迟加载工具。当前可用工具较多，初始只提供核心只读工具；需要写操作、分类/标签/智能筛选、插件、任务/调度、AI 定时任务、文件资产、在线源、元数据刮削、用户管理或系统设置等能力时，先调用本工具按分组（groups）或工具名（tools）加载，然后在后续轮次再调用已加载的工具。只能加载当前令牌有权使用的工具；可用分组与各分组工具见系统提示词中的[可用工具分组]。"
        AiToolSpec(loaderToolName, description, schema, {
            _, _ => AiToolResult.error("lanlu_load_tools 必须由助手工具会话执行")
        })
    }
}
