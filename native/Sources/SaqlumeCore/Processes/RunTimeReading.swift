#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The processor time of one process, user and system together: its own, and
/// that of the children it reaped (task 150, design §2).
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

    var total: TimeInterval { own + reaped }
}

/// Reads `RunTimes` of running processes, for the members of a session's
/// runs and the trees of the desk's holders: tens of processes a cycle, not
/// the machine.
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
        return RunTimes(
            own: seconds(info.ri_user_time &+ info.ri_system_time),
            reaped: seconds(info.ri_child_user_time &+ info.ri_child_system_time))
    }
}
#endif
