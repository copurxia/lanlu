package cui.input

public struct KeyModifiers {
    public let raw: UInt16
    public let shift: Bool
    public let ctrl: Bool
    public let alt: Bool
    public let gui: Bool
    public let command: Bool
    public let capsLock: Bool
    public let numLock: Bool
    public let mode: Bool
    public let scrollLock: Bool
    public let level5: Bool

    public init(mask: UInt16) {
        this.raw = mask
        this.shift = modifierMaskHas(mask, SDL_KMOD_LSHIFT) || modifierMaskHas(mask, SDL_KMOD_RSHIFT)
        this.ctrl = modifierMaskHas(mask, SDL_KMOD_LCTRL) || modifierMaskHas(mask, SDL_KMOD_RCTRL)
        this.alt = modifierMaskHas(mask, SDL_KMOD_LALT) || modifierMaskHas(mask, SDL_KMOD_RALT)
        this.gui = modifierMaskHas(mask, SDL_KMOD_LGUI) || modifierMaskHas(mask, SDL_KMOD_RGUI)
        this.command = ctrl || gui
        this.capsLock = modifierMaskHas(mask, SDL_KMOD_CAPS)
        this.numLock = modifierMaskHas(mask, SDL_KMOD_NUM)
        this.mode = modifierMaskHas(mask, SDL_KMOD_MODE)
        this.scrollLock = modifierMaskHas(mask, SDL_KMOD_SCROLL)
        this.level5 = modifierMaskHas(mask, SDL_KMOD_LEVEL5)
    }
}

private var modifierOverride: ?KeyModifiers = None
// 平台事件携带的最近一次修饰键状态（LWP 键事件）；LWP 路径没有 SDL 输入状态，
// Keyboard.modifiers() 之前读 SDL_GetModState 恒为 0，导致 Shift/Ctrl 组合键失效。
private var platformModifiers: ?KeyModifiers = None

public class Keyboard {
    public static func modifiers(): KeyModifiers {
        match (modifierOverride) {
            case Some(value) => value
            case None =>
                match (platformModifiers) {
                    case Some(value) => value
                    case None => KeyModifiers(unsafe { SDL_GetModState() })
                }
        }
    }

    /** Records the modifier snapshot shipped by the platform with each key event (LWP shell). */
    public static func setPlatformModifiers(mask: UInt16): Unit {
        platformModifiers = Some(KeyModifiers(mask))
    }

    public static func clearPlatformModifiers(): Unit {
        platformModifiers = None
    }

    /**
     * Test hook for deterministic simulated input: overrides the modifier state reported
     * while events are dispatched. Call clearModifiersOverride() to restore the real state.
     */
    public static func overrideModifiers(
        shift!: Bool = false,
        ctrl!: Bool = false,
        alt!: Bool = false,
        gui!: Bool = false
    ): Unit {
        var mask: UInt16 = 0
        if (shift) {
            mask = mask | SDL_KMOD_LSHIFT
        }
        if (ctrl) {
            mask = mask | SDL_KMOD_LCTRL
        }
        if (alt) {
            mask = mask | SDL_KMOD_LALT
        }
        if (gui) {
            mask = mask | SDL_KMOD_LGUI
        }
        modifierOverride = Some(KeyModifiers(mask))
    }

    public static func clearModifiersOverride(): Unit {
        modifierOverride = None
    }
}

internal func modifierMaskHas(mask: UInt16, flag: UInt16): Bool {
    (mask & flag) != UInt16(0)
}
