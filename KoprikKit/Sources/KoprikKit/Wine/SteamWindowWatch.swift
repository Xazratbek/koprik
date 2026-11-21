import Darwin
import Foundation

/// Notices that the Steam client's window was closed from macOS.
///
/// Steam draws its window in a separate process, `steamwebhelper.exe`, which
/// the Mac shows as an app of its own ("Ko'prik Game"). Quitting that app
/// (Command-Q, or Quit in the Dock) ends only the window's process, and
/// `steam.exe`, still running without a window, starts it again within a
/// second: the window the user closed comes straight back (B37 in
/// docs/SINOV.md). `Launcher.quitSteamClient` then quits Steam properly.
///
/// Steam writes each such restart to `logs/steamui_html.txt` as "Restart
/// webhelper process". A restart with no fresh crash dump of the window's
/// process beside it means the window was closed, not that it crashed.
public struct SteamWindowWatch: Sendable {
    static let restartLine = "Restart webhelper process"
    /// How long before the previous look a crash dump may be dated and still explain a restart.
    static let crashDumpSlack: TimeInterval = 10

    private struct Look: Sendable {
        /// Bytes of the log already read, up to the end of its last complete line.
        var offset: UInt64
        var date: Date
    }

    private var looks: [UUID: Look] = [:]

    public init() {}

    /// Whether the Steam window of the bottle was closed since the last call.
    ///
    /// The first call for a bottle only notes where Steam's log ends, so
    /// restarts from before Ko'prik was watching are not acted on.
    public mutating func windowWasClosed(steamDirectory steam: URL, bottle: UUID, now: Date = .now) -> Bool {
        let log = steam.appending(path: "logs/steamui_html.txt")
        let size = ((try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        guard let previous = looks[bottle] else {
            looks[bottle] = Look(offset: size, date: now)
            return false
        }
        // Steam starts its log afresh now and then; all of a new one is unread.
        let start = size < previous.offset ? 0 : previous.offset
        let (lines, consumed) = Self.completeLines(of: log, from: start)
        looks[bottle] = Look(offset: start + consumed, date: now)
        guard lines.contains(Self.restartLine) else { return false }
        return !Self.hasCrashDump(in: steam, since: previous.date.addingTimeInterval(-Self.crashDumpSlack))
    }

    /// Forgets a bottle, for when its Steam is no longer running.
    public mutating func forget(_ bottle: UUID) {
        looks[bottle] = nil
    }

    /// The text of the whole lines from `offset` on, and how many bytes they
    /// take. A line Steam is still writing is left for the next look.
    private static func completeLines(of file: URL, from offset: UInt64) -> (String, UInt64) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return ("", 0) }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd(),
              let lastNewline = data.lastIndex(of: UInt8(ascii: "\n"))
        else { return ("", 0) }
        let whole = data[data.startIndex...lastNewline]
        return (String(decoding: whole, as: UTF8.self), UInt64(whole.count))
    }

    /// Whether Steam saved a crash report of its window's process since `date`.
    /// Steam names its reports like `crash_steam.exe_<time>_1.dmp`.
    static func hasCrashDump(in steam: URL, since date: Date) -> Bool {
        let dumps = steam.appending(path: "dumps", directoryHint: .isDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(at: dumps, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.contains { file in
            guard file.lastPathComponent.lowercased().contains("steamwebhelper") else { return false }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (modified ?? .distantPast) >= date
        }
    }
}
