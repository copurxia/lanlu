package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.{SearchItem, SmartFilterItem}
import std.collection.ArrayList

// 与 app 包 SEARCH_SORT_FIELDS 按下标一一对应（改动须两边同步）。
private func sortLabels(model: AppModel): Array<String> {
    [model.t("library.sort.title"), model.t("library.sort.created"), model.t("library.sort.updated"),
        model.t("library.sort.lastRead"), model.t("library.sort.pages"), model.t("library.sort.release")]
}

private func orderLabels(model: AppModel): Array<String> {
    [model.t("library.order.asc"), model.t("library.order.desc")]
}
// 合集聚合开关（原型 home-tools 第二个下拉；消费为查询参数 groupby_tanks，
// 变更即按新规格重取，见 model.applyTankGroupChange）。
private func tankGroupLabels(model: AppModel): Array<String> {
    [model.t("library.group.on"), model.t("library.group.off")]
}

// 浏览模式行规格（原型 §首页 .card{width:168px}：封面宽 168vp、3:4；卡片间距 14vp）；行高 = 封面 + 标题/meta 文本区。
private let BROWSE_COVER_W: Float32 = 168.0
private let BROWSE_COVER_H: Float32 = BROWSE_COVER_W * 4.0 / 3.0 // =224
private let CARD_TEXT_H: Float32 = 50.0 // 标题(13fp)+meta(11fp)+内部间距
// LazyRow 的横向滚动条画在卡片条底部带上，条高须额外留出间隙，否则压到 meta 行。
private let ROW_SCROLLBAR_CLEARANCE: Float32 = 12.0
private let BROWSE_STRIP_H: Float32 = BROWSE_COVER_H + CARD_TEXT_H + ROW_SCROLLBAR_CLEARANCE

// 浏览行定高（纵向虚拟化的 LazyColumn 要求定高行）：行头 + 行内间距 10 + 卡条。
// 行头高 = max(28, textHeight(16fp)+6)（Label 单行测高公式，28 为框架 CUI_SMALL_H 行高
// 下限），随运行期字体与 fontScale 变化，构建期拿不到 UiContext 无法算，故由
// RowHeightProbe 在 measure 时实测写回；估值仅用于首帧起画，一帧内收敛到真实值。
private let BROWSE_ROW_HEADER_MIN: Float32 = 28.0
private let BROWSE_ROW_GAP: Float32 = 10.0
private let BROWSE_ROW_H_EST: Float32 = BROWSE_ROW_HEADER_MIN + BROWSE_ROW_GAP + BROWSE_STRIP_H

// 搜索/过滤模式自适应网格（原型 #home-grid：列数 = clamp(floor(宽/196), 3, 10)）
private let GRID_PADDING: Float32 = 20.0
private let GRID_SPACING: Float32 = 16.0

