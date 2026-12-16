import Foundation
import Combine

/// Optional: Claude plan usage limits, read from the files that `claude-handoff` keeps
/// (a separate shell tool). Off by default. Timeglade only reads them.
///
/// Data, under the state folder (default ~/.local/state/claude-handoff):
/// - `latest/<account>.json`: newest reading per account `{updated_at, account, profile, source, windows: [{label, pct, resets_at}]}`
/// - `history.jsonl`: one reading per line `{t, account, profile, source, windows}`
/// and `claude-handoff project` prints the pace and projected times for one account.
enum LimitsSettings {
    static let enabledKey = "limits.enabled"
    static let menuBarKey = "limits.menuBar"
    static let commandKey = "limits.command"
    static let stateDirKey = "limits.stateDir"

    static let defaultCommand = "~/.local/bin/claude-handoff"
    static let defaultStateDir = "~/.local/state/claude-handoff"

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var menuBar: MenuBarStyle { MenuBarStyle(rawValue: UserDefaults.standard.string(forKey: menuBarKey) ?? "") ?? .off }
    static var command: String { UserDefaults.standard.string(forKey: commandKey).flatMap { $0.isEmpty ? nil : $0 } ?? defaultCommand }
    static var stateDir: String { UserDefaults.standard.string(forKey: stateDirKey).flatMap { $0.isEmpty ? nil : $0 } ?? defaultStateDir }

    enum MenuBarStyle: String, CaseIterable, Identifiable {
        case off, percent, warning
        var id: String { rawValue }
        var title: String {
            switch self { case .off: "Off"; case .percent: "Highest limit (5h 51%)"; case .warning: "Only a warning sign" }
        }
    }
}

struct LimitWindow: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let pct: Double
    let resetsAt: Date?
    // From the projection; nil when `claude-handoff project` can't run or has too little history.
    var nowEst: Double?
    var ratePerHour: Double?
    var warnAt: Date?
    var handoffAt: Date?
    var handoffBeforeReset = false

    var current: Double { nowEst ?? pct }
    /// The window has reset since this reading, so its value no longer applies.
    var isPast: Bool { resetsAt.map { $0 < Date() } ?? false }

    /// "5-hour limit" → "5h", "Weekly · all models" → "Week", "Weekly · Fable" → "Fable".
    var short: String {
        let l = label.lowercased()
        if l.hasPrefix("5-hour") || l.hasPrefix("5 hour") { return "5h" }
        if l.hasPrefix("weekly") {
            let rest = label.components(separatedBy: "·").dropFirst().joined(separator: "·").trimmingCharacters(in: .whitespaces)
            return rest.isEmpty || rest.lowercased() == "all models" ? "Week" : rest
        }
        return label
    }
}

struct LimitReading: Equatable {
    let t: Date
    let values: [String: Double]     // window label → pct
}

struct LimitsSnapshot: Equatable {
    var account: String
    var profile: String
    var updatedAt: Date
    var source: String
    var warnPct: Double = 75
    var handoffPct: Double = 88
    var windows: [LimitWindow]
    var history: [LimitReading]       // this account, oldest first
    var projected: Bool               // whether `claude-handoff project` answered

    /// The fullest limit that hasn't reset since the reading.
    var top: LimitWindow? { windows.filter { !$0.isPast }.max { $0.current < $1.current } }
    /// Every limit has reset since the reading: it says nothing about now.
    var stale: Bool { !windows.isEmpty && windows.allSatisfy(\.isPast) }
    var atWarn: Bool { (top?.current ?? 0) >= warnPct }
    var atHandoff: Bool { (top?.current ?? 0) >= handoffPct }

    /// The window that reaches the hand-off threshold first, before its reset.
    var nextHandoff: LimitWindow? {
        windows.filter { $0.handoffBeforeReset && $0.handoffAt != nil }.min { $0.handoffAt! < $1.handoffAt! }
    }
    var hasPace: Bool { windows.contains { $0.ratePerHour != nil } }
}

