import Foundation

final class LogManager {
    /// How the previous run's log is handled when the task starts:
    /// leave it in place, discard it, or archive it (keeping up to N old
    /// logs).
    enum RotationMode: Equatable {
        /// Leave the existing log in place; the new run overwrites it,
        /// so shorter tasks can share one log across runs.
        case none
        /// Discard the previous run's log without archiving it.
        case reset
        /// Archive the previous run's log, keeping at most `n` old logs.
        case keep(Int)

        /// The highest keep count offered in the menu.
        static let maxKeep = 10

        /// The number of old logs this mode keeps, or nil for the
        /// non-archiving modes.
        var keepCount: Int? {
            if case .keep(let n) = self { return n }
            return nil
        }

        var rawValue: Int {
            switch self {
            case .none: return 0
            case .reset: return -1
            case .keep(let n): return n
            }
        }

        /// Raw value -1 (not 4) for reset: earlier versions stored 4 for
        /// reset, and the getter remaps it, which frees 4 to mean
        /// "keep 4".
        init?(rawValue: Int) {
            switch rawValue {
            case 0: self = .none
            case -1: self = .reset
            case 1...: self = .keep(rawValue)
            default: return nil
            }
        }
    }

    private static let defaultsKey = "logRotationMode"
    private static let defaultMode: RotationMode = .keep(3)

    private let directory: URL
    var currentLogURL: URL { directory.appendingPathComponent("task.log") }

    /// The rotation preference. Defaults to `.keep(3)` until the user picks
    /// a different option in the menu.
    var rotationMode: RotationMode {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: Self.defaultsKey) != nil else {
                return Self.defaultMode
            }
            let stored = defaults.integer(forKey: Self.defaultsKey)
            // 4 meant reset in earlier versions (keep counts start at 1, so
            // 4 was unreachable as a keep count); remap it once.
            if stored == 4 {
                defaults.set(RotationMode.reset.rawValue, forKey: Self.defaultsKey)
                return .reset
            }
            return RotationMode(rawValue: stored) ?? Self.defaultMode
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

        case .keep(let n):
            if fm.fileExists(atPath: currentLogURL.path) {
                let fmt = DateFormatter()
                fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let archive = directory.appendingPathComponent("task-\(fmt.string(from: Date())).log")
                try fm.moveItem(at: currentLogURL, to: archive)
            }
            fm.createFile(atPath: currentLogURL.path, contents: nil)
            pruneOldLogs(keeping: n)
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
