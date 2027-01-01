import Carbon.HIToolbox
import Foundation

/// The keyboard shortcuts macOS itself has switched on (Spotlight, Mission Control, screenshots, input
/// sources, window tiling…), read from the system's own list. A global shortcut that matches one of them
/// would never reach this app, or would break the system feature, so it is refused up front.
///
/// This only knows about macOS's shortcuts. Whether another app already took a combination is found out
/// by registering it (see `HotKeyManager`): macOS lets only one app own a global hot key, and the second
/// one to ask is refused.
enum SystemShortcuts {
    /// One enabled system shortcut: a virtual key code and Carbon modifier bits.
    struct Entry: Equatable {
        let keyCode: Int
        let carbonModifiers: Int
    }

    /// The modifier bits we compare. Entries that need other modifiers (such as fn) can't equal ours.
    private static let comparedBits = cmdKey | shiftKey | optionKey | controlKey

    /// All enabled system shortcuts, or an empty list if the system doesn't hand them out.
    static func enabledEntries() -> [Entry] {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr, let array = unmanaged?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return array.compactMap { item in
            guard item[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = (item[kHISymbolicHotKeyCode as String] as? NSNumber)?.intValue,
                  let modifiers = (item[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.intValue else { return nil }
            return Entry(keyCode: code, carbonModifiers: modifiers)
        }
    }

    /// Whether macOS already uses this combination.
    static func isUsed(keyCode: UInt32, modifiers: GlobalShortcut.Modifiers, in entries: [Entry] = enabledEntries()) -> Bool {
        let bits = carbonModifiers(modifiers)
        return entries.contains { entry in
            entry.keyCode == Int(keyCode) && entry.carbonModifiers == bits
        }
    }

    static func carbonModifiers(_ modifiers: GlobalShortcut.Modifiers) -> Int {
        var result = 0
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        if modifiers.contains(.command) { result |= cmdKey }
        return result & comparedBits
    }
}
