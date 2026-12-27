package cui.desktop

import std.collection.ArrayList
import std.convert.*
import std.net.{IPSocketAddress, SocketTimeoutException, TcpServerSocket, TcpSocket}
import std.sync.Mutex
import cui.base.{Key, MouseButton, UiEvent}
import cui.core.{SemanticsAction, SemanticsNode, SemanticsRole}

/*
 * kittest 远程测试服务端（默认关闭，由 DesktopApp.enableRemoteTestServer 显式开启）。
 *
 * 设计目标是让 packcangjie-kittest 的 Harness 能驱动真机/桌面上运行中的真实应用：
 *   - 传输：仅绑定 127.0.0.1 的 TCP 行协议（OHOS 真机经 `hdc fport tcp:<host> tcp:<port>` 转发）；
 *   - 动作：所有点击/滚轮/文本/按键/焦点/缩放都还原为真实 UiEvent 或 UiSession 调用，走
 *     与真实输入完全相同的路由、overlay 与语义记录路径；
 *   - 语义：每个渲染帧结束把 SemanticsRecorder 的节点快照发布到服务端缓存，客户端查询
 *     SEMANTICS 时读取最近一帧，不干扰渲染线程；
 *   - 同步：SETTLE 轮询应用主循环状态，直到动作已被消费、对应帧已结束且该帧不再请求下一帧
 *     （与 Harness.run() 的收敛条件一致），超时返回 ERR；
 *   - 状态：应用通过 DesktopApp.remoteStateProvider 在 UI 线程提供 key=value 文本快照。
 *
 * 协议（所有行以 \n 结尾；字符串字段一律 UTF-8 字节的十六进制，浮点一律 milli 整数）：
 *   请求                                 响应
 *   PING                                 OK
 *   INFO                                 INFO <wMilli> <hMilli> <focusIdHex> <frames>
 *   SEMANTICS                            NODES <n> 后跟 n 行 NODE|...
 *   STATE [<keyHex>]                     VALUE <textHex> / NONE
 *   CLICK <x> <y>                        OK
 *   RCLICK <x> <y>                       OK
 *   DBLCLICK <x> <y>                     OK
 *   HOVER <x> <y>                        OK
 *   DRAG <x1> <y1> <x2> <y2>             OK
 *   WHEEL <dx> <dy> <x> <y>              OK
 *   TEXT <textHex>                       OK
 *   KEY <keySpec> <modsMask>             OK   (shift=1 ctrl=2 alt=4 gui=8)
 *   FOCUS <idHex>                        OK
 *   RESIZE <w> <h>                       OK
 *   CAPTURE <pathHex>                    OK   (下一帧渲染后用后端抓帧写到该路径)
 *   SETTLE [timeoutMs]                   OK / ERR <msgHex>
 *   QUIT                                 OK
 *   错误统一为 ERR <msgHex>。
 * NODE 行：NODE|roleHex|idHex|testIdHex|labelHex|valueHex|enabled|visible|focused|checked|selected|
 *   expanded|modal|occluded|inModal|xMilli|yMilli|wMilli|hMilli|actionsCsv
 */

public class RemoteKeyModifiers {
    public let shift: Bool
    public let ctrl: Bool
    public let alt: Bool
    public let gui: Bool

    public init(mask: Int64) {
        this.shift = (mask & 1) != 0
        this.ctrl = (mask & 2) != 0
        this.alt = (mask & 4) != 0
        this.gui = (mask & 8) != 0
    }
}

public class RemoteActionBatch {
    public let events: Array<UiEvent>
    public let focus: ?String
    public let hasResize: Bool
    public let resizeWidth: Int32
    public let resizeHeight: Int32
    public let mods: ?RemoteKeyModifiers
    public let quit: Bool
    public let capturePath: ?String
    public let hasCapture: Bool
    public let hadWork: Bool
    public let gen: Int64

    init(
        events!: Array<UiEvent>,
        focus!: ?String,
        hasResize!: Bool,
        resizeWidth!: Int32,
        resizeHeight!: Int32,
        mods!: ?RemoteKeyModifiers,
        quit!: Bool,
        capturePath!: ?String = None,
        hadWork!: Bool,
        gen!: Int64
    ) {
        this.events = events
        this.focus = focus
        this.hasResize = hasResize
        this.resizeWidth = resizeWidth
        this.resizeHeight = resizeHeight
        this.mods = mods
        this.quit = quit
        this.capturePath = capturePath
        this.hasCapture = capturePath.isSome()
        this.hadWork = hadWork
        this.gen = gen
    }

