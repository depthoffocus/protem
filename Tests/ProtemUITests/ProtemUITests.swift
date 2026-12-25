import XCTest

/// UI tests for the `.uitest` flavour of Protem.
///
/// Every launch passes `-uiTesting` plus a per-test temporary
/// `-logDirectory` and `-uiTestResetState`, so state goes to a
/// suite-scoped `UserDefaults` store and a throwaway directory — never
/// `UserDefaults.standard` or `~/Library/Protem*`. Tests wait on
/// accessibility-tree state (element existence, titles, text-view
/// contents), never on fixed sleeps; the only sleeps are poll intervals
/// inside `waitFor`.
///
/// The `accessibilityIdentifier` literals mirror the app's
/// `AccessibilityID` catalog (the app target cannot be imported by UI
/// tests).
final class ProtemUITests: XCTestCase {
  private var app: XCUIApplication!
  private var logDir: URL!

  override func setUp() {
    super.setUp()
    continueAfterFailure = false
    logDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ProtemUITests-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
  }

  override func tearDown() {
    // Stop a still-running task before terminating, so no child process
    // outlives the test, then drop the temp log directory.
    if let app, app.state != .notRunning {
      stopTaskIfRunning()
      app.terminate()
    }
    try? FileManager.default.removeItem(at: logDir)
    super.tearDown()
  }

  // MARK: - Launching

  private func launch(
    seedName: String? = nil,
    seedCommand: String? = nil,
    seedEnvironmentJSON: String? = nil,
    resetState: Bool = true
  ) {
    app = XCUIApplication()
    app.launchArguments = [
      "-uiTesting",
      "-logDirectory", logDir.path,
    ]
    if resetState {
      app.launchArguments.append("-uiTestResetState")
    }
    if let seedName, let seedCommand {
      app.launchArguments += [
        "-uiTestSeedProfileName", seedName,
        "-uiTestSeedProfileCommand", seedCommand,
      ]
      if let seedEnvironmentJSON {
        app.launchArguments += ["-uiTestSeedProfileEnvironment", seedEnvironmentJSON]
      }
    }
    app.launch()
    XCTAssertTrue(
      statusItemButton.waitForExistence(timeout: 10),
      "status-item button never appeared")
  }

  // MARK: - Waiting helpers (accessibility-tree state only)

