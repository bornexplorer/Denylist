import Foundation

/// The NextDNS endpoint a category's data comes from. Categories that share an endpoint load together.
enum ControlSource: Hashable, Sendable {
    case parental   // /parentalControl: filtering switches (Control tab); categories, services, recreation time (Block tab)
    case security   // /security: protections and blocked TLDs
    case privacy    // /privacy: privacy switches and native tracking protection
}

/// A collapsible category in the Control & Security tab.
enum ControlSection: String, CaseIterable, Identifiable, Sendable {
    case filtering
    case security, privacy, natives, tlds

    var id: Self { self }

    static let parentalSections: [ControlSection] = [.filtering]
    static let securitySections: [ControlSection] = [.security, .privacy, .natives, .tlds]

    var title: String {
        switch self {
        case .filtering: "Filtering"
        case .security: "Security"
        case .privacy: "Privacy"
        case .natives: "Native Tracking Protection"
        case .tlds: "Blocked TLDs"
        }
    }

    var systemImage: String {
        switch self {
        case .filtering: "line.3.horizontal.decrease.circle"
        case .security: "lock.shield"
        case .privacy: "eye.slash"
        case .natives: "iphone.and.arrow.forward"
        case .tlds: "globe"
        }
    }

    var source: ControlSource {
        switch self {
        case .filtering: .parental
        case .security, .tlds: .security
        case .privacy, .natives: .privacy
        }
    }
}

enum LoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed
}
