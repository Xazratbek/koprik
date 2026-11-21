import Foundation
import Testing
@testable import KoprikKit

/// Closing Steam's window on the Mac quits Steam, instead of the window
/// coming straight back (B37 in docs/SINOV.md).
@Suite struct SteamWindowTests {
    /// Holds the watch so `#expect` can call it: the macro cannot call a mutating method.
    private final class Watch {
        var value = SteamWindowWatch()
        func closed(_ steam: URL, _ bottle: UUID) -> Bool {
            value.windowWasClosed(steamDirectory: steam, bottle: bottle)
        }
    }

    private func makeSteam(_ scratch: Scratch) throws -> URL {
        let steam = scratch.root.appending(path: "Steam", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: steam.appending(path: "logs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: steam.appending(path: "dumps"), withIntermediateDirectories: true)
        return steam
    }

    private func append(_ text: String, to steam: URL) throws {
        let log = steam.appending(path: "logs/steamui_html.txt")
        if !FileManager.default.fileExists(atPath: log.path) {
            try Data().write(to: log)
        }
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private let restart = """
    [2026-11-18 18:13:52] Restart webhelper process, counter 2
    [2026-11-18 18:13:52] Shutting down webhelper process 2684
    [2026-11-18 18:13:52] Started webhelper process 980

    """

    @Test func aRestartAfterTheFirstLookMeansTheWindowWasClosed() throws {
        let scratch = try Scratch()
        let steam = try makeSteam(scratch)
        let bottle = UUID()
        let watch = Watch()
        // Restarts from before Ko'prik was watching are not acted on.
        try append(restart, to: steam)
        #expect(!watch.closed(steam, bottle))

        try append("[2026-11-18 18:20:00] BrowserReady: handle:65536\n", to: steam)
        #expect(!watch.closed(steam, bottle))

        try append(restart, to: steam)
        #expect(watch.closed(steam, bottle))
        // Each restart counts once.
        #expect(!watch.closed(steam, bottle))
    }

    @Test func aCrashDumpOfTheWindowMeansItCrashedInstead() throws {
        let scratch = try Scratch()
        let steam = try makeSteam(scratch)
        let bottle = UUID()
        let watch = Watch()
        try append("[2026-11-18 18:00:00] Started webhelper process 396\n", to: steam)
        _ = watch.closed(steam, bottle)

        // An old report of the window process explains nothing.
        let old = steam.appending(path: "dumps/crash_steamwebhelper.exe_20261117135341_1.dmp")
        try Data("old".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: old.path)
        // Nor does a fresh one of the client itself.
        try Data("client".utf8).write(to: steam.appending(path: "dumps/crash_steam.exe_20261118181352_1.dmp"))
        try append(restart, to: steam)
        #expect(watch.closed(steam, bottle))

        try Data("fresh".utf8).write(to: steam.appending(path: "dumps/crash_steamwebhelper.exe_20261118181400_1.dmp"))
        try append(restart, to: steam)
        #expect(!watch.closed(steam, bottle))
    }

    @Test func aLineStillBeingWrittenIsReadWhenItIsComplete() throws {
        let scratch = try Scratch()
        let steam = try makeSteam(scratch)
        let bottle = UUID()
        let watch = Watch()
        _ = watch.closed(steam, bottle)

        try append("[2026-11-18 18:13:52] Restart webhel", to: steam)
        #expect(!watch.closed(steam, bottle))
        try append("per process, counter 2\n", to: steam)
        #expect(watch.closed(steam, bottle))
    }

    @Test func aNewLogAndAForgottenBottleStartOver() throws {
        let scratch = try Scratch()
        let steam = try makeSteam(scratch)
        let bottle = UUID()
        let watch = Watch()
        try append(String(repeating: "[2026-11-18 12:00:00] BrowserReady: handle:65536\n", count: 20), to: steam)
        _ = watch.closed(steam, bottle)

        // Steam began a shorter log: all of it is new.
        let log = steam.appending(path: "logs/steamui_html.txt")
        try Data(restart.utf8).write(to: log)
        #expect(watch.closed(steam, bottle))

        // Once Steam has stopped, the next run starts from where its log ends.
        watch.value.forget(bottle)
        try append(restart, to: steam)
        #expect(!watch.closed(steam, bottle))
    }

    @Test func steamIsQuitOnlyWhenNothingElseRuns() {
        let wine: Set<String> = ["services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "explorer.exe", "rpcss.exe", "lsass.exe"]
        let steam = wine.union(["steam.exe", "steamservice.exe", "steamwebhelper.exe", "start.exe", "tasklist.exe"])
        #expect(Launcher.canQuitSteam(running: steam))
        // A game keeps Steam running.
        #expect(!Launcher.canQuitSteam(running: steam.union(["nfs13.exe"])))
        // Steam is not running at all.
        #expect(!Launcher.canQuitSteam(running: wine))
    }

    @Test func aBottleHasOneWatcherAtATime() throws {
        let scratch = try Scratch()
        let directory = scratch.root.appending(path: "bottle", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bottle = Bottle(config: BottleConfig(name: "B", engineID: "e"), directory: directory)
        #expect(!BottleWatcher.isRunning(for: bottle))

        // A watcher holds the lock for as long as it runs.
        let descriptor = open(BottleWatcher.lockFile(of: bottle).path, O_RDWR | O_CREAT, 0o644)
        #expect(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
        #expect(BottleWatcher.isRunning(for: bottle))
        close(descriptor)
        #expect(!BottleWatcher.isRunning(for: bottle))
    }

    @Test func noWatcherIsStartedWithoutAProgramToRunIt() throws {
        let scratch = try Scratch()
        let directory = scratch.root.appending(path: "bottle", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory.appending(path: "prefix/drive_c/Program Files (x86)/Steam"), withIntermediateDirectories: true)
        try Data().write(to: directory.appending(path: "prefix/drive_c/Program Files (x86)/Steam/steam.exe"))
        let bottle = Bottle(config: BottleConfig(name: "B", engineID: "e"), directory: directory)
        #expect(BottleWatcher.executable == nil)
        BottleWatcher.ensureRunning(for: bottle)
        #expect(!FileManager.default.fileExists(atPath: bottle.logs.path))
    }

    @Test func theFullScreenHelperShipsWithKoprikKit() throws {
        let helper = try #require(Launcher.fullScreenHelper)
        let data = try Data(contentsOf: helper)
        // A Windows executable: "MZ", then a PE header for x86-64 (machine 0x8664).
        #expect(data.prefix(2) == Data("MZ".utf8))
        let offset = Int(data[0x3C]) | Int(data[0x3D]) << 8
        #expect(data[offset..<offset + 4] == Data("PE\0\0".utf8))
        #expect(data[offset + 4] == 0x64 && data[offset + 5] == 0x86)
    }

    @Test func tasklistOutputGivesProgramNames() {
        let output = """
        "services.exe","52","Console","1","0 K"
        "steam.exe","248","Console","1","0 K"
        err:module:something Wine wrote to the same log
        "SteamWebHelper.exe","980","Console","1","0 K"

        """
        #expect(Launcher.programNames(inTasklistCSV: output) == ["services.exe", "steam.exe", "steamwebhelper.exe"])
    }
}
