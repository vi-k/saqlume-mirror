import Foundation
import XCTest
@testable import SaqlumeCore

/// `saqlume-helper install` and `status` (task 110, design §4) on a double
/// of the user's service manager and of the socket, in temporary folders.
final class HelperInstallerTests: XCTestCase {
    private var root: URL!
    private var source: URL!
    private var systemd: FakeSystemd!
    private var probe: FakeProbe!
    private var hands: FakeHands!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("inst-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        source = root.appendingPathComponent("unpacked/saqlume-helper")
        try writeSource("build one")
        systemd = FakeSystemd()
        probe = FakeProbe(systemd: systemd)
        hands = FakeHands()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Before the first write

    func testEachCheckBeforeTheFirstWriteLeavesTheDiskAlone() {
        let cases: [(HelperInstaller.Unsuitable, (inout InstallerSystem, FakeSystemd) -> Void)] = [
            (.root, { system, _ in system.uid = 0 }),
            (.noSystemctl, { _, systemd in systemd.present = false }),
            (.noManager, { _, systemd in systemd.answering = false }),
            (.noSession, { _, systemd in systemd.session = false }),
        ]
        for (expected, arrange) in cases {
            systemd = FakeSystemd()
            probe = FakeProbe(systemd: systemd)
            var system = makeSystem()
            arrange(&system, systemd)

            XCTAssertEqual(HelperInstaller(system: system).install(), .failure(.unsuitable(expected)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: environment.data.path), "\(expected)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: environment.socketFolder.path), "\(expected)")
            XCTAssertEqual(systemd.actions, [], "\(expected)")
        }
    }

    // MARK: - Installing

    func testAFreshInstallationLaysEverythingAndStartsTheService() throws {
        let installed = try installed(HelperInstaller(system: makeSystem()).install())

        let program = environment.binURL.appendingPathComponent("saqlume-helper")
        XCTAssertEqual(try Data(contentsOf: program), try Data(contentsOf: source))
        XCTAssertEqual(try modified(program), try modified(source), "the time of the build")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: program.path))
        for name in RoleLinks.names {
            XCTAssertTrue(RoleLinks.isOurs(environment.binURL.appendingPathComponent(name)), name)
        }
        XCTAssertEqual(HelperPlaces.installed(executable: program.path)?.socketFolder, environment.socketFolder)
        XCTAssertEqual(
            try String(contentsOf: environment.data.appendingPathComponent(ServiceUnit.name), encoding: .utf8),
            try ServiceUnit.text(program: program.path, off: environment.serviceOffURL.path))
        XCTAssertEqual(systemd.actions, [
            "enable \(environment.data.path)/saqlume-helper.service", "daemon-reload", "restart",
        ])
        XCTAssertEqual(installed.pid, systemd.mainPID)
        XCTAssertEqual(installed.version, "0.5.0")
        XCTAssertTrue(installed.changed)
        XCTAssertFalse(installed.ranFromInstalled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: environment.binURL.path)
            .filter { $0.hasPrefix(".") }, [], "a staged file stayed")
    }

    /// The same build again: not one call to the service manager.
    func testInstallingTheSameBuildAgainDoesNothing() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.actions = []

        let again = try installed(HelperInstaller(system: makeSystem()).install())

        XCTAssertEqual(systemd.actions, [])
        XCTAssertFalse(again.changed)
    }

    /// Run from the installed copy: nothing to copy, the folder stays.
    func testTheInstalledCopyInstallingItselfCopiesNothing() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.actions = []
        var system = makeSystem()
        let program = environment.binURL.appendingPathComponent("saqlume-helper")
        system.running = program.path
        system.runningSource = program.path

        let again = try installed(HelperInstaller(system: system).install())

        XCTAssertTrue(again.ranFromInstalled)
        XCTAssertEqual(systemd.actions, [])
    }

    /// The window names its program installing the helper (task 111): it is
    /// written beside `bin`, an installation from a terminal keeps it, and a
    /// window that moved writes its new path and restarts the service, which
    /// reads it when it starts.
    func testTheWindowsProgramIsWrittenKeptAndReplaced() throws {
        let program = environment.binURL.appendingPathComponent("saqlume-helper")
        _ = try installed(HelperInstaller(system: makeSystem()).install(window: "/opt/saqlume/saqlume"))
        XCTAssertEqual(HelperPlaces.installed(executable: program.path)?.window, "/opt/saqlume/saqlume")
        systemd.actions = []

        let fromTerminal = try installed(HelperInstaller(system: makeSystem()).install())
        XCTAssertEqual(HelperPlaces.installed(executable: program.path)?.window, "/opt/saqlume/saqlume")
        XCTAssertEqual(fromTerminal.places.window, "/opt/saqlume/saqlume")
        XCTAssertEqual(systemd.actions, [], "nothing changed")

        _ = try installed(HelperInstaller(system: makeSystem()).install(window: "/home/a/saqlume/saqlume"))
        XCTAssertEqual(HelperPlaces.installed(executable: program.path)?.window, "/home/a/saqlume/saqlume")
        XCTAssertEqual(systemd.actions, ["restart"])
    }

    func testANewBuildReplacesTheProgramAndRestartsOnce() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.actions = []
        try writeSource("build two")

        let again = try installed(HelperInstaller(system: makeSystem()).install())

        XCTAssertEqual(systemd.actions, ["restart"])
        XCTAssertEqual(
            try Data(contentsOf: environment.binURL.appendingPathComponent("saqlume-helper")),
            Data("build two".utf8))
        XCTAssertEqual(again.pid, systemd.mainPID)
    }

    /// Cut off between the replacement and the restart: the service still
    /// runs the old file, and the next installation restarts it.
    func testAnInstallationCutBeforeTheRestartIsFinished() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        // The new file is in place, the service runs the one before it.
        try writeSource("build two")
        let program = environment.binURL.appendingPathComponent("saqlume-helper")
        try FileManager.default.removeItem(at: program)
        try FileManager.default.copyItem(at: source, to: program)
        systemd.actions = []

        _ = try installed(HelperInstaller(system: makeSystem()).install())

        XCTAssertEqual(systemd.actions, ["restart"])
    }

    func testAnotherHelperOnTheSocketIsNamed() throws {
        probe.foreign = 777
        var system = makeSystem()
        system.patience = 0.5

        XCTAssertEqual(HelperInstaller(system: system).install(), .failure(.foreignHelper(pid: 777)))
        // What was installed stays: a fixed build goes on top of it.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: environment.data.appendingPathComponent(ServiceUnit.name).path))
    }

    func testNobodyAnsweringSaysHowTheServiceStands() throws {
        probe.silent = true
        systemd.failsOnStart = 1
        var system = makeSystem()
        system.patience = 0.5

        XCTAssertEqual(
            HelperInstaller(system: system).install(), .failure(.noAnswer(activeState: "failed", exitStatus: 1)))
    }

    /// A terminal with another `XDG_DATA_HOME` installs where the enabled
    /// unit runs, not a second installation.
    func testThePreviousInstallationIsFoundWhateverTheEnvironment() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        let first = environment.data
        let elsewhere = HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": root.appendingPathComponent("other/share").path,
             "XDG_RUNTIME_DIR": root.appendingPathComponent("run").path],
            home: root, uid: 1000)
        try writeSource("build two")
        var system = makeSystem()
        system.environmentPlaces = elsewhere

        let again = try installed(HelperInstaller(system: system).install())

        XCTAssertEqual(again.places.data.path, first.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: elsewhere.data.path))
    }

    func testAFailedCallToSystemctlIsNamed() throws {
        systemd.refuse = "restart"

        guard case let .failure(.systemctl(call)) = HelperInstaller(system: makeSystem()).install() else {
            return XCTFail("not a systemctl failure")
        }
        XCTAssertEqual(call.arguments, ["restart"])
    }

    // MARK: - Status

    func testStatusSaysHowTheServiceStandsAndChangesNothing() throws {
        let installer = HelperInstaller(system: makeSystem())
        XCTAssertEqual(installer.status().state, .notInstalled)

        _ = try installed(installer.install())
        systemd.actions = []
        let running = installer.status()
        XCTAssertEqual(running.state, .running)
        XCTAssertEqual(running.pid, systemd.mainPID)
        XCTAssertEqual(running.version, "0.5.0")
        XCTAssertEqual(running.places?.data, environment.data)

        systemd.active = "inactive"
        systemd.mainPID = 0
        XCTAssertEqual(installer.status().state, .stopped)
        XCTAssertEqual(installer.status().version, "said 0.5.0", "asked of the program")

        systemd.active = "failed"
        systemd.exitStatus = 3
        XCTAssertEqual(installer.status().state, .failed)
        XCTAssertEqual(installer.status().reason, "exit_3")
        XCTAssertEqual(systemd.actions, [])
    }

    /// systemd that does not answer is not a service that is not there: the
    /// window would install over a helper the owner unregistered (task 430).
    func testStatusSaysUnknownWhenSystemdDoesNotSay() throws {
        let installer = HelperInstaller(system: makeSystem())
        _ = try installed(installer.install())
        _ = try unregistered(installer.unregister())
        systemd.refuse = "show"
        let status = installer.status()
        XCTAssertEqual(status.state, .unknown)
        XCTAssertEqual(status.reason, "systemctl_show_failed")
    }

    // MARK: - Uninstalling

    func testUninstallingAsksTheAnsweringHelperAndLeavesTheData() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.actions = []

        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertEqual(hands.calls, ["helper", "claude-state"])
        XCTAssertEqual(systemd.actions, ["stop", "disable", "daemon-reload"])
        for gone in [environment.binURL, environment.placesFileURL, environment.socketFolder,
                     environment.data.appendingPathComponent(ServiceUnit.name)] {
            XCTAssertFalse(exists(gone), gone.path)
        }
        XCTAssertTrue(exists(environment.data), "the data stays")
        XCTAssertTrue(done.wasInstalled)
        XCTAssertFalse(done.trashed)
    }

    func testASilentHelperHasItsIntegrationsRemovedByTheCommand() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        probe.silent = true
        hands.left = IntegrationsLeft(telegram: "locked", hooks: ["/home/a/claude-2"])

        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertEqual(hands.calls.first, "self")
        XCTAssertEqual(done.telegramLeft, "locked")
        XCTAssertEqual(done.hooksLeft, ["/home/a/claude-2"])
    }

    /// The usual removal finds the unit unloaded already: no call to
    /// disable it, and the files go all the same.
    func testAnUnloadedUnitIsNotDisabledAndItsFilesGo() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.enabledPath = nil
        systemd.mainPID = 0
        systemd.actions = []

        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertEqual(systemd.actions, [])
        XCTAssertFalse(exists(environment.binURL))
        XCTAssertTrue(done.wasInstalled)
        XCTAssertEqual(hands.calls.first, "self", "no helper answers an unloaded unit")
    }

    func testAServiceLeftFailedIsResetAndOnlyThen() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.failedAfterStop = true
        systemd.actions = []

        _ = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertEqual(systemd.actions, ["stop", "disable", "daemon-reload", "reset-failed"])
    }

    func testClaudesServerIsRemovedOnlyWhenOursAndJudgedByTheFile() throws {
        let cases: [([MCPServerState], HelperInstaller.ClaudeServer, Bool)] = [
            ([.installed, .missing], .removed, true),
            ([.installed, .installed], .left, true),
            ([.conflict], .untouched, false),
            ([.missing], .untouched, false),
        ]
        for (states, expected, removes) in cases {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("share"))
            systemd = FakeSystemd()
            probe = FakeProbe(systemd: systemd)
            hands = FakeHands()
            _ = try installed(HelperInstaller(system: makeSystem()).install())
            hands.claudeStates = states

            let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

            XCTAssertEqual(done.claudeServer, expected, "\(states)")
            XCTAssertEqual(hands.calls.contains("claude-remove"), removes, "\(states)")
        }
    }

    /// The folders of settings of their own are gone through too, and one
    /// server that stays in any of them is said (task 590).
    func testClaudesServerIsRemovedFromTheFoldersOfItsOwnToo() throws {
        let first = URL(fileURLWithPath: "/f/claude-2"), second = URL(fileURLWithPath: "/f/claude-3")
        for (states, expected) in [
            ([MCPServerState.installed, .missing], HelperInstaller.ClaudeServer.removed),
            ([.installed], .left),
        ] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("share"))
            systemd = FakeSystemd()
            probe = FakeProbe(systemd: systemd)
            hands = FakeHands()
            _ = try installed(HelperInstaller(system: makeSystem()).install())
            hands.folders = [(first, states), (second, [.conflict])]

            let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

            XCTAssertEqual(done.claudeServer, expected, "\(states)")
            XCTAssertEqual(hands.calls.filter { $0.hasPrefix("claude-remove") }, ["claude-remove claude-2"])
        }
    }

    /// A failed step stops the ones after it; nothing of the service moved.
    func testIntegrationsThatCannotBeRemovedStopTheRemoval() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        probe.silent = true
        hands.refusal = KeychainStoreError.operationFailed
        systemd.actions = []

        guard case .failure(.integrations) = HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false) else {
            return XCTFail("not an integrations failure")
        }
        XCTAssertEqual(systemd.actions, [])
        XCTAssertTrue(exists(environment.binURL))
    }

    func testNothingInstalledChangesNothing() throws {
        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertFalse(done.wasInstalled)
        XCTAssertEqual(systemd.actions, [])
        XCTAssertEqual(hands.calls, [])
        XCTAssertEqual(
            HelperInstaller(system: { var system = makeSystem(); system.uid = 0; return system }())
                .uninstall(dataToTrash: false),
            .failure(.unsuitable(.root)))
    }

    // MARK: - Unregistering (task 415)

    /// Only the service: it stops and is marked off; the unit stays enabled,
    /// and no hand touches the hooks, the token or Claude's server.
    func testUnregisteringStopsTheServiceAndLeavesEverythingElse() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        systemd.actions = []

        let done = try unregistered(HelperInstaller(system: makeSystem()).unregister())

        XCTAssertTrue(done.wasInstalled)
        XCTAssertEqual(systemd.actions, ["stop"])
        XCTAssertEqual(hands.calls, [])
        XCTAssertTrue(exists(environment.serviceOffURL))
        for kept in [environment.binURL.appendingPathComponent("saqlume-helper"), environment.placesFileURL,
                     environment.data.appendingPathComponent(ServiceUnit.name)] {
            XCTAssertTrue(exists(kept), kept.path)
        }
        XCTAssertNotNil(systemd.enabledPath, "the unit stays enabled")
        XCTAssertEqual(HelperInstaller(system: makeSystem()).status().state, .unregistered)

        // The condition keeps it down at the next start.
        try systemd.restart(ServiceUnit.name)
        XCTAssertEqual(HelperInstaller(system: makeSystem()).status().state, .unregistered)
    }

    /// Registered again, the mark goes and the service is back from the same
    /// installation, whatever the environment of the one registering it.
    func testInstallingAfterUnregisteringBringsTheSameInstallationBack() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        _ = try unregistered(HelperInstaller(system: makeSystem()).unregister())
        let elsewhere = HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": root.appendingPathComponent("other/share").path,
             "XDG_RUNTIME_DIR": root.appendingPathComponent("run").path],
            home: root, uid: 1000)
        var system = makeSystem()
        system.environmentPlaces = elsewhere

        let again = try installed(HelperInstaller(system: system).install())

        XCTAssertEqual(again.places.data.path, environment.data.path)
        XCTAssertFalse(exists(elsewhere.data), "no second installation")
        XCTAssertFalse(exists(environment.serviceOffURL))
        XCTAssertEqual(HelperInstaller(system: makeSystem()).status().state, .running)
        XCTAssertEqual(hands.calls, [])
    }

    /// A unit an older build laid has no condition: it is written anew,
    /// and read again, before the mark.
    func testAnOldUnitGetsItsConditionBeforeTheMark() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        let unit = environment.data.appendingPathComponent(ServiceUnit.name)
        let program = environment.binURL.appendingPathComponent("saqlume-helper").path
        let old = try String(contentsOf: unit, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("ConditionPathExists=") }.joined(separator: "\n")
        try Data(old.utf8).write(to: unit)
        systemd.actions = []

        _ = try unregistered(HelperInstaller(system: makeSystem()).unregister())

        XCTAssertEqual(systemd.actions, ["daemon-reload", "stop"])
        XCTAssertEqual(
            try String(contentsOf: unit, encoding: .utf8),
            try ServiceUnit.text(program: program, off: environment.serviceOffURL.path))
    }

    func testUnregisteringNothingChangesNothing() throws {
        let done = try unregistered(HelperInstaller(system: makeSystem()).unregister())

        XCTAssertFalse(done.wasInstalled)
        XCTAssertEqual(systemd.actions, [])
        XCTAssertFalse(exists(environment.serviceOffURL))
        XCTAssertEqual(
            HelperInstaller(system: { var system = makeSystem(); system.uid = 0; return system }()).unregister(),
            .failure(.unsuitable(.root)))
        systemd.present = false
        XCTAssertEqual(HelperInstaller(system: makeSystem()).unregister(), .failure(.unsuitable(.noSystemctl)))
    }

    /// The removal after it takes the mark with the unit, and the
    /// integrations without a helper.
    func testUninstallingAfterUnregisteringTakesTheMarkToo() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        _ = try unregistered(HelperInstaller(system: makeSystem()).unregister())

        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))

        XCTAssertTrue(done.wasInstalled)
        XCTAssertEqual(hands.calls.first, "self", "no helper answers")
        XCTAssertFalse(exists(environment.serviceOffURL))
        XCTAssertFalse(exists(environment.binURL))
    }

    func testTheDataGoesToTheTrashOnTheWord() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        try FileManager.default.createDirectory(at: environment.logs, withIntermediateDirectories: true)

        let done = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: true))

        XCTAssertTrue(done.trashed)
        XCTAssertEqual(hands.trashed, [environment.data.path, environment.logs.path], "no cache folder, none trashed")
    }

    /// A Trash elsewhere is refused before anything is removed.
    func testATrashOnAnotherFileSystemRefusesBeforeAnything() throws {
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        hands.trashRefusal = .trashElsewhere(path: environment.data.path)
        systemd.actions = []

        XCTAssertEqual(
            HelperInstaller(system: makeSystem()).uninstall(dataToTrash: true),
            .failure(.trashElsewhere(path: environment.data.path)))
        XCTAssertEqual(systemd.actions, [])
        XCTAssertEqual(hands.calls, [])
        XCTAssertTrue(exists(environment.binURL))
    }

    /// One folder for the socket and the data (task 110, offer 4): removing
    /// the socket's folder would take the data, so neither command goes on.
    func testOneFolderForTheSocketAndTheDataIsRefusedBeforeAnything() throws {
        var system = makeSystem()
        system.environmentPlaces = HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": root.appendingPathComponent("one").path,
             "XDG_RUNTIME_DIR": root.appendingPathComponent("one").path],
            home: root, uid: 1000)

        XCTAssertEqual(HelperInstaller(system: system).install(), .failure(.unsuitable(.socketAmongData)))
        XCTAssertFalse(exists(root.appendingPathComponent("one")))
        XCTAssertEqual(systemd.actions, [])

        // An installation whose places say so is not removed either.
        _ = try installed(HelperInstaller(system: makeSystem()).install())
        let file = environment.placesFileURL
        let said = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: environment.socketFolder.path, with: environment.data.path)
        try Data(said.utf8).write(to: file)
        systemd.actions = []

        XCTAssertEqual(
            HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false),
            .failure(.unsuitable(.socketAmongData)))
        XCTAssertEqual(systemd.actions, [])
        XCTAssertEqual(hands.calls, [])
        XCTAssertTrue(exists(environment.binURL))
        XCTAssertTrue(exists(environment.data.appendingPathComponent(ServiceUnit.name)))
    }

    /// Data behind a link (task 110, review round 1): the unit, the removal
    /// and the agents' settings all name the physical path, which the
    /// service finds from `/proc/self/exe`.
    func testDataBehindALinkIsInstalledAndRemovedByItsPhysicalPath() throws {
        let real = root.appendingPathComponent("disk/share", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("share")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let physicalData = real.appendingPathComponent("saqlume").path

        let done = try installed(HelperInstaller(system: makeSystem()).install())

        XCTAssertEqual(done.places.data.path, physicalData)
        let unit = try String(contentsOf: real.appendingPathComponent("saqlume/\(ServiceUnit.name)"), encoding: .utf8)
        XCTAssertTrue(unit.contains("ExecStart=\"\(physicalData)/bin/saqlume-helper\""), unit)
        XCTAssertEqual(systemd.actions.first, "enable \(physicalData)/\(ServiceUnit.name)")

        probe.silent = true
        _ = try uninstalled(HelperInstaller(system: makeSystem()).uninstall(dataToTrash: false))
        XCTAssertEqual(hands.removedFrom?.data.path, physicalData)
        XCTAssertEqual(hands.removedFrom?.binURL.path, physicalData + "/bin")
    }

    // MARK: -

    private func exists(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0
    }

    private func uninstalled(
        _ result: Result<HelperInstaller.Uninstalled, HelperInstaller.UninstallFailure>,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> HelperInstaller.Uninstalled {
        switch result {
        case let .success(done): return done
        case let .failure(failure):
            XCTFail("not removed: \(failure)", file: file, line: line)
            throw failure
        }
    }

    private func unregistered(
        _ result: Result<HelperInstaller.Unregistered, HelperInstaller.UninstallFailure>,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> HelperInstaller.Unregistered {
        switch result {
        case let .success(done): return done
        case let .failure(failure):
            XCTFail("not unregistered: \(failure)", file: file, line: line)
            throw failure
        }
    }

    private var environment: HelperPlaces {
        HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": root.appendingPathComponent("share").path,
             "XDG_STATE_HOME": root.appendingPathComponent("state").path,
             "XDG_CACHE_HOME": root.appendingPathComponent("cache").path,
             "XDG_RUNTIME_DIR": root.appendingPathComponent("run").path],
            home: root, uid: 1000)
    }

    private func makeSystem() -> InstallerSystem {
        InstallerSystem(
            systemd: systemd, probe: probe, uid: 1000, running: source.path, runningSource: source.path,
            environmentPlaces: environment,
            executableOf: { [systemd] pid in systemd!.started[pid] },
            versionOf: { _ in "said 0.5.0" },
            patience: 2, pause: { _ in }, hands: hands)
    }

    private func installed(
        _ result: Result<HelperInstaller.Installed, HelperInstaller.Failure>,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> HelperInstaller.Installed {
        switch result {
        case let .success(installed): return installed
        case let .failure(failure):
            XCTFail("not installed: \(failure)", file: file, line: line)
            throw failure
        }
    }

    private func writeSource(_ text: String) throws {
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: source)
        try Data(text.utf8).write(to: source)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755, .modificationDate: Date(timeIntervalSince1970: 1_800_000_000)],
            ofItemAtPath: source.path)
    }

    private func modified(_ url: URL) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}