    public static func none(): RemoteActionBatch {
        let empty: Array<UiEvent> = []
        RemoteActionBatch(
            events: empty,
            focus: None,
            hasResize: false,
            resizeWidth: 0,
            resizeHeight: 0,
            mods: None,
            quit: false,
            capturePath: None,
            hadWork: false,
            gen: 0
        )
    }
}

let REMOTE_HEX_DIGITS: Array<String> = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"]

func remoteHexEncode(text: String): String {
    let bytes = text.toArray()
    let sb = StringBuilder()
    for (b in bytes) {
        let value = Int64(b)
        sb.append(REMOTE_HEX_DIGITS[(value >> 4) & 0x0F])
        sb.append(REMOTE_HEX_DIGITS[value & 0x0F])
    }
    sb.toString()
}

func remoteHexVal(b: UInt8): Int64 {
    if (b >= 0x30u8 && b <= 0x39u8) {
        Int64(b - 0x30u8)
    } else if (b >= 0x41u8 && b <= 0x46u8) {
        Int64(b - 0x41u8) + 10
    } else if (b >= 0x61u8 && b <= 0x66u8) {
        Int64(b - 0x61u8) + 10
    } else {
        -1
    }
}

func remoteHexDecode(text: String): String {
    let src = text.toArray()
    if (src.size % 2 != 0) {
        throw Exception("invalid hex string length")
    }
    let out = ArrayList<UInt8>()
    var i = 0
    while (i < src.size) {
        let hi = remoteHexVal(src[i])
        let lo = remoteHexVal(src[i + 1])
        if (hi < 0 || lo < 0) {
            throw Exception("invalid hex digit")
        }
        out.add(UInt8(hi * 16 + lo))
        i += 2
    }
    String.fromUtf8(out.toArray())
}

func remoteToMilli(value: Float32): Int64 {
    let scaled = Float64(value) * 1000.0
    if (scaled >= 0.0) {
        Int64(scaled + 0.5)
    } else {
        Int64(scaled - 0.5)
    }
}

func remoteFromMilli(value: Int64): Float32 {
    Float32(Float64(value) / 1000.0)
}

func remoteParseInt(text: String, what: String): Int64 {
    match (Int64.tryParse(text)) {
        case Some(value) => value
        case None => throw Exception("invalid " + what + ": " + text)
    }
}

func remoteBool(value: Bool): String {
    if (value) {
        "1"
    } else {
        "0"
    }
}

func remoteOptBool(value: ?Bool): String {
    match (value) {
        case Some(inner) => if (inner) {
            "1"
        } else {
            "0"
        }
        case None => "-1"
    }
}

func remoteActionName(action: SemanticsAction): String {
    match (action) {
        case SemanticsAction.Click => "Click"
        case SemanticsAction.Focus => "Focus"
        case SemanticsAction.TypeText => "TypeText"
        case SemanticsAction.Scroll => "Scroll"
        case SemanticsAction.Toggle => "Toggle"
    }
}

func remoteEncodeNode(node: SemanticsNode): String {
    var actionsCsv = ""
    var first = true
    for (action in node.actions) {
        if (!first) {
            actionsCsv += ","
        }
        actionsCsv += remoteActionName(action)
        first = false
    }
    "NODE|" + remoteHexEncode(node.role.name()) + "|" + remoteHexEncode(node.id) + "|" +
        remoteHexEncode(node.testId) + "|" + remoteHexEncode(node.label) + "|" + remoteHexEncode(node.value) + "|" +
        remoteBool(node.enabled) + "|" + remoteBool(node.visible) + "|" + remoteBool(node.focused) + "|" +
        remoteOptBool(node.checked) + "|" + remoteBool(node.selected) + "|" + remoteOptBool(node.expanded) + "|" +
        remoteBool(node.modal) + "|" + remoteBool(node.occluded) + "|" + remoteBool(node.inModal) + "|" +
        remoteToMilli(node.bounds.x).toString() + "|" + remoteToMilli(node.bounds.y).toString() + "|" +
        remoteToMilli(node.bounds.w).toString() + "|" + remoteToMilli(node.bounds.h).toString() + "|" + actionsCsv
}

