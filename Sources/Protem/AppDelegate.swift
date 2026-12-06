import AppKit
import ServiceManagement

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let task = TaskController()
    private let logs = LogManager()
    private lazy var viewer = LogViewer(logURL: logs.currentLogURL)
    private lazy var profiles = ProfilesWindow()

    /// The profile used to start the current run. Tracked separately from the
    /// active profile so the menu shows what is actually running even after a
    /// different profile has been activated for a future start.
    private var runningProfileID: UUID?
    private var runningProfileName = ""

    /// The status line under the menu header. Held so the tick timer can
    /// update its title while the menu is open.
    private var statusMenuItem: NSMenuItem?

    /// The plain rotation-mode items ("Don't Rotate", "Reset"), held so the
    /// keep-count row can clear their state while the menu is open.
    private var rotationModeItems: [NSMenuItem] = []

    /// The keep-count row, held so the menu's highlight changes can be
    /// forwarded to it (the menu doesn't redraw custom-view items itself).
    private var keepLogsRowView: KeepLogsView?

    /// Refreshes the status line's elapsed time once per second while the
    /// menu is open.
    private var tickTimer: Timer?

    /// Point size for the menu-bar status icon: about 20% larger than the
    /// symbol's default (14pt) rendering, and still within the 22pt bar.
    private static let statusIconPointSize: CGFloat = 16

    /// The plain log-rotation menu choices; the keep count has its own
    /// stepper row.
    private static let rotationOptions: [(LogManager.RotationMode, String)] = [
        (.none, "Don't Rotate"),
        (.reset, "Reset Log at Task Start"),
    ]

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Refresh the menu-bar icon when the active profile, a profile's
        // icon, or the profile set changes.
        profiles.onStateChanged = { [weak self] in self?.updateStatusImage() }
        updateStatusImage()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        task.onStateChange = { [weak self] running in
            if !running {
                self?.runningProfileID = nil
                self?.runningProfileName = ""
                self?.viewer.logDidEnd()
            }
            self?.updateStatusImage()
        }
    }

    /// The name of the profile actually running. Prefers the live name (so a
    /// rename is reflected) and falls back to the name captured at start if
    /// the profile has since been deleted.
    private var runningProfileDisplayName: String {
        if let id = runningProfileID, let live = profiles.name(forID: id) {
            return live
        }
        return runningProfileName
    }

    /// The greyed-out status line under the menu header.
    private func statusTitle() -> String {
        if task.isRunning, let startedAt = task.startedAt {
            return "\(Self.elapsedTimeString(since: startedAt)) - \(runningProfileDisplayName)"
        }
        return "No profile running"
    }

    /// The time elapsed since the current run started, as `hh:mm:ss`. The
    /// hours field counts total hours and is not capped at 23.
    private static func elapsedTimeString(since start: Date) -> String {
        let total = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    /// The running profile's icon (filled variant) while a task runs, and
    /// the active profile's icon (base variant) when stopped. If the
    /// running profile has been deleted, falls back to the default icon.
    private func updateStatusImage() {
        let running = task.isRunning
        let symbol = running
            ? (runningProfileID.flatMap { profiles.iconSymbol(forID: $0) } ?? ProfileIcons.defaultSymbol)
            : profiles.activeIconSymbol
        statusItem.button?.image = ProfileIcons.image(
            for: symbol, filled: running, pointSize: Self.statusIconPointSize,
            accessibilityDescription: running ? "Task running" : "Task stopped")
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The app is exiting, so `stop()`'s TERM → KILL escalation timer
        // can no longer run: kill the whole task group immediately.
        task.killGroup()
    }

    // Rebuild on every open so the labels always reflect current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(.sectionHeader(title: AppInfo.headerTitle))

        // Greyed-out status line under the header.
        let status = NSMenuItem(title: statusTitle(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusMenuItem = status
        menu.addItem(status)
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: task.isRunning ? "Stop Task" : "Start Task: \(profiles.activeProfileName)",
                                action: #selector(toggleTask), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let monitor = NSMenuItem(title: "Log Monitor…",
                                 action: #selector(viewLogs), keyEquivalent: "")
        monitor.target = self
        menu.addItem(monitor)

        let profilesItem = NSMenuItem(title: "Task Profiles…",
                                      action: #selector(showProfiles), keyEquivalent: "")
        profilesItem.target = self
        menu.addItem(profilesItem)
        menu.addItem(.separator())

        // Log-rotation controls.
        menu.addItem(.sectionHeader(title: "Log Rotation"))
        let currentMode = logs.rotationMode
        rotationModeItems = []
        for (mode, title) in Self.rotationOptions {
            let item = NSMenuItem(title: title,
                                  action: #selector(setRotationMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mode.rawValue
            item.state = (mode == currentMode) ? .on : .off
            rotationModeItems.append(item)
            menu.addItem(item)
        }
        menu.addItem(makeKeepLogsItem(current: currentMode))
        menu.addItem(.separator())

        let about = NSMenuItem(title: "About \(AppInfo.displayName)…",
                               action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let loginItem = NSMenuItem(title: "Open at Login",
                                   action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem(title: "Quit",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
    }

    /// Ticks the status line's elapsed time once per second while the menu
    /// is open. The title is recomputed from live state on each fire, so if
    /// the task stops while the menu is open the line flips to
    /// "No profile running" on the next tick.
    func menuWillOpen(_ menu: NSMenu) {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.statusMenuItem?.title = self?.statusTitle() ?? ""
        }
        // `.common` covers the event-tracking mode the run loop switches to
        // while the menu is open; a default-mode timer would never fire then.
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    /// The menu doesn't redraw items with a custom view when the
    /// highlighted item changes, so the keep-count row has to redraw itself
    /// to show its hover highlight.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        keepLogsRowView?.isHighlightedRow = (item === keepLogsRowView?.enclosingMenuItem)
    }


    @objc private func toggleTask() {
        if task.isRunning {
            task.stop()
        } else {
            do {
                // Set before `start()`: it reports the state change
                // synchronously, so the status-image update that it
                // triggers can already read the profile that is running.
                runningProfileID = profiles.activeID
                runningProfileName = profiles.activeProfileName
                try task.start(logFile: logs.rotateForStart(),
                                 command: profiles.command,
                                 environment: profiles.environment)
                viewer.logDidStart()
            } catch {
                runningProfileID = nil
                runningProfileName = ""
                let alert = NSAlert(error: error)
                alert.messageText = "Could not start task"
                alert.runModal()
            }
        }
    }

    @objc private func viewLogs() {
        viewer.show()
    }

    /// The "Keep N Logs" menu row, click-selectable like a plain menu item.
    private func makeKeepLogsItem(current: LogManager.RotationMode) -> NSMenuItem {
        // 3 matches the default keep count when no keep mode is active.
        let row = KeepLogsView(keepCount: current.keepCount ?? 3)
        // A row click selects and closes the menu, as a plain item would;
        // the stepper selects while the menu stays open.
        row.onSelect = { [weak self] n in self?.applyKeepCount(n, closeMenu: true) }
        row.onStepped = { [weak self] n in self?.applyKeepCount(n, closeMenu: false) }
        let item = NSMenuItem()
        item.view = row
        // The item's state drives the row's checkmark (see KeepLogsView.draw).
        item.state = current.keepCount != nil ? .on : .off
        keepLogsRowView = row
        return item
    }

    /// Persists a keep-count selection, clears the plain rotation items'
    /// checkmarks, and optionally closes the menu.
    private func applyKeepCount(_ n: Int, closeMenu: Bool) {
        logs.rotationMode = .keep(n)
        for item in rotationModeItems {
            item.state = .off
        }
        if closeMenu {
            statusItem.menu?.cancelTracking()
        }
    }

    @objc private func setRotationMode(_ sender: NSMenuItem) {
        logs.rotationMode = LogManager.RotationMode(rawValue: sender.tag) ?? .none
    }

    @objc private func showProfiles() {
        profiles.show()
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Could not update login item"
            alert.runModal()
        }
    }

    /// The standard About panel. The name, version, and credits are passed
    /// explicitly so they show under `swift run` too (no Info.plist); the
    /// copyright comes from the bundle's `NSHumanReadableCopyright`.
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: AppInfo.homepageURL.absoluteString,
            attributes: [.link: AppInfo.homepageURL])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.displayName,
            .applicationVersion: AppInfo.version,
            .credits: credits,
        ])
    }
}

