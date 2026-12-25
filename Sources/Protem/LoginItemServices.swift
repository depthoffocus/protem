import Foundation
import ProtemCore
import ServiceManagement

/// Production `LoginItemService` backed by `SMAppService.mainApp`.
struct SMAppServiceLoginItemService: LoginItemService {
  var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

  func setEnabled(_ enabled: Bool) throws {
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try SMAppService.mainApp.unregister()
    }
  }
}

/// No-op `LoginItemService` for the UI-test flavour (bundle ID ending in
/// `.uitest`): never touches `SMAppService`, so UI tests cannot change
/// the host's real login-item registration.
struct NoOpLoginItemService: LoginItemService {
  var isEnabled: Bool { false }
  func setEnabled(_ enabled: Bool) throws {}
}

/// The service appropriate for this build's flavour: a no-op under the
/// `.uitest` bundle ID, `SMAppService` otherwise.
func makeProductionLoginItemService() -> LoginItemService {
  if Bundle.main.bundleIdentifier?.hasSuffix(".uitest") == true {
    return NoOpLoginItemService()
  }
  return SMAppServiceLoginItemService()
}
