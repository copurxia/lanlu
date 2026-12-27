package lanlu.contexts.plugin.domain

import std.fs.*
import std.time.*
import std.sync.*
import lanlu.shared.utils.FileUtils

foreign func WasmEdge_ConfigureCreate(): CPointer<Unit>
foreign func WasmEdge_ConfigureDelete(conf: CPointer<Unit>): Unit
foreign func WasmEdge_ConfigureSetEnableWAT(conf: CPointer<Unit>, enable: Bool): Unit
foreign func WasmEdge_LoaderCreate(conf: CPointer<Unit>): CPointer<Unit>
foreign func WasmEdge_LoaderDelete(loader: CPointer<Unit>): Unit
foreign func WasmEdge_LoaderParseFromFile(loader: CPointer<Unit>, moduleOut: CPointer<CPointer<Unit>>, path: CString): UInt32
foreign func WasmEdge_LoaderSerializeASTModule(loader: CPointer<Unit>, ast: CPointer<Unit>, bytesOut: CPointer<Unit>): UInt32
foreign func WasmEdge_ASTModuleDelete(ast: CPointer<Unit>): Unit
foreign func WasmEdge_BytesDelete(length: UInt64, buf: CPointer<UInt8>): Unit
foreign func WasmEdge_ResultGetMessage(code: UInt32): CString
foreign func memcpy(dest: CPointer<Unit>, src: CPointer<Unit>, n: UIntNative): CPointer<Unit>

public class WasmWatCompileResult {
    public var success: Bool = false
    public var wasm: Array<UInt8> = Array<UInt8>()
    public var error: String = ""

    public init() {}

    public init(success: Bool, wasm: Array<UInt8>, error: String) {
        this.success = success
        this.wasm = wasm
        this.error = error
    }
}

/**
 * 使用 WasmEdge 内置的 WAT 解析器将 WebAssembly 文本格式编译为 WASM 二进制。
 * 只调用 WasmEdge C API 的 loader/serializer，不执行任何 guest 代码。
 */
public class WasmWatCompiler {
    private static var tempSeq: Int64 = 0
    private static let tempMutex: Mutex = Mutex()
    public static let maxSourceBytes: Int64 = 256 * 1024
    public static let maxWasmBytes: Int64 = 2 * 1024 * 1024

    public static func compile(watSource: String, workDir: String): WasmWatCompileResult {
        let source = watSource.trimAscii()
        if (source.size == 0) {
            return WasmWatCompileResult(false, Array<UInt8>(), "WAT source is empty")
        }
        if (Int64(source.size) > maxSourceBytes) {
            return WasmWatCompileResult(false, Array<UInt8>(), "WAT source too large (max ${maxSourceBytes.toString()} bytes)")
        }
        let tempDir = workDir.trimAscii()
        if (tempDir.size == 0) {
            return WasmWatCompileResult(false, Array<UInt8>(), "workDir is empty")
        }
        try {
            FileUtils.ensureDirectoryExists(Path(tempDir))
        } catch (e: Exception) {
            return WasmWatCompileResult(false, Array<UInt8>(), "Failed to prepare work dir: ${e.message}")
        }
        let seq = nextTempSeq()
        let tempPath = "${tempDir}/wat_${DateTime.now().toUnixTimeStamp().toMilliseconds().toString()}_${seq.toString()}.wat"
        try {
            let f = File(Path(tempPath), Write)
            try {
                f.write(source.toArray())
                f.flush()
            } finally {
                try { f.close() } catch (_: Exception) {}
            }
        } catch (e: Exception) {
            return WasmWatCompileResult(false, Array<UInt8>(), "Failed to write temp WAT file: ${e.message}")
        }
        try {
            return compileFile(tempPath)
        } finally {
            try { if (exists(Path(tempPath))) { remove(Path(tempPath)) } } catch (_: Exception) {}
        }
    }

    private static func nextTempSeq(): Int64 {
        tempMutex.lock()
        tempSeq += 1
        let v = tempSeq
        tempMutex.unlock()
        v
    }

