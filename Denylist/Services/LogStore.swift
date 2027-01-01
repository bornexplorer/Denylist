import Foundation
import Observation

/// "1 domain", "2 domains": the count with the right singular or plural noun.
nonisolated func countText(_ count: Int, _ singular: String, plural: String? = nil) -> String {
    "\(count) \(count == 1 ? singular : (plural ?? singular + "s"))"
}

nonisolated enum LogLevel: String, Sendable {
    case info, warning, error
}

nonisolated struct LogEntry: Identifiable, Sendable {
    let id = UUID()
    let date = Date()
    let level: LogLevel
    let message: String
}

/// In-memory activity log for the current popover session. Never written to disk;
/// the AppDelegate clears it when the popover closes.
@MainActor
@Observable
final class LogStore {
    private(set) var entries: [LogEntry] = []

    /// Hard cap so a long-open popover can't grow without bound.
    private let limit = 500

    func add(_ level: LogLevel, _ message: String) {
        entries.append(LogEntry(level: level, message: message))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    func clear() {
        entries.removeAll()
    }
}
