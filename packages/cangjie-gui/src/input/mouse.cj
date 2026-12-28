package cui.input

import cui.base.normalizedScale

public struct MouseState {
    public let x: Float32
    public let y: Float32
    public let left: Bool
    public let middle: Bool
    public let right: Bool
    public let buttons: UInt32

    public init(x: Float32, y: Float32, left: Bool, middle: Bool, right: Bool, buttons: UInt32) {
        this.x = x
        this.y = y
        this.left = left
        this.middle = middle
        this.right = right
        this.buttons = buttons
    }
}

public class Mouse {
    public static func state(scale!: Float32 = 1.0): MouseState {
        // P5：SDL 输入运行时已移除；鼠标状态由 L 层 pointer 事件驱动，这里保留
        // API 并返回中性状态。
        let safeScale = normalizedScale(scale)
        MouseState(0.0 / safeScale, 0.0 / safeScale, false, false, false, UInt32(0))
    }

    public static func capture(enabled: Bool): Unit {
        // P5：无 SDL 窗口，不捕获鼠标；L 层按需处理指针捕获。
        ()
    }
}
