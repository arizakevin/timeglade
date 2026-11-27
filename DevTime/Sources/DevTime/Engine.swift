import Foundation
import AppKit

/// The native tracker. Every 5 s it notes the front app, window and idle time; every minute it reads new
/// Claude Code log entries and turns the last few minutes into 30-second ticks stored in devtime.db.
final class Engine: @unchecked Sendable {
    static let settle: Double = Double(ProcessInfo.processInfo.environment["DEVTIME_SETTLE"] ?? "") ?? 120   // wait for logs to catch up before finalizing a tick
    static let sampleEvery: TimeInterval = 5
    static let processEvery: TimeInterval = 60

    private(set) var config: EngineConfig
    private var resolver: ProjectResolver
    private let queue = DispatchQueue(label: "devtime.engine", qos: .utility)
    private var db: Database?
    private var buffer: [Sample] = []
    private let lock = NSLock()
    private var _lastSampleAt: Date?
    private var lastResolverRefresh = Date()
    private var timers: [Timer] = []
    private let sampleQueue = DispatchQueue(label: "devtime.sample", qos: .utility)
    private var sampleTimer: DispatchSourceTimer?

    /// Called on the main thread after each processing pass.
    var onUpdate: (() -> Void)?

    var lastSampleAt: Date? { lock.lock(); defer { lock.unlock() }; return _lastSampleAt }

    init() {
        config = EngineConfig.load()
        resolver = ProjectResolver(config: config)
    }

    func start() {
        applyConfig()
        queue.async {
            let d = Database(path: AppPaths.database, readOnly: false)
            d?.createSchema()
            self.db = d
            self.process()
        }
        // Window sampling (accessibility calls, address-bar search, audio state) can take a moment, so it runs on its
        // own queue and never on the main thread.
        let t = DispatchSource.makeTimerSource(queue: sampleQueue)
        t.schedule(deadline: .now(), repeating: Self.sampleEvery)
        t.setEventHandler { [weak self] in self?.sampleNow() }
        t.resume()
        sampleTimer = t
        timers = [Timer.scheduledTimer(withTimeInterval: Self.processEvery, repeats: true) { [weak self] _ in self?.processNow() }]
    }

    private var features = Features.all

    /// Re-reads the config after tabs were shown or hidden, and starts/stops what each tab needs.
    func applyConfig() {
        let cfg = EngineConfig.load()
        let f = cfg.features
        lock.lock(); features = f; lock.unlock()
        WindowSampler.readsBrowserAddress = f.browserAddress
        WindowSampler.detectsCalls = f.calls
        IconStore.faviconsEnabled = f.faviconIcons
        queue.async {
            self.config = cfg
            self.resolver = ProjectResolver(config: cfg)
        }
    }

    func sampleNow() {
        lock.lock(); let sampling = features.sampling; lock.unlock()
        guard sampling, let s = WindowSampler.current() else { return }
        lock.lock()
        buffer.append(s)
        _lastSampleAt = Date()
        lock.unlock()
    }

    func processNow() { queue.async { self.process() } }

    /// Starts tagging time with this profile ("" = no profile). Takes effect immediately.
    func setProfile(_ name: String) {
        queue.async {
            guard let db = self.db else { return }
            self.flush(db)
            db.setActiveProfile(name)
            db.setMeta("active_profile", name)
            DispatchQueue.main.async { self.onUpdate?() }
        }
    }

    /// Writes any buffered samples; call before quitting.
    func shutdown() {
        queue.sync { if let db { self.flush(db) } }
    }

    // MARK: - one pass (runs on the engine queue)

    private func flush(_ db: Database) {
        lock.lock()
        let pending = buffer
        buffer.removeAll()
        lock.unlock()
        guard !pending.isEmpty else { return }
        db.transaction {
            for s in pending {
                db.exec("INSERT OR REPLACE INTO samples (ts, app, title, url, idle, mic, call) VALUES (?, ?, ?, ?, ?, ?, ?)",
                        [.int(Int64(s.ts)), .text(s.app), .text(s.title), .text(s.url), .double(s.idle), .int(s.mic ? 1 : 0), .text(s.call)])
            }
        }
    }

