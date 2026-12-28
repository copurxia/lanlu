package lanlu.contexts.ai.domain

/**
 * 远程 MCP 协议纯函数测试：SSE 解析、JSON-RPC 解析、tools/list 与 tools/call 解析、
 * schema/confirm 处理、工具名清洗与 URL 解析。
 */
@Test
func mcpSseParserTest() {
    let parser = McpSseParser()
    let part1 = "event: endpoint\r\ndata: /messages?session=1\r\n\r\nevent: message\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,"
    let first = parser.feed(part1.toArray())
    @Expect(first.size, 1)
    @Expect(first[0].event, "endpoint")
    @Expect(first[0].data, "/messages?session=1")
    let second = parser.feed("\"result\":{\"tools\":[]}}\r\n\r\n".toArray())
    @Expect(second.size, 1)
    @Expect(second[0].event, "message")
    @Expect(second[0].data, "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"tools\":[]}}")

    let parser2 = McpSseParser()
    let multi = parser2.feed("data: line1\ndata: line2\n\n".toArray())
    @Expect(multi.size, 1)
    @Expect(multi[0].event, "message")
    @Expect(multi[0].data, "line1\nline2")

    let parser3 = McpSseParser()
    let tailFeed = parser3.feed("data: tail".toArray())
    @Expect(tailFeed.size, 0)
    let tail = parser3.finish()
    @Expect(tail.size, 1)
    @Expect(tail[0].data, "tail")

    let parser4 = McpSseParser()
    let ignored = parser4.feed(": comment\n\nevent: message\ndata: {}\n\n".toArray())
    @Expect(ignored.size, 1)
    @Expect(ignored[0].event, "message")
    @Expect(ignored[0].data, "{}")
}

@Test
func mcpRpcResponseParseTest() {
    let ok = AiMcpProtocol.parseRpcResponse("{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"ok\":true}}", 3)
    @Expect(ok.valid, true)
    @Expect(ok.idMatched, true)
    @Expect(ok.hasResult, true)
    @Expect(ok.resultJson.contains("\"ok\":true"), true)
    @Expect(ok.errorMessage, "")

    let mismatch = AiMcpProtocol.parseRpcResponse("{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{}}", 4)
    @Expect(mismatch.valid, true)
    @Expect(mismatch.idMatched, false)

    let failed = AiMcpProtocol.parseRpcResponse(
        "{\"jsonrpc\":\"2.0\",\"id\":3,\"error\":{\"code\":-32601,\"message\":\"Method not found\"}}",
        3
    )
    @Expect(failed.valid, true)
    @Expect(failed.idMatched, true)
    @Expect(failed.hasResult, false)
    @Expect(failed.errorMessage.contains("Method not found"), true)
    @Expect(failed.errorMessage.contains("-32601"), true)

    let stringId = AiMcpProtocol.parseRpcResponse("{\"jsonrpc\":\"2.0\",\"id\":\"5\",\"result\":{\"x\":1}}", 5)
    @Expect(stringId.idMatched, true)
    @Expect(stringId.hasResult, true)

    let invalid = AiMcpProtocol.parseRpcResponse("not json", 1)
    @Expect(invalid.valid, false)
    @Expect(invalid.errorMessage.contains("Invalid"), true)

    let empty = AiMcpProtocol.parseRpcResponse("", 1)
    @Expect(empty.valid, false)
}

@Test
func mcpToolsListParseTest() {
    let listJson = "{\"tools\":[{\"name\":\"search_docs\",\"title\":\"Search Docs\",\"description\":\"search\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"q\":{\"type\":\"string\"}}},\"annotations\":{\"readOnlyHint\":true}},{\"name\":\"write_note\",\"description\":\"write\",\"annotations\":{\"destructiveHint\":true}}],\"nextCursor\":\"page-2\"}"
    let page = AiMcpProtocol.parseToolsList(listJson)
    @Expect(page.tools.size, 2)
    @Expect(page.tools[0].name, "search_docs")
    @Expect(page.tools[0].title, "Search Docs")
    @Expect(page.tools[0].description, "search")
    @Expect(page.tools[0].readOnly, true)
    @Expect(page.tools[0].destructive, false)
    @Expect(page.tools[1].name, "write_note")
    @Expect(page.tools[1].readOnly, false)
    @Expect(page.tools[1].destructive, true)
    @Expect(page.nextCursor, "page-2")

    let emptyPage = AiMcpProtocol.parseToolsList("{\"tools\":[]}")
    @Expect(emptyPage.tools.size, 0)
    @Expect(emptyPage.nextCursor, "")
}

