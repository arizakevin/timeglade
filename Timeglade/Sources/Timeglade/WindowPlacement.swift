import AppKit

/// Where Timeglade's windows open. Same rules in every MacUtilities app (see its README, "Window placement"):
/// - Settings and setup: centered on the screen with the pointer, slightly above the middle, every time they open.
/// - Main windows: keep the size and position the user gave them, unless that spot is off every screen.
/// - The pop-up stays anchored under the menu-bar icon (StatusItemController), not here.
@MainActor
enum WindowPlacement {
    /// The screen the user is working on: the one under the pointer, which is also the screen whose menu bar
    /// they clicked or where they pressed a shortcut.
    static var pointerScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    /// Centers horizontally, and a little above the vertical middle as macOS does, inside the visible area.
    static func center(_ window: NSWindow, on screen: NSScreen? = nil) {
        guard let area = (screen ?? pointerScreen)?.visibleFrame else { return window.center() }
        window.layoutIfNeeded()
        let size = window.frame.size
        let x = area.midX - size.width / 2
        // Two thirds of the free space below, one third above.
        let y = area.minY + max(0, area.height - size.height) * 2 / 3
        window.setFrameOrigin(NSPoint(x: max(area.minX, x), y: y))
    }

    /// For windows that remember their place: re-center when less than a quarter of it is on any screen
    /// (a disconnected monitor, a changed arrangement).
    static func keepOnScreen(_ window: NSWindow) {
        let frame = window.frame
        let visible = NSScreen.screens.map { $0.visibleFrame.intersection(frame) }
            .map { $0.width * $0.height }.max() ?? 0
        if visible < frame.width * frame.height / 4 { center(window) }
    }
}

extension NSWindow {
    /// For `windowWillClose`, when the window is built anew the next time. SwiftUI keeps running a closed window's
    /// `.task` loops and timers (the checks in Settings and setup) for as long as its content exists, also after the
    /// app lets go of the window. Waits until the close is done: the button that closed it is part of that content.
    func discardContentAfterClose() {
        DispatchQueue.main.async { self.contentViewController = nil }
    }
}
