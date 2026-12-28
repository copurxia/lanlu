package lanlu_client_next.ui

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.AssistantAttachment
import std.collection.ArrayList

private let ASSISTANT_PANEL_W: Float32 = 420.0
private let ASSISTANT_INPUT_ID = "assistant:input"
private let ASSISTANT_GREEN = Color.rgb(34, 158, 92)

// 助手右侧浮层（对齐 Web AssistantPanel）：顶栏下方右侧面板，非模态，不阻断页面交互。
public func assistantOverlay(model: AppModel): Unit {
    if (!model.assistantOpen.value || !model.assistantStatus.value.available) {
        return
    }
    ZStack {
        HStack {
            Spacer()
            assistantPanel(model)
        }.fillWidth().fillHeight().padding(0.0, Float32(TITLEBAR_HEIGHT), 0.0, 0.0)
        AssistantKeyHandler(model)
    }.alignment(Alignment.TopLeading)
}

private class AssistantKeyHandler <: Widget {
    private let model: AppModel

    public init(model: AppModel) {
        this.model = model
        emit(this)
    }

    public func measure(_: UiContext, _: Size): Size {
        Size(0.0, 0.0)
    }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.KeyDown(Key.Enter, _) =>
                if (model.assistantOpen.value && ctx.hasFocus(ASSISTANT_INPUT_ID) &&
                    !Keyboard.modifiers().shift) {
                    model.assistantSend()
                    return true
                }
            case _ => ()
        }
        false
    }
}

private func assistantPanel(model: AppModel): Unit {
    let panel = if (model.isLight()) {
        LANLU_L_PANEL_RAISED
    } else {
        LANLU_PANEL_RAISED
    }
    HStack {
        Divider(axis: Axis.Vertical)
        VStack {
            assistantHeader(model)
            Divider()
            if (model.assistantMessages.value.size == 0) {
                assistantEmptyState(model)
            } else {
                assistantMessageList(model)
            }
            Divider()
            assistantComposer(model)
        }.spacing(0.0).flex()
    }.spacing(0.0).width(ASSISTANT_PANEL_W).fillHeight().background(panel)
}

