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

## Building and running

- `swift build` must run **unsandboxed**: SwiftPM's internal `sandbox-exec` (used for manifest compilation) is blocked by the terminal sandbox, so sandboxed builds fail with `sandbox-exec: sandbox_apply: Operation not permitted`. This is an environment limitation, not a code problem.
- The linker warnings `search path '/Library/Developer/CommandLineTools/Developer/usr/lib' not found` (and the `.../Library/Frameworks` variant) are pre-existing and harmless; ignore them.
- Run with `swift run`

## Build flavors (dev vs prod)

- `./make-app.sh [dev|prod] [--universal]` (default `prod`) builds a release binary and wraps it in a .app bundle: `Protem.app` (`io.github.depthoffocus.protem`) or `Protem-dev.app` (`io.github.depthoffocus.protem.dev`). `--universal` builds a universal binary.
- **Keep the two flavors isolated so dev and prod can run side by side.** They are distinguished by `AppInfo.isDev` (any debug build, or a release build whose bundle ID ends in `.dev`, as set by `make-app.sh dev`), and that keeps their `UserDefaults` separate (different bundle identifiers) and their log directories separate (`AppInfo.baseName` → `Protem` vs `Protem-dev`). Don't hardcode the app or log names, or otherwise collapse the distinction between the flavors.

## Deployment target

- The package targets **macOS 14**. Check availability before using newer AppKit APIs.

## Checking unfamiliar AppKit APIs and syscalls

- If an AppKit API looks unfamiliar, verify it against the active SDK headers:

  `grep -rn <name> "$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers/"`

Example: `NSMenuItem.sectionHeader(title:)` is a macOS 14+ class factory for non-interactive section header items (ObjC: `sectionHeaderWithTitle:`,`NS_REFINED_FOR_SWIFT`; read-only `isSectionHeader` is set by the factory).

## Documentation

- Do **not** edit `README.md`: the user maintains it as a focused document for humans. Suggest any amendments in your final message so the user can update it themselves.
-
