package lanlu.contexts.plugin.application

import std.collection.*
import std.convert.*
import std.fs.*
import std.io.*
import std.io.{ByteBuffer, readToEnd}
import std.sync.*
import std.time.*
import stdx.encoding.json.stream.*
import lanlu.contexts.plugin.domain.*
import lanlu.contexts.plugin.infrastructure.persistence.PluginDao
import lanlu.shared.utils.FileUtils

public class Wasip1PluginInfo {
    public var name: String = ""
    public var namespace: String = ""
    public var version: String = ""
    public var pluginType: String = ""
    public var description: String = ""
    public var author: String = ""
    public var tags: String = ""
    public var permissions: Array<String> = Array<String>()
    public var permissionsCsv: String = ""
    public var parameters: String = "[]"
    public var hasSchema: Bool = false
    public var updateUrl: String = ""
    public var urlRegex: String = ""
    public var preHooks: String = "[]"
    public var afterHooks: String = "[]"
    public var icon: String = ""
    public var parseError: String = ""

    public init() {}
}

public class Wasip1BuildResult {
    public var success: Bool = false
    public var error: String = ""
    public var wasmSize: Int64 = 0
    public var wasmBytes: Array<UInt8> = Array<UInt8>()
    public var moduleImports: Array<String> = Array<String>()
    public var moduleExports: Array<String> = Array<String>()
    public var info: Wasip1PluginInfo = Wasip1PluginInfo()
    public var testRunSkipped: Bool = true
    public var testRunOk: Bool = false
    public var testRunOutput: String = ""
    public var testRunError: String = ""

    public init() {}
}

public class Wasip1InstallResult {
    public var success: Bool = false
    public var error: String = ""
    public var updated: Bool = false
    public var requiresConfirm: Bool = false
    public var build: Wasip1BuildResult = Wasip1BuildResult()
    public var namespace: String = ""
    public var pluginType: String = ""
    public var filename: String = ""
    public var oldVersion: String = ""
    public var newVersion: String = ""
    public var reason: String = ""
    public var scanTaskId: Int64 = 0
    public var sourceSaved: Bool = false

    public init() {}
}

/**
 * AI 直接编写 WASIP1/WAT 插件的编译、ABI 校验、试运行与安装服务。
 */
public class Wasip1PluginService {
    private static var tempSeq: Int64 = 0
    private static let tempMutex: Mutex = Mutex()

    public static func build(source: String, testInput: String, workDir: String): Wasip1BuildResult {
        let out = Wasip1BuildResult()
        let work = workDir.trimAscii()
        if (work.size == 0) {
            out.error = "workDir is empty"
            return out
        }
        let compiled = WasmWatCompiler.compile(source, work)
        if (!compiled.success) {
            out.error = compiled.error
            return out
        }
        out.wasmSize = Int64(compiled.wasm.size)
        out.wasmBytes = compiled.wasm

        let summary = WasmModuleInspector.inspect(compiled.wasm)
        out.moduleImports = summary.imports.toArray()
        out.moduleExports = summary.exports.toArray()
        let abiErr = WasmModuleInspector.validatePluginAbi(summary)
        if (abiErr.size > 0) {
            out.error = "插件 ABI 校验失败: ${abiErr}"
            return out
        }

        let tempWasm = nextTempPath(work, "build", "wasm")
        let writeErr = writeBytes(tempWasm, compiled.wasm)
        if (writeErr.size > 0) {
            out.error = writeErr
            return out
        }
        try {
            let (okInfo, _, infoJson, infoErr) = WasmPluginInfoRunner.runPluginInfo(tempWasm)
            if (!okInfo) {
                out.error = "读取 lanlu_plugin_info 失败: ${infoErr}"
                return out
            }
            let info = parsePluginInfo(infoJson)
            if (info.parseError.size > 0) {
                out.error = "解析 plugin_info 失败: ${info.parseError}"
                return out
            }
            let metaErr = validatePluginInfo(info)
            if (metaErr.size > 0) {
                out.error = metaErr
                return out
            }
            out.info = info

            let input = testInput.trimAscii()
            if (input.size > 0) {
                out.testRunSkipped = false
                let runtimeDir = work + "/wasip1_runtime"
                try { FileUtils.ensureDirectoryExists(Path(runtimeDir)) } catch (_: Exception) {}
                let run = WasmHostBridge.runGenericPlugin(
                    0,
                    0,
                    info.namespace,
                    "",
                    tempWasm,
                    input,
                    "",
                    false,
                    wasiHostPath: runtimeDir
                )
                out.testRunOk = run.success
                out.testRunOutput = run.output
                out.testRunError = run.error
                if (!run.success) {
                    out.error = "试运行失败: ${run.error}"
                    return out
                }
            }
            out.success = true
        } finally {
            try { if (exists(Path(tempWasm))) { remove(Path(tempWasm)) } } catch (_: Exception) {}
        }
        out
    }

