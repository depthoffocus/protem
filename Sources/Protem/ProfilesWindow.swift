import AppKit

/// An environment-variable name/value pair set before the task command runs.
struct EnvVar: Codable, Equatable {
    var name: String
    var value: String
}

/// A task-command profile: a named, multi-line shell command that runs via
/// `/bin/sh`. The active profile's command is what the app runs when the
/// task starts.
struct TaskProfile: Codable, Equatable {
    var id: UUID
    var name: String
    var command: String
    /// Environment variables set before the command runs, in order; a later
    /// entry with the same name overrides earlier ones.
    var environment: [EnvVar]
    /// The base SF Symbol shown for this profile in the profile list and,
    /// while its task runs, in the menu bar (see `ProfileIcons`).
    var iconSymbol: String

    init(name: String, command: String) {
        self.id = UUID()
        self.name = name
        self.command = command
        self.environment = []
        self.iconSymbol = ProfileIcons.defaultSymbol
    }

    /// Profiles saved before `environment` and `iconSymbol` existed lack
    /// the keys, so decode them as optional rather than failing to load
    /// them.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        command = try container.decode(String.self, forKey: .command)
        environment = try container.decodeIfPresent([EnvVar].self, forKey: .environment) ?? []
        iconSymbol = try container.decodeIfPresent(String.self, forKey: .iconSymbol)
            ?? ProfileIcons.defaultSymbol
    }
}

/// A window for editing multiple task-command profiles, modeled on the
/// Profiles panel of Terminal.app. The left sidebar lists the
/// profiles; below it a [+] button adds a profile, a [−] button removes one,
/// and an "Activate" button makes the selected profile the one the app will
/// use (marked with a checkmark in the list). Double-click a profile in the
/// list to rename it.
///
/// The command of the selected profile is edited in the monospaced editor on
/// the right. Edits are saved immediately as you type, so there are no
/// Save/Cancel buttons.
final class ProfilesWindow: NSObject, NSWindowDelegate {
    private static let profilesKey = "taskProfiles"
    private static let activeKey = "activeProfileID"

    /// The command used by a newly created (or the default) profile.
    static let defaultCommand = ""

    private let window: NSWindow
    private let listView: ProfileListView
    private let editorPane: ProfileEditorPane

    /// All profiles, in display order.
    private var profiles: [TaskProfile]
    /// The id of the profile the app will use, if any.
    private var activeProfileID: UUID?

    /// The command of the active profile (falls back to the first profile,
    /// then to `defaultCommand`).
    var command: String {
        if let id = activeProfileID, let profile = profiles.first(where: { $0.id == id }) {
            return profile.command
        }
        return profiles.first?.command ?? Self.defaultCommand
    }

    /// The environment variables of the active profile (falls back to the
    /// first profile, like `command`).
    var environment: [EnvVar] {
        if let id = activeProfileID, let profile = profiles.first(where: { $0.id == id }) {
            return profile.environment
        }
        return profiles.first?.environment ?? []
    }

    /// The id of the active profile, if any.
    var activeID: UUID? { activeProfileID }

    /// Fires when the menu-bar icon may have changed: the active profile
    /// changed, a profile was deleted, or a profile's icon changed.
    var onStateChanged: (() -> Void)?

    /// The name of the active profile (falls back to the first profile, then
    /// to "Default").
    var activeProfileName: String {
        if let id = activeProfileID, let profile = profiles.first(where: { $0.id == id }) {
            return profile.name
        }
        return profiles.first?.name ?? "Default"
    }

    /// The name of the profile with the given id, or nil if it no longer
    /// exists (e.g. it was deleted).
    func name(forID id: UUID) -> String? {
        profiles.first(where: { $0.id == id })?.name
    }

    /// The icon symbol of the active profile (falls back to the first
    /// profile, then to the default icon).
    var activeIconSymbol: String {
        if let id = activeProfileID, let profile = profiles.first(where: { $0.id == id }) {
            return profile.iconSymbol
        }
        return profiles.first?.iconSymbol ?? ProfileIcons.defaultSymbol
    }

    /// The icon symbol of the profile with the given id, or nil if it no
    /// longer exists (e.g. it was deleted).
    func iconSymbol(forID id: UUID) -> String? {
        profiles.first(where: { $0.id == id })?.iconSymbol
    }

