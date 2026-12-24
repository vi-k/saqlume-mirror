import Foundation
import XCTest
@testable import SaqlumeCore

/// The routes the socket delivers, seen from the daemon rather than from the wire.
///
/// The decoding of a request and the framing of an answer have their own suites;
/// what is measured here is what each route actually does with the stages behind
/// it — which store it reads, what it refuses when a stage is not up, and what it
/// puts back when a step in the middle fails.
final class LiveHelperDaemonRequestTests: XCTestCase {
    /// The instant the fixture's clock stands at. Retention runs while the daemon
    /// starts and keeps a day of samples, so seeded rows are dated from here rather
    /// than from the machine's own clock.
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    private static let quiet = Settings(sleepMode: .off, monitoringEnabled: false)

    // MARK: - Waiting for the owner

    /// Muting is the one settings write the helper makes on the owner's behalf.
    /// It lands on disk like every other setting, so a restarted helper still
    /// knows which sessions he stopped watching.
    func testMutingASessionIsWrittenToTheSettingsFileAndPublished() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(
            .setSessionTracking(sessionID: "kj", muted: true)
        )

        XCTAssertEqual(response.type, "session_tracking_set")
        let inMemory = await running.daemon.shared.settings()
        XCTAssertEqual(inMemory.mutedSessions, ["kj"])
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(onDisk.mutedSessions, ["kj"])
        // Nothing has been sampled in this fixture, so there is no snapshot to
        // republish; that the first cycle carries the settings is the sampler's
        // own contract, asserted where the sampler is.

