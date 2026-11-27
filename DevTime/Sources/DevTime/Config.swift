import Foundation

struct EngineConfig: Codable {
    struct ProjectRule: Codable { var name: String; var keywords: [String] }

    var roots: [String] = ["~/Development/Apps", "~/Development/Games", "~/Development/Tools", "~/Development/Websites", "~/Development"]
    var ignore: [String] = []
    /// Apps that count as work on the last project you touched, even when the window title doesn't name it.
    var toolApps: [String] = ["Xcode", "Simulator", "Ghostty", "Terminal", "Claude", "Code", "Visual Studio Code", "OpenCode",
                              "Linear", "ClickUp", "Zen", "Google Chrome", "Safari", "Instruments", "Console"]
    /// Terminals and editors where Claude Code is usually running: these follow your latest Claude prompt.
    var claudeApps: [String] = ["Claude", "Ghostty", "Terminal", "Code", "Visual Studio Code", "OpenCode", "Warp", "iTerm2", "Cursor"]
    var ignoreApps: [String] = ["loginwindow", "ScreenSaverEngine"]
    var stickyMinutes: Int = 15
    var afkSeconds: Double = 180
    var projects: [ProjectRule] = []
    /// Names of the profiles you can switch between ("Job", "Personal", ...).
    var profiles: [String] = []
    /// Tabs you switched off (Lens raw values). Their data sources stop running; collected data is kept.
    var hiddenLenses: [String] = []
    /// Extra folders to read Claude Code session logs from (the default and claude-profile folders are found automatically).
    var claudeLogDirs: [String] = []

    var features: Features { Features(hidden: Set(hiddenLenses)) }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EngineConfig()
        roots = try c.decodeIfPresent([String].self, forKey: .roots) ?? d.roots
        ignore = try c.decodeIfPresent([String].self, forKey: .ignore) ?? d.ignore
        toolApps = try c.decodeIfPresent([String].self, forKey: .toolApps) ?? d.toolApps
        claudeApps = try c.decodeIfPresent([String].self, forKey: .claudeApps) ?? d.claudeApps
        ignoreApps = try c.decodeIfPresent([String].self, forKey: .ignoreApps) ?? d.ignoreApps
        stickyMinutes = try c.decodeIfPresent(Int.self, forKey: .stickyMinutes) ?? d.stickyMinutes
        afkSeconds = try c.decodeIfPresent(Double.self, forKey: .afkSeconds) ?? d.afkSeconds
        projects = try c.decodeIfPresent([ProjectRule].self, forKey: .projects) ?? []
        profiles = try c.decodeIfPresent([String].self, forKey: .profiles) ?? []
        hiddenLenses = try c.decodeIfPresent([String].self, forKey: .hiddenLenses) ?? []
        claudeLogDirs = try c.decodeIfPresent([String].self, forKey: .claudeLogDirs) ?? []
    }

    func save() {
        try? FileManager.default.createDirectory(at: AppPaths.dataDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder.pretty.encode(self) { try? data.write(to: AppPaths.config) }
    }

    static func load() -> EngineConfig {
        guard let data = try? Data(contentsOf: AppPaths.config),
              let c = try? JSONDecoder().decode(EngineConfig.self, from: data) else {
            let c = EngineConfig()
            try? FileManager.default.createDirectory(at: AppPaths.dataDir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder.pretty.encode(c) { try? data.write(to: AppPaths.config) }
            return c
        }
        return c
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

/// Maps folders and window titles to project names (same rules the Python engine used).
final class ProjectResolver {
    let config: EngineConfig
    private let roots: [String]
    private let rootNames: Set<String>
    private let ignore: [String]
    private var keywords: [(kw: String, name: String)] = []

    static func norm(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter {
            ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57)
        }))
    }

    private static func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

    init(config: EngineConfig) {
        self.config = config
        roots = config.roots.map(Self.expand)
        rootNames = Set(roots.map { ($0 as NSString).lastPathComponent })
        ignore = config.ignore.map(Self.expand)

        var byName: [String: Set<String>] = [:]
        let fm = FileManager.default
        for root in roots {
            for name in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
                let path = root + "/" + name
                var isDir: ObjCBool = false
                guard !name.hasPrefix("."), !rootNames.contains(name), !ignore.contains(path),
                      fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
                if byName[name] == nil { byName[name] = [Self.norm(name)] }
            }
        }
        for rule in config.projects {
            var set = byName[rule.name] ?? [Self.norm(rule.name)]
            for k in rule.keywords { set.insert(Self.norm(k)) }
            byName[rule.name] = set
        }
        keywords = byName.flatMap { name, set in set.filter { $0.count >= 4 }.map { (kw: $0, name: name) } }
            .sorted { $0.kw.count > $1.kw.count }
    }

    func project(forPath path: String?) -> String {
        guard let path, !path.isEmpty else { return "other" }
        let p = path.components(separatedBy: "/.claude/worktrees/")[0]
        if ignore.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) { return "other" }
        for root in roots where p != root && p.hasPrefix(root + "/") {
            let name = String(p.dropFirst(root.count + 1).split(separator: "/").first ?? "")
            if !name.isEmpty && !rootNames.contains(name) { return name }
        }
        return "other"
    }

    func project(title: String, url: String) -> String? {
        let text = Self.norm(title + " " + url)
        guard !text.isEmpty else { return nil }
        for (kw, name) in keywords where text.contains(kw) { return name }
        return nil
    }
}

/// Which data sources need to run, given the tabs that are visible.
struct Features: Equatable {
    var hidden: Set<String>

    func shows(_ lens: Lens) -> Bool { !hidden.contains(lens.rawValue) }
    var projects: Bool { shows(.projects) }
    var apps: Bool { shows(.apps) }
    var sites: Bool { shows(.sites) }
    var pages: Bool { shows(.pages) }
    var meetings: Bool { shows(.meetings) }
    var github: Bool { shows(.github) }
    /// Window sampling feeds everything except GitHub.
    var sampling: Bool { projects || apps || sites || pages || meetings }
    /// Reading the browser address bar is only for sites and pages.
    var browserAddress: Bool { sites || pages }
    /// Checking whether the microphone is in use is only for meetings.
    var calls: Bool { meetings }
    var usage: Bool { apps || sites || pages || meetings }
    var faviconIcons: Bool { sites || pages }

    static let all = Features(hidden: [])
}
