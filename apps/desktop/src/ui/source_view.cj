package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.{CategoryItem, SourceFilter, SourceFilterOption, SourceItem}
import std.collection.ArrayList

// 在线源页面（对齐 Web /source）：插件选择 + 搜索 + 动态过滤条 + 卡片网格 + 分页，
// 多选批量添加到分类，以及单项「添加到分类」弹窗。卡片封面直接走远程 URL（无鉴权客户端下载）。
private let SOURCE_GRID_PADDING: Float32 = 20.0
private let SOURCE_GRID_SPACING: Float32 = 16.0
private let SOURCE_CARD_TEXT_H: Float32 = 96.0

public func sourceView(model: AppModel): Unit {
    let loadedOnce = rememberState<Bool>("source.page.loadedOnce", {=> false})
    if (!loadedOnce.value) {
        loadedOnce.value = true
        model.ensureSourcePageLoaded()
    }
    // 弹窗打开期间若分类异步到达且只有一个分类，自动预选（对齐 Web CategoryPickerDialog）。
    if (model.sourceDialogOpen.value && model.sourceDialogCategoryId.value == 0 &&
        model.categories.value.size == 1) {
        model.sourceDialogCategoryId.value = model.categories.value[0].id
    }
    ZStack {
        HStack {
            Flexible {
                SizeProbe(width: model.contentWidth) {
                    VStack {
                        sourceToolbar(model)
                        if (model.sourceFilters.value.size > 0) {
                            sourceFiltersBar(model)
                        }
                        sourceContent(model)
                        sourcePager(model)
                    }
                }
            }
        }.spacing(0.0)
        if (model.sourceSelectionMode.value) {
            VStack {
                Spacer()
                sourceBatchBar(model)
            }.fillWidth().padding(0.vp, 0.vp, 0.vp, 14.vp)
        }
    }.alignment(Alignment.TopLeading).flex()
    sourceAddDialog(model)
}

// ---- 工具条：插件下拉 + 搜索 + 刷新 + 多选入口 ----

