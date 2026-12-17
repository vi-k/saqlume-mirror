#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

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
