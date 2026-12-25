import Darwin
import Foundation

public final class TaskController {
  private let environmentProvider: BaseEnvironmentProviding
  private let clock: Clock
  private let pollInterval: DispatchTimeInterval
  private let killGrace: TimeInterval
  private let pollQueue: DispatchQueue

  /// Production defaults: the process `environ`, wall clock, 300 ms poll
  /// interval, 3 s kill grace, polling on the main queue. Tests inject
  /// a fake environment/clock and shorter intervals so they don't wait
  /// on wall-clock defaults.
  public init(
    environmentProvider: BaseEnvironmentProviding = ProcessEnvironmentProvider(),
    clock: Clock = SystemClock(),
    pollInterval: DispatchTimeInterval = .milliseconds(300),
    killGrace: TimeInterval = 3,
    pollQueue: DispatchQueue = .main
  ) {
    self.environmentProvider = environmentProvider
    self.clock = clock
    self.pollInterval = pollInterval
    self.killGrace = killGrace
    self.pollQueue = pollQueue
  }

  public private(set) var isRunning = false

  /// When the current run started, for the elapsed-time display.
  /// `nil` while no task is running.
  public private(set) var startedAt: Date?

  /// Called on the main queue whenever the running state changes.
  public var onStateChange: ((Bool) -> Void)?

  /// The shell's PID. The shell is spawned as a session leader, so its
  /// PID is also the process group ID of the *entire* task tree: every
  /// non-interactive descendant inherits the group, and
  /// `kill(-pid, sig)` reaches the shell and all of its children.
  private var shellPid: pid_t?

  /// Once `stop()` sends SIGTERM, the group is escalated to SIGKILL
  /// after this deadline (task members may ignore TERM).
  private var killGraceDeadline: Date?

  /// Polls the task group: reaps the shell, detects group completion,
  /// and performs the TERM → KILL escalation.
  private var pollTimer: DispatchSourceTimer?

