package lanlu_client_next.testing

import cui.*
import lanlu_client_next.app.*
import std.sync.Mutex

// 页面级 UI 自动化用例：通过 AppHarness（cui_kittest.Harness + 真实 appShell）驱动
// 指针/键盘/文本事件，断言模型状态与语义节点。网络流程使用 FakeServer，其余走离线 fixture。

private class UiFake {
    // success | invalid | totp
    var loginMode: String = "success"
    var totpMode: String = "success"
    private let lock = Mutex()
    private var favoriteCallsValue: Int64 = 0
    private var favoriteMethodValue: String = ""
    private var metadataCallsValue: Int64 = 0
    private var isNewValue: Bool = false
    private var isNewCallsValue: Int64 = 0
    private var deleteCallsValue: Int64 = 0
    private var tankAddCallsValue: Int64 = 0
    private var lastTotpBodyValue: String = ""

    private func loginBody(token: String): String {
        "{\"code\":0,\"message\":\"\",\"data\":{\"token\":{\"token\":\"${token}\"}," +
            "\"user\":{\"id\":7,\"username\":\"alice\",\"isAdmin\":true}}}"
    }

    func favoriteCalls(): Int64 {
        synchronized(lock) {
            favoriteCallsValue
        }
    }

    func favoriteMethod(): String {
        synchronized(lock) {
            favoriteMethodValue
        }
    }

    func metadataCalls(): Int64 {
        synchronized(lock) {
            metadataCallsValue
        }
    }

    func isNewCalls(): Int64 {
        synchronized(lock) {
            isNewCallsValue
        }
    }

    func deleteCalls(): Int64 {
        synchronized(lock) {
            deleteCallsValue
        }
    }

    func tankAddCalls(): Int64 {
        synchronized(lock) {
            tankAddCallsValue
        }
    }

    func lastTotpBody(): String {
        synchronized(lock) {
            lastTotpBodyValue
        }
    }

    func handle(req: FakeRequest): FakeResponse {
        let path = req.path
        if (path == "/api/info") {
            return FakeResponse(200, body: "{\"name\":\"fake\",\"version\":\"1.0\"}")
        }
        if (req.method == "POST" && path == "/api/auth/login") {
            match (loginMode) {
                case "invalid" => return FakeResponse(401, body: "{\"code\":401,\"message\":\"invalid credentials\"}")
                case "totp" => return FakeResponse(202,
                    body: "{\"code\":202,\"message\":\"totp required\",\"data\":{\"requiresTotp\":true," +
                        "\"challengeId\":\"ch-1\",\"methods\":[\"totp\"]}}")
                case _ => return FakeResponse(200, body: loginBody("tok-1"))
            }
        }
        if (req.method == "POST" && path == "/api/auth/login/totp/verify") {
            synchronized(lock) {
                lastTotpBodyValue = req.body
            }
            if (totpMode == "invalid") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"invalid totp\"}")
            }
            return FakeResponse(200, body: loginBody("tok-totp"))
        }
        if (req.method == "GET" && path == "/api/auth/me") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"user\":{\"id\":7,\"username\":\"alice\"," +
                    "\"isAdmin\":true}}}")
        }
        if (path.startsWith("/api/categories")) {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[" +
                    "{\"id\":1,\"catid\":\"cat1\",\"name\":\"分类一\",\"archive_count\":2}]}")
        }
        if (path.startsWith("/api/search")) {
            return FakeResponse(200,
                body: "{\"data\":[],\"page\":1,\"pageSize\":0,\"recordsFiltered\":0,\"recordsTotal\":0}")
        }
        if (req.method == "GET" && path.startsWith("/api/archives/ARC_D1/metadata")) {
            synchronized(lock) {
                metadataCallsValue += 1
            }
            let isNewText = synchronized(lock) {
                if (isNewValue) {
                    "true"
                } else {
                    "false"
                }
            }
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC_D1\",\"title\":\"detail\",\"pagecount\":24,\"isfavorite\":false," +
                    "\"isnew\":${isNewText}}")
        }
        if ((req.method == "PUT" || req.method == "DELETE") && path == "/api/archives/ARC_D1/isnew") {
            synchronized(lock) {
                isNewValue = (req.method == "PUT")
                isNewCallsValue += 1
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
        }
        if (req.method == "DELETE" && path == "/api/archives/ARC_D1") {
            synchronized(lock) {
                deleteCallsValue += 1
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
        }
        if (req.method == "GET" && path.startsWith("/api/tankoubons")) {
            return FakeResponse(200,
                body: "{\"filtered\":1,\"result\":[{\"tankoubon_id\":\"TANK_1\",\"title\":\"测试合集\"," +
                    "\"children\":[\"ARC_D1\"],\"archive_count\":1,\"pagecount\":24,\"progress\":0}],\"total\":1}")
        }
        if (req.method == "PUT" && path == "/api/tankoubons/TANK_1/ARC_D1") {
            synchronized(lock) {
                tankAddCallsValue += 1
            }
            return FakeResponse(200, body: "{\"success\":true}")
        }
        if (path == "/api/archives/ARC_D1/favorite" && (req.method == "PUT" || req.method == "DELETE")) {
            synchronized(lock) {
                favoriteCallsValue += 1
                favoriteMethodValue = req.method
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
        }
        // 未知端点：空包络 200，避免误触发 401 全局登出。
        FakeResponse(200, body: "{}")
    }
}

private func selectedToken(model: AppModel): String {
    match (model.selectedProfile()) {
        case Some(p) => p.token
        case None => ""
    }
}

private func enterText(app: AppHarness, testId: String, text: String): Unit {
    app.harness.getByTestId(testId).click()
    app.harness.run()
    app.harness.typeText(text)
    app.harness.run()
}

private func fillLogin(app: AppHarness, username: String, password: String): Unit {
    enterText(app, "login.username", username)
    enterText(app, "login.password", password)
}

// ---- 登录页 ----

@Test
func loginSuccessTransitionsToLibrary(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(app.model.isAdmin.value, true)
        @Expect(app.model.api.isSome(), true)
        @Expect(selectedToken(app.model), "tok-1")
        @Expect(app.model.loginError.value, "")
    } finally {
        app.close()
    }
}

