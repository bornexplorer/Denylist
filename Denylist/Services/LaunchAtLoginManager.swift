import Foundation
import Observation
import ServiceManagement

/// Wraps `SMAppService.mainApp` to register or unregister the app as a login item.
@Observable
final class LaunchAtLoginManager {
    private(set) var isEnabled = false
    private(set) var needsApproval = false
    var errorMessage: String?

    init() { refresh() }

    /// Re-reads the real state, since the user can change it in System Settings > Login Items.
    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }
}