struct LimitAccount: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let profile: String
    let updatedAt: Date
    /// Its latest reading is from before a limit reset: an old account or one not used lately.
    let stale: Bool
    var title: String {
        let name = profile.isEmpty || profile == "default" ? key : "\(profile) (\(key))"
        return stale ? "\(name) · old reading" : name
    }
}

enum LimitsState: Equatable {
    case off
    /// Neither the state folder nor the command exists.
    case notInstalled
    /// The tool is there but has saved no reading yet.
    case noReadings
    case ready(LimitsSnapshot)
}

@MainActor
final class ClaudeLimits: ObservableObject {
    @Published private(set) var state: LimitsState = .off
    @Published private(set) var accounts: [LimitAccount] = []
    /// The account picked in the Claude tab, for this run only; "" follows the most recently updated account.
    @Published var selectedAccount: String = "" {
        didSet { if oldValue != selectedAccount { refresh() } }
    }

    private var timer: Timer?
    private var defaultsWatch: AnyCancellable?
    private var loading = false
    private var lastSettings = ""

    var snapshot: LimitsSnapshot? { if case .ready(let s) = state { s } else { nil } }

    init(autoStart: Bool = true) {
        guard autoStart else { return }
        // Re-read when the settings change (enabled, paths), and once a minute while enabled.
        defaultsWatch = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.settingsChanged() }
        settingsChanged()
    }

    private func settingsChanged() {
        let key = "\(LimitsSettings.enabled)|\(LimitsSettings.command)|\(LimitsSettings.stateDir)"
        guard key != lastSettings else { return }
        lastSettings = key
        timer?.invalidate(); timer = nil
        if LimitsSettings.enabled {
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            refresh()
        } else {
            state = .off
            accounts = []
        }
    }

    func refresh() {
        guard LimitsSettings.enabled, !loading else { return }
        loading = true
        let command = LimitsSettings.command, stateDir = LimitsSettings.stateDir, account = selectedAccount
        Task.detached(priority: .utility) {
            let (state, accounts) = LimitsLoader.load(command: command, stateDir: stateDir, account: account)
            await MainActor.run {
                self.loading = false
                guard LimitsSettings.enabled else { return }
                self.accounts = accounts
                if self.state != state { self.state = state }
            }
        }
    }

    /// Synchronous load for snapshots and tests.
    func loadNow(command: String, stateDir: String, account: String = "") {
        let (state, accounts) = LimitsLoader.load(command: command, stateDir: stateDir, account: account)
        self.state = state
        self.accounts = accounts
    }

    /// The text added to the menu-bar title, or "" for none.
    var menuBarText: String {
        guard LimitsSettings.enabled, let s = snapshot, let top = s.top else { return "" }
        let warn = s.atWarn ? "⚠︎" : ""
        switch LimitsSettings.menuBar {
        case .off: return ""
        case .warning: return warn
        case .percent: return "\(warn)\(warn.isEmpty ? "" : " ")\(top.short) \(Int(top.current.rounded()))%"
        }
    }
}

/// Reads the files and runs the command. Never throws: anything missing just means less to show.
enum LimitsLoader {
    static func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

    nonisolated static func load(command: String, stateDir: String, account wanted: String) -> (LimitsState, [LimitAccount]) {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: expand(stateDir))
        let cmd = expand(command)
        let latestDir = dir.appendingPathComponent("latest")
        let hasCommand = fm.isExecutableFile(atPath: cmd)
        guard fm.fileExists(atPath: dir.path) || hasCommand else { return (.notInstalled, []) }

