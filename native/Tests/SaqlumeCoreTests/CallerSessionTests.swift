#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

final class CallerSessionTests: XCTestCase {
    func testAScriptUnderTheSessionsShellBelongsToIt() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")
        let script = Self.process(pid: 300, parentPID: 200, name: "python3")
        let processes = [
            root,
            Self.process(pid: 200, parentPID: 100, name: "zsh"),
            script,
        ]
        let session = Self.session(id: "a", root: root.identity)

        let found = CallerSession.find(
            caller: script.identity, in: processes, sessions: [session], shape: .plain
        )

        XCTAssertEqual(found, session)
    }

    func testTheSessionsOwnProcessBelongsToItsSession() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")
        let session = Self.session(id: "a", root: root.identity)

        let found = CallerSession.find(
            caller: root.identity, in: [root], sessions: [session], shape: .plain
        )

        XCTAssertEqual(found, session)
    }

    func testAProcessOutsideEverySessionBelongsToNone() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")
        let script = Self.process(pid: 500, parentPID: 400, name: "python3")
        let processes = [
            root,
            Self.process(pid: 1, parentPID: 0, name: "launchd"),
            Self.process(pid: 400, parentPID: 1, name: "zsh"),
            script,
        ]

        let found = CallerSession.find(
            caller: script.identity,
            in: processes,
            sessions: [Self.session(id: "a", root: root.identity)],
            shape: .plain
        )

        XCTAssertNil(found)
    }

    func testAPidNobodyIsRunningUnderBelongsToNone() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")

        let found = CallerSession.find(
            caller: ProcessIdentity(pid: 999, startTime: 1_000, uid: 502),
            in: [root],
            sessions: [Self.session(id: "a", root: root.identity)],
            shape: .plain
        )

        XCTAssertNil(found)
    }

    func testAReusedPidDoesNotInheritTheSession() {
        // The agent that was pid 100 is gone and its number went to a stranger
        // that started later; the script below hangs under the stranger.
        let gone = ProcessIdentity(pid: 100, startTime: 1_000, uid: 502)
        let stranger = Self.process(pid: 100, parentPID: 1, name: "zsh", startTime: 9_000)
        let script = Self.process(pid: 300, parentPID: 100, name: "python3", startTime: 9_500)

        let found = CallerSession.find(
            caller: script.identity,
            in: [stranger, script],
            sessions: [Self.session(id: "a", root: gone)],
            shape: .plain
        )

        XCTAssertNil(found)
    }

    /// The socket named the caller when the connection was accepted; the table
    /// is read for the request. In between, the caller's number can have gone to
    /// a process that really is inside a session.
    func testACallerWhosePidNowBelongsToAnotherProcessBelongsToNone() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")
        let newOwner = Self.process(pid: 300, parentPID: 100, name: "python3", startTime: 5_000)
        let departed = ProcessIdentity(pid: 300, startTime: 2_000, uid: 502)
        let session = Self.session(id: "a", root: root.identity)

        XCTAssertNil(CallerSession.find(
            caller: departed, in: [root, newOwner], sessions: [session], shape: .plain
        ))
        XCTAssertEqual(
            CallerSession.find(
                caller: newOwner.identity, in: [root, newOwner], sessions: [session], shape: .plain
            ),
            session
        )
    }

    func testTwoProcessesWithTheCallersPidBelongToNone() {
        let root = Self.process(pid: 100, parentPID: 1, name: "claude")
        let first = Self.process(pid: 300, parentPID: 100, name: "python3", startTime: 2_000)
        let second = Self.process(pid: 300, parentPID: 1, name: "python3", startTime: 3_000)

        let found = CallerSession.find(
            caller: first.identity,
            in: [root, first, second],
            sessions: [Self.session(id: "a", root: root.identity)],
            shape: .plain
        )

        XCTAssertNil(found)
    }

    func testTheWalkStopsAtSixteenSteps() {
        // Root 100, then a chain: the caller is `depth` steps below the root.
        func found(depth: Int) -> TrackedAgentSession? {
            let root = Self.process(pid: 100, parentPID: 1, name: "claude")
            var processes = [root]
            for step in 1...depth {
                processes.append(Self.process(
                    pid: 100 + Int32(step), parentPID: 100 + Int32(step) - 1, name: "zsh"
                ))
            }
            return CallerSession.find(
                caller: processes[depth].identity,
                in: processes,
                sessions: [Self.session(id: "a", root: root.identity)],
                shape: .plain
            )
        }

        XCTAssertNotNil(found(depth: 16))
        XCTAssertNil(found(depth: 17))
    }

    func testAChildThatStartedBeforeItsKernelParentIsNotItsChild() {
        // The number the child's parent link names went to a process that
        // started after the child did: the link is stale, not a parent.
        let root = Self.process(pid: 100, parentPID: 1, name: "claude", startTime: 9_000)
        let script = Self.process(pid: 300, parentPID: 100, name: "python3", startTime: 2_000)
        let session = Self.session(id: "a", root: root.identity)

        XCTAssertNil(CallerSession.find(
            caller: script.identity, in: [root, script], sessions: [session], shape: .plain
        ))
    }

    func testAJobAdoptedByTheSharedServerBelongsToItsSession() {
        // The job hangs under the shared server the kernel draws, but the shape
        // moved it to the window running its thread, which is the session.
        let server = Self.process(pid: 50, parentPID: 1, name: "codex")
        let root = Self.process(pid: 100, parentPID: 1, name: "codex")
        let job = Self.process(pid: 300, parentPID: 50, name: "zsh")
        let session = Self.session(id: "a", root: root.identity)
        let adopted = ProcessTreeShape(adoptions: [job.identity: root.identity])

        XCTAssertEqual(
            CallerSession.find(
                caller: job.identity, in: [server, root, job], sessions: [session], shape: adopted
            ),
            session
        )
    }

    func testAJobAdoptedByAWindowOpenedAfterItBelongsToItsSession() {
        // A thread resumed in a window opened after its command began: the
        // adopter is younger than the job and the adoption stands.
        let server = Self.process(pid: 50, parentPID: 1, name: "codex", startTime: 500)
        let job = Self.process(pid: 300, parentPID: 50, name: "zsh", startTime: 1_000)
        let root = Self.process(pid: 100, parentPID: 1, name: "codex", startTime: 8_000)
        let session = Self.session(id: "a", root: root.identity)
        let adopted = ProcessTreeShape(adoptions: [job.identity: root.identity])

        XCTAssertEqual(
            CallerSession.find(
                caller: job.identity, in: [server, root, job], sessions: [session], shape: adopted
            ),
            session
        )
    }

    func testAJobUnderTheSharedServerBelongsToNoSessionOfTheWindowThatStartedIt() {
        // The server hangs under the window that happened to start it, and
        // the shape cuts it off: the plain parent walk would blame that window.
        let root = Self.process(pid: 100, parentPID: 1, name: "codex")
        let server = Self.process(pid: 50, parentPID: 100, name: "codex")
        let job = Self.process(pid: 300, parentPID: 50, name: "zsh")
        let session = Self.session(id: "a", root: root.identity)
        let cut = ProcessTreeShape(detached: [server.identity])

        XCTAssertEqual(
            CallerSession.find(
                caller: job.identity, in: [root, server, job], sessions: [session], shape: .plain
            ),
            session
        )
        XCTAssertNil(
            CallerSession.find(
                caller: job.identity, in: [root, server, job], sessions: [session], shape: cut
            )
        )
    }

    func testTheDetachedSharedServerItselfBelongsToNoSession() {
        // The server is the cut itself: nothing is above it, though the kernel
        // draws it under the window that started it.
        let root = Self.process(pid: 100, parentPID: 1, name: "codex")
        let server = Self.process(pid: 50, parentPID: 100, name: "codex")
        let session = Self.session(id: "a", root: root.identity)
        let cut = ProcessTreeShape(detached: [server.identity])

        XCTAssertEqual(
            CallerSession.find(
                caller: server.identity, in: [root, server], sessions: [session], shape: .plain
            ),
            session
        )
        XCTAssertNil(
            CallerSession.find(
                caller: server.identity, in: [root, server], sessions: [session], shape: cut
            )
        )
    }

    func testAJobAdoptedByAStrangerOfTheSameNumberBelongsToNone() {
        let root = Self.process(pid: 100, parentPID: 1, name: "codex")
        let job = Self.process(pid: 300, parentPID: 100, name: "zsh")
        let session = Self.session(id: "a", root: root.identity)
        let adopter = ProcessIdentity(pid: 100, startTime: 7_777, uid: 502)
        let adopted = ProcessTreeShape(adoptions: [job.identity: adopter])

        XCTAssertNil(
            CallerSession.find(
                caller: job.identity, in: [root, job], sessions: [session], shape: adopted
            )
        )
    }

    func testAServerUnderTheThreadServerSpeaksForTheThreadItNames() {
        // Codex 0.163 starts a thread's MCP servers under its shared server,
        // with nothing in their environment that says which thread.
        let window = Self.process(pid: 100, parentPID: 1, name: "codex")
        let server = Self.process(pid: 50, parentPID: 100, name: "codex")
        let mcp = Self.process(pid: 400, parentPID: 50, name: "saqlume-mcp", startTime: 2_000)
        let session = Self.session(id: "window", root: window.identity)
        let shape = ProcessTreeShape(
            detached: [server.identity],
            threadServers: [server.identity],
            rootByThread: [Self.thread: window.identity]
        )
        func place(_ thread: String?) -> CallerSession.Place {
            CallerSession.place(
                caller: mcp.identity, thread: thread,
                in: [window, server, mcp], sessions: [session], shape: shape
            )
        }

        XCTAssertEqual(place(Self.thread), .session(session))
        XCTAssertEqual(place(nil), .threadServer)
        XCTAssertEqual(place("9d7c1f3e-0000-4000-8000-000000000000"), .threadServer)
    }

    /// A thread of the owner's sent to the background goes on with no window,
    /// as a row of its own: a tool call naming it speaks for that row.
    func testAServerUnderTheThreadServerSpeaksForAThreadNoWindowShows() {
        let server = Self.process(pid: 50, parentPID: 1, name: "codex")
        let mcp = Self.process(pid: 400, parentPID: 50, name: "saqlume-mcp", startTime: 2_000)
        let row = ProcessIdentity(pid: 0, startTime: 1_500, uid: 502)
        let session = Self.session(id: "thread-row", root: row)
        let shape = ProcessTreeShape(
            detached: [server.identity],
            threadServers: [server.identity],
            rowByThread: [Self.thread: row]
        )

        XCTAssertEqual(
            CallerSession.place(
                caller: mcp.identity, thread: Self.thread,
                in: [server, mcp], sessions: [session], shape: shape
            ),
            .session(session)
        )
    }

    func testAThreadNamedAwayFromTheThreadServerCountsForNothing() {
        let window = Self.process(pid: 100, parentPID: 1, name: "codex")
        let claude = Self.process(pid: 200, parentPID: 1, name: "claude")
        let inClaude = Self.process(pid: 300, parentPID: 200, name: "python3")
        let stray = Self.process(pid: 500, parentPID: 1, name: "python3")
        let windowSession = Self.session(id: "window", root: window.identity)
        let claudeSession = Self.session(id: "claude", root: claude.identity)
        let shape = ProcessTreeShape(rootByThread: [Self.thread: window.identity])
        func place(_ caller: ProcessSnapshot) -> CallerSession.Place {
            CallerSession.place(
                caller: caller.identity, thread: Self.thread,
                in: [window, claude, inClaude, stray],
                sessions: [windowSession, claudeSession], shape: shape
            )
        }

        XCTAssertEqual(place(inClaude), .session(claudeSession))
        XCTAssertEqual(place(stray), .nowhere)
    }

    func testTheNearestOfTwoNestedSessionsAnswers() {
        let outer = Self.process(pid: 100, parentPID: 1, name: "claude")
        let inner = Self.process(pid: 200, parentPID: 100, name: "codex")
        let script = Self.process(pid: 300, parentPID: 200, name: "python3")
        let outerSession = Self.session(id: "outer", root: outer.identity)
        let innerSession = Self.session(id: "inner", root: inner.identity)

        let found = CallerSession.find(
            caller: script.identity,
            in: [outer, inner, script],
            sessions: [outerSession, innerSession],
            shape: .plain
        )

        XCTAssertEqual(found, innerSession)
    }

    // `claude -p` started from a session's shell, with its MCP server under
    // it, a second before the next cycle: on 2026-11-21 the probes' first
    // `describe_tracker` read the outer session's project, and a write would
    // have gone to its tracker signed with its name.
    func testAnAgentTheLastCycleDidNotSeeIsNotYetPlaced() {
        let nested = Self.nestedAgent()

        let place = CallerSession.place(
            caller: nested.server.identity, thread: nil,
            in: nested.processes, sessions: [nested.outerSession], shape: .plain,
            judged: [nested.outer.identity, nested.shell.identity]
        )

        XCTAssertEqual(place, .unsettled)
    }

    // The cycle saw it and found no session in it — a tool the agent's
    // binary runs, say: the walk goes on up, as it always did.
    func testAnAgentTheLastCycleSawAndLeftOutIsWalkedPast() {
        let nested = Self.nestedAgent()

        let place = CallerSession.place(
            caller: nested.server.identity, thread: nil,
            in: nested.processes, sessions: [nested.outerSession], shape: .plain,
            judged: Set(nested.processes.map(\.identity))
        )

        XCTAssertEqual(place, .session(nested.outerSession))
    }

    // A script younger than the last cycle under a shell younger than it is
    // the session's: only an agent's binary waits for the cycle.
    func testAProcessTheLastCycleDidNotSeeIsWalkedPastWhenItIsNoAgent() {
        let nested = Self.nestedAgent()

        let place = CallerSession.place(
            caller: nested.server.identity, thread: nil,
            in: nested.processes, sessions: [nested.outerSession], shape: .plain,
            judged: [nested.outer.identity, nested.inner.identity]
        )

        XCTAssertEqual(place, .session(nested.outerSession))
    }

    private struct NestedAgent {
        let outer: ProcessSnapshot
        let shell: ProcessSnapshot
        let inner: ProcessSnapshot
        let server: ProcessSnapshot
        let outerSession: TrackedAgentSession
        var processes: [ProcessSnapshot] { [outer, shell, inner, server] }
    }

    private static func nestedAgent() -> NestedAgent {
        let claude = "/Users/owner/.local/share/claude/versions/2.1.300"
        let outer = process(pid: 100, parentPID: 1, name: "claude", executable: claude)
        return NestedAgent(
            outer: outer,
            shell: process(pid: 200, parentPID: 100, name: "zsh"),
            inner: process(pid: 300, parentPID: 200, name: "claude", startTime: 2_000, executable: claude),
            server: process(pid: 400, parentPID: 300, name: "saqlume-mcp", startTime: 2_001),
            outerSession: session(id: "outer", root: outer.identity)
        )
    }

    private static let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"

    private static func process(
        pid: Int32,
        parentPID: Int32,
        name: String,
        startTime: UInt64 = 1_000,
        executable: String? = nil
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: 502),
            parentPID: parentPID,
            resolvedExecutablePath: executable ?? "/usr/bin/\(name)",
            cwd: "/Users/owner/probe",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: name
        )
    }

    private static func session(id: String, root: ProcessIdentity) -> TrackedAgentSession {
        TrackedAgentSession(
            id: id,
            vendor: .claude,
            rootIdentity: root,
            state: .working,
            stateSource: .process,
            cwdBasename: "project",
            lastSeenAt: Date(timeIntervalSince1970: 1_777_000_000)
        )
    }
}
