import Foundation

@testable import SaqlumeCore

/// The reviews' runner of a helper in a case: it starts nothing, and what
/// it "started" goes on till stopped, so no reviewer of the machine's runs.
final class QuietReviewCommands: ReviewCommandPort, @unchecked Sendable {
    let root: String
    private let lock = NSLock()
    private var count: Int32 = 0

    init(root: String) { self.root = root }

    func folder(project: String, owner: String) -> String { root + "/project/\(owner)" }

    func start(_ order: RoutineCommandOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void)
        -> RoutineCommandStart?
    {
        let pid = lock.withLock {
            count += 1
            return 90_000 + count
        }
        return RoutineCommandStart(pid: pid, identity: ProcessIdentity(pid: pid, startTime: 1, uid: 501), log: "")
    }

    @discardableResult
    func stop(_ identity: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity> { [identity] }
    func running(_ identity: ProcessIdentity) -> Bool { true }
    func note(_ line: String, log: String) {}
    func kept() -> [RoutineRunOrder] { [] }

    func adopt(_ order: RoutineRunOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void) -> RoutineAdoption {
        .ended(RoutineCommandResult(outcome: .failed, report: "", log: order.id), nil)
    }

    func going(_ order: RoutineRunOrder) -> RoutineRunStarted? { nil }
    func isBusy(project: String, owner: String) -> Bool { false }
    func remember(_ memory: RoutineRunMemory, project: String, owner: String, id: String) {}
    func forget(project: String, owner: String, id: String) {}
}
