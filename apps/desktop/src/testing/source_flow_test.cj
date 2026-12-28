package lanlu_client_next.testing

import lanlu_client_next.app.{Page, pageEquals}
import lanlu_client_next.net.LanluApi
import std.collection.ArrayList
import std.convert.Parsable
import std.io.{ByteBuffer, readToEnd}
import std.sync.Mutex

private func sourceTestEnterText(app: AppHarness, testId: String, text: String): Unit {
    app.harness.getByTestId(testId).click()
    app.harness.run()
    app.harness.typeText(text)
    app.harness.run()
}

private class SourceFakeState {
    let lock = Mutex()
    var libraryAdded = false
    let libraryBodies = ArrayList<String>()
    let searchBodies = ArrayList<String>()
    let actionCalls = ArrayList<String>()
    var searchRequests = 0
    var libraryGets = 0
}

private class SourceFake {
    private let state = SourceFakeState()

    func libraryGets(): Int64 {
        synchronized (state.lock) {
            return state.libraryGets
        }
    }

    func searchRequests(): Int64 {
        synchronized (state.lock) {
            return state.searchRequests
        }
    }

    func libraryBodies(): ArrayList<String> {
        synchronized (state.lock) {
            let copy = ArrayList<String>()
            for (b in state.libraryBodies) {
                copy.add(b)
            }
            return copy
        }
    }

    func requestBodyContaining(fragment: String): Bool {
        synchronized (state.lock) {
            for (b in state.searchBodies) {
                if (b.contains(fragment)) {
                    return true
                }
            }
            for (b in state.libraryBodies) {
                if (b.contains(fragment)) {
                    return true
                }
            }
            for (b in state.actionCalls) {
                if (b.contains(fragment)) {
                    return true
                }
            }
            return false
        }
    }

    private func homeItemsPage1(): String {
        "[{\"source_namespace\":\"demo\",\"remote_id\":\"r1\",\"kind\":\"archive\"," +
            "\"title\":\"Remote One\",\"subtitle\":\"sub\",\"cover\":\"https://img.example/cover.png\"," +
            "\"tags\":[\"t1\"],\"description\":\"desc\",\"page_count\":10}," +
            "{\"source_namespace\":\"demo\",\"remote_id\":\"t1\",\"kind\":\"tankoubon\",\"title\":\"Remote Tank\"," +
            "\"cover\":\"https://img.example/tank.png\",\"children\":[{\"source_namespace\":\"demo\"," +
            "\"remote_id\":\"c1\",\"kind\":\"archive\",\"title\":\"Child\",\"page_count\":2}]}]"
    }

    private func homeItemsPage2(): String {
        "[{\"source_namespace\":\"demo\",\"remote_id\":\"r2\",\"kind\":\"archive\"," +
            "\"title\":\"Remote Two\",\"page_count\":5}]"
    }

