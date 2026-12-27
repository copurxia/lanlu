package cui_kittest

import cui.*
import cui.input.Keyboard
import std.collection.ArrayList
import std.env.getVariable
import std.fs.{File, Path}

/** Fluent builder for a [Harness]. */
public class HarnessBuilder {
    private var widthValue: Float32 = 800.0
    private var heightValue: Float32 = 600.0
    private var themeValue: Theme = Theme.light()
    private var stepMsValue: UInt64 = 16
    private var maxStepsValue: Int64 = 120
    private var checkAccessibilityValue: Bool = true
    private var snapshotDirValue: String = "tests/snapshots/semantics"
    private var surfaceDrawErrorsValue: Bool = true

    public init() {}

    public func size(width: Float32, height: Float32): HarnessBuilder {
        widthValue = width
        heightValue = height
        this
    }

    public func theme(theme: Theme): HarnessBuilder {
        themeValue = theme
        this
    }

    public func stepMs(ms: UInt64): HarnessBuilder {
        stepMsValue = max(UInt64(1), ms)
        this
    }

    public func maxSteps(steps: Int64): HarnessBuilder {
        maxStepsValue = max(Int64(1), steps)
        this
    }

    /** Whether run()/runUntil() check accessible names at convergence (default true). */
    public func checkAccessibility(enabled: Bool): HarnessBuilder {
        checkAccessibilityValue = enabled
        this
    }

    public func snapshotDir(path: String): HarnessBuilder {
        snapshotDirValue = path
        this
    }

    /** Draw exceptions surface to the test by default; disable to swallow like DesktopApp. */
    public func surfaceDrawErrors(enabled: Bool): HarnessBuilder {
        surfaceDrawErrorsValue = enabled
        this
    }

    public func build(view!: () -> Unit): Harness {
        let session = UiSession(
            widthValue,
            heightValue,
            view: view,
            theme: themeValue,
            enableSemantics: true,
            stepMs: stepMsValue,
            surfaceDrawErrors: surfaceDrawErrorsValue
        )
        let harness = Harness(session, maxStepsValue, checkAccessibilityValue, snapshotDirValue)
        harness.step()
        harness
    }
}

/**
 * Headless UI test harness. It drives a [UiSession] with real pointer/keyboard/text events,
 * queries the semantic node tree published by the current frame, and waits for the UI to
 * settle (animations, state writes, due timers) before assertions.
 */
public class Harness {
    private let session: UiSession
    private let maxStepsValue: Int64
    private var checkAccessibilityEnabled: Bool
    private let snapshotDirValue: String
    private let pendingEvents = ArrayList<UiEvent>()
    private var pendingShift = false
    private var pendingCtrl = false
    private var pendingAlt = false
    private var pendingGui = false
    private var lastOutcome: ?FrameOutcome = None
    private var lastNodes: Array<SemanticsNode> = []

    init(session: UiSession, maxSteps: Int64, checkAccessibility: Bool, snapshotDir: String) {
        this.session = session
        this.maxStepsValue = maxSteps
        this.checkAccessibilityEnabled = checkAccessibility
        this.snapshotDirValue = snapshotDir
    }

    public func setCheckAccessibility(enabled: Bool): Unit {
        checkAccessibilityEnabled = enabled
    }

    public func uiSession(): UiSession {
        session
    }

    /** Steps one frame, dispatching all queued action events in arrival order. */
    public func step(): FrameOutcome {
        let events = pendingEvents.toArray()
        pendingEvents.clear()
        let shift = pendingShift
        let ctrl = pendingCtrl
        let alt = pendingAlt
        let gui = pendingGui
        pendingShift = false
        pendingCtrl = false
        pendingAlt = false
        pendingGui = false
        Keyboard.overrideModifiers(shift: shift, ctrl: ctrl, alt: alt, gui: gui)
        var outcome: ?FrameOutcome = None
        try {
            outcome = Some(session.step(events))
        } finally {
            Keyboard.clearModifiersOverride()
        }
        let out = match (outcome) {
            case Some(value) => value
            case None => throw Exception("UiSession.step() produced no outcome")
        }
        lastOutcome = Some(out)
        lastNodes = out.semantics
        out
    }

    /** Moves the deterministic session clock by [dtMs] and steps one frame. */
    public func advance(dtMs: UInt64): FrameOutcome {
        let out = session.advance(dtMs)
        lastOutcome = Some(out)
        lastNodes = out.semantics
        out
    }

    public func resize(width: Float32, height: Float32): Unit {
        session.resize(width, height)
    }

    public func setTheme(theme: Theme): Unit {
        session.setTheme(theme)
    }

