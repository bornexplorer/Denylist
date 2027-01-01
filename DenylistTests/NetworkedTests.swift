import Foundation
import Testing
@testable import Denylist

/// Everything here shares MockURLProtocol's global state, so it runs one test at a time.
extension MockNetwork {
    @Suite
    struct NetworkedTests {
        private let profile = "abc123"
        private let key = "secret-api-key"

        /// Pure helper; nonisolated so the stub closures (which run off the main actor) can call it.
        nonisolated private static func listJSON(_ entries: [(String, Bool)]) -> String {
            let items = entries.map { "{\"id\":\"\($0.0)\",\"active\":\($0.1)}" }.joined(separator: ",")
            return "{\"data\":[\(items)]}"
        }

        private func makeClient(log: LogCollector? = nil, profileID: String? = nil, apiKey: String? = nil) -> NextDNSClient {
            var client = NextDNSClient(profileID: profileID ?? profile, apiKey: apiKey ?? key,
                                       session: MockURLProtocol.makeSession())
            if let log { client.log = { _, message in log.record(message) } }
            return client
        }

        private struct Fixture {
            let vm: DenylistViewModel
            let groups: GroupStore
            let trash: RecentlyDeletedStore
        }

        private func makeFixture() throws -> Fixture {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: profile, apiKey: key)
            let groups = GroupStore(fileURL: temporaryFileURL("Groups.plist"))
            let trash = RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist"))
            let vm = DenylistViewModel(settings: settings, groups: groups, logs: LogStore(),
                                       recentlyDeleted: trash, session: MockURLProtocol.makeSession())
            return Fixture(vm: vm, groups: groups, trash: trash)
        }

        // MARK: Client

