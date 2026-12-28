package lanlu.contexts.ai.application

import std.collection.ArrayList
import std.fs.*
import lanlu.contexts.ai.domain.*

/**
 * AiProvider 纯函数测试：请求体构造与响应对齐 OpenAI chat/completions 协议。
 */
@Test
func aiProviderBuildRequestJsonTest() {
    let cfg = AiConfig.fromValues("true", "https://api.example.com/v1", "key", "gpt-test", "system prompt", "30", "256", "16")
    let messages = ArrayList<AiMessage>()
    messages.add(AiMessage.system("sys"))
    messages.add(AiMessage.user("hello"))
    let tool = AiToolSpec("lanlu_search", "search archives",
        "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\"}}}", {_, _ => AiToolResult.ok("{}")})
    let json = AiProvider.buildChatRequestJson(cfg, messages, [tool])
    @Expect(json.contains("\"model\":\"gpt-test\""))
    @Expect(!json.contains("\"roles\""))
    @Expect(json.contains("\"role\":\"system\""))
    @Expect(json.contains("\"role\":\"user\""))
    @Expect(json.contains("\"content\":\"sys\""))
    @Expect(json.contains("\"max_tokens\":256"))
    @Expect(json.contains("\"tools\""))
    @Expect(json.contains("\"name\":\"lanlu_search\""))
    @Expect(json.contains("\"parameters\":{\"type\":\"object\""))
}

@Test
func aiProviderBuildRequestJsonWithToolCallsTest() {
    let cfg = AiConfig.fromValues("true", "https://api.example.com/v1", "key", "gpt-test", "", "30", "256", "16")
    let messages = ArrayList<AiMessage>()
    let calls = ArrayList<AiToolCall>()
    calls.add(AiToolCall("call_1", "lanlu_search", "{\"query\":\"naruto\"}"))
    messages.add(AiMessage.assistantToolCalls(calls))
    messages.add(AiMessage.tool("call_1", "lanlu_search", "{\"total\":0}"))
    let json = AiProvider.buildChatRequestJson(cfg, messages, [])
    @Expect(json.contains("\"tool_calls\""))
    @Expect(json.contains("\"id\":\"call_1\""))
    @Expect(json.contains("\"arguments\":\"{\\\"query\\\":\\\"naruto\\\"}\""))
    @Expect(json.contains("\"role\":\"tool\""))
    @Expect(json.contains("\"tool_call_id\":\"call_1\""))
    @Expect(!json.contains("\"tools\""))
}

@Test
func aiProviderStreamRequestAndChunkParseTest() {
    let cfg = AiConfig.fromValues("true", "https://api.example.com/v1", "key", "gpt-test", "", "30", "256", "16")
    let messages = ArrayList<AiMessage>()
    messages.add(AiMessage.user("hi"))
    let streamJson = AiProvider.buildChatRequestJson(cfg, messages, [], stream: true)
    @Expect(streamJson.contains("\"stream\":true"), true)
    let normalJson = AiProvider.buildChatRequestJson(cfg, messages, [])
    @Expect(normalJson.contains("\"stream\""), false)

    let doneChunk = AiProvider.parseChatStreamChunk("[DONE]")
    @Expect(doneChunk.content, "")
    @Expect(doneChunk.error, "")

    let contentChunk = AiProvider.parseChatStreamChunk(
        "{\"choices\":[{\"index\":0,\"delta\":{\"content\":\"你\"}}]}"
    )
    @Expect(contentChunk.content, "你")
    @Expect(contentChunk.toolCalls.size, 0)
    @Expect(contentChunk.error, "")

    let toolChunk1 = AiProvider.parseChatStreamChunk(
        "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"function\":{\"name\":\"lanlu_search\",\"arguments\":\"{\\\"query\\\":\"}}]}}]}"
    )
    @Expect(toolChunk1.toolCalls.size, 1)
    @Expect(toolChunk1.toolCalls[0].index, 0)
    @Expect(toolChunk1.toolCalls[0].id, "call_1")
    @Expect(toolChunk1.toolCalls[0].name, "lanlu_search")
    @Expect(toolChunk1.toolCalls[0].argumentsFragment, "{\"query\":")
    let toolChunk2 = AiProvider.parseChatStreamChunk(
        "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"sea\"}}]}}]}"
    )
    @Expect(toolChunk2.toolCalls[0].argumentsFragment, "sea")

    let errorChunk = AiProvider.parseChatStreamChunk("{\"error\":{\"message\":\"quota exceeded\"}}")
    @Expect(errorChunk.error, "quota exceeded")
    @Expect(errorChunk.content, "")
}

