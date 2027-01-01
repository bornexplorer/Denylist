import Foundation
import Observation

/// NextDNS parental control: SafeSearch and friends, blocked services and categories (each optionally
/// suspended during recreation time), and the recreation schedule. Changes apply immediately and roll
/// back if NextDNS rejects them.
@MainActor
@Observable
final class ParentalViewModel {
    private(set) var flags: [String: Bool] = [:]
    private(set) var services: [ParentalEntry] = []
    private(set) var categories: [ParentalEntry] = []
    private(set) var timezone: String = TimeZone.current.identifier
    private(set) var times: [String: RecreationWindow] = [:]
    private(set) var isLoading = false
    /// True when the last load failed because NextDNS couldn't be reached (shown as an "Offline" banner).
    private(set) var isOffline = false
    var errorMessage: String?

    /// Services the user added to the Block tab's grid with the Add tile, in the order added. Kept per profile
    /// in a small file next to the groups; it stays after the service is unblocked.
    private(set) var pinnedServices: [String] = []

    let settings: SettingsStore
    let logs: LogStore
    private let session: URLSession
    private let directory: URL

    init(settings: SettingsStore, logs: LogStore, session: URLSession = NextDNSClient.privateSession,
         directory: URL = ProfileFiles.directory) {
        self.settings = settings
        self.logs = logs
        self.session = session
        self.directory = directory
    }

    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    // MARK: Reading

    func isEnabled(_ toggle: ParentalToggle) -> Bool { flags[toggle.rawValue] ?? false }

    func entries(_ kind: ParentalKind) -> [ParentalEntry] {
        kind == .services ? services : categories
    }

    func entry(_ kind: ParentalKind, id: String) -> ParentalEntry? {
        entries(kind).first { $0.id == id }
    }

    /// Whether the item is being blocked right now.
    func isBlocked(_ kind: ParentalKind, id: String) -> Bool {
        entry(kind, id: id)?.active ?? false
    }

    /// Bundled items first (catalog order), then anything else on the profile by its raw id.
    func rows(_ kind: ParentalKind) -> [ParentalInfo] {
        let known = ParentalCatalog.catalog(for: kind)
        let extras = entries(kind).map(\.id).filter { id in !known.contains { $0.id == id } }
        return known + extras.map { ParentalCatalog.info(for: $0, kind: kind) }
    }

    // MARK: Block tab grid

