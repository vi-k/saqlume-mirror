#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

protocol StopSignalSending: Sendable {
    func send(_ signal: StopSignal, to target: StopSignalTarget) -> StopSignalOutcome
}

struct DarwinSignalSender: StopSignalSending, Sendable {
    typealias Kill = @Sendable (_ pid: pid_t, _ signal: Int32) -> Int32
    typealias Errno = @Sendable () -> Int32

    private let killBoundary: Kill
    private let errnoBoundary: Errno

    init(
        kill: @escaping Kill = { Libc.kill($0, $1) },
        errno: @escaping Errno = { Libc.errno }
    ) {
        killBoundary = kill
        errnoBoundary = errno
    }

    func send(
        _ signal: StopSignal,
        to target: StopSignalTarget
    ) -> StopSignalOutcome {
        let rawTarget: pid_t
        switch target {
        case let .process(identity):
            guard identity.pid > 1 else { return .invalidTarget }
            rawTarget = identity.pid
        case let .processGroup(groupID):
            guard groupID > 1 else { return .invalidTarget }
            rawTarget = -groupID
        }
        let code = killBoundary(rawTarget, signal.darwinValue)
        guard code != 0 else { return .sent }
        return switch errnoBoundary() {
        case ESRCH: .alreadyExited
        case EPERM, EACCES: .denied
        default: .failed
        }
    }
}

private extension StopSignal {
    var darwinValue: Int32 {
        switch self {
        case .interrupt: SIGINT
        case .terminate: SIGTERM
        case .kill: SIGKILL
        }
    }
}

protocol StopSleeping: Sendable {
    func sleep(for interval: TimeInterval) async throws
}

struct MonotonicStopSleeper: StopSleeping, Sendable {
    init() {}

    func sleep(for interval: TimeInterval) async throws {
        guard interval > 0 else { return }
        try await Task.sleep(for: .seconds(interval))
    }
}
