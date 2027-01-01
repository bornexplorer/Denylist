import Foundation
import Testing
@testable import Denylist

struct GroupStoreTests {
    @Test func createMovesDomainsOutOfOtherGroupsAndDropsEmptyOnes() {
        let store = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
        store.create(name: "A", domains: ["a.com", "b.com"])
        store.create(name: "B", domains: ["a.com", "b.com"]) // takes everything from A

        #expect(store.groups.map(\.name) == ["B"])
        #expect(store.groups[0].domains == ["a.com", "b.com"])
    }

    @Test func moveSortsAddedDomainsAndRemovesEmptiedGroups() throws {
        let store = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
        store.create(name: "A", domains: ["a.com"])
        store.create(name: "B", domains: ["b.com"])
        let target = try #require(store.groups.first { $0.name == "B" })

        store.move(["a.com", "0.com"], to: target)

        #expect(store.groups.map(\.name) == ["B"])
        #expect(Set(store.groups[0].domains) == ["a.com", "b.com", "0.com"])
    }

    @Test func removeDomainsKeepsOtherMembers() {
        let store = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
        store.create(name: "A", domains: ["a.com", "b.com"])
        store.removeDomains(["a.com"])
        #expect(store.groups[0].domains == ["b.com"])
        store.removeDomain("b.com")
        #expect(store.groups.isEmpty)
    }

    @Test func pruneDropsDomainsMissingFromNextDNS() {
        let store = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
        store.create(name: "A", domains: ["a.com", "gone.com"])
        store.create(name: "B", domains: ["alsogone.com"])
        store.prune(keeping: ["a.com"])
        #expect(store.groups.map(\.name) == ["A"])
        #expect(store.groups[0].domains == ["a.com"])
    }

    @Test func persistsAcrossInstances() {
        let url = temporaryFileURL("Groups.plist")
        GroupStore(fileURL: url).create(name: "A", domains: ["a.com"])
        let reloaded = GroupStore(fileURL: url)
        #expect(reloaded.groups.map(\.name) == ["A"])
        #expect(reloaded.groups[0].domains == ["a.com"])
    }
}

struct RecentlyDeletedStoreTests {
    private func item(_ id: String, daysAgo: Int, now: Date) -> DeletedDomain {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        return DeletedDomain(id: id, active: true, deletedAt: date, groupName: nil)
    }

    @Test func daysLeftCountsDownFromThirty() {
        let now = Date.now
        #expect(RecentlyDeletedStore.daysLeft(for: item("a.com", daysAgo: 0, now: now), now: now) == 30)
        #expect(RecentlyDeletedStore.daysLeft(for: item("a.com", daysAgo: 10, now: now), now: now) == 20)
        #expect(RecentlyDeletedStore.daysLeft(for: item("a.com", daysAgo: 30, now: now), now: now) == 0)
    }

    @Test func aShorterRetentionCountsDownAndPurgesSooner() {
        let now = Date.now
        #expect(RecentlyDeletedStore.daysLeft(for: item("a.com", daysAgo: 0, now: now), retentionDays: 1, now: now) == 1)
        #expect(RecentlyDeletedStore.daysLeft(for: item("a.com", daysAgo: 3, now: now), retentionDays: 7, now: now) == 4)

        let store = RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist"))
        store.retentionDays = TrashRetention.week.days
        store.add([item("old.com", daysAgo: 8, now: now), item("new.com", daysAgo: 2, now: now)])

        #expect(store.purgeExpired(now: now) == 1)
        #expect(store.items.map(\.id) == ["new.com"])
    }

    @Test func retentionChoicesAreOneDayOneWeekOneMonth() {
        #expect(TrashRetention.allCases.map(\.days) == [1, 7, 30])
        #expect(TrashRetention.allCases.map(\.label) == ["1 day", "1 week", "1 month"])
        #expect(TrashRetention.standard == .month)
    }

    @Test func purgeRemovesOnlyExpiredItems() {
        let now = Date.now
        let store = RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist"))
        store.add([item("old.com", daysAgo: 31, now: now),
                   item("due.com", daysAgo: 30, now: now),
                   item("new.com", daysAgo: 1, now: now)])

        let removed = store.purgeExpired(now: now)

        #expect(removed == 2)
        #expect(store.items.map(\.id) == ["new.com"])
    }

    @Test func addKeepsNewestFirstAndReplacesDuplicates() {
        let now = Date.now
        let store = RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist"))
        store.add([item("a.com", daysAgo: 5, now: now), item("b.com", daysAgo: 1, now: now)])
        store.add([item("a.com", daysAgo: 0, now: now)])

        #expect(store.items.map(\.id) == ["a.com", "b.com"])
        #expect(store.items.count == 2)
    }

    @Test func removeAndPersist() {
        let now = Date.now
        let url = temporaryFileURL("RecentlyDeleted.plist")
        let store = RecentlyDeletedStore(fileURL: url)
        store.add([item("a.com", daysAgo: 0, now: now), item("b.com", daysAgo: 0, now: now)])
        store.remove(["a.com"])

        #expect(RecentlyDeletedStore(fileURL: url).items.map(\.id) == ["b.com"])
    }
}

struct SettingsStoreTests {
    @Test func saveTrimsAndPersists() throws {
        let url = temporaryFileURL("Settings.plist")
        let store = SettingsStore(fileURL: url)
        #expect(!store.hasCredentials)

        try store.save(profileID: "  abc123 \n", apiKey: " key ")

        #expect(store.profileID == "abc123")
        #expect(store.apiKey == "key")
        #expect(store.hasCredentials)
        let reloaded = SettingsStore(fileURL: url)
        #expect(reloaded.profileID == "abc123")
        #expect(reloaded.apiKey == "key")
    }

    @Test func fileIsReadableOnlyByTheCurrentUser() throws {
        let url = temporaryFileURL("Settings.plist")
        try SettingsStore(fileURL: url).save(profileID: "abc123", apiKey: "key")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func clearRemovesFileAndValues() throws {
        let url = temporaryFileURL("Settings.plist")
        let store = SettingsStore(fileURL: url)
        try store.save(profileID: "abc123", apiKey: "key")
        try store.clear()

        #expect(!store.hasCredentials)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
