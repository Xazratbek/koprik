import Darwin
import Foundation

/// Looks after a running bottle from a process of its own, so it works
/// whether or not Ko'prik's window is open (games and Steam usually outlive
/// it). It keeps the bottle's logs within `LogLimit` and quits Steam when its
/// window was closed on the Mac (`SteamWindowWatch`).
///
/// The process is Ko'prik itself, the app or the command-line tool, started
/// with `command` and the bottle's folder as its arguments. One runs per
/// bottle, holding a lock on a file in the bottle's folder, and it ends once
/// the bottle has stopped.
public enum BottleWatcher {
    public static let command = "watch-bottle"

    /// The program that runs a watcher when given `command`. Set once at
    /// startup by the app and the command-line tool; while nil, as in tests,
    /// no watcher is started.
    nonisolated(unsafe) public static var executable: URL?

    /// A program takes a few seconds to bring a bottle up after the watcher starts.
    static let startGrace: Duration = .seconds(30)
    /// How often, in one-second ticks, the logs are measured. Notepad under
    /// `WINEDEBUG=+relay` wrote 13 MB/s, so a log can pass its limit by that
    /// much per tick before it is cut.
    static let logTicks = 2

    static func lockFile(of bottle: Bottle) -> URL {
        bottle.directory.appending(path: ".watcher.lock")
    }

    /// Starts a watcher for the bottle unless one is already running.
    public static func ensureRunning(for bottle: Bottle) {
        guard let executable, !isRunning(for: bottle) else { return }
        spawn(executable, arguments: [command, bottle.directory.path], log: bottle.newLogURL(label: "watcher"))
    }

    /// Whether a watcher holds the bottle's lock.
    static func isRunning(for bottle: Bottle) -> Bool {
        let descriptor = open(lockFile(of: bottle).path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        return false
    }

    /// Runs as the watcher for the bottle in `bottleDirectory` until the
    /// bottle stops. Returns at once when another watcher has it.
    public static func run(bottleDirectory: URL) async {
        // Bottles live in <root>/Bottles/<id>.
        let paths = AppPaths(root: bottleDirectory.deletingLastPathComponent().deletingLastPathComponent())
        guard let bottle = try? await BottleStore(paths: paths).bottle(bottleDirectory.lastPathComponent),
              let engine = try? await EngineStore(paths: paths).engine(id: bottle.config.engineID)
        else {
            note("No bottle or engine for \(bottleDirectory.path)")
            return
        }
        let descriptor = open(lockFile(of: bottle).path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return }
        defer { close(descriptor) }

        note("Watching \(bottle.name)")
        let launcher = Launcher(bottle: bottle, engine: engine)
        var steamWindow = SteamWindowWatch()
        var stoppedSince: ContinuousClock.Instant?
        var tick = 0
        while true {
            if tick % logTicks == 0 { LogLimit.enforce(in: bottle.logs) }
            tick += 1
            if BottleActivity.isRunning(bottle) {
                stoppedSince = nil
                if let steam = SteamLibrary.steamDirectory(in: bottle),
                   steamWindow.windowWasClosed(steamDirectory: steam, bottle: bottle.id) {
                    note("Steam's window was closed on the Mac; quitting Steam")
                    let quit = await launcher.quitSteamClient()
                    note(quit ? "Steam quit" : "Steam left running: another program runs in the bottle")
                }
            } else {
                steamWindow.forget(bottle.id)
                let since = stoppedSince ?? .now
                stoppedSince = since
                if ContinuousClock.now - since > startGrace {
                    LogLimit.enforce(in: bottle.logs)
                    note("Bottle stopped")
                    return
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static func note(_ message: String) {
        FileHandle.standardError.write(Data("\(Date.now.formatted(.iso8601)) \(message)\n".utf8))
    }

    /// Starts the watcher in a session of its own, with its output in `log`.
    private static func spawn(_ executable: URL, arguments: [String], log: URL) {
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let output = open(log.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard output >= 0 else { return }
        defer { close(output) }

        var attributes = posix_spawnattr_t(nil as OpaquePointer?)
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions = posix_spawn_file_actions_t(nil as OpaquePointer?)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, output, 2)

        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable.path, &actions, &attributes, argv, environ) == 0 else { return }
        // Reaped when it ends, so it does not linger as a zombie while the app runs.
        let child = pid
        Thread.detachNewThread {
            var status: Int32 = 0
            while waitpid(child, &status, 0) == -1 && errno == EINTR {}
        }
    }
}
