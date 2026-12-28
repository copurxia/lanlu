package lanlu.contexts.ai.application

import std.collection.*
import std.io.InputStream
import std.sync.*
import std.time.*
import stdx.log.*
import qwest.{Client, ClientBuilder, RequestBuilder, Response}
import lanlu.contexts.ai.domain.*
import lanlu.shared.utils.*

private class McpFetchResult {
    let ok: Bool
    let tools: ArrayList<McpRemoteTool>
    let error: String
    let fallback: Bool

    init(ok: Bool, tools: ArrayList<McpRemoteTool>, error: String, fallback: Bool) {
        this.ok = ok
        this.tools = tools
        this.error = error
        this.fallback = fallback
    }
}

private class McpCallResult {
    let ok: Bool
    let text: String
    let isError: Bool
    let error: String
    let fallback: Bool

    init(ok: Bool, text: String, isError: Bool, error: String, fallback: Bool) {
        this.ok = ok
        this.text = text
        this.isError = isError
        this.error = error
        this.fallback = fallback
    }
}

public class McpRpcCallResult {
    let ok: Bool
    let resultJson: String
    let error: String
    let fallback: Bool

    init(ok: Bool, resultJson: String, error: String, fallback: Bool) {
        this.ok = ok
        this.resultJson = resultJson
        this.error = error
        this.fallback = fallback
    }
}

private class McpCachedTools {
    let ok: Bool
    let tools: ArrayList<McpRemoteTool>
    let error: String
    let fallback: Bool
    let expiresAtMs: Int64

    init(ok: Bool, tools: ArrayList<McpRemoteTool>, error: String, fallback: Bool, expiresAtMs: Int64) {
        this.ok = ok
        this.tools = tools
        this.error = error
        this.fallback = fallback
        this.expiresAtMs = expiresAtMs
    }
}

/**
 * 远程 MCP 客户端：按系统设置连接管理员配置的外部 MCP 服务器（单服务器），
 * 支持 Streamable HTTP（2025-03-26）与 legacy HTTP+SSE 自动识别/回退。
 *
 * 工具暴露为 mcp__<sanitized>，归入令牌权限 mcp；非只读工具在 schema 注入 confirm，
 * 执行前强制要求 confirm=true 并剥离 confirm 后再转发。远程返回内容视为不可信数据。
 */
public class AiMcpClient {
    private static let cacheSuccessTtlMs: Int64 = 60000
    private static let cacheFailureTtlMs: Int64 = 15000
    private static let cacheMutex: Mutex = Mutex()
    private static var cache: HashMap<String, McpCachedTools> = HashMap<String, McpCachedTools>()

    public static func clearCache(): Unit {
        synchronized(cacheMutex) {
            cache = HashMap<String, McpCachedTools>()
        }
    }

    public static func attachTools(registry: AiToolRegistry, cfg: AiConfig, includeWrites: Bool): Unit {
        if (!cfg.hasRemoteMcp()) {
            return
        }
        let fetched = fetchToolsCached(cfg)
        if (!fetched.ok) {
            getLogger("ai_mcp_client").warn("远程 MCP 工具获取失败", ("error", fetched.error))
            return
        }
        let used = HashSet<String>()
        for (tool in fetched.tools) {
            if (!includeWrites && !tool.readOnly) {
                continue
            }
            let requiresConfirm = !tool.readOnly
            let base = AiMcpProtocol.sanitizeToolName(tool.name)
            var candidate = base
            var suffix: Int64 = 2
            while (used.contains(candidate) || registry.get(candidate).isSome()) {
                candidate = AiMcpProtocol.withToolNameSuffix(base, suffix)
                suffix += 1
                if (suffix > 1000) {
                    break
                }
            }
            if (used.contains(candidate) || registry.get(candidate).isSome()) {
                continue
            }
            used.add(candidate)
            let schema = AiMcpProtocol.normalizeInputSchema(tool.inputSchema, requiresConfirm)
            let description = AiMcpProtocol.buildToolDescription(tool)
            let remoteName = tool.name
            registry.register(
                AiToolSpec(
                    candidate,
                    description,
                    schema,
                    {
                        argumentsJson, _ => executeRemoteTool(cfg, remoteName, requiresConfirm, argumentsJson)
                    }
                )
            )
        }
    }

