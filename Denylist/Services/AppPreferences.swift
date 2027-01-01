import Foundation
import Observation

/// Where the app's UI lives.
enum AppMode: String, CaseIterable, Identifiable {
    /// Menubar icon with a popover; no Dock icon and no window.
    case menuBar
    /// A regular app: Dock icon and one window; no menubar icon.
    case window
    var id: Self { self }

    var label: String {
        switch self {
        case .menuBar: "Menu bar"
        case .window: "Windowed app"
        }
    }
}

/// How long a deleted domain waits in the Trash before it is removed for good.
enum TrashRetention: Int, CaseIterable, Identifiable {
    case day = 1
    case week = 7
    case month = 30
    var id: Self { self }

    var days: Int { rawValue }

    /// For menus and sentences: "1 day", "1 week", "1 month".
    var label: String {
        switch self {
        case .day: "1 day"
        case .week: "1 week"
        case .month: "1 month"
        }
    }

    /// Used when nothing valid is saved, and what earlier versions always did.
    static let standard = TrashRetention.month
}

/// Non-sensitive user preferences, stored in the app's own preferences plist.
@Observable
final class AppPreferences {
    private static let confirmDeleteKey = "confirmBeforeDeleting"
    private static let appModeKey = "appMode"
    private static let trashRetentionKey = "trashRetentionDays"
    private static let quitOnCloseKey = "quitWhenWindowCloses"
    private static let shortcutKey = "openShortcut"
    private static let shortcutTabKey = "shortcutTab"

    private static let checkForUpdatesKey = "checkForUpdates"
    private static let lastUpdateCheckKey = "lastUpdateCheck"

    /// Look for a newer release on GitHub once a day, in the background (on by default).
    var checkForUpdates: Bool {
        didSet { UserDefaults.standard.set(checkForUpdates, forKey: Self.checkForUpdatesKey) }
    }

    /// When the automatic check last ran.
    var lastUpdateCheck: Date? {
        didSet { UserDefaults.standard.set(lastUpdateCheck, forKey: Self.lastUpdateCheckKey) }
    }

    /// Dock mode only: quit the app when its window is closed, instead of staying in the Dock.
    var quitWhenWindowCloses: Bool {
        didSet { UserDefaults.standard.set(quitWhenWindowCloses, forKey: Self.quitOnCloseKey) }
    }

    /// Called after the user picks a different mode, so the app delegate can move the UI.
    @ObservationIgnored var onAppModeChange: ((AppMode) -> Void)?

    /// Dock app with a window (default, including on first launch) or menu bar app.
    var appMode: AppMode {
        didSet {
            guard appMode != oldValue else { return }
            UserDefaults.standard.set(appMode.rawValue, forKey: Self.appModeKey)
            onAppModeChange?(appMode)
        }
    }

    /// Ask for confirmation before deleting domains (on by default).
    var confirmBeforeDeleting: Bool {
        didSet { UserDefaults.standard.set(confirmBeforeDeleting, forKey: Self.confirmDeleteKey) }
    }

    /// How long deleted domains stay in the Trash (1 month by default).
    var trashRetention: TrashRetention {
        didSet {
            guard trashRetention != oldValue else { return }
            UserDefaults.standard.set(trashRetention.rawValue, forKey: Self.trashRetentionKey)
            onTrashRetentionChange?(trashRetention)
        }
    }

    /// Called after the user picks another period, so the Trash can apply it.
    @ObservationIgnored var onTrashRetentionChange: ((TrashRetention) -> Void)?

    /// The system-wide shortcut that opens the app, if the user set one. Saved as JSON.
    var openShortcut: GlobalShortcut? {
        didSet {
            guard openShortcut != oldValue else { return }
            if let openShortcut, let data = try? JSONEncoder().encode(openShortcut) {
                UserDefaults.standard.set(data, forKey: Self.shortcutKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.shortcutKey)
            }
            onShortcutChange?(openShortcut)
        }
    }

    /// Why the last shortcut couldn't be used (for example another app owns it); shown under the recorder.
    var shortcutError: String?

    /// Called after the shortcut changes, so the app delegate can register it with the system.
    @ObservationIgnored var onShortcutChange: ((GlobalShortcut?) -> Void)?

    /// The tab the shortcut opens the app to.
    var shortcutTab: MainView.Tab {
        didSet { UserDefaults.standard.set(shortcutTab.rawValue, forKey: Self.shortcutTabKey) }
    }

    init() {
        // The first-tab option was removed; forget the value an earlier version may have saved.
        UserDefaults.standard.removeObject(forKey: "startTab")
        confirmBeforeDeleting = UserDefaults.standard.object(forKey: Self.confirmDeleteKey) as? Bool ?? true
        trashRetention = TrashRetention(rawValue: UserDefaults.standard.integer(forKey: Self.trashRetentionKey)) ?? .standard
        checkForUpdates = UserDefaults.standard.object(forKey: Self.checkForUpdatesKey) as? Bool ?? true
        lastUpdateCheck = UserDefaults.standard.object(forKey: Self.lastUpdateCheckKey) as? Date
        quitWhenWindowCloses = UserDefaults.standard.bool(forKey: Self.quitOnCloseKey)
        appMode = UserDefaults.standard.string(forKey: Self.appModeKey).flatMap(AppMode.init(rawValue:)) ?? .window
        openShortcut = UserDefaults.standard.data(forKey: Self.shortcutKey)
            .flatMap { try? JSONDecoder().decode(GlobalShortcut.self, from: $0) }
            // A saved shortcut that no longer passes the rules (an older build) is dropped.
            .flatMap { GlobalShortcut.problem(keyCode: $0.keyCode, keyLabel: $0.keyLabel, modifiers: $0.modifiers) == nil ? $0 : nil }
        let savedTab = UserDefaults.standard.string(forKey: Self.shortcutTabKey).flatMap(MainView.Tab.init(rawValue:))
        shortcutTab = savedTab.flatMap { MainView.Tab.barTabs.contains($0) ? $0 : nil } ?? .denyList
    }
}
