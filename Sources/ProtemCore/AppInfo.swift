import Foundation

/// Central build-flavor info: whether this is a dev build and the app's
/// display names. A debug build (`swift run`) counts as dev; a release
/// build is dev when its bundle ID ends in `.dev` (as set by
/// `make-app.sh dev`).
public enum AppInfo {
  /// The app's version, e.g. "0.1.0". The single source of truth:
  /// `make-app.sh` extracts this into the bundle's
  /// `CFBundleShortVersionString`, so the two can't drift.
  public static let version = "1.0.2"

  /// Copyright line. `make-app.sh` extracts this into the bundle's
  /// `NSHumanReadableCopyright`, which the About panel displays.
  public static let copyright = "© 2026 Michael Houghton / Depth of Focus Ltd"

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
