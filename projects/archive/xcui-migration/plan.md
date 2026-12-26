# XCUI migration plan — Route A (XcodeGen)

A plan for migrating code to a more testable form. No other functionality changes.

Status: **Phase 6 complete** — SwiftPM retired; `make app` / `make
app-dev` build via `xcodebuild` and zip the built `.app`. Phase 6
acceptance passes (see its Done note).

## Decisions (agreed)

- **The Xcode project becomes the source of truth**. `Package.swift`
  and the `swift build` / `swift run` paths are retired at the end, not kept
  as a parallel build.
- **Project generation**: XcodeGen. A committed `project.yml` is the
  definition; `Protem.xcodeproj` is generated, not hand-edited.
- **No CI.** Tests run locally on a Mac host via `make test` / `make test-ui`.
  macOS UI tests have no simulator, so they run against a real host app.
- **Deployment target is macOS 26**. Verify
  availability before using any newer AppKit APIs (per `AGENTS.md`).
- **Dev/prod isolation is load-bearing** and must survive: `AppInfo.isDev`
  distinguishes flavours, keeping `UserDefaults` (bundle ID) and log
  directories (`Protem` vs `Protem-dev`) separate so dev and prod run side by
  side. Add a third, distinct test flavour (e.g. `…protem.uitest`) so UI
  tests never touch real state.
- **Distribution stays unsigned** (no Apple Developer Program). Dev/test
  builds may be ad-hoc signed (`CODE_SIGN_IDENTITY=-`); prod must not gain
  signing behaviour by accident.

## Current state (baseline)

- One SwiftPM `executableTarget` in `Package.swift`, 12 files, ~3,300 lines
  in `Sources/Protem`. No test target, no `.xcodeproj`, no in-repo
  `Info.plist`.
- `@main AppDelegate.main()` hand-builds `NSApplication` with `.accessory`
  activation policy; `scripts/make-app.sh` wraps the bare binary into a
  `.app`, generating `Info.plist` (including `LSUIElement=true`) via a
  heredoc and extracting `version`/`copyright` from `AppInfo.swift` with
  `sed`.
- No `accessibilityIdentifier`s anywhere; `UserDefaults.standard`,
  `FileManager.default`, `Bundle.main`, global `environ`, `SMAppService`,
  `Date()`, and main-queue timers are used directly inside logic classes.
- `make-app.sh` behaviours that must be reproduced or consciously dropped:
  dev = debug, non-universal, bundle ID `io.github.depthoffocus.protem.dev`;
  prod = release, universal (`arm64` + `x86_64` via `lipo`), bundle ID
  `io.github.depthoffocus.protem`; icon generated from
  `Resources/AppIcon.png` via `sips` + `iconutil`; zip named
  `protem[-dev]-<version>[-universal].zip` with the `.app` at top level.
- Toolchain: Full Xcode selected (`xcode-select -s`); Swift 6.4.4.
  XcodeGen presence is **not yet verified** — check first (Phase 0).

## Target architecture

```
ProtemCore (library, Foundation/Darwin only)   — unit-testable headlessly
  LogBuffer, LogManager, TaskController
  TaskProfile / EnvVar models (extracted from ProfilesWindow.swift)
  AppInfo (version/copyright source-of-truth decision, see Phase 3)
Protem (app, AppKit)                            — depends on ProtemCore
  AppDelegate, LogViewer, ProfilesWindow + subviews, ProfileIcons
ProtemTests (unit, XCTest)                      — links ProtemCore only
ProtemUITests (XCUITest)                        — hosts the Protem app
```

App entry point becomes a thin `@main` in the app target so the app target
stays importable without launching.

## Phases

### Phase 0 — Prerequisite check

- Confirm `xcodegen --version`. Do not hand-edit a `.xcodeproj` as a
  fallback without asking.
- Confirm `xcodebuild` works against a trivial generated project before
  touching Protem.
- Record current behaviour: `make build`, `make app-dev` (ask before
  rebuilding app bundles — see `AGENTS.md`); note the generated
  `Info.plist` and `lipo -info` output as the equivalence baseline.

### Phase 1 — Extract ProtemCore (SwiftPM still builds)

- Create `Sources/ProtemCore/` and `Sources/Protem/`; move `LogBuffer.swift`,
  `LogManager.swift`, `TaskController.swift`, `AppInfo.swift` into Core.
  Extract `EnvVar` / `TaskProfile` out of `ProfilesWindow.swift` into Core
  (they are `Codable` models, not UI).
