package lanlu_client_next.testing

import cui.stagePixelImage
import lanlu_client_next.app.*
import lanlu_client_next.net.{ArchivePageView, CategoryItem, SearchItem, SearchItemView}
import lanlu_client_next.net.{ArchiveMeta, TankoubonInfo, TankoubonView, PageInfo, ServerInfo, UserStats}
import lanlu_client_next.net.{TrendPoint, CloudTag, AdminUserItem, AdminCategoryItem, AdminTagItem}
import lanlu_client_next.net.{TagListPage, SmartFilterItem, TaskRecord, TaskListPage, CronTask, CronStatus}
import lanlu_client_next.net.{PluginItem, SessionItem, TokenItem, PasskeyItem, TotpStatus}
import std.collection.ArrayList
import std.time.DateTime

// 共享离线 fixture：页面级 UI 自动化与 --seed-* 快照共用同一份种数据。
// 原 snapshot_harness.cj 的生产快照装置已收敛到这里；命令行标志解析仍留在 root 包。

public class FixtureOptions {
    public var pageViewIndex: Int64 = -1
    public var tankMemberViewIndex: Int64 = -1
    public var shelfHistory: Bool = false
    public var readerEnd: Bool = false
    public var readerNoChrome: Bool = false
    public var readerSettingsOpen: Bool = false
    public var readerSidebarOpen: Bool = false
    public var readerAudio: Bool = false
    public var readerHtml: Bool = false
    public var readerDouble: Bool = false
    public var readerRtl: Bool = false

    public init() {}
}

public func seedBrowse(model: AppModel): Unit {
    model.page.value = Page.Library
    seedCategories(model)
    seedBrowseMode(model)
}

public func seedSearch(model: AppModel): Unit {
    model.page.value = Page.Library
    seedCategories(model)
    seedSearchMode(model)
}

public func seedShelf(model: AppModel, options!: FixtureOptions = FixtureOptions()): Unit {
    model.page.value = Page.Shelf
    let favorites = seedItems(model, 18, 700)
    for (i in 0..favorites.size) {
        favorites[i].isfavorite = true
        if (i == 3 || i == 10) {
            favorites[i].itemType = "tankoubon"
            favorites[i].tankoubonId = "TANK_S${i}"
            favorites[i].archiveCount = 4 + i
        }
    }
    model.shelfFavorites.value = SearchItemView.memory("snapshot:favorites", "", favorites)

    let history = seedItems(model, 24, 800)
    let now = DateTime.now().toUnixTimeStamp().toSeconds()
    for (i in 0..history.size) {
        history[i].lastreadtime = if (i < 8) {
            now - (i + 1) * 3600
        } else if (i < 17) {
            now - (i - 6) * 86400
        } else {
            now - (i + 2) * 86400
        }
    }
    model.shelfHistory.value = SearchItemView.memory("snapshot:history", "", history)
    if (options.shelfHistory) {
        model.shelfTab.value = 1
    }
}

