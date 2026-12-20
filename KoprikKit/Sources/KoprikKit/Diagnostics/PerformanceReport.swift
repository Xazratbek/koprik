import Foundation

/// How a game ran, from the line the Metal HUD writes to the log once a
/// second while MTL_HUD_LOG_ENABLED is set, which Ko'prik does whenever the
/// HUD is on:
///
///     2026-11-18 20:50:32.982 wine[5036:2994289] metal-HUD: 130,923.61,1442.62,19.22,0.37,15.71,0.38,...
///
/// That is the frames presented so far, Metal's and the process's memory in
/// MB, then each frame of that second as its frame time and GPU time in ms.
/// It is how frame rates were measured by hand without screenshots (NFS in
/// docs/SINOV.md); this does the arithmetic.
public struct PerformanceReport: Sendable, Equatable {
    /// What held the frame rate back.
    public enum Limit: String, Sendable {
        /// The GPU was busy for most of every frame: lower the resolution or the graphics settings.
        case gpu
        /// The GPU waited: game logic, Rosetta or Wine on the CPU side.
        case cpu
        /// Frames came at a steady refresh rate or frame cap with GPU time to spare.
        case frameCap
    }

    public struct Memory: Sendable, Equatable {
        public var first: Double
        public var peak: Double
        public var last: Double
    }

    /// Seconds the HUD reported.
    public var seconds: Int
    public var averageFPS: Double
    /// The frame rate of the slowest 1% of frames.
    public var onePercentLowFPS: Double
    /// The frame rate of the slowest whole second.
    public var worstSecondFPS: Double
    public var medianFrameMilliseconds: Double
    public var worstFrameMilliseconds: Double
    /// Frames that took more than twice the median: hitches one can see.
    public var hitches: Int
    public var averageGPUMilliseconds: Double
    /// The GPU's share of the frame time, in percent.
    public var gpuBusyPercent: Double
    public var limit: Limit
    /// Metal's memory in MB. Climbing without end is a backend leaking:
    /// DXMT took a game from 0.8 to 60 GB in 30 s (docs/SINOV.md, SGW3).
    public var metalMemory: Memory

    /// The game's samples in a log, or nil when it has none. A log can hold
    /// several programs with the HUD; the one that reported longest is taken.
    public init?(log text: String) {
        let byProcess = Dictionary(grouping: Self.samples(in: text), by: \.process)
        guard let samples = byProcess.values.max(by: { $0.count < $1.count }), samples.count >= 2 else { return nil }
        let frameTimes = samples.flatMap(\.frameTimes).filter { $0 > 0 }
        let gpuTimes = samples.flatMap(\.gpuTimes).filter { $0 >= 0 }
        guard !frameTimes.isEmpty else { return nil }

        // Frames per second over the whole run, from the running frame count
        // and the time stamps, and for each second on its own.
        var perSecond: [Double] = []
        for (previous, current) in zip(samples, samples.dropFirst()) {
            let frames = Double(current.frames - previous.frames)
            let interval = current.time.flatMap { now in previous.time.map { now.timeIntervalSince($0) } } ?? 1
            if frames >= 0, interval > 0.5 { perSecond.append(frames / interval) }
        }
        let first = samples[0], last = samples[samples.count - 1]
        if let start = first.time, let end = last.time, end > start, last.frames > first.frames {
            averageFPS = Double(last.frames - first.frames) / end.timeIntervalSince(start)
        } else {
            averageFPS = 1000 / (frameTimes.reduce(0, +) / Double(frameTimes.count))
        }

        let sorted = frameTimes.sorted()
        let median = sorted[sorted.count / 2]
        let slowest = sorted[max(0, Int((Double(sorted.count) * 0.99).rounded(.up)) - 1)]
        let meanFrame = frameTimes.reduce(0, +) / Double(frameTimes.count)
        let meanGPU = gpuTimes.isEmpty ? 0 : gpuTimes.reduce(0, +) / Double(gpuTimes.count)
        seconds = samples.count
        onePercentLowFPS = 1000 / slowest
        worstSecondFPS = perSecond.min() ?? averageFPS
        medianFrameMilliseconds = median
        worstFrameMilliseconds = sorted[sorted.count - 1]
        hitches = frameTimes.count { $0 > Self.hitchThreshold(median: median) }
        averageGPUMilliseconds = meanGPU
        gpuBusyPercent = min(100, meanGPU / meanFrame * 100)
        limit = Self.limit(gpuBusy: gpuBusyPercent, medianFrame: median, averageFPS: averageFPS)
        let memory = samples.map(\.metalMB)
        metalMemory = Memory(first: memory[0], peak: memory.max() ?? 0, last: memory[memory.count - 1])
    }

