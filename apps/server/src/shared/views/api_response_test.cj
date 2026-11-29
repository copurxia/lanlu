package lanlu.shared.views

import std.unittest.*
import std.unittest.testmacro.*
import lanlu.shared.utils.JsonCodec

/**
 * P0 响应 envelope DTO 序列化单测（issue #25）。
 * 所有 P0 端点共用 ApiResponse 的 code/message/data 三元结构。
 */
@Test
func apiResponseEnvelopeSerializationTest(): Unit {
    let none = JsonCodec.encode<ApiResponse<String>>(ApiResponse<String>(404, "not found", None))
    @Expect(none, #"{"code":404,"message":"not found","data":null}"#)

    let some = JsonCodec.encode<ApiResponse<String>>(ApiResponse<String>(200, "ok", Some("payload")))
    @Expect(some, #"{"code":200,"message":"ok","data":"payload"}"#)
}
