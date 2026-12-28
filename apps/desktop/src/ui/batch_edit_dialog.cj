package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.{PluginItem, splitTags}
import std.collection.ArrayList

// 批量编辑弹窗（对齐 Web BatchEditDialog）：作用范围 / 标题前后缀 / 简介三态 /
// 标签增删 / 元数据插件（含二次确认）。状态由调用页 rememberBatchEditForm 持有，
// 避免声明式逐帧重建丢失草稿。
// 跨帧持久化的选中快照与待确认请求：BatchEditForm 包装对象每帧重建，
// 只有 State 内的值会存活，因此普通可变字段必须放进 rememberState 的 Data 里。
public class BatchEditData {
    public var arcids: ArrayList<String> = ArrayList<String>()
    public var tankIds: ArrayList<String> = ArrayList<String>()
    public var pending: ?BatchEditRequest = None
}

public class BatchEditForm {
    let data: State<BatchEditData>
    let open: State<Bool>
    let scope: State<Int64>
    let updateTitle: State<Bool>
    let titlePrefix: State<String>
    let titleSuffix: State<String>
    let updateSummary: State<Bool>
    let summaryMode: State<Int64>
    let summaryValue: State<String>
    let updateTags: State<Bool>
    let tagsAdd: State<String>
    let tagsRemove: State<String>
    let runMetadataPlugin: State<Bool>
    let pluginIndex: State<Int64>
    let pluginParam: State<String>
    let confirmOpen: State<Bool>

    init(data: State<BatchEditData>, open: State<Bool>, scope: State<Int64>, updateTitle: State<Bool>,
        titlePrefix: State<String>, titleSuffix: State<String>, updateSummary: State<Bool>,
        summaryMode: State<Int64>, summaryValue: State<String>, updateTags: State<Bool>, tagsAdd: State<String>,
        tagsRemove: State<String>, runMetadataPlugin: State<Bool>, pluginIndex: State<Int64>,
        pluginParam: State<String>, confirmOpen: State<Bool>) {
        this.data = data
        this.open = open
        this.scope = scope
        this.updateTitle = updateTitle
        this.titlePrefix = titlePrefix
        this.titleSuffix = titleSuffix
        this.updateSummary = updateSummary
        this.summaryMode = summaryMode
        this.summaryValue = summaryValue
        this.updateTags = updateTags
        this.tagsAdd = tagsAdd
        this.tagsRemove = tagsRemove
        this.runMetadataPlugin = runMetadataPlugin
        this.pluginIndex = pluginIndex
        this.pluginParam = pluginParam
        this.confirmOpen = confirmOpen
    }
}

public func rememberBatchEditForm(keyPrefix: String): BatchEditForm {
    BatchEditForm(
        rememberState<BatchEditData>("batchEdit.data:${keyPrefix}", {=> BatchEditData()}),
        rememberState<Bool>("batchEdit.open:${keyPrefix}", {=> false}),
        rememberState<Int64>("batchEdit.scope:${keyPrefix}", {=> 0}),
        rememberState<Bool>("batchEdit.updateTitle:${keyPrefix}", {=> false}),
        rememberState<String>("batchEdit.titlePrefix:${keyPrefix}", {=> ""}),
        rememberState<String>("batchEdit.titleSuffix:${keyPrefix}", {=> ""}),
        rememberState<Bool>("batchEdit.updateSummary:${keyPrefix}", {=> false}),
        rememberState<Int64>("batchEdit.summaryMode:${keyPrefix}", {=> 0}),
        rememberState<String>("batchEdit.summaryValue:${keyPrefix}", {=> ""}),
        rememberState<Bool>("batchEdit.updateTags:${keyPrefix}", {=> false}),
        rememberState<String>("batchEdit.tagsAdd:${keyPrefix}", {=> ""}),
        rememberState<String>("batchEdit.tagsRemove:${keyPrefix}", {=> ""}),
        rememberState<Bool>("batchEdit.runPlugin:${keyPrefix}", {=> false}),
        rememberState<Int64>("batchEdit.pluginIndex:${keyPrefix}", {=> 0}),
        rememberState<String>("batchEdit.pluginParam:${keyPrefix}", {=> ""}),
        rememberState<Bool>("batchEdit.confirmOpen:${keyPrefix}", {=> false})
    )
}