    public static func install(
        source: String,
        testInput: String,
        confirm: Bool,
        workDir: String
    ): Wasip1InstallResult {
        let out = Wasip1InstallResult()
        out.build = build(source, testInput, workDir)
        if (!out.build.success) {
            out.error = out.build.error
            return out
        }
        let info = out.build.info
        out.namespace = info.namespace
        out.pluginType = info.pluginType
        out.newVersion = info.version

        let existing = PluginDao.getPluginByNamespace(info.namespace)
        out.updated = existing.namespace.size > 0
        if (out.updated) {
            out.oldVersion = existing.version
            if (!confirm) {
                out.requiresConfirm = true
                out.error = "插件 ${info.namespace} 已存在（当前版本 ${existing.version}）。更新会覆盖现有插件文件并重新扫描，必须先向用户说明影响并取得明确同意，然后传 confirm=true 再调用。"
                return out
            }
        }

        let work = workDir.trimAscii()
        let tempWasm = nextTempPath(work, "install", "wasm")
        let writeErr = writeBytes(tempWasm, out.build.wasmBytes)
        if (writeErr.size > 0) {
            out.error = writeErr
            return out
        }
        try {
            let installResult = PluginManagerService.installFromUploadedFile(tempWasm, "${info.namespace}.wasm")
            if (!installResult.success) {
                out.error = installResult.message
                return out
            }
            out.namespace = installResult.namespace
            out.pluginType = installResult.plugin_type
            out.filename = installResult.filename
            out.oldVersion = installResult.old_version
            out.newVersion = installResult.new_version
            out.reason = installResult.reason
            out.scanTaskId = installResult.scan_task_id
        } finally {
            try { if (exists(Path(tempWasm))) { remove(Path(tempWasm)) } } catch (_: Exception) {}
        }

        let sourceErr = writeWatSource(info.namespace, source, work)
        out.sourceSaved = sourceErr.size == 0
        if (sourceErr.size > 0) {
            out.error = "插件已安装，但保存 WAT 源码失败: ${sourceErr}"
            return out
        }
        out.success = true
        out
    }

    public static func readWatSource(namespace: String): (Bool, String, String) {
        let ns = namespace.trimAscii()
        if (ns.size == 0) {
            return (false, "", "namespace is empty")
        }
        let path = Path(PluginPaths.buildPluginWatFilePath(ns))
        if (!exists(path)) {
            return (false, "", "no saved WAT source")
        }
        try {
            let text = String.fromUtf8(File.readFrom(path))
            (true, text, "")
        } catch (e: Exception) {
            (false, "", e.message)
        }
    }