        _ = try await running.daemon.handle(.setSessionTracking(sessionID: "kj", muted: false))
        let unmuted = await running.daemon.shared.settings()
        XCTAssertEqual(unmuted.mutedSessions, [])
        await running.runtime.shutdown()
    }

    /// Folding a run of panel rows away is the fourth such write, and it has to
    /// last the same way: the owner folds once, and a helper that came back
    /// forgetting it would unfold his panel behind his back.
    func testFoldingAPartOfThePanelIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(
            .setPanelFold(name: "agents_by_program", folded: true)
        )

        XCTAssertEqual(response.type, "panel_fold_set")
        let inMemory = await running.daemon.shared.settings()
        XCTAssertEqual(inMemory.compactFolded, ["agents_by_program"])
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(onDisk.compactFolded, ["agents_by_program"])

        _ = try await running.daemon.handle(
            .setPanelFold(name: "agents_by_program", folded: false)
        )
        let opened = await running.daemon.shared.settings()
        XCTAssertEqual(opened.compactFolded, [])
        await running.runtime.shutdown()
    }

    /// Pinning an emulator keeps its row once it is closed, and has to last
    /// like a fold: the owner pins once, and a helper that came back forgetting
    /// it would take the row of an emulator he keeps at hand away from him.
    func testPinningADeviceIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(
            .setDevicePin(device: "Pixel_4", pinned: true)
        )

        XCTAssertEqual(response.type, "device_pin_set")
        let inMemory = await running.daemon.shared.settings()
        XCTAssertEqual(inMemory.pinnedDevices, ["Pixel_4"])
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(onDisk.pinnedDevices, ["Pixel_4"])

        _ = try await running.daemon.handle(.setDevicePin(device: "Pixel_4", pinned: true))
        let twice = await running.daemon.shared.settings()
        XCTAssertEqual(twice.pinnedDevices, ["Pixel_4"], "pinned twice is pinned once")

        _ = try await running.daemon.handle(.setDevicePin(device: "Pixel_4", pinned: false))
        let letGo = await running.daemon.shared.settings()
        XCTAssertEqual(letGo.pinnedDevices, [])
        await running.runtime.shutdown()
    }

    /// Pinning a folder keeps its section in the agents block with one
    /// session in it or none, and has to last like the device pin above.
    func testPinningAFolderIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let folder = "~/development/my/enarche"

        let response = try await running.daemon.handle(
            .setFolderPin(folder: folder, pinned: true)
        )

        XCTAssertEqual(response.type, "folder_pin_set")
        let inMemory = await running.daemon.shared.settings()
        XCTAssertEqual(inMemory.pinnedFolders, [folder])
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(onDisk.pinnedFolders, [folder])

        _ = try await running.daemon.handle(.setFolderPin(folder: folder, pinned: true))
        let twice = await running.daemon.shared.settings()
        XCTAssertEqual(twice.pinnedFolders, [folder], "pinned twice is pinned once")

        _ = try await running.daemon.handle(.setFolderPin(folder: folder, pinned: false))
        let letGo = await running.daemon.shared.settings()
        XCTAssertEqual(letGo.pinnedFolders, [])
        await running.runtime.shutdown()
    }

    /// A settings file larger than `loadSettings` reads back is refused at the
    /// next start, and the helper starts on its defaults: every choice the
    /// owner made would be gone because of the one that did not fit. So the
    /// write that would make such a file is the one refused, and the file on
    /// disk stays the last one that can be read.
    func testASettingsFileTooLargeToReadBackIsNeverWritten() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()
        _ = try await running.daemon.handle(
            .setPanelFold(name: "agents_by_program", folded: true)
        )
        let url = fixture.root.appendingPathComponent("settings.json")
        let before = try Data(contentsOf: url)

        var large = await running.daemon.shared.settings()
        for index in 0..<Settings.maximumAgentSections {
            large = try large.withAgentSection(AgentSectionChoice(
                id: "s\(index)",
                folder: "~/" + String(repeating: "f", count: 1_000),
                name: "\(index)"
            ))
        }
        do {
            try await running.daemon.persist(settings: large)
            XCTFail("a file the helper cannot read back was written")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .settingsTooLarge)
        }

        XCTAssertEqual(try Data(contentsOf: url), before)
        await running.runtime.shutdown()
    }

    // MARK: - The owner's sections

    /// The owner's sections are made, renamed and deleted from the panel and
    /// the big window, and last like a fold does.
    func testASectionIsMadeRenamedAndDeletedThroughItsRoute() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let made = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "регресс")
        ))
        XCTAssertEqual(made.type, "agent_section_set")
        XCTAssertEqual(try fixture.settingsOnDisk().agentSections.map(\.name), ["регресс"])

        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "срочные баги")
        ))
        XCTAssertEqual(try fixture.settingsOnDisk().agentSections.map(\.name), ["срочные баги"])

        let deleted = try await running.daemon.handle(.deleteAgentSection(id: "s1"))
        XCTAssertEqual(deleted.type, "agent_section_set")
        XCTAssertEqual(try fixture.settingsOnDisk().agentSections, [])
        await running.runtime.shutdown()
    }

    func testTheOrderOfSectionsIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(
            .setSectionOrder(names: ["agents_section:s1", "agents_folder:85"])
        )

        XCTAssertEqual(response.type, "section_order_set")
        XCTAssertEqual(
            try fixture.settingsOnDisk().sectionOrder, ["agents_section:s1", "agents_folder:85"]
        )
        await running.runtime.shutdown()
    }

    func testTheColourOfASectionIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(
            .setSectionColour(name: "agents_folder:85", colour: "sea")
        )

        XCTAssertEqual(response.type, "section_colour_set")
        XCTAssertEqual(
            try fixture.settingsOnDisk().sectionColours,
            [SectionColourEntry(name: "agents_folder:85", colour: "sea")]
        )
        await running.runtime.shutdown()
    }

    /// «переносить сессии туда можно только внутри папки» — the folder is the
    /// one the session works in by the last snapshot.
    func testASessionMovesOnlyIntoASectionOfItsOwnFolder() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        let folder = try XCTUnwrap(row.cwd)
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "mine", folder: folder, name: "регресс")
        ))
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "theirs", folder: "~/d/my", name: "регресс")
        ))

        await XCTAssertThrowsRefusal(.anotherFolder) {
            try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: "theirs"))
        }
        let moved = try await running.daemon.handle(
            .setSessionSection(sessionID: row.id, sectionID: "mine")
        )
        XCTAssertEqual(moved.type, "session_section_set")
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [row.id: "mine"])

        _ = try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: nil))
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [:])
        await running.runtime.shutdown()
    }

    /// «сейчас TT-2740 работает в worktree и из-за этого не получает ярлыки»:
    /// a session in a worktree of a checkout may wear a section of the
    /// checkout, which its row names as its project.
    func testASessionInAWorktreeMovesIntoASectionOfItsCheckout() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worktree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("monorepo").path
        let worktree = main + "/.claude/worktrees/TT-2740"
        let own = main + "/.git/worktrees/TT-2740"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)
        let agent = ProcessSnapshot(
            identity: Self.agent.identity,
            parentPID: Self.agent.parentPID,
            resolvedExecutablePath: Self.agent.resolvedExecutablePath,
            cwd: worktree,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: Self.agent.basename
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        XCTAssertEqual(row.cwd, worktree)
        XCTAssertEqual(row.project, main)
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "sprint", folder: main, name: "спринт")
        ))
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "theirs", folder: "~/d/my", name: "регресс")
        ))

        await XCTAssertThrowsRefusal(.anotherFolder) {
            try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: "theirs"))
        }
        let moved = try await running.daemon.handle(
            .setSessionSection(sessionID: row.id, sectionID: "sprint")
        )
        XCTAssertEqual(moved.type, "session_section_set")
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [row.id: "sprint"])
        await running.runtime.shutdown()
    }

    /// A session working in its checkout names no project: the folder says it.
    func testASessionInItsCheckoutNamesNoProject() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(drawn).project)
        await running.runtime.shutdown()
    }

    func testAMoveIntoASectionThatIsNotThereIsRefused() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)

        await XCTAssertThrowsRefusal(.unknownSection) {
            try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: "gone"))
        }
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "s1", folder: try XCTUnwrap(row.cwd), name: "регресс")
        ))
        await XCTAssertThrowsRefusal(.unknownSession) {
            try await running.daemon.handle(
                .setSessionSection(sessionID: "not-a-session", sectionID: "s1")
            )
        }
        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.sessionSections, [:])
        await running.runtime.shutdown()
    }

    /// The big window sends the whole settings object from what it last saw.
    /// A move made in the panel after that is not undone by it.
    func testAWholeSettingsWriteLeavesTheSectionsAlone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "s1", folder: try XCTUnwrap(row.cwd), name: "регресс")
        ))
        _ = try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: "s1"))

        let response = try await running.daemon.handle(.updateSettings(
            Settings(sleepMode: .off, monitoringEnabled: true, theme: .dark)
        ), context: .inProcess)

        let onDisk = try fixture.settingsOnDisk()
        XCTAssertEqual(onDisk.theme, .dark)
        XCTAssertEqual(onDisk.agentSections.map(\.id), ["s1"])
        XCTAssertEqual(onDisk.sessionSections, [row.id: "s1"])
        let answered = try ProtocolCodec.decodeDomain(Settings.self, from: response.payload)
        XCTAssertEqual(answered.sessionSections, [row.id: "s1"], "the answer says what was kept")
        await running.runtime.shutdown()
    }

    /// The only one of this family that changes what the next cycle measures: a
    /// row is a program named, and naming reads another process's arguments. So
    /// the number is stored where the composition is made rather than kept in
    /// the panel that draws it.
    func testTheLengthOfTheProcessListIsWrittenToTheSettingsFile() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.setProcessRows(rows: 10))

        XCTAssertEqual(response.type, "process_rows_set")
        let inMemory = await running.daemon.shared.settings()
        XCTAssertEqual(inMemory.compactProcessRows, 10)
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(onDisk.compactProcessRows, 10)
        await running.runtime.shutdown()
    }

    /// A number the panel does not offer is still a number, and the helper is
    /// the side that has to live with it: it composes the list and pays for
    /// every name in it.
    func testALengthBeyondWhatTheMachineAffordsIsClampedRatherThanRefused()
        async throws
    {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.setProcessRows(rows: 5_000))

        let stored = await running.daemon.shared.settings()
        XCTAssertEqual(stored.compactProcessRows, Settings.maximumCompactProcessRows)
        await running.runtime.shutdown()
    }

    /// The rows come back with the answer, not with the next cycle. The owner
    /// pressed the control and watched an unchanged list for five seconds
    /// (2026-09-22), which reads as a control that does not work; every cycle
    /// composes the longest length the panel offers, so a new length is a cut of
    /// a measurement already made rather than a measurement of its own.
    func testAskingForMoreRowsAnswersWithThemWithoutWaitingForACycle() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [Self.busyPrograms()]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        // One cycle of its own, driven rather than waited for: the pass the
        // starting loop takes runs on the settings the daemon booted with.
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let before = await running.daemon.shared.snapshot()
        XCTAssertEqual(before?.topConsumers.count, Settings.defaultCompactProcessRows)

        _ = try await running.daemon.handle(.setProcessRows(rows: 10))

        let widened = await running.daemon.shared.snapshot()
        XCTAssertEqual(widened?.topConsumers.count, 10)
        // The same cycle, not a new one: nothing was measured to answer this, so
        // the rows he already had keep their place and the snapshot its instant.
        XCTAssertEqual(
            widened?.topConsumers.prefix(Settings.defaultCompactProcessRows).map(\.programName),
            before?.topConsumers.map(\.programName)
        )
        XCTAssertEqual(widened?.capturedAt, before?.capturedAt)
        XCTAssertEqual(widened?.settings.compactProcessRows, 10)

        _ = try await running.daemon.handle(.setProcessRows(rows: 5))

        let narrowed = await running.daemon.shared.snapshot()
        XCTAssertEqual(narrowed?.topConsumers.count, 5)
        await running.runtime.shutdown()
    }

    /// A pin is answered with the list it asks for, not with the next cycle.
    /// The rows used to take the pin at once and their place up to five seconds
    /// later, and the owner read the pause as a pin that works late
    /// (2026-09-27). The answer is the cycle's own measurement composed again
    /// with the pins as they are now: every process of the program goes up,
    /// the quiet ones too, a program let go goes back by its load, and a pin
    /// with nothing running takes its line away with it.
    func testAPinIsAnsweredWithTheListItAsksForWithoutWaitingForACycle() async throws {
        // A second process of one program, too quiet to have made the list: only
        // a composer that looks at every process can bring it up with the pin.
        let quietNine = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 950,
                startTime: UInt64(Self.now.addingTimeInterval(-3_600).timeIntervalSince1970)
                    * 1_000_000,
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: "/bin/p9",
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0.5),
            residentBytes: 1_024,
            basename: "p9"
        )
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                pinnedPrograms: ["p2", "ghost"]
            ),
            processes: [Self.busyPrograms() + [quietNine]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func published() async throws -> Snapshot {
            let snapshot = await running.daemon.shared.snapshot()
            return try XCTUnwrap(snapshot)
        }
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let before = try await published()
        XCTAssertEqual(
            before.topConsumers.map(\.programName),
            ["p2", "p12", "p11", "p10", "p9", "p8"]
        )
        XCTAssertEqual(before.pinned.notRunning, ["ghost"])

        _ = try await running.daemon.handle(.setProcessPin(programName: "p9", pinned: true))

        let pinned = try await published()
        XCTAssertEqual(
            pinned.topConsumers.map(\.programName),
            ["p9", "p2", "p9", "p12", "p11", "p10", "p8", "p7"],
            "the pinned by their load, and the room the pin left filled from below"
        )
        XCTAssertEqual(pinned.capturedAt, before.capturedAt, "nothing measured to answer it")

        _ = try await running.daemon.handle(.setProcessPin(programName: "p9", pinned: false))

        let letGo = try await published()
        XCTAssertEqual(
            letGo.topConsumers.map(\.programName),
            ["p2", "p12", "p11", "p10", "p9", "p8"],
            "back where its load puts it, not at the head of the rest"
        )

        _ = try await running.daemon.handle(
            .setProcessPin(programName: "ghost", pinned: false)
        )

        let forgotten = try await published()
        XCTAssertEqual(forgotten.pinned.notRunning, [])
        await running.runtime.shutdown()
    }

    /// A pin let go while a cycle is between composing its list and publishing
    /// it: the cycle used to publish the list it had composed with the pin, and
    /// the program stood pinned again until the cycle after. The owner's word
    /// of 2026-11-06: «я закрепил dartfm, потом открепил. но закрепленные dartfm
    /// появились снова и какое-то время висели. потом пропали».
    func testAPinLetGoMidCycleIsNotPublishedBack() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                pinnedPrograms: ["p2"]
            ),
            processes: [Self.busyPrograms(), Self.busyPrograms()]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let before = await running.daemon.shared.snapshot()
        XCTAssertEqual(before?.topConsumers.first?.pinned, true)

        // The cycle composes, then waits for the turn the test holds.
        _ = await running.daemon.takeLeaseTurn()
        fixture.clock.advance(by: 5)
        let cycle = Task { await running.daemon.runSamplingCycle() }
        let waiting = await DaemonFixture.poll {
            await !running.daemon.leaseTurnWaiters.isEmpty
        }
        XCTAssertTrue(waiting, "the cycle never reached the turn")

        _ = try await running.daemon.handle(.setProcessPin(programName: "p2", pinned: false))
        await running.daemon.releaseLeaseTurn()
        await cycle.value

        let published = await running.daemon.shared.snapshot()
        let after = try XCTUnwrap(published)
        XCTAssertEqual(after.settings.pinnedPrograms, [])
        XCTAssertEqual(
            after.topConsumers.filter(\.pinned).map(\.programName),
            [],
            "the cycle published the pin it had composed with"
        )
        await running.runtime.shutdown()
    }

    /// Stopping to watch a session silences one wait; when that session goes
    /// back to work the silence has done its work, and the owner asked to hear
    /// of the next wait. So the cycle that sees it move writes the choice back
    /// out — and a session that is still waiting keeps its silence, or muting
    /// would last one cycle.
    func testASilencedSessionIsWatchedAgainOnceItGoesBackToWork() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String) async throws {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex,
                event: event,
                sessionID: "hushed",
                cwdBasename: "project",
                timestamp: fixture.clock.now()
            )))
        }

        try await hook("Stop")
        await running.daemon.runSamplingCycle()
        // By the name the row wears, because that is the only name the owner's
        // click can carry: it is what the panel was drawn with.
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )
        // Still waiting: the silence he just asked for must survive a cycle.
        await running.daemon.runSamplingCycle()
        let whileWaiting = await running.daemon.shared.settings()
        XCTAssertEqual(whileWaiting.mutedSessions, [row.id])

        fixture.clock.advance(by: 1)
        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()

        let afterItMoved = await running.daemon.shared.settings()
        XCTAssertEqual(
            afterItMoved.mutedSessions, [String](), "the wait it silenced is over")
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(
            onDisk.mutedSessions, [String](), "a restarted helper would silence it again")
        await running.runtime.shutdown()
    }

    /// The owner silenced a session while it was working, and the next cycle took
    /// the silence off again: the work the release waits for was the work already
    /// going on. The silence he asked for is for the stop that work ends in, so it
    /// stands until the session has stopped and gone back to work — his choice of
    /// 2026-09-27, after the row he had just muted came back lit.
    func testASessionSilencedAtWorkKeepsItsSilenceUntilItStopsAndWorksAgain() async throws {
        try await silenceAtWork(answeredAfter: SessionTracker.waitingConfirmationDelay + 1)
    }

    /// The same, answered inside the twenty seconds a stop takes to be confirmed.
    /// Every consumer still reads such a session as working, and a silence that
    /// waited for a cycle to see it otherwise would stand through the turns he
    /// went on to have with it.
    func testASessionSilencedAtWorkIsReleasedByAnAnswerBeforeItsStopIsConfirmed() async throws {
        try await silenceAtWork(answeredAfter: 1)
    }

    private func silenceAtWork(answeredAfter pause: TimeInterval) async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String) async throws {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex,
                event: event,
                sessionID: "busy",
                cwdBasename: "project",
                timestamp: fixture.clock.now()
            )))
        }

        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        XCTAssertEqual(row.state, AgentSessionState.working.rawValue)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )

        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let whileWorking = await running.daemon.shared.settings()
        XCTAssertEqual(
            whileWorking.mutedSessions, [row.id],
            "the work it was silenced in is not work it went back to")

        fixture.clock.advance(by: 1)
        try await hook("Stop")
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: pause)
        await running.daemon.runSamplingCycle()
        let whileStopped = await running.daemon.shared.settings()
        XCTAssertEqual(whileStopped.mutedSessions, [row.id], "the stop it was silenced for")

        fixture.clock.advance(by: 1)
        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let afterItMoved = await running.daemon.shared.settings()
        XCTAssertEqual(afterItMoved.mutedSessions, [String](), "and now it is back at work")
        await running.runtime.shutdown()
    }

    /// A stop waits a second for the guard's word, and a turn the guard sends
    /// back is the work the owner silenced, going on: the silence stands for
    /// the stop that work does end in. Found by the second codex review of
    /// 2026-12-03.
    func testASilenceGivenAtWorkGoesOnThroughATurnTheGuardSentBack() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String) async throws {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: "busy", cwdBasename: "project",
                timestamp: fixture.clock.now()
            )))
        }

        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )
        fixture.clock.advance(by: 4.9)
        try await hook("Stop")
        fixture.clock.advance(by: 0.1)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 0.01)
        try await hook(HookEvent.stopSentBack)
        fixture.clock.advance(by: 4.99)
        await running.daemon.runSamplingCycle()
        let sentBack = await running.daemon.shared.settings()
        XCTAssertEqual(sentBack.mutedSessions, [row.id], "the same turn, going on")

        fixture.clock.advance(by: 1)
        try await hook("Stop")
        fixture.clock.advance(by: 4)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let afterItMoved = await running.daemon.shared.settings()
        XCTAssertEqual(afterItMoved.mutedSessions, [String](), "and now it is back at work")
        await running.runtime.shutdown()
    }

    /// A silence given at a wait is for that wait. The owner answered it and
    /// the agent asked again before a cycle saw it work: the new wait is his
    /// to hear of. Found by the second codex review of 2026-12-03.
    func testASilenceGivenAtAWaitEndsWithTheAnswerThoughNoCycleSawTheWork() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String) async throws {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: "asks", cwdBasename: "project",
                timestamp: fixture.clock.now()
            )))
        }

        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await hook("Stop")
        fixture.clock.advance(by: 4)
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )

        fixture.clock.advance(by: 1)
        try await hook("UserPromptSubmit")
        fixture.clock.advance(by: 2)
        try await hook("PermissionRequest")
        fixture.clock.advance(by: 2)
        await running.daemon.runSamplingCycle()
        let answered = await running.daemon.shared.settings()
        XCTAssertEqual(answered.mutedSessions, [String](), "the wait it silenced was answered")
        await running.runtime.shutdown()
    }

    /// The owner's own report: a session he had stopped watching went back to
    /// work and stayed in the list anyway. He had silenced it before any hook had
    /// bound to it — the ordinary case, since a session waits before it speaks —
    /// so the row wore the name the process gave it. The hook that put it back to
    /// work used to rename the row in the same breath, and the release was then
    /// aimed at a name the session had just stopped wearing.
    func testASilencedSessionIsWatchedAgainEvenWhenAHookBindsAsItMoves() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]],
            sessionMetadata: AgentSessionMetadata(
                name: "sticky text",
                reportedState: .waitingInput
            )
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        // Waiting because its own file says so, and nothing has bound to it yet:
        // the row wears the name of its process.
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )
        await running.daemon.runSamplingCycle()
        let whileSilenced = await running.daemon.shared.settings()
        XCTAssertEqual(whileSilenced.mutedSessions, [row.id])

        fixture.clock.advance(by: 1)
        _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
            vendor: .codex,
            event: "UserPromptSubmit",
            sessionID: "spoken-for-the-first-time",
            cwdBasename: "project",
            timestamp: fixture.clock.now()
        )))
        await running.daemon.runSamplingCycle()

        let moved = await running.daemon.shared.snapshot()?.agents.first
        let after = try XCTUnwrap(moved)
        XCTAssertEqual(after.id, row.id, "the row is the row it was")
        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(
            settings.mutedSessions, [String](), "the wait it silenced is over")
        await running.runtime.shutdown()
    }

    /// A silence is released when the session leaves the wait it was asked for —
    /// and a session that is gone has left every wait it will ever leave. Without
    /// this, the name of a session that died while waiting stayed in the list for
    /// good: the release only ever fired on a session the helper could still see,
    /// and the helper stops seeing a dead one. The owner's list carried a name
    /// from 26 August for that reason.
    func testASilenceIsReleasedWhenTheSessionItNamesIsGone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                mutedSessions: ["a-session-that-is-gone"]
            ),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        // Not on the first sight of its absence: a live session can be late to be
        // recognised — a signature is validated off the sampling thread — and
        // releasing on one quiet cycle would put sessions the owner silenced back
        // in front of him at random.
        await running.daemon.runSamplingCycle()
        let afterOne = await running.daemon.shared.settings()
        XCTAssertEqual(afterOne.mutedSessions, ["a-session-that-is-gone"])

        await running.daemon.runSamplingCycle()
        let afterTwo = await running.daemon.shared.settings()
        XCTAssertEqual(afterTwo.mutedSessions, [String]())

        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertEqual(
            onDisk.mutedSessions, [String](), "a restarted helper would silence it again")
        await running.runtime.shutdown()
    }

    /// The owner's case of 2026-09-14, and the reason the rule moved from the end
    /// of a wait to the start of work. He silenced the session he was talking to,
    /// and it idles as a held background job rather than as a wait — the panel
    /// itself was the job — so it never entered a wait to leave, and the silence
    /// stood while he worked in it.
    func testASilenceOnAHeldJobEndsWhenTheSessionIsWorkingAgain() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]],
            sessionMetadata: AgentSessionMetadata(
                name: "hushed",
                reportedState: .backgroundJob
            )
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        XCTAssertEqual(row.state, AgentSessionState.backgroundJob.rawValue)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )

        await running.daemon.runSamplingCycle()
        let whileHeld = await running.daemon.shared.settings()
        XCTAssertEqual(
            whileHeld.mutedSessions, [row.id],
            "a job holding the session is not the session working")

        fixture.clock.advance(by: 1)
        _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
            vendor: .codex,
            event: "UserPromptSubmit",
            sessionID: "moved",
            cwdBasename: "project",
            timestamp: fixture.clock.now()
        )))
        await running.daemon.runSamplingCycle()

        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.mutedSessions, [String]())
        await running.runtime.shutdown()
    }

    /// The other two ways a silence used to stand for good. A session nobody has
    /// a word about is only ever guessed at, and a guess never waits — three of
    /// the owner's six silences were on such rows. And the release used to be an
    /// edge between two cycles held in the helper's memory, so a helper restarted
    /// between them remembered nobody: this daemon has just started and has no
    /// memory at all, which is the whole of that case.
    func testASilenceEndsOnWorkHoweverTheStateWasComeBy() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                mutedSessions: ["guessed-at", "still-waiting"]
            ),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.watchAgainWhatIsWorkingAgain([
            Self.tracked(id: "guessed-at", state: .activeInferred, source: .process),
            Self.tracked(id: "still-waiting", state: .waitingInput, source: .hook),
        ])

        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(
            settings.mutedSessions, ["still-waiting"],
            "the guess that it is moving is the only word such a session has")
        await running.runtime.shutdown()
    }

    private static func tracked(
        id: String,
        state: AgentSessionState,
        source: SessionStateSource
    ) -> TrackedAgentSession {
        TrackedAgentSession(
            id: id,
            vendor: .codex,
            rootIdentity: agent.identity,
            state: state,
            stateSource: source,
            cwdBasename: "project",
            lastSeenAt: now
        )
    }

    /// And a session that is there is not swept up with it, however long it sits
    /// silenced without moving.
    func testASilencedSessionThatIsStillThereKeepsItsSilence() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]],
            sessionMetadata: AgentSessionMetadata(
                name: "hushed",
                reportedState: .waitingInput
            )
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )

        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
        }

        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.mutedSessions, [row.id])
        await running.runtime.shutdown()
    }

    /// The place of a session in a section of the owner's outlives the session
    /// by two cycles and no more, for the reason a silence does: a live session
    /// can be late to be recognised. A session resumed under a new process is a
    /// new id, so nothing would ever take the old place off the list. The
    /// section stays; a session that is there keeps its place.
    func testThePlaceOfASessionThatIsGoneIsForgottenOnTheSecondCycle() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/project", name: "р")],
                sessionSections: ["a-session-that-is-gone": "s1"]
            ),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let afterOne = await running.daemon.shared.settings()
        XCTAssertEqual(afterOne.sessionSections, ["a-session-that-is-gone": "s1"])
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        XCTAssertEqual(row.cwd, "/private/project")
        _ = try await running.daemon.handle(.setSessionSection(sessionID: row.id, sectionID: "s1"))

        await running.daemon.runSamplingCycle()
        let afterTwo = await running.daemon.shared.settings()
        XCTAssertEqual(afterTwo.sessionSections, [row.id: "s1"])
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [row.id: "s1"])

        for _ in 0..<3 {
            await running.daemon.runSamplingCycle()
        }
        let later = try fixture.settingsOnDisk()
        XCTAssertEqual(later.sessionSections, [row.id: "s1"])
        XCTAssertEqual(later.agentSections.map(\.id), ["s1"])
        await running.runtime.shutdown()
    }

    /// A conversation the owner goes on with under a new process — `claude -r`
    /// in the same terminal — keeps the section he put it in. The owner's word
    /// of 2026-10-14: «а TT-2375, я уверен, стоял с ярлыком "основная
    /// работа"». It had: its process ended at 14:40:03, the same conversation
    /// was resumed at 14:40:06, and the place, kept by the process, was
    /// forgotten as the place of a session that was gone.
    func testAConversationResumedUnderANewProcessKeepsItsSection() async throws {
        let resumed = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 4_343,
                startTime: UInt64(Self.now.addingTimeInterval(-60).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: Self.agent.resolvedExecutablePath,
            cwd: Self.agent.cwd,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: Self.agent.basename
        )
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/project", name: "р")]
            ),
            processes: [[Self.agent], [Self.agent], [resumed]],
            sessionMetadata: AgentSessionMetadata(
                name: "TT-2375", reportedState: nil, sessionIDs: ["conversation-1"]
            )
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let drawnFirst = await running.daemon.shared.snapshot()?.agents.first
        let first = try XCTUnwrap(drawnFirst)
        _ = try await running.daemon.handle(.setSessionSection(sessionID: first.id, sectionID: "s1"))
        await running.daemon.runSamplingCycle()

        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
        }
        let drawnHeir = await running.daemon.shared.snapshot()?.agents.first
        let heir = try XCTUnwrap(drawnHeir)
        XCTAssertNotEqual(heir.id, first.id, "a new process is a new row")
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [heir.id: "s1"])
        await running.runtime.shutdown()
    }

    /// A helper that has just come up has validated no agent's signature: it
    /// hashes each executable off the cycle, and until then the agent's
    /// processes are unsettled and no rows. They are not gone. Counted as
    /// gone, two such cycles took the section and the silence the owner gave a
    /// live session — «ставлю ярлык, через какое-то время он пропадает»
    /// (2026-11-06) — and the helper comes up again with every build shown.
    func testAHelperComingUpKeepsThePlaceAndSilenceOfASessionItHasNotSettled() async throws {
        let row = SessionTracker.rowID(vendor: .codex, identity: Self.agent.identity)
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                mutedSessions: [row],
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/project", name: "р")],
                sessionSections: [row: "s1"]
            ),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        fixture.signatures.areValidated = false
        let running = try await fixture.start()

        for _ in 0..<3 {
            await running.daemon.runSamplingCycle()
        }
        let unsettled = await running.daemon.shared.snapshot()?.agents ?? []
        XCTAssertEqual(unsettled.map(\.id), [], "no row while the signature is being validated")
        XCTAssertEqual(try fixture.settingsOnDisk().sessionSections, [row: "s1"])
        XCTAssertEqual(try fixture.settingsOnDisk().mutedSessions, [row])

        fixture.signatures.areValidated = true
        await running.daemon.runSamplingCycle()
        let settled = await running.daemon.shared.snapshot()?.agents ?? []
        XCTAssertEqual(settled.map(\.id), [row])
        let settings = try fixture.settingsOnDisk()
        XCTAssertEqual(settings.sessionSections, [row: "s1"])
        XCTAssertEqual(settings.mutedSessions, [row])
        await running.runtime.shutdown()
    }

    /// The silence goes with the conversation the same way — the owner's
    /// choice of 2026-10-15 in
    /// `docs/records/2026-10-15-a-silence-follows-its-conversation-design.md`.
    /// It used to stay behind on the process that ended, and the conversation
    /// he had silenced called him again from the new one.
    func testASilenceGoesWithAConversationResumedUnderANewProcess() async throws {
        let (heir, muted, since, pressed) = try await silenceThroughAResume(
            given: .waitingInput, heirIs: .waitingInput)
        XCTAssertEqual(muted, [heir])
        XCTAssertEqual(since, [heir: pressed], "unwatched since the press, not since the resume")
    }

    /// Given at work, a silence is for the stop that work ends in, and the
    /// work the conversation carries on with under the new process is that
    /// same work.
    func testASilenceGivenAtWorkGoesOnThroughTheWorkOfItsHeir() async throws {
        let (heir, muted, _, _) = try await silenceThroughAResume(given: .working, heirIs: .working)
        XCTAssertEqual(muted, [heir])
    }

    /// Given at a wait, it ends with the wait: the heir's first work releases
    /// it, as the row's own work would have.
    func testASilenceGivenAtAWaitIsReleasedByTheWorkOfItsHeir() async throws {
        let (_, muted, _, _) = try await silenceThroughAResume(given: .waitingInput, heirIs: .working)
        XCTAssertEqual(muted, [])
    }

    /// The row the owner silences, in the state given, then the conversation
    /// resumed under a new process in the state given: the heir's id, the
    /// silences on disk once the first process is gone with their times, and
    /// the moment of the press.
    private func silenceThroughAResume(
        given: AgentSessionState,
        heirIs: AgentSessionState
    ) async throws -> (heir: String, muted: [String], since: [String: Date], pressed: Date) {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent], [Self.agent], [Self.resumedAgent]]
        )
        defer { fixture.remove() }
        fixture.sessionMetadataByPID = [
            Self.agent.identity.pid: AgentSessionMetadata(
                name: "TT-2375", reportedState: given, sessionIDs: ["conversation-1"]
            ),
            Self.resumedAgent.identity.pid: AgentSessionMetadata(
                name: "TT-2375", reportedState: heirIs, sessionIDs: ["conversation-1"]
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let drawnFirst = await running.daemon.shared.snapshot()?.agents.first
        let first = try XCTUnwrap(drawnFirst)
        XCTAssertEqual(first.state, given.rawValue)
        let pressed = fixture.clock.now()
        _ = try await running.daemon.handle(.setSessionTracking(sessionID: first.id, muted: true))
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(try fixture.settingsOnDisk().mutedSessions, [first.id])
        fixture.clock.advance(by: 60)

        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
        }
        let drawnHeir = await running.daemon.shared.snapshot()?.agents
        let heir = try XCTUnwrap(drawnHeir?.first)
        XCTAssertEqual(drawnHeir?.count, 1, "the first process is gone")
        XCTAssertNotEqual(heir.id, first.id, "a new process is a new row")
        XCTAssertEqual(heir.state, heirIs.rawValue)
        let onDisk = try fixture.settingsOnDisk()
        await running.runtime.shutdown()
        return (heir.id, onDisk.mutedSessions, onDisk.mutedSince, pressed)
    }

    /// The big window sends the whole settings object from what it last saw,
    /// and the silences in it are a cycle old: the helper writes them itself,
    /// on the owner's press, when a silence ends and when it follows its
    /// conversation. A stale copy undoes none of those.
    func testAWholeSettingsWriteLeavesTheSilencesAlone() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()
        _ = try await running.daemon.handle(.setSessionTracking(sessionID: "kj", muted: true))

        let response = try await running.daemon.handle(.updateSettings(
            Settings(sleepMode: .off, monitoringEnabled: false, theme: .dark, mutedSessions: ["stale"])
        ), context: .inProcess)

        let onDisk = try fixture.settingsOnDisk()
        XCTAssertEqual(onDisk.theme, .dark)
        XCTAssertEqual(onDisk.mutedSessions, ["kj"])
        let answered = try ProtocolCodec.decodeDomain(Settings.self, from: response.payload)
        XCTAssertEqual(answered.mutedSessions, ["kj"], "the answer says what was kept")
        await running.runtime.shutdown()
    }

    private func XCTAssertThrowsRefusal(
        _ refusal: AgentSectionRefusal,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> HelperRouteResponse
    ) async {
        do {
            _ = try await body()
            XCTFail("\(refusal) was not refused", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? AgentSectionRefusal, refusal, file: file, line: line)
        }
    }

    /// The handshake carries the moment only if the daemon hands it to the router,
    /// and a moment that never got there looks exactly like a helper too old to
    /// know its own — an empty line either way. So the wiring is asserted rather
    /// than left to be noticed on the owner's screen.
    func testTheDaemonHandsItsOwnMomentToTheHandshake() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let live = await running.daemon.socket?.router
        let router = try XCTUnwrap(live)

        let answer = await router.handle(try RequestEnvelope(
            requestID: "hello-1",
            type: "hello",
            payload: [:]
        ))

        let payload = try XCTUnwrap(answer.payload)
        guard case .string(let written)? = payload["built_at"] else {
            return XCTFail("the handshake said nothing about when this helper was built")
        }
        XCTAssertFalse(written.isEmpty)
        await running.runtime.shutdown()
    }

    /// One agent process, recognised by the fixture's signature provider, in a
    /// directory the hook events above name.
    private static let agent = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_242,
            startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath:
            "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: "codex"
    )

    /// The same agent resumed under a new process a minute ago.
    private static let resumedAgent = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_343,
            startTime: UInt64(now.addingTimeInterval(-60).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath: agent.resolvedExecutablePath,
        cwd: agent.cwd,
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: agent.basename
    )

    /// The owner may click «seen» in the second the agent already answered, or on
    /// a row the helper has since forgotten. That is not a refusal: nothing
    /// happened, and the answer says so.
    func testSeeingASessionTheHelperIsNotWaitingOnIsAnsweredNotRefused() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.acknowledgeSession("nobody"))

        XCTAssertEqual(response.type, "session_acknowledged")
        XCTAssertEqual(response.payload["changed"], .bool(false))
        await running.runtime.shutdown()
    }

    /// Where the owner is looking is told to the helper as a terminal name and
    /// nothing else; the answer says whether any episode was seen by it. With
    /// nothing waiting in this fixture, nothing was — and that is an answer.
    func testTheOwnersTerminalIsTakenAndAnswered() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let shown = try await running.daemon.handle(.setOwnerTerminal("ttys041"))
        XCTAssertEqual(shown.type, "owner_terminal_set")
        XCTAssertEqual(shown.payload["changed"], .bool(false))

        let gone = try await running.daemon.handle(.setOwnerTerminal(nil))
        XCTAssertEqual(gone.type, "owner_terminal_set")
        XCTAssertEqual(gone.payload["changed"], .bool(false))
        await running.runtime.shutdown()
    }

    // MARK: - History

    /// Host samples used to take the whole budget, so a day-wide question answered
    /// with measurements and no incidents at all.
    func testHistoryDividesOneBudgetBetweenSamplesAndIncidents() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        try await Self.seed(fixture) { store in
            for offset in 0..<5 {
                try await store.insert(host: Self.hostSample(secondsFromNow: Double(offset)))
            }
            try await store.upsert(session: Self.session)
            for offset in 0..<4 {
                try await store.insert(agent: AgentSample(
                    sessionID: Self.session.id,
                    capturedAt: Self.now.addingTimeInterval(Double(offset)),
                    cpuPercent: MachineCPUShare(percent: 1),
                    memoryBytes: 1
                ))
            }
            for offset in 0..<3 {
                try await store.upsert(incident: Self.incident(
                    id: "incident-\(offset)",
                    secondsFromNow: Double(offset)
                ))
            }
        }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.queryHistory(HistoryQuery(
            from: Self.now.addingTimeInterval(-60),
            to: Self.now.addingTimeInterval(60),
            limit: 6
        )))

        XCTAssertEqual(response.type, "history")
        let page = try ProtocolCodec.decodeDomain(HistoryPage.self, from: response.payload)
        XCTAssertEqual(page.hostSamples.count, 2)
        XCTAssertEqual(page.agentSamples.count, 2)
        XCTAssertEqual(page.incidents.count, 2)
        await running.runtime.shutdown()
    }

    /// The caller names how many points its chart can draw; the width of a bucket is
    /// the daemon's to choose, and a bucket nothing fell into is not sent at all.
    func testHostSeriesChoosesTheWidthAndSendsNoBucketForAGapInTheRecord() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        try await Self.seed(fixture) { store in
            try await store.insert(host: Self.hostSample(secondsFromNow: 10, cpuPercent: 20))
            try await store.insert(host: Self.hostSample(secondsFromNow: 20, cpuPercent: 40))
            // Nothing between 200 and 400: the helper was not running then.
            try await store.insert(host: Self.hostSample(secondsFromNow: 410, cpuPercent: 5))
        }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.queryHostSeries(HostSeriesQuery(
            from: Self.now,
            to: Self.now.addingTimeInterval(600),
            buckets: 3
        )))

        XCTAssertEqual(response.type, "host_series")
        let series = try ProtocolCodec.decodeDomain(HostSeries.self, from: response.payload)
        XCTAssertEqual(series.bucketSeconds, 200)
        XCTAssertEqual(series.buckets.count, 2, "the empty middle bucket was sent as a zero")
        XCTAssertEqual(series.buckets.first?.start, Self.now)
        XCTAssertEqual(series.buckets.first?.sampleCount, 2)
        XCTAssertEqual(series.buckets.first?.cpuPercentAverage, MachineCPUShare(percent: 30))
        XCTAssertEqual(series.buckets.first?.cpuPercentPeak, MachineCPUShare(percent: 40))
        XCTAssertEqual(series.buckets.last?.start, Self.now.addingTimeInterval(400))
        XCTAssertEqual(series.buckets.last?.sampleCount, 1)
        await running.runtime.shutdown()
    }

    /// Thirty days of incidents are hundreds of rows, and in a shared history answer
    /// the measurements crowd them out. This route carries nothing else.
    func testIncidentsComeBackNewestFirstAndStopAtTheLimit() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        try await Self.seed(fixture) { store in
            try await store.upsert(incident: Self.incident(id: "oldest", secondsFromNow: -3_600))
            try await store.upsert(incident: Self.incident(id: "middle", secondsFromNow: -1_800))
            try await store.upsert(incident: Self.incident(id: "newest", secondsFromNow: -600))
        }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.queryIncidents(IncidentQuery(
            from: Self.now.addingTimeInterval(-24 * 60 * 60),
            to: Self.now,
            limit: 2
        )))

        XCTAssertEqual(response.type, "incidents")
        let page = try ProtocolCodec.decodeDomain(IncidentPage.self, from: response.payload)
        XCTAssertEqual(page.incidents.map(\.id), ["newest", "middle"])
        await running.runtime.shutdown()
    }

    // MARK: - Hooks

    func testRemovingOneVendorHookLeavesTheOtherInstalled() async throws {
        let fixture = try DaemonFixture(
            settings: Self.quiet,
            installedVendors: [.codex, .claude]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.removeHook(.codex))

        XCTAssertEqual(response.type, "hook_removed")
        XCTAssertEqual(response.payload["vendor"], .string("codex"))
        XCTAssertEqual(fixture.hookEditor.installed(), [.claude])
        XCTAssertEqual(fixture.events.values().filter { $0.hasPrefix("hook:") }, ["hook:remove:codex"])
        await running.runtime.shutdown()
    }

    /// The hook bridge writes to the socket as soon as launchd has the helper up, and
    /// that can be before the session stage exists. An event refused this way is one
    /// the bridge can see was refused; a silently dropped one is not.
    func testAHookEventArrivingBeforeTheSessionStageIsRefusedRatherThanDropped() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let daemon = try await fixture.makeDaemon()

        do {
            _ = try await daemon.handle(.hookEvent(HookEvent(
                vendor: .codex,
                event: "SessionStart",
                sessionID: "session-1",
                cwdBasename: "project",
                timestamp: Self.now
            )))
            XCTFail("Expected the route to refuse the event")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .stageUnavailable)
        }
    }

    // MARK: - Telegram

    /// The token is proved by building a session out of it, but with Telegram off
    /// nothing is started: the owner may set the token before turning the channel on.
    func testATokenSetWhileTelegramIsOffIsStoredWithoutStartingASession() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.setTelegramToken("111:abc"))

        XCTAssertEqual(response.type, "telegram_token_set")
        XCTAssertEqual(try fixture.credentials.token(), "111:abc")
        XCTAssertTrue(fixture.events.values().contains("factory:111:abc"))
        XCTAssertTrue(fixture.events.values().contains("credential:set:111:abc"))
        XCTAssertTrue(
            fixture.telegram.activeTokens().isEmpty,
            "a session was started for a channel the owner has not enabled"
        )
        await running.runtime.shutdown()
    }

    func testBeginningABindingAnswersWithACodeAndTheMomentItExpires() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.beginBinding)

        XCTAssertEqual(response.type, "binding_challenge")
        guard case let .string(displayCode)? = response.payload["display_code"] else {
            return XCTFail("no display code in \(response.payload)")
        }
        XCTAssertEqual(displayCode.split(separator: "-").count, 4)
        XCTAssertTrue(
            displayCode.allSatisfy { $0 == "-" || $0.isHexDigit && !$0.isLowercase },
            displayCode
        )
        guard case let .string(expiresAt)? = response.payload["expires_at"] else {
            return XCTFail("no expiry in \(response.payload)")
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertNotNil(formatter.date(from: expiresAt), expiresAt)
        await running.runtime.shutdown()
    }

    /// Enabling the channel writes the new settings first and starts the session
    /// after. A session that refuses to start must not leave the helper believing
    /// Telegram is on: nothing would deliver, and nothing would say so.
    func testTelegramThatRefusesToStartLeavesTheChannelDisabledOnDisk() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "111:abc")
        fixture.telegram.failStart(token: "111:abc")

        do {
            _ = try await running.daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: false,
                telegramEnabled: true
            )), context: .inProcess)
            XCTFail("Expected the route to report the failed start")
        } catch {
            XCTAssertEqual(error as? TelegramAPIError, .httpFailure)
        }

        let stored = try JSONDecoder().decode(
            Settings.self,
            from: try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertFalse(stored.telegramEnabled)
        await running.runtime.shutdown()
    }

    // MARK: - Stopping

    /// A force stop exists only as the second half of a graceful one that left
    /// processes behind. Asked without that half, the route answers with a rejected
    /// challenge rather than an error, so the caller sees why.
    func testAForceStopWithoutAPreviousResultIsRejectedRatherThanPrepared() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.prepareForceStop("no-such-result"))

        XCTAssertEqual(response.type, "stop_challenge")
        let challenge = try ProtocolCodec.decodeDomain(StopChallenge.self, from: response.payload)
        XCTAssertEqual(challenge.state, .rejected)
        XCTAssertEqual(challenge.reason, .previousResultUnavailable)
        XCTAssertEqual(challenge.operation, .force)
        XCTAssertNil(challenge.id)
        await running.runtime.shutdown()
    }

    // MARK: - Diagnostics

    /// The export is what the owner approved and nothing else: the hash of the
    /// manifest they were shown is the only key that opens it.
    func testDiagnosticsAreExportedOnlyUnderTheHashThePreviewShowed() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let destination = fixture.root.appendingPathComponent("export", isDirectory: true)

        let preview = try await running.daemon.handle(.previewDiagnostics)
        XCTAssertEqual(preview.type, "diagnostic_preview")
        let manifest = try ProtocolCodec.decodeDomain(
            DiagnosticManifest.self,
            from: preview.payload
        )
        XCTAssertTrue(manifest.files.contains { $0.path == "settings.json" })

        do {
            _ = try await running.daemon.handle(.exportDiagnostics(
                manifestHash: String(repeating: "0", count: manifest.approvalHash.count),
                destination: destination
            ))
            XCTFail("Expected an export under an unapproved hash to be refused")
        } catch {
            XCTAssertEqual(error as? DiagnosticExporterError, .previewMismatch)
        }

        let export = try await running.daemon.handle(.exportDiagnostics(
            manifestHash: manifest.approvalHash,
            destination: destination
        ))

        XCTAssertEqual(export.type, "diagnostic_exported")
        XCTAssertEqual(
            export.payload["filename"],
            .string("saqlume-diagnostics-\(manifest.approvalHash.prefix(12)).json")
        )
        await running.runtime.shutdown()
    }

    // MARK: - Rule catalogue

    /// The panel owns the words and the helper owns the facts, so the panel has to
    /// be able to ask what the rules are and what each was told to measure at.
    func testTheCatalogueNamesEveryRuleThatRunsAndTheLevelItRunsAt() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: false,
            ruleSensitivities: ["identical_descendants": .off]
        )), context: .inProcess)
        let response = try await running.daemon.handle(.describeRules)

        XCTAssertEqual(response.type, "rule_catalogue")
        let catalogue = try ProtocolCodec.decodeDomain(RuleCatalogue.self, from: response.payload)
        XCTAssertEqual(
            catalogue.rules.map(\.id).sorted(),
            DefaultRules.all.map(\.id).sorted()
        )
        let descendants = try XCTUnwrap(catalogue.rules.first { $0.id == "identical_descendants" })
        XCTAssertEqual(descendants.sensitivity, .off)
        XCTAssertEqual(descendants.sensitivities, [.off, .low, .medium, .high])

        // A rule nobody has moved reports the level it ships at rather than nothing.
        let memory = try XCTUnwrap(catalogue.rules.first { $0.id == "memory_pressure" })
        XCTAssertEqual(memory.sensitivity, .medium)
        XCTAssertEqual(memory.sensitivities, [.off, .low, .medium])
        XCTAssertEqual(memory.holdSeconds, 0)
        XCTAssertEqual(memory.cooldownSeconds, 900)

        await running.runtime.shutdown()
    }

    // MARK: - Updates, uninstall

    /// The check is off until the owner turns it on, and turning it on reaches no
    /// network here: the test bundle carries no feed, so the answer says so.
    func testUpdateCheckStaysOffUntilTheOwnerEnablesItAndThenReportsNoFeed() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let disabled = try await running.daemon.handle(.checkForUpdates)
        XCTAssertEqual(disabled.type, "release_status")
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(ReleaseStatus.self, from: disabled.payload).state,
            .disabled
        )

        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: false,
            updateChecksEnabled: true
        )), context: .inProcess)

        let enabled = try await running.daemon.handle(.checkForUpdates)
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(ReleaseStatus.self, from: enabled.payload).state,
            .unavailable
        )
        await running.runtime.shutdown()
    }

    /// Registering the service belongs to the app, not to the daemon, and the plan
    /// says so rather than leaving the app to assume it.
    func testTheUninstallPlanNamesTheIntegrationsAndLeavesRegistrationToTheApp() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.prepareUninstall)

        XCTAssertEqual(response.type, "uninstall_plan")
        XCTAssertEqual(response.payload["integrations"], .array([
            .string("codex_hook"), .string("claude_hook"), .string("agy_hook"), .string("telegram"),
        ]))
        XCTAssertEqual(
            response.payload["data_directory_basename"],
            .string(fixture.root.lastPathComponent)
        )
        XCTAssertEqual(
            response.payload["data_directory"],
            .string(fixture.root.resolvingSymlinksInPath().path)
        )
        XCTAssertEqual(response.payload["service_management_owned_by_ui"], .bool(true))
        await running.runtime.shutdown()
    }

    func testRemovingIntegrationsClearsBothHooksAndEveryTelegramCredential() async throws {
        let fixture = try DaemonFixture(installedVendors: [.codex, .claude])
        defer { fixture.remove() }
        let running = try await fixture.start(token: "111:abc")

        let response = try await running.daemon.handle(.removeIntegrations)

        XCTAssertEqual(response.type, "integrations_removed")
        XCTAssertEqual(fixture.hookEditor.installed(), [])
        XCTAssertNil(try fixture.credentials.token())
        let binding = try await fixture.credentials.binding()
        XCTAssertNil(binding)
        await running.runtime.shutdown()
    }

    /// The reply has to leave before the helper does: the app is waiting on the
    /// socket, and a shutdown that ran first would take the answer with it.
    func testShutdownForUninstallAnswersBeforeItAsksTheHelperToStop() async throws {
        let fixture = try DaemonFixture(settings: Self.quiet)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let termination = await running.daemon.termination

        let response = try await running.daemon.handle(.shutdownHelper)

        XCTAssertEqual(response.type, "shutdown_accepted")
        let requestedByTheTimeTheAnswerReturned = await termination.wasRequested()
        XCTAssertFalse(
            requestedByTheTimeTheAnswerReturned,
            "the helper stopped before its answer could reach the app"
        )
        var requested = false
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline, !requested {
            requested = await termination.wasRequested()
            if !requested { try? await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(requested, "the shutdown was accepted and never asked for")
        await running.runtime.shutdown()
    }

    // MARK: - Settings on disk

    /// launchd restarts a failed start forever, so unreadable settings must not keep
    /// the helper out of service. It comes up on the defaults and says so.
    func testSettingsThatAreNotAFileLeaveTheHelperOnItsDefaultsAndSaySoInTheJournal() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .always))
        defer { fixture.remove() }
        let settingsURL = fixture.root.appendingPathComponent("settings.json")
        try FileManager.default.removeItem(at: settingsURL)
        try FileManager.default.createDirectory(at: settingsURL, withIntermediateDirectories: false)

        let running = try await fixture.start()

        let effective = await running.daemon.shared.settings()
        XCTAssertEqual(effective.sleepMode, .agentsOnly)
        XCTAssertTrue(try Self.journal(fixture).contains("runtime.settings.unreadable"))
        await running.runtime.shutdown()
    }

    func testSettingsLargerThanAnySettingsFileLeaveTheHelperOnItsDefaults() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .always))
        defer { fixture.remove() }
        try Data(repeating: 0x20, count: 16_385).write(
            to: fixture.root.appendingPathComponent("settings.json"),
            options: [.atomic]
        )

        let running = try await fixture.start()

        let effective = await running.daemon.shared.settings()
        XCTAssertEqual(effective.sleepMode, .agentsOnly)
        XCTAssertTrue(try Self.journal(fixture).contains("runtime.settings.unreadable"))
        await running.runtime.shutdown()
    }

    // MARK: - Language

    /// Settings already on disk name no language, and reading that as "no
    /// preference" is the only honest answer: the owner never chose, so the
    /// machine speaks for him.
    func testSettingsWithoutALanguageReadAsSystem() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"agents_only"}"#.utf8)
        )
        XCTAssertEqual(settings.language, .system)
    }

    /// A panel newer than the helper names a language this build has never heard
    /// of, and that must cost nothing but the language.
    ///
    /// Measured on the owner's machine: he chose Kazakh in a panel that spoke it
    /// while the helper beside it did not, and `update_settings` came back
    /// «Invalid Saqlume request payload» — the whole write refused over one
    /// word. The helper and the panel are registered separately and one is
    /// routinely newer, so this is the ordinary case rather than the odd one.
    func testALanguageThisBuildDoesNotKnowCostsNothingButTheLanguage() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"""
                {"sleepMode":"agents_only","language":"eo","theme":"solarized",
                 "monitoringEnabled":false,"mutedSessions":["a","b"]}
                """#.utf8)
        )

        XCTAssertEqual(settings.language, .system, "unknown is «the machine chooses»")
        XCTAssertEqual(settings.theme, .system)
        // Everything else in the same payload survives, which is the whole point.
        XCTAssertEqual(settings.sleepMode, .agentsOnly)
        XCTAssertFalse(settings.monitoringEnabled)
        XCTAssertEqual(settings.mutedSessions, ["a", "b"])
    }

    /// Kazakh is one of those words now, and on this machine it is not a
    /// hypothetical one: it shipped from 2026-09-07 until the owner had it taken
    /// out on 2026-09-24, so the settings already written to his disk name it.
    /// What he gets is the choice he would have had without it — the machine
    /// speaks for him — and not a refused write that would cost him every other
    /// setting in the same file.
    func testSettingsThatStillNameKazakhReadAsSystem() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"agents_only","language":"kk"}"#.utf8)
        )

        XCTAssertEqual(settings.language, .system)
    }

    /// The choice travels back whole through `update_settings`, like every other
    /// setting, and the helper holds what it was handed.
    func testTheChosenLanguageReachesTheHelperAndComesBack() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off))
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.updateSettings(
            Settings(sleepMode: .off, language: .ru)
        ), context: .inProcess)

        let effective = await running.daemon.shared.settings()
        XCTAssertEqual(effective.language, .ru)
        await running.runtime.shutdown()
    }

    // MARK: - Fixtures

    private static let session = SessionPersistenceRecord(
        id: "session-1",
        vendor: .codex,
        state: .working,
        cwdBasename: "project",
        startedAt: now,
        endedAt: nil
    )

    private static func hostSample(
        secondsFromNow: Double,
        cpuPercent: Double = 0
    ) throws -> HostSample {
        try HostSample(
            capturedAt: now.addingTimeInterval(secondsFromNow),
            cpuPercent: MachineCPUShare(percent: cpuPercent),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2
        )
    }

    /// Open, the way a run that ended without closing it leaves one. Opening the
    /// database closes it against its own opening time; seeding it already closed
    /// would stamp it with the machine's real clock, which retention — measuring
    /// against the fixture's clock — reads as years old and deletes.
    private static func incident(id: String, secondsFromNow: Double) -> Incident {
        Incident(
            id: id,
            ruleID: "host.cpu",
            severity: "warning",
            status: "open",
            message: "The machine was busy.",
            openedAt: now.addingTimeInterval(secondsFromNow)
        )
    }

    /// Writes into the database the daemon will open, before it opens it. Opening is
    /// what closes records a previous run left open, so seeding through a second
    /// live connection would race that pass rather than precede it.
    private static func seed(
        _ fixture: DaemonFixture,
        _ body: (PersistentPersistence) async throws -> Void
    ) async throws {
        let store = try await PersistentPersistence.open(at: fixture.databaseURL)
        try await body(store)
        await store.close()
    }

    /// A dozen programs, each busier than the last, so a list of five has rows
    /// in hand beyond the ones it publishes.
    private static func busyPrograms() -> [ProcessSnapshot] {
        (1...12).map { offset in
            ProcessSnapshot(
                identity: ProcessIdentity(
                    pid: pid_t(900 + offset),
                    startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970)
                        * 1_000_000,
                    uid: getuid()
                ),
                parentPID: 1,
                resolvedExecutablePath: "/bin/p\(offset)",
                cwd: nil,
                cpuPercent: MachineCPUShare(percent: Double(offset)),
                residentBytes: 1_024,
                basename: "p\(offset)"
            )
        }
    }

    private static func journal(_ fixture: DaemonFixture) throws -> String {
        try String(
            contentsOf: fixture.root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
    }
}