func remoteDecodeKey(text: String): Key {
    if (text == "Escape") {
        Key.Escape
    } else if (text == "Backspace") {
        Key.Backspace
    } else if (text == "Enter") {
        Key.Enter
    } else if (text == "Tab") {
        Key.Tab
    } else if (text == "Delete") {
        Key.Delete
    } else if (text == "Space") {
        Key.Space
    } else if (text == "Home") {
        Key.Home
    } else if (text == "End") {
        Key.End
    } else if (text == "PageUp") {
        Key.PageUp
    } else if (text == "PageDown") {
        Key.PageDown
    } else if (text == "Left") {
        Key.Left
    } else if (text == "Right") {
        Key.Right
    } else if (text == "Up") {
        Key.Up
    } else if (text == "Down") {
        Key.Down
    } else if (text.startsWith("Letter:")) {
        let value = remoteParseInt(text[7..text.size], "letter key")
        if (value < 0 || value > 255) {
            throw Exception("letter key out of range: " + text)
        }
        Key.Letter(UInt8(value))
    } else if (text.startsWith("Digit:")) {
        let value = remoteParseInt(text[6..text.size], "digit key")
        if (value < 0 || value > 255) {
            throw Exception("digit key out of range: " + text)
        }
        Key.Digit(UInt8(value))
    } else if (text.startsWith("RawScancode:")) {
        Key.RawScancode(Int32(remoteParseInt(text[12..text.size], "scancode key")))
    } else {
        throw Exception("unknown key spec: " + text)
    }
}

func remoteWriteLine(conn: TcpSocket, text: String): Unit {
    conn.write((text + "\n").toArray())
}

func remoteRespondError(conn: TcpSocket, message: String): Unit {
    remoteWriteLine(conn, "ERR " + remoteHexEncode(message))
}

/**
 * Shared state + connection servicing for RemoteTestServer. The UI thread calls the publish/drain
 * methods; the server thread handles TCP clients and only touches shared fields under [lock].
 */
class RemoteTestState {
    let lock = Mutex()
    private var closed = false

    private let pendingEvents = ArrayList<UiEvent>()
    private var pendingFocus: ?String = None
    private var pendingResize = false
    private var pendingResizeW: Int32 = 0
    private var pendingResizeH: Int32 = 0
    private var pendingMods: ?RemoteKeyModifiers = None
    private var pendingCapturePath: ?String = None
    private var pendingQuit = false
    private var queuedGen: Int64 = 0
    private var consumedGen: Int64 = 0
    private var processedGen: Int64 = 0
    private var lastNeedsMore = false

    private var semantics: Array<SemanticsNode> = []
    private var viewportW: Float32 = 0.0
    private var viewportH: Float32 = 0.0
    private var focusId: String = ""
    private var frames: UInt64 = 0
    private var stateText: String = ""

    init() {}

    func isClosed(): Bool {
        synchronized(lock) {
            closed
        }
    }

    func markClosed(): Unit {
        synchronized(lock) {
            closed = true
        }
    }

    func drainActions(): RemoteActionBatch {
        synchronized(lock) {
            let events = pendingEvents.toArray()
            pendingEvents.clear()
            let focus = pendingFocus
            pendingFocus = None
            let hasResize = pendingResize
            let resizeW = pendingResizeW
            let resizeH = pendingResizeH
            pendingResize = false
            let mods = pendingMods
            pendingMods = None
            let capturePath = pendingCapturePath
            pendingCapturePath = None
            let quit = pendingQuit
            pendingQuit = false
            let hadWork = events.size > 0 || focus.isSome() || hasResize || mods.isSome() || capturePath.isSome() || quit
            let gen = queuedGen
            consumedGen = gen
            RemoteActionBatch(
                events: events,
                focus: focus,
                hasResize: hasResize,
                resizeWidth: resizeW,
                resizeHeight: resizeH,
                mods: mods,
                quit: quit,
                capturePath: capturePath,
                hadWork: hadWork,
                gen: gen
            )
        }
    }

