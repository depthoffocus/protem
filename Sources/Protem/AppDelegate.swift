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

    /// Refreshes the status line's elapsed time once per second while the
    /// menu is open.
    private var tickTimer: Timer?

    /// Point size for the menu-bar status icon: about 20% larger than the
    /// symbol's default (14pt) rendering, and still within the 22pt bar.
    private static let statusIconPointSize: CGFloat = 16

    /// Log-rotation menu choices, in display order.
    private static let rotationOptions: [(LogManager.RotationMode, String)] = [
        (.none, "Don't Rotate"),
        (.reset, "Reset Log at Task Start"),
        (.keepOne, "Keep One Log"),
        (.keepTwo, "Keep Two"),
        (.keepThree, "Keep Three"),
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
        for (mode, title) in Self.rotationOptions {
            let item = NSMenuItem(title: title,
                                  action: #selector(setRotationMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mode.rawValue
            item.state = (mode == currentMode) ? .on : .off
            menu.addItem(item)
        }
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

    @objc private func setRotationMode(_ sender: NSMenuItem) {
        logs.rotationMode = LogManager.RotationMode(rawValue: sender.tag) ?? .keepThree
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
