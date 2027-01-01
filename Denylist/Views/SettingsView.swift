import SwiftUI

/// "Settings" tab: NextDNS credentials, general options, privacy note and an info card.
///
/// Built from a plain ScrollView and simple cards rather than a grouped `Form`: on macOS a grouped
/// Form is backed by a heavy AppKit table, which scrolled poorly inside the popover.
struct SettingsView: View {
    let settings: SettingsStore
    @Bindable var preferences: AppPreferences
    let launchAtLogin: LaunchAtLoginManager
    let profiles: ProfilesViewModel
    let updates: UpdateChecker
    let onSaved: () -> Void
    let onCleared: () -> Void
    /// Dock window: show the credit line as plain text instead of a card.
    let flatFooter: Bool

    /// NextDNS account page, where the API key is shown.
    private static let accountURL = URL(string: "https://my.nextdns.io/account")!

    @State private var flow: CredentialsFlow

    init(settings: SettingsStore,
         preferences: AppPreferences,
         launchAtLogin: LaunchAtLoginManager,
         profiles: ProfilesViewModel,
         updates: UpdateChecker,
         onSaved: @escaping () -> Void,
         onCleared: @escaping () -> Void,
         flatFooter: Bool = false) {
        self.settings = settings
        self.preferences = preferences
        self.launchAtLogin = launchAtLogin
        self.profiles = profiles
        self.updates = updates
        self.onSaved = onSaved
        self.onCleared = onCleared
        self.flatFooter = flatFooter
        _flow = State(initialValue: CredentialsFlow(settings: settings, profiles: profiles))
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 12) {
                    accountCard
                    // Until credentials are saved, only the setup card is shown.
                    if settings.hasCredentials {
                        generalCard
                        shortcutCard
                        updatesCard
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.automatic)

            Text("Your credentials stay on this Mac, inside the app’s sandbox. Denylist contacts api.nextdns.io, plus GitHub to look for new versions (you can turn that off). It uses no analytics or tracking, and it doesn’t cache responses.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            InfoCard(flat: flatFooter)
        }
        .onAppear {
            flow.load()
            launchAtLogin.refresh()
        }
    }

    // MARK: Cards

    @ViewBuilder
    private var accountCard: some View {
        @Bindable var flow = flow
        SettingsCard(title: "NextDNS Account") {
            SecureField("API Key", text: $flow.apiKey, prompt: Text("API key"))
                .textFieldStyle(.roundedBorder)

            HStack {
                TestKeyButton(flow: flow)
                Button("Remove", role: .destructive) { if flow.remove() { onCleared() } }
                    .foregroundStyle(.red)
                    .disabled(!settings.hasCredentials)
                Spacer()
                Button("Save") { Task { if await flow.save() { onSaved() } } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(flow.isBusy || flow.apiKey.isEmpty)
            }

            if let statusMessage = flow.statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(flow.isError ? .red : .green)
            }

            // Help text sits at the bottom of the card, out of the way of the fields.
            VStack(alignment: .leading, spacing: 2) {
                Text("You can find your API key at the bottom of your NextDNS account page. Denylist finds every profile on your account from the key alone. To switch profiles, use the menu at the top of the window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Get Your API Key", destination: Self.accountURL)
                    .font(.caption)
            }
        }
    }

    /// The global shortcut that opens the app, and which tab it opens to. Last card on the page.
    private var shortcutCard: some View {
        SettingsCard(title: "Keyboard Shortcut") {
            ShortcutRecorderView(preferences: preferences)
            Divider()
            HStack {
                Text("Open to")
                Spacer()
                Picker("Open to", selection: $preferences.shortcutTab) {
                    ForEach(MainView.Tab.barTabs) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(preferences.openShortcut == nil)
            }
            Text(preferences.openShortcut == nil
                 ? "Set a shortcut to choose which tab it opens."
                 : "The tab Denylist shows when you use the shortcut.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Update checking: the current version, a switch for the daily background check, and a manual check.
    private var updatesCard: some View {
        SettingsCard(title: "Updates") {
            HStack {
                Text("Version \(updates.version)")
                Spacer()
                if updates.state == .checking {
                    ProgressView().controlSize(.small)
                }
                Button("Check Now") { Task { await updates.check() } }
                    .disabled(updates.state == .checking)
            }
            switch updates.state {
            case .upToDate:
                Text("Denylist is up to date.").font(.caption).foregroundStyle(.secondary)
            case let .available(version, url):
                HStack {
                    Text("Version \(version) is available.").font(.caption)
                    Spacer()
                    Button("View Release") { NSWorkspace.shared.open(url) }.controlSize(.small)
                }
            case .failed:
                Text("Couldn’t check for updates. Try again later.").font(.caption).foregroundStyle(.red)
            case .idle, .checking:
                EmptyView()
            }
            SettingsToggleRow(title: "Check for updates automatically",
                              isOn: $preferences.checkForUpdates)
            Text("Once a day, Denylist asks GitHub for the latest release number. Nothing is downloaded or installed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var generalCard: some View {
        SettingsCard(title: "General") {
            HStack {
                Text("Show app in")
                Spacer()
                Picker("Show app in", selection: $preferences.appMode) {
                    ForEach(AppMode.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(preferences.appMode == .menuBar
                 ? "Shows only an icon in the menu bar. The interface opens as a popover."
                 : "Shows a Dock icon and a regular window. The menu bar icon is hidden.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if preferences.appMode == .window {
                SettingsToggleRow(title: "Quit when the window closes",
                                  isOn: $preferences.quitWhenWindowCloses)
            }
            SettingsToggleRow(title: "Confirm before deleting domains",
                              isOn: $preferences.confirmBeforeDeleting)
            HStack {
                Text("Keep deleted domains in Trash for")
                Spacer()
                Picker("Keep deleted domains in Trash for", selection: $preferences.trashRetention) {
                    ForEach(TrashRetention.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text("Domains already in the Trash for longer than this are removed the next time the list reloads.")
                .font(.caption)
                .foregroundStyle(.secondary)
            SettingsToggleRow(title: "Open at login",
                              isOn: Binding(get: { launchAtLogin.isEnabled },
                                            set: { launchAtLogin.setEnabled($0) }))
            if launchAtLogin.needsApproval {
                Text("Approve Denylist in System Settings > General > Login Items.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let message = launchAtLogin.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

}

/// A titled, softly tinted container for a group of settings.
private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Label on the left, switch on the right.
private struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// Compact credit line pinned to the bottom of the Settings tab. `flat` drops the card background,
/// which in the Dock window read as a bar across the bottom of the content next to the sidebar.
private struct InfoCard: View {
    var flat = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        if flat {
            Text("Denylist by **bornexplorer** · v\(version)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        } else {
            card
        }
    }

    private var card: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .foregroundStyle(.tint)
            Text("Denylist by **bornexplorer**")
                .font(.caption)
            Spacer()
            Text("v\(version)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