    private static func executeRemoteTool(
        cfg: AiConfig,
        remoteName: String,
        requiresConfirm: Bool,
        argumentsJson: String
    ): AiToolResult {
        let prepared = AiMcpProtocol.prepareToolArguments(argumentsJson, requiresConfirm)
        if (!prepared.ok) {
            return AiToolResult.error(prepared.error)
        }
        let called = callRemoteToolWithFallback(cfg, remoteName, prepared.argumentsJson)
        if (!called.ok) {
            return AiToolResult.error("远程 MCP 调用失败：" + called.error)
        }
        if (called.isError) {
            return AiToolResult.error("远程 MCP 工具返回错误：" + called.text)
        }
        AiToolResult.ok(called.text)
    }

    private static func buildClient(cfg: AiConfig): Client {
        let timeout = Duration.second * cfg.mcpTimeoutSeconds
        ClientBuilder()
            .connectTimeout(timeout)
            .readTimeout(timeout)
            .writeTimeout(timeout)
            .poolMaxIdlePerHost(2)
            .bodyLimit(4 * 1024 * 1024)
            .build()
    }

    static func shouldFallbackStatus(status: UInt16): Bool {
        status == 400 || status == 404 || status == 405 || status == 406 || status == 415 || status == 501
    }

    static func safeResponseText(resp: Response, maxRunes: Int64): String {
        var text = ""
        var failed = false
        try {
            text = resp.text()
        } catch (_: Exception) {
            failed = true
        }
        if (failed) {
            resp.close()
            return ""
        }
        AiMcpProtocol.truncateText(text, maxRunes)
    }

    private static func matchSseRpcEvent(ev: McpSseEvent, expectedId: Int64): ?McpRpcResponse {
        let parsed = AiMcpProtocol.parseRpcResponse(ev.data, expectedId)
        if (parsed.valid && parsed.idMatched) {
            return Some(parsed)
        }
        None
    }

    private static func resultFromMatched(matched: ?McpRpcResponse): McpRpcCallResult {
        match (matched) {
            case Some(r) =>
                if (r.hasResult) {
                    return McpRpcCallResult(true, r.resultJson, "", false)
                }
                if (r.errorMessage.size > 0) {
                    return McpRpcCallResult(false, "", r.errorMessage, false)
                }
                return McpRpcCallResult(false, "", "MCP JSON-RPC response missing result", false)
            case None => return McpRpcCallResult(false, "", "MCP response missing", false)
        }
    }

