package lanlu.contexts.ai.application

import std.collection.ArrayList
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
