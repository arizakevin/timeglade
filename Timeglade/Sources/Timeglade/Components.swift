import SwiftUI
import Charts

/// Stacked Active / Background bars over time.
struct TimeChart: View {
    let points: [ChartPoint]
    let unit: Calendar.Component
    let period: Period
    var height: CGFloat = 96

    init(summary: Summary, height: CGFloat = 96) {
        points = summary.points; unit = summary.bucketUnit; period = summary.period; self.height = height
    }

    init(meetings: MeetingsSummary, height: CGFloat = 96) {
        points = meetings.points; unit = meetings.bucketUnit; period = meetings.period; self.height = height
    }

    init(usage: UsageSummary, height: CGFloat = 96) {
        points = usage.points; unit = usage.bucketUnit; period = usage.period; self.height = height
    }

    var body: some View {
        Chart(points) { p in
            BarMark(x: .value("Date", p.date, unit: unit),
                    y: .value("Hours", p.hours))
                .foregroundStyle(by: .value("Mode", p.mode))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: ["Active", "Background"], range: [Theme.active, Theme.background])
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let h = v.as(Double.self) { Text("\(Int(h))h").font(.system(size: 10)).foregroundStyle(.tertiary) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: unit == .month ? 6 : 7)) { v in
                AxisValueLabel(centered: true) {
                    if let d = v.as(Date.self) {
                        Text(d, format: xFormat).font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(height: height)
    }

    private var xFormat: Date.FormatStyle {
        switch (period, unit) {
        case (_, .month): .dateTime.month(.abbreviated)
        case (.all, _): .dateTime.day().month(.abbreviated)
        case (.month, _): .dateTime.day()
        default: .dateTime.weekday(.abbreviated)
        }
    }
}

struct LegendDot: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

/// Active + background split bar.
struct SplitBar: View {
    let active: TimeInterval
    let background: TimeInterval
    let scale: TimeInterval
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let s = max(scale, 1)
            HStack(spacing: 0) {
                Rectangle().fill(Theme.active).frame(width: w * active / s)
                Rectangle().fill(Theme.background).frame(width: w * background / s)
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

struct ProjectRow: View {
    let project: ProjectTotal
    let scale: TimeInterval
    /// Window only: spell out active / background / Claude time under the name.
    var detailed = false

    /// Background time only exists with Claude Code.
    private var showsBackground: Bool { AppPaths.usesClaudeCode || project.background > 0 }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                ProjectIconView(name: project.id, size: 20)
                Text(project.id).font(.system(size: 13)).lineLimit(1)
                Spacer()
                Text(Fmt.duration(project.total)).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
            }
            SplitBar(active: project.active, background: project.background, scale: scale)
            if detailed && showsBackground {
                HStack(spacing: 12) {
                    Text("Active \(Fmt.duration(project.active, empty: "0m"))").foregroundStyle(Theme.active)
                    Text("Background \(Fmt.duration(project.background, empty: "0m"))").foregroundStyle(Theme.background)
                    if project.agent > 0 { Text("Claude worked \(Fmt.duration(project.agent))").foregroundStyle(.secondary) }
                    Spacer()
                }
                .font(.system(size: 10))
            }
        }
        .help(showsBackground
              ? "Active \(Fmt.duration(project.active)) · Background \(Fmt.duration(project.background)) · Claude worked \(Fmt.duration(project.agent))"
              : Fmt.duration(project.total))
    }
}

struct StatusDot: View {
    let ok: Bool
    let label: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? Color.green : Color.red).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

struct TotalsHeader: View {
    let summary: Summary
    var big: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.duration(summary.total, empty: "0m"))
                    .font(.system(size: big, weight: .medium)).monospacedDigit()
                Spacer()
                if let prev = summary.previousTotal, prev > 0, summary.period != .all {
                    let diff = summary.total - prev
                    Text("\(diff >= 0 ? "+" : "−")\(Fmt.duration(abs(diff), empty: "0m")) vs \(PeriodRange.comparisonLabel(summary.period, mode: summary.mode))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                if AppPaths.usesClaudeCode || summary.background > 0 {
                    LegendDot(color: Theme.active, text: "Active \(Fmt.duration(summary.active, empty: "0m"))")
                    LegendDot(color: Theme.background, text: "Background \(Fmt.duration(summary.background, empty: "0m"))")
                } else {
                    LegendDot(color: Theme.active, text: "On your projects")
                }
            }
        }
    }
}

