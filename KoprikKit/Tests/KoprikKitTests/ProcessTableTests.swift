import Darwin
import Foundation
import Testing
@testable import KoprikKit

@Suite struct ProcessTableTests {
    @Test func readsTheArgumentsOfAProcArgsRecord() {
        var record: [UInt8] = [3, 0, 0, 0]
        record += Array("/usr/bin/wine".utf8) + [0, 0, 0, 0]
        record += Array("C:\\windows\\system32\\svchost.exe".utf8) + [0] + Array("-k".utf8) + [0] + Array("Local".utf8) + [0]
        record += Array("HOME=/Users/me".utf8) + [0]
        #expect(ProcessTable.parseArguments(record[...]) == [#"C:\windows\system32\svchost.exe"#, "-k", "Local"])
        #expect(ProcessTable.parseArguments([1, 0][...]) == nil)
    }

    @Test func listsThisProcessWithItsFolderAndMemory() throws {
        let me = try #require(ProcessTable.entries().first { $0.pid == getpid() })
        #expect(!me.command.isEmpty)
        #expect(me.started <= Date.now.timeIntervalSince1970)
        #expect(ProcessTable.workingDirectory(of: getpid()) == Sandbox.realPath(FileManager.default.currentDirectoryPath))
        let usage = try #require(ProcessTable.usage(of: getpid()))
        #expect(usage.footprintBytes > 0 && usage.cpuNanoseconds > 0)
    }

    @Test func formatsElapsedTimeLikePs() {
        #expect(ProcessTable.elapsedText(5) == "00:05")
        #expect(ProcessTable.elapsedText(3_725) == "01:02:05")
        #expect(ProcessTable.elapsedText(2 * 86_400 + 3_725) == "2-01:02:05")
    }

    @Test func cpuUseIsMeasuredBetweenSamples() {
        let pid: pid_t = 999_001
        // Seen first: its average over its life, 1 s of CPU in 4 s.
        #expect(ProcessTable.cpuPercent(pid: pid, started: 100, cpuNanoseconds: 1_000_000_000, now: 104) == 25)
        // Then: 1.5 s more in the next 2 s.
        #expect(ProcessTable.cpuPercent(pid: pid, started: 100, cpuNanoseconds: 2_500_000_000, now: 106) == 75)
        ProcessTable.keepSamples(for: [])
    }

    @Test func recognisesWindowsCommandLines() {
        #expect(BottleActivity.windowsExecutable(inCommand: #"C:\windows\system32\services.exe"#) == #"C:\windows\system32\services.exe"#)
        #expect(BottleActivity.windowsExecutable(inCommand: #"C:\Games\Game.EXE -windowed"#) == #"C:\Games\Game.EXE"#)
        #expect(BottleActivity.windowsExecutable(inCommand: "/Users/me/b/prefix/drive_c/app/app.exe --x") == "/Users/me/b/prefix/drive_c/app/app.exe")
        #expect(BottleActivity.windowsExecutable(inCommand: "/usr/bin/ssh host") == nil)
    }

    /// Steam in one bottle was taken to be running in every bottle (B45).
    @Test func processesAreToldApartByTheBottleTheyWorkIn() {
        func process(cwd: String?, path: String = #"C:\Program Files (x86)\Steam\steam.exe"#) -> WindowsProcess {
            WindowsProcess(pid: 1, name: "steam.exe", path: path, residentBytes: 0, memoryBytes: 0, cpuPercent: 0, elapsed: "00:01", workingDirectory: cwd)
        }
        let bottles = "/K/Bottles/"
        let own = "/K/Bottles/A/"
        #expect(BottleActivity.belongs(process(cwd: "/K/Bottles/A/prefix/drive_c/Program Files (x86)/Steam"), toBottleAt: own, among: bottles))
        #expect(!BottleActivity.belongs(process(cwd: "/K/Bottles/B/prefix/drive_c/Program Files (x86)/Steam"), toBottleAt: own, among: bottles))
        // Started from a Mac folder: it could be any bottle's.
        #expect(BottleActivity.belongs(process(cwd: "/Users/me/Games"), toBottleAt: own, among: bottles))
        #expect(BottleActivity.belongs(process(cwd: nil), toBottleAt: own, among: bottles))
        // A Unix path into its own bottle settles it whatever the folder.
        #expect(BottleActivity.belongs(process(cwd: "/tmp", path: "/K/Bottles/A/prefix/drive_c/app.exe"), toBottleAt: own, among: bottles))
        #expect(!BottleActivity.belongs(process(cwd: "/tmp", path: "/K/Bottles/B/prefix/drive_c/app.exe"), toBottleAt: own, among: bottles))
    }
}
