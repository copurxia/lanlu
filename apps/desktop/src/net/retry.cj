package lanlu_client_next.net

// 网络重试策略集中表：次数/退避/可重试状态都是纯函数，便于假时钟单测。
// 只用于可安全重放的请求（当前为上传分片 PUT）；GET 的离线回退由
// response_policy + checkedBodyCached 负责，不走这里。
public class RetryPolicy {
    // 首次失败后最多再试几次（不含首次请求）。
    public let maxRetries: Int64
    public let baseDelayMs: Int64
    public let maxDelayMs: Int64

    public init(maxRetries: Int64, baseDelayMs!: Int64 = 1000, maxDelayMs!: Int64 = 60000) {
        this.maxRetries = maxRetries
        this.baseDelayMs = baseDelayMs
        this.maxDelayMs = maxDelayMs
    }

    // retry 从 1 开始：1→base，2→2×base，… 达到上限后保持 maxDelay。
    public func delayMs(retry: Int64): Int64 {
        if (retry <= 0) {
            return 0
        }
        var delay = baseDelayMs
        var i: Int64 = 1
        while (i < retry && delay < maxDelayMs) {
            delay *= 2
            i += 1
        }
        if (delay > maxDelayMs) {
            delay = maxDelayMs
        }
        delay
    }

    // 408（请求超时）/429（限流）/5xx 可重试；其余 4xx/3xx 直接失败，避免无意义重放。
    // retriesDone 是已经重试过的次数。
    public func shouldRetry(status: UInt16, retriesDone: Int64): Bool {
        if (retriesDone >= maxRetries) {
            return false
        }
        status == 408 || status == 429 || status >= 500
    }
}

// 上传分片：与旧实现同样最多 3 次重试，但退避从 1s/2s/3s 改为指数 1s/2s/4s，
// 并只对瞬时错误（408/429/5xx）重试。
public let UPLOAD_CHUNK_RETRY_POLICY = RetryPolicy(3, baseDelayMs: 1000, maxDelayMs: 8000)
