package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.{AdminCategoryItem, AdminTagItem, PluginItem, SmartFilterItem, jsonQuote}
import std.collection.ArrayList
import std.convert.*

// 设置区·内容管理板块（原型 settings-redesign.html：分类/标签/智能分类）。
// 分类/标签/智能分类均支持创建与编辑弹窗；标签支持图标/背景上传。

private class CategoryForm {
    let open: State<Bool>
    let editId: State<String>
    let name: State<String>
    let scanPath: State<String>
    let description: State<String>
    let sortOrder: State<String>
    let enabled: State<Bool>
    let plugins: State<String>

    init(open: State<Bool>, editId: State<String>, name: State<String>, scanPath: State<String>,
        description: State<String>, sortOrder: State<String>, enabled: State<Bool>, plugins: State<String>) {
        this.open = open
        this.editId = editId
        this.name = name
        this.scanPath = scanPath
        this.description = description
        this.sortOrder = sortOrder
        this.enabled = enabled
        this.plugins = plugins
    }
}

private class TagForm {
    let open: State<Bool>
    let editId: State<Int64>
    let namespace: State<String>
    let name: State<String>
    let zhText: State<String>
    let zhIntro: State<String>
    let enText: State<String>
    let enIntro: State<String>
    let links: State<String>

    init(open: State<Bool>, editId: State<Int64>, namespace: State<String>, name: State<String>,
        zhText: State<String>, zhIntro: State<String>, enText: State<String>, enIntro: State<String>,
        links: State<String>) {
        this.open = open
        this.editId = editId
        this.namespace = namespace
        this.name = name
        this.zhText = zhText
        this.zhIntro = zhIntro
        this.enText = enText
        this.enIntro = enIntro
        this.links = links
    }
}

private class FilterForm {
    let open: State<Bool>
    let editId: State<Int64>
    let name: State<String>
    let enName: State<String>
    let iconIndex: State<Int64>
    let query: State<String>
    let sortIndex: State<Int64>
    let orderIndex: State<Int64>
    let dateFrom: State<String>
    let dateTo: State<String>
    let newonly: State<Bool>
    let untaggedonly: State<Bool>
    let enabled: State<Bool>

    init(open: State<Bool>, editId: State<Int64>, name: State<String>, enName: State<String>,
        iconIndex: State<Int64>, query: State<String>, sortIndex: State<Int64>, orderIndex: State<Int64>,
        dateFrom: State<String>, dateTo: State<String>, newonly: State<Bool>, untaggedonly: State<Bool>,
        enabled: State<Bool>) {
        this.open = open
        this.editId = editId
        this.name = name
        this.enName = enName
        this.iconIndex = iconIndex
        this.query = query
        this.sortIndex = sortIndex
        this.orderIndex = orderIndex
        this.dateFrom = dateFrom
        this.dateTo = dateTo
        this.newonly = newonly
        this.untaggedonly = untaggedonly
        this.enabled = enabled
    }
}

private let FILTER_ICON_VALUES = ["BookOpen", "Tag", "Calendar", "Search", "Clock", "Star", "Filter"]
private let FILTER_SORT_VALUES = ["", "created_at", "release_at", "updated_at", "lastread", "title", "pagecount"]
private let FILTER_SORT_LABELS = ["默认排序", "创建时间", "发布时间", "更新时间", "最近阅读", "标题", "页数"]

private func splitCsv(raw: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (part in raw.split(",")) {
        let t = part.trimAscii()
        if (t.size > 0) {
            out.add(t)
        }
    }
    out
}

private func joinCsv(items: ArrayList<String>): String {
    var out = ""
    for (i in 0..items.size) {
        if (i > 0) {
            out += ","
        }
        out += items[i]
    }
    out
}

private func csvContains(raw: String, item: String): Bool {
    for (x in splitCsv(raw)) {
        if (x == item) {
            return true
        }
    }
    false
}

private func setCsvItem(raw: String, item: String, present: Bool): String {
    let list = splitCsv(raw)
    if (present) {
        if (!csvContains(raw, item)) {
            list.add(item)
        }
        joinCsv(list)
    } else {
        let out = ArrayList<String>()
        for (x in list) {
            if (x != item) {
                out.add(x)
            }
        }
        joinCsv(out)
    }
}

private func moveCsvItem(raw: String, item: String, up: Bool): String {
    let list = splitCsv(raw)
    var idx: Int64 = -1
    for (i in 0..list.size) {
        if (list[i] == item) {
            idx = i
            break
        }
    }
    let target = if (up) {
        idx - 1
    } else {
        idx + 1
    }
    if (idx < 0 || target < 0 || target >= list.size) {
        return raw
    }
    let tmp = list[idx]
    list[idx] = list[target]
    list[target] = tmp
    joinCsv(list)
}

private func joinParts(parts: ArrayList<String>): String {
    var out = ""
    for (i in 0..parts.size) {
        if (i > 0) {
            out += ","
        }
        out += parts[i]
    }
    out
}

