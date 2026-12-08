# AGENTS.md

This repository contains Protem, a macOS menu-bar SwiftPM app that starts/stops long-running shell tasks and logs output to a rotating file, with a log-tailing viewer, and an editor for task profiles. 

## Key files:

The project root is the directory containing the file `AGENTS.md`. 

In Sources/Protem: 
- `AppDelegate.swift` is the menu
- `TaskController.swift` manages the long-running task process
- `LogManager.swift` manages log rotation
- `LogBuffer.swift` stores the log as complete lines
- `LogViewer.swift` provides a tailing log view, rendered from the LogBuffer
- `ProfilesWindow.swift` provides the profile editor

ProfilesWindow is composed of these main panes/views (class names mean source files):

```
ProfilesWindow          — owns [TaskProfile], activeID, persistence
├── ProfileListView     — sidebar: task profile list with add/remove/activate buttons
    └── IconPickerView — user can pick an icon for the task to show in the menu bar 
└── ProfileEditorPane   — container for the per-profile sections
    ├── command editor  — label + NSTextView
    └── EnvVarEditorView — name/value table, add button, EnvEditorCellView
```

## Log viewer architecture

LogViewer's text view renders a projection of a `LogBuffer`:

- The buffer holds complete lines — `LogLine { id, text }`, ids 
contiguous and monotonic, surviving `reset()` — plus the in-progress 
trailing line (`pending`) and any incomplete UTF-8 tail. 
- The viewer tracks `renderedFirstID` / `renderedLastID` / `committedLength` 
and does a full rebuild only when the buffer head moves (trim to 
20 000 lines, or reset).
- Per-line features should key off `LogLine.id` and should work for 
both the incremental and full-render paths.

## Targets

| Target              | Purpose                                                |
|---------------------|--------------------------------------------------------|
| `make build`        | Debug build                                            |
| `make run`          | Build and run the app (instead of `swift run`)        |
| `make app`          | Release build + `.app` bundle                          |
| `make app-dev`      | Dev Release build + `.app` bundle                      |
| `make format`       | Auto-format sources (`swift format --in-place`)        |
| `make lint`         | Check formatting without changes; non-zero exit on violations |
| `make clean`        | Remove `.build`                                        |
| `make help`         | List all targets (default goal)                        |

`make build` and `make run` have an `-unfiltered` variant (e.g. `make build-unfiltered`)
that shows raw tool output.

## Rules
- follow the indendation scheme used in the code.
- **Use the condensed targets by default.** They strip known-noise linker
  warnings and SwiftDriver "Command line:" dumps to save tokens, while
  preserving exit statuses: a non-zero exit means a real failure.
- **If a condensed build fails and the reason isn't obvious**, re-run the
  `-unfiltered` variant to see full diagnostics. Builds are incremental,
  so this is cheap.
- **Run `make lint`  before finishing** a task; run `make format` to fix issues. 
  If continuing with additional tasks, re-read any file that may have been changed.
- **The `.app` bundle is produced by `make-app.sh`** (invoked via
  `make app`); don't invoke the script directly unless debugging it.

## Build flavors (dev vs prod)

The `.app` can be built in a dev build (bundle identifier `io.github.depthoffocus.protem.dev`) or
a production build (`io.github.depthoffocus.protem`). Production builds are universal binaries.
- **Keep the two flavors isolated so dev and prod can run side by side.** They are distinguished by `AppInfo.isDev` (any debug build, or a release build whose bundle ID ends in `.dev`, as set by `make-app.sh dev`), and that keeps their `UserDefaults` separate (different bundle identifiers) and their log directories separate (`AppInfo.baseName` → `Protem` vs `Protem-dev`). Don't hardcode the app or log names, or otherwise collapse the distinction between the flavors.

## Deployment target

- The package targets **macOS 14**. Check availability before using newer AppKit APIs.

## Checking unfamiliar AppKit APIs and syscalls

- If an AppKit API looks unfamiliar, verify it against the active SDK headers:

  `grep -rn <name> "$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers/"`

Example: `NSMenuItem.sectionHeader(title:)` is a macOS 14+ class factory for non-interactive section header items (ObjC: `sectionHeaderWithTitle:`,`NS_REFINED_FOR_SWIFT`; read-only `isSectionHeader` is set by the factory).

## Documentation

- Do **not** edit `README.md`: the user maintains it as a focused document for humans. Suggest any amendments in your final message so the user can update it themselves.
