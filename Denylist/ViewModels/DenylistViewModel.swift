import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class DenylistViewModel {
    private(set) var entries: [DenylistEntry] = []
    private(set) var isLoading = false
    /// Whether the denylist has been fetched since an API key was given. The app shows a blank loading
    /// screen until then, so the first content appears all at once. Later reloads never reset it.
    private(set) var hasLoaded = false
    /// When the list last finished loading, so a tab that appears right after a load doesn't fetch again.
    private(set) var lastLoadedAt: Date?
    /// True when the last reload failed because NextDNS couldn't be reached. The list then shows the last
    /// data that was loaded (kept in memory, or from the saved offline copy) under an "Offline" banner.
    private(set) var isOffline = false
    var errorMessage: String?

    let settings: SettingsStore
    let groups: GroupStore
    let logs: LogStore
    let recentlyDeleted: RecentlyDeletedStore
    /// The user's notes on domains and groups (local only).
    let notes: NoteStore
    /// Injectable so tests can stub the network; the app always uses the private (no cache/cookies) session.
    private let session: URLSession
    /// Saved copy of the list for offline use. `nil` (the default, used by tests) means nothing is saved.
    private let cache: ListCache?

    init(settings: SettingsStore,
         groups: GroupStore,
         logs: LogStore,
         recentlyDeleted: RecentlyDeletedStore,
         notes: NoteStore = NoteStore(),
         session: URLSession = NextDNSClient.privateSession,
         cache: ListCache? = nil) {
        self.settings = settings
        self.groups = groups
        self.logs = logs
        self.recentlyDeleted = recentlyDeleted
        self.notes = notes
        self.session = session
        self.cache = cache
    }

    /// A client whose requests are reported to the activity log (method, masked path, status, duration).
    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    // MARK: Derived lists

    /// Entries that don't belong to any group.
    var ungroupedEntries: [DenylistEntry] {
        let grouped = Set(groups.groups.flatMap(\.domains))
        return entries.filter { !grouped.contains($0.id) }
    }

    /// The live entries for a group's member domains, in the order NextDNS returned them.
    func entries(in group: DenylistGroup) -> [DenylistEntry] {
        let members = Set(group.domains)
        return entries.filter { members.contains($0.id) }
    }

    // MARK: Display order

    /// Entries whose switch was just flipped. They keep their old position for a moment so the switch
    /// can finish animating before the row moves to the bottom (or back up).
    private(set) var heldIDs: Set<String> = []

    /// Whether to treat the entry as blocking for ordering purposes (the old state while it is held).
    func displayActive(_ entry: DenylistEntry) -> Bool {
        heldIDs.contains(entry.id) ? !entry.active : entry.active
    }

    /// API order, with entries that aren't blocking at the bottom.
    func ordered(_ entries: [DenylistEntry]) -> [DenylistEntry] {
        DenylistOrder.activeFirst(entries, isActive: displayActive)
    }

    /// Delays the reorder of freshly toggled entries until their switch animation has finished.
    private func holdPosition(of ids: Set<String>) {
        heldIDs.formUnion(ids)
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            heldIDs.subtract(ids)
        }
    }

    // MARK: Input parsing

    /// Splits free-form input (newlines, spaces, commas, semicolons) into unique, normalized domains.
    /// Throws `InputError.invalidToken` carrying the first piece of text that isn’t a valid domain.
    static func parseDomains(_ text: String) throws -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;"))
        var domains: [String] = []
        for token in text.components(separatedBy: separators) where !token.isEmpty {
            guard let domain = try? NextDNSClient.normalize(token) else {
                throw InputError.invalidToken(token)
            }
            if !domains.contains(domain) { domains.append(domain) }
        }
        return domains
    }

    enum InputError: LocalizedError {
        case invalidToken(String)
        var errorDescription: String? {
            switch self {
            case .invalidToken(let token): return "“\(token)” isn’t a valid domain."
            }
        }
    }

    /// Shows a validation problem to the user and records it in the log.
    private func reject(_ message: String) {
        errorMessage = message
        logs.add(.warning, message)
    }

    /// The one calm curve used when the list changes because of data (deleting, restoring, reloading).
    static let change = Animation.easeInOut(duration: 0.25)

    // MARK: Loading

    func refresh() async {
        let expired = recentlyDeleted.purgeExpired()
        if expired > 0 { logs.add(.info, "Removed \(countText(expired, "expired domain")) from the Trash") }

        guard settings.hasCredentials else {
            entries = []
            errorMessage = nil
            isOffline = false
            hasLoaded = false
            lastLoadedAt = nil
            cache?.removeAll() // the API key is gone, so is the saved copy of its lists
            return
        }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        do {
            let fetched = try await client.fetchDenylist()
            // The user may have switched profiles while this request was in flight; drop the stale answer.
            guard settings.profileID == profile else { return }
            withAnimation(Self.change) { entries = fetched }
            let liveIDs = Set(entries.map(\.id))
            groups.prune(keeping: liveIDs)
            // A domain that is blocked again (restored or re-added) no longer belongs in the Trash.
            recentlyDeleted.remove(liveIDs)
            // Notes follow their domains: keep those still blocked or waiting in the Trash, and their groups'.
            notes.prune(.deny, keeping: liveIDs.union(recentlyDeleted.items.map(\.id)))
            notes.prune(.group, keeping: Set(groups.groups.map { $0.id.uuidString }))
            errorMessage = nil
            isOffline = false
            logs.add(.info, "Loaded \(countText(entries.count, "domain"))")
            lastLoadedAt = .now
            hasLoaded = true
            saveOfflineCopy()
        } catch is CancellationError {
            return // the view went away; nothing to report
        } catch {
            guard settings.profileID == profile else { return }
            if NextDNSError.isOffline(error) {
                // Not an error to shout about: keep what is on screen, or fall back to the saved copy.
                isOffline = true
                errorMessage = nil
                if entries.isEmpty, let saved = cache?.load(ListCache.denylist, profileID: profile) {
                    withAnimation(Self.change) { entries = saved.entries }
                    lastLoadedAt = saved.savedAt
                }
            } else {
                errorMessage = error.localizedDescription
            }
            hasLoaded = true // show the list (or the error) instead of loading forever
        }
    }

    /// Saves the current list so it can be shown offline later.
    private func saveOfflineCopy() {
        cache?.save(entries, as: ListCache.denylist, profileID: settings.profileID)
    }

    /// Forgets everything loaded for the previous profile (used when switching profiles).
    func reset() {
        entries = []
        heldIDs = []
        errorMessage = nil
        isOffline = false
    }

    // MARK: Adding

    /// Adds one or many domains (separated by commas, spaces or new lines) and optionally puts them
    /// in a group. Domains that already exist are skipped quietly (but still join the group).
    /// Returns true when the input was fully handled.
    func addDomains(_ text: String, to group: DenylistGroup? = nil) async -> Bool {
        let domains: [String]
        do {
            domains = try Self.parseDomains(text)
        } catch {
            reject(error.localizedDescription)
            return false
        }
        guard !domains.isEmpty else { return false }

        let result = await addToNextDNS(domains)
        if let group {
            let members = Set(result.added + result.existing)
            if !members.isEmpty {
                groups.move(members, to: group)
                logs.add(.info, "Moved \(countText(members.count, "domain")) to the group “\(group.name)”")
            }
        }
        await refresh()
        if let failure = result.failure {
            errorMessage = failure
            return false
        }
        if result.added.isEmpty && group == nil {
            errorMessage = domains.count == 1
                ? NextDNSError.duplicate.localizedDescription
                : "All of those domains are already in the Deny List."
            return false
        }
        return true
    }

    /// POSTs each domain, tolerating duplicates. Stops at the first real failure.
    private func addToNextDNS(_ domains: [String]) async -> (added: [String], existing: [String], failure: String?) {
        var added: [String] = []
        var existing: [String] = []
        for domain in domains {
            do {
                try await client.add(domain: domain)
                added.append(domain)
            } catch NextDNSError.duplicate {
                existing.append(domain)
            } catch {
                return (added, existing, error.localizedDescription)
            }
        }
        return (added, existing, nil)
    }

    // MARK: Enable / disable / delete

    /// Optimistically flips the toggle and rolls back if the request fails.
    func setActive(_ active: Bool, for entry: DenylistEntry) async {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].active = active
        holdPosition(of: [entry.id])
        do {
            try await client.setActive(active, for: entry.id)
            errorMessage = nil
            saveOfflineCopy()
        } catch {
            if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i].active = !active }
            errorMessage = error.localizedDescription
        }
    }

    /// Enables or disables many domains at once (skipping ones already in the requested state).
    func setActive(_ active: Bool, forDomains domains: Set<String>) async {
        let targets = entries.filter { domains.contains($0.id) && $0.active != active }.map(\.id)
        guard !targets.isEmpty else { return }
        let targetSet = Set(targets)
        for index in entries.indices where targetSet.contains(entries[index].id) {
            entries[index].active = active
        }
        holdPosition(of: targetSet)
        logs.add(.info, "\(active ? "Enabling" : "Disabling") \(countText(targets.count, "domain"))")
        do {
            for domain in targets { try await client.setActive(active, for: domain) }
            errorMessage = nil
            saveOfflineCopy()
        } catch {
            let message = error.localizedDescription
            await refresh() // resync to the server's actual state after a partial failure
            errorMessage = message
        }
    }

    /// Deletes domains from NextDNS and moves them to the Trash (kept for the period chosen in Settings, restorable).
    /// Domains NextDNS no longer has are ignored.
    ///
    /// The list updates first, so the rows leave at once, and each domain then lands in the Trash as soon as
    /// NextDNS confirms it. A folder whose domains are all deleted is remembered in the Trash (by name); if only some of its domains are deleted, those are just taken out of the folder.
    func deleteDomains(_ domains: Set<String>) async {
        let snapshot = entries.filter { domains.contains($0.id) }.sorted { $0.id < $1.id }
        guard !snapshot.isEmpty else { return }
        let ids = Set(snapshot.map(\.id))

        let groupsBefore = groups.groups
        var folders: [String: String] = [:]
        var folderNotes: [String: String] = [:]
        for group in groupsBefore where !group.domains.isEmpty && group.domains.allSatisfy(ids.contains) {
            let note = notes.note(.group, for: group.id.uuidString)
            for domain in group.domains {
                folders[domain] = group.name
                folderNotes[domain] = note
            }
        }

        withAnimation(Self.change) {
            entries.removeAll { ids.contains($0.id) }
            groups.removeDomains(ids)
        }
        logs.add(.info, "Deleting \(countText(snapshot.count, "domain")) (moving to the Trash)")

        var deleted: Set<String> = []
        var failure: String?
        for entry in snapshot {
            do {
                try await client.delete(domain: entry.id)
                let folder = folders[entry.id]
                let item = DeletedDomain(id: entry.id, active: entry.active, deletedAt: .now,
                                         groupName: folder, groupNote: folderNotes[entry.id])
                withAnimation(Self.change) { recentlyDeleted.add([item]) }
                deleted.insert(entry.id)
            } catch NextDNSError.notFound {
                continue
            } catch {
                failure = error.localizedDescription
                break
            }
        }

        if let failure {
            // Domains that weren't deleted come back, with their folders.
            groups.restore(groupsBefore, excluding: deleted)
            await refresh() // resync with the server after a partial failure
            errorMessage = failure
        } else {
            errorMessage = nil
            saveOfflineCopy()
        }
    }

    // MARK: Trash

    /// Re-adds deleted domains to NextDNS with their previous enabled state, and brings back a folder that
    /// was deleted with them. Each domain leaves the Trash and appears in the list as soon as NextDNS confirms it.
    func restore(_ ids: Set<String>) async {
        let items = recentlyDeleted.items.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        logs.add(.info, "Restoring \(countText(items.count, "domain"))")

        var restored: [DeletedDomain] = []
        var failure: String?
        for item in items {
            do {
                try await client.add(domain: item.id, active: item.active)
            } catch NextDNSError.duplicate {
                // already blocked again
            } catch {
                failure = error.localizedDescription
                break
            }
            restored.append(item)
            withAnimation(Self.change) {
                recentlyDeleted.remove([item.id])
                if !entries.contains(where: { $0.id == item.id }) {
                    entries.append(DenylistEntry(id: item.id, active: item.active))
                }
            }
        }

        withAnimation(Self.change) { regroup(restored) }
        await refresh()
        if let failure { errorMessage = failure }
    }

    /// Forgets deleted domains for good (they are already removed from NextDNS).
    func deletePermanently(_ ids: Set<String>) {
        recentlyDeleted.remove(ids)
        notes.remove(.deny, keys: ids)
        logs.add(.info, "Permanently removed \(countText(ids.count, "domain")) from the Trash")
    }

    /// Puts restored domains back into the folder they were deleted with (recreating it if needed).
    private func regroup(_ items: [DeletedDomain]) {
        var byGroup: [String: [String]] = [:]
        var noteByGroup: [String: String] = [:]
        for item in items {
            guard let name = item.groupName else { continue }
            byGroup[name, default: []].append(item.id)
            if let note = item.groupNote { noteByGroup[name] = note }
        }
        for (name, domains) in byGroup {
            if let existing = groups.groups.first(where: { $0.name == name }) {
                groups.move(Set(domains), to: existing)
            } else {
                groups.create(name: name, domains: domains.sorted())
                // The recreated folder is a new group, so give it back the note it had.
                if let note = noteByGroup[name],
                   let created = groups.groups.first(where: { $0.name == name }) {
                    notes.setNote(note, .group, for: created.id.uuidString)
                }
            }
        }
    }

    // MARK: Groups

    /// Creates a group from pasted domains (added to NextDNS first) and/or domains already in the denylist.
    func createGroup(name: String, pastedText: String = "",
                     existingDomains: [String] = []) async -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            reject("Give the group a name.")
            return false
        }

        let pasted: [String]
        do {
            pasted = try Self.parseDomains(pastedText)
        } catch {
            reject(error.localizedDescription)
            return false
        }
        guard !pasted.isEmpty || !existingDomains.isEmpty else {
            reject("Add at least one domain to the group.")
            return false
        }

        let result = await addToNextDNS(pasted)
        // Pasted domains that were added or already existed all belong in the group.
        var members = existingDomains
        for domain in result.added + result.existing where !members.contains(domain) { members.append(domain) }

        if !members.isEmpty {
            groups.create(name: trimmedName, domains: members)
            logs.add(.info, "Created the group “\(trimmedName)” with \(countText(members.count, "domain"))")
        }
        await refresh()
        if let failure = result.failure { errorMessage = failure }
        return result.failure == nil
    }

    /// Enables or disables every domain in the group.
    func setActive(_ active: Bool, for group: DenylistGroup) async {
        await setActive(active, forDomains: Set(group.domains))
    }

    func moveToGroup(_ domains: Set<String>, group: DenylistGroup) {
        groups.move(domains, to: group)
        logs.add(.info, "Moved \(countText(domains.count, "domain")) to the group “\(group.name)”")
    }

    func removeFromGroups(_ domains: Set<String>) {
        groups.removeDomains(domains)
        logs.add(.info, "Removed \(countText(domains.count, "domain")) from their groups")
    }

    /// Dissolves the group but leaves its domains in the denylist.
    func ungroup(_ group: DenylistGroup) {
        groups.remove(group)
        notes.remove(.group, keys: [group.id.uuidString])
        logs.add(.info, "Ungrouped “\(group.name)” (domains kept)")
    }
}
