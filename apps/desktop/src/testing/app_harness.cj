package lanlu_client_next.testing

import cui.*
import cui_kittest.{Harness, HarnessBuilder}
import lanlu_client_next.app.*
import lanlu_client_next.net.{LanluApi, OfflineCache}
import lanlu_client_next.ui.{appShell, lanluThemeFor}
import std.fs.{Directory, Path, exists, remove}
import std.env.getVariable
import std.time.MonoTime

// 测试支撑：离线 AppHarness。默认不读写磁盘设置（AppSettings 内存配置）、固定语言、
// 不发起网络请求；需要登录/网络流程时用 withServer(handler) 接本地 FakeServer。

class ThemeHarnessRef {
    var harness: ?Harness = None
}

private func appTestTempDir(): Path {
    for (name in ["TMPDIR", "TEMP", "TMP", "HOME"]) {
        match (getVariable(name)) {
            case Some(value) =>
                if (value.size > 0 && exists(Path(value))) {
                    return Directory.createTemp(Path(value))
                }
            case None => ()
        }
    }
    throw Exception("no writable temp base (TMPDIR/TEMP/TMP/HOME are all unset)")
}

public class AppHarness <: Resource {
    public let harness: Harness
    public let model: AppModel
    public let server: ?FakeServer
    private let tempDir: ?Path
    private var closed = false

    init(model: AppModel, harness: Harness, server: ?FakeServer, tempDir: ?Path) {
        this.model = model
        this.harness = harness
        this.server = server
        this.tempDir = tempDir
    }

    // 离线构造：fixture 见 Fixtures 命名（login/loginEmpty/library/search/shelf/detail/tank/reader/settings/metadata）。
    public static func offline(fixture!: String = "login", width!: Int32 = 1440, height!: Int32 = 900,
        language!: String = "en", theme!: String = "dark", serverUrl!: String = "https://demo.lanlu.local",
        serverName!: String = "Lanlu Demo", serverUsername!: String = "alice", serverToken!: String = "",
        fixtureOptions!: FixtureOptions = FixtureOptions(), checkAccessibility!: Bool = false,
        snapshotDir!: String = "tests/snapshots/semantics"): AppHarness {
        let settings = AppSettings()
        settings.languagePreference = language
        settings.theme = theme
        if (fixture == "login") {
            settings.serverUrl = serverUrl
            let profile = settings.upsertServer("", serverName, serverUrl)
            profile.username = serverUsername
            profile.token = serverToken
            settings.activeServerId = profile.id
        }
        let model = AppModel(settings, persistSettings: {_ => ()})
        model.windowWidth.value = Int64(width)
        match (fixture) {
            case "login" => model.page.value = Page.Login
            case "loginEmpty" => model.page.value = Page.Login
            case "library" => seedBrowse(model)
            case "search" => seedSearch(model)
            case "shelf" => seedShelf(model, options: fixtureOptions)
            case "detail" => seedArchiveDetail(model, options: fixtureOptions)
            case "tank" => seedTankDetail(model, options: fixtureOptions)
            case "reader" => seedReader(model, options: fixtureOptions)
            case "settings" => seedSettings(model)
            case "metadata" =>
                seedArchiveDetail(model, options: fixtureOptions)
                model.openArchiveMetadataEditor("ARC_D1")
            case "metadataPage" =>
                seedArchiveDetail(model, options: fixtureOptions)
                model.openArchiveMetadataEditor("ARC_D1")
                model.editMetadataPage(4)
            case _ => model.page.value = Page.Login
        }
        return buildHarness(model, None<FakeServer>, None<Path>, width, height, theme, checkAccessibility, snapshotDir)
    }