    public static func defaultTemplate(): String {
        String.join([
        #"(module"#,
        #"  ;; WASIP1/WAT plugin ABI:"#,
        #"  ;; exports: memory, lanlu_plugin_info, lanlu_plugin_info_len,"#,
        #"  ;;   lanlu_plugin_alloc, lanlu_plugin_free, lanlu_plugin_run,"#,
        #"  ;;   lanlu_plugin_result_len, lanlu_plugin_last_error, lanlu_plugin_last_error_len"#,
        #"  ;; Optional WASI P1 imports: (import "wasi_snapshot_preview1" "fd_write" ...)"#,
        #"  ;; /plugin is preopened to this plugin's runtime directory."#,
        #"  (memory (export "memory") 2)"#,
        #"  (global $__lanlu_heap (mut i32) (i32.const 65536))"#,
        #""#,
        #"  ;; lanlu_plugin_info JSON (NUL-terminated). Keep it under 3000 bytes and >= 1024 offset."#,
        #"  (data (i32.const 1024) "{\"name\":\"AI Echo\",\"namespace\":\"ai-echo\",\"version\":\"1.0.0\",\"description\":\"Simple AI-generated WASIP1 plugin\",\"author\":\"Lanlu AI\",\"type\":\"Script\",\"tags\":\"ai\",\"permissions\":[],\"parameters\":[]}\00")"#,
        #""#,
        #"  ;; lanlu_plugin_run result JSON (NUL-terminated). Keep it under 60000 bytes (offset >= 4096)."#,
        #"  (data (i32.const 4096) "{\"success\":true,\"data\":{\"message\":\"hello from WASIP1\",\"processed\":1}}\00")"#,
        #""#,
        #"  ;; Counts a NUL-terminated UTF-8 string in memory."#,
        #"  (func $strlen (param $ptr i32) (result i32)"#,
        #"    (local $p i32)"#,
        #"    (local.set $p (local.get $ptr))"#,
        #"    (block $done"#,
        #"      (loop $loop"#,
        #"        (br_if $done (i32.eqz (i32.load8_u (local.get $p))))"#,
        #"        (local.set $p (i32.add (local.get $p) (i32.const 1)))"#,
        #"        (br $loop)))"#,
        #"    (i32.sub (local.get $p) (local.get $ptr)))"#,
        #""#,
        #"  (func (export "lanlu_plugin_info") (result i32) (i32.const 1024))"#,
        #"  (func (export "lanlu_plugin_info_len") (result i32) (call $strlen (i32.const 1024)))"#,
        #""#,
        #"  (func (export "lanlu_plugin_alloc") (param $len i32) (result i32)"#,
        #"    (local $ptr i32)"#,
        #"    (local.set $ptr (global.get $__lanlu_heap))"#,
        #"    (global.set $__lanlu_heap"#,
        #"      (i32.add (global.get $__lanlu_heap)"#,
        #"        (i32.and (i32.add (local.get $len) (i32.const 7)) (i32.const -8))))"#,
        #"    (local.get $ptr))"#,
        #"  (func (export "lanlu_plugin_free") (param $ptr i32) (param $len i32))"#,
        #""#,
        #"  ;; Input JSON is written by host at $ptr with byte length $len."#,
        #"  ;; Replace this body to inspect input bytes or call WASI / wasmedge_host functions."#,
        #"  (func (export "lanlu_plugin_run") (param $ptr i32) (param $len i32) (result i32)"#,
        #"    (i32.const 4096))"#,
        #"  (func (export "lanlu_plugin_result_len") (result i32)"#,
        #"    (call $strlen (i32.const 4096)))"#,
        #""#,
        #"  ;; On error return ptr=0 from lanlu_plugin_run and expose error text here."#,
        #"  (func (export "lanlu_plugin_last_error") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_last_error_len") (result i32) (i32.const 0))"#,
        #")"#
        ], delimiter: "\n")
    }

    public static func parsePluginInfo(raw: String): Wasip1PluginInfo {
        var result = Wasip1PluginInfo()
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            result.parseError = "plugin_info 为空"
            return result
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)

            func readStringArrayCsv(): String {
                match (r.peek()) {
                    case Some(BeginArray) =>
                        let items = ArrayList<String>()
                        r.startArray()
                        while (r.peek() != EndArray) {
                            let v = r.readValue<String>().trimAscii()
                            if (v.size > 0) {
                                items.add(v)
                            }
                        }
                        r.endArray()
                        result.permissions = items.toArray()
                        String.join(items.toArray(), delimiter: ",")
                    case Some(_) => r.readValue<String>().trimAscii()
                    case None => ""
                }
            }