// 书库主页（原型 home-detail-redesign.html「首页」视图）：左 224vp 侧栏（浏览过滤互斥 +
// 分类计数 + 设置）｜右边线｜主区（顶部工具条 + 双模式内容：浏览=横排行，搜索/过滤=密网格+分页）。
// 卡片/行组件在 widgets.cj（archiveCard/tankCard/cardRow/sectionHeader）。
public func libraryView(model: AppModel): Unit {
    // 公共智能筛选进场加载一次（与 Web AppSidebarNav 一致）。
    let smartLoaded = rememberState<Bool>("lib.smartfilters.loaded", {=> false})
    if (!smartLoaded.value) {
        smartLoaded.value = true
        model.loadPublicSmartFilters()
    }
    // 批量操作相关弹窗状态：删除二次确认（confirmModal 同款）、加入合集对话框；
    // arcids 在打开对话框那一刻快照（选择可能在对话框存续期间继续变化）。
    let deleteOpen = rememberState<Bool>("lib.batchDeleteOpen", {=> false})
    let batchForm = rememberBatchEditForm("lib")
    let addTankOpen = rememberState<Bool>("lib.addTankOpen", {=> false})
    let addTankArcids = rememberState<ArrayList<String>>("lib.addTankArcids", {=> ArrayList<String>()})
    // 根 HStack 默认 8vp 间距会在侧栏/边线/内容区之间留出死区，必须清零。
    HStack {
        sidebar(model)
        Divider(axis: Axis.Vertical)
        // SizeProbe 包住整个内容区：搜索网格（自适应列数）与工具条（窄宽适配）都读它。
        // Flexible 包裹：SizeProbe 透传 ZStack 的 isFlexible=false，若不包 Flexible，
        // 根 HStack 会按 measure 宽度（被 available 卡住=窗口宽）给它分配，导致内容区
        // 叠上侧栏宽度、工具条右缘超出窗口（刷新钮被推出可视区）。Flexible 让它按
        // 「窗口 - 侧栏 - Divider」的剩余宽度分配。
        Flexible {
            SizeProbe(width: model.contentWidth) {
                ZStack {
                    VStack {
                        toolbar(model)
                        // 工具条下不画分割线：原型 .home-tools 无底边线，主区唯一的横向分界是顶栏底线。
                        if (model.showsCategoryRows()) {
                            browseContent(model)
                        } else {
                            searchContent(model)
                        }
                    }
                    // 多选批量栏（第二波，frontend HomeBatchActionBar）：选择模式且有选中时
                    // 悬浮底部居中胶囊；Spacer 列把它压到内容区底边并留出 14vp 间距。
                    if (model.selectionMode.value && model.selectedCount() > 0) {
                        VStack {
                            Spacer()
                            batchActionBar(
                                model,
                                {
                                    =>
                                        // 合集条目不可加入合集：只快照档案列。
                                        let (arcids, _) = splitSelection(model)
                                        addTankArcids.value = arcids
                                        addTankOpen.value = true
                                },
                                {=> deleteOpen.value = true},
                                {
                                    =>
                                        let (arcids, tankIds) = splitSelection(model)
                                        openBatchEditForm(model, batchForm, arcids, tankIds)
                                }
                            )
                        }.fillWidth().padding(0.vp, 0.vp, 0.vp, 14.vp)
                    }
                }.alignment(Alignment.TopLeading)
            }
        }
    }.spacing(0.0)
    // 批量删除二次确认（Modal 不占布局，挂根级即可）。
    confirmModal(
        model,
        deleteOpen,
        model.t("library.deleteTitle"),
        model.t("library.deleteDetail"),
        model.t("library.delete"),
        {
            =>
                let (arcids, tankIds) = splitSelection(model)
                model.batchDelete(arcids, tankIds)
        }
    )
    addToTankDialog(model, addTankOpen, addTankArcids)
    batchEditDialog(model, batchForm, "lib")
    advancedFilterDialog(model)
}

// ---- 左侧栏（原型 #home-side：224vp，无自带底色、与主区同为窗口 BG，仅右边线分隔）----
// 品牌块与「设置」项已上移顶栏（#topbar 的品牌区与 ⚙ 钮），侧栏只留浏览/分类两组。

private func sidebar(model: AppModel): Unit {
    let bg = if (model.isLight()) {
        LANLU_L_BG
    } else {
        LANLU_BG
    } // EF F1 F5
    VStack {
        // 「浏览」分组：互斥单选，点击即生效。
        // 计数只展示有真实数据源的项：后端对「全部/仅收藏/仅未读/仅无标签」均无独立
        // 计数接口（recordsTotal 是当前查询结果总数，不是档案库总量，语义不符），
        // 按「不留假数据」原则四项都不带计数；分类计数来自 CategoryItem.archiveCount。
        VStack {
            navGroupHeader(model.t("library.browse"))
            NavItem(model.t("library.all"), active: allFilterInactive(model), testId: "library.nav.all") {
                => model.selectBrowseFilter(0)
            }
            NavItem(model.t("library.favorites"), active: model.favOnly.value, testId: "library.nav.favorites") {
                => model.selectBrowseFilter(1)
            }
            NavItem(model.t("library.unread"), active: model.newOnly.value, testId: "library.nav.unread") {
                => model.selectBrowseFilter(2)
            }
            NavItem(model.t("library.untagged"), active: model.untaggedOnly.value, testId: "library.nav.untagged") {
                => model.selectBrowseFilter(3)
            }
        }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(10.vp, 8.vp)
        // 公共智能筛选（Web 首页侧栏）：启用项按服务端排序展示，点击应用全部筛选条件。
        if (model.publicSmartFilters.value.size > 0) {
            VStack {
                navGroupHeader(model.t("settings.smartCategories"))
                VStack {
                    ForEach(model.publicSmartFilters.value, key: {f: SmartFilterItem => "${f.id}"}) {
                        f => NavItem(smartFilterName(model, f), testId: "library.nav.smart.${f.id}") {
                            => model.applySmartFilter(f)
                        }
                    }
                }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(10.vp, 8.vp)
        }
        // 「分类」分组：占满侧栏剩余高度，列表内部滚动；计数来自 CategoryItem.archiveCount。
        // 组间不画分割线：原型侧栏只靠 .side-sec 小标题分组，无分隔线。
        VStack {
            navGroupHeader(model.t("library.categories"))
            ScrollView(key: "sidebar-categories") {
                VStack {
                    ForEachIndexed(model.categories.value) {
                        i, c => NavItem(c.name, active: model.categoryIndex.value == i + 1, count: "${c.archiveCount}",
                            testId: "library.nav.category.${i}") {
                            => model.selectCategory(i + 1)
                        }
                    }
                    if (model.categories.value.size == 0) {
                        Label(model.t("library.noCategories")).fontSize(12.fp).muted().padding(12.vp, 0.vp)
                    }
                }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
            }
        }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).padding(10.vp, 8.vp)
    // 固定 224vp 宽且不参与主轴弹性分配（hug 是 VStack 专有链式，须在通用修饰器之前）
    }.hug().width(224.vp).background(bg)
}

