import Foundation
import XCTest
@testable import SaqlumeCore

/// What the helper says about an agent waiting for the owner, and which sessions
/// he told it to stop watching — as both travel and as both are stored.
final class WaitingAttentionWireTests: XCTestCase {
    /// The two fields ride the session when it waits and are absent when it does
    /// not — and a snapshot from a helper that never heard of them still reads.
    func testTheEpisodeTravelsWithTheSessionAndOnlyWhileItWaits() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let waiting = AgentSession(
            id: "s",
            vendor: .claude,
            state: "waitingInput",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            waitingSince: since,
            attention: SessionAttention.unseen.rawValue
        )

        let payload = try ProtocolCodec.encodeDomain(waiting)
        XCTAssertNotNil(payload["waiting_since"])
        XCTAssertEqual(payload["attention"], .string("unseen"))
        let round = try ProtocolCodec.decodeDomain(AgentSession.self, from: payload)
        XCTAssertEqual(round.waitingSince, since)
        XCTAssertEqual(round.attention, "unseen")

        var older = payload
        older["waiting_since"] = nil
        older["attention"] = nil
        let fromBefore = try ProtocolCodec.decodeDomain(AgentSession.self, from: older)
        XCTAssertNil(fromBefore.waitingSince)
        XCTAssertNil(fromBefore.attention)
    }

    /// A question on the agent's screen rides the session as `asking_since`,
    /// whatever its state, and is absent while there is none.
    func testAQuestionOnTheScreenTravelsWithTheSessionAndOnlyWhileItIsThere() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let asking = AgentSession(
            id: "s",
            vendor: .claude,
            state: "waitingInput",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            askingSince: since
        )

        let payload = try ProtocolCodec.encodeDomain(asking)
        XCTAssertNotNil(payload["asking_since"])
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload).askingSince, since)
        var older = payload
        older["asking_since"] = nil
        XCTAssertNil(try ProtocolCodec.decodeDomain(AgentSession.self, from: older).askingSince)
        // Carried by the copies that mark the episode.
        XCTAssertEqual(asking.marked(attention: .seen).askingSince, since)

        let resting = AgentSession(
            id: "s", vendor: .claude, state: "waitingInput", cwdBasename: "saqlume",
            startedAt: since, pid: 42
        )
        XCTAssertNil(try ProtocolCodec.encodeDomain(resting)["asking_since"])
    }

    /// The job's own clock and the call it earns ride with the session. The
    /// call is on the wire only while it is being made — a session not calling
    /// says nothing, exactly as a helper too old to call says nothing.
    func testTheCallOfAHeldSessionTravelsWithItAndOnlyWhileItCalls() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let held = AgentSession(
            id: "s",
            vendor: .claude,
            state: "backgroundJob",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            backgroundSince: since.addingTimeInterval(1_700),
            jobHeldSince: since,
            jobAsksOutLoud: true
        )

        let payload = try ProtocolCodec.encodeDomain(held)
        XCTAssertNotNil(payload["job_held_since"])
        XCTAssertEqual(payload["job_asks_out_loud"], .bool(true))
        let round = try ProtocolCodec.decodeDomain(AgentSession.self, from: payload)
        XCTAssertEqual(round.jobHeldSince, since)
        XCTAssertEqual(round.jobAsksOutLoud, true)

        var older = payload
        older["job_held_since"] = nil
        older["job_asks_out_loud"] = nil
        let fromBefore = try ProtocolCodec.decodeDomain(AgentSession.self, from: older)
        XCTAssertNil(fromBefore.jobHeldSince)
        XCTAssertNil(fromBefore.jobAsksOutLoud)
    }

    /// The question codex asked while its turn goes on rides with the
    /// session, its moment and its first line, and only while it calls
    /// (task 403).
    func testTheQuestionOfAWorkingSessionTravelsWithItAndOnlyWhileItCalls() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let asking = AgentSession(
            id: "s", vendor: .codex, state: "working", cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600), pid: 42,
            askedMidTurnSince: since, askedMidTurnText: "Какой вид взять?"
        )
        let payload = try ProtocolCodec.encodeDomain(asking)
        XCTAssertNotNil(payload["asked_mid_turn_since"])
        XCTAssertEqual(payload["asked_mid_turn_text"], .string("Какой вид взять?"))
        let round = try ProtocolCodec.decodeDomain(AgentSession.self, from: payload)
        XCTAssertEqual(round.askedMidTurnSince, since)
        XCTAssertEqual(round.askedMidTurnText, "Какой вид взять?")

        let quiet = AgentSession(
            id: "s", vendor: .codex, state: "working", cwdBasename: "saqlume", startedAt: since, pid: 42
        )
        let none = try ProtocolCodec.encodeDomain(quiet)
        XCTAssertNil(none["asked_mid_turn_since"])
        XCTAssertNil(none["asked_mid_turn_text"])
    }

    /// The kind of the API error a waiting session's turn ended on rides
    /// with it as the agent spelled it, and a snapshot without it — any
    /// other wait, or a helper before task 130 — reads as none.
    func testTheFailureOfAWaitingSessionsTurnTravelsWithIt() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let failed = AgentSession(
            id: "s",
            vendor: .claude,
            state: "waitingInput",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            waitingSince: since,
            turnFailure: "server_error"
        )

        let payload = try ProtocolCodec.encodeDomain(failed)
        XCTAssertEqual(payload["turn_failure"], .string("server_error"))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload).turnFailure, "server_error")

        var older = payload
        older["turn_failure"] = nil
        XCTAssertNil(try ProtocolCodec.decodeDomain(AgentSession.self, from: older).turnFailure)
    }

    /// The owner's compaction rides with the session: when the one going on
    /// began, and the last that ended. A snapshot without them, a helper
    /// before task 318, reads as none.
    func testTheOwnersCompactionTravelsWithTheSession() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let compacting = AgentSession(
            id: "s",
            vendor: .claude,
            state: "working",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            compactingSince: since,
            agentCompactingSince: since.addingTimeInterval(-200),
            lastCompaction: CompactionSpan(startedAt: since.addingTimeInterval(-90), endedAt: since.addingTimeInterval(-60))
        )

        let payload = try ProtocolCodec.encodeDomain(compacting)
        XCTAssertNotNil(payload["compacting_since"])
        XCTAssertNotNil(payload["agent_compacting_since"])
        guard case .object(let last)? = payload["last_compaction"] else {
            return XCTFail("no last compaction: \(String(describing: payload["last_compaction"]))")
        }
        XCTAssertEqual(Set(last.keys), ["started_at", "ended_at"])
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload), compacting)

        var older = payload
        older["compacting_since"] = nil
        older["last_compaction"] = nil
        older["agent_compacting_since"] = nil
        let fromBefore = try ProtocolCodec.decodeDomain(AgentSession.self, from: older)
        XCTAssertNil(fromBefore.compactingSince)
        XCTAssertNil(fromBefore.lastCompaction)
        XCTAssertNil(fromBefore.agentCompactingSince)
    }

    /// The question of permission a session waits on rides with it — its
    /// tool, what it does, when it asked — and a snapshot without it, any
    /// other state or a helper before task 195, reads as none.
    func testTheQuestionOfPermissionASessionWaitsOnTravelsWithIt() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let asking = AgentSession(
            id: "s",
            vendor: .claude,
            state: "waitingPermission",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            waitingSince: since,
            permissionAsk: PermissionAsk(tool: "Bash", what: "git push", at: since)
        )

        let payload = try ProtocolCodec.encodeDomain(asking)
        XCTAssertEqual(payload["permission_ask"], .object([
            "tool": .string("Bash"),
            "what": .string("git push"),
            "at": .string(ProtocolCodec.wireMoment(since)),
        ]))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload), asking)

        let bare = AgentSession(
            id: "s", vendor: .claude, state: "waitingPermission", cwdBasename: "saqlume", startedAt: since, pid: 42,
            permissionAsk: PermissionAsk(tool: "mcp__x__y", what: nil, at: since)
        )
        guard case let .object(ask)? = try ProtocolCodec.encodeDomain(bare)["permission_ask"] else {
            return XCTFail("no question")
        }
        XCTAssertNil(ask["what"], "a question the bridge could not name says its tool alone")

        var older = payload
        older["permission_ask"] = nil
        XCTAssertNil(try ProtocolCodec.decodeDomain(AgentSession.self, from: older).permissionAsk)
        // Only while it stands: the row's other copies carry it as they are.
        XCTAssertEqual(asking.marked(attention: .seen).permissionAsk, asking.permissionAsk)
        XCTAssertEqual(asking.with(own: true).permissionAsk, asking.permissionAsk)
    }

    /// While the guard holds the question, it carries its number and the
    /// answers the window may give; the question alone without them.
    func testTheQuestionOfPermissionCarriesItsAnswersWhileTheGuardHoldsIt() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        var ask = PermissionAsk(tool: "Bash", what: "git add *", at: since)
        ask.id = "p1"
        ask.sessionId = "s1"
        ask.options = [PermissionOption(kind: .allow), PermissionOption(kind: .rule, text: "git add *"),
                       PermissionOption(kind: .acceptEdits), PermissionOption(kind: .deny)]
        let row = AgentSession(
            id: "s", vendor: .claude, state: "waitingPermission", cwdBasename: "saqlume", startedAt: since, pid: 42,
            permissionAsk: ask
        )
        let payload = try ProtocolCodec.encodeDomain(row)
        XCTAssertEqual(payload["permission_ask"], .object([
            "tool": .string("Bash"),
            "what": .string("git add *"),
            "at": .string(ProtocolCodec.wireMoment(since)),
            "id": .string("p1"),
            "session_id": .string("s1"),
            "options": .array([
                .object(["kind": .string("allow")]),
                .object(["kind": .string("rule"), "text": .string("git add *")]),
                .object(["kind": .string("accept_edits")]),
                .object(["kind": .string("deny")]),
            ]),
        ]))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload), row)
        XCTAssertEqual(row.with(permissionQuestion: nil).permissionAsk, PermissionAsk(tool: "Bash", what: "git add *", at: since))
    }

    /// The mirror field for work rides by the same rule: present while the agent
    /// works, absent otherwise, and absent from a helper that never heard of it.
    func testTheWorkEpisodeTravelsWithTheSessionAndOnlyWhileItWorks() throws {
        let since = Date(timeIntervalSince1970: 1_777_000_400)
        let working = AgentSession(
            id: "s",
            vendor: .claude,
            state: "working",
            cwdBasename: "saqlume",
            startedAt: since.addingTimeInterval(-3_600),
            pid: 42,
            workingSince: since
        )

        let payload = try ProtocolCodec.encodeDomain(working)
        XCTAssertNotNil(payload["working_since"])
        XCTAssertNil(payload["waiting_since"])
        let round = try ProtocolCodec.decodeDomain(AgentSession.self, from: payload)
        XCTAssertEqual(round.workingSince, since)
        XCTAssertNil(round.waitingSince)

        var older = payload
        older["working_since"] = nil
        let fromBefore = try ProtocolCodec.decodeDomain(AgentSession.self, from: older)
        XCTAssertNil(fromBefore.workingSince)
    }

    /// Muted sessions are the owner's choice and live with the other choices:
    /// absent is nobody, the identifiers travel as written, and every helper the
    /// settings pass through carries them whole.
    func testMutedSessionsAreCarriedInBothEncodingsAndByEveryHelper() throws {
        let stored = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off"}"#.utf8)
        )
        XCTAssertEqual(stored.mutedSessions, [])

        let chosen = Settings(sleepMode: .off, mutedSessions: ["kj", "a-later-build"])
        let onDisk = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(chosen))
        XCTAssertEqual(onDisk.mutedSessions, ["kj", "a-later-build"])

        let payload = try ProtocolCodec.encodeDomain(chosen)
        XCTAssertNotNil(payload["muted_sessions"])
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(Settings.self, from: payload).mutedSessions,
            ["kj", "a-later-build"]
        )

        XCTAssertEqual(chosen.withTelegramEnabled(true).mutedSessions, ["kj", "a-later-build"])
    }

    /// Stopping to watch a session silences one thing. When that session is
    /// working again the silence has done its work, and the owner asked to hear
    /// of whatever it asks next — so the choice ends with the episode rather than
    /// with the session. A session that is not working keeps its silence; one
    /// nobody silenced is untouched.
    func testASilencedSessionIsWatchedAgainOnceItIsWorking() {
        let settings = Settings(sleepMode: .off, mutedSessions: ["went-back", "still-waiting"])

        let watched = settings.watchingAgain(sessionsAtWorkAgain: ["went-back", "never-muted"])

        XCTAssertEqual(watched.mutedSessions, ["still-waiting"])
        XCTAssertEqual(watched.sleepMode, .off, "nothing else moved")
        XCTAssertEqual(
            settings.watchingAgain(sessionsAtWorkAgain: ["nobody"]).mutedSessions,
            ["went-back", "still-waiting"]
        )
        XCTAssertEqual(
            Settings(sleepMode: .off).watchingAgain(sessionsAtWorkAgain: ["a"]).mutedSessions,
            []
        )
    }

    /// The one write the helper makes on the owner's behalf: a session in or out
    /// of the muted list, once, in order, with nothing else touched.
    func testMutingIsIdempotentAndUnmutingRemovesOnlyThatSession() {
        let settings = Settings(sleepMode: .off, mutedSessions: ["a"])

        let muted = settings.withSession("b", muted: true)
        XCTAssertEqual(muted.mutedSessions, ["a", "b"])
        XCTAssertEqual(muted.withSession("b", muted: true).mutedSessions, ["a", "b"])
        XCTAssertEqual(muted.withSession("a", muted: false).mutedSessions, ["b"])
        XCTAssertEqual(muted.withSession("nobody", muted: false).mutedSessions, ["a", "b"])
        XCTAssertEqual(muted.sleepMode, .off)
    }

    /// A silence keeps the time it began, for the panel to say how long a row
    /// has gone unwatched: muting again does not restart it, unmuting forgets
    /// it, and it travels and is stored beside the list — a file from before
    /// the time was kept reads with no times, and a time for a session nobody
    /// silenced is dropped.
    func testASilenceKeepsTheTimeItBeganWhereverItGoes() throws {
        let first = Date(timeIntervalSince1970: 1_777_000_000)
        let later = first.addingTimeInterval(600)

        let muted = Settings(sleepMode: .off).withSession("a", muted: true, since: first)
        XCTAssertEqual(muted.mutedSince, ["a": first])
        XCTAssertEqual(muted.withSession("a", muted: true, since: later).mutedSince, ["a": first])
        XCTAssertEqual(muted.withSession("a", muted: false).mutedSince, [:])
        XCTAssertEqual(muted.withSession("b", muted: true).mutedSince, ["a": first])
        XCTAssertEqual(
            muted.watchingAgain(sessionsAtWorkAgain: ["a"]).mutedSince, [:]
        )

        let onDisk = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(muted))
        XCTAssertEqual(onDisk.mutedSince, ["a": first])
        let payload = try ProtocolCodec.encodeDomain(muted)
        XCTAssertNotNil(payload["muted_since"])
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(Settings.self, from: payload).mutedSince,
            ["a": first]
        )

        let older = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off","mutedSessions":["a"]}"#.utf8)
        )
        XCTAssertEqual(older.mutedSessions, ["a"])
        XCTAssertEqual(older.mutedSince, [:])
        XCTAssertEqual(
            Settings(sleepMode: .off, mutedSessions: ["a"], mutedSince: ["a": first, "gone": later])
                .mutedSince,
            ["a": first]
        )
        XCTAssertEqual(
            Settings(sleepMode: .off).keepingMutedSessions(of: muted).mutedSince,
            ["a": first]
        )
    }
}