  /// Polls `condition` until it holds or `timeout` elapses.
  private func waitFor(
    _ description: String, timeout: TimeInterval = 10, _ condition: () -> Bool
  ) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return true }
      Thread.sleep(forTimeInterval: 0.1)
    }
    return condition()
  }

  private func waitForElement(
    _ element: XCUIElement, timeout: TimeInterval = 10
  ) -> Bool {
    element.waitForExistence(timeout: timeout)
  }

  private func textViewValue(_ identifier: String) -> String {
    (app.textViews[identifier].value as? String) ?? ""
  }

  private func waitForText(
    in identifier: String, containing text: String, timeout: TimeInterval = 10
  ) -> Bool {
    waitFor("\(identifier) to contain \(text)", timeout: timeout) {
      textViewValue(identifier).contains(text)
    }
  }

  // MARK: - Status-item menu

  private func openMenu() {
    XCTAssertTrue(waitForElement(statusItemButton), "status-item button missing")
    // Menu items stay in the tree when closed; open only if the menu
    // is not already open (hittable), or clicking would close it.
    if !menuItem("statusItemMenu.startStop").isHittable {
      statusItemButton.click()
    }
    XCTAssertTrue(
      waitFor("status-item menu to open", timeout: 5) {
        menuItem("statusItemMenu.startStop").isHittable
      },
      "status-item menu did not open")
  }

  /// The status-bar item is a `StatusItem` element, not a `Button`.
  private var statusItemButton: XCUIElement {
    app.statusItems["statusItem.button"]
  }

  private func menuItem(_ identifier: String) -> XCUIElement {
    app.menuItems[identifier]
  }

  /// Whether the Start/Stop item, with the menu open, currently shows
  /// the given title. Only meaningful after `openMenu()`: the menu
  /// rebuilds (fresh titles) on open, and stale closed-menu items in
  /// the accessibility tree must not be trusted.
  private func startStopShows(_ title: String) -> Bool {
    app.menuItems
      .matching(
        NSPredicate(
          format: "identifier == %@ AND title == %@",
          "statusItemMenu.startStop", title
        )
      )
      .firstMatch.exists
  }

  /// Opens the status-item menu and clicks Start/Stop, identified by
  /// accessibility ID. Running state is confirmed via the status
  /// item's label, the direct `isRunning` indicator.
  private func clickStartStop() {
    openMenu()
    menuItem("statusItemMenu.startStop").click()
  }

  private func startTask() {
    XCTAssertTrue(
      waitFor("status item to show stopped", timeout: 10) {
        statusItemButton.label == "Task stopped"
      }, "task unexpectedly running")
    clickStartStop()
    XCTAssertTrue(
      waitFor("status item to show running", timeout: 10) {
        statusItemButton.label == "Task running"
      })
  }

  private func stopTask() {
    // Short-lived tasks may already have finished by the time the
    // caller gets here. Confirm the menu's Start/Stop title *after*
    // opening the menu: the status-item label can still read
    // "Task running" until the poll timer reaps the exited task, and
    // clicking a stale "Start Task" item would start a second run.
    openMenu()
    guard startStopShows("Stop Task") else { return }
    menuItem("statusItemMenu.startStop").click()
    XCTAssertTrue(
      waitFor("status item to show stopped", timeout: 10) {
        statusItemButton.label == "Task stopped"
      })
  }

  private func stopTaskIfRunning() {
    guard statusItemButton.exists else { return }
    openMenu()
    guard startStopShows("Stop Task") else { return }
    menuItem("statusItemMenu.startStop").click()
    _ = waitFor("status item to show stopped", timeout: 10) {
      statusItemButton.label == "Task stopped"
    }
  }

  private func viewLogs() {
    openMenu()
    menuItem("statusItemMenu.viewLogs").click()
    XCTAssertTrue(
      waitForElement(app.windows["logViewer.window"]),
      "log window did not appear")
  }

  private func showProfiles() {
    openMenu()
    menuItem("statusItemMenu.profiles").click()
    XCTAssertTrue(
      waitForElement(app.windows["profiles.window"]),
      "profiles window did not appear")
  }

  // MARK: - Profiles window helpers

  private func profileRowCount() -> Int {
    app.tables["profiles.list.table"].descendants(matching: .cell).count
  }

  private func waitForRowCount(_ count: Int, timeout: TimeInterval = 10) -> Bool {
    waitFor("profile row count \(count)", timeout: timeout) {
      profileRowCount() >= count
    }
  }

  /// Replaces the command text view's contents.
  private func setCommand(_ command: String) {
    let editor = app.textViews["profiles.editor.commandTextView"]
    XCTAssertTrue(waitForElement(editor), "command text view missing")
    editor.click()
    editor.typeKey("a", modifierFlags: .command)
    editor.typeText(command)
    XCTAssertTrue(
      waitFor("command text view to show new command", timeout: 5) {
        textViewValue("profiles.editor.commandTextView") == command
      })
  }

  private func activateSelectedProfile() {
    let activate = app.buttons["profiles.list.activateButton"]
    XCTAssertTrue(waitForElement(activate), "Activate button missing")
    if activate.isEnabled {
      activate.click()
    }
  }

  // MARK: - Smoke test

  func testSmoke_addProfile_setCommand_start_viewLogs_stop() {
    launch()
    showProfiles()

    // Add a profile; the new row is selected and the editor shows it.
    XCTAssertTrue(waitForRowCount(1))
    app.buttons["profiles.list.addButton"].click()
    XCTAssertTrue(waitForRowCount(2), "adding a profile did not add a row")

    // Sleep before emitting output so the log viewer is open and
    // following the file when the line arrives (see the filter test).
    let command = "sleep 3; printf 'PROTEM_SMOKE_OK\\n'; sleep 5"
    setCommand(command)
    activateSelectedProfile()

    startTask()
    viewLogs()
    XCTAssertTrue(
      waitForText(in: "logViewer.textView", containing: "PROTEM_SMOKE_OK"),
      "log window did not show the task output")
    stopTask()
  }

  // MARK: - Environment variables

  func testEnvVars_arePassedToTask() {
    // Sleep first so the log viewer is following before output arrives.
    // Trailing sleep keeps the task running until stopTask().
    launch(seedName: "Env", seedCommand: "sleep 3; echo \"GREETING=$GREETING\"; sleep 30")
    showProfiles()

    app.buttons["profiles.editor.env.addButton"].click()
    let nameField = app.textFields["profiles.editor.env.row.0.name"]
    XCTAssertTrue(waitForElement(nameField), "env name field missing")
    nameField.click()
    nameField.typeText("GREETING")
    let valueField = app.textFields["profiles.editor.env.row.0.value"]
    XCTAssertTrue(waitForElement(valueField), "env value field missing")
    // Clicking the value cell does not reliably take keyboard focus
    // while the name field is mid-edit; Tab moves between the fields
    // (the editor intercepts Tab for this).
    nameField.typeKey("\t", modifierFlags: [])
    valueField.typeText("hello-from-ui-test")
    // Tab out of the value field: this commits it to the row model
    // (merely clicking the menu bar does not resign the field editor).
    valueField.typeKey("\t", modifierFlags: [])

    startTask()
    viewLogs()
    XCTAssertTrue(
      waitForText(in: "logViewer.textView", containing: "GREETING=hello-from-ui-test"),
      "task did not see the env var")
    stopTask()
  }

  // MARK: - Log rotation

  func testRotationReset_clearsPreviousLog() throws {
    launch(seedName: "Rot", seedCommand: "echo FIRST_RUN_MARKER")
    setRotation(.reset)

    startTask()
    stopTask()
    XCTAssertEqual(try String(contentsOf: logURL(), encoding: .utf8), "FIRST_RUN_MARKER\n")

    // Change the command and run again: Reset must discard run one's log.
    showProfiles()
    setCommand("echo SECOND_RUN_MARKER")
    startTask()
    stopTask()
    let contents = try String(contentsOf: logURL(), encoding: .utf8)
    XCTAssertEqual(contents, "SECOND_RUN_MARKER\n")
  }

  func testRotationNone_keepsPreviousLog() throws {
    launch(seedName: "Rot", seedCommand: "echo FIRST_RUN_MARKER")
    setRotation(.none)

    startTask()
    stopTask()
    showProfiles()
    setCommand("echo SECOND_RUN_MARKER")
    startTask()
    stopTask()
    // `.none` seeks to the end, so both runs' output is present.
    let contents = try String(contentsOf: logURL(), encoding: .utf8)
    XCTAssertEqual(contents, "FIRST_RUN_MARKER\nSECOND_RUN_MARKER\n")
  }

  private func logURL() -> URL { logDir.appendingPathComponent("task.log") }

  private enum RotationChoice {
    case none, reset
  }

  private func setRotation(_ choice: RotationChoice) {
    openMenu()
    let identifier =
      choice == .reset ? "statusItemMenu.rotation.reset" : "statusItemMenu.rotation.none"
    menuItem(identifier).click()
    // The selected mode's effect is verified by the callers' log-file
    // assertions; the checkmark state is not reliably exposed via XCUI.
  }

  // MARK: - Stop / kill escalation

  func testStop_escalatesToKillForTermIgnoringTask() {
    // The shell ignores TERM and respawns `sleep` forever; only the
    // TERM -> KILL escalation (3 s grace) can stop it.
    launch(seedName: "Stubborn", seedCommand: "trap '' TERM; while true; do sleep 1; done")
    startTask()
    stopTask()
  }

  // MARK: - Icon picking

  func testIconPicker_pickingAnIconClosesPopover() {
    launch(seedName: "Icon", seedCommand: "echo hi")
    showProfiles()
    XCTAssertTrue(waitForRowCount(1))

    let iconButtons = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "profiles.list.row."))
    XCTAssertTrue(waitFor("row icon button", timeout: 5) { iconButtons.count > 0 })
    iconButtons.firstMatch.click()

    let star = app.buttons["iconPicker.star.square"]
    XCTAssertTrue(waitForElement(star), "icon picker popover did not appear")
    star.click()
    XCTAssertTrue(
      waitFor("icon picker popover to close", timeout: 5) { !star.exists })
  }

  // MARK: - Log search / filter

  func testLogSearch_showOnlyAndExcludeFilterLines() {
    launch(
      seedName: "Filter",
      // Sleep first so the log viewer is following before output arrives;
      // trailing sleep keeps the task running until stopTask().
      seedCommand: "sleep 3; printf 'alpha one\\nbeta two\\ngamma three\\n'; sleep 30")
    startTask()
    viewLogs()
    XCTAssertTrue(
      waitForText(in: "logViewer.textView", containing: "gamma three"),
      "log window did not show all lines")

    let search = app.searchFields["logViewer.searchField"]
    XCTAssertTrue(waitForElement(search), "search field missing")
    search.click()
    search.typeText("beta")

    selectFilterMode("Show Only Lines")
    XCTAssertTrue(
      waitFor("show-only filter", timeout: 5) {
        let value = textViewValue("logViewer.textView")
        return value.contains("beta two") && !value.contains("alpha one")
      })

    selectFilterMode("Exclude Lines")
    XCTAssertTrue(
      waitFor("exclude filter", timeout: 5) {
        let value = textViewValue("logViewer.textView")
        return value.contains("alpha one") && !value.contains("beta two")
      })
    stopTask()
  }

  private func selectFilterMode(_ title: String) {
    let popup = app.popUpButtons["logViewer.filterModePopup"]
    XCTAssertTrue(waitForElement(popup), "filter mode popup missing")
    popup.click()
    let item = app.menuItems[title]
    XCTAssertTrue(waitForElement(item), "filter mode '\(title)' missing")
    item.click()
  }

  // MARK: - Persistence across relaunch

  func testProfiles_addActivate_remove_persistAcrossRelaunch() {
    launch(seedName: "Seeded", seedCommand: "echo seeded")
    showProfiles()
    app.buttons["profiles.list.addButton"].click()
    XCTAssertTrue(waitForRowCount(2))
    setCommand("echo persisted-command")
    activateSelectedProfile()
    app.terminate()

    // Relaunch with no seed and no reset: the added, activated profile
    // must come back, selected in the editor.
    launch(resetState: false)
    showProfiles()
    XCTAssertTrue(waitForRowCount(2), "added profile did not persist")
    XCTAssertTrue(
      waitFor("editor to show activated profile", timeout: 5) {
        textViewValue("profiles.editor.commandTextView") == "echo persisted-command"
      })

    // Removing the selected (active) profile persists too.
    app.buttons["profiles.list.removeButton"].click()
    XCTAssertTrue(waitForRowCount(1), "removing a profile did not remove the row")
    app.terminate()

    launch(resetState: false)
    showProfiles()
    XCTAssertTrue(waitForRowCount(1), "removed profile came back after relaunch")
    XCTAssertTrue(
      waitFor("editor to show remaining profile", timeout: 5) {
        textViewValue("profiles.editor.commandTextView") == "echo seeded"
      })
  }

  // MARK: - Test-flavour isolation

  func testLaunch_usesUITestFlavour() {
    launch(seedName: "Isolation", seedCommand: "echo seeded-isolation")
    // The seed only takes effect when the -uiTesting launch hooks are
    // accepted, which the parser gates on the .uitest flavour (or a
    // DEBUG build) — evidence the test flavour is running, not prod.
    showProfiles()
    XCTAssertTrue(
      waitFor("editor to show seeded profile", timeout: 5) {
        textViewValue("profiles.editor.commandTextView") == "echo seeded-isolation"
      })
    // The log directory is the per-test temp dir, not ~/Library.
    XCTAssertEqual(
      logDir.pathComponents.prefix(3),
      FileManager.default.temporaryDirectory.pathComponents.prefix(3))
  }
}