@Test
func loginFailureShowsErrorAndStaysOnLogin(): Unit {
    let fake = UiFake()
    fake.loginMode = "invalid"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "wrong")
        app.harness.getByTestId("login.submit").click()
        let failed = app.pumpUntil({
            => !app.model.loading.value && app.model.loginError.value.size > 0
        })
        @Expect(failed, true)
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.model.api.isNone(), true)
        @Expect(selectedToken(app.model), "")
    } finally {
        app.close()
    }
}

@Test
func loginTotpBranchSwitchesForm(): Unit {
    let fake = UiFake()
    fake.loginMode = "totp"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let challenged = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        @Expect(app.harness.queryByTestId("login.username").isNone(), true)
        @Expect(app.harness.queryByTestId("login.password").isNone(), true)
        @Expect(app.harness.queryByTestId("login.totp").isSome(), true)
        enterText(app, "login.totp", "123456")
        app.harness.getByTestId("login.verify").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(app.model.totpChallengeId.value, "")
        @Expect(app.model.api.isSome(), true)
        @Expect(selectedToken(app.model), "tok-totp")
    } finally {
        app.close()
    }
}

// ---- 书库 ----

@Test
func librarySearchInputUpdatesQuery(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        let field = app.harness.getByTestId("library.search")
        field.click()
        app.harness.run()
        app.harness.typeText("test")
        app.harness.run()
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.searchText.value, "test")
        @Expect(app.model.query.filter, "test")
        @Expect(app.harness.getByTestId("library.search").value, "test")
    } finally {
        app.close()
    }
}

@Test
func libraryCardClickOpensDetail(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.card.ARC402").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC402")), true)
    } finally {
        app.close()
    }
}

// ---- 详情页 ----

@Test
func detailFavoriteToggleUpdatesApiAndButton(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1")
    try {
        app.settle()
        let before = app.harness.getByTestId("detail.fav")
        @Expect(before.label, app.model.t("detail.unfavorite"))
        @Expect(before.isSelected, true)
        before.click()
        let ok = app.pumpUntil({
            => match (app.model.meta.value) {
                case Some(m) => !m.isfavorite && fake.metadataCalls() > 0
                case None => false
            }
        })
        @Expect(ok, true)
        @Expect(fake.favoriteCalls(), 1)
        @Expect(fake.favoriteMethod(), "DELETE")
        @Expect(fake.metadataCalls() >= 1, true)
        let after = app.harness.getByTestId("detail.fav")
        @Expect(after.label, app.model.t("detail.favorite"))
        @Expect(after.isSelected, false)
    } finally {
        app.close()
    }
}

