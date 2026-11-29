package lanlu.contexts.user.interfaces.http

import std.unittest.*
import std.unittest.testmacro.*
import lanlu.shared.utils.JsonCodec

/**
 * P0 auth 端点 DTO 反序列化单测（issue #25）。
 * 字段名/裁剪/未知字段容错是 wire 契约的一部分，不能靠集成测试兜底。
 */
@Test
func authCredentialsReqDtoTest(): Unit {
    let req = JsonCodec.decode<AuthCredentialsReq>(
        #"{"username":"  alice  ","password":" secret ","tokenName":"  login  ","unknown":123}"#
    )
    @Expect(req.username, "alice")
    @Expect(req.password, " secret ")
    @Expect(req.tokenName, "login")
}

@Test
func authCreateUserReqDtoTest(): Unit {
    let admin = JsonCodec.decode<CreateUserReq>(#"{"username":" bob ","isAdmin":"true"}"#)
    @Expect(admin.username, "bob")
    @Assert(admin.isAdmin)

    let normal = JsonCodec.decode<CreateUserReq>(#"{"username":"carol","isAdmin":"0"}"#)
    @Expect(normal.username, "carol")
    @Assert(!normal.isAdmin)
}

@Test
func authTokenAndPasswordReqDtoTest(): Unit {
    let token = JsonCodec.decode<TokenNameReq>(#"{"name":"  ci  "}"#)
    @Expect(token.name, "ci")

    let password = JsonCodec.decode<NewPasswordReq>(
        #"{"newPassword":"new-secret","currentPassword":"old-secret"}"#
    )
    @Expect(password.newPassword, "new-secret")
    @Expect(password.currentPassword, "old-secret")

    let stepUp = JsonCodec.decode<StepUpPasswordReq>(#"{"password":"p"}"#)
    @Expect(stepUp.password, "p")
}
