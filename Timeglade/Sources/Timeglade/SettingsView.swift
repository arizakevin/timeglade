import AppKit
import ServiceManagement
import SwiftUI

/// The one Settings window (⌘,): General, Keyboard Shortcuts, then Timeglade's own sections, then Quit.
struct SettingsView: View {
    @ObservedObject var store: Store
    let shortcuts: ShortcutCenter
    let openSetup: () -> Void
    let openAbout: () -> Void
    /// Whether the menu-bar icon is on screen (set by the app delegate).
    let statusItemVisible: () -> Bool

    @AppStorage(ShortcutHints.key) private var showHints = true
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var accessibility = WindowSampler.accessibilityTrusted
    @State private var iconVisible = true
    @State private var message: String?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLaunchAtLogin))
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("Approve Timeglade in Login Items to finish.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                LabeledContent {
                    if accessibility {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Settings") { store.grantAccessibility() }
                    }
                } label: {
                    Text("Window titles (Accessibility)")
                    Text(accessibility
                         ? "Timeglade reads the front window's title and address to tell projects and sites apart."
                         : "Turn on Timeglade under Accessibility. Until then time is matched by app only.")
                }
                if !iconVisible {
                    LabeledContent {
                        Button("Open Settings") { SystemSettings.open(SystemSettings.menuBar) }
                    } label: {
                        Text("Menu bar icon is hidden")
                        Text("macOS is hiding Timeglade's icon. Allow it in Menu Bar settings, or use the shortcut below.")
                    }
                }
                Picker(selection: $store.periodMode) {
                    Text("Calendar").tag(PeriodMode.calendar)
                    Text("Rolling").tag(PeriodMode.rolling)
                } label: {
                    Text("Periods")
                    Text(store.periodMode == .calendar
                         ? "Week, Month and Year are this week, this month and this year. Compared with the same part of the previous one."
                         : "Week, Month and Year are the last 7 days, 30 days and 12 months, today included. Compared with the previous 7 days, 30 days or 12 months.")
                }
                .pickerStyle(.segmented)
                Button("Run Setup Again…", action: openSetup)
            }

            Section("Keyboard Shortcuts") {
                ForEach(GlobalShortcut.allCases) { shortcut in
                    ShortcutRow(shortcut: shortcut, center: shortcuts)
                }
                Toggle("Show shortcut hints in Timeglade", isOn: $showHints)
                DisclosureGroup("Inside Timeglade") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        ForEach(Self.appShortcuts, id: \.0) { keys, action in
                            GridRow {
                                Text(keys).monospaced().foregroundStyle(.secondary)
                                Text(action)
                            }
                        }
                    }
                    .font(.callout)
                    .padding(.vertical, 4)
                }
            }

            Section {
                ForEach(Lens.allCases) { lens in
                    Toggle(isOn: Binding(get: { store.isVisible(lens) }, set: { store.setVisible(lens, $0) })) {
                        Text(lens.title)
                        Text(Self.stops(lens))
                    }
                    .disabled(store.isVisible(lens) && store.visibleLenses.count == 1)
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text("A hidden tab also stops the data only it needs. Data already collected is kept.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Profiles") {
                Picker("Tracking as", selection: Binding(get: { store.activeProfile }, set: { store.setActiveProfile($0) })) {
                    Text("No profile").tag("")
                    ForEach(store.profiles, id: \.self) { Text($0).tag($0) }
                }
                ForEach(store.profiles, id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button("Delete…") { if ProfilePrompt.confirmDelete(name) { store.deleteProfile(name) } }
                            .buttonStyle(.borderless)
                    }
                }
                Button("New Profile…") { if let n = ProfilePrompt.askName() { store.addProfile(n) } }
            }

            Section("Status") {
                LabeledContent("Window sampling") { Text(samplingText).foregroundStyle(.secondary) }
                LabeledContent("Last update") {
                    HStack {
                        Text(store.health.lastProcessed.map { Fmt.ago($0) } ?? "Not yet").foregroundStyle(.secondary)
                        Button(store.processing ? "Updating…" : "Update Now") { store.processNow() }
                            .disabled(store.processing)
                    }
                }
                if AppPaths.usesClaudeCode {
                    LabeledContent("Claude Code logs") { Text(claudeText).foregroundStyle(.secondary) }
                }
                LabeledContent("GitHub") { Text(githubText).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            }

            Section {
                HStack {
                    Button("Show Data Folder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.dataDir]) }
                    Button("Edit Project Rules") { NSWorkspace.shared.open(AppPaths.config) }
                }
                if let message { Text(message).font(.callout) }
            } header: {
                Text("Data")
            } footer: {
                Text("Project rules (config.json) say which folders are projects and which window titles count for each. Timeglade reloads them every 10 minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button("About Timeglade…", action: openAbout)
            } header: {
                Text("About and Support")
            } footer: {
                Text("Help, the website and ways to support Timeglade. It’s free and open source, made by Kevin Ariza.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button("Quit Timeglade") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        // The form scrolls inside a window that fits the screen; the window controller sets its height.
        .frame(width: 480)
        .frame(minHeight: 320, maxHeight: .infinity)
        // Re-check while Settings is open, so changes made in System Settings show up on their own.
        .task {
            while !Task.isCancelled {
                accessibility = WindowSampler.accessibilityTrusted
                loginStatus = SMAppService.mainApp.status
                iconVisible = statusItemVisible()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        .onAppear { if store.isVisible(.github), case .idle = store.github { store.loadGitHub() } }
    }

    static let appShortcuts: [(String, String)] = [
        ("⌘,", "Settings"),
        ("⌘W", "Close the window"),
        ("⌘Q", "Quit Timeglade"),
        ("Esc", "Close the menu-bar panel"),
    ]

    static func stops(_ lens: Lens) -> String {
        switch lens {
        case .projects: AppPaths.usesClaudeCode
            ? "Hiding it stops reading Claude Code logs and building project time. The time in the menu bar goes away."
            : "Hiding it stops building project time. The time in the menu bar goes away."
        case .apps: "Hiding it stops counting time per app."
        case .sites: "Hiding it stops reading the browser address bar and refreshing site icons."
        case .pages: "Hiding it stops recording page titles. Shown in the window only."
        case .meetings: "Hiding it stops checking whether your microphone is in use."
        case .github: "Hiding it stops asking GitHub for your activity."
        }
    }

    private var samplingText: String {
        let f = Features(hidden: Set(store.hiddenLenses.map(\.rawValue)))
        if !f.sampling { return "Paused: every tab that uses it is hidden" }
        if store.health.sampling { return "Every 5 s" }
        guard let last = store.health.lastSample else { return "Starting…" }
        return "Waiting (last sample \(Fmt.ago(last)))"
    }

    private var claudeText: String {
        guard store.isVisible(.projects) else { return "Off: the Projects tab is hidden" }
        let roots = AppPaths.claudeLogRoots(extra: EngineConfig.load().claudeLogDirs)
        return roots.count == 1 ? "Reading ~/.claude/projects" : "Reading \(roots.count) log folders"
    }

    private var githubText: String {
        guard store.isVisible(.github) else { return "Off: the GitHub tab is hidden" }
        switch store.github {
        case .idle: return "Not checked yet"
        case .loading: return "Checking…"
        case .ready(let s): return "Connected · updated \(Fmt.ago(s.fetchedAt))"
        case .notConnected(let why): return why
        case .failed(let why): return "Failed: \(why)"
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        store.setLaunchAtLogin(on)
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// Panes of System Settings (`x-apple.systempreferences:` + pane).
enum SystemSettings {
    static let accessibility = "com.apple.preference.security?Privacy_Accessibility"
    static let menuBar = "com.apple.ControlCenter-Settings.extension"

    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}

/// On/off switch, recorder and reset for one global shortcut.
private struct ShortcutRow: View {
    let shortcut: GlobalShortcut
    let center: ShortcutCenter
    @AppStorage private var enabled: Bool

    init(shortcut: GlobalShortcut, center: ShortcutCenter) {
        self.shortcut = shortcut
        self.center = center
        _enabled = AppStorage(wrappedValue: true, shortcut.enabledKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Toggle(shortcut.title, isOn: $enabled)
                    .onChange(of: enabled) { center.apply() }
                Spacer()
                ShortcutRecorder(shortcut: shortcut, center: center).disabled(!enabled)
                Button {
                    shortcut.resetToDefault()
                    center.apply()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Reset to \(shortcut.defaultDisplay)")
            }
            Text(center.conflicts.contains(shortcut)
                 ? "Another app already uses this combination. Pick a different one."
                 : "Works from any app.")
                .font(.caption)
                .foregroundStyle(center.conflicts.contains(shortcut) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let makeView: () -> SettingsView
    /// Called when the window opens and closes, so the app can show or hide its Dock icon.
    var onVisibilityChange: () -> Void = {}

    init(makeView: @escaping () -> SettingsView) {
        self.makeView = makeView
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func close() { window?.close() }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: makeView())
            hosting.sizingOptions = []          // the window decides the height, not the (long) form
            let window = NSWindow(contentViewController: hosting)
            window.title = "Timeglade Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.contentMinSize = NSSize(width: 480, height: 320)
            window.contentMaxSize = NSSize(width: 480, height: 10_000)
            window.isReleasedWhenClosed = false
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { DispatchQueue.main.async { self?.onVisibilityChange() } }
            }
            self.window = window
        }
        // Every time: on the screen the user is working on, even if Settings was already open elsewhere.
        if let window {
            // 680 pt tall, or less on a small screen, so the whole window (title bar included) is on screen.
            let free = WindowPlacement.pointerScreen?.visibleFrame.height ?? 800
            window.setContentSize(NSSize(width: 480, height: min(680, free - 80)))
            WindowPlacement.center(window)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        onVisibilityChange()
    }
}