    static func consumeRpcResponse(resp: Response, expectedId: Int64): McpRpcCallResult {
        let contentType = (resp.header("Content-Type") ?? "").toAsciiLower()
        if (contentType.contains("text/event-stream")) {
            let buf = Array<Byte>(4096, repeat: 0u8)
            let parser = McpSseParser()
            var found = false
            var matched: ?McpRpcResponse = None
            var streamError = ""
            try {
                let stream = resp.stream()
                while (!found) {
                    let n = stream.read(buf)
                    if (n <= 0) {
                        break
                    }
                    let events = parser.feed(buf[0..n])
                    for (ev in events) {
                        if (!found) {
                            match (matchSseRpcEvent(ev, expectedId)) {
                                case Some(r) =>
                                    matched = Some(r)
                                    found = true
                                case None => ()
                            }
                        }
                    }
                }
                if (!found) {
                    let tail = parser.finish()
                    for (ev in tail) {
                        if (!found) {
                            match (matchSseRpcEvent(ev, expectedId)) {
                                case Some(r) =>
                                    matched = Some(r)
                                    found = true
                                case None => ()
                            }
                        }
                    }
                }
            } catch (e: Exception) {
                streamError = e.message
            }
            resp.close()
            if (found) {
                return resultFromMatched(matched)
            }
            if (streamError.size > 0) {
                return McpRpcCallResult(false, "", "MCP SSE read failed: " + streamError, false)
            }
            return McpRpcCallResult(false, "", "MCP SSE stream ended without matching response", false)
        }
        var body = ""
        var readError = ""
        try {
            body = resp.text()
        } catch (e: Exception) {
            readError = e.message
        }
        resp.close()
        if (readError.size > 0) {
            return McpRpcCallResult(false, "", "MCP response read failed: " + readError, false)
        }
        let parsed = AiMcpProtocol.parseRpcResponse(body, expectedId)
        if (!parsed.valid) {
            return McpRpcCallResult(false, "", parsed.errorMessage, false)
        }
        if (!parsed.idMatched) {
            return McpRpcCallResult(false, "", "MCP JSON-RPC response id mismatch", false)
        }
        if (parsed.hasResult) {
            return McpRpcCallResult(true, parsed.resultJson, "", false)
        }
        if (parsed.errorMessage.size > 0) {
            return McpRpcCallResult(false, "", parsed.errorMessage, false)
        }
        McpRpcCallResult(false, "", "MCP JSON-RPC response missing result", false)
    }

    private static func combineErrors(a: String, b: String): String {
        if (a.size == 0) {
            return b
        }
        if (b.size == 0) {
            return a
        }
        a + "; " + b
    }

    private static func fetchToolsCached(cfg: AiConfig): McpFetchResult {
        let key = cfg.mcpUrl + "|" + cfg.mcpTimeoutSeconds.toString() + "|" + cfg.mcpToken
        let now = DateTime.now().toUnixTimeStamp().toMilliseconds()
        var cached: ?McpCachedTools = None
        synchronized(cacheMutex) {
            match (cache.get(key)) {
                case Some(entry) =>
                    if (now < entry.expiresAtMs) {
                        cached = Some(entry)
                    } else {
                        let _ = cache.remove(key)
                    }
                case None => ()
            }
        }
        match (cached) {
            case Some(entry) =>
                if (entry.ok) {
                    return McpFetchResult(true, entry.tools, "", false)
                }
                return McpFetchResult(false, ArrayList<McpRemoteTool>(), entry.error, entry.fallback)
            case None => ()
        }
        let fetched = fetchToolsNetwork(cfg)
        let ttl = if (fetched.ok) {
            cacheSuccessTtlMs
        } else {
            cacheFailureTtlMs
        }
        let expiresAt = DateTime.now().toUnixTimeStamp().toMilliseconds() + ttl
        synchronized(cacheMutex) {
            cache[key] = McpCachedTools(fetched.ok, fetched.tools, fetched.error, fetched.fallback, expiresAt)
        }
        fetched
    }

    private static func fetchToolsNetwork(cfg: AiConfig): McpFetchResult {
        let preferLegacy = AiMcpProtocol.isLegacySseUrl(cfg.mcpUrl)
        if (preferLegacy) {
            let legacy = fetchToolsViaLegacy(cfg)
            if (legacy.ok) {
                return legacy
            }
            if (legacy.fallback) {
                let streamable = fetchToolsViaStreamable(cfg)
                if (streamable.ok) {
                    return streamable
                }
                return McpFetchResult(false, ArrayList<McpRemoteTool>(), combineErrors(legacy.error, streamable.error), false)
            }
            return legacy
        }
        let streamable = fetchToolsViaStreamable(cfg)
        if (streamable.ok) {
            return streamable
        }
        if (streamable.fallback) {
            let legacy = fetchToolsViaLegacy(cfg)
            if (legacy.ok) {
                return legacy
            }
            return McpFetchResult(false, ArrayList<McpRemoteTool>(), combineErrors(streamable.error, legacy.error), false)
        }
        streamable
    }

