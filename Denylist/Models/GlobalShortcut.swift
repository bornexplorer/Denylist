import Foundation

/// A system-wide keyboard shortcut that opens the app, plus the rules a shortcut must follow.
///
/// The rules, and why:
/// - It needs a **modifier key, and ⌘ or ⌃ must be one of them.** A shortcut with only ⇧ or ⌥ would be
///   typed as a character (and macOS no longer delivers those as hot keys).
/// - The key is a letter, number, punctuation key, Space, an arrow key or a function key.
/// - A few ⌘ combinations are what nearly every app's menus use (Copy, Save, Quit…). A global shortcut
///   would take them away everywhere, so they are refused.
///
/// Whether macOS or another app already uses the combination can't be known from the combination alone;
/// `SystemShortcuts` and the hot key registration check that.
struct GlobalShortcut: Codable, Equatable, Sendable {
    struct Modifiers: OptionSet, Codable, Sendable {
        let rawValue: UInt8
        static let control = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let shift = Modifiers(rawValue: 1 << 2)
        static let command = Modifiers(rawValue: 1 << 3)
    }

    /// Why a combination can't be used.
    enum Problem: Equatable, Sendable {
        /// No modifier, or only ⇧ and/or ⌥.
        case needsCommandOrControl
        /// Not a key a shortcut can use.
        case unsupportedKey
        /// A standard ⌘ shortcut that most apps use in their menus.
        case standardAppShortcut
        /// macOS uses it (System Settings > Keyboard > Keyboard Shortcuts).
        case usedByMacOS
        /// Another app registered it first.
        case usedByAnotherApp

        func message(for shortcut: String) -> String {
            switch self {
            case .needsCommandOrControl:
                "Hold at least one modifier key while you press the key. Include ⌘ or ⌃, because ⇧ and ⌥ alone would interfere with typing."
            case .unsupportedKey:
                "That key can’t be used. Choose a letter, number, punctuation key, Space, an arrow key, or a function key."
            case .standardAppShortcut:
                "\(shortcut) is a standard shortcut in most apps. Choose a different shortcut."
            case .usedByMacOS:
                "\(shortcut) is already used by macOS. Choose a different shortcut."
            case .usedByAnotherApp:
                "\(shortcut) is already used by another app. Choose a different shortcut."
            }
        }
    }

    /// The physical key (a virtual key code), which is what the system hot key registration needs.
    var keyCode: UInt32
    /// What to show for the key: the character on the keycap in the user's layout ("B", "7"), or a name
    /// such as "Space", "←" or "F5".
    var keyLabel: String
    var modifiers: Modifiers

    /// "⌃⌘B": the modifiers in the order macOS menus show them, then the key.
    var displayString: String { Self.display(modifiers: modifiers, keyLabel: keyLabel) }

    static func display(modifiers: Modifiers, keyLabel: String) -> String {
        modifierSymbols(modifiers) + keyLabel.uppercased()
    }

    static func modifierSymbols(_ modifiers: Modifiers) -> String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text
    }

    // MARK: Keys

    /// Keys that have no character of their own, by virtual key code.
    static let namedKeys: [UInt32: String] = [
        49: "Space", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    // MARK: Rules

    /// ⌘ combinations that apps use in their menus: refused (letters and digits are upper case here).
    private static let standardCommand: Set<String> = [
        "A", "C", "V", "X", "Z", "S", "P", "N", "O", "W", "Q", "H", "M", "F", "T", "R", "B", "I", "U", ",",
        "1", "2", "3", "4", "5", "6", "7", "8", "9", "0",
    ]
    private static let standardCommandShift: Set<String> = ["Z", "S", "N", "T", "P", "G"]
    private static let standardCommandOption: Set<String> = ["H", "M", "W"]

    /// Checks a pressed combination against the rules. Returns `nil` when it is fine to use.
    static func problem(keyCode: UInt32, keyLabel: String, modifiers: Modifiers) -> Problem? {
        let key = keyLabel.uppercased()
        if namedKeys[keyCode] == nil {
            guard key.count == 1, let character = key.first,
                  character.isLetter || character.isNumber || character.isPunctuation || character.isSymbol else {
                return .unsupportedKey
            }
        }
        guard modifiers.contains(.command) || modifiers.contains(.control) else { return .needsCommandOrControl }

        if !modifiers.contains(.control) {
            let standard: Set<String>? = switch modifiers {
            case [.command]: standardCommand
            case [.command, .shift]: standardCommandShift
            case [.command, .option]: standardCommandOption
            default: nil
            }
            if standard?.contains(key) == true { return .standardAppShortcut }
        }
        return nil
    }
}
