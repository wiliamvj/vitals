// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Vitals",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Vitals", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
