import Foundation
import Observation

/// Looks for a newer release on GitHub. It only reads the public "latest release" page of the project and
/// never downloads or installs anything: when a newer version exists, the user is sent to the Releases page.
@Observable
final class UpdateChecker {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, url: URL)
        case failed
    }

    /// The GitHub repository that publishes releases, as "owner/name". The one place to change it.
    static let repository = "bornexplorer/Denylist"

    /// The Releases page, opened when an update is available (and as a fallback link).
    static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!

    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    /// The automatic check runs at most this often.
    static let checkInterval: TimeInterval = 24 * 60 * 60

    private(set) var state: State = .idle

    private let session: URLSession
    private let currentVersion: String

    init(session: URLSession = .shared,
         currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") {
        self.session = session
        self.currentVersion = currentVersion
    }

    var version: String { currentVersion }

    /// The newer release, when one was found.
    var availableUpdate: (version: String, url: URL)? {
        if case let .available(version, url) = state { return (version, url) }
        return nil
    }

    /// Asks GitHub for the latest release. Safe to call again: a check already running is not repeated.
    @MainActor
    func check() async {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: Self.latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Denylist", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { state = .failed; return }
            // No release published yet is not an error: there is simply nothing newer.
            if http.statusCode == 404 { state = .upToDate; return }
            guard (200..<300).contains(http.statusCode) else { state = .failed; return }
            state = Self.state(from: data, currentVersion: currentVersion)
        } catch {
            state = .failed
        }
    }

    /// Runs the check for the automatic path: only when `lastCheck` is older than a day. Returns the new
    /// time to remember, or nil when no check was made.
    @MainActor
    func checkIfDue(lastCheck: Date?, now: Date = .now) async -> Date? {
        if let lastCheck, now.timeIntervalSince(lastCheck) < Self.checkInterval { return nil }
        await check()
        // A failed background check stays quiet; only the manual button reports errors.
        if state == .failed { state = .idle }
        return now
    }

    // MARK: Parsing and comparing

    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL?
    }

    /// Turns the API's answer into a state. Separate and static so it can be tested without a network.
    static func state(from data: Data, currentVersion: String) -> State {
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { return .failed }
        let latest = normalized(release.tag_name)
        guard isNewer(latest, than: currentVersion) else { return .upToDate }
        return .available(version: latest, url: release.html_url ?? releasesURL)
    }

    /// "v1.2.0" becomes "1.2.0".
    static func normalized(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
    }

    /// Compares dotted numbers part by part, so 1.10 is newer than 1.9. Missing parts count as 0.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            // Ignore a pre-release suffix such as "-beta" and anything that is not a number.
            text.split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let a = parts(candidate), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }
}
