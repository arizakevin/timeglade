import Foundation
import AppKit
import ServiceManagement

struct Health: Equatable {
    var accessibility = false
    var lastSample: Date?
    var lastProcessed: Date?
    var sampling: Bool { lastSample.map { Date().timeIntervalSince($0) < 30 } ?? false }
}

@MainActor
final class Store: ObservableObject {
    @Published var period: Period = .week { didSet { refresh() } }
    @Published var lens: Lens = .projects { didSet { refresh() } }
    @Published private(set) var usage: UsageSummary?
    @Published private(set) var summary: Summary?
    @Published private(set) var todayTotal: TimeInterval = 0
    @Published var health = Health()
    @Published private(set) var processing = false
    @Published private(set) var databaseMissing = false
    @Published var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)

    let engine: Engine?
    private var timer: Timer?

    /// `engine: nil` is used by --snapshot, which only reads.
    init(engine: Engine? = nil) {
        self.engine = engine
        refresh()
        engine?.onUpdate = { [weak self] in
            Task { @MainActor in
                self?.processing = false
                self?.refresh()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var todayText: String { Fmt.menuBar(todayTotal) }

    func refresh() {
        health.accessibility = WindowSampler.accessibilityTrusted
        health.lastSample = engine?.lastSampleAt
        guard let db = Database(path: AppPaths.database) else {
            databaseMissing = true
            return
        }
        databaseMissing = false
        let loader = Loader(db: db)
        summary = loader.summary(period)
        usage = lens == .projects ? nil : loader.usage(period, lens: lens)
        todayTotal = loader.todayTotal()
        health.lastProcessed = loader.lastSync()
    }

    func processNow() {
        guard !processing, let engine else { return }
        processing = true
        engine.processNow()
    }

    func grantAccessibility() {
        WindowSampler.requestAccessibility()
        WindowSampler.openAccessibilitySettings()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("DevTime: launch at login failed: \(error.localizedDescription)")
        }
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }
}
