import SwiftUI
import Charts

private func levelColor(_ pct: Double, _ s: LimitsSnapshot) -> Color {
    pct >= s.handoffPct ? .red : pct >= s.warnPct ? .orange : .green
}

private func timeText(_ d: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = Calendar.current.isDate(d, inSameDayAs: Date()) ? "HH:mm" : "EEE HH:mm"
    return f.string(from: d)
}

/// A steady colour per limit, the same in the chart and its legend.
private func seriesColor(_ label: String, in s: LimitsSnapshot) -> Color {
    let palette: [Color] = [.blue, .purple, .teal, .pink, .indigo]
    let i = s.windows.firstIndex { $0.label == label } ?? 0
    return palette[i % palette.count]
}

/// The Claude tab: gauges, pace and the chart of the last hours.
struct LimitsDetail: View {
    @ObservedObject var limits: ClaudeLimits
    var windowed = false
    /// "" shows every limit on the chart; otherwise one limit's label.
    @State private var chartWindow: String = ""

    var body: some View {
        switch limits.state {
        case .off:
            empty("gauge.with.dots.needle.0percent", "Claude limits are off", "Turn them on in Settings › Claude.")
        case .notInstalled:
            empty("questionmark.folder", "claude-handoff isn't installed",
                  "Timeglade reads the usage readings that the claude-handoff tool saves. Set its command and data folder in Settings › Claude.")
        case .noReadings:
            empty("hourglass", "No readings yet",
                  "Readings appear after Claude Code records usage (the status line, or an agent calling get_usage).")
        case .ready(let s):
            content(s)
        }
    }

    private func empty(_ symbol: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    private func content(_ s: LimitsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if limits.accounts.count > 1 {
                    Picker("Account", selection: Binding(get: { s.account }, set: { limits.selectedAccount = $0 })) {
                        ForEach(limits.accounts) { Text($0.title).tag($0.key) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                } else {
                    Text(s.profile.isEmpty || s.profile == "default" ? "Claude plan" : s.profile).font(.system(size: 12, weight: .semibold))
                }
                Spacer()
                Text("updated \(Fmt.ago(s.updatedAt))\(s.source.isEmpty ? "" : " · \(s.source)")")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }

            if s.stale {
                note("clock.arrow.circlepath", .secondary, "This reading is from before the limits last reset, so it says nothing about now.")
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(s.windows) { LimitGauge(window: $0, snap: s) }
            }

            if !s.stale { handoffLine(s) }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Last hours").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Limit", selection: Binding(get: { s.windows.contains { $0.label == chartWindow } ? chartWindow : "" },
                                                        set: { chartWindow = $0 })) {
                        Text("All").tag("")
                        ForEach(s.windows) { Text($0.short).tag($0.label) }
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.mini).fixedSize()
                }
                let shown = s.windows.filter { chartWindow.isEmpty || $0.label == chartWindow }
                LimitsChart(windows: shown, snap: s, height: windowed ? 240 : 170)
                if shown.count > 1 {
                    HStack(spacing: 10) {
                        ForEach(shown) { w in
                            HStack(spacing: 4) {
                                Circle().fill(seriesColor(w.label, in: s)).frame(width: 6, height: 6)
                                Text(w.short)
                            }
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            Rectangle().fill(Color.secondary).frame(width: 10, height: 1)
                            Text("projected, dashed")
                        }
                    }
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func note(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
    }

    @ViewBuilder private func handoffLine(_ s: LimitsSnapshot) -> some View {
        if s.atHandoff, let t = s.top {
            note("exclamationmark.octagon.fill", .red, "\(t.label) is past the hand-off level (\(Int(s.handoffPct))%)")
        } else if let w = s.nextHandoff, let at = w.handoffAt {
            note("clock.badge.exclamationmark", .orange, "Hand-off around \(timeText(at)) · \(w.label) at this pace")
        } else if !s.projected {
            note("info.circle", .secondary, "No pace: claude-handoff project didn't answer")
        } else if !s.hasPace {
            note("info.circle", .secondary, "Not enough readings yet to measure the pace")
        } else {
            note("checkmark.circle", .green, "Reset comes first at this pace")
        }
    }
}

struct LimitGauge: View {
    let window: LimitWindow
    let snap: LimitsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label).font(.system(size: 12))
                Spacer()
                if !window.isPast, let r = window.ratePerHour, r > 0.05 {
                    Text(String(format: "+%.1f%%/h", r)).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                }
                Text("\(Int(window.current.rounded()))%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(levelColor(window.current, snap)).frame(width: w * min(max(window.current, 0), 100) / 100)
                    ForEach([snap.warnPct, snap.handoffPct], id: \.self) { m in
                        Rectangle().fill(Color.primary.opacity(0.45)).frame(width: 1, height: 9).offset(x: w * m / 100)
                    }
                }
            }
            .frame(height: 6)
            .opacity(window.isPast ? 0.35 : 1)
            Text(resetText).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private var resetText: String {
        guard let d = window.resetsAt else { return "" }
        return window.isPast ? "reset \(timeText(d)) · no reading since" : "resets \(timeText(d))"
    }
}

