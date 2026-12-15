import Foundation
import AppKit

/// Developer checks against the old Python engine's database. Run with TIMEGLADE_DATA_DIR pointing at an empty folder.
enum SelfTest {
    private static func arg(_ name: String, _ args: [String]) -> String? {
        args.firstIndex(of: name).flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }
    }

    /// Parses every Claude log into a fresh database and compares spans/prompts with the Python database.
    static func ingest(_ args: [String]) {
        guard let db = Database(path: AppPaths.database, readOnly: false) else { print("cannot open db"); return }
        db.createSchema()
        let resolver = ProjectResolver(config: EngineConfig.load())
        let t0 = Date()
        let n = ClaudeIngest(db: db, resolver: resolver).run()
        print("ingested \(n) files in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        let mine = db.query("SELECT COUNT(*), SUM(end - start) FROM spans", [], { ($0.int(0), $0.double(1)) })[0]
        let prompts = db.query("SELECT COUNT(*) FROM prompts", [], { $0.int(0) })[0]
        print("native : spans \(mine.0), hours \(String(format: "%.2f", mine.1 / 3600)), prompts \(prompts)")
        if let py = arg("--compare", args), let p = Database(path: py) {
            let o = p.query("SELECT COUNT(*), SUM(end - start) FROM spans", [], { ($0.int(0), $0.double(1)) })[0]
            print("python : spans \(o.0), hours \(String(format: "%.2f", o.1 / 3600))")
            let a = Set(db.query("SELECT session || '|' || CAST(start AS INTEGER) FROM spans", [], { $0.text(0) }))
            let b = Set(p.query("SELECT session || '|' || CAST(start AS INTEGER) FROM spans", [], { $0.text(0) }))
            print("same span starts: \(a.intersection(b).count), only native: \(a.subtracting(b).count), only python: \(b.subtracting(a).count)")
            let pa = db.query("SELECT project, SUM(end-start)/3600 FROM spans GROUP BY 1 ORDER BY 2 DESC", [], { ($0.text(0), $0.double(1)) })
            let pb = Dictionary(uniqueKeysWithValues: p.query("SELECT project, SUM(end-start)/3600 FROM spans GROUP BY 1", [], { ($0.text(0), $0.double(1)) }))
            for (proj, h) in pa.prefix(8) { print(String(format: "  %-14@ native %6.2f h | python %6.2f h", proj as NSString, h, pb[proj] ?? 0)) }
        }
    }

    static func meetingRules() {
        let cases: [(String, String, String)] = [
            ("zoom.us", "Zoom Meeting", ""), ("zoom.us", "Zoom Workplace", ""), ("Microsoft Teams", "Standup | Microsoft Teams", ""),
            ("Microsoft Teams", "Meeting with Ana | Microsoft Teams", ""), ("FaceTime", "", ""),
            ("Zen", "Meet – abc-defg-hij", ""), ("Google Chrome", "Weekly sync", "https://meet.google.com/abc-defg-hij"),
            ("Zen", "Calendar - Week of 23 November 2026 - Google Calendar", ""), ("Google Chrome", "x", "https://calendar.google.com/calendar/u/0/r"),
            ("WhatsApp", "WhatsApp", ""), ("Zen", "(3) WhatsApp", ""), ("Slack", "Huddle with team", ""), ("Slack", "general", ""),
            ("Xcode", "Vitals", ""), ("Zen", "YouTube", ""),
        ]
        for (app, title, url) in cases {
            let c = MeetingRules.classify(app: app, title: title, url: url)
            print("\(app.padding(toLength: 16, withPad: " ", startingAt: 0)) \(title.prefix(42).padding(toLength: 42, withPad: " ", startingAt: 0)) -> \(c.map { "\($0.category.rawValue): \($0.service)" } ?? "-")")
        }
        print("microphone in use right now: \(MeetingRules.micActive())")
    }

    /// Fetches GitHub activity through gh and prints a summary for each period.
    static func github() {
        for (period, mode) in [(Period.day, PeriodMode.calendar), (.week, .calendar), (.month, .calendar), (.week, .rolling), (.month, .rolling), (.year, .calendar), (.year, .rolling)] {
            let t0 = Date()
            do {
                let s = try GitHubClient.fetch(period: period, mode: mode)
                print("\(period.title) \(mode.title): from \(s.from) @\(s.login) commits \(s.commits), PRs \(s.pullRequests), merged \(s.mergedCount), reviews \(s.reviews); " +
                      "year \(s.yearTotal) in \(s.weeks.count) weeks; repos \(s.repos.prefix(3).map { "\($0.name)(\($0.commits))" }.joined(separator: ", ")); " +
                      "merged list \(s.merged.count), opened \(s.opened.count), commits \(s.recentCommits.count)  [\(String(format: "%.1f", Date().timeIntervalSince(t0)))s]")
                if period == .week, let first = s.recentCommits.first { print("  latest commit: \(first.repo): \(first.message)") }
            } catch { print("\(period.title): \(error)") }
        }
    }

    /// Finds project icons and imports browser favicons, printing what it found (nothing is written outside a temp folder).
    static func icons() {
        let cfg = EngineConfig.load()
        let resolver = ProjectResolver(config: cfg)
        var seen = Set<String>()
        for root in cfg.roots.map({ ($0 as NSString).expandingTildeInPath }) {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
                let dir = root + "/" + name
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                      resolver.project(forPath: dir) == name, seen.insert(name).inserted else { continue }
                let t0 = Date()
                if let hit = ProjectIconFinder.find(in: dir) {
                    let ok = NSImage(contentsOfFile: hit.path).map { "loads \(Int($0.size.width))px" } ?? "DOES NOT LOAD"
                    print("\(name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(hit.why) (\(hit.score)) \(ok)  \(hit.path.replacingOccurrences(of: dir, with: "."))  \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
                } else {
                    print("\(name.padding(toLength: 22, withPad: " ", startingAt: 0)) no icon found")
                }
            }
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("timeglade-icons-test")
        try? FileManager.default.removeItem(at: tmp)
        let n = FaviconImporter.run(into: tmp)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []).sorted()
        print("favicons: \(n) sites, e.g. \(files.prefix(12).joined(separator: ", "))")
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Recomputes the usage rollup from the samples in TIMEGLADE_DATA_DIR and prints the top apps, sites and pages.
    static func rollup() {
        guard let db = Database(path: AppPaths.database, readOnly: false) else { print("cannot open db"); return }
        db.createSchema()
        Rollup.refresh(db: db, config: EngineConfig.load())
        let loader = Loader(db: db)
        for lens in [Lens.apps, .sites, .pages] {
            let u = loader.usage(.week, lens: lens)
            print("week \(lens.title): total \(Fmt.duration(u.total)), \(u.rows.count) rows, chart \(u.points.map { String(format: "%.1f", $0.hours) }.joined(separator: " "))")
        }
        let m = loader.meetings(.week)
        print("week Meetings: " + m.groups.map { "\($0.title) \(Fmt.duration($0.total)) [" + $0.rows.map { "\($0.label) \(Fmt.duration($0.seconds))" }.joined(separator: ", ") + "]" }.joined(separator: " | "))
        let profiles = db.query("SELECT DISTINCT profile FROM usage", [], { $0.text(0) })
        for p in profiles {
            var l = Loader(db: db); l.profile = p
            print("profile '\(p)': apps total \(Fmt.duration(l.usage(.week, lens: .apps).total)), projects \(Fmt.duration(l.summary(.week).total))")
        }
        let rows = db.query("SELECT day, kind, key, label, seconds FROM usage ORDER BY day DESC, kind, seconds DESC", [],
                            { ($0.text(0), $0.text(1), $0.text(2), $0.text(3), Int($0.int(4))) })
        var shown: [String: Int] = [:]
        for (day, kind, key, label, secs) in rows {
            let k = day + kind
            shown[k, default: 0] += 1
            if shown[k]! <= 6 { print("\(day) \(kind.padding(toLength: 5, withPad: " ", startingAt: 0)) \(String(format: "%5.1f", Double(secs) / 60)) min  \(label.prefix(60))\(kind == "page" ? "  [\(key.components(separatedBy: "|")[0])]" : "")") }
        }
    }

    /// Runs the real engine for N seconds, then prints what it recorded. Use TIMEGLADE_SETTLE=5 for quick results.
    static func live(_ args: [String]) {
        let seconds = Double(arg("--test-live", args) ?? "") ?? 40
        let engine = Engine()
        engine.start()
        print("accessibility trusted: \(WindowSampler.accessibilityTrusted)")
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        engine.processNow()
        RunLoop.main.run(until: Date().addingTimeInterval(8))
        engine.shutdown()
        guard let db = Database(path: AppPaths.database) else { print("no db"); return }
        let since = Date().timeIntervalSince1970 - seconds - 60
        print("samples:")
        for s in db.query("SELECT app, title, url, MIN(idle), COUNT(*) FROM samples WHERE ts >= ? GROUP BY 1,2,3 ORDER BY 5 DESC LIMIT 6", [.double(since)],
                          { "  \($0.text(0)) | \($0.text(1).prefix(50)) | \($0.text(2).prefix(40)) | min idle \(Int($0.double(3)))s x\($0.int(4))" }) { print(s) }
        print("newest ticks:")
        for t in db.query("SELECT datetime(ts,'unixepoch','localtime'), project, mode, app FROM ticks ORDER BY ts DESC LIMIT 6", [],
                          { "  \($0.text(0)) \($0.text(1)) \($0.text(2)) \($0.text(3))" }) { print(t) }
        print("synced_until: \(db.meta("synced_until") ?? "-")  now: \(Date().timeIntervalSince1970)")
    }

    /// Builds ticks for a past period from the ingested spans (no window samples) and compares background time.
    static func ticks(_ args: [String]) {
        guard let db = Database(path: AppPaths.database, readOnly: false), let py = arg("--compare", args),
              let p = Database(path: py) else { print("need --compare <python db>"); return }
        let resolver = ProjectResolver(config: EngineConfig.load())
        let end = Double(args.firstIndex(of: "--until").flatMap { Double(args[$0 + 1]) } ?? 1795679000)  // before ActivityWatch existed
        let start = end - 7 * 86400
        let rows = TickBuilder.build(db: db, resolver: resolver, start: start, end: end)
        var mine: [String: Int] = [:]
        for r in rows { mine[r.mode + "/" + r.project, default: 0] += 1 }
        let theirs = p.query("SELECT mode || '/' || project, COUNT(*) FROM ticks WHERE ts >= ? AND ts < ? GROUP BY 1",
                             [.int(Int64(start)), .int(Int64(end))], { ($0.text(0), Int($0.int(1))) })
        print("window \(Date(timeIntervalSince1970: start)) .. \(Date(timeIntervalSince1970: end))")
        print("native total ticks \(rows.count) (\(rows.count / 120) h), python total \(theirs.reduce(0) { $0 + $1.1 }) (\(theirs.reduce(0) { $0 + $1.1 } / 120) h)")
        for (k, n) in theirs.sorted(by: { $0.1 > $1.1 }).prefix(8) {
            print(String(format: "  %-28@ python %5d | native %5d", k as NSString, n, mine[k] ?? 0))
        }
    }
}
