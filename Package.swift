// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Protem",
  platforms: [
    .macOS(.v26)
  ],
  products: [
    // Temporary SwiftPM split (Phase 1): the XcodeGen project in Phase 4
    // replaces this, and Phase 5 deletes this file.
    .library(name: "ProtemCore", targets: ["ProtemCore"]),
    .executable(name: "Protem", targets: ["Protem"]),
  ],
  targets: [
    .target(
      name: "ProtemCore",
      path: "Sources/ProtemCore"
    ),
    .executableTarget(
      name: "Protem",
      dependencies: ["ProtemCore"],
      path: "Sources/Protem"
    ),
    .testTarget(
      name: "ProtemCoreTests",
      dependencies: ["ProtemCore"],
      path: "Tests/ProtemCoreTests"
    ),
  ],
  swiftLanguageModes: [.v5]
)