            func readStringArrayJson(): String {
                match (r.peek()) {
                    case Some(BeginArray) =>
                        let items = ArrayList<String>()
                        r.startArray()
                        while (r.peek() != EndArray) {
                            items.add(r.readValue<String>())
                        }
                        r.endArray()
                        let outBuf = ByteBuffer()
                        let w = JsonWriter(outBuf)
                        w.startArray()
                        for (item in items) {
                            w.writeValue(item)
                        }
                        w.endArray()
                        w.flush()
                        String.fromUtf8(readToEnd(outBuf))
                    case Some(_) => r.readValue<String>()
                    case None => "[]"
                }
            }

            func applyField(key: String): Unit {
                if (result.parseError.size > 0) {
                    r.skip()
                    return
                }
                match (key) {
                    case "name" => result.name = r.readValue<String>().trimAscii()
                    case "namespace" => result.namespace = r.readValue<String>().trimAscii()
                    case "version" => result.version = r.readValue<String>().trimAscii()
                    case "type" =>
                        let t = r.readValue<String>().trimAscii()
                        result.pluginType = if (t.size == 0) { t } else { t[0..1].toAsciiUpper() + t[1..t.size] }
                    case "plugin_type" =>
                        let t = r.readValue<String>().trimAscii()
                        result.pluginType = if (t.size == 0) { t } else { t[0..1].toAsciiUpper() + t[1..t.size] }
                    case "description" => result.description = r.readValue<String>()
                    case "author" => result.author = r.readValue<String>()
                    case "tags" => result.tags = r.readValue<String>().trimAscii()
                    case "permissions" =>
                        let csv = readStringArrayCsv()
                        result.permissionsCsv = csv
                        if (csv.size > 0 && result.permissions.size == 0) {
                            let list = ArrayList<String>()
                            for (part in csv.split(",")) {
                                let p = part.trimAscii()
                                if (p.size > 0) { list.add(p) }
                            }
                            result.permissions = list.toArray()
                        }
                    case "parameters" =>
                        match (r.peek()) {
                            case Some(BeginArray) =>
                                let rawParams = String.fromUtf8(r.readValueBytes()).trimAscii()
                                result.parameters = rawParams
                                result.hasSchema = rawParams.size > 2 && rawParams != "[]"
                            case Some(_) => r.skip()
                            case None => ()
                        }
                    case "pre" => result.preHooks = readStringArrayJson()
                    case "after" => result.afterHooks = readStringArrayJson()
                    case "update_url" => result.updateUrl = r.readValue<String>().trimAscii()
                    case "url_regex" => result.urlRegex = r.readValue<String>()
                    case "icon" => result.icon = r.readValue<String>()
                    case _ => r.skip()
                }
            }

            func parsePayload(): Unit {
                r.startObject()
                while (r.peek() != EndObject) {
                    let k = r.readName()
                    applyField(k)
                }
                r.endObject()
            }

