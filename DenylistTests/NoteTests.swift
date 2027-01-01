import Foundation
import Testing
@testable import Denylist

@Suite("Notes storage")
struct NoteStoreTests {
    @Test func aNoteCanBeSetReadAndRemoved() {
        let store = NoteStore()
        #expect(store.note(.deny, for: "a.com") == nil)
        store.setNote("Ads", .deny, for: "a.com")
        #expect(store.note(.deny, for: "a.com") == "Ads")
        store.setNote("", .deny, for: "a.com")
        #expect(store.note(.deny, for: "a.com") == nil)
    }

    @Test func textIsTrimmedAndWhitespaceOnlyRemovesTheNote() {
        let store = NoteStore()
        store.setNote("  \n Tracker \n ", .allow, for: "a.com")
        #expect(store.note(.allow, for: "a.com") == "Tracker")
        store.setNote("   \n ", .allow, for: "a.com")
        #expect(store.note(.allow, for: "a.com") == nil)
    }

    @Test func notesAreCutToTheLimit() {
        let store = NoteStore()
        store.setNote(String(repeating: "x", count: NoteStore.maxLength + 50), .deny, for: "a.com")
        #expect(store.note(.deny, for: "a.com")?.count == NoteStore.maxLength)
    }

    @Test func listsAndGroupsKeepTheirOwnNotes() {
        let store = NoteStore()
        store.setNote("deny note", .deny, for: "a.com")
        store.setNote("allow note", .allow, for: "a.com")
        store.setNote("group note", .group, for: "a.com")
        #expect(store.note(.deny, for: "a.com") == "deny note")
        #expect(store.note(.allow, for: "a.com") == "allow note")
        #expect(store.note(.group, for: "a.com") == "group note")
    }

    @Test func notesSurviveBeingSavedAndReloaded() {
        let url = temporaryFileURL("Notes.plist")
        let first = NoteStore(fileURL: url)
        first.setNote("Work only", .deny, for: "a.com")
        first.setNote("Kids", .group, for: "G1")
        let second = NoteStore(fileURL: url)
        #expect(second.note(.deny, for: "a.com") == "Work only")
        #expect(second.note(.group, for: "G1") == "Kids")
    }

    @Test func eachProfileHasItsOwnFile() {
        let dir = temporaryFileURL("x").deletingLastPathComponent()
        let store = NoteStore(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: "one", in: dir))
        store.setNote("for one", .deny, for: "a.com")
        store.use(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: "two", in: dir))
        #expect(store.note(.deny, for: "a.com") == nil)
        store.use(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: "one", in: dir))
        #expect(store.note(.deny, for: "a.com") == "for one")
        #expect(ProfileFiles.url(NoteStore.fileBase, profileID: "one", in: dir).lastPathComponent == "Notes-one.plist")
    }

    @Test func pruneKeepsOnlyTheGivenKeys() {
        let store = NoteStore()
        store.setNote("1", .deny, for: "keep.com")
        store.setNote("2", .deny, for: "gone.com")
        store.setNote("3", .allow, for: "gone.com")
        store.prune(.deny, keeping: ["keep.com"])
        #expect(store.note(.deny, for: "keep.com") == "1")
        #expect(store.note(.deny, for: "gone.com") == nil)
        #expect(store.note(.allow, for: "gone.com") == "3") // other scopes are untouched
    }

    @Test func searchMatchesNoteTextIgnoringCase() {
        let store = NoteStore()
        store.setNote("Blocked for Work hours", .deny, for: "a.com")
        #expect(store.matches("work", .deny, for: "a.com"))
        #expect(!store.matches("school", .deny, for: "a.com"))
        #expect(!store.matches("work", .allow, for: "a.com"))
        #expect(!store.matches("", .deny, for: "a.com"))
        #expect(!store.matches("work", .deny, for: "nonote.com"))
    }
}

extension MockNetwork {
    @Suite("Notes follow their domains")
    @MainActor
    struct NoteBehaviourTests {
        private nonisolated static func listJSON(_ entries: [(String, Bool)]) -> String {
            let items = entries.map { "{\"id\":\"\($0.0)\",\"active\":\($0.1)}" }.joined(separator: ",")
            return "{\"data\":[\(items)]}"
        }

        private struct Fixture {
            let vm: DenylistViewModel
            let groups: GroupStore
            let trash: RecentlyDeletedStore
            let notes: NoteStore
            let logs: LogStore
        }

        private func makeFixture() throws -> Fixture {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            let groups = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
            let trash = RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist"))
            let notes = NoteStore()
            let logs = LogStore()
            let vm = DenylistViewModel(settings: settings, groups: groups, logs: logs, recentlyDeleted: trash,
                                       notes: notes, session: MockURLProtocol.makeSession())
            return Fixture(vm: vm, groups: groups, trash: trash, notes: notes, logs: logs)
        }

        @Test func aDeletedDomainKeepsItsNoteAndRestoringBringsItBack() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.notes.setNote("Ads", .deny, for: "a.com")

