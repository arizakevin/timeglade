// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pairclock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pairclock",
            path: "Sources/Pairclock",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
