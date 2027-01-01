import Foundation
import Observation

/// The profile's allowlist: domains that are never blocked. Same API shape as the denylist, so it
/// reuses `DenylistEntry` and the domain parsing from `DenylistViewModel`. Changes apply immediately
/// and roll back if NextDNS rejects them.
@MainActor
@Observable
final class AllowlistViewModel {
    private(set) var entries: [DenylistEntry] = []
    private(set) var isLoading = false
    private(set) var isAdding = false
    /// When the list last finished loading (or the time of the saved copy shown while offline).
    private(set) var lastLoadedAt: Date?
    /// True when the last reload failed because NextDNS couldn't be reached.
    private(set) var isOffline = false
    var errorMessage: String?

    let settings: SettingsStore
    let logs: LogStore
    /// The user's notes on domains (local only).
    let notes: NoteStore
    private let session: URLSession
    /// Saved copy of the list for offline use. `nil` (the default, used by tests) means nothing is saved.
    private let cache: ListCache?

    init(settings: SettingsStore, logs: LogStore, notes: NoteStore = NoteStore(),
         session: URLSession = NextDNSClient.privateSession, cache: ListCache? = nil) {
        self.settings = settings
        self.logs = logs
        self.notes = notes
        self.session = session
        self.cache = cache
    }

    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    func refresh() async {
        guard settings.hasCredentials else { return }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        do {
            let fetched = try await client.fetchAllowlist()
            guard settings.profileID == profile else { return } // switched profiles mid-request
            entries = fetched
            notes.prune(.allow, keeping: Set(fetched.map(\.id))) // notes follow their domains
            errorMessage = nil
            isOffline = false
            lastLoadedAt = .now
            saveOfflineCopy()
        } catch is CancellationError {
            return // the view went away; nothing to report
        } catch {
            guard settings.profileID == profile else { return }
            if NextDNSError.isOffline(error) {
                // Keep what is on screen, or fall back to the saved copy, and say we are offline.
                isOffline = true
                errorMessage = nil
                if entries.isEmpty, let saved = cache?.load(ListCache.allowlist, profileID: profile) {
                    entries = saved.entries
                    lastLoadedAt = saved.savedAt
                }
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Saves the current list so it can be shown offline later.
    private func saveOfflineCopy() {
        cache?.save(entries, as: ListCache.allowlist, profileID: settings.profileID)
    }

    /// Forgets everything loaded for the previous profile (used when switching profiles).
    func reset() {
        entries = []
        errorMessage = nil
        isOffline = false
        lastLoadedAt = nil
    }

    /// Adds one or many domains (separated by commas, spaces or new lines). Domains already in the
    /// list are skipped. Returns true when the input was fully handled, so the caller can clear it.
    func addDomains(_ text: String) async -> Bool {
        let domains: [String]
        do {
            domains = try DenylistViewModel.parseDomains(text)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        guard !domains.isEmpty else { return false }

        isAdding = true
        defer { isAdding = false }

        let existing = Set(entries.map(\.id))
        var failure: String?
        var added = 0
        for domain in domains where !existing.contains(domain) {
            do {
                try await client.add(domain: domain, to: .allowlist)
                entries.append(DenylistEntry(id: domain, active: true))
                added += 1
                saveOfflineCopy()
            } catch NextDNSError.duplicate {
                continue // already there (e.g. added from another device)
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }
        if added > 0 { logs.add(.info, "Added \(countText(added, "domain")) to the Allow List") }
        if added == 0 && failure == nil {
            errorMessage = domains.count == 1
                ? "That domain is already in the Allow List."
                : "All of those domains are already in the Allow List."
            return false
        }
        errorMessage = failure
        if failure != nil { await refresh() }
        return failure == nil
    }

    func setActive(_ active: Bool, for entry: DenylistEntry) async {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let previous = entries
        entries[index].active = active
        do {
            try await client.setActive(active, for: entry.id, in: .allowlist)
            errorMessage = nil
            saveOfflineCopy()
        } catch {
            entries = previous
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ entry: DenylistEntry) async {
        let previous = entries
        entries.removeAll { $0.id == entry.id }
        do {
            try await client.delete(domain: entry.id, from: .allowlist)
            notes.remove(.allow, keys: [entry.id])
            errorMessage = nil
            saveOfflineCopy()
            logs.add(.info, "Removed “\(entry.id)” from the Allow List")
        } catch NextDNSError.notFound {
            errorMessage = nil // already gone
        } catch {
            entries = previous
            errorMessage = error.localizedDescription
        }
    }
}
