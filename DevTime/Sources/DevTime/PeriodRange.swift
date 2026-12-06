import Foundation

/// How the Day / Week / Month / Year tabs count: calendar periods (this week, this month) or rolling windows
/// (last 7 days, last 30 days). One choice for every tab, stored in UserDefaults.
enum PeriodMode: String, CaseIterable, Identifiable {
    case calendar, rolling
    var id: String { rawValue }
    var title: String { self == .calendar ? "Calendar" : "Rolling" }
    var other: PeriodMode { self == .calendar ? .rolling : .calendar }

    static let defaultsKey = "periodMode"
    static var stored: PeriodMode {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(PeriodMode.init(rawValue:)) ?? .calendar }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

/// The dates each period counts. Every tab (Projects, Apps, Sites, Pages, Meetings, GitHub) uses this.
enum PeriodRange {
    /// Weeks start on Monday.
    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }

    /// The period's dates. Calendar: the whole day / week / month / year that contains `now` (it may end after now).
    /// Rolling: whole days up to the end of today, today included (7 days, 30 days, 12 months).
    /// Day is today in both modes. `.all` has no fixed start: callers handle it (nil here).
    static func interval(_ period: Period, mode: PeriodMode, now: Date, calendar cal: Calendar = calendar) -> DateInterval? {
        let today = cal.dateInterval(of: .day, for: now)!
        switch (period, mode) {
        case (.all, _): return nil
        case (.day, _): return today
        case (.week, .calendar): return cal.dateInterval(of: .weekOfYear, for: now)!
        case (.month, .calendar): return cal.dateInterval(of: .month, for: now)!
        case (.year, .calendar): return cal.dateInterval(of: .year, for: now)!
        case (.week, .rolling): return DateInterval(start: cal.date(byAdding: .day, value: -6, to: today.start)!, end: today.end)
        case (.month, .rolling): return DateInterval(start: cal.date(byAdding: .day, value: -29, to: today.start)!, end: today.end)
        case (.year, .rolling):
            let yearAgo = cal.date(byAdding: .year, value: -1, to: today.start)!
            return DateInterval(start: cal.date(byAdding: .day, value: 1, to: yearAgo)!, end: today.end)
        }
    }

    /// Start of the period the comparison uses: the previous calendar period, or the previous equal rolling window.
    /// The comparison covers as much of it as has passed of the current one.
    static func previousStart(_ period: Period, mode: PeriodMode, start: Date, calendar cal: Calendar = calendar) -> Date? {
        let step: (Calendar.Component, Int)?
        switch (period, mode) {
        case (.all, _): step = nil
        case (.day, _): step = (.day, -1)
        case (.week, .calendar): step = (.weekOfYear, -1)
        case (.month, .calendar): step = (.month, -1)
        case (.year, .calendar): step = (.year, -1)
        case (.week, .rolling): step = (.day, -7)
        case (.month, .rolling): step = (.day, -30)
        case (.year, .rolling): step = (.year, -1)
        }
        return step.flatMap { cal.date(byAdding: $0.0, value: $0.1, to: start) }
    }

    static func comparisonLabel(_ period: Period, mode: PeriodMode) -> String {
        switch (period, mode) {
        case (.all, _): ""
        case (.day, _): "yesterday by now"
        case (.week, .calendar): "last week so far"
        case (.month, .calendar): "last month so far"
        case (.year, .calendar): "last year so far"
        case (.week, .rolling): "previous 7 days"
        case (.month, .rolling): "previous 30 days"
        case (.year, .rolling): "previous 12 months"
        }
    }

    /// What the period is called: "This month", "Last 30 days".
    static func name(_ period: Period, mode: PeriodMode) -> String {
        switch (period, mode) {
        case (.all, _): "All time"
        case (.day, _): "Today"
        case (.week, .calendar): "This week"
        case (.month, .calendar): "This month"
        case (.year, .calendar): "This year"
        case (.week, .rolling): "Last 7 days"
        case (.month, .rolling): "Last 30 days"
        case (.year, .rolling): "Last 12 months"
        }
    }

    /// "This month · Dec 1 – today", "Last 30 days · Nov 7 – today", "Today · Sun, Dec 6". Dates in the user's locale.
    static func label(_ period: Period, mode: PeriodMode, interval: DateInterval, now: Date,
                      calendar cal: Calendar = calendar, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = cal
        f.timeZone = cal.timeZone
        func day(_ d: Date) -> String {
            let sameYear = cal.component(.year, from: d) == cal.component(.year, from: now)
            f.setLocalizedDateFormatFromTemplate(sameYear ? "MMMd" : "yMMMd")
            return f.string(from: d)
        }
        let name = name(period, mode: mode)
        if period == .day {
            f.setLocalizedDateFormatFromTemplate("EEEMMMd")
            return "\(name) · \(f.string(from: interval.start))"
        }
        let last = interval.end.addingTimeInterval(-1)
        let endText = last >= now || cal.isDate(last, inSameDayAs: now) ? "today" : day(last)
        return "\(name) · \(day(interval.start)) – \(endText)"
    }
}