- Add a `ProtemCore` library target to `Package.swift` (temporary — deleted
  in Phase 5) so `make build` stays green throughout.
- Add `Tests/ProtemCoreTests` with unit tests: `LogBuffer` chunking,
  partial UTF-8, `trim`/`reset`/ID monotonicity; `LogManager` rotation
  modes and pruning; `TaskProfile` Codable round-trip (including the custom
  decoder); `TaskController.spawnEnvironment` overlay behaviour.
- `make test` runs `swift test` (with a `test-unfiltered` variant for raw
  output), mirroring `make build` / `build-unfiltered`. This is the unit-
  test entry point for Phases 1–3; Phase 4 replaces its implementation
  with `xcodebuild test` while keeping the target name.
- **Checkpoint:** `make test` and `make build` pass; no behaviour change.

### Phase 2 — Dependency seams (no Xcode yet)

Introduce injectable dependencies, production defaults unchanged:

- **Persistence/directory**: a defaults-store abstraction plus an explicit
  log-directory provider, replacing `UserDefaults.standard` and the
  `FileManager.default.urls(for: .libraryDirectory…)` lookup in `LogManager`
  and `ProfilesWindow`. Production: standard defaults + `~/Library/…/Protem{,-dev}`.
  Tests: suite-scoped defaults + temp directory.
- **Environment**: `TaskController` takes a base-environment provider
  instead of reading the global `environ` array.
- **Login item**: protocol wrapping `SMAppService.mainApp`; the UI-test
  flavour no-ops it.
- **Time/timers**: inject a clock; make `TaskController` poll interval /
  kill grace and `AppDelegate`'s 1 s tick configurable so tests don't wait
  on wall-clock 300 ms / 3 s defaults.
- **Checkpoint:** unit tests cover the seams; `make build` green.

  Done: `Clock` / `DefaultsStoring` (with `UserDefaultsStore` and
  `InMemoryDefaultsStore`) / `BaseEnvironmentProviding` / `LoginItemService`
  protocols plus a `ProductionDependencies` factory; `LogManager` and
  `ProfilesWindow` take an injected store/directory, `TaskController`
  takes an injected environment provider, clock, poll interval, kill
  grace and poll queue, and `AppDelegate` takes an injected login-item
  service, clock and tick interval. The `.uitest` flavour no-ops the
  login item via `makeProductionLoginItemService()`. Seam coverage is
  in `Tests/ProtemCoreTests/DependenciesTests.swift`.

### Phase 3 — Findability and test launch hooks

- Add `accessibilityIdentifier`s to every actionable control, not just
  labels: status-bar item; all menu items (Start/Stop, View Logs, Profiles,
  rotation submenu, Quit); LogViewer window, text view, search field,
  filter popups, toolbar items; ProfilesWindow, sidebar table, add/remove/
  activate buttons, command text view, env-var table + add button, icon
  picker.
- Add launch-argument/environment hooks (e.g. `-uiTesting`, seed a profile,
  override log directory) guarded to the test flavour / `DEBUG` only, so
  they cannot leak into prod.
- **Checkpoint:** manual smoke test that identifiers appear in Accessibility
  Inspector; `make build` green.

  Done: `accessibilityIdentifier`s on every actionable control via the
  central `AccessibilityID` catalog in `Sources/Protem/AccessibilityID.swift`
  (status-bar button, all status-item menu items incl. the Keep-N row and
  stepper, LogViewer window/text view/search field/filter popups/buttons,
  ProfilesWindow sidebar/editor/env-var controls, and per-cell icon-picker
  buttons; table cells re-identify on reuse). Launch hooks are the pure,
  unit-tested `UITestLaunchHookParser` in
  `Sources/ProtemCore/UITestLaunchHooks.swift`: `-uiTesting` (or
  `PROTEM_UI_TESTING=1`) gated on a `.uitest` bundle ID or `DEBUG`, with
  `-logDirectory`, `-uiTestResetState`, and `-uiTestSeedProfile*` seeding;
  when enabled, `AppDelegate.main()` uses a suite-scoped defaults store
  (never `.standard`) and the log-directory override, and `AppInfo`
  distinguishes the `.uitest` flavour (`Protem-uitest` base name).
  `make build`, `make test`, and `make lint` pass. The manual Accessibility
  Inspector smoke test passed: identifiers appear as expected.

### Phase 4 — XcodeGen project

- Write `project.yml` with the four targets, Debug/Release configurations,
  and a `uitest` flavour (distinct bundle ID, e.g.
  `io.github.depthoffocus.protem.uitest`; ad-hoc signing).