@Test
func detailPagePreviewOpensReader(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        app.harness.getByTestId("page.thumb.ARC_D1.1").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Reader("ARC_D1", 1)), true)
    } finally {
        app.close()
    }
}

// ---- 阅读器 ----

@Test
func readerPageTurnViaButtonsAndKeys(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        // 点按翻页默认关闭：先经设置抽屉打开，再验证左右点击区与方向键。
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.tapTurnPage").click()
        app.settle()
        @Expect(app.model.reader.tapTurnPage, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        let before = app.model.reader.displayPage
        app.harness.getByTestId("reader.next").click()
        app.settle()
        @Expect(app.model.reader.displayPage > before, true)
        @Expect(app.model.readerIndex.value, app.model.reader.displayPage)
        app.harness.getByTestId("reader.prev").click()
        app.settle()
        @Expect(app.model.reader.displayPage, before)
        app.harness.pressKey(Key.Right)
        app.settle()
        @Expect(app.model.reader.displayPage > before, true)
        app.harness.pressKey(Key.Left)
        app.settle()
        @Expect(app.model.reader.displayPage, before)
    } finally {
        app.close()
    }
}

@Test
func readerSettingsDrawerOpenToggleSwitchClose(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("reader.doublePage").isNone(), true)
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, true)
        let toggle = app.harness.getByTestId("reader.doublePage")
        @Expect(toggle.isChecked, false)
        toggle.click()
        app.settle()
        @Expect(app.model.reader.doublePage, true)
        @Expect(app.harness.getByTestId("reader.doublePage").isChecked, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        @Expect(app.harness.queryByTestId("reader.doublePage").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func readerSidebarDrawerOpenClose(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, false)
    } finally {
        app.close()
    }
}

// ---- 设置页 ----

@Test
func settingsThemeSegmentSwitch(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.appearance").click()
        app.settle()
        let seg = app.harness.getByTestId("settings.theme")
        let b = seg.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.settings.theme, "light")
        @Expect(app.harness.getByTestId("settings.theme").value, "亮色")
    } finally {
        app.close()
    }
}

@Test
func settingsCacheClearShowsToast(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.cache").click()
        app.settle()
        @Expect(app.model.toaster.count(), 0)
        app.harness.getByTestId("settings.cache.clear").click()
        // Toast 存活期间 ToastLayer 会持续请求帧，不能用 settle()，用泵轮询到 toast 出现。
        let ok = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(ok, true)
        @Expect(app.model.toaster.count() > 0, true)
    } finally {
        app.close()
    }
}

// ---- 高级筛选 ----

@Test
func advancedFilterDraftIsolation(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, true)
        app.harness.getByTestId("filter.new-only").click()
        app.settle()
        @Expect(app.model.advancedNewOnly.value, true)
        @Expect(app.model.newOnly.value, false)
        app.harness.getByTestId("filter.cancel").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.newOnly.value, false)
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.new-only").isChecked, false)
        @Expect(app.model.advancedNewOnly.value, false)
    } finally {
        app.close()
    }
}

@Test
func advancedFilterApplyPersistsConditions(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        app.harness.getByTestId("filter.new-only").click()
        app.settle()
        app.harness.getByTestId("filter.apply").click()
        app.settle()
        @Expect(app.model.newOnly.value, true)
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.harness.queryByTestId("filter.new-only").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 上传抽屉与标题栏 ----

@Test
func uploadDrawerOpensFromUserMenuAndEscCloses(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isSome(), true)
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, true)
        @Expect(app.harness.queryByTestId("upload.tabs").isSome(), true)
        @Expect(app.harness.queryByTestId("upload.dropZone").isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, false)
        @Expect(app.harness.queryByTestId("upload.tabs").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarThemeToggleFlipsTheme(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        @Expect(app.model.settings.theme, "dark")
        app.harness.getByTestId("titlebar:theme").click()
        app.settle()
        @Expect(app.model.settings.theme, "light")
    } finally {
        app.close()
    }
}

