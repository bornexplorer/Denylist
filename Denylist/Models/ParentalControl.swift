import Foundation

/// The on/off options in NextDNS's `/parentalControl` section. `rawValue` is the API field name.
enum ParentalToggle: String, CaseIterable, Identifiable, Sendable {
    case safeSearch
    case youtubeRestrictedMode
    case blockBypass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .safeSearch: "SafeSearch"
        case .youtubeRestrictedMode: "YouTube Restricted Mode"
        case .blockBypass: "Block Bypass Methods"
        }
    }

    var note: String {
        switch self {
        case .safeSearch: "Filters explicit results in search engines"
        case .youtubeRestrictedMode: "Hides mature videos on YouTube"
        case .blockBypass: "Blocks known ways around DNS filters"
        }
    }
}

/// Which parental control collection an entry belongs to; `rawValue` is the API path component.
enum ParentalKind: String, Sendable {
    case services, categories
}

/// A blocked service or category. `recreation` means "don't block during recreation time".
struct ParentalEntry: Identifiable, Hashable, Sendable {
    let id: String
    var active: Bool
    var recreation: Bool
}

/// An item the app knows by name. The API doesn't list available services or categories, so the
/// app bundles well-known ones; anything else enabled on the profile is shown by its raw id.
struct ParentalInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

enum ParentalCatalog {
    static let categories: [ParentalInfo] = [
        ParentalInfo(id: "porn", name: "Pornography"),
        ParentalInfo(id: "gambling", name: "Gambling"),
        ParentalInfo(id: "dating", name: "Dating"),
        ParentalInfo(id: "piracy", name: "Piracy"),
        ParentalInfo(id: "social-networks", name: "Social Media"),
        ParentalInfo(id: "video-streaming", name: "Video Streaming"),
    ]

    /// Every service NextDNS offers, most popular first (the Add list uses the same order). The ids are the
    /// app's best reading of the names (the API publishes no list); a service NextDNS rejects is reported
    /// when someone tries to add it.
    static let services: [ParentalInfo] = [
        ParentalInfo(id: "youtube", name: "YouTube"),
        ParentalInfo(id: "whatsapp", name: "WhatsApp"),
        ParentalInfo(id: "facebook", name: "Facebook"),
        ParentalInfo(id: "instagram", name: "Instagram"),
        ParentalInfo(id: "tiktok", name: "TikTok"),
        ParentalInfo(id: "netflix", name: "Netflix"),
        ParentalInfo(id: "spotify", name: "Spotify"),
        ParentalInfo(id: "snapchat", name: "Snapchat"),
        ParentalInfo(id: "amazon", name: "Amazon"),
        ParentalInfo(id: "chatgpt", name: "ChatGPT"),
        ParentalInfo(id: "discord", name: "Discord"),
        ParentalInfo(id: "telegram", name: "Telegram"),
        ParentalInfo(id: "reddit", name: "Reddit"),
        ParentalInfo(id: "twitch", name: "Twitch"),
        ParentalInfo(id: "roblox", name: "Roblox"),
        ParentalInfo(id: "pinterest", name: "Pinterest"),
        ParentalInfo(id: "messenger", name: "Messenger"),
        ParentalInfo(id: "minecraft", name: "Minecraft"),
        ParentalInfo(id: "fortnite", name: "Fortnite"),
        ParentalInfo(id: "steam", name: "Steam"),
        ParentalInfo(id: "zoom", name: "Zoom"),
        ParentalInfo(id: "disneyplus", name: "Disney+"),
        ParentalInfo(id: "primevideo", name: "Prime Video"),
        ParentalInfo(id: "xbox", name: "Xbox"),
        ParentalInfo(id: "playstation-network", name: "PlayStation Network"),
        ParentalInfo(id: "hulu", name: "Hulu"),
        ParentalInfo(id: "hbomax", name: "HBO Max"),
        ParentalInfo(id: "tinder", name: "Tinder"),
        ParentalInfo(id: "signal", name: "Signal"),
        ParentalInfo(id: "skype", name: "Skype"),
        ParentalInfo(id: "vimeo", name: "Vimeo"),
        ParentalInfo(id: "google-chat", name: "Google Chat"),
        ParentalInfo(id: "ebay", name: "eBay"),
        ParentalInfo(id: "tumblr", name: "Tumblr"),
        ParentalInfo(id: "imgur", name: "Imgur"),
        ParentalInfo(id: "mastodon", name: "Mastodon"),
        ParentalInfo(id: "bereal", name: "BeReal"),
        ParentalInfo(id: "9gag", name: "9GAG"),
        ParentalInfo(id: "dailymotion", name: "Dailymotion"),
        ParentalInfo(id: "leagueoflegends", name: "League of Legends"),
        ParentalInfo(id: "blizzard", name: "Blizzard"),
        ParentalInfo(id: "vk", name: "VK"),
    ]

    /// How many services the Block tab's grid starts with: the 24 most popular, so that together with the Add
    /// tile the grid is five rows of five.
    static let defaultServiceCount = 24

    /// The services on the grid from the start.
    static let defaultServices: [ParentalInfo] = Array(services.prefix(defaultServiceCount))

    static func catalog(for kind: ParentalKind) -> [ParentalInfo] {
        kind == .services ? services : categories
    }

    static func info(for id: String, kind: ParentalKind) -> ParentalInfo {
        catalog(for: kind).first { $0.id == id } ?? ParentalInfo(id: id, name: id)
    }
}

/// One day's recreation window, in minutes after midnight. `end` of 1440 means midnight at day's end.
struct RecreationWindow: Hashable, Sendable {
    var start: Int
    var end: Int

    static let `default` = RecreationWindow(start: 15 * 60, end: 18 * 60)

    /// "HH:MM:00" as the API wants it; midnight at the end of the day is "00:00:00".
    static func apiString(minutes: Int) -> String {
        let value = minutes >= 1440 ? 0 : minutes
        return String(format: "%02d:%02d:00", value / 60, value % 60)
    }

    /// Parses "HH:MM:SS"; `isEnd` turns "00:00:00" into the end of the day.
    static func minutes(fromAPI text: String, isEnd: Bool) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count >= 2, let hours = Int(parts[0]), let mins = Int(parts[1]) else { return nil }
        let total = hours * 60 + mins
        return (isEnd && total == 0) ? 1440 : total
    }

    /// 24h label, "09:00", locale-neutral and short.
    static func label(minutes: Int) -> String {
        let value = minutes >= 1440 ? 0 : minutes
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    /// 12h label, "9:00 AM". `compact` drops ":00" on the hour ("9 AM"), for tight spaces.
    static func label12(minutes: Int, compact: Bool = false) -> String {
        let value = (minutes >= 1440 ? 0 : minutes)
        let hour24 = value / 60
        let minute = value % 60
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        let suffix = hour24 < 12 ? "AM" : "PM"
        if compact && minute == 0 { return "\(hour12) \(suffix)" }
        return String(format: "%d:%02d %@", hour12, minute, suffix)
    }
}

enum Weekday: String, CaseIterable, Identifiable, Sendable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
