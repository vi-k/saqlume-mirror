import Foundation
import XCTest
@testable import SaqlumeCore

/// What a background conversation's own file says about it, and how little of
/// that file is read.
final class ClaudeJobReaderTests: XCTestCase {
    func testItReadsItsFieldsAndNothingElse() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: [
            "providerEnv": ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1"],
        ])))

        XCTAssertEqual(job, ClaudeJob(
            id: "bb0b8993",
            name: "dartboard",
            cwd: "/Users/owner/development/my/dartboard",
            state: "done",
            updatedAt: Date(timeIntervalSince1970: 1_792_034_122.246),
            sessionID: "5f2a9d1e-77c0-4f4e-9a52-2b9c6e1d0a3b",
            login: ClaudeLogin(storage: "/Users/owner/.claude-auth-1"),
            createdAt: Date(timeIntervalSince1970: 1_792_004_341)
        ))
    }

    /// The file carries the work itself: the task, the turn's summary, and what
    /// the conversation asks of the owner. Of these only `detail` is read, the
    /// line under the row's name by the owner's word of 2026-11-06 («давай
    /// попробуем под именем»), and the questions of a picker, by task 481;
    /// the task and the rest of what it asks are read into nothing the
    /// reader hands on, so neither can reach a snapshot, a log or an export.
    func testTheConversationsOwnWordsDoNotLeaveTheParse() throws {
        let words = "the owner's own task, word for word"
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: [
            "intent": words,
            "detail": "the line under the name",
            "needs": words,
        ])))

        XCTAssertFalse(String(reflecting: job).contains(words))
        XCTAssertEqual(job.detail, "the line under the name")
        XCTAssertEqual(
            Mirror(reflecting: job).children.compactMap(\.label),
            ["id", "name", "cwd", "state", "updatedAt", "sessionID", "login", "createdAt", "inFlight", "nothingOut", "workOut", "cliVersion", "detail", "questions"]
        )
    }

    /// The picker in the job's console, as Claude Code 2.1.358 wrote it on
    /// 2026-12-25; cleaned as the guard cleans it, and none of a block that
    /// holds no picker or one the window could not show.
    func testItReadsTheQuestionsThatStandInTheConsole() throws {
        func questions(_ block: Any) throws -> [PickerQuestion] {
            try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: ["block": block]))).questions
        }
        XCTAssertEqual(try questions(["questions": [
            [
                "question": "Which\u{7} colour?",
                "options": [["label": "Red", "description": "warm"], ["label": "Blue"]],
            ],
            ["question": "Which sizes?", "options": [["label": "Small", "description": "s"]]],
        ]]), [
            PickerQuestion(
                question: "Which colour?", header: nil,
                options: [
                    PickerOption(label: "Red", description: "warm"), PickerOption(label: "Blue", description: nil),
                ],
                multiSelect: false
            ),
            PickerQuestion(
                question: "Which sizes?", header: nil,
                options: [PickerOption(label: "Small", description: "s")], multiSelect: false
            ),
        ])
        for block: Any in [
            NSNull(), "questions", ["permission": "Bash"], ["questions": "Which?"], ["questions": []],
            ["questions": [["question": "Which?"]]], ["questions": [["question": "", "options": []]]],
        ] {
            XCTAssertEqual(try questions(block), [], "\(block)")
        }
    }

    /// The Claude Code that last ran the job, as 2.1.312 writes it: what the
    /// card of an unloaded conversation says it ran on.
    func testItReadsTheVersionThatLastRanTheJob() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: [
            "cliVersion": "2.1.312",
        ])))
        XCTAssertEqual(job.cliVersion, "2.1.312")

        XCTAssertNil(try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload())).cliVersion)
        for word: Any in ["not a version", 2.1, "v2.1.312"] {
            let odd = try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: ["cliVersion": word])))
            XCTAssertNil(odd.cliVersion, "\(word)")
        }
    }

    /// What the job says it is doing, as 2.1.319 writes it — the line `claude
    /// agents` shows, and the one under the row's name. One line, the cap cut
    /// at a whole character, nothing for a line of nothing.
    func testItReadsWhatTheJobSaysItIsDoingAsOneLine() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(id: "899affea", in: payload(extra: [
            "detail": "жду замер субагента по голоду на островах",
        ])))
        XCTAssertEqual(job.detail, "жду замер субагента по голоду на островах")

        let folded = try XCTUnwrap(DarwinClaudeJobReader.job(id: "899affea", in: payload(extra: [
            "detail": "  первая\nвторая\t\u{1B}[31mтретья  ",
        ])))
        XCTAssertEqual(folded.detail, "первая вторая [31mтретья")

        let long = try XCTUnwrap(DarwinClaudeJobReader.job(id: "899affea", in: payload(extra: [
            "detail": String(repeating: "ж", count: 1_200),
        ])))
        XCTAssertEqual(long.detail, String(repeating: "ж", count: 1_000))

        for word: Any in ["", " \n ", 42] {
            let none = try XCTUnwrap(DarwinClaudeJobReader.job(id: "899affea", in: payload(extra: ["detail": word])))
            XCTAssertNil(none.detail, "\(word)")
        }
        XCTAssertNil(try XCTUnwrap(DarwinClaudeJobReader.job(id: "899affea", in: payload())).detail)
    }

    /// `kj` on 2026-10-20, 2.1.304: the turn over and a subagent still out, as
    /// `inFlight` holds it. Only the kinds are read — `fan` beside it carries
    /// what each shell was told, and kept a shell undone in `ed35b640` for
    /// hours after the job was `done`.
    func testItReadsTheKindsOfWorkStillOut() throws {
        let out = try XCTUnwrap(DarwinClaudeJobReader.job(id: "19826431", in: payload(state: "working", extra: [
            "inFlight": ["tasks": 1, "queued": 0, "kinds": ["local_agent"], "drainableMonitors": 0],
            "fan": [["id": "bnghklpvr", "kind": "shell", "label": "the owner's command", "startedAt": 1]],
        ])))
        XCTAssertEqual(out.inFlight, ["local_agent"])

        let none = try XCTUnwrap(DarwinClaudeJobReader.job(id: "19826431", in: payload()))
        XCTAssertEqual(none.inFlight, [])

        let broken = try XCTUnwrap(DarwinClaudeJobReader.job(id: "19826431", in: payload(extra: [
            "inFlight": ["kinds": ["shell", 7, "Not A Word", String(repeating: "a", count: 40)]],
        ])))
        XCTAssertEqual(broken.inFlight, ["shell"], "only what is a word")
    }

    /// The owner's session `saqlume` on 2026-11-01, 2.1.316: `working` after
    /// its stop with nothing out. Only an `inFlight` that says so outright is
    /// nothing out; a count above nought, a count that is no number, or no
    /// `inFlight` at all is work this cannot rule out.
    func testItTellsAJobWithNothingOut() throws {
        func nothingOut(_ extra: [String: Any]) throws -> Bool {
            try XCTUnwrap(DarwinClaudeJobReader.job(id: "da90c491", in: payload(state: "working", extra: extra)))
                .nothingOut
        }
        XCTAssertTrue(try nothingOut([
            "inFlight": ["tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 0],
        ]))
        XCTAssertTrue(
            try nothingOut(["inFlight": ["tasks": 0, "queued": 0, "kinds": []]]),
            "2.1.312 writes no drainableMonitors"
        )
        XCTAssertFalse(try nothingOut([
            "inFlight": ["tasks": 1, "queued": 0, "kinds": ["local_bash"], "drainableMonitors": 0],
        ]))
        XCTAssertFalse(
            try nothingOut(["inFlight": ["tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 1]]),
            "a monitor named by its count alone"
        )
        XCTAssertFalse(try nothingOut(["inFlight": ["tasks": "0", "queued": 0, "kinds": []]]))
        XCTAssertFalse(try nothingOut(["inFlight": ["tasks": 0, "queued": 0]]), "no kinds is no word")
        XCTAssertFalse(try nothingOut([:]), "no inFlight is no word")
    }

    /// `saqlume#422` on 2026-12-21, 2.1.353: `blocked` with a subagent out.
    /// Work out is work named outright — a kind, or a count above nought —
    /// and nothing else: `blocked` is the owner's move unless the job names
    /// the work it also waits on (task 434).
    func testItTellsAJobThatNamesWorkOut() throws {
        func workOut(_ extra: [String: Any]) throws -> Bool {
            try XCTUnwrap(DarwinClaudeJobReader.job(id: "b70469f2", in: payload(state: "blocked", extra: extra)))
                .workOut
        }
        XCTAssertTrue(try workOut([
            "inFlight": ["tasks": 1, "queued": 0, "kinds": ["local_agent"], "drainableMonitors": 0],
        ]))
        XCTAssertTrue(
            try workOut(["inFlight": ["tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 1]]),
            "a monitor named by its count alone"
        )
        XCTAssertFalse(try workOut([
            "inFlight": ["tasks": 0, "queued": 0, "kinds": [], "drainableMonitors": 0],
        ]))
        XCTAssertFalse(try workOut(["inFlight": ["tasks": "1", "kinds": []]]), "a count that is no number names nothing")
        XCTAssertFalse(try workOut([:]), "no inFlight names no work")
    }

    /// `sprint_57 plan` on the owner's machine 2026-10-17: started from a `c1`
    /// window, run by a spare whose environment names no login, and signed in
    /// with `c1` all the same. Claude Code saves the login variables of the
    /// window as `providerEnv` and lays them over the spare's environment when
    /// it hands the job over, and again at every respawn. Only the two
    /// variables that pick the store are read out of it: the rest is the
    /// owner's provider — a gateway, a cloud profile — and goes no further.
    func testTheLoginIsTheOneTheJobSaved() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(id: "37d2a415", in: payload(extra: [
            "providerEnv": [
                "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-1",
                "CLAUDE_CONFIG_DIR": "/Users/owner/.claude-work",
                "ANTHROPIC_BASE_URL": "https://gateway.invalid/owner",
                "AWS_PROFILE": "owner-profile",
            ],
        ])))

        XCTAssertEqual(job.login, ClaudeLogin(
            storage: "/Users/owner/.claude-auth-1",
            configDirectory: "/Users/owner/.claude-work"
        ))
        XCTAssertFalse(String(reflecting: job).contains("gateway.invalid"))
        XCTAssertFalse(String(reflecting: job).contains("owner-profile"))
    }

    /// Set empty, the store variable pins the shared entry, and Claude Code
    /// saves it empty for that reason. A job saved from a plain `claude` has
    /// neither, and so does a file older than `providerEnv`, or one whose
    /// `providerEnv` this build cannot read: the process's own login stands.
    func testWhatTheJobDidNotSaveIsNotALogin() throws {
        let pinned = try XCTUnwrap(DarwinClaudeJobReader.job(id: "bb0b8993", in: payload(extra: [
            "providerEnv": ["CLAUDE_SECURESTORAGE_CONFIG_DIR": ""],
        ])))
        XCTAssertEqual(pinned.login, ClaudeLogin(storage: ""))

        let unsaid: [(String, Data)] = [
            ("no providerEnv", payload()),
            ("an empty one", payload(extra: ["providerEnv": [String: String]()])),
            ("not an object", payload(extra: ["providerEnv": "CLAUDE_CONFIG_DIR=/x"])),
            ("not a string", payload(extra: ["providerEnv": [
                "CLAUDE_SECURESTORAGE_CONFIG_DIR": 1, "CLAUDE_CONFIG_DIR": ["/x"],
            ]])),
        ]
        for (what, data) in unsaid {
            XCTAssertEqual(DarwinClaudeJobReader.job(id: "bb0b8993", in: data)?.login, .unnamed, what)
        }
    }

    /// `pins.json` stands beside the jobs, and so does a directory a cleanup
    /// left with no file in it. Only a name of the shape every job has is asked
    /// about, and a name of any other shape is never even stat'd.
    func testOnlyAJobsDirectoryIsAJob() {
        let reader = DarwinClaudeJobReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-jobs"),
            list: { _ in ["pins.json", "bb0b8993", "BB0B8993", "8886f7a", "8886f7ab0", "../../etc", "19826431"] },
            contents: { _ in XCTFail("nothing should be read"); return nil },
            stamp: { url in
                XCTAssertTrue(
                    ["bb0b8993", "19826431"].contains(url.deletingLastPathComponent().lastPathComponent),
                    "\(url.path) is not a job"
                )
                return nil
            }
        )

        XCTAssertEqual(reader.jobIDs(), ["19826431", "bb0b8993"])
        XCTAssertNil(reader.job(id: "../../etc"))
        XCTAssertNil(reader.job(id: "pins.json"))
        XCTAssertNil(reader.job(id: "bb0b8993"), "a directory with no file in it is no job")
    }

    func testADirectoryThatCannotBeListedHasNoJobs() {
        let reader = DarwinClaudeJobReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-jobs"),
            list: { _ in nil }
        )

        XCTAssertEqual(reader.jobIDs(), [])
    }

    /// The folder is what places a row, so a file that does not say one, or says
    /// something that is not a folder, gives none — as does a file this build
    /// cannot read at all.
    func testAFileThatIsNotAJobsGivesNoJob() {
        let refused: [(String, Data)] = [
            ("not JSON", Data("state: done".utf8)),
            ("an array", Data("[]".utf8)),
            ("no folder", payload(cwd: nil)),
            ("a relative folder", payload(cwd: "development/my/dartboard")),
            ("a folder with a control character", payload(cwd: "/Users/owner/a\u{7}b")),
            ("a folder of a number", payload(extra: ["cwd": 42])),
            ("a folder too long", payload(cwd: "/" + String(repeating: "a", count: 4096))),
            ("a file over the cap", payload(extra: [
                "padding": String(repeating: "x", count: DarwinClaudeJobReader.maximumFileByteCount),
            ])),
        ]

        for (what, data) in refused {
            XCTAssertNil(DarwinClaudeJobReader.job(id: "bb0b8993", in: data), what)
        }
    }

    /// Everything but the folder is optional: what is missing or unreadable is
    /// left unsaid rather than invented, and the row still stands.
    func testWhatTheFileDoesNotSayIsLeftUnsaid() throws {
        let bare = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "bb0b8993",
            in: payload(name: nil, state: nil, updatedAt: nil, sessionID: nil)
        ))
        XCTAssertNil(bare.name)
        XCTAssertNil(bare.state)
        XCTAssertNil(bare.updatedAt)
        XCTAssertNil(bare.sessionID)

        let broken = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "bb0b8993",
            in: payload(name: "  ", state: "Done!", updatedAt: "yesterday", sessionID: "a\u{0}b")
        ))
        XCTAssertNil(broken.name)
        XCTAssertNil(broken.state, "a state is a word, as Claude Code spells one")
        XCTAssertNil(broken.updatedAt)
        XCTAssertNil(broken.sessionID)
    }

    /// `format` on the owner's machine 2026-10-15: `sessionId` still named the
    /// conversation the job was made with, and the process the job was brought
    /// back in carried `resumeSessionId`. A file that has no `resumeSessionId`
    /// or a broken one is read by `sessionId`.
    func testTheConversationIsTheOneTheJobGoesOnWith() throws {
        let made = "165404ff-c5c9-48d1-986b-83b5e9ae8fc4"
        let goesOn = "85278e93-bab9-4ae0-8e4c-ff9474c26cc0"

        let moved = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "165404ff",
            in: payload(sessionID: made, extra: ["resumeSessionId": goesOn])
        ))
        XCTAssertEqual(moved.sessionID, goesOn)

        let broken = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "165404ff",
            in: payload(sessionID: made, extra: ["resumeSessionId": "a\u{0}b"])
        ))
        XCTAssertEqual(broken.sessionID, made)

        let older = try XCTUnwrap(DarwinClaudeJobReader.job(id: "165404ff", in: payload(sessionID: made)))
        XCTAssertEqual(older.sessionID, made)
    }

    func testAMomentWithoutFractionsIsStillAMoment() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "bb0b8993",
            in: payload(updatedAt: "2026-10-15T03:15:22Z")
        ))

        XCTAssertEqual(job.updatedAt, Date(timeIntervalSince1970: 1_792_034_122))
    }

    func testAWordThisBuildHasNeverSeenIsStillReadAsAWord() throws {
        let job = try XCTUnwrap(DarwinClaudeJobReader.job(
            id: "bb0b8993",
            in: payload(state: "awaiting_review")
        ))

        XCTAssertEqual(job.state, "awaiting_review", "the panel decides what it can say about it")
    }

    func testTheFileIsReadOnceUntilItChanges() throws {
        let counter = JobReadCounter()
        let bytes = payload()
        let reader = DarwinClaudeJobReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-jobs"),
            list: { _ in ["bb0b8993"] },
            contents: { _ in counter.readOnce(); return bytes },
            stamp: { _ in
                DarwinClaudeJobReader.Stamp(modified: 10, nanoseconds: counter.modified(), size: 400)
            }
        )

        XCTAssertNotNil(reader.job(id: "bb0b8993"))
        XCTAssertNotNil(reader.job(id: "bb0b8993"))
        XCTAssertEqual(counter.reads(), 1, "a file that has not moved is not read again")

        counter.touch()
        XCTAssertNotNil(reader.job(id: "bb0b8993"))
        XCTAssertEqual(counter.reads(), 2, "the same second is not the same file")
    }

    /// The default seams against a real directory: listing, stat and reading
    /// agree about where the file is.
    func testItReadsAJobFromARealDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-jobs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let job = directory.appendingPathComponent("bb0b8993", isDirectory: true)
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        try payload().write(to: job.appendingPathComponent("state.json"))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("pins.json"))

        let reader = DarwinClaudeJobReader(directory: directory)

        XCTAssertEqual(reader.jobIDs(), ["bb0b8993"])
        XCTAssertEqual(reader.job(id: "bb0b8993")?.name, "dartboard")
    }

    /// `f7276d63` on 2026-10-17: renamed `saqlume-2` in a window, sent to the
    /// background, and its job's file named it nothing. The name is the last
    /// one the transcript holds, read off the end Claude Code writes it again
    /// at, and nothing else the end holds is read into anything.
    func testANameTheJobDidNotKeepIsTheTranscriptsLast() throws {
        let words = "the owner's own task, word for word"
        let tail = lines(
            "cut in the middle of a line\"}",
            #"{"type":"custom-title","customTitle":"saqlume","sessionId":"s"}"#,
            #"{"type":"user","message":{"content":"\#(words)"}}"#,
            #"{"type":"custom-title","customTitle":"saqlume-2","sessionId":"s"}"#,
            #"{"type":"assistant","message":{"content":"\#(words)"}}"#
        )

        XCTAssertEqual(DarwinClaudeJobReader.lastName(head: Data(), tail: tail), "saqlume-2")
    }

    /// A conversation renamed before its first turn and gone on long enough
    /// for the end to hold the name no more still has it as its first line.
    func testAnEndWithoutTheNameLeavesItToTheFirstLine() {
        let head = lines(#"{"type":"custom-title","customTitle":"saqlume-2","sessionId":"s"}"#, #"{"type":"mode"}"#)
        let tail = lines(#"{"type":"assistant","message":{"content":"custom-title"}}"#)

        XCTAssertEqual(DarwinClaudeJobReader.lastName(head: head, tail: tail), "saqlume-2")
        XCTAssertNil(DarwinClaudeJobReader.lastName(head: lines(#"{"type":"mode"}"#), tail: tail))
    }

    /// The record is told by how it starts, so a turn that quotes it is not it,
    /// and a name the panel would not show is not a name.
    func testOnlyTheRecordItselfNamesTheConversation() {
        let tail = lines(
            #"{"type":"user","message":{"content":"{\"type\":\"custom-title\",\"customTitle\":\"quoted\"}"}}"#,
            #"{"type":"custom-title","customTitle":"   ","sessionId":"s"}"#
        )

        XCTAssertNil(DarwinClaudeJobReader.lastName(head: Data(), tail: tail))
    }

    /// The folder Claude Code keeps a project's transcripts in: every
    /// character but an ASCII letter or digit turned into `-`, as the owner's
    /// fourteen folders were on 2026-10-17. Under the configuration folder the
    /// job saved, when it saved one.
    func testTheTranscriptIsWhereClaudeCodeKeepsIt() throws {
        let reader = DarwinClaudeJobReader(transcripts: URL(fileURLWithPath: "/Users/owner/.claude/projects"))
        let job = ClaudeJob(
            id: "f7276d63", name: nil, cwd: "/Users/owner/development/my/tez_taxi.app",
            state: nil, updatedAt: nil, sessionID: "f7276d63-0338"
        )

        XCTAssertEqual(
            reader.transcript(of: job)?.path,
            "/Users/owner/.claude/projects/-Users-owner-development-my-tez-taxi-app/f7276d63-0338.jsonl"
        )
        let elsewhere = ClaudeJob(
            id: "f7276d63", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "s",
            login: ClaudeLogin(configDirectory: "/Users/owner/.claude-work")
        )
        XCTAssertEqual(reader.transcript(of: elsewhere)?.path, "/Users/owner/.claude-work/projects/-w/s.jsonl")
        XCTAssertEqual(DarwinClaudeJobReader.projectFolder(of: "/Users/owner/проект"), "-Users-owner-------")
    }

    /// Claude Code moves the conversation of a job that went into a worktree
    /// under the worktree's folder, title file and all, and `cwd` of the
    /// job's file stays at the checkout (`hisbible`, 2026-11-15): the
    /// conversation is found by its identifier, the newest when two folders
    /// hold it, and the folder found is looked for again only once it is gone.
    func testAConversationAWorktreeTookIsFoundByItsIdentifier() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-projects-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func conversation(in folder: String, named name: String, at moment: TimeInterval) throws -> URL {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("s", isDirectory: true), withIntermediateDirectories: true)
            let title = directory.appendingPathComponent("s/custom-title.json")
            try Data(#"{"customTitle":"\#(name)"}"#.utf8).write(to: title)
            let transcript = directory.appendingPathComponent("s.jsonl")
            try lines(#"{"type":"user"}"#).write(to: transcript)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: moment)], ofItemAtPath: transcript.path)
            return directory
        }
        let moved = try conversation(in: "-w--claude-worktrees-x", named: "in-the-worktree", at: 2_000_000_000)
        let older = try conversation(in: "-other", named: "older", at: 1_000_000_000)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("-w", isDirectory: true), withIntermediateDirectories: true)

        let reader = DarwinClaudeJobReader(transcripts: root)
        let job = ClaudeJob(id: "f7276d63", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "s")

        XCTAssertEqual(reader.forgottenName(of: job), "in-the-worktree")
        XCTAssertEqual(reader.transcript(of: job)?.path, moved.appendingPathComponent("s.jsonl").path)
        try FileManager.default.removeItem(at: moved)
        XCTAssertEqual(reader.forgottenName(of: job), "older", "the one folder left that holds it")
        try FileManager.default.removeItem(at: older)
        XCTAssertNil(reader.forgottenName(of: job))
        XCTAssertEqual(reader.transcript(of: job)?.path, root.appendingPathComponent("-w/s.jsonl").path,
                       "where it would be when no folder holds it")
    }

    /// A job its file names is not looked up at all, and a transcript that has
    /// not moved is not read again.
    func testOnlyAnUnnamedJobsTranscriptIsReadAndOnlyWhenItMoves() {
        let counter = JobReadCounter()
        let tail = lines(#"{"type":"custom-title","customTitle":"saqlume-2","sessionId":"s"}"#)
        let reader = DarwinClaudeJobReader(
            transcripts: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-projects"),
            excerpt: { _ in counter.readOnce(); return (Data(), tail) },
            stamp: { _ in
                DarwinClaudeJobReader.Stamp(modified: 10, nanoseconds: counter.modified(), size: 400)
            }
        )
        let unnamed = ClaudeJob(id: "f7276d63", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "s")
        let named = ClaudeJob(id: "f7276d63", name: "saqlume-2", cwd: "/w", state: nil, updatedAt: nil, sessionID: "s")

        XCTAssertNil(reader.forgottenName(of: named))
        XCTAssertEqual(counter.reads(), 0, "a job that kept its name has nothing forgotten")
        XCTAssertEqual(reader.forgottenName(of: unnamed), "saqlume-2")
        XCTAssertEqual(reader.forgottenName(of: unnamed), "saqlume-2")
        XCTAssertEqual(counter.reads(), 1, "a transcript that has not moved is not read again")
        counter.touch()
        XCTAssertEqual(reader.forgottenName(of: unnamed), "saqlume-2")
        XCTAssertEqual(counter.reads(), 2)
    }

    /// The default seams against a real file longer than the end that is
    /// read: the name before the first turn is found at the start.
    func testItReadsAForgottenNameFromARealTranscript() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-projects-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("-w", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var bytes = lines(#"{"type":"custom-title","customTitle":"saqlume-2","sessionId":"s"}"#)
        let turn = lines(#"{"type":"assistant","message":{"content":"\#(String(repeating: "x", count: 1000))"}}"#)
        while bytes.count < 2 * DarwinClaudeJobReader.transcriptTailByteCount { bytes.append(turn) }
        try bytes.write(to: folder.appendingPathComponent("s.jsonl"))

        let reader = DarwinClaudeJobReader(transcripts: root)
        let job = ClaudeJob(id: "f7276d63", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "s")

        XCTAssertEqual(reader.forgottenName(of: job), "saqlume-2")
        XCTAssertNil(reader.forgottenName(of: ClaudeJob(
            id: "f7276d64", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "missing"
        )))
    }

    /// `f7276d63` after its `/rename` inside the job: Claude Code writes the
    /// name beside the conversation too, and that small file is read before
    /// the transcript is.
    func testTheTitleFileIsReadBeforeTheTranscript() {
        let reader = DarwinClaudeJobReader(
            transcripts: URL(fileURLWithPath: "/p"),
            contents: { url in
                url.path == "/p/-w/s/custom-title.json" ? Data(#"{"customTitle":"saqlume-2"}"#.utf8) : nil
            },
            excerpt: { _ in XCTFail("the transcript is not read"); return nil },
            stamp: { _ in DarwinClaudeJobReader.Stamp(modified: 10, size: 30) }
        )
        let job = ClaudeJob(id: "f7276d63", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "s")

        XCTAssertEqual(reader.forgottenName(of: job), "saqlume-2")
    }

    /// A folder of conversations as the window cases need it: when each
    /// title file and each transcript was written, the session files, and
    /// another job that goes on with one of the conversations.
    private func windowReader(
        titles: [String: String],
        titleWritten: [String: TimeInterval] = [:],
        transcriptWritten: [String: TimeInterval],
        sessionFiles: [String: [String: Any]] = [:],
        counter: JobReadCounter = JobReadCounter()
    ) -> DarwinClaudeJobReader {
        let other = try! JSONSerialization.data(withJSONObject: ["cwd": "/w", "sessionId": Self.anotherJobs])
        let sessionFiles = sessionFiles.mapValues { try! JSONSerialization.data(withJSONObject: $0) }
        return DarwinClaudeJobReader(
            directory: URL(fileURLWithPath: "/jobs"),
            transcripts: URL(fileURLWithPath: "/p"),
            sessions: URL(fileURLWithPath: "/sessions"),
            list: { url in
                switch url.path {
                case "/jobs": ["fbe0dec7", "aaaaaaaa"]
                case "/p/-w": Array(titles.keys) + transcriptWritten.keys.map { $0 + ".jsonl" } + ["memory"]
                case "/sessions": Array(sessionFiles.keys)
                default: nil
                }
            },
            contents: { url in
                if url.path == "/jobs/aaaaaaaa/state.json" { return other }
                if url.deletingLastPathComponent().path == "/sessions" {
                    return sessionFiles[url.lastPathComponent]
                }
                let entry = url.deletingLastPathComponent().lastPathComponent
                guard url.lastPathComponent == "custom-title.json", let title = titles[entry] else { return nil }
                counter.readOnce()
                return Data(#"{"customTitle":"\#(title)"}"#.utf8)
            },
            stamp: { url in
                if url.path == "/jobs/aaaaaaaa/state.json" { return .init(modified: 1, size: 1) }
                let name = url.lastPathComponent
                if name.hasSuffix(".jsonl"), let at = transcriptWritten[String(name.dropLast(6))] {
                    return .init(modified: Int(at), size: 20)
                }
                let entry = url.deletingLastPathComponent().lastPathComponent
                guard name == "custom-title.json", titles[entry] != nil else { return nil }
                return .init(modified: Int(titleWritten[entry] ?? 0), size: 20)
            }
        )
    }

    private static let made: TimeInterval = 1_792_254_287
    private static let window = "6ee8f8a2-5117-4f63-b547-f2483270fa37"
    private static let anotherJobs = "33333333-a966-4615-b495-e91ed838b702"
    private static let newConversation = ClaudeJob(
        id: "f520f47f", name: nil, cwd: "/w", state: "working", updatedAt: nil,
        sessionID: "f520f47f-6a63-42f6-91c2-cb99921a12d5",
        createdAt: Date(timeIntervalSince1970: made)
    )

    /// `f520f47f` on 2026-10-17: `/rename saq3` in a window on `6ee8f8a2` with
    /// no turn in it, and 21 seconds later a job on a new conversation with no
    /// file yet. The window stays open and its session file names the job it
    /// parked, which says whose name it is however long the owner took.
    func testAJobGivenANewConversationTakesTheNameOfTheWindowThatParkedIt() {
        let counter = JobReadCounter()
        let reader = windowReader(
            titles: [Self.window: "saq3", Self.anotherJobs: "theirs"],
            titleWritten: [Self.window: Self.made - 21],
            transcriptWritten: [Self.window: Self.made + 3600, Self.anotherJobs: Self.made],
            sessionFiles: [
                "28346.json": ["sessionId": Self.window, "parkedJobId": "f520f47f", "name": "saq3"],
                "26170.json": ["sessionId": Self.newConversation.sessionID!, "jobId": "f520f47f"],
            ],
            counter: counter
        )

        XCTAssertEqual(reader.forgottenName(of: Self.newConversation), "saq3")
        XCTAssertEqual(reader.forgottenName(of: Self.newConversation), "saq3")
        XCTAssertEqual(counter.reads(), 1, "found once a job")
    }

    /// `fbe0dec7` the same day: its window on `4469fca9` was closed, and wrote
    /// its transcript last 2.7 seconds after the job was made. Of the renamed
    /// conversations of the folder no job and no open window goes on with,
    /// that one; one written long after, another job's, or an open window's
    /// written the same second, is not.
    func testAJobWhoseWindowIsGoneTakesTheNameOfTheConversationThatHandedItOver() {
        let older = "11111111-a966-4615-b495-e91ed838b702"
        let open = "22222222-a966-4615-b495-e91ed838b702"
        let reader = windowReader(
            titles: [Self.window: "saq", older: "old", open: "busy", Self.anotherJobs: "theirs"],
            transcriptWritten: [
                Self.window: Self.made + 2.7, older: Self.made + 40, open: Self.made, Self.anotherJobs: Self.made,
            ],
            sessionFiles: ["30000.json": ["sessionId": open, "name": "busy"]]
        )

        XCTAssertEqual(reader.forgottenName(of: Self.newConversation), "saq")
        XCTAssertNil(reader.forgottenName(of: ClaudeJob(
            id: "fbe0dec8", name: nil, cwd: "/w", state: nil, updatedAt: nil, sessionID: "x",
            createdAt: Date(timeIntervalSince1970: Self.made + 600)
        )), "a window that handed over nothing then is not its window")
    }

    private func lines(_ lines: String...) -> Data {
        Data(lines.map { $0 + "\n" }.joined().utf8)
    }

    /// A file of the shape Claude Code 2.1.300 writes, with the fields that are
    /// the conversation's own words left out unless a case puts them in.
    private func payload(
        name: String? = "dartboard",
        cwd: String? = "/Users/owner/development/my/dartboard",
        state: String? = "done",
        updatedAt: String? = "2026-10-15T03:15:22.246Z",
        sessionID: String? = "5f2a9d1e-77c0-4f4e-9a52-2b9c6e1d0a3b",
        extra: [String: Any] = [:]
    ) -> Data {
        var object: [String: Any] = ["template": "bg", "createdAt": "2026-10-14T18:59:01.000Z"]
        object["name"] = name
        object["cwd"] = cwd
        object["state"] = state
        object["updatedAt"] = updatedAt
        object["sessionId"] = sessionID
        object.merge(extra) { _, new in new }
        return try! JSONSerialization.data(withJSONObject: object)
    }
}

/// Counting reads across a `@Sendable` seam, which is what the reader's
/// injection points are.
private final class JobReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var readCount = 0
    private var modifiedNanosecond = 0

    func readOnce() { lock.withLock { readCount += 1 } }
    func reads() -> Int { lock.withLock { readCount } }
    func modified() -> Int { lock.withLock { modifiedNanosecond } }
    func touch() { lock.withLock { modifiedNanosecond += 1 } }
}
