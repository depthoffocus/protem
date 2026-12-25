import AppKit
import Darwin
import ProtemCore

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
final class LogViewer: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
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
  /// Slightly reduced font for the filter pop-ups, keeping them
  /// compact against the 11pt log text (the search field uses the log
  /// font itself, see `makeSearchField`).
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

  /// The filter-bar controls.
  private var searchField: NSSearchField?
  private var matchTypePopup: NSPopUpButton?
  private var modePopup: NSPopUpButton?
  /// The copy button, kept so its enabled state can be updated as the
  /// filter is typed or cleared.
  private var copyButton: NSButton?

  init(logURL: URL) {
    let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
      styleMask: style, backing: .buffered, defer: false)
    win.title = "Task Log"
    win.setAccessibilityIdentifier(AccessibilityID.logWindow)
    win.isReleasedWhenClosed = false
    // Wide enough to show the filter controls (match type, search field,
    // mode popup, copy button) plus the folder button without
    // overflowing the filter bar.
    win.minSize = NSSize(width: 720, height: 240)

    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true

    let tv = NSTextView()
    tv.isEditable = false
    tv.isRichText = false
    tv.setAccessibilityIdentifier(AccessibilityID.logTextView)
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

    // A plain stack view, not an NSToolbar: on macOS 26 NSToolbar draws
    // a Liquid Glass pill behind every contiguous run of items (and
    // hover highlighting), with no opt-out in the SDK. The stack keeps
    // each control's own classic appearance.
    let filterBar = makeFilterBar()
    let hairline = NSView()
    hairline.translatesAutoresizingMaskIntoConstraints = false
    hairline.heightAnchor.constraint(equalToConstant: 1).isActive = true
    hairline.wantsLayer = true
    hairline.layer?.backgroundColor = NSColor.separatorColor.cgColor
    let root = NSView()
    root.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(filterBar)
    root.addSubview(hairline)
    root.addSubview(scroll)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      filterBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
      filterBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
      filterBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
      hairline.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 8),
      hairline.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      hairline.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: hairline.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    scroll.documentView = tv
    win.contentView = root
    win.delegate = self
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
      storage.deleteCharacters(
        in: NSRange(
          location: committedLength,
          length: storage.length - committedLength))
    }
    if let lastRenderedID = renderedLastID,
      let lastID = buffer.lastID, lastID > lastRenderedID,
      let baseID = buffer.firstID
    {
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

  // MARK: - Filter bar

  private func makeFilterBar() -> NSStackView {
    let stack = NSStackView()
    stack.setAccessibilityIdentifier(AccessibilityID.logFilterBar)
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.distribution = .fill
    stack.spacing = 12
    let label = NSTextField(labelWithString: "Filter Logs:")
    label.font = Self.controlFont
    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for view in [
      label, makeFilterModePopup(), makeMatchTypePopup(), makeSearchField(),
      makeCopyButton(), spacer,
      makeRevealInFinderButton(),
    ] {
      stack.addArrangedSubview(view)
    }
    return stack
  }

  private func makeRevealInFinderButton() -> NSButton {
    makeIconButton(
      symbol: "folder", description: "Open the log file's folder in Finder",
      toolTip: "Open the log file's folder in Finder", action: #selector(revealLogFolder))
  }

  private func makeCopyButton() -> NSButton {
    let button = makeIconButton(
      symbol: "doc.on.doc", description: "Copy the lines matching the current filter",
      toolTip: "Copy the lines matching the current filter", action: #selector(copyMatchedLines))
    // Starts disabled; the search field is empty on creation.
    button.isEnabled = filterActive
    copyButton = button
    return button
  }

  private func makeIconButton(
    symbol: String, description: String, toolTip: String, action: Selector
  ) -> NSButton {
    let button = NSButton()
    button.isBordered = false
    button.setAccessibilityIdentifier(
      action == #selector(revealLogFolder)
        ? AccessibilityID.logRevealInFinderButton : AccessibilityID.logCopyButton)
    button.image = scaledSymbol(symbol, description: description)
    button.imagePosition = .imageOnly
    button.toolTip = toolTip
    button.target = self
    button.action = action
    return button
  }

  private func makeMatchTypePopup() -> NSPopUpButton {
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.isBordered = false
    popup.font = Self.controlFont
    popup.addItem(withTitle: "Containing")
    popup.addItem(withTitle: "Starting With")
    popup.setAccessibilityIdentifier(AccessibilityID.logMatchTypePopup)
    popup.selectItem(at: matchType.rawValue)
    popup.target = self
    popup.action = #selector(matchTypeChanged(_:))
    popup.toolTip = "How the search text matches lines"
    matchTypePopup = popup
    return popup
  }

  private func makeSearchField() -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = "Filter log"
    // Same face as the log text itself, so the search text and the
    // lines it filters read in the same font.
    field.font = font
    field.delegate = self
    field.setAccessibilityIdentifier(AccessibilityID.logSearchField)
    field.widthAnchor.constraint(equalToConstant: 233).isActive = true
    field.heightAnchor.constraint(equalToConstant: 22).isActive = true
    searchField = field
    return field
  }

  private func makeFilterModePopup() -> NSPopUpButton {
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.isBordered = false
    popup.font = Self.controlFont
    popup.addItem(withTitle: "Highlight Lines")
    popup.addItem(withTitle: "Show Only Lines")
    popup.addItem(withTitle: "Exclude Lines")
    popup.setAccessibilityIdentifier(AccessibilityID.logFilterModePopup)
    popup.selectItem(at: filterMode.rawValue)
    popup.target = self
    popup.action = #selector(modeChanged(_:))
    popup.toolTip = "What to do with matching lines"
    modePopup = popup
    return popup
  }

  /// An SF Symbol for the icon-only filter-bar buttons, drawn at 80% of its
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
  /// active, so mirror that on the button.
  private func updateCopyMatchedEnabled() {
    copyButton?.isEnabled = filterActive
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
