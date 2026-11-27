import Foundation
import SQLite3

/// Small SQLite wrapper. The UI opens it read-only; the engine opens it read-write (WAL).
final class Database {
    private var handle: OpaquePointer?

    init?(path: String, readOnly: Bool = true) {
        if readOnly {
            guard FileManager.default.fileExists(atPath: path),
                  sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        } else {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true)
            guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { return nil }
            sqlite3_exec(handle, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;", nil, nil, nil)
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }

    enum Arg { case int(Int64), double(Double), text(String), null }

    private func bind(_ stmt: OpaquePointer, _ args: [Arg]) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .double(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, transient)
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
    }

    func query<T>(_ sql: String, _ args: [Arg] = [], _ map: (OpaquePointer) -> T) -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, args)
        var out: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(map(stmt)) }
        return out
    }

    @discardableResult
    func exec(_ sql: String, _ args: [Arg] = []) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, args)
        let r = sqlite3_step(stmt)
        return r == SQLITE_DONE || r == SQLITE_ROW
    }

    func transaction(_ body: () -> Void) {
        sqlite3_exec(handle, "BEGIN", nil, nil, nil)
        body()
        sqlite3_exec(handle, "COMMIT", nil, nil, nil)
    }

    /// Creates the tables if missing. Compatible with databases written by the old Python engine.
    func createSchema() {
        let statements = [
            "CREATE TABLE IF NOT EXISTS ticks (ts INTEGER PRIMARY KEY, project TEXT, mode TEXT, app TEXT, category TEXT, sent INTEGER DEFAULT 0)",
            "CREATE TABLE IF NOT EXISTS spans (session TEXT, start REAL, end REAL, project TEXT, sent_aw INTEGER DEFAULT 0, PRIMARY KEY (session, start))",
            "CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)",
            "CREATE TABLE IF NOT EXISTS samples (ts INTEGER PRIMARY KEY, app TEXT, title TEXT, url TEXT, idle REAL)",
            "CREATE TABLE IF NOT EXISTS prompts (ts REAL, project TEXT, session TEXT, PRIMARY KEY (ts, session))",
            """
            CREATE TABLE IF NOT EXISTS claude_files (path TEXT PRIMARY KEY, offset INTEGER, span_session TEXT,
                span_start REAL, span_end REAL, span_project TEXT)
            """,
            "CREATE TABLE IF NOT EXISTS profile_log (ts INTEGER PRIMARY KEY, profile TEXT)",
            "CREATE INDEX IF NOT EXISTS idx_spans_end ON spans (end)",
        ]
        for s in statements { exec(s) }
        // Newer columns on older databases.
        ensureColumn("ticks", "profile", "TEXT DEFAULT ''")
        // Which claude-profile (work, personal, ...) a Claude Code session ran under; "" = the default ~/.claude folder.
        ensureColumn("spans", "cprofile", "TEXT DEFAULT ''")
        ensureColumn("prompts", "cprofile", "TEXT DEFAULT ''")
        ensureColumn("samples", "mic", "INTEGER DEFAULT 0")
        ensureColumn("samples", "call", "TEXT DEFAULT ''")
        // The usage rollup gained a profile dimension: it is derived from samples, so rebuild it.
        if !columns("usage").contains("profile") {
            exec("DROP TABLE IF EXISTS usage")
            exec("""
                CREATE TABLE usage (day TEXT, profile TEXT, kind TEXT, key TEXT, label TEXT, seconds INTEGER,
                                    PRIMARY KEY (day, profile, kind, key))
                """)
        }
    }

    func columns(_ table: String) -> [String] {
        query("PRAGMA table_info(\(table))", [], { $0.text(1) })
    }

    func ensureColumn(_ table: String, _ column: String, _ ddl: String) {
        if !columns(table).contains(column) { exec("ALTER TABLE \(table) ADD COLUMN \(column) \(ddl)") }
    }

    func meta(_ key: String) -> String? {
        query("SELECT v FROM meta WHERE k = ?", [.text(key)]) { $0.text(0) }.first
    }

    func setMeta(_ key: String, _ value: String) {
        exec("INSERT OR REPLACE INTO meta (k, v) VALUES (?, ?)", [.text(key), .text(value)])
    }
}

extension OpaquePointer {
    func text(_ col: Int32) -> String {
        guard let c = sqlite3_column_text(self, col) else { return "" }
        return String(cString: c)
    }
    func int(_ col: Int32) -> Int64 { sqlite3_column_int64(self, col) }
    func double(_ col: Int32) -> Double { sqlite3_column_double(self, col) }
}

extension OpaquePointer {
    func blob(_ col: Int32) -> Data? {
        guard let p = sqlite3_column_blob(self, col) else { return nil }
        let n = Int(sqlite3_column_bytes(self, col))
        return n > 0 ? Data(bytes: p, count: n) : nil
    }
}