private extension DaemonFixture {
    func settingsOnDisk() throws -> Settings {
        try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: root.appendingPathComponent("settings.json"))
        )
    }
}

/// The ordinary run of events across the cycles, delivered the way the
/// bridge delivers them: the third codex review of 2026-12-03 wrote most of
/// these against the helper. The cases of its findings, and the one on the
/// edge of an answer, failed before its fix; the rest passed and pin a rule
/// a single change of the code broke without any other case noticing.
extension LiveHelperDaemonRequestTests {
    /// A Claude Code process in the project the events name.
    private static var claudeProcess: ProcessSnapshot {
        ProcessSnapshot(
            identity: agent.identity, parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.300",
            cwd: "/private/project", cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1024, basename: "claude"
        )
    }

    /// The hook event the bridge would send now: the agent's own input,
    /// sanitized as the bridge sanitizes it. The guard's word is the
    /// bridge's own and is built by it.
    private func wireEvent(
        _ name: String, _ vendor: AgentVendor, _ fixture: DaemonFixture, child: String? = nil
    ) throws -> HookEvent {
        if name == HookEvent.stopSentBack {
            return HookEvent(
                vendor: vendor, event: name, sessionID: "review", cwdBasename: "project",
                timestamp: fixture.clock.now()
            )
        }
        var raw = ["session_id": "review", "cwd": "/private/project", "hook_event_name": name]
        if let child { raw["agent_id"] = child }
        return try HookSanitizer.sanitize(
            vendor: vendor, input: JSONEncoder().encode(raw), receivedAt: fixture.clock.now()
        )
    }

