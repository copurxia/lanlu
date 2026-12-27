package lanlu.contexts.plugin.domain

import std.unittest.*
import std.unittest.testmacro.*
import std.fs.*

@Test
func wasmWatCompilerCompilesAndReadsPluginInfoTest(): Unit {
    let wat = String.join([
        #"(module"#,
        #"  (memory (export "memory") 2)"#,
        #"  (global $__lanlu_heap (mut i32) (i32.const 65536))"#,
        #"  (data (i32.const 1024) "{\"name\":\"AI Echo\",\"namespace\":\"ai-echo\",\"version\":\"1.0.0\",\"description\":\"AI generated example\",\"author\":\"Lanlu AI\",\"type\":\"Script\",\"tags\":\"ai\",\"permissions\":[],\"parameters\":[]}\00")"#,
        #"  (data (i32.const 4096) "{\"success\":true,\"data\":{\"message\":\"hello from WASIP1\",\"processed\":1}}\00")"#,
        #"  (func $strlen (param $ptr i32) (result i32)"#,
        #"    (local $p i32)"#,
        #"    (local.set $p (local.get $ptr))"#,
        #"    (block $done"#,
        #"      (loop $loop"#,
        #"        (br_if $done (i32.eqz (i32.load8_u (local.get $p))))"#,
        #"        (local.set $p (i32.add (local.get $p) (i32.const 1)))"#,
        #"        (br $loop)))"#,
        #"    (i32.sub (local.get $p) (local.get $ptr)))"#,
        #"  (func (export "lanlu_plugin_info") (result i32) (i32.const 1024))"#,
        #"  (func (export "lanlu_plugin_info_len") (result i32) (call $strlen (i32.const 1024)))"#,
        #"  (func (export "lanlu_plugin_alloc") (param $len i32) (result i32)"#,
        #"    (local $ptr i32)"#,
        #"    (local.set $ptr (global.get $__lanlu_heap))"#,
        #"    (global.set $__lanlu_heap"#,
        #"      (i32.add (global.get $__lanlu_heap)"#,
        #"        (i32.and (i32.add (local.get $len) (i32.const 7)) (i32.const -8))))"#,
        #"    (local.get $ptr))"#,
        #"  (func (export "lanlu_plugin_free") (param $ptr i32) (param $len i32))"#,
        #"  (func (export "lanlu_plugin_run") (param $ptr i32) (param $len i32) (result i32)"#,
        #"    (i32.const 4096))"#,
        #"  (func (export "lanlu_plugin_result_len") (result i32)"#,
        #"    (call $strlen (i32.const 4096)))"#,
        #"  (func (export "lanlu_plugin_last_error") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_last_error_len") (result i32) (i32.const 0))"#,
        #")"#
    ], delimiter: "\n")
    let workDir = "/tmp/lanlu_wat_compiler_test"
    let result = WasmWatCompiler.compile(wat, workDir)
    @Assert(result.success)
    @Expect(result.error, "")
    @Assert(result.wasm.size > 8)
    @Expect(result.wasm[0], 0x00u8)
    @Expect(result.wasm[1], 0x61u8)
    @Expect(result.wasm[2], 0x73u8)
    @Expect(result.wasm[3], 0x6du8)
    let outWasm = "${workDir}/compiled.wasm"
    let f = File(Path(outWasm), Write)
    try {
        f.write(result.wasm)
        f.flush()
    } finally {
        try { f.close() } catch (_: Exception) {}
    }
    let (okInfo, infoJson, infoErr) = WasmHostBridge.readPluginInfoJson(outWasm)
    @Assert(okInfo)
    @Expect(infoErr, "")
    @Assert(infoJson.contains("ai-echo"))
    let run = WasmHostBridge.runGenericPlugin(0, 0, "ai-echo", "", outWasm, "{}", "", false, wasiHostPath: workDir)
    @Assert(run.success)
    @Assert(run.output.contains("hello from WASIP1"))
    try { if (exists(Path(outWasm))) { remove(Path(outWasm)) } } catch (_: Exception) {}
}

