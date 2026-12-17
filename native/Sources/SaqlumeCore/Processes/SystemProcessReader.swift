#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// One process this machine runs that `libproc` will not describe to us.
///
/// Everything here comes out of what `ps` printed. There is no working directory and
/// no command line: `-o comm` prints the executable path alone, so the boundary this
/// project draws around arguments holds by construction rather than by care.
struct SystemProcessSample: Equatable, Sendable {
    let pid: Int32
    let parentPID: Int32
    let uid: uid_t
    let startedAt: Date
    let programPath: String
    /// Processor time this process has used since it started. A share is a difference
    /// between two of these, never this number on its own.
    let cpuTimeNanoseconds: UInt64

    /// What the process holds in memory right now. `ps` prints kibibytes; this is
    /// bytes, so that both halves of the panel's list speak one unit.
    let residentBytes: UInt64

    /// Read off the string alone. `URL(fileURLWithPath:)` asks the disk
    /// whether the path is a folder, and asked for every system process on
    /// every cycle, on the helper's actor, that `lstat` took a quarter of its
    /// time on 2026-11-18: routes waited behind it, History seven seconds.
    var basename: String {
        (programPath as NSString).lastPathComponent
    }

    /// The process, not the program: a daemon restarted under the same pid is a new
    /// one, and `lstart` is what says so. Seconds are all `ps` prints, and they are
    /// enough — a pid is not reused twice in a second.
    var identityKey: String {
        "system-\(pid)-\(Int(startedAt.timeIntervalSince1970))"
    }
}

/// Runs `ps` and hands back what it printed.
///
/// Behind a protocol so the parser is exercised without a subprocess, and so a case
/// can make the call fail — a machine that will not answer is a state the panel has
/// to be honest about rather than one it may quietly ignore.
protocol SystemProcessListing: Sendable {
    func list() throws -> String
    /// The processes, read: what `list` printed, parsed, unless the system
    /// has a better way (Linux reads `/proc` itself, task 109).
    func samples() throws -> [SystemProcessSample]
}

extension SystemProcessListing {
    func samples() throws -> [SystemProcessSample] {
        SystemProcessReader.parse(try list())
    }
}

enum SystemProcessError: Error, Equatable {
    case couldNotRun
    case timedOut
    case refused(Int32)
}

/// What the machine is running, including the processes that are not ours.
///
/// `proc_pidinfo` answers `EPERM` for another user's process — for the task info and
/// even for the BSD info — and `p_pctcpu` through `sysctl` is zero on modern macOS
/// even for our own. `ps` sees everything because it is setuid root; calling it
/// gains us nothing we did not already have, since we only read what the system
/// prints with its own utility. Measured on this machine: 850 processes, 0.03 s,
/// which is under a percent of a five-second cycle. The reasoning is in
/// `docs/records/2026-08-30-stuck-process-design.md`.
enum SystemProcessReader {
    static let columns = "pid=,ppid=,uid=,lstart=,time=,rss=,comm="

    /// Fields before the program path: pid, ppid, uid, the five words of `lstart`,
    /// the processor time and the resident size. The path is whatever follows,
    /// spaces and all, which is why it is taken as the remainder rather than as
    /// another field — and why `comm` stays the last column asked for.
    private static let fieldsBeforeProgram = 10

    static func parse(_ output: String) -> [SystemProcessSample] {
        let formatter = lstartFormatter()
        return output.split(separator: "\n", omittingEmptySubsequences: true).compactMap {
            parse(line: $0, formatter: formatter)
        }
    }

    private static func parse(
        line: Substring,
        formatter: DateFormatter
    ) -> SystemProcessSample? {
        var fields: [Substring] = []
        var rest = line[...]
        for _ in 0..<fieldsBeforeProgram {
            rest = rest.drop(while: { $0 == " " })
            guard let end = rest.firstIndex(of: " ") else { return nil }
            fields.append(rest[..<end])
            rest = rest[end...]
        }
        let program = String(rest.drop(while: { $0 == " " }))

        guard !program.isEmpty,
              let pid = Int32(fields[0]),
              let parentPID = Int32(fields[1]),
              let uid = uid_t(fields[2]),
              let startedAt = formatter.date(from: fields[3...7].joined(separator: " ")),
              let cpuTimeNanoseconds = nanoseconds(fields[8]),
              let residentKibibytes = UInt64(fields[9]) else {
            return nil
        }
        return SystemProcessSample(
            pid: pid,
            parentPID: parentPID,
            uid: uid,
            startedAt: startedAt,
            programPath: program,
            cpuTimeNanoseconds: cpuTimeNanoseconds,
            residentBytes: residentKibibytes * 1024
        )
    }