public func seedArchiveDetail(model: AppModel, options!: FixtureOptions = FixtureOptions()): Unit {
    model.page.value = Page.Detail("ARC_D1")
    let m = ArchiveMeta()
    m.arcid = "ARC_D1"
    m.title = "(C102) [サークル名] とても長いタイトルの同人誌 その壱 ～特別編～"
    m.description = "这里是档案简介，三到四行截断。讲述主角在命运的岔路口做出的抉择，\n以及那场改变一切的雪夜之战。简介内容由元数据插件抓取，可编辑。"
    m.archivetype = "doujinshi"
    m.filename = "page_pack_vol3.cbz"
    m.relativePath = "doujin/2024/"
    m.coverAssetId = 9001
    stageCover(model, "asset:9001", 7)
    m.pagecount = 24
    m.progress = 14
    m.size = 100873216
    m.isnew = false
    m.isfavorite = true
    m.release_at = 1723766400
    m.created_at = 1725062400
    m.updated_at = 1730422400
    m.lastreadtime = 1730422400
    let tags = ArrayList<String>()
    for (t in ["category:同人志", "artist:某某", "group:某社团", "parody:原作名", "full color", "language:chinese",
        "multi-work series"]) {
        tags.add(t)
    }
    m.tags = tags
    model.meta.value = Some(m)
    model.detailLoadState.value = "ready"
    model.detailPagesState.value = "ready"
    if (options.pageViewIndex >= 0) {
        model.pageViewIndex.value = options.pageViewIndex
    }

    let pages = ArrayList<PageInfo>()
    for (i in 1..21) {
        pages.add(makePage("第14章/page_${pad3(i)}.avif", "image"))
    }
    pages.add(makePage("media/PV1.mp4", "video"))
    pages.add(makePage("media/theme.flac", "audio"))
    pages.add(makePage("media/cover.avif", "image"))
    pages.add(makePage("text/ch14.xhtml", "html"))
    pages[4].title = "名场面：抉择"
    pages[4].description = "跨页彩图，主角在雪夜做出抉择的名场面。"
    pages[4].thumbAssetId = 9031
    pages[4].releaseAt = "2024-08-17"
    pages[4].orderIndex = 5
    stageCover(model, "asset:9031", 13)
    stageCover(model, "athumb:9031", 13)
    for (i in 0..6) {
        let page = pages[i]
        stageCover(model, "page:ARC_D1:${page.sourcePath}", i + 1)
    }
    // 页面预览（缩略图网格）按 thumb:/athumb: key 取图；离线 fixture 预置全部图片页，
    // 避免快照/交互用例因缺图走请求失败分支。
    for (i in 0..pages.size) {
        let page = pages[i]
        if (page.thumbAssetId > 0) {
            stageCover(model, "athumb:${page.thumbAssetId}", i + 1)
        } else if ((page.pageType == "image" || page.pageType == "") && page.id.size > 0) {
            stageCover(model, "thumb:ARC_D1:${page.id}", i + 1)
        }
    }
    model.detailPages.value = ArchivePageView.memory("ARC_D1", pages)

    let tanks = ArrayList<TankoubonInfo>()
    tanks.add(makeTank(model, "TANK_P1", "某个合集", 9002, 12, 486, 311.0))
    tanks.add(makeTank(model, "TANK_P2", "某系列 总集篇", 9003, 8, 320, 0.0))
    model.parentTanks.value = TankoubonView.memory("snapshot:parent-tanks", "", tanks)

    model.relatedItems.value = SearchItemView.memory("snapshot:related", "", seedItems(model, 6, 700))

    stageBackdrop("backdrop:ARC_D1", 11)
}

public func seedTankDetail(model: AppModel, options!: FixtureOptions = FixtureOptions()): Unit {
    model.page.value = Page.Tank("TANK_1")
    let t = TankoubonInfo()
    t.id = "TANK_1"
    t.name = "某个合集"
    t.description = "系列作品完整收录：从初遇的雪夜到黎明前的决断，含番外篇与最终话。"
    t.archiveCount = 12
    t.totalPages = 486
    t.progress = 311.0
    t.coverAssetId = 9010
    stageCover(model, "asset:9010", 3)
    let tags = ArrayList<String>()
    for (tag in ["parody:原作名", "artist:某某", "group:某社团", "language:chinese", "full color"]) {
        tags.add(tag)
    }
    t.tags = tags
    t.createdAt = "2024-06-12 10:00:00"
    t.updatedAt = "2024-11-02 22:14:00"
    model.tank.value = Some(t)
    model.tankLoadState.value = "ready"
    model.tankMembersState.value = "ready"
    if (options.tankMemberViewIndex >= 0) {
        model.tankMemberViewIndex.value = options.tankMemberViewIndex
    }

    let titles = ["第1话 相遇", "第2话 暗流", "第3话 转折之时", "第4话 远雷", "第5话 归乡", "第6话 雪解", "第7话 灯火",
        "第8话 决断", "第9话 夜航", "第10话 黎明前", "番外篇 祭典", "最终话 新的旅程"]
    let members = ArrayList<SearchItem>()
    for (i in 0..12) {
        let it = SearchItem()
        it.arcid = "ARC_M${i}"
        it.title = titles[i]
        it.pagecount = 24 + i * 4
        it.coverAssetId = 9100 + i
        stageCover(model, "asset:${it.coverAssetId}", i)
        if (i < 7) {
            it.progress = it.pagecount
        } else if (i == 7) {
            it.progress = it.pagecount * 40 / 100
        }
        it.isnew = (i == 11)
        members.add(it)
    }
    model.tankMembers.value = SearchItemView.memory("snapshot:tank-members", "", members)

    let related = ArrayList<TankoubonInfo>()
    related.add(makeTank(model, "TANK_R1", "同作者精选集", 9201, 6, 210, 80.0))
    related.add(makeTank(model, "TANK_R2", "某系列 总集篇", 9202, 8, 320, 0.0))
    related.add(makeTank(model, "TANK_R3", "冬日主题合集", 9203, 10, 400, 160.0))
    model.tankRelated.value = TankoubonView.memory("snapshot:tank-related", "", related)

    stageBackdrop("backdrop:tank:TANK_1", 5)
}

