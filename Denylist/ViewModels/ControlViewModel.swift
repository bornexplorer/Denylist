import Foundation
import Observation

/// Drives the Control & Security tab, which loads lazily: a category's data is fetched only when the user
/// opens it. Categories that come from the same NextDNS endpoint share one request and one load state.
@MainActor
@Observable
final class ControlViewModel {
    let parental: ParentalViewModel
    let security: SecurityViewModel

    private(set) var states: [ControlSource: LoadState] = [:]
    /// Why a source failed to load, shown inside its categories.
    private(set) var failures: [ControlSource: String] = [:]
    /// When any of the sources last loaded successfully (shown as "Updated …" in the header).
    private(set) var lastLoadedAt: Date?
    /// Bumped on reset so an answer that arrives after a profile switch is ignored.
    private var generation = 0

    init(parental: ParentalViewModel, security: SecurityViewModel) {
        self.parental = parental
        self.security = security
    }

    func state(of source: ControlSource) -> LoadState { states[source] ?? .idle }
    func state(of section: ControlSection) -> LoadState { state(of: section.source) }

    /// The write error (if any) to show above the list.
    var errorMessage: String? { parental.errorMessage ?? security.errorMessage }

    /// True when the last load failed because NextDNS couldn't be reached.
    var isOffline: Bool { parental.isOffline || security.isOffline }

    /// True while any source is being fetched.
    var isLoading: Bool { states.values.contains(.loading) || parental.isLoading || security.isLoading }

    /// Fetches the source unless it is already loaded or loading. A failed source is retried.
    /// With `force` a loaded source is fetched again too, keeping its content on screen meanwhile.
    func load(_ source: ControlSource, force: Bool = false) async {
        let current = state(of: source)
        if force {
            guard current != .loading else { return }
        } else {
            guard current == .idle || current == .failed else { return }
        }
        let started = generation
        let hadContent = current == .loaded
        if !hadContent { states[source] = .loading }
        failures[source] = nil

        // Run the request in its own task. The view starts this from `.task(id:)`, and SwiftUI cancels
        // that task the moment the state flips to `.loading`; the request must not die with it.
        let request = Task { [self] in
            switch source {
            case .parental: await parental.refresh()
            case .security: await security.refreshSecurity()
            case .privacy: await security.refreshPrivacy()
            }
        }
        let failure = await request.value
        guard started == generation else { return } // the profile changed meanwhile
        if failure == nil {
            states[source] = .loaded
            lastLoadedAt = .now
        } else if hadContent && isOffline {
            states[source] = .loaded // offline: keep showing what was loaded before
        } else {
            states[source] = .failed
            failures[source] = failure
        }
    }

    /// Reloads every source the user has opened (⌘R / the refresh button). Sources never opened stay lazy.
    func reload() async {
        for source in [ControlSource.parental, .security, .privacy] where state(of: source) != .idle {
            await load(source, force: true)
        }
    }

    /// Forgets everything (used when switching profiles). Open categories reload themselves.
    func reset() {
        generation += 1
        states = [:]
        failures = [:]
        lastLoadedAt = nil
        parental.reset()
        security.reset()
    }
}
