import AppKit

/// A component for editing one profile's environment variables: a table
/// of name/value pairs with a trash button per row, and an "add new
/// variable" link below the table.
///
/// The component holds its own copy of the rows (`rows`). The parent
/// loads the selected profile's environment into `rows`, and writes the
/// array back when `onRowsChanged` fires. The component never touches
/// the parent's model directly.
final class EnvVarEditorView: NSView,
                              NSTableViewDataSource,
                              NSTableViewDelegate,
                              NSTextFieldDelegate {

    /// The rows being edited. Setting this from the parent (e.g. on
    /// profile selection) reloads the table; internal edits mutate the
    /// copy directly and report through `onRowsChanged` without a reload,
    /// so an in-progress edit is not torn down.
    var rows: [EnvVar] {
        get { storedRows }
        set {
            guard storedRows != newValue else { return }
            storedRows = newValue
            envTable.reloadData()
        }
    }

    /// Called with the full row array after every internal edit (add,
    /// delete, field commit). The parent writes it back to the selected
    /// profile and persists.
    var onRowsChanged: (([EnvVar]) -> Void)?

    private var storedRows: [EnvVar] = []

    private let envTable: EnvTableView

    /// Local key monitor that intercepts Tab/Shift-Tab while an environment
    /// field is being edited (installed in `viewDidMoveToWindow`).
    private var tabMonitor: Any?

    private static let nameCellID = NSUserInterfaceItemIdentifier("EnvNameCell")
    private static let valueCellID = NSUserInterfaceItemIdentifier("EnvValueCell")
    private static let deleteCellID = NSUserInterfaceItemIdentifier("EnvDeleteCell")

    /// Field tags encode column and row: name is `nameTagBase + row`,
    /// value is `valueTagBase + row`.
    private static let nameTagBase = 1000
    private static let valueTagBase = 2000

    override init(frame frameRect: NSRect) {
        let envTable = EnvTableView()
        envTable.headerView = NSTableHeaderView()
        envTable.rowHeight = 24
        envTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        envTable.allowsColumnResizing = false
        envTable.allowsColumnReordering = false
        envTable.usesAlternatingRowBackgroundColors = true

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("envName"))
        nameColumn.title = "Name"
        // pinned so only the value column stretches.
        nameColumn.resizingMask = []
        nameColumn.width = 120
        nameColumn.minWidth = 120
        nameColumn.maxWidth = 120
        let valueColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("envValue"))
        valueColumn.title = "Value"
        valueColumn.width = 200
        let deleteColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("envDelete"))
        deleteColumn.title = ""
        // Opt the delete column out of autoresizing and hard-code it to the
        // trash icon width, so the value column absorbs the stretch.
        deleteColumn.resizingMask = []
        deleteColumn.width = 24
        deleteColumn.minWidth = 24
        deleteColumn.maxWidth = 24
        envTable.addTableColumn(nameColumn)
        envTable.addTableColumn(valueColumn)
        envTable.addTableColumn(deleteColumn)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = envTable

        let addButton = NSButton(title: "add new variable", target: nil, action: nil)
        addButton.isBordered = false
        addButton.contentTintColor = NSColor.linkColor
        addButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        addButton.alignment = .left
        let plusConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        addButton.image = NSImage(systemSymbolName: "plus.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(plusConfig)
        addButton.imagePosition = .imageLeading

        self.envTable = envTable

        super.init(frame: frameRect)

        for view in [scroll, addButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            // At least three rows plus the header; extra height
            // goes here.
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 91),
            addButton.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            addButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            addButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        envTable.dataSource = self
        envTable.delegate = self
        envTable.onEmptyClick = { [weak self] in self?.addRow() }
        addButton.target = self
        addButton.action = #selector(addRow)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Editing

    /// Adds an empty name/value row and starts editing its name. Used by the
    /// "add new variable" button and by clicking empty space in the table.
    @objc private func addRow() {
        appendAndFocusRow(reload: true)
    }

    /// Appends an empty row and starts editing its name cell. Does nothing if
    /// the last row is already blank, so a second blank row is never stacked on
    /// the bottom. When `reload` is `false` the row is inserted incrementally
    /// instead of reloading the table, so an in-progress edit in another cell is
    /// not torn down (this is the path Tab navigation takes when it creates a
    /// new row).
    private func appendAndFocusRow(reload: Bool) {
        if let last = storedRows.last, isBlank(last) { return }
        storedRows.append(EnvVar(name: "", value: ""))
        let newRow = storedRows.count - 1
        if reload {
            envTable.reloadData()
        } else {
            envTable.insertRows(at: IndexSet(integer: newRow), withAnimation: [])
        }
        envTable.scrollRowToVisible(newRow)
        if let cell = envTable.view(atColumn: 0, row: newRow, makeIfNecessary: true) as? NSTableCellView,
           let field = cell.textField {
            window?.makeFirstResponder(field)
            field.selectText(nil)
        }
        fireChange()
    }

    /// A row counts as blank when both its name and value are empty (ignoring
    /// surrounding whitespace).
    private func isBlank(_ variable: EnvVar) -> Bool {
        variable.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && variable.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Removes the row whose trash button was clicked (the button's tag
    /// is the row index).
    @objc private func deleteRow(_ sender: NSButton) {
        guard storedRows.indices.contains(sender.tag) else { return }
        storedRows.remove(at: sender.tag)
        envTable.reloadData()
        fireChange()
    }

    /// Commits a name or value edit (the field's tag encodes which) in
    /// place; no reload, so the table does not rebuild the cell being
    /// edited.
    private func commitField(_ textField: NSTextField) {
        let isValue = textField.tag >= Self.valueTagBase
        let row = textField.tag - (isValue ? Self.valueTagBase : Self.nameTagBase)
        guard storedRows.indices.contains(row) else { return }
        let text = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValue {
            guard text != storedRows[row].value else { return }
            storedRows[row].value = text
        } else {
            guard text != storedRows[row].name else { return }
            storedRows[row].name = text
        }
        fireChange()
    }

    private func fireChange() {
        onRowsChanged?(storedRows)
    }

    /// Removes any fully blank rows (empty name and value). Returns `true` if
    /// any were removed. Commits the field that currently has keyboard focus
    /// first, so in-progress text is captured (and not misread as blank) before
    /// the bulk mutation. Does not fire `onRowsChanged`; the caller reports the
    /// result, attributed to the right profile.
    @discardableResult
    func pruneBlankRows() -> Bool {
        commitActiveField()
        let pruned = storedRows.filter { !isBlank($0) }
        guard pruned.count != storedRows.count else { return false }
        storedRows = pruned
        envTable.reloadData()
        return true
    }

    /// Commits the environment field that currently has keyboard focus (if one
    /// of ours), so its in-progress text is written back to `storedRows`.
    private func commitActiveField() {
        if let field = currentEnvField() {
            commitField(field)
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        storedRows.count
    }

    // MARK: - NSTableViewDelegate

    /// Builds (or reuses) an environment row: editable name and value
    /// fields and a small trash button that removes the row.
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < storedRows.count else { return nil }
        let envVar = storedRows[row]

        switch tableColumn?.identifier.rawValue {
        case "envName", "envValue":
            let isValue = tableColumn?.identifier.rawValue == "envValue"
            let identifier = isValue ? Self.valueCellID : Self.nameCellID
            let cellView: NSTableCellView
            if let reused = envTable.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
                cellView = reused
            } else {
                let view = EnvEditorCellView()
                let textField = NSTextField()
                textField.isEditable = true
                textField.isBordered = false
                textField.drawsBackground = false
                textField.lineBreakMode = .byTruncatingTail
                // Monospaced: names and values are code-like.
                textField.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
                textField.delegate = self
                textField.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(textField)
                view.textField = textField
                NSLayoutConstraint.activate([
                    textField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
                    textField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
                    textField.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                ])
                view.identifier = identifier
                cellView = view
            }
            (cellView as? EnvEditorCellView)?.rowIndex = row
            cellView.textField?.stringValue = isValue ? envVar.value : envVar.name
            cellView.textField?.tag = (isValue ? Self.valueTagBase : Self.nameTagBase) + row
            return cellView

        case "envDelete":
            let cellView: NSTableCellView
            if let reused = envTable.makeView(withIdentifier: Self.deleteCellID, owner: nil) as? NSTableCellView {
                cellView = reused
            } else {
                let view = NSTableCellView()
                let button = NSButton()
                let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
                button.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete variable")?
                    .withSymbolConfiguration(config)
                button.imagePosition = .imageOnly
                button.isBordered = false
                button.bezelStyle = .regularSquare
                button.contentTintColor = NSColor.secondaryLabelColor
                button.target = self
                button.action = #selector(deleteRow(_:))
                button.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(button)
                NSLayoutConstraint.activate([
                    button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                    button.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                ])
                view.identifier = Self.deleteCellID
                cellView = view
            }
            if let button = cellView.subviews.compactMap({ $0 as? NSButton }).first {
                button.tag = row
            }
            return cellView

        default:
            return nil
        }
    }

    // MARK: - NSTextFieldDelegate

    /// Commits a name or value edit when its field ends editing.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let textField = notification.object as? NSTextField,
              textField.tag >= Self.nameTagBase else { return }
        commitField(textField)
    }

    // MARK: - Tab navigation

    /// Installs the local key monitor when the view enters a window and removes
    /// it when it leaves.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            if tabMonitor == nil {
                tabMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    self?.handleKeyDownIfOurs(event)
                }
            }
        } else if let monitor = tabMonitor {
            NSEvent.removeMonitor(monitor)
            tabMonitor = nil
        }
    }

    /// Handles Tab (key code 48) when an environment field has focus. Returns
    /// `nil` to swallow the event so the default key-view loop does not run.
    private func handleKeyDownIfOurs(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 48, let field = currentEnvField() else { return event }
        handleTab(shift: event.modifierFlags.contains(.shift), from: field)
        return nil
    }

    /// The environment field that currently owns keyboard focus, or `nil`.
    /// While a text field is being edited the first responder is the shared
    /// field editor (an `NSTextView`), whose delegate is that field.
    private func currentEnvField() -> NSTextField? {
        guard let responder = window?.firstResponder else { return nil }
        let field = (responder as? NSTextView)?.delegate as? NSTextField
            ?? responder as? NSTextField
        guard let candidate = field, candidate.tag >= Self.nameTagBase else { return nil }
        return candidate
    }

    /// Moves focus between the name/value cells per the tab map, creating a
    /// new row when tabbing forward out of the last value cell.
    private func handleTab(shift: Bool, from field: NSTextField) {
        let isValue = field.tag >= Self.valueTagBase
        let row = field.tag - (isValue ? Self.valueTagBase : Self.nameTagBase)
        guard storedRows.indices.contains(row) else { return }
        commitField(field)

        if shift {
            if isValue {
                focusField(row: row, isValue: false)
            } else if row - 1 >= 0 {
                focusField(row: row - 1, isValue: true)
            }
        } else {
            if isValue {
                if row + 1 < storedRows.count {
                    envTable.scrollRowToVisible(row + 1)
                    focusField(row: row + 1, isValue: false)
                } else {
                    appendAndFocusRow(reload: false)
                }
            } else {
                focusField(row: row, isValue: true)
            }
        }
    }

    /// Makes the name or value field in `row` the first responder and selects
    /// its text.
    private func focusField(row: Int, isValue: Bool) {
        guard storedRows.indices.contains(row) else { return }
        let column = isValue ? 1 : 0
        guard let cell = envTable.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }
}

/// An environment cell view that starts editing its text field on a single
/// click, unlike the default view-based table behaviour (double-click). It
/// selects the row itself, because consuming the click keeps the table view
/// from doing so.
private final class EnvEditorCellView: NSTableCellView {
    /// The table row this view is shown in; `NSTableCellView` doesn't
    /// expose it, so the cell factory keeps it up to date.
    var rowIndex: Int = 0

    override func mouseDown(with event: NSEvent) {
        guard let field = textField else {
            super.mouseDown(with: event)
            return
        }
        (enclosingScrollView?.documentView as? NSTableView)?
            .selectRowIndexes(IndexSet(integer: rowIndex), byExtendingSelection: false)
        window?.makeFirstResponder(field)
    }
}

/// A table that reports clicks in the empty region below the last row (or in
/// an entirely empty table) so the editor can add a row from them.
private final class EnvTableView: NSTableView {
    var onEmptyClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if row(at: point) < 0 {
            onEmptyClick?()
        } else {
            super.mouseDown(with: event)
        }
    }
}