public func seedSettings(model: AppModel): Unit {
    model.settings.username = "demo_user"
    model.page.value = Page.Settings
    let info = ServerInfo()
    info.name = "Lanlu Demo Server"
    info.version = "0.9.1"
    info.versionName = "RE-RELEASE"
    info.motd = "离线快照演示数据"
    info.totalArchives = 256
    model.serverInfo.value = Some(info)

    model.isAdmin.value = true

    let us = UserStats()
    us.favoriteCount = 328
    us.readCount = 542
    us.totalPagesRead = 18964
    us.totalArchives = 1286
    model.userStats.value = Some(us)
    let trend = ArrayList<TrendPoint>()
    for (i in 0..30) {
        let p = TrendPoint()
        p.date = "2026-06-${20 + i % 10}"
        p.count = (i * 7) % 38
        trend.add(p)
    }
    model.userTrend.value = trend

    let read = ArrayList<SearchItem>()
    let r1 = SearchItem()
    r1.arcid = "seed-r1"
    r1.title = "(C105) [Starlight] Summer Days"
    r1.pagecount = 320
    r1.progress = 128
    let r2 = SearchItem()
    r2.arcid = "seed-r2"
    r2.title = "[Alpha] Illustration Works 2025"
    r2.pagecount = 64
    r2.progress = 64
    read.add(r1)
    read.add(r2)
    model.recentRead.value = SearchItemView.memory("snapshot:recent-read", "", read)
    let fav = ArrayList<SearchItem>()
    let f1 = SearchItem()
    f1.arcid = "seed-f1"
    f1.title = "[Studio Nekome] 画集：青の記憶"
    f1.pagecount = 128
    f1.progress = 0
    fav.add(f1)
    model.recentFav.value = SearchItemView.memory("snapshot:recent-fav", "", fav)

    let users = ArrayList<AdminUserItem>()
    let u1 = AdminUserItem()
    u1.id = 1
    u1.username = "admin"
    u1.isAdmin = true
    u1.createdAt = "2025-12-01"
    let u2 = AdminUserItem()
    u2.id = 2
    u2.username = "alice"
    u2.createdAt = "2026-02-14"
    users.add(u1)
    users.add(u2)
    model.adminUsers.value = users

    let cats = ArrayList<AdminCategoryItem>()
    let c1 = AdminCategoryItem()
    c1.id = 1
    c1.catid = "doujinshi"
    c1.name = "同人志"
    c1.scanPath = "/content/doujinshi"
    c1.description = "Comic Market 等同人志扫本，按社团与艺术家归档"
    c1.sortOrder = 1
    c1.enabled = true
    c1.archiveCount = 486
    let c2 = AdminCategoryItem()
    c2.id = 2
    c2.catid = "artbook"
    c2.name = "画集"
    c2.scanPath = "/content/artbook"
    c2.description = "商业画集与设定集"
    c2.sortOrder = 2
    c2.enabled = true
    c2.archiveCount = 74
    cats.add(c1)
    cats.add(c2)
    model.adminCategories.value = cats

    let tagItems = ArrayList<AdminTagItem>()
    let t1 = AdminTagItem()
    t1.id = 1
    t1.namespace = "parody"
    t1.name = "touhou_project"
    t1.zhText = "东方Project"
    t1.enText = "Touhou Project"
    let t2 = AdminTagItem()
    t2.id = 2
    t2.namespace = "female"
    t2.name = "sole_female"
    t2.zhText = "纯女主"
    t2.enText = "Sole Female"
    let t3 = AdminTagItem()
    t3.id = 3
    t3.namespace = "language"
    t3.name = "chinese"
    t3.zhText = "汉化"
    t3.enText = "Chinese"
    tagItems.add(t1)
    tagItems.add(t2)
    tagItems.add(t3)
    let tp = TagListPage()
    tp.items = tagItems
    tp.total = 1823
    model.tagPage.value = Some(tp)

    let sfs = ArrayList<SmartFilterItem>()
    let sf1 = SmartFilterItem()
    sf1.id = 1
    sf1.name = "本周新增"
    sf1.icon = "🕒"
    sf1.query = ""
    sf1.sortBy = "date_added"
    sf1.sortOrder = "desc"
    sf1.newonly = true
    sf1.enabled = true
    sf1.sortOrderNum = 1
    let sf2 = SmartFilterItem()
    sf2.id = 2
    sf2.name = "待补标签"
    sf2.icon = "🏷"
    sf2.query = ""
    sf2.untaggedonly = true
    sf2.enabled = true
    sf2.sortOrderNum = 2
    sfs.add(sf1)
    sfs.add(sf2)
    model.smartFilters.value = sfs

    let tr1 = TaskRecord()
    tr1.id = 1284
    tr1.name = "扫描分类「同人志」"
    tr1.status = "running"
    tr1.phase = "scan"
    tr1.message = "已处理 301/486 个档案，新增 3 个"
    tr1.taskType = "scan_single_category"
    tr1.triggerSource = "manual"
    tr1.progress = 62
    tr1.priority = 5
    tr1.createdAt = "2026-07-19 10:20:01"
    tr1.startedAt = "2026-07-19 10:20:03"
    let tr2 = TaskRecord()
    tr2.id = 1283
    tr2.name = "EhMeta 元数据补全"
    tr2.status = "completed"
    tr2.phase = "done"
    tr2.message = "共补全 128 个档案"
    tr2.taskType = "metadata_plugin"
    tr2.pluginNamespace = "ehmeta"
    tr2.triggerSource = "cron"
    tr2.progress = 100
    tr2.createdAt = "2026-07-19 06:00:00"
    tr2.completedAt = "2026-07-19 06:04:37"
    let taskItems = ArrayList<TaskRecord>()
    taskItems.add(tr1)
    taskItems.add(tr2)
    let taskPg = TaskListPage()
    taskPg.tasks = taskItems
    taskPg.total = 2
    model.taskPage.value = Some(taskPg)

    let cs = CronStatus()
    cs.running = true
    cs.totalTasks = 2
    cs.enabledTasks = 2
    model.cronStatus.value = Some(cs)
    let crons = ArrayList<CronTask>()
    let ct1 = CronTask()
    ct1.id = 1
    ct1.name = "每日元数据补全"
    ct1.cronExpression = "0 6 * * *"
    ct1.taskType = "metadata_plugin"
    ct1.enabled = true
    ct1.priority = 3
    ct1.runCount = 42
    ct1.lastRunAt = "2026-07-19 06:00:00"
    ct1.nextRunAt = "2026-07-20 06:00:00"
    ct1.hasLastRun = true
    ct1.lastRunSuccess = true
    let ct2 = CronTask()
    ct2.id = 2
    ct2.name = "每周缓存清理"
    ct2.cronExpression = "0 3 * * 0"
    ct2.taskType = "clear_cache"
    ct2.enabled = true
    ct2.priority = 1
    ct2.runCount = 12
    ct2.lastRunAt = "2026-07-13 03:00:00"
    ct2.nextRunAt = "2026-07-20 03:00:00"
    ct2.hasLastRun = true
    ct2.lastRunSuccess = true
    crons.add(ct1)
    crons.add(ct2)
    model.cronTasks.value = crons

    let plgs = ArrayList<PluginItem>()
    let pl1 = PluginItem()
    pl1.name = "EhMeta"
    pl1.namespace = "ehmeta"
    pl1.version = "1.4.2"
    pl1.pluginType = "metadata"
    pl1.author = "lanlup"
    pl1.description = "E站元数据"
    pl1.enabled = true
    pl1.installed = true
    pl1.hasSchema = true
    let pl2 = PluginItem()
    pl2.name = "Hdoujin"
    pl2.namespace = "hdoujin"
    pl2.version = "0.9.0"
    pl2.pluginType = "metadata"
    pl2.author = "community"
    pl2.description = "Hdoujin 元数据下载"
    pl2.enabled = false
    pl2.installed = true
    pl2.hasSchema = false
    plgs.add(pl1)
    plgs.add(pl2)
    model.plugins.value = plgs

    let sess = ArrayList<SessionItem>()
    let s1 = SessionItem()
    s1.id = 11
    s1.name = "Windows · Chrome 138"
    s1.prefix = "lanlu_Kd82"
    s1.createdAt = "2026-07-12"
    s1.lastUsedAt = "2026-07-19 10:00"
    s1.lastUsedIp = "192.168.1.23"
    s1.current = true
    let s2 = SessionItem()
    s2.id = 9
    s2.name = "Android · 手机浏览器"
    s2.prefix = "lanlu_3fE0"
    s2.createdAt = "2026-06-28"
    s2.lastUsedAt = "2026-07-18 22:41"
    s2.lastUsedIp = "192.168.1.45"
    sess.add(s1)
    sess.add(s2)
    model.sessions.value = sess

    let toks = ArrayList<TokenItem>()
    let tk1 = TokenItem()
    tk1.id = 3
    tk1.name = "eh-sync 脚本"
    tk1.prefix = "lanlu_t0k3n"
    toks.add(tk1)
    model.apiTokens.value = toks

    let pks = ArrayList<PasskeyItem>()
    let pk1 = PasskeyItem()
    pk1.id = 7
    pk1.name = "我的工作电脑"
    pk1.credentialId = "9f3a21c7"
    pk1.algorithm = "ES256"
    pk1.userVerified = true
    pk1.lastUsedAt = "2026-07-19 09:58"
    pks.add(pk1)
    model.passkeys.value = pks
    let totp = TotpStatus()
    totp.enabled = true
    totp.credentialName = "Lanlu (admin)"
    totp.createdAt = "2026-05-30"
    totp.recoveryCodesRemaining = 7
    model.totpStatus.value = Some(totp)

    let cloud = ArrayList<CloudTag>()
    let cloudSeed = [("汉化", 44), ("原创", 38), ("同人志", 34), ("全彩", 30), ("纯爱", 28), ("彩色", 26)]
    for ((tag, cnt) in cloudSeed) {
        let ct = CloudTag()
        ct.tag = tag
        ct.display = tag
        ct.count = cnt
        cloud.add(ct)
    }
    model.tagCloud.value = cloud
}

