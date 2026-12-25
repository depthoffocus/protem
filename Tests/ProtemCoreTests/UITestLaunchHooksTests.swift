import Foundation
import ProtemCore
import XCTest

final class UITestLaunchHooksTests: XCTestCase {
  private func parse(
    _ args: [String] = [],
    _ env: [String: String] = [:],
    bundleID: String? = "io.github.depthoffocus.protem",
    isDebug: Bool = false
  ) -> UITestLaunchHooks? {
    UITestLaunchHookParser.parse(
      arguments: args, environment: env, bundleIdentifier: bundleID, isDebug: isDebug)
  }

  func testDisabledWithoutFlag() {
    XCTAssertNil(parse([], bundleID: "io.github.depthoffocus.protem.uitest"))
    XCTAssertNil(parse([], bundleID: "io.github.depthoffocus.protem", isDebug: true))
  }

  func testFlagRejectedForProductionRelease() {
    XCTAssertNil(parse(["-uiTesting"], bundleID: "io.github.depthoffocus.protem"))
    XCTAssertNil(parse(["-uiTesting"], bundleID: "io.github.depthoffocus.protem.dev"))
    XCTAssertNil(parse([], ["PROTEM_UI_TESTING": "1"], bundleID: "io.github.depthoffocus.protem"))
  }

  func testFlagAcceptedForUITestBundleAndDebug() {
    XCTAssertEqual(
      parse(["-uiTesting"], bundleID: "io.github.depthoffocus.protem.uitest")?.defaultsSuiteName,
      "io.github.depthoffocus.protem.uitest.uitest")
    XCTAssertNotNil(parse(["-uiTesting"], bundleID: "io.github.depthoffocus.protem", isDebug: true))
    XCTAssertNotNil(
      parse(
        [], ["PROTEM_UI_TESTING": "1"], bundleID: "io.github.depthoffocus.protem", isDebug: true))
  }

  func testLogDirectoryResetAndSeed() {
    let hooks = parse(
      [
        "-uiTesting", "-uiTestResetState", "-logDirectory", "/tmp/protem-uitest",
        "-uiTestSeedProfileName", "Seed", "-uiTestSeedProfileCommand", "echo hi",
        "-uiTestSeedProfileEnvironment", #"[{"name":"A","value":"1"}]"#,
      ],
      bundleID: "io.github.depthoffocus.protem.uitest")
    XCTAssertEqual(hooks?.resetState, true)
    XCTAssertEqual(
      hooks?.logDirectory, URL(fileURLWithPath: "/tmp/protem-uitest", isDirectory: true))
    XCTAssertEqual(
      hooks?.seedProfile,
      UITestSeedProfile(
        name: "Seed", command: "echo hi", environment: [EnvVar(name: "A", value: "1")]))
  }

  func testEnvironmentOverridesAndSeedNeedsNameAndCommand() {
    let hooks = parse(
      ["-uiTesting"], ["PROTEM_LOG_DIRECTORY": "/tmp/env-log", "PROTEM_UI_TEST_RESET_STATE": "1"],
      bundleID: "io.github.depthoffocus.protem.uitest")
    XCTAssertEqual(hooks?.logDirectory?.path, "/tmp/env-log")
    XCTAssertEqual(hooks?.resetState, true)
    XCTAssertNil(hooks?.seedProfile)

    XCTAssertNil(
      parse(
        ["-uiTesting", "-uiTestSeedProfileName", "OnlyName"],
        bundleID: "io.github.depthoffocus.protem.uitest")?.seedProfile)
  }

  func testMalformedSeedEnvironmentFallsBackToEmpty() {
    let hooks = parse(
      [
        "-uiTesting", "-uiTestSeedProfileName", "Seed", "-uiTestSeedProfileCommand", "true",
        "-uiTestSeedProfileEnvironment", "not-json",
      ],
      bundleID: "io.github.depthoffocus.protem.uitest")
    XCTAssertEqual(hooks?.seedProfile, UITestSeedProfile(name: "Seed", command: "true"))
  }
}
