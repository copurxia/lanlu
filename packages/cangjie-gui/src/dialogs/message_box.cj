package cui.dialogs

import cui.base.SdlWindow

public enum MessageBoxKind {
    | Error
    | Warning
    | Information
}

public enum MessageBoxButtonOrder {
    | PlatformDefault
    | LeftToRight
    | RightToLeft
}

public struct MessageBoxButton {
    public let id: Int32
    public let label: String
    public let returnKeyDefault: Bool
    public let escapeKeyDefault: Bool

    public init(
        label: String,
        id!: Int32,
        returnKeyDefault!: Bool = false,
        escapeKeyDefault!: Bool = false
    ) {
        this.id = id
        this.label = label
        this.returnKeyDefault = returnKeyDefault
        this.escapeKeyDefault = escapeKeyDefault
    }
}

public struct MessageBoxColor {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        this.r = r
        this.g = g
        this.b = b
    }
}

public struct MessageBoxColorScheme {
    public let background: MessageBoxColor
    public let text: MessageBoxColor
    public let buttonBorder: MessageBoxColor
    public let buttonBackground: MessageBoxColor
    public let buttonSelected: MessageBoxColor

    public init(
        background: MessageBoxColor,
        text: MessageBoxColor,
        buttonBorder: MessageBoxColor,
        buttonBackground: MessageBoxColor,
        buttonSelected: MessageBoxColor
    ) {
        this.background = background
        this.text = text
        this.buttonBorder = buttonBorder
        this.buttonBackground = buttonBackground
        this.buttonSelected = buttonSelected
    }
}

public struct MessageBoxOptions {
    public var title: String
    public var message: String
    public var kind: MessageBoxKind
    public var buttons: Array<MessageBoxButton>
    public var buttonOrder: MessageBoxButtonOrder
    public var colorScheme: ?MessageBoxColorScheme

    public init(title: String, message: String) {
        this.title = title
        this.message = message
        this.kind = MessageBoxKind.Information
        this.buttons = [MessageBoxButton("OK", id: 0, returnKeyDefault: true, escapeKeyDefault: true)]
        this.buttonOrder = MessageBoxButtonOrder.PlatformDefault
        this.colorScheme = None
    }
}

/**
 * P5：SDL 原生消息框已移除；系统消息框桥尚未接入时保留 API 为空操作。
 */
public func showSimpleMessageBox(
    title: String,
    message: String,
    kind!: MessageBoxKind = MessageBoxKind.Information,
    window!: ?SdlWindow = None
): Unit {
    ()
}

/**
 * Throws `CuiException` when options are invalid.
 * P5：SDL 原生消息框已移除；无系统桥时按默认按钮（回车/ESC/首个）返回。
 */
public func showMessageBox(options: MessageBoxOptions, window!: ?SdlWindow = None): Int32 {
    ensureMessageBoxOptions(options)
    for (button in options.buttons) {
        if (button.returnKeyDefault) {
            return button.id
        }
    }
    for (button in options.buttons) {
        if (button.escapeKeyDefault) {
            return button.id
        }
    }
    options.buttons[0].id
}