@Test
func wasmWatCompilerRejectsInvalidWatTest(): Unit {
    let result = WasmWatCompiler.compile("(module (func (export \"bad\")", "/tmp/lanlu_wat_compiler_test")
    @Assert(!result.success)
    @Assert(result.error.size > 0)
    let empty = WasmWatCompiler.compile("   ", "/tmp/lanlu_wat_compiler_test")
    @Assert(!empty.success)
}

@Test
func wasmWatCompilerSupportsWasiPreview1ImportTest(): Unit {
    let wat = String.join([
        #"(module"#,
        #"  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))"#,
        #"  (memory (export "memory") 2)"#,
        #"  (global $__lanlu_heap (mut i32) (i32.const 65536))"#,
        #"  (data (i32.const 1024) "{\"name\":\"WASI Echo\",\"namespace\":\"ai-wasi-echo\",\"version\":\"1.0.0\",\"description\":\"WASI P1 example\",\"author\":\"Lanlu AI\",\"type\":\"Script\",\"permissions\":[],\"parameters\":[]}\00")"#,
        #"  (data (i32.const 4096) "{\"success\":true,\"data\":{\"message\":\"wasi ok\"}}\00")"#,
        #"  (data (i32.const 6000) "wasi\0a\00")"#,
        #"  (func $strlen (param $ptr i32) (result i32)"#,
        #"    (local $p i32)"#,
        #"    (local.set $p (local.get $ptr))"#,
        #"    (block $done"#,
        #"      (loop $loop"#,
        #"        (br_if $done (i32.eqz (i32.load8_u (local.get $p))))"#,
        #"        (local.set $p (i32.add (local.get $p) (i32.const 1)))"#,
        #"        (br $loop)))"#,
        #"    (i32.sub (local.get $p) (local.get $ptr)))"#,
        #"  (func (export "lanlu_plugin_info") (result i32) (i32.const 1024))"#,
        #"  (func (export "lanlu_plugin_info_len") (result i32) (call $strlen (i32.const 1024)))"#,
        #"  (func (export "lanlu_plugin_alloc") (param $len i32) (result i32)"#,
        #"    (local $ptr i32)"#,
        #"    (local.set $ptr (global.get $__lanlu_heap))"#,
        #"    (global.set $__lanlu_heap"#,
        #"      (i32.add (global.get $__lanlu_heap)"#,
        #"        (i32.and (i32.add (local.get $len) (i32.const 7)) (i32.const -8))))"#,
        #"    (local.get $ptr))"#,
        #"  (func (export "lanlu_plugin_free") (param $ptr i32) (param $len i32))"#,
        #"  (func (export "lanlu_plugin_run") (param $ptr i32) (param $len i32) (result i32)"#,
        #"    (i32.store (i32.const 16) (i32.const 6000))"#,
        #"    (i32.store (i32.const 20) (i32.const 5))"#,
        #"    (drop (call $fd_write (i32.const 1) (i32.const 16) (i32.const 1) (i32.const 32)))"#,
        #"    (i32.const 4096))"#,
        #"  (func (export "lanlu_plugin_result_len") (result i32) (call $strlen (i32.const 4096)))"#,
        #"  (func (export "lanlu_plugin_last_error") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_last_error_len") (result i32) (i32.const 0))"#,
        #")"#
    ], delimiter: "\n")
    let workDir = "/tmp/lanlu_wat_compiler_test"
    let result = WasmWatCompiler.compile(wat, workDir)
    @Expect(result.error, "")
    @Assert(result.success)
    let outWasm = "${workDir}/wasi_compiled.wasm"
    let f = File(Path(outWasm), Write)
    try {
        f.write(result.wasm)
        f.flush()
    } finally {
        try { f.close() } catch (_: Exception) {}
    }
    let (okInfo, infoJson, infoErr) = WasmHostBridge.readPluginInfoJson(outWasm)
    @Assert(okInfo)
    @Expect(infoErr, "")
    @Assert(infoJson.contains("ai-wasi-echo"))
    let run = WasmHostBridge.runGenericPlugin(0, 0, "ai-wasi-echo", "", outWasm, "{}", "", false, wasiHostPath: workDir)
    @Assert(run.success)
    @Assert(run.output.contains("wasi ok"))
    try { if (exists(Path(outWasm))) { remove(Path(outWasm)) } } catch (_: Exception) {}
}
