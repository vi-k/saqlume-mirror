#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// When a process started, as the kernel keeps it.
///
/// With its pid it names one process for good: a pid alone comes back as
/// somebody else's once its process is gone and reaped.
struct ProcessStart: Codable, Equatable, Sendable {
    let seconds: Int
    let microseconds: Int

    /// The moment on the wall clock.
    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(microseconds) / 1_000_000)
    }
}

/// Asking the kernel when a process started.
protocol ProcessStartReading: Sendable {
    /// `nil` when no process has that pid, or it could not be asked.
    func startTime(of pid: Int32) -> ProcessStart?
}

#if os(macOS)
/// `sysctl` rather than `proc_pidinfo`: the process asked about is `sudo`,
/// which runs as root, and `KERN_PROC_PID` answers for a process of any
/// user without privileges (measured 2026-12-02 on pid 1 against `ps`).
struct SysctlProcessStarts: ProcessStartReading {
    func startTime(of pid: Int32) -> ProcessStart? {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        let result = name.withUnsafeMutableBufferPointer { name in
            sysctl(name.baseAddress, u_int(name.count), &info, &size, nil, 0)
        }
        // A pid nobody has is a call that succeeds and writes nothing.
        guard result == 0, size == MemoryLayout<kinfo_proc>.size else {
            return nil
        }
        let start = info.kp_proc.p_un.__p_starttime
        return ProcessStart(
            seconds: Int(start.tv_sec), microseconds: Int(start.tv_usec)
        )
    }
}
#endif
