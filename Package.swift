// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Rondel",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Rondel",
            path: "Sources/Rondel",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
