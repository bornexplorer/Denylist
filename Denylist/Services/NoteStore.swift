import Foundation
import Observation

/// Short notes the user writes about a domain or a group ("why is this blocked?"). NextDNS has no notes, so
/// they live only on this Mac, one file per profile (`Notes-<id>.plist`, inside the app sandbox). They are never
/// sent anywhere and never written to the activity log.
@Observable
final class NoteStore {
    /// What a note is attached to. A domain can be in both lists, so each list has its own notes.
    enum Scope: Sendable {
        case deny, allow
        /// Keyed by the group's id (`UUID().uuidString`).
        case group
    }

    /// Notes are meant to be short.
    static let maxLength = 200
    /// File base name, used with `ProfileFiles.url(_:profileID:)`.
    static let fileBase = "Notes"

    private struct Stored: Codable {
        var deny: [String: String] = [:]
        var allow: [String: String] = [:]
        var group: [String: String] = [:]

        subscript(scope: Scope) -> [String: String] {
            get {
                switch scope {
                case .deny: deny
                case .allow: allow
                case .group: group
                }
            }
            set {
                switch scope {
                case .deny: deny = newValue
                case .allow: allow = newValue
                case .group: group = newValue
                }
            }
        }
    }

    private var stored: Stored
    /// Where the notes are saved. `nil` keeps them in memory only (tests, and before a profile is chosen).
    private var fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL {
            stored = Self.load(from: fileURL)
        } else {
            stored = Stored()
        }
    }

    /// Points the store at another profile's file and loads its notes.
    func use(fileURL newURL: URL?) {
        fileURL = newURL
        if let newURL {
            stored = Self.load(from: newURL)
        } else {
            stored = Stored()
        }
    }

    private static func load(from url: URL) -> Stored {
        guard let data = try? Data(contentsOf: url),
              let stored = try? PropertyListDecoder().decode(Stored.self, from: data) else { return Stored() }
        return stored
    }

    // MARK: Reading

    func note(_ scope: Scope, for key: String) -> String? {
        stored[scope][key]
    }

    /// Whether the note for `key` contains `query` (already lowercased by the caller). Used by search.
    func matches(_ query: String, _ scope: Scope, for key: String) -> Bool {
        guard !query.isEmpty, let note = stored[scope][key] else { return false }
        return note.lowercased().contains(query)
    }

    // MARK: Changing

    /// Saves the note, trimmed and cut to `maxLength` characters. Empty text removes the note.
    func setNote(_ text: String, _ scope: Scope, for key: String) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard stored[scope][key] != (trimmed.isEmpty ? nil : trimmed) else { return }
        stored[scope][key] = trimmed.isEmpty ? nil : trimmed
        save()
    }

    func remove(_ scope: Scope, keys: some Sequence<String>) {
        let present = keys.filter { stored[scope][$0] != nil }
        guard !present.isEmpty else { return }
        for key in present { stored[scope][key] = nil }
        save()
    }

    /// Forgets notes whose key is not in `keys` any more (a domain deleted elsewhere, a group that is gone).
    func prune(_ scope: Scope, keeping keys: Set<String>) {
        let gone = stored[scope].keys.filter { !keys.contains($0) }
        remove(scope, keys: gone)
    }

    // MARK: Saving

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            try encoder.encode(stored).write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save notes: \(error.localizedDescription)")
        }
    }
}