        @Test func fetchSendsKeyHeaderAndDecodesEntries() async throws {
            MockURLProtocol.install { _ in (200, Self.listJSON([("a.com", true), ("b.com", false)])) }

            let entries = try await makeClient().fetchDenylist()

            #expect(entries.map(\.id) == ["a.com", "b.com"])
            #expect(entries.map(\.active) == [true, false])
            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "GET")
            #expect(request.path == "/profiles/abc123/denylist")
            #expect(request.apiKey == key)
        }

        @Test func addPostsNormalizedDomain() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().add(domain: "HTTPS://Example.com/path")

            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "POST")
            #expect(request.path == "/profiles/abc123/denylist")
            #expect(request.contentType == "application/json")
            let body = try JSONDecoder().decode(DenylistEntry.self, from: try #require(request.body))
            #expect(body.id == "example.com")
            #expect(body.active)
        }

        @Test func duplicateAnswerBecomesDuplicateError() async {
            MockURLProtocol.install { _ in (200, "{\"errors\":[{\"code\":\"duplicate\"}]}") }
            do {
                try await makeClient().add(domain: "a.com")
                Issue.record("Expected a duplicate error")
            } catch NextDNSError.duplicate {
                // expected
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }

        @Test func unauthorizedAnswerBecomesUnauthorizedError() async {
            MockURLProtocol.install { _ in (401, "") }
            do {
                _ = try await makeClient().fetchDenylist()
                Issue.record("Expected an unauthorized error")
            } catch NextDNSError.unauthorized {
                // expected
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }

        @Test func missingCredentialsFailsWithoutAnyRequest() async {
            MockURLProtocol.install { _ in (200, Self.listJSON([])) }
            do {
                _ = try await makeClient(apiKey: "").fetchDenylist()
                _ = try await makeClient(profileID: " ").fetchDenylist()
                Issue.record("Expected a missing-credentials error")
            } catch NextDNSError.missingCredentials {
                // expected
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @Test func setActiveSendsPatchWithBody() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().setActive(false, for: "a.com")

            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "PATCH")
            #expect(request.path == "/profiles/abc123/denylist/a.com")
            let body = try JSONDecoder().decode([String: Bool].self, from: try #require(request.body))
            #expect(body == ["active": false])
        }

        @Test func logsNeverContainTheKeyOrProfileID() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let log = LogCollector()

            try await makeClient(log: log).delete(domain: "a.com")

            let lines = log.lines
            #expect(lines.count == 1)
            #expect(lines.allSatisfy { !$0.contains(key) && !$0.contains(profile) })
            #expect(lines.first?.contains("DELETE /profiles/•••/denylist/a.com") == true)
        }

        // MARK: Trash flows

        @Test func deleteMovesDomainsToTrashWithGroupAndEnabledState() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true), ("b.com", false)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.groups.create(name: "Work", domains: ["a.com"])

            await fixture.vm.deleteDomains(["a.com", "b.com"])

            let items = Dictionary(uniqueKeysWithValues: fixture.trash.items.map { ($0.id, $0) })
            #expect(Set(items.keys) == ["a.com", "b.com"])
            #expect(items["a.com"]?.groupName == "Work")
            #expect(items["a.com"]?.active == true)
            #expect(items["b.com"]?.groupName == nil)
            #expect(items["b.com"]?.active == false)
            #expect(fixture.groups.groups.isEmpty)
            #expect(fixture.vm.entries.isEmpty)
            #expect(fixture.vm.errorMessage == nil)
        }

        @Test func deletingAWholeFolderRecordsItInTheTrash() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true), ("b.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.groups.create(name: "Work", domains: ["a.com", "b.com"])

            await fixture.vm.deleteDomains(["a.com", "b.com"])

            #expect(fixture.trash.items.allSatisfy { $0.groupName == "Work" })
            #expect(fixture.groups.groups.isEmpty)

            // Restoring brings the folder back.
            await fixture.vm.restore(["a.com", "b.com"])
            #expect(fixture.groups.groups.first?.name == "Work")
            #expect(Set(fixture.groups.groups.first?.domains ?? []) == ["a.com", "b.com"])
        }

        @Test func deletingPartOfAFolderJustTakesThoseDomainsOut() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", true), ("b.com", true)])) : (204, "")
            }
            await fixture.vm.refresh()
            fixture.groups.create(name: "Work", domains: ["a.com", "b.com"])

            await fixture.vm.deleteDomains(["a.com"])

            #expect(fixture.trash.items.map(\.groupName) == [nil])
            #expect(fixture.groups.groups.first?.domains == ["b.com"])
        }

        @Test func deleteIgnoresDomainsNextDNSNoLongerHas() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                switch request.method {
                case "GET": (200, Self.listJSON([("a.com", true)]))
                default: (404, "")
                }
            }
            await fixture.vm.refresh()

            await fixture.vm.deleteDomains(["a.com"])

            #expect(fixture.trash.items.isEmpty)
            #expect(fixture.vm.errorMessage == nil)
        }

        @Test func deletePartialFailureKeepsWhatWasDeleted() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                switch (request.method, request.path) {
                case ("GET", _):
                    // Like the real server: a.com disappears once its DELETE has gone through.
                    let aDeleted = MockURLProtocol.requests.contains {
                        $0.method == "DELETE" && $0.path == "/profiles/abc123/denylist/a.com"
                    }
                    return (200, Self.listJSON(aDeleted ? [("b.com", true)] : [("a.com", true), ("b.com", true)]))
                case ("DELETE", "/profiles/abc123/denylist/a.com"): return (204, "")
                default: return (500, "")
                }
            }
            await fixture.vm.refresh()

            await fixture.vm.deleteDomains(["a.com", "b.com"])

            #expect(fixture.trash.items.map(\.id) == ["a.com"])
            #expect(fixture.vm.errorMessage != nil)
            // The list is resynced, so the domain that failed to delete is still shown.
            #expect(fixture.vm.entries.map(\.id).contains("b.com"))
        }

        @Test func restoreReAddsWithSavedStateAndRegroups() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([("a.com", false)])) : (204, "")
            }
            fixture.trash.add([DeletedDomain(id: "a.com", active: false, deletedAt: .now, groupName: "Work")])

            await fixture.vm.restore(["a.com"])

            let post = try #require(MockURLProtocol.requests.first { $0.method == "POST" })
            let body = try JSONDecoder().decode(DenylistEntry.self, from: try #require(post.body))
            #expect(body.id == "a.com")
            #expect(body.active == false)
            #expect(fixture.trash.items.isEmpty)
            #expect(fixture.groups.groups.map(\.name) == ["Work"])
            #expect(fixture.groups.groups.first?.domains == ["a.com"])
        }

        @Test func restoreFailureLeavesItemInTrash() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON([])) : (500, "")
            }
            fixture.trash.add([DeletedDomain(id: "a.com", active: true, deletedAt: .now, groupName: nil)])

            await fixture.vm.restore(["a.com"])

            #expect(fixture.trash.items.map(\.id) == ["a.com"])
            #expect(fixture.vm.errorMessage != nil)
        }

        @Test func restoreTreatsDuplicateAsAlreadyRestored() async throws {
            let fixture = try makeFixture()
            MockURLProtocol.install { request in
                switch request.method {
                case "GET": (200, Self.listJSON([("a.com", true)]))
                default: (200, "{\"errors\":[{\"code\":\"duplicate\"}]}")
                }
            }
            fixture.trash.add([DeletedDomain(id: "a.com", active: true, deletedAt: .now, groupName: nil)])

            await fixture.vm.restore(["a.com"])

            #expect(fixture.trash.items.isEmpty)
        }
    }
}
