import AppKit

/// The SF Symbols a task profile can use as its icon.
///
/// A profile stores the *base* (unfilled) symbol name. While the task is
/// running, the menu bar shows the `.fill` variant of that name; when it is
/// stopped, the base variant. Every symbol in `all` has a `.fill` variant.
enum ProfileIcons {
    /// The symbol used when a profile has no icon of its own; also the
    /// default for newly created profiles.
    static let defaultSymbol = "terminal"

    /// Every symbol a profile can be given, in picker order.
    static let all: [String] = {
        var symbols = "abcdefghijklmnopqrstuvwxyz".map { "\($0).circle" }
        symbols += "0123456789".map { "\($0).circle" }
        symbols += [
            "smallcircle.filled.circle",
            "star.square",
            "terminal",
            "cpu",
            "sparkles.tv",
            "memorychip",
            "ellipsis.circle",
            "ellipsis.rectangle",
            "externaldrive.connected.to.line.below",
        ]
        return symbols
    }()

    /// The symbol image to display for a profile symbol in the given state.
    /// The filled state uses the `.fill` variant, falling back to the base
    /// name if that variant does not exist; an unknown symbol falls back to
    /// the default icon.
    static func image(for symbol: String,
                      filled: Bool,
                      pointSize: CGFloat? = nil,
                      accessibilityDescription: String? = nil) -> NSImage? {
        var name = filled ? symbol + ".fill" : symbol
        if NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription) == nil {
            name = symbol
        }
        if NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription) == nil {
            name = filled ? defaultSymbol + ".fill" : defaultSymbol
        }
        guard var image = NSImage(systemSymbolName: name,
                                  accessibilityDescription: accessibilityDescription) else {
            return nil
        }
        if let pointSize {
            image = image.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)) ?? image
        }
        return image
    }
}
