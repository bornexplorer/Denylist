import Foundation
import Testing
@testable import Denylist

/// Pure model and storage behaviour for multiple profiles (no network).
@Suite("Profile storage")
struct ProfileStorageTests {
    @Test func displayNameFallsBackToIDWhenUnnamed() {
        #expect(NextDNSProfile(id: "abc123", name: nil, role: "owner").displayName == "abc123")
        #expect(NextDNSProfile(id: "abc123", name: "  ", role: "owner").displayName == "abc123")
        #expect(NextDNSProfile(id: "abc123", name: "Home", role: "owner").displayName == "Home")
    }

    @Test func viewersCannotEdit() {
        #expect(NextDNSProfile(id: "a", name: nil, role: "viewer").canEdit == false)
        #expect(NextDNSProfile(id: "a", name: nil, role: "editor").canEdit)
        #expect(NextDNSProfile(id: "a", name: nil, role: "owner").canEdit)
        #expect(NextDNSProfile(id: "a", name: nil, role: nil).canEdit)
    }

    @Test func oldSettingsFileWithoutProfilesStillLoads() throws {
        let url = temporaryFileURL("Settings.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = try PropertyListSerialization.data(fromPropertyList: ["profileID": "abc123", "apiKey": "key"],
                                                        format: .xml, options: 0)
        try legacy.write(to: url)

        let settings = SettingsStore(fileURL: url)
        #expect(settings.profileID == "abc123")
        #expect(settings.apiKey == "key")
        #expect(settings.profiles.isEmpty)
        #expect(settings.canEdit) // unknown role must not lock the user out
    }

    @Test func profilesAndActiveProfileRoundTrip() throws {
        let url = temporaryFileURL("Settings.plist")
        let settings = SettingsStore(fileURL: url)
        try settings.save(profileID: "a1", apiKey: "key")
        try settings.setProfiles([NextDNSProfile(id: "a1", name: "Home", role: "owner"),
                                  NextDNSProfile(id: "b2", name: nil, role: "viewer")])
        try settings.setActiveProfile("b2")

        let reloaded = SettingsStore(fileURL: url)
        #expect(reloaded.profileID == "b2")
        #expect(reloaded.profiles.count == 2)
        #expect(reloaded.activeProfile?.canEdit == false)
        #expect(reloaded.canEdit == false)
    }

    @Test func changingTheAPIKeyDropsTheCachedProfiles() throws {
        let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
        try settings.save(profileID: "a1", apiKey: "key")
        try settings.setProfiles([NextDNSProfile(id: "a1", name: "Home", role: "owner")])

        try settings.save(profileID: "a1", apiKey: "key") // same key: kept
        #expect(settings.profiles.count == 1)
        try settings.save(profileID: "a1", apiKey: "other") // different key: another account
        #expect(settings.profiles.isEmpty)
    }

    @Test func fileNamesArePerProfileAndSafe() {
        let dir = temporaryFileURL("x").deletingLastPathComponent()
        #expect(ProfileFiles.url("Groups", profileID: "a1", in: dir).lastPathComponent == "Groups-a1.plist")
        #expect(ProfileFiles.url("Groups", profileID: "", in: dir).lastPathComponent == "Groups.plist")
        // Path separators can never escape the directory.
        let hostile = ProfileFiles.url("Groups", profileID: "../evil", in: dir)
        #expect(hostile.deletingLastPathComponent() == dir)
    }

    @Test func legacyFilesMoveToTheFirstProfileOnly() throws {
        let dir = temporaryFileURL("x").deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy = dir.appending(path: "Groups.plist")
        try Data("legacy".utf8).write(to: legacy)

        ProfileFiles.migrateLegacy("Groups", to: "a1", in: dir)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileManager.default.fileExists(atPath: ProfileFiles.url("Groups", profileID: "a1", in: dir).path))

        // A second profile must not inherit anything.
        ProfileFiles.migrateLegacy("Groups", to: "b2", in: dir)
        #expect(!FileManager.default.fileExists(atPath: ProfileFiles.url("Groups", profileID: "b2", in: dir).path))
    }

    @Test func groupsStayWithTheirProfile() {
        let dir = temporaryFileURL("x").deletingLastPathComponent()
        let fileA = ProfileFiles.url("Groups", profileID: "a1", in: dir)
        let fileB = ProfileFiles.url("Groups", profileID: "b2", in: dir)

        let store = GroupStore(fileURL: fileA)
        store.create(name: "Ads", domains: ["ads.example"])
        #expect(store.groups.count == 1)

        store.use(fileURL: fileB)
        #expect(store.groups.isEmpty)
        store.prune(keeping: ["other.example"]) // would have wiped profile A's group if shared
        store.create(name: "News", domains: ["news.example"])

        store.use(fileURL: fileA)
        #expect(store.groups.map(\.name) == ["Ads"])
        store.use(fileURL: fileB)
        #expect(store.groups.map(\.name) == ["News"])
    }
}

extension MockNetwork {
    @Suite("Profiles API")
    @MainActor
    struct ProfilesAPITests {
        private static let listJSON = """
        {"data":[{"id":"abc123","fingerprint":"fp1","name":"Home","role":"owner"},
                 {"id":"def456","fingerprint":"fp2","name":null,"role":"viewer"}]}
        """

        @Test func fetchProfilesUsesTheProfileLessPathAndDecodesNullNames() async throws {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let client = NextDNSClient(profileID: "", apiKey: "secret", session: MockURLProtocol.makeSession())
            let profiles = try await client.fetchProfiles()

            #expect(profiles.map(\.id) == ["abc123", "def456"])
            #expect(profiles[0].name == "Home")
            #expect(profiles[1].name == nil)
            #expect(profiles[1].role == "viewer")
            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "GET")
            #expect(request.path == "/profiles")
            #expect(request.apiKey == "secret")
        }

