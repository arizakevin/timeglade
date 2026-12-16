import AppKit
import ServiceManagement
import SwiftUI

/// State of the first-launch setup: what to track and the permissions that need a trip to System Settings.
@MainActor
@Observable
final class SetupModel {
    enum Step: Int, CaseIterable {
        case welcome, track, permissions, done
    }

    static let completedKey = "setup.completedVersion"
    static let currentVersion = 1
    static var isCompleted: Bool { UserDefaults.standard.integer(forKey: completedKey) >= currentVersion }

    var step: Step = .welcome

    @ObservationIgnored let store: Store
    /// Set by the app delegate: whether the menu-bar icon is actually on screen.
    @ObservationIgnored var statusItemVisible: () -> Bool = { false }
    /// Set by the window controller: shows the setup window in front of the other apps.
    @ObservationIgnored var bringForward: () -> Void = {}

    init(store: Store) {
        self.store = store
    }

    func markCompleted() {
        UserDefaults.standard.set(Self.currentVersion, forKey: Self.completedKey)
        Log.app.notice("Setup completed (version \(Self.currentVersion))")
    }
}

// MARK: - Views

struct SetupView: View {
    @Bindable var model: SetupModel
    let openWindow: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case .welcome: WelcomeStep()
                case .track: TrackStep(store: model.store)
                case .permissions: PermissionsStep(model: model)
                case .done: DoneStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 16)

            Divider()
            HStack {
                if model.step != .welcome {
                    Button("Back") { move(-1) }
                }
                Spacer()
                switch model.step {
                case .welcome: Button("Get Started") { move(1) }.keyboardShortcut(.defaultAction)
                case .done:
                    Button("Open Timeglade") {
                        model.markCompleted()
                        close()
                        openWindow()
                    }
                    Button("Finish") {
                        model.markCompleted()
                        close()
                    }
                    .keyboardShortcut(.defaultAction)
                default: Button("Continue") { move(1) }.keyboardShortcut(.defaultAction)
                }
            }
            .overlay { StepDots(current: model.step) }   // centered in the window, whatever buttons are beside it
            .padding(16)
        }
        .frame(width: 640, height: 560)
    }

    private func move(_ delta: Int) {
        guard let next = SetupModel.Step(rawValue: model.step.rawValue + delta) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { model.step = next }
    }
}

private struct StepDots: View {
    let current: SetupModel.Step

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SetupModel.Step.allCases, id: \.self) { step in
                Circle()
                    .fill(step == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current.rawValue + 1) of \(SetupModel.Step.allCases.count)")
    }
}

private struct StepHeader: View {
    let symbol: String
    let title: String
    let subtitle: String
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            Image(systemName: symbol).font(.system(size: compact ? 24 : 34)).foregroundStyle(.tint)
            Text(title).font(compact ? .title.bold() : .largeTitle.bold())
            Text(subtitle).font(compact ? .body : .title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, compact ? 12 : 18)
    }
}

private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 14) {
        Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 30)
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(symbol: "timer", title: "Welcome to Timeglade",
                       subtitle: "Hours per project, counted for you while you work.")
            VStack(alignment: .leading, spacing: 18) {
                point("keyboard", "Your time at the keyboard",
                      "When a project is in front and you're typing or clicking, its time is counted. Step away and it stops.")
                point("square.grid.2x2", "Apps, sites and meetings",
                      "See the same days by app, by website or in calls. Private browser windows are never recorded.")
                point("lock", "Stays on this Mac",
                      "Everything is kept in a local database. Window titles are deleted after 30 days.")
            }
        }
    }
}

private struct TrackStep: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(symbol: "slider.horizontal.3", title: "What to track",
                       subtitle: "Each tab has its own data source. Turn off what you don't need and Timeglade stops collecting it. You can change this later in Settings.",
                       compact: true)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Lens.tracked) { lens in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(lens.title).fontWeight(.semibold)
                                Text(Self.what(lens)).font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(get: { store.isVisible(lens) }, set: { store.setVisible(lens, $0) }))
                                .toggleStyle(.switch).labelsHidden()
                                .disabled(store.isVisible(lens) && store.visibleLenses.count == 1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    static func what(_ lens: Lens) -> String {
        switch lens {
        case .projects: AppPaths.usesClaudeCode
            ? "Active and background time per project, from the front window and the Claude Code logs."
            : "Time per project, from the window in front."
        case .apps: "Time at the computer per app."
        case .sites: "Time per website, from the browser's address bar."
        case .pages: "Time per page title (in the window)."
        case .meetings: "Calls, calendar and messaging. Checks whether the microphone is in use; that needs no permission."
        case .github: "Commits, pull requests and reviews, through the GitHub CLI (gh) you're already signed in with."
        case .claude: "Claude plan usage limits, from claude-handoff."
        }
    }
}

