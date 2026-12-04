import AppKit
import Darwin

/// A built-in window that live-follows the log file, similar to `tail -F`.
///
/// Change notifications come from a kqueue file-system object source
/// (`DispatchSource`) on an open descriptor of the log file — no FSEvents,
/// no polling. The source is tied to the file's inode, so rotation
/// (rename + recreate) requires re-arming: AppDelegate calls `logDidStart()`
/// right after a run starts, and a stale inode is additionally detected
/// from the file's identity at the log path.
///
/// Content is stored in a `LogBuffer` of complete lines, which the text
/// view renders: read bytes are split into lines, and the in-progress
/// trailing line is shown live but committed only once its newline
/// arrives.
final class LogViewer: NSObject, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate,
    NSToolbarItemValidation {
    private let logURL: URL
    private let window: NSWindow
    private let textView: NSTextView
    private let scrollView: NSScrollView
    /// Line-oriented source of truth the text view renders.
    private let buffer = LogBuffer()
    private let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private var lineAttributes: [NSAttributedString.Key: Any] {
        // The dynamic label colour adapts to the window's appearance; without
        // it, stored text falls back to the text storage's creation-time
        // (light-appearance) default and stays dark in dark mode.
        [.font: font, .foregroundColor: NSColor.textColor]
    }

    private var source: DispatchSourceFileSystemObject?
    private var sourceFd: CInt = -1
    /// Inode of the file the source is currently watching.
    private var sourceInode: UInt64?

    /// Inode of the file currently followed for display; nil = not tracking.
    private var fileInode: UInt64?
    private var fileOffset: UInt64 = 0
    /// Insert a separator before the first line of the next run.
    private var pendingSeparator = false

    /// Id of the oldest committed line currently *shown* in the text view
    /// (nil = no committed line shown — either before the first render or
    /// because the filter hides every line).
    private var renderedFirstID: Int?
    /// Id of the newest committed line *processed* into the text view —
    /// shown, or skipped because the filter hid it (nil = nothing
    /// processed yet). Always at least as large as any line in the view.
    private var renderedLastID: Int?
    /// Length (in UTF-16 units) of the view content covering committed
    /// lines; everything after it is the in-progress line.
    private var committedLength = 0

    /// Whether the user is scrolled to the bottom of the log.
    private var isAtBottom: Bool {
        guard let document = scrollView.documentView else { return true }
        let visibleHeight = scrollView.contentView.frame.height
        guard document.frame.height > visibleHeight else { return true }
        return scrollView.contentView.bounds.origin.y >= document.frame.height - visibleHeight - 1
    }

    /// Lines kept in the buffer; older lines are dropped past this.
    private static let maxLines = 20_000
    /// How much of the log is shown when the window opens for the first time.
    private static let initialTail = 256 * 1024
    /// Marker line inserted when a new log file begins.
    private static let separatorText = "── new log file ──"
    /// Standard link detector for committed lines (web URLs, mailto:, file:);
    /// nil if it can't be created. Cached — building one is expensive.
    private static let linkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue)
    /// Slightly reduced font for the toolbar filter pop-ups, keeping them
    /// compact against the 11pt log text (the search field uses the log
    /// font itself, see `makeSearchItem`).
    private static let controlFont = NSFont.systemFont(ofSize: 12)
    /// Bright green background used to highlight matching lines. Dynamic so
    /// it stays readable with the default (label) text colour in both light
    /// and dark appearances.
    private static let highlightColor: NSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if isDark {
            return NSColor(calibratedRed: 0.05, green: 0.35, blue: 0.15, alpha: 1.0)
        } else {
            return NSColor(calibratedRed: 0.60, green: 0.95, blue: 0.60, alpha: 1.0)
        }
    }

    // MARK: - Filter state

    /// How a line is matched against the search text.
    private enum MatchType: Int {
        case contains
        case startsWith
    }

    /// What to do with matching lines.
    private enum FilterMode: Int {
        case highlight
        case showOnly
        case exclude
    }

    /// The search text, as typed. Empty = no filter.
    private var searchPattern = ""
    private var matchType: MatchType = .contains
    private var filterMode: FilterMode = .highlight

    /// The toolbar controls.
    private var searchField: NSSearchField?
    private var matchTypePopup: NSPopUpButton?
    private var modePopup: NSPopUpButton?
    /// The copy button's toolbar item, kept so its enabled state can be
    /// updated as the filter is typed or cleared.
    private var copyMatchedToolbarItem: NSToolbarItem?

    init(logURL: URL) {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                           styleMask: style, backing: .buffered, defer: false)
        win.title = "Task Log"
        // Hidden so the toolbar's leading "Filter Logs:" label and the
        // flexible space (which pushes the folder button to the right edge)
        // have room; a visible title occupies layout space and collapses
        // the flexible space.
        win.titleVisibility = .hidden
        win.isReleasedWhenClosed = false
        // Wide enough to show the filter controls (match type, search field,
        // mode popup, copy button) plus the folder button without
        // overflowing the toolbar.
        win.minSize = NSSize(width: 720, height: 240)

        let toolbar = NSToolbar(identifier: "LogViewerToolbar")
        toolbar.displayMode = .iconOnly

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let tv = NSTextView()
        tv.isEditable = false
        tv.isRichText = false
        tv.font = font
        tv.drawsBackground = true
        tv.backgroundColor = NSColor.textBackgroundColor
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        self.logURL = logURL
        self.window = win
        self.scrollView = scroll
        self.textView = tv

        super.init()

        scroll.documentView = tv
        win.contentView = scroll
        win.delegate = self
        // The delegate must be set before the toolbar is attached: the
        // toolbar resolves its items at attachment time and won't retry.
        toolbar.delegate = self
        win.toolbar = toolbar
        win.center()
    }

    /// Opens (or refocuses) the window and starts following the log.
    /// Reopening after a close resumes following from where it left off.
    func show() {
        if buffer.isEmpty {
            loadInitialContents()
        }
        refreshSource()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Called by AppDelegate right after a run has started: the log has
    /// just been rotated and the new file exists.
    func logDidStart() {
        if fileInode != nil {
            pendingSeparator = true
        }
        fileInode = nil
        fileOffset = 0
        refreshSource()
    }

    /// Called by AppDelegate when the task's process exits: commits the
    /// in-progress line so a final line without a trailing newline is
    /// kept.
    func logDidEnd() {
        guard buffer.flushPartial() else { return }
        updateView(follow: isAtBottom)
    }

    // MARK: - Source

    /// (Re)arms the source so it watches the file currently at logURL.
    private func refreshSource() {
        guard let (inode, _) = identityAndSize() else {
            disarmSource()
            return
        }
        if source != nil, sourceInode == inode {
            return  // already watching this file
        }
        disarmSource()

        let fd = open(logURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: .write.union(.rename).union(.delete),
            queue: .main
        )
        src.setEventHandler { [weak self] in
            self?.handleFileEvent(from: src)
        }
        src.resume()
        sourceFd = fd
        sourceInode = inode
        source = src
    }

    private func disarmSource() {
        source?.cancel()
        source = nil
        sourceInode = nil
        if sourceFd >= 0 {
            close(sourceFd)
            sourceFd = -1
        }
    }

    private func handleFileEvent(from src: DispatchSourceFileSystemObject) {
        guard src === source else { return }  // stale source
        let flags = src.data
        // Decide before mutating: auto-scroll only if the user was at the bottom.
        let follow = isAtBottom

        guard let (inode, size) = identityAndSize() else {
            // The file is gone (rotated away; the new one may not exist yet).
            if fileInode != nil { pendingSeparator = true }
            fileInode = nil
            fileOffset = 0
            if flags.contains(.rename) || flags.contains(.delete) {
                disarmSource()
            }
            return
        }
        if inode != fileInode {
            // A different file at the path: rotation, or first observation.
            if fileInode != nil || pendingSeparator {
                beginNewFile()
            }
            pendingSeparator = false
            fileInode = inode
            fileOffset = 0
            loadFrom(offset: 0, replacing: false, follow: follow)
            if sourceInode != inode {
                refreshSource()  // the source is still on the old inode
            }
        } else if size > fileOffset {
            loadFrom(offset: fileOffset, replacing: false, follow: follow)
        } else if size < fileOffset {
            // Truncated in place.
            loadFrom(offset: 0, replacing: false, follow: follow)
        }
    }

    // MARK: - Reading

    private func loadInitialContents() {
        guard let (inode, size) = identityAndSize() else {
            fileInode = nil
            fileOffset = 0
            return
        }
        fileInode = inode
        fileOffset = size
        // Show at most the last `initialTail` bytes (0 when the file is smaller).
        let tail = UInt64(Self.initialTail)
        let offset = size > tail ? size - tail : 0
        loadFrom(offset: offset, replacing: true, follow: true)
    }

    private func loadFrom(offset: UInt64, replacing: Bool, follow: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: logURL) else { return }
        defer { try? handle.close() }

        do {
            let size = try handle.seekToEnd()
            try handle.seek(toOffset: offset)
            if let readData = try handle.readToEnd(), !readData.isEmpty {
                if replacing {
                    buffer.loadInitial(readData)
                } else {
                    buffer.append(readData)
                }
            }
            fileOffset = size
        } catch {
            return
        }
        updateView(follow: follow)
    }

    private func identityAndSize() -> (inode: UInt64, size: UInt64)? {
        var info = stat()
        guard stat(logURL.path, &info) == 0 else { return nil }
        return (UInt64(info.st_ino), UInt64(info.st_size))
    }

    // MARK: - Filter

    /// Whether the filter is active (a non-empty search text).
    private var filterActive: Bool { !searchPattern.isEmpty }

    /// Whether `text` matches the current search
    private func matchesFilter(_ text: String) -> Bool {
        guard filterActive else { return false }
        switch matchType {
        case .contains:
            return text.contains(searchPattern)
        case .startsWith:
            return text.hasPrefix(searchPattern)
        }
    }

    /// Whether a line should be shown in the text view.
    private func shouldShow(_ text: String) -> Bool {
        guard filterActive else { return true }
        switch filterMode {
        case .highlight:
            return true
        case .showOnly:
            return matchesFilter(text)
        case .exclude:
            return !matchesFilter(text)
        }
    }

    /// Whether a line should be highlighted (bright green).
    private func shouldHighlight(_ text: String) -> Bool {
        filterActive && filterMode == .highlight && matchesFilter(text)
    }

    /// Forces a full re-render so the current filter is applied to every
    /// line in the buffer, including the in-progress line.
    private func reloadWithFilter() {
        renderedFirstID = nil
        renderedLastID = nil
        committedLength = 0
        updateView(follow: isAtBottom)
    }

    // MARK: - Rendering

    /// Commits the in-progress line from the previous file, clears the
    /// buffer, and records the rotation marker as a line.
    private func beginNewFile() {
        buffer.flushPartial()
        buffer.reset()
        buffer.appendLine(Self.separatorText)
    }

    /// Reconciles the text view with the buffer: trims to the line cap,
    /// appends newly committed lines (or rebuilds when the buffer's head
    /// has moved), and refreshes the in-progress line at the tail.
    private func updateView(follow: Bool) {
        if buffer.lines.count > Self.maxLines {
            buffer.trim(keepLast: Self.maxLines)
        }
        if needsFullRender() {
            renderFull()
        } else {
            renderIncremental()
        }
        if follow {
            scrollToEnd()
        }
    }

    /// Whether a full rebuild is needed: when nothing has been processed
    /// yet, when the buffer is empty (clear the view), or when a trim or
    /// reset dropped the oldest line still shown in the text view. Note
    /// that `renderedFirstID` is the oldest *shown* line, which is nil both
    /// before the first render and when the filter hides every line — so
    /// the "nothing yet" check keys off `renderedLastID` instead.
    private func needsFullRender() -> Bool {
        guard renderedLastID != nil else { return true }
        guard let bufferFirstID = buffer.firstID else { return true }
        if let first = renderedFirstID, bufferFirstID > first {
            return true
        }
        return false
    }

    /// Rebuilds the entire text view from the buffer, applying the filter
    /// (which lines are shown) and the highlight (matching lines in
    /// highlight mode) to both committed and in-progress lines.
    private func renderFull() {
        let shown = buffer.lines.filter { shouldShow($0.text) }
        let full = attributedLines(shown)
        let committedLength = full.length  // before the in-progress line
        let pending = buffer.pendingPartial
        if !pending.isEmpty, shouldShow(pending) {
            appendPending(pending, to: full)
        }
        textView.textStorage?.setAttributedString(full)
        renderedFirstID = shown.first?.id
        renderedLastID = buffer.lastID
        self.committedLength = committedLength
    }

    /// Appends lines committed since the last render (only those that pass
    /// the filter), then refreshes the in-progress line at the tail. The
    /// old in-progress line is removed first, so committed content always
    /// stays a contiguous prefix of the storage.
    private func renderIncremental() {
        let storage = textView.textStorage
        guard let storage else { return }
        if storage.length != committedLength {
            storage.deleteCharacters(in: NSRange(location: committedLength,
                                                 length: storage.length - committedLength))
        }
        if let lastRenderedID = renderedLastID,
           let lastID = buffer.lastID, lastID > lastRenderedID,
           let baseID = buffer.firstID {
            // Ids are contiguous within the buffer, so the index of the
            // first new line is computable.
            let startIndex = max(lastRenderedID + 1, baseID) - baseID
            let count = buffer.lines.count
            if startIndex < count {
                let shown = buffer.lines[startIndex...].filter { shouldShow($0.text) }
                if !shown.isEmpty {
                    let newLines = attributedLines(shown)
                    storage.append(newLines)
                    committedLength += newLines.length
                    if renderedFirstID == nil {
                        renderedFirstID = shown.first?.id
                    }
                }
            }
            // Advance past every processed line (shown or skipped by the
            // filter) so it is never reconsidered.
            renderedLastID = lastID
        }
        let pending = buffer.pendingPartial
        if !pending.isEmpty, shouldShow(pending) {
            appendPending(pending, to: storage)
        }
    }

    /// Builds the attributed string for the given committed lines, each
    /// followed by a newline, applying the match highlight (in highlight
    /// mode) and link detection. Per-line features key off the line and are
    /// identical to the full-render path.
    private func attributedLines(_ lines: [LogLine]) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        for line in lines {
            let text = line.text + "\n"
            let range = NSRange(location: result.length, length: (text as NSString).length)
            result.append(NSAttributedString(string: text, attributes: lineAttributes))
            if shouldHighlight(line.text) {
                result.addAttribute(.backgroundColor, value: Self.highlightColor, range: range)
            }
        }
        applyLinkDetection(to: result)
        return result
    }

    /// Appends the in-progress line at the tail, highlighted if it matches
    /// in highlight mode. Link detection is intentionally not applied.
    private func appendPending(_ text: String, to out: NSMutableAttributedString) {
        let range = NSRange(location: out.length, length: (text as NSString).length)
        out.append(NSAttributedString(string: text, attributes: lineAttributes))
        if shouldHighlight(text) {
            out.addAttribute(.backgroundColor, value: Self.highlightColor, range: range)
        }
    }

    /// Adds the standard `link` attribute over any URLs found in `attributed`,
    /// using the shared detector. Only committed lines pass through here, so
    /// the in-progress line never gets link formatting. Clicking a link is
    /// handled by the text view's built-in behavior (open in the default app).
    private func applyLinkDetection(to attributed: NSMutableAttributedString) {
        guard let detector = LogViewer.linkDetector, attributed.length > 0 else { return }
        let text = attributed.string
        let fullRange = NSRange(location: 0, length: attributed.length)
        for match in detector.matches(in: text, options: [], range: fullRange) {
            let matched = (text as NSString).substring(with: match.range)
            guard let url = match.url ?? URL(string: matched) else { continue }
            attributed.addAttribute(.link, value: url, range: match.range)
        }
    }

    private func scrollToEnd() {
        guard let length = textView.textStorage?.length else { return }
        textView.scrollRangeToVisible(NSRange(location: length, length: 0))
    }

    // MARK: - Toolbar

    private static let revealInFinderItem = NSToolbarItem.Identifier("revealInFinder")
    private static let matchTypeItem = NSToolbarItem.Identifier("filterMatchType")
    private static let searchItem = NSToolbarItem.Identifier("filterSearch")
    private static let filterModeItem = NSToolbarItem.Identifier("filterMode")
    private static let copyMatchedItem = NSToolbarItem.Identifier("copyMatched")
    private static let filterLabelItem = NSToolbarItem.Identifier("filterLabel")

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.revealInFinderItem:
            return makeRevealInFinderItem()
        case Self.matchTypeItem:
            return makeMatchTypeItem()
        case Self.searchItem:
            return makeSearchItem()
        case Self.copyMatchedItem:
            return makeCopyMatchedItem()
        case Self.filterModeItem:
            return makeFilterModeItem()
        case Self.filterLabelItem:
            return makeFilterLabelItem()
        default:
            return nil
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.filterLabelItem, Self.filterModeItem, Self.matchTypeItem, Self.searchItem,
         Self.copyMatchedItem, .flexibleSpace, Self.revealInFinderItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.filterLabelItem, Self.filterModeItem, Self.matchTypeItem, Self.searchItem,
         Self.copyMatchedItem, Self.revealInFinderItem, .flexibleSpace, .space]
    }

    private func makeRevealInFinderItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: Self.revealInFinderItem)
        item.label = "Open Log Folder"
        item.paletteLabel = "Open the log file's folder in Finder"
        item.image = scaledSymbol("folder", description: item.paletteLabel)
        item.target = self
        item.action = #selector(revealLogFolder)
        return item
    }

    private func makeMatchTypeItem() -> NSToolbarItem {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.font = Self.controlFont
        popup.addItem(withTitle: "Containing")
        popup.addItem(withTitle: "Starting With")
        popup.selectItem(at: matchType.rawValue)
        popup.target = self
        popup.action = #selector(matchTypeChanged(_:))
        popup.toolTip = "How the search text matches lines"
        let item = NSToolbarItem(itemIdentifier: Self.matchTypeItem)
        item.label = "Match"
        item.paletteLabel = "How the search text matches lines"
        item.view = paddedContainer(for: popup)
        matchTypePopup = popup
        return item
    }

    private func makeSearchItem() -> NSToolbarItem {
        let field = NSSearchField()
        field.placeholderString = "Filter log"
        // Same face as the log text itself, so the search text and the
        // lines it filters read in the same font.
        field.font = font
        field.delegate = self
        let item = NSToolbarItem(itemIdentifier: Self.searchItem)
        item.label = "Filter"
        item.paletteLabel = "Filter the log lines"
        item.view = sizedContainer(for: field, size: NSSize(width: 233, height: 22), trailingPad: 8)
        searchField = field
        return item
    }

    private func makeCopyMatchedItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: Self.copyMatchedItem)
        item.label = "Copy Matched Lines"
        item.paletteLabel = "Copy the lines matching the current filter"
        item.image = scaledSymbol("doc.on.doc", description: item.paletteLabel)
        item.toolTip = "Copy the lines matching the current filter"
        item.target = self
        item.action = #selector(copyMatchedLines)
        // Starts disabled; the search field is empty on creation.
        item.isEnabled = filterActive
        copyMatchedToolbarItem = item
        return item
    }

    private func makeFilterModeItem() -> NSToolbarItem {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.font = Self.controlFont
        popup.addItem(withTitle: "Highlight Lines")
        popup.addItem(withTitle: "Show Only Lines")
        popup.addItem(withTitle: "Exclude Lines")
        popup.selectItem(at: filterMode.rawValue)
        popup.target = self
        popup.action = #selector(modeChanged(_:))
        popup.toolTip = "What to do with matching lines"
        let item = NSToolbarItem(itemIdentifier: Self.filterModeItem)
        item.label = "Filter Mode"
        item.paletteLabel = "What to do with matching lines"
        item.view = paddedContainer(for: popup)
        modePopup = popup
        return item
    }

    private func makeFilterLabelItem() -> NSToolbarItem {
        let label = NSTextField(labelWithString: "Filter Logs:")
        label.font = Self.controlFont
        let item = NSToolbarItem(itemIdentifier: Self.filterLabelItem)
        item.label = "Filter Logs:"
        item.paletteLabel = "Filter Logs"
        item.view = paddedContainer(for: label)
        return item
    }

    /// each filter control is wrapped in a plain container 8pt wider than the
    /// control. The container has no intrinsic size of its own, so the
    /// toolbar sizes the item from its constraints (a bare control's
    /// intrinsic size wins over extra width constraints on the control).
    private func paddedContainer(for control: NSView, trailingPad: CGFloat = 8) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -trailingPad),
            control.topAnchor.constraint(equalTo: container.topAnchor),
            control.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    /// The toolbar re-validates action items whenever it sees fit (for
    /// instance when the window becomes key), and without this the copy
    /// button would be re-enabled based solely on the fact that its target
    /// responds to the action — so keep it bound to `filterActive`.
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard item.itemIdentifier == Self.copyMatchedItem else { return true }
        return filterActive
    }

    /// Fixed-size variant of `paddedContainer(for:)` for the search field:
    /// the container is `size`, and the control fills it minus an optional
    /// trailing pad (used to space the search field from the copy button).
    private func sizedContainer(for control: NSView, size: NSSize, trailingPad: CGFloat = 0) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(control)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: size.width),
            container.heightAnchor.constraint(equalToConstant: size.height),
            control.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -trailingPad),
            control.topAnchor.constraint(equalTo: container.topAnchor),
            control.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    /// An SF Symbol for the icon-only toolbar buttons, drawn at 80% of its
    /// default size so the buttons read as secondary to the text controls.
    private func scaledSymbol(_ name: String, description: String) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: description) else {
            return nil
        }
        image.size = NSSize(width: image.size.width * 0.8, height: image.size.height * 0.8)
        return image
    }

    /// Reveals the log file in its folder; falls back to just opening the
    /// folder when the file doesn't exist yet.
    @objc private func revealLogFolder() {
        if FileManager.default.fileExists(atPath: logURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([logURL])
        } else {
            NSWorkspace.shared.open(logURL.deletingLastPathComponent())
        }
    }

    /// Copies the committed lines matching the current filter to the
    /// pasteboard, in buffer order, one line per row.
    @objc private func copyMatchedLines() {
        guard filterActive else { return }
        let matched = buffer.lines
            .filter { matchesFilter($0.text) }
            .map(\.text)
        guard !matched.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(matched.joined(separator: "\n"), forType: .string)
    }

    /// The copy button only has something to copy while a filter is
    /// active, so mirror that on the toolbar item.
    private func updateCopyMatchedEnabled() {
        copyMatchedToolbarItem?.isEnabled = filterActive
    }

    @objc private func matchTypeChanged(_ sender: NSPopUpButton) {
        matchType = MatchType(rawValue: sender.indexOfSelectedItem) ?? .contains
        reloadWithFilter()
    }

    @objc private func modeChanged(_ sender: NSPopUpButton) {
        filterMode = FilterMode(rawValue: sender.indexOfSelectedItem) ?? .highlight
        reloadWithFilter()
    }

    // MARK: - NSSearchFieldDelegate

    /// Fires on every keystroke and when the search field is cleared, so
    /// the filter is applied live as the user types.
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField, field === searchField else { return }
        searchPattern = field.stringValue
        reloadWithFilter()
        updateCopyMatchedEnabled()
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        disarmSource()
    }
}
