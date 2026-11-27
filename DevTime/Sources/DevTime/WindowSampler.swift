import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

struct Sample {
    var ts: Double
    var app: String
    var title: String
    var url: String
    var idle: Double
    var mic = false
    var call = ""
}

/// What you are looking at right now: front app, its window title (needs Accessibility access) and
/// how long since your last keyboard or mouse input.
enum WindowSampler {
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    /// Set from the visible tabs: what the sampler is allowed to look at (main thread only).
    nonisolated(unsafe) static var readsBrowserAddress = true
    nonisolated(unsafe) static var detectsCalls = true

    /// Shows the macOS prompt (once) that leads to the Accessibility settings.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let privateWindow = try! NSRegularExpression(pattern: "private browsing|incognito|inprivate|private window", options: [.caseInsensitive])

    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    /// Reads the address bar of a browser window (Firefox-based browsers such as Zen don't expose the page address
    /// any other way). Looks through the window's toolbar for a text field that is the address bar.
    /// The address-bar element found last time, per window, so most samples are one attribute read instead of a tree search.
    private static var cachedBar: (window: AXUIElement, field: AXUIElement)?

    private static func normalized(_ v: String) -> String? {
        let t = v.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if t.contains("://") || t.hasPrefix("about:") { return t }
        return t.contains(" ") ? t : "https://" + t
    }

    static func addressBarURL(in window: AXUIElement) -> String? {
        if let c = cachedBar, CFEqual(c.window, window) {
            if let v = attribute(c.field, kAXValueAttribute) as? String, let u = normalized(v) { return u }
            cachedBar = nil
        }
        return searchAddressBar(in: window)
    }

    private static func searchAddressBar(in window: AXUIElement) -> String? {
        let deadline = Date().addingTimeInterval(0.25)
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 1500, Date() < deadline {
            let (el, depth) = queue.removeFirst()
            visited += 1
            let role = attribute(el, kAXRoleAttribute) as? String
            if role == (kAXTextFieldRole as String) || role == (kAXComboBoxRole as String) {
                let ident = (attribute(el, "AXIdentifier") as? String) ?? ""
                let desc = ((attribute(el, kAXDescriptionAttribute) as? String) ?? "").lowercased()
                let label = ((attribute(el, kAXTitleAttribute) as? String) ?? "").lowercased()
                if ident.contains("urlbar") || desc.contains("address") || label.contains("address") || desc.contains("search or enter") {
                    if let v = attribute(el, kAXValueAttribute) as? String, let u = normalized(v) {
                        cachedBar = (window, el)
                        return u
                    }
                }
            }
            if depth < 9, let kids = attribute(el, kAXChildrenAttribute) as? [AXUIElement] {
                for k in kids { queue.append((k, depth + 1)) }
            }
        }
        return nil
    }

    static func current(now: Double = Date().timeIntervalSince1970) -> Sample? {
        guard let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName else { return nil }
        var title = "", url = ""
        if accessibilityTrusted {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.3)
            var win: CFTypeRef?
            if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &win) != .success {
                _ = AXUIElementCopyAttributeValue(ax, kAXMainWindowAttribute as CFString, &win)
            }
            if let win, CFGetTypeID(win) == AXUIElementGetTypeID() {
                let w = win as! AXUIElement
                var t: CFTypeRef?
                if AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t) == .success { title = (t as? String) ?? "" }
                var d: CFTypeRef?
                if AXUIElementCopyAttributeValue(w, kAXDocumentAttribute as CFString, &d) == .success { url = (d as? String) ?? "" }
                if url.isEmpty, readsBrowserAddress, Rollup.browsers.contains(name) { url = addressBarURL(in: w) ?? "" }
                // Private windows: remember only that a browser was in use, never the page.
                if privateWindow.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil { title = ""; url = "" }
            }
        }
        var sample = Sample(ts: now, app: name, title: title, url: url, idle: idleSeconds())
        if detectsCalls {
            sample.mic = MeetingRules.micActive()
            if sample.mic { sample.call = MeetingRules.callService(frontApp: name, title: title, url: url) }
        }
        return sample
    }
}
