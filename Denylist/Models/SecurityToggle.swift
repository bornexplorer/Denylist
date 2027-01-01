import Foundation

/// The on/off protections in NextDNS's `/security` section. `rawValue` is the API field name.
/// (The legacy fields googleSafeBrowsing, idnHomographs, typosquatting and dga always read false and
/// ignore writes, so they are deliberately not offered.)
enum SecurityToggle: String, CaseIterable, Identifiable, Sendable {
    case threatIntelligenceFeeds
    case aiThreatDetection
    case cryptojacking
    case dnsRebinding
    case nrd
    case newlyActiveDomains
    case algorithmicallyGeneratedDomains
    case ddns
    case freeHostingDomains
    case tunnelingEndpoints
    case dataDropServices
    case residentialHosting
    case untrustedCertificates
    case dnsPayloadDelivery
    case decentralizedWebGateways
    case highRiskTlds
    case parking

    var id: String { rawValue }

    var title: String {
        switch self {
        case .threatIntelligenceFeeds: "Threat Intelligence Feeds"
        case .aiThreatDetection: "AI-Driven Threat Detection"
        case .cryptojacking: "Cryptojacking Protection"
        case .dnsRebinding: "DNS Rebinding Protection"
        case .nrd: "Newly Registered Domains"
        case .newlyActiveDomains: "Newly Active Domains"
        case .algorithmicallyGeneratedDomains: "Algorithmically Generated Domains"
        case .ddns: "Dynamic DNS Hostnames"
        case .freeHostingDomains: "Free Hosting Domains"
        case .tunnelingEndpoints: "Tunneling Endpoints"
        case .dataDropServices: "Data Drop Services"
        case .residentialHosting: "Residential Hosting"
        case .untrustedCertificates: "Untrusted Certificates"
        case .dnsPayloadDelivery: "DNS Payload Delivery"
        case .decentralizedWebGateways: "Decentralized Web Gateways"
        case .highRiskTlds: "High-Risk TLDs"
        case .parking: "Parked Domains"
        }
    }

    var note: String {
        switch self {
        case .threatIntelligenceFeeds: "Blocks domains from threat feeds"
        case .aiThreatDetection: "Detects threats, look-alikes and typosquatting"
        case .cryptojacking: "Blocks hidden cryptocurrency miners"
        case .dnsRebinding: "Stops answers pointing into your local network"
        case .nrd: "Blocks recently registered domains"
        case .newlyActiveDomains: "Blocks new or rarely accessed domains"
        case .algorithmicallyGeneratedDomains: "Blocks machine-generated domains"
        case .ddns: "Blocks dynamic DNS hostnames"
        case .freeHostingDomains: "Blocks free hosting subdomains"
        case .tunnelingEndpoints: "Blocks public tunneling endpoints"
        case .dataDropServices: "Blocks data sharing and collection services"
        case .residentialHosting: "Blocks domains on residential connections"
        case .untrustedCertificates: "Blocks untrusted certificate authorities"
        case .dnsPayloadDelivery: "Blocks payload delivery through DNS"
        case .decentralizedWebGateways: "Blocks public decentralized web gateways"
        case .highRiskTlds: "Blocks automatically selected risky TLDs"
        case .parking: "Blocks parked domains"
        }
    }
}
