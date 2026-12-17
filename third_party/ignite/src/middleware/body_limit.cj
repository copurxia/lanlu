package ignite.middleware

import ignite.{Handler, Ctx}
import std.collection.ArrayList
import std.convert.*

public class BodyLimitConfig {
    public var maxSize: Int64 = 4 * 1024 * 1024

    public init(maxSize!: Int64 = 4 * 1024 * 1024) {
        this.maxSize = maxSize
    }
}

public func bodyLimitMiddleware(config!: BodyLimitConfig = BodyLimitConfig()): Handler {
    { ctx: Ctx =>
        let contentLengthOpt = ctx.header("content-length")
        if (let Some(contentLengthRaw) <- contentLengthOpt) {
            let trimmed = contentLengthRaw.trimAscii()
            var declared: Int64 = -1
            try {
                declared = Int64.parse(trimmed)
            } catch (_: Exception) {
                declared = -1
            }
            if (declared >= 0) {
                if (declared > config.maxSize) {
                    ctx.status(413).sendString("Request Entity Too Large")
                    return
                }
                // 有可信 Content-Length 且未超限：保留原始流式读取，不额外缓冲。
                ctx.next()
                return
            }
        }

        // 缺失/非法 Content-Length（含 Transfer-Encoding: chunked、HTTP/2 无长度请求）：
        // 不能只按声明长度放行，必须实际读取并在超限时立即拒绝。
        let stream = ctx.requestBody()
        let buf = ArrayList<UInt8>()
        let tmp = Array<UInt8>(65536, repeat: 0)
        var total: Int64 = 0
        while (true) {
            let n = stream.read(tmp)
            if (n <= 0) {
                break
            }
            total += n
            if (total > config.maxSize) {
                ctx.status(413).sendString("Request Entity Too Large")
                return
            }
            buf.add(all: tmp[..n])
        }
        ctx.setRequestBodyBytes(buf.toArray())
        ctx.next()
    }
}
