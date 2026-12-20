import Darwin
import Foundation

/// The user's processes, read from the kernel the way `ps` and `lsof` read
/// them, without starting either. The app asks every two seconds while a
/// bottle runs and the launcher polls twice a second while it waits for a
/// program to close; `ps` took 28 ms of a process start each time.
enum ProcessTable {
    struct Entry: Sendable, Equatable {
        var pid: pid_t
        /// The command line as `ps -o command` shows it: the arguments joined by spaces.
        /// Wine writes a Windows program's own command line there.
        var command: String
        /// Seconds since 1970 at which the process started.
        var started: TimeInterval
    }

    struct Usage: Sendable, Equatable {
        /// Memory as Activity Monitor counts it, Metal's allocations included.
        var footprintBytes: Int64
        var residentBytes: Int64
        /// User and system time together.
        var cpuNanoseconds: UInt64
    }

    /// The current user's processes with their command lines.
    static func entries() -> [Entry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes: [kinfo_proc] = []
        // An empty answer would read as "nothing runs" (and Steam would be
        // started twice), so a list that grew between the calls is asked for again.
        for _ in 0..<4 {
            var size = 0
            guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return [] }
            size += size / 8 + stride * 16
            processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
            if sysctl(&mib, u_int(mib.count), &processes, &size, nil, 0) == 0 {
                processes.removeLast(processes.count - min(processes.count, size / stride))
                break
            }
            processes = []
            guard errno == ENOMEM else { return [] }
        }

        var buffer = [UInt8](repeating: 0, count: argumentsCapacity)
        return processes.compactMap { process in
            let pid = process.kp_proc.p_pid
            guard pid > 0, let arguments = arguments(of: pid, buffer: &buffer), !arguments.isEmpty else { return nil }
            let start = process.kp_proc.p_starttime
            return Entry(
                pid: pid,
                command: arguments.joined(separator: " "),
                started: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000
            )
        }
    }

    /// The most a process's arguments and environment take (KERN_ARGMAX).
    private static let argumentsCapacity: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctl(&mib, 2, &value, &size, nil, 0) == 0 && value > 0 ? Int(value) : 1 << 20
    }()

    private static func arguments(of pid: pid_t, buffer: inout [UInt8]) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseArguments(buffer[..<size])
    }

    /// Reads a KERN_PROCARGS2 record: the argument count, the executable's
    /// path, padding, then the arguments, each ending in a NUL, then the
    /// environment, which is left alone.
    static func parseArguments(_ record: ArraySlice<UInt8>) -> [String]? {
        guard record.count > 4 else { return nil }
        let start = record.startIndex
        let count = record[start..<(start + 4)].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard count > 0 else { return [] }
        var index = start + 4
        while index < record.endIndex, record[index] != 0 { index += 1 }
        while index < record.endIndex, record[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < count, index < record.endIndex {
            let end = record[index...].firstIndex(of: 0) ?? record.endIndex
            arguments.append(String(decoding: record[index..<end], as: UTF8.self))
            index = end + 1
        }
        return arguments
    }

    /// The folder the process works in, as `lsof -d cwd` reports it.
    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    static func usage(of pid: pid_t) -> Usage? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        // The times are in Mach ticks, 125/3 ns each on Apple silicon.
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return Usage(
            footprintBytes: Int64(clamping: info.ri_phys_footprint),
            residentBytes: Int64(clamping: info.ri_resident_size),
            cpuNanoseconds: UInt64(ticks * nanosecondsPerTick)
        )
    }

    private static let nanosecondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return timebase.denom == 0 ? 1 : Double(timebase.numer) / Double(timebase.denom)
    }()

    /// Elapsed time the way `ps -o etime` prints it: [[dd-]hh:]mm:ss.
    static func elapsedText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (days, hours, minutes, rest) = (total / 86_400, total / 3_600 % 24, total / 60 % 60, total % 60)
        let clock = String(format: "%02d:%02d", minutes, rest)
        if days > 0 { return String(format: "%d-%02d:", days, hours) + clock }
        return hours > 0 ? String(format: "%02d:", hours) + clock : clock
    }

    /// CPU use since the previous sample of the same process, in percent of
    /// one core as `ps` and Activity Monitor show it. A process seen for the
    /// first time gets its average over its lifetime.
    static func cpuPercent(pid: pid_t, started: TimeInterval, cpuNanoseconds: UInt64, now: TimeInterval) -> Double {
        let key = SampleKey(pid: pid, started: started)
        let previous = samples.withLock { samples in
            let previous = samples[key]
            samples[key] = Sample(cpuNanoseconds: cpuNanoseconds, at: now)
            return previous
        }
        let (cpu, wall): (Double, Double) = if let previous, now > previous.at, cpuNanoseconds >= previous.cpuNanoseconds {
            (Double(cpuNanoseconds - previous.cpuNanoseconds), now - previous.at)
        } else {
            (Double(cpuNanoseconds), now - started)
        }
        return wall > 0 ? (cpu / 1_000_000_000 / wall * 100 * 10).rounded() / 10 : 0
    }

    /// Forgets processes that are gone.
    static func keepSamples(for live: Set<pid_t>) {
        samples.withLock { $0 = $0.filter { live.contains($0.key.pid) } }
    }

    private struct SampleKey: Hashable { var pid: pid_t; var started: TimeInterval }
    private struct Sample { var cpuNanoseconds: UInt64; var at: TimeInterval }
    private static let samples = LockedValue<[SampleKey: Sample]>([:])
}

/// A value shared between threads behind a lock.
final class LockedValue<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.withLock { body(&value) }
    }
}
