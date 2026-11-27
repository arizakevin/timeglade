import Foundation

enum AppPaths {
    /// Everything DevTime owns lives here. `DEVTIME_DATA_DIR` overrides it (used by the self-tests).
    static var dataDir: URL {
        if let o = ProcessInfo.processInfo.environment["DEVTIME_DATA_DIR"] { return URL(fileURLWithPath: o) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DevTime")
    }
    static var database: String { dataDir.appendingPathComponent("devtime.db").path }
    static var config: URL { dataDir.appendingPathComponent("config.json") }
    static var claudeLogs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }
}