- Map flavours to configurations so `AppInfo.isDev` stays correct:
  Debug → dev, Release → prod (`.dev` suffix check preserved).
- `Info.plist`: decide the version/copyright single source of truth before
  writing it — recommended: Xcode build settings
  (`MARKETING_VERSION`, `INFOPLIST_KEY_NSHUMREADABLECOPYRIGHT`) with
  `AppInfo` reading `Bundle.main.infoDictionary`. If `AppInfo` stays the
  source, generate the plist in a build phase. Either way, preserve
  `LSUIElement`, `LSMinimumSystemVersion=26.0`, `NSHighResolutionCapable`.
  **Do not leave both sources live.**
- Icon: generate an `Assets.xcassets` app-icon set from
  `Resources/AppIcon.png` (keep the PNG as the only hand-maintained source,
  via a generation script or a committed generated iconset — pick one and
  document it).
- Signing: `CODE_SIGNING_ALLOWED=NO` / ad-hoc identity for dev/test; prod
  Release must remain unsigned unless the user explicitly changes that.
- `make generate` runs `xcodegen generate`; decide and document whether
  `Protem.xcodeproj` is committed or gitignored (generated). Recommended:
  gitignore it, commit only `project.yml`.
- Repoint the existing `make test` (currently `swift test`) at
  `xcodebuild test` for unit tests, and add `make test-ui` (UI tests
  only), both using a fixed `-derivedDataPath`.
- **Checkpoint:** `make generate && make test` passes; `xcodebuild` Debug
  build launches and behaves identically to the SwiftPM build.

  Done: `project.yml` defines the four targets (`ProtemCore` framework,
  `Protem` app, `ProtemTests`, `ProtemUITests`), `Debug`/`Release`/`UITest`
  configurations (`configs:` dictionary), and the `Protem` / `ProtemUITest`
  schemes. Bundle IDs are per-configuration: Debug → `…protem.dev`
  (`isDev` via `DEBUG`), Release → `…protem` (prod), UITest →
  `…protem.uitest` (ad-hoc via `CODE_SIGNING_ALLOWED=NO`, no Apple
  identity). Version/copyright single source of truth: `MARKETING_VERSION`
  plus the app target's `info.properties` for
  `NSHumanReadableCopyright`/`NSHighResolutionCapable` —
  `INFOPLIST_KEY_` for the latter two is dropped by Xcode's
  generated-plist pass, so they use `info.properties` (gitignored
  `.generated/Protem-Info.plist` template); `AppInfo` reads them back
  from `Bundle.main.infoDictionary`. `LSUIElement`,
  `LSMinimumSystemVersion=26.0`, and `NSHighResolutionCapable` are all
  present in the built bundle. Icon: committed generated
  `Resources/AppIcon.xcassets` from the single hand-maintained
  `Resources/AppIcon.png` via `scripts/generate-app-icon.sh`.
  `Protem.xcodeproj` is gitignored; only `project.yml` is committed.
  `make generate` runs `xcodegen generate`; `make test` runs
  `xcodebuild test` for `ProtemTests` and `make test-ui` for
  `ProtemUITests` (UITest configuration), both with a fixed
  `-derivedDataPath .build/DerivedData`. `make generate && make test`
  pass, as do `make build`, `make lint`, and a Debug launch smoke test.

### Phase 5 — UI tests (smoke first, then breadth)

- Smoke test before breadth: launch → open status-item menu → open
  Profiles → add profile → set command to a deterministic shell line
  (`echo` + short `sleep`) → Start → log window shows expected output →
  Stop. Wait on accessibility-tree state only, never fixed sleeps.
- Then cover: env vars, log rotation modes, task stop/kill escalation,
  icon picking, log search/highlight/filter, profile add/remove/activate
  persistence across relaunch (in the seeded test flavour only).