/// Header for the Apps / Sites / Pages views: total computer time for the period.
struct UsageHeader: View {
    let usage: UsageSummary
    var big: CGFloat = 34

    private var legend: String {
        switch usage.lens {
        case .sites: "In a web browser"
        case .pages: "On web pages with a title"
        default: "At the computer, any app"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.duration(usage.total, empty: "0m"))
                    .font(.system(size: big, weight: .medium)).monospacedDigit()
                Spacer()
            }
            LegendDot(color: Theme.active, text: legend)
        }
    }
}

/// Ranked list with a bar per row. Sites can be opened to show the pages visited on them.
struct UsageList: View {
    let usage: UsageSummary
    var limit: Int? = nil
    /// Pages view only: nest pages under their site instead of one flat list.
    var groupPages = true
    @State private var open: Set<String> = []
    @State private var closed: Set<String> = []

    private var rows: [UsageRow] { limit.map { Array(usage.rows.prefix($0)) } ?? usage.rows }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch usage.lens {
            case .pages where groupPages: grouped
            case .sites: sites
            default: flat
            }
        }
    }

    // MARK: flat (apps, or pages without grouping)

    private var flat: some View {
        let scale = rows.map(\.seconds).max() ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            if rows.isEmpty { Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary) }
            ForEach(rows) { r in
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        icon(for: r)
                        Text(r.label).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        if let d = r.detail, !d.isEmpty { Text(d).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 6)
                        Text(Fmt.duration(r.seconds)).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    SplitBar(active: r.seconds, background: 0, scale: scale)
                }
                .help(share(r.seconds))
            }
        }
    }

    @ViewBuilder
    private func icon(for r: UsageRow) -> some View {
        switch usage.lens {
        case .apps: AppIconView(name: r.label, size: 20)
        case .sites: SiteIconView(label: r.label, size: 20)
        case .pages: SiteIconView(label: r.detail ?? r.label, size: 20)
        case .projects, .github, .meetings, .claude: ProjectIconView(name: r.label, size: 20)
        }
    }

    // MARK: sites with pages nested

    private var sites: some View {
        let scale = rows.map(\.seconds).max() ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            if rows.isEmpty { Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary) }
            ForEach(rows) { r in
                let pages = usage.pagesBySite[r.label] ?? usage.pagesBySite[r.id] ?? []
                VStack(alignment: .leading, spacing: 6) {
                    siteHeader(label: r.label, seconds: r.seconds, scale: scale, hasPages: !pages.isEmpty, isOpen: open.contains(r.id)) {
                        if open.contains(r.id) { open.remove(r.id) } else { open.insert(r.id) }
                    }
                    if open.contains(r.id) { pageList(pages, siteTotal: r.seconds) }
                }
                .help(share(r.seconds))
            }
        }
    }

    // MARK: pages grouped by site

    private var grouped: some View {
        let groups = usage.pagesBySite.map { (site: $0.key, pages: $0.value, total: $0.value.reduce(0) { $0 + $1.seconds }) }
            .sorted { $0.total > $1.total }
        let scale = groups.first?.total ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            if groups.isEmpty { Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary) }
            ForEach(groups, id: \.site) { g in
                VStack(alignment: .leading, spacing: 6) {
                    siteHeader(label: g.site, seconds: g.total, scale: scale, hasPages: true, isOpen: !closed.contains(g.site)) {
                        if closed.contains(g.site) { closed.remove(g.site) } else { closed.insert(g.site) }
                    }
                    if !closed.contains(g.site) { pageList(g.pages, siteTotal: g.total) }
                }
            }
        }
    }

    // MARK: pieces

    private func siteHeader(label: String, seconds: TimeInterval, scale: TimeInterval, hasPages: Bool, isOpen: Bool,
                            toggle: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(hasPages ? Color.secondary : Color.clear).frame(width: 10)
                    SiteIconView(label: label, size: 20)
                    Text(label).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(Fmt.duration(seconds)).font(.system(size: 13)).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!hasPages)
            SplitBar(active: seconds, background: 0, scale: scale)
        }
    }

    private func pageList(_ pages: [UsageRow], siteTotal: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(pages.prefix(10)) { p in
                HStack(spacing: 8) {
                    Text(p.label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    Text(Fmt.duration(p.seconds)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if pages.count > 10 {
                Text("+\(pages.count - 10) more pages").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            if pages.isEmpty { Text("No page titles recorded").font(.system(size: 10)).foregroundStyle(.tertiary) }
        }
        .padding(.leading, 38)
    }

    private func share(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / max(usage.total, 1) * 100).rounded()))% of this total"
    }

    private var emptyText: String {
        usage.lens == .apps ? "Nothing recorded in this period yet"
        : "No browser time recorded in this period yet. Allow window titles and use a browser for a while."
    }
}

