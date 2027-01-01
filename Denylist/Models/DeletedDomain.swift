import Foundation

/// A domain that was removed from the NextDNS denylist and is kept locally for a while so it can be restored.
struct DeletedDomain: Codable, Identifiable, Hashable, Sendable {
    /// The domain, e.g. "example.com".
    let id: String
    /// Whether the entry was enabled when deleted; restored with the same state.
    let active: Bool
    let deletedAt: Date
    /// Name of the folder it belonged to when the whole folder was deleted, so restoring can bring the folder
    /// back. `nil` for a domain that was deleted on its own (it was simply taken out of its folder).
    let groupName: String?
    /// The folder's note, remembered together with `groupName` so restoring the folder brings it back too.
    var groupNote: String? = nil
}
