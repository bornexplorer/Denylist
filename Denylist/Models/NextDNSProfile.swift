import Foundation

/// A NextDNS profile as listed by `GET /profiles`.
struct NextDNSProfile: Codable, Identifiable, Hashable, Sendable {
    /// Opaque id used in every `/profiles/{id}` request.
    let id: String
    /// `nil` for a profile that was never named.
    var name: String?
    /// "owner", "editor" or "viewer".
    var role: String?

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? id : trimmed
    }

    /// Viewers can read but NextDNS rejects their changes.
    var canEdit: Bool { role?.lowercased() != "viewer" }

    /// Only the owner can delete a profile. A profile with no role reported is treated as owned.
    var canDelete: Bool { role == nil || role?.lowercased() == "owner" }

    /// Short label for non-owners ("Editor", "Viewer"); nil for owners and unknown roles.
    var roleLabel: String? {
        switch role?.lowercased() {
        case "editor": "Editor"
        case "viewer": "Viewer"
        default: nil
        }
    }
}