/// The "Keep N Logs" menu row: a checkmark, a value and an NSStepper from 1
/// through `LogManager.RotationMode.maxKeep` old logs.
///
/// The owning item's state drives the checkmark. The row draws its own hover
/// highlight (the menu doesn't, for items with a custom view) using a
/// selection-material effect view, driven by `isHighlightedRow` from the
/// owner's `menu(_:willHighlight:)` implementation.
///
/// Clicking the row (the stepper handles its own clicks) reports via
/// `onSelect`, which the owner treats as a plain item click (closes the
/// menu); stepping reports via `onStepped`, which keeps the menu open.
private final class KeepLogsView: NSView {
    /// The row was clicked; report the current count.
    var onSelect: ((Int) -> Void)?
    /// The stepper changed; report the new count.
    var onStepped: ((Int) -> Void)?

    /// Whether this row is highlighted by the menu. Set from the mouse
    /// enter/exit events of the row's tracking area (and, if the menu sends
    /// it, the owner's `menu(_:willHighlight:)` implementation).
    var isHighlightedRow = false {
        didSet {
            guard isHighlightedRow != oldValue else { return }
            needsDisplay = true
        }
    }

    private let check = NSImageView()
    private let keepLabel = NSTextField(labelWithString: "Keep")
    private let valueLabel = NSTextField(labelWithString: "")
    private let logsLabel = NSTextField(labelWithString: "Logs")
    private let stepper = NSStepper()

