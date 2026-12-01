import SwiftUI
import AppKit
import Combine

/// Plain AppKit entry point: no SwiftUI scene, so macOS never opens a blank Settings window
/// when the app is launched again while it is already running.
@main
enum DevTimeMain {
    @MainActor static var delegate: AppDelegate?

    @MainActor static func main() {
        let args = CommandLine.arguments
        // `DevTime --snapshot out.png [day|week|month|year|all] [history]` renders the UI to a PNG and exits.
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
            let store = Store()
            let period = args.dropFirst(i + 2).compactMap { Period(rawValue: $0) }.first ?? .week
            if let lens = args.dropFirst(i + 2).compactMap({ Lens(rawValue: $0) }).first { store.lens = lens }
            Snapshot.render(store: store, to: args[i + 1], period: period, history: args.contains("history"))
            exit(0)
        }
        if args.contains("--test-ingest") { SelfTest.ingest(args); exit(0) }
        if args.contains("--test-ticks") { SelfTest.ticks(args); exit(0) }
        if args.contains("--test-live") { SelfTest.live(args); exit(0) }
        if args.contains("--test-rollup") { SelfTest.rollup(); exit(0) }
        if args.contains("--test-icons") { SelfTest.icons(); exit(0) }
        if args.contains("--test-github") { SelfTest.github(); exit(0) }
        if args.contains("--test-meetings") { SelfTest.meetingRules(); exit(0) }


        // A bare dev binary (swift build output, not inside an .app) must never start as a second menu-bar instance.
        guard Bundle.main.bundleIdentifier != nil else {
            print("This is not running from an app bundle. Use build.sh --install, or one of the --test-* / --snapshot flags.")
            exit(2)
        }
        // Only one copy of the installed app: if another is already running, show it and quit this one.
        let me = ProcessInfo.processInfo.processIdentifier
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).first(where: { $0.processIdentifier != me }) {
            other.activate()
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
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: Engine?
    private var store: Store?
    private var controller: StatusItemController?
    private var historyWindow: NSWindow?
    private var shortcuts: ShortcutCenter?
    private var bag = Set<AnyCancellable>()

    func applicationWillFinishLaunching(_ notification: Notification) {
        GlobalShortcut.registerDefaults()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let engine = Engine()
        let store = Store(engine: engine)
        self.engine = engine
        self.store = store
        engine.start()
        IconStore.shared.start()

        let controller = StatusItemController(
            symbol: "timer", title: " " + store.todayText, size: NSSize(width: 380, height: 580),
            content: MainView(store: store, onPopOut: { [weak self] in self?.openWindow() }),
            makeMenu: { [weak self] in self?.buildMenu() ?? NSMenu() })
        controller.onWillShow = { store.refresh() }
        self.controller = controller
        // Developer check: DEVTIME_DEBUG_OPEN=<tab> opens the window on that tab at launch (used to measure CPU per tab).
        if let name = ProcessInfo.processInfo.environment["DEVTIME_DEBUG_OPEN"], let lens = Lens(rawValue: name) {
            store.lens = lens
            DispatchQueue.main.async { [weak self] in self?.openWindow() }
        }
        // Global shortcuts (⌃⌥⌘T panel, ⌃⌥⇧⌘T window by default; editable in Settings).
        let shortcuts = ShortcutCenter(actions: [
            .panel: { [weak controller] in controller?.togglePopover() },
            .window: { [weak self] in self?.openWindow() },
        ])
        shortcuts.apply()
        self.shortcuts = shortcuts
        store.$todayTotal.receive(on: RunLoop.main).sink { [weak controller, weak store] _ in
            controller?.setTitle(store?.todayText ?? "")
        }.store(in: &bag)
    }

    func applicationWillTerminate(_ notification: Notification) { engine?.shutdown() }

    /// Opening DevTime again (Spotlight, Finder, Dock) just shows the popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showPopover()
        return false
    }

    /// The same view as the popover, in a resizable window.
    private func openWindow() {
        guard let store else { return }
        controller?.closePopover()
        if historyWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.contentView = glassBacked(MainView(store: store, windowed: true), size: NSSize(width: 760, height: 760), radius: 0)
            w.titlebarAppearsTransparent = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.title = "DevTime"
            w.isReleasedWhenClosed = false
            w.center()
            historyWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    /// Right-click menu on the menu-bar icon.
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        guard let store, let controller else { return menu }
        menu.addItem(.header("Today: \(store.todayText)"))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Open DevTime") { controller.showPopover() })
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

        let tabsMenu = NSMenu()
        for lens in Lens.allCases {
            tabsMenu.addItem(ClosureMenuItem(lens.title, checked: store.isVisible(lens)) { store.setVisible(lens, !store.isVisible(lens)) })
        }
        let tabsItem = NSMenuItem(title: "Tabs", action: nil, keyEquivalent: "")
        tabsItem.submenu = tabsMenu
        menu.addItem(tabsItem)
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
        if !store.health.accessibility {
            menu.addItem(ClosureMenuItem("Allow Window Titles…") { store.grantAccessibility() })
        }
        menu.addItem(ClosureMenuItem("Launch at Login", checked: store.launchAtLogin) { store.setLaunchAtLogin(!store.launchAtLogin) })
        menu.addItem(ClosureMenuItem("Show Data Folder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.dataDir]) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Quit DevTime", key: "q") { NSApp.terminate(nil) })
        return menu
    }
}
