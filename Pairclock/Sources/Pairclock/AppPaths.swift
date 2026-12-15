import Foundation

enum AppPaths {
    /// Everything Pairclock owns lives here. `PAIRCLOCK_DATA_DIR` overrides it (used by the self-tests).
    static var dataDir: URL {
        if let o = ProcessInfo.processInfo.environment["PAIRCLOCK_DATA_DIR"] { return URL(fileURLWithPath: o) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pairclock")
    }
    static var database: String { dataDir.appendingPathComponent("pairclock.db").path }
    static var config: URL { dataDir.appendingPathComponent("config.json") }
    static var claudeLogs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }

    /// Every place Claude Code keeps session logs: the default ~/.claude/projects, one folder per claude-profile
    /// and any extra folders from the config (claudeLogDirs). The app knows nothing about other Claude tooling.
    static func claudeLogRoots(extra: [String] = []) -> [URL] {
        let fm = FileManager.default
        var roots = [claudeLogs]
        for e in extra {
            let p = URL(fileURLWithPath: (e as NSString).expandingTildeInPath)
            if fm.fileExists(atPath: p.path), !roots.contains(p) { roots.append(p) }
        }
        return roots
    }
}
