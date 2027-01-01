import Foundation

enum NextDNSError: LocalizedError {
    case missingCredentials
    case invalidDomain
    case unauthorized
    case notFound
    case duplicate
    case api(String)
    case http(Int)
    case network(Error)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .missingCredentials: return "Add your profile ID and API key in Settings."
        case .invalidDomain: return "That doesn’t look like a valid domain."
        case .unauthorized: return "NextDNS rejected the API key."
        case .notFound: return "Profile or entry not found. Check your profile ID."
        case .duplicate: return "That domain is already in this list."
        case .api(let message): return message
        case .http(let code): return "NextDNS returned an unexpected response (HTTP \(code))."
        case .network(let error): return error.localizedDescription
        case .decoding: return "Couldn’t read the response from NextDNS."
        }
    }
}

extension NextDNSError {
    /// True when a request failed because NextDNS couldn't be reached at all (no internet, connection lost,
    /// timeout, DNS failure). The app shows a small "Offline" banner for these, not an error message.
    static func isOffline(_ error: Error) -> Bool {
        guard case .network(let underlying)? = error as? NextDNSError,
              let code = (underlying as? URLError)?.code else { return false }
        switch code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
             .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
            return true
        default:
            return false
        }
    }
}

/// Thin async client for the NextDNS denylist API.
/// Docs: https://docs.nextdns.io/api-reference/profiles/domain-lists
struct NextDNSClient: Sendable {
    let profileID: String
    let apiKey: String
    var session: URLSession = NextDNSClient.privateSession
    var baseURL = URL(string: "https://api.nextdns.io")!
    /// Optional sink for the in-app activity log.
    var log: (@Sendable (LogLevel, String) -> Void)?

    /// Ephemeral session: no disk cache, cookies or credential storage, so nothing about
    /// the user's denylist or API key is ever written to disk by the networking layer.
    nonisolated static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    // MARK: Public API

    /// The two domain lists share one API shape; only the path differs.
    enum DomainList: String, Sendable {
        case denylist, allowlist
    }

    func fetchDenylist() async throws -> [DenylistEntry] {
        try await fetchEntries(in: .denylist)
    }

    func add(domain: String, active: Bool = true) async throws {
        try await add(domain: domain, active: active, to: .denylist)
    }

    func setActive(_ active: Bool, for domain: String) async throws {
        try await setActive(active, for: domain, in: .denylist)
    }

    func delete(domain: String) async throws {
        try await delete(domain: domain, from: .denylist)
    }

    // MARK: Allowlist (and shared list plumbing)

    func fetchAllowlist() async throws -> [DenylistEntry] {
        try await fetchEntries(in: .allowlist)
    }

    func fetchEntries(in list: DomainList) async throws -> [DenylistEntry] {
        let data = try await send(request(path: list.rawValue, method: "GET"))
        do {
            return try JSONDecoder().decode(DenylistResponse.self, from: data).data
        } catch {
            throw NextDNSError.decoding(error)
        }
    }

    func add(domain: String, active: Bool = true, to list: DomainList) async throws {
        let id = try Self.normalize(domain)
        let body = try JSONEncoder().encode(DenylistEntry(id: id, active: active))
        _ = try await send(request(path: list.rawValue, method: "POST", body: body))
    }

    func setActive(_ active: Bool, for domain: String, in list: DomainList) async throws {
        let body = try JSONEncoder().encode(["active": active])
        _ = try await send(request(path: "\(list.rawValue)/\(domain)", method: "PATCH", body: body))
    }

    func delete(domain: String, from list: DomainList) async throws {
        _ = try await send(request(path: "\(list.rawValue)/\(domain)", method: "DELETE"))
    }

    // MARK: Privacy (native trackers and options)

    /// The privacy options: on/off switches by API key, and the enabled native tracker ids.
    func fetchPrivacy() async throws -> (flags: [String: Bool], natives: [String]) {
        let section = try await fetchSection("privacy", listKey: "natives")
        return (section.flags, section.ids)
    }

    func setPrivacy(_ key: String, enabled: Bool) async throws {
        let body = try JSONEncoder().encode([key: enabled])
        _ = try await send(request(path: "privacy", method: "PATCH", body: body))
    }

    func addNative(_ id: String) async throws {
        let id = try Self.validNativeID(id)
        let body = try JSONEncoder().encode(["id": id])
        _ = try await send(request(path: "privacy/natives", method: "POST", body: body))
    }

    func removeNative(_ id: String) async throws {
        let id = try Self.validNativeID(id)
        _ = try await send(request(path: "privacy/natives/\(id)", method: "DELETE"))
    }

