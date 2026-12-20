import Foundation
import Testing
@testable import KoprikKit

@Suite struct PerformanceReportTests {
    /// Three seconds of a game and one line of another program with the HUD.
    private let log = """
    --- 2026-11-18T15:50:24Z wine start /wait /unix /games/NFS13.exe
    2026-11-18 20:50:31.000 wine[5036:2994292] metal-HUD: 60,900.00,1400.00,16.67,10.00,16.67,10.00
    some other line from DXVK
    2026-11-18 20:50:32.000 wine[5036:2994289] metal-HUD: 120,950.00,1450.00,16.67,10.00,50.00,10.00
    2026-11-18 20:50:33.000 wine[5036:2994289] metal-HUD: 150,1000.00,1500.00,33.33,10.00,200.00,10.00
    2026-11-18 20:50:33.500 wine[7000:1] metal-HUD: 10,100.00,200.00,16.67,1.00
    """

    @Test func measuresTheGameThatReportedLongest() throws {
        let report = try #require(PerformanceReport(log: log))
        #expect(report.seconds == 3)
        // 90 frames in the two seconds between the first and last line.
        #expect(report.averageFPS == 45)
        #expect(report.worstSecondFPS == 30)
        #expect(report.medianFrameMilliseconds == 33.33)
        #expect(report.worstFrameMilliseconds == 200)
        #expect(report.onePercentLowFPS == 5)
        // Over 2.5 times the 33.33 ms median: only the 200 ms frame.
        #expect(report.hitches == 1)
        #expect(report.averageGPUMilliseconds == 10)
        #expect(report.metalMemory == PerformanceReport.Memory(first: 900, peak: 1000, last: 1000))
        #expect(report.metalMemoryGrowthPerMinute == 3000)
    }

    @Test func aLogWithoutTheHUDHasNoReport() {
        #expect(PerformanceReport(log: "wine: starting\nnothing here\n") == nil)
        #expect(PerformanceReport(log: "2026-11-18 20:50:31.000 wine[1:1] metal-HUD: 60,900.00,1400.00,16.67,10.00") == nil)
    }

    @Test func readsTimeStampsToTheMillisecond() throws {
        let start = try #require(PerformanceReport.timestamp("2026-11-18 20:50:31.982"))
        let next = try #require(PerformanceReport.timestamp("2026-11-18 20:50:33.004"))
        #expect(abs(next.timeIntervalSince(start) - 1.022) < 0.000_1)
        #expect(PerformanceReport.timestamp("--- not a time") == nil)
    }

    /// NFS in docs/SINOV.md: 34-43 FPS with the GPU busy a quarter of each frame was the CPU and Rosetta.
    @Test func tellsWhatHeldTheFrameRateBack() {
        #expect(PerformanceReport.limit(gpuBusy: 92, medianFrame: 20, averageFPS: 50) == .gpu)
        #expect(PerformanceReport.limit(gpuBusy: 27, medianFrame: 29, averageFPS: 34) == .cpu)
        #expect(PerformanceReport.limit(gpuBusy: 30, medianFrame: 16.7, averageFPS: 59) == .frameCap)
        // On 60 Hz half the time but averaging 45: not a cap.
        #expect(PerformanceReport.limit(gpuBusy: 30, medianFrame: 16.7, averageFPS: 45) == .cpu)
        #expect(PerformanceReport.hitchThreshold(median: 8.33) == 50)
        #expect(PerformanceReport.hitchThreshold(median: 33.33) > 83)
    }

    @Test func findsTheNewestMeasuredRunOfAProgram() throws {
        let scratch = try Scratch()
        let bottle = Bottle(config: BottleConfig(name: "B", engineID: "e"), directory: scratch.root.appending(path: "bottle"))
        try FileManager.default.createDirectory(at: bottle.logs, withIntermediateDirectories: true)
        try log.write(to: bottle.logs.appending(path: "2026-11-18T15-50-24-Need_for_Speed.log"), atomically: true, encoding: .utf8)
        try "no HUD".write(to: bottle.logs.appending(path: "2026-11-19T10-00-00-Need_for_Speed.log"), atomically: true, encoding: .utf8)
        try log.write(to: bottle.logs.appending(path: "2026-11-20T10-00-00-Steam.log"), atomically: true, encoding: .utf8)

        #expect(PerformanceReport.latest(in: bottle, label: "Need for Speed")?.log.lastPathComponent == "2026-11-18T15-50-24-Need_for_Speed.log")
        #expect(PerformanceReport.latest(in: bottle)?.log.lastPathComponent == "2026-11-20T10-00-00-Steam.log")
        #expect(PerformanceReport.latest(in: bottle, label: "Other") == nil)
    }
}
