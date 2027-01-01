import Foundation
import Testing
@testable import Denylist

@Suite("Refresh wording")
struct FreshnessTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func updatedTextGrowsFromJustNowToMinutesAndHours() {
        #expect(Freshness.updatedText(nil, now: now) == "Not updated yet")
        #expect(Freshness.updatedText(now, now: now) == "Updated just now")
        #expect(Freshness.updatedText(now.addingTimeInterval(-59), now: now) == "Updated just now")
        #expect(Freshness.updatedText(now.addingTimeInterval(-60), now: now) == "Updated 1 min ago")
        #expect(Freshness.updatedText(now.addingTimeInterval(-5 * 60 - 30), now: now) == "Updated 5 min ago")
        #expect(Freshness.updatedText(now.addingTimeInterval(-3 * 3600), now: now) == "Updated 3 hr ago")
        // A date in the future (clock change) never shows a negative time.
        #expect(Freshness.updatedText(now.addingTimeInterval(30), now: now) == "Updated just now")
    }
}

@Suite("Offline detection")
struct OfflineDetectionTests {
    @Test func onlyConnectionProblemsCountAsOffline() {
        #expect(NextDNSError.isOffline(NextDNSError.network(URLError(.notConnectedToInternet))))
        #expect(NextDNSError.isOffline(NextDNSError.network(URLError(.timedOut))))
        #expect(NextDNSError.isOffline(NextDNSError.network(URLError(.cannotFindHost))))
        #expect(!NextDNSError.isOffline(NextDNSError.network(URLError(.badURL))))
        #expect(!NextDNSError.isOffline(NextDNSError.unauthorized))
        #expect(!NextDNSError.isOffline(NextDNSError.http(500)))
        #expect(!NextDNSError.isOffline(URLError(.notConnectedToInternet))) // only errors from the client count
    }
}

@Suite("Offline copy of the lists")
struct ListCacheTests {
    private func makeCache() -> ListCache {
        ListCache(directory: temporaryFileURL("x").deletingLastPathComponent())
    }

    @Test func aSavedListComesBackWithItsTime() throws {
        let cache = makeCache()
        let saved = Date(timeIntervalSince1970: 1_700_000_000)
        cache.save([DenylistEntry(id: "a.com", active: true), DenylistEntry(id: "b.com", active: false)],
                   as: ListCache.denylist, profileID: "abc123", at: saved)

        let snapshot = try #require(cache.load(ListCache.denylist, profileID: "abc123"))
        #expect(snapshot.entries.map(\.id) == ["a.com", "b.com"])
        #expect(snapshot.entries.map(\.active) == [true, false])
        #expect(snapshot.savedAt == saved)
    }

    @Test func listsAndProfilesAreKeptApart() {
        let cache = makeCache()
        cache.save([DenylistEntry(id: "deny.com", active: true)], as: ListCache.denylist, profileID: "one")
        cache.save([DenylistEntry(id: "allow.com", active: true)], as: ListCache.allowlist, profileID: "one")
        #expect(cache.load(ListCache.denylist, profileID: "one")?.entries.map(\.id) == ["deny.com"])
        #expect(cache.load(ListCache.allowlist, profileID: "one")?.entries.map(\.id) == ["allow.com"])
        #expect(cache.load(ListCache.denylist, profileID: "two") == nil)
    }

    @Test func removingForgetsOneProfileOrEverything() {
        let cache = makeCache()
        for id in ["one", "two"] {
            cache.save([DenylistEntry(id: "a.com", active: true)], as: ListCache.denylist, profileID: id)
            cache.save([DenylistEntry(id: "a.com", active: true)], as: ListCache.allowlist, profileID: id)
        }
        cache.remove(profileID: "one")
        #expect(cache.load(ListCache.denylist, profileID: "one") == nil)
        #expect(cache.load(ListCache.allowlist, profileID: "one") == nil)
        #expect(cache.load(ListCache.denylist, profileID: "two") != nil)

        cache.removeAll()
        #expect(cache.load(ListCache.denylist, profileID: "two") == nil)
        #expect(cache.load(ListCache.allowlist, profileID: "two") == nil)
    }

