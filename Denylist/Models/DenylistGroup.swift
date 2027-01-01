import Foundation
import SwiftUI

/// A local, user-defined bundle of denylist domains (NextDNS itself has no notion of groups).
/// The member domains remain ordinary entries in the NextDNS denylist.
struct DenylistGroup: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var domains: [String]
}

extension Color {
    /// Parses "RRGGBB" (optionally prefixed with "#").
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
