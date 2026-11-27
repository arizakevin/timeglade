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
    @Published private(set) var github: GitHubState = .idle
    private var githubCache: [Period: GHSnapshot] = [:]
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

    /// Hidden tabs (switched off in Settings). Their data sources stop; what was collected is kept.
    @Published private(set) var hiddenLenses: Set<Lens> = Set(EngineConfig.load().hiddenLenses.compactMap { Lens(rawValue: $0) })

    var visibleLenses: [Lens] { Lens.allCases.filter { !hiddenLenses.contains($0) } }
    func isVisible(_ lens: Lens) -> Bool { !hiddenLenses.contains(lens) }

    /// The time in the menu bar comes from project time, so it goes away with the Projects tab.
    var todayText: String { isVisible(.projects) ? Fmt.menuBar(todayTotal) : "" }

    /// Shows or hides a tab (at least one stays visible) and starts or stops the data it needs.
    func setVisible(_ lens: Lens, _ visible: Bool) {
        var hidden = hiddenLenses
        if visible { hidden.remove(lens) } else { hidden.insert(lens) }
        guard hidden.count < Lens.allCases.count else { return }          // never hide every tab
        hiddenLenses = hidden
        var cfg = EngineConfig.load()
        cfg.hiddenLenses = hidden.map(\.rawValue).sorted()
        cfg.save()
        engine?.applyConfig()
        if hidden.contains(self.lens) { self.lens = visibleLenses.first ?? .projects }
        refresh()
    }

    func refresh() {
        health.accessibility = WindowSampler.accessibilityTrusted
        health.lastSample = engine?.lastSampleAt
        guard let db = Database(path: AppPaths.database) else {
            databaseMissing = true
            return
        }
        databaseMissing = false
        var loader = Loader(db: db)
        todayTotal = loader.todayTotal()
        activeProfile = db.meta("active_profile") ?? ""
        loader.profile = filterProfile
        summary = loader.summary(period)
        meetings = lens == .meetings ? loader.meetings(period) : nil
        usage = [.projects, .github, .meetings].contains(lens) ? nil : loader.usage(period, lens: lens)
        health.lastProcessed = loader.lastSync()
    }

    /// Fetches GitHub activity for the current period (cached for 10 minutes per period).
    func loadGitHub(force: Bool = false) {
        guard isVisible(.github) else { return }
        let p = period
        if !force, let cached = githubCache[p], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            github = .ready(cached)
            return
        }
        var previous: GHSnapshot?
        if case .ready(let s) = github { previous = s } else if case .loading(let s) = github { previous = s }
        github = .loading(previous ?? githubCache[p])
        Task {
            let result: GitHubState = await Task.detached {
                do { return .ready(try GitHubClient.fetch(period: p)) }
                catch GitHubClient.Failure.missing { return .notConnected("The GitHub CLI isn't installed. Install it with: brew install gh") }
                catch GitHubClient.Failure.notSignedIn { return .notConnected("Sign in to GitHub once in Terminal with: gh auth login") }
                catch GitHubClient.Failure.other(let m) { return .failed(m) }
                catch { return .failed(error.localizedDescription) }
            }.value
            if case .ready(let snap) = result { githubCache[snap.period] = snap }
            if p == period { github = result }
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
            NSLog("DevTime: launch at login failed: \(error.localizedDescription)")
        }
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }
}