/// The user's service manager: what is enabled, running, from which file.
private final class FakeSystemd: SystemdUser, @unchecked Sendable {
    var present = true
    var answering = true
    var session = true
    var enabledPath: String?
    var active = "inactive"
    var mainPID: Int32 = 0
    var exitStatus: Int32 = 0
    var actions: [String] = []
    /// The file each pid was started from.
    var started: [Int32: FileStamp] = [:]
    /// Those files, held open as a running program holds its own: else ext4
    /// gives the number of one replaced to the very next file.
    private var held: [FileHandle] = []
    var nextPID: Int32 = 1000
    /// A start that fails with this code.
    var failsOnStart: Int32?
    /// A call that is refused.
    var refuse: String?
    /// A service systemd still lists as failed after it is stopped.
    var failedAfterStop = false

    var isPresent: Bool { present }
    func answers() -> Bool { answering }
    func isActive(_ unit: String) -> Bool { unit == "graphical-session.target" && session }

    func show(_ unit: String) throws -> ServiceShow {
        try act("show")
        actions.removeLast()
        var shown = ServiceShow()
        if enabledPath == nil, failedAfterStop {
            shown.loadState = "loaded"
            shown.activeState = "failed"
            return shown
        }
        guard let enabledPath else { return shown }
        shown.loadState = "loaded"
        shown.unitFileState = "linked"
        shown.activeState = active
        shown.mainPID = mainPID
        shown.execMainStatus = exitStatus
        shown.program = program(of: enabledPath)
        return shown
    }

