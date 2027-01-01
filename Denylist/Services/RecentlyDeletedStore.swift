import Foundation
import Observation

/// Domains deleted in the app, kept in `RecentlyDeleted.plist` (inside the app sandbox) for the retention period (1 month unless the user chose another).
/// They are already gone from NextDNS (so no longer blocked); this only remembers them for restoring.
@Observable
final class RecentlyDeletedStore {
    /// Days a deleted domain is kept. Set from the user's preference.
    var retentionDays = TrashRetention.standard.days

    private struct Stored: Codable {
        var items: [DeletedDomain] = []
    }

    /// Newest first.
    private(set) var items: [DeletedDomain]
    private var fileURL: URL

    init(fileURL: URL = SettingsStore.defaultFileURL.deletingLastPathComponent().appending(path: "RecentlyDeleted.plist")) {
        self.fileURL = fileURL
        items = Self.load(from: fileURL)
    }

    /// Points the store at another profile's file and loads its items.
    func use(fileURL newURL: URL) {
        fileURL = newURL
        items = Self.load(from: newURL)
    }

    private static func load(from url: URL) -> [DeletedDomain] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? PropertyListDecoder().decode(Stored.self, from: data) else { return [] }
        return stored.items
    }

    /// Adds items; a domain already present is replaced by the newer record.
    func add(_ newItems: [DeletedDomain]) {
        guard !newItems.isEmpty else { return }
        let ids = Set(newItems.map(\.id))
        items.removeAll { ids.contains($0.id) }
        items.append(contentsOf: newItems)
        items.sort { $0.deletedAt > $1.deletedAt }
        save()
    }

    func remove(_ ids: Set<String>) {
        guard items.contains(where: { ids.contains($0.id) }) else { return }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    /// Permanently forgets items older than the retention period. Returns how many were dropped.
    @discardableResult
    func purgeExpired(now: Date = .now) -> Int {
        let before = items.count
        items.removeAll { Self.daysLeft(for: $0, retentionDays: retentionDays, now: now) <= 0 }
        let removed = before - items.count
        if removed > 0 { save() }
        return removed
    }

    /// Whole days remaining before automatic removal (0 means it expires today / is due).
    static func daysLeft(for item: DeletedDomain, retentionDays: Int = TrashRetention.standard.days,
                         now: Date = .now) -> Int {
        let elapsed = Calendar.current.dateComponents([.day], from: item.deletedAt, to: now).day ?? 0
        return retentionDays - elapsed
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            try encoder.encode(Stored(items: items)).write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save recently deleted domains: \(error.localizedDescription)")
        }
    }
}
