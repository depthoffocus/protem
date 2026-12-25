import XCTest

@testable import ProtemCore

final class TaskControllerTests: XCTestCase {
  /// Decodes the C-string env array `spawnEnvironment` returns.
  private func decode(_ envp: [UnsafeMutablePointer<CChar>?]) -> [String] {
    var entries: [String] = []
    for pointer in envp {
      guard let pointer else { break }
      entries.append(String(cString: pointer))
    }
    return entries
  }

  func testSpawnEnvironmentOverridesBaseAndSkipsInvalidNames() {
    // The test process inherits the real `environ`; assert relative
    // behaviour: a profile entry overrides any same-named entry and
    // empty/`=` names are dropped.
    let entries = decode(
      TaskController.spawnEnvironment(
        overriding: [
          EnvVar(name: "PATH", value: "/custom"),
          EnvVar(name: "PROTEM_TEST_OVERLAY", value: "yes"),
          EnvVar(name: "", value: "ignored"),
          EnvVar(name: "BAD=NAME", value: "ignored"),
        ]))
    XCTAssertEqual(entries.filter { $0.hasPrefix("PATH=") }, ["PATH=/custom"])
    XCTAssertTrue(entries.contains("PROTEM_TEST_OVERLAY=yes"))
    XCTAssertFalse(entries.contains { $0.hasPrefix("=ignored") })
    XCTAssertFalse(entries.contains { $0.hasPrefix("BAD=NAME=") })
  }

  func testSpawnEnvironmentLaterEntryWins() {
    let entries = decode(
      TaskController.spawnEnvironment(
        overriding: [
          EnvVar(name: "DUP", value: "first"),
          EnvVar(name: "DUP", value: "second"),
        ]))
    XCTAssertEqual(entries.filter { $0.hasPrefix("DUP=") }, ["DUP=second"])
  }
}
