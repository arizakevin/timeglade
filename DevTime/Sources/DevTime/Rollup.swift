import Foundation

/// Turns raw window samples into a daily "where did the time go" table: per app, per site (browsers) and per page.
/// Recomputed from samples for today and yesterday on every pass, so it is safe to run repeatedly.
enum Rollup {
    static let browsers: Set<String> = ["Zen", "Firefox", "Google Chrome", "Safari", "Arc", "Brave Browser", "Microsoft Edge",
                                        "Vivaldi", "Chromium", "Opera", "Orion"]
    /// System UI that isn't "you using the computer".
    static let hidden: Set<String> = ["loginwindow", "ScreenSaverEngine", "SecurityAgent", "UserNotificationCenter"]

    static func refresh(db: Database, config: EngineConfig) {
        let cal = Calendar.current
        let empty = (db.query("SELECT COUNT(*) FROM usage", [], { $0.int(0) }).first ?? 0) == 0
        var days: [Date] = []
        if empty {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            for s in db.query("SELECT DISTINCT date(ts, 'unixepoch', 'localtime') FROM samples", [], { $0.text(0) }) {
                if let d = f.date(from: s) { days.append(d) }
            }
        } else {
            let today = cal.startOfDay(for: Date())
            days = [today, cal.date(byAdding: .day, value: -1, to: today)!]
        }
        for d in days { compute(db: db, config: config, dayStart: d) }
    }

    static func compute(db: Database, config: EngineConfig, dayStart: Date) {
        let cal = Calendar.current
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: dayStart)
        let per = Int(Engine.sampleEvery)

        var apps: [String: Int] = [:]
        var sites: [String: Int] = [:]
        var pages: [String: (title: String, n: Int)] = [:]
        var total = 0
        let rows = db.query("SELECT app, title, url, COUNT(*) FROM samples WHERE ts >= ? AND ts < ? AND idle < ? GROUP BY app, title, url",
                            [.int(Int64(dayStart.timeIntervalSince1970)), .int(Int64(dayEnd.timeIntervalSince1970)), .double(config.afkSeconds)],
                            { ($0.text(0), $0.text(1), $0.text(2), Int($0.int(3)) * per) })
        for (app, title, url, secs) in rows where !hidden.contains(app) && !config.ignoreApps.contains(app) {
            total += secs
            apps[app, default: 0] += secs
            guard browsers.contains(app) else { continue }
            let host = siteHost(url: url, title: title)
            sites[host, default: 0] += secs
            if !title.isEmpty {
                let clean = cleanTitle(title)
                let key = "\(host)|\(clean)"
                pages[key, default: (clean, 0)].n += secs
            }
        }

        db.transaction {
            db.exec("DELETE FROM usage WHERE day = ?", [.text(day)])
            func put(_ kind: String, _ key: String, _ label: String, _ secs: Int) {
                db.exec("INSERT OR REPLACE INTO usage (day, kind, key, label, seconds) VALUES (?, ?, ?, ?, ?)",
                        [.text(day), .text(kind), .text(key), .text(label), .int(Int64(secs))])
            }
            if total > 0 { put("total", "all", "All", total) }
            for (k, v) in apps { put("app", k, k, v) }
            for (k, v) in sites { put("site", k, k, v) }
            for (k, v) in pages.sorted(by: { $0.value.n > $1.value.n }).prefix(300) { put("page", k, v.title, v.n) }
        }
    }

    /// Domain for a browser sample. Addresses come from the browser's address bar when macOS lets us read it;
    /// otherwise we can only say the site is unknown.
    static func siteHost(url: String, title: String) -> String {
        guard !url.isEmpty else { return siteFromTitle(title) }
        guard let u = URL(string: url), let h = u.host?.lowercased(), !h.isEmpty else {
            if url.hasPrefix("about:") || url.hasPrefix("chrome:") || url.hasPrefix("arc:") { return "Browser pages" }
            return "Search / other"
        }
        let host = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
        if (host == "localhost" || host == "127.0.0.1"), let port = u.port { return "\(host):\(port)" }
        return host
    }

    /// Fallback when the address isn't readable: browser titles usually end with the site name
    /// ("Video title - YouTube", "Docs | GameMaker"), or are just the site name.
    static func siteFromTitle(_ title: String) -> String {
        let t = cleanTitle(title).trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return "Unknown site" }
        for sep in [" - ", " | ", " – ", " — ", " · "] {
            if let r = t.range(of: sep, options: .backwards) {
                let tail = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if (2...30).contains(tail.count) { return tail }
            }
        }
        return t.count <= 25 ? t : "Unknown site"
    }

    private static let suffix = try! NSRegularExpression(
        pattern: #"\s+[-–—|]\s+(Zen Browser|Zen|Mozilla Firefox|Firefox|Google Chrome|Chrome|Safari|Brave|Microsoft Edge|Arc)$"#)

    static func cleanTitle(_ t: String) -> String {
        let r = NSRange(t.startIndex..., in: t)
        let cleaned = suffix.stringByReplacingMatches(in: t, range: r, withTemplate: "")
        return String(cleaned.prefix(140))
    }
}
