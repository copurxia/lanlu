package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.fs.Path
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.plugin.application.{Wasip1BuildResult, Wasip1InstallResult, Wasip1PluginInfo, Wasip1PluginService}
import lanlu.contexts.plugin.domain.PluginPaths
import lanlu.contexts.plugin.infrastructure.persistence.{PluginDao, PluginData}
import lanlu.contexts.user.infrastructure.persistence.UserDao
import lanlu.shared.utils.FileUtils

/**
 * AI 直接编写 / 编译 / 安装 WASIP1（WAT）插件的工具。
 */
public class AiWasip1Tools {

    public static func register(reg: AiToolRegistry): Unit {
        reg.register(guideTool())
        reg.register(buildTool())
        reg.register(installTool())
        reg.register(sourceTool())
    }

    private static func guideTool(): AiToolSpec {
        AiToolSpec(
            "lanlu_plugin_wasip1_guide",
            "【管理员】获取 AI 直接编写 WASIP1/WAT 插件的 ABI 规范、可运行模板与操作流程。用户要求你编写、生成或修改自己的简单插件（无需高级语言工具链）时，先调用本工具再写代码。",
            #"{"type":"object","properties":{},"required":[]}"#,
            { _, userId => executeGuide(userId) }
        )
    }

    private static func buildTool(): AiToolSpec {
        AiToolSpec(
            "lanlu_plugin_wasip1_build",
            "【管理员】编译并校验 WAT 源码：转换为 WASM、检查导入导出 ABI、读取并校验 plugin_info、可选试运行（无宿主权限沙箱）。不会安装插件。用于先验证自研 WASIP1 插件，失败时按返回错误修正。",
            #"{"type":"object","properties":{"source":{"type":"string","description":"完整 WAT（WebAssembly 文本格式）源码，须导出 lanlu_plugin_* ABI 函数；建议从 lanlu_plugin_wasip1_guide 返回的模板改写"},"test_input":{"type":"string","description":"可选：试运行输入 JSON 字符串（传给 lanlu_plugin_run）；提供后会在无宿主权限沙箱中执行并返回输出与错误"}},"required":["source"]}"#,
            { argumentsJson, userId => executeBuild(argumentsJson, userId) }
        )
    }

    private static func installTool(): AiToolSpec {
        AiToolSpec(
            "lanlu_plugin_wasip1_install",
            "【管理员】编译、校验并安装 AI 编写的 WASIP1/WAT 插件：写入 .wasm 与 .wat 源码、注册到插件库并触发扫描。创建新插件可直接调用；若同名插件已存在，覆盖更新前必须先向用户说明影响并取得明确同意，然后传 confirm=true。",
            #"{"type":"object","properties":{"source":{"type":"string","description":"完整 WAT（WebAssembly 文本格式）源码"},"test_input":{"type":"string","description":"可选：安装前试运行输入 JSON 字符串；提供后会先试运行，失败则不安装"},"confirm":{"type":"boolean","description":"覆盖已存在的同名插件时必须为 true（先说明影响并取得用户同意）"}},"required":["source"]}"#,
            { argumentsJson, userId => executeInstall(argumentsJson, userId) }
        )
    }

    private static func sourceTool(): AiToolSpec {
        AiToolSpec(
            "lanlu_plugin_wasip1_source",
            "【管理员】读取 AI 编写的 WASIP1 插件保存的 .wat 源码，用于查看或继续修改插件代码。",
            #"{"type":"object","properties":{"namespace":{"type":"string","description":"插件命名空间或插件名称"}},"required":["namespace"]}"#,
            { argumentsJson, userId => executeSource(argumentsJson, userId) }
        )
    }