            if (r.peek() != Some(BeginObject)) {
                result.parseError = "plugin_info 不是 JSON 对象"
                return result
            }
            r.startObject()
            var parsedData = false
            while (r.peek() != EndObject) {
                let k = r.readName()
                if (k == "data" && r.peek() == Some(BeginObject)) {
                    parsedData = true
                    parsePayload()
                } else if (!parsedData) {
                    applyField(k)
                } else {
                    r.skip()
                }
            }
            r.endObject()
        } catch (e: Exception) {
            result.parseError = "plugin_info JSON 解析异常: ${e.message}"
        }
        result
    }

    public static func validatePluginInfo(info: Wasip1PluginInfo): String {
        if (info.parseError.size > 0) {
            return info.parseError
        }
        if (info.name.size == 0) {
            return "plugin_info 缺少 name"
        }
        if (info.namespace.size == 0) {
            return "plugin_info 缺少 namespace"
        }
        if (!isValidNamespace(info.namespace)) {
            return "plugin_info.namespace 非法（仅允许 1-64 位字母/数字/._-，且不能包含路径分隔符或 ..）"
        }
        if (info.pluginType.size == 0) {
            return "plugin_info 缺少 type"
        }
        if (!isSupportedPluginType(info.pluginType)) {
            return "plugin_info.type 非法: ${info.pluginType}（支持 Metadata / Script / Source / Download / Login）"
        }
        if (info.version.size == 0) {
            return "plugin_info 缺少 version"
        }
        if (!isValidVersion(info.version)) {
            return "plugin_info.version 需为语义化版本，例如 1.0.0（当前: ${info.version}）"
        }
        if (info.name.size > 100) {
            return "plugin_info.name 过长（最多 100 字符）"
        }
        if (info.description.size > 2000) {
            return "plugin_info.description 过长（最多 2000 字符）"
        }
        if (info.author.size > 100) {
            return "plugin_info.author 过长（最多 100 字符）"
        }
        for (perm in info.permissions) {
            if (perm.size > 64) {
                return "plugin_info.permissions 单项过长（最多 64 字符）: ${perm}"
            }
        }
        ""
    }

    public static func isSupportedPluginType(value: String): Bool {
        let v = value.trimAscii()
        v == "Metadata" || v == "Script" || v == "Source" || v == "Download" || v == "Login"
    }

    public static func isValidNamespace(ns: String): Bool {
        if (ns.size < 1 || ns.size > 64) {
            return false
        }
        if (ns.contains("..")) {
            return false
        }
        let bytes = ns.toArray()
        let first = bytes[0]
        if (!isAsciiAlphaNum(first)) {
            return false
        }
        for (b in bytes) {
            if (!isAsciiAlphaNum(b) && b != 45u8 && b != 46u8 && b != 95u8) {
                return false
            }
        }
        true
    }

    public static func isValidVersion(value: String): Bool {
        let v = value.trimAscii()
        if (v.size == 0 || v.size > 32) {
            return false
        }
        var core = v
        match (core.indexOf("-")) {
            case Some(idx) => core = core[0..idx]
            case None => ()
        }
        match (core.indexOf("+")) {
            case Some(idx) => core = core[0..idx]
            case None => ()
        }
        let parts = core.split(".")
        if (parts.size != 3) {
            return false
        }
        for (part in parts) {
            if (part.size == 0) {
                return false
            }
            for (b in part.toArray()) {
                if (b < 48u8 || b > 57u8) {
                    return false
                }
            }
        }
        true
    }

    private static func isAsciiAlphaNum(b: UInt8): Bool {
        (b >= 48u8 && b <= 57u8) || (b >= 65u8 && b <= 90u8) || (b >= 97u8 && b <= 122u8)
    }

    private static func nextTempPath(workDir: String, prefix: String, ext: String): String {
        tempMutex.lock()
        tempSeq += 1
        let seq = tempSeq
        tempMutex.unlock()
        "${workDir}/${prefix}_${DateTime.now().toUnixTimeStamp().toMilliseconds().toString()}_${seq.toString()}.${ext}"
    }

    private static func writeBytes(path: String, bytes: Array<UInt8>): String {
        let p = Path(path)
        try {
            FileUtils.ensureDirectoryExists(p.parent)
            let f = File(p, Write)
            try {
                f.write(bytes)
                f.flush()
            } finally {
                try { f.close() } catch (_: Exception) {}
            }
            return ""
        } catch (e: Exception) {
            return "写入临时文件失败: ${e.message}"
        }
    }

    private static func writeWatSource(namespace: String, source: String, workDir: String): String {
        let target = Path(PluginPaths.buildPluginWatFilePath(namespace))
        let tempPath = nextTempPath(workDir, "wat_source", "wat")
        let body = source.trimAscii() + "\n"
        let err = writeBytes(tempPath, body.toArray())
        if (err.size > 0) {
            return err
        }
        try {
            FileUtils.ensureDirectoryExists(target.parent)
            FileUtils.safeReplaceFile(target, Path(tempPath))
            ""
        } catch (e: Exception) {
            try { if (exists(Path(tempPath))) { remove(Path(tempPath)) } } catch (_: Exception) {}
            "写入插件源码文件失败: ${e.message}"
        }
    }
}
