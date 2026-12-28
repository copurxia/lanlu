package lanlu.contexts.ai.application

import std.collection.ArrayList
import lanlu.contexts.ai.domain.*

@Test
func assistantConversationTitleAndExtraJsonTest() {
    @Expect(AssistantConversationService.titleFromMessage("  帮我找漫画\n第二行  ", 0), "帮我找漫画")
    @Expect(AssistantConversationService.titleFromMessage("", 2), "附件对话")
    @Expect(AssistantConversationService.titleFromMessage("   ", 0), "新对话")
    let longText = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    let cut = AssistantConversationService.titleFromMessage(longText, 0)
    @Expect(cut.endsWith("…"), true)
    @Expect(cut.toRuneArray().size, 61)

    let emptyExtra = AssistantConversationService.userExtraJson(ArrayList<AiAttachment>())
    @Expect(emptyExtra, "{}")

    let atts = ArrayList<AiAttachment>()
    atts.add(AiAttachment.media("image", "7-img", "/api/assistant/attachments/7-img", "chart.png", "image/png", 12, "/secret/local/path.png"))
    let extra = AssistantConversationService.userExtraJson(atts)
    @Expect(extra.contains("\"attachments\""), true)
    @Expect(extra.contains("chart.png"), true)
    @Expect(extra.contains("/api/assistant/attachments/7-img"), true)
    @Expect(extra.contains("localPath"), false)
    @Expect(extra.contains("/secret/local/path.png"), false)
}
