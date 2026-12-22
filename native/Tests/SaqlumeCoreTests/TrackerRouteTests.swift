import Foundation
import XCTest
@testable import SaqlumeCore

/// The window's three tracker routes and the revisions the snapshot carries,
/// end to end through a running daemon.
final class TrackerRouteTests: XCTestCase {
    override class func tearDown() {
        TrackerPreparedCopy.removeAll()
        super.tearDown()
    }

    func testListOfAProjectWithoutTracker() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)

        let answer = try await running.daemon.handle(
            try Self.list(project), context: Self.windowCaller
        )

        XCTAssertEqual(answer.type, "tracker")
        XCTAssertEqual(answer.payload["project"], .string(project))
        XCTAssertEqual(answer.payload["exists"], .bool(false))
        XCTAssertEqual(answer.payload["revision"], .number(0))
        XCTAssertEqual(answer.payload["items"], .array([]))
        XCTAssertEqual(answer.payload["aliases"], .object([:]))
        XCTAssertEqual(answer.payload["notes"], .null)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker"))
        await running.runtime.shutdown()
    }

    /// The tracker's own history: a git inside `.tracker` from its making,
    /// and every change after is a commit there with what it did.
    /// At the session's call on a gate, and after the owner's Continue
    /// there, the gate's acceptance is a way the session may suggest: the
    /// words accept it either way (task 231, Б1, and its first review,
    /// finding 9).
    func testGateSuggestionWhenCallIsStoppedAndAfterContinue() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await running.daemon.handle(try Self.agent(kind, payload), context: Self.sessionCaller)
        }
        func suggest(_ ways: [String]) async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(
                    .setSummary(overall: nil, now: nil, suggestions: ways), context: Self.sessionCaller)
            }
        }
        _ = try await agent(.takeTask, ["task": .number(1)])
        _ = try await agent(.setStage, ["task": .number(1), "stage": .string("requirements")])
        let handed = try await agent(.setTask, ["task": .number(1), "status": .string("review"), "reason": .string("Need the owner")])
        guard case let .string(accept)? = handed.payload["accept_word"],
              case let .string(goOn)? = handed.payload["continue_word"]
        else { return XCTFail("expected both phrases: \(handed.payload)") }
        let before = await suggest([accept, goOn])
        XCTAssertNil(before)
        let doc = TrackerFormat.parse(try Self.taskFile(project))
        try await Self.owner(project, running, [
            "kind": .string("stage_limit"), "number": .number(1), "stage": .string("requirements"),
            "since": .number(Double(doc.wait)), "action": .string("one_more"),
        ], delivered: nil)
        let after = await suggest([accept])
        XCTAssertNil(after)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: (project as NSString).lastPathComponent, timestamp: fixture.clock.now(),
            prompt: accept
        )), context: .unknown)
        let passed = try await agent(.setStage, ["task": .number(1), "stage": .string("design")])
        XCTAssertEqual(passed.payload["stage"], .string("design"))
        await running.runtime.shutdown()
    }

    /// At the session's call on the last stage, a gate, the owner's
    /// acceptance closes the task all the same: the session names its phrase
    /// beside the one of going on, and may suggest it (task 413).
    func testLastGateCallNamesTheAcceptance() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try """
            # Task
            ## Build {id: build}
            Build.
            ## Acceptance {id: acceptance, gate}
            Hand over.
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await running.daemon.handle(try Self.agent(kind, payload), context: Self.sessionCaller)
        }
        _ = try await agent(.takeTask, ["task": .number(1)])
        _ = try await agent(.setStage, ["task": .number(1), "stage": .string("build")])
        _ = try await agent(.setStage, [
            "task": .number(1), "stage": .string("acceptance"), "outcome": .string("Built."),
        ])
        let handed = try await agent(.setTask, [
            "task": .number(1), "status": .string("review"), "reason": .string("Past the rounds"),
        ])
        guard case let .string(accept)? = handed.payload["accept_word"],
              case let .string(goOn)? = handed.payload["continue_word"]
        else { return XCTFail("expected both phrases: \(handed.payload)") }
        let refused = await Self.failureCode {
            try await running.daemon.handle(
                .setSummary(overall: nil, now: nil, suggestions: [accept, goOn]), context: Self.sessionCaller)
        }
        XCTAssertNil(refused)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: (project as NSString).lastPathComponent, timestamp: fixture.clock.now(),
            prompt: accept
        )), context: .unknown)
        _ = try await agent(.setTask, ["task": .number(1), "status": .string("done")])
        let index = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertNil(try Self.items(index).first { $0["number"] == .number(1) }, "closed into the archive")
        await running.runtime.shutdown()
    }

    func testEveryChangeIsCommitted() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        let created = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        XCTAssertEqual(created.payload["git"], .string("ok"))
        XCTAssertNil(created.payload["history"])
        XCTAssertTrue(TrackerHistory.hasCommits(project + "/.tracker"))

        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("First")]),
            context: Self.windowCaller)
        // Committed before the answer.
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker"), ["Add task: First", "Start the tracker's history"])

        // The window's «keep history» is gone: the helper keeps it itself.
        XCTAssertThrowsError(
            try Self.change(project, ["kind": .string("keep_history")]))

        // A removed item is named in its commit: the history is where it is
        // found again.
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("remove"), "number": .number(1)]),
            context: Self.windowCaller)
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker").first, "Remove #1: First")
        await running.runtime.shutdown()
    }

    private static func subjects(git: String, in folder: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["log", "--format=%s"]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testCreateThenAddTaskAppearsInListAndSnapshot() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        await running.daemon.runSamplingCycle()

        let empty = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let created = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        XCTAssertEqual(created.type, "tracker")
        XCTAssertEqual(created.payload["exists"], .bool(true))
        XCTAssertGreaterThan(try Self.revision(created), try Self.revision(empty))

        let added = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_task"), "title": .string("Fix the login"),
                "body": .string("It forgets the email."),
            ]),
            context: Self.windowCaller
        )
        XCTAssertGreaterThan(try Self.revision(added), try Self.revision(created))
        let item = try XCTUnwrap(try Self.items(added).first)
        XCTAssertEqual(item["number"], .number(1))
        XCTAssertEqual(item["title"], .string("Fix the login"))
        XCTAssertEqual(item["status"], .string("open"))
        XCTAssertEqual(item["is_epic"], .bool(false))

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertEqual(try Self.items(listed), try Self.items(added))
        XCTAssertEqual(try Self.revision(listed), try Self.revision(added))

        let expected = [SnapshotTracker(project: project, revision: try Self.revision(added))]
        let published = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.trackers == expected
        }
        let seen = await running.daemon.shared.snapshot()?.trackers
        XCTAssertTrue(published, "\(String(describing: seen))")
        // A sampling cycle keeps them.
        await running.daemon.runSamplingCycle()
        let kept = await running.daemon.shared.snapshot()?.trackers
        XCTAssertEqual(kept, expected)
        await running.runtime.shutdown()
    }

    func testChangeFromASessionIsRefused() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)

        for caller in [Self.sessionCaller, RequestContext.unknown] {
            do {
                _ = try await running.daemon.handle(
                    try Self.change(project, ["kind": .string("create")]), context: caller
                )
                XCTFail("a change from \(caller) went")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "owner_only")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker"))
        await running.runtime.shutdown()
    }

    /// The window's reading routes make a desk with a watch: no one else
    /// asks them. A session reads by `describe_tracker`, which keeps nothing.
    func testWindowReadsFromASessionAreRefused() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        let task = try HelperRouteRequest.decode(
            kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]
        )

        for caller in [Self.sessionCaller, RequestContext.unknown] {
            for request in [try Self.list(project), task] {
                do {
                    _ = try await running.daemon.handle(request, context: caller)
                    XCTFail("\(request) from \(caller) went")
                } catch let failure as any HelperRouteFailure {
                    XCTAssertEqual(failure.routeFailureCode, "owner_only")
                }
            }
        }
        let desks = await running.daemon.trackerState.desks
        XCTAssertTrue(desks.isEmpty, "\(desks.keys)")
        await running.runtime.shutdown()
    }

    func testWorktreePathMeansTheMainCopy() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        let worktree = project + "/.claude/worktrees/w"
        let own = project + "/.git/worktrees/w"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)

        let created = try await running.daemon.handle(
            try Self.change(worktree, ["kind": .string("create")]), context: Self.windowCaller
        )

        XCTAssertEqual(created.payload["project"], .string(project))
        XCTAssertTrue(FileManager.default.fileExists(atPath: project + "/.tracker/notes.md"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: worktree + "/.tracker"))
        let listed = try await running.daemon.handle(try Self.list(project + "/"), context: Self.windowCaller)
        XCTAssertEqual(listed.payload["project"], .string(project))
        XCTAssertEqual(listed.payload["exists"], .bool(true))
        await running.runtime.shutdown()
    }

    func testOutsideEditBumpsRevision() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        let added = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the login")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()
        let before = try Self.revision(added)
        let folder = try XCTUnwrap(try Self.items(added).first?["folder"]?.text)
        let file = project + "/.tracker/" + folder + "/task.md"

        let text = try String(contentsOfFile: file, encoding: .utf8)
        try text.replacingOccurrences(of: "title: Fix the login", with: "title: Fix the login page")
            .write(toFile: file, atomically: true, encoding: .utf8)

        // Not the first new revision: the scan may come between the file
        // Foundation writes first (`task.md.sb-…`) and its rename, and the
        // folder's names changed then, its title not yet.
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        // The watch's event or, when macOS lost it, its look two seconds on;
        // under load either comes late (task 211).
        let moved = await DaemonFixture.poll(timeout: 60) {
            let revision = await running.daemon.shared.snapshot()?.trackers.first?.revision ?? 0
            let title = await desk.index().items.first?.title
            return revision > before && title == "Fix the login page"
        }
        XCTAssertTrue(moved, "no new revision with the new title in the snapshot within a minute")
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertEqual(try Self.items(listed).first?["title"], .string("Fix the login page"))
        await running.runtime.shutdown()
        let watches = await running.daemon.trackerState.watches
        XCTAssertTrue(watches.isEmpty, "a watch outlived the helper")
    }

    /// The hourly sweep runs on the helper's clock: a link left by a rename
    /// goes a day after its task closed.
    func testTheSweepRemovesTheLinksOfATaskClosedADayAgo() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        // A closed task goes into the archive with its links; what stays
        // closed in its place is an epic closed outside while a task of it
        // is open.
        for change: [String: JSONValue] in [
            ["kind": .string("create")],
            ["kind": .string("add_epic"), "title": .string("Payments")],
            ["kind": .string("add_task"), "title": .string("Refunds"), "epic": .number(1)],
            ["kind": .string("rename_folder"), "number": .number(1), "slug": .string("pay")],
        ] {
            _ = try await running.daemon.handle(try Self.change(project, change), context: Self.windowCaller)
        }
        let closed = TrackerDesk.stamp(fixture.clock.now(), zone: .current)
        try Data("---\ntitle: Payments\nclosed: \(closed)\n---\n".utf8)
            .write(to: URL(fileURLWithPath: project + "/.tracker/1-pay/epic.md"))
        let link = project + "/.tracker/1-payments"
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link))

        await running.daemon.sweepTrackerAliases()
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link), "swept too early")
        fixture.clock.advance(by: TrackerDesk.aliasLifetime + 60)
        await running.daemon.sweepTrackerAliases()

        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link))
        XCTAssertTrue(FileManager.default.fileExists(atPath: project + "/.tracker/1-pay/epic.md"))
        await running.runtime.shutdown()
    }

    func testTaskAnswersEntriesAndFiles() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        let picture = fixture.root.appendingPathComponent("paste.png").path
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: picture))
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_task"), "title": .string("Fix the login"),
                "body": .string("It forgets the email."),
            ]),
            context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("comment"), "number": .number(1), "text": .string("Still there."),
                "images": .array([.string(picture)]),
            ]),
            context: Self.windowCaller
        )

        // Links are not files of the folder, not even one to a file: the
        // window would read outside the folder through it.
        let secret = fixture.root.appendingPathComponent("secret.txt").path
        try "outside".write(toFile: secret, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: project + "/.tracker/1-fix-the-login/notes.txt", withDestinationPath: secret
        )
        // Nor is the file an atomic write puts beside one before its rename.
        try "x".write(
            toFile: project + "/.tracker/1-fix-the-login/img-1.png.sb-dbecb6a4-02CwLa", atomically: false,
            encoding: .utf8)

        let answer = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]
            ),
            context: Self.windowCaller
        )

        XCTAssertEqual(answer.type, "tracker_task")
        guard case let .object(item)? = answer.payload["item"] else {
            return XCTFail("no item: \(answer.payload)")
        }
        XCTAssertEqual(item["number"], .number(1))
        XCTAssertEqual(answer.payload["folder"], .string(project + "/.tracker/1-fix-the-login"))
        // As `TrackerFormat` reads the file: lines and their ends as written.
        XCTAssertEqual(answer.payload["body"], .string("It forgets the email.\n"))
        guard case let .array(entries)? = answer.payload["entries"] else {
            return XCTFail("no entries: \(answer.payload)")
        }
        let authors = entries.compactMap { entry -> String? in
            guard case let .object(fields) = entry else { return nil }
            return fields["author"]?.text
        }
        XCTAssertEqual(authors, ["note", "owner"])
        guard case let .object(last)? = entries.last else { return XCTFail("no last entry") }
        XCTAssertEqual(last["text"], .string("Still there.\n\n![](img-1.png)\n"))
        XCTAssertNotNil(last["at"]?.text)
        XCTAssertEqual(answer.payload["files"], .array([.string("img-1.png")]))

        let missing = await Self.failureCode {
            try await running.daemon.handle(
                try HelperRouteRequest.decode(
                    kind: .trackerTask, payload: ["project": .string(project), "number": .number(9)]
                ),
                context: Self.windowCaller
            )
        }
        XCTAssertEqual(missing, "tracker_no_such_item")
        await running.runtime.shutdown()
    }

    func testRefusalCodesReachTheWire() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        let router = RequestRouter(runtimeHandler: running.daemon)
        let window = Self.windowCaller

        func ask(_ type: String, _ payload: [String: JSONValue]) async -> ResponseEnvelope {
            await router.handle(
                RequestEnvelope(requestID: "req-1", type: type, payload: payload), context: window
            )
        }
        func change(_ fields: [String: JSONValue]) async -> ResponseEnvelope {
            await ask("tracker_change", ["project": .string(project), "change": .object(fields)])
        }

        let missing = await change(["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        XCTAssertEqual(missing.error?.code, "tracker_missing")
        let created = await change(["kind": .string("create")])
        XCTAssertNil(created.error)
        let added = await change(["kind": .string("add_task"), "title": .string("Fix the login")])
        XCTAssertNil(added.error)
        let file = project + "/.tracker/1-fix-the-login/task.md"
        try "no header here\n".write(toFile: file, atomically: true, encoding: .utf8)

        let broken = await change([
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
        ])
        XCTAssertEqual(broken.error?.code, "tracker_header_broken")
        // The journal names the case, not only the type.
        XCTAssertEqual(
            LiveHelperDaemon.diagnosticReason(for: TrackerRefusal.headerBroken(1)), "tracker_header_broken"
        )
        XCTAssertEqual(LiveHelperDaemon.diagnosticReason(for: TrackerRouteRefusal.ownerOnly), "owner_only")
        XCTAssertTrue(broken.error?.message.contains("comments still go through") == true)
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "no header here\n")

        try FileManager.default.createDirectory(
            atPath: project + "/.tracker/1-twin", withIntermediateDirectories: false
        )
        try "---\ntitle: Twin\nstatus: open\n---\n".write(
            toFile: project + "/.tracker/1-twin/task.md", atomically: true, encoding: .utf8
        )
        let duplicate = await change(["kind": .string("edit"), "number": .number(1), "title": .string("One")])
        XCTAssertEqual(duplicate.error?.code, "tracker_duplicate")

        let unknownKind = await change(["kind": .string("explode")])
        XCTAssertEqual(unknownKind.error?.code, "invalid_request")
        let unknownField = await change(["kind": .string("create"), "force": .bool(true)])
        XCTAssertEqual(unknownField.error?.code, "invalid_request")
        let badStatus = await change(["kind": .string("set_status"), "number": .number(1), "status": .string("late")])
        XCTAssertEqual(badStatus.error?.code, "invalid_request")
        // delete_file takes its two keys and no other (codex review
        // 2026-11-30, finding 15).
        for spoilt: [String: JSONValue] in [
            ["kind": .string("delete_file"), "number": .number(1), "name": .string("a.md"), "spare": .bool(true)],
            ["kind": .string("delete_file"), "number": .number(1)],
            ["kind": .string("delete_file"), "name": .string("a.md")],
            ["kind": .string("delete_file"), "number": .number(1), "name": .number(2)],
            ["kind": .string("delete_file"), "number": .number(1), "name": .string("a\nb.md")],
            // 2^63 is above `Int.max`, though `Double(Int.max)` rounds to it.
            ["kind": .string("delete_file"), "number": .number(9_223_372_036_854_775_808), "name": .string("a.md")],
        ] {
            let refused = await change(spoilt)
            XCTAssertEqual(refused.error?.code, "invalid_request", "\(spoilt)")
        }
        let relative = await ask("tracker_list", ["project": .string("dev/app")])
        XCTAssertEqual(relative.error?.code, "invalid_request")
        // Outside git a folder keeps its own tracker; the home folder and
        // the root of the disk keep none.
        let outside = await ask("tracker_list", ["project": .string(fixture.root.path)])
        XCTAssertNil(outside.error)
        XCTAssertEqual(outside.payload?["exists"], .bool(false))
        let home = await ask(
            "tracker_list",
            ["project": .string(FileManager.default.homeDirectoryForCurrentUser.path)])
        XCTAssertEqual(home.error?.code, "invalid_request")
        let root = await ask("tracker_list", ["project": .string("/")])
        XCTAssertEqual(root.error?.code, "invalid_request")
        let fromSession = await router.handle(
            RequestEnvelope(
                requestID: "req-2", type: "tracker_change",
                payload: ["project": .string(project), "change": .object(["kind": .string("create")])]
            ),
            context: Self.sessionCaller
        )
        XCTAssertEqual(fromSession.error?.code, "owner_only")
        await running.runtime.shutdown()

        // The six refusals of the stages, from a session's routes and the
        // window's.
        let staged = try Self.projectPath()
        defer { Self.removeProject(staged) }
        let (stagedFixture, stagedRunning) = try await Self.start(agentCwd: staged)
        defer { stagedFixture.remove() }
        try await Self.trackerWithATask(staged, stagedRunning)
        await stagedRunning.daemon.runSamplingCycle()
        let stagedRouter = RequestRouter(runtimeHandler: stagedRunning.daemon)
        func session(_ type: String, _ payload: [String: JSONValue]) async -> ResponseEnvelope {
            await stagedRouter.handle(
                RequestEnvelope(requestID: "req-3", type: type, payload: payload), context: Self.sessionCaller)
        }
        func owner(_ fields: [String: JSONValue]) async -> ResponseEnvelope {
            await stagedRouter.handle(
                RequestEnvelope(
                    requestID: "req-4", type: "tracker_change",
                    payload: ["project": .string(staged), "change": .object(fields)]),
                context: window)
        }
        let skip: JSONValue = .string("A one-line fix.")

        let free = await session("set_stage", ["task": .number(1), "stage": .string("build"), "skip": skip])
        XCTAssertEqual(free.error?.code, "tracker_not_held")
        let took = await session("take_task", ["task": .number(1)])
        XCTAssertNil(took.error)
        let early = await session("set_task", ["task": .number(1), "status": .string("review")])
        XCTAssertEqual(early.error?.code, "tracker_gate")
        let unknown = await session("set_stage", ["task": .number(1), "stage": .string("nope")])
        XCTAssertEqual(unknown.error?.code, "tracker_no_such_stage")
        let leap = await session("set_stage", ["task": .number(1), "stage": .string("verify")])
        XCTAssertEqual(leap.error?.code, "tracker_stage_skip")
        // In interactive a reason passes no gate (task 116).
        let overGates = await session("set_stage", ["task": .number(1), "stage": .string("build"), "skip": skip])
        XCTAssertEqual(overGates.error?.code, "tracker_gate_skip")
        let moved = await session("set_stage", ["task": .number(1), "stage": .string("requirements")])
        XCTAssertNil(moved.error)
        XCTAssertEqual(moved.type, "tracker_stage")
        let notLast = await session("set_task", ["task": .number(1), "status": .string("done")])
        XCTAssertEqual(notLast.error?.code, "tracker_stage_not_last")
        // The owner's words pass a gate through the route by their form,
        // whatever a session quotes (task 170, after the codex review of
        // task 65, finding 6); the handing over names the word.
        let waits = await session("set_task", ["task": .number(1), "status": .string("review")])
        XCTAssertNil(waits.error)
        XCTAssertNotNil(waits.payload?["accept_word"])
        let said = await owner([
            "kind": .string("comment"), "number": .number(1), "text": .string("Требования годятся"),
        ])
        XCTAssertNil(said.error)
        let quoting = await session("set_stage", [
            "task": .number(1), "stage": .string("design"), "quote": .string("требования годятся"),
        ])
        XCTAssertEqual(quoting.error?.code, "tracker_no_accept")
        let accepts = await owner([
            "kind": .string("comment"), "number": .number(1), "text": .string("Требования годятся, accept requirements"),
        ])
        XCTAssertNil(accepts.error)
        let passed = await session("set_stage", ["task": .number(1), "stage": .string("design")])
        XCTAssertNil(passed.error)
        XCTAssertEqual(passed.payload?["status"], .string("working"))
        // The session's call stops the task: the answer names the word of
        // going on (the codex review of task 170), and at a gate, the
        // design here, the word of accepting too, which answers the call as
        // well (task 231).
        let called = await session("set_task", [
            "task": .number(1), "status": .string("review"), "reason": .string("нужен ответ"),
        ])
        XCTAssertNil(called.error)
        XCTAssertNotNil(called.payload?["accept_word"])
        XCTAssertNotNil(called.payload?["continue_word"])
        let epic = await owner(["kind": .string("add_epic"), "title": .string("Payments")])
        XCTAssertNil(epic.error)
        // The window asked about task 1 on review in the epic; it has none.
        let stale = await owner([
            "kind": .string("set_status"), "number": .number(2), "status": .string("done"),
            "seen": .array([.number(1)]),
        ])
        XCTAssertEqual(stale.error?.code, "tracker_stage_stale")
        await stagedRunning.runtime.shutdown()
    }

    /// The first question about a project sweeps at once: a helper restarted
    /// more often than hourly still clears the links of a task closed long ago.
    func testTheFirstQuestionSweepsTheLinksOfATaskClosedLongAgo() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        // Written two days before the helper's now, by a desk of its own.
        let past = fixture.clock.now().addingTimeInterval(-2 * TrackerDesk.aliasLifetime)
        let earlier = TrackerDesk(project: project, clock: { past }, zone: .current)
        // An epic closed outside while a task of it is open stays in its
        // place: a closed task would go into the archive with its links.
        for change: TrackerChange in [
            .create,
            .addEpic(title: "Payments", after: nil),
            .addTask(epic: 1, title: "Refunds", body: nil, after: nil),
            .renameFolder(number: 1, slug: "pay"),
        ] {
            _ = try await earlier.apply(change)
        }
        try Data("---\ntitle: Payments\nclosed: \(TrackerDesk.stamp(past, zone: .current))\n---\n".utf8)
            .write(to: URL(fileURLWithPath: project + "/.tracker/1-pay/epic.md"))
        await earlier.rescan()
        let link = project + "/.tracker/1-payments"
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link))

        _ = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)

        let swept = await DaemonFixture.poll {
            (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == nil
        }
        XCTAssertTrue(swept, "the link of an epic closed two days ago is still there")
        XCTAssertTrue(FileManager.default.fileExists(atPath: project + "/.tracker/1-pay/epic.md"))
        await running.runtime.shutdown()
    }

    /// Every `kind` of `tracker_change` has its line in the fixture, read into
    /// the change it names.
    func testEveryChangeKindHasAFixtureLine() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/requests/tracker_change.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        var changes: [TrackerChange] = []
        var undelivered: [Int] = []
        var typed: [Int: LeaseHolder] = [:]
        for line in lines {
            let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
            // The window sends it until it learns that the helper keeps
            // the history itself; the helper refuses it.
            if case let .object(change)? = request.payload["change"], change["kind"] == .string("keep_history") {
                XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerChange, payload: request.payload))
                continue
            }
            guard case let .trackerChange(project, change, delivered, typing, _) =
                try HelperRouteRequest.decode(kind: .trackerChange, payload: request.payload)
            else { return XCTFail("not a change: \(line)") }
            XCTAssertEqual(project, "/Users/owner/dev/app")
            if !delivered { undelivered.append(changes.count) }
            if let typing { typed[changes.count] = typing }
            changes.append(change)
        }
        // The two lines that say `delivered: false`; the rest say nothing.
        XCTAssertEqual(undelivered, [changes.count - 30, changes.count - 27])
        // The last names the session the window types into.
        XCTAssertEqual(typed, [
            changes.count - 1: .session(vendor: .claude, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
        ])
        XCTAssertEqual(changes, [
            .create,
            .addRoutine(
                key: "mail", title: "Почта", body: "Проверить почту.",
                settings: RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 600)),
            .routine(key: .of("mail"), change: .settings(RoutineSettings(
                rule: "at 03:00 daily", zone: "Asia/Yekaterinburg", runner: .agent, agent: "claude",
                login: "/Users/owner/.claude-work", model: "opus"))),
            .routine(key: .of("mail"), change: .nextOnce(
                RoutineFormat.moment("2026-12-14T09:00:00+05:00")!, reason: "after the release")),
            .routine(key: .of("mail"), change: .pause),
            .routine(key: .of("mail"), change: .resume(next: nil)),
            .routine(key: .of("mail"), change: .close(.done)),
            .routine(key: .of("mail"), change: .onceAt(rule: "once 2026-12-20 09:00", zone: "Asia/Yekaterinburg")),
            // A routine's feed and files, by its key (task 426).
            .routineFeed(key: .of("mail"), change: .comment(number: 0, text: "Twice a day is enough.", images: [])),
            .routineFeed(key: .of("mail"), change: .edit(number: 0, title: "Mail", body: "Check the mail.")),
            .routineFeed(
                key: .of("mail"), change: .deleteEntry(number: 0, entry: 2, at: "2026-11-20 12:30", author: "owner")),
            .routineFeed(key: .of("mail"), change: .deleteFile(number: 0, name: "plan.md")),
            .routineFeed(
                key: .of("mail"),
                change: .editEntry(
                    number: 0, entry: 2, at: "2026-11-20 12:30", author: "owner", text: "Fixed the typo.", keep: [],
                    images: [], files: [])),
            .removeRoutine(key: .of("mail")),
            .reopenRoutine(key: .of("mail")),
            .forgetRoutine(key: .of("mail")),
            .addTask(epic: 3, title: "Fix the login form", body: "It forgets the email.", after: 12),
            .addEpic(title: "Payments", body: "Cards and refunds.", after: 3),
            .addTask(
                epic: nil, title: "Fix the login form", body: nil, after: nil, slug: "login-form",
                tags: ["auth", "ios"]),
            .addEpic(title: "Payments", after: nil, slug: "cards"),
            .edit(number: 14, title: "Fix the login form on iOS", body: "It forgets the email on iOS."),
            .setStatus(number: 14, status: .review),
            .comment(
                number: 14, text: "Still there after the update.",
                images: ["/private/var/folders/xy/T/saqlume-paste-1.png"],
                files: ["/Users/owner/Desktop/notes.md"]
            ),
            .place(number: 14, epic: nil, after: 2),
            .renameFolder(number: 14, slug: "login-form"),
            .importTodo(
                epics: [TrackerImportEpic(title: "Payments", tasks: [
                    TrackerImportTask(title: "Refunds", body: "From the bank's side."),
                    TrackerImportTask(title: "Receipts", body: nil),
                ])],
                tasks: [TrackerImportTask(title: "Update the README", body: nil)]
            ),
            .deleteEntry(number: 14, entry: 2, at: "2026-11-20 12:30", author: "owner"),
            .deleteFile(number: 14, name: "plan.md"),
            .reply(
                number: 14, text: "Yes, that one.", images: [], entry: 1, at: "2026-11-20 12:30",
                author: "session app"),
            .editEntry(
                number: 14, entry: 2, at: "2026-11-20 12:30", author: "owner",
                text: "Fixed the typo.", keep: ["img-1.png"],
                images: ["/Users/owner/Desktop/shot.png"], files: ["/Users/owner/Desktop/log.txt"]),
            .remove(number: 14, withTasks: false),
            .remove(number: 3, withTasks: true),
            .setTags(number: 14, tags: ["ui", "login"]),
            .setType(number: 14, type: .bug),
            .setStatus(number: 14, status: .deferred),
            .addTask(
                epic: 3, title: "Tidy the parser", body: nil, after: nil, tags: ["parser"], type: .debt,
                deferred: true),
            .reopen(number: 12),
            .forget(number: 8, withTasks: true),
            .setMode(number: 3, mode: .auto),
            .letGo(epic: 3),
            .releaseHolder(holder: "claude 4b1f9a2c-0000"),
            .comment(number: 3, text: "Start with the refunds.", images: []),
            .acceptStage(number: 14, stage: "design", since: 3, workflow: nil),
            .returnToStage(number: 14, stage: "requirements", text: "Ask the owner first.", workflow: nil),
            .setStatus(number: 3, status: .done, seen: [14, 15]),
            .newRelease(title: "Hotfix 0.5.1"),
            .moveToRelease(number: 14, release: .number(5)),
            .moveToRelease(number: 14, release: .next),
            .moveToRelease(number: 14, release: .none),
            // Beside its releases, and out of one of them (task 420).
            .moveToRelease(number: 14, release: .number(7), add: true),
            .moveToRelease(number: 14, release: .next, from: 5),
            .moveToRelease(number: 14, release: .none, from: 5),
            .setFoundIn(number: 14, release: 5),
            .setFoundIn(number: 14, release: nil),
            .acceptStage(number: 5, stage: "acceptance", since: 2, composition: [12, 15], workflow: nil),
            .retitleRelease(number: 5, title: "0.6.0"),
            .setWaits(number: 11, waits: [10]),
            .lookedAt(number: 11),
            // The owner's press under an offer (task 167).
            .decideOffer(number: 167, offer: 1, decision: .task),
            .decideOffer(number: 167, offer: 2, decision: .fix),
            .decideOffer(number: 167, offer: 3, decision: .drop),
            // A session's edit of a periodic task decided (task 334).
            .decideEdit(key: .of("mail"), edit: 2, decision: .accept, base: "9f2c41d07ab3e5c6"),
            .decideEdit(
                key: .of("mail"), edit: 3, decision: .accept, base: "9f2c41d07ab3e5c6", scriptPrint: "5d0e8a1fc3b7"),
            .decideEdit(key: .of("mail"), edit: 4, decision: .reject, base: "9f2c41d07ab3e5c6"),
            // Their answer to a question, and the stage they let pass with
            // an acceptance (task 267).
            .answerQuestion(number: 267, offer: 2, answer: .option(1)),
            .answerQuestion(number: 267, offer: 3, answer: .words("Tabs, but the acceptance last.")),
            .acceptStage(number: 14, stage: "design", since: 3, workflow: nil, skip: "plan"),
            .comment(number: 14, text: "Refunds first.", images: []),
        ])
    }

    /// answer_question takes an option or words, never both or neither.
    func testAnAnswerIsAnOptionOrWords() throws {
        func answer(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
            try Self.change("/Users/owner/dev/app", fields.merging([
                "kind": .string("answer_question"), "number": .number(267), "offer": .number(1),
            ]) { $1 })
        }
        XCTAssertNoThrow(try answer(["option": .number(1)]))
        XCTAssertNoThrow(try answer(["text": .string(" yes "), "option": .null]))
        for bad: [String: JSONValue] in [
            [:], ["option": .number(1), "text": .string("yes")], ["option": .number(0)], ["text": .string(" \n")],
        ] {
            XCTAssertThrowsError(try answer(bad), "\(bad)")
        }
    }

    /// decide_offer takes a decision of three and no other key: the task
    /// and the project the helper names itself (task 167).
    func testADecisionIsStrictlyRead() throws {
        func decide(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
            try Self.change("/Users/owner/dev/app", fields.merging(["kind": .string("decide_offer")]) { $1 })
        }
        let good: [String: JSONValue] = ["number": .number(167), "offer": .number(1), "decision": .string("task")]
        guard case let .trackerChange(_, change, delivered, _, _) = try decide(good) else { return XCTFail() }
        XCTAssertEqual(change, .decideOffer(number: 167, offer: 1, decision: .task))
        XCTAssertTrue(delivered)
        guard case let .trackerChange(_, _, undelivered, _, _) =
            try decide(good.merging(["delivered": .bool(false)]) { $1 })
        else { return XCTFail() }
        XCTAssertFalse(undelivered)
        for bad in [
            good.merging(["decision": .string("open")]) { $1 },
            good.merging(["decision": .string("later")]) { $1 },
            good.merging(["offer": .number(0)]) { $1 },
            good.merging(["task": .number(3)]) { $1 },
            good.merging(["project": .string("/Users/owner/dev/lib")]) { $1 },
            good.filter { $0.key != "offer" },
            good.filter { $0.key != "decision" },
        ] {
            XCTAssertThrowsError(try decide(bad), "\(bad)")
        }
    }

    /// The owner's answer to a stop at a stage's limit (task 72).
    func testAStageLimitPressIsRead() throws {
        func press(_ change: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(
                kind: .trackerChange, payload: ["project": .string("/Users/owner/dev/app"), "change": .object(change)])
        }
        let good: [String: JSONValue] = [
            "kind": .string("stage_limit"), "number": .number(3), "stage": .string("review"),
            "since": .number(2), "action": .string("one_more"),
        ]
        guard case let .trackerChange(_, change, _, _, _) = try press(good) else { return XCTFail("not a change") }
        XCTAssertEqual(change, .stageLimit(number: 3, stage: "review", since: 2, action: .oneMore))
        var bad = good
        bad["action"] = .string("later")
        XCTAssertThrowsError(try press(bad))
        bad = good
        bad["extra"] = .number(1)
        XCTAssertThrowsError(try press(bad))
        bad = good
        bad["since"] = nil
        XCTAssertThrowsError(try press(bad))
    }

    /// reason goes with review of a task alone (task 72).
    func testAReasonIsStrictlyRead() throws {
        func task(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .setTask, payload: payload)
        }
        XCTAssertEqual(
            try task(["task": .number(2), "status": .string("review"), "reason": .string("stuck")]),
            .setTask(.task(2), status: .review, reason: "stuck"))
        XCTAssertThrowsError(try task(["task": .number(2), "status": .string("working"), "reason": .string("x")]))
        XCTAssertThrowsError(try task(["epic": .number(2), "status": .string("review"), "reason": .string("x")]))
        XCTAssertThrowsError(
            try task([
                "task": .number(2), "status": .string("review"),
                "reason": .string(String(repeating: "x", count: 501)),
            ]))
    }

    /// recommend and recommend_reason go together with review: the session's
    /// advice to accept (task 267). A skip it asks with ask_owner, the
    /// judge's verdict with it (the judge on tasks 266 and 267).
    func testAnAdviceIsStrictlyRead() throws {
        func task(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .setTask, payload: payload)
        }
        XCTAssertEqual(
            try task([
                "task": .number(2), "status": .string("review"), "recommend": .string("accept"),
                "recommend_reason": .string("as\nwritten"),
            ]),
            .setTask(.task(2), status: .review, advice: TrackerStageAdvice(choice: .accept, reason: "as written")))
        XCTAssertEqual(
            try task([
                "release": .number(2), "status": .string("review"), "recommend": .string("accept"),
                "recommend_reason": .string("all done"),
            ]),
            .setTask(.release(2), status: .review, advice: TrackerStageAdvice(choice: .accept, reason: "all done")))
        for bad: [String: JSONValue] in [
            ["task": .number(2), "status": .string("review"), "recommend": .string("accept")],
            ["task": .number(2), "status": .string("review"), "recommend_reason": .string("x")],
            ["task": .number(2), "status": .string("working"), "recommend": .string("accept"),
             "recommend_reason": .string("x")],
            ["task": .number(2), "status": .string("review"), "recommend": .string("skip"),
             "recommend_reason": .string("x")],
            ["task": .number(2), "status": .string("review"), "recommend": .string("accept"),
             "recommend_reason": .string(String(repeating: "x", count: HelperRouteRequest.longestOfferLine + 1))],
        ] {
            XCTAssertThrowsError(try task(bad), "\(bad)")
        }
    }

    /// waits goes with waiting, waiting with waits, on a task alone (task
    /// 135); set_waits and looked_at take no other key.
    func testAWaitIsStrictlyRead() throws {
        func task(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .setTask, payload: payload)
        }
        XCTAssertNoThrow(try task(["task": .number(2), "status": .string("waiting"), "waits": .array([.number(1)])]))
        XCTAssertThrowsError(try task(["task": .number(2), "status": .string("waiting")]))
        XCTAssertThrowsError(try task(["task": .number(2), "status": .string("open"), "waits": .array([.number(1)])]))
        XCTAssertThrowsError(try task(["epic": .number(2), "status": .string("waiting"), "waits": .array([.number(1)])]))
        XCTAssertThrowsError(try task(["task": .number(2), "status": .string("waiting"), "waits": .string("1")]))
        XCTAssertThrowsError(try task([
            "task": .number(2), "status": .string("waiting"), "waits": .array((1...101).map { .number(Double($0)) }),
        ]))
        let project = "/Users/owner/dev/app"
        XCTAssertThrowsError(try Self.change(project, ["kind": .string("set_waits"), "number": .number(1)]))
        XCTAssertThrowsError(try Self.change(project, [
            "kind": .string("looked_at"), "number": .number(1), "waits": .array([]),
        ]))
    }

    /// A comment takes 64 pictures, as the window counts them: 17 were
    /// refused as a payload not read (the owner's word of 2026-11-20:
    /// «подними до 64 и пусть окно само говорит про предел»).
    func testACommentTakesSixtyFourPictures() throws {
        func comment(_ count: Int) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .trackerChange, payload: [
                "project": .string("/Users/owner/dev/app"),
                "change": .object([
                    "kind": .string("comment"),
                    "number": .number(14),
                    "text": .string(""),
                    "images": .array((0..<count).map { .string("/tmp/saqlume-paste-\($0).png") }),
                ]),
            ])
        }
        guard case let .trackerChange(_, .comment(_, _, images, _, _), _, _, _) = try comment(64) else {
            return XCTFail("not a comment")
        }
        XCTAssertEqual(images.count, 64)
        XCTAssertThrowsError(try comment(65))
    }

    /// Files of a comment come by their whole paths, as pictures do, 64 at
    /// most; an edit takes them only with words to put them after.
    func testCommentFilesAreWholePathsAndAnEditTakesThemWithWords() throws {
        func change(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .trackerChange, payload: [
                "project": .string("/Users/owner/dev/app"), "change": .object(fields),
            ])
        }
        let comment: [String: JSONValue] = [
            "kind": .string("comment"), "number": .number(14), "text": .string(""),
        ]
        guard
            case let .trackerChange(_, .comment(_, _, _, files, _), _, _, _) = try change(
                comment.merging(["files": .array([.string("/Users/owner/notes.md")])]) { $1 })
        else { return XCTFail("not a comment") }
        XCTAssertEqual(files, ["/Users/owner/notes.md"])
        XCTAssertThrowsError(
            try change(comment.merging(["files": .array([.string("notes.md")])]) { $1 }))
        XCTAssertThrowsError(
            try change(
                comment.merging([
                    "files": .array((0..<65).map { .string("/tmp/f-\($0).txt") })
                ]) { $1 }))

        let edit: [String: JSONValue] = [
            "kind": .string("edit_entry"), "number": .number(14), "entry": .number(1),
            "at": .string("2026-11-20 12:30"), "author": .string("owner"),
            "files": .array([.string("/Users/owner/notes.md")]),
        ]
        XCTAssertThrowsError(try change(edit))
        guard
            case let .trackerChange(_, .editEntry(_, _, _, _, text, _, _, files), _, _, _) = try change(
                edit.merging(["text": .string("Now")]) { $1 })
        else { return XCTFail("not an edit") }
        XCTAssertEqual(text, "Now")
        XCTAssertEqual(files, ["/Users/owner/notes.md"])
    }

    // MARK: - describe_tracker

    func testDescribeTrackerFromASessionInAWorktree() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let worktree = project + "/.claude/worktrees/w"
        let (fixture, running) = try await Self.start(agentCwd: worktree)
        defer { fixture.remove() }
        let own = project + "/.git/worktrees/w"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Payments")]),
            context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_task"), "epic": .number(1), "title": .string("Refunds"),
                "body": .string("From the bank."),
            ]),
            context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the login")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()

        let overview = try await running.daemon.handle(
            try Self.describe([:]), context: Self.sessionCaller
        )

        XCTAssertEqual(overview.type, "tracker_overview")
        XCTAssertEqual(overview.payload["exists"], .bool(true))
        XCTAssertEqual(overview.payload["project"], .string(project))
        XCTAssertEqual(overview.payload["notes"], .string(project + "/.tracker/notes.md"))
        guard case let .array(items)? = overview.payload["items"] else {
            return XCTFail("no items: \(overview.payload)")
        }
        XCTAssertEqual(
            items.compactMap { item -> String? in
                guard case let .object(fields) = item, case let .number(number)? = fields["number"],
                      case let .string(title)? = fields["title"] else { return nil }
                return "\(Int(number)) \(title)"
            },
            ["1 Payments", "2 Refunds", "3 Fix the login"]
        )
        guard case let .object(second) = items[1] else { return XCTFail("not an object") }
        XCTAssertEqual(second["epic"], .number(1))
        XCTAssertEqual(second["is_epic"], .bool(false))
        XCTAssertEqual(second["status"], .string("open"))
        XCTAssertEqual(second["closed"], .null)

        let epic = try await running.daemon.handle(
            try Self.describe(["epic": .number(1)]), context: Self.sessionCaller
        )
        XCTAssertEqual(epic.type, "tracker_epic")
        guard case let .array(tasks)? = epic.payload["tasks"] else {
            return XCTFail("no tasks: \(epic.payload)")
        }
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(epic.payload["notes"], .string(project + "/.tracker/notes.md"))
        // How a lead works the MCP server adds, not the helper (task 56).
        XCTAssertNil(epic.payload["lead"])
        let asTask = try await running.daemon.handle(
            try Self.describe(["task": .number(2)]), context: Self.sessionCaller
        )
        XCTAssertEqual(asTask.payload["notes"], .string(project + "/.tracker/notes.md"))
        do {
            _ = try await running.daemon.handle(
                try Self.describe(["task": .number(1)]), context: Self.sessionCaller
            )
            XCTFail("an epic was read as a task")
        } catch let failure as any HelperRouteFailure {
            XCTAssertTrue(failure.routeFailureMessage.contains("epic"), failure.routeFailureMessage)
            XCTAssertTrue(failure.routeFailureMessage.contains("`epic`"), failure.routeFailureMessage)
        }
        // The epic's own feed: the note that made it, not its task's.
        guard case let .array(entries)? = epic.payload["entries"] else {
            return XCTFail("no entries: \(epic.payload)")
        }
        XCTAssertEqual(entries.count, 1)

        for (arguments, code) in [
            (["epic": JSONValue.number(2)], "tracker_not_an_epic"),
            (["epic": .number(9)], "tracker_no_such_item"),
            (["task": .number(1)], "tracker_no_such_item"),
            (["task": .number(9)], "tracker_no_such_item"),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(try Self.describe(arguments), context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, code, "\(arguments)")
        }
        XCTAssertThrowsError(try Self.describe(["epic": .number(1), "task": .number(2)]))
        await running.runtime.shutdown()
    }

    func testDescribeTrackerWithoutTracker() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)

        XCTAssertEqual(answer.payload["exists"], .bool(false))
        let asked = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller
        )
        XCTAssertEqual(asked.payload["exists"], .bool(false))
        XCTAssertEqual(asked.payload["notes"], .null)
        XCTAssertEqual(answer.payload["notes"], .null)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker"))
        await running.runtime.shutdown()
    }

    func testDescribeTrackerTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_task"), "title": .string("Fix the login"),
                "body": .string("It forgets the email."),
            ]),
            context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("comment"), "number": .number(1), "text": .string("Still there."),
            ]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()

        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller
        )
        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]
            ),
            context: Self.windowCaller
        )

        XCTAssertEqual(described.type, "tracker_task")
        // The session read the owner's comment: the file and both answers
        // say so, and the window marks it.
        XCTAssertEqual(described.payload["read"], .number(2))
        XCTAssertTrue(
            (try String(contentsOfFile: project + "/.tracker/1-fix-the-login/task.md", encoding: .utf8))
                .contains("\nread: 2\n"))
        // The window's answer does not carry the notes; the agent's does.
        XCTAssertNil(window.payload["notes"])
        XCTAssertEqual(described.payload["notes"], .string(project + "/.tracker/notes.md"))
        // The owner's comment no session had read comes new; the window's
        // answer, read after it, has no such mark.
        XCTAssertEqual(Self.newEntries(described), ["Still there."])
        var withoutNotes = Self.withoutNew(described).payload
        withoutNotes["notes"] = nil
        // Both say the stages; only the agent's says the texts a session
        // reads, and only the window's why a stage was skipped.
        XCTAssertEqual(withoutNotes["workflow"], .string("standard"))
        XCTAssertEqual(window.payload["workflow"], .string("standard"))
        for key in ["stage_text", "first_thing"] {
            withoutNotes[key] = nil
        }
        var windowPayload = window.payload
        XCTAssertEqual(windowPayload["skip_reasons"], .object([:]))
        windowPayload["skip_reasons"] = nil
        XCTAssertEqual(windowPayload["skip_by"], .object([:]))
        windowPayload["skip_by"] = nil
        // And only the window's the stays on its stages (task 322).
        XCTAssertNotNil(windowPayload["stage_visits"])
        windowPayload["stage_visits"] = nil
        XCTAssertEqual(withoutNotes, windowPayload)
        await running.runtime.shutdown()
    }

    /// The owner's entries no session had read before this reading come
    /// with new: true, so that a session told of a comment finds it among
    /// the history (live probe 2026-11-23: a Codex took «проверка» for
    /// history); a reading after that has none new.
    func testDescribeTrackerSaysWhichOfTheOwnersEntriesAreNew() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        for change: [String: JSONValue] in [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("Fix the login"), "body": .string("Body")],
            ["kind": .string("comment"), "number": .number(1), "text": .string("First")],
        ] {
            _ = try await running.daemon.handle(
                try Self.change(project, change), context: Self.windowCaller)
        }
        await running.daemon.runSamplingCycle()
        func read() async throws -> [String] {
            Self.newEntries(try await running.daemon.handle(
                try Self.describe(["task": .number(1)]), context: Self.sessionCaller))
        }

        var new = try await read()
        XCTAssertEqual(new, ["First"])
        new = try await read()
        XCTAssertEqual(new, [])
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("comment"), "number": .number(1), "text": .string("Second")]),
            context: Self.windowCaller)
        new = try await read()
        XCTAssertEqual(new, ["Second"])
        await running.runtime.shutdown()
    }

    /// The texts of the entries of `answer` marked new.
    static func newEntries(_ answer: HelperRouteResponse) -> [String] {
        guard case let .array(entries)? = answer.payload["entries"] else { return [] }
        return entries.compactMap { entry in
            guard case let .object(fields) = entry, fields["new"] == .bool(true),
                  case let .string(text)? = fields["text"] else { return nil }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// `answer` with no entry marked new.
    static func withoutNew(_ answer: HelperRouteResponse) -> HelperRouteResponse {
        var payload = answer.payload
        if case let .array(entries)? = payload["entries"] {
            payload["entries"] = .array(entries.map { entry in
                guard case var .object(fields) = entry else { return entry }
                fields["new"] = nil
                return .object(fields)
            })
        }
        return HelperRouteResponse(type: answer.type, payload: payload)
    }

    /// The session reads which entries the owner changed since its last
    /// reading, once: the reading counts them read again.
    func testDescribeTrackerSaysWhichEntriesWereEdited() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        for change: [String: JSONValue] in [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("Fix the login"), "body": .string("Body")],
            ["kind": .string("comment"), "number": .number(1), "text": .string("First")],
            ["kind": .string("comment"), "number": .number(1), "text": .string("Second")],
        ] {
            _ = try await running.daemon.handle(
                try Self.change(project, change), context: Self.windowCaller)
        }
        await running.daemon.runSamplingCycle()

        func edited() async throws -> [Bool] {
            let answer = try await running.daemon.handle(
                try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
            guard case let .array(entries)? = answer.payload["entries"] else {
                XCTFail("no entries: \(answer.payload)")
                return []
            }
            return entries.map { entry in
                guard case let .object(fields) = entry else { return false }
                return fields["edited"] == .bool(true)
            }
        }
        var seen = try await edited()
        XCTAssertEqual(seen, [false, false, false])

        let file = project + "/.tracker/1-fix-the-login/task.md"
        let first = TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8)).entries[1]
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("edit_entry"), "number": .number(1), "entry": .number(1),
                "at": .string(first.at), "author": .string(first.author),
                "text": .string("First, changed"),
            ]),
            context: Self.windowCaller)
        // The window's reading counts nothing: the mark is the session's.
        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]),
            context: Self.windowCaller)
        guard case let .array(shown)? = window.payload["entries"],
            case let .object(changed) = shown[1]
        else { return XCTFail("no entries: \(window.payload)") }
        XCTAssertEqual(changed["edited"], .bool(true))

        seen = try await edited()
        XCTAssertEqual(seen, [false, true, false])
        seen = try await edited()
        XCTAssertEqual(seen, [false, false, false])
        await running.runtime.shutdown()
    }

    /// A session reading the tracker starts no watch: a watch is the
    /// window's. The list is read through the project's one desk, which
    /// readies the tracker and is kept for the sessions' later writes,
    /// without a watch.
    func testDescribeTrackerStartsNoWatch() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let earlier = TrackerDesk(project: project, clock: { Self.now }, zone: .current)
        _ = try await earlier.apply(.create)
        _ = try await earlier.apply(.addTask(epic: nil, title: "Fix the login", body: "Body", after: nil))
        await running.daemon.runSamplingCycle()

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        let listed = await running.daemon.trackerState.desks
        XCTAssertEqual(Array(listed.keys), [project])
        let task = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller
        )

        XCTAssertEqual(overview.payload["exists"], .bool(true))
        XCTAssertEqual(task.type, "tracker_task")
        let state = await running.daemon.trackerState
        XCTAssertEqual(Array(state.desks.keys), [project])
        XCTAssertTrue(state.watches.isEmpty)
        XCTAssertTrue(state.feeds.isEmpty)
        XCTAssertTrue(state.revisions.isEmpty)
        await running.runtime.shutdown()
    }

    /// A session's first reading readies an old tracker as the window's
    /// does: its history, `.last-number` and `archive.jsonl`.
    func testDescribeTrackerPreparesTheTracker() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let tracker = project + "/.tracker"
        try FileManager.default.createDirectory(atPath: tracker + "/4-old", withIntermediateDirectories: true)
        try "".write(toFile: tracker + "/notes.md", atomically: true, encoding: .utf8)
        try "---\ntitle: Old\nstatus: open\norder: 1024\n---\n"
            .write(toFile: tracker + "/4-old/task.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)

        XCTAssertEqual(overview.payload["exists"], .bool(true))
        XCTAssertTrue(TrackerHistory.hasCommits(tracker))
        XCTAssertEqual(try String(contentsOfFile: tracker + "/.last-number", encoding: .utf8), "4\n")
        XCTAssertEqual(try String(contentsOfFile: tracker + "/archive.jsonl", encoding: .utf8), "")
        XCTAssertTrue(try TrackerHistory.isClean(tracker, path: "."))
        await running.runtime.shutdown()
    }

    func testDescribeTrackerRefusesANumberTwoFoldersShare() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        for folder in ["1-first", "1-second"] {
            try FileManager.default.createDirectory(
                atPath: project + "/.tracker/" + folder, withIntermediateDirectories: true
            )
            try "---\ntitle: \(folder)\n---\n".write(
                toFile: project + "/.tracker/" + folder + "/task.md", atomically: true, encoding: .utf8
            )
        }
        await running.daemon.runSamplingCycle()

        let failed = await Self.failureCode {
            try await running.daemon.handle(
                try Self.describe(["task": .number(1)]), context: Self.sessionCaller
            )
        }

        XCTAssertEqual(failed, "tracker_duplicate")
        await running.runtime.shutdown()
    }

    /// A `task.md` that is a link to a file outside `.tracker/` is not read.
    func testDescribeTrackerDoesNotFollowALinkedTaskFile() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let folder = project + "/.tracker/1-linked"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let secret = project + "/secret.txt"
        try "---\ntitle: Secret title\n---\nTOP SECRET\n".write(
            toFile: secret, atomically: true, encoding: .utf8
        )
        try FileManager.default.createSymbolicLink(atPath: folder + "/task.md", withDestinationPath: secret)
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller
        )

        XCTAssertEqual(answer.payload["body"], .string(""))
        XCTAssertEqual(answer.payload["entries"], .array([]))
        XCTAssertFalse("\(answer.payload)".contains("TOP SECRET"))
        XCTAssertFalse("\(answer.payload)".contains("Secret title"))
        await running.runtime.shutdown()
    }

    /// `add` goes with a release to go into and no `from` (task 420); either
    /// of another shape is refused.
    func testAMoveBesideTheReleasesRefusesWhatDoesNotGoWithIt() {
        for payload: [String: JSONValue] in [
            ["task": .number(1), "release": .number(0), "add": .bool(true)],
            ["task": .number(1), "release": .number(2), "add": .bool(true), "from": .number(3)],
            ["task": .number(1), "release": .number(2), "add": .string("yes")],
            ["task": .number(1), "release": .number(2), "from": .number(0)],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .moveTask, payload: payload), "\(payload)")
        }
        XCTAssertEqual(
            try HelperRouteRequest.decode(
                kind: .moveTask, payload: ["task": .number(1), "release": .number(2), "add": .bool(false)]),
            .moveToRelease(task: 1, release: 2))
    }

    func testDescribeTrackerNamesAThread() {
        XCTAssertTrue(HelperRouteKind.describeTracker.namesAThread)
    }

    // MARK: - A session's writes

    /// Every agent route has its lines in the fixtures, each read into the
    /// request it names.
    /// An old session's quote with done is left unread, whatever it holds:
    /// one past the limit of a quote refuses nothing (the codex review of
    /// task 170).
    func testAnOldQuoteWithDoneIsLeftUnread() throws {
        let long = String(repeating: "я", count: 9000)
        let read = try HelperRouteRequest.decode(
            kind: .setTask, payload: ["task": .number(1), "status": .string("done"), "quote": .string(long)])
        XCTAssertEqual(read, .setTask(.task(1), status: .done))
        XCTAssertThrowsError(
            try HelperRouteRequest.decode(
                kind: .setTask,
                payload: [
                    "task": .number(1), "status": .string("waiting"), "waits": .array([.number(2)]),
                    "quote": .string(long),
                ]))
    }

    func testEveryAgentRouteHasAFixtureLine() throws {
        var read: [HelperRouteRequest] = []
        for kind in Self.agentRoutes {
            for line in try Self.fixtureLines(kind.rawValue) {
                let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
                XCTAssertEqual(request.type, kind.rawValue)
                read.append(try HelperRouteRequest.decode(kind: kind, payload: request.payload))
            }
        }
        XCTAssertEqual(read, [
            .postTask(.task(14), text: "Fixed: the form keeps the email now."),
            .postTask(.epic(3), text: "Refunds and receipts are split into two tasks."),
            .postTask(.release(5), text: "The version is 0.6.0."),
            .takeTask(.task(14), slug: nil),
            .takeTask(.task(14), slug: "login-form"),
            .takeTask(.epic(3), slug: nil),
            .setTask(.task(14), status: .review),
            .setTask(.epic(3), status: .open),
            // quote with done is left unread (task 170).
            .setTask(.task(14), status: .done),
            .setTask(.release(5), status: .review),
            .setTask(.task(11), status: .waiting, waits: [10]),
            .setTask(.task(11), status: .waiting, quote: "пусть ждёт #10", waits: [10, 12]),
            // The outcome of the stage handed over (task 322).
            .setTask(
                .task(14), status: .review, outcome: "Design with the rounds table in frames.", fieldsKnown: true),
            // The documents of the stage handed over (task 388).
            .setTask(
                .task(14), status: .review, outcome: "Requirements with the owner's answers.", fieldsKnown: true,
                files: ["requirements.md"]),
            // The composition the lead sums up (task 419).
            .setTask(.release(5), status: .review, composition: [11, 14]),
            .setStage(.task(14), stage: "build", skip: nil),
            .setStage(.task(14), stage: "build", skip: "A one-line fix needs no plan."),
            .setStage(.epic(3), stage: "work", skip: nil),
            // A session started before task 170 may still send quote: it
            // is left unread.
            .setStage(.task(14), stage: "build", skip: "A one-line fix needs no plan."),
            .setStage(.release(5), stage: "version", skip: nil),
            // The owner asked for a change at the gate (task 269).
            .setStage(.task(14), stage: "trial", skip: nil, rework: true),
            // The outcome of the stage left (task 322).
            .setStage(
                .task(14), stage: "review", skip: nil, outcome: "The card opens on the stage pills.",
                fieldsKnown: true),
            // The documents of the gate left in auto (task 388).
            .setStage(
                .task(14), stage: "plan", skip: nil, outcome: "The design, reviewed in two rounds.",
                fieldsKnown: true, files: ["design.md", "design-sheet.html"]),
            .addTask(epic: nil, title: "Fix the logout", text: nil, slug: nil),
            .addTask(epic: 3, title: "Refunds", text: nil, slug: nil),
            .addTask(epic: nil, title: "Fix the logout", text: "It keeps the session.", slug: nil),
            .addTask(epic: nil, title: "Fix the logout", text: nil, slug: "logout"),
            .addTask(
                epic: 3, title: "Tidy the parser", text: nil, slug: nil, type: .debt, tags: ["parser"],
                deferred: true),
            // Into another project's tracker (task 93).
            .addTask(
                epic: nil, title: "Saqlume loses the tab", text: "Seen from another project.", slug: nil,
                type: .bug, project: "/Users/owner/dev/saqlume"),
            // Deferred on the owner's words (task 167).
            .addTask(
                epic: nil, title: "Tidy the parser", text: nil, slug: nil, deferred: true,
                quote: "заведи отложенную на парсер"),
            .putFile(.task(14), name: "report.md", source: .copy(path: "/Users/owner/dev/app/report.md")),
            .putFile(.epic(3), name: "plan.md", source: .text("# Plan\n")),
            // A session that still sends the old `note` flag is not refused.
            .putFile(.task(14), name: "report.md", source: .copy(path: "/Users/owner/dev/app/report.md")),
            .putFile(.release(5), name: "notes.txt", source: .text("What is new in 0.6.0.\n")),
            .putFile(
                .task(96), name: "trace.log", source: .copy(path: "/Users/owner/dev/app/trace.log"),
                project: "/Users/owner/dev/saqlume"),
            .takeRelease(release: 5),
            .setRelease(release: 5, edit: .title("0.6.0")),
            .setRelease(release: 5, edit: .close),
            .setType(task: 14, type: .bug),
            .addEpic(title: "Payments", text: nil, slug: nil),
            .addEpic(title: "Payments", text: "Refunds and receipts.", slug: "payments"),
            .addRelease(title: "Spring"),
            .moveTask(task: 14, epic: 3, after: nil),
            .moveTask(task: 14, epic: 3, after: 12),
            .moveTask(task: 14, epic: nil, after: nil),
            // Into a release and out of any (task 419).
            .moveToRelease(task: 14, release: 4),
            .moveToRelease(task: 14, release: nil),
            // Beside its releases, and out of one of them (task 420).
            .moveToRelease(task: 14, release: 7, add: true),
            .moveToRelease(task: 14, release: 7, from: 4),
            .moveToRelease(task: 14, release: nil, from: 4),
            // An offer to the owner (task 167).
            .offerTask(
                .task(14), title: "The export drops the time zone",
                text: "Seen while fixing the login form: not this task's work, and the reports show the wrong hour."),
            .offerTask(
                .epic(3), title: "flutter_svg draws the arrow upside down",
                text: "A bug of the library, not of the app.", project: "/Users/owner/dev/flutter_svg"),
            // With the session's recommendation (task 185).
            .offerTask(
                .task(14), title: "Escape does not close the grid menu",
                text: "The old menus: this task did not change them.",
                advice: TrackerOfferAdvice(decision: .task, reason: "Their own requirements, not this task's.")),
            // With its judge's verdict (task 266).
            .offerTask(
                .task(14), title: "The full check is red on every branch",
                text: "A test of another task fails on main too.",
                advice: TrackerOfferAdvice(decision: .task, reason: "The model is another task's work."),
                verdict: "A defect, the code bears it out: no branch gets a green check."),
            // Of a finding of the last round of review (task 390).
            .offerTask(
                .task(14), title: "The bar blinks", text: "Beyond the task.",
                advice: TrackerOfferAdvice(decision: .task, reason: "Beyond it."), verdict: "A defect.", finding: 2),
            // What a session does with findings otherwise than the judge
            // advised, and why a round was none (tasks 390 and 269).
            .postReview(
                task: 14,
                review: TrackerReviewPost(
                    round: 2,
                    fates: [
                        TrackerFateGiven(finding: 1, fate: .fix, reason: "One line."),
                        TrackerFateGiven(finding: 3, fate: .task, task: 21, reason: "It is the same thing."),
                    ])),
            .postReview(task: 14, review: TrackerReviewPost(noRound: "A one-line fix closed by a test.")),
            // The verdicts a session started before handed, which it is told
            // are the app's.
            .postReview(task: 14, review: TrackerReviewPost(round: 1, hasVerdicts: true)),
            // The app reviews the design, the work, and once more.
            .startReview(task: 14, folder: "/Users/owner/dev/app/.claude/worktrees/login", files: ["design.md"]),
            .startReview(task: 14, folder: "/Users/owner/dev/app/.claude/worktrees/login"),
            .startReview(
                task: 14, folder: "/Users/owner/dev/app/.claude/worktrees/login", files: ["design.md"],
                reason: "A clone in place of a copy.", quote: "one more round"),
            .judgeBrief(task: 14),
        ])
    }

    /// ask_owner and set_question as the sessions send them (task 267).
    func testAQuestionIsStrictlyRead() throws {
        func ask(_ more: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(
                kind: .askOwner, payload: ["task": .number(1), "question": .string("Which?")].merging(more) { $1 })
        }
        func asked(_ question: TrackerQuestion, optional: Bool = false) -> HelperRouteRequest {
            .askOwner(.task(1), question: question, optional: optional)
        }
        XCTAssertEqual(try ask([:]), asked(TrackerQuestion(number: 0, title: "Which?", text: "", by: "")))
        XCTAssertEqual(
            try ask([
                "options": .array([.string(" Tabs\n"), .string("List")]), "recommend": .number(2),
                "reason": .string("Less."), "text": .string("Both fit."), "optional": .bool(true),
                "verdict": .string(" The owner's:\nthe rules leave it. "),
            ]),
            asked(
                TrackerQuestion(
                    number: 0, title: "Which?", text: "Both fit.", by: "", options: ["Tabs", "List"],
                    recommended: 2, reason: "Less.", verdict: "The owner's: the rules leave it."),
                optional: true))
        // Task 266: what the judge did not give, or gave too long, reaches
        // the route, which says why it refuses it.
        let options = JSONValue.array([.string("Tabs"), .string("List")])
        XCTAssertEqual(
            try ask(["options": options, "reason": .string("Why.")]),
            asked(TrackerQuestion(
                number: 0, title: "Which?", text: "", by: "", options: ["Tabs", "List"], reason: "Why.")))
        XCTAssertEqual(
            try ask(["verdict": .string(String(repeating: "v", count: 301)), "reason": .string("a\u{0}b")]),
            .askOwner(
                .task(1), question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""), optional: false,
                unfit: ["verdict", "reason"]))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .askOwner, payload: ["task": .number(1), "show": .bool(true)]),
            .askOwner(
                .task(1), question: TrackerQuestion(number: 0, title: "", text: "", by: ""), optional: true,
                show: []))
        XCTAssertEqual(
            try ask(["show": .bool(true), "verdict": .string("V."), "optional": .null]),
            .askOwner(
                .task(1), question: TrackerQuestion(number: 0, title: "", text: "", by: ""), optional: true,
                show: ["question", "verdict"]))
        XCTAssertEqual(try ask(["show": .bool(false)]), try ask([:]))
        // A session started before the update sends the flag new to it as a
        // string (the trial of task 266).
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .askOwner, payload: ["task": .number(1), "show": .string("true")]),
            try HelperRouteRequest.decode(kind: .askOwner, payload: ["task": .number(1), "show": .bool(true)]))
        XCTAssertEqual(try ask(["show": .string("false")]), try ask([:]))
        for bad: [String: JSONValue] in [
            ["question": .string(" ")], ["question": .string(String(repeating: "q", count: 301))],
            ["question": .null], ["verdict": .number(1)], ["show": .string("yes")],
            ["options": .array([.string("Tabs"), .string("Tabs")])],
            ["options": .array([.string(String(repeating: "t", count: 101))])],
            ["options": .array((1...7).map { .string("\($0)") })], ["epic": .number(2)],
        ] {
            XCTAssertThrowsError(try ask(bad), "\(bad)")
        }

        func end(_ more: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(
                kind: .setQuestion, payload: ["task": .number(1), "question": .number(2)].merging(more) { $1 })
        }
        XCTAssertEqual(
            try end(["answer": .string("Tabs"), "quote": .string("tabs")]),
            .setQuestion(.task(1), number: 2, end: .answer("Tabs", quote: "tabs")))
        XCTAssertEqual(
            try end(["withdraw": .string("Found it.")]), .setQuestion(.task(1), number: 2, end: .withdraw("Found it.")))
        for bad: [String: JSONValue] in [
            [:], ["answer": .string("Tabs")], ["quote": .string("tabs")],
            ["answer": .string("Tabs"), "quote": .string("tabs"), "withdraw": .string("No.")],
        ] {
            XCTAssertThrowsError(try end(bad), "\(bad)")
        }
    }

    /// set_offer as the sessions send it (task 204): the owner's words
    /// always, the task made for the offer when there is one.
    func testASetOfferIsStrictlyRead() throws {
        func set(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .setOffer, payload: payload)
        }
        XCTAssertEqual(
            try set(["task": .number(1), "offer": .number(2), "added": .number(7), "quote": .string("заводи")]),
            .setOffer(.task(1), offer: 2, added: 7, quote: "заводи"))
        XCTAssertEqual(
            try set(["epic": .number(3), "offer": .number(1), "quote": .string("заводи")]),
            .setOffer(.epic(3), offer: 1, added: nil, quote: "заводи"))
        for bad: [String: JSONValue] in [
            ["task": .number(1), "offer": .number(2)],
            ["task": .number(1), "quote": .string("заводи")],
            ["task": .number(1), "offer": .number(0), "quote": .string("заводи")],
            ["task": .number(1), "offer": .number(2), "added": .number(0), "quote": .string("заводи")],
            ["task": .number(1), "offer": .number(2), "quote": .string("заводи"), "decision": .string("drop")],
            ["release": .number(1), "offer": .number(2), "quote": .string("заводи")],
            ["offer": .number(2), "quote": .string("заводи")],
        ] {
            XCTAssertThrowsError(try set(bad), "\(bad)")
        }
    }


    /// The outcome of a stage (task 322): one line, its breaks made spaces;
    /// an empty or long one is the desk's to refuse by name, so the route
    /// passes it. With set_task it goes with review alone.
    func testAnOutcomeIsReadOnOneLine() throws {
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setStage, payload: [
                "task": .number(1), "stage": .string("build"), "outcome": .string("  Two\nlines\tand a tab "),
            ]),
            .setStage(.task(1), stage: "build", skip: nil, outcome: "Two lines and a tab"))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setStage, payload: [
                "task": .number(1), "stage": .string("build"), "outcome": .string(" "),
            ]),
            .setStage(.task(1), stage: "build", skip: nil, outcome: ""))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setTask, payload: [
                "task": .number(1), "status": .string("review"), "reason": .string("stuck"),
                "outcome": .string("Half done."),
            ]),
            .setTask(.task(1), status: .review, reason: "stuck", outcome: "Half done."))
        for bad: [String: JSONValue] in [
            ["task": .number(1), "status": .string("working"), "outcome": .string("x")],
            ["task": .number(1), "status": .string("review"), "outcome": .number(1)],
            ["task": .number(1), "status": .string("review"), "tracker_fields_known": .string("yes")],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .setTask, payload: bad), "\(bad)")
        }
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .setStage, payload: [
            "task": .number(1), "stage": .string("build"), "outcome": .string("a\u{0}b"),
        ]))
    }

    /// post_review (task 390): the findings a session decides otherwise are
    /// read whole; a verdict of a session started before is not read, and
    /// the desk says whose it is.
    func testAReviewReadsItsFates() throws {
        func decoded(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .postReview, payload: payload)
        }
        func fate(_ word: String, more: [String: JSONValue] = [:]) -> JSONValue {
            .object(["finding": .number(1), "fate": .string(word), "reason": .string("Why.")].merging(more) { $1 })
        }
        XCTAssertEqual(
            try decoded(["task": .number(1), "round": .number(1), "fates": .array([fate("fix")])]),
            .postReview(
                task: 1,
                review: TrackerReviewPost(
                    round: 1, fates: [TrackerFateGiven(finding: 1, fate: .fix, reason: "Why.")])))
        for old: [String: JSONValue] in [
            ["findings": .array([])], ["reviewer": .string("codex")], ["corrected": .bool(true)],
            ["judge_brief": .number(4)],
        ] {
            XCTAssertEqual(
                try decoded(["task": .number(1)].merging(old) { $1 }),
                .postReview(task: 1, review: TrackerReviewPost(hasVerdicts: true)))
        }
        for bad: [String: JSONValue] in [
            ["round": .number(1)],
            ["task": .number(1), "fates": .array([fate("later")])],
            ["task": .number(1), "fates": .array([fate("fix", more: ["verdict": .string("defect")])])],
            ["task": .number(1), "fates": .array([fate("task", more: ["task": .string("21")])])],
            ["task": .number(1), "fates": .array([.object(["finding": .number(1), "fate": .string("fix")])])],
            ["task": .number(1), "fates": .string("none")],
            ["task": .number(1), "tracker_fields_known": .string("yes")],
            ["task": .number(1), "what": .string("x")],
        ] {
            XCTAssertThrowsError(try decoded(bad), "\(bad)")
        }
    }

    /// The reports of the review the session asked of task 1 come, with
    /// [findings] (task 390).
    private static func reports(
        _ findings: [TrackerFinding], _ project: String, _ running: RunningDaemon
    ) async throws -> TrackerDesk {
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let workflow = await running.daemon.trackerWorkflow(project: project)
        let flow = ReviewFlow(
            desk: desk, by: TrackerAgent(holder: "", author: ""), folder: project, workflow: workflow)
        try await flow.reviewed(findings.map(\.title))
        if !findings.isEmpty { try await flow.judged(findings) }
        return desk
    }

    /// A review through the helper (tasks 269 and 390): the round set_stage
    /// opened is open in its answer, forward is refused till its result, the
    /// session has the app review the work, and the result closes it.
    func testAReviewGoesThroughTheHelper() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try """
            # Task
            ## Build {id: build}
            Build.
            ## Review {id: review, rounds: 2, findings}
            Review.
            ## Done {id: done, gate}
            Hand over.
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let router = RequestRouter(runtimeHandler: running.daemon)
        func session(_ type: String, _ payload: [String: JSONValue]) async -> ResponseEnvelope {
            await router.handle(
                RequestEnvelope(requestID: "req-3", type: type, payload: payload), context: Self.sessionCaller)
        }
        let took = await session("take_task", ["task": .number(1)])
        XCTAssertNil(took.error)
        let built = await session("set_stage", ["task": .number(1), "stage": .string("build")])
        XCTAssertNil(built.error)
        let entered = await session("set_stage", ["task": .number(1), "stage": .string("review")])
        XCTAssertNil(entered.error)
        guard case let .string(word)? = entered.payload?["review"] else { return XCTFail("no review word") }
        XCTAssertTrue(word.contains("start_review {task: 1, folder}"), word)
        let owed = await session("set_stage", ["task": .number(1), "stage": .string("done")])
        XCTAssertEqual(owed.error?.code, "tracker_review_owed")
        let first = await session("post_review", ["task": .number(1), "no_round": .string("мелочь")])
        XCTAssertEqual(first.error?.code, "tracker_review_first")
        let old = await session(
            "post_review", ["task": .number(1), "round": .number(1), "reviewer": .string("codex"), "findings": .array([])])
        XCTAssertEqual(old.error?.code, "tracker_review_by_app")
        let judge = await session("judge_brief", ["task": .number(1), "report": .string("review-1.md")])
        XCTAssertEqual(judge.error?.code, "tracker_review_by_app")
        // A session started before has review_brief alone among its tools.
        let started = await session("review_brief", ["task": .number(1), "folder": .string(project)])
        XCTAssertNil(started.error)
        XCTAssertEqual(started.type, "tracker_review_started")
        XCTAssertEqual(started.payload?["phase"], .string("reviewer"))
        XCTAssertEqual(started.payload?["agent"], .string("codex"))
        let twice = await session("start_review", ["task": .number(1), "folder": .string(project)])
        XCTAssertEqual(twice.error?.code, "tracker_review_going")
        // Its holder waits for the review (`AgentSession.reviewing`).
        let waits = await running.daemon.trackerState.reviewHolders
        XCTAssertEqual(waits.count, 1)
        // It names the row as the row names itself; this one's turn is not
        // over, so it is not marked.
        let published = await running.daemon.shared.snapshot()
        let row = try XCTUnwrap(published?.agents.first)
        XCTAssertEqual(waits, ["claude " + (row.conversationId ?? "").lowercased()])
        XCTAssertNil(row.reviewing)
        // The owner stops it and begins it again; a session may do neither.
        func press(_ type: String, as context: RequestContext = Self.windowCaller) async -> ResponseEnvelope {
            await router.handle(
                RequestEnvelope(
                    requestID: "req-5", type: type, payload: ["project": .string(project), "number": .number(1)]),
                context: context)
        }
        // The tab is told where the program writes, there yet or not.
        let shown = await press("tracker_task")
        guard case let .string(log)? = shown.payload?["review_log_path"] else {
            return XCTFail("no review_log_path: \(shown)")
        }
        XCTAssertTrue(log.hasSuffix(".log"), log)
        guard case let .object(item)? = shown.payload?["item"], case let .object(run)? = item["review_run"] else {
            return XCTFail("no review_run: \(shown)")
        }
        XCTAssertEqual(run["phase"], JSONValue.string("reviewer"))
        let foreign = await press("review_stop", as: Self.sessionCaller)
        XCTAssertEqual(foreign.error?.code, "owner_only")
        let stopped = await press("review_stop")
        XCTAssertNil(stopped.error)
        XCTAssertEqual(stopped.type, "tracker_review_stopped")
        let held = await session("start_review", ["task": .number(1), "folder": .string(project)])
        XCTAssertEqual(held.error?.code, "tracker_review_held")
        let again = await press("review_again")
        XCTAssertNil(again.error)
        XCTAssertEqual(again.type, "tracker_review_again")
        let going = await session("start_review", ["task": .number(1), "folder": .string(project)])
        XCTAssertEqual(going.error?.code, "tracker_review_going")
        _ = try await Self.reports(
            [TrackerFinding(title: "Счёт врёт", verdict: .defect, fate: .fix, severity: .minor)], project, running)
        let handed = await session(
            "post_review",
            [
                "task": .number(1), "round": .number(1),
                "fates": .array([
                    .object(["finding": .number(1), "fate": .string("none"), "reason": .string("исчезнет с #1")])
                ]),
            ])
        XCTAssertNil(handed.error)
        XCTAssertEqual(handed.type, "tracker_reviewed")
        XCTAssertEqual(handed.payload?["rounds"], .number(1))
        XCTAssertEqual(handed.payload?["reviewed"], .number(1))
        let done = await session("set_stage", ["task": .number(1), "stage": .string("done")])
        XCTAssertNil(done.error)
        await running.runtime.shutdown()
    }

    /// claude reviews with the login of the session whose work it is, and
    /// for a Codex session, or none, with that of the project's own Claude
    /// Code session (codex review of task 390, round 1, finding 10).
    func testAReviewSignsInAsTheProjectDoes() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let one = ClaudeLogin(storage: "/private/home/.claude-auth-1")
        let (fixture, running) = try await Self.start(
            agentCwd: project, codexThread: Self.codexThread, logins: [4_141: one])
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()
        for holder in ["claude \(Self.claudeSession)", "codex \(Self.codexThread)", "claude gone", nil] {
            let login = await running.daemon.reviewLogin(project: project, holder: holder)
            XCTAssertEqual(login, one, holder ?? "no holder")
        }
        let elsewhere = await running.daemon.reviewLogin(project: project + "-other", holder: nil)
        XCTAssertEqual(elsewhere, .unnamed)
        await running.runtime.shutdown()
    }

    /// The lead of the epic hears how the review of a task ended whose
    /// holder is gone: it may have asked the review itself (codex review of
    /// task 390, round 1, finding 16).
    func testTheLeadHearsOfAReviewWhoseHolderIsGone() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        // At work: one at rest hears it typed by the window, which is not here.
        try await Self.ownerAsked(running, "go on")
        await running.daemon.runSamplingCycle()
        _ = await Self.notice(running)
        func tell(_ number: Int, _ holder: String?) async -> Bool {
            await running.daemon.tellReview(
                project: project,
                ReviewTelling(
                    number: number, run: "run", phase: .judged, holder: holder, process: nil,
                    text: "Saqlume: the review is judged."))
        }
        for holder in ["claude gone", nil] {
            let told = await tell(2, holder)
            XCTAssertTrue(told)
            let note = await Self.notice(running)
            XCTAssertEqual(note, "Saqlume: the review is judged.", holder ?? "no holder")
        }
        // A task of no epic has no lead: nobody is there to hear it.
        try await Self.prepared(project, running, [["kind": .string("add_task"), "title": .string("Alone")]])
        let alone = await tell(3, "claude gone")
        XCTAssertTrue(alone)
        let note = await Self.notice(running)
        XCTAssertNil(note)
        await running.runtime.shutdown()
    }

    /// The step back onto a stage whose rounds are spent says what comes
    /// next: the next stage after a minor fix, the owner while no round has
    /// checked the fix of a grave defect (task 332).
    func testTheReviewWordNamesAnUncheckedFix() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try """
            # Task
            ## Build {id: build}
            Build.
            ## Review {id: review, rounds: 1, findings}
            Review.
            ## Done {id: done, gate}
            Hand over.
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let router = RequestRouter(runtimeHandler: running.daemon)
        func session(_ type: String, _ payload: [String: JSONValue]) async -> ResponseEnvelope {
            await router.handle(
                RequestEnvelope(requestID: "req-3", type: type, payload: payload), context: Self.sessionCaller)
        }
        func word() async -> String {
            _ = await session("set_stage", ["task": .number(1), "stage": .string("build")])
            let entered = await session("set_stage", ["task": .number(1), "stage": .string("review")])
            guard case let .string(word)? = entered.payload?["review"] else { return "no review word" }
            return word
        }
        _ = await session("take_task", ["task": .number(1)])
        _ = await session("set_stage", ["task": .number(1), "stage": .string("build")])
        _ = await session("set_stage", ["task": .number(1), "stage": .string("review")])
        let started = await session("start_review", ["task": .number(1), "folder": .string(project)])
        XCTAssertNil(started.error)
        var silent = TrackerFinding(title: "Моргает", verdict: .notDefect, fate: .none)
        silent.ask = TrackerFindingAsk(text: "когда моргает", severity: .important)
        let desk = try await Self.reports(
            [TrackerFinding(title: "Счёт врёт", verdict: .defect, fate: .fix, severity: .minor), silent], project,
            running)
        let small = await word()
        XCTAssertTrue(small.contains("goes on to the next stage"), small)
        // The owner's answer on the bar makes the other one a grave defect.
        _ = try await desk.apply(.answerQuestion(number: 1, offer: 1, answer: .option(1)))
        let grave = await word()
        XCTAssertFalse(grave.contains("goes on to the next stage"), grave)
        XCTAssertTrue(grave.contains("no round has checked"), grave)
        XCTAssertTrue(grave.contains("set_task review with reason"), grave)
        let refused = await session("set_stage", ["task": .number(1), "stage": .string("done")])
        XCTAssertEqual(refused.error?.code, "tracker_fix_unreviewed")
        await running.runtime.shutdown()
    }

    /// The step back onto a spent review from a stage after it, where the
    /// check may have found a grave defect no result names, says the way
    /// the stage's text gives, the owner's call; one from a stage before it
    /// says the round more is the owner's by start_review (task 407).
    func testTheReviewWordAfterComingBackNamesTheCall() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(
            """
            # Task
            ## Build {id: build}
            Build.
            ## Review {id: review, rounds: 1, findings}
            Review.
            ## Verify {id: verify}
            Check.
            ## Done {id: done, gate}
            Hand over.
            """, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let review: [String: JSONValue] = ["task": .number(1), "stage": .string("review")]
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("build")])
        _ = try await Self.ask(running, .setStage, review)
        _ = try await Self.ask(running, .startReview, ["task": .number(1), "folder": .string(project)])
        _ = try await Self.reports(
            [TrackerFinding(title: "Счёт врёт", verdict: .defect, fate: .fix, severity: .minor)], project, running)
        func word(from stage: String) async throws -> String {
            _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string(stage)])
            let back = try await Self.ask(running, .setStage, review)
            return try XCTUnwrap(back.payload["review"]?.text)
        }
        let before = try await word(from: "build")
        XCTAssertTrue(before.contains("for a round more, call start_review"), before)
        XCTAssertFalse(before.contains("set_task review with reason"), before)
        let after = try await word(from: "verify")
        for words in [
            "goes on to the next stage", "found since the last round", "table of the rounds",
            "set_task review with reason", "gives the round",
        ] {
            XCTAssertTrue(after.contains(words), "\(words) in \(after)")
        }
        await running.runtime.shutdown()
    }

    /// The step that takes the owner's «continue» at the session's call
    /// begins no round: with one left the word says the work goes on and how
    /// to begin it, not that the rounds are spent (task 332, the review's
    /// finding 7).
    func testTheReviewWordNamesTheRoundLeft() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(
            """
            # Task
            ## Review {id: review, rounds: 3, findings}
            Review.
            ## Done {id: done, gate}
            Hand over.
            """, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let review: [String: JSONValue] = ["task": .number(1), "stage": .string("review")]
        _ = try await Self.ask(running, .setStage, review)
        for severity in [TrackerFindingSeverity.important, .minor] {
            _ = try await Self.ask(running, .startReview, ["task": .number(1), "folder": .string(project)])
            _ = try await Self.reports(
                [TrackerFinding(title: "Счёт врёт", verdict: .defect, fate: .fix, severity: severity)], project,
                running)
            _ = try await Self.ask(
                running, .setTask,
                ["task": .number(1), "status": .string("review"), "reason": .string("Wait for the machine?")])
            try await Self.owner(
                project, running, ["kind": .string("comment"), "number": .number(1), "text": .string("#1 continue")],
                delivered: true)
            let goesOn = try await Self.ask(running, .setStage, review)
            let word = try XCTUnwrap(goesOn.payload["review"]?.text)
            XCTAssertFalse(word.contains("spent"), word)
            XCTAssertTrue(word.contains(severity == .minor ? "no round was begun" : "start_review"), word)
            XCTAssertEqual(word.contains("next stage"), severity == .minor, word)
        }
        await running.runtime.shutdown()
    }

    /// The recommendation of offer_task (task 185): a decision of the three
    /// and a reason of one line, its breaks made spaces; a reason alone, or
    /// one too long, is no recommendation, which the route refuses in words
    /// (task 266).
    func testAnOfferReadsItsRecommendation() throws {
        let base: [String: JSONValue] = ["task": .number(1), "title": .string("X"), "text": .string("Why.")]
        func decoded(_ more: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .offerTask, payload: base.merging(more) { $1 })
        }
        XCTAssertEqual(
            try decoded(["recommend": .string("drop")]),
            .offerTask(.task(1), title: "X", text: "Why.", advice: TrackerOfferAdvice(decision: .drop)))
        XCTAssertEqual(
            try decoded(["recommend": .string("fix"), "reason": .string("  Small,\nand here.\t")]),
            .offerTask(
                .task(1), title: "X", text: "Why.", advice: TrackerOfferAdvice(decision: .fix, reason: "Small, and here.")))
        XCTAssertEqual(
            try decoded(["recommend": .null, "reason": .null]), .offerTask(.task(1), title: "X", text: "Why."))
        // Whether the session could name the finding it is of (task 390).
        XCTAssertEqual(
            try decoded([TrackerFields.markKey: .bool(true)]),
            .offerTask(.task(1), title: "X", text: "Why.", asked: true))
        XCTAssertEqual(
            try decoded(["recommend": .string("task"), "reason": .string(String(repeating: "я", count: 300))]),
            .offerTask(
                .task(1), title: "X", text: "Why.",
                advice: TrackerOfferAdvice(decision: .task, reason: String(repeating: "я", count: 300))))
        XCTAssertEqual(
            try decoded(["reason": .string("Because.")]), .offerTask(.task(1), title: "X", text: "Why."))
        // A reason that does not fit is left out and named, for the route to
        // refuse in words that say which (codex review of task 266).
        for reason in [String(repeating: "a", count: 301), "a\u{0}b"] {
            XCTAssertEqual(
                try decoded(["recommend": .string("task"), "reason": .string(reason)]),
                .offerTask(
                    .task(1), title: "X", text: "Why.", advice: TrackerOfferAdvice(decision: .task),
                    unfit: ["reason"]))
            XCTAssertEqual(
                try decoded(["reason": .string(reason)]),
                .offerTask(.task(1), title: "X", text: "Why.", unfit: ["reason"]))
        }
        for reason in ["", " \n "] {
            XCTAssertEqual(
                try decoded(["recommend": .string("task"), "reason": .string(reason)]),
                .offerTask(.task(1), title: "X", text: "Why.", advice: TrackerOfferAdvice(decision: .task)))
        }
        let bad: [[String: JSONValue]] = [
            ["recommend": .string("open")],
            ["recommend": .string("maybe")],
            ["recommend": .string("Task")],
            ["recommend": .number(1)],
            ["recommend": .string("task"), "reason": .number(1)],
            ["recommend": .string("task"), "verdict": .number(1)],
        ]
        for payload in bad {
            XCTAssertThrowsError(try decoded(payload), "\(payload)") { error in
                XCTAssertEqual(error as? HelperRouteValidationError, .invalidPayload, "\(payload)")
            }
        }
    }

    /// The verdict of offer_task (task 266): one line of at most 300
    /// characters, its breaks made spaces; none, an empty or a longer one
    /// reads as none, however long, for the route to say why.
    func testAnOfferReadsItsVerdict() throws {
        func verdict(_ given: JSONValue?, unfit: [String] = []) throws -> String? {
            var payload: [String: JSONValue] = [
                "task": .number(1), "title": .string("X"), "text": .string("Why."), "recommend": .string("task"),
            ]
            payload["verdict"] = given
            let request = try HelperRouteRequest.decode(kind: .offerTask, payload: payload)
            guard case let .offerTask(_, _, _, _, advice, verdict, _, _, named) = request else {
                XCTFail("\(request)")
                return nil
            }
            XCTAssertEqual(advice, TrackerOfferAdvice(decision: .task))
            XCTAssertEqual(named, unfit, "\(String(describing: given))")
            return verdict
        }
        XCTAssertEqual(try verdict(.string(" A defect:\n\tthe code ")), "A defect:  the code")
        XCTAssertEqual(try verdict(.string(String(repeating: "я", count: 300)))?.count, 300)
        for none: JSONValue? in [nil, .null, .string(""), .string(" \n ")] {
            XCTAssertNil(try verdict(none))
        }
        for unfit: JSONValue in [
            .string(String(repeating: "a", count: 301)), .string(String(repeating: "a", count: 50_000)),
            .string("a\u{0}b"),
        ] {
            XCTAssertNil(try verdict(unfit, unfit: ["verdict"]))
        }
    }

    /// What the helper reads off a payload before any desk sees it.
    func testABadAgentPayloadIsRefused() throws {
        let long = String(repeating: "a", count: 20_001)
        let bad: [(HelperRouteKind, [String: JSONValue])] = [
            (.postTask, ["task": .number(1), "text": .string("")]),
            (.postTask, ["task": .number(1), "text": .string(" \n\t ")]),
            (.postTask, ["task": .number(1), "text": .string(long)]),
            (.postTask, ["text": .string("Done.")]),
            (.postTask, ["task": .number(1), "epic": .number(2), "text": .string("Done.")]),
            (.postTask, ["task": .number(0), "text": .string("Done.")]),
            (.postTask, ["task": .number(1), "text": .string("Done."), "author": .string("owner")]),
            (.takeTask, [:]),
            (.takeTask, ["task": .number(1.5)]),
            (.setTask, ["task": .number(1)]),
            (.setTask, ["task": .number(1), "status": .string("finished")]),
            (.setStage, ["task": .number(1)]),
            (.setStage, ["stage": .string("build")]),
            (.setStage, ["task": .number(1), "epic": .number(2), "stage": .string("build")]),
            (.setStage, ["task": .number(1), "stage": .string("")]),
            (.setStage, ["task": .number(1), "stage": .string("bu\nild")]),
            (.setStage, ["task": .number(1), "stage": .string(String(repeating: "a", count: 65))]),
            (.setStage, ["task": .number(1), "stage": .number(3)]),
            (.setStage, ["task": .number(1), "stage": .string("build"), "skip": .number(1)]),
            (.setStage, ["task": .number(1), "stage": .string("build"), "skip": .string("a\u{0}b")]),
            (.setStage, [
                "task": .number(1), "stage": .string("build"), "skip": .string(String(repeating: "a", count: 8_193)),
            ]),
            (.setStage, ["task": .number(1), "stage": .string("build"), "force": .bool(true)]),
            (.addTask, ["title": .string("  ")]),
            (.addTask, [:]),
            (.addTask, ["title": .string("X"), "deferred": .bool(true), "quote": .number(1)]),
            (.offerTask, ["task": .number(1), "title": .string("X")]),
            (.offerTask, ["task": .number(1), "title": .string("X"), "text": .string(" \n ")]),
            (.offerTask, ["task": .number(1), "title": .string(" "), "text": .string("Why.")]),
            (.offerTask, ["title": .string("X"), "text": .string("Why.")]),
            (.offerTask, ["release": .number(1), "title": .string("X"), "text": .string("Why.")]),
            (.offerTask, ["task": .number(1), "epic": .number(2), "title": .string("X"), "text": .string("Why.")]),
            (.offerTask, ["task": .number(1), "title": .string("X"), "text": .string("Why."), "deferred": .bool(true)]),
            (.putFile, ["task": .number(1), "name": .string("a.txt")]),
            (.putFile, [
                "task": .number(1), "name": .string("a.txt"), "path": .string("/a"), "text": .string("b"),
            ]),
            (.putFile, ["task": .number(1), "name": .string("a.txt"), "path": .string("a/b.txt")]),
            (.setType, ["task": .number(1)]),
            (.setType, ["type": .string("bug")]),
            (.setType, ["task": .number(1), "type": .string("Idea!")]),
            (.setType, ["task": .number(1), "type": .null]),
            (.setType, ["epic": .number(1), "type": .string("bug")]),
            (.addEpic, [:]),
            (.addEpic, ["title": .string(" ")]),
            (.addEpic, ["title": .string("Payments"), "epic": .number(1)]),
            (.moveTask, ["task": .number(1)]),
            (.moveTask, ["task": .number(1), "epic": .null]),
            (.moveTask, ["task": .number(1), "epic": .number(-1)]),
            (.moveTask, ["epic": .number(3)]),
            (.moveTask, ["task": .number(1), "epic": .number(3), "after": .number(0)]),
        ]
        for (kind, payload) in bad {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: payload), "\(kind) \(payload)")
        }
        // 20 000 characters after trimming, not bytes: Cyrillic is two each.
        let cyrillic = String(repeating: "я", count: 20_000)
        XCTAssertEqual(
            try HelperRouteRequest.decode(
                kind: .postTask, payload: ["task": .number(1), "text": .string("\n" + cyrillic + "\n")]
            ),
            .postTask(.task(1), text: cyrillic)
        )
    }

    func testAgentRoutesNameAThreadAndLeaveTheLine() {
        for kind in Self.agentRoutes {
            XCTAssertTrue(kind.namesAThread, kind.rawValue)
            XCTAssertTrue(kind.leavesTheLine, kind.rawValue)
            XCTAssertFalse(kind.acceptsUnknownFields, kind.rawValue)
        }
    }

    /// A session in a worktree writes into the main checkout's tracker, and
    /// the window's desk moves, so the open task is read again.
    func testASessionInAWorktreeAnswersInTheMainTracker() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let worktree = try Self.worktree(in: project)
        let (fixture, running) = try await Self.start(agentCwd: worktree)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // The feed would publish the revision too, a moment later: without
        // it, only the route's own word can move it.
        await running.daemon.trackerState.feeds[project]?.cancel()
        await Task.yield()
        let revisions = await running.daemon.trackerState.revisions
        let before = try XCTUnwrap(revisions[project])

        let answer = try await running.daemon.handle(
            try Self.agent(.postTask, ["task": .number(1), "text": .string("  Fixed it.\n")]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(answer.type, "tracker_posted")
        XCTAssertEqual(answer.payload["number"], .number(1))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(project + "/.tracker/1-"), folder)
        XCTAssertEqual(answer.payload["entries"], .number(2))
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.entries.count, 2)
        XCTAssertEqual(doc.entries.last?.author, "session tracker")
        XCTAssertEqual(doc.entries.last?.text.trimmingCharacters(in: .whitespacesAndNewlines), "Fixed it.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: worktree + "/.tracker"))
        let later = await running.daemon.trackerState.revisions
        let after = try XCTUnwrap(later[project])
        XCTAssertGreaterThan(after, before)
        await running.runtime.shutdown()
    }

    /// The author is one line `TrackerFormat.parse` reads back: the
    /// session's vendor and id when it has no name, and a name with a line
    /// break or a `·` made one line without it.
    func testASessionWithoutANameSignsWithItsVendorAndId() async throws {
        for (name, author) in [(nil, "session claude 019a1b2c"), ("a·b\nc", "session a b c")] as [(String?, String)] {
            let project = try Self.projectPath()
            defer { Self.removeProject(project) }
            let (fixture, running) = try await Self.start(agentCwd: project, name: name)
            defer { fixture.remove() }
            // No window desk: the write goes through one made for it.
            let earlier = TrackerDesk(project: project, clock: { Self.now }, zone: .current)
            _ = try await earlier.apply(.create)
            _ = try await earlier.apply(.addTask(epic: nil, title: "Fix the login", body: nil, after: nil))
            await running.daemon.runSamplingCycle()

            let answer = try await running.daemon.handle(
                try Self.agent(.postTask, ["task": .number(1), "text": .string("Done.")]),
                context: Self.sessionCaller
            )

            let folder = try XCTUnwrap(answer.payload["folder"]?.text)
            let text = try String(contentsOfFile: folder + "/task.md", encoding: .utf8)
            let doc = TrackerFormat.parse(text)
            XCTAssertEqual(doc.entries.count, 2, text)
            XCTAssertEqual(doc.entries.last?.author, author, text)
            XCTAssertEqual(doc.entries.last?.text.trimmingCharacters(in: .whitespacesAndNewlines), "Done.")
            XCTAssertTrue(text.contains(" · \(author)\n"), text)
            // The sessions' desk, without the window's watch.
            let state = await running.daemon.trackerState
            XCTAssertEqual(Array(state.desks.keys), [project])
            XCTAssertTrue(state.watches.isEmpty)
            XCTAssertTrue(state.revisions.isEmpty)
            await running.runtime.shutdown()
        }
    }

    /// A name is cut to a hundred characters, so the owner's answer, edit
    /// or deletion can name the entry: the window's request takes an author
    /// of at most 1 024 bytes. Characters of many scalars are cut sooner.
    func testALongSessionNameIsCut() throws {
        let long = String(repeating: "x", count: 150)
        let name = LiveHelperDaemon.trackerAuthorName(long, vendor: .claude, sessionID: Self.claudeSession)
        XCTAssertEqual(name, String(repeating: "x", count: 100))
        let heavy = String(repeating: "e" + String(repeating: "\u{301}", count: 20), count: 100)
        let cut = LiveHelperDaemon.trackerAuthorName(heavy, vendor: .claude, sessionID: Self.claudeSession)
        XCTAssertFalse(cut.isEmpty)
        XCTAssertLessThanOrEqual(("session " + cut).utf8.count, 1_024)
        XCTAssertTrue(heavy.hasPrefix(cut))
        // A cut that ends on a space leaves none behind.
        let spaced = String(repeating: "x", count: 99) + " yy"
        XCTAssertEqual(
            LiveHelperDaemon.trackerAuthorName(spaced, vendor: .claude, sessionID: Self.claudeSession),
            String(repeating: "x", count: 99)
        )
        // The window's request names such an entry.
        for author in [name, cut] {
            XCTAssertNoThrow(try Self.change(testTemporaryRoot + "/app", [
                "kind": .string("delete_entry"), "number": .number(1), "entry": .number(0),
                "at": .string("2026-11-21 10:00"), "author": .string("session " + author),
            ]))
        }
    }

    /// A task a live session holds is refused to another; one whose holder
    /// is gone goes to the caller.
    func testTheSecondTakerIsRefusedAndADeadHolderIsTakenOver() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the logout")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let live = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        let dead = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 1, by: live, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 2, by: dead, status: .working, slug: nil, expecting: nil))
        let registry = await running.daemon.sessionRegistry
        XCTAssertTrue(LiveHelperDaemon.isLive(.session(vendor: .codex, sessionID: Self.codexThread), in: registry))

        for request in [
            try Self.agent(.takeTask, ["task": .number(1)]),
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]),
            try Self.agent(.setTask, ["task": .number(1), "status": .string("open")]),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, "tracker_taken", "\(request)")
        }
        let still = try await desk.holder(of: 1)
        XCTAssertEqual(still, "codex \(Self.codexThread)")

        let taken = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(2), "slug": .string("logout")]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(taken.type, "tracker_task_status")
        XCTAssertEqual(taken.payload["number"], .number(2))
        XCTAssertEqual(taken.payload["status"], .string("working"))
        XCTAssertEqual(taken.payload["folder"], .string(project + "/.tracker/2-logout"))
        let holder = try await desk.holder(of: 2)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")
        let doc = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/2-logout/task.md", encoding: .utf8)
        )
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(doc.entries.last?.text.trimmingCharacters(in: .newlines), "taken by tracker")

        // Its own task: review keeps it, open lets it go.
        try await Self.unmark(2, project, running)
        let review = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(2), "status": .string("review")]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(review.payload["status"], .string("review"))
        let kept = try await desk.holder(of: 2)
        XCTAssertEqual(kept, "claude \(Self.claudeSession)")
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(2), "status": .string("open")]),
            context: Self.sessionCaller
        )
        let released = try await desk.holder(of: 2)
        XCTAssertNil(released)
        await running.runtime.shutdown()
    }

    private static let subagentThread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a88"
    private static let subagentScript = process(
        pid: 4_243, parentPID: 4_242, path: "/usr/bin/python3", basename: "python3"
    )

    /// A codex subagent is a thread of its own, but the tracker knows only
    /// the lead's: its writes are the lead's, and the task the lead holds is
    /// not taken from it. A thread that is no one's child is still refused.
    func testACodexSubagentWritesAsItsLead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(
            agentCwd: project, codexThread: Self.codexThread, subagent: true)
        defer { fixture.remove() }
        fixture.codexThreads.set(records: [
            Self.subagentThread: .init(
                cwd: project, isTopLevel: false, parent: Self.codexThread),
            Self.codexThread: .init(cwd: project, isTopLevel: true),
        ])
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let lead = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        try await Self.unmark(1, project, running)
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        let sub = RequestContext(callerIdentity: Self.subagentScript.identity)
            .naming(thread: Self.subagentThread)

        let reviewed = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]), context: sub)

        XCTAssertEqual(reviewed.payload["status"], .string("review"))
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "codex \(Self.codexThread)")

        // The same thread, with the table naming no parent, is a stranger.
        fixture.codexThreads.set(records: [Self.subagentThread: .init(cwd: project, isTopLevel: true)])
        let refused = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.setTask, ["task": .number(1), "status": .string("open")]), context: sub)
        }
        XCTAssertEqual(refused, "tracker_taken")
        await running.runtime.shutdown()
    }

    /// The root is found through at most eight links; a thread the table has
    /// no row for, an unreadable table and a cycle of parents stop the walk
    /// where it stands.
    func testTheRootThreadWalkStopsWhereItShould() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func record(_ parent: String?) -> CodexThreadTable.Record {
            .init(cwd: project, isTopLevel: parent == nil, parent: parent)
        }
        // t0 -> t1 -> ... -> t12.
        var chain: [String: CodexThreadTable.Record] = [:]
        for index in 0..<12 { chain["t\(index)"] = record("t\(index + 1)") }
        chain["t12"] = record(nil)
        fixture.codexThreads.set(records: chain)
        XCTAssertEqual(running.daemon.trackerRootThread("t4"), "t12")
        XCTAssertEqual(running.daemon.trackerRootThread("t0"), "t8")

        fixture.codexThreads.set(records: ["a": record("b"), "b": record("a")])
        let cycled = running.daemon.trackerRootThread("a")
        XCTAssertTrue(["a", "b"].contains(cycled), cycled)

        fixture.codexThreads.set(records: ["a": record("gone")])
        XCTAssertEqual(running.daemon.trackerRootThread("a"), "gone")
        XCTAssertEqual(running.daemon.trackerRootThread("nobody"), "nobody")
        fixture.codexThreads.set(records: nil)
        XCTAssertEqual(running.daemon.trackerRootThread("a"), "a")
        await running.runtime.shutdown()
    }

    /// `/clear` gives the same Claude Code process another session id: what
    /// the old one held in the tracker, a task and an epic, is the new one's,
    /// and what another session holds stays where it is.
    func testClearHandsTheTrackerToTheNewSession() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the logout")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        let other = try XCTUnwrap(index.items.first { $0.title == "Fix the logout" }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(Double(other))]), context: Self.secondCaller)
        let before = await desk.revision

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await running.daemon.runSamplingCycle()

        let first = try await desk.holder(of: 1)
        let lead = try await desk.holder(of: epic)
        let second = try await desk.holder(of: other)
        XCTAssertEqual(first, "claude \(cleared)")
        XCTAssertEqual(lead, "claude \(cleared)")
        XCTAssertEqual(second, "claude \(Self.secondSession)")
        let after = await desk.revision
        XCTAssertGreaterThan(after, before)
        await running.runtime.shutdown()
    }

    /// `/clear` hands the old id on in every tracker the helper has a desk
    /// for, not only in the one of the session's folder: a task of another
    /// project it holds, and one it held there when it closed, name the new
    /// id too (the first review of task 182, finding 3: the other project
    /// kept the old id).
    func testClearHandsTheTrackersOfOtherProjectsOnToo() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let elsewhere = try Self.projectPath()
        defer { Self.removeProject(elsewhere) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.prepared(elsewhere, running, [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("Held there")],
            ["kind": .string("add_task"), "title": .string("Closed there")],
        ])
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let other = try XCTUnwrap(desks[elsewhere])
        let old = "claude \(Self.claudeSession)"
        let session = TrackerAgent(holder: old, author: "tracker")
        for number in [1, 2] {
            _ = try await other.apply(
                .agentStatus(number: number, by: session, status: .working, slug: nil, expecting: nil))
        }
        _ = try await other.apply(.setStatus(number: 2, status: .done, workflow: nil))

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await running.daemon.runSamplingCycle()

        let held = try await other.holder(of: 1)
        XCTAssertEqual(held, "claude \(cleared)")
        let index = await other.index()
        XCTAssertEqual(index.archive?.row(2)?.heldBy, "claude \(cleared)")
        await running.runtime.shutdown()
    }

    /// A restarted helper hands the old id on in every tracker it has had a
    /// desk for, also one it has not opened since the restart: the second
    /// review of task 182, finding 2 (the other project, its desk first
    /// opened after `/clear`, kept the old id, live and in its archive). The
    /// hand-over is made then and there, not kept for the desk's first
    /// opening: the old conversation `/resume`d in another process and
    /// taking a task there keeps it through the next restart. A known
    /// project whose tracker is gone is forgotten.
    func testClearHandsOnInATrackerTheRestartedHelperHasNotOpened() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let elsewhere = try Self.projectPath()
        defer { Self.removeProject(elsewhere) }
        let gone = try Self.projectPath()
        defer { Self.removeProject(gone) }
        let (fixture, first) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: nil),
            pid: Self.secondAgent.identity.pid)
        try await Self.trackerWithATask(gone, first)
        try await Self.prepared(elsewhere, first, [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("Held there")],
            ["kind": .string("add_task"), "title": .string("Closed there")],
            ["kind": .string("add_task"), "title": .string("Taken after")],
        ])
        await first.daemon.runSamplingCycle()
        let old = "claude \(Self.claudeSession)"
        let session = TrackerAgent(holder: old, author: "tracker")
        let made = await first.daemon.trackerState.desks
        let before = try XCTUnwrap(made[elsewhere])
        for number in [1, 2] {
            _ = try await before.apply(
                .agentStatus(number: number, by: session, status: .working, slug: nil, expecting: nil))
        }
        _ = try await before.apply(.setStatus(number: 2, status: .done, workflow: nil))
        await first.runtime.shutdown()

        let second = try await fixture.start()
        await second.daemon.runSamplingCycle()
        let unopened = await second.daemon.trackerState.desks
        XCTAssertNil(unopened[elsewhere], "not opened since the restart")
        try FileManager.default.removeItem(atPath: gone + "/.tracker")
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await second.daemon.runSamplingCycle()

        let other = try await second.daemon.sessionTrackerDesk(project: elsewhere)
        let held = try await other.holder(of: 1)
        XCTAssertEqual(held, "claude \(cleared)")
        let index = await other.index()
        XCTAssertEqual(index.archive?.row(2)?.heldBy, "claude \(cleared)")
        let known = await second.daemon.trackerState.projects
        XCTAssertFalse(known.contains(gone), "its tracker is gone")
        XCTAssertTrue(known.contains(elsewhere))
        // The old conversation resumed in the second process takes task 3.
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.claudeSession),
            pid: Self.secondAgent.identity.pid)
        await second.daemon.runSamplingCycle()
        _ = try await other.apply(
            .agentStatus(number: 3, by: session, status: .working, slug: nil, expecting: nil))
        await second.runtime.shutdown()

        let third = try await fixture.start()
        await third.daemon.runSamplingCycle()
        let again = try await third.daemon.sessionTrackerDesk(project: elsewhere)
        let resumed = try await again.holder(of: 3)
        XCTAssertEqual(resumed, old, "the resumed conversation's own")
        let still = try await again.holder(of: 1)
        XCTAssertEqual(still, "claude \(cleared)")
        let remembered = await third.daemon.trackerState.projects
        XCTAssertFalse(remembered.contains(gone), "forgotten on file too")
        await third.runtime.shutdown()
    }

    /// A project a disk away at `/clear` is not one whose tracker was
    /// removed: it stays known, and once back its tracker names the new id
    /// before anything reads it, live and in its archive, with a desk of
    /// this run or without one. Its tracker was taken for one removed and
    /// forgotten, and back, kept the old id: the third review of task 182,
    /// finding 2. The holder written back carries the process the old id
    /// went on in, as an open tracker's does (task 179): the debt was a bare
    /// pair of ids, and the holder came back with no process.
    func testClearOwesTheHandOverToAProjectADiskAway() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let unopened = try Self.projectPath()
        defer { Self.removeProject(unopened) }
        let opened = try Self.projectPath()
        defer { Self.removeProject(opened) }
        let (fixture, first) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let old = "claude \(Self.claudeSession)"
        let session = TrackerAgent(holder: old, author: "tracker")
        for away in [unopened, opened] {
            try await Self.prepared(away, first, [
                ["kind": .string("create")],
                ["kind": .string("add_task"), "title": .string("Held there")],
                ["kind": .string("add_task"), "title": .string("Closed there")],
            ])
            let desks = await first.daemon.trackerState.desks
            let desk = try XCTUnwrap(desks[away])
            for number in [1, 2] {
                _ = try await desk.apply(
                    .agentStatus(number: number, by: session, status: .working, slug: nil, expecting: nil))
            }
            _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: nil))
        }
        await first.daemon.runSamplingCycle()
        await first.runtime.shutdown()

        let second = try await fixture.start()
        await second.daemon.runSamplingCycle()
        _ = try await second.daemon.sessionTrackerDesk(project: opened).holder(of: 1)
        let unplugged = await second.daemon.trackerState.desks
        XCTAssertNil(unplugged[unopened], "not opened since the restart")
        func folder(_ project: String) -> String { (project as NSString).deletingLastPathComponent }
        for away in [unopened, opened] {
            try FileManager.default.moveItem(atPath: folder(away), toPath: folder(away) + "-away")
        }
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await second.daemon.runSamplingCycle()
        let known = await second.daemon.trackerState.projects
        XCTAssertTrue(known.contains(unopened), "a disk away, not removed")
        XCTAssertTrue(known.contains(opened))
        for away in [unopened, opened] {
            try FileManager.default.moveItem(atPath: folder(away) + "-away", toPath: folder(away))
        }

        for back in [unopened, opened] {
            let desk = try await second.daemon.sessionTrackerDesk(project: back)
            let held = try await desk.holder(of: 1)
            XCTAssertEqual(held, "claude \(cleared)", back)
            let index = await desk.index()
            XCTAssertEqual(index.archive?.row(2)?.heldBy, "claude \(cleared)", back)
            let process = index.items.first { $0.number == 1 }?.sessionProcess
            XCTAssertEqual(process?.pid, 4_141, back)
        }
        await second.runtime.shutdown()
    }

    /// `/clear` readies no tracker it has nothing to hand over in: a known
    /// project with no desk whose tracker does not name the old id keeps
    /// what is uncommitted in it, and gets no desk. It was readied, which
    /// committed a file left in it, and its desk stayed in the cycle's
    /// rounds: the third review of task 182, finding 3.
    func testClearReadiesNoTrackerThatDoesNotNameTheOldId() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let (fixture, first) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, first)
        await first.daemon.runSamplingCycle()
        await first.runtime.shutdown()

        let second = try await fixture.start()
        await second.daemon.runSamplingCycle()
        let root = other + "/.tracker"
        try "Not yet.\n".write(toFile: root + "/stray.md", atomically: true, encoding: .utf8)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await second.daemon.runSamplingCycle()

        let desks = await second.daemon.trackerState.desks
        XCTAssertNil(desks[other], "no desk made for nothing to hand over")
        XCTAssertNil(TrackerHistory.show(root, revision: "HEAD", path: "stray.md"), "left uncommitted")
        let known = await second.daemon.trackerState.projects
        XCTAssertTrue(known.contains(other))
        await second.runtime.shutdown()
    }

    /// The projects written while the database is not there, failing over
    /// or never opened, are written once it is: they were taken for written,
    /// and the list stayed empty after the database came back, so that a
    /// `/clear` after the next restart did not hand on in them: the third
    /// review of task 182, finding 4.
    func testTrackerProjectsTheDatabaseMissedAreWrittenOnceItIsBack() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let mode = PersistenceMode(generation: 1, clock: { Date() })
        await running.daemon.restoreTrackerProjects(from: mode)
        _ = try await running.daemon.sessionTrackerDesk(project: project)
        await running.daemon.writeTrackerProjects(to: mode)

        let store = try await PersistentPersistence.open(at: fixture.root.appendingPathComponent("back.sqlite"))
        let installed = await mode.install(store, generation: 1)
        XCTAssertTrue(installed)
        await running.daemon.writeTrackerProjects(to: mode)
        let kept = try await store.trackerProjects()
        XCTAssertTrue(kept.contains(project))
        await mode.shutdown()
        await running.runtime.shutdown()
    }

    /// The tracker follows `/clear` from the old id to the new one only while
    /// the old id names no session: the old conversation resumed in another
    /// process takes a task for itself, not for the session that cleared.
    func testAnIdHandedOnAndResumedElsewhereHoldsForItself() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: nil),
            pid: Self.secondAgent.identity.pid)
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await running.daemon.runSamplingCycle()
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.claudeSession),
            pid: Self.secondAgent.identity.pid)
        await running.daemon.runSamplingCycle()

        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.secondCaller)

        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// A note waits under the id the session had when it was left, and
    /// `/clear` gives the session another: the cycle that renames its task
    /// takes the note along. A note told to the old id after that, an event
    /// the window did not print and the helper tells once its patience is
    /// over, is for the session's process: its calls take it under the new
    /// id, and a call under the old one from another process — the
    /// conversation `/resume`d there — does not (tool/event_model, world
    /// clear; task 179).
    func testANoteToAnIdTheSessionClearedFromGoesToItsNewId() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let old = "claude \(Self.claudeSession)"
        let own = Self.agent.identity
        await running.daemon.tellTrackerEvents([
            TrackerStageEvent(id: "1-1", number: 1, session: old, text: "[event 1-1] returned", process: own),
        ])

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await running.daemon.runSamplingCycle()
        await running.daemon.tellTrackerEvents([
            TrackerStageEvent(id: "1-2", number: 1, session: old, text: "[event 1-2] mode auto", process: own),
        ])

        let resumed = await Self.notice(running, from: Self.secondAgent.identity)
        let waiting = await Self.notice(running, session: cleared, from: own)
        XCTAssertNil(resumed)
        XCTAssertEqual(waiting, "[event 1-1] returned\n\n[event 1-2] mode auto")
        let left = await Self.notice(running)
        XCTAssertNil(left)
        await running.runtime.shutdown()
    }

    /// Within the cycle that sees `/clear`, between the registry hearing the
    /// new id and the tracker following it, the old id is still live: the
    /// session asking for its own epic under its new id is that holder, not
    /// another one, and takes it; another session is still refused
    /// (tool/tracker_model, NoOwnRefusal).
    func testTheNewIdTakesItsOwnEpicBeforeTheTrackerFollowsIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)

        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                gate.entered.wait()
                listing.resume()
            }
        }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        let stranger = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.secondCaller)
        }
        let own = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        }
        let during = try await desk.holder(of: epic)
        gate.open.signal()
        await cycle.value

        XCTAssertEqual(stranger, "tracker_taken")
        XCTAssertNil(own)
        // The process's own under either id: the name is the cycle's to
        // change (task 179).
        XCTAssertEqual(during, "claude \(Self.claudeSession)")
        let after = try await desk.holder(of: epic)
        XCTAssertEqual(after, "claude \(cleared)")
        await running.runtime.shutdown()
    }

    /// Within the cycle that sees `/clear`, the session moving a task into
    /// the epic it leads under its old id hears no note of its own move;
    /// the task's holder does (task 106, review finding 3).
    func testTheMoverUnderItsNewIdHearsNothingOfItsMove() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        let task = try XCTUnwrap(index.items.first { !$0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: task, by: second, status: .working, slug: nil, expecting: nil))
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)

        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        defer { gate.open.signal() }
        let cycle = Task { await running.daemon.runSamplingCycle() }
        let entered = await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                listing.resume(returning: gate.entered.wait(timeout: .now() + 5) == .success)
            }
        }
        guard entered else { return XCTFail("the cycle did not list the jobs") }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        let lead = try await desk.holder(of: epic)
        XCTAssertEqual(lead, "claude \(Self.claudeSession)", "the tracker has not followed yet")
        _ = try await Self.move(task, into: epic, running)
        gate.open.signal()
        await cycle.value

        let toHolder = await Self.notice(running, session: Self.secondSession)
        let toOld = await Self.notice(running)
        let toNew = await Self.notice(running, session: cleared)
        XCTAssertEqual(toHolder, "Saqlume: session tracker moved task \(task) \"Fix the login\" into epic \(epic) \"Auth\".")
        XCTAssertNil(toOld)
        XCTAssertNil(toNew)
        await running.runtime.shutdown()
    }

    /// The owner's words to the session that leads an epic go into the
    /// epic's feed, read; a line the window typed, a command, and another
    /// session's words do not. Words to a session that holds a task go into
    /// the task's feed.
    func testTheOwnersPromptsToTheLeadGoIntoItsEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.secondCaller)
        func say(_ prompt: String, _ session: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: session,
                cwdBasename: "project", timestamp: Self.now, prompt: prompt
            )), context: .unknown)
        }
        let before = try await desk.task(epic).entries.count

        try await say("<pasted_content id=\"1\">\nсделай шапку\n</pasted_content id=\"1\">", Self.claudeSession)

        var view = try await desk.task(epic)
        XCTAssertEqual(view.entries.count, before + 1)
        XCTAssertEqual(view.entries.last?.author, "owner")
        XCTAssertEqual(view.entries.last?.text, "сделай шапку\n")
        XCTAssertEqual(view.read, view.entries.count)

        // The lines the window types, as `TrackerBook` marks them.
        for prompt in [
            "Saqlume: The owner commented on task 1 “Login”. Read the comment with describe_tracker, task 1.",
            "Saqlume: Владелец прокомментировал задачу 1 «Login». Прочти комментарий через describe_tracker, task 1.",
            // An event the window prints (task 7 of the stages plan).
            "[event 1-2] Saqlume: the owner accepted stage \"Requirements\" of task 1 \"Login\": go on "
                + "to the next stage with set_stage.",
            "/clear", "/review now", "!ls",
        ] {
            try await say(prompt, Self.claudeSession)
        }
        try await say("это задаче", Self.secondSession)
        view = try await desk.task(epic)
        XCTAssertEqual(view.entries.count, before + 1)

        // A path is words, not a command.
        try await say("/Users/owner/plan.md — вот план", Self.claudeSession)
        view = try await desk.task(epic)
        XCTAssertEqual(view.entries.count, before + 2)
        XCTAssertEqual(view.entries.last?.text, "/Users/owner/plan.md — вот план\n")
        let task = try await desk.task(1)
        XCTAssertEqual(task.entries.last?.author, "owner")
        XCTAssertEqual(task.entries.last?.text, "это задаче\n")
        XCTAssertFalse(task.entries.contains { $0.text.contains("вот план") })
        await running.runtime.shutdown()
    }

    /// The pictures sent with the owner's words go into every feed the
    /// words go to, a copy in each, and those of a command into none (task
    /// 401).
    func testThePicturesOfAPromptGoWhereItsWordsGo() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let shot = project + "/shot.png"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: shot))
        func say(_ prompt: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: "project", timestamp: Self.now, prompt: prompt, pictures: [shot]
            )), context: .unknown)
        }

        try await say("/review [Image #1]")
        try await say("глянь [Image #1]")

        for number in [epic, 1] {
            let view = try await desk.task(number)
            XCTAssertEqual(view.entries.last?.text, "глянь [Image #1]\n\n![](img-1.png)\n", "#\(number)")
            let found = await desk.index().item(number)?.folder
            let folder = project + "/.tracker/" + (try XCTUnwrap(found))
            XCTAssertEqual(
                FileManager.default.contents(atPath: folder + "/img-1.png"), Data([1, 2, 3]), "#\(number)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/img-2.png"), "#\(number)")
        }
        await running.runtime.shutdown()
    }

    /// The owner's words naming a task of an epic that another session
    /// holds, typed into the lead's console or commented on the epic, stay
    /// in the epic's feed, where they count for the task, and the task's
    /// live holder is told to read them there; they go into no feed of the
    /// lead's own task either. Words naming no task tell nobody (task 63).
    func testTheOwnersWordsInAnEpicNamingATaskTellItsHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let opened = await desk.index()
        let epic = try XCTUnwrap(opened.items.first { $0.isEpic }?.number)
        _ = try await desk.apply(.place(number: 1, epic: epic, after: nil))
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.secondCaller)
        _ = await Self.notice(running, session: Self.secondSession)
        // A task of the lead's own outside the epic.
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Other")]),
            context: Self.windowCaller)
        let added = await desk.index()
        let own = try XCTUnwrap(added.items.first { $0.title == "Other" }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(Double(own))]), context: Self.sessionCaller)
        let before = try await desk.task(1).entries.count
        let ownBefore = try await desk.task(own).entries.count

        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: Self.now, prompt: "#1 принимаю"
        )), context: .unknown)

        let view = try await desk.task(epic)
        XCTAssertEqual(view.entries.last?.text, "#1 принимаю\n")
        let feed = try await desk.task(1).entries.count
        XCTAssertEqual(feed, before, "no copy in the task's feed")
        let ownFeed = try await desk.task(own).entries.count
        XCTAssertEqual(ownFeed, ownBefore, "words naming a task of the epic are no word on the lead's own")
        var note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            note, "Saqlume: the owner named task 1 \"Fix the login\" in words to the lead of epic \(epic). "
                + "Read it with describe_tracker, epic \(epic).")

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("#1 годится"),
        ])
        note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            note, "Saqlume: the owner named task 1 \"Fix the login\" in a comment on epic \(epic). "
                + "Read it with describe_tracker, epic \(epic).")

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("Годится."),
        ])
        note = await Self.notice(running, session: Self.secondSession)
        XCTAssertNil(note, "words naming no task")

        // On review, the epic's one task has the words naming none, and its
        // holder hears so (the codex review of task 65, finding 3).
        try await Self.unmark(1, project, running)
        let handed = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]),
            context: Self.secondCaller)
        XCTAssertEqual(handed.payload["status"], .string("review"))
        _ = await Self.notice(running, session: Self.secondSession)
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("Годится."),
        ])
        note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            note, "Saqlume: the owner's words in a comment on epic \(epic), naming no task, are said to "
                + "task 1 \"Fix the login\", the epic's one task on review. "
                + "Read it with describe_tracker, epic \(epic).")
        // A line naming another task beside them (the codex review of task
        // 170, round 4).
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("Годится.\nглянь #143"),
        ])
        note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            note, "Saqlume: the owner's words in a comment on epic \(epic), naming no task, are said to "
                + "task 1 \"Fix the login\", the epic's one task on review. "
                + "Read it with describe_tracker, epic \(epic).")

        // The epic waiting at its gate as well: a comment naming none is
        // said to neither, and its holder hears nothing. Words in the lead's
        // console go to the epic: the task another live session holds is
        // none the lead may close (task 213).
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("plan")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(Double(epic)), "status": .string("review")]),
            context: Self.sessionCaller)
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("Годится."),
        ])
        note = await Self.notice(running, session: Self.secondSession)
        XCTAssertNil(note, "the epic at its gate and its task on review")
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: Self.now, prompt: "Годится, принимаю"
        )), context: .unknown)
        let said = try await desk.task(epic)
        XCTAssertEqual(said.entries.last?.text, "Годится, принимаю\n")
        let current = await desk.index()
        let file = try XCTUnwrap(current.item(epic)?.folder)
        let addressed = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/" + file + "/epic.md", encoding: .utf8)).addressed
        XCTAssertEqual(addressed[said.entries.count - 2], 0, "the comment")
        XCTAssertEqual(addressed[said.entries.count - 1], epic, "the lead's console")
        await running.runtime.shutdown()
    }

    /// The lead opening the epic's gate again for rework says so, as a
    /// task's holder does (task 269): the card of the stage counts the
    /// rework and the words that asked it (codex review of task 322,
    /// finding 13).
    func testTheLeadsReworkAtTheEpicsGateIsNamed() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let opened = await desk.index()
        let epic = try XCTUnwrap(opened.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("plan")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(Double(epic)), "status": .string("review")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(
                .setStage, ["epic": .number(Double(epic)), "stage": .string("plan"), "rework": .bool(true)]),
            context: Self.sessionCaller)
        let view = try await desk.task(epic)
        let notes = view.entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .newlines)
        }
        XCTAssertTrue(notes.last?.hasPrefix("review withdrawn for rework by ") == true, "\(notes)")
        await running.runtime.shutdown()
    }

    /// The owner's words in the lead's console while the epic waits at its
    /// gate, and no task of it on review, are said to the epic: they land
    /// in its feed, and the lead's set_stage on passes the gate on them
    /// (task 213). The epic's set_task review names the word that accepts.
    func testTheOwnersWordsInTheLeadsConsolePassTheEpicsGate() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let opened = await desk.index()
        let epic = try XCTUnwrap(opened.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("plan")]),
            context: Self.sessionCaller)
        let handed = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(Double(epic)), "status": .string("review")]),
            context: Self.sessionCaller)
        // No task of it on review: the bare word is the epic's.
        let language = await running.daemon.trackerLanguage()()
        XCTAssertEqual(
            handed.payload["accept_word"],
            .string(language == .ru ? "#\(epic) план принимаю" : "#\(epic) accept plan"))
        let held = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("work")]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(held, "tracker_gate")

        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: Self.now, prompt: "Plan fine, accept plan"
        )), context: .unknown)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("work")]),
            context: Self.sessionCaller)
        let view = try await desk.task(epic)
        let notes = view.entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .newlines)
        }
        XCTAssertEqual(notes.suffix(2), [
            "stage plan accepted by tracker on the owner's word: Plan fine, accept plan",
            "stage work by tracker",
        ])
        await running.runtime.shutdown()
    }

    /// Words naming no task in the lead's console, through its
    /// `UserPromptSubmit`, while the epic waits at a gate its words pass
    /// and a task of it nobody holds waits on review, go to neither: the
    /// owner names the one they mean (the review of task 213, Minor-4).
    func testTheLeadsConsoleWordsGoToNeitherTheEpicAtAGateNorItsTaskOnReview() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithItsTaskOnReview(project, running, fixture)
        let task = await desk.index().item(2)
        XCTAssertEqual(task?.status, .review)
        XCTAssertNil(task?.session, "nobody holds the task")
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(1), "stage": .string("plan")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("review")]),
            context: Self.sessionCaller)
        try await Self.ownerAsked(running, "accept")
        let whom = try Self.lastAddressed(project, epic: await desk.index().item(1))
        XCTAssertEqual(whom, 0, "the epic at its plan and its task on review")
        await running.runtime.shutdown()
    }

    /// The epic's set_task review at a gate its words pass, while a task of
    /// it waits on review, names the word with the epic's number, as the
    /// window asks for it (`byNumber`): bare, it would go to neither (the
    /// review of task 213, round 2, Minor-2).
    func testAnEpicsAcceptWordNamesItWhileItsTaskIsOnReview() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithItsTaskOnReview(project, running, fixture)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(1), "stage": .string("plan")]),
            context: Self.sessionCaller)
        let handed = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("review")]),
            context: Self.sessionCaller)
        let language = await running.daemon.trackerLanguage()()
        XCTAssertEqual(handed.payload["accept_word"], .string(language == .ru ? "#1 план принимаю" : "#1 accept plan"))
        await running.runtime.shutdown()
    }

    /// The word accept_word names with the epic's number, said in the
    /// lead's console while a task of the epic waits on review, passes the
    /// epic's gate.
    func testAnEpicsNumberedAcceptWordPassesItsGate() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithItsTaskOnReview(project, running, fixture)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(1), "stage": .string("plan")]),
            context: Self.sessionCaller)
        let handed = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("review")]),
            context: Self.sessionCaller)
        guard case let .string(word)? = handed.payload["accept_word"] else {
            return XCTFail("no accept_word: \(handed.payload)")
        }
        try await Self.ownerAsked(running, word)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(1), "stage": .string("work")]),
            context: Self.sessionCaller)
        let epic = await desk.index().item(1)
        XCTAssertEqual(epic?.stage, "work")
        await running.runtime.shutdown()
    }

    /// On the epic's last stage words naming no task in the lead's console
    /// and a comment on the epic go to its one task on review (the review
    /// of task 213, P2-1). Since task 233 the owner's words there are their
    /// verdict on the epic too: words naming none go to the one whose gate
    /// they accept by their form (the first review of task 233), «accept
    /// task» to the task, which the lead then closes, «accept epic» to the
    /// epic, and words fitting neither, or both, to neither.
    func testTheOwnersWordsGoByTheirFormWhileTheEpicWaitsOnItsLastStage() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithItsTaskOnReview(project, running, fixture)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["epic": .number(1), "stage": .string("plan")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("review")]),
            context: Self.sessionCaller)
        let waiting = await desk.index()
        let wait = try XCTUnwrap(waiting.item(1)?.waitSince)
        _ = try await desk.apply(.acceptStage(number: 1, stage: "plan", since: wait))
        for stage in ["work", "summary"] {
            _ = try await running.daemon.handle(
                try Self.agent(.setStage, ["epic": .number(1), "stage": .string(stage)]),
                context: Self.sessionCaller)
        }
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("review")]),
            context: Self.sessionCaller)
        let atLast = await desk.index()
        XCTAssertEqual(atLast.item(1)?.atGate, "summary")
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Fine."),
        ])
        var whom = try Self.lastAddressed(project, epic: await desk.index().item(1))
        XCTAssertEqual(whom, 0, "a comment accepting neither")
        try await Self.ownerAsked(running, "Fine, accept")
        whom = try Self.lastAddressed(project, epic: await desk.index().item(1))
        XCTAssertEqual(whom, 0, "words accepting both")
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Good, accept epic"),
        ])
        whom = try Self.lastAddressed(project, epic: await desk.index().item(1))
        XCTAssertEqual(whom, 1, "a comment accepting the epic")
        try await Self.ownerAsked(running, "Fine, accept task")
        whom = try Self.lastAddressed(project, epic: await desk.index().item(1))
        XCTAssertEqual(whom, 2, "the lead's console")
        let done = await RequestRouter(runtimeHandler: running.daemon).handle(
            RequestEnvelope(
                requestID: "req-213", type: "set_task", payload: ["task": .number(2), "status": .string("done")]),
            context: Self.sessionCaller)
        XCTAssertNil(done.error)
        await running.runtime.shutdown()
    }

    /// Epic 1 "Payments", which the session `claude` leads, with its task 2
    /// "Refunds", from before the stages, that the lead handed over and
    /// nobody holds; the clock a minute on, so that the owner's words come
    /// after the handing over. The project's desk.
    private static func epicWithItsTaskOnReview(
        _ project: String, _ running: RunningDaemon, _ fixture: DaemonFixture
    ) async throws -> TrackerDesk {
        let desk = try await epicWithATask(project, running)
        try await unmark(2, project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(try agent(.takeTask, ["epic": .number(1)]), context: sessionCaller)
        _ = try await desk.apply(.setStatus(number: 2, status: .working))
        _ = try await running.daemon.handle(
            try agent(.setTask, ["task": .number(2), "status": .string("review")]), context: sessionCaller)
        fixture.clock.advance(by: 61)
        return desk
    }

    /// Whom the last entry of the feed of [epic] of [project] was said to
    /// (`addressed`).
    private static func lastAddressed(_ project: String, epic: TrackerItem?) throws -> Int? {
        let file = try XCTUnwrap(epic?.folder)
        let doc = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/" + file + "/epic.md", encoding: .utf8))
        return doc.addressed[doc.entries.count - 1]
    }

    /// «#1 и #3 принимаю» in the console of a session that holds tasks 1, 2
    /// and 3 for review goes into the feeds of 1 and 3, and the session
    /// closes those two; 2 stays the owner's to close. Words that name none
    /// of its tasks go into all of them, a task of an epic another session
    /// leads among them. A task of an epic the session leads has the words
    /// in the epic's feed, not its own, and words naming it go into none of
    /// the others. Task 58.
    func testTheOwnersApprovalInTheConsoleLetsTheSessionCloseTheTasksItNames() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        for title in ["Fix the logout", "Fix the signup"] {
            try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string(title)])
        }
        for (epic, task) in [("Auth", "Receipts"), ("Billing", "Invoices")] {
            try await Self.owner(project, running, ["kind": .string("add_epic"), "title": .string(epic)], delivered: nil)
            let index = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
            let number = try Self.items(index).count
            try await Self.owner(
                project, running,
                ["kind": .string("add_task"), "title": .string(task), "epic": .number(Double(number))])
        }
        await running.daemon.runSamplingCycle()
        for number in [1, 2, 3, 5, 7] { try await Self.unmark(number, project, running) }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let titles = await desk.index().items.sorted { $0.number < $1.number }.map { "\($0.number) \($0.title)" }
        XCTAssertEqual(titles, ["1 Fix the login", "2 Fix the logout", "3 Fix the signup", "4 Auth",
                                "5 Receipts", "6 Billing", "7 Invoices"])
        for target in [["task": JSONValue.number(1)], ["task": .number(2)], ["task": .number(3)],
                       ["epic": .number(4)], ["task": .number(5)], ["task": .number(7)]] {
            _ = try await running.daemon.handle(try Self.agent(.takeTask, target), context: Self.sessionCaller)
        }
        func say(_ prompt: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: "project", timestamp: Self.now, prompt: prompt
            )), context: .unknown)
        }
        func owners(_ number: Int) async throws -> [String] {
            try await desk.task(number).entries.filter { $0.author == "owner" }.map(\.text)
        }

        // Words that name no task it holds go into every one of them.
        try await say("посмотри, как сделано в #9")
        let look = "посмотри, как сделано в #9\n"
        for number in [1, 2, 3, 4, 7] {
            let said = try await owners(number)
            XCTAssertEqual(said, [look], "#\(number)")
        }
        let untold = try await owners(5)
        XCTAssertEqual(untold, [], "a task of the epic it leads")

        for number in [1, 2, 3, 5] {
            _ = try await running.daemon.handle(
                try Self.agent(.setTask, ["task": .number(Double(number)), "status": .string("review")]),
                context: Self.sessionCaller)
        }
        try await say("C#2 потом, а #1 и #3 видно на [Image #2], accept tasks")

        let words = "C#2 потом, а #1 и #3 видно на [Image #2], accept tasks\n"
        for number in [1, 3, 4] {
            let said = try await owners(number)
            XCTAssertEqual(said, [look, words], "#\(number)")
        }
        for number in [2, 7] {
            let said = try await owners(number)
            XCTAssertEqual(said, [look], "#\(number)")
        }
        for number in [1, 3] {
            let closed = try await running.daemon.handle(
                try Self.agent(.setTask, [
                    "task": .number(Double(number)), "status": .string("done"),
                ]),
                context: Self.sessionCaller)
            XCTAssertEqual(closed.payload["status"], .string("done"), "#\(number)")
        }
        let refused = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.setTask, ["task": .number(2), "status": .string("done")]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(refused, "owner_only")

        // Words on a task of the epic it leads are no word on the others.
        try await say("#5 принимаю")
        let epic = try await owners(4)
        XCTAssertEqual(epic.last, "#5 принимаю\n")
        for number in [2, 5, 7] {
            let said = try await owners(number)
            XCTAssertFalse(said.contains("#5 принимаю\n"), "#\(number)")
        }
        await running.runtime.shutdown()
    }

    /// The task numbers in the owner's words, as the window links them.
    func testTheOwnersWordsNameTasksAsTheWindowLinksThem() {
        func named(_ words: String) -> Set<Int> { TrackerDesk.namedTasks(in: words) }
        XCTAssertEqual(named("#48 принимаю"), [48])
        XCTAssertEqual(named("(#45), #46. и «#47»"), [45, 46, 47])
        XCTAssertEqual(named("C#2, #48abc, /#3, ##4, &#5, #045, #0"), [])
        XCTAssertEqual(named("принимаю, видно на [Image #1]"), [])
        XCTAssertEqual(named("в `git show #12` и ```\n#13\n``` нет номера"), [])
        XCTAssertEqual(named("#1234567890"), [])
        XCTAssertEqual(named("#123456789"), [123_456_789])
    }

    /// A Codex subagent's thread is told its task by its lead: those are
    /// not the owner's words, and the lead's epic does not get them. The
    /// lead's own thread does.
    func testACodexSubagentsPromptStaysOutOfTheLeadsEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(
            agentCwd: project, codexThread: Self.codexThread, subagent: true)
        defer { fixture.remove() }
        fixture.codexThreads.set(records: [
            Self.subagentThread: .init(
                cwd: project, isTopLevel: false, parent: Self.codexThread),
            Self.codexThread: .init(cwd: project, isTopLevel: true),
        ])
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        _ = try await desk.apply(.addEpic(title: "Auth", after: nil))
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        let lead = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session lead")
        _ = try await desk.apply(.agentStatus(number: epic, by: lead, status: .working, slug: nil, expecting: nil))
        func say(_ prompt: String, _ thread: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: thread,
                cwdBasename: "project", timestamp: Self.now, prompt: prompt
            )), context: .unknown)
        }
        let before = try await desk.task(epic).entries.count

        try await say("Проверь вход по паролю", Self.subagentThread)
        try await say("сделай шапку", Self.codexThread)

        let view = try await desk.task(epic)
        XCTAssertEqual(view.entries.count, before + 1)
        XCTAssertEqual(view.entries.last?.text, "сделай шапку\n")
        await running.runtime.shutdown()
    }

    /// A helper that has no desk for the lead's project yet, as after its
    /// restart, finds it by the session's folder.
    func testTheOwnersPromptFindsTheLeadsProjectByItsFolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let earlier = TrackerDesk(project: project, clock: { Self.now }, zone: .current)
        _ = try await earlier.apply(.create)
        _ = try await earlier.apply(.addEpic(title: "Auth", after: nil))
        _ = try await earlier.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: "claude \(Self.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()
        let known = await running.daemon.trackerState.desks
        XCTAssertNil(known[project])

        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: Self.now, prompt: "сделай шапку"
        )), context: .unknown)

        let view = try await earlier.task(1)
        XCTAssertEqual(view.entries.last?.author, "owner")
        XCTAssertEqual(view.entries.last?.text, "сделай шапку\n")
        await running.runtime.shutdown()
    }

    /// Two sessions write at once into a project the window has not opened:
    /// one desk serves both, so one take wins and the other is refused, and
    /// both posts land.
    func testTwoSessionsAtOnceShareOneDesk() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let earlier = TrackerDesk(project: project, clock: { Self.now }, zone: .current)
        _ = try await earlier.apply(.create)
        let rounds = 8
        for number in 1...rounds {
            _ = try await earlier.apply(.addTask(epic: nil, title: "Task \(number)", body: nil, after: nil))
        }
        await running.daemon.runSamplingCycle()
        let daemon = running.daemon

        for number in 1...rounds {
            let take = try Self.agent(.takeTask, ["task": .number(Double(number))])
            async let first = Self.failureCode { try await daemon.handle(take, context: Self.sessionCaller) }
            async let second = Self.failureCode { try await daemon.handle(take, context: Self.secondCaller) }
            let codes = await [first, second]
            XCTAssertEqual(codes.filter { $0 == nil }.count, 1, "task \(number): \(codes)")
            XCTAssertEqual(codes.filter { $0 == "tracker_taken" }.count, 1, "task \(number): \(codes)")

            let post = try Self.agent(.postTask, ["task": .number(Double(number)), "text": .string("Here.")])
            async let one = Self.failureCode { try await daemon.handle(post, context: Self.sessionCaller) }
            async let two = Self.failureCode { try await daemon.handle(post, context: Self.secondCaller) }
            let posted = await [one, two]
            XCTAssertEqual(posted, [nil, nil], "task \(number)")
            let folder = try XCTUnwrap(
                try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker")
                    .first { $0.hasPrefix("\(number)-") }
            )
            let doc = TrackerFormat.parse(
                try String(contentsOfFile: project + "/.tracker/" + folder + "/task.md", encoding: .utf8)
            )
            // created, taken by the winner, and the two posts.
            XCTAssertEqual(doc.entries.count, 4, "task \(number): \(doc.entries.map(\.author))")
            XCTAssertEqual(
                Set(doc.entries.suffix(2).map(\.author)), ["session tracker", "session second"], "task \(number)"
            )
        }
        let state = await running.daemon.trackerState
        XCTAssertEqual(state.desks.count, 1)
        XCTAssertTrue(state.watches.isEmpty)
        XCTAssertTrue(state.revisions.isEmpty)
        await running.runtime.shutdown()
    }

    /// The owner hands over a task a live session holds by setting it open,
    /// as the `taken` refusal tells the other session to ask; the owner's
    /// other statuses leave the holder in place.
    func testTheOwnerHandsOverAHeldTaskBySettingItOpen() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let take = try Self.agent(.takeTask, ["task": .number(1)])
        _ = try await running.daemon.handle(take, context: Self.sessionCaller)
        func owner(_ status: String) async throws {
            _ = try await running.daemon.handle(
                try Self.change(project, ["kind": .string("set_status"), "number": .number(1), "status": .string(status)]),
                context: Self.windowCaller
            )
        }

        try await owner("review")
        XCTAssertEqual(TrackerFormat.parse(try Self.taskFile(project)).session, "claude \(Self.claudeSession)")
        let refused = await Self.failureCode { try await running.daemon.handle(take, context: Self.secondCaller) }
        XCTAssertEqual(refused, "tracker_taken")

        try await owner("open")
        XCTAssertNil(TrackerFormat.parse(try Self.taskFile(project)).session)
        let taken = await Self.failureCode { try await running.daemon.handle(take, context: Self.secondCaller) }
        XCTAssertNil(taken)
        XCTAssertEqual(TrackerFormat.parse(try Self.taskFile(project)).session, "claude \(Self.secondSession)")
        await running.runtime.shutdown()
    }

    /// The window's first question takes the desk the sessions made: the
    /// same actor, now with a watch and a feed, read anew, so an edit made
    /// while nothing watched is in the window's list.
    func testTheWindowTakesTheDeskTheSessionsMade() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let outside = TrackerDesk(project: project, clock: { Self.now }, zone: .current)
        _ = try await outside.apply(.create)
        _ = try await outside.apply(.addTask(epic: nil, title: "Fix the login", body: nil, after: nil))
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.postTask, ["task": .number(1), "text": .string("On it.")]), context: Self.sessionCaller
        )
        let before = await running.daemon.trackerState
        let made = try XCTUnwrap(before.desks[project])
        XCTAssertNil(before.watches[project])
        _ = try await outside.apply(.addTask(epic: nil, title: "Fix the logout", body: nil, after: nil))

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)

        let state = await running.daemon.trackerState
        XCTAssertTrue(state.desks[project] === made)
        XCTAssertNotNil(state.watches[project])
        XCTAssertNotNil(state.feeds[project])
        XCTAssertEqual(try Self.items(listed).count, 2)
        let revision = try Self.revision(listed)
        let deskRevision = await made.revision
        XCTAssertEqual(revision, deskRevision)
        XCTAssertGreaterThan(revision, 0)
        await running.runtime.shutdown()
    }

    /// A file is copied only from inside the project, `.tracker/` aside;
    /// a link is followed only as far as the project.
    func testPutFileCopiesOnlyFromTheProject() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let worktree = try Self.worktree(in: project)
        let (fixture, running) = try await Self.start(agentCwd: worktree)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let outside = (project as NSString).deletingLastPathComponent + "/outside.txt"
        try "outside\n".write(toFile: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: project + "/out-link.txt", withDestinationPath: outside)
        let inside = worktree + "/report.txt"
        try "the report\n".write(toFile: inside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: project + "/in-link.txt", withDestinationPath: inside)
        let wip = project + "/.git/wip"
        try FileManager.default.createDirectory(atPath: wip, withIntermediateDirectories: true)
        try "a log\n".write(toFile: wip + "/2026-11-21-run.log", atomically: true, encoding: .utf8)
        let folder = try XCTUnwrap(
            try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").first { $0.hasPrefix("1-") }
        )
        let task = project + "/.tracker/" + folder

        for (path, name, code) in [
            (outside, "outside.txt", "tracker_file_outside"),
            (project + "/out-link.txt", "out-link.txt", "tracker_file_outside"),
            (project + "/.tracker/notes.md", "notes.txt", "tracker_file_outside"),
            (task + "/task.md", "copy.md", "tracker_file_outside"),
            (project + "/missing.txt", "missing.txt", "tracker_not_a_file"),
            (worktree, "worktree", "tracker_not_a_file"),
            (inside, "../x", "tracker_bad_file_name"),
            (inside, "task.md", "tracker_bad_file_name"),
            (inside, "img-3.png", "tracker_bad_file_name"),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.putFile, ["task": .number(1), "name": .string(name), "path": .string(path)]),
                    context: Self.sessionCaller
                )
            }
            XCTAssertEqual(failed, code, path)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: task), ["task.md"])
        // A path that leads nowhere is said to be so, not a folder or a
        // link, and the path is not said back.
        XCTAssertThrowsError(try LiveHelperDaemon.projectFile(project + "/missing.txt", in: project)) { error in
            let message = (error as? TrackerRefusal)?.routeFailureMessage ?? "\(error)"
            XCTAssertTrue(message.hasPrefix("No such file"), message)
            XCTAssertFalse(message.contains("missing.txt"), message)
        }

        for (path, name, content) in [
            (inside, "report.txt", "the report\n"),
            (project + "/in-link.txt", "linked.txt", "the report\n"),
            (wip + "/2026-11-21-run.log", "run.log", "a log\n"),
        ] {
            let answer = try await running.daemon.handle(
                try Self.agent(.putFile, ["task": .number(1), "name": .string(name), "path": .string(path)]),
                context: Self.sessionCaller
            )
            XCTAssertEqual(answer.type, "tracker_file_put")
            XCTAssertEqual(answer.payload["number"], .number(1))
            XCTAssertEqual(answer.payload["path"], .string(task + "/" + name))
            XCTAssertEqual(try String(contentsOfFile: task + "/" + name, encoding: .utf8), content)
        }

        let text = try await running.daemon.handle(
            try Self.agent(.putFile, [
                "task": .number(1), "name": .string("report.txt"), "text": .string("again\n"), "note": .bool(false),
            ]),
            context: Self.sessionCaller
        )
        // The session's own file is written over, and the feed says so even
        // when an old session asks it not to.
        XCTAssertEqual(text.payload["path"], .string(task + "/report.txt"))
        XCTAssertEqual(try String(contentsOfFile: task + "/report.txt", encoding: .utf8), "again\n")
        let doc = TrackerFormat.parse(try String(contentsOfFile: task + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(doc.entries.last?.text.trimmingCharacters(in: .newlines), "file report.txt by tracker")
        await running.runtime.shutdown()
    }

    func testWritesOutsideASessionAreRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()

        for request in try Self.everyWrite() {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.windowCaller)
            }
            XCTAssertEqual(failed, "not_in_a_session", "\(request)")
        }
        let doc = TrackerFormat.parse(try Self.taskFile(project))
        XCTAssertEqual(doc.entries.count, 1)
        await running.runtime.shutdown()
    }

    /// A thread on Codex's shared server that no window and no row shows is
    /// a session the lease can name, but its folder is the server's, which
    /// may be another project: none of the writes goes there, nor a reading
    /// (codex review 2026-12-01, finding 13).
    func testAThreadNoWindowShowsWritesNowhere() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let server = Self.process(
            pid: 4_500, parentPID: 1, path: "/usr/bin/node", basename: "node", cwd: project
        )
        let mcp = Self.process(
            pid: 4_501, parentPID: 4_500, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp", cwd: project
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.window, server, mcp]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let registry = await running.daemon.sessionRegistry
        registry.replace(with: registry.sessionsAndShape().sessions, shape: ProcessTreeShape(
            detached: [server.identity], threadServers: [server.identity]
        ))
        let thread = RequestContext(callerIdentity: mcp.identity).naming(thread: Self.codexThread)
        let before = try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").sorted()
        let file = try Self.taskFile(project)

        for request in try Self.everyWrite() {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: thread)
            }
            XCTAssertEqual(failed, "not_in_a_session", "\(request)")
        }
        XCTAssertEqual(try Self.taskFile(project), file)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").sorted(), before)
        // Reading is refused the same way.
        let read = await Self.failureCode {
            try await running.daemon.handle(try Self.describe([:]), context: thread)
        }
        XCTAssertEqual(read, "not_in_a_session")
        await running.runtime.shutdown()
    }

    /// `claude -p` started from a session's shell after the last cycle, its
    /// MCP server under it: the session above is not its own. It is told to
    /// ask again, and the next cycle names its folder. On 2026-11-21 the
    /// probes' first `describe_tracker` read the outer session's project.
    func testAnAgentStartedSinceTheLastCycleIsToldToAskAgain() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let sandbox = try Self.projectPath()
        defer { Self.removeProject(sandbox) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let outer = try XCTUnwrap(fixture.processProvider.snapshot().first { $0.basename == "claude" })
        let shell = Self.process(
            pid: 4_150, parentPID: outer.identity.pid, path: "/bin/zsh", basename: "zsh", cwd: sandbox
        )
        let inner = Self.process(
            pid: 4_151, parentPID: 4_150, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: sandbox
        )
        let mcp = Self.process(
            pid: 4_152, parentPID: 4_151, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp", cwd: sandbox
        )
        fixture.processProvider.list(try fixture.processProvider.snapshot() + [shell, inner, mcp])
        let nested = RequestContext(callerIdentity: mcp.identity)
        let file = try Self.taskFile(project)

        for request in try Self.everyWrite() + [Self.describe([:])] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: nested)
            }
            XCTAssertEqual(failed, "runtime_stage_unavailable", "\(request)")
        }
        XCTAssertEqual(try Self.taskFile(project), file)

        await running.daemon.runSamplingCycle()
        let read = try await running.daemon.handle(try Self.describe([:]), context: nested)
        XCTAssertEqual(read.payload["project"], .string(sandbox))
        await running.runtime.shutdown()
    }

    /// done, dropped and returned are the owner's; a closed task is in the
    /// archive, where no session writes.
    func testTheOwnersStatusesComeBackOwnerOnly() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.unmark(1, project, running)

        for status in ["done", "dropped", "returned"] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.setTask, ["task": .number(1), "status": .string(status)]),
                    context: Self.sessionCaller
                )
            }
            XCTAssertEqual(failed, "owner_only", status)
        }
        XCTAssertEqual(TrackerFormat.parse(try Self.taskFile(project)).status, .open)

        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")]),
            context: Self.windowCaller
        )
        // Closed, the task went into the archive: every write of a session
        // is refused there.
        for request in [
            try Self.agent(.takeTask, ["task": .number(1)]),
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]),
            try Self.agent(.postTask, ["task": .number(1), "text": .string("A note after.")]),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, "tracker_archived", "\(request)")
        }
        await running.runtime.shutdown()
    }

    /// The new task is the newest number, in its epic's folder; a task and
    /// an epic are not taken for each other.
    func testAddTaskAnswersTheNewNumber() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Payments")]),
            context: Self.windowCaller
        )
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "epic": .number(1), "title": .string("Refunds")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "epic": .number(1), "title": .string("Receipts"), "text": .string("For every refund."),
            ]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(answer.type, "tracker_added")
        XCTAssertEqual(answer.payload["number"], .number(3))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(project + "/.tracker/1-payments/3-"), folder)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.entries.first?.author, "note")
        XCTAssertEqual(doc.entries.first?.text.trimmingCharacters(in: .newlines), "added by tracker")

        for (request, code) in [
            (try Self.agent(.takeTask, ["task": .number(1)]), "tracker_no_such_item"),
            (try Self.agent(.setTask, ["task": .number(1), "status": .string("working")]), "tracker_no_such_item"),
            (try Self.agent(.postTask, ["task": .number(1), "text": .string("Hi.")]), "tracker_no_such_item"),
            (try Self.agent(.postTask, ["epic": .number(3), "text": .string("Hi.")]), "tracker_not_an_epic"),
            (try Self.agent(.postTask, ["task": .number(9), "text": .string("Hi.")]), "tracker_no_such_item"),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, code, "\(request)")
        }
        let onEpic = try await running.daemon.handle(
            try Self.agent(.postTask, ["epic": .number(1), "text": .string("Split in two.")]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(onEpic.payload["number"], .number(1))
        await running.runtime.shutdown()
    }

    func testWithoutATrackerTheWritesSaySo() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()

        for request in try Self.everyWrite() {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, "tracker_missing", "\(request)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker"))
        await running.runtime.shutdown()
    }

    // MARK: - Epics and moves by a session (task 106)

    /// A tracker made from the window with epic 1 "Payments" and its task 2
    /// "Refunds", epic 3 "Receipts" and task 4 "Login" outside the epics;
    /// the project's desk.
    private static func twoEpics(_ project: String, _ running: RunningDaemon) async throws -> TrackerDesk {
        let desk = try await epicWithATask(project, running)
        for fields: [String: JSONValue] in [
            ["kind": .string("add_epic"), "title": .string("Receipts")],
            ["kind": .string("add_task"), "title": .string("Login")],
        ] {
            _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
        }
        return desk
    }

    /// The feed of the item with [number], as its file reads now.
    private static func feed(_ number: Int, _ desk: TrackerDesk, _ project: String) async throws -> [TrackerEntry] {
        await desk.rescan()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(number))
        let file = project + "/.tracker/" + item.folder + (item.isEpic ? "/epic.md" : "/task.md")
        return TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8)).entries
    }

    private static func move(
        _ task: Int, into epic: Int, after: Int? = nil, _ running: RunningDaemon,
        as caller: RequestContext = sessionCaller
    ) async throws -> HelperRouteResponse {
        var payload: [String: JSONValue] = ["task": .number(Double(task)), "epic": .number(Double(epic))]
        if let after { payload["after"] = .number(Double(after)) }
        return try await running.daemon.handle(try agent(.moveTask, payload), context: caller)
    }

    func testAddEpicPutsItLastWithItsNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.agent(.addEpic, ["title": .string("Search"), "text": .string("Find anything.")]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(answer.type, "tracker_epic_added")
        XCTAssertEqual(answer.payload["number"], .number(5))
        XCTAssertEqual(answer.payload["folder"], .string(project + "/.tracker/5-search"))
        let index = await desk.index()
        let epic = try XCTUnwrap(index.item(5))
        XCTAssertTrue(epic.isEpic)
        XCTAssertNil(epic.session, "adding it does not make the session its lead")
        let epics = index.items.filter(\.isEpic).sorted { $0.order < $1.order }.map(\.number)
        XCTAssertEqual(epics, [1, 3, 5])
        let feed = try await Self.feed(5, desk, project)
        XCTAssertEqual(feed.first?.author, "note")
        XCTAssertEqual(feed.first?.text.trimmingCharacters(in: .newlines), "added by tracker")
        await running.runtime.shutdown()
    }

    /// Into an epic, from one into another, along it, out of the epics: the
    /// task stands where it is asked, and only a change of epic is noted.
    func testMoveTaskMovesEveryWayAndNotesAChangeOfEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        func last(_ number: Int) async throws -> String? {
            try await Self.feed(number, desk, project).last.map {
                $0.author + ": " + $0.text.trimmingCharacters(in: .newlines)
            }
        }
        func tasks(of epic: Int?) async -> [Int] {
            await desk.index().items.filter { !$0.isEpic && !$0.isRelease && $0.epic == epic }
                .sorted { $0.order < $1.order }.map(\.number)
        }

        let into = try await Self.move(4, into: 3, running)
        XCTAssertEqual(into.type, "tracker_moved")
        XCTAssertEqual(into.payload["epic"], .number(3))
        let folder = try XCTUnwrap(into.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(project + "/.tracker/3-receipts/4-"), folder)
        let intoNote = try await last(4)
        XCTAssertEqual(intoNote, "note: moved into epic 3 by tracker")

        _ = try await Self.move(2, into: 3, running)
        let between = await tasks(of: 3)
        XCTAssertEqual(between, [4, 2], "last without after")
        let betweenNote = try await last(2)
        XCTAssertEqual(betweenNote, "note: moved from epic 1 into epic 3 by tracker")

        let entries = try await Self.feed(4, desk, project).count
        _ = try await Self.move(4, into: 3, after: 2, running)
        let along = await tasks(of: 3)
        XCTAssertEqual(along, [2, 4])
        let after = try await Self.feed(4, desk, project).count
        XCTAssertEqual(after, entries, "a move along the epic is no note")

        let out = try await Self.move(4, into: 0, running)
        XCTAssertEqual(out.payload["epic"], .null)
        let top = await tasks(of: nil)
        XCTAssertEqual(top, [4])
        let outNote = try await last(4)
        XCTAssertEqual(outNote, "note: moved out of epic 3 by tracker")

        // Into another place right after a task there.
        _ = try await Self.move(2, into: 0, after: 4, running)
        let afterTop = await tasks(of: nil)
        XCTAssertEqual(afterTop, [4, 2])
        let afterNote = try await last(2)
        XCTAssertEqual(afterNote, "note: moved out of epic 3 by tracker")
        await running.runtime.shutdown()
    }

    /// The reviewer's copies of briefs (task 388) of a task closed go, by
    /// whoever closed it; another task's stay, and a folder not a task's.
    func testTheCopiesOfAClosedTasksBriefsGo() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        for fields: [String: JSONValue] in [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("One")],
            ["kind": .string("add_task"), "title": .string("Two")],
        ] {
            _ = try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
        }
        let base = await running.daemon.baseDirectory.path
        let copies = LiveHelperDaemon.briefCopies(base: base, project: project)
        for name in ["1/1", "2/1", "notes/1"] {
            try FileManager.default.createDirectory(atPath: copies + "/" + name, withIntermediateDirectories: true)
        }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("set_status"), "number": .number(1), "status": .string("dropped")]),
            context: Self.windowCaller)
        var left: [String] = []
        for _ in 0..<50 {
            left = try FileManager.default.contentsOfDirectory(atPath: copies).sorted()
            if left == ["2", "notes"] { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(left, ["2", "notes"])
        await running.runtime.shutdown()
    }

    func testMoveTaskRefusesWhatTheWindowWouldNotCarry() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        for fields: [String: JSONValue] in [
            ["kind": .string("add_task"), "title": .string("Dark mode")],
            ["kind": .string("set_status"), "number": .number(5), "status": .string("deferred")],
            ["kind": .string("add_task"), "title": .string("Old login")],
            ["kind": .string("set_status"), "number": .number(6), "status": .string("dropped")],
            ["kind": .string("add_epic"), "title": .string("Done epic")],
        ] {
            _ = try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
        }
        // Closed, task 6 and epic 7 (by hand) go into the archive: no
        // closed item stays live for a move.
        let index = await desk.index()
        for (number, from, to) in [(7, "closed:\n", "closed: 2026-12-04T10:00:00+05:00\n")] {
            let item = try XCTUnwrap(index.item(number))
            let path = project + "/.tracker/" + item.folder + (item.isEpic ? "/epic.md" : "/task.md")
            let text = try String(contentsOfFile: path, encoding: .utf8)
            XCTAssertTrue(text.contains(from), text)
            try text.replacingOccurrences(of: from, with: to).write(toFile: path, atomically: false, encoding: .utf8)
        }
        await desk.rescan()
        await running.daemon.runSamplingCycle()

        for (task, epic, after, code) in [
            (9, 3, nil, "tracker_no_such_item"),
            (1, 3, nil, "tracker_no_such_item"),
            (4, 2, nil, "tracker_not_an_epic"),
            (4, 9, nil, "tracker_no_such_item"),
            (4, 3, 2, "tracker_after_elsewhere"),
            (2, 0, 1, "tracker_after_elsewhere"),
            (2, 3, 2, "tracker_after_elsewhere"),
            (5, 3, nil, "tracker_deferred"),
            (6, 3, nil, "tracker_archived"),
            (4, 7, nil, "tracker_archived"),
        ] as [(Int, Int, Int?, String)] {
            let failed = await Self.failureCode { try await Self.move(task, into: epic, after: after, running) }
            XCTAssertEqual(failed, code, "move \(task) into \(epic) after \(String(describing: after))")
        }
        // Nothing moved.
        let still = await desk.index()
        XCTAssertNil(still.item(4)?.epic)
        XCTAssertEqual(still.item(2)?.epic, 1)
        // A move onto its own place after itself changes nothing and is no refusal.
        let same = try await Self.move(2, into: 1, after: 2, running)
        XCTAssertEqual(same.payload["epic"], .number(1))
        // A task whose header is broken is not carried.
        let login = try XCTUnwrap(still.item(4))
        try "no header here\n".write(
            toFile: project + "/.tracker/" + login.folder + "/task.md", atomically: true, encoding: .utf8)
        let broken = await Self.failureCode { try await Self.move(4, into: 3, running) }
        XCTAssertEqual(broken, "tracker_header_broken")
        // A number two folders share is not carried either.
        try FileManager.default.createDirectory(
            atPath: project + "/.tracker/2-twin", withIntermediateDirectories: true)
        try "---\ntitle: Twin\n---\n".write(
            toFile: project + "/.tracker/2-twin/task.md", atomically: true, encoding: .utf8)
        let twin = await Self.failureCode { try await Self.move(2, into: 3, running) }
        XCTAssertEqual(twin, "tracker_duplicate")
        await running.runtime.shutdown()
    }

    /// The owner deleted the session that held a task of an epic (task 193):
    /// the epic's live lead hears the task is free; the deleted one nothing.
    func testTheLeadHearsOfATaskItsDeletedHolderLetGo() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil))

        try await Self.owner(
            project, running,
            ["kind": .string("release_holder"), "holder": .string("claude \(Self.secondSession)")],
            delivered: nil)

        let toLead = await Self.notice(running)
        let toDeleted = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            toLead,
            "Saqlume: the owner deleted the session that held task 2 \"Refunds\": it is open, "
                + "take it with take_task to go on.")
        XCTAssertNil(toDeleted)

        // A release git did not commit stands on the disk: the lead hears
        // of it all the same.
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }
        let refused = await Self.failureCode {
            try await running.daemon.handle(
                try Self.change(
                    project,
                    ["kind": .string("release_holder"), "holder": .string("claude \(Self.secondSession)")]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(refused, "tracker_git_failed")
        let stands = await desk.index().item(2)?.session
        XCTAssertNil(stands, "the release stands on the disk")
        let toLeadAgain = await Self.notice(running)
        XCTAssertEqual(toLeadAgain, toLead)
        await running.runtime.shutdown()
    }

    /// A task another live session holds moves all the same; its holder and
    /// the live leads of both epics hear of it, the session that moved it
    /// never. The owner's move from the window says the same.
    func testAMoveTellsTheHolderAndBothLeads() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        let codex = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 3, by: codex, status: .working, slug: nil, expecting: nil))
        func codexNote() async -> String? {
            await running.daemon.trackerNoticeBox?.take(vendor: .codex, sessionID: Self.codexThread)
        }

        _ = try await Self.move(2, into: 3, running)

        let toHolder = await Self.notice(running, session: Self.secondSession)
        let toLeadIn = await codexNote()
        let toMover = await Self.notice(running)
        let said = "Saqlume: session tracker moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\"."
        XCTAssertEqual(toHolder, said)
        XCTAssertEqual(toLeadIn, said)
        XCTAssertNil(toMover, "the lead of the epic it left moved it itself")
        let held = try await desk.holder(of: 2)
        XCTAssertEqual(held, "claude \(Self.secondSession)", "the move keeps the holder")

        // The owner's move back: the lead of epic 1 hears it too now.
        try await Self.owner(project, running, ["kind": .string("place"), "number": .number(2), "epic": .number(1)], delivered: nil)
        let back = "Saqlume: the owner moved task 2 \"Refunds\" from epic 3 \"Receipts\" into epic 1 \"Payments\"."
        let holderBack = await Self.notice(running, session: Self.secondSession)
        let leadLeft = await codexNote()
        let leadCame = await Self.notice(running)
        XCTAssertEqual(holderBack, back)
        XCTAssertEqual(leadLeft, back)
        XCTAssertEqual(leadCame, back)

        // Along its epic: nobody's work changes, nobody hears.
        try await Self.owner(
            project, running, ["kind": .string("place"), "number": .number(2), "epic": .number(1)], delivered: nil)
        let quiet = await Self.notice(running, session: Self.secondSession)
        let quietLead = await Self.notice(running)
        let quietCodex = await codexNote()
        XCTAssertNil(quiet)
        XCTAssertNil(quietLead)
        XCTAssertNil(quietCodex)

        // Out of the epics: the holder and the lead of the epic it left.
        try await Self.owner(
            project, running, ["kind": .string("place"), "number": .number(2), "epic": .null], delivered: nil)
        let outText = "Saqlume: the owner moved task 2 \"Refunds\" out of epic 1 \"Payments\"."
        let outHolder = await Self.notice(running, session: Self.secondSession)
        let outLead = await Self.notice(running)
        let outCodex = await codexNote()
        XCTAssertEqual(outHolder, outText)
        XCTAssertEqual(outLead, outText)
        XCTAssertNil(outCodex)

        // Into an epic, held by its lead: one note, not two.
        _ = try await desk.apply(.agentStatus(number: 4, by: codex, status: .working, slug: nil, expecting: nil))
        try await Self.owner(
            project, running, ["kind": .string("place"), "number": .number(4), "epic": .number(3)], delivered: nil)
        let intoCodex = await codexNote()
        let intoAgain = await codexNote()
        let intoLead = await Self.notice(running)
        XCTAssertEqual(intoCodex, "Saqlume: the owner moved task 4 \"Login\" into epic 3 \"Receipts\".")
        XCTAssertNil(intoAgain)
        XCTAssertNil(intoLead)
        await running.runtime.shutdown()
    }

    /// A move git did not commit stands on the disk, as the events of the
    /// stages do: the holder and the leads hear of it all the same, the
    /// session's and the owner's alike.
    func testAMoveGitRefusedIsToldAllTheSame() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        let codex = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 3, by: codex, status: .working, slug: nil, expecting: nil))
        func codexNote() async -> String? {
            await running.daemon.trackerNoticeBox?.take(vendor: .codex, sessionID: Self.codexThread)
        }
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }

        let refused = await Self.failureCode { try await Self.move(2, into: 3, running) }

        XCTAssertEqual(refused, "tracker_git_failed")
        let stands = await desk.index().item(2)?.epic
        XCTAssertEqual(stands, 3, "the move stands on the disk")
        let said = "Saqlume: session tracker moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\"."
        let toHolder = await Self.notice(running, session: Self.secondSession)
        let toLeadIn = await codexNote()
        let toMover = await Self.notice(running)
        XCTAssertEqual(toHolder, said)
        XCTAssertEqual(toLeadIn, said)
        XCTAssertNil(toMover)

        // The owner's move back, refused by git as well.
        let back = await Self.failureCode {
            try await running.daemon.handle(
                try Self.change(project, ["kind": .string("place"), "number": .number(2), "epic": .number(1)]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(back, "tracker_git_failed")
        let backText = "Saqlume: the owner moved task 2 \"Refunds\" from epic 3 \"Receipts\" into epic 1 \"Payments\"."
        let holderBack = await Self.notice(running, session: Self.secondSession)
        let leadLeft = await codexNote()
        let leadCame = await Self.notice(running)
        XCTAssertEqual(holderBack, backText)
        XCTAssertEqual(leadLeft, backText)
        XCTAssertEqual(leadCame, backText)
        await running.runtime.shutdown()
    }

    /// A move made outside that the watch has not brought yet is not the
    /// owner's: the owner's own move refused after it tells nobody of it
    /// (codex review 2026-12-06, finding 1).
    func testARefusedMoveTellsNoMoveMadeOutside() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        let idx = await desk.index()
        let from = try XCTUnwrap(idx.item(2)?.folder)
        let target = try XCTUnwrap(idx.item(3)?.folder)
        let root = project + "/.tracker/"
        let to = root + target + "/" + (from as NSString).lastPathComponent
        let watch = await running.daemon.trackerState.watches[project]
        watch?.stop()
        await running.daemon.setBeforeOwnersChange {
            do { try FileManager.default.moveItem(atPath: root + from, toPath: to) }
            catch { XCTFail(String(describing: error)) }
        }
        let code = await Self.failureCode {
            try await running.daemon.handle(
                try Self.change(project, ["kind": .string("place"), "number": .number(2), "epic": .number(999)]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(code, "tracker_no_such_item")
        XCTAssertTrue(FileManager.default.fileExists(atPath: to + "/task.md"))
        let note = await Self.notice(running, session: Self.secondSession)
        XCTAssertNil(note)
        await running.runtime.shutdown()
    }

    /// A move whose folder went and whose order did not is told by what
    /// stands on the disk, though the route refuses it.
    func testAMoveWrittenInPartIsToldByTheDisk() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        let idx = await desk.index()
        let from = try XCTUnwrap(idx.item(2)?.folder)
        let target = try XCTUnwrap(idx.item(3)?.folder)
        let root = project + "/.tracker/"
        let to = root + target + "/" + (from as NSString).lastPathComponent
        await desk.setHooks(TrackerDesk.Hooks(afterMove: { _, _ in
            XCTAssertEqual(chmod(to, 0o555), 0)
        }))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: to) }
        let code = await Self.failureCode { try await Self.move(2, into: 3, running) }
        XCTAssertEqual(code, "tracker_write_failed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: to + "/task.md"))
        let doc = try String(contentsOfFile: to + "/task.md", encoding: .utf8)
        XCTAssertFalse(doc.contains("moved from epic"))
        let note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(note, "Saqlume: session tracker moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\".")
        await running.runtime.shutdown()
    }

    /// A session that holds the task under its new id and leads the epic
    /// under its old one, in the cycle that hands it on, hears of the move
    /// once (codex review 2026-12-06, finding 2).
    func testOneSessionByTwoIdsHearsOneNoteOfAMove() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(3)]), context: Self.sessionCaller)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        defer { gate.open.signal() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async { gate.entered.wait(); listing.resume() }
        }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(2)]), context: Self.sessionCaller)
        let oldLead = try await desk.holder(of: 3)
        let newHolder = try await desk.holder(of: 2)
        XCTAssertEqual(oldLead, "claude \(Self.claudeSession)")
        XCTAssertEqual(newHolder, "claude \(cleared)")
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }
        let code = await Self.failureCode {
            try await running.daemon.handle(
                try Self.change(project, ["kind": .string("place"), "number": .number(2), "epic": .number(3)]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(code, "tracker_git_failed")
        gate.open.signal()
        await cycle.value
        let note = await Self.notice(running, session: cleared)
        XCTAssertEqual(note, "Saqlume: the owner moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\".")
        await running.runtime.shutdown()
    }

    /// The session that moves a task under its old id, handed on to its new
    /// one while the call goes on, hears nothing of its own move (codex
    /// review 2026-12-06, finding 3).
    func testTheMoverHandedOnDuringItsCallHearsNothingOfItsMove() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(3)]), context: Self.sessionCaller)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
        let first = fixture.processProvider.holdNextScan()
        let daemon = running.daemon
        let caller = Self.sessionCaller
        let moving = Task { try await daemon.moveTask(2, epic: 3, after: nil, context: caller) }
        defer { first.open.signal() }
        let identity = await Self.entered(first.entered)
        guard identity else { return XCTFail("identity scan did not enter") }
        let second = fixture.processProvider.holdNextScan()
        defer { second.open.signal() }
        first.open.signal()
        let folder = await Self.entered(second.entered)
        guard folder else { return XCTFail("folder scan did not enter") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) { second.open.signal() }
        await running.daemon.runSamplingCycle()
        let lead = try await desk.holder(of: 3)
        XCTAssertEqual(lead, "claude \(cleared)")
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }
        second.open.signal()
        let code = await Self.failureCode { try await moving.value }
        XCTAssertEqual(code, "tracker_git_failed")
        let heard = await Self.notice(running, session: cleared)
        XCTAssertNil(heard)
        await running.runtime.shutdown()
    }

    /// The owner's move between the session's reading of the desk and its
    /// own move is the owner's to tell: the session's, into the epic the
    /// task already stands in, tells nothing (session epics review
    /// 2026-12-04, finding 1; codex review 2026-12-06, mutation 3).
    func testAMoveIsToldByTheListTheDeskReadWithIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        let daemon = running.daemon
        let caller = Self.windowCaller
        let place = try Self.change(project, ["kind": .string("place"), "number": .number(2), "epic": .number(3)])
        await daemon.setBeforeAgentWrite {
            await daemon.setBeforeAgentWrite(nil)
            do { _ = try await daemon.handle(place, context: caller) } catch { XCTFail(String(describing: error)) }
        }
        _ = try await Self.move(2, into: 3, running)
        let note = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            note, "Saqlume: the owner moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\".")
        await running.runtime.shutdown()
    }

    /// Whether [semaphore] was signalled within five seconds.
    private static func entered(_ semaphore: DispatchSemaphore) async -> Bool {
        await withCheckedContinuation { entered in
            DispatchQueue.global().async {
                entered.resume(returning: semaphore.wait(timeout: .now() + 5) == .success)
            }
        }
    }

    /// A holder that is gone hears nothing of a move; the live leads of
    /// both epics do.
    func testAMoveTellsTheLeadsAndNotAHolderGone() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        let goneSession = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a99"
        let gone = TrackerAgent(holder: "claude \(goneSession)", author: "session gone")
        let codex = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        _ = try await desk.apply(.agentStatus(number: 2, by: gone, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 3, by: codex, status: .working, slug: nil, expecting: nil))

        try await Self.owner(project, running, ["kind": .string("place"), "number": .number(2), "epic": .number(3)], delivered: nil)

        let said = "Saqlume: the owner moved task 2 \"Refunds\" from epic 1 \"Payments\" into epic 3 \"Receipts\"."
        let toGone = await Self.notice(running, session: goneSession)
        let leadLeft = await Self.notice(running)
        let leadCame = await running.daemon.trackerNoticeBox?.take(vendor: .codex, sessionID: Self.codexThread)
        XCTAssertNil(toGone)
        XCTAssertEqual(leadLeft, said)
        XCTAssertEqual(leadCame, said)
        await running.runtime.shutdown()
    }

    /// The lead closes a task two of its epic's tasks wait on: its own
    /// change ends both waits, and it hears of each, the first in its
    /// answer and the second as a note (the codex review of task 135,
    /// finding 1).
    func testTheLeadClosingTheTaskWaitedOnHearsTheWaitEnd() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        _ = try await desk.apply(.addTask(epic: 1, title: "Receipts", body: nil, after: nil))
        let made = try await desk.apply(.addTask(epic: nil, title: "Address", body: nil, after: nil))
        // A task from before the stages: the case is not about its gates.
        let file = project + "/.tracker/" + (try XCTUnwrap(made.item(4)?.folder)) + "/task.md"
        let text = try String(contentsOfFile: file, encoding: .utf8)
        try text.replacingOccurrences(of: "workflow: 1\n", with: "").write(
            toFile: file, atomically: false, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let lead = Self.leadAgent
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.setWaits(number: 2, waits: [4]))
        _ = try await desk.apply(.setWaits(number: 3, waits: [4]))
        _ = try await desk.apply(.agentStatus(number: 4, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 4, by: lead, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.ownerSaid(number: 4, holder: lead.holder, text: "Accept task."))

        let done = await RequestRouter(runtimeHandler: running.daemon).handle(
            RequestEnvelope(
                requestID: "req-135", type: "set_task",
                payload: ["task": .number(4), "status": .string("done")]),
            context: Self.sessionCaller)

        XCTAssertNil(done.error)
        let after = await desk.index()
        XCTAssertEqual(after.item(2)?.status, .open)
        XCTAssertEqual(after.item(3)?.status, .open)
        let end = "closed. It is open, nobody holds it: take it with take_task to go on."
        XCTAssertEqual(
            done.payload?["event_text"],
            .string("[event 2-1] Saqlume: task 2 \"Refunds\" no longer waits: #4 \(end)"))
        let note = await Self.notice(running)
        XCTAssertEqual(note, "[event 3-1] Saqlume: task 3 \"Receipts\" no longer waits: #4 \(end)")
        await running.runtime.shutdown()
    }

    // MARK: - An epic's lead, and what the owner's changes tell a session

    private static let leadAgent = TrackerAgent(holder: "claude \(claudeSession)", author: "session tracker")

    /// A tracker made from the window with epic 1 "Payments" and its task 2
    /// "Refunds"; the project's desk.
    private static func epicWithATask(_ project: String, _ running: RunningDaemon) async throws -> TrackerDesk {
        try await prepared(project, running, [
            ["kind": .string("create")],
            ["kind": .string("add_epic"), "title": .string("Payments")],
            ["kind": .string("add_task"), "title": .string("Refunds"), "epic": .number(1)],
        ])
        let desks = await running.daemon.trackerState.desks
        return try XCTUnwrap(desks[project])
    }

    /// The note the session `claude` has waiting, taken.
    private static func notice(_ running: RunningDaemon, session: String = claudeSession) async -> String? {
        await running.daemon.trackerNoticeBox?.take(vendor: .claude, sessionID: session)
    }

    /// The notices the bridge of a call from [process] takes under
    /// [session], with every process running (`NoticeReader`).
    private static func notice(
        _ running: RunningDaemon, session: String = claudeSession, from process: ProcessIdentity
    ) async -> String? {
        await running.daemon.trackerNoticeBox?.take(
            vendor: .claude, sessionID: session, reader: NoticeReader(ancestors: [process]) { _ in true })
    }

    /// The owner types [words] into the console of the session `claude`, as
    /// its `UserPromptSubmit` hook brings them: what a deferred task, and
    /// one into another project, is added on (task 167).
    private static func ownerAsked(
        _ running: RunningDaemon, _ words: String, session: String = claudeSession
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: session,
            cwdBasename: "project", timestamp: now, prompt: words
        )), context: .unknown)
    }

    private static func owner(
        _ project: String, _ running: RunningDaemon, _ fields: [String: JSONValue], delivered: Bool? = false
    ) async throws {
        var fields = fields
        if let delivered { fields["delivered"] = .bool(delivered) }
        _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
    }

    /// The owner's change sent as the window sends one it is to type into
    /// the console of `typing`, of [process] when given; the helper's answer.
    private static func owner(
        _ project: String, _ running: RunningDaemon, _ fields: [String: JSONValue], typing: String,
        process: ProcessIdentity? = nil
    ) async throws -> HelperRouteResponse {
        var payload: [String: JSONValue] = [
            "project": .string(project), "change": .object(fields), "typing": .string(typing),
        ]
        if let process { payload["typing_process"] = LiveHelperDaemon.processObject(process) }
        let request = try HelperRouteRequest.decode(kind: .trackerChange, payload: payload)
        return try await running.daemon.handle(request, context: windowCaller)
    }

    func testTakeTaskOnAnEpicMakesTheCallerTheLead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let taken = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(1)]), context: Self.sessionCaller
        )

        XCTAssertEqual(taken.type, "tracker_task_status")
        XCTAssertEqual(taken.payload["number"], .number(1))
        XCTAssertEqual(taken.payload["status"], .string("working"))
        let lead = try await desk.holder(of: 1)
        XCTAssertEqual(lead, "claude \(Self.claudeSession)")
        // Its own epic: open lets it go.
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("open")]), context: Self.sessionCaller
        )
        let gone = try await desk.holder(of: 1)
        XCTAssertNil(gone)
        await running.runtime.shutdown()
    }

    func testTakeTaskOnAnEpicALiveLeadHoldsIsTaken() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        for request in [
            try Self.agent(.takeTask, ["epic": .number(1)]),
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("open")]),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.secondCaller)
            }
            XCTAssertEqual(failed, "tracker_taken", "\(request)")
        }
        let lead = try await desk.holder(of: 1)
        XCTAssertEqual(lead, "claude \(Self.claudeSession)")
        // An epic is not a task, nor a task an epic.
        let wrong = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["task": .number(1)]), context: Self.secondCaller
            )
        }
        XCTAssertEqual(wrong, "tracker_no_such_item")
        let other = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(2)]), context: Self.secondCaller
            )
        }
        XCTAssertEqual(other, "tracker_not_an_epic")
        await running.runtime.shutdown()
    }

    func testTakeTaskOnAnEpicWhoseLeadIsGoneGoesToTheCaller() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let gone = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 1, by: gone, status: .working, slug: nil, expecting: nil))

        let taken = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(1)]), context: Self.sessionCaller
            )
        }

        XCTAssertNil(taken)
        let lead = try await desk.holder(of: 1)
        XCTAssertEqual(lead, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// The owner wrote while a session was starting for the epic: the window
    /// had no console to type into, and the lead gone has no note. The
    /// session that takes it is told how many of the owner's entries no
    /// session has read, to read them with describe_tracker (live probe
    /// 2026-11-23: a Codex read «проверка» in the feed and took it for
    /// history).
    func testTakeTaskSaysHowManyOfTheOwnersEntriesAreUnread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Answered before"),
        ])
        let gone = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 1, by: gone, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.post(number: 1, by: gone, text: "My plan"))
        // The gone session read what was there then.
        let read = try await desk.task(1).entries.count
        _ = try await desk.apply(.markRead(number: 1, entries: read))
        for text in ["Wait for me", "And check the refunds"] {
            try await Self.owner(project, running, [
                "kind": .string("comment"), "number": .number(1), "text": .string(text),
            ])
        }

        let taken = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(1)]), context: Self.sessionCaller
        )

        XCTAssertEqual(taken.payload["owner_unread"], .number(2))
        XCTAssertNil(taken.payload["owner_words"])
        // A task taken with nothing new from the owner says nothing of it.
        let task = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(2)]), context: Self.sessionCaller
        )
        XCTAssertNil(task.payload["owner_unread"])
        await running.runtime.shutdown()
    }

    func testDescribeTrackerAndTheWindowsListSayTheTags() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.owner(
            project, running,
            ["kind": .string("set_tags"), "number": .number(2), "tags": .array([.string("ui"), .string("Pay")])],
            delivered: nil)

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        guard case let .array(items)? = overview.payload["items"], items.count == 2,
              case let .object(epic) = items[0], case let .object(task) = items[1]
        else { return XCTFail("no items: \(overview.payload)") }
        XCTAssertNil(epic["tags"])
        XCTAssertEqual(task["tags"], .array([.string("ui"), .string("Pay")]))

        let rows = try Self.items(
            try await running.daemon.handle(try Self.list(project), context: Self.windowCaller))
        XCTAssertEqual(rows.first?["tags"], .array([]))
        XCTAssertEqual(rows.last?["tags"], .array([.string("ui"), .string("Pay")]))
        await running.runtime.shutdown()
    }

    /// The stamp a tab reads its task again by (task 159) is the window's
    /// list's alone: a session's answers, of the list or of one task, and
    /// the window's answer about one task go without it.
    func testOnlyTheWindowsListCarriesTheStamps() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let rows = try Self.items(
            try await running.daemon.handle(try Self.list(project), context: Self.windowCaller))
        XCTAssertEqual(rows.count, 2)
        for row in rows {
            guard case let .string(stamp)? = row["stamp"] else { return XCTFail("no stamp: \(row)") }
            XCTAssertFalse(stamp.isEmpty)
        }

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        guard case let .array(items)? = overview.payload["items"] else {
            return XCTFail("no items: \(overview.payload)")
        }
        for case let .object(item) in items { XCTAssertNil(item["stamp"]) }
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(2)]), context: Self.sessionCaller)
        guard case let .object(item)? = described.payload["item"] else {
            return XCTFail("no item: \(described.payload)")
        }
        XCTAssertNil(item["stamp"])
        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(2)]),
            context: Self.windowCaller)
        guard case let .object(shown)? = window.payload["item"] else {
            return XCTFail("no item: \(window.payload)")
        }
        XCTAssertNil(shown["stamp"])
        await running.runtime.shutdown()
    }

    func testSetTagsTakesNoDeliveredAndNoTextForAList() throws {
        func decode(_ change: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .trackerChange, payload: [
                "project": .string("/Users/owner/dev/app"), "change": .object(change),
            ])
        }
        let base: [String: JSONValue] = ["kind": .string("set_tags"), "number": .number(2)]
        XCTAssertThrowsError(try decode(base.merging(["tags": .string("ui")]) { $1 }))
        XCTAssertThrowsError(try decode(base.merging(["tags": .array([.number(1)])]) { $1 }))
        XCTAssertThrowsError(try decode(base))
        let tagged = base.merging(["tags": .array([.string("ui")])]) { $1 }
        XCTAssertNoThrow(try decode(tagged))
        XCTAssertThrowsError(try decode(tagged.merging(["delivered": .bool(true)]) { $1 }))
        XCTAssertThrowsError(try decode(tagged.merging(["text": .string("ui")]) { $1 }))
        XCTAssertThrowsError(
            try decode(base.merging(["tags": .array(Array(repeating: .string("t"), count: 65))]) { $1 }))
        XCTAssertThrowsError(try decode(base.merging(["tags": .array([.string("a\u{0}b")])]) { $1 }))
        guard case let .trackerChange(_, change, _, _, _) = try decode(base.merging(["tags": .array([])]) { $1 })
        else { return XCTFail("not a change") }
        XCTAssertEqual(change, .setTags(number: 2, tags: []))
    }

    // Task 76: the overview leaves the deferred out and says how many; the
    // epic's answer lists them; the parameter `deferred` searches them.
    func testDescribeTrackerKeepsTheDeferredApart() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try await Self.owner(
            project, running,
            ["kind": .string("add_task"), "title": .string("Receipts"), "type": .string("bug"),
             "deferred": .bool(true)],
            delivered: nil)
        try await Self.owner(
            project, running,
            ["kind": .string("set_status"), "number": .number(2), "status": .string("deferred")])
        await running.daemon.runSamplingCycle()

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        guard case let .array(items)? = overview.payload["items"] else {
            return XCTFail("no items: \(overview.payload)")
        }
        XCTAssertEqual(items.compactMap { $0.field("number") }, [.number(1)])
        XCTAssertEqual(overview.payload["deferred"], .number(2))

        let epic = try await running.daemon.handle(try Self.describe(["epic": .number(1)]), context: Self.sessionCaller)
        guard case let .array(tasks)? = epic.payload["tasks"], case let .object(first)? = tasks.first else {
            return XCTFail("no tasks: \(epic.payload)")
        }
        XCTAssertEqual(first["status"], .string("deferred"))

        let search = try await running.daemon.handle(
            try Self.describe(["deferred": .string("")]), context: Self.sessionCaller)
        XCTAssertEqual(search.type, "tracker_deferred_search")
        guard case let .array(rows)? = search.payload["rows"], case let .object(newest)? = rows.first else {
            return XCTFail("no rows: \(search.payload)")
        }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(newest["number"], .number(3))
        XCTAssertEqual(newest["type"], .string("bug"))
        XCTAssertNotNil(search.payload["notes"])

        let words = try await running.daemon.handle(
            try Self.describe(["deferred": .string("refund")]), context: Self.sessionCaller)
        guard case let .array(found)? = words.payload["rows"] else { return XCTFail("\(words.payload)") }
        XCTAssertEqual(found.compactMap { $0.field("number") }, [.number(2)])
        await running.runtime.shutdown()
    }

    func testDescribeTrackerTakesOneOfFive() {
        XCTAssertNoThrow(try Self.describe(["deferred": .string("ui")]))
        XCTAssertThrowsError(try Self.describe(["deferred": .string("ui"), "task": .number(2)]))
        XCTAssertThrowsError(try Self.describe(["deferred": .string("ui"), "archive": .string("")]))
        XCTAssertThrowsError(try Self.describe(["deferred": .number(1)]))
    }

    func testSetTypeTakesATypeOrNull() throws {
        func decode(_ change: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .trackerChange, payload: [
                "project": .string("/Users/owner/dev/app"), "change": .object(change),
            ])
        }
        let base: [String: JSONValue] = ["kind": .string("set_type"), "number": .number(2)]
        XCTAssertThrowsError(try decode(base))
        // A key by the rule reads, whether the project has the type or not:
        // that is the desk's to say (task 424).
        XCTAssertThrowsError(try decode(base.merging(["type": .string("Idea!")]) { $1 }))
        XCTAssertThrowsError(try decode(base.merging(["type": .string("none")]) { $1 }))
        XCTAssertThrowsError(try decode(base.merging(["type": .number(1)]) { $1 }))
        XCTAssertThrowsError(
            try decode(base.merging(["type": .string("bug"), "delivered": .bool(true)]) { $1 }))
        guard case let .trackerChange(_, typed, _, _, _) = try decode(base.merging(["type": .string("bug")]) { $1 }),
              case let .trackerChange(_, cleared, _, _, _) = try decode(base.merging(["type": .null]) { $1 })
        else { return XCTFail("not a change") }
        XCTAssertEqual(typed, .setType(number: 2, type: .bug))
        XCTAssertEqual(cleared, .setType(number: 2, type: nil))
        guard case let .trackerChange(_, idea, _, _, _) = try decode(base.merging(["type": .string("idea")]) { $1 })
        else { return XCTFail("not a change") }
        XCTAssertEqual(idea, .setType(number: 2, type: TrackerTypeKey(rawValue: "idea")))
    }

    func testTheWindowsAddTaskTakesTypeAndDeferred() throws {
        let decoded = try HelperRouteRequest.decode(kind: .trackerChange, payload: [
            "project": .string("/Users/owner/dev/app"),
            "change": .object([
                "kind": .string("add_task"), "title": .string("T"), "type": .string("feature"),
                "deferred": .bool(true),
            ]),
        ])
        guard case let .trackerChange(_, change, _, _, _) = decoded else { return XCTFail("not a change") }
        XCTAssertEqual(
            change, .addTask(epic: nil, title: "T", body: nil, after: nil, type: .feature, deferred: true))
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerChange, payload: [
            "project": .string("/Users/owner/dev/app"),
            "change": .object(["kind": .string("add_task"), "title": .string("T"), "type": .string("Idea!")]),
        ]))
    }

    func testASessionAddsADeferredTypedTaggedTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()

        try await Self.ownerAsked(running, "отложи задачу на чеки")
        let answer = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "title": .string("Receipts"), "type": .string("debt"),
                "tags": .array([.string("files")]), "deferred": .bool(true),
                "quote": .string("отложи задачу на чеки"),
            ]),
            context: Self.sessionCaller
        )

        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.status, .deferred)
        XCTAssertEqual(doc.taskType, .debt)
        XCTAssertEqual(doc.tags, ["files"])
        let number = try XCTUnwrap(answer.payload["number"])
        let take = await Self.failureCode {
            try await running.daemon.handle(try Self.agent(.takeTask, ["task": number]), context: Self.sessionCaller)
        }
        XCTAssertEqual(take, "tracker_deferred")
        let wrong = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.addTask, ["title": .string("X"), "type": .string("idea")]),
                context: Self.sessionCaller)
        }
        // A key the project has not is the desk's refusal, with its list
        // (task 424).
        XCTAssertEqual(wrong, "tracker_bad_type")
        await running.runtime.shutdown()
    }

    /// `set_type` (the owner, 2026-12-04: «делай инструмент для сессий»):
    /// a session sets the kind of a live task, held by it or not, and the
    /// feed says nothing; the same kind again is no change. An epic, a task
    /// in the archive and a number of none refuse.
    func testASessionSetsTheKindOfALiveTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Old")])
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(3), "status": .string("done"),
        ])
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.agent(.setType, ["task": .number(2), "type": .string("bug")]), context: Self.sessionCaller)

        XCTAssertEqual(answer.type, "tracker_type_set")
        XCTAssertEqual(answer.payload["number"], .number(2))
        XCTAssertEqual(answer.payload["type"], .string("bug"))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.taskType, .bug)
        XCTAssertTrue(doc.entries.allSatisfy { !$0.author.hasPrefix("session") })

        let again = try await running.daemon.handle(
            try Self.agent(.setType, ["task": .number(2), "type": .string("bug")]), context: Self.sessionCaller)
        XCTAssertEqual(again.payload["type"], .string("bug"))

        for (number, code) in [(1, "tracker_no_such_item"), (3, "tracker_archived"), (99, "tracker_no_such_item")] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.setType, ["task": .number(Double(number)), "type": .string("debt")]),
                    context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, code, "#\(number)")
        }
        await running.runtime.shutdown()
    }

    /// `set_request` (task 155): a session gives a task and an epic a new
    /// request; the feed notes who, why and the line diff, and the same
    /// request again writes nothing.
    func testASessionEditsARequestAndTheFeedSaysWhatChanged() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        try await Self.owner(project, running, [
            "kind": .string("edit"), "number": .number(2),
            "body": .string("Refund a card.\n\nOnly in the app.\n"),
        ], delivered: nil)
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.agent(.setRequest, [
                "task": .number(2), "text": .string("Refund a card.\n\nIn the app and on the site.\n"),
                "reason": .string("the owner's word\nin the epic"),
            ]),
            context: Self.sessionCaller)

        XCTAssertEqual(answer.type, "tracker_request_set")
        XCTAssertEqual(answer.payload["number"], .number(2))
        XCTAssertEqual(answer.payload["changed"], .bool(true))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(
            doc.body.trimmingCharacters(in: .newlines), "Refund a card.\n\nIn the app and on the site.")
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(
            doc.entries.last?.text.trimmingCharacters(in: .newlines),
            "request edited by tracker: the owner's word in the epic\n"
                + "  Refund a card.\n\n- Only in the app.\n+ In the app and on the site.")
        XCTAssertNil(doc.session, "editing the request does not take the task")

        let entries = doc.entries.count
        let again = try await running.daemon.handle(
            try Self.agent(.setRequest, [
                "task": .number(2), "text": .string("Refund a card.\n\nIn the app and on the site."),
                "reason": .string("again"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(again.payload["changed"], .bool(false))
        let after = try await Self.feed(2, desk, project).count
        XCTAssertEqual(after, entries, "the same request again is no note")

        // An epic's request, which had none.
        let epic = try await running.daemon.handle(
            try Self.agent(.setRequest, [
                "epic": .number(1), "text": .string("Payments of every kind."), "reason": .string("why"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(epic.payload["changed"], .bool(true))
        let epicNote = try await Self.feed(1, desk, project).last?.text.trimmingCharacters(in: .newlines)
        XCTAssertEqual(epicNote, "request edited by tracker: why\n+ Payments of every kind.")
        await running.runtime.shutdown()
    }

    /// `changed` is the desk's word for this call: another edit to the same
    /// text that got in first leaves this one nothing to write. The blank
    /// lines around a request are none of it, so they change nothing (codex
    /// review of task 155, findings 2, 5 and 6).
    func testSetRequestChangedIsTheDesksWordAndBlankEdgesAreNothing() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let daemon = running.daemon
        @Sendable func edit(_ text: String, _ reason: String = "why") async throws -> HelperRouteResponse {
            try await daemon.handle(
                try Self.agent(.setRequest, [
                    "task": .number(2), "text": .string(text), "reason": .string(reason),
                ]),
                context: Self.sessionCaller)
        }
        let first = try await Self.feed(2, desk, project).count
        await daemon.setBeforeAgentWrite {
            await daemon.setBeforeAgentWrite(nil)
            do { _ = try await edit("After", "the other") } catch { XCTFail(String(describing: error)) }
        }
        let late = try await edit("After", "this one")
        XCTAssertEqual(late.payload["changed"], .bool(false), "the other's edit is not this call's")
        let feed = try await Self.feed(2, desk, project)
        XCTAssertEqual(feed.count, first + 1)
        XCTAssertTrue(feed.last?.text.hasPrefix("request edited by tracker: the other") == true)

        let blank = try await edit("\nAfter\n\n")
        XCTAssertEqual(blank.payload["changed"], .bool(false), "blank lines around it are none of it")
        let twice = try await edit("Later\n\n")
        XCTAssertEqual(twice.payload["changed"], .bool(true))
        let again = try await edit("Later\n\n")
        XCTAssertEqual(again.payload["changed"], .bool(false))
        let doc = try await Self.feed(2, desk, project)
        XCTAssertEqual(doc.count, first + 2)
        XCTAssertEqual(
            doc.last?.text.trimmingCharacters(in: .newlines), "request edited by tracker: why\n- After\n+ Later")

        // A line that reads as an entry heading is kept off it as written;
        // the same request again is the request it already is (codex review
        // of task 164, second round, finding 1).
        let heading = "Later\n## 2026-12-07 10:26:53 +05:00 · Анна"
        let headed = try await edit(heading)
        XCTAssertEqual(headed.payload["changed"], .bool(true))
        let same = try await edit(heading)
        XCTAssertEqual(same.payload["changed"], .bool(false), "the same request with a heading line")
        let last = try await Self.feed(2, desk, project)
        XCTAssertEqual(last.count, first + 3)
        await running.runtime.shutdown()
    }

    /// A live session that takes the task between the route's check of its
    /// holder and the desk's write keeps it: the desk checks the holder
    /// again under its lock (codex review of task 155, mutation 1).
    func testSetRequestRefusesATaskTakenWhileItWasOnItsWay() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let daemon = running.daemon
        let live = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        await daemon.setBeforeAgentWrite {
            await daemon.setBeforeAgentWrite(nil)
            do {
                _ = try await desk.apply(.agentStatus(number: 2, by: live, status: .working, slug: nil, expecting: nil))
            } catch { XCTFail(String(describing: error)) }
        }
        let failed = await Self.failureCode {
            try await daemon.handle(
                try Self.agent(.setRequest, [
                    "task": .number(2), "text": .string("New."), "reason": .string("why"),
                ]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(failed, "tracker_taken")
        let feed = try await Self.feed(2, desk, project).map(\.text)
        XCTAssertFalse(feed.contains { $0.hasPrefix("request edited") })
        await running.runtime.shutdown()
    }

    /// A picture an edit of the request named in a line that went is not
    /// shown: its line is drawn as words. The file is deleted (codex review
    /// of task 155, finding 3).
    func testAPictureOnlyAnEditNoteNamesIsNotShown() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let agent = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentEditRequest(
            number: 2, by: agent, text: "See ![](img-1.png)", reason: "a picture", expecting: nil))
        let index = await desk.index()
        let folder = project + "/.tracker/" + (try XCTUnwrap(index.item(2))).folder
        FileManager.default.createFile(atPath: folder + "/img-1.png", contents: Data([1]))
        _ = try await desk.apply(.agentEditRequest(
            number: 2, by: agent, text: "No picture", reason: "gone", expecting: nil))
        let note = try await Self.feed(2, desk, project).last?.text ?? ""
        XCTAssertTrue(note.contains("- See ![](img-1.png)"), note)
        _ = try await desk.apply(.deleteFile(number: 2, name: "img-1.png"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/img-1.png"))
        await running.runtime.shutdown()
    }

    /// `set_request` leaves a task another live session holds to it; one
    /// whose holder is gone, a deferred one and the caller's own are edited.
    /// A closed one, a release, an empty request and a long reason refuse.
    func testSetRequestRefusesAnotherLiveSessionsTaskAndWhatIsClosed() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        for fields: [String: JSONValue] in [
            ["kind": .string("add_task"), "title": .string("Logout")],
            ["kind": .string("add_task"), "title": .string("Dark mode")],
            ["kind": .string("set_status"), "number": .number(4), "status": .string("deferred")],
            ["kind": .string("add_task"), "title": .string("Old login")],
            ["kind": .string("set_status"), "number": .number(5), "status": .string("done")],
        ] {
            try await Self.owner(project, running, fields)
        }
        await running.daemon.runSamplingCycle()
        let live = TrackerAgent(holder: "codex \(Self.codexThread)", author: "session other")
        let dead = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 2, by: live, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 3, by: dead, status: .working, slug: nil, expecting: nil))
        func edit(_ target: [String: JSONValue], text: String = "New.", reason: String = "why") throws
            -> HelperRouteRequest
        {
            try Self.agent(.setRequest, target.merging(["text": .string(text), "reason": .string(reason)]) { $1 })
        }

        for (number, code) in [(2, "tracker_taken"), (5, "tracker_archived"), (99, "tracker_no_such_item")] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(try edit(["task": .number(Double(number))]), context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, code, "#\(number)")
        }
        let asEpic = await Self.failureCode {
            try await running.daemon.handle(try edit(["epic": .number(2)]), context: Self.sessionCaller)
        }
        XCTAssertEqual(asEpic, "tracker_not_an_epic")
        let untouched = try await Self.feed(2, desk, project).map(\.text)
        XCTAssertFalse(untouched.contains { $0.hasPrefix("request edited") })

        for number in [3, 4] {
            let answer = try await running.daemon.handle(
                try edit(["task": .number(Double(number))]), context: Self.sessionCaller)
            XCTAssertEqual(answer.payload["changed"], .bool(true), "#\(number)")
        }
        let holder = try await desk.holder(of: 3)
        XCTAssertEqual(holder, "claude dead-id", "editing the request does not take the task over")
        let deferred = await desk.index().item(4)?.status
        XCTAssertEqual(deferred, .deferred)

        XCTAssertThrowsError(try edit(["release": .number(1)]))
        XCTAssertThrowsError(try edit(["task": .number(3), "epic": .number(1)]))
        XCTAssertThrowsError(try edit([:]))
        XCTAssertThrowsError(try edit(["task": .number(3)], text: " \n\n "))
        XCTAssertThrowsError(try edit(["task": .number(3)], reason: " \n "))
        XCTAssertThrowsError(try edit(["task": .number(3)], reason: String(repeating: "a", count: 501)))
        XCTAssertNoThrow(try edit(["task": .number(3)], reason: String(repeating: "a", count: 500)))
        await running.runtime.shutdown()
    }

    /// The note of an edit keeps both requests, line by line.
    func testTheNoteOfARequestEditIsALineDiff() {
        XCTAssertEqual(
            TrackerDesk.requestEditNote(by: "s", reason: "r", from: "", to: "One\n\nTwo\n"),
            "request edited by s: r\n+ One\n+\n+ Two")
        XCTAssertEqual(
            TrackerDesk.requestEditNote(by: "s", reason: "r", from: "\nA\n\nB\r\nC\n\n", to: "A\nB\nD\n"),
            "request edited by s: r\n  A\n-\n  B\n- C\n+ D")
    }

    /// `add_task` with no `type`: a feature (the owner, 2026-12-04, task 82).
    func testASessionsTaskWithoutAKindIsAFeature() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            try Self.agent(.addTask, ["title": .string("Receipts")]),
            context: Self.sessionCaller
        )

        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.taskType, .feature)
        XCTAssertEqual(doc.status, .open)
        await running.runtime.shutdown()
    }

    func testDescribeTrackerSaysTheLeadAndTheMode() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        let epic = try await running.daemon.handle(try Self.describe(["epic": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(epic.type, "tracker_epic")
        XCTAssertEqual(epic.payload["session"], .string("claude \(Self.claudeSession)"))
        XCTAssertEqual(epic.payload["mode"], .string("auto"))
        guard case let .array(tasks)? = epic.payload["tasks"], case let .object(first)? = tasks.first else {
            return XCTFail("no tasks: \(epic.payload)")
        }
        // A task of the epic works in the epic's mode, whatever its own
        // header says: the session reads the mode the desk goes by (the
        // whole-branch review of the stages plan, I3).
        XCTAssertEqual(first["session"], .null)
        XCTAssertEqual(first["mode"], .string("auto"))

        let task = try await running.daemon.handle(try Self.describe(["task": .number(2)]), context: Self.sessionCaller)
        XCTAssertEqual(task.payload["session"], .null)
        XCTAssertEqual(task.payload["mode"], .string("auto"))
        guard case let .object(item)? = task.payload["item"] else {
            return XCTFail("no item: \(task.payload)")
        }
        XCTAssertEqual(item["mode"], .string("auto"))

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        guard case let .array(items)? = overview.payload["items"], case let .object(head)? = items.first else {
            return XCTFail("no items: \(overview.payload)")
        }
        XCTAssertEqual(head["session"], .string("claude \(Self.claudeSession)"))
        XCTAssertEqual(head["mode"], .string("auto"))

        // The window's list says the same, with a null where nobody holds;
        // its task of the epic says the mode it works in, the epic's (task 7
        // of the stages plan: the window draws its gates by it).
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let rows = try Self.items(listed)
        XCTAssertEqual(rows.first?["session"], .string("claude \(Self.claudeSession)"))
        XCTAssertEqual(rows.first?["mode"], .string("auto"))
        XCTAssertEqual(rows.last?["session"], .null)
        XCTAssertEqual(rows.last?["mode"], .string("auto"))
        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(2)]
            ),
            context: Self.windowCaller
        )
        XCTAssertEqual(window.payload["session"], .null)
        XCTAssertEqual(window.payload["mode"], .string("auto"))
        await running.runtime.shutdown()
    }

    func testAnUndeliveredCommentLeavesTheHolderANote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller
        )

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Look at the form."),
        ])

        let note = await Self.notice(running)
        XCTAssertEqual(
            note, "Saqlume: the owner commented on task 1 \"Fix the login\". Read it with describe_tracker, task 1.")
        // Taken once: the next command finds none.
        let again = await Self.notice(running)
        XCTAssertNil(again)

        // A comment with a picture is told the same: the reading names it.
        let picture = project + "/shot.png"
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: picture))
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("See."),
            "images": .array([.string(picture)]),
        ])
        let withPicture = await Self.notice(running)
        XCTAssertEqual(
            withPicture, "Saqlume: the owner commented on task 1 \"Fix the login\". Read it with describe_tracker, task 1.")
        await running.runtime.shutdown()
    }

    /// A session takes the task while the helper goes to apply the owner's
    /// comment: the comment is for it. The helper read the holder apart
    /// from the change, found none, and the session never heard the comment
    /// (tool/delivery_model, world desk).
    func testATaskTakenJustBeforeTheOwnersCommentLeavesItsHolderANote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let daemon = running.daemon
        await daemon.setBeforeOwnersChange {
            _ = try? await daemon.handle(try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        }

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Look at the form."),
        ])

        XCTAssertEqual(TrackerFormat.parse(try Self.taskFile(project)).session, "claude \(Self.claudeSession)")
        let note = await Self.notice(running)
        XCTAssertEqual(
            note, "Saqlume: the owner commented on task 1 \"Fix the login\". Read it with describe_tracker, task 1.")
        await running.runtime.shutdown()
    }

    /// Two long comments the session has not taken yet both fit the box:
    /// a note carries none of a comment's words.
    func testTwoLongCommentsBothFitTheBox() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller
        )

        for letter in ["я", "ю"] {
            try await Self.owner(project, running, [
                "kind": .string("comment"), "number": .number(1),
                "text": .string(String(repeating: letter, count: 40_000)),
            ])
        }

        let taken = await Self.notice(running)
        let told = "Saqlume: the owner commented on task 1 \"Fix the login\". Read it with describe_tracker, task 1."
        XCTAssertEqual(try XCTUnwrap(taken).components(separatedBy: "\n\n"), [told, told])
        await running.runtime.shutdown()
    }

    /// Setting the mode an epic already has writes nothing, so tells nothing.
    func testASameModeLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        try await Self.owner(project, running, [
            "kind": .string("set_mode"), "number": .number(1), "mode": .string("interactive"),
        ])

        let note = await Self.notice(running)
        XCTAssertNil(note)
        await running.runtime.shutdown()
    }

    func testADeliveredCommentLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller
        )
        let comment: [String: JSONValue] = [
            "kind": .string("comment"), "number": .number(1), "text": .string("Look at the form."),
        ]

        try await Self.owner(project, running, comment, delivered: true)
        // An old window says nothing, which is delivered.
        try await Self.owner(project, running, comment, delivered: nil)

        let note = await Self.notice(running)
        XCTAssertNil(note)
        await running.runtime.shutdown()
    }

    func testNoNoteForAGoneHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let gone = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 1, by: gone, status: .working, slug: nil, expecting: nil))

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])

        let note = await Self.notice(running, session: "dead-id")
        XCTAssertNil(note)
        let live = await Self.notice(running)
        XCTAssertNil(live)
        // The feed keeps it all the same.
        XCTAssertTrue(try Self.taskFile(project).contains("Anyone?"))
        await running.runtime.shutdown()
    }

    func testACommentOnAnUnheldTaskOfAnEpicGoesToItsLead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let comment: [String: JSONValue] = [
            "kind": .string("comment"), "number": .number(2), "text": .string("Refunds first."),
        ]

        // No lead yet: nobody to tell.
        try await Self.owner(project, running, comment)
        let before = await Self.notice(running)
        XCTAssertNil(before)

        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        try await Self.owner(project, running, comment)

        let note = await Self.notice(running)
        XCTAssertEqual(
            note, "Saqlume: the owner commented on task 2 \"Refunds\". Read it with describe_tracker, task 2.")
        await running.runtime.shutdown()
    }

    /// The window would type the owner's word on a task into its epic's lead,
    /// seeing no row of the task's holder; the helper knows the holder live,
    /// leaves it the note and names it in the answer, and the window types
    /// nothing (the window and the helper judged a session's life apart:
    /// the report on the sessions' epics, 2026-11-21).
    func testWordsTheWindowWouldTypeToTheLeadGoToTheLiveHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))

        let answer = try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(2), "text": .string("Refunds first."),
        ], typing: "claude \(Self.claudeSession)")

        XCTAssertEqual(answer.payload["recipient"], .string("claude \(Self.secondSession)"))
        let held = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            held, "Saqlume: the owner commented on task 2 \"Refunds\". Read it with describe_tracker, task 2.")
        let lead = await Self.notice(running)
        XCTAssertNil(lead)
        await running.runtime.shutdown()
    }

    /// The session whose console the window types into is live for the
    /// helper: one its registry has not heard of yet takes the word, and its
    /// epic's live lead is left no note.
    func testTheSessionTheWindowTypesIntoIsLiveToTheHelper() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        let fresh = TrackerAgent(holder: "claude fresh-id", author: "session fresh")
        _ = try await desk.apply(.agentStatus(number: 2, by: fresh, status: .working, slug: nil, expecting: nil))
        let comment: [String: JSONValue] = [
            "kind": .string("comment"), "number": .number(2), "text": .string("Refunds first."),
        ]

        let toHolder = try await Self.owner(project, running, comment, typing: "claude fresh-id")
        // The window typing into the lead, the holder dead to both: one
        // judgment, no note.
        let toLead = try await Self.owner(project, running, comment, typing: "claude \(Self.claudeSession)")

        XCTAssertNil(toHolder.payload["recipient"])
        XCTAssertNil(toLead.payload["recipient"])
        let lead = await Self.notice(running)
        XCTAssertNil(lead)
        let holder = await Self.notice(running, session: "fresh-id")
        XCTAssertNil(holder)
        await running.runtime.shutdown()
    }

    // Task 76: the lead hears of a task of its epic put off, and of one
    // put back in the plan.
    func testTheOwnersDeferralIsTold() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(2), "status": .string("deferred"),
        ])
        let deferred = await Self.notice(running)
        XCTAssertEqual(deferred, "Saqlume: the owner deferred task 2 \"Refunds\".")
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(2), "status": .string("open"),
        ])
        let back = await Self.notice(running)
        XCTAssertEqual(back, "Saqlume: the owner put task 2 \"Refunds\" back in the plan.")
        await running.runtime.shutdown()
    }

    // Task 76: the session holding a task hears it put off, and holds it
    // no more (review of task 76, finding 8 of the helper's side).
    func testTheHolderHearsTheOwnerDeferredItsTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 2, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(2), "status": .string("deferred"),
        ])

        let told = await Self.notice(running)
        XCTAssertEqual(told, "Saqlume: the owner deferred task 2 \"Refunds\".")
        let holder = try await desk.holder(of: 2)
        XCTAssertNil(holder)
        await running.runtime.shutdown()
    }

    func testStatusModeReleaseAndAddedTaskAreTold() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(2), "status": .string("done"),
        ])
        let done = await Self.notice(running)
        XCTAssertEqual(done, "Saqlume: the owner closed task 2 \"Refunds\".")

        try await Self.owner(project, running, [
            "kind": .string("set_mode"), "number": .number(1), "mode": .string("auto"),
        ])
        let auto = await Self.notice(running)
        // By the gates, as the window says it (`trackerToldMode`): «on its
        // own» alone hid that the last gate holds in either mode (review of
        // task 78, finding 1).
        XCTAssertEqual(
            auto,
            "Saqlume: the owner set epic 1 \"Payments\" to auto mode: pass the gates in between "
                + "on your own, wait for the owner's word at the last.")
        try await Self.owner(project, running, [
            "kind": .string("set_mode"), "number": .number(1), "mode": .string("interactive"),
        ])
        let interactive = await Self.notice(running)
        XCTAssertEqual(
            interactive,
            "Saqlume: the owner set epic 1 \"Payments\" to interactive mode: wait for the owner's word "
                + "at every gate you enter.")

        try await Self.owner(project, running, [
            "kind": .string("add_task"), "title": .string("Receipts"), "epic": .number(1),
        ])
        let added = await Self.notice(running)
        XCTAssertEqual(added, "Saqlume: the owner added task 3 \"Receipts\" to epic 1.")
        // A task added outside an epic concerns no session.
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Loose")])
        let loose = await Self.notice(running)
        XCTAssertNil(loose)

        try await Self.owner(project, running, ["kind": .string("release"), "epic": .number(1)])
        let released = await Self.notice(running)
        XCTAssertEqual(
            released, "Saqlume: the owner released epic 1 \"Payments\": stop working on it and its tasks."
        )
        let lead = try await desk.holder(of: 1)
        XCTAssertNil(lead)

        // Taken again, the epic closes once its last task is dropped; both
        // go into the archive and the lead still hears of them.
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        // A task brought back from the archive into the epic is the lead's
        // to hear of; it comes back with no holder of its own.
        try await Self.owner(project, running, ["kind": .string("reopen"), "number": .number(2)])
        let reopened = await Self.notice(running)
        XCTAssertEqual(reopened, "Saqlume: the owner reopened task 2 \"Refunds\".")
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(2), "status": .string("dropped"),
        ])
        let droppedAgain = await Self.notice(running)
        XCTAssertEqual(droppedAgain, "Saqlume: the owner dropped task 2 \"Refunds\".")
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(3), "status": .string("dropped"),
        ])
        let dropped = await Self.notice(running)
        XCTAssertEqual(dropped, "Saqlume: the owner dropped task 3 \"Receipts\".")
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
        ])
        let closedEpic = await Self.notice(running)
        // Closing is an event of the stages: told once, with the clean-up.
        XCTAssertTrue(closedEpic?.hasPrefix(
            "[event 1-1] Saqlume: the owner closed epic 1 \"Payments\".") ?? false, closedEpic ?? "")
        XCTAssertTrue(closedEpic?.contains("Clean up after yourself") ?? false, closedEpic ?? "")
        await running.runtime.shutdown()
    }

    /// A removed item is told to the session it had, from the list before:
    /// its feed is gone with it.
    func testARemoveIsToldToTheHolderItHad() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))

        try await Self.owner(project, running, ["kind": .string("remove"), "number": .number(2)])
        let task = await Self.notice(running)
        XCTAssertEqual(task, "Saqlume: the owner deleted task 2 \"Refunds\": stop working on it.")

        try await Self.owner(project, running, [
            "kind": .string("add_task"), "title": .string("Receipts"), "epic": .number(1),
        ])
        _ = await Self.notice(running)
        try await Self.owner(project, running, [
            "kind": .string("remove"), "number": .number(1), "with_tasks": .bool(false),
        ])
        let heading = await Self.notice(running)
        XCTAssertEqual(
            heading,
            "Saqlume: the owner deleted epic 1 \"Payments\"; its tasks stay, out of the epic: "
                + "stop working on the epic."
        )
        let loose = await desk.index().item(3)
        XCTAssertEqual(loose?.epic, nil)

        try await Self.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Cards")], delivered: nil)
        _ = try await desk.apply(.agentStatus(
            number: 4, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        try await Self.owner(project, running, [
            "kind": .string("remove"), "number": .number(4), "with_tasks": .bool(true),
        ])
        let all = await Self.notice(running)
        XCTAssertEqual(
            all, "Saqlume: the owner deleted epic 4 \"Cards\" with its tasks: stop working on them."
        )

        // Typed by the window: no note.
        _ = try await desk.apply(.agentStatus(
            number: 3, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        try await Self.owner(project, running, ["kind": .string("remove"), "number": .number(3)], delivered: nil)
        let typed = await Self.notice(running)
        XCTAssertNil(typed)
        let left = await desk.index().items
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    func testARefusedChangeLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller
        )

        // A task that is not there, and a release of a task, not an epic.
        for fields: [String: JSONValue] in [
            ["kind": .string("comment"), "number": .number(9), "text": .string("Hello.")],
            ["kind": .string("set_status"), "number": .number(9), "status": .string("done")],
            ["kind": .string("release"), "epic": .number(1)],
            // An entry that is not as the window saw it.
            [
                "kind": .string("comment"), "number": .number(1), "text": .string("Yes."),
                "reply": .object([
                    "entry": .number(0), "at": .string("1999-01-01 00:00"), "author": .string("owner"),
                ]),
            ],
        ] {
            let failed = await Self.failureCode {
                try await Self.owner(project, running, fields)
                return HelperRouteResponse(type: "ok", payload: [:])
            }
            XCTAssertNotNil(failed, "\(fields)")
        }

        let note = await Self.notice(running)
        XCTAssertNil(note)
        await running.runtime.shutdown()
    }

    func testDecodesReopenAndForget() throws {
        let project = "/Users/owner/dev/app"
        func read(_ fields: [String: JSONValue]) throws -> TrackerChange {
            guard case let .trackerChange(_, change, _, _, _) = try Self.change(project, fields) else {
                throw NoRevision()
            }
            return change
        }
        XCTAssertEqual(try read(["kind": .string("reopen"), "number": .number(12)]), .reopen(number: 12))
        XCTAssertEqual(
            try read(["kind": .string("reopen"), "number": .number(12), "delivered": .bool(false)]),
            .reopen(number: 12))
        XCTAssertEqual(
            try read(["kind": .string("forget"), "number": .number(8), "with_tasks": .bool(true)]),
            .forget(number: 8, withTasks: true))
        XCTAssertEqual(
            try read(["kind": .string("forget"), "number": .number(8)]), .forget(number: 8, withTasks: false))
        XCTAssertThrowsError(try read(["kind": .string("reopen")]))
        XCTAssertThrowsError(try read(["kind": .string("reopen"), "number": .number(0)]))
        XCTAssertThrowsError(try read(["kind": .string("reopen"), "number": .number(1), "epic": .number(1)]))
        XCTAssertThrowsError(try read(["kind": .string("forget"), "number": .string("8")]))
        XCTAssertThrowsError(try read([
            "kind": .string("forget"), "number": .number(8), "with_tasks": .string("yes"),
        ]))
        XCTAssertThrowsError(try read([
            "kind": .string("forget"), "number": .number(8), "delivered": .bool(false),
        ]))
        XCTAssertEqual(TrackerChange.reopen(number: 12).summary, "Reopen task 12")
        XCTAssertEqual(TrackerChange.forget(number: 12, withTasks: true).summary, "Forget task 12")
    }

    /// The owner types into the console of another process under the
    /// holder's id — the conversation `/resume`d there: the words go into
    /// none of the holder's feeds. Typed into the holder's own, they do
    /// (task 179).
    func testTheOwnersWordsGoByTheProcessTheyWereTypedInto() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let held = try XCTUnwrap(index.item(1)?.held?.process)
        let other = ProcessIdentity(pid: held.pid + 1000, startTime: held.startTime + 1, uid: held.uid)
        let before = try await desk.task(1).entries.count
        func type(_ words: String, in process: ProcessIdentity) async throws {
            var event = HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: "project", timestamp: Self.now, prompt: words)
            event.process = HookEvent.Process(process)
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        }

        try await type("принимаю", in: other)
        let after = try await desk.task(1).entries.count
        try await type("годится", in: held)

        XCTAssertEqual(after, before, "another process's words")
        let feed = try await desk.task(1).entries
        XCTAssertEqual(feed.last?.text, "годится\n")
        await running.runtime.shutdown()
    }

    /// The owner's words typed into another process under the session's id
    /// are not quoted by the session's own process: a deferred task on
    /// them is refused, and added on the words typed into its own (task 179).
    func testTheOwnersPromptsAreKeptByTheProcessTheyWereTypedInto() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // The session's process, as the desk writes it beside a task taken.
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let desks = await running.daemon.trackerState.desks
        let index = await try XCTUnwrap(desks[project]).index()
        let own = try XCTUnwrap(index.item(1)?.held?.process)
        let other = ProcessIdentity(pid: own.pid + 1000, startTime: own.startTime + 1, uid: own.uid)
        func type(_ words: String, in process: ProcessIdentity) async throws {
            var event = HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: "project", timestamp: Self.now, prompt: words)
            event.process = HookEvent.Process(process)
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        }
        func add() async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.addTask, [
                        "title": .string("Receipts"), "deferred": .bool(true),
                        "quote": .string("отложи задачу на чеки"),
                    ]),
                    context: Self.sessionCaller)
            }
        }

        try await type("отложи задачу на чеки", in: other)
        let refused = await add()
        try await type("отложи задачу на чеки", in: own)
        let added = await add()

        XCTAssertEqual(refused, "tracker_owner_word")
        XCTAssertNil(added)
        await running.runtime.shutdown()
    }

    /// set_task open on a deferred task puts it back into the plan on the
    /// owner's order typed into the session's console since it was
    /// deferred, and refuses it with none, or with words typed before the
    /// deferral (task 187).
    func testSetTaskOpenPutsADeferredTaskBackOnTheOwnersOrder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        func type(_ words: String, at moment: Date? = nil) async throws {
            let event = HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: "project", timestamp: moment ?? fixture.clock.now(), prompt: words)
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
            fixture.clock.advance(by: 60)
        }
        func open(_ quote: String?) async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(
                        .setTask,
                        ["task": .number(1), "status": .string("open")]
                            .merging(quote.map { ["quote": .string($0)] } ?? [:]) { $1 }),
                    context: Self.sessionCaller)
            }
        }
        try await type("#1 верни в план")
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let typedLate = fixture.clock.now()
        fixture.clock.advance(by: 1)
        _ = try await desk.apply(.setStatus(number: 1, status: .deferred))
        fixture.clock.advance(by: 60)

        let unquoted = await open(nil)
        let before = await open("#1 верни в план")
        // Typed before the deferral, its hook heard after it: the hook's
        // moment counts (the codex review of task 187, finding 7).
        try await type("#1 верни в план, пожалуйста", at: typedLate)
        let late = await open("#1 верни в план, пожалуйста")
        try await type("#1 верни в план")
        let back = await open("#1 верни в план")
        // Once back, the same call again is refused and lets go of nothing
        // (finding 11).
        let again = await open("#1 верни в план")

        XCTAssertEqual(unquoted, "tracker_owner_word")
        XCTAssertEqual(before, "tracker_owner_word", "said before the deferral")
        XCTAssertEqual(late, "tracker_owner_word", "typed before the deferral")
        XCTAssertNil(back)
        XCTAssertEqual(again, "tracker_not_deferred")
        let index = await desk.index()
        XCTAssertEqual(index.item(1)?.status, .open)
        let notes = try await desk.task(1).entries.filter { $0.author == "note" }.map(\.text)
        XCTAssertEqual(
            notes.last?.trimmingCharacters(in: .whitespacesAndNewlines),
            "put back in the plan by tracker on the owner's word: #1 верни в план")
        await running.runtime.shutdown()
    }

    /// The window types the owner's comment into the console of another
    /// process under the holder's id — the conversation `/resume`d there:
    /// the helper leaves the holder's process the note and names it in the
    /// answer, for the window to type nothing. Into the holder's own
    /// console the window types it (task 179).
    func testTypingIntoAnotherProcessUnderTheIdLeavesTheHolderTheNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .seconds(600))
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let desks = await running.daemon.trackerState.desks
        let index = await try XCTUnwrap(desks[project]).index()
        let held = try XCTUnwrap(index.item(1)?.held?.process)
        let other = ProcessIdentity(pid: held.pid + 1000, startTime: held.startTime + 1, uid: held.uid)
        _ = await Self.notice(running, from: held)
        let comment: [String: JSONValue] = [
            "kind": .string("comment"), "number": .number(1), "text": .string("Refunds first."),
        ]
        let console = "claude \(Self.claudeSession)"

        let toOther = try await Self.owner(project, running, comment, typing: console, process: other)
        let note = await Self.notice(running, from: held)
        let toHolder = try await Self.owner(project, running, comment, typing: console, process: held)

        XCTAssertEqual(toOther.payload["recipient"], .string(console))
        XCTAssertNil(toOther.payload["word"])
        XCTAssertEqual(
            note, "Saqlume: the owner commented on task 1 \"Fix the login\". Read it with describe_tracker, task 1.")
        XCTAssertNil(toHolder.payload["recipient"])
        XCTAssertNotNil(toHolder.payload["word"])
        await running.runtime.shutdown()
    }

    /// `typing_process` is the console's process, read as a holder's is,
    /// and only beside `typing` (task 179).
    func testTypingProcessGoesWithTheConsole() throws {
        let change: JSONValue = .object(["kind": .string("comment"), "number": .number(1), "text": .string("A")])
        let process = ProcessIdentity(pid: 77, startTime: 5, uid: getuid())
        let read = try HelperRouteRequest.decode(kind: .trackerChange, payload: [
            "project": .string("/Users/owner/dev/app"), "change": change, "typing": .string("claude abc"),
            "typing_process": LiveHelperDaemon.processObject(process),
        ])
        guard case let .trackerChange(_, _, _, _, typingProcess) = read else { return XCTFail("\(read)") }
        XCTAssertEqual(typingProcess, process)
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerChange, payload: [
            "project": .string("/Users/owner/dev/app"), "change": change,
            "typing_process": LiveHelperDaemon.processObject(process),
        ]))
    }

    /// A write's events name the caller's process and another running one
    /// under the same id: the answer is the caller's, and the other's is
    /// told to it (task 179).
    func testTheAnswerOfAWriteIsTheCallersProcessEvent() {
        let mine = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let theirs = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let id = "claude \(Self.claudeSession)"
        let events = [
            TrackerStageEvent(id: "1-1", number: 1, session: id, text: "theirs", process: theirs),
            TrackerStageEvent(id: "2-1", number: 2, session: id, text: "mine", process: mine),
        ]

        let answer = LiveHelperDaemon.answer(
            among: events, to: TrackerAgent(holder: id, author: "session", process: mine),
            running: { _ in true }, oneSession: { _, _ in false })

        XCTAssertEqual(answer?.id, "2-1")
    }

    /// The window names a removed row's process by the row's start, kept to
    /// the millisecond: the helper takes the session's own process for it,
    /// and a start a millisecond off or another pid is none (task 179).
    func testARemovedRowsProcessIsTheSessionsOwn() {
        let own = ProcessIdentity(pid: 4_100, startTime: 1_796_000_000_123_456, uid: 501)
        let other = ProcessIdentity(pid: 4_200, startTime: 1_796_000_000_123_456, uid: 501)
        let sessions = [own, other].map { process in
            TrackedAgentSession(
                id: "row-\(process.pid)", agentSessionID: "A", vendor: .claude, rootIdentity: process,
                state: .waitingInput, stateSource: .hook, cwdBasename: "p", lastSeenAt: Date())
        }
        let asked = ProcessIdentity(pid: 4_100, startTime: 1_796_000_000_123_000, uid: 501)
        let late = ProcessIdentity(pid: 4_100, startTime: 1_796_000_000_124_500, uid: 501)

        XCTAssertEqual(LiveHelperDaemon.rowProcess(asked, among: sessions), own)
        XCTAssertEqual(LiveHelperDaemon.rowProcess(late, among: sessions), late)
    }

    func testTheNewChangesAreStrictlyRead() throws {
        let project = "/Users/owner/dev/app"
        func read(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
            try Self.change(project, fields)
        }
        XCTAssertThrowsError(try read(["kind": .string("set_mode"), "number": .number(1), "mode": .string("x")]))
        XCTAssertThrowsError(try read(["kind": .string("set_mode"), "number": .number(1)]))
        XCTAssertThrowsError(try read([
            "kind": .string("set_mode"), "number": .number(1), "mode": .string("auto"), "who": .string("me"),
        ]))
        XCTAssertThrowsError(try read(["kind": .string("release"), "epic": .number(1), "number": .number(1)]))
        // Task 193: a removed session's holder, as a header names it.
        XCTAssertNoThrow(try read(["kind": .string("release_holder"), "holder": .string("claude 4b1f-9a")]))
        XCTAssertNoThrow(try read(["kind": .string("release_holder"), "holder": .string("codex 019a-77")]))
        for holder in ["claude", "claude ", "agy x", "claude a b", "claude a\nb", ""] {
            XCTAssertThrowsError(
                try read(["kind": .string("release_holder"), "holder": .string(holder)]), holder)
        }
        XCTAssertThrowsError(try read(["kind": .string("release_holder")]))
        // Task 179: the row's process, as the helper's events name it.
        let row = try read([
            "kind": .string("release_holder"), "holder": .string("claude a"),
            "process": .object(["pid": .number(77), "start_time": .number(1_765_000_000_000_000)]),
        ])
        guard case let .trackerChange(_, .releaseHolder(_, process), _, _, _) = row else { return XCTFail("\(row)") }
        XCTAssertEqual(process, ProcessIdentity(pid: 77, startTime: 1_765_000_000_000_000, uid: getuid()))
        XCTAssertNoThrow(try read(["kind": .string("release_holder"), "holder": .string("claude a"), "process": .null]))
        for process: JSONValue in [
            .object(["pid": .number(0), "start_time": .number(1)]), .object(["pid": .number(7)]),
            .object(["pid": .number(7), "start_time": .number(-1)]), .string("7 1"),
            .object(["pid": .number(7), "start_time": .number(1), "uid": .number(0)]),
        ] {
            XCTAssertThrowsError(
                try read(["kind": .string("release_holder"), "holder": .string("claude a"), "process": process]))
        }
        XCTAssertThrowsError(try read([
            "kind": .string("release_holder"), "holder": .string("claude a"), "epic": .number(1),
        ]))
        XCTAssertNoThrow(try read(["kind": .string("remove"), "number": .number(1)]))
        XCTAssertNoThrow(try read([
            "kind": .string("remove"), "number": .number(1), "with_tasks": .bool(true),
            "delivered": .bool(false),
        ]))
        XCTAssertThrowsError(try read(["kind": .string("remove"), "number": .number(1), "epic": .number(1)]))
        XCTAssertThrowsError(try read([
            "kind": .string("remove"), "number": .number(1), "with_tasks": .string("yes"),
        ]))
        XCTAssertThrowsError(try read(["kind": .string("remove")]))
        XCTAssertThrowsError(try read([
            "kind": .string("release"), "epic": .number(1), "delivered": .string("no"),
        ]))
        XCTAssertThrowsError(try read([
            "kind": .string("edit"), "number": .number(1), "delivered": .bool(false),
        ]))
        XCTAssertNoThrow(try read([
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
            "delivered": .bool(false),
        ]))
        XCTAssertNoThrow(try read([
            "kind": .string("add_task"), "title": .string("A"), "delivered": .bool(false),
        ]))
        // `take_task` and `set_task` name an epic or a task, never both.
        XCTAssertThrowsError(try Self.agent(.takeTask, ["task": .number(1), "epic": .number(2)]))
        XCTAssertThrowsError(try Self.agent(.setTask, ["epic": .number(2)]))
        XCTAssertThrowsError(try Self.agent(.setTask, [
            "task": .number(1), "epic": .number(2), "status": .string("open"),
        ]))
    }

    /// `typing` names the session the window types the words into as a
    /// task's header names its holder; anything else is refused.
    func testTypingNamesASession() throws {
        func read(_ typing: JSONValue) throws -> LeaseHolder? {
            let request = try HelperRouteRequest.decode(kind: .trackerChange, payload: [
                "project": .string("/Users/owner/dev/app"),
                "change": .object(["kind": .string("comment"), "number": .number(1), "text": .string("A")]),
                "typing": typing,
            ])
            guard case let .trackerChange(_, _, _, typing, _) = request else { throw NoRevision() }
            return typing
        }
        XCTAssertEqual(
            try read(.string("codex 019a1b2c")), .session(vendor: .codex, sessionID: "019a1b2c"))
        XCTAssertEqual(try read(.string("claude abc")), .session(vendor: .claude, sessionID: "abc"))
        XCTAssertThrowsError(try read(.string("claude")))
        XCTAssertThrowsError(try read(.string("someone abc")))
        XCTAssertThrowsError(try read(.number(1)))
        XCTAssertThrowsError(try read(.null))
        guard case let .trackerChange(_, _, _, none, _) = try Self.change("/Users/owner/dev/app", [
            "kind": .string("comment"), "number": .number(1), "text": .string("A"),
        ]) else { throw NoRevision() }
        XCTAssertNil(none)
    }

    // MARK: - Who is live, in the snapshot

    /// The snapshot names the sessions the helper calls live as `isLive`
    /// judges a holder, but for an id a cycle under way hands on: a session
    /// by the id its agent gave it, in lower case, a Codex thread a window
    /// or a row of its own shows, and one two windows show, which only its
    /// row names.
    func testTheSnapshotNamesTheSessionsTheHelperCallsLive() throws {
        let process = ProcessIdentity(pid: 4_100, startTime: 1, uid: 501)
        func session(_ id: String, _ agentID: String?, _ vendor: AgentVendor) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id, agentSessionID: agentID, vendor: vendor, rootIdentity: process,
                state: .waitingInput, stateSource: .hook, cwdBasename: "p", lastSeenAt: Date()
            )
        }
        let sessions = [
            session("claude-row", "Claude-A", .claude),
            session("claude-unnamed", nil, .claude),
            session("agy-row", "agy-1", .agy),
        ]
        let shape = ProcessTreeShape(
            rootByThread: ["thread-root": process],
            rowByThread: ["thread-row": ProcessIdentity(pid: 0, startTime: 1, uid: 501)]
        )
        let rows = [AgentSession(
            id: "codex-window", vendor: .codex, state: "working", cwdBasename: "p",
            startedAt: Date(), pid: 4_242, threadId: "Thread-Two"
        )]

        let live = LiveHelperDaemon.liveHolders(sessions: sessions, shape: shape, rows: rows)

        XCTAssertEqual(live, [
            "agy agy-1", "claude claude-a", "codex thread-root", "codex thread-row", "codex thread-two",
        ])
        for holder in [
            "claude Claude-A", "agy agy-1", "codex thread-root", "codex thread-row", "codex THREAD-TWO",
            "claude gone", "codex gone", "codex claude-a", "claude thread-root",
        ] {
            let parsed = try XCTUnwrap(LiveHelperDaemon.trackerHolder(holder))
            XCTAssertEqual(
                live.contains(holder.lowercased()),
                LiveHelperDaemon.isLive(parsed, sessions: sessions, shape: shape, rows: rows, goingOn: { _ in false }),
                holder
            )
        }
    }

    /// A stage's clock runs while its holder is busy (task 72): at work, with
    /// subagents or a job under it, or busy by its processor; a session
    /// waiting for the owner, idle or gone is not. A Codex thread is busy by
    /// the session its window belongs to, or by its row.
    func testTheBusyHoldersAreTheSessionsAtWork() {
        func session(_ id: String, _ agentID: String?, _ state: AgentSessionState, pid: Int32) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id, agentSessionID: agentID, vendor: .claude,
                rootIdentity: ProcessIdentity(pid: pid, startTime: 1, uid: 501),
                state: state, stateSource: .hook, cwdBasename: "p", lastSeenAt: Date()
            )
        }
        let sessions = [
            session("a", "A", .working, pid: 1), session("b", "B", .backgroundJob, pid: 2),
            session("c", "C", .runningSubagents, pid: 3), session("d", "D", .activeInferred, pid: 4),
            session("e", "E", .waitingInput, pid: 5), session("f", "F", .waitingPermission, pid: 6),
            session("g", "G", .idleInferred, pid: 7), session("h", "H", .ended, pid: 8),
            session("i", "I", .possiblyStuck, pid: 9), session("j", nil, .working, pid: 10),
        ]
        let shape = ProcessTreeShape(
            rootByThread: [
                "thread-busy": ProcessIdentity(pid: 1, startTime: 1, uid: 501),
                "thread-idle": ProcessIdentity(pid: 5, startTime: 1, uid: 501),
            ],
            rowByThread: [:]
        )
        let rows = [
            AgentSession(
                id: "w1", vendor: .codex, state: "working", cwdBasename: "p", startedAt: Date(), pid: 11,
                threadId: "Row-Busy"),
            AgentSession(
                id: "w2", vendor: .codex, state: "waitingInput", cwdBasename: "p", startedAt: Date(), pid: 12,
                threadId: "row-idle"),
        ]
        XCTAssertEqual(
            LiveHelperDaemon.busyHolders(sessions: sessions, shape: shape, rows: rows),
            ["claude a", "claude b", "claude c", "claude d", "codex thread-busy", "codex row-busy"])
    }

    /// A cycle publishes who is live beside its rows, and so does a snapshot
    /// published again between cycles, as a tracker's revision publishes it:
    /// the window judges a holder by the last it got.
    func testEverySnapshotCarriesTheSessionsTheHelperCallsLive() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, codexThread: Self.codexThread)
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()
        let expected = ["claude \(Self.claudeSession)", "codex \(Self.codexThread)"]
        let cycled = await running.daemon.shared.snapshot()
        XCTAssertEqual(cycled?.liveSessions, expected)

        try await Self.trackerWithATask(project, running)
        let republished = await running.daemon.shared.snapshot()
        XCTAssertEqual(republished?.trackers.map(\.project), [project], "published again")
        XCTAssertEqual(republished?.liveSessions, expected)

        let live = await running.daemon.socket?.router
        let router = try XCTUnwrap(live)
        let request = try RequestEnvelope(requestID: "snapshot-1", type: "get_snapshot", payload: [:])
        let answer = await router.handle(request)
        let payload = try XCTUnwrap(answer.payload)
        // The helper keeps every live holder; on Linux the window hears of
        // the owner's own sessions alone (task 109), and neither here is.
        #if os(Linux)
        let shown: [String] = []
        #else
        let shown = expected
        #endif
        XCTAssertEqual(payload["live_sessions"], .array(shown.map { .string($0) }))
        XCTAssertEqual(try Snapshot(payload: payload).liveSessions, shown)
        await running.runtime.shutdown()
    }

    // MARK: - The archive on the window's wire

    /// The list says what the desk found of git, and of the archive its
    /// version and, per epic, how many archived tasks are done and dropped;
    /// `history` is gone.
    func testListCarriesArchiveVersionAndEpicCounts() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        let none = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertEqual(none.payload["git"], .string("ok"))
        XCTAssertNil(none.payload["history"])
        XCTAssertEqual(none.payload["archive"], .object([
            "version": .null, "writable": .bool(true), "epics": .object([:]),
            "releases": .object([:]),
        ]))

        let desk = try await Self.epicWithATask(project, running)
        try Self.withoutReleases(project)
        try await Self.owner(
            project, running, ["kind": .string("add_task"), "title": .string("Receipts"), "epic": .number(1)])
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Loose")])
        for (number, status) in [(2, "done"), (3, "dropped"), (4, "done")] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string(status),
            ])
        }

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let archived = await desk.index().archive
        let version = try XCTUnwrap(archived?.version)
        XCTAssertEqual(listed.payload["git"], .string("ok"))
        XCTAssertNil(listed.payload["history"])
        // A loose task counts for no epic.
        XCTAssertEqual(listed.payload["archive"], .object([
            "version": .string(version), "writable": .bool(true),
            "epics": .object(["1": .object(["done": .number(1), "dropped": .number(1)])]),
            "releases": .object([:]),
        ]))
        XCTAssertEqual(try Self.items(listed).map { $0["number"] }, [.number(1)])
        await running.runtime.shutdown()
    }

    /// A task done while releases accumulate is archived into the next
    /// release: the list says, per release, how many archived tasks it has.
    func testListCarriesArchivedTaskCountsPerRelease() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Second")])
        for number in [1, 2] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done"),
            ])
        }

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let release = try XCTUnwrap(try Self.items(listed).first { $0["is_release"] == .bool(true) })
        guard case let .number(number)? = release["number"] else { return XCTFail("no number: \(release)") }
        guard case let .object(archive)? = listed.payload["archive"] else { return XCTFail("no archive") }
        XCTAssertEqual(archive["releases"], .object([String(Int(number)): .number(2)]), "\(archive)")
        await running.runtime.shutdown()
    }

    func testListSaysGitIsMissing() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let locate = TrackerHistory.locate
        defer {
            TrackerHistory.locate = locate
            TrackerHistory.foundGit.withLock { $0 = nil }
        }
        TrackerHistory.locate = { nil }
        TrackerHistory.foundGit.withLock { $0 = nil }

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)

        XCTAssertEqual(listed.payload["git"], .string("missing"))
        XCTAssertEqual(listed.payload["exists"], .bool(true))
        XCTAssertEqual(try Self.items(listed).count, 1)
        await running.runtime.shutdown()
    }

    func testArchivePagesStopAt500Rows() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        let rows = (1...600).map { Self.archiveRow($0, title: "Task \($0)") }
        try Self.writeArchive(project, rows)

        let first = try await running.daemon.handle(try Self.archive(project), context: Self.windowCaller)
        XCTAssertEqual(first.type, "tracker_archive")
        let version = TrackerArchive(rows: rows).version
        XCTAssertEqual(first.payload["version"], .string(version))
        XCTAssertNil(first.payload["stale"])
        let firstRows = Self.archiveRows(first)
        XCTAssertEqual(firstRows.count, 500)
        XCTAssertEqual(first.payload["next"], .string("500"))
        // Undated rows: by number, newest first; each one as the file has it.
        XCTAssertEqual(firstRows.first, try Self.fileLine(project, number: 600))
        XCTAssertEqual(firstRows.last?["number"], .number(101))

        let second = try await running.daemon.handle(
            try Self.archive(project, ["version": .string(version), "cursor": .string("500")]),
            context: Self.windowCaller)
        let secondRows = Self.archiveRows(second)
        XCTAssertEqual(secondRows.count, 100)
        XCTAssertEqual(second.payload["next"], .null)
        XCTAssertEqual(
            (firstRows + secondRows).compactMap { $0["number"] }, (1...600).reversed().map { .number(Double($0)) })

        // A cursor past the end is an empty page.
        let past = try await running.daemon.handle(
            try Self.archive(project, ["cursor": .string("900")]), context: Self.windowCaller)
        XCTAssertEqual(Self.archiveRows(past).count, 0)
        XCTAssertEqual(past.payload["next"], .null)
        await running.runtime.shutdown()
    }

    /// Long titles cut a page before 500 rows: the whole answer stays under
    /// 512 KiB, a line the window reads.
    func testArchivePageStaysUnder512KiB() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        let title = String(repeating: "ж/", count: 500)
        try Self.writeArchive(project, (1...600).map { Self.archiveRow($0, title: title) })
        let router = RequestRouter(runtimeHandler: running.daemon)

        var cursor: String?
        var seen: [Int] = []
        var pages = 0
        repeat {
            var payload: [String: JSONValue] = ["project": .string(project)]
            if let cursor { payload["cursor"] = .string(cursor) }
            let answer = await router.handle(
                RequestEnvelope(requestID: "req-1", type: "tracker_archive", payload: payload),
                context: Self.windowCaller)
            XCTAssertNil(answer.error)
            let bytes = try ProtocolCodec.encodeResponse(answer).count
            XCTAssertLessThanOrEqual(bytes, 512 * 1_024)
            let rows = Self.archiveRows(HelperRouteResponse(type: answer.type, payload: answer.payload ?? [:]))
            XCTAssertGreaterThan(rows.count, 0)
            XCTAssertLessThan(rows.count, 500)
            seen += rows.compactMap { row in
                guard case let .number(number)? = row["number"] else { return nil }
                return Int(number)
            }
            switch answer.payload?["next"] {
            case let .string(next)?: cursor = next
            default: cursor = nil
            }
            pages += 1
        } while cursor != nil && pages < 10
        XCTAssertGreaterThan(pages, 1)
        XCTAssertEqual(seen, Array((1...600).reversed()))
        await running.runtime.shutdown()
    }

    /// A page asked for a version the index no longer has says so, with the
    /// one it has, and no rows: the window reads again from the start.
    func testArchiveVersionChangeIsStale() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Second")])
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        let first = try await running.daemon.handle(try Self.archive(project), context: Self.windowCaller)
        let old = try XCTUnwrap(first.payload["version"])
        XCTAssertEqual(Self.archiveRows(first).count, 1)

        let same = try await running.daemon.handle(
            try Self.archive(project, ["version": old]), context: Self.windowCaller)
        XCTAssertNil(same.payload["stale"])
        XCTAssertEqual(Self.archiveRows(same).count, 1)

        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(2), "status": .string("dropped")])
        let stale = try await running.daemon.handle(
            try Self.archive(project, ["version": old, "cursor": .string("0")]), context: Self.windowCaller)

        XCTAssertEqual(stale.type, "tracker_archive")
        XCTAssertEqual(stale.payload["stale"], .bool(true))
        XCTAssertNotEqual(stale.payload["version"], old)
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        guard case let .object(archive)? = listed.payload["archive"] else { return XCTFail("no archive") }
        XCTAssertEqual(stale.payload["version"], archive["version"])
        XCTAssertEqual(stale.payload["rows"], .array([]))
        XCTAssertEqual(stale.payload["next"], .null)
        await running.runtime.shutdown()
    }

    func testArchiveQueryAndNumber() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        try Self.writeArchive(project, [
            Self.archiveRow(1, title: "Mini map", closed: "2026-11-01T10:00:00+05:00"),
            Self.archiveRow(2, title: "Map legend", closed: "2026-11-02T10:00:00+05:00"),
            Self.archiveRow(3, title: "Other", closed: "2026-11-03T10:00:00+05:00"),
        ])
        func numbers(_ payload: [String: JSONValue]) async throws -> [JSONValue?] {
            let answer = try await running.daemon.handle(
                try Self.archive(project, payload), context: Self.windowCaller)
            XCTAssertEqual(answer.payload["next"], .null)
            return Self.archiveRows(answer).map { $0["number"] }
        }

        let all = try await numbers([:])
        XCTAssertEqual(all, [.number(3), .number(2), .number(1)])
        let map = try await numbers(["query": .string("MAP")])
        XCTAssertEqual(map, [.number(2), .number(1)])
        let hash = try await numbers(["query": .string("#3")])
        XCTAssertEqual(hash, [.number(3)])
        let two = try await numbers(["number": .number(2)])
        XCTAssertEqual(two, [.number(2)])
        let none = try await numbers(["number": .number(9)])
        XCTAssertEqual(none, [])

        // A number is one row: no search and no cursor beside it.
        XCTAssertThrowsError(try Self.archive(project, ["number": .number(2), "query": .string("map")]))
        XCTAssertThrowsError(try Self.archive(project, ["number": .number(2), "cursor": .string("0")]))
        XCTAssertThrowsError(try Self.archive(project, ["cursor": .string("-1")]))
        XCTAssertThrowsError(try Self.archive(project, ["cursor": .number(1)]))
        XCTAssertThrowsError(try Self.archive(project, ["version": .string("not a hash")]))
        XCTAssertThrowsError(try Self.archive(project, ["limit": .number(5)]))
        XCTAssertNoThrow(try Self.archive(project, ["version": .null, "query": .null, "cursor": .null]))

        // The owner's alone, as the list is.
        for request in [try Self.archive(project), try Self.archivedTask(project, 1)] {
            let refused = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(refused, "owner_only")
        }
        await running.runtime.shutdown()
    }

    /// Task 82: the page gives the window and sessions the row's kind,
    /// tags and stages; an old row has none of the keys.
    func testTheArchivePageCarriesTheNewKeys() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        var new = Self.archiveRow(2, title: "New")
        new.type = .bug
        new.tags = ["ui"]
        new.cycle = [TrackerArchiveStage(id: "build", name: "Build", gate: false, optional: false)]
        new.stage = "build"
        new.entered = ["build"]
        new.skipped = ["plan"]
        try Self.writeArchive(project, [Self.archiveRow(1, title: "Old"), new])

        let answer = try await running.daemon.handle(try Self.archive(project, [:]), context: Self.windowCaller)

        let rows = Self.archiveRows(answer)
        let newRow = try XCTUnwrap(rows.first { $0["number"] == .number(2) })
        XCTAssertEqual(newRow["type"], .string("bug"))
        XCTAssertEqual(newRow["tags"], .array([.string("ui")]))
        XCTAssertEqual(
            newRow["cycle"],
            .array([.object([
                "id": .string("build"), "name": .string("Build"), "gate": .bool(false), "optional": .bool(false),
            ])]))
        XCTAssertEqual(newRow["stage"], .string("build"))
        XCTAssertEqual(newRow["entered"], .array([.string("build")]))
        XCTAssertEqual(newRow["skipped"], .array([.string("plan")]))
        let oldRow = try XCTUnwrap(rows.first { $0["number"] == .number(1) })
        for key in ["type", "tags", "cycle", "stage", "entered", "skipped"] {
            XCTAssertNil(oldRow[key], key)
        }
        await running.runtime.shutdown()
    }

    /// Task 82: the window's list answers with the index as it is; the old
    /// rows are filled after it, without the answer waiting, and the
    /// archive comes with a new version.
    func testTheListDoesNotWaitForTheFill() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
        ])
        let file = project + "/.tracker/" + TrackerArchive.fileName
        let full = try XCTUnwrap(TrackerArchive.parse(try Data(contentsOf: URL(fileURLWithPath: file))))
        let old = TrackerArchive(
            rows: full.rows.map { row in
                TrackerArchiveRow(
                    number: row.number, kind: row.kind, status: row.status, title: row.title, epic: row.epic,
                    release: row.release, path: row.path, created: row.created, closed: row.closed,
                    commit: row.commit)
            })
        try old.rendered().write(to: URL(fileURLWithPath: file))

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)

        guard case let .object(archive)? = listed.payload["archive"] else { return XCTFail("no archive") }
        XCTAssertEqual(archive["version"], .string(old.version))
        var version = JSONValue.string(old.version)
        for _ in 0..<100 where version == .string(old.version) {
            try await Task.sleep(for: .milliseconds(50))
            version = try await running.daemon.handle(try Self.archive(project, [:]), context: Self.windowCaller)
                .payload["version"] ?? .null
        }
        XCTAssertEqual(version, .string(full.version))
        let filled = try await running.daemon.handle(try Self.archive(project, ["number": .number(1)]), context: Self.windowCaller)
        XCTAssertEqual(Self.archiveRows(filled).first?["type"], .string("feature"))
        await running.runtime.shutdown()
    }

    func testArchivedTaskAnswersSnapshotPath() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(
            project, running,
            ["kind": .string("comment"), "number": .number(1), "text": .string("Seen on iOS.")], delivered: nil)
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        let desks = await running.daemon.trackerState.desks
        let index = try await XCTUnwrap(desks[project]).index()
        let row = try XCTUnwrap(index.archive?.row(1))

        let answer = try await running.daemon.handle(try Self.archivedTask(project, 1), context: Self.windowCaller)

        XCTAssertEqual(answer.type, "tracker_task")
        XCTAssertEqual(answer.payload["archived"], .bool(true))
        XCTAssertNil(answer.payload["lost"])
        XCTAssertNil(answer.payload["tasks"])
        guard case let .object(fields)? = answer.payload["row"] else { return XCTFail("no row") }
        XCTAssertEqual(fields["number"], .number(1))
        XCTAssertEqual(fields["status"], .string("done"))
        XCTAssertEqual(fields["commit"], .string(row.commit))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertFalse(folder.hasPrefix(project), folder)
        XCTAssertTrue(folder.hasSuffix("/\(row.number)-\(row.commit)/" + row.path), folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/task.md"))
        XCTAssertEqual(answer.payload["body"], .string(""))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertTrue(entries.contains { entry in
            guard case let .object(fields) = entry else { return false }
            return fields["text"]?.text?.contains("Seen on iOS.") == true
        })
        guard case let .object(item)? = answer.payload["item"] else { return XCTFail("no item") }
        XCTAssertEqual(item["number"], .number(1))
        XCTAssertEqual(item["title"], .string("Fix the login"))
        XCTAssertEqual(item["status"], .string("done"))
        XCTAssertEqual(item["is_epic"], .bool(false))
        XCTAssertEqual(answer.payload["session"], .null)

        // A live item, or none, is not in the archive.
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Live")])
        for number in [2, 9] {
            let refused = await Self.failureCode {
                try await running.daemon.handle(try Self.archivedTask(project, number), context: Self.windowCaller)
            }
            XCTAssertEqual(refused, "tracker_no_such_item")
        }
        await running.runtime.shutdown()
    }

    /// An archived epic lists the rows of its archived tasks, and its files
    /// without their folders.
    func testArchivedEpicListsItsTasks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try await Self.owner(
            project, running, ["kind": .string("add_task"), "title": .string("Receipts"), "epic": .number(1)])
        for (number, status) in [(2, "done"), (3, "dropped"), (1, "done")] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string(status),
            ])
        }

        let answer = try await running.daemon.handle(try Self.archivedTask(project, 1), context: Self.windowCaller)

        XCTAssertEqual(answer.payload["archived"], .bool(true))
        guard case let .object(item)? = answer.payload["item"] else { return XCTFail("no item") }
        XCTAssertEqual(item["is_epic"], .bool(true))
        XCTAssertEqual(item["title"], .string("Payments"))
        guard case let .array(tasks)? = answer.payload["tasks"] else { return XCTFail("no tasks") }
        let rows = tasks.compactMap { task -> [String: JSONValue]? in
            guard case let .object(fields) = task else { return nil }
            return fields
        }
        XCTAssertEqual(rows.map { $0["number"] }, [.number(2), .number(3)])
        XCTAssertEqual(rows.map { $0["status"] }, [.string("done"), .string("dropped")])
        XCTAssertEqual(rows.map { $0["epic"] }, [.number(1), .number(1)])
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/epic.md"))
        XCTAssertEqual(answer.payload["files"], .array([]))
        await running.runtime.shutdown()
    }

    /// Task 269: the analytics count live tasks and archived ones, for the
    /// owner alone, over the last days, all time or since a change; an
    /// archived feed is read once.
    func testAnalyticsCountLiveAndArchivedTasks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Fix the logout")])
        await running.daemon.runSamplingCycle()
        for number in [1, 2] {
            let task: JSONValue = .number(Double(number))
            _ = try await running.daemon.handle(try Self.agent(.takeTask, ["task": task]), context: Self.sessionCaller)
            _ = try await running.daemon.handle(
                try Self.agent(.setStage, ["task": task, "stage": .string("requirements")]),
                context: Self.sessionCaller)
        }
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        let desks = await running.daemon.trackerState.desks
        let index = try await XCTUnwrap(desks[project]).index()
        XCTAssertNotNil(index.archive?.row(1))
        func analytics(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(
                kind: .trackerAnalytics, payload: fields.merging(["project": .string(project)]) { $1 })
        }

        let all = try await running.daemon.handle(try analytics(["days": .null]), context: Self.windowCaller)

        XCTAssertEqual(all.type, "tracker_analytics")
        XCTAssertEqual(all.payload["tasks"], .number(2))
        XCTAssertEqual(all.payload["unread"], .number(0))
        XCTAssertEqual(all.payload["previous"], .null, "all time has none before")
        guard case let .array(stages)? = all.payload["stages"],
            case let .object(first)? = stages.first,
            case let .object(figures)? = all.payload["figures"],
            case let .object(closed)? = figures["closed_all"]
        else { return XCTFail("no stages or figures: \(all.payload)") }
        XCTAssertEqual(first["stage"], .string("requirements"))
        XCTAssertEqual(first["name"], .string("Requirements"))
        XCTAssertEqual(first["gate"], .bool(true))
        XCTAssertEqual(closed["items"], .array([.number(1)]))
        XCTAssertEqual(all.payload["gates"], .array([.string("trial"), .string("acceptance")]))
        let feeds = await running.daemon.trackerState.archivedFeeds
        XCTAssertEqual(feeds.count, 1)
        // Its reading waits on the history: the socket's next line does not
        // wait on it (codex review of task 102, finding 5).
        XCTAssertTrue(HelperRouteKind.trackerAnalytics.leavesTheLine)

        let week = try await running.daemon.handle(try analytics(["days": .number(7)]), context: Self.windowCaller)
        XCTAssertEqual(week.payload["step"], .string("day"))
        guard case .object? = week.payload["previous"] else { return XCTFail("no period before") }
        let since = try await running.daemon.handle(
            try analytics(["since": .string(ProtocolCodec.wireMoment(fixture.clock.now().addingTimeInterval(-3600)))]),
            context: Self.windowCaller)
        XCTAssertEqual(since.type, "tracker_analytics")
        for wrong: [String: JSONValue] in [
            [:], ["days": .number(5)], ["days": .number(7), "since": .string("2026-12-12T10:00:00Z")],
            ["since": .string("yesterday")],
        ] {
            XCTAssertThrowsError(try analytics(wrong), "\(wrong)")
        }

        let refused = await Self.failureCode {
            try await running.daemon.handle(try analytics(["days": .null]), context: Self.sessionCaller)
        }
        XCTAssertEqual(refused, "owner_only")
        await running.runtime.shutdown()
    }

    /// Task 424: in a project whose list is the post, a new task is a post,
    /// goes by the post's stages and is archived with them; the analytics
    /// count it closed under its key and name the stages of a task with no
    /// type, the post's.
    func testAnalyticsCountAPostByItsOwnStages() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try TrackerTypedProject.choice(
            in: project, workflow: TrackerTypedProject.list("post"), types: ["post": TrackerTypedProject.postFile])
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Launch post")])
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(try Self.agent(.takeTask, ["task": .number(2)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["task": .number(2), "stage": .string("draft")]), context: Self.sessionCaller)
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(2), "status": .string("done")])
        let desks = await running.daemon.trackerState.desks
        let row = try await XCTUnwrap(desks[project]).index().archive?.row(2)
        XCTAssertEqual(row?.type, TrackerTypedProject.post)
        XCTAssertEqual(row?.cycle?.map(\.id), ["draft", "out"])

        let answer = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)

        guard case let .array(stages)? = answer.payload["stages"],
            case let .object(figures)? = answer.payload["figures"], case let .object(closed)? = figures["closed"],
            case let .object(posts)? = closed["post"]
        else { return XCTFail("no post closed: \(answer.payload)") }
        // The post's first, a task with no type's; then those of task 1's
        // type, the feature's, which a task counted goes by, though the
        // list has it not (review of task 424, round 1, finding 6).
        let ids = stages.compactMap { $0.field("stage") }
        XCTAssertEqual(Array(ids.prefix(2)), [.string("draft"), .string("out")])
        let workflow = await running.daemon.trackerWorkflow(project: project)
        let feature = try XCTUnwrap(workflow.type(.feature)?.cycle)
        XCTAssertEqual(Array(ids.dropFirst(2)), feature.stages.map { .string($0.id) })
        guard case let .array(gates)? = answer.payload["gates"] else { return XCTFail("no gates: \(answer.payload)") }
        XCTAssertEqual(gates.first, .string("out"))
        XCTAssertEqual(
            Array(gates.dropFirst()), TrackerAnalytics.watchedGates(feature).map(JSONValue.string))
        XCTAssertEqual(posts["items"], .array([.number(2)]))
        await running.runtime.shutdown()
    }

    /// The paths an archived snapshot was read at, for a test that counts them.
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ path: String) { lock.withLock { all.append(path) } }
        var paths: [String] { lock.withLock { all } }
    }

    /// Two tasks taken to their first stage and closed: two archived rows.
    private static func twoArchivedTasks(
        _ project: String, _ running: RunningDaemon, type: String? = nil
    ) async throws {
        try await Self.trackerWithATask(project, running)
        var second: [String: JSONValue] = ["kind": .string("add_task"), "title": .string("Fix the logout")]
        if let type { second["type"] = .string(type) }
        try await Self.owner(project, running, second)
        await running.daemon.runSamplingCycle()
        for number in [1, 2] {
            let task: JSONValue = .number(Double(number))
            _ = try await running.daemon.handle(try Self.agent(.takeTask, ["task": task]), context: Self.sessionCaller)
            _ = try await running.daemon.handle(
                try Self.agent(.setStage, ["task": task, "stage": .string("requirements")]),
                context: Self.sessionCaller)
        }
        for number in [1, 2] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done"),
            ])
        }
    }

    private static func analytics(_ project: String, _ fields: [String: JSONValue] = [:]) throws
        -> HelperRouteRequest
    {
        try HelperRouteRequest.decode(
            kind: .trackerAnalytics,
            payload: ["project": .string(project), "days": .null].merging(fields) { $1 })
    }

    /// Task 165: a second asking while the first still reads the archive
    /// waits on that reading: each archived feed is read once.
    func testTwoAnalyticsAskingsReadAnArchivedFeedOnce() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let reads = Reads()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/task.md") {
                reads.add(path)
                Thread.sleep(forTimeInterval: 0.3)
            }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        let request = try Self.analytics(project)

        async let first = daemon.handle(request, context: Self.windowCaller)
        async let second = daemon.handle(request, context: Self.windowCaller)
        let answers = try await [first, second]

        XCTAssertEqual(answers.map { $0.payload["tasks"] }, [.number(2), .number(2)])
        XCTAssertEqual(reads.paths.count, 2, "\(reads.paths)")
        XCTAssertEqual(Set(reads.paths).count, 2)
        _ = try await daemon.handle(request, context: Self.windowCaller)
        XCTAssertEqual(reads.paths.count, 2)
        await running.runtime.shutdown()
    }

    /// Task 165: an archived task whose snapshot the history lacks is read
    /// once, and the figures say how many they could not read. A path its
    /// commit lacks stands lost however the history moves; a commit the
    /// history lacks, as of a shallow clone, is read again on every asking
    /// (codex review of task 165, round 3, findings 3 and 4).
    func testALostSnapshotIsCountedAndNotReadAgain() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        var rows = try await desk.index().archive?.rows ?? []
        let commit = try XCTUnwrap(rows.first?.commit)
        rows.append(TrackerArchiveRow(
            number: 9, kind: .task, status: .done, title: "Lost", epic: nil, path: "9-task",
            created: nil, closed: nil, commit: commit))
        for number in [10, 11] {
            rows.append(TrackerArchiveRow(
                number: number, kind: .task, status: .done, title: "Unread", epic: nil, path: "\(number)-task",
                created: nil, closed: nil, commit: String(repeating: "f", count: 40)))
        }
        try Self.writeArchive(project, rows)
        let reads = Reads()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/task.md") { reads.add(path) }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        func count(_ prefix: String) -> Int { reads.paths.filter { $0.hasPrefix(prefix) }.count }
        // The commit the history lacks is asked once a reading, not once a
        // file (codex review of task 165, round 4, finding 4).
        func absent() -> Int { count("10-task/") + count("11-task/") }

        let first = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(first.payload["unread"], .number(3))
        XCTAssertEqual(first.payload["tasks"], .number(2))
        XCTAssertEqual(count("9-task/"), 1)
        XCTAssertEqual(absent(), 1)
        let again = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(again.payload["unread"], .number(3))
        XCTAssertEqual(count("9-task/"), 1, "not read again")
        XCTAssertEqual(absent(), 2, "read again")

        // A write moves the history on: the lost one stays lost.
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Later")])
        let moved = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(moved.payload["unread"], .number(3))
        XCTAssertEqual(count("9-task/"), 1)
        XCTAssertEqual(reads.paths.count, 6, "the others stay read: \(reads.paths)")
        await running.runtime.shutdown()
    }

    /// Task 165: an old archive row without its type takes it from the
    /// snapshot's header the analytics read anyway: the closed are counted
    /// by it before the index is filled.
    func testAnArchivedRowWithoutATypeTakesItFromTheSnapshot() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running, type: "bug")
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let rows = try await desk.index().archive?.rows ?? []
        XCTAssertEqual(rows.first { $0.number == 2 }?.type, .bug)
        XCTAssertNotNil(rows.first { $0.number == 2 }?.cycle, "a row with its cycle is not filled again")
        try Self.writeArchive(project, rows.map {
            var row = $0
            row.type = nil
            return row
        })

        let answer = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)

        guard case let .object(figures)? = answer.payload["figures"], case let .object(closed)? = figures["closed"],
            case let .object(bugs)? = closed["bug"]
        else { return XCTFail("no bugs closed: \(answer.payload)") }
        XCTAssertEqual(bugs["items"], .array([.number(2)]))
        await running.runtime.shutdown()
    }

    /// A reading of a snapshot held until the test lets it go.
    private final class Hold: @unchecked Sendable {
        private let lock = NSLock()
        private let gate = DispatchSemaphore(value: 0)
        private var began = false
        private var used = false
        /// Whether this call is the one held: the first, once.
        func take() -> Bool {
            lock.withLock {
                if used { return false }
                used = true
                return true
            }
        }
        func wait() {
            lock.withLock { began = true }
            gate.wait()
        }
        var hasBegun: Bool { lock.withLock { began } }
        func letGo() { gate.signal() }
    }

    private static func untilBegun(_ hold: Hold) async throws {
        for _ in 0..<500 where !hold.hasBegun { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(hold.hasBegun, "the held reading began")
    }

    /// An archived epic, 50, and its archived task, 51, returned from the
    /// trial to build with the words the epic's feed said to it, `words`
    /// of the epic's commit: as the tests' `show` gives them.
    private static func archivedTaskOfAnEpic(_ project: String, epicCommit: String) throws {
        try writeArchive(project, [
            TrackerArchiveRow(
                number: 50, kind: .epic, status: .closed, title: "Epic", epic: nil, path: "50-epic",
                created: nil, closed: nil, commit: epicCommit),
            TrackerArchiveRow(
                number: 51, kind: .task, status: .done, title: "Task", epic: 50, path: "50-epic/51-task",
                created: nil, closed: nil, commit: String(repeating: "c", count: 40)),
        ])
    }

    private static func epicWordsShow(_ root: String, _ revision: String, _ path: String) -> TrackerHistory.Shown {
        if path.hasSuffix("/task.md") {
            return .file(Data("""
                ---
                title: Task
                type: bug
                ---
                Body.

                ## 2026-12-05 10:00 · note
                stage build by s

                ## 2026-12-05 10:20 · note
                stage trial by s

                ## 2026-12-05 10:30 · note
                returned to stage build by owner

                """.utf8))
        }
        let words = revision.hasPrefix("b") ? "note b" : "note a"
        return .file(Data("---\ntitle: Epic\n---\nBody.\n\n## 2026-12-05 10:30 · owner\n#51 \(words)\n".utf8))
    }

    private static func buildWords(_ project: String, _ running: RunningDaemon) async throws -> [JSONValue?] {
        let build = try await stageFigures(project, running, "build")
        guard case let .array(comments)? = build["comments"] else { return [] }
        return comments.map { comment in
            if case let .object(fields) = comment { fields["words"] } else { nil }
        }
    }

    /// Codex review of task 165, round 3, finding 1: an archived task's
    /// way takes its epic's words from the snapshot the epic's row names
    /// now, not from the one an earlier asking read.
    func testAnArchivedTasksEpicWordsAreOfItsRowsSnapshot() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let reads = Reads()
        await running.daemon.setArchivedShow { root, revision, path in
            reads.add(path)
            return Self.epicWordsShow(root, revision, path)
        }
        try Self.archivedTaskOfAnEpic(project, epicCommit: String(repeating: "a", count: 40))
        let first = try await Self.buildWords(project, running)
        XCTAssertEqual(first, [.string("#51 note a")])

        try Self.archivedTaskOfAnEpic(project, epicCommit: String(repeating: "b", count: 40))
        let second = try await Self.buildWords(project, running)
        XCTAssertEqual(second, [.string("#51 note b")])
        XCTAssertEqual(reads.paths.filter { $0.hasSuffix("/task.md") }.count, 1, "the task's read once")
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 3, finding 2: git failing to give an
    /// archived task's epic leaves the task unread this asking, not read
    /// without the owner's words; the next asking reads the epic again.
    func testAnEpicGitFailedToGiveLeavesItsTaskUnread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let failed = Hold()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/epic.md"), failed.take() { return .failed }
            return Self.epicWordsShow(root, revision, path)
        }
        try Self.archivedTaskOfAnEpic(project, epicCommit: String(repeating: "a", count: 40))
        let daemon = running.daemon

        let once = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        // The task and its epic, whose feed the offers are read from too
        // (task 269).
        XCTAssertEqual(once.payload["unread"], .number(2))
        let words = try await Self.buildWords(project, running)
        XCTAssertEqual(words, [.string("#51 note a")])
        let again = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(again.payload["unread"], .number(0))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 5, finding 3: an archived task of an
    /// epic neither the list nor the archive has is unread, its way not
    /// whole.
    func testAnEpicNoneHasLeavesItsTaskUnread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        await running.daemon.setArchivedShow { root, revision, path in Self.epicWordsShow(root, revision, path) }
        try Self.writeArchive(project, [
            TrackerArchiveRow(
                number: 51, kind: .task, status: .done, title: "Task", epic: 50, path: "50-epic/51-task",
                created: nil, closed: nil, commit: String(repeating: "c", count: 40))
        ])

        let answer = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(answer.payload["unread"], .number(1))
        XCTAssertEqual(answer.payload["tasks"], .number(0))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 5, finding 3: an archived task of a
    /// live epic whose file cannot be read is unread, its way not whole;
    /// the file readable again, it is taken.
    func testALiveEpicUnreadLeavesItsArchivedTaskUnread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let items = await desk.index().items
        let epic = try XCTUnwrap(items.first { $0.isEpic })
        await running.daemon.setArchivedShow { root, revision, path in Self.epicWordsShow(root, revision, path) }
        try Self.writeArchive(project, [
            TrackerArchiveRow(
                number: 51, kind: .task, status: .done, title: "Task", epic: epic.number, path: "51-task",
                created: nil, closed: nil, commit: String(repeating: "c", count: 40))
        ])
        let file = project + "/" + TrackerScan.folderName + "/" + epic.folder + "/epic.md"
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) }
        let daemon = running.daemon

        let unread = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(unread.payload["unread"], .number(1))
        XCTAssertEqual(unread.payload["tasks"], .number(0))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        let read = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(read.payload["unread"], .number(0))
        XCTAssertEqual(read.payload["tasks"], .number(1))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 5, finding 7: the epic's words
    /// `addressed` gives to no task (0) are kept for none.
    func testAnEpicsWordsToNoTaskAreKeptForNone() {
        let epic = TrackerFormat.parse("""
            ---
            title: Эпик
            addressed: 0=0,1=2
            ---
            Body.

            ## 2026-12-05 10:00 · owner
            принимаю

            ## 2026-12-05 10:05 · owner
            дизайн принимаю

            """)

        let words = LiveHelperDaemon.epicWords(epic)

        XCTAssertEqual(words.keys.sorted(), [2])
        XCTAssertEqual(words[2]?.map { $0.text.trimmingCharacters(in: .newlines) }, ["дизайн принимаю"])
    }

    /// The codex review of task 170, round 4: the owner's words are said
    /// line by line, so a line naming another task leaves the stages'
    /// count the words of the addressee's.
    func testTheStagesCountReadsTheWordsLineByLine() {
        let epic = TrackerFormat.parse("""
            ---
            title: Эпик
            addressed: 0=2
            ---
            Body.

            ## 2026-12-05 10:00 · owner
            принимаю
            бери #143

            """)
        XCTAssertEqual(LiveHelperDaemon.epicWords(epic).keys.sorted(), [2, 143])
        let task = TrackerFormat.parse("""
            ---
            title: Задача
            addressed: 0=2
            ---
            Body.

            ## 2026-12-05 10:00 · owner
            принимаю
            бери #143

            """)
        XCTAssertEqual(LiveHelperDaemon.ownEntries(of: 2, feed: task).count, 1)
        XCTAssertEqual(LiveHelperDaemon.ownEntries(of: 143, feed: task).count, 1)
    }

    /// Task 156: a comment in the task's own feed is its own whole, though
    /// every line names another task; console words naming another task
    /// are not.
    func testTheStageFiguresHearACommentNamingAnotherTask() {
        let task = TrackerFormat.parse("""
            ---
            title: Задача
            commented: 0
            ---
            Body.

            ## 2026-12-05 10:00 · owner
            оставь это #83

            ## 2026-12-05 10:01 · owner
            #83 бери

            """)
        XCTAssertEqual(LiveHelperDaemon.ownEntries(of: 2, feed: task).map(\.text), ["оставь это #83\n"])
    }

    /// Codex review of task 165, round 5, finding 1: git failing one file of
    /// a commit the history has leaves the commit's other files read.
    func testOneFileGitFailedLeavesItsCommitsOthersRead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let rows = try await desk.index().archive?.rows ?? []
        let commit = try XCTUnwrap(rows.first?.commit)
        await running.daemon.setArchivedShow { root, revision, path in
            path.hasPrefix("1-lost/") ? .failed : Self.epicWordsShow(root, revision, path)
        }
        try Self.writeArchive(project, ["1-lost", "2-read"].enumerated().map { place, path in
            TrackerArchiveRow(
                number: place + 1, kind: .task, status: .done, title: "Task", epic: nil, path: path,
                created: nil, closed: nil, commit: commit)
        })

        let answer = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(answer.payload["unread"], .number(1))
        XCTAssertEqual(answer.payload["tasks"], .number(1))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 5, finding 6: what is kept of an
    /// archived task's snapshot is of its number: a row whose number is put
    /// right reads its snapshot again for it.
    func testARowsNumberPutRightReadsItsSnapshotAgain() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let reads = Reads()
        await running.daemon.setArchivedShow { root, revision, path in
            reads.add(path)
            return Self.epicWordsShow(root, revision, path)
        }
        func row(_ number: Int) -> TrackerArchiveRow {
            TrackerArchiveRow(
                number: number, kind: .task, status: .done, title: "Task", epic: nil, path: "2-task",
                created: nil, closed: nil, commit: String(repeating: "c", count: 40))
        }
        try Self.writeArchive(project, [row(1)])
        _ = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(reads.paths.count, 1)
        try Self.writeArchive(project, [row(2)])
        _ = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(reads.paths.count, 2, "read again for its right number")
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 4, finding 2: an archived task whose
    /// epic's snapshot the history lacks is unread, its way not whole.
    func testAnEpicTheHistoryLacksLeavesItsTaskUnread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/epic.md") { return .missing }
            return Self.epicWordsShow(root, revision, path)
        }
        try Self.archivedTaskOfAnEpic(project, epicCommit: String(repeating: "a", count: 40))
        let daemon = running.daemon
        func answer(_ fields: [String: JSONValue]) async throws -> [String: JSONValue] {
            try await daemon.handle(try Self.analytics(project, fields), context: Self.windowCaller).payload
        }

        let all = try await answer([:])
        // The task and its epic, whose feed the offers are read from too
        // (task 269).
        XCTAssertEqual(all["unread"], .number(2))
        XCTAssertEqual(all["tasks"], .number(0))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 4, finding 1: an asking with the
    /// archive read sorts no epic's words out again for every task. The
    /// sortings are counted, not timed: a clock read under the load of a
    /// full check went past any bound that still caught the fault (task
    /// 298).
    func testAWarmAskingOfAManyTaskEpicSortsNoWordsOut() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let tasks = 300
        var rows = [
            TrackerArchiveRow(
                number: 500, kind: .epic, status: .closed, title: "Epic", epic: nil, path: "500-epic",
                created: nil, closed: nil, commit: String(repeating: "a", count: 40))
        ]
        for number in 1...tasks {
            rows.append(TrackerArchiveRow(
                number: 500 + number, kind: .task, status: .done, title: "Task", epic: 500,
                path: "500-epic/\(500 + number)-task", created: nil, closed: nil,
                commit: String(repeating: "c", count: 40)))
        }
        try Self.writeArchive(project, rows)
        let words = (1...tasks).map { "## 2026-12-05 10:30 · owner\n#\(500 + $0) note\n" }.joined(separator: "\n")
        let epic = Data("---\ntitle: Epic\n---\nBody.\n\n\(words)".utf8)
        await running.daemon.setArchivedShow { root, revision, path in
            path.hasSuffix("/epic.md") ? .file(epic) : Self.epicWordsShow(root, revision, path)
        }
        let sortings = Reads()
        await running.daemon.setEpicSorted { sortings.add("epic") }
        let daemon = running.daemon
        let request = try Self.analytics(project)
        let cold = try await daemon.handle(request, context: Self.windowCaller)
        XCTAssertEqual(cold.payload["tasks"], .number(Double(tasks)))
        XCTAssertEqual(sortings.paths.count, 1, "the epic's snapshot, sorted out once")

        let warm = try await daemon.handle(request, context: Self.windowCaller)
        XCTAssertEqual(warm.payload["tasks"], .number(Double(tasks)))
        XCTAssertEqual(sortings.paths.count, 1, "a warm asking sorts no words out")
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 3, finding 7: an asking while a
    /// reading is under way waits on it, whatever the history's head has
    /// become: a snapshot reads the same at any head.
    func testAReadingUnderWayIsWaitedOnAtAnyHead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let rows = try await desk.index().archive?.rows ?? []
        let first = try XCTUnwrap(rows.first { $0.number == 1 })
        try Self.writeArchive(project, [first])
        let hold = Hold()
        let reads = Reads()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/task.md") { reads.add(path) }
            if path.hasPrefix(first.path + "/"), hold.take() { hold.wait() }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        async let held = daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        try await Self.untilBegun(hold)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Later")])
        try Self.writeArchive(project, [first])

        async let next = daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        try await Task.sleep(nanoseconds: 300_000_000)
        hold.letGo()
        let answers = try await [held, next]
        // The archived one and, of the second asking, the live one added.
        XCTAssertEqual(answers.map { $0.payload["tasks"] }, [.number(1), .number(2)])
        XCTAssertEqual(reads.paths.filter { $0.hasPrefix(first.path + "/") }.count, 1, "\(reads.paths)")
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, round 2, finding 5: git failing once is
    /// no missing snapshot: the next asking reads it again.
    func testAFailureOfGitIsReadAgain() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let failed = Hold()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/task.md"), failed.take() { return .failed }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        let once = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(once.payload["unread"], .number(1))
        let again = try await daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(again.payload["unread"], .number(0))
        XCTAssertEqual(again.payload["tasks"], .number(2))
        await running.runtime.shutdown()
    }

    /// The history answers a file it has, and says it lacks one its commit
    /// lacks; a commit or a tree it does not have is a failure, the file
    /// had once the tree is back (codex review of task 165, round 2,
    /// finding 5; round 3, findings 3 and 4).
    func testTheHistoryTellsAMissFromAFile() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let rows = try await desk.index().archive?.rows ?? []
        let row = try XCTUnwrap(rows.first)
        let root = await desk.root
        guard case .file = TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md") else {
            return XCTFail("no file")
        }
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: row.path + "/nope.md"), .missing)
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: "9-task/task.md"), .missing)
        XCTAssertEqual(
            TrackerHistory.shown(root, revision: String(repeating: "f", count: 40), path: row.path + "/task.md"),
            .failed)
        XCTAssertEqual(TrackerHistory.shown("/nonexistent-\(UUID())", revision: "HEAD", path: "x"), .failed)
        // The task's folder's tree lost from the history, and back.
        let tree = TrackerHistory.run(["rev-parse", "\(row.commit):\(row.path)"], root: root)
        let hash = String(decoding: tree.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(tree.status, 0)
        let object = root + "/.git/objects/" + hash.prefix(2) + "/" + hash.dropFirst(2)
        try FileManager.default.moveItem(atPath: object, toPath: object + ".away")
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md"), .failed)
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: "9-task/task.md"), .missing)
        try FileManager.default.moveItem(atPath: object + ".away", toPath: object)
        guard case .file = TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md") else {
            return XCTFail("no file once the tree is back")
        }
        // A name is taken literally; a folder is no file (codex review of
        // task 165, round 4, finding 3).
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: "*/task.md"), .missing)
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: row.path), .missing)
        // A commit put in another's place leaves the history's own (round
        // 4, finding 5).
        let other = try XCTUnwrap(rows.first { $0.commit != row.commit })
        let own = TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md")
        XCTAssertEqual(TrackerHistory.run(["replace", row.commit, other.commit], root: root).status, 0)
        let plain = TrackerHistory.run(["show", "\(row.commit):\(row.path)/task.md"], root: root)
        XCTAssertNotEqual(plain.status == 0 ? .file(plain.output) : .failed, own, "the replacement is in place")
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md"), own)
        // The path as an archive row may spell it (round 5, finding 5).
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: "./" + row.path + "//task.md"), own)

        // A blob lost from the history fails its file alone: another file
        // of the commit is read (round 5, finding 1).
        let listed = TrackerHistory.run(
            ["--no-replace-objects", "ls-tree", "-r", "-z", "--full-name", row.commit], root: root)
        let files = listed.output.split(separator: 0).compactMap { record -> (blob: String, path: String)? in
            let line = String(decoding: record, as: UTF8.self)
            guard let tab = line.firstIndex(of: "\t") else { return nil }
            let fields = line[..<tab].split(separator: " ")
            guard fields.count == 3, fields[1] == "blob" else { return nil }
            return (String(fields[2]), String(line[line.index(after: tab)...]))
        }
        let task = try XCTUnwrap(files.first { $0.path == row.path + "/task.md" })
        let sibling = try XCTUnwrap(files.first { $0.blob != task.blob }, "\(files.map(\.path))")
        let blobFile = root + "/.git/objects/" + task.blob.prefix(2) + "/" + task.blob.dropFirst(2)
        try FileManager.default.moveItem(atPath: blobFile, toPath: blobFile + ".away")
        let both = TrackerHistory.shownAll(root, revision: row.commit, paths: [task.path, sibling.path])
        XCTAssertEqual(both[task.path], .failed)
        guard case .file = both[sibling.path] else { return XCTFail("the sibling unread: \(String(describing: both))") }
        try FileManager.default.moveItem(atPath: blobFile + ".away", toPath: blobFile)

        // A blob put in another's place leaves the history's own (round 5,
        // finding 9).
        XCTAssertEqual(TrackerHistory.run(["replace", task.blob, sibling.blob], root: root).status, 0)
        XCTAssertEqual(TrackerHistory.shown(root, revision: row.commit, path: task.path), own)

        // A thousand files of a commit are a few runs of git, not one or
        // two a file (round 5, finding 2).
        let many = (1...1000).map { "\($0)-gone/task.md" } + [task.path]
        // Runs, not seconds: how long they take depends on how busy the Mac
        // is.
        let before = TrackerHistory.runs.withLock { $0[root, default: 0] }
        let all = TrackerHistory.shownAll(root, revision: row.commit, paths: many)
        // Four `ls-tree` of 256 paths and one `cat-file --batch`.
        XCTAssertLessThanOrEqual(
            TrackerHistory.runs.withLock { $0[root, default: 0] } - before, 10, "a thousand files at once")
        XCTAssertEqual(all.count, many.count)
        XCTAssertEqual(all["1-gone/task.md"], .missing)
        XCTAssertEqual(all[task.path], own)
        await running.runtime.shutdown()
    }

    /// Review of task 165, round 6, finding 1: a tree the history lacks
    /// fails only the files under it, and finding them takes a few runs of
    /// git, not one a file, on every reading. Runs are counted, not
    /// seconds: under a busy Mac's load a reading took 2 of the 3 seconds
    /// it once was given.
    func testALostTreeFailsItsFilesQuickly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lost-tree-\(UUID())").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        var paths: [String] = []
        for folder in ["a", "b"] {
            for number in 1...600 {
                let path = "\(folder)/\(number)/task.md"
                try FileManager.default.createDirectory(
                    atPath: root + "/\(folder)/\(number)", withIntermediateDirectories: true)
                try Data("\(path)\n".utf8).write(to: URL(fileURLWithPath: root + "/" + path))
                paths.append(path)
            }
        }
        let identity = ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "gc.auto=0"]
        XCTAssertEqual(TrackerHistory.run(identity + ["init", "-q"], root: root).status, 0)
        XCTAssertEqual(TrackerHistory.run(identity + ["add", "-A"], root: root).status, 0)
        XCTAssertEqual(TrackerHistory.run(identity + ["commit", "-qm", "all"], root: root).status, 0)
        let head = TrackerHistory.run(["rev-parse", "HEAD"], root: root)
        let commit = String(decoding: head.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        func away(_ tree: String) throws -> () throws -> Void {
            let asked = TrackerHistory.run(["rev-parse", "\(commit)^{tree}" + (tree.isEmpty ? "" : ":\(tree)")], root: root)
            let hash = String(decoding: asked.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(asked.status, 0)
            let object = root + "/.git/objects/" + hash.prefix(2) + "/" + hash.dropFirst(2)
            try FileManager.default.moveItem(atPath: object, toPath: object + ".away")
            return { try FileManager.default.moveItem(atPath: object + ".away", toPath: object) }
        }
        func read(_ lost: String, _ check: ([String: TrackerHistory.Shown]) -> Void) throws {
            let back = try away(lost)
            for _ in 1...2 {
                let before = TrackerHistory.runs.withLock { $0[root, default: 0] }
                let all = TrackerHistory.shownAll(root, revision: commit, paths: paths)
                // 31 runs with `a/7` lost, 29 with `b`, 15 with the root's
                // tree; one a file, as before, was thousands.
                let ran = TrackerHistory.runs.withLock { $0[root, default: 0] } - before
                XCTAssertLessThanOrEqual(ran, 64, "\(lost.isEmpty ? "the root's tree" : lost) lost")
                XCTAssertEqual(all.count, paths.count)
                check(all)
            }
            try back()
        }
        func isFile(_ shown: TrackerHistory.Shown?) -> Bool {
            if case .file = shown { return true }
            return false
        }
        try read("a/7") { all in
            XCTAssertEqual(all["a/7/task.md"], .failed)
            XCTAssertEqual(all.values.filter { $0 == .failed }.count, 1)
            XCTAssertTrue(isFile(all["a/8/task.md"]))
            XCTAssertTrue(isFile(all["b/7/task.md"]))
        }
        try read("b") { all in
            XCTAssertEqual(paths.filter { $0.hasPrefix("b/") }.map { all[$0] }, Array(repeating: .failed, count: 600))
            XCTAssertTrue(paths.filter { $0.hasPrefix("a/") }.allSatisfy { isFile(all[$0]) })
        }
        try read("") { all in
            XCTAssertTrue(all.values.allSatisfy { $0 == .failed })
        }
    }

    /// Codex review of task 165, finding 3: two projects with an archived
    /// row of the same commit and path read it each from its own history:
    /// one missing it leaves the other's read.
    func testAnotherProjectsMissIsNotThisOnes() async throws {
        let project = try Self.projectPath()
        let other = try Self.projectPath()
        defer {
            Self.removeProject(project)
            Self.removeProject(other)
        }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        try await Self.trackerWithATask(other, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let rows = try await desk.index().archive?.rows ?? []
        let first = try XCTUnwrap(rows.first { $0.number == 1 })
        // The other project's archive names the same snapshot; its history
        // lacks it.
        try Self.writeArchive(other, [first])
        let hold = Hold()
        await running.daemon.setArchivedShow { root, revision, path in
            if root.contains(URL(fileURLWithPath: other).lastPathComponent), hold.take() {
                hold.wait()
            }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        async let held = daemon.handle(try Self.analytics(other), context: Self.windowCaller)
        try await Self.untilBegun(hold)

        async let mine = daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        // Mine does not wait on the other's reading: let the other go only
        // after a while, and mine has its answer by then or right after.
        try await Task.sleep(nanoseconds: 300_000_000)
        hold.letGo()
        let answer = try await mine
        XCTAssertEqual(answer.payload["unread"], .number(0))
        XCTAssertEqual(answer.payload["tasks"], .number(2))
        _ = try await held
        // Mine read, theirs still lacks it: the feed mine read is not
        // theirs (codex review of task 165, round 2, finding 2).
        let again = try await daemon.handle(try Self.analytics(other), context: Self.windowCaller)
        XCTAssertEqual(again.payload["unread"], .number(1))
        // Its own live task alone.
        XCTAssertEqual(again.payload["tasks"], .number(1))
        await running.runtime.shutdown()
    }

    /// Codex review of task 165, finding 4: the lost are counted of the
    /// period: not closed before it and the one before it.
    func testTheUnreadAreOfTheChoice() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        var rows = try await desk.index().archive?.rows ?? []
        func lost(_ number: Int, type: TrackerTaskType?, closed: String?) -> TrackerArchiveRow {
            var row = TrackerArchiveRow(
                number: number, kind: .task, status: .done, title: "Lost", epic: nil, path: "\(number)-task",
                created: nil, closed: closed, commit: String(repeating: "f", count: 40))
            row.type = type
            return row
        }
        rows += [
            // As the desk writes `closed` (codex review of task 165, round
            // 2, finding 3).
            lost(7, type: .bug, closed: TrackerDesk.stamp(Date(timeIntervalSince1970: 1_577_854_800), zone: .current)),
            lost(8, type: .bug, closed: "2999-01-01 10:00"),
            lost(9, type: nil, closed: nil),
        ]
        try Self.writeArchive(project, rows)
        let daemon = running.daemon
        func unread(_ fields: [String: JSONValue]) async throws -> JSONValue? {
            try await daemon.handle(try Self.analytics(project, fields), context: Self.windowCaller).payload["unread"]
        }

        try await XCTAssertEqualAsync(try await unread([:]), .number(3))
        // 7, closed in 2020, is of neither the last 30 days nor the 30
        // before.
        try await XCTAssertEqualAsync(try await unread(["days": .number(30)]), .number(2))
        await running.runtime.shutdown()
    }

    private func XCTAssertEqualAsync(
        _ value: @autoclosure () async throws -> JSONValue?, _ expected: JSONValue,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let got = try await value()
        XCTAssertEqual(got, expected, file: file, line: line)
    }

    /// Codex review of task 165, finding 6: the project's workflow file
    /// changed while the archive is read gives the figures of one reading
    /// of it, the stages and the rules alike.
    func testAWorkflowEditedWhileReadingShowsWhole() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.twoArchivedTasks(project, running)
        let path = project + "/.tracker/" + TrackerDesk.workflowFile
        let standard = TrackerWorkflowStandard.copyText(.en)
        let named = standard.replacingOccurrences(of: "## Build {id: build}", with: "## Making {id: build}")
        XCTAssertNotEqual(named, standard, "the standard has a Build stage")
        try named.write(toFile: path, atomically: true, encoding: .utf8)
        let hold = Hold()
        await running.daemon.setArchivedShow { root, revision, path in
            if path.hasSuffix("/task.md"), hold.take() { hold.wait() }
            return TrackerHistory.shown(root, revision: revision, path: path)
        }
        let daemon = running.daemon
        async let held = daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        try await Self.untilBegun(hold)
        // Back to the standard's names, with a rule under Build.
        let ruled = standard.replacingOccurrences(
            of: "## Trial {",
            with: "### Owner's notes\n\n- Ask first. <!-- rule #1 2026-12-07 10:00, added 2026-12-07 10:00 -->\n\n## Trial {")
        XCTAssertNotEqual(ruled, standard)
        try ruled.write(toFile: path, atomically: true, encoding: .utf8)
        let ruledChoice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(ruledChoice.origin, .project, "\(ruledChoice.files)")
        if let build = ruledChoice.workflow.cycles[.task]?.stages.first(where: { $0.id == "build" }) {
            XCTAssertEqual(TrackerWorkflowNotes.marks(in: ruled, stage: build).rules.map(\.text), ["Ask first."])
        }
        hold.letGo()
        let answer = try await held
        guard case let .array(stages)? = answer.payload["stages"],
            case let .object(build)? = stages.first(where: {
                if case let .object(fields) = $0 { fields["stage"] == .string("build") } else { false }
            }),
            case let .array(rules)? = answer.payload["rules"]
        else { return XCTFail("no build: \(answer.payload)") }
        // The rule and the name of one file.
        if !rules.isEmpty {
            XCTAssertEqual(build["name"], .string("Build"))
        } else {
            XCTAssertEqual(build["name"], .string("Making"))
        }
        await running.runtime.shutdown()
    }

    /// Codex review of task 102, finding 11: an archived task's steps are
    /// read by the order its row keeps, not today's.
    func testAnArchivedTaskReadsByItsRowsOrder() throws {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)),
            let cycle = workflow.cycles[.task]
        else { return XCTFail("the standard workflow does not parse") }
        let old = ["requirements", "design", "plan", "build", "verify", "trial", "review", "acceptance"]
        var row = Self.archiveRow(3, title: "Old")
        row.cycle = old.map { TrackerArchiveStage(id: $0, name: $0, gate: false, optional: false) }
        let entries = ["stage build by s", "stage verify by s", "stage trial by s"].enumerated().map {
            TrackerEntry(at: "2026-12-05 10:0\($0.offset)", author: "note", text: $0.element)
        }
        let zone = TimeZone(identifier: "UTC")!

        let journey = TrackerStageJourney.read(
            entries, order: LiveHelperDaemon.archivedOrder(row, cycle: cycle), zone: zone)

        XCTAssertEqual(journey.returns, [])
        // Today's order has the trial before the check: a step back.
        row.cycle = nil
        let today = TrackerStageJourney.read(
            entries, order: LiveHelperDaemon.archivedOrder(row, cycle: cycle), zone: zone)
        XCTAssertEqual(today.returns.map(\.to), ["trial"])
    }

    /// Codex review of task 102, finding 6: a task's way hears the owner's
    /// words said to it in its epic's feed, and not those its own feed says
    /// to another task, as the desk does (`ownersWords`).
    func testAStageFeedHearsTheEpicsWordsSaidToTheTask() {
        let feed = TrackerFormat.parse("""
            ---
            title: a
            addressed: 3=9
            ---
            Body.

            ## 2026-12-05 09:55 · note
            stage design by s

            ## 2026-12-05 10:00 · note
            ready for review by s

            ## 2026-12-05 10:02 · owner
            #104 принимаю

            ## 2026-12-05 10:03 · owner
            это не тебе

            ## 2026-12-05 10:30 · note
            stage plan by s

            """)
        let epic = TrackerFormat.parse("""
            ---
            title: Эпик
            addressed: 1=2
            ---
            Body.

            ## 2026-12-05 10:00 · owner
            #3 потом

            ## 2026-12-05 10:05 · owner
            дизайн принимаю

            """)

        let entries = LiveHelperDaemon.stageFeed(of: 2, feed: feed, epic: epic, zone: .current)

        XCTAssertEqual(entries.map { $0.text.trimmingCharacters(in: .newlines) }, [
            "stage design by s", "ready for review by s", "дизайн принимаю", "stage plan by s",
        ])
        let journey = TrackerStageJourney.read(entries, cycle: nil, zone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(journey.visits[0].waited, 5 * 60)
        // Words from before `addressed` in its own feed were said to it.
        let old = TrackerFormat.parse("---\ntitle: a\n---\nBody.\n\n## 2026-12-05 10:02 · owner\nда\n")
        XCTAssertEqual(LiveHelperDaemon.stageFeed(of: 2, feed: old, epic: nil, zone: .current).map { $0.text.trimmingCharacters(in: .newlines) }, ["да"])
        // The two feeds' times written in different zones go by the moment
        // each names, not by how it reads (review of task 163).
        let east = TrackerFormat.parse(
            "---\ntitle: a\n---\nBody.\n\n## 2026-12-05 10:00 +00:00 · note\nA\n\n## 2026-12-05 10:30 +00:00 · note\nC\n")
        let west = TrackerFormat.parse("---\ntitle: Эпик\n---\nBody.\n\n## 2026-12-05 13:20 +03:00 · owner\n#2 B\n")
        XCTAssertEqual(
            LiveHelperDaemon.stageFeed(of: 2, feed: east, epic: west, zone: .current).map {
                $0.text.trimmingCharacters(in: .newlines)
            },
            ["A", "#2 B", "C"])
    }

    /// Task 164: of one minute, the epic's words come after a handing over
    /// the owner answers and before the task's step they move it by.
    func testAnEpicsWordsOfAMinuteGoBeforeTheStepTheyAskFor() {
        let feed = TrackerFormat.parse("""
            ---
            title: a
            ---
            Body.

            ## 2026-12-05 10:00 +05:00 · note
            stage build by s

            ## 2026-12-05 10:10 +05:00 · note
            stage trial by s

            ## 2026-12-05 10:20 +05:00 · session s
            Готово.

            ## 2026-12-05 10:20 +05:00 · note
            ready for review by s

            ## 2026-12-05 10:30 +05:00 · note
            stage build by s

            ## 2026-12-05 10:30 +05:00 · note
            taken by s

            """)
        let epic = TrackerFormat.parse("""
            ---
            title: Эпик
            ---
            Body.

            ## 2026-12-05 10:20 +05:00 · owner
            #2 посмотрю

            ## 2026-12-05 10:30 +05:00 · owner
            #2 переделай

            """)
        let zone = TimeZone(identifier: "UTC")!
        let entries = LiveHelperDaemon.stageFeed(of: 2, feed: feed, epic: epic, zone: zone)
        XCTAssertEqual(entries.map { $0.text.trimmingCharacters(in: .newlines) }, [
            "stage build by s", "stage trial by s", "Готово.", "ready for review by s", "#2 посмотрю",
            "#2 переделай", "stage build by s", "taken by s",
        ])
        let cycle: TrackerCycle = {
            guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)),
                let cycle = workflow.cycles[.task]
            else { fatalError("the standard workflow does not parse") }
            return cycle
        }()
        let journey = TrackerStageJourney.read(entries, cycle: cycle, zone: zone)
        XCTAssertEqual(journey.returns.map(\.words), [["#2 посмотрю", "#2 переделай"]])
        XCTAssertEqual(journey.visits[1].waits.first?.end, .word)
    }

    /// Task 164: a time with its seconds orders the two feeds within a
    /// minute by them.
    func testAnEpicsWordsGoByTheirSeconds() {
        let feed = TrackerFormat.parse(
            "---\ntitle: a\n---\nBody.\n\n## 2026-12-05 10:20:10 +05:00 · note\nA\n\n## 2026-12-05 10:20:40 +05:00 · note\nC\n")
        let epic = TrackerFormat.parse(
            "---\ntitle: Эпик\n---\nBody.\n\n## 2026-12-05 08:20:30 +03:00 · owner\n#2 B\n")
        XCTAssertEqual(
            LiveHelperDaemon.stageFeed(of: 2, feed: feed, epic: epic, zone: .current).map {
                $0.text.trimmingCharacters(in: .newlines)
            },
            ["A", "#2 B", "C"])
    }

    private static let standardTaskCycle: TrackerCycle = {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)),
            let cycle = workflow.cycles[.task]
        else { fatalError("the standard workflow does not parse") }
        return cycle
    }()

    /// Review of task 164, finding 1: a task not waiting that enters a
    /// stage and hands it over in one minute is answered by the epic's
    /// words of that minute after its handing over, not before the stage.
    func testAnEpicsWordsOfAMinuteAnswerAHandingOverOfIt() {
        let feed = TrackerFormat.parse("""
            ---
            title: a
            ---
            Body.

            ## 2026-12-05 10:00 +00:00 · note
            stage build by s

            ## 2026-12-05 10:20 +00:00 · note
            stage trial by s

            ## 2026-12-05 10:20 +00:00 · note
            ready for review by s

            ## 2026-12-05 10:40:07 +00:00 · note
            stage build by s

            """)
        let epic = TrackerFormat.parse(
            "---\ntitle: Эпик\n---\nBody.\n\n## 2026-12-05 10:20 +00:00 · owner\n#2 переделай\n")
        let zone = TimeZone(identifier: "UTC")!
        let entries = LiveHelperDaemon.stageFeed(of: 2, feed: feed, epic: epic, zone: zone)
        XCTAssertEqual(entries.map { $0.text.trimmingCharacters(in: .newlines) }, [
            "stage build by s", "stage trial by s", "ready for review by s", "#2 переделай", "stage build by s",
        ])
        let journey = TrackerStageJourney.read(entries, cycle: Self.standardTaskCycle, zone: zone)
        XCTAssertEqual(journey.returns.map(\.words), [["#2 переделай"]])
        XCTAssertEqual(journey.visits[1].waits.first?.end, .word)
    }

    /// Review of task 164, finding 4 and its mutations: a task waiting for
    /// the owner hears the epic's words of a minute before its step of it,
    /// a withdrawal or a return by the owner as much as a stage entered.
    func testAnEpicsWordsOfAMinuteComeBeforeAWithdrawalOrAReturn() {
        for step in ["review withdrawn by s", "returned to stage build by owner"] {
            let feed = TrackerFormat.parse("""
                ---
                title: a
                ---
                Body.

                ## 2026-12-05 10:00 +00:00 · note
                stage build by s

                ## 2026-12-05 10:10 +00:00 · note
                stage trial by s

                ## 2026-12-05 10:15 +00:00 · note
                ready for review by s

                ## 2026-12-05 10:20 +00:00 · note
                \(step)

                ## 2026-12-05 10:20 +00:00 · note
                stage build by s

                """)
            let epic = TrackerFormat.parse(
                "---\ntitle: Эпик\n---\nBody.\n\n## 2026-12-05 10:20 +00:00 · owner\n#2 переделай\n")
            let zone = TimeZone(identifier: "UTC")!
            let entries = LiveHelperDaemon.stageFeed(of: 2, feed: feed, epic: epic, zone: zone)
            XCTAssertEqual(entries.map { $0.text.trimmingCharacters(in: .newlines) }, [
                "stage build by s", "stage trial by s", "ready for review by s", "#2 переделай", step,
                "stage build by s",
            ], step)
            let journey = TrackerStageJourney.read(entries, cycle: Self.standardTaskCycle, zone: zone)
            XCTAssertEqual(journey.returns.map(\.words), [["#2 переделай"]], step)
            XCTAssertEqual(journey.visits[1].waits.first?.end, .word, step)
        }
    }

    /// A row whose commit the history no longer has answers that its
    /// snapshot is lost, with the row.
    func testArchivedTaskWithLostCommit() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        try Self.writeArchive(project, [Self.archiveRow(7, title: "Gone")])

        let answer = try await running.daemon.handle(try Self.archivedTask(project, 7), context: Self.windowCaller)

        XCTAssertEqual(answer.type, "tracker_task")
        XCTAssertEqual(answer.payload["archived"], .bool(true))
        XCTAssertEqual(answer.payload["lost"], .bool(true))
        XCTAssertNil(answer.payload["folder"])
        XCTAssertEqual(answer.payload["row"], try Self.fileLine(project, number: 7).map(JSONValue.object))
        await running.runtime.shutdown()
    }

    /// A change that adds says the number it gave out; one that archives
    /// says which numbers went.
    func testAddTaskAnswersMade() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func change(_ fields: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
        }
        let created = try await change(["kind": .string("create")])
        XCTAssertNil(created.payload["made"])
        let task = try await change(["kind": .string("add_task"), "title": .string("First")])
        XCTAssertEqual(task.payload["made"], .number(1))
        let epic = try await change(["kind": .string("add_epic"), "title": .string("Payments")])
        XCTAssertEqual(epic.payload["made"], .number(2))
        let inEpic = try await change(["kind": .string("add_task"), "title": .string("Refunds"), "epic": .number(2)])
        XCTAssertEqual(inEpic.payload["made"], .number(3))
        XCTAssertNil(inEpic.payload["archived"])

        let edited = try await change(["kind": .string("edit"), "number": .number(1), "title": .string("One")])
        XCTAssertNil(edited.payload["made"])
        XCTAssertNil(edited.payload["archived"])
        let review = try await change([
            "kind": .string("set_status"), "number": .number(3), "status": .string("review"),
        ])
        XCTAssertNil(review.payload["archived"])
        // The epic takes its task on review with it.
        let closed = try await change(["kind": .string("set_status"), "number": .number(2), "status": .string("done")])
        XCTAssertEqual(closed.payload["archived"], .array([.number(2), .number(3)]))
        XCTAssertNil(closed.payload["made"])
        await running.runtime.shutdown()
    }

    /// «New release…» says the number the release got, as an added task
    /// does: the window moves the task into it next.
    func testNewReleaseAnswersMade() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func change(_ fields: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
        }
        _ = try await change(["kind": .string("create")])
        _ = try await change(["kind": .string("add_task"), "title": .string("First")])

        let made = try await change(["kind": .string("new_release"), "title": .string("Hotfix 0.5.1")])

        XCTAssertEqual(made.payload["made"], .number(2))
        let moved = try await change([
            "kind": .string("move_to_release"), "number": .number(1), "release": .number(2),
        ])
        XCTAssertNil(moved.payload["made"])
        await running.runtime.shutdown()
    }

    func testAddEpicTakesABody() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)

        let added = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_epic"), "title": .string("Payments"), "body": .string("Cards and refunds."),
            ]),
            context: Self.windowCaller)
        XCTAssertEqual(added.payload["made"], .number(1))
        let read = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]),
            context: Self.windowCaller)
        XCTAssertEqual(read.payload["body"]?.text?.trimmingCharacters(in: .newlines), "Cards and refunds.")

        guard case let .trackerChange(_, change, _, _, _) = try Self.change(project, [
            "kind": .string("add_epic"), "title": .string("Cards"), "body": .null,
        ]) else { return XCTFail("not a change") }
        XCTAssertEqual(change, .addEpic(title: "Cards", body: nil, after: nil))
        XCTAssertThrowsError(try Self.change(project, [
            "kind": .string("add_epic"), "title": .string("Cards"), "body": .number(1),
        ]))
        await running.runtime.shutdown()
    }

    /// The owner closes a task a live session holds: the task leaves the
    /// list for the archive, and the session still hears of it by its title.
    func testOwnerClosingNotesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)

        let closed = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
                "delivered": .bool(false),
            ]),
            context: Self.windowCaller)

        XCTAssertEqual(try Self.items(closed).count, 0)
        XCTAssertEqual(closed.payload["archived"], .array([.number(1)]))
        let note = await Self.notice(running)
        // Closing is an event of the stages: told once, with the clean-up.
        XCTAssertTrue(note?.hasPrefix(
            "[event 1-1] Saqlume: the owner closed task 1 \"Fix the login\".") ?? false, note ?? "")
        XCTAssertTrue(note?.contains("Clean up after yourself") ?? false, note ?? "")
        await running.runtime.shutdown()
    }

    /// The window's two archive routes read their fixture lines, the shapes
    /// the window sends.
    func testArchiveRoutesReadTheirFixtureLines() throws {
        var pages: [TrackerArchivePage] = []
        for line in try Self.fixtureLines("tracker_archive") {
            let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
            guard case let .trackerArchive(project, page) =
                try HelperRouteRequest.decode(kind: .trackerArchive, payload: request.payload)
            else { return XCTFail("not an archive page: \(line)") }
            XCTAssertEqual(project, "/Users/owner/dev/app")
            pages.append(page)
        }
        let version = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"
        XCTAssertEqual(pages, [
            TrackerArchivePage(),
            TrackerArchivePage(version: version, cursor: 500, query: "login"),
            TrackerArchivePage(version: version, number: 12),
        ])
        let lines = try Self.fixtureLines("tracker_archived_task")
        XCTAssertEqual(lines.count, 1)
        let request = try ProtocolCodec.decodeRequest(Data(lines[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .trackerArchivedTask, payload: request.payload),
            .trackerArchivedTask(project: "/Users/owner/dev/app", number: 12))
    }

    private static func archive(
        _ project: String, _ fields: [String: JSONValue] = [:]
    ) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerArchive, payload: fields.merging(["project": .string(project)]) { $1 })
    }

    private static func archivedTask(_ project: String, _ number: Int) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerArchivedTask, payload: ["project": .string(project), "number": .number(Double(number))])
    }

    private static func archiveRow(_ number: Int, title: String, closed: String? = nil) -> TrackerArchiveRow {
        TrackerArchiveRow(
            number: number, kind: .task, status: .done, title: title, epic: nil, path: "\(number)-task",
            created: nil, closed: closed, commit: String(repeating: "0123456789", count: 4))
    }

    /// Puts `rows` into the index file as the helper writes it; the desk
    /// reads it at the next question.
    private static func writeArchive(_ project: String, _ rows: [TrackerArchiveRow]) throws {
        try TrackerArchive(rows: rows).rendered().write(
            to: URL(fileURLWithPath: project + "/.tracker/" + TrackerArchive.fileName))
    }

    /// The row `number` as the index file holds it, read as JSON.
    private static func fileLine(_ project: String, number: Int) throws -> [String: JSONValue]? {
        let text = try String(contentsOfFile: project + "/.tracker/" + TrackerArchive.fileName, encoding: .utf8)
        for line in text.split(separator: "\n") {
            let value = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
            if case let .object(fields) = value, fields["number"] == .number(Double(number)) { return fields }
        }
        return nil
    }

    private static func archiveRows(_ answer: HelperRouteResponse) -> [[String: JSONValue]] {
        guard case let .array(rows)? = answer.payload["rows"] else { return [] }
        return rows.compactMap { row in
            guard case let .object(fields) = row else { return nil }
            return fields
        }
    }

    // MARK: - Sessions and the archive

    /// A session finds closed items in the archive by title or number:
    /// the index's rows, newest first, with where the notes are.
    func testDescribeArchiveSearch() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        for title in ["Fix the logout", "Payments page"] {
            try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string(title)])
        }
        for (number, status) in [(1, "done"), (2, "dropped")] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string(status),
            ])
        }
        await running.daemon.runSamplingCycle()

        let all = try await running.daemon.handle(
            try Self.describe(["archive": .string("")]), context: Self.sessionCaller)

        XCTAssertEqual(all.type, "tracker_archive_search")
        XCTAssertEqual(Set(all.payload.keys), ["rows", "notes"])
        XCTAssertEqual(all.payload["notes"], .string(project + "/.tracker/notes.md"))
        // Closed in the same second: the higher number first.
        XCTAssertEqual(Self.archiveRows(all).map { $0["number"] }, [.number(2), .number(1)])
        // The file's line, and every release the task is in beside its first
        // (task 420), which the file does not keep.
        var line = try XCTUnwrap(try Self.fileLine(project, number: 1))
        if let release = line["release"], release != .null { line["releases"] = .array([release]) }
        XCTAssertEqual(Self.archiveRows(all).last, line)
        for (query, numbers) in [("LOGOUT", [2]), ("#1", [1]), ("1", [1]), ("payments", []), ("3", [])] {
            let found = try await running.daemon.handle(
                try Self.describe(["archive": .string(query)]), context: Self.sessionCaller)
            XCTAssertEqual(
                Self.archiveRows(found).map { $0["number"] }, numbers.map { .number(Double($0)) }, query)
        }
        await running.runtime.shutdown()
    }

    /// At most 50 rows, the newest.
    func testDescribeArchiveSearchKeepsTheNewest50() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        try Self.writeArchive(project, (1...60).map { number in
            // Number 1 closed last of all; the rest undated.
            Self.archiveRow(number, title: "Task \(number)", closed: number == 1 ? "2026-11-30T10:00:00+00:00" : nil)
        })
        await running.daemon.runSamplingCycle()

        let found = try await running.daemon.handle(
            try Self.describe(["archive": .string("task")]), context: Self.sessionCaller)

        XCTAssertEqual(
            Self.archiveRows(found).map { $0["number"] },
            ([1] + (12...60).reversed()).map { .number(Double($0)) })
        await running.runtime.shutdown()
    }

    /// An archived task or epic reads from its snapshot, marked archived,
    /// with no reading marks: nobody answers there, and the archive is not
    /// written.
    func testDescribeArchivedTaskHasNoMarks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.withoutReleases(project)
        try await Self.owner(
            project, running,
            ["kind": .string("comment"), "number": .number(1), "text": .string("Seen on iOS.")], delivered: nil)
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        try await Self.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Payments")], delivered: nil)
        try await Self.owner(
            project, running, ["kind": .string("add_task"), "title": .string("Refunds"), "epic": .number(2)])
        for number in [3, 2] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done"),
            ])
        }
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let archive = await desk.index().archive

        let task = try await running.daemon.handle(try Self.describe(["task": .number(1)]), context: Self.sessionCaller)

        XCTAssertEqual(task.type, "tracker_task")
        XCTAssertEqual(task.payload["archived"], .bool(true))
        XCTAssertNil(task.payload["read"])
        XCTAssertEqual(task.payload["notes"], .string(project + "/.tracker/notes.md"))
        guard case let .array(entries)? = task.payload["entries"] else { return XCTFail("no entries") }
        let texts = entries.compactMap { entry -> String? in
            guard case let .object(fields) = entry else { return nil }
            XCTAssertNil(fields["new"])
            XCTAssertNil(fields["edited"])
            return fields["text"]?.text
        }
        XCTAssertTrue(texts.contains { $0.contains("Seen on iOS.") }, "\(texts)")
        guard case let .object(item)? = task.payload["item"] else { return XCTFail("no item") }
        XCTAssertEqual(item["title"], .string("Fix the login"))
        XCTAssertEqual(item["status"], .string("done"))
        // Reading it wrote nothing: the index and the history are as they were.
        let after = await desk.index().archive
        XCTAssertEqual(after, archive)

        let epic = try await running.daemon.handle(try Self.describe(["epic": .number(2)]), context: Self.sessionCaller)
        XCTAssertEqual(epic.type, "tracker_epic")
        XCTAssertEqual(epic.payload["archived"], .bool(true))
        XCTAssertNil(epic.payload["read"])
        XCTAssertEqual(epic.payload["tasks"], .array([.object(try XCTUnwrap(Self.fileLine(project, number: 3)))]))

        // An archived epic is not a task, nor an archived task an epic.
        for (arguments, code) in [
            (["task": JSONValue.number(2)], "tracker_no_such_item"),
            (["epic": .number(1)], "tracker_not_an_epic"),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(try Self.describe(arguments), context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, code, "\(arguments)")
        }
        await running.runtime.shutdown()
    }

    /// Two of task, epic and archive are refused before any desk sees them.
    func testDescribeRejectsTwoTargets() throws {
        for payload: [String: JSONValue] in [
            ["task": .number(1), "archive": .string("login")],
            ["epic": .number(1), "archive": .string("login")],
            ["epic": .number(1), "task": .number(2)],
            ["epic": .number(1), "task": .number(2), "archive": .string("")],
            ["archive": .number(1)],
            ["archive": .string("a\u{0}b")],
            ["archive": .string(String(repeating: "a", count: 1_025))],
            ["release": .number(5), "epic": .number(1)],
            ["release": .number(5), "archive": .string("")],
            ["release": .number(0)],
        ] {
            XCTAssertThrowsError(try Self.describe(payload), "\(payload)") { error in
                XCTAssertEqual(error as? HelperRouteValidationError, .invalidPayload, "\(payload)")
            }
        }
        XCTAssertEqual(
            try Self.describe(["archive": .string("login")]), .describeTracker(epic: nil, task: nil, archive: "login"))
        let read = try Self.fixtureLines("describe_tracker").map { line in
            try HelperRouteRequest.decode(
                kind: .describeTracker, payload: try ProtocolCodec.decodeRequest(Data(line.utf8)).payload)
        }
        XCTAssertEqual(read, [
            .describeTracker(epic: nil, task: nil, archive: nil),
            .describeTracker(epic: 3, task: nil, archive: nil),
            .describeTracker(epic: nil, task: 14, archive: nil),
            .describeTracker(epic: nil, task: nil, archive: "login"),
            .describeTracker(epic: nil, task: nil, archive: nil, release: 5),
            .describeTracker(epic: nil, task: nil, archive: nil, deferred: "parser"),
        ])
    }

    /// Only the owner brings an item back from the archive: a session's
    /// write to one is refused as archived, and a number nobody has as
    /// before.
    func testWritesToArchivedAreRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.withoutReleases(project)
        try await Self.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Payments")], delivered: nil)
        for number in [1, 2] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done"),
            ])
        }
        await running.daemon.runSamplingCycle()

        func writes(task: Int, epic: Int) throws -> [HelperRouteRequest] {
            [
                try Self.agent(.postTask, ["task": .number(Double(task)), "text": .string("Done.")]),
                try Self.agent(.postTask, ["epic": .number(Double(epic)), "text": .string("Done.")]),
                try Self.agent(.takeTask, ["task": .number(Double(task))]),
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]),
                try Self.agent(.setTask, ["task": .number(Double(task)), "status": .string("review")]),
                try Self.agent(.setTask, ["epic": .number(Double(epic)), "status": .string("open")]),
                try Self.agent(.setStage, ["task": .number(Double(task)), "stage": .string("build")]),
                try Self.agent(.setStage, ["epic": .number(Double(epic)), "stage": .string("work")]),
                try Self.agent(.putFile, [
                    "task": .number(Double(task)), "name": .string("a.txt"), "text": .string("a"),
                ]),
                try Self.agent(.addTask, ["epic": .number(Double(epic)), "title": .string("Receipts")]),
            ]
        }
        for request in try writes(task: 1, epic: 2) {
            do {
                _ = try await running.daemon.handle(request, context: Self.sessionCaller)
                XCTFail("went through: \(request)")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "tracker_archived", "\(request)")
                XCTAssertTrue(failure.routeFailureMessage.contains("archive"), failure.routeFailureMessage)
            }
        }
        for request in try writes(task: 9, epic: 8) {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, "tracker_no_such_item", "\(request)")
        }
        // Nothing came back, and nothing new was made.
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertEqual(try Self.items(listed).count, 0)
        await running.runtime.shutdown()
    }

    /// A lead on its own closes its epic's last task: the close went
    /// through, so the answer is a success that says the task is archived,
    /// not that there is no such task.
    /// The lead closing its task on the owner's word after the review hears
    /// that the task went into the archive.
    func testALeadClosingOnTheOwnersWordGetsArchivedAnswer() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.unmark(2, project, running)
        for target in [["epic": JSONValue.number(1)], ["task": .number(2)]] {
            _ = try await running.daemon.handle(try Self.agent(.takeTask, target), context: Self.sessionCaller)
        }
        _ = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(2), "status": .string("review")]), context: Self.sessionCaller)
        try await Self.owner(
            project, running,
            ["kind": .string("comment"), "number": .number(2), "text": .string("Accept task.")], delivered: true)
        let before = await desk.index()
        let folder = try XCTUnwrap(before.item(2)?.folder)

        let closed = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(2), "status": .string("done")]),
            context: Self.sessionCaller)

        XCTAssertEqual(closed.type, "tracker_task_status")
        XCTAssertEqual(closed.payload["number"], .number(2))
        XCTAssertEqual(closed.payload["status"], .string("done"))
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        // The folder went into the archive: the answer names none.
        XCTAssertNil(closed.payload["folder"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker/" + folder))
        let index = await desk.index()
        XCTAssertNil(index.item(2))
        XCTAssertEqual(index.archive?.row(2)?.status, .done)
        // A write that archives nothing says nothing of it.
        let review = try await running.daemon.handle(
            try Self.agent(.setTask, ["epic": .number(1), "status": .string("open")]), context: Self.sessionCaller)
        XCTAssertNil(review.payload["archived"])
        XCTAssertNotNil(review.payload["folder"])
        await running.runtime.shutdown()
    }

    /// A lead that holds its epic's task on review too closes the epic: its
    /// answer is the text of the epic's close, not of the task that closed
    /// with it, which comes as a note (task 358, the review's finding 9).
    func testALeadClosingTheEpicHearsTheEpicsTextNotItsTasks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try Self.writeWorkflow(
            """
            # Task
            ## Hand over {id: hand, gate}
            Hand it over.
            ## Done {on: done}
            TASK-DONE
            # Epic
            ## Work {id: work}
            Work.
            ## Summary {id: summary, gate}
            Sum it up.
            ## Done {on: done}
            EPIC-DONE
            """, into: project)
        await running.daemon.runSamplingCycle()
        let epic: [String: JSONValue] = ["epic": .number(1)], task: [String: JSONValue] = ["task": .number(2)]
        for target in [epic, task] { _ = try await Self.ask(running, .takeTask, target) }
        for (target, stage) in [(epic, "work"), (task, "hand")] {
            _ = try await Self.ask(running, .setStage, target.merging(["stage": .string(stage)]) { $1 })
        }
        let review: [String: JSONValue] = ["status": .string("review")]
        _ = try await Self.ask(running, .setTask, task.merging(review) { $1 })
        _ = try await Self.ask(running, .setStage, epic.merging(["stage": .string("summary")]) { $1 })
        _ = try await Self.ask(running, .setTask, epic.merging(review) { $1 })
        let wait = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/1-payments/epic.md", encoding: .utf8)).wait
        _ = try await running.daemon.trackerChange(
            project: project, change: .acceptStage(number: 1, stage: "summary", since: wait, workflow: nil),
            context: Self.windowCaller)

        let closed = try await Self.ask(running, .setTask, epic.merging(["status": .string("done")]) { $1 })

        let text = try XCTUnwrap(closed.payload["event_text"]?.text)
        XCTAssertTrue(text.contains("EPIC-DONE"), text)
        XCTAssertFalse(text.contains("TASK-DONE"), text)
        await running.runtime.shutdown()
    }

    /// The list a session reads has only what is open: closed items are in
    /// the archive.
    func testOverviewListsOnlyOpen() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try Self.withoutReleases(project)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Loose")])
        try await Self.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Done epic")], delivered: nil)
        for (number, status) in [(2, "dropped"), (3, "done"), (4, "done")] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string(status),
            ])
        }
        await running.daemon.runSamplingCycle()

        let overview = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)

        XCTAssertEqual(overview.type, "tracker_overview")
        XCTAssertEqual(try Self.items(overview).map { $0["number"] }, [.number(1)])
        XCTAssertEqual(try Self.items(overview).first?["closed"], .null)
        await running.runtime.shutdown()
    }

    // MARK: - Another project (task 93)

    /// A task given another project's path goes into that project's
    /// tracker, deferred whatever the session says, its feed naming the
    /// session and the project it came from; the session's own tracker
    /// gets nothing.
    func testAddTaskIntoAnotherProjectLandsDeferred() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        try FileManager.default.createDirectory(atPath: other + "/lib", withIntermediateDirectories: true)
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        _ = try await running.daemon.handle(try Self.change(other, ["kind": .string("create")]), context: Self.windowCaller)
        _ = try await running.daemon.handle(
            try Self.change(other, ["kind": .string("add_epic"), "title": .string("Payments")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()
        let ownBefore = try FileManager.default.contentsOfDirectory(atPath: own + "/.tracker").sorted()
        try await Self.ownerAsked(running, "заведи им задачи")

        let answer = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "project": .string(other + "/lib"), "title": .string("Saqlume loses the tab"),
                "text": .string("Seen from another project."), "type": .string("bug"), "deferred": .bool(false),
                "quote": .string("заведи им задачи"),
            ]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(answer.type, "tracker_added")
        XCTAssertEqual(answer.payload["number"], .number(2))
        XCTAssertEqual(answer.payload["project"], .string(other))
        XCTAssertEqual(answer.payload["deferred"], .bool(true))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(other + "/.tracker/2-"), folder)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.status, .deferred)
        XCTAssertEqual(doc.taskType, .bug)
        XCTAssertEqual(doc.value("added_by"), "claude \(Self.claudeSession)")
        XCTAssertEqual(doc.entries.first?.author, "note")
        XCTAssertEqual(
            doc.entries.first?.text.trimmingCharacters(in: .newlines),
            "added from \(own) by tracker on the owner's word: заведи им задачи")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: own + "/.tracker").sorted(), ownBefore)

        // Into an epic of that project, by the project's own folder.
        let inEpic = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "project": .string(other), "epic": .number(1), "title": .string("Receipts"),
                "quote": .string("заведи им задачи"),
            ]),
            context: Self.sessionCaller
        )
        let epicFolder = try XCTUnwrap(inEpic.payload["folder"]?.text)
        XCTAssertTrue(epicFolder.hasPrefix(other + "/.tracker/1-payments/3-"), epicFolder)
        let missingEpic = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.addTask, ["project": .string(other), "epic": .number(9), "title": .string("X")]),
                context: Self.sessionCaller
            )
        }
        XCTAssertEqual(missingEpic, "tracker_no_such_item")
        await running.runtime.shutdown()
    }

    /// A path into the session's own project, its worktree too, is the
    /// ordinary `add_task`: the session's `deferred` stands, and the feed
    /// starts as it always did.
    func testAddTaskByTheOwnProjectsPathIsOrdinary() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let worktree = try Self.worktree(in: own)
        let (fixture, running) = try await Self.start(agentCwd: worktree)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        await running.daemon.runSamplingCycle()

        for path in [own, worktree] {
            let answer = try await running.daemon.handle(
                try Self.agent(.addTask, ["project": .string(path), "title": .string("Fix the logout")]),
                context: Self.sessionCaller
            )
            XCTAssertEqual(answer.payload["project"], .string(own), path)
            XCTAssertEqual(answer.payload["deferred"], .bool(false), path)
            let folder = try XCTUnwrap(answer.payload["folder"]?.text)
            XCTAssertTrue(folder.hasPrefix(own + "/.tracker/"), folder)
            let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
            XCTAssertEqual(doc.status, .open, path)
            XCTAssertNil(doc.value("added_by"), path)
            XCTAssertEqual(doc.entries.first?.text.trimmingCharacters(in: .newlines), "added by tracker", path)
        }
        await running.runtime.shutdown()
    }

    /// A path that names no project, and a project without a tracker, are
    /// refused, and no tracker is started there.
    func testAddTaskIntoAnotherProjectRefusesWhatIsNoTracker() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        try "x\n".write(toFile: other + "/README", atomically: true, encoding: .utf8)
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        await running.daemon.runSamplingCycle()

        for (path, code) in [
            ("app", "tracker_not_a_project"),
            (other + "/README", "tracker_not_a_project"),
            (other + "/missing", "tracker_not_a_project"),
            (FileManager.default.homeDirectoryForCurrentUser.path, "tracker_not_a_project"),
            ("/", "tracker_not_a_project"),
            (other, "tracker_missing"),
        ] {
            for request in [
                try Self.agent(.addTask, ["project": .string(path), "title": .string("X")]),
                try Self.agent(.putFile, [
                    "project": .string(path), "task": .number(1), "name": .string("a.txt"), "text": .string("a"),
                ]),
            ] {
                let failed = await Self.failureCode {
                    try await running.daemon.handle(request, context: Self.sessionCaller)
                }
                XCTAssertEqual(failed, code, "\(request)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: other + "/.tracker"))
        await running.runtime.shutdown()
    }

    /// A session puts a file into a task it added to another project, from
    /// its own project or as text; into another task, an epic, or from that
    /// project's folder, it does not. Another session does not either.
    func testPutFileIntoAnotherProjectOnlyIntoItsOwnTask() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let (fixture, running) = try await Self.start(agentCwd: own, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, running)
        _ = try await running.daemon.handle(
            try Self.change(other, ["kind": .string("add_epic"), "title": .string("Payments")]),
            context: Self.windowCaller
        )
        await running.daemon.runSamplingCycle()
        try await Self.ownerAsked(running, "заведи им задачу")
        let added = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "project": .string(other), "title": .string("Saqlume loses the tab"),
                "quote": .string("заведи им задачу"),
            ]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(added.payload["number"], .number(3))
        let task = try XCTUnwrap(added.payload["folder"]?.text)
        let report = own + "/report.txt"
        try "the report\n".write(toFile: report, atomically: true, encoding: .utf8)
        let theirs = other + "/theirs.txt"
        try "theirs\n".write(toFile: theirs, atomically: true, encoding: .utf8)

        let copied = try await running.daemon.handle(
            try Self.agent(.putFile, [
                "project": .string(other), "task": .number(3), "name": .string("report.txt"), "path": .string(report),
            ]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(copied.type, "tracker_file_put")
        XCTAssertEqual(copied.payload["path"], .string(task + "/report.txt"))
        XCTAssertEqual(try String(contentsOfFile: task + "/report.txt", encoding: .utf8), "the report\n")
        let written = try await running.daemon.handle(
            try Self.agent(.putFile, [
                "project": .string(other), "task": .number(3), "name": .string("log.txt"), "text": .string("a log\n"),
            ]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(written.payload["path"], .string(task + "/log.txt"))
        let doc = TrackerFormat.parse(try String(contentsOfFile: task + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.entries.last?.text.trimmingCharacters(in: .newlines), "file log.txt by tracker")

        let tracker = other + "/.tracker"
        let items = try FileManager.default.subpathsOfDirectory(atPath: tracker).filter { !$0.hasPrefix(".git") }
        let before = try FileManager.default.contentsOfDirectory(atPath: task).sorted()
        // Another task, the epic asked for as either kind, a number that is
        // nothing: one refusal for all, which tells nothing of that tracker.
        for (payload, caller, code) in [
            (["task": .number(3), "path": .string(theirs)], Self.sessionCaller, "tracker_file_outside"),
            (["task": .number(1), "text": .string("x")], Self.sessionCaller, "tracker_not_yours"),
            (["epic": .number(2), "text": .string("x")], Self.sessionCaller, "tracker_not_yours"),
            (["task": .number(2), "text": .string("x")], Self.sessionCaller, "tracker_not_yours"),
            (["task": .number(9), "text": .string("x")], Self.sessionCaller, "tracker_not_yours"),
            (["task": .number(3), "text": .string("x")], Self.secondCaller, "tracker_not_yours"),
        ] as [([String: JSONValue], RequestContext, String)] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(
                        .putFile,
                        payload.merging(["project": .string(other), "name": .string("x.txt")]) { $1 }),
                    context: caller
                )
            }
            XCTAssertEqual(failed, code, "\(payload)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: task).sorted(), before)
        XCTAssertEqual(
            try FileManager.default.subpathsOfDirectory(atPath: tracker).filter { !$0.hasPrefix(".git") }, items)
        await running.runtime.shutdown()
    }

    /// `put_file` by the session's own project's path is the ordinary one:
    /// into any task of its tracker, whoever added it.
    func testPutFileByTheOwnProjectsPathIsOrdinary() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        await running.daemon.runSamplingCycle()

        let put = try await running.daemon.handle(
            try Self.agent(.putFile, [
                "project": .string(own), "task": .number(1), "name": .string("a.txt"), "text": .string("a"),
            ]),
            context: Self.sessionCaller
        )

        XCTAssertEqual(put.type, "tracker_file_put")
        let path = try XCTUnwrap(put.payload["path"]?.text)
        XCTAssertTrue(path.hasPrefix(own + "/.tracker/1-"), path)
        await running.runtime.shutdown()
    }

    /// A path is resolved before it is weighed: a link to another project
    /// leads into its tracker, a link to the session's own project is the
    /// ordinary write, and a link to the home folder names no project.
    func testAnotherProjectIsNamedThroughLinks() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let links = (other as NSString).deletingLastPathComponent
        try FileManager.default.createSymbolicLink(atPath: links + "/other", withDestinationPath: other)
        try FileManager.default.createSymbolicLink(
            atPath: links + "/home", withDestinationPath: FileManager.default.homeDirectoryForCurrentUser.path)
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        try await Self.trackerWithATask(other, running)
        await running.daemon.runSamplingCycle()

        try await Self.ownerAsked(running, "заведи им задачу")
        let there = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "project": .string(links + "/other"), "title": .string("X"), "quote": .string("заведи им задачу"),
            ]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(there.payload["project"], .string(other))
        XCTAssertEqual(there.payload["deferred"], .bool(true))
        #if os(macOS)
        // /tmp is a link to /private/tmp.
        let ownByLink = "/tmp" + own.dropFirst(testTemporaryRoot.count)
        #else
        // Linux's /tmp is no link: one of the case's own leads to the project.
        let ownByLink = links + "/own"
        try FileManager.default.createSymbolicLink(atPath: ownByLink, withDestinationPath: own)
        #endif
        let here = try await running.daemon.handle(
            try Self.agent(.addTask, ["project": .string(ownByLink), "title": .string("Y")]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(here.payload["project"], .string(own))
        XCTAssertEqual(here.payload["deferred"], .bool(false))
        let folder = try XCTUnwrap(here.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.entries.first?.text.trimmingCharacters(in: .newlines), "added by tracker")
        let home = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.addTask, ["project": .string(links + "/home"), "title": .string("Z")]),
                context: Self.sessionCaller
            )
        }
        XCTAssertEqual(home, "tracker_not_a_project")
        await running.runtime.shutdown()
    }

    /// A session in no project, here in the home folder, adds to another
    /// project from its folder; a file it puts there is text, for it has
    /// no project to copy one from.
    func testASessionInNoProjectAddsFromItsFolder() async throws {
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let (fixture, running) = try await Self.start(agentCwd: home)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, running)
        await running.daemon.runSamplingCycle()

        try await Self.ownerAsked(running, "заведи им задачу")
        let added = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "project": .string(other), "title": .string("X"), "quote": .string("заведи им задачу"),
            ]),
            context: Self.sessionCaller
        )
        let folder = try XCTUnwrap(added.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(
            doc.entries.first?.text.trimmingCharacters(in: .newlines),
            "added from \(home) by tracker on the owner's word: заведи им задачу")
        let copied = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.putFile, [
                    "project": .string(other), "task": .number(2), "name": .string("a.txt"),
                    "path": .string(home + "/.zshrc"),
                ]),
                context: Self.sessionCaller
            )
        }
        XCTAssertEqual(copied, "tracker_file_outside")
        let written = try await running.daemon.handle(
            try Self.agent(.putFile, [
                "project": .string(other), "task": .number(2), "name": .string("a.txt"), "text": .string("a"),
            ]),
            context: Self.sessionCaller
        )
        XCTAssertEqual(written.payload["path"], .string(folder + "/a.txt"))
        await running.runtime.shutdown()
    }

    /// A Codex thread whose folder Saqlume does not know writes into no
    /// other project either: it cannot tell where it comes from, nor whether
    /// the path is its own project.
    func testAThreadNoWindowShowsAddsToNoOtherProject() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let server = Self.process(
            pid: 4_500, parentPID: 1, path: "/usr/bin/node", basename: "node", cwd: project
        )
        let mcp = Self.process(
            pid: 4_501, parentPID: 4_500, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp", cwd: project
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.window, server, mcp]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.trackerWithATask(other, running)
        await running.daemon.runSamplingCycle()
        let registry = await running.daemon.sessionRegistry
        registry.replace(with: registry.sessionsAndShape().sessions, shape: ProcessTreeShape(
            detached: [server.identity], threadServers: [server.identity]
        ))
        let thread = RequestContext(callerIdentity: mcp.identity).naming(thread: Self.codexThread)
        let before = try FileManager.default.contentsOfDirectory(atPath: other + "/.tracker").sorted()

        for request in [
            try Self.agent(.addTask, ["project": .string(other), "title": .string("X")]),
            try Self.agent(.putFile, [
                "project": .string(other), "task": .number(1), "name": .string("a.txt"), "text": .string("a"),
            ]),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: thread)
            }
            XCTAssertEqual(failed, "not_in_a_session", "\(request)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other + "/.tracker").sorted(), before)
        await running.runtime.shutdown()
    }

    // MARK: - Support

    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let window = process(
        pid: 7_171, parentPID: 1, path: DaemonFixture.windowPath, basename: "saqlume"
    )
    private static let agent = process(
        pid: 4_141, parentPID: 1, path: "/opt/homebrew/bin/claude", basename: "claude"
    )
    private static let script = process(
        pid: 4_142, parentPID: 4_141, path: "/usr/bin/python3", basename: "python3"
    )
    private static let windowCaller = RequestContext(callerIdentity: window.identity)
    private static let sessionCaller = RequestContext(callerIdentity: script.identity)

    /// The id of the agent's session in `start(agentCwd:)`.
    private static let claudeSession = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    /// A Codex thread another live session runs, when a test asks for one.
    private static let codexThread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
    /// A second Claude Code session, `second`, when a test asks for one.
    private static let secondSession = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a66"
    private static let secondAgent = process(
        pid: 4_343, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
    )
    private static let secondScript = process(
        pid: 4_344, parentPID: 4_343, path: "/usr/bin/python3", basename: "python3"
    )
    private static let secondCaller = RequestContext(callerIdentity: secondScript.identity)

    /// As `start`, with the agent standing in `agentCwd` under `name`, and a
    /// live Codex session of thread `codexThread` beside it when given, and
    /// the session `second` in the same folder when asked.
    private static func start(
        agentCwd: String, name: String? = "tracker", codexThread: String? = nil, second: Bool = false,
        subagent: Bool = false, languages: [String] = ["en-US"], eventPatience: Duration = .zero,
        timeZone: TimeZone? = nil, logins: [Int32: ClaudeLogin] = [:]
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let moved = process(
            pid: 4_141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: agentCwd
        )
        let codex = process(
            pid: 4_242, parentPID: 1,
            path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            basename: "codex", cwd: agentCwd
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [
                [window, moved, script] + (codexThread == nil ? [] : [codex])
                    + (subagent ? [subagentScript] : [])
                    + (second ? [process(
                        pid: 4_343, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
                        basename: "claude", cwd: agentCwd
                    ), secondScript] : []),
            ],
            preferredLanguages: languages
        )
        fixture.sessionMetadataByPID = [
            moved.identity.pid: AgentSessionMetadata(name: name, reportedState: nil, sessionID: claudeSession),
        ]
        if second {
            fixture.sessionMetadataByPID[secondAgent.identity.pid] = AgentSessionMetadata(
                name: "second", reportedState: nil, sessionID: secondSession
            )
        }
        if let codexThread {
            fixture.sessionMetadataByPID[codex.identity.pid] = AgentSessionMetadata(
                name: "other", reportedState: nil, sessionID: codexThread
            )
        }
        fixture.trackerEventPatience = eventPatience
        if let timeZone { fixture.timeZone = timeZone }
        if !logins.isEmpty { fixture.argumentReader = Logins(logins: logins) }
        return (fixture, try await fixture.start())
    }

    /// What the processes of `start(agentCwd:)` sign in with.
    private struct Logins: EphemeralArgumentReading {
        let logins: [Int32: ClaudeLogin]

        func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
            EphemeralArguments(login: logins[identity.pid] ?? .unnamed)
        }
    }

    /// A worktree `w` of `project`, as git lays one out.
    private static func worktree(in project: String) throws -> String {
        let worktree = project + "/.claude/worktrees/w"
        let own = project + "/.git/worktrees/w"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)
        return worktree
    }

    /// A tracker made from the window, with task 1 in it.
    private static func trackerWithATask(_ project: String, _ running: RunningDaemon) async throws {
        try await prepared(project, running, [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("Fix the login")],
        ])
    }

    /// The owner's `changes`, made from the window in `project`, which has
    /// no tracker yet. The first case to make them at a moment of the clock
    /// makes them and keeps the tracker; a later one copies it and lists it
    /// from the window, which opens the desk with its watch and its feed as
    /// the changes would have. Each change cost a commit, and the commits
    /// were most of these cases' time (2026-12-04).
    private static func prepared(
        _ project: String, _ running: RunningDaemon, _ changes: [[String: JSONValue]]
    ) async throws {
        let now = await running.daemon.dependencies.clock()
        let key = "\(changes) \(now.timeIntervalSince1970)"
        if try await TrackerPreparedCopy.copy(key, into: project) {
            _ = try await running.daemon.handle(try list(project), context: windowCaller)
            // At once, as after a change: the window reads the snapshot next.
            let desks = await running.daemon.trackerState.desks
            let desk = try XCTUnwrap(desks[project])
            await running.daemon.noteTrackerRevision(project: project, revision: await desk.revision)
            return
        }
        for fields in changes {
            _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
        }
        try TrackerPreparedCopy.keep(key, from: project)
    }

    /// Takes the stage mark off task [number]: a task from before the
    /// stages, which hands over and closes by the rules these cases are
    /// about. The stages have their own cases in TrackerStagesTests.
    private static func unmark(_ number: Int, _ project: String, _ running: RunningDaemon) async throws {
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let folder = try XCTUnwrap(index.item(number)?.folder)
        let path = project + "/.tracker/" + folder + "/task.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(of: "workflow: 1\n", with: "")
            .write(toFile: path, atomically: false, encoding: .utf8)
        await desk.rescan()
    }

    /// The `task.md` of task 1, the only top-level task.
    private static func taskFile(_ project: String) throws -> String {
        let folder = try XCTUnwrap(
            try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").first { $0.hasPrefix("1-") }
        )
        return try String(contentsOfFile: project + "/.tracker/" + folder + "/task.md", encoding: .utf8)
    }

    /// The twelve routes a session writes through.
    private static let agentRoutes: [HelperRouteKind] = [
        .postTask, .takeTask, .setTask, .setStage, .addTask, .putFile, .takeRelease, .setRelease, .setType,
        .addEpic, .addRelease, .moveTask, .offerTask, .postReview, .startReview, .judgeBrief,
    ]

    private static func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(kind: kind, payload: payload)
    }

    /// One write of each route, each on task 1.
    private static func everyWrite() throws -> [HelperRouteRequest] {
        [
            try agent(.postTask, ["task": .number(1), "text": .string("Done.")]),
            try agent(.takeTask, ["task": .number(1)]),
            try agent(.setTask, ["task": .number(1), "status": .string("review")]),
            try agent(.setStage, ["task": .number(1), "stage": .string("build")]),
            try agent(.addTask, ["title": .string("Fix the logout")]),
            try agent(.putFile, ["task": .number(1), "name": .string("a.txt"), "text": .string("a")]),
            try agent(.setType, ["task": .number(1), "type": .string("bug")]),
            try agent(.addEpic, ["title": .string("Payments")]),
            try agent(.moveTask, ["task": .number(1), "epic": .number(0)]),
        ]
    }

    private static func fixtureLines(_ route: String) throws -> [String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/requests/\(route).jsonl")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    /// A git checkout in a folder of its own: the agent's folder is known
    /// before the fixture, so the fixture's cannot hold it.
    private static func projectPath() throws -> String {
        let project = testTemporaryRoot + "/df-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        try FileManager.default.createDirectory(atPath: project + "/.git", withIntermediateDirectories: true)
        return project
    }

    private static func removeProject(_ project: String) {
        try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
    }

    private static func describe(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(kind: .describeTracker, payload: payload)
    }

    private static func start() async throws -> (DaemonFixture, RunningDaemon) {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, agent, script]]
        )
        return (fixture, try await fixture.start())
    }

    /// A git checkout under the fixture's folder.
    private static func project(in fixture: DaemonFixture) throws -> String {
        let project = fixture.root.appendingPathComponent("app").path
        try FileManager.default.createDirectory(
            atPath: project + "/.git", withIntermediateDirectories: true
        )
        return project
    }

    private static func list(_ project: String) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(kind: .trackerList, payload: ["project": .string(project)])
    }

    private static func change(_ project: String, _ change: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerChange, payload: ["project": .string(project), "change": .object(change)]
        )
    }

    private static func revision(_ answer: HelperRouteResponse) throws -> Int {
        guard case let .number(revision)? = answer.payload["revision"] else {
            throw NoRevision()
        }
        return Int(revision)
    }

    private static func items(_ answer: HelperRouteResponse) throws -> [[String: JSONValue]] {
        guard case let .array(items)? = answer.payload["items"] else { return [] }
        return items.compactMap { item in
            guard case let .object(fields) = item else { return nil }
            return fields
        }
    }

    private static func process(
        pid: Int32, parentPID: Int32, path: String, basename: String, cwd: String = "/private/project"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }

    private static func failureCode(
        _ body: () async throws -> HelperRouteResponse
    ) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch {
            return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)"
        }
    }
}

private struct NoRevision: Error {}

private extension JSONValue {
    var text: String? {
        guard case let .string(text) = self else { return nil }
        return text
    }

    func field(_ key: String) -> JSONValue? {
        guard case let .object(fields) = self else { return nil }
        return fields[key]
    }
}

// Codex review 2026-12-01, findings 13 and 17.
extension TrackerRouteTests {
    /// A thread no window shows reads no tracker either: its folder is the
    /// shared server's, which may be another project's, and the first
    /// reading would ready that tracker, its history begun and its closed
    /// folders taken into the archive.
    func testAThreadNoWindowShowsReadsNoTracker() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let folder = project + "/.tracker/1-old"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try "---\ntitle: Old\nstatus: done\norder: 1024\n---\n".write(
            toFile: folder + "/task.md", atomically: true, encoding: .utf8)
        let server = Self.process(
            pid: 4_500, parentPID: 1, path: "/usr/bin/node", basename: "node", cwd: project
        )
        let mcp = Self.process(
            pid: 4_501, parentPID: 4_500, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp", cwd: project
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.window, server, mcp]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let registry = await running.daemon.sessionRegistry
        registry.replace(with: registry.sessionsAndShape().sessions, shape: ProcessTreeShape(
            detached: [server.identity], threadServers: [server.identity]
        ))
        let thread = RequestContext(callerIdentity: mcp.identity).naming(thread: Self.codexThread)
        let before = try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").sorted()

        for payload: [String: JSONValue] in [[:], ["task": .number(1)], ["archive": .string("old")]] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(try Self.describe(payload), context: thread)
            }
            XCTAssertEqual(failed, "not_in_a_session", "\(payload)")
        }

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").sorted(), before)
        let desks = await running.daemon.trackerState.desks
        XCTAssertNil(desks[project])
        await running.runtime.shutdown()
    }

    /// Whether `answer` goes into one line the window takes.
    private static func fitsALine(_ answer: HelperRouteResponse) throws -> Bool {
        let envelope = try ResponseEnvelope(requestID: "req-1", type: answer.type, payload: answer.payload)
        return try ProtocolCodec.encodeResponse(envelope).count + 1 <= 1_048_576
    }

    /// An archived epic with more archived tasks than a line holds lists the
    /// first of them, as many as fit, and says the list is cut; to the
    /// window and to a session alike.
    func testAnArchivedEpicWithTooManyTasksIsCut() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        for number in [2, 1] {
            try await Self.owner(project, running, [
                "kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done"),
            ])
        }
        let read = await desk.index().archive
        let archive = try XCTUnwrap(read)
        let epic = try XCTUnwrap(archive.row(1))
        let title = String(repeating: "t", count: 300)
        let many = (100..<3_600).map { number in
            TrackerArchiveRow(
                number: number, kind: .task, status: .done, title: title, epic: 1,
                path: "1-payments/\(number)-t", created: nil, closed: nil, commit: epic.commit)
        }
        try Self.writeArchive(project, archive.rows + many)
        await running.daemon.runSamplingCycle()

        let window = try await running.daemon.handle(try Self.archivedTask(project, 1), context: Self.windowCaller)
        let session = try await running.daemon.handle(
            try Self.describe(["epic": .number(1)]), context: Self.sessionCaller)

        for answer in [window, session] {
            XCTAssertTrue(try Self.fitsALine(answer), answer.type)
            XCTAssertEqual(answer.payload["tasks_truncated"], .bool(true))
            guard case let .array(tasks)? = answer.payload["tasks"] else { return XCTFail("no tasks") }
            XCTAssertGreaterThan(tasks.count, 100)
            XCTAssertLessThan(tasks.count, 3_501)
            guard case let .object(first)? = tasks.first else { return XCTFail("no first task") }
            XCTAssertEqual(first["number"], .number(2))
        }
        await running.runtime.shutdown()
    }

    /// An archived task whose feed alone is longer than a line is refused
    /// with a reason that fits one.
    func testAnArchivedTaskTooLongForALineIsRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        for _ in 0..<3 {
            try await Self.owner(project, running, [
                "kind": .string("comment"), "number": .number(1),
                "text": .string(asciiRepeating("a", count: 360_000)),
            ], delivered: nil)
        }
        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        await running.daemon.runSamplingCycle()

        let window = await Self.failureCode {
            try await running.daemon.handle(try Self.archivedTask(project, 1), context: Self.windowCaller)
        }
        let session = await Self.failureCode {
            try await running.daemon.handle(try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        }

        XCTAssertEqual(window, "tracker_answer_too_large")
        XCTAssertEqual(session, "tracker_answer_too_large")
        await running.runtime.shutdown()
    }
}

// Task 6 of the stages plan: set_stage, and the stage in the answers of the
// session's tools (`docs/records/2026-11-30-tracker-stages-design.md`).
extension TrackerRouteTests {
    private static let standard = TrackerWorkflowChoice.standard(.en).workflow

    /// A project's own workflow: two task stages, the last a gate, and texts
    /// the cases can find.
    private static let projectWorkflow = """
        Look first.

        # Task

        ## Look {id: look}
        LOOK-ONE

        ## Ship {id: ship, gate}
        SHIP-TEXT

        ## Returned {on: returned}
        PROJECT-RETURNED

        ## Done {on: done}
        PROJECT-DONE

        # Epic

        ## Lead {id: lead, gate}
        LEAD-TEXT

        """

    /// Switches the project's releases off: its own workflow is the
    /// standard one with `{releases: none}`. The cases about the archive
    /// and the owner's closing close tasks so, without a release taking a
    /// number and a row of the list; the releases have their own cases in
    /// TrackerReleasesTests.
    private static func withoutReleases(_ project: String) throws {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "{releases: accumulate}", with: "{releases: none}")
        try writeWorkflow(text, into: project)
    }

    private static func writeWorkflow(_ text: String, into project: String) throws {
        try FileManager.default.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        try text.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
    }

    /// The stages of an answer, each as `<id> <state>`.
    private static func marks(_ answer: HelperRouteResponse) -> [String] {
        guard case let .array(stages)? = answer.payload["stages"] else { return [] }
        return stages.compactMap { stage in
            guard case let .object(fields) = stage, let id = fields["id"]?.text,
                  let state = fields["state"]?.text else { return nil }
            return id + " " + state
        }
    }

    /// The text of stage [key] of the standard's cycle [kind], as an answer
    /// carries it.
    private static func stageText(_ kind: TrackerCycleKind, _ key: String) -> String {
        (standard.cycles[kind]?.stage(key)?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func ask(
        _ running: RunningDaemon, _ kind: HelperRouteKind, _ payload: [String: JSONValue],
        as caller: RequestContext = sessionCaller
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(try agent(kind, payload), context: caller)
    }

    private static let taskStages = [
        "requirements", "design", "plan", "build", "trial", "review", "verify", "acceptance",
    ]

    func testSetStageMovesAndAnswersTheStagesText() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // In auto: in interactive no reason passes a gate (task 116).
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])

        let moved = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("build"), "skip": .string("A one-line fix."),
        ])

        XCTAssertEqual(moved.type, "tracker_stage")
        XCTAssertEqual(moved.payload["number"], .number(1))
        XCTAssertEqual(moved.payload["status"], .string("working"))
        XCTAssertEqual(moved.payload["stage"], .string("build"))
        XCTAssertEqual(moved.payload["workflow"], .string("standard"))
        XCTAssertEqual(moved.payload["stage_text"], .string(Self.stageText(.task, "build")))
        XCTAssertNil(moved.payload["first_thing"])
        XCTAssertEqual(Self.marks(moved), [
            "requirements skipped", "design skipped", "plan skipped", "build current",
            "trial ahead", "review ahead", "verify ahead", "acceptance ahead",
        ])
        guard case let .array(stages)? = moved.payload["stages"], case let .object(first)? = stages.first else {
            return XCTFail("no stages: \(moved.payload)")
        }
        XCTAssertEqual(first["name"], .string("Requirements"))
        XCTAssertEqual(first["gate"], .bool(true))
        XCTAssertEqual(first["optional"], .bool(true))
        // Only a gate that holds once entered says so (task 121).
        XCTAssertNil(first["gate_entered"])
        let trial = stages.compactMap { stage -> [String: JSONValue]? in
            guard case let .object(fields) = stage, fields["id"] == .string("trial") else { return nil }
            return fields
        }.first
        XCTAssertEqual(trial?["gate"], .bool(true))
        XCTAssertEqual(trial?["gate_entered"], .bool(true))
        let file = try Self.taskFile(project)
        XCTAssertTrue(file.contains("stage: build\n"), file)
        XCTAssertTrue(file.contains("stage build by tracker"), file)

        let on = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("trial")])

        XCTAssertEqual(Array(Self.marks(on).prefix(5)), [
            "requirements skipped", "design skipped", "plan skipped", "build passed", "trial current",
        ])
        XCTAssertEqual(on.payload["stage_text"], .string(Self.stageText(.task, "trial")))
        await running.runtime.shutdown()
    }

    /// The outcome of a stage through the route (task 322): with the mark
    /// the step forward needs it and writes it; without the mark it goes on.
    func testSetStageCarriesTheOutcome() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("build"), "skip": .string("A one-line fix."),
            "tracker_fields_known": .bool(true),
        ])

        let refused = await Self.failureCode {
            try await Self.ask(running, .setStage, [
                "task": .number(1), "stage": .string("trial"), "tracker_fields_known": .bool(true),
            ])
        }
        XCTAssertEqual(refused, "tracker_stage_outcome")
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("trial"), "outcome": .string("The fix\nis in."),
            "tracker_fields_known": .bool(true),
        ])
        var file = try Self.taskFile(project)
        XCTAssertTrue(file.contains("outcome of stage build by tracker: The fix is in."), file)

        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("review")])
        file = try Self.taskFile(project)
        XCTAssertTrue(file.contains("stage review by tracker"), file)
        await running.runtime.shutdown()
    }

    /// set_stage moves what the caller holds: a free task is taken first.
    func testSetStageOnAFreeTaskSaysTakeItFirst() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let before = try Self.taskFile(project)

        let failed = await Self.failureCode {
            try await Self.ask(running, .setStage, [
                "task": .number(1), "stage": .string("build"), "skip": .string("A one-line fix."),
            ])
        }

        XCTAssertEqual(failed, "tracker_not_held")
        XCTAssertEqual(try Self.taskFile(project), before)
        XCTAssertTrue(SaqlumeTools.advice(for: "tracker_not_held")?.contains("take_task") == true)
        await running.runtime.shutdown()
    }

    /// take_task puts no stage: the session reads the workflow's first thing
    /// and the stages, and chooses its first stage itself, a task and an
    /// epic alike.
    func testTakeTaskWithoutAStageAnswersTheFirstThing() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let epic = try await Self.ask(running, .takeTask, ["epic": .number(1)])
        let task = try await Self.ask(running, .takeTask, ["task": .number(2)])
        let read = try await Self.ask(running, .describeTracker, ["epic": .number(1)])

        let first = Self.standard.firstThing.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(first.isEmpty)
        for (answer, ids) in [
            (epic, ["plan", "work", "summary"]), (task, Self.taskStages), (read, ["plan", "work", "summary"]),
        ] {
            XCTAssertEqual(answer.payload["first_thing"], .string(first), answer.type)
            XCTAssertEqual(answer.payload["stage"], .null, answer.type)
            XCTAssertEqual(answer.payload["stage_text"], .null, answer.type)
            XCTAssertEqual(answer.payload["workflow"], .string("standard"), answer.type)
            XCTAssertEqual(Self.marks(answer), ids.map { $0 + " ahead" }, answer.type)
        }
        XCTAssertFalse(try String(
            contentsOfFile: project + "/.tracker/1-payments/2-refunds/task.md", encoding: .utf8
        ).contains("stage:"))
        await running.runtime.shutdown()
    }

    /// A session after /clear, or a new holder, goes on where the task is:
    /// take_task and describe_tracker answer the current stage's text.
    func testTakeTaskWithAStageAnswersItsText() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // In auto: in interactive no reason passes a gate (task 116).
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("build"), "skip": .string("A one-line fix."),
        ])
        _ = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("open")])

        let taken = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let read = try await Self.ask(running, .describeTracker, ["task": .number(1)])

        for answer in [taken, read] {
            XCTAssertEqual(answer.payload["stage"], .string("build"), answer.type)
            XCTAssertEqual(answer.payload["stage_text"], .string(Self.stageText(.task, "build")), answer.type)
            XCTAssertNil(answer.payload["first_thing"], answer.type)
            XCTAssertEqual(answer.payload["workflow"], .string("standard"), answer.type)
            XCTAssertEqual(Self.marks(answer)[3], "build current", answer.type)
        }
        await running.runtime.shutdown()
    }

    /// A session with no window open on the project goes by the project's
    /// own workflow, read through the daemon's one source.
    func testAWindowlessSessionGetsTheProjectWorkflow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let folder = project + "/.tracker/1-look"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try "---\ntitle: Look\nstatus: open\norder: 1024\nworkflow: 1\n---\n".write(
            toFile: folder + "/task.md", atomically: true, encoding: .utf8)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()

        let taken = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let moved = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("look")])
        let read = try await Self.ask(running, .describeTracker, ["task": .number(1)])

        XCTAssertEqual(taken.payload["workflow"], .string("project"))
        XCTAssertEqual(taken.payload["first_thing"], .string("Look first."))
        XCTAssertEqual(Self.marks(taken), ["look ahead", "ship ahead"])
        XCTAssertEqual(moved.payload["stage_text"], .string("LOOK-ONE"))
        XCTAssertEqual(read.payload["workflow"], .string("project"))
        XCTAssertEqual(read.payload["stage_text"], .string("LOOK-ONE"))
        let watches = await running.daemon.trackerState.watches
        XCTAssertNil(watches[project])
        await running.runtime.shutdown()
    }

    /// The workflow is read anew on every call: an edit applies at once, and
    /// a stage added before the current one is missed, not passed.
    func testAnEditedProjectWorkflowAppliesOnTheNextCall() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let first = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("look")])
        XCTAssertEqual(first.payload["stage_text"], .string("LOOK-ONE"))

        try Self.writeWorkflow(
            Self.projectWorkflow
                .replacingOccurrences(of: "LOOK-ONE", with: "LOOK-TWO, edited")
                .replacingOccurrences(of: "## Look {id: look}", with: "## Prep {id: prep}\nPREP\n\n## Look {id: look}"),
            into: project)
        let read = try await Self.ask(running, .describeTracker, ["task": .number(1)])

        XCTAssertEqual(read.payload["stage_text"], .string("LOOK-TWO, edited"))
        XCTAssertEqual(Self.marks(read), ["prep missed", "look current", "ship ahead"])
        await running.runtime.shutdown()
    }

    /// The session that closes its own task on the owner's word hears the
    /// cycle's text of done in the answer, and finds no note of it after.
    func testOwnDoneAnswersTheEventText() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        for stage in ["look", "ship"] {
            _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string(stage)])
        }
        _ = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("review")])
        try await Self.owner(
            project, running, ["kind": .string("comment"), "number": .number(1), "text": .string("Accept task.")],
            delivered: true)
        _ = await Self.notice(running)

        let closed = try await Self.ask(
            running, .setTask, ["task": .number(1), "status": .string("done")])

        XCTAssertEqual(closed.payload["status"], .string("done"))
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        let text = try XCTUnwrap(closed.payload["event_text"]?.text)
        XCTAssertTrue(text.hasPrefix("[event 1-"), text)
        XCTAssertTrue(text.contains("PROJECT-DONE"), text)
        let left = await Self.notice(running)
        XCTAssertNil(left)
        await running.runtime.shutdown()
    }

    /// A stage the edited file no longer has: the answer has no text for it,
    /// and says what to do instead, set_stage onto any stage of the new cycle
    /// (the design's "Файл сменили посреди работы").
    func testAStageTheFileNoLongerHasPointsToTheNewCycle() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("look")])

        try Self.writeWorkflow(
            Self.projectWorkflow.replacingOccurrences(of: "## Look {id: look}", with: "## Check {id: check}"),
            into: project)
        let read = try await Self.ask(running, .describeTracker, ["task": .number(1)])

        XCTAssertEqual(read.payload["stage"], .string("look"))
        XCTAssertEqual(read.payload["stage_text"], .null)
        let pointer = try XCTUnwrap(read.payload["first_thing"]?.text)
        XCTAssertTrue(pointer.hasPrefix("Stage look is no longer in the workflow: set_stage"), pointer)
        XCTAssertTrue(pointer.contains("Look first."), pointer)
        let moved = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("check")])
        XCTAssertEqual(moved.payload["stage"], .string("check"))
        XCTAssertNil(moved.payload["first_thing"])
        await running.runtime.shutdown()
    }

    /// The owner's Accept on the last stage, pressed in the window, is the
    /// word the holder closes on: its set_task done closes the task and
    /// answers the text of done.
    func testAnAcceptInTheWindowLetsTheHolderClose() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        for stage in ["look", "ship"] {
            _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string(stage)])
        }
        _ = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("review")])
        let file = project + "/.tracker/1-fix-the-login/task.md"
        let wait = TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8)).wait

        _ = try await running.daemon.trackerChange(
            project: project, change: .acceptStage(number: 1, stage: "ship", since: wait, workflow: nil),
            context: Self.windowCaller)
        let told = await Self.notice(running)
        let closed = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("done")])

        let accept = try XCTUnwrap(told)
        XCTAssertTrue(accept.hasPrefix("[event 1-"), accept)
        XCTAssertEqual(closed.payload["status"], .string("done"))
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        let text = try XCTUnwrap(closed.payload["event_text"]?.text)
        XCTAssertTrue(text.hasPrefix("[event 1-"), text)
        XCTAssertNotEqual(text.prefix(while: { $0 != "]" }), accept.prefix(while: { $0 != "]" }))
        XCTAssertTrue(text.contains("PROJECT-DONE"), text)
        await running.runtime.shutdown()
    }

    /// git refusing the commit of the owner's change leaves it on the disk,
    /// where it stands: the holder hears its event all the same (ruling 28).
    func testAnEventOfAChangeGitRefusedIsTold() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        for stage in ["look", "ship"] {
            _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string(stage)])
        }
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }

        let refused = await Self.failureCode {
            try await running.daemon.trackerChange(
                project: project, change: .returnToStage(number: 1, stage: "look", text: nil, workflow: nil),
                context: Self.windowCaller)
        }
        let told = await Self.notice(running)

        XCTAssertNotNil(refused)
        XCTAssertTrue(told?.contains("PROJECT-RETURNED") ?? false, told ?? "")
        await running.runtime.shutdown()
    }

    /// The lead moves a task of its epic only when no other live session
    /// holds it: the daemon checks the holder first, and passes the one it
    /// found gone to the desk (ruling 25).
    func testALeadMovesNoTaskAnotherLiveSessionHolds() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // In auto: in interactive no reason passes a gate (task 116).
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await Self.ask(running, .takeTask, ["epic": .number(1)])
        _ = try await Self.ask(running, .takeTask, ["task": .number(2)], as: Self.secondCaller)
        let move: [String: JSONValue] = [
            "task": .number(2), "stage": .string("build"), "skip": .string("A one-line fix."),
        ]

        let taken = await Self.failureCode { try await Self.ask(running, .setStage, move) }

        XCTAssertEqual(taken, "tracker_taken")
        let held = try await desk.held(of: 2)
        XCTAssertEqual(held?.id, "claude \(Self.secondSession)")

        let gone = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 2, by: gone, status: .working, slug: nil, expecting: held))
        let moved = try await Self.ask(running, .setStage, move)

        XCTAssertEqual(moved.type, "tracker_stage")
        XCTAssertEqual(moved.payload["stage"], .string("build"))
        let still = try await desk.holder(of: 2)
        XCTAssertEqual(still, "claude dead-id")
        await running.runtime.shutdown()
    }

    /// The owner closing a task that lives by the stages is told to its live
    /// holder once: the event with the cycle's text, not the old note too
    /// (ruling 19).
    func testTheOwnerClosingAMarkedTaskIsToldOnce() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // In auto: in interactive no reason passes a gate (task 116).
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("build"), "skip": .string("A one-line fix."),
        ])

        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])

        let note = await Self.notice(running)
        let told = try XCTUnwrap(note)
        XCTAssertEqual(told.components(separatedBy: "the owner closed").count - 1, 1, told)
        XCTAssertTrue(told.contains("[event 1-"), told)
        let done = (Self.standard.cycles[.task]?.events[.done] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(told.contains(done), told)
        await running.runtime.shutdown()
    }

    /// The owner's changes from the window go by the workflow that applies
    /// to the project, not the standard (ruling 20).
    func testTheOwnersChangesGoByTheProjectWorkflow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("look")])

        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("returned")])

        let note = await Self.notice(running)
        let told = try XCTUnwrap(note)
        XCTAssertTrue(told.contains("PROJECT-RETURNED"), told)
        await running.runtime.shutdown()
    }

    /// A holder gone when the owner returns the task hears nothing: the
    /// cycle's text goes into the feed, for the next session to read
    /// (ruling 18).
    func testADeadHoldersEventGoesIntoTheFeed() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        // In auto: in interactive no reason passes a gate (task 116).
        try await Self.owner(project, running, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")])
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let gone = TrackerAgent(holder: "claude dead-id", author: "session gone")
        _ = try await desk.apply(.agentStatus(number: 1, by: gone, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStage(
            number: 1, by: gone, stage: "build", skip: "A one-line fix.",
            workflow: TrackerWorkflowChoice.standard(.en)))

        try await Self.owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("returned")])

        let returned = (Self.standard.cycles[.task]?.events[.returned] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(returned.isEmpty)
        let file = try Self.taskFile(project)
        XCTAssertTrue(file.contains(returned), file)
        let left = await Self.notice(running)
        XCTAssertNil(left)
        await running.runtime.shutdown()
    }

    /// The standard comes in the language the owner reads.
    func testTheStandardWorkflowIsInTheOwnersLanguage() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, languages: ["ru-RU"])
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let taken = try await Self.ask(running, .takeTask, ["task": .number(1)])

        guard case let .array(stages)? = taken.payload["stages"], case let .object(first)? = stages.first else {
            return XCTFail("no stages: \(taken.payload)")
        }
        XCTAssertEqual(first["name"], .string("Требования"))
        let russian = TrackerWorkflowChoice.standard(.ru).workflow.firstThing
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(taken.payload["first_thing"], .string(russian))
        await running.runtime.shutdown()
    }
}

// Task 7 of the stages plan: what the window reads of the stages, the
// owner's two presses, and the events the window prints into the holder's
// console (`docs/records/2026-11-30-tracker-stages-design.md`, «Окно»,
// «События», «Доставка»).
extension TrackerRouteTests {
    /// The holder as the header names the case's session.
    private static let holder = "claude \(claudeSession)"

    /// A workflow with one optional stage between two others, the last a
    /// gate as a task cycle's must be: a stage skipped, stepped back past
    /// and skipped again.
    private static let skippingWorkflow = """
        Pick a stage.

        # Task

        ## Alpha {id: a}
        A-TEXT

        ## Beta {id: b, optional}
        B-TEXT

        ## Gamma {id: c, gate}
        C-TEXT

        # Epic

        ## Lead {id: lead}
        LEAD-TEXT

        """

    /// The events of an answer, each as its fields.
    private static func events(_ answer: HelperRouteResponse) -> [[String: JSONValue]] {
        guard case let .array(events)? = answer.payload["events"] else { return [] }
        return events.compactMap { event in
            guard case let .object(fields) = event else { return nil }
            return fields
        }
    }

    /// Task 1 held by the case's session on the standard's first gate,
    /// handed over: waiting for the owner. Answers its `wait` number.
    private static func waitingAtTheFirstGate(_ project: String, _ running: RunningDaemon) async throws -> Int {
        try await trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await ask(running, .takeTask, ["task": .number(1)])
        _ = try await ask(running, .setStage, ["task": .number(1), "stage": .string("requirements")])
        let review = try await ask(running, .setTask, ["task": .number(1), "status": .string("review")])
        XCTAssertEqual(review.payload["status"], .string("review"))
        return try XCTUnwrap(TrackerFormat.parse(try taskFile(project)).waitSince)
    }

    private static func accept(_ project: String, stage: String, since: Int) throws -> HelperRouteRequest {
        try change(project, [
            "kind": .string("accept_stage"), "number": .number(1), "stage": .string(stage),
            "since": .number(Double(since)),
        ])
    }

    private static func seenWord(_ project: String, _ ids: [String]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerEventsSeen,
            payload: ["project": .string(project), "ids": .array(ids.map(JSONValue.string))])
    }

    /// The list says the workflow that applies once, beside the rows: the
    /// cycles' stages with their names and marks, where it comes from and
    /// why a file was passed over. Each row says where its item stands, and
    /// a task of an epic works in the epic's mode.
    func testTheListCarriesTheWorkflowOnce() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        try Self.writeWorkflow("Nothing here.\n", into: project)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("set_mode"), "number": .number(1), "mode": .string("auto")]),
            context: Self.windowCaller)
        _ = try await Self.ask(running, .takeTask, ["task": .number(2)])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(2), "stage": .string("build"), "skip": .string("A one-line fix."),
        ])

        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)

        guard case let .object(workflow)? = listed.payload["workflow"],
              case let .object(cycles)? = workflow["cycles"],
              case let .array(task)? = cycles["task"], case let .array(epic)? = cycles["epic"]
        else { return XCTFail("no workflow: \(listed.payload)") }
        // The project's file does not parse: the standard applies, and the
        // list says why.
        XCTAssertEqual(workflow["origin"], .string("standard"))
        guard case let .array(problems)? = workflow["problems"], case let .object(problem)? = problems.first
        else { return XCTFail("no problems: \(workflow)") }
        XCTAssertEqual(problems.count, 1)
        XCTAssertEqual(problem["origin"], .string("project"))
        XCTAssertEqual(problem["path"], .string(project + "/.tracker/workflow.md"))
        XCTAssertEqual(problem["line"], .number(1))
        XCTAssertEqual(problem["message"], .string("The file has no task cycle."))
        XCTAssertEqual(task.compactMap { stage -> String? in
            guard case let .object(fields) = stage else { return nil }
            return fields["id"]?.text
        }, Self.taskStages)
        // A gate says the phrase that accepts it (task 256).
        let language = await running.daemon.trackerLanguage()()
        func accept(_ name: String) -> JSONValue {
            .string(language == .ru ? "\(name) принимаю" : "accept \(name)")
        }
        XCTAssertEqual(task.first, .object([
            "id": .string("requirements"), "name": .string("Requirements"), "gate": .bool(true),
            "optional": .bool(true), "accept": accept("requirements"),
        ]))
        // The window's copy of the workflow marks the trial too (task 121's
        // review).
        XCTAssertEqual(task.first {
            if case let .object(fields) = $0 { return fields["id"] == .string("trial") }
            return false
        }, .object([
            "id": .string("trial"), "name": .string("Trial"), "gate": .bool(true),
            "optional": .bool(true), "gate_entered": .bool(true), "accept": accept("trial"),
        ]))
        XCTAssertEqual(epic.count, Self.standard.cycles[.epic]?.stages.count)
        // Keys and names, never the texts the sessions read.
        XCTAssertNil(workflow["first_thing"])
        let rows = try Self.items(listed)
        for row in rows {
            XCTAssertNil(row["stages"])
            XCTAssertNil(row["workflow"])
            XCTAssertNil(row["stage_text"])
        }
        let lead = try XCTUnwrap(rows.first { $0["number"] == .number(1) })
        let held = try XCTUnwrap(rows.first { $0["number"] == .number(2) })
        XCTAssertEqual(lead["mode"], .string("auto"))
        XCTAssertEqual(held["mode"], .string("auto"))
        XCTAssertEqual(held["stage"], .string("build"))
        XCTAssertEqual(held["entered"], .array([.string("build")]))
        XCTAssertEqual(held["skipped"], .array(["requirements", "design", "plan"].map(JSONValue.string)))
        XCTAssertEqual(held["session"], .string(Self.holder))
        // A new item, at work and not waiting for the owner.
        XCTAssertEqual(held["marked"], .bool(true))
        XCTAssertNil(held["wait_since"])
        await running.runtime.shutdown()
    }

    /// The list's workflow carries the release cycle's stages and whether
    /// releases accumulate: the standard has both, a file with
    /// `{releases: none}` says none.
    func testTheListCarriesTheReleaseCycleAndMode() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)

        func workflow() async throws -> [String: JSONValue] {
            let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
            guard case let .object(workflow)? = listed.payload["workflow"] else {
                XCTFail("no workflow: \(listed.payload)")
                return [:]
            }
            return workflow
        }
        let standard = try await workflow()
        guard case let .object(cycles)? = standard["cycles"], case let .array(release)? = cycles["release"]
        else { return XCTFail("no release cycle: \(standard)") }
        XCTAssertEqual(release.count, Self.standard.cycles[.release]?.stages.count)
        XCTAssertFalse(release.isEmpty)
        XCTAssertEqual(standard["releases"], .bool(true))

        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        let off = try await workflow()
        XCTAssertEqual(off["releases"], .bool(false))
        await running.runtime.shutdown()
    }

    /// Task 188 and its codex review: the reason of a skip reads the same
    /// from the note of a trial accepted before, and a reason or a name that
    /// says "skipped by" moves neither the key nor the reason.
    func testASkipReasonReadsEveryFormOfTheNote() {
        func reason(_ text: String) -> [String]? {
            LiveHelperDaemon.skipReason(TrackerEntry(at: "2026-12-08 10:00", author: "note", text: text))
                .map { [$0.key, $0.reason] }
        }
        XCTAssertEqual(reason("stage plan skipped by s: one step"), ["plan", "one step"])
        XCTAssertEqual(
            reason("stage trial skipped as accepted before by s: tests only: it was skipped by x"),
            ["trial", "tests only: it was skipped by x"])
        XCTAssertEqual(
            reason("stage design skipped by s on the owner's word: принимаю, пропусти design"),
            ["design", "принимаю, пропусти design"])
        XCTAssertNil(reason("stage design accepted by s on the owner's word: it was skipped by me: ok"))
        XCTAssertNil(reason("stage trial by s"))
        XCTAssertNil(reason("file plan.md by s"))
    }

    /// Who skipped a stage, as the card of a stage says it (task 322).
    func testTheSkipperIsReadFromTheNote() {
        func by(_ text: String) -> String? {
            LiveHelperDaemon.skipper(TrackerEntry(at: "2026-12-14 16:02", author: "note", text: text))
        }
        XCTAssertEqual(by("stage plan skipped by saqlume#322: one step"), "saqlume#322")
        XCTAssertEqual(by("stage trial skipped as accepted before by s: tests only: x"), "s")
        XCTAssertEqual(by("stage design skipped by s on the owner's word: принимаю"), "s")
        XCTAssertNil(by("stage trial by s"))
    }

    /// The window's answer about one task says why each stage it skips was
    /// skipped: the latest reason of each, as a stage skipped again after
    /// a step back has a new one. It says the stages as the list does,
    /// without the texts the sessions read.
    func testTheTaskAnswerCarriesTheLatestSkipReason() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.skippingWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let steps: [(String, String?)] = [
            ("a", nil), ("c", "Not needed yet."), ("a", nil), ("c", "Not needed at all."),
        ]
        for (stage, skip) in steps {
            var payload: [String: JSONValue] = ["task": .number(1), "stage": .string(stage)]
            if let skip { payload["skip"] = .string(skip) }
            _ = try await Self.ask(running, .setStage, payload)
        }

        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]),
            context: Self.windowCaller)

        XCTAssertEqual(window.payload["skip_reasons"], .object(["b": .string("Not needed at all.")]))
        // Who skipped it and when, for the card of a stage (task 322).
        guard case let .object(skippers)? = window.payload["skip_by"],
            case let .object(by)? = skippers["b"], case let .string(at)? = by["at"]
        else { return XCTFail("no skipper: \(String(describing: window.payload["skip_by"]))") }
        XCTAssertEqual(skippers.count, 1)
        XCTAssertNotNil(by["by"])
        XCTAssertNotNil(ISO8601DateFormatter().date(from: at))
        XCTAssertEqual(Self.marks(window), ["a passed", "b skipped", "c current"])
        XCTAssertEqual(window.payload["stage"], .string("c"))
        XCTAssertEqual(window.payload["workflow"], .string("project"))
        XCTAssertNil(window.payload["stage_text"])
        XCTAssertNil(window.payload["first_thing"])
        await running.runtime.shutdown()
    }

    /// The window's answer about a task carries its stays for the card of a
    /// stage (task 322): each with what the session said of it and its
    /// rounds of review, the step back that began one.
    func testTheTaskAnswerCarriesTheStaysOfItsStages() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.skippingWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        let known: JSONValue = .bool(true)
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("a"), "tracker_fields_known": known])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("c"), "skip": .string("Not needed."),
            "outcome": .string("A is done."), "tracker_fields_known": known,
        ])
        _ = try await Self.ask(running, .setStage, [
            "task": .number(1), "stage": .string("a"), "outcome": .string("Back to a."), "tracker_fields_known": known,
        ])

        let window = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]),
            context: Self.windowCaller)

        guard case let .array(visits)? = window.payload["stage_visits"] else {
            return XCTFail("no stays: \(window.payload)")
        }
        let objects = visits.compactMap { visit -> [String: JSONValue]? in
            guard case let .object(fields) = visit else { return nil }
            return fields
        }
        XCTAssertEqual(objects.map { $0["stage"] }, [.string("a"), .string("c"), .string("a")])
        XCTAssertEqual(objects[0]["outcomes"].flatMap(Self.texts), ["A is done."])
        XCTAssertEqual(objects[1]["outcomes"].flatMap(Self.texts), ["Back to a."])
        XCTAssertEqual(objects[0]["came_back"], .null)
        guard case let .object(back)? = objects[2]["came_back"] else { return XCTFail("no step back") }
        XCTAssertEqual(back["from"], .string("c"))
        XCTAssertEqual(back["by_owner"], .bool(false))
        XCTAssertNotEqual(objects[0]["left"], .null)
        XCTAssertEqual(objects[2]["left"], .null)
        XCTAssertNil(window.payload["epic_tasks"])
        await running.runtime.shutdown()
    }

    private static func texts(_ value: JSONValue) -> [String]? {
        guard case let .array(items) = value else { return nil }
        return items.compactMap { item in
            guard case let .object(fields) = item, case let .string(text)? = fields["text"] else { return nil }
            return text
        }
    }

    /// An answer past a line loses the stays and an epic's rows first, not
    /// its feed (task 322).
    func testAnAnswerPastALineLosesItsStaysFirst() throws {
        let long = JSONValue.string(String(repeating: "x", count: LiveHelperDaemon.trackerLineBytes))
        let fitted = try LiveHelperDaemon.fittingALine(
            type: "tracker_task",
            payload: ["history": .array([.string("feed")]), "stage_visits": .array([long]), "epic_tasks": .array([])],
            number: 1)
        XCTAssertNil(fitted.payload["stage_visits"])
        XCTAssertNil(fitted.payload["epic_tasks"])
        XCTAssertEqual(fitted.payload["history"], .array([.string("feed")]))
    }

    /// An epic's row of a task (task 322): its rounds, the defects by
    /// severity, one written before severity unrated, the returns.
    func testAnEpicsRowCountsTheRoundsOfATask() {
        let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
        let entries = [
            TrackerEntry(at: "2026-12-14 10:00", author: "note", text: "stage build by a"),
            TrackerEntry(at: "2026-12-14 10:10", author: "note", text: "stage review by a"),
            TrackerEntry(
                at: "2026-12-14 10:20", author: "note",
                text: "findings of round 1 at stage review by a: codex\nmodels: reviewer x\n"
                    + "- defect Д1 fix important: a\n- defect Д1 fix: b\n- not_defect Н1 none: c\n- defect - fix minor from-fix: d"),
            TrackerEntry(at: "2026-12-14 10:30", author: "note", text: "stage build by a"),
            TrackerEntry(
                at: "2026-12-14 10:40", author: "note",
                text: "findings of round 2 at stage review by a: codex\nmodels: reviewer x\n- unconfirmed - none: e"),
        ]
        let row = LiveHelperDaemon.epicTaskRow(
            number: 4, title: "Задача", status: "working", stage: "build", archived: false, entries: entries,
            order: ["build", "review"], zone: zone)
        guard case let .object(fields) = row else { return XCTFail("no row") }
        XCTAssertEqual(fields["rounds"], .number(2))
        XCTAssertEqual(fields["critical"], .number(0))
        XCTAssertEqual(fields["important"], .number(1))
        XCTAssertEqual(fields["minor"], .number(1))
        XCTAssertEqual(fields["unrated"], .number(1))
        XCTAssertEqual(fields["not_defect"], .number(1))
        XCTAssertEqual(fields["unconfirmed"], .number(1))
        XCTAssertEqual(fields["from_fix"], .number(1))
        XCTAssertEqual(fields["returns"], .number(1))
        XCTAssertEqual(fields["stage"], .string("build"))
    }

    /// The owner's "Accept stage", as the window sends it: `since` is the
    /// `wait_since` of the item's row in the list, the holder hears to go
    /// on, and a press from a wait gone by writes nothing. With no patience
    /// the helper tells the event itself and gives the window none.
    func testAcceptStageIsToldToTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let inTheFile = try await Self.waitingAtTheFirstGate(project, running)
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let row = try XCTUnwrap(try Self.items(listed).first { $0["number"] == .number(1) })
        XCTAssertEqual(row["marked"], .bool(true))
        guard case let .number(since)? = row["wait_since"] else {
            return XCTFail("no wait_since in the row: \(row)")
        }
        let wait = Int(since)
        XCTAssertEqual(wait, inTheFile)

        let stale = await Self.failureCode {
            try await running.daemon.handle(
                try Self.accept(project, stage: "requirements", since: wait + 1), context: Self.windowCaller)
        }
        let silent = await Self.notice(running)
        let accepted = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)

        XCTAssertEqual(stale, "tracker_stage_stale")
        XCTAssertNil(silent)
        XCTAssertEqual(accepted.type, "tracker")
        XCTAssertNil(accepted.payload["events"])
        let note = await Self.notice(running)
        let told = try XCTUnwrap(note)
        XCTAssertTrue(told.hasPrefix("[event 1-"), told)
        XCTAssertTrue(told.contains("Saqlume: the owner accepted stage \"Requirements\""), told)
        XCTAssertTrue(told.contains("go on to the next stage"), told)
        let file = try Self.taskFile(project)
        XCTAssertTrue(file.contains("\nstatus: working\n"), file)
        XCTAssertTrue(file.contains("stage requirements accepted by owner"), file)
        // The row says the acceptance, where there is one: the window shows a
        // task accepted on its last stage as waiting for its session (the
        // whole-branch review of the stages plan, I1).
        XCTAssertNil(row["accepted"])
        let after = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let rowAfter = try XCTUnwrap(try Self.items(after).first { $0["number"] == .number(1) })
        XCTAssertEqual(rowAfter["accepted"], .string("requirements"))
        await running.runtime.shutdown()
    }

    /// "Accept" on the last stage of a task a Codex thread holds, which no
    /// tracked session is but a row of the snapshot shows: the desk calls
    /// it live, as the lease and the window do, so the task stays on review
    /// for the thread to close, and `heard` names the thread on the row
    /// (the review of the stages branch 2026-12-02, M6). Taken for gone, it
    /// was closed under the thread's hands.
    func testAcceptOnTheLastStageCountsACodexThreadOnlyARowShows() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let folder = try XCTUnwrap(index.item(1)?.folder)
        let path = project + "/.tracker/" + folder + "/task.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.contains("status: open\n"), text)
        try text.replacingOccurrences(
            of: "status: open\n",
            with: "status: review\nsession: codex thread-row\nstage: acceptance\nentered: acceptance\nwait: 1\n"
        ).write(toFile: path, atomically: false, encoding: .utf8)
        await desk.rescan()
        let row = AgentSession(
            id: "codex-row", vendor: .codex, state: "working", cwdBasename: "p",
            startedAt: Date(timeIntervalSince1970: 1_777_000_000), pid: 4_545, threadId: "thread-row")
        await running.daemon.shared.set(snapshot: Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
                cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2),
            agents: [row], incidents: [], settings: Settings(sleepMode: .off, monitoringEnabled: true),
            trackerWorkflowMark: 0))

        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "acceptance", since: 1), context: Self.windowCaller)

        let task = TrackerFormat.parse(try String(contentsOfFile: path, encoding: .utf8))
        XCTAssertEqual(task.status, .review, "the thread closes it")
        XCTAssertEqual(task.accepted, "acceptance")
        XCTAssertEqual(task.heard, "codex thread-row")
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let item = try XCTUnwrap(try Self.items(listed).first { $0["number"] == .number(1) })
        XCTAssertEqual(item["heard"], .string("codex thread-row"))
        await running.runtime.shutdown()
    }

    /// The answer to the owner's change carries its events, for the window
    /// to print into the holder's console: each with its id, its item, the
    /// holder and the text.
    func testEventsComeBackInTheChangeAnswer() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .seconds(60))
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)

        let accepted = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let returned = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("requirements"),
                "text": .string("Ask the owner first."),
            ]),
            context: Self.windowCaller)

        let first = Self.events(accepted)
        XCTAssertEqual(first.count, 1)
        let id = try XCTUnwrap(first.first?["id"]?.text)
        XCTAssertTrue(id.hasPrefix("1-"), id)
        XCTAssertEqual(first.first?["number"], .number(1))
        XCTAssertEqual(first.first?["session"], .string(Self.holder))
        XCTAssertTrue(first.first?["text"]?.text?.hasPrefix("[event \(id)] Saqlume: the owner accepted") ?? false)
        let second = Self.events(returned)
        XCTAssertEqual(second.count, 1)
        XCTAssertNotEqual(second.first?["id"], first.first?["id"])
        XCTAssertTrue(second.first?["text"]?.text?.contains("with a comment") ?? false)
        // A change with no events says none.
        let commented = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("comment"), "number": .number(1), "text": .string("Hi.")]),
            context: Self.windowCaller)
        XCTAssertNil(commented.payload["events"])
        await running.runtime.shutdown()
    }

    /// An event the window did not say it printed is told by the helper
    /// once its patience is over: the session takes it on its next call.
    func testAnUnseenEventIsToldOnTheNextCall() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)

        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let early = await Self.notice(running)

        XCTAssertNil(early, "told before the window had its time")
        var told: String?
        let came = await DaemonFixture.poll {
            told = await Self.notice(running)
            return told != nil
        }
        XCTAssertTrue(came, "the unseen event was never told")
        XCTAssertTrue(told?.hasPrefix("[event 1-") ?? false, told ?? "")
        await running.runtime.shutdown()
    }

    /// An event the window has not said it printed waits under the id the
    /// holder had when the owner made the change. The holder goes on under
    /// another with `/clear`, and another process `/resume`s the old one:
    /// the event, told once the patience is over, goes to the holder's new
    /// id, not to the conversation that took the old one up (the first
    /// review of task 179).
    func testAnUnseenEventGoesOnWithItsHoldersClear() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(
            agentCwd: project, second: true, eventPatience: .seconds(600))
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        let accepted = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let id = try XCTUnwrap(Self.events(accepted).first?["id"]?.text)

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared),
            pid: 4_141)
        await running.daemon.runSamplingCycle()
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.claudeSession),
            pid: Self.secondAgent.identity.pid)
        await running.daemon.runSamplingCycle()
        for project in await running.daemon.trackerState.unseenEvents.keys {
            await running.daemon.tellUnseenTrackerEvents(project: project, ids: [id])
        }

        let theirs = await Self.notice(running)
        let ours = await Self.notice(running, session: cleared)
        XCTAssertNil(theirs, "told to the conversation resumed under the old id")
        XCTAssertTrue(ours?.hasPrefix("[event \(id)]") ?? false, ours ?? "")
        await running.runtime.shutdown()
    }

    /// An event the window is to print names its holder's process: the
    /// window prints it into that process's console, not into another row
    /// of the same conversation, and its word that it printed it says the
    /// holder heard it (task 179).
    func testAnEventForTheWindowNamesItsHoldersProcess() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .seconds(600))
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        let accepted = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)

        let event = try XCTUnwrap(Self.events(accepted).first)
        XCTAssertEqual(event["process"], LiveHelperDaemon.processObject(Self.agent.identity))
        let id = try XCTUnwrap(event["id"]?.text)
        _ = try await running.daemon.handle(try Self.seenWord(project, [id]), context: Self.windowCaller)
        let unseen = await running.daemon.trackerState.unseenEvents
        XCTAssertTrue(unseen.isEmpty, "\(unseen)")
        await running.runtime.shutdown()
    }

    /// Task 179: `/clear` in the holder's process and `/resume` of its old
    /// conversation in another, as the registry sees them before the cycle
    /// has renamed anything. The resumed conversation's take is its own at
    /// once, under the old id, and the cycle's rename takes only what the
    /// first process holds: before, the call waited for the cycle, and
    /// before that it went to the first process.
    func testATakeOfAConversationResumedElsewhereMidCycleIsItsOwn() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["epic": .number(1)])
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        let registry = await running.daemon.sessionRegistry
        let (sessions, shape) = registry.sessionsAndShape()
        let midCycle = sessions.map { session in
            let id = session.rootIdentity == Self.secondAgent.identity ? Self.claudeSession
                : session.agentSessionID == Self.claudeSession ? cleared : session.agentSessionID
            return TrackedAgentSession(
                id: session.id, agentSessionID: id, vendor: session.vendor, rootIdentity: session.rootIdentity,
                state: session.state, stateSource: session.stateSource, cwdBasename: session.cwdBasename,
                lastSeenAt: session.lastSeenAt)
        }
        registry.replace(with: midCycle, shape: shape, goingOn: [Self.claudeSession: cleared])

        _ = try await Self.ask(running, .takeTask, ["task": .number(4)], as: Self.secondCaller)
        let resumed = try await desk.held(of: 4)
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.claudeSession),
            pid: Self.secondAgent.identity.pid)
        await running.daemon.runSamplingCycle()

        let theirs = TrackerHeld(id: "claude \(Self.claudeSession)", process: Self.secondAgent.identity)
        XCTAssertEqual(resumed, theirs)
        let task = try await desk.held(of: 4)
        let epic = try await desk.held(of: 1)
        XCTAssertEqual(task, theirs)
        XCTAssertEqual(epic?.id, "claude \(cleared)")
        XCTAssertEqual(epic?.process?.pid, 4_141)
        await running.runtime.shutdown()
    }

    /// An event the window printed and said so of is not told again; only
    /// the owner's window says so.
    func testASeenEventIsNotToldAgain() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        let accepted = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let id = try XCTUnwrap(Self.events(accepted).first?["id"]?.text)

        let foreign = await Self.failureCode {
            try await running.daemon.handle(try Self.seenWord(project, [id]), context: Self.sessionCaller)
        }
        let seen = try await running.daemon.handle(try Self.seenWord(project, [id]), context: Self.windowCaller)
        try await Task.sleep(for: .milliseconds(900))

        XCTAssertEqual(foreign, "owner_only")
        XCTAssertEqual(seen.type, "tracker_events_seen")
        let left = await Self.notice(running)
        XCTAssertNil(left, left ?? "")
        await running.runtime.shutdown()
    }

    // Tasks 178 and 180: the note of the owner's words the window types
    // into the holder's console is held like an event, until the window says
    // the text went with Enter or did not (tool/delivery_model, `held`).

    private static let refundsNote =
        "Saqlume: the owner commented on task 2 \"Refunds\". Read it with describe_tracker, task 2."

    /// Task 2 of epic 1 held by the session `claude`, and the owner's
    /// comment on it the window types into that session's console; the
    /// helper's answer.
    private static func typedComment(_ project: String, _ running: RunningDaemon) async throws -> HelperRouteResponse {
        let desk = try await epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(number: 2, by: leadAgent, status: .working, slug: nil, expecting: nil))
        return try await owner(project, running, [
            "kind": .string("comment"), "number": .number(2), "text": .string("Refunds first."),
        ], typing: holder)
    }

    private static func missedWord(_ project: String, _ ids: [String]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerEventsMissed,
            payload: ["project": .string(project), "ids": .array(ids.map(JSONValue.string))])
    }

    /// The word of a typed comment, its id and session, as the answer
    /// carries it.
    private static func word(_ answer: HelperRouteResponse) throws -> (id: String, session: String) {
        guard case let .object(word)? = answer.payload["word"] else {
            return try XCTUnwrap(nil, "no word in \(answer.payload)")
        }
        return (try XCTUnwrap(word["id"]?.text), try XCTUnwrap(word["session"]?.text))
    }

    /// The window types the owner's comment into the holder's console and
    /// says nothing after: the holder hears it as a note once the patience
    /// is over, and not before.
    func testATypedWordTheWindowSaysNothingOfIsToldAfterThePatience() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }

        let answer = try await Self.typedComment(project, running)
        let word = try Self.word(answer)
        let early = await Self.notice(running)

        XCTAssertEqual(word.session, Self.holder)
        XCTAssertTrue(word.id.hasPrefix("0-"), word.id)
        XCTAssertNil(answer.payload["recipient"])
        XCTAssertNil(early, "told before the window had its time")
        var told: String?
        let came = await DaemonFixture.poll {
            told = await Self.notice(running)
            return told != nil
        }
        XCTAssertTrue(came, "the held word was never told")
        XCTAssertEqual(told, Self.refundsNote)
        await running.runtime.shutdown()
    }

    /// The window says the typed comment went with Enter: the holder is
    /// left no note of it.
    func testATypedWordTheWindowSawGoIsNotNoted() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }

        let word = try Self.word(try await Self.typedComment(project, running))
        _ = try await running.daemon.handle(try Self.seenWord(project, [word.id]), context: Self.windowCaller)
        try await Task.sleep(for: .milliseconds(900))

        let left = await Self.notice(running)
        XCTAssertNil(left, left ?? "")
        await running.runtime.shutdown()
    }

    /// The window says the typed comment did not go: the holder hears it as
    /// a note at once, long before the patience is over, and once. Only the
    /// owner's window says so.
    func testATypedWordTheWindowMissedIsNotedAtOnce() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .seconds(60))
        defer { fixture.remove() }

        let word = try Self.word(try await Self.typedComment(project, running))
        let foreign = await Self.failureCode {
            try await running.daemon.handle(try Self.missedWord(project, [word.id]), context: Self.sessionCaller)
        }
        let early = await Self.notice(running)
        let missed = try await running.daemon.handle(
            try Self.missedWord(project, [word.id]), context: Self.windowCaller)
        let told = await Self.notice(running)
        // Said twice, or seen after: nothing more.
        _ = try await running.daemon.handle(try Self.missedWord(project, [word.id]), context: Self.windowCaller)
        _ = try await running.daemon.handle(try Self.seenWord(project, [word.id]), context: Self.windowCaller)
        let again = await Self.notice(running)

        XCTAssertEqual(foreign, "owner_only")
        XCTAssertNil(early, early ?? "")
        XCTAssertEqual(missed.type, "tracker_events_missed")
        XCTAssertEqual(told, Self.refundsNote)
        XCTAssertNil(again, again ?? "")
        await running.runtime.shutdown()
    }

    private static func waitWord(_ project: String, _ ids: [String]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerEventsWait,
            payload: ["project": .string(project), "ids": .array(ids.map(JSONValue.string))])
    }

    /// Task 411: the window keeps the typed comment waiting for a console
    /// that asks the owner something where its prompt was, and says so
    /// before each patience ends. The holder is left no note while it
    /// does; once the window asks no more, the note comes after the last
    /// patience, once. Only the owner's window asks.
    func testAWordTheWindowKeepsWaitingIsToldOnlyOnceItStopsAsking() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(400))
        defer { fixture.remove() }

        let word = try Self.word(try await Self.typedComment(project, running))
        let foreign = await Self.failureCode {
            try await running.daemon.handle(try Self.waitWord(project, [word.id]), context: Self.sessionCaller)
        }
        var answers: [String] = []
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(200))
            let answer = try await running.daemon.handle(
                try Self.waitWord(project, [word.id, "9-1"]), context: Self.windowCaller)
            answers.append(answer.type)
        }
        let kept = await Self.notice(running)
        var told: String?
        let came = await DaemonFixture.poll {
            told = await Self.notice(running)
            return told != nil
        }
        try await Task.sleep(for: .milliseconds(900))
        let again = await Self.notice(running)

        XCTAssertEqual(foreign, "owner_only")
        XCTAssertEqual(Set(answers), ["tracker_events_wait"])
        XCTAssertNil(kept, "told while the window kept it waiting: \(kept ?? "")")
        XCTAssertTrue(came, "the word the window stopped keeping was never told")
        XCTAssertEqual(told, Self.refundsNote)
        XCTAssertNil(again, again ?? "")
        await running.runtime.shutdown()
    }

    /// Task 411, codex review round 1, finding 3: a word whose patience
    /// ended without the window's wait, the Mac asleep, is told as a note,
    /// and the window's late wait hears it gone: it types it nowhere. One
    /// still held is not.
    func testAWaitForAWordToldAlreadyAnswersItGone() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }

        let word = try Self.word(try await Self.typedComment(project, running))
        let held = try await running.daemon.handle(
            try Self.waitWord(project, [word.id, "9-1"]), context: Self.windowCaller)
        var told: String?
        let came = await DaemonFixture.poll {
            told = await Self.notice(running)
            return told != nil
        }
        let late = try await running.daemon.handle(
            try Self.waitWord(project, [word.id]), context: Self.windowCaller)

        XCTAssertEqual(held.payload["gone"], .array([.string("9-1")]))
        XCTAssertTrue(came, "the word was never told")
        XCTAssertEqual(told, Self.refundsNote)
        XCTAssertEqual(late.payload["gone"], .array([.string(word.id)]))
        await running.runtime.shutdown()
    }

    /// Task 411: the window kept the word waiting and then saw it go: no
    /// note after the wait it asked for either.
    func testAWordKeptWaitingAndThenSeenIsNotNoted() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }

        let word = try Self.word(try await Self.typedComment(project, running))
        try await Task.sleep(for: .milliseconds(200))
        _ = try await running.daemon.handle(try Self.waitWord(project, [word.id]), context: Self.windowCaller)
        try await Task.sleep(for: .milliseconds(200))
        _ = try await running.daemon.handle(try Self.seenWord(project, [word.id]), context: Self.windowCaller)
        try await Task.sleep(for: .milliseconds(900))

        let left = await Self.notice(running)
        XCTAssertNil(left, left ?? "")
        await running.runtime.shutdown()
    }

    /// The window's word that it keeps events or words waiting reads its
    /// fixture line, and nothing else.
    func testTheEventsWaitFixtureReads() throws {
        let lines = try Self.fixtureLines("tracker_events_wait")
        XCTAssertEqual(lines.count, 1)
        let request = try ProtocolCodec.decodeRequest(Data(lines[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .trackerEventsWait, payload: request.payload),
            .trackerEventsWait(project: "/Users/owner/dev/app", ids: ["0-1765100000001", "3-1"]))
        let app = JSONValue.string("/Users/owner/dev/app")
        for bad: [String: JSONValue] in [
            ["project": app],
            ["project": app, "ids": .array([.string("0")])],
            ["project": app, "ids": .array([]), "more": .bool(true)],
            ["ids": .array([.string("0-1")])],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerEventsWait, payload: bad), "\(bad)")
        }
    }

    /// The box does not take the note when the patience is over: the helper
    /// holds it still and tells it once the box takes notes again (the
    /// first review of tasks 178 and 180).
    func testAHeldWordTheBoxDidNotTakeIsToldLater() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }
        let noticeBox = await running.daemon.trackerNoticeBox
        let box = try XCTUnwrap(noticeBox).directory.path
        try FileManager.default.createDirectory(atPath: box, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(box, 0o555), 0)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box) }

        _ = try Self.word(try await Self.typedComment(project, running))
        try await Task.sleep(for: .milliseconds(700))
        let refused = await Self.notice(running)
        XCTAssertEqual(chmod(box, 0o755), 0)
        var told: String?
        let came = await DaemonFixture.poll {
            told = await Self.notice(running)
            return told != nil
        }

        XCTAssertNil(refused, refused ?? "")
        XCTAssertTrue(came, "the note the box refused was never told")
        XCTAssertEqual(told, Self.refundsNote)
        await running.runtime.shutdown()
    }

    /// With no patience the helper holds no word: the answer carries none,
    /// and the window types alone, as before.
    func testNoPatienceHoldsNoWord() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        let answer = try await Self.typedComment(project, running)
        let note = await Self.notice(running)

        XCTAssertNil(answer.payload["word"])
        XCTAssertNil(note, note ?? "")
        await running.runtime.shutdown()
    }

    /// The window's word that it did not get events or words to their
    /// holders reads its fixture line, and nothing else.
    func testTheEventsMissedFixtureReads() throws {
        let lines = try Self.fixtureLines("tracker_events_missed")
        XCTAssertEqual(lines.count, 1)
        let request = try ProtocolCodec.decodeRequest(Data(lines[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .trackerEventsMissed, payload: request.payload),
            .trackerEventsMissed(project: "/Users/owner/dev/app", ids: ["0-1765100000001", "3-1"]))
        let app = JSONValue.string("/Users/owner/dev/app")
        for bad: [String: JSONValue] in [
            ["project": app],
            ["project": app, "ids": .array([.string("0")])],
            ["project": app, "ids": .array([.string("0-x")])],
            ["project": app, "ids": .array([]), "more": .bool(true)],
            ["ids": .array([.string("0-1")])],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerEventsMissed, payload: bad), "\(bad)")
        }
    }

    /// The owner sets a task waiting at a gate to work on its own: the
    /// holder hears once, the event and not the old note besides.
    func testModeToAutoAtAGateTellsToGoOn() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, eventPatience: .milliseconds(300))
        defer { fixture.remove() }
        _ = try await Self.waitingAtTheFirstGate(project, running)

        let auto = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("set_mode"), "number": .number(1), "mode": .string("auto"),
                "delivered": .bool(false),
            ]),
            context: Self.windowCaller)

        XCTAssertEqual(Self.events(auto).map { $0["session"] }, [.string(Self.holder)])
        // The window says nothing of it: the helper tells it once its
        // patience is over.
        var note: String?
        let came = await DaemonFixture.poll {
            note = await Self.notice(running)
            return note != nil
        }
        XCTAssertTrue(came, "the event was never told")
        let told = try XCTUnwrap(note)
        XCTAssertEqual(told.components(separatedBy: "Saqlume:").count - 1, 1, told)
        XCTAssertTrue(told.hasPrefix("[event 1-"), told)
        XCTAssertTrue(told.contains("go on to the next stage"), told)
        let file = try Self.taskFile(project)
        XCTAssertTrue(file.contains("gate requirements passed: mode auto"), file)
        await running.runtime.shutdown()
    }

    /// The window's word that it printed events reads its fixture line, and
    /// nothing else.
    func testTheEventsSeenFixtureReads() throws {
        let lines = try Self.fixtureLines("tracker_events_seen")
        XCTAssertEqual(lines.count, 1)
        let request = try ProtocolCodec.decodeRequest(Data(lines[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .trackerEventsSeen, payload: request.payload),
            .trackerEventsSeen(project: "/Users/owner/dev/app", ids: ["14-3", "3-1"]))
        let app = JSONValue.string("/Users/owner/dev/app")
        for bad: [String: JSONValue] in [
            ["project": app],
            ["project": app, "ids": .array([.string("14")])],
            ["project": app, "ids": .array([.string("14-x")])],
            ["project": app, "ids": .array([.number(14)])],
            ["project": app, "ids": .string("14-3")],
            ["project": app, "ids": .array([]), "more": .bool(true)],
            ["ids": .array([.string("14-3")])],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerEventsSeen, payload: bad), "\(bad)")
        }
    }
}

// Task 9 of the stages plan: the workflow files from the window, the
// Settings card's and the tracker's ⋯ (`tracker_workflow`;
// `docs/records/2026-11-30-tracker-stages-design.md`, «Файл порядка работы»,
// «Окно», «Helper и инструменты»).
extension TrackerRouteTests {
    private static func workflow(
        _ running: RunningDaemon, _ payload: [String: JSONValue], as caller: RequestContext = windowCaller
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerWorkflow, payload: payload), context: caller)
    }

    /// The owner's own workflow file, in the helper's folder.
    private static func userWorkflow(_ fixture: DaemonFixture) -> String {
        fixture.root.appendingPathComponent("workflow.md").path
    }

    private static func standardCopy(_ fixture: DaemonFixture) -> String {
        fixture.root.appendingPathComponent("workflow-standard.md").path
    }

    /// The files of a `tracker_workflow` answer, by origin.
    private static func workflowFiles(_ answer: HelperRouteResponse) -> [String: [String: JSONValue]] {
        guard case let .array(files)? = answer.payload["files"] else { return [:] }
        var found: [String: [String: JSONValue]] = [:]
        for file in files {
            // A file of types has its name (task 424): not a workflow file.
            guard case let .object(fields) = file, let origin = fields["origin"]?.text, fields["name"] == nil
            else { continue }
            found[origin] = fields
        }
        return found
    }

    private static func workflowOrigins(_ answer: HelperRouteResponse) -> [String] {
        guard case let .array(files)? = answer.payload["files"] else { return [] }
        return files.compactMap { file in
            guard case let .object(fields) = file, fields["name"] == nil else { return nil }
            return fields["origin"]?.text
        }
    }

    private static func read(_ path: String) -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }

    private static func projectWorkflow(_ project: String) -> String {
        project + "/.tracker/workflow.md"
    }

    /// Without a project the answer names the owner's file and the
    /// standard: which applies, each file's version and why one is passed
    /// over, and whether the standard is newer than the copy that applies.
    func testDescribeWithoutAProjectNamesTheUsersFileAndTheStandard() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        let plain = try await Self.workflow(running, ["action": .string("describe")])
        XCTAssertEqual(plain.type, "tracker_workflow")
        XCTAssertEqual(plain.payload["origin"], .string("standard"))
        XCTAssertEqual(plain.payload["standard_is_newer"], .bool(false))
        XCTAssertNil(plain.payload["path"])
        XCTAssertEqual(Self.workflowOrigins(plain), ["user", "standard"])
        XCTAssertEqual(Self.workflowFiles(plain)["user"], [
            "origin": .string("user"), "path": .string(Self.userWorkflow(fixture)), "exists": .bool(false),
            "version": .null, "problem": .null, "warnings": .array([]), "extends": .bool(false),
        ])
        XCTAssertEqual(Self.workflowFiles(plain)["standard"], [
            "origin": .string("standard"), "path": .string(Self.standardCopy(fixture)), "exists": .bool(true),
            "version": .number(Double(TrackerWorkflowStandard.version)), "problem": .null,
            "warnings": .array([]), "extends": .bool(false),
        ])
        // Nothing is written by a look.
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.standardCopy(fixture)))

        // The owner's own, with no version: it applies, and the standard is
        // newer than it.
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        let own = try await Self.workflow(running, ["action": .string("describe")])
        XCTAssertEqual(own.payload["origin"], .string("user"))
        XCTAssertEqual(own.payload["standard_is_newer"], .bool(true))
        XCTAssertEqual(Self.workflowFiles(own)["user"]?["exists"], .bool(true))
        XCTAssertEqual(Self.workflowFiles(own)["user"]?["version"], .null)

        // Broken: passed over, with its line.
        try "Nothing here.\n".write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        let broken = try await Self.workflow(running, ["action": .string("describe")])
        XCTAssertEqual(broken.payload["origin"], .string("standard"))
        XCTAssertEqual(broken.payload["standard_is_newer"], .bool(false))
        XCTAssertEqual(
            Self.workflowFiles(broken)["user"]?["problem"],
            .object(["line": .number(1), "message": .string("The file has no task cycle.")]))
        await running.runtime.shutdown()
    }

    /// With a project its file comes first, as the search goes.
    func testDescribeWithAProjectNamesItsFileFirst() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try Self.writeWorkflow(Self.skippingWorkflow, into: project)
        try FileManager.default.createDirectory(atPath: project + "/src", withIntermediateDirectories: true)

        let answer = try await Self.workflow(
            running, ["action": .string("describe"), "project": .string(project + "/src")])

        XCTAssertEqual(Self.workflowOrigins(answer), ["project", "user", "standard"])
        XCTAssertEqual(answer.payload["origin"], .string("project"))
        XCTAssertEqual(Self.workflowFiles(answer)["project"]?["path"], .string(Self.projectWorkflow(project)))
        await running.runtime.shutdown()
    }

    /// The files of types come after the workflow file of their level, as
    /// the workflow files do, each named in its folder, with what the build
    /// says of it (task 424): a sign not of the set, an icon with no
    /// transparency. Else the owner never learns why a type wears the
    /// circle.
    func testDescribeNamesTheFilesOfTypesWithTheirWarnings() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try Self.writeWorkflow(TrackerTypedProject.list("feature post idea"), into: project)
        let types = project + "/.tracker/types"
        try FileManager.default.createDirectory(atPath: types, withIntermediateDirectories: true)
        try "# Post {sign: nosuch}\n\n## Out {id: out, gate}\nPublish it.\n"
            .write(toFile: types + "/post.md", atomically: true, encoding: .utf8)
        try "# Idea {sign: idea.png}\n\n## Done {id: done, gate}\nDone.\n"
            .write(toFile: types + "/idea.md", atomically: true, encoding: .utf8)
        try TrackerTypedProject.png(colourType: 2).write(to: URL(fileURLWithPath: types + "/idea.png"))

        let answer = try await Self.workflow(
            running, ["action": .string("describe"), "project": .string(project)])

        guard case let .array(files)? = answer.payload["files"] else { return XCTFail("no files") }
        let entries = files.compactMap { file -> [String: JSONValue]? in
            guard case let .object(fields) = file else { return nil }
            return fields
        }
        XCTAssertEqual(
            entries.map { $0["name"]?.text ?? $0["origin"]?.text ?? "" },
            ["project", "types/idea.md", "types/post.md", "user", "standard"])
        guard entries.count == 5 else { return XCTFail("files: \(entries.count)") }
        func warning(_ message: String) -> JSONValue {
            .object(["line": .number(1), "message": .string(message)])
        }
        XCTAssertEqual(entries[1], [
            "origin": .string("project"), "path": .string(types + "/idea.md"), "name": .string("types/idea.md"),
            "exists": .bool(true), "version": .null, "problem": .null, "extends": .bool(false),
            "warnings": .array([
                warning(
                    "The icon \"idea.png\" has no transparency and would be drawn as a solid square; "
                        + "the default sign is drawn.")
            ]),
        ])
        XCTAssertEqual(entries[2], [
            "origin": .string("project"), "path": .string(types + "/post.md"), "name": .string("types/post.md"),
            "exists": .bool(true), "version": .null, "problem": .null, "extends": .bool(false),
            "warnings": .array([warning("\"nosuch\" is not a sign of the set; the default sign is drawn.")]),
        ])
        // The workflow files keep no name: the window tells them by origin.
        XCTAssertNil(entries[0]["name"])
        XCTAssertNil(entries[3]["name"])
        await running.runtime.shutdown()
    }

    /// «Посмотреть» writes the standard in the app's language beside the
    /// owner's file, over whatever is there, and answers where.
    func testShowStandardWritesTheStandardInTheAppsLanguage() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, languages: ["ru-RU"])
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.root, withIntermediateDirectories: true)
        try "old".write(toFile: Self.standardCopy(fixture), atomically: true, encoding: .utf8)

        let shown = try await Self.workflow(running, ["action": .string("show_standard")])

        XCTAssertEqual(shown.payload["path"], .string(Self.standardCopy(fixture)))
        XCTAssertEqual(Self.read(Self.standardCopy(fixture)), TrackerWorkflowStandard.copyText(.ru))
        // A look changes nothing that applies.
        XCTAssertEqual(shown.payload["origin"], .string("standard"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.userWorkflow(fixture)))
        await running.runtime.shutdown()
    }

    /// «Изменить» makes the owner's file an addition over the standard when
    /// there is none, and never writes over one.
    func testEditUserWritesAnAdditionOnceAndNeverOverwrites() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        let made = try await Self.workflow(running, ["action": .string("edit_user")])
        XCTAssertEqual(made.payload["path"], .string(Self.userWorkflow(fixture)))
        let written = try XCTUnwrap(Self.read(Self.userWorkflow(fixture)))
        XCTAssertEqual(
            written,
            TrackerWorkflowMarkdown.overlayTemplate(
                over: TrackerWorkflowChoice.standard(.en).workflow, forProject: false, language: .en))
        XCTAssertTrue(written.hasPrefix(TrackerWorkflowDocument.extendsMark))
        XCTAssertEqual(made.payload["origin"], .string("user"))
        XCTAssertEqual(made.payload["base"], .string("standard"))
        XCTAssertEqual(made.payload["outdated"], .null)
        XCTAssertEqual(made.payload["standard_is_newer"], .bool(false))
        XCTAssertEqual(Self.workflowFiles(made)["user"]?["extends"], .bool(true))

        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        let again = try await Self.workflow(running, ["action": .string("edit_user")])
        XCTAssertEqual(again.payload["path"], .string(Self.userWorkflow(fixture)))
        XCTAssertEqual(Self.read(Self.userWorkflow(fixture)), Self.skippingWorkflow)
        XCTAssertEqual(Self.workflowFiles(again)["user"]?["extends"], .bool(false))
        await running.runtime.shutdown()
    }

    /// «Сделать полную копию» writes the full standard, once: one file with
    /// the feature's stages under its task heading, the feature's file of
    /// the owner's level, which gives the types the standard's cycles
    /// (task 424).
    func testCopyUserWritesTheFullStandardOnce() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        let made = try await Self.workflow(running, ["action": .string("copy_user")])
        XCTAssertEqual(made.payload["path"], .string(Self.userWorkflow(fixture)))
        XCTAssertEqual(Self.read(Self.userWorkflow(fixture)), TrackerWorkflowStandard.copyText(.en))
        XCTAssertEqual(made.payload["origin"], .string("user"))
        XCTAssertEqual(made.payload["base"], .null)
        let copy = try TrackerWorkflow.parse(try XCTUnwrap(Self.read(Self.userWorkflow(fixture)))).get()
        XCTAssertEqual(copy.offered, TrackerTypeKey.standard)
        let standard = TrackerWorkflowChoice.standard(.en)
        XCTAssertEqual(copy.cycles[.task]?.unlined, standard.workflow.cycles[.task]?.unlined)
        let chosen = TrackerWorkflowSource(userFile: URL(fileURLWithPath: Self.userWorkflow(fixture)))
            .choose(project: nil, language: .en)
        XCTAssertEqual(chosen.type(.feature)?.origin, .user)
        for type in TrackerTypeKey.standard {
            XCTAssertEqual(chosen.type(type)?.cycle?.unlined, standard.type(type)?.cycle?.unlined, "\(type)")
        }

        let again = await Self.failureCode {
            try await Self.workflow(running, ["action": .string("copy_user")])
        }
        XCTAssertEqual(again, "tracker_exists")
        XCTAssertEqual(Self.read(Self.userWorkflow(fixture)), TrackerWorkflowStandard.copyText(.en))
        await running.runtime.shutdown()
    }

    /// An addition for the project lies over the owner's workflow, and is
    /// committed as one.
    func testExtendProjectWritesAnAdditionOverTheOwnersWorkflow() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        let owners = try TrackerWorkflow.parse(Self.skippingWorkflow).get()

        let made = try await Self.workflow(
            running, ["action": .string("extend_project"), "project": .string(project)])
        XCTAssertEqual(made.payload["path"], .string(Self.projectWorkflow(project)))
        XCTAssertEqual(
            Self.read(Self.projectWorkflow(project)),
            TrackerWorkflowMarkdown.overlayTemplate(over: owners, forProject: true, language: .en))
        XCTAssertEqual(made.payload["origin"], .string("project"))
        XCTAssertEqual(made.payload["base"], .string("user"))
        XCTAssertEqual(Self.workflowFiles(made)["project"]?["extends"], .bool(true))
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker").first, "Extend the workflow in the project")

        let twice = await Self.failureCode {
            try await Self.workflow(
                running, ["action": .string("extend_project"), "project": .string(project)])
        }
        XCTAssertEqual(twice, "tracker_exists")
        await running.runtime.shutdown()
    }

    /// A copy for the project of an owner's addition is the workflow as it
    /// applies, not the addition: the project's file lies over nothing, and
    /// the owner's paragraph is in it once.
    func testCopyToProjectOfAnAdditionWritesTheWorkflowAsItApplies() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let paragraph = "Check the release notes too."
        try "\(TrackerWorkflowDocument.extendsMark)\n# Task\n\n## Review {id: review}\n\(paragraph)\n"
            .write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)

        let copied = try await Self.workflow(
            running, ["action": .string("copy_to_project"), "project": .string(project)])
        let text = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertFalse(text.contains(TrackerWorkflowDocument.extendsMark))
        XCTAssertEqual(text.components(separatedBy: paragraph).count - 1, 1)
        XCTAssertEqual(copied.payload["origin"], .string("project"))
        XCTAssertEqual(copied.payload["base"], .null)
        XCTAssertEqual(Self.workflowFiles(copied)["project"]?["extends"], .bool(false))
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker").first, "Copy the workflow into the project")
        await running.runtime.shutdown()
    }

    /// A copy for the project of the owner's file is its bytes, a byte order
    /// mark and CRLF ends included.
    func testCopyToProjectKeepsTheUsersByteOrderMark() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let owners = Data(("\u{FEFF}" + Self.skippingWorkflow.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
        try owners.write(to: URL(fileURLWithPath: Self.userWorkflow(fixture)))

        let copied = try await Self.workflow(
            running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(copied.payload["origin"], .string("project"))
        XCTAssertEqual(FileManager.default.contents(atPath: Self.projectWorkflow(project)), owners)
        await running.runtime.shutdown()
    }

    /// «Показать, что действует» writes the composed order beside the owner's
    /// file, with or without a project: a project's to a file of its own
    /// (task 77).
    func testShowEffectiveWritesTheWorkflowThatApplies() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let effective = fixture.root.appendingPathComponent("workflow-effective.md").path
        let paragraph = "Check the release notes too."
        try "\(TrackerWorkflowDocument.extendsMark)\n# Task\n\n## Review {id: review}\n\(paragraph)\n"
            .write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)

        let plain = try await Self.workflow(running, ["action": .string("show_effective")])
        XCTAssertEqual(plain.payload["path"], .string(effective))
        XCTAssertTrue(try XCTUnwrap(Self.read(effective)).contains(paragraph))
        XCTAssertEqual(plain.payload["base"], .string("standard"))

        let own = fixture.root.appendingPathComponent(
            "workflow-effective-\(URL(fileURLWithPath: project).lastPathComponent).md"
        ).path
        let within = try await Self.workflow(
            running, ["action": .string("show_effective"), "project": .string(project)])
        XCTAssertEqual(within.payload["path"], .string(own))
        XCTAssertTrue(try XCTUnwrap(Self.read(own)).contains(paragraph))
        XCTAssertTrue(try XCTUnwrap(Self.read(own)).contains(project))
        XCTAssertEqual(Self.workflowOrigins(within), ["project", "user", "standard"])
        await running.runtime.shutdown()
    }

    /// «Вернуть стандартный» deletes the owner's file; none is no fault.
    func testResetUserRemovesTheUsersFile() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)

        let reset = try await Self.workflow(running, ["action": .string("reset_user")])
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.userWorkflow(fixture)))
        XCTAssertEqual(reset.payload["origin"], .string("standard"))

        let again = try await Self.workflow(running, ["action": .string("reset_user")])
        XCTAssertEqual(again.payload["origin"], .string("standard"))
        await running.runtime.shutdown()
    }

    /// «Сделать копию для проекта» writes what applies now into
    /// `.tracker/workflow.md` by a commit of the tracker, never over a file
    /// there; «Вернуться к общему» deletes it by a commit. Saqlume's own
    /// write is never committed as an edit from outside (coupling after the
    /// archive, ruling 16).
    func testCopyToProjectAndBackGoThroughTheTrackersHistory() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        let tracker = project + "/.tracker"

        let copied = try await Self.workflow(
            running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(copied.payload["path"], .string(Self.projectWorkflow(project)))
        XCTAssertEqual(copied.payload["origin"], .string("project"))
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), Self.skippingWorkflow)
        XCTAssertEqual(Self.subjects(git: git, in: tracker).first, "Copy the workflow into the project")
        // The desk reads the folder again: its own write is no edit from
        // outside.
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        await desk.rescan()
        XCTAssertFalse(Self.subjects(git: git, in: tracker).contains("Changed outside saqlume"))
        let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        guard case let .object(reference)? = listed.payload["workflow"] else {
            return XCTFail("no workflow: \(listed.payload)")
        }
        XCTAssertEqual(reference["origin"], .string("project"))

        // A second copy finds the file there and leaves it.
        try ("Edited.\n" + Self.skippingWorkflow)
            .write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        await desk.rescan()
        let count = Self.subjects(git: git, in: tracker).count
        let twice = await Self.failureCode {
            try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        }
        XCTAssertEqual(twice, "tracker_exists")
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), "Edited.\n" + Self.skippingWorkflow)
        XCTAssertEqual(Self.subjects(git: git, in: tracker).count, count)

        let forgotten = try await Self.workflow(
            running, ["action": .string("forget_project"), "project": .string(project)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.projectWorkflow(project)))
        XCTAssertEqual(forgotten.payload["origin"], .string("user"))
        XCTAssertEqual(Self.subjects(git: git, in: tracker).first, "Forget the project's workflow")
        await desk.rescan()
        XCTAssertEqual(
            Self.subjects(git: git, in: tracker).filter { $0 == "Changed outside saqlume" }.count, 1,
            "only the owner's edit by hand is an edit from outside")

        // With no file of the owner's, the copy is the standard in the app's
        // language.
        _ = try await Self.workflow(running, ["action": .string("reset_user")])
        _ = try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), TrackerWorkflowStandard.copyText(.en))
        await running.runtime.shutdown()
    }

    /// A copy into the project carries the order that applies: with the
    /// feature in the owner's `types/feature.md`, its task heading names the
    /// list and no stages, which would stand above that file, with no
    /// `workflow.md` of the owner's and with a full one whose task stages
    /// that file passes over. Every type goes as it went (review of task
    /// 424, round 1, finding 2).
    func testACopyIntoTheProjectKeepsTheOwnersFeatureFile() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let types = fixture.root.appendingPathComponent("types")
        try FileManager.default.createDirectory(at: types, withIntermediateDirectories: true)
        try "# Own feature\n## Out {id: out, gate}\nShip it.\n".write(
            to: types.appendingPathComponent("feature.md"), atomically: true, encoding: .utf8)
        let source = TrackerWorkflowSource(userFile: URL(fileURLWithPath: Self.userWorkflow(fixture)))
        for user in [nil, TrackerWorkflowStandard.copyText(.en)] {
            if let user {
                try user.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
            }
            let label = "owner's workflow.md: \(user != nil)"
            let before = source.choose(project: URL(fileURLWithPath: project), language: .en)
            XCTAssertEqual(before.type(.feature)?.cycle?.stages.map(\.id), ["out"], label)

            _ = try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
            let copy = try XCTUnwrap(Self.read(Self.projectWorkflow(project)), label)
            let parsed = try TrackerWorkflow.parse(copy).get()
            XCTAssertNil(parsed.cycles[.task], "\(label): \(copy)")
            XCTAssertEqual(parsed.offered, TrackerTypeKey.standard, label)
            let after = source.choose(project: URL(fileURLWithPath: project), language: .en)
            XCTAssertEqual(after.origin, .project, label)
            for type in before.types {
                XCTAssertEqual(after.type(type.key)?.cycle?.unlined, type.cycle?.unlined, "\(label), \(type.key)")
            }
            XCTAssertEqual(after.type(.feature)?.name, "Own feature", label)
            _ = try await Self.workflow(running, ["action": .string("forget_project"), "project": .string(project)])
        }
        await running.runtime.shutdown()
    }

    /// Task 169's review, round 2: the owner's addition composed over its
    /// base may be longer than one file may be. Such a copy would not read
    /// in the project, so it is refused and nothing is written.
    func testACopyOfAComposedOrderTooLongForAFileIsRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let filler = String(repeating: "a", count: 60_000)
        let addition = TrackerWorkflowDocument.extendsMark + "\n" + filler + "\n"
        XCTAssertNoThrow(try TrackerWorkflowOverlay.parse(addition).get())
        try addition.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)

        let code = await Self.failureCode {
            try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        }
        XCTAssertEqual(code, "tracker_write_failed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.projectWorkflow(project)))
        await running.runtime.shutdown()
    }

    /// A project without a tracker has nowhere to keep a copy: refused, and
    /// no `.tracker` is made.
    func testCopyToProjectWithoutATrackerIsRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }

        for payload: [String: JSONValue] in [
            ["action": .string("copy_to_project"), "project": .string(project)],
            ["action": .string("forget_project"), "project": .string(project)],
            ["action": .string("replace_with_standard"), "scope": .string("project"), "project": .string(project)],
        ] {
            let code = await Self.failureCode { try await Self.workflow(running, payload) }
            XCTAssertEqual(code, "tracker_missing", "\(payload)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker"))
        await running.runtime.shutdown()
    }

    /// «Заменить на стандартный» writes the standard over the owner's file
    /// and over the project's, the latter by a commit of the tracker.
    func testReplaceWithStandardRewritesTheUsersAndTheProjectsFile() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, languages: ["ru-RU"])
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        _ = try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        // The owner's file keeps its mode when written over, as the desk's
        // files do.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: Self.userWorkflow(fixture))

        // From the ⋯ dialog: the project names what the answer describes,
        // and only the owner's file is written (fix round 1).
        let user = try await Self.workflow(running, [
            "action": .string("replace_with_standard"), "scope": .string("user"),
            "project": .string(project),
        ])
        XCTAssertEqual(user.payload["path"], .string(Self.userWorkflow(fixture)))
        XCTAssertEqual(user.payload["origin"], .string("project"))
        XCTAssertEqual(Self.workflowOrigins(user), ["project", "user", "standard"])
        XCTAssertEqual(Self.read(Self.userWorkflow(fixture)), TrackerWorkflowStandard.copyText(.ru))
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), Self.skippingWorkflow)
        let mode = try FileManager.default.attributesOfItem(atPath: Self.userWorkflow(fixture))[.posixPermissions]
        XCTAssertEqual((mode as? NSNumber)?.intValue, 0o600)
        let shown = try await Self.workflow(
            running, ["action": .string("show_standard"), "project": .string(project)])
        XCTAssertEqual(shown.payload["path"], .string(Self.standardCopy(fixture)))
        XCTAssertEqual(Self.workflowOrigins(shown), ["project", "user", "standard"])

        let own = try await Self.workflow(running, [
            "action": .string("replace_with_standard"), "scope": .string("project"),
            "project": .string(project),
        ])
        XCTAssertEqual(own.payload["path"], .string(Self.projectWorkflow(project)))
        XCTAssertEqual(own.payload["standard_is_newer"], .bool(false))
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), TrackerWorkflowStandard.copyText(.ru))
        let tracker = project + "/.tracker"
        XCTAssertEqual(
            Self.subjects(git: git, in: tracker).first, "Replace the project's workflow with the standard")
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        await desk.rescan()
        XCTAssertFalse(Self.subjects(git: git, in: tracker).contains("Changed outside saqlume"))
        await running.runtime.shutdown()
    }

    /// A link where a workflow file goes is not written through, the
    /// owner's or the project's.
    func testAReplaceRefusesALinkInTheFilesPlace() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let target = (project as NSString).deletingLastPathComponent + "/elsewhere.md"
        try Self.skippingWorkflow.write(toFile: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: Self.userWorkflow(fixture), withDestinationPath: target)
        try FileManager.default.createSymbolicLink(
            atPath: Self.projectWorkflow(project), withDestinationPath: target)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        await desk.rescan()

        let user = await Self.failureCode {
            try await Self.workflow(running, ["action": .string("replace_with_standard"), "scope": .string("user")])
        }
        let own = await Self.failureCode {
            try await Self.workflow(running, [
                "action": .string("replace_with_standard"), "scope": .string("project"),
                "project": .string(project),
            ])
        }

        XCTAssertEqual(user, "tracker_not_a_file")
        XCTAssertEqual(own, "tracker_not_a_file")
        XCTAssertEqual(Self.read(target), Self.skippingWorkflow)
        for link in [Self.userWorkflow(fixture), Self.projectWorkflow(project)] {
            XCTAssertEqual(try? FileManager.default.destinationOfSymbolicLink(atPath: link), target)
        }
        await running.runtime.shutdown()
    }

    /// Only the owner's window looks at or changes the workflow files.
    func testTheWorkflowRouteIsTheOwnersAlone() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let payloads: [[String: JSONValue]] = [
            ["action": .string("describe")],
            ["action": .string("show_standard")],
            ["action": .string("edit_user")],
            ["action": .string("reset_user")],
            ["action": .string("copy_to_project"), "project": .string(project)],
            ["action": .string("forget_project"), "project": .string(project)],
            ["action": .string("replace_with_standard"), "scope": .string("user")],
            ["action": .string("replace_with_standard"), "scope": .string("project"), "project": .string(project)],
        ]
        for caller in [Self.sessionCaller, RequestContext.unknown] {
            for payload in payloads {
                let code = await Self.failureCode { try await Self.workflow(running, payload, as: caller) }
                XCTAssertEqual(code, "owner_only", "\(payload)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.userWorkflow(fixture)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.standardCopy(fixture)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.projectWorkflow(project)))
        await running.runtime.shutdown()
    }

    /// The owner's file changed outside, or the app's language, is a new
    /// revision of every tracker the window reads: its list carries the
    /// workflow again (the stale reference of the ledger, task 9).
    func testAChangeOfTheUsersFileOrTheLanguageIsANewRevision() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        func revision() async -> Int? {
            await running.daemon.shared.snapshot()?.trackers.first { $0.project == project }?.revision
        }
        func firstStage() async throws -> JSONValue? {
            let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
            guard case let .object(reference)? = listed.payload["workflow"],
                  case let .object(cycles)? = reference["cycles"],
                  case let .array(task)? = cycles["task"], case let .object(first)? = task.first
            else { return nil }
            return first["name"]
        }
        func mark() async -> Int {
            await running.daemon.shared.snapshot()?.trackerWorkflowMark ?? -1
        }
        _ = try await firstStage()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let first = await revision()
        let before = try XCTUnwrap(first)
        let markBefore = await mark()

        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let grew = await DaemonFixture.poll { (await revision() ?? 0) > before }
        XCTAssertTrue(grew, "the owner's file changed and the revision stayed")
        // The mark the Settings card and the ⋯ dialog read again by.
        let marked = await mark()
        XCTAssertGreaterThan(marked, markBefore, "the owner's file changed and the mark stayed")
        let own = try await firstStage()
        XCTAssertEqual(own, .string("Alpha"))
        let ownRevision = await revision()
        let afterOwn = try XCTUnwrap(ownRevision)

        // The window's own press needs no sampling cycle.
        _ = try await Self.workflow(running, ["action": .string("reset_user")])
        let reset = await DaemonFixture.poll { (await revision() ?? 0) > afterOwn }
        XCTAssertTrue(reset, "the owner's file went and the revision stayed")
        let english = try await firstStage()
        XCTAssertEqual(english, .string("Requirements"))
        let resetRevision = await revision()
        let afterReset = try XCTUnwrap(resetRevision)

        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: true, language: .ru)),
            context: Self.windowCaller)
        let spoken = await DaemonFixture.poll { (await revision() ?? 0) > afterReset }
        XCTAssertTrue(spoken, "the language changed and the revision stayed")
        let russian = try await firstStage()
        XCTAssertEqual(russian, .string("Требования"))
        let spokenMark = await DaemonFixture.poll { await mark() > marked }
        XCTAssertTrue(spokenMark, "the language changed and the mark stayed")
        await running.runtime.shutdown()
    }

    /// The project's workflow is a link to a file outside its tracker, where
    /// no watch hears it: an edit of that file is a new revision on the next
    /// sampling cycle, and the list carries the workflow again (review
    /// 2026-12-02, M8).
    func testAnEditOfTheFileTheProjectsWorkflowLeadsToIsANewRevision() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        func revision() async -> Int? {
            await running.daemon.shared.snapshot()?.trackers.first { $0.project == project }?.revision
        }
        func firstStage() async throws -> JSONValue? {
            let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
            guard case let .object(reference)? = listed.payload["workflow"],
                  case let .object(cycles)? = reference["cycles"],
                  case let .array(task)? = cycles["task"], case let .object(first)? = task.first
            else { return nil }
            return first["name"]
        }
        _ = try await firstStage()
        await running.daemon.runSamplingCycle()
        let started = await revision()
        let initial = try XCTUnwrap(started)

        let outside = (project as NSString).deletingLastPathComponent + "/shared-workflow.md"
        try Self.skippingWorkflow.write(toFile: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: Self.projectWorkflow(project), withDestinationPath: outside)
        // Heard by the tracker's watch, by its event or its look (task 211).
        let linked = await DaemonFixture.poll(timeout: 60) { (await revision() ?? 0) > initial }
        XCTAssertTrue(linked, "the link came and the revision stayed")
        let alpha = try await firstStage()
        XCTAssertEqual(alpha, .string("Alpha"))
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let settled = await revision()
        let before = try XCTUnwrap(settled)

        let renamed = Self.skippingWorkflow.replacingOccurrences(of: "## Alpha", with: "## Delta")
        try renamed.write(toFile: outside, atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let grew = await DaemonFixture.poll { (await revision() ?? 0) > before }
        XCTAssertTrue(grew, "the file the link leads to changed and the revision stayed")
        let delta = try await firstStage()
        XCTAssertEqual(delta, .string("Delta"))
        await running.runtime.shutdown()
    }

    /// The mark moves with the owner's file where no tracker is read at
    /// all: the Settings card has no list to wait for (fix round 1).
    func testTheWorkflowMarkMovesWithoutATracker() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func mark() async -> Int {
            await running.daemon.shared.snapshot()?.trackerWorkflowMark ?? -1
        }
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let before = await mark()
        XCTAssertGreaterThanOrEqual(before, 0)

        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let moved = await DaemonFixture.poll { await mark() > before }
        XCTAssertTrue(moved, "the owner's file changed and the mark stayed")
        await running.runtime.shutdown()
    }

    /// The owner's folder of types lies outside every tracker too: a type's
    /// file laid or edited there, or its icon, moves the mark, and the
    /// window draws the types again without a restart (task 424, step 7a).
    func testAnEditOfTheUsersTypesMovesTheWorkflowMark() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func mark() async -> Int {
            await running.daemon.shared.snapshot()?.trackerWorkflowMark ?? -1
        }
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let types = fixture.root.appendingPathComponent("types").path
        try FileManager.default.createDirectory(atPath: types, withIntermediateDirectories: true)
        await running.daemon.runSamplingCycle()
        var before = await mark()

        for (name, text) in [
            ("post.md", TrackerTypedProject.postFile), ("post.md", TrackerTypedProject.postFile + "\nMore.\n"),
            ("x.png", "one"), ("x.png", "one two"),
        ] {
            try text.write(toFile: types + "/" + name, atomically: true, encoding: .utf8)
            await running.daemon.runSamplingCycle()
            let moved = await DaemonFixture.poll { await mark() > before }
            XCTAssertTrue(moved, "\(name) changed and the mark stayed")
            before = await mark()
        }
        await running.runtime.shutdown()
    }

    /// An edit of a file of the project's types, or of its icon, is a new
    /// revision of its tracker: the list carries the types again (task 424,
    /// step 7a).
    func testAnEditOfTheProjectsTypesIsANewRevision() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        func revision() async -> Int? {
            await running.daemon.shared.snapshot()?.trackers.first { $0.project == project }?.revision
        }
        _ = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let types = project + "/.tracker/types"
        try FileManager.default.createDirectory(atPath: types, withIntermediateDirectories: true)
        for (name, text) in [
            ("post.md", TrackerTypedProject.postFile), ("post.md", TrackerTypedProject.postFile + "\nMore.\n"),
            ("x.png", "one"), ("x.png", "one two"),
        ] {
            await running.daemon.runSamplingCycle()
            let settled = await revision()
            let before = try XCTUnwrap(settled)
            try text.write(toFile: types + "/" + name, atomically: true, encoding: .utf8)
            await running.daemon.runSamplingCycle()
            let grew = await DaemonFixture.poll(timeout: 60) { (await revision() ?? 0) > before }
            XCTAssertTrue(grew, "\(name) changed and the revision stayed")
        }
        await running.runtime.shutdown()
    }

    /// Every snapshot the helper builds carries the mark: a lease's
    /// republish does not take it back to zero (fix round 2).
    func testALeaseRepublishKeepsTheWorkflowMark() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func mark() async -> Int {
            await running.daemon.shared.snapshot()?.trackerWorkflowMark ?? -1
        }
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        try Self.skippingWorkflow.write(toFile: Self.userWorkflow(fixture), atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        let marked = await mark()
        XCTAssertGreaterThan(marked, 0)

        await running.daemon.republishDeviceLeases()

        let kept = await mark()
        XCTAssertEqual(kept, marked, "a lease's republish took the mark back")
        await running.runtime.shutdown()
    }

    /// A change of the language publishes one snapshot, with the new
    /// settings and the new mark: none before it with the old settings
    /// (fix round 2).
    func testALanguageChangePublishesTheMarkWithTheNewSettings() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let shared = await running.daemon.shared
        let before = try XCTUnwrap(shared.numberedSnapshot())

        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: true, language: .ru)),
            context: Self.windowCaller)

        let after = try XCTUnwrap(shared.numberedSnapshot())
        XCTAssertEqual(after.generation, before.generation + 1, "a snapshot went out before the new settings")
        XCTAssertEqual(after.snapshot.settings.language, .ru)
        XCTAssertGreaterThan(after.snapshot.trackerWorkflowMark, before.snapshot.trackerWorkflowMark)
        await running.runtime.shutdown()
    }

    /// Every line of the fixture reads into the request it names; a payload
    /// that says too much or too little is refused before any file is
    /// looked at.
    func testTheWorkflowFixtureReads() throws {
        let app = "/Users/owner/dev/app"
        let requests = try Self.fixtureLines("tracker_workflow").map { line in
            let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
            return try HelperRouteRequest.decode(kind: .trackerWorkflow, payload: request.payload)
        }
        XCTAssertEqual(requests, [
            .trackerWorkflow(project: nil, action: .describe),
            .trackerWorkflow(project: app, action: .describe),
            .trackerWorkflow(project: nil, action: .showStandard),
            .trackerWorkflow(project: nil, action: .editUser),
            .trackerWorkflow(project: nil, action: .resetUser),
            .trackerWorkflow(project: app, action: .copyToProject),
            .trackerWorkflow(project: app, action: .forgetProject),
            .trackerWorkflow(project: nil, action: .replaceWithStandard(.user)),
            .trackerWorkflow(project: app, action: .replaceWithStandard(.project)),
            // The ⋯ dialog's presses over the owner's file and the standard
            // name the project its answer describes (fix round 1).
            .trackerWorkflow(project: app, action: .showStandard),
            .trackerWorkflow(project: app, action: .replaceWithStandard(.user)),
            .trackerWorkflow(project: nil, action: .copyUser),
            .trackerWorkflow(project: app, action: .extendProject),
            .trackerWorkflow(project: nil, action: .showEffective),
            .trackerWorkflow(project: app, action: .showEffective),
            // A stage's notes (task 103).
            .trackerWorkflow(
                project: app,
                action: .stageNote(
                    .add, stage: "build", key: .init(task: 125, at: "2026-12-05 10:20"),
                    text: "Dialog buttons go on the right.")),
            .trackerWorkflow(
                project: app,
                action: .stageNote(.drop, stage: "build", key: .init(task: 125, at: "2026-12-05 10:20"), text: nil)),
            .trackerWorkflow(
                project: app,
                action: .stageNote(
                    .dismiss, stage: "build", key: .init(task: 131, at: "2026-12-06 09:02"), text: nil)),
            // «New type…» and «Sign and colour…» (task 424).
            .trackerWorkflow(
                project: app,
                action: .newType(name: "Пост", base: .feature, sign: "comment", colour: "orange", icon: nil)),
            .trackerWorkflow(
                project: app,
                action: .typeLook(key: .bug, sign: nil, colour: "red", icon: "/Users/owner/Pictures/beetle.png")),
            // A new type of no base, and the look of a type left to its
            // base's whole: a key alone.
            .trackerWorkflow(
                project: app, action: .newType(name: "Пост", base: nil, sign: "comment", colour: "grey", icon: nil)),
            .trackerWorkflow(
                project: app,
                action: .typeLook(key: TrackerTypeKey(rawValue: "hotfix")!, sign: nil, colour: nil, icon: nil)),
        ])
        // A project as the answer's context is taken by every action.
        for name in ["edit_user", "reset_user"] {
            XCTAssertEqual(
                try HelperRouteRequest.decode(
                    kind: .trackerWorkflow, payload: ["action": .string(name), "project": .string(app)]),
                .trackerWorkflow(project: app, action: name == "edit_user" ? .editUser : .resetUser))
        }
        for bad: [String: JSONValue] in [
            [:],
            ["action": .string("open")],
            ["action": .number(1)],
            ["action": .string("describe"), "colour": .string("red")],
            ["action": .string("describe"), "scope": .string("user")],
            ["action": .string("show_standard"), "project": .string("app")],
            ["action": .string("copy_to_project")],
            ["action": .string("forget_project")],
            ["action": .string("extend_project")],
            ["action": .string("copy_user"), "scope": .string("user")],
            ["action": .string("copy_to_project"), "project": .string("app")],
            ["action": .string("replace_with_standard")],
            ["action": .string("replace_with_standard"), "scope": .string("both")],
            ["action": .string("replace_with_standard"), "scope": .string("project")],
        ] + Self.badStageNotes(app) {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerWorkflow, payload: bad), "\(bad)")
        }
        XCTAssertFalse(HelperRouteKind.trackerWorkflow.namesAThread)
        XCTAssertFalse(HelperRouteKind.trackerWorkflow.acceptsUnknownFields)
    }
}

// A Codex window's `/new`, as the tracker model has it (tool/tracker_model,
// worlds codex and codex_rules, 2026-12-02).
extension TrackerRouteTests {
    private static let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
    private static let oldThread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a10"
    private static let newThread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a20"
    private static let codexWindow = process(pid: 4_242, parentPID: 1, path: codexPath, basename: "codex")
    private static let codexServer = process(pid: 4_646, parentPID: 1, path: codexPath, basename: "codex")
    private static let codexTools = process(
        pid: 4_647, parentPID: 4_646, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp")

    /// The cycle that sees a Codex window on its new thread alone hands the
    /// window's epic on to it; until it has, the old thread is still live,
    /// as an old id is after `/clear`: another session asking for the epic
    /// in between is refused (tool/tracker_model, codex_rules, rule 4).
    func testACodexWindowsEpicIsNotFreeWhileTheCycleHandsItToTheNewThread() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running, epic) = try await Self.startOntoTheSharedServer(project, hooks: false)
        defer { fixture.remove() }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        // `/new`: a cycle sees the new thread before Codex writes it down.
        fixture.sessionMetadataNow.set(loaded: [
            Self.loaded(Self.oldThread, project, ago: 300),
            LoadedAgentThread(id: Self.newThread, cwd: nil, loadedAt: Self.now.addingTimeInterval(-30), name: nil),
        ])
        await running.daemon.runSamplingCycle()
        fixture.sessionMetadataNow.set(loaded: [
            Self.loaded(Self.oldThread, project, ago: 300), Self.loaded(Self.newThread, project, ago: 30),
        ])

        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                gate.entered.wait()
                listing.resume()
            }
        }
        let moved = { registry.sessionsAndShape().shape.rootByThread[Self.newThread] != nil }
        for _ in 0..<400 where !moved() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(moved())
        XCTAssertNil(registry.sessionsAndShape().shape.rootByThread[Self.oldThread])
        let stranger = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        }
        let during = try await desk.holder(of: epic)
        gate.open.signal()
        await cycle.value

        XCTAssertEqual(stranger, "tracker_taken")
        XCTAssertEqual(during, "codex \(Self.oldThread)")
        let after = try await desk.holder(of: epic)
        XCTAssertEqual(after, "codex \(Self.newThread)")
        await running.runtime.shutdown()
    }

    /// The window's hooks keep it on the old thread after `/new` until an
    /// event of the new one comes: the cycle sees the window on both threads
    /// and hands nothing on. The new thread asking for the epic the old one
    /// holds is the same window, not another session, and holds it;
    /// another session is still refused (tool/tracker_model, codex, rule 3).
    func testACodexWindowOnBothThreadsAfterNewTakesItsOwnEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running, epic) = try await Self.startOntoTheSharedServer(project, hooks: true)
        defer { fixture.remove() }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        fixture.sessionMetadataNow.set(loaded: [
            Self.loaded(Self.oldThread, project, ago: 300), Self.loaded(Self.newThread, project, ago: 30),
        ])
        await running.daemon.runSamplingCycle()
        let shape = await running.daemon.sessionRegistry.sessionsAndShape().shape
        XCTAssertEqual(
            Set(shape.rootByThread.filter { $0.value == Self.codexWindow.identity }.keys),
            [Self.oldThread, Self.newThread])

        let stranger = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)
        }
        let own = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["epic": .number(Double(epic))]),
                context: Self.codexCaller(Self.newThread))
        }

        XCTAssertEqual(stranger, "tracker_taken")
        XCTAssertNil(own)
        // The window's own under either thread: the name is the cycle's to
        // change, once the window goes on (task 179).
        let holder = try await desk.holder(of: epic)
        XCTAssertEqual(holder, "codex \(Self.oldThread)")
        await running.runtime.shutdown()
    }

    /// A Codex window on both threads after `/new` moving a task into the
    /// epic its old thread leads hears no note of its own move, by either
    /// thread; the task's holder does (task 106, review finding 3).
    func testACodexWindowOnBothThreadsHearsNothingOfItsMove() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running, epic) = try await Self.startOntoTheSharedServer(project, hooks: true)
        defer { fixture.remove() }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let task = try XCTUnwrap(index.items.first { !$0.isEpic }?.number)
        _ = try await desk.apply(.agentStatus(number: task, by: Self.leadAgent, status: .working, slug: nil, expecting: nil))
        fixture.sessionMetadataNow.set(loaded: [
            Self.loaded(Self.oldThread, project, ago: 300), Self.loaded(Self.newThread, project, ago: 30),
        ])
        await running.daemon.runSamplingCycle()
        let shape = await running.daemon.sessionRegistry.sessionsAndShape().shape
        XCTAssertEqual(
            Set(shape.rootByThread.filter { $0.value == Self.codexWindow.identity }.keys),
            [Self.oldThread, Self.newThread])

        _ = try await Self.move(task, into: epic, running, as: Self.codexCaller(Self.newThread))

        let toHolder = await Self.notice(running)
        let toOld = await running.daemon.trackerNoticeBox?.take(vendor: .codex, sessionID: Self.oldThread)
        let toNew = await running.daemon.trackerNoticeBox?.take(vendor: .codex, sessionID: Self.newThread)
        XCTAssertTrue(
            toHolder?.hasSuffix(" moved task \(task) \"Fix the login\" into epic \(epic) \"Auth\".") == true,
            String(describing: toHolder))
        XCTAssertEqual(toHolder?.components(separatedBy: "Saqlume: ").count, 2, "one note")
        XCTAssertNil(toOld)
        XCTAssertNil(toNew)
        await running.runtime.shutdown()
    }

    /// A call of [thread] through the MCP server the shared server started
    /// for it.
    private static func codexCaller(_ thread: String) -> RequestContext {
        RequestContext(callerIdentity: codexTools.identity).naming(thread: thread)
    }

    /// A thread of the shared server, written down in [project], loaded
    /// [ago] seconds before now.
    private static func loaded(_ thread: String, _ project: String, ago: TimeInterval) -> LoadedAgentThread {
        LoadedAgentThread(id: thread, cwd: project, loadedAt: now.addingTimeInterval(-ago), name: nil)
    }

    /// Codex window `codexWindow`, onto Codex's shared server, in [project]
    /// on `oldThread`, beside the Claude Code session of `start(agentCwd:)`,
    /// with the tracker of `trackerWithATask` and an epic `oldThread` holds;
    /// one cycle run. With [hooks], an event of `oldThread` bound the window
    /// to it at its first turn.
    private static func startOntoTheSharedServer(
        _ project: String, hooks: Bool
    ) async throws -> (DaemonFixture, RunningDaemon, Int) {
        let claude = process(
            pid: 4_141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: project)
        let codex = process(pid: 4_242, parentPID: 1, path: codexPath, basename: "codex", cwd: project)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, claude, script, codex, codexServer, codexTools]]
        )
        fixture.sessionMetadataByPID = [
            claude.identity.pid: AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: claudeSession),
        ]
        fixture.argumentClassifier = CodexSharedServerAt(pid: codexServer.identity.pid)
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: codex.identity.pid)
        fixture.sessionMetadataNow.set(loaded: [loaded(oldThread, project, ago: 300)])
        let running = try await fixture.start()
        try await trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try change(project, ["kind": .string("add_epic"), "title": .string("Auth")]), context: windowCaller)
        if hooks {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: oldThread,
                cwdBasename: (project as NSString).lastPathComponent, timestamp: now
            )), context: .unknown)
        }
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        _ = try await running.daemon.handle(
            try agent(.takeTask, ["epic": .number(Double(epic))]), context: codexCaller(oldThread))
        let holder = try await desk.holder(of: epic)
        XCTAssertEqual(holder, "codex \(oldThread)")
        if hooks {
            let named = await running.daemon.sessionRegistry.sessionsAndShape().sessions
                .first { $0.rootIdentity == codexWindow.identity }?.agentSessionID
            XCTAssertEqual(named, oldThread, "the event bound the window")
        }
        return (fixture, running, epic)
    }
}

// A session leads a release: take_release, set_release and the release
// targets of the other tools (`docs/records/2026-11-30-tracker-stages-design.md`,
// «Цикл выпуска»; task 5 of the releases plan).
extension TrackerRouteTests {
    /// The stages of the standard's release cycle.
    private static let releaseStages = ["changes", "version", "verify", "build", "trial", "acceptance", "publish"]

    /// Tasks 1 "a" and 2 "b", with their requests, done from the window into
    /// release 3, the next one; the project's desk.
    private static func releaseWithTwoTasks(
        _ project: String, _ running: RunningDaemon
    ) async throws -> TrackerDesk {
        for fields: [String: JSONValue] in [
            ["kind": .string("create")],
            ["kind": .string("add_task"), "title": .string("a"), "body": .string("Request A")],
            ["kind": .string("add_task"), "title": .string("b"), "body": .string("Request B")],
            ["kind": .string("set_status"), "number": .number(1), "status": .string("done")],
            ["kind": .string("set_status"), "number": .number(2), "status": .string("done")],
        ] {
            try await owner(project, running, fields, delivered: nil)
        }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        XCTAssertEqual(index.items.filter(\.isRelease).map(\.number), [3])
        return desk
    }

    /// The `release.md` of release 3, as the disk has it.
    private static func releaseFile(_ project: String, _ number: Int = 3) throws -> TrackerDocument {
        TrackerFormat.parse(try String(
            contentsOfFile: project + "/.tracker/\(number)-release/release.md", encoding: .utf8))
    }

    private static func notes(_ doc: TrackerDocument) -> [String] {
        doc.entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .newlines) }
    }

    /// The lead walks release 3 to its acceptance gate and waits there; the
    /// owner accepts the composition [composition].
    private static func walkToPublish(
        _ project: String, _ running: RunningDaemon, _ desk: TrackerDesk, composition: [Int]
    ) async throws {
        for key in ["changes", "version", "verify", "build"] {
            _ = try await ask(running, .setStage, ["release": .number(3), "stage": .string(key)])
        }
        _ = try await ask(running, .setStage, [
            "release": .number(3), "stage": .string("acceptance"), "skip": .string("Nothing to run."),
        ])
        let tasks = await desk.releaseTasks(3).map { JSONValue.number(Double($0.number)) }
        _ = try await ask(running, .setTask, [
            "release": .number(3), "status": .string("review"), "composition": .array(tasks),
        ])
        await desk.rescan()
        let waiting = await desk.index().item(3)?.waitSince
        let since = try XCTUnwrap(waiting)
        try await owner(project, running, [
            "kind": .string("accept_stage"), "number": .number(3), "stage": .string("acceptance"),
            "since": .number(Double(since)), "composition": .array(composition.map { .number(Double($0)) }),
        ], delivered: nil)
        _ = try await ask(running, .setStage, ["release": .number(3), "stage": .string("publish")])
    }

    /// set_task review on a release at its gate answers accept_word, the
    /// phrase that accepts it (task 290: release 7 of hisbible waited on the
    /// owner's words twice, and no phrase came); the words, typed into the
    /// lead's console without a number, are said to the release, the one
    /// thing of the lead's waiting, and the step onto publishing goes on
    /// them with the composition it was handed over with.
    func testAReleaseAtItsGateGoesOnOnTheOwnersWords() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        for key in ["changes", "version", "verify", "build"] {
            _ = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string(key)])
        }
        _ = try await Self.ask(running, .setStage, [
            "release": .number(3), "stage": .string("acceptance"), "skip": .string("Nothing to run."),
        ])

        let handed = try await Self.ask(running, .setTask, [
            "release": .number(3), "status": .string("review"), "composition": .array([.number(1), .number(2)]),
        ])

        let language = await running.daemon.trackerLanguage()()
        let word = language == .ru ? "#3 выпуск принимаю" : "#3 accept release"
        XCTAssertEqual(handed.payload["accept_word"], .string(word))
        XCTAssertNil(handed.payload["accept_with"])
        XCTAssertNil(handed.payload["continue_word"])
        // set_summary knows the release at its gate (task 256's check).
        func suggest(_ ways: [String]) async -> SummaryWordsRefusal? {
            do {
                _ = try await running.daemon.handle(
                    .setSummary(overall: nil, now: nil, suggestions: ways, drafts: nil), context: Self.sessionCaller)
                return nil
            } catch let refusal as SummaryWordsRefusal {
                return refusal
            } catch {
                XCTFail("\(error)")
                return nil
            }
        }
        var refused = await suggest([word])
        XCTAssertNil(refused, "the release's phrase")
        refused = await suggest(["#3 accept"])
        XCTAssertEqual(refused, SummaryWordsRefusal("#3 accept", .notCounted(3), right: [word]))
        // Words that mean to accept and do not are marked for the window's
        // «Accept» under them (task 256), in the release's feed.
        try await Self.ownerAsked(running, language == .ru ? "принимаю выпуск, закрывай" : "accept release, close it")
        let card = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "number": .number(3)]),
            context: Self.windowCaller)
        guard case let .array(near)? = card.payload["near_accepts"], case let .object(mark)? = near.first else {
            return XCTFail("no near_accepts: \(card.payload)")
        }
        XCTAssertEqual(mark["item"], .number(3))
        XCTAssertEqual(mark["stage"], .string("acceptance"))
        do {
            _ = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string("publish")])
            XCTFail("the near words passed the gate")
        } catch {
            XCTAssertEqual((error as? any HelperRouteFailure)?.routeFailureCode, "tracker_no_accept", "\(error)")
        }
        try await Self.ownerAsked(running, String(word.dropFirst("#3 ".count)))
        _ = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string("publish")])
        let release = await desk.index().item(3)
        XCTAssertEqual(release?.stage, "publish")
        XCTAssertEqual(release?.accepted, "acceptance")
        // A comment in the release's feed the window could not deliver: the
        // helper's note names the release and how to read it (task 290).
        _ = await Self.notice(running)
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(3), "text": .string("Published?"),
        ])
        let told = await Self.notice(running)
        let note = try XCTUnwrap(told)
        XCTAssertTrue(note.hasPrefix("Saqlume: the owner commented on release 3 "), note)
        XCTAssertTrue(note.hasSuffix(". Read it with describe_tracker, release 3."), note)
        await running.runtime.shutdown()
    }

    /// take_release makes the caller the release's lead, as take_task makes
    /// an epic's, and answers what to do first and the stages of `# Release`.
    func testTakeReleaseMakesTheLead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()

        let taken = try await Self.ask(running, .takeRelease, ["release": .number(3)])

        XCTAssertEqual(taken.payload["number"], .number(3))
        let lead = try await desk.holder(of: 3)
        XCTAssertEqual(lead, "claude \(Self.claudeSession)")
        XCTAssertEqual(Self.notes(try Self.releaseFile(project)).last, "led by tracker")
        let first = Self.standard.firstThing.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(taken.payload["first_thing"], .string(first))
        XCTAssertEqual(taken.payload["stage"], .null)
        XCTAssertEqual(taken.payload["workflow"], .string("standard"))
        XCTAssertEqual(Self.marks(taken), Self.releaseStages.map { $0 + " ahead" })

        // Moved on, the release's stages and texts come back, as a task's do.
        let moved = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string("changes")])
        XCTAssertEqual(moved.payload["stage"], .string("changes"))
        XCTAssertEqual(moved.payload["stage_text"], .string(Self.stageText(.release, "changes")))
        XCTAssertEqual(Array(Self.marks(moved).prefix(2)), ["changes current", "version ahead"])
        let read = try await Self.ask(running, .describeTracker, ["release": .number(3)])
        XCTAssertEqual(read.payload["stage_text"], .string(Self.stageText(.release, "changes")))
        XCTAssertEqual(Self.marks(read), Self.marks(moved))

        // Another live session does not take it over, as with an epic.
        let other = await Self.failureCode {
            try await Self.ask(running, .takeRelease, ["release": .number(3)], as: Self.secondCaller)
        }
        XCTAssertEqual(other, "tracker_taken")
        let still = try await desk.holder(of: 3)
        XCTAssertEqual(still, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// set_release {title}: the lead names the release, and the feed says so.
    func testSetReleaseTitle() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        let before = try Self.releaseFile(project)

        let free = await Self.failureCode {
            try await Self.ask(running, .setRelease, ["release": .number(3), "title": .string("0.6.0")])
        }

        XCTAssertEqual(free, "tracker_not_held")
        XCTAssertEqual(try Self.releaseFile(project), before)

        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        let named = try await Self.ask(running, .setRelease, ["release": .number(3), "title": .string(" 0.6.0 ")])

        XCTAssertEqual(named.payload["number"], .number(3))
        XCTAssertEqual(named.payload["title"], .string("0.6.0"))
        let release = try Self.releaseFile(project)
        XCTAssertEqual(release.value("title"), "0.6.0")
        XCTAssertEqual(Self.notes(release).last, "title 0.6.0 by tracker")
        let listed = try await Self.ask(running, .describeTracker, [:])
        let row = try Self.items(listed).first { $0["number"] == .number(3) }
        XCTAssertEqual(row?["title"], .string("0.6.0"))
        XCTAssertEqual(row?["is_release"], .bool(true))
        await running.runtime.shutdown()
    }

    /// set_release {closed: true} on the last stage closes the release into
    /// the archive; before it, tracker_stage_not_last.
    func testSetReleaseClosedOnTheLastStage() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        _ = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string("changes")])

        let early = await Self.failureCode {
            try await Self.ask(running, .setRelease, ["release": .number(3), "closed": .bool(true)])
        }

        XCTAssertEqual(early, "tracker_stage_not_last")
        XCTAssertNil(try Self.releaseFile(project).value("closed").flatMap { $0.isEmpty ? nil : $0 })

        try await Self.walkToPublish(project, running, desk, composition: [1, 2])
        let closed = try await Self.ask(running, .setRelease, ["release": .number(3), "closed": .bool(true)])

        XCTAssertEqual(closed.payload["number"], .number(3))
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        XCTAssertNil(closed.payload["folder"])
        let index = await desk.index()
        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.archive?.row(3)?.kind, .release)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker/3-release"))
        await running.runtime.shutdown()
    }

    /// set_release takes exactly one of title and closed: both, neither, a
    /// closed that is not true, or a title that is empty, too long or on two
    /// lines are refused as the payload is read.
    func testSetReleaseTakesOneOfTitleAndClosed() throws {
        let release: [String: JSONValue] = ["release": .number(3)]
        let bad: [(HelperRouteKind, [String: JSONValue])] = [
            (.setRelease, release),
            (.setRelease, release.merging(["title": .string("0.6.0"), "closed": .bool(true)]) { $1 }),
            (.setRelease, release.merging(["closed": .bool(false)]) { $1 }),
            (.setRelease, release.merging(["closed": .string("true")]) { $1 }),
            (.setRelease, release.merging(["title": .string("")]) { $1 }),
            (.setRelease, release.merging(["title": .string("   ")]) { $1 }),
            (.setRelease, release.merging(["title": .string(String(repeating: "a", count: 61))]) { $1 }),
            (.setRelease, release.merging(["title": .string("0.6\n0")]) { $1 }),
            (.setRelease, release.merging(["title": .number(6)]) { $1 }),
            (.setRelease, release.merging(["title": .string("0.6.0"), "task": .number(1)]) { $1 }),
            (.setRelease, ["title": .string("0.6.0")]),
            (.setRelease, ["release": .number(0), "title": .string("0.6.0")]),
            (.takeRelease, [:]),
            (.takeRelease, ["task": .number(3)]),
            (.takeRelease, ["release": .number(3), "slug": .string("x")]),
            // A release is taken with take_release, not take_task.
            (.takeTask, ["release": .number(3)]),
            (.setStage, ["task": .number(1), "release": .number(3), "stage": .string("version")]),
            (.addTask, ["release": .number(3), "title": .string("a")]),
            // A release is handed over at a gate and nothing else.
            (.setTask, ["release": .number(3), "status": .string("working")]),
            (.setTask, ["release": .number(3), "status": .string("done")]),
            (.setTask, ["release": .number(3), "status": .string("open")]),
        ]
        for (kind, payload) in bad {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: payload), "\(kind) \(payload)") {
                XCTAssertEqual($0 as? HelperRouteValidationError, .invalidPayload, "\(kind) \(payload)")
            }
        }
        XCTAssertEqual(
            try HelperRouteRequest.decode(
                kind: .setRelease,
                payload: release.merging(["title": .string(String(repeating: "я", count: 60))]) { $1 }),
            .setRelease(release: 3, edit: .title(String(repeating: "я", count: 60))))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .setRelease, payload: release.merging(["closed": .bool(true)]) { $1 }),
            .setRelease(release: 3, edit: .close))
    }

    /// describe_tracker {release} lists its tasks with their requests, the
    /// live ones and the archived; a closed release lists what it shipped,
    /// its `## Composition`, whatever became of the tasks since.
    func testDescribeAReleaseListsItsTasks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        try await Self.owner(project, running, [
            "kind": .string("add_task"), "title": .string("c"), "body": .string("Request C"),
        ], delivered: nil)
        try await Self.owner(project, running, [
            "kind": .string("move_to_release"), "number": .number(4), "release": .number(3),
        ], delivered: nil)
        await running.daemon.runSamplingCycle()

        let open = try await Self.ask(running, .describeTracker, ["release": .number(3)])

        XCTAssertEqual(open.type, "tracker_release")
        XCTAssertEqual(open.payload["notes"], .string(project + "/.tracker/notes.md"))
        XCTAssertNil(open.payload["archived"])
        XCTAssertNil(open.payload["releases_off"])
        XCTAssertEqual(Self.tasks(open), [
            [.number(1), .string("a"), .string("done"), .bool(true), .string("Request A")],
            [.number(2), .string("b"), .string("done"), .bool(true), .string("Request B")],
            [.number(4), .string("c"), .string("open"), .bool(false), .string("Request C")],
        ])

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(4), "status": .string("done"),
        ], delivered: nil)
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        try await Self.walkToPublish(project, running, desk, composition: [1, 2, 4])
        _ = try await Self.ask(running, .setRelease, ["release": .number(3), "closed": .bool(true)])
        // Task 1 comes back from the archive: the closed release still
        // lists it, by its composition.
        try await Self.owner(project, running, ["kind": .string("reopen"), "number": .number(1)], delivered: nil)

        let closed = try await Self.ask(running, .describeTracker, ["release": .number(3)])

        XCTAssertEqual(closed.type, "tracker_release")
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        XCTAssertEqual(Self.tasks(closed).map { Array($0.prefix(2)) + [$0[4]] }, [
            [.number(1), .string("a"), .string("Request A")],
            [.number(2), .string("b"), .string("Request B")],
            [.number(4), .string("c"), .string("Request C")],
        ])
        XCTAssertEqual(Self.tasks(closed).first?[3], .bool(false))
        XCTAssertEqual(Self.tasks(closed).last?[3], .bool(true))
        await running.runtime.shutdown()
    }

    /// The `tasks` of a release's answer, each as its number, title, status,
    /// archived and request.
    private static func tasks(_ answer: HelperRouteResponse) -> [[JSONValue]] {
        guard case let .array(tasks)? = answer.payload["tasks"] else { return [] }
        return tasks.compactMap { task in
            guard case let .object(fields) = task else { return nil }
            return ["number", "title", "status", "archived", "request"].map { fields[$0] ?? .null }
        }
    }

    /// A release named as a task or an epic, or a task named as a release,
    /// is no such item: the tools of the one never change the other.
    func testAReleaseNumberAsATaskIsRefused() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("c")], delivered: nil)
        try await Self.owner(project, running, ["kind": .string("add_epic"), "title": .string("E")], delivered: nil)
        await running.daemon.runSamplingCycle()
        let before = try Self.releaseFile(project)

        for (kind, payload): (HelperRouteKind, [String: JSONValue]) in [
            (.takeTask, ["task": .number(3)]),
            (.takeTask, ["epic": .number(3)]),
            (.setTask, ["task": .number(3), "status": .string("review")]),
            (.setStage, ["task": .number(3), "stage": .string("changes")]),
            (.setStage, ["epic": .number(3), "stage": .string("changes")]),
            (.postTask, ["task": .number(3), "text": .string("Hello.")]),
            (.putFile, ["epic": .number(3), "name": .string("a.txt"), "text": .string("a")]),
            (.describeTracker, ["task": .number(3)]),
            (.describeTracker, ["epic": .number(3)]),
            // A task or an epic named as a release.
            (.takeRelease, ["release": .number(4)]),
            (.takeRelease, ["release": .number(5)]),
            (.setRelease, ["release": .number(4), "title": .string("0.6.0")]),
            (.setStage, ["release": .number(4), "stage": .string("build")]),
            (.postTask, ["release": .number(5), "text": .string("Hello.")]),
            (.describeTracker, ["release": .number(4)]),
            (.describeTracker, ["release": .number(5)]),
            // An archived task, read as a release.
            (.describeTracker, ["release": .number(1)]),
        ] {
            let failed = await Self.failureCode { try await Self.ask(running, kind, payload) }
            XCTAssertEqual(failed, "tracker_no_such_item", "\(kind) \(payload)")
        }
        XCTAssertEqual(try Self.releaseFile(project), before)
        let holder = try await desk.holder(of: 4)
        XCTAssertNil(holder)
        await running.runtime.shutdown()
    }

    /// Releases switched off freeze a release: its tools are refused
    /// tracker_releases_off, as the desk refuses them, and it still reads.
    func testAFrozenReleaseRefusesTheSessionsTools() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.releaseWithTwoTasks(project, running)
        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        let before = try Self.releaseFile(project)

        for (kind, payload): (HelperRouteKind, [String: JSONValue]) in [
            (.takeRelease, ["release": .number(3)]),
            (.setRelease, ["release": .number(3), "title": .string("0.6.0")]),
            (.setRelease, ["release": .number(3), "closed": .bool(true)]),
            (.setStage, ["release": .number(3), "stage": .string("changes")]),
            (.setTask, ["release": .number(3), "status": .string("review")]),
        ] {
            let failed = await Self.failureCode { try await Self.ask(running, kind, payload) }
            XCTAssertEqual(failed, "tracker_releases_off", "\(kind) \(payload)")
        }
        XCTAssertEqual(try Self.releaseFile(project), before)
        let read = try await Self.ask(running, .describeTracker, ["release": .number(3)])
        XCTAssertEqual(read.type, "tracker_release")
        // The MCP server tells it no lead's rules: take_release would refuse.
        XCTAssertEqual(read.payload["releases_off"], .bool(true))
        XCTAssertEqual(Self.tasks(read).map { $0[0] }, [.number(1), .number(2)])
        await running.runtime.shutdown()
    }

    /// The owner's window titles an open release (`retitle_release`) and
    /// deletes one with no task (`remove`); one with tasks stays. The route
    /// gives both the project's workflow: releases off, both are refused
    /// tracker_releases_off (final review, finding 1).
    func testTheOwnerTitlesAndRemovesARelease() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.releaseWithTwoTasks(project, running)
        func owner(_ fields: [String: JSONValue]) async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
            }
        }

        var failed = await owner(["kind": .string("retitle_release"), "number": .number(3), "title": .string("0.6.0")])
        XCTAssertNil(failed)
        let titled = try Self.releaseFile(project)
        XCTAssertEqual(titled.title, "0.6.0")
        XCTAssertEqual(Self.notes(titled).last, "title 0.6.0 by owner")
        failed = await owner(["kind": .string("remove"), "number": .number(3)])
        XCTAssertEqual(failed, "tracker_release_has_tasks")
        failed = await owner(["kind": .string("new_release"), "title": .string("Hotfix")])
        XCTAssertNil(failed)

        try Self.withoutReleases(project)
        await running.daemon.runSamplingCycle()
        failed = await owner(["kind": .string("remove"), "number": .number(4)])
        XCTAssertEqual(failed, "tracker_releases_off")
        failed = await owner(["kind": .string("retitle_release"), "number": .number(4), "title": .string("0.5.1")])
        XCTAssertEqual(failed, "tracker_releases_off")
        XCTAssertTrue(FileManager.default.fileExists(atPath: project + "/.tracker/4-hotfix/release.md"))

        try FileManager.default.removeItem(atPath: project + "/.tracker/workflow.md")
        await running.daemon.runSamplingCycle()
        failed = await owner(["kind": .string("remove"), "number": .number(4)])
        XCTAssertNil(failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker/4-hotfix"))
        await running.runtime.shutdown()
    }
}

/// The process started as Codex's shared server, and every other one a
/// session, as `codex app-server` and the rest read.
private struct CodexSharedServerAt: EphemeralArgumentClassifying {
    let pid: Int32

    func classify(identity: ProcessIdentity, resolvedExecutablePath: String) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: identity.pid == pid ? .sharedServer : .session)
    }
}

// A stage's notes from the owner's words before returns (task 103).
extension TrackerRouteTests {
    /// Presses on a stage's notes the decoding refuses: no project, a bad
    /// stage key, task or time, a rule with no text, a text where none goes.
    fileprivate static func badStageNotes(_ app: String) -> [[String: JSONValue]] {
        let good: [String: JSONValue] = [
            "action": .string("dismiss_return"), "project": .string(app), "stage": .string("build"),
            "task": .number(1), "at": .string("2026-12-05 10:20"),
        ]
        return [
            good.filter { $0.key != "project" },
            good.merging(["stage": .string("Build")]) { $1 },
            good.merging(["task": .number(0)]) { $1 },
            good.merging(["task": .number(1.5)]) { $1 },
            good.merging(["at": .string("2026-12-05")]) { $1 },
            good.merging(["at": .string("2026-02-31 10:20")]) { $1 },
            good.merging(["at": .string("2026-12-05 10:20:00")]) { $1 },
            // Of a mark's length, but not as a mark writes it (review of
            // task 103, finding 12).
            good.merging(["at": .string("2026:12:05-10-20")]) { $1 },
            good.merging(["at": .string("2026-12-05T10:20")]) { $1 },
            good.merging(["text": .string("words")]) { $1 },
            good.merging(["action": .string("add_stage_note")]) { $1 },
            good.merging(["action": .string("add_stage_note"), "text": .number(1)]) { $1 },
            good.filter { $0.key != "at" },
            ["action": .string("describe"), "stage": .string("build")],
        ]
    }

    /// The owner's words before a return to [stage] and its rules, as the
    /// analytics of all time give them: `comments` and `rules`, each
    /// without its stage.
    private static func stageFigures(
        _ project: String, _ running: RunningDaemon, _ stage: String
    ) async throws -> [String: JSONValue] {
        let answer = try await running.daemon.handle(try analytics(project), context: windowCaller)
        func of(_ key: String) -> JSONValue {
            guard case let .array(all)? = answer.payload[key] else {
                XCTFail("no \(key): \(answer.payload)")
                return .array([])
            }
            return .array(
                all.compactMap { item in
                    guard case var .object(fields) = item, fields["stage"] == .string(stage) else { return nil }
                    fields["stage"] = nil
                    fields["rework"] = nil
                    return .object(fields)
                })
        }
        return ["comments": of("words"), "rules": of("rules")]
    }

    /// Task 1 closed by the owner now, and the hours from its taking to
    /// its close the analytics read of all time.
    private static func hoursToTheClose(_ project: String, _ running: RunningDaemon) async throws -> JSONValue? {
        try await owner(
            project, running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        let answer = try await running.daemon.handle(try analytics(project), context: windowCaller)
        guard case let .object(figures)? = answer.payload["figures"] else { return nil }
        return figures["hours"]
    }

    /// The owner's words before a return are offered as a comment; made a
    /// rule, it goes into the project's addition, made from the template,
    /// is committed, reaches the stage's text and is offered no more; taken
    /// out, it stays let go.
    // Review of task 162, finding 1 (Important): a project's workflow file
    // that begins with a byte order mark takes a rule: the desk compares the
    // very bytes the route read, the mark included, and refused every press.
    // Task 163: a rule's time is written in the zone the feed's times are,
    // the desk's, not the machine's: the figures read both alike. The
    // return of the rule's minute is seen, so not after it; a second return
    // of a minute is named by its number.
    func testARulesTimeIsTheFeedsAndAReturnHasItsNumber() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        // No machine runs the tests in this zone: +14 hours.
        let zone = TimeZone(identifier: "Pacific/Kiritimati")!
        let (fixture, running) = try await Self.start(agentCwd: project, timeZone: zone)
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("design")])
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("requirements"),
                "text": .string("Ask the owner first."),
            ]),
            context: Self.windowCaller)
        let figures = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(comments)? = figures["comments"], case let .object(comment)? = comments.first,
            let at = comment["at"]?.text
        else { return XCTFail("no comment: \(figures)") }
        XCTAssertEqual(comment["nth"], .number(1))
        XCTAssertEqual(at, TrackerWorkflowNotes.stamp(fixture.clock.now(), zone: zone))

        func note(_ action: String, _ extra: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await Self.workflow(
                running,
                [
                    "action": .string(action), "project": .string(project), "stage": .string("requirements"),
                    "task": .number(1), "at": .string(at),
                ].merging(extra) { $1 })
        }
        _ = try await note("add_stage_note", ["text": .string("Ask the owner first.")])
        _ = try await note("dismiss_return", ["nth": .number(2)])
        let file = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertTrue(file.contains("- Ask the owner first. <!-- rule #1 \(at), added \(at), seen #1 -->"), file)
        XCTAssertTrue(file.contains("<!-- dismissed #1 \(at)/2 -->"), file)
        let after = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(rules)? = after["rules"], case let .object(rule)? = rules.first else {
            return XCTFail("no rule: \(after)")
        }
        XCTAssertEqual(rule["returns_after"], .number(0), "\(after)")

        for nth: JSONValue in [.number(0), .number(1.5), .string("2")] {
            let refused = await Self.failureCode { try await note("dismiss_return", ["nth": nth]) }
            XCTAssertEqual(refused, "invalidPayload", "\(nth)")
        }
    }

    // Review of task 163, finding 4: a task returned twice in a minute and
    // closed in it before the rule of its first return is written. Its
    // second return is in the archive, which the rule looks into: seen, so
    // not after it.
    func testARuleSeesTheReturnsOfATaskClosedInItsMinute() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("design")])
        for words in ["Ask the owner first.", "Ask again."] {
            // A task returned is not returned again before it is back at work.
            _ = try await running.daemon.handle(
                try Self.change(project, ["kind": .string("set_status"), "number": .number(1), "status": .string("review")]),
                context: Self.windowCaller)
            _ = try await running.daemon.handle(
                try Self.change(project, [
                    "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("requirements"),
                    "text": .string(words),
                ]),
                context: Self.windowCaller)
        }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")]),
            context: Self.windowCaller)
        let figures = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(comments)? = figures["comments"],
            let first = comments.lazy.compactMap({ one -> [String: JSONValue]? in
                if case let .object(comment) = one, comment["nth"] == .number(1) { comment } else { nil }
            }).first,
            let at = first["at"]?.text
        else { return XCTFail("no comment: \(figures)") }
        XCTAssertEqual(comments.count, 2, "\(figures)")
        // The snapshot's file put in another's place by `refs/replace`: the
        // rule reads the history's own, as the figures do (codex review of
        // task 165, round 5, finding 4).
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let root = await desk.root
        let rows = await desk.index().archive?.rows ?? []
        let row = try XCTUnwrap(rows.first { $0.number == 1 })
        let listed = TrackerHistory.run(["ls-tree", "-r", "-z", row.commit], root: root)
        let blobs = listed.output.split(separator: 0).map { record -> (blob: String, path: String) in
            let line = String(decoding: record, as: UTF8.self)
            let tab = line.firstIndex(of: "\t") ?? line.endIndex
            let fields = line[..<tab].split(separator: " ")
            let name = tab < line.endIndex ? String(line[line.index(after: tab)...]) : ""
            return (fields.count == 3 ? String(fields[2]) : "", name)
        }
        let own = try XCTUnwrap(blobs.first { $0.path == row.path + "/task.md" })
        let other = try XCTUnwrap(blobs.first { $0.blob != own.blob && !$0.path.hasSuffix("/task.md") })
        XCTAssertEqual(TrackerHistory.run(["replace", own.blob, other.blob], root: root).status, 0)
        _ = try await Self.workflow(
            running,
            [
                "action": .string("add_stage_note"), "project": .string(project), "stage": .string("requirements"),
                "task": .number(1), "at": .string(at), "text": .string("Ask the owner first."),
            ])
        let file = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertTrue(file.contains(", seen #1 #1/2 -->"), file)
        let after = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(rules)? = after["rules"], case let .object(rule)? = rules.first else {
            return XCTFail("no rule: \(after)")
        }
        XCTAssertEqual(rule["returns_after"], .number(0), "\(after)")
    }

    // Review of task 163, finding 5: a return let go before task 163 in the
    // hour an autumn clock change repeats was named by the minute the
    // figures read it as, the minute before it; it is offered no more.
    func testAReturnLetGoBeforeTheOffsetsStaysLetGo() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let zone = TimeZone(identifier: "America/New_York")!
        let (fixture, running) = try await Self.start(agentCwd: project, timeZone: zone)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let task = try Self.taskFile(project)
        let old = "\n## 2026-11-01 01:50 · note\nstage requirements by s\n"
            + "\n## 2026-11-01 01:52 · note\nstage design by s\n"
            + "\n## 2026-11-01 01:55 · note\nstage build by s\n"
            + "\n## 2026-11-01 01:05 · owner\nfix it\n"
            + "\n## 2026-11-01 01:05 · note\nreturned to stage design by owner\n"
        let folder = try XCTUnwrap(
            try FileManager.default.contentsOfDirectory(atPath: project + "/.tracker").first { $0.hasPrefix("1-") })
        // The feed's own entries go: they are of the fixture's clock, later.
        let head = try XCTUnwrap(task.components(separatedBy: "\n## ").first)
        try (head + "\n" + old).write(
            toFile: project + "/.tracker/" + folder + "/task.md", atomically: true, encoding: .utf8)
        func letGo(_ at: String) throws {
            let marks = TrackerWorkflowDocument.extendsMark
                + "\n\n# Task\n\n## Design {id: design}\n\n### Owner's notes\n<!-- dismissed #1 \(at) -->\n"
            try marks.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        }
        try letGo("2026-11-01 00:55")
        await running.daemon.runSamplingCycle()
        var figures = try await Self.stageFigures(project, running, "design")
        guard case let .array(comments)? = figures["comments"], case let .object(comment)? = comments.first else {
            return XCTFail("no comment: \(figures)")
        }
        XCTAssertEqual(comment["at"], .string("2026-11-01 01:05"))
        try letGo("2026-11-01 01:55")
        figures = try await Self.stageFigures(project, running, "design")
        XCTAssertEqual(figures["comments"], .array([]), "\(figures)")
    }

    // Task 163: the analytics read the feed in the desk's zone, which
    // wrote it. A task taken and closed across the night the desk's clocks
    // go forward took two minutes, not the hour and two a zone without the
    // change would read.
    func testTheFiguresReadTheFeedInTheDesksZone() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        // A zone with its own change of clocks, at a quarter to the hour: no
        // machine running the tests shares it.
        let zone = TimeZone(identifier: "Pacific/Chatham")!
        let (fixture, running) = try await Self.start(agentCwd: project, timeZone: zone)
        defer { fixture.remove() }
        let now = fixture.clock.now()
        let change = try XCTUnwrap(zone.nextDaylightSavingTimeTransition(after: now))
        XCTAssertFalse(zone.isDaylightSavingTime(for: now))
        fixture.clock.advance(by: change.timeIntervalSince(now) - 60)
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        fixture.clock.advance(by: 120)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let hours = try await Self.hoursToTheClose(project, running)
        XCTAssertEqual(hours, .number(120.0 / 3600))
    }

    // Task 163: the autumn's hour comes twice, and a feed's time with its
    // offset tells the two apart: a task taken in the first and closed in
    // the second took half an hour, not none.
    func testAWaitOverTheRepeatedHourIsItsTime() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let zone = TimeZone(identifier: "Pacific/Chatham")!
        let (fixture, running) = try await Self.start(agentCwd: project, timeZone: zone)
        defer { fixture.remove() }
        let now = fixture.clock.now()
        let spring = try XCTUnwrap(zone.nextDaylightSavingTimeTransition(after: now))
        let autumn = try XCTUnwrap(zone.nextDaylightSavingTimeTransition(after: spring))
        XCTAssertTrue(zone.isDaylightSavingTime(for: autumn - 1))
        fixture.clock.advance(by: autumn.timeIntervalSince(now) - 600)
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        fixture.clock.advance(by: 1800)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        let hours = try await Self.hoursToTheClose(project, running)
        XCTAssertEqual(hours, .number(0.5))
    }

    func testAWorkflowWithAByteOrderMarkTakesARule() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("design")])
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("requirements"),
                "text": .string("Ask the owner first."),
            ]),
            context: Self.windowCaller)
        let figures = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(comments)? = figures["comments"], case let .object(comment)? = comments.first,
            let at = comment["at"]?.text
        else { return XCTFail("no comment: \(figures)") }
        try (Data([0xEF, 0xBB, 0xBF]) + Data((TrackerWorkflowDocument.extendsMark + "\n").utf8))
            .write(to: URL(fileURLWithPath: Self.projectWorkflow(project)))

        _ = try await Self.workflow(
            running,
            [
                "action": .string("add_stage_note"), "project": .string(project), "stage": .string("requirements"),
                "task": .number(1), "at": .string(at), "text": .string("Ask the owner first."),
            ])

        let file = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertTrue(file.contains("- Ask the owner first. <!-- rule #1 \(at), added "), file)
    }

    func testAReturnsWordsBecomeARuleOfTheStage() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)
        _ = try await running.daemon.handle(
            try Self.accept(project, stage: "requirements", since: wait), context: Self.windowCaller)
        _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string("design")])
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("requirements"),
                "text": .string("Ask the owner first."),
            ]),
            context: Self.windowCaller)

        let before = try await Self.stageFigures(project, running, "requirements")
        guard case let .array(comments)? = before["comments"], comments.count == 1,
            case let .object(comment) = comments[0], let at = comment["at"]?.text
        else { return XCTFail("no comment: \(before)") }
        XCTAssertEqual(comment["task"], .number(1))
        XCTAssertEqual(comment["from"], .string("design"))
        XCTAssertEqual(comment["words"], .string("Ask the owner first."))
        XCTAssertEqual(before["rules"], .array([]))
        XCTAssertNil(Self.read(Self.projectWorkflow(project)))

        func note(_ action: String, _ extra: [String: JSONValue] = [:]) async throws -> HelperRouteResponse {
            try await Self.workflow(
                running,
                [
                    "action": .string(action), "project": .string(project), "stage": .string("requirements"),
                    "task": .number(1), "at": .string(at),
                ].merging(extra) { $1 })
        }
        let added = try await note("add_stage_note", ["text": .string("Ask the owner\nbefore guessing.")])
        XCTAssertEqual(added.payload["path"], .string(Self.projectWorkflow(project)))
        XCTAssertEqual(added.payload["origin"], .string("project"))
        let file = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertTrue(file.hasPrefix(TrackerWorkflowDocument.extendsMark), file)
        XCTAssertTrue(file.contains("### Owner's notes\n- Ask the owner before guessing. <!-- rule #1 \(at), added "))
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker").first, "Rule of stage requirements from #1")
        let text = await running.daemon.trackerWorkflow(project: project).workflow.cycles[.task]?
            .stage("requirements")?.text
        XCTAssertTrue(text?.hasSuffix("### Owner's notes\n- Ask the owner before guessing.") ?? false, "\(text ?? "")")

        let after = try await Self.stageFigures(project, running, "requirements")
        XCTAssertEqual(after["comments"], .array([]))
        guard case let .array(rules)? = after["rules"], case let .object(rule)? = rules.first else {
            return XCTFail("no rule: \(after)")
        }
        XCTAssertEqual(rule["text"], .string("Ask the owner before guessing."))
        XCTAssertEqual(rule["task"], .number(1))
        XCTAssertEqual(rule["at"], .string(at))
        XCTAssertEqual(rule["returns_after"], .number(0), "\(after)")

        let again = await Self.failureCode { try await note("add_stage_note", ["text": .string("Again.")]) }
        XCTAssertEqual(again, "tracker_workflow_changed")
        let bad = await Self.failureCode { try await note("add_stage_note", ["text": .string("a <!-- b")]) }
        XCTAssertEqual(bad, "tracker_bad_note")
        let session = await Self.failureCode {
            try await Self.workflow(
                running,
                [
                    "action": .string("dismiss_return"), "project": .string(project),
                    "stage": .string("requirements"), "task": .number(1), "at": .string(at),
                ], as: Self.sessionCaller)
        }
        XCTAssertEqual(session, "owner_only")

        _ = try await note("drop_stage_note")
        let dropped = try await Self.stageFigures(project, running, "requirements")
        XCTAssertEqual(dropped["rules"], .array([]))
        XCTAssertEqual(dropped["comments"], .array([]))
        XCTAssertFalse(Self.read(Self.projectWorkflow(project))?.contains("Owner's notes") ?? true)
        XCTAssertEqual(
            Self.subjects(git: git, in: project + "/.tracker").first,
            "Drop the rule of stage requirements from #1")
        await running.runtime.shutdown()
    }

    /// A project file that does not apply takes no note: it would reach no
    /// session.
    func testABrokenProjectWorkflowTakesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let broken = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build {id: Not A Key}\n"
        try broken.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        let refused = await Self.failureCode {
            try await Self.workflow(
                running,
                [
                    "action": .string("dismiss_return"), "project": .string(project), "stage": .string("build"),
                    "task": .number(1), "at": .string("2026-12-05 10:20"),
                ])
        }
        XCTAssertEqual(refused, "tracker_workflow_broken")
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), broken)
        await running.runtime.shutdown()
    }

    /// Review of task 103, finding 4: the rules of a project file that does
    /// not apply reach no session, and the figures show none.
    func testABrokenProjectWorkflowShowsNoRules() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let rule = "- old <!-- rule #1 2026-12-01 09:00, added 2026-12-02 10:00 -->\n"
        let applies = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build {id: build}\n\n### Owner's notes\n" + rule
        try applies.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        let shown = try await Self.stageFigures(project, running, "build")
        guard case let .array(rules)? = shown["rules"] else { return XCTFail("no rules: \(shown)") }
        XCTAssertEqual(rules.count, 1)
        let broken = applies.replacingOccurrences(of: "{id: build}", with: "{id: Not A Key}")
        try broken.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        let hidden = try await Self.stageFigures(project, running, "build")
        XCTAssertEqual(hidden["rules"], .array([]))
        await running.runtime.shutdown()
    }

    /// Finding 17: a project file there but not text takes no note, and
    /// none is made in its place.
    func testAProjectWorkflowNotReadTakesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let bytes = Data([0xFF, 0xFE, 0x00, 0xC3])
        try bytes.write(to: URL(fileURLWithPath: Self.projectWorkflow(project)))
        let refused = await Self.failureCode {
            try await Self.workflow(
                running,
                [
                    "action": .string("dismiss_return"), "project": .string(project), "stage": .string("build"),
                    "task": .number(1), "at": .string("2026-12-05 10:20"),
                ])
        }
        XCTAssertEqual(refused, "tracker_workflow_broken")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: Self.projectWorkflow(project))), bytes)
        await running.runtime.shutdown()
    }
}

// MARK: - The owner's rules in the files of types (task 424, step 6)

extension TrackerRouteTests {
    /// A tracker with task 1 made of [type], the project's `workflow.md`
    /// [workflow] and its files of types [types], laid by hand.
    private static func typedRules(
        _ project: String, _ running: RunningDaemon, workflow: String, types: [String: String] = [:],
        type: TrackerTypeKey
    ) async throws {
        try await trackerWithATask(project, running)
        try workflow.write(toFile: projectWorkflow(project), atomically: true, encoding: .utf8)
        if !types.isEmpty {
            try FileManager.default.createDirectory(
                atPath: project + "/.tracker/types", withIntermediateDirectories: true)
        }
        for (key, text) in types {
            try text.write(toFile: typeFile(project, key), atomically: true, encoding: .utf8)
        }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let choice = await running.daemon.trackerWorkflow(project: project)
        _ = try await desk.applying(.setType(number: 1, type: type, workflow: choice))
    }

    private static func typeFile(_ project: String, _ key: String) -> String {
        project + "/.tracker/types/\(key).md"
    }

    /// The owner's press [action] on stage [stage] of the return of task 1.
    private static func typedRule(
        _ project: String, _ running: RunningDaemon, _ action: String = "add_stage_note", stage: String
    ) async throws -> HelperRouteResponse {
        var payload: [String: JSONValue] = [
            "action": .string(action), "project": .string(project), "stage": .string(stage), "task": .number(1),
            "at": .string("2026-12-05 10:20"),
        ]
        if action == "add_stage_note" { payload["text"] = .string("Ask the owner first.") }
        return try await workflow(running, payload)
    }

    private static let typedRuleLine = "- Ask the owner first. <!-- rule #1 2026-12-05 10:20, added "

    /// As in saqlume: a bug's stage is the feature's, and the project's
    /// addition of the task cycle is the feature's file; the rule goes there.
    func testABugsRuleGoesToTheProjectsTaskAddition() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let addition = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build {id: build}\nRun the linter.\n"
        try await Self.typedRules(project, running, workflow: addition, type: .bug)

        let answer = try await Self.typedRule(project, running, stage: "build")
        XCTAssertEqual(answer.payload["path"], .string(Self.projectWorkflow(project)))
        let file = try XCTUnwrap(Self.read(Self.projectWorkflow(project)))
        XCTAssertTrue(file.contains("Run the linter.\n\n### Owner's notes\n" + Self.typedRuleLine), file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project + "/.tracker/types"))
        let text = await running.daemon.trackerWorkflow(project: project).type(.bug)?.cycle?.stage("build")?.text
        XCTAssertTrue(text?.contains("- Ask the owner first.") ?? false, text ?? "")
        await running.runtime.shutdown()
    }

    /// A full `workflow.md` with a list and no task stages is no file of
    /// the feature: a rule of its stage goes into a new `types/feature.md`,
    /// an addition over the standard's, and reaches the bug over it too.
    func testAFeaturesRuleUnderAFullListGoesToANewTypesFile() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let standard = TrackerWorkflowStandard.text(.en)
        let full = standard.replacingOccurrences(of: "{types: feature bug debt}", with: "{types: post feature}")
        XCTAssertNotEqual(full, standard)
        try await Self.typedRules(
            project, running, workflow: full, types: ["post": TrackerTypedProject.postFile], type: .feature)

        let answer = try await Self.typedRule(project, running, stage: "build")
        let made = Self.typeFile(project, "feature")
        XCTAssertEqual(answer.payload["path"], .string(made))
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), full)
        let file = try XCTUnwrap(Self.read(made))
        XCTAssertTrue(
            file.hasPrefix(
                TrackerWorkflowDocument.extendsMark + "\n\n## Build {id: build}\n\n### Owner's notes\n"
                    + Self.typedRuleLine), file)
        XCTAssertFalse(file.contains("# Task"), file)
        let choice = await running.daemon.trackerWorkflow(project: project)
        // The bug's text of its own comes after the feature's.
        for key in [TrackerTypeKey.feature, .bug] {
            let text = choice.type(key)?.cycle?.stage("build")?.text
            XCTAssertTrue(text?.contains("### Owner's notes\n- Ask the owner first.") ?? false, "\(key): \(text ?? "")")
        }
        await running.runtime.shutdown()
    }

    /// A post's stage is in its own file, a full one with the section: the
    /// rule goes there, the figures show it, and taken out it is let go in
    /// the same file.
    func testAPostsRuleGoesToItsFileAndIsTakenOutThere() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let list = TrackerTypedProject.list("post")
        try await Self.typedRules(
            project, running, workflow: list, types: ["post": TrackerTypedProject.postFile],
            type: TrackerTypedProject.post)

        let answer = try await Self.typedRule(project, running, stage: "draft")
        let post = Self.typeFile(project, "post")
        XCTAssertEqual(answer.payload["path"], .string(post))
        let file = try XCTUnwrap(Self.read(post))
        XCTAssertTrue(file.contains("## Draft {id: draft}\nWrite it.\n\n### Owner's notes\n" + Self.typedRuleLine), file)
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), list)
        let text = await running.daemon.trackerWorkflow(project: project).type(TrackerTypedProject.post)?.cycle?
            .stage("draft")?.text
        XCTAssertTrue(text?.hasSuffix("### Owner's notes\n- Ask the owner first.") ?? false, text ?? "")
        let shown = try await Self.stageFigures(project, running, "draft")
        guard case let .array(rules)? = shown["rules"] else { return XCTFail("no rules: \(shown)") }
        XCTAssertEqual(rules.count, 1, "\(shown)")

        _ = try await Self.typedRule(project, running, "drop_stage_note", stage: "draft")
        let dropped = try XCTUnwrap(Self.read(post))
        XCTAssertFalse(dropped.contains("Ask the owner first."), dropped)
        XCTAssertTrue(dropped.contains("<!-- dismissed #1 2026-12-05 10:20 -->"), dropped)
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), list)
        let hidden = try await Self.stageFigures(project, running, "draft")
        XCTAssertEqual(hidden["rules"], .array([]))
        await running.runtime.shutdown()
    }

    /// A rule that would take a type's file past the bytes a file may have
    /// is refused, and the file stays as it was: it would no longer read,
    /// and the type would go by its cycle below without a word (review of
    /// task 424, round 1, finding 5).
    func testARuleThatWouldTakeATypesFilePastItsLimitIsRefused() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let line = "Run the linter on every file.\n"
        var feature = TrackerWorkflowDocument.extendsMark + "\n\n## Build {id: build}\n"
        while feature.utf8.count + line.utf8.count <= TrackerWorkflow.maximumBytes - 40 { feature += line }
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("feature bug"), types: ["feature": feature],
            type: .feature)
        let before = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(before.type(.feature)?.origin, .project)
        let path = Self.typeFile(project, "feature")
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))

        let refused = await Self.failureCode { try await Self.typedRule(project, running, stage: "build") }
        XCTAssertEqual(refused, "tracker_workflow_broken")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), bytes)
        await running.runtime.shutdown()
    }

    /// A rule written into a file with a byte order mark and CRLF ends, and
    /// taken out of it, keeps both and the rest of the file as it was: a
    /// type's `types/post.md` and the project's `workflow.md`, whose task
    /// addition is the feature's. `String(data:encoding:)` dropped the mark.
    func testAnOwnersRuleKeepsTheFilesByteOrderMarkAndLineEnds() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        func marked(_ text: String) -> String { "\u{FEFF}" + text.replacingOccurrences(of: "\n", with: "\r\n") }
        let addition =
            TrackerWorkflowDocument.extendsMark + "\n\n# Task {types: post feature}\n\n## Build {id: build}\n"
            + "Run the linter.\n"
        let post = TrackerTypedProject.postFile + "\n"
        try await Self.typedRules(
            project, running, workflow: marked(addition), types: ["post": marked(post)],
            type: TrackerTypedProject.post)
        // The file as it is, its mark as a character, and its text without
        // the mark and with LF ends, once the mark and the ends are checked.
        func kept(_ path: String, line: UInt = #line) throws -> String {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
            XCTAssertEqual(Array(bytes.prefix(3)), [0xEF, 0xBB, 0xBF], "no byte order mark", line: line)
            let text = String(decoding: bytes, as: UTF8.self)
            XCTAssertFalse(text.replacingOccurrences(of: "\r\n", with: "").contains("\n"), text, line: line)
            XCTAssertTrue(text.hasSuffix("\r\n"), text, line: line)
            return String(text.drop { $0 == "\u{FEFF}" }).replacingOccurrences(of: "\r\n", with: "\n")
        }

        let postPath = Self.typeFile(project, "post")
        _ = try await Self.typedRule(project, running, stage: "draft")
        let written = try kept(postPath)
        XCTAssertTrue(written.hasPrefix("# Post {sign: comment, colour: orange}\nAbout a post.\n"), written)
        XCTAssertTrue(written.contains("## Draft {id: draft}\nWrite it.\n\n### Owner's notes\n" + Self.typedRuleLine), written)
        XCTAssertTrue(written.hasSuffix("## Out {id: out, gate}\nPublish it.\n"), written)
        _ = try await Self.typedRule(project, running, "drop_stage_note", stage: "draft")
        let dropped = try kept(postPath)
        XCTAssertFalse(dropped.contains("Ask the owner first."), dropped)
        XCTAssertTrue(dropped.contains("<!-- dismissed #1 2026-12-05 10:20 -->"), dropped)
        XCTAssertTrue(dropped.hasPrefix("# Post {sign: comment, colour: orange}\nAbout a post.\n"), dropped)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: Self.projectWorkflow(project))), Data(marked(addition).utf8))

        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let choice = await running.daemon.trackerWorkflow(project: project)
        _ = try await desk.applying(.setType(number: 1, type: .feature, workflow: choice))
        _ = try await Self.typedRule(project, running, stage: "build")
        let workflow = try kept(Self.projectWorkflow(project))
        XCTAssertTrue(
            workflow.hasPrefix(addition + "\n### Owner's notes\n" + Self.typedRuleLine), workflow)
        _ = try await Self.typedRule(project, running, "drop_stage_note", stage: "build")
        let gone = try kept(Self.projectWorkflow(project))
        XCTAssertFalse(gone.contains("Ask the owner first."), gone)
        XCTAssertTrue(gone.hasPrefix(addition), gone)
        await running.runtime.shutdown()
    }

    /// A digest over the post with no section of the stage: the stage is
    /// the post's, and so is the file its rule goes into.
    func testADigestsRuleGoesToThePostItLiesOver() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let digest = "<!-- saqlume-workflow: extends post -->\n# Digest\n"
        let digestKey = try XCTUnwrap(TrackerTypeKey(rawValue: "digest"))
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post digest"),
            types: ["post": TrackerTypedProject.postFile, "digest": digest], type: digestKey)

        let answer = try await Self.typedRule(project, running, stage: "draft")
        XCTAssertEqual(answer.payload["path"], .string(Self.typeFile(project, "post")))
        XCTAssertTrue(Self.read(Self.typeFile(project, "post"))?.contains(Self.typedRuleLine) ?? false)
        XCTAssertEqual(Self.read(Self.typeFile(project, "digest")), digest)
        let text = await running.daemon.trackerWorkflow(project: project).type(digestKey)?.cycle?.stage("draft")?.text
        XCTAssertTrue(text?.contains("- Ask the owner first.") ?? false, text ?? "")
        await running.runtime.shutdown()
    }

    /// A task whose type's file is broken goes by no cycle: its return
    /// takes no rule, as the desk refuses its stages.
    func testATaskOfABrokenTypeTakesNoRule() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post"),
            types: ["post": TrackerTypedProject.postFile], type: TrackerTypedProject.post)
        try TrackerTypedProject.brokenPost.write(
            toFile: Self.typeFile(project, "post"), atomically: true, encoding: .utf8)

        let refused = await Self.failureCode { try await Self.typedRule(project, running, stage: "draft") }
        XCTAssertEqual(refused, "tracker_type_unknown")
        XCTAssertEqual(Self.read(Self.typeFile(project, "post")), TrackerTypedProject.brokenPost)
        await running.runtime.shutdown()
    }
}

// MARK: - Offers to the owner (task 167)

extension TrackerRouteTests {
    /// offer_task through the helper: the holder offers, the answer names
    /// the offer and the open ones, set_task review and describe_tracker
    /// carry them; the owner's "a task for later" of an offer into another
    /// project makes the task there first, and the answer names it apart
    /// from the list's own project; one into this project makes it here.
    func testASessionOffersAndTheOwnerDecides() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let bare = try Self.projectPath()
        defer { Self.removeProject(bare) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        try await Self.trackerWithATask(other, running)
        try await Self.unmark(1, own, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)

        let offered = try await running.daemon.handle(
            try Self.agent(.offerTask, [
                "task": .number(1), "title": .string("Lib flips the arrow"),
                "text": .string("A bug of the library."), "project": .string(other),
                "verdict": .string("A defect of the library."), "recommend": .string("task"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(offered.type, "tracker_offered")
        XCTAssertEqual(offered.payload["number"], .number(1))
        XCTAssertEqual(offered.payload["offer"], .number(1))
        XCTAssertEqual(offered.payload["open_offers"], .array([.number(1)]))
        // This project's own path is no other project.
        let here = try await running.daemon.handle(
            try Self.agent(.offerTask, [
                "task": .number(1), "title": .string("Export drops the zone"),
                "text": .string("Not this task's work."), "project": .string(own),
                "verdict": .string("A defect."), "recommend": .string("task"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(here.payload["open_offers"], .array([.number(1), .number(2)]))
        let nowhere = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.offerTask, [
                    "task": .number(1), "title": .string("X"), "text": .string("Y."), "project": .string(bare),
                    "verdict": .string("A defect."), "recommend": .string("task"),
                ]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(nowhere, "tracker_missing")

        let review = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]), context: Self.sessionCaller)
        XCTAssertEqual(review.payload["open_offers"], .array([
            .object([
                "kind": .string("finding"), "number": .number(1), "title": .string("Lib flips the arrow"),
                "recommend": .string("task"), "verdict": .string("A defect of the library."),
            ]),
            .object([
                "kind": .string("finding"), "number": .number(2), "title": .string("Export drops the zone"),
                "recommend": .string("task"), "verdict": .string("A defect."),
            ]),
        ]))
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(described.payload["offers"], .array([
            .object([
                "kind": .string("finding"), "number": .number(1), "title": .string("Lib flips the arrow"),
                "state": .string("open"), "by": .string("tracker"), "project": .string(other),
                "recommend": .string("task"), "verdict": .string("A defect of the library."),
            ]),
            .object([
                "kind": .string("finding"), "number": .number(2), "title": .string("Export drops the zone"),
                "state": .string("open"), "by": .string("tracker"), "recommend": .string("task"),
                "verdict": .string("A defect."),
            ]),
        ]))

        let there = try await running.daemon.handle(
            try Self.change(own, [
                "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                "decision": .string("task"),
            ]),
            context: Self.windowCaller)
        XCTAssertEqual(there.payload["task"], .number(2))
        XCTAssertEqual(there.payload["task_project"], .string(other))
        XCTAssertEqual(there.payload["project"], .string(own), "the list's own project stays")
        let desks = await running.daemon.trackerState.desks
        let theirs = try XCTUnwrap(desks[other])
        let made = try await theirs.task(2)
        XCTAssertEqual(made.item.status, .deferred)
        XCTAssertEqual(made.item.title, "Lib flips the arrow")
        // The verdict goes into another project's task too (task 266).
        let body = made.body.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(
            ["Судья: A defect of the library.\n\nA bug of the library.",
             "Judge: A defect of the library.\n\nA bug of the library."].contains(body), body)
        XCTAssertEqual(
            made.entries.first?.text.trimmingCharacters(in: .newlines),
            "added from offer 1 of #1 in \(own) by the owner")

        let mine = try await running.daemon.handle(
            try Self.change(own, [
                "kind": .string("decide_offer"), "number": .number(1), "offer": .number(2),
                "decision": .string("task"),
            ]),
            context: Self.windowCaller)
        XCTAssertEqual(mine.payload["task"], .number(2))
        XCTAssertNil(mine.payload["task_project"])
        let decided = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        guard case let .array(offers)? = decided.payload["offers"] else { return XCTFail("no offers") }
        XCTAssertEqual(offers.map { $0.field("state") }, [.string("task"), .string("task")])
        XCTAssertEqual(offers.map { $0.field("task") }, [.number(2), .number(2)])
        let again = await Self.failureCode {
            try await running.daemon.handle(
                try Self.change(own, [
                    "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                    "decision": .string("drop"),
                ]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(again, "tracker_offer_decided")
        await running.runtime.shutdown()
    }

    /// The session's recommendation through the helper (task 185):
    /// describe_tracker's offers and set_task's open_offers name it, with
    /// its reason when there is one, and the judge's verdict (task 266).
    func testAnOffersRecommendationGoesBackToTheSession() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        try await Self.unmark(1, own, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        for fields: [String: JSONValue] in [
            ["title": .string("Old menus"), "recommend": .string("task"), "reason": .string("Not\nthis task's.")],
            ["title": .string("A typo"), "recommend": .string("fix")],
        ] {
            _ = try await running.daemon.handle(
                try Self.agent(.offerTask, fields.merging([
                    "task": .number(1), "text": .string("Why."), "verdict": .string("A defect."),
                ]) { $1 }),
                context: Self.sessionCaller)
        }

        let review = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]), context: Self.sessionCaller)
        XCTAssertEqual(review.payload["open_offers"], .array([
            .object([
                "kind": .string("finding"), "number": .number(1), "title": .string("Old menus"),
                "recommend": .string("task"), "reason": .string("Not this task's."), "verdict": .string("A defect."),
            ]),
            .object([
                "kind": .string("finding"), "number": .number(2), "title": .string("A typo"),
                "recommend": .string("fix"), "verdict": .string("A defect."),
            ]),
        ]))
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(described.payload["offers"], .array([
            .object([
                "kind": .string("finding"), "number": .number(1), "title": .string("Old menus"), "state": .string("open"),
                "by": .string("tracker"), "recommend": .string("task"), "reason": .string("Not this task's."),
                "verdict": .string("A defect."),
            ]),
            .object([
                "kind": .string("finding"), "number": .number(2), "title": .string("A typo"), "state": .string("open"),
                "by": .string("tracker"), "recommend": .string("fix"), "verdict": .string("A defect."),
            ]),
        ]))
        await running.runtime.shutdown()
    }

    /// An offer with no verdict of a judge, an empty one, or no decision the
    /// judge recommends, is refused in words that say how to get
    /// one, and nothing is written (the owner's word 2026-12-11, task 266).
    func testAnOfferWithNoVerdictIsRefused() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        try await Self.unmark(1, own, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)

        for fields: [String: JSONValue] in [
            [:],
            ["recommend": .string("task"), "reason": .string("Big.")],
            ["recommend": .string("task"), "verdict": .string(" ")],
            ["verdict": .string("A defect.")],
            ["verdict": .string("A defect."), "reason": .string("Big.")],
        ] {
            do {
                _ = try await running.daemon.handle(
                    try Self.agent(.offerTask, fields.merging([
                        "task": .number(1), "title": .string("X"), "text": .string("Why."),
                    ]) { $1 }),
                    context: Self.sessionCaller)
                XCTFail("offered: \(fields)")
            } catch let refusal as TrackerRefusal {
                XCTAssertEqual(refusal, .noVerdict, "\(fields)")
                XCTAssertEqual(refusal.routeFailureCode, "tracker_no_verdict")
                for word in ["describe_tracker", "fresh agent", "verdict", "at most 300 characters", "recommend"] {
                    XCTAssertTrue(refusal.routeFailureMessage.contains(word), word)
                }
            }
        }
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertNil(described.payload["offers"], "nothing was written")
        await running.runtime.shutdown()
    }

    /// An offer whose verdict or reason does not fit in one line is refused
    /// in words that name the field and its limit, not sent to find a judge
    /// it has already; a reason too long is refused even with no verdict, and
    /// nothing is written (codex review of task 266, finding 2).
    func testAnOfferWithALineTooLongIsRefusedByName() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(own, running)
        try await Self.unmark(1, own, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)

        let long = String(repeating: "a", count: 301)
        for (fields, field): ([String: JSONValue], String) in [
            (["recommend": .string("task"), "verdict": .string(long)], "verdict"),
            (["recommend": .string("task"), "verdict": .string("a\u{0}b")], "verdict"),
            (
                ["verdict": .string("A defect."), "recommend": .string("task"), "reason": .string(long)],
                "reason"
            ),
            (["recommend": .string("task"), "reason": .string(long)], "reason"),
        ] {
            do {
                _ = try await running.daemon.handle(
                    try Self.agent(.offerTask, fields.merging([
                        "task": .number(1), "title": .string("X"), "text": .string("Why."),
                    ]) { $1 }),
                    context: Self.sessionCaller)
                XCTFail("offered: \(fields)")
            } catch let refusal as TrackerRefusal {
                XCTAssertEqual(refusal, .offerLineUnfit(field), "\(fields)")
                XCTAssertEqual(refusal.routeFailureCode, "tracker_offer_line_unfit")
                let message = refusal.routeFailureMessage
                for word in ["The \(field) of an offer", "at most 300 characters", "offer_task again"] {
                    XCTAssertTrue(message.contains(word), "\(word): \(message)")
                }
                XCTAssertEqual(message.contains("leave reason out"), field == "reason", message)
                XCTAssertFalse(message.contains("fresh agent"), message)
            }
        }
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertNil(described.payload["offers"], "nothing was written")
        await running.runtime.shutdown()
    }

    /// The holder of task 1 of [project], `claude`, at work on it with
    /// offer 1 "Lib flips the arrow" into [into], or into this project when
    /// nil; its box emptied.
    private static func heldWithAnOffer(
        _ project: String, into: String?, _ running: RunningDaemon
    ) async throws {
        try await trackerWithATask(project, running)
        try await unmark(1, project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(try agent(.takeTask, ["task": .number(1)]), context: sessionCaller)
        var fields: [String: JSONValue] = [
            "task": .number(1), "title": .string("Lib flips the arrow"), "text": .string("A bug of the library."),
            "verdict": .string("A defect of the library."), "recommend": .string("task"),
        ]
        if let into { fields["project"] = .string(into) }
        _ = try await running.daemon.handle(try agent(.offerTask, fields), context: sessionCaller)
        _ = await notice(running)
    }

    /// set_offer through the helper (task 204): the owner said in words to
    /// make tasks of two offers. The session marks one with the task it
    /// added, and has the tracker make the other as the press does; the
    /// list names both tasks, and no third one is made.
    func testASessionMarksAnOfferAsATaskOnTheOwnersWord() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        _ = try await running.daemon.handle(
            try Self.agent(.offerTask, [
                "task": .number(1), "title": .string("Export drops the zone"), "text": .string("Not this task's."),
                "verdict": .string("A defect."), "recommend": .string("task"),
            ]),
            context: Self.sessionCaller)
        let setOffer = try XCTUnwrap(HelperRouteKind(rawValue: "set_offer"), "no set_offer route")
        let unsaid = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(setOffer, ["task": .number(1), "offer": .number(2), "quote": .string("заводи задачами")]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(unsaid, "tracker_owner_word")
        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("comment"), "number": .number(1), "text": .string("1 и 2 заводи задачами"),
            ]),
            context: Self.windowCaller)
        let added = try await running.daemon.handle(
            try Self.agent(.addTask, [
                "title": .string("Lib flips the arrow"), "deferred": .bool(true), "quote": .string("заводи задачами"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(added.payload["number"], .number(2))

        let linked = try await running.daemon.handle(
            try Self.agent(setOffer, [
                "task": .number(1), "offer": .number(1), "added": .number(2), "quote": .string("заводи задачами"),
            ]),
            context: Self.sessionCaller)
        XCTAssertEqual(linked.type, "tracker_offer")
        XCTAssertEqual(linked.payload["added"], .number(2))
        guard case let .array(left)? = linked.payload["open_offers"] else { return XCTFail("no open_offers") }
        XCTAssertEqual(left.map { $0.field("number") }, [.number(2)])
        let made = try await running.daemon.handle(
            try Self.agent(setOffer, ["task": .number(1), "offer": .number(2), "quote": .string("заводи задачами")]),
            context: Self.sessionCaller)
        XCTAssertEqual(made.payload["added"], .number(3))
        XCTAssertEqual(made.payload["open_offers"], .array([]))

        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        guard case let .array(offers)? = described.payload["offers"] else { return XCTFail("no offers") }
        XCTAssertEqual(offers.map { $0.field("state") }, [.string("task"), .string("task")])
        XCTAssertEqual(offers.map { $0.field("task") }, [.number(2), .number(3)])
        let desks = await running.daemon.trackerState.desks
        let index = await try XCTUnwrap(desks[project]).index()
        XCTAssertEqual(index.items.map(\.number).sorted(), [1, 2, 3], "no second task of an offer")
        let third = try await XCTUnwrap(desks[project]).task(3)
        XCTAssertEqual(third.item.status, .deferred)
        XCTAssertEqual(
            third.entries.first?.text.trimmingCharacters(in: .newlines), "added from offer 2 of #1 by the owner")
        let again = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(setOffer, [
                    "task": .number(1), "offer": .number(1), "added": .number(3), "quote": .string("заводи задачами"),
                ]),
                context: Self.sessionCaller)
        }
        XCTAssertEqual(again, "tracker_offer_decided")
        await running.runtime.shutdown()
    }

    /// «Fix it here» sent as the window sends it, with no `delivered`: the
    /// window types no decision into a console, so the helper leaves the
    /// holder its note, else the session would close the task with the
    /// finding unfixed (codex review of task 167, P1-1).
    func testFixItHereReachesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        // The window typed nothing, its console busy: the helper's note.
        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(told, Self.decided("task 1 \"Fix the login\"", "fix it in this task before you hand it over."))
        await running.runtime.shutdown()
    }

    /// A question through the helper (task 267): asked, carried by the
    /// handover, answered with no console to type into, so the holder gets
    /// a note that says what still waits; then the answer is read back.
    func testAQuestionIsAnsweredAndTheHolderHearsWhatStillWaits() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        for (question, optional) in [("Which look?", false), ("What name?", false), ("Show it?", true)] {
            let asked = try await running.daemon.handle(
                try Self.agent(.askOwner, [
                    "task": .number(1), "question": .string(question),
                    "options": .array([.string("Tabs"), .string("One list")]), "recommend": .number(1),
                    "optional": .bool(optional),
                    "verdict": .string("The owner's: the rules leave it open."),
                ]),
                context: Self.sessionCaller)
            XCTAssertEqual(asked.type, "tracker_asked")
        }
        // What still waits says what each is, as set_task's does (codex
        // review of task 267, finding 7).
        let withdrawn = try await running.daemon.handle(
            try Self.agent(.setQuestion, ["task": .number(1), "question": .number(4), "withdraw": .string("Later.")]),
            context: Self.sessionCaller)
        XCTAssertEqual(withdrawn.type, "tracker_question")
        guard case let .array(left)? = withdrawn.payload["open_offers"] else { return XCTFail("no open_offers") }
        XCTAssertEqual(left.map { $0.field("kind") }, [.string("finding"), .string("question"), .string("question")])
        XCTAssertEqual(left.map { $0.field("optional") }, [nil, .bool(false), .bool(false)])
        let mixed = try await running.daemon.handle(
            try Self.agent(.askOwner, [
                "task": .number(1), "question": .string("Now?"), "optional": .bool(true),
                "verdict": .string("The owner's."),
            ]),
            context: Self.sessionCaller)
        guard case let .array(waiting)? = mixed.payload["open_offers"] else { return XCTFail("no open_offers") }
        XCTAssertEqual(waiting.map { $0.field("optional") }, [nil, .bool(false), .bool(false), .bool(true)])
        _ = try await running.daemon.handle(
            try Self.agent(.setQuestion, ["task": .number(1), "question": .number(5), "withdraw": .string("Later.")]),
            context: Self.sessionCaller)
        let review = try await running.daemon.handle(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review")]), context: Self.sessionCaller)
        guard case let .array(open)? = review.payload["open_offers"] else { return XCTFail("no open_offers") }
        XCTAssertEqual(open.map { $0.field("kind") }, [.string("finding"), .string("question"), .string("question")])
        XCTAssertEqual(open.map { $0.field("optional") }, [nil, .bool(false), .bool(false)])

        func answer(_ offer: Double) async throws -> String? {
            _ = try await Self.owner(
                project, running,
                ["kind": .string("answer_question"), "number": .number(1), "offer": .number(offer), "option": .number(2)],
                delivered: false)
            return await Self.notice(running)
        }
        let first = try await answer(2)
        XCTAssertTrue(first?.contains("the owner answered question 2 of task 1 \"Fix the login\": \"One list\".") == true, first ?? "nil")
        XCTAssertTrue(first?.contains("Still waiting for an answer: 3;") == true, first ?? "nil")
        let last = try await answer(3)
        XCTAssertTrue(last?.contains("No other question waits for an answer.") == true, last ?? "nil")

        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        guard case let .array(offers)? = described.payload["offers"] else { return XCTFail("no offers") }
        XCTAssertEqual(offers.map { $0.field("number") }, [.number(1), .number(2), .number(3), .number(4), .number(5)])
        XCTAssertEqual(offers[3].field("state"), .string("withdrawn"))
        XCTAssertEqual(offers[1].field("answer"), .string("One list"))
        XCTAssertEqual(offers[1].field("state"), .string("answered"))
        XCTAssertNil(offers[1].field("optional"))
        await running.runtime.shutdown()
    }

    /// A question the owner deletes answers nothing: the holder, who may
    /// wait for it, is told (task 267).
    func testADeletedQuestionReachesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        _ = try await running.daemon.handle(
            try Self.agent(.askOwner, [
                "task": .number(1), "question": .string("Which?"), "verdict": .string("The owner's."),
            ]),
            context: Self.sessionCaller)
        let entries = TrackerFormat.parse(try Self.taskFile(project)).entries
        let place = try XCTUnwrap(entries.firstIndex { TrackerFormat.question(in: $0) != nil })

        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("delete_entry"), "number": .number(1), "entry": .number(Double(place)),
                "at": .string(entries[place].at), "author": .string("note"),
            ]),
            context: Self.windowCaller)

        let told = await Self.notice(running)
        XCTAssertTrue(told?.contains("the owner deleted question 2 of task 1") == true, told ?? "nil")
        await running.runtime.shutdown()
    }

    /// Every question goes to the owner judged, but the tracker's own
    /// whether to show the change (task 266): a question with no verdict,
    /// with options and no option the judge recommends, with a reason and no
    /// recommendation, or with a line too long is refused in words that say
    /// what to do, and nothing is written; `show` asks in the tracker's words.
    func testAQuestionGoesJudgedButTheShow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let options = JSONValue.array([.string("Tabs"), .string("List")])
        let long = String(repeating: "a", count: 301)
        for (fields, refused): ([String: JSONValue], TrackerRefusal) in [
            ([:], .questionNoVerdict),
            (["options": options, "recommend": .number(1)], .questionNoVerdict),
            (["options": options, "verdict": .string("V.")], .questionNoVerdict),
            (["options": options, "verdict": .string("V."), "recommend": .number(3)], .questionNoVerdict),
            (["verdict": .string("V."), "reason": .string("Why.")], .questionNoVerdict),
            (["verdict": .string(long)], .questionLineUnfit("verdict")),
            (["options": options, "verdict": .string("V."), "recommend": .number(1), "reason": .string(long)],
             .questionLineUnfit("reason")),
            (["show": .bool(true), "text": .string("Look.")], .questionShowAlone(["question", "text"])),
        ] {
            do {
                _ = try await running.daemon.handle(
                    try Self.agent(.askOwner, fields.merging(["task": .number(1), "question": .string("Which?")]) {
                        $1
                    }),
                    context: Self.sessionCaller)
                XCTFail("asked: \(fields)")
            } catch let refusal as TrackerRefusal {
                XCTAssertEqual(refusal, refused, "\(fields)")
                let message = refusal.routeFailureMessage
                XCTAssertTrue(message.contains("ask_owner") || message.contains("show"), message)
                XCTAssertFalse(message.contains("offer_task"), message)
                XCTAssertTrue(message.contains("the question was not asked"), message)
                XCTAssertNotNil(SaqlumeTools.advice(for: refusal.routeFailureCode), refusal.routeFailureCode)
            }
        }
        XCTAssertEqual(TrackerRefusal.questionNoVerdict.routeFailureCode, "tracker_question_no_verdict")
        XCTAssertTrue(TrackerRefusal.questionNoVerdict.routeFailureMessage.contains("fresh agent"))
        XCTAssertTrue(TrackerRefusal.questionNoVerdict.routeFailureMessage.contains("show: true"))
        XCTAssertFalse(SaqlumeTools.advice(for: "tracker_question_no_verdict")!.contains("offer_task"))
        let unwritten = TrackerFormat.parse(try Self.taskFile(project)).entries
        XCTAssertFalse(unwritten.contains { TrackerFormat.question(in: $0) != nil }, "nothing was written")

        _ = try await running.daemon.handle(
            try Self.agent(.askOwner, [
                "task": .number(1), "question": .string("Which?"), "options": options, "recommend": .number(2),
                "reason": .string("Less."), "verdict": .string("The owner's: the rules leave it open."),
            ]),
            context: Self.sessionCaller)
        let shown = try await running.daemon.handle(
            try Self.agent(.askOwner, ["task": .number(1), "show": .bool(true)]), context: Self.sessionCaller)
        XCTAssertEqual(shown.payload["question"], .number(3))
        let described = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        guard case let .array(offers)? = described.payload["offers"] else { return XCTFail("no offers") }
        XCTAssertEqual(offers[1].field("verdict"), .string("The owner's: the rules leave it open."))
        XCTAssertEqual(offers[1].field("recommend"), .number(2))
        XCTAssertEqual(offers[1].field("optional"), .bool(false))
        XCTAssertEqual(offers[2].field("title"), .string("Show the change in the window?"))
        XCTAssertEqual(offers[2].field("options"), .array([.string("Show"), .string("Not now")]))
        XCTAssertEqual(offers[2].field("optional"), .bool(true))
        XCTAssertNil(offers[2].field("verdict"))
        await running.runtime.shutdown()
    }

    /// A fix the window typed into the holder's console, which wakes it
    /// waiting, leaves no second word of it in the notes (task 167, the
    /// trial of the review's fixes: a note alone woke no session).
    func testFixItHereTypedLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        _ = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix")],
            typing: "claude \(Self.claudeSession)")

        let told = await Self.notice(running)
        XCTAssertNil(told)
        await running.runtime.shutdown()
    }

    /// take_task answers the item's offers and where each stands, as
    /// describe_tracker does: a session taking a task hears of a fix the
    /// owner wants in it (codex review of task 167, round 2, P2-5).
    func testTakeTaskAnswersTheOffersAndTheirStates() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        _ = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix")],
            typing: "claude \(Self.claudeSession)")

        let taken = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(taken.payload["offers"], .array([
            .object([
                "kind": .string("finding"), "number": .number(1), "title": .string("Lib flips the arrow"),
                "state": .string("fix"), "by": .string("tracker"), "recommend": .string("task"),
                "verdict": .string("A defect of the library."),
            ]),
        ]))
        XCTAssertNil(taken.payload["open_offers"])
        await running.runtime.shutdown()
    }

    /// A fix git did not commit stands on the disk: the window, refused,
    /// types nothing, and a press again is refused as decided, so the
    /// helper tells the holder (codex review of task 167, round 2, P2-4).
    func testAFixGitDidNotCommitReachesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }
        let fix: [String: JSONValue] = [
            "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix"),
        ]

        let code = await Self.failureCode {
            try await Self.owner(project, running, fix, typing: "claude \(Self.claudeSession)")
        }
        XCTAssertEqual(code, "tracker_git_failed")
        let told = await Self.notice(running)
        XCTAssertEqual(told, Self.decided("task 1 \"Fix the login\"", "fix it in this task before you hand it over."))
        let again = await Self.failureCode {
            try await Self.owner(project, running, fix, typing: "claude \(Self.claudeSession)")
        }
        XCTAssertEqual(again, "tracker_offer_decided")
        let none = await Self.notice(running)
        XCTAssertNil(none, "the holder hears of it once")
        await running.runtime.shutdown()
    }

    /// A task for later git did not commit keeps the task it made: the
    /// decision stands on the disk naming it, the holder hears of that very
    /// task once, and a press again makes none (codex review of task 181).
    func testATaskForLaterGitDidNotCommitKeepsItsTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }
        let later: [String: JSONValue] = [
            "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task"),
        ]

        let code = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }
        XCTAssertEqual(code, "tracker_git_failed")
        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided(
                "task 1 \"Fix the login\"",
                "a task for later, #2. Nothing to do here: it no longer holds the task open."))
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let made = try await desk.task(2)
        XCTAssertEqual(made.item.status, .deferred, "the task the decision names stands")
        let again = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }
        XCTAssertEqual(again, "tracker_offer_decided")
        let none = await Self.notice(running)
        XCTAssertNil(none, "the holder hears of it once")
        await running.runtime.shutdown()
    }

    /// A task for later whose decision could not be written leaves no task
    /// behind: the offer stays open, and a press again makes one task, at
    /// the next number, the one taken skipped (codex review of task 181,
    /// round 2).
    func testATaskForLaterNotWrittenLeavesNoTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let folder = try await desk.task(1).folder
        XCTAssertEqual(chmod(folder, 0o555), 0)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        let later: [String: JSONValue] = [
            "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task"),
        ]

        let code = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }

        XCTAssertEqual(code, "tracker_write_failed")
        let lost = await desk.index().item(2)
        XCTAssertNil(lost, "the task its decision does not name is taken back")
        XCTAssertEqual(chmod(folder, 0o755), 0)
        let answer = try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        XCTAssertEqual(answer.payload["task"], .number(3))
        let index = await desk.index()
        XCTAssertEqual(index.items.filter { $0.status == .deferred }.map(\.number), [3])
        await running.runtime.shutdown()
    }

    /// A task for later whose item's folder was renamed while the desk made
    /// the task: the decision is not written, and the task is taken back
    /// all the same (codex review of task 181, round 3).
    func testATaskForLaterWhoseItemMovedLeavesNoTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let source = try await desk.task(1).folder
        let renamed = (source as NSString).deletingLastPathComponent + "/1-renamed"
        await desk.setHooks(TrackerDesk.Hooks(beforeCommit: { _, folder in
            guard !source.hasSuffix("/" + folder), FileManager.default.fileExists(atPath: source) else { return }
            try? FileManager.default.moveItem(atPath: source, toPath: renamed)
        }))
        let later: [String: JSONValue] = [
            "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task"),
        ]

        let code = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }

        XCTAssertEqual(code, "tracker_write_failed")
        await desk.setHooks(TrackerDesk.Hooks())
        let lost = await desk.index().item(2)
        XCTAssertNil(lost, "the task its decision does not name is taken back")
        let answer = try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        XCTAssertEqual(answer.payload["task"], .number(3))
        let index = await desk.index()
        XCTAssertEqual(index.items.filter { $0.status == .deferred }.map(\.number), [3])
        await running.runtime.shutdown()
    }

    /// A task for later whose decision was written, the waking of a task
    /// waiting after it failing: the decision and the task it names stay
    /// together (codex review of task 181, rounds 3 and 4).
    func testATaskForLaterWhoseWakingFailedKeepsItsTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        _ = try await desk.apply(.addTask(epic: nil, title: "Waits", body: nil, after: nil))
        _ = try await desk.apply(.addTask(epic: nil, title: "Waited for", body: nil, after: nil))
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
        let waiting = try await desk.task(2).folder
        let waitedFor = try await desk.task(3).folder
        let decided = try await desk.task(1).folder
        await desk.setHooks(TrackerDesk.Hooks(beforeCommit: { _, folder in
            // The new task's file comes first: the task waited for goes,
            // and the waiting one cannot be written.
            guard !decided.hasSuffix("/" + folder), !waiting.hasSuffix("/" + folder),
                  FileManager.default.fileExists(atPath: waitedFor)
            else { return }
            try? FileManager.default.removeItem(atPath: waitedFor)
            chmod(waiting, 0o555)
        }))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: waiting) }
        let later: [String: JSONValue] = [
            "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task"),
        ]

        let code = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }

        XCTAssertEqual(code, "tracker_write_failed")
        await desk.setHooks(TrackerDesk.Hooks())
        XCTAssertEqual(chmod(waiting, 0o755), 0)
        let made = try await desk.task(4)
        XCTAssertEqual(made.item.status, .deferred)
        let again = await Self.failureCode {
            try await Self.owner(project, running, later, typing: "claude \(Self.claudeSession)")
        }
        XCTAssertEqual(again, "tracker_offer_decided")
        await running.runtime.shutdown()
    }

    /// A decision is told to whoever holds the item once it is decided: the
    /// holder let go of it while the desk wrote, and the epic's lead hears
    /// it, named for the window (codex review of task 181, round 2).
    func testADecisionGoesToTheLeadWhenTheHolderLetGoMeanwhile() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        let fresh = TrackerAgent(holder: "claude fresh-id", author: "session fresh")
        _ = try await desk.apply(.agentStatus(number: 2, by: fresh, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentOffer(number: 2, by: fresh, title: "Receipts", text: "Not this task's."))
        _ = await Self.notice(running)
        let card = try await desk.task(2).folder + "/task.md"
        let source = try await desk.task(2).folder
        await desk.setHooks(TrackerDesk.Hooks(beforeCommit: { _, folder in
            // The new task's file comes first: the holder lets go of the
            // task then, from outside.
            guard !source.hasSuffix("/" + folder),
                  let text = try? String(contentsOfFile: card, encoding: .utf8),
                  text.contains("session: claude fresh-id")
            else { return }
            let freed = text.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.hasPrefix("session: ") }.joined(separator: "\n")
            try? freed.write(toFile: card, atomically: true, encoding: .utf8)
        }))

        let answer = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(2), "offer": .number(1), "decision": .string("task")],
            typing: "claude fresh-id")

        let freed = try await desk.task(2).item.session
        XCTAssertNil(freed, "the holder let go of it")
        XCTAssertEqual(answer.payload["recipient"], .string("claude \(Self.claudeSession)"))
        let lead = await Self.notice(running)
        XCTAssertEqual(
            lead,
            "Saqlume: the owner decided offer 1 of task 2 \"Refunds\": "
                + "a task for later, #3. Nothing to do here: it no longer holds the task open.")
        let holder = await Self.notice(running, session: "fresh-id")
        XCTAssertNil(holder)
        await running.runtime.shutdown()
    }

    /// A drop git did not commit reaches the holder the window types into,
    /// one the helper's registry has not heard of yet, and not the epic's
    /// lead (codex review of task 181).
    func testADropGitDidNotCommitReachesTheHolderTheWindowTypesInto() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        let fresh = TrackerAgent(holder: "claude fresh-id", author: "session fresh")
        _ = try await desk.apply(.agentStatus(number: 2, by: fresh, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentOffer(number: 2, by: fresh, title: "Receipts", text: "Not this task's."))
        _ = await Self.notice(running)
        let lock = project + "/.tracker/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }

        let code = await Self.failureCode {
            try await Self.owner(
                project, running,
                [
                    "kind": .string("decide_offer"), "number": .number(2), "offer": .number(1),
                    "decision": .string("drop"),
                ],
                typing: "claude fresh-id")
        }

        XCTAssertEqual(code, "tracker_git_failed")
        let holder = await Self.notice(running, session: "fresh-id")
        XCTAssertEqual(
            holder,
            "Saqlume: the owner decided offer 1 of task 2 \"Refunds\": "
                + "dropped. Nothing to do here: it no longer holds the task open.")
        let lead = await Self.notice(running)
        XCTAssertNil(lead)
        await running.runtime.shutdown()
    }

    /// A fix of an epic's own offer is said of the epic, to its lead (codex
    /// review of task 167, round 2, P3-1).
    func testFixItHereOnAnEpicSaysTheEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(1)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.offerTask, [
                "epic": .number(1), "title": .string("Receipts round"), "text": .string("Not this epic's work."),
                "verdict": .string("A defect."), "recommend": .string("task"),
            ]),
            context: Self.sessionCaller)
        _ = await Self.notice(running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(told, Self.decided("epic 1 \"Payments\"", "fix it in this epic before you hand it over."))
        await running.runtime.shutdown()
    }

    /// A fix sent as a window from before fix was typed sends it, naming no
    /// console and saying nothing of delivery, still reaches the holder as
    /// the helper's note (codex review of task 167, round 2, P2-3).
    func testFixItHereFromAnOlderWindowLeavesTheNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("fix")],
            delivered: nil)

        let told = await Self.notice(running)
        XCTAssertEqual(told, Self.decided("task 1 \"Fix the login\"", "fix it in this task before you hand it over."))
        await running.runtime.shutdown()
    }

    /// The note the holder of [item] hears of the owner's decision on its
    /// offer 1: [what] (task 181).
    private static func decided(_ item: String, _ what: String) -> String {
        "Saqlume: the owner decided offer 1 of \(item): \(what)"
    }

    /// «A task for later» reaches the holder with the task it made: the
    /// session would else answer from the offers it heard of when it handed
    /// the task over, and tell the owner the task cannot close (task 181).
    func testATaskForLaterReachesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided(
                "task 1 \"Fix the login\"",
                "a task for later, #2. Nothing to do here: it no longer holds the task open."))
        await running.runtime.shutdown()
    }

    /// A task for later made in another project is named with that project
    /// (task 181).
    func testATaskForLaterInAnotherProjectNamesIt() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, running)
        try await Self.heldWithAnOffer(own, into: other, running)

        try await Self.owner(
            own, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided(
                "task 1 \"Fix the login\"",
                "a task for later, #2 in \(other). Nothing to do here: it no longer holds the task open."))
        await running.runtime.shutdown()
    }

    /// A drop reaches the holder: nothing is left to do of it (task 181).
    func testADropReachesTheHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("drop")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided("task 1 \"Fix the login\"", "dropped. Nothing to do here: it no longer holds the task open."))
        await running.runtime.shutdown()
    }

    /// The answer to a decision says whether its holder got the note: one
    /// the helper does not know yet got none, and the window, told so,
    /// types it into the holder it sees (codex review of task 181, round 3).
    func testADecisionsAnswerSaysWhetherItsNoteWasLeft() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let fresh = TrackerAgent(holder: "claude fresh-id", author: "session fresh")
        _ = try await desk.apply(.agentStatus(number: 2, by: fresh, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentOffer(number: 2, by: fresh, title: "Receipts", text: "Not this task's."))
        _ = try await desk.apply(.agentOffer(number: 2, by: fresh, title: "Refunds UI", text: "Later."))
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        func decide(_ offer: Int) async throws -> HelperRouteResponse {
            try await running.daemon.handle(
                try Self.change(project, [
                    "kind": .string("decide_offer"), "number": .number(2), "offer": .number(Double(offer)),
                    "decision": .string("drop"), "delivered": .bool(false),
                ]),
                context: Self.windowCaller)
        }

        // The holder unknown to the helper, the epic's lead live: the lead.
        let toLead = try await decide(1)
        XCTAssertEqual(toLead.payload["noted"], .bool(true))
        let lead = await Self.notice(running)
        XCTAssertNotNil(lead)
        // Nobody the helper knows: no note, and the answer says so.
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .open, slug: nil, expecting: nil
        ))
        let toNobody = try await decide(2)
        XCTAssertEqual(toNobody.payload["noted"], .bool(false))
        let none = await Self.notice(running, session: "fresh-id")
        XCTAssertNil(none)
        await running.runtime.shutdown()
    }

    /// A decision's note the box would not take is no note: the answer says
    /// none was left and names no recipient (codex review of task 181,
    /// round 4).
    func testADecisionsNoteTheBoxRefusedIsNotSaidLeft() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)
        let noticeBox = await running.daemon.trackerNoticeBox
        let box = try XCTUnwrap(noticeBox).directory.path
        try FileManager.default.createDirectory(atPath: box, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(box, 0o555), 0)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box) }

        let answer = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                "decision": .string("fix"), "delivered": .bool(false),
            ]),
            context: Self.windowCaller)

        XCTAssertEqual(answer.payload["noted"], .bool(false))
        XCTAssertNil(answer.payload["recipient"])
        await running.runtime.shutdown()
    }

    /// A decision's note for the task's holder the box would not take, the
    /// window typing into the epic's lead: the answer names the holder it
    /// was for, and no recipient (codex review of task 181, round 5).
    func testADecisionsNoteTheBoxRefusedNamesItsHolder() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await desk.apply(.agentStatus(
            number: 1, by: Self.leadAgent, status: .working, slug: nil, expecting: nil
        ))
        let second = TrackerAgent(holder: "claude \(Self.secondSession)", author: "session second")
        _ = try await desk.apply(.agentStatus(number: 2, by: second, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentOffer(number: 2, by: second, title: "Receipts", text: "Not this task's."))
        _ = await Self.notice(running, session: Self.secondSession)
        let noticeBox = await running.daemon.trackerNoticeBox
        let box = try XCTUnwrap(noticeBox).directory.path
        try FileManager.default.createDirectory(atPath: box, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(box, 0o555), 0)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box) }

        let answer = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(2), "offer": .number(1), "decision": .string("fix")],
            typing: "claude \(Self.claudeSession)")

        XCTAssertEqual(answer.payload["noted"], .bool(false))
        XCTAssertNil(answer.payload["recipient"])
        XCTAssertEqual(answer.payload["note_for"], .string("claude \(Self.secondSession)"))

        // The holder went on after `/clear` before the desk heard of it: the
        // answer names the holder as the desk has it, and the window finds
        // its console by the process the list names (round 6; task 179).
        await running.daemon.handNotices(vendor: .claude, from: Self.secondSession, to: "cleared-id")
        _ = try await desk.apply(.agentOffer(number: 2, by: second, title: "Refunds UI", text: "Later."))
        let afterClear = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(2), "offer": .number(2), "decision": .string("fix")],
            typing: "claude \(Self.claudeSession)")
        XCTAssertEqual(afterClear.payload["note_for"], .string("claude \(Self.secondSession)"))
        await running.runtime.shutdown()
    }

    /// A drop the window typed into the holder's console leaves no second
    /// word of it in the notes (task 181).
    func testADropTypedLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        _ = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("drop")],
            typing: "claude \(Self.claudeSession)")

        let told = await Self.notice(running)
        XCTAssertNil(told)
        await running.runtime.shutdown()
    }

    /// A task for later the window typed into the holder's console leaves
    /// no second word of it in the notes (codex review of task 181).
    func testATaskForLaterTypedLeavesNoNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        let answer = try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task")],
            typing: "claude \(Self.claudeSession)")

        XCTAssertEqual(answer.payload["task"], .number(2))
        let told = await Self.notice(running)
        XCTAssertNil(told)
        await running.runtime.shutdown()
    }

    /// A drop sent as a window from before every decision was typed sends
    /// it, naming no console and saying nothing of delivery, reaches the
    /// holder as the helper's note (task 181).
    func testADropFromAnOlderWindowLeavesTheNote() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.heldWithAnOffer(project, into: nil, running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("drop")],
            delivered: nil)

        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided("task 1 \"Fix the login\"", "dropped. Nothing to do here: it no longer holds the task open."))
        await running.runtime.shutdown()
    }

    /// A task for later of an epic's own offer is said of the epic, to its
    /// lead (task 181).
    func testATaskForLaterOnAnEpicSaysTheEpic() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(1)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.offerTask, [
                "epic": .number(1), "title": .string("Receipts round"), "text": .string("Not this epic's work."),
                "verdict": .string("A defect."), "recommend": .string("task"),
            ]),
            context: Self.sessionCaller)
        _ = await Self.notice(running)

        try await Self.owner(
            project, running,
            ["kind": .string("decide_offer"), "number": .number(1), "offer": .number(1), "decision": .string("task")],
            delivered: false)

        let told = await Self.notice(running)
        XCTAssertEqual(
            told,
            Self.decided(
                "epic 1 \"Payments\"", "a task for later, #3. Nothing to do here: it no longer holds the epic open."))
        await running.runtime.shutdown()
    }

    /// A second press on an offer while the first decides it is refused as
    /// decided, and makes no second task in the other project (codex review
    /// of task 167, P3-2).
    func testASecondDecisionMeanwhileIsRefused() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, running)
        try await Self.heldWithAnOffer(own, into: other, running)
        let daemon = running.daemon
        let second = Recorded()
        await daemon.setBeforeOwnersChange {
            await daemon.setBeforeOwnersChange(nil)
            let code = await Self.failureCode {
                try await daemon.handle(
                    try Self.change(own, [
                        "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                        "decision": .string("drop"),
                    ]),
                    context: Self.windowCaller)
            }
            await second.set(code)
        }

        let first = try await daemon.handle(
            try Self.change(own, [
                "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                "decision": .string("task"),
            ]),
            context: Self.windowCaller)

        let refused = await second.value
        XCTAssertEqual(refused, "tracker_offer_decided")
        XCTAssertEqual(first.payload["task"], .number(2))
        let desks = await daemon.trackerState.desks
        let theirs = try XCTUnwrap(desks[other])
        let index = await theirs.index()
        XCTAssertEqual(index.items.map(\.number), [1, 2], "one task made there")
        let mine = try XCTUnwrap(desks[own])
        let view = try await mine.task(1)
        XCTAssertEqual(TrackerFormat.parse(try Self.taskFile(own)).offers, [1: .task])
        XCTAssertEqual(
            view.entries.last?.text.trimmingCharacters(in: .whitespacesAndNewlines),
            "offer 1 decided by the owner: task #2 in \(other)")
        // Free again once the first is done: the next press meets the
        // decision itself.
        let after = await Self.failureCode {
            try await daemon.handle(
                try Self.change(own, [
                    "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                    "decision": .string("drop"),
                ]),
                context: Self.windowCaller)
        }
        XCTAssertEqual(after, "tracker_offer_decided")
        let decidingOffers = await daemon.trackerState.decidingOffers
        XCTAssertTrue(decidingOffers.isEmpty)
        await running.runtime.shutdown()
    }

    /// The task another project got of an offer whose decision here was
    /// then refused says so in its feed: no task stands there without a
    /// word of why nothing names it (codex review of task 167, P3-2).
    func testATaskMadeElsewhereHearsItsDecisionWasRefused() async throws {
        let own = try Self.projectPath()
        defer { Self.removeProject(own) }
        let other = try Self.projectPath()
        defer { Self.removeProject(other) }
        let (fixture, running) = try await Self.start(agentCwd: own)
        defer { fixture.remove() }
        try await Self.trackerWithATask(other, running)
        try await Self.heldWithAnOffer(own, into: other, running)
        let daemon = running.daemon
        let desks = await daemon.trackerState.desks
        let mine = try XCTUnwrap(desks[own])
        // The offer is dropped meanwhile by a way the lock does not hold,
        // as a delete of its note drops it: the decision here is refused.
        await daemon.setAfterOfferedTask {
            await daemon.setAfterOfferedTask(nil)
            do { _ = try await mine.apply(.decideOffer(number: 1, offer: 1, decision: .drop)) }
            catch { XCTFail(String(describing: error)) }
        }

        let refused = await Self.failureCode {
            try await daemon.handle(
                try Self.change(own, [
                    "kind": .string("decide_offer"), "number": .number(1), "offer": .number(1),
                    "decision": .string("task"),
                ]),
                context: Self.windowCaller)
        }

        XCTAssertEqual(refused, "tracker_offer_decided")
        let theirs = try XCTUnwrap(desks[other])
        let made = try await theirs.task(2)
        XCTAssertEqual(
            made.entries.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) },
            [
                "added from offer 1 of #1 in \(own) by the owner",
                "offer 1 of #1 in \(own) was not decided: Offer 1 of item 1 is decided already: "
                    + "the owner's decision stands.",
            ])
        await running.runtime.shutdown()
    }
}

/// What a step of a test's hook got, for the case to read after.
private actor Recorded {
    private(set) var value: String?
    func set(_ value: String?) { self.value = value }
}

// MARK: A close event while a session goes by two ids (task 173)

extension TrackerRouteTests {
    /// Task 173, codex review finding 1: the session leads epic 3 under its
    /// old id and takes task 2 under the new one while the cycle has named
    /// the new id and the desk not followed yet. The owner drops task 2, and
    /// the event names the epic: one session by two ids.
    func testACloseEventNamesWorkHeldUnderTheOldIdOfAClearedSession() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(3)]), context: Self.sessionCaller)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        defer { gate.open.signal() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async { gate.entered.wait(); listing.resume() }
        }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(2)]), context: Self.sessionCaller)
        let oldLead = try await desk.holder(of: 3)
        let newHolder = try await desk.holder(of: 2)
        XCTAssertEqual(oldLead, "claude \(Self.claudeSession)")
        XCTAssertEqual(newHolder, "claude \(cleared)")
        // describe_tracker marks both as the caller's, whichever id each
        // was written by (codex review round 2).
        let mine6 = try await Self.yours(running)
        XCTAssertEqual(mine6, [2, 3])

        _ = try await running.daemon.trackerChange(
            project: project, change: .setStatus(number: 2, status: .dropped), context: Self.windowCaller)
        let events = await desk.lastEvents
        gate.open.signal()
        await cycle.value
        let event = try XCTUnwrap(events.first { $0.number == 2 })
        XCTAssertEqual(event.session, "claude \(cleared)")
        XCTAssertTrue(event.text.contains("You still have other work here: epic 3 \"Receipts\"."), event.text)
        await running.runtime.shutdown()
    }

    /// Task 173, codex review, a finding older than it: a `/clear` handed
    /// on while `set_task done` was on its way leaves the answer to the
    /// caller, which carries its event as `event_text`.
    func testSetTaskDoneAnswersWithItsEventAcrossAHandOver() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.writeWorkflow(Self.projectWorkflow, into: project)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        for stage in ["look", "ship"] {
            _ = try await Self.ask(running, .setStage, ["task": .number(1), "stage": .string(stage)])
        }
        _ = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("review")])
        let file = project + "/.tracker/1-fix-the-login/task.md"
        let wait = TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8)).wait
        _ = try await running.daemon.trackerChange(
            project: project, change: .acceptStage(number: 1, stage: "ship", since: wait, workflow: nil),
            context: Self.windowCaller)
        _ = await Self.notice(running)

        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let daemon = running.daemon
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        await daemon.setBeforeAgentWrite {
            await daemon.setBeforeAgentWrite(nil)
            fixture.sessionMetadataNow.set(
                AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
            await daemon.runSamplingCycle()
        }
        let closed = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("done")])
        XCTAssertEqual(closed.payload["archived"], .bool(true))
        // The answer is the caller's, under the id it called by: the holder
        // is its process's under either id (task 179).
        let events = await desk.lastEvents
        XCTAssertEqual(events.first?.session, "claude \(Self.claudeSession)")
        XCTAssertTrue(
            closed.payload["event_text"]?.text?.contains("PROJECT-DONE") == true,
            "payload \(closed.payload); events \(events)")
        await running.runtime.shutdown()
    }
}

extension TrackerRouteTests {
    /// The numbers `describe_tracker` marks `yours` for the session caller.
    fileprivate static func yours(_ running: RunningDaemon) async throws -> [Int] {
        let list = try await running.daemon.handle(try describe([:]), context: sessionCaller)
        guard case let .array(items)? = list.payload["items"] else { return [] }
        return items.compactMap { row -> Int? in
            guard case let .object(fields) = row, fields["yours"] == .bool(true),
                case let .number(number)? = fields["number"]
            else { return nil }
            return Int(number)
        }.sorted()
    }

    /// Task 173: the list marks the caller's own open work, and no other
    /// session's, nor a task the owner let go.
    func testDescribeTrackerMarksTheCallersOwnWork() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(2)])
        _ = try await Self.ask(running, .takeTask, ["epic": .number(3)])
        _ = try await Self.ask(running, .takeTask, ["task": .number(4)])
        let mine9 = try await Self.yours(running)
        XCTAssertEqual(mine9, [2, 3, 4])
        _ = try await running.daemon.trackerChange(
            project: project, change: .setStatus(number: 4, status: .open), context: Self.windowCaller)
        let mine6 = try await Self.yours(running)
        XCTAssertEqual(mine6, [2, 3])
        _ = try await running.daemon.trackerChange(
            project: project, change: .setStatus(number: 2, status: .dropped), context: Self.windowCaller)
        let mine3 = try await Self.yours(running)
        XCTAssertEqual(mine3, [3])
        _ = desk
        await running.runtime.shutdown()
    }

    /// Task 173, codex review round 2: the event goes to the old id while
    /// the epic is taken under the new one the cycle names; it is named all
    /// the same (`goesOn` the other way round).
    func testACloseEventToTheOldIdNamesWorkTakenUnderTheNewOne() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(2)])
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6e"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: cleared), pid: 4_141)
        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        defer { gate.open.signal() }
        let entered = await Self.entered(gate.entered)
        XCTAssertTrue(entered)
        for _ in 0..<400 where registry.goesOn(Self.claudeSession) != cleared {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(registry.goesOn(Self.claudeSession), cleared)
        _ = try await Self.ask(running, .takeTask, ["epic": .number(3)])
        _ = try await running.daemon.trackerChange(
            project: project, change: .setStatus(number: 2, status: .dropped), context: Self.windowCaller)
        let events = await desk.lastEvents
        gate.open.signal()
        await cycle.value
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(event.session, "claude \(Self.claudeSession)")
        XCTAssertTrue(event.text.contains("You still have other work here: epic 3 \"Receipts\"."), event.text)
        await running.runtime.shutdown()
    }

    /// Task 173, codex review round 2: a Codex window's old and new threads
    /// after `/new` are one session's work (`onOneWindow`); another window's
    /// thread is not.
    func testACloseEventJoinsTheThreadsOfOneCodexWindowOnly() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running, epic) = try await Self.startOntoTheSharedServer(project, hooks: true)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Stranger Work")]),
            context: Self.windowCaller)
        _ = try await Self.ask(running, .takeTask, ["task": .number(3)])
        fixture.sessionMetadataNow.set(loaded: [
            Self.loaded(Self.oldThread, project, ago: 300), Self.loaded(Self.newThread, project, ago: 30),
        ])
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)], as: Self.codexCaller(Self.newThread))
        _ = try await running.daemon.trackerChange(
            project: project, change: .setStatus(number: 1, status: .dropped), context: Self.windowCaller)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let events = await desk.lastEvents
        let event = try XCTUnwrap(events.first { $0.number == 1 })
        XCTAssertEqual(event.session, "codex \(Self.newThread)")
        XCTAssertTrue(event.text.contains("You still have other work here: epic \(epic) \"Auth\"."), event.text)
        XCTAssertFalse(event.text.contains("Stranger Work"), event.text)

        let registry = LiveStopSessionRegistry()
        registry.replace(
            with: [],
            shape: ProcessTreeShape(
                rootByThread: ["a": Self.codexWindow.identity, "b": Self.secondAgent.identity]))
        XCTAssertFalse(LiveHelperDaemon.trackerSameSession("codex a", "codex b", in: registry))
        await running.runtime.shutdown()
    }
}

extension TrackerRouteTests {
    // Task 173, codex review round 3: who the list is for, and one moment.
    private static func marked(_ rows: [[String: JSONValue]]) -> [Int] {
        rows.compactMap { row in
            guard row["yours"] == .bool(true), case let .number(n)? = row["number"] else { return nil }
            return Int(n)
        }.sorted()
    }

    func testDescribeTrackerNamesTheCallerOnlyWhenItKnowsIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let owner = Self.process(pid: 7171, parentPID: 1, path: DaemonFixture.windowPath, basename: "saqlume", cwd: project)
        let outside = Self.process(pid: 5001, parentPID: 1, path: "/bin/zsh", basename: "zsh", cwd: project)
        let agent = Self.process(pid: 4141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude", cwd: project)
        let script = Self.process(pid: 4142, parentPID: 4141, path: "/usr/bin/python3", basename: "python3", cwd: project)
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[owner, outside, agent, script]])
        defer { fixture.remove() }
        fixture.sessionMetadataByPID = [4141: AgentSessionMetadata(name: "tracker", reportedState: nil, sessionID: Self.claudeSession)]
        let running = try await fixture.start()
        _ = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        try await Self.owner(project, running, ["kind": .string("add_epic"), "title": .string("Epic")], delivered: nil)
        try await Self.owner(project, running, ["kind": .string("add_task"), "epic": .number(4), "title": .string("Child")], delivered: nil)
        _ = try await Self.ask(running, .takeTask, ["epic": .number(4)])
        try await Self.owner(project, running, ["kind": .string("set_status"), "number": .number(5), "status": .string("working")], delivered: nil)
        let leadStep = try await Self.ask(running, .setStage, ["task": .number(5), "stage": .string("requirements")])
        XCTAssertEqual(leadStep.payload["stage"], .string("requirements"))
        for (who, context, expected) in [("lead", Self.sessionCaller, [3, 4]), ("window", Self.windowCaller, []), ("outside", RequestContext(callerIdentity: outside.identity), [])] {
            let overview = try await running.daemon.handle(try Self.describe([:]), context: context)
            let rows = try Self.items(overview)
            XCTAssertEqual(overview.type, "tracker_overview")
            XCTAssertEqual(rows.count, 3)
            XCTAssertEqual(Self.marked(rows), expected)
            if expected.isEmpty { XCTAssertTrue(rows.allSatisfy { $0["yours"] == nil }) }
            XCTAssertEqual(overview.payload["you"], who == "lead" ? .string("claude \(Self.claudeSession)") : nil)
        }
        _ = try await running.daemon.handle(.updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: Self.windowCaller)
        let off = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)
        let rows = try Self.items(off)
        let held = rows.filter { $0["session"] == .string("claude \(Self.claudeSession)") }
        XCTAssertEqual(held.count, 2)
        XCTAssertEqual(Self.marked(rows), [])
        XCTAssertNil(off.payload["you"])
        await running.runtime.shutdown()
    }

    func testDescribeTrackerMarksTheListItShows() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.twoEpics(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(2)])
        let first = fixture.processProvider.holdNextScan()
        let daemon = running.daemon
        let context = Self.sessionCaller
        let request = try Self.describe([:])
        let reading = Task { try await daemon.handle(request, context: context) }
        defer { first.open.signal() }
        guard await Self.entered(first.entered) else { return XCTFail("folder scan missing") }
        let second = fixture.processProvider.holdNextScan()
        defer { second.open.signal() }
        first.open.signal()
        guard await Self.entered(second.entered) else { return XCTFail("identity scan missing") }
        let held = TrackerAgent(holder: "claude \(Self.claudeSession)", author: "session tracker")
        _ = try await desk.apply(.addTask(epic: nil, title: "New", body: nil, after: nil))
        _ = try await desk.apply(.agentStatus(number: 5, by: held, status: .working, slug: nil, expecting: nil))
        let both = await desk.listing(for: held.holder).mine
        XCTAssertEqual(both, [2, 5])
        _ = try await desk.apply(.setStatus(number: 2, status: .open))
        second.open.signal()
        let rows = try Self.items(await reading.value)
        XCTAssertEqual(Self.marked(rows), [5])
        for row in rows where row["yours"] == .bool(true) {
            XCTAssertEqual(row["session"], .string(held.holder))
        }
        await running.runtime.shutdown()
    }

    func testATakeDuringDescribeTrackerLeavesItsRowWhole() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let daemon = running.daemon
        let caller = Self.sessionCaller
        let arrived = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        await daemon.setBeforeAgentWrite {
            arrived.signal()
            await withCheckedContinuation { cont in
                DispatchQueue.global().async { resume.wait(); cont.resume() }
            }
        }
        let take = try Self.agent(.takeTask, ["task": .number(1)])
        let writer = Task { try await daemon.handle(take, context: caller) }
        guard await Self.entered(arrived) else { return XCTFail("take_task didn't reach desk") }
        let first = fixture.processProvider.holdNextScan()
        let overview = try Self.describe([:])
        let reader = Task { try await daemon.handle(overview, context: caller) }
        defer { first.open.signal() }
        guard await Self.entered(first.entered) else { return XCTFail("no first scan") }
        let second = fixture.processProvider.holdNextScan()
        defer { second.open.signal() }
        first.open.signal()
        guard await Self.entered(second.entered) else { return XCTFail("no second scan") }
        resume.signal()
        _ = try await writer.value
        second.open.signal()
        let result = try await reader.value
        let row = try XCTUnwrap(Self.items(result).first)
        XCTAssertFalse(row["yours"] == .bool(true) && row["session"] == .null)
        await running.runtime.shutdown()
    }
}

// A stage's clock through the helper (task 72): the seam the product ships
// with, the sampling cycle, the session registry and the desk together.
extension TrackerRouteTests {
    /// A session at work on a stage of a minute runs its time out within a
    /// few cycles of the helper's, a minute apart: the trial of 2026-12-07
    /// saw no second counted in 200 seconds of work.
    func testTheHelpersCyclesRunAStagesTimeOut() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try """
            <!-- saqlume-workflow: extends -->

            # Task

            ## Requirements {id: requirements, rounds: 2, limit: 1m}
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["task": .number(1), "stage": .string("requirements")]),
            context: Self.sessionCaller)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: (project as NSString).lastPathComponent, timestamp: fixture.clock.now()
        )), context: .unknown)
        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
            fixture.clock.advance(by: 61)
        }
        let state = await running.daemon.sessionRegistry.sessionsAndShape().sessions
            .map { "\($0.agentSessionID ?? "-") \($0.state)" }
        let text = try Self.taskFile(project)
        XCTAssertTrue(text.contains("over: requirements time"), "\(state)\n\(text)")
        await running.runtime.shutdown()
    }

    /// «continue» typed into the console of the session whose one task ran
    /// its stage's time out at work is said to that task, and lets it go
    /// on (the codex review of task 170, round 2).
    func testAContinueInTheConsoleReachesATaskOutOfTime() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try """
            <!-- saqlume-workflow: extends -->

            # Task

            ## Requirements {id: requirements, rounds: 2, limit: 1m}
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        _ = try await running.daemon.handle(
            try Self.agent(.setStage, ["task": .number(1), "stage": .string("requirements")]),
            context: Self.sessionCaller)
        func say(_ prompt: String?) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: (project as NSString).lastPathComponent, timestamp: fixture.clock.now(),
                prompt: prompt
            )), context: .unknown)
        }
        try await say(nil)
        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
            fixture.clock.advance(by: 61)
        }
        XCTAssertTrue(try Self.taskFile(project).contains("over: requirements time"))
        func step() async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.setStage, ["task": .number(1), "stage": .string("requirements")]),
                    context: Self.sessionCaller)
            }
        }
        let held = await step()
        XCTAssertEqual(held, "tracker_stage_limit")
        // English, which reads in any language of the user's.
        try await say("continue")
        let went = await step()
        let file = try Self.taskFile(project)
        XCTAssertNil(went, file)
        XCTAssertFalse(try Self.taskFile(project).contains("over:"))
        await running.runtime.shutdown()
    }

    /// Task 233: while the session leads an open epic, set_summary refuses
    /// a way that would end, clear or leave it by a command of Claude Code
    /// or Codex, a draft too. Before it leads one, and words that only look
    /// like the commands, pass; so does a command of the owner's own, such
    /// as a skill: Saqlume knows none of them (task 343).
    func testSetSummaryRefusesEndingTheSessionOfAnOpenEpicsLead() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.number)
        func suggest(_ ways: [String], drafts: [String]? = nil) async -> SummaryEndRefusal? {
            do {
                _ = try await running.daemon.handle(
                    .setSummary(overall: nil, now: nil, suggestions: ways, drafts: drafts),
                    context: Self.sessionCaller)
                return nil
            } catch let refusal as SummaryEndRefusal {
                return refusal
            } catch {
                XCTFail("\(error)")
                return nil
            }
        }
        var refused = await suggest(["/clear"])
        XCTAssertNil(refused, "no epic led yet")
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["epic": .number(Double(epic))]), context: Self.sessionCaller)

        refused = await suggest(["посмотри итог", "/clear"])
        XCTAssertEqual(refused, SummaryEndRefusal(suggestion: "/clear", epic: epic))
        XCTAssertEqual(refused?.routeFailureCode, "summary_ends_the_session")
        XCTAssertTrue(refused?.routeFailureMessage.contains("epic \(epic)") ?? false)
        refused = await suggest(["Запусти /clear."], drafts: ["Запусти /clear."])
        XCTAssertEqual(refused?.suggestion, "Запусти /clear.", "a draft too")
        refused = await suggest(["/EXIT"])
        XCTAssertNotNil(refused)
        for command in ["/new", "/reset", "/quit", "/stop", "/archive", "/delete"] {
            refused = await suggest([command])
            XCTAssertEqual(refused?.suggestion, command, "a command of Claude Code or Codex")
        }
        refused = await suggest(["/end"])
        XCTAssertNil(refused, "a skill of the owner's own, no command of an agent")
        refused = await suggest(["посмотри /endpoint", "закончи задачу"])
        XCTAssertNil(refused, "words that only look like the commands")
        await running.runtime.shutdown()
    }

    /// Words typed into the console of a session holding one task on review
    /// and another out of its stage's time at work: «accept» is said to
    /// the one on review, «continue» to the stopped one (the codex review
    /// of task 170, round 3); a line naming another task beside «accept»
    /// takes nothing from it (the owner's word of 2026-12-08).
    func testTheConsolesWordsKeepToTheTaskOnReviewBesideAStoppedOne() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("Fix the logout")])
        try """
            <!-- saqlume-workflow: extends -->

            # Task

            ## Requirements {id: requirements, rounds: 2, limit: 1m}
            """.write(toFile: project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
        func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(try Self.agent(kind, payload), context: Self.sessionCaller)
            }
        }
        for number in [1, 2] {
            let took = await agent(.takeTask, ["task": .number(Double(number))])
            XCTAssertNil(took, "take \(number)")
            let moved = await agent(.setStage, ["task": .number(Double(number)), "stage": .string("requirements")])
            XCTAssertNil(moved, "stage \(number)")
        }
        let handed = await agent(.setTask, ["task": .number(1), "status": .string("review")])
        XCTAssertNil(handed)
        func say(_ prompt: String?) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
                cwdBasename: (project as NSString).lastPathComponent, timestamp: fixture.clock.now(),
                prompt: prompt
            )), context: .unknown)
        }
        try await say(nil)
        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
            fixture.clock.advance(by: 61)
        }
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let stopped = await desk.index().items.filter { $0.limits?.over != nil }.map(\.number)
        XCTAssertEqual(stopped, [2])
        // Task 256: set_summary refuses a way the owner would press that the
        // tracker would not count, naming the phrase it would; the drafts
        // the owner corrects, and ways with no such word, pass.
        let language = await running.daemon.trackerLanguage()()
        let accept = language == .ru ? "#1 требования принимаю" : "#1 accept requirements"
        let goOn = language == .ru ? "#2 продолжай" : "#2 continue"
        func suggest(_ ways: [String], drafts: [String]? = nil) async -> SummaryWordsRefusal? {
            do {
                _ = try await running.daemon.handle(
                    .setSummary(overall: nil, now: nil, suggestions: ways, drafts: drafts),
                    context: Self.sessionCaller)
                return nil
            } catch let refusal as SummaryWordsRefusal {
                return refusal
            } catch {
                XCTFail("\(error)")
                return nil
            }
        }
        var refused = await suggest([accept, goOn, "#1 accept requirements", "#2 continue", "look at the logs"])
        XCTAssertNil(refused, "the phrases the tracker counts")
        refused = await suggest(["#1 accept"])
        XCTAssertEqual(refused, SummaryWordsRefusal("#1 accept", .notCounted(1), right: [accept]), "a bare word")
        XCTAssertEqual(refused?.routeFailureCode, "summary_words_not_counted")
        XCTAssertTrue(refused?.routeFailureMessage.contains("«#1 accept»") ?? false)
        XCTAssertTrue(refused?.routeFailureMessage.contains("«\(accept)»") ?? false)
        refused = await suggest(["accept requirements"])
        XCTAssertEqual(refused, SummaryWordsRefusal("accept requirements", .noNumber, right: [accept]), "no number")
        refused = await suggest(["#1 accept requirements, but check the logs"])
        XCTAssertEqual(refused?.reason, .notCounted(1), "the word not last")
        // A stopped task waits for the owner's continue first, and the
        // refusal names it (task 413).
        refused = await suggest(["#2 accept requirements"])
        XCTAssertEqual(
            refused, SummaryWordsRefusal("#2 accept requirements", .stoppedFirst(2), right: [goOn]),
            "a stopped task not on review")
        XCTAssertTrue(refused?.routeFailureMessage.contains("#2 is stopped") ?? false)
        refused = await suggest(["#3 accept requirements"])
        XCTAssertEqual(refused?.reason, .notWaiting(3), "no task of the session's")
        refused = await suggest(["#1 accept"], drafts: ["#1 accept"])
        XCTAssertNil(refused, "a draft the owner corrects")
        refused = await suggest(["continue"])
        XCTAssertEqual(refused, SummaryWordsRefusal("continue", .noNumber, right: [goOn]), "a stopped task beside")
        refused = await suggest(["#2 continue later"])
        XCTAssertEqual(refused?.reason, .notGoingOn(2))
        // English, which reads in any language of the user's.
        // A «continue» naming another task chooses no addressee (the codex
        // review, round 4).
        try await say("accept requirements\n#143 continue")
        let passed = await agent(.setStage, ["task": .number(1), "stage": .string("design")])
        XCTAssertNil(passed, "the acceptance is said to the task on review")
        // A line naming a task the session holds leaves the addressee's
        // feed the line said to it (round 4).
        try await say("continue\n#1 look again")
        let went = await agent(.setStage, ["task": .number(2), "stage": .string("requirements")])
        XCTAssertNil(went, "the continue is said to the stopped task")
        await running.runtime.shutdown()
    }

    /// Task 256: the handing over answers the phrase that accepts the gate,
    /// the number before it; the owner's words that mean to accept it and
    /// do not are marked for the window to offer «Accept» under them, until
    /// later words of the owner's; with no stopped task, a bare «continue»
    /// way passes set_summary; and the list says each gate's phrase.
    func testTheHandingOverNamesThePhraseAndNearWordsAreMarked() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) async throws -> HelperRouteResponse {
            try await running.daemon.handle(try Self.agent(kind, payload), context: Self.sessionCaller)
        }
        func near() async throws -> JSONValue? {
            let answer = try await running.daemon.handle(
                try HelperRouteRequest.decode(
                    kind: .trackerTask, payload: ["project": .string(project), "number": .number(1)]),
                context: Self.windowCaller)
            return answer.payload["near_accepts"]
        }
        let language = await running.daemon.trackerLanguage()()
        _ = try await agent(.takeTask, ["task": .number(1)])
        _ = try await agent(.setStage, ["task": .number(1), "stage": .string("requirements")])
        let handed = try await agent(.setTask, ["task": .number(1), "status": .string("review")])
        XCTAssertEqual(
            handed.payload["accept_word"],
            .string(language == .ru ? "#1 требования принимаю" : "#1 accept requirements"))
        XCTAssertNil(handed.payload["continue_word"])
        let none = try await near()
        XCTAssertNil(none, "no words of the owner's yet")

        let ways = try await running.daemon.handle(
            .setSummary(overall: nil, now: nil, suggestions: ["continue"]), context: Self.sessionCaller)
        XCTAssertEqual(ways.type, "summary_set", "no stopped task: «continue» is no word of the tracker's")

        try await Self.owner(
            project, running, ["kind": .string("comment"), "number": .number(1), "text": .string("Fine, accept")])
        let desks = await running.daemon.trackerState.desks
        let view = try await XCTUnwrap(desks[project]).task(1)
        let marked = try await near()
        XCTAssertEqual(
            marked,
            .array([
                .object([
                    "entry": .number(Double(view.entries.count - 1)), "stage": .string("requirements"),
                    "item": .number(1),
                ]),
            ]))
        // A gate the words do not count holds: the session cannot pass it,
        // and hears of the press under the words and of the phrase.
        do {
            _ = try await agent(.setStage, ["task": .number(1), "stage": .string("design")])
            XCTFail("the gate passed")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "tracker_no_accept")
            let phrase = language == .ru ? "#1 требования принимаю" : "#1 accept requirements"
            XCTAssertTrue(refusal.routeFailureMessage.contains("«\(phrase)»"), refusal.routeFailureMessage)
            XCTAssertTrue(
                refusal.routeFailureMessage.contains("press Accept under their own words"), refusal.routeFailureMessage)
            XCTAssertTrue(refusal.routeFailureMessage.contains("a bare «accept» accepts nothing"))
        }

        try await Self.owner(
            project, running, ["kind": .string("comment"), "number": .number(1), "text": .string("Wait")])
        let gone = try await near()
        XCTAssertNil(gone, "later words of the owner's")
        // With nothing to press under the words, the refusal names none
        // (the review of task 256, finding 2).
        do {
            _ = try await agent(.setStage, ["task": .number(1), "stage": .string("design")])
            XCTFail("the gate passed")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "tracker_no_accept")
            XCTAssertFalse(refusal.routeFailureMessage.contains("under their own words"), refusal.routeFailureMessage)
            XCTAssertTrue(refusal.routeFailureMessage.contains("press Accept, or write"))
        }

        // The list says each gate's phrase, without a number.
        let list = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        guard case let .object(workflow)? = list.payload["workflow"],
              case let .object(cycles)? = workflow["cycles"],
              case let .array(task)? = cycles["task"],
              case let .object(first)? = task.first,
              case let .object(last)? = task.last
        else { return XCTFail("no cycle: \(list.payload)") }
        XCTAssertEqual(first["accept"], .string(language == .ru ? "требования принимаю" : "accept requirements"))
        XCTAssertEqual(last["accept"], .string(language == .ru ? "задачу принимаю" : "accept task"))
        await running.runtime.shutdown()
    }

    /// The helper's own loop takes the cycle the cases take: its first pass
    /// ticks the stages' clocks and looks at the owner's workflow file. The
    /// loop had steps of its own beside `runSamplingCycle`, the clocks and
    /// the look were in the cases' cycle alone, and the trial of 2026-12-07
    /// counted no second of a stage's time.
    func testTheHelpersOwnLoopTicksTheStagesClocks() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let clock = await running.daemon.trackerState.stageClock
        let stamp = await running.daemon.trackerState.workflowStamp
        XCTAssertNotNil(clock, "the loop's pass ticked the stages' clocks")
        XCTAssertNotNil(stamp, "the loop's pass looked at the owner's workflow file")
        await running.runtime.shutdown()
    }

    /// The minute's tick reads no desk with nothing to count: the desk's
    /// index in memory says so. It scanned every loaded tracker twice a
    /// minute (the codex review of task 72, finding 7).
    /// A desk a session made has no watch till the window opens it: the
    /// minute's tick reads it anew, or an edit from outside goes unseen by
    /// its clock (the codex review of task 72, round 2).
    func testATickReadsADeskNoWindowWatches() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let maker = TrackerDesk(project: project, clock: { Date() }, zone: .current, isLive: { _ in true })
        _ = try await maker.apply(.create)
        let desk = try await running.daemon.sessionTrackerDesk(project: project)
        await desk.rescan()
        let scans = await desk.scans
        fixture.clock.advance(by: 61)
        await running.daemon.tickTrackerStageClocks()
        let after = await desk.scans
        XCTAssertGreaterThan(after, scans)
        await running.runtime.shutdown()
    }

    func testATickWithNothingDueScansNoDesk() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks.values.first)
        let scans = await desk.scans
        fixture.clock.advance(by: 61)
        let before = await running.daemon.trackerState.stageClock
        await running.daemon.tickTrackerStageClocks()
        let ticked = await running.daemon.trackerState.stageClock
        XCTAssertNotEqual(ticked, before, "the clocks ticked")
        let after = await desk.scans
        XCTAssertEqual(after, scans)
        await running.runtime.shutdown()
    }
}

// MARK: - Another session's entry (task 252)

extension TrackerRouteTests {
    /// The places the header of item [number] names as another session's.
    private static func foreignPlaces(
        _ number: Int, _ project: String, _ running: RunningDaemon
    ) async throws -> [Int] {
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        await desk.rescan()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(number))
        let file = project + "/.tracker/" + item.folder + (item.isEpic ? "/epic.md" : "/task.md")
        return TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8)).foreign
    }

    /// [value] as a count.
    private static func count(_ value: JSONValue?) throws -> Int {
        guard case let .number(number)? = value else {
            return try XCTUnwrap(nil, "no number: \(String(describing: value))")
        }
        return Int(number)
    }

    /// The last entry of an answer about one item.
    private static func lastEntry(_ answer: HelperRouteResponse) throws -> [String: JSONValue] {
        guard case let .array(list)? = answer.payload["entries"], case let .object(last)? = list.last else {
            return try XCTUnwrap(nil, "no entries in \(answer.payload)")
        }
        return last
    }

    /// The holder's own entry is its own; another session's in the same
    /// task is marked another's, and the holder is told of it as of the
    /// owner's comment, the writer not (task 252).
    func testAnotherSessionsPostIsMarkedAndItsHolderTold() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = await Self.notice(running)

        let own = try await Self.ask(running, .postTask, ["task": .number(1), "text": .string("On it.")])
        XCTAssertEqual(own.type, "tracker_posted")
        let afterOwn = try await Self.foreignPlaces(1, project, running)
        XCTAssertEqual(afterOwn, [])
        let ownNote = await Self.notice(running)
        XCTAssertNil(ownNote)

        let theirs = try await Self.ask(
            running, .postTask, ["task": .number(1), "text": .string("The login form is mine too.")],
            as: Self.secondCaller)
        let entries = try Self.count(theirs.payload["entries"])
        let afterTheirs = try await Self.foreignPlaces(1, project, running)
        XCTAssertEqual(afterTheirs, [entries - 1])
        let toldNote = await Self.notice(running)
        let told = try XCTUnwrap(toldNote)
        XCTAssertTrue(told.contains("Saqlume: session second wrote in task 1 \"Fix the login\""), told)
        XCTAssertTrue(told.contains("not the owner's"), told)
        XCTAssertFalse(told.hasPrefix("Saqlume: the owner"), told)
        let writer = await Self.notice(running, session: Self.secondSession)
        XCTAssertNil(writer)

        // The holder reads them as new, as the owner's comment; the answer
        // says they are another session's.
        let read = try Self.lastEntry(try await Self.ask(running, .describeTracker, ["task": .number(1)]))
        XCTAssertEqual(read["foreign"], .bool(true))
        XCTAssertEqual(read["new"], .bool(true))
        let again = try Self.lastEntry(try await Self.ask(running, .describeTracker, ["task": .number(1)]))
        XCTAssertEqual(again["foreign"], .bool(true))
        XCTAssertNil(again["new"])
        await running.runtime.shutdown()
    }

    /// A task nobody living holds has no session of its own: an entry there
    /// is another's, and no one is told (task 252).
    func testAPostInATaskNobodyHoldsIsAnothers() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()

        let posted = try await Self.ask(running, .postTask, ["task": .number(1), "text": .string("A thought.")])

        let entries = try Self.count(posted.payload["entries"])
        let places = try await Self.foreignPlaces(1, project, running)
        XCTAssertEqual(places, [entries - 1])
        let told = await Self.notice(running)
        XCTAssertNil(told)
        let held = await running.daemon.trackerState.unseenEvents
        XCTAssertTrue(held.isEmpty, "\(held)")
        // The session that takes it up hears of the entry nobody read.
        let taken = try await Self.ask(running, .takeTask, ["task": .number(1)])
        XCTAssertEqual(taken.payload["sessions_unread"], .number(1))
        _ = try await Self.ask(running, .describeTracker, ["task": .number(1)])
        _ = try await Self.ask(running, .setTask, ["task": .number(1), "status": .string("open")])
        let again = try await Self.ask(running, .takeTask, ["task": .number(1)])
        XCTAssertNil(again.payload["sessions_unread"])
        await running.runtime.shutdown()
    }

    /// The lead of an epic is at work on its tasks nobody holds: its entry
    /// there is its own, another session's is another's, told to the lead;
    /// in a task of the epic another session holds, the lead's is another's
    /// too, told to that holder (task 252).
    func testTheLeadOfAnEpicIsAtWorkOnItsTasks() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        _ = try await Self.epicWithATask(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Receipts"), "epic": .number(1)]),
            context: Self.windowCaller)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["epic": .number(1)])
        _ = await Self.notice(running)

        _ = try await Self.ask(running, .postTask, ["task": .number(2), "text": .string("Split it.")])
        let leads = try await Self.foreignPlaces(2, project, running)
        XCTAssertEqual(leads, [])
        _ = try await Self.ask(running, .postTask, ["epic": .number(1), "text": .string("Planned.")])
        let epics = try await Self.foreignPlaces(1, project, running)
        XCTAssertEqual(epics, [])

        _ = try await Self.ask(
            running, .postTask, ["task": .number(2), "text": .string("Seen a bug.")], as: Self.secondCaller)
        let others = try await Self.foreignPlaces(2, project, running)
        XCTAssertEqual(others.count, 1)
        let toLeadNote = await Self.notice(running)
        let toLead = try XCTUnwrap(toLeadNote)
        XCTAssertTrue(toLead.contains("session second wrote in task 2 \"Refunds\""), toLead)

        _ = try await Self.ask(running, .takeTask, ["task": .number(3)], as: Self.secondCaller)
        _ = await Self.notice(running, session: Self.secondSession)
        _ = try await Self.ask(running, .postTask, ["task": .number(3), "text": .string("Look here.")])
        let theirs = try await Self.foreignPlaces(3, project, running)
        XCTAssertEqual(theirs.count, 1)
        let toHolderNote = await Self.notice(running, session: Self.secondSession)
        let toHolder = try XCTUnwrap(toHolderNote)
        XCTAssertTrue(toHolder.contains("session tracker wrote in task 3 \"Receipts\""), toHolder)
        await running.runtime.shutdown()
    }

    /// With patience, the note waits for the window: the list it reads
    /// after the entry carries it in `words`, until the window says it
    /// printed it; a word that it could not leaves it as a note at once
    /// (task 252).
    func testTheNoteOfAnotherSessionsPostGoesThroughTheWindow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(
            agentCwd: project, second: true, eventPatience: .seconds(600))
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeTask, ["task": .number(1)])
        _ = await Self.notice(running)

        func post() async throws -> [String: JSONValue] {
            _ = try await Self.ask(
                running, .postTask, ["task": .number(1), "text": .string("Hi.")], as: Self.secondCaller)
            let listed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
            guard case let .array(words)? = listed.payload["words"], words.count == 1,
                  case let .object(word) = words[0]
            else { return try XCTUnwrap(nil, "no word in \(listed.payload)") }
            return word
        }

        let word = try await post()
        XCTAssertEqual(word["session"], .string("claude \(Self.claudeSession)"))
        XCTAssertEqual(word["process"], LiveHelperDaemon.processObject(Self.agent.identity))
        XCTAssertTrue(word["text"]?.text?.contains("session second wrote in task 1") ?? false, "\(word)")
        let early = await Self.notice(running)
        XCTAssertNil(early)
        // Until it is printed, every list carries it.
        let again = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertNotNil(again.payload["words"])
        _ = try await running.daemon.handle(
            try Self.seenWord(project, [try XCTUnwrap(word["id"]?.text)]), context: Self.windowCaller)
        let seen = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertNil(seen.payload["words"])
        let printed = await Self.notice(running)
        XCTAssertNil(printed)

        let missed = try await post()
        _ = try await running.daemon.handle(
            try Self.missedWord(project, [try XCTUnwrap(missed["id"]?.text)]), context: Self.windowCaller)
        let toldNote = await Self.notice(running)
        let told = try XCTUnwrap(toldNote)
        XCTAssertTrue(told.contains("session second wrote in task 1"), told)
        let after = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertNil(after.payload["words"])
        await running.runtime.shutdown()
    }

    /// Another session's «принимаю» is no owner's word: the stage at the
    /// gate stays waiting (task 252).
    func testAnotherSessionsWordAcceptsNothing() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let wait = try await Self.waitingAtTheFirstGate(project, running)

        _ = try await Self.ask(
            running, .postTask, ["task": .number(1), "text": .string("принимаю")], as: Self.secondCaller)

        let doc = TrackerFormat.parse(try Self.taskFile(project))
        XCTAssertEqual(doc.waitSince, wait)
        XCTAssertNil(doc.accepted)
        XCTAssertEqual(doc.foreign, [doc.entries.count - 1])
        await running.runtime.shutdown()
    }
}

// MARK: - Routine tasks (task 84, step 9 of the plan)

extension TrackerRouteTests {
    private static func routineSettings(_ command: String) -> JSONValue {
        .object(["rule": .string("every 30m"), "runner": .string("command"), "command": .string(command)])
    }

    private static func routineRefusal(
        _ request: HelperRouteRequest, _ running: RunningDaemon
    ) async -> TrackerRefusal? {
        do {
            _ = try await running.daemon.handle(request, context: windowCaller)
            return nil
        } catch let refusal as TrackerRefusal {
            return refusal
        } catch {
            XCTFail("\(error)")
            return nil
        }
    }

    /// The condition over the rule (task 152): written with the settings,
    /// kept by a save that does not name it — an older window's — taken
    /// away by an explicit null, and one the helper does not know refused.
    /// While a task waits for the owner to be away, the snapshot shows his
    /// presence and the task's condition; the gate decides on what the
    /// system says each cycle.
    func testTheConditionIsWrittenKeptAndTakenAwayAndShowsPresence() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        func settings(_ when: JSONValue?) -> JSONValue {
            guard case var .object(fields) = Self.routineSettings("tool/mail.sh") else { return .null }
            if let when { fields["when"] = when }
            return .object(fields)
        }
        let path = project + "/.tracker/routines/mail/routine.md"
        func header() throws -> TrackerDocument {
            TrackerFormat.parse(try String(contentsOfFile: path, encoding: .utf8))
        }
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"), "settings": settings(.string("away")),
        ]), context: Self.windowCaller)
        XCTAssertEqual(try header().routineWhen, .away)

        fixture.presence.set(PresenceFacts(
            locked: true, onConsole: true, lidClosed: false, externalDisplay: false, idleSeconds: 5, threshold: 600))
        await running.daemon.runSamplingCycle()
        let seen = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(seen)
        XCTAssertEqual(snapshot.presence?.away, true)
        XCTAssertEqual(snapshot.presence?.why, .locked)
        XCTAssertNil(snapshot.presence?.hold, "away, on the wall and cool: the gate is open")
        XCTAssertEqual(snapshot.routineTasks?.first?.when, "away")
        let payload = try ProtocolCodec.encodeDomain(snapshot)
        guard case let .object(presence)? = payload["presence"] else { return XCTFail("no presence") }
        XCTAssertEqual(presence["away"], .bool(true))
        XCTAssertEqual(presence["why"], .string("locked"))
        guard case let .array(tasks)? = payload["routine_tasks"], case let .object(task)? = tasks.first else {
            return XCTFail("no routine_tasks")
        }
        XCTAssertEqual(task["when"], .string("away"))
        fixture.battery.set(BatteryReading(percent: 80, isCharging: false, isOnWallPower: false))
        await running.daemon.runSamplingCycle()
        let onBattery = await running.daemon.shared.snapshot()?.presence?.hold
        XCTAssertEqual(onBattery, .onBattery)

        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": settings(nil),
        ]), context: Self.windowCaller)
        XCTAssertEqual(try header().routineWhen, .away, "a save without the key keeps the condition")
        let bad = await Self.routineRefusal(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": settings(.string("later")),
        ]), running)
        XCTAssertEqual(bad, .badRoutine("routine_bad_value"))
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": settings(.null),
        ]), context: Self.windowCaller)
        XCTAssertNil(try header().routineWhen, "null takes the condition away")
        await running.daemon.runSamplingCycle()
        let gone = await running.daemon.shared.snapshot()
        XCTAssertNil(gone?.presence, "no task waits for the owner to be away")
    }

    /// What a run does once the owner is back (task 152), as the condition is
    /// kept: said with the settings, left by a save that does not name it,
    /// taken away by a null; and the prints of the command stay the owner's.
    func testTheWayOfAReturnIsWrittenKeptAndTakenAway() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        func settings(_ way: JSONValue?) -> JSONValue {
            guard case var .object(fields) = Self.routineSettings("tool/mail.sh") else { return .null }
            if let way { fields["on_return"] = way }
            return .object(fields)
        }
        func change(_ way: JSONValue?) throws -> HelperRouteRequest {
            try Self.change(project, [
                "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
                "settings": settings(way),
            ])
        }
        func header() throws -> TrackerDocument {
            TrackerFormat.parse(
                try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8))
        }
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"), "settings": settings(.string("ask")),
        ]), context: Self.windowCaller)
        XCTAssertEqual(try header().routineOnReturn, .ask)
        _ = try await running.daemon.handle(try change(nil), context: Self.windowCaller)
        XCTAssertEqual(try header().routineOnReturn, .ask, "a save without the key keeps it")
        let bad = await Self.routineRefusal(try change(.string("stop")), running)
        XCTAssertEqual(bad, .badRoutine("routine_bad_value"))
        _ = try await running.daemon.handle(try change(.null), context: Self.windowCaller)
        XCTAssertNil(try header().nonEmpty("on_return"))
        await running.runtime.shutdown()
    }

    /// A run due since the cycle before, when the owner was away, and they are
    /// back by this one (a Mac that woke): it does not begin. The gate is
    /// read before the tick.
    func testARunDueAsTheOwnerCameBackDoesNotBegin() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        guard case var .object(settings) = Self.routineSettings("true") else { return XCTFail("no settings") }
        settings["when"] = .string("away")
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"), "settings": .object(settings),
        ]), context: Self.windowCaller)
        func presence(locked: Bool) -> PresenceFacts {
            PresenceFacts(
                locked: locked, onConsole: true, lidClosed: false, externalDisplay: false, idleSeconds: 5,
                threshold: 600)
        }
        fixture.presence.set(presence(locked: true))
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()

        fixture.clock.advance(by: 31 * 60)
        fixture.presence.set(presence(locked: false))
        await running.daemon.runSamplingCycle()

        let header = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8))
        XCTAssertEqual(header.routineRun?.phase, .away)
        await running.runtime.shutdown()
    }

    /// The owner's settings keep their print in the helper; an edit of the
    /// file past the window does not.
    func testTheOwnersSettingsKeepTheirPrintAndAnEditPastTheWindowDoesNot() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)
        let state = await running.daemon.trackerState
        let routine = try XCTUnwrap(state.routine)
        let saved = RoutineSettings.print(runner: .command, command: "tool/mail.sh", script: nil)
        let matches = await routine.printMatches(project: project, routineKey: .of("mail"), print: saved)
        XCTAssertTrue(matches)

        let path = project + "/.tracker/routines/mail/routine.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(of: "command: tool/mail.sh", with: "command: tool/other.sh")
            .write(toFile: path, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        let edited = await routine.printMatches(
            project: project, routineKey: .of("mail"), print: RoutineSettings.print(runner: .command, command: "tool/other.sh", script: nil))
        XCTAssertFalse(edited, "an edit past the window keeps the owner's print")

        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": Self.routineSettings("tool/other.sh"),
        ]), context: Self.windowCaller)
        let allowed = await routine.printMatches(
            project: project, routineKey: .of("mail"), print: RoutineSettings.print(runner: .command, command: "tool/other.sh", script: nil))
        XCTAssertTrue(allowed, "the owner's save allows the changed command")
    }

    /// add_task with schedule (task 84, the owner at its trial: «делай так,
    /// чтобы сессия могла завести задачу»): on the owner's words alone, on
    /// its own, and its command waits for the owner's Allow; an agent's
    /// runs from the start.
    func testASessionAddsARoutineTaskOnTheOwnersWord() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        func add(
            _ title: String, _ schedule: JSONValue, _ more: [String: JSONValue] = [:]
        ) async -> (String?, HelperRouteResponse?) {
            // The routine's key is its title's (task 426) unless a case
            // names its own.
            var keyed = schedule
            if case var .object(settings) = schedule, settings["key"] == nil {
                settings["key"] = .string(title.lowercased())
                keyed = .object(settings)
            }
            var fields: [String: JSONValue] = [
                "title": .string(title), "text": .string("Check the mail."),
                "quote": .string("заведи проверку почты"), "schedule": keyed,
            ]
            fields.merge(more) { $1 }
            do {
                let answer = try await running.daemon.handle(
                    try Self.agent(.addTask, fields), context: Self.sessionCaller)
                return (nil, answer)
            } catch {
                return ((error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)", nil)
            }
        }
        let command = Self.routineSettings("tool/mail.sh")
        XCTAssertThrowsError(
            try Self.agent(.addTask, ["title": .string("X"), "schedule": .object(["rule": .string("every 30m")])]),
            "a schedule names its runner")

        let (unsaid, _) = await add("Mail", command)
        XCTAssertEqual(unsaid, "tracker_owner_word")
        let event = HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: fixture.clock.now(), prompt: "заведи проверку почты каждые полчаса")
        _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        fixture.clock.advance(by: 60)
        let (tagged, _) = await add("Mail", command, ["tags": .array([.string("mail")])])
        XCTAssertEqual(tagged, "routine_schedule_alone")
        let (often, _) = await add(
            "Mail", .object(["rule": .string("every 1m"), "runner": .string("command"), "command": .string("x")]))
        XCTAssertEqual(often, "routine_rule_too_often")

        let (noDay, _) = await add(
            "Bill", .object(["rule": .string("at 09:00 monthly 32"), "runner": .string("command"), "command": .string("x")]))
        XCTAssertEqual(noDay, "routine_rule_bad_month_day")

        guard case var .object(unkeyed) = command else { return XCTFail("no settings") }
        unkeyed["key"] = nil
        do {
            _ = try await running.daemon.handle(
                try Self.agent(.addTask, [
                    "title": .string("Mail"), "quote": .string("заведи проверку почты"),
                    "schedule": .object(unkeyed),
                ]), context: Self.sessionCaller)
            XCTFail("a routine with no key")
        } catch {
            XCTAssertEqual((error as? any HelperRouteFailure)?.routeFailureCode, "routine_key_needed")
        }
        unkeyed["key"] = .string("Mail")
        let (badKey, _) = await add("Mail", .object(unkeyed))
        XCTAssertEqual(badKey, "tracker_routine_bad_key")

        let (_, added) = await add("Mail", command)
        XCTAssertEqual(added?.payload["routine"], .string("mail"))
        XCTAssertNil(added?.payload["number"], "a routine has no number (task 426)")
        XCTAssertEqual(added?.payload["awaits_allow"], .bool(true))
        let text = try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8)
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.value("status"), "open")
        XCTAssertEqual(doc.value("command"), "tool/mail.sh")
        XCTAssertEqual(
            doc.entries.first?.text.contains("on the owner's word: заведи проверку почты каждые полчаса"), true)
        let state = await running.daemon.trackerState
        let routine = try XCTUnwrap(state.routine)
        let waits = await routine.summary.first { $0.key == .of("mail") }?.commandChanged
        XCTAssertEqual(waits, true, "the command waits for the owner's Allow")

        let (_, agent) = await add(
            "Digest", .object(["rule": .string("at 09:00 daily"), "runner": .string("agent"), "agent": .string("codex")]))
        XCTAssertEqual(agent?.payload["awaits_allow"], .bool(false))
        // Once a month (task 335), on the last day of a short one.
        _ = await add(
            "Bill", .object([
                "rule": .string("at 09:00 monthly 31"), "zone": .string("Asia/Almaty"), "runner": .string("agent"),
                "agent": .string("claude"),
            ]))
        let bill = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/routines/bill/routine.md", encoding: .utf8))
        XCTAssertEqual(bill.value("rule"), "at 09:00 monthly 31")
        XCTAssertEqual(bill.value("zone"), "Asia/Almaty")
        // One run (task 393): a moment passed is refused, one ahead is taken.
        let (past, _) = await add(
            "Release", .object([
                "key": .string("launch"),
                "rule": .string("once 2020-01-01 09:00"), "zone": .string("UTC"), "runner": .string("agent"),
                "agent": .string("claude"),
            ]))
        XCTAssertEqual(past, "routine_rule_past")
        let (_, release) = await add(
            "Release", .object([
                "key": .string("launch"),
                "rule": .string("once 2099-01-01 09:00"), "zone": .string("UTC"), "runner": .string("agent"),
                "agent": .string("claude"),
            ]))
        XCTAssertEqual(release?.payload["routine"], .string("launch"), "release is a word of its own")
        let once = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/routines/launch/routine.md", encoding: .utf8))
        XCTAssertEqual(once.value("rule"), "once 2099-01-01 09:00")
        XCTAssertEqual(once.routineNext, ISO8601DateFormatter().date(from: "2099-01-01T09:00:00Z"))
        await running.runtime.shutdown()
    }

    /// add_task with a script (question 20 of task 84): the script goes into
    /// the task's folder as `run.sh`, the command runs it, and the owner's
    /// Allow covers its text: a script changed after waits for Allow again.
    func testASessionsScriptIsTheTasksAndTheOwnersAllowCoversItsText() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let event = HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.claudeSession,
            cwdBasename: "project", timestamp: fixture.clock.now(), prompt: "заведи проверку почты скриптом")
        _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        fixture.clock.advance(by: 60)
        func add(_ schedule: [String: JSONValue]) async -> (String?, HelperRouteResponse?) {
            do {
                let answer = try await running.daemon.handle(try Self.agent(.addTask, [
                    "title": .string("Mail"), "quote": .string("заведи проверку почты скриптом"),
                    "schedule": .object(schedule.merging(["key": .string("mail")]) { own, _ in own }),
                ]), context: Self.sessionCaller)
                return (nil, answer)
            } catch {
                return ((error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)", nil)
            }
        }
        let (forAgent, _) = await add([
            "rule": .string("every 30m"), "runner": .string("agent"), "agent": .string("claude"),
            "script": .string("echo hi\n"),
        ])
        XCTAssertEqual(forAgent, "routine_script_needs_command")
        let (_, added) = await add([
            "rule": .string("every 30m"), "runner": .string("command"), "script": .string("echo hi\n"),
        ])
        XCTAssertEqual(added?.payload["awaits_allow"], .bool(true))
        let folder = project + "/.tracker/routines/mail"
        XCTAssertEqual(try String(contentsOfFile: folder + "/run.sh", encoding: .utf8), "echo hi\n")
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/routine.md", encoding: .utf8))
        XCTAssertEqual(doc.value("command"), RoutineFormat.scriptCommand)

        let state = await running.daemon.trackerState
        let routine = try XCTUnwrap(state.routine)
        func waits() async -> Bool? { await routine.summary.first { $0.key == .of("mail") }?.commandChanged }
        let before = await waits()
        XCTAssertEqual(before, true, "the script waits for the owner's Allow")
        // The tab gives the script with its print, which Allow sends back.
        let read = try HelperRouteRequest.decode(
            kind: .trackerTask, payload: ["project": .string(project), "routine": .string("mail")])
        let tab = try await running.daemon.handle(read, context: Self.windowCaller)
        XCTAssertEqual(tab.payload["script"], .string("echo hi\n"))
        guard case let .string(shown)? = tab.payload["script_print"] else {
            return XCTFail("the tab gives the script's print")
        }
        func save(allowing: String?) async throws {
            var change: [String: JSONValue] = [
                "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
                "settings": Self.routineSettings(RoutineFormat.scriptCommand),
            ]
            if let allowing { change["script_print"] = .string(allowing) }
            _ = try await running.daemon.handle(try Self.change(project, change), context: Self.windowCaller)
        }
        // Settings saved with no script read allow none: the script waits.
        try await save(allowing: nil)
        let unread = await waits()
        XCTAssertEqual(unread, true, "settings saved without reading the script do not allow it")
        // The script changed past what the tab showed: Allow of what was
        // shown does not cover the new text.
        try "echo changed\n".write(toFile: folder + "/run.sh", atomically: false, encoding: .utf8)
        try await save(allowing: shown)
        let stale = await waits()
        XCTAssertEqual(stale, true, "Allow covers only the text the owner read")
        try "echo hi\n".write(toFile: folder + "/run.sh", atomically: false, encoding: .utf8)
        let allowed = await waits()
        XCTAssertEqual(allowed, false, "the owner's Allow covers the script they read")

        try "echo changed\n".write(toFile: folder + "/run.sh", atomically: false, encoding: .utf8)
        let changed = await waits()
        XCTAssertEqual(changed, true, "a script changed after the Allow waits for it again")
        await running.runtime.shutdown()
    }

    /// Run now is only for a periodic task with no run; from a process
    /// other than the window (`saqlume-run-periodic`) only for an open one; a
    /// pause of a task not open is refused.
    func testTheOwnersPressesOnARoutineTaskAreRefusedWhereTheyDoNotFit() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)

        let runNone = try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "routine": .string("bill")])
        let notRoutine = await Self.routineRefusal(runNone, running)
        XCTAssertEqual(notRoutine, .notRoutine(.of("bill")))
        // A number names no routine any more (task 426).
        XCTAssertThrowsError(try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "number": .number(1)]))

        let pause = try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("pause"),
        ])
        _ = try await running.daemon.handle(pause, context: Self.windowCaller)
        let twice = await Self.routineRefusal(pause, running)
        XCTAssertEqual(twice, .routineNotOpen(.of("mail")))
        let pausedByAScript = await Self.sessionRefusal(try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "routine": .string("mail")]), running)
        XCTAssertEqual(pausedByAScript, .routineNotOpen(.of("mail")), "a paused task waits for the owner")

        // A run going on, as the header says it.
        let path = project + "/.tracker/routines/mail/routine.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(
            of: "status: paused",
            with: "status: open\nrun: mail-1 owner 2026-12-13T10:00:00Z 2026-12-13T10:00:00Z command 2026-12-13T10:00:00Z"
        ).write(toFile: path, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        let runRoutine = try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "routine": .string("mail")])
        let going = await Self.routineRefusal(runRoutine, running)
        XCTAssertEqual(going, .routineRunning(.of("mail")))
        let goingForAScript = await Self.sessionRefusal(runRoutine, running)
        XCTAssertEqual(goingForAScript, .routineRunning(.of("mail")))
    }

    /// `saqlume-run-periodic` from a script: a run of an open task begins,
    /// by a trigger, not by the owner.
    func testAScriptsRunOfAnOpenTaskIsATrigger() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)

        _ = try await running.daemon.handle(try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "routine": .string("mail")]),
            context: Self.sessionCaller)

        // The command is not there and ends at once: its run, a trigger's,
        // ends as it does, and is not lost (review round 1).
        let history = project + "/.tracker/routines/mail/runs.jsonl"
        func lines() -> [RoutineRunLine] {
            RoutineFormat.runs(in: (try? String(contentsOfFile: history, encoding: .utf8)) ?? "")
        }
        for _ in 0..<300 where lines().isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(lines().map(\.id), ["mail-1"])
        XCTAssertEqual(lines().first?.by, .trigger)
        await running.runtime.shutdown()
    }

    /// A command edited past the window is said in the task's tab until the
    /// owner saves it again.
    func testTheTabSaysACommandChangedPastTheWindow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let added = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)
        // The key it got, for the new tab to become its tab (task 426).
        XCTAssertEqual(added.payload["made"], .string("mail"))
        let read = try HelperRouteRequest.decode(
            kind: .trackerTask, payload: ["project": .string(project), "routine": .string("mail")])
        var tab = try await running.daemon.handle(read, context: Self.windowCaller)
        XCTAssertEqual(tab.payload["command_changed"], .bool(false))

        let path = project + "/.tracker/routines/mail/routine.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(of: "tool/mail.sh", with: "tool/other.sh")
            .write(toFile: path, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        tab = try await running.daemon.handle(read, context: Self.windowCaller)
        XCTAssertEqual(tab.payload["command_changed"], .bool(true))

        // The owner's Allow: the same settings saved again.
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": Self.routineSettings("tool/other.sh"),
        ]), context: Self.windowCaller)
        tab = try await running.daemon.handle(read, context: Self.windowCaller)
        XCTAssertEqual(tab.payload["command_changed"], .bool(false))
    }

    /// The window's announcement marks the lines it names.
    func testTheWindowsAnnouncementMarksTheLines() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)
        let runs = project + "/.tracker/routines/mail/runs.jsonl"
        var history = ""
        for id in ["mail-1", "mail-2"] {
            history = RoutineFormat.appending(
                RoutineRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: .found, report: id), to: history)
        }
        try history.write(toFile: runs, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        _ = try await running.daemon.handle(try HelperRouteRequest.decode(
            kind: .routineAnnounced,
            payload: ["project": .string(project), "routine": .string("mail"), "ids": .array([.string("mail-1")])]),
            context: Self.windowCaller)
        let lines = RoutineFormat.runs(in: try String(contentsOfFile: runs, encoding: .utf8))
        XCTAssertEqual(lines.map(\.announced), [true, false])
    }

    /// A closed periodic task's tab reads its runs from its snapshot (task
    /// 320): each with where its log is while the helper keeps it, none for
    /// a log gone.
    func testAnArchivedRoutineTasksTabReadsItsRunsFromTheSnapshot() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try Self.withoutReleases(project)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": Self.routineSettings("tool/mail.sh"),
        ]), context: Self.windowCaller)
        let runs = project + "/.tracker/routines/mail/runs.jsonl"
        var history = ""
        for id in ["mail-1", "mail-2"] {
            history = RoutineFormat.appending(
                RoutineRunLine(
                    id: id, started: "2026-12-14T08:30:00+05:00", ended: "2026-12-14T08:31:00+05:00",
                    by: .schedule, outcome: .found, report: "report \(id)", log: id),
                to: history)
        }
        try history.write(toFile: runs, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        // The announcement commits the history as the desk keeps it.
        _ = try await running.daemon.handle(try HelperRouteRequest.decode(
            kind: .routineAnnounced,
            payload: ["project": .string(project), "routine": .string("mail"), "ids": .array([.string("mail-1")])]),
            context: Self.windowCaller)
        // The log of mail-1 is kept; that of mail-2 is gone.
        let base = await running.daemon.baseDirectory
        let logs = RoutineCommandRunner(root: LiveHelperDaemon.routineLogs(baseDirectory: base), path: TerminalPath())
        try FileManager.default.createDirectory(
            atPath: logs.folder(project: project, owner: "mail"), withIntermediateDirectories: true)
        try "one letter\n".write(toFile: logs.log(project: project, owner: "mail", id: "mail-1"), atomically: false, encoding: .utf8)
        _ = try await running.daemon.handle(try Self.change(project, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("close"), "status": .string("done"),
        ]), context: Self.windowCaller)
        await running.daemon.runSamplingCycle()

        let tab = try await running.daemon.handle(try HelperRouteRequest.decode(
            kind: .trackerArchivedRoutine, payload: ["project": .string(project), "routine": .string("mail")]),
            context: Self.windowCaller)

        XCTAssertEqual(tab.payload["archived"], .bool(true))
        guard case let .array(lines)? = tab.payload["runs"] else { return XCTFail("no runs: \(tab.payload.keys)") }
        let fields = lines.compactMap { line -> [String: JSONValue]? in
            guard case let .object(fields) = line else { return nil }
            return fields
        }
        XCTAssertEqual(fields.map { $0["id"] }, [.string("mail-1"), .string("mail-2")])
        XCTAssertEqual(fields.map { $0["report"] }, [.string("report mail-1"), .string("report mail-2")])
        XCTAssertEqual(fields.first?["log_path"], .string(logs.log(project: project, owner: "mail", id: "mail-1")))
        XCTAssertEqual(fields.last?["log"], .string("mail-2"))
        XCTAssertNil(fields.last?["log_path"], "a log gone has no path")
        await running.runtime.shutdown()
    }
}

// MARK: - A session's tools on a periodic task (task 84, step 10)

extension TrackerRouteTests {
    /// A tracker with task 1 and periodic task 2, its run mail-1 in phase
    /// [phase], held by [holder].
    private static func routineWithARun(
        _ project: String, _ running: RunningDaemon, phase: String, holder: String? = nil,
        report: RoutineCommandReport? = nil, run: String = "mail-1"
    ) async throws {
        try await trackerWithATask(project, running)
        _ = try await running.daemon.handle(try change(project, [
            "kind": .string("add_periodic"), "key": .string("mail"), "title": .string("Mail"),
            "settings": .object([
                "rule": .string("every 1h"), "runner": .string("agent"), "agent": .string("claude"),
            ]),
        ]), context: windowCaller)
        // The cycle places the session, and its tick of the periodic
        // tasks comes now, before the run: the next is a minute away.
        await running.daemon.runSamplingCycle()
        let path = project + "/.tracker/routines/mail/routine.md"
        var text = try String(contentsOfFile: path, encoding: .utf8)
        let moment = RoutineFormat.stamp(await running.daemon.dependencies.clock(), zone: TimeZone(identifier: "UTC")!)
        text = text.replacingOccurrences(
            of: "runs: 0",
            with: "runs: 1\nrun: \(run) schedule \(moment) \(moment) \(phase) \(moment)"
                + (holder.map { "\nsession: \($0)" } ?? "")
                + (report.map { "\nrun_report: \($0.written)" } ?? ""))
        try text.write(toFile: path, atomically: false, encoding: .utf8)
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
    }

    /// Routine task 2 whose command says it began, waits for a file and then
    /// ends, started by the owner: the file to make and the command's pid.
    private static func startedCommand(
        _ project: String, _ running: RunningDaemon
    ) async throws -> (gate: String, pid: pid_t) {
        // Where the helper publishes it, which a case's helper does not.
        let bin = await running.daemon.baseDirectory.appendingPathComponent("bin/saqlume-run")
        try FileManager.default.createDirectory(
            at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: bin)
        try FileManager.default.copyItem(atPath: RoutineKeeperTests.keeper, toPath: bin.path)
        try await trackerWithATask(project, running)
        let gate = project + "/gate", began = project + "/began"
        _ = try await running.daemon.handle(try change(project, [
            "kind": .string("add_periodic"), "key": .string("night-run"), "title": .string("Night run"),
            "settings": .object([
                "rule": .string("every 1h"), "runner": .string("command"),
                "command": .string("echo $$ > '\(began)'; echo one; while [ ! -e '\(gate)' ]; do sleep 0.05; done; echo two"),
            ]),
        ]), context: windowCaller)
        _ = try await running.daemon.handle(try HelperRouteRequest.decode(
            kind: .routineRun, payload: ["project": .string(project), "routine": .string("night-run")]), context: windowCaller)
        var pid: pid_t = 0
        for _ in 0..<500 where pid == 0 {
            pid = pid_t(((try? String(contentsOfFile: began, encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            if pid == 0 { try await Task.sleep(for: .milliseconds(20)) }
        }
        XCTAssertGreaterThan(pid, 1, "the command did not begin")
        return (gate, pid)
    }

    /// The helper goes and the next one comes: the command runs through both,
    /// and its run ends as it ended (task 357).
    func testACommandOutlivesItsHelperAndEndsUnderTheNext() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, first) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let (gate, pid) = try await Self.startedCommand(project, first)
        defer { if pid > 1 { kill(pid, SIGKILL) } }
        await first.runtime.shutdown()
        XCTAssertEqual(kill(pid, 0), 0, "the command went with its helper")

        let second = try await fixture.start()
        let going = await second.daemon.trackerState.routine?.goingRuns
        XCTAssertEqual(going?.map(\.run), ["night-run-1"])
        await second.daemon.runSamplingCycle()
        XCTAssertEqual(kill(pid, 0), 0, "the next helper stopped it")
        FileManager.default.createFile(atPath: gate, contents: nil)
        let file = project + "/.tracker/routines/night-run/runs.jsonl"
        var runs: [RoutineRunLine] = []
        for _ in 0..<500 where runs.isEmpty {
            runs = RoutineFormat.runs(in: (try? String(contentsOfFile: file, encoding: .utf8)) ?? "")
            if runs.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        }
        XCTAssertEqual(runs.map(\.outcome), [.nothing])
        XCTAssertEqual(runs.first?.report, "two")
        let base = await second.daemon.baseDirectory
        let log = RoutineCommandRunner(root: LiveHelperDaemon.routineLogs(baseDirectory: base), path: TerminalPath())
            .log(project: project, owner: "night-run", id: "night-run-1")
        XCTAssertEqual(
            try String(contentsOfFile: log, encoding: .utf8), "one\nsaqlume: \(RoutineDesk.tookOver)\ntwo\n")
        await second.runtime.shutdown()
    }

    /// saqlume is removed: its command goes with the helper, for no other
    /// comes to end it.
    func testRemovingSaqlumeStopsItsCommand() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let (_, pid) = try await Self.startedCommand(project, running)
        defer { if pid > 1 { kill(pid, SIGKILL) } }
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .removeIntegrations, payload: [:]), context: Self.windowCaller)
        XCTAssertEqual(kill(pid, 0), 0)
        await running.runtime.shutdown()
        XCTAssertNil(ProcessIdentity.current(pid), "the command outlived saqlume")
    }

    private static func sessionRefusal(_ request: HelperRouteRequest, _ running: RunningDaemon) async -> TrackerRefusal? {
        do {
            _ = try await running.daemon.handle(request, context: sessionCaller)
            return nil
        } catch let refusal as TrackerRefusal {
            return refusal
        } catch {
            XCTFail("\(error)")
            return nil
        }
    }

    func testASessionTakesTheRunWaitingForItAndEndsIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(project, running, phase: "launching")

        let taken = try await running.daemon.handle(try Self.agent(.takeTask, ["routine": .string("mail")]), context: Self.sessionCaller)
        XCTAssertEqual(taken.payload["run"], .string("mail-1"))
        XCTAssertEqual(taken.payload["stage_text"], .string(LiveHelperDaemon.routineRunRules))
        XCTAssertNil(taken.payload["command_report"], "a run no command handed over has no report of one")
        let path = project + "/.tracker/routines/mail/routine.md"
        var doc = TrackerFormat.parse(try String(contentsOfFile: path, encoding: .utf8))
        XCTAssertEqual(doc.routineRun?.phase, .agent)
        XCTAssertEqual(doc.session, "claude \(Self.claudeSession)")
        let again = await Self.sessionRefusal(try Self.agent(.takeTask, ["routine": .string("mail")]), running)
        XCTAssertEqual(again, .routineNotRunning(.of("mail")))

        // A task the run found, under its periodic task.
        let added = try await running.daemon.handle(try Self.agent(.addTask, [
            "title": .string("Answer the letter"), "routine": .string("mail"),
        ]), context: Self.sessionCaller)
        let number = try XCTUnwrap(added.payload["number"].flatMap { value -> Int? in
            if case let .number(n) = value { return Int(n) } else { return nil }
        })
        // Its header names the routine as task 393 names it.
        let addedFolder = try XCTUnwrap(added.payload["folder"].flatMap { value -> String? in
            if case let .string(folder) = value { return folder } else { return nil }
        })
        let addedHeader = try String(contentsOfFile: addedFolder + "/task.md", encoding: .utf8)
        XCTAssertTrue(addedHeader.contains("\nroutine: mail\n"), addedHeader)
        XCTAssertFalse(addedHeader.contains("periodic"), addedHeader)

        // The task's older logs, as many as are kept: the session's makes
        // one too many, and the oldest goes (review round 1).
        let base = await running.daemon.baseDirectory
        let logs = RoutineCommandRunner(root: LiveHelperDaemon.routineLogs(baseDirectory: base), path: TerminalPath())
        let logFolder = logs.folder(project: project, owner: "mail")
        try FileManager.default.createDirectory(atPath: logFolder, withIntermediateDirectories: true)
        for old in 0..<RoutineCommandRunner.keptLogs {
            let file = logFolder + "/old-\(old).log"
            try "old\n".write(toFile: file, atomically: false, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(1_000_000 + old))], ofItemAtPath: file)
        }
        _ = try await running.daemon.handle(try Self.agent(.finishRun, [
            "routine": .string("mail"), "outcome": .string("found"), "report": .string("one letter"),
            "details": .string("The letter from the bank."), "state": .object(["seen": .number(3)]),
        ]), context: Self.sessionCaller)
        let kept = try FileManager.default.contentsOfDirectory(atPath: logFolder)
        XCTAssertEqual(kept.count, RoutineCommandRunner.keptLogs, "a session's logs are kept as a command's")
        XCTAssertFalse(kept.contains("old-0.log"), "the oldest goes")
        XCTAssertTrue(kept.contains("mail-1.log"))
        doc = TrackerFormat.parse(try String(contentsOfFile: path, encoding: .utf8))
        XCTAssertNil(doc.routineRun)
        XCTAssertNil(doc.session)
        let lines = RoutineFormat.runs(in: try String(contentsOfFile: project + "/.tracker/routines/mail/runs.jsonl", encoding: .utf8))
        XCTAssertEqual(lines.map(\.outcome), [.found])
        XCTAssertEqual(lines.first?.report, "one letter")
        XCTAssertEqual(lines.first?.session, "claude \(Self.claudeSession)")
        XCTAssertEqual(lines.first?.log, "mail-1")
        let log = try String(contentsOfFile: logs.log(project: project, owner: "mail", id: "mail-1"), encoding: .utf8)
        XCTAssertEqual(log, "The letter from the bank.\n")
        XCTAssertEqual(
            try String(contentsOfFile: project + "/.tracker/routines/mail/state.json", encoding: .utf8), #"{"seen":3}"#)

        // The read: its rule, memory, runs and the task its run added.
        let read = try await running.daemon.handle(
            try Self.agent(.describeTracker, ["routine": .string("mail")]), context: Self.sessionCaller)
        XCTAssertEqual(read.payload["state"], .object(["seen": .number(3)]))
        guard case let .array(runs)? = read.payload["runs"], case let .array(addedTasks)? = read.payload["added_tasks"]
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(addedTasks.count, 1)
        if case let .object(row)? = addedTasks.first { XCTAssertEqual(row["number"], .number(Double(number))) }
        guard case let .object(routine)? = read.payload["routine"] else { return XCTFail("no routine") }
        XCTAssertEqual(routine["rule"], .string("every 1h"))

        // The window's tab reads them too.
        let tab = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "routine": .string("mail")]),
            context: Self.windowCaller)
        guard case let .array(tabRuns)? = tab.payload["runs"] else { return XCTFail("\(tab.payload)") }
        XCTAssertEqual(tabRuns.count, 1)
        if case let .object(line)? = tabRuns.first {
            XCTAssertEqual(line["log_path"], .string(logs.log(project: project, owner: "mail", id: "mail-1")))
        }
        XCTAssertEqual(tab.payload["state"], .object(["seen": .number(3)]))
        XCTAssertNotNil(routine["next_reason"] ?? routine["runs"], "keys as the wire spells them")
        XCTAssertNil(routine["nextReason"])
    }

    /// A run its command handed over gives the session what the command
    /// found and its log (review round 1 of task 84).
    func testASessionTakingARunItsCommandHandedOverGetsTheCommandsReportAndLog() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(
            project, running, phase: "launching", report: RoutineCommandReport(report: "2 письма от банка"))
        let base = await running.daemon.baseDirectory
        let logs = RoutineCommandRunner(root: LiveHelperDaemon.routineLogs(baseDirectory: base), path: TerminalPath())
        let log = logs.log(project: project, owner: "mail", id: "mail-1")
        try FileManager.default.createDirectory(
            atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "letter 1\nletter 2\n".write(toFile: log, atomically: false, encoding: .utf8)

        let taken = try await running.daemon.handle(try Self.agent(.takeTask, ["routine": .string("mail")]), context: Self.sessionCaller)
        XCTAssertEqual(taken.payload["command_report"], .string("2 письма от банка"))
        XCTAssertEqual(taken.payload["command_log"], .string(log))
        await running.runtime.shutdown()
    }

    /// A new routine under the key of one deleted or forgotten starts with no
    /// logs of the old one's: its runs count from 1 again, and the old
    /// `<key>-1.log` would read as its own (the second review of task 426,
    /// finding 3).
    func testANewRoutineUnderAKeyGivenAgainStartsWithNoOldLogs() async throws {
        let (fixture, running) = try await Self.start()
        defer { fixture.remove() }
        let project = try Self.project(in: fixture)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("create")]), context: Self.windowCaller)
        let base = await running.daemon.baseDirectory
        let logs = RoutineCommandRunner(root: LiveHelperDaemon.routineLogs(baseDirectory: base), path: TerminalPath())
        let old = logs.log(project: project, owner: "post", id: "post-1")
        try FileManager.default.createDirectory(
            atPath: (old as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "the old one's run\n".write(toFile: old, atomically: false, encoding: .utf8)
        let other = logs.log(project: project, owner: "mail", id: "mail-1")
        try FileManager.default.createDirectory(
            atPath: (other as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "another's\n".write(toFile: other, atomically: false, encoding: .utf8)

        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("add_routine"), "key": .string("post"), "title": .string("Post"),
                "settings": .object([
                    "rule": .string("every 30m"), "runner": .string("command"), "command": .string("tool/post.sh"),
                ]),
            ]),
            context: Self.windowCaller)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old), "the old one's log is gone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: other), "another routine's stays")
        await running.runtime.shutdown()
    }

    /// A routine's change under its kind before task 393 is the same change.
    func testARoutinesChangeOfTheKindBeforeIsTheSame() throws {
        var seen = 0
        for line in try Self.fixtureLines("tracker_change") {
            let request = try ProtocolCodec.decodeRequest(Data(line.utf8))
            guard case var .object(change)? = request.payload["change"], case let .string(kind)? = change["kind"],
                let former = ["routine": "periodic", "add_routine": "add_periodic"][kind]
            else { continue }
            var payload = request.payload
            change["kind"] = .string(former)
            payload["change"] = .object(change)
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: .trackerChange, payload: payload),
                try HelperRouteRequest.decode(kind: .trackerChange, payload: request.payload), line)
            seen += 1
        }
        XCTAssertEqual(seen, 7)
    }

    /// The window's and the sessions' periodic routes read their fixtures.
    func testTheRoutineRoutesReadTheirFixtures() throws {
        func payload(_ route: String) throws -> [String: JSONValue] {
            let line = try XCTUnwrap(try Self.fixtureLines(route).first)
            return try ProtocolCodec.decodeRequest(Data(line.utf8)).payload
        }
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .finishRun, payload: try payload("finish_run")),
            .finishRun(
                routine: .key(.of("mail")), outcome: .found, report: "2 new issues", details: "#12 and #14 are new.",
                state: Data(#"{"seen":[12,14]}"#.utf8), next: RoutineFormat.moment("2026-12-14T09:00:00+05:00"),
                nextReason: "after the release"))
        XCTAssertEqual(try HelperRouteRequest.decode(kind: .runRoutine, payload: try payload("run_routine")), .runRoutine(routine: .of("mail")))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .routineRun, payload: try payload("routine_run")),
            .routineRun(project: "/Users/owner/dev/app", routine: .of("mail")))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .routineAnnounced, payload: try payload("routine_announced")),
            .routineAnnounced(project: "/Users/owner/dev/app", routine: .of("mail"), ids: ["mail-216"], through: "mail-219"))
        // A session whose run began before routines went apart names it by
        // the number (Т23).
        let lines = try Self.fixtureLines("finish_run")
        XCTAssertEqual(
            try HelperRouteRequest.decode(
                kind: .finishRun, payload: try ProtocolCodec.decodeRequest(Data(try XCTUnwrap(lines.last).utf8)).payload),
            .finishRun(
                routine: .number(349), outcome: .nothing, report: "quiet", details: nil, state: nil, next: nil,
                nextReason: nil))
    }

    /// A session launched before routines went apart names its routine by
    /// the number its prompt gave, the base of its run (task 426, «Идущий
    /// запуск», Т23): it reads it, writes in its feed and ends it; once the
    /// run ended, the number names nothing, and the routine is by key.
    func testARunBegunBeforeTheMoveApartGoesOnByItsNumber() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(
            project, running, phase: "agent", holder: "claude \(Self.claudeSession)", run: "349-4")

        func ask(_ step: String, _ kind: HelperRouteKind, _ payload: [String: JSONValue]) async -> HelperRouteResponse? {
            do {
                return try await running.daemon.handle(try Self.agent(kind, payload), context: Self.sessionCaller)
            } catch {
                XCTFail("\(step): \(error)")
                return nil
            }
        }
        let read = await ask("describe", .describeTracker, ["task": .number(349)])
        guard case let .object(item)? = read?.payload["item"] else { return XCTFail("\(String(describing: read?.payload))") }
        XCTAssertEqual(item["key"], .string("mail"), "the routine, not a task")
        _ = await ask("post", .postTask, ["task": .number(349), "text": .string("читаю почту")])
        let feed = (try? String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8)) ?? ""
        XCTAssertTrue(feed.contains("читаю почту"), "in its feed: \(feed)")
        _ = await ask(
            "finish", .finishRun, ["task": .number(349), "outcome": .string("nothing"), "report": .string("тихо")])
        let header = try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8)
        XCTAssertFalse(header.contains("run: 349-4"), header)

        let again = await Self.sessionRefusal(
            try Self.agent(.finishRun, ["task": .number(349), "outcome": .string("nothing"), "report": .string("")]),
            running)
        XCTAssertEqual(again, .routineByKey(nil), "the run ended, the number names nothing")
        await running.runtime.shutdown()
    }

    /// A helper starting over a tracker a build before task 426 kept moves
    /// its routines apart before it reads them: none waits for the move, the
    /// snapshot names the number moved, and the session of the run going
    /// ends it by that number (П6 «Когда», Т23).
    func testAHelperStartingOverRoutinesOfANumberMovesThemFirst() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, first) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(
            project, first, phase: "agent", holder: "claude \(Self.claudeSession)", run: "84-4")
        await first.runtime.shutdown()
        // As a build before task 426 kept it: a folder of a number.
        let tracker = project + "/.tracker", fm = FileManager.default
        try fm.moveItem(atPath: tracker + "/routines/mail", toPath: tracker + "/84-mail")
        try fm.moveItem(atPath: tracker + "/84-mail/routine.md", toPath: tracker + "/84-mail/periodic.md")
        try? fm.removeItem(atPath: tracker + "/routines")
        let git = Process()
        git.executableURL = URL(fileURLWithPath: TrackerHistory.git() ?? "/usr/bin/git")
        git.arguments = ["-C", tracker, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qam", "before 426"]
        _ = try? git.run()
        git.waitUntilExit()

        let second = try await fixture.start()
        XCTAssertTrue(fm.fileExists(atPath: tracker + "/routines/mail/routine.md"))
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/84-mail"))
        let waiting = await second.daemon.trackerState.routine?.awaitingMove
        XCTAssertEqual(waiting, [])
        // The map goes before the window read the tracker: a helper that
        // restarts first moves nothing and knows it no more (the first
        // review, finding 5).
        let unread = await second.daemon.trackerEntries.first { $0.project == project }
        XCTAssertEqual(unread?.movedRoutines, ["84": "mail"], "before the window reads it")
        XCTAssertNil(unread?.revision, "no revision the window did not ask")
        _ = try await second.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let entries = await second.daemon.trackerEntries
        XCTAssertEqual(entries.first { $0.project == project }?.movedRoutines, ["84": "mail"])
        _ = try await second.daemon.handle(
            try Self.agent(.finishRun, ["task": .number(84), "outcome": .string("nothing"), "report": .string("")]),
            context: Self.sessionCaller)
        let header = try String(contentsOfFile: tracker + "/routines/mail/routine.md", encoding: .utf8)
        XCTAssertFalse(header.contains("run: 84-4"), header)
        await second.runtime.shutdown()
    }

    /// Such a session not yet in its run takes it by the number (Т23).
    func testARunLaunchedBeforeTheMoveApartIsTakenByItsNumber() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(project, running, phase: "launching", run: "349-4")
        _ = try await running.daemon.handle(try Self.agent(.takeTask, ["task": .number(349)]), context: Self.sessionCaller)
        let header = try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8)
        XCTAssertTrue(header.contains("run: 349-4 schedule"), header)
        XCTAssertTrue(header.contains("session: claude \(Self.claudeSession)"), header)
        await running.runtime.shutdown()
    }

    func testOnlyTheRunsHolderEndsItOrAddsTasksUnderIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineWithARun(project, running, phase: "agent", holder: "claude other-session")
        let end = try Self.agent(.finishRun, ["routine": .string("mail"), "outcome": .string("nothing"), "report": .string("")])
        let notHolder = await Self.sessionRefusal(end, running)
        XCTAssertEqual(notHolder, .routineNotRunning(.of("mail")))
        // `periodic`, as a saqlume-mcp started before task 393 sends it,
        // names the routine as `routine` does.
        for key in ["routine", "periodic"] {
            let add = try Self.agent(.addTask, ["title": .string("X"), key: .string("mail")])
            let notHolderAdds = await Self.sessionRefusal(add, running)
            XCTAssertEqual(notHolderAdds, .routineNotRunning(.of("mail")), key)
        }
        let failed = try? HelperRouteRequest.decode(
            kind: .finishRun, payload: ["routine": .string("mail"), "outcome": .string("failed"), "report": .string("")])
        XCTAssertNil(failed, "failed is the helper's")
        let going = await Self.sessionRefusal(try Self.agent(.runRoutine, ["routine": .string("mail")]), running)
        XCTAssertEqual(going, .routineRunning(.of("mail")))
        // A task's number is no routine's: the server's message names the
        // field.
        XCTAssertThrowsError(try Self.agent(.runRoutine, ["task": .number(1)])) { error in
            XCTAssertEqual(error as? TrackerRefusal, .routineByKey(nil))
        }
        // set_task names a task alone: a routine has no stages for a session.
        XCTAssertThrowsError(try Self.agent(.setTask, ["routine": .string("mail"), "status": .string("review")]))
    }
}

// MARK: - A session's edit of a periodic task (task 334)

extension TrackerRouteTests {
    /// A tracker with task 1 and periodic task 2 "Mail", which a session
    /// added with [schedule], its command waiting for the owner's Allow.
    private static func routineASessionAdded(
        _ project: String, _ running: RunningDaemon, _ fixture: DaemonFixture, schedule: [String: JSONValue]
    ) async throws {
        try await trackerWithATask(project, running)
        await running.daemon.runSamplingCycle()
        let event = HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: claudeSession,
            cwdBasename: "project", timestamp: fixture.clock.now(), prompt: "заведи проверку почты")
        _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        fixture.clock.advance(by: 60)
        _ = try await running.daemon.handle(try agent(.addTask, [
            "title": .string("Mail"), "quote": .string("заведи проверку почты"),
            "schedule": .object(schedule.merging(["key": .string("mail")]) { own, _ in own }),
        ]), context: sessionCaller)
    }

    /// The owner types [words] into the session's console now, by the
    /// fixture's clock.
    private static func ownerTyped(_ running: RunningDaemon, _ fixture: DaemonFixture, _ words: String) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: claudeSession,
            cwdBasename: "project", timestamp: fixture.clock.now(), prompt: words
        )), context: .unknown)
    }

    private static func string(_ value: JSONValue?) -> String? {
        if case let .string(text)? = value { return text } else { return nil }
    }

    /// The window's answer about task 2.
    private static func tab(_ project: String, _ running: RunningDaemon) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerTask, payload: ["project": .string(project), "routine": .string("mail")]),
            context: windowCaller)
    }

    /// The first edit of task 2 as an answer gives it.
    private static func firstEdit(_ answer: HelperRouteResponse) -> [String: JSONValue]? {
        guard case let .array(edits)? = answer.payload["edits"], case let .object(edit)? = edits.first else {
            return nil
        }
        return edit
    }

    private static func propose(_ fields: [String: JSONValue]) throws -> HelperRouteRequest {
        try agent(.proposeEdit, [
            "routine": .string("mail"), "reason": .string("a longer gap"), "verdict": .string("No defect: accuracy"),
            "recommend": .string("accept"),
        ].merging(fields) { $1 })
    }

    private func waits(_ running: RunningDaemon) async -> Bool? {
        let state = await running.daemon.trackerState
        return await state.routine?.summary.first { $0.key == .of("mail") }?.commandChanged
    }

    /// The window's list carries the routines apart from the items, by key
    /// with their stamps, and the closed ones as the rows of their own
    /// archive (task 426).
    func testTheWindowsListCarriesTheRoutinesApartAndTheirArchive() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineASessionAdded(
            project, running, fixture,
            schedule: ["rule": .string("every 30m"), "runner": .string("command"), "command": .string("tool/mail.sh")])

        func objects(_ value: JSONValue?) -> [[String: JSONValue]] {
            guard case let .array(values)? = value else { return [] }
            return values.compactMap { if case let .object(object) = $0 { object } else { nil } }
        }
        let live = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        let routines = objects(live.payload["routines"])
        XCTAssertEqual(routines.map { $0["key"] }, [.string("mail")])
        XCTAssertEqual(routines.first?["folder"], .string("routines/mail"))
        XCTAssertNotNil(routines.first?["stamp"], "a tab reads it again by its stamp")
        XCTAssertFalse(
            objects(live.payload["items"]).contains { $0["key"] != nil || $0["is_routine"] == .bool(true) },
            "no routine among the items")
        XCTAssertEqual(live.payload["routine_archive"], .array([]))

        _ = try await running.daemon.handle(
            try Self.change(
                project, ["kind": .string("routine"), "routine": .string("mail"), "action": .string("close"),
                          "status": .string("done")]),
            context: Self.windowCaller)
        let closed = try await running.daemon.handle(try Self.list(project), context: Self.windowCaller)
        XCTAssertEqual(closed.payload["routines"], .array([]))
        let rows = objects(closed.payload["routine_archive"])
        XCTAssertEqual(rows.map { $0["key"] }, [.string("mail")])
        XCTAssertEqual(rows.first?["status"], .string("done"))
        XCTAssertEqual(rows.first?["title"], .string("Mail"))
    }

    func testASessionProposesAnEditTheOwnerAcceptsAndTheSessionHearsOfIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineASessionAdded(
            project, running, fixture, schedule: ["rule": .string("every 30m"), "runner": .string("command"), "command": .string("tool/mail.sh")])

        let read = try await running.daemon.handle(try Self.agent(.describeTracker, ["routine": .string("mail")]), context: Self.sessionCaller)
        let base = try XCTUnwrap(Self.string(read.payload["base"]))
        XCTAssertEqual(read.payload["edits"], .array([]))

        let unjudged = await Self.sessionRefusal(
            try Self.agent(.proposeEdit, ["routine": .string("mail"), "reason": .string("r"), "title": .string("x")]), running)
        XCTAssertEqual(unjudged, .noVerdict)
        let proposed = try await running.daemon.handle(
            try Self.propose(["base": .string(base), "title": .string("Mail and chat"), "settings": .object(["rule": .string("every 1h")])]),
            context: Self.sessionCaller)
        XCTAssertEqual(proposed.payload["edit"], .number(1))
        let desks = await running.daemon.trackerState.desks
        let row = await desks[project]?.index().routine(.of("mail"))?.routine?.editOpen
        XCTAssertEqual(row, TrackerItemEditOpen(number: 1, session: "claude \(Self.claudeSession)", title: "a longer gap"))
        let summary = await running.daemon.trackerState.routine?.summary.first { $0.key == .of("mail") }
        XCTAssertEqual(summary?.editsOpen, 1)

        let tab = try await Self.tab(project, running)
        let edit = try XCTUnwrap(Self.firstEdit(tab))
        XCTAssertEqual(edit["state"], .string("edit"))
        XCTAssertEqual(edit["stale"], .bool(false))
        XCTAssertEqual(edit["touches_command"], .bool(false))
        XCTAssertNil(edit["script_print"])
        let waitingBefore = await waits(running)
        XCTAssertEqual(waitingBefore, true, "the session's command waits for the owner's Allow")

        _ = await Self.notice(running)
        try await Self.owner(project, running, [
            "kind": .string("decide_edit"), "routine": .string("mail"), "edit": .number(1),
            "decision": .string("accept"), "base": try XCTUnwrap(edit["base"]),
        ])
        let doc = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8))
        XCTAssertEqual(doc.title, "Mail and chat")
        XCTAssertEqual(doc.routineRule, .every(seconds: 3600))
        // An edit of the rule alone is no Allow of the command a session set
        // (review of the design, finding 2).
        let waitingAfter = await waits(running)
        XCTAssertEqual(waitingAfter, true, "the command still waits for the owner's Allow")
        let heard = await Self.notice(running)
        XCTAssertEqual(heard, "Saqlume: the owner accepted edit 1 of routine @mail \"Mail and chat\".")

        // Over the task as it was before the acceptance: refused.
        let stale = await Self.sessionRefusal(try Self.propose(["base": .string(base), "title": .string("Mail")]), running)
        XCTAssertEqual(stale, .routineEditStale(.of("mail"), nil))
        await running.runtime.shutdown()
    }

    func testAnAcceptedEditKeepsTheScriptTheOwnerAllowed() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineASessionAdded(
            project, running, fixture,
            schedule: ["rule": .string("every 30m"), "runner": .string("command"), "script": .string("echo hi\n")])
        let first = try await Self.tab(project, running)
        let shown = try XCTUnwrap(Self.string(first.payload["script_print"]))
        try await Self.owner(project, running, [
            "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
            "settings": Self.routineSettings(RoutineFormat.scriptCommand), "script_print": .string(shown),
        ])
        let allowed = await waits(running)
        XCTAssertEqual(allowed, false)

        // An edit of the limit alone leaves the allowed script allowed.
        _ = try await running.daemon.handle(
            try Self.propose(["settings": .object(["limit": .number(1200)])]), context: Self.sessionCaller)
        let limitTab = try await Self.tab(project, running)
        let limit = try XCTUnwrap(Self.firstEdit(limitTab))
        try await Self.owner(project, running, [
            "kind": .string("decide_edit"), "routine": .string("mail"), "edit": .number(1),
            "decision": .string("accept"), "base": try XCTUnwrap(limit["base"]),
        ])
        let kept = await waits(running)
        XCTAssertEqual(kept, false, "the script the owner allowed stays allowed")

        // An edit of the script waits for an Allow of the new text.
        _ = try await running.daemon.handle(
            try Self.propose(["script": .string("echo bye\n")]), context: Self.sessionCaller)
        let tab = try await Self.tab(project, running)
        guard case let .array(edits)? = tab.payload["edits"], case let .object(script)? = edits.last else {
            return XCTFail("the tab gives the edit")
        }
        XCTAssertEqual(script["script"], .string("echo bye\n"))
        XCTAssertEqual(script["script_print"], .string(RoutineSettings.scriptPrint(Data("echo bye\n".utf8))))
        XCTAssertEqual(script["script_after"], .string("echo bye\n"), "Allow shows the text it allows")
        let unallowed = await Self.routineRefusal(
            try Self.change(project, [
                "kind": .string("decide_edit"), "routine": .string("mail"), "edit": .number(2),
                "decision": .string("accept"), "base": try XCTUnwrap(script["base"]),
            ]), running)
        XCTAssertEqual(unallowed, .routineEditNeedsAllow(.of("mail"), 2))
        try await Self.owner(project, running, [
            "kind": .string("decide_edit"), "routine": .string("mail"), "edit": .number(2),
            "decision": .string("accept"), "base": try XCTUnwrap(script["base"]),
            "script_print": try XCTUnwrap(script["script_print"]),
        ])
        XCTAssertEqual(
            try String(contentsOfFile: project + "/.tracker/routines/mail/run.sh", encoding: .utf8), "echo bye\n")
        let newScript = await waits(running)
        XCTAssertEqual(newScript, false, "the Allow under the edit is the owner's Allow of its script")

        // An edit of the command with the script kept needs no second Allow.
        _ = try await running.daemon.handle(
            try Self.propose(["settings": .object(["command": .string("sh run.sh --quiet")])]),
            context: Self.sessionCaller)
        let tabAgain = try await Self.tab(project, running)
        guard case let .array(later)? = tabAgain.payload["edits"], case let .object(command)? = later.last else {
            return XCTFail("the tab gives the edit")
        }
        // The folder's run.sh is what runs after it: Allow shows it, though
        // the edit brings none (codex review of task 334, round 1, finding 1).
        XCTAssertEqual(command["script_after"], .string("echo bye\n"))
        // And what lies there now, the change marked against it (round 2,
        // finding 2).
        XCTAssertEqual(command["script_was"], .string("echo bye\n"))
        XCTAssertEqual(command["script_print"], .string(RoutineSettings.scriptPrint(Data("echo bye\n".utf8))))
        try await Self.owner(project, running, [
            "kind": .string("decide_edit"), "routine": .string("mail"), "edit": .number(3),
            "decision": .string("accept"), "base": try XCTUnwrap(command["base"]),
            "script_print": try XCTUnwrap(command["script_print"]),
        ])
        let commandEdited = await waits(running)
        XCTAssertEqual(commandEdited, false)
        await running.runtime.shutdown()
    }

    func testASessionDecidesAnEditOnTheOwnersWordsTypedAfterIt() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.routineASessionAdded(
            project, running, fixture,
            schedule: ["rule": .string("every 30m"), "runner": .string("command"), "command": .string("tool/mail.sh")])
        try await Self.ownerTyped(running, fixture, "бери правку")
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(try Self.propose(["title": .string("Mail and chat")]), context: Self.sessionCaller)
        // Typed before the edit: no word on it (review bar, Д9).
        let before = await Self.sessionRefusal(
            try Self.agent(.setEdit, [
                "routine": .string("mail"), "edit": .number(1), "decision": .string("accept"), "quote": .string("бери правку"),
            ]), running)
        XCTAssertEqual(before, .editWord(.of("mail"), 1))
        fixture.clock.advance(by: 5)
        try await Self.ownerTyped(running, fixture, "да, бери правку")
        let decided = try await running.daemon.handle(
            try Self.agent(.setEdit, [
                "routine": .string("mail"), "edit": .number(1), "decision": .string("accept"), "quote": .string("да, бери правку"),
            ]), context: Self.sessionCaller)
        XCTAssertEqual(decided.payload["state"], .string("accepted"))
        let doc = TrackerFormat.parse(
            try String(contentsOfFile: project + "/.tracker/routines/mail/routine.md", encoding: .utf8))
        XCTAssertEqual(doc.title, "Mail and chat")

        // An edit of the command only the owner's press accepts.
        _ = try await running.daemon.handle(
            try Self.propose(["settings": .object(["command": .string("tool/other.sh")])]), context: Self.sessionCaller)
        fixture.clock.advance(by: 5)
        try await Self.ownerTyped(running, fixture, "принимай")
        let press = await Self.sessionRefusal(
            try Self.agent(.setEdit, [
                "routine": .string("mail"), "edit": .number(2), "decision": .string("accept"), "quote": .string("принимай"),
            ]), running)
        XCTAssertEqual(press, .routineEditNeedsPress(.of("mail"), 2))
        await running.runtime.shutdown()
    }
}

// A session adds releases and moves tasks between them (task 419).
extension TrackerRouteTests {
    /// The release file in [folder], a whole path.
    private static func releaseFile(_ project: String, _ number: Int, folder: String) throws -> TrackerDocument {
        TrackerFormat.parse(try String(contentsOfFile: folder + "/release.md", encoding: .utf8))
    }

    /// add_release: a release whose feed names the session, never the next
    /// one, and nobody's lead.
    func testAddReleaseNamesTheSessionAndIsNotNext() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()

        let answer = try await Self.ask(running, .addRelease, ["title": .string("solo_lints 0.5.0")])

        XCTAssertEqual(answer.type, "tracker_release_added")
        XCTAssertEqual(answer.payload["number"], .number(4))
        let folder = try XCTUnwrap(answer.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(project + "/.tracker/4-"), folder)
        let added = await desk.index().item(4)
        let release = try XCTUnwrap(added)
        XCTAssertTrue(release.isRelease)
        XCTAssertFalse(release.next)
        XCTAssertNil(release.session, "adding it does not make the session its lead")
        XCTAssertEqual(Self.notes(try Self.releaseFile(project, 4, folder: folder)), ["added by tracker"])
        await running.runtime.shutdown()
    }

    /// move_task {release}: a done task in the archive goes from one open
    /// release into another; the answer says where it stands, the lead of
    /// the release it left hears of it, the caller does not, and both feeds
    /// name the session. Back out of the releases with 0; a move to where it
    /// stands is no move.
    func testMoveTaskIntoAReleaseTellsTheLeadsAndNotesTheFeeds() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)], as: Self.secondCaller)
        let added = try await Self.ask(running, .addRelease, ["title": .string("async_job_lints 0.3.0")])
        let folder = try XCTUnwrap(added.payload["folder"]?.text)
        _ = await Self.notice(running, session: Self.secondSession)
        _ = await Self.notice(running)

        let moved = try await Self.ask(running, .moveTask, ["task": .number(1), "release": .number(4)])

        XCTAssertEqual(moved.type, "tracker_moved")
        XCTAssertEqual(moved.payload["number"], .number(1))
        XCTAssertEqual(moved.payload["release"], .number(4))
        XCTAssertEqual(moved.payload["moved"], .bool(true))
        XCTAssertNil(moved.payload["folder"], "a done task has no folder")
        let row = await desk.index().archive?.row(1)
        XCTAssertEqual(row?.release, 4)
        let told = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            told,
            "Saqlume: session tracker moved task 1 \"a\" from release 3 \"release\" into release 4 "
                + "\"async_job_lints 0.3.0\".")
        let toCaller = await Self.notice(running)
        XCTAssertNil(toCaller)
        XCTAssertEqual(Self.notes(try Self.releaseFile(project)).last, "#1 moved out by tracker")
        XCTAssertEqual(Self.notes(try Self.releaseFile(project, 4, folder: folder)).last, "#1 moved in by tracker")

        // The window's card of the closed task names its release now.
        let card: HelperRouteResponse
        do {
            card = try await running.daemon.handle(
                try HelperRouteRequest.decode(
                    kind: .trackerArchivedTask, payload: ["project": .string(project), "number": .number(1)]),
                context: Self.windowCaller)
        } catch {
            return XCTFail("card: \(error)")
        }
        guard case let .object(item)? = card.payload["item"] else { return XCTFail("no item: \(card.payload)") }
        XCTAssertEqual(item["release"], .number(4))

        let again = try await Self.ask(running, .moveTask, ["task": .number(1), "release": .number(4)])
        XCTAssertEqual(again.payload["moved"], .bool(false))

        let out = try await Self.ask(running, .moveTask, ["task": .number(1), "release": .number(0)])
        XCTAssertEqual(out.payload["release"], .null)
        XCTAssertEqual(out.payload["moved"], .bool(true))
        XCTAssertEqual(Self.notes(try Self.releaseFile(project, 4, folder: folder)).last, "#1 moved out by tracker")
        await running.runtime.shutdown()
    }

    /// move_task {release, add} (task 420): a done task goes into a second
    /// release beside its first; the answer names both, the lead of the one
    /// it went into hears of it, the one it stays in does not. A move then
    /// names the release it leaves, else it is refused with both; the
    /// window's card names both.
    func testMoveTaskAddsATaskToASecondRelease() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project, second: true)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        let added = try await Self.ask(running, .addRelease, ["title": .string("async_job_lints 0.3.0")])
        let folder = try XCTUnwrap(added.payload["folder"]?.text)
        _ = try await Self.ask(running, .takeRelease, ["release": .number(4)], as: Self.secondCaller)
        _ = await Self.notice(running, session: Self.secondSession)
        _ = await Self.notice(running)

        let moved = try await Self.ask(
            running, .moveTask, ["task": .number(1), "release": .number(4), "add": .bool(true)])

        XCTAssertEqual(moved.payload["release"], .number(3))
        XCTAssertEqual(moved.payload["releases"], .array([.number(3), .number(4)]))
        XCTAssertEqual(moved.payload["moved"], .bool(true))
        let row = await desk.index().archive?.row(1)
        XCTAssertEqual(row?.releases, [3, 4])
        let told = await Self.notice(running, session: Self.secondSession)
        XCTAssertEqual(
            told, "Saqlume: session tracker moved task 1 \"a\" into release 4 \"async_job_lints 0.3.0\".")
        XCTAssertEqual(Self.notes(try Self.releaseFile(project, 4, folder: folder)).last, "#1 moved in by tracker")
        XCTAssertNotEqual(Self.notes(try Self.releaseFile(project)).last, "#1 moved out by tracker")

        do {
            _ = try await Self.ask(running, .moveTask, ["task": .number(1), "release": .number(0)])
            XCTFail("a taking out of a task in two releases names the one it leaves")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal, .releaseAmbiguous(1, [3, 4]))
            XCTAssertEqual(refusal.routeFailureCode, "tracker_release_ambiguous")
        }
        let out = try await Self.ask(
            running, .moveTask, ["task": .number(1), "release": .number(0), "from": .number(4)])
        XCTAssertEqual(out.payload["release"], .number(3))
        XCTAssertEqual(out.payload["releases"], .array([.number(3)]))

        let card = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerArchivedTask, payload: ["project": .string(project), "number": .number(1)]),
            context: Self.windowCaller)
        guard case let .object(item)? = card.payload["item"] else { return XCTFail("no item: \(card.payload)") }
        XCTAssertEqual(item["release"], .number(3))
        XCTAssertNil(item["also_in"])
        XCTAssertEqual(item["releases"], .array([.number(3)]))
        guard case let .object(row)? = card.payload["row"] else { return XCTFail("no row: \(card.payload)") }
        XCTAssertEqual(row["releases"], .array([.number(3)]))
        await running.runtime.shutdown()
    }

    /// A live task moves too: its note names the session, and the answer
    /// its folder.
    func testMoveTaskIntoAReleaseMovesALiveTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        try await Self.owner(project, running, ["kind": .string("add_task"), "title": .string("c")], delivered: nil)
        await running.daemon.runSamplingCycle()

        let moved = try await Self.ask(running, .moveTask, ["task": .number(4), "release": .number(3)])

        XCTAssertEqual(moved.payload["release"], .number(3))
        let folder = try XCTUnwrap(moved.payload["folder"]?.text)
        XCTAssertTrue(folder.hasPrefix(project + "/.tracker/4-"), folder)
        let task = await desk.index().item(4)
        XCTAssertEqual(task?.release, 3)
        let feed = try await Self.feed(4, desk, project)
        XCTAssertEqual(feed.last?.text.trimmingCharacters(in: .newlines), "release 3 by tracker")
        await running.runtime.shutdown()
    }

    /// What the window would not carry, a session does not either: an epic,
    /// a release, a closed release, a number of nothing; and the route takes
    /// exactly one of epic and release, after only with epic.
    func testMoveTaskIntoAReleaseRefusesWhatTheWindowWouldNot() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()

        let release = await Self.failureCode {
            try await Self.ask(running, .moveTask, ["task": .number(3), "release": .number(3)])
        }
        XCTAssertEqual(release, "tracker_no_such_item")
        let nothing = await Self.failureCode {
            try await Self.ask(running, .moveTask, ["task": .number(1), "release": .number(9)])
        }
        XCTAssertEqual(nothing, "tracker_no_such_item")
        for payload: [String: JSONValue] in [
            ["task": .number(1), "release": .number(3), "epic": .number(0)],
            ["task": .number(1), "release": .number(3), "after": .number(2)],
            ["task": .number(1), "release": .number(-1)],
            ["task": .number(1)],
        ] {
            XCTAssertThrowsError(try Self.agent(.moveTask, payload), "\(payload)")
        }
        await running.runtime.shutdown()
    }

    /// set_task review of a release takes composition: without it, or with
    /// another set, it is refused tracker_release_changed and nothing is
    /// handed over; with it, in any order, it is. A task or an epic takes no
    /// composition.
    func testAReleaseIsHandedOverWithItsComposition() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let desk = try await Self.releaseWithTwoTasks(project, running)
        await running.daemon.runSamplingCycle()
        _ = try await Self.ask(running, .takeRelease, ["release": .number(3)])
        for key in ["changes", "version", "verify", "build"] {
            _ = try await Self.ask(running, .setStage, ["release": .number(3), "stage": .string(key)])
        }
        _ = try await Self.ask(running, .setStage, [
            "release": .number(3), "stage": .string("acceptance"), "skip": .string("Nothing to run."),
        ])
        let before = try Self.releaseFile(project)

        let none = await Self.failureCode {
            try await Self.ask(running, .setTask, ["release": .number(3), "status": .string("review")])
        }
        XCTAssertEqual(none, "tracker_release_changed")
        let other = await Self.failureCode {
            try await Self.ask(running, .setTask, [
                "release": .number(3), "status": .string("review"), "composition": .array([.number(1)]),
            ])
        }
        XCTAssertEqual(other, "tracker_release_changed")
        XCTAssertEqual(try Self.releaseFile(project), before)

        _ = try await Self.ask(running, .setTask, [
            "release": .number(3), "status": .string("review"), "composition": .array([.number(2), .number(1)]),
        ])
        let handed = await desk.index().item(3)
        XCTAssertEqual(handed?.atGate, "acceptance")
        XCTAssertEqual(Self.notes(try Self.releaseFile(project)).last, "at gate acceptance by tracker\ncomposition: #1, #2")

        XCTAssertThrowsError(
            try Self.agent(.setTask, ["task": .number(1), "status": .string("review"), "composition": .array([])]))
        XCTAssertThrowsError(
            try Self.agent(.setTask, ["release": .number(3), "status": .string("open"), "composition": .array([])]))
        await running.runtime.shutdown()
    }
}

// MARK: - What the window and the sessions see of the types (task 424, step 7b)

extension TrackerRouteTests {
    /// A tracker with task 1 and the project's list [list] with the files
    /// of types [types].
    private static func typedTracker(
        _ project: String, _ running: RunningDaemon, list: String, types: [String: String]
    ) async throws {
        try await trackerWithATask(project, running)
        _ = try TrackerTypedProject.choice(in: project, workflow: TrackerTypedProject.list(list), types: types)
        await running.daemon.runSamplingCycle()
    }

    private static let goneIcon = "# Idea {sign: gone.svg, colour: violet}\n## Out {id: out, gate}\n"

    /// The list names the project's types to a session: its list's, then
    /// those a file gives off it, each with its name, whether a task may be
    /// given it, its sign and its problem; an icon that does not pass is its
    /// name, its problem the file's warning. set_type takes the post, and
    /// a key the project has not is refused with the list. A post's answer
    /// reads its intro after the first thing; its file broken, it says why
    /// it has no stages.
    func testASessionSeesTheProjectsTypesAndSetsAPost() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedTracker(
            project, running, list: "post feature idea",
            types: ["post": TrackerTypedProject.postFile, "idea": Self.goneIcon, "note": TrackerTypedProject.brokenPost])

        let list = try await running.daemon.handle(try Self.describe([:]), context: Self.sessionCaller)

        XCTAssertEqual(list.type, "tracker_overview")
        guard case let .array(types)? = list.payload["types"] else { return XCTFail("no types: \(list.payload)") }
        XCTAssertEqual(
            types.compactMap { $0.field("key") }, ["post", "feature", "idea", "bug", "debt", "note"].map(JSONValue.string))
        XCTAssertEqual(types.compactMap { $0.field("offered") }, [true, true, true, false, false, false].map(JSONValue.bool))
        for type in types {
            guard case let .object(fields) = type else { return XCTFail("not an object: \(type)") }
            XCTAssertEqual(Set(fields.keys), ["key", "name", "offered", "sign", "problem"])
        }
        XCTAssertEqual(types[0].field("name"), .string("Post"))
        XCTAssertEqual(types[0].field("sign"), .string("comment"))
        XCTAssertEqual(types[0].field("problem"), .null)
        XCTAssertEqual(types[1].field("sign"), .string("sparkles"))
        XCTAssertEqual(types[2].field("sign"), .string("gone.svg"))
        let icon = try XCTUnwrap(types[2].field("problem")?.text)
        XCTAssertTrue(icon.contains("The icon \"gone.svg\" is not there"), icon)
        let note = try XCTUnwrap(types[5].field("problem")?.text)
        XCTAssertTrue(note.contains("types/note.md, line "), note)
        XCTAssertEqual(types[5].field("sign"), .null)

        let set = try await running.daemon.handle(
            try Self.agent(.setType, ["task": .number(1), "type": .string("post")]), context: Self.sessionCaller)
        XCTAssertEqual(set.payload["type"], .string("post"))
        let folder = try XCTUnwrap(set.payload["folder"]?.text)
        let doc = TrackerFormat.parse(try String(contentsOfFile: folder + "/task.md", encoding: .utf8))
        XCTAssertEqual(doc.taskType, TrackerTypedProject.post)
        for key in ["chore", "note"] {
            let refused = await Self.failureCode {
                try await running.daemon.handle(
                    try Self.agent(.setType, ["task": .number(1), "type": .string(key)]), context: Self.sessionCaller)
            }
            XCTAssertEqual(refused, "tracker_bad_type", key)
        }

        let read = try await running.daemon.handle(try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(read.payload["stages"].map { stages -> [JSONValue] in
            guard case let .array(all) = stages else { return [] }
            return all.compactMap { $0.field("id") }
        }, [.string("draft"), .string("out")])
        XCTAssertTrue(read.payload["first_thing"]?.text?.hasSuffix("\n\nAbout a post.") ?? false, "\(read.payload)")
        XCTAssertNil(read.payload["type_problem"])

        try TrackerTypedProject.brokenPost.write(
            toFile: project + "/.tracker/types/post.md", atomically: true, encoding: .utf8)
        let broken = try await running.daemon.handle(
            try Self.describe(["task": .number(1)]), context: Self.sessionCaller)
        XCTAssertEqual(broken.payload["stages"], .array([]))
        let why = try XCTUnwrap(broken.payload["type_problem"]?.text, "\(broken.payload)")
        XCTAssertTrue(why.hasPrefix("Task 1 is of type post, and no stages go with it here: "), why)
        await running.runtime.shutdown()
    }

    /// «Показать, что действует» writes, after the workflow, each type of
    /// the choice: its heading with its key, where it comes from, the
    /// standard by its word, its intro and its stages built; one that does
    /// not apply, why. The file is to read: nothing parses it.
    func testShowEffectiveWritesEachTypeAfterTheWorkflow() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedTracker(
            project, running, list: "post feature note",
            types: ["post": TrackerTypedProject.postFile, "note": TrackerTypedProject.brokenPost])

        let shown = try await Self.workflow(
            running, ["action": .string("show_effective"), "project": .string(project)])

        let text = try XCTUnwrap(Self.read(try XCTUnwrap(shown.payload["path"]?.text)))
        XCTAssertEqual(text.components(separatedBy: "{types: post feature note}").count - 1, 1, text)
        let post = try XCTUnwrap(text.range(of: "\n# Type: Post {type: post}\n"), text)
        let feature = try XCTUnwrap(text.range(of: "\n# Type: Feature {type: feature}\n"), text)
        let note = try XCTUnwrap(text.range(of: "\n# Type: note {type: note}\n"), text)
        let bug = try XCTUnwrap(text.range(of: "\n# Type: Bug {type: bug}\n"), text)
        XCTAssertLessThan(post.lowerBound, feature.lowerBound)
        XCTAssertLessThan(feature.lowerBound, note.lowerBound)
        XCTAssertLessThan(note.lowerBound, bug.lowerBound)
        // The workflow first, whole: its epic before the types.
        let epic = try XCTUnwrap(text.range(of: "\n# Epic"), text)
        XCTAssertLessThan(epic.lowerBound, post.lowerBound)
        let postPart = String(text[post.upperBound..<feature.lowerBound])
        XCTAssertTrue(
            postPart.hasPrefix(
                "\nFrom: \(project)/.tracker/types/post.md\n\nAbout a post.\n\n## Draft {id: draft}\nWrite it.\n\n"
                    + "## Out {id: out, gate}\nPublish it.\n"), postPart)
        let featurePart = String(text[feature.upperBound..<note.lowerBound])
        XCTAssertTrue(featurePart.hasPrefix("\nFrom: the standard\n\n## "), featurePart)
        XCTAssertFalse(featurePart.contains("except:"), featurePart)
        XCTAssertFalse(featurePart.contains("{type: "), featurePart)
        let notePart = String(text[note.upperBound..<bug.lowerBound])
        XCTAssertTrue(notePart.hasPrefix("\nDoes not apply: types/note.md, line "), notePart)
        XCTAssertFalse(notePart.contains("## "), notePart)
        await running.runtime.shutdown()
    }

    /// The analytics of one type count its tasks alone, by its stages and
    /// gates and the rules of its files; without a type, as before; a key
    /// the project has not is refused with its types.
    func testAnalyticsOfOneTypeCountItsTasksByItsStages() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post feature"),
            types: ["post": TrackerTypedProject.postFile], type: TrackerTypedProject.post)
        try await Self.owner(
            project, running,
            ["kind": .string("add_task"), "title": .string("Fix the logout"), "type": .string("feature")])
        _ = try await Self.typedRule(project, running, stage: "draft")
        func stages(_ answer: HelperRouteResponse) -> [JSONValue] {
            guard case let .array(all)? = answer.payload["stages"] else { return [] }
            return all.compactMap { $0.field("stage") }
        }
        func rules(_ answer: HelperRouteResponse) -> [JSONValue] {
            guard case let .array(all)? = answer.payload["rules"] else { return [] }
            return all.compactMap { $0.field("stage") }
        }

        let posts = try await running.daemon.handle(
            try Self.analytics(project, ["type": .string("post")]), context: Self.windowCaller)

        XCTAssertEqual(posts.payload["tasks"], .number(1))
        XCTAssertEqual(stages(posts), [.string("draft"), .string("out")])
        XCTAssertEqual(posts.payload["gates"], .array([.string("out")]))
        XCTAssertEqual(rules(posts), [.string("draft")])

        // Without a type, by the cycles of every type that applies: the
        // feature's stages, then the post's of its own, its rule and its
        // gate among them (review of task 424, round 1, finding 6).
        let all = try await running.daemon.handle(try Self.analytics(project), context: Self.windowCaller)
        XCTAssertEqual(all.payload["tasks"], .number(2))
        XCTAssertEqual(stages(all).first, .string("requirements"))
        XCTAssertEqual(rules(all), [.string("draft")])
        let features = try await running.daemon.handle(
            try Self.analytics(project, ["type": .string("feature")]), context: Self.windowCaller)
        XCTAssertEqual(features.payload["tasks"], .number(1))
        XCTAssertEqual(stages(all), stages(features) + [.string("draft"), .string("out")])
        guard case let .array(allGates)? = all.payload["gates"], case let .array(featureGates)? = features.payload["gates"]
        else { return XCTFail("no gates: \(all.payload)") }
        XCTAssertEqual(allGates, featureGates + [.string("out")])
        XCTAssertEqual(rules(features), [])

        let refused = await Self.failureCode {
            try await running.daemon.handle(
                try Self.analytics(project, ["type": .string("chore")]), context: Self.windowCaller)
        }
        XCTAssertEqual(refused, "tracker_bad_type")
        XCTAssertThrowsError(try Self.analytics(project, ["type": .string("Chore!")]))
        XCTAssertThrowsError(try Self.analytics(project, ["type": .number(1)]))
        await running.runtime.shutdown()
    }
}

// MARK: - «New type…» and «Sign and colour…» (task 424, step 8)

// `new_type` and `type_look` of `tracker_workflow`: step 8 of
// `docs/records/2026-12-21-types-in-own-files-plan.md`, «Как заводится новый
// тип» of `docs/records/2026-12-19-types-in-own-files-design.md`.
extension TrackerRouteTests {
    private static func newType(
        _ project: String, _ running: RunningDaemon, _ fields: [String: JSONValue]
    ) async throws -> HelperRouteResponse {
        try await workflow(
            running, ["action": .string("new_type"), "project": .string(project)].merging(fields) { $1 })
    }

    private static func typeLook(
        _ project: String, _ running: RunningDaemon, _ fields: [String: JSONValue]
    ) async throws -> HelperRouteResponse {
        try await workflow(
            running, ["action": .string("type_look"), "project": .string(project)].merging(fields) { $1 })
    }

    /// [data] as the file [name] in a folder beside the project, outside
    /// its tracker: a file the owner picked. Answers its path.
    private static func picked(_ project: String, _ name: String, _ data: Data) throws -> String {
        let folder = (project as NSString).deletingLastPathComponent + "/picked"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = folder + "/" + name
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private static func bytes(_ path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    /// The files the last commit of the tracker changed, each with its
    /// letter: A added, M changed, D deleted.
    private static func headFiles(git: String, in folder: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["show", "--name-status", "--format=", "HEAD"]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
            .map { $0.replacingOccurrences(of: "\t", with: " ") }.sorted()
    }

    private static func typesEntries(_ project: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: project + "/.tracker/types")) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    /// A type from nothing is one gate that applies at once, its key the
    /// slug of its name; it goes last into the list the project's
    /// `workflow.md` names, and is committed as one.
    func testANewTypeFromNothingIsOneGateLastInTheList() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try TrackerTypedProject.list("feature bug").write(
            toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)

        let answer = try await Self.newType(
            project, running, ["name": .string("Пост"), "sign": .string("comment"), "colour": .string("orange")])
        let path = Self.typeFile(project, "post")
        XCTAssertEqual(answer.payload["key"], .string("post"))
        XCTAssertEqual(answer.payload["path"], .string(path))
        XCTAssertEqual(answer.payload["origin"], .string("project"))
        let text = try XCTUnwrap(Self.read(path))
        XCTAssertTrue(text.contains("\n# Пост {sign: comment, colour: orange}\n"), text)
        // The comment says the set, the palette, an icon of one's own and
        // the special keys.
        XCTAssertTrue(text.hasPrefix("<!--"), text)
        XCTAssertTrue(text.contains(TrackerTypeSigns.names.joined(separator: " ")), text)
        XCTAssertTrue(text.contains(TrackerTypeColours.names.joined(separator: " ")), text)
        XCTAssertTrue(text.contains("sign: name.svg") && text.contains("design") && text.contains("build"), text)
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), TrackerTypedProject.list("feature bug post"))

        let choice = await running.daemon.trackerWorkflow(project: project)
        let post = try XCTUnwrap(choice.type(TrackerTypedProject.post))
        XCTAssertEqual(post.cycle?.stages.map(\.id), ["done"])
        XCTAssertEqual(post.cycle?.stages.last?.gate, true)
        XCTAssertEqual(post.name, "Пост")
        XCTAssertEqual(post.sign, .set("comment"))
        XCTAssertEqual(post.colour, "orange")
        XCTAssertFalse(post.intro.isEmpty)
        XCTAssertFalse(post.intro.contains("<!--"), post.intro)
        XCTAssertNil(post.problem)
        XCTAssertEqual(choice.typeFiles.first { $0.path == path }?.warnings, [])
        XCTAssertEqual(choice.types.filter(\.offered).map(\.key.rawValue), ["feature", "bug", "post"])
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "New type post")
        await running.runtime.shutdown()
    }

    /// A type over the feature is an addition `extends feature` of its
    /// heading alone: it goes by the feature's stages.
    func testANewTypeOverTheFeatureExtendsIt() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try TrackerTypedProject.list("feature bug debt").write(
            toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)

        let answer = try await Self.newType(
            project, running, ["name": .string("Release notes"), "base": .string("feature"), "colour": .string("teal")])
        XCTAssertEqual(answer.payload["key"], .string("release-notes"))
        let text = try XCTUnwrap(Self.read(Self.typeFile(project, "release-notes")))
        XCTAssertTrue(text.hasPrefix("<!-- saqlume-workflow: extends feature -->\n<!--"), text)
        XCTAssertTrue(text.hasSuffix("\n# Release notes {colour: teal}\n"), text)
        XCTAssertFalse(text.contains("\n## "), text)
        XCTAssertEqual(
            Self.read(Self.projectWorkflow(project)), TrackerTypedProject.list("feature bug debt release-notes"))
        let choice = await running.daemon.trackerWorkflow(project: project)
        let notes = try XCTUnwrap(choice.type(TrackerTypeKey(rawValue: "release-notes")!))
        XCTAssertEqual(notes.cycle?.stages.map(\.id), choice.type(.feature)?.cycle?.stages.map(\.id))
        XCTAssertEqual(notes.colour, "teal")
        XCTAssertTrue(notes.offered)
        await running.runtime.shutdown()
    }

    /// An `except` and a type section written beforehand for the key of a
    /// type to come do not stop it: the feature's stages stay the same,
    /// and only the new type takes them as they say (review of task 424,
    /// round 1, finding 10).
    func testANewTypeTheFeatureAlreadyNamesIsMade() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let workflow =
            TrackerWorkflowDocument.extendsMark
            + "\n# Task {types: feature bug}\n\n## Design {id: design, except: post}\n\n"
            + "## Build {id: build}\n### Posts {type: post}\nOnly a post's.\n"
        try workflow.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        let before = await running.daemon.trackerWorkflow(project: project)

        let answer = try await Self.newType(
            project, running, ["name": .string("Post"), "base": .string("feature"), "sign": .string("comment")])
        XCTAssertEqual(answer.payload["key"], .string("post"))
        let choice = await running.daemon.trackerWorkflow(project: project)
        let post = try XCTUnwrap(choice.type(TrackerTypedProject.post)?.cycle)
        XCTAssertNil(post.stage("design"))
        XCTAssertTrue(post.stage("build")?.text.hasSuffix("\n\nOnly a post's.") ?? false, post.stage("build")?.text ?? "")
        for key in [TrackerTypeKey.feature, .bug] {
            XCTAssertEqual(
                choice.type(key)?.cycle?.stages.map(\.text), before.type(key)?.cycle?.stages.map(\.text), "\(key)")
            XCTAssertEqual(
                choice.type(key)?.cycle?.stages.map(\.id), before.type(key)?.cycle?.stages.map(\.id), "\(key)")
        }
        await running.runtime.shutdown()
    }

    /// A new icon is not written over a picture another type's file names:
    /// it goes in under a name no file names, `<key>-2.<ext>`, and the
    /// other type keeps its own (review of task 424, round 1, finding 11).
    func testANewIconLeavesThePictureOfAnotherType() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let post = TrackerTypedProject.postFile.replacingOccurrences(of: "sign: comment", with: "sign: post.png")
        let digest = "<!-- saqlume-workflow: extends post -->\n# Digest {sign: post.png}\n"
        let notes = "# Notes {sign: notes.png}\n## Out {id: out, gate}\n"
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post digest notes"),
            types: ["post": post, "digest": digest, "notes": notes], type: TrackerTypedProject.post)
        let shared = TrackerTypedProject.png(colourType: 6, after: [TrackerTypedProject.chunk("tEXt", Data("a".utf8))])
        try shared.write(to: URL(fileURLWithPath: project + "/.tracker/types/post.png"))
        try shared.write(to: URL(fileURLWithPath: project + "/.tracker/types/notes.png"))
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()

        let picked = TrackerTypedProject.png(colourType: 6)
        XCTAssertNotEqual(picked, shared)
        _ = try await Self.typeLook(
            project, running, ["key": .string("post"), "icon": .string(try Self.picked(project, "a.png", picked))])
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/post.png"), shared)
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/post-2.png"), picked)
        XCTAssertTrue(Self.read(Self.typeFile(project, "post"))?.contains("# Post {sign: post-2.png}\n") ?? false)
        var choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(TrackerTypeKey(rawValue: "digest")!)?.sign, .file("post.png"))
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.sign, .file("post-2.png"))

        // So with a new type whose key names a picture another type's file
        // names: the notes' file gone, the digest's names its picture.
        try FileManager.default.removeItem(atPath: Self.typeFile(project, "notes"))
        try "<!-- saqlume-workflow: extends post -->\n# Digest {sign: notes.png}\n".write(
            toFile: Self.typeFile(project, "digest"), atomically: true, encoding: .utf8)
        await desks[project]?.rescan()
        _ = try await Self.newType(
            project, running, ["name": .string("Notes"), "icon": .string(try Self.picked(project, "b.png", picked))])
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/notes.png"), shared)
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/notes-2.png"), picked)
        choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(TrackerTypeKey(rawValue: "notes")!)?.sign, .file("notes-2.png"))
        XCTAssertEqual(choice.type(TrackerTypeKey(rawValue: "digest")!)?.sign, .file("notes.png"))
        await running.runtime.shutdown()
    }

    /// A project without a `workflow.md` of its own gets an addition with
    /// the whole list that applies and the new key: the standard types stay
    /// in its choice, going as before.
    func testANewTypeInAProjectWithoutItsWorkflowKeepsTheStandardTypes() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let before = await running.daemon.trackerWorkflow(project: project)

        let answer = try await Self.newType(project, running, ["name": .string("Post")])
        XCTAssertEqual(
            Self.read(Self.projectWorkflow(project)),
            TrackerWorkflowDocument.extendsMark + "\n\n# Task {types: feature bug debt post}\n")
        XCTAssertEqual(answer.payload["origin"], .string("project"))
        XCTAssertEqual(answer.payload["base"], .string("standard"))
        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.types.filter(\.offered).map(\.key.rawValue), ["feature", "bug", "debt", "post"])
        for key in TrackerTypeKey.standard {
            XCTAssertEqual(choice.type(key)?.cycle, before.type(key)?.cycle, "\(key)")
        }
        let post = try XCTUnwrap(choice.type(TrackerTypedProject.post))
        XCTAssertTrue(Self.read(Self.typeFile(project, "post"))?.contains("\n# Post\n") ?? false)
        XCTAssertNil(post.sign)
        XCTAssertEqual(post.colour, "grey")
        await running.runtime.shutdown()
    }

    /// The task heading of an addition without `types` takes the list that
    /// applies and the new key; the rest of the file stays as it was.
    func testANewTypeGivesATaskHeadingWithoutTheListOne() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let addition = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build {id: build}\nRun the linter.\n"
        try addition.write(toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)

        _ = try await Self.newType(project, running, ["name": .string("Post")])
        XCTAssertEqual(
            Self.read(Self.projectWorkflow(project)),
            addition.replacingOccurrences(of: "# Task\n", with: "# Task {types: feature bug debt post}\n"))
        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.types.filter(\.offered).map(\.key.rawValue), ["feature", "bug", "debt", "post"])
        XCTAssertTrue(choice.type(.feature)?.cycle?.stage("build")?.text.contains("Run the linter.") ?? false)
        await running.runtime.shutdown()
    }

    /// A key the project has a type of, by any file, a file in its folder
    /// of types, a name that keeps no key, and a base the project has not:
    /// each is refused, and nothing is written.
    func testANewTypeOfATakenKeyOrNoKeyIsRefused() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try FileManager.default.createDirectory(atPath: project + "/.tracker/types", withIntermediateDirectories: true)
        try TrackerTypedProject.postFile.write(
            toFile: Self.typeFile(project, "stray"), atomically: true, encoding: .utf8)
        // The file written by hand goes into the history as a change made
        // outside: at once, and not by the watch's look in the middle of
        // the count, which under load came after it.
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        let commits = Self.subjects(git: git, in: project + "/.tracker")
        XCTAssertEqual(commits.first, "Changed outside saqlume")

        for (name, code) in [
            ("Bug", "tracker_type_exists"), ("Stray", "tracker_type_exists"), ("!!!", "tracker_bad_type_name"),
            ("None", "tracker_bad_type_name"), ("", "tracker_bad_type_name"), ("a {b}", "tracker_bad_type_name"),
            ("a\nb", "tracker_bad_type_name"), (String(repeating: "x", count: 61), "tracker_bad_type_name"),
        ] {
            let refused = await Self.failureCode { try await Self.newType(project, running, ["name": .string(name)]) }
            XCTAssertEqual(refused, code, name)
        }
        let based = await Self.failureCode {
            try await Self.newType(project, running, ["name": .string("Digest"), "base": .string("post")])
        }
        XCTAssertEqual(based, "tracker_bad_type")
        XCTAssertNil(Self.read(Self.projectWorkflow(project)))
        XCTAssertEqual(Self.typesEntries(project), ["stray.md"])
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker"), commits)
        await running.runtime.shutdown()
    }

    /// An icon of one's own goes in beside the type's file under its key,
    /// in the same commit: a PNG with transparency and an SVG, by the
    /// extension in lower case. A PNG with none, another kind of file or a
    /// link is refused, and nothing at all is written.
    func testANewTypeCopiesItsOwnIconOnceItPasses() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        try TrackerTypedProject.list("feature").write(
            toFile: Self.projectWorkflow(project), atomically: true, encoding: .utf8)
        // Committed as a change made outside before the count, as in
        // testANewTypeOfATakenKeyOrNoKeyIsRefused.
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        let commits = Self.subjects(git: git, in: project + "/.tracker")
        XCTAssertEqual(commits.first, "Changed outside saqlume")

        let opaque = try Self.picked(project, "opaque.png", TrackerTypedProject.png(colourType: 2))
        let photo = try Self.picked(project, "photo.jpg", TrackerTypedProject.png(colourType: 6))
        let link = (project as NSString).deletingLastPathComponent + "/picked/link.png"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: photo)
        for icon in [opaque, photo, link] {
            let refused = await Self.failureCode {
                try await Self.newType(
                    project, running, ["name": .string("Post"), "sign": .string("comment"), "icon": .string(icon)])
            }
            XCTAssertEqual(refused, "tracker_bad_icon", icon)
        }
        XCTAssertEqual(Self.typesEntries(project), [])
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), TrackerTypedProject.list("feature"))
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker"), commits)

        let alpha = TrackerTypedProject.png(colourType: 6)
        let png = try Self.picked(project, "Megaphone.PNG", alpha)
        _ = try await Self.newType(
            project, running, ["name": .string("Post"), "sign": .string("comment"), "icon": .string(png)])
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/post.png"), alpha)
        XCTAssertTrue(Self.read(Self.typeFile(project, "post"))?.contains("\n# Post {sign: post.png}\n") ?? false)
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "New type post")
        XCTAssertEqual(
            Self.headFiles(git: git, in: project + "/.tracker"),
            ["A types/post.md", "A types/post.png", "M workflow.md"])
        let svg = try Self.picked(project, "icon.SVG", Data("<svg/>".utf8))
        _ = try await Self.newType(project, running, ["name": .string("Digest"), "icon": .string(svg)])
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/digest.svg"), Data("<svg/>".utf8))
        XCTAssertEqual(Self.typesEntries(project), ["digest.md", "digest.svg", "post.md", "post.png"])
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "New type digest")

        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.icon?.path, project + "/.tracker/types/post.png")
        XCTAssertEqual(choice.type(TrackerTypeKey(rawValue: "digest")!)?.sign, .file("digest.svg"))
        XCTAssertEqual(Self.read(Self.projectWorkflow(project)), TrackerTypedProject.list("feature post digest"))
        await running.runtime.shutdown()
    }

    /// «Sign and colour…» of a type of the project changes only the tags of
    /// its heading; a tag not sent is taken away.
    func testTypeLookChangesOnlyTheHeadingOfTheProjectsType() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post"),
            types: ["post": TrackerTypedProject.postFile], type: TrackerTypedProject.post)

        let answer = try await Self.typeLook(
            project, running, ["key": .string("post"), "sign": .string("pencil"), "colour": .string("blue")])
        XCTAssertEqual(answer.payload["key"], .string("post"))
        XCTAssertEqual(answer.payload["path"], .string(Self.typeFile(project, "post")))
        XCTAssertEqual(
            Self.read(Self.typeFile(project, "post")),
            TrackerTypedProject.postFile.replacingOccurrences(
                of: "{sign: comment, colour: orange}", with: "{sign: pencil, colour: blue}"))
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "Sign and colour of type post")
        var choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.sign, .set("pencil"))
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.colour, "blue")

        _ = try await Self.typeLook(project, running, ["key": .string("post"), "colour": .string("green")])
        XCTAssertEqual(
            Self.read(Self.typeFile(project, "post")),
            TrackerTypedProject.postFile.replacingOccurrences(of: "{sign: comment, colour: orange}", with: "{colour: green}"))
        choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertNil(choice.type(TrackerTypedProject.post)?.sign)
        await running.runtime.shutdown()
    }

    /// A standard type the project has no file of gets one, an addition of
    /// a heading alone: its look changes in this project, its stages and
    /// the sign it does not name stay the standard's.
    func testTypeLookOfTheStandardBugMakesAnAddition() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let before = await running.daemon.trackerWorkflow(project: project)

        _ = try await Self.typeLook(project, running, ["key": .string("bug"), "colour": .string("blue")])
        XCTAssertEqual(
            Self.read(Self.typeFile(project, "bug")), TrackerWorkflowDocument.extendsMark + "\n# Bug {colour: blue}\n")
        XCTAssertNil(Self.read(Self.projectWorkflow(project)))
        let choice = await running.daemon.trackerWorkflow(project: project)
        let bug = try XCTUnwrap(choice.type(.bug))
        XCTAssertEqual(bug.colour, "blue")
        XCTAssertEqual(bug.sign, .set("bug"))
        XCTAssertEqual(bug.origin, .project)
        XCTAssertEqual(bug.cycle, before.type(.bug)?.cycle)
        await running.runtime.shutdown()
    }

    /// A file of the project with no `#` heading, as an owner's rule makes
    /// one (step 6), gets the heading after its mark, before its stages.
    func testTypeLookPutsTheHeadingIntoAFileWithoutOne() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let feature = TrackerWorkflowDocument.extendsMark + "\n\n## Build {id: build}\nRun the linter.\n"
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("feature bug debt"), types: ["feature": feature],
            type: .feature)
        let before = await running.daemon.trackerWorkflow(project: project)

        _ = try await Self.typeLook(project, running, ["key": .string("feature"), "colour": .string("green")])
        XCTAssertEqual(
            Self.read(Self.typeFile(project, "feature")),
            TrackerWorkflowDocument.extendsMark + "\n# Feature {colour: green}\n\n## Build {id: build}\nRun the linter.\n")
        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(.feature)?.colour, "green")
        XCTAssertEqual(choice.type(.feature)?.cycle?.stage("build")?.text, before.type(.feature)?.cycle?.stage("build")?.text)
        XCTAssertTrue(choice.type(.feature)?.cycle?.stage("build")?.text.contains("Run the linter.") ?? false)
        await running.runtime.shutdown()
    }

    /// A new icon goes in under the type's key; the one the file named
    /// before goes away in the same commit when no other file of types
    /// names it, and stays when one does.
    func testTypeLookDropsTheOldIconNoFileNames() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        let post = TrackerTypedProject.postFile.replacingOccurrences(of: "sign: comment", with: "sign: post.svg")
        let digest = "<!-- saqlume-workflow: extends post -->\n# Digest {sign: post.png}\n"
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post digest"),
            types: ["post": post, "digest": digest], type: TrackerTypedProject.post)
        try "<svg/>".write(toFile: project + "/.tracker/types/post.svg", atomically: true, encoding: .utf8)
        // Into the history, as an edit from outside.
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "Changed outside saqlume")

        let alpha = TrackerTypedProject.png(colourType: 6)
        _ = try await Self.typeLook(
            project, running,
            ["key": .string("post"), "colour": .string("orange"), "icon": .string(try Self.picked(project, "a.png", alpha))])
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/post.png"), alpha)
        XCTAssertEqual(Self.typesEntries(project), ["digest.md", "post.md", "post.png"])
        XCTAssertTrue(Self.read(Self.typeFile(project, "post"))?.contains("# Post {sign: post.png, colour: orange}\n") ?? false)
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "Sign and colour of type post")
        XCTAssertEqual(
            Self.headFiles(git: git, in: project + "/.tracker"),
            ["A types/post.png", "D types/post.svg", "M types/post.md"])

        // The digest names post.png too: it stays when the post takes a
        // sign of the set.
        _ = try await Self.typeLook(
            project, running, ["key": .string("post"), "sign": .string("eye"), "colour": .string("orange")])
        XCTAssertEqual(Self.typesEntries(project), ["digest.md", "post.md", "post.png"])
        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(TrackerTypeKey(rawValue: "digest")!)?.icon?.path, project + "/.tracker/types/post.png")
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.sign, .set("eye"))
        await running.runtime.shutdown()
    }

    /// A type's file saved after the window read it is not written over:
    /// the save stays, and no icon is left behind. So with the project's
    /// `workflow.md` saved under a new type: the type's file written first
    /// goes away again.
    func testATypesFileChangedMeanwhileIsRefused() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.typedRules(
            project, running, workflow: TrackerTypedProject.list("post"),
            types: ["post": TrackerTypedProject.postFile], type: TrackerTypedProject.post)
        let desks = await running.daemon.trackerState.desks
        let desk = try XCTUnwrap(desks[project])
        let saved = TrackerTypedProject.postFile.replacingOccurrences(of: "Write it.", with: "Write it well.")
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, path in try? Data(saved.utf8).write(to: URL(fileURLWithPath: path)) }))

        let icon = try Self.picked(project, "a.png", TrackerTypedProject.png(colourType: 6))
        let refused = await Self.failureCode {
            try await Self.typeLook(
                project, running, ["key": .string("post"), "sign": .string("eye"), "icon": .string(icon)])
        }
        XCTAssertEqual(refused, "tracker_workflow_changed")
        XCTAssertEqual(Self.read(Self.typeFile(project, "post")), saved)
        XCTAssertEqual(Self.typesEntries(project), ["post.md"])

        let list = "<!-- saqlume-workflow: extends -->\n# Task {types: feature post}\n"
        let workflow = Self.projectWorkflow(project)
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, _ in try? Data(list.utf8).write(to: URL(fileURLWithPath: workflow)) }))
        let again = await Self.failureCode { try await Self.newType(project, running, ["name": .string("Digest")]) }
        XCTAssertEqual(again, "tracker_workflow_changed")
        XCTAssertEqual(Self.read(workflow), list)
        XCTAssertEqual(Self.typesEntries(project), ["post.md"])
        await running.runtime.shutdown()
    }

    /// A type the project has not takes no look.
    func testTypeLookOfATypeTheProjectHasNotIsRefused() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)

        let unknown = await Self.failureCode {
            try await Self.typeLook(project, running, ["key": .string("post"), "colour": .string("blue")])
        }
        XCTAssertEqual(unknown, "tracker_bad_type")
        XCTAssertEqual(Self.typesEntries(project), [])
        await running.runtime.shutdown()
    }

    /// [text] as the project's `workflow.md`, committed as an edit from
    /// outside.
    private static func outsideWorkflow(_ text: String, _ project: String, _ running: RunningDaemon) async throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: projectWorkflow(project)))
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
    }

    /// The feature whose file is the task heading of the project's addition,
    /// as saqlume's: its look goes into that heading's tags, the rest of
    /// the file, its list, CRLF ends and byte order mark as they were; its
    /// icon into the project's folder of types.
    func testTypeLookOfTheFeatureOfAnAdditionChangesItsTaskHeading() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let saqlume = TrackerTypeChoiceFixtures.saqlume.replacingOccurrences(
            of: "\n# Задача\n", with: "\n# Задача {types: feature bug debt}\n")
        let text = "\u{FEFF}" + saqlume.replacingOccurrences(of: "\n", with: "\r\n")
        try await Self.outsideWorkflow(text, project, running)
        let before = await running.daemon.trackerWorkflow(project: project)

        let icon = TrackerTypedProject.png(colourType: 6)
        let answer = try await Self.typeLook(
            project, running,
            [
                "key": .string("feature"), "colour": .string("green"),
                "icon": .string(try Self.picked(project, "a.png", icon)),
            ])
        XCTAssertEqual(answer.payload["key"], .string("feature"))
        XCTAssertEqual(answer.payload["path"], .string(Self.projectWorkflow(project)))
        // By the bytes: a read as a string drops the byte order mark.
        XCTAssertEqual(
            Self.bytes(Self.projectWorkflow(project)),
            Data(
                text.replacingOccurrences(
                    of: "\r\n# Задача {types: feature bug debt}\r\n",
                    with: "\r\n# Задача {types: feature bug debt, sign: feature.png, colour: green}\r\n").utf8))
        XCTAssertEqual(Self.bytes(project + "/.tracker/types/feature.png"), icon)
        XCTAssertEqual(Self.typesEntries(project), ["feature.png"])
        XCTAssertEqual(Self.subjects(git: git, in: project + "/.tracker").first, "Sign and colour of type feature")
        XCTAssertEqual(Self.headFiles(git: git, in: project + "/.tracker"), ["A types/feature.png", "M workflow.md"])
        var choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(.feature)?.sign, .file("feature.png"))
        XCTAssertEqual(choice.type(.feature)?.icon?.path, project + "/.tracker/types/feature.png")
        XCTAssertEqual(choice.type(.feature)?.colour, "green")
        XCTAssertEqual(choice.type(.feature)?.cycle?.stages.map(\.id), before.type(.feature)?.cycle?.stages.map(\.id))
        XCTAssertEqual(choice.type(.bug)?.sign, .set("bug"))

        // A sign of the set: the icon no file names any more goes away.
        _ = try await Self.typeLook(project, running, ["key": .string("feature"), "sign": .string("pencil")])
        XCTAssertEqual(
            Self.bytes(Self.projectWorkflow(project)),
            Data(
                text.replacingOccurrences(
                    of: "\r\n# Задача {types: feature bug debt}\r\n",
                    with: "\r\n# Задача {types: feature bug debt, sign: pencil}\r\n").utf8))
        XCTAssertEqual(Self.typesEntries(project), [])
        XCTAssertEqual(Self.headFiles(git: git, in: project + "/.tracker"), ["D types/feature.png", "M workflow.md"])
        choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(.feature)?.sign, .set("pencil"))
        XCTAssertEqual(choice.type(.feature)?.colour, "sky")
        await running.runtime.shutdown()
    }

    /// A copy of the owner's file for the project brings the icon of its own
    /// its task heading names from the owner's folder of types into the
    /// project's, in the same commit: the project's feature draws it, with
    /// no warning. One the project has by that name is not written over,
    /// and one that does not pass the check of an icon is not copied.
    func testCopyToProjectBringsTheIconOfTheUsersTaskHeading() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        // A task heading with stages under it: the feature's file.
        let owners = Self.skippingWorkflow.replacingOccurrences(of: "\n# Task\n", with: "\n# Task {sign: mine.png}\n")
        XCTAssertNotEqual(owners, Self.skippingWorkflow)
        try Data(owners.utf8).write(to: URL(fileURLWithPath: Self.userWorkflow(fixture)))
        let usersTypes = fixture.root.appendingPathComponent("types").path
        try FileManager.default.createDirectory(atPath: usersTypes, withIntermediateDirectories: true)
        let icon = TrackerTypedProject.png(colourType: 6)
        try icon.write(to: URL(fileURLWithPath: usersTypes + "/mine.png"))
        let tracker = project + "/.tracker"
        let projectIcon = tracker + "/types/mine.png"

        let copied = try await Self.workflow(
            running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(copied.payload["origin"], .string("project"))
        XCTAssertEqual(Self.bytes(Self.projectWorkflow(project)), Data(owners.utf8))
        XCTAssertEqual(Self.bytes(projectIcon), icon)
        XCTAssertEqual(Self.typesEntries(project), ["mine.png"])
        XCTAssertEqual(Self.subjects(git: git, in: tracker).first, "Copy the workflow into the project")
        XCTAssertEqual(Self.headFiles(git: git, in: tracker), ["A types/mine.png", "A workflow.md"])
        var choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.type(.feature)?.sign, .file("mine.png"))
        XCTAssertEqual(choice.type(.feature)?.icon?.path, projectIcon)
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])

        // The project has an icon of that name of its own: it stays.
        _ = try await Self.workflow(running, ["action": .string("forget_project"), "project": .string(project)])
        let own = TrackerTypedProject.png(colourType: 4)
        try own.write(to: URL(fileURLWithPath: projectIcon))
        let desks = await running.daemon.trackerState.desks
        await desks[project]?.rescan()
        _ = try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(Self.bytes(projectIcon), own)
        XCTAssertEqual(Self.headFiles(git: git, in: tracker), ["A workflow.md"])

        // The owner's icon does not pass: none is copied.
        _ = try await Self.workflow(running, ["action": .string("forget_project"), "project": .string(project)])
        try FileManager.default.removeItem(atPath: projectIcon)
        await desks[project]?.rescan()
        try TrackerTypedProject.png(colourType: 2).write(to: URL(fileURLWithPath: usersTypes + "/mine.png"))
        _ = try await Self.workflow(running, ["action": .string("copy_to_project"), "project": .string(project)])
        XCTAssertEqual(Self.bytes(Self.projectWorkflow(project)), Data(owners.utf8))
        XCTAssertEqual(Self.typesEntries(project), [])
        XCTAssertEqual(Self.headFiles(git: git, in: tracker), ["A workflow.md"])
        choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(.feature)?.icon, nil)
        await running.runtime.shutdown()
    }

    /// The feature whose file is the task heading of the project's full
    /// file, as ne-pishu-kod's: its look goes into that heading, the rest
    /// of the file as it was.
    func testTypeLookOfTheFeatureOfAFullFileChangesItsTaskHeading() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let (fixture, running) = try await Self.start(agentCwd: project)
        defer { fixture.remove() }
        try await Self.trackerWithATask(project, running)
        let text = TrackerTypeChoiceFixtures.nePishuKod
        try await Self.outsideWorkflow(text, project, running)

        _ = try await Self.typeLook(
            project, running, ["key": .string("feature"), "sign": .string("comment"), "colour": .string("orange")])
        XCTAssertEqual(
            Self.read(Self.projectWorkflow(project)),
            text.replacingOccurrences(of: "\n# Задача\n", with: "\n# Задача {sign: comment, colour: orange}\n"))
        XCTAssertEqual(Self.typesEntries(project), [])
        let choice = await running.daemon.trackerWorkflow(project: project)
        XCTAssertEqual(choice.type(.feature)?.sign, .set("comment"))
        XCTAssertEqual(choice.type(.feature)?.colour, "orange")
        XCTAssertEqual(choice.type(.feature)?.name, "Feature")
        await running.runtime.shutdown()
    }

    /// The route takes a sign of the set and a colour of the palette by
    /// their names, a key by its rule, an icon by a whole path, and each
    /// action only its own fields.
    func testTheTypeActionsTakeNamesOfTheSetAndThePaletteAndTheirOwnFields() {
        let project = JSONValue.string("/Users/owner/dev/app")
        func refusal(_ payload: [String: JSONValue]) -> HelperRouteValidationError? {
            do {
                _ = try HelperRouteRequest.decode(kind: .trackerWorkflow, payload: payload)
                return nil
            } catch {
                return error as? HelperRouteValidationError ?? .invalidPayload
            }
        }
        let new: [String: JSONValue] = ["action": .string("new_type"), "project": project, "name": .string("Post")]
        let look: [String: JSONValue] = ["action": .string("type_look"), "project": project, "key": .string("post")]
        func with(_ base: [String: JSONValue], _ more: [String: JSONValue]) -> [String: JSONValue] {
            base.merging(more) { $1 }
        }
        XCTAssertNil(refusal(new))
        XCTAssertNil(
            refusal(
                with(
                    new,
                    [
                        "base": .string("feature"), "sign": .string("comment"), "colour": .string("orange"),
                        "icon": .string("/Users/owner/Pictures/megaphone.svg"),
                    ])))
        XCTAssertNil(refusal(with(new, ["base": .null, "sign": .null, "colour": .null, "icon": .null])))
        XCTAssertNil(refusal(look))
        XCTAssertNil(refusal(with(look, ["sign": .string("eye"), "colour": .string("pink")])))
        guard
            case let .trackerWorkflow(_, action)? = try? HelperRouteRequest.decode(
                kind: .trackerWorkflow,
                payload: with(new, ["base": .string("feature"), "sign": .string("comment"), "colour": .string("orange")]))
        else { return XCTFail("new_type does not decode") }
        XCTAssertEqual(action, .newType(name: "Post", base: .feature, sign: "comment", colour: "orange", icon: nil))

        for payload in [
            with(new, ["colour": .string("purple")]), with(new, ["colour": .string("Blue")]),
            with(new, ["sign": .string("rocket")]), with(new, ["sign": .string("swatch")]),
            with(new, ["base": .string("Bad Key")]), with(new, ["base": .string("none")]),
            with(new, ["icon": .string("megaphone.svg")]), with(new, ["key": .string("post")]),
            with(new, ["text": .string("x")]), with(new, ["name": .number(1)]), with(new, ["project": .null]),
            ["action": .string("new_type"), "project": project],
            with(look, ["colour": .string("purple")]), with(look, ["key": .string("None")]),
            with(look, ["key": .string("none")]), with(look, ["name": .string("Post")]),
            with(look, ["base": .string("feature")]),
            ["action": .string("type_look"), "project": project],
            ["action": .string("type_look"), "key": .string("post")],
            ["action": .string("describe"), "colour": .string("blue")],
        ] {
            XCTAssertEqual(refusal(payload), .invalidPayload, "\(payload)")
        }
    }
}