    /// A frame that took this long is a hitch one sees. Frames come on the
    /// display's refresh, 8.3 ms apart on a 120 Hz panel, so a game between
    /// two rates alternates 16.7 and 25 ms without stuttering; only a frame
    /// that missed several refreshes counts.
    static func hitchThreshold(median: Double) -> Double {
        max(2.5 * median, 50)
    }

    static func limit(gpuBusy: Double, medianFrame: Double, averageFPS: Double) -> Limit {
        if gpuBusy >= 85 { return .gpu }
        // On 30, 60, 90, 120 or 144 Hz most of the time, with the GPU idle much of each frame: a cap.
        let cap = [30.0, 60, 90, 120, 144].first { abs(medianFrame - 1000 / $0) / (1000 / $0) < 0.04 }
        if gpuBusy < 70, let cap, averageFPS >= cap * 0.9 { return .frameCap }
        return .cpu
    }

    /// How fast Metal's memory grew over the run, in MB a minute.
    public var metalMemoryGrowthPerMinute: Double {
        seconds > 1 ? (metalMemory.last - metalMemory.first) / Double(seconds - 1) * 60 : 0
    }

    struct Sample {
        var process: String
        var time: Date?
        var frames: Int
        var metalMB: Double
        var frameTimes: [Double]
        var gpuTimes: [Double]
    }

    private static let marker = "metal-HUD: "

    static func samples(in text: String) -> [Sample] {
        text.split(whereSeparator: \.isNewline).compactMap { line -> Sample? in
            guard let range = line.range(of: marker) else { return nil }
            let values = line[range.upperBound...].split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard values.count >= 3, let frames = values[0], let metal = values[1] else { return nil }
            let pairs = values.dropFirst(3).compactMap { $0 }
            let head = line[..<range.lowerBound]
            // "2026-11-18 20:50:32.982 wine[5036:2994289] ": the time, then the process.
            let time = timestamp(head.prefix(23))
            let process = head.split(separator: " ").last.map { $0.prefix { $0 != ":" } }.map(String.init) ?? ""
            return Sample(
                process: process,
                time: time,
                frames: Int(frames),
                metalMB: metal,
                frameTimes: stride(from: 0, to: pairs.count - 1, by: 2).map { pairs[$0] },
                gpuTimes: stride(from: 1, to: pairs.count, by: 2).map { pairs[$0] }
            )
        }
    }

    /// NSLog's time stamp, "2026-11-18 20:50:32.982", in the Mac's time zone.
    static func timestamp(_ text: Substring) -> Date? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count >= 6, numbers[0] > 2000, (1...12).contains(numbers[1]) else { return nil }
        var components = DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4], second: numbers[5]
        )
        if numbers.count >= 7 { components.nanosecond = numbers[6] * 1_000_000 }
        return Calendar.current.date(from: components)
    }

    /// The newest log of the bottle with HUD samples, of one program when
    /// `label` names it as it was launched (`LaunchTarget.label`).
    public static func latest(in bottle: Bottle, label: String? = nil, maximumLogs: Int = 40) -> (report: PerformanceReport, log: URL)? {
        let manager = FileManager.default
        let names = ((try? manager.contentsOfDirectory(atPath: bottle.logs.path)) ?? [])
            .filter { $0.hasSuffix(".log") }
            .sorted(by: >)
        let suffix = label.map { "-" + Bottle.safeLogLabel($0) + ".log" }
        for name in names.filter({ suffix == nil || $0.hasSuffix(suffix!) }).prefix(maximumLogs) {
            let url = bottle.logs.appending(path: name)
            guard let data = try? Data(contentsOf: url, options: .alwaysMapped),
                  data.range(of: Data(marker.utf8)) != nil,
                  let report = PerformanceReport(log: String(decoding: data, as: UTF8.self)) else { continue }
            return (report, url)
        }
        return nil
    }
}
