import SwiftUI

/// App root: title, tab switcher, and the selected tab.
/// In the menubar popover the tabs are a segmented bar; in the Dock window they are a sidebar.
struct MainView: View {
    enum Tab: String, CaseIterable, Identifiable {
        // Declaration order is the tab bar order; Deny List is the first tab.
        case denyList = "Deny List"
        case allowList = "Allow List"
        case block = "Block"
        case control = "Control & Security"
        case devices = "Devices"
        /// Not in the tab bar: reached from the gear next to the profile name (or the sidebar).
        case settings = "Settings"
        var id: Self { self }

        /// Short names so five segments fit the popover width.
        var label: String {
            switch self {
            case .devices: "Devices"
            case .denyList: "Deny"
            case .allowList: "Allow"
            case .control: "Control"
            case .block: "Block"
            case .settings: "Settings"
            }
        }

        var systemImage: String {
            switch self {
            case .devices: "laptopcomputer.and.iphone"
            case .denyList: "nosign"
            case .allowList: "checkmark.shield"
            case .control: "slider.horizontal.3"
            case .block: "hand.raised"
            case .settings: "gearshape"
            }
        }

        /// One-line description shown under the title in the Dock window.
        var blurb: String {
            switch self {
            case .denyList: "Domains that NextDNS blocks for this profile. Denying a domain will automatically deny all its subdomains."
            case .allowList: "Allowing a domain will automatically allow all its subdomains. Allowing takes precedence over everything else, including security features."
            case .devices: "Devices that used this profile, and how many queries each one sent."
            case .control: "Filtering, security, and privacy options for this profile."
            case .block: "Block services and categories with one click, and choose when they are allowed."
            case .settings: "Your NextDNS account, your profiles, and how the app behaves."
            }
        }

        /// The tabs shown in the tab bar / sidebar's main list: everything except Settings.
        static let barTabs: [Tab] = allCases.filter { $0 != .settings }
    }

    enum Layout {
        /// Fixed-size menubar popover with a segmented tab bar.
        case popover
        /// Fixed-size Dock window with a top bar and a sidebar.
        case window
    }

    /// Tab bar order: Deny List, Allow List, Block, Control, Devices. Settings has its own button.
    private var orderedTabs: [Tab] { Tab.barTabs }

    /// Popover size, shared with the AppDelegate.
    static let size = CGSize(width: 380, height: 600)

    /// Dock window size: fixed, not resizable.
    static let windowSize = CGSize(width: 500, height: 760)

    let settings: SettingsStore
    let preferences: AppPreferences
    let launchAtLogin: LaunchAtLoginManager
    let viewModel: DenylistViewModel
    let allowlist: AllowlistViewModel
    let control: ControlViewModel
    let devices: DevicesViewModel
    let profiles: ProfilesViewModel
    let router: TabRouter
    let updates: UpdateChecker
    let layout: Layout

    @State private var tab: Tab
    /// Where the gear button returns to when Settings is closed again.
    @State private var tabBeforeSettings: Tab = .denyList
    /// "New Profile…" name prompt and the reason a creation failed.
    @State private var showNewProfile = false
    @State private var newProfileName = ""
    @State private var newProfileFailure: String?
    @State private var showProfileMenu = false
    /// Whether ⌘ is held: the tabs then show their ⌘1–⌘5 numbers.
    @State private var commandKeys = CommandKeyMonitor()
    @State private var showDeleteProfile = false
    @State private var deleteProfileFailure: String?

    init(settings: SettingsStore,
         preferences: AppPreferences,
         launchAtLogin: LaunchAtLoginManager,
         viewModel: DenylistViewModel,
         allowlist: AllowlistViewModel,
         control: ControlViewModel,
         devices: DevicesViewModel,
         profiles: ProfilesViewModel,
         router: TabRouter,
         updates: UpdateChecker,
         layout: Layout = .popover) {
        self.settings = settings
        self.devices = devices
        self.profiles = profiles
        self.router = router
        self.updates = updates
        self.preferences = preferences
        self.launchAtLogin = launchAtLogin
        self.viewModel = viewModel
        self.allowlist = allowlist
        self.control = control
        self.layout = layout
        // First launch: go straight to Settings so the user can enter credentials.
        _tab = State(initialValue: settings.hasCredentials ? .denyList : .settings)
    }

