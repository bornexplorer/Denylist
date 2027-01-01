import Foundation
import Observation

/// Entering, testing, saving and removing the NextDNS API key. Shared by the welcome screen and Settings.
@MainActor
@Observable
final class CredentialsFlow {
    /// Result of the last Test, shown on the Test button itself.
    enum TestOutcome: Equatable {
        case connected(profiles: Int)
        case failed
    }

    var apiKey = "" {
        // A result belongs to the key that was tested.
        didSet { if apiKey != oldValue { testOutcome = nil } }
    }
    private(set) var statusMessage: String?
    private(set) var isError = false
    private(set) var testOutcome: TestOutcome?
    /// True while a Test is running.
    private(set) var isTesting = false
    /// True while a request is running; blocks double taps.
    private(set) var isBusy = false

    private let settings: SettingsStore
    private let profiles: ProfilesViewModel
    private let session: URLSession

    init(settings: SettingsStore, profiles: ProfilesViewModel, session: URLSession = NextDNSClient.privateSession) {
        self.settings = settings
        self.profiles = profiles
        self.session = session
    }

    /// Shows the stored key in the field.
    func load() {
        apiKey = settings.apiKey
    }

    /// Checks the key by listing its profiles, without saving anything.
    func test() async {
        isBusy = true
        isTesting = true
        testOutcome = nil
        statusMessage = nil
        defer {
            isBusy = false
            isTesting = false
        }
        let client = NextDNSClient(profileID: "",
                                   apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                   session: session)
        do {
            let count = try await client.fetchProfiles().count
            isError = false
            testOutcome = .connected(profiles: count)
        } catch {
            // The button only says "Failed"; the reason goes below the field.
            isError = true
            testOutcome = .failed
            statusMessage = error.localizedDescription
        }
    }

    /// Saves the key and loads the account's profiles. Returns true when the app is ready to use.
    func save() async -> Bool {
        do {
            // The profile is chosen automatically from the account's profile list.
            try settings.save(profileID: settings.profileID, apiKey: apiKey)
        } catch {
            isError = true
            statusMessage = error.localizedDescription
            return false
        }
        isBusy = true // blocks double taps while the profile list loads
        await profiles.credentialsSaved()
        isBusy = false
        if settings.hasCredentials {
            statusMessage = nil
            return true
        }
        isError = true
        statusMessage = profiles.errorMessage ?? "No profiles were found for this API key."
        return false
    }

    /// Forgets the stored key. Returns true on success.
    func remove() -> Bool {
        do {
            try settings.clear()
            apiKey = ""
            isError = false
            statusMessage = "Credentials removed."
            return true
        } catch {
            isError = true
            statusMessage = error.localizedDescription
            return false
        }
    }
}