    private func process() {
        guard let db else { return }
        flush(db)

        if Date().timeIntervalSince(lastResolverRefresh) > 10 * 60 {     // pick up new project folders
            config = EngineConfig.load()
            resolver = ProjectResolver(config: config)
            lastResolverRefresh = Date()
        }
        let feat = config.features
        // Project time needs the Claude Code logs and the tick builder; skip both while the Projects tab is hidden.
        // Claude profiles (work, personal, ...) become DevTime profiles of the same name, so their time is tagged automatically.
        let claudeProfiles = AppPaths.claudeLogRoots(extra: []).map { ClaudeIngest.claudeProfile(path: $0.path + "/") }.filter { !$0.isEmpty }
        if claudeProfiles.contains(where: { n in !config.profiles.contains { $0.lowercased() == n.lowercased() } }) {
            var cfg = EngineConfig.load()
            for n in claudeProfiles where !cfg.profiles.contains(where: { $0.lowercased() == n.lowercased() }) { cfg.profiles.append(n) }
            cfg.save()
            config = cfg
            resolver = ProjectResolver(config: cfg)
        }
        // One-time: re-read the claude-profile logs so their spans and prompts record which profile they ran under.
        var retag = false
        if db.meta("cprofile_v1") == nil {
            db.exec("DELETE FROM claude_files WHERE path LIKE '%/claude-profiles/%'")
            retag = true
        }
        if feat.projects { ClaudeIngest(db: db, resolver: resolver).run() }
        if retag, feat.projects {
            let nowTs = Date().timeIntervalSince1970
            let from = (((nowTs - 21 * 86400) / 30).rounded(.down)) * 30
            let to = ((nowTs - Self.settle) / 30).rounded(.down) * 30
            let rows = TickBuilder.build(db: db, resolver: resolver, start: from, end: to)
            db.transaction {
                for r in rows where !r.profile.isEmpty {
                    db.exec("UPDATE ticks SET profile = ? WHERE ts = ? AND project = ? AND mode = ?",
                            [.text(r.profile), .int(r.ts), .text(r.project), .text(r.mode)])
                }
            }
            db.setMeta("cprofile_v1", "1")
        } else if retag { db.setMeta("cprofile_v1", "1") }

        // A new Claude log folder appeared (for example a new claude-profile): fill the last 21 days with the agent time
        // found there. Slots that already have a label are left alone, so nothing is counted twice.
        let rootsSignature = AppPaths.claudeLogRoots(extra: config.claudeLogDirs).map(\.path).joined(separator: "|")
        if feat.projects, db.meta("log_roots") != rootsSignature {
            let nowTs = Date().timeIntervalSince1970
            let from = (((nowTs - 21 * 86400) / 30).rounded(.down)) * 30
            let to = ((nowTs - Self.settle) / 30).rounded(.down) * 30
            let rows = TickBuilder.build(db: db, resolver: resolver, start: from, end: to)
            db.transaction {
                for r in rows {
                    db.exec("INSERT INTO ticks (ts, project, mode, app, category, profile) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(ts) DO NOTHING",
                            [.int(r.ts), .text(r.project), .text(r.mode), .text(r.app), .text(r.category), .text(r.profile)])
                }
            }
            db.setMeta("log_roots", rootsSignature)
        }

        let now = Date().timeIntervalSince1970
        let end = ((now - Self.settle) / 30).rounded(.down) * 30
        let last = db.meta("synced_until").flatMap(Double.init) ?? (end - 3600)
        let start = ((last - 15 * 60) / 30).rounded(.down) * 30
        if feat.projects, end > start + 30 {
            let rows = TickBuilder.build(db: db, resolver: resolver, start: start, end: end)
            db.transaction {
                for r in rows {
                    db.exec("""
                        INSERT INTO ticks (ts, project, mode, app, category, profile) VALUES (?, ?, ?, ?, ?, ?)
                        ON CONFLICT(ts) DO NOTHING
                        """, [.int(r.ts), .text(r.project), .text(r.mode), .text(r.app), .text(r.category), .text(r.profile)])
                }
            }
            db.setMeta("synced_until", String(end))
        }
        if feat.usage { Rollup.refresh(db: db, config: config) }
        // Keep raw window titles for 30 days only (the daily rollup above is kept).
        db.exec("DELETE FROM samples WHERE ts < ?", [.int(Int64(now) - 30 * 86400)])
        db.exec("DELETE FROM prompts WHERE ts < ?", [.double(now - 400 * 86400)])

        DispatchQueue.main.async { self.onUpdate?() }
    }
}
