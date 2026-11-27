import SwiftUI

/// Larger window: every project, all periods, bigger chart.
struct HistoryView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("", selection: $store.period) {
                ForEach(Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)

            if let s = store.summary {
                TotalsHeader(summary: s, big: 44)
                TimeChart(summary: s, height: 200)
                Table(s.projects) {
                    TableColumn("Project") { p in
                        HStack(spacing: 8) {
                            Circle().fill(Theme.color(for: p.id)).frame(width: 8, height: 8)
                            Text(p.id)
                        }
                    }
                    TableColumn("Active") { Text(Fmt.duration($0.active)).monospacedDigit() }.width(80)
                    TableColumn("Background") { Text(Fmt.duration($0.background)).monospacedDigit() }.width(90)
                    TableColumn("Total") { Text(Fmt.duration($0.total)).monospacedDigit().fontWeight(.medium) }.width(80)
                    TableColumn("Claude worked") { Text(Fmt.duration($0.agent)).monospacedDigit().foregroundStyle(.secondary) }.width(110)
                    TableColumn("") { p in
                        SplitBar(active: p.active, background: p.background,
                                 scale: s.projects.map(\.total).max() ?? 1, height: 6)
                    }
                }
                Text("Active = you were at the keyboard with the project in front. Background = Claude Code was working on it while you were away or elsewhere. “Claude worked” counts all agent time, even when it overlaps your own.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(24)
        .frame(minWidth: 720, minHeight: 600)
        .onAppear { store.refresh() }
    }
}
