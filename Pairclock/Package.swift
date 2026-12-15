// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pairclock",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")],
    targets: [
        .executableTarget(
            name: "Pairclock",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Pairclock",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
