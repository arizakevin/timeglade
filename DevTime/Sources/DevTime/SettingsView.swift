import SwiftUI

/// Show or hide tabs. A hidden tab also stops the data source that only it needs.
struct TabSettingsView: View {
    @ObservedObject var store: Store

    private func stops(_ lens: Lens) -> String {
        switch lens {
        case .projects: "Stops reading Claude Code logs and building project time. The time in the menu bar goes away."
        case .apps: "Stops counting time per app."
        case .sites: "Stops reading the browser address bar and refreshing site icons."
        case .pages: "Stops recording page titles."
        case .meetings: "Stops checking whether your microphone is in use."
        case .github: "Stops asking GitHub for your activity."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tabs").font(.system(size: 13, weight: .semibold))
            ForEach(Lens.allCases) { lens in
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lens.title).font(.system(size: 12))
                        Text(stops(lens)).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(get: { store.isVisible(lens) }, set: { store.setVisible(lens, $0) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            Divider()
            Text("Hidden tabs keep the data already collected; nothing is deleted. Window sampling stops only when every tab that uses it is hidden, and at least one tab always stays visible.")
                .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
    }
}