  /// Runs the (multi-line) shell command via `/bin/sh`, capturing its
  /// output to `logFile`. The given environment variables are set in the
  /// child on top of the app's own environment.
  ///
  /// The shell is spawned with `POSIX_SPAWN_SETSID` (a Darwin
  /// `posix_spawnattr_setflags` extension), making it a new session and
  /// process group leader: PGID == PID. That single PID is the handle on
  /// the whole task tree, which is what makes stopping the group — rather
  /// than just the shell — both possible and safe.
  public func start(logFile: URL, command: String, environment: [EnvVar] = []) throws {
    guard !isRunning else {
      throw TaskError.alreadyRunning
    }

    // `wait` (no args) blocks until every background job the shell
    // started has finished, so the shell's lifetime matches the
    // task's. No-op when the command spawns no background jobs.
    let wrapped = command + "\nwait"

    // The file must already exist (LogManager.rotateForStart creates it).
    let handle = try FileHandle(forWritingTo: logFile)
    handle.seekToEndOfFile()
    let logFD = handle.fileDescriptor

    var acts: posix_spawn_file_actions_t? = nil
    guard posix_spawn_file_actions_init(&acts) == 0 else {
      throw TaskError.spawnFailed(errno)
    }
    posix_spawn_file_actions_adddup2(&acts, logFD, 1)
    posix_spawn_file_actions_adddup2(&acts, logFD, 2)

    var attr: posix_spawnattr_t? = nil
    guard posix_spawnattr_init(&attr) == 0 else {
      posix_spawn_file_actions_destroy(&acts)
      throw TaskError.spawnFailed(errno)
    }
    defer {
      posix_spawnattr_destroy(&attr)
      posix_spawn_file_actions_destroy(&acts)
    }
    guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID)) == 0 else {
      throw TaskError.spawnFailed(errno)
    }

    var cargv: [UnsafeMutablePointer<CChar>?] =
      ["/bin/sh", "-c", wrapped].map { $0.withCString { strdup($0) } } + [nil]

    // The app's environment with the profile's variables applied on top.
    let envp = Self.spawnEnvironment(overriding: environment, base: environmentProvider.entries)

    var pid: pid_t = 0
    let status = posix_spawn(&pid, "/bin/sh", &acts, &attr, &cargv, envp)
    // posix_spawn has already copied the strings into the child, so the
    // temporary C strings can be released.
    for p in envp {
      if let p {
        free(p)
      }
    }
    guard status == 0 else {
      throw TaskError.spawnFailed(status)
    }

    shellPid = pid
    killGraceDeadline = nil
    isRunning = true
    startedAt = clock.now
    startPollTimer()
    onStateChange?(true)
  }

  /// Builds the child's environment: the app's current environment with
  /// the profile's variables applied in order, so a later entry — including
  /// a profile entry — overrides an earlier one. Entries whose name is
  /// empty or contains `=` are skipped.
  /// `base` defaults to the process's current `environ` (read at call
  /// time), so the historical single-argument call keeps its meaning;
  /// `start()` passes the injected provider's entries instead.
  static func spawnEnvironment(
    overriding vars: [EnvVar], base: [String] = ProcessEnvironmentProvider().entries
  ) -> [UnsafeMutablePointer<CChar>?] {
    var entries = base
    for entry in vars where !entry.name.isEmpty && !entry.name.contains("=") {
      entries.removeAll { $0 == entry.name || $0.hasPrefix(entry.name + "=") }
      entries.append("\(entry.name)=\(entry.value)")
    }
    return entries.map { strdup($0) } + [nil]
  }

  /// Sends SIGTERM to the whole task group. If the group is still alive
  /// after the grace period, the poll timer escalates to SIGKILL.
  public func stop() {
    guard isRunning, let pid = shellPid else { return }
    kill(-pid, SIGTERM)
    killGraceDeadline = clock.now.addingTimeInterval(killGrace)
  }

  /// SIGKILLs the whole task group without a grace period. Called when the
  /// app is quitting, where `stop()`'s TERM → KILL escalation can no
  /// longer run.
  public func killGroup() {
    guard isRunning, let pid = shellPid else { return }
    kill(-pid, SIGKILL)
    finishRun()
  }

  // MARK: - Group polling

  private func startPollTimer() {
    let timer = DispatchSource.makeTimerSource(queue: pollQueue)
    timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval)
    timer.setEventHandler { [weak self] in
      self?.tick()
    }
    timer.resume()
    pollTimer = timer
  }

  /// Runs on the main queue. Reaps the shell so it can't linger as a
  /// zombie, ends the run when the group is empty, and escalates
  /// TERM → KILL once the grace deadline has passed.
  private func tick() {
    guard isRunning, let pid = shellPid else {
      cancelPollTimer()
      return
    }

    var status: Int32 = 0
    _ = waitpid(pid, &status, WNOHANG)

    // The group being empty (ESRCH) means the whole tree is gone — the
    // correct "done" signal even when the shell itself exited early
    // while its background children kept running.
    if kill(-pid, 0) != 0 {
      finishRun()
      return
    }

    if let deadline = killGraceDeadline, clock.now >= deadline {
      kill(-pid, SIGKILL)
      killGraceDeadline = nil
    }
  }

  private func finishRun() {
    cancelPollTimer()
    shellPid = nil
    killGraceDeadline = nil
    startedAt = nil
    isRunning = false
    onStateChange?(false)
  }

  private func cancelPollTimer() {
    pollTimer?.cancel()
    pollTimer = nil
  }
}

/// Errors from starting a task.
public enum TaskError: LocalizedError {
  case alreadyRunning
  case spawnFailed(Int32)

  public var errorDescription: String? {
    switch self {
    case .alreadyRunning:
      return "The task is already running."
    case .spawnFailed(let code):
      return "Failed to start the task (posix_spawn error \(code))."
    }
  }
}
