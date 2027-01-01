import Foundation

/// A single denylist entry as returned by the NextDNS API.
struct DenylistEntry: Codable, Identifiable, Hashable, Sendable {
    /// The domain (e.g. "example.com"). NextDNS uses it as the entry identifier.
    let id: String
    var active: Bool
}

/// Envelope used by NextDNS list responses: `{ "data": [...] }`.
struct DenylistResponse: Decodable, Sendable {
    let data: [DenylistEntry]
}