private func navGroupHeader(text: String): Unit {
    Label(text).fontSize(11.fp).muted().padding(12.vp, 0.vp)
}

private func smartFilterName(model: AppModel, f: SmartFilterItem): String {
    let lang = model.language.value
    if (lang != "zh" && f.enName.size > 0) {
        f.enName
    } else if (f.name.size > 0) {
        f.name
    } else {
        "智能筛选"
    }
}

// 「全部档案」的激活态：无任何侧栏过滤且未选分类（搜索词不影响导航激活态）。
private func allFilterInactive(model: AppModel): Bool {
    !model.favOnly.value && !model.newOnly.value && !model.untaggedOnly.value && model.dateFrom.value.size == 0 &&
        model.dateTo.value.size == 0 && model.categoryIndex.value == 0
}

// ---- 工具条（原型 .home-tools：排序/方向/合集聚合下拉 + 右侧计数 + 纯图标刷新钮）----
// 搜索框已上移顶栏（#topbar .search-shell）；工具条内按钮类元素一律无边框 icon-btn 风格。

private func homeViewLabels(_model: AppModel): Array<String> {
    ["分类行", "瀑布流", "列表", "推文", "频道"]
}

private func homeViewModeIndex(mode: String): Int64 {
    match (mode) {
        case "masonry" => 1
        case "list" => 2
        case "tweet" => 3
        case "channel" => 4
        case _ => 0
    }
}

private func homeViewModeFromIndex(i: Int64): String {
    match (i) {
        case 1 => "masonry"
        case 2 => "list"
        case 3 => "tweet"
        case 4 => "channel"
        case _ => "category-rows"
    }
}

