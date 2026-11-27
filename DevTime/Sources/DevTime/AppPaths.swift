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

    /// Every place Claude Code keeps session logs: the default ~/.claude/projects, one folder per claude-profile
    /// (work, personal, ...: ~/.local/share/claude-profiles/<name>/projects) and any extra folders from the config.
    static func claudeLogRoots(extra: [String] = []) -> [URL] {
        let fm = FileManager.default
        var roots = [claudeLogs]
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]
            ?? (NSHomeDirectory() + "/.local/share")
        let profiles = data + "/claude-profiles"
        for name in ((try? fm.contentsOfDirectory(atPath: profiles)) ?? []).sorted() where !name.hasPrefix(".") {
            let p = URL(fileURLWithPath: profiles + "/" + name + "/projects")
            if fm.fileExists(atPath: p.path) { roots.append(p) }
        }
        for e in extra {
            let p = URL(fileURLWithPath: (e as NSString).expandingTildeInPath)
            if fm.fileExists(atPath: p.path), !roots.contains(p) { roots.append(p) }
        }
        return roots
    }
}
