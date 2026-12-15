import AppKit
import SQLite3

/// Timeglade was called Pairclock before its first release (2026-12). The first launch brings the history, project
/// rules, icons and settings over. It copies: the old folder is left as it was.
enum LegacyImport {
    static let oldBundleIDs = ["com.chelonelabs.pairclock", "local.pairclock.app"]
    static var oldDataDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pairclock")
    }

    /// Returns false only when there is a history to bring over and that failed.
    @MainActor static func run() -> Bool {
        importSettings()
        // With its own data folder set (self-tests), the app never touches the real one.
        guard ProcessInfo.processInfo.environment["TIMEGLADE_DATA_DIR"] == nil,
              needsImport(from: oldDataDir, to: AppPaths.dataDir) else { return true }
        quitOldApp()
        let ok = copyData(from: oldDataDir, to: AppPaths.dataDir)
        if ok { Log.app.notice("Brought the history over from Pairclock") }
        else { Log.app.error("Could not bring the history over from Pairclock") }
        return ok
    }

    static func needsImport(from old: URL, to new: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: old.appendingPathComponent("pairclock.db").path)
            && !fm.fileExists(atPath: new.appendingPathComponent("timeglade.db").path)
    }

    /// The database gets its final name last, so an interrupted copy starts over on the next launch.
    static func copyData(from old: URL, to new: URL) -> Bool {
        let fm = FileManager.default
        let copy = new.appendingPathComponent("importing.db")
        do {
            try fm.createDirectory(at: new, withIntermediateDirectories: true)
            for name in ["config.json", "icons"] {
                let from = old.appendingPathComponent(name), to = new.appendingPathComponent(name)
                guard fm.fileExists(atPath: from.path) else { continue }
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                try fm.copyItem(at: from, to: to)
            }
            if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
            // VACUUM INTO includes what is still in the write-ahead log, which copying the file would miss.
            guard let source = Database(path: old.appendingPathComponent("pairclock.db").path),
                  source.exec("VACUUM INTO ?", [.text(copy.path)]), isComplete(copy, comparedTo: source) else {
                try? fm.removeItem(at: copy)
                return false
            }
            try fm.moveItem(at: copy, to: new.appendingPathComponent("timeglade.db"))
            return true
        } catch {
            Log.app.error("Import: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func isComplete(_ copy: URL, comparedTo source: Database) -> Bool {
        guard let db = Database(path: copy.path),
              db.query("PRAGMA integrity_check", [], { String(cString: sqlite3_column_text($0, 0)) }) == ["ok"] else { return false }
        let count = "SELECT (SELECT COUNT(*) FROM ticks), (SELECT COUNT(*) FROM usage)"
        let rows: (Database) -> [[Int64]] = { $0.query(count) { [sqlite3_column_int64($0, 0), sqlite3_column_int64($0, 1)] } }
        let copied = rows(db), original = rows(source)
        return !copied.isEmpty && copied == original
    }

    /// Two trackers running side by side would count the same time twice.
    @MainActor private static func quitOldApp() {
        for app in oldBundleIDs.flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0) }) {
            let pid = app.processIdentifier
            app.terminate()
            for _ in 0..<50 where kill(pid, 0) == 0 { usleep(100_000) }
        }
    }

    /// Setup is not marked as done: macOS sees a new app, so window titles and launch at login have to be allowed again.
    @MainActor private static func importSettings() {
        let defaults = UserDefaults.standard
        let marker = "importedFromPairclock"
        guard !defaults.bool(forKey: marker) else { return }
        for old in oldBundleIDs.compactMap({ defaults.persistentDomain(forName: $0) }) {
            for (key, value) in old where key != SetupModel.completedKey {
                let name = key.replacingOccurrences(of: "PairclockWindow", with: "TimegladeWindow")
                if defaults.object(forKey: name) == nil { defaults.set(value, forKey: name) }
            }
        }
        defaults.set(true, forKey: marker)
    }
}
