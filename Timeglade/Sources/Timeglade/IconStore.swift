import AppKit
import SwiftUI

/// Icons for apps (from the installed apps), sites (from the browsers' own favicon caches) and projects
/// (found inside the project folder). Anything not found simply has no icon.
@MainActor
final class IconStore: ObservableObject {
    static let shared = IconStore()
    /// Bumped whenever something new was found, so views redraw.
    @Published private(set) var version = 0

    private var appPaths: [String: String] = [:]
    private var appImages: [String: NSImage] = [:]
    private var lastAppIndex = Date.distantPast
    private var siteResolved: [String: NSImage?] = [:]
    private var siteHosts: [String] = []
    private var siteHostNorms: [(host: String, norm: String)] = []
    private var projectImages: [String: NSImage] = [:]
    private var projectMissing: Set<String> = []
    private var projectRequested: Set<String> = []
    private let queue = DispatchQueue(label: "timeglade.icons", qos: .utility)
    private var timer: Timer?

    private var sitesDir: URL { AppPaths.dataDir.appendingPathComponent("icons/sites") }
    private var projectsDir: URL { AppPaths.dataDir.appendingPathComponent("icons/projects") }

    func start() {
        indexApps()
        reloadSiteList()
        refreshFavicons()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshFavicons() }
        }
    }

    // MARK: apps

    private var appIndexReady = false
    private var indexing = false

    /// Looks through the Applications folders in the background (a few hundred plist reads); icons show a generic
    /// app icon until it finishes.
    private func indexApps() {
        guard !indexing else { return }
        indexing = true
        lastAppIndex = Date()
        queue.async {
            let map = Self.buildAppIndex()
            DispatchQueue.main.async {
                let store = IconStore.shared
                store.appPaths = map
                store.appImages.removeAll()
                store.appIndexReady = true
                store.indexing = false
                store.version += 1
            }
        }
    }

    nonisolated private static func buildAppIndex() -> [String: String] {
        var map: [String: String] = [:]
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    home + "/Applications"]
        func add(_ appPath: String) {
            let file = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            map[file.lowercased()] = appPath
            if let info = NSDictionary(contentsOfFile: appPath + "/Contents/Info.plist") {
                for k in ["CFBundleDisplayName", "CFBundleName"] { if let n = info[k] as? String { map[n.lowercased()] = appPath } }
            }
        }
        for d in dirs {
            for item in (try? fm.contentsOfDirectory(atPath: d)) ?? [] {
                let p = d + "/" + item
                if item.hasSuffix(".app") { add(p) }
                else if !item.hasPrefix(".") {          // one level deeper, e.g. "Chrome Apps.localized"
                    for sub in (try? fm.contentsOfDirectory(atPath: p)) ?? [] where sub.hasSuffix(".app") { add(p + "/" + sub) }
                }
            }
        }
        return map
    }

    func hasApp(_ name: String) -> Bool { appPaths[name.lowercased()] != nil }

    func appIcon(_ name: String) -> NSImage {
        let key = name.lowercased()
        if let i = appImages[key] { return i }
        if appPaths[key] == nil, Date().timeIntervalSince(lastAppIndex) > 60 { indexApps() }
        if let p = appPaths[key] {
            let image = NSWorkspace.shared.icon(forFile: p)
            appImages[key] = image
            return image
        }
        // Not found (or still indexing): running apps are known right away; otherwise show the generic icon without caching it.
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == key }), let icon = running.icon {
            return icon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    // MARK: sites

    private func reloadSiteList() {
        siteHosts = ((try? FileManager.default.contentsOfDirectory(atPath: sitesDir.path)) ?? [])
            .filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }
        siteHostNorms = siteHosts.map { ($0, ProjectResolver.norm($0)) }
        siteResolved.removeAll()
    }

    /// Off while the Sites and Pages tabs are both hidden.
    nonisolated(unsafe) static var faviconsEnabled = true

    private func refreshFavicons() {
        guard Self.faviconsEnabled else { return }
        let dir = sitesDir
        queue.async {
            let n = FaviconImporter.run(into: dir)
            DispatchQueue.main.async {
                guard n > 0 else { return }
                IconStore.shared.reloadSiteList()
                IconStore.shared.version += 1
            }
        }
    }

    /// `label` is a domain ("github.com") or a site name taken from a page title ("YouTube").
    func siteIcon(_ label: String) -> NSImage? {
        if let r = siteResolved[label] { return r }
        let image = resolveSite(label)
        siteResolved[label] = image
        return image
    }

    private func resolveSite(_ label: String) -> NSImage? {
        var host = label.lowercased().trimmingCharacters(in: .whitespaces)
        if host.contains("."), !host.contains(" ") {
            if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
            if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
            var parts = host.split(separator: ".").map(String.init)
            while parts.count >= 2 {                       // gemini.google.com -> google.com
                if let img = NSImage(contentsOf: sitesDir.appendingPathComponent(parts.joined(separator: ".") + ".png")) { return img }
                parts.removeFirst()
            }
            return nil
        }
        let key = ProjectResolver.norm(label)
        guard key.count >= 4 else { return nil }
        let match = siteHostNorms.filter { $0.norm.contains(key) }.min { $0.host.count < $1.host.count }?.host
        return match.flatMap { NSImage(contentsOf: sitesDir.appendingPathComponent($0 + ".png")) }
    }

    // MARK: projects

    private var localProjects: [String: String]?

    /// A local project folder whose name equals `name` ignoring case and punctuation (a GitHub repository "vitals" -> "Vitals").
    func localProject(matching name: String) -> String? {
        if localProjects == nil {
            var map: [String: String] = [:]
            let fm = FileManager.default
            for root in EngineConfig.load().roots.map({ ($0 as NSString).expandingTildeInPath }) {
                for item in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where !item.hasPrefix(".") {
                    map[ProjectResolver.norm(item)] = map[ProjectResolver.norm(item)] ?? item
                }
            }
            localProjects = map
        }
        return localProjects?[ProjectResolver.norm(name)]
    }

    /// Returns the icon if it is already known; otherwise starts looking for one and returns nil for now.
    func projectIcon(_ name: String) -> NSImage? {
        if let i = projectImages[name] { return i }
        if projectMissing.contains(name) || projectRequested.contains(name) { return nil }
        projectRequested.insert(name)
        let cache = projectsDir.appendingPathComponent(name + ".png")
        let roots = EngineConfig.load().roots.map { ($0 as NSString).expandingTildeInPath }
        queue.async {
            let fm = FileManager.default
            var data: Data?
            if let attrs = try? fm.attributesOfItem(atPath: cache.path), let d = attrs[.modificationDate] as? Date,
               Date().timeIntervalSince(d) < 7 * 86400 {
                data = try? Data(contentsOf: cache)
                if data?.count == 1 { data = nil }          // marker file: searched before, nothing found
                else if data != nil { Self.publish(name, data); return }
                else {}
            }
            if (try? Data(contentsOf: cache))?.count == 1, let d = (try? fm.attributesOfItem(atPath: cache.path))?[.modificationDate] as? Date,
               Date().timeIntervalSince(d) < 7 * 86400 { Self.publish(name, nil); return }
            var dir: String?
            for r in roots where fm.fileExists(atPath: r + "/" + name) { dir = r + "/" + name; break }
            if let dir, let hit = ProjectIconFinder.find(in: dir),
               let img = NSImage(contentsOfFile: hit.path), let png = IconImage.png(from: img) {
                try? fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? png.write(to: cache)
                Self.publish(name, png)
            } else {
                try? fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data([0]).write(to: cache)
                Self.publish(name, nil)
            }
        }
        return nil
    }

    nonisolated private static func publish(_ name: String, _ png: Data?) {
        DispatchQueue.main.async {
            let store = IconStore.shared
            if let png, let img = NSImage(data: png) { store.projectImages[name] = img } else { store.projectMissing.insert(name) }
            store.version += 1
        }
    }
}

// MARK: - views

private struct Tile: View {
    let size: CGFloat
    let letter: String
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25).fill(Color.primary.opacity(0.12))
            .frame(width: size, height: size)
            .overlay(Text(letter).font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(.secondary))
    }
}

struct AppIconView: View {
    let name: String
    var size: CGFloat = 20
    @ObservedObject private var icons = IconStore.shared
    var body: some View {
        Image(nsImage: icons.appIcon(name)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}

struct SiteIconView: View {
    let label: String
    var size: CGFloat = 20
    @ObservedObject private var icons = IconStore.shared
    var body: some View {
        if let img = icons.siteIcon(label) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            Tile(size: size, letter: String(label.first(where: { $0.isLetter || $0.isNumber }) ?? "•").uppercased())
        }
    }
}

struct ProjectIconView: View {
    let name: String
    var size: CGFloat = 20
    @ObservedObject private var icons = IconStore.shared
    var body: some View {
        if let img = icons.projectIcon(name) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            Circle().fill(Theme.color(for: name)).frame(width: 8, height: 8).frame(width: size, height: size)
        }
    }
}
