package cui_kittest

import cui.*
import std.collection.ArrayList
import std.convert.*
import std.env.getVariable
import std.fs.{File, Path}
import std.net.{SocketTimeoutException, TcpSocket}

/*
 * Remote kittest harness: drives a running application (desktop or OHOS device over
 * hdc fport tcp:<host> tcp:<port>) through the line protocol served by
 * cui.desktop.RemoteTestServer. The wire format mirrors the server in
 * packages/cangjie-gui/src/desktop/remote_test.cj: every string is UTF-8 hex, every float is a
 * milli integer, and every response ends with a newline.
 *
 * Typical use:
 *   let harness = RemoteHarness.connect(port: 18080)   // or RemoteHarness.fromEnv()
 *   harness.settle()
 *   harness.getByTestId("library.next").click()
 *   harness.settle()
 *   @Expect(harness.state("page") ?? "", "Library")
 *   harness.close()
 */

let WIRE_HEX_DIGITS: Array<String> = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"]

func wireHexEncode(text: String): String {
    let bytes = text.toArray()
    let sb = StringBuilder()
    for (b in bytes) {
        let value = Int64(b)
        sb.append(WIRE_HEX_DIGITS[(value >> 4) & 0x0F])
        sb.append(WIRE_HEX_DIGITS[value & 0x0F])
    }
    sb.toString()
}

