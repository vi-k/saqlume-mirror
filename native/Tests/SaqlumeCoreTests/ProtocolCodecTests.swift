import Foundation
import XCTest
@testable import SaqlumeCore

final class ProtocolCodecTests: XCTestCase {
    func testEveryRouteHasAFixtureBothSidesCanRead() throws {
        // The contract used to exist only as an agreement between two hand-written
        // implementations. These files are the contract; Dart reads the same ones.
        // A route whose payload has several shapes (`tracker_change`) has a
        // line for each.
        for kind in HelperRouteKind.allCases {
            let lines = try fixtureLine("requests/\(kind.rawValue)")
                .split(separator: "\n").map(String.init)
            XCTAssertFalse(lines.isEmpty, kind.rawValue)
            for line in lines {
                let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
                XCTAssertEqual(request.type, kind.rawValue)
                let route = try HelperRouteRequest.decode(kind: kind, payload: request.payload)
                XCTAssertEqual(route.kind, kind.readAs)
            }
        }
    }

    func testARateLimitsBodyIsReadStrictly() throws {
        func body(_ edit: (inout [String: JSONValue]) -> Void) throws -> HelperRouteRequest {
            var payload: [String: JSONValue] = [
                "vendor": .string("claude"),
                "session_id": .string("session-1"),
                "five_hour": .object([
                    "used_percentage": .number(32.5), "resets_at": .number(1_764_770_400),
                ]),
                "timestamp": .string("2026-12-03T13:00:00Z"),
            ]
            edit(&payload)
            return try HelperRouteRequest.decode(kind: .rateLimits, payload: payload)
        }
        guard case let .rateLimits(report) = try body({ _ in }) else {
            return XCTFail("not a rate_limits request")
        }
        XCTAssertEqual(report.sessionID, "session-1")
        XCTAssertEqual(report.windows[.fiveHour]?.usedPercentage, 32.5)
        XCTAssertEqual(
            report.windows[.fiveHour]?.resetsAt, Date(timeIntervalSince1970: 1_764_770_400))
        XCTAssertNil(report.windows[.sevenDay])
        guard case let .rateLimits(none) = try body({ $0["five_hour"] = nil }) else {
            return XCTFail("not a rate_limits request")
        }
        XCTAssertTrue(none.windows.isEmpty)

        XCTAssertThrowsError(try body { $0["session_id"] = nil })
        XCTAssertThrowsError(try body { $0["vendor"] = .string("codex") })
        XCTAssertThrowsError(try body { $0["extra"] = .number(1) })
        XCTAssertThrowsError(
            try body {
                $0["five_hour"] = .object([
                    "used_percentage": .string("32"), "resets_at": .number(1_764_770_400),
                ])
            })
    }

    /// The panel writes the sentence explaining a rule, because that sentence has a
    /// language and the helper has no notion of one. This list is what keeps the two
    /// halves talking about the same rules: a rule added here and forgotten there
    /// would reach the owner as an alert nothing explains.
    func testTheRuleListNamesExactlyTheRulesThatRun() throws {
        let data = try Data(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("protocol/fixtures/rules.json")
        )
        let listed = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["rules"] as? [String]
        )

