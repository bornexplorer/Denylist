import Testing
@testable import Denylist

struct OrderTests {
    private let entries = [
        DenylistEntry(id: "b.com", active: true),
        DenylistEntry(id: "a.com", active: false),
        DenylistEntry(id: "d.com", active: true),
        DenylistEntry(id: "c.com", active: false),
    ]

    @Test func keepsApiOrderAndMovesDisabledToBottom() {
        let ids = DenylistOrder.activeFirst(entries).map(\.id)
        #expect(ids == ["b.com", "d.com", "a.com", "c.com"])
    }

    @Test func reEnabledEntryReturnsToItsApiPosition() {
        var updated = entries
        updated[1].active = true // a.com enabled again
        let ids = DenylistOrder.activeFirst(updated).map(\.id)
        #expect(ids == ["b.com", "a.com", "d.com", "c.com"])
    }

    @Test func callerCanHoldAnEntryInItsOldPosition() {
        var updated = entries
        updated[2].active = false // d.com was just disabled
        let ids = DenylistOrder.activeFirst(updated) { $0.id == "d.com" ? true : $0.active }.map(\.id)
        #expect(ids == ["b.com", "d.com", "a.com", "c.com"])
    }
}
