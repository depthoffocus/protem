import AppKit

/// The left sidebar of the profiles window: a source list of profiles, each
/// row showing the profile's icon, its name, and a checkmark on the right
/// if it is the active profile, with +, −, and Activate buttons below the
/// list. Double-click a name to rename it in place; click a row's icon to
/// pick the profile's icon from a popover.
///
/// The component holds a working copy of the profile values (`profiles`)
/// and of the active id (`activeProfileID`). The parent is the source of
/// truth: it pushes changes into the properties after each mutation and
/// writes back whatever the component reports (a rename via
/// `onProfilesChanged`, button clicks via the button callbacks) and
/// persists it. The component never touches the parent's model directly.
///
/// The component receives full `TaskProfile` values, so per-row data added
/// to the model later can be shown in `profileCell` without changing the
/// parent seam.
final class ProfileListView: NSView,
                             NSTableViewDataSource,
                             NSTableViewDelegate,
                             NSTextFieldDelegate {

    /// The profiles to display, in order. Setting this after the parent has
    /// added or removed one reloads the list, keeping the current selection.
    /// The reload is quiet: it never fires `onSelectionChanged`.
    var profiles: [TaskProfile] {
        get { storedProfiles }
        set {
            guard storedProfiles != newValue else { return }
            storedProfiles = newValue
            reloadPreservingSelection()
        }
    }

    /// The id of the profile shown with a checkmark. Setting this after the
    /// parent activates a profile moves the checkmark, keeping the selection.
    var activeProfileID: UUID? {
        get { storedActiveID }
        set {
            guard storedActiveID != newValue else { return }
            storedActiveID = newValue
            reloadPreservingSelection()
        }
    }

    /// The selected row, or -1 if there is none.
    var selectedRow: Int { tableView.selectedRow }

    /// Selects the given row (a no-op if it is out of range) and reports it
    /// via `onSelectionChanged` — even if the table already shows that row
    /// selected, e.g. right after a reload auto-selected it, so the parent
    /// always learns of an explicit selection.
    func select(row: Int) {
        guard storedProfiles.indices.contains(row) else { return }
        isSelecting = true
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isSelecting = false
        onSelectionChanged?(storedProfiles[row].id)
        updateButtonStates()
    }

    /// Fires when the user changes the selection, with the selected
    /// profile's id, or nil if nothing is selected. Programmatic changes
    /// made by the parent (the property setters and `select(row:)`) don't
    /// fire it, except the explicit report from `select(row:)`.
    var onSelectionChanged: ((UUID?) -> Void)?

    /// Fires with the full profile array after the user renames a profile
    /// in the list. The parent writes it back and persists.
    var onProfilesChanged: (([TaskProfile]) -> Void)?

    /// Fires when the + button is clicked.
    var onAddClicked: (() -> Void)?

    /// Fires with the selected profile's id when the − button is clicked.
    var onRemoveClicked: ((UUID) -> Void)?

    /// Fires with the selected profile's id when the Activate button is
    /// clicked.
    var onActivateClicked: ((UUID) -> Void)?

    /// Fires with a profile's id and its new icon symbol after the user
    /// picks one from the icon popover. The parent writes it back and
    /// persists.
    var onIconChanged: ((UUID, String) -> Void)?

    private var storedProfiles: [TaskProfile] = []
    private var storedActiveID: UUID?

    /// Set while the component changes the selection itself (initial load,
    /// add, remove, reload) so `tableViewSelectionDidChange` does not
    /// report those programmatic changes.
    private var isSelecting = false

    private let tableView: NSTableView
    private let minusButton: NSButton
    private let activateButton: NSButton

    private static let cellIdentifier = NSUserInterfaceItemIdentifier("ProfileCell")

    override init(frame frameRect: NSRect) {
        let table = NSTableView()
        table.style = .sourceList
        table.headerView = nil
        table.usesAlternatingRowBackgroundColors = false
        table.allowsEmptySelection = false
        table.allowsColumnResizing = false
        table.allowsColumnReordering = false
        table.rowHeight = 22

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Profile"
        table.addTableColumn(column)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table

        // Buttons below the list: add, remove, activate.
        let plus = NSButton(title: "+", target: nil, action: nil)
        let minus = NSButton(title: "−", target: nil, action: nil)
        let activate = NSButton(title: "Activate", target: nil, action: nil)
        for button in [plus, minus, activate] {
            button.bezelStyle = .rounded
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        let buttonBar = NSStackView(views: [plus, minus, activate])
        buttonBar.orientation = .horizontal
        buttonBar.distribution = .fillEqually
        buttonBar.spacing = 6
        buttonBar.translatesAutoresizingMaskIntoConstraints = false

        self.tableView = table
        self.minusButton = minus
        self.activateButton = activate

        super.init(frame: frameRect)

        for view in [scroll, buttonBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttonBar.topAnchor, constant: -8),
            buttonBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttonBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttonBar.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        table.dataSource = self
        table.delegate = self
        plus.target = self
        plus.action = #selector(addClicked)
        minus.target = self
        minus.action = #selector(removeClicked)
        activate.target = self
        activate.action = #selector(activateClicked)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Buttons

    @objc private func addClicked() {
        onAddClicked?()
    }

    @objc private func removeClicked() {
        guard let id = selectedProfileID else { return }
        onRemoveClicked?(id)
    }

    @objc private func activateClicked() {
        guard let id = selectedProfileID else { return }
        onActivateClicked?(id)
    }

    /// The id of the selected profile, if any.
    private var selectedProfileID: UUID? {
        let row = tableView.selectedRow
        guard storedProfiles.indices.contains(row) else { return nil }
        return storedProfiles[row].id
    }

    // MARK: - Internal

    /// Reloads the table after a data change, restoring the selection that
    /// was in place beforehand. Quiet: never fires `onSelectionChanged`.
    private func reloadPreservingSelection() {
        let row = tableView.selectedRow
        isSelecting = true
        tableView.reloadData()
        let target = min(row, storedProfiles.count - 1)
        if storedProfiles.indices.contains(target) {
            tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        }
        isSelecting = false
        updateButtonStates()
    }

    private func updateButtonStates() {
        let hasSelection = tableView.selectedRow >= 0
        minusButton.isEnabled = hasSelection && storedProfiles.count > 1
        activateButton.isEnabled = hasSelection && selectedProfileID != storedActiveID
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        storedProfiles.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        profileCell(row: row)
    }

    /// Builds (or reuses) a row: the profile's icon button (which opens the
    /// icon picker), an editable text field for the name, and a checkmark
    /// on the right for the active profile.
    private func profileCell(row: Int) -> NSView? {
        guard storedProfiles.indices.contains(row) else { return nil }
        let profile = storedProfiles[row]
        let cellView: ProfileCellView
        if let reused = tableView.makeView(withIdentifier: Self.cellIdentifier, owner: nil) as? ProfileCellView {
            cellView = reused
        } else {
            let view = ProfileCellView()
            view.textField?.delegate = self
            view.iconButton.target = self
            view.iconButton.action = #selector(iconButtonClicked(_:))
            view.identifier = Self.cellIdentifier
            cellView = view
        }
        cellView.textField?.stringValue = profile.name
        cellView.textField?.tag = row
        cellView.iconButton.tag = row
        cellView.iconButton.image = ProfileIcons.image(
            for: profile.iconSymbol, filled: false, pointSize: 13,
            accessibilityDescription: profile.name)
        let isActive = profile.id == storedActiveID
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        cellView.checkmarkView.image = isActive
            ? NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Active profile")?
                .withSymbolConfiguration(config)
            : nil
        return cellView
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSelecting else { return }
        onSelectionChanged?(selectedProfileID)
        updateButtonStates()
    }

    // MARK: - NSTextFieldDelegate

    /// Commits a double-click rename when the name field ends editing, in
    /// place without a reload so the cell being edited is not torn down.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let textField = notification.object as? NSTextField,
              textField.tag >= 0, textField.tag < storedProfiles.count else { return }
        let row = textField.tag
        let name = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != storedProfiles[row].name else { return }
        storedProfiles[row].name = name
        onProfilesChanged?(storedProfiles)
    }

    // MARK: - Icon picker

    private var iconPickerPopover: NSPopover?

    /// The row's icon button opens the icon picker popover anchored to it,
    /// after making the row the selection.
    @objc private func iconButtonClicked(_ sender: NSButton) {
        let row = sender.tag
        guard storedProfiles.indices.contains(row) else { return }
        select(row: row)
        showIconPicker(forRow: row, anchoredTo: sender)
    }

    private func showIconPicker(forRow row: Int, anchoredTo anchor: NSButton) {
        iconPickerPopover?.close()
        let profile = storedProfiles[row]
        let picker = IconPickerView()
        picker.select(symbol: profile.iconSymbol)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = IconPickerView.contentSize
        popover.contentViewController = IconPickerViewController(picker: picker)
        picker.onPick = { [weak self, weak popover] symbol in
            popover?.close()
            self?.iconPickerPopover = nil
            self?.setIcon(symbol, onRow: row)
        }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        iconPickerPopover = popover
    }

    /// Applies the picked icon to the component's working copy, reports it,
    /// and refreshes the row.
    private func setIcon(_ symbol: String, onRow row: Int) {
        guard storedProfiles.indices.contains(row) else { return }
        storedProfiles[row].iconSymbol = symbol
        onIconChanged?(storedProfiles[row].id, symbol)
        reloadPreservingSelection()
    }
}

/// A single row of the profile list: the profile's icon (a button that
/// opens the icon picker), its name, and a checkmark on the right when it
/// is the active profile.
final class ProfileCellView: NSTableCellView {
    let iconButton = NSButton()
    let checkmarkView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let textField = NSTextField(labelWithString: "")
        // Editable so a double-click renames in place; a single click
        // only selects the row.
        textField.isEditable = true
        textField.isBordered = false
        textField.drawsBackground = false
        textField.lineBreakMode = .byTruncatingTail
        textField.tag = -1
        textField.translatesAutoresizingMaskIntoConstraints = false
        iconButton.translatesAutoresizingMaskIntoConstraints = false
        checkmarkView.translatesAutoresizingMaskIntoConstraints = false
        iconButton.isBordered = false
        iconButton.imagePosition = .imageOnly
        iconButton.imageScaling = .scaleProportionallyDown
        addSubview(textField)
        addSubview(iconButton)
        addSubview(checkmarkView)
        self.textField = textField
        NSLayoutConstraint.activate([
            iconButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconButton.widthAnchor.constraint(equalToConstant: 16),
            iconButton.heightAnchor.constraint(equalToConstant: 16),
            textField.leadingAnchor.constraint(equalTo: iconButton.trailingAnchor, constant: 4),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            textField.trailingAnchor.constraint(equalTo: checkmarkView.leadingAnchor, constant: -4),
            checkmarkView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            checkmarkView.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkmarkView.widthAnchor.constraint(equalToConstant: 14),
            checkmarkView.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// Wraps an `IconPickerView` for presentation in a popover.
private final class IconPickerViewController: NSViewController {
    init(picker: IconPickerView) {
        super.init(nibName: nil, bundle: nil)
        view = picker
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
