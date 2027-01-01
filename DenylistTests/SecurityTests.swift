import Foundation
import Testing
@testable import Denylist

/// Shares MockURLProtocol's global state, so it runs one test at a time.
extension MockNetwork {
    @Suite
    struct SecurityTests {
        private let profile = "abc123"
        private let key = "secret-api-key"

        private func makeClient() -> NextDNSClient {
            NextDNSClient(profileID: profile, apiKey: key, session: MockURLProtocol.makeSession())
        }

        @MainActor
        private func makeViewModel() throws -> SecurityViewModel {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: profile, apiKey: key)
            return SecurityViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession())
        }

        @Test func fetchDecodesFlagsAndTLDs() async throws {
            MockURLProtocol.install { _ in
                (200, "{\"data\":{\"cryptojacking\":true,\"nrd\":false,\"tlds\":[{\"id\":\"zip\"},{\"id\":\"xyz\"}]}}")
            }

            let result = try await makeClient().fetchSecurity()

            #expect(result.flags["cryptojacking"] == true)
            #expect(result.flags["nrd"] == false)
            #expect(result.tlds == ["zip", "xyz"])
            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "GET")
            #expect(request.path == "/profiles/abc123/security")
        }

        @Test func setSecurityPatchesOneField() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().setSecurity("cryptojacking", enabled: true)

            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "PATCH")
            #expect(request.path == "/profiles/abc123/security")
            #expect(request.bodyString == "{\"cryptojacking\":true}")
        }

        @Test func tldAddAndRemoveNormalize() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let client = makeClient()

            try await client.addTLD(" .ZIP ")
            try await client.removeTLD("zip")

            let requests = MockURLProtocol.requests
            #expect(requests[0].method == "POST")
            #expect(requests[0].path == "/profiles/abc123/security/tlds")
            #expect(requests[0].bodyString == "{\"id\":\"zip\"}")
            #expect(requests[1].method == "DELETE")
            #expect(requests[1].path == "/profiles/abc123/security/tlds/zip")
        }

        @Test func invalidTLDIsRejectedWithoutARequest() async {
            MockURLProtocol.install { _ in (204, "") }

            await #expect(throws: NextDNSError.self) {
                try await makeClient().removeTLD("../x")
            }
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @MainActor
        @Test func failedToggleRollsBack() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            await vm.setEnabled(true, for: .nrd)

            #expect(!vm.isEnabled(.nrd))
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func failedTLDAddRollsBack() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            await vm.addTLD("zip")

            #expect(vm.tlds.isEmpty)
            #expect(vm.errorMessage != nil)
        }

        // MARK: Privacy

        @Test func fetchPrivacyDecodesFlagsAndNatives() async throws {
            MockURLProtocol.install { _ in
                (200, "{\"data\":{\"blocklists\":[{\"id\":\"oisd\"}],\"natives\":[{\"id\":\"apple\"},{\"id\":\"roku\"}],\"disguisedTrackers\":true,\"allowAffiliate\":false}}")
            }

            let result = try await makeClient().fetchPrivacy()

            #expect(result.natives == ["apple", "roku"])
            #expect(result.flags["disguisedTrackers"] == true)
            #expect(result.flags["allowAffiliate"] == false)
            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "GET")
            #expect(request.path == "/profiles/abc123/privacy")
        }

        @Test func privacyPatchAndNativeRequests() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let client = makeClient()

            try await client.setPrivacy("disguisedTrackers", enabled: true)
            try await client.addNative("Apple")
            try await client.removeNative("apple")

            let requests = MockURLProtocol.requests
            #expect(requests[0].method == "PATCH")
            #expect(requests[0].path == "/profiles/abc123/privacy")
            #expect(requests[0].bodyString == "{\"disguisedTrackers\":true}")
            #expect(requests[1].method == "POST")
            #expect(requests[1].path == "/profiles/abc123/privacy/natives")
            #expect(requests[1].bodyString == "{\"id\":\"apple\"}")
            #expect(requests[2].method == "DELETE")
            #expect(requests[2].path == "/profiles/abc123/privacy/natives/apple")
        }

        @Test func invalidNativeIDIsRejectedWithoutARequest() async {
            MockURLProtocol.install { _ in (204, "") }

            await #expect(throws: NextDNSError.self) {
                try await makeClient().removeNative("../x")
            }
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @MainActor
        @Test func failedNativeToggleRollsBack() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            await vm.setEnabled(true, for: NativeTracker.apple)

            #expect(!vm.isEnabled(NativeTracker.apple))
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func failedPrivacyToggleRollsBack() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            await vm.setEnabled(true, for: PrivacyToggle.disguisedTrackers)

            #expect(!vm.isEnabled(PrivacyToggle.disguisedTrackers))
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func refreshLoadsBothSecurityAndPrivacy() async throws {
            MockURLProtocol.install { request in
                request.path.hasSuffix("/privacy")
                    ? (200, "{\"data\":{\"natives\":[{\"id\":\"sonos\"}],\"allowAffiliate\":true}}")
                    : (200, "{\"data\":{\"cryptojacking\":true,\"tlds\":[{\"id\":\"zip\"}]}}")
            }
            let vm = try makeViewModel()

            await vm.refresh()

            #expect(vm.isEnabled(SecurityToggle.cryptojacking))
            #expect(vm.tlds == ["zip"])
            #expect(vm.isEnabled(NativeTracker.sonos))
            #expect(vm.isEnabled(PrivacyToggle.allowAffiliate))
            #expect(vm.errorMessage == nil)
        }
    }
}