    /// The hover-highlight background, in the menu's own selection material.
    private let highlightView: NSVisualEffectView = {
        let view = NSVisualEffectView()
        view.material = .selection
        view.state = .active
        view.isEmphasized = true
        view.wantsLayer = true
        // The native menu's selection pill: probed on macOS 27 it is an
        // NSVisualEffectView masked by a CALayer with a continuous-curve
        // radius of 7, spanning the full row height. Earlier releases use a
        // tighter circular radius of 4. Match whichever is active.
        if #available(macOS 26.0, *) {
            view.layer?.cornerRadius = 7
            view.layer?.cornerCurve = .continuous
        } else {
            view.layer?.cornerRadius = 4
        }
        view.isHidden = true
        return view
    }()

    /// The menu's checkmark, as an SF Symbol at the menu's own size and
    /// weight.
    private static let checkmarkImage: NSImage? = {
        guard let image = NSImage(systemSymbolName: "checkmark",
                                  accessibilityDescription: "Checked") else {
            return nil
        }
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        return image.withSymbolConfiguration(config)
    }()


    init(keepCount: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 170, height: 28))
        // Let the menu stretch the row to its full width (the 170pt frame is
        // the minimum); without this the highlight stops at the minimum.
        autoresizingMask = [.width]
        setupViews(keepCount: keepCount)
    }


    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews(keepCount: Int) {
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlightView)

        check.image = Self.checkmarkImage
        check.contentTintColor = .labelColor
        check.translatesAutoresizingMaskIntoConstraints = false
        addSubview(check)

        keepLabel.font = NSFont.menuFont(ofSize: 0)
        keepLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keepLabel)

        valueLabel.font = NSFont.menuFont(ofSize: 0)
        valueLabel.alignment = .right
        valueLabel.stringValue = "\(keepCount)"
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(valueLabel)

        logsLabel.font = NSFont.menuFont(ofSize: 0)
        logsLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(logsLabel)

        stepper.minValue = 1
        stepper.maxValue = Double(LogManager.RotationMode.maxKeep)
        stepper.integerValue = keepCount
        stepper.controlSize = .small
        stepper.target = self
        stepper.action = #selector(stepperChanged(_:))
        stepper.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stepper)

        // The native pill spans the full row height on macOS 26+; earlier
        // releases inset it by a point.
        let vInset: CGFloat = { if #available(macOS 26.0, *) { 0 } else { 1 } }()

        // The content chain is pinned from the left; any extra row width
        // lands to the right of the stepper.
        NSLayoutConstraint.activate([
            highlightView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            highlightView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            highlightView.topAnchor.constraint(equalTo: topAnchor, constant: vInset),
            highlightView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vInset),

            check.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            check.widthAnchor.constraint(equalToConstant: 14),
            check.centerYAnchor.constraint(equalTo: centerYAnchor),

            keepLabel.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 6),
            keepLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: keepLabel.trailingAnchor, constant: 6),
            valueLabel.widthAnchor.constraint(equalToConstant: 24),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            logsLabel.leadingAnchor.constraint(equalTo: valueLabel.trailingAnchor, constant: 6),
            logsLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            stepper.leadingAnchor.constraint(equalTo: logsLabel.trailingAnchor, constant: 8),
            stepper.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    /// The tracking area used to detect the mouse entering and leaving the
    /// row, since the menu doesn't highlight custom-view items itself.
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHighlightedRow = true
    }

    override func mouseExited(with event: NSEvent) {
        isHighlightedRow = false
    }

    /// Syncs the checkmark (from the item's state), the hover highlight, and
    /// the text colors (from `isHighlightedRow`).
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let item = enclosingMenuItem else { return }

        check.isHidden = (item.state != .on)
        highlightView.isHidden = !isHighlightedRow

        let textColor: NSColor = isHighlightedRow ? .selectedMenuItemTextColor : .labelColor
        keepLabel.textColor = textColor
        valueLabel.textColor = textColor
        logsLabel.textColor = textColor
        check.contentTintColor = textColor
    }

    /// Clicking the row selects the current count, like a plain menu item.
    /// (Clicks on the stepper go to the stepper.)
    override func mouseUp(with event: NSEvent) {
        guard let item = enclosingMenuItem else { return }
        item.state = .on
        needsDisplay = true
        onSelect?(stepper.integerValue)
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        valueLabel.stringValue = "\(sender.integerValue)"
        if enclosingMenuItem?.state != .on {
            enclosingMenuItem?.state = .on
            needsDisplay = true
        }
        onStepped?(sender.integerValue)
    }
}
