import SwiftUI

/// Larger window: every project, all periods, bigger chart.
struct HistoryView: View {
    @ObservedObject var store: Store
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                ProfileBar(store: store).frame(maxWidth: 520)
                Button { showSettings.toggle() } label: { Image(systemName: showSettings ? "gearshape.fill" : "gearshape") }
                    .buttonStyle(.plain).help("Show or hide tabs")
            }
            if showSettings { TabSettingsView(store: store).frame(maxWidth: 520) }

            Picker("", selection: $store.period) {
                ForEach(Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)

            Picker("", selection: $store.lens) {
                ForEach(store.visibleLenses) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)

            if store.lens == .meetings, let m = store.meetings {
                ScrollView { MeetingsView(summary: m, big: 44, chartHeight: 200).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8) }
            } else if store.lens == .github {
                ScrollView { GitHubView(store: store, compact: false).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8) }
            } else if store.lens != .projects, let u = store.usage {
                UsageHeader(usage: u, big: 44)
                TimeChart(usage: u, height: 200)
                if u.lens == .pages {
                    Toggle("Group pages by site", isOn: $store.groupPages).toggleStyle(.switch).controlSize(.small)
                }
                ScrollView { UsageList(usage: u, groupPages: store.groupPages).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8) }
                Text("Time counts only while you were at the keyboard (input within the last 3 minutes). Sites and pages come from the browser address bar and window titles. Private or incognito windows are never recorded, only that a browser was open.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let s = store.summary {
                TotalsHeader(summary: s, big: 44)
                TimeChart(summary: s, height: 200)
                Table(s.projects) {
                    TableColumn("Project") { p in
                        HStack(spacing: 8) {
                            ProjectIconView(name: p.id, size: 18)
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
