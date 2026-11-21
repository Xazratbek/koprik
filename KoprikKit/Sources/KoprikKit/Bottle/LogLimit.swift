import Darwin
import Foundation

/// Keeps a bottle's logs from filling the disk (B38 in docs/SINOV.md).
///
/// Wine's output goes to a log per launch, and every program the launch
/// starts writes to the same file, Steam's games included. Some programs
/// repeat an error every frame, and a Steam bottle running for days reached
/// tens of gigabytes. `WineRunner` opens logs for appending, so a log can be
/// cut while programs still write to it: past `maxFileBytes` it goes back to
/// its first `headBytes` (how the program started), with a line saying how
/// much was dropped, and new output follows (how it is doing now). Once the
/// folder passes `maxFolderBytes`, the oldest logs are deleted.
public enum LogLimit {
    public static let maxFileBytes: Int64 = 50 << 20
    public static let headBytes: Int64 = 5 << 20
    public static let maxFolderBytes: Int64 = 200 << 20
    /// A log written to more recently than this may still be open: deleting
    /// it would hide it while its programs go on filling the disk.
    static let openWindow: TimeInterval = 3600

    struct Limits {
        var maxFile = LogLimit.maxFileBytes
        var head = LogLimit.headBytes
        var maxFolder = LogLimit.maxFolderBytes
    }

    private struct LogFile {
        let url: URL
        let size: Int64
        let modified: Date
    }

    /// Cuts every log in `folder` that is over the limit, then deletes the
    /// oldest closed logs while the folder is over its own.
    public static func enforce(in folder: URL, now: Date = .now) {
        enforce(in: folder, limits: Limits(), now: now)
    }

    static func enforce(in folder: URL, limits: Limits, now: Date = .now) {
        for log in logs(in: folder) where log.size > limits.maxFile {
            cut(log.url, keeping: limits.head, size: log.size, limit: limits.maxFile)
        }
        var total = logs(in: folder).reduce(0) { $0 + $1.size }
        for log in logs(in: folder).sorted(by: { $0.modified < $1.modified }) where total > limits.maxFolder {
            guard now.timeIntervalSince(log.modified) > openWindow else { continue }
            try? FileManager.default.removeItem(at: log.url)
            total -= log.size
        }
    }

    private static func logs(in folder: URL) -> [LogFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard url.pathExtension == "log",
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { return nil }
            return LogFile(url: url, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast)
        }
    }

    /// Cuts a log back to its first `head` bytes, ending on a whole line,
    /// and notes what was dropped.
    private static func cut(_ log: URL, keeping head: Int64, size: Int64, limit: Int64) {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return }
        let start = (try? handle.read(upToCount: Int(head))) ?? Data()
        try? handle.close()
        let keep = start.lastIndex(of: UInt8(ascii: "\n")).map { Int64($0 - start.startIndex + 1) } ?? 0
        guard truncate(log.path, off_t(keep)) == 0 else { return }
        let dropped = max(size - keep, 0)
        let note = "\n--- Ko'prik: \(dropped >> 20) MB (\(dropped) bytes) of output dropped here; a log is cut back once it passes \(limit >> 20) MB ---\n\n"
        let descriptor = open(log.path, O_WRONLY | O_APPEND)
        guard descriptor >= 0 else { return }
        _ = note.withCString { write(descriptor, $0, strlen($0)) }
        close(descriptor)
    }
}