    /// Through the wire protocol, as the socket hands it to the helper.
    private func deliver(_ event: HookEvent, to daemon: LiveHelperDaemon) async throws {
        let bytes = try ProtocolCodec.encodeRequest(RequestEnvelope(
            requestID: "wait", type: "hook_event", payload: ProtocolCodec.encodeDomain(event)
        ))
        let frame = try ProtocolCodec.decodeRequest(bytes)
        _ = try await daemon.handle(HelperRouteRequest.decode(kind: .hookEvent, payload: frame.payload))
    }

    /// Claude Code's own file, written now: asking the owner, or working.
    private func writeFile(_ fixture: DaemonFixture, asking: Bool) {
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: asking ? .waitingInput : .working,
            stateReportedAt: fixture.clock.now(), sessionIDs: ["review"], asksForAnAnswer: asking
        ), pid: Self.claudeProcess.identity.pid)
    }

    /// The owner answered, the agent asked again, and he silenced the row
    /// after both: the silence is for the question he silenced, and the
    /// answer before it does not end it.
    func testASilenceGivenAfterTheAnswerIsForTheNextQuestion() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .claude, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        let first = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(first?.agents.first)
        XCTAssertEqual(row.state, AgentSessionState.waitingPermission.rawValue)

        fixture.clock.advance(by: 1)
        try await send("PostToolUse")
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 1)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))
        let nowMuted = await run.daemon.shared.settings()
        XCTAssertEqual(nowMuted.mutedSince[row.id], fixture.clock.now())
        fixture.clock.advance(by: 1)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, Self.now.addingTimeInterval(8))
        XCTAssertEqual(last?.settings.mutedSessions, [row.id], "silenced after the answer")
        await run.runtime.shutdown()
    }

    /// A codex request held for its ten seconds was answered and the agent
    /// asked again; the owner came to the terminal after the second request
    /// and left before the cycle. He has seen the request he will be told of.
    func testAVisitAfterTheNextRequestCameIsAVisitToIt() async throws {
        let plain = Self.agent
        let agent = ProcessSnapshot(
            identity: plain.identity, parentPID: plain.parentPID,
            resolvedExecutablePath: plain.resolvedExecutablePath, cwd: plain.cwd,
            cpuPercent: plain.cpuPercent, residentBytes: plain.residentBytes,
            basename: plain.basename, tty: "ttys041"
        )
        let fixture = try DaemonFixture(processes: [[agent]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .codex, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 0.5)
        try await send("PostToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PreToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 0.5)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        fixture.clock.advance(by: 2.5)
        _ = try await run.daemon.handle(.setOwnerTerminal(nil))
        fixture.clock.advance(by: 0.5)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.tty, "ttys041")
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, Self.now.addingTimeInterval(6.5))
        XCTAssertEqual(
            last?.agents.first?.attention, SessionAttention.seen.rawValue,
            "he was there after the second request came")
        await run.runtime.shutdown()
    }

    /// A subagent coming back after the agent asked again is not when the
    /// question began.
    func testASubagentsReturnIsNotWhenTheNextQuestionBegan() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String, child: String? = nil) async throws {
            try await deliver(wireEvent(name, .claude, fixture, child: child), to: run.daemon)
        }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("SubagentStart", child: "child")
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        let first = await run.daemon.shared.snapshot()
        XCTAssertEqual(first?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        fixture.clock.advance(by: 0.5)
        try await send("PostToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PreToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PermissionRequest")
        let asked = fixture.clock.now()
        fixture.clock.advance(by: 2.5)
        try await send("SubagentStop", child: "child")
        fixture.clock.advance(by: 1)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, asked)
        XCTAssertEqual(last?.agents.first?.stateSince, asked, "the subagent came back later")
        await run.runtime.shutdown()
    }

    /// A silence given at work stands through a codex request held for its
    /// ten seconds, and ends when the request is answered — though the cycle
    /// that sees the answer finds the agent asking again.
    func testASilenceEndsWithAnAnswerToARequestStillHeld() async throws {
        let fixture = try DaemonFixture(processes: [[Self.agent]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .codex, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        let snap = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(snap?.agents.first?.id)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        let first = await run.daemon.shared.snapshot()
        XCTAssertEqual(first?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(first?.settings.mutedSessions, [id])
        fixture.clock.advance(by: 1)
        try await send("PostToolUse")
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, Self.now.addingTimeInterval(8))
        XCTAssertEqual(last?.settings.mutedSessions, [], "the first request was answered")
        await run.runtime.shutdown()
    }

    /// Claude Code's file asks the second question before its hook comes:
    /// it is a new question from the cycle that reads it — its own episode,
    /// unseen, and the silence given at the first one is spent.
    func testASecondQuestionTheFileAsksFirstIsANewOne() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .claude, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        let first = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(first?.agents.first)
        XCTAssertEqual(row.state, AgentSessionState.waitingPermission.rawValue)
        _ = try await run.daemon.handle(.acknowledgeSession(row.id))
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))
        fixture.clock.advance(by: 1)
        writeFile(fixture, asking: false)
        try await send("PostToolUse")
        fixture.clock.advance(by: 3.90)
        try await send("PreToolUse")
        fixture.clock.advance(by: 0.09)
        writeFile(fixture, asking: true)
        let secondQuestion = fixture.clock.now()
        fixture.clock.advance(by: 0.01)
        await run.daemon.runSamplingCycle()
        let file = await run.daemon.shared.snapshot()
        XCTAssertEqual(file?.agents.first?.askingSince, secondQuestion)
        XCTAssertEqual(file?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        fixture.clock.advance(by: 0.01)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 4.99)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.askingSince, secondQuestion)
        XCTAssertNotEqual(last?.agents.first?.waitingSince, row.waitingSince, "another question")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue, "not seen yet")
        XCTAssertEqual(last?.settings.mutedSessions, [], "the first one's silence is spent")
        await run.runtime.shutdown()
    }

    /// A question only the file asks stands through a subagent coming back:
    /// the same question, seen and silenced as it was.
    func testASubagentsReturnLeavesTheFilesQuestionStanding() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String, _ child: String? = nil) async throws {
            try await deliver(wireEvent(name, .claude, fixture, child: child), to: run.daemon)
        }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("SubagentStart", "child")
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        writeFile(fixture, asking: true)
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        let snap = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(snap?.agents.first)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(row.stateSource, SessionStateSource.agentFile.rawValue)
        _ = try await run.daemon.handle(.acknowledgeSession(row.id))
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))
        fixture.clock.advance(by: 3)
        try await send("SubagentStop", "child")
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, row.askingSince)
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue, "the file still asks")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue, "the same question")
        XCTAssertEqual(last?.settings.mutedSessions, [row.id], "nobody answered it")
        await run.runtime.shutdown()
    }

    /// The guard's word came before its stop, and a scan missed the process
    /// between them: the stop still finds its word, and the next stop is
    /// the agent's to show.
    func testAMissedProcessKeepsItsStopWhenTheGuardsWordCameFirst() async throws {
        let fixture = try DaemonFixture(processes: [[Self.agent], [Self.agent], [], [Self.agent]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        try await deliver(wireEvent("UserPromptSubmit", .codex, fixture), to: run.daemon)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 4.98)
        let original = try wireEvent("Stop", .codex, fixture)
        fixture.clock.advance(by: 0.01)
        try await deliver(wireEvent(HookEvent.stopSentBack, .codex, fixture), to: run.daemon)
        fixture.clock.advance(by: 0.01)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 0.01)
        try await deliver(original, to: run.daemon)
        fixture.clock.advance(by: 0.89)
        try await deliver(wireEvent("Stop", .codex, fixture), to: run.daemon)
        fixture.clock.advance(by: 4.1)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        await run.runtime.shutdown()
    }

    /// A silence given at a question ends with its answer, though the cycle
    /// that reads the answer already finds the next question.
    func testASilenceEndsWhenTheNextQuestionIsAlreadyAsked() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .claude, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        let first = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(first?.agents.first)
        XCTAssertEqual(row.state, AgentSessionState.waitingPermission.rawValue)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))
        fixture.clock.advance(by: 1)
        try await send("PostToolUse")
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [])
        await run.runtime.shutdown()
    }

    /// Work said before Claude Code's file asked, and delivered after a cycle
    /// showed the question — with the question's own hook — is no answer to
    /// it: the same question, seen and silenced as it was. A residual risk
    /// of the second codex review of 2026-12-03, and the bound of the rule
    /// that lets the file's question be a new one.
    func testWorkSaidBeforeTheFilesQuestionIsNoAnswerToIt() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .claude, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        let late = try wireEvent("PostToolUse", .claude, fixture)
        fixture.clock.advance(by: 1)
        writeFile(fixture, asking: true)
        let itsHook = try wireEvent("PermissionRequest", .claude, fixture)
        fixture.clock.advance(by: 2)
        await run.daemon.runSamplingCycle()
        let shown = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(shown?.agents.first)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(row.stateSource, SessionStateSource.agentFile.rawValue)
        _ = try await run.daemon.handle(.acknowledgeSession(row.id))
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))

        fixture.clock.advance(by: 1)
        try await deliver(late, to: run.daemon)
        try await deliver(itsHook, to: run.daemon)
        fixture.clock.advance(by: 4)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, row.waitingSince, "the same question")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [row.id], "nobody answered it")
        await run.runtime.shutdown()
    }

    /// The owner came to the terminal while a codex request was held, stayed
    /// through his answer and the next request, and left before the cycle:
    /// he was there when the next request came, so it is seen. What counts is
    /// the last moment he was there, his leaving, not his coming.
    func testAVisitThroughTheNextRequestIsAVisitToIt() async throws {
        let plain = Self.agent
        let agent = ProcessSnapshot(
            identity: plain.identity, parentPID: plain.parentPID,
            resolvedExecutablePath: plain.resolvedExecutablePath, cwd: plain.cwd,
            cpuPercent: plain.cpuPercent, residentBytes: plain.residentBytes,
            basename: plain.basename, tty: "ttys041"
        )
        let fixture = try DaemonFixture(processes: [[agent]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .codex, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 1)
        try await send("PreToolUse")
        fixture.clock.advance(by: 1)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 0.2)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        fixture.clock.advance(by: 0.3)
        try await send("PostToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PreToolUse")
        fixture.clock.advance(by: 0.5)
        try await send("PermissionRequest")
        fixture.clock.advance(by: 3)
        _ = try await run.daemon.handle(.setOwnerTerminal(nil))
        fixture.clock.advance(by: 0.5)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, Self.now.addingTimeInterval(6.5))
        XCTAssertEqual(
            last?.agents.first?.attention, SessionAttention.seen.rawValue,
            "he was there when the second request came")
        await run.runtime.shutdown()
    }

    /// The guard sent the turn back and the turn then truly ended within the
    /// same five seconds: that end is a stop for a silence given at work, and
    /// the work after it releases the silence. The guard's word is no answer
    /// to the second it held, so it does not carry the silence through.
    func testAStopAfterTheGuardsTurnStillEndsASilenceGivenAtWork() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String) async throws {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: "busy", cwdBasename: "project",
                timestamp: fixture.clock.now()
            )))
        }

        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(
            HelperRouteRequest.setSessionTracking(sessionID: row.id, muted: true)
        )
        fixture.clock.advance(by: 4.9)
        try await hook("Stop")
        fixture.clock.advance(by: 0.1)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 0.01)
        try await hook(HookEvent.stopSentBack)
        fixture.clock.advance(by: 1.5)
        try await hook("Stop")
        fixture.clock.advance(by: 3.49)
        await running.daemon.runSamplingCycle()
        let stopped = await running.daemon.shared.snapshot()
        XCTAssertEqual(stopped?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(stopped?.settings.mutedSessions, [row.id], "silenced while it waits")

        fixture.clock.advance(by: 1)
        try await hook("UserPromptSubmit")
        await running.daemon.runSamplingCycle()
        let afterIt = await running.daemon.shared.settings()
        XCTAssertEqual(afterIt.mutedSessions, [String](), "back at work after a stop")
        await running.runtime.shutdown()
    }
}

