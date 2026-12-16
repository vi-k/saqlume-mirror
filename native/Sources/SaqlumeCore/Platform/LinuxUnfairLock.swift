#if !canImport(os)
import Foundation

/// `os.OSAllocatedUnfairLock` where there is no `os`: the same calls over an
/// `NSLock`. The helper's code locks through it on macOS, and that code must
/// not change for Linux.
public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    public init(initialState: State) {
        state = initialState
    }

    public func withLock<Result>(_ body: @Sendable (inout State) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    public func withLockUnchecked<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

extension OSAllocatedUnfairLock where State == Void {
    public convenience init() {
        self.init(initialState: ())
    }

    public func withLock<Result>(_ body: @Sendable () throws -> Result) rethrows -> Result {
        try withLock { (_: inout Void) in try body() }
    }
}
#endif
