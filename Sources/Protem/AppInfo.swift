import Foundation

/// Central build-flavor info: whether this is a dev build and the app's
/// display names. A debug build (`swift run`) counts as dev; a release
/// build is dev when its bundle ID ends in `.dev` (as set by
/// `make-app.sh dev`).
enum AppInfo {
    /// The app's version, e.g. "0.1.0". The single source of truth:
    /// `make-app.sh` extracts this into the bundle's
    /// `CFBundleShortVersionString`, so the two can't drift.
    static let version = "1.0.1"

    /// Copyright line. `make-app.sh` extracts this into the bundle's
    /// `NSHumanReadableCopyright`, which the About panel displays.
    static let copyright = "© 2026 Michael Houghton / Depth of Focus Ltd"

    /// Project homepage, linked from the About panel's credits.
    static let homepageURL = URL(string: "https://github.com/depthoffocus/protem/")!

    static var isDev: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
        #endif
    }

    /// "Protem" or "Protem (dev)" — for UI titles.
    static var displayName: String {
        isDev ? "Protem (dev)" : "Protem"
    }

    /// "Protem - v0.1.0" or "Protem (dev) - v0.1.0" — the menu's section
    /// header.
    static var headerTitle: String {
        "\(displayName) - v\(version)"
    }

    /// "Protem" or "Protem-dev" — for file-system names.
    static var baseName: String {
        isDev ? "Protem-dev" : "Protem"
    }
}
