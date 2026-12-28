package lanlu_client_next.ui

import cui.*
import fontkit_ffi.systemFonts
import lanlu_client_next.app.*
import lanlu_client_next.net.{SearchItem, SearchItemView, TrendPoint, PasskeyItem, SessionItem, TokenItem, TokenPermissionDef}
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
                    case 1 => authPage(model, logoutOpen)
                    case 5 => diagnosticsPage(model)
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
                    case _ => placeholderPage(model, "")
                }
            }.spacing(16.vp).crossAxisAlignment(CrossAxisAlignment.Start)
            content.fillWidth().padding(22.vp, 26.vp, 22.vp, 48.vp)
        }
    }.spacing(0.0)
    // Modal 不占布局空间（measure 返回零），作为兄弟节点挂在页面根部（同 login_view）。
    logoutConfirmModal(model, logoutOpen)
    stepUpDialog(model)
}

// 二次认证弹窗（对齐 Web StepUpDialog）：高风险操作前确认当前密码 / TOTP / 恢复码。
// 原生桌面端无 WebAuthn 能力，若服务端列出 passkey 方式仅提示不可用。
private func stepUpDialog(model: AppModel): Unit {
    let method = rememberState<Int64>("stepup.method", {=> 0}) // 0=password 1=totp
    let totpMode = rememberState<Int64>("stepup.totpMode", {=> 0}) // 0=code 1=recovery
    let password = rememberState<String>("stepup.password", {=> ""})
    let code = rememberState<String>("stepup.code", {=> ""})
    let recovery = rememberState<String>("stepup.recovery", {=> ""})
    // 每次打开都回到密码方式并清空上一次输入。
    let openGen = rememberState<Int64>("stepup.openGen", {=> 0})
    let lastOpen = rememberState<Bool>("stepup.wasOpen", {=> false})
    if (model.stepUpOpen.value && !lastOpen.value) {
        method.value = 0
        totpMode.value = 0
        password.value = ""
        code.value = ""
        recovery.value = ""
        openGen.value += 1
    }
    // State 同值赋值也会推进 revision：只在开关变化时写，否则空闲帧永不收敛。
    if (lastOpen.value != model.stepUpOpen.value) {
        lastOpen.value = model.stepUpOpen.value
    }
    Modal(model.stepUpOpen, onDismiss: {=> model.cancelStepUp()}, body: {
        => VStack {
            Label("二次认证").fontSize(15.fp)
            Label(if (model.stepUpPurpose.value.size > 0) {
                model.stepUpPurpose.value
            } else {
                "这是高风险操作，请先完成一次身份确认。"
            }).fontSize(12.fp).muted().wrap()
            if (model.stepUpLoading.value) {
                Label("正在获取验证方式…").fontSize(12.fp).muted()
            } else {
                let methods = model.stepUpMethods.value
                let hasTotp = methods.contains("totp")
                let hasPasskey = methods.contains("passkey")
                if (hasTotp) {
                    HStack {
                        Button("密码", {=> method.value = 0})
                            .style(if (method.value == 0) {
                                SurfaceStyle(LANLU_ACCENT, radius: 8.0)
                            } else {
                                ghostStyleOf(model)
                            })
                            .testId("stepup.method.password")
                        Button("TOTP", {=> method.value = 1})
                            .style(if (method.value == 1) {
                                SurfaceStyle(LANLU_ACCENT, radius: 8.0)
                            } else {
                                ghostStyleOf(model)
                            })
                            .testId("stepup.method.totp")
                    }.spacing(8.vp).hug()
                }
                if (method.value == 0 || !hasTotp) {
                    formField("当前密码", password, "请输入当前密码", masked: true)
                } else {
                    HStack {
                        Button("验证码", {=> totpMode.value = 0})
                            .style(if (totpMode.value == 0) {
                                SurfaceStyle(LANLU_ACCENT, radius: 8.0)
                            } else {
                                ghostStyleOf(model)
                            })
                            .testId("stepup.totp.mode.code")
                        Button("恢复码", {=> totpMode.value = 1})
                            .style(if (totpMode.value == 1) {
                                SurfaceStyle(LANLU_ACCENT, radius: 8.0)
                            } else {
                                ghostStyleOf(model)
                            })
                            .testId("stepup.totp.mode.recovery")
                    }.spacing(8.vp).hug()
                    if (totpMode.value == 0) {
                        formField("TOTP 验证码", code, "6 位验证码")
                    } else {
                        formField("恢复码", recovery, "输入一个未使用的恢复码")
                    }
                }
                if (hasPasskey) {
                    Label("Passkey 二次认证在当前平台不可用，请使用密码或 TOTP。")
                        .fontSize(11.fp).muted().wrap().testId("stepup.passkey.unavailable")
                }
                if (model.stepUpError.value.size > 0) {
                    Label(model.stepUpError.value).fontSize(12.fp).foregroundColor(LANLU_DANGER).wrap()
                        .testId("stepup.error")
                }
                HStack {
                    Spacer()
                    Button("取消", {=> model.cancelStepUp()}).style(ghostStyleOf(model)).testId("stepup.cancel")
                    Button("确认", {
                        =>
                            if (method.value == 0 || !hasTotp) {
                                model.submitStepUpPassword(password.value)
                            } else if (totpMode.value == 0) {
                                model.submitStepUpTotp(code.value, "")
                            } else {
                                model.submitStepUpTotp("", recovery.value)
                            }
                    }).role(ButtonRole.Primary).enabled(!model.stepUpSubmitting.value).testId("stepup.confirm")
                }.spacing(8.vp).fillWidth()
            }
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(360.vp)
    })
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

// 兜底占位页（未知板块索引时保留稳定出口）。
func placeholderPage(model: AppModel, name: String): Unit {
    pageHeader(name, "")
    VStack {
        Label("该设置板块暂不可用").fontSize(14.fp)
        Label("请从左侧导航选择其他板块").fontSize(12.fp).muted()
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

private func diagnosticsPage(model: AppModel): Unit {
    let loaded = rememberState<Bool>("diagnostics.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.refreshCacheInfo()
        model.loadDiagnostics()
        model.loadServerInfo()
    }
    pageHeader(model.t("settings.diagnostics"), "客户端运行状态与缓存诊断信息")
    let serverName = match (model.serverInfo.value) {
        case Some(info) => if (info.name.size > 0) { info.name } else { "-" }
        case None => "加载中…"
    }
    let serverVersion = match (model.serverInfo.value) {
        case Some(info) => if (info.versionDesc.size > 0) {
            info.versionDesc
        } else {
            "${info.versionName} ${info.version}"
        }
        case None => "-"
    }
    detailCard(model, "客户端状态") {
        settingRow(model, "客户端版本", "当前桌面客户端构建") {
            Label("v0.1.0 · CangjieGUI").fontSize(12.fp).muted()
        }
        settingRow(model, "服务器地址", model.settings.serverUrl) {
            Label(serverName).fontSize(12.fp).muted()
        }
        settingRow(model, "服务器版本", "") {
            Label(serverVersion).fontSize(12.fp).muted()
        }
        settingRow(model, "当前用户", if (model.isAdmin.value) { "管理员会话" } else { "普通会话" }) {
            Label(model.settings.username).fontSize(12.fp).muted()
        }
    }
    detailCard(model, "缓存诊断") {
        settingRow(model, "图片缓存占用", model.cacheInfo.value) {
            Button("刷新", {
                =>
                    model.refreshCacheInfo()
                    model.loadDiagnostics()
            }).style(ghostStyleOf(model)).testId("settings.diagnostics.refresh")
        }
        settingRow(model, "已跟踪图片资源", "图片状态表当前条目数") {
            Label("${model.imageStates.size}").fontSize(12.fp).muted()
        }
        settingRow(model, "纹理淘汰重解码次数", "像素纹理被预算淘汰后重新解码的累计次数") {
            Label("${model.pixelEvictRedecodeCount}").fontSize(12.fp).muted().testId("settings.diagnostics.evictCount")
        }
        settingRow(model, "离线缓存", if (model.diagnosticsLoading.value) { "正在读取…" } else { model.diagnosticsOffline.value }) {
            if (model.diagnosticsLoading.value) {
                Spinner(14.0, if (model.isLight()) { LANLU_L_ACCENT } else { LANLU_ACCENT })
            } else {
                Label("").fontSize(12.fp).muted()
            }
        }
    }
    detailCard(model, "排查说明") {
        Label("诊断信息用于定位图片加载、离线缓存与服务器连接问题。清空缓存可在「缓存」板块执行。")
            .fontSize(12.fp).muted().wrap().tight()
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
        // 桌面端未接内置浏览器：项目主页/许可信息复制到剪贴板并提示。
        ClickArea(onClick: {
            =>
                Clipboard.setText("https://github.com/copurxia/lanlu")
                model.toaster.show("已复制项目主页地址到剪贴板", kind: ToastKind.Success)
        }, label: model.t("about.project"), testId: "settings.about.project") {
            settingRowIcon(model, model.t("about.project"), "https://github.com/copurxia/lanlu", GhostGlyph.Home) {
                Icon(IconName.ChevronRight, size: 13.vp, color: muted)
            }
        }
        ClickArea(onClick: {
            =>
                Clipboard.setText("BSD 3-Clause License · https://github.com/copurxia/lanlu/blob/main/LICENSE")
                model.toaster.show("已复制开源许可信息到剪贴板", kind: ToastKind.Success)
        }, label: model.t("about.licenses"), testId: "settings.about.licenses") {
            settingRowIcon(model, model.t("about.licenses"), "BSD 3-Clause License", GhostGlyph.Pages) {
                Icon(IconName.ChevronRight, size: 13.vp, color: muted)
            }
        }
        ClickArea(onClick: {=> model.toaster.show(model.t("about.latest"), kind: ToastKind.Info)},
            label: model.t("about.checkUpdates"), testId: "settings.about.checkUpdates") {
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
// TOTP 绑定以手动密钥/otpauth URI 展示（桌面无二维码库），输入认证器验证码完成启用；
// Passkey 注册/登录依赖平台 WebAuthn，原生桌面端以不可用提示替代，仅保留列表与删除。
private func authPage(model: AppModel, logoutOpen: State<Bool>): Unit {
    // 进场加载一次（rememberState 随页面卸载清除，每次进入重拉，同概览页）。
    let loaded = rememberState<Bool>("auth.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadAuthSecurity()
    }
    pageHeader("账户安全", "管理您的账户信息、密码和登录设备")

    // ---- 当前用户卡（原型 acct-card：头像 + 徽章 + 操作；头像上传对齐 Web AuthProfileCard） ----
    let avatarId = model.avatarAssetId.value
    let avatarKey = if (avatarId > 0) {
        "asset:${avatarId}"
    } else {
        ""
    }
    let avatarUrl = if (avatarId > 0) {
        "/api/assets/${avatarId}"
    } else {
        ""
    }
    let uid = model.accountUserId.value
    let idText = if (uid > 0 && avatarId > 0) {
        "ID: ${uid} • avatar #${avatarId}"
    } else if (uid > 0) {
        "ID: ${uid}"
    } else if (avatarId > 0) {
        "ID: - • avatar #${avatarId}"
    } else {
        "ID: -"
    }
    detailCard(model, "当前用户") {
        HStack {
            userAvatar(model, avatarKey, avatarUrl, model.settings.username, 48.0, testId: "settings.auth.avatar")
            VStack {
                HStack {
                    Label(model.settings.username).fontSize(15.fp)
                    if (model.isAdmin.value) {
                        pill(model, "管理员", PillTone.Accent)
                    }
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                Label(idText).fontSize(11.fp).muted().maxLines(1)
                Label(model.settings.serverUrl).fontSize(11.fp).muted().maxLines(1)
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
            Button(if (model.assetUploading.value) {
                "上传中…"
            } else {
                "更换头像"
            }, {
                =>
                    if (!model.assetUploading.value) {
                        let request = FileDialogs.openFile(options: FileDialogOptions(filters: [
                            FileDialogFilter("图片", "png;jpg;jpeg;webp;gif;avif")
                        ], allowMany: false))
                        model.beginAssetUpload("user_avatar", "", request)
                    }
            }).style(ghostStyleOf(model)).enabled(!model.assetUploading.value).testId("settings.auth.avatar.change")
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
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
                            let name = credName.value.trimAscii()
                            let pw = credPw.value
                            credPw.value = ""
                            if (pw.size > 0) {
                                // 修改密码需二次认证（对齐 Web AuthCredentialsForm）。
                                model.requestStepUp("修改登录密码", StepUpPendingAction("change.credentials", arg1: name, arg2: pw))
                            } else {
                                model.actChangeCredentials(name, "")
                            }
                        }
                }
            ).role(ButtonRole.Primary).testId("settings.auth.saveCred")
        }.hug().padding(0.vp, 12.vp, 0.vp, 0.vp)
    }

    // ---- 双重验证（状态 + 绑定 / 恢复码重新生成 / 关闭；服务端步骤均需 step-up） ----
    let totpOffOpen = rememberState<Bool>("auth.totpOffOpen", {=> false})
    let totpName = rememberState<String>("auth.totpName", {=> "桌面端认证器"})
    let totpCode = rememberState<String>("auth.totpCode", {=> ""})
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
                    formField("TOTP 验证码", totpCode, "重新生成恢复码前输入当前验证码")
                    settingRow(model, "恢复码", "重新生成后，旧恢复码将全部失效") {
                        Button("重新生成恢复码", {
                            =>
                                if (totpCode.value.trimAscii().size == 0) {
                                    model.showError("请输入当前 TOTP 验证码")
                                } else {
                                    let code = totpCode.value.trimAscii()
                                    totpCode.value = ""
                                    model.requestStepUp("重新生成恢复码", StepUpPendingAction("totp.regen", arg1: code))
                                }
                        })
                            .style(ghostStyleOf(model))
                            .testId("settings.auth.totp.regen")
                    }
                    settingRow(model, "关闭双重验证", "") {
                        Button("关闭双重验证", {=> totpOffOpen.value = true})
                            .role(ButtonRole.Danger)
                            .testId("settings.auth.totp.disable")
                    }
                } else {
                    match (model.totpEnrollment.value) {
                        case Some(enr) =>
                            settingRow(model, "绑定双重验证",
                                "在认证器应用输入下方密钥或打开 otpauth URI，再输入生成的验证码完成启用") {
                                Label("待确认").fontSize(12.fp).muted()
                            }
                            VStack {
                                Label("手动密钥: ${enr.manualEntryKey}").fontSize(12.fp).testId(
                                    "settings.auth.totp.secret")
                                Label("otpauth URI: ${enr.otpauthUri}").fontSize(11.fp).muted().wrap()
                                    .testId("settings.auth.totp.uri")
                                Label("账号: ${enr.accountName} · 发行方: ${enr.issuer}").fontSize(11.fp).muted()
                            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
                            formField("绑定验证码", totpCode, "输入认证器当前 6 位验证码")
                            HStack {
                                Button("确认绑定", {
                                    =>
                                        if (totpCode.value.trimAscii().size == 0) {
                                            model.showError("请输入 TOTP 验证码")
                                        } else {
                                            model.actTotpEnrollConfirm(enr.challengeId, totpCode.value.trimAscii(),
                                                totpName.value)
                                            totpCode.value = ""
                                        }
                                }).role(ButtonRole.Primary).testId("settings.auth.totp.confirm")
                                Button("取消", {=> model.totpEnrollment.value = None}).style(ghostStyleOf(model))
                                    .testId("settings.auth.totp.enroll.cancel")
                            }.spacing(8.vp).hug()
                        case None =>
                            settingRow(model, "双重验证未启用", "生成绑定密钥并在认证器应用录入验证码即可启用 TOTP") {
                                Label("").fontSize(12.fp).muted()
                            }
                            formField("认证器名称", totpName, "例如：桌面端认证器")
                            HStack {
                                Button("开始绑定", {
                                    =>
                                        let name = totpName.value.trimAscii()
                                        model.requestStepUp("绑定双重验证", StepUpPendingAction("totp.enroll.start", arg1: name))
                                }).role(ButtonRole.Primary).testId("settings.auth.totp.enroll.start")
                            }.hug()
                    }
                }
            case None => pageLoading(model, "加载中…")
        }
        let codes = model.totpRecoveryCodes.value
        if (codes.size > 0) {
            VStack {
                Label("恢复码（仅显示本次，请妥善保存）").fontSize(13.fp).testId("settings.auth.totp.recoveryCodesTitle")
                for (c in codes) {
                    Label(c).fontSize(12.fp).testId("settings.auth.totp.recoveryCode")
                }
            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(16.vp, 8.vp, 0.vp, 0.vp)
        }
    }
    confirmModal(model, totpOffOpen, "关闭双重验证？", "关闭后账号将仅受密码保护，安全性会降低。", "关闭", {
        => model.requestStepUp("关闭双重验证", StepUpPendingAction("totp.disable"))
    })

    // ---- Passkey（列表 + 删除；注册/登录依赖平台 WebAuthn，原生桌面端不可用） ----
    detailCard(model, "Passkey 管理") {
        Label("当前平台不支持 Passkey 注册与登录（原生桌面端暂无 WebAuthn 能力），可在 Web 端完成注册或管理。")
            .fontSize(11.fp).muted().wrap().testId("settings.auth.passkey.unavailable")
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
                Button("删除", {=> model.requestStepUp("删除 Passkey", StepUpPendingAction("passkey.revoke", id: pk.id))})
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
                    // 登出当前设备等同退出登录，复用统一确认弹窗。
                    Button("登出", {=> logoutOpen.value = true})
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

    // ---- API Token（创建可选权限 + 列表 + 编辑权限 + 删除，对齐 Web AuthTokensCard） ----
    let tokenName = rememberState<String>("auth.tokenName", {=> ""})
    let defs = model.tokenPermissions.value
    var keyBuilder = ""
    for (d in defs) {
        keyBuilder += d.key + ","
    }
    let permSig = keyBuilder
    let newTokenPerms = rememberState<ArrayList<String>>("auth.token.perms.${permSig}",
        {=> allTokenPermissionKeys(model)})
    let editingId = rememberState<Int64>("auth.token.editingId", {=> -1})
    let editingPerms = rememberState<ArrayList<String>>("auth.token.editingPerms", {=> ArrayList<String>()})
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
                    let perms = newTokenPerms.value
                    model.actCreateTokenWithPermissions(tokenName.value.trimAscii(), perms)
                    tokenName.value = ""
                }
            }).role(ButtonRole.Primary).testId("settings.auth.token.create")
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center)
        if (defs.size > 0) {
            VStack {
                Label("新 Token 权限（不选则零权限；留空时默认全选）").fontSize(12.fp).muted()
                tokenPermissionChecklist(model, defs, newTokenPerms.value, "new", { key =>
                    newTokenPerms.value = togglePermissionKey(newTokenPerms.value, key)
                })
            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
        }
        let list = model.apiTokens.value
        if (list.size == 0) {
            Label("暂无API Token").fontSize(12.fp).muted()
        }
        ForEach(list, key: {t: TokenItem => "${t.id}"}) {
            t => VStack {
                HStack {
                    Label(if (t.name.size > 0) {
                        t.name
                    } else {
                        "未命名Token"
                    }).fontSize(13.fp)
                    if (t.prefix.size > 0) {
                        pill(model, t.prefix, PillTone.Outline)
                    }
                    Spacer()
                    Button(if (editingId.value == t.id) {
                        "取消"
                    } else {
                        "编辑权限"
                    }, {
                        =>
                            if (editingId.value == t.id) {
                                editingId.value = -1
                            } else {
                                editingId.value = t.id
                                editingPerms.value = cloneStringList(if (t.hasPermissions) {
                                    t.permissions
                                } else {
                                    allTokenPermissionKeys(model)
                                })
                            }
                    }).style(ghostStyleOf(model)).testId("settings.auth.token.edit.${t.id}")
                    Button("删除", {=> model.actRevokeToken(t.id)})
                        .role(ButtonRole.Danger)
                        .testId("settings.auth.token.delete.${t.id}")
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
                Label("权限: ${tokenPermissionsLabel(model, t)}").fontSize(11.fp).muted().maxLines(2)
                if (editingId.value == t.id) {
                    VStack {
                        HStack {
                            Button("全选", {=> editingPerms.value = allTokenPermissionKeys(model)})
                                .style(ghostStyleOf(model)).testId("settings.auth.token.perm.all")
                            Button("清空", {=> editingPerms.value = ArrayList<String>()})
                                .style(ghostStyleOf(model)).testId("settings.auth.token.perm.clear")
                        }.spacing(8.vp).hug()
                        if (defs.size > 0) {
                            tokenPermissionChecklist(model, defs, editingPerms.value, "edit", { key =>
                                editingPerms.value = togglePermissionKey(editingPerms.value, key)
                            })
                        } else {
                            Label("正在加载权限列表…").fontSize(11.fp).muted()
                        }
                        HStack {
                            Spacer()
                            Button("取消", {=> editingId.value = -1}).style(ghostStyleOf(model))
                                .testId("settings.auth.token.perm.cancel")
                            Button("保存权限", {
                                =>
                                    model.actUpdateTokenPermissions(t.id, editingPerms.value)
                                    editingId.value = -1
                            }).role(ButtonRole.Primary).testId("settings.auth.token.perm.save.${t.id}")
                        }.spacing(8.vp).fillWidth()
                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        .padding(12.vp, 8.vp, 0.vp, 0.vp)
                }
            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth().padding(0.vp, 6.vp)
        }
    }
}

private func cloneStringList(src: ArrayList<String>): ArrayList<String> {
    let out = ArrayList<String>()
    for (s in src) {
        out.add(s)
    }
    out
}

private func allTokenPermissionKeys(model: AppModel): ArrayList<String> {
    let out = ArrayList<String>()
    for (d in model.tokenPermissions.value) {
        out.add(d.key)
    }
    out
}

private func togglePermissionKey(current: ArrayList<String>, key: String): ArrayList<String> {
    let out = ArrayList<String>()
    var removed = false
    for (k in current) {
        if (k == key) {
            removed = true
        } else {
            out.add(k)
        }
    }
    if (!removed) {
        out.add(key)
    }
    out
}

private func permissionLabelOf(model: AppModel, d: TokenPermissionDef): String {
    if (model.language.value == "en" && d.labelEn.size > 0) {
        d.labelEn
    } else {
        d.label
    }
}

private func permissionDescOf(model: AppModel, d: TokenPermissionDef): String {
    if (model.language.value == "en" && d.descriptionEn.size > 0) {
        d.descriptionEn
    } else {
        d.description
    }
}

private func tokenPermissionChecklist(model: AppModel, defs: ArrayList<TokenPermissionDef>, selected: ArrayList<String>,
    prefix: String, onToggle: (String) -> Unit): Unit {
    VStack {
        for (d in defs) {
            let active = selected.contains(d.key)
            HStack {
                Button(if (active) {
                    "已选"
                } else {
                    "未选"
                }, {=> onToggle(d.key)})
                    .style(if (active) {
                        SurfaceStyle(LANLU_ACCENT, radius: 8.0)
                    } else {
                        ghostStyleOf(model)
                    })
                    .testId("settings.auth.token.perm.${prefix}.${d.key}")
                Label(permissionLabelOf(model, d)).fontSize(12.fp).width(96.vp)
                Label(permissionDescOf(model, d)).fontSize(10.fp).muted().maxLines(1).flex()
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
        }
    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

private func tokenPermissionsLabel(model: AppModel, t: TokenItem): String {
    let defs = model.tokenPermissions.value
    let keys = if (t.hasPermissions) {
        t.permissions
    } else {
        allTokenPermissionKeys(model)
    }
    let parts = ArrayList<String>()
    for (k in keys) {
        var found = ""
        for (d in defs) {
            if (d.key == k) {
                found = permissionLabelOf(model, d)
                break
            }
        }
        parts.add(if (found.size > 0) {
            found
        } else {
            k
        })
    }
    if (parts.size == 0) {
        "无权限"
    } else {
        String.join(parts.toArray(), delimiter: "、")
    }
}