    func handle(req: FakeRequest): FakeResponse {
        let path = req.path
        let method = req.method
        if (method == "GET" && path == "/api/admin/source-plugins") {
            return FakeResponse(200,
                body: "[{\"namespace\":\"off\",\"name\":\"Disabled\",\"enabled\":false}," +
                    "{\"namespace\":\"demo\",\"name\":\"Demo Source\",\"version\":\"1.0\",\"enabled\":true}]")
        }
        if (method == "POST" && path == "/api/admin/source-plugins/demo/action/source_filters") {
            synchronized (state.lock) {
                state.actionCalls.add("filters:" + req.body)
            }
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":{\"filters\":[" +
                    "{\"key\":\"tag\",\"label\":\"Tag\",\"type\":\"multi-select\",\"options\":[{\"label\":\"Tag A\",\"value\":\"a\"}]}," +
                    "{\"key\":\"only\",\"label\":\"Only\",\"type\":\"toggle\"}," +
                    "{\"key\":\"q\",\"label\":\"Keyword\",\"type\":\"text\"}," +
                    "{\"key\":\"pages\",\"label\":\"Pages\",\"type\":\"range\"}," +
                    "{\"key\":\"lang\",\"label\":\"Language\",\"type\":\"select\",\"options\":[{\"label\":\"English\",\"value\":\"en\"},{\"label\":\"Chinese\",\"value\":\"zh\"}]}]}}")
        }
        if (method == "POST" && path == "/api/admin/source-plugins/demo/action/source_home") {
            synchronized (state.lock) {
                state.searchBodies.add(req.body)
            }
            if (req.body.contains("\"page\":2")) {
                return FakeResponse(200,
                    body: "{\"success\":true,\"data\":{\"items\":" + homeItemsPage2() + ",\"next_page\":0}}")
            }
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":{\"items\":" + homeItemsPage1() + ",\"next_page\":2}}")
        }
        if (method == "POST" && path == "/api/admin/source-plugins/demo/action/source_search") {
            synchronized (state.lock) {
                state.searchBodies.add(req.body)
            }
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":{\"items\":[{\"source_namespace\":\"demo\"," +
                    "\"remote_id\":\"rs\",\"kind\":\"archive\",\"title\":\"Remote Search\",\"page_count\":7}," +
                    "],\"next_page\":0}}")
        }
        if (method == "GET" && path == "/api/source-library") {
            synchronized (state.lock) {
                state.libraryGets += 1
                if (!state.libraryAdded) {
                    return FakeResponse(200, body: "{\"success\":true,\"data\":[]}")
                }
            }
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":[{\"id\":1,\"source_id\":\"source:demo:r1\"," +
                    "\"source_namespace\":\"demo\",\"remote_id\":\"r1\",\"kind\":\"archive\"," +
                    "\"category_id\":1,\"title\":\"Remote One\",\"description\":\"desc\"," +
                    "\"tags\":[\"t1\"],\"cover\":\"https://img.example/cover.png\",\"page_count\":10}]}")
        }
        if (method == "POST" && path == "/api/source-library") {
            synchronized (state.lock) {
                state.libraryBodies.add(req.body)
                state.libraryAdded = true
            }
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":{\"item\":{\"id\":1,\"source_id\":\"source:demo:r1\"," +
                    "\"source_namespace\":\"demo\",\"remote_id\":\"r1\",\"kind\":\"archive\"," +
                    "\"category_id\":1,\"title\":\"Remote One\",\"page_count\":10}}}")
        }
        if (method == "GET" && path == "/api/categories") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[{\"id\":1,\"catid\":\"cat1\"," +
                    "\"name\":\"Cat One\",\"archive_count\":2}]}")
        }
        if (method == "GET" && path.startsWith("/api/search")) {
            synchronized (state.lock) {
                state.searchRequests += 1
            }
            return FakeResponse(200,
                body: "{\"data\":[{\"arcid\":\"ARC_BASE\",\"title\":\"Base Item\",\"pagecount\":3," +
                    "\"progress\":0,\"isnew\":false,\"isfavorite\":false,\"archivetype\":\"image\"," +
                    "\"assets\":{\"cover\":0}}],\"page\":1,\"pageSize\":40,\"recordsFiltered\":1,\"recordsTotal\":1}")
        }
        FakeResponse(200, body: "{}")
    }
}

