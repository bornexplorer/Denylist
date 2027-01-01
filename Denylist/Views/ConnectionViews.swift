import AppKit
import SwiftUI

/// Wording for "when was this loaded", shared by the header and the offline banner.
enum Freshness {
    /// "Updated just now", "Updated 5 min ago", "Updated 3 hr ago", or the date for anything older.
    static func updatedText(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "Not updated yet" }
        let seconds = max(now.timeIntervalSince(date), 0)
        switch seconds {
        case ..<60: return "Updated just now"
        case ..<3600: return "Updated \(Int(seconds / 60)) min ago"
        case ..<86_400: return "Updated \(Int(seconds / 3600)) hr ago"
        default: return "Updated \(date.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    /// A clock time for today ("3:42 PM"), or a date and time for an older copy.
    static func savedText(_ date: Date, now: Date = .now) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

extension EnvironmentValues {
    /// Set by the Dock window, which shows one offline banner above the tab title; the banners inside
    /// the tabs then stay hidden.
    @Entry var hidesOfflineBanner = false
}

extension EnvironmentValues {
    /// The Dock window shows a Deny or Allow tab's description under its search field (there is no title
    /// above it). Nil means no description, which is how the popover shows them.
    @Entry var tabDescription: String?
}

/// The tab description and a divider, shown right under the search field when the window provides one.
struct TabDescription: View {
    @Environment(\.tabDescription) private var text

    var body: some View {
        if let text {
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            }
        }
    }
}

/// A slim strip that says the Mac can't reach NextDNS, instead of a blocking error. It sits above content that
/// stays usable (the last loaded data) and offers Retry.
struct OfflineBanner: View {
    /// When the data on screen was last loaded; nil when there is nothing to show.
    var savedAt: Date?
    var isRetrying = false
    let retry: () -> Void

    @Environment(\.hidesOfflineBanner) private var isHidden

    private var message: String {
        guard let savedAt else { return "Offline. Couldn’t reach NextDNS." }
        return "Offline. Showing data from \(Freshness.savedText(savedAt))."
    }

    var body: some View {
        if !isHidden { banner }
    }

    private var banner: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .accessibilityHidden(true)
            Text(message)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if isRetrying { ProgressView().controlSize(.small) }
            Button("Retry", action: retry)
                .buttonStyle(.borderless)
                .disabled(isRetrying)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
}

/// Shown instead of an empty list when the first load failed because the Mac is offline and nothing was saved.
struct OfflineEmptyState: View {
    var body: some View {
        ContentUnavailableView("You’re Offline", systemImage: "wifi.slash",
                               description: Text("Connect to the internet, then click Retry."))
    }
}

/// "Updated 2 min ago" with a refresh icon, in the header. Click to reload the current tab (⌘R).
/// It turns into a spinner while loading, and shows an offline icon when the last reload couldn't connect.
struct RefreshStatus: View {
    let lastUpdated: Date?
    let isLoading: Bool
    let isOffline: Bool
    /// Dock window style: the text first, then a larger icon on a blue disc. Off keeps the compact
    /// popover style (small icon before the text).
    var prominent = false
    /// While ⌘ is held the window style shows the shortcut letter (R) in place of the refresh arrow.
    var showsShortcut = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: prominent ? 6 : 4) {
                if !prominent { icon }
                // The wording is recomputed every few seconds so "just now" ages into "1 min ago".
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text(isLoading ? "Updating…" : Freshness.updatedText(lastUpdated, now: context.date))
                        .monospacedDigit()
                }
                if prominent { icon }
            }
            .font(prominent ? .system(size: 13) : .caption)
            .foregroundStyle(isOffline ? Color.orange : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Ignore clicks while loading. The window style does it without the dimming a disabled button gets,
        // so its spinner stays bright.
        .disabled(isLoading && !prominent)
        .allowsHitTesting(!(isLoading && prominent))
        .help("Refresh (⌘R)")
        .accessibilityLabel("Refresh")
        .accessibilityHint("Reloads this tab")
    }

    /// A spinner while loading, an offline symbol when the last reload couldn't connect, else the refresh arrow.
    @ViewBuilder
    private var icon: some View {
        if prominent {
            ZStack {
                Circle().fill(isOffline ? Color.orange : Color.blue)
                if isLoading {
                    ProgressView().controlSize(.mini).colorScheme(.dark)
                } else if showsShortcut {
                    Text("R")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: isOffline ? "wifi.slash" : "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        // The arrow's weight sits slightly low and to the left of its outline; this evens out the
                        // padding on all sides (measured on a magnified render).
                        .offset(x: isOffline ? 0 : 0.3, y: isOffline ? 0 : -0.4)
                }
            }
            .frame(width: 18, height: 18)
        } else {
            ZStack {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isOffline ? "wifi.slash" : "arrow.clockwise")
                        .font(.caption2.weight(.semibold))
                }
            }
            .frame(width: 12, height: 12)
        }
    }
}

/// Tells the views whether the Command key is held, so the tabs can show their ⌘1–⌘5 numbers only then.
/// Uses a local event monitor: it sees this app's own key events only, never other apps' keystrokes, and
/// needs no permission.
@MainActor
@Observable
final class CommandKeyMonitor {
    private(set) var isHeld = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.command)
            MainActor.assumeIsolated { self?.isHeld = held }
            return event
        }
        // Letting go of ⌘ in another window or app never reaches us, so hide the numbers when we lose focus.
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isHeld = false }
            })
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        isHeld = false
    }
}

/// Copies text to the clipboard (used by the "Copy Domain" menu items).
enum Clipboard {
    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

extension View {
    /// An invisible button that only exists to carry a keyboard shortcut for the view it is attached to.
    func hiddenShortcut(_ title: String, key: KeyEquivalent, modifiers: EventModifiers = .command,
                        action: @escaping () -> Void) -> some View {
        background {
            Button(title, action: action)
                .keyboardShortcut(key, modifiers: modifiers)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}
