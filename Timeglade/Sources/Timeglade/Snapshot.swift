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
}