    func daemonReload() throws { try act("daemon-reload") }

    func enable(path: String) throws {
        try act("enable \(path)")
        enabledPath = path
    }

    func stop(_ unit: String) throws {
        // A unit the manager let go of cannot be stopped (task 114).
        if enabledPath == nil {
            throw SystemctlFailure(arguments: ["stop", unit], code: 5, said: "Unit \(unit) not loaded.")
        }
        try act("stop")
        active = "inactive"
        mainPID = 0
    }

    func disable(_ unit: String) throws {
        try act("disable")
        enabledPath = nil
    }

    func restart(_ unit: String) throws {
        try act("restart")
        guard let enabledPath, let program = program(of: enabledPath) else { return }
        // The unit's condition, as systemd keeps it: the start is skipped.
        if let off = condition(of: enabledPath), FileManager.default.fileExists(atPath: off) {
            active = "inactive"
            mainPID = 0
            return
        }
        if let code = failsOnStart {
            active = "failed"
            exitStatus = code
            mainPID = 0
            return
        }
        nextPID += 1
        mainPID = nextPID
        active = "active"
        started[mainPID] = FileStamp(path: program)
        if let file = FileHandle(forReadingAtPath: program) { held.append(file) }
    }

    func resetFailed(_ unit: String) throws {
        try act("reset-failed")
        failedAfterStop = false
    }