    private static func guideText(): String {
        let lines = [
            #"=== WASIP1/WAT 插件开发指南（lanlu） ==="#,
            #""#,
            #"一、ABI 必须导出以下函数（均为 i32 参数/返回值，除 memory 外）："#,
            #"  memory (export "memory")                 线性内存，建议至少 2 页（128 KiB）"#,
            #"  lanlu_plugin_info() -> i32               plugin_info JSON 在内存中的起始地址"#,
            #"  lanlu_plugin_info_len() -> i32           plugin_info JSON 的字节长度"#,
            #"  lanlu_plugin_alloc(len: i32) -> i32       为宿主输入 JSON 分配缓冲区，返回地址"#,
            #"  lanlu_plugin_free(ptr: i32, len: i32)     释放输入缓冲区（可为空实现）"#,
            #"  lanlu_plugin_run(ptr: i32, len: i32) -> i32  执行插件，返回结果 JSON 地址；失败返回 0"#,
            #"  lanlu_plugin_result_len() -> i32         结果 JSON 的字节长度"#,
            #"  lanlu_plugin_last_error() -> i32         失败时错误文本地址（成功可为 0）"#,
            #"  lanlu_plugin_last_error_len() -> i32     错误文本长度"#,
            #""#,
            #"二、plugin_info JSON 必填字段："#,
            #"  name（名称）、namespace（1-64 位字母/数字/._-）、version（语义化版本如 1.0.0）、"#,
            #"  type（Metadata / Script / Source / Download / Login）。"#,
            #"  可选：description、author、tags（逗号分隔字符串）、permissions（字符串数组，含宿主调用权限如 network、tags.list）、"#,
            #"  parameters（参数 schema 数组）、pre/after（钩子插件数组）、url_regex、icon、update_url。"#,
            #""#,
            #"三、输入/输出约定："#,
            #"  宿主以 UTF-8 JSON 调用 lanlu_plugin_run，输入包含 action、pluginType、params；"#,
            #"  Metadata 另含 targetType、targetId、metadata、oneshotParam、pluginDir；"#,
            #"  Script 另含 oneshotParam；Source 另含 action（source_home/source_search/source_detail 等）。"#,
            #"  插件必须返回 UTF-8 JSON 对象，推荐格式："#,
            #"    {"success":true,"data":{...}}"#,
            #"  失败可返回 {"success":false,"error":"..."}（或让 lanlu_plugin_run 返回 0 并在 last_error 暴露信息）。"#,
            #""#,
            #"四、WASIP1 与宿主能力："#,
            #"  可导入 wasi_snapshot_preview1 标准函数（如 fd_write/fd_read/path_open 等），运行时已启用 WASI P1；"#,
            #"  /plugin 预打开到该插件的运行时目录。也可导入 wasmedge_host 的 host_log/host_progress/host_call 等桥接函数（高级）。"#,
            #"  不使用宿主调用时无需声明 permissions；试运行（test_input）在无宿主权限沙箱中执行。"#,
            #""#,
            #"五、实现建议："#,
            #"  - WAT 字符串放在 (data (i32.const offset) "...\00")，用 \00 结尾，配合模板中的 $strlen 自动计算长度，避免手数字节数。"#,
            #"  - 信息 JSON 建议放 offset 1024、结果 JSON 放 offset 4096、堆从 65536 开始，互不重叠。"#,
            #"  - 简单插件可返回固定 JSON；需要区分输入时可在 lanlu_plugin_run 中按 $ptr/$len 读取输入字节做判断。"#,
            #"  - 源码上限 256 KiB、编译后 WASM 上限 2 MiB；仅允许导入 wasi_snapshot_preview1 / wasmedge_host。"#,
            #""#,
            #"六、推荐流程："#,
            #"  1) 改写下方模板 -> 2) lanlu_plugin_wasip1_build（可带 test_input 试运行）-> 3) 按错误修正 -> 4) lanlu_plugin_wasip1_install。"#,
            #"  更新已有插件时保持 namespace 一致并递增 version，且必须确认 confirm=true。"#,
            #""#,
            #"=== 可运行模板（直接复制后修改） ==="#,
            Wasip1PluginService.defaultTemplate()
        ]
        String.join(lines, delimiter: "\n")
    }

    private static func executeGuide(userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看 WASIP1 插件开发指南")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        AiToolResult.ok(guideText())
    }

