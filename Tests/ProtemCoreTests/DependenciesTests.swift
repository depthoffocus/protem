import XCTest

@testable import ProtemCore

final class MutableClock: Clock {
  var now: Date
  init(_ date: Date) { now = date }
  func advance(by interval: TimeInterval) { now = now.addingTimeInterval(interval) }
}

final class FakeEnvironmentProvider: BaseEnvironmentProviding {
  let entries: [String]
  init(_ entries: [String]) { self.entries = entries }
}

final class DependenciesTests: XCTestCase {
  func testInMemoryDefaultsStoreRoundTripAndRemoval() {
    let store = InMemoryDefaultsStore()
    XCTAssertNil(store.object(forKey: "missing"))
    store.set("value", forKey: "key")
    store.set(42, forKey: "number")
    store.set(Data([1, 2]), forKey: "blob")
    XCTAssertEqual(store.string(forKey: "key"), "value")
    XCTAssertEqual(store.integer(forKey: "number"), 42)
    XCTAssertEqual(store.data(forKey: "blob"), Data([1, 2]))
    store.removeObject(forKey: "key")
    XCTAssertNil(store.string(forKey: "key"))
  }

  func testUserDefaultsStoreWrapsSuite() {
    let suite = "ProtemCoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = UserDefaultsStore(defaults)
    store.set("v", forKey: "k")
    XCTAssertEqual(defaults.string(forKey: "k"), "v")
    XCTAssertEqual(store.string(forKey: "k"), "v")
  }

  func testSpawnEnvironmentUsesInjectedBase() {
    let entries = decode(
      TaskController.spawnEnvironment(
        overriding: [EnvVar(name: "BASE_VAR", value: "overridden")],
        base: ["BASE_VAR=original", "OTHER=kept"]))
    XCTAssertEqual(entries, ["OTHER=kept", "BASE_VAR=overridden"])
  }

  func testSpawnEnvironmentSkipsDuplicateAndInvalidInInjectedBase() {
    let entries = decode(
      TaskController.spawnEnvironment(
        overriding: [
          EnvVar(name: "X", value: "1"),
          EnvVar(name: "X", value: "2"),
          EnvVar(name: "", value: "ignored"),
        ],
        base: ["X=base"]))
    XCTAssertEqual(entries, ["X=2"])
  }

  func testLogManagerArchivesWithInjectedClockName() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ProtemCoreTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clock = MutableClock(Date(timeIntervalSince1970: 1_735_689_600))  // 2025-01-01 UTC
    let manager = LogManager(
      directory: dir, defaults: InMemoryDefaultsStore(), clock: clock)
    manager.rotationMode = .keep(3)
    try "current".write(to: manager.currentLogURL, atomically: true, encoding: .utf8)
    _ = try manager.rotateForStart()
    let names = try FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: nil
    )
    .map(\.lastPathComponent)
    // Archive name derives from the injected clock, not the wall clock.
    XCTAssertTrue(names.contains { $0.hasPrefix("task-2025-01-01_") && $0.hasSuffix(".log") })
    XCTAssertTrue(names.contains("task.log"))
  }

  func testTaskControllerRunsWithInjectedEnvironmentAndClock() throws {
    let logFile = FileManager.default.temporaryDirectory
      .appendingPathComponent("ProtemCoreTests-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: logFile) }
    FileManager.default.createFile(atPath: logFile.path, contents: nil)
    let started = Date(timeIntervalSince1970: 1_700_000_000)
    let clock = MutableClock(started)
    let controller = TaskController(
      environmentProvider: FakeEnvironmentProvider(["PROTEM_MARKER=from-provider"]),
      clock: clock,
      pollInterval: .milliseconds(20),
      killGrace: 0.05,
      pollQueue: .global())
    let finished = expectation(description: "task finishes")
    controller.onStateChange = { running in
      if !running { finished.fulfill() }
    }
    try controller.start(
      logFile: logFile, command: "printf '%s' \"$PROTEM_MARKER\"")
    XCTAssertEqual(controller.startedAt, started)
    XCTAssertTrue(controller.isRunning)
    wait(for: [finished], timeout: 5)
    XCTAssertFalse(controller.isRunning)
    XCTAssertNil(controller.startedAt)
    XCTAssertEqual(try String(contentsOf: logFile, encoding: .utf8), "from-provider")
  }

  func testTaskControllerEscalatesToKillAfterInjectedGrace() throws {
    let logFile = FileManager.default.temporaryDirectory
      .appendingPathComponent("ProtemCoreTests-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: logFile) }
    FileManager.default.createFile(atPath: logFile.path, contents: nil)
    let clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
    let controller = TaskController(
      clock: clock, pollInterval: .milliseconds(20), killGrace: 0.05,
      pollQueue: .global())
    let finished = expectation(description: "task killed after grace")
    controller.onStateChange = { running in
      if !running { finished.fulfill() }
    }
    try controller.start(logFile: logFile, command: "sleep 30")
    controller.stop()
    clock.advance(by: 10)  // past grace without waiting on wall clock
    wait(for: [finished], timeout: 5)
    XCTAssertFalse(controller.isRunning)
  }

  private func decode(_ envp: [UnsafeMutablePointer<CChar>?]) -> [String] {
    var entries: [String] = []
    for pointer in envp {
      guard let pointer else { break }
      entries.append(String(cString: pointer))
    }
    return entries
  }
}