private func toolbar(model: AppModel): Unit {
    // 窄宽适配（<1100vp，含 960 最小窗宽）：结果计数让位给下拉组（计数是纯信息，
    // 挤压到不可用的是交互控件）；首帧宽度未知按宽屏起画。
    let narrow = model.contentWidth.value > 0.0 && model.contentWidth.value < 1100.0
    HStack {
        // 排序/方向变更即时生效：project 绑定的 set 里写回索引并收束查询；
        // 选中未变（重复点同一项）时不发请求。下拉限宽（默认 190 太占工具条），
        // 标签最长 4 字（更新时间）在 150/110vp 下完整可见。
        Dropdown(
            sortLabels(model),
            model.sortIndex.project(
                get: {v => v},
                set: {
                    _, v =>
                        if (model.sortIndex.value != v) {
                            model.sortIndex.value = v
                            model.applyFilters()
                        }
                        return v
                }
            )
        ).width(150.vp).testId("library.sort")
        Dropdown(
            orderLabels(model),
            model.orderIndex.project(
                get: {v => v},
                set: {
                    _, v =>
                        if (model.orderIndex.value != v) {
                            model.orderIndex.value = v
                            model.applyFilters()
                        }
                        return v
                }
            )
        ).width(110.vp).testId("library.order")
        // 合集聚合开关：接入查询（groupby_tanks）；变更即按新规格重取（见 model）。
        Dropdown(
            tankGroupLabels(model),
            model.tankGroupIndex.project(
                get: {v => v},
                set: {
                    _, v =>
                        if (model.tankGroupIndex.value != v) {
                            model.tankGroupIndex.value = v
                            model.applyTankGroupChange()
                        }
                        return v
                }
            )
        ).width(140.vp).testId("library.tankGroup")
        // 首页视图模式（对齐 Web HomeViewMenu）：切换后持久化到设置，作用于搜索/筛选结果。
        Dropdown(
            homeViewLabels(model),
            model.homeViewMode.project(
                get: {m => homeViewModeIndex(m)},
                set: {
                    _, v =>
                        let m = homeViewModeFromIndex(v)
                        model.setHomeViewMode(m)
                        return m
                }
            )
        ).width(130.vp).testId("library.viewMode")
        Spacer()
        // 原型 .result-cnt：右对齐 muted 12fp；浏览模式无查询总数，只在搜索/过滤模式展示。
        if (!model.showsCategoryRows() && !narrow) {
            Label(model.t("library.count", params: [("count", "${model.recordsTotal.value}")])).fontSize(12.fp).muted()
        }
        // 多选入口对齐 frontend：无显式开关，由卡片 hover 浮层的勾选按钮进入
        // （CardHoverActions → model.enterSelection），退出由批量栏承担。
        // 原型 .home-tools 的 ⟳：纯图标无边框钮。
        GhostIconButton(GhostGlyph.Named(IconName.Refresh), "toolbar:refresh", label: model.t("library.reload"),
            testId: "library.refresh") {
            => model.refreshLibrary()
        }
    }.spacing(10.vp).hug().padding(16.vp, 10.vp)
}

// ---- 浏览模式（横排行：继续阅读 / 随机推荐 / 新到档案 / 分类行）----

private func browseContent(model: AppModel): Unit {
    // 加载完成且无内容的行直接隐藏（空分类不制造噪音）：与原 VStack 内 if 同一条件，
    // 提前到构建前过滤，LazyColumn 的行下标才与可见行一一对应。
    let rows = ArrayList<BrowseRow>()
    for (row in model.browseRows.value) {
        if (row.loading || row.failed || row.items.size > 0) {
            rows.add(row)
        }
    }
    // 行高实测值（见 RowHeightProbe）；估值起画，一帧内收敛。
    let rowH = rememberState<Float32>("lib.browseRowH", {=> BROWSE_ROW_H_EST})
    // 纵向虚拟化：LazyColumn 只物化可见行 ±2 overscan（原 ScrollView+VStack 全量构建/
    // measure/draw，900vp 视口仅容 ~3 行）。行 key 保持身份；行内容 browseRowSection
    // 原样复用；行间 28vp、四边 20vp 同原值。ZStack 只为叠放行高探针（零尺寸不可见），
    // Flexible 维持与原 ScrollView 相同的剩余高度分配。
    Flexible {
        ZStack {
            RowHeightProbe(rowH)
            LazyColumn(rows.size, rowH.value, spacing: 28.0, key: {i => rows[i].key}, id: "browse-rows") {
                i => browseRowSection(model, rows[i])
            }.padding(20.vp)
        }
    }
}

// 行高探针（浏览页纵向虚拟化配套）：LazyColumn 需要定高行，而行头高 = max(28, 行文本高
// +6) 取决于运行期字体与 fontScale（Label.measure 单行公式，行高与文本内容无关），构建期
// 拿不到 UiContext 无法计算。探针在 measure 时按同一公式实测并写回 State（setIfChanged
// 变化才写，与 SizeProbe 同一收敛机制）；零尺寸、不绘制、不消费事件，叠在 ZStack 底层，
// 对布局与交互无影响。
private class RowHeightProbe <: Widget {
    private let target: State<Float32>

    public init(target: State<Float32>) {
        this.target = target
        emit(this)
    }

    public func measure(ctx: UiContext, _: Size): Size {
        // 复刻 sectionHeader 标题 Label（16fp 单行、非 tight）的测高公式；行头内 trailing
        // 的 12fp 文本与 ≤13vp 图标均不超过该高度（textHeight 随字号单调不减）。
        let ps = max(1.0, 16.0 * ctx.fontScale)
        let headerH = max(BROWSE_ROW_HEADER_MIN, ctx.renderer.textHeight(pointSize: ps) + 6.0)
        let _ = target.setIfChanged(headerH + BROWSE_ROW_GAP + BROWSE_STRIP_H)
        Size(0.0, 0.0)
    }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, _: UiEvent): Bool {
        false
    }
}