@Test
func sourcePageBrowseFilterSearchPaginationAndAddToCategory(): Unit {
    let fake = SourceFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", token: "tok-1")
    try {
        app.open(Page.Source)
        let opened = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)})
        @Expect(opened, true)
        let loaded = app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2 && app.model.sourceFilters.value.size == 5})
        @Expect(loaded, true)
        // 只保留启用插件，且默认选中第一个启用插件。
        @Expect(app.model.sourcePlugins.value.size, 1)
        @Expect(app.model.sourcePlugins.value[0].namespace, "demo")
        @Expect(app.model.selectedSourcePlugin(), "demo")
        @Expect(app.model.sourceItems.value[0].remoteId, "r1")
        @Expect(app.model.sourceItems.value[1].kind, "tankoubon")
        @Expect(app.model.sourceHasNext.value, true)
        @Expect(fake.requestBodyContaining("\"page\":1"), true)
        @Expect(fake.requestBodyContaining("\"sort\":\"date\""), true)

        // 搜索：输入关键词并点搜索按钮，请求切到 source_search 并带上 query。
        sourceTestEnterText(app, "source.search", "foo")
        app.harness.getByTestId("source.search.submit").click()
        let searched = app.pumpUntil({=> app.model.sourceItems.value.size == 1 &&
            app.model.sourceItems.value[0].remoteId == "rs" && !app.model.sourceLoading.value})
        @Expect(searched, true)
        @Expect(fake.requestBodyContaining("\"query\":\"foo\""), true)
        @Expect(app.model.sourceHasNext.value, false)

        // 清空搜索并切到动态过滤条件：multi-select / toggle / range。
        app.model.sourceSearchText.value = ""
        app.model.clearSourceFilters()
        app.settle()
        app.harness.getByTestId("source.filter.tag.a").click()
        let filtered = app.pumpUntil({=> app.model.sourceFilterValues.value.get("tag") == Some("a") &&
            !app.model.sourceLoading.value && app.model.sourceItems.value.size == 2})
        @Expect(filtered, true)
        @Expect(fake.requestBodyContaining("\"tag\":\"a\""), true)
        // 单选过滤（select）提供「全部」chip：选中后生效，点全部清空该过滤条件。
        app.harness.getByTestId("source.filter.lang.en").click()
        let langFiltered = app.pumpUntil({=> app.model.sourceFilterValues.value.get("lang") == Some("en") &&
            !app.model.sourceLoading.value})
        @Expect(langFiltered, true)
        @Expect(fake.requestBodyContaining("\"lang\":\"en\""), true)
        app.harness.getByTestId("source.filter.lang.all").click()
        let langCleared = app.pumpUntil({=> app.model.sourceFilterValues.value.get("lang").isNone() &&
            !app.model.sourceLoading.value})
        @Expect(langCleared, true)
        app.harness.getByTestId("source.filter.only.toggle").click()
        let toggled = app.pumpUntil({=> app.model.sourceFilterValues.value.get("only") == Some("1") &&
            !app.model.sourceLoading.value})
        @Expect(toggled, true)
        @Expect(fake.requestBodyContaining("\"only\":\"1\""), true)
        // 文本过滤：输入草稿 → 应用 → 服务端请求带 q。
        sourceTestEnterText(app, "source.filter.q.input", "draft")
        app.harness.getByTestId("source.filter.q.apply").click()
        let textApplied = app.pumpUntil({=> app.model.sourceFilterValues.value.get("q") == Some("draft") &&
            !app.model.sourceLoading.value})
        @Expect(textApplied, true)
        @Expect(fake.requestBodyContaining("\"q\":\"draft\""), true)
        // 范围过滤：min/max 输入 → 应用。
        sourceTestEnterText(app, "source.filter.pages.min", "1")
        sourceTestEnterText(app, "source.filter.pages.max", "5")
        app.harness.getByTestId("source.filter.pages.apply").click()
        let ranged = app.pumpUntil({=> app.model.sourceFilterValues.value.get("pages") == Some("1,5") &&
            !app.model.sourceLoading.value})
        @Expect(ranged, true)
        @Expect(fake.requestBodyContaining("\"pages\":\"1,5\""), true)
        app.harness.getByTestId("source.filters.clear").click()
        let cleared = app.pumpUntil({=> app.model.sourceFilterValues.value.size == 0 && !app.model.sourceLoading.value})
        @Expect(cleared, true)
        // 清空过滤条件后，文本/范围输入框草稿同步复位为空。
        @Expect(app.harness.getByTestId("source.filter.q.input").value, "")
        @Expect(app.harness.getByTestId("source.filter.pages.min").value, "")
        @Expect(app.harness.getByTestId("source.filter.pages.max").value, "")

        // 分页：下一页拉到 r2，再上一页回到 r1。
        app.harness.getByTestId("source.next").click()
        let page2 = app.pumpUntil({=> app.model.sourcePage.value == 2 && app.model.sourceItems.value.size == 1 &&
            app.model.sourceItems.value[0].remoteId == "r2" && !app.model.sourceLoading.value})
        @Expect(page2, true)
        @Expect(app.model.sourceHasNext.value, false)
        app.harness.getByTestId("source.prev").click()
        let page1 = app.pumpUntil({=> app.model.sourcePage.value == 1 && app.model.sourceItems.value.size == 2 &&
            !app.model.sourceLoading.value})
        @Expect(page1, true)

        // 多选批量添加到分类：分类加载后自动预选唯一分类，确认后逐条 upsert。
        app.harness.getByTestId("source.select.enter").click()
        app.settle()
        @Expect(app.model.sourceSelectionMode.value, true)
        app.harness.getByTestId("source.select.all").click()
        app.settle()
        @Expect(app.model.sourceSelectedCount(), 2)
        app.harness.getByTestId("source.batch.add").click()
        let dialogOpen = app.pumpUntil({=> app.model.sourceDialogOpen.value && app.model.categories.value.size == 1 &&
            app.model.sourceDialogCategoryId.value == 1})
        @Expect(dialogOpen, true)
        app.harness.getByTestId("source.dialog.confirm").click()
        let added = app.pumpUntil({=> !app.model.sourceDialogOpen.value && !app.model.sourceSubmitting.value &&
            app.model.sourceLibraryItems.value.size == 1})
        @Expect(added, true)
        @Expect(fake.libraryBodies().size, 2)
        @Expect(fake.requestBodyContaining("\"remote_id\":\"r1\""), true)
        @Expect(fake.requestBodyContaining("\"remote_id\":\"t1\""), true)
        @Expect(fake.requestBodyContaining("\"kind\":\"tankoubon\""), true)
        @Expect(fake.requestBodyContaining("\"category_id\":1"), true)
        @Expect(fake.requestBodyContaining("\"cover\":\"https://img.example/cover.png\""), true)
        @Expect(app.model.sourceSelectionMode.value, false)

        // 来源库合并：选中分类后搜索首屏把来源库条目置顶合并。
        app.model.selectCategory(1)
        let merged = app.pumpUntil({=> app.model.items.value.size >= 2 &&
            app.model.items.value[0].arcid == "source:demo:r1" && app.model.items.value[0].coverUrl == "https://img.example/cover.png" &&
            app.model.items.value[1].arcid == "ARC_BASE"})
        @Expect(merged, true)
        @Expect(fake.searchRequests() >= 1, true)
        @Expect(fake.libraryGets() >= 1, true)
    } finally {
        app.close()
    }
}