        XCTAssertEqual(listed, DefaultRules.all.map(\.id))
    }

    func testAnAdditiveRouteAcceptsAFieldFromANewerBuild() throws {
        let line = try fixtureLine("policy/additive-accepts-unknown-field")
        let request = try ProtocolCodec.decodeRequest(Data(line.utf8))

        let route = try HelperRouteRequest.decode(kind: .updateSettings, payload: request.payload)

        XCTAssertEqual(route.kind, .updateSettings)
    }

    /// A length is a whole positive number of rows. Anything else is a caller
    /// that has lost track of itself, and this route spends the machine's time:
    /// every row it grants is another process whose arguments get read.
    func testTheLengthOfTheProcessListIsARealLength() throws {
        for bad: JSONValue in [.number(0), .number(-3), .number(7.5), .string("7"), .null] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(
                    kind: .setProcessRows,
                    payload: ["rows": bad]
                ),
                "\(bad) is not a length"
            )
        }
        // And a length above what the machine affords is the settings' business
        // rather than the door's: it is clamped there, so it arrives here whole.
        let route = try HelperRouteRequest.decode(
            kind: .setProcessRows,
            payload: ["rows": .number(5_000)]
        )
        XCTAssertEqual(route, .setProcessRows(rows: 5_000))
    }

    /// A row's processes are a list of pairs, each process once: an empty
    /// list, a process twice or a pair with a field more is a caller that lost
    /// track of the row it asks about.
    /// A check names the question it is about and nothing else: it reads the
    /// processes of a question about signals.
    func testACheckOfAStopNamesItsQuestionAndNothingMore() throws {
        let read = try HelperRouteRequest.decode(
            kind: .checkStop,
            payload: ["challenge_id": .string("challenge-1")]
        )
        XCTAssertEqual(read, .checkStop("challenge-1"))
        XCTAssertThrowsError(
            try HelperRouteRequest.decode(
                kind: .checkStop,
                payload: ["challenge_id": .string("challenge-1"), "pid": .number(1)]
            )
        )
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .checkStop, payload: [:]))
    }

    func testTheProcessesOfARowAreReadAsPairsEachOnce() throws {
        func pair(_ pid: Double, _ fields: [String: JSONValue] = [:]) -> JSONValue {
            .object(["pid": .number(pid), "started_at": .string("2026-08-24T06:00:00.000Z")]
                .merging(fields) { _, new in new })
        }
        let read = try HelperRouteRequest.decode(
            kind: .prepareProcessesStop,
            payload: ["processes": .array([pair(4242), pair(4243)])]
        )
        guard case let .prepareProcessesStop(named) = read else {
            return XCTFail("\(read)")
        }
        XCTAssertEqual(named.map(\.pid), [4242, 4243])
        for bad: JSONValue in [
            .array([]),
            .array([pair(4242), pair(4242)]),
            .array([pair(4242, ["session_id": .string("s")])]),
            .array([pair(1)]),
            .array([.number(4242)]),
            .object(["pid": .number(4242)]),
        ] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(
                    kind: .prepareProcessesStop,
                    payload: ["processes": bad]
                ),
                "\(bad) is not a row"
            )
        }
    }

    /// The owner's sections travel as the panel and the big window write them:
    /// a section with no name is a deletion, a session with no section is one
    /// taken out of its section.
    func testTheOwnersSectionsAreReadAsWritten() throws {
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setAgentSection, payload: [
                "id": .string("s1"), "folder": .string("~/d/tez"), "name": .string("срочные баги"),
            ]),
            .setAgentSection(AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "срочные баги"))
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setAgentSection, payload: [
                "id": .string("s1"), "name": .null,
            ]),
            .deleteAgentSection(id: "s1")
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setSessionSection, payload: [
                "session_id": .string("process-claude-502-1-2"), "section_id": .null,
            ]),
            .setSessionSection(sessionID: "process-claude-502-1-2", sectionID: nil)
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setSectionOrder, payload: [
                "names": .array([.string("agents_section:s1"), .string("agents_folder:85")]),
            ]),
            .setSectionOrder(names: ["agents_section:s1", "agents_folder:85"])
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setSectionColour, payload: [
                "name": .string("agents_folder:85"), "colour": .string("rose"),
            ]),
            .setSectionColour(name: "agents_folder:85", colour: "rose")
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setSectionColour, payload: [
                "name": .string("agents_section:s1"), "colour": .null,
            ]),
            .setSectionColour(name: "agents_section:s1", colour: nil)
        )
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setSectionColour, payload: [
                "name": .string("agents_folder:85"), "colour": .string("red"), "path": .string("~/мой код"),
            ]),
            .setSectionColour(name: "agents_folder:85", colour: "red", path: "~/мой код")
        )
    }

    func testAMisshapenSectionRequestIsRefused() {
        let tooMany = (0...Settings.maximumAgentSections).map { JSONValue.string("n\($0)") }
        let bad: [(HelperRouteKind, [String: JSONValue])] = [
            // A deletion names nothing but the section.
            (.setAgentSection, ["id": .string("s1"), "name": .null, "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string("s/1"), "name": .string("x"), "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string(String(repeating: "s", count: 65)),
                                "name": .string("x"), "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("   "), "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("a\nb"), "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("a\u{7}b"), "folder": .string("~/d")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("x"), "folder": .string("d/tez")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("x")]),
            (.setAgentSection, ["id": .string("s1"), "name": .string("x"), "folder": .string("~/d"),
                                "extra": .bool(true)]),
            (.setSessionSection, ["session_id": .string("p1")]),
            (.setSessionSection, ["session_id": .string("../p1"), "section_id": .null]),
            (.setSessionSection, ["session_id": .string("p1"), "section_id": .string("s 1")]),
            (.setSectionOrder, ["names": .array([])]),
            (.setSectionOrder, ["names": .array([.string("a"), .string("a")])]),
            (.setSectionOrder, ["names": .array(tooMany)]),
            (.setSectionOrder, ["names": .array([.string("~/d/tez")])]),
            (.setSectionOrder, ["names": .string("a")]),
            (.setSectionColour, ["name": .string(""), "colour": .string("rose")]),
            (.setSectionColour, ["name": .string("a"), "colour": .string("ro se")]),
            (.setSectionColour, ["name": .string("a")]),
            // The panel's own colours went with the fields that told them
            // from the owner's.
            (.setSectionColour, ["name": .string("a"), "colour": .string("rose"),
                                 "by_owner": .bool(false), "present": .array([])]),
        ]

        for (kind, payload) in bad {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: kind, payload: payload),
                "\(kind) \(payload) should be refused"
            )
        }
    }

    func testAStrictRouteRefusesAFieldFromANewerBuild() throws {
        let line = try fixtureLine("policy/strict-refuses-unknown-field")
        let request = try ProtocolCodec.decodeRequest(Data(line.utf8))

        // An unexpected field on a route that authorises signals to processes means
        // an intent this build does not understand.
        XCTAssertThrowsError(
            try HelperRouteRequest.decode(kind: .prepareStop, payload: request.payload)
        )
    }

    func testAStrictRoutePassesOverAFieldItsSenderNamesIgnorable() throws {
        let line = try fixtureLine("policy/strict-passes-over-an-ignorable-field")
        var payload = try ProtocolCodec.decodeRequest(Data(line.utf8)).payload

        // A bridge newer than the helper names the fields a helper built
        // before them may pass over; the helper reads the rest.
        guard case let .hookEvent(event) = try HelperRouteRequest.decode(kind: .hookEvent, payload: payload) else {
            return XCTFail("not a hook event")
        }
        XCTAssertEqual(event.event, "Stop")

        // Unnamed, the same field is an intent this build does not understand.
        payload[HookEvent.ignorableKey] = nil
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .hookEvent, payload: payload))
    }

    private func fixtureLine(_ name: String) throws -> String {
        let data = try fixture(named: name)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    func testDecodesFixturesAndRoundTripsResponses() throws {
        let hello = try fixture(named: "hello-request")
        let snapshot = try fixture(named: "snapshot-response")
        let error = try fixture(named: "error-response")

        let request = try ProtocolCodec.decodeRequest(hello)
        XCTAssertEqual(request.requestID, "req-1")

        let snapshotResponse = try ProtocolCodec.decodeResponse(snapshot)
        let snapshotPayload = try XCTUnwrap(snapshotResponse.payload)
        let decodedSnapshot = try Snapshot(payload: snapshotPayload)
        XCTAssertEqual(decodedSnapshot.hookConfigurationStamp, "9f2c41d0a7b3e5c6")
        // The sessions the helper calls live, which the window's tracker
        // judges a holder by.
        XCTAssertEqual(decodedSnapshot.liveSessions, [
            "claude 019a6d42-1c3b-7e85-a2f4-5b9c8d7e6f10", "codex 019a5f3c-7b2e-7d41-9c08-3e5b1a6f2d90",
        ])
        // The thread a codex window left by `/new` and still holds under,
        // and nothing on a row that says none (task 308).
        XCTAssertEqual(
            decodedSnapshot.agents.first { $0.vendor == .codex }?.previousThreadId,
            "019a5f3b-11c4-7a20-8e6d-2f4c9b0a7e15")
        XCTAssertNil(decodedSnapshot.agents.first { $0.vendor == .claude }?.previousThreadId)
        // A reset of a login's week and of the week of its model, told already.
        XCTAssertEqual(decodedSnapshot.limitCalls, [LimitCall(
            id: "claude:c1@reset@1787184000",
            kind: .reset,
            at: Date(timeIntervalSince1970: 1_787_184_000),
            facts: [
                LimitFact(.limitReset(.sevenDay, of: "c1"), used: 97),
                LimitFact(.limitReset(.model("Fable"), of: "c1"), used: 82),
            ],
            announced: true,
            telegram: true
        )])
        // A wrong value in the settings file, told already (task 558).
        let problems = try XCTUnwrap(decodedSnapshot.settingsProblems)
        XCTAssertEqual(
            [problems.kind, problems.key, problems.found, problems.kept],
            ["not_allowed", "runs.at_once", "40", "3"])
        XCTAssertEqual(problems.count, 2)
        XCTAssertEqual(problems.line, 4)
        XCTAssertEqual(problems.allowed, .init(.integer(1...14)))
        XCTAssertTrue(problems.announced)
        // A release found and its line put away (task 520).
        XCTAssertEqual(decodedSnapshot.updates, UpdatesShown(
            ask: false, currentVersion: "0.6.0", checkedAt: Date(timeIntervalSince1970: 1_787_184_000),
            newer: .init(
                version: "0.6.1", url: URL(string: "https://github.com/vi-k/saqlume-mirror/releases/tag/v0.6.1")!,
                dismissed: true)))
        XCTAssertEqual(
            try ProtocolCodec.encodeDomain(XCTUnwrap(decodedSnapshot.updates)).keys.sorted(),
            ["ask", "checked_at", "current_version", "newer"])
        // What waits for the owner's press (task 560).
        let asks = try XCTUnwrap(decodedSnapshot.settingAsks)
        XCTAssertEqual(asks.map(\.by), ["file", "session"])
        XCTAssertEqual(asks.map(\.now), [.string("allow"), .string("ask")])
        XCTAssertEqual(asks.map(\.sessionID), [nil, "codex-42-1755648000"])
        XCTAssertEqual(asks.last?.sessionCwd, "~/development/my/saqlume")
        XCTAssertEqual(decodedSnapshot.settingAsksMore, 2)
        // A conversation Claude Code unloaded, beside the rows that are processes.
        XCTAssertEqual(decodedSnapshot.unloadedSessions, [UnloadedSession(
            id: "job-claude-501-bb0b8993",
            jobId: "bb0b8993",
            // What a tracker names the conversation's holder by.
            conversationId: "7c1a2e40-5d3b-4f6a-9e8c-1b2d3f4a5c6e",
            name: "dartboard",
            cwd: "~/development/my/dartboard",
            cwdBasename: "dartboard",
            jobState: "done",
            unloadedAt: Date(timeIntervalSince1970: 1_792_034_122.246),
            accountSlot: "c1",
            cliVersion: "2.1.309",
            // The conversation History shows while the job sleeps.
            conversation: ConversationMark(key: "claude:7c1a2e40-5d3b-4f6a-9e8c-1b2d3f4a5c6e", length: 42)
        )])
        // A tab that shows background conversations, in one it did not name,
        // and stopped by Ctrl+Z in it.
        XCTAssertEqual(decodedSnapshot.viewers, [ViewerSession(
            id: "viewer-claude-501-51840-1792034400000000",
            name: "claude agents",
            pid: 51840,
            startedAt: Date(timeIntervalSince1970: 1_792_034_400),
            tty: "ttys012",
            ttyLeader: 51102,
            cwd: "~/development/my/saqlume",
            cwdBasename: "saqlume",
            inConversation: true,
            stopped: true
        )])
        // A phone a session holds, with the owner and a session that is gone
        // waiting behind it.
        XCTAssertEqual(decodedSnapshot.deviceLeases, [DeviceLeaseEntry(
            device: "R5CX61HDS1H",
            platform: .android,
            holder: LeaseHolderView(
                kind: "session", vendor: .codex, name: "TT-2356 team_logger",
                cwd: "~/development/my/saqlume", rowId: "codex-42-1755648000", live: true
            ),
            until: Date(timeIntervalSince1970: 1_787_198_400),
            apps: ["com.example.app"],
            waiting: [
                LeaseWaiterEntry(holder: .owner, until: Date(timeIntervalSince1970: 1_787_187_600)),
                LeaseWaiterEntry(
                    holder: LeaseHolderView(
                        kind: "session", vendor: .claude, name: nil, cwd: nil, rowId: nil, live: false
                    ),
                    until: Date(timeIntervalSince1970: 1_787_185_800),
                    among: ["Galaxy A55 5G", "iPhone 17"]
                ),
            ],
            claim: true
        )])
        // The other device that will do for that session, shut down.
        XCTAssertEqual(decodedSnapshot.deviceQueues, [DeviceQueueEntry(
            device: "B3712645-07E7-41D3-A5BD-5695618B793E",
            title: "iPhone 17",
            platform: .ios,
            off: true,
            waiting: [LeaseWaiterEntry(
                holder: LeaseHolderView(
                    kind: "session", vendor: .claude, name: nil, cwd: nil, rowId: nil, live: false
                ),
                until: Date(timeIntervalSince1970: 1_787_185_800),
                among: ["Galaxy A55 5G", "iPhone 17"]
            )]
        )])
        // Two installs the guard let through without a lease, newest first:
        // one with its app, one whose app the bridge did not read, by a
        // session that is gone.
        XCTAssertEqual(decodedSnapshot.deviceLeaseJournal, [
            DeviceLeaseJournalEntry(
                device: "R5CX61HDS1H", platform: .android,
                at: Date(timeIntervalSince1970: 1_787_184_600),
                what: "adb install", app: "com.other.app",
                holder: LeaseHolderView(
                    kind: "session", vendor: .claude, name: "observer-sessions-e2",
                    cwd: "~/development/tez/monorepo/.claude/worktrees/TT-2740",
                    rowId: "claude-4498-1787998000", live: true
                )
            ),
            DeviceLeaseJournalEntry(
                device: "00008110-001600DE0E0B801E", platform: .ios,
                at: Date(timeIntervalSince1970: 1_787_183_700),
                what: "devicectl device uninstall app", app: nil,
                holder: LeaseHolderView(
                    kind: "session", vendor: .codex, name: nil, cwd: nil, rowId: nil, live: false
                )
            ),
        ])
        // The heavy runs' desk, held by the owner: a holder of a known
        // session with its lock and what its tree uses, one of none still
        // taking its place and stopping, a waiter, two places outside the
        // queue and three sessions' runs past it, one for each reason. A
        // field no build knows is no hindrance (task 151), and neither is a
        // row of a kind none knows (task 150).
        XCTAssertEqual(decodedSnapshot.loadDesk, LoadDeskState(
            held: true,
            places: 4,
            share: LoadShare(cpus: 3, memoryMB: 8192),
            files: false,
            holders: [
                LoadDeskHolder(
                    token: "0123456789abcdef0123456789abcdef", place: 1, session: "codex-42-1755648000",
                    cwd: "/Users/me/development/my/saqlume/.claude/worktrees/load-desk",
                    label: "check.sh --fast", command: ["scripts/check.sh", "--fast"],
                    since: Date(timeIntervalSince1970: 1_787_182_800),
                    heldSince: Date(timeIntervalSince1970: 1_787_183_280),
                    stopping: false, sessionName: "TT-2356 team_logger", cores: 6.9,
                    share: LoadShare(cpus: 7, memoryMB: 9216)
                ),
                LoadDeskHolder(
                    token: "fedcba9876543210fedcba9876543210", place: 2, session: nil,
                    cwd: "/Users/me/development/my/hisbible", label: "swift test", command: ["swift", "test"],
                    since: Date(timeIntervalSince1970: 1_787_183_700), heldSince: nil, stopping: true
                ),
            ],
            waiting: [LoadDeskWaiter(
                token: "00112233445566778899aabbccddeeff", position: 1, session: nil,
                cwd: "/Users/me/development/my/denary", label: "tlc Queue", command: ["tlc", "Queue"],
                since: Date(timeIntervalSince1970: 1_787_183_880), passedBy: true
            )],
            outside: [LoadTakenPlace(place: 3, label: "hisbible check.sh"), LoadTakenPlace(place: 4, label: nil)],
            cpus: 14,
            sessionRuns: [
                LoadSessionRun(
                    key: "81234-1787183100000000", session: "claude-81000-1787180000000000",
                    sessionName: "saqlume-150", cwd: "/Users/me/development/my/saqlume/.claude/worktrees/runs-outside",
                    command: ["flutter", "test"], since: Date(timeIntervalSince1970: 1_787_183_100),
                    noticedAt: Date(timeIntervalSince1970: 1_787_183_220), cores: 12.4, why: .noWrapper, told: true),
                LoadSessionRun(
                    key: "81300-1787183200000000", session: "codex-42-1755648000", sessionName: nil,
                    cwd: "/Users/me/development/my/hisbible", command: ["swift", "test"],
                    since: Date(timeIntervalSince1970: 1_787_183_200),
                    noticedAt: Date(timeIntervalSince1970: 1_787_183_320), cores: 6, why: .sandbox, told: false),
                LoadSessionRun(
                    key: "81400-1787183300000000", session: "codex-42-1755648000",
                    sessionName: "TT-2356 team_logger", cwd: "/Users/me/development/my/denary",
                    command: ["make", "-j8"], since: Date(timeIntervalSince1970: 1_787_183_300),
                    noticedAt: Date(timeIntervalSince1970: 1_787_183_420), cores: 5.5, why: .notQueued, told: true),
            ],
            orders: 3
        ))
        // Written back, the places stand first without a kind and the runs
        // after them with theirs; the row of the unknown kind is gone.
        let desk = try XCTUnwrap(decodedSnapshot.loadDesk)
        let written = try ProtocolCodec.encodeDomain(desk)
        guard case let .array(outside)? = written["outside"] else { return XCTFail("\(written)") }
        let kinds: [JSONValue?] = outside.map { value -> JSONValue? in
            guard case let .object(row) = value else { return nil }
            return row["kind"]
        }
        XCTAssertEqual(kinds, [
            nil, nil, .string("session_run"), .string("session_run"), .string("session_run"),
        ])
        if case let .object(run)? = outside.last {
            XCTAssertEqual(run["noticed_at"], .string("2026-08-19T23:50:20.000Z"))
            XCTAssertEqual(run["session_name"], .string("TT-2356 team_logger"))
            XCTAssertEqual(run["why"], .string("not_queued"))
        }
        XCTAssertEqual(written["cpus"], .number(14))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(LoadDeskState.self, from: written), desk)
        // `describe_load` reads the places and none of the runs.
        let described = LoadDeskReading.payload(
            desk, runs: .queued, mine: nil, myName: nil, name: { _ in nil }, home: "/Users/me")
        var bare = desk
        bare.sessionRuns = []
        XCTAssertEqual(
            described,
            LoadDeskReading.payload(bare, runs: .queued, mine: nil, myName: nil, name: { _ in nil }, home: "/Users/me"))
        // The limits of two logins: the shared one heard only the week, and
        // `c1` both windows. A window sits under its own key, and the shared
        // login has no `account_slot`.
        XCTAssertEqual(decodedSnapshot.rateLimits, [
            LoginRateLimits(
                accountSlot: nil,
                windows: [.sevenDay: RateLimitWindow(
                    usedPercentage: 90, resetsAt: Date(timeIntervalSince1970: 1_787_356_800))],
                receivedAt: Date(timeIntervalSince1970: 1_787_183_400)
            ),
            LoginRateLimits(
                accountSlot: "c1",
                windows: [
                    .fiveHour: RateLimitWindow(
                        usedPercentage: 32.5, resetsAt: Date(timeIntervalSince1970: 1_787_194_800)),
                    .sevenDay: RateLimitWindow(
                        usedPercentage: 71, resetsAt: Date(timeIntervalSince1970: 1_787_565_600)),
                ],
                receivedAt: Date(timeIntervalSince1970: 1_787_183_970)
            ),
        ])
        XCTAssertEqual(decodedSnapshot.host.cpuPercent.percent, 42.5)
        XCTAssertEqual(decodedSnapshot.host.memoryPressure, .unknown)
        XCTAssertEqual(decodedSnapshot.host.thermalState, .serious)
        XCTAssertEqual(decodedSnapshot.host.swapDeltaBytes, 1_073_741_824)
        XCTAssertEqual(decodedSnapshot.host.userProcessCount, 42)
        XCTAssertEqual(decodedSnapshot.host.hasNameService, true)
        // Saqlume's own doing rather than the machine's, and the one field of the
        // sample a helper older than the row drawing it does not send.
        XCTAssertTrue(decodedSnapshot.host.lidHeld)
        XCTAssertEqual(decodedSnapshot.settings.sleepMode, .agentsOnly)
        // The fixture used to carry two empty lists, so neither the agent nor the
        // incident shape was read by anything on either side.
        // Carried as real values for the same reason the agent and incident lists
        // are: a field nobody reads on either side is a field that can rot.
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.programName, "WindowServer")
        // Fully busy cores rather than a share of the machine: every other tool on
        // this Mac says what a process holds as a share of one core, and the
        // threshold that judges it is stated in cores too. The panel was the only
        // place speaking a fourteenth of that, unlabelled — the owner read 0.5%
        // beside `top`'s 8% and concluded the monitoring was broken.
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.cpuCores, CoreEquivalents(cores: 0.45))
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.origin, .system)
        XCTAssertEqual(decodedSnapshot.topConsumers.last?.origin, .owner)
        // The facts a row is acted on by: the pair that names the process, and
        // the three the card is opened for. Carried here for the same reason the
        // lists above are — a field nobody reads on either side can rot.
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.pid, 400)
        XCTAssertEqual(
            decodedSnapshot.topConsumers.first?.startedAt,
            Date(timeIntervalSince1970: 1_787_171_345)
        )
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.residentBytes, 121_307_136)
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.parentName, "launchd")
        // Which session a process came out of, carried on the one row of the three
        // that a session claimed. The other two are the cases with no claim to
        // carry: another user's process, and a session's own root process.
        XCTAssertEqual(decodedSnapshot.topConsumers[1].sessionID, "codex-42-1755648000")
        XCTAssertEqual(decodedSnapshot.topConsumers[1].sessionName, "TT-2356 team_logger")
        XCTAssertNil(decodedSnapshot.topConsumers.first?.sessionID)
        XCTAssertNil(decodedSnapshot.topConsumers.first?.sessionName)
        // The claimed process launchd has adopted is an orphan, and says so
        // only by being one: the other rows carry no key at all.
        XCTAssertEqual(decodedSnapshot.topConsumers[1].orphaned, true)
        XCTAssertNil(decodedSnapshot.topConsumers.first?.orphaned)
        XCTAssertNil(decodedSnapshot.topConsumers.last?.orphaned)
        // One the session let go may be a build daemon, and says which.
        XCTAssertEqual(decodedSnapshot.topConsumers[2].buildDaemon, "gradle")
        XCTAssertNil(decodedSnapshot.topConsumers[1].buildDaemon)
        // One the helper never stops says why; the rest carry no key.
        XCTAssertEqual(decodedSnapshot.topConsumers.last?.stopProtection, "service")
        XCTAssertNil(decodedSnapshot.topConsumers.first?.stopProtection)
        // The model and where the word came from, one of each in the fixture: the
        // owner's session names none and falls to the vendor's setting, and the
        // one a program started named its own on the command line. The program
        // that started that one rides beside it.
        XCTAssertEqual(decodedSnapshot.agents.first?.model, "gpt-5.6-luna")
        XCTAssertEqual(decodedSnapshot.agents.first?.modelSource, "configured")
        XCTAssertNil(decodedSnapshot.agents.first?.parentName)
        XCTAssertEqual(decodedSnapshot.agents.last?.model, "claude-haiku-4-5-20251001")
        XCTAssertEqual(decodedSnapshot.agents.last?.modelSource, "reported")
        // The login a claude session signs in with, as the word the alias gives
        // it; the codex session has none to give.
        XCTAssertEqual(decodedSnapshot.agents.last?.accountSlot, "c2")
        XCTAssertNil(decodedSnapshot.agents.first?.accountSlot)
        // The version of its program the claude session runs, which its path
        // names; the codex session's path names none.
        XCTAssertEqual(decodedSnapshot.agents.last?.cliVersion, "2.1.312")
        XCTAssertNil(decodedSnapshot.agents.first?.cliVersion)
        // How full the claude session's context is, as its status line said;
        // the codex session has no such line.
        XCTAssertEqual(
            decodedSnapshot.agents.last?.contextWindow,
            ContextWindow(usedPercentage: 41.5, totalInputTokens: 123_456, contextWindowSize: 1_000_000))
        XCTAssertNil(decodedSnapshot.agents.first?.contextWindow)
        // The checkout a session in a worktree belongs to, whose sections of
        // the owner's are the session's too; the codex session works in none.
        XCTAssertEqual(decodedSnapshot.agents.last?.project, "~/development/tez/monorepo")
        XCTAssertNil(decodedSnapshot.agents.first?.project)
        // The name the owner gave a job's conversation and Claude Code lost.
        XCTAssertEqual(decodedSnapshot.agents.last?.forgottenName, "observer")
        XCTAssertNil(decodedSnapshot.agents.first?.forgottenName)
        XCTAssertEqual(decodedSnapshot.agents.last?.parentName, "bun")
        XCTAssertEqual(
            decodedSnapshot.agents.last?.parentPath,
            "~/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/worker-service.cjs"
        )
        // And the plugin that program is, the word the row leads with.
        XCTAssertEqual(decodedSnapshot.agents.last?.parentPlugin, "claude-mem")
        XCTAssertNil(decodedSnapshot.agents.first?.parentPlugin)
        // The pin, and the two things about pins that are not rows at all.
        XCTAssertEqual(decodedSnapshot.topConsumers.first?.pinned, true)
        XCTAssertEqual(decodedSnapshot.topConsumers.last?.pinned, false)
        XCTAssertEqual(decodedSnapshot.pinned, PinnedPrograms(notRunning: ["cmux"], hidden: 0))
        XCTAssertEqual(decodedSnapshot.topConsumers[3].programPath, "~/development/my/saqlume/.dart_tool/dart")
        XCTAssertTrue(decodedSnapshot.systemProcessesVisible)
        XCTAssertEqual(decodedSnapshot.agents.first?.vendor, .codex)
        XCTAssertEqual(decodedSnapshot.agents.first?.state, "working")
        XCTAssertEqual(
            decodedSnapshot.agents.first?.startedAt,
            Date(timeIntervalSince1970: 1_787_175_000),
            "a session carries when it started, which is what tells two of one project apart"
        )
        XCTAssertEqual(decodedSnapshot.agents.first?.pid, 4_242)
        XCTAssertEqual(decodedSnapshot.agents.first?.cpuCores, CoreEquivalents(cores: 1.25))
        XCTAssertEqual(decodedSnapshot.agents.first?.memoryBytes, 734_003_200)
        XCTAssertEqual(decodedSnapshot.agents.first?.processCount, 6)
        XCTAssertEqual(decodedSnapshot.agents.first?.name, "TT-2356 team_logger")
        // The terminal a session with none of its own can be reached at, spelled
        // the one way both sides read it.
        XCTAssertNil(decodedSnapshot.agents.first?.tty)
        XCTAssertEqual(decodedSnapshot.agents.first?.ancestorTty, "ttys006")
        // And which session it was started from: the same session, asked whose
        // work this is rather than which tab to open.
        XCTAssertEqual(decodedSnapshot.agents.first?.parentSessionName, "arch")
        XCTAssertEqual(decodedSnapshot.agents.first?.parentSessionId, "claude-4498-1787998000")
        XCTAssertNil(decodedSnapshot.agents.last?.parentSessionName)
        XCTAssertNil(decodedSnapshot.agents.last?.parentSessionId)
        // Which terminal the owner is sitting in, spelled the one way both sides
        // read it.
        XCTAssertEqual(decodedSnapshot.ownerTerminal, "ttys041")
        XCTAssertEqual(decodedSnapshot.agents.first?.stateSource, "agentFile")
        // Beside the source, the one fact that says whether the first of the
        // three is still speaking: this session's hooks last reached the helper
        // a quarter of an hour before the snapshot, and its file is what draws
        // the row now. The second session never had a hook event at all and
        // honestly says nothing.
        XCTAssertEqual(
            decodedSnapshot.agents.first?.lastHookEventAt,
            Date(timeIntervalSince1970: 1_787_183_100)
        )
        XCTAssertNil(decodedSnapshot.agents.last?.lastHookEventAt)
        // When the conversation began, a day before its process: the first
        // row was resumed. The second's conversation is not known.
        XCTAssertEqual(
            decodedSnapshot.agents.first?.conversationStartedAt,
            Date(timeIntervalSince1970: 1_787_044_500)
        )
        XCTAssertNil(decodedSnapshot.agents.last?.conversationStartedAt)
        // And the conversation's own id, which the card shows: the first
        // row's is its codex thread, the second's is not known.
        XCTAssertEqual(
            decodedSnapshot.agents.first?.conversationId,
            "019a5f3c-7b2e-7d41-9c08-3e5b1a6f2d90"
        )
        XCTAssertNil(decodedSnapshot.agents.last?.conversationId)
        // How long a session has been at work rides beside its load: the first
        // agent works and says since when, the second is a reading of processor
        // use and honestly says nothing.
        XCTAssertEqual(
            decodedSnapshot.agents.first?.workingSince,
            Date(timeIntervalSince1970: 1_787_183_400)
        )
        XCTAssertNil(decodedSnapshot.agents.last?.workingSince)
        // Who started the session travels beside the rest of it. The second agent
        // in the fixture is the case the field exists for: a session started by a
        // program rather than by the owner at a terminal.
        XCTAssertEqual(decodedSnapshot.agents.first?.startedBy, "owner")
        XCTAssertEqual(decodedSnapshot.agents.last?.startedBy, "program")
        XCTAssertEqual(decodedSnapshot.agents.last?.name, "observer-sessions-e2")
        // The job a conversation of Claude Code in the background is, which the
        // panel opens it by in a console of its own; the codex session is none.
        XCTAssertEqual(decodedSnapshot.agents.last?.jobId, "b7a261de")
        XCTAssertNil(decodedSnapshot.agents.first?.jobId)
        XCTAssertEqual(decodedSnapshot.incidents.first?.ruleID, "memory_pressure")
        XCTAssertEqual(decodedSnapshot.incidents.first?.severity, "warning")

        let errorResponse = try ProtocolCodec.decodeResponse(error)
        XCTAssertEqual(errorResponse.error?.code, "incompatible_protocol")

        XCTAssertEqual(
            try ProtocolCodec.decodeResponse(ProtocolCodec.encodeResponse(snapshotResponse)),
            snapshotResponse
        )
        XCTAssertEqual(
            try ProtocolCodec.decodeResponse(ProtocolCodec.encodeResponse(errorResponse)),
            errorResponse
        )
    }

    func testRejectsUnknownProtocolVersion() throws {
        var request = try fixture(named: "hello-request")
        request = Data(String(decoding: request, as: UTF8.self).replacingOccurrences(
            of: "\"protocol_version\":1",
            with: "\"protocol_version\":2"
        ).utf8)

        XCTAssertThrowsError(try ProtocolCodec.decodeRequest(request)) { error in
            XCTAssertEqual(error as? ProtocolCodecError, .unsupportedProtocolVersion(2))
        }
    }

    func testRejectsResponseContainingPayloadAndError() {
        let line = Data(
            "{\"protocol_version\":1,\"request_id\":\"req-1\",\"type\":\"snapshot\",\"payload\":{},\"error\":{\"code\":\"bad\",\"message\":\"bad\"}}".utf8
        )

        XCTAssertThrowsError(try ProtocolCodec.decodeResponse(line)) { error in
            XCTAssertEqual(error as? ProtocolCodecError, .invalidMessage)
        }
    }

    func testRejectsResponsesWithoutNonEmptyRequestID() {
        let lines = [
            "{\"protocol_version\":1,\"type\":\"snapshot\",\"payload\":{}}",
            "{\"protocol_version\":1,\"request_id\":null,\"type\":\"snapshot\",\"payload\":{}}",
            "{\"protocol_version\":1,\"request_id\":\"\",\"type\":\"snapshot\",\"payload\":{}}",
        ]

        for line in lines {
            XCTAssertThrowsError(try ProtocolCodec.decodeResponse(Data(line.utf8)))
        }
    }

    func testRejectsNonObjectEnvelopePayloads() {
        for payload in ["null", "[]", "42"] {
            let request = Data(
                "{\"protocol_version\":1,\"request_id\":\"req-1\",\"type\":\"hello\",\"payload\":\(payload)}".utf8
            )
            let response = Data(
                "{\"protocol_version\":1,\"request_id\":\"req-1\",\"type\":\"snapshot\",\"payload\":\(payload)}".utf8
            )

            XCTAssertThrowsError(try ProtocolCodec.decodeRequest(request))
            XCTAssertThrowsError(try ProtocolCodec.decodeResponse(response))
        }
    }

    func testRejectsDomainValuesOutsideSharedWireContract() throws {
        let unknownVendor = try ProtocolCodec.decodeResponse(snapshotResponse(
            agents: "[{\"id\":\"agent-1\",\"vendor\":\"unknown\",\"state\":\"working\",\"cwd_basename\":\"saqlume\"}]"
        ))
        XCTAssertThrowsError(try Snapshot(payload: try XCTUnwrap(unknownVendor.payload)))

        for memoryUsedBytes in ["-1", "9223372036854775808", "18446744073709551616"] {
            let response = try ProtocolCodec.decodeResponse(snapshotResponse(memoryUsedBytes: memoryUsedBytes))
            XCTAssertThrowsError(try Snapshot(payload: try XCTUnwrap(response.payload)))
        }
    }

    func testHostSampleInitializerRejectsByteCountsOutsideSharedRange() {
        let tooLarge = UInt64(Int64.max) + 1
        for (memoryUsedBytes, memoryTotalBytes) in [(tooLarge, UInt64(1)), (UInt64(1), tooLarge)] {
            XCTAssertThrowsError(try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
                cpuPercent: MachineCPUShare(percent: 42.5),
                memoryUsedBytes: memoryUsedBytes,
                memoryTotalBytes: memoryTotalBytes
            )) { error in
                XCTAssertEqual(error as? DomainValidationError, .invalidValue)
            }
        }
    }

    func testHostSampleInitializerRejectsNegativeProcessCount() {
        XCTAssertThrowsError(try HostSample(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            cpuPercent: MachineCPUShare(percent: 42.5),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2,
            userProcessCount: -1
        )) { error in
            XCTAssertEqual(error as? DomainValidationError, .invalidValue)
        }
    }

    func testLegacyHostJSONHasUnknownNetworkStateAndLidStampPreservesKnownState() throws {
        let legacy = try ProtocolCodec.decodeResponse(snapshotResponse())
        let legacySnapshot = try Snapshot(payload: XCTUnwrap(legacy.payload))
        XCTAssertNil(legacySnapshot.host.hasNameService)

        let known = try HostSample(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            cpuPercent: MachineCPUShare(percent: 1),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2,
            hasNameService: false
        ).withLid(held: true, closed: true)
        let payload = try ProtocolCodec.encodeDomain(known)

        XCTAssertEqual(known.hasNameService, false)
        XCTAssertEqual(payload["has_name_service"], .bool(false))
    }

    /// The row of a codex window after `/new` says the thread it left on the
    /// wire, and a row with none says nothing of it; what the row is copied
    /// into keeps it (task 308).
    func testAnAgentRowWritesTheThreadItsWindowLeft() throws {
        let row = AgentSession(
            id: "codex-1", vendor: .codex, state: "waitingInput", cwdBasename: "saqlume",
            startedAt: Date(timeIntervalSince1970: 0), conversationId: "thread-b", pid: 42,
            previousThreadId: "thread-a")
        let payload = try ProtocolCodec.encodeDomain(row)
        XCTAssertEqual(payload["previous_thread_id"], .string("thread-a"))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload).previousThreadId, "thread-a")
        XCTAssertEqual(
            row.with(summary: SessionSummary(overall: "x", now: nil, at: Date(timeIntervalSince1970: 0)),
                     conversation: nil).previousThreadId,
            "thread-a")
        XCTAssertEqual(row.with(own: true).previousThreadId, "thread-a")
        let none = try ProtocolCodec.encodeDomain(AgentSession(
            id: "codex-2", vendor: .codex, state: "waitingInput", cwdBasename: "saqlume",
            startedAt: Date(timeIntervalSince1970: 0), pid: 43))
        XCTAssertNil(none["previous_thread_id"])
    }

    func testHookEventCodableRoundTripPreservesSanitizedLifecycleFields() throws {
        let event = HookEvent(
            vendor: .codex,
            event: "permission_requested",
            sessionID: "session-1",
            cwdBasename: "saqlume",
            timestamp: Date(timeIntervalSince1970: 1_777_000_000),
            permission: "network",
            stopReason: nil,
            subagentID: "subagent-1",
            subagentType: "reviewer"
        )

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601

        XCTAssertEqual(try decoder.decode(HookEvent.self, from: encoder.encode(event)), event)
    }

    func testSharedCodecPreservesFractionalDatesAndDecodesLegacyWholeSeconds() throws {
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let timestamp = try XCTUnwrap(fractionalFormatter.date(from: "2026-08-21T13:14:15.250Z"))
        let event = HookEvent(
            vendor: .codex,
            event: "PostToolUse",
            sessionID: "session-1",
            cwdBasename: "saqlume",
            timestamp: timestamp
        )

        var payload = try ProtocolCodec.encodeDomain(event)
        XCTAssertEqual(payload["timestamp"], .string("2026-08-21T13:14:15.250Z"))
        let decoded = try ProtocolCodec.decodeDomain(HookEvent.self, from: payload)
        XCTAssertEqual(decoded.timestamp.timeIntervalSince1970, timestamp.timeIntervalSince1970)

        payload["timestamp"] = .string("2026-08-21T13:14:15Z")
        let legacy = try ProtocolCodec.decodeDomain(HookEvent.self, from: payload)
        XCTAssertEqual(legacy.timestamp.timeIntervalSince1970, timestamp.timeIntervalSince1970 - 0.25)
    }

    /// An hour of history is two thousand rows, each with its moment. A
    /// formatter made per moment took a second for them here, nine
    /// seconds in the running helper, on the daemon's actor; one kept
    /// for the process takes a fraction of that.
    ///
    /// The case weighs the codec against that mistake made beside it. A
    /// limit in seconds failed under load: the wall clock counted the wait
    /// for a processor, and on a slower core the codec's own time came
    /// near the mistake's on a fast one. Both are timed on the thread's
    /// processor clock, by turns, so a move to another core falls on both.
    func testAPageOfMomentsIsWrittenAndReadQuickly() throws {
        let start = Date(timeIntervalSince1970: 1_793_000_000.125)
        let moments = (0..<2000).map { start.addingTimeInterval(Double($0) * 1.5) }
        let written = moments.map(ProtocolCodec.wireMoment)
        let read = written.map(ProtocolCodec.moment(from:))
        XCTAssertEqual(written.first, "2026-10-26T07:33:20.125Z")
        XCTAssertEqual(read.map { $0?.timeIntervalSince1970 }, moments.map(\.timeIntervalSince1970))

        func processorTime(_ work: () -> Void) -> UInt64 {
            let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began
        }
        _ = Self.momentThroughFormattersOfItsOwn(start)
        var kept: UInt64 = 0
        var made: UInt64 = 0
        for turn in stride(from: 0, to: moments.count, by: 100) {
            let some = moments[turn ..< turn + 100]
            kept += processorTime {
                for moment in some { _ = ProtocolCodec.moment(from: ProtocolCodec.wireMoment(moment)) }
            }
            made += processorTime {
                for moment in some { _ = Self.momentThroughFormattersOfItsOwn(moment) }
            }
        }
        XCTAssertLessThan(kept * 2, made, "two thousand moments, both ways, against a formatter made per moment")
    }

    /// The mistake the case above weighs the codec against: a formatter
    /// made to write the moment, and another to read it back.
    private static func momentThroughFormattersOfItsOwn(_ moment: Date) -> Date? {
        let writer = ISO8601DateFormatter()
        writer.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let reader = ISO8601DateFormatter()
        reader.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return reader.date(from: writer.string(from: moment))
    }

    private func fixture(named name: String) throws -> Data {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try Data(contentsOf: repositoryRoot.appendingPathComponent("protocol/fixtures/\(name).jsonl"))
    }

    private func snapshotResponse(agents: String = "[]", memoryUsedBytes: String = "1") -> Data {
        Data(
            "{\"protocol_version\":1,\"request_id\":\"req-1\",\"type\":\"snapshot\",\"payload\":{\"captured_at\":\"2026-08-20T00:00:00Z\",\"host\":{\"captured_at\":\"2026-08-20T00:00:00Z\",\"cpu_percent\":42.5,\"memory_used_bytes\":\(memoryUsedBytes),\"memory_total_bytes\":2,\"memory_compressed_bytes\":0,\"memory_pressure\":\"normal\",\"swap_delta_bytes\":0,\"thermal_state\":\"nominal\",\"disk_free_bytes\":0,\"disk_free_percent\":0,\"user_process_count\":0},\"agents\":\(agents),\"incidents\":[],\"settings\":{\"sleep_mode\":\"agents_only\"}}}".utf8
        )
    }
}
