import XCTest

@testable import ProtemCore

final class LogManagerTests: XCTestCase {
  private var tempDir: URL!
  private var defaults: UserDefaults!
  private var suiteName: String!

  override func setUpWithError() throws {
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ProtemCoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    suiteName = "ProtemCoreTests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)!
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: tempDir)
    defaults?.removePersistentDomain(forName: suiteName)
  }

  private func manager() -> LogManager {
    LogManager(directory: tempDir, defaults: defaults)
  }

  private func seedLog(_ text: String) throws {
    try text.write(to: manager().currentLogURL, atomically: true, encoding: .utf8)
  }

  func testDefaultRotationModeIsKeep3() {
    XCTAssertEqual(manager().rotationMode, .keep(3))
  }

  func testRotationModeRoundTripsThroughDefaults() {
    let manager = manager()
    manager.rotationMode = .reset
    XCTAssertEqual(manager.rotationMode, .reset)
    manager.rotationMode = .keep(5)
    XCTAssertEqual(manager.rotationMode, .keep(5))
    manager.rotationMode = .none
    XCTAssertEqual(manager.rotationMode, .none)
  }

  func testLegacyResetRawValue4RemapsToReset() {
    defaults.set(4, forKey: "logRotationMode")
    XCTAssertEqual(manager().rotationMode, .reset)
    XCTAssertEqual(defaults.integer(forKey: "logRotationMode"), -1)
  }

  func testNoneLeavesExistingLogInPlace() throws {
    try seedLog("previous")
    let manager = manager()
    manager.rotationMode = .none
    let url = try manager.rotateForStart()
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "previous")
  }

  func testNoneCreatesMissingLog() throws {
    let manager = manager()
    manager.rotationMode = .none
    let url = try manager.rotateForStart()
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
  }

  func testResetDiscardsWithoutArchiving() throws {
    try seedLog("previous")
    let manager = manager()
    manager.rotationMode = .reset
    let url = try manager.rotateForStart()
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "")
    let archives = try FileManager.default.contentsOfDirectory(
      at: tempDir, includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasPrefix("task-") && $0 != url }
    XCTAssertTrue(archives.isEmpty)
  }

  func testKeepArchivesPreviousAndPrunesToN() throws {
    let manager = manager()
    manager.rotationMode = .keep(2)
    // Pre-seed two archives (lexicographic == chronological) plus a live log.
    try "old1".write(
      to: tempDir.appendingPathComponent("task-2020-01-01_00-00-00.log"), atomically: true,
      encoding: .utf8)
    try "old2".write(
      to: tempDir.appendingPathComponent("task-2021-01-01_00-00-00.log"), atomically: true,
      encoding: .utf8)
    try seedLog("current")
    let url = try manager.rotateForStart()
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "")
    let archives = try FileManager.default.contentsOfDirectory(
      at: tempDir, includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasPrefix("task-") && $0 != url }
    .map(\.lastPathComponent).sorted()
    XCTAssertEqual(archives.count, 2)
    XCTAssertFalse(archives.contains("task-2020-01-01_00-00-00.log"))
  }

  func testKeepOnMissingLogCreatesFresh() throws {
    let manager = manager()
    manager.rotationMode = .keep(3)
    let url = try manager.rotateForStart()
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
  }
}