public let READER_HTML_SEED = """
<html>
<head><title>第14章 转折之时</title></head>
<body>
<h1>第14章　转折之时</h1>
<p>雪落在无人的街道上，像是谁把一整本旧信笺撕碎后抛向天空。主角站在十字路口，手里攘着那张已经被汗水浸软的地图，久久没有迈出下一步。</p>
<p>「你真的要去吗？」身后传来声音。他没有回头，也知道是谁。这个声音跟了他十三年，从南边的渔村到北边的雪原，从未缺席。</p>
<blockquote>有些路，走下去才知道是不是归途；有些门，推开后就不允许再关上。</blockquote>
<p>他把地图折好放进怀里，指了指前方被雪幕吞没的山口：「去。不是为了证明什么，只是因为——</p>
<ul>
<li>那里有我们当年弄丢的东西；</li>
<li>那里有人在等一个答复；</li>
<li>而且，再不去，雪就要把路封死了。」</li>
</ul>
<p>风把最后半句话吹散了。两人一前一后踩进积雪，咯吱声在空旷的山谷里显得格外清晰。走了约莫半个时辰，山口的轮廓才从白茫茫里浮现出来，像一道没愈合的伤疤。</p>
<h2>山口的灯火</h2>
<p>意外的是，废驿站的窗口竟透着光。他停下脚步，伸手按住腰间——那里空空如也，刀早在三年前就当掉了。同伴压低声音：「有人在里面，不止一个。」</p>
<pre><code>if (light.isLit() &amp;&amp; traveler.armed == false) {
    traveler.knock();   // 除了敲门，别无选择
}</code></pre>
<p>门开的时候，热气裹着松脂和烤豆的气味涌出来。屋里的人抬头，两张陌生的脸，一双警惕的眼睛，还有一只趴在炉边打盹的老猎犬。猎犬先认出了他——尾巴在地板上拍了三下。</p>
<p>「好久不见，老伙计。」他蹲下身，声音哑得连自己都吓了一跳。十三年前离开的时候，它还是一只走不稳路的小犬。</p>
<h2>迟到的答复</h2>
<p>炉火很旺，把每个人的影子拉得很长。他从怀里取出那半块磨得发亮的木牌，放在桌中央。屋里安静得只剩柴火的哔剥声。</p>
<p>「当年我说过，等我回来，就把另一半也带回来。」他顿了顿，「我食言了十三年。今天来，不是来辩解的，是来把欠下的话说完。」</p>
<p>窗外，雪渐渐小了。山口之上，云层裂开一道缝，露出几点冷冽的星光。他想，这条路走到这里，才终于算是<strong>走上了</strong>。至于尽头是什么，明天再说吧。</p>
<p><em>（本章完。下一章：<a href="ch15.xhtml">雪霁</a>）</em></p>
</body>
</html>
"""

