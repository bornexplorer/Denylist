import Foundation
import Testing
@testable import Denylist

extension MockNetwork {
    @Suite
    struct ParentalTests {
        private let profile = "abc123"
        private let key = "secret-api-key"

        private static let sampleResponse = """
            {"data":{
              "safeSearch":true,"youtubeRestrictedMode":false,"blockBypass":true,
              "services":[{"id":"tiktok","active":true,"recreation":true},{"id":"custom-app","active":true}],
              "categories":[{"id":"porn","active":true,"recreation":false}],
              "recreation":{"timezone":"Europe/Paris","times":{"saturday":{"start":"09:00:00","end":"12:00:00"},
                                                                "sunday":{"start":"15:30:00","end":"00:00:00"}}}
            }}
            """

        private func makeClient() -> NextDNSClient {
            NextDNSClient(profileID: profile, apiKey: key, session: MockURLProtocol.makeSession())
        }

        @MainActor
        private func makeViewModel(
            directory: URL = temporaryFileURL("Pins").deletingLastPathComponent()
        ) throws -> ParentalViewModel {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: profile, apiKey: key)
            // A temporary folder for the "added services" file, so tests never touch real app data.
            return ParentalViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession(),
                                     directory: directory)
        }

        private func json(_ data: String?) throws -> [String: Any] {
            let text = try #require(data)
            return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        // MARK: Client

        @Test func fetchDecodesFlagsEntriesAndSchedule() async throws {
            MockURLProtocol.install { _ in (200, Self.sampleResponse) }

            let result = try await makeClient().fetchParental()

            #expect(result.flags["safeSearch"] == true)
            #expect(result.flags["youtubeRestrictedMode"] == false)
            #expect(result.services.map(\.id) == ["tiktok", "custom-app"])
            #expect(result.services[0].recreation)
            // Missing fields use the API defaults: active true, recreation false.
            #expect(result.services[1] == ParentalEntry(id: "custom-app", active: true, recreation: false))
            #expect(result.categories.map(\.id) == ["porn"])
            #expect(result.timezone == "Europe/Paris")
            #expect(result.times["saturday"] == RecreationWindow(start: 540, end: 720))
            // "00:00:00" as an end means midnight at the end of the day.
            #expect(result.times["sunday"] == RecreationWindow(start: 930, end: 1440))
            let request = try #require(MockURLProtocol.requests.first)
            #expect(request.method == "GET")
            #expect(request.path == "/profiles/abc123/parentalControl")
        }

        @Test func collectionRequestsUseDocumentedPathsAndBodies() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let client = makeClient()

            try await client.addParental(.services, id: "TikTok")
            try await client.updateParental(.categories, id: "porn", active: true, recreation: true)
            try await client.removeParental(.services, id: "tiktok")
            try await client.setParental("safeSearch", enabled: true)

            let requests = MockURLProtocol.requests
            #expect(requests.map(\.method) == ["POST", "PATCH", "DELETE", "PATCH"])
            #expect(requests.map(\.path) == [
                "/profiles/abc123/parentalControl/services",
                "/profiles/abc123/parentalControl/categories/porn",
                "/profiles/abc123/parentalControl/services/tiktok",
                "/profiles/abc123/parentalControl",
            ])
            let add = try json(requests[0].bodyString)
            #expect(add["id"] as? String == "tiktok")
            #expect(add["active"] as? Bool == true)
            #expect(add["recreation"] as? Bool == false)
            // Both booleans are always sent on an update.
            let update = try json(requests[1].bodyString)
            #expect(update["active"] as? Bool == true)
            #expect(update["recreation"] as? Bool == true)
            #expect(try json(requests[3].bodyString)["safeSearch"] as? Bool == true)
        }

        @Test func recreationScheduleBody() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().setRecreation(timezone: "Europe/Paris",
                                                 times: ["saturday": RecreationWindow(start: 540, end: 720),
                                                         "sunday": RecreationWindow(start: 930, end: 1440)])

            let recreation = try #require(try json(MockURLProtocol.requests.first?.bodyString)["recreation"] as? [String: Any])
            #expect(recreation["timezone"] as? String == "Europe/Paris")
            let times = try #require(recreation["times"] as? [String: [String: String]])
            #expect(times["saturday"] == ["start": "09:00:00", "end": "12:00:00"])
            #expect(times["sunday"] == ["start": "15:30:00", "end": "00:00:00"])
        }

        @Test func clearingScheduleSendsEmptyTimes() async throws {
            MockURLProtocol.install { _ in (204, "") }

            try await makeClient().setRecreation(timezone: "Europe/Paris", times: [:])

            let recreation = try #require(try json(MockURLProtocol.requests.first?.bodyString)["recreation"] as? [String: Any])
            #expect((recreation["times"] as? [String: Any])?.isEmpty == true)
        }

        @Test func invalidIDIsRejectedWithoutARequest() async {
            MockURLProtocol.install { _ in (204, "") }

            await #expect(throws: NextDNSError.self) {
                try await makeClient().removeParental(.services, id: "../denylist")
            }
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @Test func timeConversions() {
            #expect(RecreationWindow.apiString(minutes: 570) == "09:30:00")
            #expect(RecreationWindow.apiString(minutes: 1440) == "00:00:00")
            #expect(RecreationWindow.minutes(fromAPI: "00:00:00", isEnd: true) == 1440)
            #expect(RecreationWindow.minutes(fromAPI: "00:00:00", isEnd: false) == 0)
            #expect(RecreationWindow.minutes(fromAPI: "bogus", isEnd: false) == nil)
        }

        // MARK: View model

        @MainActor
        @Test func refreshLoadsEverything() async throws {
            MockURLProtocol.install { _ in (200, Self.sampleResponse) }
            let vm = try makeViewModel()

            await vm.refresh()

            #expect(vm.isEnabled(.safeSearch) && vm.isEnabled(.blockBypass) && !vm.isEnabled(.youtubeRestrictedMode))
            #expect(vm.isBlocked(.services, id: "tiktok"))
            #expect(vm.timezone == "Europe/Paris")
            #expect(vm.window(for: .saturday) == RecreationWindow(start: 540, end: 720))
            // Services the app doesn't know by name still get a row, after the bundled ones.
            #expect(vm.rows(.services).last?.id == "custom-app")
        }

        @MainActor
        @Test func resetUnblocksOnlyThatKind() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            #expect(!vm.hasBlocked(.services))

            await vm.setBlocked(true, kind: .services, id: "instagram")
            await vm.setBlocked(true, kind: .services, id: "reddit")
            await vm.setBlocked(true, kind: .categories, id: "gambling")
            #expect(vm.hasBlocked(.services) && vm.hasBlocked(.categories))

            await vm.resetBlocked(.services)
            #expect(!vm.hasBlocked(.services))
            #expect(vm.hasBlocked(.categories)) // the other section is untouched

            await vm.resetBlocked(.categories)
            #expect(!vm.hasBlocked(.categories))
        }

        @MainActor
        @Test func resettingServicesKeepsTheirTilesOnTheGrid() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            await vm.addToGrid("tumblr")
            await vm.setBlocked(true, kind: .services, id: "reddit")
            let defaultCount = ParentalCatalog.defaultServices.count
            #expect(vm.gridServices().count == defaultCount + 1)

            await vm.resetBlocked(.services)
            #expect(!vm.hasBlocked(.services))
            #expect(vm.gridServices().count == defaultCount + 1) // unblocked, but still there
            #expect(vm.pinnedServices.contains("tumblr"))
        }

        @MainActor
        @Test func resetAllUnblocksEverythingAndEmptiesTheGrid() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            #expect(!vm.hasAnythingToReset)
            await vm.addToGrid("tumblr")
            await vm.setBlocked(true, kind: .categories, id: "gambling")
            #expect(vm.hasAnythingToReset)

            await vm.resetAll()
            #expect(!vm.hasBlocked(.services) && !vm.hasBlocked(.categories))
            #expect(vm.pinnedServices.isEmpty)
            #expect(vm.gridServices().map(\.id) == ParentalCatalog.defaultServices.map(\.id)) // back to the start
            #expect(vm.addableServices().map(\.id).contains("tumblr"))
            #expect(!vm.hasAnythingToReset)
        }

        @MainActor
        @Test func recreationIsOnlyUsefulOnceAClockIsOn() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            #expect(!vm.hasRecreationAllowed)
            await vm.setBlocked(true, kind: .categories, id: "gambling")
            #expect(!vm.hasRecreationAllowed) // blocked, but the clock is off
            await vm.setRecreation(true, kind: .categories, id: "gambling")
            #expect(vm.hasRecreationAllowed)
            await vm.setBlocked(false, kind: .categories, id: "gambling")
            #expect(!vm.hasRecreationAllowed)
        }

        @MainActor
        @Test func resetStopsAtTheFirstFailure() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            await vm.setBlocked(true, kind: .services, id: "instagram")
            await vm.setBlocked(true, kind: .services, id: "reddit")

            MockURLProtocol.install { _ in (500, "") }
            await vm.resetBlocked(.services)
            #expect(vm.hasBlocked(.services)) // rolled back, still blocked
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func blockAndUnblockUpdateAndRollBack() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()

            await vm.setBlocked(true, kind: .categories, id: "gambling")
            #expect(vm.isBlocked(.categories, id: "gambling"))
            await vm.setBlocked(false, kind: .categories, id: "gambling")
            #expect(!vm.isBlocked(.categories, id: "gambling"))

            MockURLProtocol.install { _ in (500, "") }
            await vm.setBlocked(true, kind: .categories, id: "dating")
            #expect(!vm.isBlocked(.categories, id: "dating"))
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func theGridStartsWithThe24MostPopularAndTilesKeepTheirPlaces() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            let defaults = ParentalCatalog.defaultServices.map(\.id)
            #expect(defaults.count == 24) // with the Add tile, five rows of five
            #expect(vm.gridServices().map(\.id) == defaults)

            // Blocking or unblocking a tile never moves it.
            await vm.setBlocked(true, kind: .services, id: defaults[3])
            await vm.setBlocked(false, kind: .services, id: defaults[3])
            #expect(vm.gridServices().map(\.id) == defaults)

            // The Add list holds the rest, most popular first.
            let rest = vm.addableServices().map(\.id)
            #expect(rest == ParentalCatalog.services.map(\.id).filter { !defaults.contains($0) })
        }

        @MainActor
        @Test func servicesSwitchedOffOnTheProfileAreNotOnTheGrid() async throws {
            MockURLProtocol.install { _ in
                (200, "{\"data\":{\"services\":[{\"id\":\"fortnite\",\"active\":false},{\"id\":\"twitch\",\"active\":true}]}}")
            }
            let vm = try makeViewModel()
            await vm.refresh()
            #expect(vm.gridServices().map(\.id) == ParentalCatalog.defaultServices.map(\.id)) // twitch is a default
            #expect(vm.pinnedServices.isEmpty)
        }

        @MainActor
        @Test func servicesAlreadyBlockedOnTheProfileAreOnTheGrid() async throws {
            MockURLProtocol.install { _ in (200, Self.sampleResponse) }
            let vm = try makeViewModel()
            await vm.refresh()
            #expect(vm.gridServices().map(\.id) == ParentalCatalog.defaultServices.map(\.id) + ["custom-app"])
        }

        @MainActor
        @Test func addingAServiceBlocksItAndKeepsItsTile() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let directory = temporaryFileURL("Pins").deletingLastPathComponent()
            let vm = try makeViewModel(directory: directory)
            #expect(vm.addableServices().map(\.id).contains("tumblr"))

            await vm.addToGrid("tumblr")
            #expect(vm.isBlocked(.services, id: "tumblr"))
            #expect(vm.gridServices().map(\.id) == ParentalCatalog.defaultServices.map(\.id) + ["tumblr"])
            #expect(!vm.addableServices().map(\.id).contains("tumblr")) // it left the Add list

            // Unblocking does not take the tile off the grid again.
            await vm.setBlocked(false, kind: .services, id: "tumblr")
            #expect(vm.gridServices().map(\.id).contains("tumblr"))
            #expect(vm.gridServices().last?.id == "tumblr")

            // It is remembered for the profile.
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            let again = try makeViewModel(directory: directory)
            await again.refresh()
            #expect(again.pinnedServices == ["tumblr"])
        }

        @MainActor
        @Test func typedServiceIsNormalizedAndAddedWhenNextDNSKnowsIt() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()

            let outcome = await vm.addToGrid("  Pin Terest ")

            #expect(outcome == .added)
            #expect(vm.isBlocked(.services, id: "pinterest"))
            #expect(MockURLProtocol.requests.first?.path.hasSuffix("/parentalControl/services") == true)
            #expect(vm.errorMessage == nil)
        }

        @MainActor
        @Test func aServiceNextDNSDoesNotKnowIsReportedNotAvailable() async throws {
            // NextDNS answers an unknown id with a validation error.
            MockURLProtocol.install { _ in (400, "{\"errors\":[{\"code\":\"invalid\",\"detail\":\"unknown service\"}]}") }
            let vm = try makeViewModel()

            let outcome = await vm.addToGrid("notarealservice")

            #expect(outcome == .notAvailable)
            #expect(!vm.gridServices().map(\.id).contains("notarealservice"))
            #expect(vm.pinnedServices.isEmpty)
            #expect(vm.errorMessage == nil) // reported in the pop-up, not the banner
        }

        @MainActor
        @Test func textThatCouldNeverBeAnIDSendsNothing() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()

            #expect(await vm.addToGrid("../denylist") == .notAvailable)
            #expect(await vm.addToGrid("   ") == .notAvailable)
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @MainActor
        @Test func otherFailuresAreNotReportedAsNotAvailable() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            guard case .failed = await vm.addToGrid("pinterest") else {
                Issue.record("A server error must not be reported as 'not available'")
                return
            }
            #expect(vm.pinnedServices.isEmpty)
        }

        @MainActor
        @Test func aRefusedAddTakesTheTileBackOff() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel(directory: temporaryFileURL("Pins").deletingLastPathComponent())

            let outcome = await vm.addToGrid("tumblr")
            #expect(outcome != .added)
            #expect(!vm.gridServices().map(\.id).contains("tumblr"))
            #expect(vm.pinnedServices.isEmpty)
            #expect(vm.errorMessage == nil) // the pop-up reports it, not the banner
        }

        @MainActor
        @Test func categoriesKeepTheirPlacesWhenBlocked() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()
            let before = vm.rows(.categories).map(\.id)

            await vm.setBlocked(true, kind: .categories, id: "dating")
            #expect(vm.rows(.categories).map(\.id) == before)
        }

        @MainActor
        @Test func failedRecreationToggleRollsBack() async throws {
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.sampleResponse) : (500, "")
            }
            let vm = try makeViewModel()
            await vm.refresh()

            await vm.setRecreation(false, kind: .services, id: "tiktok")

            #expect(vm.entry(.services, id: "tiktok")?.recreation == true)
            #expect(vm.errorMessage != nil)
        }

        @MainActor
        @Test func scheduleChangesRollBackOnFailureAndRejectBackwardsWindows() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let vm = try makeViewModel()

            await vm.setDay(.monday, enabled: true)
            #expect(vm.window(for: .monday) == nil)
            #expect(vm.errorMessage != nil)

            MockURLProtocol.install { _ in (204, "") }
            await vm.setWindow(RecreationWindow(start: 600, end: 540), for: .monday)
            #expect(vm.window(for: .monday) == nil)
            #expect(MockURLProtocol.requests.isEmpty)
        }

        @MainActor
        @Test func settingADayUsesTheDefaultWindow() async throws {
            MockURLProtocol.install { _ in (204, "") }
            let vm = try makeViewModel()

            await vm.setDay(.friday, enabled: true)

            #expect(vm.window(for: .friday) == .default)
        }

        // MARK: Security fields

        @Test func securityTogglesOmitLegacyFields() {
            let keys = Set(SecurityToggle.allCases.map(\.rawValue))
            for legacy in ["googleSafeBrowsing", "idnHomographs", "typosquatting", "dga", "csam"] {
                #expect(!keys.contains(legacy))
            }
            #expect(keys.contains("highRiskTlds"))
            #expect(keys.contains("algorithmicallyGeneratedDomains"))
        }
    }
}