@Test
func aiProviderUserAttachmentRequestJsonTest() {
    let dir = "./data/cache/ai_provider_attachment_test"
    if (exists(Path(dir))) {
        remove(Path(dir), recursive: true)
    }
    Directory.create(Path(dir), recursive: true)
    let filePath = dir + "/pixel.png"
    let f = File(Path(filePath), Write)
    try {
        f.write("abc".toArray())
    } finally {
        f.close()
    }

    let atts = ArrayList<AiAttachment>()
    atts.add(AiAttachment.media("image", "7-img", "/api/assistant/attachments/7-img", "pixel.png", "image/png", 3, filePath))
    let messages = ArrayList<AiMessage>()
    messages.add(AiMessage.userWithAttachments("看图", atts))

    let imageCfg = AiConfig.fromValues("true", "https://api.example.com/v1", "key", "gpt-test", "", "30", "256", "16", supportImageInput: "true")
    let json = AiProvider.buildChatRequestJson(imageCfg, messages, [])
    @Expect(json.contains("\"type\":\"image_url\""), true)
    @Expect(json.contains("data:image/png;base64,"), true)
    @Expect(json.contains("\"type\":\"text\""), true)
    @Expect(json.contains("看图"), true)
    @Expect(json.contains("localPath"), false)

    let textCfg = AiConfig.fromValues("true", "https://api.example.com/v1", "key", "gpt-test", "", "30", "256", "16", supportImageInput: "false")
    let json2 = AiProvider.buildChatRequestJson(textCfg, messages, [])
    @Expect(json2.contains("image_url"), false)
    @Expect(json2.contains("[用户附件] pixel.png"), true)
    @Expect(json2.contains("image/png"), true)
    @Expect(json2.contains(filePath), true)

    remove(Path(dir), recursive: true)
}

@Test
func aiProviderParseContentResponseTest() {
    let body = "{\"id\":\"x\",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"你好\"}}]}"
    let result = AiProvider.parseChatResponseJson(body)
    @Expect(result.ok, true)
    @Expect(result.content, "你好")
    @Expect(result.toolCalls.size, 0)
    @Expect(result.error, "")
}

@Test
func aiProviderParseToolCallResponseTest() {
    let body = "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":null," +
        "\"tool_calls\":[{\"id\":\"call_9\",\"type\":\"function\",\"function\":{" +
        "\"name\":\"lanlu_search\",\"arguments\":\"{\\\"query\\\":\\\"test\\\"}\"}}]}}]}"
    let result = AiProvider.parseChatResponseJson(body)
    @Expect(result.ok, true)
    @Expect(result.content, "")
    @Expect(result.toolCalls.size, 1)
    @Expect(result.toolCalls[0].id, "call_9")
    @Expect(result.toolCalls[0].name, "lanlu_search")
    @Expect(result.toolCalls[0].arguments, "{\"query\":\"test\"}")
}

@Test
func aiProviderParseErrorResponseTest() {
    let body = "{\"error\":{\"message\":\"invalid api key\",\"type\":\"auth_error\"}}"
    let result = AiProvider.parseChatResponseJson(body)
    @Expect(result.ok, false)
    @Expect(result.error, "invalid api key")
}

@Test
func aiProviderParseMalformedResponseTest() {
    let empty = AiProvider.parseChatResponseJson("   ")
    @Expect(empty.ok, false)
    @Expect(empty.error.contains("Empty response"), true)

    let notObject = AiProvider.parseChatResponseJson("[1,2,3]")
    @Expect(notObject.ok, false)

    let noChoices = AiProvider.parseChatResponseJson("{\"choices\":[]}")
    @Expect(noChoices.ok, false)
    @Expect(noChoices.error.contains("empty choices"), true)
}
