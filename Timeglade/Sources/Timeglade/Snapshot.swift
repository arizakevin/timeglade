import SwiftUI
import AppKit

enum Snapshot {
    @MainActor
    static func render(store: Store, to path: String, period: Period, history: Bool) {
        store.period = period
        store.refreshNow()
        let view: AnyView = history
            ? AnyView(MainView(store: store, windowed: true).frame(width: 820, height: 760))
            : AnyView(MainView(store: store).background(Color(nsColor: .windowBackgroundColor)))
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("snapshot failed\n".utf8)); return
        }
        try? png.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }

    /// The Claude tab as it looks in the menu-bar panel.
    @MainActor
    static func renderLimits(to path: String, stateDir: String, command: String) {
        let limits = ClaudeLimits(autoStart: false)
        limits.loadNow(command: command, stateDir: stateDir)
        let view = VStack(alignment: .leading, spacing: 12) {
            LensBar(selection: .constant(.claude), lenses: Lens.tracked.filter { $0 != .pages } + [.claude])
            Divider().opacity(0.5)
            LimitsDetail(limits: limits)
        }
        .padding(16)
        .frame(width: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        // A real window and a window capture (needs Screen Recording): ImageRenderer can't draw AppKit-backed pickers.
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
        try? capture.run()
        capture.waitUntilExit()
        print("wrote \(path)")
    }
}
