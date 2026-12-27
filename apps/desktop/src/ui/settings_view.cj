package lanlu_client_next.ui

import cui.*
import fontkit_ffi.systemFonts
import lanlu_client_next.app.*
import lanlu_client_next.net.{SearchItem, SearchItemView, TrendPoint, PasskeyItem, SessionItem, TokenItem}
import std.collection.ArrayList

// 设置页（原型 settings-redesign.html）：左 224vp 分类导航 + 右侧内容页。
// 板块索引：0 概览 / 1 账户安全 / 2 外观 / 3 语言 / 4 缓存 / 5 诊断 / 6 分类 /
// 7 标签 / 8 智能分类 / 9 用户 / 10 系统 / 11 任务记录 / 12 定时任务 / 13 插件 /
// 14 统计 / 15 关于；6-14 为管理员区（导航按 isAdmin 门控）。
// 应用字体无 emoji 字形，导航/设置行图标用手绘矢量 GhostGlyph（GlyphIcon）替代原型 emoji。

// 侧栏宽（原型 #set-nav 224px，与书库侧栏同规格）。
private let SET_NAV_W: Float32 = 224.0

public func settingsView(model: AppModel): Unit {
    // 进场加载一次：rememberState 随页面卸载清除（StateStore 未访问条目即删），
    // 故每次进入设置页都会重新拉取；不能用 serverInfo.isNone() 当触发条件——
    // info 失败时 toast 引发重建会反复重投，形成错误循环。
    let loaded = rememberState<Bool>("settings.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadServerInfo()
        model.refreshCacheInfo()
    }
    // 当前板块索引（见文件头索引约定），页面级状态随卸载重置。
    let section = rememberState<Int64>("settings.section", {=> 0})
    // 退出登录确认弹窗开关。
    let logoutOpen = rememberState<Bool>("settings.logoutOpen", {=> false})
    // 非管理员落在管理员板块时退回概览（隐藏分组后旧索引仍可能残留）。
    if (!model.isAdmin.value && section.value >= 6 && section.value <= 14) {
        section.value = 0
    }
    // 任务记录 SSE：切走任务板块即停（进入/切筛选由 tasksPage 负责，见 model.ensureTaskStream）。
    if (section.value != 11) {
        model.stopTaskStream()
    }
    // 根 HStack 默认 8vp 间距会在导航/边线/内容区之间留死区，必须清零（同书库）。
    HStack {
        settingsNav(model, section)
        Divider(axis: Axis.Vertical)
        ScrollView(key: "settings-main") {
            let content = VStack {
                match (section.value) {
                    case 0 => overviewPage(model, logoutOpen)
                    case 1 => authPage(model)
                    case 2 => appearancePage(model)
                    case 3 => languagePage(model)
                    case 4 => cachePage(model)
                    case 6 => categoriesPage(model)
                    case 7 => tagsPage(model)
                    case 8 => filtersPage(model)
                    case 9 => usersPage(model)
                    case 10 => systemPage(model)
                    case 11 => tasksPage(model)
                    case 12 => cronPage(model)
                    case 13 => pluginsPage(model)
                    case 14 => statsPage(model)
                    case 15 => aboutPage(model)
                    // 诊断仍为占位页。
                    case _ => placeholderPage(model, sectionName(model, section.value))
                }
            }.spacing(16.vp).crossAxisAlignment(CrossAxisAlignment.Start)
            content.fillWidth().padding(22.vp, 26.vp, 22.vp, 48.vp)
        }
    }.spacing(0.0)
    // Modal 不占布局空间（measure 返回零），作为兄弟节点挂在页面根部（同 login_view）。
    logoutConfirmModal(model, logoutOpen)
}

private func sectionName(model: AppModel, i: Int64): String {
    match (i) {
        case 3 => model.t("settings.language")
        case 5 => model.t("settings.diagnostics")
        case _ => ""
    }
}

// ---- 左侧分类导航（原型 #set-nav：与书库侧栏同语言，仅右边线分隔）----

