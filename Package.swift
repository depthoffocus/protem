// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Protem",
  platforms: [
    .macOS(.v26)
  ],
  targets: [
    .executableTarget(
      name: "Protem",
      path: "Sources/Protem"
    )
  ],
  swiftLanguageModes: [.v5]
)
