import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The shortcuts that work from any app. Each is stored as four UserDefaults keys
/// (`shortcut.<id>.enabled|keyCode|modifiers|display`), so views can read them with `@AppStorage`.
enum GlobalShortcut: String, CaseIterable, Identifiable {
    case panel
    case window

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "Open or close the menu-bar panel"
        case .window: "Open the Timeglade window"
        }
    }

    var enabledKey: String { "shortcut.\(rawValue).enabled" }
    var keyCodeKey: String { "shortcut.\(rawValue).keyCode" }
    var modifiersKey: String { "shortcut.\(rawValue).modifiers" }
    var displayKey: String { "shortcut.\(rawValue).display" }

    /// ⌃⌥⌘T and ⇧⌃⌥⌘T, both on. (⌥⌘D is the Dock's, ⌃⌥T is a common window-manager shortcut.)
    var defaults: [String: Any] {
        switch self {
        case .panel:
            [enabledKey: true, keyCodeKey: kVK_ANSI_T, modifiersKey: controlKey | optionKey | cmdKey, displayKey: "⌃⌥⌘T"]
        case .window:
            [enabledKey: true, keyCodeKey: kVK_ANSI_T, modifiersKey: controlKey | optionKey | shiftKey | cmdKey, displayKey: "⌃⌥⇧⌘T"]
        }
    }

    var defaultDisplay: String { defaults[displayKey] as? String ?? "" }

    static func registerDefaults() {
        var all: [String: Any] = [:]
        for shortcut in allCases { all.merge(shortcut.defaults) { $1 } }
        all[ShortcutHints.key] = true
        UserDefaults.standard.register(defaults: all)
    }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    var display: String { UserDefaults.standard.string(forKey: displayKey) ?? "" }

    func store(_ combo: KeyCombo) {
        let defaults = UserDefaults.standard
        defaults.set(Int(combo.keyCode), forKey: keyCodeKey)
        defaults.set(Int(combo.modifiers), forKey: modifiersKey)
        defaults.set(combo.display, forKey: displayKey)
    }

    func resetToDefault() {
        for key in defaults.keys { UserDefaults.standard.removeObject(forKey: key) }
    }
}

/// A key plus Carbon modifier flags, and how to show it.
struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    /// From a key press while recording. Needs ⌘, ⌥ or ⌃, so plain typing never becomes a global shortcut.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        var carbon = 0
        var symbols = ""
        if flags.contains(.control) { carbon |= controlKey; symbols += "⌃" }
        if flags.contains(.option) { carbon |= optionKey; symbols += "⌥" }
        if flags.contains(.shift) { carbon |= shiftKey; symbols += "⇧" }
        if flags.contains(.command) { carbon |= cmdKey; symbols += "⌘" }
        guard let key = Self.keyName(event) else { return nil }
        keyCode = UInt32(event.keyCode)
        modifiers = UInt32(carbon)
        display = symbols + key
    }

    private static func keyName(_ event: NSEvent) -> String? {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = special[Int(event.keyCode)] { return name }
        if Int(event.keyCode) == kVK_Escape { return nil }
        guard let characters = event.charactersIgnoringModifiers?.uppercased(), !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return characters
    }
}

/// Registers the enabled global shortcuts and re-registers them after a change in Settings.
@MainActor
@Observable
final class ShortcutCenter {
    /// Shortcuts that are on but could not be registered (another app already uses the combination).
    private(set) var conflicts: Set<GlobalShortcut> = []
    /// The shortcut whose field is waiting for a new combination. One at a time.
    private(set) var recording: GlobalShortcut?
    /// The last key press had no ⌘, ⌥ or ⌃.
    private(set) var rejected = false

    @ObservationIgnored private var hotKeys: [GlobalShortcut: HotKey] = [:]
    @ObservationIgnored private let actions: [GlobalShortcut: () -> Void]
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var focusObserver: Any?

    init(actions: [GlobalShortcut: () -> Void]) {
        self.actions = actions
    }