private func sourceToolbar(model: AppModel): Unit {
    HStack {
        if (model.sourcePlugins.value.size > 0) {
            let labels = ArrayList<String>()
            for (p in model.sourcePlugins.value) {
                labels.add(if (p.name.trimAscii().size > 0) {
                    p.name
                } else {
                    p.namespace
                })
            }
            Dropdown(
                labels.toArray(),
                model.sourcePluginIndex.project(
                    get: {v => v},
                    set: {
                        _, v =>
                            if (v != model.sourcePluginIndex.value) {
                                model.sourceSelectPlugin(v)
                            }
                            return v
                    }
                ),
                key: "source:plugin"
            ).width(190.vp).testId("source.plugin")
        } else {
            Label(model.t("source.noPlugins")).fontSize(12.fp).muted()
        }
        ZStack {
            TextField(model.sourceSearchText, key: "source:search", label: Some(model.t("source.searchPlaceholder")),
                onSubmit: {=> model.sourceSubmitSearch()}).testId("source.search")
            if (model.sourceSearchText.value.size == 0) {
                Label(model.t("source.searchPlaceholder")).fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
            }
        }.alignment(Alignment.TopLeading).width(240.vp)
        Button(model.t("source.search"), {=> model.sourceSubmitSearch()}).style(ghostStyleOf(model)).testId(
            "source.search.submit")
        GhostIconButton(GhostGlyph.Named(IconName.Refresh), "source:refresh", label: model.t("source.refresh"),
            testId: "source.refresh") {
            => model.sourceRefresh()
        }
        Spacer()
        if (model.sourceSelectionMode.value) {
            Button(model.t("source.cancelSelect"), {=> model.sourceExitSelection()}).style(ghostStyleOf(model)).testId(
                "source.select.cancel")
        } else {
            Button(model.t("source.select"), {=> model.sourceEnterSelection()}).style(ghostStyleOf(model)).testId(
                "source.select.enter")
        }
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().padding(16.vp, 10.vp)
}

// ---- 动态过滤条 ----

private func sourceFilterChip(model: AppModel, text: String, active: Bool, testId: String, onClick: () -> Unit): Unit {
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
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    ClickArea(onClick: onClick, label: text, testId: testId) {
        Label(text).fontSize(11.5.fp).foregroundColor(if (active) {
            accent
        } else {
            muted
        }).padding(8.vp, 5.vp).background(if (active) {
            accentSoft
        } else {
            field
        }, 7.vp)
    }
}

private func sourceFilterValue(model: AppModel, key: String): String {
    match (model.sourceFilterValues.value.get(key)) {
        case Some(v) => v
        case None => ""
    }
}

private func sourceMultiContains(csv: String, value: String): Bool {
    for (part in csv.split(",")) {
        if (part.trimAscii() == value) {
            return true
        }
    }
    false
}

private func sourceRangePart(raw: String, index: Int64): String {
    let parts = raw.split(",")
    if (index < parts.size) {
        parts[index].trimAscii()
    } else {
        ""
    }
}

private func sourceFiltersBar(model: AppModel): Unit {
    VStack {
        ForEachIndexed(model.sourceFilters.value) {
            i, f => sourceFilterRow(model, f)
        }
        if (model.sourceFilterValues.value.size > 0) {
            HStack {
                sourceFilterChip(model, model.t("source.clearFilters"), false, "source.filters.clear", {
                    => model.clearSourceFilters()
                })
            }.hug()
        }
    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(16.vp, 0.vp, 16.vp, 8.vp)
}

private func sourceFilterRow(model: AppModel, f: SourceFilter): Unit {
    VStack {
        Label(f.label).fontSize(11.fp).muted()
        match (f.filterType) {
            case "toggle" => sourceToggleFilterRow(model, f)
            case "text" => sourceTextFilterRow(model, f)
            case "range" => sourceRangeFilterRow(model, f)
            case "multi-select" => sourceOptionFilterRow(model, f, true)
            case _ => sourceOptionFilterRow(model, f, false)
        }
    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
}

private func sourceToggleFilterRow(model: AppModel, f: SourceFilter): Unit {
    let current = sourceFilterValue(model, f.key)
    sourceFilterChip(model, f.label, current == "1", "source.filter.${f.key}.toggle", {
        => model.toggleSourceFlagFilter(f.key)
    })
}

// select 型过滤的「不筛选」标签对齐 Web getDefaultFilterLabel：优先 value="" 选项标签，
// 其次过滤名，再退到首个选项标签，全缺省时用「全部」。
private func sourceSelectAllLabel(model: AppModel, f: SourceFilter): String {
    for (opt in f.options) {
        if (opt.value.size == 0 && opt.label.trimAscii().size > 0) {
            return opt.label
        }
    }
    if (f.label.trimAscii().size > 0) {
        return f.label
    }
    if (f.options.size > 0 && f.options[0].label.trimAscii().size > 0) {
        return f.options[0].label
    }
    model.t("source.filterAll")
}

private func sourceOptionFilterRow(model: AppModel, f: SourceFilter, multi: Bool): Unit {
    let current = sourceFilterValue(model, f.key)
    let selectMode = f.filterType == "select"
    let allLabel = if (selectMode) {
        sourceSelectAllLabel(model, f)
    } else {
        model.t("source.filterAll")
    }
    FlowRow {
        if (!multi) {
            sourceFilterChip(model, allLabel, current.size == 0, "source.filter.${f.key}.all", {
                => model.setSourceFilterValue(f.key, "")
            })
        }
        for (i in 0..f.options.size) {
            let opt = f.options[i]
            // select 的空值选项由上面的「不筛选」chip 承担（对齐 Web SourceSelectFilter）。
            if (multi || !selectMode || opt.value.size > 0) {
                let active = if (multi) {
                    sourceMultiContains(current, opt.value)
                } else {
                    current == opt.value
                }
                sourceFilterChip(model, opt.label, active, "source.filter.${f.key}.${opt.value}", {
                    =>
                        if (multi) {
                            model.toggleSourceMultiFilter(f.key, opt.value)
                        } else {
                            model.setSourceFilterValue(f.key, if (current == opt.value) {
                                ""
                            } else {
                                opt.value
                            })
                        }
                })
            }
        }
    }.spacing(6.vp)
}

private func sourceTextFilterRow(model: AppModel, f: SourceFilter): Unit {
    let current = sourceFilterValue(model, f.key)
    let text = rememberState<String>("source.filter.text.${model.selectedSourcePlugin()}.${f.key}.${current}",
        {=> current})
    HStack {
        TextField(text, key: "source.filter.text.${f.key}", label: Some(f.label),
            onSubmit: {=> model.setSourceFilterValue(f.key, text.value.trimAscii())}).width(200.vp).testId(
            "source.filter.${f.key}.input")
        Button(model.t("source.filterApply"), {=> model.setSourceFilterValue(f.key, text.value.trimAscii())}).style(
            ghostStyleOf(model)).testId("source.filter.${f.key}.apply")
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
}

private func sourceRangeFilterRow(model: AppModel, f: SourceFilter): Unit {
    let current = sourceFilterValue(model, f.key)
    let minState = rememberState<String>("source.filter.range.min.${model.selectedSourcePlugin()}.${f.key}.${current}",
        {=> sourceRangePart(current, 0)})
    let maxState = rememberState<String>("source.filter.range.max.${model.selectedSourcePlugin()}.${f.key}.${current}",
        {=> sourceRangePart(current, 1)})
    HStack {
        TextField(minState, key: "source.filter.range.min.${f.key}", label: Some(model.t("source.filterMin"))).width(
            100.vp).testId("source.filter.${f.key}.min")
        Label("—").fontSize(12.fp).muted()
        TextField(maxState, key: "source.filter.range.max.${f.key}", label: Some(model.t("source.filterMax"))).width(
            100.vp).testId("source.filter.${f.key}.max")
        Button(model.t("source.filterApply"), {
            => model.setSourceRangeFilter(f.key, minState.value, maxState.value)
        }).style(ghostStyleOf(model)).testId("source.filter.${f.key}.apply")
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
}

// ---- 内容区 ----

private func sourceGridColumns(w: Float32): Int64 {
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

private func sourceGridCellWidth(w: Float32, cols: Int64): Float32 {
    if (w <= 0.0) {
        return 168.0
    }
    (w - 2.0 * SOURCE_GRID_PADDING - Float32(cols - 1) * SOURCE_GRID_SPACING) / Float32(cols)
}

private func sourceStatusPanel(model: AppModel, title: String, detail: String, showRetry: Bool,
    onRetry: () -> Unit): Unit {
    let muted = if (model.isLight()) {
        LANLU_L_MUTED
    } else {
        LANLU_MUTED
    }
    VStack {
        Icon(IconName.Sparkle, size: 40.vp, color: muted)
        Label(title).fontSize(16.fp)
        if (detail.size > 0) {
            Label(detail).fontSize(12.fp).muted().wrap().maxWidth(360.vp)
        }
        if (showRetry) {
            Button(model.t("source.retry"), onRetry).role(ButtonRole.Primary).testId("source.retry")
        }
    }.spacing(12.vp).mainAxisAlignment(MainAxisAlignment.Center).crossAxisAlignment(CrossAxisAlignment.Center)
}

private func sourceContent(model: AppModel): Unit {
    let loadedPlugins = model.sourcePluginsLoaded.value
    let pluginsLoading = model.sourcePluginsLoading.value
    if (pluginsLoading && !loadedPlugins) {
        sourceStatusPanel(model, model.t("source.loading"), "", false, {=> ()})
        return
    }
    if (loadedPlugins && model.sourcePlugins.value.size == 0) {
        sourceStatusPanel(model, model.t("source.noPlugins"), model.t("source.noPluginsDetail"), true,
            {=> model.loadSourcePlugins()})
        return
    }
    if (model.sourceError.value.size > 0) {
        sourceStatusPanel(model, model.t("source.loadFailed"), model.sourceError.value, true,
            {=> model.browseSource(model.sourcePage.value)})
        return
    }
    let items = model.sourceItems.value
    if (model.sourceLoading.value && items.size == 0) {
        sourceStatusPanel(model, model.t("source.loading"), "", false, {=> ()})
        return
    }
    if (items.size == 0) {
        sourceStatusPanel(model, model.t("source.empty"), model.t("source.emptyDetail"), false, {=> ()})
        return
    }
    let w = model.contentWidth.value
    let cols = sourceGridColumns(w)
    let cellW = sourceGridCellWidth(w, cols)
    let coverH = cellW * 4.0 / 3.0
    LazyGrid(items.size, cols, coverH + SOURCE_CARD_TEXT_H, spacing: SOURCE_GRID_SPACING,
        columnSpacing: SOURCE_GRID_SPACING, id: "source-grid", itemAt: {i => (i, items[i])}) {
        pair =>
            let (index, item) = pair
            sourceItemCard(model, item, cellW, index)
    }.padding(SOURCE_GRID_PADDING)
}

private func sourceItemMeta(model: AppModel, item: SourceItem): String {
    if (item.kind == "tankoubon") {
        let count = item.children.size
        if (count > 0) {
            "${model.t("source.kind.tankoubon")} · ${model.t("source.childCount", params: [("count", "${count}")])}"
        } else {
            model.t("source.kind.tankoubon")
        }
    } else if (item.pageCount > 0) {
        model.t("source.pages", params: [("count", "${item.pageCount}")])
    } else {
        model.t("source.kind.archive")
    }
}

private func sourceOpenItem(model: AppModel, item: SourceItem): Unit {
    if (item.kind == "tankoubon") {
        model.openTank(item.sourceId())
    } else {
        model.openDetail(item.sourceId())
    }
}

// 在线源卡片直达阅读的档案 id：档案取自身，合集取首个 archive 子项（对齐 Web SourceMediaCard）。
private func sourceReaderArcid(item: SourceItem): String {
    if (item.kind == "archive") {
        return item.sourceId()
    }
    for (child in item.children) {
        if (child.kind == "archive") {
            return child.sourceId()
        }
    }
    ""
}

private func sourceItemCard(model: AppModel, item: SourceItem, coverW: Float32, index: Int64): Unit {
    let coverH = coverW * 4.0 / 3.0
    let key = model.sourceItemKey(item)
    let selecting = model.sourceSelectionMode.value
    let selected = model.sourceIsSelected(key)
    let click: () -> Unit = {
        =>
            if (model.sourceSelectionMode.value) {
                model.sourceToggleSelected(key)
            } else {
                sourceOpenItem(model, item)
            }
    }
    VStack {
        ClickArea(onClick: click, label: item.displayTitle(), testId: "source.card.${key}") {
            ZStack {
                let cover = item.cover.trimAscii()
                if (cover.size > 0) {
                    remoteImage(model, model.remoteImageKey(cover), cover, Length(coverW, LengthUnit.Vp),
                        Length(coverH, LengthUnit.Vp), radius: coverW * 0.072)
                } else {
                    let field = if (model.isLight()) {
                        LANLU_L_FIELD
                    } else {
                        LANLU_FIELD
                    }
                    VStack {
                        Label(item.displayTitle()).fontSize(12.fp).muted().maxLines(2)
                    }
                        .mainAxisAlignment(MainAxisAlignment.Center)
                        .crossAxisAlignment(CrossAxisAlignment.Center)
                        .width(Length(coverW, LengthUnit.Vp))
                        .height(Length(coverH, LengthUnit.Vp))
                        .background(field, coverW * 0.072)
                }
                CoverBorder("source-cover:${key}")
                if (selecting && selected) {
                    SelectionRing()
                }
                if (selecting) {
                    VStack {
                        HStack {
                            Spacer()
                            SelectionDot(selected)
                        }.fillWidth()
                        Spacer()
                    }.padding(8.vp)
                }
                if (item.kind == "tankoubon") {
                    VStack {
                        HStack {
                            Label(model.t("source.kind.tankoubon")).fontSize(10.fp).foregroundColor(
                                Color.rgb(255, 255, 255)).padding(6.vp, 2.vp).background(
                                Color.rgba(0, 0, 0, 150), 5.vp)
                            Spacer()
                        }.fillWidth()
                        Spacer()
                    }.padding(8.vp)
                }
            }.alignment(Alignment.TopLeading).width(Length(coverW, LengthUnit.Vp)).height(
                Length(coverH, LengthUnit.Vp))
        }
        ClickArea(onClick: click, label: item.displayTitle(), testId: "source.card.title.${key}") {
            VStack {
                Label(item.displayTitle()).maxLines(1).fontSize(12.5.fp)
                Label(sourceItemMeta(model, item)).fontSize(11.fp).muted()
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().width(Length(coverW, LengthUnit.Vp))
        }
        HStack {
            let readerArcid = sourceReaderArcid(item)
            if (readerArcid.size > 0) {
                ClickArea(onClick: {=> model.openReader(readerArcid, 1)}, label: model.t("detail.startReading"),
                    testId: "source.read.${key}") {
                    Label(model.t("detail.startReading")).fontSize(10.5.fp).muted()
                }
            }
            ClickArea(onClick: {=> model.sourceOpenAddDialog(item)}, label: model.t("source.addToCategory"),
                testId: "source.add.${key}") {
                Label(model.t("source.addToCategory")).fontSize(10.5.fp).muted()
            }
        }.spacing(10.vp).hug()
    }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().width(Length(coverW, LengthUnit.Vp))
}

private func sourcePager(model: AppModel): Unit {
    if (model.sourceItems.value.size == 0 && model.sourcePage.value <= 1) {
        return
    }
    HStack {
        IconButton(IconName.ChevronLeft, label: Some(model.t("source.prev")), style: Some(ghostStyleOf(model))) {
            => model.sourcePrevPage()
        }.enabled(model.sourcePage.value > 1).testId("source.prev")
        Label(model.t("source.page", params: [("current", "${model.sourcePage.value}")])).fontSize(12.fp).muted()
        IconButton(IconName.ChevronRight, label: Some(model.t("source.next")), style: Some(ghostStyleOf(model))) {
            => model.sourceNextPage()
        }.enabled(model.sourceHasNext.value).testId("source.next")
    }.spacing(12.vp).mainAxisAlignment(MainAxisAlignment.Center).hug().padding(10.vp)
}

// ---- 多选批量栏 ----

private func sourceBatchBar(model: AppModel): Unit {
    let panel = if (model.isLight()) {
        LANLU_L_PANEL_RAISED
    } else {
        LANLU_PANEL_RAISED
    }
    HStack {
        Label(model.t("source.selectedCount", params: [("count", "${model.sourceSelectedCount()}")])).fontSize(
            12.fp)
        Button(model.t("source.selectAll"), {=> model.sourceSelectAll()}).style(ghostStyleOf(model)).testId(
            "source.select.all")
        Button(model.t("source.addToCategory"), {=> model.sourceOpenBatchAdd()}).role(ButtonRole.Primary).testId(
            "source.batch.add")
        Button(model.t("common.cancel"), {=> model.sourceExitSelection()}).style(ghostStyleOf(model)).testId(
            "source.select.exit")
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().padding(10.vp, 8.vp).background(panel, 12.vp)
}

// ---- 添加到分类弹窗 ----

private func sourceAddDialog(model: AppModel): Unit {
    Modal(model.sourceDialogOpen, onDismiss: {=> model.closeSourceDialog()}, body: {
        =>
            let targets = model.sourceDialogItems.value
            let desc = if (targets.size == 1) {
                model.t("source.dialog.single", params: [("title", targets[0].displayTitle())])
            } else {
                model.t("source.dialog.batchDesc", params: [("count", "${targets.size}")])
            }
            VStack {
                Label(model.t("source.dialog.title")).fontSize(15.fp)
                Label(desc).fontSize(12.fp).muted().wrap()
                if (model.categories.value.size == 0) {
                    Label(model.t("source.dialog.loadingCategories")).fontSize(12.fp).muted().padding(0.vp, 24.vp)
                } else {
                    ScrollView(key: "source-category-list") {
                        VStack {
                            ForEachIndexed(model.categories.value) {
                                i, c => sourceCategoryRow(model, c)
                            }
                        }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    }.height(240.vp)
                }
                Divider().fillWidth()
                HStack {
                    Spacer()
                    Button(model.t("common.cancel"), {=> model.closeSourceDialog()}).style(ghostStyleOf(model)).testId(
                        "source.dialog.cancel")
                    Button(if (model.sourceSubmitting.value) {
                        model.t("source.dialog.adding")
                    } else {
                        model.t("source.dialog.confirm")
                    }, {=> model.sourceConfirmAdd(model.sourceDialogCategoryId.value)}).role(ButtonRole.Primary).testId(
                        "source.dialog.confirm")
                }.spacing(8.vp).fillWidth()
            }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(380.vp)
    })
}

private func sourceCategoryRow(model: AppModel, c: CategoryItem): Unit {
    let selected = model.sourceDialogCategoryId.value == c.id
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
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    ClickArea(onClick: {=> model.sourceDialogCategoryId.value = c.id}, label: c.name,
        testId: "source.dialog.category.${c.id}") {
        HStack {
            Label(c.name).fontSize(13.fp).foregroundColor(if (selected) {
                accent
            } else {
                if (model.isLight()) {
                    LANLU_L_TEXT
                } else {
                    LANLU_TEXT
                }
            }).maxLines(1)
            Spacer()
            Label(model.t("dialog.archiveCount", params: [("count", "${c.archiveCount}")])).fontSize(11.fp).muted()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(8.vp, 7.vp).background(
            if (selected) {
                accentSoft
            } else {
                field
            }, 8.vp)
    }
}