    private static func fetchToolsViaStreamable(cfg: AiConfig): McpFetchResult {
        let client = buildClient(cfg)
        var result = McpFetchResult(false, ArrayList<McpRemoteTool>(), "MCP request failed", false)
        try {
            let session = McpStreamableSession(cfg, client, cfg.mcpUrl)
            let initResult = session.initialize()
            if (!initResult.ok) {
                result = McpFetchResult(false, ArrayList<McpRemoteTool>(), initResult.error, initResult.fallback)
            } else {
                let all = ArrayList<McpRemoteTool>()
                var cursor = ""
                let seenCursors = HashSet<String>()
                var pageCount: Int64 = 0
                var failed = false
                var failError = ""
                var failFallback = false
                while (pageCount < 5 && all.size < 100) {
                    let res = session.request("tools/list", AiMcpProtocol.buildToolsListParamsJson(cursor))
                    if (!res.ok) {
                        failed = true
                        failError = res.error
                        failFallback = res.fallback
                        break
                    }
                    let page = AiMcpProtocol.parseToolsList(res.resultJson)
                    for (t in page.tools) {
                        if (all.size < 100) {
                            all.add(t)
                        }
                    }
                    let next = page.nextCursor.trimAscii()
                    if (next.size == 0 || next == cursor || seenCursors.contains(next)) {
                        break
                    }
                    seenCursors.add(next)
                    cursor = next
                    pageCount += 1
                }
                if (failed) {
                    result = McpFetchResult(false, ArrayList<McpRemoteTool>(), failError, failFallback)
                } else {
                    result = McpFetchResult(true, all, "", false)
                }
            }
        } catch (e: Exception) {
            result = McpFetchResult(false, ArrayList<McpRemoteTool>(), "MCP request failed: " + e.message, false)
        }
        client.close()
        result
    }

    private static func fetchToolsViaLegacy(cfg: AiConfig): McpFetchResult {
        let client = buildClient(cfg)
        var result = McpFetchResult(false, ArrayList<McpRemoteTool>(), "MCP request failed", false)
        var session: ?McpLegacySession = None
        try {
            let s = McpLegacySession(cfg, client, cfg.mcpUrl)
            session = Some(s)
            let initResult = s.initialize()
            if (!initResult.ok) {
                result = McpFetchResult(false, ArrayList<McpRemoteTool>(), initResult.error, initResult.fallback)
            } else {
                let all = ArrayList<McpRemoteTool>()
                var cursor = ""
                let seenCursors = HashSet<String>()
                var pageCount: Int64 = 0
                var failed = false
                var failError = ""
                var failFallback = false
                while (pageCount < 5 && all.size < 100) {
                    let res = s.request("tools/list", AiMcpProtocol.buildToolsListParamsJson(cursor))
                    if (!res.ok) {
                        failed = true
                        failError = res.error
                        failFallback = res.fallback
                        break
                    }
                    let page = AiMcpProtocol.parseToolsList(res.resultJson)
                    for (t in page.tools) {
                        if (all.size < 100) {
                            all.add(t)
                        }
                    }
                    let next = page.nextCursor.trimAscii()
                    if (next.size == 0 || next == cursor || seenCursors.contains(next)) {
                        break
                    }
                    seenCursors.add(next)
                    cursor = next
                    pageCount += 1
                }
                if (failed) {
                    result = McpFetchResult(false, ArrayList<McpRemoteTool>(), failError, failFallback)
                } else {
                    result = McpFetchResult(true, all, "", false)
                }
            }
        } catch (e: Exception) {
            result = McpFetchResult(false, ArrayList<McpRemoteTool>(), "MCP request failed: " + e.message, false)
        }
        match (session) {
            case Some(s) => s.close()
            case None => ()
        }
        client.close()
        result
    }