            await fixture.vm.deleteDomains(["a.com"])
            #expect(fixture.trash.items.map(\.id) == ["a.com"])
            #expect(fixture.notes.note(.deny, for: "a.com") == "Ads")

            await fixture.vm.restore(["a.com"])
            #expect(fixture.notes.note(.deny, for: "a.com") == "Ads")
        }

        @Test func deletingFromTheTrashForGoodRemovesTheNote() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.notes.setNote("Ads", .deny, for: "a.com")
            await fixture.vm.deleteDomains(["a.com"])

            fixture.vm.deletePermanently(["a.com"])
            #expect(fixture.notes.note(.deny, for: "a.com") == nil)
        }

        @Test func aWholeFolderRestoredGetsItsNoteBack() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true), ("b.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.groups.create(name: "Work", domains: ["a.com", "b.com"])
            let original = try #require(fixture.groups.groups.first)
            fixture.notes.setNote("Office stuff", .group, for: original.id.uuidString)

            await fixture.vm.deleteDomains(["a.com", "b.com"])
            #expect(fixture.trash.items.allSatisfy { $0.groupNote == "Office stuff" })

            await fixture.vm.restore(["a.com", "b.com"])
            let recreated = try #require(fixture.groups.groups.first { $0.name == "Work" })
            #expect(fixture.notes.note(.group, for: recreated.id.uuidString) == "Office stuff")
        }

        @Test func ungroupingRemovesTheGroupNote() throws {
            let fixture = try makeFixture()
            fixture.groups.create(name: "Work", domains: ["a.com"])
            let group = try #require(fixture.groups.groups.first)
            fixture.notes.setNote("Office", .group, for: group.id.uuidString)

            fixture.vm.ungroup(group)
            #expect(fixture.notes.note(.group, for: group.id.uuidString) == nil)
        }

        @Test func reloadingForgetsNotesOfDomainsThatAreGone() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { _ in (200, Self.listJSON([("a.com", true)])) }
            fixture.notes.setNote("kept", .deny, for: "a.com")
            fixture.notes.setNote("orphan", .deny, for: "gone.com")
            fixture.notes.setNote("orphan group", .group, for: UUID().uuidString)

            await fixture.vm.refresh()

            #expect(fixture.notes.note(.deny, for: "a.com") == "kept")
            #expect(fixture.notes.note(.deny, for: "gone.com") == nil)
        }

        @Test func aDomainWaitingInTheTrashKeepsItsNoteAcrossReloads() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { _ in (200, Self.listJSON([])) }
            fixture.trash.add([DeletedDomain(id: "trashed.com", active: true, deletedAt: .now, groupName: nil)])
            fixture.notes.setNote("why", .deny, for: "trashed.com")

            await fixture.vm.refresh()
            #expect(fixture.notes.note(.deny, for: "trashed.com") == "why")
        }

        @Test func removingAnAllowedDomainRemovesItsNote() async throws {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            let notes = NoteStore()
            let model = AllowlistViewModel(settings: settings, logs: LogStore(), notes: notes,
                                           session: MockURLProtocol.makeSession())
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("ok.com", true)])) : (204, "")
            }
            await model.refresh()
            notes.setNote("Needed for banking", .allow, for: "ok.com")

            await model.delete(DenylistEntry(id: "ok.com", active: true))
            #expect(notes.note(.allow, for: "ok.com") == nil)
        }

        @Test func noteTextNeverReachesTheActivityLog() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.notes.setNote("SECRET-NOTE-TEXT", .deny, for: "a.com")
            await fixture.vm.deleteDomains(["a.com"])
            await fixture.vm.restore(["a.com"])

            #expect(!fixture.logs.entries.contains { $0.message.contains("SECRET-NOTE-TEXT") })
            #expect(!MockURLProtocol.requests.contains { ($0.bodyString ?? "").contains("SECRET-NOTE-TEXT") })
        }

        @Test func deletingAProfileRemovesItsNotesFile() async throws {
            let remaining = #"{"data":[{"id":"def456","name":"Work","role":"owner"}]}"#
            MockURLProtocol.install { request in
                request.method == "DELETE" ? (204, "") : (200, remaining)
            }
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "secret")
            try settings.setProfiles([NextDNSProfile(id: "abc123", name: "Home", role: "owner"),
                                      NextDNSProfile(id: "def456", name: "Work", role: "owner")])
            let dir = temporaryFileURL("x").deletingLastPathComponent()
            let notes = NoteStore(fileURL: ProfileFiles.url(NoteStore.fileBase, profileID: "abc123", in: dir))
            notes.setNote("x", .deny, for: "a.com")
            let file = ProfileFiles.url(NoteStore.fileBase, profileID: "abc123", in: dir)
            #expect(FileManager.default.fileExists(atPath: file.path))

            let model = ProfilesViewModel(settings: settings,
                                          groups: GroupStore(fileURL: dir.appending(path: "g.plist")),
                                          recentlyDeleted: RecentlyDeletedStore(fileURL: dir.appending(path: "r.plist")),
                                          notes: notes, logs: LogStore(),
                                          session: MockURLProtocol.makeSession(), directory: dir)
            #expect(await model.deleteActive() == nil)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }
}
