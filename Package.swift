// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Plume",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Plume",
            path: "Sources/Plume",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
