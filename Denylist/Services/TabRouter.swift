import Foundation
import Observation

/// Lets the app delegate ask the main view to show a particular tab (used by the keyboard shortcut).
///
/// The view takes the request when it appears (a freshly built popover or window) or when a new request
/// arrives while it is already showing (an open Dock window).
@MainActor
@Observable
final class TabRouter {
    /// The tab to show next, until a view has taken it.
    private(set) var pending: MainView.Tab?
    /// Changes with every request, so a view can react even when the same tab is requested twice.
    private(set) var token = 0

    func request(_ tab: MainView.Tab) {
        pending = tab
        token += 1
    }

    /// Returns the requested tab once, then forgets it.
    func take() -> MainView.Tab? {
        defer { pending = nil }
        return pending
    }
}