    /// `ps` prints processor time as `[dd-][hh:]mm:ss.cc`, and which of those shapes
    /// appears depends on how long the process has run — the minutes are not rolled
    /// into hours, so a fifty-hour process prints `3037:15.34`. Read from the right,
    /// which is the only reading all three shapes agree on.
    private static func nanoseconds(_ field: Substring) -> UInt64? {
        var days: Double = 0
        var rest = field
        if let dash = rest.firstIndex(of: "-") {
            guard let value = Double(rest[..<dash]) else { return nil }
            days = value
            rest = rest[rest.index(after: dash)...]
        }
        var groups = rest.split(separator: ":").map { Double($0) }
        guard !groups.isEmpty, groups.count <= 3, !groups.contains(where: { $0 == nil }) else {
            return nil
        }
        var seconds = groups.removeLast() ?? 0
        if let minutes = groups.popLast() ?? nil { seconds += minutes * 60 }
        if let hours = groups.popLast() ?? nil { seconds += hours * 3_600 }
        seconds += days * 86_400
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return UInt64((seconds * 1_000_000_000).rounded())
    }

    /// Built once per parse rather than per line: eight hundred lines arrive at once,
    /// and a formatter costs more to make than to use.
    private static func lstartFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        // Fixed format, so the locale must be fixed too: a machine set to another
        // language would otherwise fail to read the English `ps` prints.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }
}

/// Turns totals into a share.
///
/// `ps` reports how much processor time a process has used since it started, which
/// says nothing about now: a daemon that spent fifty hours over five days is idle
/// today. The share is the difference between two sightings over the time between
/// them — the same measure `libproc` gives us for our own processes, so the two
/// sources are comparable rather than merely adjacent.
struct SystemProcessCPUMeter: Sendable {
    private struct Reading: Equatable, Sendable {
        let totalNanoseconds: UInt64
        let sampledAt: Date
    }

    private var previous: [String: Reading] = [:]

    init() {}

    /// The share each of these has held since the last sighting. A process seen for
    /// the first time is left out: there is no difference to take, and reporting its
    /// lifetime total as a share would accuse every long-lived daemon at startup.
    mutating func cores(
        of samples: [SystemProcessSample],
        at now: Date,
        processorCount: Int
    ) -> [(sample: SystemProcessSample, cores: CoreEquivalents)] {
        var measured: [(sample: SystemProcessSample, cores: CoreEquivalents)] = []
        var next: [String: Reading] = [:]
        for sample in samples {
            let key = sample.identityKey
            next[key] = Reading(totalNanoseconds: sample.cpuTimeNanoseconds, sampledAt: now)
            guard let last = previous[key],
                  sample.cpuTimeNanoseconds >= last.totalNanoseconds else { continue }
            let elapsed = now.timeIntervalSince(last.sampledAt)
            guard elapsed > 0, elapsed.isFinite else { continue }
            let consumed = Double(sample.cpuTimeNanoseconds - last.totalNanoseconds) / 1_000_000_000
            let cores = CoreEquivalents(cores: consumed / elapsed)
            guard cores.cores.isFinite else { continue }
            // A process cannot hold more of the machine than the machine has; a clock
            // that jumped backwards would otherwise print a number nobody can read.
            measured.append((sample, min(cores, CoreEquivalents(cores: Double(max(processorCount, 1))))))
        }
        previous = next
        return measured
    }
}

/// The real call.
///
/// The output is around eighty kilobytes, which is more than a pipe holds, so it has
/// to be read while `ps` is still writing. Reading only after the process exits
/// deadlocks: `ps` blocks on a full pipe that nobody is draining, and the wait never
/// ends. That is why this reads to end first and waits afterwards, with a watchdog
/// on the pid in case `ps` never speaks at all.
struct DarwinSystemProcessListing: SystemProcessListing {
    static let timeout: TimeInterval = 5

    /// The language `ps` is run in, decided here rather than inherited from whoever
    /// started us.
    ///
    /// Two categories matter, and each breaks in the environment the other survives.
    /// `LC_TIME` is what `lstart` is printed in: a shell in Russian prints
    /// «воскресенье,  6 сентября 2026 г. 22:14:30», six words where the parser counts
    /// five, so every line shifts and the machine reads as empty. `LC_CTYPE` is what
    /// `ps` calls printable: under `launchd` there is no locale at all, and a program
    /// path outside ASCII arrives escaped as `M-PM-:M-PM-0`, which is what the panel
    /// would then call the program. `LC_ALL` outranks both categories, so it has to
    /// go before either of them means anything. Measured on this machine 2026-09-07.
    static func childEnvironment(inheriting parent: [String: String]) -> [String: String] {
        var environment = parent
        environment.removeValue(forKey: "LC_ALL")
        environment["LC_TIME"] = "C"
        environment["LC_CTYPE"] = "UTF-8"
        return environment
    }

    func list() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        // Arguments as an array, never a shell line: there is nothing to quote and
        // nothing that could be made to mean something else.
        process.arguments = ["-axo", SystemProcessReader.columns]
        process.environment = Self.childEnvironment(inheriting: ProcessInfo.processInfo.environment)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw SystemProcessError.couldNotRun
        }

        let watchdog = DispatchWorkItem { [pid = process.processIdentifier] in
            kill(pid, SIGKILL)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout, execute: watchdog)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let killed = watchdog.isCancelled == false && process.terminationReason == .uncaughtSignal
        watchdog.cancel()

        if killed { throw SystemProcessError.timedOut }
        guard process.terminationStatus == 0 else {
            throw SystemProcessError.refused(process.terminationStatus)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