        // Accounts, newest reading first.
        var latest: [(LimitAccount, [String: Any])] = []
        for name in (try? fm.contentsOfDirectory(atPath: latestDir.path)) ?? [] where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: latestDir.appendingPathComponent(name)),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let updated = obj["updated_at"] as? Double else { continue }
            let key = obj["account"] as? String ?? String(name.dropLast(5))
            let resets = ((obj["windows"] as? [[String: Any]]) ?? []).compactMap { $0["resets_at"] as? Double }
            let stale = !resets.isEmpty && resets.allSatisfy { $0 < Date().timeIntervalSince1970 }
            latest.append((LimitAccount(key: key, profile: obj["profile"] as? String ?? "",
                                        updatedAt: Date(timeIntervalSince1970: updated), stale: stale), obj))
        }
        // Current accounts first, newest reading first; the default pick is the first one.
        latest.sort { ($0.0.stale ? 1 : 0, -$0.0.updatedAt.timeIntervalSince1970) < ($1.0.stale ? 1 : 0, -$1.0.updatedAt.timeIntervalSince1970) }
        let accounts = latest.map(\.0)
        guard let pick = latest.first(where: { $0.0.key == wanted }) ?? latest.first else { return (.noReadings, accounts) }
        let (acct, obj) = pick

        var windows: [LimitWindow] = ((obj["windows"] as? [[String: Any]]) ?? []).compactMap { w in
            guard let label = w["label"] as? String, let pct = w["pct"] as? Double else { return nil }
            return LimitWindow(label: label, pct: pct, resetsAt: (w["resets_at"] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
        var snap = LimitsSnapshot(account: acct.key, profile: acct.profile, updatedAt: acct.updatedAt,
                                  source: obj["source"] as? String ?? "", windows: windows,
                                  history: history(dir: dir, account: acct.key, hours: 24), projected: false)

        if hasCommand, let p = project(command: cmd, stateDir: dir.path, account: acct.key) {
            snap.projected = true
            if let w = p["warn_at_pct"] as? Double { snap.warnPct = w }
            if let h = p["handoff_at_pct"] as? Double { snap.handoffPct = h }
            func date(_ v: Any?) -> Date? { (v as? Double).map(Date.init(timeIntervalSince1970:)) }
            for pw in (p["windows"] as? [[String: Any]]) ?? [] {
                guard let label = pw["label"] as? String, let i = windows.firstIndex(where: { $0.label == label }) else { continue }
                windows[i].nowEst = pw["now_est"] as? Double
                windows[i].ratePerHour = pw["rate_per_hour"] as? Double
                windows[i].warnAt = date(pw["warn_at"])
                windows[i].handoffAt = date(pw["handoff_at"])
                windows[i].handoffBeforeReset = pw["handoff_before_reset"] as? Bool ?? false
            }
            snap.windows = windows
        }
        return (.ready(snap), accounts)
    }

    /// The last `hours` of readings for one account, oldest first. Reads the file from the end, so a long history stays cheap.
    nonisolated static func history(dir: URL, account: String, hours: Double) -> [LimitReading] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("history.jsonl")), !data.isEmpty else { return [] }
        let cutoff = Date().timeIntervalSince1970 - hours * 3600
        var out: [LimitReading] = []
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let t = obj["t"] as? Double else { continue }
            if t < cutoff { break }
            guard (obj["account"] as? String) == account else { continue }
            var values: [String: Double] = [:]
            for w in (obj["windows"] as? [[String: Any]]) ?? [] {
                if let l = w["label"] as? String, let p = w["pct"] as? Double { values[l] = p }
            }
            out.append(LimitReading(t: Date(timeIntervalSince1970: t), values: values))
        }
        return out.reversed()
    }

    /// `claude-handoff project` for one account, with a 5-second limit.
    nonisolated static func project(command: String, stateDir: String, account: String) -> [String: Any]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = ["project"]
        var env = ProcessInfo.processInfo.environment
        env["CLAUDE_HANDOFF_ACCOUNT"] = account
        env["CLAUDE_HANDOFF_STATE"] = stateDir
        env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        // A GUI app starts with a short PATH; the tool needs jq, usually from Homebrew.
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(5)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard p.terminationStatus == 0 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
