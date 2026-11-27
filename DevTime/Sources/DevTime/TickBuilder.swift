import Foundation

struct TickRow {
    var ts: Int64
    var project: String
    var mode: String       // "active" | "background"
    var app: String
    var category: String
    var profile = ""
}

/// Gives every 30 s slot exactly one label, so totals never double count:
///   active     = you were at the keyboard and the window in front belongs to a project
///   background = Claude Code was working on a project while you were away or elsewhere
enum TickBuilder {
    static let tick = 30
    static let backgroundCategory = "ai coding"
    static let categoryByApp: [String: String] = [
        "Simulator": "debugging", "Instruments": "debugging", "Console": "debugging",
        "Linear": "planning", "ClickUp": "planning",
        "Zen": "browsing", "Google Chrome": "browsing", "Safari": "browsing", "Arc": "browsing",
    ]

    private struct SpanRow { var start: Double; var end: Double; var project: String; var cp: String }

    static func build(db: Database, resolver: ProjectResolver, start: Double, end: Double) -> [TickRow] {
        let cfg = resolver.config
        let sticky = Double(cfg.stickyMinutes * 60)
        let pre = start - sticky
        let toolApps = Set(cfg.toolApps), claudeApps = Set(cfg.claudeApps), ignoreApps = Set(cfg.ignoreApps)

        let spans = db.query("SELECT start, end, project, cprofile FROM spans WHERE end >= ? AND start <= ? ORDER BY start",
                             [.double(pre), .double(end)]) { SpanRow(start: $0.double(0), end: $0.double(1), project: $0.text(2), cp: $0.text(3)) }
        let prompts = db.query("SELECT ts, project, cprofile FROM prompts WHERE ts >= ? AND ts <= ? ORDER BY ts",
                               [.double(pre - sticky), .double(end)]) { ($0.double(0), $0.text(1), $0.text(2)) }
        let promptTimes = prompts.map { $0.0 }

        var buckets: [Int: [Sample]] = [:]
        for s in db.query("SELECT ts, app, title, url, idle FROM samples WHERE ts >= ? AND ts < ? ORDER BY ts",
                          [.double(pre), .double(end + Double(tick))], { Sample(ts: $0.double(0), app: $0.text(1), title: $0.text(2), url: $0.text(3), idle: $0.double(4)) }) {
            buckets[Int(s.ts) / tick, default: []].append(s)
        }

        var nextSpan = 0
        var live: [SpanRow] = []
        func agent(at t: Double) -> SpanRow? {
            while nextSpan < spans.count, spans[nextSpan].start <= t { live.append(spans[nextSpan]); nextSpan += 1 }
            live.removeAll { $0.end < t }
            return live.max { $0.start < $1.start }
        }
        func lastPrompt(at t: Double) -> (Double, String, String)? {
            var lo = 0, hi = promptTimes.count
            while lo < hi { let m = (lo + hi) / 2; if promptTimes[m] <= t { lo = m + 1 } else { hi = m } }
            let i = lo - 1
            return i >= 0 && t - promptTimes[i] <= sticky ? prompts[i] : nil
        }

        let timeline = ProfileTimeline(db: db)
        // A Claude profile named like a DevTime profile ("work") tags the time it produced with that profile.
        let names = Dictionary(cfg.profiles.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        func mapped(_ cp: String) -> String? { cp.isEmpty ? nil : names[cp.lowercased()] }
        var rows: [TickRow] = []
        var lastProject: String?
        var lastProjectT = -Double.infinity
        var t = (Int(pre) / tick) * tick
        while Double(t) < end {
            let td = Double(t)
            var row: TickRow?
            var claudeProfile = ""
            if let samples = buckets[t / tick], !samples.isEmpty {
                let awake = samples.filter { $0.idle < cfg.afkSeconds }
                if awake.count * 2 >= samples.count, !awake.isEmpty {
                    var counts: [String: (n: Int, s: Sample)] = [:]
                    for s in awake { counts["\(s.app)|\(s.title)|\(s.url)", default: (0, s)].n += 1 }
                    let w = counts.values.max { $0.n < $1.n }!.s
                    if !ignoreApps.contains(w.app) {
                        var project = resolver.project(title: w.title, url: w.url)
                        if project == nil, toolApps.contains(w.app) {
                            if claudeApps.contains(w.app), let lp = lastPrompt(at: td), lp.1 != "other" {
                                project = lp.1
                                claudeProfile = lp.2
                            } else if td - lastProjectT <= sticky {
                                project = lastProject
                            }
                        }
                        if let project {
                            lastProject = project
                            lastProjectT = td
                            row = TickRow(ts: Int64(t), project: project, mode: "active", app: w.app,
                                          category: categoryByApp[w.app] ?? "coding")
                        }
                    }
                }
            }
            if row == nil, let a = agent(at: td) {
                row = TickRow(ts: Int64(t), project: a.project, mode: "background", app: "Claude", category: backgroundCategory)
                claudeProfile = a.cp
            }
            if var row, Double(t) >= start { row.profile = mapped(claudeProfile) ?? timeline.at(td); rows.append(row) }
            t += tick
        }
        return rows
    }
}
