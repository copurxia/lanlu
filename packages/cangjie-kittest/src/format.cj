package cui_kittest

import cui.*
import std.fs.{Directory, File, Path}

func roleEquals(a: SemanticsRole, b: SemanticsRole): Bool {
    a.name() == b.name()
}

func isInteractiveRole(role: SemanticsRole): Bool {
    match (role) {
        case Button | Checkbox | Switch | RadioButton | TextField | TextArea | ComboBox | Dropdown | Slider | Stepper
            | Link | Tab | MenuItem => true
        case _ => false
    }
}

func formatTenths(value: Float32): String {
    let scaled = Float64(value) * 10.0
    let tenths = if (scaled >= 0.0) {
        Int64(scaled + 0.5)
    } else {
        Int64(scaled - 0.5)
    }
    let sign = if (tenths < 0) {
        "-"
    } else {
        ""
    }
    let magnitude = if (tenths < 0) {
        -tenths
    } else {
        tenths
    }
    sign + (magnitude / 10).toString() + "." + (magnitude % 10).toString()
}

func escapeText(value: String): String {
    value.replace("\n", "\\n").replace("\r", "").replace("\"", "'")
}

func describeNode(node: SemanticsNode): String {
    let checked = match (node.checked) {
        case Some(value) => value.toString()
        case None => "-"
    }
    let expanded = match (node.expanded) {
        case Some(value) => value.toString()
        case None => "-"
    }
    "role=" + node.role.name() + " label=\"" + escapeText(node.label) + "\"" + " testId=\"" + escapeText(node.testId) +
        "\"" + " id=\"" + escapeText(node.id) + "\"" + " value=\"" + escapeText(node.value) + "\"" + " bounds=(" +
        formatTenths(node.bounds.x) + "," + formatTenths(node.bounds.y) + "," + formatTenths(node.bounds.w) + "," +
        formatTenths(node.bounds.h) + ")" + " enabled=" + node.enabled.toString() + " visible=" + node
        .visible
        .toString() + " focused=" + node.focused.toString() + " checked=" + checked + " selected=" +
        node.selected.toString() + " expanded=" + expanded + " modal=" + node.modal.toString() + " occluded=" +
        node.occluded.toString()
}

public func formatSemanticsSnapshot(nodes: Array<SemanticsNode>): String {
    if (nodes.size == 0) {
        return ""
    }
    var out = ""
    for (node in nodes) {
        out += describeNode(node) + "\n"
    }
    out
}

func ensureDirectory(dir: String): Unit {
    try {
        Directory.create(Path(dir), recursive: true)
    } catch (_: Exception) {
        ()
    }
}

func readTextFile(path: String): ?String {
    try {
        Some(String.fromUtf8(File.readFrom(Path(path))))
    } catch (_: Exception) {
        None
    }
}
