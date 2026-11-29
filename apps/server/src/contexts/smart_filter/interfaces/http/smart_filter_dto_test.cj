package lanlu.contexts.smart_filter.interfaces.http

import std.unittest.*
import std.unittest.testmacro.*
import lanlu.shared.utils.JsonCodec

/**
 * P0 smart_filter 端点 DTO 反序列化单测（issue #25）。
 */
@Test
func smartFilterUpsertReqDtoTest(): Unit {
    let req = JsonCodec.decode<SmartFilterUpsertReq>(#"{
        "name":" 最近更新 ",
        "translations":{"zh":"最近更新","en":"Recently updated"},
        "icon":"clock",
        "query":"sort:date",
        "sort_by":"updated_at",
        "sort_order":"desc",
        "date_from":"2026-01-01",
        "date_to":"2026-12-31",
        "newonly":"true",
        "untaggedonly":"0",
        "sort_order_num":"3",
        "enabled":"1",
        "unknown_field":"ignored"
    }"#)
    @Expect(req.name, " 最近更新 ")
    @Expect(req.translations, #"{"zh":"最近更新","en":"Recently updated"}"#)
    @Expect(req.icon, "clock")
    @Expect(req.query, "sort:date")
    @Expect(req.sortBy, "updated_at")
    @Expect(req.sortOrder, "desc")
    @Expect(req.dateFrom, "2026-01-01")
    @Expect(req.dateTo, "2026-12-31")
    @Assert(req.newOnly)
    @Assert(!req.untaggedOnly)
    @Expect(req.sortOrderNum, 3)
    @Assert(req.enabled)
}

@Test
func smartFilterUpsertReqDefaultsTest(): Unit {
    let req = JsonCodec.decode<SmartFilterUpsertReq>(#"{"name":"x"}"#)
    @Expect(req.translations, "{}")
    @Expect(req.sortBy, "")
    @Assert(!req.newOnly)
    @Assert(!req.enabled)
    @Expect(req.sortOrderNum, 0)
}
