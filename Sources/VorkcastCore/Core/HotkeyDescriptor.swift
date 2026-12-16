import AppKit
import Carbon
import Foundation

/// Describes a global Carbon hotkey (key code + Carbon modifier mask + human label).
public struct HotkeyDescriptor: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    public var keyDisplay: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, keyDisplay: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyDisplay = keyDisplay
    }

    public static let defaultOptionSpace = HotkeyDescriptor(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(optionKey),
        keyDisplay: "Space"
    )

    public static let commandShiftSpace = HotkeyDescriptor(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        keyDisplay: "Space"
    )

    public static let controlSpace = HotkeyDescriptor(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(controlKey),
        keyDisplay: "Space"
    )

    public static let optionV = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(optionKey),
        keyDisplay: "V"
    )

    public static let defaultShortcutsOverlay = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_K),
        carbonModifiers: UInt32(optionKey | cmdKey),
        keyDisplay: "K"
    )

    public static let optionShiftSlash = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_Slash),
        carbonModifiers: UInt32(optionKey | shiftKey),
        keyDisplay: "/"
    )

    public static let controlShiftSlash = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_Slash),
        carbonModifiers: UInt32(controlKey | shiftKey),
        keyDisplay: "/"
    )

    public static let optionSlash = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_Slash),
        carbonModifiers: UInt32(optionKey),
        keyDisplay: "/"
    )

    public static let defaultClipboard = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(optionKey | cmdKey),
        keyDisplay: "V"
    )

    public static let optionShiftV = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(optionKey | shiftKey),
        keyDisplay: "V"
    )

    public static let commandShiftV = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        keyDisplay: "V"
    )

    public static let controlShiftV = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(controlKey | shiftKey),
        keyDisplay: "V"
    )

    public static let defaultLauncher = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_P),
        carbonModifiers: UInt32(optionKey | cmdKey),
        keyDisplay: "P"
    )

    public static let optionShiftP = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_P),
        carbonModifiers: UInt32(optionKey | shiftKey),
        keyDisplay: "P"
    )

    public static let controlShiftP = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_P),
        carbonModifiers: UInt32(controlKey | shiftKey),
        keyDisplay: "P"
    )

    public static let presets: [(label: String, descriptor: HotkeyDescriptor)] = [
        ("⌥ Space (默认)", .defaultOptionSpace),
        ("⌘⇧ Space", .commandShiftSpace),
        ("⌃ Space", .controlSpace),
        ("⌥ V", .optionV)
    ]

    public static let shortcutsPresets: [(label: String, descriptor: HotkeyDescriptor)] = [
        ("⌥⌘ K (默认)", .defaultShortcutsOverlay),
        ("⌥⇧ /", .optionShiftSlash),
        ("⌃⇧ /", .controlShiftSlash),
        ("⌥ /", .optionSlash)
    ]

    public static let clipboardPresets: [(label: String, descriptor: HotkeyDescriptor)] = [
        ("⌥⌘ V (默认)", .defaultClipboard),
        ("⌥⇧ V", .optionShiftV),
        ("⌘⇧ V", .commandShiftV),
        ("⌃⇧ V", .controlShiftV)
    ]

    public static let launcherPresets: [(label: String, descriptor: HotkeyDescriptor)] = [
        ("⌥⌘ P (默认)", .defaultLauncher),
        ("⌥⇧ P", .optionShiftP),
        ("⌃⇧ P", .controlShiftP)
    ]

    /// Formats modifiers in standard macOS order (⌃⌥⇧⌘) followed by the key name.
    public var displayString: String {
        var symbols = ""
        if carbonModifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
        return "\(symbols)\(keyDisplay)"
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        return mask
    }

    public static func from(event: NSEvent) -> HotkeyDescriptor? {
        let modifiers = carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        guard modifiers != 0 else { return nil }
        let code = UInt32(event.keyCode)
        // Ignore pure modifier key presses.
        let modifierKeyCodes: Set<UInt32> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard !modifierKeyCodes.contains(code) else { return nil }
        let display = keyDisplayName(for: code, fallbackCharacters: event.charactersIgnoringModifiers)
        return HotkeyDescriptor(keyCode: code, carbonModifiers: modifiers, keyDisplay: display)
    }

    public static func keyDisplayName(for keyCode: UInt32, fallbackCharacters: String? = nil) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Grave: return "`"
        default:
            if let chars = fallbackCharacters?.trimmingCharacters(in: .whitespacesAndNewlines), !chars.isEmpty {
                return chars.uppercased()
            }
            return "Key(\(keyCode))"
        }
    }
}
