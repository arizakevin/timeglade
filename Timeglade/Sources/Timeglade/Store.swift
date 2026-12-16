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
    @Published var period: Period = .week { didSet { refresh(); if lens == .github { loadGitHub() } } }
    @Published var lens: Lens = Lens.projects { didSet { refresh(); if lens == .github { loadGitHub() } } }
    /// Calendar periods (this week) or rolling windows (last 7 days), for every tab. Stored between launches.
    @Published var periodMode: PeriodMode = PeriodMode.stored {
        didSet {
            guard periodMode != oldValue else { return }
            PeriodMode.stored = periodMode
            Log.app.notice("Periods count as \(self.periodMode.rawValue, privacy: .public)")
            refresh()
            if lens == .github { loadGitHub() }
        }
    }
    @Published private(set) var github: GitHubState = .idle
    private var githubCache: [String: GHSnapshot] = [:]
    private func cacheKey(_ p: Period, _ m: PeriodMode) -> String { "\(p.rawValue)/\(m.rawValue)" }
    /// Details window, Pages view: nest pages under their site.
    @Published var groupPages = true
    @Published private(set) var usage: UsageSummary?
    @Published private(set) var meetings: MeetingsSummary?
    /// Profiles you can switch between, the one new time is tagged with ("" = none), and which one the views show.
    @Published private(set) var profiles: [String] = EngineConfig.load().profiles
    @Published private(set) var activeProfile = ""
    @Published var filterProfile: String? = nil { didSet { refresh() } }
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
        if engine == nil { refreshNow() } else { refresh() }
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

    /// Hidden tabs (switched off in Settings). Their data sources stop; what was collected is kept.
    @Published private(set) var hiddenLenses: Set<Lens> = Set(EngineConfig.load().hiddenLenses.compactMap { Lens(rawValue: $0) })

    var visibleLenses: [Lens] { Lens.tracked.filter { !hiddenLenses.contains($0) } + (LimitsSettings.enabled ? [.claude] : []) }
    func isVisible(_ lens: Lens) -> Bool { !hiddenLenses.contains(lens) }

    /// The time in the menu bar comes from project time, so it goes away with the Projects tab.
    var todayText: String { isVisible(.projects) ? Fmt.menuBar(todayTotal) : "" }

    /// Shows or hides a tab (at least one stays visible) and starts or stops the data it needs.
    func setVisible(_ lens: Lens, _ visible: Bool) {
        var hidden = hiddenLenses
        if visible { hidden.remove(lens) } else { hidden.insert(lens) }
        guard hidden.count < Lens.tracked.count else { return }          // never hide every tab
        hiddenLenses = hidden
        var cfg = EngineConfig.load()
        cfg.hiddenLenses = hidden.map(\.rawValue).sorted()
        cfg.save()
        engine?.applyConfig()
        if hidden.contains(self.lens) { self.lens = visibleLenses.first ?? .projects }
        refresh()
    }

    /// What one refresh produces. Built off the main thread, published in one go.
    struct RefreshResult {
        var today: TimeInterval
        var activeProfile: String
        var summary: Summary
        var meetings: MeetingsSummary?
        var usage: UsageSummary?
        var lastProcessed: Date?
    }

    private var refreshToken = 0

    nonisolated private static func load(period: Period, mode: PeriodMode, lens: Lens, filter: String?) -> RefreshResult? {
        guard let db = Database(path: AppPaths.database) else { return nil }
        var loader = Loader(db: db)
        loader.mode = mode
        let today = loader.todayTotal()
        let active = db.meta("active_profile") ?? ""
        loader.profile = filter
        return RefreshResult(
            today: today, activeProfile: active, summary: loader.summary(period),
            meetings: lens == .meetings ? loader.meetings(period) : nil,
            usage: [.projects, .github, .meetings, .claude].contains(lens) ? nil : loader.usage(period, lens: lens),
            lastProcessed: loader.lastSync())
    }

    private func apply(_ r: RefreshResult?) {
        guard let r else { databaseMissing = true; return }
        databaseMissing = false
        todayTotal = r.today
        activeProfile = r.activeProfile
        summary = r.summary
        meetings = r.meetings
        usage = r.usage
        health.lastProcessed = r.lastProcessed
    }

    /// Reloads the numbers in the background; the interface keeps showing the previous ones until the new ones are ready.
    func refresh() {
        let trusted = WindowSampler.accessibilityTrusted
        if trusted != health.accessibility { Log.app.notice("Accessibility access: \(trusted ? "granted" : "not granted", privacy: .public)") }
        health.accessibility = trusted
        health.lastSample = engine?.lastSampleAt
        refreshToken += 1
        let token = refreshToken
        let (p, m, l, f) = (period, periodMode, lens, filterProfile)
        Task.detached(priority: .userInitiated) {
            let result = Self.load(period: p, mode: m, lens: l, filter: f)
            await MainActor.run { if token == self.refreshToken { self.apply(result) } }
        }
    }

    /// Same as `refresh()` but waits for the data (developer checks and snapshots only).
    func refreshNow() {
        health.accessibility = WindowSampler.accessibilityTrusted
        refreshToken += 1
        apply(Self.load(period: period, mode: periodMode, lens: lens, filter: filterProfile))
    }

    /// Fetches GitHub activity for the current period (cached for 10 minutes per period).
    func loadGitHub(force: Bool = false) {
        guard isVisible(.github) else { return }
        let (p, m) = (period, periodMode)
        if !force, let cached = githubCache[cacheKey(p, m)], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            github = .ready(cached)
            return
        }
        var previous: GHSnapshot?
        if case .ready(let s) = github { previous = s } else if case .loading(let s) = github { previous = s }
        github = .loading(previous ?? githubCache[cacheKey(p, m)])
        Task {
            let result: GitHubState = await Task.detached {
                do { return .ready(try GitHubClient.fetch(period: p, mode: m)) }
                catch GitHubClient.Failure.missing { return .notConnected("The GitHub CLI isn't installed. Install it with: brew install gh") }
                catch GitHubClient.Failure.notSignedIn { return .notConnected("Sign in to GitHub once in Terminal with: gh auth login") }
                catch GitHubClient.Failure.other(let m) { return .failed(m) }
                catch { return .failed(error.localizedDescription) }
            }.value
            if case .ready(let snap) = result { githubCache[cacheKey(snap.period, snap.mode)] = snap }
            if p == period && m == periodMode { github = result }
        }
    }

    // MARK: profiles

    func setActiveProfile(_ name: String) {
        engine?.setProfile(name)
        activeProfile = name
    }

    /// Creates a profile and starts tracking as it.
    func addProfile(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !profiles.contains(name) else { return }
        var cfg = EngineConfig.load()
        cfg.profiles.append(name)
        cfg.save()
        profiles = cfg.profiles
        setActiveProfile(name)
    }

    func deleteProfile(_ name: String) {
        var cfg = EngineConfig.load()
        cfg.profiles.removeAll { $0 == name }
        cfg.save()
        profiles = cfg.profiles
        if activeProfile == name { setActiveProfile("") }
        if filterProfile == name { filterProfile = nil }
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
            Log.app.error("Launch at login failed: \(error.localizedDescription, privacy: .public)")
        }
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
        Log.app.notice("Launch at login is now \(self.launchAtLogin ? "on" : "off", privacy: .public)")
    }
}
