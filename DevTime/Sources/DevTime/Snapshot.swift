import SwiftUI
import AppKit

enum Snapshot {
    @MainActor
    static func render(store: Store, to path: String, period: Period, history: Bool) {
        store.period = period
        let view: AnyView = history
            ? AnyView(HistoryView(store: store).frame(width: 820, height: 680)
                .background(Color(nsColor: .windowBackgroundColor)))
            : AnyView(PopoverView(store: store))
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
