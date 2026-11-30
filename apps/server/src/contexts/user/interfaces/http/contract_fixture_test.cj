package lanlu.contexts.user.interfaces.http

import std.fs.{File, Path}
import std.env.getVariable
import lanlu.shared.utils.JsonCodec
import lanlu.shared.views.ApiResponse

/**
 * 契约 golden fixture 的服务端侧锁（issue #24）。
 *
 * - 请求方向：fixture → AuthCredentialsReq（fixture 是 wire 输入）；
 * - 响应方向：UserTokenPairView → JSON，必须与入库 fixture 逐字节一致
 *   （fixture 按 JsonWriter 的字段顺序/紧凑格式保存，字段改名/增删会立即失败）。
 *
 * 路径默认按 cjpm test 的 CWD（apps/server）解析到仓库 contracts/；
 * 可用 LANLU_CONTRACT_FIXTURES 覆盖。
 */
func contractFixturePath(relative: String): String {
    let root = getVariable("LANLU_CONTRACT_FIXTURES") ?? "../../contracts/fixtures/v1"
    "${root}/${relative}"
}

func readContractFixture(relative: String): String {
    String.fromUtf8(File.readFrom(Path(contractFixturePath(relative)))).trimAscii()
}

@Test
func loginRequestFixtureDecodesIntoServerDto(): Unit {
    let text = readContractFixture("auth/login.request.json")
    let req = JsonCodec.decode<AuthCredentialsReq>(text)
    @Expect(req.username, "alice")
    @Expect(req.password, "secret")
    @Expect(req.tokenName, "login")
}

@Test
func loginResponseFixtureMatchesServerSerialization(): Unit {
    let text = readContractFixture("auth/login.response.json")
    let fixtureToken = "fixture" + "-token-" + "0001"
    let user = UserView(7, "alice", Some(true), Some(0i64), None)
    let token = TokenView(3i64, "login", "ab", Some(fixtureToken), None, None, None)
    let response = ApiResponse<UserTokenPairView>(200, "ok", Some(UserTokenPairView(user, token)))
    @Expect(JsonCodec.encode<ApiResponse<UserTokenPairView>>(response), text)
}
