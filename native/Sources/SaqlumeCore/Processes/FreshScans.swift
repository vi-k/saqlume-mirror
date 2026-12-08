import Foundation

/// A scan read for whoever asks, never older than the asking and shared by
/// everyone who asked while it waited to start.
///
/// The phone lease and the agents' desk read the whole process table on every
/// request, because an agent's script is often younger than any cycle's table
/// (`placeOfCaller`). Each read holds the provider's lock for a third of a
/// second, and on 2026-11-06 a burst of such requests filled the cooperative
/// pool with threads parked on that lock: the window's `get_snapshot` waited
/// four minutes for a thread. A longer poll would not have helped, as none of
/// these requests polls; caching the table for a while would hand a caller a
/// table older than its own script.
///
/// So a caller joins the scan that has not started yet, if there is one, and
/// otherwise queues a new one behind the scan running now. Whatever a caller
/// gets began after it asked, as a scan of its own would have; at most one
/// scan runs and one waits, however many requests come.
actor FreshScans<Value: Sendable> {
    private let read: @Sendable () throws -> Value
    private var running: Task<Value, Error>?
    private var waiting: Task<Value, Error>?

    /// Every call of `fresh()` so far, for a case that has to know its callers
    /// are all in line before it lets a scan go.
    private(set) var asked = 0

    init(_ read: @escaping @Sendable () throws -> Value) {
        self.read = read
    }

    /// A scan that began after this call did.
    func fresh() async throws -> Value {
        asked += 1
        if let waiting { return try await waiting.value }
        let before = running
        let read = self.read
        // Detached: the scan blocks its thread on the provider's lock and on
        // the kernel, so it must not run on the actor.
        let scan = Task.detached { () throws -> Value in
            _ = await before?.result
            await self.started()
            return try read()
        }
        waiting = scan
        return try await scan.value
    }

    /// The waiting scan starts: callers from now on queue the next one.
    private func started() {
        running = waiting
        waiting = nil
    }
}
