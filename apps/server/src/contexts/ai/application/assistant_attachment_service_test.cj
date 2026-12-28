package lanlu.contexts.ai.application

import std.fs.*
import stdx.encoding.base64.*
import lanlu.contexts.ai.domain.*

@Test
func assistantAttachmentKindAndSafeIdTest() {
    @Expect(AssistantAttachmentService.kindForMime("image/png"), "image")
    @Expect(AssistantAttachmentService.kindForMime("AUDIO/webm"), "audio")
    @Expect(AssistantAttachmentService.kindForMime("application/pdf"), "file")
    @Expect(AssistantAttachmentService.kindForMime(""), "file")
    @Expect(AssistantAttachmentService.urlForId("1-abc"), "/api/assistant/attachments/1-abc")
    @Expect(AssistantAttachmentService.isSafeId("1-abc"), true)
    @Expect(AssistantAttachmentService.isSafeId(""), false)
    @Expect(AssistantAttachmentService.isSafeId("../x"), false)
    @Expect(AssistantAttachmentService.isSafeId("a/b"), false)
    @Expect(AssistantAttachmentService.isSafeId("a\nb"), false)
}

@Test
func assistantAttachmentSaveAndResolveTest() {
    let dir = "./data/cache/assistant_attachment_service_test"
    if (exists(Path(dir))) {
        remove(Path(dir), recursive: true)
    }
    let data = toBase64String("hello".toArray())
    let saved = AssistantAttachmentService.saveUpload(7, " note.txt ", "text/plain", data, dir: dir)
    var savedOk = false
    match (saved.attachment) {
        case Some(att) =>
            savedOk = true
            @Expect(saved.error, "")
            @Expect(att.kind, "file")
            @Expect(att.name, "note.txt")
            @Expect(att.mimeType, "text/plain")
            @Expect(att.size, 5)
            @Expect(att.url, "/api/assistant/attachments/" + att.id)
            @Expect(exists(Path(att.localPath)), true)
            @Expect(AssistantAttachmentService.resolveOwned(7, att.id, dir: dir).isSome(), true)
            match (AssistantAttachmentService.resolveOwned(7, att.id, dir: dir)) {
                case Some(found) =>
                    @Expect(found.id, att.id)
                    @Expect(found.kind, "file")
                    @Expect(found.name, "note.txt")
                    @Expect(found.mimeType, "text/plain")
                    @Expect(found.size, 5)
                    @Expect(found.localPath, att.localPath)
                case None => ()
            }
            @Expect(AssistantAttachmentService.resolveOwned(8, att.id, dir: dir).isNone(), true)
            @Expect(AssistantAttachmentService.resolveOwned(7, "../x", dir: dir).isNone(), true)
            @Expect(AssistantAttachmentService.resolveOwned(7, att.id + "/../" + att.id, dir: dir).isNone(), true)
        case None => ()
    }
    @Expect(savedOk, true)

    let imageSaved = AssistantAttachmentService.saveUpload(
        7,
        "",
        "image/png",
        "data:image/png;base64," + toBase64String("abc".toArray()),
        dir: dir
    )
    match (imageSaved.attachment) {
        case Some(att) =>
            @Expect(att.kind, "image")
            @Expect(att.name, "attachment")
            @Expect(att.mimeType, "image/png")
            @Expect(att.size, 3)
        case None => @Expect(false, true)
    }

    let emptyNameSaved = AssistantAttachmentService.saveUpload(7, "   ", "audio/webm", data, dir: dir)
    match (emptyNameSaved.attachment) {
        case Some(att) =>
            @Expect(att.name, "attachment")
            @Expect(att.kind, "audio")
        case None => @Expect(false, true)
    }

    let emptyData = AssistantAttachmentService.saveUpload(7, "a.png", "image/png", "  ", dir: dir)
    @Expect(emptyData.attachment.isNone(), true)
    @Expect(emptyData.error.size > 0, true)

    let invalidBase64 = AssistantAttachmentService.saveUpload(7, "a.png", "image/png", "@@@not-base64@@@", dir: dir)
    @Expect(invalidBase64.attachment.isNone(), true)
    @Expect(invalidBase64.error.size > 0, true)

    let noUser = AssistantAttachmentService.saveUpload(0, "a.png", "image/png", data, dir: dir)
    @Expect(noUser.attachment.isNone(), true)
    @Expect(noUser.error, "login required")

    remove(Path(dir), recursive: true)
}