    func publishFrame(
        nodes: Array<SemanticsNode>,
        width: Float32,
        height: Float32,
        focus: String,
        frameCount: UInt64,
        gen: Int64,
        needsMore: Bool
    ): Unit {
        synchronized(lock) {
            semantics = nodes
            viewportW = width
            viewportH = height
            focusId = focus
            frames = frameCount
            if (gen > processedGen) {
                processedGen = gen
            }
            lastNeedsMore = needsMore
        }
    }

    func publishIdle(gen: Int64, width: Float32, height: Float32, focus: String, frameCount: UInt64): Unit {
        synchronized(lock) {
            viewportW = width
            viewportH = height
            focusId = focus
            frames = frameCount
            if (gen > processedGen) {
                processedGen = gen
            }
            lastNeedsMore = false
        }
    }

    func publishState(text: String): Unit {
        synchronized(lock) {
            stateText = text
        }
    }

    private func isSettled(): Bool {
        synchronized(lock) {
            pendingEvents.isEmpty() && pendingFocus.isNone() && !pendingResize && pendingMods.isNone() &&
                pendingCapturePath.isNone() && !pendingQuit && consumedGen >= queuedGen && processedGen >= queuedGen &&
                !lastNeedsMore
        }
    }

    private func enqueueEvents(events: Array<UiEvent>): Unit {
        synchronized(lock) {
            for (event in events) {
                pendingEvents.add(event)
            }
            queuedGen += 1
            lastNeedsMore = true
        }
    }

    func serve(listener: TcpServerSocket, wake: () -> Unit): Unit {
        while (!isClosed()) {
            try {
                let connection = listener.accept(timeout: Duration.millisecond * 50)
                try {
                    handleConnection(connection, wake)
                } catch (_: Exception) {
                    ()
                }
                try {
                    connection.close()
                } catch (_: Exception) {
                    ()
                }
            } catch (e: SocketTimeoutException) {
                ()
            } catch (e: Exception) {
                if (!isClosed()) {
                    sleep(Duration.millisecond * 10)
                }
            }
        }
    }

    private func handleConnection(conn: TcpSocket, wake: () -> Unit): Unit {
        try {
            conn.readTimeout = Some(Duration.millisecond * 100)
        } catch (_: Exception) {
            ()
        }
        try {
            conn.writeTimeout = Some(Duration.second * 10)
        } catch (_: Exception) {
            ()
        }
        let one = Array<UInt8>(1, repeat: 0u8)
        let buffer = ArrayList<UInt8>()
        while (!isClosed()) {
            var timedOut = false
            var n: Int64 = 0
            try {
                n = conn.read(one)
            } catch (e: SocketTimeoutException) {
                timedOut = true
            } catch (e: Exception) {
                return
            }
            if (timedOut) {
                continue
            }
            if (n <= 0) {
                return
            }
            let b = one[0]
            if (b == 10u8) {
                let line = String.fromUtf8(buffer.toArray()).trimAscii()
                buffer.clear()
                if (line.size > 0) {
                    var keepGoing = true
                    try {
                        keepGoing = handleCommand(conn, line, wake)
                    } catch (e: Exception) {
                        try {
                            remoteRespondError(conn, e.toString())
                        } catch (_: Exception) {
                            return
                        }
                    }
                    if (!keepGoing) {
                        return
                    }
                }
            } else if (b != 13u8) {
                buffer.add(b)
            }
        }
    }

