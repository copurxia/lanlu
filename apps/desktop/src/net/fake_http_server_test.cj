package lanlu_client_next.net

import std.collection.ArrayList
import std.convert.Parsable
import std.net.{IPSocketAddress, TcpServerSocket, TcpSocket}
import std.sync.Mutex

// 桌面网络测试用 fake HTTP server：只绑 127.0.0.1 的临时端口，按请求返回预置响应。
// 与 qwest 自带的 MockServer 同思路，但把「请求 → 响应」变成可复用的 handler 类型，
// 供 LanluApi / AppModel 的多端点场景共享。
class FakeHttpRequest {
    let method: String
    let path: String
    let headers: String
    let body: Array<UInt8>

    init(method: String, path: String, headers: String, body: Array<UInt8>) {
        this.method = method
        this.path = path
        this.headers = headers
        this.body = body
    }
}

class FakeHttpResponse {
    let status: UInt16
    let contentType: String
    let body: Array<UInt8>
    let extraHeaders: String
    // 故意延迟回应（超时测试）：服务端读完请求后先睡这么久。
    let stallMs: Int64

    init(status: UInt16, body!: String = "", contentType!: String = "application/json",
        extraHeaders!: String = "", stallMs!: Int64 = 0) {
        this.status = status
        this.contentType = contentType
        this.body = body.toArray()
        this.extraHeaders = extraHeaders
        this.stallMs = stallMs
    }
}

class FakeHttpServer <: Resource {
    private let server: TcpServerSocket
    private let task: Future<Unit>
    private var closed = false
    let port: UInt16

    init(handler: (FakeHttpRequest) -> FakeHttpResponse) {
        server = TcpServerSocket(bindAt: IPSocketAddress("127.0.0.1", 0u16))
        server.bind()
        port = match (server.localAddress as IPSocketAddress) {
            case Some(address) => address.port
            case None => throw Exception("fake http server has no port")
        }
        let listener = server
        let h = handler
        task = spawn {
            while (true) {
                let connection = try {
                    listener.accept()
                } catch (_: Exception) {
                    break
                }
                try {
                    match (readFakeHttpRequest(connection)) {
                        case Some(req) =>
                            let response = h(req)
                            if (response.stallMs > 0) {
                                sleep(Duration.millisecond * response.stallMs)
                            }
                            writeFakeHttpResponse(connection, response)
                        case None => ()
                    }
                } catch (_: Exception) {
                    ()
                } finally {
                    try {
                        connection.close()
                    } catch (_: Exception) {
                        ()
                    }
                }
            }
        }
    }

    func url(path: String): String {
        "http://127.0.0.1:${port}${path}"
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try {
            server.close()
        } catch (_: Exception) {
            ()
        }
        task.get()
    }

    public func isClosed(): Bool {
        closed
    }
}

private func readFakeHttpRequest(connection: TcpSocket): ?FakeHttpRequest {
    let head = ArrayList<UInt8>()
    let one = Array<UInt8>(1, repeat: 0u8)
    while (true) {
        let n = try {
            connection.read(one)
        } catch (_: Exception) {
            return None
        }
        if (n <= 0) {
            return None
        }
        head.add(one[0])
        let size = head.size
        if (size >= 4 && head[size - 4] == 13u8 && head[size - 3] == 10u8 && head[size - 2] == 13u8 &&
            head[size - 1] == 10u8) {
            break
        }
    }
    let headText = String.fromUtf8(head.toArray())
    let lines = headText.split("\r\n")
    let requestLine = if (lines.size > 0) {
        lines[0]
    } else {
        ""
    }
    let parts = requestLine.split(" ")
    let method = if (parts.size > 0) {
        parts[0]
    } else {
        ""
    }
    let path = if (parts.size > 1) {
        parts[1]
    } else {
        ""
    }
    var contentLength: Int64 = 0
    let lower = headText.toAsciiLower()
    for (line in lower.split("\r\n")) {
        if (line.startsWith("content-length:")) {
            contentLength = Int64.tryParse(line[15..].trimAscii()) ?? 0
        }
    }
    let body = ArrayList<UInt8>()
    var left = contentLength
    let buffer = Array<UInt8>(8192, repeat: 0u8)
    while (left > 0) {
        let want = if (left < buffer.size) {
            left
        } else {
            buffer.size
        }
        let n = try {
            connection.read(buffer[0..want])
        } catch (_: Exception) {
            return None
        }
        if (n <= 0) {
            return None
        }
        body.add(all: buffer[0..n])
        left -= n
    }
    Some(FakeHttpRequest(method, path, headText, body.toArray()))
}

private func fakeStatusReason(status: UInt16): String {
    match (status) {
        case 200u16 => "OK"
        case 201u16 => "Created"
        case 202u16 => "Accepted"
        case 204u16 => "No Content"
        case 400u16 => "Bad Request"
        case 401u16 => "Unauthorized"
        case 404u16 => "Not Found"
        case 409u16 => "Conflict"
        case 429u16 => "Too Many Requests"
        case 500u16 => "Internal Server Error"
        case 502u16 => "Bad Gateway"
        case 503u16 => "Service Unavailable"
        case _ => "Status"
    }
}

private func writeFakeHttpResponse(connection: TcpSocket, response: FakeHttpResponse): Unit {
    let head = "HTTP/1.1 ${response.status} ${fakeStatusReason(response.status)}\r\n" +
        "Connection: close\r\n" +
        "Content-Type: ${response.contentType}\r\n" +
        "Content-Length: ${response.body.size}\r\n" +
        response.extraHeaders +
        "\r\n"
    connection.write(head.toArray())
    if (response.body.size > 0) {
        connection.write(response.body)
    }
}
