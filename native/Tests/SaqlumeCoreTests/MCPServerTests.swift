import Foundation
import XCTest
@testable import SaqlumeCore

/// The MCP server an own session reaches Saqlume through: what it says on
/// `initialize`, which tools it lists to whom, and how a route's answer or
/// refusal comes back as a tool's result.
///
/// The helper is a double here. What it decides — who stands where, what the
/// owner allowed — is measured by the helper's own cases; these measure only
/// what the server makes of its answers and of its silence.
final class MCPServerTests: XCTestCase {
    func testInitializeOfAnOwnSessionCarriesInstructions() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())

        let answer = try await single(server.handle(initialize()))

        XCTAssertEqual(answer["id"] as? Int, 1)
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18")
        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertTrue(instructions.contains("capture_screen"))
        XCTAssertTrue(instructions.contains("run_in_app"))
        let capabilities = try XCTUnwrap(result["capabilities"] as? [String: Any])
        let tools = try XCTUnwrap(capabilities["tools"] as? [String: Any])
        XCTAssertEqual(tools["listChanged"] as? Bool, true)
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "saqlume")
        XCTAssertEqual(helper.asked.map(\.route), ["describe_caller"])
        XCTAssertEqual(helper.asked.first?.patience, .seconds(2))
    }

    /// A foreign session is told about the lease and its summary and nothing
    /// else: nothing in its context invites it to try the owner's tools.
    func testForeignSessionGetsLeaseAndSummaryInstructions() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())

        let result = try await resultOf(server.handle(initialize()))

        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertEqual(instructions, SaqlumeTools.foreignInstructions)
        XCTAssertTrue(instructions.contains("take_device"))
        XCTAssertTrue(instructions.contains("set_summary"))
        XCTAssertFalse(instructions.contains("capture_screen"))
        XCTAssertFalse(instructions.contains("run_in_app"))
    }

    func testOwnInstructionsEndWithTheLeaseAndSummaryParagraphs() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())

        let result = try await resultOf(server.handle(initialize()))

        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertTrue(instructions.contains("run_in_app"))
        XCTAssertTrue(instructions.hasSuffix(SaqlumeTools.foreignInstructions))
    }

    /// A client of an older revision is answered in its own; one of a
    /// revision this server never heard of is offered the newest it knows.
    func testInitializeAnswersInTheClientsRevisionWhenKnown() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())

        let older = try await resultOf(server.handle(initialize(version: "2024-11-05")))
        let unknown = try await resultOf(server.handle(initialize(version: "2099-01-01")))

        XCTAssertEqual(older["protocolVersion"] as? String, "2024-11-05")
        XCTAssertEqual(unknown["protocolVersion"] as? String, "2025-06-18")
    }

    func testForeignSessionListsOnlyTheLeaseAndItsSummary() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertEqual(
            tools.map { $0["name"] as? String },
            ["take_device", "drop_device", "describe_devices", "describe_tracker", "post_task", "take_task", "set_task", "set_stage", "add_task", "offer_task", "set_offer", "ask_owner", "set_question", "add_epic", "move_task", "set_type", "set_request", "set_title", "put_file", "take_release", "set_release", "post_review", "finish_run", "run_routine", "propose_edit", "set_edit", "set_summary", "ready_to_end"]
        )
        // The tracker and the summary are loaded with the session, not
        // deferred behind Claude Code's tool search: «почему ты не
        // использовал set_summary?» (the owner, 2026-11-09), and a session
        // asked «прочитай задачу 1» read the task's files instead (2026-11-21).
        XCTAssertEqual(
            tools.map { ($0["_meta"] as? [String: Any])?["anthropic/alwaysLoad"] as? Bool },
            [nil, nil, nil, true, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, true, true]
        )
        // The tool names no folder for the agent to open instead.
        let tracker = try XCTUnwrap(tools.first { $0["name"] as? String == "describe_tracker" })
        XCTAssertFalse(try XCTUnwrap(tracker["description"] as? String).contains(".saqlume/tracker"))
    }

    /// The guard lets an install or uninstall of another app onto a phone
    /// someone holds with their apps named, and the words said never to touch
    /// it (task 510). The instructions and the tool say one thing, and say no
    /// more than the guard lets through.
    func testAHeldPhoneTakesAnotherAppsInstallInWordsToo() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let result = try await resultOf(server.handle(request(2, "tools/list")))
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let take = try XCTUnwrap(tools.first { $0["name"] as? String == "take_device" })
        let said = try XCTUnwrap(take["description"] as? String)
        XCTAssertTrue(said.contains(
            "with one exception: when its lease names apps and yours is not among them, you may install or "
                + "uninstall yours there, naming the phone, but not launch it"))
        XCTAssertTrue(SaqlumeTools.leaseInstructions.contains("touch only as take_device says"))
        // A place in the queue nobody needs keeps the holder from extending.
        XCTAssertTrue(said.contains(
            "do not queue for that alone: while you wait, the holder can extend by an hour at most. "
                + "For anything else call again with wait to queue for it"))
    }

    /// Claude Code cuts what it is told past 4096 characters, and the
    /// paragraph on the summary was cut away from every session (task 56).
    func testEverySessionIsToldItsInstructionsWhole() {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertLessThanOrEqual(told.count, SaqlumeTools.maximumLength)
            // A cut, should one come, takes the tracker's end, not the summary.
            let summary = try? XCTUnwrap(told.range(of: SaqlumeTools.summaryInstructions))
            let tracker = try? XCTUnwrap(told.range(of: SaqlumeTools.trackerInstructions))
            XCTAssertLessThan(summary?.lowerBound ?? told.endIndex, tracker?.lowerBound ?? told.startIndex)
            // What the cut lost and the paragraph is for: the turn's last call.
            XCTAssertTrue(told.contains("set_summary"))
            XCTAssertTrue(told.contains("pass them as suggestions"))
        }
        // The owner's word of 2026-12-01: «да, сокращай до 1,5 тыс.»; task
        // 624 raised it for the help, by the design they accepted.
        XCTAssertLessThanOrEqual(SaqlumeTools.maximumLength, 2000)
        for (told, help) in [
            (SaqlumeTools.instructions, SaqlumeTools.ownHelpInstructions),
            (SaqlumeTools.threadInstructions, SaqlumeTools.threadHelpInstructions),
            (SaqlumeTools.foreignInstructions, SaqlumeTools.foreignHelpInstructions),
            (SaqlumeTools.foreignInstructions, SaqlumeTools.ownHelpInstructions),
            // Codex, its server not told for one yet.
            (SaqlumeTools.instructions, SaqlumeTools.threadHelpInstructions),
            (SaqlumeTools.foreignInstructions, SaqlumeTools.threadHelpInstructions),
        ] {
            XCTAssertLessThanOrEqual((told + "\n\n" + help).count, SaqlumeTools.maximumLength)
        }
    }

    /// An own session and Codex's threads are told how a heavy run queues for
    /// the Mac, one paragraph word for word, before the lease; a foreign
    /// session is not told it (task 149, R1, R2, R4).
    func testOwnSessionsAndThreadsAreToldTheLoadRuleBeforeTheLease() throws {
        func rule(in told: String) -> String? {
            told.components(separatedBy: "\n\n").first { $0.contains("\"$SAQLUME_RUN_BIN\"") }
        }
        let own = try XCTUnwrap(rule(in: SaqlumeTools.instructions))
        let thread = try XCTUnwrap(rule(in: SaqlumeTools.threadInstructions))
        XCTAssertEqual(own, thread)
        for phrase in [
            "\"$SAQLUME_RUN_BIN\"", HostWords.current.runPath,
            "describe_load", "stopped by the owner",
        ] {
            XCTAssertTrue(own.contains(phrase), phrase)
            XCTAssertFalse(SaqlumeTools.foreignInstructions.contains(phrase), phrase)
        }
        for told in [SaqlumeTools.instructions, SaqlumeTools.threadInstructions] {
            let ruled = try XCTUnwrap(told.range(of: own))
            let lease = try XCTUnwrap(told.range(of: SaqlumeTools.leaseInstructions))
            XCTAssertLessThan(ruled.lowerBound, lease.lowerBound)
        }
    }

    /// A session wrote «№18», which the window links nowhere, or put its
    /// numbers in backticks: every session is told how a task is written,
    /// «сказать бы им как-то» (the owner's task 536). Another told the owner of
    /// a task of another project by its bare number, and the window linked it
    /// to a task of the session's own: post_task alone said to name the
    /// project, and that session wrote to its console (task 574).
    func testEverySessionIsToldHowATaskIsWritten() throws {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertTrue(
                told.contains("Write a task as #12, project tez's as tez#41 each time, no № or backticks."), told)
        }
        let posting = SaqlumeTools.list.compactMap { tool -> String? in
            guard case let .object(fields) = tool, fields["name"] == .string("post_task"),
                  case let .string(description)? = fields["description"] else { return nil }
            return description
        }
        XCTAssertTrue(try XCTUnwrap(posting.first).contains("no № or backticks: the window makes them links"))
    }

    /// `drop_device` with no phone named looks for a lease and leaves a queue
    /// as it was: every session is told to name the phone (review of #56).
    func testEverySessionIsToldToNameThePhoneToLeaveItsQueue() {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertTrue(told.contains("name the phone to leave its queue"))
        }
    }

    /// A session whose simulator another had taken made one of its own unasked
    /// (task 472): every session is told what to do instead.
    func testEverySessionIsToldToCreateNoSimulator() throws {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertTrue(told.contains("Create no simulator or emulator without their word"))
            XCTAssertTrue(told.contains("queue with wait at once or take a free one of others"))
        }
    }

    /// What a thread not the owner's does on `foreign_session` is said with
    /// the refusal, not in every thread's instructions (task 149, R3).
    func testAForeignSessionRefusalSaysNotToTryAgain() throws {
        let advice = try XCTUnwrap(SaqlumeTools.advice(for: "foreign_session"))
        XCTAssertTrue(advice.contains("do not try again"))
    }

    /// The lead's rules come with an open epic from the server that promises
    /// them, so a helper not yet restarted after an update leaves no lead
    /// without them (task 56).
    func testAnOpenEpicComesWithHowItsLeadWorks() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        func told(_ arguments: [String: JSONValue], _ answer: JSONValue) async throws -> [String: Any] {
            helper.answer("describe_tracker", answer)
            let result = try await resultOf(server.handle(call(3, "describe_tracker", arguments)))
            XCTAssertNotEqual(result["isError"] as? Bool, true)
            let said = Data(text(of: result).utf8)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
        }

        let open = try await told(["epic": .number(1)], .object(["number": .number(1), "tasks": .array([])]))
        XCTAssertEqual(open["lead"] as? String, SaqlumeTools.leadInstructions)
        XCTAssertTrue(SaqlumeTools.leadInstructions.contains("take_task {epic}"))
        let archived = try await told(
            ["epic": .number(1)],
            .object(["number": .number(1), "tasks": .array([]), "archived": .bool(true)]))
        XCTAssertNil(archived["lead"])
        let task = try await told(["task": .number(2)], .object(["number": .number(2)]))
        XCTAssertNil(task["lead"])
        let listed = try await told([:], .object(["exists": .bool(false)]))
        XCTAssertNil(listed["lead"])
    }

    /// An open release's answer carries the rules of a release's lead, not
    /// the epic's: take_task {epic}, the epic's tasks and «the owner closes
    /// the epic» would send it wrong. A closed release is led by nobody, and
    /// one frozen while releases are off neither: take_release refuses it.
    func testAnOpenReleaseComesWithHowItsLeadWorks() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        func told(_ answer: JSONValue) async throws -> [String: Any] {
            helper.answer("describe_tracker", answer)
            let result = try await resultOf(server.handle(call(3, "describe_tracker", ["release": .number(5)])))
            XCTAssertNotEqual(result["isError"] as? Bool, true)
            let said = Data(text(of: result).utf8)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
        }

        let open = try await told(.object(["number": .number(5), "tasks": .array([])]))
        // A helper naming no seventh group keeps a task in one release
        // (task 420): its rules say nothing of add.
        XCTAssertEqual(open["lead"] as? String, SaqlumeTools.releaseLeadInstructionsBeforeSets)
        XCTAssertFalse(SaqlumeTools.releaseLeadInstructionsBeforeSets.contains("add: true"))
        XCTAssertTrue(SaqlumeTools.releaseLeadInstructions.contains("add: true"))
        let rules = SaqlumeTools.releaseLeadInstructions
        for phrase in [
            "take_release {release}", "set_stage", "set_task {release, status: review, composition}", "auto",
            "add_release", "move_task {task, release}", "tracker_release_changed",
            "composition", "set_release {release, title}", "set_release {release, closed: true}",
        ] {
            XCTAssertTrue(rules.contains(phrase), phrase)
        }
        for phrase in ["take_task", "epic", "set_task done", "the owner closes"] {
            XCTAssertFalse(rules.contains(phrase), phrase)
        }
        let closed = try await told(.object(["number": .number(5), "tasks": .array([]), "archived": .bool(true)]))
        XCTAssertNil(closed["lead"])
        let frozen = try await told(.object([
            "number": .number(5), "tasks": .array([]), "releases_off": .bool(true),
        ]))
        XCTAssertNil(frozen["lead"])
        XCTAssertLessThanOrEqual(rules.count, SaqlumeTools.maximumLength)
    }

    /// An epic's answer keeps the epic's rules, which say nothing of
    /// releases: those are in the release's own.
    func testAnOpenEpicStillComesWithTheEpicsRules() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("describe_tracker", .object(["number": .number(4), "tasks": .array([])]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(call(3, "describe_tracker", ["epic": .number(4)])))

        let said = Data(text(of: result).utf8)
        let open = try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
        XCTAssertEqual(open["lead"] as? String, SaqlumeTools.leadInstructions)
        XCTAssertFalse(SaqlumeTools.leadInstructions.contains("_release"), SaqlumeTools.leadInstructions)
    }

    /// Every session is told that a release started on is read first, as
    /// an epic is, within the length every session is told whole; how it is
    /// taken and led its answer's lead says, and take_release's description.
    func testEverySessionIsToldHowAReleaseIsLed() {
        XCTAssertTrue(
            SaqlumeTools.trackerInstructions.contains("describe_tracker {epic} first; a release, {release}."),
            SaqlumeTools.trackerInstructions)
        let take = SaqlumeTools.list.first { tool in
            guard case let .object(fields) = tool else { return false }
            return fields["name"] == .string("take_release")
        }
        guard case let .object(fields)? = take, case let .string(described)? = fields["description"] else {
            return XCTFail("take_release is not listed")
        }
        XCTAssertTrue(described.contains("describe_tracker {release} first"), described)
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertLessThanOrEqual(told.count, SaqlumeTools.maximumLength)
        }
    }

    /// take_release names a release; set_release a release and exactly one
    /// of a title of at most 60 characters and closed: true. The tools that
    /// name a task or an epic name a release too, take_task and add_task
    /// aside.
    func testTheReleaseToolsSchemas() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        func properties(_ name: String) throws -> [String: Any] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name }, name)
            return try XCTUnwrap((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any], name)
        }
        XCTAssertEqual(Set(try properties("take_release").keys), ["release"])
        let set = try properties("set_release")
        XCTAssertEqual(Set(set.keys), ["release", "title", "closed"])
        XCTAssertEqual((set["title"] as? [String: Any])?["maxLength"] as? Int, 60)
        XCTAssertEqual((set["closed"] as? [String: Any])?["type"] as? String, "boolean")
        for name in ["describe_tracker", "post_task", "set_task", "set_stage", "put_file"] {
            XCTAssertNotNil(try properties(name)["release"], name)
        }
        for name in ["take_task", "add_task"] {
            XCTAssertNil(try properties(name)["release"], name)
        }
        let setTask = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
        XCTAssertTrue(try XCTUnwrap(setTask["description"] as? String).contains("a release takes only review"))
        // The codex review of task 266, round 3: advised without optional,
        // a skip held the acceptance until answered.
        XCTAssertTrue(try XCTUnwrap(setTask["description"] as? String).contains(
            "ask the owner with ask_owner instead, optional, with the judge's verdict"))
        XCTAssertTrue(SaqlumeTools.advice(for: "tracker_not_held")?.contains("take_release") == true)
    }

    /// capture_screen's own words for its parameters: on Linux the owner picks
    /// in KDE's dialog, so app and title only tell them what to pick, and
    /// there is no Retina (the codex review of task 112, round 1); on the Mac
    /// they stay as they were.
    func testCaptureScreenParametersSayThisSystem() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let capture = try XCTUnwrap(tools.first { $0["name"] as? String == "capture_screen" })
        let properties = try XCTUnwrap(
            (capture["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        func hint(_ name: String) throws -> String {
            try XCTUnwrap((properties[name] as? [String: Any])?["description"] as? String, name)
        }
        #if os(Linux)
        XCTAssertTrue(try hint("app").contains("picks it in the desktop's dialog"))
        XCTAssertFalse(try hint("app").contains("bundle id"))
        XCTAssertEqual(try hint("title"), "A part of the window's title, told to the owner with app.")
        XCTAssertFalse(try hint("scale").contains("Retina"))
        #else
        XCTAssertTrue(try hint("app").contains("as its menu shows it or by its bundle id"))
        XCTAssertEqual(try hint("title"), "A part of the window's title, to choose among the app's windows.")
        XCTAssertTrue(try hint("scale").contains("Retina"))
        #endif
    }

    /// add_task takes a type, tags and deferred (task 76); the type is a
    /// key of the project's, as set_type's, which no schema lists: the
    /// answer of describe_tracker does (task 424).
    func testAddTaskOffersTypeTagsAndDeferred() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "add_task" })
        let properties = try XCTUnwrap((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        for name in ["add_task", "set_type"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let properties = try XCTUnwrap((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
            let type = try XCTUnwrap(properties["type"] as? [String: Any], name)
            XCTAssertEqual(type["type"] as? String, "string", name)
            XCTAssertNil(type["enum"], name)
            let said = try XCTUnwrap(type["description"] as? String, name)
            XCTAssertTrue(said.contains("types") && said.contains("describe_tracker"), said)
            let told = try XCTUnwrap(tool["description"] as? String, name)
            XCTAssertFalse(told.contains("feature, bug"), told)
        }
        let typeSaid = (properties["type"] as? [String: Any])?["description"] as? String ?? ""
        XCTAssertTrue(typeSaid.contains("first"), typeSaid)
        XCTAssertEqual((properties["tags"] as? [String: Any])?["type"] as? String, "array")
        XCTAssertEqual((properties["deferred"] as? [String: Any])?["type"] as? String, "boolean")
        // On what a task is deferred the refusal says, by the owner's setting
        // (task 665): the advice names no one way.
        for (code, said) in [
            ("tracker_deferred", "The refusal says"), ("tracker_owner_word", "what the refusal says"),
            ("tracker_reason_needed", "reason"),
        ] {
            XCTAssertTrue(SaqlumeTools.advice(for: code)?.contains(said) == true, code)
        }
    }

    /// A refusal for want of a stage's outcome (task 322) tells a session to
    /// send the field even when its schema lacks it: a client keeps a tool's
    /// schema read before the helper learned the field, yet passes the
    /// field, as the trial of task 322 showed; a restart only when that
    /// fails.
    func testTheOutcomesAdviceSendsTheFieldBeforeARestart() throws {
        let advice = try XCTUnwrap(SaqlumeTools.advice(for: "tracker_stage_outcome"))
        XCTAssertTrue(advice.contains("even when the schema you hold does not list it"), advice)
        XCTAssertTrue(advice.contains("Only if the call is then refused"), advice)
    }

    /// A stage's limit (task 72): the owner has Stop only when the stage's
    /// time ran out, so the advice does not promise it for the rounds.
    func testTheStageLimitsAdviceOffersStopOnlyForTheTime() throws {
        let advice = try XCTUnwrap(SaqlumeTools.advice(for: "tracker_stage_limit"))
        XCTAssertFalse(advice.contains("Stop or Continue"), advice)
        XCTAssertTrue(advice.contains("Stop as well when the stage's time ran out"), advice)
        // The tracker reads the owner's "continue" itself (task 170).
        XCTAssertFalse(advice.contains("quote"), advice)
        XCTAssertTrue(advice.contains("«продолжай», «продолжи»"), advice)
    }

    /// A finding beyond the task is offered to the owner with offer_task,
    /// not added on the way; add_task's deferred and project ask for the
    /// owner's words, which quote carries (task 167).
    func testAFindingIsOfferedNotAddedOnTheWay() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        for tool in tools {
            let description = try XCTUnwrap(tool["description"] as? String)
            XCTAssertFalse(description.contains("found on the way"), tool["name"] as? String ?? "")
        }
        XCTAssertTrue(SaqlumeTools.trackerInstructions.contains("offer_task"))
        XCTAssertLessThanOrEqual(SaqlumeTools.instructions.count, SaqlumeTools.maximumLength)
        let offer = try XCTUnwrap(tools.first { $0["name"] as? String == "offer_task" })
        let offerSchema = try XCTUnwrap(offer["inputSchema"] as? [String: Any])
        let offerProperties = try XCTUnwrap(offerSchema["properties"] as? [String: Any])
        XCTAssertEqual(
            Set(offerProperties.keys), ["task", "epic", "title", "text", "project", "recommend", "reason", "verdict"])
        let offerText = try XCTUnwrap(offer["description"] as? String)
        XCTAssertTrue(offerText.contains("a task for later, fix it here, or drop it"), offerText)
        // A fresh agent judges every offer, after the session looked for a
        // task on it (task 266).
        for phrase in [
            "is judged first (tracker_no_verdict)", "describe_tracker: the open ones, deferred, archive",
            "neither you nor whoever found it", "only if the judge says to",
        ] {
            XCTAssertTrue(offerText.contains(phrase), phrase)
        }
        let verdict = try XCTUnwrap(offerProperties["verdict"] as? [String: Any])
        XCTAssertEqual(verdict["maxLength"] as? Int, 300)
        XCTAssertEqual(verdict["minLength"] as? Int, 1)
        // The session names the decision it recommends, and why (task 185).
        XCTAssertTrue(offerText.contains("recommend"), offerText)
        let recommend = try XCTUnwrap(offerProperties["recommend"] as? [String: Any])
        XCTAssertEqual(recommend["enum"] as? [String], ["task", "fix", "drop"])
        let reason = try XCTUnwrap(offerProperties["reason"] as? [String: Any])
        XCTAssertEqual(reason["maxLength"] as? Int, 300)
        XCTAssertEqual(reason["minLength"] as? Int, 1)
        // The answers' offers carry the recommendation back: the session
        // says it to the owner as it lists them (review of task 185,
        // round 1, finding 3).
        for name in ["describe_tracker", "take_task", "set_task"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name }, name)
            let text = try XCTUnwrap(tool["description"] as? String, name)
            XCTAssertTrue(text.contains("recommend and reason"), name)
            XCTAssertTrue(text.contains("verdict"), name)
        }
        let setTask = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
        XCTAssertTrue(try XCTUnwrap(setTask["description"] as? String).contains("saying those too"))
        let add = try XCTUnwrap(tools.first { $0["name"] as? String == "add_task" })
        let addProperties = try XCTUnwrap((add["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual((addProperties["quote"] as? [String: Any])?["type"] as? String, "string")
        XCTAssertTrue(try XCTUnwrap(add["description"] as? String).contains("offer_task"))
        let describe = try XCTUnwrap(tools.first { $0["name"] as? String == "describe_tracker" })
        XCTAssertTrue(try XCTUnwrap(describe["description"] as? String).contains("offer_task"))
        for code in [
            "tracker_offers_open", "tracker_owner_word", "tracker_offer_decided", "tracker_no_verdict",
            "tracker_question_open",
            "tracker_offer_line_unfit", "tracker_question_no_verdict", "tracker_question_line_unfit",
            "tracker_question_show_alone",
        ] {
            XCTAssertNotNil(SaqlumeTools.advice(for: code), code)
        }
    }

    /// A session hears of ask_owner where it looks first: the instructions,
    /// the reader's description and those of the tools it would call
    /// instead (task 267).
    func testASessionIsSentToAskOwner() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let result = try await resultOf(server.handle(request(2, "tools/list")))
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])

        XCTAssertTrue(SaqlumeTools.trackerInstructions.contains("ask_owner, not post_task"))
        XCTAssertTrue(SaqlumeTools.leadInstructions.contains("ask_owner {epic}"))
        for name in ["describe_tracker", "set_task", "set_stage"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name }, name)
            XCTAssertTrue(try XCTUnwrap(tool["description"] as? String).contains("ask_owner"), name)
        }
        let ask = try XCTUnwrap(tools.first { $0["name"] as? String == "ask_owner" })
        let properties = try XCTUnwrap((ask["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual(
            Set(properties.keys),
            ["task", "epic", "question", "options", "text", "recommend", "reason", "verdict", "optional", "show"])
        XCTAssertEqual((properties["options"] as? [String: Any])?["maxItems"] as? Int, 6)
    }

    /// add_task and put_file take another project's path (task 93).
    func testAddTaskAndPutFileOfferAnotherProject() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        for name in ["add_task", "put_file"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            XCTAssertEqual((properties["project"] as? [String: Any])?["type"] as? String, "string", name)
            XCTAssertFalse((schema["required"] as? [String] ?? []).contains("project"), name)
            XCTAssertTrue(try XCTUnwrap(tool["description"] as? String).contains("another project"), name)
        }
    }

    /// describe_tracker searches the deferred tasks (task 76).
    func testDescribeTrackerOffersTheDeferredSearch() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "describe_tracker" })
        let properties = try XCTUnwrap((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual((properties["deferred"] as? [String: Any])?["type"] as? String, "string")
        let description = try XCTUnwrap(tool["description"] as? String)
        XCTAssertTrue(description.contains("task, epic, release, archive and deferred"), description)
    }

    func testEverySessionIsToldToReadTheTrackerThroughItsTool() {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertTrue(told.contains(SaqlumeTools.trackerInstructions))
        }
        XCTAssertTrue(SaqlumeTools.trackerInstructions.contains("describe_tracker"))
    }

    func testEverySessionIsListedTheTrackerWrites() async throws {
        for caller in [ownCaller, foreignCaller] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))

            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            let names = tools.compactMap { $0["name"] as? String }
            for name in ["post_task", "take_task", "set_task", "set_stage", "add_task", "put_file"] {
                XCTAssertTrue(names.contains(name), name)
            }
            let tracker = try XCTUnwrap(tools.first { $0["name"] as? String == "describe_tracker" })
            let description = try XCTUnwrap(tracker["description"] as? String)
            XCTAssertFalse(description.contains("Read-only"))
            // Closed items are searched and read with the same tool.
            XCTAssertTrue(description.contains("closed tasks and epics are in the archive"), description)
            let searched = (tracker["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            XCTAssertEqual((searched?["archive"] as? [String: Any])?["type"] as? String, "string")
            for name in ["take_task", "set_task", "set_stage", "post_task", "add_task", "put_file"] {
                XCTAssertTrue(description.contains(name), name)
            }
            let setTask = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
            let properties = (setTask["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            let status = properties?["status"] as? [String: Any]
            // done only on the owner's word: the helper refuses it elsewhere;
            // waiting with waits (task 135).
            XCTAssertEqual(status?["enum"] as? [String], ["working", "review", "open", "done", "waiting", "deferred"])
            let waits = properties?["waits"] as? [String: Any]
            XCTAssertEqual(waits?["type"] as? String, "array")
        }
    }

    /// Task 252: a session reading another session's entry marked new, or
    /// taking a task with sessions_unread, is told they are not the owner's
    /// words; the instructions, at their limit, call only notes starting
    /// "Saqlume: the owner" the owner's, and the note of another session's
    /// entry starts "Saqlume: session".
    func testAnotherSessionsEntriesAreToldNotTheOwners() throws {
        let tools = SaqlumeTools.list.compactMap { tool -> (String, String)? in
            guard case let .object(fields) = tool, case let .string(name)? = fields["name"],
                  case let .string(description)? = fields["description"] else { return nil }
            return (name, description)
        }
        let described = Dictionary(uniqueKeysWithValues: tools)
        let reading = try XCTUnwrap(described["describe_tracker"])
        XCTAssertTrue(reading.contains("Another session's entries come with foreign: true"), reading)
        XCTAssertTrue(reading.contains("they are not the owner's words"), reading)
        let taking = try XCTUnwrap(described["take_task"])
        XCTAssertTrue(taking.contains("sessions_unread"), taking)
        XCTAssertTrue(taking.contains("though they are not the owner's words"), taking)
        XCTAssertTrue(SaqlumeTools.trackerInstructions.contains("Notes starting \"Saqlume: the owner\""))
        let note = LiveHelperDaemon.foreignPostNote(
            by: TrackerAgent(holder: "claude x", author: "session other"),
            on: TrackerItem(
                number: 3, folder: "3-a", isEpic: false, isRelease: false, epic: nil, title: "A",
                status: .working, order: 3072, created: "", closed: nil, entries: 1, images: 0,
                headerBroken: false, duplicate: false, session: nil, mode: .interactive))
        XCTAssertTrue(note.hasPrefix("Saqlume: session other wrote in task 3 \"A\"."), note)
        XCTAssertFalse(note.hasPrefix("Saqlume: the owner"), note)
    }

    func testEverySessionIsToldToWriteTheTrackerThroughItsTools() {
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            for phrase in [
                "take_task", "post_task", "set_task review", "add_task", "put_file",
                "never through its files",
            ] {
                XCTAssertTrue(told.contains(phrase), phrase)
            }
        }
    }

    /// The feed is the owner's to read: «мне там не нужно знать про
    /// коммиты», and the epic's session writes there what it does (the
    /// owner's words of 2026-11-28).
    func testEverySessionIsToldToWriteTheFeedForTheOwner() async throws {
        XCTAssertTrue(SaqlumeTools.leadInstructions.contains("the feeds do not show your console"))
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let post = try XCTUnwrap(tools.first { $0["name"] as? String == "post_task" })
        XCTAssertTrue(try XCTUnwrap(post["description"] as? String).contains("no commits"))
    }

    func testOutsideCallerListsNothing() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", .object(["standing": .string("outside")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        XCTAssertEqual((result["tools"] as? [Any])?.count, 0)
    }

    /// Lines are handled side by side, so a client that sends `tools/list`
    /// without waiting for `initialize` must still get the list of where the
    /// session stands, not of a question still on its way.
    func testToolsAskedDuringInitializeWaitForTheHelpersWord() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.hold("describe_caller")
        let server = MCPServer(helper: helper, clock: StillClock())

        let opening = initialize()
        let list = request(2, "tools/list")
        let initializing = Task { await server.handle(opening) }
        while helper.asked.isEmpty { await Task.yield() }
        let listing = Task { await server.handle(list) }
        for _ in 0..<100 { await Task.yield() }
        helper.release("describe_caller")

        _ = await initializing.value
        let tools = try resultOf(await listing.value)["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 34)
    }

    func testOwnSessionListsAllTwentyTwo() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let required = Dictionary(uniqueKeysWithValues: tools.map { tool in
            let schema = tool["inputSchema"] as? [String: Any]
            XCTAssertEqual(schema?["type"] as? String, "object")
            XCTAssertFalse((tool["description"] as? String ?? "").isEmpty)
            return (tool["name"] as? String ?? "", Set(schema?["required"] as? [String] ?? []))
        })
        XCTAssertEqual(required, [
            "capture_screen": [],
            "describe_app": [],
            "run_in_app": ["argv", "cwd", "reason"],
            "describe_run": ["run_id"],
            "stop_run": ["run_id"],
            "describe_load": [],
            "take_device": [],
            "drop_device": [],
            "describe_devices": [],
            "describe_tracker": [],
            "post_task": ["text"],
            "take_task": [],
            "set_task": ["status"],
            "set_stage": ["stage"],
            "add_task": ["title"],
            "offer_task": ["title", "text", "verdict", "recommend"],
            "ask_owner": [],
            "set_question": ["question"],
            "set_offer": ["offer", "quote"],
            "add_epic": ["title"],
            "move_task": ["task", "epic"],
            "set_type": ["task", "type"],
            "set_request": ["text", "reason"],
            "set_title": ["from", "title", "reason"],
            "put_file": ["name"],
            "take_release": ["release"],
            "set_release": ["release"],
            "post_review": ["task"],
            "finish_run": ["task", "outcome", "report"],
            "run_routine": ["task"],
            "propose_edit": ["task", "reason", "verdict", "recommend"],
            "set_edit": ["task", "edit", "decision", "quote"],
            "set_summary": [],
            "ready_to_end": [],
        ])
        // The trial of task 334: a session put the judge's additions into
        // the owner's own text and proposed them as one edit.
        let proposeEdit = tools.first { $0["name"] as? String == "propose_edit" }
        XCTAssertTrue((proposeEdit?["description"] as? String)?.contains(
            "Words the owner gave you for it go as they gave them") == true)
        let summary = tools.first { $0["name"] as? String == "set_summary" }
        // Task 131: the line under the console is not the owner's answer.
        XCTAssertTrue((summary?["description"] as? String)?.contains("These lines are not an answer to the owner") == true)
        let summaryProperties = (summary?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertEqual(
            Set(summaryProperties?.keys.map { $0 } ?? []), ["overall", "now", "suggestions", "recommended", "drafts"]
        )
        let drafts = summaryProperties?["drafts"] as? [String: Any]
        XCTAssertEqual(drafts?["type"] as? String, "array")
        XCTAssertEqual((drafts?["items"] as? [String: Any])?["type"] as? String, "integer")
        let recommended = summaryProperties?["recommended"] as? [String: Any]
        XCTAssertEqual(recommended?["type"] as? String, "array")
        XCTAssertEqual((recommended?["items"] as? [String: Any])?["type"] as? String, "integer")
        XCTAssertEqual((recommended?["items"] as? [String: Any])?["minimum"] as? Double, 1)
        let suggestions = summaryProperties?["suggestions"] as? [String: Any]
        XCTAssertEqual(suggestions?["type"] as? String, "array")
        XCTAssertEqual(suggestions?["maxItems"] as? Double, Double(SessionSummary.mostSuggestions))
        XCTAssertEqual((suggestions?["items"] as? [String: Any])?["type"] as? String, "string")
        // Task 367: a command the owner is to run goes as a suggestion
        // `! <command>`, one that cannot be undone alone in drafts.
        let ways = suggestions?["description"] as? String ?? ""
        XCTAssertTrue(ways.contains("\"! <command>\": a click runs it in this console"), ways)
        XCTAssertTrue(ways.contains("goes in drafts as the call's only suggestion"), ways)
        XCTAssertTrue(ways.contains("None with sudo"), ways)
        XCTAssertTrue(
            ways.contains("on one line of at most \(SessionSummary.longestLine) characters"), ways)
        XCTAssertTrue(ways.contains("Codex tells you nothing until the owner's next message"), ways)
        XCTAssertTrue(
            (drafts?["description"] as? String)?.contains("a command that cannot be undone") == true)
        let capture = tools.first { $0["name"] as? String == "capture_screen" }
        let properties = (capture?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertEqual(Set(properties?.keys.map { $0 } ?? []), ["app", "title", "scale"])
        let take = tools.first { $0["name"] as? String == "take_device" }
        let takeProperties = (take?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertEqual(Set(takeProperties?.keys.map { $0 } ?? []), ["device", "devices", "for", "apps", "wait"])
    }

    /// A helper that is not there must not hold the agent's start: the client
    /// waits for this answer before the session goes on.
    func testInitializeWithoutAHelperAnswersWithinASecond() async throws {
        let helper = FakeHelperLine()
        let clock = InstantClock()
        let server = MCPServer(helper: helper, clock: clock)
        let started = ContinuousClock.now

        let result = try await resultOf(server.handle(initialize()))

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1))
        XCTAssertEqual(
            result["instructions"] as? String,
            SaqlumeTools.foreignInstructions + "\n\n" + SaqlumeTools.ownHelpInstructions)
        XCTAssertLessThanOrEqual(clock.slept.max() ?? .zero, .seconds(2))
        XCTAssertFalse(clock.slept.isEmpty)
    }

    /// A helper silent on `initialize` says nothing about the session, and
    /// nothing is not «outside»: the server lists what every session it can
    /// place is listed, the lease and the summary, and asks again each
    /// second. On 2026-11-18 the helper stood for two minutes while a
    /// session of the owner's started, and the session went its whole turn
    /// without `set_summary`.
    func testASilentHelperLeavesTheLeaseAndTheSummaryListed() async throws {
        let helper = FakeHelperLine()
        let server = MCPServer(helper: helper, clock: InstantClock())

        let result = try await resultOf(server.handle(initialize()))
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        let next = await server.nextPoll()

        XCTAssertEqual(
            result["instructions"] as? String,
            SaqlumeTools.foreignInstructions + "\n\n" + SaqlumeTools.ownHelpInstructions)
        XCTAssertEqual(
            (tools as? [[String: Any]])?.map { $0["name"] as? String },
            ["take_device", "drop_device", "describe_devices", "describe_tracker", "post_task", "take_task", "set_task", "set_stage", "add_task", "offer_task", "set_offer", "ask_owner", "set_question", "add_epic", "move_task", "set_type", "set_request", "set_title", "put_file", "take_release", "set_release", "post_review", "finish_run", "run_routine", "propose_edit", "set_edit", "set_summary", "ready_to_end"]
        )
        XCTAssertEqual(next, .seconds(1))
    }

    /// The helper's first word after its silence sets the list, whichever
    /// it is, and the polls slow down to their usual pace.
    func testTheHelpersFirstWordAfterSilenceSetsTheList() async throws {
        let outside = JSONValue.object(["standing": .string("outside")])
        for (caller, count) in [(ownCaller, 34), (outside, 0)] {
            let helper = FakeHelperLine()
            let clock = InstantClock()
            let server = MCPServer(helper: helper, clock: clock)
            _ = await server.handle(initialize())
            _ = await server.handle(notification("notifications/initialized"))

            clock.immediate = false
            helper.answer("describe_caller", caller)
            let changed = await server.poll()
            let next = await server.nextPoll()

            XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
                "notifications/tools/list_changed",
            ])
            let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
            XCTAssertEqual((tools as? [Any])?.count, count)
            XCTAssertEqual(next, .seconds(30))
        }
    }

    /// Still silent at a poll, the server keeps what it listed and keeps
    /// asking each second.
    func testAHelperStillSilentAtAPollKeepsTheLeaseAndTheSummary() async throws {
        let helper = FakeHelperLine()
        let server = MCPServer(helper: helper, clock: InstantClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        let polled = await server.poll()
        let next = await server.nextPoll()

        XCTAssertTrue(polled.isEmpty)
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 28)
        XCTAssertEqual(next, .seconds(1))
    }

    func testBecomingOwnSendsListChanged() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        let quiet = await server.poll()
        helper.answer("describe_caller", ownCaller)
        let changed = await server.poll()
        let again = await server.poll()

        XCTAssertTrue(quiet.isEmpty)
        XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
            "notifications/tools/list_changed",
        ])
        XCTAssertNil(try changed.map(object).first?["id"])
        XCTAssertTrue(again.isEmpty)
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 34)
    }

    /// The owner flipping the session back is a change too.
    func testBecomingForeignSendsListChanged() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        helper.answer("describe_caller", foreignCaller)
        let changed = await server.poll()

        XCTAssertEqual(changed.count, 1)
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 28)
    }

    /// A helper restarting between two polls is not the owner changing their
    /// mind: the tools stay as they were rather than vanishing and coming
    /// back.
    func testAHelperThatDoesNotAnswerAPollChangesNothing() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let clock = InstantClock(immediate: false)
        let server = MCPServer(helper: helper, clock: clock)
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        helper.silence("describe_caller")
        clock.immediate = true
        let polled = await server.poll()

        XCTAssertTrue(polled.isEmpty)
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 34)
    }

    /// A session the window launched is foreign for a moment after its server
    /// starts: the helper says it is settling, and the server asks again
    /// before it answers, so the instructions reach the session.
    func testInitializeOfASettlingSessionWaitsForItsMark() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", settlingCaller, then: ownCaller)
        let clock = PauseClock()
        let server = MCPServer(helper: helper, clock: clock)

        let result = try await resultOf(server.handle(initialize()))

        XCTAssertNotNil(result["instructions"])
        XCTAssertEqual(helper.asked.map(\.route), ["describe_caller", "describe_caller"])
        XCTAssertEqual(clock.pauses, [.milliseconds(250)])
        let next = await server.nextPoll()
        XCTAssertEqual(next, .seconds(30))
    }

    /// One that stays foreign is answered as foreign after two seconds, and
    /// asked every second while the helper says it settles.
    func testASessionThatStaysSettlingIsAnsweredAfterTwoSecondsAndPolledEverySecond() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", settlingCaller)
        let clock = PauseClock()
        let server = MCPServer(helper: helper, clock: clock)

        let result = try await resultOf(server.handle(initialize()))
        _ = await server.handle(notification("notifications/initialized"))
        let quick = await server.nextPoll()
        helper.answer("describe_caller", foreignCaller)
        _ = await server.poll()
        let settled = await server.nextPoll()

        XCTAssertEqual(result["instructions"] as? String, SaqlumeTools.foreignInstructions)
        XCTAssertEqual(clock.pauses, Array(repeating: .milliseconds(250), count: 8))
        XCTAssertEqual(helper.asked.count, 10)
        XCTAssertEqual(quick, .seconds(1))
        XCTAssertEqual(settled, .seconds(30))
    }

    /// A foreign session the helper does not call settling is answered at
    /// once: the wait is for the window's own launches only.
    func testAForeignSessionThatIsNotSettlingIsAnsweredAtOnce() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let clock = PauseClock()
        let server = MCPServer(helper: helper, clock: clock)

        _ = try await resultOf(server.handle(initialize()))

        XCTAssertEqual(helper.asked.count, 1)
        XCTAssertTrue(clock.pauses.isEmpty)
        let next = await server.nextPoll()
        XCTAssertEqual(next, .seconds(30))
    }

    func testNoPollBeforeInitialized() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        helper.answer("describe_caller", ownCaller)

        let polled = await server.poll()

        XCTAssertTrue(polled.isEmpty)
        XCTAssertEqual(helper.asked.map(\.route), ["describe_caller"])
    }

    /// A client that kept the list of a server before task 393 calls
    /// `run_periodic`: it runs the routine as `run_routine` does, and the
    /// list shows only the new name.
    func testTheFormerNameOfARoutinesRunIsTheToolOfItsNewName() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("run_routine", .object(["run": .string("84-3")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        for (id, name) in [(3, "run_periodic"), (4, "run_routine")] {
            let result = try await resultOf(server.handle(call(id, name, ["task": .number(84)])))
            XCTAssertNotEqual(result["isError"] as? Bool, true, name)
            XCTAssertEqual(helper.asked.last?.route, "run_routine", name)
            XCTAssertEqual(helper.asked.last?.arguments["task"], .number(84), name)
        }
        XCTAssertFalse(SaqlumeTools.allNames.contains("run_periodic"))
        XCTAssertTrue(SaqlumeTools.allNames.contains("run_routine"))
    }

    func testACaptureComesBackAsAnImage() async throws {
        let picture = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-capture-\(UUID().uuidString).png")
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        try bytes.write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("capture_screen", .object([
            "path": .string(picture.path),
            "width": .number(640),
            "height": .number(480),
        ]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(call(3, "capture_screen", [:])))

        XCTAssertNotEqual(result["isError"] as? Bool, true)
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["type"] as? String, "image")
        XCTAssertEqual(content[0]["mimeType"] as? String, "image/png")
        XCTAssertEqual(content[0]["data"] as? String, bytes.base64EncodedString())
        XCTAssertEqual(content[1]["type"] as? String, "text")
        XCTAssertEqual(content[1]["text"] as? String, "saved: \(picture.path)")
        // The owner may be asked first, and the window waits two minutes for
        // their word.
        XCTAssertEqual(helper.asked.last?.patience, .seconds(165))
    }

    /// An image over 5 MB the model's API refuses, and with it the agent's
    /// whole turn. A picture past 3.5 MB — 5 MB in base64 — goes as its path
    /// and how to take a smaller one. The owner's choice of 2026-10-21.
    func testATooLargeCaptureComesBackAsItsPath() async throws {
        let picture = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-capture-\(UUID().uuidString).png")
        try Data(count: MCPServer.largestPictureShown + 1).write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("capture_screen", .object([
            "path": .string(picture.path),
            "width": .number(3_024),
            "height": .number(1_964),
        ]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(call(3, "capture_screen", ["scale": .number(2)])))

        XCTAssertNotEqual(result["isError"] as? Bool, true)
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["text"])
        XCTAssertEqual(text(of: result),
                       "saved: \(picture.path) — 3.5 MB, too large to show here: the model refuses "
                           + "an image over 5 MB. Take it again with scale 1, or of one window (app).")
    }

    func testThePictureLimitKeepsBase64UnderFiveMegabytes() {
        XCTAssertLessThan((MCPServer.largestPictureShown + 2) / 3 * 4, 5_000_000)
    }

    /// Half the pixels of a Retina picture, and still every word on the
    /// window readable: what an agent's context can afford by default.
    func testCaptureDefaultsToScaleOne() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.refuse("capture_screen", code: "capture_failed", message: "no picture")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        _ = await server.handle(call(3, "capture_screen", ["app": .string("Simulator")]))
        _ = await server.handle(call(4, "capture_screen", ["scale": .number(2)]))

        let captures = helper.asked.filter { $0.route == "capture_screen" }.map(\.arguments)
        XCTAssertEqual(captures, [
            ["app": .string("Simulator"), "scale": .number(1)],
            ["scale": .number(2)],
        ])
    }

    /// An epic is taken and let go like a task: the route carries `epic`, and
    /// the helper alone says when none or both of task and epic are given.
    func testTakeTaskAndSetTaskForwardAnEpic() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.refuse("take_task", code: "bad_arguments", message: "one of task and epic")
        helper.refuse("set_task", code: "bad_arguments", message: "one of task and epic")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        _ = await server.handle(call(3, "take_task", ["epic": .number(3)]))
        _ = await server.handle(call(4, "set_task", ["epic": .number(3), "status": .string("open")]))
        let neither = try await resultOf(server.handle(call(5, "take_task", [:])))
        let both = try await resultOf(
            server.handle(call(6, "take_task", ["task": .number(1), "epic": .number(3)]))
        )

        let sent = helper.asked.filter { ["take_task", "set_task"].contains($0.route) }
        XCTAssertEqual(sent.map(\.arguments), [
            ["epic": .number(3)],
            ["epic": .number(3), "status": .string("open")],
            [:],
            ["task": .number(1), "epic": .number(3)],
        ])
        for refused in [neither, both] {
            XCTAssertEqual(refused["isError"] as? Bool, true)
            XCTAssertTrue(text(of: refused).contains("bad_arguments: one of task and epic"))
        }
    }

    func testTakeAndSetTaskSchemasOfferTaskOrEpic() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        for name in ["take_task", "set_task"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let properties = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            XCTAssertNotNil(properties?["task"], name)
            XCTAssertNotNil(properties?["epic"], name)
            let description = try XCTUnwrap(tool["description"] as? String)
            XCTAssertTrue(description.contains("exactly one of task and epic"), name)
        }
    }

    /// The tools of a session's own server and of a foreign one alike list
    /// `set_stage`, deferred like the tracker's other writes.
    func testSetStageIsListedInEveryToolsList() async throws {
        for caller in [ownCaller, foreignCaller, threadsCaller] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))

            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            let stage = try XCTUnwrap(tools.first { $0["name"] as? String == "set_stage" })
            XCTAssertNil((stage["_meta"] as? [String: Any])?["anthropic/alwaysLoad"])
        }
        XCTAssertTrue(SaqlumeTools.allNames.contains("set_stage"))
        XCTAssertTrue(SaqlumeTools.trackerNames.contains("set_stage"))
    }

    func testSetStageSchemaOffersTaskOrEpicAndASkip() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_stage" })
        let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        // No quote: the tracker reads the owner's acceptance and their
        // "continue" itself (task 170).
        XCTAssertEqual(Set(properties.keys), ["task", "epic", "release", "stage", "skip", "rework"])
        XCTAssertEqual(schema["required"] as? [String], ["stage"])
        XCTAssertEqual((properties["stage"] as? [String: Any])?["type"] as? String, "string")
        XCTAssertEqual((properties["skip"] as? [String: Any])?["type"] as? String, "string")
        let description = try XCTUnwrap(tool["description"] as? String)
        XCTAssertTrue(description.contains("exactly one of task and epic"), description)
        XCTAssertTrue(description.contains("take_task"), description)
        XCTAssertTrue(description.contains("tracker_no_accept"), description)
        XCTAssertTrue(description.contains("accept_word"), description)
        // An epic's gate goes on on the owner's words too (task 213), and a
        // release's (task 290), with the composition handed over.
        XCTAssertTrue(
            description.contains("on a task's, an epic's or a release's gate before the last stage, their last words"),
            description)
        XCTAssertTrue(description.contains("\"#7 accept release\""), description)
        XCTAssertTrue(description.contains("tracker_release_changed"), description)
        // Both rules of whom words naming none go to (the review of task
        // 213, Minor-2): the console's and a comment's in the epic's feed.
        XCTAssertTrue(description.contains("to an epic at a gate (on its last stage"), description)
        XCTAssertTrue(description.contains("in a comment in the epic's feed, any task of it"), description)
        let lead = SaqlumeTools.leadInstructions
        XCTAssertTrue(lead.contains("their words in the epic's feed"), lead)
        // The lead waits for the verdict on the summary alive, offers no
        // end of the session before the epic closes, and closes it itself
        // (task 233).
        let flatEpicLead = lead.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for said in [
            "wait for the owner's verdict as a live session", "do not end, clear or leave the session",
            "ends with the epic's close, not before", "do not offer a command or skill that does",
            "even once its last task is closed", "set_task done on the epic",
        ] {
            XCTAssertTrue(flatEpicLead.contains(said), said)
        }
        // What is closed is cleaned up after, by the text of its close, a
        // task and an epic alike (task 358).
        for said in [
            "set_task done on each: the tracker itself reads",
            "Once a task is closed, clean up after it as the answer's event_text says",
            "post what came of it into the epic's feed and set_task done on the epic: its answer says what to clean up",
        ] {
            XCTAssertTrue(flatEpicLead.contains(said), said)
        }
        XCTAssertFalse(flatEpicLead.contains("accept, clean up"), flatEpicLead)
        XCTAssertFalse(flatEpicLead.contains("clean up after those tasks"), flatEpicLead)
        // Every session closes what is accepted; that its answer says what is
        // left, the cleaning up too, stands in set_task's own words (task 574).
        XCTAssertTrue(
            SaqlumeTools.trackerInstructions.contains("the last accepted, set_task done."),
            SaqlumeTools.trackerInstructions)
        let closing = SaqlumeTools.list.compactMap { tool -> String? in
            guard case let .object(fields) = tool, fields["name"] == .string("set_task"),
                  case let .string(description)? = fields["description"] else { return nil }
            return description
        }
        XCTAssertTrue(try XCTUnwrap(closing.first).contains("Its answer's event_text says what is left to do."))
        XCTAssertFalse(flatEpicLead.contains("the owner closes the epic"), flatEpicLead)
        // No command or skill of one user's own (task 343).
        XCTAssertFalse(flatEpicLead.contains("/end"), flatEpicLead)
        // A release passes its gate on the press or the owner's words, and
        // the lead names both (task 290).
        let releaseLead = SaqlumeTools.releaseLeadInstructions
        let flatLead = releaseLead.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flatLead.contains("or with the phrase its answer's accept_word names"), flatLead)
        XCTAssertTrue(flatLead.contains("give them both"), flatLead)
        XCTAssertTrue(flatLead.contains("tracker_release_changed"), flatLead)
        XCTAssertFalse(releaseLead.contains("accept_with"), releaseLead)
        XCTAssertTrue(lead.contains("in a comment on the epic, any task of it"), lead)
    }

    /// An epic hands over at a gate with set_task review: its description no
    /// longer says an epic is only let go.
    func testSetTaskAllowsReviewOnAnEpicAtAGate() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
        let description = try XCTUnwrap(tool["description"] as? String)
        XCTAssertFalse(description.contains("on an epic only open"), description)
        XCTAssertTrue(description.contains("review on a release at its gate before publishing takes composition"), description)
        XCTAssertTrue(description.contains("It answers accept_word too"), description)
        XCTAssertTrue(description.contains("name the owner both it and their Accept on the release's card"), description)
        XCTAssertTrue(description.contains("(an entry of «continue» alone after them takes nothing back)"), description)
        XCTAssertTrue(description.contains("review on an epic"), description)
        XCTAssertTrue(description.contains("gate"), description)
        // Words naming none: the console's rule and a comment's in the
        // epic's feed, and none of them a task's while the epic waits at a
        // gate (the review of task 213, Minor-2), its last stage too since
        // task 233, where their verdict lets its lead close it.
        XCTAssertTrue(description.contains("in a comment in its epic's feed, the epic's one task"), description)
        XCTAssertTrue(
            description.contains(
                "waits at a gate, or in your console a release you lead at its gate, they could go to it"),
            description)
        // Closed first, cleaned up after by the answer (task 358).
        XCTAssertTrue(description.contains("its lead closes it with done"), description)
        XCTAssertTrue(description.contains("and cleans up as the answer says"), description)
        XCTAssertTrue(description.contains("\"#207 accept epic\""), description)
    }

    /// The places where words naming none go to a task, as set_task lists
    /// them, start with the task's own feed: a comment there is said to it
    /// always (`TrackerDesk.comment`; the review of task 213, round 2,
    /// Minor-1).
    func testSetTaskSaysACommentInATasksOwnFeedIsAlwaysItsOwn() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
        let description = try XCTUnwrap(tool["description"] as? String)
        XCTAssertTrue(description.contains("a comment in its own feed counts for it whole"), description)
    }

    /// set_task review says accept_word is the whole phrase, the item's
    /// number and the gate's name in it, and set_summary that a way the
    /// tracker would not count is refused (task 256).
    func testSetTaskSaysAcceptWordIsTheWholePhrase() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_task" })
        let description = try XCTUnwrap(tool["description"] as? String)
        XCTAssertTrue(
            description.contains(
                "(\"#207 accept plan\", on a task's last stage \"#48 accept task\", on an epic's \"#207 accept epic\")"),
            description)
        XCTAssertTrue(description.contains("a bare word accepts nothing"), description)
        let summary = try XCTUnwrap(tools.first { $0["name"] as? String == "set_summary" })
        let said = try XCTUnwrap(summary["description"] as? String)
        XCTAssertTrue(said.contains("summary_words_not_counted"), said)
    }

    /// The order of work is the workflow's, told by the tools' answers: the
    /// instructions say to follow it, and how gates and modes hold, and no
    /// longer carry the lead's own waiting points.
    func testInstructionsSendTheAgentToTheStagesText() {
        let tracker = SaqlumeTools.trackerInstructions
        XCTAssertTrue(tracker.contains("take_task first, then follow the text it and set_stage return"), tracker)
        XCTAssertTrue(tracker.contains("gate"), tracker)
        XCTAssertTrue(tracker.contains("interactive"), tracker)
        XCTAssertTrue(tracker.contains("auto"), tracker)
        // On review the way back is a step back, not set_task working.
        XCTAssertFalse(tracker.contains("when they ask for changes, set_task working"), tracker)
        // The last stage waits in either mode; a gate before it in interactive.
        XCTAssertTrue(tracker.contains("At a gate in interactive mode (not auto) or on the last stage"), tracker)
        // A task with no stage still goes back by set_task working.
        XCTAssertTrue(
            SaqlumeTools.leadInstructions.contains("set_stage the task back (one with no stage: set_task working)"))
        for told in [SaqlumeTools.leadInstructions, tracker] {
            XCTAssertFalse(told.contains("the plan marks the points where you wait"), told)
            XCTAssertFalse(told.contains("without stopping at such points"), told)
        }
        for told in [
            SaqlumeTools.instructions, SaqlumeTools.threadInstructions, SaqlumeTools.foreignInstructions,
        ] {
            XCTAssertLessThanOrEqual(told.count, SaqlumeTools.maximumLength)
            XCTAssertTrue(told.contains(tracker))
        }
    }

    /// set_stage, set_task and post_review say that a grave fix waits for a
    /// round (task 332), as the refusal and the standard workflow do.
    func testTheToolsSayAGraveFixWaitsForARound() async throws {
        XCTAssertTrue(SaqlumeTools.advice(for: "tracker_fix_unreviewed")?.contains("set_task review with reason") == true)
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let result = try await resultOf(server.handle(request(2, "tools/list")))
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        for name in ["set_stage", "set_task", "post_review"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let said = try XCTUnwrap(tool["description"] as? String)
            XCTAssertTrue(said.contains("tracker_fix_unreviewed"), "\(name): \(said)")
        }
    }

    /// The fields of task 322 are shown only while the helper names them:
    /// a helper older than them refuses every call carrying a key it does
    /// not know, and a new server meets one whenever the app is replaced
    /// under a running helper.
    func testTrackerFieldsAreShownOnlyWhenTheHelperKnowsThem() async throws {
        func properties(_ tools: [[String: Any]], _ name: String) throws -> Set<String> {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            return Set(try XCTUnwrap(schema["properties"] as? [String: Any]).keys)
        }
        func findingFields(_ tools: [[String: Any]]) throws -> Set<String> {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "post_review" })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            let findings = try XCTUnwrap((schema["properties"] as? [String: Any])?["findings"] as? [String: Any])
            let items = try XCTUnwrap(findings["items"] as? [String: Any])
            return Set(try XCTUnwrap(items["properties"] as? [String: Any]).keys)
        }
        for (caller, known) in [(ownCaller, false), (knowingCaller(ownCaller), true),
                                (foreignCaller, false), (knowingCaller(foreignCaller), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])

            XCTAssertEqual(try properties(tools, "set_stage").contains("outcome"), known)
            XCTAssertEqual(try properties(tools, "set_task").contains("outcome"), known)
            XCTAssertEqual(try findingFields(tools).isSuperset(of: ["severity", "from_fix"]), known)
            XCTAssertFalse(try findingFields(tools).contains("from_fix") && !known)
        }
    }

    /// Known, the call goes with the mark; not known, the fields a model
    /// still sends are dropped and no mark goes.
    func testTrackerFieldsGoWithTheMarkOrAreDropped() async throws {
        let finding: JSONValue = .object([
            "title": .string("t"), "verdict": .string("defect"), "fate": .string("fix"),
            "severity": .string("important"), "from_fix": .bool(true),
        ])
        let bare: JSONValue = .object([
            "title": .string("t"), "verdict": .string("defect"), "fate": .string("fix"),
        ])
        for known in [false, true] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", known ? knowingCaller(ownCaller) : ownCaller)
            helper.answer("set_stage", .object(["number": .number(1)]))
            helper.answer("set_task", .object(["number": .number(1)]))
            helper.answer("post_review", .object(["number": .number(1)]))
            helper.answer("post_task", .object(["number": .number(1)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            _ = try await resultOf(server.handle(call(
                3, "set_stage", ["task": .number(1), "stage": .string("build"), "outcome": .string("done")])))
            XCTAssertEqual(helper.asked.last?.arguments, known
                ? ["task": .number(1), "stage": .string("build"), "outcome": .string("done"),
                   "tracker_fields_known": .bool(true)]
                : ["task": .number(1), "stage": .string("build")])

            _ = try await resultOf(server.handle(call(
                4, "set_task", ["task": .number(1), "status": .string("review"), "outcome": .string("done"),
                                "tracker_fields_known": .bool(false)])))
            XCTAssertEqual(helper.asked.last?.arguments, known
                ? ["task": .number(1), "status": .string("review"), "outcome": .string("done"),
                   "tracker_fields_known": .bool(true)]
                : ["task": .number(1), "status": .string("review")])

            _ = try await resultOf(server.handle(call(
                5, "post_review", ["task": .number(1), "round": .number(1), "findings": .array([finding])])))
            XCTAssertEqual(helper.asked.last?.arguments, known
                ? ["task": .number(1), "round": .number(1), "findings": .array([finding]),
                   "tracker_fields_known": .bool(true)]
                : ["task": .number(1), "round": .number(1), "findings": .array([bare])])

            // Other tools go as they were.
            _ = try await resultOf(server.handle(call(
                6, "post_task", ["task": .number(1), "text": .string("x"), "outcome": .string("y")])))
            XCTAssertEqual(helper.asked.last?.arguments,
                           ["task": .number(1), "text": .string("x"), "outcome": .string("y")])
        }
    }

    /// A helper that learns the fields while the session runs (it was
    /// replaced) changes the list.
    func testTheListChangesWhenTheHelperLearnsTheFields() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        helper.answer("describe_caller", knowingCaller(ownCaller))
        let changed = await server.poll()
        let again = await server.poll()

        XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
            "notifications/tools/list_changed",
        ])
        XCTAssertTrue(again.isEmpty)
    }

    /// The helper names the fields in every answer to describe_caller.
    func testTheHelperNamesTheTrackerFields() {
        XCTAssertEqual(LiveHelperDaemon.trackerFields, .array([
            .string("outcome"), .string("severity"), .string("from_fix"),
            .string("review_brief"), .string("files"), .string("brief"),
            .string("judge_brief"),
            .string("start_review"), .string("fates"), .string("finding"),
            .string("add_release"), .string("release_moves"), .string("composition"),
            .string("routine_key"), .string("release_sets"), .string("type_fields"), .string("owner_words"),
            .string("task_folder"), .string("line_comments"), .string("session_folder"),
            .string("session_waiting"), .string("project_queues"), .string("owner_settings"),
            .string("epic_fields"), .string("saqlume_help"), .string("limit_waiting"),
        ]))
    }

    /// The seventh group (task 420): a helper that keeps a task in several
    /// releases is shown move_task's from and add, and the lead's rules of
    /// add; one before it is shown neither, and a call that carries them is
    /// refused before it reaches the helper, where it would be a move out of
    /// the task's first release.
    func testTheReleaseSetsAreShownOnlyWhenTheHelperNamesThem() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        let groups = TrackerFields.judges + TrackerFields.reviews + TrackerFields.releases + TrackerFields.routines
        fields["tracker_fields"] = .array(named + groups.map(JSONValue.string))
        let before = JSONValue.object(fields)
        fields["tracker_fields"] = .array(named + (groups + TrackerFields.releaseSets).map(JSONValue.string))
        for (caller, known) in [(before, false), (JSONValue.object(fields), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            helper.answer("move_task", .object(["number": .number(4), "release": .number(7), "moved": .bool(true)]))
            helper.answer("describe_tracker", .object(["number": .number(7), "tasks": .array([])]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            let move = try XCTUnwrap(tools.first { $0["name"] as? String == "move_task" })
            let properties = try XCTUnwrap((move["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
            XCTAssertEqual(properties["add"] != nil, known)
            XCTAssertEqual(properties["from"] != nil, known)
            XCTAssertEqual((move["description"] as? String)?.contains("add true"), known)
            // add_release names add too, to the helper that takes it (review 1
            // of 420).
            let add = try XCTUnwrap(tools.first { $0["name"] as? String == "add_release" })
            XCTAssertEqual((add["description"] as? String)?.contains("add: true"), known)

            let asked = helper.asked.count
            let added = try await resultOf(
                server.handle(
                    call(3, "move_task", ["task": .number(4), "release": .number(7), "add": .bool(true)])))
            XCTAssertEqual(added["isError"] as? Bool == true, !known)
            if known {
                XCTAssertEqual(helper.asked.last?.arguments["add"], .bool(true))
            } else {
                XCTAssertTrue(text(of: added).contains("tracker_fields_unsupported"), text(of: added))
                XCTAssertEqual(helper.asked.count, asked)
            }

            let release = try await resultOf(server.handle(call(4, "describe_tracker", ["release": .number(7)])))
            XCTAssertEqual(text(of: release).contains("add: true"), known)
        }
    }

    /// A caller of [caller] whose helper names every group, the eighth of
    /// task 425 too when [typeFields].
    private func typeFieldsCaller(_ caller: JSONValue, typeFields: Bool) -> JSONValue {
        guard case var .object(fields) = briefingCaller(caller), case let .array(named)? = fields["tracker_fields"]
        else { return caller }
        let groups = TrackerFields.judges + TrackerFields.reviews + TrackerFields.releases + TrackerFields.routines
            + TrackerFields.releaseSets + (typeFields ? TrackerFields.typeFields : [])
        fields["tracker_fields"] = .array(named + groups.map(JSONValue.string))
        return .object(fields)
    }

    /// The ninth group (task 447): `words` of describe_tracker is listed and
    /// passed on only when the helper names it, which an older one refuses.
    func testTheOwnersWordsAreAskedOnlyOfAHelperThatKnowsThem() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                  case let .array(named)? = caller["tracker_fields"] else { return XCTFail("no fields") }
            if known { caller["tracker_fields"] = .array(named + TrackerFields.ownersWords.map(JSONValue.string)) }
            helper.answer("describe_caller", .object(caller))
            helper.answer("describe_tracker", .object(["number": .number(4)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            let tracker = try XCTUnwrap(tools.first { $0["name"] as? String == "describe_tracker" })
            let schema = try XCTUnwrap(tracker["inputSchema"] as? [String: Any])
            XCTAssertEqual((schema["properties"] as? [String: Any])?["words"] != nil, known)
            // Whose a comment sent is: any session reads it, one answers
            // (codex review of task 447, round 1, finding 8).
            let said = try XCTUnwrap(tracker["description"] as? String)
            XCTAssertFalse(said.contains("to you, at work on it"))
            XCTAssertTrue(said.contains("to the session at work on the item, its holder or, with none, its epic's lead"))
            _ = await server.handle(call(3, "describe_tracker", ["task": .number(4), "words": .bool(true)]))
            XCTAssertEqual(helper.asked.last?.arguments["words"], known ? .bool(true) : nil)
        }
    }

    /// The tenth group (task 452): the working copy of a task is asked only
    /// of a session whose helper takes it, and that helper is told the
    /// session was shown the field, or it would refuse one that never was.
    func testTheTasksCopyIsNamedOnlyToAHelperThatKnowsIt() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            let groups = TrackerFields.ownersWords + (known ? TrackerFields.taskFolders : [])
            caller["tracker_fields"] = .array(named + groups.map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            for tool in ["take_task", "set_stage", "set_task"] {
                helper.answer(tool, .object(["number": .number(4)]))
            }
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            for name in ["take_task", "set_stage"] {
                let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
                let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
                XCTAssertEqual((schema["properties"] as? [String: Any])?["folder"] != nil, known, name)
            }
            let copy = JSONValue.string("/dev/app/copy")
            _ = await server.handle(call(3, "take_task", ["task": .number(4), "folder": copy]))
            XCTAssertEqual(helper.asked.last?.arguments["folder"], known ? copy : nil)
            _ = await server.handle(call(4, "set_stage", ["task": .number(4), "stage": .string("build"), "folder": copy]))
            XCTAssertEqual(helper.asked.last?.arguments["folder"], known ? copy : nil)
            XCTAssertEqual(helper.asked.last?.arguments["folder_known"], known ? .bool(true) : nil)
            _ = await server.handle(call(5, "set_task", ["task": .number(4), "status": .string("review")]))
            XCTAssertEqual(helper.asked.last?.arguments["folder_known"], known ? .bool(true) : nil)
        }
    }

    /// The eleventh group (task 382): answer_comments is listed and passed on
    /// only when the helper keeps the owner's comments.
    func testCommentsAreAnsweredOnlyToAHelperThatKeepsThem() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            let groups = TrackerFields.ownersWords + TrackerFields.taskFolders + (known ? TrackerFields.lineComments : [])
            caller["tracker_fields"] = .array(named + groups.map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            helper.answer("answer_comments", .object(["number": .number(4), "answered": .array([.number(1)])]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.contains { $0["name"] as? String == "answer_comments" }, known)
            let asked = helper.asked.count
            let answers = JSONValue.array([
                .object(["comment": .number(1), "packet": .number(1), "fixed": .bool(true)]),
            ])
            let result = try await resultOf(
                server.handle(call(3, "answer_comments", ["task": .number(4), "answers": answers])))
            XCTAssertEqual(result["isError"] as? Bool == true, !known)
            if known {
                XCTAssertEqual(helper.asked.last?.arguments["answers"], answers)
            } else {
                XCTAssertTrue(text(of: result).contains("tracker_fields_unsupported"), text(of: result))
                XCTAssertEqual(helper.asked.count, asked)
            }
        }
    }

    /// The fourteenth group (task 543): the tools of the project's queues are
    /// listed, to a foreign session too, and passed on only when the helper
    /// keeps queues.
    func testQueuesAreShownOnlyByAHelperThatKeepsThem() async throws {
        for standing in ["own", "foreign"] {
            for known in [false, true] {
                let helper = FakeHelperLine()
                guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                    case let .array(named)? = caller["tracker_fields"]
                else { return XCTFail("no fields") }
                caller["standing"] = .string(standing)
                caller["tracker_fields"] = .array(named + (known ? TrackerFields.queues : []).map(JSONValue.string))
                helper.answer("describe_caller", .object(caller))
                helper.answer("set_queue", .object(["queue": .string("landing")]))
                let server = MCPServer(helper: helper, clock: StillClock())
                _ = await server.handle(initialize())
                let listed = try await resultOf(server.handle(request(2, "tools/list")))
                let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
                let queues = tools.filter { ($0["name"] as? String).map(SaqlumeTools.queueNames.contains) == true }
                XCTAssertEqual(
                    queues.map { $0["name"] as? String }, known ? ["describe_queues", "set_queue", "set_landing", "show_queue"] : [], standing)
                XCTAssertEqual(
                    queues.map { ($0["inputSchema"] as? [String: Any])?["required"] as? [String] ?? [] },
                    known ? [[], ["name"], [], ["name"]] : [])
                if let told = queues.last?["description"] as? String {
                    XCTAssertTrue(told.contains("the Queues tab of saqlume's window, unless they moved it"), told)
                }
                let result = try await resultOf(server.handle(call(3, "set_queue", ["name": .string("landing")])))
                XCTAssertEqual(text(of: result).contains("queues_unsupported"), !known, text(of: result))
                XCTAssertEqual(helper.asked.last?.route == "set_queue", known)
            }
        }
    }

    /// A session in another project has no README of saqlume to read the shape
    /// in: the tool tells it, and by the README's own example, which the
    /// window's tests read as an answer.
    func testShowQueueTellsTheShapeOfTheReadmesExample() throws {
        let readme = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../README.md").standardizedFileURL, encoding: .utf8)
        let start = try XCTUnwrap(readme.range(of: "```json\n{\"saqlume_queue\"")?.lowerBound)
        let rest = readme[start...].dropFirst("```json\n".count)
        let block = rest[..<(try XCTUnwrap(rest.range(of: "```")?.lowerBound))]
        func object(_ text: String) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
        }
        XCTAssertEqual(try object(SaqlumeTools.queueStateExample), try object(String(block)))

        let tool = try XCTUnwrap(SaqlumeTools.leaseList.compactMap { listed -> [String: JSONValue]? in
            guard case let .object(tool) = listed, tool["name"] == .string("show_queue") else { return nil }
            return tool
        }.first)
        guard case let .object(schema)? = tool["inputSchema"], case let .object(properties)? = schema["properties"],
            case let .object(command)? = properties["command"], case let .string(told)? = command["description"],
            case let .string(whole)? = tool["description"]
        else { return XCTFail("no description of command") }
        XCTAssertTrue(told.contains(SaqlumeTools.queueStateExample), told)
        XCTAssertFalse(whole.contains("README"), whole)
    }

    /// The fifteenth group (task 558): Saqlume's settings are listed and told
    /// of to an own session alone, and only when the helper keeps them.
    func testSettingsAreShownOnlyByAHelperThatKeepsThem() async throws {
        for standing in ["own", "foreign"] {
            for known in [false, true] {
                let helper = FakeHelperLine()
                guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                    case let .array(named)? = caller["tracker_fields"]
                else { return XCTFail("no fields") }
                caller["standing"] = .string(standing)
                caller["tracker_fields"] = .array(named + (known ? TrackerFields.settings : []).map(JSONValue.string))
                helper.answer("describe_caller", .object(caller))
                helper.answer("set_setting", .object(["key": .string("runs.at_once")]))
                let server = MCPServer(helper: helper, clock: StillClock())
                let told = try await resultOf(server.handle(initialize()))["instructions"] as? String
                let shown = known && standing == "own"
                XCTAssertEqual(told?.contains("describe_settings"), shown, standing)
                XCTAssertEqual(told?.contains("run_in_app (as the window)"), standing == "own")
                let listed = try await resultOf(server.handle(request(2, "tools/list")))
                let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
                let names = tools.compactMap { $0["name"] as? String }
                let change = tools.first { $0["name"] as? String == "set_setting" }?["inputSchema"] as? [String: Any]
                XCTAssertEqual((change?["properties"] as? [String: Any])?["from"] != nil, shown)
                XCTAssertEqual(names.filter { SaqlumeTools.settingNames.contains($0) },
                    shown ? SaqlumeTools.settingNames : [], standing)
                let result = try await resultOf(server.handle(call(3, "set_setting", ["key": .string("runs.at_once")])))
                XCTAssertEqual(text(of: result).contains("settings_unsupported"), !known, text(of: result))
                XCTAssertEqual(helper.asked.last?.route == "set_setting", known)
            }
        }
    }

    /// The sixteenth group (task 492): `epic` of set_fields is listed and
    /// passed on only when the helper names it; to an older one the tool
    /// stands as it was, of a task alone.
    func testTheFieldsOfAnEpicAreSetOnlyByAHelperThatKnowsThem() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            caller["tracker_fields"] = .array(named + (known ? TrackerFields.epicFields : []).map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            helper.answer("set_fields", .object(["number": .number(3)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_fields" })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual((schema["properties"] as? [String: Any])?["epic"] != nil, known)
            XCTAssertEqual(schema["required"] as? [String], known ? ["fields"] : ["task", "fields"])
            let fields: JSONValue = .object(["tickets": .string("TT-1")])
            let ofEpic = try await resultOf(
                server.handle(call(3, "set_fields", ["epic": .number(3), "fields": fields])))
            XCTAssertEqual(text(of: ofEpic).contains("tracker_fields_unsupported"), !known, text(of: ofEpic))
            XCTAssertEqual(helper.asked.last?.arguments["epic"], known ? .number(3) : nil)
            _ = await server.handle(call(4, "set_fields", ["task": .number(4), "fields": fields]))
            XCTAssertEqual(helper.asked.last?.arguments["task"], .number(4))
        }
    }

    /// The seventeenth group (task 624), the help on Saqlume: a resource to
    /// Claude Code, which reads one without asking, a tool to Codex, which
    /// names the thread in a call alone; each session is told of it in words
    /// of its own, and beside an older helper of none of it.
    func testTheHelpGoesByAResourceToClaudeAndByAToolToCodex() async throws {
        let whole = SaqlumeTools.instructions.replacingOccurrences(of: SaqlumeTools.settingsInstructions, with: "")
        let threads = SaqlumeTools.threadInstructions.replacingOccurrences(of: SaqlumeTools.settingsInstructions, with: "")
        for (caller, base, help) in [
            (ownCaller, whole, SaqlumeTools.ownHelpInstructions),
            (foreignCaller, SaqlumeTools.foreignInstructions, SaqlumeTools.foreignHelpInstructions),
            (settlingCaller, SaqlumeTools.foreignInstructions, SaqlumeTools.ownHelpInstructions),
            (threadsCaller, threads, SaqlumeTools.threadHelpInstructions),
        ] {
            for known in [true, false] {
                let helper = FakeHelperLine()
                helper.answer("describe_caller", known ? helpingCaller(caller) : caller)
                helper.answer("describe_help", .object(["text": .string("Explorer: the files.")]))
                let server = MCPServer(helper: helper, clock: PauseClock())
                let result = try await resultOf(server.handle(initialize()))
                XCTAssertEqual(result["instructions"] as? String, known ? base + "\n\n" + help : base)
                let isThreads = caller == threadsCaller
                let capabilities = try XCTUnwrap(result["capabilities"] as? [String: Any])
                XCTAssertEqual(capabilities["resources"] != nil, known && !isThreads)
                let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"] as? [[String: Any]]
                let tool = tools?.first { $0["name"] as? String == "describe_help" }
                XCTAssertEqual(tool != nil, known && isThreads)
                guard known else {
                    let lines = await server.handle(request(3, "resources/list"))
                    let refused = try XCTUnwrap(lines.map(object).first)
                    XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, MCPFrame.methodNotFound)
                    continue
                }
                if isThreads {
                    XCTAssertEqual((tool?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, true)
                    let answer = try await resultOf(server.handle(call(
                        3, "describe_help", ["topic": .string("explorer")],
                        meta: ["threadId": "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"])))
                    XCTAssertEqual(text(of: answer), "Explorer: the files.")
                    XCTAssertEqual(helper.asked.last?.arguments, [
                        "topic": .string("explorer"), "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
                    ])
                    continue
                }
                let listed = try await resultOf(server.handle(request(3, "resources/list")))["resources"] as? [[String: Any]]
                XCTAssertEqual(listed?.map { $0["uri"] as? String }, ["saqlume://help"])
                let templates = try await resultOf(server.handle(request(4, "resources/templates/list")))
                XCTAssertEqual(
                    (templates["resourceTemplates"] as? [[String: Any]])?.map { $0["uriTemplate"] as? String },
                    ["saqlume://help/{topic}"])
                for (uri, topic) in [
                    ("saqlume://help", "overview"), ("saqlume://help/start", "start"), ("saqlume://help/explorer", "explorer"),
                ] {
                    let read = try await resultOf(server.handle(readResource(uri)))
                    let contents = try XCTUnwrap((read["contents"] as? [[String: Any]])?.first)
                    XCTAssertEqual(contents["uri"] as? String, uri)
                    XCTAssertEqual(contents["text"] as? String, "Explorer: the files.")
                    XCTAssertEqual(helper.asked.last?.route, "describe_help")
                    XCTAssertEqual(helper.asked.last?.arguments, ["topic": .string(topic)])
                }
            }
        }
    }

    /// A server of Codex's threads the helper has not told for one yet, being
    /// younger than its last cycle, or silent at the start: Codex reads the
    /// instructions and the tools but once, so both name the tool from the
    /// first, and the thread goes with its call. The review of task 624: they
    /// named the resource, and the first poll took it away.
    func testCodexIsToldOfTheToolBeforeTheHelperKnowsItsServer() async throws {
        for caller in [settlingCaller, ownCaller, nil] {
            let helper = FakeHelperLine()
            if let caller { helper.answer("describe_caller", helpingCaller(caller)) }
            helper.answer("describe_help", .object(["text": .string("Explorer: the files.")]))
            // Patience runs out at once for the silent helper alone: an answer
            // there is, is not raced.
            let silence = InstantClock(immediate: caller == nil)
            let server = MCPServer(helper: helper, clock: caller == nil ? silence : PauseClock())
            let result = try await resultOf(server.handle(initialize(client: "codex-mcp-client")))
            silence.immediate = false
            let told = try XCTUnwrap(result["instructions"] as? String)
            XCTAssertTrue(told.contains(SaqlumeTools.threadHelpInstructions), told)
            XCTAssertFalse(told.contains(SaqlumeTools.helpAddress), told)
            XCTAssertNil((result["capabilities"] as? [String: Any])?["resources"])
            let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"] as? [[String: Any]]
            XCTAssertEqual(tools?.filter { $0["name"] as? String == "describe_help" }.count, 1)

            for polled in [false, true] {
                if polled {
                    helper.answer("describe_caller", helpingCaller(threadsCaller))
                    _ = await server.handle(notification("notifications/initialized"))
                    _ = await server.poll()
                }
                let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
                let answer = try await resultOf(server.handle(call(3, "describe_help", [:], meta: ["threadId": thread])))
                XCTAssertEqual(text(of: answer), "Explorer: the files.")
                XCTAssertEqual(helper.asked.last?.arguments, ["thread": .string(thread)])
            }
        }
    }

    /// The resource a session was told of is read to its end, whatever the
    /// helper says of the caller later.
    func testTheResourceToldOfStaysThoughTheCallerTurnsOutToServeThreads() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", helpingCaller(settlingCaller))
        helper.answer("describe_help", .object(["text": .string("Explorer: the files.")]))
        let server = MCPServer(helper: helper, clock: PauseClock())
        let result = try await resultOf(server.handle(initialize()))
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["resources"])
        helper.answer("describe_caller", helpingCaller(threadsCaller))
        _ = await server.handle(notification("notifications/initialized"))
        _ = await server.poll()

        let read = try await resultOf(server.handle(readResource("saqlume://help/start")))

        XCTAssertEqual((read["contents"] as? [[String: Any]])?.first?["text"] as? String, "Explorer: the files.")
    }

    /// An address that is not the help's never reaches the helper, and what
    /// the helper refuses is said in its words.
    func testAHelpThatIsNotThereIsSaid() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", helpingCaller(ownCaller))
        helper.refuse("describe_help", code: "help_no_topic", message: "Its topics: explorer.")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        for (uri, words) in [("file:///etc/passwd", "saqlume://help"), ("saqlume://help/none", "Its topics: explorer.")] {
            let lines = await server.handle(readResource(uri))
            let said = try XCTUnwrap(lines.map(object).first)
            let error = try XCTUnwrap(said["error"] as? [String: Any])
            XCTAssertEqual(error["code"] as? Int, MCPFrame.resourceNotFound)
            XCTAssertTrue(try XCTUnwrap(error["message"] as? String).contains(words))
        }
        XCTAssertEqual(helper.asked.filter { $0.route == "describe_help" }.count, 1)
    }

    /// [caller] beside a helper that has the help.
    private func helpingCaller(_ caller: JSONValue) -> JSONValue {
        guard case var .object(fields) = caller else { return caller }
        fields["tracker_fields"] = .array(TrackerFields.help.map(JSONValue.string))
        return .object(fields)
    }

    private func readResource(_ uri: String) -> Data {
        line(["jsonrpc": "2.0", "id": 5, "method": "resources/read", "params": ["uri": uri]])
    }

    /// The queues of the project stand after all the session is told, and a
    /// project with none adds no word (task 543).
    func testTheInstructionsEndWithTheProjectsQueues() async throws {
        for (standing, base) in [
            ("own", SaqlumeTools.instructions.replacingOccurrences(of: SaqlumeTools.settingsInstructions, with: "")),
            ("foreign", SaqlumeTools.foreignInstructions),
        ] {
            for queues in [nil, "Saqlume: this project's queues"] {
                let helper = FakeHelperLine()
                guard case var .object(caller) = ownCaller else { return XCTFail("no caller") }
                caller["standing"] = .string(standing)
                caller["queues"] = queues.map(JSONValue.string)
                helper.answer("describe_caller", .object(caller))
                let server = MCPServer(helper: helper, clock: StillClock())
                let result = try await resultOf(server.handle(initialize()))
                XCTAssertEqual(result["instructions"] as? String, base + (queues.map { "\n\n" + $0 } ?? ""))
            }
        }
    }

    /// The thirteenth group (task 529): a session says what it waits for, and
    /// its server marks its calls, only to a helper that keeps it.
    func testAWaitIsSaidOnlyToAHelperThatKeepsIt() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            caller["tracker_fields"] = .array(named + (known ? TrackerFields.waits : []).map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            helper.answer("set_summary", .object(["shown": .bool(true)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_summary" })
            let properties = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            XCTAssertEqual(properties?["waiting"] != nil, known)
            XCTAssertEqual((tool["description"] as? String)?.contains("waiting"), known)
            let wait = JSONValue.object(["for": .string("own"), "what": .string("the build")])
            _ = await server.handle(call(3, "set_summary", ["now": .string("reading"), "waiting": wait]))
            XCTAssertEqual(helper.asked.last?.arguments["waiting"], known ? wait : nil)
            XCTAssertEqual(helper.asked.last?.arguments["knows_waiting"], known ? .bool(true) : nil)
        }
    }

    /// The eighteenth group (task 666): a wait takes `limit`, and its server
    /// marks its calls so, only with a helper that knows the word.
    func testAWaitForTheLimitIsShownOnlyWhenTheHelperKnowsIt() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            caller["tracker_fields"] = .array(
                named + (TrackerFields.waits + (known ? TrackerFields.limitWaits : [])).map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            helper.answer("set_summary", .object(["shown": .bool(true)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "set_summary" })
            let properties = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            let fields = (properties?["waiting"] as? [String: Any])?["properties"] as? [String: Any]
            let whom = try XCTUnwrap(fields?["for"] as? [String: Any])
            XCTAssertEqual(whom["enum"] as? [String], known ? ["owner", "own", "limit"] : ["owner", "own"])
            XCTAssertEqual((whom["description"] as? String)?.contains("limit"), known)
            _ = await server.handle(call(3, "set_summary", ["now": .string("reading")]))
            XCTAssertEqual(helper.asked.last?.arguments["knows_waiting"], .bool(true))
            XCTAssertEqual(helper.asked.last?.arguments["knows_limit_waiting"], known ? .bool(true) : nil)
        }
    }

    /// The twelfth group (task 453): a session names its working copy only to
    /// a helper that keeps its changes.
    func testTheCopyOfASessionIsNamedOnlyToAHelperThatKnowsIt() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            guard case var .object(caller) = typeFieldsCaller(ownCaller, typeFields: true),
                case let .array(named)? = caller["tracker_fields"]
            else { return XCTFail("no fields") }
            let groups = TrackerFields.ownersWords + TrackerFields.lineComments
                + (known ? TrackerFields.sessionFolders : [])
            caller["tracker_fields"] = .array(named + groups.map(JSONValue.string))
            helper.answer("describe_caller", .object(caller))
            helper.answer("set_summary", .object(["shown": .bool(true)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let listed = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
            let tool = tools.first { $0["name"] as? String == "set_summary" }
            let properties = (tool?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
            XCTAssertEqual(properties?["folder"] != nil, known)
            _ = await server.handle(call(3, "set_summary", ["now": .string("reading"), "folder": .string("/app/w")]))
            XCTAssertEqual(helper.asked.last?.arguments["folder"], known ? .string("/app/w") : nil)
            // And the comments on its changes (`answer_comments`).
            let answer = tools.first { $0["name"] as? String == "answer_comments" }?["inputSchema"] as? [String: Any]
            XCTAssertEqual((answer?["properties"] as? [String: Any])?["changes"] != nil, known)
            XCTAssertEqual(answer?["required"] as? [String], known ? ["answers"] : ["task", "answers"])
        }
    }

    /// The eighth group (task 425): set_fields and fields of add_task are
    /// listed only to a session whose helper names them.
    func testSetFieldsShowsOnlyWithTypeFields() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", typeFieldsCaller(ownCaller, typeFields: known))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.contains { $0["name"] as? String == "set_fields" }, known)
            let add = try XCTUnwrap(tools.first { $0["name"] as? String == "add_task" })
            let properties = try XCTUnwrap((add["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
            XCTAssertEqual(properties["fields"] != nil, known)
            XCTAssertNotNil(properties["schedule"], "the rest of add_task stays")
        }
    }

    /// A model may still send fields an older schema never showed it: to a
    /// helper that does not name the group they are dropped.
    func testAddTaskFieldsDroppedWithoutTypeFields() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", typeFieldsCaller(ownCaller, typeFields: known))
            helper.answer("add_task", .object(["number": .number(3)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let values: JSONValue = .object(["day": .string("2026-12-24")])
            _ = try await resultOf(
                server.handle(call(3, "add_task", ["title": .string("Post"), "fields": values])))
            XCTAssertEqual(helper.asked.last?.arguments["fields"], known ? values : nil)
            XCTAssertEqual(helper.asked.last?.arguments["title"], .string("Post"))
        }
    }

    /// set_fields to a helper that knows no such route is refused before it
    /// is asked, and goes to one that does.
    func testSetFieldsCallWithoutTheGroupIsRefused() async throws {
        for known in [false, true] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", typeFieldsCaller(ownCaller, typeFields: known))
            helper.answer("set_fields", .object(["number": .number(4), "changed": .bool(true)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let asked = helper.asked.count
            let result = try await resultOf(
                server.handle(
                    call(3, "set_fields", ["task": .number(4), "fields": .object(["day": .string("2026-12-24")])])))
            XCTAssertEqual(result["isError"] as? Bool == true, !known)
            if known {
                XCTAssertEqual(helper.asked.last?.route, "set_fields")
            } else {
                XCTAssertTrue(text(of: result).contains("tracker_fields_unsupported"), text(of: result))
                XCTAssertEqual(helper.asked.count, asked)
            }
        }
    }

    /// The fifth group (task 419, the first review's finding 3): a helper
    /// from before it lists no add_release, a move_task of epics alone and
    /// a set_task with no composition, and the fields a model still sends
    /// are dropped; one that names it lists and passes them.
    func testTheReleaseGroupIsShownAndSentOnlyWhenTheHelperNamesIt() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        fields["tracker_fields"] = .array(
            named + (TrackerFields.judges + TrackerFields.reviews).map(JSONValue.string))
        let before = JSONValue.object(fields)
        fields["tracker_fields"] = .array(
            named + (TrackerFields.judges + TrackerFields.reviews + TrackerFields.releases).map(JSONValue.string))
        for (caller, known) in [(before, false), (JSONValue.object(fields), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            helper.answer("move_task", .object(["number": .number(1)]))
            helper.answer("set_task", .object(["number": .number(5)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            let names = tools.compactMap { $0["name"] as? String }
            XCTAssertEqual(names.contains("add_release"), known)
            XCTAssertTrue(names.contains("start_review"), "the fourth group stays")
            func schema(_ name: String) throws -> [String: Any] {
                let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
                return try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            }
            let move = try schema("move_task")
            XCTAssertEqual((move["properties"] as? [String: Any])?["release"] != nil, known)
            XCTAssertNotNil((move["properties"] as? [String: Any])?["epic"])
            XCTAssertEqual(move["required"] as? [String], known ? ["task"] : ["task", "epic"])
            XCTAssertEqual((try schema("set_task")["properties"] as? [String: Any])?["composition"] != nil, known)

            _ = try await resultOf(server.handle(call(
                3, "move_task", ["task": .number(1), "release": .number(4)])))
            XCTAssertEqual(helper.asked.last?.arguments["release"] != nil, known)
            _ = try await resultOf(server.handle(call(
                4, "set_task",
                ["release": .number(5), "status": .string("review"), "composition": .array([.number(1)])])))
            XCTAssertEqual(helper.asked.last?.arguments["composition"] != nil, known)
            XCTAssertEqual(helper.asked.last?.arguments["status"], .string("review"))
        }
    }

    /// The sixth group (task 426): a helper that names routines by key
    /// lists `routine` as a key on the routines' tools, `describe_tracker`
    /// and `add_task`; one before it lists them as before, by the task's
    /// number, with no `routine_archive` and no `schedule.key`.
    func testTheRoutineKeysAreShownOnlyWhenTheHelperNamesThem() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        let groups = TrackerFields.judges + TrackerFields.reviews + TrackerFields.releases
        fields["tracker_fields"] = .array(named + groups.map(JSONValue.string))
        let before = JSONValue.object(fields)
        fields["tracker_fields"] = .array(named + (groups + TrackerFields.routines).map(JSONValue.string))
        for (caller, known) in [(before, false), (JSONValue.object(fields), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            func schema(_ name: String) throws -> [String: Any] {
                let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name }, name)
                return try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            }
            func properties(_ name: String) throws -> [String: Any] {
                try XCTUnwrap(try schema(name)["properties"] as? [String: Any])
            }
            for name in ["finish_run", "run_routine", "propose_edit", "set_edit"] {
                XCTAssertEqual(try properties(name)["routine"] != nil, known, name)
                XCTAssertEqual(try properties(name)["task"] != nil, !known, name)
                let required = try XCTUnwrap(try schema(name)["required"] as? [String])
                XCTAssertEqual(required.contains("routine"), known, name)
                XCTAssertEqual(required.contains("task"), !known, name)
            }
            // What is kept of a line is said before it is written (task 485).
            for (field, kept) in [("report", 200), ("next_reason", 300)] {
                let said = try XCTUnwrap(try properties("finish_run")[field] as? [String: Any])
                XCTAssertEqual((said["description"] as? String)?.contains("first \(kept) characters"), true, field)
            }
            for name in ["describe_tracker", "take_task", "post_task", "put_file"] {
                XCTAssertEqual(try properties(name)["routine"] != nil, known, name)
                XCTAssertNotNil(try properties(name)["task"], name)
            }
            XCTAssertEqual(try properties("describe_tracker")["routine_archive"] != nil, known)
            let routine = try XCTUnwrap(try properties("add_task")["routine"] as? [String: Any])
            XCTAssertEqual(routine["type"] as? String, known ? "string" : "integer")
            let schedule = try XCTUnwrap(try properties("add_task")["schedule"] as? [String: Any])
            XCTAssertEqual((schedule["properties"] as? [String: Any])?["key"] != nil, known)
        }
    }

    private func briefingCaller(_ caller: JSONValue) -> JSONValue {
        guard case var .object(fields) = knowingCaller(caller), case let .array(named)? = fields["tracker_fields"] else {
            return caller
        }
        fields["tracker_fields"] = .array(named + TrackerFields.briefs.map(JSONValue.string))
        return .object(fields)
    }

    /// The second group (task 388) goes by its own word: a helper that
    /// knows task 322's fields alone lists no review_brief and no files, and
    /// the fields a model still sends are dropped.
    func testTheBriefGroupIsShownAndSentOnlyWhenTheHelperNamesIt() async throws {
        for (caller, known) in [(knowingCaller(ownCaller), false), (briefingCaller(ownCaller), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            helper.answer("set_stage", .object(["number": .number(1)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.contains { $0["name"] as? String == "review_brief" }, known)
            for name in ["set_task", "set_stage"] {
                let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
                let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
                let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
                XCTAssertEqual(properties["files"] != nil, known, name)
                XCTAssertNotNil(properties["outcome"], "the first group stays")
            }

            _ = try await resultOf(server.handle(call(
                3, "set_stage", ["task": .number(1), "stage": .string("plan"), "files": .array([.string("d.md")])])))
            XCTAssertEqual(helper.asked.last?.arguments["files"] != nil, known)
        }
    }

    /// The third group (task 389) goes by its own word too: a helper that
    /// knows the reviewer's brief alone lists no judge_brief, the tool and
    /// the field, and the field a model still sends is dropped.
    func testTheJudgeGroupIsShownAndSentOnlyWhenTheHelperNamesIt() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        fields["tracker_fields"] = .array(named + TrackerFields.judges.map(JSONValue.string))
        for (caller, known) in [(briefingCaller(ownCaller), false), (JSONValue.object(fields), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            helper.answer("post_review", .object(["number": .number(1)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.contains { $0["name"] as? String == "judge_brief" }, known)
            XCTAssertTrue(tools.contains { $0["name"] as? String == "review_brief" }, "the second group stays")
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == "post_review" })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            XCTAssertEqual(properties["judge_brief"] != nil, known)
            XCTAssertNotNil(properties["brief"], "the second group stays")

            _ = try await resultOf(server.handle(call(
                3, "post_review", ["task": .number(1), "brief": .number(3), "judge_brief": .number(4)])))
            XCTAssertEqual(helper.asked.last?.arguments["judge_brief"] != nil, known)
            XCTAssertEqual(helper.asked.last?.arguments["brief"], .number(3))
        }
    }

    /// The fourth group (task 390): a helper that runs the reviews lists
    /// start_review and the post_review of fates, and neither review_brief
    /// nor judge_brief nor the verdicts; a helper before it lists those and
    /// gets no fates and no finding, which a model may still send.
    func testTheReviewGroupIsShownAndSentOnlyWhenTheHelperNamesIt() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        fields["tracker_fields"] = .array(named + TrackerFields.judges.map(JSONValue.string))
        let before = JSONValue.object(fields)
        fields["tracker_fields"] = .array(
            named + (TrackerFields.judges + TrackerFields.reviews).map(JSONValue.string))
        for (caller, known) in [(before, false), (JSONValue.object(fields), true)] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            helper.answer("post_review", .object(["number": .number(1)]))
            helper.answer("offer_task", .object(["number": .number(1)]))
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())

            let result = try await resultOf(server.handle(request(2, "tools/list")))
            let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
            let names = tools.compactMap { $0["name"] as? String }
            XCTAssertEqual(names.contains("start_review"), known)
            XCTAssertEqual(names.contains("review_brief"), !known)
            XCTAssertEqual(names.contains("judge_brief"), !known)
            XCTAssertEqual(names.filter { $0 == "post_review" }.count, 1)
            func properties(_ name: String) throws -> [String: Any] {
                let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
                let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
                return try XCTUnwrap(schema["properties"] as? [String: Any])
            }
            let review = try properties("post_review")
            XCTAssertEqual(review["fates"] != nil, known)
            XCTAssertEqual(review["findings"] != nil, !known)
            XCTAssertEqual(review["judge_brief"] != nil, !known)
            XCTAssertNotNil(review["no_round"])
            XCTAssertEqual(try properties("offer_task")["finding"] != nil, known)
            // Whether an offer that names no finding could have named one.
            _ = try await resultOf(server.handle(call(9, "offer_task", ["task": .number(1)])))
            XCTAssertEqual(helper.asked.last?.arguments[TrackerFields.markKey], known ? .bool(true) : nil)

            let fates: JSONValue = .array([
                .object(["finding": .number(1), "fate": .string("none"), "reason": .string("так")])
            ])
            _ = try await resultOf(server.handle(call(
                3, "post_review", ["task": .number(1), "round": .number(1), "fates": fates])))
            XCTAssertEqual(helper.asked.last?.arguments["fates"] != nil, known)
            _ = try await resultOf(server.handle(call(
                4, "offer_task",
                ["task": .number(1), "title": .string("Т"), "text": .string("т"), "verdict": .string("в"),
                 "recommend": .string("task"), "finding": .number(1)])))
            XCTAssertEqual(helper.asked.last?.arguments["finding"] != nil, known)
            XCTAssertEqual(helper.asked.last?.arguments["title"], .string("Т"))
        }
    }

    /// A helper that learns to run the reviews changes the list at the next
    /// poll.
    func testTheListChangesWhenTheHelperLearnsToRunTheReviews() async throws {
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        fields["tracker_fields"] = .array(named + TrackerFields.judges.map(JSONValue.string))
        let helper = FakeHelperLine()
        helper.answer("describe_caller", .object(fields))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))
        fields["tracker_fields"] = .array(
            named + (TrackerFields.judges + TrackerFields.reviews).map(JSONValue.string))
        helper.answer("describe_caller", .object(fields))

        let changed = await server.poll()

        XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
            "notifications/tools/list_changed",
        ])
    }

    /// So does one that learns the judge's brief: poll heard it once and
    /// dropped it (task 390).
    func testTheListChangesWhenTheHelperLearnsTheJudgesBrief() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", briefingCaller(ownCaller))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))
        guard case var .object(fields) = briefingCaller(ownCaller), case let .array(named)? = fields["tracker_fields"]
        else { return XCTFail("no fields named") }
        fields["tracker_fields"] = .array(named + TrackerFields.judges.map(JSONValue.string))
        helper.answer("describe_caller", .object(fields))

        let changed = await server.poll()

        XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
            "notifications/tools/list_changed",
        ])
    }

    /// A Codex thread moves the stages of its own task: the call names it.
    func testSetStageTakesAThread() async throws {
        XCTAssertTrue(HelperRouteKind.setStage.namesAThread)
        let helper = FakeHelperLine()
        helper.answer("describe_caller", threadsCaller)
        helper.answer("set_stage", .object(["number": .number(1)]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        _ = try await resultOf(server.handle(call(
            3, "set_stage", ["task": .number(1), "stage": .string("build")],
            meta: ["threadId": "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"]
        )))

        XCTAssertEqual(helper.asked.last?.route, "set_stage")
        XCTAssertEqual(helper.asked.last?.arguments, [
            "task": .number(1), "stage": .string("build"),
            "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
        ])
        let request = try HelperRouteRequest.decode(
            kind: .setStage, payload: ["task": .number(1), "stage": .string("build")])
        XCTAssertEqual(request, .setStage(.task(1), stage: "build", skip: nil))
    }

    func testInstructionsTellALeadHowToWorkInEachMode() {
        // Every session is told where a lead reads how to work.
        XCTAssertTrue(SaqlumeTools.trackerInstructions.contains("On an epic, describe_tracker {epic} first"))
        // What a session needs only at a tool is in that tool's description.
        let described = SaqlumeTools.list.compactMap { tool -> String? in
            guard case let .object(fields) = tool, case let .string(name)? = fields["name"],
                  ["take_task", "describe_tracker", "ready_to_end"].contains(name),
                  case let .string(description)? = fields["description"] else { return nil }
            return description
        }
        let told = ([SaqlumeTools.leadInstructions, SaqlumeTools.trackerInstructions] + described)
            .joined(separator: "\n\n")
        for phrase in [
            "describe_tracker", "take_task {epic}", "interactive", "auto", "released",
            "Saqlume: the owner", "subagents", "summary",
            // A second session started on an epic another already leads.
            "If take_task {epic} answers tracker_taken, another session leads the epic: tell the "
                + "owner so and stop; do not work on it.",
            // The owner's words written before the take.
            "owner_unread",
            // A comment is told, not typed: the reading marks what is new.
            "new: true",
            // A lead the owner ends cleans up first, and says so: the tool,
            // listed to every session at its start, tells it.
            "First clean up after yourself as the project's rules say",
            "Saqlume told you this session is ending",
            // One with no work of the tracker's may offer its end, and the
            // owner decides (task 583).
            "Not after every answer", "whether to end the session, and they decide",
            // A lead on its own closes its epic's tasks.
            "set_task done",
        ] {
            XCTAssertTrue(told.contains(phrase), phrase)
        }
    }

    /// The window makes a task's number a link to it: a session writes the
    /// number alone. «надо, чтобы агенты печатали только номер без названия»
    /// (the owner, 2026-11-28). One of another project it names by the
    /// project too (task 527).
    func testASessionNamesATaskByItsNumberAlone() async throws {
        let phrase = "Name a task or an epic of this project by its number alone, as #12, and one of another "
            + "project by the project's name and the number, as tez#41, the name again at each number, "
            + "no № or backticks: the window makes them links."

        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let result = try await resultOf(server.handle(request(2, "tools/list")))
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let post = try XCTUnwrap(tools.first { $0["name"] as? String == "post_task" })
        let description = try XCTUnwrap(post["description"] as? String)
        XCTAssertTrue(description.contains(phrase))
    }

    /// Without the right to record the screen nothing can be pictured, and
    /// only the owner can give it; a window that is not there may be one the
    /// agent named wrong.
    func testACaptureRefusalSaysWhatToDo() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        helper.refuse("capture_screen", code: "screen_recording_needed", message: "no right")
        let unrecorded = try await resultOf(server.handle(call(3, "capture_screen", [:])))
        helper.refuse("capture_screen", code: "no_such_window", message: "no window")
        let missing = try await resultOf(server.handle(call(4, "capture_screen", ["app": .string("Xcode")])))

        XCTAssertEqual(text(of: unrecorded),
                       "screen_recording_needed: no right "
                           + "The owner has a plaque that opens System Settings › Privacy & Security › "
                           + "Screen & System Audio Recording: ask them to turn saqlume on there, "
                           + "then to quit and reopen saqlume.")
        XCTAssertEqual(text(of: missing),
                       "no_such_window: no window "
                           + "Name the app as its menu shows it or by its bundle id; the window must "
                           + "be on the screen, not minimised.")
    }

    func testARefusalIsAToolErrorWithItsCode() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.refuse("run_in_app", code: "awaiting_owner", message: "the owner has not answered yet")
        helper.refuse("describe_app", code: "foreign_session", message: "this session is not saqlume's")
        helper.refuse("stop_run", code: "unknown_run", message: "no such run")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let waiting = try await resultOf(server.handle(call(3, "run_in_app", [
            "argv": .array([.string("ls")]),
            "cwd": .string("/tmp"),
            "reason": .string("look"),
        ])))
        let foreign = try await resultOf(server.handle(call(4, "describe_app", [:])))
        let plain = try await resultOf(server.handle(call(5, "stop_run", ["run_id": .string("r1")])))

        XCTAssertEqual(waiting["isError"] as? Bool, true)
        XCTAssertEqual(text(of: waiting),
                       "awaiting_owner: the owner has not answered yet "
                           + "Tell the owner you are waiting and ask again later.")
        XCTAssertEqual(text(of: foreign),
                       "foreign_session: this session is not saqlume's "
                           + "Ask the owner to make this session saqlume's, and do not try again "
                           + "until they say it is.")
        XCTAssertEqual(text(of: plain), "unknown_run: no such run")
        XCTAssertEqual(helper.asked.last?.patience, .seconds(10))
    }

    /// The arguments go to the helper as the agent wrote them: the helper
    /// checks them, and its refusal says what was wrong.
    func testAToolsArgumentsReachTheHelperAsGiven() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("describe_run", .object(["state": .string("running")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(call(3, "describe_run", ["run_id": .string("r1")])))

        XCTAssertEqual(helper.asked.last?.route, "describe_run")
        XCTAssertEqual(helper.asked.last?.arguments, ["run_id": .string("r1")])
        XCTAssertNil(result["isError"])
        XCTAssertTrue(text(of: result).contains("\"state\" : \"running\""))
    }

    /// Codex starts a thread's MCP servers under its shared server and reads
    /// their tools once: they are listed whatever the thread, with what to do
    /// when a call is refused, and each call says the thread Codex names.
    func testAServerForCodexsThreadsListsTheToolsAndNamesTheThread() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", threadsCaller)
        helper.answer("describe_app", .object(["pid": .number(1)]))
        let server = MCPServer(helper: helper, clock: StillClock())

        let initialized = try await resultOf(server.handle(initialize()))
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        _ = try await resultOf(server.handle(call(
            3, "describe_app", [:], meta: ["threadId": "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"]
        )))

        let instructions = try XCTUnwrap(initialized["instructions"] as? String)
        // The helper here names no settings.
        XCTAssertEqual(instructions, SaqlumeTools.threadInstructions.replacingOccurrences(
            of: SaqlumeTools.settingsInstructions, with: ""))
        // What a thread not the owner's does is said with the refusal.
        XCTAssertTrue(try XCTUnwrap(SaqlumeTools.advice(for: "foreign_session")).contains("do not try again"))
        XCTAssertTrue(instructions.hasSuffix(SaqlumeTools.foreignInstructions))
        XCTAssertEqual((tools as? [Any])?.count, 34)
        XCTAssertEqual(helper.asked.last?.route, "describe_app")
        XCTAssertEqual(helper.asked.last?.arguments, [
            "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
        ])
    }

    /// The queue of heavy runs is read by the sessions its rule is told to:
    /// an own session and Codex's threads, not a foreign one (task 149, R7).
    /// A thread's call names its thread, as every tool of a thread does.
    func testDescribeLoadIsListedWhereItsRuleIsToldAndNamesTheThread() async throws {
        var listed: [[String]] = []
        for caller in [ownCaller, threadsCaller, foreignCaller] {
            let helper = FakeHelperLine()
            helper.answer("describe_caller", caller)
            let server = MCPServer(helper: helper, clock: StillClock())
            _ = await server.handle(initialize())
            let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"] as? [[String: Any]]
            listed.append((tools ?? []).compactMap { $0["name"] as? String })
        }
        XCTAssertEqual(listed.map { $0.contains("describe_load") }, [true, true, false])
        XCTAssertEqual(listed[1].count, 34)

        let helper = FakeHelperLine()
        helper.answer("describe_caller", threadsCaller)
        helper.answer("describe_load", .object(["places": .number(2)]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let read = try await resultOf(server.handle(call(
            3, "describe_load", [:], meta: ["threadId": "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"]
        )))

        XCTAssertNil(read["isError"])
        XCTAssertEqual(helper.asked.last?.route, "describe_load")
        XCTAssertEqual(helper.asked.last?.arguments, ["thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b")])
    }

    /// A helper older than the queue does not know the route: the agent reads
    /// that this saqlume has no queue and runs as usual (R9). Another tool's
    /// unknown route says what it said before.
    func testDescribeLoadOfAHelperWithoutTheRouteSaysThereIsNoQueue() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.refuse("describe_load", code: "unknown_request", message: "Unknown saqlume request type")
        helper.refuse("describe_app", code: "unknown_request", message: "Unknown saqlume request type")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let old = try await resultOf(server.handle(call(3, "describe_load", [:])))
        let other = try await resultOf(server.handle(call(4, "describe_app", [:])))

        XCTAssertEqual(old["isError"] as? Bool, true)
        XCTAssertTrue(text(of: old).hasPrefix("no_load_queue:"), text(of: old))
        XCTAssertTrue(text(of: old).contains("as usual"), text(of: old))
        XCTAssertEqual(text(of: other), "unknown_request: Unknown saqlume request type")
    }

    /// Only a server the helper says speaks for threads passes a thread on:
    /// Claude Code's `_meta` is no word of the helper's to take.
    func testAServerOfAnOwnSessionPassesNoThread() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        helper.answer("describe_app", .object(["pid": .number(1)]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        _ = try await resultOf(server.handle(call(3, "describe_app", [:], meta: ["threadId": "x"])))

        XCTAssertEqual(helper.asked.last?.arguments, [:])
    }

    /// The server decides nothing about the lease: a take goes to the helper
    /// with the agent's own words, and what the helper answers comes back as
    /// text, a refusal as the tool's error, both in the helper's words.
    func testTakeDevicePassesArguments() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        helper.answer("take_device", .object(["result": .string("held"), "holder": .string("someone")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        let given: [String: JSONValue] = [
            "device": .string("192.168.1.5:5555"),
            "for": .string("90m"),
            "apps": .array([.string("com.example.app")]),
            "wait": .string("10m"),
        ]

        let result = try await resultOf(server.handle(call(3, "take_device", given)))

        XCTAssertEqual(helper.asked.last?.route, "take_device")
        XCTAssertEqual(helper.asked.last?.patience, .seconds(10))
        XCTAssertEqual(helper.asked.last?.arguments, given)
        XCTAssertNil(result["isError"])
        XCTAssertTrue(text(of: result).contains("\"result\" : \"held\""))
    }

    /// The schema refuses zero and keeps to the route's limits on app ids.
    func testTakeDeviceSchemaPinsDurationsAndApps() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(request(2, "tools/list")))

        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        let take = try XCTUnwrap(tools.first { $0["name"] as? String == "take_device" })
        let properties = try XCTUnwrap((take["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        XCTAssertEqual(properties["for"]?["pattern"] as? String, "^0*[1-9]\\d*[smh]$")
        XCTAssertEqual(properties["wait"]?["pattern"] as? String, "^0*[1-9]\\d*[smh]$")
        XCTAssertEqual(properties["apps"]?["maxItems"] as? Int, 20)
        let items = properties["apps"]?["items"] as? [String: Any]
        XCTAssertEqual(items?["minLength"] as? Int, 1)
        XCTAssertEqual(items?["maxLength"] as? Int, 200)
    }

    /// A caller outside every session who becomes a foreign one is shown the
    /// lease tools, and told once.
    func testOutsideBecomingForeignSendsOneListChanged() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", .object(["standing": .string("outside")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))
        let before = try await resultOf(server.handle(request(2, "tools/list")))["tools"]

        helper.answer("describe_caller", foreignCaller)
        let changed = await server.poll()
        let again = await server.poll()

        XCTAssertEqual((before as? [Any])?.count, 0)
        XCTAssertEqual(try changed.map(object).map { $0["method"] as? String }, [
            "notifications/tools/list_changed",
        ])
        XCTAssertTrue(again.isEmpty)
        let tools = try await resultOf(server.handle(request(3, "tools/list")))["tools"]
        XCTAssertEqual((tools as? [Any])?.count, 28)
    }

    /// A caller the helper has not placed yet is told outside, settling: it
    /// is listed what a foreign session is, `set_summary` among it, until the
    /// helper places it. On 2026-11-25 such a session was listed nothing for
    /// 29 seconds, and its first `set_summary` failed.
    func testASettlingCallerOutsideIsListedWhatAForeignOneIs() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", outsideSettlingCaller)
        let server = MCPServer(helper: helper, clock: PauseClock())
        let result = try await resultOf(server.handle(initialize()))
        _ = await server.handle(notification("notifications/initialized"))
        let before = try await resultOf(server.handle(request(2, "tools/list")))["tools"]
        let names = (before as? [[String: Any]])?.compactMap { $0["name"] as? String }
        let quick = await server.nextPoll()

        helper.answer("describe_caller", ownCaller)
        let changed = await server.poll()
        let placed = try await resultOf(server.handle(request(3, "tools/list")))["tools"]

        XCTAssertEqual(result["instructions"] as? String, SaqlumeTools.foreignInstructions)
        XCTAssertEqual(names?.count, 28)
        XCTAssertTrue(names?.contains("set_summary") ?? false)
        XCTAssertEqual(quick, .seconds(1))
        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual((placed as? [Any])?.count, 34)
    }

    /// The loop's first sleep is taken as the process starts, before
    /// `initialize`: it is a second, so that a session settling meanwhile is
    /// asked about again then, not half a minute later.
    func testTheFirstSleepBeforeInitializeIsASecond() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        let server = MCPServer(helper: helper, clock: StillClock())

        let first = await server.nextPoll()
        _ = await server.handle(initialize())
        let after = await server.nextPoll()

        XCTAssertEqual(first, .seconds(1))
        XCTAssertEqual(after, .seconds(30))
        XCTAssertTrue(helper.asked.count == 1, "the first sleep asks the helper nothing")
    }

    /// One that settles outside every session loses them, and is told.
    func testASettlingCallerThatStaysOutsideLosesTheList() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", outsideSettlingCaller)
        let server = MCPServer(helper: helper, clock: PauseClock())
        _ = await server.handle(initialize())
        _ = await server.handle(notification("notifications/initialized"))

        helper.answer("describe_caller", .object(["standing": .string("outside")]))
        let changed = await server.poll()
        let tools = try await resultOf(server.handle(request(2, "tools/list")))["tools"]

        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual((tools as? [Any])?.count, 0)
    }

    func testTakeDeviceNamesTheThreadOfACodexServer() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", threadsCaller)
        helper.answer("take_device", .object(["status": .string("taken")]))
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        _ = try await resultOf(server.handle(call(
            3, "take_device", ["device": .string("R5CX61HDS1H")],
            meta: ["threadId": "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"]
        )))

        XCTAssertEqual(helper.asked.last?.arguments, [
            "device": .string("R5CX61HDS1H"),
            "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
        ])
    }

    func testALeaseRefusalIsAToolErrorInTheHelpersWords() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", foreignCaller)
        helper.refuse("drop_device", code: "no_such_device", message: "no such phone")
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let result = try await resultOf(server.handle(call(3, "drop_device", [:])))

        XCTAssertEqual(result["isError"] as? Bool, true)
        XCTAssertEqual(text(of: result), "no_such_device: no such phone")
    }

    func testAnUnknownToolIsAnInvalidParameter() async throws {
        let helper = FakeHelperLine()
        helper.answer("describe_caller", ownCaller)
        let server = MCPServer(helper: helper, clock: StillClock())
        _ = await server.handle(initialize())

        let answer = try await single(server.handle(call(3, "describe_rules", [:])))

        XCTAssertEqual((answer["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertFalse(helper.asked.contains { $0.route == "describe_rules" })
    }

    func testAnUnknownMethodIsMethodNotFound() async throws {
        let server = MCPServer(helper: FakeHelperLine(), clock: StillClock())

        let answer = try await single(server.handle(request(7, "resources/list")))

        XCTAssertEqual(answer["id"] as? Int, 7)
        XCTAssertEqual((answer["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testAPingIsAnsweredEmpty() async throws {
        let server = MCPServer(helper: FakeHelperLine(), clock: StillClock())

        let answer = try await single(server.handle(request("p", "ping")))

        XCTAssertEqual(answer["id"] as? String, "p")
        XCTAssertEqual((answer["result"] as? [String: Any])?.count, 0)
    }

    func testANotificationGetsNoAnswer() async throws {
        let server = MCPServer(helper: FakeHelperLine(), clock: StillClock())

        let initialized = await server.handle(notification("notifications/initialized"))
        let cancelled = await server.handle(notification("notifications/cancelled"))

        XCTAssertTrue(initialized.isEmpty)
        XCTAssertTrue(cancelled.isEmpty)
    }

    func testABrokenLineIsAParseError() async throws {
        let server = MCPServer(helper: FakeHelperLine(), clock: StillClock())

        let answer = try await single(server.handle(Data("{\"jsonrpc\": \"2.0\", \"id\":".utf8)))

        XCTAssertTrue(answer["id"] is NSNull)
        XCTAssertEqual((answer["error"] as? [String: Any])?["code"] as? Int, -32700)
    }

    func testALineThatIsNoRequestIsAnInvalidRequest() async throws {
        let server = MCPServer(helper: FakeHelperLine(), clock: StillClock())

        let answer = try await single(server.handle(Data("[1, 2]".utf8)))

        XCTAssertEqual((answer["error"] as? [String: Any])?["code"] as? Int, -32600)
    }

    // MARK: - Lines

    private let ownCaller: JSONValue = .object([
        "standing": .string("own"),
        "session": .object(["id": .string("session-1"), "vendor": .string("claude")]),
    ])
    /// [caller] as a helper that knows the fields of task 322 says it.
    private func knowingCaller(_ caller: JSONValue) -> JSONValue {
        guard case var .object(fields) = caller else { return caller }
        fields["tracker_fields"] = .array([.string("outcome"), .string("severity"), .string("from_fix")])
        return .object(fields)
    }
    private let foreignCaller: JSONValue = .object([
        "standing": .string("foreign"),
        "session": .object(["id": .string("session-1"), "vendor": .string("codex")]),
    ])
    private let threadsCaller: JSONValue = .object([
        "standing": .string("outside"),
        "for_threads": .bool(true),
    ])
    private let outsideSettlingCaller: JSONValue = .object([
        "standing": .string("outside"),
        "settling": .bool(true),
    ])
    private let settlingCaller: JSONValue = .object([
        "standing": .string("foreign"),
        "settling": .bool(true),
        "session": .object(["id": .string("session-1"), "vendor": .string("claude")]),
    ])

    private func initialize(version: String = "2025-06-18", client: String = "test") -> Data {
        line([
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": version,
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": client, "version": "1"],
            ],
        ])
    }

    private func request(_ id: Any, _ method: String) -> Data {
        line(["jsonrpc": "2.0", "id": id, "method": method])
    }

    private func notification(_ method: String) -> Data {
        line(["jsonrpc": "2.0", "method": method])
    }

    private func call(
        _ id: Int,
        _ name: String,
        _ arguments: [String: JSONValue],
        meta: [String: Any]? = nil
    ) -> Data {
        let encoded = try! JSONEncoder().encode(arguments)
        var params: [String: Any] = [
            "name": name,
            "arguments": try! JSONSerialization.jsonObject(with: encoded),
        ]
        params["_meta"] = meta
        return line([
            "jsonrpc": "2.0",
            "id": id,
            "method": "tools/call",
            "params": params,
        ])
    }

    private func line(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        XCTAssertFalse(data.contains(UInt8(ascii: "\n")), "one message is one line")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func single(_ answers: [Data]) throws -> [String: Any] {
        XCTAssertEqual(answers.count, 1)
        let answer = try object(XCTUnwrap(answers.first))
        XCTAssertEqual(answer["jsonrpc"] as? String, "2.0")
        return answer
    }

    private func resultOf(_ answers: [Data]) throws -> [String: Any] {
        try XCTUnwrap(single(answers)["result"] as? [String: Any])
    }

    private func text(of result: [String: Any]) -> String {
        let content = result["content"] as? [[String: Any]] ?? []
        return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
}

/// The helper as the server sees it: an answer, a refusal, or nothing at all
/// for each route, and every question asked of it kept in order.
private final class FakeHelperLine: HelperLine, @unchecked Sendable {
    struct Asked {
        let route: String
        let arguments: [String: JSONValue]
        let patience: Duration
    }

    private let lock = NSLock()
    private var answers: [String: Result<JSONValue, HelperRefusal>] = [:]
    private var later: [String: JSONValue] = [:]
    private var questions: [Asked] = []
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]

    var asked: [Asked] { lock.withLock { questions } }

    func answer(_ route: String, _ value: JSONValue) {
        lock.withLock {
            answers[route] = .success(value)
            later[route] = nil
        }
    }

    /// `first` to the next question on this route, `then` to every one after.
    func answer(_ route: String, _ first: JSONValue, then: JSONValue) {
        lock.withLock {
            answers[route] = .success(first)
            later[route] = then
        }
    }

    func refuse(_ route: String, code: String, message: String) {
        lock.withLock { answers[route] = .failure(HelperRefusal(code: code, message: message)) }
    }

    func silence(_ route: String) {
        lock.withLock { answers[route] = nil }
    }

    /// Keeps this route's answers back until `release`.
    func hold(_ route: String) {
        lock.withLock { held[route] = [] }
    }

    func release(_ route: String) {
        let waiting = lock.withLock { held.removeValue(forKey: route) ?? [] }
        for continuation in waiting { continuation.resume() }
    }

    func ask(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration
    ) async throws -> JSONValue {
        lock.withLock { questions.append(Asked(route: route, arguments: arguments, patience: patience)) }
        await withCheckedContinuation { continuation in
            let kept = lock.withLock {
                guard held[route] != nil else { return false }
                held[route]?.append(continuation)
                return true
            }
            if !kept { continuation.resume() }
        }
        let answer = lock.withLock {
            defer {
                if let next = later.removeValue(forKey: route) { answers[route] = .success(next) }
            }
            return answers[route]
        }
        guard let answer else {
            // Silent until the server stops waiting.
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        }
        return try answer.get()
    }
}

/// A clock whose every wait is over at once while `immediate`: the server's
/// patience runs out the moment it starts waiting. Until then it waits as
/// `StillClock` does, so an answer the helper has is not raced.
private final class InstantClock: MCPClock, @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Duration] = []
    private var expires: Bool

    init(immediate: Bool = true) {
        expires = immediate
    }

    var slept: [Duration] { lock.withLock { waits } }

    var immediate: Bool {
        get { lock.withLock { expires } }
        set { lock.withLock { expires = newValue } }
    }

    func sleep(for duration: Duration) async throws {
        let now = lock.withLock {
            waits.append(duration)
            return expires
        }
        if !now { try await Task.sleep(for: .seconds(3600)) }
    }
}

/// A clock whose short pauses end at once and are kept, while its waits for
/// the helper never end: the server's own pacing, counted, against an answer
/// that is never raced.
private final class PauseClock: MCPClock, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [Duration] = []

    var pauses: [Duration] { lock.withLock { kept } }

    func sleep(for duration: Duration) async throws {
        guard duration < .seconds(1) else {
            try await Task.sleep(for: .seconds(3600))
            return
        }
        lock.withLock { kept.append(duration) }
    }
}

/// A clock whose waits never end on their own: the helper's answer always
/// comes first.
private struct StillClock: MCPClock {
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: .seconds(3600))
    }
}

/// The line the server ships with: one request over a real Unix socket, and
/// the answer told from the other lines the helper may write.
final class UnixSocketHelperLineTests: XCTestCase {
    func testTheAnswerIsTheLineWithTheRequestsID() async throws {
        let helper = try OneShotSocket { request in
            let id = request["request_id"] as? String ?? ""
            return [
                #"{"protocol_version":1,"request_id":null,"type":"snapshot","payload":{}}"#,
                #"{"protocol_version":1,"request_id":"someone-else","type":"caller","payload":{"standing":"foreign"}}"#,
                #"{"protocol_version":1,"request_id":"\#(id)","type":"caller","payload":{"standing":"own"}}"#,
            ]
        }
        let line = UnixSocketHelperLine(socketURL: helper.url)

        let answer = try await line.ask("describe_caller", [:], patience: .seconds(2))

        XCTAssertEqual(answer, .object(["standing": .string("own")]))
        XCTAssertEqual(helper.received?["type"] as? String, "describe_caller")
        XCTAssertEqual(helper.received?["protocol_version"] as? Int, 1)
    }

    func testARefusalIsThrownWithItsCode() async throws {
        let helper = try OneShotSocket { request in
            let id = request["request_id"] as? String ?? ""
            return [
                #"{"protocol_version":1,"request_id":"\#(id)","type":"run_in_app","error":{"code":"foreign_session","message":"not Saqlume's"}}"#,
            ]
        }
        let line = UnixSocketHelperLine(socketURL: helper.url)

        do {
            _ = try await line.ask("run_in_app", ["argv": .array([.string("ls")])], patience: .seconds(2))
            XCTFail("a refusal must be thrown")
        } catch let refusal as HelperRefusal {
            XCTAssertEqual(refusal, HelperRefusal(code: "foreign_session", message: "not Saqlume's"))
        }
        let payload = helper.received?["payload"] as? [String: Any]
        XCTAssertEqual(payload?["argv"] as? [String], ["ls"])
    }

    func testNoSocketIsNoHelper() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-\(UUID().uuidString.prefix(8)).sock")
        let line = UnixSocketHelperLine(socketURL: path)

        do {
            _ = try await line.ask("describe_caller", [:], patience: .seconds(2))
            XCTFail("nothing listens there")
        } catch let trouble as HelperLineError {
            XCTAssertEqual(trouble, .noHelper(path: path.path))
        }
    }

    func testAHelperThatSaysNothingTimesOut() async throws {
        let helper = try OneShotSocket { _ in [] }
        let line = UnixSocketHelperLine(socketURL: helper.url)

        do {
            _ = try await line.ask("describe_caller", [:], patience: .seconds(1))
            XCTFail("nothing was said")
        } catch let trouble as HelperLineError {
            XCTAssertEqual(trouble, .timedOut(.seconds(1)))
        }
    }
}

/// `saqlume-run-routine` (task 84) over a real Unix socket, called by its
/// name before task 393 as old scripts call it: one line said,
/// and the exit code a script reads.
final class RoutineRunCommandTests: XCTestCase {
    private func command(_ arguments: String...) throws -> RoutineRunCommand {
        try XCTUnwrap(RoutineRunCommand(arguments: ["/x/bin/saqlume-run-periodic"] + arguments))
    }

    private func run(
        _ command: RoutineRunCommand, _ socket: URL
    ) -> (code: Int32, lines: [(String, Bool)]) {
        var lines: [(String, Bool)] = []
        let code = command.run(directory: "/Users/owner/dev/app/src", socketURL: socket) { lines.append(($0, $1)) }
        return (code, lines)
    }

    func testOnlyItsNameIsTheCommand() {
        XCTAssertNil(RoutineRunCommand(arguments: ["/x/bin/saqlume-mcp"]))
        XCTAssertNil(RoutineRunCommand(arguments: []))
        XCTAssertNotNil(RoutineRunCommand(arguments: ["saqlume-run-routine", "84"]))
        XCTAssertNotNil(RoutineRunCommand(arguments: ["/x/bin/saqlume-run-periodic", "84"]), "its name before task 393")
        XCTAssertNil(RoutineRunCommand(arguments: ["saqlume-run-routines", "84"]))
    }

    func testARunBegunIsOneLineAndZero() throws {
        let helper = try OneShotSocket { request in
            let id = request["request_id"] as? String ?? ""
            return [#"{"protocol_version":1,"request_id":"\#(id)","type":"routine_run","payload":{}}"#]
        }

        let (code, lines) = run(try command("@models-full"), helper.url)

        XCTAssertEqual(code, 0)
        XCTAssertEqual(lines.map(\.0), ["saqlume-run-routine: a run of @models-full began"])
        XCTAssertEqual(lines.map(\.1), [false])
        XCTAssertEqual(helper.received?["type"] as? String, "routine_run")
        let payload = helper.received?["payload"] as? [String: Any]
        XCTAssertEqual(payload?["project"] as? String, "/Users/owner/dev/app/src")
        XCTAssertEqual(payload?["routine"] as? String, "models-full")
        XCTAssertNil(payload?["number"])
        XCTAssertTrue((helper.received?["request_id"] as? String)?.hasPrefix("saqlume-run-routine-") == true)
    }

    func testARunGoingOnIsFourAndAnyOtherRefusalOne() throws {
        for (code, exit) in [("tracker_routine_running", Int32(4)), ("tracker_routine_not_open", 1)] {
            let helper = try OneShotSocket { request in
                let id = request["request_id"] as? String ?? ""
                return [
                    #"{"protocol_version":1,"request_id":"\#(id)","type":"routine_run","error":{"code":"\#(code)","message":"No."}}"#,
                ]
            }

            let (got, lines) = run(try command("models-full"), helper.url)

            XCTAssertEqual(got, exit, code)
            XCTAssertEqual(lines.map(\.0), ["saqlume-run-routine: No. (\(code))"])
            XCTAssertEqual(lines.map(\.1), [true])
        }
    }

    func testNoHelperIsThree() throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("run-\(UUID().uuidString.prefix(8)).sock")

        let (code, lines) = run(try command("models-full"), path)

        XCTAssertEqual(code, 3)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].1)
        XCTAssertTrue(lines[0].0.hasPrefix("saqlume-run-routine: Saqlume did not answer"), lines[0].0)
    }

    /// Anything but one key (task 426): a number, as before it, too.
    func testAnythingButOneKeyIsTwoAndAsksNothing() throws {
        let path = URL(fileURLWithPath: "/nonexistent/helper.sock")
        for arguments in [[], ["x"], ["84"], ["#84"], ["Abc_1"], ["epic"], ["mail", "chat"]] {
            let command = try XCTUnwrap(RoutineRunCommand(arguments: ["saqlume-run-routine"] + arguments))
            let (code, lines) = run(command, path)
            XCTAssertEqual(code, 2, "\(arguments)")
            XCTAssertEqual(lines.map(\.0), ["usage: saqlume-run-routine <key of a routine>"])
        }
    }
}

