import Foundation
import Testing
@testable import Denylist

extension MockNetwork {
    @Suite("Update checker")
    struct UpdateCheckerTests {
        private func release(_ tag: String) -> String {
            #"{"tag_name":"\#(tag)","html_url":"https://github.com/example/Denylist/releases/tag/\#(tag)"}"#
        }

        @Test("Versions compare number by number")
        func comparesVersions() {
            #expect(UpdateChecker.isNewer("1.10", than: "1.9"))
            #expect(UpdateChecker.isNewer("2.0", than: "1.9.9"))
            #expect(UpdateChecker.isNewer("1.0.1", than: "1.0"))
            #expect(!UpdateChecker.isNewer("1.0", than: "1.0.0"))
            #expect(!UpdateChecker.isNewer("1.0", than: "1.1"))
            #expect(UpdateChecker.normalized("v1.2.0") == "1.2.0")
        }

        @Test("A newer release is reported with its page")
        @MainActor
        func newerRelease() async {
            MockURLProtocol.install { _ in (200, release("v1.5")) }
            let checker = UpdateChecker(session: MockURLProtocol.makeSession(), currentVersion: "1.0")
            await checker.check()
            #expect(checker.availableUpdate?.version == "1.5")
        }

        @Test("The same version is up to date, and no release yet is not an error")
        @MainActor
        func upToDate() async {
            MockURLProtocol.install { _ in (200, release("v1.0")) }
            let checker = UpdateChecker(session: MockURLProtocol.makeSession(), currentVersion: "1.0")
            await checker.check()
            #expect(checker.state == .upToDate)

            MockURLProtocol.install { _ in (404, "{}") }
            await checker.check()
            #expect(checker.state == .upToDate)
        }

        @Test("Failures are reported, and a background check stays quiet")
        @MainActor
        func failures() async {
            MockURLProtocol.install { _ in (-1, "") }
            let checker = UpdateChecker(session: MockURLProtocol.makeSession(), currentVersion: "1.0")
            await checker.check()
            #expect(checker.state == .failed)

            let stamp = await checker.checkIfDue(lastCheck: nil)
            #expect(stamp != nil)
            #expect(checker.state == .idle)
        }

        @Test("The automatic check waits a day between runs")
        @MainActor
        func throttled() async {
            MockURLProtocol.install { _ in (200, release("v1.0")) }
            let checker = UpdateChecker(session: MockURLProtocol.makeSession(), currentVersion: "1.0")
            let now = Date()
            let recent = await checker.checkIfDue(lastCheck: now.addingTimeInterval(-3600), now: now)
            #expect(recent == nil)
            #expect(MockURLProtocol.requests.isEmpty)
            let due = await checker.checkIfDue(lastCheck: now.addingTimeInterval(-2 * 86_400), now: now)
            #expect(due == now)
            #expect(MockURLProtocol.requests.count == 1)
        }
    }
}
