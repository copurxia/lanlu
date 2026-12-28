package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.{SysSetting, TaskRecord, PluginItem, AdminUserItem, CronTask, ServerInfo, PluginCatalogEntry, PluginCatalogSource, PluginParam, jsonQuote}
import std.collection.{ArrayList, HashMap, HashSet}

// 设置区·系统管理板块（用户/系统/任务记录/定时任务/插件/统计信息）。
// 各页面先占位，由对应 Task 就地充实。

func usersPage(model: AppModel): Unit {
    // 进场加载一次：rememberState 随页面卸载清除，每次进入重拉（同统计页约定）。
    let loaded = rememberState<Bool>("users.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadAdminUsers()
    }
    pageHeader("用户管理", "管理系统用户、角色和权限")

    // ---- 创建用户（原型卡片 1） ----
    let newName = rememberState<String>("users.newName", {=> ""})
    let newAdmin = rememberState<Bool>("users.newAdmin", {=> false})
    detailCard(model, "创建用户") {
        HStack {
            // formField 限宽约 320vp，右侧「设为管理员」开关保留在行内可见。
            VStack {formField("用户名", newName, "请输入用户名")}.hug().width(320.vp)
            VStack {
                Label("设为管理员").fontSize(11.fp).muted()
                Switch("", newAdmin.project(get: {v => v}, set: {_, v => v})).testId("settings.users.admin")
            }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
            Spacer()
        }.spacing(16.vp).crossAxisAlignment(CrossAxisAlignment.End).hug().fillWidth()
        HStack {
            Button("创建用户", {
                => if (newName.value.trimAscii().size > 0) {
                    model.actCreateUser(newName.value.trimAscii(), newAdmin.value)
                    newName.value = ""
                }
            }).role(ButtonRole.Primary).testId("settings.users.create")
        }.hug().padding(0.vp, 12.vp, 0.vp, 0.vp)
    }

    // ---- 用户列表（原型卡片 2；当前登录用户操作禁用） ----
    let delId = rememberState<Int64>("users.delId", {=> -1})
    let delOpen = rememberState<Bool>("users.delOpen", {=> false})
    let resetId = rememberState<Int64>("users.resetId", {=> -1})
    let resetOpen = rememberState<Bool>("users.resetOpen", {=> false})
    let resetPw = rememberState<String>("users.resetPw", {=> ""})
    detailCard(model, "用户列表") {
        let users = model.adminUsers.value
        if (users.size == 0) {
            pageLoading(model, "暂无用户或加载中…")
        }
        ForEach(users, key: {u: AdminUserItem => "${u.id}"}) {
            u =>
                let self = u.username == model.settings.username
                HStack {
                    VStack {
                        HStack {
                            Label(u.username).fontSize(13.fp)
                            if (u.isAdmin) {
                                pill(model, "管理员", PillTone.Accent)
                            } else {
                                pill(model, "普通用户", PillTone.Gray)
                            }
                            if (self) {
                                pill(model, "当前用户", PillTone.Blue)
                            }
                        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center)
                        Label("创建时间: ${u.createdAt}").fontSize(10.fp).muted()
                    }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                    Button(
                        "重置密码",
                        {
                            =>
                                resetId.value = u.id
                                resetPw.value = ""
                                resetOpen.value = true
                        }
                    ).style(ghostStyleOf(model)).enabled(!self).testId("settings.users.reset.${u.id}")
                    // 角色开关：cui Bindable 仅 State.project 一种产出途径，按 brief 备选方案——
                    // 本地 rememberState 初值取 u.isAdmin，set 里直接提交服务端（同外观页主题分段写法），
                    // 失败由 handleError 提示，列表随 act.* 内部 reload 刷新。
                    Switch(
                        "管理员",
                        rememberState<Bool>("users.role.${u.id}.${u.isAdmin}", {=> u.isAdmin}).project(
                            get: {v => v},
                            set: {
                                _, v =>
                                    model.actSetUserRole(u.id, v)
                                    return v
                            }
                        )
                    ).enabled(!self).testId("settings.users.role.${u.id}")
                    Button(
                        "删除",
                        {
                            =>
                                delId.value = u.id
                                delOpen.value = true
                        }
                    ).role(ButtonRole.Danger).enabled(!self).testId("settings.users.delete.${u.id}")
                }
                    .spacing(10.vp)
                    .crossAxisAlignment(CrossAxisAlignment.Center)
                    .flexible(false)
                    .fillWidth()
                    .padding(0.vp, 6.vp)
        }
    }
    confirmModal(model, delOpen, "确认删除用户", "您确定要删除此用户吗？此操作无法撤销。", "删除", {
        => model.actDeleteUser(delId.value)
    })
    // 重置密码弹窗（原型 dialog：新密码 + 确认动作）。
    Modal(resetOpen, body: {
        => VStack {
            Label("重置密码").fontSize(15.fp)
            formField("新密码", resetPw, "请输入新密码（至少6位）", masked: true)
            HStack {
                Spacer()
                Button("取消", {=> resetOpen.value = false}).style(ghostStyleOf(model))
                Button("重置密码", {
                    => if (resetPw.value.size >= 6) {
                        let targetId = resetId.value
                        let pw = resetPw.value
                        resetOpen.value = false
                        model.requestStepUp("重置用户密码", StepUpPendingAction("reset.user.password", arg1: pw, id: targetId))
                    }
                }).role(ButtonRole.Primary).testId("settings.users.resetConfirm")
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(360.vp)
    })
}

func systemPage(model: AppModel): Unit {
    // 进场加载一次全量设置（rememberState 随页面卸载清除，每次进入重拉）。
    let loaded = rememberState<Bool>("sys.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadSysSettings()
    }
    pageHeader("系统设置", "管理系统的核心配置参数（保存经服务端批量接口）")

    // 四个 Tab 对应设置项的 category 分组。
    let tab = rememberState<Int64>("sys.tab", {=> 0})
    SegmentedControl(["存储设置", "性能设置", "服务器设置", "SSL 设置"], tab.project(get: {v => v}, set: {_, v => v}))
        .testId("settings.sys.tabs")
    let category = match (tab.value) {
        case 0 => "storage"
        case 1 => "performance"
        case 2 => "server"
        case _ => "ssl"
    }
    if (tab.value == 1) {
        noticeRow(model, "性能设置中包含 TaskPool 和 RocksDB 本地 KV 的调优项；ROCKSDB_ 前缀的设置需重启后生效")
    } else if (tab.value == 3) {
        noticeRow(model, "启用 SSL/TLS 后经 ALPN 自动支持 HTTP/2；SSL 设置保存后需重启服务生效")
    }
    detailCard(model, match (tab.value) {
        case 0 => "存储设置"
        case 1 => "性能设置"
        case 2 => "服务器设置"
        case _ => "SSL 设置"
    }) {
        let all = model.sysSettings.value
        if (all.size == 0) {
            pageLoading(model, "设置加载中…")
        }
        // 构建期收集各行草稿 State，保存回调只读已收集的 State（避免回调内调用 rememberState）。
        let drafts = ArrayList<(String, State<String>)>()
        for (s in all) {
            if (s.category != category) {
                continue
            }
            drafts.add((s.key, sysSettingRow(model, s)))
        }
        HStack {
            Spacer()
            Button(
                "保存",
                {
                    =>
                        let entries = ArrayList<(String, String)>()
                        for ((k, st) in drafts) {
                            entries.add((k, st.value))
                        }
                        model.actSaveSysSettings(entries)
                }
            ).role(ButtonRole.Primary).enabled(drafts.size > 0).testId("settings.sys.save")
        }.flexible(false).fillWidth().padding(0.vp, 12.vp, 0.vp, 0.vp)
    }
}

// 提示条（原型 .notice）：警告色左边框说明文字。
func noticeRow(model: AppModel, text: String): Unit {
    let soft = if (model.isLight()) {
        LANLU_L_ACCENT_SOFT
    } else {
        LANLU_ACCENT_SOFT
    }
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    Label(text).fontSize(11.fp).foregroundColor(accent).padding(12.vp, 10.vp).background(soft, 10.vp)
}

// 单个设置项：按 valueType 渲染控件；草稿存 rememberState("sys.{key}")，并返回草稿 State 供保存回调读取。
private func sysSettingRow(model: AppModel, s: SysSetting): State<String> {
    let draft = rememberState<String>("sys.${s.key}", {=> s.value})
    let description = if (model.language.value == "en" && s.descriptionEn.size > 0) {
        s.descriptionEn
    } else {
        s.descriptionZh
    }
    let title = if (description.size > 0) {
        "${description}  ${s.key}"
    } else {
        s.key
    }
    if (s.valueType == "boolean") {
        settingRow(model, title, "") {
            // cui Switch 两参数均位置参数；"true"/"false" 字符串与布尔互转。
            Switch("", draft.project(get: {v => v == "true"}, set: {
                _, v => if (v) {
                    "true"
                } else {
                    "false"
                }
            })).testId("sys.${s.key}")
        }
    } else if (s.key == "ROCKSDB_COMPRESSION") {
        let opts = ["none", "snappy", "zlib", "bz2", "lz4", "lz4hc", "xpress", "zstd"]
        settingRow(model, title, "") {
            Dropdown(opts, draft.project(get: {v => compressionIndex(opts, v)}, set: {_, i => opts[i]}),
                key: "sys.${s.key}").testId("sys.${s.key}")
        }
    } else {
        settingRow(model, title, if (s.valueType == "long") {
            "单位：毫秒"
        } else {
            ""
        }) {
            HStack {
                // cui TextField 无 placeholder 参数：ZStack 叠 muted Label 实现（同 formField）。
                ZStack {
                    TextField(draft.project(get: {v => v}, set: {_, v => v}), label: Some(title)).testId("sys.${s.key}")
                    if (draft.value.size == 0 && s.value.size > 0) {
                        Label(s.value).fontSize(13.fp).muted().padding(8.vp, 10.vp, 0.vp, 0.vp)
                    }
                }.alignment(Alignment.TopLeading)
            }.width(240.vp)
        }
    }
    return draft
}

private func compressionIndex(opts: Array<String>, v: String): Int64 {
    for (i in 0..opts.size) {
        if (opts[i] == v) {
            return i
        }
    }
    return 0
}

func tasksPage(model: AppModel): Unit {
    let tab = rememberState<Int64>("tasks.tab", {=> 0})
    let status = taskStatusOf(tab.value)
    // SSE 长连订阅：进入/切筛选时按当前 status 建立或重连（幂等，重复组合零开销）。
    model.ensureTaskStream(status)
    pageHeader("任务记录", "查看并管理后台任务（SSE 长连实时刷新）")

    // 状态筛选（原型 .ftabs：全部/待执行/执行中/等待中/已完成/失败）。
    HStack {
        SegmentedControl(["全部", "待执行", "执行中", "等待中", "已完成", "失败"],
            tab.project(get: {v => v}, set: {_, v => v})).testId("tasks.tabs")
        Spacer()
        IconButton(IconName.Refresh, label: Some("刷新"), style: Some(ghostStyleOf(model)),
            onClick: {=> model.restartTaskStream(status)}).testId("tasks.refresh")
    }.crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()

    let cancelId = rememberState<Int64>("tasks.cancelId", {=> -1})
    let cancelOpen = rememberState<Bool>("tasks.cancelOpen", {=> false})
    match (model.taskPage.value) {
        case Some(p) =>
            if (p.tasks.size == 0) {
                Label("该状态下没有任务").fontSize(12.fp).muted()
            }
            ForEach(p.tasks, key: {t: TaskRecord => "${t.id}"}) {
                t => taskCard(model, t, cancelId, cancelOpen)
            }
            Label("共 ${p.total} 个任务").fontSize(11.fp).muted()
        case None => pageLoading(model, "任务列表加载中…")
    }
    confirmModal(model, cancelOpen, "取消任务", "确定要取消这个任务吗？", "取消任务", {
        => model.actCancelTask(cancelId.value)
    })
}

private func taskStatusOf(tab: Int64): String {
    match (tab) {
        case 1 => "pending"
        case 2 => "running"
        case 3 => "waiting"
        case 4 => "completed"
        case 5 => "failed"
        case _ => "all"
    }
}

// 任务卡（原型 .task-card：名称 + 状态/编号/优先级/类型徽章 + 取消/重试 + 进度 + 日志 + 时间）。
private func taskCard(model: AppModel, t: TaskRecord, cancelId: State<Int64>, cancelOpen: State<Bool>): Unit {
    let panel = if (model.isLight()) {
        LANLU_L_PANEL
    } else {
        LANLU_PANEL
    }
    let logBg = if (model.isLight()) {
        LANLU_L_PANEL_RAISED
    } else {
        LANLU_PANEL_RAISED
    }
    VStack {
        HStack {
            Label(t.name).fontSize(13.fp).maxLines(1)
            pill(model, taskStatusLabel(t.status), taskStatusTone(t.status))
            Spacer()
            pill(model, "Job #${t.id}", PillTone.Outline)
            pill(model, "P${t.priority}", priorityTone(t.priority))
            if (t.taskType.size > 0) {
                pill(model, taskTypeLabel(t.taskType), PillTone.Blue)
            }
            if (t.triggerSource.size > 0) {
                pill(model, t.triggerSource, PillTone.Outline)
            }
            if (t.status == "pending" || t.status == "running" || t.status == "waiting") {
                IconButton(
                    IconName.Stop,
                    label: Some("取消"),
                    role: ButtonRole.Danger,
                    onClick: {
                        =>
                            cancelId.value = t.id
                            cancelOpen.value = true
                    }
                ).testId("tasks.cancel.${t.id}")
            } else if (t.status == "failed" || t.status == "stopped") {
                IconButton(IconName.Play, label: Some("重试"), style: Some(ghostStyleOf(model)),
                    onClick: {=> model.actRetryTask(t.id)}).testId("tasks.retry.${t.id}")
            }
        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
        HStack {
            Label("进度").fontSize(10.fp).muted()
            ProgressTrack(t.progress, 6.0).flex()
            Label("${t.progress}%").fontSize(10.fp).muted()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
        if (t.message.size > 0) {
            Label(t.message)
                .fontSize(10.5.fp)
                .muted()
                .maxLines(3)
                .tight()
                .fillWidth()
                .padding(9.vp, 12.vp)
                .background(logBg, 9.vp)
                .fillWidth()
        }
        HStack {
            taskTimeCell("创建时间", t.createdAt)
            taskTimeCell("开始时间", t.startedAt)
            taskTimeCell("完成时间", t.completedAt)
        }.spacing(12.vp).hug().fillWidth()
    }
        .spacing(8.vp)
        .crossAxisAlignment(CrossAxisAlignment.Start)
        .hug()
        .padding(12.vp, 14.vp)
        .background(panel, 14.vp)
        .fillWidth()
}

private func taskTimeCell(k: String, v: String): Unit {
    VStack {
        Label(k).fontSize(9.fp).muted()
        Label(if (v.size > 0) {
            v
        } else {
            "-"
        }).fontSize(11.fp)
    }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
}

private func taskStatusLabel(s: String): String {
    match (s) {
        case "pending" => "待执行"
        case "running" => "执行中"
        case "waiting" => "等待中"
        case "completed" => "已完成"
        case "failed" => "失败"
        case "stopped" => "已停止"
        case _ => s
    }
}

private func taskStatusTone(s: String): PillTone {
    match (s) {
        case "running" => PillTone.Blue
        case "waiting" => PillTone.Orange
        case "completed" => PillTone.Green
        case "failed" | "stopped" => PillTone.Red
        case _ => PillTone.Accent
    }
}

private func priorityTone(p: Int64): PillTone {
    if (p <= 10) {
        return PillTone.Red
    }
    if (p <= 20) {
        return PillTone.Orange
    }
    if (p <= 40) {
        return PillTone.Blue
    }
    return PillTone.Gray
}

// 任务类型中文名（前端 cron 类型表子集，未知类型原样显示）。
func taskTypeLabel(v: String): String {
    match (v) {
        case "scan_all_categories" => "扫描所有分类"
        case "scan_single_category" | "scan_category" => "扫描分类"
        case "scan_archive" => "扫描档案"
        case "generate_thumbnail" => "生成缩略图"
        case "check_database" => "数据库检查"
        case "clear_cache" => "清理缓存"
        case "clear_log" => "清理日志"
        case "regenerate_cover" => "重建封面"
        case "backfill_metadata" => "回填元数据"
        case "scan_plugins" => "插件扫描"
        case "metadata_plugin" => "元数据插件"
        case "tag_import" => "标签导入"
        case "download_url" => "下载URL"
        case "asset_upload" | "upload" | "asset_upload_process" | "upload_process" => "资源上传"
        case _ => v
    }
}

func cronPage(model: AppModel): Unit {
    // 进场加载一次：任务数据 + 系统设置（启动任务设置键也在系统设置里）。
    let loaded = rememberState<Bool>("cron.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadCron()
        model.loadSysSettings()
    }
    let editorOpen = rememberState<Bool>("cron.editor.open", {=> false})
    let editingId = rememberState<Int64>("cron.editor.id", {=> 0})
    let draftName = rememberState<String>("cron.editor.name", {=> ""})
    let draftExpression = rememberState<String>("cron.editor.expression", {=> "0 0 * * *"})
    let draftType = rememberState<String>("cron.editor.type", {=> "scan_all_categories"})
    let draftParameters = rememberState<String>("cron.editor.parameters", {=> ""})
    let draftEnabled = rememberState<Bool>("cron.editor.enabled", {=> true})
    let draftPriority = rememberState<Int64>("cron.editor.priority", {=> 50})
    let draftTimeout = rememberState<Int64>("cron.editor.timeout", {=> 3600})
    HStack {
        VStack {
            Label("定时任务管理").fontSize(18.fp)
            Label("配置定时执行的任务和启动时触发的任务").fontSize(12.fp).muted()
        }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
        Spacer()
        IconButton(IconName.Refresh, label: Some("刷新"), style: Some(ghostStyleOf(model)),
            onClick: {=> model.loadCron()}).testId("cron.refresh")
        Button(
            "创建定时任务",
            {
                =>
                    editingId.value = 0
                    draftName.value = ""
                    draftExpression.value = "0 0 * * *"
                    draftType.value = "scan_all_categories"
                    draftParameters.value = ""
                    draftEnabled.value = true
                    draftPriority.value = 50
                    draftTimeout.value = 3600
                    editorOpen.value = true
            }
        ).role(ButtonRole.Primary).testId("cron.create")
    }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()

    // 服务状态卡（原型：运行中/已停止 + 启停 + 统计）。
    detailCard(model, "服务状态", tools: {
        => match (model.cronStatus.value) {
            case Some(st) => pill(model, if (st.running) {
                "运行中"
            } else {
                "已停止"
            }, if (st.running) {
                PillTone.Green
            } else {
                PillTone.Gray
            })
            case None => ()
        }
    }) {
        match (model.cronStatus.value) {
            case Some(st) => HStack {
                Button(if (st.running) {
                    "停止服务"
                } else {
                    "启动服务"
                }, {=> model.actCronServiceToggle()}).style(ghostStyleOf(model)).testId("cron.serviceToggle")
                Spacer()
                cronStatusMetric("总任务数", st.totalTasks)
                cronStatusMetric("已启用", st.enabledTasks)
            }.spacing(24.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
            case None => pageLoading(model, "加载中…")
        }
    }

    let tab = rememberState<Int64>("cron.tab", {=> 0})
    SegmentedControl(
        ["定时任务列表", "启动任务设置"],
        tab.project(get: {v => v}, set: {_, v => v}),
        key: Some("cron.tabs")
    ).width(300.vp).height(42.vp).testId("cron.tabs")
    if (tab.value == 0) {
        cronTaskList(
            model,
            onEdit: {
                task =>
                    editingId.value = task.id
                    draftName.value = task.name
                    draftExpression.value = task.cronExpression
                    draftType.value = task.taskType
                    draftParameters.value = task.taskParameters
                    draftEnabled.value = task.enabled
                    draftPriority.value = task.priority
                    draftTimeout.value = task.timeoutSeconds
                    editorOpen.value = true
            }
        )
    } else {
        startupSettings(model)
    }
    cronEditorModal(model, editorOpen, editingId, draftName, draftExpression, draftType, draftParameters, draftEnabled,
        draftPriority, draftTimeout)
}

private func cronStatusMetric(label: String, value: Int64): Unit {
    HStack {
        Label("${label}:").fontSize(11.fp).muted()
        Label("${value}").fontSize(12.fp)
    }.spacing(5.vp).hug()
}

// 定时任务列表（原型：任务卡 + 立即执行/启停/编辑/删除）。
private func cronTaskList(model: AppModel, onEdit!: (CronTask) -> Unit): Unit {
    let delId = rememberState<Int64>("cron.delId", {=> -1})
    let delOpen = rememberState<Bool>("cron.delOpen", {=> false})
    let tasks = model.cronTasks.value
    if (tasks.size == 0) {
        Label("暂无定时任务").fontSize(12.fp).muted()
    }
    ForEach(tasks, key: {t: CronTask => "${t.id}"}) {
        t =>
            let panel = if (model.isLight()) {
                LANLU_L_PANEL
            } else {
                LANLU_PANEL
            }
            VStack {
                HStack {
                    Label(t.name).fontSize(14.fp).maxLines(1)
                    if (t.enabled) {
                        pill(model, "启用", PillTone.Green)
                    } else {
                        pill(model, "禁用", PillTone.Gray)
                    }
                    pill(model, taskTypeLabel(t.taskType), PillTone.Outline)
                    Spacer()
                    IconButton(IconName.Play, label: Some("立即执行"), style: Some(ghostStyleOf(model)),
                        onClick: {=> model.actCronTrigger(t.id)}).testId("cron.trigger.${t.id}")
                    Switch("", switchBindKeyed("cron.${t.id}", t.enabled, {v => model.actCronToggle(t.id, v)})).testId(
                        "cron.toggle.${t.id}")
                    IconButton(IconName.Pencil, label: Some("编辑"), style: Some(ghostStyleOf(model)),
                        onClick: {=> onEdit(t)}).testId("cron.edit.${t.id}")
                    IconButton(
                        IconName.Trash,
                        label: Some("删除"),
                        role: ButtonRole.Danger,
                        onClick: {
                            =>
                                delId.value = t.id
                                delOpen.value = true
                        }
                    ).testId("cron.delete.${t.id}")
                }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
                HStack {
                    cronMetaCell("Cron 表达式", t.cronExpression)
                    cronMetaCell("优先级", "${t.priority}")
                    cronMetaCell("执行次数", "${t.runCount}")
                    cronLastRunCell(t)
                }.spacing(24.vp).hug().fillWidth()
                if (t.enabled && t.nextRunAt.size > 0) {
                    Label("下次执行: ${t.nextRunAt}").fontSize(11.fp).foregroundColor(if (model.isLight()) {
                        LANLU_L_ACCENT
                    } else {
                        LANLU_ACCENT
                    })
                }
            }
                .spacing(8.vp)
                .crossAxisAlignment(CrossAxisAlignment.Start)
                .hug()
                .padding(12.vp, 14.vp)
                .background(panel, 14.vp)
                .fillWidth()
    }
    confirmModal(model, delOpen, "删除定时任务", "确定要删除此定时任务吗？此操作无法撤销。", "删除", {
        => model.actCronDelete(delId.value)
    })
}

private func cronMetaCell(label: String, value: String): Unit {
    HStack {
        Label("${label}:").fontSize(10.fp).muted()
        Label(value).fontSize(11.fp).maxLines(1)
    }.spacing(5.vp).flex()
}

private func cronLastRunCell(t: CronTask): Unit {
    HStack {
        Label("上次执行:").fontSize(10.fp).muted()
        if (t.hasLastRun) {
            Icon(if (t.lastRunSuccess) {
                IconName.Check
            } else {
                IconName.Close
            }, size: 12.vp, color: if (t.lastRunSuccess) {
                LANLU_SUCCESS
            } else {
                LANLU_DANGER
            })
            Label(t.lastRunAt).fontSize(11.fp).maxLines(1)
        } else {
            Label("从未执行").fontSize(11.fp).maxLines(1)
        }
    }.spacing(5.vp).flex()
}

private let CRON_TYPE_VALUES = [
    "scan_all_categories",
    "scan_category",
    "scan_archive",
    "generate_thumbnail",
    "check_database",
    "clear_cache",
    "clear_log",
    "regenerate_cover",
    "backfill_metadata",
    "scan_plugins",
    "metadata_plugin",
    "tag_import",
    "download_url",
    "asset_upload"
]

private func cronEditorModal(
    model: AppModel,
    open: State<Bool>,
    editingId: State<Int64>,
    name: State<String>,
    expression: State<String>,
    taskType: State<String>,
    parameters: State<String>,
    enabled: State<Bool>,
    priority: State<Int64>,
    timeout: State<Int64>
): Unit {
    Modal(open, body: {
        => VStack {
            Label(if (editingId.value == 0) {
                "创建定时任务"
            } else {
                "编辑定时任务"
            }).fontSize(16.fp)
            Label("配置执行计划、任务类型和运行参数").fontSize(11.fp).muted()
            HStack {
                VStack {formField("任务名称", name, "例如：每日全库扫描")}.flex()
                VStack {
                    Label("任务类型").fontSize(11.fp).muted()
                    ComboBox(taskType, CRON_TYPE_VALUES, key: Some("cron.type"))
                }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
            }.spacing(14.vp).hug().fillWidth()
            formField("Cron 表达式", expression, "例如：0 2 * * *")
            Label("常用格式：0 0 * * *（每天） · 0 * * * *（每小时） · */30 * * * *（每 30 分钟）")
                .fontSize(10.fp)
                .muted()
            VStack {
                Label("任务参数（JSON，可选）").fontSize(11.fp).muted()
                TextArea(parameters, key: Some("cron.parameters")).height(92.vp).fillWidth()
            }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
            HStack {
                VStack {
                    Label("优先级").fontSize(11.fp).muted()
                    Stepper(priority, key: Some("cron.priority"), lower: 0, upper: 100, step: 5)
                }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start)
                VStack {
                    Label("超时时间（秒）").fontSize(11.fp).muted()
                    Stepper(timeout, key: Some("cron.timeout"), lower: 60, upper: 86400, step: 60)
                }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start)
                Spacer()
                VStack {
                    Label("启用任务").fontSize(11.fp).muted()
                    Switch("", enabled)
                }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start)
            }.spacing(18.vp).crossAxisAlignment(CrossAxisAlignment.End).hug().fillWidth()
            HStack {
                Spacer()
                Button("取消", {=> open.value = false}).style(ghostStyleOf(model)).testId("cron.cancel")
                Button(
                    "保存",
                    {
                        =>
                            let trimmedName = name.value.trimAscii()
                            let trimmedExpression = expression.value.trimAscii()
                            if (trimmedName.size == 0 || trimmedExpression.size == 0 ||
                                taskType.value.trimAscii().size == 0) {
                                model.toaster.show("请填写任务名称、Cron 表达式和任务类型", kind: ToastKind.Warning)
                                return
                            }
                            let body = "{\"name\":${jsonQuote(trimmedName)},\"cronExpression\":${jsonQuote(trimmedExpression)}," +
                                "\"taskType\":${jsonQuote(taskType.value.trimAscii())}," +
                                "\"taskParameters\":${jsonQuote(parameters.value.trimAscii())},\"enabled\":${enabled.value}," +
                                "\"priority\":${priority.value},\"timeoutSeconds\":${timeout.value}}"
                            model.actCronSave(editingId.value, body)
                            open.value = false
                    }
                ).role(ButtonRole.Primary).testId("cron.save")
            }.spacing(8.vp).hug().fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(620.vp)
    })
}

// 启动任务设置（前端 StartupTaskSettings：改动即保存）。
private func startupSettings(model: AppModel): Unit {
    detailCard(model, "启动任务配置") {
        startupRow(model, "启动时扫描目录", "应用启动时自动扫描档案目录", "ENABLE_INITIAL_SCAN", false)
        startupRow(model, "启动时检查数据库", "应用启动时自动检查数据库一致性", "ENABLE_INITIAL_DB_CHECK", true)
        startupRow(model, "启动时扫描插件", "应用启动时自动扫描并加载插件", "ENABLE_INITIAL_PLUGIN_SCAN", true)
    }
}

private func startupRow(model: AppModel, label: String, desc: String, key: String, dft: Bool): Unit {
    var cur = if (dft) {
        "true"
    } else {
        "false"
    }
    for (s in model.sysSettings.value) {
        if (s.key == key) {
            cur = s.value
        }
    }
    // lambda 不能捕获可变局部变量，取不可变副本。
    let cur0 = cur
    settingRow(model, label, desc) {
        Switch(
            "",
            rememberState<Bool>("cron.startup.${key}", {=> cur0 == "true"}).project(
                get: {v => v},
                set: {
                    _, v =>
                        model.actSaveStartup(key, v)
                        return v
                }
            )
        ).testId("cron.startup.${key}")
    }
}

func pluginsPage(model: AppModel): Unit {
    // 进场加载一次：rememberState 随页面卸载清除，每次进入重拉（同统计页约定）。
    let loaded = rememberState<Bool>("plugins.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadPlugins()
    }
    pageHeader("插件管理", "管理系统插件的启用、禁用和配置")

    // 类型筛选（原型 ftabs：全部/元数据/下载/登录/脚本/在线源）。
    let tab = rememberState<Int64>("plugins.tab", {=> 0})
    let installOpen = rememberState<Bool>("plugins.installOpen", {=> false})
    let installTab = rememberState<Int64>("plugins.installTab", {=> 0})
    let installUrl = rememberState<String>("plugins.installUrl", {=> ""})
    HStack {
        SegmentedControl(["全部", "元数据", "下载", "登录", "脚本", "在线源"],
            tab.project(get: {v => v}, set: {_, v => v})).testId("settings.plugins.tabs")
        Spacer()
        Button("检查更新", {=> model.actPluginCheckAll()})
            .style(ghostStyleOf(model))
            .testId("settings.plugins.checkAll")
        Button("安装插件", {
            =>
                installOpen.value = true
                installTab.value = 0
                installUrl.value = ""
                model.loadPluginCatalog()
        })
            .role(ButtonRole.Primary)
            .testId("settings.plugins.install")
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()

    let delNs = rememberState<String>("plugins.delNs", {=> ""})
    let delOpen = rememberState<Bool>("plugins.delOpen", {=> false})
    let cfgNs = rememberState<String>("plugins.cfgNs", {=> ""})
    let cfgOpen = rememberState<Bool>("plugins.cfgOpen", {=> false})
    let want = pluginTypeOf(tab.value)
    let list = model.plugins.value
    // 先按类型过滤出目标列表，再切块渲染（过滤逻辑与原 shown 计数一致）。
    let filtered = ArrayList<PluginItem>()
    for (p in list) {
        if (want.size > 0 && p.pluginType != want) {
            continue
        }
        filtered.add(p)
    }
    // 卡片网格（原型 .grid-3：三列）。同分类页做法：LazyGrid 与页层 ScrollView 嵌套
    // 会拿到无限高，故退化为 HStack 三列等宽分行布局（见 chunkCats 注释）。
    // 异步网格同样走 ForEach(key)，防止数据到达后的重建错位。
    ForEachIndexed(chunkPlugins(filtered, 3)) {
        _, row => HStack {
            ForEach(row, key: {p: PluginItem => p.namespace}) {
                p => VStack {
                    pluginCard(model, p, delNs, delOpen, cfgNs, cfgOpen)
                }.flex()
            }
            // 末行补空槽，保持三列等宽。
            for (_ in 0..(3 - row.size)) {
                VStack {}.flex()
            }
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
    }
    if (filtered.size == 0) {
        let _ = Label("暂无插件").fontSize(12.fp).muted()
    }
    confirmModal(model, delOpen, "删除插件", "确定要删除该插件吗？此操作将同时删除插件文件，不可恢复。", "删除", {
        => model.actPluginDelete(delNs.value)
    })
    pluginConfigModal(model, cfgNs, cfgOpen)
    pluginInstallModal(model, installOpen, installTab, installUrl)
}

// 按 cols 切成若干行（三列分行布局用；与分类页 chunkCats 同款做法）。
private func chunkPlugins(items: ArrayList<PluginItem>, cols: Int64): ArrayList<ArrayList<PluginItem>> {
    let rows = ArrayList<ArrayList<PluginItem>>()
    var i = 0
    while (i < items.size) {
        let row = ArrayList<PluginItem>()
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

private func pluginTypeOf(tab: Int64): String {
    match (tab) {
        case 1 => "metadata"
        case 2 => "download"
        case 3 => "login"
        case 4 => "script"
        case 5 => "source"
        case _ => ""
    }
}

private func pluginTypeLabel(v: String): (String, PillTone) {
    match (v) {
        case "metadata" => ("元数据", PillTone.Blue)
        case "download" => ("下载", PillTone.Green)
        case "login" => ("登录", PillTone.Red)
        case "script" => ("脚本", PillTone.Orange)
        case "source" => ("在线源", PillTone.Accent)
        case _ => (v, PillTone.Gray)
    }
}

// 插件卡（原型 .m-card：名称/命名空间/类型徽章/开关 + 作者/版本/描述 + 操作行）。
private func pluginCard(model: AppModel, p: PluginItem, delNs: State<String>, delOpen: State<Bool>,
    cfgNs: State<String>, cfgOpen: State<Bool>): Unit {
    let panel = if (model.isLight()) {
        LANLU_L_PANEL
    } else {
        LANLU_PANEL
    }
    let (typeText, typeTone) = pluginTypeLabel(p.pluginType)
    VStack {
        HStack {
            VStack {
                Label(p.name).fontSize(14.fp)
                Label("命名空间: ${p.namespace}").fontSize(10.fp).muted()
            }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
            pill(model, typeText, typeTone)
            // cui Switch 两参数均位置参数；绑定件按插件命名空间唯一化 key（见 switchBindKeyed）。
            Switch("", switchBindKeyed("plugin.${p.namespace}", p.enabled, {v => model.actPluginEnabled(p.namespace, v)}))
                .enabled(p.installed)
                .testId("plugin.switch.${p.namespace}")
        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
        Label("作者: ${p.author} · 版本: ${p.version}").fontSize(11.fp).muted()
        Label(p.description).fontSize(11.fp).muted().maxLines(2)
        HStack {
            Button(
                "删除",
                {
                    =>
                        delNs.value = p.namespace
                        delOpen.value = true
                }
            ).role(ButtonRole.Danger).testId("plugin.delete.${p.namespace}")
            if (p.installed && p.updateUrl.trimAscii().size > 0) {
                Button("检查更新", {=> model.actPluginCheckUpdate(p.namespace)})
                    .style(ghostStyleOf(model))
                    .testId("plugin.check.${p.namespace}")
                Button("更新", {=> model.actPluginUpdate(p.namespace)})
                    .style(ghostStyleOf(model))
                    .testId("plugin.update.${p.namespace}")
            }
            Spacer()
            // 应用字体无 emoji 字形，按钮用文字「配置」。
            Button(
                "配置",
                {
                    =>
                        cfgNs.value = p.namespace
                        cfgOpen.value = true
                        model.loadPluginConfig(p.namespace)
                }
            ).style(ghostStyleOf(model)).enabled(p.installed && p.hasSchema).testId("plugin.config.${p.namespace}")
        }.crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
    }
        .spacing(8.vp)
        .crossAxisAlignment(CrossAxisAlignment.Start)
        .hug()
        .padding(12.vp, 14.vp)
        .background(panel, 14.vp)
        .fillWidth()
}

private class CatalogCandidate {
    let entry: PluginCatalogEntry
    let sourceUrl: String

    init(entry: PluginCatalogEntry, sourceUrl: String) {
        this.entry = entry
        this.sourceUrl = sourceUrl
    }
}

private func catalogAsset(entry: PluginCatalogEntry): String {
    if (entry.asset.trimAscii().size > 0) {
        return entry.asset.trimAscii()
    }
    let base = entry.plugin.trimAscii()
    if (base.size > 0) {
        if (base.toAsciiLower().endsWith(".wasm")) {
            return base
        }
        return "${base}.wasm"
    }
    entry.artifact.trimAscii()
}

private func catalogNamespace(entry: PluginCatalogEntry): String {
    let declared = entry.namespace.trimAscii().toAsciiLower()
    if (declared.size > 0) {
        return declared
    }
    let base = if (entry.plugin.trimAscii().size > 0) {
        entry.plugin.trimAscii()
    } else if (entry.name.trimAscii().size > 0) {
        entry.name.trimAscii()
    } else {
        entry.artifact.trimAscii()
    }
    let lower = base.toAsciiLower()
    if (lower.endsWith("-wasip1.wasm")) {
        return lower[0..lower.size - 12]
    }
    if (lower.endsWith("-wasip1")) {
        return lower[0..lower.size - 7]
    }
    lower
}

private func catalogEntryName(entry: PluginCatalogEntry): String {
    if (entry.name.trimAscii().size > 0) {
        return entry.name.trimAscii()
    }
    let ns = catalogNamespace(entry)
    if (ns.size > 0) {
        return ns
    }
    catalogAsset(entry)
}

private func catalogRichness(entry: PluginCatalogEntry): Int64 {
    var score: Int64 = 0
    if (entry.namespace.trimAscii().size > 0) { score += 1 }
    if (entry.name.trimAscii().size > 0) { score += 1 }
    if (entry.description.trimAscii().size > 0) { score += 1 }
    if (entry.icon.trimAscii().size > 0) { score += 1 }
    if (entry.pre.size > 0) { score += 1 }
    score
}

private func mergedCatalog(sources: ArrayList<PluginCatalogSource>): ArrayList<CatalogCandidate> {
    let merged = ArrayList<CatalogCandidate>()
    for (s in sources) {
        if (!s.ok) {
            continue
        }
        for (p in s.plugins) {
            let key = catalogAsset(p).toAsciiLower()
            if (key.size == 0) {
                continue
            }
            var found: Int64 = -1
            for (i in 0..merged.size) {
                if (catalogAsset(merged[i].entry).toAsciiLower() == key) {
                    found = i
                    break
                }
            }
            if (found < 0) {
                merged.add(CatalogCandidate(p, s.url))
            } else if (catalogRichness(p) > catalogRichness(merged[found].entry)) {
                merged[found] = CatalogCandidate(p, s.url)
            }
        }
    }
    merged
}

private func formatPluginSize(bytes: Int64): String {
    if (bytes <= 0) {
        return ""
    }
    let kb = (bytes + 1023) / 1024
    if (kb >= 1024) {
        let rounded = (kb * 10 + 512) / 1024
        return "${rounded / 10}.${rounded % 10} MB"
    }
    "${kb} KB"
}

private func catalogCollectDeps(cur: PluginCatalogEntry, byNs: HashMap<String, CatalogCandidate>,
    installed: HashSet<String>, visited: HashSet<String>, urls: ArrayList<String>, missing: ArrayList<String>,
    depth: Int64): Unit {
    if (depth > 5) {
        return
    }
    let selfNs = catalogNamespace(cur)
    for (raw in cur.pre) {
        let ns = raw.trimAscii().toAsciiLower()
        if (ns.size == 0 || ns == selfNs || visited.contains(ns) || installed.contains(ns)) {
            continue
        }
        match (byNs.get(ns)) {
            case Some(dep) =>
                visited.add(ns)
                catalogCollectDeps(dep.entry, byNs, installed, visited, urls, missing, depth + 1)
                let asset = catalogAsset(dep.entry)
                if (asset.size > 0 && dep.sourceUrl.size > 0) {
                    urls.add("${dep.sourceUrl}/${asset}")
                }
            case None => if (!missing.contains(ns)) {
                missing.add(ns)
            }
        }
    }
}

private func catalogInstallUrl(entry: PluginCatalogEntry, sourceUrl: String, merged: ArrayList<CatalogCandidate>,
    model: AppModel): Unit {
    let asset = catalogAsset(entry)
    if (asset.size == 0 || sourceUrl.size == 0) {
        model.showError("插件目录条目缺少可安装的资源地址")
        return
    }
    let installed = HashSet<String>()
    for (p in model.plugins.value) {
        if (p.installed) {
            installed.add(p.namespace.trimAscii().toAsciiLower())
        }
    }
    let byNs = HashMap<String, CatalogCandidate>()
    for (c in merged) {
        let ns = catalogNamespace(c.entry)
        if (ns.size > 0 && !byNs.contains(ns)) {
            byNs.add(ns, c)
        }
    }
    let urls = ArrayList<String>()
    let missing = ArrayList<String>()
    let visited = HashSet<String>()
    catalogCollectDeps(entry, byNs, installed, visited, urls, missing, 0)
    if (missing.size > 0) {
        model.showError("缺少依赖插件：${String.join(missing.toArray(), delimiter: ", ")}")
        return
    }
    urls.add("${sourceUrl}/${asset}")
    model.actPluginInstallUrls(urls)
}

// 插件配置弹窗：按插件 schema 动态渲染 string/int/bool/array 表单。
private func pluginConfigModal(model: AppModel, cfgNs: State<String>, cfgOpen: State<Bool>): Unit {
    Modal(cfgOpen, onDismiss: {=> cfgOpen.value = false}, body: {
        => VStack {
            HStack {
                Label("配置插件 · ${cfgNs.value}").fontSize(15.fp)
                Spacer()
                IconButton(IconName.Close, label: Some("关闭"), style: Some(ghostStyleOf(model)), onClick: {
                    => cfgOpen.value = false
                }).testId("plugin.config.close")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
            if (model.pluginConfigLoading.value) {
                HStack {
                    Spinner(16.0, if (model.isLight()) { LANLU_L_ACCENT } else { LANLU_ACCENT })
                    Label("正在加载插件参数…").fontSize(12.fp).muted()
                }.spacing(8.vp).hug()
            } else if (model.pluginConfigError.value.size > 0) {
                Label("加载插件参数失败：${model.pluginConfigError.value}").fontSize(12.fp)
                    .foregroundColor(LANLU_DANGER)
                    .wrap()
                Button("重试", {=> model.loadPluginConfig(cfgNs.value)}).style(ghostStyleOf(model))
            } else if (model.pluginConfigParams.value.size == 0) {
                Label("该插件没有可配置的参数").fontSize(12.fp).muted()
            } else {
                ScrollView(key: "plugin-config-form") {
                    VStack {
                        ForEachIndexed(model.pluginConfigParams.value) {i, param =>
                            pluginParamField(model, i, param)
                        }
                    }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
                }.height(380.vp)
            }
            HStack {
                Spacer()
                Button("取消", {=> cfgOpen.value = false}).style(ghostStyleOf(model))
                    .testId("plugin.config.cancel")
                Button("保存", {
                    =>
                        if (model.pluginConfigParams.value.size > 0) {
                            model.actPluginSaveConfig(cfgNs.value, model.buildPluginConfigBody())
                        }
                        cfgOpen.value = false
                }).role(ButtonRole.Primary)
                    .enabled(model.pluginConfigParams.value.size > 0 && !model.pluginConfigLoading.value)
                    .testId("plugin.config.save")
            }.spacing(8.vp).fillWidth()
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(540.vp)
    })
}

private func pluginParamField(model: AppModel, index: Int64, param: PluginParam): Unit {
    let fallback = if (param.value.size > 0) {
        param.value
    } else {
        param.defaultValue
    }
    let current = model.pluginConfigValue(param.name, fallback)
    let st = rememberState<String>("plugin.cfg.${model.pluginConfigNs.value}.${index}.${param.name}.${fallback}",
        {=> current})
    let typeName = param.`type`.toAsciiLower()
    let labelText = if (param.desc.trimAscii().size > 0) {
        param.desc.trimAscii()
    } else {
        param.name
    }
    VStack {
        HStack {
            Label(labelText).fontSize(11.fp).muted()
            pill(model, param.`type`, PillTone.Gray)
            if (param.defaultValue.size > 0) {
                Label("默认: ${param.defaultValue}").fontSize(10.fp).muted().maxLines(1)
            }
        }.spacing(7.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
        if (typeName == "bool") {
            Switch("", st.project(
                get: {v => v.trimAscii().toAsciiLower() == "true" || v == "1"},
                set: {
                    _, v =>
                        let next = if (v) { "true" } else { "false" }
                        model.setPluginConfigValue(param.name, next)
                        next
                }
            )).testId("plugin.param.${index}")
        } else {
            TextField(st.project(
                get: {v => v},
                set: {
                    _, v =>
                        model.setPluginConfigValue(param.name, v)
                        v
                }
            ), key: "plugin.param.${index}", label: Some(labelText)).fillWidth().testId("plugin.param.${index}")
            if (typeName == "array") {
                Label("多个值用逗号分隔").fontSize(10.fp).muted()
            }
        }
    }.spacing(5.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

// 插件安装弹窗：插件商店目录 + 自定义 URL/本地上传。
private func pluginInstallModal(model: AppModel, installOpen: State<Bool>, installTab: State<Int64>,
    installUrl: State<String>): Unit {
    Modal(installOpen, onDismiss: {=> installOpen.value = false}, body: {
        => VStack {
            HStack {
                Label("安装插件").fontSize(15.fp)
                Spacer()
                IconButton(IconName.Close, label: Some("关闭"), style: Some(ghostStyleOf(model)), onClick: {
                    => installOpen.value = false
                }).testId("settings.plugins.install.close")
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
            SegmentedControl(["插件商店", "自定义安装"],
                installTab.project(get: {v => v}, set: {_, v => v})).testId("settings.plugins.install.tabs")
            if (installTab.value == 0) {
                pluginStoreBody(model, installOpen)
            } else {
                pluginCustomInstallBody(model, installOpen, installUrl)
            }
        }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Start).width(720.vp)
    })
}

private func pluginNamespaceInstalled(model: AppModel, ns: String): Bool {
    for (p in model.plugins.value) {
        if (p.installed && p.namespace.trimAscii().toAsciiLower() == ns) {
            return true
        }
    }
    false
}

private func catalogEntryMeta(entry: PluginCatalogEntry, ns: String): String {
    var out = "命名空间: ${ns}"
    let author = entry.author.trimAscii()
    if (author.size > 0) {
        out += " · 作者: ${author}"
    }
    let size = formatPluginSize(entry.sizeBytes)
    if (size.size > 0) {
        out += " · ${size}"
    }
    out
}

private func pluginStoreBody(model: AppModel, installOpen: State<Bool>): Unit {
    let sources = model.pluginCatalog.value
    let failed = ArrayList<PluginCatalogSource>()
    var okCount: Int64 = 0
    for (s in sources) {
        if (s.ok) {
            okCount += 1
        } else {
            failed.add(s)
        }
    }
    let merged = mergedCatalog(sources)
    let sourceSummary = if (okCount > 0) {
        "来源：${okCount} 个可用"
    } else {
        "暂无可用插件商店来源"
    }
    let failedSuffix = if (failed.size > 0) {
        "（${failed.size} 个失败）"
    } else {
        ""
    }
    HStack {
        Label(sourceSummary + failedSuffix).fontSize(11.fp).muted().maxLines(1).flex()
        Button("刷新", {=> model.loadPluginCatalog()})
            .style(ghostStyleOf(model))
            .enabled(!model.pluginCatalogLoading.value)
            .testId("settings.plugins.catalog.refresh")
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).fillWidth()
    if (failed.size > 0 && !model.pluginCatalogLoading.value) {
        VStack {
            ForEach(failed, key: {s: PluginCatalogSource => s.url}) {s =>
                Label("${s.url}: ${if (s.error.size > 0) { s.error } else { "failed" }}")
                    .fontSize(10.fp).muted().maxLines(1)
            }
        }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
    }
    if (model.pluginCatalogError.value.size > 0) {
        Label(model.pluginCatalogError.value).fontSize(11.fp).foregroundColor(LANLU_DANGER).wrap()
    }
    if (model.pluginCatalogLoading.value) {
        HStack {
            Spinner(16.0, if (model.isLight()) { LANLU_L_ACCENT } else { LANLU_ACCENT })
            Label("正在加载插件商店目录…").fontSize(12.fp).muted()
        }.spacing(8.vp).hug().padding(0.vp, 24.vp)
    } else if (merged.size == 0) {
        Label("插件商店暂无可安装插件").fontSize(12.fp).muted().padding(0.vp, 24.vp)
    } else {
        ScrollView(key: "plugin-store-list") {
            VStack {
                ForEach(merged, key: {c: CatalogCandidate => "${c.sourceUrl}|${catalogAsset(c.entry).toAsciiLower()}"}) {c =>
                    let entry = c.entry
                    let ns = catalogNamespace(entry)
                    let isInstalled = pluginNamespaceInstalled(model, ns)
                    HStack {
                        VStack {
                            HStack {
                                Label(catalogEntryName(entry)).fontSize(13.fp).maxLines(1)
                                if (entry.version.trimAscii().size > 0) {
                                    pill(model, "v${entry.version.trimAscii()}", PillTone.Outline)
                                }
                                if (entry.pluginType.trimAscii().size > 0) {
                                    pill(model, entry.pluginType.trimAscii(), PillTone.Blue)
                                }
                            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
                            Label(catalogEntryMeta(entry, ns)).fontSize(10.fp).muted().maxLines(1)
                            if (entry.description.trimAscii().size > 0) {
                                Label(entry.description.trimAscii()).fontSize(11.fp).muted().maxLines(2)
                            }
                        }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).flex()
                        if (isInstalled) {
                            pill(model, "已安装", PillTone.Green)
                        } else {
                            Button("安装", {=>
                                catalogInstallUrl(entry, c.sourceUrl, merged, model)
                            }).role(ButtonRole.Primary).testId("settings.plugins.catalog.install.${ns}")
                        }
                    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
                        .padding(10.vp, 8.vp)
                }
            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
        }.height(400.vp)
    }
}

private func pluginCustomInstallBody(model: AppModel, installOpen: State<Bool>, installUrl: State<String>): Unit {
    VStack {
        Label("从 URL 安装").fontSize(12.fp)
        Label("请输入可直接下载的 .wasm 插件文件地址").fontSize(10.fp).muted()
        TextField(installUrl, key: "settings.plugins.installUrl", label: Some("插件地址"))
            .fillWidth()
            .testId("settings.plugins.installUrl")
        HStack {
            Button("从 URL 安装", {
                =>
                    let url = installUrl.value.trimAscii()
                    if (url.size == 0) {
                        model.showError("请输入插件地址")
                    } else if (!url.toAsciiLower().endsWith(".wasm")) {
                        model.showError("插件地址必须指向 .wasm 文件")
                    } else {
                        model.actPluginInstallUrl(url)
                        installOpen.value = false
                    }
            }).role(ButtonRole.Primary).testId("settings.plugins.installUrl.submit")
        }.hug()
        Divider()
        Label("上传本地插件").fontSize(12.fp)
        Label("选择本地 .wasm 插件文件上传安装").fontSize(10.fp).muted()
        HStack {
            Button("选择 .wasm 文件", {
                =>
                    if (!model.assetUploading.value) {
                        let request = FileDialogs.openFile(options: FileDialogOptions(filters: [
                            FileDialogFilter("WebAssembly 插件", "wasm")
                        ], allowMany: false))
                        model.beginAssetUpload("plugin", "", request)
                    }
            }).style(ghostStyleOf(model)).enabled(!model.assetUploading.value)
                .testId("settings.plugins.installFile")
            if (model.assetUploading.value) {
                Spinner(14.0, if (model.isLight()) { LANLU_L_ACCENT } else { LANLU_ACCENT })
                Label("正在上传插件…").fontSize(11.fp).muted()
            }
        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug()
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

func statsPage(model: AppModel): Unit {
    // 进场加载一次：rememberState 随页面卸载清除，每次进入重拉（同设置页头部约定）。
    let loaded = rememberState<Bool>("stats.loaded", {=> false})
    if (!loaded.value) {
        loaded.value = true
        model.loadServerInfo()
        model.loadTagCloud()
    }
    pageHeader("统计信息", "查看系统信息与标签词云")

    // 系统信息：双列关键指标、扩展状态和 MOTD，与 Web 端信息密度保持一致。
    detailCard(model, "系统信息", tools: {
        => IconButton(IconName.Refresh, label: Some("刷新"), style: Some(ghostStyleOf(model)),
            onClick: {=> model.loadServerInfo()}).testId("stats.refresh")
    }) {
        match (model.serverInfo.value) {
            case Some(info) => statsSystemInfo(model, info)
            case None => pageLoading(model, "加载中…")
        }
    }

    // 标签词云：由 CangjieGUI 做权重缩放、中心螺旋布局与碰撞检测；点击跳书库搜索。
    detailCard(model, "标签词云") {
        let tags = model.tagCloud.value
        if (tags.size == 0) {
            let _ = Label("暂无标签数据").fontSize(12.fp).muted()
        } else {
            let cloudItems = ArrayList<WordCloudItem>()
            for (t in tags) {
                cloudItems.add(WordCloudItem(t.tag, t.display, Float64(t.count)))
            }
            let _ = WordCloud(
                cloudItems.toArray(),
                minPointSize: 11.0,
                maxPointSize: 34.0,
                preferredHeight: 480.0,
                onClick: {item => model.searchFromSettings(item.key)}
            ).height(480.vp).fillWidth()
        }
    }
}

private func statsSystemInfo(model: AppModel, info: ServerInfo): Unit {
    let version = if (info.versionDesc.size > 0) {
        info.versionDesc
    } else {
        "${info.versionName} ${info.version}"
    }
    HStack {
        VStack {
            statsMetric(model, "服务器名称", info.name)
            statsMetric(model, "档案总数", "${info.totalArchives}")
        }.spacing(0.vp).flex()
        VStack {
            statsMetric(model, "版本", version)
            statsMetric(model, "总阅读页数", "${info.totalPagesRead}")
        }.spacing(0.vp).flex()
    }.spacing(38.vp).hug().fillWidth()

    HStack {
        Label("数据库扩展").fontSize(12.fp).muted().width(96.vp)
        if (info.dbExtensions.size == 0) {
            let _ = Label("-").fontSize(12.fp)
        } else {
            let _ = FlowRow {
                ForEach(info.dbExtensions, key: {ext => ext.name}) {
                    ext => pill(model, if (ext.version.size > 0) {
                        "${ext.name} ${ext.version}"
                    } else {
                        ext.name
                    }, if (ext.enabled) {
                        PillTone.Green
                    } else {
                        PillTone.Outline
                    })
                }
            }.spacing(7.vp)
        }
    }.crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(0.vp, 7.vp)

    if (info.motd.size > 0) {
        Label(info.motd).fontSize(12.fp).muted().wrap().tight().padding(0.vp, 5.vp)
    }
}

private func statsMetric(model: AppModel, label: String, value: String): Unit {
    let sep = if (model.isLight()) {
        Color.rgba(0, 0, 0, 15)
    } else {
        Color.rgba(255, 255, 255, 10)
    }
    HStack {
        Label(label).fontSize(12.fp).muted()
        Spacer()
        Label(value).fontSize(12.fp).maxLines(1)
    }.spacing(12.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(0.vp, 7.vp)
    Divider(color: sep)
}