    private static func callRemoteToolWithFallback(cfg: AiConfig, remoteName: String, argsJson: String): McpCallResult {
        let preferLegacy = AiMcpProtocol.isLegacySseUrl(cfg.mcpUrl)
        if (preferLegacy) {
            let legacy = callViaLegacy(cfg, remoteName, argsJson)
            if (legacy.ok || legacy.isError) {
                return legacy
            }
            if (legacy.fallback) {
                let streamable = callViaStreamable(cfg, remoteName, argsJson)
                if (streamable.ok || streamable.isError) {
                    return streamable
                }
                return McpCallResult(false, "", false, combineErrors(legacy.error, streamable.error), false)
            }
            return legacy
        }
        let streamable = callViaStreamable(cfg, remoteName, argsJson)
        if (streamable.ok || streamable.isError) {
            return streamable
        }
        if (streamable.fallback) {
            let legacy = callViaLegacy(cfg, remoteName, argsJson)
            if (legacy.ok || legacy.isError) {
                return legacy
            }
            return McpCallResult(false, "", false, combineErrors(streamable.error, legacy.error), false)
        }
        streamable
    }

    private static func callViaStreamable(cfg: AiConfig, remoteName: String, argsJson: String): McpCallResult {
        let client = buildClient(cfg)
        var result = McpCallResult(false, "", false, "MCP call failed", false)
        try {
            let session = McpStreamableSession(cfg, client, cfg.mcpUrl)
            let initResult = session.initialize()
            if (!initResult.ok) {
                result = McpCallResult(false, "", false, initResult.error, initResult.fallback)
            } else {
                let params = AiMcpProtocol.buildToolCallParamsJson(remoteName, argsJson)
                let callRes = session.request("tools/call", params)
                if (!callRes.ok) {
                    result = McpCallResult(false, "", false, callRes.error, callRes.fallback)
                } else {
                    let output = AiMcpProtocol.parseToolCallResult(callRes.resultJson)
                    result = McpCallResult(true, output.text, output.isError, "", false)
                }
            }
        } catch (e: Exception) {
            result = McpCallResult(false, "", false, "MCP call failed: " + e.message, false)
        }
        client.close()
        result
    }

    private static func callViaLegacy(cfg: AiConfig, remoteName: String, argsJson: String): McpCallResult {
        let client = buildClient(cfg)
        var result = McpCallResult(false, "", false, "MCP call failed", false)
        var session: ?McpLegacySession = None
        try {
            let s = McpLegacySession(cfg, client, cfg.mcpUrl)
            session = Some(s)
            let initResult = s.initialize()
            if (!initResult.ok) {
                result = McpCallResult(false, "", false, initResult.error, initResult.fallback)
            } else {
                let params = AiMcpProtocol.buildToolCallParamsJson(remoteName, argsJson)
                let callRes = s.request("tools/call", params)
                if (!callRes.ok) {
                    result = McpCallResult(false, "", false, callRes.error, callRes.fallback)
                } else {
                    let output = AiMcpProtocol.parseToolCallResult(callRes.resultJson)
                    result = McpCallResult(true, output.text, output.isError, "", false)
                }
            }
        } catch (e: Exception) {
            result = McpCallResult(false, "", false, "MCP call failed: " + e.message, false)
        }
        match (session) {
            case Some(s) => s.close()
            case None => ()
        }
        client.close()
        result
    }
}

/**
 * Streamable HTTP 会话：initialize → notifications/initialized → 业务请求。
 */
private class McpStreamableSession {
    private let cfg: AiConfig
    private let client: Client
    private let url: String
    private var sessionId: String = ""
    private var protocolVersion: String = ""
    private var nextId: Int64 = 0

    init(cfg: AiConfig, client: Client, url: String) {
        this.cfg = cfg
        this.client = client
        this.url = url
    }

    private func nextRequestId(): Int64 {
        this.nextId += 1
        this.nextId
    }

    private func applyHeaders(builder: RequestBuilder): Unit {
        builder.header("Content-Type", "application/json")
        builder.header("Accept", "application/json, text/event-stream")
        if (this.cfg.mcpToken.size > 0) {
            builder.header("Authorization", "Bearer " + this.cfg.mcpToken)
        }
        if (this.sessionId.size > 0) {
            builder.header("Mcp-Session-Id", this.sessionId)
        }
        if (this.protocolVersion.size > 0) {
            builder.header("MCP-Protocol-Version", this.protocolVersion)
        }
    }