/// The same run of events, told moment by moment: the fourth codex review of
/// 2026-12-03 wrote these against the helper. The first ten failed before
/// its fix. Of the six after them, five passed and pin a rule a single
/// change of the code broke without any other case noticing, and
/// `testARequestAfterADeniedOneIsANewOne` pins where the rule on the file's
/// question stops. The last three pin rules the round's own mutations broke
/// unnoticed; whether they failed before the fix says nothing of them.
extension LiveHelperDaemonRequestTests {
    /// A case on its own clock: a moment is seconds from `now`, and the
    /// clock goes forward to it before what happens there, never back.
    private struct Moments {
        let fixture: DaemonFixture
        let daemon: LiveHelperDaemon
        let vendor: AgentVendor
    }

    /// The agent's process on a terminal of its own, `ttys041`, so a case
    /// can stand the owner in front of it.
    private func onItsTerminal(_ vendor: AgentVendor) throws -> DaemonFixture {
        let process = vendor == .codex ? Self.agent : Self.claudeProcess
        return try DaemonFixture(processes: [[ProcessSnapshot(
            identity: process.identity, parentPID: process.parentPID,
            resolvedExecutablePath: process.resolvedExecutablePath, cwd: process.cwd,
            cpuPercent: process.cpuPercent, residentBytes: process.residentBytes,
            basename: process.basename, tty: "ttys041"
        )]])
    }

