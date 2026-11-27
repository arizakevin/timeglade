import AppKit
import SwiftUI

/// The borderless, translucent panel that menu-bar apps such as Control Center use: rounded corners, system blur, no arrow.
private final class MenuPanel: NSPanel {
    var onResignKey: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func resignKey() { super.resignKey(); onResignKey?() }
    override func cancelOperation(_ sender: Any?) { close() }
}

/// A dark wash over the blur in dark mode (menus and panels from other apps are darker than the bare material); nothing in light mode.
private final class TintView: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = dark ? NSColor.black.withAlphaComponent(0.28).cgColor : NSColor.clear.cgColor
    }
}

/// A menu-bar item that opens a panel on left-click and a regular menu on right-click (or ctrl-click).
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: MenuPanel
    private var size: NSSize
    private var closedAt = Date.distantPast
    private let makeMenu: () -> NSMenu
    var onWillShow: (() -> Void)?
    var onDidClose: (() -> Void)?

    init<Content: View>(symbol: String, title: String, size: NSSize, content: Content, makeMenu: @escaping () -> NSMenu) {
        self.makeMenu = makeMenu
        self.size = size
        panel = MenuPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.title = title
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.onResignKey = { [weak self] in self?.closePopover() }

        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []                 // the panel's size decides, not the SwiftUI ideal size
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            // The same Liquid Glass the system gives its own menu-bar panels.
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 16
            glass.contentView = hosting
            panel.contentView = glass
        } else {
            let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            blur.material = .menu
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 12
            blur.layer?.cornerCurve = .continuous
            blur.layer?.masksToBounds = true
            let tint = TintView(frame: blur.bounds)
            tint.autoresizingMask = [.width, .height]
            blur.addSubview(tint)
            hosting.frame = blur.bounds
            blur.addSubview(hosting)
            panel.contentView = blur
        }
    }

    func setTitle(_ text: String) { statusItem.button?.title = text.isEmpty ? "" : " " + text }
    var isShown: Bool { panel.isVisible }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if panel.isVisible {
            closePopover()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {     // the click that just dismissed the panel must not reopen it
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem.button, let buttonWindow = button.window, !panel.isVisible else { return }
        onWillShow?()
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = anchor.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let y = anchor.minY - size.height - 6
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func closePopover() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        closedAt = Date()
        onDidClose?()
    }

    private func showMenu() {
        closePopover()
        statusItem.menu = makeMenu()
        statusItem.button?.performClick(nil)     // shows the menu attached to the item
        statusItem.menu = nil                    // so the next left-click opens the panel again
    }
}

/// Menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

extension NSMenuItem {
    static func header(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }
}