    private func postRaw(payloadJson: String): Response {
        let timeout = Duration.second * this.cfg.mcpTimeoutSeconds
        let builder = this.client.post(this.url)
        this.applyHeaders(builder)
        builder.body(payloadJson).timeout(timeout).send()
    }

    private func postRpc(id: Int64, payloadJson: String): McpRpcCallResult {
        var response: ?Response = None
        try {
            let resp = this.postRaw(payloadJson)
            response = Some(resp)
            let status = resp.status
            if (!resp.isSuccess()) {
                let detail = AiMcpClient.safeResponseText(resp, 500)
                resp.close()
                response = None
                return McpRpcCallResult(false, "", "MCP HTTP " + status.toString() + ": " + detail, AiMcpClient.shouldFallbackStatus(status))
            }
            let sid = resp.header("Mcp-Session-Id") ?? ""
            if (sid.size > 0) {
                this.sessionId = sid
            }
            let result = AiMcpClient.consumeRpcResponse(resp, id)
            if (!result.ok) {
                return McpRpcCallResult(false, "", result.error, result.fallback)
            }
            return McpRpcCallResult(true, result.resultJson, "", false)
        } catch (e: Exception) {
            match (response) {
                case Some(r) => r.close()
                case None => ()
            }
            return McpRpcCallResult(false, "", "MCP request failed: " + e.message, false)
        }
    }

    private func postNotification(payloadJson: String): McpRpcCallResult {
        var response: ?Response = None
        try {
            let resp = this.postRaw(payloadJson)
            response = Some(resp)
            let status = resp.status
            if (!resp.isSuccess()) {
                let detail = AiMcpClient.safeResponseText(resp, 300)
                resp.close()
                response = None
                return McpRpcCallResult(false, "", "MCP notification HTTP " + status.toString() + ": " + detail, AiMcpClient.shouldFallbackStatus(status))
            }
            let _ = AiMcpClient.safeResponseText(resp, 300)
            resp.close()
            return McpRpcCallResult(true, "", "", false)
        } catch (e: Exception) {
            match (response) {
                case Some(r) => r.close()
                case None => ()
            }
            return McpRpcCallResult(false, "", "MCP notification failed: " + e.message, false)
        }
    }

    func initialize(): McpRpcCallResult {
        let id = this.nextRequestId()
        let params = AiMcpProtocol.buildInitializeParamsJson()
        let payload = AiMcpProtocol.buildRpcRequestJson(id, "initialize", params)
        let initRes = this.postRpc(id, payload)
        if (!initRes.ok) {
            return initRes
        }
        this.protocolVersion = AiMcpProtocol.parseInitializeProtocolVersion(initRes.resultJson)
        let notify = AiMcpProtocol.buildRpcNotificationJson("notifications/initialized", "{}")
        let notifyRes = this.postNotification(notify)
        if (!notifyRes.ok) {
            return notifyRes
        }
        McpRpcCallResult(true, initRes.resultJson, "", false)
    }

    func request(method: String, paramsJson: String): McpRpcCallResult {
        let id = this.nextRequestId()
        let payload = AiMcpProtocol.buildRpcRequestJson(id, method, paramsJson)
        this.postRpc(id, payload)
    }
}

/**
 * Legacy HTTP+SSE 会话：GET SSE 获取 endpoint 事件，POST JSON-RPC 到 endpoint，
 * 响应通过同一 SSE 流返回。
 */
private class McpLegacySession {
    private let cfg: AiConfig
    private let client: Client
    private let sseUrl: String
    private var endpointUrl: String = ""
    private var sseResp: ?Response = None
    private var sseStream: ?InputStream = None
    private let parser: McpSseParser = McpSseParser()
    private var pendingEvents: ArrayList<McpSseEvent> = ArrayList<McpSseEvent>()
    private var pendingIndex: Int64 = 0
    private let readBuf: Array<Byte> = Array<Byte>(4096, repeat: 0u8)
    private var streamEnded: Bool = false
    private var readError: String = ""
    private var nextId: Int64 = 0