@Test
func mcpToolCallResultParseTest() {
    let ok = AiMcpProtocol.parseToolCallResult("{\"content\":[{\"type\":\"text\",\"text\":\"hello\"}],\"isError\":false}")
    @Expect(ok.text, "hello")
    @Expect(ok.isError, false)

    let image = AiMcpProtocol.parseToolCallResult(
        "{\"content\":[{\"type\":\"image\",\"mimeType\":\"image/png\",\"data\":\"AAAA\"}],\"isError\":true}"
    )
    @Expect(image.isError, true)
    @Expect(image.text.contains("图片内容"), true)
    @Expect(image.text.contains("image/png"), true)

    let link = AiMcpProtocol.parseToolCallResult(
        "{\"content\":[{\"type\":\"resource_link\",\"name\":\"Doc\",\"uri\":\"https://x/y\"}]}"
    )
    @Expect(link.text.contains("资源链接"), true)
    @Expect(link.text.contains("https://x/y"), true)

    let structured = AiMcpProtocol.parseToolCallResult("{\"structuredContent\":{\"answer\":42},\"isError\":false}")
    @Expect(structured.text.contains("\"answer\":42"), true)

    let emptyError = AiMcpProtocol.parseToolCallResult("{\"content\":[],\"isError\":true}")
    @Expect(emptyError.isError, true)
    @Expect(emptyError.text.size > 0, true)

    let resource = AiMcpProtocol.parseToolCallResult(
        "{\"content\":[{\"type\":\"resource\",\"resource\":{\"uri\":\"file:///a.txt\",\"mimeType\":\"text/plain\",\"text\":\"resource body\"}}]}"
    )
    @Expect(resource.text, "resource body")
}

@Test
func mcpInputSchemaNormalizeTest() {
    let schema = AiMcpProtocol.normalizeInputSchema(
        "{\"type\":\"object\",\"properties\":{\"q\":{\"type\":\"string\"}},\"required\":[\"q\"]}",
        true
    )
    @Expect(schema.contains("\"type\":\"object\""), true)
    @Expect(schema.contains("\"confirm\""), true)
    @Expect(schema.contains("\"required\":[\"q\",\"confirm\"]"), true)
    @Expect(schema.contains("\"q\":{\"type\":\"string\"}"), true)

    let readOnly = AiMcpProtocol.normalizeInputSchema(
        "{\"type\":\"object\",\"properties\":{\"q\":{\"type\":\"string\"}}}",
        false
    )
    @Expect(readOnly.contains("\"properties\":{\"q\":{\"type\":\"string\"}}"), true)
    @Expect(readOnly.contains("\"confirm\""), false)

    let invalid = AiMcpProtocol.normalizeInputSchema("not-json", true)
    @Expect(invalid.contains("\"type\":\"object\""), true)
    @Expect(invalid.contains("\"confirm\""), true)
    @Expect(invalid.contains("\"required\":[\"confirm\"]"), true)

    let existing = AiMcpProtocol.normalizeInputSchema(
        "{\"type\":\"object\",\"properties\":{\"q\":{\"type\":\"string\"},\"confirm\":{\"type\":\"boolean\"}},\"required\":[\"confirm\"]}",
        true
    )
    @Expect(existing.contains("\"properties\":{\"q\":{\"type\":\"string\"},\"confirm\":{\"type\":\"boolean\"}}"), true)
    @Expect(existing.contains("\"required\":[\"confirm\"]"), true)
}

@Test
func mcpPrepareToolArgumentsTest() {
    let req = AiMcpProtocol.prepareToolArguments("{\"q\":\"hello\",\"confirm\":true}", true)
    @Expect(req.ok, true)
    @Expect(req.argumentsJson.contains("\"q\":\"hello\""), true)
    @Expect(req.argumentsJson.contains("\"confirm\""), false)

    let missing = AiMcpProtocol.prepareToolArguments("{\"q\":\"hello\"}", true)
    @Expect(missing.ok, false)
    @Expect(missing.error.contains("confirm=true"), true)

    let readOnly = AiMcpProtocol.prepareToolArguments("{}", false)
    @Expect(readOnly.ok, true)
    @Expect(readOnly.argumentsJson, "{}")

    let empty = AiMcpProtocol.prepareToolArguments("", false)
    @Expect(empty.ok, true)
    @Expect(empty.argumentsJson, "{}")

    let invalid = AiMcpProtocol.prepareToolArguments("[]", false)
    @Expect(invalid.ok, false)
}