private struct PermissionsStep: View {
    @Bindable var model: SetupModel
    @State private var accessibility = WindowSampler.accessibilityTrusted
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var iconVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(symbol: "checklist", title: "Permissions",
                       subtitle: "Timeglade checks each one and ticks it when it's on.", compact: true)
            VStack(spacing: 6) {
                item(on: accessibility, symbol: "macwindow", title: "Window titles (Accessibility)",
                     reason: "Lets Timeglade read the front window's title and address, to tell projects and sites apart. Without it time is matched by app only.") {
                    Button("Open Settings") { model.store.grantAccessibility() }
                }
                item(on: iconVisible, symbol: "menubar.rectangle", title: "Menu bar icon",
                     reason: "Timeglade's \(Image(systemName: "timer")) icon and today's time. If macOS hid it, allow Timeglade in Menu Bar settings.") {
                    Button("Open Settings") { SystemSettings.open(SystemSettings.menuBar) }
                }
                item(on: launchAtLogin, symbol: "power", title: "Launch at login",
                     reason: "Tracking only runs while Timeglade is open, so start it after every restart.", alwaysShowsActions: true) {
                    Toggle("", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)).toggleStyle(.switch).labelsHidden()
                }
            }
            Text("If Window titles stays unticked after you turn Timeglade on, quit and reopen Timeglade.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.top, 12)
        }
        // Re-check while the step is showing, so changes made in System Settings appear on their own.
        .task {
            while !Task.isCancelled {
                let trusted = WindowSampler.accessibilityTrusted
                // System Settings is in front at this point: come back to show the tick and the Continue button.
                if trusted, !accessibility { model.bringForward() }
                accessibility = trusted
                launchAtLogin = SMAppService.mainApp.status == .enabled
                iconVisible = model.statusItemVisible()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func item(on: Bool, symbol: String, title: String, reason: LocalizedStringKey, alwaysShowsActions: Bool = false,
                      @ViewBuilder actions: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : symbol)
                .font(.title3)
                .foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                Text(reason).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if on, !alwaysShowsActions {
                Text("On").font(.subheadline.weight(.medium)).foregroundStyle(.green)
            } else {
                actions().controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        model.store.setLaunchAtLogin(enabled)
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

private struct DoneStep: View {
    @AppStorage(GlobalShortcut.panel.enabledKey) private var panelOn = true
    @AppStorage(GlobalShortcut.panel.displayKey) private var panelKeys = GlobalShortcut.panel.defaultDisplay
    @AppStorage(GlobalShortcut.window.enabledKey) private var windowOn = true
    @AppStorage(GlobalShortcut.window.displayKey) private var windowKeys = GlobalShortcut.window.defaultDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(symbol: "checkmark.seal", title: "You're set",
                       subtitle: "Timeglade is tracking now. Ways to see your time:")
            VStack(alignment: .leading, spacing: 18) {
                point("timer", "Click the menu bar icon", "Today's time is next to it. Click for the week by project; right-click for more.")
                if panelOn {
                    point("command", "Press \(panelKeys), from any app", "Opens or closes the same panel, even when the icon is hidden behind the notch.")
                }
                if windowOn {
                    point("macwindow", "Press \(windowKeys), from any app", "Opens the Timeglade window, with all-time totals and the Pages tab.")
                }
            }
            Text("Change or turn off these shortcuts in Settings › Shortcuts (⌘,). You can run this setup again from Settings too.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
        }
    }
}

// MARK: - Window

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: Store
    private let openWindow: () -> Void
    /// Whether the menu-bar icon is on screen (set by the app delegate).
    var statusItemVisible: () -> Bool = { false }
    /// Called after the window closes, so the app can hide its Dock icon again.
    var onClose: () -> Void = {}

    init(store: Store, openWindow: @escaping () -> Void) {
        self.store = store
        self.openWindow = openWindow
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let model = SetupModel(store: store)
            model.statusItemVisible = statusItemVisible
            model.bringForward = { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.window?.makeKeyAndOrderFront(nil)
            }
            let view = SetupView(model: model, openWindow: openWindow, close: { [weak self] in self?.window?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Set Up Timeglade"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            self.window = window
        }
        // Size first (SwiftUI sizes the window lazily), then center on the screen with the pointer.
        window?.setContentSize(NSSize(width: 640, height: 560))
        if let window { WindowPlacement.center(window) }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.discardContentAfterClose()
        window = nil
        DispatchQueue.main.async { [weak self] in self?.onClose() }
    }
}
