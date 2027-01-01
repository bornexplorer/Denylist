import Foundation
import Observation

/// Persists the user's groups in `Groups.plist` next to the settings plist (inside the app sandbox).
@Observable
final class GroupStore {
    private struct Stored: Codable {
        var groups: [DenylistGroup] = []
    }

    private(set) var groups: [DenylistGroup]
    private var fileURL: URL

    init(fileURL: URL = SettingsStore.defaultFileURL.deletingLastPathComponent().appending(path: "Groups.plist")) {
        self.fileURL = fileURL
        groups = Self.load(from: fileURL)
    }

    /// Points the store at another profile's file and loads its groups.
    func use(fileURL newURL: URL) {
        fileURL = newURL
        groups = Self.load(from: newURL)
    }

    private static func load(from url: URL) -> [DenylistGroup] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? PropertyListDecoder().decode(Stored.self, from: data) else { return [] }
        return stored.groups
    }

    /// Creates a group. A domain can belong to only one group, so it is moved out of any other group.
    func create(name: String, domains: [String]) {
        let moved = Set(domains)
        for index in groups.indices { groups[index].domains.removeAll { moved.contains($0) } }
        groups.removeAll { $0.domains.isEmpty }
        groups.append(DenylistGroup(name: name, domains: domains))
        save()
    }

    /// Moves domains into an existing group (removing them from any other group first).
    func move(_ domains: Set<String>, to group: DenylistGroup) {
        guard groups.contains(where: { $0.id == group.id }) else { return }
        for index in groups.indices { groups[index].domains.removeAll { domains.contains($0) } }
        if let target = groups.firstIndex(where: { $0.id == group.id }) {
            groups[target].domains.append(contentsOf: domains.sorted())
        }
        groups.removeAll { $0.domains.isEmpty }
        save()
    }

    /// Takes domains out of whatever groups they are in; the domains stay in the denylist.
    func removeDomains(_ domains: Set<String>) {
        for index in groups.indices { groups[index].domains.removeAll { domains.contains($0) } }
        groups.removeAll { $0.domains.isEmpty }
        save()
    }

    /// Puts back an earlier copy of the groups (e.g. after a delete that only partly went through), leaving
    /// out domains that really are gone.
    func restore(_ snapshot: [DenylistGroup], excluding gone: Set<String>) {
        var restored = snapshot
        for index in restored.indices { restored[index].domains.removeAll { gone.contains($0) } }
        restored.removeAll { $0.domains.isEmpty }
        guard restored != groups else { return }
        groups = restored
        save()
    }

    func remove(_ group: DenylistGroup) {
        groups.removeAll { $0.id == group.id }
        save()
    }

    func removeDomain(_ domain: String) {
        for index in groups.indices { groups[index].domains.removeAll { $0 == domain } }
        groups.removeAll { $0.domains.isEmpty }
        save()
    }

    /// Drops domains that no longer exist in NextDNS (e.g. deleted from another device) and empty groups.
    func prune(keeping existing: Set<String>) {
        let before = groups
        for index in groups.indices { groups[index].domains.removeAll { !existing.contains($0) } }
        groups.removeAll { $0.domains.isEmpty }
        if groups != before { save() }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            try encoder.encode(Stored(groups: groups)).write(to: fileURL, options: .atomic)
        } catch {
            // Groups are a local convenience; failing to persist them must not break the app.
            print("Failed to save groups: \(error.localizedDescription)")
        }
    }
}
