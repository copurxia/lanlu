package cui_kittest

import cui.*

/**
 * A snapshot handle to one semantic node from the most recent rendered frame. Actions enqueue
 * real UiEvents for the next Harness step/run; state accessors reflect the queried frame, so
 * re-query after running to observe updated state.
 */
public class Node {
    public let node: SemanticsNode
    private let owner: Harness

    init(owner: Harness, node: SemanticsNode) {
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

    /** The interaction identity: explicit testId when present, otherwise the control id. */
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

    /** Clicks the centre of this node using pointer events on the next step. */
    public func click(): Unit {
        owner.clickNode(node)
    }

    /** Double-clicks the centre of this node using pointer events on the next step. */
    public func doubleClick(): Unit {
        owner.doubleClickNode(node)
    }

    /** Moves the pointer over this node on the next step. */
    public func hover(): Unit {
        owner.hoverNode(node)
    }

    /** Moves keyboard focus to this node (the id is the control's interaction identity). */
    public func focus(): Unit {
        owner.focusNode(node)
    }

    public func describe(): String {
        describeNode(node)
    }
}
