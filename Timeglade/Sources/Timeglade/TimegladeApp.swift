import SwiftUI
import AppKit
import Combine

/// Plain AppKit entry point: no SwiftUI scene, so macOS never opens a blank Settings window
/// when the app is launched again while it is already running.
@main
enum TimegladeMain {
    @MainActor static var delegate: AppDelegate?

    @MainActor static func main() {
        let args = CommandLine.arguments
        // `Timeglade --snapshot out.png [day|week|month|year|all] [history]` renders the UI to a PNG and exits.
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
            let store = Store()
            let period = args.dropFirst(i + 2).compactMap { Period(rawValue: $0) }.first ?? .week
            if let lens = args.dropFirst(i + 2).compactMap({ Lens(rawValue: $0) }).first { store.lens = lens }
            Snapshot.render(store: store, to: args[i + 1], period: period, history: args.contains("history"))
            exit(0)
        }
        // `Timeglade --snapshot-settings folder` writes each Settings tab to a PNG and exits.
        if let i = args.firstIndex(of: "--snapshot-settings"), args.count > i + 1 {
            _ = NSApplication.shared
            GlobalShortcut.registerDefaults()
            let store = Store(), shortcuts = ShortcutCenter(actions: [:])
            let settings = SettingsWindowController {
                SettingsView(tab: $0, store: store, shortcuts: shortcuts, openSetup: {}, statusItemVisible: { true })
            }
            settings.snapshot(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `Timeglade --snapshot-limits out.png <data folder> <command>` renders the Claude limits panel to a PNG and exits.
        if let i = args.firstIndex(of: "--snapshot-limits"), args.count > i + 3 {
            Snapshot.renderLimits(to: args[i + 1], stateDir: args[i + 2], command: args[i + 3])
            exit(0)
        }
        if args.contains("--test-ingest") { SelfTest.ingest(args); exit(0) }
        if args.contains("--test-ticks") { SelfTest.ticks(args); exit(0) }
        if args.contains("--test-live") { SelfTest.live(args); exit(0) }
        if args.contains("--test-rollup") { SelfTest.rollup(); exit(0) }
        if args.contains("--test-icons") { SelfTest.icons(); exit(0) }
        if args.contains("--test-github") { SelfTest.github(); exit(0) }
        if args.contains("--test-meetings") { SelfTest.meetingRules(); exit(0) }
        // `--test-import old new` copies a Pairclock data folder the way the first launch does.
        if let i = args.firstIndex(of: "--test-import"), args.count > i + 2 {
            let old = URL(fileURLWithPath: args[i + 1]), new = URL(fileURLWithPath: args[i + 2])
            let ok = LegacyImport.needsImport(from: old, to: new) && LegacyImport.copyData(from: old, to: new)
            print(ok ? "imported" : "not imported")
            exit(ok ? 0 : 1)
        }
        if args.contains("--test-shortcuts") { exit(ShortcutTest.run() ? 0 : 1) }
        if args.contains("--test-periods") { exit(PeriodTest.run() ? 0 : 1) }


        // A bare dev binary (swift build output, not inside an .app) must never start as a second menu-bar instance.
        guard Bundle.main.bundleIdentifier != nil else {
            print("This is not running from an app bundle. Use build.sh --install, or one of the --test-* / --snapshot flags.")
            exit(2)
        }
        // Only one copy of the installed app: if another is already running, hand over to it (it shows its window,
        // as for any manual launch) and quit this one.
        let me = ProcessInfo.processInfo.processIdentifier
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
            .first(where: { $0.processIdentifier != me && !$0.isTerminated }) {
            let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                                targetDescriptor: NSAppleEventDescriptor(processIdentifier: other.processIdentifier),
                                                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            _ = try? reopen.sendEvent(options: [.noReply], timeout: 2)
            Log.app.notice("Another Timeglade (pid \(other.processIdentifier)) is running; handed over and quit")
            exit(0)
        }

        let app = NSApplication.shared
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var engine: Engine?
    private var store: Store?
    private let limits = ClaudeLimits()
    private var controller: StatusItemController?
    private var historyWindow: NSWindow?
    private var shortcuts: ShortcutCenter?
    private var settings: SettingsWindowController?
    private var setup: SetupWindowController?
    private var bag = Set<AnyCancellable>()

    func applicationWillFinishLaunching(_ notification: Notification) {
        if !LegacyImport.run() {
            let alert = NSAlert()
            alert.messageText = "Timeglade couldn't bring your history over from Pairclock"
            alert.informativeText = "Your history is safe in the Pairclock folder. Open Timeglade again to retry."
            alert.addButton(withTitle: "Quit")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            exit(1)
        }
        GlobalShortcut.registerDefaults()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchedAtLogin = Self.wasLaunchedAsLoginItem()
        Log.app.notice("Timeglade launched \(launchedAtLogin ? "at login" : "by hand", privacy: .public)")
        let engine = Engine()
        let store = Store(engine: engine)
        self.engine = engine
        self.store = store
        engine.start()
        IconStore.shared.start()
        Updater.shared.start()

        let controller = StatusItemController(
            symbol: "timer", title: " " + store.todayText, size: NSSize(width: 380, height: 580),
            content: MainView(store: store, limits: limits, onPopOut: { [weak self] in self?.openWindow() },
                              onSettings: { [weak self] in self?.openSettings() }),
            makeMenu: { [weak self] in self?.buildMenu() ?? NSMenu() })
        controller.onWillShow = { [limits] in store.refresh(); limits.refresh() }
        self.controller = controller

        // Global shortcuts (⌃⌥⌘T panel, ⌃⌥⇧⌘T window by default; editable in Settings).
        let shortcuts = ShortcutCenter(actions: [
            .panel: { [weak controller] in controller?.togglePopover() },
            .window: { [weak self] in self?.openWindow() },
        ])
        shortcuts.apply()
        self.shortcuts = shortcuts

        let settings = SettingsWindowController { [weak self, weak controller] tab in
            SettingsView(tab: tab, store: store, shortcuts: shortcuts,
                         openSetup: { self?.openSetup() },
                         statusItemVisible: { controller?.isStatusItemVisible ?? false },
                         limits: self?.limits)
        }
        settings.onVisibilityChange = { [weak self] in self?.updateActivationPolicy() }
        self.settings = settings

        let setup = SetupWindowController(store: store, openWindow: { [weak self] in self?.openWindow() })
        setup.statusItemVisible = { [weak controller] in controller?.isStatusItemVisible ?? false }
        setup.onClose = { [weak self] in self?.updateActivationPolicy() }
        self.setup = setup

        installMainMenu()

        // Today's time, plus the Claude limit when that is turned on (Settings › Claude).
        Publishers.Merge3(store.$todayTotal.map { _ in () },
                          limits.$state.map { _ in () },
                          NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateTitle() }
            .store(in: &bag)

        // Developer check: TIMEGLADE_DEBUG_OPEN=<tab> opens the window on that tab at launch (used to measure CPU per tab).
        if let name = ProcessInfo.processInfo.environment["TIMEGLADE_DEBUG_OPEN"], let lens = Lens(rawValue: name) {
            store.lens = lens
            DispatchQueue.main.async { [weak self] in self?.openWindow() }
        } else if !launchedAtLogin {
            // Opened by hand (Finder, Spotlight): show a window, since the menu-bar icon can hide behind the notch.
            // At login stay quiet in the menu bar.
            DispatchQueue.main.async { [weak self] in self?.showMainOrSetup() }
        }
    }

    private func updateTitle() {
        guard let store, let controller else { return }
        let extra = limits.menuBarText
        controller.setTitle([store.todayText, extra].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    func applicationWillTerminate(_ notification: Notification) { engine?.shutdown() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Timeglade again (Finder, Spotlight, Dock icon) shows the window, or setup if it never ran.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainOrSetup()
        return false
    }

    private func showMainOrSetup() {
        if SetupModel.isCompleted { openWindow() } else { setup?.show() }
    }

    /// Run Setup Again: clear the screen of Timeglade's other windows first, so setup stands alone.
    private func openSetup() {
        controller?.closePopover()
        settings?.close()
        historyWindow?.close()
        setup?.show()
    }

    private static func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    @objc func openSettings() {
        controller?.closePopover()
        settings?.show()
    }

    /// About is a tab of Settings.
    @objc func openAbout() {
        controller?.closePopover()
        settings?.show(tab: .about)
    }

    /// The same view as the popover, in a resizable window.
    @objc func openWindow() {
        guard let store else { return }
        controller?.closePopover()
        if historyWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.contentView = glassBacked(MainView(store: store, windowed: true, limits: limits, onSettings: { [weak self] in self?.openSettings() }),
                                        size: NSSize(width: 760, height: 760), radius: 0)
            w.titlebarAppearsTransparent = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.title = "Timeglade"
            w.isReleasedWhenClosed = false
            w.delegate = self
            // Restore where the user left it; the first time, center on the screen they are working on.
            if !w.setFrameUsingName("TimegladeWindow") { WindowPlacement.center(w) }
            w.setFrameAutosaveName("TimegladeWindow")
            historyWindow = w
        }
        if let historyWindow { WindowPlacement.keepOnScreen(historyWindow) }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // The window is still on screen during this call.
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    /// Dock icon and menu bar only while one of Timeglade's windows is open; otherwise a menu-bar-only app.
    func updateActivationPolicy() {
        let anyWindow = (historyWindow?.isVisible ?? false) || (settings?.isVisible ?? false) || (setup?.isVisible ?? false)
        NSApp.setActivationPolicy(anyWindow ? .regular : .accessory)
    }

    /// The menu bar shows only while a window is open, but the menu always supplies ⌘, ⌘W, ⌘Q and editing keys.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Timeglade", action: #selector(openAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Timeglade", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Timeglade", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fileItem = NSMenuItem()
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Timeglade", action: #selector(openWindow), keyEquivalent: "0").target = self
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    /// Right-click menu on the menu-bar icon.
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        guard let store, let controller else { return menu }
        menu.addItem(.header("Today: \(store.todayText)"))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Open Timeglade") { controller.showPopover() })
        menu.addItem(ClosureMenuItem("Open in Window") { [weak self] in self?.openWindow() })

        let periods = NSMenu()
        for p in Period.allCases where p != .all {
            periods.addItem(ClosureMenuItem(p.title, checked: store.period == p) {
                store.period = p
                controller.showPopover()
            })
        }
        let periodItem = NSMenuItem(title: "Show Period", action: nil, keyEquivalent: "")
        periodItem.submenu = periods
        menu.addItem(periodItem)
        menu.addItem(.separator())
        let profileMenu = NSMenu()
        profileMenu.addItem(ClosureMenuItem("No profile", checked: store.activeProfile.isEmpty) { store.setActiveProfile("") })
        for p in store.profiles {
            profileMenu.addItem(ClosureMenuItem(p, checked: store.activeProfile == p) { store.setActiveProfile(p) })
        }
        profileMenu.addItem(.separator())
        profileMenu.addItem(ClosureMenuItem("New Profile…") { if let n = ProfilePrompt.askName() { store.addProfile(n) } })
        let profileItem = NSMenuItem(title: "Tracking as: \(store.activeProfile.isEmpty ? "no profile" : store.activeProfile)", action: nil, keyEquivalent: "")
        profileItem.submenu = profileMenu
        menu.addItem(profileItem)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(store.processing ? "Updating…" : "Update Now", enabled: !store.processing) { store.processNow() })
        menu.addItem(ClosureMenuItem("Settings…", key: ",") { [weak self] in self?.openSettings() })
        menu.addItem(ClosureMenuItem("About Timeglade") { [weak self] in self?.openAbout() })
        if Updater.shared.isAvailable {
            menu.addItem(ClosureMenuItem("Check for Updates…") { Updater.shared.checkForUpdates() })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Quit Timeglade", key: "q") { NSApp.terminate(nil) })
        return menu
    }
}