@Test
func mcpToolNameAndUrlTest() {
    @Expect(AiMcpProtocol.sanitizeToolName("search docs/tool"), "mcp__search_docs_tool")
    @Expect(AiMcpProtocol.sanitizeToolName(""), "mcp__tool")
    @Expect(AiMcpProtocol.sanitizeToolName("已存在"), "mcp___")
    let longName = AiMcpProtocol.sanitizeToolName(
        "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz"
    )
    @Expect(longName.size, 64)
    let dedup = AiMcpProtocol.withToolNameSuffix(longName, 12)
    @Expect(dedup.size <= 64, true)
    @Expect(dedup.endsWith("_12"), true)

    @Expect(
        AiMcpProtocol.resolveEndpointUrl("http://127.0.0.1:9000/sse", "/messages?sessionId=abc"),
        "http://127.0.0.1:9000/messages?sessionId=abc"
    )
    @Expect(
        AiMcpProtocol.resolveEndpointUrl("https://example.com/api/sse", "messages"),
        "https://example.com/api/messages"
    )
    @Expect(
        AiMcpProtocol.resolveEndpointUrl("https://example.com/sse", "https://other.example/mcp"),
        "https://other.example/mcp"
    )
    @Expect(AiMcpProtocol.resolveEndpointUrl("https://example.com/sse", ""), "https://example.com/sse")
    @Expect(AiMcpProtocol.isLegacySseUrl("https://example.com/sse"), true)
    @Expect(AiMcpProtocol.isLegacySseUrl("https://example.com/sse?x=1"), true)
    @Expect(AiMcpProtocol.isLegacySseUrl("https://example.com/mcp"), false)
}

@Test
func mcpJsonBuildersAndDescriptionTest() {
    let callParams = AiMcpProtocol.buildToolCallParamsJson("search_docs", "{\"q\":\"x\"}")
    @Expect(callParams.contains("\"name\":\"search_docs\""), true)
    @Expect(callParams.contains("\"arguments\":{\"q\":\"x\"}"), true)

    let requestJson = AiMcpProtocol.buildRpcRequestJson(7, "tools/list", "{}")
    @Expect(requestJson.contains("\"id\":7"), true)
    @Expect(requestJson.contains("\"method\":\"tools/list\""), true)
    @Expect(requestJson.contains("\"jsonrpc\":\"2.0\""), true)

    let notificationJson = AiMcpProtocol.buildRpcNotificationJson("notifications/initialized", "{}")
    @Expect(notificationJson.contains("\"id\""), false)
    @Expect(notificationJson.contains("notifications/initialized"), true)

    @Expect(AiMcpProtocol.buildToolsListParamsJson("cursor-a").contains("\"cursor\":\"cursor-a\""), true)
    @Expect(AiMcpProtocol.buildToolsListParamsJson(""), "{}")

    @Expect(AiMcpProtocol.parseInitializeProtocolVersion("{\"protocolVersion\":\"2024-11-05\"}"), "2024-11-05")
    @Expect(AiMcpProtocol.parseInitializeProtocolVersion("{}"), "2025-03-26")
    @Expect(AiMcpProtocol.buildInitializeParamsJson().contains("lanlu"), true)

    let readTool = McpRemoteTool("search_docs", "Search", "find docs", "{}", true, false)
    let readDesc = AiMcpProtocol.buildToolDescription(readTool)
    @Expect(readDesc.contains("远程 MCP"), true)
    @Expect(readDesc.contains("只读"), true)
    @Expect(readDesc.contains("search_docs"), true)
    @Expect(readDesc.contains("不可信"), true)

    let writeTool = McpRemoteTool("delete_doc", "", "delete", "{}", false, true)
    let writeDesc = AiMcpProtocol.buildToolDescription(writeTool)
    @Expect(writeDesc.contains("需确认"), true)
    @Expect(writeDesc.contains("破坏性"), true)
    @Expect(writeDesc.contains("confirm=true"), true)
}

@Test
func mcpTruncateTextTest() {
    @Expect(AiMcpProtocol.truncateText("abc", 5), "abc")
    let cut = AiMcpProtocol.truncateText("abcdefghij", 3)
    @Expect(cut.startsWith("abc"), true)
    @Expect(cut.contains("truncated"), true)
    @Expect(AiMcpProtocol.truncateText("abc", 0), "")
}
