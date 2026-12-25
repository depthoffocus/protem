import Foundation

/// A single profile to seed the app with on a UI-test launch.
public struct UITestSeedProfile: Equatable {
  public var name: String
  public var command: String
  public var environment: [EnvVar]

  public init(name: String, command: String, environment: [EnvVar] = []) {
    self.name = name
    self.command = command
    self.environment = environment
  }
}

/// Launch hooks for UI tests, parsed from launch arguments / environment.
///
/// These exist so `ProtemUITests` (Phase 5) can launch the app against
/// isolated state: a suite-scoped defaults store, a temporary log
/// directory, and a deterministic seeded profile. They are gated: the
/// parser returns `nil` unless the app was launched with `-uiTesting`
/// *and* it is a test flavour — a bundle ID ending in `.uitest`, or a
/// `DEBUG` build — so the hooks cannot leak into a production launch.
/// When enabled, `AppDelegate` always uses `defaultsSuiteName` (never
/// `UserDefaults.standard`), so test runs cannot touch real state.
public struct UITestLaunchHooks: Equatable {
  /// Clear the suite-scoped defaults keys before loading state.
  public var resetState: Bool
  /// Log directory override; `nil` keeps the flavour default.
  public var logDirectory: URL?
  /// Profile to replace the loaded set with; `nil` keeps stored state.
  public var seedProfile: UITestSeedProfile?
  /// Suite name for the isolated `UserDefaults` store.
  public var defaultsSuiteName: String

  public init(
    resetState: Bool = false,
    logDirectory: URL? = nil,
    seedProfile: UITestSeedProfile? = nil,
    defaultsSuiteName: String
  ) {
    self.resetState = resetState
    self.logDirectory = logDirectory
    self.seedProfile = seedProfile
    self.defaultsSuiteName = defaultsSuiteName
  }
}

public enum UITestLaunchHookParser {
  /// Launch argument enabling the hooks, or the `PROTEM_UI_TESTING=1`
  /// environment equivalent (for manual / `swift run` launches).
  public static let enableArgument = "-uiTesting"
  public static let enableEnvironmentKey = "PROTEM_UI_TESTING"

  /// `-logDirectory <path>` / `PROTEM_LOG_DIRECTORY`.
  public static let logDirectoryArgument = "-logDirectory"
  public static let logDirectoryEnvironmentKey = "PROTEM_LOG_DIRECTORY"

  /// `-uiTestResetState` / `PROTEM_UI_TEST_RESET_STATE=1`.
  public static let resetStateArgument = "-uiTestResetState"
  public static let resetStateEnvironmentKey = "PROTEM_UI_TEST_RESET_STATE"

  /// Seed profile, given as `-uiTestSeedProfileName`,
  /// `-uiTestSeedProfileCommand`, and an optional JSON array of
  /// `{"name": ..., "value": ...}` objects in
  /// `-uiTestSeedProfileEnvironment`.
  public static let seedNameArgument = "-uiTestSeedProfileName"
  public static let seedCommandArgument = "-uiTestSeedProfileCommand"
  public static let seedEnvironmentArgument = "-uiTestSeedProfileEnvironment"

  /// Parses `arguments` (e.g. `CommandLine.arguments`) and `environment`.
  /// Returns `nil` unless the hooks are enabled *and* the flavour gate
  /// passes (`.uitest` bundle ID or a `DEBUG` build).
  public static func parse(
    arguments: [String],
    environment: [String: String],
    bundleIdentifier: String?,
    isDebug: Bool
  ) -> UITestLaunchHooks? {
    let enabled =
      arguments.contains(enableArgument)
      || environment[enableEnvironmentKey] == "1"
    guard enabled,
      isDebug || bundleIdentifier?.hasSuffix(".uitest") == true
    else { return nil }

    let suiteName = (bundleIdentifier ?? "Protem") + ".uitest"

    var logDirectory: URL?
    if let path = value(of: logDirectoryArgument, in: arguments)
      ?? environment[logDirectoryEnvironmentKey], !path.isEmpty
    {
      logDirectory = URL(fileURLWithPath: path, isDirectory: true)
    }

    let resetState =
      arguments.contains(resetStateArgument)
      || environment[resetStateEnvironmentKey] == "1"

    var seedProfile: UITestSeedProfile?
    if let name = value(of: seedNameArgument, in: arguments),
      let command = value(of: seedCommandArgument, in: arguments)
    {
      var env: [EnvVar] = []
      if let json = value(of: seedEnvironmentArgument, in: arguments),
        let data = json.data(using: .utf8),
        let decoded = try? JSONDecoder().decode([EnvVar].self, from: data)
      {
        env = decoded
      }
      seedProfile = UITestSeedProfile(name: name, command: command, environment: env)
    }

    return UITestLaunchHooks(
      resetState: resetState,
      logDirectory: logDirectory,
      seedProfile: seedProfile,
      defaultsSuiteName: suiteName)
  }

  /// The argument following the first occurrence of `flag`, if any.
  private static func value(of flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag),
      arguments.indices.contains(index + 1)
    else { return nil }
    return arguments[index + 1]
  }
}