/// Readings of the given limits over the last hours, each with its projected line toward the hand-off level.
struct LimitsChart: View {
    let windows: [LimitWindow]
    let snap: LimitsSnapshot
    var height: CGFloat = 170

    private struct Point: Identifiable { let id = UUID(); let t: Date; let v: Double; let series: String; let label: String }

    private func readings(_ w: LimitWindow) -> [Point] {
        var out = snap.history.compactMap { r in r.values[w.label].map { Point(t: r.t, v: $0, series: w.label, label: w.label) } }
        if out.isEmpty { out.append(Point(t: snap.updatedAt, v: w.pct, series: w.label, label: w.label)) }
        return out
    }

    /// From now to the hand-off level (or the reset, whichever is first), at the measured pace, cut at `horizon` if given.
    private func projection(_ w: LimitWindow, horizon: Date? = nil) -> [Point] {
        guard !w.isPast, let rate = w.ratePerHour, rate > 0 else { return [] }
        let now = Date(), start = w.current
        var end = w.handoffAt ?? now.addingTimeInterval((snap.handoffPct - start) / rate * 3600)
        if end <= now { end = now.addingTimeInterval(max(0, (100 - start) / rate * 3600)) }
        if let reset = w.resetsAt, end > reset { end = reset }
        if let horizon, end > horizon { end = horizon }
        if end <= now { return [] }
        let v = min(start + rate * end.timeIntervalSince(now) / 3600, 100)
        let series = w.label + " projected"
        return [Point(t: now, v: start, series: series, label: w.label), Point(t: end, v: v, series: series, label: w.label)]
    }

    var body: some View {
        let real = windows.flatMap(readings)
        let single = windows.count == 1
        let first = min(real.map(\.t).min() ?? Date(), Date().addingTimeInterval(-3600))
        // With every limit on one chart, look ahead as far as the readings look back (at least 2 hours), so a weekly
        // projection many hours out doesn't squash the readings. One limit alone shows its whole projection.
        let horizon: Date? = single ? nil : Date().addingTimeInterval(max(Date().timeIntervalSince(first), 2 * 3600))
        let proj = windows.flatMap { projection($0, horizon: horizon) }
        let last = max(proj.map(\.t).max() ?? Date(), horizon ?? Date())
        Chart {
            ForEach(real) { p in
                LineMark(x: .value("Time", p.t), y: .value("Used", p.v), series: .value("Series", p.series))
                    .foregroundStyle(single ? Color.accentColor : seriesColor(p.label, in: snap))
                    .interpolationMethod(.stepEnd)
            }
            ForEach(windows) { w in
                let pts = readings(w)
                if pts.count == 1, let p = pts.first {
                    PointMark(x: .value("Time", p.t), y: .value("Used", p.v))
                        .foregroundStyle(single ? Color.accentColor : seriesColor(w.label, in: snap)).symbolSize(20)
                }
            }
            ForEach(proj) { p in
                LineMark(x: .value("Time", p.t), y: .value("Used", p.v), series: .value("Series", p.series))
                    .foregroundStyle(single ? Color.orange : seriesColor(p.label, in: snap))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            RuleMark(y: .value("Warn", snap.warnPct))
                .foregroundStyle(Color.orange.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .annotation(position: .top, alignment: .leading) { Text("\(Int(snap.warnPct))%").font(.system(size: 8)).foregroundStyle(.secondary) }
            RuleMark(y: .value("Hand-off", snap.handoffPct))
                .foregroundStyle(Color.red.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .annotation(position: .top, alignment: .leading) { Text("\(Int(snap.handoffPct))%").font(.system(size: 8)).foregroundStyle(.secondary) }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: first...last)
        .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 9)) } } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute()) } }
        .chartLegend(.hidden)
        .frame(height: height)
    }
}

/// One line for Settings: what Timeglade found.
struct LimitsStatusText: View {
    @ObservedObject var limits: ClaudeLimits

    var body: some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
    }

    private var text: String {
        switch limits.state {
        case .off: "Off"
        case .notInstalled: "claude-handoff not found"
        case .noReadings: "No readings yet"
        case .ready(let s):
            "\(limits.accounts.count) account\(limits.accounts.count == 1 ? "" : "s") · updated \(Fmt.ago(s.updatedAt))"
                + (s.projected ? "" : " · no pace")
        }
    }
}
