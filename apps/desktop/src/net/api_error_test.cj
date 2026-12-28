package lanlu_client_next.net

import std.collection.ArrayList
import std.sync.Mutex

private class ErrorHandlerState {
    var status: UInt16 = 401
    var body: String = ""
    var contentType: String = "application/json"
}

private func captureApiError(action: () -> Unit): (UInt16, String) {
    try {
        action()
    } catch (e: ApiException) {
        return (e.status, e.message)
    } catch (e: Exception) {
        return (0u16, e.message)
    }
    (0u16, "")
}

@Test
func stepUpAndApiErrorsExposeServerMessage(): Unit {
    let state = ErrorHandlerState()
    try (server = FakeHttpServer({ req =>
        if (req.path == "/api/info" && state.contentType == "text/plain") {
            FakeHttpResponse(state.status, body: state.body, contentType: "text/plain")
        } else {
            FakeHttpResponse(state.status, body: state.body)
        }
    })) {
        let api = LanluApi(server.url(""))

        // step-up 密码错误：401 是凭据错误而非会话失效，转成中文提示且不暴露原始 JSON。
        state.status = 401u16
        state.contentType = "application/json"
        state.body = "{\"code\":401,\"message\":\"current password is invalid\"}"
        let (pwStatus, pwMessage) = captureApiError({ => api.stepUpVerifyPassword("wrong") })
        @Expect(pwStatus, 401u16)
        @Expect(pwMessage, "当前密码错误")

        // step-up TOTP/恢复码错误：服务端英文文案本地化。
        state.status = 401u16
        state.body = "{\"code\":401,\"message\":\"invalid totp or recovery code\"}"
        let (totpStatus, totpMessage) = captureApiError({ => api.stepUpVerifyTotp("000000", "") })
        @Expect(totpStatus, 401u16)
        @Expect(totpMessage, "验证码或恢复码错误")

        // 服务端已是中文文案（如本地化网关/测试桩）时原样保留。
        state.status = 401u16
        state.body = "{\"code\":401,\"message\":\"验证码错误\"}"
        let (_, localMessage) = captureApiError({ => api.stepUpVerifyTotp("", "RECOVERY-1") })
        @Expect(localMessage, "验证码错误")

        // 会话失效：保留会话失效文案（由模型层触发登出）。
        state.status = 401u16
        state.body = "{\"code\":401,\"message\":\"current session is invalid\"}"
        let (_, sessionMessage) = captureApiError({ => api.stepUpVerifyTotp("000000", "") })
        @Expect(sessionMessage, "登录状态已失效，请重新登录")

        // 普通非 2xx：checked() 同样取包络 message，不把 JSON 原文丢给界面。
        state.status = 400u16
        state.body = "{\"code\":400,\"message\":\"标题不能为空\"}"
        let (metaStatus, metaMessage) = captureApiError({ => api.updateArchiveMetadata("ARC_1", "{}") })
        @Expect(metaStatus, 400u16)
        @Expect(metaMessage, "标题不能为空")

        // checkedBody() 的非 2xx 与纯文本错误体。
        state.status = 500u16
        state.body = "{\"code\":500,\"message\":\"service unavailable\"}"
        let (infoStatus, infoMessage) = captureApiError({ => api.info() })
        @Expect(infoStatus, 500u16)
        @Expect(infoMessage, "service unavailable")

        state.status = 502u16
        state.contentType = "text/plain"
        state.body = "Bad Gateway"
        let (proxyStatus, proxyMessage) = captureApiError({ => api.info() })
        @Expect(proxyStatus, 502u16)
        @Expect(proxyMessage, "Bad Gateway")
    }
}

@Test
func compositeArchiveIdsArePercentEncodedAndTankErrorsSurface(): Unit {
    let lock = Mutex()
    let paths = ArrayList<String>()
    try (server = FakeHttpServer({ req =>
        synchronized(lock) {
            paths.add("${req.method} ${req.path}")
        }
        if (req.method == "GET" && req.path.startsWith("/api/tankoubons/")) {
            return FakeHttpResponse(200, body: "{\"error\":\"plugin boom\",\"success\":0}")
        }
        if (req.method == "GET" && req.path.contains("/metadata")) {
            return FakeHttpResponse(200, body: "{\"arcid\":\"source:demo:a/b?c d\",\"title\":\"Remote\"}")
        }
        if (req.method == "GET" && req.path.contains("/files")) {
            return FakeHttpResponse(200, body: "{\"pages\":[]}")
        }
        if (req.method == "GET" && req.path.contains("/tankoubons")) {
            return FakeHttpResponse(200, body: "{\"data\":[],\"total\":0}")
        }
        FakeHttpResponse(200, body: "{}")
    })) {
        let api = LanluApi(server.url(""))
        let id = "source:demo:a/b?c d"
        let encoded = "source%3Ademo%3Aa%2Fb%3Fc%20d"
        let meta = api.metadata(id)
        @Expect(meta.title, "Remote")
        let _ = api.files(id)
        let _ = api.listArchiveTankoubons(id)
        api.setFavorite(id, true)
        api.setProgress(id, 3)
        @Expect(api.pageUrl(id, "p/1.jpg"), "/api/archives/${encoded}/page?path=p%2F1.jpg")
        let tankId = "source:demo:t/1?x y"
        let encodedTank = "source%3Ademo%3At%2F1%3Fx%20y"
        // source 合集元数据插件失败时服务端返回 HTTP 200 + error 包络：必须抛错而非空合集。
        let (tankStatus, tankMessage) = captureApiError({ => api.getTankoubon(tankId) })
        @Expect(tankStatus, 0u16)
        @Expect(tankMessage, "plugin boom")
        api.setTankFavorite(tankId, true)
        let expected = ArrayList<String>()
        expected.add("GET /api/archives/${encoded}/metadata")
        expected.add("GET /api/archives/${encoded}/files")
        expected.add("GET /api/archives/${encoded}/tankoubons")
        expected.add("PUT /api/archives/${encoded}/favorite")
        expected.add("PUT /api/archives/${encoded}/progress/3")
        expected.add("GET /api/tankoubons/${encodedTank}/metadata")
        expected.add("PUT /api/tankoubons/${encodedTank}/favorite")
        synchronized(lock) {
            for (want in expected) {
                var found = false
                for (p in paths) {
                    if (p == want) {
                        found = true
                        break
                    }
                }
                @Expect(found, true)
            }
        }
        // 缓存失效前缀与请求路径同样使用百分号编码后的实体 id。
        let prefixes = invalidatedResponsePrefixes("archive-favorite", "source:demo:a/b")
        @Expect(prefixes[0], "/api/archives/source%3Ademo%3Aa%2Fb/metadata")
    }
}
