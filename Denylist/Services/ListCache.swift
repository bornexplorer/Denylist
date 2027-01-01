import Foundation

/// Remembers the last Deny and Allow lists loaded from NextDNS, one file per profile, so a tab can still show
/// something when the Mac is offline. The files sit next to the groups and the Trash (inside the app sandbox) and
/// are removed when the API key is cleared or the profile is deleted.
struct ListCache: Sendable {
    /// File base names. They all start with `Cached`, which is how `removeAll` finds them.
    static let denylist = "CachedDenylist"
    static let allowlist = "CachedAllowlist"
    static let allNames = [denylist, allowlist]

    var directory: URL = ProfileFiles.directory

    /// A saved list and when it was loaded from NextDNS.
    struct Snapshot: Codable, Equatable {
        var entries: [DenylistEntry]
        var savedAt: Date
    }

    func load(_ name: String, profileID: String) -> Snapshot? {
        let url = ProfileFiles.url(name, profileID: profileID, in: directory)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(Snapshot.self, from: data)
    }

    func save(_ entries: [DenylistEntry], as name: String, profileID: String, at date: Date = .now) {
        let url = ProfileFiles.url(name, profileID: profileID, in: directory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(Snapshot(entries: entries, savedAt: date)).write(to: url, options: .atomic)
        } catch {
            print("Failed to save the offline copy: \(error.localizedDescription)")
        }
    }

    /// Forgets one profile's saved lists.
    func remove(profileID: String) {
        for name in Self.allNames {
            try? FileManager.default.removeItem(at: ProfileFiles.url(name, profileID: profileID, in: directory))
        }
    }

    /// Forgets every saved list (used when the API key is cleared).
    func removeAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("Cached") && file.pathExtension == "plist" {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
