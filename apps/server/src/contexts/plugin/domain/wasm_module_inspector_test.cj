package lanlu.contexts.plugin.domain

@Test
func wasmModuleInspectorExtractsImportsAndExportsTest(): Unit {
    let wat = String.join([
        #"(module"#,
        #"  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))"#,
        #"  (import "wasmedge_host" "host_log" (func $host_log (param i32 i32 i32) (result i32)))"#,
        #"  (memory (export "memory") 2)"#,
        #"  (func (export "lanlu_plugin_info") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_info_len") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_alloc") (param i32) (result i32) (i32.const 1024))"#,
        #"  (func (export "lanlu_plugin_free") (param i32 i32))"#,
        #"  (func (export "lanlu_plugin_run") (param i32 i32) (result i32) (i32.const 4096))"#,
        #"  (func (export "lanlu_plugin_result_len") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_last_error") (result i32) (i32.const 0))"#,
        #"  (func (export "lanlu_plugin_last_error_len") (result i32) (i32.const 0))"#,
        #")"#
    ], delimiter: "\n")
    let result = WasmWatCompiler.compile(wat, "/tmp/lanlu_module_inspector_test")
    @Assert(result.success)
    let summary = WasmModuleInspector.inspect(result.wasm)
    @Expect(summary.error, "")
    @Assert(summary.imports.size == 2)
    @Expect(summary.imports[0], "wasi_snapshot_preview1.fd_write")
    @Expect(summary.imports[1], "wasmedge_host.host_log")
    @Assert(summary.exports.toArray().contains("memory"))
    @Assert(summary.exports.toArray().contains("lanlu_plugin_run"))
    @Expect(WasmModuleInspector.validatePluginAbi(summary), "")
}

@Test
func wasmModuleInspectorRejectsMissingExportsAndUnknownImportsTest(): Unit {
    let minimalWat = String.join([
        #"(module"#,
        #"  (import "env" "evil" (func $evil))"#,
        #"  (memory (export "memory") 1)"#,
        #"  (func (export "lanlu_plugin_info") (result i32) (i32.const 0))"#,
        #")"#
    ], delimiter: "\n")
    let compiled = WasmWatCompiler.compile(minimalWat, "/tmp/lanlu_module_inspector_test")
    @Assert(compiled.success)
    let summary = WasmModuleInspector.inspect(compiled.wasm)
    @Expect(summary.error, "")
    @Expect(summary.imports.size, 1)
    let err = WasmModuleInspector.validatePluginAbi(summary)
    @Assert(err.size > 0)
    @Assert(err.contains("缺少导出") || err.contains("不支持的导入模块"))

    let badMagic = WasmModuleInspector.inspect([0u8, 1u8, 2u8])
    @Assert(badMagic.error.size > 0)
}