func wireHexVal(b: UInt8): Int64 {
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

func wireHexDecode(text: String): String {
    let src = text.toArray()
    if (src.size % 2 != 0) {
        throw Exception("invalid hex string length: " + text)
    }
    let out = ArrayList<UInt8>()
    var i = 0
    while (i < src.size) {
        let hi = wireHexVal(src[i])
        let lo = wireHexVal(src[i + 1])
        if (hi < 0 || lo < 0) {
            throw Exception("invalid hex digit in: " + text)
        }
        out.add(UInt8(hi * 16 + lo))
        i += 2
    }
    String.fromUtf8(out.toArray())
}

func wireToMilli(value: Float32): Int64 {
    let scaled = Float64(value) * 1000.0
    if (scaled >= 0.0) {
        Int64(scaled + 0.5)
    } else {
        Int64(scaled - 0.5)
    }
}

func wireFromMilli(value: Int64): Float32 {
    Float32(Float64(value) / 1000.0)
}

func wireParseInt(text: String, what: String): Int64 {
    match (Int64.tryParse(text)) {
        case Some(value) => value
        case None => throw Exception("invalid " + what + " in remote response: " + text)
    }
}

func wireEncodeKey(key: Key): String {
    match (key) {
        case Key.Escape => "Escape"
        case Key.Backspace => "Backspace"
        case Key.Enter => "Enter"
        case Key.Tab => "Tab"
        case Key.Delete => "Delete"
        case Key.Space => "Space"
        case Key.Home => "Home"
        case Key.End => "End"
        case Key.PageUp => "PageUp"
        case Key.PageDown => "PageDown"
        case Key.Left => "Left"
        case Key.Right => "Right"
        case Key.Up => "Up"
        case Key.Down => "Down"
        case Key.Letter(value) => "Letter:" + value.toString()
        case Key.Digit(value) => "Digit:" + value.toString()
        case Key.RawScancode(value) => "RawScancode:" + value.toString()
    }
}

func wireParseBool(text: String, what: String): Bool {
    if (text == "1") {
        true
    } else if (text == "0") {
        false
    } else {
        throw Exception("invalid bool for " + what + ": " + text)
    }
}

func wireParseOptBool(text: String, what: String): ?Bool {
    if (text == "1") {
        Some(true)
    } else if (text == "0") {
        Some(false)
    } else if (text == "-1") {
        None
    } else {
        throw Exception("invalid optional bool for " + what + ": " + text)
    }
}

func wireParseRole(name: String): SemanticsRole {
    if (name == "Button") {
        SemanticsRole.Button
    } else if (name == "Checkbox") {
        SemanticsRole.Checkbox
    } else if (name == "Switch") {
        SemanticsRole.Switch
    } else if (name == "RadioButton") {
        SemanticsRole.RadioButton
    } else if (name == "TextField") {
        SemanticsRole.TextField
    } else if (name == "TextArea") {
        SemanticsRole.TextArea
    } else if (name == "Label") {
        SemanticsRole.Label
    } else if (name == "Link") {
        SemanticsRole.Link
    } else if (name == "Image") {
        SemanticsRole.Image
    } else if (name == "List") {
        SemanticsRole.List
    } else if (name == "ListItem") {
        SemanticsRole.ListItem
    } else if (name == "Tab") {
        SemanticsRole.Tab
    } else if (name == "TabPanel") {
        SemanticsRole.TabPanel
    } else if (name == "Dialog") {
        SemanticsRole.Dialog
    } else if (name == "ComboBox") {
        SemanticsRole.ComboBox
    } else if (name == "Dropdown") {
        SemanticsRole.Dropdown
    } else if (name == "Slider") {
        SemanticsRole.Slider
    } else if (name == "Stepper") {
        SemanticsRole.Stepper
    } else if (name == "Table") {
        SemanticsRole.Table
    } else if (name == "TableRow") {
        SemanticsRole.TableRow
    } else if (name == "TreeView") {
        SemanticsRole.TreeView
    } else if (name == "TreeNode") {
        SemanticsRole.TreeNode
    } else if (name == "Progress") {
        SemanticsRole.Progress
    } else if (name == "Menu") {
        SemanticsRole.Menu
    } else if (name == "MenuItem") {
        SemanticsRole.MenuItem
    } else if (name == "Canvas") {
        SemanticsRole.Canvas
    } else {
        SemanticsRole.Other(name)
    }
}

func wireParseActions(csv: String): Array<SemanticsAction> {
    let out = ArrayList<SemanticsAction>()
    if (csv.size > 0) {
        for (name in csv.split(",")) {
            if (name == "Click") {
                out.add(SemanticsAction.Click)
            } else if (name == "Focus") {
                out.add(SemanticsAction.Focus)
            } else if (name == "TypeText") {
                out.add(SemanticsAction.TypeText)
            } else if (name == "Scroll") {
                out.add(SemanticsAction.Scroll)
            } else if (name == "Toggle") {
                out.add(SemanticsAction.Toggle)
            } else {
                throw Exception("unknown action in NODE line: " + name)
            }
        }
    }
    out.toArray()
}

func wireParseNode(line: String): SemanticsNode {
    let parts = line.split("|")
    if (parts.size != 20) {
        throw Exception("malformed NODE line (fields=" + parts.size.toString() + "): " + line)
    }
    let role = wireParseRole(wireHexDecode(parts[1]))
    let node = SemanticsNode(
        role,
        Rect(
            wireFromMilli(wireParseInt(parts[15], "x")),
            wireFromMilli(wireParseInt(parts[16], "y")),
            wireFromMilli(wireParseInt(parts[17], "w")),
            wireFromMilli(wireParseInt(parts[18], "h"))
        ),
        id: wireHexDecode(parts[2]),
        testId: Some(wireHexDecode(parts[3])),
        label: wireHexDecode(parts[4]),
        value: wireHexDecode(parts[5]),
        enabled: wireParseBool(parts[6], "enabled"),
        visible: wireParseBool(parts[7], "visible"),
        focused: wireParseBool(parts[8], "focused"),
        checked: wireParseOptBool(parts[9], "checked"),
        selected: wireParseBool(parts[10], "selected"),
        expanded: wireParseOptBool(parts[11], "expanded"),
        modal: wireParseBool(parts[12], "modal"),
        actions: wireParseActions(parts[19])
    )
    node.occluded = wireParseBool(parts[13], "occluded")
    node.inModal = wireParseBool(parts[14], "inModal")
    node
}

/** Viewport/focus snapshot returned by RemoteHarness.info(). */
public class RemoteInfo {
    public let width: Float32
    public let height: Float32
    public let focusId: String
    public let frames: Int64

    init(width: Float32, height: Float32, focusId: String, frames: Int64) {
        this.width = width
        this.height = height
        this.focusId = focusId
        this.frames = frames
    }
}

/**
 * A snapshot handle to one semantic node published by the running application. Actions send
 * commands to the app immediately; call [RemoteHarness.settle] and re-query to observe updates.
 */
public class RemoteNode {
    public let node: SemanticsNode
    private let owner: RemoteHarness

    init(owner: RemoteHarness, node: SemanticsNode) {
        this.owner = owner
        this.node = node
    }

    public prop role: SemanticsRole {
        get() {
            node.role
        }
    }

    public prop label: String {
        get() {
            node.label
        }
    }

    public prop value: String {
        get() {
            node.value
        }
    }

    public prop testId: String {
        get() {
            node.testId
        }
    }

    public prop id: String {
        get() {
            node.id
        }
    }

    public prop bounds: Rect {
        get() {
            node.bounds
        }
    }

    public prop isEnabled: Bool {
        get() {
            node.enabled
        }
    }

    public prop isVisible: Bool {
        get() {
            node.visible
        }
    }

    public prop isFocused: Bool {
        get() {
            node.focused
        }
    }

    public prop isChecked: Bool {
        get() {
            match (node.checked) {
                case Some(value) => value
                case None => false
            }
        }
    }

    public prop checkedValue: ?Bool {
        get() {
            node.checked
        }
    }

    public prop isSelected: Bool {
        get() {
            node.selected
        }
    }

    public prop isExpanded: Bool {
        get() {
            match (node.expanded) {
                case Some(value) => value
                case None => false
            }
        }
    }

    public prop isModal: Bool {
        get() {
            node.modal
        }
    }

    public prop isOccluded: Bool {
        get() {
            node.occluded
        }
    }

    public prop isInModal: Bool {
        get() {
            node.inModal
        }
    }

    public prop actions: Array<SemanticsAction> {
        get() {
            node.actions
        }
    }

    /** Clicks the centre of this node through the app's real pointer routing. */
    public func click(): Unit {
        owner.clickAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    public func doubleClick(): Unit {
        owner.doubleClickAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    public func hover(): Unit {
        owner.hoverAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    public func focus(): Unit {
        owner.focus(node.id)
    }

    public func describe(): String {
        describeNode(node)
    }
}

/**
 * Drives a running application over the RemoteTestServer TCP protocol. Mirrors the headless
 * [Harness] query/action surface, plus state and settle accessors.
 */
public class RemoteHarness {
    private let socket: TcpSocket
    private let snapshotDirValue: String
    private var checkAccessibilityEnabled: Bool
    private var lastNodes: Array<SemanticsNode> = []
    private var widthValue: Float32 = 0.0
    private var heightValue: Float32 = 0.0
    private var focusIdValue: String = ""
    private var framesValue: Int64 = 0
    private var closed = false

    private init(socket: TcpSocket, snapshotDir: String, checkAccessibility: Bool) {
        this.socket = socket
        this.snapshotDirValue = snapshotDir
        this.checkAccessibilityEnabled = checkAccessibility
    }

    /** Connects to host:port, verifies the protocol with PING and caches viewport info. */
    public static func connect(
        host!: String = "127.0.0.1",
        port!: UInt16,
        snapshotDir!: String = "tests/snapshots/semantics",
        checkAccessibility!: Bool = true
    ): RemoteHarness {
        let socket = TcpSocket(host, port)
        try {
            socket.connect(timeout: Duration.second * 5)
        } catch (e: Exception) {
            throw Exception("RemoteHarness.connect(" + host + ":" + port.toString() + ") failed: " + e.toString())
        }
        try {
            socket.readTimeout = Some(Duration.second * 120)
        } catch (_: Exception) {
            ()
        }
        try {
            socket.writeTimeout = Some(Duration.second * 30)
        } catch (_: Exception) {
            ()
        }
        let harness = RemoteHarness(socket, snapshotDir, checkAccessibility)
        harness.ping()
        let _ = harness.info()
        harness
    }

    /**
     * Builds a harness from the KITTEST_REMOTE="host:port" environment variable. Returns None
     * when unset, so device tests can skip cleanly on machines without a running app.
     */
    public static func fromEnv(
        snapshotDir!: String = "tests/snapshots/semantics",
        checkAccessibility!: Bool = true
    ): ?RemoteHarness {
        let spec = match (getVariable("KITTEST_REMOTE")) {
            case Some(value) => value.trimAscii()
            case None => ""
        }
        if (spec.size == 0) {
            return None
        }
        let colon = match (spec.indexOf(":")) {
            case Some(value) => value
            case None => throw Exception("KITTEST_REMOTE must be host:port, got: " + spec)
        }
        let host = spec[0..colon]
        let portText = spec[(colon + 1)..spec.size]
        let parsed = Int64.tryParse(portText) ?? -1
        if (parsed <= 0 || parsed > 65535) {
            throw Exception("KITTEST_REMOTE has invalid port: " + spec)
        }
        Some(connect(host: host, port: UInt16(parsed), snapshotDir: snapshotDir,
            checkAccessibility: checkAccessibility))
    }

    public func setCheckAccessibility(enabled: Bool): Unit {
        checkAccessibilityEnabled = enabled
    }

    private func writeLine(command: String): Unit {
        if (closed) {
            throw Exception("RemoteHarness is closed")
        }
        try {
            socket.write((command + "\n").toArray())
        } catch (e: Exception) {
            throw Exception("remote command '" + command + "' failed: " + e.toString())
        }
    }

    private func readLine(): String {
        let one = Array<UInt8>(1, repeat: 0u8)
        let buffer = ArrayList<UInt8>()
        while (true) {
            var n: Int64 = 0
            try {
                n = socket.read(one)
            } catch (e: SocketTimeoutException) {
                throw Exception("timed out waiting for remote response")
            } catch (e: Exception) {
                throw Exception("failed reading remote response: " + e.toString())
            }
            if (n <= 0) {
                throw Exception("remote connection closed")
            }
            let b = one[0]
            if (b == 10u8) {
                break
            }
            if (b != 13u8) {
                buffer.add(b)
            }
        }
        String.fromUtf8(buffer.toArray())
    }

    private func expectOk(command: String): Unit {
        writeLine(command)
        let line = readLine()
        if (line == "OK") {
            return
        }
        if (line.startsWith("ERR ")) {
            throw Exception("remote " + command + " failed: " + wireHexDecode(line[4..line.size]))
        }
        throw Exception("unexpected response to " + command + ": " + line)
    }

    public func ping(): Unit {
        expectOk("PING")
    }

    /** Queries the app's current viewport/focus/frame count and updates cached size used by scrollBy. */
    public func info(): RemoteInfo {
        writeLine("INFO")
        let line = readLine()
        if (line.startsWith("ERR ")) {
            throw Exception("remote INFO failed: " + wireHexDecode(line[4..line.size]))
        }
        if (!line.startsWith("INFO ")) {
            throw Exception("unexpected INFO response: " + line)
        }
        let parts = line.split(" ")
        if (parts.size < 5) {
            throw Exception("malformed INFO response: " + line)
        }
        let width = wireFromMilli(wireParseInt(parts[1], "width"))
        let height = wireFromMilli(wireParseInt(parts[2], "height"))
        let focus = wireHexDecode(parts[3])
        let frames = wireParseInt(parts[4], "frames")
        widthValue = width
        heightValue = height
        focusIdValue = focus
        framesValue = frames
        RemoteInfo(width, height, focus, frames)
    }

    /** Closes the TCP connection only; the application keeps running. */
    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try {
            socket.close()
        } catch (_: Exception) {
            ()
        }
    }

    /** Asks the application to close and then disconnects (intended for test teardown). */
    public func quit(): Unit {
        expectOk("QUIT")
        close()
    }

    /** Fetches the semantic tree from the last rendered frame of the running app. */
    public func refreshSemantics(): Unit {
        writeLine("SEMANTICS")
        let header = readLine()
        if (header.startsWith("ERR ")) {
            throw Exception("remote SEMANTICS failed: " + wireHexDecode(header[4..header.size]))
        }
        if (!header.startsWith("NODES ")) {
            throw Exception("unexpected SEMANTICS response: " + header)
        }
        let count = wireParseInt(header[6..header.size], "node count")
        let nodes = ArrayList<SemanticsNode>()
        for (i in 0..count) {
            let line = readLine()
            if (line.startsWith("ERR ")) {
                throw Exception("remote SEMANTICS failed: " + wireHexDecode(line[4..line.size]))
            }
            if (!line.startsWith("NODE|")) {
                throw Exception("unexpected NODE line: " + line)
            }
            nodes.add(wireParseNode(line))
        }
        lastNodes = nodes.toArray()
    }

    /**
     * Waits until the application has consumed all injected actions, completed the resulting
     * frames and stopped requesting further immediate frames; then refreshes semantics and
     * (when enabled) checks accessible names.
     */
    public func settle(timeoutMs!: Int64 = 5000): Unit {
        expectOk("SETTLE " + timeoutMs.toString())
        refreshSemantics()
        if (checkAccessibilityEnabled) {
            checkAccessibleNames()
        }
    }

    // ── Queries ────────────────────────────────────────────────────────────────────────

    public func queryAll(includeOccluded!: Bool = false): Array<SemanticsNode> {
        let out = ArrayList<SemanticsNode>()
        for (node in lastNodes) {
            if (!node.visible) {
                continue
            }
            if (node.occluded && !includeOccluded) {
                continue
            }
            out.add(node)
        }
        out.toArray()
    }

    public func allNodes(includeOccluded!: Bool = false): Array<RemoteNode> {
        let result = ArrayList<RemoteNode>()
        for (node in queryAll(includeOccluded: includeOccluded)) {
            result.add(RemoteNode(this, node))
        }
        result.toArray()
    }

    private func findUnique(predicate: (SemanticsNode) -> Bool, description: String): RemoteNode {
        let matches = matchNodes(predicate)
        if (matches.size == 0) {
            throw Exception("Query found no node matching " + description + ".\n" + diagnostics())
        }
        if (matches.size > 1) {
            throw Exception(
                "Query expected exactly one node matching " + description + " but found " + matches.size.toString() +
                    ":\n" + renderNodes(matches))
        }
        RemoteNode(this, matches[0])
    }

    private func findOptional(predicate: (SemanticsNode) -> Bool): ?RemoteNode {
        let matches = matchNodes(predicate)
        if (matches.size == 0) {
            None
        } else {
            Some(RemoteNode(this, matches[0]))
        }
    }

    private func matchNodes(predicate: (SemanticsNode) -> Bool): Array<SemanticsNode> {
        let matches = ArrayList<SemanticsNode>()
        for (node in queryAll()) {
            if (predicate(node)) {
                matches.add(node)
            }
        }
        matches.toArray()
    }

    private func matchNodesAll(predicate: (SemanticsNode) -> Bool): Array<RemoteNode> {
        let results = ArrayList<RemoteNode>()
        for (node in matchNodes(predicate)) {
            results.add(RemoteNode(this, node))
        }
        results.toArray()
    }

    public func getByTestId(testId: String): RemoteNode {
        findUnique({node => node.testId == testId || node.id == testId}, "testId=" + testId)
    }

    public func queryByTestId(testId: String): ?RemoteNode {
        findOptional({node => node.testId == testId || node.id == testId})
    }

    public func getAllByTestId(testId: String): Array<RemoteNode> {
        matchNodesAll({node => node.testId == testId || node.id == testId})
    }

    public func getByLabel(label: String): RemoteNode {
        findUnique({node => node.label == label}, "label=\"" + label + "\"")
    }

    public func queryByLabel(label: String): ?RemoteNode {
        findOptional({node => node.label == label})
    }

    public func getAllByLabel(label: String): Array<RemoteNode> {
        matchNodesAll({node => node.label == label})
    }

    public func getByRole(role: SemanticsRole): RemoteNode {
        findUnique({node => roleEquals(node.role, role)}, "role=" + role.name())
    }

    public func queryByRole(role: SemanticsRole): ?RemoteNode {
        findOptional({node => roleEquals(node.role, role)})
    }

    public func getAllByRole(role: SemanticsRole): Array<RemoteNode> {
        matchNodesAll({node => roleEquals(node.role, role)})
    }

    public func getByRoleAndLabel(role: SemanticsRole, label: String): RemoteNode {
        findUnique({node => roleEquals(node.role, role) && node.label == label},
            "role=" + role.name() + " label=\"" + label + "\"")
    }

    public func queryByRoleAndLabel(role: SemanticsRole, label: String): ?RemoteNode {
        findOptional({node => roleEquals(node.role, role) && node.label == label})
    }

    public func getAllByRoleAndLabel(role: SemanticsRole, label: String): Array<RemoteNode> {
        matchNodesAll({node => roleEquals(node.role, role) && node.label == label})
    }

    public func getByKey(key: String): RemoteNode {
        findUnique({node => node.id == key || node.testId == key}, "key=" + key)
    }

    public func queryByKey(key: String): ?RemoteNode {
        findOptional({node => node.id == key || node.testId == key})
    }

    public func find(predicate: (RemoteNode) -> Bool): ?RemoteNode {
        for (node in queryAll()) {
            let wrapped = RemoteNode(this, node)
            if (predicate(wrapped)) {
                return Some(wrapped)
            }
        }
        None
    }

    public func all(predicate: (RemoteNode) -> Bool): Array<RemoteNode> {
        let results = ArrayList<RemoteNode>()
        for (node in queryAll()) {
            let wrapped = RemoteNode(this, node)
            if (predicate(wrapped)) {
                results.add(wrapped)
            }
        }
        results.toArray()
    }

    // ── Actions ────────────────────────────────────────────────────────────────────────

    public func clickAt(x: Float32, y: Float32): Unit {
        expectOk("CLICK " + wireToMilli(x).toString() + " " + wireToMilli(y).toString())
    }

    public func doubleClickAt(x: Float32, y: Float32): Unit {
        expectOk("DBLCLICK " + wireToMilli(x).toString() + " " + wireToMilli(y).toString())
    }

    public func rightClickAt(x: Float32, y: Float32): Unit {
        expectOk("RCLICK " + wireToMilli(x).toString() + " " + wireToMilli(y).toString())
    }

    public func hoverAt(x: Float32, y: Float32): Unit {
        expectOk("HOVER " + wireToMilli(x).toString() + " " + wireToMilli(y).toString())
    }

    public func dragAt(x1: Float32, y1: Float32, x2: Float32, y2: Float32): Unit {
        expectOk("DRAG " + wireToMilli(x1).toString() + " " + wireToMilli(y1).toString() + " " +
            wireToMilli(x2).toString() + " " + wireToMilli(y2).toString())
    }

    public func typeText(text: String): Unit {
        expectOk("TEXT " + wireHexEncode(text))
    }

    public func pressKey(
        key: Key,
        shift!: Bool = false,
        ctrl!: Bool = false,
        alt!: Bool = false,
        gui!: Bool = false
    ): Unit {
        var mask: Int64 = 0
        if (shift) {
            mask = mask | 1
        }
        if (ctrl) {
            mask = mask | 2
        }
        if (alt) {
            mask = mask | 4
        }
        if (gui) {
            mask = mask | 8
        }
        expectOk("KEY " + wireEncodeKey(key) + " " + mask.toString())
    }

    public func focus(id: String): Unit {
        expectOk("FOCUS " + wireHexEncode(id))
    }

    public func resize(width: Float32, height: Float32): Unit {
        let w = if (Int32(width) > 0) { Int32(width) } else { Int32(1) }
        let h = if (Int32(height) > 0) { Int32(height) } else { Int32(1) }
        expectOk("RESIZE " + w.toString() + " " + h.toString())
        widthValue = Float32(w)
        heightValue = Float32(h)
    }

    private func ensureViewport(): Unit {
        if (widthValue <= 0.0 || heightValue <= 0.0) {
            let _ = info()
        }
    }

    public func scrollBy(dx: Float32, dy: Float32, x!: Float32 = -1.0, y!: Float32 = -1.0): Unit {
        ensureViewport()
        let px = if (x < 0.0) {
            widthValue / 2.0
        } else {
            x
        }
        let py = if (y < 0.0) {
            heightValue / 2.0
        } else {
            y
        }
        expectOk("WHEEL " + wireToMilli(dx).toString() + " " + wireToMilli(dy).toString() + " " +
            wireToMilli(px).toString() + " " + wireToMilli(py).toString())
    }

    public func scrollAt(x: Float32, y: Float32, dx: Float32, dy: Float32): Unit {
        expectOk("WHEEL " + wireToMilli(dx).toString() + " " + wireToMilli(dy).toString() + " " +
            wireToMilli(x).toString() + " " + wireToMilli(y).toString())
    }

    // ── App state, snapshots, accessibility ───────────────────────────────────────────

    /** All key=value lines from the app's remoteStateProvider (empty when not configured). */
    public func stateAll(): String {
        writeLine("STATE")
        let line = readLine()
        if (line == "NONE") {
            return ""
        }
        if (line.startsWith("VALUE ")) {
            return wireHexDecode(line[6..line.size])
        }
        if (line.startsWith("ERR ")) {
            throw Exception("remote STATE failed: " + wireHexDecode(line[4..line.size]))
        }
        throw Exception("unexpected STATE response: " + line)
    }

    /** Reads one key from the app's state snapshot; None when the key is absent. */
    public func state(key: String): ?String {
        writeLine("STATE " + wireHexEncode(key))
        let line = readLine()
        if (line == "NONE") {
            return None
        }
        if (line.startsWith("VALUE ")) {
            return Some(wireHexDecode(line[6..line.size]))
        }
        if (line.startsWith("ERR ")) {
            throw Exception("remote STATE failed: " + wireHexDecode(line[4..line.size]))
        }
        throw Exception("unexpected STATE response: " + line)
    }

    public func checkAccessibleNames(): Unit {
        let nodes = queryAll()
        var violations = ""
        var count = 0
        for (node in nodes) {
            if (node.enabled && isInteractiveRole(node.role) && node.label.size == 0) {
                violations += "  - " + describeNode(node) + "\n"
                count += 1
            }
        }
        if (count > 0) {
            throw Exception(
                "Accessibility check failed: " + count.toString() + " interactive control(s) have no accessible label:\n" +
                    violations)
        }
    }

    public func snapshotSemantics(name: String): String {
        let text = formatSemanticsSnapshot(queryAll())
        let path = snapshotDirValue + "/" + name + ".txt"
        if (getVariable("KITTEST_UPDATE_SNAPSHOTS") == Some("1")) {
            ensureDirectory(snapshotDirValue)
            File.writeTo(Path(path), text.toArray())
            return text
        }
        match (readTextFile(path)) {
            case None => throw Exception(
                "Semantic snapshot not found: " + path + "\nRun with KITTEST_UPDATE_SNAPSHOTS=1 to create it.\n" + text)
            case Some(expected) =>
                if (expected != text) {
                    throw Exception(
                        "Semantic snapshot mismatch: " + path + "\n--- expected ---\n" + expected + "\n--- actual ---\n" +
                            text + "\nRun with KITTEST_UPDATE_SNAPSHOTS=1 to update.")
                }
                text
        }
    }

    public func diagnostics(): String {
        "Visible semantic nodes (" + queryAll().size.toString() + "):\n" + renderNodes(queryAll()) +
            "All recorded nodes (" + lastNodes.size.toString() + "):\n" + renderNodes(lastNodes)
    }
}
