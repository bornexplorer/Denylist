import Foundation

/// How a service or category tile looks in the Block tab.
///
/// Logos are optional: put an image set named `service-<id>` (for example `service-instagram`) into
/// Assets.xcassets and the tile uses it. Until then the tile shows a colored monogram or symbol.
struct ServiceStyle: Hashable, Sendable {
    /// Name of the optional logo image set; `nil` for categories, which use `symbol`.
    let assetName: String?
    /// Tile color as "RRGGBB".
    let colorHex: String
    /// One or two letters shown when there is no logo and no symbol.
    let monogram: String
    /// SF Symbol shown instead of the monogram (used by categories).
    let symbol: String?

    static func assetName(for id: String) -> String { "service-\(id)" }

    /// True when the tile color is light enough that white text would be hard to read.
    var prefersDarkText: Bool {
        let cleaned = colorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return false }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        // Rec. 709 relative luminance (approximate, without gamma): enough to pick black or white.
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.6
    }

    private static let neutralHex = "8E8E93"

    /// Styles for the bundled services, keyed by NextDNS service id.
    private static let services: [String: ServiceStyle] = [
        "tiktok": service("tiktok", "111111", "Tk"),
        "instagram": service("instagram", "D6249F", "Ig"),
        "tinder": service("tinder", "FE3C72", "Ti"),
        "snapchat": service("snapchat", "F2C500", "Sc"),
        "facebook": service("facebook", "1877F2", "f"),
        "reddit": service("reddit", "FF4500", "Re"),
        "youtube": service("youtube", "FF0033", "Yt"),
        "telegram": service("telegram", "27A7E7", "Tg"),
        "roblox": service("roblox", "E2231A", "Rb"),
        "twitch": service("twitch", "9146FF", "Tw"),
        "tumblr": service("tumblr", "35465C", "t"),
        "discord": service("discord", "5865F2", "Di"),
        "vk": service("vk", "0077FF", "VK"),
        "9gag": service("9gag", "1B1B1B", "9G"),
        "fortnite": service("fortnite", "7D3CFF", "Fn"),
        "dailymotion": service("dailymotion", "0066DC", "D"),
        "leagueoflegends": service("leagueoflegends", "C89B3C", "L"),
        "minecraft": service("minecraft", "5B8C2A", "Mc"),
        "pinterest": service("pinterest", "E60023", "Pi"),
        "bereal": service("bereal", "111111", "B"),
        "messenger": service("messenger", "0A7CFF", "Ms"),
        "vimeo": service("vimeo", "1AB7EA", "Vm"),
        "netflix": service("netflix", "E50914", "N"),
        "mastodon": service("mastodon", "6364FF", "Ma"),
        "xbox": service("xbox", "107C10", "Xb"),
        "imgur": service("imgur", "1BB76E", "Im"),
        "steam": service("steam", "1B2838", "St"),
        "blizzard": service("blizzard", "148EFF", "B"),
        "hulu": service("hulu", "1CE783", "Hu"),
        "playstation-network": service("playstation-network", "003791", "PS"),
        "primevideo": service("primevideo", "00A8E1", "Pv"),
        "skype": service("skype", "00AFF0", "Sk"),
        "hbomax": service("hbomax", "5822B4", "HBO"),
        "disneyplus": service("disneyplus", "113CCF", "D+"),
        "signal": service("signal", "3A76F0", "Sg"),
        "ebay": service("ebay", "E53238", "eB"),
        "google-chat": service("google-chat", "00AC47", "GC"),
        "spotify": service("spotify", "1DB954", "Sp"),
        "whatsapp": service("whatsapp", "25D366", "Wa"),
        "amazon": service("amazon", "FF9900", "Az"),
        "chatgpt": service("chatgpt", "10A37F", "GPT"),
        "zoom": service("zoom", "2D8CFF", "Zm"),
    ]

    /// One color for every category tile, so they read as a set.
    static let categoryColorHex = "5E6AD2"

    /// Styles for the bundled categories, keyed by NextDNS category id.
    private static let categories: [String: ServiceStyle] = [
        "porn": category("eye.slash"),
        "gambling": category("dice"),
        "dating": category("heart"),
        "piracy": category("arrow.down.circle"),
        "social-networks": category("person.2"),
        "video-streaming": category("play.rectangle"),
    ]

    private static func service(_ id: String, _ hex: String, _ monogram: String) -> ServiceStyle {
        ServiceStyle(assetName: assetName(for: id), colorHex: hex, monogram: monogram, symbol: nil)
    }

    private static func category(_ symbol: String) -> ServiceStyle {
        ServiceStyle(assetName: nil, colorHex: categoryColorHex, monogram: "", symbol: symbol)
    }

    /// The style for an item. Ids the app doesn't know (custom services, newer categories) get a
    /// neutral tile with the first letters of the id.
    static func style(for id: String, kind: ParentalKind) -> ServiceStyle {
        let known = kind == .services ? services[id] : categories[id]
        if let known { return known }
        let letters = id.filter(\.isLetter).prefix(2)
        let monogram = letters.isEmpty ? "?" : letters.prefix(1).uppercased() + letters.dropFirst().lowercased()
        return ServiceStyle(assetName: kind == .services ? assetName(for: id) : nil,
                            colorHex: kind == .services ? neutralHex : categoryColorHex,
                            monogram: monogram,
                            symbol: kind == .categories ? "square.grid.2x2" : nil)
    }
}
