import AppKit
import Carbon.HIToolbox
import SwiftUI

/// `--test-shortcuts` (see docs/DETAILS.md): every way to end recording a shortcut. Exits 1 if any check fails.
/// Refuses to run from the app bundle, where it would change the real shortcuts.
enum ShortcutTest {
    @MainActor static func run() -> Bool {
        guard Bundle.main.bundleIdentifier == nil else {
            print("Run .build/release/Timeglade instead: inside the app this would change your shortcuts.")
            return false
        }
        _ = NSApplication.shared
        GlobalShortcut.registerDefaults()
        GlobalShortcut.allCases.forEach { $0.resetToDefault() }
        let center = ShortcutCenter(actions: [:])
        var ok = true
        func check(_ name: String, _ passed: Bool) {
            print(passed ? "ok   " : "FAIL ", name)
            ok = ok && passed
        }
        func press(_ keyCode: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) {
            center.record(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: UInt16(keyCode))!)
        }

        center.startRecording(.panel)
        check("a click starts recording", center.recording == .panel)
        press(kVK_ANSI_K, "k", [])
        check("a plain key is refused and recording goes on", center.rejected && center.recording == .panel)
        press(kVK_ANSI_K, "k", [.command, .option])
        check("a combination is stored and ends recording", center.recording == nil && GlobalShortcut.panel.display == "⌥⌘K")
        center.startRecording(.panel)
        GlobalShortcut.panel.resetToDefault()
        center.apply()
        check("reset while recording ends it, with the default back",
              center.recording == nil && GlobalShortcut.panel.display == GlobalShortcut.panel.defaultDisplay)
        center.startRecording(.panel)
        press(kVK_Escape, "\u{1b}", [])
        check("Esc cancels", center.recording == nil && GlobalShortcut.panel.display == GlobalShortcut.panel.defaultDisplay)
        center.startRecording(.panel)
        center.startRecording(.window)
        check("only one field records at a time", center.recording == .window)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check("leaving the window cancels", center.recording == nil)
        print(ok ? "all shortcut checks passed" : "some shortcut checks failed")
        return ok
    }
}
