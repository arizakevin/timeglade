// The About window: who makes Timeglade, how to support it and where to get help.

import AppKit
import SwiftUI

enum About {
    static let name = "Timeglade"
    static let repository = "https://github.com/arizakevin/timeglade"
    static let website = "https://www.chelonelabs.xyz/tools/timeglade"
    static let thanks = "If Timeglade helped you organize your week, or just showed you where it went, you can buy me a chocolate. It helps me keep these little tools free."
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}

struct AboutView: View {
    var icon: NSImage = NSApp.applicationIconImage
    @State private var checksForUpdates = true

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: icon).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(About.name).font(.title2.weight(.semibold))
                        Text("Version \(About.version)").foregroundStyle(.secondary)
                        Text("Made by Kevin Ariza at Chelone Labs. Free and open source.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                if Updater.shared.isAvailable {
                    Toggle("Check for updates automatically", isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { Updater.shared.automaticallyChecks = checksForUpdates }
                    Button("Check for Updates…") { Updater.shared.checkForUpdates() }
                }
            }

            Section("Enjoying \(About.name)?") {
                Text(About.thanks)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                link("Buy Me a Chocolate on Ko-fi", "cup.and.saucer.fill", "https://ko-fi.com/kevinariza")
                link("Sponsor on GitHub", "heart", "https://github.com/sponsors/arizakevin")
                link("Star \(About.name) on GitHub", "star", About.repository)
                Text("A star is free and helps other Mac users find it.").font(.caption).foregroundStyle(.secondary)
            }

            Section("Help") {
                link("Report a Problem or Suggest an Idea", "exclamationmark.bubble", About.repository + "/issues/new")
                link("\(About.name) Website", "safari", About.website)
                link("Every Option Explained", "book", About.repository + "/blob/main/docs/DETAILS.md")
            }

            Section("More from Chelone Labs") {
                Link(destination: URL(string: "https://sitekeepapp.com")!) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sitekeep")
                        Text("Your bookmarks and web apps, one keystroke away. On the App Store for Mac, iPhone and iPad.")
                            .font(.caption)
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .multilineTextAlignment(.leading)
                    }
                }
                link("More Free Mac Tools", "square.grid.2x2", "https://www.chelonelabs.xyz/tools")
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { if Updater.shared.isAvailable { checksForUpdates = Updater.shared.automaticallyChecks } }
    }

    private func link(_ title: String, _ symbol: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) { Label(title, systemImage: symbol) }
    }
}
