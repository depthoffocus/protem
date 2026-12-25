import Darwin
import Foundation

/// Source of "now", injected so time-dependent logic can be driven
/// deterministically in tests instead of reading the wall clock.
public protocol Clock {
  var now: Date { get }
}

/// Production clock: the wall clock.
public struct SystemClock: Clock {
  public init() {}
  public var now: Date { Date() }
}

/// Abstraction over the subset of `UserDefaults` the app uses, so stores
/// can be suite-scoped (tests) or in-memory instead of `.standard`.
public protocol DefaultsStoring {
  func object(forKey defaultKey: String) -> Any?
  func string(forKey defaultKey: String) -> String?
  func data(forKey defaultKey: String) -> Data?
  func integer(forKey defaultKey: String) -> Int
  func set(_ value: Any?, forKey defaultKey: String)
  func removeObject(forKey defaultKey: String)
}

/// `DefaultsStoring` backed by a `UserDefaults` instance. Production code
/// passes `.standard`; tests pass a suite-scoped store.
public struct UserDefaultsStore: DefaultsStoring {
  private let defaults: UserDefaults
  public init(_ defaults: UserDefaults) {
    self.defaults = defaults
  }
  public func object(forKey defaultKey: String) -> Any? {
    defaults.object(forKey: defaultKey)
  }
  public func string(forKey defaultKey: String) -> String? {
    defaults.string(forKey: defaultKey)
  }
  public func data(forKey defaultKey: String) -> Data? {
    defaults.data(forKey: defaultKey)
  }
  public func integer(forKey defaultKey: String) -> Int {
    defaults.integer(forKey: defaultKey)
  }
  public func set(_ value: Any?, forKey defaultKey: String) {
    defaults.set(value, forKey: defaultKey)
  }
  public func removeObject(forKey defaultKey: String) {
    defaults.removeObject(forKey: defaultKey)
  }
}

/// Dictionary-backed `DefaultsStoring` for tests that want no on-disk
/// state at all.
public final class InMemoryDefaultsStore: DefaultsStoring {
  private var values: [String: Any] = [:]
  public init() {}
  public func object(forKey defaultKey: String) -> Any? { values[defaultKey] }
  public func string(forKey defaultKey: String) -> String? { values[defaultKey] as? String }
  public func data(forKey defaultKey: String) -> Data? { values[defaultKey] as? Data }
  public func integer(forKey defaultKey: String) -> Int {
    (values[defaultKey] as? NSNumber)?.intValue ?? 0
  }
  public func set(_ value: Any?, forKey defaultKey: String) {
    if let value { values[defaultKey] = value } else { values.removeValue(forKey: defaultKey) }
  }
  public func removeObject(forKey defaultKey: String) {
    values.removeValue(forKey: defaultKey)
  }
}

/// Source of the base environment a spawned task inherits before a
/// profile's variables are overlaid.
public protocol BaseEnvironmentProviding {
  var entries: [String] { get }
}

/// Production base environment: the process's global `environ` array,
/// read afresh on each access.
public struct ProcessEnvironmentProvider: BaseEnvironmentProviding {
  public init() {}
  public var entries: [String] {
    var result: [String] = []
    var i = 0
    while let entry = environ[i] {
      result.append(String(cString: entry))
      i += 1
    }
    return result
  }
}

/// Abstraction over the "Open at Login" registration, so the UI-test
/// flavour can no-op it instead of touching `SMAppService`.
public protocol LoginItemService {
  var isEnabled: Bool { get }
  func setEnabled(_ enabled: Bool) throws
}

/// Production defaults shared by the app's entry points, keeping the
/// flavour-dependent lookups (standard defaults, `~/Library/Logs/...`)
/// in one place.
public enum ProductionDependencies {
  public static var defaults: DefaultsStoring { UserDefaultsStore(.standard) }
  public static var clock: Clock { SystemClock() }
  public static var baseEnvironment: BaseEnvironmentProviding { ProcessEnvironmentProvider() }

  /// `~/Library/Logs/<baseName>` for the current flavour, as derived
  /// from `AppInfo` (see `LogManager`'s convenience initializer).
  public static func logDirectory(fileManager: FileManager = .default) -> URL {
    let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    return library.appendingPathComponent("Logs/\(AppInfo.baseName)", isDirectory: true)
  }
}
