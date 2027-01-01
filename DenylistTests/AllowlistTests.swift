import Foundation
import Testing
@testable import Denylist

extension MockNetwork {
    @Suite
    struct AllowlistTests {
        private let profile = "abc123"
        private let key = "secret-api-key"

        private func makeClient() -> NextDNSClient {
            NextDNSClient(profileID: profile, apiKey: key, session: MockURLProtocol.makeSession())
        }

        @MainActor
        private func makeViewModel() throws -> AllowlistViewModel {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: profile, apiKey: key)
            return AllowlistViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession())
        }

        @Test func clientUsesAllowlistPaths() async throws {
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, "{\"data\":[{\"id\":\"a.com\",\"active\":true}]}") : (204, "")
            }
            let client = makeClient()

            let entries = try await client.fetchAllowlist()
            try await client.add(domain: "HTTPS://B.com/x", to: .allowlist)
            try await client.setActive(false, for: "a.com", in: .allowlist)
            try await client.delete(domain: "a.com", from: .allowlist)

            #expect(entries.map(\.id) == ["a.com"])
            let requests = MockURLProtocol.requests
            #expect(requests.map(\.method) == ["GET", "POST", "PATCH", "DELETE"])
            #expect(requests.map(\.path) == [
                "/profiles/abc123/allowlist", "/profiles/abc123/allowlist",
                "/profiles/abc123/allowlist/a.com", "/profiles/abc123/allowlist/a.com",
            ])
            #expect(requests[1].bodyString?.contains("\"b.com\"") == true)
        }

        @Test func denylistCallsStillUseDenylistPaths() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().add(domain: "a.com")

            #expect(MockURLProtocol.requests.first?.path == "/profiles/abc123/denylist")
        }

        @MainActor
        @Test func addManySkipsExistingAndClearsOnSuccess() async throws {
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, "{\"data\":[{\"id\":\"a.com\",\"active\":true}]}") : (204, "")
            }
            let vm = try makeViewModel()
            await vm.refresh()

            let ok = await vm.addDomains("a.com, b.com\nc.com")

            #expect(ok)
            #expect(vm.entries.map(\.id) == ["a.com", "b.com", "c.com"])
            #expect(MockURLProtocol.requests.filter { $0.method == "POST" }.count == 2)
        }

        @MainActor
        @Test func addInvalidDomainSendsNothing() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()

            let ok = await vm.addDomains("good.com, exa_mple.com")

            #expect(!ok)
            #expect(vm.errorMessage != nil)
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @MainActor
        @Test func failedToggleAndDeleteRollBack() async throws {
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, "{\"data\":[{\"id\":\"a.com\",\"active\":true}]}") : (500, "")
            }
            let vm = try makeViewModel()
            await vm.refresh()
            let entry = try #require(vm.entries.first)

            await vm.setActive(false, for: entry)
            #expect(vm.entries.first?.active == true)

            await vm.delete(entry)
            #expect(vm.entries.map(\.id) == ["a.com"])
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func deleteRemovesEntry() async throws {
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, "{\"data\":[{\"id\":\"a.com\",\"active\":true}]}") : (204, "")
            }
            let vm = try makeViewModel()
            await vm.refresh()
            let entry = try #require(vm.entries.first)

            await vm.delete(entry)

            #expect(vm.entries.isEmpty)
        }
    }
}
