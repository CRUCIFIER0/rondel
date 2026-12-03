// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "PDFOrbit",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "PDFOrbit",
            path: "Sources/PDFOrbit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