private func browseRowSection(model: AppModel, row: BrowseRow): Unit {
    VStack {
        sectionHeader(row.title) {=> rowTrailing(model, row)}
        if (row.loading) {
            rowStripPlaceholder(model.t("library.loading"))
        } else if (row.failed) {
            ClickArea(onClick: {=> model.retryRow(row.key)}, label: model.t("library.loadFailed"),
                testId: "library.row.retry.${row.key}") {
                rowStripPlaceholder(model.t("library.loadFailed"))
            }
        } else {
            // 横滚位置外置到 model：行滚出视口被 LazyColumn 卸载后局部状态清除，
            // 外置 State 保证回滚时横向位置不丢（与虚拟化前行常驻行为一致）。
            cardRow(model, row.key, row.items, BROWSE_COVER_W, BROWSE_STRIP_H,
                scroll: Some(model.browseRowScroll(row.key)))
        }
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
}

// 行头右侧操作：随机行「换一批」；继续阅读/分类行「查看更多」。
private func rowTrailing(model: AppModel, row: BrowseRow): Unit {
    if (row.key == "random") {
        reshuffleLink(model, "library.row.reshuffle.${row.key}") {=> model.refreshRandomRow()}
    } else if (row.key == "resume") {
        moreLink(model, model.t("library.more"), "library.row.more.${row.key}") {=> model.viewAllRow(row.key)}
    } else {
        moreLink(model, model.t("library.more"), "library.row.more.${row.key}") {=> model.openCategory(row.catid)}
    }
}

// 「换一批」：无边框 icon+文字链接（原型 .row-head .more：muted 12fp，hover accent；
// 与「查看更多」同为行头轻量操作，不用带边框的 IconButton）。
private func reshuffleLink(model: AppModel, testId: String, onClick: () -> Unit): Unit {
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    ClickArea(onClick: onClick, label: model.t("library.reshuffle"), testId: testId) {
        HStack {
            Icon(IconName.Refresh, size: 13.vp, color: muted)
            Label(model.t("library.reshuffle")).fontSize(12.fp).foregroundColor(muted)
        }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Center)
    }
}

private func moreLink(model: AppModel, text: String, testId: String, onClick: () -> Unit): Unit {
    // 原型 .row-head .more：常态 muted、hover 才 accent（构建期无 hover 上下文，取常态色）。
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    ClickArea(onClick: onClick, label: text, testId: testId) {
        HStack {
            Label(text).fontSize(12.fp).foregroundColor(muted)
            Icon(IconName.ChevronRight, size: 12.vp, color: muted)
        }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Center)
    }
}

private func rowStripPlaceholder(text: String): Unit {
    // fillWidth 撑满整行宽：行容器 hug 时其宽度取最宽子项（行头），不设 fillWidth
    // 占位条会被收束到行头宽度而左漂；文案在整行宽、284vp 高条内居中。
    VStack {
        Label(text).fontSize(12.fp).muted()
    }
        .mainAxisAlignment(MainAxisAlignment.Center)
        .crossAxisAlignment(CrossAxisAlignment.Center)
        .fillWidth()
        .height(BROWSE_STRIP_H)
}

// ---- 搜索/过滤模式 ----

private func searchContent(model: AppModel): Unit {
    // SizeProbe 已上移到根布局包住整个内容区（工具条也要读宽度），这里直接用。
    VStack {
        if (model.loading.value && model.items.value.size == 0) {
            loadingState(model)
        } else if (model.items.value.size == 0) {
            emptyState(model)
        } else {
            match (model.homeViewMode.value) {
                case "list" => searchList(model)
                case "tweet" => searchTweet(model)
                case "channel" => searchChannel(model)
                case _ => searchGrid(model)
            }
        }
        // 分页条上不画分割线（原型 .pager 无顶边线）。
        pager(model)
    }
}

// ---- 首页视图模式（对齐 Web HomeMediaList / HomeMediaTweet / HomeMediaChannel）----
// 三种结果列表共享：档案/合集分派、封面图三态、点击进详情/合集（选择模式下切换选中）。

private func altItemId(item: SearchItem): String {
    if (item.itemType == "tankoubon") {
        item.tankoubonId
    } else {
        item.arcid
    }
}

