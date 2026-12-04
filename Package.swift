// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Protem",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "Protem",
            path: "Sources/Protem"
        )
    ]
)
