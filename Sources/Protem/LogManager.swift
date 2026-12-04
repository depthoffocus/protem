import Foundation

final class LogManager {
    /// How the previous run's log is handled when the task starts:
    /// leave it in place, archive it (keeping up to N old logs), or
    /// discard it.
    enum RotationMode: Int {
        case none = 0
        case keepOne = 1
        case keepTwo = 2
        case keepThree = 3
        /// Discard the previous run's log without archiving it. Raw value
        /// 4 (not 3) so preferences stored by earlier versions stay valid.
        case reset = 4
    }

    private static let defaultsKey = "logRotationMode"
    private static let defaultMode: RotationMode = .keepThree

    private let directory: URL
    var currentLogURL: URL { directory.appendingPathComponent("task.log") }

    /// The rotation preference. Defaults to `.keepThree` until the user picks
    /// a different option in the menu.
    var rotationMode: RotationMode {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: Self.defaultsKey) != nil else {
                return Self.defaultMode
            }
            return RotationMode(rawValue: defaults.integer(forKey: Self.defaultsKey)) ?? Self.defaultMode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultsKey) }
    }

    init() {
        // The dev build writes to `~/Library/Logs/Protem-dev` so its log
        // output doesn't clash with the production app's
        // `~/Library/Logs/Protem` (see AppInfo).
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("Logs/\(AppInfo.baseName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Prepares the log for a new run and returns it, honoring
    /// `rotationMode`: `.none` leaves the existing log in place (created if
    /// missing); `.reset` deletes it without archiving; the keep modes
    /// rotate it into a `task-<timestamp>.log` archive and then prune
    /// archives so at most N old logs remain. In every mode except `.none`
    /// the returned log is fresh and empty.
    func rotateForStart() throws -> URL {
        let fm = FileManager.default

        switch rotationMode {
        case .none:
            if !fm.fileExists(atPath: currentLogURL.path) {
                fm.createFile(atPath: currentLogURL.path, contents: nil)
            }
            return currentLogURL

        case .reset:
            if fm.fileExists(atPath: currentLogURL.path) {
                try fm.removeItem(at: currentLogURL)
            }
            fm.createFile(atPath: currentLogURL.path, contents: nil)
            return currentLogURL

        case .keepOne, .keepTwo, .keepThree:
            if fm.fileExists(atPath: currentLogURL.path) {
                let fmt = DateFormatter()
                fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let archive = directory.appendingPathComponent("task-\(fmt.string(from: Date())).log")
                try fm.moveItem(at: currentLogURL, to: archive)
            }
            fm.createFile(atPath: currentLogURL.path, contents: nil)
            pruneOldLogs(keeping: rotationMode.rawValue)
            return currentLogURL
        }
    }

    /// Removes the oldest archives beyond `keeping` so at most `keeping`
    /// old logs remain. Archive names encode a timestamp, so lexicographic
    /// order equals chronological order.
    private func pruneOldLogs(keeping: Int) {
        let fm = FileManager.default
        guard keeping > 0 else { return }
        let archives: [URL]
        do {
            archives = try fm.contentsOfDirectory(at: directory,
                                                  includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("task-") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return
        }
        let excess = archives.count - keeping
        guard excess > 0 else { return }
        for url in archives.prefix(excess) {
            try? fm.removeItem(at: url)
        }
    }
}