/// A listening Unix socket that takes one connection, reads its one line and
/// writes the lines `reply` makes of it — then holds the connection open, the
/// way a helper that has no more to say does.
private final class OneShotSocket: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var request: [String: Any]?
    private let listener: Int32
    private var connection: Int32 = -1

    var received: [String: Any]? { lock.withLock { request } }

    init(reply: @escaping @Sendable ([String: Any]) -> [String]) throws {
        url = URL(fileURLWithPath: "/tmp/mcp-\(UUID().uuidString.prefix(8)).sock")
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = url.path
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            throw POSIXError(.EADDRINUSE)
        }
        let waiting = listener
        Thread.detachNewThread { [self] in
            let accepted = accept(waiting, nil, nil)
            guard accepted >= 0 else { return }
            lock.withLock { connection = accepted }
            var pending = Data()
            var byte: UInt8 = 0
            while read(accepted, &byte, 1) == 1, byte != UInt8(ascii: "\n") {
                pending.append(byte)
            }
            let request = (try? JSONSerialization.jsonObject(with: pending)) as? [String: Any] ?? [:]
            lock.withLock { self.request = request }
            for line in reply(request) {
                let frame = Data((line + "\n").utf8)
                _ = frame.withUnsafeBytes { write(accepted, $0.baseAddress!, frame.count) }
            }
        }
    }

    deinit {
        close(listener)
        let open = lock.withLock { connection }
        if open >= 0 { close(open) }
        unlink(url.path)
    }
}
