import AppKit

/// A grid of the symbols a profile icon can be set to, shown in a popover
/// when the user clicks a profile's icon in the profile list. The symbol
/// currently in use is shown in its filled variant; clicking a symbol
/// reports it via `onPick`.
final class IconPickerView: NSView {

    private static let columns = 8
    private static let cellSize: CGFloat = 44
    private static let spacing: CGFloat = 4
    private static let margin: CGFloat = 8

    /// The size the popover content should be, for the full grid.
    static var contentSize: NSSize {
        let count = ProfileIcons.all.count
        let rows = (count + columns - 1) / columns
        return NSSize(
            width: margin * 2 + CGFloat(columns) * cellSize + CGFloat(columns - 1) * spacing,
            height: margin * 2 + CGFloat(rows) * cellSize + CGFloat(rows - 1) * spacing)
    }

    /// Fires with the symbol the user clicked.
    var onPick: ((String) -> Void)?

    private var buttons: [NSButton] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildGrid()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Shows the given symbol as the one currently in use (filled variant),
    /// and the others in their base variant.
    func select(symbol: String) {
        for button in buttons {
            guard let name = button.identifier?.rawValue else { continue }
            let isSelected = name == symbol
            button.state = isSelected ? .on : .off
            button.image = Self.buttonImage(for: name, filled: isSelected)
        }
    }

    // MARK: - Internal

    private func buildGrid() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        buttons = ProfileIcons.all.map(makeButton(for:))
        var rows: [[NSView]] = []
        var currentRow: [NSView] = []
        for button in buttons {
            currentRow.append(button)
            if currentRow.count == Self.columns {
                rows.append(currentRow)
                currentRow = []
            }
        }
        if !currentRow.isEmpty {
            rows.append(currentRow)
        }

        let grid = NSGridView(views: rows)
        grid.rowSpacing = Self.spacing
        grid.columnSpacing = Self.spacing
        grid.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scroll)
        document.addSubview(grid)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.widthAnchor.constraint(equalToConstant: Self.contentSize.width),
            scroll.heightAnchor.constraint(equalToConstant: Self.contentSize.height),
            document.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: Self.margin),
            grid.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Self.margin),
            grid.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Self.margin),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -Self.margin),
        ])
    }

    private func makeButton(for symbol: String) -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(symbolClicked(_:)))
        button.image = Self.buttonImage(for: symbol, filled: false)
        button.imagePosition = .imageOnly
        button.identifier = NSUserInterfaceItemIdentifier(symbol)
        button.setAccessibilityLabel(symbol)
        button.bezelStyle = .regularSquare
        button.imageScaling = .scaleProportionallyDown
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: Self.cellSize).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.cellSize).isActive = true
        return button
    }

    private static func buttonImage(for symbol: String, filled: Bool) -> NSImage? {
        ProfileIcons.image(for: symbol, filled: filled, pointSize: 20)
    }

    @objc private func symbolClicked(_ sender: NSButton) {
        guard let symbol = sender.identifier?.rawValue else { return }
        onPick?(symbol)
    }
}