    private func handleCommand(conn: TcpSocket, line: String, wake: () -> Unit): Bool {
        let parts = line.split(" ")
        if (parts.size == 0) {
            remoteRespondError(conn, "empty command")
            return true
        }
        let cmd = parts[0]
        if (cmd == "PING") {
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "INFO") {
            let info = synchronized(lock) {
                "INFO " + remoteToMilli(viewportW).toString() + " " + remoteToMilli(viewportH).toString() + " " +
                    remoteHexEncode(focusId) + " " + frames.toString()
            }
            remoteWriteLine(conn, info)
            return true
        }
        if (cmd == "SEMANTICS") {
            let nodes = synchronized(lock) {
                semantics
            }
            let sb = StringBuilder()
            sb.append("NODES " + nodes.size.toString() + "\n")
            for (node in nodes) {
                sb.append(remoteEncodeNode(node))
                sb.append("\n")
            }
            conn.write(sb.toString().toArray())
            return true
        }
        if (cmd == "STATE") {
            let key: ?String = if (parts.size >= 2) {
                Some(remoteHexDecode(parts[1]))
            } else {
                None
            }
            let found = synchronized(lock) {
                match (key) {
                    case None => Some(stateText)
                    case Some(k) =>
                        var hit: ?String = None
                        for (row in stateText.split("\n")) {
                            if (row.startsWith(k + "=")) {
                                hit = Some(row[(k.size + 1)..row.size])
                                break
                            }
                        }
                        hit
                }
            }
            match (found) {
                case Some(value) => remoteWriteLine(conn, "VALUE " + remoteHexEncode(value))
                case None => remoteWriteLine(conn, "NONE")
            }
            return true
        }
        if (cmd == "CLICK" || cmd == "RCLICK" || cmd == "DBLCLICK" || cmd == "HOVER") {
            if (parts.size < 3) {
                remoteRespondError(conn, cmd + " expects x y")
                return true
            }
            let x = remoteFromMilli(remoteParseInt(parts[1], "x"))
            let y = remoteFromMilli(remoteParseInt(parts[2], "y"))
            let events = ArrayList<UiEvent>()
            if (cmd == "HOVER") {
                events.add(UiEvent.MouseMove(x, y))
            } else if (cmd == "CLICK") {
                events.add(UiEvent.MouseMove(x, y))
                events.add(UiEvent.MouseDown(MouseButton.Left, x, y))
                events.add(UiEvent.MouseUp(MouseButton.Left, x, y))
            } else if (cmd == "RCLICK") {
                events.add(UiEvent.MouseMove(x, y))
                events.add(UiEvent.MouseDown(MouseButton.Right, x, y))
                events.add(UiEvent.MouseUp(MouseButton.Right, x, y))
            } else {
                events.add(UiEvent.MouseMove(x, y))
                events.add(UiEvent.MouseDown(MouseButton.Left, x, y))
                events.add(UiEvent.MouseUp(MouseButton.Left, x, y))
                events.add(UiEvent.MouseDown(MouseButton.Left, x, y))
                events.add(UiEvent.MouseUp(MouseButton.Left, x, y))
            }
            enqueueEvents(events.toArray())
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "DRAG") {
            if (parts.size < 5) {
                remoteRespondError(conn, "DRAG expects x1 y1 x2 y2")
                return true
            }
            let x1 = remoteFromMilli(remoteParseInt(parts[1], "x1"))
            let y1 = remoteFromMilli(remoteParseInt(parts[2], "y1"))
            let x2 = remoteFromMilli(remoteParseInt(parts[3], "x2"))
            let y2 = remoteFromMilli(remoteParseInt(parts[4], "y2"))
            let events: Array<UiEvent> = [
                UiEvent.MouseMove(x1, y1),
                UiEvent.MouseDown(MouseButton.Left, x1, y1),
                UiEvent.MouseMove(x2, y2),
                UiEvent.MouseUp(MouseButton.Left, x2, y2)
            ]
            enqueueEvents(events)
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "WHEEL") {
            if (parts.size < 5) {
                remoteRespondError(conn, "WHEEL expects dx dy x y")
                return true
            }
            let dx = remoteFromMilli(remoteParseInt(parts[1], "dx"))
            let dy = remoteFromMilli(remoteParseInt(parts[2], "dy"))
            let x = remoteFromMilli(remoteParseInt(parts[3], "x"))
            let y = remoteFromMilli(remoteParseInt(parts[4], "y"))
            let events: Array<UiEvent> = [UiEvent.MouseWheel(dx, dy, x, y)]
            enqueueEvents(events)
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "TEXT") {
            if (parts.size < 2) {
                remoteRespondError(conn, "TEXT expects hex text")
                return true
            }
            let text = remoteHexDecode(parts[1])
            let events: Array<UiEvent> = [UiEvent.TextInput(text)]
            enqueueEvents(events)
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "KEY") {
            if (parts.size < 3) {
                remoteRespondError(conn, "KEY expects keySpec modsMask")
                return true
            }
            let key = remoteDecodeKey(parts[1])
            let mask = remoteParseInt(parts[2], "mods mask")
            let events: Array<UiEvent> = [UiEvent.KeyDown(key, false), UiEvent.KeyUp(key)]
            synchronized(lock) {
                for (event in events) {
                    pendingEvents.add(event)
                }
                pendingMods = Some(RemoteKeyModifiers(mask))
                queuedGen += 1
                lastNeedsMore = true
            }
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "FOCUS") {
            if (parts.size < 2) {
                remoteRespondError(conn, "FOCUS expects hex id")
                return true
            }
            let id = remoteHexDecode(parts[1])
            synchronized(lock) {
                pendingFocus = Some(id)
                queuedGen += 1
                lastNeedsMore = true
            }
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "RESIZE") {
            if (parts.size < 3) {
                remoteRespondError(conn, "RESIZE expects w h")
                return true
            }
            let w = remoteParseInt(parts[1], "width")
            let h = remoteParseInt(parts[2], "height")
            synchronized(lock) {
                pendingResize = true
                pendingResizeW = Int32(w)
                pendingResizeH = Int32(h)
                queuedGen += 1
                lastNeedsMore = true
            }
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "CAPTURE") {
            if (parts.size < 2) {
                remoteRespondError(conn, "CAPTURE expects pathHex")
                return true
            }
            let path = remoteHexDecode(parts[1])
            synchronized(lock) {
                pendingCapturePath = Some(path)
                queuedGen += 1
                lastNeedsMore = true
            }
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "SETTLE") {
            var timeoutMs: Int64 = 5000
            if (parts.size >= 2) {
                timeoutMs = remoteParseInt(parts[1], "timeoutMs")
            }
            if (timeoutMs < 0) {
                timeoutMs = 0
            }
            var elapsed: Int64 = 0
            while (!isSettled()) {
                if (isClosed()) {
                    return false
                }
                if (elapsed >= timeoutMs) {
                    remoteRespondError(conn, "settle timeout after " + timeoutMs.toString() + "ms")
                    return true
                }
                sleep(Duration.millisecond * 5)
                elapsed += 5
            }
            remoteWriteLine(conn, "OK")
            return true
        }
        if (cmd == "QUIT") {
            synchronized(lock) {
                pendingQuit = true
                queuedGen += 1
                lastNeedsMore = true
            }
            wake()
            remoteWriteLine(conn, "OK")
            return true
        }
        remoteRespondError(conn, "unknown command: " + cmd)
        true
    }
}