    // 接本地 FakeServer 的离线构造：fixture 默认 login（带一个指向 FakeServer 的服务器配置）。
    public static func withServer(handler: (FakeRequest) -> FakeResponse, fixture!: String = "login",
        width!: Int32 = 1440, height!: Int32 = 900, language!: String = "en", theme!: String = "dark",
        serverName!: String = "Fake Server", serverUsername!: String = "alice", token!: String = "",
        fixtureOptions!: FixtureOptions = FixtureOptions(), checkAccessibility!: Bool = false,
        snapshotDir!: String = "tests/snapshots/semantics"): AppHarness {
        let server = FakeServer(handler)
        let tempDir = appTestTempDir()
        let settings = AppSettings()
        settings.languagePreference = language
        settings.theme = theme
        settings.serverUrl = server.url("")
        let profile = settings.upsertServer("", serverName, server.url(""))
        profile.username = serverUsername
        settings.activeServerId = profile.id
        let prewarm: Future<?OfflineCache> = spawn {
            OfflineCache.open(tempDir.toString())
        }
        let model = AppModel(settings, persistSettings: {_ => ()}, offlineCachePrewarm: Some(prewarm))
        model.windowWidth.value = Int64(width)
        match (fixture) {
            case "login" => model.page.value = Page.Login
            case "library" => seedBrowse(model)
            case "search" => seedSearch(model)
            case "shelf" => seedShelf(model, options: fixtureOptions)
            case "detail" => seedArchiveDetail(model, options: fixtureOptions)
            case "tank" => seedTankDetail(model, options: fixtureOptions)
            case "reader" => seedReader(model, options: fixtureOptions)
            case "settings" => seedSettings(model)
            case _ => model.page.value = Page.Login
        }
        if (token.size > 0) {
            profile.token = token
            let api = LanluApi(server.url(""))
            api.setToken(token)
            model.api = Some(api)
        }
        return buildHarness(model, Some(server), Some(tempDir), width, height, theme, checkAccessibility, snapshotDir)
    }

    private static func buildHarness(model: AppModel, server: ?FakeServer, tempDir: ?Path, width: Int32, height: Int32,
        theme: String, checkAccessibility: Bool, snapshotDir: String): AppHarness {
        let viewWidth = Float32(width)
        let builder = HarnessBuilder()
            .size(viewWidth, Float32(height))
            .theme(lanluThemeFor(theme))
            .checkAccessibility(checkAccessibility)
            .snapshotDir(snapshotDir)
        let harness = builder.build {
            appShell(model, viewWidth)
        }
        let app = AppHarness(model, harness, server, tempDir)
        let ref = ThemeHarnessRef()
        ref.harness = harness
        model.themeChangeHandler = {
            mode => match (ref.harness) {
                case Some(h) => h.setTheme(lanluThemeFor(mode))
                case None => ()
            }
        }
        app
    }

    // 跳转到指定页（直接写 page，跳过交叉淡化）。
    public func open(page: Page): Unit {
        model.page.value = page
        model.pageTransitionPending = false
    }

    public func step(): FrameOutcome {
        harness.step()
    }

    // 跑到视图稳定（无待处理事件/连续帧请求/状态变更）。默认放宽 maxSteps 以覆盖卡片入场动画。
    public func settle(maxSteps!: Int64 = 120): FrameOutcome {
        harness.run(maxSteps: maxSteps)
    }

    // 泵模型后台 worker 并逐帧推进，直到 predicate 为真或超时。真实网络线程需要短轮询，
    // 禁止用固定 sleep 做断言（超时直接返回 false 由调用方断言）。
    public func pumpUntil(predicate: () -> Bool, timeoutMs!: Int64 = 5000, settleSteps!: Int64 = 80): Bool {
        let start = MonoTime.now()
        var ok = predicate()
        while (!ok && (MonoTime.now() - start).toMilliseconds() < timeoutMs) {
            model.pump()
            harness.step()
            ok = predicate()
            if (!ok) {
                sleep(Duration.millisecond * 5)
            }
        }
        if (ok) {
            // 补几帧让语义树反映最终状态并收敛（动画结束/页过渡提交/定时帧到期）。
            var steps: Int64 = 0
            var out = harness.step()
            steps += 1
            while (steps < settleSteps && (out.continuousRequested || out.stateChanged)) {
                out = harness.step()
                steps += 1
            }
        }
        ok
    }

    public func snapshotSemantics(name: String): String {
        harness.snapshotSemantics(name)
    }

    public func checkAccessibleNames(): Unit {
        harness.checkAccessibleNames()
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        match (model.api) {
            case Some(api) => try {
                api.close()
            } catch (_: Exception) {
                ()
            }
            case None => ()
        }
        match (server) {
            case Some(s) => s.close()
            case None => ()
        }
        match (tempDir) {
            case Some(dir) => try {
                remove(dir, recursive: true)
            } catch (_: Exception) {
                ()
            }
            case None => ()
        }
    }

    public func isClosed(): Bool {
        closed
    }
}