    override init() {
        // Load stored state first so the UI can be seeded with it.
        let defaults = UserDefaults.standard
        var loadedProfiles: [TaskProfile] = []
        if let data = defaults.data(forKey: Self.profilesKey),
           let decoded = try? JSONDecoder().decode([TaskProfile].self, from: data) {
            loadedProfiles = decoded
        }
        if loadedProfiles.isEmpty {
            loadedProfiles = [TaskProfile(name: "Default", command: Self.defaultCommand)]
        }
        var loadedActiveID: UUID?
        if let idString = defaults.string(forKey: Self.activeKey),
           let id = UUID(uuidString: idString) {
            loadedActiveID = id
        }
        if loadedActiveID == nil || !loadedProfiles.contains(where: { $0.id == loadedActiveID }) {
            loadedActiveID = loadedProfiles.first?.id
        }

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 460),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "Task Profiles"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 500, height: 390)

        // Sidebar: the profile list and its +/−/Activate buttons.
        let listView = ProfileListView()

        // Vertical separator between the sidebar and the editor.
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        // Right-hand editor: the task command and the environment
        // variables of the selected profile.
        let editorPane = ProfileEditorPane()

        let content = NSView()
        for view in [listView, separator, editorPane] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // Sidebar
            listView.widthAnchor.constraint(equalToConstant: 190),
            listView.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            listView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            listView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            // Separator
            separator.leadingAnchor.constraint(equalTo: listView.trailingAnchor, constant: 10),
            separator.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            separator.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            separator.widthAnchor.constraint(equalToConstant: 1),
            // Editor
            editorPane.leadingAnchor.constraint(equalTo: separator.trailingAnchor, constant: 10),
            editorPane.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            editorPane.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            editorPane.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])

        self.window = win
        self.listView = listView
        self.editorPane = editorPane
        self.profiles = loadedProfiles
        self.activeProfileID = loadedActiveID

        super.init()

        listView.onSelectionChanged = { [weak self] id in
            guard let self, let id,
                  let row = self.profiles.firstIndex(where: { $0.id == id }) else { return }
            self.editorPane.show(profile: self.profiles[row])
        }
        listView.onProfilesChanged = { [weak self] newProfiles in
            guard let self else { return }
            self.profiles = newProfiles
            self.persist()
        }
        listView.onAddClicked = { [weak self] in
            guard let self else { return }
            let newProfile = TaskProfile(name: self.uniqueProfileName(), command: Self.defaultCommand)
            self.profiles.append(newProfile)
            self.persist()
            self.listView.profiles = self.profiles
            self.listView.select(row: self.profiles.count - 1)
        }
        listView.onRemoveClicked = { [weak self] id in
            guard let self, self.profiles.count > 1,
                  let row = self.profiles.firstIndex(where: { $0.id == id }) else { return }
            self.profiles.remove(at: row)
            if self.activeProfileID == id {
                self.activeProfileID = self.profiles.first?.id
            }
            self.persist()
            self.listView.profiles = self.profiles
            self.listView.activeProfileID = self.activeProfileID
            self.listView.select(row: min(row, self.profiles.count - 1))
            self.onStateChanged?()
        }
        listView.onActivateClicked = { [weak self] id in
            guard let self else { return }
            self.activeProfileID = id
            self.persist()
            self.listView.activeProfileID = id
            self.onStateChanged?()
        }
        listView.onIconChanged = { [weak self] id, symbol in
            guard let self,
                  let row = self.profiles.firstIndex(where: { $0.id == id }) else { return }
            self.profiles[row].iconSymbol = symbol
            self.persist()
            self.onStateChanged?()
        }

        editorPane.onCommandChanged = { [weak self] command in
            guard let self else { return }
            let row = self.listView.selectedRow
            guard self.profiles.indices.contains(row) else { return }
            self.profiles[row].command = command
            self.persist()
        }
        editorPane.onEnvironmentChanged = { [weak self] id, rows in
            guard let self,
                  let row = self.profiles.firstIndex(where: { $0.id == id }) else { return }
            self.profiles[row].environment = rows
            self.persist()
        }

        win.contentView = content
        win.center()
        win.delegate = self

        // Push the loaded state into the sidebar, then make the initial
        // selection, which loads the first profile into the editor.
        listView.profiles = loadedProfiles
        listView.activeProfileID = loadedActiveID
        let initialRow = activeProfileID.flatMap { id in loadedProfiles.firstIndex { $0.id == id } } ?? 0
        if loadedProfiles.indices.contains(initialRow) {
            listView.select(row: initialRow)
        }

        Self.installEditMenuIfNeeded()
    }

    /// The app is a menu-bar accessory with no main menu, so the standard
    /// commands have no menu items whose key equivalents would fire them.
    /// Installing a minimal menu makes cut/copy/paste work in the editor and
    /// ⌘W close the key window (the log viewer or this one). The menu itself
    /// is never displayed; it only serves the responder chain.
    private static func installEditMenuIfNeeded() {
        let app = NSApplication.shared
        guard app.mainMenu == nil else { return }

        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))

        let mainMenu = NSMenu()
        for menu in [fileMenu, editMenu] {
            let item = NSMenuItem()
            item.submenu = menu
            mainMenu.addItem(item)
        }
        app.mainMenu = mainMenu
    }

    /// Opens (or refocuses) the window, selecting the active profile (or the
    /// first one) if nothing is currently selected.
    func show() {
        if listView.selectedRow < 0 {
            let row = activeProfileID.flatMap { id in profiles.firstIndex { $0.id == id } } ?? 0
            if profiles.indices.contains(row) {
                listView.select(row: row)
            }
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - NSWindowDelegate

    /// When the window closes, prune any fully blank environment rows of the
    /// profile being shown so they are not persisted.
    func windowWillClose(_ notification: Notification) {
        editorPane.commit()
    }

    // MARK: - Helpers

    /// The first "Profile N" name not already used, so deleting a profile
    /// and adding a new one can reuse the freed number.
    private func uniqueProfileName() -> String {
        var n = 1
        while profiles.contains(where: { $0.name == "Profile \(n)" }) {
            n += 1
        }
        return "Profile \(n)"
    }

    /// Writes the profiles and the active id to `UserDefaults`.
    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.profilesKey)
        }
        if let activeID = activeProfileID {
            defaults.set(activeID.uuidString, forKey: Self.activeKey)
        } else {
            defaults.removeObject(forKey: Self.activeKey)
        }
    }
}