private func assistantHeader(model: AppModel): Unit {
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
    HStack {
        VStack {
            Icon(IconName.Sparkle, size: 15.vp, color: accent)
        }
            .mainAxisAlignment(MainAxisAlignment.Center)
            .crossAxisAlignment(CrossAxisAlignment.Center)
            .width(28.vp)
            .height(28.vp)
            .background(accentSoft, 14.vp)
        VStack {
            Label(model.t("assistant.title")).fontSize(14.fp)
            if (model.assistantStatus.value.model.size > 0) {
                Label(model.t("assistant.model", params: [("model", model.assistantStatus.value.model)]))
                    .fontSize(10.fp)
                    .muted()
                    .maxLines(1)
            }
        }.spacing(1.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug()
        Spacer()
        IconButton(IconName.Trash, label: Some(model.t("assistant.clear")), style: Some(ghostStyleOf(model)),
            onClick: {=> model.assistantClearMessages()})
            .enabled(model.assistantMessages.value.size > 0)
            .testId("assistant.clear")
        IconButton(IconName.Close, label: Some(model.t("assistant.close")), style: Some(ghostStyleOf(model)),
            onClick: {=> model.assistantClosePanel()})
            .testId("assistant.close")
    }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(14.vp, 10.vp)
}

private func assistantEmptyState(model: AppModel): Unit {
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
    let suggestions = [
        model.t("assistant.suggestion1"),
        model.t("assistant.suggestion2"),
        model.t("assistant.suggestion3"),
        model.t("assistant.suggestion4")
    ]
    VStack {
        VStack {
            Icon(IconName.Sparkle, size: 24.vp, color: accent)
        }
            .mainAxisAlignment(MainAxisAlignment.Center)
            .crossAxisAlignment(CrossAxisAlignment.Center)
            .width(48.vp)
            .height(48.vp)
            .background(accentSoft, 24.vp)
        Label(model.t("assistant.emptyTitle")).fontSize(15.fp)
        Label(model.t("assistant.emptyHint")).fontSize(12.fp).muted().wrap().textAlign(TextAlign.Center).maxWidth(320.vp)
        VStack {
            for (i in 0..suggestions.size) {
                assistantSuggestion(model, suggestions[i], i)
            }
        }.spacing(6.vp).fillWidth().padding(8.vp, 12.vp)
    }
        .spacing(12.vp)
        .mainAxisAlignment(MainAxisAlignment.Center)
        .crossAxisAlignment(CrossAxisAlignment.Center)
        .hug()
        .fillWidth()
        .padding(18.vp)
        .flex()
}

private func assistantSuggestion(model: AppModel, text: String, index: Int64): Unit {
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    ClickArea(onClick: {=> model.assistantSetInput(text)}, label: text, testId: "assistant.suggestion.${index}") {
        Label(text)
            .fontSize(12.fp)
            .wrap()
            .maxWidth(ASSISTANT_PANEL_W - 64.0)
            .padding(12.vp, 8.vp)
            .background(field, 9.vp)
    }
}

private func assistantMessageList(model: AppModel): Unit {
    let scroll = rememberState<Float32>("assistant:messages:scroll", {=> Float32(0.0)})
    let lastSig = rememberState<String>("assistant:messages:sig", {=> ""})
    let sig = assistantListSignature(model)
    if (sig != lastSig.value) {
        lastSig.value = sig
        scroll.value = Float32(1000000.0)
    }
    ScrollView(key: "assistant-messages", body: {
        => VStack {
            ForEach(model.assistantMessages.value, key: {m: AssistantMessage => m.id}) {
                m => assistantMessageView(model, m)
            }
        }.spacing(14.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth().padding(14.vp, 12.vp)
    }).scrollState(scroll).flex()
}

private func assistantListSignature(model: AppModel): String {
    let out = StringBuilder()
    out.append("${model.assistantSending.value}|")
    for (m in model.assistantMessages.value) {
        out.append(m.id)
        out.append(":")
        out.append("${m.content.size}")
        out.append(":")
        out.append(if (m.pending) {
            "1"
        } else {
            "0"
        })
        out.append(":")
        out.append(m.error)
        out.append(":")
        for (s in m.steps) {
            out.append(s.status)
        }
        out.append(":")
        out.append("${m.attachments.size}")
        out.append("|")
    }
    out.toString()
}

private func assistantMessageView(model: AppModel, m: AssistantMessage): Unit {
    if (m.role == "user") {
        let field = if (model.isLight()) {
            LANLU_L_FIELD
        } else {
            LANLU_FIELD
        }
        HStack {
            Spacer()
            Label(m.content)
                .fontSize(13.fp)
                .wrap()
                .maxWidth(320.vp)
                .padding(11.vp, 8.vp)
                .background(field, 12.vp)
        }.hug().fillWidth()
    } else {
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
        HStack {
            VStack {
                Icon(IconName.Sparkle, size: 13.vp, color: accent)
            }
                .mainAxisAlignment(MainAxisAlignment.Center)
                .crossAxisAlignment(CrossAxisAlignment.Center)
                .width(24.vp)
                .height(24.vp)
                .background(accentSoft, 12.vp)
            VStack {
                if (m.steps.size > 0 || m.pending) {
                    assistantProcessView(model, m)
                }
                if (m.content.size > 0) {
                    assistantMarkdownView(model, m.content)
                }
                if (m.attachments.size > 0) {
                    assistantAttachmentsView(model, m.attachments)
                }
                if (m.error.size > 0) {
                    Label(m.error).fontSize(11.fp).foregroundColor(LANLU_DANGER).wrap()
                }
                if (m.toolCalls.size > 0 && m.steps.size == 0) {
                    let names = ArrayList<String>()
                    for (name in m.toolCalls) {
                        names.add(assistantToolLabel(model, name))
                    }
                    Label(model.t("assistant.toolCalls", params: [("tools", joinString(names, ", "))]))
                        .fontSize(10.fp)
                        .muted()
                        .wrap()
                }
            }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().flex()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
    }
}

private func joinString(items: ArrayList<String>, sep: String): String {
    let out = StringBuilder()
    for (i in 0..items.size) {
        if (i > 0) {
            out.append(sep)
        }
        out.append(items[i])
    }
    out.toString()
}

private func assistantProcessView(model: AppModel, m: AssistantMessage): Unit {
    let summary = assistantProcessSummary(model, m)
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    VStack {
        ClickArea(onClick: {=> model.assistantToggleProcess(m.id)}, label: summary,
            testId: "assistant.process.${m.id}") {
            HStack {
                assistantStatusIcon(model, if (m.pending) {
                    "running"
                } else if (assistantHasErrorStep(m)) {
                    "error"
                } else {
                    "done"
                })
                Label(summary).fontSize(11.fp).muted().maxLines(1).flex()
                Icon(if (m.processExpanded) {
                    IconName.ChevronUp
                } else {
                    IconName.ChevronDown
                }, size: 12.vp, color: if (model.isLight()) {
                    LANLU_L_MUTED
                } else {
                    LANLU_MUTED
                })
            }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth().padding(4.vp, 2.vp)
        }
        if (m.processExpanded && m.steps.size > 0) {
            VStack {
                ForEachIndexed(m.steps) {
                    _, step => assistantStepView(model, step)
                }
            }
                .spacing(6.vp)
                .crossAxisAlignment(CrossAxisAlignment.Start)
                .hug()
                .fillWidth()
                .padding(10.vp, 4.vp, 0.vp, 0.vp)
                .background(field.withAlpha(if (model.isLight()) {
                    80
                } else {
                    40
                }), 8.vp)
        }
    }.spacing(4.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

private func assistantHasErrorStep(m: AssistantMessage): Bool {
    for (s in m.steps) {
        if (s.status == "error") {
            return true
        }
    }
    false
}

private func assistantProcessSummary(model: AppModel, m: AssistantMessage): String {
    if (m.pending) {
        let running = assistantRunningStep(m)
        match (running) {
            case Some(step) =>
                if (step.kind == "tool") {
                    model.t("assistant.runningTool",
                        params: [("tool", assistantToolLabel(model, step.tool))])
                } else {
                    model.t("assistant.thinking")
                }
            case None => model.t("assistant.thinking")
        }
    } else {
        model.t("assistant.processSummary", params: [("count", "${m.steps.size}")])
    }
}

private func assistantRunningStep(m: AssistantMessage): ?AssistantStep {
    var i = m.steps.size - 1
    while (i >= 0) {
        if (m.steps[i].status == "running") {
            return Some(m.steps[i])
        }
        i -= 1
    }
    None<AssistantStep>
}

private func assistantStatusIcon(model: AppModel, status: String): Unit {
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    if (status == "running") {
        Spinner(12.0, accent)
    } else if (status == "error") {
        Icon(IconName.Close, size: 12.vp, color: LANLU_DANGER)
    } else {
        Icon(IconName.Check, size: 12.vp, color: ASSISTANT_GREEN)
    }
}

private func assistantToolLabel(model: AppModel, name: String): String {
    if (name.size == 0) {
        return ""
    }
    let key = "assistant.tools." + name
    let label = model.t(key)
    if (label == key) {
        name
    } else {
        label
    }
}

private func assistantStepView(model: AppModel, step: AssistantStep): Unit {
    let title = if (step.kind == "thinking") {
        if (step.status == "running") {
            model.t("assistant.stepThinking", params: [("round", "${step.round}")])
        } else {
            model.t("assistant.stepThought", params: [("round", "${step.round}")])
        }
    } else {
        model.t("assistant.stepToolCall",
            params: [("round", "${step.round}"), ("tool", assistantToolLabel(model, step.tool))])
    }
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    HStack {
        assistantStatusIcon(model, step.status)
        VStack {
            HStack {
                Label(title).fontSize(11.fp).muted().maxLines(2)
                if (step.status == "error") {
                    Label(model.t("assistant.stepFailed")).fontSize(10.fp).foregroundColor(LANLU_DANGER)
                }
            }.spacing(6.vp).hug()
            if (step.arguments.size > 0) {
                Label(step.arguments).fontSize(10.fp).muted().wrap().maxLines(3)
            }
            if (step.resultPreview.size > 0) {
                VStack {
                    Label(model.t("assistant.stepDetails")).fontSize(10.fp).muted()
                    Label(step.resultPreview).fontSize(10.fp).muted().wrap().maxLines(8)
                }.spacing(2.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth().padding(6.vp).background(
                    field, 6.vp)
            }
        }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().flex()
    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

private class AssistantMdBlock {
    public var kind: String = "paragraph"
    public var text: String = ""
}

private func assistantMdBlock(kind: String, text: String): AssistantMdBlock {
    let b = AssistantMdBlock()
    b.kind = kind
    b.text = text
    b
}

private func flushAssistantParagraph(blocks: ArrayList<AssistantMdBlock>, para: ArrayList<String>): Unit {
    if (para.size == 0) {
        return
    }
    let out = StringBuilder()
    for (i in 0..para.size) {
        if (i > 0) {
            out.append(" ")
        }
        out.append(para[i])
    }
    blocks.add(assistantMdBlock("paragraph", out.toString()))
    para.clear()
}

private func assistantHeadingText(line: String): String {
    if (line.startsWith("###### ")) {
        line[7..]
    } else if (line.startsWith("##### ")) {
        line[6..]
    } else if (line.startsWith("#### ")) {
        line[5..]
    } else if (line.startsWith("### ")) {
        line[4..]
    } else if (line.startsWith("## ")) {
        line[3..]
    } else if (line.startsWith("# ")) {
        line[2..]
    } else {
        ""
    }
}

private func assistantStripInline(text: String): String {
    text.replace("**", "").replace("`", "")
}

private func parseAssistantMdBlocks(content: String): ArrayList<AssistantMdBlock> {
    let blocks = ArrayList<AssistantMdBlock>()
    let normalized = content.replace("\r\n", "\n")
    let lines = normalized.split("\n")
    let para = ArrayList<String>()
    let codeLines = ArrayList<String>()
    var inCode = false
    for (raw in lines) {
        let line = raw.trimAscii()
        if (line.startsWith("```")) {
            if (inCode) {
                let codeText = StringBuilder()
                for (i in 0..codeLines.size) {
                    if (i > 0) {
                        codeText.append("\n")
                    }
                    codeText.append(codeLines[i])
                }
                blocks.add(assistantMdBlock("code", codeText.toString()))
                codeLines.clear()
                inCode = false
            } else {
                flushAssistantParagraph(blocks, para)
                inCode = true
                codeLines.clear()
            }
            continue
        }
        if (inCode) {
            codeLines.add(raw)
            continue
        }
        if (line.size == 0) {
            flushAssistantParagraph(blocks, para)
            continue
        }
        if (line == "---" || line == "***") {
            flushAssistantParagraph(blocks, para)
            blocks.add(assistantMdBlock("divider", ""))
            continue
        }
        let heading = assistantHeadingText(line)
        if (heading.size > 0) {
            flushAssistantParagraph(blocks, para)
            blocks.add(assistantMdBlock("heading", heading))
            continue
        }
        if (line.startsWith("|") && line.contains("|")) {
            flushAssistantParagraph(blocks, para)
            if (!assistantIsTableSeparator(line)) {
                blocks.add(assistantMdBlock("paragraph", line.replace("|", " ").trimAscii()))
            }
            continue
        }
        if (line.startsWith("- ") || line.startsWith("* ")) {
            flushAssistantParagraph(blocks, para)
            blocks.add(assistantMdBlock("list", "• " + line[2..]))
            continue
        }
        if (assistantIsOrderedList(line)) {
            flushAssistantParagraph(blocks, para)
            blocks.add(assistantMdBlock("list", line))
            continue
        }
        para.add(line)
    }
    if (inCode && codeLines.size > 0) {
        let codeText = StringBuilder()
        for (i in 0..codeLines.size) {
            if (i > 0) {
                codeText.append("\n")
            }
            codeText.append(codeLines[i])
        }
        blocks.add(assistantMdBlock("code", codeText.toString()))
    }
    flushAssistantParagraph(blocks, para)
    blocks
}

private func assistantIsOrderedList(line: String): Bool {
    var i = 0
    while (i < line.size && line[i] >= 0x30u8 && line[i] <= 0x39u8) {
        i += 1
    }
    if (i == 0 || i + 1 >= line.size) {
        return false
    }
    let c = line[i]
    (c == 0x2Eu8 || c == 0x29u8) && line[i + 1] == 0x20u8
}

private func assistantIsTableSeparator(line: String): Bool {
    var hasDash = false
    for (ch in line) {
        if (ch == 0x2Du8) {
            hasDash = true
        } else if (ch != 0x7Cu8 && ch != 0x3Au8 && ch != 0x20u8) {
            return false
        }
    }
    hasDash
}

private func assistantMarkdownView(model: AppModel, content: String): Unit {
    let blocks = parseAssistantMdBlocks(content)
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    VStack {
        ForEachIndexed(blocks) {
            _, b =>
            if (b.kind == "heading") {
                Label(assistantStripInline(b.text)).fontSize(14.fp).wrap().fillWidth()
            } else if (b.kind == "list") {
                Label(assistantStripInline(b.text)).fontSize(13.fp).wrap().padding(4.vp, 0.vp, 0.vp, 0.vp).fillWidth()
            } else if (b.kind == "code") {
                Label(b.text)
                    .fontSize(11.fp)
                    .wrap()
                    .fillWidth()
                    .padding(8.vp)
                    .background(field, 6.vp)
            } else if (b.kind == "divider") {
                Divider().fillWidth()
            } else {
                Label(assistantStripInline(b.text)).fontSize(13.fp).wrap().fillWidth()
            }
        }
    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

private func assistantAttachmentsView(model: AppModel, items: ArrayList<AssistantAttachment>): Unit {
    let archives = ArrayList<AssistantAttachment>()
    for (a in items) {
        if (a.kind == "archive") {
            archives.add(a)
        }
    }
    if (archives.size == 0) {
        return
    }
    VStack {
        HStack {
            Icon(IconName.NewDocument, size: 12.vp, color: if (model.isLight()) {
                LANLU_L_MUTED
            } else {
                LANLU_MUTED
            })
            Label(model.t("assistant.attachmentsTitle", params: [("count", "${archives.size}")]))
                .fontSize(11.fp)
                .muted()
        }.spacing(5.vp).hug()
        VStack {
            ForEach(archives, key: {a: AssistantAttachment => "${a.kind}:${a.id}"}) {
                a => assistantAttachmentCard(model, a)
            }
        }.spacing(6.vp).hug().fillWidth()
    }.spacing(6.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth()
}

private func assistantAttachmentCard(model: AppModel, a: AssistantAttachment): Unit {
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
    let accent = if (model.isLight()) {
        LANLU_L_ACCENT
    } else {
        LANLU_ACCENT
    }
    ClickArea(onClick: {
        => model.assistantClosePanel()
        model.openDetail(a.id)
    }, label: if (a.title.size > 0) {
        a.title
    } else {
        a.id
    }, testId: "assistant.attachment.${a.id}") {
        HStack {
            if (a.coverAssetId > 0) {
                remoteImage(model, "asset:${a.coverAssetId}", "/api/assets/${a.coverAssetId}", 54.vp, 72.vp,
                    radius: 8.0)
            } else {
                VStack {
                    Icon(IconName.Image, size: 18.vp, color: muted)
                }
                    .mainAxisAlignment(MainAxisAlignment.Center)
                    .crossAxisAlignment(CrossAxisAlignment.Center)
                    .width(54.vp)
                    .height(72.vp)
                    .background(field, 8.vp)
            }
            VStack {
                Label(if (a.title.size > 0) {
                    a.title
                } else {
                    a.id
                }).fontSize(12.fp).maxLines(1)
                if (a.summary.size > 0) {
                    Label(a.summary).fontSize(10.fp).muted().wrap().maxLines(2)
                }
                HStack {
                    if (a.pagecount > 0) {
                        Label(model.t("source.pages", params: [("count", "${a.pagecount}")]))
                            .fontSize(10.fp)
                            .muted()
                    }
                    for (tag in assistantAttachmentTags(a.tags)) {
                        Label(tag).fontSize(10.fp).foregroundColor(accent).maxLines(1).maxWidth(80.vp)
                    }
                }.spacing(5.vp).hug()
            }.spacing(3.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().flex()
        }.spacing(10.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth().padding(8.vp).background(
            field, 10.vp)
    }
}

private func assistantAttachmentTags(raw: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (part in raw.split(",")) {
        let tag = part.trimAscii()
        if (tag.size == 0) {
            continue
        }
        let idx = tag.indexOf(":")
        let display = match (idx) {
            case Some(i) => tag[(i + 1)..]
            case None => tag
        }
        if (display.size > 0 && out.size < 3) {
            out.add(display)
        }
    }
    out
}

private func assistantComposer(model: AppModel): Unit {
    let field = if (model.isLight()) {
        LANLU_L_FIELD
    } else {
        LANLU_FIELD
    }
    VStack {
        ZStack {
            TextArea(model.assistantInput, key: ASSISTANT_INPUT_ID,
                label: Some(model.t("assistant.inputPlaceholder"))).height(72.vp).fillWidth().testId("assistant.input")
            if (model.assistantInput.value.size == 0) {
                Label(model.t("assistant.inputPlaceholder"))
                    .fontSize(12.fp)
                    .muted()
                    .wrap()
                    .padding(12.vp, 10.vp, 12.vp, 0.vp)
            }
        }.alignment(Alignment.TopLeading).fillWidth().height(72.vp).background(field, 10.vp)
        HStack {
            Label(model.t("assistant.disclaimer")).fontSize(10.fp).muted().wrap().flex()
            if (model.assistantSending.value) {
                Button(model.t("assistant.stop"), {=> model.assistantCancel()}).style(ghostStyleOf(model)).testId(
                    "assistant.stop")
            } else {
                Button(model.t("assistant.send"), {=> model.assistantSend()}).role(ButtonRole.Primary)
                    .enabled(model.assistantInput.value.trimAscii().size > 0 &&
                        model.assistantStatus.value.available)
                    .testId("assistant.send")
            }
        }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Center).hug().fillWidth()
    }.spacing(8.vp).crossAxisAlignment(CrossAxisAlignment.Start).hug().fillWidth().padding(14.vp, 10.vp)
}
