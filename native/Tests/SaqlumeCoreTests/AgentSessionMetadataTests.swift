import Foundation
import XCTest
@testable import SaqlumeCore

/// What the agent publishes about its own session, and the care taken before
/// believing it.
final class AgentSessionMetadataTests: XCTestCase {
    private let identity = ProcessIdentity(pid: 16_636, startTime: 1_787_545_415_634_567, uid: 501)

    func testItReadsTheNameTheOwnerGaveAndTheStateTheAgentReports() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "TT-2356 team_logger + scopo", status: "busy"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.name, "TT-2356 team_logger + scopo")
        XCTAssertEqual(metadata.reportedState, .working)
    }

    func testIdleIsWaitingForTheOwnerRatherThanIdleness() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "что вчера?", status: "idle"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.reportedState, .waitingInput)
        XCTAssertEqual(metadata.name, "что вчера?")
    }

    /// Found on the owner's machine while a session sat blocked on a question:
    /// `"status":"waiting"` with `"waitingFor":"input needed"` beside it. The
    /// build before this one knew only `busy` and `idle`, so that session — the
    /// only one that actually needed him — was the one drawn without a mark.
    func testWaitingIsTheWordForASessionBlockedOnTheOwner() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "waiting"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.reportedState, .waitingInput)
    }

    /// The plugin that keeps the owner's memory runs its own agent sessions
    /// through the SDK, and they were showing up in his panel beside his work.
    /// The file says which is which about itself.
    func testASessionStartedByAProgramSaysSoAboutItself() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "observer-sessions-e2", status: nil, entryPoint: "sdk-cli"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.origin, .program)
    }

    /// The same plugin's observer sessions on 2026-10-17 wrote `sdk-ts`, and
    /// stood among the owner's work again beside its other sessions, which
    /// still wrote `sdk-cli` under the same `bun`. Claude Code 2.1.302 counts
    /// all three of its SDKs as one: `sdk-cli`, `sdk-ts` and `sdk-py`.
    func testEverySDKOfClaudeCodeIsAProgram() throws {
        for entryPoint in ["sdk-cli", "sdk-ts", "sdk-py"] {
            let metadata = try XCTUnwrap(
                DarwinAgentSessionMetadataReader.metadata(
                    in: payload(name: "observer-sessions-93", status: nil, entryPoint: entryPoint),
                    matching: identity
                )
            )

            XCTAssertEqual(metadata.origin, .program, entryPoint)
        }
    }

    /// The list names the exception. A word this build has never seen, and no
    /// word at all, both mean the session is the owner's — which is how every
    /// session behaved before the field existed.
    func testAnEntryPointThisBuildHasNeverSeenIsTheOwnersOwn() throws {
        for entryPoint in ["cli", "vscode-extension-that-does-not-exist-yet", nil] {
            let metadata = try XCTUnwrap(
                DarwinAgentSessionMetadataReader.metadata(
                    in: payload(name: "arch", status: "busy", entryPoint: entryPoint),
                    matching: identity
                )
            )

            XCTAssertEqual(metadata.origin, .owner, "entry point \(entryPoint ?? "none")")
        }
    }

    /// agy writes no such file, so its command line is the only witness: a run
    /// started to print one answer is a program's. Found 2026-09-25 when `kj`
    /// started `agy -p` and the panel called the owner to a session he could
    /// not answer.
    func testAnAgyRunStartedToPrintIsAProgramsSession() {
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .agy, arguments: EphemeralArguments(namesPrint: true)),
            .program
        )
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .agy, arguments: EphemeralArguments()),
            .owner
        )
        XCTAssertEqual(AgentSessionOrigin.origin(of: .agy, arguments: nil), .owner)
    }

    /// The same letter is another flag elsewhere: `codex -p` names a profile, and
    /// the owner's own codex session started with one is still his.
    func testThePrintFlagIsReadOnlyForTheVendorItMeansPrintFor() {
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .codex, arguments: EphemeralArguments(namesPrint: true)),
            .owner
        )
        XCTAssertEqual(
            AgentSessionOrigin.origin(
                of: .codex, arguments: EphemeralArguments(namesPrint: true, namesClaudePrint: true)),
            .owner,
            "codex -p names a profile"
        )
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .claude, arguments: EphemeralArguments(namesPrint: true)),
            .owner,
            "--prompt is agy's word"
        )
    }

    /// `solo` ran two `codex exec` side by side to ask them about a name, and
    /// one of them called the owner from under it (2026-10-05 17:56) — to a run
    /// nobody could answer: it ends its one turn and exits. codex says it with
    /// the subcommand, not with a flag, and `e` is its own short spelling.
    func testACodexRunWithoutATerminalIsAProgramsSession() {
        for subcommand in ["exec", "e", "review"] {
            XCTAssertEqual(
                AgentSessionOrigin.origin(of: .codex, arguments: EphemeralArguments(first: subcommand)),
                .program,
                subcommand
            )
        }
        XCTAssertEqual(AgentSessionOrigin.origin(of: .codex, arguments: EphemeralArguments()), .owner)
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .codex, arguments: EphemeralArguments(first: "resume")),
            .owner,
            "resume opens the window again"
        )
        XCTAssertEqual(
            AgentSessionOrigin.origin(of: .agy, arguments: EphemeralArguments(first: "exec")),
            .owner,
            "the word is codex's"
        )
    }

    /// A file carrying nothing but the default answer is still an empty file.
    func testAFileSayingOnlyThatItIsTheOwnersIsStillNothing() {
        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: nil, status: nil, entryPoint: "cli", sessionID: nil),
                matching: identity
            )
        )
    }

    /// Found the same way `waiting` was. The owner said a session was working —
    /// a job was running under it — and the panel drew it grey, because its own
    /// tree was quiet and this word meant nothing here.
    ///
    /// It was read as `working` after that, until he met the other half of it: a
    /// job that never ends left the row saying «working» for as long as the
    /// machine was up, and he stopped coming to sessions that were waiting for
    /// him. The word is its own state now, and the tracker counts how long it
    /// holds.
    func testShellIsAJobHoldingTheSession() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "shell"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.reportedState, .backgroundJob)
    }

    /// The word beside it, and the one it is told apart from: the agent at work
    /// on his behalf.
    func testBusyIsTheAgentAtWork() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "busy"),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.reportedState, .working)
    }

    /// The word here used to be `shell`, until the owner watched a session
    /// showing it run a job. Any word will do — the case is about the ones this
    /// build has never seen, and the vendor keeps adding them.
    func testAStatusThisBuildHasNeverSeenDecidesNothing() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "later session", status: "compacting"),
                matching: identity
            )
        )

        // Leaving it to processor use is honest; inventing a meaning is not.
        XCTAssertNil(metadata.reportedState)
        XCTAssertEqual(metadata.name, "later session")
    }

    func testAFileLeftBehindByAnotherProcessIsNotRead() {
        // Same identifier, a start two hours off: the file outlived its session
        // and this pid belongs to something else now.
        let stale = payload(
            name: "someone else's session",
            status: "busy",
            startedAtMilliseconds: 1_787_545_415_634 - 7_200_000
        )

        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(in: stale, matching: identity)
        )
    }

    func testAFileForAnotherIdentifierIsNotRead() {
        let other = payload(name: "elsewhere", status: "busy", pid: 99_999)

        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(in: other, matching: identity)
        )
    }

    func testTheAgentRecordingItsOwnStartLateIsStillTheSameSession() throws {
        // The agent writes its start a moment after the kernel does. On the
        // machine this was measured on the two were 1.7 seconds apart.
        let late = payload(
            name: "a session",
            status: "idle",
            startedAtMilliseconds: 1_787_545_415_634 + 1_721
        )

        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(in: late, matching: identity)
        )
        XCTAssertEqual(metadata.name, "a session")
    }

    func testANameThatWouldBreakTheScreenIsDropped() {
        XCTAssertNil(DarwinAgentSessionMetadataReader.sanitized(name: ""))
        XCTAssertNil(DarwinAgentSessionMetadataReader.sanitized(name: "   "))
        XCTAssertNil(DarwinAgentSessionMetadataReader.sanitized(name: "two\nlines"))
        XCTAssertNil(DarwinAgentSessionMetadataReader.sanitized(name: "bell\u{7}"))
        XCTAssertNil(
            DarwinAgentSessionMetadataReader.sanitized(
                name: String(repeating: "n", count: 121)
            )
        )
        XCTAssertEqual(
            DarwinAgentSessionMetadataReader.sanitized(name: "  trimmed  "),
            "trimmed"
        )
    }

    func testAFileWithNeitherNameNorStateNorIdentifierIsNothingAtAll() {
        let bare = payload(name: nil, status: nil, sessionID: nil)

        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(in: bare, matching: identity)
        )
    }

    /// A file that says only which session this is still says the one thing
    /// that ties a hook event to a process, so it is not nothing.
    func testAFileSayingOnlyWhichSessionItIsIsWorthKeeping() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: nil, status: nil),
                matching: identity
            )
        )

        XCTAssertEqual(metadata.sessionID, "a6c22d32-ed38-4a6c-b11c-a4fc2cf178e5")
        XCTAssertNil(metadata.name)
        XCTAssertNil(metadata.reportedState)
    }

    func testHalfWrittenAndOversizedFilesAreNotAnError() {
        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: Data("{\"pid\":16636,\"nam".utf8),
                matching: identity
            )
        )
        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: Data(repeating: 0x20, count: 70_000),
                matching: identity
            )
        )
    }

    func testCodexPublishesNoSuchFileAndIsNotLookedFor() {
        let reader = DarwinAgentSessionMetadataReader(
            directories: [.claude: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-none")],
            contents: { _ in XCTFail("nothing should be read for codex"); return nil },
            stamp: { _ in XCTFail("nothing should be stat'd for codex"); return nil }
        )

        XCTAssertNil(reader.metadata(for: identity, vendor: .codex))
    }

    /// The agent writes when it set its status, in milliseconds. It matters
    /// once: a `Stop` hook followed by the agent's own `shell` is a session
    /// waiting on a background job, and only the time tells the two apart.
    func testTheTimeTheAgentSetItsStatusIsRead() throws {
        let stamped = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "kj", status: "shell", statusUpdatedAtMilliseconds: 1_788_356_862_257),
                matching: identity
            )
        )
        XCTAssertEqual(stamped.stateReportedAt, Date(timeIntervalSince1970: 1_788_356_862.257))

        let unstamped = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "kj", status: "shell"),
                matching: identity
            )
        )
        XCTAssertNil(unstamped.stateReportedAt, "an older agent writes no time, and none is invented")
    }

    /// `idle` and `busy` are the same length. A file rewritten within the second
    /// it was last read, at the same size, has to be read again, or the panel
    /// keeps the word the agent has already replaced.
    func testAFileRewrittenWithinTheSameSecondIsReadAgain() {
        let counter = ReadCounter()
        let bytes = payload(name: "named", status: "busy")
        let reader = DarwinAgentSessionMetadataReader(
            directories: [.claude: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-sessions")],
            contents: { _ in counter.readOnce(); return bytes },
            stamp: { _ in
                DarwinAgentSessionMetadataReader.Stamp(
                    modified: 10,
                    nanoseconds: counter.modified(),
                    size: 400
                )
            }
        )

        _ = reader.metadata(for: identity, vendor: .claude)
        counter.touch()
        _ = reader.metadata(for: identity, vendor: .claude)
        XCTAssertEqual(counter.reads(), 2, "the same second is not the same file")
    }

    func testTheFileIsReadOnceUntilItChanges() {
        let counter = ReadCounter()
        let bytes = payload(name: "named", status: "busy")
        let reader = DarwinAgentSessionMetadataReader(
            directories: [.claude: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-sessions")],
            contents: { _ in counter.readOnce(); return bytes },
            stamp: { _ in
                DarwinAgentSessionMetadataReader.Stamp(
                    modified: counter.modified(),
                    size: 400
                )
            }
        )

        _ = reader.metadata(for: identity, vendor: .claude)
        _ = reader.metadata(for: identity, vendor: .claude)
        XCTAssertEqual(counter.reads(), 1, "a file that has not moved is not read again")

        counter.touch()
        _ = reader.metadata(for: identity, vendor: .claude)
        XCTAssertEqual(counter.reads(), 2, "a renamed session must reach the screen")
    }

    /// The identifier the session's own hook events carry, which is the one
    /// thing that ties an event to a process: an event says which session it is
    /// and never which process. Refused when it could not be an identifier at
    /// all, because it is only ever compared with one.
    func testItReadsTheIdentifierTheSessionsOwnEventsCarry() throws {
        let metadata = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "tt-arch", status: "busy"),
                matching: identity
            )
        )
        XCTAssertEqual(metadata.sessionID, "a6c22d32-ed38-4a6c-b11c-a4fc2cf178e5")

        let none = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "tt-arch", status: "busy", sessionID: nil),
                matching: identity
            )
        )
        XCTAssertNil(none.sessionID, "an agent that does not publish one leaves it unsaid")

        let wrong = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "tt-arch", status: "busy", sessionID: "a\u{0}b"),
                matching: identity
            )
        )
        XCTAssertNil(wrong.sessionID)

        let notAString = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "tt-arch", status: "busy", sessionID: 42),
                matching: identity
            )
        )
        XCTAssertNil(notAString.sessionID)
    }

    /// A session sent to the background goes on in another process, and both
    /// files say so in the supervisor's short name for it: the one that runs
    /// the conversation carries `jobId`, the window it was sent from carries
    /// `parkedJobId`. Measured 2026-10-11 on Claude Code 2.1.296 — the window's
    /// file went on saying `busy` from the minute it was parked.
    func testAWindowAndTheBackgroundSessionItShowsNameTheSameJob() throws {
        let window = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "enarche", status: "busy", extra: [
                    "kind": "interactive", "parkedJobId": "975e0f1b",
                ]),
                matching: identity
            )
        )
        XCTAssertEqual(window.shownJobID, "975e0f1b")
        XCTAssertNil(window.jobID)

        let job = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "enarche", status: "idle", extra: [
                    "kind": "bg", "jobId": "975e0f1b",
                ]),
                matching: identity
            )
        )
        XCTAssertEqual(job.jobID, "975e0f1b")
        XCTAssertNil(job.shownJobID)

        let ordinary = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "enarche", status: "idle", extra: [
                    "kind": "interactive", "parkedJobId": NSNull(), "jobId": 7,
                ]),
                matching: identity
            )
        )
        XCTAssertNil(ordinary.jobID, "compared and never shown, so anything but a name is none")
        XCTAssertNil(ordinary.shownJobID)
    }

    /// The supervisor keeps a spare process warm and hands it the next
    /// conversation it is asked for. Measured 2026-10-11 20:34: the spare
    /// started the day before took the job `arch`, and its file gave the
    /// minute it was taken as `startedAt` — a day off the process, which is
    /// what a file left behind by another process looks like. Beside it the
    /// file carries `procStart`, the start of the process itself as `ps`
    /// prints it in UTC, and that is the proof for such a file.
    func testASpareHandedAConversationIsProvedByTheStartOfItsProcess() throws {
        let taken = 1_787_545_415_634 + 86_400_000
        let job = try XCTUnwrap(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "idle", startedAtMilliseconds: taken, extra: [
                    "kind": "bg", "jobId": "ab6ddd83", "procStart": "Mon Aug 24 04:23:35 2026",
                ]),
                matching: identity
            )
        )
        XCTAssertEqual(job.name, "arch")
        XCTAssertEqual(job.jobID, "ab6ddd83")

        // `ps` pads a day of one digit with a space.
        let third = ProcessIdentity(pid: 16_636, startTime: 1_791_000_000_250_000, uid: 501)
        XCTAssertNotNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "idle", startedAtMilliseconds: taken, extra: [
                    "procStart": "Sat Oct  3 04:00:00 2026",
                ]),
                matching: third
            )
        )

        for another in ["Mon Aug 24 06:23:35 2026", "yesterday", ""] as [Any] + [7, NSNull()] {
            XCTAssertNil(
                DarwinAgentSessionMetadataReader.metadata(
                    in: payload(name: "arch", status: "idle", startedAtMilliseconds: taken, extra: [
                        "procStart": another,
                    ]),
                    matching: identity
                ),
                "\(another)"
            )
        }
    }

    /// A spare nobody has taken is a process and not a conversation, whatever
    /// file it keeps while it waits.
    func testASpareNobodyHasTakenIsNotASession() {
        XCTAssertNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "spare", status: "idle", extra: ["kind": "bg", "spare": true]),
                matching: identity
            )
        )
        XCTAssertNotNil(
            DarwinAgentSessionMetadataReader.metadata(
                in: payload(name: "arch", status: "idle", extra: ["kind": "bg", "spare": false]),
                matching: identity
            )
        )
    }

    /// `idle` and `waiting` are one state on the panel, and for a session in a
    /// window nothing asks which. A background session no window shows is
    /// where they part: a question holds it until the owner comes, a turn that
    /// ended holds nothing.
    func testAQuestionIsToldFromATurnThatEnded() throws {
        func asks(_ status: String?) throws -> Bool {
            try XCTUnwrap(
                DarwinAgentSessionMetadataReader.metadata(
                    in: payload(name: "arch", status: status), matching: identity
                )
            ).asksForAnAnswer
        }

        XCTAssertTrue(try asks("waiting"))
        XCTAssertFalse(try asks("idle"))
        XCTAssertFalse(try asks("busy"))
        XCTAssertFalse(try asks("shell"))
        XCTAssertFalse(try asks(nil))
    }

    private func payload(
        name: String?,
        status: String?,
        entryPoint: String? = nil,
        startedAtMilliseconds: Int = 1_787_545_415_634,
        statusUpdatedAtMilliseconds: Int? = nil,
        pid: Int = 16_636,
        sessionID: Any? = "a6c22d32-ed38-4a6c-b11c-a4fc2cf178e5",
        extra: [String: Any] = [:]
    ) -> Data {
        var object: [String: Any] = ["pid": pid, "startedAt": startedAtMilliseconds]
        object.merge(extra) { _, added in added }
        if let name { object["name"] = name }
        if let status { object["status"] = status }
        if let statusUpdatedAtMilliseconds { object["statusUpdatedAt"] = statusUpdatedAtMilliseconds }
        if let entryPoint { object["entrypoint"] = entryPoint }
        if let sessionID { object["sessionId"] = sessionID }
        return try! JSONSerialization.data(withJSONObject: object)
    }
}

/// Counting reads across a `@Sendable` seam, which is what the reader's
/// injection points are.
private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var readCount = 0
    private var modifiedSecond = 10

    func readOnce() { lock.withLock { readCount += 1 } }
    func reads() -> Int { lock.withLock { readCount } }
    func modified() -> Int { lock.withLock { modifiedSecond } }
    func touch() { lock.withLock { modifiedSecond += 1 } }
}