public func openBatchEditForm(model: AppModel, form: BatchEditForm, arcids: ArrayList<String>,
    tankIds: ArrayList<String>): Unit {
    let arcCopy = ArrayList<String>()
    for (id in arcids) {
        arcCopy.add(id)
    }
    let tankCopy = ArrayList<String>()
    for (id in tankIds) {
        tankCopy.add(id)
    }
    let data = BatchEditData()
    data.arcids = arcCopy
    data.tankIds = tankCopy
    form.data.value = data
    form.scope.value = 0
    form.updateTitle.value = false
    form.titlePrefix.value = ""
    form.titleSuffix.value = ""
    form.updateSummary.value = false
    form.summaryMode.value = 0
    form.summaryValue.value = ""
    form.updateTags.value = false
    form.tagsAdd.value = ""
    form.tagsRemove.value = ""
    form.runMetadataPlugin.value = false
    form.pluginIndex.value = 0
    form.pluginParam.value = ""
    form.confirmOpen.value = false
    if (model.isAdmin.value && model.plugins.value.size == 0) {
        model.loadPlugins()
    }
    form.open.value = true
}

private func enabledMetadataPlugins(model: AppModel): ArrayList<PluginItem> {
    let out = ArrayList<PluginItem>()
    for (plugin in model.plugins.value) {
        if (plugin.pluginType == "metadata" && plugin.enabled && plugin.installed) {
            out.add(plugin)
        }
    }
    out
}

private func selectedBatchPluginNamespace(model: AppModel, form: BatchEditForm): String {
    let plugins = enabledMetadataPlugins(model)
    let idx = form.pluginIndex.value
    if (idx >= 0 && idx < plugins.size) {
        plugins[idx].namespace
    } else {
        ""
    }
}

private func effectiveArchiveCount(form: BatchEditForm): Int64 {
    if (form.scope.value == 2) {
        0
    } else {
        form.data.value.arcids.size
    }
}

private func effectiveTankCount(form: BatchEditForm): Int64 {
    if (form.scope.value == 1) {
        0
    } else {
        form.data.value.tankIds.size
    }
}

private func buildBatchEditRequest(model: AppModel, form: BatchEditForm): BatchEditRequest {
    let req = BatchEditRequest()
    req.scope = match (form.scope.value) {
        case 1 => "archive"
        case 2 => "tankoubon"
        case _ => "all"
    }
    req.updateTitle = form.updateTitle.value
    req.titlePrefix = form.titlePrefix.value
    req.titleSuffix = form.titleSuffix.value
    req.updateSummary = form.updateSummary.value
    req.summaryMode = match (form.summaryMode.value) {
        case 1 => "replace"
        case 2 => "clear"
        case _ => "append"
    }
    req.summaryValue = form.summaryValue.value
    req.updateTags = form.updateTags.value
    req.tagsAdd = splitTags(form.tagsAdd.value)
    req.tagsRemove = splitTags(form.tagsRemove.value)
    req.runMetadataPlugin = form.runMetadataPlugin.value
    if (form.runMetadataPlugin.value) {
        req.metadataPluginNamespace = selectedBatchPluginNamespace(model, form)
    }
    req.metadataPluginParam = form.pluginParam.value
    req
}

private func batchEditPreviewLines(model: AppModel, form: BatchEditForm): ArrayList<String> {
    let lines = ArrayList<String>()
    if (form.updateTitle.value) {
        let prefixRaw = form.titlePrefix.value.trimAscii()
        let suffixRaw = form.titleSuffix.value.trimAscii()
        let prefixText = if (prefixRaw.size > 0) {
            prefixRaw
        } else {
            "(空)"
        }
        let suffixText = if (suffixRaw.size > 0) {
            suffixRaw
        } else {
            "(空)"
        }
        if (prefixRaw.size > 0 || suffixRaw.size > 0) {
            lines.add("标题: 前缀 +${prefixText} / 后缀 +${suffixText}")
        }
    }
    if (form.updateSummary.value) {
        let modeLabel = match (form.summaryMode.value) {
            case 1 => "替换"
            case 2 => "清空"
            case _ => "追加"
        }
        lines.add("简介: ${modeLabel}")
    }
    if (form.updateTags.value) {
        let addCount = splitTags(form.tagsAdd.value).size
        let removeCount = splitTags(form.tagsRemove.value).size
        lines.add("标签: +${addCount} / -${removeCount}")
    }
    if (form.runMetadataPlugin.value) {
        let ns = selectedBatchPluginNamespace(model, form)
        let pluginName = if (ns.size > 0) {
            ns
        } else {
            "未选择"
        }
        lines.add("元数据插件: ${pluginName}")
    }
    lines
}