    /// Native tracker ids are short slugs like "apple". Anything else is rejected before it can
    /// end up in a URL path.
    static func validNativeID(_ input: String) throws -> String {
        let id = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !id.isEmpty, id.unicodeScalars.allSatisfy(allowed.contains) else {
            throw NextDNSError.api("That doesn’t look like a valid tracker ID.")
        }
        return id
    }

    /// Reads a settings section whose response is `{"data": {"someFlag": true, "<listKey>": [{"id": …}]}}`.
    private func fetchSection(_ path: String, listKey: String) async throws -> (flags: [String: Bool], ids: [String]) {
        let data = try await send(request(path: path, method: "GET"))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settings = object["data"] as? [String: Any] else {
            throw NextDNSError.decoding(URLError(.cannotParseResponse))
        }
        var flags: [String: Bool] = [:]
        for (key, value) in settings { if let flag = value as? Bool { flags[key] = flag } }
        let ids = (settings[listKey] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
        return (flags, ids)
    }

    // MARK: Parental control

    struct ParentalSettings: Sendable {
        var flags: [String: Bool] = [:]
        var services: [ParentalEntry] = []
        var categories: [ParentalEntry] = []
        var timezone: String?
        var times: [String: RecreationWindow] = [:]
    }

    func fetchParental() async throws -> ParentalSettings {
        let data = try await send(request(path: "parentalControl", method: "GET"))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let section = object["data"] as? [String: Any] else {
            throw NextDNSError.decoding(URLError(.cannotParseResponse))
        }
        var result = ParentalSettings()
        for (key, value) in section { if let flag = value as? Bool { result.flags[key] = flag } }
        func entries(_ key: String) -> [ParentalEntry] {
            (section[key] as? [[String: Any]])?.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                return ParentalEntry(id: id,
                                     active: item["active"] as? Bool ?? true,
                                     recreation: item["recreation"] as? Bool ?? false)
            } ?? []
        }
        result.services = entries("services")
        result.categories = entries("categories")
        if let recreation = section["recreation"] as? [String: Any] {
            result.timezone = recreation["timezone"] as? String
            if let times = recreation["times"] as? [String: [String: Any]] {
                for (day, window) in times {
                    if let start = (window["start"] as? String).flatMap({ RecreationWindow.minutes(fromAPI: $0, isEnd: false) }),
                       let end = (window["end"] as? String).flatMap({ RecreationWindow.minutes(fromAPI: $0, isEnd: true) }) {
                        result.times[day] = RecreationWindow(start: start, end: end)
                    }
                }
            }
        }
        return result
    }

    func setParental(_ key: String, enabled: Bool) async throws {
        let body = try JSONEncoder().encode([key: enabled])
        _ = try await send(request(path: "parentalControl", method: "PATCH", body: body))
    }

    func addParental(_ kind: ParentalKind, id: String) async throws {
        let id = try Self.validParentalID(id)
        let body = try JSONEncoder().encode(ParentalBody(id: id, active: true, recreation: false))
        _ = try await send(request(path: "parentalControl/\(kind.rawValue)", method: "POST", body: body))
    }

    /// The API applies defaults to omitted fields, so both booleans are always sent.
    func updateParental(_ kind: ParentalKind, id: String, active: Bool, recreation: Bool) async throws {
        let id = try Self.validParentalID(id)
        let body = try JSONEncoder().encode(["active": active, "recreation": recreation])
        _ = try await send(request(path: "parentalControl/\(kind.rawValue)/\(id)", method: "PATCH", body: body))
    }

    func removeParental(_ kind: ParentalKind, id: String) async throws {
        let id = try Self.validParentalID(id)
        _ = try await send(request(path: "parentalControl/\(kind.rawValue)/\(id)", method: "DELETE"))
    }

    /// Replaces the recreation schedule. Days left out are removed; an empty `times` clears it
    /// (and resets the recreation flag on every service and category).
    func setRecreation(timezone: String, times: [String: RecreationWindow]) async throws {
        var days: [String: [String: String]] = [:]
        for (day, window) in times {
            days[day] = ["start": RecreationWindow.apiString(minutes: window.start),
                         "end": RecreationWindow.apiString(minutes: window.end)]
        }
        let body = try JSONEncoder().encode(["recreation": RecreationBody(timezone: timezone, times: days)])
        _ = try await send(request(path: "parentalControl", method: "PATCH", body: body))
    }

    private struct ParentalBody: Encodable {
        let id: String
        let active: Bool
        let recreation: Bool
    }

    private struct RecreationBody: Encodable {
        let timezone: String
        let times: [String: [String: String]]
    }

