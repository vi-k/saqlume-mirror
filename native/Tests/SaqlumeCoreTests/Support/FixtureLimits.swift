import Foundation
#if canImport(os)
import os
#endif
@testable import SaqlumeCore

/// Answers a poll of the limits with what the case said, and keeps who was
/// asked for. `own` are the pids the probe calls its own.
final class FixtureLimits: LimitsAsking {
    private struct State {
        var answer = LimitsAnswer.failed
        var asked: [LimitsTarget] = []
        var own: Set<Int32> = []
        var cleanings = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var asked: [LimitsTarget] { state.withLock { $0.asked } }

    /// How many times the unused folders were told to go.
    var cleanings: Int { state.withLock { $0.cleanings } }

    func say(_ answer: LimitsAnswer) { state.withLock { $0.answer = answer } }

    func own(_ pids: Set<Int32>) { state.withLock { $0.own = pids } }

    func ask(_ target: LimitsTarget) async -> LimitsAnswer {
        state.withLock {
            $0.asked.append(target)
            return $0.answer
        }
    }

    func dropUnusedFolders() { state.withLock { $0.cleanings += 1 } }

    func leavingOwn(_ processes: [ProcessSnapshot]) -> [ProcessSnapshot] {
        let own = state.withLock { $0.own }
        return processes.filter { !own.contains($0.identity.pid) }
    }
}
