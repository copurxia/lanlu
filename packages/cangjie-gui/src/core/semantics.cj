package cui.core

import lbase.{Rect, Size}
import cui.base.UiEvent
import std.collection.ArrayList

/// Semantic roles exposed by the UI automation and accessibility tree.
/// Kept close to ARIA/AccessKit vocabulary so a future OS accessibility bridge can map them.
public enum SemanticsRole {
    | Button
    | Checkbox
    | Switch
    | RadioButton
    | TextField
    | TextArea
    | Label
    | Link
    | Image
    | List
    | ListItem
    | Tab
    | TabPanel
    | Dialog
    | ComboBox
    | Dropdown
    | Slider
    | Stepper
    | Table
    | TableRow
    | TreeView
    | TreeNode
    | Progress
    | Menu
    | MenuItem
    | Canvas
    | Other(String)

    public func name(): String {
        match (this) {
            case Button => "Button"
            case Checkbox => "Checkbox"
            case Switch => "Switch"
            case RadioButton => "RadioButton"
            case TextField => "TextField"
            case TextArea => "TextArea"
            case Label => "Label"
            case Link => "Link"
            case Image => "Image"
            case List => "List"
            case ListItem => "ListItem"
            case Tab => "Tab"
            case TabPanel => "TabPanel"
            case Dialog => "Dialog"
            case ComboBox => "ComboBox"
            case Dropdown => "Dropdown"
            case Slider => "Slider"
            case Stepper => "Stepper"
            case Table => "Table"
            case TableRow => "TableRow"
            case TreeView => "TreeView"
            case TreeNode => "TreeNode"
            case Progress => "Progress"
            case Menu => "Menu"
            case MenuItem => "MenuItem"
            case Canvas => "Canvas"
            case Other(value) => value
        }
    }
}

/// Actions a semantic node advertises. Queries are informational; simulated input still goes
/// through the normal UiEvent routing so hit-testing and overlays are exercised.
public enum SemanticsAction {
    | Click
    | Focus
    | TypeText
    | Scroll
    | Toggle
}

/// One node in the per-frame semantic tree published by widgets during layout.
public class SemanticsNode {
    public var id: String
    public var testId: String
    public var role: SemanticsRole
    public var label: String
    public var value: String
    public var bounds: Rect
    public var enabled: Bool
    public var visible: Bool
    public var focused: Bool
    public var checked: ?Bool
    public var selected: Bool
    public var expanded: ?Bool
    public var modal: Bool
    public var occluded: Bool
    public var inModal: Bool
    public var actions: Array<SemanticsAction>

    public init(
        role: SemanticsRole,
        bounds: Rect,
        id!: String = "",
        testId!: ?String = None,
        label!: String = "",
        value!: String = "",
        enabled!: Bool = true,
        visible!: Bool = true,
        focused!: Bool = false,
        checked!: ?Bool = None,
        selected!: Bool = false,
        expanded!: ?Bool = None,
        modal!: Bool = false,
        actions!: Array<SemanticsAction> = []
    ) {
        this.id = id
        this.testId = match (testId) {
            case Some(text) => text
            case None => ""
        }
        this.role = role
        this.label = label
        this.value = value
        this.bounds = bounds
        this.enabled = enabled
        this.visible = visible
        this.focused = focused
        this.checked = checked
        this.selected = selected
        this.expanded = expanded
        this.modal = modal
        this.occluded = false
        this.inModal = false
        this.actions = actions
    }
}

/// An annotation pushed by a modifier wrapper while its child lays out. It lets
/// `Widget.testId(...).semantics(...)` decorate controls that publish their own nodes.
class SemanticsAnnotation {
    let testId: ?String
    let role: ?SemanticsRole
    let label: ?String
    let value: ?String
    let enabled: ?Bool

    init(testId: ?String, role: ?SemanticsRole, label: ?String, value: ?String, enabled: ?Bool) {
        this.testId = testId
        this.role = role
        this.label = label
        this.value = value
        this.enabled = enabled
    }
}

/// Collects semantic nodes for one frame. Disabled by default on UiContext: widgets guard
/// their publish call with an Option match, so production pays at most one branch per node.
public class SemanticsRecorder {
    private let nodesList = ArrayList<SemanticsNode>()
    private let annotationStack = ArrayList<SemanticsAnnotation>()
    private var modalDepth: Int64 = 0
    private var generatedSeq: Int64 = 0

    public init() {}

    public func beginFrame(): Unit {
        nodesList.clear()
        annotationStack.clear()
        modalDepth = 0
        generatedSeq = 0
    }

    public func count(): Int64 {
        nodesList.size
    }

    public func pushAnnotation(testId: ?String, role: ?SemanticsRole, label: ?String, value: ?String, enabled: ?Bool): Unit {
        annotationStack.add(SemanticsAnnotation(testId, role, label, value, enabled))
    }

    public func popAnnotation(): Unit {
        if (!annotationStack.isEmpty()) {
            annotationStack.remove(at: annotationStack.size - 1)
        }
    }