    /// Ids of the services on the grid: the most popular ones to start with, then the ones added with the Add
    /// tile or already blocked on the profile, in the order they appeared.
    private var gridServiceIDs: [String] {
        var ids = ParentalCatalog.defaultServices.map(\.id)
        for id in pinnedServices where !ids.contains(id) { ids.append(id) }
        for id in services.filter(\.active).map(\.id) where !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// The services for the Block tab's grid, in a stable order (blocking doesn't move a tile).
    func gridServices() -> [ParentalInfo] {
        gridServiceIDs.map { ParentalCatalog.info(for: $0, kind: .services) }
    }

    /// Puts a service on the grid for good (it stays after being unblocked).
    private func pin(_ id: String) {
        guard !pinnedServices.contains(id), !ParentalCatalog.defaultServices.contains(where: { $0.id == id }) else { return }
        pinnedServices.append(id)
        savePinned()
    }

    /// Whether anything of this kind is blocked (drives the reset icon).
    func hasBlocked(_ kind: ParentalKind) -> Bool {
        entries(kind).contains(where: \.active)
    }

    /// Whether any blocked service or category is let through during recreation time (its clock is on).
    var hasRecreationAllowed: Bool {
        (services + categories).contains { $0.active && $0.recreation }
    }

    /// Unblocks everything of this kind. Services stay on the grid (just unblocked); "Reset All" is what
    /// clears the grid. Stops at the first failure (which is rolled back and shown in the banner), so a
    /// retry only has what is left to do. Returns whether everything was unblocked.
    @discardableResult
    func resetBlocked(_ kind: ParentalKind) async -> Bool {
        for entry in entries(kind) where entry.active {
            if await setBlocked(false, kind: kind, id: entry.id) != nil { return false }
        }
        return true
    }

    /// Whether "Reset All" has anything to do: something blocked, a schedule, or extra tiles on the grid.
    var hasAnythingToReset: Bool {
        hasBlocked(.services) || hasBlocked(.categories) || !times.isEmpty || !pinnedServices.isEmpty
    }

    /// Resets the whole Block tab: unblocks every service and category, clears the recreation schedule, and
    /// takes the extra tiles off the grid, back to the popular services it starts with. Stops at the first failure.
    func resetAll() async {
        guard await resetBlocked(.services), await resetBlocked(.categories) else { return }
        if !times.isEmpty {
            await clearSchedule()
            if errorMessage != nil { return }
        }
        if !pinnedServices.isEmpty {
            pinnedServices = []
            savePinned()
        }
    }

    /// Known services that are not on the grid yet, for the Add list, most popular first.
    func addableServices() -> [ParentalInfo] {
        let onGrid = Set(gridServiceIDs)
        return ParentalCatalog.services.filter { !onGrid.contains($0.id) }
    }

    enum AddOutcome: Equatable {
        case added
        /// NextDNS doesn't know a service with that id.
        case notAvailable
        /// Something else went wrong (network, key, ...); the text says what.
        case failed(String)
    }

    /// "Disney Plus" and " TikTok " become "disneyplus" and "tiktok", the form NextDNS uses for ids.
    static func normalizedServiceID(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// Adds a service to the grid and blocks it. If NextDNS refuses the block, the tile is taken off again, and
    /// the outcome says whether the service doesn't exist there or the request failed for another reason.
    @discardableResult
    func addToGrid(_ rawID: String) async -> AddOutcome {
        let id = Self.normalizedServiceID(rawID)
        guard (try? NextDNSClient.validParentalID(id)) != nil else { return .notAvailable }
        let wasOnGrid = gridServiceIDs.contains(id)
        if !wasOnGrid {
            pinnedServices.append(id)
            savePinned()
        }
        let error = await setBlocked(true, kind: .services, id: id, reportErrors: false)
        guard let error else { return .added }

        if case NextDNSError.duplicate = error {
            // NextDNS already blocks it (we were out of date): resync, and the tile stays.
            await refresh()
            return .added
        }
        if !wasOnGrid {
            pinnedServices.removeAll { $0 == id }
            savePinned()
        }
        switch error as? NextDNSError {
        case .api, .notFound: return .notAvailable
        case .http(let code) where (400..<500).contains(code): return .notAvailable
        default: return .failed(error.localizedDescription)
        }
    }

    private var pinnedURL: URL? {
        settings.profileID.isEmpty ? nil : ProfileFiles.url("PinnedServices", profileID: settings.profileID, in: directory)
    }

    private func loadPinned() {
        guard let url = pinnedURL,
              let data = try? Data(contentsOf: url),
              let ids = try? PropertyListDecoder().decode([String].self, from: data) else {
            pinnedServices = []
            return
        }
        // Only well-formed ids are kept, in case the file was edited.
        pinnedServices = ids.compactMap { try? NextDNSClient.validParentalID($0) }
    }

    private func savePinned() {
        guard let url = pinnedURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            try encoder.encode(pinnedServices).write(to: url, options: .atomic)
        } catch {
            // A local convenience: failing to remember the tiles must not break blocking.
            logs.add(.warning, "Couldn’t save the added services")
        }
    }

    /// Loads everything from NextDNS. Returns the failure message, or nil on success (or if the answer was
    /// discarded because the profile changed meanwhile).
    @discardableResult
    func refresh() async -> String? {
        guard settings.hasCredentials else { return nil }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        do {
            let result = try await client.fetchParental()
            guard settings.profileID == profile else { return nil } // switched profiles mid-request
            loadPinned()
            // Whatever is already blocked on the profile becomes a tile, and stays one after unblocking.
            // (Only active ones: NextDNS can list services that are switched off, and those aren't "blocked".)
            let defaults = Set(ParentalCatalog.defaultServices.map(\.id))
            let blockedNow = result.services.filter(\.active).map(\.id)
                .filter { !pinnedServices.contains($0) && !defaults.contains($0) }
            if !blockedNow.isEmpty {
                pinnedServices.append(contentsOf: blockedNow)
                savePinned()
            }
            flags = result.flags
            services = result.services
            categories = result.categories
            times = result.times
            if let zone = result.timezone { timezone = zone }
            isOffline = false
            return nil
        } catch is CancellationError {
            return "Loading was interrupted."
        } catch {
            guard settings.profileID == profile else { return nil }
            isOffline = NextDNSError.isOffline(error)
            // Not written to `errorMessage`: that banner is for failed changes. A failed load is shown
            // by the category that asked for it.
            return error.localizedDescription
        }
    }

    /// Forgets everything loaded for the previous profile (used when switching profiles).
    func reset() {
        flags = [:]
        services = []
        categories = []
        times = [:]
        pinnedServices = []
        timezone = TimeZone.current.identifier
        errorMessage = nil
        isOffline = false
    }

    // MARK: Switches

    func setEnabled(_ enabled: Bool, for toggle: ParentalToggle) async {
        guard enabled != isEnabled(toggle) else { return }
        let previous = flags
        flags[toggle.rawValue] = enabled
        do {
            try await client.setParental(toggle.rawValue, enabled: enabled)
            errorMessage = nil
            logs.add(.info, "\(enabled ? "Enabled" : "Disabled") “\(toggle.title)”")
        } catch {
            flags = previous
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Services and categories

    /// Blocks or unblocks a service/category. Unblocking removes it from the profile.
    /// Returns the error when the change failed (it is rolled back). With `reportErrors` off the red banner is
    /// left alone, for callers that show the problem somewhere else.
    @discardableResult
    func setBlocked(_ blocked: Bool, kind: ParentalKind, id: String, reportErrors: Bool = true) async -> Error? {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard blocked != isBlocked(kind, id: id) else { return nil }
        let previous = entries(kind)
        var updated = previous
        if blocked {
            updated.removeAll { $0.id == id }
            updated.append(ParentalEntry(id: id, active: true, recreation: false))
        } else {
            updated.removeAll { $0.id == id }
        }
        replace(kind, with: updated)
        do {
            if blocked { try await client.addParental(kind, id: id) } else { try await client.removeParental(kind, id: id) }
            errorMessage = nil
            if blocked && kind == .services { pin(id) }
            logs.add(.info, "\(blocked ? "Blocked" : "Unblocked") “\(id)”")
            return nil
        } catch {
            replace(kind, with: previous)
            if reportErrors { errorMessage = error.localizedDescription }
            return error
        }
    }

    /// Lets a blocked item through during recreation time (or stops doing so).
    func setRecreation(_ allowed: Bool, kind: ParentalKind, id: String) async {
        guard let current = entry(kind, id: id), current.recreation != allowed else { return }
        let previous = entries(kind)
        replace(kind, with: previous.map { $0.id == id ? ParentalEntry(id: id, active: $0.active, recreation: allowed) : $0 })
        do {
            try await client.updateParental(kind, id: id, active: current.active, recreation: allowed)
            errorMessage = nil
        } catch {
            replace(kind, with: previous)
            errorMessage = error.localizedDescription
        }
    }

    private func replace(_ kind: ParentalKind, with entries: [ParentalEntry]) {
        if kind == .services { services = entries } else { categories = entries }
    }

    // MARK: Recreation schedule

    func window(for day: Weekday) -> RecreationWindow? { times[day.rawValue] }

    /// Turns a day on (with a default window) or off.
    func setDay(_ day: Weekday, enabled: Bool) async {
        var updated = times
        if enabled { updated[day.rawValue] = updated[day.rawValue] ?? .default } else { updated[day.rawValue] = nil }
        await saveSchedule(timezone: timezone, times: updated)
    }

    func setWindow(_ window: RecreationWindow, for day: Weekday) async {
        guard window.end > window.start else {
            errorMessage = "Recreation time must end after it starts."
            return
        }
        var updated = times
        updated[day.rawValue] = window
        await saveSchedule(timezone: timezone, times: updated)
    }

    func setTimezone(_ zone: String) async {
        await saveSchedule(timezone: zone, times: times)
    }

    /// Removes the whole schedule. NextDNS also resets the recreation flag on every service and category.
    func clearSchedule() async {
        await saveSchedule(timezone: timezone, times: [:])
        if errorMessage == nil { await refresh() }
    }

    private func saveSchedule(timezone newZone: String, times newTimes: [String: RecreationWindow]) async {
        let previousZone = timezone
        let previousTimes = times
        timezone = newZone
        times = newTimes
        do {
            try await client.setRecreation(timezone: newZone, times: newTimes)
            errorMessage = nil
            logs.add(.info, newTimes.isEmpty ? "Cleared the recreation schedule" : "Updated the recreation schedule")
        } catch {
            timezone = previousZone
            times = previousTimes
            errorMessage = error.localizedDescription
        }
    }
}
