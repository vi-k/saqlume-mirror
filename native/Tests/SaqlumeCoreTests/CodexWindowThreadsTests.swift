import XCTest

@testable import SaqlumeCore

final class CodexWindowThreadsTests: XCTestCase {
    private let window = ProcessIdentity(pid: 4_242, startTime: 1, uid: 501)
    private let other = ProcessIdentity(pid: 4_343, startTime: 2, uid: 501)
    private let row = ProcessIdentity(pid: 0, startTime: 3, uid: 501)

    private func shape(
        _ roots: [String: ProcessIdentity] = [:], rows: [String: ProcessIdentity] = [:]
    ) -> ProcessTreeShape {
        ProcessTreeShape(rootByThread: roots, rowByThread: rows)
    }

    /// A move of [in], `window` unless named: the window is its process.
    private func move(_ from: String, _ to: String, in process: ProcessIdentity? = nil) -> CodexWindowThreads.Move {
        CodexWindowThreads.Move(from: from, to: to, process: process ?? window)
    }

    func testAWindowTheShapePlacesOnAnotherThreadIsAMove() {
        var memory = CodexWindowThreads()
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["a": window])), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["b": window])), [move("a", "b")])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["b": window])), [])
    }

    /// A cycle in which the window shows no thread — right after `/new`,
    /// before Codex writes the new one down — or two, tells no change and
    /// leaves the last thread it showed alone standing.
    func testAWindowShowingNoneOrTwoKeepsTheThreadItHad() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window], shape: shape(["a": window]))
        XCTAssertEqual(memory.moves(windows: [window], shape: shape()), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["a": window, "b": window])), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["b": window])), [move("a", "b")])
    }

    /// A window with a server of its own holds its subagents' and its
    /// guardian reviews' threads beside its own, and the shape places it on
    /// all of them: a subagent going out and coming back is no move.
    func testAWindowOnSeveralThreadsNeverMoves() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window], shape: shape(["a": window, "guardian": window]))
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["a": window, "sub": window])), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["sub": window, "guardian": window])), [])
    }

    /// The old thread still shown — by another window, or by a row of its
    /// own on the shared server — is a conversation still there: what it
    /// holds stays with it.
    func testAThreadStillShownElsewhereDoesNotMove() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window, other], shape: shape(["a": window, "c": other]))
        XCTAssertEqual(
            memory.moves(windows: [window, other], shape: shape(["b": window, "a": other])),
            [move("c", "a", in: other)])

        var rowMemory = CodexWindowThreads()
        _ = rowMemory.moves(windows: [window, row], shape: shape(["a": window]))
        XCTAssertEqual(
            rowMemory.moves(windows: [window, row], shape: shape(["b": window], rows: ["a": row])), [])
    }

    /// A thread left at work has a row of its own before Codex writes the
    /// window's new one down: it is forgotten at once, and a helper restarted
    /// meanwhile, whose restored memory moves past a row, hands nothing of it
    /// on (task 450).
    func testAThreadLeftAtWorkIsForgottenAtOnce() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window], shape: shape(["a": window]))
        XCTAssertEqual(memory.moves(windows: [window, row], shape: shape(rows: ["a": row])), [])
        XCTAssertEqual(memory.remembered, [:])

        var restarted = CodexWindowThreads(restoring: memory.remembered)
        XCTAssertEqual(
            restarted.moves(windows: [window, row], shape: shape(["b": window], rows: ["a": row])), [])
    }

    /// A window gone from the cycle is forgotten: back under the same
    /// process identity — which no process gets twice — it would start anew.
    func testAWindowGoneFromTheCycleIsForgotten() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window], shape: shape(["a": window]))
        XCTAssertEqual(memory.moves(windows: [], shape: shape()), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["b": window])), [])
    }

    /// Threads are compared and told in lower case, as Codex writes them
    /// and a holder is named.
    func testThreadsAreToldInLowerCase() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window], shape: shape(["AB-1": window]))
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["ab-1": window])), [])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["CD-2": window])), [move("ab-1", "cd-2")])
    }

    /// A thread's own row is no window: its thread is its own for good.
    func testARowOfItsOwnIsNoWindow() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [row], shape: shape(["a": row], rows: ["z": row]))
        XCTAssertEqual(memory.moves(windows: [row], shape: shape(["b": row], rows: ["z": row])), [])
    }

    /// The memory read back at a start moves a window that went on to
    /// another thread while the helper was down, and forgets a window the
    /// first cycle does not see.
    func testARestoredMemoryMovesWhatChangedWhileTheHelperWasDown() {
        var memory = CodexWindowThreads(restoring: [window: "a", other: "x"])
        XCTAssertEqual(memory.moves(windows: [window], shape: shape(["b": window])), [move("a", "b")])
        XCTAssertEqual(memory.remembered, [window: "b"])
    }

    /// A tracker just started gives the old thread the server still holds a
    /// row of its own, not knowing the window was on it: a window read back
    /// from disk moves all the same. Once a cycle has seen it alone on a
    /// thread, it is a window like any other, and an old thread with a row
    /// keeps what it holds.
    func testARestoredWindowMovesPastTheRowItsOldThreadGotAtTheStart() {
        var memory = CodexWindowThreads(restoring: [window: "a"])
        XCTAssertEqual(memory.moves(windows: [window, row], shape: shape(["a": window, "b": window])), [])
        XCTAssertEqual(
            memory.moves(windows: [window, row], shape: shape(["b": window], rows: ["a": row])),
            [move("a", "b")])
        XCTAssertEqual(
            memory.moves(windows: [window, row], shape: shape(["c": window], rows: ["b": row])), [])
    }

    /// Only a thread changed or a window forgotten is written: a cycle that
    /// sees the windows again changes nothing on disk.
    func testTheChangesAreTheThreadsNotTheSightings() {
        var memory = CodexWindowThreads()
        _ = memory.moves(windows: [window, other], shape: shape(["a": window, "x": other]))
        let disk = memory.remembered
        XCTAssertEqual(disk, [window: "a", other: "x"])
        _ = memory.moves(windows: [window, other], shape: shape(["a": window, "x": other]))
        XCTAssertTrue(memory.changes(since: disk).isEmpty)

        _ = memory.moves(windows: [window], shape: shape(["b": window]))
        XCTAssertEqual(
            memory.changes(since: disk),
            CodexWindowThreadChanges(remembered: [window: "b"], forgotten: [other]))
    }
}