public func seedReader(model: AppModel, options!: FixtureOptions = FixtureOptions()): Unit {
    let m = ArchiveMeta()
    m.arcid = "ARC_R1"
    m.title = "(C102) [サークル名] とても長いタイトルの同人誌 その壱 ～特別編～"
    m.pagecount = 24
    m.progress = 12
    m.isfavorite = true
    model.meta.value = Some(m)

    let pages = ArrayList<PageInfo>()
    for (i in 1..25) {
        let p = PageInfo()
        p.id = "第14章/page_${pad3(i)}.avif"
        p.pageType = "image"
        p.title = "第14章 转折之时"
        if (i == 5) {
            p.id = "media/PV1.mp4"
            p.pageType = "video"
            p.title = "PV1"
        } else if (i == 6) {
            p.id = "media/theme.flac"
            p.pageType = "audio"
            p.title = "夜に駆ける"
        }
        pages.add(p)
    }
    let hp = PageInfo()
    hp.id = "text/ch14.xhtml"
    hp.pageType = "html"
    hp.title = "第14章 转折之时（文字）"
    pages.add(hp)
    model.pages.value = ArchivePageView.memory("ARC_R1", pages)
    model.readerArcid = "ARC_R1"
    model.reader.open("ARC_R1", 11)
    model.reader.setPages(pages)
    model.readerIndex.value = model.reader.displayPage
    if (options.readerEnd) {
        model.reader.gotoPage(999999)
        model.readerIndex.value = model.reader.displayPage
    }
    model.page.value = Page.Reader("ARC_R1", 12)
    if (options.readerNoChrome) {
        model.reader.toggleChrome()
    }
    if (options.readerSettingsOpen) {
        model.readerSettingsOpen.value = true
    }
    if (options.readerSidebarOpen) {
        model.readerSidebarOpen.value = true
    }
    if (options.readerAudio) {
        model.reader.gotoPage(5)
        model.readerIndex.value = model.reader.index + 1
        model.page.value = Page.Reader("ARC_R1", 6)
    }
    if (options.readerHtml) {
        model.htmlSeed = Some(READER_HTML_SEED)
        model.reader.gotoPage(24)
        model.readerIndex.value = model.reader.index + 1
        model.page.value = Page.Reader("ARC_R1", 25)
    }
    if (options.readerDouble) {
        model.toggleReaderDoublePage()
    }
    if (options.readerRtl) {
        model.reader.setMode(ReadingMode.SingleRtl)
    }
    for (i in 1..25) {
        if (i == 5 || i == 6) {
            continue
        }
        stageCover(model, "page:ARC_R1:第14章/page_${pad3(i)}.avif", i)
    }
}

