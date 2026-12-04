import AppKit

/// The right-hand side of the profiles window: a monospaced editor for the
/// selected profile's task command, with an `EnvVarEditorView` for its
/// environment variables below it. Future per-profile sections are added
/// here as siblings of those two.
///
/// The pane holds no profile state of its own: the parent loads a profile
/// with `show(profile:)` and writes back whatever the sections report
/// through `onCommandChanged` / `onEnvironmentChanged`.
final class ProfileEditorPane: NSView, NSTextViewDelegate {

    /// Loads a profile into the editor sections. The command load is
    /// programmatic, so it does not fire `onCommandChanged`. First commits the
    /// profile being shown (pruning any fully blank environment rows), so a row
    /// the user added but never filled in is not persisted. If the pane is
    /// already showing this profile, its sections are in sync with the model
    /// (edits are written live), so no reload is needed — which also avoids
    /// re-loading a stale copy of the profile's rows.
    func show(profile: TaskProfile) {
        commit()
        guard displayedProfileID != profile.id else { return }
        displayedProfileID = profile.id
        isLoadingCommand = true
        commandTextView.string = profile.command
        isLoadingCommand = false
        envEditor.rows = profile.environment
    }

    /// Prunes any fully blank environment rows and reports the result
    /// attributed to the profile currently shown. Called before a new profile
    /// is loaded (`show(profile:)`) and when the window closes, so a row the
    /// user added but never filled in is not persisted.
    func commit() {
        guard let id = displayedProfileID else { return }
        if envEditor.pruneBlankRows() {
            onEnvironmentChanged?(id, envEditor.rows)
        }
    }

    /// Fires with the editor's text whenever the user edits it.
    var onCommandChanged: ((String) -> Void)?

    /// Fires with the id of the profile currently shown and the full
    /// environment row array after the user edits the environment table (add,
    /// delete, or field commit) or when blank rows are pruned on `commit()`.
    /// Attributing the rows to a profile id (rather than the list selection)
    /// keeps writes correct while the selection moves ahead of the pane.
    var onEnvironmentChanged: ((UUID, [EnvVar]) -> Void)?

    /// The id of the profile currently loaded into the sections, if any.
    private var displayedProfileID: UUID?

    /// Guards against reporting the command while `show(profile:)` loads
    /// it programmatically.
    private var isLoadingCommand = false

    private let commandTextView: NSTextView
    private let envEditor: EnvVarEditorView

    override init(frame frameRect: NSRect) {
        let commandScroll = NSScrollView()
        commandScroll.hasVerticalScroller = true
        commandScroll.borderType = .bezelBorder

        let editor = NSTextView()
        editor.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.isEditable = true
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = true
        editor.backgroundColor = NSColor.textBackgroundColor
        // Keep the script literal: no smart quotes, dashes, or replacements.
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        commandScroll.documentView = editor

        let label = NSTextField(labelWithString: "Task scripts are run with /bin/sh. Scripts can be multi-line.")
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = NSColor.secondaryLabelColor

        let envLabel = NSTextField(labelWithString: "You can add environment variables to pass to the task.")
        envLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        envLabel.textColor = NSColor.secondaryLabelColor

        let envEditor = EnvVarEditorView()

        self.commandTextView = editor
        self.envEditor = envEditor

        super.init(frame: frameRect)

        for view in [label, commandScroll, envLabel, envEditor] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            commandScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            commandScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            commandScroll.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
            // Ten lines of the 12pt monospaced editor, plus the bezel.
            commandScroll.heightAnchor.constraint(equalToConstant: 146),
            envLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            envLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            envLabel.topAnchor.constraint(equalTo: commandScroll.bottomAnchor, constant: 12),

            envEditor.leadingAnchor.constraint(equalTo: leadingAnchor),
            envEditor.trailingAnchor.constraint(equalTo: trailingAnchor),
            envEditor.topAnchor.constraint(equalTo: envLabel.bottomAnchor, constant: 8),
            envEditor.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        editor.delegate = self
        envEditor.onRowsChanged = { [weak self] rows in
            guard let self, let id = self.displayedProfileID else { return }
            self.onEnvironmentChanged?(id, rows)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Reports the editor's text as the user types.
    func textDidChange(_ notification: Notification) {
        guard !isLoadingCommand else { return }
        onCommandChanged?(commandTextView.string)
    }
}