@Test
func serverModalOpenCancel(): Unit {
    let app = AppHarness.offline(fixture: "loginEmpty")
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("login.addServer.empty").isSome(), true)
        app.harness.getByTestId("login.addServer.empty").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.harness.queryByTestId("server.url").isSome(), true)
        app.harness.getByTestId("server.cancel").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, false)
        @Expect(app.harness.queryByTestId("server.url").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 扩展交互场景：下拉/筛选/弹窗/抽屉/阅读器 ----

@Test
func settingsAppearanceReflectsTitlebarThemeToggle(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.appearance").click()
        app.settle()
        @Expect(app.harness.getByTestId("settings.theme").value, "暗色")
        app.harness.getByTestId("titlebar:theme").click()
        app.settle()
        @Expect(app.model.settings.theme, "light")
        @Expect(app.harness.getByTestId("settings.theme").value, "亮色")
    } finally {
        app.close()
    }
}

@Test
func libraryNavFiltersAndSortDropdownInteract(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.nav.favorites").click()
        app.settle()
        @Expect(app.model.favOnly.value, true)
        @Expect(app.model.isBrowseMode(), false)

        app.harness.getByTestId("library.nav.unread").click()
        app.settle()
        @Expect(app.model.newOnly.value, true)
        @Expect(app.model.favOnly.value, false)

        app.harness.getByTestId("library.nav.all").click()
        app.settle()
        @Expect(app.model.newOnly.value, false)
        @Expect(app.model.isBrowseMode(), true)

        app.harness.getByTestId("library.sort").click()
        app.settle()
        @Expect(app.harness.getByTestId("library.sort").isExpanded, true)
        let lastReadLabel = app.model.t("library.sort.lastRead")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, lastReadLabel).click()
        app.settle()
        @Expect(app.model.sortIndex.value, 3)
        @Expect(app.harness.getByTestId("library.sort").isExpanded, false)
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func advancedFilterApplyAndResetRestoreDefaults(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        app.harness.getByTestId("filter.untagged-only").click()
        app.settle()
        app.harness.getByTestId("filter.favorite-only").click()
        app.settle()
        app.harness.getByTestId("filter.group-tanks").click()
        app.settle()
        @Expect(app.model.advancedUntaggedOnly.value, true)
        @Expect(app.model.advancedFavOnly.value, true)
        @Expect(app.model.advancedTankGroupIndex.value, 1)

        app.harness.getByTestId("filter.sort").click()
        app.settle()
        let pagesLabel = app.model.t("library.sort.pages")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, pagesLabel).click()
        app.settle()
        @Expect(app.model.advancedSortIndex.value, 4)

        app.harness.getByTestId("filter.apply").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.untaggedOnly.value, true)
        @Expect(app.model.favOnly.value, true)
        @Expect(app.model.tankGroupIndex.value, 1)
        @Expect(app.model.sortIndex.value, 4)

        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.untagged-only").isChecked, true)
        @Expect(app.harness.getByTestId("filter.favorite-only").isChecked, true)
        app.harness.getByTestId("filter.reset").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.favOnly.value, false)
        @Expect(app.model.newOnly.value, false)
        @Expect(app.model.untaggedOnly.value, false)
        @Expect(app.model.tankGroupIndex.value, 0)
        @Expect(app.model.sortIndex.value, 1)
        @Expect(app.model.orderIndex.value, 1)
        @Expect(app.model.isBrowseMode(), true)
    } finally {
        app.close()
    }
}

