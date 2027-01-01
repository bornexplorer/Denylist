import Foundation
import Observation

/// Discovers the NextDNS profiles the API key can see and switches the active one.
///
/// Switching changes `settings.profileID`, points the per-profile local stores (groups, Trash) at
/// that profile's files, clears what the tabs had loaded, and asks the app to reload everything.
@MainActor
@Observable
final class ProfilesViewModel {
    private(set) var isLoading = false
    var errorMessage: String?

    let settings: SettingsStore
    let groups: GroupStore
    let recentlyDeleted: RecentlyDeletedStore
    let notes: NoteStore
    let logs: LogStore
    private let session: URLSession
    private let directory: URL
    /// Clears and reloads every tab. Provided by the app, which owns the view models.
    private let didSwitch: @MainActor () async -> Void

    init(settings: SettingsStore,
         groups: GroupStore,
         recentlyDeleted: RecentlyDeletedStore,
         notes: NoteStore = NoteStore(),
         logs: LogStore,
         session: URLSession = NextDNSClient.privateSession,
         directory: URL = ProfileFiles.directory,
         didSwitch: @escaping @MainActor () async -> Void = {}) {
        self.settings = settings
        self.groups = groups
        self.recentlyDeleted = recentlyDeleted
        self.notes = notes
        self.logs = logs
        self.session = session
        self.directory = directory
        self.didSwitch = didSwitch
    }

    var profiles: [NextDNSProfile] { settings.profiles }
    var active: NextDNSProfile? { settings.activeProfile }

    /// Name for the header: the active profile's name, falling back to its id, then to the app name.
    var title: String {
        if let active { return active.displayName }
        return settings.profileID.isEmpty ? "Denylist" : settings.profileID
    }

    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    // MARK: Local stores

    /// Points the groups and Trash at the active profile's files, adopting the pre-multi-profile
    /// files the first time. Call at launch and after every switch.
    func attachStores() {
        let id = settings.profileID
        guard !id.isEmpty else { return }
        ProfileFiles.migrateLegacy("Groups", to: id, in: directory)
        ProfileFiles.migrateLegacy("RecentlyDeleted", to: id, in: directory)
        groups.use(fileURL: ProfileFiles.url("Groups", profileID: id, in: directory))
        recentlyDeleted.use(fileURL: ProfileFiles.url("RecentlyDeleted", profileID: id, in: directory))
        notes.use(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: id, in: directory))
    }

    // MARK: Loading and switching

    /// Fetches the profile list. Picks the first profile when none is active yet (or the active one is gone).
    func refresh() async {
        guard !settings.apiKey.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await client.fetchProfiles()
            try? settings.setProfiles(list)
            errorMessage = nil
            logs.add(.info, "Found \(countText(list.count, "profile"))")
            if let first = list.first, !list.contains(where: { $0.id == settings.profileID }) {
                await select(first.id)
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Creates a profile with this name, then makes it the active one. Returns nil on success, or the reason
    /// it didn't work.
    func create(name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Give the profile a name." }
        guard !settings.apiKey.isEmpty else { return NextDNSError.missingCredentials.localizedDescription }
        isLoading = true
        defer { isLoading = false }
        let known = Set(profiles.map(\.id))
        do {
            let createdID = try await client.createProfile(name: trimmed)
            logs.add(.info, "Created the profile “\(trimmed)”")
            let list = try await client.fetchProfiles()
            try? settings.setProfiles(list)
            // NextDNS normally returns the new id; if it didn't, it is the one that wasn't in the list before.
            let newID = createdID ?? list.first { !known.contains($0.id) }?.id
            if let newID, list.contains(where: { $0.id == newID }) { await select(newID) }
            errorMessage = nil
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Whether the active profile may be deleted: you own it, and it isn't the only one (the app always
    /// needs a profile to show).
    var canDeleteActive: Bool { (active?.canDelete ?? false) && profiles.count > 1 }

    /// Permanently deletes the active profile from NextDNS, forgets its local groups and Trash, and switches to
    /// another profile. Returns nil on success, or the reason it didn't work.
    func deleteActive() async -> String? {
        guard canDeleteActive, let doomed = active else {
            return "This profile can’t be deleted."
        }
        isLoading = true
        defer { isLoading = false }
        do {
            try await client.deleteProfile(id: doomed.id)
            logs.add(.info, "Deleted the profile “\(doomed.displayName)”")
            let list = try await client.fetchProfiles()
            try? settings.setProfiles(list)
            if let next = list.first(where: { $0.id != doomed.id }) { await select(next.id) }
            // The deleted profile's local data has no use any more.
            for base in ["Groups", "RecentlyDeleted", NoteStore.fileBase] + ListCache.allNames {
                try? FileManager.default.removeItem(at: ProfileFiles.url(base, profileID: doomed.id, in: directory))
            }
            errorMessage = nil
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// After new credentials are saved: load the matching local data, discover profiles (choosing the first
    /// if none is active) and reload every tab.
    func credentialsSaved() async {
        attachStores()
        let before = settings.profileID
        await refresh()
        // `refresh` already reloads the tabs when it had to pick a profile.
        if settings.profileID == before { await didSwitch() }
    }

    /// Makes `id` the active profile and reloads everything for it.
    func select(_ id: String) async {
        guard id != settings.profileID else { return }
        do {
            try settings.setActiveProfile(id)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        attachStores()
        logs.add(.info, "Switched to profile “\(active?.displayName ?? "…")”")
        await didSwitch()
    }
}
