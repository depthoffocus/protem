import XCTest

@testable import ProtemCore

final class TaskProfileTests: XCTestCase {
  func testCodableRoundTrip() throws {
    var profile = TaskProfile(name: "Build", command: "make\n")
    profile.environment = [EnvVar(name: "A", value: "1"), EnvVar(name: "B", value: "2")]
    profile.iconSymbol = "cpu"
    let decoded = try JSONDecoder().decode(
      TaskProfile.self, from: JSONEncoder().encode(profile))
    XCTAssertEqual(decoded, profile)
  }

  func testDecodeLegacyProfileWithoutEnvironmentOrIcon() throws {
    let json = #"{"id":"00000000-0000-0000-0000-000000000001","name":"Old","command":"echo hi"}"#
    let profile = try JSONDecoder().decode(TaskProfile.self, from: Data(json.utf8))
    XCTAssertEqual(profile.environment, [])
    XCTAssertEqual(profile.iconSymbol, TaskProfile.defaultIconSymbol)
  }

  func testNewProfileDefaults() {
    let profile = TaskProfile(name: "New", command: "")
    XCTAssertEqual(profile.environment, [])
    XCTAssertEqual(profile.iconSymbol, TaskProfile.defaultIconSymbol)
  }
}