@Test
func serverModalRejectsEmptyAddressThenAddsServer(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login")
    try {
        app.settle()
        let before = app.model.settings.servers.size
        let url = match (app.server) {
            case Some(s) => s.url("")
            case None => ""
        }
        app.harness.getByTestId("login.addServer").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        app.harness.getByTestId("server.save").click()
        app.settle()
        @Expect(app.model.testConnResult.value.size > 0, true)
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.model.settings.servers.size, before)

        enterText(app, "server.name", "Fake Two")
        enterText(app, "server.url", url)
        app.harness.getByTestId("server.test").click()
        let tested = app.pumpUntil({=> app.model.testConnResult.value == "ok"})
        @Expect(tested, true)

        app.harness.getByTestId("server.save").click()
        let saved = app.pumpUntil({
            => app.model.settings.servers.size == before + 1 && !app.model.serverModalOpen.value
        })
        @Expect(saved, true)
        let pid = app.model.selectedServerId.value
        var addedName = ""
        var addedUrl = ""
        match (app.model.settings.profileById(pid)) {
            case Some(p) =>
                addedName = p.name
                addedUrl = p.baseUrl
            case None => ()
        }
        @Expect(addedName, "Fake Two")
        @Expect(addedUrl, url)
        let probed = app.pumpUntil({=> app.model.probeState(pid).value == "online"})
        @Expect(probed, true)
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerDownloadTabValidatesAndQueuesTasks(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        let tabs = app.harness.getByTestId("upload.tabs")
        let b = tabs.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 1)
        @Expect(app.harness.queryByTestId("upload.addDownloads").isSome(), true)

        let urls = app.harness.getByKey("download:urls")
        urls.click()
        app.harness.run()
        app.harness.typeText("not-a-url")
        app.harness.run()
        @Expect(app.model.downloadUrlsText.value, "not-a-url")
        app.harness.getByTestId("upload.addDownloads").click()
        let warned = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(warned, true)
        @Expect(app.model.downloadTasks.value.size, 0)
        @Expect(app.model.downloadUrlsText.value, "not-a-url")

        app.model.downloadUrlsText.value = "http://example.com/a.zip\nhttp://example.com/b.zip"
        app.harness.run()
        app.harness.getByTestId("upload.addDownloads").click()
        let queued = app.pumpUntil({=> app.model.downloadTasks.value.size == 2})
        @Expect(queued, true)
        var queuedCount = 0
        for (t in app.model.downloadTasks.value) {
            if (t.status == "queued") {
                queuedCount += 1
            }
        }
        @Expect(queuedCount, 2)
        @Expect(app.model.downloadUrlsText.value, "")
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerCategoryDropdownSupportsKeyboard(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        @Expect(app.model.uploadCategoryIndex.value, 0)
        app.harness.getByTestId("upload.category").click()
        app.settle()
        @Expect(app.harness.getByTestId("upload.category").isExpanded, true)
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.uploadCategoryIndex.value, 1)
        @Expect(app.harness.getByTestId("upload.category").isExpanded, false)
    } finally {
        app.close()
    }
}

@Test
func settingsLanguageDropdownSwitchesLocale(): Unit {
    let app = AppHarness.offline(fixture: "settings", language: "en")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.language").click()
        app.settle()
        app.harness.getByTestId("settings.language").click()
        app.settle()
        let chineseLabel = app.model.t("language.chinese")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, chineseLabel).click()
        let switched = app.pumpUntil({=> app.model.settings.languagePreference == "zh"})
        @Expect(switched, true)
        @Expect(app.model.language.value, "zh")
    } finally {
        app.close()
    }
}

@Test
func settingsLogoutConfirmModalNavigatesToLogin(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("overview.logout").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "退出登录").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func readerModeCyclesAndAutoHideChromeRespondsToActivity(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.mode").click()
        app.settle()
        @Expect(app.model.reader.mode.toSettingString(), "single-rtl")
        @Expect(app.harness.getByTestId("reader.mode").value, app.model.t("reader.modeRtl"))

        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.autoHide").click()
        app.settle()
        @Expect(app.model.reader.autoHide, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)

        app.harness.getByTestId("reader.toggleChrome").click()
        app.settle()
        @Expect(app.model.reader.chromeVisible, false)
        @Expect(app.harness.queryByTestId("reader.settings").isNone(), true)

        let center = app.harness.getByTestId("reader.toggleChrome")
        let b = center.bounds
        app.harness.hoverAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.reader.chromeVisible, true)
        @Expect(app.harness.queryByTestId("reader.settings").isSome(), true)
    } finally {
        app.close()
    }
}

@Test
func readerSidebarTabsAndPageNavigation(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, true)
        @Expect(app.harness.queryByTestId("reader.sidebar.tab.1").isSome(), true)
        app.harness.getByTestId("reader.sidebar.tab.1").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.0").isSome(), true)
        app.harness.getByTestId("reader.page.0").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 1)
        @Expect(app.model.readerSidebarOpen.value, false)
    } finally {
        app.close()
    }
}

// ---- 扩展用户路径覆盖：书架/登录/详情/合集/书库/设置/阅读器/标题栏/上传 ----

