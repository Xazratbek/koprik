import Foundation
import Testing
@testable import KoprikKit

/// A bottle's logs stay within bounds while programs keep writing (B38 in docs/SINOV.md).
@Suite struct LogLimitTests {
    private let small = LogLimit.Limits(maxFile: 1000, head: 300, maxFolder: 1 << 30)

    private func folder(_ scratch: Scratch) throws -> URL {
        let logs = scratch.root.appending(path: "logs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs
    }

    private func lines(_ count: Int) -> String {
        (1...count).map { String(format: "line %04d: the same error, every frame\n", $0) }.joined()
    }

    @Test func aLogPastTheLimitKeepsItsStartAndSaysWhatWasDropped() throws {
        let scratch = try Scratch()
        let logs = try folder(scratch)
        let log = logs.appending(path: "game.log")
        try lines(60).write(to: log, atomically: true, encoding: .utf8)

        LogLimit.enforce(in: logs, limits: small)
        let text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.hasPrefix("line 0001"))
        #expect(!text.contains("line 0060"))
        #expect(text.contains("of output dropped here"))
        // Cut on a whole line.
        #expect(text.components(separatedBy: "\n").filter { $0.hasPrefix("line") }.allSatisfy { $0.hasSuffix("every frame") })
        let size = try FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int ?? .max
        #expect(size < 500)
    }

    @Test func logsWithinTheLimitAreLeftAlone() throws {
        let scratch = try Scratch()
        let logs = try folder(scratch)
        let log = logs.appending(path: "game.log")
        let text = lines(10)
        try text.write(to: log, atomically: true, encoding: .utf8)
        LogLimit.enforce(in: logs, limits: small)
        #expect(try String(contentsOf: log, encoding: .utf8) == text)
    }

    @Test func theOldestClosedLogsGoWhenTheFolderIsFull() throws {
        let scratch = try Scratch()
        let logs = try folder(scratch)
        let manager = FileManager.default
        let now = Date.now
        func make(_ name: String, hoursAgo: Double) throws -> URL {
            let url = logs.appending(path: name)
            try lines(20).write(to: url, atomically: true, encoding: .utf8)
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(-hoursAgo * 3600)], ofItemAtPath: url.path)
            return url
        }
        let oldest = try make("a.log", hoursAgo: 48)
        let older = try make("b.log", hoursAgo: 24)
        let recent = try make("c.log", hoursAgo: 2)
        // Possibly still open: never deleted, even over the limit.
        let open = try make("d.log", hoursAgo: 0.1)
        let notALog = logs.appending(path: "notes.txt")
        try Data(count: 5000).write(to: notALog)

        let size = Int64(lines(20).utf8.count)
        LogLimit.enforce(in: logs, limits: LogLimit.Limits(maxFile: 1 << 20, head: 300, maxFolder: size * 2), now: now)
        #expect(!manager.fileExists(atPath: oldest.path))
        #expect(!manager.fileExists(atPath: older.path))
        #expect(manager.fileExists(atPath: recent.path))
        #expect(manager.fileExists(atPath: open.path))
        #expect(manager.fileExists(atPath: notALog.path))
    }

    /// The point of opening logs for appending: a program still writing after
    /// a cut goes on after it, rather than at its old offset with a gap of zeros.
    @Test func aRunningProgramWritesAfterTheCut() async throws {
        let scratch = try Scratch()
        let engine = try await scratch.installFakeEngine()
        let go = scratch.root.appending(path: "go")
        try scratch.writeExecutable("""
        #!/bin/sh
        i=0
        while [ $i -lt 60 ]; do echo "line $i: the same error, every frame"; i=$((i+1)); done
        while [ ! -f "\(go.path)" ]; do sleep 0.05; done
        echo "after the cut"
        """, to: engine.wineBinary)
        let logs = try folder(scratch)
        let log = logs.appending(path: "game.log")
        let process = try WineRunner(engine: engine).launch(["game.exe"], environment: [:], logURL: log)

        let deadline = ContinuousClock.now + .seconds(10)
        while (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0 < 2000, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        LogLimit.enforce(in: logs, limits: small)
        try Data().write(to: go)
        #expect(await process.waitUntilExit() == 0)

        let data = try Data(contentsOf: log)
        #expect(!data.contains(0))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("of output dropped here"))
        #expect(text.hasSuffix("after the cut\n"))
        #expect(data.count < 600)
    }
}
