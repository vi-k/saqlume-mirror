import XCTest

@testable import SaqlumeCore

/// The rule of a holder that knows its process (task 179).
final class HeldByTests: XCTestCase {
    private let first = ProcessIdentity(pid: 7_001, startTime: 11, uid: 501)
    private let second = ProcessIdentity(pid: 7_002, startTime: 12, uid: 501)

    private func running(_ processes: ProcessIdentity...) -> (ProcessIdentity) -> Bool {
        { processes.contains($0) }
    }

    /// `/clear` gives the process a new id: its calls under either id are
    /// the holder's.
    func testTheHoldersProcessIsTheHolderUnderAnyId() {
        let alive = running(first, second)

        XCTAssertTrue(heldBy((id: "a1", process: first), caller: (id: "a2", process: first), running: alive))
        XCTAssertTrue(heldBy((id: "a2", process: first), caller: (id: "a1", process: first), running: alive))
    }

    /// `/resume` of the same conversation in another process while the
    /// holder's runs: not the holder.
    func testAnotherRunningProcessUnderTheSameIdIsNotTheHolder() {
        XCTAssertFalse(heldBy(
            (id: "a1", process: first), caller: (id: "a1", process: second), running: running(first, second)))
    }

    /// The holder's process is gone, and the conversation is opened again
    /// in another: it takes the holder up; under another id it does not.
    func testAConversationOpenedAgainTakesUpTheHolderOfAGoneProcess() {
        let alive = running(second)

        XCTAssertTrue(heldBy((id: "a1", process: first), caller: (id: "a1", process: second), running: alive))
        XCTAssertFalse(heldBy((id: "a1", process: first), caller: (id: "b1", process: second), running: alive))
    }

    /// A holder without a process — a thread on Codex's shared server, a
    /// record from before — goes by the id.
    func testAHolderWithoutAProcessGoesByTheId() {
        let alive = running(first)

        XCTAssertTrue(heldBy((id: "a1", process: nil), caller: (id: "a1", process: first), running: alive))
        XCTAssertFalse(heldBy((id: "a1", process: nil), caller: (id: "a2", process: first), running: alive))
        XCTAssertTrue(heldBy((id: "t1", process: nil), caller: (id: "t1", process: nil), running: alive))
    }

    /// A caller of no known process — the owner's words typed for a
    /// console's id, a thread on Codex's shared server — goes by the id.
    func testACallerWithoutAProcessGoesByTheId() {
        let alive = running(first)

        XCTAssertTrue(heldBy((id: "a1", process: first), caller: (id: "a1", process: nil), running: alive))
        XCTAssertFalse(heldBy((id: "a1", process: first), caller: (id: "a2", process: nil), running: alive))
    }

    func testAProcessIsWrittenAndReadBack() {
        XCTAssertEqual(ProcessIdentity(written: first.written), first)
        XCTAssertNil(ProcessIdentity(written: "7001 11"))
        XCTAssertNil(ProcessIdentity(written: "0 11 501"))
        XCTAssertNil(ProcessIdentity(written: "x 11 501"))
    }
}