    private func act(_ action: String) throws {
        if let refuse, action.hasPrefix(refuse) {
            throw SystemctlFailure(arguments: [refuse], code: 1, said: "refused")
        }
        actions.append(action)
    }

    /// The file whose presence the unit's condition refuses.
    private func condition(of unit: String) -> String? {
        guard let text = try? String(contentsOfFile: unit, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("ConditionPathExists=!") })
        else { return nil }
        return String(line.dropFirst("ConditionPathExists=!".count)).replacingOccurrences(of: "%%", with: "%")
    }

    /// The program the unit file's `ExecStart` names.
    private func program(of unit: String) -> String? {
        guard let text = try? String(contentsOfFile: unit, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("ExecStart=") })
        else { return nil }
        return String(line.dropFirst("ExecStart=\"".count).dropLast())
    }
}

/// The socket: the service's own process answers, or a stranger, or nobody.
private final class FakeProbe: HelperProbing, @unchecked Sendable {
    let systemd: FakeSystemd
    var foreign: Int32?
    var silent = false

    init(systemd: FakeSystemd) { self.systemd = systemd }

    func ask(socket: URL) -> HelperAnswer? {
        if let foreign { return HelperAnswer(pid: foreign, version: "0.4.0") }
        guard !silent, systemd.mainPID > 0 else { return nil }
        return HelperAnswer(pid: systemd.mainPID, version: "0.5.0")
    }
}