    @Test func removingNeverTouchesOtherFiles() throws {
        let cache = makeCache()
        let other = cache.directory.appending(path: "Groups-one.plist")
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: other)
        cache.save([], as: ListCache.denylist, profileID: "one")
        cache.removeAll()
        #expect(FileManager.default.fileExists(atPath: other.path))
    }
}

extension MockNetwork {
    @Suite("Working offline")
    @MainActor
    struct OfflineBehaviourTests {
        private nonisolated static func listJSON(_ ids: [String]) -> String {
            let items = ids.map { "{\"id\":\"\($0)\",\"active\":true}" }.joined(separator: ",")
            return "{\"data\":[\(items)]}"
        }

        private func makeSettings() throws -> SettingsStore {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            return settings
        }

        private func makeDeny(_ settings: SettingsStore, cache: ListCache?) -> DenylistViewModel {
            DenylistViewModel(settings: settings,
                              groups: GroupStore(fileURL: temporaryFileURL("Groups.plist")),
                              logs: LogStore(),
                              recentlyDeleted: RecentlyDeletedStore(fileURL: temporaryFileURL("RecentlyDeleted.plist")),
                              session: MockURLProtocol.makeSession(), cache: cache)
        }

        private func makeCache() -> ListCache {
            ListCache(directory: temporaryFileURL("x").deletingLastPathComponent())
        }

        @Test func denyListFallsBackToTheSavedCopyWhenOffline() async throws {
            let settings = try makeSettings()
            let cache = makeCache()

            // Online once: the list is loaded and a copy is saved.
            MockURLProtocol.install { _ in (200, Self.listJSON(["a.com", "b.com"])) }
            let first = makeDeny(settings, cache: cache)
            await first.refresh()
            #expect(first.entries.map(\.id) == ["a.com", "b.com"])
            #expect(!first.isOffline)

            // A fresh start with no connection: the saved list appears under an offline flag, with no error.
            MockURLProtocol.install { _ in (-1, "") }
            let second = makeDeny(settings, cache: cache)
            await second.refresh()
            #expect(second.entries.map(\.id) == ["a.com", "b.com"])
            #expect(second.isOffline)
            #expect(second.errorMessage == nil)
            #expect(second.hasLoaded)
            #expect(second.lastLoadedAt != nil)
        }

        @Test func denyListKeepsWhatItHasWhenARefreshGoesOffline() async throws {
            let settings = try makeSettings()
            MockURLProtocol.install { _ in (200, Self.listJSON(["a.com"])) }
            let model = makeDeny(settings, cache: nil)
            await model.refresh()
            let loadedAt = model.lastLoadedAt

            MockURLProtocol.install { _ in (-1, "") }
            await model.refresh()
            #expect(model.entries.map(\.id) == ["a.com"])
            #expect(model.isOffline)
            #expect(model.errorMessage == nil)
            #expect(model.lastLoadedAt == loadedAt) // still the time of the last real load

            // Back online: the banner goes away.
            MockURLProtocol.install { _ in (200, Self.listJSON(["a.com", "c.com"])) }
            await model.refresh()
            #expect(!model.isOffline)
            #expect(model.entries.count == 2)
        }

        @Test func denyListOfflineWithNothingSavedShowsNoErrorAndStillOpens() async throws {
            MockURLProtocol.install { _ in (-1, "") }
            let model = makeDeny(try makeSettings(), cache: makeCache())
            await model.refresh()
            #expect(model.entries.isEmpty)
            #expect(model.isOffline)
            #expect(model.errorMessage == nil)
            #expect(model.hasLoaded) // the loading screen must not stay up
        }

        @Test func otherFailuresStillShowAnError() async throws {
            MockURLProtocol.install { _ in (500, "") }
            let model = makeDeny(try makeSettings(), cache: makeCache())
            await model.refresh()
            #expect(!model.isOffline)
            #expect(model.errorMessage != nil)
        }