private func seedCategories(model: AppModel): Unit {
    let cats = ArrayList<CategoryItem>()
    cats.add(makeCategory(1, "CAT_1", "同人志", 128))
    cats.add(makeCategory(2, "CAT_2", "漫画", 86))
    cats.add(makeCategory(3, "CAT_3", "画集", 42))
    cats.add(makeCategory(4, "CAT_4", "写真集", 17))
    cats.add(makeCategory(5, "CAT_5", "小说", 9))
    model.categories.value = cats
}

private func makeCategory(id: Int64, catid: String, name: String, count: Int64): CategoryItem {
    let c = CategoryItem()
    c.id = id
    c.catid = catid
    c.name = name
    c.archiveCount = count
    c
}

private func seedBrowseMode(model: AppModel): Unit {
    let rows = ArrayList<BrowseRow>()
    rows.add(makeRow("resume", "继续阅读", "", seedItems(model, 12, 402)))
    rows.add(makeRow("random", "随机推荐", "", seedItems(model, 12, 0)))
    rows.add(makeRow("CAT_1", "同人志", "CAT_1", seedItems(model, 12, 100)))
    let loading = BrowseRow()
    loading.key = "CAT_3"
    loading.title = "画集"
    loading.catid = "CAT_3"
    loading.requested = true
    loading.loading = true
    rows.add(loading)
    let failed = BrowseRow()
    failed.key = "CAT_4"
    failed.title = "写真集"
    failed.catid = "CAT_4"
    failed.requested = true
    failed.loading = false
    failed.failed = true
    rows.add(failed)
    rows.add(makeRow("CAT_2", "漫画", "CAT_2", seedItems(model, 9, 200)))
    model.browseRows.value = rows
}