@Test
func titlebarOnlineSourcesNavOpensSourcePage(): Unit {
    let app = AppHarness.offline(fixture: "library", language: "zh")
    try {
        app.settle()
        let nav = app.harness.getByTestId("nav.sources")
        @Expect(nav.isEnabled, true)
        nav.click()
        let opened = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)})
        @Expect(opened, true)
        @Expect(app.model.navIndex(), 2)
        let selected = app.harness.getByTestId("nav.sources")
        @Expect(selected.isSelected, true)
        // 在线源页在无会话时显示空态而不是卡死。
        @Expect(app.model.sourcePluginsLoaded.value, false)
    } finally {
        app.close()
    }
}

@Test
func sourceCardReadLinkOpensReader(): Unit {
    let fake = SourceFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", token: "tok-1")
    try {
        app.open(Page.Source)
        let opened = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)})
        @Expect(opened, true)
        let loaded = app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2})
        @Expect(loaded, true)
        // 档案卡直接「开始阅读」跳到对应 source 档案的阅读器；卡片操作行位于网格视口下沿，先滚动到可见位置。
        app.harness.scrollBy(0.0, -240.0, x: 600.0, y: 700.0)
        app.settle()
        app.harness.getByTestId("source.read.demo:r1").click()
        let reading = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Reader("source:demo:r1", 1)) &&
                app.model.readerArcid == "source:demo:r1"
        })
        @Expect(reading, true)
        // 合集卡「开始阅读」跳到首个 archive 子项。
        app.model.openSources()
        let reopened = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)})
        @Expect(reopened, true)
        let reloaded = app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2})
        @Expect(reloaded, true)
        app.harness.scrollBy(0.0, -240.0, x: 600.0, y: 700.0)
        app.settle()
        app.harness.getByTestId("source.read.demo:t1").click()
        let tankReading = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Reader("source:demo:c1", 1)) &&
                app.model.readerArcid == "source:demo:c1"
        })
        @Expect(tankReading, true)
    } finally {
        app.close()
    }
}

private class RemoteProbe {
    let lock = Mutex()
    var externalAuth = "unset"
    var localAuth = "unset"
    var externalHits = 0
    var localHits = 0
}

@Test
func remoteImageDownloadUsesExternalClientWithoutBearer(): Unit {
    let probe = RemoteProbe()
    let external = FakeServer(
        {
            req =>
                synchronized (probe.lock) {
                    probe.externalAuth = req.header("authorization")
                    probe.externalHits += 1
                }
                FakeResponse(200, body: "REMOTE-BYTES", contentType: "image/png")
        }
    )
    let local = FakeServer(
        {
            req =>
                synchronized (probe.lock) {
                    probe.localAuth = req.header("authorization")
                    probe.localHits += 1
                }
                FakeResponse(200, body: "LOCAL-BYTES", contentType: "image/png")
        }
    )
    let api = LanluApi(local.url(""))
    api.setToken("secret-token")
    try {
        let out = ByteBuffer()
        let n = api.downloadRemoteTo(external.url("/cover.png"), out)
        @Expect(n, 12)
        @Expect(String.fromUtf8(readToEnd(out)), "REMOTE-BYTES")
        let out2 = ByteBuffer()
        let n2 = api.downloadRemoteTo("/api/assets/1", out2)
        @Expect(n2, 11)
        @Expect(String.fromUtf8(readToEnd(out2)), "LOCAL-BYTES")
        synchronized (probe.lock) {
            @Expect(probe.externalHits, 1)
            @Expect(probe.localHits, 1)
            @Expect(probe.externalAuth, "")
            @Expect(probe.localAuth, "Bearer secret-token")
        }
    } finally {
        api.close()
        external.close()
        local.close()
    }
}

private class SourceDetailFakeState {
    let lock = Mutex()
    var metaOk = false
    var metaRequests = 0
    var filesRequests = 0
    let paths = ArrayList<String>()
}

private class SourceDetailFake {
    private let state = SourceDetailFakeState()
    private let archiveEnc = "source%3Ademo%3Aa%2Fb%3Fc%20d"
    private let tankEnc = "source%3Ademo%3At%2F1%3Fx%20y"
    private let childEnc = "source%3Ademo%3Ac%2F2%3Fz"

    func setMetaOk(ok: Bool): Unit {
        synchronized(state.lock) {
            state.metaOk = ok
        }
    }

    func metaRequests(): Int64 {
        synchronized(state.lock) {
            return state.metaRequests
        }
    }

    func filesRequests(): Int64 {
        synchronized(state.lock) {
            return state.filesRequests
        }
    }

    func pathsMatching(fragment: String): Int64 {
        synchronized(state.lock) {
            var n: Int64 = 0
            for (p in state.paths) {
                if (p.contains(fragment)) {
                    n += 1
                }
            }
            return n
        }
    }

