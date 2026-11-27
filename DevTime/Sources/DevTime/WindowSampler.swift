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
}

/// What you are looking at right now: front app, its window title (needs Accessibility access) and
/// how long since your last keyboard or mouse input.
enum WindowSampler {
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }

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
            }
        }
        return Sample(ts: now, app: name, title: title, url: url, idle: idleSeconds())
    }
}
