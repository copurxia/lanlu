package lanlu.contexts.plugin.domain

import std.collection.*

public class WasmModuleSummary {
    public var imports: ArrayList<String> = ArrayList<String>()
    public var exports: ArrayList<String> = ArrayList<String>()
    public var exportKinds: HashMap<String, UInt8> = HashMap<String, UInt8>()
    public var error: String = ""

    public init() {}
}

/**
 * 极简 WASM 二进制段解析器：仅扫描 import / export 段，用于在安装前校验插件 ABI。
 */
public class WasmModuleInspector {
    private static let sectionImport: UInt8 = 2u8
    private static let sectionExport: UInt8 = 7u8

    public static let requiredExports: Array<String> = [
        "lanlu_plugin_info",
        "lanlu_plugin_info_len",
        "lanlu_plugin_alloc",
        "lanlu_plugin_free",
        "lanlu_plugin_run",
        "lanlu_plugin_result_len",
        "lanlu_plugin_last_error",
        "lanlu_plugin_last_error_len"
    ]

    public static let allowedImportModules: Array<String> = [
        "wasi_snapshot_preview1",
        "wasmedge_host"
    ]

    public static func inspect(bytes: Array<UInt8>): WasmModuleSummary {
        let out = WasmModuleSummary()
        if (bytes.size < 8) {
            out.error = "WASM 文件过短"
            return out
        }
        if (bytes[0] != 0x00u8 || bytes[1] != 0x61u8 || bytes[2] != 0x73u8 || bytes[3] != 0x6du8) {
            out.error = "WASM magic 不正确"
            return out
        }
        if (bytes[4] != 0x01u8 || bytes[5] != 0x00u8 || bytes[6] != 0x00u8 || bytes[7] != 0x00u8) {
            out.error = "不支持的 WASM 版本"
            return out
        }
        var pos: Int64 = 8
        let size = Int64(bytes.size)
        while (pos < size) {
            let sectionId = bytes[pos]
            pos += 1
            let (sectionSize, nextPos, sizeErr) = readU32(bytes, pos)
            if (sizeErr.size > 0) {
                out.error = sizeErr
                return out
            }
            pos = nextPos
            let sectionEnd = pos + Int64(sectionSize)
            if (sectionEnd > size) {
                out.error = "WASM 段长度越界"
                return out
            }
            if (sectionId == sectionImport) {
                let err = parseImportSection(bytes, pos, sectionEnd, out)
                if (err.size > 0) {
                    out.error = err
                    return out
                }
            } else if (sectionId == sectionExport) {
                let err = parseExportSection(bytes, pos, sectionEnd, out)
                if (err.size > 0) {
                    out.error = err
                    return out
                }
            }
            pos = sectionEnd
        }
        return out
    }

    public static func validatePluginAbi(summary: WasmModuleSummary): String {
        if (summary.error.size > 0) {
            return summary.error
        }
        match (summary.exportKinds.get("memory")) {
            case Some(kind) =>
                if (kind != 2u8) {
                    return "导出 memory 必须是内存（export kind=2）"
                }
            case None => return "缺少导出: memory"
        }
        for (name in requiredExports) {
            match (summary.exportKinds.get(name)) {
                case Some(kind) =>
                    if (kind != 0u8) {
                        return "导出 ${name} 必须是函数（export kind=0）"
                    }
                case None => return "缺少导出函数: ${name}"
            }
        }
        for (imp in summary.imports) {
            let moduleName = match (imp.indexOf(".")) {
                case Some(dot) => imp[0..dot]
                case None => imp
            }
            var allowed = false
            for (m in allowedImportModules) {
                if (m == moduleName) {
                    allowed = true
                    break
                }
            }
            if (!allowed) {
                return "不支持的导入模块: ${moduleName}（仅允许 wasi_snapshot_preview1 / wasmedge_host）"
            }
        }
        ""
    }

    public static func isAllowedImportModule(moduleName: String): Bool {
        for (m in allowedImportModules) {
            if (m == moduleName) {
                return true
            }
        }
        false
    }