    func hasPathStarting(fragment: String): Bool {
        synchronized(state.lock) {
            for (p in state.paths) {
                if (p.startsWith(fragment)) {
                    return true
                }
            }
            return false
        }
    }

    private func sourceItemsJson(): String {
        "[{\"source_namespace\":\"demo\",\"remote_id\":\"a/b?c d\",\"kind\":\"archive\"," +
            "\"title\":\"Remote Path\",\"subtitle\":\"sub\",\"cover\":\"https://img.example/cover.png\"," +
            "\"tags\":[\"t1\"],\"description\":\"desc\",\"page_count\":12}," +
            "{\"source_namespace\":\"demo\",\"remote_id\":\"t/1?x y\",\"kind\":\"tankoubon\"," +
            "\"title\":\"Remote Tank\",\"cover\":\"https://img.example/tank.png\",\"children\":[]}]"
    }

    private func archiveMetaJson(title: String): String {
        "{\"arcid\":\"source:demo:a/b?c d\",\"title\":\"" + title +
            "\",\"description\":\"fresh desc\",\"pagecount\":12,\"progress\":2,\"isnew\":true," +
            "\"isfavorite\":false,\"archivetype\":\"image\",\"assets\":{\"cover\":0}}"
    }

    private func memberSearchJson(): String {
        "{\"data\":[{\"arcid\":\"source:demo:c/2?z\",\"title\":\"Child One\",\"pagecount\":12," +
            "\"progress\":5,\"isnew\":false,\"isfavorite\":false,\"archivetype\":\"image\"," +
            "\"cover_url\":\"https://img.example/child.png\",\"assets\":{\"cover\":0}}]," +
            "\"page\":1,\"pageSize\":256,\"recordsFiltered\":1,\"recordsTotal\":1}"
    }

    func handle(req: FakeRequest): FakeResponse {
        let path = req.path
        let method = req.method
        synchronized(state.lock) {
            state.paths.add("${method} ${path}")
            if (method == "GET" && path.startsWith("/api/archives/${archiveEnc}/metadata")) {
                state.metaRequests += 1
            }
            if (method == "GET" && path.startsWith("/api/archives/${archiveEnc}/files")) {
                state.filesRequests += 1
            }
        }
        if (method == "GET" && path == "/api/admin/source-plugins") {
            return FakeResponse(200,
                body: "[{\"namespace\":\"demo\",\"name\":\"Demo Source\",\"enabled\":true}]")
        }
        if (method == "POST" && path == "/api/admin/source-plugins/demo/action/source_home") {
            return FakeResponse(200,
                body: "{\"success\":true,\"data\":{\"items\":" + sourceItemsJson() + ",\"next_page\":0}}")
        }
        if (method == "POST" && path == "/api/admin/source-plugins/demo/action/source_filters") {
            return FakeResponse(200, body: "{\"success\":true,\"data\":{\"filters\":[]}}")
        }
        if (method == "GET" && path == "/api/source-library") {
            return FakeResponse(200, body: "{\"success\":true,\"data\":[]}")
        }
        if (method == "GET" && path == "/api/categories") {
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":[]}")
        }
        if (method == "GET" && path.startsWith("/api/archives/${archiveEnc}/metadata")) {
            var ok = false
            synchronized(state.lock) {
                ok = state.metaOk
            }
            if (!ok) {
                return FakeResponse(500, body: "{\"code\":500,\"message\":\"remote source down\"}")
            }
            return FakeResponse(200, body: archiveMetaJson("Remote Fresh"))
        }
        if (method == "GET" && path.startsWith("/api/archives/${archiveEnc}/files")) {
            return FakeResponse(200, body: "{\"pages\":[]}")
        }
        if (method == "GET" && path.startsWith("/api/archives/${childEnc}/files")) {
            return FakeResponse(200, body: "{\"pages\":[]}")
        }
        if (method == "GET" && path.startsWith("/api/archives/${childEnc}/metadata")) {
            return FakeResponse(200,
                body: "{\"arcid\":\"source:demo:c/2?z\",\"title\":\"Child One\",\"pagecount\":12,\"assets\":{}}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons/${tankEnc}/metadata")) {
            return FakeResponse(200,
                body: "{\"tankoubon_id\":\"source:demo:t/1?x y\",\"title\":\"Remote Tank\"," +
                    "\"description\":\"tank desc\",\"tags\":[\"tag\"],\"assets\":{\"cover\":0}," +
                    "\"children\":[],\"archive_count\":1,\"pagecount\":12,\"progress\":0,\"isfavorite\":false}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons/source%3Ademo%3Aempty/metadata")) {
            return FakeResponse(200,
                body: "{\"tankoubon_id\":\"source:demo:empty\",\"title\":\"Empty Tank\"," +
                    "\"description\":\"\",\"tags\":[],\"assets\":{\"cover\":0},\"children\":[]," +
                    "\"archive_count\":0,\"pagecount\":0,\"progress\":0,\"isfavorite\":false}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons/source%3Ademo%3Abad/metadata")) {
            return FakeResponse(200, body: "{\"error\":\"plugin boom\",\"success\":0}")
        }
        if (method == "GET" && path.startsWith("/api/search")) {
            if (path.contains("tankoubon_id=source%3Ademo%3At%2F1%3Fx%20y")) {
                return FakeResponse(200, body: memberSearchJson())
            }
            return FakeResponse(200,
                body: "{\"data\":[],\"page\":1,\"pageSize\":256,\"recordsFiltered\":0,\"recordsTotal\":0}")
        }
        FakeResponse(200, body: "{}")
    }
}