    public static func compileFile(watPath: String): WasmWatCompileResult {
        let conf = unsafe { WasmEdge_ConfigureCreate() }
        if (conf.isNull()) {
            return WasmWatCompileResult(false, Array<UInt8>(), "WasmEdge_ConfigureCreate failed")
        }
        var loader: CPointer<Unit> = CPointer<Unit>()
        var ast: CPointer<Unit> = CPointer<Unit>()
        var bytesMem: CPointer<UInt8> = CPointer<UInt8>()
        try {
            unsafe { WasmEdge_ConfigureSetEnableWAT(conf, true) }
            loader = unsafe { WasmEdge_LoaderCreate(conf) }
            if (loader.isNull()) {
                return WasmWatCompileResult(false, Array<UInt8>(), "WasmEdge_LoaderCreate failed")
            }
            let cPath = unsafe { LibC.mallocCString(watPath) }
            let parseCode = try {
                unsafe { WasmEdge_LoaderParseFromFile(loader, CPointer<CPointer<Unit>>(inout ast), cPath) }
            } finally {
                unsafe { LibC.free(cPath) }
            }
            if (parseCode != 0u32) {
                return WasmWatCompileResult(false, Array<UInt8>(), "WAT 解析失败: ${resultMessage(parseCode)}")
            }
            if (ast.isNull()) {
                return WasmWatCompileResult(false, Array<UInt8>(), "WAT 解析失败: empty AST")
            }
            // WasmEdge_Bytes = { uint32_t Length; const uint8_t *Buf; }
            bytesMem = unsafe { LibC.malloc<UInt8>(count: 16) }
            let raw = CPointer<Unit>(bytesMem)
            var zeros = Array<UInt8>(16, repeat: 0u8)
            let handle = unsafe { acquireArrayRawData(zeros) }
            unsafe { memcpy(raw, CPointer<Unit>(handle.pointer), UIntNative(16)) }
            unsafe { releaseArrayRawData(handle) }
            let serCode = unsafe { WasmEdge_LoaderSerializeASTModule(loader, ast, raw) }
            if (serCode != 0u32) {
                return WasmWatCompileResult(false, Array<UInt8>(), "WASM 序列化失败: ${resultMessage(serCode)}")
            }
            let length = unsafe { CPointer<UInt32>(bytesMem).read() }
            let bufAddr = unsafe { CPointer<CPointer<UInt8>>(CPointer<UInt8>(bytesMem) + 8).read() }
            if (length == 0u32 || bufAddr.isNull()) {
                return WasmWatCompileResult(false, Array<UInt8>(), "WASM 序列化失败: empty output")
            }
            if (Int64(length) > maxWasmBytes) {
                return WasmWatCompileResult(false, Array<UInt8>(), "compiled WASM too large (max ${maxWasmBytes.toString()} bytes)")
            }
            let out = Array<UInt8>(Int64(length), repeat: 0u8)
            let outHandle = unsafe { acquireArrayRawData(out) }
            unsafe { memcpy(CPointer<Unit>(outHandle.pointer), CPointer<Unit>(bufAddr), UIntNative(length)) }
            unsafe { releaseArrayRawData(outHandle) }
            return WasmWatCompileResult(true, out, "")
        } catch (e: Exception) {
            return WasmWatCompileResult(false, Array<UInt8>(), "WAT 编译异常: ${e.message}")
        } finally {
            if (!bytesMem.isNull()) {
                let length = unsafe { CPointer<UInt32>(bytesMem).read() }
                let bufAddr = unsafe { CPointer<CPointer<UInt8>>(CPointer<UInt8>(bytesMem) + 8).read() }
                if (length > 0u32 && !bufAddr.isNull()) {
                    unsafe { WasmEdge_BytesDelete(UInt64(length), bufAddr) }
                }
                unsafe { LibC.free(bytesMem) }
            }
            if (!ast.isNull()) {
                unsafe { WasmEdge_ASTModuleDelete(ast) }
            }
            if (!loader.isNull()) {
                unsafe { WasmEdge_LoaderDelete(loader) }
            }
            unsafe { WasmEdge_ConfigureDelete(conf) }
        }
    }

    private static func resultMessage(code: UInt32): String {
        try {
            let msg = unsafe { WasmEdge_ResultGetMessage(code) }
            if (!msg.isNull()) {
                let text = unsafe { msg.toString() }.trimAscii()
                if (text.size > 0) {
                    return if (text.size > 512) { text[0..512] } else { text }
                }
            }
        } catch (_: Exception) {}
        "code=${code.toString()}"
    }
}