private func buildCategoryBody(f: CategoryForm): String {
    let pluginArray = ArrayList<String>()
    for (ns in splitCsv(f.plugins.value)) {
        pluginArray.add(jsonQuote(ns))
    }
    let sort = try {
        Int64.parse(f.sortOrder.value.trimAscii())
    } catch (_: Exception) {
        0
    }
    "{\"name\":${jsonQuote(f.name.value.trimAscii())},\"scan_path\":${jsonQuote(f.scanPath.value.trimAscii())}," +
        "\"description\":${jsonQuote(f.description.value.trimAscii())},\"sort_order\":${sort}," +
        "\"enabled\":${f.enabled.value},\"plugins\":[${joinParts(pluginArray)}]}"
}

private func buildTagBody(f: TagForm, creating: Bool): String {
    let trans = ArrayList<String>()
    let zhText = f.zhText.value.trimAscii()
    let zhIntro = f.zhIntro.value.trimAscii()
    let enText = f.enText.value.trimAscii()
    let enIntro = f.enIntro.value.trimAscii()
    if (zhText.size > 0 || zhIntro.size > 0) {
        trans.add("\"zh\":{\"text\":${jsonQuote(zhText)},\"intro\":${jsonQuote(zhIntro)}}")
    }
    if (enText.size > 0 || enIntro.size > 0) {
        trans.add("\"en\":{\"text\":${jsonQuote(enText)},\"intro\":${jsonQuote(enIntro)}}")
    }
    let translations = "{${joinParts(trans)}}"
    if (creating) {
        "{\"namespace\":${jsonQuote(f.namespace.value.trimAscii())},\"name\":${jsonQuote(f.name.value.trimAscii())}," +
            "\"translations\":${translations},\"links\":${jsonQuote(f.links.value.trimAscii())}}"
    } else {
        "{\"translations\":${translations},\"links\":${jsonQuote(f.links.value.trimAscii())}}"
    }
}

private func buildFilterBody(f: FilterForm): String {
    let iconIdx = if (f.iconIndex.value >= 0 && f.iconIndex.value < FILTER_ICON_VALUES.size) {
        f.iconIndex.value
    } else {
        6
    }
    let sortIdx = if (f.sortIndex.value >= 0 && f.sortIndex.value < FILTER_SORT_VALUES.size) {
        f.sortIndex.value
    } else {
        0
    }
    let order = if (f.orderIndex.value == 1) {
        "asc"
    } else {
        "desc"
    }
    let name = f.name.value.trimAscii()
    let enName = f.enName.value.trimAscii()
    let translations = if (name.size > 0 || enName.size > 0) {
        "{\"zh\":{\"text\":${jsonQuote(name)}},\"en\":{\"text\":${jsonQuote(enName)}}}"
    } else {
        "{}"
    }
    "{\"name\":${jsonQuote(name)},\"translations\":${translations},\"icon\":${jsonQuote(FILTER_ICON_VALUES[iconIdx])}," +
        "\"query\":${jsonQuote(f.query.value.trimAscii())},\"sort_by\":${jsonQuote(FILTER_SORT_VALUES[sortIdx])}," +
        "\"sort_order\":\"${order}\",\"date_from\":${jsonQuote(f.dateFrom.value.trimAscii())}," +
        "\"date_to\":${jsonQuote(f.dateTo.value.trimAscii())},\"newonly\":${f.newonly.value}," +
        "\"untaggedonly\":${f.untaggedonly.value},\"enabled\":${f.enabled.value}}"
}

private func filterIconIndex(icon: String): Int64 {
    for (i in 0..FILTER_ICON_VALUES.size) {
        if (FILTER_ICON_VALUES[i] == icon) {
            return i
        }
    }
    6
}

private func filterSortIndex(sortBy: String): Int64 {
    for (i in 0..FILTER_SORT_VALUES.size) {
        if (FILTER_SORT_VALUES[i] == sortBy) {
            return i
        }
    }
    0
}

