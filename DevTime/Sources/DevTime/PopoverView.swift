import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: Store
    var onOpenHistory: () -> Void = {}
    var interactive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProfileBar(store: store)

            Picker("", selection: $store.period) {
                ForEach(Period.allCases.filter { $0 != .all }) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Picker("", selection: $store.lens) {
                ForEach(store.visibleLenses.filter { $0 != .pages }) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            if store.databaseMissing {
                missing
            } else if store.lens == .meetings, let m = store.meetings {
                ScrollView { MeetingsView(summary: m).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if store.lens == .github {
                ScrollView { GitHubView(store: store, compact: true).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if store.lens != .projects, let u = store.usage {
                UsageHeader(usage: u)
                TimeChart(usage: u)
                ScrollView { UsageList(usage: u).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if let s = store.summary {
                TotalsHeader(summary: s)
                TimeChart(summary: s)
                projects(s)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }

            Divider()
            footer
        }
        .padding(16)
        .frame(width: 380, height: 580, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var missing: some View {
        VStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 26)).foregroundStyle(.secondary)
            Text("No data yet").font(.headline)
            Text("Tracking starts as soon as DevTime has\nrun for a couple of minutes.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    @ViewBuilder
    private func projects(_ s: Summary) -> some View {
        let rows = s.projects.filter { $0.total > 0 }
        let scale = rows.map(\.total).max() ?? 1
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Projects").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if s.agent > 0 {
                    Text("Claude worked \(Fmt.duration(s.agent))")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .help("All time Claude Code spent working, even while you were doing something else")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if rows.isEmpty {
                        Text("Nothing tracked in this period yet").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(rows) { ProjectRow(project: $0, scale: scale) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var statusLine: (color: Color, text: String) {
        if !store.health.sampling && store.engine != nil { return (.orange, "Tracker not sampling") }
        guard let last = store.health.lastProcessed else { return (.orange, "Starting…") }
        return (.green, "Tracking · updated \(Fmt.ago(last))")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if interactive && !store.health.accessibility {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 11))
                    Text("Window titles are off, so time is matched by app only.")
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Allow…") { store.grantAccessibility() }.controlSize(.small)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }
            HStack(spacing: 6) {
                Circle().fill(statusLine.color).frame(width: 6, height: 6)
                Text(statusLine.text).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            if interactive {
                HStack(spacing: 8) {
                    Button(action: onOpenHistory) { Label("Details", systemImage: "chart.bar.doc.horizontal") }
                    Spacer()
                    Menu {
                        Button(store.processing ? "Updating…" : "Update now") { store.processNow() }.disabled(store.processing)
                        Divider()
                        Menu("Tabs") {
                            ForEach(Lens.allCases) { lens in
                                Toggle(lens.title, isOn: Binding(get: { store.isVisible(lens) }, set: { store.setVisible(lens, $0) }))
                            }
                        }
                        Toggle("Launch at login", isOn: Binding(get: { store.launchAtLogin },
                                                               set: { store.setLaunchAtLogin($0) }))
                        if !store.health.accessibility {
                            Button("Allow window titles…") { store.grantAccessibility() }
                        }
                        Divider()
                        Button("Quit DevTime") { NSApplication.shared.terminate(nil) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                .controlSize(.small)
            }
        }
    }
}
