import XCTest

/// UI tests run against the `.uitest` flavour of the app, so they never
/// touch real `UserDefaults` or `~/Library/Protem*` state. Phase 4 only
/// establishes the target and a launch smoke test; breadth lands in
/// Phase 5.
final class ProtemUITests: XCTestCase {
  func testAppLaunches() {
    let app = XCUIApplication()
    app.launch()

    // The status-item button is the app's only always-visible control.
    // The identifier is a literal: the AccessibilityID catalog lives in
    // the app target, which UI tests cannot import.
    XCTAssertTrue(
      app.buttons["statusItem.button"].waitForExistence(timeout: 10))
    app.terminate()
  }
}
