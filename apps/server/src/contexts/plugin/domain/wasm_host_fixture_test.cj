package lanlu.contexts.plugin.domain

import std.unittest.*
import std.unittest.testmacro.*
import std.fs.{File, Path}

/**
 * WASM host-call fixture（issue #25）。
 *
 * 不需要 WasmEdge 运行时：直接走 `handleHostCall` 的 JSON 解析 → 方法分发 →
 * handler 返回链路。fixture 内的 params 字段顺序/内容必须原样到达 handler，
 * 用于防 issue #13 类「占位符/字段错位」回归（当时 INSERT 的 ::jsonb 落错列）。
 */
@Test
func wasmHostCallFixturePassesParamsVerbatimTest(): Unit {
    let fixturePath = "fixtures/wasm_host_call.request.json"
    let request = String.fromUtf8(File.readFrom(Path(fixturePath))).trimAscii()
    @Assert(request.contains("\"method\":\"lanlu.test.echo_fixture\""))

    WasmHostBridge.registerHostMethod("lanlu.test.echo_fixture", { ctx =>
        (true, ctx.effectiveParams, "")
    })

    let (ok, response, error) = WasmHostBridge.handleHostCall(0, request)
    @Assert(ok)
    @Expect(error, "")
    @Expect(
        response,
        #"{"placeholder_order":["$1","$2","$3"],"has_schema":true,"parameters":{"k":"v"}}"#
    )
}

@Test
func wasmHostCallFixtureDefaultsAndErrorsTest(): Unit {
    WasmHostBridge.registerHostMethod("lanlu.test.echo_fixture", { ctx =>
        (true, ctx.effectiveParams, "")
    })

    let (okDefault, params, _) = WasmHostBridge.handleHostCall(
        0,
        "{\"method\":\"lanlu.test.echo_fixture\"}"
    )
    @Assert(okDefault)
    @Expect(params, "{}")

    let (okMissing, _, missingErr) = WasmHostBridge.handleHostCall(
        0,
        "{\"method\":\"lanlu.test.missing\",\"params\":{}}"
    )
    @Assert(!okMissing)
    @Assert(missingErr.contains("unknown method: lanlu.test.missing"))

    let (okEmpty, _, emptyErr) = WasmHostBridge.handleHostCall(0, "")
    @Assert(!okEmpty)
    @Expect(emptyErr, "empty host request")

    let (okInvalid, _, invalidErr) = WasmHostBridge.handleHostCall(0, "not-json")
    @Assert(!okInvalid)
    @Expect(invalidErr, "invalid host request")
}