private func batchEditPluginConfirmText(model: AppModel, form: BatchEditForm): String {
    let ns = selectedBatchPluginNamespace(model, form)
    let pluginName = if (ns.size > 0) {
        ns
    } else {
        "未选择"
    }
    let arcs = effectiveArchiveCount(form)
    let tanks = effectiveTankCount(form)
    let total = arcs + tanks
    "将使用元数据插件 ${pluginName} 处理 ${total} 个目标（档案 ${arcs}，合集 ${tanks}），并由服务端写回元数据。是否继续？"
}

private func batchEditField(label: String, text: State<String>, testId: String): Unit {
    VStack {
        Label(label).fontSize(11.fp).muted()
        TextField(text, key: testId).testId(testId).fillWidth()
    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().flex()
}

public func batchEditDialog(model: AppModel, form: BatchEditForm, keyPrefix: String): Unit {
    let plugins = enabledMetadataPlugins(model)
    if (plugins.size > 0 && form.pluginIndex.value != 0 && form.pluginIndex.value >= plugins.size) {
        form.pluginIndex.value = 0
    }
    let pluginLabels = ArrayList<String>()
    for (p in plugins) {
        let label = if (p.name.size > 0) {
            "${p.name} (${p.namespace})"
        } else {
            p.namespace
        }
        pluginLabels.add(label)
    }
    let total = effectiveArchiveCount(form) + effectiveTankCount(form)
    let previewLines = batchEditPreviewLines(model, form)
    let hasField = form.updateTitle.value || form.updateSummary.value || form.updateTags.value ||
        form.runMetadataPlugin.value
    let pluginReady = !form.runMetadataPlugin.value || selectedBatchPluginNamespace(model, form).size > 0
    let canApply = hasField && pluginReady && total > 0 && !model.batchEditApplying.value
    let applyLabel = if (model.batchEditApplying.value) {
        "加载中…"
    } else {
        "应用到 ${total} 项"
    }
    let summaryLabel = if (form.summaryMode.value == 1) {
        "替换为"
    } else {
        "追加内容"
    }
    Modal(form.open, onDismiss: {=> form.open.value = false}, body: {
        => VStack {
            Label("批量编辑").fontSize(16.fp)
            VStack {
                Label("已选 ${form.data.value.arcids.size + form.data.value.tankIds.size} 项").fontSize(12.fp)
                Label("档案: ${form.data.value.arcids.size} / 合集: ${form.data.value.tankIds.size}").fontSize(11.fp).muted()
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
            ScrollView(key: "batchEdit.scroll:${keyPrefix}") {
                VStack {
                    VStack {
                        Label("作用范围").fontSize(11.fp).muted()
                        MiniSeg(["全部", "仅档案", "仅合集"], form.scope, key: "batchEdit.scope")
                    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
                    VStack {
                        Checkbox("标题（前后缀）", switchBindKeyed("${keyPrefix}.batchEdit.updateTitle",
                            form.updateTitle.value, {v => form.updateTitle.value = v})).testId("batchEdit.updateTitle")
                        if (form.updateTitle.value) {
                            HStack {
                                batchEditField("前缀", form.titlePrefix, "batchEdit.titlePrefix")
                                batchEditField("后缀", form.titleSuffix, "batchEdit.titleSuffix")
                            }.spacing(8.vp).fillWidth()
                        }
                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    VStack {
                        Checkbox("简介", switchBindKeyed("${keyPrefix}.batchEdit.updateSummary",
                            form.updateSummary.value, {v => form.updateSummary.value = v})).testId("batchEdit.updateSummary")
                        if (form.updateSummary.value) {
                            MiniSeg(["追加", "替换", "清空"], form.summaryMode, key: "batchEdit.summaryMode")
                            if (form.summaryMode.value != 2) {
                                VStack {
                                    batchEditField(summaryLabel, form.summaryValue, "batchEdit.summaryValue")
                                }.hug().fillWidth()
                            }
                        }
                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    VStack {
                        Checkbox("标签", switchBindKeyed("${keyPrefix}.batchEdit.updateTags",
                            form.updateTags.value, {v => form.updateTags.value = v})).testId("batchEdit.updateTags")
                        if (form.updateTags.value) {
                            HStack {
                                batchEditField("添加标签", form.tagsAdd, "batchEdit.tagsAdd")
                                batchEditField("移除标签", form.tagsRemove, "batchEdit.tagsRemove")
                            }.spacing(8.vp).fillWidth()
                        }
                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    VStack {
                        Checkbox("元数据插件", switchBindKeyed("${keyPrefix}.batchEdit.runPlugin",
                            form.runMetadataPlugin.value, {v => form.runMetadataPlugin.value = v}))
                            .testId("batchEdit.runPlugin")
                        if (form.runMetadataPlugin.value) {
                            VStack {
                                Label("选择插件").fontSize(11.fp).muted()
                                Dropdown(if (plugins.size > 0) {
                                    pluginLabels.toArray()
                                } else {
                                    ["暂无可用插件"]
                                }, form.pluginIndex, key: "batchEdit.plugin").testId("batchEdit.plugin")
                                batchEditField("插件参数", form.pluginParam, "batchEdit.pluginParam")
                            }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                        }
                    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                    VStack {
                        Label("将应用到 ${total} 项").fontSize(12.fp)
                        if (previewLines.size == 0) {
                            Label("未选择任何修改字段").fontSize(11.fp).muted()
                        } else {
                            for (line in previewLines) {
                                Label("• ${line}").fontSize(11.fp).muted()
                            }
                        }
                    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
            }.height(420.vp)
            HStack {
                Spacer()
                Button("取消", {=> form.open.value = false}).style(ghostStyleOf(model)).testId("batchEdit.cancel")
                Button(applyLabel, {
                    =>
                        let req = buildBatchEditRequest(model, form)
                        if (req.runMetadataPlugin && req.metadataPluginNamespace.trimAscii().size == 0) {
                            model.showError("请选择元数据插件")
                        } else if (req.runMetadataPlugin && total > 0) {
                            let data = form.data.value
                            data.pending = Some(req)
                            form.data.value = data
                            form.open.value = false
                            form.confirmOpen.value = true
                        } else {
                            model.applyBatchEdit(form.data.value.arcids, form.data.value.tankIds, req)
                            form.open.value = false
                        }
                }).role(ButtonRole.Primary).enabled(canApply).testId("batchEdit.apply")
            }.spacing(8.vp).hug().fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(560.vp)
    })
    Modal(form.confirmOpen, onDismiss: {
        =>
            form.confirmOpen.value = false
            form.open.value = true
    }, body: {
        => VStack {
            Label("确认运行元数据插件").fontSize(15.fp)
            Label(batchEditPluginConfirmText(model, form)).fontSize(12.fp).muted().wrap()
            HStack {
                Spacer()
                Button("取消", {
                    =>
                        form.confirmOpen.value = false
                        form.open.value = true
                }).style(ghostStyleOf(model)).testId("batchEdit.confirm.cancel")
                Button("确认", {
                    =>
                        form.confirmOpen.value = false
                        let data = form.data.value
                        let pending = data.pending
                        data.pending = None
                        form.data.value = data
                        match (pending) {
                            case Some(req) =>
                                form.open.value = false
                                model.applyBatchEdit(form.data.value.arcids, form.data.value.tankIds, req)
                            case None => form.open.value = true
                        }
                }).role(ButtonRole.Primary).testId("batchEdit.confirm.ok")
            }.spacing(8.vp).hug().fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(420.vp)
    })
}