private func seedSearchMode(model: AppModel): Unit {
    model.searchText.value = "魔法"
    model.query.filter = "魔法"
    model.items.value = SearchItemView.memory("snapshot:items", "", seedItems(model, 18, 300))
    model.recordsTotal.value = 42
    model.currentPage.value = 1
}

private func makeRow(key: String, title: String, catid: String, items: ArrayList<SearchItem>): BrowseRow {
    let r = BrowseRow()
    r.key = key
    r.title = title
    r.catid = catid
    r.items = SearchItemView.memory("snapshot:row:${key}", "", items)
    r.requested = true
    r.loading = false
    r.failed = false
    r
}

private func seedItems(model: AppModel, n: Int64, seqBase: Int64): ArrayList<SearchItem> {
    let list = ArrayList<SearchItem>()
    for (i in 0..n) {
        let seq = seqBase + i
        let it = SearchItem()
        it.arcid = "ARC${seq}"
        it.title = fakeTitle(seq)
        it.description = "命运的岔路口与那场改变一切的雪夜之战；这段简介用于验证卡片悬浮层的三行截断。"
        it.tagsCsv = "artist:画师${seq % 7}, language:中文, category:漫画, magic, source:demo"
        it.pagecount = 20 + seq % 180
        it.archivetype = "doujinshi"
        let pm = seq % 6
        if (pm == 0 || pm == 1) {
            it.progress = 0
        } else if (pm == 5) {
            it.progress = it.pagecount
        } else {
            it.progress = it.pagecount * (seq % 80 + 10) / 100
        }
        it.isnew = (seq % 4 == 1)
        it.isfavorite = (seq % 3 == 2)
        let state = seq % 9
        if (state == 3) {
            it.coverAssetId = 0
        } else {
            it.coverAssetId = 1000 + seq
            let key = "asset:${it.coverAssetId}"
            if (state == 6) {
                model.imageState(key).value = "loading"
            } else if (state == 8) {
                model.imageState(key).value = "error"
            } else {
                stageCover(model, key, seq)
            }
        }
        list.add(it)
    }
    list
}

