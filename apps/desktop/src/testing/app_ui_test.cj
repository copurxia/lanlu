package lanlu_client_next.testing

import cui.*
import lanlu_client_next.app.*
import std.sync.Mutex

// 页面级 UI 自动化用例：通过 AppHarness（cui_kittest.Harness + 真实 appShell）驱动
// 指针/键盘/文本事件，断言模型状态与语义节点。网络流程使用 FakeServer，其余走离线 fixture。

private class UiFake {
    // success | invalid | totp
    var loginMode: String = "success"
    private let lock = Mutex()
    private var favoriteCallsValue: Int64 = 0
    private var favoriteMethodValue: String = ""
    private var metadataCallsValue: Int64 = 0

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
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC_D1\",\"title\":\"detail\",\"pagecount\":24,\"isfavorite\":false}")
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
