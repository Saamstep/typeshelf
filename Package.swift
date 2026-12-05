// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Typeshelf",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Typeshelf",
            path: "Sources/Typeshelf"
        )
    ],
    swiftLanguageModes: [.v5]
)
