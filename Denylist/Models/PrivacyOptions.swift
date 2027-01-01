import Foundation

/// The on/off options on NextDNS's Privacy tab (other than blocklists). `rawValue` is the API field name.
enum PrivacyToggle: String, CaseIterable, Identifiable, Sendable {
    case disguisedTrackers
    case rotatingAdDomains
    case allowAffiliate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disguisedTrackers: "Block Disguised Third-Party Trackers"
        case .rotatingAdDomains: "Block Rotating Ad Domains"
        case .allowAffiliate: "Allow Affiliate & Tracking Links"
        }
    }

    var note: String {
        switch self {
        case .disguisedTrackers: "Catches trackers hiding behind first-party names"
        case .rotatingAdDomains: "Blocks ad domains that keep changing"
        case .allowAffiliate: "Keeps affiliate and tracking links working"
        }
    }
}

/// Native tracking protection: per-vendor lists that block device telemetry.
/// `rawValue` is the API id.
enum NativeTracker: String, CaseIterable, Identifiable, Sendable {
    case apple, windows, huawei, xiaomi, alexa, roku, samsung, sonos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: "Apple"
        case .windows: "Windows"
        case .huawei: "Huawei"
        case .xiaomi: "Xiaomi"
        case .alexa: "Amazon Alexa"
        case .roku: "Roku"
        case .samsung: "Samsung"
        case .sonos: "Sonos"
        }
    }
}