    private func at(_ seconds: Double, _ moments: Moments) {
        let step = Self.now.addingTimeInterval(seconds).timeIntervalSince(moments.fixture.clock.now())
        XCTAssertGreaterThanOrEqual(step, 0, "the clock goes forward only")
        moments.fixture.clock.advance(by: step)
    }

    private func send(_ name: String, at seconds: Double, _ moments: Moments, child: String? = nil) async throws {
        at(seconds, moments)
        try await deliver(wireEvent(name, moments.vendor, moments.fixture, child: child), to: moments.daemon)
    }

    private func cycle(at seconds: Double, _ moments: Moments) async {
        at(seconds, moments)
        await moments.daemon.runSamplingCycle()
    }

    private func time(_ seconds: Double) -> Date { Self.now.addingTimeInterval(seconds) }

    /// Work Claude Code said before its file asked, delivered with the
    /// question's hook after a cycle showed the question, hides no answer
    /// that comes after it in the same batch: the next question is a new
    /// one, and the silence given at the first is spent.
    func testEarlierWorkInTheBatchHidesNoAnswerAfterIt() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(4.94, moments)
        let work = try wireEvent("PreToolUse", .claude, fixture)
        at(4.98, moments)
        writeFile(fixture, asking: true)
        let question = try wireEvent("PermissionRequest", .claude, fixture)
        await cycle(at: 5, moments)
        at(5.01, moments)
        try await deliver(work, to: run.daemon)
        try await deliver(question, to: run.daemon)
        at(5.25, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        at(6, moments)
        writeFile(fixture, asking: false)
        try await send("PostToolUse", at: 6, moments)
        try await send("PreToolUse", at: 8, moments)
        at(8.25, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 8.25, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8.25), "a new question")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [], "answered at 6")
        await run.runtime.shutdown()
    }

    /// Two questions answered between two cycles, and the owner silenced
    /// the row again between them: the second answer, not the first, is
    /// what a silence given before it is measured by.
    func testASilenceGivenAgainEndsWithTheNextAnswer() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        at(5.125, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 5.5, moments)
        try await send("PreToolUse", at: 6, moments)
        try await send("PermissionRequest", at: 6.25, moments)
        at(6.75, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: false))
        at(7.25, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 8, moments)
        try await send("PreToolUse", at: 9, moments)
        try await send("PermissionRequest", at: 9.25, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(9.25))
        XCTAssertEqual(last?.settings.mutedSessions, [], "answered at 8, after the silence at 7.25")
        await run.runtime.shutdown()
    }

    /// A codex stop was shown; the owner answered it and the agent asked
    /// for permission; he came to the terminal while the request was held
    /// and left before any cycle. The request was there while he was: seen.
    func testAVisitToARequestAfterAShownStopCounts() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        let stopped = await run.daemon.shared.snapshot()
        XCTAssertEqual(stopped?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        try await send("UserPromptSubmit", at: 5.5, moments)
        try await send("PreToolUse", at: 6.5, moments)
        try await send("PermissionRequest", at: 7, moments)
        at(8, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(9.5, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        await cycle(at: 10, moments)
        await cycle(at: 15, moments)
        await cycle(at: 20, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(7))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// A stop held for the guard's word, a turn after it, and Claude Code's
    /// file asking: the owner was at the terminal when it asked and left
    /// before the cycle. The question is seen when the file shows it and
    /// stays seen when its hook comes.
    func testAVisitAfterTheFileAskedCountsThroughItsHook() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 4.875, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 6, moments)
        try await send("PreToolUse", at: 9.5, moments)
        at(9.625, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(9.93, moments)
        writeFile(fixture, asking: true)
        at(9.99, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        await cycle(at: 10, moments)
        let file = await run.daemon.shared.snapshot()
        XCTAssertEqual(file?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(file?.agents.first?.attention, SessionAttention.seen.rawValue, "it asked before he left")
        try await send("PermissionRequest", at: 10.01, moments)
        await cycle(at: 15, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The owner silenced a codex row drawn working while its request was
    /// held, answered the request, and the agent asked again: the silence
    /// was for the request he answered, and is spent.
    func testASilenceGivenWhileARequestIsHeldEndsWithItsAnswer() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        at(5.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 7, moments)
        try await send("PreToolUse", at: 8, moments)
        try await send("PermissionRequest", at: 8.5, moments)
        await cycle(at: 10, moments)
        await cycle(at: 15, moments)
        await cycle(at: 20, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8.5))
        XCTAssertEqual(last?.settings.mutedSessions, [])
        await run.runtime.shutdown()
    }

    /// The owner answered a question and the turn ended; he silenced the
    /// row, still drawn at the question, after the stop. The cycle holds the
    /// stop a second for the guard and draws work: the silence is for that
    /// stop and stands through the second and after it.
    func testASilenceGivenAfterAStopStandsThroughTheGuardsSecond() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        try await send("PostToolUse", at: 6, moments)
        try await send("Stop", at: 9.25, moments)
        at(9.75, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        await cycle(at: 10, moments)
        let held = await run.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(held?.settings.mutedSessions, [id], "the guard's second")
        await cycle(at: 15, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(9.25))
        XCTAssertEqual(last?.settings.mutedSessions, [id], "the stop it was given at")
        await run.runtime.shutdown()
    }

    /// The owner answered a codex stop and the agent asked for permission
    /// later: while the request is held the row is drawn working, and the
    /// work began with his answer, not with the request.
    func testWorkDrawnOverAHeldRequestIsTimedFromTheAnswer() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 5.5, moments)
        try await send("PreToolUse", at: 8.75, moments)
        try await send("PermissionRequest", at: 9, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.agents.first?.workingSince, time(5.5))
        XCTAssertEqual(last?.agents.first?.stateSince, time(5.5))
        await run.runtime.shutdown()
    }

    /// Claude Code's file asked while the cycle was scanning processes, after
    /// the moment the cycle took and after the tool's own `PreToolUse`: that
    /// work is the question's beginning, not an answer to it. The cycle
    /// after it keeps the question, its seen mark and its silence.
    func testAQuestionAskedDuringTheScanIsNoAnswerToItself() async throws {
        let fixture = try DaemonFixture(processes: [[Self.claudeProcess]])
        defer { fixture.remove() }
        let run = try await fixture.start()
        func send(_ name: String) async throws { try await deliver(wireEvent(name, .claude, fixture), to: run.daemon) }
        try await send("UserPromptSubmit")
        await run.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        let gate = fixture.processProvider.holdNextScan()
        let scan = Task { await run.daemon.runSamplingCycle() }
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { gate.entered.wait(); entered.resume() }
        }
        do {
            fixture.clock.advance(by: 0.125)
            try await send("PreToolUse")
            fixture.clock.advance(by: 0.125)
            writeFile(fixture, asking: true)
            fixture.clock.advance(by: 0.125)
            try await send("PermissionRequest")
        } catch {
            gate.open.signal()
            await scan.value
            throw error
        }
        gate.open.signal()
        await scan.value
        let shown = await run.daemon.shared.snapshot()
        let row = try XCTUnwrap(shown?.agents.first)
        XCTAssertEqual(row.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(row.waitingSince, time(5))
        fixture.clock.advance(by: 0.625)
        _ = try await run.daemon.handle(.acknowledgeSession(row.id))
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: row.id, muted: true))
        fixture.clock.advance(by: 4)
        await run.daemon.runSamplingCycle()
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, row.waitingSince, "the same question")
        XCTAssertEqual(last?.agents.first?.askingSince, row.askingSince, "the window tells questions by it")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [row.id], "nobody answered it")
        await run.runtime.shutdown()
    }

    /// Claude Code runs its hooks apart from itself, and a `PreToolUse` can
    /// take its moment after the dialog it comes before is already on the
    /// screen and in the file. The tool's `PreToolUse` and
    /// `PermissionRequest` after a question the file asked are the
    /// question's own: the same question, seen as it was.
    func testTheHooksOfTheFilesQuestionAreNoAnswerToIt() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(4.99, moments)
        writeFile(fixture, asking: true)
        await cycle(at: 5, moments)
        let first = await run.daemon.shared.snapshot()
        XCTAssertEqual(first?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        try await send("PreToolUse", at: 5.01, moments)
        try await send("PermissionRequest", at: 5.03, moments)
        at(7, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, first?.agents.first?.askingSince)
        XCTAssertEqual(last?.agents.first?.waitingSince, first?.agents.first?.waitingSince)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// A question only Claude Code's file asks, after a stop the guard's
    /// second held and a turn: the owner came after it asked and left before
    /// the cycle. The file says when it asked, and he was there after that.
    func testAVisitAfterTheFileAskedIsTimedByTheFile() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 4.75, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 5.75, moments)
        try await send("PreToolUse", at: 6.25, moments)
        at(7, moments)
        writeFile(fixture, asking: true)
        at(7.5, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(9.5, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, time(7))
        XCTAssertEqual(last?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The last subagent coming back to a stop it held is the agent given
    /// its turn back: the state moves, and its clock with it.
    func testTheLastSubagentsReturnMovesTheStatesClock() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("SubagentStart", at: 1, moments)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        let running = await run.daemon.shared.snapshot()
        XCTAssertEqual(running?.agents.first?.state, AgentSessionState.runningSubagents.rawValue)
        try await send("SubagentStop", at: 7, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.agents.first?.stateSince, time(7))
        await run.runtime.shutdown()
    }

    /// The tool's answer said after Claude Code's file asked and before the
    /// cycle that showed the question, delivered after it: an answer, and
    /// the next question is a new one.
    func testAnAnswerBetweenTheFilesQuestionAndTheCycleCounts() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        at(3.75, moments)
        writeFile(fixture, asking: true)
        at(4.99, moments)
        let answer = try wireEvent("PostToolUse", .claude, fixture)
        await cycle(at: 5, moments)
        let first = await run.daemon.shared.snapshot()
        XCTAssertEqual(first?.agents.first?.waitingSince, time(5))
        XCTAssertEqual(first?.agents.first?.askingSince, time(3.75))
        at(5.01, moments)
        writeFile(fixture, asking: false)
        try await deliver(answer, to: run.daemon)
        at(5.5, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        try await send("PreToolUse", at: 8, moments)
        at(8.5, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 8.5, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8.5))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        await run.runtime.shutdown()
    }

    /// Codex goes on with its turn when the owner denies a request, and the
    /// next tool asks again: its `PreToolUse` right before the next
    /// `PermissionRequest` answers the request shown. It is no question's
    /// beginning: the hooks said that request themselves.
    func testARequestAfterADeniedOneIsANewOne() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        await cycle(at: 15, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(shown?.agents.first?.waitingSince, time(2))
        try await send("PreToolUse", at: 16.5, moments)
        try await send("PermissionRequest", at: 17, moments)
        await cycle(at: 20, moments)
        let held = await run.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.first?.state, AgentSessionState.working.rawValue, "it waits its ten seconds")
        await cycle(at: 30, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(17))
        await run.runtime.shutdown()
    }

    /// The owner came to the terminal while a codex request was held, and
    /// went straight to another terminal after the agent asked again: his
    /// leaving is a moment he was there.
    func testLeavingStraightForAnotherTerminalIsAMomentThere() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        at(5.25, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        try await send("PostToolUse", at: 6, moments)
        try await send("PreToolUse", at: 7, moments)
        try await send("PermissionRequest", at: 7.5, moments)
        at(9, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        await cycle(at: 10, moments)
        await cycle(at: 15, moments)
        await cycle(at: 20, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(7.5))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The owner silenced the row after his answer, while the agent worked
    /// on: the silence is for the next question, and the work it was given
    /// in does not end it.
    func testASilenceGivenAfterTheAnswerStandsThroughTheWorkAfterIt() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        try await send("PostToolUse", at: 5.5, moments)
        at(6.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PreToolUse", at: 8, moments)
        try await send("PermissionRequest", at: 8.5, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8.5))
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }

    /// The owner pressed Esc on a question and a subagent came back after:
    /// the question is still left, by the hooks' word on it rather than by
    /// their last event.
    func testAQuestionLeftStaysLeftThroughASubagentsReturn() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("SubagentStart", at: 0.5, moments, child: "child")
        try await send("PreToolUse", at: 1, moments)
        at(2, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        at(7.5, moments)
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: .backgroundJob, stateReportedAt: fixture.clock.now(),
            sessionIDs: ["review"], asksForAnAnswer: false
        ), pid: Self.claudeProcess.identity.pid)
        try await send("SubagentStop", at: 9, moments, child: "child")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        await run.runtime.shutdown()
    }

    /// Claude Code's file asked, and the question's own hooks came after the
    /// cycle that showed it; the owner looked, answered, and the next tool
    /// asked again with no word between of how the first one ended — the
    /// helper hears no tool that fails. Once the hooks said the question,
    /// the next `PreToolUse` before a `PermissionRequest` answers it: the
    /// second question is a new one, not the first seen.
    func testOnceItsHooksCameTheFilesQuestionIsAnsweredByTheNextTool() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(4.99, moments)
        writeFile(fixture, asking: true)
        await cycle(at: 5, moments)
        let first = await run.daemon.shared.snapshot()
        XCTAssertEqual(first?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        try await send("PreToolUse", at: 5.01, moments)
        try await send("PermissionRequest", at: 5.03, moments)
        at(5.5, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        at(6, moments)
        writeFile(fixture, asking: false)
        try await send("PreToolUse", at: 7, moments)
        at(7.25, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 7.25, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertTrue(last?.agents.first?.state == AgentSessionState.waitingPermission.rawValue
            || last?.agents.first?.state == AgentSessionState.waitingInput.rawValue)
        XCTAssertNotEqual(last?.agents.first?.waitingSince, first?.agents.first?.waitingSince, "a new question")
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        await run.runtime.shutdown()
    }

    /// The guard thought past its second, so the cycle showed the stop; its
    /// word, stamped with the stop's moment, came after, and the agent asked
    /// on the turn it sent back. The shown stop is over by the guard's word,
    /// and the question is a wait of its own, not the stop going on.
    func testAQuestionAfterAShownStopTheGuardSentBackIsANewWait() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 3, moments)
        let word = try wireEvent(HookEvent.stopSentBack, .claude, fixture)
        await cycle(at: 5, moments)
        let stopped = await run.daemon.shared.snapshot()
        XCTAssertEqual(stopped?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        at(5.5, moments)
        try await deliver(word, to: run.daemon)
        try await send("PreToolUse", at: 6, moments)
        try await send("PermissionRequest", at: 7, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, time(7))
        await run.runtime.shutdown()
    }

    /// The owner silenced a codex row drawn working while its request was
    /// held, answered the request, and the agent worked on with nothing more
    /// to ask. The row was drawn at work all along, but the silence was for
    /// the request, and the answer spent it: the cycle that hears the answer
    /// hands the row back. A new request held after the answer would leave
    /// the silence by another door — a held wait is not work — so this case
    /// asks for none.
    func testAnAnswerToAHeldRequestSpendsItsSilenceThoughWorkGoesOn() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        at(5.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 7, moments)
        await cycle(at: 10, moments)
        let answered = await run.daemon.shared.snapshot()
        XCTAssertEqual(answered?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(answered?.settings.mutedSessions, [], "the answer spent the silence")
        await run.runtime.shutdown()
    }
}

