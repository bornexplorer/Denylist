import Carbon.HIToolbox
import Foundation

/// Registers one system-wide hot key with the Carbon hot key API (`RegisterEventHotKey`).
///
/// This is the standard way for a sandboxed Mac app to get a global shortcut: it needs no entitlement and
/// no Accessibility or Input Monitoring permission, and the system only tells the app about the one
/// combination that was registered (it never sees other keystrokes). If another app already owns the
/// combination, registering fails and the caller says so.
@MainActor
final class HotKeyManager {
    enum RegistrationError: Error, Equatable {
        /// Another app (or macOS) already uses this combination.
        case alreadyInUse
        case failed(OSStatus)
    }

    /// Called on the main thread when the registered shortcut is pressed.
    var onTrigger: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// "DNYL" as a four-character code, to recognise our own hot key.
    private static let signature: OSType = 0x444E_594C

    /// Replaces any earlier registration with this shortcut. Pass `nil` to unregister.
    func register(_ shortcut: GlobalShortcut?) throws {
        unregister()
        guard let shortcut else { return }
        try installHandlerIfNeeded()

        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, Self.carbonModifiers(shortcut.modifiers), id,
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else {
            // Don't leave the handler behind: it points at this object, which may be freed soon.
            unregister()
            throw status == OSStatus(eventHotKeyExistsErr) ? RegistrationError.alreadyInUse
                                                          : RegistrationError.failed(status)
        }
        hotKeyRef = reference
    }

    /// Releases the hot key and removes the event handler. The handler holds an unretained pointer to
    /// this object, so it must not outlive it. A handler left behind pointed at freed memory, and a
    /// new manager created at the same address then failed to install its own (error -9866,
    /// `eventHandlerAlreadyInstalledErr`), which made global shortcuts unreliable.
    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }

    // MARK: Event handler

    private func installHandlerIfNeeded() throws {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyCallback, 1, &spec,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw RegistrationError.failed(status) }
        handlerRef = handler
    }

    fileprivate func hotKeyPressed() {
        onTrigger?()
    }

    private static func carbonModifiers(_ modifiers: GlobalShortcut.Modifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }
}

/// The C callback for hot key events. Carbon delivers these on the main thread.
nonisolated private func hotKeyCallback(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { manager.hotKeyPressed() }
    return noErr
}