    public func beginModalScope(): Unit {
        modalDepth += 1
    }

    public func endModalScope(): Unit {
        if (modalDepth > 0) {
            modalDepth -= 1
        }
    }

    func register(node: SemanticsNode): Unit {
        // Apply outer annotations first, then inner ones so an inner wrapper can refine.
        for (i in 0..annotationStack.size) {
            let a = annotationStack[i]
            match (a.testId) {
                case Some(value) =>
                    if (value.size > 0) {
                        node.testId = value
                        node.id = value
                    }
                case None => ()
            }
            match (a.role) {
                case Some(value) => node.role = value
                case None => ()
            }
            match (a.label) {
                case Some(value) => node.label = value
                case None => ()
            }
            match (a.value) {
                case Some(value) => node.value = value
                case None => ()
            }
            match (a.enabled) {
                case Some(value) => node.enabled = value
                case None => ()
            }
        }
        if (node.id.size == 0) {
            if (node.testId.size > 0) {
                node.id = node.testId
            } else {
                node.id = node.role.name().toAsciiLower() + "#" + generatedSeq.toString()
                generatedSeq += 1
            }
        }
        node.inModal = modalDepth > 0
        nodesList.add(node)
    }

    /// Marks everything outside an open modal dialog as occluded for this frame.
    public func endFrame(): Unit {
        var hasModal = false
        for (node in nodesList) {
            if (node.modal && node.visible && !node.occluded) {
                hasModal = true
            }
        }
        if (hasModal) {
            for (node in nodesList) {
                if (!node.inModal && !node.modal) {
                    node.occluded = true
                }
            }
        }
    }

    public func nodes(): Array<SemanticsNode> {
        nodesList.toArray()
    }
}

/// Modifier wrapper that decorates the subtree with a stable test id and/or semantic overrides.
/// It also publishes a fallback node when the wrapped custom widget publishes none of its own.
class SemanticsWidget <: Widget {
    private let child: Widget
    private let testIdValue: ?String
    private let roleValue: ?SemanticsRole
    private let labelValue: ?String
    private let valueValue: ?String

    init(child: Widget, testId: ?String, role: ?SemanticsRole, label: ?String, value: ?String) {
        this.child = child
        this.testIdValue = testId
        this.roleValue = role
        this.labelValue = label
        this.valueValue = value
    }

    public func measure(ctx: UiContext, available: Size): Size {
        child.measure(ctx, available)
    }

    public func layout(ctx: UiContext, rect: Rect): Unit {
        let before = match (ctx.semantics) {
            case Some(rec) => rec.count()
            case None => Int64(0)
        }
        match (ctx.semantics) {
            case Some(rec) => rec.pushAnnotation(testIdValue, roleValue, labelValue, valueValue, None)
            case None => ()
        }
        try {
            child.layout(ctx, rect)
        } finally {
            match (ctx.semantics) {
                case Some(rec) => rec.popAnnotation()
                case None => ()
            }
        }
        if (testIdValue.isSome() || roleValue.isSome() || labelValue.isSome() || valueValue.isSome()) {
            let after = match (ctx.semantics) {
                case Some(rec) => rec.count()
                case None => Int64(0)
            }
            if (after == before) {
                let fallbackRole = match (roleValue) {
                    case Some(value) => value
                    case None => SemanticsRole.Other("Custom")
                }
                let fallbackLabel = match (labelValue) {
                    case Some(value) => value
                    case None => ""
                }
                let fallbackValue = match (valueValue) {
                    case Some(value) => value
                    case None => ""
                }
                ctx.publishSemantics(
                    SemanticsNode(
                        fallbackRole,
                        rect,
                        testId: testIdValue,
                        label: fallbackLabel,
                        value: fallbackValue,
                        actions: [SemanticsAction.Click]
                    )
                )
            }
        }
    }

    public func draw(ctx: UiContext): Unit {
        child.draw(ctx)
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        child.handle(ctx, event)
    }

    public func isFlexible(): Bool {
        child.isFlexible()
    }

    public func flexWeight(): Float32 {
        child.flexWeight()
    }

    public func acceptsStretch(axis: Axis): Bool {
        child.acceptsStretch(axis)
    }

    public func participatesInLayout(): Bool {
        child.participatesInLayout()
    }

    public func focusableId(): ?String {
        child.focusableId()
    }

    public func focusableIds(): Array<String> {
        child.focusableIds()
    }
}

/// Wraps a widget in a SemanticsWidget and swaps it into the enclosing build block, matching
/// how applyModifier keeps modifier chains attached to the expression they decorate.
func wrapWithSemantics(
    widget: Widget,
    testId: ?String,
    role: ?SemanticsRole,
    label: ?String,
    value: ?String
): Widget {
    let wrapped = SemanticsWidget(widget, testId, role, label, value)
    replaceLastEmission(widget, wrapped)
    wrapped
}