// 左侧分类导航（原型 #set-nav：个人区 / 客户端 / 服务器(管理员) / 其他）。
private func settingsNav(model: AppModel, section: State<Int64>): Unit {
    let bg = if (model.isLight()) {
        LANLU_L_BG
    } else {
        LANLU_BG
    }
    // 导航必须定宽非弹性：ScrollView.isFlexible 恒 true 且 .width() 修饰不改变弹性，
    // 直接挂进根 HStack 会与内容 ScrollView 按权重平分窗口宽（导航一侧 224 内容贴右）。
    VStack {
        ScrollView(key: "settings-nav") {
            VStack {
                // 导航前置图标对齐原型 #set-nav .side-item .ico（书库侧栏无图标，仅设置导航有）。
                VStack {
                    NavItem(model.t("common.overview"), active: section.value == 0,
                        glyph: GhostGlyph.Named(IconName.User), testId: "settings.nav.overview") {
                        => section.value = 0
                    }
                    NavItem(model.t("settings.accountSecurity"), active: section.value == 1,
                        glyph: GhostGlyph.Named(IconName.Lock), testId: "settings.nav.security") {
                        => section.value = 1
                    }
                    navHeader(model.t("settings.client"))
                    NavItem(model.t("settings.appearance"), active: section.value == 2, glyph: GhostGlyph.Theme,
                        testId: "settings.nav.appearance") {
                        => section.value = 2
                    }
                    NavItem(model.t("settings.language"), active: section.value == 3, glyph: GhostGlyph.Globe,
                        testId: "settings.nav.language") {
                        => section.value = 3
                    }
                    NavItem(model.t("settings.cache"), active: section.value == 4, glyph: GhostGlyph.Disk,
                        testId: "settings.nav.cache") {
                        => section.value = 4
                    }
                    NavItem(model.t("settings.diagnostics"), active: section.value == 5,
                        glyph: GhostGlyph.Named(IconName.NewDocument), testId: "settings.nav.diagnostics") {
                        => section.value = 5
                    }
                    if (model.isAdmin.value) {
                        navHeader(model.t("settings.server"))
                        NavItem(model.t("settings.categoryManagement"), active: section.value == 6,
                            glyph: GhostGlyph.Named(IconName.OpenFolder), testId: "settings.nav.categories") {
                            => section.value = 6
                        }
                        NavItem(model.t("settings.tagManagement"), active: section.value == 7, glyph: GhostGlyph.Tag,
                            testId: "settings.nav.tags") {
                            => section.value = 7
                        }
                        NavItem(model.t("settings.smartCategories"), active: section.value == 8,
                            glyph: GhostGlyph.Sparkle, testId: "settings.nav.smartFilters") {
                            => section.value = 8
                        }
                        navHeader(model.t("settings.systemManagement"))
                        NavItem(model.t("settings.userManagement"), active: section.value == 9,
                            glyph: GhostGlyph.Named(IconName.User), testId: "settings.nav.users") {
                            => section.value = 9
                        }
                        NavItem(model.t("settings.systemSettings"), active: section.value == 10,
                            glyph: GhostGlyph.Monitor, testId: "settings.nav.system") {
                            => section.value = 10
                        }
                        NavItem(model.t("settings.taskHistory"), active: section.value == 11, glyph: GhostGlyph.Menu,
                            testId: "settings.nav.tasks") {
                            => section.value = 11
                        }
                        NavItem(model.t("settings.scheduledTasks"), active: section.value == 12,
                            glyph: GhostGlyph.Named(IconName.Clock), testId: "settings.nav.cron") {
                            => section.value = 12
                        }
                        NavItem(model.t("settings.pluginManagement"), active: section.value == 13, glyph: GhostGlyph.Box,
                            testId: "settings.nav.plugins") {
                            => section.value = 13
                        }
                        NavItem(model.t("settings.statistics"), active: section.value == 14, glyph: GhostGlyph.Chart,
                            testId: "settings.nav.stats") {
                            => section.value = 14
                        }
                    }
                    navHeader(model.t("settings.other"))
                    NavItem(model.t("settings.about"), active: section.value == 15, glyph: GhostGlyph.Info,
                        testId: "settings.nav.about") {
                        => section.value = 15
                    }
                }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(10.vp, 10.vp, 10.vp, 0.vp)
                Divider()
                // 返回入口在顶栏返回钮（同详情页），菜单内不再放「返回书库」。
                Label("v0.1.0 · CangjieGUI").fontSize(11.fp).muted().padding(14.vp, 0.vp, 14.vp, 10.vp)
            }.hug()
        }
    }.flexible(false).width(SET_NAV_W).background(bg)
}

// 分组小标题（原型 .side-sec）。
func navHeader(text: String): Unit {
    Label(text).fontSize(11.fp).muted().padding(12.vp, 10.vp, 12.vp, 4.vp)
}

// ---- 页面公共件 ----

