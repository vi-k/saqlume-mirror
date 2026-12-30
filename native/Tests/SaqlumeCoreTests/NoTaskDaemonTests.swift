import Foundation
import XCTest
@testable import SaqlumeCore

/// What the helper says to a session without a task (`check_no_task`, task
/// 612): whom, and whom not.
final class NoTaskDaemonTests: XCTestCase {
    private typealias Stand = TrackerSleepingHolderTests

    private struct Arguments: EphemeralArgumentReading {
        let programs: [Int32: EphemeralArguments]

        func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
            programs[identity.pid] ?? EphemeralArguments()
        }
    }

    private struct World {
        let project: String
        let fixture: DaemonFixture
        let running: RunningDaemon

        /// What session `other`, which holds nothing, is told, unless the
        /// case names another.
        func words(
            _ vendor: AgentVendor = .claude, _ id: String = TrackerSleepingHolderTests.otherSession,
            process: ProcessIdentity? = nil, cwd: String? = nil, armed: String? = nil
        ) async throws -> String? {
            let answer = try await running.daemon.handle(.checkNoTask(NoTaskCheck(
                vendor: vendor, sessionID: id, cwd: cwd ?? project, process: process, armed: armed)),
                context: .unknown)
            XCTAssertEqual(answer.type, "no_task_checked")
            guard case let .string(words)? = answer.payload["words"] else {
                XCTAssertEqual(answer.payload, [:])
                return nil
            }
            return words
        }
    }

    /// Task 1 held by the live session `tracker`, with `other` beside it
    /// holding nothing.
    private func withWorld(_ body: (World) async throws -> Void) async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await body(World(project: project, fixture: fixture, running: running))
        await running.runtime.shutdown()
    }

    func testASessionWithoutATaskIsToldAndOneWithATaskIsNot() async throws {
        try await withWorld { world in
            let standard = try XCTUnwrap(TrackerWorkflowStandard.workflow(.en).noTask)
            let expected = "Saqlume: you hold no open task in the tracker.\n\n" + standard
            let told = try await world.words(process: Stand.other(in: world.project).identity)
            XCTAssertEqual(told, expected)
            let bare = try await world.words()
            XCTAssertEqual(bare, expected, "its process not found, it is the owner's all the same")
            try FileManager.default.createDirectory(
                atPath: world.project + "/lib", withIntermediateDirectories: true)
            let inside = try await world.words(cwd: world.project + "/lib")
            XCTAssertEqual(inside, expected)

            let holder = try await world.words(.claude, Stand.claudeSession)
            XCTAssertNil(holder)
        }
    }

    /// Handed over and waiting for the owner, the task is still open; closed,
    /// it is not.
    func testATaskWaitingForTheOwnerIsOpenWork() async throws {
        try await withWorld { world in
            let tracker = world.project + "/.saqlume/tracker/"
            let folder = try XCTUnwrap(
                try FileManager.default.subpathsOfDirectory(atPath: tracker).first {
                    ($0 as NSString).lastPathComponent.hasPrefix("1-")
                })
            let path = tracker + folder + "/task.md"
            try String(contentsOfFile: path, encoding: .utf8)
                .replacingOccurrences(of: "\nstatus:", with: "\nstage: acceptance\nentered: acceptance\nstatus:")
                .write(toFile: path, atomically: true, encoding: .utf8)
            try await Stand.desk(world.project, world.running).rescan()
            _ = try await world.running.daemon.handle(
                try Stand.agent(.setTask, ["task": .number(1), "status": .string("review")]),
                context: Stand.sessionCaller)
            let waiting = try await world.words(.claude, Stand.claudeSession)
            XCTAssertNil(waiting)
            try await Stand.owner(
                world.project, world.running, ["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
            let closed = try await world.words(.claude, Stand.claudeSession)
            XCTAssertNotNil(closed)
        }
    }

    /// The lead of an epic holds no task, and has open work.
    func testTheLeadOfAnEpicIsToldNothing() async throws {
        try await withWorld { world in
            _ = try await world.running.daemon.handle(
                try Stand.change(world.project, ["kind": .string("add_epic"), "title": .string("Search")]),
                context: Stand.windowCaller)
            _ = try await world.running.daemon.handle(
                try Stand.agent(.takeTask, ["epic": .number(2)]), context: Stand.otherCaller)
            let lead = try await world.words()
            XCTAssertNil(lead)
        }
    }

    /// Work it holds in another project of the owner's counts too.
    func testATaskOfAnotherProjectIsOpenWork() async throws {
        try await withWorld { world in
            let second = try Stand.projectPath()
            defer { Stand.removeProject(second) }
            let none = try await world.words(.claude, Stand.claudeSession, cwd: second)
            XCTAssertNil(none, "no tracker there")
            _ = try await world.running.daemon.handle(
                try Stand.change(second, ["kind": .string("create")]), context: Stand.windowCaller)
            let holder = try await world.words(.claude, Stand.claudeSession, cwd: second)
            XCTAssertNil(holder)
            let other = try await world.words(cwd: second)
            XCTAssertNotNil(other)
        }
    }

    func testAProgramsRunIsToldNothing() async throws {
        let project = try Stand.projectPath()
        defer { Stand.removeProject(project) }
        let codex = Stand.process(pid: 6_161, parentPID: 1, path: "/opt/codex", basename: "codex", cwd: project)
        let claude = Stand.process(pid: 6_162, parentPID: 1, path: "/opt/claude", basename: "claude", cwd: project)
        let owners = Stand.process(pid: 6_163, parentPID: 1, path: "/opt/claude", basename: "claude", cwd: project)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[Stand.window]],
            preferredLanguages: ["ru-RU"])
        defer { fixture.remove() }
        fixture.argumentReader = Arguments(programs: [
            codex.identity.pid: EphemeralArguments(namesCodexRunOnce: true),
            claude.identity.pid: EphemeralArguments(namesClaudePrint: true),
        ])
        let running = try await fixture.start()
        _ = try await running.daemon.handle(
            try Stand.change(project, ["kind": .string("create")]), context: Stand.windowCaller)
        let world = World(project: project, fixture: fixture, running: running)

        let exec = try await world.words(.codex, "thread-1", process: codex.identity)
        XCTAssertNil(exec)
        let printed = try await world.words(process: claude.identity)
        XCTAssertNil(printed)
        // The owner's, in the language of the application.
        let said = try await world.words(process: owners.identity)
        XCTAssertTrue(said?.hasPrefix("Saqlume: у тебя нет открытой задачи в трекере.\n\n") == true, said ?? "nil")
        await running.runtime.shutdown()
    }

    func testAThreadAnAgentStartedIsToldNothing() async throws {
        try await withWorld { world in
            world.fixture.codexThreads.set(records: [
                "lead": .init(cwd: world.project, isTopLevel: true),
                "sub": .init(cwd: world.project, isTopLevel: false, parent: "lead"),
                "guardian": .init(cwd: world.project, isTopLevel: false),
            ])
            let lead = try await world.words(.codex, "lead")
            XCTAssertNotNil(lead)
            for id in ["sub", "guardian"] {
                let words = try await world.words(.codex, id)
                XCTAssertNil(words, id)
            }
        }
    }

    func testATurnItsOwnTimerBeganIsToldNothing() async throws {
        try await withWorld { world in
            await world.running.daemon.sessionSummaries.armed(
                "Check the build.", vendor: .claude, sessionID: Stand.otherSession)
            let timer = try await world.words(armed: "Check the build.")
            XCTAssertNil(timer)
            let owner = try await world.words(armed: "Check the build now.")
            XCTAssertNotNil(owner)
        }
    }

    func testTheSessionOfARoutinesRunIsToldNothing() async throws {
        try await withWorld { world in
            let folder = world.project + "/.saqlume/routines/mail"
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func put(_ session: String) async throws {
                try """
                ---
                title: Mail
                order: 4096
                status: open
                rule: every 1h
                runner: agent
                agent: claude
                runs: 1
                run: mail-1 schedule 2033-05-18T03:33:20Z 2033-05-18T03:33:20Z agent 2033-05-18T03:33:20Z
                session: claude \(session)
                ---
                Look at the mail.

                """.write(toFile: folder + "/routine.md", atomically: true, encoding: .utf8)
                try await Stand.desk(world.project, world.running).rescan()
            }
            try await put("somebody-else")
            let another = try await world.words()
            XCTAssertNotNil(another)
            try await put(Stand.otherSession)
            let running = try await world.words()
            XCTAssertNil(running)
        }
    }

    /// The tools the words send a session to refuse with monitoring off.
    func testWithMonitoringOffNothingIsSaid() async throws {
        let project = try Stand.projectPath()
        defer { Stand.removeProject(project) }
        for monitoring in [true, false] {
            let fixture = try DaemonFixture(
                settings: Settings(sleepMode: .off, monitoringEnabled: monitoring), processes: [[Stand.window]])
            defer { fixture.remove() }
            let running = try await fixture.start()
            if monitoring {
                _ = try await running.daemon.handle(
                    try Stand.change(project, ["kind": .string("create")]), context: Stand.windowCaller)
            }
            // The second time no desk is open yet: the tracker is found on disk.
            let words = try await World(project: project, fixture: fixture, running: running).words()
            XCTAssertEqual(words != nil, monitoring)
            await running.runtime.shutdown()
        }
    }

    /// A restarted helper opens the project's tracker by itself, and the
    /// workflow of the project has the last word.
    func testTheProjectsWorkflowSaysWhatIsSaid() async throws {
        let project = try Stand.projectPath()
        defer { Stand.removeProject(project) }
        for (section, expected) in [
            ("# Without a task {replace}\nAdd a task at once.",
             "Saqlume: you hold no open task in the tracker.\n\nAdd a task at once."),
            ("# Without a task {drop}", nil),
        ] as [(String, String?)] {
            let fixture = try DaemonFixture(
                settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[Stand.window]],
                preferredLanguages: ["en-US"])
            defer { fixture.remove() }
            let running = try await fixture.start()
            if !FileManager.default.fileExists(atPath: project + "/.saqlume/tracker") {
                _ = try await running.daemon.handle(
                    try Stand.change(project, ["kind": .string("create")]), context: Stand.windowCaller)
            }
            try (TrackerWorkflowDocument.extendsMark + "\n" + section + "\n")
                .write(toFile: project + "/.saqlume/tracker/workflow.md", atomically: true, encoding: .utf8)
            let words = try await World(project: project, fixture: fixture, running: running).words()
            XCTAssertEqual(words, expected)
            await running.runtime.shutdown()
        }
    }
}