    /// Service and category ids are short slugs. Anything else is rejected before it can end up in a URL path.
    static func validParentalID(_ input: String) throws -> String {
        let id = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard !id.isEmpty, id.unicodeScalars.allSatisfy(allowed.contains) else {
            throw NextDNSError.api("That doesn’t look like a valid service or category ID.")
        }
        return id
    }

    // MARK: Security

    /// All security settings: the on/off switches by API key, and the blocked TLDs.
    func fetchSecurity() async throws -> (flags: [String: Bool], tlds: [String]) {
        let section = try await fetchSection("security", listKey: "tlds")
        return (section.flags, section.ids)
    }

    func setSecurity(_ key: String, enabled: Bool) async throws {
        let body = try JSONEncoder().encode([key: enabled])
        _ = try await send(request(path: "security", method: "PATCH", body: body))
    }

    func addTLD(_ tld: String) async throws {
        let tld = try Self.normalizeTLD(tld)
        let body = try JSONEncoder().encode(["id": tld])
        _ = try await send(request(path: "security/tlds", method: "POST", body: body))
    }

    func removeTLD(_ tld: String) async throws {
        let tld = try Self.normalizeTLD(tld)
        _ = try await send(request(path: "security/tlds/\(tld)", method: "DELETE"))
    }

