package lanlu_client_next.testing

import std.collection.{ArrayList, HashMap}
import std.convert.Parsable
import std.net.{IPSocketAddress, TcpServerSocket, TcpSocket}

// 共享测试用本地 HTTP 假服务器：监听 127.0.0.1 随机端口，请求交给 handler 生成响应。
// 供登录/网络流程用例使用；不访问外网，也不依赖显示设备。

public class FakeRequest {
    public let method: String
    public let path: String
    public let body: String
    public let headers: HashMap<String, String>

    init(method: String, path: String, body: String, headers!: HashMap<String, String> = HashMap<String, String>()) {
        this.method = method
        this.path = path
        this.body = body
        this.headers = headers
    }

    public func header(name: String): String {
        match (headers.get(name.toAsciiLower())) {
            case Some(v) => v
            case None => ""
        }
    }
}

public class FakeResponse {
    public let status: UInt16
    public let contentType: String
    public let body: String
    public let stallMs: Int64

    public init(status: UInt16, body!: String = "", contentType!: String = "application/json", stallMs!: Int64 = 0) {
        this.status = status
        this.contentType = contentType
        this.body = body
        this.stallMs = stallMs
    }
}

public class FakeServer <: Resource {
    private let server: TcpServerSocket
    private let task: Future<Unit>
    private var closed = false
    public let port: UInt16

    public init(handler: (FakeRequest) -> FakeResponse) {
        server = TcpServerSocket(bindAt: IPSocketAddress("127.0.0.1", 0u16))
        server.bind()
        port = match (server.localAddress as IPSocketAddress) {
            case Some(address) => address.port
            case None => throw Exception("fake server has no port")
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
                    match (readRequest(connection)) {
                        case Some(req) =>
                            let response = h(req)
                            if (response.stallMs > 0) {
                                sleep(Duration.millisecond * response.stallMs)
                            }
                            writeResponse(connection, response)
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

    public func url(path: String): String {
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

private func readRequest(connection: TcpSocket): ?FakeRequest {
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
        if (size >= 4 && head[size - 4] == 13u8 && head[size - 3] == 10u8 && head[size - 2] == 13u8 && head[size - 1] ==
            10u8) {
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
    let headers = HashMap<String, String>()
    for (line in headText.split("\r\n")) {
        let colon = line.indexOf(":")
        if (colon.isSome()) {
            let idx = colon.getOrThrow()
            let name = line[0..idx].trimAscii().toAsciiLower()
            let value = line[(idx + 1)..line.size].trimAscii()
            if (name.size > 0) {
                headers[name] = value
            }
        }
        if (line.toAsciiLower().startsWith("content-length:")) {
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
    Some(FakeRequest(method, path, String.fromUtf8(body.toArray()), headers: headers))
}

private func statusReason(status: UInt16): String {
    match (status) {
        case 200u16 => "OK"
        case 202u16 => "Accepted"
        case 400u16 => "Bad Request"
        case 401u16 => "Unauthorized"
        case 404u16 => "Not Found"
        case 409u16 => "Conflict"
        case 500u16 => "Internal Server Error"
        case _ => "Status"
    }
}

private func writeResponse(connection: TcpSocket, response: FakeResponse): Unit {
    let body = response.body.toArray()
    let head = "HTTP/1.1 ${response.status} ${statusReason(response.status)}\r\n" +
        "Connection: close\r\nContent-Type: ${response.contentType}\r\nContent-Length: ${body.size}\r\n\r\n"
    connection.write(head.toArray())
    if (body.size > 0) {
        connection.write(body)
    }
}
