import Foundation

/// Reads Claude Code session logs (~/.claude/projects/**/*.jsonl) incrementally and turns them into
/// "agent working" spans plus the times you sent prompts. Same rules as the old Python engine:
/// a span starts at your prompt and keeps growing while events arrive less than 30 minutes apart.
final class ClaudeIngest {
    static let toolGap: Double = 30 * 60

    private let db: Database
    private let resolver: ProjectResolver

    private struct Span { var session: String; var project: String; var start: Double; var end: Double; var cp = "" }
    private struct Event { var t: Double; var human: Bool; var cwd: String?; var sid: String }

    init(db: Database, resolver: ProjectResolver) {
        self.db = db
        self.resolver = resolver
    }

    /// Returns how many log files had new data.
    @discardableResult
    func run() -> Int {
        var stored: [String: (offset: Int, span: Span?)] = [:]
        for row in db.query("SELECT path, offset, span_session, span_start, span_end, span_project FROM claude_files", [], { s -> (String, Int, Span?) in
            let span: Span? = s.text(2).isEmpty ? nil : Span(session: s.text(2), project: s.text(5), start: s.double(3), end: s.double(4), cp: Self.claudeProfile(path: s.text(0)))
            return (s.text(0), Int(s.int(1)), span)
        }) { stored[row.0] = (row.1, row.2) }

        var changed = 0
        for root in AppPaths.claudeLogRoots(extra: resolver.config.claudeLogDirs) {
            guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                var state = stored[url.path] ?? (0, nil)
                if size < state.offset { state = (0, nil) }          // file was rewritten
                if size == state.offset { continue }
                if process(file: url, from: state.offset, span: state.span) { changed += 1 }
            }
        }
        return changed
    }

    private func process(file: URL, from offset: Int, span startSpan: Span?) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count > offset else { return false }
        let isSub = file.path.contains("/subagents/")
        let stem = file.deletingPathExtension().lastPathComponent
        let cp = Self.claudeProfile(path: file.path)
        var events: [Event] = []
        var consumed = offset

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var lineStart = offset
            while lineStart < data.count {
                guard let nl = memchr(base + lineStart, 0x0A, data.count - lineStart) else { break }   // incomplete last line: wait
                let lineEnd = base.distance(to: UnsafeRawPointer(nl))
                if lineEnd > lineStart, let ev = Self.parse(Data(bytes: base + lineStart, count: lineEnd - lineStart), isSub: isSub, fallbackSession: stem) {
                    events.append(ev)
                }
                lineStart = lineEnd + 1
                consumed = lineStart
            }
        }
        events.sort { $0.t < $1.t }

        var cur = startSpan
        var finished: [Span] = []
        var prompts: [(Double, String, String)] = []
        for e in events {
            let project = resolver.project(forPath: e.cwd)
            if e.human {
                prompts.append((e.t, project, e.sid))
                if let c = cur { finished.append(c) }
                cur = Span(session: e.sid, project: project, start: e.t, end: e.t, cp: cp)
            } else if var c = cur, e.t - c.end <= Self.toolGap {
                c.end = max(c.end, e.t)
                cur = c
            } else {
                if let c = cur { finished.append(c) }
                cur = Span(session: e.sid, project: project, start: e.t, end: e.t, cp: cp)
            }
        }

        db.transaction {
            for s in finished + (cur.map { [$0] } ?? []) where s.end > s.start {
                db.exec("""
                    INSERT INTO spans (session, start, end, project, cprofile) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(session, start) DO UPDATE SET end = MAX(end, excluded.end), project = excluded.project, cprofile = excluded.cprofile
                    """, [.text(s.session), .double(s.start), .double(s.end), .text(s.project), .text(cp)])
            }
            for p in prompts {
                db.exec("""
                    INSERT INTO prompts (ts, project, session, cprofile) VALUES (?, ?, ?, ?)
                    ON CONFLICT(ts, session) DO UPDATE SET cprofile = excluded.cprofile
                    """, [.double(p.0), .text(p.1), .text(p.2), .text(cp)])
            }
            db.exec("""
                INSERT OR REPLACE INTO claude_files (path, offset, span_session, span_start, span_end, span_project)
                VALUES (?, ?, ?, ?, ?, ?)
                """, [.text(file.path), .int(Int64(consumed)), .text(cur?.session ?? ""), .double(cur?.start ?? 0),
                      .double(cur?.end ?? 0), .text(cur?.project ?? "")])
        }
        return true
    }

    /// "~/.local/share/claude-profiles/work/projects/..." -> "work"; the default folder -> "".
    static func claudeProfile(path: String) -> String {
        guard let r = path.range(of: "/claude-profiles/") else { return "" }
        return String(path[r.upperBound...].prefix { $0 != "/" })
    }

    private static func parse(_ line: Data, isSub: Bool, fallbackSession: String) -> Event? {
        // Cheap pre-filter before the expensive JSON parse.
        guard line.range(of: Data("\"timestamp\"".utf8)) != nil,
              line.range(of: Data("\"type\":\"user\"".utf8)) != nil || line.range(of: Data("\"type\":\"assistant\"".utf8)) != nil,
              let d = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let kind = d["type"] as? String, kind == "user" || kind == "assistant",
              (d["isMeta"] as? Bool) != true,
              let ts = d["timestamp"] as? String, let t = parseISO(ts) else { return nil }

        var human = false
        if kind == "user", !isSub, (d["isSidechain"] as? Bool) != true {
            let content = (d["message"] as? [String: Any])?["content"]
            if content is String {
                human = true
            } else if let arr = content as? [[String: Any]] {
                human = arr.contains { ($0["type"] as? String) == "text" } && !arr.contains { ($0["type"] as? String) == "tool_result" }
            }
        }
        return Event(t: t, human: human, cwd: d["cwd"] as? String, sid: (d["sessionId"] as? String) ?? fallbackSession)
    }

    /// "2026-11-10T16:51:10.472Z" -> epoch seconds (UTC), without the cost of a DateFormatter.
    static func parseISO(_ s: String) -> Double? {
        let u = Array(s.utf8)
        guard u.count >= 19 else { return nil }
        func num(_ a: Int, _ n: Int) -> Int? {
            var v = 0
            for i in a..<(a + n) { guard u[i] >= 48 && u[i] <= 57 else { return nil }; v = v * 10 + Int(u[i] - 48) }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2),
              let h = num(11, 2), let mi = num(14, 2), let sec = num(17, 2) else { return nil }
        var frac = 0.0
        var i = 19
        if i < u.count, u[i] == 46 {
            var scale = 0.1
            i += 1
            while i < u.count, u[i] >= 48 && u[i] <= 57 { frac += Double(u[i] - 48) * scale; scale /= 10; i += 1 }
        }
        // days from civil (Howard Hinnant)
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return Double(days * 86400 + h * 3600 + mi * 60 + sec) + frac
    }
}