@Test
func shelfTabsQuickFiltersAndSearch(): Unit {
    let app = AppHarness.offline(fixture: "shelf")
    try {
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.collectionsOnly")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 2)
        @Expect(app.harness.queryByTestId("library.tank.TANK_S3").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.collectionsOnly")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 0)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.unfinished")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 1)
        @Expect(app.harness.queryByTestId("library.card.ARC704").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC702").isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.unfinished")).click()
        app.settle()
        let search = app.harness.getByTestId("library.search")
        search.click()
        app.harness.run()
        app.harness.typeText("700")
        app.harness.run()
        app.settle()
        @Expect(app.model.shelfSearchText.value, "700")
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC701").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func shelfHistoryResumeAndBackNavigation(): Unit {
    let app = AppHarness.offline(fixture: "shelf")
    try {
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.history")).click()
        app.settle()
        @Expect(app.model.shelfTab.value, 1)
        @Expect(app.harness.queryByTestId("library.card.ARC800").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.continue")).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.continue")).click()
        app.settle()
        let arcid = match (app.model.page.value) {
            case Page.Reader(id, _) => id
            case _ => ""
        }
        @Expect(arcid, "ARC800")
        app.harness.getByTestId("reader.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC800")), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
    } finally {
        app.close()
    }
}

@Test
func loginTotpFailureBackAndRecoverySubmission(): Unit {
    let fake = UiFake()
    fake.loginMode = "totp"
    fake.totpMode = "invalid"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let challenged = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        enterText(app, "login.totp", "000000")
        app.harness.getByTestId("login.verify").click()
        let failed = app.pumpUntil({=> !app.model.loading.value && app.model.loginError.value.size > 0})
        @Expect(failed, true)
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.model.api.isNone(), true)
        app.harness.getByTestId("login.backPassword").click()
        app.settle()
        @Expect(app.model.totpChallengeId.value, "")
        @Expect(app.harness.queryByTestId("login.username").isSome(), true)
        app.harness.getByTestId("login.submit").click()
        let again = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(again, true)
        enterText(app, "login.recovery", "REC-777")
        fake.totpMode = "success"
        app.harness.getByTestId("login.verify").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(fake.lastTotpBody().contains("REC-777"), true)
        @Expect(selectedToken(app.model), "tok-totp")
    } finally {
        app.close()
    }
}

@Test
func loginServerEditCancelAndDeleteConfirmation(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        let pid = app.model.selectedServerId.value
        @Expect(pid.size > 0, true)
        app.harness.getByTestId("login.server.edit.${pid}").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.harness.getByTestId("server.name").value, "Fake Server")
        app.harness.getByTestId("server.cancel").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, false)
        app.harness.getByTestId("login.server.delete.${pid}").click()
        app.settle()
        @Expect(app.model.deleteConfirmId.value, pid)
        @Expect(app.harness.queryByTestId("login.server.confirmDelete.${pid}").isSome(), true)
        app.harness.getByTestId("login.server.confirmDelete.${pid}").click()
        app.settle()
        @Expect(app.model.settings.servers.size, 0)
        @Expect(app.harness.queryByTestId("login.addServer.empty").isSome(), true)
        @Expect(app.harness.queryByTestId("login.username").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func detailReadStatusEditDeleteAndAddToTank(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("detail.readStatus").click()
        let marked = app.pumpUntil({
            => fake.isNewCalls() > 0 && match (app.model.meta.value) {
                case Some(m) => m.isnew
                case None => false
            }
        })
        @Expect(marked, true)
        @Expect(app.harness.getByTestId("detail.readStatus").label, "标为已读")
        app.harness.getByTestId("detail.edit").click()
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        app.harness.getByTestId("detail.addtank").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        let listed = app.pumpUntil({=> app.harness.queryByLabel("测试合集").isSome()})
        @Expect(listed, true)
        let row = app.harness.getByLabel("测试合集")
        let rb = row.bounds
        app.harness.clickAt(rb.x + rb.w / 2.0, rb.y + rb.h / 2.0)
        let added = app.pumpUntil({=> fake.tankAddCalls() > 0})
        @Expect(added, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByTestId("detail.delete").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_D1")), true)
        app.harness.getByTestId("detail.delete").click()
        app.settle()
        var confirmed = false
        for (b in app.harness.getAllByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.delete"))) {
            if (b.isInModal) {
                b.click()
                confirmed = true
            }
        }
        @Expect(confirmed, true)
        let deleted = app.pumpUntil({
            => fake.deleteCalls() > 0 && pageEquals(app.model.page.value, Page.Library)
        })
        @Expect(deleted, true)
    } finally {
        app.close()
    }
}

@Test
func detailParentCollectionAndRelatedCardsNavigate(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        // 所属合集卡片位于详情主列下方，先滚动进视口再点击。
        app.harness.scrollBy(0.0, -480.0, x: 420.0, y: 500.0)
        app.settle()
        app.harness.getByTestId("library.tank.TANK_P1").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_P1")), true)
    } finally {
        app.close()
    }
}

