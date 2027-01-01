import Foundation
import Testing
@testable import Denylist

@Suite("Device model")
struct DeviceModelTests {
    @Test func namesAndDetails() {
        #expect(DeviceActivity(id: "8TD1G", name: "Kitchen tablet", model: "iPad", localIP: "10.0.0.5").displayName == "Kitchen tablet")
        #expect(DeviceActivity(id: "8TD1G", name: nil, model: nil, localIP: nil).displayName == "8TD1G")
        #expect(DeviceActivity(id: DeviceActivity.unidentifiedID, name: nil, model: nil, localIP: nil).displayName == "Unidentified devices")
        #expect(DeviceActivity(id: "a", name: "x", model: "iPad", localIP: "10.0.0.5").detail == "iPad · 10.0.0.5")
        #expect(DeviceActivity(id: "a", name: "x", model: nil, localIP: "10.0.0.5").detail == "10.0.0.5")
        #expect(DeviceActivity(id: "a", name: "x", model: nil, localIP: nil).detail == nil)
    }
}

@Suite("Device icons")
struct DeviceIconTests {
    private func icon(model: String?, name: String? = nil) -> String {
        DeviceActivity(id: "a", name: name, model: model, localIP: nil).systemImage
    }

    @Test func iconFollowsTheDeviceKind() {
        #expect(icon(model: "iPhone 17") == "iphone")
        #expect(icon(model: "iPad Pro") == "ipad")
        #expect(icon(model: "MacBook Pro") == "laptopcomputer")
        #expect(icon(model: nil, name: "Kitchen Apple TV") == "appletv")
        #expect(icon(model: nil) == "desktopcomputer")
        #expect(DeviceActivity(id: DeviceActivity.unidentifiedID, name: nil, model: nil, localIP: nil)
            .systemImage == "questionmark.circle")
    }
}

@Suite("This Mac detection")
struct DeviceIdentityTests {
    private func device(_ id: String, name: String?, ip: String? = nil) -> DeviceActivity {
        DeviceActivity(id: id, name: name, model: nil, localIP: ip)
    }

    @Test func namesCompareIgnoringCaseSpacingPunctuationAndLocalSuffix() {
        let identity = DeviceIdentity(names: ["Sam’s MacBook Pro", "Sams-MacBook-Pro.local"], addresses: [])
        let devices = [device("a", name: "Kitchen iPad"), device("b", name: "sams macbook pro")]
        #expect(identity.match(in: devices) == "b")
    }

    @Test func fallsBackToLocalIPOnlyWhenNoNameMatches() {
        let identity = DeviceIdentity(names: ["Studio"], addresses: ["192.168.1.20"])
        let byIP = [device("a", name: "Phone", ip: "192.168.1.20")]
        #expect(identity.match(in: byIP) == "a")

        // A name match wins over a different device that happens to share the address.
        let both = [device("a", name: "Phone", ip: "192.168.1.20"), device("b", name: "Studio", ip: "10.0.0.2")]
        #expect(identity.match(in: both) == "b")
    }

    @Test func unidentifiedAndUnknownDevicesNeverMatch() {
        let identity = DeviceIdentity(names: ["Studio"], addresses: ["192.168.1.20"])
        let devices = [DeviceActivity(id: DeviceActivity.unidentifiedID, name: nil, model: nil,
                                      localIP: "192.168.1.20"),
                       device("a", name: "Other")]
        #expect(identity.match(in: devices) == nil)
    }
}

extension MockNetwork {
    @Suite("Devices API")
    @MainActor
    struct DevicesTests {
        private nonisolated static let page1 = """
        {"data":[{"id":"8TD1G","name":"Kitchen tablet","model":"iPad","localIp":"10.0.0.5","queries":614}],
         "meta":{"pagination":{"cursor":"next1"}}}
        """
        private nonisolated static let page2 = """
        {"data":[{"id":"__UNIDENTIFIED__","queries":82}],"meta":{"pagination":{"cursor":null}}}
        """

        @Test func fetchSendsRangeAndFollowsPagination() async throws {
            MockURLProtocol.install { request in
                if request.path.hasSuffix("analytics/status") {
                    return (200, #"{"data":[{"status":"default","queries":500},{"status":"blocked","queries":12},{"status":"allowed","queries":3}]}"#)
                }
                return (200, request.query.contains("cursor=next1") ? Self.page2 : Self.page1)
            }
            let client = NextDNSClient(profileID: "abc123", apiKey: "k", session: MockURLProtocol.makeSession())
            let devices = try await client.fetchDevices(range: "-7d")

            #expect(devices.map(\.id) == ["8TD1G", "__UNIDENTIFIED__"])
            #expect(devices[0].model == "iPad")
            #expect(devices[0].localIP == "10.0.0.5")
            #expect(devices[1].name == nil)
            #expect(devices.map(\.queries) == [614, 82])
            #expect(devices.map(\.blocked) == [12, 12])

            let requests = MockURLProtocol.requests.filter { $0.path.hasSuffix("analytics/devices") }
            #expect(requests.count == 2)
            let status = MockURLProtocol.requests.filter { $0.path.hasSuffix("analytics/status") }
            #expect(status.count == 2)
            #expect(status.allSatisfy { $0.query.contains("from=-7d") && $0.query.contains("device=") })
            #expect(requests[0].path == "/profiles/abc123/analytics/devices")
            #expect(requests[0].query.contains("from=-7d"))
            #expect(requests[0].query.contains("limit=100"))
        }

        @Test func viewModelLoadsResetsAndReportsErrors() async throws {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            let model = DevicesViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession())

            MockURLProtocol.install { _ in (200, Self.page2) }
            await model.refresh()
            #expect(model.devices.count == 1)

            model.reset()
            #expect(model.devices.isEmpty)

            MockURLProtocol.install { _ in (500, "") }
            await model.refresh()
            #expect(model.errorMessage != nil)
        }

        @Test func rangesMatchTheWebsiteMenu() {
            #expect(DeviceRange.allCases.map(\.label) == ["Last 30 minutes", "Last 6 hours", "Last 24 hours",
                                                          "Last 7 days", "Last 30 days", "Last 3 months"])
            #expect(DeviceRange.allCases.map(\.apiValue) == ["-30m", "-6h", "-1d", "-7d", "-30d", "-90d"])
            #expect(DeviceRange.sixHours.phrase == "6 hours")
        }

        @Test func changingTheTimeFrameReloadsWithThatRange() async throws {
            let settings = SettingsStore(fileURL: temporaryFileURL("Settings.plist"))
            try settings.save(profileID: "abc123", apiKey: "k")
            let model = DevicesViewModel(settings: settings, logs: LogStore(), session: MockURLProtocol.makeSession())
            MockURLProtocol.install { _ in (200, Self.page2) }
            await model.refresh()
            #expect(MockURLProtocol.requests.last?.query.contains("from=-1d") == true)
            #expect(model.totalQueries == 82)

            model.range = .sixHours
            for _ in 0..<100 where MockURLProtocol.requests.last?.query.contains("from=-6h") != true {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(MockURLProtocol.requests.last?.query.contains("from=-6h") == true)
        }
    }
}