    /// True from the moment an API key is given until the first list has loaded. The content stays hidden
    /// behind a blank loading screen, then appears all at once (see `DenylistViewModel.hasLoaded`).
    private var isLoadingFirstContent: Bool { settings.hasCredentials && !viewModel.hasLoaded }

    var body: some View {
        Group {
            if isLoadingFirstContent {
                loadingScreen
                    .transition(.opacity)
            } else {
                Group {
                    switch layout {
                    case .popover: popoverBody
                    case .window: windowBody
                    }
                }
                .transition(.opacity)
            }
        }
        // A newer release exists: a slim bar along the bottom that opens the Releases page.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isLoadingFirstContent, let update = updates.availableUpdate {
                UpdateBanner(version: update.version, url: update.url)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: isLoadingFirstContent)
        // Starts the first load even when the Deny tab isn't the one showing (e.g. opened by the shortcut).
        .task(id: settings.hasCredentials) {
            if settings.hasCredentials && !viewModel.hasLoaded { await viewModel.refresh() }
        }
        // ⌘1–⌘5 pick a tab and ⌘R reloads the current one (⌘F is handled by the Deny and Allow tabs).
        .background(tabShortcuts)
        // ⌘, opens Settings in the windowed app (the menu bar popover has the right-click menu for that).
        .background {
            if layout == .window {
                Button("Settings") { tab = .settings }
                    .keyboardShortcut(",", modifiers: .command)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        // The keyboard shortcut asks for a tab: a new popover or window takes it when it appears, an open
        // window when the request arrives.
        .onAppear {
            showRequestedTab()
            commandKeys.start()
        }
        .onDisappear { commandKeys.stop() }
        .onChange(of: router.token) { showRequestedTab() }
        .alert("New Profile", isPresented: $showNewProfile) {
            TextField("Name", text: $newProfileName)
            Button("Create") {
                let name = newProfileName
                Task { newProfileFailure = await profiles.create(name: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates an empty profile in your NextDNS account and switches to it.")
        }
        .confirmationDialog("Delete “\(profiles.title)”?", isPresented: $showDeleteProfile,
                            titleVisibility: .visible) {
            Button("Delete Profile", role: .destructive) {
                Task { deleteProfileFailure = await profiles.deleteActive() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the profile and all its settings from NextDNS. You can’t undo this.")
        }
        .alert("Couldn’t Delete Profile",
               isPresented: Binding(get: { deleteProfileFailure != nil }, set: { if !$0 { deleteProfileFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteProfileFailure ?? "")
        }
        .alert("Couldn’t Create Profile",
               isPresented: Binding(get: { newProfileFailure != nil }, set: { if !$0 { newProfileFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(newProfileFailure ?? "")
        }
    }

    /// Blank screen with a spinner, the size of the real content.
    private var loadingScreen: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(width: layout == .popover ? Self.size.width : nil,
                   height: layout == .popover ? Self.size.height : nil)
    }

    private func showRequestedTab() {
        guard let requested = router.take() else { return }
        if settings.hasCredentials { tab = requested }
    }

    // MARK: Popover

    private var popoverBody: some View {
        VStack(spacing: 10) {
            header

            viewOnlyBanner

            // Without credentials there is nothing to switch to: hide the tabs and show only setup.
            if settings.hasCredentials {
                Picker("Section", selection: $tab) {
                    ForEach(orderedTabs) { item in
                        Text(tabTitle(item)).tag(item).help(item.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            tabContent
        }
        .padding()
        .frame(width: Self.size.width, height: Self.size.height)
    }

    // MARK: Dock window

    /// Full-height sidebar on the left (the traffic lights sit on top of it); the right column holds the
    /// top bar (app name left, profile switcher right) over the selected tab. The top bar sits in the
    /// seamless title bar.
    private var windowBody: some View {
        HStack(spacing: 0) {
            if settings.hasCredentials {
                sidebar
                Divider()
            }
            VStack(spacing: 0) {
                if settings.hasCredentials {
                    topBar
                    Divider()
                } else {
                    // The welcome screen carries the name; just clear the traffic lights.
                    Color.clear.frame(height: 40)
                }
                VStack(spacing: 10) {
                    if settings.hasCredentials {
                        windowOfflineBanner
                        // Deny and Allow have no title: their search field comes first, with the description under it.
                        if !hasSearchHeading { tabHeading }
                    }
                    viewOnlyBanner
                    tabContent
                        .environment(\.hidesOfflineBanner, true)
                        .environment(\.tabDescription, hasSearchHeading ? tab.blurb : nil)
                }
                .padding()
            }
        }
        // Fill the whole window, title bar included. The window itself is fixed at `windowSize`
        // (set by the AppDelegate); a fixed frame here would leave a strip at the bottom.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
    }

    /// True for the Deny and Allow tabs, which start with the search field instead of a title.
    private var hasSearchHeading: Bool { tab == .denyList || tab == .allowList }

    /// Dock window only: the selected tab's name with a short description under it.
    private var tabHeading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tab.rawValue)
                .font(.title2.weight(.semibold))
            Text(tab.blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Denylist")
                    .font(.system(size: 18, weight: .semibold))
                refreshStatus(prominent: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("Current managing profile")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                profileSwitcher(prominent: true)
            }
        }
        // Lines up with the content below (only shown once there is a sidebar and a profile).
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    /// Slim list of tabs under the traffic lights: the main tabs on top, Settings at the bottom.
    private var sidebar: some View {
        VStack(spacing: 4) {
            ForEach(orderedTabs) { item in
                SidebarItem(tab: item, isSelected: tab == item,
                            shortcutKey: commandKeys.isHeld ? number(of: item).map(String.init) : nil) { tab = item }
            }
            Spacer()
            SidebarItem(tab: .settings, isSelected: tab == .settings,
                        shortcutKey: commandKeys.isHeld ? "," : nil) { tab = .settings }
        }
        .padding(.top, 52) // clear the traffic lights
        .padding(.bottom, 12)
        .padding(.horizontal, 8)
        .frame(width: 72)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: Keyboard shortcuts and refresh

    /// The tab's position in the bar, 1 to 5: the number of its ⌘ shortcut.
    private func number(of item: Tab) -> Int? {
        orderedTabs.firstIndex(of: item).map { $0 + 1 }
    }

    /// The segment title; with ⌘ held the number is added in front ("1 Deny").
    private func tabTitle(_ item: Tab) -> String {
        guard commandKeys.isHeld, let number = number(of: item) else { return item.label }
        return "\(number) \(item.label)"
    }

    /// Invisible buttons that carry ⌘1–⌘5 and ⌘R. They only exist once an API key is set.
    @ViewBuilder
    private var tabShortcuts: some View {
        if settings.hasCredentials {
            ZStack {
                ForEach(Array(orderedTabs.enumerated()), id: \.element) { index, item in
                    if let key = "\(index + 1)".first {
                        Button(item.rawValue) { tab = item }
                            .keyboardShortcut(KeyEquivalent(key), modifiers: .command)
                    }
                }
                Button("Refresh") { Task { await refreshCurrentTab() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    /// What the header's "Updated …" control shows for the tab on screen; nil for Settings.
    private var refreshInfo: (date: Date?, isLoading: Bool, isOffline: Bool)? {
        switch tab {
        case .denyList: (viewModel.lastLoadedAt, viewModel.isLoading, viewModel.isOffline)
        case .allowList: (allowlist.lastLoadedAt, allowlist.isLoading, allowlist.isOffline)
        case .devices: (devices.lastLoadedAt, devices.isLoading, devices.isOffline)
        case .control, .block: (control.lastLoadedAt, control.isLoading, control.isOffline)
        case .settings: nil
        }
    }

    @ViewBuilder
    private func refreshStatus(prominent: Bool = false) -> some View {
        if let info = refreshInfo {
            RefreshStatus(lastUpdated: info.date, isLoading: info.isLoading, isOffline: info.isOffline,
                          prominent: prominent, showsShortcut: commandKeys.isHeld) {
                Task { await refreshCurrentTab() }
            }
        }
    }

    /// Dock window: the offline banner sits above the tab title.
    @ViewBuilder
    private var windowOfflineBanner: some View {
        if let info = refreshInfo, info.isOffline {
            OfflineBanner(savedAt: info.date, isRetrying: info.isLoading) {
                Task { await refreshCurrentTab() }
            }
            .transition(.opacity)
        }
    }

    /// Reloads the tab on screen (the header control and ⌘R).
    private func refreshCurrentTab() async {
        switch tab {
        case .denyList: await viewModel.refresh()
        case .allowList: await allowlist.refresh()
        case .devices: await devices.refresh()
        case .control, .block: await control.reload()
        case .settings: break
        }
    }

    // MARK: Shared pieces

    @ViewBuilder
    private var viewOnlyBanner: some View {
        if settings.hasCredentials && !settings.canEdit {
            Label("View only. You can’t change this profile.", systemImage: "eye")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch settings.hasCredentials ? tab : .settings {
        case .devices:
            DevicesView(viewModel: devices) // read-only, so it stays usable on view-only profiles
        case .denyList:
            DenylistView(viewModel: viewModel, preferences: preferences) { tab = .settings }
                .disabled(!settings.canEdit)
        case .allowList:
            AllowlistView(viewModel: allowlist)
                .disabled(!settings.canEdit)
        case .control:
            // Categories can be opened on view-only profiles; the view disables only the controls.
            ControlView(control: control, canEdit: settings.canEdit)
        case .block:
            BlockView(control: control, canEdit: settings.canEdit)
        case .settings where !settings.hasCredentials:
            // No API key yet: a welcome screen instead of the settings cards.
            OnboardingView(settings: settings, preferences: preferences, profiles: profiles) {
                tab = .denyList
                Task { await viewModel.refresh() }
            }
        case .settings:
            SettingsView(settings: settings,
                         preferences: preferences,
                         launchAtLogin: launchAtLogin,
                         profiles: profiles,
                         updates: updates,
                         onSaved: {
                             tab = .denyList
                             Task { await viewModel.refresh() }
                         },
                         onCleared: {
                             Task { await viewModel.refresh() }
                         },
                         flatFooter: layout == .window)
        }
    }

    /// App name, or a profile switcher once the account has more than one profile.
    @ViewBuilder
    private var header: some View {
        // Without an API key the welcome screen carries the app name.
        if settings.hasCredentials {
            // Settings gear at the left edge, the profile at the right edge.
            HStack(spacing: 8) {
                settingsButton
                refreshStatus()
                Spacer(minLength: 8)
                profileSwitcher()
            }
        }
    }

    /// Gear at the left of the header. Opens Settings; tapping it again goes back to the previous tab.
    private var settingsButton: some View {
        let isOpen = tab == .settings
        return Button {
            if isOpen {
                tab = tabBeforeSettings
            } else {
                tabBeforeSettings = tab
                tab = .settings
            }
        } label: {
            Image(systemName: "gear")
                .font(.system(size: 17))
                .foregroundStyle(isOpen ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .help("Settings")
        .accessibilityLabel("Settings")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// The active profile's name. Clicking it opens a menu-like list to switch profiles, create one, or delete
    /// the active one (in red). It is a popover rather than a system menu because system menus can't color an item.
    private func profileSwitcher(prominent: Bool = false) -> some View {
        Button {
            showProfileMenu.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(profiles.title)
                    .font(prominent ? .system(size: 15, weight: .semibold) : .subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(prominent ? .caption.weight(.bold) : .caption2.weight(.bold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Switch, create or delete profiles")
        .accessibilityLabel("Profile: \(profiles.title)")
        .popover(isPresented: $showProfileMenu, arrowEdge: .bottom) { profileMenu }
    }

    private var profileMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(profiles.profiles) { profile in
                let suffix = profile.roleLabel.map { " (\($0))" } ?? ""
                ProfileMenuRow(title: profile.displayName + suffix,
                               subtitle: profile.id,
                               systemImage: profile.id == settings.profileID ? "checkmark" : nil) {
                    showProfileMenu = false
                    Task { await profiles.select(profile.id) }
                }
            }
            if !profiles.profiles.isEmpty { Divider().padding(.vertical, 2) }
            ProfileMenuRow(title: "New Profile…", systemImage: "plus") {
                showProfileMenu = false
                newProfileName = ""
                showNewProfile = true
            }
            ProfileMenuRow(title: "Refresh Profiles", systemImage: "arrow.clockwise") {
                showProfileMenu = false
                Task { await profiles.refresh() }
            }
            if profiles.canDeleteActive {
                Divider().padding(.vertical, 2)
                ProfileMenuRow(title: "Delete “\(profiles.title)”…", systemImage: "trash", tint: .red) {
                    showProfileMenu = false
                    showDeleteProfile = true
                }
            }
        }
        .padding(6)
        .frame(minWidth: 200)
    }
}

/// One row of the profile menu: a leading symbol slot, the title, and a highlight under the pointer.
private struct ProfileMenuRow: View {
    let title: String
    /// Small second line under the title (the profile ID).
    var subtitle: String?
    var systemImage: String?
    var tint: Color?
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage ?? "circle")
                    .opacity(systemImage == nil ? 0 : 1)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(tint ?? Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill((tint ?? Color.accentColor).opacity(isHovering ? 0.15 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// One compact icon tile in the Dock window's sidebar: small icon over a short label, highlighted
/// when selected and gently enlarged under the pointer, like the Dock.
private struct SidebarItem: View {
    let tab: MainView.Tab
    let isSelected: Bool
    /// The ⌘ key (a number, or a comma for Settings), shown in a small badge while ⌘ is held.
    var shortcutKey: String?
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 17))
                    .symbolVariant(isSelected ? .fill : .none)
                    .frame(height: 20)
                Text(tab.label)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            .frame(width: 56, height: 46)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(isSelected ? Color.accentColor.opacity(0.15)
                                     : Color.primary.opacity(isHovering ? 0.06 : 0))
            )
            .overlay(alignment: .topTrailing) {
                if let shortcutKey {
                    Text(shortcutKey)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        // A comma's ink sits low and slightly left in its text box; this centres it in the
                        // circle (measured from the font's glyph bounds: about 3.7 pt low, 0.4 pt left).
                        .offset(x: shortcutKey == "," ? 0.4 : 0, y: shortcutKey == "," ? -3.7 : 0)
                        .frame(width: 16, height: 16)
                        .background(Color.accentColor, in: Circle())
                        .offset(x: 3, y: -3)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .animation(.easeInOut(duration: 0.12), value: shortcutKey)
            .scaleEffect(isHovering ? 1.04 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .help(tab.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A slim bar announcing a newer release, with a button that opens its page.
private struct UpdateBanner: View {
    let version: String
    let url: URL

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
            Text("Denylist \(version) is available")
                .font(.caption)
            Spacer()
            Button("Update") { NSWorkspace.shared.open(url) }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }
}