        @Test func fetchProfilesRejectsABadKey() async {
            MockURLProtocol.install { _ in (401, "") }
            let client = NextDNSClient(profileID: "", apiKey: "bad", session: MockURLProtocol.makeSession())
            await #expect(throws: (any Error).self) { try await client.fetchProfiles() }
        }

        private func makeModel(profileID: String, switches: Counter) throws -> (ProfilesViewModel, SettingsStore) {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: profileID, apiKey: "secret")
            let dir = temporaryFileURL("x").deletingLastPathComponent()
            let model = ProfilesViewModel(settings: settings,
                                          groups: GroupStore(fileURL: dir.appending(path: "g.plist")),
                                          recentlyDeleted: RecentlyDeletedStore(fileURL: dir.appending(path: "r.plist")),
                                          logs: LogStore(),
                                          session: MockURLProtocol.makeSession(),
                                          directory: dir) { switches.count += 1 }
            return (model, settings)
        }

        @Test func creatingAProfilePostsTheNameAndSwitchesToIt() async throws {
            MockURLProtocol.install { request in
                request.method == "POST" ? (200, #"{"data":{"id":"def456"}}"#) : (200, Self.listJSON)
            }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "abc123", switches: switches)

            let failure = await model.create(name: "  Kids  ")

            #expect(failure == nil)
            let post = try #require(MockURLProtocol.requests.first { $0.method == "POST" })
            #expect(post.path == "/profiles")
            #expect(post.apiKey == "secret")
            let body = try JSONSerialization.jsonObject(with: try #require(post.body)) as? [String: String]
            #expect(body == ["name": "Kids"])
            #expect(settings.profileID == "def456")
            #expect(switches.count == 1)
        }

        @Test func aNewProfileIsFoundEvenIfNextDNSDoesNotReturnItsID() async throws {
            MockURLProtocol.install { request in
                request.method == "POST" ? (200, "{}") : (200, Self.listJSON)
            }
            let (model, settings) = try makeModel(profileID: "abc123", switches: Counter())
            try settings.setProfiles([NextDNSProfile(id: "abc123", name: "Home", role: "owner")])

            _ = await model.create(name: "Kids")
            #expect(settings.profileID == "def456")
        }

        @Test func anEmptyNameSendsNothingAndAFailureIsReported() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let (model, settings) = try makeModel(profileID: "abc123", switches: Counter())

            #expect(await model.create(name: "   ") != nil)
            #expect(MockURLProtocol.requests.isEmpty)

            #expect(await model.create(name: "Kids") != nil)
            #expect(settings.profileID == "abc123")
        }

        @Test func deletingTheActiveProfileSwitchesToAnotherOne() async throws {
            let remaining = #"{"data":[{"id":"def456","name":"Work","role":"owner"}]}"#
            MockURLProtocol.install { request in
                request.method == "DELETE" ? (204, "") : (200, remaining)
            }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "abc123", switches: switches)
            try settings.setProfiles([NextDNSProfile(id: "abc123", name: "Home", role: "owner"),
                                      NextDNSProfile(id: "def456", name: "Work", role: "owner")])

            #expect(model.canDeleteActive)
            #expect(await model.deleteActive() == nil)

            let delete = try #require(MockURLProtocol.requests.first { $0.method == "DELETE" })
            #expect(delete.path == "/profiles/abc123")
            #expect(settings.profileID == "def456")
            #expect(settings.profiles.map(\.id) == ["def456"])
        }

        @Test func onlyAnOwnerCanDeleteAndNeverTheLastProfile() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let (model, settings) = try makeModel(profileID: "abc123", switches: Counter())

            try settings.setProfiles([NextDNSProfile(id: "abc123", name: "Home", role: "owner")])
            #expect(!model.canDeleteActive) // the only profile

            try settings.setProfiles([NextDNSProfile(id: "abc123", name: "Home", role: "editor"),
                                      NextDNSProfile(id: "def456", name: "Work", role: "owner")])
            #expect(!model.canDeleteActive) // not the owner
            #expect(await model.deleteActive() != nil)
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @Test func refreshPicksTheFirstProfileWhenNoneIsActive() async throws {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "", switches: switches)

            await model.refresh()
            #expect(settings.profileID == "abc123")
            #expect(settings.hasCredentials)
            #expect(model.title == "Home")
            #expect(switches.count == 1)
        }

        @Test func refreshKeepsAValidActiveProfile() async throws {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "def456", switches: switches)

            await model.refresh()
            #expect(settings.profileID == "def456")
            #expect(settings.profiles.count == 2)
            #expect(switches.count == 0)
        }

        @Test func selectSwitchesOnceAndIgnoresTheSameProfile() async throws {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "abc123", switches: switches)
            await model.refresh()

            await model.select("def456")
            await model.select("def456")
            #expect(settings.profileID == "def456")
            #expect(settings.canEdit == false)
            #expect(switches.count == 1)
        }

        @Test func aFailedListingKeepsTheCurrentProfile() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let switches = Counter()
            let (model, settings) = try makeModel(profileID: "abc123", switches: switches)

            await model.refresh()
            #expect(settings.profileID == "abc123")
            #expect(model.errorMessage != nil)
            #expect(switches.count == 0)
        }
    }
}

/// Mutable counter for closures that must stay Sendable-friendly in tests.
@MainActor
final class Counter {
    var count = 0
}