- Each test tears down: stop the task, reset seeded defaults/temp dirs.
- **Checkpoint:** `make test-ui` green on a clean launch; verify no real
  `UserDefaults` or `~/Library/Protem*` state was touched.

  Done: `Tests/ProtemUITests/ProtemUITests.swift` now holds 9 tests —
  smoke (add profile → set command → activate → Start → log shows
  output → Stop), env vars passed to the task, log rotation (`reset`
  clears, `none` appends, verified against the log file), stop/kill
  escalation against a TERM-ignoring loop, icon picking, log search
  with Show-Only/Exclude filtering, add/activate/remove persistence
  across relaunch, and a `.uitest`-flavour isolation check. Every
  launch passes `-uiTesting` + `-uiTestResetState` plus a per-test
  temporary `-logDirectory`; `tearDown` stops any running task and
  removes the temp dir, and assertions wait on accessibility-tree
  state only. Task commands that assert through the log viewer `sleep
  3` before emitting output, so the viewer is following the file when
  the line arrives (`LogViewer.loadInitial()` drops everything before
  the first newline). Two fixes landed alongside: `DERIVED_DATA`
  moved out of `~/Documents` to `~/Library/Developer/Xcode/DerivedData/Protem`
  (ad-hoc-signed binaries launched from `~/Documents` triggered TCC
  prompts that interrupted tests), and ad-hoc signing is enabled only
  for the `UITest` configuration (`Protem`, `ProtemCore`,
  `ProtemUITests`) — unsigned runners were killed with "damaged and
  can't be opened"; Release/prod stays unsigned. `make test-ui`,
  `make test`, and `make lint` pass.

### Phase 6 — Retire SwiftPM, finish distribution

- `make build` / `make run` become `xcodebuild` (Debug) + `open` of the
  built `.app`; `make clean` removes derived data.
- `make app` / `make app-dev` build via `xcodebuild` (Release arm64 for
  prod; Debug arm64 for dev) and keep a thin packaging script only for
  zipping with the existing `protem[-dev]-<version>.zip` naming.
- Delete `Package.swift`; shrink or remove `scripts/make-app.sh` (ask
  before rebuilding app bundles).
- `make format` / `make lint` unchanged (`swift format` recurses over the
  tree, including new test dirs).
- Update `AGENTS.md` targets table to reflect `xcodebuild` / XcodeGen.
  **Ask first** before editing `AGENTS.md` (see personal instructions).
- **Checkpoint / acceptance:** `make lint`, `make test`, `make test-ui`,
  `make app-dev`, `make app` all pass; diff generated `Info.plist` against
  the Phase 0 baseline (`LSMinimumSystemVersion` `26.0`);
  `codesign -dv` confirms prod is unsigned; dev and prod run side by side
  with separate state.

  Done: `make build` / `make run` / `make test` / `make test-ui` all run
  via `xcodebuild` (as in Phase 4); `make app` now builds an arm64
  Release `.app` (`ARCHS=arm64`, `ONLY_ACTIVE_ARCH=YES`) and `make
  app-dev` a Debug arm64 `.app`, both via `xcodebuild -scheme Protem`,
  then `scripts/package-app.sh` only copies the built `.app` into
  `release/` and zips it as `protem[-dev]-<version>.zip` (version read
  from the built bundle's `Info.plist`, i.e. `MARKETING_VERSION`).
  `Package.swift` and `scripts/make-app.sh` are deleted; no remaining
  `swift build` / `swift test` / `swift run` paths. `make clean` still
  removes derived data (now `$(HOME)/Library/Developer/Xcode/DerivedData/Protem`)
  plus any legacy `.build` and `release/*`. Verified: `make lint`, `make
  test` (unit), `make test-ui` (9 tests), `make app-dev`, `make app`
  all pass; prod `Info.plist` matches the Phase 0 baseline
  (`LSMinimumSystemVersion` `26.0`, `LSUIElement`,
  `NSHighResolutionCapable`, version `1.0.2`, bundle ID
  `io.github.depthoffocus.protem`; dev is `…protem.dev`); `codesign -dv`
  on prod matches the old SwiftPM baseline — linker-embedded hash only
  (`Info.plist=not bound`, no sealed resources), no codesign pass, unlike
  the real ad-hoc-signed `.uitest` flavour; both flavours are thin
  arm64; zips have the `.app` at top level. `AGENTS.md` was updated
  (targets table, flavour / arch notes); `README.md` was not edited
  (per rules).

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Signing defaults break the unsigned distribution story | Explicit ad-hoc/unsigned settings in `project.yml`; verify with `codesign -dv` |
| Flavour confusion merges dev/prod state | Distinct bundle IDs per configuration; side-by-side launch test in Phase 6 |
| `LSUIElement` + `.accessory` makes status-item menu flaky in XCUI | Smoke test first (Phase 5); ensure windows are key/focusable, use `waitForExistence` |
| Version/copyright drift between `AppInfo` and plist | Single source of truth decided in Phase 4; grep for stragglers |
| XcodeGen unavailable / unapproved install | Phase 0 stop-and-ask; no hand-written `.xcodeproj` fallback without approval |
| Tests leak into real user state | Test flavour bundle ID + temp directory + seeded defaults only; assert isolation in Phase 5 |