/**
 * TCP line-protocol server that lets a remote kittest client drive a running DesktopApp. Enabled
 * only when the application explicitly calls DesktopApp.enableRemoteTestServer (in lanlu via the
 * LANLU_KITTEST_PORT environment variable); otherwise no socket, thread, or per-frame cost exists.
 */
public class RemoteTestServer {
    private let listener: TcpServerSocket
    private let state: RemoteTestState
    private let task: Future<Unit>
    public let port: UInt16

    public init(port: UInt16, wake: () -> Unit) {
        let listener = TcpServerSocket(bindAt: IPSocketAddress("127.0.0.1", port))
        listener.bind()
        this.listener = listener
        this.port = match (listener.localAddress as IPSocketAddress) {
            case Some(address) => address.port
            case None => throw Exception("remote test server has no port")
        }
        let st = RemoteTestState()
        this.state = st
        let bound = listener
        this.task = spawn {
            st.serve(bound, wake)
        }
    }

    public func drainActions(): RemoteActionBatch {
        state.drainActions()
    }

    public func publishFrame(
        nodes: Array<SemanticsNode>,
        width: Float32,
        height: Float32,
        focusId: String,
        frames: UInt64,
        gen: Int64,
        needsMore: Bool
    ): Unit {
        state.publishFrame(nodes, width, height, focusId, frames, gen, needsMore)
    }

    public func publishIdle(gen: Int64, width: Float32, height: Float32, focusId: String, frames: UInt64): Unit {
        state.publishIdle(gen, width, height, focusId, frames)
    }

    public func publishState(text: String): Unit {
        state.publishState(text)
    }

    public func close(): Unit {
        state.markClosed()
        try {
            listener.close()
        } catch (_: Exception) {
            ()
        }
        task.get()
    }
}