        @Test func changesAreSavedForOfflineUse() async throws {
            let settings = try makeSettings()
            let cache = makeCache()
            MockURLProtocol.install { request in
                request.method == "GET" ? (200, Self.listJSON(["a.com", "b.com"])) : (204, "")
            }
            let model = makeDeny(settings, cache: cache)
            await model.refresh()
            await model.deleteDomains(["a.com"])
            #expect(cache.load(ListCache.denylist, profileID: "abc123")?.entries.map(\.id) == ["b.com"])
        }

        @Test func clearingTheKeyForgetsTheSavedCopy() async throws {
            let settings = try makeSettings()
            let cache = makeCache()
            MockURLProtocol.install { _ in (200, Self.listJSON(["a.com"])) }
            let model = makeDeny(settings, cache: cache)
            await model.refresh()
            #expect(cache.load(ListCache.denylist, profileID: "abc123") != nil)

            try settings.clear()
            await model.refresh()
            #expect(cache.load(ListCache.denylist, profileID: "abc123") == nil)
            #expect(model.entries.isEmpty)
        }

        @Test func allowListFallsBackToTheSavedCopyWhenOffline() async throws {
            let settings = try makeSettings()
            let cache = makeCache()
            let session = MockURLProtocol.makeSession()

            MockURLProtocol.install { _ in (200, Self.listJSON(["ok.com"])) }
            let first = AllowlistViewModel(settings: settings, logs: LogStore(), session: session, cache: cache)
            await first.refresh()
            #expect(first.lastLoadedAt != nil)

            MockURLProtocol.install { _ in (-1, "") }
            let second = AllowlistViewModel(settings: settings, logs: LogStore(), session: session, cache: cache)
            await second.refresh()
            #expect(second.entries.map(\.id) == ["ok.com"])
            #expect(second.isOffline)
            #expect(second.errorMessage == nil)
        }

        @Test func devicesKeepTheirNumbersWhenOffline() async throws {
            let settings = try makeSettings()
            let model = DevicesViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession())
            MockURLProtocol.install { _ in
                (200, #"{"data":[{"id":"__UNIDENTIFIED__","queries":82}],"meta":{"pagination":{"cursor":null}}}"#)
            }
            await model.refresh()
            #expect(model.devices.count == 1)
            #expect(model.lastLoadedAt != nil)

            MockURLProtocol.install { _ in (-1, "") }
            await model.refresh()
            #expect(model.devices.count == 1)
            #expect(model.isOffline)
            #expect(model.errorMessage == nil)
        }

        @Test func aLoadedControlTabStaysLoadedWhenARefreshGoesOffline() async throws {
            let settings = try makeSettings()
            let session = MockURLProtocol.makeSession()
            let control = ControlViewModel(parental: ParentalViewModel(settings: settings, logs: LogStore(), session: session,
                                                                      directory: temporaryFileURL("x").deletingLastPathComponent()),
                                           security: SecurityViewModel(settings: settings, logs: LogStore(), session: session))
            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            await control.load(.parental)
            #expect(control.state(of: .parental) == .loaded)
            #expect(control.lastLoadedAt != nil)

            MockURLProtocol.install { _ in (-1, "") }
            await control.reload()
            #expect(control.state(of: .parental) == .loaded) // content stays on screen
            #expect(control.isOffline)

            MockURLProtocol.install { _ in (200, "{\"data\":{}}") }
            await control.reload()
            #expect(!control.isOffline)
        }

        @Test func aControlTabThatNeverLoadedShowsTheFailureWhenOffline() async throws {
            let settings = try makeSettings()
            let session = MockURLProtocol.makeSession()
            let control = ControlViewModel(parental: ParentalViewModel(settings: settings, logs: LogStore(), session: session,
                                                                      directory: temporaryFileURL("x").deletingLastPathComponent()),
                                           security: SecurityViewModel(settings: settings, logs: LogStore(), session: session))
            MockURLProtocol.install { _ in (-1, "") }
            await control.load(.parental)
            #expect(control.state(of: .parental) == .failed)
            #expect(control.isOffline)
        }
    }
}
