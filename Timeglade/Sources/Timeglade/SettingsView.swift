import AppKit
import ServiceManagement
import SwiftUI

enum SettingsTab: Int, CaseIterable {
    case general, tracking, profiles, shortcuts, data, claude, about

    var title: String {
        switch self {
        case .general: "General"
        case .tracking: "Tracking"
        case .profiles: "Profiles"
        case .shortcuts: "Shortcuts"
        case .data: "Data"
        case .claude: "Claude"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .tracking: "checklist"
        case .profiles: "person.crop.circle"
        case .shortcuts: "keyboard"
        case .data: "externaldrive"
        case .claude: "gauge.with.dots.needle.50percent"
        case .about: "info.circle"
        }
    }
}

/// One tab of the Settings window (⌘,): toolbar tabs, like Sitekeep's and Chocolate's, each a short grouped form.
struct SettingsView: View {
    let tab: SettingsTab
    @ObservedObject var store: Store
    let shortcuts: ShortcutCenter
    let openSetup: () -> Void
    /// Whether the menu-bar icon is on screen (set by the app delegate).
    let statusItemVisible: () -> Bool
    /// Claude usage limits, for the status line in the Claude tab.
    var limits: ClaudeLimits? = nil

    @AppStorage(ShortcutHints.key) private var showHints = true
    @AppStorage(LimitsSettings.enabledKey) private var limitsEnabled = false
    @AppStorage(LimitsSettings.menuBarKey) private var limitsMenuBar = LimitsSettings.MenuBarStyle.off.rawValue
    @AppStorage(LimitsSettings.commandKey) private var limitsCommand = LimitsSettings.defaultCommand
    @AppStorage(LimitsSettings.stateDirKey) private var limitsStateDir = LimitsSettings.defaultStateDir
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var accessibility = WindowSampler.accessibilityTrusted
    @State private var iconVisible = true

    var body: some View {
        switch tab {
        case .general:
            Form { generalTab }
                .formStyle(.grouped)
                // Re-check while the tab is open, so changes made in System Settings show up on their own.
                .task {
                    while !Task.isCancelled {
                        accessibility = WindowSampler.accessibilityTrusted
                        loginStatus = SMAppService.mainApp.status
                        iconVisible = statusItemVisible()
                        try? await Task.sleep(for: .seconds(1.5))
                    }
                }
        case .tracking: Form { trackingTab }.formStyle(.grouped)
        case .profiles: Form { profilesTab }.formStyle(.grouped)
        case .shortcuts: Form { shortcutsTab }.formStyle(.grouped)
        case .data:
            Form { dataTab }
                .formStyle(.grouped)
                .onAppear { if store.isVisible(.github), case .idle = store.github { store.loadGitHub() } }
        case .claude: Form { claudeTab }.formStyle(.grouped)
        case .about: AboutView()
        }
    }

    // MARK: Claude

