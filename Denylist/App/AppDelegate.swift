import AppKit
import SwiftUI

/// Owns the app's UI, in one of two modes (see `AppMode`): a menubar status item whose popover
/// is toggled by clicking the icon, or a regular Dock app with a single window.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let settings = SettingsStore()
    private let groups = GroupStore()
    private let preferences = AppPreferences()
    private let launchAtLogin = LaunchAtLoginManager()
    private let logs = LogStore()
    private let updates = UpdateChecker()
    private let recentlyDeleted = RecentlyDeletedStore()
    /// Notes on domains and groups; `attachStores` points it at the active profile's file.
    private let notes = NoteStore(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: ""))
    private let router = TabRouter()
    private let hotKey = HotKeyManager()
    private lazy var viewModel = DenylistViewModel(settings: settings, groups: groups, logs: logs,
                                                   recentlyDeleted: recentlyDeleted, notes: notes, cache: ListCache())

    private lazy var allowlist = AllowlistViewModel(settings: settings, logs: logs, notes: notes, cache: ListCache())
    private lazy var parental = ParentalViewModel(settings: settings, logs: logs)
    private lazy var security = SecurityViewModel(settings: settings, logs: logs)
    /// Control & Security loads its categories lazily, when the user opens them.
    private lazy var control = ControlViewModel(parental: parental, security: security)
    private lazy var devices = DevicesViewModel(settings: settings, logs: logs)

    /// Lists and switches profiles. After a switch it clears every tab and reloads it for the new profile.
    private lazy var profiles = ProfilesViewModel(settings: settings, groups: groups,
                                                  recentlyDeleted: recentlyDeleted, notes: notes, logs: logs) { [weak self] in
        guard let self else { return }
        viewModel.reset()
        allowlist.reset()
        control.reset() // clears parental + security; open categories reload themselves
        devices.reset()
        async let deny: Void = viewModel.refresh()
        async let allow: Void = allowlist.refresh()
        async let devicesLoad: Void = devices.refresh()
        _ = await (deny, allow, devicesLoad)
    }

    /// Only exists in menu bar mode.
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    /// Only exists in Dock mode.
    private var window: NSWindow?
    private var globalClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Load the active profile's groups and Trash (adopts the pre-multi-profile files once).
        profiles.attachStores()
        // Refresh the profile list so the switcher is up to date (and populated for existing installs).
        Task { @MainActor [profiles] in await profiles.refresh() }
        preferences.onAppModeChange = { [weak self] mode in
            // Defer: the change comes from a control inside the very UI that is about to be torn down.
            Task { @MainActor [weak self] in self?.apply(mode) }
        }
        apply(preferences.appMode)

        hotKey.onTrigger = { [weak self] in self?.openFromShortcut() }
        recentlyDeleted.retentionDays = preferences.trashRetention.days
        preferences.onTrashRetentionChange = { [weak self] retention in self?.recentlyDeleted.retentionDays = retention.days }
        preferences.onShortcutChange = { [weak self] shortcut in self?.registerShortcut(shortcut) }
        registerShortcut(preferences.openShortcut)
        checkForUpdatesIfDue()
    }

    /// The quiet background check: at most once a day, and never when the user turned it off.
    private func checkForUpdatesIfDue() {
        guard preferences.checkForUpdates else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let checkedAt = await updates.checkIfDue(lastCheck: preferences.lastUpdateCheck) {
                preferences.lastUpdateCheck = checkedAt
            }
        }
    }

    // MARK: Keyboard shortcut

    /// The shortcut the system is holding for us right now.
    private var activeShortcut: GlobalShortcut?

    /// Registers the shortcut with the system. macOS gives a global shortcut to one app only, so if another
    /// app already has it, registering fails: the previous shortcut stays in place and the reason is shown
    /// under the recorder in Settings. Nothing is shown when it works.
    private func registerShortcut(_ shortcut: GlobalShortcut?) {
        guard shortcut != activeShortcut else { return }
        do {
            try hotKey.register(shortcut)
            activeShortcut = shortcut
            preferences.shortcutError = nil
        } catch {
            let text = shortcut?.displayString ?? "That shortcut"
            preferences.shortcutError = error as? HotKeyManager.RegistrationError == .alreadyInUse
                ? GlobalShortcut.Problem.usedByAnotherApp.message(for: text)
                : "\(text) couldn’t be set. Choose a different shortcut."
            // Registering replaced the old shortcut; put it back and show the real state in Settings.
            try? hotKey.register(activeShortcut)
            preferences.openShortcut = activeShortcut
        }
    }

    /// The shortcut was pressed: open the app to the chosen tab (menu bar: toggle the popover).
    private func openFromShortcut() {
        switch preferences.appMode {
        case .menuBar:
            guard let button = statusItem?.button else { return }
            dismissLaunchHint()
            if popover.isShown {
                closePopover()
            } else {
                router.request(preferences.shortcutTab)
                togglePopover(relativeTo: button)
            }
        case .window:
            router.request(preferences.shortcutTab)
            showWindow()
        }
    }

    // MARK: Mode

    /// Moves the UI to the chosen mode: tears down the other one, sets the activation policy
    /// (the app ships as an agent app, `LSUIElement`, so Dock mode must switch to a regular app).
    private func apply(_ mode: AppMode) {
        switch mode {
        case .menuBar:
            closeWindow()
            NSApp.setActivationPolicy(.accessory)
            guard statusItem == nil else { return }
            configureStatusItem()
            configurePopover()
            showLaunchHint() // also shows where the app went after switching from Dock mode
        case .window:
            dismissLaunchHint()
            if popover.isShown { closePopover() }
            removeStatusItem()
            NSApp.setActivationPolicy(.regular)
            showWindow()
        }
    }

    private func showWindow() {
        if window == nil {
            // The window's size is set explicitly below, not derived from the SwiftUI content.
            let content = makeContent(layout: .window)
            content.sizingOptions = []
            let window = NSWindow(contentViewController: content)
            window.setContentSize(MainView.windowSize)
            // Seamless title bar: the app's own top bar sits where the title would be.
            window.title = "Denylist" // still used by Mission Control and the Window menu
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("DenylistDockWindow")
            if !window.setFrameUsingName("DenylistDockWindow") { window.center() }
            window.setContentSize(MainView.windowSize) // a frame saved by an older build may differ
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func closeWindow() {
        guard let window else { return }
        self.window = nil
        window.delegate = nil
        window.close()
        logs.clear()
    }

    private func removeStatusItem() {
        guard let item = statusItem else { return }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    /// Dock mode with "Quit when the window is closed" on: closing the window quits the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        preferences.appMode == .window && preferences.quitWhenWindowCloses
    }

    /// Clicking the Dock icon with no window open brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if preferences.appMode == .window, !flag { showWindow() }
        return true
    }

    // MARK: NSWindowDelegate

    /// Like the popover: closing the window drops the log and the view state, so reopening starts fresh.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        logs.clear()
        // Release the window after it has finished closing.
        Task { @MainActor [weak self] in self?.window = nil }
    }

    // MARK: Launch hint

    /// Compact bubble under the menubar icon shown briefly at launch, so it's clear the app is running
    /// even though it has no Dock icon or window.
    private var launchHint: LaunchHint?

    private func showLaunchHint() {
        Task { @MainActor [weak self] in
            // Give the status item a moment to get its place in the menubar.
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, let button = statusItem?.button, !popover.isShown,
                  let hint = LaunchHint(below: button) else { return }
            launchHint = hint
            hint.show()

            try? await Task.sleep(for: .seconds(3.2))
            if launchHint === hint { dismissLaunchHint() }
        }
    }

    private func dismissLaunchHint() {
        guard let hint = launchHint else { return }
        launchHint = nil
        hint.dismiss()
    }

    // MARK: Setup

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        guard let button = item.button else { return }
        applyIcon()
        button.toolTip = "Denylist"
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func configurePopover() {
        // Outside clicks are handled by our own monitors (see installOutsideClickMonitors), so that
        // the system color panel can be used without dismissing the popover.
        popover.behavior = .applicationDefined
        popover.contentSize = NSSize(width: MainView.size.width, height: MainView.size.height)
        popover.delegate = self
        popover.contentViewController = makeContent()
    }

    private func makeContent(layout: MainView.Layout = .popover) -> NSHostingController<MainView> {
        NSHostingController(
            rootView: MainView(settings: settings,
                               preferences: preferences,
                               launchAtLogin: launchAtLogin,
                               viewModel: viewModel,
                               allowlist: allowlist,
                               control: control,
                               devices: devices,
                               profiles: profiles,
                               router: router,
                               updates: updates,
                               layout: layout)
        )
    }

    // MARK: NSPopoverDelegate

    /// The activity log lives from popover open to close. On close, drop the log and rebuild the
    /// content so every piece of view state (mode, search, selection, log view) starts fresh.
    func popoverDidClose(_ notification: Notification) {
        removeOutsideClickMonitors()
        NSColorPanel.shared.orderOut(nil)
        logs.clear()
        popover.contentViewController = makeContent()
    }

    /// The menubar icon is fixed. A slightly larger point size than the default makes it easier to see.
    private func applyIcon() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        statusItem?.button?.image = NSImage(systemSymbolName: "checkmark.shield.fill",
                                           accessibilityDescription: "Denylist")?
            .withSymbolConfiguration(configuration)
    }

    // MARK: Actions

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        dismissLaunchHint() // the user found the icon; get the bubble out of the way
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu(for: sender)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    /// Right click: app name and version (informational), Settings, then Quit.
    private func showContextMenu(for button: NSStatusBarButton) {
        if popover.isShown { closePopover() }
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? "Denylist"
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"

        let menu = NSMenu()
        let title = NSMenuItem(title: "\(name) \(version)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit \(name)", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        // Attach the menu only for this click, otherwise it would hijack left clicks too.
        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    /// Opens the popover straight on the Settings tab.
    @objc private func openSettingsFromMenu() {
        guard let button = statusItem?.button else { return }
        router.request(.settings)
        if !popover.isShown { togglePopover(relativeTo: button) }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            closePopover()
        } else {
            // Activate first: as an accessory app we must become active for text fields to take focus.
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            installOutsideClickMonitors()
        }
    }

    private func closePopover() {
        popover.performClose(nil)
    }

    // MARK: Outside-click handling

    /// The popover is `.applicationDefined`, so we close it ourselves. A global monitor only sees
    /// clicks delivered to other apps (or the desktop/menubar), never clicks in our own windows,
    /// so menus, dialogs and the color panel opened from the popover keep working.
    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closePopoverIfShown() }
        }
        // Also close if the app loses focus (e.g. Cmd-Tab, Mission Control).
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closePopoverIfShown() }
        }
    }

    private func closePopoverIfShown() {
        if popover.isShown { closePopover() }
    }

    private func removeOutsideClickMonitors() {
        if let monitor = globalClickMonitor { NSEvent.removeMonitor(monitor) }
        if let observer = resignObserver { NotificationCenter.default.removeObserver(observer) }
        globalClickMonitor = nil
        resignObserver = nil
    }

}