    /**
     * Steps until the UI settles: no queued actions, no continuous frame request, no state
     * write during the frame, and no timed-frame deadline already due. Throws after maxSteps.
     */
    public func run(maxSteps!: Int64 = -1): FrameOutcome {
        let limit = if (maxSteps > 0) {
            maxSteps
        } else {
            maxStepsValue
        }
        var out = step()
        var steps: Int64 = 1
        while (steps < limit && (pendingEvents.size > 0 || frameNeedsAnotherStep(out))) {
            out = step()
            steps += 1
        }
        if (pendingEvents.size > 0 || frameNeedsAnotherStep(out)) {
            throw Exception(
                "run(): UI did not settle within " + limit.toString() + " frame(s) " + "(continuous=" +
                    out.continuousRequested.toString() + " stateChanged=" + out.stateChanged.toString() +
                    " timedDeadline=" + formatDeadline(out.timedDeadlineMs) + " elapsed=" + out.elapsedMs.toString() +
                    ")\n" + diagnostics())
        }
        if (checkAccessibilityEnabled) {
            checkAccessibleNames()
        }
        out
    }

    /** Steps until [predicate] returns true, or throws after maxSteps with the last tree. */
    public func runUntil(predicate: () -> Bool, maxSteps!: Int64 = -1): FrameOutcome {
        let limit = if (maxSteps > 0) {
            maxSteps
        } else {
            maxStepsValue
        }
        var out = step()
        var steps: Int64 = 1
        while (steps < limit && !predicate()) {
            out = step()
            steps += 1
        }
        if (!predicate()) {
            throw Exception(
                "runUntil(): condition not met within " + limit.toString() + " frame(s)" + " (elapsed=" +
                    out.elapsedMs.toString() + ")\n" + diagnostics())
        }
        if (checkAccessibilityEnabled) {
            checkAccessibleNames()
        }
        out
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

    public func allNodes(includeOccluded!: Bool = false): Array<Node> {
        let result = ArrayList<Node>()
        for (node in queryAll(includeOccluded: includeOccluded)) {
            result.add(Node(this, node))
        }
        result.toArray()
    }

    private func findUnique(predicate: (SemanticsNode) -> Bool, description: String): Node {
        let matches = matchNodes(predicate)
        if (matches.size == 0) {
            throw Exception("Query found no node matching " + description + ".\n" + diagnostics())
        }
        if (matches.size > 1) {
            throw Exception(
                "Query expected exactly one node matching " + description + " but found " + matches.size.toString() +
                    ":\n" + renderNodes(matches))
        }
        Node(this, matches[0])
    }

    private func findOptional(predicate: (SemanticsNode) -> Bool): ?Node {
        let matches = matchNodes(predicate)
        if (matches.size == 0) {
            None
        } else {
            Some(Node(this, matches[0]))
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

    private func matchNodesAll(predicate: (SemanticsNode) -> Bool): Array<Node> {
        let results = ArrayList<Node>()
        for (node in matchNodes(predicate)) {
            results.add(Node(this, node))
        }
        results.toArray()
    }

    public func getByTestId(testId: String): Node {
        findUnique({node => node.testId == testId || node.id == testId}, "testId=" + testId)
    }

    public func queryByTestId(testId: String): ?Node {
        findOptional({node => node.testId == testId || node.id == testId})
    }

    public func getAllByTestId(testId: String): Array<Node> {
        matchNodesAll({node => node.testId == testId || node.id == testId})
    }

    public func getByLabel(label: String): Node {
        findUnique({node => node.label == label}, "label=\"" + label + "\"")
    }

    public func queryByLabel(label: String): ?Node {
        findOptional({node => node.label == label})
    }

    public func getAllByLabel(label: String): Array<Node> {
        matchNodesAll({node => node.label == label})
    }

    public func getByRole(role: SemanticsRole): Node {
        findUnique({node => roleEquals(node.role, role)}, "role=" + role.name())
    }

    public func queryByRole(role: SemanticsRole): ?Node {
        findOptional({node => roleEquals(node.role, role)})
    }

    public func getAllByRole(role: SemanticsRole): Array<Node> {
        matchNodesAll({node => roleEquals(node.role, role)})
    }

    public func getByRoleAndLabel(role: SemanticsRole, label: String): Node {
        findUnique({node => roleEquals(node.role, role) && node.label == label},
            "role=" + role.name() + " label=\"" + label + "\"")
    }

    public func queryByRoleAndLabel(role: SemanticsRole, label: String): ?Node {
        findOptional({node => roleEquals(node.role, role) && node.label == label})
    }

    public func getAllByRoleAndLabel(role: SemanticsRole, label: String): Array<Node> {
        matchNodesAll({node => roleEquals(node.role, role) && node.label == label})
    }

    public func getByKey(key: String): Node {
        findUnique({node => node.id == key || node.testId == key}, "key=" + key)
    }

    public func queryByKey(key: String): ?Node {
        findOptional({node => node.id == key || node.testId == key})
    }

    public func find(predicate: (Node) -> Bool): ?Node {
        for (node in queryAll()) {
            let wrapped = Node(this, node)
            if (predicate(wrapped)) {
                return Some(wrapped)
            }
        }
        None
    }

    public func all(predicate: (Node) -> Bool): Array<Node> {
        let results = ArrayList<Node>()
        for (node in queryAll()) {
            let wrapped = Node(this, node)
            if (predicate(wrapped)) {
                results.add(wrapped)
            }
        }
        results.toArray()
    }

    // ── Actions (enqueue real UiEvents; call run()/step() to apply) ────────────────────

    public func clickAt(x: Float32, y: Float32): Unit {
        pendingEvents.add(UiEvent.MouseMove(x, y))
        pendingEvents.add(UiEvent.MouseDown(MouseButton.Left, x, y))
        pendingEvents.add(UiEvent.MouseUp(MouseButton.Left, x, y))
    }

    public func doubleClickAt(x: Float32, y: Float32): Unit {
        pendingEvents.add(UiEvent.MouseMove(x, y))
        pendingEvents.add(UiEvent.MouseDown(MouseButton.Left, x, y))
        pendingEvents.add(UiEvent.MouseUp(MouseButton.Left, x, y))
        pendingEvents.add(UiEvent.MouseDown(MouseButton.Left, x, y))
        pendingEvents.add(UiEvent.MouseUp(MouseButton.Left, x, y))
    }

    public func rightClickAt(x: Float32, y: Float32): Unit {
        pendingEvents.add(UiEvent.MouseMove(x, y))
        pendingEvents.add(UiEvent.MouseDown(MouseButton.Right, x, y))
        pendingEvents.add(UiEvent.MouseUp(MouseButton.Right, x, y))
    }

    public func hoverAt(x: Float32, y: Float32): Unit {
        pendingEvents.add(UiEvent.MouseMove(x, y))
    }

    /** Presses the left button at (x1, y1), drags to (x2, y2), and releases there. */
    public func dragAt(x1: Float32, y1: Float32, x2: Float32, y2: Float32): Unit {
        pendingEvents.add(UiEvent.MouseMove(x1, y1))
        pendingEvents.add(UiEvent.MouseDown(MouseButton.Left, x1, y1))
        pendingEvents.add(UiEvent.MouseMove(x2, y2))
        pendingEvents.add(UiEvent.MouseUp(MouseButton.Left, x2, y2))
    }

    public func typeText(text: String): Unit {
        pendingEvents.add(UiEvent.TextInput(text))
    }

    public func pressKey(
        key: Key,
        shift!: Bool = false,
        ctrl!: Bool = false,
        alt!: Bool = false,
        gui!: Bool = false
    ): Unit {
        pendingEvents.add(UiEvent.KeyDown(key, false))
        pendingEvents.add(UiEvent.KeyUp(key))
        if (shift || ctrl || alt || gui) {
            pendingShift = pendingShift || shift
            pendingCtrl = pendingCtrl || ctrl
            pendingAlt = pendingAlt || alt
            pendingGui = pendingGui || gui
        }
    }

    public func scrollBy(dx: Float32, dy: Float32, x!: Float32 = -1.0, y!: Float32 = -1.0): Unit {
        let px = if (x < 0.0) {
            session.width / 2.0
        } else {
            x
        }
        let py = if (y < 0.0) {
            session.height / 2.0
        } else {
            y
        }
        pendingEvents.add(UiEvent.MouseWheel(dx, dy, px, py))
    }

    public func scrollAt(x: Float32, y: Float32, dx: Float32, dy: Float32): Unit {
        pendingEvents.add(UiEvent.MouseWheel(dx, dy, x, y))
    }

    public func dropFile(path: String, x: Float32, y: Float32): Unit {
        pendingEvents.add(UiEvent.DropFile(path, x, y))
    }

    func clickNode(node: SemanticsNode): Unit {
        clickAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    func doubleClickNode(node: SemanticsNode): Unit {
        doubleClickAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    func hoverNode(node: SemanticsNode): Unit {
        hoverAt(node.bounds.x + node.bounds.w / 2.0, node.bounds.y + node.bounds.h / 2.0)
    }

    func focusNode(node: SemanticsNode): Unit {
        session.focus(node.id)
    }

    // ── Accessibility, snapshots, diagnostics ─────────────────────────────────────────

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

func frameNeedsAnotherStep(out: FrameOutcome): Bool {
    if (out.continuousRequested) {
        return true
    }
    if (out.stateChanged) {
        return true
    }
    match (out.timedDeadlineMs) {
        case Some(deadline) => deadline <= out.elapsedMs
        case None => false
    }
}

func renderNodes(nodes: Array<SemanticsNode>): String {
    if (nodes.size == 0) {
        return "  (none)\n"
    }
    var out = ""
    for (node in nodes) {
        out += "  " + describeNode(node) + "\n"
    }
    out
}

func formatDeadline(deadline: ?UInt64): String {
    match (deadline) {
        case Some(value) => value.toString()
        case None => "-"
    }
}
