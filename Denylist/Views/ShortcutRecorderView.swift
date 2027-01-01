import AppKit
import SwiftUI

/// The "Shortcut" row of the Settings card: one pill that is the whole control.
///
/// - Nothing set: the pill says "Record". Click it, then press the keys.
/// - Recording: the pill turns red and shows the modifier keys as they are held down.
///   Esc cancels, Delete removes the shortcut.
/// - Set: the pill shows the shortcut with a clear icon beside it. Click the shortcut to record another.
///
/// A short note under the row explains the rules, and shows in red why a key press was refused.
struct ShortcutRecorderView: View {
    @Bindable var preferences: AppPreferences

    @State private var isRecording = false
    @State private var monitor: Any?
    /// The modifier keys held down right now, shown while recording.
    @State private var heldModifiers: GlobalShortcut.Modifiers = []
    /// Why the last key press was refused while recording.
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Shortcut")
                Spacer()
                pill
            }
            note
        }
        .animation(.easeInOut(duration: 0.15), value: isRecording)
        .onDisappear { stopRecording() }
    }

    // MARK: Pill

    private var pill: some View {
        HStack(spacing: 6) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(pillText)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(pillTextStyle)
            }
            .buttonStyle(.plain)
            .help(isRecording ? "Click to cancel" : (preferences.openShortcut == nil ? "Record a shortcut" : "Record a different shortcut"))
            .accessibilityLabel("Keyboard shortcut")
            .accessibilityValue(isRecording ? "Recording" : (preferences.openShortcut?.displayString ?? "None"))
            .accessibilityHint(isRecording ? "Stops recording" : "Starts recording")

            if preferences.openShortcut != nil && !isRecording {
                Button {
                    preferences.shortcutError = nil
                    preferences.openShortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove the shortcut")
                .accessibilityLabel("Remove shortcut")
            }
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 96, minHeight: 26)
        .background(isRecording ? Color.red.opacity(0.14) : Color.primary.opacity(0.08), in: Capsule())
        .overlay {
            Capsule().strokeBorder(isRecording ? Color.red : Color.clear, lineWidth: 1.5)
        }
    }

    private var pillText: String {
        if isRecording {
            return heldModifiers.isEmpty ? "Press keys…" : GlobalShortcut.modifierSymbols(heldModifiers) + "…"
        }
        return preferences.openShortcut?.displayString ?? "Record"
    }

    private var pillTextStyle: Color {
        isRecording ? .red : (preferences.openShortcut == nil ? .secondary : .primary)
    }

    // MARK: Note

    /// Grey hint, or the red reason a key press was refused. Never tinted just because recording started.
    @ViewBuilder
    private var note: some View {
        if let message = refusal ?? preferences.shortcutError {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Opens Denylist from any app. Hold at least one modifier key (⌘ or ⌃ required) and press another key. Esc cancels.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Recording

    private func startRecording() {
        refusal = nil
        preferences.shortcutError = nil
        heldModifiers = []
        isRecording = true
        // A local monitor sees key presses meant for this app only, and lets us swallow the combination so
        // it doesn't also trigger a menu command while recording.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            MainActor.assumeIsolated { handle(event) ? nil : event }
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        heldModifiers = []
    }

    /// Returns true when the event was used up by the recorder.
    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = Self.modifiers(from: event.modifierFlags)

        switch event.type {
        case .flagsChanged:
            heldModifiers = modifiers
            return false
        default:
            break
        }

        switch event.keyCode {
        case 53 where modifiers.isEmpty: // Esc
            stopRecording()
            return true
        case 51 where modifiers.isEmpty, 117 where modifiers.isEmpty: // Delete, forward delete
            preferences.shortcutError = nil
            preferences.openShortcut = nil
            stopRecording()
            return true
        default:
            break
        }

        let code = UInt32(event.keyCode)
        let label = GlobalShortcut.namedKeys[code] ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        let shown = GlobalShortcut.display(modifiers: modifiers, keyLabel: label)

        if let problem = GlobalShortcut.problem(keyCode: code, keyLabel: label, modifiers: modifiers) {
            refusal = problem.message(for: shown)
            return true
        }
        if SystemShortcuts.isUsed(keyCode: code, modifiers: modifiers) {
            refusal = GlobalShortcut.Problem.usedByMacOS.message(for: shown)
            return true
        }
        refusal = nil
        // Registering it with the system happens in the app delegate; if another app owns the combination,
        // the shortcut is not kept and `shortcutError` says so.
        preferences.openShortcut = GlobalShortcut(keyCode: code, keyLabel: label, modifiers: modifiers)
        stopRecording()
        return true
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> GlobalShortcut.Modifiers {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var result: GlobalShortcut.Modifiers = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
}
