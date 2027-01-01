import Foundation

enum DenylistOrder {
    /// Keeps the order NextDNS returned, but moves entries that aren't blocking to the bottom.
    /// The move is stable, so a re-enabled entry returns to its original place in the API order.
    /// `isActive` lets the caller delay an entry's move (e.g. until its switch animation finishes).
    static func activeFirst(_ entries: [DenylistEntry],
                            isActive: (DenylistEntry) -> Bool = { $0.active }) -> [DenylistEntry] {
        entries.filter(isActive) + entries.filter { !isActive($0) }
    }
}
