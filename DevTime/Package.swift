// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DevTime",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DevTime",
            path: "Sources/DevTime",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