    /// Also ends any recording, so a reset or the on/off switch never leaves a field waiting for keys.
    func apply() {
        endRecording()
        hotKeys.removeAll() // HotKey unregisters on deinit
        var failed: Set<GlobalShortcut> = []
        let defaults = UserDefaults.standard
        for shortcut in GlobalShortcut.allCases where shortcut.isEnabled {
            guard let action = actions[shortcut] else { continue }
            let keyCode = defaults.integer(forKey: shortcut.keyCodeKey)
            let modifiers = defaults.integer(forKey: shortcut.modifiersKey)
            if let hotKey = HotKey(keyCode: keyCode, modifiers: modifiers, action: action) {
                hotKeys[shortcut] = hotKey
            } else {
                failed.insert(shortcut)
            }
        }
        conflicts = failed
        let on = GlobalShortcut.allCases.filter(\.isEnabled).map { "\($0.rawValue)=\($0.display)" }.joined(separator: " ")
        Log.shortcuts.notice("Global shortcuts on: \(on, privacy: .public); taken by another app: \(failed.map(\.rawValue).sorted().joined(separator: ", "), privacy: .public)")
    }

    /// Waits for a new combination for `shortcut`. Esc, or leaving the window, cancels.
    func startRecording(_ shortcut: GlobalShortcut) {
        endRecording()
        recording = shortcut
        hotKeys.removeAll() // while recording, the old shortcuts must not fire
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
        focusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRecording() }
        }
    }

    /// Ends the recording and turns the shortcuts back on.
    func stopRecording() {
        if recording != nil { apply() }
    }

    func record(_ event: NSEvent) {
        guard let recording else { return }
        if Int(event.keyCode) == kVK_Escape {
            stopRecording()
        } else if let combo = KeyCombo(event: event) {
            recording.store(combo)
            stopRecording()
        } else {
            rejected = true
            NSSound.beep()
        }
    }

    private func endRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        keyMonitor = nil
        focusObserver = nil
        recording = nil
        rejected = false
    }
}

/// Whether the small shortcut hints show in the panel and the window.
enum ShortcutHints {
    static let key = "hints.show"
}

/// One line naming the global shortcuts that are on, e.g. "⌃⌥⌘T panel   ⌃⌥⇧⌘T window   from any app".
struct GlobalShortcutHint: View {
    @AppStorage(ShortcutHints.key) private var show = true
    @AppStorage(GlobalShortcut.panel.enabledKey) private var panelOn = true
    @AppStorage(GlobalShortcut.panel.displayKey) private var panelKeys = GlobalShortcut.panel.defaultDisplay
    @AppStorage(GlobalShortcut.window.enabledKey) private var windowOn = true
    @AppStorage(GlobalShortcut.window.displayKey) private var windowKeys = GlobalShortcut.window.defaultDisplay

    var body: some View {
        let parts = [panelOn ? "\(panelKeys) panel" : nil, windowOn ? "\(windowKeys) window" : nil].compactMap { $0 }
        if show, !parts.isEmpty {
            Text(parts.joined(separator: "   ") + "   from any app")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help("Change these in Settings › Shortcuts")
        }
    }
}

/// Click, then press a combination. Esc cancels.
struct ShortcutRecorder: View {
    let shortcut: GlobalShortcut
    let center: ShortcutCenter
    @AppStorage private var display: String

    init(shortcut: GlobalShortcut, center: ShortcutCenter) {
        self.shortcut = shortcut
        self.center = center
        _display = AppStorage(wrappedValue: "", shortcut.displayKey)
    }

    private var recording: Bool { center.recording == shortcut }

    var body: some View {
        Button {
            recording ? center.stopRecording() : center.startRecording(shortcut)
        } label: {
            Text(recording ? (center.rejected ? "Add ⌘, ⌥ or ⌃" : "Type shortcut…") : display)
                .monospacedDigit()
                .frame(minWidth: 96)
        }
        .help("Click, then press the new shortcut. Esc cancels.")
        .onDisappear { if recording { center.stopRecording() } }
    }
}