/// What uninstalling does beyond the service manager, recorded.
private final class FakeHands: UninstallHands, @unchecked Sendable {
    var calls: [String] = []
    var left = IntegrationsLeft()
    var refusal: (any Error)?
    var claudeStates: [MCPServerState] = [.missing]
    var trashRefusal: HelperInstaller.UninstallFailure?
    var trashed: [String] = []

    func askHelperToRemove(socket _: URL) throws -> IntegrationsLeft {
        calls.append("helper")
        return left
    }

    var removedFrom: HelperPlaces?

    func removeWithoutHelper(places: HelperPlaces) throws -> IntegrationsLeft {
        calls.append("self")
        removedFrom = places
        if let refusal { throw refusal }
        return left
    }

    /// The folders of settings of their own, and what each says of the server.
    var folders: [(url: URL, states: [MCPServerState])] = []

    func claudeFolders(places _: HelperPlaces) -> [URL] { folders.map(\.url) }

    func claudeServerState(serverURL _: URL, folder: URL?) -> MCPServerState {
        if let folder, let index = folders.firstIndex(where: { $0.url == folder }) {
            return folders[index].states.count > 1
                ? folders[index].states.removeFirst() : folders[index].states[0]
        }
        calls.append("claude-state")
        return claudeStates.count > 1 ? claudeStates.removeFirst() : claudeStates[0]
    }

    func removeClaudeServer(folder: URL?) -> ClaudeServerRemoval {
        calls.append("claude-remove" + (folder.map { " \($0.lastPathComponent)" } ?? ""))
        return .ran(code: 0)
    }

    func checkTrash(_: [URL]) throws {
        if let trashRefusal { throw trashRefusal }
    }

    func trash(_ url: URL) throws {
        trashed.append(url.path)
        try FileManager.default.removeItem(at: url)
    }
}
