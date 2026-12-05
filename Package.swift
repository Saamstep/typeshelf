// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Typeshelf",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Typeshelf",
            path: "Sources/Typeshelf"
        ),
        .testTarget(
            name: "TypeshelfTests",
            dependencies: ["Typeshelf"],
            path: "Tests/TypeshelfTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