    init(cfg: AiConfig, client: Client, sseUrl: String) {
        this.cfg = cfg
        this.client = client
        this.sseUrl = sseUrl
    }

    private func nextRequestId(): Int64 {
        this.nextId += 1
        this.nextId
    }

    private func nextEvent(): ?McpSseEvent {
        var result: ?McpSseEvent = None
        while (true) {
            if (this.pendingIndex < this.pendingEvents.size) {
                result = Some(this.pendingEvents[this.pendingIndex])
                this.pendingIndex += 1
                break
            }
            if (this.streamEnded) {
                break
            }
            var n: Int64 = 0
            var chunkError = ""
            match (this.sseStream) {
                case Some(s) =>
                    try {
                        n = s.read(this.readBuf)
                    } catch (e: Exception) {
                        chunkError = e.message
                    }
                case None => this.streamEnded = true
            }
            if (chunkError.size > 0) {
                this.readError = chunkError
                this.streamEnded = true
                break
            }
            if (this.streamEnded) {
                break
            }
            if (n <= 0) {
                this.streamEnded = true
                let tail = this.parser.finish()
                for (ev in tail) {
                    this.pendingEvents.add(ev)
                }
                continue
            }
            let events = this.parser.feed(this.readBuf[0..n])
            for (ev in events) {
                this.pendingEvents.add(ev)
            }
        }
        result
    }

    private func openConnection(): McpRpcCallResult {
        let timeout = Duration.second * this.cfg.mcpTimeoutSeconds
        var response: ?Response = None
        try {
            let builder = this.client.get(this.sseUrl)
            builder.header("Accept", "text/event-stream")
            if (this.cfg.mcpToken.size > 0) {
                builder.header("Authorization", "Bearer " + this.cfg.mcpToken)
            }
            let resp = builder.timeout(timeout).send()
            response = Some(resp)
            let status = resp.status
            if (!resp.isSuccess()) {
                let detail = AiMcpClient.safeResponseText(resp, 500)
                resp.close()
                response = None
                return McpRpcCallResult(false, "", "MCP SSE HTTP " + status.toString() + ": " + detail, AiMcpClient.shouldFallbackStatus(status))
            }
            this.sseResp = Some(resp)
            this.sseStream = Some(resp.stream())
        } catch (e: Exception) {
            match (response) {
                case Some(r) => r.close()
                case None => ()
            }
            return McpRpcCallResult(false, "", "MCP SSE connect failed: " + e.message, false)
        }
        var done = false
        var result = McpRpcCallResult(false, "", "MCP SSE stream closed before endpoint event", false)
        while (!done) {
            match (this.nextEvent()) {
                case Some(ev) =>
                    if (ev.event == "endpoint") {
                        if (ev.data.trimAscii().size == 0) {
                            result = McpRpcCallResult(false, "", "MCP SSE endpoint event is empty", false)
                        } else {
                            this.endpointUrl = AiMcpProtocol.resolveEndpointUrl(this.sseUrl, ev.data)
                            result = McpRpcCallResult(true, "", "", false)
                        }
                        done = true
                    }
                case None =>
                    if (this.readError.size > 0) {
                        result = McpRpcCallResult(false, "", "MCP SSE read failed: " + this.readError, false)
                    } else {
                        result = McpRpcCallResult(false, "", "MCP SSE stream closed before endpoint event", false)
                    }
                    done = true
            }
        }
        result
    }

