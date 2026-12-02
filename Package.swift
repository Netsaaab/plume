// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CoursEnSourdine",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "CoursEnSourdine",
            path: "Sources/CoursEnSourdine",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