// MARK: header controls

extension Lens {
    var symbol: String {
        switch self {
        case .projects: "folder"
        case .apps: "square.grid.2x2"
        case .sites: "globe"
        case .pages: "doc.text"
        case .meetings: "video"
        case .github: "chevron.left.forwardslash.chevron.right"
        case .claude: "gauge.with.dots.needle.50percent"
        }
    }
}

/// Tabs as an icon over a label, the way system toolbars do it. The selected one gets a soft highlight, no heavy segment chrome.
struct LensBar: View {
    @Binding var selection: Lens
    let lenses: [Lens]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(lenses) { lens in
                let on = lens == selection
                Button { selection = lens } label: {
                    VStack(spacing: 3) {
                        Image(systemName: lens.symbol).font(.system(size: 14, weight: .regular)).frame(height: 16)
                        Text(lens.title).font(.system(size: 10, weight: on ? .semibold : .regular)).lineLimit(1)
                    }
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Color.primary.opacity(0.1) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The dates the current tab counts, always shown under the period tabs: "This month · Dec 1 – today".
/// Clicking it switches every tab between calendar periods and rolling windows.
struct PeriodLabel: View {
    @ObservedObject var store: Store
    @State private var hover = false

    private var interval: DateInterval {
        PeriodRange.interval(store.period, mode: store.periodMode, now: Date())
            ?? store.summary?.interval ?? DateInterval(start: Date(), duration: 1)
    }

    var body: some View {
        let switchable = store.period != .all
        Button { store.periodMode = store.periodMode.other } label: {
            HStack(spacing: 6) {
                Text(PeriodRange.label(store.period, mode: store.periodMode, interval: interval, now: Date()))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if switchable {
                    Label(store.periodMode.title, systemImage: "arrow.left.arrow.right")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(hover ? .secondary : .tertiary)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!switchable)
        .onHover { hover = $0 }
        .help(store.periodMode == .calendar
              ? "Counting calendar periods (this week, this month). Click to count rolling windows: last 7 days, last 30 days, last 12 months."
              : "Counting rolling windows (last 7 days, last 30 days, last 12 months). Click to count calendar periods: this week, this month, this year.")
    }
}

/// Day / Week / Month / Year as quiet text with a soft highlight on the current one.
struct PeriodBar: View {
    @Binding var selection: Period
    let periods: [Period]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(periods) { p in
                let on = p == selection
                Button { selection = p } label: {
                    Text(p.title)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(on ? Color.primary.opacity(0.1) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}
