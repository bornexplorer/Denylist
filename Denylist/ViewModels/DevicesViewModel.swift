import Foundation
import Observation

/// Devices that used the active profile recently. Read-only: NextDNS derives this from query analytics.
@MainActor
@Observable
final class DevicesViewModel {
    private(set) var devices: [DeviceActivity] = []
    private(set) var isLoading = false
    /// The id of the device that is this Mac, when NextDNS's list lets us tell.
    private(set) var thisDeviceID: String?
    /// When the devices last finished loading.
    private(set) var lastLoadedAt: Date?
    /// True when the last reload failed because NextDNS couldn't be reached.
    private(set) var isOffline = false
    var errorMessage: String?

    /// How far back to look. Changing it loads the devices and their query counts for the new period.
    var range: DeviceRange = .day {
        didSet {
            guard range != oldValue else { return }
            Task { await refresh() }
        }
    }

    let settings: SettingsStore
    let logs: LogStore
    private let session: URLSession
    private let identity: DeviceIdentity

    init(settings: SettingsStore, logs: LogStore, session: URLSession = NextDNSClient.privateSession,
         identity: DeviceIdentity = .current) {
        self.settings = settings
        self.logs = logs
        self.session = session
        self.identity = identity
    }

    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    var totalQueries: Int { devices.reduce(0) { $0 + $1.queries } }

    func refresh() async {
        guard settings.hasCredentials else { return }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        let requested = range
        do {
            let fetched = try await client.fetchDevices(range: requested.apiValue)
            guard settings.profileID == profile, requested == range else { return } // switched profiles or period mid-request
            devices = fetched
            thisDeviceID = identity.match(in: fetched)
            errorMessage = nil
            isOffline = false
            lastLoadedAt = .now
        } catch is CancellationError {
            return // the view went away; nothing to report
        } catch {
            guard settings.profileID == profile else { return }
            // Offline: keep the numbers on screen (they are not saved to disk, they go stale quickly).
            isOffline = NextDNSError.isOffline(error)
            errorMessage = isOffline ? nil : error.localizedDescription
        }
    }

    /// Forgets everything loaded for the previous profile (used when switching profiles).
    func reset() {
        devices = []
        thisDeviceID = nil
        errorMessage = nil
        isOffline = false
        lastLoadedAt = nil
    }
}