    @ViewBuilder private var claudeTab: some View {
        Section {
            Toggle(isOn: $limitsEnabled) {
                Text("Show Claude usage limits")
                Text("Adds a Claude tab with a gauge per plan limit, a chart of the last hours and when the hand-off level comes.")
            }
            Picker(selection: $limitsMenuBar) {
                ForEach(LimitsSettings.MenuBarStyle.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                Text("In the menu bar")
                Text("Next to today's time. The warning sign shows from the warn level on.")
            }
            .disabled(!limitsEnabled)
            if limitsEnabled, let limits {
                LabeledContent("Status") { LimitsStatusText(limits: limits) }
            }
        } footer: {
            Text("Off by default. Timeglade only reads what claude-handoff saves; it changes nothing.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section {
            TextField("Command", text: $limitsCommand, prompt: Text(LimitsSettings.defaultCommand))
            TextField("Data folder", text: $limitsStateDir, prompt: Text(LimitsSettings.defaultStateDir))
            Button("Use Defaults") {
                limitsCommand = LimitsSettings.defaultCommand
                limitsStateDir = LimitsSettings.defaultStateDir
            }
        } header: {
            Text("claude-handoff")
        } footer: {
            Text("The command gives the pace and projected times (claude-handoff project). The data folder holds latest/*.json and history.jsonl. Without the command, Timeglade still shows the last readings.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(!limitsEnabled)
    }

    // MARK: General

    @ViewBuilder private var generalTab: some View {
        Section {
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
                    Text("macOS is hiding Timeglade's icon. Allow it in Menu Bar settings, or open Timeglade with its shortcut.")
                }
            }
        }

        Section {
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
        }

        Section {
            Button("Run Setup Again…", action: openSetup)
            Button("Quit Timeglade") { NSApp.terminate(nil) }
        }
    }

    // MARK: Tracking

    @ViewBuilder private var trackingTab: some View {
        Section {
            ForEach(Lens.tracked) { lens in
                Toggle(isOn: Binding(get: { store.isVisible(lens) }, set: { store.setVisible(lens, $0) })) {
                    Text(lens.title)
                    Text(Self.stops(lens))
                }
                .disabled(store.isVisible(lens) && store.visibleLenses.count == 1)
            }
        } header: {
            Text("Tabs in Timeglade")
        } footer: {
            Text("A hidden tab also stops the data only it needs. Data already collected is kept.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Profiles

    @ViewBuilder private var profilesTab: some View {
        Section {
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
        } footer: {
            Text("Pick a profile to tag the time you record from then on, for example Work or Personal. Every tab can then show one profile.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Shortcuts

    @ViewBuilder private var shortcutsTab: some View {
        Section("From Any App") {
            ForEach(GlobalShortcut.allCases) { shortcut in
                ShortcutRow(shortcut: shortcut, center: shortcuts)
            }
            Toggle("Show shortcut hints in Timeglade", isOn: $showHints)
        }

        Section("Inside Timeglade") {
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

    // MARK: Data

    @ViewBuilder private var dataTab: some View {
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
        } header: {
            Text("Data")
        } footer: {
            Text("Project rules (config.json) say which folders are projects and which window titles count for each. Timeglade reloads them every 10 minutes.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
        case .claude: "Shown when Settings › Claude is on."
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
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private static let contentSize = NSSize(width: 520, height: 560)
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    /// The tab on screen when Settings last closed; it opens there again.
    private var lastTab = SettingsTab.general
    private let makeView: (SettingsTab) -> SettingsView
    /// Called when the window opens and closes, so the app can show or hide its Dock icon.
    var onVisibilityChange: () -> Void = {}

    init(makeView: @escaping (SettingsTab) -> SettingsView) {
        self.makeView = makeView
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func close() { window?.close() }

    /// Opens Settings, on `tab` if given.
    func show(tab: SettingsTab? = nil) {
        let window = self.window ?? makeWindow()
        if let tab { tabs?.selectedTabViewItemIndex = tab.rawValue }
        // Every time: on the screen the user is working on, even if Settings was already open elsewhere.
        WindowPlacement.center(window)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        onVisibilityChange()
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        // No crossfade: during it AppKit can leave a blurred toolbar-high band over the incoming tab's first rows.
        tabs.transitionOptions = [.allowUserInteraction]
        for tab in SettingsTab.allCases {
            let hosting = NSHostingController(rootView: makeView(tab))
            hosting.sizingOptions = []          // every tab has the same size; a longer form scrolls
            hosting.preferredContentSize = Self.contentSize
            hosting.title = tab.title
            let item = NSTabViewItem(viewController: hosting)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        tabs.selectedTabViewItemIndex = lastTab.rawValue
        self.tabs = tabs
        let window = NSWindow(contentViewController: tabs)
        window.title = "Timeglade Settings"
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        if let index = tabs?.selectedTabViewItemIndex, let tab = SettingsTab(rawValue: index) { lastTab = tab }
        window?.discardContentAfterClose()
        window = nil
        tabs = nil
        DispatchQueue.main.async { [weak self] in self?.onVisibilityChange() }
    }

    /// Developer check (`--snapshot-settings folder`): writes each tab to a PNG.
    func snapshot(to folder: URL) {
        for tab in SettingsTab.allCases {
            show(tab: tab)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            guard let window else { return }
            // A real capture of the window: drawing the view by hand misses the toolbar's selected tab. Needs Screen Recording.
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                                 folder.appendingPathComponent("settings-\(tab.title.lowercased()).png").path]
            try? capture.run()
            capture.waitUntilExit()
        }
    }
}
