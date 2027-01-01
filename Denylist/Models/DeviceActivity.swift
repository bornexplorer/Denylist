import Foundation

/// A device that sent DNS queries through the profile, from NextDNS analytics.
struct DeviceActivity: Identifiable, Hashable, Sendable {
    /// NextDNS groups traffic that carries no device identifier under this id.
    static let unidentifiedID = "__UNIDENTIFIED__"

    let id: String
    var name: String?
    var model: String?
    var localIP: String?
    /// DNS queries from this device during the period that was asked for.
    var queries: Int = 0
    /// Queries NextDNS blocked for this device in the same period; `nil` if that couldn't be loaded.
    var blocked: Int?

    var isUnidentified: Bool { id == Self.unidentifiedID }

    var displayName: String {
        if isUnidentified { return "Unidentified devices" }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? id : trimmed
    }

    /// An SF Symbol that suits the device, guessed from its model and name (NextDNS has no device type).
    var systemImage: String {
        if isUnidentified { return "questionmark.circle" }
        let text = [model, name].compactMap { $0 }.joined(separator: " ").lowercased()
        if text.contains("iphone") { return "iphone" }
        if text.contains("ipad") { return "ipad" }
        if text.contains("watch") { return "applewatch" }
        if text.contains("apple tv") || text.contains("appletv") { return "appletv" }
        if text.contains("macbook") { return "laptopcomputer" }
        if text.contains("imac") || text.contains("mac mini") || text.contains("mac studio") { return "desktopcomputer" }
        if text.contains("android") || text.contains("pixel") || text.contains("galaxy") { return "smartphone" }
        if text.contains("router") { return "wifi.router" }
        return "desktopcomputer"
    }

    /// "MacBook Pro · 192.168.1.20", whichever parts NextDNS knows.
    var detail: String? {
        let parts = [model, localIP].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The periods NextDNS's own Analytics page offers. `apiValue` is NextDNS's relative time for the `from`
/// parameter; "3 months" is sent as 90 days.
enum DeviceRange: String, CaseIterable, Identifiable {
    case thirtyMinutes = "-30m"
    case sixHours = "-6h"
    case day = "-1d"
    case week = "-7d"
    case month = "-30d"
    case threeMonths = "-90d"
    var id: Self { self }

    var apiValue: String { rawValue }

    /// Menu title, as on the NextDNS website.
    var label: String {
        switch self {
        case .thirtyMinutes: "Last 30 minutes"
        case .sixHours: "Last 6 hours"
        case .day: "Last 24 hours"
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .threeMonths: "Last 3 months"
        }
    }

    /// The period inside a sentence ("in the last 6 hours").
    var phrase: String { String(label.dropFirst("Last ".count)) }
}