    private func postPayload(payloadJson: String): McpRpcCallResult {
        if (this.endpointUrl.size == 0) {
            return McpRpcCallResult(false, "", "MCP SSE endpoint not ready", false)
        }
        let timeout = Duration.second * this.cfg.mcpTimeoutSeconds
        var response: ?Response = None
        try {
            let builder = this.client.post(this.endpointUrl)
            builder.header("Content-Type", "application/json")
            builder.header("Accept", "application/json")
            if (this.cfg.mcpToken.size > 0) {
                builder.header("Authorization", "Bearer " + this.cfg.mcpToken)
            }
            let resp = builder.body(payloadJson).timeout(timeout).send()
            response = Some(resp)
            let status = resp.status
            if (!resp.isSuccess()) {
                let detail = AiMcpClient.safeResponseText(resp, 300)
                resp.close()
                response = None
                return McpRpcCallResult(false, "", "MCP message HTTP " + status.toString() + ": " + detail, AiMcpClient.shouldFallbackStatus(status))
            }
            let body = AiMcpClient.safeResponseText(resp, 2000)
            resp.close()
            return McpRpcCallResult(true, body, "", false)
        } catch (e: Exception) {
            match (response) {
                case Some(r) => r.close()
                case None => ()
            }
            return McpRpcCallResult(false, "", "MCP message POST failed: " + e.message, false)
        }
    }

    private func waitForRpc(expectedId: Int64): McpRpcCallResult {
        var result = McpRpcCallResult(false, "", "MCP SSE stream closed before response", false)
        var done = false
        while (!done) {
            match (this.nextEvent()) {
                case Some(ev) =>
                    let parsed = AiMcpProtocol.parseRpcResponse(ev.data, expectedId)
                    if (parsed.valid && parsed.idMatched) {
                        if (parsed.hasResult) {
                            result = McpRpcCallResult(true, parsed.resultJson, "", false)
                        } else if (parsed.errorMessage.size > 0) {
                            result = McpRpcCallResult(false, "", parsed.errorMessage, false)
                        } else {
                            result = McpRpcCallResult(false, "", "MCP JSON-RPC response missing result", false)
                        }
                        done = true
                    }
                case None =>
                    if (this.readError.size > 0) {
                        result = McpRpcCallResult(false, "", "MCP SSE read failed: " + this.readError, false)
                    } else {
                        result = McpRpcCallResult(false, "", "MCP SSE stream closed before response", false)
                    }
                    done = true
            }
        }
        result
    }

    private func sendRpc(method: String, paramsJson: String): McpRpcCallResult {
        let id = this.nextRequestId()
        let payload = AiMcpProtocol.buildRpcRequestJson(id, method, paramsJson)
        let ack = this.postPayload(payload)
        if (!ack.ok) {
            return ack
        }
        let body = ack.resultJson.trimAscii()
        if (body.size > 0 && body.toArray()[0] == 123u8) {
            let parsed = AiMcpProtocol.parseRpcResponse(body, id)
            if (parsed.valid && parsed.idMatched) {
                if (parsed.hasResult) {
                    return McpRpcCallResult(true, parsed.resultJson, "", false)
                }
                if (parsed.errorMessage.size > 0) {
                    return McpRpcCallResult(false, "", parsed.errorMessage, false)
                }
                return McpRpcCallResult(false, "", "MCP JSON-RPC response missing result", false)
            }
        }
        this.waitForRpc(id)
    }

    func initialize(): McpRpcCallResult {
        let opened = this.openConnection()
        if (!opened.ok) {
            return opened
        }
        let initRes = this.sendRpc("initialize", AiMcpProtocol.buildInitializeParamsJson())
        if (!initRes.ok) {
            return initRes
        }
        let notify = AiMcpProtocol.buildRpcNotificationJson("notifications/initialized", "{}")
        let notifyRes = this.postPayload(notify)
        if (!notifyRes.ok) {
            return notifyRes
        }
        McpRpcCallResult(true, initRes.resultJson, "", false)
    }

    func request(method: String, paramsJson: String): McpRpcCallResult {
        this.sendRpc(method, paramsJson)
    }

    func close(): Unit {
        match (this.sseResp) {
            case Some(r) => r.close()
            case None => ()
        }
        this.sseResp = None
        this.sseStream = None
    }
}