    /// "  .ZIP " becomes "zip". Only letters, digits and "-" are allowed.
    static func normalizeTLD(_ input: String) throws -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasPrefix(".") { value.removeFirst() }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !value.isEmpty, value.unicodeScalars.allSatisfy(allowed.contains) else {
            throw NextDNSError.api("That doesn’t look like a valid TLD, such as zip.")
        }
        return value
    }

    // MARK: Profiles

    /// Every profile the API key can see (owned, or shared and accepted). Needs only the API key, so it
    /// works before a profile id has been chosen.
    func fetchProfiles() async throws -> [NextDNSProfile] {
        guard !apiKey.isEmpty else { throw NextDNSError.missingCredentials }
        var request = URLRequest(url: baseURL.appendingPathComponent("profiles"))
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        let data = try await send(request)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]] else {
            throw NextDNSError.decoding(URLError(.cannotParseResponse))
        }
        return items.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return NextDNSProfile(id: id, name: item["name"] as? String, role: item["role"] as? String)
        }
    }

    /// Creates a new, empty profile with this name (`POST /profiles`) and returns its id, or `nil` if NextDNS
    /// didn't say. Needs only the API key.
    func createProfile(name: String) async throws -> String? {
        guard !apiKey.isEmpty else { throw NextDNSError.missingCredentials }
        var request = URLRequest(url: baseURL.appendingPathComponent("profiles"))
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": name])
        let data = try await send(request)
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (object?["data"] as? [String: Any])?["id"] as? String
    }

    /// Permanently deletes a profile (`DELETE /profiles/{id}`), with everything in it. NextDNS can't undo this.
    func deleteProfile(id: String) async throws {
        guard !apiKey.isEmpty else { throw NextDNSError.missingCredentials }
        var request = URLRequest(url: baseURL.appendingPathComponent("profiles").appendingPathComponent(id))
        request.httpMethod = "DELETE"
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        _ = try await send(request)
    }

    // MARK: Devices

    /// Devices that used this profile during `range` (NextDNS relative time such as "-1d"). NextDNS has no
    /// device registry: the list is derived from recent activity.
    func fetchDevices(range: String, pageSize: Int = 100) async throws -> [DeviceActivity] {
        var devices: [DeviceActivity] = []
        var cursor: String?
        for _ in 0..<10 { // safety cap: 10 pages
            var query = [URLQueryItem(name: "from", value: range),
                         URLQueryItem(name: "limit", value: String(pageSize))]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let data = try await send(try request(path: "analytics/devices", method: "GET", query: query))
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = object["data"] as? [[String: Any]] else {
                throw NextDNSError.decoding(URLError(.cannotParseResponse))
            }
            for row in rows {
                guard let id = row["id"] as? String else { continue }
                devices.append(DeviceActivity(id: id,
                                              name: row["name"] as? String,
                                              model: row["model"] as? String,
                                              localIP: row["localIp"] as? String,
                                              queries: (row["queries"] as? NSNumber)?.intValue ?? 0))
            }
            let pagination = (object["meta"] as? [String: Any])?["pagination"] as? [String: Any]
            guard let next = pagination?["cursor"] as? String, !next.isEmpty else { break }
            cursor = next
        }
        return await withBlockedCounts(devices, range: range)
    }

    /// Blocked queries for one device (or the whole profile when `device` is nil), from the status analytics.
    func fetchBlockedQueries(range: String, device: String? = nil) async throws -> Int {
        var query = [URLQueryItem(name: "from", value: range)]
        if let device { query.append(URLQueryItem(name: "device", value: device)) }
        let data = try await send(try request(path: "analytics/status", method: "GET", query: query))
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["data"] as? [[String: Any]] else {
            throw NextDNSError.decoding(URLError(.cannotParseResponse))
        }
        return rows.filter { $0["status"] as? String == "blocked" }
            .reduce(0) { $0 + ((($1["queries"]) as? NSNumber)?.intValue ?? 0) }
    }

    /// Fills in each device's blocked count, one request per device. A device whose count can't be loaded
    /// keeps `nil` instead of failing the whole list.
    private func withBlockedCounts(_ devices: [DeviceActivity], range: String) async -> [DeviceActivity] {
        await withTaskGroup(of: (Int, Int?).self) { group in
            for (index, device) in devices.enumerated() {
                group.addTask { (index, try? await self.fetchBlockedQueries(range: range, device: device.id)) }
            }
            var result = devices
            for await (index, blocked) in group { result[index].blocked = blocked }
            return result
        }
    }

    // MARK: Domain normalisation

    /// Trims, lowercases and strips scheme/path/port so "https://Example.com/x" becomes "example.com".
    static func normalize(_ input: String) throws -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = value.range(of: "://") { value = String(value[range.upperBound...]) }
        if let slash = value.firstIndex(where: { "/?#".contains($0) }) { value = String(value[..<slash]) }
        if let colon = value.firstIndex(of: ":") { value = String(value[..<colon]) }
        while value.hasPrefix("*.") || value.hasPrefix(".") {
            value = String(value.drop(while: { $0 == "*" || $0 == "." }))
        }
        // Single labels are valid (e.g. TLDs like "zip"); require only safe hostname characters.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard !value.isEmpty,
              value.unicodeScalars.allSatisfy(allowed.contains),
              !value.hasSuffix("."), !value.contains("..") else {
            throw NextDNSError.invalidDomain
        }
        return value
    }

    // MARK: Plumbing

    private func request(path: String, method: String, body: Data? = nil,
                         query: [URLQueryItem] = []) throws -> URLRequest {
        guard !profileID.isEmpty, !apiKey.isEmpty else { throw NextDNSError.missingCredentials }
        let url = baseURL
            .appendingPathComponent("profiles")
            .appendingPathComponent(profileID)
            .appending(path: path)
        var request = URLRequest(url: url)
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
            if let withQuery = components.url { request.url = withQuery }
        }
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// "PATCH /profiles/•••/denylist/example.com": method and path with the profile ID masked.
    /// Headers (the API key) and bodies are never part of log output.
    private func logLabel(for request: URLRequest) -> String {
        let path = request.url?.path.replacingOccurrences(of: "/profiles/\(profileID)", with: "/profiles/•••") ?? ""
        return "\(request.httpMethod ?? "GET") \(path)"
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let label = logLabel(for: request)
        let started = ContinuousClock.now
        func elapsed() -> String {
            let parts = started.duration(to: .now).components
            return "\(Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)) ms"
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // A request cancelled because its owner went away (a view closed, a tab changed) is not a
            // failure worth showing. Callers treat CancellationError as "stop quietly".
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            log?(.error, "\(label) failed: \(error.localizedDescription)")
            throw NextDNSError.network(error)
        }
        guard let http = response as? HTTPURLResponse else { throw NextDNSError.http(-1) }
        let status = http.statusCode

        switch status {
        case 200...299:
            // NextDNS can answer 200 with an `errors` array (e.g. duplicate entries).
            if let apiError = Self.apiError(in: data) {
                log?(.warning, "\(label) → \(status), \(apiError.localizedDescription) (\(elapsed()))")
                throw apiError
            }
            log?(.info, "\(label) → \(status) (\(elapsed()))")
            return data
        case 401, 403:
            log?(.error, "\(label) → \(status) unauthorized (\(elapsed()))")
            throw NextDNSError.unauthorized
        case 404:
            log?(.warning, "\(label) → 404 not found (\(elapsed()))")
            throw NextDNSError.notFound
        default:
            log?(.error, "\(label) → \(status) (\(elapsed()))")
            throw Self.apiError(in: data) ?? NextDNSError.http(status)
        }
    }

    private struct ErrorEnvelope: Decodable {
        struct Item: Decodable { let code: String; let detail: String? }
        let errors: [Item]?
    }

    private static func apiError(in data: Data) -> NextDNSError? {
        guard let first = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.errors?.first else {
            return nil
        }
        return first.code == "duplicate" ? .duplicate : .api(first.detail ?? first.code)
    }
}
