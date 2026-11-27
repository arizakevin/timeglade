import Foundation

/// Turns rows in devtime.db into per-period summaries.
/// ticks = one row per 30 s of attributed time; spans = Claude Code working periods.
struct Loader {
    static let tickSeconds: TimeInterval = 30

    let db: Database
    var calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2          // weeks start on Monday, like devtime.py
        c.minimumDaysInFirstWeek = 4
        return c
    }()

    func interval(for period: Period, now: Date) -> DateInterval {
        let cal = calendar
        switch period {
        case .day: return cal.dateInterval(of: .day, for: now)!
        case .week: return cal.dateInterval(of: .weekOfYear, for: now)!
        case .month: return cal.dateInterval(of: .month, for: now)!
        case .year: return cal.dateInterval(of: .year, for: now)!
        case .all:
            let first = db.query("SELECT MIN(ts) FROM ticks") { $0.int(0) }.first ?? 0
            let start = first > 0 ? Date(timeIntervalSince1970: TimeInterval(first)) : now
            return DateInterval(start: cal.startOfDay(for: start), end: now.addingTimeInterval(1))
        }
    }

    func summary(_ period: Period, now: Date = Date()) -> Summary {
        let full = interval(for: period, now: now)
        let from = Int64(full.start.timeIntervalSince1970)
        let to = Int64(min(full.end, now.addingTimeInterval(60)).timeIntervalSince1970)

        var byProject: [String: ProjectTotal] = [:]
        var active = 0.0, background = 0.0
        let rows = db.query("SELECT project, mode, COUNT(*) FROM ticks WHERE ts >= ? AND ts < ? GROUP BY project, mode",
                            [.int(from), .int(to)]) { ($0.text(0), $0.text(1), Double($0.int(2)) * Loader.tickSeconds) }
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
        for (project, secs) in spans where secs > 0 {
            var p = byProject[project] ?? ProjectTotal(id: project)
            p.agent = secs
            byProject[project] = p
            agent += secs
        }

        var previous: TimeInterval?
        if let comp = previousComponent(period),
           let prevStart = calendar.date(byAdding: comp, value: -1, to: full.start) {
            let elapsed = min(now, full.end).timeIntervalSince(full.start)
            let a = Int64(prevStart.timeIntervalSince1970)
            let b = Int64(prevStart.addingTimeInterval(elapsed).timeIntervalSince1970)
            let n = db.query("SELECT COUNT(*) FROM ticks WHERE ts >= ? AND ts < ?", [.int(a), .int(b)]) { $0.int(0) }.first ?? 0
            previous = Double(n) * Loader.tickSeconds
        }

        let (points, unit) = chart(period: period, full: full, now: now)
        let projects = byProject.values
            .filter { $0.total > 0 || $0.agent > 0 }
            .sorted { ($0.total, $0.agent) > ($1.total, $1.agent) }

        return Summary(period: period, interval: full, projects: projects, active: active, background: background,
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

    private func previousComponent(_ p: Period) -> Calendar.Component? {
        switch p {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        case .all: nil
        }
    }

    private func chart(period: Period, full: DateInterval, now: Date) -> ([ChartPoint], Calendar.Component) {
        let cal = calendar
        let longAll = period == .all && full.duration > 100 * 86400
        let unit: Calendar.Component = (period == .year || longAll) ? .month : .day
        var start = full.start, end = full.end
        if period == .day {
            start = cal.date(byAdding: .day, value: -6, to: full.start)!   // last 7 days for context
        }
        if longAll {
            start = cal.dateInterval(of: .month, for: full.start)!.start
            end = cal.dateInterval(of: .month, for: now)!.end
        } else if period == .all {
            end = cal.startOfDay(for: now).addingTimeInterval(86400)
        }
        let fmt = unit == .month ? "%Y-%m" : "%Y-%m-%d"
        let df = DateFormatter()
        df.dateFormat = unit == .month ? "yyyy-MM" : "yyyy-MM-dd"
        df.timeZone = cal.timeZone

        var seconds: [String: [String: Double]] = [:]
        let rows = db.query("""
            SELECT strftime(?, ts, 'unixepoch', 'localtime'), mode, COUNT(*) FROM ticks
            WHERE ts >= ? AND ts < ? GROUP BY 1, 2
            """, [.text(fmt), .int(Int64(start.timeIntervalSince1970)), .int(Int64(end.timeIntervalSince1970))]) {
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
}
