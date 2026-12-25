import Foundation

/// `accessibilityIdentifier` values for every actionable control, so
/// XCUITests (Phase 5) can locate elements without depending on titles,
/// which change with state (e.g. "Start Task: <name>").
///
/// Convention: `<windowOrMenu>.<control>`, lower camel case; table rows
/// and icon-picker cells are identified per instance (e.g.
/// `profileList.row.<id>`, `iconPicker.<symbol>`) where a stable key
/// exists. Set at creation time, once, on the control itself.
enum AccessibilityID {
  // Status bar
  static let statusItemButton = "statusItem.button"
  static let menuHeader = "statusItemMenu.header"
  static let menuStatus = "statusItemMenu.status"
  static let menuStartStop = "statusItemMenu.startStop"
  static let menuViewLogs = "statusItemMenu.viewLogs"
  static let menuProfiles = "statusItemMenu.profiles"
  static let menuRotationHeader = "statusItemMenu.rotationHeader"
  static let menuRotationNone = "statusItemMenu.rotation.none"
  static let menuRotationReset = "statusItemMenu.rotation.reset"
  static let menuKeepLogs = "statusItemMenu.rotation.keepLogs"
  static let menuKeepLogsStepper = "statusItemMenu.rotation.keepLogs.stepper"
  static let menuAbout = "statusItemMenu.about"
  static let menuLoginItem = "statusItemMenu.loginItem"
  static let menuQuit = "statusItemMenu.quit"

  // Log viewer
  static let logWindow = "logViewer.window"
  static let logTextView = "logViewer.textView"
  static let logFilterBar = "logViewer.filterBar"
  static let logFilterModePopup = "logViewer.filterModePopup"
  static let logMatchTypePopup = "logViewer.matchTypePopup"
  static let logSearchField = "logViewer.searchField"
  static let logCopyButton = "logViewer.copyButton"
  static let logRevealInFinderButton = "logViewer.revealInFinderButton"

  // Profiles window
  static let profilesWindow = "profiles.window"
  static let profileListTable = "profiles.list.table"
  static func profileListRow(id: UUID) -> String { "profiles.list.row.\(id.uuidString)" }
  static func profileListIconButton(id: UUID) -> String {
    "profiles.list.row.\(id.uuidString).icon"
  }
  static let profileAddButton = "profiles.list.addButton"
  static let profileRemoveButton = "profiles.list.removeButton"
  static let profileActivateButton = "profiles.list.activateButton"
  static let commandTextView = "profiles.editor.commandTextView"
  static let envTable = "profiles.editor.env.table"
  static func envNameField(row: Int) -> String { "profiles.editor.env.row.\(row).name" }
  static func envValueField(row: Int) -> String { "profiles.editor.env.row.\(row).value" }
  static func envDeleteButton(row: Int) -> String {
    "profiles.editor.env.row.\(row).delete"
  }
  static let envAddButton = "profiles.editor.env.addButton"

  // Icon picker popover
  static func iconPickerButton(symbol: String) -> String { "iconPicker.\(symbol)" }
}