// 页头（原型 .set-page h1 + .page-sub）。
func pageHeader(title: String, sub: String): Unit {
    VStack {
        Label(title).fontSize(18.fp)
        if (sub.size > 0) {
            Label(sub).fontSize(12.fp).muted()
        }
    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
}

// 设置行（原型 .s-row 去图标盒）：标题/描述 + 右侧控件（开关/分段/箭头）。
func settingRow(model: AppModel, label: String, desc: String, trailing: () -> Unit): Unit {
    settingRowBody(model, label, desc, Option<GhostGlyph>.None, trailing)
}

// 带图标盒设置行（原型 .s-row .row-ico：30vp 圆角盒 + 14vp 矢量图形，替代原型 emoji）。
// 单独函数而非可选参数：仓颉尾随 lambda 糖要求末参为函数类型，可选 icon 放末尾会破坏全部旧调用点。
func settingRowIcon(model: AppModel, label: String, desc: String, icon: GhostGlyph, trailing: () -> Unit): Unit {
    settingRowBody(model, label, desc, Some(icon), trailing)
}

private func settingRowBody(model: AppModel, label: String, desc: String, icon: ?GhostGlyph, trailing: () -> Unit): Unit {
    HStack {
        match (icon) {
            case Some(g) =>
                let raised = if (model.isLight()) {
                    LANLU_L_PANEL_RAISED
                } else {
                    LANLU_PANEL_RAISED
                }
                let muted = if (model.isLight()) {
                    LANLU_L_MUTED
                } else {
                    LANLU_MUTED
                }
                VStack {
                    GlyphIcon(g, size: 14.0, color: muted)
                }
                    .mainAxisAlignment(MainAxisAlignment.Center)
                    .crossAxisAlignment(CrossAxisAlignment.Center)
                    .flexible(false)
                    .width(30.vp)
                    .height(30.vp)
                    .background(raised, 8.vp)
            case None => ()
        }
        VStack {
            Label(label).fontSize(13.fp)
            if (desc.size > 0) {
                Label(desc).fontSize(11.fp).muted().maxLines(1)
            }
        }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
        Spacer()
        trailing()
    }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth().padding(0.vp, 4.vp)
}

// 占位页（语言/诊断：客户端无对应能力，导航保留入口）。
func placeholderPage(model: AppModel, name: String): Unit {
    pageHeader(name, "")
    VStack {
        Label("${name}设置暂未实现").fontSize(14.fp)
        Label("将在后续版本提供").fontSize(12.fp).muted()
    }
        .spacing(8.vp)
        .mainAxisAlignment(MainAxisAlignment.Center)
        .crossAxisAlignment(CrossAxisAlignment.Center)
        .fillWidth()
        .height(240.vp)
}

// ---- 各内容页 ----

private func overviewPage(model: AppModel, logoutOpen: State<Bool>): Unit {
    // 进场加载 dashboard 数据（rememberState 随页面卸载清除，每次进入重拉）。
    let loaded = rememberState<Bool>("overview.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadOverviewExtras()
    }
    pageHeader(model.t("common.overview"), model.t("overview.subtitle"))

    // ---- 账号卡（原型 .acct-card，沿用旧实现） ----
    detailCard(model, model.t("overview.account")) {
        HStack {
            // 头像为正圆（半径=边长一半），与顶栏用户芯片一致。
            VStack {
                Label(avatarHead(model.settings.username)).fontSize(20.fp).foregroundColor(Color.rgb(255, 255, 255))
            }
                .mainAxisAlignment(MainAxisAlignment.Center)
                .crossAxisAlignment(CrossAxisAlignment.Center)
                .flexible(false)
                .width(48.vp)
                .height(48.vp)
                .background(Color.rgb(0x3B, 0x55, 0x7D), 24.vp)
            VStack {
                Label(model.settings.username).fontSize(15.fp)
                Label(model.settings.serverUrl).fontSize(11.fp).muted().maxLines(1)
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
            // 图标钮对齐 client SettingsScreen overviewActions：⇄ 切换服务器（默认弱色）、
            // 门/箭头退出登录（danger 红）。
            GhostIconButton(GhostGlyph.Swap, "overview.switchServer", size: 36.0,
                label: model.t("overview.switchServer"), testId: "overview.switchServer",
                onClick: {=> model.navigate(Page.Login)})
            GhostIconButton(GhostGlyph.LogOut, "overview.logout", size: 36.0, color: Some(LANLU_DANGER),
                label: model.t("overview.logout"), testId: "overview.logout", onClick: {=> logoutOpen.value = true})
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
    }

    // ---- 统计卡片（原型 .stat-grid：4 等宽） ----
    match (model.userStats.value) {
        case Some(s) => HStack {
            statCard(model, GhostGlyph.Heart, "${s.favoriteCount}", model.t("overview.favorites"))
            statCard(model, GhostGlyph.Book, "${s.readCount}", model.t("overview.readArchives"))
            statCard(model, GhostGlyph.Pages, "${s.totalPagesRead}", model.t("overview.pagesRead"))
            statCard(model, GhostGlyph.Disk, "${s.totalArchives}", model.t("overview.totalArchives"))
        }.spacing(12.vp).flexible(false).fillWidth() // 卡内数字列是 flex 子项，hug 会压窄截断（T20 目检发现）；fillWidth 撑满内容列。

        // flexible(false) 关键：HStack 默认弹性，fillWidth 不改变弹性，若保持弹性会被页列
        // 的 flex 分配按「剩余/权重」均分高度（与其他弹性行互相削平/裁切，真机实测卡片底行被切）。
        case None => pageLoading(model, "统计数据加载中…")
    }

    // ---- 阅读趋势（原型 #trend-svg：30 天折线图） ----
    detailCard(model, model.t("overview.readingTrend")) {
        trendLine(model, model.userTrend.value)
    }

    // ---- 最近活动（原型 RecentActivity：左右两卡 1:1；fillWidth 卡片须包 flex 单元格才能均分） ----
    HStack {
        VStack {
            detailCard(model, model.t("overview.recentRead")) {
                recentList(model, model.recentRead.value, model.t("overview.noRead"))
            }
        }.flex()
        VStack {
            detailCard(model, model.t("overview.recentFavorites")) {
                recentList(model, model.recentFav.value, model.t("overview.noFavorites"))
            }
        }.flex()
    }.spacing(14.vp).crossAxisAlignment(CrossAxisAlignment.Start).flexible(false).fillWidth()

    // ---- 服务器信息卡（沿用旧实现） ----
    detailCard(model, model.t("settings.server")) {
        match (model.serverInfo.value) {
            case Some(info) => infoList(
                model,
                [
                    (model.t("overview.status"), model.t("overview.connected")),
                    (model.t("overview.name"), info.name),
                    (model.t("overview.version"), "${info.versionName} ${info.version}"),
                    ("档案数", "${info.totalArchives} 个档案"),
                    (model.t("overview.address"), model.settings.serverUrl)
                ]
            )
            case None => Label("服务器信息加载中…").fontSize(12.fp).muted()
        }
    }
}

// 统计卡（原型 .stat-card）：矢量图标 + 大数字 + 小标题。
private func statCard(model: AppModel, ico: GhostGlyph, num: String, label: String): Unit {
    let cardBg = if (model.isLight()) {
        LANLU_L_PANEL
    } else {
        LANLU_FIELD
    }
    let panel = if (model.isLight()) {
        LANLU_L_PANEL_RAISED
    } else {
        LANLU_PANEL_RAISED
    }
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    HStack {
        VStack {
            GlyphIcon(ico, size: 15.0, color: accent)
            // flexible(false) 关键：图标盒默认弹性，在卡内会与文本列按权重瓜分宽度，
            // 背景按分配到的宽帧绘制（真机实测图标盒被拉成宽条）。
        }
            .mainAxisAlignment(MainAxisAlignment.Center)
            .crossAxisAlignment(CrossAxisAlignment.Center)
            .flexible(false)
            .width(34.vp)
            .height(34.vp)
            .background(panel, 9.vp)
        VStack {
            Label(num).fontSize(18.fp)
            Label(label).fontSize(10.fp).muted()
        }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start)
        // 卡片底色 + 1px 描边（原型 .stat-card：--bg-card 白卡 + border 1px var(--border)）；
        // 缺背景/描边时内容像浮在页面上，层次不清。
    }
        .spacing(10.vp)
        .crossAxisAlignment(CrossAxisAlignment.Center)
        .flex()
        .padding(12.vp, 14.vp)
        .surface(SurfaceStyle(cardBg, border: edgeOf(model), radius: 14.0, borderWidth: 1.0))
}

// 趋势折线图（原型 settings-redesign.html #trend-svg：金色折线 + 向下渐变面积 + 网格线）。
// 早期因「框架无折线绘制件」降级为纯布局柱图；现直接用 Renderer 的 strokeLine /
// 纵向渐变 / 圆点等绘制件自定义 Widget 直绘，还原原型折线效果。
private func trendLine(model: AppModel, data: ArrayList<TrendPoint>): Unit {
    if (data.size == 0) {
        Label("暂无趋势数据").fontSize(12.fp).muted()
        return
    }
    var total = 0
    for (p in data) {
        total += p.count
    }
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    Label("最近 30 天 · 总阅读: ${total}").fontSize(11.fp).muted()
    // fillWidth 撑满卡片内容区（同柱图容器须显式占宽的原因）。
    TrendLineChart(accent, data).fillWidth()
}

// 折线图直绘件：网格线 + 折线 + 渐变面积 + 最高点圆点（对齐原型 #trend-svg 视觉）。
class TrendLineChart <: Widget {
    private let accent: Color
    private let data: ArrayList<TrendPoint>
    private var frame = Rect.zero()

    public init(accent: Color, data: ArrayList<TrendPoint>) {
        this.accent = accent
        this.data = data
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(available.w, 120.0)
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
    }

    public func draw(ctx: UiContext): Unit {
        // 绘图区四边留白（原型 pl/pr/pt/pb 收窄，左侧不留刻度文字，给折线更宽空间）。
        let left = frame.x + 4.0
        let top = frame.y + 6.0
        let right = frame.x + frame.w - 4.0
        let bottom = frame.y + frame.h - 4.0
        let plotW = right - left
        let plotH = bottom - top
        let n = data.size
        if (plotW <= 0.0 || plotH <= 0.0 || n < 2) {
            return
        }
        // 纵轴上限：最大值向上取整到 10 的倍数（保底 10），网格落整数档。
        var maxV: Int64 = 1
        for (p in data) {
            if (p.count > maxV) {
                maxV = p.count
            }
        }
        var axisMaxVal = ((maxV + 9) / 10) * 10
        if (axisMaxVal < 10) {
            axisMaxVal = 10
        }
        let axisMax = Float64(axisMaxVal)
        // 数据点屏幕坐标 + 最高点下标。
        let px = ArrayList<Float32>()
        let py = ArrayList<Float32>()
        var maxIdx: Int64 = 0
        var i: Int64 = 0
        while (i < n) {
            let fx = Float64(i) / Float64(n - 1)
            px.add(Float32(Float64(left) + Float64(plotW) * fx))
            let v = Float64(data[i].count)
            py.add(Float32(Float64(top) + Float64(plotH) * (1.0 - v / axisMax)))
            if (data[i].count > data[maxIdx].count) {
                maxIdx = i
            }
            i += 1
        }
        // 水平网格线（原型 rgba(128,128,128,.15)）：0、1/3、2/3、1 四档。
        let gridColor = Color.rgba(128, 128, 128, 38)
        var g: Int64 = 0
        while (g <= 3) {
            let gy = top + plotH * Float32(g) / 3.0
            ctx.renderer.line(left, gy, right, gy, gridColor)
            g += 1
        }
        // 折线下方面积（原型纵向渐变 金 35% → 透明）：按 ~4vp 细条用纵向渐变逼近，
        // 顶端跟随折线插值高度，alpha 随高度按原型全局渐变换算。
        let sliceW: Float32 = 4.0
        var x = left
        while (x < right) {
            let yLine = trendYAt(px, py, left, plotW, x)
            let hArea = bottom - yLine
            if (hArea > 0.5) {
                let topAlpha = Int64(89.0 * Float64(bottom - yLine) / Float64(plotH))
                var w = sliceW
                if (right - x < w) {
                    w = right - x
                }
                ctx.renderer.fillVerticalGradient(Rect(x, yLine, w, hArea), accent.withAlpha(topAlpha),
                    accent.withAlpha(0))
            }
            x += sliceW
        }
        // 折线（原型 stroke 2px、圆角连接）：相邻点 strokeLine 圆帽拼接平滑。
        let pen = Pen(width: 2.0, color: accent)
        var j: Int64 = 1
        while (j < n) {
            ctx.renderer.strokeLine(px[j - 1], py[j - 1], px[j], py[j], pen)
            j += 1
        }
        // 最高点圆点（原型 circle r=3）。
        ctx.renderer.fillCircle(px[maxIdx], py[maxIdx], 3.0, accent)
    }

    public func handle(_: UiContext, _: UiEvent): Bool {
        false
    }

    // 折线在横坐标 x 处的插值高度（分段线性）。
    private func trendYAt(px: ArrayList<Float32>, py: ArrayList<Float32>, left: Float32, plotW: Float32, x: Float32): Float32 {
        let n = px.size
        if (x <= left) {
            return py[0]
        }
        if (x >= left + plotW) {
            return py[n - 1]
        }
        let t = Float64(x - left) / Float64(plotW) * Float64(n - 1)
        var idx = Int64(t)
        if (idx >= n - 1) {
            idx = n - 2
        }
        let frac = Float32(t - Float64(idx))
        py[idx] + (py[idx + 1] - py[idx]) * frac
    }
}

// 最近活动列表（原型 .s-row：封面 + 标题 + 页数进度）。
// 异步列表必须 ForEach(key) 而非裸 for：无 key 的子节点在数据到达后的重建中
// 会按位置错位，出现行跑出卡片、按钮错位的假象（真机实测确认）。
private func recentList(model: AppModel, items: SearchItemView, emptyText: String): Unit {
    if (items.size == 0) {
        Label(emptyText).fontSize(12.fp).muted()
        return
    }
    ForEach(items, key: {it: SearchItem => it.arcid}) {
        it => HStack {
            if (it.coverAssetId > 0) {
                remoteImage(model, "asset:${it.coverAssetId}", "/api/assets/${it.coverAssetId}", 36.vp, 48.vp)
            } else {
                VStack {
                    Label("无\n封面").fontSize(9.fp).muted()
                }
                    .mainAxisAlignment(MainAxisAlignment.Center)
                    .crossAxisAlignment(CrossAxisAlignment.Center)
                    .width(36.vp)
                    .height(48.vp)
                    .background(if (model.isLight()) {
                        LANLU_L_PANEL_RAISED
                    } else {
                        LANLU_PANEL_RAISED
                    }, 6.vp)
            }
            VStack {
                Label(it.title).fontSize(12.fp).maxLines(1)
                Label("${it.pagecount} 页 · 已读 ${it.progress} 页").fontSize(10.fp).muted()
            }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
    }
}

// 取字符串首字符（UTF-8 安全）：按首字节判断字符长度 1-4 字节，
// 避免多字节字符（中文等）被按字节截断成非法 UTF-8 序列（真机崩溃实证）。
func firstChar(s: String): String {
    if (s.size == 0) {
        return "?"
    }
    let b = s[0]
    let len = if (b < 0x80) {
        1
    } else if ((b & 0xE0) == 0xC0) {
        2
    } else if ((b & 0xF0) == 0xE0) {
        3
    } else {
        4
    }
    return s[0..min(len, s.size)]
}

// 头像首字符（空串回落 ?）。
private func avatarHead(username: String): String {
    firstChar(username)
}

// ── 字体扫描：运行时读取系统已安装字体 ──

// 字体项：路径 + 展示名。空路径 = 系统默认。
public class FontItem {
    public let path: String
    public let label: String

    public init(path: String, label: String) {
        this.path = path
        this.label = label
    }
}

// 通过 font-kit 的平台字体源枚举系统字体，不推测字体安装目录。
private func scanSystemFonts(): ArrayList<FontItem> {
    let list = ArrayList<FontItem>()
    // 首位：系统默认（空路径 = 让 NativeTextRenderer 走候选列表）
    list.add(FontItem("", "系统默认"))
    for (font in systemFonts()) {
        list.add(FontItem(font.path, font.family))
    }
    list
}

// 当前应显示的主题分段索引：优先跟随待处理目标，避免涟漪动画期间分段回跳；
// 外部入口（标题栏主题钮）切换后也由它直接派生，不能只读缓存初值。
private func displayedThemeIndex(model: AppModel): Int64 {
    let mode = if (model.themeRippleTarget.size > 0) {
        model.themeRippleTarget
    } else {
        model.settings.theme
    }
    themeToIndex(mode)
}

private func appearancePage(model: AppModel): Unit {
    pageHeader("外观", "界面主题，切换后立即生效并持久化")
    detailCard(model, "主题") {
        settingRowIcon(model, "主题", "暗色为默认；切换经 setTheme 落盘并即时应用", GhostGlyph.Theme) {
            // get 每帧从模型派生（标题栏与设置页共享单一事实来源）；set 写回 model.setTheme。
            let themeIdx = rememberState<Int64>("settings.themeIdx", {=> displayedThemeIndex(model)})
            SegmentedControl(
                ["暗色", "亮色"],
                themeIdx.project(
                    get: {_ => displayedThemeIndex(model)},
                    set: {
                        _, v =>
                            model.setTheme(indexToTheme(v))
                            return v
                    }
                )
            ).testId("settings.theme")
        }
    }
    fontCard(model)
}

// ── 字体设置卡片 ──

private func fontCard(model: AppModel): Unit {
    let fonts = rememberState<ArrayList<FontItem>>("settings.fonts", {=> scanSystemFonts()}).value
    // 初始化选中索引：按当前 fontPath 匹配字体列表
    let selected = rememberState<Int64>(
        "settings.fontIdx",
        {
            =>
                var idx: Int64 = 0
                for (i in 0..fonts.size) {
                    if (fonts[i].path == model.settings.fontPath) {
                        idx = i
                        break
                    }
                }
                idx
        }
    )
    // 下拉控件会对长列表滚动并只绘制可见项，因此传入全部字体。
    let labels = ArrayList<String>()
    for (i in 0..fonts.size) {
        labels.add(fonts[i].label)
    }
    detailCard(model, "界面字体") {
        settingRowIcon(model, "字体", "选择系统字体；需重启客户端生效", GhostGlyph.Pages) {
            Dropdown(labels.toArray(), selected, key: "fontSelect").testId("settings.font")
        }
    }
    // 检测用户选择变更，写入设置并落盘
    let idx = selected.value
    if (idx >= 0 && idx < fonts.size && fonts[idx].path != model.settings.fontPath) {
        model.setFontPath(fonts[idx].path)
    }
}

private func languagePage(model: AppModel): Unit {
    pageHeader(model.t("language.title"), model.t("language.description"))
    let selected = rememberState<Int64>("settings.languageIdx",
        {=> languagePreferenceToIndex(model.settings.languagePreference)})
    detailCard(model, model.t("language.title")) {
        settingRowIcon(model, model.t("language.title"),
            model.t("language.systemDetail", params: [("language", model.effectiveLanguageName())]), GhostGlyph.Globe) {
            Dropdown(
                [model.t("language.system"), model.t("language.chinese"), model.t("language.english")],
                selected.project(
                    get: {index => index},
                    set: {
                        _, index =>
                            model.setLanguagePreference(indexToLanguagePreference(index))
                            return index
                    }
                ),
                key: "languageSelect"
            ).testId("settings.language")
        }
    }
}

private func cachePage(model: AppModel): Unit {
    pageHeader(model.t("settings.cache"), model.t("cache.subtitle"))
    detailCard(model, model.t("cache.images")) {
        Label(model.cacheInfo.value).fontSize(12.fp).muted()
        HStack {
            // 清理成功由 model.clearCache 内部 toast（磁盘 + 两级纹理缓存一并复位）。
            Button(model.t("cache.clear"), {=> model.clearCache()})
                .key("cache.clear")
                .role(ButtonRole.Danger)
                .testId("settings.cache.clear")
            Label(model.t("cache.currentServerOnly")).fontSize(11.fp).muted()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
    }
}

private func aboutPage(model: AppModel): Unit {
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    pageHeader(model.t("settings.about"), model.t("about.subtitle"))
    detailCard(model, model.t("about.client")) {
        Label("v0.1.0 · CangjieGUI").fontSize(12.fp).muted()
        // 链接类入口暂无对应能力，点击走统一「暂未实现」toast（同书库惯例）。
        ClickArea(onClick: {=> model.todoToast(model.t("about.project"))}, label: model.t("about.project"),
            testId: "settings.about.project") {
            settingRowIcon(model, model.t("about.project"), "", GhostGlyph.Home) {
                Icon(IconName.ChevronRight, size: 13.vp, color: muted)
            }
        }
        ClickArea(onClick: {=> model.todoToast(model.t("about.licenses"))}, label: model.t("about.licenses"),
            testId: "settings.about.licenses") {
            settingRowIcon(model, model.t("about.licenses"), "", GhostGlyph.Pages) {
                Icon(IconName.ChevronRight, size: 13.vp, color: muted)
            }
        }
        ClickArea(onClick: {=> model.todoToast(model.t("about.checkUpdates"))}, label: model.t("about.checkUpdates"),
            testId: "settings.about.checkUpdates") {
            settingRowIcon(model, model.t("about.checkUpdates"), model.t("about.latest"),
                GhostGlyph.Named(IconName.Refresh)) {
                Icon(IconName.ChevronRight, size: 13.vp, color: muted)
            }
        }
    }
}

// ---- 退出登录确认（原型 #confirm-mask）----

private func logoutConfirmModal(model: AppModel, logoutOpen: State<Bool>): Unit {
    Modal(logoutOpen, body: {
        => VStack {
            Label("退出登录？").fontSize(15.fp)
            Label("将清除该服务器在本机保存的会话，服务器与缓存目录会保留。").fontSize(12.fp).muted().wrap()
            HStack {
                Spacer()
                Button("取消", {=> logoutOpen.value = false}).style(ghostStyleOf(model))
                Button(
                    "退出登录",
                    {
                        =>
                            logoutOpen.value = false
                            model.logout()
                    }
                ).role(ButtonRole.Danger)
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(320.vp)
    })
}

// ==================== 设置区共享件（原型徽章/表单/确认框） ====================

public enum PillTone {
    Accent | Blue | Green | Red | Orange | Gray | Outline
}

// 徽章（原型 .badge）：10fp 圆角色块文字；透明底色的rgba与原型 CSS 一致。
func pill(model: AppModel, text: String, tone: PillTone): Unit {
    let (bg, fg) = pillColors(model, tone)
    Label(text).fontSize(10.fp).foregroundColor(fg).padding(8.vp, 1.vp).background(bg, 999.vp)
}

private func pillColors(model: AppModel, tone: PillTone): (Color, Color) {
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    let accentSoft = if (model.isLight()) {
        LANLU_L_ACCENT_SOFT
    } else {
        LANLU_ACCENT_SOFT
    }
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    match (tone) {
        case PillTone.Accent => (accentSoft, accent)
        case PillTone.Blue => (Color.rgba(80, 140, 220, 40), Color.rgb(0x6E, 0xA8, 0xE8))
        case PillTone.Green => (Color.rgba(76, 175, 125, 40), Color.rgb(0x4C, 0xAF, 0x7D))
        case PillTone.Red => (Color.rgba(224, 93, 93, 40), Color.rgb(0xE0, 0x5D, 0x5D))
        case PillTone.Orange => (Color.rgba(224, 152, 60, 40), Color.rgb(0xE0, 0x98, 0x3C))
        case PillTone.Gray => (Color.rgba(128, 128, 128, 36), muted)
        case PillTone.Outline => (Color.rgba(0, 0, 0, 0), muted)
    }
}

// 表单字段（原型 .form-item）：标签 + 输入框。
// cui TextField 无 placeholder 具名参数：ZStack 上叠一层不消费事件的 muted Label 实现
// （Label.handle 返回 false，点击穿透到 TextField；文本与框内同位：左 8vp、38vp 高内垂直居中）。
func formField(label: String, text: State<String>, placeholder: String, masked!: Bool = false): Unit {
    VStack {
        Label(label).fontSize(11.fp).muted()
        ZStack {
            TextField(text, masked: masked, label: Some(label))
            if (text.value.size == 0 && placeholder.size > 0) {
                Label(placeholder).fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
            }
        }.alignment(Alignment.TopLeading)
    }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
}

// 通用确认弹窗（原型 #confirm-mask）：destructive 动作二次确认。
func confirmModal(model: AppModel, open: State<Bool>, title: String, desc: String, confirmText: String,
    onConfirm: () -> Unit): Unit {
    Modal(open, body: {
        => VStack {
            Label(title).fontSize(15.fp)
            Label(desc).fontSize(12.fp).muted().wrap()
            HStack {
                Spacer()
                Button("取消", {=> open.value = false}).style(ghostStyleOf(model))
                Button(
                    confirmText,
                    {
                        =>
                            open.value = false
                            onConfirm()
                    }
                ).role(ButtonRole.Danger)
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(340.vp)
    })
}

// 列表加载占位（数据未到时的一行提示）。
func pageLoading(model: AppModel, text: String): Unit {
    VStack {
        Label(text).fontSize(12.fp).muted()
    }
        .mainAxisAlignment(MainAxisAlignment.Center)
        .crossAxisAlignment(CrossAxisAlignment.Center)
        .fillWidth()
        .height(120.vp)
}

// Bool 初值 + 提交回调的开关绑定件（绑定语义同外观页主题分段）。
// 注意：rememberState key 必须按调用点唯一化（由调用方拼 id，见下方注释），
// 简单起见本实现每次重建生成独立 key——列表行场景用 `switchBindKeyed`。
func switchBindKeyed(key: String, v0: Bool, onSet: (Bool) -> Unit): Bindable<Bool> {
    // key 带初值：服务端数据刷新导致 v0 变化时切换新 State，避免沿用旧开关状态（同 users.role）。
    rememberState<Bool>("swbind.${key}.${v0}", {=> v0}).project(
        get: {v => v},
        set: {
            _, v =>
                onSet(v);
                return v
        }
    )
}

// ---- 账户安全（原型 settings-redesign.html 账户区：当前用户/凭据/TOTP/Passkey/会话/API Token） ----
// TOTP 注册（扫码绑定）与 Passkey 注册依赖二维码展示/平台 WebAuthn，桌面端首版不实现，
// 客户端只做状态展示与关闭/删除（YAGNI，TOTP 未启用态显示提示文案）。
private func authPage(model: AppModel): Unit {
    // 进场加载一次（rememberState 随页面卸载清除，每次进入重拉，同概览页）。
    let loaded = rememberState<Bool>("auth.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadAuthSecurity()
    }
    pageHeader("账户安全", "管理您的账户信息、密码和登录设备")

    // ---- 当前用户卡（原型 acct-card：头像 + 徽章 + 操作） ----
    detailCard(model, "当前用户") {
        HStack {
            VStack {
                Label(avatarHead(model.settings.username)).fontSize(20.fp).foregroundColor(Color.rgb(255, 255, 255))
            }
                .mainAxisAlignment(MainAxisAlignment.Center)
                .crossAxisAlignment(CrossAxisAlignment.Center)
                .flexible(false)
                .width(48.vp)
                .height(48.vp)
                .background(Color.rgb(0x3B, 0x55, 0x7D), 24.vp)
            VStack {
                HStack {
                    Label(model.settings.username).fontSize(15.fp)
                    if (model.isAdmin.value) {
                        pill(model, "管理员", PillTone.Accent)
                    }
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                Label(model.settings.serverUrl).fontSize(11.fp).muted().maxLines(1)
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
    }

    // ---- 修改凭据（原型卡片 1） ----
    let credName = rememberState<String>("auth.credName", {=> model.settings.username})
    let credPw = rememberState<String>("auth.credPw", {=> ""})
    detailCard(model, "修改凭据") {
        formField("用户名", credName, model.settings.username)
        formField("新密码", credPw, "请输入新密码（至少6位）", masked: true)
        HStack {
            Button(
                "保存",
                {
                    =>
                        // 用户名与密码均为空时不提交，避免空操作 toast。
                        if (credName.value.trimAscii().size == 0 && credPw.value.size == 0) {
                            return
                        }
                        if (credPw.value.size == 0 || credPw.value.size >= 6) {
                            model.actChangeCredentials(credName.value.trimAscii(), credPw.value)
                            credPw.value = ""
                        }
                }
            ).role(ButtonRole.Primary).testId("settings.auth.saveCred")
        }.hug().padding(0.vp, 12.vp, 0.vp, 0.vp)
    }

    // ---- 双重验证（原型卡片 2：状态行 + 恢复码 + 关闭） ----
    let totpOffOpen = rememberState<Bool>("auth.totpOffOpen", {=> false})
    detailCard(model, "双重验证") {
        match (model.totpStatus.value) {
            case Some(tp) =>
                if (tp.enabled) {
                    settingRow(model, "双重验证已启用",
                        "${tp.credentialName} · 创建于 ${tp.createdAt} · 未使用恢复码数量: ${tp.recoveryCodesRemaining}") {
                        Button("刷新", {=> model.loadAuthSecurity()})
                            .style(ghostStyleOf(model))
                            .testId("settings.auth.totp.refresh")
                    }
                    settingRow(model, "恢复码", "重新生成后，旧恢复码将全部失效") {
                        Button("重新生成恢复码", {=> model.actTotpRegenerate()})
                            .style(ghostStyleOf(model))
                            .testId("settings.auth.totp.regen")
                    }
                    settingRow(model, "关闭双重验证", "") {
                        Button("关闭双重验证", {=> totpOffOpen.value = true})
                            .role(ButtonRole.Danger)
                            .testId("settings.auth.totp.disable")
                    }
                } else {
                    settingRow(model, "双重验证未启用", "TOTP 绑定需扫码，请在 Web 前端或移动端的账户安全页完成设置") {
                        Label("").fontSize(12.fp).muted()
                    }
                }
            case None => pageLoading(model, "加载中…")
        }
    }
    confirmModal(model, totpOffOpen, "关闭双重验证？", "关闭后账号将仅受密码保护，安全性会降低。", "关闭", {
        => model.actTotpDisable()
    })

    // ---- Passkey（原型卡片 3：列表 + 删除；注册走平台 WebAuthn，桌面端占位） ----
    detailCard(model, "Passkey 管理") {
        let list = model.passkeys.value
        if (list.size == 0) {
            Label("暂无 Passkey").fontSize(12.fp).muted()
        }
        ForEach(list, key: {pk: PasskeyItem => "${pk.id}"}) {
            pk => HStack {
                VStack {
                    HStack {
                        Label(if (pk.name.size > 0) {
                            pk.name
                        } else {
                            "未命名 Passkey"
                        }).fontSize(13.fp)
                        if (pk.algorithm.size > 0) {
                            pill(model, pk.algorithm, PillTone.Outline)
                        }
                        if (pk.userVerified) {
                            pill(model, "已验证用户", PillTone.Gray)
                        }
                    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                    Label("credentialId: ${pk.credentialId} · 最后活跃: ${pk.lastUsedAt}")
                        .fontSize(10.fp)
                        .muted()
                        .maxLines(1)
                }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                Button("删除", {=> model.actRevokePasskey(pk.id)})
                    .role(ButtonRole.Danger)
                    .testId("settings.auth.passkey.delete.${pk.id}")
            }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().padding(0.vp, 6.vp)
        }
    }

    // ---- 登录设备（原型卡片 4：会话列表 + 撤销） ----
    let revokeOthersOpen = rememberState<Bool>("auth.revokeOthersOpen", {=> false})
    detailCard(model, "登录设备列表") {
        HStack {
            Spacer()
            Button("退出其他设备", {=> revokeOthersOpen.value = true})
                .style(ghostStyleOf(model))
                .testId("settings.auth.sessions.revokeOthers")
            Button("刷新", {=> model.loadAuthSecurity()})
                .style(ghostStyleOf(model))
                .testId("settings.auth.sessions.refresh")
        }.spacing(8.vp).fillWidth()
        let list = model.sessions.value
        if (list.size == 0) {
            Label("暂无登录设备").fontSize(12.fp).muted()
        }
        ForEach(list, key: {s: SessionItem => "${s.id}"}) {
            s => HStack {
                VStack {
                    HStack {
                        Label(if (s.name.size > 0) {
                            s.name
                        } else {
                            "未知设备"
                        }).fontSize(13.fp)
                        if (s.prefix.size > 0) {
                            pill(model, s.prefix, PillTone.Outline)
                        }
                        if (s.current) {
                            pill(model, "当前设备", PillTone.Accent)
                        }
                    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                    Label("创建时间: ${s.createdAt} · 最后活跃: ${s.lastUsedAt} · IP: ${s.lastUsedIp}")
                        .fontSize(10.fp)
                        .muted()
                        .maxLines(1)
                }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                if (s.current) {
                    // 登出当前设备等同退出登录，首版走统一占位 toast（同书库惯例）。
                    Button("登出", {=> model.todoToast("登出当前设备")})
                        .role(ButtonRole.Danger)
                        .testId("settings.auth.session.logout.${s.id}")
                } else {
                    Button("撤销登录", {=> model.actRevokeSession(s.id)})
                        .role(ButtonRole.Danger)
                        .testId("settings.auth.session.revoke.${s.id}")
                }
            }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(0.vp, 6.vp)
        }
    }
    confirmModal(model, revokeOthersOpen, "确认退出其他设备？", "当前设备会保持登录，其他所有登录设备会立即失效。",
        "退出其他设备", {
            => model.actRevokeOtherSessions()
        })

    // ---- API Token（原型卡片 5：创建 + 列表 + 删除） ----
    let tokenName = rememberState<String>("auth.tokenName", {=> ""})
    detailCard(model, "API Token 管理") {
        HStack {
            // cui TextField 无 placeholder 具名参数，沿用 formField 的叠层占位做法。
            HStack {
                ZStack {
                    TextField(tokenName.project(get: {v => v}, set: {_, v => v}), key: "auth.tokenName",
                        label: Some("Token名称")).testId("settings.auth.token.name")
                    if (tokenName.value.size == 0) {
                        Label("Token名称，例如: api, script").fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
                    }
                }.alignment(Alignment.TopLeading)
            }.flex()
            Button("创建Token", {
                => if (tokenName.value.trimAscii().size > 0) {
                    model.actCreateToken(tokenName.value.trimAscii())
                    tokenName.value = ""
                }
            }).role(ButtonRole.Primary).testId("settings.auth.token.create")
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center)
        let list = model.apiTokens.value
        if (list.size == 0) {
            Label("暂无API Token").fontSize(12.fp).muted()
        }
        ForEach(list, key: {t: TokenItem => "${t.id}"}) {
            t => HStack {
                Label(if (t.name.size > 0) {
                    t.name
                } else {
                    "未命名Token"
                }).fontSize(13.fp)
                if (t.prefix.size > 0) {
                    pill(model, t.prefix, PillTone.Outline)
                }
                Spacer()
                Button("删除", {=> model.actRevokeToken(t.id)})
                    .role(ButtonRole.Danger)
                    .testId("settings.auth.token.delete.${t.id}")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(0.vp, 6.vp)
        }
    }
}
