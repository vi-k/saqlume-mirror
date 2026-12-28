import Foundation
import XCTest
@testable import SaqlumeCore

final class SessionTrackerTests: XCTestCase {

    /// Three sources, and the order between them is the whole point: an event
    /// with a time on it beats the agent's own file, and the file beats a guess
    /// made from processor use.
    func testAHookBeatsTheSessionFileAndTheFileBeatsProcessorUse() throws {
        let signatureProvider = SessionSignatureProvider(signatures: [
            "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex":
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
        ])
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: signatureProvider,
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(name: "что вчера?", reportedState: .waitingInput)
            ),
            monitoredUID: 501
        )
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let fromFile = tracker.reconcile(processes: [agentSnapshot()], events: [], now: now)

        let published = try XCTUnwrap(fromFile.sessions.first)
        XCTAssertEqual(published.state, .waitingInput)
        XCTAssertEqual(published.stateSource, .agentFile)
        XCTAssertEqual(published.name, "что вчера?")

        let fromHook = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "PreToolUse",
                sessionID: "hook-session",
                timestamp: now
            )],
            now: now.addingTimeInterval(1)
        )

        let reported = try XCTUnwrap(fromHook.sessions.first)
        XCTAssertEqual(reported.state, .working)
        XCTAssertEqual(reported.stateSource, .hook)
        XCTAssertEqual(reported.name, "что вчера?", "a hook says nothing about the name")
    }

    /// A session that has only just started is not working: nobody has given it
    /// a turn. `SessionStart` is the one hook in the list that reports no act of
    /// the agent, and read as work it left every freshly started session saying
    /// «Работает» until the ten-minute freshness ran out — while the session's
    /// own file said `idle` twenty seconds after the start and was not believed.
    func testAJustStartedSessionWaitsForTheOwnerRatherThanWorks() throws {
        let start = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(
                    name: "saqlume",
                    reportedState: .waitingInput,
                    stateReportedAt: start.addingTimeInterval(18),
                    sessionID: "hook-session"
                )
            )
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "SessionStart",
                sessionID: "hook-session",
                timestamp: start
            )],
            now: start.addingTimeInterval(60)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.state, .waitingInput)
        XCTAssertNotNil(session.waitingSince, "the owner's move, and the clock runs")
        XCTAssertNil(session.workingSince)
    }

    /// The one start that is not a beginning. Compaction fires `SessionStart` in
    /// the middle of a turn under the session's own identifier, and a row that
    /// read it as the owner's move would say «ждёт» over an agent at work — and
    /// start an episode of waiting he never earned.
    func testAStartUnderTheSameSessionInTheMiddleOfATurnChangesNothing() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "PreToolUse", sessionID: "session-a", timestamp: base)],
            now: base
        )

        let compacted = try XCTUnwrap(
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: [hookEvent(
                    name: "SessionStart",
                    sessionID: "session-a",
                    timestamp: base.addingTimeInterval(1)
                )],
                now: base.addingTimeInterval(1)
            ).sessions.first
        )

        XCTAssertEqual(compacted.state, .working)
        XCTAssertEqual(compacted.workingSince, base, "the same turn, not a new one")
        XCTAssertNil(compacted.waitingSince)
    }

    /// `/compact` typed between turns. Codex says `PreCompact` and `PostCompact`
    /// around it and nothing else — no prompt, no `Stop` — so a row that did not
    /// hear the pair kept the word of the turn before: 2026-09-29 the owner
    /// watched codex compact for a minute and forty-seven seconds under the
    /// mark for «ждёт». Afterwards the move is the owner's again.
    func testACompactionTypedBetweenTurnsIsWorkAndLeavesTheSessionWaiting() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map { [hookEvent(name: $0, sessionID: "s", timestamp: now)] } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "PreToolUse")
        _ = try tick(1, "Stop")
        XCTAssertEqual(try tick(30).state, .waitingInput)

        let compacting = try tick(34, "PreCompact")
        XCTAssertEqual(compacting.state, .working)
        XCTAssertEqual(compacting.workingSince, base.addingTimeInterval(34))
        XCTAssertNil(compacting.waitingSince)
        XCTAssertEqual(try tick(140).state, .working, "the compaction runs as long as it runs")

        _ = try tick(141, "PostCompact")
        let done = try tick(141 + SessionTracker.waitingConfirmationDelay)
        XCTAssertEqual(done.state, .waitingInput)
        XCTAssertEqual(done.waitingSince, base.addingTimeInterval(141))
    }

    /// The owner's `/compact` is said apart from the rest of work: the
    /// window holds a prompt of the Conversation until it ends, and sends
    /// again one the agent dropped meanwhile (the owner's task 318). The
    /// compaction Claude Code prepares in the background after an answer
    /// (`PreCompact(auto)` with no pair) shuts no input, and is not said.
    func testTheOwnersCompactionIsSaidFromItsStartToItsEnd() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil, _ compaction: String? = nil) throws
            -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map {
                    [HookEvent(vendor: .codex, event: $0, sessionID: "s", cwdBasename: "project",
                               timestamp: now, compaction: compaction)]
                } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "UserPromptSubmit")
        let prepared = try tick(10, "PreCompact", "auto")
        XCTAssertNil(prepared.compactingSince, "the agent's own, in the background")
        _ = try tick(11, "Stop")
        XCTAssertNil(try tick(30).compactingSince)
        XCTAssertNil(try tick(30).lastCompaction)

        let compacting = try tick(34, "PreCompact", "manual")
        XCTAssertEqual(compacting.compactingSince, base.addingTimeInterval(34))
        XCTAssertEqual(try tick(40, "SessionStart").compactingSince, base.addingTimeInterval(34),
                       "Claude Code starts the session again inside it")
        XCTAssertEqual(try tick(60).compactingSince, base.addingTimeInterval(34))

        let done = try tick(61, "PostCompact", "manual")
        XCTAssertNil(done.compactingSince)
        XCTAssertEqual(done.lastCompaction,
                       CompactionSpan(startedAt: base.addingTimeInterval(34), endedAt: base.addingTimeInterval(61)))
        XCTAssertEqual(try tick(100, "UserPromptSubmit").lastCompaction?.endedAt, base.addingTimeInterval(61),
                       "the last one stays said")
    }

    /// The agent's own compaction is said too, holding nothing: «показывать,
    /// промпт не держать» (the owner on task 318, 2026-12-14). Claude Code's
    /// background one says its start as the turn goes on and its end only
    /// at the next request; the turn's next word ends it. One inside a turn
    /// goes on a minute with nothing else said but `SessionStart`.
    func testTheAgentsOwnCompactionIsSaidUntilTheSessionsNextWord() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil, _ compaction: String? = nil) throws
            -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map {
                    [HookEvent(vendor: .codex, event: $0, sessionID: "s", cwdBasename: "project",
                               timestamp: now, compaction: compaction)]
                } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "UserPromptSubmit")
        let prepared = try tick(10, "PreCompact", "auto")
        XCTAssertEqual(prepared.agentCompactingSince, base.addingTimeInterval(10))
        XCTAssertNil(prepared.compactingSince, "the agent's own holds nothing")
        XCTAssertNil(try tick(11, "PreToolUse").agentCompactingSince, "the turn goes on beside it")

        _ = try tick(20, "PostToolUse")
        XCTAssertEqual(try tick(21, "PreCompact", "auto").agentCompactingSince, base.addingTimeInterval(21))
        XCTAssertEqual(try tick(50).agentCompactingSince, base.addingTimeInterval(21))
        XCTAssertEqual(try tick(75, "SessionStart").agentCompactingSince, base.addingTimeInterval(21),
                       "Claude Code starts the session again inside it")
        let done = try tick(76, "PostCompact", "auto")
        XCTAssertNil(done.agentCompactingSince)
        XCTAssertNil(done.lastCompaction, "nothing to send again: nothing was held")

        _ = try tick(80, "PreCompact", "auto")
        XCTAssertNil(try tick(81, "Stop").agentCompactingSince)
    }

    /// The owner's trial of task 318 on 2026-12-14: «информации о том, что
    /// идёт compact, я не увидел». Claude Code's own files say nothing of a
    /// compaction — its job said `blocked` all the nineteen seconds of it —
    /// and a word of theirs put down after the hook's may outrank the hook's
    /// work. The owner's compaction is said all the same: it is the hook's
    /// word alone, not the row's state.
    func testTheOwnersCompactionIsSaidWhateverTheSessionFileSays() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first)
        }
        func file(_ state: AgentSessionState, at offset: TimeInterval) {
            reader.metadata = AgentSessionMetadata(
                name: "saqlume",
                reportedState: state,
                stateReportedAt: base.addingTimeInterval(offset)
            )
        }

        file(.waitingInput, at: -30)
        _ = try state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)], at: 1)
        var start = hookEvent(name: "PreCompact", sessionID: "hook-session", timestamp: base.addingTimeInterval(10))
        start = HookEvent(vendor: start.vendor, event: start.event, sessionID: start.sessionID,
                          cwdBasename: start.cwdBasename, timestamp: start.timestamp, compaction: "manual")
        file(.waitingInput, at: 10.1)
        let compacting = try state(after: [start], at: 11)
        XCTAssertEqual(compacting.compactingSince, base.addingTimeInterval(10))
        XCTAssertEqual(try state(after: [], at: 25).compactingSince, base.addingTimeInterval(10))
    }

    /// A compaction whose `PostCompact` never comes — cut short, failed —
    /// ends with the next word of the turn's end or the owner's, and the
    /// word of its start lasts no longer than any word of the hooks: the
    /// window does not hold a prompt for ever (task 318, requirement 6).
    func testTheOwnersCompactionWithNoEndEndsWithTheNextWordOrItsFreshness() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil, _ compaction: String? = nil) throws
            -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map {
                    [HookEvent(vendor: .codex, event: $0, sessionID: "s", cwdBasename: "project",
                               timestamp: now, compaction: compaction)]
                } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "PreCompact", "manual")
        let interrupted = try tick(5, "Interrupt")
        XCTAssertNil(interrupted.compactingSince)
        XCTAssertEqual(interrupted.lastCompaction,
                       CompactionSpan(startedAt: base, endedAt: base.addingTimeInterval(5)))

        _ = try tick(100, "PreCompact", "manual")
        XCTAssertEqual(try tick(300).compactingSince, base.addingTimeInterval(100))
        XCTAssertNil(try tick(100 + 601).compactingSince, "no longer than the hooks' word")
    }

    /// Codex also compacts on its own inside a turn, and then the pair is two
    /// words in the middle of work: the turn goes on after it, and a row that
    /// read `PostCompact` as the end of anything would call the owner over an
    /// agent still at work.
    func testACompactionInsideATurnLeavesTheTurnWorking() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map { [hookEvent(name: $0, sessionID: "s", timestamp: now)] } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "PreToolUse")
        _ = try tick(5, "PreCompact")
        _ = try tick(60, "PostCompact")
        let after = try tick(60 + SessionTracker.waitingConfirmationDelay + 1)
        XCTAssertEqual(after.state, .working)
        XCTAssertEqual(after.workingSince, base, "the same turn, not a new one")
        XCTAssertNil(after.waitingSince)
    }

    /// Claude's `/compact` says the same pair with a start of the session in
    /// between: in 2.1.284 `SessionStart` comes under the same identifier after
    /// `PreCompact` and before `PostCompact`. 2026-09-29 one ran forty-one
    /// seconds under «ждёт». The start in the middle is bookkeeping, and must
    /// not make the session forget what it was doing before the compaction.
    func testAStartInsideACompactionDoesNotForgetWhatCameBefore() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
            let now = base.addingTimeInterval(second)
            return try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map { [hookEvent(name: $0, sessionID: "s", timestamp: now)] } ?? [],
                now: now
            ).sessions.first)
        }
        _ = try tick(0, "PreToolUse")
        _ = try tick(1, "Stop")
        XCTAssertEqual(try tick(30).state, .waitingInput)

        XCTAssertEqual(try tick(34, "PreCompact").state, .working)
        let started = try tick(74, "SessionStart")
        XCTAssertEqual(started.state, .working)
        XCTAssertEqual(started.workingSince, base.addingTimeInterval(34))

        _ = try tick(75, "PostCompact")
        let done = try tick(75 + SessionTracker.waitingConfirmationDelay)
        XCTAssertEqual(done.state, .waitingInput)
        XCTAssertEqual(done.waitingSince, base.addingTimeInterval(75))
    }

    /// Who started a session travels the way its name does: only the agent's own
    /// file can say, and a session without one is the owner's.
    func testWhoStartedTheSessionTravelsFromTheFile() throws {
        let signatureProvider = SessionSignatureProvider(signatures: [
            "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex":
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
        ])
        func tracker(reading metadata: AgentSessionMetadata?) -> SessionTracker {
            SessionTracker(
                recognizer: AgentRecognizer(
                    pathResolver: SessionPathResolver(),
                    signatureProvider: signatureProvider,
                    argumentClassifier: NoEphemeralArgumentClassifier()
                ),
                metadataReader: FixedSessionMetadataReader(metadata: metadata),
                monitoredUID: 501
            )
        }
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let byProgram = tracker(reading: AgentSessionMetadata(
            name: "observer-sessions-e2",
            reportedState: nil,
            origin: .program
        )).reconcile(processes: [agentSnapshot()], events: [], now: now)
        XCTAssertEqual(try XCTUnwrap(byProgram.sessions.first).origin, .program)

        let withoutAFile = tracker(reading: nil)
            .reconcile(processes: [agentSnapshot()], events: [], now: now)
        XCTAssertEqual(try XCTUnwrap(withoutAFile.sessions.first).origin, .owner)
    }

    func testAcceptedHookEventRemainsBoundUntilTheNextSuccessfulProcessReconciliation() throws {
        let fixture: ReusedPIDFixture = try decodeSessionFixture("reused-pid")
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let root = try XCTUnwrap(fixture.scans[0].first)
        let tracker = makeTracker()
        let event = HookEvent(
            vendor: .codex,
            event: "PermissionRequest",
            sessionID: "durable-hook-session",
            cwdBasename: URL(fileURLWithPath: root.cwd ?? "").lastPathComponent,
            timestamp: now
        )

        XCTAssertTrue(tracker.acceptHookEvent(event))
        let delta = tracker.reconcile(
            processes: fixture.scans[0],
            events: [],
            now: now.addingTimeInterval(1)
        )

        XCTAssertEqual(delta.sessions.first?.agentSessionID, "durable-hook-session")
        XCTAssertEqual(delta.sessions.first?.state, .waitingPermission)
        XCTAssertEqual(delta.sessions.first?.stateSource, .hook)
        XCTAssertEqual(delta.sessions.first?.lastHookEventAt, now)

        let later = tracker.reconcile(
            processes: fixture.scans[0],
            events: [],
            now: now.addingTimeInterval(30)
        )
        XCTAssertEqual(later.sessions.first?.lastHookEventAt, now)
        XCTAssertEqual(later.sessions.first?.lastSeenAt, now.addingTimeInterval(30))
    }

    func testReusedPIDStartsDistinctIdentityAndEndsOldSessionAfterSecondMiss() throws {
        let fixture: ReusedPIDFixture = try decodeSessionFixture("reused-pid")
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let first = tracker.reconcile(processes: fixture.scans[0], events: [], now: now)
        let reused = tracker.reconcile(
            processes: fixture.scans[1],
            events: [],
            now: now.addingTimeInterval(5)
        )
        let confirmed = tracker.reconcile(
            processes: fixture.scans[1],
            events: [],
            now: now.addingTimeInterval(10)
        )

        XCTAssertEqual(first.started.map(\.rootIdentity), [fixture.scans[0][0].identity])
        XCTAssertEqual(reused.started.map(\.rootIdentity), [fixture.scans[1][0].identity])
        XCTAssertEqual(Set(reused.sessions.map(\.rootIdentity)), Set([
            fixture.scans[0][0].identity,
            fixture.scans[1][0].identity,
        ]))
        XCTAssertEqual(confirmed.ended.map(\.rootIdentity), [fixture.scans[0][0].identity])
        XCTAssertEqual(confirmed.sessions.map(\.rootIdentity), [fixture.scans[1][0].identity])
    }

    func testNewTrackerRecoversStableActiveSessionFromLiveProcess() throws {
        let fixture: ReusedPIDFixture = try decodeSessionFixture("reused-pid")
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let beforeRestart = makeTracker().reconcile(
            processes: fixture.scans[0], events: [], now: now
        )

        let recovered = makeTracker().reconcile(
            processes: fixture.scans[0],
            events: [],
            now: now.addingTimeInterval(5)
        )

        let recoveredSession = try XCTUnwrap(recovered.sessions.first)
        let originalSession = try XCTUnwrap(beforeRestart.sessions.first)
        XCTAssertEqual(recovered.sessions.count, 1)
        XCTAssertEqual(recoveredSession.id, originalSession.id)
        XCTAssertEqual(recoveredSession.state, .activeInferred)
        XCTAssertEqual(recoveredSession.stateSource, .process)
    }

    func testActivityIsDecidedAtTheThresholdNotFarFromIt() {
        // Values chosen far on either side of 0.5 make the assertion pass whatever
        // unit the percentage is in, which is exactly how a wrong unit survived. The
        // type now names the unit, so the wrong one no longer compiles.
        let cases: [(cpuPercent: MachineCPUShare, state: AgentSessionState)] = [
            (MachineCPUShare(percent: 0), .idleInferred),
            (MachineCPUShare(percent: 0.4), .idleInferred),
            (MachineCPUShare(percent: 0.5), .idleInferred),
            (MachineCPUShare(percent: 0.6), .activeInferred),
        ]

        for entry in cases {
            let tracker = makeTracker()
            let delta = tracker.reconcile(
                processes: [agentSnapshot(cpuPercent: entry.cpuPercent)],
                events: [],
                now: Date(timeIntervalSince1970: 1_777_000_400)
            )

            XCTAssertEqual(delta.sessions[0].state, entry.state, "\(entry.cpuPercent.percent)")
            XCTAssertEqual(delta.sessions[0].stateSource, .process, "\(entry.cpuPercent.percent)")
        }
    }

    func testMapsSupportedHookStatesAsReported() throws {
        let cases: [(event: String, state: AgentSessionState)] = [
            ("SessionStart", .waitingInput),
            ("PermissionRequest", .waitingPermission),
            ("Stop", .waitingInput),
            // A turn cut short leaves the session exactly where a finished one
            // does: waiting for the owner to say what to do differently.
            ("Interrupt", .waitingInput),
            ("PreCompact", .working),
            ("SubagentStart", .runningSubagents),
            ("PossiblyStuck", .possiblyStuck),
        ]

        for item in cases {
            let tracker = makeTracker()
            let now = Date(timeIntervalSince1970: 1_777_000_400)
            let event = HookEvent(
                vendor: .codex,
                event: item.event,
                sessionID: "hook-session",
                cwdBasename: "project",
                timestamp: now
            )

            let delta = tracker.reconcile(
                processes: [agentSnapshot()], events: [event], now: now
            )

            let session = try XCTUnwrap(delta.sessions.first)
            XCTAssertEqual(session.agentSessionID, "hook-session", item.event)
            XCTAssertEqual(session.state, item.state, item.event)
            XCTAssertEqual(session.stateSource, .hook, item.event)
        }
    }

    /// Every event Saqlume asks an agent to send has to be a word this tracker
    /// turns into a state. The two lists live apart — one is what the helper
    /// writes into the agent's configuration, the other is the vocabulary here —
    /// and nothing but this case holds them together. An event asked for and not
    /// understood costs nothing visible: the state simply stays whatever it was,
    /// and the owner reads a stale word as the truth.
    func testEveryEventSaqlumeAsksForIsAWordTheTrackerKnows() throws {
        for vendor in AgentVendor.allCases {
            for event in HookConfigurationEditor.supportedEvents(for: vendor) {
                let tracker = makeTracker()
                let now = Date(timeIntervalSince1970: 1_777_000_400)
                func said(_ name: String, at timestamp: Date) -> HookEvent {
                    HookEvent(
                        vendor: .codex,
                        event: name,
                        sessionID: "hook-session",
                        cwdBasename: "project",
                        timestamp: timestamp
                    )
                }
                // The end of a compaction is heard only after its beginning:
                // alone it says nothing about what the session is doing.
                let before = event == "PostCompact"
                    ? [said("PreCompact", at: now.addingTimeInterval(-1))]
                    : []
                let delta = tracker.reconcile(
                    processes: [agentSnapshot()],
                    events: before + [said(event, at: now)],
                    now: now
                )

                // An end leaves the live list, so both are looked in: what is
                // asserted is that the event was heard, not where it landed.
                let session = try XCTUnwrap(
                    (delta.sessions + delta.ended).first,
                    "\(vendor) \(event)"
                )
                XCTAssertEqual(session.stateSource, .hook, "\(vendor) \(event)")
                XCTAssertEqual(session.lastHookEventAt, now, "\(vendor) \(event)")
            }
        }
    }

    /// The owner gave a session a task and the panel went on calling it waiting
    /// for a minute. Nothing was late: submitting a prompt was simply not among
    /// the events Saqlume asked Claude Code for, so the first word that could
    /// change the state was the first tool call — which is a whole thinking pass
    /// away.
    func testSubmittingAPromptIsAskedForSoWorkIsSeenWhenItStarts() {
        XCTAssertTrue(
            HookConfigurationEditor.supportedEvents(for: .claude)
                .contains("UserPromptSubmit")
        )
    }
    /// An agent that stops and waits for the owner starts an episode: it has a
    /// beginning, it is unseen until he says otherwise, and it ends the moment
    /// the agent moves again. The episode is the tracker's to keep, because both
    /// windows read it and neither could tell the other.
    func testWaitingIsAnEpisodeWithABeginningAndAnAttention() throws {
        let tracker = makeTracker()
        let stoppedAt = Date(timeIntervalSince1970: 1_777_000_400)

        let waiting = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: stoppedAt)],
            now: stoppedAt.addingTimeInterval(2)
        ).sessions.first)
        // The event's own time, not the tick that noticed it: the tick is up to
        // five seconds late, and «waiting for 12 minutes» should not drift by it.
        XCTAssertEqual(waiting.waitingSince, stoppedAt)
        XCTAssertEqual(waiting.attention, .unseen)

        // Another tick with nothing new keeps the episode as it was.
        let stillWaiting = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: stoppedAt.addingTimeInterval(7)
        ).sessions.first)
        XCTAssertEqual(stillWaiting.waitingSince, stoppedAt)
        XCTAssertEqual(stillWaiting.attention, .unseen)

        // The owner answers: the agent works, and there is no episode to speak of.
        let answered = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "UserPromptSubmit",
                sessionID: "hook-session",
                timestamp: stoppedAt.addingTimeInterval(60)
            )],
            now: stoppedAt.addingTimeInterval(61)
        ).sessions.first)
        XCTAssertEqual(answered.state, .working)
        XCTAssertNil(answered.waitingSince)
        XCTAssertNil(answered.attention)

        // Stopping again is a new episode, unseen again, with its own beginning.
        let secondStop = stoppedAt.addingTimeInterval(120)
        let waitingAgain = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: secondStop)],
            now: secondStop.addingTimeInterval(20)
        ).sessions.first)
        XCTAssertEqual(waitingAgain.waitingSince, secondStop)
        XCTAssertEqual(waitingAgain.attention, .unseen)
    }

    /// Work is an episode too, the mirror of waiting: a prompt begins it, every
    /// tool call and every subagent the agent sends out and takes back belongs
    /// to it, and a stop ends it. The owner reads it beside the load as «how
    /// long has this been going» — not since the session started, since the
    /// turn did. A reading of processor use has no beginning to report.
    func testWorkingIsAnEpisodeThatSubagentsDoNotInterrupt() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func event(_ name: String, at offset: TimeInterval, subagent: String? = nil) -> HookEvent {
            HookEvent(
                vendor: .codex,
                event: name,
                sessionID: "hook-session",
                cwdBasename: "project",
                timestamp: base.addingTimeInterval(offset),
                subagentID: subagent
            )
        }
        func state(
            after events: [HookEvent],
            at offset: TimeInterval,
            cpuPercent: MachineCPUShare = MachineCPUShare(percent: 3)
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot(cpuPercent: cpuPercent)],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first)
        }

        let guessed = try state(after: [], at: -10, cpuPercent: MachineCPUShare(percent: 60))
        XCTAssertEqual(guessed.state, .activeInferred)
        XCTAssertNil(guessed.workingSince, "a guess from processor use has no beginning")

        let started = try state(after: [event("UserPromptSubmit", at: 0)], at: 2)
        XCTAssertEqual(started.state, .working)
        XCTAssertEqual(started.workingSince, base, "the event's own time, not the tick that saw it")

        let toolCall = try state(after: [event("PreToolUse", at: 5)], at: 7)
        XCTAssertEqual(toolCall.workingSince, base, "a tool call is the same turn")

        let quiet = try state(after: [], at: 12)
        XCTAssertEqual(quiet.workingSince, base, "a tick with nothing new changes nothing")

        let handedOut = try state(after: [event("SubagentStart", at: 20, subagent: "a")], at: 21)
        XCTAssertEqual(handedOut.state, .runningSubagents)
        XCTAssertEqual(handedOut.workingSince, base, "handing work out does not start it over")

        let takenBack = try state(after: [event("SubagentStop", at: 30, subagent: "a")], at: 31)
        XCTAssertEqual(takenBack.state, .working)
        XCTAssertEqual(takenBack.workingSince, base, "nor does taking it back")

        let stopped = try state(after: [event("Stop", at: 40)], at: 60)
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertNil(stopped.workingSince, "a stop ends the work and begins the wait")
        XCTAssertEqual(stopped.waitingSince, base.addingTimeInterval(40))

        let again = try state(after: [event("UserPromptSubmit", at: 100)], at: 101)
        XCTAssertEqual(again.workingSince, base.addingTimeInterval(100), "a new turn is a new episode")
        XCTAssertNil(again.waitingSince)
    }

    /// Every state has a beginning, not only work and waiting: the panel says
    /// how long a row has slept as it says how long one has worked, by the
    /// owner's word of 2026-10-24, «время - это всегда время после смены
    /// состояния». A hook's own time when a hook moved it, the tick that saw it
    /// otherwise; carried while the state stays, begun again when it moves; and
    /// nothing for a load guessed at on first sight, which began no one knows when.
    func testEveryStateKeepsTheMomentItBegan() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(
            _ offset: TimeInterval,
            _ events: [HookEvent] = [],
            cpuPercent: MachineCPUShare = MachineCPUShare(percent: 0)
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot(cpuPercent: cpuPercent)],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first)
        }
        func hook(_ name: String, at offset: TimeInterval) -> HookEvent {
            hookEvent(name: name, sessionID: "hook-session", timestamp: base.addingTimeInterval(offset))
        }

        let guessed = try tick(-20)
        XCTAssertEqual(guessed.state, .idleInferred)
        XCTAssertNil(guessed.stateSince, "asleep since before the helper looked")
        XCTAssertNil(try tick(-15).stateSince, "and a tick does not make it known")

        let loaded = try tick(-10, cpuPercent: MachineCPUShare(percent: 60))
        XCTAssertEqual(loaded.state, .activeInferred)
        XCTAssertEqual(loaded.stateSince, base.addingTimeInterval(-10), "the tick that saw it move")

        let started = try tick(2, [hook("UserPromptSubmit", at: 0)])
        XCTAssertEqual(started.state, .working)
        XCTAssertEqual(started.stateSince, base, "the event's own time")
        XCTAssertEqual(try tick(7, [hook("PreToolUse", at: 5)]).stateSince, base, "the same state")

        let stopped = try tick(60, [hook("Stop", at: 40)])
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.stateSince, base.addingTimeInterval(40), "the stop, not its confirming")

        let answered = try tick(101, [hook("UserPromptSubmit", at: 100)])
        XCTAssertEqual(answered.stateSince, base.addingTimeInterval(100))

        // Ten minutes of nothing from the hooks and a process at rest: the word
        // has gone stale and the session sleeps from the tick that said so.
        let asleep = try tick(701)
        XCTAssertEqual(asleep.state, .idleInferred)
        XCTAssertEqual(asleep.stateSince, base.addingTimeInterval(701))
        XCTAssertEqual(try tick(721).stateSince, base.addingTimeInterval(701), "and sleeps on")

        let woken = try tick(801, [hook("UserPromptSubmit", at: 800)])
        XCTAssertEqual(woken.state, .working)
        XCTAssertEqual(woken.stateSince, base.addingTimeInterval(800))
    }

    /// A hook event says which session it is and never which process, so the
    /// tracker used to answer that by vendor and directory — and refused to
    /// answer at all when one directory held two sessions, leaving both on
    /// their own files for good. The file has no word for «asking permission»,
    /// so the owner watched a session ask him for a decision and saw the mark
    /// for a question. The file does carry the identifier the events carry, and
    /// that settles which process an event belongs to.
    func testTwoSessionsInOneDirectoryAreToldApartByWhatTheyCallThemselves() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: SessionSignatureProvider(signatures: [
                    "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex":
                        ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                ]),
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: MetadataPerProcess(byPID: [
                42: AgentSessionMetadata(
                    name: "first", reportedState: .working, sessionID: "s-first"
                ),
                43: AgentSessionMetadata(
                    name: "second", reportedState: .working, sessionID: "s-second"
                ),
            ]),
            monitoredUID: 501
        )
        let processes = [
            agentSnapshot(pid: 42, startTime: 100),
            agentSnapshot(pid: 43, startTime: 200),
        ]

        let delta = tracker.reconcile(
            processes: processes,
            events: [hookEvent(
                name: "PermissionRequest",
                sessionID: "s-second",
                timestamp: base
            )],
            now: base.addingTimeInterval(1)
        )

        let first = try XCTUnwrap(delta.sessions.first { $0.name == "first" })
        let second = try XCTUnwrap(delta.sessions.first { $0.name == "second" })
        XCTAssertEqual(second.state, .waitingPermission, "the event named this one")
        XCTAssertEqual(second.stateSource, .hook)
        XCTAssertEqual(second.agentSessionID, "s-second", "bound, so it reports the name it gave")
        XCTAssertEqual(first.state, .working)
        XCTAssertEqual(
            first.stateSource, .agentFile,
            "an event that named another session is not this one's, however few are here"
        )
    }

    /// A session can change directory while its process stays where it was
    /// started — into a worktree, for one — and its events then carry the new
    /// name while the process carries the old. Whose event it is was already
    /// answered by the identifier the process itself publishes, so the name of
    /// a directory cannot be what throws the event away before that is read.
    /// The owner met the other reading of it: `arch` moved into a worktree at
    /// 12:52:30 on 2026-09-13, every event its hook sent afterwards was
    /// dropped, and the row spent the rest of the day on the agent file alone.
    func testAnEventNamingThisSessionIsHersFromAnotherDirectory() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(
                name: "arch", reportedState: .working, sessionID: "s-arch"
            ),
        ]))

        let delta = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [HookEvent(
                vendor: .codex,
                event: "Stop",
                sessionID: "s-arch",
                cwdBasename: "worktree",
                timestamp: base
            )],
            now: base.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(
            session.stateSource, .hook,
            "the session an event names is proof; the directory it ran in is not"
        )
        XCTAssertEqual(session.state, .waitingInput)
    }

    /// One process, two threads. Every live codex process on the owner's machine
    /// held two thread locks when this was measured (2026-09-14), and nothing
    /// outside the events says which of them a turn belongs to — so an event
    /// naming either of them came from this process.
    func testAProcessWritingTwoThreadsOwnsTheEventsOfBoth() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(
                name: nil, reportedState: nil, sessionIDs: ["thread-a", "thread-b"]
            ),
        ]))

        let delta = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [HookEvent(
                vendor: .codex,
                event: "PreToolUse",
                sessionID: "thread-b",
                cwdBasename: "clone",
                timestamp: base
            )],
            now: base.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.stateSource, .hook)
        XCTAssertEqual(session.state, .working)
        XCTAssertEqual(session.agentSessionID, "thread-b")
    }

    /// And the other half of the same day. A codex run started by an agent works
    /// in one directory and is launched from another — `codex exec -C` leaves the
    /// process where it began — so its own events, carrying the directory of the
    /// work, found no process at all, and the row stood open to whatever the
    /// directory of the launch sent it. A session of the same vendor ended a turn
    /// there at 18:58:43 on 2026-09-14, and the run wore the mark that calls the
    /// owner for the rest of its life, over a turn it had not ended and an input
    /// it could not take: the run was headless.
    func testAStopFromAnotherSessionCannotTakeAProcessThatNamesItsOwnThreads() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(
                name: nil, reportedState: nil, sessionIDs: ["own-thread"]
            ),
        ]))

        let delta = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [hookEvent(name: "Stop", sessionID: "a-stranger", timestamp: base)],
            now: base.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNotEqual(
            session.stateSource, .hook,
            "a stop from another session is not this one's, however alone it stands"
        )
        XCTAssertFalse(session.state.isWaitingForOwner)
    }

    /// Since 0.157.1 a codex window holds no thread of its own — a shared
    /// server keeps them — so nothing about the process says which thread it
    /// shows, and on 2026-09-27 both of the owner's codex rows stood under the
    /// names of their directories, `/rename` or not. An event bound to the row
    /// by its directory does say it: its session is the thread, and the index
    /// names the thread. Asked again every cycle, because a rename sends no
    /// event at all.
    func testAWindowOntoTheSharedServerIsNamedAfterTheThreadItsEventsBoundItTo() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let index = ThreadIndex(names: ["thread-a": "enarche-codex"])
        let tracker = makeTracker(metadataReader: SharedServerWindows(pids: [42], index: index))

        let unbound = tracker.reconcile(processes: [agentSnapshot()], events: [], now: base)
        XCTAssertNil(try XCTUnwrap(unbound.sessions.first).name, "no event, no thread")

        let bound = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [
                hookEvent(name: "SessionStart", sessionID: "thread-a", timestamp: base.addingTimeInterval(1)),
                hookEvent(
                    name: "UserPromptSubmit", sessionID: "thread-a", timestamp: base.addingTimeInterval(1.5)
                ),
            ],
            now: base.addingTimeInterval(2)
        )
        let session = try XCTUnwrap(bound.sessions.first)
        XCTAssertEqual(session.agentSessionID, "thread-a")
        XCTAssertEqual(session.name, "enarche-codex")

        index.rename("thread-a", to: "codex2")
        let renamed = tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: base.addingTimeInterval(7)
        )
        XCTAssertEqual(try XCTUnwrap(renamed.sessions.first).name, "codex2", "a rename sends no event")
    }

    /// Two windows in one directory are still a guess between two: the event
    /// binds neither, so neither takes a name from it.
    func testTwoWindowsOntoTheSharedServerInOneDirectoryStayUnnamed() {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: SharedServerWindows(
            pids: [42, 43], index: ThreadIndex(names: ["thread-a": "enarche-codex"])
        ))

        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, startTime: 100),
                agentSnapshot(pid: 43, startTime: 200),
            ],
            events: [hookEvent(name: "UserPromptSubmit", sessionID: "thread-a", timestamp: base)],
            now: base.addingTimeInterval(1)
        )

        XCTAssertEqual(delta.sessions.count, 2)
        XCTAssertTrue(delta.sessions.allSatisfy { $0.name == nil })
    }

    /// The shared server ends a thread when it unloads it — a minute after the
    /// last window lets go of it, `/new` included — and not when a window
    /// closes. Its `SessionEnd` is about the thread, so it cannot close the row
    /// of a window that is still there. The window's own end is the end of its
    /// process, and that still closes the row.
    func testAnEndFromTheSharedServerDoesNotCloseAWindowThatIsStillThere() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: SharedServerWindows(
            pids: [42], index: ThreadIndex(names: [:])
        ))
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "UserPromptSubmit", sessionID: "thread-a", timestamp: base)],
            now: base
        )

        let unloaded = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "SessionEnd", sessionID: "thread-a", timestamp: base.addingTimeInterval(60))],
            now: base.addingTimeInterval(61)
        )
        XCTAssertTrue(unloaded.ended.isEmpty, "a thread was unloaded, not the window closed")
        XCTAssertEqual(unloaded.sessions.map(\.rootIdentity.pid), [42])

        _ = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(66))
        let gone = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(71))
        XCTAssertEqual(gone.ended.map(\.stateSource), [.process], "the process going is the end")
        XCTAssertTrue(gone.sessions.isEmpty)
    }

    /// Nor when a scan missed the window in the cycle the end arrived. The end
    /// of a row whose process is missing is read at once — an agent sends it a
    /// second before it exits — and an ended row stays off the list for the
    /// rest of its process, so a window that was only missed would lose its row
    /// for good.
    func testAnEndFromTheSharedServerDoesNotCloseAWindowAScanMissed() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: SharedServerWindows(
            pids: [42], index: ThreadIndex(names: [:])
        ))
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "UserPromptSubmit", sessionID: "thread-a", timestamp: base)],
            now: base
        )

        let missed = tracker.reconcile(
            processes: [],
            events: [hookEvent(name: "SessionEnd", sessionID: "thread-a", timestamp: base.addingTimeInterval(60))],
            now: base.addingTimeInterval(61)
        )
        XCTAssertTrue(missed.ended.isEmpty)

        let back = tracker.reconcile(processes: [agentSnapshot()], events: [], now: base.addingTimeInterval(66))
        XCTAssertEqual(back.sessions.map(\.rootIdentity.pid), [42], "the window is still there")
    }

    /// Two codex windows and the shared server the first of them started, the
    /// way the owner's machine stood on 2026-09-27: the server hangs under
    /// `development` (42) and runs the threads of both. Under it an MCP server
    /// that works for no thread in particular, and a shell running a command
    /// for the thread `enarche` (43) shows — the shell a program of macOS's own
    /// whose environment the kernel will not hand over, the command an ordinary
    /// one that carries `CODEX_THREAD_ID`.
    private func sharedServerMachine(
        commandPath: String = "/opt/homebrew/bin/python3",
        secondWindowCWD: String = "/Users/example/enarche"
    ) -> [ProcessSnapshot] {
        func process(
            _ pid: Int32, parent: Int32, start: UInt64, path: String, cwd: String,
            percent: Double = 0.1, tty: String? = nil
        ) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: start, uid: 501),
                parentPID: parent,
                resolvedExecutablePath: path,
                cwd: cwd,
                cpuPercent: MachineCPUShare(percent: percent),
                residentBytes: 1_024,
                basename: URL(fileURLWithPath: path).lastPathComponent,
                tty: tty
            )
        }
        let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        return [
            process(42, parent: 1, start: 100, path: codex, cwd: "/Users/example/development", tty: "ttys001"),
            process(43, parent: 1, start: 200, path: codex, cwd: secondWindowCWD, tty: "ttys002"),
            process(50, parent: 42, start: 300, path: codex, cwd: "/Users/example/development"),
            process(51, parent: 50, start: 301, path: "/opt/homebrew/bin/node", cwd: "/Users/example/enarche"),
            process(52, parent: 50, start: 400, path: "/bin/zsh", cwd: "/Users/example/enarche"),
            process(53, parent: 52, start: 401, path: commandPath, cwd: "/Users/example/enarche", percent: 30),
            process(54, parent: 52, start: 402, path: codex, cwd: "/Users/example/enarche/review"),
        ]
    }

    private func sharedServerTracker(
        arguments: CountingArgumentReader,
        windows: Set<pid_t> = [42, 43],
        loaded: ServerThreads? = nil,
        index: ThreadIndex = ThreadIndex(names: [:]),
        folders: [pid_t: String] = [:]
    ) -> SessionTracker {
        makeTracker(
            argumentClassifier: SharedServerClassifier(pids: [50]),
            metadataReader: SharedServerWindows(pids: windows, index: index, loaded: loaded, folders: folders),
            arguments: arguments
        )
    }

    private func enarcheEvent(_ name: String, at timestamp: Date) -> HookEvent {
        HookEvent(
            vendor: .codex, event: name, sessionID: "thread-b", cwdBasename: "enarche",
            timestamp: timestamp
        )
    }

    /// The server is no window's work, so it leaves the tree of the one that
    /// started it, and whatever it runs for a thread goes to the window that
    /// thread's events are bound to. Measured on the owner's machine before
    /// this: `development` held five processes and `enarche` one, and a long
    /// test run of `enarche` would have been `development`'s load — its work by
    /// the processor, and its forgotten process by the rule.
    func testTheSharedServerLeavesTheWindowThatStartedItAndItsCommandsGoHome() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(
            models: [:], threads: [53: "thread-b", 54: "thread-b"]
        ))
        let processes = sharedServerMachine()
        _ = tracker.reconcile(
            processes: processes, events: [enarcheEvent("UserPromptSubmit", at: base)], now: base
        )

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5))

        let identities = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity.pid, $0.identity) })
        XCTAssertEqual(delta.treeShape.detached, [try XCTUnwrap(identities[50])])
        XCTAssertEqual(delta.treeShape.adoptions, [
            try XCTUnwrap(identities[53]): try XCTUnwrap(identities[43]),
            try XCTUnwrap(identities[54]): try XCTUnwrap(identities[43]),
        ])
        // What an MCP server of the thread's, under the server and naming no
        // thread, is found by (`CallerSession`).
        XCTAssertEqual(delta.treeShape.threadServers, [try XCTUnwrap(identities[50])])
        XCTAssertEqual(delta.treeShape.rootByThread["thread-b"], try XCTUnwrap(identities[43]))
        let development = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertEqual(
            development.state, .idleInferred,
            "the command burning under the server is not the work of the window that started it"
        )
        let tree = ProcessTreeBuilder(processes: processes, shape: delta.treeShape)
        XCTAssertEqual(tree.aggregate(root: development.rootIdentity)?.identities, [development.rootIdentity])
        XCTAssertEqual(
            Set(try XCTUnwrap(tree.aggregate(root: try XCTUnwrap(identities[43]))).identities.map(\.pid)),
            [43, 53, 54]
        )
    }

    /// What the walk read of each process under the server goes out with
    /// the shape (task 150): whether the kernel handed over an environment
    /// and the thread in it. An MCP server's is read and names none; a shell
    /// of macOS's own hands over nothing, and the command under it names its
    /// thread.
    func testTheShapeCarriesWhatTheWalkReadOfEachProcess() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(
            models: [:], threads: [53: "thread-b", 54: "thread-b"], environments: [51]
        ))
        let processes = sharedServerMachine()
        _ = tracker.reconcile(
            processes: processes, events: [enarcheEvent("UserPromptSubmit", at: base)], now: base
        )

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5))

        let identities = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity.pid, $0.identity) })
        let read = delta.treeShape.environments
        XCTAssertEqual(read[try XCTUnwrap(identities[51])], RunEnvironment(carries: true))
        XCTAssertEqual(read[try XCTUnwrap(identities[52])], RunEnvironment(carries: false))
        XCTAssertEqual(read[try XCTUnwrap(identities[53])], RunEnvironment(carries: true, thread: "thread-b"))
    }

    /// A session a thread started is the child of the window that shows the
    /// thread, and its tab is that window's — not the window that happened to
    /// start the server both of them climb through.
    func testASessionAThreadStartedBelongsToTheWindowShowingTheThread() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(
            models: [:], threads: [53: "thread-b", 54: "thread-b"]
        ))
        let processes = sharedServerMachine()
        _ = tracker.reconcile(
            processes: processes, events: [enarcheEvent("UserPromptSubmit", at: base)], now: base
        )

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5))

        let enarche = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 43 })
        let review = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 54 })
        XCTAssertEqual(review.parentSessionID, enarche.id)
        XCTAssertEqual(review.ancestorTTY, "ttys002")
    }

    /// A process under the server that names no thread belongs to no window:
    /// an MCP server serves every thread, and a shell whose environment cannot
    /// be read says nothing. Nor does a command whose thread no window is
    /// bound to.
    func testWhatTheServerRunsForNoWindowBelongsToNone() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(
            models: [:], threads: [53: "thread-nobody-shows", 54: "thread-nobody-shows"]
        ))
        let processes = sharedServerMachine()
        _ = tracker.reconcile(
            processes: processes, events: [enarcheEvent("UserPromptSubmit", at: base)], now: base
        )

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5))

        XCTAssertEqual(delta.treeShape.adoptions, [:])
        let tree = ProcessTreeBuilder(processes: processes, shape: delta.treeShape)
        for session in delta.sessions where session.rootIdentity.pid != 54 {
            let members = Set(try XCTUnwrap(tree.aggregate(root: session.rootIdentity)).identities.map(\.pid))
            XCTAssertTrue(members.isDisjoint(with: [50, 51, 52, 53]), "\(session.rootIdentity.pid): \(members)")
        }
    }

    /// The environment of a process is read once for as long as it runs the
    /// same program, and again when it becomes another. A command is forked
    /// from the server and only then turns into itself, so a read in that
    /// moment finds the server's environment and no thread; kept, it would
    /// have held for the life of the command.
    func testTheThreadOfAProcessIsReadOncePerProgramItRuns() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let arguments = CountingArgumentReader(models: [:], threads: [53: "thread-b"])
        let tracker = sharedServerTracker(arguments: arguments)
        _ = tracker.reconcile(
            processes: sharedServerMachine(commandPath: "/bin/zsh"),
            events: [enarcheEvent("UserPromptSubmit", at: base)],
            now: base
        )
        _ = tracker.reconcile(
            processes: sharedServerMachine(commandPath: "/bin/zsh"), events: [], now: base.addingTimeInterval(5)
        )
        XCTAssertEqual(arguments.reads(of: 53), 1)

        _ = tracker.reconcile(processes: sharedServerMachine(), events: [], now: base.addingTimeInterval(10))
        _ = tracker.reconcile(processes: sharedServerMachine(), events: [], now: base.addingTimeInterval(15))

        XCTAssertEqual(arguments.reads(of: 53), 2, "once more for the program it became")
    }

    /// A window onto the shared server knows its thread before its first
    /// turn: the server holds the lock of every thread it has loaded, and
    /// codex's own table of threads says in which directory each one was
    /// started — from the `/rename` that writes it down. The owner met the lack of it twice on 2026-09-27 — `/rename`
    /// in a new window at 13:19 and again at 13:52 — and the rows stood under
    /// their directories while cmux, which shows the title codex writes into
    /// the terminal, had the names at once.
    ///
    /// The thread is the window's own word from then on, so an event naming
    /// it is the window's whatever directory it was sent from.
    func testAWindowOntoTheSharedServerKnowsItsThreadBeforeItsFirstTurn() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let loaded = ServerThreads([
            LoadedAgentThread(
                id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex"),
            LoadedAgentThread(
                id: "thread-b", cwd: "/Users/example/enarche",
                loadedAt: base.addingTimeInterval(1), name: "my2"),
        ])
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(models: [:]), loaded: loaded)
        let processes = sharedServerMachine()

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))

        let development = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        let enarche = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 43 })
        XCTAssertEqual(development.agentSessionID, "thread-a")
        XCTAssertEqual(development.name, "codex")
        XCTAssertEqual(enarche.agentSessionID, "thread-b")
        XCTAssertEqual(enarche.name, "my2")
        XCTAssertEqual(
            loaded.askedAbout, [[try XCTUnwrap(processes.first { $0.identity.pid == 50 }).identity]],
            "the server the cycle recognised, and nothing else"
        )

        let turn = tracker.reconcile(
            processes: processes,
            events: [HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "thread-a",
                cwdBasename: "worktree", timestamp: base.addingTimeInterval(3)
            )],
            now: base.addingTimeInterval(4)
        )
        let working = try XCTUnwrap(turn.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertEqual(working.stateSource, .hook, "the event names the window's own thread")
    }

    /// Two accounts in one project, the windows opened seconds apart: the
    /// thread of each is on the server of its own folder of settings, and the
    /// window opened last is not to take both (review of task 590).
    func testAThreadGoesToAWindowOfItsOwnFolderOfSettings() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let project = "/Users/example/development"
        func started(_ process: ProcessSnapshot, after seconds: TimeInterval) -> ProcessSnapshot {
            let at = UInt64((base.timeIntervalSince1970 + seconds) * 1_000_000)
            return ProcessSnapshot(
                identity: ProcessIdentity(pid: process.identity.pid, startTime: at, uid: 501),
                parentPID: process.parentPID, resolvedExecutablePath: process.resolvedExecutablePath,
                cwd: process.cwd, cpuPercent: process.cpuPercent, residentBytes: process.residentBytes,
                basename: process.basename, tty: process.tty)
        }
        let machine = sharedServerMachine(secondWindowCWD: project)
        let processes = [
            started(machine[0], after: 0), started(machine[1], after: 2), started(machine[2], after: 1),
        ]
        for folders in [[43: "/accounts/two"], [42: "/accounts/one", 43: "/accounts/two"]] as [[pid_t: String]] {
            var first = LoadedAgentThread(
                id: "thread-a", cwd: project, loadedAt: base.addingTimeInterval(3), name: "one")
            first.folder = folders[42]
            var second = LoadedAgentThread(
                id: "thread-b", cwd: project, loadedAt: base.addingTimeInterval(4), name: "two")
            second.folder = folders[43]
            let tracker = sharedServerTracker(
                arguments: CountingArgumentReader(models: [:]), loaded: ServerThreads([first, second]),
                folders: folders)

            let rows = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5)).sessions

            XCTAssertEqual(rows.first { $0.rootIdentity.pid == 42 }?.agentSessionID, "thread-a")
            XCTAssertEqual(rows.first { $0.rootIdentity.pid == 43 }?.agentSessionID, "thread-b")
        }
    }

    /// `/new` loads a new thread and leaves the old one loaded for a minute,
    /// and codex writes the new one into its table only at its first turn,
    /// its `/rename` or its unloading — measured on the owner's machine
    /// 2026-09-27, when a thread started by `/new` at 19:27:03 was still not
    /// in the table two minutes later. What says it is there is the mark the
    /// window leaves for every thread of its own, which the server's own
    /// companion never gets. The only window on the server, with such a
    /// thread loaded after its own, has moved on: the row drops the old name
    /// at once, and does not take it back from the identifier it had once the
    /// old thread is unloaded — which is what the owner met at 19:28, «после
    /// /new имя сохранилось».
    func testAfterNewTheWindowDropsTheOldNameAtOnceAndForGood() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let old = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let new = LoadedAgentThread(
            id: "thread-c", cwd: nil, loadedAt: base.addingTimeInterval(10), name: nil)
        let loaded = ServerThreads([old])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let processes = sharedServerMachine()
        func window(_ delta: SessionDelta) throws -> TrackedAgentSession {
            try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        }

        let before = try window(tracker.reconcile(
            processes: processes, events: [], now: base.addingTimeInterval(2)))
        XCTAssertEqual(before.name, "codex")
        XCTAssertEqual(before.agentSessionID, "thread-a")

        loaded.set([old, new])
        let moved = try window(tracker.reconcile(
            processes: processes, events: [], now: base.addingTimeInterval(11)))
        XCTAssertNil(moved.name, "the new thread has no name yet, and the old one's is not its")
        XCTAssertNil(moved.agentSessionID)

        loaded.set([new])
        let unloaded = tracker.reconcile(
            processes: processes,
            events: [HookEvent(
                vendor: .codex, event: "SessionEnd", sessionID: "thread-a",
                cwdBasename: "development", timestamp: base.addingTimeInterval(70)
            )],
            now: base.addingTimeInterval(71)
        )
        XCTAssertTrue(unloaded.ended.isEmpty, "the old thread was unloaded, the window is still there")
        XCTAssertNil(try window(unloaded).name, "the name the owner saw stay")
        XCTAssertNil(try window(unloaded).agentSessionID)

        loaded.set([LoadedAgentThread(
            id: "thread-c", cwd: "/Users/example/development",
            loadedAt: base.addingTimeInterval(10), name: "codex3")])
        let renamed = try window(tracker.reconcile(
            processes: processes, events: [], now: base.addingTimeInterval(76)))
        XCTAssertEqual(renamed.name, "codex3", "`/rename` writes the thread down")
        XCTAssertEqual(renamed.agentSessionID, "thread-c")
    }

    /// A window onto the shared server and what its threads' hooks say, for
    /// the cases of a thread left mid-turn (task 450). `/new` and
    /// `/resume <id>` work while a turn runs since Codex 0.180.0, and the
    /// order of the words is the one measured there on 2026-12-23.
    private final class MidTurn {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let loaded: ServerThreads
        let tracker: SessionTracker
        var processes: [ProcessSnapshot]

        init(_ make: (ServerThreads) -> SessionTracker, processes: [ProcessSnapshot]) {
            loaded = ServerThreads([])
            tracker = make(loaded)
            self.processes = processes
        }

        func thread(_ id: String, at seconds: TimeInterval, written: Bool = true) -> LoadedAgentThread {
            LoadedAgentThread(
                id: id, cwd: written ? "/Users/example/development" : nil,
                loadedAt: base.addingTimeInterval(seconds), name: written ? id : nil)
        }

        func event(_ name: String, _ thread: String, at seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .codex, event: name, sessionID: thread, cwdBasename: "development",
                timestamp: base.addingTimeInterval(seconds))
        }

        @discardableResult
        func cycle(at seconds: TimeInterval, _ events: [HookEvent] = [], _ threads: [LoadedAgentThread]? = nil) -> SessionDelta {
            if let threads { loaded.set(threads) }
            return tracker.reconcile(processes: processes, events: events, now: base.addingTimeInterval(seconds))
        }
    }

    private func midTurn(windows: Set<pid_t> = [42]) -> MidTurn {
        MidTurn(
            { self.sharedServerTracker(arguments: CountingArgumentReader(models: [:]), windows: windows, loaded: $0) },
            processes: sharedServerMachine())
    }

    private func windowRow(_ delta: SessionDelta) throws -> TrackedAgentSession {
        try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
    }

    private func threadRow(_ thread: String, _ delta: SessionDelta) -> TrackedAgentSession? {
        delta.sessions.first { $0.rootIdentity.pid == 0 && $0.agentSessionID == thread }
    }

    /// The thread a window leaves by `/new` while its turn runs is a
    /// conversation of its own from the first cycle on: a row at work since
    /// the turn began, its question of permission and its end told there,
    /// and nothing of it on the window's row (task 450).
    func testAThreadLeftMidTurnByNewIsARowOfItsOwn() throws {
        let codex = midTurn()
        codex.cycle(at: 2, [codex.event("SessionStart", "thread-a", at: 1)], [codex.thread("thread-a", at: 0)])
        let before = codex.cycle(at: 6, [
            codex.event("UserPromptSubmit", "thread-a", at: 5), codex.event("PreToolUse", "thread-a", at: 5.1),
        ])
        XCTAssertEqual(try windowRow(before).state, .working)
        XCTAssertNil(threadRow("thread-a", before))

        let unwritten = codex.thread("thread-c", at: 10, written: false)
        let left = codex.cycle(at: 11, [], [codex.thread("thread-a", at: 0), unwritten])
        let row = try XCTUnwrap(threadRow("thread-a", left), "the turn goes on with no window on it")
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.workingSince, codex.base.addingTimeInterval(5), "since the turn began")
        XCTAssertNil(try windowRow(left).agentSessionID)
        XCTAssertNil(try windowRow(left).lastHookEventAt, "the old thread's word is not the window's")
        XCTAssertNotEqual(try windowRow(left).stateSource, .hook)
        XCTAssertEqual(left.unnamedThreads[try windowRow(left).id], "thread-c")
        XCTAssertEqual(left.treeShape.rowByThread, ["thread-a": row.rootIdentity])

        codex.cycle(at: 16, [codex.event("PermissionRequest", "thread-a", at: 15)])
        let asks = codex.cycle(at: 27)
        XCTAssertEqual(threadRow("thread-a", asks)?.state, .waitingPermission)
        XCTAssertEqual(threadRow("thread-a", asks)?.attention, .unseen, "it calls the owner")
        XCTAssertNotEqual(try windowRow(asks).state, .waitingPermission)

        // The first turn of the new thread writes it down; the old one ends
        // its own and stays apart for as long as the server holds it.
        let both = [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 10)]
        let two = codex.cycle(at: 31, [
            codex.event("PostToolUse", "thread-a", at: 28), codex.event("Stop", "thread-a", at: 29),
            codex.event("SessionStart", "thread-c", at: 30), codex.event("UserPromptSubmit", "thread-c", at: 30.1),
        ], both)
        XCTAssertEqual(threadRow("thread-a", two)?.state, .waitingInput)
        XCTAssertEqual(try windowRow(two).agentSessionID, "thread-c")
        XCTAssertEqual(try windowRow(two).state, .working)
        let later = codex.cycle(at: 120, [codex.event("Stop", "thread-c", at: 40)])
        XCTAssertEqual(threadRow("thread-a", later)?.state, .waitingInput)
        XCTAssertEqual(later.treeShape.rootByThread["thread-c"]?.pid, 42)
        XCTAssertNil(later.treeShape.rootByThread["thread-a"])
    }

    /// The same by `/resume <id>`, into a thread already written down, and
    /// from a thread that waits for permission (task 450).
    func testAThreadLeftWaitingForPermissionByResumeIsARowOfItsOwn() throws {
        let codex = midTurn()
        codex.cycle(at: 2, [], [codex.thread("thread-a", at: 0)])
        codex.cycle(at: 6, [
            codex.event("UserPromptSubmit", "thread-a", at: 4), codex.event("PermissionRequest", "thread-a", at: 5),
        ])
        XCTAssertEqual(try windowRow(codex.cycle(at: 17)).state, .waitingPermission)

        let left = codex.cycle(at: 21, [], [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 20)])
        XCTAssertEqual(threadRow("thread-a", left)?.state, .waitingPermission)
        XCTAssertEqual(threadRow("thread-a", left)?.waitingSince, codex.base.addingTimeInterval(5))
        XCTAssertEqual(try windowRow(left).agentSessionID, "thread-c")
        XCTAssertNotEqual(try windowRow(left).state, .waitingPermission)
    }

    /// A thread at rest when the window left it goes on as the window's new
    /// one, as before (task 308): no row of its own. A turn that ended after
    /// the window left was running when it did (task 450).
    func testOnlyAThreadAtWorkWhenItWasLeftIsARowOfItsOwn() throws {
        for (stop, apart) in [(9.0, false), (10.5, true)] {
            let codex = midTurn()
            codex.cycle(at: 2, [], [codex.thread("thread-a", at: 0)])
            codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
            let left = codex.cycle(
                at: 11, [codex.event("Stop", "thread-a", at: stop)],
                [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 10, written: false)])
            XCTAssertEqual(threadRow("thread-a", left) != nil, apart, "a turn ended at \(stop), left at 10")
            let written = codex.cycle(
                at: 16, [codex.event("UserPromptSubmit", "thread-c", at: 15)],
                [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 10)])
            XCTAssertEqual(threadRow("thread-a", written) != nil, apart)
            XCTAssertEqual(try windowRow(written).agentSessionID, "thread-c")
        }
    }

    /// A message sent into the turn before `/new` begins no turn: Codex says
    /// `UserPromptSubmit` for it once the running command is over, on the
    /// thread the window has left. It brings no window back (task 450,
    /// measured on Codex 0.180.0).
    func testAMessageSentIntoTheTurnBringsNoWindowBack() throws {
        let codex = midTurn()
        codex.cycle(at: 2, [], [codex.thread("thread-a", at: 0)])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        let threads = [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 10, written: false)]
        // In the very cycle that sees the window gone, and in a later one.
        codex.cycle(at: 13, [codex.event("UserPromptSubmit", "thread-a", at: 12)], threads)
        let later = codex.cycle(at: 21, [codex.event("UserPromptSubmit", "thread-a", at: 20)])
        XCTAssertEqual(threadRow("thread-a", later)?.state, .working)
        XCTAssertNil(try windowRow(later).agentSessionID)
    }

    /// The window comes back to the thread it left: nothing says so at once —
    /// a thread already loaded gets no new lock and no hook. A turn begun
    /// there does, and so does the window's last other thread let go by the
    /// server. The row of the thread's own goes, and the window's takes its
    /// state over (task 450).
    func testTheWindowComesBackToTheThreadItLeft() throws {
        for byATurn in [true, false] {
            let codex = midTurn()
            let old = codex.thread("thread-a", at: 0)
            codex.cycle(at: 2, [], [old])
            codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
            codex.cycle(at: 16, [
                codex.event("UserPromptSubmit", "thread-c", at: 14), codex.event("Stop", "thread-c", at: 15),
            ], [old, codex.thread("thread-c", at: 10)])
            let rests = codex.cycle(at: 21, [codex.event("Stop", "thread-a", at: 20)])
            let row = try XCTUnwrap(threadRow("thread-a", rests))
            XCTAssertEqual(try windowRow(rests).agentSessionID, "thread-c")

            let back = byATurn
                ? codex.cycle(at: 31, [codex.event("UserPromptSubmit", "thread-a", at: 30)])
                : codex.cycle(at: 81, [], [old])
            XCTAssertNil(threadRow("thread-a", back), "one row to a conversation")
            XCTAssertEqual(back.ended.map(\.id), [row.id])
            XCTAssertEqual(try windowRow(back).agentSessionID, "thread-a")
            XCTAssertEqual(try windowRow(back).state, byATurn ? .working : .waitingInput)
            XCTAssertEqual(back.treeShape.rootByThread["thread-a"]?.pid, 42)
            XCTAssertNil(back.treeShape.rowByThread["thread-a"])

            // Its events are the window's again.
            let next = codex.cycle(at: 91, [codex.event("PreToolUse", "thread-a", at: 90)])
            XCTAssertEqual(try windowRow(next).state, .working)
            XCTAssertNil(threadRow("thread-a", next))
            // And left again at work, it is a row again.
            let again = codex.cycle(at: 101, [], [old, codex.thread("thread-d", at: 100, written: false)])
            XCTAssertEqual(threadRow("thread-a", again)?.state, .working)
        }
    }

    /// Left at work, both the thread the window came from and the one it
    /// went to next: each a row of its own (task 450).
    func testTwoThreadsLeftMidTurnAreTwoRows() throws {
        let codex = midTurn()
        let first = codex.thread("thread-a", at: 0)
        codex.cycle(at: 2, [], [first])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        let second = codex.thread("thread-c", at: 10)
        codex.cycle(at: 16, [codex.event("UserPromptSubmit", "thread-c", at: 14)], [first, second])
        let left = codex.cycle(at: 21, [], [first, second, codex.thread("thread-d", at: 20, written: false)])
        XCTAssertEqual(threadRow("thread-a", left)?.state, .working)
        XCTAssertEqual(threadRow("thread-c", left)?.state, .working)
        XCTAssertNil(try windowRow(left).agentSessionID)
    }

    /// A window started as `codex resume <id>` leaves that thread as any
    /// other: its command line says where it began, not where it is (task
    /// 450).
    func testAWindowStartedToResumeAThreadLeavesItMidTurn() throws {
        let codex = MidTurn(
            {
                self.sharedServerTracker(
                    arguments: CountingArgumentReader(models: [:], subcommands: [42: ["resume", "thread-a"]]), windows: [42], loaded: $0)
            },
            processes: sharedServerMachine())
        let old = codex.thread("thread-a", at: 0)
        codex.cycle(at: 2, [], [old])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        let threads = [old, codex.thread("thread-c", at: 10, written: false)]
        codex.cycle(at: 11, [], threads)
        let left = codex.cycle(at: 16)
        XCTAssertEqual(threadRow("thread-a", left)?.state, .working)
        XCTAssertNil(try windowRow(left).agentSessionID)
    }

    /// A thread's first turn and the window's `/resume` out of it, both
    /// before a cycle: the thread is a row of its own at once, with what it
    /// asked meanwhile (task 450, the first review, finding 2).
    func testAFirstTurnLeftBetweenTwoCyclesIsARowOfItsOwn() throws {
        for asked in [false, true] {
            let codex = midTurn()
            let old = codex.thread("thread-a", at: 0)
            codex.cycle(at: 2, [], [old])
            let events = [
                codex.event("UserPromptSubmit", "thread-a", at: 5), codex.event("SessionStart", "thread-b", at: 8.1),
            ] + (asked ? [codex.event("PermissionRequest", "thread-a", at: 9)] : [])
            codex.cycle(at: 11, events, [old, codex.thread("thread-b", at: 8)])
            let left = codex.cycle(at: 21)
            XCTAssertEqual(threadRow("thread-a", left)?.state, asked ? .waitingPermission : .working)
            XCTAssertEqual(try windowRow(left).agentSessionID, "thread-b")
        }
    }

    /// The turn's end and the window's `/resume` after it, both before a
    /// cycle: the thread was left at rest, and stays so on the cycles that
    /// follow (task 450, the first review, finding 3).
    func testAThreadEndedAndLeftBetweenTwoCyclesIsNoRow() throws {
        let codex = midTurn()
        let old = codex.thread("thread-a", at: 0)
        codex.cycle(at: 2, [], [old])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        let threads = [old, codex.thread("thread-b", at: 10)]
        for (second, events) in [(11.0, [codex.event("Stop", "thread-a", at: 8)]), (16, []), (21, [])] {
            let left = codex.cycle(at: second, events, threads)
            XCTAssertNil(threadRow("thread-a", left), "at \(second)")
            XCTAssertNotEqual(try windowRow(left).state, .working, "at \(second)")
            XCTAssertEqual(left.treeShape.rowByThread, [:])
        }
        let turned = codex.cycle(at: 26, [codex.event("UserPromptSubmit", "thread-b", at: 25)])
        XCTAssertNil(threadRow("thread-a", turned))
        XCTAssertEqual(try windowRow(turned).agentSessionID, "thread-b")
        XCTAssertEqual(turned.treeShape.rootByThread["thread-b"]?.pid, 42)
        XCTAssertNil(turned.treeShape.rowByThread["thread-a"])
    }

    /// A press on the row of a thread left at its question of permission
    /// opens a window that resumes it: the question is the window's row's at
    /// once, one that comes with the same cycle too, and the window it was
    /// left by, itself started to resume it, takes it back neither then nor
    /// once the new window is gone (task 450, the first review, finding 4).
    func testAWindowThatResumesAThreadLeftTakesItsQuestion() throws {
        for asksLater in [false, true] {
            let codex = MidTurn(
                {
                    self.sharedServerTracker(
                        arguments: CountingArgumentReader(
                            models: [:],
                            subcommands: [42: ["resume", "thread-a"], 43: ["resume", "thread-a"]]),
                        windows: [42, 43], loaded: $0)
                },
                processes: sharedServerMachine().filter { $0.identity.pid != 43 })
            let threads = [codex.thread("thread-a", at: 0), codex.thread("thread-b", at: 10)]
            codex.cycle(at: 2, [], [threads[0]])
            codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
            let ask = codex.event("PermissionRequest", "thread-a", at: asksLater ? 29 : 14)
            codex.cycle(at: 11, [], threads)
            let left = codex.cycle(at: 25, asksLater ? [] : [ask])
            XCTAssertEqual(threadRow("thread-a", left)?.state, asksLater ? .working : .waitingPermission)

            let resumer = ProcessSnapshot(
                identity: ProcessIdentity(
                    pid: 43, startTime: UInt64(codex.base.addingTimeInterval(28).timeIntervalSince1970 * 1_000_000), uid: 501),
                parentPID: 1, resolvedExecutablePath: codex.processes[0].resolvedExecutablePath,
                cwd: "/Users/example/development",
                cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1, basename: "codex")
            let without = codex.processes
            codex.processes.append(resumer)
            codex.cycle(at: 30, asksLater ? [ask] : [])
            let resumed = codex.cycle(at: 40)
            XCTAssertNil(threadRow("thread-a", resumed))
            let row = try XCTUnwrap(resumed.sessions.first { $0.rootIdentity.pid == 43 })
            XCTAssertEqual(row.agentSessionID, "thread-a")
            XCTAssertEqual(row.state, .waitingPermission, "asks later: \(asksLater)")
            XCTAssertEqual(resumed.treeShape.rootByThread["thread-b"]?.pid, 42)

            codex.processes = without
            for second in [45.0, 50, 55] { codex.cycle(at: second) }
            let gone = codex.cycle(at: 60)
            XCTAssertEqual(threadRow("thread-a", gone)?.state, .waitingPermission)
            XCTAssertEqual(gone.treeShape.rootByThread["thread-b"]?.pid, 42)
        }
    }

    /// The window goes back to the thread it left at work while its second
    /// one works, and that one ends before the first message there: nothing
    /// tells when the window went, so the second keeps what it holds, in a
    /// row of its own (task 450, the second review, finding 1).
    func testAThreadLeftForOneStillLoadedKeepsItsOwnThoughItEndedSince() throws {
        let codex = midTurn()
        let threads = [codex.thread("thread-a", at: 0), codex.thread("thread-b", at: 10)]
        codex.cycle(at: 2, [], [threads[0]])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        codex.cycle(at: 13, [codex.event("UserPromptSubmit", "thread-b", at: 12)], threads)
        codex.cycle(at: 20, [codex.event("Stop", "thread-a", at: 18)])
        let ended = codex.cycle(at: 41, [codex.event("Stop", "thread-b", at: 39)])
        XCTAssertNotNil(threadRow("thread-a", ended))
        XCTAssertNil(threadRow("thread-b", ended))

        var windows = CodexWindowThreads()
        let window = try windowRow(ended).rootIdentity
        XCTAssertEqual(windows.moves(windows: [window], shape: ended.treeShape), [])
        for (second, events) in [(61.0, [codex.event("UserPromptSubmit", "thread-a", at: 59)]), (66, []), (71, [])] {
            let back = codex.cycle(at: second, events)
            XCTAssertEqual(try windowRow(back).agentSessionID, "thread-a", "at \(second)")
            XCTAssertEqual(threadRow("thread-b", back)?.state, .waitingInput, "at \(second)")
            XCTAssertNil(threadRow("thread-a", back))
            XCTAssertEqual(windows.moves(windows: [window], shape: back.treeShape), [], "at \(second)")
        }
    }

    /// More unwritten threads than the other window accounts for put this
    /// one on one of them (task 308), and its thread at work is a row of its
    /// own meanwhile, the same cycle after cycle, with a turn begun between
    /// the two too. One of them let go, it is the window's again (task 450).
    func testAThreadAtWorkTakenForLeftComesBackWithTheCount() throws {
        for prompted in [5.0, 11.0] {
            let codex = midTurn(windows: [42, 43])
            let old = codex.thread("thread-a", at: 0)
            let other = LoadedAgentThread(
                id: "thread-b", cwd: "/Users/example/enarche", loadedAt: codex.base.addingTimeInterval(1), name: "b")
            codex.cycle(at: 2, [], [old, other])
            let one = codex.thread("thread-x", at: 10, written: false)
            let two = codex.thread("thread-y", at: 12, written: false)
            codex.cycle(at: 13, [codex.event("UserPromptSubmit", "thread-a", at: prompted)], [old, other, one, two])
            for second in [18.0, 23.0] {
                let taken = codex.cycle(at: second)
                XCTAssertEqual(threadRow("thread-a", taken)?.state, .working, "prompted at \(prompted)")
                XCTAssertTrue(taken.ended.isEmpty)
                XCTAssertNil(try windowRow(taken).agentSessionID)
            }
            let back = codex.cycle(at: 75, [], [old, other, two])
            XCTAssertNil(threadRow("thread-a", back))
            XCTAssertEqual(try windowRow(back).agentSessionID, "thread-a")
            XCTAssertEqual(try windowRow(back).state, .working)
        }
    }

    /// The main agent's stop with subagents out leaves its work going on:
    /// the thread left then is a row of its own (task 450).
    func testAThreadLeftWithSubagentsOutIsARowOfItsOwn() throws {
        let codex = midTurn()
        codex.cycle(at: 2, [], [codex.thread("thread-a", at: 0)])
        codex.cycle(at: 8, [
            codex.event("UserPromptSubmit", "thread-a", at: 5), codex.event("SubagentStart", "thread-a", at: 6),
            codex.event("Stop", "thread-a", at: 7),
        ])
        let left = codex.cycle(
            at: 11, [], [codex.thread("thread-a", at: 0), codex.thread("thread-c", at: 10, written: false)])
        XCTAssertEqual(threadRow("thread-a", left)?.state, .runningSubagents)
    }

    /// Two windows in two folders: the first turn of the new thread says
    /// whose it is, and the thread left behind at work then is a row of its
    /// own, though the word comes late (task 450).
    func testAThreadLeftMidTurnBesideAnotherWindowIsARowOnceTheNewOneIsWritten() throws {
        let codex = midTurn(windows: [42, 43])
        let old = codex.thread("thread-a", at: 0)
        let other = LoadedAgentThread(
            id: "thread-b", cwd: "/Users/example/enarche", loadedAt: codex.base.addingTimeInterval(1), name: "b")
        codex.cycle(at: 2, [], [old, other])
        codex.cycle(at: 6, [codex.event("UserPromptSubmit", "thread-a", at: 5)])
        codex.cycle(at: 11, [], [old, other, codex.thread("thread-c", at: 10, written: false)])
        codex.cycle(at: 21, [codex.event("Stop", "thread-a", at: 20)])
        let written = codex.cycle(
            at: 31, [codex.event("UserPromptSubmit", "thread-c", at: 30)], [old, other, codex.thread("thread-c", at: 10)])
        XCTAssertEqual(threadRow("thread-a", written)?.state, .waitingInput)
        XCTAssertEqual(try windowRow(written).agentSessionID, "thread-c")
    }

    /// After `/new` the only window on the server is on the thread that came
    /// in while it was alone, and its row says so: the thread the window
    /// shows, though nothing names it yet and the row is bound to none (task
    /// 308).
    func testAfterNewTheOnlyWindowIsOnItsNewThread() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let old = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let new = LoadedAgentThread(id: "thread-c", cwd: nil, loadedAt: base.addingTimeInterval(10), name: nil)
        let loaded = ServerThreads([old])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let processes = sharedServerMachine()
        _ = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))

        loaded.set([old, new])
        let moved = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(11))

        let window = try XCTUnwrap(moved.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertNil(window.agentSessionID)
        XCTAssertTrue(moved.rowsOnUnknownThreads.contains(window.id))
        XCTAssertEqual(moved.unnamedThreads[window.id], "thread-c")
    }

    /// A thread that came in while two windows were onto the server is
    /// neither's: the other one's `/new` looks the same. It stays nobody's
    /// once that window is gone, and so does one whose window made `/new`
    /// and closed between two answers. The window's own `/new`, made alone,
    /// is its own again (task 308).
    func testAThreadThatCameInBesideAnotherWindowIsNobodys() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let enarche = LoadedAgentThread(
            id: "thread-b", cwd: "/Users/example/enarche", loadedAt: base.addingTimeInterval(1), name: "my2")
        let loaded = ServerThreads([development, enarche])
        let windows = WindowsOntoTheServer([42, 43])
        let tracker = makeTracker(
            argumentClassifier: SharedServerClassifier(pids: [50]),
            metadataReader: SharedServerWindows(pids: [42, 43], index: ThreadIndex(names: [:]), loaded: loaded),
            arguments: CountingArgumentReader(models: [:])
        )
        let machine = sharedServerMachine()
        func processes() -> [ProcessSnapshot] { machine.filter { windows.has($0.identity.pid) } }
        func unnamed(_ delta: SessionDelta) throws -> String? {
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
            XCTAssertTrue(delta.rowsOnUnknownThreads.contains(row.id), "the window is on a thread unknown")
            return delta.unnamedThreads[row.id]
        }
        _ = tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(2))

        // The other window's `/new`, while it is on the server, then gone.
        let other = LoadedAgentThread(id: "thread-y", cwd: nil, loadedAt: base.addingTimeInterval(10), name: nil)
        loaded.set([development, enarche, other])
        _ = tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(11))
        windows.close(43)
        loaded.set([development, other])
        XCTAssertNil(try unnamed(tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(16))))
        XCTAssertNil(
            try unnamed(tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(18))),
            "for as long as the server holds it")

        // A window that made `/new` and closed between two answers.
        windows.open(43)
        loaded.set([development, enarche])
        _ = tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(21))
        windows.close(43)
        let closed = LoadedAgentThread(id: "thread-z", cwd: nil, loadedAt: base.addingTimeInterval(24), name: nil)
        loaded.set([development, closed])
        XCTAssertNil(try unnamed(tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(26))))

        // The window alone, answer after answer: its own `/new` is its own.
        loaded.set([development])
        _ = tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(31))
        let own = LoadedAgentThread(id: "thread-c", cwd: nil, loadedAt: base.addingTimeInterval(34), name: nil)
        loaded.set([development, own])
        XCTAssertEqual(try unnamed(tracker.reconcile(processes: processes(), events: [], now: base.addingTimeInterval(36))), "thread-c")
    }

    /// The window the owner typed into after another's unwritten thread
    /// came in is on its own thread: its turn begun there says so, and its
    /// name comes back. A `Stop` of its thread says nothing of the kind — it
    /// may come after `/new` (task 308).
    func testATurnBegunOnItsOwnThreadKeepsTheWindowOnIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let old = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        // Loaded before any answer saw the window alone: nobody's.
        let stray = LoadedAgentThread(id: "thread-s", cwd: nil, loadedAt: base.addingTimeInterval(1), name: nil)
        let loaded = ServerThreads([old, stray])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let processes = sharedServerMachine()
        func event(_ name: String, at seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .codex, event: name, sessionID: "thread-a", cwdBasename: "development",
                timestamp: base.addingTimeInterval(seconds))
        }
        func window(_ delta: SessionDelta) throws -> TrackedAgentSession {
            try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        }
        let unknown = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))
        XCTAssertNil(try window(unknown).name)

        _ = tracker.reconcile(processes: processes, events: [event("Stop", at: 5)], now: base.addingTimeInterval(6))
        let stopped = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(11))
        XCTAssertNil(try window(stopped).name, "a Stop may come after /new")

        _ = tracker.reconcile(
            processes: processes, events: [event("UserPromptSubmit", at: 15)], now: base.addingTimeInterval(16))
        let typed = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(21))
        XCTAssertEqual(try window(typed).name, "codex")
        XCTAssertFalse(typed.rowsOnUnknownThreads.contains(try window(typed).id))
    }

    /// The window's first turn on a thread nothing names yet binds its hooks
    /// to it, and the row is on it, though the helper did not see it come
    /// in alone — the thread was there before the helper looked (task 308).
    func testTheFirstTurnOnAnUnnamedThreadNamesIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let old = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let new = LoadedAgentThread(id: "thread-c", cwd: nil, loadedAt: base.addingTimeInterval(1), name: nil)
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: ServerThreads([old, new]))
        let processes = sharedServerMachine()
        let first = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))
        let row = try XCTUnwrap(first.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertTrue(first.rowsOnUnknownThreads.contains(row.id))
        XCTAssertNil(first.unnamedThreads[row.id], "the helper did not see it come in")

        let bound = tracker.reconcile(
            processes: processes,
            events: [HookEvent(
                vendor: .codex, event: "SessionStart", sessionID: "thread-c", cwdBasename: "development",
                timestamp: base.addingTimeInterval(5))],
            now: base.addingTimeInterval(6))

        XCTAssertEqual(bound.unnamedThreads[row.id], "thread-c")
    }

    /// Without the window's mark — a codex that stops leaving it — the new
    /// thread is nothing the server can be seen to hold, and the old name
    /// stands for the minute the old thread stays loaded. Only that minute:
    /// once the server holds no thread of the window's directory, the row has
    /// no thread to name, whatever an earlier turn bound it to.
    func testWithoutTheWindowsMarkTheOldNameLastsOnlyWhileTheOldThreadIsLoaded() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let old = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let loaded = ServerThreads([old])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]),
            windows: [42],
            loaded: loaded,
            index: ThreadIndex(names: ["thread-a": "codex"])
        )
        let processes = sharedServerMachine()
        let turn = tracker.reconcile(
            processes: processes,
            events: [hookEvent(name: "UserPromptSubmit", sessionID: "thread-a", timestamp: base.addingTimeInterval(1))],
            now: base.addingTimeInterval(2)
        )
        XCTAssertEqual(turn.sessions.first { $0.rootIdentity.pid == 42 }?.name, "codex")

        let lingering = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(11))
        XCTAssertEqual(
            lingering.sessions.first { $0.rootIdentity.pid == 42 }?.name, "codex",
            "a limit, not a wish: nothing tells this minute from any other")

        loaded.set([])
        let unloaded = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(71))
        XCTAssertNil(try XCTUnwrap(unloaded.sessions.first { $0.rootIdentity.pid == 42 }).name)
    }

    /// A window opened later, on a thread codex has not written down, is the
    /// one that thread belongs to — so the window that was there before keeps
    /// its name. Loaded threads of that kind beyond what the other windows can
    /// hold are the first window's own `/new`. When every window is on a
    /// thread written down and one of them moves on, the server's threads
    /// cannot say which: each keeps its name for the minute the old thread
    /// stays loaded. The owner chose that over a second window losing its name
    /// to the first one's `/new` (2026-09-27, 19:39).
    func testAnotherWindowsUnwrittenThreadDoesNotCostAWindowItsName() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")
        let fresh = LoadedAgentThread(
            id: "thread-u", cwd: nil, loadedAt: base.addingTimeInterval(1), name: nil)
        let loaded = ServerThreads([development, fresh])
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(models: [:]), loaded: loaded)
        let processes = sharedServerMachine()
        func names(_ delta: SessionDelta) -> [pid_t: String?] {
            Dictionary(uniqueKeysWithValues: delta.sessions
                .filter { [42, 43].contains($0.rootIdentity.pid) }
                .map { ($0.rootIdentity.pid, $0.name) })
        }

        XCTAssertEqual(
            names(tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))),
            [42: "codex", 43: nil])

        loaded.set([
            development, fresh,
            LoadedAgentThread(id: "thread-v", cwd: nil, loadedAt: base.addingTimeInterval(10), name: nil),
        ])
        XCTAssertEqual(
            names(tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(11))),
            [42: nil, 43: nil],
            "two unwritten threads for one other window: one of them is the first window's")

        let enarche = LoadedAgentThread(
            id: "thread-b", cwd: "/Users/example/enarche",
            loadedAt: base.addingTimeInterval(1), name: "my2")
        loaded.set([development, enarche])
        XCTAssertEqual(
            names(tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(16))),
            [42: "codex", 43: "my2"])
        loaded.set([
            development, enarche,
            LoadedAgentThread(id: "thread-w", cwd: nil, loadedAt: base.addingTimeInterval(20), name: nil),
        ])
        XCTAssertEqual(
            names(tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(21))),
            [42: "codex", 43: "my2"],
            "a limit, not a wish: either window may have moved on")
    }

    /// A server that could not be asked — codex writing its table, a
    /// descriptor list that would not read — is no news about any window, and
    /// the row stays as it was rather than losing its name for a cycle.
    func testAServerThatCannotBeAskedLeavesTheWindowAsItWas() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let loaded = ServerThreads([LoadedAgentThread(
            id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex")])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]),
            windows: [42],
            loaded: loaded,
            index: ThreadIndex(names: ["thread-a": "codex"])
        )
        let processes = sharedServerMachine()
        _ = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))

        loaded.set(nil)
        let busy = try XCTUnwrap(tracker.reconcile(
            processes: processes, events: [], now: base.addingTimeInterval(7)
        ).sessions.first { $0.rootIdentity.pid == 42 })

        XCTAssertEqual(busy.name, "codex")
        XCTAssertEqual(busy.agentSessionID, "thread-a")
    }

    /// Two windows in one directory are still a guess between two: the server
    /// holds a thread of each, and nothing but the time says whose is whose.
    func testTwoWindowsInOneDirectoryTakeNoThreadFromTheServer() {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let loaded = ServerThreads([
            LoadedAgentThread(
                id: "thread-a", cwd: "/Users/example/development", loadedAt: base, name: "codex"),
            LoadedAgentThread(
                id: "thread-b", cwd: "/Users/example/development",
                loadedAt: base.addingTimeInterval(1), name: "codex2"),
        ])
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(models: [:]), loaded: loaded)

        let delta = tracker.reconcile(
            processes: sharedServerMachine(secondWindowCWD: "/Users/example/development"),
            events: [],
            now: base.addingTimeInterval(2)
        )

        let windows = delta.sessions.filter { [42, 43].contains($0.rootIdentity.pid) }
        XCTAssertEqual(windows.count, 2)
        XCTAssertTrue(windows.allSatisfy { $0.agentSessionID == nil && $0.name == nil })
    }

    /// Codex windows started when the case says and where it says, and the
    /// shared server 50 they all talk to.
    private func threadMachine(_ windows: [(pid: Int32, start: Date, cwd: String)]) -> [ProcessSnapshot] {
        let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        func process(_ pid: Int32, start: UInt64, cwd: String, tty: String?) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: start, uid: 501),
                parentPID: 1,
                resolvedExecutablePath: codex,
                cwd: cwd,
                cpuPercent: MachineCPUShare(percent: 0.1),
                residentBytes: 1_024,
                basename: "codex",
                tty: tty
            )
        }
        return windows.map {
            process(
                $0.pid, start: UInt64($0.start.timeIntervalSince1970 * 1_000_000), cwd: $0.cwd,
                tty: "ttys0\($0.pid)")
        } + [process(50, start: 300, cwd: "/Users/example/development", tty: nil)]
    }

    private func threadRow(_ delta: SessionDelta, _ thread: String) -> TrackedAgentSession? {
        delta.sessions.first { $0.rootIdentity.pid == 0 && $0.agentSessionID == thread }
    }

    /// The machine of 2026-10-22: window 7633, open in `development` since
    /// 2026-10-16, loaded its own thread «codex» four seconds after it
    /// started; the timer the owner sent to the background from another
    /// window that morning stays loaded with no window. The window took the
    /// timer for the thread loaded last in its directory, and its row wore the
    /// timer's name. The window keeps the thread it loaded as it started, and
    /// the timer is a row of its own, with no process to it.
    func testAThreadNoWindowShowsIsARowOfItsOwnAndAWindowKeepsTheOneItStartedWith() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
            LoadedAgentThread(
                id: "thread-t", cwd: development, loadedAt: base.addingTimeInterval(100), name: "timer"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)

        let delta = tracker.reconcile(
            processes: threadMachine([(42, base.addingTimeInterval(-4), development)]),
            events: [],
            now: base.addingTimeInterval(200)
        )

        let window = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertEqual(window.agentSessionID, "thread-a")
        XCTAssertEqual(window.name, "codex")
        let timer = try XCTUnwrap(threadRow(delta, "thread-t"))
        XCTAssertEqual(timer.name, "timer")
        XCTAssertEqual(timer.cwdBasename, "development")
        XCTAssertNil(timer.tty)
        XCTAssertEqual(delta.threads[timer.id], RowThread(id: "thread-t", cwd: development))
        XCTAssertEqual(delta.threads.count, 1, "the window's own thread is no row")
        XCTAssertTrue(delta.started.contains { $0.id == timer.id })

        let turn = tracker.reconcile(
            processes: threadMachine([(42, base.addingTimeInterval(-4), development)]),
            events: [HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "thread-t",
                cwdBasename: "development", timestamp: base.addingTimeInterval(201)
            )],
            now: base.addingTimeInterval(205)
        )
        let working = try XCTUnwrap(threadRow(turn, "thread-t"))
        XCTAssertEqual(working.id, timer.id, "the row answers for the thread")
        XCTAssertEqual(working.state, .working)
        XCTAssertEqual(working.stateSource, .hook)
        XCTAssertEqual(
            turn.sessions.first { $0.rootIdentity.pid == 42 }?.stateSource, .process,
            "the timer's turn is not the window's")
    }

    /// The thread of a window that went away — Ctrl+C in a turn, which codex
    /// takes for «go on in the background» — is a row once the window has
    /// missed two scans, the way the window's own row ends. It goes on with
    /// what the window's row was saying, and its events are its own.
    func testTheThreadOfAWindowThatWentAwayGoesOnInARowOfItsOwn() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let withWindow = threadMachine([(42, base.addingTimeInterval(-1), development)])
        let withoutWindow = threadMachine([])

        let turn = tracker.reconcile(
            processes: withWindow,
            events: [HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "thread-a",
                cwdBasename: "development", timestamp: base.addingTimeInterval(1)
            )],
            now: base.addingTimeInterval(2)
        )
        let window = try XCTUnwrap(turn.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertEqual(window.state, .working)
        XCTAssertEqual(turn.shownThreads, [window.id: "thread-a"], "what the owner's press keeps")

        let missed = tracker.reconcile(processes: withoutWindow, events: [], now: base.addingTimeInterval(7))
        XCTAssertNil(threadRow(missed, "thread-a"), "a window that missed one scan is not gone yet")

        let gone = tracker.reconcile(processes: withoutWindow, events: [], now: base.addingTimeInterval(12))
        let row = try XCTUnwrap(threadRow(gone, "thread-a"))
        XCTAssertEqual(row.name, "codex")
        XCTAssertEqual(row.state, .working, "the turn goes on")
        XCTAssertEqual(row.stateSource, .hook)
        XCTAssertTrue(gone.started.contains { $0.id == row.id })
        XCTAssertEqual(gone.ended.map(\.rootIdentity.pid), [42])
        XCTAssertEqual(gone.sessions.map(\.id), [row.id])
        XCTAssertEqual(gone.treeShape.rowByThread, ["thread-a": row.rootIdentity])
        XCTAssertTrue(gone.shownThreads.isEmpty)

        let tool = tracker.reconcile(
            processes: withoutWindow,
            events: [HookEvent(
                vendor: .codex, event: "PreToolUse", sessionID: "thread-a",
                cwdBasename: "development", timestamp: base.addingTimeInterval(13)
            )],
            now: base.addingTimeInterval(14)
        )
        XCTAssertEqual(
            try XCTUnwrap(threadRow(tool, "thread-a")).lastHookEventAt, base.addingTimeInterval(13))

        loaded.set([])
        _ = tracker.reconcile(processes: withoutWindow, events: [], now: base.addingTimeInterval(19))
        let unloaded = tracker.reconcile(processes: withoutWindow, events: [], now: base.addingTimeInterval(24))
        XCTAssertTrue(unloaded.sessions.isEmpty, "the server let the thread go")
        XCTAssertEqual(unloaded.ended.map(\.id), [row.id])
    }

    /// A window closed between turns leaves its thread a row, as the server
    /// keeps it and codex's own list shows it: the owner's choice of
    /// 2026-10-22, 23:46, once Saqlume closed its terminal on codex's exit and
    /// the session was gone. It takes over the rest the owner saw.
    func testAWindowClosedOnARestLeavesItsThreadARow() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let withWindow = threadMachine([(42, base.addingTimeInterval(-1), development)])
        _ = tracker.reconcile(
            processes: withWindow,
            events: [
                HookEvent(
                    vendor: .codex, event: "UserPromptSubmit", sessionID: "thread-a",
                    cwdBasename: "development", timestamp: base.addingTimeInterval(1)),
                HookEvent(
                    vendor: .codex, event: "Stop", sessionID: "thread-a",
                    cwdBasename: "development", timestamp: base.addingTimeInterval(2)),
            ],
            now: base.addingTimeInterval(3)
        )
        let rest = tracker.reconcile(processes: withWindow, events: [], now: base.addingTimeInterval(30))
        XCTAssertEqual(rest.sessions.first { $0.rootIdentity.pid == 42 }?.state, .waitingInput)

        _ = tracker.reconcile(processes: threadMachine([]), events: [], now: base.addingTimeInterval(35))
        let closed = tracker.reconcile(processes: threadMachine([]), events: [], now: base.addingTimeInterval(40))
        let row = try XCTUnwrap(threadRow(closed, "thread-a"))
        XCTAssertEqual(row.name, "codex")
        XCTAssertEqual(row.state, .waitingInput)
        XCTAssertEqual(closed.ended.map(\.rootIdentity.pid), [42])
        XCTAssertEqual(closed.sessions.map(\.id), [row.id])

        let later = tracker.reconcile(processes: threadMachine([]), events: [], now: base.addingTimeInterval(45))
        XCTAssertEqual(later.sessions.map(\.id), [row.id], "the row stands while the server holds the thread")
    }

    /// `codex resume <id>` opens the thread it names, wherever it is
    /// started: the row of the thread gives way to the window.
    func testAWindowResumingAThreadTakesItFromItsRow() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-t", cwd: development, loadedAt: base, name: "timer"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:], subcommands: [43: ["resume", "thread-t"]]),
            windows: [43],
            loaded: loaded
        )

        let alone = tracker.reconcile(processes: threadMachine([]), events: [], now: base.addingTimeInterval(60))
        let row = try XCTUnwrap(threadRow(alone, "thread-t"))

        let resumed = threadMachine([(43, base.addingTimeInterval(100), "/Users/example/enarche")])
        let opened = tracker.reconcile(processes: resumed, events: [], now: base.addingTimeInterval(101))
        let window = try XCTUnwrap(opened.sessions.first { $0.rootIdentity.pid == 43 })
        XCTAssertEqual(window.agentSessionID, "thread-t")
        XCTAssertEqual(window.name, "timer")

        _ = tracker.reconcile(processes: resumed, events: [], now: base.addingTimeInterval(106))
        let settled = tracker.reconcile(processes: resumed, events: [], now: base.addingTimeInterval(111))
        XCTAssertFalse(settled.sessions.contains { $0.id == row.id })
        XCTAssertTrue(settled.threads.isEmpty)
    }

    /// Before the window says it is a window onto the server, it is a row of
    /// its own beside the thread's, and the thread it was started to resume
    /// is all it carries: what the silence of the thread's row goes by
    /// (`SessionDelta.resumedThreads`). A codex started plain resumes nothing.
    func testAWindowNotYetShowingTheThreadItResumesNamesIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-t", cwd: "/Users/example/development", loadedAt: base, name: "timer"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:], subcommands: [43: ["resume", "thread-t"]]),
            windows: [],
            loaded: loaded
        )
        _ = tracker.reconcile(processes: threadMachine([]), events: [], now: base.addingTimeInterval(60))

        let opened = tracker.reconcile(
            processes: threadMachine([
                (43, base.addingTimeInterval(100), "/Users/example/enarche"),
                (44, base.addingTimeInterval(100), "/Users/example/enarche"),
            ]),
            events: [], now: base.addingTimeInterval(101)
        )

        let window = try XCTUnwrap(opened.sessions.first { $0.rootIdentity.pid == 43 })
        XCTAssertNil(window.agentSessionID)
        XCTAssertNotNil(threadRow(opened, "thread-t"), "the thread's row stands beside it")
        XCTAssertEqual(opened.resumedThreads, [window.id: "thread-t"])
    }

    /// The machine of 2026-10-23: window 82090 resumed «myфф» at 13:54:13; at
    /// 13:58:42 a fresh codex started elsewhere, loaded a thread codex had
    /// not written down, and went away without a turn, and the server kept
    /// that thread loaded. It came after the window's own, so the window took
    /// it for its `/new`: its row lost the name and the owner's mark. A
    /// thread loaded as some window started is that window's first, gone or
    /// not. With no window starting by it, it is still the window's `/new`.
    func testAThreadAnotherWindowStartedWithIsNotTheNewOfOneLeftAlone() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let my = "/Users/example/development/my"
        let own = LoadedAgentThread(id: "thread-m", cwd: my, loadedAt: base, name: "myфф")
        let fresh = LoadedAgentThread(
            id: "thread-u", cwd: nil, loadedAt: base.addingTimeInterval(270), name: nil)
        let loaded = ServerThreads([own])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:], subcommands: [43: ["resume", "thread-m"]]),
            windows: [43, 44],
            loaded: loaded
        )
        let window = (pid: Int32(43), start: base, cwd: my)
        func name(_ delta: SessionDelta) throws -> String? {
            try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 43 }).name
        }

        let alone = threadMachine([window])
        XCTAssertEqual(try name(tracker.reconcile(
            processes: alone, events: [], now: base.addingTimeInterval(1))), "myфф")

        let probe = threadMachine([
            window, (pid: 44, start: base.addingTimeInterval(269), cwd: "/Users/example/saqlume"),
        ])
        _ = tracker.reconcile(processes: probe, events: [], now: base.addingTimeInterval(269.5))
        loaded.set([own, fresh])
        XCTAssertEqual(try name(tracker.reconcile(
            processes: probe, events: [], now: base.addingTimeInterval(274))), "myфф")
        for second in [279.0, 284, 600] {
            XCTAssertEqual(
                try name(tracker.reconcile(
                    processes: alone, events: [], now: base.addingTimeInterval(second))),
                "myфф", "the fresh window is gone, its thread is still not this window's")
        }

        loaded.set([
            own, fresh,
            LoadedAgentThread(id: "thread-n", cwd: nil, loadedAt: base.addingTimeInterval(700), name: nil),
        ])
        XCTAssertNil(
            try name(tracker.reconcile(processes: alone, events: [], now: base.addingTimeInterval(701))),
            "no window started by this one: it is the window's own `/new`")
    }

    /// Two windows in one directory each keep the thread they loaded as they
    /// started — which the guess by directory could never tell apart.
    func testTwoWindowsInOneDirectoryEachKeepTheThreadTheyStartedWith() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
            LoadedAgentThread(
                id: "thread-b", cwd: development, loadedAt: base.addingTimeInterval(22), name: "codex2"),
        ])
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(models: [:]), loaded: loaded)

        let delta = tracker.reconcile(
            processes: threadMachine([
                (42, base.addingTimeInterval(-1), development),
                (43, base.addingTimeInterval(20), development),
            ]),
            events: [],
            now: base.addingTimeInterval(30)
        )

        XCTAssertEqual(delta.sessions.first { $0.rootIdentity.pid == 42 }?.name, "codex")
        XCTAssertEqual(delta.sessions.first { $0.rootIdentity.pid == 43 }?.name, "codex2")
        XCTAssertTrue(delta.threads.isEmpty)
    }

    /// A thread loaded while the helper watched, in a directory no window
    /// stands in, is nobody's from the start.
    func testAThreadLoadedWhereNoWindowStandsIsARowAtOnce() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let development = "/Users/example/development"
        let loaded = ServerThreads([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
        ])
        let tracker = sharedServerTracker(
            arguments: CountingArgumentReader(models: [:]), windows: [42], loaded: loaded)
        let processes = threadMachine([(42, base.addingTimeInterval(-1), development)])
        _ = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(2))

        loaded.set([
            LoadedAgentThread(id: "thread-a", cwd: development, loadedAt: base, name: "codex"),
            LoadedAgentThread(
                id: "thread-e", cwd: "/Users/example/enarche", loadedAt: base.addingTimeInterval(5),
                name: "elsewhere"),
        ])
        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(7))

        XCTAssertEqual(threadRow(delta, "thread-e")?.name, "elsewhere")
        XCTAssertEqual(delta.sessions.first { $0.rootIdentity.pid == 42 }?.name, "codex")
    }

    /// The guess by directory is what is left for a session with no file, and it
    /// is still refused where it would be a guess between two.
    func testASessionWithNoFileStillBindsOnlyWhenItIsAloneInItsDirectory() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()

        let ambiguous = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, startTime: 100),
                agentSnapshot(pid: 43, startTime: 200),
            ],
            events: [hookEvent(name: "Stop", sessionID: "whose", timestamp: base)],
            now: base.addingTimeInterval(1)
        )
        XCTAssertTrue(
            ambiguous.sessions.allSatisfy { $0.stateSource != .hook },
            "with nothing to tell them apart, an event belongs to neither"
        )

        let alone = makeTracker().reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [hookEvent(name: "Stop", sessionID: "whose", timestamp: base)],
            now: base.addingTimeInterval(1)
        )
        XCTAssertEqual(alone.sessions.first?.stateSource, .hook)
    }

    /// `claude -c` goes on with the newest conversation of its directory, and
    /// while another session there is talking, that is the other session's
    /// conversation: two processes then name one session, and its identifier
    /// stops saying which of them an event came from.
    ///
    /// The owner met it on 2026-09-19. He left `solo`, came back with `claude
    /// -c` twice, got the conversation of `solo-docs` both times and left it by
    /// `/exit`. Each `SessionEnd` named the session of `solo-docs`, the live
    /// `solo-docs` took it for its own, and its row left the list for good while
    /// the agent in it went on working.
    func testAnEndFromASecondProcessOnTheSameConversationLeavesTheFirstListed() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let files = ScriptedMetadataPerProcess(byPID: [
            42: AgentSessionMetadata(name: "docs", reportedState: .working, sessionID: "s-docs"),
            43: AgentSessionMetadata(name: "docs", reportedState: .waitingInput, sessionID: "s-docs"),
        ])
        let tracker = makeTracker(metadataReader: files)
        let both = [
            agentSnapshot(pid: 42, startTime: 100),
            agentSnapshot(pid: 43, startTime: 200),
        ]
        _ = tracker.reconcile(processes: both, events: [], now: base)
        // The agent that is leaving takes its file with it, and may do so
        // before the scan stops seeing the process.
        files.remove(pid: 43)

        let read = tracker.reconcile(
            processes: both,
            events: [hookEvent(name: "SessionEnd", sessionID: "s-docs", timestamp: base.addingTimeInterval(4))],
            now: base.addingTimeInterval(5)
        )
        let gone = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [],
            now: base.addingTimeInterval(10)
        )

        for delta in [read, gone] {
            XCTAssertTrue(
                delta.sessions.contains { $0.rootIdentity.pid == 42 },
                "a session two processes name does not say which of them ended"
            )
            XCTAssertFalse(delta.ended.contains { $0.rootIdentity.pid == 42 })
        }
    }

    /// The same end read a cycle later, when the process that sent it has
    /// already gone — the likelier order, because `SessionEnd` runs about a
    /// second before the agent exits and the cycle comes every five. The one
    /// left naming the session is not the one that left.
    func testAnEndReadAfterItsSenderLeftIsNotTheSurvivorsEither() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(name: "docs", reportedState: .working, sessionID: "s-docs"),
            43: AgentSessionMetadata(name: "docs", reportedState: .waitingInput, sessionID: "s-docs"),
        ]))
        _ = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, startTime: 100),
                agentSnapshot(pid: 43, startTime: 200),
            ],
            events: [],
            now: base
        )

        let read = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [hookEvent(name: "SessionEnd", sessionID: "s-docs", timestamp: base.addingTimeInterval(4))],
            now: base.addingTimeInterval(5)
        )
        let later = tracker.reconcile(
            processes: [agentSnapshot(pid: 42, startTime: 100)],
            events: [],
            now: base.addingTimeInterval(10)
        )

        for delta in [read, later] {
            XCTAssertTrue(delta.sessions.contains { $0.rootIdentity.pid == 42 })
            XCTAssertFalse(delta.ended.contains { $0.rootIdentity.pid == 42 })
        }
        XCTAssertTrue(
            (read.ended + later.ended).contains { $0.rootIdentity.pid == 43 },
            "the one that left still leaves the list"
        )
    }

    /// A second process that came and went between two looks at its file was
    /// never caught naming the session, so counting who names it says «one» —
    /// and the one is the session that stayed.
    ///
    /// The owner met it on 2026-10-08. He resumed the live `enarche-map` from
    /// another tab by mistake and left at once: the process lived seven
    /// seconds, was scanned twice, a second old with no file yet and then with
    /// its `SessionEnd` already sent. The row of the session he was working in
    /// left the list for the rest of its process.
    func testAnEndFromASecondProcessNeverSeenNamingTheSessionLeavesTheFirstListed() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(name: "map", reportedState: .working, sessionID: "s-map"),
        ]))
        let first = agentSnapshot(pid: 42, startTime: 100)
        let second = agentSnapshot(pid: 43, startTime: 200)
        _ = tracker.reconcile(processes: [first], events: [], now: base)
        _ = tracker.reconcile(processes: [first, second], events: [], now: base.addingTimeInterval(5))

        let read = tracker.reconcile(
            processes: [first, second],
            events: [hookEvent(name: "SessionEnd", sessionID: "s-map", timestamp: base.addingTimeInterval(9))],
            now: base.addingTimeInterval(10)
        )
        let gone = tracker.reconcile(processes: [first], events: [], now: base.addingTimeInterval(15))
        let later = tracker.reconcile(processes: [first], events: [], now: base.addingTimeInterval(20))

        for delta in [read, gone, later] {
            XCTAssertTrue(
                delta.sessions.contains { $0.rootIdentity.pid == 42 },
                "a process that still names the session has not ended it"
            )
            XCTAssertFalse(delta.ended.contains { $0.rootIdentity.pid == 42 })
        }
    }

    /// The end a process sent itself is still read the moment it is gone: the
    /// row does not serve out a second missed scan beside the one the owner
    /// came back with.
    func testAnEndHeldWhileItsProcessLivedClosesTheRowOnTheFirstMiss() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(name: "map", reportedState: .working, sessionID: "s-map"),
        ]))
        let process = agentSnapshot(pid: 42, startTime: 100)
        _ = tracker.reconcile(
            processes: [process],
            events: [hookEvent(name: "Stop", sessionID: "s-map", timestamp: base)],
            now: base.addingTimeInterval(1)
        )

        let leaving = tracker.reconcile(
            processes: [process],
            events: [hookEvent(name: "SessionEnd", sessionID: "s-map", timestamp: base.addingTimeInterval(5))],
            now: base.addingTimeInterval(6)
        )
        XCTAssertTrue(leaving.sessions.contains { $0.rootIdentity.pid == 42 })
        XCTAssertTrue(leaving.ended.isEmpty)

        let gone = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(11))
        XCTAssertTrue(gone.sessions.isEmpty)
        XCTAssertEqual(gone.ended.map(\.rootIdentity.pid), [42])
        XCTAssertEqual(gone.ended.first?.stateSource, .hook)
    }

    /// And a turn is no different from an end: a stop sent under a session two
    /// processes name is taken by neither, and each stays on its own file.
    func testAStopUnderASharedSessionIsTakenByNeitherProcess() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker(metadataReader: MetadataPerProcess(byPID: [
            42: AgentSessionMetadata(name: "docs", reportedState: .working, sessionID: "s-docs"),
            43: AgentSessionMetadata(name: "docs", reportedState: .working, sessionID: "s-docs"),
        ]))

        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, startTime: 100),
                agentSnapshot(pid: 43, startTime: 200),
            ],
            events: [hookEvent(name: "Stop", sessionID: "s-docs", timestamp: base)],
            now: base.addingTimeInterval(1)
        )

        XCTAssertEqual(delta.sessions.count, 2)
        for session in delta.sessions {
            XCTAssertEqual(session.stateSource, .agentFile)
            XCTAssertEqual(session.state, .working)
        }
    }

    /// Seeing is the one thing that changes an episode other than the state.
    func testTheOwnerSeeingAnEpisodeMarksItSeenUntilItEnds() throws {
        let tracker = makeTracker()
        let stoppedAt = Date(timeIntervalSince1970: 1_777_000_400)
        let waiting = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: stoppedAt)],
            now: stoppedAt.addingTimeInterval(1)
        ).sessions.first)

        // By the name the row wears, which is the only name the owner's click can
        // carry: it is what the panel was drawn with.
        XCTAssertTrue(tracker.acknowledgeSession(id: waiting.id))

        let seen = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: stoppedAt.addingTimeInterval(6)
        ).sessions.first)
        XCTAssertEqual(seen.attention, .seen)
        XCTAssertEqual(seen.waitingSince, stoppedAt, "seeing does not restart the episode")

        // A permission request is still the same episode of waiting for him.
        let permission = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "PermissionRequest",
                sessionID: "hook-session",
                timestamp: stoppedAt.addingTimeInterval(10)
            )],
            now: stoppedAt.addingTimeInterval(11)
        ).sessions.first)
        XCTAssertEqual(permission.state, .waitingPermission)
        XCTAssertEqual(permission.attention, .seen)
        XCTAssertEqual(permission.waitingSince, stoppedAt)
    }

    /// The owner may click in the second the agent already answered, or on a row
    /// the helper has since forgotten. Neither is an error; nothing happens.
    func testSeeingASessionThatIsNotWaitingChangesNothing() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: now)],
            now: now.addingTimeInterval(1)
        )

        XCTAssertFalse(tracker.acknowledgeSession(id: "hook-session"))
        XCTAssertFalse(tracker.acknowledgeSession(id: "nobody-by-that-name"))

        let unchanged = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: now.addingTimeInterval(6)
        ).sessions.first)
        XCTAssertNil(unchanged.attention)
    }

    /// A state the agent's own file reports has no event time to borrow, so the
    /// episode begins at the tick that saw it — five seconds late at the most.
    func testAnEpisodeReadFromTheSessionFileBeginsAtTheTickThatSawIt() throws {
        let signatureProvider = SessionSignatureProvider(signatures: [
            "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex":
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
        ])
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: signatureProvider,
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(name: nil, reportedState: .waitingInput)
            ),
            monitoredUID: 501
        )
        let tick = Date(timeIntervalSince1970: 1_777_000_400)

        let waiting = try XCTUnwrap(
            tracker.reconcile(processes: [agentSnapshot()], events: [], now: tick).sessions.first
        )

        XCTAssertEqual(waiting.stateSource, .agentFile)
        XCTAssertEqual(waiting.waitingSince, tick)
        XCTAssertEqual(waiting.attention, .unseen)
    }

    /// The same for work read from the file: the file says what, not since when,
    /// so the episode begins at the tick that first saw it — and goes on from
    /// there rather than restarting at every tick that reads the same word.
    func testWorkReadFromTheSessionFileBeginsAtTheTickThatSawIt() throws {
        let tracker = makeTracker(
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(name: nil, reportedState: .working)
            )
        )
        let tick = Date(timeIntervalSince1970: 1_777_000_400)

        let working = try XCTUnwrap(
            tracker.reconcile(processes: [agentSnapshot()], events: [], now: tick).sessions.first
        )
        XCTAssertEqual(working.stateSource, .agentFile)
        XCTAssertEqual(working.workingSince, tick)

        let later = try XCTUnwrap(
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: [],
                now: tick.addingTimeInterval(30)
            ).sessions.first
        )
        XCTAssertEqual(later.workingSince, tick)
    }

    /// The main agent stops when it has handed work to subagents and has nothing
    /// to do until they return, and Claude Code says `Stop` for that as for any
    /// other end of a turn. The owner saw his session called «waiting for input»
    /// while three of its subagents worked. While subagents the session started
    /// are still running, its stop is not his to answer.
    func testAStopWhileSubagentsRunIsNotWaitingForTheOwner() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func event(_ name: String, at offset: TimeInterval, subagent: String? = nil) -> HookEvent {
            HookEvent(
                vendor: .codex,
                event: name,
                sessionID: "hook-session",
                cwdBasename: "project",
                timestamp: base.addingTimeInterval(offset),
                subagentID: subagent
            )
        }
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }

        let started = state(
            after: [event("SubagentStart", at: 0, subagent: "a"), event("SubagentStart", at: 1, subagent: "b")],
            at: 2
        )
        XCTAssertEqual(started?.state, .runningSubagents)

        let stopped = state(after: [event("Stop", at: 3)], at: 4)
        XCTAssertEqual(stopped?.state, .runningSubagents, "two subagents still run")
        XCTAssertNil(stopped?.waitingSince, "nothing here waits for the owner")

        let oneDone = state(after: [event("SubagentStop", at: 5, subagent: "a")], at: 6)
        XCTAssertEqual(oneDone?.state, .runningSubagents, "one still runs")

        let allDone = state(after: [event("SubagentStop", at: 7, subagent: "b")], at: 8)
        XCTAssertEqual(allDone?.state, .working)

        let reallyStopped = state(after: [event("Stop", at: 9)], at: 29)
        XCTAssertEqual(reallyStopped?.state, .waitingInput)
        XCTAssertEqual(reallyStopped?.waitingSince, base.addingTimeInterval(9))
    }

    /// Found on the owner's machine: `kj` ran a job as a background shell
    /// command, so the agent ended its turn to wait for the job — Claude Code
    /// says `Stop` for that as for any other end of a turn — and its own session
    /// file said `shell` a third of a second later. The hook outranks the file,
    /// so the panel called it waiting for him, with a banner to match. The
    /// agent's own word, put down after the stop, is the one thing that tells a
    /// job from a question, and here it wins.
    func testAStopFollowedByTheAgentsOwnBusyIsNotWaitingForTheOwner() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState?, at offset: TimeInterval?) {
            reader.metadata = AgentSessionMetadata(
                name: "kj",
                reportedState: state,
                stateReportedAt: offset.map { base.addingTimeInterval($0) }
            )
        }

        file(.working, at: -30)
        let stopped = state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)], at: 1)
        XCTAssertEqual(stopped?.state, .waitingInput, "the file's word is from the turn that just ended")
        XCTAssertEqual(stopped?.stateSource, .hook)

        file(.working, at: 0.3)
        let background = state(after: [], at: 2)
        XCTAssertEqual(background?.state, .working, "the agent says it is busy after it stopped: a job, not a question")
        XCTAssertEqual(background?.stateSource, .agentFile)
        XCTAssertNil(background?.waitingSince, "nothing here waits for the owner")
        XCTAssertNil(background?.attention)

        file(.working, at: nil)
        let unstamped = state(after: [], at: 3)
        XCTAssertEqual(unstamped?.state, .waitingInput, "a word without a time cannot say it came after the stop")
        XCTAssertEqual(unstamped?.stateSource, .hook)

        file(.waitingInput, at: 0.3)
        let idle = state(after: [], at: 23)
        XCTAssertEqual(idle?.state, .waitingInput, "the file agreeing with the hook changes nothing")
        XCTAssertEqual(idle?.stateSource, .hook)
        XCTAssertEqual(idle?.waitingSince, base.addingTimeInterval(3), "an old overridden stop cannot backdate a new wait")

        file(.working, at: 30.3)
        let asked = state(
            after: [hookEvent(name: "PermissionRequest", sessionID: "hook-session", timestamp: base.addingTimeInterval(30))],
            at: 31
        )
        XCTAssertEqual(asked?.state, .waitingPermission, "only a stop is a job in disguise; a question is a question")

        let resumed = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base.addingTimeInterval(32))],
            at: 33
        )
        XCTAssertEqual(resumed?.state, .working)
        XCTAssertEqual(resumed?.stateSource, .hook)
    }

    /// `kj` again, 2026-10-20, as a background job of Claude Code 2.1.304: the
    /// turn ended at 18:44 with a subagent and five shells still out, and the
    /// row said it waited for the owner. The session file of a background job
    /// had not been written since 17:05, so it had no word after the stop; the
    /// job's own file had, fifteen milliseconds before the stop reached the
    /// helper — `working`, with the work still out — and is believed the way
    /// the session file's `busy` is. `blocked` is the job's word for the owner's
    /// move, and then the stop stands.
    func testAStopTheJobsOwnFileCallsWorkIsNotWaitingForTheOwner() throws {
        let reader = ScriptedSessionMetadataReader()
        let jobs = FixtureClaudeJobReader()
        let tracker = makeTracker(metadataReader: reader, jobs: jobs)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func job(_ word: String, at offset: TimeInterval, out kinds: [String]) {
            jobs.set([ClaudeJob(
                id: "19826431",
                name: "kj",
                cwd: "/Users/example/development/my/kokjai",
                state: word,
                updatedAt: base.addingTimeInterval(offset),
                sessionID: "hook-session",
                inFlight: kinds
            )])
        }
        reader.metadata = AgentSessionMetadata(
            name: "kj",
            reportedState: .working,
            stateReportedAt: base.addingTimeInterval(-6_000),
            sessionIDs: [],
            jobID: "19826431"
        )

        job("working", at: -30, out: ["local_agent"])
        let stopped = state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)], at: 1)
        XCTAssertEqual(stopped?.state, .waitingInput, "a word from before the stop is the turn that ended")
        XCTAssertEqual(stopped?.stateSource, .hook)

        job("working", at: -0.015, out: ["local_agent"])
        let subagent = state(after: [], at: 2)
        XCTAssertEqual(subagent?.state, .runningSubagents, "the job says a subagent is still out")
        XCTAssertEqual(subagent?.stateSource, .agentFile)
        XCTAssertNil(subagent?.waitingSince, "nothing here waits for the owner")
        XCTAssertNil(subagent?.attention)

        job("working", at: 40, out: ["local_bash"])
        let shells = state(after: [], at: 41)
        XCTAssertEqual(shells?.state, .backgroundJob, "work out that is not a subagent is a job")
        XCTAssertNil(shells?.waitingSince)

        // A question to the owner with the work still out: the work, and the
        // question calls beside it (task 434).
        job("blocked", at: 50, out: ["local_agent"])
        _ = state(after: [], at: 51)
        let asks = state(after: [], at: 80)
        XCTAssertEqual(asks?.state, .runningSubagents, "blocked with a subagent out is work and a question")
        XCTAssertEqual(asks?.stateSource, .agentFile)
        XCTAssertEqual(asks?.askedMidTurnSince, base, "the question is the stop's")
    }

    /// The owner's own session `saqlume`, 2.1.316, 2026-11-01: the turn ended
    /// at 16:58:50 with nothing out, and the job's last word was `working`
    /// all the same, with no kinds and no tasks. The row said «Фоновая
    /// задача» until he asked: «почему у твоей сессии сейчас значок в панели
    /// - работа в фоне?». A job that names no work out leaves the stop
    /// standing; one whose file has no `inFlight` at all is believed as
    /// before, because it says nothing of its work.
    func testAStopAJobCallsWorkWithNothingOutWaitsForTheOwner() throws {
        let reader = ScriptedSessionMetadataReader()
        let jobs = FixtureClaudeJobReader()
        let tracker = makeTracker(metadataReader: reader, jobs: jobs)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func job(at offset: TimeInterval, nothingOut: Bool) {
            jobs.set([ClaudeJob(
                id: "da90c491",
                name: "saqlume",
                cwd: "/Users/example/development/my/saqlume",
                state: "working",
                updatedAt: base.addingTimeInterval(offset),
                sessionID: "hook-session",
                nothingOut: nothingOut
            )])
        }
        reader.metadata = AgentSessionMetadata(
            name: "saqlume",
            reportedState: .working,
            stateReportedAt: base.addingTimeInterval(-6_000),
            sessionIDs: [],
            jobID: "da90c491"
        )

        job(at: 0.005, nothingOut: true)
        _ = state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)], at: 1)
        let rests = state(after: [], at: 30)
        XCTAssertEqual(rests?.state, .waitingInput, "nothing out is nothing to wait on")
        XCTAssertEqual(rests?.stateSource, .hook)

        job(at: 40, nothingOut: false)
        let unknown = state(after: [], at: 41)
        XCTAssertEqual(unknown?.state, .backgroundJob, "a file silent on its work is believed")
        XCTAssertEqual(unknown?.stateSource, .agentFile)
    }

    /// A job Claude Code retires takes its file away before its process is
    /// gone, and a row that lost its job with it stood hatched under all the
    /// rest — the owner's word of 2026-10-21 of `sprint_57`: «на время она
    /// появилась в самом конце списка всех агентов заштрихованной». A process
    /// runs one job for its life, so the job it named stays its own.
    func testAProcessKeepsItsJobWhenItsFileGoesFirst() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        reader.metadata = AgentSessionMetadata(
            name: "sprint_57",
            reportedState: .waitingInput,
            sessionIDs: ["job-session"],
            jobID: "37d2a415"
        )
        let running = tracker.reconcile(processes: [claudeSnapshot(pid: 42)], events: [], now: base)
        let row = try XCTUnwrap(running.sessions.first)
        XCTAssertEqual(running.jobs[row.id], "37d2a415")

        reader.metadata = nil
        let retiring = tracker.reconcile(
            processes: [claudeSnapshot(pid: 42)],
            events: [],
            now: base.addingTimeInterval(5)
        )

        XCTAssertEqual(retiring.sessions.map(\.id), [row.id])
        XCTAssertEqual(retiring.jobs[row.id], "37d2a415", "the job is the process's for its life")
        XCTAssertEqual(retiring.namedJobs, ["37d2a415"], "and no unloaded row stands beside it")
    }

    /// The other way a row stands a cycle without its job: its process missed
    /// a scan — gone, or not yet proved by a helper just started — and the row
    /// is kept for one more. The helper restarted 2026-10-21 17:35 and three
    /// rows of the owner's jobs stood hatched for a cycle.
    func testARowKeptThroughAMissedScanKeepsItsJob() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        reader.metadata = AgentSessionMetadata(
            name: "sprint_57",
            reportedState: .waitingInput,
            sessionIDs: ["job-session"],
            jobID: "37d2a415"
        )
        let row = try XCTUnwrap(
            tracker.reconcile(processes: [claudeSnapshot(pid: 42)], events: [], now: base)
                .sessions.first
        )

        let missed = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(5))
        XCTAssertEqual(missed.sessions.map(\.id), [row.id], "one missed scan keeps the row")
        XCTAssertEqual(missed.jobs[row.id], "37d2a415")
        XCTAssertEqual(missed.namedJobs, [], "the first of the two cycles the unloaded row waits")

        let gone = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(10))
        XCTAssertEqual(gone.sessions, [])
        XCTAssertEqual(gone.namedJobs, [], "the job is unloaded once the row is gone")
    }

    /// The other half of the case above, and the one the owner kept meeting:
    /// the job behind the stop never ends. A session of his left `agy` running
    /// under a turn that was over, its file went on saying `shell`, and the row
    /// said «working» for as long as the machine was up — so he never came to a
    /// session that was in fact waiting for him.
    ///
    /// Whether the next move is his or the job's cannot be told from here: a
    /// delegation to another agent's CLI works for minutes without touching the
    /// processor. So the row says what it knows, and after ten minutes asks him
    /// to look. Coming to its terminal before that starts the ten minutes again;
    /// once it has asked, «seen» — pressed or walked in — holds until the job
    /// lets the session go.
    func testAJobLeftBehindHoldsTheSessionAndThenAsksForHim() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [shown],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState?, at offset: TimeInterval?) {
            reader.metadata = AgentSessionMetadata(
                name: "kj",
                reportedState: state,
                stateReportedAt: offset.map { base.addingTimeInterval($0) }
            )
        }

        file(.backgroundJob, at: 0.3)
        let held = state(
            after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)],
            at: 1
        )
        XCTAssertEqual(held?.state, .backgroundJob, "the turn is over and a job is holding the session")
        XCTAssertEqual(held?.stateSource, .agentFile)
        XCTAssertEqual(held?.backgroundSince, base.addingTimeInterval(1), "the episode begins at the tick that saw it")
        XCTAssertNil(held?.waitingSince, "nothing here waits for the owner yet")
        XCTAssertNil(held?.workingSince, "and nothing here is work")
        XCTAssertNil(held?.attention, "a job this young asks for nothing")

        // Still inside the patience: the episode runs and asks for nothing.
        file(.backgroundJob, at: 500)
        let waitingOut = state(after: [], at: 501)
        XCTAssertEqual(waitingOut?.backgroundSince, base.addingTimeInterval(1))
        XCTAssertNil(waitingOut?.attention, "under ten minutes it asks for nothing")

        // Past the freshness of the hook binding: the stop is old news and the
        // file decides alone. It is still the same episode — and by now it has
        // held past the patience, so the row asks him to look.
        file(.backgroundJob, at: 700)
        let asking = state(after: [], at: 701)
        XCTAssertEqual(asking?.state, .backgroundJob)
        XCTAssertEqual(asking?.backgroundSince, base.addingTimeInterval(1), "a tick does not start the episode over")
        XCTAssertEqual(asking?.attention, .unseen)

        // Pressing «seen» quiets the row without ending the episode: he knows,
        // and the job is still there.
        XCTAssertTrue(tracker.acknowledgeSession(id: try XCTUnwrap(asking?.id)))
        let quieted = state(after: [], at: 702)
        XCTAssertEqual(quieted?.attention, .seen)
        XCTAssertEqual(quieted?.backgroundSince, base.addingTimeInterval(1))

        // He walked into its terminal. The count of his absence starts again,
        // but the job has already asked and he has answered: the owner's word
        // of 2026-10-28, «пусть больше не зовёт через 10 минут».
        XCTAssertFalse(tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(799)), "it is already seen, so nothing is marked")
        let visited = state(after: [], at: 800)
        XCTAssertEqual(visited?.backgroundSince, base.addingTimeInterval(800))
        XCTAssertEqual(visited?.attention, .seen, "a visit does not take back what he saw")
        tracker.setOwnerTerminal(nil, at: base.addingTimeInterval(800))
        file(.backgroundJob, at: 1400)
        let later = state(after: [], at: 1500)
        XCTAssertEqual(later?.attention, .seen, "ten minutes after the visit it does not ask again")

        // The agent got its turn back: the episode is over, and the clock with it.
        let resumed = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base.addingTimeInterval(1510))],
            at: 1511
        )
        XCTAssertEqual(resumed?.state, .working)
        XCTAssertNil(resumed?.backgroundSince)
        XCTAssertNil(resumed?.attention, "the episode took its «seen» with it")
    }

    /// The same call answered by walking in rather than pressing: the row
    /// asked, he came to its terminal, and it is seen for as long as the job
    /// holds the session — the status bar and the banner read the same
    /// answer.
    func testWalkingIntoAJobThatAskedAnswersItForGood() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [shown],
                events: offset == 1
                    ? [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)]
                    : [],
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(at offset: TimeInterval) {
            reader.metadata = AgentSessionMetadata(
                name: "kj",
                reportedState: .backgroundJob,
                stateReportedAt: base.addingTimeInterval(offset)
            )
        }

        file(at: 0.3)
        XCTAssertNil(state(at: 1)?.attention)
        file(at: 700)
        XCTAssertEqual(state(at: 701)?.attention, .unseen, "ten minutes away: it asks")

        XCTAssertTrue(tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(702)), "the call is answered the moment he comes")
        XCTAssertEqual(state(at: 705)?.attention, .seen)
        tracker.setOwnerTerminal("ttys002", at: base.addingTimeInterval(705))
        file(at: 1400)
        XCTAssertEqual(state(at: 1401)?.attention, .seen, "he left, and it does not ask again")
        file(at: 2500)
        let late = state(at: 2501)
        XCTAssertEqual(late?.attention, .seen)
        XCTAssertTrue(try XCTUnwrap(late?.jobAsksOutLoud), "the job is old enough to call out loud, and is not unseen")
    }

    /// The half hour the owner asked for on 2026-09-13: «пусть баннер приходит
    /// даже, когда окно с сессией открыто». Coming to a terminal is courtesy —
    /// it quiets the mark and starts its count again — but it says nothing
    /// about how long the job has been holding the session, and that is what
    /// the call counts. Hence two clocks: `backgroundSince` for the mark, which
    /// a visit restarts, and `jobHeldSince` for the call, which only the end of
    /// the episode moves.
    ///
    /// The day this was written, his visits were what ate the mark: he came to
    /// `arch` oftener than once in ten minutes, and the row never asked at all.
    func testTheCallForAHeldSessionCountsTheJobAndNotTheVisits() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [shown],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState?, at offset: TimeInterval?) {
            reader.metadata = AgentSessionMetadata(
                name: "kj",
                reportedState: state,
                stateReportedAt: offset.map { base.addingTimeInterval($0) }
            )
        }

        file(.backgroundJob, at: 0.3)
        let held = state(
            after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)],
            at: 1
        )
        XCTAssertEqual(held?.jobHeldSince, base.addingTimeInterval(1), "the job's own clock starts with it")
        XCTAssertFalse(try XCTUnwrap(held?.jobAsksOutLoud), "a job this young calls for nothing")

        // He walked into its terminal a quarter of an hour in, and stays there.
        XCTAssertFalse(tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(899)), "nothing is waiting here, so nothing is marked")
        file(.backgroundJob, at: 900)
        let visited = state(after: [], at: 901)
        XCTAssertEqual(visited?.backgroundSince, base.addingTimeInterval(901), "the mark is courteous")
        XCTAssertEqual(visited?.jobHeldSince, base.addingTimeInterval(1), "the job is as old as it is")
        XCTAssertFalse(try XCTUnwrap(visited?.jobAsksOutLoud))

        // Half an hour after the job took the session it calls out loud, and
        // that he is sitting in its window changes nothing about that.
        let calling = state(after: [], at: 1801)
        XCTAssertTrue(try XCTUnwrap(calling?.jobAsksOutLoud), "half an hour of holding")
        XCTAssertEqual(calling?.jobHeldSince, base.addingTimeInterval(1))
        XCTAssertNil(calling?.attention, "the mark is still on its own clock, and he is here")

        // The agent got its turn back: both clocks stop.
        let resumedFromJob = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base.addingTimeInterval(1810))],
            at: 1811
        )
        XCTAssertEqual(resumedFromJob?.state, .working)
        XCTAssertNil(resumedFromJob?.jobHeldSince)
        XCTAssertFalse(try XCTUnwrap(resumedFromJob?.jobAsksOutLoud))
    }

    /// The mirror of the two cases above, and the one the owner met: the stop
    /// never arrived at all. Thirteen events in a row — four tool calls and the
    /// stop closing the turn — were sent by the hooks and never reached the
    /// tracker, so the newest word it had was work. The agent's own file said
    /// `idle` seventeen milliseconds after the stop hook ran, and lost to that
    /// word for the whole ten minutes of freshness: the row said «Работает»
    /// over a session waiting for him, and the banner came nine minutes late.
    func testAStopThatNeverArrivedDoesNotHoldTheRowAtWork() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState?, at offset: TimeInterval?) {
            reader.metadata = AgentSessionMetadata(
                name: "solo",
                reportedState: state,
                stateReportedAt: offset.map { base.addingTimeInterval($0) }
            )
        }

        file(.working, at: -300)
        let working = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base)],
            at: 1
        )
        XCTAssertEqual(working?.state, .working)
        XCTAssertEqual(working?.stateSource, .hook)

        // The turn ends. Nothing of it reaches the tracker; the agent writes
        // its own word, and that word is now the newest thing anybody knows.
        file(.waitingInput, at: 60)
        let confirmed = state(after: [], at: 61)
        XCTAssertEqual(confirmed?.state, .waitingInput, "the file's newer word unseats a stale word of work")
        XCTAssertEqual(confirmed?.stateSource, .agentFile)
        XCTAssertEqual(confirmed?.waitingSince, base.addingTimeInterval(61), "the tick that first believed the file")
        XCTAssertNil(confirmed?.workingSince, "and the work episode is over")
        XCTAssertEqual(confirmed?.attention, .unseen, "which is what asks him to come")

        // The owner answers. An event with a time on it is newer than the file's
        // word again, and the row goes back to work on the spot.
        let resumed = state(
            after: [hookEvent(
                name: "UserPromptSubmit",
                sessionID: "hook-session",
                timestamp: base.addingTimeInterval(100)
            )],
            at: 101
        )
        XCTAssertEqual(resumed?.state, .working)
        XCTAssertEqual(resumed?.stateSource, .hook)
        XCTAssertNil(resumed?.waitingSince)
    }

    /// The owner's Esc on a question, 2026-12-02: «пикер ушёл, но состояние
    /// осталось "ждёт разрешения"». Claude Code sends no event for it; its
    /// own file, measured that evening, said `waiting` under the picker and
    /// `shell` the moment he pressed Esc, a background job being out. A word
    /// that is not `waiting`, written after the question was asked, takes
    /// the question off the row; `waiting`, or a word from before, leaves it.
    /// The turn Esc ends is the owner's move whatever job is out — Claude
    /// Code asks him what to do instead — and the row said «Фоновая задача»:
    /// «но это тоже не дело» (2026-12-03). `busy` is the agent at work.
    func testAQuestionTheOwnerWentPastIsNotHeldByItsEvent() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState, at offset: TimeInterval, asking: Bool = false) {
            reader.metadata = AgentSessionMetadata(
                name: "saqlume",
                reportedState: state,
                stateReportedAt: base.addingTimeInterval(offset),
                sessionIDs: [],
                asksForAnAnswer: asking
            )
        }
        func asked(at offset: TimeInterval) -> TrackedAgentSession? {
            state(
                after: [hookEvent(
                    name: "PermissionRequest",
                    sessionID: "hook-session",
                    timestamp: base.addingTimeInterval(offset)
                )],
                at: offset + 1
            )
        }

        file(.waitingInput, at: -0.1, asking: true)
        let question = asked(at: 0)
        XCTAssertEqual(question?.state, .waitingPermission)
        XCTAssertEqual(question?.stateSource, .hook)

        file(.waitingInput, at: 5, asking: true)
        XCTAssertEqual(state(after: [], at: 6)?.state, .waitingPermission, "`waiting` is the question itself")

        file(.backgroundJob, at: 14)
        let escaped = state(after: [], at: 15)
        XCTAssertEqual(escaped?.state, .waitingInput, "Esc with a job out is the owner's move")
        XCTAssertEqual(escaped?.stateSource, .agentFile)
        XCTAssertNotNil(escaped?.waitingSince)

        // The job's report wakes the agent, and its turn ends with no event.
        file(.working, at: 30)
        let woken = state(after: [], at: 31)
        XCTAssertEqual(woken?.state, .working, "`busy` is the agent at work")
        XCTAssertEqual(woken?.stateSource, .agentFile)

        file(.waitingInput, at: 40)
        _ = state(after: [], at: 41)
        let idle = state(after: [], at: 62)
        XCTAssertEqual(idle?.state, .waitingInput)
        XCTAssertEqual(idle?.stateSource, .agentFile)

        // Asked again: the file's word from before the question says nothing.
        let again = asked(at: 70)
        XCTAssertEqual(again?.state, .waitingPermission)
        XCTAssertEqual(again?.stateSource, .hook)

        // Approved in the terminal: the tool runs, and no event comes until
        // it is done.
        file(.working, at: 75)
        let approved = state(after: [], at: 76)
        XCTAssertEqual(approved?.state, .working)
        XCTAssertNil(approved?.waitingSince)
    }

    /// A question on the agent's screen is told apart from the state: «можем
    /// определять, когда агент показывает пикер?», then «кажется, пикер может
    /// прийти с обычным waitingInput» (the owner, 2026-11-28). Claude Code
    /// writes `waiting` into its file the moment a picker is shown; the hook's
    /// `PermissionRequest` reaches the state ten seconds later, and a lost one
    /// leaves the file's word, which the state reads as waiting for input.
    func testAQuestionOnTheAgentsScreenIsToldWhateverTheStateSays() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState, at offset: TimeInterval, asks: Bool = false) {
            reader.metadata = AgentSessionMetadata(
                name: "solo",
                reportedState: state,
                stateReportedAt: base.addingTimeInterval(offset),
                sessionIDs: [],
                asksForAnAnswer: asks
            )
        }
        func event(_ name: String, at offset: TimeInterval) -> HookEvent {
            hookEvent(name: name, sessionID: "hook-session", timestamp: base.addingTimeInterval(offset))
        }

        file(.working, at: -300)
        let working = state(after: [event("PreToolUse", at: 0)], at: 1)
        XCTAssertEqual(working?.state, .working)
        XCTAssertNil(working?.askingSince)

        // A picker: the file says so at once, the hook's word waits its ten
        // seconds of confirmation.
        file(.waitingInput, at: 10, asks: true)
        let shown = state(after: [event("PermissionRequest", at: 10.2)], at: 11)
        XCTAssertEqual(shown?.state, .working, "the wait is not confirmed yet")
        XCTAssertEqual(shown?.askingSince, base.addingTimeInterval(10), "the question is told at once")
        let confirmed = state(after: [], at: 25)
        XCTAssertEqual(confirmed?.state, .waitingPermission)
        XCTAssertEqual(confirmed?.askingSince, base.addingTimeInterval(10), "the same question")

        // Answered.
        file(.working, at: 40)
        let answered = state(after: [event("PostToolUse", at: 40.1)], at: 41)
        XCTAssertEqual(answered?.state, .working)
        XCTAssertNil(answered?.askingSince)

        // The next picker's event is lost: the file's word wins, and the
        // state says waiting for input. The question is told all the same.
        file(.waitingInput, at: 60, asks: true)
        XCTAssertEqual(state(after: [], at: 61)?.askingSince, base.addingTimeInterval(60))
        let lost = state(after: [], at: 82)
        XCTAssertEqual(lost?.state, .waitingInput)
        XCTAssertEqual(lost?.stateSource, .agentFile)
        XCTAssertEqual(lost?.askingSince, base.addingTimeInterval(60), "a question all the same")

        // A rest is no question.
        file(.waitingInput, at: 90)
        XCTAssertNil(state(after: [], at: 91)?.askingSince)
    }

    /// What the rule above must not touch, and the reason it was left undone
    /// when this was last considered: the comparison is between an event and a
    /// word, and only a word of **work** can lose it.
    ///
    /// A word of the file written before the hook's is the turn that just
    /// ended, not news. And the file has no word for «the agent is asking
    /// permission» — it writes `waiting` — so a file believed over a question
    /// would put out the one mark that says he has been asked something.
    func testAnOlderWordOrAQuestionKeepsTheHooksState() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }
        func file(_ state: AgentSessionState?, at offset: TimeInterval?, asking: Bool = false) {
            reader.metadata = AgentSessionMetadata(
                name: "solo",
                reportedState: state,
                stateReportedAt: offset.map { base.addingTimeInterval($0) },
                sessionIDs: [],
                asksForAnAnswer: asking
            )
        }

        file(.waitingInput, at: 0)
        let working = state(
            after: [hookEvent(
                name: "UserPromptSubmit",
                sessionID: "hook-session",
                timestamp: base.addingTimeInterval(5)
            )],
            at: 6
        )
        XCTAssertEqual(working?.state, .working, "the agent was given its turn after the file said idle")
        XCTAssertEqual(working?.stateSource, .hook)

        // `waiting`: the question on the agent's screen.
        file(.waitingInput, at: 40, asking: true)
        _ = state(
            after: [hookEvent(
                name: "PermissionRequest",
                sessionID: "hook-session",
                timestamp: base.addingTimeInterval(35)
            )],
            at: 36
        )
        let asked = state(after: [], at: 57)
        XCTAssertEqual(asked?.state, .waitingPermission, "a newer word of the file cannot put out the question")
        XCTAssertEqual(asked?.stateSource, .hook)
    }

    /// The owner switching to a session's window is the commonest way of seeing
    /// it, and until now it did not count. The host says which terminal he is
    /// looking at; a waiting session shown there has been seen.
    func testTheOwnerAtASessionsTerminalHasSeenItsEpisode() throws {
        let tracker = makeTracker()
        let stoppedAt = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        _ = tracker.reconcile(
            processes: [shown],
            events: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: stoppedAt)],
            now: stoppedAt.addingTimeInterval(1)
        )

        XCTAssertFalse(tracker.setOwnerTerminal("ttys050", at: stoppedAt.addingTimeInterval(1.5)), "another terminal: nothing of his is shown there")
        XCTAssertFalse(tracker.setOwnerTerminal(nil, at: stoppedAt.addingTimeInterval(1.5)), "no terminal at all changes nothing")
        let stillUnseen = try XCTUnwrap(
            tracker.reconcile(processes: [shown], events: [], now: stoppedAt.addingTimeInterval(2)).sessions.first
        )
        XCTAssertEqual(stillUnseen.attention, .unseen)

        XCTAssertTrue(tracker.setOwnerTerminal("ttys041", at: stoppedAt.addingTimeInterval(2.5)))
        let seen = try XCTUnwrap(
            tracker.reconcile(processes: [shown], events: [], now: stoppedAt.addingTimeInterval(3)).sessions.first
        )
        XCTAssertEqual(seen.attention, .seen)
        XCTAssertEqual(seen.waitingSince, stoppedAt, "seeing does not restart the episode")
        XCTAssertFalse(tracker.setOwnerTerminal("ttys041", at: stoppedAt.addingTimeInterval(3)), "already seen: nothing moves twice")
    }

    /// He walks into the tab while the stop is still being confirmed, and the
    /// banner arrives after him anyway. The ten seconds exist so a session
    /// that stops for a moment does not shout, but during them the row is not
    /// waiting yet — and marking a wait seen only ever looked at rows that were.
    /// So his visit fell between the two: too late for the row he came to, too
    /// early for the one the banner was about. Since 2026-12-03 only codex's
    /// request for permission is held so.
    func testWalkingInDuringTheConfirmationIsStillSeeingIt() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [shown],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }

        let working = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base)],
            at: 1
        )
        XCTAssertEqual(working?.state, .working)

        let pending = state(
            after: [hookEvent(
                name: "PermissionRequest",
                sessionID: "hook-session",
                timestamp: base.addingTimeInterval(10)
            )],
            at: 11
        )
        XCTAssertEqual(pending?.state, .working, "the request is still being confirmed")
        XCTAssertNil(pending?.attention, "and nothing is asking for him yet")

        // He comes to the tab inside those ten seconds and then looks
        // elsewhere — at the other window, at the panel, at another tab.
        XCTAssertFalse(
            tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(12)),
            "nothing published has moved: the row is not waiting yet"
        )
        XCTAssertFalse(tracker.setOwnerTerminal(nil, at: base.addingTimeInterval(14)))

        let confirmed = state(after: [], at: 31)
        XCTAssertEqual(confirmed?.state, .waitingPermission)
        XCTAssertEqual(
            confirmed?.attention,
            .seen,
            "he was in that tab while it was asking, so the banner has nothing to tell him"
        )
    }

    /// The same ten seconds for a session he never came to: the episode is
    /// born unseen and the banner is right to arrive.
    func testAStopHeNeverCameToStillAsksForHim() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [shown],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }

        _ = state(
            after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base)],
            at: 1
        )
        _ = state(
            after: [hookEvent(
                name: "Stop",
                sessionID: "hook-session",
                timestamp: base.addingTimeInterval(10)
            )],
            at: 11
        )
        XCTAssertFalse(tracker.setOwnerTerminal("ttys050", at: base.addingTimeInterval(12)), "another tab is not this one")

        let confirmed = state(after: [], at: 31)
        XCTAssertEqual(confirmed?.state, .waitingInput)
        XCTAssertEqual(confirmed?.attention, .unseen)
    }

    /// A session started by another session has no terminal of its own, and its
    /// work goes on in the tab of the one that started it. Measured on the live
    /// machine 2026-09-09: `codex` under a shell with no terminal, under the
    /// `claude` that started it on `ttys006`. See
    /// `docs/records/2026-09-09-session-parent-navigation-design.md`.
    func testASessionStartedByAnotherCarriesTheTerminalItWasStartedFrom() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 40463),
                plainSnapshot(pid: 40463, parentPID: 21529),
                plainSnapshot(pid: 21529, parentPID: 20713, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNil(session.tty, "it has no terminal of its own")
        XCTAssertEqual(session.ancestorTTY, "ttys006")
    }

    /// A session with a terminal of its own claims no other: the second name
    /// answers «where to go when there is no own one», and a session that has
    /// one asks nothing.
    func testASessionWithATerminalOfItsOwnClaimsNoOther() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: "ttys041", parentPID: 21529),
                plainSnapshot(pid: 21529, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.tty, "ttys041")
        XCTAssertNil(session.ancestorTTY)
    }

    /// And a session no ancestor of which has one carries neither. This is the
    /// observer session: it grows from a background service under `launchd`, and
    /// there is no tab anywhere above it to be taken to.
    func testASessionWithNoTerminalAnywhereAboveItCarriesNeither() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 3075),
                plainSnapshot(pid: 3075, parentPID: 1, basename: "bun"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNil(session.tty)
        XCTAssertNil(session.ancestorTTY, "there is no tab above it to be taken to")
    }

    /// Which session a session came out of: the nearest ancestor that is itself
    /// the root of one. The same chain as the terminal above, measured again on
    /// 2026-09-12 — `codex` under a shell with no terminal, under the `claude`
    /// that started it — and here it is asked whose work this is rather than
    /// which tab to open. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    func testASessionStartedByAnotherNamesTheSessionItCameOutOf() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 40463),
                plainSnapshot(pid: 40463, parentPID: 21529),
                claudeSnapshot(pid: 21529, parentPID: 20713, tty: "ttys006"),
                plainSnapshot(pid: 20713, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let child = try XCTUnwrap(delta.sessions.first { $0.vendor == .codex })
        let parent = try XCTUnwrap(delta.sessions.first { $0.vendor == .claude })
        XCTAssertEqual(child.parentSessionID, parent.id)
        XCTAssertNil(parent.parentSessionID, "a shell is not a session")
    }

    /// The walk looks for a session, not for a terminal, so an ancestor that has
    /// one without being a session does not end it. The two questions share a
    /// climb and nothing else.
    func testATerminalOnTheWayUpDoesNotPassForTheSession() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 40463),
                plainSnapshot(pid: 40463, parentPID: 21529, tty: "ttys006"),
                claudeSnapshot(pid: 21529, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let child = try XCTUnwrap(delta.sessions.first { $0.vendor == .codex })
        let parent = try XCTUnwrap(delta.sessions.first { $0.vendor == .claude })
        XCTAssertEqual(child.ancestorTTY, "ttys006", "the shell already has the tab")
        XCTAssertEqual(child.parentSessionID, parent.id)
    }

    /// A session grown from a service of a session came out of no session. The
    /// owner met it on 2026-10-01: after a restart his `claude` was the first to
    /// come up, its plugin's MCP server started the plugin's daemon, the daemon
    /// never left that tree, and both observer sessions stood under his row as
    /// his own work — the one serving another session too. What an agent runs
    /// it runs through a shell, and the first step under this one is `node`.
    /// The tab above belongs to the same session, so it goes with the parent.
    func testASessionGrownFromAServiceOfASessionCameOutOfNone() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                claudeSnapshot(pid: 1284, parentPID: 1155),
                plainSnapshot(pid: 1155, parentPID: 1145, basename: "bun"),
                plainSnapshot(pid: 1145, parentPID: 1092, tty: "ttys000", basename: "node"),
                plainSnapshot(pid: 1092, parentPID: 1015, tty: "ttys000", basename: "node"),
                claudeSnapshot(pid: 1015, parentPID: 744, tty: "ttys000"),
                plainSnapshot(pid: 744, parentPID: 1, tty: "ttys000"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let observer = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 1284 })
        XCTAssertNil(observer.parentSessionID)
        XCTAssertNil(observer.ancestorTTY, "the tab of a session it did not come out of")
    }

    /// Only the first step under the session is asked: what the shell of a
    /// command went on to run is the command's own business. The chain of
    /// 2026-09-12 — `codex` under the `node` of its launcher, under the shell
    /// the parent's tool started.
    func testAProgramBetweenTheShellAndTheSessionDoesNotMakeItAService() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 53186),
                plainSnapshot(pid: 53186, parentPID: 53180, basename: "node"),
                plainSnapshot(pid: 53180, parentPID: 32214),
                claudeSnapshot(pid: 32214, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let child = try XCTUnwrap(delta.sessions.first { $0.vendor == .codex })
        let parent = try XCTUnwrap(delta.sessions.first { $0.vendor == .claude })
        XCTAssertEqual(child.parentSessionID, parent.id)
        XCTAssertEqual(child.ancestorTTY, "ttys006")
    }

    /// A session standing right under a session has no step between them to
    /// ask, and came out of it.
    func testASessionRightUnderASessionCameOutOfIt() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 21529),
                claudeSnapshot(pid: 21529, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let child = try XCTUnwrap(delta.sessions.first { $0.vendor == .codex })
        let parent = try XCTUnwrap(delta.sessions.first { $0.vendor == .claude })
        XCTAssertEqual(child.parentSessionID, parent.id)
    }

    /// A program whose whole work is to run the command it was given stands
    /// for no service: the owner met it on 2026-12-05 22:13, when the codex
    /// reviewing task 125 asked `claude -p` for a second opinion. The hook of
    /// rtk had turned the command into `rtk proxy claude …`, zsh had become
    /// `rtk`, and the row stood alone under `~` instead of under the codex.
    func testASessionBehindAWrapperCameOutOfTheSessionAboveIt() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                claudeSnapshot(pid: 26490, parentPID: 26464),
                plainSnapshot(pid: 26464, parentPID: 23218, basename: "rtk"),
                agentSnapshot(pid: 23218, tty: nil, parentPID: 23199),
                plainSnapshot(pid: 23199, parentPID: 46122, basename: "bash"),
                claudeSnapshot(pid: 46122, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let opinion = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 26490 })
        let reviewer = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 23218 })
        XCTAssertEqual(opinion.parentSessionID, reviewer.id)
        XCTAssertEqual(opinion.ancestorTTY, "ttys006", "the tab of the family it came out of")
    }

    /// The same under codex for a codex: the reviewer of task 99 started
    /// `codex exec --ephemeral` through rtk at 22:41 the same evening, and its
    /// row stood among the services, «started by rtk».
    func testACodexBehindAWrapperCameOutOfTheCodexThatRanIt() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 56941, tty: nil, parentPID: 56886),
                plainSnapshot(pid: 56886, parentPID: 2731, basename: "rtk"),
                agentSnapshot(pid: 2731, tty: nil, parentPID: 1),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let opinion = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 56941 })
        let reviewer = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 2731 })
        XCTAssertEqual(opinion.parentSessionID, reviewer.id)
    }

    /// Wrappers in a row are passed one after another, and a wrapper over the
    /// shell of a command leaves the shell to be judged.
    func testWrappersInARowAndAWrapperOverAShellAreBothPassed() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, tty: nil, parentPID: 31),
                plainSnapshot(pid: 31, parentPID: 30, basename: "nice"),
                plainSnapshot(pid: 30, parentPID: 10, basename: "rtk"),
                claudeSnapshot(pid: 10, parentPID: 1, tty: "ttys006"),
                agentSnapshot(pid: 43, tty: nil, parentPID: 21),
                plainSnapshot(pid: 21, parentPID: 20),
                plainSnapshot(pid: 20, parentPID: 11, basename: "env"),
                claudeSnapshot(pid: 11, parentPID: 1, tty: "ttys007"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let inARow = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        let overAShell = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 43 })
        let first = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 10 })
        let second = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 11 })
        XCTAssertEqual(inARow.parentSessionID, first.id)
        XCTAssertEqual(overAShell.parentSessionID, second.id)
    }

    /// A wrapper is passed, not believed: under it the step is judged as it
    /// would be without it. A service started through `env` is still a
    /// program by name under the session, and what grew from it came out of
    /// none — the observers of 2026-10-01 with `env` before their MCP server.
    func testAServiceBehindAWrapperIsStillAService() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                claudeSnapshot(pid: 1284, parentPID: 1155),
                plainSnapshot(pid: 1155, parentPID: 1145, basename: "bun"),
                plainSnapshot(pid: 1145, parentPID: 1092, tty: "ttys000", basename: "node"),
                plainSnapshot(pid: 1092, parentPID: 1015, tty: "ttys000", basename: "env"),
                claudeSnapshot(pid: 1015, parentPID: 744, tty: "ttys000"),
                plainSnapshot(pid: 744, parentPID: 1, tty: "ttys000"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let observer = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 1284 })
        XCTAssertNil(observer.parentSessionID)
        XCTAssertNil(observer.ancestorTTY, "the tab of a session it did not come out of")
    }

    /// The step judged is the first under the wrappers, the one nearest the
    /// session above, and not a shell further down: a service that ran a shell
    /// of its own is still a service. Found by the review of task 133, which
    /// judged the step nearest the child and stayed green.
    func testTheStepJudgedIsTheOneRightUnderTheWrappers() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, tty: nil, parentPID: 32),
                plainSnapshot(pid: 32, parentPID: 31, basename: "sh"),
                plainSnapshot(pid: 31, parentPID: 30, basename: "node"),
                plainSnapshot(pid: 30, parentPID: 10, basename: "env"),
                claudeSnapshot(pid: 10, parentPID: 1, tty: "ttys006"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let grown = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
        XCTAssertNil(grown.parentSessionID)
        XCTAssertNil(grown.ancestorTTY)
    }

    /// Every wrapper by its name, and the programs that only look like one:
    /// `sudo` runs as somebody else, `npx` and `uvx` run a package — the way
    /// MCP servers are started.
    func testWhichProgramsAreWrappers() throws {
        let wrappers = ["rtk", "env", "nice", "nohup", "timeout", "gtimeout", "time", "caffeinate", "stdbuf"]
        for name in wrappers + ["sudo", "npx", "uvx"] {
            let tracker = makeTracker()
            let delta = tracker.reconcile(
                processes: [
                    agentSnapshot(pid: 42, tty: nil, parentPID: 30),
                    plainSnapshot(pid: 30, parentPID: 10, basename: name),
                    claudeSnapshot(pid: 10, parentPID: 1, tty: "ttys006"),
                ],
                events: [],
                now: Date(timeIntervalSince1970: 1_777_000_400)
            )

            let child = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 42 })
            let parent = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 10 })
            if wrappers.contains(name) {
                XCTAssertEqual(child.parentSessionID, parent.id, name)
            } else {
                XCTAssertNil(child.parentSessionID, name)
            }
        }
    }

    /// What a codex thread runs reaches its window by the thread it names, not
    /// by a shell, and that is evidence enough of whose command it is: a session
    /// under a program the window adopted came out of the window.
    func testAStepTheWindowAdoptedIsACommandWhateverItsName() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = sharedServerTracker(arguments: CountingArgumentReader(
            models: [:], threads: [53: "thread-b"]
        ))
        let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        let processes = sharedServerMachine().filter { $0.identity.pid != 54 } + [
            ProcessSnapshot(
                identity: ProcessIdentity(pid: 55, startTime: 500, uid: 501),
                parentPID: 53,
                resolvedExecutablePath: codex,
                cwd: "/Users/example/enarche/review",
                cpuPercent: MachineCPUShare(percent: 0.1),
                residentBytes: 1_024,
                basename: "codex"
            ),
        ]
        _ = tracker.reconcile(
            processes: processes, events: [enarcheEvent("UserPromptSubmit", at: base)], now: base
        )

        let delta = tracker.reconcile(processes: processes, events: [], now: base.addingTimeInterval(5))

        let enarche = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 43 })
        let review = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 55 })
        XCTAssertEqual(review.parentSessionID, enarche.id)
    }

    /// How agy runs a command has not been measured, so a step under it is not
    /// judged by its name: the session above stays the parent, as before.
    func testAStepUnderAVendorNotMeasuredIsNotJudged() throws {
        let agyPath = "/Users/example/.local/bin/agy"
        let codexPath = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: SessionSignatureProvider(signatures: [
                    agyPath: ExecutableSignature(identifier: "cli", teamIdentifier: "EQHXZ8M8AV"),
                    codexPath: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                ]),
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: NoAgentSessionMetadataReader(),
            arguments: CountingArgumentReader(models: [:]),
            monitoredUID: 501
        )
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: nil, parentPID: 600),
                plainSnapshot(pid: 600, parentPID: 500, basename: "python3"),
                ProcessSnapshot(
                    identity: ProcessIdentity(pid: 500, startTime: 100, uid: 501),
                    parentPID: 1,
                    resolvedExecutablePath: agyPath,
                    cwd: "/Users/example/clone",
                    cpuPercent: MachineCPUShare(percent: 1),
                    residentBytes: 1_024,
                    basename: "agy",
                    tty: "ttys009"
                ),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let child = try XCTUnwrap(delta.sessions.first { $0.vendor == .codex })
        let parent = try XCTUnwrap(delta.sessions.first { $0.vendor == .agy })
        XCTAssertEqual(child.parentSessionID, parent.id)
    }

    /// A session the owner started in his own tab came out of nothing: above it
    /// are his shell and his terminal, and neither is a session.
    func testASessionOfTheOwnersOwnNamesNoSessionAboveIt() throws {
        let tracker = makeTracker()
        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(tty: "ttys041", parentPID: 20713),
                plainSnapshot(pid: 20713, parentPID: 1, tty: "ttys041"),
            ],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNil(session.parentSessionID)
    }

    /// The climb has the same limit as the one for a terminal, and for the same
    /// reason: the table was not collected in an instant, and a parent in it may
    /// already belong to somebody else.
    func testTheWalkForASessionStopsAtTheSameLimitAsTheOneForATerminal() throws {
        func parentOfAgent(underShells count: Int32) throws -> String? {
            let tracker = makeTracker()
            let shells = (0..<count).map {
                plainSnapshot(pid: 1_000 + $0, parentPID: $0 == count - 1 ? 2_000 : 1_001 + $0)
            }
            let delta = tracker.reconcile(
                processes: [agentSnapshot(tty: nil, parentPID: 1_000)]
                    + shells
                    + [claudeSnapshot(pid: 2_000, parentPID: 1, tty: "ttys006")],
                events: [],
                now: Date(timeIntervalSince1970: 1_777_000_400)
            )
            return try XCTUnwrap(delta.sessions.first { $0.vendor == .codex }).parentSessionID
        }

        XCTAssertNotNil(try parentOfAgent(underShells: 15), "the sixteenth step still looks")
        XCTAssertNil(try parentOfAgent(underShells: 16), "the seventeenth is not taken")
    }

    func testASessionWithoutATerminalIsNotSeenThroughOne() {
        let tracker = makeTracker()
        let stoppedAt = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot(tty: nil)],
            events: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: stoppedAt)],
            now: stoppedAt.addingTimeInterval(1)
        )

        XCTAssertFalse(tracker.setOwnerTerminal("ttys041", at: stoppedAt.addingTimeInterval(1.5)))
    }

    /// An agent that stops in the window the owner is looking at has been seen
    /// before the panel could say otherwise: the episode is born seen, so no row
    /// jumps to the top and no banner is asked for. Once he has looked away, the
    /// next episode is born unseen as before.
    func testAnEpisodeBornUnderTheOwnersEyesIsBornSeen() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let shown = agentSnapshot(tty: "ttys041")
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(processes: [shown], events: events, now: base.addingTimeInterval(offset)).sessions.first
        }

        XCTAssertFalse(tracker.setOwnerTerminal("ttys041", at: base), "nothing waits yet")
        let watched = state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base)], at: 1)
        XCTAssertEqual(watched?.attention, .seen)
        XCTAssertEqual(watched?.waitingSince, base, "born seen is still an episode with a beginning")

        _ = tracker.setOwnerTerminal(nil, at: base.addingTimeInterval(1))
        _ = state(after: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: base.addingTimeInterval(10))], at: 11)
        let unwatched = state(after: [hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base.addingTimeInterval(12))], at: 32)
        XCTAssertEqual(unwatched?.attention, .unseen)
        XCTAssertEqual(unwatched?.waitingSince, base.addingTimeInterval(12))
    }

    /// Found on the owner's machine: his own session, stopped for good, got a
    /// pair of `SubagentStop` events with no identifier minutes after every
    /// `Stop`, and each pair turned the row from waiting back to working. A
    /// subagent returning says nothing about the main agent by itself.
    func testAStraySubagentStopLeavesAStoppedSessionWaiting() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func event(_ name: String, at offset: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .codex,
                event: name,
                sessionID: "hook-session",
                cwdBasename: "project",
                timestamp: base.addingTimeInterval(offset)
            )
        }
        func state(after events: [HookEvent], at offset: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: events,
                now: base.addingTimeInterval(offset)
            ).sessions.first
        }

        let stopped = state(after: [event("Stop", at: 0)], at: 1)
        XCTAssertEqual(stopped?.state, .waitingInput)

        let stray = state(after: [event("SubagentStop", at: 3), event("SubagentStop", at: 3.001)], at: 4)
        XCTAssertEqual(stray?.state, .waitingInput, "nothing of his came back to work")
        XCTAssertEqual(stray?.waitingSince, base, "the same episode of waiting")

        let working = state(after: [event("PreToolUse", at: 10)], at: 11)
        XCTAssertEqual(working?.state, .working)
        let strayAgain = state(after: [event("SubagentStop", at: 12)], at: 13)
        XCTAssertEqual(strayAgain?.state, .working, "and it does not stop work either")
    }

    /// A subagent event without an identifier is still a subagent; it is counted
    /// rather than named, so a vendor that omits the id does not put the owner
    /// back to being told his session waits for him while it does not.
    func testSubagentsWithoutIdentifiersAreCountedRatherThanIgnored() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let events = [
            hookEvent(name: "SubagentStart", sessionID: "hook-session", timestamp: base),
            hookEvent(name: "Stop", sessionID: "hook-session", timestamp: base.addingTimeInterval(1)),
        ]

        let stopped = tracker.reconcile(
            processes: [agentSnapshot()],
            events: events,
            now: base.addingTimeInterval(2)
        ).sessions.first
        XCTAssertEqual(stopped?.state, .runningSubagents)

        let done = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "SubagentStop", sessionID: "hook-session", timestamp: base.addingTimeInterval(3))],
            now: base.addingTimeInterval(4)
        ).sessions.first
        XCTAssertEqual(done?.state, .working)
    }

    /// The terminal the root process is shown in rides the session unread: which
    /// window that is belongs to the host.
    func testTheRootProcessTerminalRidesTheSession() throws {
        let tracker = makeTracker()
        let session = try XCTUnwrap(tracker.reconcile(
            processes: [agentSnapshot(tty: "ttys041")],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        ).sessions.first)

        XCTAssertEqual(session.tty, "ttys041")
        XCTAssertEqual(session.seen().tty, "ttys041")
    }

    /// A window closed stays a row until two scans have missed it, on a
    /// terminal that may be the next one's by then: the row says whose it was
    /// to the end, and the window tells the two apart by it (task 528).
    func testARowAScanMissedKeepsTheLeaderOfItsTerminal() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let closed = agentSnapshot(pid: 42, tty: "ttys041", ttyLeader: 40)
        _ = tracker.reconcile(processes: [closed], events: [], now: now)

        let rows = tracker.reconcile(
            processes: [agentSnapshot(pid: 52, startTime: 200, tty: "ttys041", ttyLeader: 50)],
            events: [], now: now.addingTimeInterval(5)
        ).sessions

        XCTAssertEqual(rows.map(\.rootIdentity.pid), [42, 52])
        XCTAssertEqual(rows.map(\.tty), ["ttys041", "ttys041"])
        XCTAssertEqual(rows.map(\.ttyLeader), [40, 50])
        XCTAssertEqual(rows.map { $0.seen().ttyLeader }, [40, 50])
    }

    func testBridgeCodecPreservesSameSecondHookTransitionOrder() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        var receivedTimes = [
            base.addingTimeInterval(0.10),
            base.addingTimeInterval(0.25),
        ]
        var requestIDs = ["permission-request", "post-tool-use"]
        let runner = HookBridgeRunner(
            receivedAt: { receivedTimes.removeFirst() },
            requestID: { requestIDs.removeFirst() }
        )
        let transport = SessionHookRecordingTransport()
        let inputs = [
            "{\"session_id\":\"same-second\",\"cwd\":\"/tmp/project\",\"hook_event_name\":\"PermissionRequest\",\"permission_mode\":\"default\"}",
            "{\"session_id\":\"same-second\",\"cwd\":\"/tmp/project\",\"hook_event_name\":\"PostToolUse\",\"permission_mode\":\"default\"}",
        ]

        for input in inputs {
            XCTAssertEqual(runner.run(
                arguments: ["--vendor", "codex"],
                input: Data(input.utf8),
                transport: transport
            ), 0)
        }

        let events = try transport.frames.map { frame -> HookEvent in
            XCTAssertEqual(frame.last, 0x0A)
            let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
            return try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload)
        }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(
            events[0].timestamp.timeIntervalSince1970,
            base.addingTimeInterval(0.10).timeIntervalSince1970,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            events[1].timestamp.timeIntervalSince1970,
            base.addingTimeInterval(0.25).timeIntervalSince1970,
            accuracy: 0.000_001
        )

        let delta = makeTracker().reconcile(
            processes: [agentSnapshot()],
            events: events,
            now: base.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.agentSessionID, "same-second")
        XCTAssertEqual(session.state, .working)
        XCTAssertEqual(session.stateSource, .hook)
    }

    /// The first hook binding used to close the row and open another one under
    /// the agent's own name — the honest bookkeeping for a rename, and the reason
    /// the rename was survivable at all. There is no rename now, so there is
    /// nothing to close: the row goes on being the row, having learnt what the
    /// agent calls itself.
    func testFirstHookBindingDoesNotCloseTheRowItBindsTo() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let beforeBinding = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: now
        )
        let processDerived = try XCTUnwrap(beforeBinding.started.first)
        let event = HookEvent(
            vendor: .codex,
            event: "PermissionRequest",
            sessionID: "hook-session",
            cwdBasename: "project",
            timestamp: now.addingTimeInterval(1)
        )

        let afterBinding = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [event],
            now: now.addingTimeInterval(1)
        )

        XCTAssertTrue(afterBinding.started.isEmpty)
        XCTAssertTrue(afterBinding.ended.isEmpty)
        XCTAssertEqual(afterBinding.updated.map(\.id), [processDerived.id])
        XCTAssertEqual(afterBinding.updated.map(\.agentSessionID), ["hook-session"])
    }

    func testSessionEndHookProducesEndedDelta() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(processes: [agentSnapshot()], events: [], now: now)
        let event = HookEvent(
            vendor: .codex,
            event: "SessionEnd",
            sessionID: "hook-session",
            cwdBasename: "project",
            timestamp: now.addingTimeInterval(1)
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [event],
            now: now.addingTimeInterval(1)
        )

        let ended = try XCTUnwrap(delta.ended.first)
        XCTAssertEqual(ended.agentSessionID, "hook-session")
        XCTAssertEqual(ended.state, .ended)
        XCTAssertEqual(ended.stateSource, .hook)
    }

    /// The end outlives the process that sent it. `SessionEnd` runs about a
    /// second before the agent exits, and the next sweep finds no process to
    /// read it against — so the word was dropped and the row left by the two
    /// missed scans instead, five to eleven seconds later.
    ///
    /// The owner met that on 2026-09-15: he closed a session, came back with
    /// `claude -c`, and stood in front of two rows of the same name, because the
    /// new session's row was up at 12:07:14 while the old one held until
    /// 12:07:22. The word is the agent's own and it is already in hand, so the
    /// row closes on it rather than waiting to be missed twice.
    func testAnEndArrivingAfterItsProcessIsGoneStillClosesTheRow() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "SessionStart", sessionID: "session-a", timestamp: now)],
            now: now
        )

        let delta = tracker.reconcile(
            processes: [],
            events: [hookEvent(
                name: "SessionEnd",
                sessionID: "session-a",
                timestamp: now.addingTimeInterval(1)
            )],
            now: now.addingTimeInterval(2)
        )

        let ended = try XCTUnwrap(delta.ended.first)
        XCTAssertEqual(ended.agentSessionID, "session-a")
        XCTAssertEqual(ended.state, .ended)
        XCTAssertEqual(ended.stateSource, .hook)
        XCTAssertTrue(delta.sessions.isEmpty, "the row is gone the moment its end is read")
    }

    /// The list is what the sleep count is taken from — the daemon counts the
    /// sessions this returns — so a session that has ended has to leave it. The
    /// tracker used to hold a sleep controller of its own and this case read the
    /// count off that; it decides nothing about sleep now, and the list is the
    /// same fact one step earlier.
    func testExplicitHookEndRemovesSessionFromAgentsOnlySleepCount() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let active = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "SessionStart", sessionID: "session-a", timestamp: now)],
            now: now
        )

        let ended = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "SessionEnd",
                sessionID: "session-a",
                timestamp: now.addingTimeInterval(1)
            )],
            now: now.addingTimeInterval(1)
        )

        XCTAssertEqual(active.sessions.count, 1)
        XCTAssertTrue(ended.sessions.isEmpty)
    }

    /// A quiet process cannot retract the agent's request for the owner.
    /// The same wait and its seen marker survive until work or session end.
    func testWaitingSurvivesSilenceUntilWorkOrSessionEnd() throws {
        for (waitingEvent, expected) in [
            ("Stop", AgentSessionState.waitingInput),
            ("PermissionRequest", .waitingPermission),
        ] {
            for nextEvent in ["UserPromptSubmit", "SessionEnd"] {
                let tracker = makeTracker()
                let base = Date(timeIntervalSince1970: 1_777_000_400)
                func tick(_ second: TimeInterval, event: String? = nil, cpu: Double = 0) -> SessionDelta {
                    let now = base.addingTimeInterval(second)
                    return tracker.reconcile(
                        processes: [agentSnapshot(cpuPercent: MachineCPUShare(percent: cpu))],
                        events: event.map { [hookEvent(name: $0, sessionID: "s", timestamp: now)] } ?? [],
                        now: now
                    )
                }
                _ = tick(0, event: "PreToolUse")
                _ = tick(1, event: waitingEvent)
                let confirmed = try XCTUnwrap(tick(21).sessions.first)
                XCTAssertEqual(confirmed.state, expected)
                let quiet = try XCTUnwrap(tick(602).sessions.first)
                XCTAssertEqual(quiet.state, expected)
                XCTAssertEqual(quiet.stateSource, .hook)
                XCTAssertEqual(quiet.waitingSince, base.addingTimeInterval(1))
                XCTAssertEqual(quiet.attention, .unseen)
                XCTAssertTrue(tracker.acknowledgeSession(id: confirmed.id))
                let seen = try XCTUnwrap(tick(3601, cpu: 3).sessions.first)
                XCTAssertEqual(seen.state, expected, "CPU use does not answer the request")
                XCTAssertEqual(seen.waitingSince, base.addingTimeInterval(1))
                XCTAssertEqual(seen.attention, .seen)

                let next = tick(3602, event: nextEvent)
                if nextEvent == "SessionEnd" {
                    XCTAssertTrue(next.sessions.isEmpty)
                    XCTAssertEqual(next.ended.first?.state, .ended)
                } else {
                    let resumed = try XCTUnwrap(next.sessions.first)
                    XCTAssertEqual(resumed.state, .working)
                    XCTAssertNil(resumed.waitingSince)
                    XCTAssertNil(resumed.attention)
                }
            }
        }
    }

    func testAStopOverriddenByBackgroundWorkDoesNotReturnWhenTheFileDisappears() throws {
        for initiallyWaiting in [false, true] {
            let metadata = ScriptedSessionMetadataReader()
            let tracker = makeTracker(metadataReader: metadata)
            let base = Date(timeIntervalSince1970: 1_777_000_400)
            let process = agentSnapshot(cpuPercent: MachineCPUShare(percent: 0))
            let background = AgentSessionMetadata(
                name: nil, reportedState: .backgroundJob,
                stateReportedAt: base.addingTimeInterval(0.3)
            )
            metadata.metadata = initiallyWaiting ? nil : background
            let stopped = try XCTUnwrap(tracker.reconcile(
                processes: [process],
                events: [hookEvent(name: "Stop", sessionID: "s", timestamp: base)],
                now: base
            ).sessions.first)
            XCTAssertEqual(stopped.state, initiallyWaiting ? .waitingInput : .backgroundJob)
            metadata.metadata = background
            XCTAssertEqual(tracker.reconcile(
                processes: [process], events: [], now: base.addingTimeInterval(1)
            ).sessions.first?.state, .backgroundJob)
            metadata.metadata = nil
            for second: TimeInterval in [701, 721] {
                let quiet = try XCTUnwrap(tracker.reconcile(
                    processes: [process], events: [], now: base.addingTimeInterval(second)
                ).sessions.first)
                XCTAssertEqual(quiet.state, .idleInferred)
                XCTAssertNil(quiet.waitingSince)
                XCTAssertNil(quiet.attention)
            }
        }
    }

    /// A scan can fail to see a process two ways, and an event that arrives in
    /// that window is kept for both: the scan could not name the process it
    /// found, or it found no process at all.
    ///
    /// The two are not answered alike. A process that could not be named is
    /// still here, so its word waits for the name to come back. A process that
    /// is not there has nothing left to wait for, and an end among its kept
    /// events is read on the spot — that is the whole of the second or two
    /// between an agent's `SessionEnd` and its exit.
    func testAHookDuringAScanThatCouldNotSeeItsProcessIsNotLost() throws {
        for signatureFailure in [false, true] {
            for nextEvent in ["UserPromptSubmit", "SessionEnd"] {
                let signature = MutableSessionSignatureProvider(signature: ExecutableSignature(
                    identifier: "codex", teamIdentifier: "2DC432GLL2"
                ))
                let tracker = SessionTracker(
                    recognizer: AgentRecognizer(
                        pathResolver: SessionPathResolver(), signatureProvider: signature,
                        argumentClassifier: NoEphemeralArgumentClassifier()
                    ), monitoredUID: 501
                )
                let base = Date(timeIntervalSince1970: 1_777_000_400)
                let process = agentSnapshot(cpuPercent: MachineCPUShare(percent: 0))
                _ = tracker.reconcile(
                    processes: [process],
                    events: [hookEvent(name: "Stop", sessionID: "s", timestamp: base)], now: base
                )
                signature.fail = signatureFailure
                XCTAssertTrue(tracker.acceptHookEvent(hookEvent(
                    name: nextEvent, sessionID: "s", timestamp: base.addingTimeInterval(30)
                )))
                let missed = tracker.reconcile(
                    processes: signatureFailure ? [process] : [],
                    events: [], now: base.addingTimeInterval(31)
                )
                signature.fail = false
                let recovered = tracker.reconcile(
                    processes: [process], events: [], now: base.addingTimeInterval(32)
                )
                if nextEvent == "SessionEnd", signatureFailure {
                    XCTAssertTrue(recovered.sessions.isEmpty)
                    XCTAssertEqual(recovered.ended.first?.state, .ended)
                } else if nextEvent == "SessionEnd" {
                    XCTAssertEqual(missed.ended.first?.state, .ended)
                    XCTAssertEqual(missed.ended.first?.stateSource, .hook)
                    XCTAssertTrue(missed.sessions.isEmpty)
                    XCTAssertTrue(recovered.ended.isEmpty, "a session ends once")
                    XCTAssertTrue(
                        recovered.sessions.isEmpty,
                        "a process handed back by the next scan does not reopen the row it ended"
                    )
                } else {
                    let session = try XCTUnwrap(recovered.sessions.first)
                    XCTAssertEqual(session.state, .working)
                    XCTAssertNil(session.waitingSince)
                    XCTAssertNil(session.attention)
                }
            }
        }
    }

    /// The helper takes the moment of a cycle before it scans the processes,
    /// and the scan runs off the daemon, so a hook comes in meanwhile stamped
    /// after that moment. It waits for the next cycle instead of being thrown
    /// away by this one.
    func testAHookStampedAfterTheCycleWaitsForTheNext() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let process = agentSnapshot(cpuPercent: MachineCPUShare(percent: 0))
        _ = tracker.reconcile(
            processes: [process],
            events: [hookEvent(name: "Stop", sessionID: "s", timestamp: base)], now: base
        )
        let later = base.addingTimeInterval(6)
        XCTAssertTrue(tracker.acceptHookEvent(hookEvent(
            name: "UserPromptSubmit", sessionID: "s", timestamp: later
        )))

        let cycle = tracker.reconcile(
            processes: [process], events: [], now: base.addingTimeInterval(5)
        )
        XCTAssertEqual(cycle.sessions.first?.lastHookEventAt, base)
        let next = tracker.reconcile(
            processes: [process], events: [], now: base.addingTimeInterval(10)
        )
        XCTAssertEqual(next.sessions.first?.lastHookEventAt, later)
    }

    /// A stamp minutes ahead of the cycle is a clock that is wrong, not a
    /// hook that came in during the scan: it is not held until it comes true.
    func testAHookStampedFarAheadOfTheCycleIsNotHeld() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let process = agentSnapshot(cpuPercent: MachineCPUShare(percent: 0))
        _ = tracker.reconcile(
            processes: [process],
            events: [hookEvent(name: "Stop", sessionID: "s", timestamp: base)], now: base
        )
        let wrong = base.addingTimeInterval(5 + SessionTracker.laterHookPatience + 60)
        XCTAssertTrue(tracker.acceptHookEvent(hookEvent(
            name: "UserPromptSubmit", sessionID: "s", timestamp: wrong
        )))

        _ = tracker.reconcile(
            processes: [process], events: [], now: base.addingTimeInterval(5)
        )
        let later = tracker.reconcile(
            processes: [process], events: [], now: wrong.addingTimeInterval(1)
        )
        XCTAssertEqual(later.sessions.first?.lastHookEventAt, base)
    }

    func testDeferredHooksCannotFollowAReusedPID() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot(cpuPercent: MachineCPUShare(percent: 0))],
            events: [hookEvent(name: "Stop", sessionID: "old-session", timestamp: base)], now: base
        )
        XCTAssertTrue(tracker.acceptHookEvent(hookEvent(
            name: "UserPromptSubmit", sessionID: "old-session", timestamp: base.addingTimeInterval(30)
        )))
        _ = tracker.reconcile(processes: [], events: [], now: base.addingTimeInterval(31))
        let replacement = agentSnapshot(startTime: 101, cpuPercent: MachineCPUShare(percent: 0))
        for second: TimeInterval in [32, 33] {
            let delta = tracker.reconcile(
                processes: [replacement], events: [], now: base.addingTimeInterval(second)
            )
            let session = try XCTUnwrap(delta.sessions.first)
            XCTAssertEqual(delta.sessions.count, 1)
            XCTAssertEqual(session.rootIdentity, replacement.identity)
            XCTAssertEqual(session.state, .idleInferred)
            XCTAssertEqual(session.stateSource, .process)
            XCTAssertNil(session.agentSessionID)
        }
    }

    func testWorkingStateStillExpiresWithoutNewEvidence() throws {
        let tracker = makeTracker(reportedStateFreshness: 600)
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let event = hookEvent(
            name: "PreToolUse",
            sessionID: "hook-session",
            timestamp: now
        )
        _ = tracker.reconcile(processes: [agentSnapshot()], events: [event], now: now)

        let stillFresh = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: now.addingTimeInterval(599)
        )
        let expired = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: now.addingTimeInterval(601)
        )

        let freshSession = try XCTUnwrap(stillFresh.sessions.first)
        XCTAssertEqual(freshSession.agentSessionID, "hook-session")
        XCTAssertEqual(freshSession.state, .working)
        XCTAssertEqual(freshSession.stateSource, .hook)
        let expiredSession = try XCTUnwrap(expired.sessions.first)
        XCTAssertEqual(expiredSession.agentSessionID, "hook-session")
        XCTAssertEqual(expiredSession.state, .activeInferred)
        XCTAssertEqual(expiredSession.stateSource, .process)
    }

    func testRejectsEventOlderThanLastAcceptedHookTransition() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "Stop", sessionID: "session-a", timestamp: now)],
            now: now
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "PermissionRequest",
                sessionID: "session-a",
                timestamp: now.addingTimeInterval(-1)
            )],
            now: now.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.agentSessionID, "session-a")
        XCTAssertEqual(session.state, .waitingInput)
        XCTAssertEqual(session.stateSource, .hook)
    }

    func testRejectsHookEventOlderThanRootStartTime() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let rootStart = UInt64(now.timeIntervalSince1970 * 1_000_000)

        let delta = tracker.reconcile(
            processes: [agentSnapshot(startTime: rootStart)],
            events: [hookEvent(
                name: "SessionStart",
                sessionID: "delayed-session",
                timestamp: now.addingTimeInterval(-1)
            )],
            now: now
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNotEqual(session.id, "delayed-session")
        XCTAssertEqual(session.state, .activeInferred)
        XCTAssertEqual(session.stateSource, .process)
    }

    func testReplacementRootDoesNotInheritDelayedEventFromReusedPID() throws {
        let tracker = makeTracker()
        let oldStart = Date(timeIntervalSince1970: 1_777_000_300)
        let replacementStart = Date(timeIntervalSince1970: 1_777_000_500)
        let oldProcess = agentSnapshot(
            startTime: UInt64(oldStart.timeIntervalSince1970 * 1_000_000)
        )
        let replacement = agentSnapshot(
            startTime: UInt64(replacementStart.timeIntervalSince1970 * 1_000_000)
        )
        _ = tracker.reconcile(
            processes: [oldProcess],
            events: [hookEvent(
                name: "SessionStart",
                sessionID: "old-session",
                timestamp: oldStart.addingTimeInterval(1)
            )],
            now: oldStart.addingTimeInterval(1)
        )

        let delta = tracker.reconcile(
            processes: [replacement],
            events: [hookEvent(
                name: "Stop",
                sessionID: "old-session",
                timestamp: replacementStart.addingTimeInterval(-1)
            )],
            now: replacementStart
        )

        let replacementSession = try XCTUnwrap(
            delta.sessions.first { $0.rootIdentity == replacement.identity }
        )
        XCTAssertNotEqual(replacementSession.id, "old-session")
        XCTAssertEqual(replacementSession.state, .activeInferred)
        XCTAssertEqual(replacementSession.stateSource, .process)
    }

    func testConflictingSessionIDCannotTakeOverWithoutNewSessionTransition() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "PermissionRequest",
                sessionID: "session-a",
                timestamp: now
            )],
            now: now
        )
        let validSameSession = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "Stop",
                sessionID: "session-a",
                timestamp: now.addingTimeInterval(1)
            )],
            now: now.addingTimeInterval(1)
        )
        let rejectedConflict = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "PermissionRequest",
                sessionID: "session-b",
                timestamp: now.addingTimeInterval(2)
            )],
            now: now.addingTimeInterval(2)
        )
        let acceptedNewSession = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "SessionStart",
                sessionID: "session-b",
                timestamp: now.addingTimeInterval(3)
            )],
            now: now.addingTimeInterval(3)
        )

        XCTAssertEqual(validSameSession.sessions.first?.state, .waitingInput)
        XCTAssertEqual(rejectedConflict.sessions.first?.agentSessionID, "session-a")
        XCTAssertEqual(rejectedConflict.sessions.first?.state, .waitingInput)
        XCTAssertEqual(acceptedNewSession.sessions.first?.agentSessionID, "session-b")
        XCTAssertEqual(
            acceptedNewSession.sessions.first?.state,
            .waitingInput,
            "a session that has just begun is the owner's move"
        )
        XCTAssertEqual(acceptedNewSession.sessions.first?.stateSource, .hook)
        // The same row, told a new name for itself: nothing opened and nothing
        // closed, because the row answers for the process and the process did
        // not change.
        XCTAssertTrue(acceptedNewSession.started.isEmpty)
        XCTAssertEqual(acceptedNewSession.updated.map(\.agentSessionID), ["session-b"])
    }

    func testRootDisappearanceDoesNotRepeatExplicitHookEnd() {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        _ = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(name: "SessionStart", sessionID: "session-a", timestamp: now)],
            now: now
        )
        let explicitEnd = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "SessionEnd",
                sessionID: "session-a",
                timestamp: now.addingTimeInterval(1)
            )],
            now: now.addingTimeInterval(1)
        )

        let firstMiss = tracker.reconcile(
            processes: [], events: [], now: now.addingTimeInterval(2)
        )
        let secondMiss = tracker.reconcile(
            processes: [], events: [], now: now.addingTimeInterval(3)
        )

        XCTAssertEqual(explicitEnd.ended.map(\.agentSessionID), ["session-a"])
        XCTAssertTrue(firstMiss.ended.isEmpty)
        XCTAssertTrue(secondMiss.ended.isEmpty)
        XCTAssertTrue(secondMiss.sessions.isEmpty)
    }

    func testAmbiguousHookDoesNotBindMultipleProcessesInSameDirectory() {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let event = HookEvent(
            vendor: .codex,
            event: "SessionStart",
            sessionID: "ambiguous-hook-session",
            cwdBasename: "project",
            timestamp: now
        )

        let delta = tracker.reconcile(
            processes: [
                agentSnapshot(pid: 42, startTime: 100),
                agentSnapshot(pid: 43, startTime: 101),
            ],
            events: [event],
            now: now
        )

        XCTAssertEqual(delta.sessions.count, 2)
        XCTAssertEqual(Set(delta.sessions.map(\.stateSource)), [.process])
        XCTAssertFalse(delta.sessions.contains { $0.id == "ambiguous-hook-session" })
    }

    func testHardRecognitionFailureRetainsExistingSessionAndSurfacesDiagnostic() throws {
        let signatureProvider = MutableSessionSignatureProvider(signature: ExecutableSignature(
            identifier: "codex",
            teamIdentifier: "2DC432GLL2"
        ))
        let recognizer = AgentRecognizer(
            pathResolver: SessionPathResolver(),
            signatureProvider: signatureProvider,
            argumentClassifier: NoEphemeralArgumentClassifier()
        )
        let tracker = SessionTracker(recognizer: recognizer, monitoredUID: 501)
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let first = tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: now
        )
        signatureProvider.fail = true

        let failed = tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: now.addingTimeInterval(1)
        )
        let failedAgain = tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: now.addingTimeInterval(2)
        )

        XCTAssertEqual(failed.sessions, first.sessions)
        XCTAssertTrue(failed.started.isEmpty)
        XCTAssertTrue(failed.updated.isEmpty)
        XCTAssertTrue(failed.ended.isEmpty)
        XCTAssertEqual(failed.diagnostics.count, 1)
        XCTAssertEqual(failed.diagnostics[0].identity, agentSnapshot().identity)
        XCTAssertEqual(failed.diagnostics[0].operation, .signatureInspection)
        XCTAssertTrue(failed.diagnostics[0].message.localizedCaseInsensitiveContains("signature"))
        XCTAssertEqual(failedAgain.sessions, first.sessions)
        XCTAssertTrue(failedAgain.ended.isEmpty)
    }

    func testHardRecognitionFailurePreservesWaitingButExpiresWork() throws {
        for (eventName, expected) in [
            ("PreToolUse", AgentSessionState.activeInferred),
            ("Stop", .waitingInput),
            ("PermissionRequest", .waitingPermission),
        ] {
            let signatureProvider = MutableSessionSignatureProvider(signature: ExecutableSignature(
                identifier: "codex",
                teamIdentifier: "2DC432GLL2"
            ))
            let tracker = SessionTracker(
                recognizer: AgentRecognizer(
                    pathResolver: SessionPathResolver(),
                    signatureProvider: signatureProvider,
                    argumentClassifier: NoEphemeralArgumentClassifier()
                ),
                monitoredUID: 501,
                reportedStateFreshness: 600
            )
            let now = Date(timeIntervalSince1970: 1_777_000_400)
            _ = tracker.reconcile(
                processes: [agentSnapshot()],
                events: [hookEvent(
                    name: eventName,
                    sessionID: "session-a",
                    timestamp: now
                )],
                now: now
            )
            signatureProvider.fail = true

            let expired = tracker.reconcile(
                processes: [agentSnapshot()],
                events: [],
                now: now.addingTimeInterval(601)
            )

            let session = try XCTUnwrap(expired.sessions.first)
            XCTAssertEqual(session.agentSessionID, "session-a")
            XCTAssertEqual(session.state, expected)
            XCTAssertEqual(session.stateSource, expected == .activeInferred ? .process : .hook)
            XCTAssertEqual(expired.diagnostics.count, 1)
            XCTAssertTrue(expired.ended.isEmpty)
        }
    }

    /// One missing scan is not an ended session: a process the scan happened to
    /// miss would otherwise drop the sleep count for a cycle and let the Mac
    /// sleep under a working agent. Two are.
    func testTwoMissingScansAreNeededBeforeASessionLeavesTheCount() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let discovered = tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: now
        )
        let firstMiss = tracker.reconcile(
            processes: [], events: [], now: now.addingTimeInterval(5)
        )
        let secondMiss = tracker.reconcile(
            processes: [], events: [], now: now.addingTimeInterval(10)
        )

        XCTAssertEqual(discovered.sessions.count, 1)
        XCTAssertTrue(firstMiss.ended.isEmpty)
        XCTAssertEqual(firstMiss.sessions.count, 1)
        XCTAssertEqual(secondMiss.ended.count, 1)
        XCTAssertTrue(secondMiss.sessions.isEmpty)
    }

    /// Claude Code updates itself and deletes the version directory the running
    /// session is executing from. The provider keeps such a process and drops its
    /// path; recognition then fails, and the session used to end while the agent
    /// was still working — taking sleep protection with it.
    func testALiveSessionSurvivesTheDeletionOfItsOwnExecutable() {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let identity = ProcessIdentity(pid: 4_242, startTime: 100, uid: 501)
        let running = agentProcess(
            identity: identity,
            path: "/Users/example/.local/share/claude/versions/2.1.237"
        )
        let afterSelfUpdate = agentProcess(identity: identity, path: nil)

        let first = tracker.reconcile(processes: [running], events: [], now: now)
        let second = tracker.reconcile(
            processes: [afterSelfUpdate],
            events: [],
            now: now.addingTimeInterval(5)
        )
        let third = tracker.reconcile(
            processes: [afterSelfUpdate],
            events: [],
            now: now.addingTimeInterval(10)
        )

        XCTAssertEqual(first.started.map(\.rootIdentity), [identity])
        XCTAssertTrue(second.ended.isEmpty)
        XCTAssertTrue(third.ended.isEmpty, "a session ends when its process ends, not when its file does")
        XCTAssertEqual(third.sessions.map(\.rootIdentity), [identity])
        XCTAssertEqual(third.sessions.first?.vendor, .claude)
        XCTAssertEqual(third.sessions.first?.lastSeenAt, now.addingTimeInterval(10))
    }

    func testAProcessNeverRecognisedIsNotAdoptedForHavingNoPath() {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let stranger = agentProcess(
            identity: ProcessIdentity(pid: 5_353, startTime: 200, uid: 501),
            path: nil
        )

        let delta = tracker.reconcile(processes: [stranger], events: [], now: now)

        XCTAssertTrue(delta.sessions.isEmpty, "a name is not proof of anything")
        XCTAssertTrue(delta.started.isEmpty)
    }

    private func agentProcess(identity: ProcessIdentity, path: String?) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: identity,
            parentPID: 1,
            resolvedExecutablePath: path,
            cwd: "/Users/example/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 4_096,
            basename: "claude"
        )
    }

    /// Everything the owner does to a row is pinned to its identifier — he mutes
    /// it, he marks it seen, and the helper returns it to his watch when it
    /// leaves the wait he silenced. All of that compares identifiers across two
    /// snapshots, so an identifier that changes under a live session aims every
    /// one of them at a name the session has just stopped wearing. It answers for
    /// the process now, for as long as the process lives; the name the agent
    /// gives itself rides beside it, which is what hooks and history need it for.
    func testTheIdentifierOutlivesTheHookThatBinds() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let before = try XCTUnwrap(
            tracker.reconcile(processes: [agentSnapshot()], events: [], now: now)
                .sessions.first
        )
        XCTAssertNil(before.agentSessionID, "nothing has said what the agent calls itself")

        let after = try XCTUnwrap(
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: now)],
                now: now.addingTimeInterval(1)
            ).sessions.first
        )

        XCTAssertEqual(after.id, before.id, "the row is the same row")
        XCTAssertEqual(after.agentSessionID, "hook-session")
    }

    /// And a hook that says the session ended does not rename it either. The
    /// identifier used to fall back to the process at that moment, which is a
    /// second rename of a row still on the screen.
    func testTheIdentifierOutlivesAHookThatSaysItEnded() throws {
        let tracker = makeTracker()
        let now = Date(timeIntervalSince1970: 1_777_000_400)

        let bound = try XCTUnwrap(
            tracker.reconcile(
                processes: [agentSnapshot()],
                events: [hookEvent(name: "PreToolUse", sessionID: "hook-session", timestamp: now)],
                now: now
            ).sessions.first
        )

        let ended = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [hookEvent(
                name: "SessionEnd",
                sessionID: "hook-session",
                timestamp: now.addingTimeInterval(1)
            )],
            now: now.addingTimeInterval(2)
        )

        let row = try XCTUnwrap((ended.sessions + ended.ended).first)
        XCTAssertEqual(row.id, bound.id, "the row is the same row")
    }

    /// Only codex's request for permission is held the ten seconds: codex
    /// runs its `PermissionRequest` hooks before its automatic reviewer, which
    /// approves most of them in seconds with nobody asked (2026-12-03). Its
    /// stop is shown at once, as every wait of Claude Code's is
    /// (`testAClaudeWaitIsShownAtOnce`).
    func testOnlyACodexPermissionRequestWaitsTheConfirmationDelay() throws {
        let delay = SessionTracker.waitingConfirmationDelay
        for eventName in ["Stop", "PermissionRequest"] {
            let tracker = makeTracker()
            let base = Date(timeIntervalSince1970: 1_777_000_400)
            func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
                let now = base.addingTimeInterval(second)
                return try XCTUnwrap(tracker.reconcile(
                    processes: [agentSnapshot()],
                    events: name.map { [hookEvent(name: $0, sessionID: "s", timestamp: now)] } ?? [],
                    now: now
                ).sessions.first)
            }
            _ = try tick(0, "PreToolUse")
            let pending = try tick(1, eventName)
            if eventName == "Stop" {
                // The guard's second only (`testAFreshStopWaitsForTheGuardsWord`).
                XCTAssertEqual(pending.state, .working)
                let stopped = try tick(1 + SessionTracker.sentBackPairing)
                XCTAssertEqual(stopped.state, .waitingInput)
                XCTAssertEqual(stopped.waitingSince, base.addingTimeInterval(1))
                XCTAssertNil(stopped.workingSince)
                XCTAssertEqual(stopped.attention, .unseen)
                continue
            }
            XCTAssertEqual(pending.state, .working)
            XCTAssertEqual(pending.workingSince, base)
            XCTAssertNil(pending.waitingSince)
            XCTAssertNil(pending.attention)
            XCTAssertEqual(try tick(1 + delay / 2).state, .working)
            XCTAssertEqual(try tick(1 + delay * 0.75, eventName).state, .working)
            XCTAssertEqual(try tick(1 + delay - 0.001).state, .working)
            let confirmed = try tick(1 + delay)
            XCTAssertEqual(confirmed.state, .waitingPermission)
            XCTAssertEqual(confirmed.waitingSince, base.addingTimeInterval(1))
            XCTAssertNil(confirmed.workingSince)
            XCTAssertEqual(confirmed.attention, .unseen)
        }
    }

    /// Claude Code asks its `PermissionRequest` hooks only before a dialog
    /// the owner answers, and its stop is the turn's end: neither waits the
    /// ten seconds — the owner's word of 2026-12-03, «убери везде, кроме
    /// разрешений codex». A request is shown at once, a stop after the
    /// guard's second (`testAFreshStopWaitsForTheGuardsWord`).
    func testAClaudeWaitIsShownAtOnce() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        for eventName in ["Stop", "PermissionRequest"] {
            let tracker = makeTracker()
            func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
                try XCTUnwrap(tracker.reconcile(
                    processes: [claudeSnapshot(pid: 50)],
                    events: name.map { [HookEvent(
                        vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                        timestamp: base.addingTimeInterval(second)
                    )] } ?? [],
                    now: base.addingTimeInterval(second)
                ).sessions.first)
            }
            XCTAssertEqual(try tick(0, "PreToolUse").state, .working)
            var waiting = try tick(1, eventName)
            if eventName == "Stop" {
                XCTAssertEqual(waiting.state, .working)
                waiting = try tick(1 + SessionTracker.sentBackPairing)
            }
            XCTAssertEqual(waiting.state, eventName == "Stop" ? .waitingInput : .waitingPermission, eventName)
            XCTAssertEqual(waiting.waitingSince, base.addingTimeInterval(1), eventName)
            XCTAssertNil(waiting.workingSince, eventName)
        }
    }

    /// A turn an API error ended — «Connection lost mid-response», a limit —
    /// is a turn's end as `Stop` is, and Claude Code says `StopFailure` in
    /// its place: the row waits for the owner at once, with the kind of the
    /// error beside it until the session works again. A subagent coming back
    /// is bookkeeping and leaves the kind; the owner's next message takes it.
    /// The owner's task 130 of 2026-12-05.
    func testATurnAnAPIErrorEndedWaitsAtOnceWithItsKind() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(
            _ second: TimeInterval, _ name: String? = nil, failure: String? = nil, subagent: String? = nil
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: name.map { [HookEvent(
                    vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                    timestamp: base.addingTimeInterval(second), subagentID: subagent, failure: failure
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        XCTAssertEqual(try tick(0, "PreToolUse").state, .working)
        XCTAssertNil(try tick(0.5).turnFailure)

        let failed = try tick(1, "StopFailure", failure: "server_error")
        XCTAssertEqual(failed.state, .waitingInput, "no guard stands on it, so nothing holds the wait")
        XCTAssertEqual(failed.waitingSince, base.addingTimeInterval(1))
        XCTAssertEqual(failed.attention, .unseen)
        XCTAssertEqual(failed.turnFailure, "server_error")
        XCTAssertEqual(try tick(30).turnFailure, "server_error", "the kind stays while the row waits")

        let stray = try tick(31, "SubagentStop", subagent: "a")
        XCTAssertEqual(stray.state, .waitingInput)
        XCTAssertEqual(stray.turnFailure, "server_error", "a subagent coming back is bookkeeping")

        let again = try tick(40, "UserPromptSubmit")
        XCTAssertEqual(again.state, .working)
        XCTAssertNil(again.turnFailure)

        // A failure with subagents out is the agent waiting on them, as a stop is.
        XCTAssertEqual(try tick(41, "SubagentStart", subagent: "b").state, .runningSubagents)
        let aside = try tick(42, "StopFailure", failure: "rate_limit")
        XCTAssertEqual(aside.state, .runningSubagents)
        XCTAssertNil(aside.turnFailure, "nothing here waits for the owner")
        let back = try tick(43, "SubagentStop", subagent: "b")
        XCTAssertEqual(back.state, .working)
        XCTAssertNil(back.turnFailure)
    }

    /// The codex review of task 130 (2026-12-06): a subagent's API error is
    /// the subagent's, and work the file alone told takes the kind off, so
    /// the next wait it tells is no failure's.
    func testAFailureIsTheMainAgentsAndWorkTakesItOff() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        func tick(
            _ second: TimeInterval, _ name: String? = nil, failure: String? = nil, subagent: String? = nil
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: name.map { [HookEvent(
                    vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                    timestamp: base.addingTimeInterval(second), subagentID: subagent, failure: failure
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        XCTAssertEqual(try tick(0, "UserPromptSubmit").state, .working)
        let child = try tick(1, "StopFailure", failure: "rate_limit", subagent: "a1")
        XCTAssertEqual(child.state, .working, "the main agent goes on")
        XCTAssertNil(child.turnFailure)
        XCTAssertNil(try tick(2, "Stop").turnFailure, "nor does the kind come back at the turn's end")

        _ = try tick(10, "UserPromptSubmit")
        XCTAssertEqual(try tick(12, "StopFailure", failure: "rate_limit").turnFailure, "rate_limit")
        reader.metadata = AgentSessionMetadata(
            name: nil, reportedState: .working, stateReportedAt: base.addingTimeInterval(30)
        )
        XCTAssertEqual(try tick(30).state, .working)
        reader.metadata = AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: base.addingTimeInterval(35)
        )
        let next = try tick(35)
        XCTAssertTrue(next.state.isWaitingForOwner)
        XCTAssertNil(next.turnFailure, "a turn the hooks did not see ended as the file said")
    }

    /// The question of permission the row waits on stands on it, tool and
    /// line, while it waits for permission by the hooks' word: bookkeeping
    /// keeps it, a new question replaces it, any other word takes it. The
    /// owner's task 195.
    func testAQuestionOfPermissionStandsOnTheRowWhileItWaitsOnIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(
            _ second: TimeInterval, _ name: String? = nil, tool: String? = nil, what: String? = nil,
            subagent: String? = nil
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: name.map { [HookEvent(
                    vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                    timestamp: base.addingTimeInterval(second), subagentID: subagent,
                    askedTool: tool, askedWhat: what
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        XCTAssertNil(try tick(0, "PreToolUse").permissionAsk)

        let asked = try tick(1, "PermissionRequest", tool: "Bash", what: "git push")
        XCTAssertEqual(asked.state, .waitingPermission)
        XCTAssertEqual(asked.permissionAsk, PermissionAsk(tool: "Bash", what: "git push", at: base.addingTimeInterval(1)))
        XCTAssertEqual(try tick(30).permissionAsk?.what, "git push", "it stays while the row waits")
        XCTAssertEqual(
            try tick(31, "SubagentStop", subagent: "a").permissionAsk?.what, "git push", "bookkeeping keeps it"
        )

        let next = try tick(32, "PermissionRequest", tool: "Edit", what: "lib/a.dart")
        XCTAssertEqual(next.permissionAsk, PermissionAsk(tool: "Edit", what: "lib/a.dart", at: base.addingTimeInterval(32)))
        let bare = try tick(33, "PermissionRequest")
        XCTAssertEqual(bare.state, .waitingPermission)
        XCTAssertNil(bare.permissionAsk, "a question the bridge could not name is not the one before")

        XCTAssertNotNil(try tick(34, "PermissionRequest", tool: "Bash").permissionAsk)
        let allowed = try tick(35, "PostToolUse")
        XCTAssertEqual(allowed.state, .working)
        XCTAssertNil(allowed.permissionAsk)

        for (second, end) in [(40.0, "Interrupt"), (50.0, "Stop"), (60.0, "UserPromptSubmit")] {
            XCTAssertNotNil(try tick(second, "PermissionRequest", tool: "Bash").permissionAsk, end)
            let ended = try tick(second + 1, end)
            XCTAssertNil(ended.permissionAsk, end)
            // Nor does it come back at the next wait for permission.
            XCTAssertNil(try tick(second + 2).permissionAsk, end)
        }
    }

    /// The question leaves the row as the wait does: Esc on it, which only
    /// the agent's file tells, and codex's question while it is held its ten
    /// seconds — its automatic reviewer answers most of them.
    func testAQuestionOfPermissionGoesWithTheWaitTheFileEndsAndWaitsCodexsTenSeconds() throws {
        let reader = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: reader)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ name: String? = nil, tool: String? = nil) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: name.map { [HookEvent(
                    vendor: .codex, event: $0, sessionID: "s", cwdBasename: "project",
                    timestamp: base.addingTimeInterval(second), askedTool: tool, askedWhat: tool.map { _ in "ls" }
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        XCTAssertEqual(try tick(0, "UserPromptSubmit").state, .working)
        let held = try tick(1, "PermissionRequest", tool: "Bash")
        XCTAssertEqual(held.state, .working, "held for codex's reviewer")
        XCTAssertNil(held.permissionAsk)
        let shown = try tick(1 + SessionTracker.waitingConfirmationDelay)
        XCTAssertEqual(shown.state, .waitingPermission)
        XCTAssertEqual(shown.permissionAsk, PermissionAsk(tool: "Bash", what: "ls", at: base.addingTimeInterval(1)))

        reader.metadata = AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: base.addingTimeInterval(20)
        )
        let left = try tick(21)
        XCTAssertEqual(left.state, .waitingInput)
        XCTAssertEqual(left.stateSource, .agentFile)
        XCTAssertNil(left.permissionAsk, "Esc took the question with the wait")
    }

    /// Claude Code's own `Interrupt` (2.1.337): a turn the owner cut short,
    /// with no `Stop` after it, waits for him at once, as Codex's does.
    func testAClaudeInterruptWaitsAtOnce() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ name: String? = nil) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: name.map { [HookEvent(
                    vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                    timestamp: base.addingTimeInterval(second)
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        XCTAssertEqual(try tick(0, "PreToolUse").state, .working)
        let cut = try tick(1, "Interrupt")
        XCTAssertEqual(cut.state, .waitingInput)
        XCTAssertEqual(cut.waitingSince, base.addingTimeInterval(1))
        XCTAssertNil(cut.turnFailure)
    }

    /// Who cut the turn, as Claude Code's `Interrupt` says it (2.1.335, the
    /// owner's task 189): a cut of Claude Code's own — a refused
    /// permission, anything else of its — waits as a turn an API error
    /// ended does, its kind beside the wait until the session works again;
    /// another session's stop is said beside it too. The owner's, one by a
    /// word this build does not know, and one that names nobody wait as
    /// they did.
    func testAClaudeInterruptSaysWhoCutTheTurn() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(
            _ second: TimeInterval, _ name: String? = nil, source: String? = nil, reason: String? = nil,
            subagent: String? = nil
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: name.map { [HookEvent(
                    vendor: .claude, event: $0, sessionID: "s", cwdBasename: "monorepo",
                    timestamp: base.addingTimeInterval(second), stopReason: reason, subagentID: subagent,
                    interruptSource: source
                )] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        let cases: [(source: String?, reason: String?, kind: String?)] = [
            ("system", "permission_denied", "interrupt.permission_denied"),
            ("system", "other", "interrupt.other"),
            ("system", "a_reason_of_tomorrow", "interrupt.other"),
            ("system", nil, "interrupt.other"),
            ("session", "stop", "interrupt.session"),
            ("user", "stop", nil),
            ("user", "rewind", nil),
            ("user", "permission_denied", nil),
            ("a_source_of_tomorrow", "stop", nil),
            (nil, nil, nil),
        ]
        for (index, (source, reason, kind)) in cases.enumerated() {
            let at = Double(index) * 100
            let label = "\(source ?? "-") \(reason ?? "-")"
            XCTAssertEqual(try tick(at, "UserPromptSubmit").state, .working, label)
            let cut = try tick(at + 1, "Interrupt", source: source, reason: reason)
            XCTAssertEqual(cut.state, .waitingInput, label)
            XCTAssertEqual(cut.waitingSince, base.addingTimeInterval(at + 1), label)
            XCTAssertEqual(cut.turnFailure, kind, label)
            XCTAssertEqual(try tick(at + 30).turnFailure, kind, "\(label): the kind stays while the row waits")
            XCTAssertEqual(
                try tick(at + 31, "SubagentStop", subagent: "a").turnFailure, kind,
                "\(label): a subagent coming back is bookkeeping"
            )
            XCTAssertNil(try tick(at + 40, "PreToolUse").turnFailure, "\(label): work takes it off")
        }
    }

    /// A turn the bridge's guard sends back is not the owner's to answer:
    /// the guard says so (`HookEvent.stopSentBack`) beside the `Stop` the
    /// agent's event sender says regardless, and either may be stamped
    /// first. One word answers one stop: the stop of the turn rewritten,
    /// however soon it comes, is the owner's again. The owner's word of
    /// 2026-12-03: «почини возврат хода сторожем».
    func testATurnTheGuardSentBackStaysAtWork() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        for guardFirst in [false, true] {
            let tracker = makeTracker()
            func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)]) throws -> TrackedAgentSession {
                try XCTUnwrap(tracker.reconcile(
                    processes: [agentSnapshot()],
                    events: events.map {
                        hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1))
                    },
                    now: base.addingTimeInterval(second)
                ).sessions.first)
            }
            let case_ = guardFirst ? "the guard first" : "the stop first"
            XCTAssertEqual(try tick(1, [("UserPromptSubmit", 0)]).state, .working)
            let stop = 3.0
            let sentBack = guardFirst ? stop - 0.05 : stop + 0.05
            let rewritten = try tick(3.5, [("Stop", stop), (HookEvent.stopSentBack, sentBack)])
            XCTAssertEqual(rewritten.state, .working, case_)
            XCTAssertNil(rewritten.waitingSince, case_)
            let ended = try tick(5, [("Stop", stop + 0.9)])
            XCTAssertEqual(ended.state, .waitingInput, case_)
            XCTAssertEqual(ended.waitingSince, base.addingTimeInterval(stop + 0.9), case_)
        }
        // A word whose stop comes in the next batch still holds it.
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)]) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: events.map {
                    hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1))
                },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(1, [("UserPromptSubmit", 0)])
        XCTAssertEqual(try tick(3, [(HookEvent.stopSentBack, 2.95)]).state, .working)
        XCTAssertEqual(try tick(4, [("Stop", 3)]).state, .working, "the stop in a later batch")
        XCTAssertEqual(try tick(9, [("Stop", 8)]).state, .waitingInput)
    }

    /// The pair is found whatever stands between its halves: the same
    /// stamp — the wire keeps milliseconds —, a stop taken a batch before the
    /// guard's word that is stamped earlier than it, and the bookkeeping of a
    /// subagent coming back between the two. And a word whose stop never
    /// came keeps no longer than the pairing: the next stop is the owner's.
    /// Found by the codex review of 2026-12-03.
    func testTheGuardsPairIsFoundWhateverStandsBetweenItsHalves() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let g = HookEvent.stopSentBack
        let cases: [(String, [(TimeInterval, [(String, TimeInterval)], AgentSessionState)])] = [
            ("one stamp, the stop first", [
                (5, [("Stop", 3), (g, 3)], .working), (10, [("Stop", 7)], .waitingInput),
            ]),
            ("one stamp, the guard first", [
                (5, [(g, 3), ("Stop", 3)], .working), (10, [("Stop", 7)], .waitingInput),
            ]),
            ("a stop taken, its earlier word a batch later", [
                (5, [("Stop", 3)], .waitingInput), (10, [(g, 2.95)], .working),
                (15, [("Stop", 12)], .waitingInput),
            ]),
            ("a subagent's return between the word and its stop", [
                (5, [(g, 3), ("SubagentStop", 3.03), ("Stop", 3.05)], .working),
                (10, [("Stop", 7)], .waitingInput),
            ]),
            ("a subagent's return between the stop and its word", [
                (5, [("Stop", 3), ("SubagentStop", 3.03), (g, 3.05), ("Stop", 3.9)], .waitingInput),
            ]),
            ("a word whose stop never came", [
                (5, [(g, 3)], .working), (10, [("Stop", 4.5)], .waitingInput),
            ]),
            // Found by the second codex review of 2026-12-03.
            ("a stop with a subagent out, the subagent back before the word", [
                (5, [("SubagentStart", 0.5), ("Stop", 3), ("SubagentStop", 3.03), (g, 3.05), ("Stop", 3.9)],
                 .waitingInput),
            ]),
            ("a word taken, its earlier stop a batch later", [
                (5, [(g, 4.99)], .working), (10, [("Stop", 4.98), ("Stop", 5.75)], .waitingInput),
            ]),
        ]
        for (name, ticks) in cases {
            let tracker = makeTracker()
            _ = try tracker.reconcile(
                processes: [agentSnapshot()],
                events: [hookEvent(name: "UserPromptSubmit", sessionID: "s", timestamp: base)],
                now: base.addingTimeInterval(1)
            )
            for (second, events, expected) in ticks {
                let row = try XCTUnwrap(tracker.reconcile(
                    processes: [agentSnapshot()],
                    events: events.map {
                        hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1))
                    },
                    now: base.addingTimeInterval(second)
                ).sessions.first)
                XCTAssertEqual(row.state, expected, "\(name), at \(second)")
            }
        }
    }

    /// A stop of an agent the guard stands by is shown once a second has
    /// passed since it was said: the guard's word that sends it back comes
    /// within that second, and a cycle that fell between the two must not
    /// show the owner a wait — and ring him — for a turn that goes on. The
    /// stop shown keeps its own moment. Found by the codex review of
    /// 2026-12-03.
    func testAFreshStopWaitsForTheGuardsWord() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        for vendor in [AgentVendor.codex, .claude] {
            for sentBack in [false, true] {
                let tracker = makeTracker()
                func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
                    try XCTUnwrap(tracker.reconcile(
                        processes: [vendor == .codex ? agentSnapshot() : claudeSnapshot(pid: 50)],
                        events: events.map {
                            HookEvent(
                                vendor: vendor, event: $0.0, sessionID: "s",
                                cwdBasename: vendor == .codex ? "project" : "monorepo",
                                timestamp: base.addingTimeInterval($0.1)
                            )
                        },
                        now: base.addingTimeInterval(second)
                    ).sessions.first)
                }
                let name = "\(vendor), sent back: \(sentBack)"
                _ = try tick(1, [("UserPromptSubmit", 0)])
                let fresh = try tick(5, [("Stop", 4.9)])
                XCTAssertEqual(fresh.state, .working, name)
                XCTAssertNil(fresh.attention, name)
                let next = try tick(10, sentBack ? [(HookEvent.stopSentBack, 4.95)] : [])
                XCTAssertEqual(next.state, sentBack ? .working : .waitingInput, name)
                XCTAssertEqual(next.waitingSince, sentBack ? nil : base.addingTimeInterval(4.9), name)
            }
            let tracker = makeTracker()
            _ = try tracker.reconcile(
                processes: [vendor == .codex ? agentSnapshot() : claudeSnapshot(pid: 50)],
                events: [HookEvent(
                    vendor: vendor, event: "UserPromptSubmit", sessionID: "s",
                    cwdBasename: vendor == .codex ? "project" : "monorepo", timestamp: base
                )],
                now: base.addingTimeInterval(1)
            )
            let old = try XCTUnwrap(tracker.reconcile(
                processes: [vendor == .codex ? agentSnapshot() : claudeSnapshot(pid: 50)],
                events: [HookEvent(
                    vendor: vendor, event: "Stop", sessionID: "s",
                    cwdBasename: vendor == .codex ? "project" : "monorepo",
                    timestamp: base.addingTimeInterval(4)
                )],
                now: base.addingTimeInterval(5)
            ).sessions.first)
            XCTAssertEqual(old.state, .waitingInput, "\(vendor): a second old")
        }
    }

    /// The owner answered a wait and the agent asks for a permission within
    /// the same cycle: a new wait, so a codex request waits its ten seconds
    /// as after work, and the episode starts at the request. Found by the
    /// codex review of 2026-12-03.
    func testARequestAfterTheOwnersAnswerIsANewWait() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        for vendor in [AgentVendor.codex, .claude] {
            let tracker = makeTracker()
            func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
                try XCTUnwrap(tracker.reconcile(
                    processes: [vendor == .codex ? agentSnapshot() : claudeSnapshot(pid: 50)],
                    events: events.map {
                        HookEvent(
                            vendor: vendor, event: $0.0, sessionID: "s",
                            cwdBasename: vendor == .codex ? "project" : "monorepo",
                            timestamp: base.addingTimeInterval($0.1)
                        )
                    },
                    now: base.addingTimeInterval(second)
                ).sessions.first)
            }
            _ = try tick(1, [("PreToolUse", 0)])
            XCTAssertEqual(try tick(5, [("Stop", 3)]).state, .waitingInput, "\(vendor)")
            let asked = try tick(10, [("UserPromptSubmit", 7), ("PermissionRequest", 9.8)])
            if vendor == .codex {
                XCTAssertEqual(asked.state, .working)
                XCTAssertNil(asked.waitingSince)
                XCTAssertEqual(try tick(19.7).state, .working)
                let confirmed = try tick(19.8)
                XCTAssertEqual(confirmed.state, .waitingPermission)
                XCTAssertEqual(confirmed.waitingSince, base.addingTimeInterval(9.8))
            } else {
                XCTAssertEqual(asked.state, .waitingPermission)
                XCTAssertEqual(asked.waitingSince, base.addingTimeInterval(9.8))
            }
        }
    }

    /// An interrupt is the owner's, not a stop the guard may send back: it
    /// is shown at once, and a word of the guard stamped before it does not
    /// take it back. Found by the second codex review of 2026-12-03.
    func testAnInterruptIsNoStopForTheGuardToSendBack() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: events.map { hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1)) },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(0, [("UserPromptSubmit", 0)])
        let cut = try tick(5, [("Stop", 4.95), ("Interrupt", 4.99)])
        XCTAssertEqual(cut.state, .waitingInput, "shown at once")
        XCTAssertEqual(cut.waitingSince, base.addingTimeInterval(4.95))
        let late = try tick(10, [(HookEvent.stopSentBack, 4.98)])
        XCTAssertEqual(late.state, .waitingInput)
        XCTAssertEqual(late.waitingSince, base.addingTimeInterval(4.95))
    }

    /// The guard's word for a process a scan missed waits with the rest of
    /// its events, though it bears the very stamp of its stop. Found by the
    /// second codex review of 2026-12-03.
    func testAWordForAMissedProcessKeepsTheStampOfItsStop() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(
            _ second: TimeInterval, _ events: [(String, TimeInterval)] = [], present: Bool = true
        ) -> SessionDelta {
            tracker.reconcile(
                processes: present ? [agentSnapshot()] : [],
                events: events.map { hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1)) },
                now: base.addingTimeInterval(second)
            )
        }
        _ = tick(0, [("UserPromptSubmit", 0)])
        XCTAssertEqual(tick(5, [("Stop", 4.99)]).sessions.first?.state, .working)
        _ = tick(10, [(HookEvent.stopSentBack, 4.99)], present: false)
        let back = try XCTUnwrap(tick(15).sessions.first)
        XCTAssertEqual(back.state, .working)
        XCTAssertNil(back.attention)
    }

    /// The owner came while a stop waited for the guard's word, and the
    /// guard sent it back; the permission the agent asks for next is a wait
    /// he has not been to. Found by the second codex review of 2026-12-03.
    func testAVisitToAStopSentBackIsNoVisitToTheNextWait() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot(tty: "ttys041")],
                events: events.map { hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1)) },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(0, [("UserPromptSubmit", 0)])
        XCTAssertEqual(try tick(5, [("Stop", 4.99)]).state, .working)
        tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(5.5))
        tracker.setOwnerTerminal(nil, at: base.addingTimeInterval(6))
        let asked = try tick(10, [(HookEvent.stopSentBack, 5.01), ("PreToolUse", 7), ("PermissionRequest", 9)])
        XCTAssertEqual(asked.state, .working)
        let confirmed = try tick(20)
        XCTAssertEqual(confirmed.state, .waitingPermission)
        XCTAssertEqual(confirmed.attention, .unseen)
    }

    /// Claude Code's file says the agent asks before its `PermissionRequest`
    /// comes, and a subagent coming back between the two is bookkeeping:
    /// the request is the question the owner has already seen, not a new
    /// one. Found by the second codex review of 2026-12-03.
    func testASubagentsReturnDoesNotMakeTheFilesQuestionANewOne() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let metadata = ScriptedSessionMetadataReader()
        let tracker = makeTracker(metadataReader: metadata)
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50, tty: "ttys041")],
                events: events.map {
                    HookEvent(
                        vendor: .claude, event: $0.0, sessionID: "s", cwdBasename: "monorepo",
                        timestamp: base.addingTimeInterval($0.1)
                    )
                },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(0, [("PreToolUse", 0)])
        metadata.metadata = AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: base.addingTimeInterval(4.99),
            sessionIDs: ["s"], asksForAnAnswer: true
        )
        let file = try tick(5)
        XCTAssertEqual(file.stateSource, .agentFile)
        XCTAssertTrue(tracker.acknowledgeSession(id: file.id))
        let asked = try tick(10, [("SubagentStop", 5.01), ("PermissionRequest", 5.02)])
        XCTAssertEqual(asked.state, .waitingPermission)
        XCTAssertEqual(asked.waitingSince, file.waitingSince)
        XCTAssertEqual(asked.attention, .seen)
    }

    /// Two questions asked one after the other within a cycle are two: the
    /// state's clock starts over with the second, which is how the window
    /// tells a question with no word of the agent's file from the one before
    /// it (`HistoryDrawer`). Found by the second codex review of 2026-12-03.
    func testEachQuestionInARowHasItsOwnClock() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [claudeSnapshot(pid: 50)],
                events: events.map {
                    HookEvent(
                        vendor: .claude, event: $0.0, sessionID: "s", cwdBasename: "monorepo",
                        timestamp: base.addingTimeInterval($0.1)
                    )
                },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(0, [("UserPromptSubmit", 0)])
        let first = try tick(5, [("PreToolUse", 2), ("PermissionRequest", 3)])
        let second = try tick(10, [("PostToolUse", 7), ("PreToolUse", 8), ("PermissionRequest", 9)])
        XCTAssertEqual(first.state, .waitingPermission)
        XCTAssertEqual(first.stateSince, base.addingTimeInterval(3))
        XCTAssertEqual(second.state, .waitingPermission)
        XCTAssertEqual(second.waitingSince, base.addingTimeInterval(9))
        XCTAssertEqual(second.stateSince, base.addingTimeInterval(9))
    }

    /// A wait said before a cycle and delivered after it begins when it was
    /// said, not at the cycle that read it: a codex request waits its ten
    /// seconds from its own moment. Found by the second codex review of
    /// 2026-12-03.
    func testAWaitDeliveredAfterTheCycleBeginsWhenItWasSaid() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = makeTracker()
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: events.map { hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1)) },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        _ = try tick(0, [("UserPromptSubmit", 0)])
        _ = try tick(5)
        let stopped = try tick(10, [("Stop", 4.99)])
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.waitingSince, base.addingTimeInterval(4.99))
        _ = try tick(15)
        let asked = try tick(20, [("UserPromptSubmit", 14.95), ("PermissionRequest", 14.99)])
        XCTAssertEqual(asked.state, .working)
        let confirmed = try tick(25)
        XCTAssertEqual(confirmed.state, .waitingPermission, "ten seconds from the request")
        XCTAssertEqual(confirmed.waitingSince, base.addingTimeInterval(14.99))
    }

    func testWaitingTransitionRestartsAfterWorkInsideOneHookBatch() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval, _ events: [(String, TimeInterval)] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: [agentSnapshot()],
                events: events.map { hookEvent(name: $0.0, sessionID: "s", timestamp: base.addingTimeInterval($0.1)) },
                now: base.addingTimeInterval(second)
            ).sessions.first)
        }
        let delay = SessionTracker.waitingConfirmationDelay
        let again = delay - 2
        _ = try tick(0, [("PreToolUse", 0)])
        _ = try tick(1, [("PermissionRequest", 1)])
        let resumed = try tick(delay - 1, [("PreToolUse", 1 + delay / 2), ("PermissionRequest", again)])
        XCTAssertEqual(resumed.state, .working)
        XCTAssertEqual(resumed.workingSince, base)
        XCTAssertEqual(try tick(1 + delay).state, .working, "the first deadline was cancelled")
        XCTAssertEqual(try tick(again + delay - 0.001).state, .working)
        let confirmed = try tick(again + delay)
        XCTAssertEqual(confirmed.state, .waitingPermission)
        XCTAssertEqual(confirmed.waitingSince, base.addingTimeInterval(again))
        XCTAssertEqual(try tick(again + delay + 1, [("PreToolUse", again + delay + 1)]).state, .working)
    }

    /// The agent's own word that it waits is shown at once, as a stop is.
    func testAWaitFromTheAgentFileIsShownAtOnce() throws {
        let metadata = ScriptedSessionMetadataReader()
        metadata.metadata = AgentSessionMetadata(name: nil, reportedState: .working)
        let tracker = makeTracker(metadataReader: metadata)
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func tick(_ second: TimeInterval) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: [agentSnapshot()], events: [], now: base.addingTimeInterval(second)).sessions.first)
        }
        _ = try tick(0)
        metadata.metadata = AgentSessionMetadata(name: nil, reportedState: .waitingInput)
        XCTAssertEqual(try tick(1).state, .waitingInput)
        metadata.metadata = AgentSessionMetadata(name: nil, reportedState: .working)
        XCTAssertEqual(try tick(5).state, .working)
        metadata.metadata = AgentSessionMetadata(name: nil, reportedState: .waitingInput)
        let waiting = try tick(8)
        XCTAssertEqual(waiting.state, .waitingInput)
        XCTAssertEqual(waiting.stateSource, .agentFile)
        XCTAssertEqual(waiting.waitingSince, base.addingTimeInterval(8))
    }

    // MARK: - The model a session runs

    /// A run that names its model has settled the question, and the row says so:
    /// the word came from the session itself.
    func testASessionThatNamesItsModelIsBelieved() throws {
        let tracker = makeTracker(
            arguments: CountingArgumentReader(models: [42: "claude-haiku-4-5-20251001"]),
            configuredModels: FixedConfiguredModels(models: [.codex: "gpt-5.6-luna"])
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.model, "claude-haiku-4-5-20251001")
        XCTAssertEqual(session.modelSource, .reported)
    }

    /// A run that names none leaves only the vendor's own setting, and the row
    /// says that too — `/model` inside a session changes what it asks and leaves
    /// that file alone, so the two are not the same claim.
    func testASessionThatNamesNoModelFallsBackToTheSetting() throws {
        let tracker = makeTracker(
            arguments: CountingArgumentReader(models: [:]),
            configuredModels: FixedConfiguredModels(models: [.codex: "gpt-5.6-luna"])
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertEqual(session.model, "gpt-5.6-luna")
        XCTAssertEqual(session.modelSource, .configured)
    }

    /// And nothing at all when neither says anything. An empty line about a model
    /// is worse than no line.
    func testASessionWithNothingToSayAboutItsModelSaysNothing() throws {
        let tracker = makeTracker(
            arguments: CountingArgumentReader(models: [:]),
            configuredModels: NoConfiguredModelReader()
        )

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        let session = try XCTUnwrap(delta.sessions.first)
        XCTAssertNil(session.model)
        XCTAssertNil(session.modelSource)
    }

    /// Arguments do not change after a process starts, so they are read once for
    /// a session and carried. The cycle runs every five seconds and a session
    /// lives for hours; reading them again each tick would be a syscall per
    /// session per tick for an answer that cannot have moved.
    func testTheArgumentsOfASessionAreReadOnce() {
        let reader = CountingArgumentReader(models: [42: "claude-haiku-4-5-20251001"])
        let tracker = makeTracker(arguments: reader)
        let start = Date(timeIntervalSince1970: 1_777_000_400)

        for tick in 0..<4 {
            _ = tracker.reconcile(
                processes: [agentSnapshot()],
                events: [],
                now: start.addingTimeInterval(Double(tick) * 5)
            )
        }

        XCTAssertEqual(reader.reads(of: 42), 1)
    }

    // MARK: - A session sent to the background

    /// The owner's machine on 2026-10-11, Claude Code 2.1.296. He had sent
    /// `enarche` to the background: the conversation went on in a process of
    /// its own under the supervisor, and the window he typed into stayed as a
    /// view of it. The window (60) is the session the panel knew; under it the
    /// supervisor (70), which is one for every session of the configuration
    /// directory; under that the terminal the background session runs in (71)
    /// and the session itself (72), started as the path of the version file,
    /// with a command of its own below; and beside them a spare the supervisor
    /// keeps warm, with its terminal (75, 76). `enarche-map` (61) is another
    /// session in the same directory, as it was that day.
    ///
    /// The panel drew three rows where there was one conversation: `enarche`
    /// saying «Работает» since the minute it was parked, the supervisor as its
    /// child under the name of his home directory, and the terminal as the
    /// child of that. The conversation itself was no row at all.
    ///
    /// Everything the background session starts stands in its terminal, as
    /// everything a session in a window does in the window's. `viewers` are
    /// the other viewers of the supervisor on the machine — `claude agents`,
    /// `claude attach` — made with `backgroundProcess`.
    private func backgroundMachine(
        window: Bool = true,
        startsACodex: Bool = false,
        codexHasATerminal: Bool = true,
        versionIsGone: Bool = false,
        viewers: [ProcessSnapshot] = []
    ) -> [ProcessSnapshot] {
        let claude = Self.backgroundClaude
        let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        let enarche = "/Users/example/enarche"
        var processes = [
            backgroundProcess(61, parent: 1, start: 150, path: claude, cwd: enarche, tty: "ttys014"),
            backgroundProcess(70, parent: window ? 60 : 1, start: 300, path: claude, cwd: "/Users/example"),
            backgroundProcess(71, parent: 70, start: 301, path: claude, cwd: enarche),
            backgroundProcess(
                72, parent: 71, start: 302, path: versionIsGone ? nil : claude, cwd: enarche,
                tty: "ttys023"
            ),
            backgroundProcess(73, parent: 72, start: 400, path: "/bin/zsh", cwd: enarche, tty: "ttys023"),
            backgroundProcess(
                74, parent: 73, start: 401, path: "/opt/homebrew/bin/python3", cwd: enarche,
                percent: 30, tty: "ttys023"
            ),
            backgroundProcess(75, parent: 70, start: 301, path: claude, cwd: "/Users/example"),
            backgroundProcess(76, parent: 75, start: 302, path: claude, cwd: "/Users/example", tty: "ttys024"),
        ]
        if window {
            processes.append(backgroundProcess(
                60, parent: 1, start: 100, path: claude, cwd: enarche, tty: "ttys004", leader: 60
            ))
        }
        if startsACodex {
            processes.append(backgroundProcess(
                77, parent: 73, start: 402, path: codex, cwd: enarche + "/review",
                tty: codexHasATerminal ? "ttys023" : nil
            ))
        }
        return processes + viewers
    }

    private static let backgroundClaude = "/Users/example/.local/share/claude/versions/2.1.237"

    private func backgroundProcess(
        _ pid: Int32, parent: Int32, start: UInt64, path: String?, cwd: String,
        percent: Double = 0.1, tty: String? = nil, leader: Int32? = nil, uid: uid_t = 501,
        stopped: Bool = false
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: start, uid: uid),
            parentPID: parent,
            resolvedExecutablePath: path,
            cwd: cwd,
            cpuPercent: MachineCPUShare(percent: percent),
            residentBytes: 1_024,
            basename: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "2.1.237",
            tty: tty,
            ttyLeader: leader,
            stopped: stopped
        )
    }

    /// `claude agents` in a tab of its own (80, under its shell 81).
    private var agentsInAnotherTab: [ProcessSnapshot] {
        [
            backgroundProcess(81, parent: 1, start: 500, path: "/bin/zsh", cwd: "/Users/example", tty: "ttys011", leader: 81),
            backgroundProcess(
                80, parent: 81, start: 501, path: Self.backgroundClaude, cwd: "/Users/example",
                tty: "ttys011", leader: 81
            ),
        ]
    }

    /// `claude agents` the owner opened from their iPhone: a shell `sshd`
    /// started (82, 83), on a terminal no window of this Mac shows.
    private var agentsOverSSH: [ProcessSnapshot] {
        [
            backgroundProcess(82, parent: 1, start: 600, path: "/usr/libexec/sshd-session", cwd: "/"),
            backgroundProcess(83, parent: 82, start: 601, path: "/bin/zsh", cwd: "/Users/example", tty: "ttys030"),
            backgroundProcess(84, parent: 83, start: 602, path: Self.backgroundClaude, cwd: "/Users/example", tty: "ttys030"),
        ]
    }

    /// `claude attach`, the way Saqlume's own console starts it (86).
    private var attachViewer: [ProcessSnapshot] {
        [backgroundProcess(86, parent: 1, start: 700, path: Self.backgroundClaude, cwd: "/Users/example", tty: "ttys040")]
    }

    /// What each file said: the window's `busy` from the minute it was parked,
    /// with the job it shows; the background session's own word, with the job
    /// it is.
    private func backgroundFiles(
        parkedAt: Date,
        windowShows: String? = "975e0f1b",
        otherShows: String? = nil,
        job: AgentSessionState = .waitingInput,
        jobSaidAt: Date? = nil,
        jobAsks: Bool = false
    ) -> [pid_t: AgentSessionMetadata] {
        [
            60: AgentSessionMetadata(
                name: "enarche", reportedState: .working, stateReportedAt: parkedAt,
                sessionIDs: ["window-session"], shownJobID: windowShows
            ),
            61: AgentSessionMetadata(
                name: "enarche-map", reportedState: .waitingInput, stateReportedAt: parkedAt,
                sessionIDs: ["map-session"], shownJobID: otherShows
            ),
            72: AgentSessionMetadata(
                name: "enarche", reportedState: job,
                stateReportedAt: jobSaidAt ?? parkedAt.addingTimeInterval(600),
                sessionIDs: ["job-session"], jobID: "975e0f1b", asksForAnAnswer: jobAsks
            ),
        ]
    }

    /// The trace a viewer leaves while it shows `enarche`: the window's,
    /// unless a case says whose. Every process of the machine started in its
    /// first second.
    private func trace(
        of pid: Int32 = 60,
        openedAt: Int64 = 1_777_000_500_000,
        surface: ClaudeViewerRecord.Surface = .fleet,
        paint: ClaudePaint? = enarcheLoaded,
        startedAt: Int64 = 0
    ) -> ClaudeViewerRecord {
        ClaudeViewerRecord(
            pid: pid, processStart: startedAt, openedAt: openedAt, surface: surface, paint: paint
        )
    }

    /// The supervisor's roster: `enarche`, run by 72.
    private func roster(
        paint: ClaudePaint? = enarcheLoaded,
        runBy pid: Int32? = 72,
        startedAt start: Int64? = 0
    ) -> [ClaudeWorker] {
        [ClaudeWorker(job: "975e0f1b", replPID: pid, replStart: start, paint: paint)]
    }

    /// The window shows its conversation unless a case says otherwise: the
    /// supervisor opened it there when it was parked.
    private func backgroundTracker(
        files: any AgentSessionMetadataReading,
        viewers: (any ClaudeViewerReading)? = nil,
        arguments: (any EphemeralArgumentReading)? = nil,
        consoleApplication: String? = nil,
        jobs: any ClaudeJobReading = NoClaudeJobReader()
    ) -> SessionTracker {
        makeTracker(
            argumentClassifier: InvocationPerProcess(invocations: [
                70: .sharedServer, 71: .service, 72: .tool, 75: .tool, 76: .tool,
                80: .viewer("agents"), 84: .viewer("agents"), 86: .viewer("attach"),
            ]),
            metadataReader: files,
            arguments: arguments,
            viewers: viewers ?? ViewerTraces(records: [trace()], workers: roster()),
            consoleApplication: consoleApplication,
            jobs: jobs
        )
    }

    /// One conversation, one row — the conversation's own, in the tab of the
    /// window that shows it, because that is the terminal the owner types
    /// into. The window is a viewer of the supervisor and no row: it runs no
    /// conversation, and its own file stopped being written the minute it was
    /// parked — a day of «busy» there is nobody's work.
    func testAWindowShowingItsBackgroundSessionLendsTheConversationItsTab() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let processes = backgroundMachine()

        let delta = tracker.reconcile(processes: processes, events: [], now: parked.addingTimeInterval(86_400))

        XCTAssertEqual(
            delta.sessions.map(\.rootIdentity.pid), [61, 72],
            "neither the window, nor the supervisor, nor a terminal, nor the spare"
        )
        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.state, .waitingInput)
        XCTAssertEqual(row.stateSource, .agentFile)
        XCTAssertEqual(row.agentSessionID, "job-session")
        XCTAssertEqual(row.name, "enarche")
        XCTAssertEqual(row.tty, "ttys004")
        XCTAssertNil(row.ancestorTTY)
        XCTAssertNil(row.parentSessionID)
        let tree = ProcessTreeBuilder(processes: processes, shape: delta.treeShape)
        XCTAssertEqual(
            Set(try XCTUnwrap(tree.aggregate(root: row.rootIdentity)).identities.map(\.pid)),
            [72, 73, 74],
            "the window's process is not the conversation's work"
        )
        let identities = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity.pid, $0.identity) })
        XCTAssertEqual(delta.treeShape.detached, [try XCTUnwrap(identities[70])])
        XCTAssertEqual(delta.treeShape.adoptions, [:])
        XCTAssertEqual(
            delta.viewedConversations,
            ["process-claude-501-60-100": "job-session"],
            "the row the window was, and the conversation it sent away"
        )
    }

    /// The row of the conversation carries the job it is: what the panel's
    /// own console opens it by. The session at 61 is no job. A job two
    /// processes name is a guess between two, and no row's.
    func testTheRowOfABackgroundSessionNamesItsJob() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        var twice = backgroundFiles(parkedAt: parked)
        twice[76] = AgentSessionMetadata(
            name: "enarche", reportedState: .waitingInput, stateReportedAt: parked,
            sessionIDs: ["other-session"], jobID: "975e0f1b"
        )
        let guessing = backgroundTracker(files: MetadataPerProcess(byPID: twice))

        let delta = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)
        let guessed = guessing.reconcile(processes: backgroundMachine(), events: [], now: now)

        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(delta.jobs, [row.id: "975e0f1b"])
        XCTAssertEqual(guessed.jobs, [:])
    }

    /// The events the conversation sends name the background session, and no
    /// directory settles whose they are: two sessions stand in this one. They
    /// reach the conversation's own row, which nothing takes them from.
    func testTheEventsOfABackgroundSessionReachItsOwnRow() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let now = parked.addingTimeInterval(86_400)
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)

        let delta = tracker.reconcile(
            processes: backgroundMachine(),
            events: [HookEvent(
                vendor: .claude, event: "PreToolUse", sessionID: "job-session",
                cwdBasename: "enarche", timestamp: now.addingTimeInterval(4)
            )],
            now: now.addingTimeInterval(5)
        )

        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.stateSource, .hook)
        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72])
    }

    /// A session the conversation started is the child of the conversation's
    /// row, and its tab is the viewer's: the terminal the background session
    /// itself stands in is one the supervisor holds, and no tab anywhere shows
    /// it.
    func testASessionABackgroundSessionStartedIsItsChildInTheViewersTab() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))

        let delta = tracker.reconcile(
            processes: backgroundMachine(startsACodex: true), events: [],
            now: parked.addingTimeInterval(86_400)
        )

        let conversation = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        let child = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 77 })
        XCTAssertEqual(child.parentSessionID, conversation.id)
        XCTAssertEqual(child.tty, "ttys004")
        XCTAssertNil(child.ancestorTTY)

        let detached = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
            .reconcile(
                processes: backgroundMachine(startsACodex: true, codexHasATerminal: false), events: [],
                now: parked.addingTimeInterval(86_400)
            )
        let without = try XCTUnwrap(detached.sessions.first { $0.rootIdentity.pid == 77 })
        XCTAssertNil(without.tty)
        XCTAssertEqual(without.ancestorTTY, "ttys004")
    }

    /// The owner is in the window, and that is where the conversation is: a
    /// stop of the background session they are looking at is born seen.
    func testTheOwnerSittingInTheViewerIsSittingInTheBackgroundSession() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked.addingTimeInterval(86_390)
        ))
        let tracker = backgroundTracker(files: files)
        let now = parked.addingTimeInterval(86_400)
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)
        tracker.setOwnerTerminal("ttys004", at: now)

        files.set(backgroundFiles(parkedAt: parked, jobSaidAt: now.addingTimeInterval(4)))
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now.addingTimeInterval(5))
        let delta = tracker.reconcile(
            processes: backgroundMachine(), events: [], now: now.addingTimeInterval(30)
        )

        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.state, .waitingInput)
        XCTAssertEqual(row.attention, .seen)
    }

    /// A viewer back at its list shows nothing: its trace is gone, and with it
    /// the conversation's tab. The row stays the row it was, with no terminal
    /// to go to, and the window is still no row — a list is no conversation.
    /// The rest the owner left the conversation in is a rest they saw: they
    /// were in that tab to leave it.
    func testABackgroundSessionItsViewerLeftForTheListKeepsItsRowWithoutATab() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(-10)
        ))
        let traces = ViewerTraces(records: [trace()], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        func scan(after seconds: TimeInterval) -> SessionDelta {
            tracker.reconcile(processes: backgroundMachine(), events: [], now: now.addingTimeInterval(seconds))
        }
        func row(_ delta: SessionDelta) throws -> TrackedAgentSession {
            try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        }
        let shown = try row(scan(after: 0))
        XCTAssertEqual(shown.tty, "ttys004")

        files.set(backgroundFiles(parkedAt: parked, jobSaidAt: now.addingTimeInterval(4)))
        _ = scan(after: 5)
        let stopped = try row(scan(after: 30))
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .unseen, "the owner was not in that tab when it stopped")

        traces.set(records: [])
        for seconds in [35.0, 40, 600] {
            let delta = scan(after: seconds)
            XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72], "\(seconds)")
            let left = try row(delta)
            XCTAssertEqual(left.id, shown.id, "\(seconds)")
            XCTAssertNil(left.tty, "\(seconds)")
            XCTAssertNil(left.ancestorTTY, "\(seconds)")
            XCTAssertEqual(left.state, .waitingInput, "\(seconds)")
            XCTAssertEqual(left.attention, .seen, "\(seconds)")
            XCTAssertEqual(left.waitingSince, stopped.waitingSince, "\(seconds)")
            XCTAssertEqual(delta.ended.map(\.id), [], "\(seconds)")
        }
    }

    /// A background session at work that no window shows — started with
    /// `--bg`, or left behind by a window that closed — is a row of its own,
    /// by the file it keeps: nothing in its command line says it is the agent.
    /// It has no terminal a tab shows and came out of no session, whatever
    /// window the supervisor happens to hang under.
    func testABackgroundSessionAtWorkNoWindowShowsIsARowOfItsOwn() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(
            files: MetadataPerProcess(
                byPID: backgroundFiles(parkedAt: parked, windowShows: nil, job: .working)
            ),
            viewers: ViewerTraces(workers: roster())
        )
        let processes = backgroundMachine(startsACodex: true)

        let delta = tracker.reconcile(processes: processes, events: [], now: parked.addingTimeInterval(86_400))

        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [60, 61, 72, 77])
        let job = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(job.name, "enarche")
        XCTAssertEqual(job.state, .working)
        XCTAssertEqual(job.agentSessionID, "job-session")
        XCTAssertNil(job.tty, "the supervisor's terminal is no tab")
        XCTAssertNil(job.ancestorTTY)
        XCTAssertNil(job.parentSessionID)
        let child = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 77 })
        XCTAssertEqual(child.parentSessionID, job.id)
        XCTAssertNil(child.tty)
        XCTAssertNil(child.ancestorTTY)
        let window = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 60 })
        XCTAssertEqual(window.state, .working, "its own word, when it shows nobody else's")
        let tree = ProcessTreeBuilder(processes: processes, shape: delta.treeShape)
        XCTAssertEqual(tree.aggregate(root: window.rootIdentity)?.identities.map(\.pid), [60])
        XCTAssertEqual(delta.treeShape.adoptions, [:])
        XCTAssertEqual(delta.viewedConversations, [:])
    }

    /// The same without any window: the supervisor outlives the session that
    /// started it.
    func testABackgroundSessionOutlivesTheWindowItWasSentFrom() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(
            byPID: backgroundFiles(parkedAt: parked, job: .working)
        ))

        let delta = tracker.reconcile(
            processes: backgroundMachine(window: false), events: [],
            now: parked.addingTimeInterval(86_400)
        )

        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72])
    }

    /// Two viewers in one conversation: `claude agents` in a tab of its own
    /// opened it a minute after the window had. The supervisor gives the
    /// screen to the last that came, so the row's tab is that one — and the
    /// owner standing in either sees the conversation.
    func testTwoViewersInOneConversationLendItTheTabOfTheLaterOne() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(-10)
        ))
        let traces = ViewerTraces(
            records: [trace(of: 60), trace(of: 80, openedAt: 1_777_000_560_000)],
            workers: roster()
        )
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func row(after seconds: TimeInterval) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: [], now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        let shown = try row(after: 0)
        XCTAssertEqual(shown.tty, "ttys011")
        XCTAssertEqual(shown.ttyLeader, 81, "the shell its viewer's tab was opened with, not the job's own")
        tracker.setOwnerTerminal("ttys004", at: now)
        files.set(backgroundFiles(parkedAt: parked, jobSaidAt: now.addingTimeInterval(4)))
        _ = try row(after: 5)
        let stopped = try row(after: 30)
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .seen, "seen from the window as well")

        traces.set(records: [trace(of: 60, openedAt: 1_777_000_620_000), trace(of: 80, openedAt: 1_777_000_560_000)])
        let back = try row(after: 35)
        XCTAssertEqual(back.tty, "ttys004", "the window opened it again, and is the later now")
        XCTAssertEqual(back.ttyLeader, 60)
        XCTAssertEqual(back.id, shown.id)
    }

    /// The owner came to the conversation's other tab while its stop was
    /// held a second for the guard's word, and that tab went on to another
    /// conversation before the cycle: he was there once it stopped, and the
    /// stop is seen. Pins the visit taken through `otherTabs` (the fourth
    /// codex review of 2026-12-03).
    func testComingThroughAnotherTabCountsAfterTheTabMovesOn() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        let held = try row(after: 5, [event("Stop", after: 4.875)])
        XCTAssertEqual(held.tty, "ttys011")
        XCTAssertEqual(held.state, .working, "held a second for the guard")
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(6))
        traces.set(records: [later])
        let stopped = try row(after: 10)
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .seen)
    }

    /// The same visit through another tab, made before any cycle heard the
    /// stop: nothing was held yet when he came, and the moment still counts
    /// for the wait that had begun before it.
    func testComingThroughAnotherTabBeforeAnyCycleHeardTheStopCounts() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        let working = try row(after: 5)
        XCTAssertEqual(working.state, .working)
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(6))
        traces.set(records: [later])
        let stopped = try row(after: 10, [event("Stop", after: 5.5)])
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .seen)
    }

    /// The owner stood in the conversation's other tab, and that tab went
    /// on to another conversation; this one stopped after, and he left the
    /// terminal before the next cycle. He left a tab no longer showing it:
    /// his leaving is no visit to its stop (the fifth codex review of
    /// 2026-12-03).
    func testLeavingATabThatMovedOnBeforeTheStopIsNoVisit() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(1))
        traces.set(records: [later])
        tracker.setOwnerTerminal("ttys042", at: now.addingTimeInterval(4.5))
        let stopped = try row(after: 5, [event("Stop", after: 3)])
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .unseen)
    }

    /// He stood in the other tab before the stop and was still there at the
    /// cycle that held it; the tab went on after that cycle. The cycle
    /// found him there once the stop was said, and the stop is seen when
    /// it appears. Pins the visit a cycle writes, which no coming or
    /// leaving does (the fifth codex review of 2026-12-03).
    func testStandingInTheOtherTabAtTheCycleThatHeldTheStopCounts() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(1))
        let held = try row(after: 5, [event("Stop", after: 4.875)])
        XCTAssertEqual(held.state, .working, "held a second for the guard")
        traces.set(records: [later])
        let stopped = try row(after: 10)
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .seen)
    }

    /// The owner left the conversation's other tab after that tab went on
    /// to another conversation; this one stopped, and he came back to the
    /// tab before the next cycle. He came to a tab no longer showing it:
    /// his coming is no visit to its stop (the sixth codex review of
    /// 2026-12-03).
    func testComingBackToATabThatMovedOnIsNoVisit() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(1))
        traces.set(records: [later])
        tracker.setOwnerTerminal("ttys042", at: now.addingTimeInterval(2))
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(4))
        let stopped = try row(after: 5, [event("Stop", after: 3)])
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .unseen)
    }

    /// He stood in the conversation's other tab through its stop and left
    /// it still showing the conversation: he was there once it stopped, and
    /// the stop is seen. Pins the other tabs a leaving is laid on.
    func testLeavingTheOtherTabAfterTheStopCounts() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked
        ))
        let later = trace(of: 80, openedAt: 1_777_000_560_000)
        let traces = ViewerTraces(records: [trace(of: 60), later], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let processes = backgroundMachine(viewers: agentsInAnotherTab)
        func event(_ name: String, after seconds: TimeInterval) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        func row(after seconds: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: processes, events: events, now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }

        _ = try row(after: 0, [event("UserPromptSubmit", after: 0)])
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(1))
        tracker.setOwnerTerminal("ttys042", at: now.addingTimeInterval(4))
        let stopped = try row(after: 5, [event("Stop", after: 3)])
        XCTAssertEqual(stopped.tty, "ttys011")
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .seen)
    }

    /// The app's console comes first, whoever opened the conversation later:
    /// by the owner's word of 2026-10-19, «если сессий несколько, показывай
    /// информацию только по нашей». Saqlume (90) runs `claude attach` (86) in
    /// its console; `claude agents` in cmux opened the conversation a minute
    /// later. A helper that does not know the app's binary keeps to the later.
    func testTheAppsConsoleLendsTheConversationItsTabOverALaterViewer() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let saqlume = "/Applications/Saqlume.app/Contents/MacOS/saqlume"
        let files = MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked))
        let traces = ViewerTraces(
            records: [trace(of: 86), trace(of: 80, openedAt: 1_777_000_560_000)],
            workers: roster()
        )
        let processes = backgroundMachine(viewers: agentsInAnotherTab + [
            backgroundProcess(90, parent: 1, start: 650, path: saqlume, cwd: "/"),
            backgroundProcess(86, parent: 90, start: 700, path: Self.backgroundClaude, cwd: "/Users/example", tty: "ttys040"),
        ])
        func tab(consoleApplication: String?) throws -> String? {
            let tracker = backgroundTracker(files: files, viewers: traces, consoleApplication: consoleApplication)
            return try XCTUnwrap(tracker.reconcile(processes: processes, events: [], now: now)
                .sessions.first { $0.rootIdentity.pid == 72 }).tty
        }

        XCTAssertEqual(try tab(consoleApplication: saqlume), "ttys040")
        XCTAssertEqual(try tab(consoleApplication: nil), "ttys011")
        XCTAssertEqual(
            try tab(consoleApplication: "/Applications/Other.app/Contents/MacOS/other"), "ttys011",
            "a copy from another bundle is not the app"
        )
    }

    /// A viewer keeps one trace at a time, and a trace its viewer did not take
    /// away when it left the conversation is older than the one it wrote
    /// where it went: the latest is what the viewer shows.
    func testTheLatestTraceOfAViewerIsWhatItShows() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let second = ClaudePaint(loaded: 30, inTranscript: 30, renderedAtFirstPaint: 30)
        var files = backgroundFiles(parkedAt: parked)
        files[76] = AgentSessionMetadata(
            name: "enarche-2", reportedState: .waitingInput, stateReportedAt: parked,
            sessionIDs: ["second-session"], jobID: "1c2d3e4f"
        )
        let workers = roster() + [ClaudeWorker(job: "1c2d3e4f", replPID: 76, replStart: 0, paint: second)]
        let left = trace(openedAt: 1_777_000_500_000, paint: second)
        let now = trace(openedAt: 1_777_000_560_000)

        for records in [[left, now], [now, left]] {
            let delta = backgroundTracker(
                files: MetadataPerProcess(byPID: files),
                viewers: ViewerTraces(records: records, workers: workers)
            ).reconcile(processes: backgroundMachine(), events: [], now: parked.addingTimeInterval(86_400))
            let tabs = Dictionary(uniqueKeysWithValues: delta.sessions
                .filter { [72, 76].contains($0.rootIdentity.pid) }
                .map { ($0.rootIdentity.pid, $0.tty) })
            XCTAssertEqual(tabs, [72: "ttys004", 76: nil])
        }
    }

    /// A trace is believed of a live viewer of the same start, on a terminal of
    /// this Mac, about a job one process runs and the roster says it does.
    /// Anything less leaves the conversation as it is — a row with no tab —
    /// rather than in a tab it may not be in.
    func testATraceThatSaysTooLittleLendsNoTab() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let other = ClaudePaint(loaded: 30, inTranscript: 30, renderedAtFirstPaint: 30)
        let cases: [(String, [ProcessSnapshot], ViewerTraces)] = [
            (
                "a pid somebody else has now", backgroundMachine(),
                ViewerTraces(records: [trace(startedAt: 5)], workers: roster())
            ),
            (
                "a viewer over SSH", backgroundMachine(viewers: agentsOverSSH),
                ViewerTraces(records: [trace(of: 84)], workers: roster())
            ),
            (
                "a viewer of another user",
                backgroundMachine(viewers: [backgroundProcess(
                    80, parent: 1, start: 501, path: Self.backgroundClaude, cwd: "/Users/other",
                    tty: "ttys011", uid: 502
                )]),
                ViewerTraces(records: [trace(of: 80)], workers: roster())
            ),
            (
                "numbers that are no job's", backgroundMachine(),
                ViewerTraces(records: [trace(paint: other)], workers: roster())
            ),
            (
                "numbers two jobs loaded alike", backgroundMachine(),
                ViewerTraces(records: [trace()], workers: roster() + [ClaudeWorker(
                    job: "0a1b2c3d", replPID: nil, replStart: nil, paint: enarcheLoaded
                )])
            ),
            (
                "no numbers at all", backgroundMachine(),
                ViewerTraces(records: [trace(paint: nil)], workers: roster(paint: nil))
            ),
            (
                "a job the roster runs in another process", backgroundMachine(),
                ViewerTraces(records: [trace()], workers: roster(runBy: 99))
            ),
            (
                "a job the roster runs in a process of another start", backgroundMachine(),
                ViewerTraces(records: [trace()], workers: roster(startedAt: 7))
            ),
            (
                "a job the roster runs in no process", backgroundMachine(),
                ViewerTraces(records: [trace()], workers: roster(runBy: nil))
            ),
            (
                "a job opened by its command that the roster does not know",
                backgroundMachine(viewers: attachViewer),
                ViewerTraces(records: [trace(of: 86, surface: .attach, paint: nil)], workers: [])
            ),
        ]
        for (name, processes, traces) in cases {
            let delta = backgroundTracker(
                files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)), viewers: traces,
                arguments: CountingArgumentReader(models: [:], subcommands: [86: ["attach", "975e0f1b"]])
            ).reconcile(processes: processes, events: [], now: parked.addingTimeInterval(86_400))
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 }, name)
            XCTAssertNil(row.tty, name)
            XCTAssertNil(row.ancestorTTY, name)
        }
    }

    /// A conversation that sent its supervisor no mark — `format`, and a job
    /// started that afternoon, on 2026-10-15 — leaves its viewers' traces
    /// without numbers. One opened with `claude attach <job>` is named by the
    /// viewer's own command, and that is how Saqlume's own console opens every
    /// conversation. The command line is read once.
    func testAClaudeAttachViewerIsKnownByWhatItWasStartedToOpen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let reader = CountingArgumentReader(models: [:], subcommands: [86: ["attach", "975e0f1b"]])
        let tracker = backgroundTracker(
            files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)),
            viewers: ViewerTraces(
                records: [trace(of: 86, surface: .attach, paint: nil)], workers: roster(paint: nil)
            ),
            arguments: reader
        )

        for seconds in [0.0, 5, 10] {
            let delta = tracker.reconcile(
                processes: backgroundMachine(viewers: attachViewer), events: [],
                now: parked.addingTimeInterval(86_400 + seconds)
            )
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 }, "\(seconds)")
            XCTAssertEqual(row.tty, "ttys040", "\(seconds)")
        }
        XCTAssertEqual(reader.reads(of: 86), 1)
    }

    /// `claude attach enarche` names the conversation by the name its row
    /// goes by — when one job bears it. And a viewer can go on from what it
    /// was started to open: ← in `claude attach` is the list, and the trace
    /// of what it opened there is `fleet`, with the numbers of that
    /// conversation, which outvote the command.
    func testAClaudeAttachViewerNamesItsConversationOnlyAsFarAsItCan() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let second = ClaudePaint(loaded: 30, inTranscript: 30, renderedAtFirstPaint: 30)
        var files = backgroundFiles(parkedAt: parked, windowShows: nil)
        files[76] = AgentSessionMetadata(
            name: "enarche-2", reportedState: .waitingInput, stateReportedAt: parked,
            sessionIDs: ["second-session"], jobID: "1c2d3e4f"
        )
        let workers = roster() + [ClaudeWorker(job: "1c2d3e4f", replPID: 76, replStart: 0, paint: second)]
        func tabs(
            _ command: [String], trace record: ClaudeViewerRecord, named: [pid_t: AgentSessionMetadata]
        ) -> [Int32: String?] {
            let delta = backgroundTracker(
                files: MetadataPerProcess(byPID: named),
                viewers: ViewerTraces(records: [record], workers: workers),
                arguments: CountingArgumentReader(models: [:], subcommands: [86: command])
            ).reconcile(
                processes: backgroundMachine(viewers: attachViewer), events: [],
                now: parked.addingTimeInterval(86_400)
            )
            return Dictionary(uniqueKeysWithValues: delta.sessions
                .filter { [72, 76].contains($0.rootIdentity.pid) }
                .map { ($0.rootIdentity.pid, $0.tty) })
        }
        let attached = trace(of: 86, surface: .attach, paint: nil)

        XCTAssertEqual(tabs(["attach", "enarche"], trace: attached, named: files), [72: "ttys040", 76: nil])
        var alike = files
        alike[76] = AgentSessionMetadata(
            name: "enarche", reportedState: .waitingInput, stateReportedAt: parked,
            sessionIDs: ["second-session"], jobID: "1c2d3e4f"
        )
        XCTAssertEqual(
            tabs(["attach", "enarche"], trace: attached, named: alike), [72: nil, 76: nil],
            "a name two jobs bear names neither"
        )
        XCTAssertEqual(
            tabs(["attach", "975e0f1b"], trace: trace(of: 86, surface: .attach, paint: second), named: files),
            [72: nil, 76: nil],
            "numbers of another conversation under the command of this one"
        )
        XCTAssertEqual(
            tabs(["attach", "975e0f1b"], trace: trace(of: 86, surface: .fleet, paint: second), named: files),
            [72: nil, 76: "ttys040"],
            "opened from the list it went back to"
        )
    }

    /// A viewer standing in its list is a row of its own, in its own tab,
    /// named for what it was started as: the owner's choice of 2026-10-15,
    /// option 1 of point 2 in
    /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`. A
    /// window that sent its conversation away is `claude agents`, the list it
    /// goes back to. One over SSH is the owner's iPhone, and no tab here.
    func testAViewerInItsListIsARowOfItsOwn() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(
            files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)),
            viewers: ViewerTraces(workers: roster())
        )
        func viewer(_ pid: Int32, start: UInt64, _ name: String, _ tty: String, leader: Int32? = nil, _ cwd: String) -> TrackedViewer {
            TrackedViewer(
                id: "viewer-claude-501-\(pid)-\(start)", vendor: .claude,
                rootIdentity: ProcessIdentity(pid: pid, startTime: start, uid: 501),
                name: name, tty: tty, ttyLeader: leader, cwd: cwd, inConversation: false
            )
        }

        let delta = tracker.reconcile(
            processes: backgroundMachine(viewers: agentsInAnotherTab + agentsOverSSH + attachViewer),
            events: [], now: parked.addingTimeInterval(86_400)
        )

        XCTAssertEqual(delta.viewers, [
            viewer(60, start: 100, "claude agents", "ttys004", leader: 60, "/Users/example/enarche"),
            viewer(80, start: 501, "claude agents", "ttys011", leader: 81, "/Users/example"),
            viewer(86, start: 700, "claude attach", "ttys040", "/Users/example"),
        ])
        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72], "no viewer is a session")
    }

    /// A viewer Ctrl+Z stopped is still the row of its tab, and says so: the
    /// tab shows a shell, and the list waits for `fg`. Let go on, it says it
    /// no longer. The owner's word of 2026-10-16, «Ctrl+Z - отдельным видом».
    func testAStoppedViewerIsARowThatSaysItIsStopped() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(
            files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)),
            viewers: ViewerTraces(workers: roster())
        )
        func agents(stopped: Bool) -> [ProcessSnapshot] {
            [
                backgroundProcess(81, parent: 1, start: 500, path: "/bin/zsh", cwd: "/Users/example", tty: "ttys011"),
                backgroundProcess(
                    80, parent: 81, start: 501, path: Self.backgroundClaude, cwd: "/Users/example",
                    tty: "ttys011", stopped: stopped
                ),
            ]
        }

        let stopped = tracker.reconcile(
            processes: backgroundMachine(viewers: agents(stopped: true) + attachViewer),
            events: [], now: parked.addingTimeInterval(86_400)
        )
        let goingOn = tracker.reconcile(
            processes: backgroundMachine(viewers: agents(stopped: false) + attachViewer),
            events: [], now: parked.addingTimeInterval(86_405)
        )

        XCTAssertEqual(stopped.viewers.map(\.rootIdentity.pid), [60, 80, 86])
        XCTAssertEqual(stopped.viewers.map(\.stopped), [false, true, false])
        XCTAssertEqual(goingOn.viewers.map(\.rootIdentity.pid), [60, 80, 86])
        XCTAssertEqual(goingOn.viewers.map(\.stopped), [false, false, false])
        XCTAssertEqual(stopped.sessions.map(\.rootIdentity.pid), [61, 72], "no viewer is a session")
    }

    /// A viewer in a conversation its trace named is no row: its tab is that
    /// conversation's. One in a conversation its trace did not name is a row
    /// that says it is in one — the owner is in that tab, and nobody can say
    /// in which conversation.
    func testAViewerInAConversationIsARowOnlyWhenItCannotSayWhich() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let other = ClaudePaint(loaded: 30, inTranscript: 30, renderedAtFirstPaint: 30)
        let delta = backgroundTracker(
            files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)),
            viewers: ViewerTraces(
                records: [
                    trace(of: 60),
                    trace(of: 80, paint: other),
                    trace(of: 86, openedAt: 1_777_000_560_000, surface: .attach, paint: nil),
                ],
                workers: roster()
            ),
            arguments: CountingArgumentReader(models: [:], subcommands: [86: ["attach", "975e0f1b"]])
        ).reconcile(
            processes: backgroundMachine(viewers: agentsInAnotherTab + attachViewer), events: [],
            now: parked.addingTimeInterval(86_400)
        )

        XCTAssertEqual(delta.viewers.map(\.rootIdentity.pid), [80])
        XCTAssertEqual(delta.viewers.first?.inConversation, true)
        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.tty, "ttys040", "the conversation's tab, the later of its two viewers")
    }

    /// A window that opens a conversation of the supervisor — ← in it, and a
    /// pick from the list — is a viewer from the next scan, and its row ends
    /// at once: left to be missed twice, it would stand for ten seconds as a
    /// session nobody runs. The conversation's row is the row it already had,
    /// now in the window's tab.
    func testAWindowOpeningABackgroundSessionEndsItsRowAtOnce() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, windowShows: nil, job: .working
        ))
        let traces = ViewerTraces(workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let before = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)
        let window = try XCTUnwrap(before.sessions.first { $0.rootIdentity.pid == 60 })
        let conversation = try XCTUnwrap(before.sessions.first { $0.rootIdentity.pid == 72 })

        files.set(backgroundFiles(parkedAt: parked, job: .working))
        traces.set(records: [trace()])
        let delta = tracker.reconcile(
            processes: backgroundMachine(),
            events: [HookEvent(
                vendor: .claude, event: "PreToolUse", sessionID: "job-session",
                cwdBasename: "enarche", timestamp: now.addingTimeInterval(4)
            )],
            now: now.addingTimeInterval(5)
        )

        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72])
        XCTAssertEqual(delta.ended.map(\.id), [window.id])
        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.id, conversation.id)
        XCTAssertEqual(row.tty, "ttys004")
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.stateSource, .hook)
    }

    /// An agent that updates itself deletes the version it is running from,
    /// and a process then has no path to be proved by. A conversation with a
    /// row is remembered by its row, and keeps its tab.
    func testABackgroundSessionWhoseVersionWasDeletedKeepsItsTab() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let now = parked.addingTimeInterval(86_400)
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)

        for seconds in [5.0, 10, 15] {
            let delta = tracker.reconcile(
                processes: backgroundMachine(versionIsGone: true), events: [],
                now: now.addingTimeInterval(seconds)
            )
            XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72], "\(seconds)")
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
            XCTAssertEqual(row.state, .waitingInput, "\(seconds)")
            XCTAssertEqual(row.tty, "ttys004", "\(seconds)")
        }

        let never = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
            .reconcile(processes: backgroundMachine(versionIsGone: true), events: [], now: now)
        XCTAssertEqual(
            never.sessions.map(\.rootIdentity.pid), [61],
            "a process never recognised is not taken on the word of a file"
        )
    }

    /// Read every cycle, with the world moving between the reads: the
    /// conversation goes to work, its viewer goes to the list and comes back
    /// to it, and then it is brought back into its window — the background
    /// process gone, the window's file its own again.
    func testTheRowFollowsTheBackgroundSessionFromCycleToCycle() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(parkedAt: parked))
        let traces = ViewerTraces(records: [trace()], workers: roster())
        let tracker = backgroundTracker(files: files, viewers: traces)
        let now = parked.addingTimeInterval(86_400)
        func row(
            _ processes: [ProcessSnapshot], _ pid: Int32 = 72, after seconds: TimeInterval
        ) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: processes, events: [], now: now.addingTimeInterval(seconds)
            ).sessions.first { $0.rootIdentity.pid == pid })
        }

        let rest = try row(backgroundMachine(), after: 0)
        XCTAssertEqual(rest.state, .waitingInput)
        XCTAssertEqual(rest.tty, "ttys004")

        files.set(backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(4)
        ))
        let working = try row(backgroundMachine(), after: 5)
        XCTAssertEqual(working.state, .working)
        XCTAssertEqual(working.stateSource, .agentFile)
        XCTAssertEqual(working.tty, "ttys004")

        traces.set(records: [])
        let listed = try row(backgroundMachine(), after: 10)
        XCTAssertEqual(listed.id, rest.id)
        XCTAssertNil(listed.tty)
        traces.set(records: [trace(openedAt: 1_777_000_600_000)])
        let again = try row(backgroundMachine(), after: 15)
        XCTAssertEqual(again.id, rest.id)
        XCTAssertEqual(again.tty, "ttys004")

        var back = backgroundFiles(parkedAt: parked, windowShows: nil)
        back[60] = AgentSessionMetadata(
            name: "enarche", reportedState: .waitingInput,
            stateReportedAt: now.addingTimeInterval(19), sessionIDs: ["window-session"]
        )
        back[72] = nil
        files.set(back)
        let alone = backgroundMachine().filter { ![70, 71, 72, 73, 74, 75, 76].contains($0.identity.pid) }
        _ = try row(alone, 60, after: 20)
        let returned = try row(alone, 60, after: 50)
        XCTAssertEqual(returned.state, .waitingInput)
        XCTAssertEqual(returned.agentSessionID, "window-session")
        XCTAssertEqual(returned.tty, "ttys004")
    }

    // MARK: - A background session no window shows

    /// 2026-10-11 20:34: the owner closed the window of `enarche` and opened a
    /// new session in the same tab. Claude Code kept the conversation: its
    /// process went on under the supervisor, at rest, its job `done`. The
    /// panel drew it as a row of its own that waited for him, unseen, with no
    /// terminal to go to — «старая осталась висеть в панели» — and from then
    /// it was no row at all while it rested.
    ///
    /// On 2026-10-15 he asked for every conversation `claude agents` shows,
    /// «показывай в панели всех агентов (--all)». A turn that ended in front
    /// of him, in a window he then closed with his own hand, is a row that
    /// waits and that he has seen, like any session at its prompt; and it
    /// waits since it was first seen waiting, not since the window closed.
    func testABackgroundSessionLeftAtRestByItsWindowIsARowHeHasSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(parkedAt: parked))
        let tracker = backgroundTracker(files: files)
        let now = parked.addingTimeInterval(86_400)
        let shown = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)
        XCTAssertEqual(shown.sessions.map(\.rootIdentity.pid), [61, 72])
        let first = try XCTUnwrap(shown.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(first.tty, "ttys004")

        var left = backgroundFiles(parkedAt: parked)
        left[60] = nil
        files.set(left)
        for seconds in [5.0, 10, 15, 60, 3_600] {
            let delta = tracker.reconcile(
                processes: backgroundMachine(window: false, startsACodex: seconds > 10), events: [],
                now: now.addingTimeInterval(seconds)
            )
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 }, "\(seconds)")
            XCTAssertEqual(row.state, .waitingInput, "\(seconds)")
            XCTAssertEqual(row.attention, .seen, "\(seconds)")
            XCTAssertEqual(row.waitingSince, first.waitingSince, "\(seconds)")
            XCTAssertNil(row.tty, "\(seconds)")
            XCTAssertEqual(row.id, first.id, "one row all along")
            XCTAssertEqual(delta.treeShape.adoptions, [:])
            XCTAssertFalse(delta.ended.contains { $0.rootIdentity.pid == 72 }, "\(seconds)")
        }
    }

    /// The helper comes up — after a rebuild, usually — beside conversations
    /// that were resting before it looked. Each is a row, as `claude agents`
    /// lists it; what they said last it cannot have missed, and a row that
    /// called him for each would call him to every one of them.
    func testABackgroundSessionFirstSeenAtRestIsARowHeHasSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let now = parked.addingTimeInterval(86_400)

        for seconds in [0.0, 5, 10] {
            let delta = tracker.reconcile(
                processes: backgroundMachine(window: false), events: [],
                now: now.addingTimeInterval(seconds)
            )
            XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [61, 72], "\(seconds)")
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
            XCTAssertEqual(row.state, .waitingInput, "\(seconds)")
            XCTAssertEqual(row.stateSource, .agentFile, "\(seconds)")
            XCTAssertEqual(row.attention, .seen, "\(seconds)")
            XCTAssertEqual(row.name, "enarche")
        }
    }

    /// But a session whose word in the book says it waits for the owner, who
    /// has not seen it, calls them still (task 529).
    func testABackgroundSessionFirstSeenAtRestCallsForAWaitNotSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        for seen in [false, true] {
            let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
            let since = parked.addingTimeInterval(600)
            let word = SessionWait(
                whom: .owner, what: "Ответ", saidAt: ExactMoment(since.addingTimeInterval(-1)),
                since: ExactMoment(since), carriedAt: nil, term: nil, renewal: nil, basis: [], seen: seen)
            tracker.setWaits([SessionTracker.waitKey(.claude, "job-session"): HeardWait(
                word: word, until: nil, hasWaker: false, timersOf: nil)])
            for seconds in [0.0, 5, 10] {
                let delta = tracker.reconcile(
                    processes: backgroundMachine(window: false), events: [], now: now.addingTimeInterval(seconds))
                let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
                XCTAssertEqual(row.state, .waitingInput, "\(seconds)")
                XCTAssertEqual(row.attention, seen ? .seen : .unseen, "\(seconds)")
                XCTAssertEqual(row.waitingSince, since, "\(seconds)")
            }
        }
    }

    /// And one that called when the helper before this one went (task 550).
    func testABackgroundSessionFirstSeenAtRestCallsForAnEpisodeNotSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let kept = KeptEpisode(
            fileSaidAt: ExactMoment(parked.addingTimeInterval(600)),
            waitingSince: ExactMoment(parked.addingTimeInterval(599)),
            attention: .unseen)
        for (episode, attention) in [(kept, SessionAttention.unseen), (kept.with(.seen), .seen)] {
            let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
            let machine = backgroundMachine(window: false)
            let job = try XCTUnwrap(machine.first { $0.identity.pid == 72 })
            tracker.recall([SessionTracker.rowID(vendor: .claude, identity: job.identity): episode])
            for seconds in [0.0, 5, 10] {
                let delta = tracker.reconcile(
                    processes: machine, events: [], now: now.addingTimeInterval(seconds))
                let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
                XCTAssertEqual(row.attention, attention, "\(seconds)")
                XCTAssertEqual(row.waitingSince, parked.addingTimeInterval(599), "\(seconds)")
            }
        }
    }

    /// Left at work, it is a row: something is running on his machine and on
    /// his limits with no window to say so. The end of that turn is one he has
    /// not seen, so the row waits and calls him like any other — and once he
    /// says he has seen it, it stays, quiet, as the conversation he can go
    /// back to from `claude agents`.
    func testABackgroundSessionLeftAtWorkCallsUntilTheOwnerHasSeenItStop() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(-10)
        ))
        let tracker = backgroundTracker(files: files)
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)

        let alone = backgroundMachine(window: false)
        func scan(after seconds: TimeInterval) -> SessionDelta {
            tracker.reconcile(processes: alone, events: [], now: now.addingTimeInterval(seconds))
        }
        func row(_ delta: SessionDelta) -> TrackedAgentSession? {
            delta.sessions.first { $0.rootIdentity.pid == 72 }
        }
        var left = backgroundFiles(parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(-10))
        left[60] = nil
        files.set(left)
        let working = try XCTUnwrap(row(scan(after: 5)))
        XCTAssertEqual(working.state, .working)
        XCTAssertNil(working.tty)

        left[72] = backgroundFiles(parkedAt: parked, jobSaidAt: now.addingTimeInterval(9))[72]
        files.set(left)
        XCTAssertNotNil(row(scan(after: 10)), "the stop is still being confirmed")
        let stopped = try XCTUnwrap(row(scan(after: 40)))
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertEqual(stopped.attention, .unseen)
        XCTAssertEqual(try XCTUnwrap(row(scan(after: 45))).attention, .unseen, "it stays until he looks")

        XCTAssertTrue(tracker.acknowledgeSession(id: stopped.id))
        for seconds in [50.0, 55, 60, 600] {
            let delta = scan(after: seconds)
            let seen = try XCTUnwrap(row(delta), "\(seconds)")
            XCTAssertEqual(seen.id, stopped.id, "\(seconds)")
            XCTAssertEqual(seen.state, .waitingInput, "\(seconds)")
            XCTAssertEqual(seen.attention, .seen, "\(seconds)")
            XCTAssertEqual(seen.waitingSince, stopped.waitingSince, "\(seconds)")
            XCTAssertEqual(delta.ended.map(\.id), [], "\(seconds)")
        }
    }

    /// He opens the calling row in Saqlume's console. The window names the
    /// console's new terminal a second later, and the viewer's trace says
    /// what that terminal shows only on the scan after: on 2026-10-17 `bible`
    /// went on calling with its conversation in front of him. The terminal
    /// reached him before the row did, and the row is seen when it arrives.
    func testAWaitThatComesToTheTerminalHeIsInIsSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        func attention(withOwnerAt owner: String) throws -> SessionAttention? {
            let files = MutableMetadataPerProcess(byPID: backgroundFiles(
                parkedAt: parked, windowShows: nil, job: .working, jobSaidAt: now.addingTimeInterval(-10)
            ))
            let traces = ViewerTraces(workers: roster(paint: nil))
            let tracker = backgroundTracker(
                files: files, viewers: traces,
                arguments: CountingArgumentReader(models: [:], subcommands: [86: ["attach", "975e0f1b"]])
            )
            func row(after seconds: TimeInterval, viewers: [ProcessSnapshot] = []) throws -> TrackedAgentSession {
                try XCTUnwrap(tracker.reconcile(
                    processes: backgroundMachine(window: false, viewers: viewers), events: [],
                    now: now.addingTimeInterval(seconds)
                ).sessions.first { $0.rootIdentity.pid == 72 })
            }
            XCTAssertEqual(try row(after: 0).state, .working)
            files.set(backgroundFiles(
                parkedAt: parked, windowShows: nil, jobSaidAt: now.addingTimeInterval(4)
            ))
            _ = try row(after: 5)
            let calling = try row(after: 30)
            XCTAssertEqual(calling.state, .waitingInput)
            XCTAssertEqual(calling.attention, .unseen)
            XCTAssertNil(calling.tty)

            XCTAssertFalse(tracker.setOwnerTerminal(owner, at: now.addingTimeInterval(31)), "nothing is shown there yet")
            traces.set(records: [trace(of: 86, surface: .attach, paint: nil)])
            let opened = try row(after: 35, viewers: attachViewer)
            XCTAssertEqual(opened.tty, "ttys040")
            XCTAssertEqual(opened.waitingSince, calling.waitingSince, "seeing does not restart the episode")
            return opened.attention
        }

        XCTAssertEqual(try attention(withOwnerAt: "ttys040"), .seen)
        XCTAssertEqual(try attention(withOwnerAt: "ttys050"), .unseen, "a tab he is not in")
    }

    /// A turn can begin and end between two scans, and the file is then at
    /// rest both times it is read. The time of the rest is what moved: this is
    /// not the rest he was shown, and the row he had seen calls him again.
    func testAQuietBackgroundSessionThatTookATurnNobodySawCallsHim() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(parkedAt: parked))
        let tracker = backgroundTracker(files: files)
        let now = parked.addingTimeInterval(86_400)
        let alone = backgroundMachine(window: false)
        func row(after seconds: TimeInterval) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: alone, events: [], now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 })
        }
        let rest = try row(after: 0)
        XCTAssertEqual(rest.attention, .seen)
        XCTAssertEqual(try row(after: 5).attention, .seen)

        files.set(backgroundFiles(parkedAt: parked, jobSaidAt: now.addingTimeInterval(8)))
        let news = try row(after: 10)
        XCTAssertEqual(news.id, rest.id, "the same row, told something new")
        XCTAssertEqual(news.state, .waitingInput)
        XCTAssertEqual(news.attention, .unseen)
        XCTAssertEqual(news.waitingSince, now.addingTimeInterval(8))
        XCTAssertEqual(try row(after: 15).attention, .unseen)

        XCTAssertTrue(tracker.acknowledgeSession(id: news.id))
        XCTAssertEqual(try row(after: 20).attention, .seen)
        XCTAssertEqual(try row(after: 25).attention, .seen, "the rest he has seen is not news a second time")
    }

    /// Quiet is not still: the conversation goes to work — a wake-up it set
    /// itself, a prompt from his phone — and its row says so from the first
    /// scan that reads it so.
    func testAQuietBackgroundSessionGoingToWorkIsARow() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(parkedAt: parked))
        let tracker = backgroundTracker(files: files)
        let now = parked.addingTimeInterval(86_400)
        func scan(_ processes: [ProcessSnapshot], after seconds: TimeInterval) -> SessionDelta {
            tracker.reconcile(processes: processes, events: [], now: now.addingTimeInterval(seconds))
        }
        XCTAssertEqual(scan(backgroundMachine(window: false), after: 0).sessions.map(\.rootIdentity.pid), [61, 72])

        // The agent updated itself meanwhile and deleted the version the
        // conversation runs from: a process with no path is known only by
        // having been known, and the quiet one is known by its row.
        files.set(backgroundFiles(parkedAt: parked, job: .working, jobSaidAt: now.addingTimeInterval(4)))
        let delta = scan(backgroundMachine(window: false, startsACodex: true, versionIsGone: true), after: 5)

        let job = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(job.state, .working)
        XCTAssertEqual(job.stateSource, .agentFile)
        XCTAssertEqual(job.name, "enarche")
        XCTAssertNil(job.attention)
        let child = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 77 })
        XCTAssertEqual(child.parentSessionID, job.id)
    }

    /// A question is not a turn that ended. The conversation is blocked until
    /// he answers, and having seen the row is not an answer.
    func testABackgroundSessionThatAsksIsARowThoughHeHasSeenIt() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(
            byPID: backgroundFiles(parkedAt: parked, jobAsks: true)
        ))
        let now = parked.addingTimeInterval(86_400)
        let alone = backgroundMachine(window: false)
        func row(after seconds: TimeInterval) -> TrackedAgentSession? {
            tracker.reconcile(processes: alone, events: [], now: now.addingTimeInterval(seconds))
                .sessions.first { $0.rootIdentity.pid == 72 }
        }

        let asked = try XCTUnwrap(row(after: 0), "first seen asking, and a row at once")
        XCTAssertEqual(asked.state, .waitingInput)
        XCTAssertEqual(asked.attention, .unseen)
        XCTAssertTrue(tracker.acknowledgeSession(id: asked.id))
        for seconds in [5.0, 10, 600] {
            XCTAssertEqual(try XCTUnwrap(row(after: seconds)).attention, .seen, "\(seconds)")
        }
    }

    /// A quiet conversation answers for no identifier. Left in the count, it
    /// would stand beside a window that resumed the same session, and an
    /// identifier two processes name reaches neither. Its row stays, at rest.
    func testAQuietBackgroundSessionTakesNoEventsFromTheSessionBesideIt() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        var said = backgroundFiles(parkedAt: parked, windowShows: nil)
        said[60] = AgentSessionMetadata(
            name: "enarche", reportedState: .waitingInput, stateReportedAt: parked,
            sessionIDs: ["job-session"]
        )
        let tracker = backgroundTracker(
            files: MetadataPerProcess(byPID: said), viewers: ViewerTraces(workers: roster())
        )
        let now = parked.addingTimeInterval(86_400)
        _ = tracker.reconcile(processes: backgroundMachine(), events: [], now: now)

        let delta = tracker.reconcile(
            processes: backgroundMachine(),
            events: [HookEvent(
                vendor: .claude, event: "PreToolUse", sessionID: "job-session",
                cwdBasename: "enarche", timestamp: now.addingTimeInterval(4)
            )],
            now: now.addingTimeInterval(5)
        )

        XCTAssertEqual(delta.sessions.map(\.rootIdentity.pid), [60, 61, 72])
        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 60 })
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.stateSource, .hook)
        let quiet = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(quiet.state, .waitingInput)
        XCTAssertEqual(quiet.stateSource, .agentFile)
        XCTAssertNil(quiet.lastHookEventAt)
    }

    /// Nobody else naming its session, a quiet conversation takes its own
    /// events: the prompt he sends it from `claude agents` puts its row to
    /// work before the file says so.
    func testAQuietBackgroundSessionTakesTheEventsOfItsOwnSession() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let now = parked.addingTimeInterval(86_400)
        let alone = backgroundMachine(window: false)
        _ = tracker.reconcile(processes: alone, events: [], now: now)

        let delta = tracker.reconcile(
            processes: alone,
            events: [HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "job-session",
                cwdBasename: "enarche", timestamp: now.addingTimeInterval(4)
            )],
            now: now.addingTimeInterval(5)
        )

        let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.stateSource, .hook)
        XCTAssertNil(row.attention)
    }

    private func makeTracker(
        reportedStateFreshness: TimeInterval = 600,
        argumentClassifier: any EphemeralArgumentClassifying = NoEphemeralArgumentClassifier(),
        metadataReader: any AgentSessionMetadataReading = NoAgentSessionMetadataReader(),
        arguments: (any EphemeralArgumentReading)? = nil,
        configuredModels: any ConfiguredModelReading = NoConfiguredModelReader(),
        viewers: any ClaudeViewerReading = NoClaudeViewerReader(),
        consoleApplication: String? = nil,
        jobs: any ClaudeJobReading = NoClaudeJobReader()
    ) -> SessionTracker {
        let codexPath = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        let claudePath = "/Users/example/.local/share/claude/versions/2.1.237"
        let recognizer = AgentRecognizer(
            pathResolver: SessionPathResolver(),
            signatureProvider: SessionSignatureProvider(signatures: [
                codexPath: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                "/trusted/codex": ExecutableSignature(
                    identifier: "codex",
                    teamIdentifier: "2DC432GLL2"
                ),
                claudePath: ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
            ]),
            argumentClassifier: argumentClassifier
        )
        return SessionTracker(
            recognizer: recognizer,
            metadataReader: metadataReader,
            arguments: arguments ?? CountingArgumentReader(models: [:]),
            configuredModels: configuredModels,
            viewers: viewers,
            jobs: jobs,
            consoleApplication: consoleApplication,
            monitoredUID: 501,
            reportedStateFreshness: reportedStateFreshness
        )
    }

    private func hookEvent(
        name: String,
        sessionID: String,
        timestamp: Date
    ) -> HookEvent {
        HookEvent(
            vendor: .codex,
            event: name,
            sessionID: sessionID,
            cwdBasename: "project",
            timestamp: timestamp
        )
    }

    /// `kj` started `agy -p`, the run parked on a long command of its own, and
    /// its `Stop` called the owner twice in three minutes to a session only
    /// `kj` could answer (2026-09-25). agy publishes what it is through its
    /// lock, and that word carries no origin at all, so it must not outvote the
    /// command line; the command line is read once, with the model.
    func testAnAgyRunStartedToPrintIsAProgramsSessionThoughItsLockSaysNothing() throws {
        let path = "/Users/example/.local/bin/agy"
        let reader = CountingArgumentReader(models: [:], prints: [42])
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: SessionSignatureProvider(signatures: [
                    path: ExecutableSignature(identifier: "cli", teamIdentifier: "EQHXZ8M8AV"),
                ]),
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(
                    name: nil,
                    reportedState: nil,
                    sessionID: "0913b276-2577-43fc-b271-0857a192ecfa"
                )
            ),
            arguments: reader,
            monitoredUID: 501
        )
        func agy(pid: Int32) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: 100, uid: 501),
                parentPID: 1,
                resolvedExecutablePath: path,
                cwd: testTemporaryRoot + "/k5t9stand-agy/clone",
                cpuPercent: MachineCPUShare(percent: 1),
                residentBytes: 1_024,
                basename: "agy"
            )
        }
        let start = Date(timeIntervalSince1970: 1_777_000_400)

        var sessions: [TrackedAgentSession] = []
        for tick in 0..<3 {
            sessions = tracker.reconcile(
                processes: [agy(pid: 42), agy(pid: 43)],
                events: [],
                now: start.addingTimeInterval(Double(tick) * 5)
            ).sessions
        }

        let byPID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.rootIdentity.pid, $0) })
        XCTAssertEqual(try XCTUnwrap(byPID[42]).origin, .program)
        XCTAssertEqual(try XCTUnwrap(byPID[43]).origin, .owner, "an interactive agy is his")
        XCTAssertEqual(reader.reads(of: 42), 1)
    }

    /// The owner runs one login per alias and moves a project between them when
    /// a limit runs out, so the row says which one a claude session signs in
    /// with. The variable is Claude's and every child inherits it: a codex that
    /// session started carries the same word and signs in with nothing of it.
    /// Read once, with the model — the environment a process started with does
    /// not change.
    func testAClaudeSessionSaysWhichAccountItSignsInWith() throws {
        let c1 = ClaudeLogin(storage: "/Users/owner/.claude-auth-1")
        let reader = CountingArgumentReader(models: [:], logins: [42: c1, 43: c1])
        let tracker = makeTracker(arguments: reader)
        let start = Date(timeIntervalSince1970: 1_777_000_400)

        var sessions: [TrackedAgentSession] = []
        for tick in 0..<3 {
            sessions = tracker.reconcile(
                processes: [
                    claudeSnapshot(pid: 42),
                    plainSnapshot(pid: 50, parentPID: 42),
                    agentSnapshot(pid: 43, parentPID: 50),
                    claudeSnapshot(pid: 44),
                ],
                events: [],
                now: start.addingTimeInterval(Double(tick) * 5)
            ).sessions
        }

        let byPID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.rootIdentity.pid, $0) })
        XCTAssertEqual(try XCTUnwrap(byPID[42]).accountSlot, "c1")
        XCTAssertNil(try XCTUnwrap(byPID[43]).accountSlot, "codex does not sign in with it")
        XCTAssertNil(try XCTUnwrap(byPID[44]).accountSlot, "a plain claude says nothing")
        XCTAssertEqual(reader.reads(of: 42), 1)
    }

    /// agy sends neither a directory nor a name of its own: its hook payload
    /// carries a conversation and nothing else this may read. What ties the two
    /// together is the process's own word — the lock it holds open, read by
    /// `AgyConversationReader` and handed here as the published identifier.
    func testAnAgyEventWithNoDirectoryFindsItsProcessByTheConversationItNames() throws {
        let path = "/Users/example/.local/bin/agy"
        let tracker = SessionTracker(
            recognizer: AgentRecognizer(
                pathResolver: SessionPathResolver(),
                signatureProvider: SessionSignatureProvider(signatures: [
                    path: ExecutableSignature(identifier: "cli", teamIdentifier: "EQHXZ8M8AV"),
                ]),
                argumentClassifier: NoEphemeralArgumentClassifier()
            ),
            metadataReader: FixedSessionMetadataReader(
                metadata: AgentSessionMetadata(
                    name: nil,
                    reportedState: nil,
                    sessionID: "f4269583-6961-4e8b-b796-8ad3ceaddaa2"
                )
            ),
            monitoredUID: 501
        )
        let now = Date(timeIntervalSince1970: 1_777_000_400)
        let process = ProcessSnapshot(
            identity: ProcessIdentity(pid: 42, startTime: 100, uid: 501),
            parentPID: 1,
            resolvedExecutablePath: path,
            cwd: "/Users/example/project",
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 1_024,
            basename: "agy"
        )
        func event(_ name: String, conversation: String, at moment: Date) -> HookEvent {
            HookEvent(
                vendor: .agy,
                event: name,
                sessionID: conversation,
                cwdBasename: "",
                timestamp: moment
            )
        }

        let working = tracker.reconcile(
            processes: [process],
            events: [event(
                "PreInvocation",
                conversation: "f4269583-6961-4e8b-b796-8ad3ceaddaa2",
                at: now
            )],
            now: now.addingTimeInterval(1)
        )

        let session = try XCTUnwrap(working.sessions.first)
        XCTAssertEqual(session.vendor, .agy)
        XCTAssertEqual(session.state, .working, "a model being called is the turn beginning")
        XCTAssertEqual(session.stateSource, .hook)

        // agy has no guard to send a turn back: its stop is shown at once,
        // with no second for a word that never comes.
        let waiting = tracker.reconcile(
            processes: [process],
            events: [event(
                "Stop",
                conversation: "f4269583-6961-4e8b-b796-8ad3ceaddaa2",
                at: now.addingTimeInterval(2)
            )],
            now: now.addingTimeInterval(2.5)
        )

        XCTAssertEqual(try XCTUnwrap(waiting.sessions.first).state, .waitingInput)

        let stranger = tracker.reconcile(
            processes: [process],
            events: [event(
                "PreInvocation",
                conversation: "9842e147-fe9f-4252-b758-800db9fe11dd",
                at: now.addingTimeInterval(2 + SessionTracker.waitingConfirmationDelay + 2)
            )],
            now: now.addingTimeInterval(2 + SessionTracker.waitingConfirmationDelay + 3)
        )

        XCTAssertEqual(
            try XCTUnwrap(stranger.sessions.first).state,
            .waitingInput,
            "another conversation's event is not this session's, empty directory or not"
        )
    }

    /// The six `codex app-server` processes on the owner's machine were idle for
    /// days and held sleep the whole time. A service run of the agent must reach
    /// neither the session list nor the sleep count.
    func testAServiceRunOfTheAgentHoldsNoSleep() {
        let tracker = makeTracker(argumentClassifier: ServiceArgumentClassifier())

        let delta = tracker.reconcile(
            processes: [agentSnapshot()],
            events: [],
            now: Date(timeIntervalSince1970: 1_777_000_400)
        )

        XCTAssertTrue(delta.sessions.isEmpty)
    }

    private func agentSnapshot(
        pid: Int32 = 42,
        startTime: UInt64 = 100,
        cpuPercent: MachineCPUShare = MachineCPUShare(percent: 3),
        tty: String? = nil,
        ttyLeader: Int32? = nil,
        parentPID: Int32 = 1
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: 501),
            parentPID: parentPID,
            resolvedExecutablePath: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            cwd: "/Users/example/project",
            cpuPercent: cpuPercent,
            residentBytes: 1_024,
            basename: "codex",
            tty: tty,
            ttyLeader: ttyLeader
        )
    }

    /// A session of the other vendor, for the cases that need two of them at
    /// once: the one that started the work and the one that is doing it.
    private func claudeSnapshot(
        pid: Int32,
        parentPID: Int32 = 1,
        tty: String? = nil
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: 100, uid: 501),
            parentPID: parentPID,
            resolvedExecutablePath: "/Users/example/.local/share/claude/versions/2.1.237",
            cwd: "/Users/example/monorepo",
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 1_024,
            basename: "claude",
            tty: tty
        )
    }

    /// Something in the tree that is not an agent: a shell, a terminal's login.
    /// Only its pid, its parent and its terminal matter here.
    private func plainSnapshot(
        pid: Int32,
        parentPID: Int32,
        tty: String? = nil,
        basename: String = "zsh"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: 100, uid: 501),
            parentPID: parentPID,
            resolvedExecutablePath: "/bin/\(basename)",
            cwd: "/Users/example",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename,
            tty: tty
        )
    }
}

private struct ReusedPIDFixture: Decodable {
    let scans: [[ProcessSnapshot]]
}

private func decodeSessionFixture<Value: Decodable>(_ name: String) throws -> Value {
    let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/process-snapshots")
    let data = try Data(contentsOf: fixtures.appendingPathComponent("\(name).json"))
    return try JSONDecoder().decode(Value.self, from: data)
}

private struct SessionPathResolver: ExecutablePathResolving {
    func resolveExecutablePath(_ path: String) -> String? {
        path
    }
}

private struct SessionSignatureProvider: ExecutableSignatureProviding {
    let signatures: [String: ExecutableSignature]

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        signatures[path]
    }
}

private final class MutableSessionSignatureProvider: ExecutableSignatureProviding,
    @unchecked Sendable {
    private let lock = NSLock()
    private let signature: ExecutableSignature
    private var shouldFail = false

    init(signature: ExecutableSignature) {
        self.signature = signature
    }

    var fail: Bool {
        get { lock.withLock { shouldFail } }
        set { lock.withLock { shouldFail = newValue } }
    }

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        try lock.withLock {
            if shouldFail { throw SessionRecognitionFixtureError.signatureUnavailable }
            return signature
        }
    }
}

private enum SessionRecognitionFixtureError: LocalizedError {
    case signatureUnavailable

    var errorDescription: String? {
        "Signature service unavailable."
    }
}

private final class SessionHookRecordingTransport: HookBridgeTransport {
    private(set) var frames: [Data] = []

    func send(_ frame: Data) throws {
        frames.append(frame)
    }
}

/// Codex's shared server where the case puts one, and a session everywhere else.
private struct SharedServerClassifier: EphemeralArgumentClassifying {
    let pids: Set<Int32>

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(
            vendor: nil, invocation: pids.contains(identity.pid) ? .sharedServer : .session
        )
    }
}

/// What each process was started as, where a case needs more than one answer
/// on the same machine, and a session everywhere else.
private struct InvocationPerProcess: EphemeralArgumentClassifying {
    let invocations: [Int32: AgentInvocation]

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: invocations[identity.pid] ?? .session)
    }
}

private struct ServiceArgumentClassifier: EphemeralArgumentClassifying {
    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: .service)
    }
}


/// A session file that changes between ticks, the way the real one does.
private final class ScriptedSessionMetadataReader: AgentSessionMetadataReading, @unchecked Sendable {
    private let lock = NSLock()
    private var current: AgentSessionMetadata?

    var metadata: AgentSessionMetadata? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        metadata
    }
}

/// A file per process, so a case can put two sessions in one directory and give
/// each the identifier its own events carry.
private struct MetadataPerProcess: AgentSessionMetadataReading {
    let byPID: [pid_t: AgentSessionMetadata]

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        byPID[identity.pid]
    }
}

/// A file per process that can vanish between ticks, the way an agent's own
/// file goes when the agent leaves.
private final class ScriptedMetadataPerProcess: AgentSessionMetadataReading, @unchecked Sendable {
    private let lock = NSLock()
    private var byPID: [pid_t: AgentSessionMetadata]

    init(byPID: [pid_t: AgentSessionMetadata]) {
        self.byPID = byPID
    }

    func remove(pid: pid_t) {
        _ = lock.withLock { byPID.removeValue(forKey: pid) }
    }

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        lock.withLock { byPID[identity.pid] }
    }
}

/// A file per process that a case rewrites between ticks.
private final class MutableMetadataPerProcess: AgentSessionMetadataReading, @unchecked Sendable {
    private let lock = NSLock()
    private var byPID: [pid_t: AgentSessionMetadata]

    init(byPID: [pid_t: AgentSessionMetadata]) {
        self.byPID = byPID
    }

    func set(_ files: [pid_t: AgentSessionMetadata]) {
        lock.withLock { byPID = files }
    }

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        lock.withLock { byPID[identity.pid] }
    }
}

/// The index codex names its threads in, where a case can rename a thread
/// between ticks.
private final class ThreadIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String: String]

    init(names: [String: String]) {
        self.names = names
    }

    func rename(_ thread: String, to name: String) {
        lock.withLock { names[thread] = name }
    }

    func name(of thread: String) -> String? {
        lock.withLock { names[thread] }
    }
}

/// Windows onto codex's shared server: processes that hold no thread of their
/// own, and the index that names the threads.
private struct SharedServerWindows: AgentSessionMetadataReading {
    let pids: Set<pid_t>
    let index: ThreadIndex
    var loaded: ServerThreads?
    /// The windows started with a folder of settings of their own.
    var folders: [pid_t: String] = [:]

    func settingsFolder(of identity: ProcessIdentity, vendor: AgentVendor) -> String? {
        folders[identity.pid]
    }

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        pids.contains(identity.pid)
            ? AgentSessionMetadata(
                name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true
            )
            : nil
    }

    func name(ofSession sessionID: String, vendor: AgentVendor) -> String? {
        index.name(of: sessionID)
    }

    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        guard vendor == .codex, let loaded else { return nil }
        return loaded.threads(askedAbout: servers)
    }
}

/// The windows onto the shared server a case has open: the owner closes one
/// and opens it again between cycles.
private final class WindowsOntoTheServer: @unchecked Sendable {
    private let lock = NSLock()
    private var closed: Set<pid_t> = []
    private let windows: Set<pid_t>

    init(_ windows: Set<pid_t>) {
        self.windows = windows
    }

    func close(_ pid: pid_t) { lock.withLock { _ = closed.insert(pid) } }
    func open(_ pid: pid_t) { lock.withLock { _ = closed.remove(pid) } }

    /// Whether the process [pid] is there: a window still open, or any
    /// process that is no window.
    func has(_ pid: pid_t) -> Bool {
        lock.withLock { !windows.contains(pid) || !closed.contains(pid) }
    }
}

/// The threads codex's shared server holds loaded, changed between cycles the
/// way `/new` changes them — nothing when the server cannot be asked — and the
/// servers the tracker asked about.
private final class ServerThreads: @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: [LoadedAgentThread]?
    private var asked: [[ProcessIdentity]] = []

    init(_ loaded: [LoadedAgentThread]?) {
        self.loaded = loaded
    }

    func set(_ threads: [LoadedAgentThread]?) {
        lock.withLock { loaded = threads }
    }

    func threads(askedAbout servers: [ProcessIdentity]) -> [LoadedAgentThread]? {
        lock.withLock {
            asked.append(servers)
            return loaded
        }
    }

    var askedAbout: [[ProcessIdentity]] {
        lock.withLock { asked }
    }
}

private struct FixedSessionMetadataReader: AgentSessionMetadataReading {
    let metadata: AgentSessionMetadata?

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        metadata
    }
}

/// Counts what it is asked, so a case can say that a session's arguments are
/// read once rather than every tick.
private final class CountingArgumentReader: EphemeralArgumentReading, @unchecked Sendable {
    private let lock = NSLock()
    private let models: [Int32: String]
    private let prints: Set<Int32>
    private let logins: [Int32: ClaudeLogin]
    private let threads: [Int32: String]
    private let subcommands: [Int32: [String]]
    /// The processes whose environment the kernel hands over without a
    /// thread in it; one with a thread hands it over too.
    private let environments: Set<Int32>
    private var asked: [Int32: Int] = [:]

    init(
        models: [Int32: String],
        prints: Set<Int32> = [],
        logins: [Int32: ClaudeLogin] = [:],
        threads: [Int32: String] = [:],
        subcommands: [Int32: [String]] = [:],
        environments: Set<Int32> = []
    ) {
        self.models = models
        self.prints = prints
        self.logins = logins
        self.threads = threads
        self.subcommands = subcommands
        self.environments = environments
    }

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        lock.withLock { asked[identity.pid, default: 0] += 1 }
        let words = subcommands[identity.pid] ?? []
        return EphemeralArguments(
            first: words.first,
            second: words.count > 1 ? words[1] : nil,
            model: models[identity.pid],
            namesPrint: prints.contains(identity.pid),
            login: logins[identity.pid] ?? .unnamed,
            codexThreadID: threads[identity.pid],
            carriesEnvironment: threads[identity.pid] != nil || environments.contains(identity.pid)
        )
    }

    func reads(of pid: Int32) -> Int { lock.withLock { asked[pid] ?? 0 } }
}

/// What Claude Code's viewers say they show and what its supervisor runs, as
/// a case sets them between two cycles.
private final class ViewerTraces: ClaudeViewerReading, @unchecked Sendable {
    private let lock = NSLock()
    private var standing: [ClaudeViewerRecord]
    private var roster: [ClaudeWorker]

    init(records: [ClaudeViewerRecord] = [], workers: [ClaudeWorker] = []) {
        standing = records
        roster = workers
    }

    func set(records: [ClaudeViewerRecord]) { lock.withLock { standing = records } }

    func records() -> [ClaudeViewerRecord] { lock.withLock { standing } }
    func workers() -> [ClaudeWorker] { lock.withLock { roster } }
}

/// What `enarche` loaded when the supervisor brought it up: the mark the
/// roster keeps by its job, and the numbers every viewer that opens it writes.
private let enarcheLoaded = ClaudePaint(loaded: 212, inTranscript: 212, renderedAtFirstPaint: 40)

private struct FixedConfiguredModels: ConfiguredModelReading {
    let models: [AgentVendor: String]

    func model(for vendor: AgentVendor) -> String? { models[vendor] }
}

/// A question codex asked the owner while its turn goes on (task 403).
extension SessionTrackerTests {
    /// A world of one codex session at work and the questions its
    /// conversation holds open: each tick is a cycle, given the questions the
    /// helper read after the cycle before.
    private final class QuestionWorld {
        let tracker: SessionTracker
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let process: ProcessSnapshot
        var questions: [TimeInterval] = []
        private var id: String?

        init(tracker: SessionTracker, process: ProcessSnapshot) {
            self.tracker = tracker
            self.process = process
        }

        func at(_ second: TimeInterval) -> Date { base.addingTimeInterval(second) }

        func tick(_ second: TimeInterval, _ event: HookEvent? = nil) throws -> TrackedAgentSession {
            if let id {
                tracker.setOpenQuestions(questions.isEmpty ? [:] : [id: questions.map { (at: at($0), words: "q") }])
            }
            let session = try XCTUnwrap(tracker.reconcile(
                processes: [process], events: event.map { [$0] } ?? [], now: at(second)
            ).sessions.first)
            id = session.id
            return session
        }
    }

    private func questionWorld(tty: String? = nil) -> QuestionWorld {
        QuestionWorld(tracker: makeTracker(), process: agentSnapshot(tty: tty))
    }

    private func hook(_ world: QuestionWorld, _ name: String, _ second: TimeInterval) -> HookEvent {
        hookEvent(name: name, sessionID: "s", timestamp: world.at(second))
    }

    /// The question calls while the turn goes on, «Видел» answers it, and a
    /// question after one he saw calls again; a second one while the first
    /// still calls is the same call.
    func testACodexQuestionMidTurnCallsUntilSeenAndANewOneCallsAgain() throws {
        let world = questionWorld()
        XCTAssertNil(try world.tick(0, hook(world, "PreToolUse", 0)).askedMidTurnSince)
        world.questions = [2]
        let asked = try world.tick(5, hook(world, "PostToolUse", 4))
        XCTAssertEqual(asked.state, .working)
        XCTAssertEqual(asked.askedMidTurnSince, world.at(2))
        XCTAssertEqual(asked.attention, .unseen)

        world.questions = [2, 7]
        let second = try world.tick(10)
        XCTAssertEqual(second.askedMidTurnSince, world.at(2), "the same call: no second ring")
        XCTAssertEqual(second.attention, .unseen)

        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(2)))
        XCTAssertEqual(try world.tick(15).attention, .seen)
        XCTAssertEqual(try world.tick(20).attention, .seen, "seen stays seen")

        world.questions = [2, 7, 22]
        let third = try world.tick(25)
        XCTAssertEqual(third.askedMidTurnSince, world.at(22))
        XCTAssertEqual(third.attention, .unseen, "a question after the one he saw calls again")
    }

    /// «Видел» on the episode he saw leaves the one that came after it
    /// calling; without the beginning, as an older window asks, it marks any.
    func testSeeingAnEpisodeThatHasGoneOnLeavesTheNewOneCalling() throws {
        let world = questionWorld()
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.questions = [2]
        let asked = try world.tick(5)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(2)))
        world.questions = [2, 7]
        XCTAssertEqual(try world.tick(10).askedMidTurnSince, world.at(7))
        XCTAssertFalse(world.tracker.acknowledgeSession(id: asked.id, since: world.at(2)), "pressed on the old one")
        XCTAssertEqual(try world.tick(12).attention, .unseen)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id))
        XCTAssertEqual(try world.tick(14).attention, .seen)
    }

    /// The turn's end ends the question's call, and the wait calls then on
    /// its own; the owner's answer, which closes the question, ends it too.
    func testTheTurnsEndHandsTheCallToTheWait() throws {
        let world = questionWorld()
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.questions = [2]
        XCTAssertNotNil(try world.tick(5).askedMidTurnSince)
        let stopped = try world.tick(6 + SessionTracker.sentBackPairing, hook(world, "Stop", 6))
        XCTAssertEqual(stopped.state, .waitingInput)
        XCTAssertNil(stopped.askedMidTurnSince)
        XCTAssertEqual(stopped.attention, .unseen)
        XCTAssertEqual(stopped.waitingSince, world.at(6))
    }

    /// Ten minutes of a command with no hook take the row off work by the
    /// hooks' word, and the question stands (the design's first review).
    func testAQuestionHoldsThroughTenMinutesWithNoHook() throws {
        let world = questionWorld()
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.questions = [2]
        XCTAssertEqual(try world.tick(5).attention, .unseen)
        let later = try world.tick(700)
        XCTAssertEqual(later.stateSource, .process)
        XCTAssertEqual(later.askedMidTurnSince, world.at(2))
        XCTAssertEqual(later.attention, .unseen)
    }

    /// A tracker that has heard no hook of the session yet — a helper
    /// started again — does not call: it cannot tell a sleeping turn from one
    /// the owner cut with Esc. The session's first hook tells it.
    func testAQuestionCallsOnlyOnceTheTrackerHasHeardTheSession() throws {
        let world = questionWorld()
        world.questions = [2]
        _ = try world.tick(5)
        XCTAssertNil(try world.tick(10).askedMidTurnSince)
        let heard = try world.tick(15, hook(world, "PostToolUse", 14))
        XCTAssertEqual(heard.askedMidTurnSince, world.at(2))
        XCTAssertEqual(heard.attention, .unseen)
    }

    /// A wait for permission ends the episode, and the question it comes
    /// back to after it is one he has seen (the design's second review).
    func testAQuestionSeenBeforeAWaitForPermissionStaysSeenAfterIt() throws {
        let world = questionWorld()
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.questions = [2]
        let asked = try world.tick(5)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(2)))
        XCTAssertEqual(try world.tick(6).attention, .seen)
        _ = try world.tick(8, hook(world, "PermissionRequest", 8))
        let waiting = try world.tick(8 + SessionTracker.waitingConfirmationDelay + 1)
        XCTAssertEqual(waiting.state, .waitingPermission)
        XCTAssertNil(waiting.askedMidTurnSince)
        let back = try world.tick(30, hook(world, "PostToolUse", 29))
        XCTAssertEqual(back.askedMidTurnSince, world.at(2))
        XCTAssertEqual(back.attention, .seen, "the same question does not call twice")
    }

    /// A question asked while the owner sits in the session's terminal is
    /// seen as it is asked.
    func testAQuestionAskedWhileTheOwnerIsThereIsSeen() throws {
        let world = questionWorld(tty: "ttys041")
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.tracker.setOwnerTerminal("ttys041", at: world.at(1))
        world.questions = [2]
        XCTAssertEqual(try world.tick(5).attention, .seen)
    }
}

/// The review of task 403, round 1.
extension SessionTrackerTests {
    /// A visit sees the questions asked before it, not those after: two
    /// questions and a visit between them within one cycle leave the second
    /// calling (finding 3).
    func testAVisitBetweenTwoQuestionsLeavesTheSecondCalling() throws {
        let tracker = makeTracker()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let process = agentSnapshot(tty: "ttys041")
        var id: String?
        func tick(_ second: TimeInterval, _ questions: [TimeInterval], hook: String? = nil) throws -> TrackedAgentSession {
            if let id { tracker.setOpenQuestions(questions.isEmpty ? [:] : [id: questions.map {
                (at: base.addingTimeInterval($0), words: "q\($0)")
            }]) }
            let session = try XCTUnwrap(tracker.reconcile(
                processes: [process],
                events: hook.map { [hookEvent(name: $0, sessionID: "s", timestamp: base.addingTimeInterval(second))] } ?? [],
                now: base.addingTimeInterval(second)
            ).sessions.first)
            id = session.id
            return session
        }
        _ = try tick(0, [], hook: "PreToolUse")
        _ = try tick(1, [])
        tracker.setOwnerTerminal("ttys041", at: base.addingTimeInterval(5))
        tracker.setOwnerTerminal(nil, at: base.addingTimeInterval(6))
        let asked = try tick(10, [2, 8])
        XCTAssertEqual(asked.askedMidTurnSince, base.addingTimeInterval(8), "the one after the visit begins it")
        XCTAssertEqual(asked.attention, .unseen)
        XCTAssertEqual(asked.askedMidTurnText, "q8.0")
    }
}

/// A turn Claude Code ended on a question to the owner while its work goes on
/// (task 434): `saqlume#422` on 2026-12-21 ended its turn asking «Какой из
/// ответов записать в планку?» with a subagent out, its job said `blocked`,
/// and the row said «ждёт ввода» over the work. The row says the work and
/// calls with the question, as a question codex asks mid-turn does (task 403).
extension SessionTrackerTests {
    /// One session whose job file the case writes between cycles.
    private final class BlockedWorld {
        let tracker: SessionTracker
        let jobs: FixtureClaudeJobReader
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let process: ProcessSnapshot

        init(tracker: SessionTracker, jobs: FixtureClaudeJobReader, process: ProcessSnapshot) {
            self.tracker = tracker
            self.jobs = jobs
            self.process = process
        }

        func at(_ second: TimeInterval) -> Date { base.addingTimeInterval(second) }

        func job(
            _ word: String,
            at second: TimeInterval,
            out kinds: [String],
            detail: String? = "Какой из ответов записать в планку?",
            workOut: Bool? = nil
        ) {
            jobs.set([ClaudeJob(
                id: "19826431",
                name: "saqlume#422",
                cwd: "/Users/example/project",
                state: word,
                updatedAt: at(second),
                sessionID: "s",
                inFlight: kinds,
                nothingOut: kinds.isEmpty && workOut == false,
                detail: detail,
                workOut: workOut
            )])
        }

        func event(_ name: String, _ second: TimeInterval, subagent: String? = nil) -> HookEvent {
            HookEvent(
                vendor: .codex,
                event: name,
                sessionID: "s",
                cwdBasename: "project",
                timestamp: at(second),
                subagentID: subagent
            )
        }

        func tick(_ second: TimeInterval, _ events: [HookEvent] = []) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(processes: [process], events: events, now: at(second)).sessions.first)
        }
    }

    private func blockedWorld(tty: String? = nil) -> BlockedWorld {
        let reader = ScriptedSessionMetadataReader()
        let jobs = FixtureClaudeJobReader()
        // The session file of a job in the background is not written again
        // once the job runs: its last word is the turn before.
        reader.metadata = AgentSessionMetadata(
            name: "saqlume#422",
            reportedState: .working,
            stateReportedAt: Date(timeIntervalSince1970: 1_777_000_400 - 6_000),
            sessionIDs: [],
            jobID: "19826431"
        )
        return BlockedWorld(
            tracker: makeTracker(metadataReader: reader, jobs: jobs),
            jobs: jobs,
            process: agentSnapshot(tty: tty)
        )
    }

    /// A subagent out: «Работают субагенты», the question calls from the
    /// stop with the job's words, «Видел» answers it, and the session at work
    /// again ends it.
    func testABlockedJobWithASubagentOutWorksAndCallsWithItsQuestion() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("blocked", at: 10.02, out: ["local_agent"])
        let asked = try world.tick(12, [world.event("Stop", 10)])
        XCTAssertEqual(asked.state, .runningSubagents)
        XCTAssertEqual(asked.stateSource, .agentFile)
        XCTAssertNil(asked.waitingSince, "the row is at work")
        XCTAssertEqual(asked.askedMidTurnSince, world.at(10), "the question is the stop's")
        XCTAssertEqual(asked.askedMidTurnText, "Какой из ответов записать в планку?")
        XCTAssertEqual(asked.attention, .unseen)

        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(10)))
        XCTAssertEqual(try world.tick(17).attention, .seen)

        world.job("working", at: 40, out: [])
        let back = try world.tick(42, [world.event("UserPromptSubmit", 40)])
        XCTAssertEqual(back.state, .working)
        XCTAssertNil(back.askedMidTurnSince, "at work again, it asks nothing")
        XCTAssertNil(back.attention)
    }

    /// A shell out: «Фоновая задача» with the question, and the job's own
    /// call stays silent — past ten minutes with no hook and past the half
    /// hour, one call stands.
    func testABlockedJobWithAShellOutCallsOnceThroughAnHourWithNoHook() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("blocked", at: 10.02, out: ["local_bash"])
        let asked = try world.tick(12, [world.event("Stop", 10)])
        XCTAssertEqual(asked.state, .backgroundJob)
        XCTAssertEqual(asked.askedMidTurnSince, world.at(10))
        XCTAssertNil(asked.jobHeldSince, "the question calls, not the job")
        XCTAssertEqual(asked.attention, .unseen)
        for second in [300.0, 700, 1_900, 3_600] {
            let later = try world.tick(second)
            XCTAssertEqual(later.state, .backgroundJob, "at \(second) s")
            XCTAssertEqual(later.askedMidTurnSince, world.at(10), "at \(second) s")
            XCTAssertNil(later.jobHeldSince, "at \(second) s")
            XCTAssertFalse(later.jobAsksOutLoud, "at \(second) s")
            XCTAssertEqual(later.attention, .unseen, "at \(second) s")
        }
    }

    /// The same silence under a job that works with no question: the stop
    /// does not go stale under it, and the row does not fall back on the
    /// session file's word from before the stop.
    func testAJobWorkingAfterTheStopHoldsThroughTenMinutesWithNoHook() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("working", at: 10.02, out: ["local_bash"])
        XCTAssertEqual(try world.tick(12, [world.event("Stop", 10)]).state, .backgroundJob)
        let later = try world.tick(700)
        XCTAssertEqual(later.state, .backgroundJob)
        XCTAssertEqual(later.stateSource, .agentFile)
        XCTAssertNil(later.askedMidTurnSince)
    }

    /// `blocked` with no work it names, or written before the stop, is the
    /// owner's move as before.
    func testABlockedJobWithNoWorkOrFromBeforeTheStopWaits() throws {
        for (kinds, written, why) in [
            ([String](), 10.02, "no work out"),
            (["local_agent"], -30, "the turn before the stop"),
        ] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0)])
            world.job("blocked", at: written, out: kinds)
            let waiting = try world.tick(12, [world.event("Stop", 10)])
            XCTAssertEqual(waiting.state, .waitingInput, why)
            XCTAssertNil(waiting.askedMidTurnSince, why)
        }
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("blocked", at: 10.02, out: [], workOut: nil)
        XCTAssertEqual(
            try world.tick(12, [world.event("Stop", 10)]).state, .waitingInput,
            "a file with no `inFlight` names no work"
        )
    }

    /// The owner in the window that shows the background session at its
    /// stop saw the question.
    func testABlockedJobsQuestionAskedWhileTheOwnerIsThereIsSeen() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let now = parked.addingTimeInterval(86_400)
        let files = MutableMetadataPerProcess(byPID: backgroundFiles(
            parkedAt: parked, job: .working, jobSaidAt: parked.addingTimeInterval(86_390)
        ))
        let jobs = FixtureClaudeJobReader()
        let tracker = backgroundTracker(files: files, jobs: jobs)
        func row(_ second: TimeInterval, _ events: [String: TimeInterval] = [:]) throws -> TrackedAgentSession {
            try XCTUnwrap(tracker.reconcile(
                processes: backgroundMachine(),
                events: events.map { name, at in
                    HookEvent(
                        vendor: .claude, event: name, sessionID: "job-session", cwdBasename: "enarche",
                        timestamp: now.addingTimeInterval(at)
                    )
                },
                now: now.addingTimeInterval(second)
            ).sessions.first { $0.rootIdentity.pid == 72 })
        }
        _ = try row(0, ["PreToolUse": 0])
        tracker.setOwnerTerminal("ttys004", at: now.addingTimeInterval(1))
        jobs.set([ClaudeJob(
            id: "975e0f1b", name: "enarche", cwd: "/Users/example/enarche", state: "blocked",
            updatedAt: now.addingTimeInterval(10.02), sessionID: "job-session",
            inFlight: ["local_agent"], detail: "Какой из ответов записать в планку?"
        )])
        let asked = try row(12, ["Stop": 10])
        XCTAssertEqual(asked.state, .runningSubagents)
        XCTAssertEqual(asked.askedMidTurnSince, now.addingTimeInterval(10))
        XCTAssertEqual(asked.attention, .seen)
    }

    /// A stop the hooks read with subagents out is a stop all the same:
    /// subagents alone say «Работают субагенты», a shell beside them
    /// «Фоновая задача», and the last subagent back ends the question (the
    /// design's review, round 1, finding 1).
    func testAStopWithSubagentsTheHooksSawOutTakesTheJobsQuestion() throws {
        for (kinds, shown) in [
            (["local_agent"], AgentSessionState.runningSubagents),
            (["local_agent", "local_bash"], .backgroundJob),
        ] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0), world.event("SubagentStart", 5, subagent: "a")])
            world.job("blocked", at: 10.02, out: kinds)
            let asked = try world.tick(12, [world.event("Stop", 10)])
            XCTAssertEqual(asked.state, shown, "\(kinds)")
            XCTAssertEqual(asked.askedMidTurnSince, world.at(10), "\(kinds)")
            XCTAssertEqual(asked.attention, .unseen, "\(kinds)")
            // The subagent works on with its tools: its words are its own,
            // and the main agent's stop and question stand (the review of
            // the code, round 1, finding 1).
            let tooling = try world.tick(22, [
                world.event("PreToolUse", 15, subagent: "a"),
                world.event("PostToolUse", 20, subagent: "a"),
            ])
            XCTAssertEqual(tooling.state, shown, "\(kinds)")
            XCTAssertEqual(tooling.askedMidTurnSince, world.at(10), "\(kinds)")
            XCTAssertEqual(tooling.attention, .unseen, "\(kinds)")
            let back = try world.tick(32, [world.event("SubagentStop", 30, subagent: "a")])
            XCTAssertEqual(back.state, .working, "\(kinds)")
            XCTAssertNil(back.askedMidTurnSince, "\(kinds)")
        }
    }

    /// The work gone and the question still open: the wait begins at the
    /// stop, as the question did, so its banner is the question's; seen, it
    /// stays seen (the design's review, round 1, finding 2). A job that
    /// worked with no question begins its wait at the cycle, as before.
    func testTheWaitAfterTheWorkKeepsTheQuestionsStopAndItsSeenMark() throws {
        for seen in [false, true] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0)])
            world.job("blocked", at: 10.02, out: ["local_bash"])
            let asked = try world.tick(12, [world.event("Stop", 10)])
            if seen {
                XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(10)))
                XCTAssertEqual(try world.tick(17).attention, .seen)
            }
            world.job("blocked", at: 60, out: [], workOut: false)
            let waiting = try world.tick(62)
            XCTAssertEqual(waiting.state, .waitingInput)
            XCTAssertEqual(waiting.waitingSince, world.at(10), "seen: \(seen)")
            XCTAssertNil(waiting.askedMidTurnSince)
            XCTAssertEqual(waiting.attention, seen ? .seen : .unseen)
        }
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("working", at: 10.02, out: ["local_bash"])
        XCTAssertEqual(try world.tick(12, [world.event("Stop", 10)]).state, .backgroundJob)
        world.job("done", at: 60, out: [], workOut: false)
        let waiting = try world.tick(62)
        XCTAssertEqual(waiting.state, .waitingInput)
        XCTAssertEqual(waiting.waitingSince, world.at(62), "no question: the wait begins when it is shown")
    }
}

/// What a session said it waits for (task 529), as the row reads it.
extension SessionTrackerTests {
    private func said(
        _ whom: SessionWait.Whom, in world: BlockedWorld, at stop: TimeInterval = 10, until: TimeInterval? = nil,
        seen: Bool = false, carriedAt: TimeInterval? = nil, waker: Bool = false, timers: Bool = false,
        tasksOut: Bool = false
    ) -> [String: HeardWait] {
        var word = SessionWait(
            whom: whom, what: "Чего жду", saidAt: ExactMoment(world.at(stop - 1)), since: ExactMoment(world.at(stop)),
            carriedAt: carriedAt.map { ExactMoment(world.at($0)) }, term: nil, renewal: nil, basis: [], seen: false)
        word.seen = seen
        return [SessionTracker.waitKey(.codex, "S"): HeardWait(
            word: word, until: until.map(world.at), hasWaker: waker,
            timersOf: timers ? HookEvent.Process(world.process.identity) : nil, tasksOut: tasksOut)]
    }

    /// `own` over work that goes on calls nobody: neither by the job's
    /// `blocked`, nor by its half an hour.
    func testAnOwnWaitOverItsWorkCallsNobody() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("blocked", at: 10.02, out: ["local_bash"])
        world.tracker.setWaits(said(.own, in: world, until: 5_000))
        for second in [12.0, 300, 700, 1_900, 3_600] {
            let row = try world.tick(second, second == 12 ? [world.event("Stop", 10)] : [])
            XCTAssertEqual(row.state, .backgroundJob, "at \(second) s")
            XCTAssertNil(row.askedMidTurnSince, "at \(second) s")
            XCTAssertNil(row.jobHeldSince, "at \(second) s")
            XCTAssertFalse(row.jobAsksOutLoud, "at \(second) s")
            XCTAssertNil(row.attention, "at \(second) s")
            XCTAssertEqual(
                row.waiting, WaitMark(for: "own", what: "Чего жду", since: world.at(10), until: world.at(5_000)))
        }
    }

    /// The limit passed calls once, by the wait's beginning, and one he saw
    /// is not called again, in this tracker or the next.
    func testAnOwnWaitPastItsLimitCallsOnce() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.job("working", at: 10.02, out: ["local_bash"])
        world.tracker.setWaits(said(.own, in: world, until: 60))
        XCTAssertNil(try world.tick(12, [world.event("Stop", 10)]).attention)
        let late = try world.tick(62)
        XCTAssertEqual(late.waiting?.overdue, true)
        XCTAssertEqual(late.attention, .unseen)
        XCTAssertEqual(world.tracker.waitsSeen, [:])
        XCTAssertFalse(world.tracker.acknowledgeSession(id: late.id, since: world.at(300)))
        XCTAssertTrue(world.tracker.acknowledgeSession(id: late.id, since: world.at(10)))
        XCTAssertEqual(world.tracker.waitsSeen, ["codex:s": world.at(10)])
        XCTAssertEqual(try world.tick(67).attention, .seen)

        let next = blockedWorld()
        next.job("working", at: 10.02, out: ["local_bash"])
        next.tracker.setWaits(said(.own, in: next, until: 60, seen: true))
        XCTAssertEqual(try next.tick(72, [next.event("Stop", 10)]).attention, .seen)
    }

    /// With no work of its own out, a review, a queue or a timer holds the
    /// quiet; once nothing is left to wake the session it calls, though the
    /// owner looked at the quiet row before.
    func testAnOwnWaitCallsWhenNothingIsLeftToWakeIt() throws {
        for timers in [false, true] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0)])
            world.tracker.setWaits(said(.own, in: world, waker: !timers, timers: timers))
            let quiet = try world.tick(12, [world.event("Stop", 10)])
            XCTAssertEqual(quiet.state, .waitingInput)
            XCTAssertNil(quiet.attention)
            XCTAssertEqual(quiet.waiting?.isOwn, true)
            world.tracker.setOwnerTerminal("ttys009", at: world.at(20))
            world.tracker.setOwnerTerminal(nil, at: world.at(21))
            XCTAssertNil(try world.tick(700).attention)
            world.tracker.setWaits(said(.own, in: world))
            let calling = try world.tick(705)
            XCTAssertNil(calling.waiting)
            XCTAssertEqual(calling.attention, .unseen)
            XCTAssertEqual(calling.waitingSince, world.at(705))
        }
    }

    /// A turn another hook sent back leaves the session's file as it was: the
    /// tasks its `Stop` named hold the quiet for a minute, no longer, and a
    /// file written since is believed over them.
    func testTheTasksOfAStopHoldTheQuietUntilTheFileSpeaks() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.tracker.setWaits(said(.own, in: world, tasksOut: true))
        let quiet = try world.tick(12, [world.event("Stop", 10)])
        XCTAssertEqual(quiet.state, .waitingInput)
        XCTAssertNil(quiet.attention)
        XCTAssertEqual(quiet.waiting?.isOwn, true)
        XCTAssertNil(try world.tick(69).attention)
        let calling = try world.tick(71)
        XCTAssertEqual(calling.attention, .unseen)
        XCTAssertNil(calling.waiting)

        let reader = ScriptedSessionMetadataReader()
        let idle = BlockedWorld(
            tracker: makeTracker(metadataReader: reader), jobs: FixtureClaudeJobReader(), process: agentSnapshot())
        reader.metadata = AgentSessionMetadata(
            name: nil, reportedState: .working, stateReportedAt: idle.at(-5), sessionIDs: [])
        _ = try idle.tick(0, [idle.event("PreToolUse", 0)])
        reader.metadata = AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: idle.at(10.02), sessionIDs: [])
        idle.tracker.setWaits(said(.own, in: idle, tasksOut: true))
        XCTAssertEqual(try idle.tick(12, [idle.event("Stop", 10)]).attention, .unseen)
    }

    func testAnOwnWaitWithNothingToWakeItIsNoWord() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.tracker.setWaits(said(.own, in: world))
        let row = try world.tick(12, [world.event("Stop", 10)])
        XCTAssertEqual(row.state, .waitingInput)
        XCTAssertEqual(row.attention, .unseen)
        XCTAssertNil(row.waiting)
    }

    /// `owner` over work calls with the session's words, whatever the job
    /// says, and the wait after the work is the same one.
    func testAnOwnersWaitCallsOverItsWorkAndAfterIt() throws {
        for seen in [false, true] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0)])
            world.job("working", at: 10.02, out: ["local_bash"])
            world.tracker.setWaits(said(.owner, in: world))
            let asked = try world.tick(12, [world.event("Stop", 10)])
            XCTAssertEqual(asked.state, .backgroundJob)
            XCTAssertEqual(asked.askedMidTurnSince, world.at(10))
            XCTAssertEqual(asked.askedMidTurnText, "Чего жду")
            XCTAssertEqual(asked.attention, .unseen)
            if seen { XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(10))) }
            world.job("done", at: 60, out: [], workOut: false)
            let waiting = try world.tick(62)
            XCTAssertEqual(waiting.state, .waitingInput)
            XCTAssertEqual(waiting.waitingSince, world.at(10))
            XCTAssertEqual(waiting.waiting?.what, "Чего жду")
            XCTAssertEqual(waiting.attention, seen ? .seen : .unseen)
        }
    }

    /// Over a silent turn of a notice the wait is the same, seen stays seen,
    /// and while the turn goes on the row says only that it is carried.
    func testAnOwnersWaitSeenIsNotCalledAgainAfterASilentTurn() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.tracker.setWaits(said(.owner, in: world))
        let asked = try world.tick(12, [world.event("Stop", 10)])
        XCTAssertEqual(asked.waitingSince, world.at(10))
        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(10)))
        world.tracker.setWaits(said(.owner, in: world, seen: true, carriedAt: 30))
        let carried = try world.tick(32, [world.event("UserPromptSubmit", 30)])
        XCTAssertEqual(carried.state, .working)
        XCTAssertNil(carried.attention)
        XCTAssertEqual(carried.waiting, WaitMark(for: "owner", since: world.at(10), carried: true))
        world.tracker.setWaits(said(.owner, in: world, seen: true))
        let again = try world.tick(42, [world.event("Stop", 40)])
        XCTAssertEqual(again.waitingSince, world.at(10))
        XCTAssertEqual(again.attention, .seen)
    }

    /// A cycle that falls into the second a silent turn's `Stop` is held for
    /// the guard says the wait is carried still, or the window would drop its
    /// banner and ring again. So does a turn another hook sent back.
    func testAStandingWaitIsCarriedWhileTheRowWorks() throws {
        let world = blockedWorld()
        _ = try world.tick(0, [world.event("PreToolUse", 0)])
        world.tracker.setWaits(said(.owner, in: world))
        XCTAssertEqual(try world.tick(12, [world.event("Stop", 10)]).attention, .unseen)
        world.tracker.setWaits(said(.owner, in: world, carriedAt: 30))
        _ = try world.tick(32, [world.event("UserPromptSubmit", 30)])
        let carried = WaitMark(for: "owner", since: world.at(10), carried: true)

        world.tracker.setWaits(said(.owner, in: world))
        let held = try world.tick(40.2, [world.event("Stop", 40)])
        XCTAssertEqual(held.state, .working)
        XCTAssertEqual(held.waiting, carried)
        XCTAssertNil(held.attention)
        XCTAssertEqual(try world.tick(45.2).waiting?.what, "Чего жду")

        let back = try world.tick(50, [world.event("PreToolUse", 48)])
        XCTAssertEqual(back.state, .working)
        XCTAssertEqual(back.waiting, carried)
        let again = try world.tick(60, [world.event("Stop", 55)])
        XCTAssertEqual(again.waitingSince, world.at(10))
        XCTAssertEqual(again.waiting?.what, "Чего жду")
    }

    /// Codex's files say nothing of a stop: after the helper's restart the
    /// word is all that tells a rest from a silence, and the row waits.
    func testAWordTellsTheStopAfterTheHelpersRestart() throws {
        for (whom, waker) in [(SessionWait.Whom.owner, false), (.own, true), (.own, false)] {
            let reader = ScriptedSessionMetadataReader()
            reader.metadata = AgentSessionMetadata(name: "codex-a", reportedState: nil, sessionID: "s")
            let world = BlockedWorld(
                tracker: makeTracker(metadataReader: reader), jobs: FixtureClaudeJobReader(),
                process: agentSnapshot(cpuPercent: MachineCPUShare(percent: 0)))
            XCTAssertEqual(try world.tick(1_000).state, .idleInferred)
            world.tracker.setWaits(said(whom, in: world, waker: waker))
            let row = try world.tick(1_005)
            XCTAssertEqual(row.state, .waitingInput)
            XCTAssertEqual(row.attention, waker ? nil : .unseen)
            XCTAssertEqual(row.waiting?.since, whom == .own && !waker ? nil : world.at(10))
            XCTAssertEqual(try world.tick(1_010).attention, waker ? nil : .unseen)
        }
    }

    /// At work, at a question of permission and after a turn an error ended
    /// the word is not read. At work the row says only that it is carried.
    func testAWordIsReadOnlyAtRest() throws {
        for (event, state) in [("PreToolUse", AgentSessionState.working), ("PermissionRequest", .waitingPermission)] {
            let world = blockedWorld()
            _ = try world.tick(0, [world.event("PreToolUse", 0)])
            world.tracker.setWaits(said(.own, in: world, waker: true))
            _ = try world.tick(12, [world.event("Stop", 10)])
            _ = try world.tick(22, [world.event(event, 20)])
            let row = try world.tick(40)
            XCTAssertEqual(row.state, state)
            if state == .working { XCTAssertNil(row.attention) }
            XCTAssertEqual(
                row.waiting, state == .working ? WaitMark(for: "own", since: world.at(10), carried: true) : nil, event)
        }
    }

    /// Claude Code 2.1.358 writes `shell` into the session's file after the
    /// stop, and the job's `blocked` behind it was never read. `busy` is the
    /// agent at work, and asks nothing.
    func testAJobsQuestionIsReadUnderTheSessionFilesShell() throws {
        for (word, asks) in [(AgentSessionState.backgroundJob, true), (.working, false)] {
            let reader = ScriptedSessionMetadataReader()
            let jobs = FixtureClaudeJobReader()
            let shelled = BlockedWorld(
                tracker: makeTracker(metadataReader: reader, jobs: jobs), jobs: jobs, process: agentSnapshot())
            reader.metadata = AgentSessionMetadata(
                name: "a", reportedState: word, stateReportedAt: shelled.at(10.1), sessionIDs: [], jobID: "19826431")
            _ = try shelled.tick(0, [shelled.event("PreToolUse", 0)])
            shelled.job("blocked", at: 10.02, out: ["local_bash"])
            for second in [12.0, 700] {
                let row = try shelled.tick(second, second == 12 ? [shelled.event("Stop", 10)] : [])
                XCTAssertEqual(row.state, word, "at \(second) s")
                XCTAssertEqual(row.askedMidTurnSince, asks ? shelled.at(10) : nil, "at \(second) s")
                XCTAssertEqual(row.attention, asks ? .unseen : nil, "at \(second) s")
            }
        }
    }
}

private extension KeptEpisode {
    func with(_ attention: SessionAttention) -> KeptEpisode {
        var episode = self
        episode.attention = attention
        return episode
    }
}

/// A restarted helper goes on with the episodes of the one before it, for the
/// sessions that never said what they wait for (task 550).
extension SessionTrackerTests {
    /// One session under helpers that come one after another, each told what
    /// the one before it kept.
    private final class RestartWorld {
        let reader = ScriptedSessionMetadataReader()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let make: (ScriptedSessionMetadataReader) -> SessionTracker
        var tracker: SessionTracker

        init(_ make: @escaping (ScriptedSessionMetadataReader) -> SessionTracker) {
            self.make = make
            tracker = make(reader)
        }

        func at(_ second: TimeInterval) -> Date { base.addingTimeInterval(second) }

        func file(_ state: AgentSessionState, at second: TimeInterval) {
            reader.metadata = AgentSessionMetadata(name: "kj", reportedState: state, stateReportedAt: at(second))
        }

        func restart() {
            let kept = tracker.episodes
            tracker = make(reader)
            tracker.recall(kept)
        }
    }

    private func restartWorld() -> RestartWorld {
        RestartWorld { [self] in makeTracker(metadataReader: $0) }
    }

    private func row(_ world: RestartWorld, _ second: TimeInterval) throws -> TrackedAgentSession {
        try XCTUnwrap(world.tracker.reconcile(
            processes: [agentSnapshot()], events: [], now: world.at(second)).sessions.first)
    }

    func testAWaitSeenIsNotCalledAgainByARestartedHelper() throws {
        let world = restartWorld()
        world.file(.working, at: 0)
        _ = try row(world, 1)
        world.file(.waitingInput, at: 9)
        let since = try XCTUnwrap(row(world, 10).waitingSince)
        world.restart()
        let calling = try row(world, 100)
        XCTAssertEqual(calling.attention, .unseen, "not seen yet, it calls on")
        XCTAssertEqual(calling.waitingSince, since, "since the same moment")

        XCTAssertTrue(world.tracker.acknowledgeSession(id: calling.id))
        // Twice: what was recalled is kept again.
        for second in [200.0, 300] {
            world.restart()
            for later in [0.0, 5, 10] {
                let seen = try row(world, second + later)
                XCTAssertEqual(seen.attention, .seen, "at \(second + later)")
                XCTAssertEqual(seen.waitingSince, since, "at \(second + later)")
            }
        }
    }

    func testAnotherTurnWhileNoHelperRanCallsAnew() throws {
        let world = restartWorld()
        world.file(.waitingInput, at: 0)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: try row(world, 1).id))
        world.file(.waitingInput, at: 50)
        world.restart()
        let row = try row(world, 60)
        XCTAssertEqual(row.attention, .unseen)
        XCTAssertEqual(row.waitingSince, world.at(60))
    }

    func testAJobSeenIsNotCalledAgainByARestartedHelper() throws {
        let world = restartWorld()
        world.file(.backgroundJob, at: 0)
        _ = try row(world, 1)
        world.restart()
        XCTAssertNil(try row(world, 300).attention, "ten minutes have not gone by")
        world.restart()
        let calling = try row(world, 602)
        XCTAssertEqual(calling.attention, .unseen, "the count goes on over the restarts")
        XCTAssertEqual(calling.jobHeldSince, world.at(1))
        world.restart()
        XCTAssertEqual(try row(world, 610).attention, .unseen, "a call not answered is not lost")

        XCTAssertTrue(world.tracker.acknowledgeSession(id: calling.id))
        world.restart()
        for second in [700.0, 705, 1_400] {
            XCTAssertEqual(try row(world, second).attention, .seen, "at \(second)")
        }
        let late = try row(world, 1_802)
        XCTAssertTrue(late.jobAsksOutLoud, "half an hour of the job, not of the helper")
        XCTAssertEqual(late.jobHeldSince, world.at(1))
    }

    func testAQuestionSeenIsNotCalledAgainByARestartedHelper() throws {
        let world = questionWorld()
        _ = try world.tick(0, hook(world, "PreToolUse", 0))
        world.questions = [2]
        let asked = try world.tick(5)
        XCTAssertEqual(asked.attention, .unseen)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id))

        let next = QuestionWorld(tracker: makeTracker(), process: world.process)
        next.tracker.recall(world.tracker.episodes)
        _ = try next.tick(10)
        next.questions = [2]
        let again = try next.tick(15, hook(next, "PostToolUse", 14))
        XCTAssertEqual(again.askedMidTurnSince, next.at(2))
        XCTAssertEqual(again.attention, .seen)
        next.questions = [2, 17]
        XCTAssertEqual(try next.tick(20).attention, .unseen, "a later one calls")
    }

    /// A row not back yet keeps its episode, and one that never comes leaves
    /// nothing behind.
    func testAnEpisodeWaitsForItsRowAndNotForever() throws {
        let world = restartWorld()
        world.file(.waitingInput, at: 0)
        _ = try row(world, 1)
        world.restart()
        _ = world.tracker.reconcile(processes: [], events: [], now: world.at(10))
        XCTAssertEqual(world.tracker.episodes.count, 1)
        _ = world.tracker.reconcile(processes: [], events: [], now: world.at(10 + SessionTracker.recallPatience))
        XCTAssertEqual(world.tracker.episodes, [:])
    }

    /// The count that begins again at every cycle while he sits at the
    /// terminal is no write a cycle.
    func testTheBookWritesOnlyWhatMoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session-episodes.json")
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        func kept(_ second: TimeInterval) -> KeptEpisode {
            KeptEpisode(backgroundSince: ExactMoment(base.addingTimeInterval(second)), jobHeldSince: ExactMoment(base))
        }
        let book = KeptEpisodeBook(url: url)
        book.keep(["row": kept(0)])
        book.keep(["row": kept(30)])
        XCTAssertEqual(KeptEpisodeBook(url: url).episodes, ["row": kept(0)])
        book.keep(["row": kept(61)])
        XCTAssertEqual(KeptEpisodeBook(url: url).episodes, ["row": kept(61)])
        book.keep([:])
        XCTAssertEqual(KeptEpisodeBook(url: url).episodes, [:])
        try Data("{".utf8).write(to: url)
        XCTAssertEqual(KeptEpisodeBook(url: url).episodes, [:], "a broken file is an empty book")
    }
}

/// What a restarted helper cannot read in any file: the stop a job's word
/// stands behind, and which rest the owner saw (the review of task 550,
/// round 1).
extension SessionTrackerTests {
    /// A background session with its job, under helpers that come one after
    /// another.
    private final class JobWorld {
        let reader = ScriptedSessionMetadataReader()
        let jobs = FixtureClaudeJobReader()
        let base = Date(timeIntervalSince1970: 1_777_000_400)
        let make: (JobWorld) -> SessionTracker
        let process: ProcessSnapshot
        lazy var tracker = make(self)

        init(process: ProcessSnapshot, _ make: @escaping (JobWorld) -> SessionTracker) {
            self.process = process
            self.make = make
        }

        func at(_ second: TimeInterval) -> Date { base.addingTimeInterval(second) }

        func file(_ state: AgentSessionState, at second: TimeInterval) {
            reader.metadata = AgentSessionMetadata(
                name: "kj", reportedState: state, stateReportedAt: at(second), sessionIDs: ["s"], jobID: "19826431")
        }

        func job(_ word: String, at second: TimeInterval, out kinds: [String] = ["local_bash"]) {
            jobs.set([ClaudeJob(
                id: "19826431", name: "kj", cwd: "/Users/example/project", state: word, updatedAt: at(second),
                sessionID: "s", inFlight: kinds, nothingOut: kinds.isEmpty, detail: "Какой ответ?",
                workOut: !kinds.isEmpty)])
        }

        func restart() {
            let kept = tracker.episodes
            tracker = make(self)
            tracker.recall(kept)
        }

        func row(_ second: TimeInterval, stop: TimeInterval? = nil) throws -> TrackedAgentSession {
            let events = stop.map { [HookEvent(
                vendor: .claude, event: "Stop", sessionID: "s", cwdBasename: "project", timestamp: at($0))] } ?? []
            return try XCTUnwrap(
                tracker.reconcile(processes: [process], events: events, now: at(second)).sessions.first)
        }
    }

    private func jobWorld() -> JobWorld {
        JobWorld(process: claudeSnapshot(pid: 42)) { [self] in makeTracker(metadataReader: $0.reader, jobs: $0.jobs) }
    }

    func testAJobsQuestionSeenIsNotCalledAgainByARestartedHelper() throws {
        for seen in [true, false] {
            let world = jobWorld()
            world.file(.backgroundJob, at: 10.01)
            world.job("blocked", at: 10.02)
            let asked = try world.row(12, stop: 10)
            XCTAssertEqual(asked.askedMidTurnSince, world.at(10))
            if seen { XCTAssertTrue(world.tracker.acknowledgeSession(id: asked.id, since: world.at(10))) }
            for second in [710.0, 1_500] {
                world.restart()
                for later in [0.0, 5] {
                    let row = try world.row(second + later)
                    XCTAssertEqual(row.askedMidTurnSince, world.at(10), "at \(second + later)")
                    XCTAssertEqual(row.attention, seen ? .seen : .unseen, "at \(second + later)")
                }
            }
            // The work is over: the wait left is the question's.
            world.file(.waitingInput, at: 1_600)
            world.job("blocked", at: 1_600, out: [])
            let waiting = try world.row(1_601)
            XCTAssertEqual(waiting.state, .waitingInput)
            XCTAssertEqual(waiting.waitingSince, world.at(10))
            XCTAssertEqual(waiting.attention, seen ? .seen : .unseen)
        }
    }

    /// Claude Code 2.1.304 leaves `busy` in the session's file for the whole
    /// job: only the stop told that the turn was over.
    func testAJobBehindAStaleFileCallsOnAfterARestart() throws {
        let world = jobWorld()
        world.file(.working, at: -100)
        world.job("working", at: 10.02)
        _ = try world.row(12, stop: 10)
        XCTAssertEqual(try world.row(620).attention, .unseen)
        world.restart()
        for second in [700.0, 705] {
            let row = try world.row(second)
            XCTAssertEqual(row.state, .backgroundJob, "at \(second)")
            XCTAssertEqual(row.attention, .unseen, "at \(second)")
        }

        // The job has spoken since: another turn may be going.
        let kept = world.tracker.episodes
        world.job("working", at: 720)
        let next = jobWorld()
        next.file(.working, at: -100)
        next.job("working", at: 720)
        next.tracker.recall(kept)
        XCTAssertEqual(try next.row(730).state, .working)
    }

    /// What he saw was the delay of the session's own work; with nothing left
    /// to wake the session it calls, as it does without a restart.
    func testAnOverdueSeenIsNotTheWaitThatFollowsIt() throws {
        let world = jobWorld()
        world.file(.waitingInput, at: 1)
        world.job("done", at: 1, out: [])
        let word = SessionWait(
            whom: .own, what: "Жду ревью", saidAt: ExactMoment(world.at(0)), since: ExactMoment(world.at(1)),
            carriedAt: nil, term: nil, renewal: nil, basis: [], seen: false)
        func waits(waker: Bool) -> [String: HeardWait] {
            [SessionTracker.waitKey(.claude, "s"): HeardWait(
                word: word, until: world.at(60), hasWaker: waker, timersOf: nil)]
        }
        world.tracker.setWaits(waits(waker: true))
        let late = try world.row(70)
        XCTAssertEqual(late.waiting?.overdue, true)
        XCTAssertTrue(world.tracker.acknowledgeSession(id: late.id, since: world.at(1)))
        XCTAssertEqual(try world.row(75).attention, .seen)

        world.restart()
        world.tracker.setWaits(waits(waker: false))
        for second in [80.0, 85] {
            let row = try world.row(second)
            XCTAssertEqual(row.attention, .unseen, "at \(second)")
            XCTAssertEqual(row.waitingSince, world.at(80), "at \(second)")
        }
    }

    /// A background session no window shows answered while no helper ran.
    func testABackgroundAnswerGivenWhileNoHelperRanCalls() throws {
        let parked = Date(timeIntervalSince1970: 1_777_000_400)
        let tracker = backgroundTracker(files: MetadataPerProcess(byPID: backgroundFiles(parkedAt: parked)))
        let machine = backgroundMachine(window: false)
        let job = try XCTUnwrap(machine.first { $0.identity.pid == 72 })
        let before = ExactMoment(parked.addingTimeInterval(-500))
        tracker.recall([SessionTracker.rowID(vendor: .claude, identity: job.identity): KeptEpisode(
            fileSaidAt: before, waitingSince: before, attention: .seen)])
        for seconds in [100.0, 105] {
            let delta = tracker.reconcile(
                processes: machine, events: [], now: parked.addingTimeInterval(seconds))
            let row = try XCTUnwrap(delta.sessions.first { $0.rootIdentity.pid == 72 })
            XCTAssertEqual(row.attention, .unseen, "\(seconds)")
        }
    }
}