    private static func parseImportSection(bytes: Array<UInt8>, start: Int64, end: Int64, out: WasmModuleSummary): String {
        var pos = start
        let (countRaw, p1, err1) = readU32(bytes, pos)
        if (err1.size > 0) { return err1 }
        pos = p1
        let count = Int64(countRaw)
        var i: Int64 = 0
        while (i < count) {
            let (moduleName, p2, err2) = readName(bytes, pos)
            if (err2.size > 0) { return err2 }
            pos = p2
            let (fieldName, p3, err3) = readName(bytes, pos)
            if (err3.size > 0) { return err3 }
            pos = p3
            if (pos >= end) { return "WASM import 段不完整" }
            let kind = bytes[pos]
            pos += 1
            out.imports.add("${moduleName}.${fieldName}")
            if (kind == 0u8) {
                let (_, p4, err4) = readU32(bytes, pos)
                if (err4.size > 0) { return err4 }
                pos = p4
            } else if (kind == 1u8) {
                if (pos >= end) { return "WASM table import 不完整" }
                pos += 1 // elemtype
                let (_, p4, err4) = skipLimits(bytes, pos)
                if (err4.size > 0) { return err4 }
                pos = p4
            } else if (kind == 2u8) {
                let (_, p4, err4) = skipLimits(bytes, pos)
                if (err4.size > 0) { return err4 }
                pos = p4
            } else if (kind == 3u8) {
                if (pos + 2 > end) { return "WASM global import 不完整" }
                pos += 2
            } else if (kind == 4u8) {
                if (pos >= end) { return "WASM tag import 不完整" }
                pos += 1
                let (_, p4, err4) = readU32(bytes, pos)
                if (err4.size > 0) { return err4 }
                pos = p4
            } else {
                return "未知的 WASM import kind: ${kind.toString()}"
            }
            if (pos > end) { return "WASM import 段越界" }
            i += 1
        }
        if (pos != end) {
            return "WASM import 段长度不一致"
        }
        ""
    }

    private static func parseExportSection(bytes: Array<UInt8>, start: Int64, end: Int64, out: WasmModuleSummary): String {
        var pos = start
        let (countRaw, p1, err1) = readU32(bytes, pos)
        if (err1.size > 0) { return err1 }
        pos = p1
        let count = Int64(countRaw)
        var i: Int64 = 0
        while (i < count) {
            let (name, p2, err2) = readName(bytes, pos)
            if (err2.size > 0) { return err2 }
            pos = p2
            if (pos >= end) { return "WASM export 段不完整" }
            let kind = bytes[pos]
            pos += 1
            let (_, p3, err3) = readU32(bytes, pos)
            if (err3.size > 0) { return err3 }
            pos = p3
            out.exports.add(name)
            out.exportKinds[name] = kind
            i += 1
        }
        if (pos != end) {
            return "WASM export 段长度不一致"
        }
        ""
    }

    private static func skipLimits(bytes: Array<UInt8>, start: Int64): (Unit, Int64, String) {
        var pos = start
        let (flags, p1, err1) = readU32(bytes, pos)
        if (err1.size > 0) { return ((), pos, err1) }
        pos = p1
        let (_, p2, err2) = readU32(bytes, pos)
        if (err2.size > 0) { return ((), pos, err2) }
        pos = p2
        if ((flags & 1u32) != 0u32) {
            let (_, p3, err3) = readU32(bytes, pos)
            if (err3.size > 0) { return ((), pos, err3) }
            pos = p3
        }
        ((), pos, "")
    }

    private static func readU32(bytes: Array<UInt8>, start: Int64): (UInt32, Int64, String) {
        var result: UInt32 = 0u32
        var shift: UInt32 = 0u32
        var pos = start
        let size = Int64(bytes.size)
        var count = 0
        while (count < 5) {
            if (pos >= size) {
                return (0u32, pos, "WASM LEB128 读取越界")
            }
            let b = bytes[pos]
            pos += 1
            result = result | (UInt32(b & 0x7fu8) << shift)
            if ((b & 0x80u8) == 0u8) {
                return (result, pos, "")
            }
            shift += 7u32
            count += 1
        }
        (0u32, pos, "WASM LEB128 过长")
    }

    private static func readName(bytes: Array<UInt8>, start: Int64): (String, Int64, String) {
        let (lenRaw, p1, err1) = readU32(bytes, start)
        if (err1.size > 0) { return ("", p1, err1) }
        let len = Int64(lenRaw)
        let end = p1 + len
        if (end > Int64(bytes.size)) {
            return ("", p1, "WASM 字符串长度越界")
        }
        try {
            let text = String.fromUtf8(bytes[p1..end])
            (text, end, "")
        } catch (_: Exception) {
            ("", end, "WASM 字符串不是合法 UTF-8")
        }
    }
}
