import Foundation
import Testing
@testable import Denylist

@Suite("Control sections")
struct ControlSectionTests {
    @Test func everySectionBelongsToExactlyOneGroup() {
        let grouped = ControlSection.parentalSections + ControlSection.securitySections
        #expect(Set(grouped) == Set(ControlSection.allCases))
        #expect(grouped.count == ControlSection.allCases.count)
    }

    @Test func sectionsMapToTheirEndpoints() {
        #expect(ControlSection.filtering.source == .parental)
        #expect(ControlSection.security.source == .security)
        #expect(ControlSection.tlds.source == .security)
        #expect(ControlSection.privacy.source == .privacy)
        #expect(ControlSection.natives.source == .privacy)
    }
}

extension MockNetwork {
    @Suite("Lazy Control & Security loading")
    @MainActor
    struct ControlLoadingTests {
        private func makeModel() throws -> ControlViewModel {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            let session = MockURLProtocol.makeSession()
            return ControlViewModel(parental: ParentalViewModel(settings: settings, logs: LogStore(), session: session),
                                    security: SecurityViewModel(settings: settings, logs: LogStore(), session: session))
        }

        private var paths: [String] { MockURLProtocol.requests.map(\.path) }

        @Test func nothingIsFetchedUntilACategoryIsOpened() throws {
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let model = try makeModel()
            #expect(paths.isEmpty)
            #expect(model.state(of: .parental) == .idle)
        }

        @Test func eachSourceFetchesOnlyItsOwnEndpoint() async throws {
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let model = try makeModel()

            await model.load(ControlSource.security)
            #expect(paths == ["/profiles/abc123/security"])
            #expect(model.state(of: ControlSource.security) == .loaded)
            #expect(model.state(of: ControlSource.privacy) == .idle)
            #expect(model.state(of: .parental) == .idle)

            await model.load(ControlSource.privacy)
            #expect(paths.last == "/profiles/abc123/privacy")

            await model.load(.parental)
            #expect(paths.last == "/profiles/abc123/parentalControl")
            #expect(paths.count == 3)
        }

        @Test func aLoadedSourceIsNotFetchedAgain() async throws {
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let model = try makeModel()
            await model.load(.parental)
            await model.load(.parental)
            #expect(paths.count == 1)
            // The Control tab's Filtering and the Block tab share the one request.
            #expect(model.state(of: .filtering) == .loaded)
        }

        /// SwiftUI cancels the view's `.task` as soon as the state becomes `.loading`. That used to cancel the
        /// request too, so every first open ended in "cancelled".
        @Test func cancellingTheCallerDoesNotCancelTheRequest() async throws {
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let model = try makeModel()

            let caller = Task { await model.load(ControlSource.security) }
            caller.cancel()
            await caller.value

            #expect(model.state(of: ControlSource.security) == .loaded)
            #expect(model.failures[.security] == nil)
            #expect(model.errorMessage == nil)
        }

        @Test func aFailedLoadIsReportedInsideTheCategoryNotTheBanner() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let model = try makeModel()
            await model.load(ControlSource.privacy)

            #expect(model.state(of: ControlSource.privacy) == .failed)
            #expect(model.failures[.privacy] != nil)
            #expect(model.errorMessage == nil) // the banner is for failed changes only
        }

        @Test func failureCanBeRetried() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let model = try makeModel()
            await model.load(ControlSource.security)
            #expect(model.state(of: ControlSource.security) == .failed)

            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            await model.load(ControlSource.security)
            #expect(model.state(of: ControlSource.security) == .loaded)
            #expect(paths.count == 1)
        }

        @Test func resetForgetsEverythingSoOpenCategoriesReload() async throws {
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let model = try makeModel()
            await model.load(ControlSource.security)
            model.reset()
            #expect(model.state(of: ControlSource.security) == .idle)
            await model.load(ControlSource.security)
            #expect(paths.count == 2)
        }
    }
}
