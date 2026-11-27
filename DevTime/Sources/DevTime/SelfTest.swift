import Foundation

/// Developer checks against the old Python engine's database. Run with DEVTIME_DATA_DIR pointing at an empty folder.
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

    /// Recomputes the usage rollup from the samples in DEVTIME_DATA_DIR and prints the top apps, sites and pages.
    static func rollup() {
        guard let db = Database(path: AppPaths.database, readOnly: false) else { print("cannot open db"); return }
        db.createSchema()
        Rollup.refresh(db: db, config: EngineConfig.load())
        let loader = Loader(db: db)
        for lens in [Lens.apps, .sites, .pages] {
            let u = loader.usage(.week, lens: lens)
            print("week \(lens.title): total \(Fmt.duration(u.total)), \(u.rows.count) rows, chart \(u.points.map { String(format: "%.1f", $0.hours) }.joined(separator: " "))")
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

    /// Runs the real engine for N seconds, then prints what it recorded. Use DEVTIME_SETTLE=5 for quick results.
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