@Test
func sourceDetailUsesSnapshotFallbackAndSkipsInvalidRequests(): Unit {
    let fake = SourceDetailFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", token: "tok-1", language: "zh")
    try {
        app.open(Page.Source)
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)}), true)
        @Expect(app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2}), true)

        // 第一次进入：元数据接口失败，列表快照立即呈现且失败后保留 ready。
        app.harness.getByTestId("source.card.title.demo:a/b?c d").click()
        let detailId = "source:demo:a/b?c d"
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Detail(detailId)) &&
            app.model.detailLoadState.value == "ready" && app.model.meta.value.isSome() &&
            app.model.meta.value.getOrThrow().title == "Remote Path"}), true)
        let _ = app.pumpUntil({=> false}, timeoutMs: 150)
        @Expect(app.model.detailLoadState.value, "ready")
        @Expect(app.model.detailLoadError.value, "")
        @Expect(app.model.meta.value.getOrThrow().title, "Remote Path")
        @Expect(fake.metaRequests() >= 1, true)
        @Expect(fake.filesRequests() >= 1, true)
        @Expect(fake.hasPathStarting("GET /api/archives/source%3Ademo%3Aa%2Fb%3Fc%20d/metadata"), true)
        @Expect(fake.hasPathStarting("GET /api/archives/source%3Ademo%3Aa%2Fb%3Fc%20d/files"), true)
        // source 模式跳过站内所属合集/相关推荐/标签翻译请求。
        @Expect(fake.pathsMatching("/api/archives/source%3Ademo%3Aa%2Fb%3Fc%20d/tankoubons") > 0, false)
        @Expect(fake.pathsMatching("/api/recommendations"), 0)
        @Expect(fake.pathsMatching("/api/tags/translations"), 0)

        // 元数据刷新成功：保存详细快照；再次失败时优先展示详细快照并保持 ready。
        fake.setMetaOk(true)
        app.model.openSources()
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)}), true)
        @Expect(app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2}), true)
        app.harness.getByTestId("source.card.title.demo:a/b?c d").click()
        let refreshed = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Detail(detailId)) &&
                app.model.detailLoadState.value == "ready" && app.model.meta.value.isSome() &&
                app.model.meta.value.getOrThrow().title == "Remote Fresh"
        })
        @Expect(refreshed, true)
        fake.setMetaOk(false)
        app.model.openSources()
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)}), true)
        @Expect(app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2}), true)
        let before = fake.metaRequests()
        app.harness.getByTestId("source.card.title.demo:a/b?c d").click()
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Detail(detailId)) &&
            app.model.detailLoadState.value == "ready" && app.model.meta.value.isSome() &&
            app.model.meta.value.getOrThrow().title == "Remote Fresh"}), true)
        let _ = app.pumpUntil({=> false}, timeoutMs: 150)
        @Expect(app.model.detailLoadState.value, "ready")
        @Expect(app.model.detailLoadError.value, "")
        @Expect(app.model.meta.value.getOrThrow().title, "Remote Fresh")
        @Expect(fake.metaRequests() > before, true)
    } finally {
        app.close()
    }
}

