import Foundation
import Observation

/// NextDNS security switches, blocked TLDs, and the privacy options (native trackers, disguised
/// trackers, affiliate links). Changes apply immediately and roll back if NextDNS rejects them.
@MainActor
@Observable
final class SecurityViewModel {
    private(set) var flags: [String: Bool] = [:]
    private(set) var tlds: [String] = []
    private(set) var privacyFlags: [String: Bool] = [:]
    private(set) var natives: [String] = []
    private(set) var isLoading = false
    /// True when the last load failed because NextDNS couldn't be reached (shown as an "Offline" banner).
    private(set) var isOffline = false
    var errorMessage: String?

    let settings: SettingsStore
    let logs: LogStore
    private let session: URLSession

    init(settings: SettingsStore, logs: LogStore, session: URLSession = NextDNSClient.privateSession) {
        self.settings = settings
        self.logs = logs
        self.session = session
    }

    private var client: NextDNSClient {
        var client = NextDNSClient(profileID: settings.profileID, apiKey: settings.apiKey, session: session)
        let logs = logs
        client.log = { level, message in
            Task { @MainActor in logs.add(level, message) }
        }
        return client
    }

    func isEnabled(_ toggle: SecurityToggle) -> Bool { flags[toggle.rawValue] ?? false }
    func isEnabled(_ toggle: PrivacyToggle) -> Bool { privacyFlags[toggle.rawValue] ?? false }
    func isEnabled(_ native: NativeTracker) -> Bool { natives.contains(native.rawValue) }

    /// Loads both endpoints.
    func refresh() async {
        let security = await refreshSecurity()
        let privacy = await refreshPrivacy()
        errorMessage = security ?? privacy
    }

    /// Loads the security switches and blocked TLDs. Returns the failure message, or nil on success
    /// (or when the answer was discarded because the profile changed meanwhile).
    @discardableResult
    func refreshSecurity() async -> String? {
        guard settings.hasCredentials else { return nil }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        do {
            let result = try await client.fetchSecurity()
            guard settings.profileID == profile else { return nil } // switched profiles mid-request
            flags = result.flags
            tlds = result.tlds
            isOffline = false
            return nil
        } catch is CancellationError {
            return "Loading was interrupted."
        } catch {
            guard settings.profileID == profile else { return nil }
            isOffline = NextDNSError.isOffline(error)
            return error.localizedDescription // shown by the category, not the write-error banner
        }
    }

    /// Loads the privacy switches and native tracking protection (same return value as `refreshSecurity`).
    @discardableResult
    func refreshPrivacy() async -> String? {
        guard settings.hasCredentials else { return nil }
        isLoading = true
        defer { isLoading = false }
        let profile = settings.profileID
        do {
            let result = try await client.fetchPrivacy()
            guard settings.profileID == profile else { return nil }
            privacyFlags = result.flags
            natives = result.natives
            isOffline = false
            return nil
        } catch is CancellationError {
            return "Loading was interrupted."
        } catch {
            guard settings.profileID == profile else { return nil }
            isOffline = NextDNSError.isOffline(error)
            return error.localizedDescription
        }
    }

    /// Forgets everything loaded for the previous profile (used when switching profiles).
    func reset() {
        flags = [:]
        tlds = []
        privacyFlags = [:]
        natives = []
        errorMessage = nil
        isOffline = false
    }

    // MARK: Security

    func setEnabled(_ enabled: Bool, for toggle: SecurityToggle) async {
        guard enabled != isEnabled(toggle) else { return }
        let previous = flags
        flags[toggle.rawValue] = enabled
        do {
            try await client.setSecurity(toggle.rawValue, enabled: enabled)
            errorMessage = nil
            logs.add(.info, "\(enabled ? "Enabled" : "Disabled") “\(toggle.title)”")
        } catch {
            flags = previous
            errorMessage = error.localizedDescription
        }
    }

    func addTLD(_ input: String) async {
        let tld: String
        do { tld = try NextDNSClient.normalizeTLD(input) } catch {
            errorMessage = error.localizedDescription
            return
        }
        guard !tlds.contains(tld) else { return }
        let previous = tlds
        tlds.append(tld)
        do {
            try await client.addTLD(tld)
            errorMessage = nil
            logs.add(.info, "Blocked TLD “.\(tld)”")
        } catch {
            tlds = previous
            errorMessage = error.localizedDescription
        }
    }

    func removeTLD(_ tld: String) async {
        let previous = tlds
        tlds.removeAll { $0 == tld }
        do {
            try await client.removeTLD(tld)
            errorMessage = nil
            logs.add(.info, "Unblocked TLD “.\(tld)”")
        } catch {
            tlds = previous
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Privacy

    func setEnabled(_ enabled: Bool, for toggle: PrivacyToggle) async {
        guard enabled != isEnabled(toggle) else { return }
        let previous = privacyFlags
        privacyFlags[toggle.rawValue] = enabled
        do {
            try await client.setPrivacy(toggle.rawValue, enabled: enabled)
            errorMessage = nil
            logs.add(.info, "\(enabled ? "Enabled" : "Disabled") “\(toggle.title)”")
        } catch {
            privacyFlags = previous
            errorMessage = error.localizedDescription
        }
    }

    func setEnabled(_ enabled: Bool, for native: NativeTracker) async {
        guard enabled != isEnabled(native) else { return }
        let previous = natives
        if enabled { natives.append(native.rawValue) } else { natives.removeAll { $0 == native.rawValue } }
        do {
            if enabled { try await client.addNative(native.rawValue) } else { try await client.removeNative(native.rawValue) }
            errorMessage = nil
            logs.add(.info, "\(enabled ? "Enabled" : "Disabled") native tracking protection for \(native.title)")
        } catch {
            natives = previous
            errorMessage = error.localizedDescription
        }
    }
}
