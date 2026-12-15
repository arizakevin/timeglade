import Foundation

/// Turns rows in timeglade.db into per-period summaries.
/// ticks = one row per 30 s of attributed time; spans = Claude Code working periods.
struct Loader {
    static let tickSeconds: TimeInterval = 30

    let db: Database
    /// nil = every profile, "" = time with no profile, otherwise that profile only.
    var profile: String?
    /// Calendar periods (this week) or rolling windows (last 7 days).
    var mode: PeriodMode = .calendar
    var calendar: Calendar = PeriodRange.calendar   // weeks start on Monday

    func interval(for period: Period, now: Date) -> DateInterval {
        if let range = PeriodRange.interval(period, mode: mode, now: now, calendar: calendar) { return range }
        let first = db.query("SELECT MIN(ts) FROM ticks") { $0.int(0) }.first ?? 0
        let start = first > 0 ? Date(timeIntervalSince1970: TimeInterval(first)) : now
        return DateInterval(start: calendar.startOfDay(for: start), end: now.addingTimeInterval(1))
    }

    func summary(_ period: Period, now: Date = Date()) -> Summary {
        let full = interval(for: period, now: now)
        let from = Int64(full.start.timeIntervalSince1970)
        let to = Int64(min(full.end, now.addingTimeInterval(60)).timeIntervalSince1970)

        var byProject: [String: ProjectTotal] = [:]
        var active = 0.0, background = 0.0
        var projArgs: [Database.Arg] = [.int(from), .int(to)]
        let projFilter = profile.map { p -> String in projArgs.append(.text(p)); return " AND profile = ?" } ?? ""
        let rows = db.query("SELECT project, mode, COUNT(*) FROM ticks WHERE ts >= ? AND ts < ?\(projFilter) GROUP BY project, mode",
                            projArgs) { ($0.text(0), $0.text(1), Double($0.int(2)) * Loader.tickSeconds) }
        for (project, mode, secs) in rows {
            var p = byProject[project] ?? ProjectTotal(id: project)
            if mode == "active" { p.active += secs; active += secs } else { p.background += secs; background += secs }
            byProject[project] = p
        }

        var agent = 0.0
        let spans = db.query("""
            SELECT project, SUM(MIN(end, ?2) - MAX(start, ?1)) FROM spans
            WHERE end > ?1 AND start < ?2 GROUP BY project
            """, [.double(Double(from)), .double(Double(to))]) { ($0.text(0), $0.double(1)) }
        // Claude's agent time isn't tagged with a profile, so it only shows when every profile is shown.
        for (project, secs) in spans where secs > 0 && profile == nil {
            var p = byProject[project] ?? ProjectTotal(id: project)
            p.agent = secs
            byProject[project] = p
            agent += secs
        }

        var previous: TimeInterval?
        if let prevStart = PeriodRange.previousStart(period, mode: mode, start: full.start, calendar: calendar) {
            let elapsed = min(now, full.end).timeIntervalSince(full.start)
            let a = Int64(prevStart.timeIntervalSince1970)
            let b = Int64(prevStart.addingTimeInterval(elapsed).timeIntervalSince1970)
            var pa: [Database.Arg] = [.int(a), .int(b)]
            let pf = profile.map { p -> String in pa.append(.text(p)); return " AND profile = ?" } ?? ""
            let n = db.query("SELECT COUNT(*) FROM ticks WHERE ts >= ? AND ts < ?\(pf)", pa) { $0.int(0) }.first ?? 0
            previous = Double(n) * Loader.tickSeconds
        }

        let (points, unit) = chart(period: period, full: full, now: now)
        let projects = byProject.values
            .filter { $0.total > 0 || $0.agent > 0 }
            .sorted { ($0.total, $0.agent) > ($1.total, $1.agent) }

        return Summary(period: period, mode: mode, interval: full, projects: projects, active: active, background: background,
                       agent: agent, previousTotal: previous, points: points, bucketUnit: unit)
    }

    /// Time attributed today, for the menu bar label.
    func todayTotal(now: Date = Date()) -> TimeInterval {
        let start = Int64(calendar.startOfDay(for: now).timeIntervalSince1970)
        let n = db.query("SELECT COUNT(*) FROM ticks WHERE ts >= ?", [.int(start)]) { $0.int(0) }.first ?? 0
        return Double(n) * Loader.tickSeconds
    }

