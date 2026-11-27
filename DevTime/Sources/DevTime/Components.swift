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

    init(usage: UsageSummary, height: CGFloat = 96) {
        points = usage.points; unit = usage.bucketUnit; period = usage.period; self.height = height
    }

    var body: some View {
        Chart(points) { p in
            BarMark(x: .value("Date", p.date, unit: unit),
                    y: .value("Hours", p.hours))
                .foregroundStyle(by: .value("Mode", p.mode))
                .cornerRadius(2)
        }
        .chartForegroundStyleScale(domain: ["Active", "Background"], range: [Theme.active, Theme.background])
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let h = v.as(Double.self) { Text("\(Int(h))h").font(.system(size: 9)).foregroundStyle(.secondary) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: unit == .month ? 6 : 7)) { v in
                AxisValueLabel(centered: true) {
                    if let d = v.as(Date.self) {
                        Text(d, format: xFormat).font(.system(size: 9)).foregroundStyle(.secondary)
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
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let s = max(scale, 1)
            HStack(spacing: 0) {
                Rectangle().fill(Theme.active).frame(width: w * active / s)
                Rectangle().fill(Theme.background).frame(width: w * background / s)
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

struct ProjectRow: View {
    let project: ProjectTotal
    let scale: TimeInterval

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(Theme.color(for: project.id)).frame(width: 8, height: 8)
                Text(project.id).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Text(Fmt.duration(project.total)).font(.system(size: 13)).monospacedDigit()
            }
            SplitBar(active: project.active, background: project.background, scale: scale)
        }
        .help("Active \(Fmt.duration(project.active)) · Background \(Fmt.duration(project.background)) · Claude worked \(Fmt.duration(project.agent))")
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
                    .font(.system(size: big, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.range(summary)).font(.system(size: 11)).foregroundStyle(.secondary)
                    if let prev = summary.previousTotal, prev > 0, summary.period != .all {
                        let diff = summary.total - prev
                        Text("\(diff >= 0 ? "+" : "−")\(Fmt.duration(abs(diff), empty: "0m")) vs \(summary.period.comparisonLabel)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(diff >= 0 ? Theme.active : Color.orange)
                    }
                }
            }
            HStack(spacing: 14) {
                LegendDot(color: Theme.active, text: "Active \(Fmt.duration(summary.active, empty: "0m"))")
                LegendDot(color: Theme.background, text: "Background \(Fmt.duration(summary.background, empty: "0m"))")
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
                    .font(.system(size: big, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer()
                Text(Fmt.range(period: usage.period, interval: usage.interval)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            LegendDot(color: Theme.active, text: legend)
        }
    }
}

/// Ranked list with a bar per row.
struct UsageList: View {
    let usage: UsageSummary
    var limit: Int? = nil

    private var rows: [UsageRow] { limit.map { Array(usage.rows.prefix($0)) } ?? usage.rows }

    var body: some View {
        let scale = rows.map(\.seconds).max() ?? 1
        VStack(alignment: .leading, spacing: 11) {
            if rows.isEmpty {
                Text(emptyText).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(rows) { r in
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(r.label).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        if let d = r.detail, !d.isEmpty {
                            Text(d).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(Fmt.duration(r.seconds)).font(.system(size: 13)).monospacedDigit()
                    }
                    SplitBar(active: r.seconds, background: 0, scale: scale)
                }
                .help("\(Int((r.seconds / max(usage.total, 1) * 100).rounded()))% of this total")
            }
        }
    }

    private var emptyText: String {
        usage.lens == .apps ? "Nothing recorded in this period yet"
        : "No browser time recorded in this period yet. Allow window titles and use a browser for a while."
    }
}
