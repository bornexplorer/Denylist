import Carbon.HIToolbox
import Foundation
import Testing
@testable import Denylist

@Suite("Keyboard shortcut rules")
struct ShortcutRuleTests {
    private let b: UInt32 = 11 // the B key
    private func problem(_ label: String, _ modifiers: GlobalShortcut.Modifiers, code: UInt32 = 11) -> GlobalShortcut.Problem? {
        GlobalShortcut.problem(keyCode: code, keyLabel: label, modifiers: modifiers)
    }

    @Test func anyCombinationWithCommandOrControlIsAccepted() {
        #expect(problem("B", [.control, .command]) == nil)
        #expect(problem("B", [.control]) == nil)
        #expect(problem("B", [.control, .option]) == nil)
        #expect(problem("B", [.command, .option]) == nil)
        #expect(problem("J", [.command]) == nil)
        #expect(problem("7", [.control, .shift, .command]) == nil)
        #expect(problem("B", [.control, .option, .shift, .command]) == nil)
    }

    @Test func aModifierIsRequiredAndItMustIncludeCommandOrControl() {
        #expect(problem("B", []) == .needsCommandOrControl)
        #expect(problem("B", [.shift]) == .needsCommandOrControl)
        #expect(problem("B", [.option]) == .needsCommandOrControl)
        #expect(problem("B", [.option, .shift]) == .needsCommandOrControl)
    }

    @Test func standardCommandShortcutsAreRefused() {
        for key in ["C", "V", "X", "Z", "S", "Q", "W", "H", "M", "N", "O", "P", "F", "T", "A", "1", ","] {
            #expect(problem(key, [.command]) == .standardAppShortcut, "⌘\(key)")
        }
        #expect(problem("Z", [.command, .shift]) == .standardAppShortcut)
        #expect(problem("H", [.command, .option]) == .standardAppShortcut)
        // With Control added they are free again.
        #expect(problem("C", [.control, .command]) == nil)
    }

    @Test func letterNumberPunctuationSpaceArrowAndFunctionKeysAreAllowed() {
        #expect(problem("Space", [.control], code: 49) == nil)
        #expect(problem("←", [.control, .option], code: 123) == nil)
        #expect(problem("F5", [.command, .shift], code: 96) == nil)
        #expect(problem(";", [.control]) == nil)
    }

    @Test func otherKeysAreNotAllowed() {
        for label in ["", " ", "\u{1B}", "\t", "\u{F729}", "AB"] {
            #expect(problem(label, [.control, .command], code: 36) == .unsupportedKey, "\(label)")
        }
    }

    @Test func displayShowsModifiersInMenuOrder() {
        let shortcut = GlobalShortcut(keyCode: 11, keyLabel: "b", modifiers: [.command, .shift, .control, .option])
        #expect(shortcut.displayString == "⌃⌥⇧⌘B")
        #expect(GlobalShortcut(keyCode: 49, keyLabel: "Space", modifiers: [.control]).displayString == "⌃SPACE")
        #expect(GlobalShortcut.modifierSymbols([.command, .control]) == "⌃⌘")
    }

    @Test func aShortcutSurvivesBeingSaved() throws {
        let original = GlobalShortcut(keyCode: 11, keyLabel: "B", modifiers: [.control, .command])
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(GlobalShortcut.self, from: data) == original)
    }
}

@Suite("macOS shortcuts")
struct SystemShortcutTests {
    private let entries = [
        SystemShortcuts.Entry(keyCode: 49, carbonModifiers: 256),            // ⌘Space (Spotlight)
        SystemShortcuts.Entry(keyCode: 49, carbonModifiers: 256 | 2048),     // ⌥⌘Space
        SystemShortcuts.Entry(keyCode: 123, carbonModifiers: 8_388_608 | 4096), // fn⌃← (needs fn)
    ]

    @Test func aCombinationMacOSUsesIsFound() {
        #expect(SystemShortcuts.isUsed(keyCode: 49, modifiers: [.command], in: entries))
        #expect(SystemShortcuts.isUsed(keyCode: 49, modifiers: [.command, .option], in: entries))
    }

    @Test func otherCombinationsAreFree() {
        #expect(!SystemShortcuts.isUsed(keyCode: 49, modifiers: [.control], in: entries))
        #expect(!SystemShortcuts.isUsed(keyCode: 11, modifiers: [.command], in: entries))
        // fn is not one of our modifiers, so a shortcut that needs fn never equals ⌃←.
        #expect(!SystemShortcuts.isUsed(keyCode: 123, modifiers: [.control], in: entries))
    }

    @Test func theSystemListCanBeRead() {
        // On a normal Mac some shortcuts are on (Spotlight, Mission Control…); this only checks it doesn't crash.
        _ = SystemShortcuts.enabledEntries()
    }
}

@Suite("Keyboard shortcut tab requests", .serialized)
@MainActor
struct TabRouterTests {
    @Test func aRequestIsTakenOnce() {
        let router = TabRouter()
        #expect(router.take() == nil)
        router.request(.devices)
        #expect(router.take() == .devices)
        #expect(router.take() == nil)
    }

    @Test func askingForTheSameTabTwiceStillChangesTheToken() {
        let router = TabRouter()
        router.request(.block)
        let first = router.token
        _ = router.take()
        router.request(.block)
        #expect(router.token != first)
    }

    @Test func commandNumbersFollowTheTabBarOrder() {
        // ⌘1…⌘5 pick these tabs, left to right.
        #expect(MainView.Tab.barTabs == [.denyList, .allowList, .block, .control, .devices])
    }

    @Test func theShortcutTabCanOnlyBeATabInTheBar() {
        #expect(!MainView.Tab.barTabs.contains(.settings))
        #expect(MainView.Tab.barTabs.contains(.block))
    }
}

@Suite("Hot key registration", .serialized)
@MainActor
struct HotKeyManagerTests {
    /// An unlikely combination, so the test does not disturb anything on the machine running it.
    private let shortcut = GlobalShortcut(keyCode: UInt32(kVK_ANSI_9), keyLabel: "9", modifiers: [.control, .shift, .command])

    @Test func theSameCombinationCannotBeRegisteredTwice() throws {
        let first = HotKeyManager()
        let second = HotKeyManager()
        try first.register(shortcut)
        defer { first.unregister() }

        #expect(throws: HotKeyManager.RegistrationError.alreadyInUse) {
            try second.register(shortcut)
        }
        first.unregister()
        try second.register(shortcut) // free again once the first lets go
        second.unregister()
    }

    /// Regression test for error -9866 (`eventHandlerAlreadyInstalledErr`): a manager that was dropped left its
    /// event handler installed, and a later manager at the same address couldn't install its own.
    @Test func managersCanComeAndGoRepeatedly() throws {
        for _ in 0..<50 {
            let manager = HotKeyManager()
            try manager.register(shortcut)
            manager.unregister()
        }
        // A failed registration must not leave a handler behind either.
        let owner = HotKeyManager()
        try owner.register(shortcut)
        defer { owner.unregister() }
        for _ in 0..<50 {
            let loser = HotKeyManager()
            #expect(throws: HotKeyManager.RegistrationError.alreadyInUse) { try loser.register(shortcut) }
        }
    }

    @Test func registeringNothingUnregisters() throws {
        let manager = HotKeyManager()
        try manager.register(shortcut)
        try manager.register(nil)
        let other = HotKeyManager()
        try other.register(shortcut)
        other.unregister()
    }
}
