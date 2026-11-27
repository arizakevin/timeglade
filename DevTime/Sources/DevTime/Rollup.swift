import Foundation

/// Turns raw window samples into a daily "where did the time go" table: per app, per site (browsers), per page,
/// plus meetings, calendar and messaging, each split by the profile that was active. Recomputed from samples for
/// today and yesterday on every pass, so it is safe to run repeatedly.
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

    private struct Totals {
        var total = 0
        var apps: [String: Int] = [:]
        var sites: [String: Int] = [:]
        var pages: [String: (title: String, n: Int)] = [:]
        var meet: [String: Int] = [:]
        var cal: [String: Int] = [:]
        var msg: [String: Int] = [:]
    }

    static func compute(db: Database, config: EngineConfig, dayStart: Date) {
        let cal = Calendar.current
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: dayStart)
        let per = Int(Engine.sampleEvery)
        let timeline = ProfileTimeline(db: db)
        let feat = config.features

        var byProfile: [String: Totals] = [:]
        let rows = db.query("SELECT ts, app, title, url, idle, call FROM samples WHERE ts >= ? AND ts < ?",
                            [.int(Int64(dayStart.timeIntervalSince1970)), .int(Int64(dayEnd.timeIntervalSince1970))],
                            { (Double($0.int(0)), $0.text(1), $0.text(2), $0.text(3), $0.double(4), $0.text(5)) })
        for (ts, app, title, url, idle, call) in rows where !hidden.contains(app) && !config.ignoreApps.contains(app) {
            let profile = timeline.at(ts)
            var t = byProfile[profile] ?? Totals()
            let atKeyboard = idle < config.afkSeconds
            let cls = MeetingRules.classify(app: app, title: title, url: url)

            // Meetings: a detected call counts even when you aren't typing; a meeting window counts only while you are active.
            if !feat.meetings {}
            else if !call.isEmpty { t.meet[call, default: 0] += per }
            else if atKeyboard, let c = cls {
                switch c.category {
                case .meeting: t.meet[c.service, default: 0] += per
                case .calendar: t.cal[c.service, default: 0] += per
                case .messaging: t.msg[c.service, default: 0] += per
                }
            }
            if feat.meetings, call.isEmpty == false, atKeyboard, let c = cls, c.category == .calendar { t.cal[c.service, default: 0] += per }

            if atKeyboard {
                t.total += per
                if feat.apps { t.apps[app, default: 0] += per }
                if browsers.contains(app), feat.sites || feat.pages {
                    let host = siteHost(url: url, title: title)
                    if feat.sites { t.sites[host, default: 0] += per }
                    if feat.pages, !title.isEmpty {
                        let clean = cleanTitle(title)
                        t.pages["\(host)|\(clean)", default: (clean, 0)].n += per
                    }
                }
            }
            byProfile[profile] = t
        }

        db.transaction {
            db.exec("DELETE FROM usage WHERE day = ?", [.text(day)])
            for (profile, t) in byProfile {
                func put(_ kind: String, _ key: String, _ label: String, _ secs: Int) {
                    db.exec("INSERT OR REPLACE INTO usage (day, profile, kind, key, label, seconds) VALUES (?, ?, ?, ?, ?, ?)",
                            [.text(day), .text(profile), .text(kind), .text(key), .text(label), .int(Int64(secs))])
                }
                if t.total > 0 { put("total", "all", "All", t.total) }
                for (k, v) in t.apps { put("app", k, k, v) }
                for (k, v) in t.sites { put("site", k, k, v) }
                for (k, v) in t.pages.sorted(by: { $0.value.n > $1.value.n }).prefix(300) { put("page", k, v.title, v.n) }
                for (k, v) in t.meet { put("meet", k, k, v) }
                for (k, v) in t.cal { put("cal", k, k, v) }
                for (k, v) in t.msg { put("msg", k, k, v) }
            }
        }
    }

    /// Domain for a browser sample. Addresses come from the browser's address bar when macOS lets us read it;
    /// otherwise the site is guessed from the window title.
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
