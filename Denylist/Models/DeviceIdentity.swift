import Darwin
import Foundation

/// What this Mac calls itself, used to spot it in NextDNS's device list.
///
/// NextDNS only reports the name a device registered with (usually the computer name) and the local IP
/// it queried from, so this is a best-effort match: by name first, then by local IP.
struct DeviceIdentity: Sendable {
    /// Names compared after `normalize`.
    let names: Set<String>
    let addresses: Set<String>

    init(names: [String], addresses: [String]) {
        self.names = Set(names.map(Self.normalize).filter { !$0.isEmpty })
        self.addresses = Set(addresses)
    }

    /// This Mac's computer name, hostname and local IPv4 addresses.
    static var current: DeviceIdentity {
        DeviceIdentity(names: [Host.current().localizedName, hostName()].compactMap { $0 },
                       addresses: localIPv4Addresses())
    }

    /// A computer name and its hostname form (apostrophes vs hyphens, ".local") must compare equal: lowercase, drop a ".local"
    /// suffix and keep only letters and digits.
    static func normalize(_ name: String) -> String {
        var value = name.lowercased()
        if value.hasSuffix(".local") { value.removeLast(".local".count) }
        return String(value.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The id of the device in `devices` that is this Mac, if any. A name match wins; the local IP is
    /// only a fallback, because the same private address can exist on several networks.
    func match(in devices: [DeviceActivity]) -> String? {
        let known = devices.filter { !$0.isUnidentified }
        if let byName = known.first(where: { device in
            device.name.map { names.contains(Self.normalize($0)) } ?? false
        }) {
            return byName.id
        }
        return known.first { device in
            device.localIP.map { addresses.contains($0) } ?? false
        }?.id
    }

    // MARK: System lookups

    private static func hostName() -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func localIPv4Addresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var result: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET),
                  interface.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                result.append(String(cString: host))
            }
        }
        return result
    }
}
