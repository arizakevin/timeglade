import Foundation
import AppKit

enum IconImage {
    /// Decodes any image the system understands and re-encodes it as a small square PNG.
    static func png(from data: Data, size: Int = 64) -> Data? {
        guard let img = NSImage(data: data), img.isValid else { return nil }
        return png(from: img, size: size)
    }

    static func png(from img: NSImage, size: Int = 64) -> Data? {
        guard img.size.width > 0, img.size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let s = CGFloat(size)
        let scale = min(s / img.size.width, s / img.size.height)
        let w = img.size.width * scale, h = img.size.height * scale
        img.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

/// Finds an icon for a project folder: app icon sets (iOS/macOS), Android launcher icons, web favicons and logos.
enum ProjectIconFinder {
    private static let skip: Set<String> = ["node_modules", ".git", "Pods", "DerivedData", "build", ".build", "dist", "Carthage",
                                            "vendor", "venv", ".venv", ".next", "target", "Library", "site-packages", "__pycache__",
                                            ".claude", ".worktrees", "worktrees", "coverage", ".gradle", "out"]

    struct Hit { var path: String; var score: Int; var why: String }

    static func find(in dir: String) -> Hit? {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles]) else { return nil }
        var best: Hit?
        var visited = 0
        for case let url as URL in en {
            visited += 1
            if visited > 40_000 { break }
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if skip.contains(name) || en.level > 7 { en.skipDescendants(); continue }
                if name.hasSuffix(".appiconset"), let png = appIconSetImage(url.path) {
                    consider(&best, Hit(path: png, score: 100 - en.level, why: "app icon set"))
                    en.skipDescendants()
                }
                continue
            }
            guard let hit = score(path: url.path, name: name, level: en.level) else { continue }
            consider(&best, hit)
        }
        return best
    }

    private static func consider(_ best: inout Hit?, _ hit: Hit) {
        if best == nil || hit.score > best!.score { best = hit }
    }

    private static func score(path: String, name: String, level: Int) -> Hit? {
        let n = name.lowercased()
        let ext = (n as NSString).pathExtension
        guard ["png", "svg", "ico", "jpg", "jpeg", "icns", "webp"].contains(ext) else { return nil }
        var s: Int
        var why: String
        if n.hasPrefix("apple-touch-icon") { s = 90; why = "touch icon" }
        else if n == "ic_launcher.png" || n == "ic_launcher_round.png" {
            s = path.contains("xxxhdpi") ? 86 : path.contains("xxhdpi") ? 84 : 78; why = "Android launcher icon"
        }
        else if n.hasPrefix("android-chrome-512") || n.hasPrefix("icon-512") || n == "icon512.png" { s = 80; why = "web app icon" }
        else if n.hasPrefix("android-chrome-192") || n.hasPrefix("icon-192") || n == "icon192.png" || n == "logo512.png" { s = 76; why = "web app icon" }
        else if n == "icon.png" || n == "icon.icns" || n == "app-icon.png" || n == "appicon.png" { s = 75; why = "app icon" }
        else if n == "icon.svg" { s = 72; why = "icon" }
        else if n == "favicon.svg" { s = 70; why = "favicon" }
        else if n == "favicon.png" { s = 68; why = "favicon" }
        else if n.hasPrefix("favicon") && ext == "ico" { s = 60; why = "favicon" }
        else if n.hasPrefix("logo") { s = 50; why = "logo" }
        else { return nil }
        if path.contains("/public/") || path.contains("/static/") || path.contains("/res/") { s += 3 }
        s -= level
        return Hit(path: path, score: s, why: why)
    }

    /// The largest image listed in an AppIcon.appiconset.
    private static func appIconSetImage(_ dir: String) -> String? {
        guard let data = FileManager.default.contents(atPath: dir + "/Contents.json"),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let images = json["images"] as? [[String: Any]] else { return nil }
        var best: (px: Double, file: String)?
        for i in images {
            guard let file = i["filename"] as? String else { continue }
            let size = ((i["size"] as? String)?.split(separator: "x").first.flatMap { Double($0) }) ?? 0
            let scale = ((i["scale"] as? String)?.dropLast().description).flatMap { Double($0) } ?? 1
            if best == nil || size * scale > best!.px { best = (size * scale, file) }
        }
        return best.map { dir + "/" + $0.file }
    }
}

/// Reads site icons from the browsers' own local favicon databases. Nothing is downloaded.
enum FaviconImporter {
    private static var chromiumBases: [String] {
        let s = NSHomeDirectory() + "/Library/Application Support/"
        return ["Google/Chrome", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Arc/User Data", "Vivaldi", "Chromium"].map { s + $0 }
    }

    private static var firefoxBases: [String] {
        let s = NSHomeDirectory() + "/Library/Application Support/"
        return ["Firefox/Profiles", "zen/Profiles"].map { s + $0 }
    }

    /// Writes one PNG per site into `dir`; returns how many sites were saved.
    @discardableResult
    static func run(into dir: URL) -> Int {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var best: [String: (width: Int, data: Data)] = [:]

        func offer(_ pageURL: String, _ data: Data, _ width: Int) {
            guard let host = URL(string: pageURL)?.host?.lowercased(), !host.isEmpty, host != "localhost" else { return }
            let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            // prefer the biggest icon up to 128 px; otherwise the smallest one above that
            func rank(_ w: Int) -> Int { w <= 128 ? w : 1000 - w }
            if best[h] == nil || rank(width) > rank(best[h]!.width) { best[h] = (width, data) }
        }

        for base in chromiumBases {
            for profile in ((try? fm.contentsOfDirectory(atPath: base)) ?? []) where profile == "Default" || profile.hasPrefix("Profile ") {
                harvest(file: base + "/" + profile + "/Favicons", sql: """
                    SELECT m.page_url, b.image_data, b.width FROM icon_mapping m
                    JOIN favicon_bitmaps b ON b.icon_id = m.icon_id WHERE b.image_data IS NOT NULL
                    """, offer: offer)
            }
        }
        for base in firefoxBases {
            for profile in ((try? fm.contentsOfDirectory(atPath: base)) ?? []) {
                harvest(file: base + "/" + profile + "/favicons.sqlite", sql: """
                    SELECT p.page_url, i.data, i.width FROM moz_icons_to_pages ip
                    JOIN moz_pages_w_icons p ON p.id = ip.page_id JOIN moz_icons i ON i.id = ip.icon_id WHERE i.data IS NOT NULL
                    """, offer: offer)
            }
        }

        var saved = 0
        for (host, v) in best {
            let file = dir.appendingPathComponent(host.replacingOccurrences(of: "/", with: "_") + ".png")
            guard let png = IconImage.png(from: v.data, size: 48) else { continue }
            if (try? png.write(to: file)) != nil { saved += 1 }
        }
        return saved
    }

    /// Browsers keep their database open, so read a copy.
    private static func harvest(file: String, sql: String, offer: (String, Data, Int) -> Void) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file) else { return }
        let tmp = fm.temporaryDirectory.appendingPathComponent("timeglade-fav-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("db.sqlite").path
        guard (try? fm.copyItem(atPath: file, toPath: copy)) != nil else { return }
        for ext in ["-wal", "-shm"] where fm.fileExists(atPath: file + ext) { try? fm.copyItem(atPath: file + ext, toPath: copy + ext) }
        guard let db = Database(path: copy, readOnly: false) else { return }
        let rows = db.query(sql, [], { r -> (String, Data?, Int) in (r.text(0), r.blob(1), Int(r.int(2))) })
        for (url, data, width) in rows { if let data { offer(url, data, width) } }
    }
}