private func fakeTitle(seq: Int64): String {
    let n = seq % 5
    if (n == 0) {
        return "短标题 ${seq}"
    }
    if (n == 1) {
        return "中等长度的档案标题 ${seq}"
    }
    if (n == 2) {
        return "(C102) [サークル名] とても長いタイトルの同人誌 その壱 ～特別編～ ${seq}"
    }
    if (n == 3) {
        return "档案 No.${seq}"
    }
    "[合集] 系列作品总集篇 第 ${seq} 弹"
}

private let COVER_COLORS = [
    [0x52, 0x88, 0xE0],
    [0xDC, 0x46, 0x28],
    [0x3A, 0xA6, 0x7A],
    [0xB8, 0x7A, 0xE0],
    [0xE0, 0xA8, 0x52],
    [0x52, 0xB8, 0xC8]
]

private func stageCover(model: AppModel, key: String, seed: Int64): Unit {
    let w = 48
    let h = 64
    let pixels = Array<UInt8>(w * h * 4, repeat: 0u8)
    let c = COVER_COLORS[seed % COVER_COLORS.size]
    for (y in 0..h) {
        let f = 0.72 + 0.28 * (1.0 - Float64(y) / Float64(h))
        for (x in 0..w) {
            let spine = if (x < 6) {
                0.72
            } else {
                1.0
            }
            let o = (y * w + x) * 4
            pixels[o] = UInt8(Float64(c[0]) * f * spine)
            pixels[o + 1] = UInt8(Float64(c[1]) * f * spine)
            pixels[o + 2] = UInt8(Float64(c[2]) * f * spine)
            pixels[o + 3] = 255u8
        }
    }
    let r = 3.5
    clearCorner(pixels, w, 0, 0, r, r, r)
    clearCorner(pixels, w, w - 4, 0, Float64(w - 1) - r, r, r)
    clearCorner(pixels, w, 0, h - 4, r, Float64(h - 1) - r, r)
    clearCorner(pixels, w, w - 4, h - 4, Float64(w - 1) - r, Float64(h - 1) - r, r)
    stagePixelImage(key, Int32(w), Int32(h), pixels)
    model.imageState(key).value = "ready"
}

private func clearCorner(pixels: Array<UInt8>, w: Int64, x0: Int64, y0: Int64, cx: Float64, cy: Float64, r: Float64): Unit {
    for (y in y0..y0 + 4) {
        for (x in x0..x0 + 4) {
            let dx = Float64(x) - cx
            let dy = Float64(y) - cy
            if (dx * dx + dy * dy > r * r) {
                pixels[(y * w + x) * 4 + 3] = 0u8
            }
        }
    }
}

private func makePage(id: String, pageType: String): PageInfo {
    let p = PageInfo()
    p.id = id
    p.sourcePath = id
    p.pageType = pageType
    p
}

private func makeTank(model: AppModel, id: String, name: String, coverAssetId: Int64, count: Int64, pages: Int64,
    progress: Float32): TankoubonInfo {
    let t = TankoubonInfo()
    t.id = id
    t.name = name
    t.archiveCount = count
    t.totalPages = pages
    t.progress = progress
    t.coverAssetId = coverAssetId
    if (coverAssetId > 0) {
        stageCover(model, "asset:${coverAssetId}", Int64(id.size) + count)
    }
    t.createdAt = "2024-06-12 10:00:00"
    t.updatedAt = "2024-11-02 22:14:00"
    t
}

private func stageBackdrop(key: String, seed: Int64): Unit {
    let w = 96
    let h = 46
    let pixels = Array<UInt8>(w * h * 4, repeat: 0u8)
    let c = COVER_COLORS[seed % COVER_COLORS.size]
    for (y in 0..h) {
        let f = 0.45 + 0.4 * (1.0 - Float64(y) / Float64(h))
        for (x in 0..w) {
            let o = (y * w + x) * 4
            pixels[o] = UInt8(Float64(c[0]) * f)
            pixels[o + 1] = UInt8(Float64(c[1]) * f)
            pixels[o + 2] = UInt8(Float64(c[2]) * f)
            pixels[o + 3] = 255u8
        }
    }
    stagePixelImage(key, Int32(w), Int32(h), pixels)
}

private func pad3(n: Int64): String {
    if (n < 10) {
        return "00${n}"
    }
    if (n < 100) {
        return "0${n}"
    }
    "${n}"
}
