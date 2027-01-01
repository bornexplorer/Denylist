import Foundation
import Testing
@testable import Denylist

extension MockNetwork {
    @Suite("Credentials flow")
    @MainActor
    struct CredentialsTests {
        private static let listJSON = """
        {"data":[{"id":"abc123","fingerprint":"fp1","name":"Home","role":"owner"}]}
        """

        private func makeFlow() -> (CredentialsFlow, SettingsStore) {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            let dir = temporaryFileURL("x").deletingLastPathComponent()
            let profiles = ProfilesViewModel(settings: settings,
                                             groups: GroupStore(fileURL: dir.appending(path: "g.plist")),
                                             recentlyDeleted: RecentlyDeletedStore(fileURL: dir.appending(path: "r.plist")),
                                             logs: LogStore(),
                                             session: MockURLProtocol.makeSession(),
                                             directory: dir) {}
            return (CredentialsFlow(settings: settings, profiles: profiles, session: MockURLProtocol.makeSession()),
                    settings)
        }

        @Test func aGoodKeyIsSavedAndPicksAProfile() async {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let (flow, settings) = makeFlow()
            flow.apiKey = "secret"

            let ready = await flow.save()
            #expect(ready)
            #expect(settings.apiKey == "secret")
            #expect(settings.profileID == "abc123")
            #expect(flow.statusMessage == nil)
            #expect(!flow.isBusy)
        }

        @Test func aBadKeyReportsAnErrorAndIsNotReady() async {
            MockURLProtocol.install { _ in (401, "") }
            let (flow, settings) = makeFlow()
            flow.apiKey = "bad"

            let ready = await flow.save()
            #expect(!ready)
            #expect(!settings.hasCredentials)
            #expect(flow.isError)
            #expect(flow.statusMessage != nil)
        }

        @Test func testingDoesNotSaveAnything() async {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let (flow, settings) = makeFlow()
            flow.apiKey = "  secret  "

            await flow.test()
            // The result shows on the Test button, not as a separate message.
            #expect(flow.testOutcome == .connected(profiles: 1))
            #expect(flow.statusMessage == nil)
            #expect(!flow.isError)

            // Editing the key invalidates the result.
            flow.apiKey = "other"
            #expect(flow.testOutcome == nil)
            #expect(settings.apiKey.isEmpty)
            #expect(MockURLProtocol.requests.first?.apiKey == "secret") // whitespace trimmed
        }

        @Test func aFailedTestShowsFailedOnTheButtonAndTheReasonBelow() async {
            MockURLProtocol.install { _ in (401, "") }
            let (flow, _) = makeFlow()
            flow.apiKey = "bad"

            await flow.test()
            #expect(flow.testOutcome == .failed)
            #expect(flow.isError)
            #expect(flow.statusMessage != nil)
            #expect(!flow.isTesting)
        }

        @Test func removingForgetsTheKey() async {
            MockURLProtocol.install { _ in (200, Self.listJSON) }
            let (flow, settings) = makeFlow()
            flow.apiKey = "secret"
            _ = await flow.save()

            #expect(flow.remove())
            #expect(flow.apiKey.isEmpty)
            #expect(!settings.hasCredentials)
        }
    }
}
