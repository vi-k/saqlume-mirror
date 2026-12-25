#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore

/// Stops the kernel from killing the test process over a peer that left.
///
/// The process running these cases stands in for the helper, and the helper's
/// first act is exactly this: `signal(SIGPIPE, SIG_IGN)` in `SaqlumeHelperMain`,
/// with `SO_NOSIGPIPE` on every accepted descriptor besides. `xctest` does
/// neither, so a case that writes to a socket whose other end has closed —
/// which is what a hook does on purpose, and what the cases here are about —
/// took the whole process down with it about one run in three.
///
/// What that cost was not the failure but what the failure hid: every suite
/// behind the one that died never ran at all, and the run showed a single error
/// where a third of the checks had quietly not happened.
///
/// Process-wide and idempotent, so the fixtures that open sockets call it on
/// their way up rather than each case remembering to.
func ignoreSIGPIPEInThisProcess() {
    signal(SIGPIPE, SIG_IGN)
}

/// Stops [pid] and answers whether it stands. A stop sent while the process
/// starts its program is lost on macOS (77 of 700 sent within its first
/// 1.2 ms, measured 2026-12-25), so it is sent until the process does.
@discardableResult
func stopTillItStands(_ pid: pid_t, within seconds: TimeInterval = 5) -> Bool {
    let system = SystemServices.libprocSystem()
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        kill(pid, SIGSTOP)
        if (try? system.processMetadata(pid: pid))?.stopped == true { return true }
        Thread.sleep(forTimeInterval: 0.02)
    } while Date() < deadline
    return false
}