/// The fifth codex review of 2026-12-03, on the same clock: what it found
/// the fourth round's fix still got wrong, and the rules a single change of
/// the code broke without any case noticing.
extension LiveHelperDaemonRequestTests {
    /// A cycle held in its scan of processes, after it took its moment:
    /// what [actions] do happens while it scans, and the cycle reads the
    /// agent's file after them.
    private func duringTheScan(
        _ moments: Moments, at seconds: Double, _ actions: () async throws -> Void
    ) async throws {
        at(seconds, moments)
        let gate = moments.fixture.processProvider.holdNextScan()
        let scan = Task { await moments.daemon.runSamplingCycle() }
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { gate.entered.wait(); entered.resume() }
        }
        do { try await actions() } catch {
            gate.open.signal()
            await scan.value
            throw error
        }
        gate.open.signal()
        await scan.value
    }

    /// The guard's word was stamped a moment before the stop it sends back,
    /// and delivered after the cycle that held the stop for it. The pair is
    /// whole, the turn went on, and nobody answered anything: the silence
    /// given at work stands through the work and is for the next stop.
    func testAGuardsWordStampedBeforeItsHeldStopSpendsNoSilence() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(2, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        at(4.875, moments)
        let word = try wireEvent(HookEvent.stopSentBack, .codex, fixture)
        try await send("Stop", at: 4.937, moments)
        await cycle(at: 5, moments)
        let held = await run.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(held?.settings.mutedSessions, [id])
        at(5.125, moments)
        try await deliver(word, to: run.daemon)
        try await send("PreToolUse", at: 6.5, moments)
        try await send("PostToolUse", at: 7, moments)
        try await send("Stop", at: 8, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8))
        XCTAssertEqual(last?.settings.mutedSessions, [id], "no owner answered the guard")
        await run.runtime.shutdown()
    }

    /// The same pair, its word stamped before a stop the cycle already
    /// showed and the owner saw: the guard ended that wait, and the next
    /// stop is a wait of its own, from its own moment and not yet seen.
    func testAGuardsWordStampedBeforeItsShownStopEndsThatWait() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(3.875, moments)
        let word = try wireEvent(HookEvent.stopSentBack, .codex, fixture)
        try await send("Stop", at: 3.9, moments)
        await cycle(at: 5, moments)
        at(5.1, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        at(5.25, moments)
        try await deliver(word, to: run.daemon)
        try await send("Stop", at: 8, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, time(8))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        await run.runtime.shutdown()
    }

    /// While the cycle scanned, Claude Code asked, the owner answered, and
    /// it asked again; the cycle showed the second question from the file.
    /// The hooks the next cycle reads hold the first question and its
    /// answer before the second began: the answer spent the silence given
    /// at work, and the second question goes on as the one shown.
    func testAQuestionTheFileShowsHidesNoAnswerToTheOneBeforeIt() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(3, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await duringTheScan(moments, at: 5) {
            try await send("PreToolUse", at: 5.125, moments)
            at(5.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 5.375, moments)
            at(6.5, moments)
            writeFile(fixture, asking: false)
            try await send("PostToolUse", at: 7, moments)
            try await send("PreToolUse", at: 8, moments)
            at(8.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 8.375, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        await cycle(at: 14, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, shown?.agents.first?.waitingSince, "the question shown")
        XCTAssertEqual(last?.settings.mutedSessions, [], "the owner answered the first question at 7")
        await run.runtime.shutdown()
    }

    /// The same two questions, the file showing the second: the hooks of
    /// the first are not the hooks of the file's question, and the second's
    /// own `PreToolUse` is its beginning, not an answer to it. The owner
    /// marked it seen, and it stays the question he saw.
    func testAnEarlierQuestionsHooksAreNotTheFilesQuestions() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await duringTheScan(moments, at: 5) {
            try await send("PreToolUse", at: 5.125, moments)
            at(5.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 5.375, moments)
            at(6.875, moments)
            writeFile(fixture, asking: false)
            try await send("PostToolUse", at: 7, moments)
            at(8, moments)
            writeFile(fixture, asking: true)
            try await send("PreToolUse", at: 8.02, moments)
            try await send("PermissionRequest", at: 8.04, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        at(9, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        await cycle(at: 14, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, shown?.agents.first?.askingSince)
        XCTAssertEqual(last?.agents.first?.waitingSince, shown?.agents.first?.waitingSince)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The hooks once said a request, the owner pressed Esc, and the file
    /// went on to a job; ten minutes later the file asked a new question.
    /// The binding still says the old request, but it did not say this
    /// one: the new question's own `PreToolUse` is no answer to it.
    func testHooksOfAnOldQuestionDidNotSayTheFilesNewOne() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        at(2, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 2.05, moments)
        await cycle(at: 5, moments)
        at(6.5, moments)
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: .backgroundJob, stateReportedAt: fixture.clock.now(),
            sessionIDs: ["review"], asksForAnAnswer: false
        ), pid: Self.claudeProcess.identity.pid)
        await cycle(at: 10, moments)
        let left = await run.daemon.shared.snapshot()
        XCTAssertEqual(left?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        await cycle(at: 645, moments)
        try await duringTheScan(moments, at: 650) {
            try await send("UserPromptSubmit", at: 650.125, moments)
            at(650.2, moments)
            writeFile(fixture, asking: false)
            at(651.5, moments)
            writeFile(fixture, asking: true)
            try await send("PreToolUse", at: 651.55, moments)
            try await send("PermissionRequest", at: 651.6, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        at(652, moments)
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        await cycle(at: 657, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, shown?.agents.first?.askingSince)
        XCTAssertEqual(last?.agents.first?.waitingSince, shown?.agents.first?.waitingSince)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// A subagent in the background works on while the main agent asks:
    /// its tools are its own, and neither answer the main agent's question
    /// nor draw the row at work over it. The silence given at work stands.
    func testASubagentsWorkIsNoAnswerToTheMainAgentsQuestion() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("SubagentStart", at: 1.25, moments, child: "child")
        try await send("PreToolUse", at: 2, moments, child: "child")
        await cycle(at: 5, moments)
        at(5.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PreToolUse", at: 6, moments)
        at(6.25, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 6.375, moments)
        try await send("PostToolUse", at: 8, moments, child: "child")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.askingSince, time(6.25))
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [id], "the main agent's question is still on screen")
        await run.runtime.shutdown()
    }

    /// The owner allowed a request, and its tool runs long: the hooks still
    /// say the request, the file already works, and the row is drawn at
    /// work and silenced there. A background subagent's tool and its return
    /// come before the tool's `PostToolUse`: they begin no wait, so the
    /// `PostToolUse` answers nothing and the silence given at work stands.
    func testASubagentBesideALongToolBeginsNoWaitToAnswer() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("SubagentStart", at: 0.5, moments, child: "child")
        try await send("PreToolUse", at: 1.875, moments)
        at(1.9, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        let asked = await run.daemon.shared.snapshot()
        XCTAssertEqual(asked?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        at(6, moments)
        writeFile(fixture, asking: false)
        await cycle(at: 10, moments)
        let working = await run.daemon.shared.snapshot()
        XCTAssertEqual(working?.agents.first?.state, AgentSessionState.working.rawValue)
        at(11, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PreToolUse", at: 12, moments, child: "child")
        try await send("SubagentStop", at: 12.5, moments, child: "child")
        try await send("PostToolUse", at: 13, moments)
        await cycle(at: 15, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [id], "nothing was asked since the silence")
        await run.runtime.shutdown()
    }

    /// The owner left the terminal while the cycle scanned, and the file
    /// asked after he had gone: the question began without him, though the
    /// cycle that showed it took its moment before he left.
    func testLeavingBeforeTheFileAskedDuringTheScanIsNoVisit() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(2, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        try await duringTheScan(moments, at: 5) {
            at(5.25, moments)
            _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
            try await send("PreToolUse", at: 6, moments)
            at(6.5, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 6.75, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.id, id)
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(
            shown?.agents.first?.attention, SessionAttention.unseen.rawValue, "he left at 5.25, it asked at 6.5"
        )
        await cycle(at: 12, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        await run.runtime.shutdown()
    }

    /// The file asked, the owner was there and left, and the question's
    /// hook came after he had gone; one cycle read both. The question began
    /// with the file's word, and he saw it.
    func testAVisitAfterTheFileAskedCountsThoughItsHookCameLater() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(2, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        await cycle(at: 5, moments)
        try await send("PreToolUse", at: 6, moments)
        at(6.25, moments)
        writeFile(fixture, asking: true)
        at(6.625, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        try await send("PermissionRequest", at: 6.875, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.id, id)
        XCTAssertEqual(last?.agents.first?.askingSince, time(6.25))
        XCTAssertEqual(last?.agents.first?.stateSource, SessionStateSource.hook.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The file asked, the hooks worked on after it, and a cycle read both
    /// and drew the row at work; the file still says its old word when the
    /// hooks ask again. That word began no wait the owner was shown, and a
    /// visit between it and the hooks' request is none to the request.
    func testAFileWordACycleAlreadyReadBeginsNoLaterWait() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        at(2, moments)
        writeFile(fixture, asking: true)
        try await send("PostToolUse", at: 3, moments)
        await cycle(at: 5, moments)
        let working = await run.daemon.shared.snapshot()
        XCTAssertEqual(working?.agents.first?.state, AgentSessionState.working.rawValue)
        at(6, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(6.5, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        try await send("PreToolUse", at: 7.5, moments)
        try await send("PermissionRequest", at: 8, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue, "he left at 6.5, it asked at 8")
        await run.runtime.shutdown()
    }

    /// The owner answered a request the cycle showed, and silenced the row
    /// a second later, while the screen still said the request: the agent
    /// was at work when he silenced it, and the work going on does not end
    /// the silence.
    func testASilenceGivenAfterAnUnreadAnswerIsASilenceAtWork() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        try await send("PermissionRequest", at: 2, moments)
        await cycle(at: 5, moments)
        try await send("PostToolUse", at: 6, moments)
        at(7, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PreToolUse", at: 8, moments)
        await cycle(at: 10, moments)
        let working = await run.daemon.shared.snapshot()
        XCTAssertEqual(working?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(working?.agents.first?.workingSince, time(6))
        XCTAssertEqual(working?.settings.mutedSessions, [id], "silenced after the answer, at work")
        await cycle(at: 15, moments)
        let later = await run.daemon.shared.snapshot()
        XCTAssertEqual(later?.settings.mutedSessions, [id], "and for the stop that work ends in")
        await run.runtime.shutdown()
    }

    /// Work after a stop the owner answered began with his prompt, and the
    /// subagents it went on to began when they were started: two clocks,
    /// the work's and the state's.
    func testSubagentsAfterAnAnswerKeepTheirOwnClock() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 6, moments)
        try await send("PreToolUse", at: 7.5, moments)
        try await send("SubagentStart", at: 8, moments, child: "helper")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.id, id)
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.runningSubagents.rawValue)
        XCTAssertEqual(last?.agents.first?.workingSince, time(6))
        XCTAssertEqual(last?.agents.first?.stateSince, time(8))
        await run.runtime.shutdown()
    }

    /// A stop no guard's word came for, held its second and answered within
    /// it by the owner's prompt: a stop the work ended in, and the answer
    /// spends the silence given at that work.
    func testAStopAnsweredWithinItsGuardSecondSpendsTheSilenceAtWork() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(2, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("Stop", at: 4.75, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 5.375, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [], "the owner answered the stop")
        await run.runtime.shutdown()
    }

    /// Both halves of the guard's pair in one batch, and the next stop
    /// after them: the guard answered no wait the owner was asked, and the
    /// silence given at work is for the stop that stands.
    func testTheGuardsPairInOneBatchSpendsNoSilence() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(1, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("Stop", at: 2, moments)
        try await send(HookEvent.stopSentBack, at: 2.03, moments)
        try await send("Stop", at: 4, moments)
        await cycle(at: 5, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        XCTAssertEqual(last?.agents.first?.waitingSince, time(4))
        await run.runtime.shutdown()
    }

    /// Work said while the cycle scanned and before the file asked —
    /// after the moment the cycle took, though — is no answer to the
    /// file's question: the next cycle keeps the question and its mark.
    func testWorkInTheScanBeforeTheFileAskedIsNoAnswer() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 3, moments)
        try await duringTheScan(moments, at: 5) {
            try await send("PostToolUse", at: 5.25, moments)
            try await send("PreToolUse", at: 5.75, moments)
            at(6.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 6.375, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        _ = try await run.daemon.handle(.acknowledgeSession(id))
        await cycle(at: 12, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.waitingSince, shown?.agents.first?.waitingSince)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// He left in the very millisecond the stop was said: he was there once
    /// it began, and it is seen.
    func testLeavingAtTheStopsMomentCounts() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(4.875, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(5.5, moments)
        let stop = try wireEvent("Stop", .codex, fixture)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        try await deliver(stop, to: run.daemon)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.id, id)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }
}

/// The sixth codex review of 2026-12-03, on the same clock: what the fifth
/// round's fix still got wrong, and the rules a single change of the code
/// broke without any case noticing.
extension LiveHelperDaemonRequestTests {
    /// The main agent asked through the picker, which only its file says,
    /// while a background subagent went on with its tools. The subagent's
    /// work says nothing of the question: the row asks, and the silence
    /// given at it stands.
    func testABackgroundSubagentsToolLeavesThePickerAsking() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("SubagentStart", at: 1, moments, child: "background")
        try await send("PreToolUse", at: 2, moments, child: "background")
        try await send("PreToolUse", at: 3, moments)
        at(4, moments)
        writeFile(fixture, asking: true)
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        at(5.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 7, moments, child: "background")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }

    /// The file showed the main agent's question; a background subagent
    /// finished a tool in the milliseconds before the question's own hook.
    /// No answer came between them: the same question goes on, with its
    /// moment, and the silence given at work stands for it.
    func testASubagentFinishingBeforeTheMainAgentsRequestAnswersNothing() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("SubagentStart", at: 1, moments, child: "background")
        try await send("PreToolUse", at: 2, moments, child: "background")
        at(3, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PreToolUse", at: 4.925, moments)
        at(4.975, moments)
        writeFile(fixture, asking: true)
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        try await send("PostToolUse", at: 5.008, moments, child: "background")
        try await send("PermissionRequest", at: 5.025, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, shown?.agents.first?.waitingSince)
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }

    /// The main agent launched a background subagent beside a tool that
    /// asks permission, and the subagent's start came after the request.
    /// Starting it was no answer: the row still asks, and the silence given
    /// at the request stands.
    func testASubagentStartedBesideARequestAnswersNothing() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 4, moments)
        at(4.8, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 4.85, moments)
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        at(5.02, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("SubagentStart", at: 5.1, moments, child: "background")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }

    /// Two requests while a cycle scanned: the owner allowed the first, its
    /// tool failed — the helper does not listen to `PostToolUseFailure` —
    /// and the next tool asked again; the scan showed the second from the
    /// file. The next tool's `PreToolUse` answered the first, whose own hook
    /// said it: the silence given at work is spent.
    func testAnAnswerBeforeTheFilesQuestionCountsThoughItsToolFailed() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(3, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await duringTheScan(moments, at: 5) {
            try await send("PreToolUse", at: 5.125, moments)
            at(5.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 5.375, moments)
            at(6, moments)
            writeFile(fixture, asking: false)
            try await send("PreToolUse", at: 7, moments)
            at(7.25, moments)
            writeFile(fixture, asking: true)
            try await send("PermissionRequest", at: 7.375, moments)
        }
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        await cycle(at: 12, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [], "the first answer spent the silence")
        await run.runtime.shutdown()
    }

    /// The owner allowed a long tool in the terminal, and only its file said
    /// so; before the next cycle he silenced the row the screen still drew
    /// asking. The answer came before the silence: it is a silence at work,
    /// and the tool's end does not spend it.
    func testASilenceGivenAfterAnAnswerTheFileToldIsASilenceAtWork() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("PreToolUse", at: 1, moments)
        at(2, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 2.125, moments)
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        at(6, moments)
        writeFile(fixture, asking: false)
        at(7, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        await cycle(at: 10, moments)
        let answered = await run.daemon.shared.snapshot()
        XCTAssertEqual(answered?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(answered?.settings.mutedSessions, [id])
        try await send("PostToolUse", at: 14, moments)
        await cycle(at: 15, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }

    /// The owner stood at the agent's terminal through its stop and left;
    /// the next cycle missed the process, the one after found it again. He
    /// was there once it stopped, and the stop is seen.
    func testLeavingBeforeACycleThatMissedTheProcessStillCounts() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        at(1, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        try await send("Stop", at: 3, moments)
        at(4, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        let process = Self.agent
        fixture.processProvider.list([])
        await cycle(at: 5, moments)
        fixture.processProvider.list([ProcessSnapshot(
            identity: process.identity, parentPID: process.parentPID,
            resolvedExecutablePath: process.resolvedExecutablePath, cwd: process.cwd,
            cpuPercent: process.cpuPercent, residentBytes: process.residentBytes,
            basename: process.basename, tty: "ttys041"
        )])
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.id, id)
        XCTAssertEqual(last?.agents.first?.waitingSince, time(3))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// Claude Code's file said the turn was over; the owner left a moment
    /// later, and the stop, stamped after both, was held a second for the
    /// guard. He was there once the turn ended, and the stop is seen when
    /// it appears.
    func testLeavingAfterTheFileEndedTheTurnCountsThoughTheGuardHeldItsStop() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        at(1, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        await cycle(at: 5, moments)
        at(9.75, moments)
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: fixture.clock.now(),
            sessionIDs: ["review"], asksForAnAnswer: false
        ), pid: Self.claudeProcess.identity.pid)
        at(9.8125, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        try await send("Stop", at: 9.875, moments)
        await cycle(at: 10, moments)
        let held = await run.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.first?.state, AgentSessionState.working.rawValue)
        await cycle(at: 15, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(last?.agents.first?.waitingSince, time(9.875))
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The owner pressed Esc on a request while a job was out — the file
    /// said `shell` — and left a moment later. The prompt Claude Code then
    /// gives him began with his own key: he has seen it.
    func testEscOnARequestWithAJobOutIsSeenByWhoPressedIt() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        at(1, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        try await send("PreToolUse", at: 1.5, moments)
        at(1.75, moments)
        writeFile(fixture, asking: true)
        try await send("PermissionRequest", at: 2, moments)
        at(4.125, moments)
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: .backgroundJob, stateReportedAt: fixture.clock.now(),
            sessionIDs: ["review"], asksForAnAnswer: false
        ), pid: Self.claudeProcess.identity.pid)
        at(4.25, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        await cycle(at: 5, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(last?.agents.first?.stateSource, SessionStateSource.agentFile.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.seen.rawValue)
        await run.runtime.shutdown()
    }

    /// The guard's word came first and its stop after it, both in one
    /// batch: the pair is whole at the stop, and the turn goes back then.
    func testAWordBeforeItsStopSendsTheTurnBackAtTheStop() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        try await send("SubagentStart", at: 3, moments, child: "background")
        await cycle(at: 5, moments)
        let before = await run.daemon.shared.snapshot()
        XCTAssertEqual(before?.agents.first?.state, AgentSessionState.runningSubagents.rawValue)
        try await send(HookEvent.stopSentBack, at: 8, moments)
        try await send("Stop", at: 8.125, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.agents.first?.stateSince, time(8.125))
        await run.runtime.shutdown()
    }

    /// The owner's prompt after a stop, a background subagent started, and
    /// the main agent stopped with it out, all in one batch: the subagents
    /// run from their start, whether a cycle fell between the start and
    /// the stop or not.
    func testSubagentsRunFromTheirStartThoughTheMainAgentStoppedInTheBatch() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 6, moments)
        try await send("PreToolUse", at: 6.5, moments)
        try await send("SubagentStart", at: 7, moments, child: "background")
        try await send("Stop", at: 8, moments)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.runningSubagents.rawValue)
        XCTAssertEqual(last?.agents.first?.workingSince, time(6))
        XCTAssertEqual(last?.agents.first?.stateSince, time(7))
        await run.runtime.shutdown()
    }

    /// The guard's word was stamped a quarter of a second after the stop a
    /// cycle already showed, and delivered after that cycle. The pair is
    /// whole at the word: the turn went back then, not at the stop the
    /// owner was shown.
    func testAWordAfterItsShownStopSendsTheTurnBackAtTheWord() async throws {
        let fixture = try onItsTerminal(.codex)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .codex)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        try await send("Stop", at: 3.875, moments)
        at(4.125, moments)
        let word = try wireEvent(HookEvent.stopSentBack, .codex, fixture)
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        at(5.125, moments)
        try await deliver(word, to: run.daemon)
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.agents.first?.workingSince, time(4.125))
        XCTAssertEqual(last?.agents.first?.stateSince, time(4.125))
        await run.runtime.shutdown()
    }

    /// A subagent in front asked permission itself, and its own tool came
    /// back: that answers its request, and the silence given at it is
    /// spent.
    func testASubagentsOwnToolAnswersItsOwnRequest() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("SubagentStart", at: 1, moments, child: "front")
        try await send("PreToolUse", at: 2, moments, child: "front")
        try await send("PermissionRequest", at: 3, moments, child: "front")
        await cycle(at: 5, moments)
        let shown = await run.daemon.shared.snapshot()
        XCTAssertEqual(shown?.agents.first?.state, AgentSessionState.waitingPermission.rawValue)
        at(5.5, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("PostToolUse", at: 6, moments, child: "front")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [])
        await run.runtime.shutdown()
    }

    /// Claude Code's file still said the last turn's end when the next turn
    /// stopped and its stop was held for the guard; the owner had come and
    /// gone during the turn. The file's word is older than the work the stop
    /// ends: it is not that stop's beginning, and his visit is none to it.
    func testAFileWordOlderThanTheWorkIsNotTheHeldStopsBeginning() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        at(2, moments)
        fixture.sessionMetadataNow.set(AgentSessionMetadata(
            name: nil, reportedState: .waitingInput, stateReportedAt: fixture.clock.now(),
            sessionIDs: ["review"], asksForAnAnswer: false
        ), pid: Self.claudeProcess.identity.pid)
        try await send("Stop", at: 2, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 6, moments)
        await cycle(at: 10, moments)
        let working = await run.daemon.shared.snapshot()
        XCTAssertEqual(working?.agents.first?.state, AgentSessionState.working.rawValue)
        at(11, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys041"))
        at(12, moments)
        _ = try await run.daemon.handle(.setOwnerTerminal("ttys042"))
        try await send("Stop", at: 14.875, moments)
        await cycle(at: 15, moments)
        let held = await run.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.first?.state, AgentSessionState.working.rawValue)
        await cycle(at: 20, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(last?.agents.first?.attention, SessionAttention.unseen.rawValue)
        await run.runtime.shutdown()
    }

    /// The owner answered a stop the screen still showed and silenced the
    /// row; subagents took the work up before the next cycle. Subagents at
    /// work are work: the silence is for the stop that work ends in.
    func testASilenceGivenAfterAnAnswerHoldsThroughSubagents() async throws {
        let fixture = try onItsTerminal(.claude)
        defer { fixture.remove() }
        let run = try await fixture.start()
        let moments = Moments(fixture: fixture, daemon: run.daemon, vendor: .claude)
        try await send("UserPromptSubmit", at: 0, moments)
        await cycle(at: 0, moments)
        let drawn = await run.daemon.shared.snapshot()
        let id = try XCTUnwrap(drawn?.agents.first?.id)
        try await send("Stop", at: 3, moments)
        await cycle(at: 5, moments)
        try await send("UserPromptSubmit", at: 6, moments)
        at(7, moments)
        _ = try await run.daemon.handle(.setSessionTracking(sessionID: id, muted: true))
        try await send("SubagentStart", at: 8, moments, child: "front")
        await cycle(at: 10, moments)
        let last = await run.daemon.shared.snapshot()
        XCTAssertEqual(last?.agents.first?.state, AgentSessionState.runningSubagents.rawValue)
        XCTAssertEqual(last?.settings.mutedSessions, [id])
        await run.runtime.shutdown()
    }
}