func categoriesPage(model: AppModel): Unit {
    // 进场加载一次：rememberState 随页面卸载清除，每次进入重拉（同概览页约定）。
    let loaded = rememberState<Bool>("cats.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadAdminCategories()
        model.loadPlugins()
    }
    pageHeader("分类管理", "管理档案分类和扫描目录")

    let catForm = CategoryForm(
        rememberState<Bool>("cats.form.open", {=> false}),
        rememberState<String>("cats.form.id", {=> ""}),
        rememberState<String>("cats.form.name", {=> ""}),
        rememberState<String>("cats.form.path", {=> ""}),
        rememberState<String>("cats.form.desc", {=> ""}),
        rememberState<String>("cats.form.sort", {=> "0"}),
        rememberState<Bool>("cats.form.enabled", {=> true}),
        rememberState<String>("cats.form.plugins", {=> ""})
    )

    // 工具条（原型 .toolbar：搜索 + 状态过滤 + 扫描媒体库 + 创建）。
    let q = rememberState<String>("cats.q", {=> ""})
    let status = rememberState<Int64>("cats.status", {=> 0}) // 0 全部 1 已启用 2 已禁用
    HStack {
        HStack {
            ZStack {
                TextField(q.project(get: {v => v}, set: {_, v => v}), key: "cats.search", label: Some("搜索分类"))
                    .testId("settings.cats.search")
                if (q.value.size == 0) {
                    Label("搜索分类...").fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
                }
            }.alignment(Alignment.TopLeading)
        }.flex()
        SegmentedControl(["所有状态", "已启用", "已禁用"], status.project(get: {v => v}, set: {_, v => v})).testId(
            "settings.cats.status")
        IconButton(IconName.Play, label: Some("扫描媒体库"), style: Some(ghostStyleOf(model)),
            onClick: {=> model.actScanAllCategories()}).testId("settings.cats.scanAll")
        IconButton(IconName.Plus, label: Some("创建分类"), role: ButtonRole.Primary,
            onClick: {
                =>
                    catForm.editId.value = ""
                    catForm.name.value = ""
                    catForm.scanPath.value = ""
                    catForm.description.value = ""
                    catForm.sortOrder.value = "0"
                    catForm.enabled.value = true
                    catForm.plugins.value = ""
                    catForm.open.value = true
            }).testId("settings.cats.create")
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()

    let delCat = rememberState<String>("cats.delCat", {=> ""})
    let delOpen = rememberState<Bool>("cats.delOpen", {=> false})
    let cats = model.adminCategories.value
    if (cats.size == 0) {
        pageLoading(model, "暂无分类或加载中…")
    }
    SizeProbe(width: model.contentWidth) {
        VStack {
            ForEachIndexed(chunkCats(filteredCats(cats, q.value, status.value), 3)) {
                _, row => HStack {
                    ForEach(row, key: {c: AdminCategoryItem => c.catid}) {
                        c => VStack {
                            categoryCard(model, c, delCat, delOpen, catForm)
                        }.flex()
                    }
                    for (_ in 0..(3 - row.size)) {
                        VStack {}.flex()
                    }
                }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
            }
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
    }
    confirmModal(model, delOpen, "确认删除分类",
        "将从数据库中删除该分类及其下所有档案记录（不删除磁盘文件），并清理该分类的缩略图缓存。", "删除", {
            => model.actDeleteCategory(delCat.value)
        })
    categoryEditModal(model, catForm)
}

// 工具条过滤：名称包含 + 启用状态。
private func filteredCats(cats: ArrayList<AdminCategoryItem>, q: String, status: Int64): ArrayList<AdminCategoryItem> {
    let out = ArrayList<AdminCategoryItem>()
    for (c in cats) {
        if (q.size > 0 && !c.name.contains(q)) {
            continue
        }
        if (status == 1 && !c.enabled) {
            continue
        }
        if (status == 2 && c.enabled) {
            continue
        }
        out.add(c)
    }
    return out
}

private func chunkCats(items: ArrayList<AdminCategoryItem>, cols: Int64): ArrayList<ArrayList<AdminCategoryItem>> {
    let rows = ArrayList<ArrayList<AdminCategoryItem>>()
    var i = 0
    while (i < items.size) {
        let row = ArrayList<AdminCategoryItem>()
        var c = 0
        while (c < cols && i + c < items.size) {
            row.add(items[i + c])
            c += 1
        }
        rows.add(row)
        i += cols
    }
    return rows
}

// 分类卡（原型 .m-card：横幅封面 + 名称 + 档案数 + 启用开关 + 扫描/编辑/删除）。
private func categoryCard(model: AppModel, c: AdminCategoryItem, delCat: State<String>, delOpen: State<Bool>,
    form: CategoryForm): Unit {
    let panel = if (model.isLight()) {
        LANLU_L_PANEL
    } else {
        LANLU_PANEL
    }
    let raised = if (model.isLight()) {
        LANLU_L_PANEL_RAISED
    } else {
        LANLU_PANEL_RAISED
    }
    let cellW = Float64(model.contentWidth.value - 24.0) / 3.0
    let bannerW = if (cellW > 100.0) {
        cellW
    } else {
        100.0
    }
    VStack {
        if (c.coverAssetId > 0) {
            remoteImage(model, "asset:${c.coverAssetId}", "/api/assets/${c.coverAssetId}", bannerW.vp, 96.vp)
        } else {
            VStack {
                Label(firstChar(c.name)).fontSize(22.fp).muted()
            }
                .mainAxisAlignment(MainAxisAlignment.Center)
                .crossAxisAlignment(CrossAxisAlignment.Center)
                .height(96.vp)
                .fillWidth()
                .background(raised)
        }
        VStack {
            HStack {
                VStack {
                    Label(c.name).fontSize(15.fp)
                    Label("${c.archiveCount} 个档案").fontSize(10.fp).muted()
                }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start)
                Spacer()
                Switch("", switchBindKeyed("cats.${c.catid}", c.enabled, {v => model.actToggleCategory(c.catid, v)}))
                    .testId("settings.cats.switch.${c.catid}")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
            Label(if (c.description.size > 0) {
                c.description
            } else {
                "暂无描述"
            }).fontSize(11.fp).muted().maxLines(2)
            HStack {
                HStack {
                    IconButton(IconName.Play, label: Some("扫描"), style: Some(ghostStyleOf(model)),
                        onClick: {=> model.actScanCategory(c.catid)})
                        .enabled(c.enabled)
                        .testId("settings.cats.scan.${c.catid}")
                }.flex()
                Button("编辑", {
                    =>
                        form.editId.value = c.catid
                        form.name.value = c.name
                        form.scanPath.value = c.scanPath
                        form.description.value = c.description
                        form.sortOrder.value = "${c.sortOrder}"
                        form.enabled.value = c.enabled
                        form.plugins.value = joinCsv(c.plugins)
                        form.open.value = true
                })
                    .style(ghostStyleOf(model))
                    .testId("settings.cats.edit.${c.catid}")
                Button(
                    "删除",
                    {
                        =>
                            delCat.value = c.catid
                            delOpen.value = true
                    }
                ).role(ButtonRole.Danger).testId("settings.cats.delete.${c.catid}")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().padding(10.vp, 12.vp, 12.vp, 12.vp)
    }.spacing(0.0).crossAxisAlignment(CrossAxisAlignment.Start).hug().background(panel, 14.vp).fillWidth()
}

private func categoryEditModal(model: AppModel, form: CategoryForm): Unit {
    Modal(form.open, onDismiss: {=> form.open.value = false}, body: {
        => VStack {
            Label(if (form.editId.value.size == 0) {
                "创建分类"
            } else {
                "编辑分类"
            }).fontSize(15.fp)
            formField("名称", form.name, "分类名称")
            formField("扫描路径", form.scanPath, "/path/to/archives")
            formField("描述", form.description, "分类描述")
            formField("排序", form.sortOrder, "0")
            HStack {
                Label("启用").fontSize(12.fp)
                Switch("", switchBindKeyed("catForm.${form.editId.value}.enabled", form.enabled.value,
                    {v => form.enabled.value = v})).testId("settings.cats.form.enabled")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
            VStack {
                Label("元数据插件（勾选启用，上下按钮调整顺序）").fontSize(11.fp).muted()
                let plugins = model.plugins.value
                let metaPlugins = ArrayList<PluginItem>()
                for (p in plugins) {
                    if (p.pluginType == "metadata" && p.namespace.size > 0) {
                        metaPlugins.add(p)
                    }
                }
                if (metaPlugins.size == 0) {
                    Label("暂无元数据插件").fontSize(11.fp).muted()
                } else {
                    ScrollView(key: "catForm.plugins") {
                        VStack {
                            for (p in metaPlugins) {
                                let ns = p.namespace
                                let checkedNow = csvContains(form.plugins.value, ns)
                                let label = if (p.name.size > 0) {
                                    "${p.name} (${ns})"
                                } else {
                                    ns
                                }
                                Checkbox(label, switchBindKeyed("catForm.${form.editId.value}.plugin.${ns}",
                                    checkedNow, {v => form.plugins.value = setCsvItem(form.plugins.value, ns, v)}))
                                    .testId("settings.cats.form.plugin.${ns}")
                            }
                            let selected = splitCsv(form.plugins.value)
                            if (selected.size > 0) {
                                Divider()
                                Label("已选插件顺序").fontSize(10.fp).muted()
                                for (ns in selected) {
                                    HStack {
                                        Label(ns).fontSize(11.fp)
                                        Spacer()
                                        IconButton(IconName.ChevronUp, label: Some("上移"),
                                            style: Some(ghostStyleOf(model)),
                                            onClick: {=> form.plugins.value = moveCsvItem(form.plugins.value, ns, true)})
                                        IconButton(IconName.ChevronDown, label: Some("下移"),
                                            style: Some(ghostStyleOf(model)),
                                            onClick: {=> form.plugins.value = moveCsvItem(form.plugins.value, ns, false)})
                                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
                                }
                            }
                        }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    }.height(170.vp)
                }
            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
            HStack {
                Spacer()
                Button("取消", {=> form.open.value = false}).style(ghostStyleOf(model)).testId("settings.cats.form.cancel")
                Button("保存", {
                    =>
                        if (form.name.value.trimAscii().size == 0 || form.scanPath.value.trimAscii().size == 0) {
                            model.showError("分类名称与扫描路径不能为空")
                        } else {
                            model.actSaveCategory(form.editId.value, buildCategoryBody(form))
                            form.open.value = false
                        }
                }).role(ButtonRole.Primary).testId("settings.cats.form.save")
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(560.vp)
    })
}

func tagsPage(model: AppModel): Unit {
    let q = rememberState<String>("tags.q", {=> ""})
    let nsIdx = rememberState<Int64>("tags.nsIdx", {=> 0})
    let pageIdx = rememberState<Int64>("tags.page", {=> 0})
    let loadedKey = rememberState<String>("tags.loadedKey", {=> ""})
    let nsName = if (nsIdx.value > 0 && nsIdx.value <= model.tagNs.value.size) {
        model.tagNs.value[nsIdx.value - 1]
    } else {
        ""
    }
    let key = "${q.value}|${nsName}|${pageIdx.value}|${model.tagsVersion.value}"
    if (loadedKey.value != key) {
        loadedKey.value = key
        model.loadTagNamespaces()
        model.loadTagPage(q.value, nsName, pageIdx.value * 20)
    }
    pageHeader("标签管理", "管理系统标签、命名空间和多语言翻译")

    let tagForm = TagForm(
        rememberState<Bool>("tags.form.open", {=> false}),
        rememberState<Int64>("tags.form.id", {=> 0}),
        rememberState<String>("tags.form.ns", {=> ""}),
        rememberState<String>("tags.form.name", {=> ""}),
        rememberState<String>("tags.form.zhText", {=> ""}),
        rememberState<String>("tags.form.zhIntro", {=> ""}),
        rememberState<String>("tags.form.enText", {=> ""}),
        rememberState<String>("tags.form.enIntro", {=> ""}),
        rememberState<String>("tags.form.links", {=> ""})
    )

    HStack {
        HStack {
            ZStack {
                TextField(
                    q.project(
                        get: {v => v},
                        set: {
                            _, v =>
                                pageIdx.value = 0
                                return v
                        }
                    ),
                    key: "tags.search",
                    label: Some("搜索标签")
                ).testId("settings.tags.search")
                if (q.value.size == 0) {
                    Label("搜索标签...").fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
                }
            }.alignment(Alignment.TopLeading)
        }.flex()
        Dropdown(
            nsOptions(model),
            nsIdx.project(
                get: {v => v},
                set: {
                    _, v =>
                        pageIdx.value = 0
                        return v
                }
            ),
            key: "tags.ns"
        ).testId("settings.tags.ns")
        Button(
            "清空",
            {
                =>
                    q.value = ""
                    nsIdx.value = 0
                    pageIdx.value = 0
            }
        ).style(ghostStyleOf(model)).testId("settings.tags.clear")
        Spacer()
        Button("导出", {
            =>
                let request = FileDialogs.saveFile(options: FileDialogOptions(defaultLocation: Some("tags-export.json")))
                model.beginTagExportSelection(request)
        }).style(ghostStyleOf(model)).testId("settings.tags.export")
        Button("导入", {
            =>
                let request = FileDialogs.openFile(options: FileDialogOptions(filters: [
                    FileDialogFilter("JSON", "json")
                ], allowMany: false))
                model.beginTagImportSelection(request)
        }).style(ghostStyleOf(model)).testId("settings.tags.import")
        IconButton(IconName.Plus, label: Some("创建新标签"), role: ButtonRole.Primary,
            onClick: {
                =>
                    tagForm.editId.value = 0
                    tagForm.namespace.value = ""
                    tagForm.name.value = ""
                    tagForm.zhText.value = ""
                    tagForm.zhIntro.value = ""
                    tagForm.enText.value = ""
                    tagForm.enIntro.value = ""
                    tagForm.links.value = ""
                    tagForm.open.value = true
            }).testId("settings.tags.create")
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()

    let delId = rememberState<Int64>("tags.delId", {=> -1})
    let delOpen = rememberState<Bool>("tags.delOpen", {=> false})
    match (model.tagPage.value) {
        case Some(p) =>
            if (p.items.size == 0) {
                Label("未找到标签").fontSize(12.fp).muted()
            }
            ForEach(p.items, key: {t: AdminTagItem => "${t.id}"}) {
                t =>
                HStack {
                    VStack {
                        Label(tagInitial(t)).fontSize(14.fp).foregroundColor(Color.rgb(255, 255, 255))
                    }
                        .mainAxisAlignment(MainAxisAlignment.Center)
                        .crossAxisAlignment(CrossAxisAlignment.Center)
                        .flexible(false)
                        .width(36.vp)
                        .height(36.vp)
                        .background(Color.rgb(0x4A, 0x5A, 0x7A), 8.vp)
                    VStack {
                        HStack {
                            if (t.namespace.size > 0) {
                                pill(model, t.namespace, PillTone.Gray)
                            }
                            Label(t.name).fontSize(13.fp)
                        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                        if (tagTransLine(t).size > 0) {
                            Label(tagTransLine(t)).fontSize(10.fp).muted().maxLines(1)
                        }
                    }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                    Button("编辑", {
                        =>
                            tagForm.editId.value = t.id
                            tagForm.namespace.value = t.namespace
                            tagForm.name.value = t.name
                            tagForm.zhText.value = t.zhText
                            tagForm.zhIntro.value = t.zhIntro
                            tagForm.enText.value = t.enText
                            tagForm.enIntro.value = t.enIntro
                            tagForm.links.value = t.links
                            tagForm.open.value = true
                    })
                        .style(ghostStyleOf(model))
                        .testId("settings.tags.edit.${t.id}")
                    Button(
                        "删除",
                        {
                            =>
                                delId.value = t.id
                                delOpen.value = true
                        }
                    ).role(ButtonRole.Danger).testId("settings.tags.delete.${t.id}")
                }
                    .spacing(10.vp)
                    .crossAxisAlignment(CrossAxisAlignment.Center)
                    .flexible(false)
                    .fillWidth()
                    .padding(10.vp, 12.vp)
                    .background(if (model.isLight()) {
                        LANLU_L_PANEL
                    } else {
                        LANLU_PANEL
                    }, 12.vp)
            }
            HStack {
                let shownEnd = if ((pageIdx.value + 1) * 20 < p.total) {
                    (pageIdx.value + 1) * 20
                } else {
                    p.total
                }
                Label("显示第 ${pageIdx.value * 20 + 1} 到 ${shownEnd} 项，共 ${p.total} 个标签")
                    .fontSize(11.fp)
                    .muted()
                Spacer()
                IconButton(IconName.ChevronLeft, label: Some("上一页"), style: Some(ghostStyleOf(model)), onClick: {
                    => if (pageIdx.value > 0) {
                        pageIdx.value -= 1
                    }
                }).enabled(pageIdx.value > 0).testId("settings.tags.prev")
                Label("${pageIdx.value + 1} / ${(p.total + 19) / 20}").fontSize(11.fp).muted()
                IconButton(IconName.ChevronRight, label: Some("下一页"), style: Some(ghostStyleOf(model)),
                    onClick: {=> pageIdx.value += 1})
                    .enabled((pageIdx.value + 1) * 20 < p.total)
                    .testId("settings.tags.next")
            }.crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
        case None => pageLoading(model, "标签加载中…")
    }
    confirmModal(
        model,
        delOpen,
        "确认删除标签",
        "确定要删除此标签吗？此操作无法撤销。",
        "删除",
        {
            =>
                model.actDeleteTag(delId.value)
                loadedKey.value = ""
        }
    )
    tagEditModal(model, tagForm)
}

private func tagEditModal(model: AppModel, form: TagForm): Unit {
    Modal(form.open, onDismiss: {=> form.open.value = false}, body: {
        => VStack {
            Label(if (form.editId.value == 0) {
                "创建新标签"
            } else {
                "编辑标签"
            }).fontSize(15.fp)
            if (form.editId.value == 0) {
                formField("命名空间", form.namespace, "例如: artist / series")
                formField("名称", form.name, "标签名称")
            } else {
                Label("命名空间: ${form.namespace.value} · 名称: ${form.name.value}").fontSize(12.fp).muted()
            }
            formField("中文翻译", form.zhText, "中文显示名")
            formField("中文简介", form.zhIntro, "中文简介")
            formField("英文翻译", form.enText, "English display name")
            formField("英文简介", form.enIntro, "English intro")
            formField("链接", form.links, "https://...")
            if (form.editId.value > 0) {
                HStack {
                    Button("上传图标", {
                        =>
                            let request = FileDialogs.openFile(options: FileDialogOptions(filters: [
                                FileDialogFilter("图片", "png;jpg;jpeg;webp;gif;avif")
                            ], allowMany: false))
                            model.beginAssetUpload("tag_icon", "${form.editId.value}", request)
                    }).style(ghostStyleOf(model)).enabled(!model.assetUploading.value).testId("settings.tags.form.icon")
                    Button("上传背景", {
                        =>
                            let request = FileDialogs.openFile(options: FileDialogOptions(filters: [
                                FileDialogFilter("图片", "png;jpg;jpeg;webp;gif;avif")
                            ], allowMany: false))
                            model.beginAssetUpload("tag_background", "${form.editId.value}", request)
                    }).style(ghostStyleOf(model)).enabled(!model.assetUploading.value).testId("settings.tags.form.background")
                    if (model.assetUploading.value) {
                        Spinner(14.0, if (model.isLight()) {
                            LANLU_L_ACCENT
                        } else {
                            LANLU_ACCENT
                        })
                    }
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
            }
            HStack {
                Spacer()
                Button("取消", {=> form.open.value = false}).style(ghostStyleOf(model)).testId("settings.tags.form.cancel")
                Button("保存", {
                    =>
                        if (form.editId.value == 0 && (form.namespace.value.trimAscii().size == 0 ||
                            form.name.value.trimAscii().size == 0)) {
                            model.showError("命名空间与名称不能为空")
                        } else {
                            model.actSaveTag(form.editId.value, buildTagBody(form, form.editId.value == 0))
                            form.open.value = false
                        }
                }).role(ButtonRole.Primary).testId("settings.tags.form.save")
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(500.vp)
    })
}

private func nsOptions(model: AppModel): Array<String> {
    let out = ArrayList<String>()
    out.add("所有命名空间")
    for (n in model.tagNs.value) {
        out.add(n)
    }
    return out.toArray()
}

private func tagInitial(t: AdminTagItem): String {
    if (t.namespace.size > 0) {
        return firstChar(t.namespace)
    }
    if (t.name.size > 0) {
        return firstChar(t.name)
    }
    "?"
}

private func tagTransLine(t: AdminTagItem): String {
    var line = ""
    if (t.zhText.size > 0) {
        line += "中文: ${t.zhText}"
    }
    if (t.enText.size > 0) {
        if (line.size > 0) {
            line += " · "
        }
        line += "English: ${t.enText}"
    }
    if (t.links.size > 0) {
        if (line.size > 0) {
            line += " · "
        }
        line += "Links: ${t.links}"
    }
    return line
}

func filtersPage(model: AppModel): Unit {
    let loaded = rememberState<Bool>("filters.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadSmartFilters()
    }
    pageHeader("智能分类", "管理预设的快速筛选条件，用于搜索侧边栏")
    let form = FilterForm(
        rememberState<Bool>("filters.form.open", {=> false}),
        rememberState<Int64>("filters.form.id", {=> 0}),
        rememberState<String>("filters.form.name", {=> ""}),
        rememberState<String>("filters.form.enName", {=> ""}),
        rememberState<Int64>("filters.form.icon", {=> 6}),
        rememberState<String>("filters.form.query", {=> ""}),
        rememberState<Int64>("filters.form.sort", {=> 0}),
        rememberState<Int64>("filters.form.order", {=> 0}),
        rememberState<String>("filters.form.from", {=> ""}),
        rememberState<String>("filters.form.to", {=> ""}),
        rememberState<Bool>("filters.form.newonly", {=> false}),
        rememberState<Bool>("filters.form.untagged", {=> false}),
        rememberState<Bool>("filters.form.enabled", {=> true})
    )
    HStack {
        Spacer()
        IconButton(IconName.Plus, label: Some("添加"), role: ButtonRole.Primary,
            onClick: {
                =>
                    form.editId.value = 0
                    form.name.value = ""
                    form.enName.value = ""
                    form.iconIndex.value = 6
                    form.query.value = ""
                    form.sortIndex.value = 0
                    form.orderIndex.value = 0
                    form.dateFrom.value = ""
                    form.dateTo.value = ""
                    form.newonly.value = false
                    form.untaggedonly.value = false
                    form.enabled.value = true
                    form.open.value = true
            }).testId("settings.filters.add")
    }.hug().fillWidth()

    let delId = rememberState<Int64>("filters.delId", {=> -1})
    let delOpen = rememberState<Bool>("filters.delOpen", {=> false})
    let list = model.smartFilters.value
    if (list.size == 0) {
        pageLoading(model, "暂无数据")
    }
    detailCard(model, "筛选器列表") {
        ForEachIndexed(list) {
            i, f => HStack {
                Icon(IconName.Grip, size: 14.vp, color: if (model.isLight()) {
                    LANLU_L_MUTED
                } else {
                    LANLU_MUTED
                })
                VStack {
                    Label(if (f.name.size > 0) {
                        f.name
                    } else {
                        "未命名"
                    }).fontSize(13.fp)
                    Label(filterSummary(f)).fontSize(10.fp).muted().maxLines(1)
                }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                IconButton(IconName.ChevronUp, label: Some("上移"), style: Some(ghostStyleOf(model)),
                    onClick: {=> model.actMoveFilter(f.id, true)}).enabled(i > 0).testId("settings.filters.up.${f.id}")
                IconButton(IconName.ChevronDown, label: Some("下移"), style: Some(ghostStyleOf(model)),
                    onClick: {=> model.actMoveFilter(f.id, false)})
                    .enabled(i < list.size - 1)
                    .testId("settings.filters.down.${f.id}")
                Switch("", switchBindKeyed("filters.${f.id}", f.enabled, {v => model.actToggleFilter(f.id)})).testId(
                    "settings.filters.toggle.${f.id}")
                Button("编辑", {
                    =>
                        form.editId.value = f.id
                        form.name.value = f.name
                        form.enName.value = f.enName
                        form.iconIndex.value = filterIconIndex(f.icon)
                        form.query.value = f.query
                        form.sortIndex.value = filterSortIndex(f.sortBy)
                        form.orderIndex.value = if (f.sortOrder == "asc") {
                            1
                        } else {
                            0
                        }
                        form.dateFrom.value = f.dateFrom
                        form.dateTo.value = f.dateTo
                        form.newonly.value = f.newonly
                        form.untaggedonly.value = f.untaggedonly
                        form.enabled.value = f.enabled
                        form.open.value = true
                })
                    .style(ghostStyleOf(model))
                    .testId("settings.filters.edit.${f.id}")
                Button(
                    "删除",
                    {
                        =>
                            delId.value = f.id
                            delOpen.value = true
                    }
                ).role(ButtonRole.Danger).testId("settings.filters.delete.${f.id}")
            }
                .spacing(10.vp)
                .crossAxisAlignment(CrossAxisAlignment.Center)
                .flexible(false)
                .fillWidth()
                .padding(0.vp, 6.vp)
        }
    }
    confirmModal(model, delOpen, "确认删除", "确定要删除此智能分类吗？", "删除", {
        => model.actDeleteFilter(delId.value)
    })
    filterEditModal(model, form)
}

private func filterEditModal(model: AppModel, form: FilterForm): Unit {
    Modal(form.open, onDismiss: {=> form.open.value = false}, body: {
        => VStack {
            Label(if (form.editId.value == 0) {
                "添加智能分类"
            } else {
                "编辑智能分类"
            }).fontSize(15.fp)
            HStack {
                Flexible {formField("名称（中文）", form.name, "智能分类名称")}
                Flexible {formField("名称（English）", form.enName, "English name")}
            }.spacing(12.vp).hug().fillWidth()
            HStack {
                Flexible {
                    VStack {
                        Label("图标").fontSize(11.fp).muted()
                        Dropdown(FILTER_ICON_VALUES, form.iconIndex.project(get: {v => v}, set: {_, v => v}),
                            key: "filters.icon")
                    }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
                }
                Flexible {formField("关键词", form.query, "关键词")}
            }.spacing(12.vp).hug().fillWidth()
            HStack {
                Flexible {
                    VStack {
                        Label("排序方式").fontSize(11.fp).muted()
                        Dropdown(FILTER_SORT_LABELS, form.sortIndex.project(get: {v => v}, set: {_, v => v}),
                            key: "filters.sort")
                    }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
                }
                Flexible {
                    VStack {
                        Label("排序方向").fontSize(11.fp).muted()
                        Dropdown(["降序", "升序"], form.orderIndex.project(get: {v => v}, set: {_, v => v}),
                            key: "filters.order")
                    }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
                }
            }.spacing(12.vp).hug().fillWidth()
            HStack {
                Flexible {formField("开始日期", form.dateFrom, "-7 (7 days ago)")}
                Flexible {formField("结束日期", form.dateTo, "0 (today)")}
            }.spacing(12.vp).hug().fillWidth()
            VStack {
                HStack {
                    Switch("", switchBindKeyed("filterForm.${form.editId.value}.newonly", form.newonly.value,
                        {v => form.newonly.value = v})).testId("settings.filters.form.newonly")
                    Label("仅显示新档案").fontSize(12.fp)
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
                HStack {
                    Switch("", switchBindKeyed("filterForm.${form.editId.value}.untagged", form.untaggedonly.value,
                        {v => form.untaggedonly.value = v})).testId("settings.filters.form.untagged")
                    Label("仅显示无标签档案").fontSize(12.fp)
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
                HStack {
                    Switch("", switchBindKeyed("filterForm.${form.editId.value}.enabled", form.enabled.value,
                        {v => form.enabled.value = v})).testId("settings.filters.form.enabled")
                    Label("启用").fontSize(12.fp)
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
            HStack {
                Spacer()
                Button("取消", {=> form.open.value = false}).style(ghostStyleOf(model)).testId("settings.filters.form.cancel")
                Button("保存", {
                    =>
                        if (form.name.value.trimAscii().size == 0) {
                            model.showError("智能分类名称不能为空")
                        } else {
                            model.actSaveFilter(form.editId.value, buildFilterBody(form))
                            form.open.value = false
                        }
                }).role(ButtonRole.Primary).testId("settings.filters.form.save")
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(560.vp)
    })
}

// 摘要行（原型：Q/仅显示新档案/仅显示无标签档案/开始日期/排序方式 按存在拼接）。
private func filterSummary(f: SmartFilterItem): String {
    var s = ""
    if (f.query.size > 0) {
        s += "Q: ${f.query} · "
    }
    if (f.newonly) {
        s += "仅显示新档案 · "
    }
    if (f.untaggedonly) {
        s += "仅显示无标签档案 · "
    }
    if (f.dateFrom.size > 0) {
        s += "开始日期: ${f.dateFrom} · "
    }
    if (f.sortBy.size > 0) {
        s += "排序方式: ${sortByLabel(f.sortBy)} ${if (f.sortOrder == "asc") { "升序" } else { "降序" }}"
    }
    if (s.endsWith(" · ")) {
        s = s[0..(s.size - 4)]
    }
    return s
}

private func sortByLabel(v: String): String {
    match (v) {
        case "created_at" => "创建时间"
        case "release_at" => "发行时间"
        case "updated_at" => "更新时间"
        case "lastread" => "最后阅读"
        case "title" => "标题"
        case "pagecount" => "页数"
        case _ => "默认"
    }
}
