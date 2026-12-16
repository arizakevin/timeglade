import Foundation
import SwiftUI

enum Period: String, CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }
}

/// What the lists show: your projects (the dev lens) or everything you did on the computer.
enum Lens: String, CaseIterable, Identifiable {
    case projects, apps, sites, pages, meetings, github
    /// Claude usage limits: shown only when Settings › Claude is on. Not a tracked data source, so it has no switch in Tracking.
    case claude
    var id: String { rawValue }
    /// The tabs backed by tracked data (the ones Settings › Tracking can hide).
    static var tracked: [Lens] { allCases.filter { $0 != .claude } }
    var title: String {
        switch self { case .projects: "Projects"; case .apps: "Apps"; case .sites: "Sites"; case .pages: "Pages"; case .meetings: "Meetings"; case .github: "GitHub"; case .claude: "Claude" }
    }
    var usageKind: String? {
        switch self { case .projects, .github, .meetings, .claude: nil; case .apps: "app"; case .sites: "site"; case .pages: "page" }
    }
}

struct MeetingGroup: Identifiable {
    var id: String { kind }
    let kind: String            // meet / cal / msg
    let title: String
    let rows: [UsageRow]
    var total: TimeInterval { rows.reduce(0) { $0 + $1.seconds } }
}

struct MeetingsSummary {
    var period: Period
    var mode: PeriodMode = .calendar
    var interval: DateInterval
    var groups: [MeetingGroup]
    var points: [ChartPoint]
    var bucketUnit: Calendar.Component
    var meetingTotal: TimeInterval { groups.first { $0.kind == "meet" }?.total ?? 0 }
}

struct UsageRow: Identifiable {
    let id: String
    let label: String
    let seconds: TimeInterval
    var detail: String?
}

/// Computer time (any app, any site) for one period, from the daily usage rollup.
struct UsageSummary {
    var lens: Lens
    var period: Period
    var mode: PeriodMode = .calendar
    var interval: DateInterval
    var total: TimeInterval
    var rows: [UsageRow]
    var points: [ChartPoint]
    var bucketUnit: Calendar.Component
    /// Page titles grouped by the site they belong to (filled for the Sites and Pages views).
    var pagesBySite: [String: [UsageRow]] = [:]
}

struct ProjectTotal: Identifiable {
    let id: String
    var active: TimeInterval = 0
    var background: TimeInterval = 0
    /// Every minute Claude Code worked on the project, even while you were elsewhere.
    var agent: TimeInterval = 0
    var total: TimeInterval { active + background }
}

struct ChartPoint: Identifiable {
    let id = UUID()
    let date: Date
    let mode: String          // "Active" | "Background"
    let hours: Double
}

struct Summary {
    var period: Period
    var mode: PeriodMode = .calendar
    var interval: DateInterval
    var projects: [ProjectTotal]
    var active: TimeInterval
    var background: TimeInterval
    var agent: TimeInterval
    var previousTotal: TimeInterval?
    var points: [ChartPoint]
    var bucketUnit: Calendar.Component
    var total: TimeInterval { active + background }
}

enum Theme {
    /// One hue: time at the keyboard is the solid accent, background time the same accent, lighter.
    static let active = Color.accentColor
    static let background = Color.accentColor.opacity(0.45)
    static let modeScale: KeyValuePairs<String, Color> = ["Active": active, "Background": background]

    private static let palette: [Color] = [
        Color(red: 0.36, green: 0.62, blue: 0.98), Color(red: 0.98, green: 0.60, blue: 0.30),
        Color(red: 0.92, green: 0.38, blue: 0.62), Color(red: 0.30, green: 0.78, blue: 0.80),
        Color(red: 0.86, green: 0.76, blue: 0.28), Color(red: 0.62, green: 0.50, blue: 0.95),
        Color(red: 0.45, green: 0.80, blue: 0.40), Color(red: 0.95, green: 0.45, blue: 0.40),
    ]

    static func color(for project: String) -> Color {
        if project == "other" { return .gray }
        var h: UInt32 = 5381
        for u in project.unicodeScalars { h = h &* 33 &+ u.value }
        return palette[Int(h % UInt32(palette.count))]
    }
}

enum Fmt {
    static func duration(_ seconds: TimeInterval, empty: String = "–") -> String {
        let m = Int((seconds / 60).rounded())
        if m <= 0 { return empty }
        let h = m / 60, r = m % 60
        if h == 0 { return "\(r)m" }
        return "\(h)h \(String(format: "%02d", r))m"
    }

    static func menuBar(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        if m <= 0 { return "0m" }
        return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    static func ago(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86400 { return "\(s / 3600)h ago" }
        return "\(s / 86400)d ago"
    }
}
