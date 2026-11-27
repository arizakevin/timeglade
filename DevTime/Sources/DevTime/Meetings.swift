import Foundation
import AppKit
import CoreAudio
import Darwin

enum MeetingCategory: String { case meeting, calendar, messaging }

struct MeetingClass { var category: MeetingCategory; var service: String }

/// Recognises calls and meetings, calendar time and messaging from the front app, its window title and the page address.
enum MeetingRules {
    /// service -> (app name, website) used to pick an icon.
    static let icons: [String: (app: String?, host: String?)] = [
        "Zoom": ("zoom.us", "zoom.us"), "Microsoft Teams": ("Microsoft Teams", "teams.microsoft.com"),
        "Google Meet": (nil, "meet.google.com"), "FaceTime": ("FaceTime", nil), "Webex": ("Webex", "webex.com"),
        "Slack Huddle": ("Slack", "slack.com"), "Skype": ("Skype", "skype.com"), "Whereby": (nil, "whereby.com"),
        "Google Calendar": (nil, "calendar.google.com"), "Calendar": ("Calendar", nil), "Fantastical": ("Fantastical", nil),
        "Outlook Calendar": (nil, "outlook.office.com"),
        "WhatsApp": ("WhatsApp", "whatsapp.com"), "WhatsApp Web": (nil, "web.whatsapp.com"), "Telegram": ("Telegram", "telegram.org"),
        "Messages": ("Messages", nil), "Slack": ("Slack", "slack.com"), "Discord": ("Discord", "discord.com"),
        "Signal": ("Signal", "signal.org"), "Microsoft Teams chat": ("Microsoft Teams", "teams.microsoft.com"),
    ]

    private static func host(_ url: String) -> String? {
        guard let h = URL(string: url)?.host?.lowercased() else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func classify(app: String, title: String, url: String) -> MeetingClass? {
        let t = title.lowercased()
        if Rollup.browsers.contains(app) {
            if let h = host(url) {
                if h == "meet.google.com" { return .init(category: .meeting, service: "Google Meet") }
                if h == "zoom.us" || h.hasSuffix(".zoom.us") { return .init(category: .meeting, service: "Zoom") }
                if h == "teams.microsoft.com" || h == "teams.live.com" { return .init(category: .meeting, service: "Microsoft Teams") }
                if h == "whereby.com" || h.hasSuffix(".whereby.com") { return .init(category: .meeting, service: "Whereby") }
                if h == "app.slack.com" { return .init(category: t.contains("huddle") ? .meeting : .messaging, service: t.contains("huddle") ? "Slack Huddle" : "Slack") }
                if h == "calendar.google.com" { return .init(category: .calendar, service: "Google Calendar") }
                if h.hasPrefix("outlook.") && url.contains("/calendar") { return .init(category: .calendar, service: "Outlook Calendar") }
                if h == "web.whatsapp.com" { return .init(category: .messaging, service: "WhatsApp Web") }
                if h == "web.telegram.org" { return .init(category: .messaging, service: "Telegram") }
                if h == "discord.com" && url.contains("/channels") { return .init(category: .messaging, service: "Discord") }
            }
            // address not readable: fall back to the window title
            if t.contains("google meet") || t.hasPrefix("meet –") || t.hasPrefix("meet -") { return .init(category: .meeting, service: "Google Meet") }
            if t.contains("google calendar") { return .init(category: .calendar, service: "Google Calendar") }
            if t.contains("whatsapp") { return .init(category: .messaging, service: "WhatsApp Web") }
            if t.contains("microsoft teams") { return .init(category: .messaging, service: "Microsoft Teams chat") }
            return nil
        }
        switch app.lowercased() {
        case "zoom.us", "zoom":
            return (t.contains("meeting") || t.contains("webinar") || t.contains("screen shar")) ? .init(category: .meeting, service: "Zoom") : nil
        case "microsoft teams", "microsoft teams (work or school)", "msteams", "teams":
            return (t.contains("meeting") || t.contains("call")) ? .init(category: .meeting, service: "Microsoft Teams")
                                                                : .init(category: .messaging, service: "Microsoft Teams chat")
        case "facetime": return .init(category: .meeting, service: "FaceTime")
        case "webex", "cisco webex meetings": return .init(category: .meeting, service: "Webex")
        case "skype": return .init(category: .meeting, service: "Skype")
        case "slack": return .init(category: t.contains("huddle") ? .meeting : .messaging, service: t.contains("huddle") ? "Slack Huddle" : "Slack")
        case "discord": return .init(category: .messaging, service: "Discord")
        case "calendar": return .init(category: .calendar, service: "Calendar")
        case "fantastical": return .init(category: .calendar, service: "Fantastical")
        case "whatsapp": return .init(category: .messaging, service: "WhatsApp")
        case "telegram": return .init(category: .messaging, service: "Telegram")
        case "messages": return .init(category: .messaging, service: "Messages")
        case "signal": return .init(category: .messaging, service: "Signal")
        default: return nil
        }
    }

    // MARK: call detection (microphone in use)

    /// True while any app is recording from the default microphone. Reading this needs no permission.
    static func micActive() -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr, device != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var run = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &run, 0, nil, &size, &running) == noErr && running != 0
    }

    private static func processRunning(_ name: String) -> Bool {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var buf = [CChar](repeating: 0, count: 256)
        for i in 0..<Int(max(n, 0)) where pids[i] > 0 {
            if proc_name(pids[i], &buf, 256) > 0, String(cString: buf) == name { return true }
        }
        return false
    }

    /// The call service in use right now, or "" when you're not on a call. A call is the microphone being on while
    /// a meeting window is in front, or while Zoom's meeting helper (CptHost) / FaceTime is running.
    static func callService(frontApp: String, title: String, url: String) -> String {
        guard micActive() else { return "" }
        if let c = classify(app: frontApp, title: title, url: url), c.category == .meeting { return c.service }
        if processRunning("CptHost") { return "Zoom" }
        if NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == "FaceTime" }) { return "FaceTime" }
        return ""
    }
}
