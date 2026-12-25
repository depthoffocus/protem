import Foundation

/// Central build-flavor info: whether this is a dev build and the app's
/// display names. A debug build (`swift run`) counts as dev; a release
/// build is dev when its bundle ID ends in `.dev` (the Debug
/// configuration in `project.yml`).
public enum AppInfo {
  /// The app's version, e.g. "1.0.2". Read from the generated
  /// `Info.plist` (`CFBundleShortVersionString`), whose source of truth
  /// is `MARKETING_VERSION` in `project.yml`. The fallback only covers
  /// contexts with no app bundle, e.g. `swift test` before the Xcode
  /// project takes over.
  public static var version: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
  }

  /// Copyright line, read from the generated `Info.plist`
  /// (`NSHumanReadableCopyright`); the source of truth is
  /// `INFOPLIST_KEY_NSHUMREADABLECOPYRIGHT` in `project.yml`.
  public static var copyright: String {
    Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? ""
  }

  /// Project homepage, linked from the About panel's credits.
  public static let homepageURL = URL(string: "https://github.com/depthoffocus/protem")!

  /// Whether this is a UI-test build (bundle ID ending in `.uitest`).
  /// Checked before `isDev`/`baseName` so test runs never share state
  /// with either flavour.
  public static var isUITest: Bool {
    Bundle.main.bundleIdentifier?.hasSuffix(".uitest") == true
  }

  /// Whether this was built with `DEBUG` defined (debug build).
  public static var isDebugBuild: Bool {
    #if DEBUG
      return true
    #else
      return false
    #endif
  }

  public static var isDev: Bool {
    #if DEBUG
      return true
    #else
      return Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
    #endif
  }

  /// "Protem", "Protem (dev)", or "Protem (uitest)" — for UI titles.
  public static var displayName: String {
    if isUITest { return "Protem (uitest)" }
    return isDev ? "Protem (dev)" : "Protem"
  }

  /// "Protem - v0.1.0" or "Protem (dev) - v0.1.0" — the menu's section
  /// header.
  public static var headerTitle: String {
    "\(displayName) - v\(version)"
  }

  /// "Protem", "Protem-dev", or "Protem-uitest" — for file-system
  /// names. The `.uitest` flavour gets its own directory even when
  /// launched without the launch hooks, so a stray test run cannot
  /// touch real logs.
  public static var baseName: String {
    if isUITest { return "Protem-uitest" }
    return isDev ? "Protem-dev" : "Protem"
  }
}