    /// When devtime.py last finished a sync.
    func lastSync() -> Date? {
        guard let v = db.query("SELECT v FROM meta WHERE k = 'synced_until'", [], { $0.text(0) }).first,
              let t = Double(v) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    /// Which buckets the bar chart covers: last 7 days for "day", the whole period otherwise.
    /// Month buckets start at the first of the month; `dataStart` keeps the counted data inside the period.
    func chartRange(period: Period, full: DateInterval, now: Date) -> (start: Date, end: Date, unit: Calendar.Component) {
        let cal = calendar
        let longAll = period == .all && full.duration > 100 * 86400
        let unit: Calendar.Component = (period == .year || longAll) ? .month : .day
        var start = full.start, end = full.end
        if period == .day {
            start = cal.date(byAdding: .day, value: -6, to: full.start)!   // last 7 days for context
        }
        if unit == .month && !longAll {
            start = cal.dateInterval(of: .month, for: full.start)!.start   // rolling year: starts mid-month
        }
        if longAll {
            start = cal.dateInterval(of: .month, for: full.start)!.start
            end = cal.dateInterval(of: .month, for: now)!.end
        } else if period == .all {
            end = cal.startOfDay(for: now).addingTimeInterval(86400)
        }
        return (start, end, unit)
    }

    /// Day charts show the week before for context; other charts count only the period itself.
    func dataStart(period: Period, chartStart: Date, full: DateInterval) -> Date {
        period == .day ? chartStart : max(chartStart, full.start)
    }

    private func chart(period: Period, full: DateInterval, now: Date) -> ([ChartPoint], Calendar.Component) {
        let cal = calendar
        let (start, end, unit) = chartRange(period: period, full: full, now: now)
        let fmt = unit == .month ? "%Y-%m" : "%Y-%m-%d"
        let df = DateFormatter()
        df.dateFormat = unit == .month ? "yyyy-MM" : "yyyy-MM-dd"
        df.timeZone = cal.timeZone

        var seconds: [String: [String: Double]] = [:]
        var ca: [Database.Arg] = [.text(fmt), .int(Int64(dataStart(period: period, chartStart: start, full: full).timeIntervalSince1970)), .int(Int64(end.timeIntervalSince1970))]
        let cf = profile.map { p -> String in ca.append(.text(p)); return " AND profile = ?" } ?? ""
        let rows = db.query("""
            SELECT strftime(?, ts, 'unixepoch', 'localtime'), mode, COUNT(*) FROM ticks
            WHERE ts >= ? AND ts < ?\(cf) GROUP BY 1, 2
            """, ca) {
            ($0.text(0), $0.text(1), Double($0.int(2)) * Loader.tickSeconds)
        }
        for (bucket, mode, secs) in rows { seconds[bucket, default: [:]][mode, default: 0] += secs }

        var points: [ChartPoint] = []
        var d = start
        while d < end {
            let key = df.string(from: d)
            for (mode, label) in [("active", "Active"), ("background", "Background")] {
                points.append(ChartPoint(date: d, mode: label, hours: (seconds[key]?[mode] ?? 0) / 3600))
            }
            guard let next = cal.date(byAdding: unit, value: 1, to: d) else { break }
            d = next
        }
        return (points, unit)
    }

    // MARK: computer time (apps, sites, pages)

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func usage(_ period: Period, lens: Lens, now: Date = Date()) -> UsageSummary {
        let full = interval(for: period, now: now)
        let from = Self.dayFormat.string(from: full.start)
        let to = Self.dayFormat.string(from: min(full.end, now.addingTimeInterval(86400)))
        let kind = lens.usageKind ?? "app"

        // Each lens has its own total: all computer time for apps, browser time for sites, titled web pages for pages.
        var ua: [Database.Arg] = [.text(kind), .text(from), .text(to)]
        let uf = profile.map { p -> String in ua.append(.text(p)); return " AND profile = ?" } ?? ""
        let total = db.query("SELECT SUM(seconds) FROM usage WHERE kind = ? AND day >= ? AND day < ?\(uf)", ua) { $0.double(0) }.first ?? 0
        let rows = db.query("""
            SELECT key, MAX(label), SUM(seconds) FROM usage WHERE kind = ? AND day >= ? AND day < ?\(uf)
            GROUP BY key HAVING SUM(seconds) >= 10 ORDER BY 3 DESC LIMIT 300
            """, ua) { r -> UsageRow in
            let key = r.text(0)
            let detail = lens == .pages ? key.components(separatedBy: "|").first : nil
            return UsageRow(id: key, label: r.text(1), seconds: r.double(2), detail: detail)
        }

        // daily (or monthly) totals for the chart
        let (cs, ce, unit) = chartRange(period: period, full: full, now: now)
        let monthly = unit == .month
        var byBucket: [String: Double] = [:]
        var da: [Database.Arg] = [.text(kind), .text(Self.dayFormat.string(from: dataStart(period: period, chartStart: cs, full: full))), .text(Self.dayFormat.string(from: ce))]
        let df2 = profile.map { p -> String in da.append(.text(p)); return " AND profile = ?" } ?? ""
        for (day, secs) in db.query("SELECT day, SUM(seconds) FROM usage WHERE kind = ? AND day >= ? AND day < ?\(df2) GROUP BY day",
                                    da, { ($0.text(0), $0.double(1)) }) {
            byBucket[monthly ? String(day.prefix(7)) : day, default: 0] += secs
        }
        let df = DateFormatter()
        df.dateFormat = monthly ? "yyyy-MM" : "yyyy-MM-dd"
        var points: [ChartPoint] = []
        var d = cs
        while d < ce {
            points.append(ChartPoint(date: d, mode: "Active", hours: (byBucket[df.string(from: d)] ?? 0) / 3600))
            guard let next = calendar.date(byAdding: unit, value: 1, to: d) else { break }
            d = next
        }
        var pagesBySite: [String: [UsageRow]] = [:]
        if lens == .sites || lens == .pages {
            var pa: [Database.Arg] = [.text(from), .text(to)]
            let pf = profile.map { p -> String in pa.append(.text(p)); return " AND profile = ?" } ?? ""
            let pages = db.query("""
                SELECT key, MAX(label), SUM(seconds) FROM usage WHERE kind = 'page' AND day >= ? AND day < ?\(pf)
                GROUP BY key HAVING SUM(seconds) >= 10 ORDER BY 3 DESC LIMIT 2000
                """, pa) { r -> (String, UsageRow) in
                let key = r.text(0)
                let site = key.components(separatedBy: "|").first ?? key
                return (site, UsageRow(id: key, label: r.text(1), seconds: r.double(2), detail: site))
            }
            for (site, row) in pages { pagesBySite[site, default: []].append(row) }
        }
        return UsageSummary(lens: lens, period: period, mode: mode, interval: full, total: total, rows: rows, points: points, bucketUnit: unit,
                            pagesBySite: pagesBySite)
    }

    // MARK: meetings, calendar and messaging

    func meetings(_ period: Period, now: Date = Date()) -> MeetingsSummary {
        let full = interval(for: period, now: now)
        let from = Self.dayFormat.string(from: full.start)
        let to = Self.dayFormat.string(from: min(full.end, now.addingTimeInterval(86400)))
        var args: [Database.Arg] = [.text(from), .text(to)]
        let pf = profile.map { p -> String in args.append(.text(p)); return " AND profile = ?" } ?? ""

        var groups: [MeetingGroup] = []
        for (kind, title) in [("meet", "Meetings & calls"), ("cal", "Calendar"), ("msg", "Messaging")] {
            var a = args
            a.insert(.text(kind), at: 0)
            let rows = db.query("""
                SELECT key, MAX(label), SUM(seconds) FROM usage WHERE kind = ? AND day >= ? AND day < ?\(pf)
                GROUP BY key HAVING SUM(seconds) >= 10 ORDER BY 3 DESC
                """, a) { UsageRow(id: $0.text(0), label: $0.text(1), seconds: $0.double(2)) }
            groups.append(MeetingGroup(kind: kind, title: title, rows: rows))
        }

        let (cs, ce, unit) = chartRange(period: period, full: full, now: now)
        let monthly = unit == .month
        var da: [Database.Arg] = [.text(Self.dayFormat.string(from: dataStart(period: period, chartStart: cs, full: full))), .text(Self.dayFormat.string(from: ce))]
        let pf2 = profile.map { p -> String in da.append(.text(p)); return " AND profile = ?" } ?? ""
        var byBucket: [String: Double] = [:]
        for (day, secs) in db.query("SELECT day, SUM(seconds) FROM usage WHERE kind = 'meet' AND day >= ? AND day < ?\(pf2) GROUP BY day",
                                    da, { ($0.text(0), $0.double(1)) }) {
            byBucket[monthly ? String(day.prefix(7)) : day, default: 0] += secs
        }
        let df = DateFormatter()
        df.dateFormat = monthly ? "yyyy-MM" : "yyyy-MM-dd"
        var points: [ChartPoint] = []
        var d = cs
        while d < ce {
            points.append(ChartPoint(date: d, mode: "Active", hours: (byBucket[df.string(from: d)] ?? 0) / 3600))
            guard let next = calendar.date(byAdding: unit, value: 1, to: d) else { break }
            d = next
        }
        return MeetingsSummary(period: period, mode: mode, interval: full, groups: groups, points: points, bucketUnit: unit)
    }
}