@Test
func tankDetailFavoriteEditDeleteFilterAndMemberOpen(): Unit {
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.offline(fixture: "tank", fixtureOptions: opts)
    try {
        app.model.isAdmin.value = true
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_1")), true)
        @Expect(app.harness.queryByTestId("tank.fav").isSome(), true)
        @Expect(app.harness.queryByTestId("tank.edit").isSome(), true)
        @Expect(app.harness.queryByTestId("tank.delete").isSome(), true)
        app.harness.getByTestId("tank.fav").click()
        app.settle()
        match (app.model.tank.value) {
            case Some(t) => @Expect(t.isfavorite, true)
            case None => @Expect(false, true)
        }
        @Expect(app.harness.getByTestId("tank.fav").label, app.model.t("detail.unfavorite"))
        app.harness.getByTestId("tank.edit").click()
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        app.harness.getByTestId("tank.delete").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_1")), true)
        enterText(app, "tank.filter", "第3话")
        app.settle()
        @Expect(app.model.tankFilter.value, "第3话")
        @Expect(app.harness.queryByTestId("member.row.ARC_M2").isSome(), true)
        @Expect(app.harness.queryByTestId("member.row.ARC_M0").isNone(), true)
        app.harness.getByTestId("member.row.ARC_M2").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_M2")), true)
    } finally {
        app.close()
    }
}

@Test
func tankBatchSelectionToolbarAndDialogs(): Unit {
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.offline(fixture: "tank", fixtureOptions: opts)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 真实入口：列表行首勾选圆圈（左内边距 8 + 圈半径 9）。
        let row0 = app.harness.getByTestId("member.row.ARC_M0")
        let b0 = row0.bounds
        app.harness.clickAt(b0.x + 17.0, b0.y + b0.h / 2.0)
        app.settle()
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.selectedCount(), 1)
        app.harness.getByTestId("member.row.ARC_M1").click()
        app.settle()
        @Expect(app.model.selectedCount(), 2)
        // 批量操作栏位于成员列表下方，先滚动进视口再操作。
        app.harness.scrollBy(0.0, -700.0, x: 420.0, y: 500.0)
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "批量编辑").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.removeFromCollection")).click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.exit")).click()
        app.settle()
        @Expect(app.model.selectionMode.value, false)
    } finally {
        app.close()
    }
}

@Test
func librarySidebarCategoryOrderAndGroupDropdowns(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.nav.untagged").click()
        app.settle()
        @Expect(app.model.untaggedOnly.value, true)
        app.harness.getByTestId("library.nav.category.0").click()
        app.settle()
        @Expect(app.model.categoryIndex.value, 1)
        app.harness.getByTestId("library.nav.all").click()
        app.settle()
        @Expect(app.model.untaggedOnly.value, false)
        @Expect(app.model.categoryIndex.value, 0)
        app.harness.getByTestId("library.order").click()
        app.settle()
        @Expect(app.harness.getByTestId("library.order").isExpanded, true)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.order.asc")).click()
        app.settle()
        @Expect(app.model.orderIndex.value, 0)
        @Expect(app.harness.getByTestId("library.order").isExpanded, false)
        app.harness.getByTestId("library.tankGroup").click()
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.group.off")).click()
        app.settle()
        @Expect(app.model.tankGroupIndex.value, 1)
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func settingsAdminSectionsNavigateAndAboutActions(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        let sections = [
            ("settings.nav.security", "账户安全"),
            ("settings.nav.diagnostics", app.model.t("settings.diagnostics") + "设置暂未实现"),
            ("settings.nav.categories", "分类管理"),
            ("settings.nav.tags", "标签管理"),
            ("settings.nav.smartFilters", "智能分类"),
            ("settings.nav.users", "用户管理"),
            ("settings.nav.system", "系统设置"),
            ("settings.nav.tasks", "任务记录"),
            ("settings.nav.cron", "定时任务管理"),
            ("settings.nav.plugins", "插件管理"),
            ("settings.nav.stats", "统计信息")
        ]
        for ((nav, header) in sections) {
            app.harness.getByTestId(nav).click()
            app.settle()
            @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, header).isSome(), true)
        }
        app.harness.getByTestId("settings.nav.about").click()
        app.settle()
        let aboutHeader = app.model.t("settings.about")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, aboutHeader).isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.project").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.licenses").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.checkUpdates").isSome(), true)
        app.harness.getByTestId("settings.about.project").click()
        let toasted = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(toasted, true)
    } finally {
        app.close()
    }
}

