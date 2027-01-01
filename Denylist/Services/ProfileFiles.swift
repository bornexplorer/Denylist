import Foundation

/// Where per-profile local data lives. Groups and the Trash belong to one NextDNS profile, so each
/// profile gets its own file (`Groups-<id>.plist`); otherwise switching profiles would mix or prune them.
enum ProfileFiles {
    static var directory: URL {
        SettingsStore.defaultFileURL.deletingLastPathComponent()
    }

    /// `Groups-<profileID>.plist`. With no profile yet, falls back to the legacy unsuffixed name.
    static func url(_ base: String, profileID: String, in directory: URL = ProfileFiles.directory) -> URL {
        // Profile ids are short alphanumerics; strip anything else so the id can never alter the path.
        let safe = profileID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let name = safe.isEmpty ? "\(base).plist" : "\(base)-\(safe).plist"
        return directory.appending(path: name)
    }

    /// One-time migration: before multi-profile support the files had no profile suffix. They belonged to the
    /// profile that was configured then, so hand them to the first profile that asks for them.
    static func migrateLegacy(_ base: String, to profileID: String, in directory: URL = ProfileFiles.directory) {
        let target = url(base, profileID: profileID, in: directory)
        let legacy = directory.appending(path: "\(base).plist")
        let manager = FileManager.default
        guard target != legacy,
              manager.fileExists(atPath: legacy.path),
              !manager.fileExists(atPath: target.path) else { return }
        try? manager.moveItem(at: legacy, to: target)
    }
}
