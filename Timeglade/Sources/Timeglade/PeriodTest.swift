import Foundation

/// `Timeglade --test-periods`: checks PeriodRange on fixed dates in both modes. Exits 1 if any check fails.
enum PeriodTest {
    static func run() -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!   // has a DST change on Nov 1, 2026
        cal.firstWeekday = 2
        cal.minimumDaysInFirstWeek = 4
        let locale = Locale(identifier: "en_US")
        var failures = 0

        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
        }
        func check(_ what: String, _ got: String, _ want: String) {
            if got == want { print("ok    \(what): \(got)") } else { failures += 1; print("FAIL  \(what): got \(got), want \(want)") }
        }
        let df = DateFormatter()
        df.calendar = cal
        df.timeZone = cal.timeZone
        df.dateFormat = "yyyy-MM-dd HH:mm"
        func text(_ i: DateInterval?) -> String { i.map { "\(df.string(from: $0.start)) .. \(df.string(from: $0.end))" } ?? "nil" }
        func span(_ a: Date, _ b: Date) -> String { text(DateInterval(start: a, end: b)) }
        func range(_ p: Period, _ m: PeriodMode, _ now: Date) -> DateInterval? { PeriodRange.interval(p, mode: m, now: now, calendar: cal) }

        // Sunday, Dec 6, 2026: the case that looked wrong (Week Nov 30–Dec 6 held more than Month Dec 1–6).
        let sun = at(2026, 12, 6, 15)
        check("calendar day, Sun Dec 6", text(range(.day, .calendar, sun)), span(at(2026, 12, 6), at(2026, 12, 7)))
        check("rolling day, Sun Dec 6", text(range(.day, .rolling, sun)), span(at(2026, 12, 6), at(2026, 12, 7)))
        check("calendar week starts Monday", text(range(.week, .calendar, sun)), span(at(2026, 11, 30), at(2026, 12, 7)))
        check("calendar month", text(range(.month, .calendar, sun)), span(at(2026, 12, 1), at(2027, 1, 1)))
        check("calendar year", text(range(.year, .calendar, sun)), span(at(2026, 1, 1), at(2027, 1, 1)))
        check("rolling week = 7 days with today", text(range(.week, .rolling, sun)), span(at(2026, 11, 30), at(2026, 12, 7)))
        check("rolling month = 30 days with today", text(range(.month, .rolling, sun)), span(at(2026, 11, 7), at(2026, 12, 7)))
        check("rolling year = 12 months", text(range(.year, .rolling, sun)), span(at(2025, 12, 7), at(2026, 12, 7)))
        check("all has no fixed range", text(range(.all, .rolling, sun)), "nil")

        // Monday, Nov 30: the week starts today (a Sunday-first week would start Nov 29).
        let mon = at(2026, 11, 30, 9)
        check("calendar week on a Monday", text(range(.week, .calendar, mon)), span(at(2026, 11, 30), at(2026, 12, 7)))
        check("rolling week on a Monday", text(range(.week, .rolling, mon)), span(at(2026, 11, 24), at(2026, 12, 1)))

        // Tuesday, Dec 1: first day of the month.
        let first = at(2026, 12, 1, 9)
        check("calendar month on the 1st", text(range(.month, .calendar, first)), span(at(2026, 12, 1), at(2027, 1, 1)))
        check("calendar week across months", text(range(.week, .calendar, first)), span(at(2026, 11, 30), at(2026, 12, 7)))
        check("rolling month on the 1st", text(range(.month, .rolling, first)), span(at(2026, 11, 2), at(2026, 12, 2)))

        // Saturday, Jan 2, 2027: across the year boundary.
        let jan = at(2027, 1, 2, 10)
        check("calendar week across years", text(range(.week, .calendar, jan)), span(at(2026, 12, 28), at(2027, 1, 4)))
        check("calendar month in January", text(range(.month, .calendar, jan)), span(at(2027, 1, 1), at(2027, 2, 1)))
        check("calendar year on Jan 2", text(range(.year, .calendar, jan)), span(at(2027, 1, 1), at(2028, 1, 1)))
        check("rolling week across years", text(range(.week, .rolling, jan)), span(at(2026, 12, 27), at(2027, 1, 3)))
        check("rolling month across years", text(range(.month, .rolling, jan)), span(at(2026, 12, 4), at(2027, 1, 3)))
        check("rolling year across years", text(range(.year, .rolling, jan)), span(at(2026, 1, 3), at(2027, 1, 3)))

        // Across the DST change (Nov 1): days stay whole local days.
        let dst = at(2026, 11, 3, 12)
        check("rolling week across DST", text(range(.week, .rolling, dst)), span(at(2026, 10, 28), at(2026, 11, 4)))

        // Comparison windows.
        func prev(_ p: Period, _ m: PeriodMode, _ now: Date) -> String {
            let start = range(p, m, now)!.start
            return PeriodRange.previousStart(p, mode: m, start: start, calendar: cal).map { df.string(from: $0) } ?? "nil"
        }
        check("previous calendar week", prev(.week, .calendar, sun), df.string(from: at(2026, 11, 23)))
        check("previous calendar month", prev(.month, .calendar, sun), df.string(from: at(2026, 11, 1)))
        check("previous calendar year", prev(.year, .calendar, jan), df.string(from: at(2026, 1, 1)))
        check("previous 7 days", prev(.week, .rolling, sun), df.string(from: at(2026, 11, 23)))
        check("previous 30 days", prev(.month, .rolling, sun), df.string(from: at(2026, 10, 8)))
        check("previous 12 months", prev(.year, .rolling, jan), df.string(from: at(2025, 1, 3)))
        check("yesterday", prev(.day, .rolling, sun), df.string(from: at(2026, 12, 5)))

        // Labels under the tabs.
        func label(_ p: Period, _ m: PeriodMode, _ now: Date) -> String {
            PeriodRange.label(p, mode: m, interval: range(p, m, now)!, now: now, calendar: cal, locale: locale)
        }
        check("label calendar month", label(.month, .calendar, sun), "This month · Dec 1 – today")
        check("label rolling month", label(.month, .rolling, sun), "Last 30 days · Nov 7 – today")
        check("label calendar week", label(.week, .calendar, sun), "This week · Nov 30 – today")
        check("label rolling year", label(.year, .rolling, sun), "Last 12 months · Dec 7, 2025 – today")
        check("label calendar year", label(.year, .calendar, sun), "This year · Jan 1 – today")
        check("label day", label(.day, .calendar, sun), "Today · Sun, Dec 6")
        check("label rolling week across years", label(.week, .rolling, jan), "Last 7 days · Dec 27, 2026 – today")
        check("comparison rolling", PeriodRange.comparisonLabel(.month, mode: .rolling), "previous 30 days")
        check("comparison calendar", PeriodRange.comparisonLabel(.month, mode: .calendar), "last month so far")

        print(failures == 0 ? "all period checks passed" : "\(failures) period check(s) failed")
        return failures == 0
    }
}