@Test
func settingsNonAdminHidesServerSectionsAndSwitchServerNavigates(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.model.isAdmin.value = false
        app.settle()
        @Expect(app.harness.queryByTestId("settings.nav.categories").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.nav.users").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.nav.about").isSome(), true)
        @Expect(app.harness.queryByTestId("overview.switchServer").isSome(), true)
        app.harness.getByTestId("overview.switchServer").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
    } finally {
        app.close()
    }
}

@Test
func readerSettingsAllOptionsAndSidebarTabsBack(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        let ids = [
            "reader.splitCover",
            "reader.longPage",
            "reader.doubleTapZoom",
            "reader.autoPlay",
            "reader.seamlessNext",
            "reader.showInfo"
        ]
        for (id in ids) {
            app.harness.getByTestId(id).click()
            app.settle()
        }
        @Expect(app.model.reader.splitCover, true)
        // longPage 默认开启，单次点击后应为关闭态。
        @Expect(app.model.reader.longPage, false)
        @Expect(app.harness.getByTestId("reader.longPage").isChecked, false)
        @Expect(app.model.reader.doubleTapZoom, true)
        @Expect(app.model.reader.autoPlay, true)
        @Expect(app.model.reader.seamlessNext, true)
        @Expect(app.model.readerShowInfo.value, true)
        @Expect(app.harness.getByTestId("reader.autoPlay").isChecked, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.0").isSome(), true)
        app.harness.getByTestId("reader.page.1").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 2)
        @Expect(app.model.readerSidebarOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        app.harness.getByTestId("reader.sidebar.tab.2").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.4").isSome(), true)
        app.harness.getByTestId("reader.page.4").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 5)
        app.harness.getByTestId("reader.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_R1")), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarNavBackAndUserMenuLogout(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("nav.shelf").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
        app.harness.getByTestId("nav.home").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
        app.harness.getByTestId("library.card.ARC402").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC402")), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
        app.open(Page.Settings)
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.back").isSome(), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarUserMenuSettingsCancelAndConfirmLogout(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.settings").isSome(), true)
        app.harness.getByTestId("titlebar.userMenu.settings").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Settings), true)
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.logout").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByTestId("titlebar.logout.cancel").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Settings), true)
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.logout").click()
        app.settle()
        app.harness.getByTestId("titlebar.logout.confirm").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerTabsToggleAndCloseButton(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        let tabs = app.harness.getByTestId("upload.tabs")
        let b = tabs.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 1)
        let tabs2 = app.harness.getByTestId("upload.tabs")
        let b2 = tabs2.bounds
        app.harness.clickAt(b2.x + b2.w * 0.25, b2.y + b2.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 0)
        @Expect(app.harness.queryByTestId("upload.dropZone").isSome(), true)
        app.harness.getByTestId("upload.close").click()
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, false)
        @Expect(app.harness.queryByTestId("upload.tabs").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 语义快照与可访问名校验 ----

@Test
func semanticsSnapshotLoginEmpty(): Unit {
    let app = AppHarness.offline(fixture: "loginEmpty")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("login_empty")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotLibraryBrowse(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("library_browse")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotDetail(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("detail")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotSettingsOverview(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("settings_overview")
    } finally {
        app.close()
    }
}