@Test
func sourceTankDetailReadOnlyStartsReadingAndErrorsWhenMetadataFails(): Unit {
    let fake = SourceDetailFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", token: "tok-1", language: "zh")
    try {
        app.open(Page.Source)
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)}), true)
        @Expect(app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2}), true)
        let tankId = "source:demo:t/1?x y"
        app.harness.getByTestId("source.card.title.demo:t/1?x y").click()
        let ready = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Tank(tankId)) && app.model.tankLoadState.value == "ready" &&
                app.model.tankMembersState.value == "ready" && app.model.tankMembers.value.size == 1
        })
        @Expect(ready, true)
        @Expect(app.model.tank.value.getOrThrow().name, "Remote Tank")
        // source 合集主按钮为开始阅读；隐藏本地收藏/编辑/删除/添加档案，保留添加到分类。
        let primary = app.harness.getByTestId("detail.primary")
        @Expect(primary.label, "开始阅读")
        @Expect(primary.isEnabled, true)
        @Expect(app.harness.queryByTestId("tank.fav").isNone(), true)
        @Expect(app.harness.queryByTestId("tank.edit").isNone(), true)
        @Expect(app.harness.queryByTestId("tank.delete").isNone(), true)
        @Expect(app.harness.queryByTestId("tank.addCategory").isSome(), true)
        @Expect(app.harness.queryByLabel("demo 插件").isSome(), true)
        @Expect(app.harness.queryByTestId("member.card.source:demo:c/2?z").isSome(), true)
        @Expect(fake.pathsMatching("/api/archives/source%3Ademo%3At%2F1%3Fx%20y/tankoubons"), 0)
        @Expect(fake.pathsMatching("/api/recommendations"), 0)
        @Expect(fake.pathsMatching("/api/tags/translations"), 0)
        @Expect(fake.pathsMatching("tankoubon_id=source%3Ademo%3At%2F1%3Fx%20y") > 0, true)
        @Expect(fake.hasPathStarting("GET /api/tankoubons/source%3Ademo%3At%2F1%3Fx%20y/metadata"), true)
        // 主按钮开始阅读首个成员。
        app.harness.getByTestId("detail.primary").click()
        let reading = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Reader("source:demo:c/2?z", 1)) &&
                app.model.readerArcid == "source:demo:c/2?z"
        })
        @Expect(reading, true)

        // 空 source 合集：不显示本地“添加档案”，主按钮禁用开始阅读。
        app.model.openTank("source:demo:empty")
        let emptyReady = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Tank("source:demo:empty")) &&
                app.model.tankLoadState.value == "ready" && app.model.tankMembersState.value == "ready" &&
                app.model.tankMembers.value.size == 0
        })
        @Expect(emptyReady, true)
        @Expect(app.harness.queryByTestId("tank.empty.add").isNone(), true)
        @Expect(app.harness.getByTestId("detail.primary").label, "开始阅读")
        @Expect(app.harness.getByTestId("detail.primary").isEnabled, false)

        // source 合集元数据失败（HTTP 200 + error 包络）落错误态而非空合集。
        app.model.openTank("source:demo:bad")
        let failed = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Tank("source:demo:bad")) &&
                app.model.tankLoadState.value == "error" &&
                app.model.tankLoadError.value.contains("plugin boom")
        })
        @Expect(failed, true)
        @Expect(app.model.tank.value.isNone(), true)
        @Expect(fake.hasPathStarting("GET /api/tankoubons/source%3Ademo%3Abad/metadata"), true)
    } finally {
        app.close()
    }
}

@Test
func sourcePagerVisibleWithinWindowWithFilters(): Unit {
    let fake = SourceFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", token: "tok-1", width: 1100,
        height: 734)
    try {
        app.open(Page.Source)
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Source)}), true)
        let loaded = app.pumpUntil({=> app.model.sourcePluginsLoaded.value && !app.model.sourceLoading.value &&
            app.model.sourceItems.value.size == 2 && app.model.sourceFilters.value.size == 5})
        @Expect(loaded, true)
        app.settle()
        // 小窗口下多行筛选条按内容 hug：分页栏必须留在窗口内，筛选区与网格之间不得被 flex 撑出大片空白。
        let next = app.harness.getByTestId("source.next").bounds
        @Expect(next.y > 0.0, true)
        @Expect(next.y + next.h <= 734.0, true)
        let lastFilter = app.harness.getByTestId("source.filter.lang.en").bounds
        let firstCard = app.harness.getByTestId("source.card.demo:r1").bounds
        @Expect(firstCard.y > lastFilter.y + lastFilter.h, true)
        @Expect(firstCard.y - (lastFilter.y + lastFilter.h) < 120.0, true)
    } finally {
        app.close()
    }
}

private class SourceImageProbe {
    let lock = Mutex()
    private let paths = ArrayList<String>()
    private var authValue = ""

    func record(req: FakeRequest): Unit {
        synchronized (lock) {
            if (req.path.startsWith("/api/archives/")) {
                paths.add(req.path)
                authValue = req.header("authorization")
            }
        }
    }

    func count(): Int64 {
        synchronized (lock) {
            return paths.size
        }
    }

    func last(): String {
        synchronized (lock) {
            if (paths.size == 0) {
                return ""
            }
            return paths[paths.size - 1]
        }
    }

    func auth(): String {
        synchronized (lock) {
            return authValue
        }
    }
}

