import Foundation
import Observation

/// Holds the user's NextDNS credentials, persisted in a property list inside the
/// app's sandbox container (Application Support). Nothing is synced or sent anywhere.
///
/// `profileID` is the *active* profile. `profiles` is the last list NextDNS returned for the API key,
/// cached so the profile name can be shown before the network answers.
@Observable
final class SettingsStore {
    /// On-disk representation of the plist. New fields are optional so older files still load.
    private struct Stored: Codable {
        var profileID = ""
        var apiKey = ""
        var profiles: [NextDNSProfile]?
    }

    var profileID: String
    var apiKey: String
    private(set) var profiles: [NextDNSProfile]

    var hasCredentials: Bool {
        !profileID.isEmpty && !apiKey.isEmpty
    }

    /// The active profile, if it is in the cached list.
    var activeProfile: NextDNSProfile? {
        profiles.first { $0.id == profileID }
    }

    /// False only when NextDNS says the active profile is view-only for this account.
    var canEdit: Bool { activeProfile?.canEdit ?? true }

    private let fileURL: URL

    init(fileURL: URL = SettingsStore.defaultFileURL) {
        self.fileURL = fileURL
        let stored = Self.load(from: fileURL)
        profileID = stored.profileID
        apiKey = stored.apiKey
        profiles = stored.profiles ?? []
    }

    /// `~/Library/Containers/<bundle id>/Data/Library/Application Support/<bundle id>/Settings.plist`
    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let bundleID = Bundle.main.bundleIdentifier ?? "Denylist"
        return base.appending(path: bundleID, directoryHint: .isDirectory)
            .appending(path: "Settings.plist")
    }

    /// Persists the given credentials (file readable only by the current user) and updates the in-memory values.
    /// The cached profile list is kept only while the API key is unchanged.
    func save(profileID: String, apiKey: String) throws {
        let newKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = Stored(profileID: profileID.trimmingCharacters(in: .whitespacesAndNewlines),
                            apiKey: newKey,
                            profiles: newKey == self.apiKey ? profiles : [])
        try write(stored)
        self.profileID = stored.profileID
        self.apiKey = stored.apiKey
        self.profiles = stored.profiles ?? []
    }

    /// Switches the active profile (the API key stays).
    func setActiveProfile(_ id: String) throws {
        try write(Stored(profileID: id, apiKey: apiKey, profiles: profiles))
        profileID = id
    }

    /// Remembers the profile list NextDNS returned.
    func setProfiles(_ newProfiles: [NextDNSProfile]) throws {
        try write(Stored(profileID: profileID, apiKey: apiKey, profiles: newProfiles))
        profiles = newProfiles
    }

    /// Removes the stored credentials entirely.
    func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        profileID = ""
        apiKey = ""
        profiles = []
    }

    // MARK: Private

    private func write(_ stored: Stored) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        try encoder.encode(stored).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func load(from url: URL) -> Stored {
        guard let data = try? Data(contentsOf: url),
              let stored = try? PropertyListDecoder().decode(Stored.self, from: data) else {
            return Stored()
        }
        return stored
    }
}
