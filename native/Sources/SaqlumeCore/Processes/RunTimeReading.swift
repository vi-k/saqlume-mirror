#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The processor time of one process, user and system together: its own, and
/// that of the children it reaped (task 150, design §2), and beside them the
/// time a busy machine made it wait.
///
/// The second is what makes a run's measure whole: `flutter test` starts a
/// tester for every file and a build a compiler for every module, each
/// shorter than a cycle, and the scan's share of the living
/// (`ProcessSnapshot.cpuPercent`) never sees them. Their parent's reaped
/// time does.
struct RunTimes: Equatable, Sendable {
    /// Seconds of the process's own time.
    let own: TimeInterval
    /// Seconds of the children it waited for, theirs and their reaped
    /// children's.
    let reaped: TimeInterval
    /// Seconds its threads were ready to run and stood in line for a core:
    /// what a busy machine kept from it (task 462). Its own alone: neither
    /// kernel hands a parent the waiting of a child it reaped.
    var waiting: TimeInterval = 0
    /// The memory that is this process's alone, in bytes: its footprint on
    /// macOS, compressed pages with it, and `resident - shared` on Linux.
    /// Summed over processes it counts no page twice, as resident memory
    /// does with every shared library (task 606).
    var privateBytes: UInt64 = 0

    var total: TimeInterval { own + reaped }
}

/// Reads `RunTimes` of running processes: the members of a session's runs and
/// the trees of the desk's holders, and once a cycle every process of the
/// owner for the load block (`LoadMeter`, task 606).
protocol RunTimeReading: Sendable {
    /// The times of the process with this identity, and nothing when it is
    /// gone or the pid is another process now.
    func times(of identity: ProcessIdentity) -> RunTimes?
}

extension RunTimeReading {
    /// The times of each of these that could be read.
    func times(of identities: some Sequence<ProcessIdentity>) -> [ProcessIdentity: RunTimes] {
        var read: [ProcessIdentity: RunTimes] = [:]
        for identity in identities {
            if let times = times(of: identity) { read[identity] = times }
        }
        return read
    }
}

#if os(macOS)
/// `proc_pid_rusage(RUSAGE_INFO_V4)`: `ri_user_time + ri_system_time` and
/// `ri_child_user_time + ri_child_system_time`, in the ticks of the machine's
/// absolute clock. Works for a process of the same user without privileges.
///
/// `ri_runnable_time` counts the time its threads were runnable, running
/// included: a process that did nothing but count for 4.15 s on a full Mac
/// got 1.00 s of a core and read 4.15 s there (2026-12-24). The waiting is
/// what is left of it past the process's own time.
struct DarwinRunTimeReader: RunTimeReading {
    init() {}

    func times(of identity: ProcessIdentity) -> RunTimes? {
        var info = rusage_info_v4()
        let read = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(identity.pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard read == 0 else { return nil }
        // The times were read from whatever holds the pid now. Only a
        // process that still has the start time asked for can have been it.
        guard let metadata = try? SystemServices.libprocSystem().processMetadata(pid: identity.pid),
              metadata.identity == identity else { return nil }
        let timebase = MachTimebase.current
        func seconds(_ ticks: UInt64) -> TimeInterval {
            TimeInterval(timebase.nanoseconds(fromAbsolute: ticks)) / 1_000_000_000
        }
        let own = seconds(info.ri_user_time &+ info.ri_system_time)
        return RunTimes(
            own: own, reaped: seconds(info.ri_child_user_time &+ info.ri_child_system_time),
            waiting: max(0, seconds(info.ri_runnable_time) - own),
            privateBytes: info.ri_phys_footprint)
    }
}
#endif