    private static func executeBuild(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "构建 WASIP1 插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let source = firstNonEmpty([
            AiToolRegistry.stringField(args, "source"),
            AiToolRegistry.stringField(args, "wat"),
            AiToolRegistry.stringField(args, "code")
        ])
        if (source.size == 0) {
            return AiToolResult.error("Missing required parameter: source")
        }
        let testInput = AiToolRegistry.stringField(args, "test_input")
        let workDir = pluginTempDir()
        if (workDir.size == 0) {
            return AiToolResult.error("无法获取插件临时目录（CACHE_PATH 未配置）")
        }
        let build = Wasip1PluginService.build(source, testInput, workDir)
        if (!build.success) {
            var msg = "WASIP1 构建失败: ${build.error}"
            if (build.testRunOutput.trimAscii().size > 0) {
                msg += "\n试运行输出: ${build.testRunOutput}"
            }
            return AiToolResult.error(msg)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        writeBuildFields(w, build)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeInstall(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "安装 WASIP1 插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let source = firstNonEmpty([
            AiToolRegistry.stringField(args, "source"),
            AiToolRegistry.stringField(args, "wat"),
            AiToolRegistry.stringField(args, "code")
        ])
        if (source.size == 0) {
            return AiToolResult.error("Missing required parameter: source")
        }
        let testInput = AiToolRegistry.stringField(args, "test_input")
        let confirm = AiToolRegistry.boolField(args, "confirm", false)
        let workDir = pluginTempDir()
        if (workDir.size == 0) {
            return AiToolResult.error("无法获取插件临时目录（CACHE_PATH 未配置）")
        }
        let result = Wasip1PluginService.install(source, testInput, confirm, workDir)
        if (!result.success) {
            return AiToolResult.error("WASIP1 插件安装失败: ${result.error}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("filename").writeValue(result.filename)
        w.writeName("old_version").writeValue(result.oldVersion)
        w.writeName("new_version").writeValue(result.newVersion)
        w.writeName("reason").writeValue(result.reason)
        w.writeName("updated").writeValue(result.updated)
        w.writeName("scan_task_id").writeValue(result.scanTaskId)
        w.writeName("source_saved").writeValue(result.sourceSaved)
        writeBuildFields(w, result.build)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSource(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "读取 WASIP1 插件源码")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([
            AiToolRegistry.stringField(args, "namespace"),
            AiToolRegistry.stringField(args, "name")
        ])
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var plugin = PluginData()
        match (pluginOpt) {
            case Some(p) => plugin = p
            case None => ()
        }
        let (ok, source, err) = Wasip1PluginService.readWatSource(plugin.namespace)
        if (!ok) {
            return AiToolResult.error("插件 ${plugin.namespace} 没有保存的 WAT 源码（${err}）。可能不是通过 lanlu_plugin_wasip1_install 安装，或已被外部上传/更新覆盖。")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("namespace").writeValue(plugin.namespace)
        w.writeName("name").writeValue(plugin.name)
        w.writeName("version").writeValue(plugin.version)
        w.writeName("plugin_type").writeValue(plugin.plugin_type)
        w.writeName("source").writeValue(source)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func writeBuildFields(w: JsonWriter, build: Wasip1BuildResult): Unit {
        w.writeName("namespace").writeValue(build.info.namespace)
        w.writeName("name").writeValue(build.info.name)
        w.writeName("plugin_type").writeValue(build.info.pluginType)
        w.writeName("version").writeValue(build.info.version)
        w.writeName("description").writeValue(build.info.description)
        w.writeName("wasm_size").writeValue(build.wasmSize)
        w.writeName("imports").startArray()
        for (imp in build.moduleImports) {
            w.writeValue(imp)
        }
        w.endArray()
        w.writeName("exports").startArray()
        for (exp in build.moduleExports) {
            w.writeValue(exp)
        }
        w.endArray()
        w.writeName("test_run")
        w.startObject()
        w.writeName("skipped").writeValue(build.testRunSkipped)
        w.writeName("ok").writeValue(build.testRunOk)
        w.writeName("output").writeValue(build.testRunOutput)
        w.writeName("error").writeValue(build.testRunError)
        w.endObject()
    }

    private static func pluginTempDir(): String {
        try {
            let dir = PluginPaths.getPluginTempRoot()
            if (dir.trimAscii().size > 0) {
                FileUtils.ensureDirectoryExists(Path(dir))
            }
            dir
        } catch (_: Exception) {
            ""
        }
    }

    private static func findPluginByToken(raw: String): Option<PluginData> {
        let token = raw.trimAscii()
        if (token.size == 0) {
            return None
        }
        let lower = token.toAsciiLower()
        for (p in PluginDao.getAllPlugins()) {
            if (p.namespace == token || p.namespace.toAsciiLower() == lower || p.name == token || p.name.toAsciiLower() == lower) {
                return Some(p)
            }
        }
        None
    }

    private static func requireAdmin(userId: Int64, action: String): String {
        if (userId <= 0) {
            return "需要登录后才能执行「${action}」。"
        }
        if (!UserDao.isAdmin(userId)) {
            return "仅管理员可以执行「${action}」。"
        }
        ""
    }

    private static func firstNonEmpty(values: Array<String>): String {
        for (v in values) {
            let trimmed = v.trimAscii()
            if (trimmed.size > 0) {
                return trimmed
            }
        }
        ""
    }
}