private func altItemTestId(item: SearchItem): String {
    if (item.itemType == "tankoubon") {
        "library.tank.${item.tankoubonId}"
    } else {
        "library.card.${item.arcid}"
    }
}

private func altItemTitle(item: SearchItem): String {
    if (item.title.size > 0) {
        item.title
    } else {
        "未命名"
    }
}

private func altItemMeta(item: SearchItem): String {
    let pct = if (item.pagecount > 0 && item.progress > 0) {
        min(100, item.progress * 100 / item.pagecount)
    } else {
        0
    }
    if (item.itemType == "tankoubon") {
        "${item.archiveCount} 个档案 · ${pct}%"
    } else if (pct > 0) {
        "${item.pagecount} 页 · 已读 ${pct}%"
    } else {
        "${item.pagecount} 页"
    }
}

private func altItemAuthor(item: SearchItem): String {
    for (raw in item.tagsCsv.split(",")) {
        let tag = raw.trimAscii()
        let lower = tag.toAsciiLower()
        if (lower.startsWith("artist:")) {
            let name = tag[7..tag.size].trimAscii()
            if (name.size > 0) {
                return name
            }
        }
    }
    "未知作者"
}

private func altItemTags(item: SearchItem): String {
    let out = ArrayList<String>()
    for (raw in item.tagsCsv.split(",")) {
        let tag = raw.trimAscii()
        if (tag.size == 0 || tag.toAsciiLower().startsWith("source:")) {
            continue
        }
        let shown = match (tag.indexOf(":")) {
            case Some(i) => tag[(i + 1)..tag.size].trimAscii()
            case None => tag
        }
        if (shown.size > 0) {
            out.add("#${shown}")
            if (out.size >= 8) {
                break
            }
        }
    }
    String.join(out.toArray(), delimiter: " ")
}

private func altItemClick(model: AppModel, item: SearchItem): Unit {
    let id = altItemId(item)
    if (model.selectionMode.value) {
        model.toggleSelected(id)
    } else if (item.itemType == "tankoubon") {
        model.openTank(item.tankoubonId)
    } else {
        model.openDetail(item.arcid)
    }
}

private func altItemCover(model: AppModel, item: SearchItem, w: Float32, h: Float32): Unit {
    if (item.coverAssetId > 0) {
        remoteImage(model, "asset:${item.coverAssetId}", "/api/assets/${item.coverAssetId}", Length(w, LengthUnit.Vp),
            Length(h, LengthUnit.Vp), radius: 8.0)
    } else if (item.coverUrl.trimAscii().size > 0) {
        let url = item.coverUrl.trimAscii()
        remoteImage(model, model.remoteImageKey(url), url, Length(w, LengthUnit.Vp), Length(h, LengthUnit.Vp),
            radius: 8.0)
    } else {
        let field = if (model.isLight()) {
            LANLU_L_FIELD
        } else {
            LANLU_FIELD
        }
        VStack {
            Label("无封面").fontSize(11.fp).muted()
        }
            .mainAxisAlignment(MainAxisAlignment.Center)
            .crossAxisAlignment(CrossAxisAlignment.Center)
            .width(Length(w, LengthUnit.Vp))
            .height(Length(h, LengthUnit.Vp))
            .background(field, 8.vp)
    }
}

private func altCardBg(model: AppModel): Color {
    if (model.isLight()) {
        LANLU_L_PANEL
    } else {
        LANLU_PANEL
    }
}

private func altItemActions(model: AppModel, item: SearchItem): Unit {
    let fav = if (item.itemType == "tankoubon") {
        {=> model.toggleTankFavoriteOnCard(item.tankoubonId)}
    } else {
        {=> model.toggleFavoriteOnCard(item.arcid)}
    }
    Button(model.t("common.select"), {=> model.enterSelection(altItemId(item))})
        .style(ghostStyleOf(model))
        .testId("library.alt.select.${altItemId(item)}")
    Button(if (item.isfavorite) {
        model.t("detail.unfavorite")
    } else {
        model.t("detail.favorite")
    }, fav).style(ghostStyleOf(model)).testId("library.alt.favorite.${altItemId(item)}")
}

