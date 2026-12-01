import SwiftUI
import AppKit

enum ProfilePrompt {
    /// Asks for a name in a small dialog.
    @MainActor
    static func askName() -> String? {
        let alert = NSAlert()
        alert.messageText = "New profile"
        alert.informativeText = "Time is tagged with the active profile, so you can filter every view by it (for example Job, Personal, Freelance, Gaming)."
        alert.addButton(withTitle: "Create and switch")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Profile name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    @MainActor
    static func confirmDelete(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete the profile \u{201C}\(name)\u{201D}?"
        alert.informativeText = "Time already recorded under it is kept and still shows when all profiles are shown."
        // Return cancels: a delete never runs on Return.
        alert.addButton(withTitle: "Delete").keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Left: which profile new time is tagged with. Right: which profile the views show.
struct ProfileBar: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Section("Tracking as") {
                    Button { store.setActiveProfile("") } label: { Label("No profile", systemImage: store.activeProfile.isEmpty ? "checkmark" : "") }
                    ForEach(store.profiles, id: \.self) { p in
                        Button { store.setActiveProfile(p) } label: { Label(p, systemImage: store.activeProfile == p ? "checkmark" : "") }
                    }
                }
                Divider()
                Button("New profile…") { if let n = ProfilePrompt.askName() { store.addProfile(n) } }
                if !store.profiles.isEmpty {
                    Menu("Delete profile") {
                        ForEach(store.profiles, id: \.self) { p in
                            Button(p, role: .destructive) { if ProfilePrompt.confirmDelete(p) { store.deleteProfile(p) } }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(store.activeProfile.isEmpty ? Color.secondary.opacity(0.5) : Theme.color(for: store.activeProfile)).frame(width: 7, height: 7)
                    Text("Tracking as ").font(.system(size: 11)).foregroundStyle(.secondary)
                        + Text(store.activeProfile.isEmpty ? "no profile" : store.activeProfile).font(.system(size: 11, weight: .semibold))
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()

            Spacer(minLength: 4)

            Menu {
                Picker("Show", selection: $store.filterProfile) {
                    Text("All profiles").tag(String?.none)
                    Text("No profile").tag(String?.some(""))
                    ForEach(store.profiles, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle\(store.filterProfile == nil ? "" : ".fill")").font(.system(size: 11))
                    Text(store.filterProfile.map { $0.isEmpty ? "No profile" : $0 } ?? "All profiles").font(.system(size: 11))
                }
                .foregroundStyle(store.filterProfile == nil ? Color.secondary : Theme.active)
            }
            .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        }
    }
}

struct MeetingIcon: View {
    let service: String
    var size: CGFloat = 20
    var body: some View {
        let ic = MeetingRules.icons[service]
        if let app = ic?.app, IconStore.shared.hasApp(app) { AppIconView(name: app, size: size) }
        else if let host = ic?.host { SiteIconView(label: host, size: size) }
        else { SiteIconView(label: service, size: size) }
    }
}

/// Time on calls and meetings, in the calendar, and in messaging apps.
struct MeetingsView: View {
    let summary: MeetingsSummary
    var big: CGFloat = 34
    var chartHeight: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.duration(summary.meetingTotal, empty: "0m"))
                        .font(.system(size: big, weight: .semibold, design: .rounded)).monospacedDigit()
                    Spacer()
                    Text(Fmt.range(period: summary.period, interval: summary.interval)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                LegendDot(color: Theme.active, text: "In meetings and calls")
            }
            TimeChart(meetings: summary, height: chartHeight)
            ForEach(summary.groups) { g in section(g) }
            Text("A call counts while your microphone is in use during a Zoom, Teams, FaceTime or Webex call, or a Meet/Teams tab in front. Calendar and messaging count while you're at the keyboard.")
                .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ g: MeetingGroup) -> some View {
        let scale = g.rows.map(\.seconds).max() ?? 1
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(g.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.duration(g.total, empty: "0m")).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
            if g.rows.isEmpty { Text("Nothing recorded in this period").font(.system(size: 11)).foregroundStyle(.tertiary) }
            ForEach(g.rows) { r in
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        MeetingIcon(service: r.label)
                        Text(r.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(Fmt.duration(r.seconds)).font(.system(size: 13)).monospacedDigit()
                    }
                    SplitBar(active: r.seconds, background: 0, scale: scale)
                }
            }
        }
    }
}