@Test
func sourceCompositeIdImageDownloadUsesResolvedUrl(): Unit {
    let probe = SourceImageProbe()
    let app = AppHarness.withServer(
        {
            req =>
                probe.record(req)
                FakeResponse(200, body: "", contentType: "image/jpeg")
        }, fixture: "login", token: "tok-1")
    try {
        app.settle()
        // 在线源复合 arcid 含冒号，图片下载不能再从 page:<arcid>:<pagePath> 反推拆分；
        // 必须走 requestImage 已解析好的完整站内 URL（带 Bearer）。
        let arcid = "source:demo:a/b?c d"
        let pagePath = "folder/1.jpg"
        let key = "page:${arcid}:${pagePath}"
        let url = "/api/archives/source%3Ademo%3Aa%2Fb%3Fc%20d/page?path=folder%2F1.jpg"
        app.model.requestImage(key, url)
        let seen = app.pumpUntil({=> probe.count() >= 1})
        @Expect(seen, true)
        @Expect(probe.last(), url)
        @Expect(probe.auth(), "Bearer tok-1")
    } finally {
        app.close()
    }
}

private class ImagePipelineProbe {
    let lock = Mutex()
    private let paths = ArrayList<String>()

    func recordPath(path: String): Unit {
        synchronized (lock) {
            paths.add(path)
        }
    }

    func countFor(path: String): Int64 {
        synchronized (lock) {
            var n: Int64 = 0
            for (p in paths) {
                if (p == path) {
                    n++
                }
            }
            return n
        }
    }

    func has(path: String): Bool {
        countFor(path) > 0
    }
}

@Test
func imageQueueDeliversQueuedKeysAndUrlsAfterSlotsRelease(): Unit {
    let probe = ImagePipelineProbe()
    let app = AppHarness.withServer(
        {
            req =>
                if (req.path.startsWith("/api/archives/arc/page")) {
                    probe.recordPath(req.path)
                }
                FakeResponse(200, body: "", contentType: "image/png")
        }, fixture: "login", token: "tok-1")
    try {
        app.settle()
        // 占满 8 个并发槽且不 pump：后续请求进入高/低优先级队列，等槽位释放后补发。
        // 回归点：队列条目必须保留原始 key/url（OHOS 构建链的 Cangjie 1.2.0 -O2 会错编译
        // ArrayList<(String,String)>.remove(at:) 返回值，令高优先级页出队后 key/url 为空）。
        let fillPaths = ArrayList<String>()
        for (i in 0..8) {
            let p = "/api/archives/arc/page?path=fill${i}"
            fillPaths.add(p)
            app.model.requestImage("page:fill:${i}", p)
        }
        let thumbA = "/api/archives/arc/page?path=thumbA"
        let thumbB = "/api/archives/arc/page?path=thumbB"
        let highA = "/api/archives/arc/page?path=highA"
        let highB = "/api/archives/arc/page?path=highB"
        app.model.requestImage("thumb:ARC_T:thumbA", thumbA)
        app.model.requestImage("thumb:ARC_T:thumbB", thumbB)
        app.model.requestImage("page:ARC_T:highA", highA, highPriority: true)
        app.model.requestImage("page:ARC_T:highB", highB, highPriority: true)
        let allSeen = app.pumpUntil(
            {=> probe.has(thumbA) && probe.has(thumbB) && probe.has(highA) && probe.has(highB)}, timeoutMs: 8000)
        @Expect(allSeen, true)
        @Expect(probe.countFor(thumbA), 1)
        @Expect(probe.countFor(thumbB), 1)
        @Expect(probe.countFor(highA), 1)
        @Expect(probe.countFor(highB), 1)
        for (p in fillPaths) {
            @Expect(probe.countFor(p), 1)
        }
        @Expect(probe.countFor("/api/archives/arc/page?path="), 0)
    } finally {
        app.close()
    }
}

@Test
func openingReaderDropsQueuedPageThumbnailsAndKeepsOtherImages(): Unit {
    let probe = ImagePipelineProbe()
    let app = AppHarness.withServer(
        {
            req =>
                if (req.path.startsWith("/api/archives/arc/page")) {
                    probe.recordPath(req.path)
                }
                FakeResponse(200, body: "", contentType: "image/png")
        }, fixture: "detail", token: "tok-1")
    try {
        app.settle()
        for (i in 0..8) {
            app.model.requestImage("page:fill:open${i}", "/api/archives/arc/page?path=open${i}")
        }
        let thumbPath = "/api/archives/arc/page?path=detail-thumb"
        let keepPath = "/api/archives/arc/page?path=keep"
        app.model.requestImage("thumb:ARC_D1:detail-thumb", thumbPath)
        app.model.requestImage("page:arc:keep", keepPath)
        app.model.openReader("ARC_D1", 1)
        // 详情页缩略图排队项被取消并复位状态（回到详情页可重新请求）；非缩略图队列保留。
        @Expect(app.model.imageState("thumb:ARC_D1:detail-thumb").value, "")
        let keepStarted = app.pumpUntil({=> probe.has(keepPath)}, timeoutMs: 8000)
        @Expect(keepStarted, true)
        @Expect(probe.countFor(keepPath), 1)
        @Expect(probe.countFor(thumbPath), 0)
    } finally {
        app.close()
    }
}
