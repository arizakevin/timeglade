import SwiftUI

/// The one Timeglade view. In the menu-bar popover it is a fixed 380x580 box; "pop out" shows the same view in a
/// resizable window, with room for the extras (all-time period, Pages, longer GitHub lists, tab settings).
struct MainView: View {
    @ObservedObject var store: Store
    var windowed = false
    /// Claude usage limits (optional, off by default in Settings › Claude).
    var limits: ClaudeLimits? = nil
    var onPopOut: () -> Void = {}
    var onSettings: () -> Void = {}
    var interactive = true
    @AppStorage(LimitsSettings.enabledKey) var limitsEnabled = false

    private var showLimits: Bool { store.lens == .claude }

    private var chartHeight: CGFloat { windowed ? 170 : 96 }
    private var big: CGFloat { windowed ? 40 : 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ProfileBar(store: store)
                if interactive && !windowed {
                    Button(action: onPopOut) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(.plain).help("Open in a window")
                }
            }

            LensBar(selection: $store.lens, lenses: store.visibleLenses.filter { windowed || $0 != .pages })
            Divider().opacity(0.5)
            if !showLimits {
                VStack(alignment: .leading, spacing: 4) {
                    PeriodBar(selection: $store.period, periods: Period.allCases.filter { windowed || $0 != .all })
                    PeriodLabel(store: store)
                }
            }

            if store.lens == .claude {
                if let limits, limitsEnabled {
                    ScrollView { LimitsDetail(limits: limits, windowed: windowed).frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollIndicators(.never)
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    Color.clear.frame(maxHeight: .infinity)
                }
            } else if store.databaseMissing {
                missing
            } else if store.lens == .meetings, let m = store.meetings {
                ScrollView { MeetingsView(summary: m, big: big, chartHeight: chartHeight).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if store.lens == .github {
                ScrollView { GitHubView(store: store, compact: !windowed).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if store.lens != .projects, let u = store.usage {
                UsageHeader(usage: u, big: big)
                TimeChart(usage: u, height: chartHeight)
                if windowed && u.lens == .pages {
                    Toggle("Group pages by site", isOn: $store.groupPages).toggleStyle(.switch).controlSize(.small)
                }
                ScrollView { UsageList(usage: u, groupPages: store.groupPages).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity, alignment: .top)
                if windowed {
                    Text("Time counts only while you were at the keyboard (input within the last 3 minutes). Sites and pages come from the browser address bar and window titles. Private or incognito windows are never recorded, only that a browser was open.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if let s = store.summary {
                TotalsHeader(summary: s, big: big)
                TimeChart(summary: s, height: chartHeight)
                projects(s)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }

            Divider()
            footer
        }
        .padding(windowed ? 24 : 16)
        .frame(width: windowed ? nil : 380, height: windowed ? nil : 580, alignment: .top)
        .frame(minWidth: windowed ? 560 : nil, maxWidth: windowed ? .infinity : nil,
               minHeight: windowed ? 620 : nil, maxHeight: windowed ? .infinity : nil, alignment: .top)
        .background(Color.clear)   // glass behind, in the panel and the window alike
        .onAppear { if windowed { store.refresh() } }
        // Turning the Claude tab off while it is shown goes back to the first tab.
        .onChange(of: limitsEnabled) { _, on in if !on && store.lens == .claude { store.lens = store.visibleLenses.first ?? .projects } }
    }

    private var missing: some View {
        VStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 26)).foregroundStyle(.secondary)
            Text("No data yet").font(.headline)
            Text("Tracking starts as soon as Timeglade has\nrun for a couple of minutes.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    @ViewBuilder
    private func projects(_ s: Summary) -> some View {
        let rows = s.projects.filter { $0.total > 0 }
        let scale = rows.map(\.total).max() ?? 1
        VStack(alignment: .leading, spacing: 10) {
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
                VStack(alignment: .leading, spacing: 14) {
                    if rows.isEmpty {
                        Text("Nothing tracked in this period yet").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(rows) { ProjectRow(project: $0, scale: scale, detailed: windowed) }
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
                    if windowed {
                        Button(action: onSettings) { Label("Settings", systemImage: "gearshape") }
                    } else {
                        Button(action: onPopOut) { Label("Window", systemImage: "macwindow") }
                    }
                    Spacer(minLength: 6)
                    GlobalShortcutHint()
                    Spacer(minLength: 6)
                    Menu {
                        Button(store.processing ? "Updating…" : "Update Now") { store.processNow() }.disabled(store.processing)
                        Button("Settings…", action: onSettings).keyboardShortcut(",", modifiers: .command)
                        Divider()
                        Button("Quit Timeglade") { NSApplication.shared.terminate(nil) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                .controlSize(.small)
            }
        }
    }
}