private func searchList(model: AppModel): Unit {
    let items = model.items.value
    Flexible {
        LazyColumn(items.size, 124.0, spacing: 12.0, key: {i => searchItemKey(items[i])}, id: "search-list") {
            i =>
                let item = items[i]
                ContextMenu(items: itemContextMenuItems(model, item), key: "alt:list:${searchItemKey(item)}") {
                    HStack {
                    Flexible {
                        ClickArea(onClick: {=> altItemClick(model, item)}, label: altItemTitle(item),
                            testId: altItemTestId(item)) {
                        HStack {
                            altItemCover(model, item, 66.0, 88.0)
                            VStack {
                                Label(altItemTitle(item)).fontSize(14.fp).maxLines(1)
                                Label(altItemMeta(item)).fontSize(11.fp).muted()
                                if (item.description.size > 0) {
                                    Label(item.description).fontSize(12.fp).muted().maxLines(2).tight()
                                }
                                let tags = altItemTags(item)
                                if (tags.size > 0) {
                                    Label(tags).fontSize(10.fp).muted().maxLines(1)
                                }
                            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
                        }
                    }
                    VStack {
                        altItemActions(model, item)
                    }.spacing(6.vp).hug()
                    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
                        .padding(12.vp)
                        .background(altCardBg(model), 12.vp)
                }
        }.padding(20.vp)
    }
}

private func searchTweet(model: AppModel): Unit {
    let items = model.items.value
    Flexible {
        LazyColumn(items.size, 156.0, spacing: 12.0, key: {i => searchItemKey(items[i])}, id: "search-tweet") {
            i =>
                let item = items[i]
                let author = altItemAuthor(item)
                let initial = firstChar(author)
                let accent = if (model.isLight()) {
                    LANLU_L_ACCENT
                } else {
                    LANLU_ACCENT
                }
                ContextMenu(items: itemContextMenuItems(model, item), key: "alt:tweet:${searchItemKey(item)}") {
                    HStack {
                    VStack {
                        Label(initial).fontSize(15.fp).foregroundColor(Color.rgb(255, 255, 255))
                    }
                        .mainAxisAlignment(MainAxisAlignment.Center)
                        .crossAxisAlignment(CrossAxisAlignment.Center)
                        .flexible(false)
                        .width(36.vp)
                        .height(36.vp)
                        .background(accent, 18.vp)
                    Flexible {
                        ClickArea(onClick: {=> altItemClick(model, item)}, label: altItemTitle(item),
                            testId: altItemTestId(item)) {
                        HStack {
                            VStack {
                                HStack {
                                    Label(author).fontSize(13.fp)
                                    Label("· @${author}").fontSize(11.fp).muted()
                                }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                                Label(altItemTitle(item)).fontSize(14.fp).maxLines(1)
                                if (item.description.size > 0) {
                                    Label(item.description).fontSize(12.fp).muted().maxLines(2).tight()
                                }
                                let tags = altItemTags(item)
                                if (tags.size > 0) {
                                    Label(tags).fontSize(11.fp).muted().maxLines(1)
                                }
                            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                            altItemCover(model, item, 84.0, 112.0)
                        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        }
                    }
                    VStack {
                        altItemActions(model, item)
                    }.spacing(6.vp).hug()
                    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        .padding(12.vp)
                        .background(altCardBg(model), 12.vp)
                }
        }.padding(20.vp)
    }
}

private func searchChannel(model: AppModel): Unit {
    let items = model.items.value
    Flexible {
        LazyColumn(items.size, 148.0, spacing: 12.0, key: {i => searchItemKey(items[i])}, id: "search-channel") {
            i =>
                let item = items[i]
                let author = altItemAuthor(item)
                ContextMenu(items: itemContextMenuItems(model, item), key: "alt:channel:${searchItemKey(item)}") {
                    HStack {
                    Flexible {
                        ClickArea(onClick: {=> altItemClick(model, item)}, label: altItemTitle(item),
                            testId: altItemTestId(item)) {
                        HStack {
                            altItemCover(model, item, 220.0, 124.0)
                            VStack {
                                Label(author).fontSize(12.fp).muted()
                                Label(altItemTitle(item)).fontSize(16.fp).maxLines(2).tight()
                                if (item.description.size > 0) {
                                    Label(item.description).fontSize(12.fp).muted().maxLines(2).tight()
                                }
                                let tags = altItemTags(item)
                                if (tags.size > 0) {
                                    Label(tags).fontSize(11.fp).muted().maxLines(1)
                                }
                                Label(altItemMeta(item)).fontSize(11.fp).muted()
                            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                        }.spacing(14.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        }
                    }
                    VStack {
                        altItemActions(model, item)
                    }.spacing(6.vp).hug()
                    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        .padding(12.vp)
                        .background(altCardBg(model), 12.vp)
                }
        }.padding(20.vp)
    }
}

private func searchGrid(model: AppModel): Unit {
    let w = model.contentWidth.value
    let cols = gridColumns(w)
    let cellW = gridCellWidth(w, cols)
    let coverH = cellW * 4.0 / 3.0
    // 行高 = 封面 + 标题/meta 文本区；LazyGrid 行高固定，按测得宽度逐帧现算。
    // (count, itemAt) 形式直接读 model 的 ArrayList，不为网格每帧 toArray 全量拷贝（评审 #29）。
    let items = model.items.value
    LazyGrid(items.size, cols, coverH + CARD_TEXT_H, spacing: GRID_SPACING, columnSpacing: GRID_SPACING,
        id: "search-grid", itemAt: {i => (i, items[i])}) {
        pair =>
            let (index, item) = pair
            searchItemCard(model, item, cellW, index: index)
    // Float32 走 padding 的 vp 重载（.vp 后缀仅 Int64/Float64 有）。
    }.padding(GRID_PADDING)
}

// 列数 = clamp(floor(宽/196), 3, 10)；宽未知（首帧 State 初值 0）按 5 列保守起画，
// SizeProbe 一帧内写入真实宽度后收敛。
private func gridColumns(w: Float32): Int64 {
    if (w <= 0.0) {
        return 5
    }
    var n = Int64(w / 196.0)
    if (n < 3) {
        n = 3
    }
    if (n > 10) {
        n = 10
    }
    n
}

// 卡片宽随列数：内容宽减去两侧 padding 与列间距后均分。
private func gridCellWidth(w: Float32, cols: Int64): Float32 {
    if (w <= 0.0) {
        return BROWSE_COVER_W
    }
    (w - 2.0 * GRID_PADDING - Float32(cols - 1) * GRID_SPACING) / Float32(cols)
}

// 加载态：在内容区居中放大留白呈现。
private func loadingState(model: AppModel): Unit {
    VStack {
        Label(model.t("library.loadingTitle")).fontSize(16.fp)
        Label(model.t("library.loadingDetail")).fontSize(12.fp).muted()
    }.spacing(10.vp).mainAxisAlignment(MainAxisAlignment.Center).crossAxisAlignment(CrossAxisAlignment.Center)
}

// 空态：居中 muted 图标 + 引导文案 + 主色重试按钮。
private func emptyState(model: AppModel): Unit {
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    VStack {
        Icon(IconName.OpenFolder, size: 40.vp, color: muted)
        Label(model.t("library.empty")).fontSize(16.fp)
        Label(model.t("library.emptyDetail")).fontSize(12.fp).muted()
        IconButton(IconName.Refresh, label: Some(model.t("library.reload")), role: ButtonRole.Primary) {
            => model.submitSearch(1)
        }.testId("library.empty.reload")
    }.spacing(12.vp).mainAxisAlignment(MainAxisAlignment.Center).crossAxisAlignment(CrossAxisAlignment.Center)
}

// ---- 分页条（沿用现语义：chevron + muted 页码，边界页禁用）----

private func pager(model: AppModel): Unit {
    HStack {
        IconButton(IconName.ChevronLeft, label: Some(model.t("library.previous")), style: Some(ghostStyleOf(model))) {
            => if (model.currentPage.value > 1) {
                model.submitSearch(model.currentPage.value - 1)
            }
        }.enabled(model.currentPage.value > 1).testId("library.prev")
        Label(model.t("library.page", params: [("current", "${model.currentPage.value}"), ("total", "${model.maxPage()}")]))
            .fontSize(12.fp)
            .muted()
        IconButton(IconName.ChevronRight, label: Some(model.t("library.next")), style: Some(ghostStyleOf(model))) {
            => if (model.currentPage.value < model.maxPage()) {
                model.submitSearch(model.currentPage.value + 1)
            }
        }.enabled(model.currentPage.value < model.maxPage()).testId("library.next")
    }.spacing(12.vp).mainAxisAlignment(MainAxisAlignment.Center).hug().padding(10.vp)
}
