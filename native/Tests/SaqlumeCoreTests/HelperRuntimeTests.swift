import Foundation
import XCTest
@testable import SaqlumeCore

final class HelperRuntimeTests: XCTestCase {
    func testEveryStageHasItsPlaceInEveryPhaseOrder() {
        // The compiler checks none of this: the orders are plain array literals, and
        // a stage missing from one of them starts and then never stops, flushes or
        // shuts down — silent loss at exit.
        let stages = Set(HelperRuntimeStage.allCases)
        for order in [
            HelperRuntimeStage.startOrder,
            HelperRuntimeStage.stopAcceptingOrder,
            HelperRuntimeStage.flushOrder,
            HelperRuntimeStage.shutdownOrder,
        ] {
            XCTAssertEqual(Set(order), stages)
            XCTAssertEqual(order.count, stages.count, "a stage is listed twice")
        }
    }

    func testStableHookInstallPrewarmsFinalInodeBeforeEditingVendorConfiguration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = root.appendingPathComponent("saqlume-hook")
        FileManager.default.createFile(atPath: bridge.path, contents: Data("bridge".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bridge.path)
        let events = LockedHookEvents()
        let editor = RecordingHookEditor(events: events)
        let manager = StableHookManager(
            bridgeURL: bridge,
            editor: editor,
            prewarm: { url in
                events.append("prewarm:\(url.path)")
                return 0
            }
        )

        try manager.install(vendor: .codex)

        XCTAssertEqual(events.values, [
            "prewarm:\(bridge.path)",
            "install:codex:\(bridge.path)",
        ])
    }

    func testSilentPrewarmGivesUpOnAChildThatNeverExits() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pw-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("sleeper")
        try Data("#!/bin/sh\nsleep 600\n".utf8).write(to: script)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: script.path
        )

        let started = Date()
        XCTAssertThrowsError(try StableHookManager.runSilentPrewarm(script, timeout: 0.5)) {
            XCTAssertEqual($0 as? StableHookError, .prewarmFailed)
        }

        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testStableHookInstallRejectsInodeReplacementDuringPrewarm() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = root.appendingPathComponent("saqlume-hook")
        FileManager.default.createFile(atPath: bridge.path, contents: Data("first".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bridge.path)
        let editor = RecordingHookEditor(events: LockedHookEvents())
        let manager = StableHookManager(
            bridgeURL: bridge,
            editor: editor,
            prewarm: { url in
                // Renamed over, as an update lays it: a file removed first
                // would give its number to the next one on ext4.
                let second = root.appendingPathComponent("second")
                FileManager.default.createFile(atPath: second.path, contents: Data("second".utf8))
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: second.path)
                guard Libc.rename(second.path, url.path) == 0 else { throw StableHookError.copyFailed }
                return 0
            }
        )

        XCTAssertThrowsError(try manager.install(vendor: .claude)) {
            XCTAssertEqual($0 as? StableHookError, .identityChanged)
        }
    }

    func testStopRegistryKeepsTheLiveSessionWhenAnIdentifierIsReused() {
        let registry = LiveStopSessionRegistry()
        let exited = TrackedAgentSession(
            id: "session-reused",
            vendor: .claude,
            rootIdentity: ProcessIdentity(pid: 70, startTime: 1_000, uid: 501),
            state: .working,
            stateSource: .process,
            cwdBasename: "project",
            lastSeenAt: Date(timeIntervalSince1970: 100)
        )
        let resumed = TrackedAgentSession(
            id: "session-reused",
            vendor: .claude,
            rootIdentity: ProcessIdentity(pid: 71, startTime: 2_000, uid: 501),
            state: .working,
            stateSource: .process,
            cwdBasename: "project",
            lastSeenAt: Date(timeIntervalSince1970: 200)
        )

        registry.replace(with: [exited, resumed])
        let staleFirst = registry.session(id: "session-reused")
        registry.replace(with: [resumed, exited])
        let liveFirst = registry.session(id: "session-reused")

        XCTAssertEqual(staleFirst?.rootIdentity, resumed.rootIdentity)
        XCTAssertEqual(liveFirst?.rootIdentity, resumed.rootIdentity)
    }

    func testStopRegistryHandsOutItsSessions() {
        let registry = LiveStopSessionRegistry()
        func session(_ id: String, pid: Int32) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id,
                vendor: .claude,
                rootIdentity: ProcessIdentity(pid: pid, startTime: 1_000, uid: 502),
                state: .working,
                stateSource: .process,
                cwdBasename: "project",
                lastSeenAt: Date(timeIntervalSince1970: 100)
            )
        }
        registry.replace(with: [session("a", pid: 100), session("b", pid: 200)])

        XCTAssertEqual(registry.sessions().map(\.id).sorted(), ["a", "b"])
    }

    func testStopSnapshotSkipsAProcessReapedBetweenScanAndGroupLookup() throws {
        let uid = getuid()
        let helper = process(pid: 42, start: 1, uid: uid, parent: 1, basename: "SaqlumeHelper")
        let agent = process(pid: 50, start: 2, uid: uid, parent: 42, basename: "codex")
        let reaped = process(pid: 61, start: 4, uid: uid, parent: 1, basename: "short-lived")
        let adapter = LiveStopProcessProvider(
            provider: FixedProcessProvider(processes: [helper, agent, reaped]),
            sessions: LiveStopSessionRegistry(),
            helperPID: 42,
            processGroup: { pid in
                pid == 61
                    ? StopProcessGroupResult(groupID: -1, errorCode: ESRCH)
                    : StopProcessGroupResult(groupID: 400, errorCode: 0)
            }
        )

        let snapshot = try adapter.stopSnapshot()

        XCTAssertEqual(snapshot.processes.map(\.process.identity.pid), [42, 50])
    }

    /// On Linux the user's `systemd` adopts orphans (task 428): the stop
    /// snapshot names it among its adopters though the table does not hold
    /// it (its `exe` is closed), and protects it as launchd where it does;
    /// another user's `systemd` is no adopter of ours, and on the Mac neither
    /// is.
    func testStopSnapshotNamesTheUsersManagerAnAdopterOnLinux() throws {
        let uid = getuid()
        let greeterChild = process(pid: 3039, start: 3, uid: uid, parent: 1680, basename: "sleep")
        let orphan = process(pid: 3038, start: 3, uid: uid, parent: 1051, basename: "sleep")
        let manager = process(pid: 1051, start: 1, uid: uid, parent: 1, basename: "systemd")
        let lookup: ProcessAdopters.Lookup = { pid in
            switch pid {
            case 1051: ("systemd", uid)
            case 1680: ("systemd", uid + 1)
            default: nil
            }
        }
        func snapshot(_ table: [ProcessSnapshot], linux: Bool) throws -> StopControlSnapshot {
            try LiveStopProcessProvider(
                provider: FixedProcessProvider(processes: table),
                sessions: LiveStopSessionRegistry(),
                helperPID: 42,
                processGroup: { _ in StopProcessGroupResult(groupID: 400, errorCode: 0) },
                userManagersAdopt: linux,
                adopterLookup: lookup
            ).stopSnapshot()
        }

        XCTAssertEqual(try snapshot([orphan, greeterChild], linux: true).adopters, [1, 1051])
        XCTAssertEqual(try snapshot([orphan, greeterChild], linux: false).adopters, [1])
        let held = try snapshot([manager, orphan], linux: true)
        XCTAssertEqual(held.processes.first { $0.process.identity.pid == 1051 }?.role, .launchd)
    }

    /// The check of a question asks the kernel about each pid, as shipped: the
    /// test's own process runs, its pid with another start time is another
    /// process, and a pid nobody holds is not running at all.
    func testLiveIdentitiesAskTheKernelAboutEachPid() throws {
        let adapter = LiveStopProcessProvider(
            provider: FixedProcessProvider(processes: []),
            sessions: LiveStopSessionRegistry()
        )
        let me = try XCTUnwrap(SystemServices.libprocSystem().processMetadata(pid: getpid())).identity
        let reused = ProcessIdentity(pid: me.pid, startTime: me.startTime + 1, uid: me.uid)
        // A pid nobody holds, looked for: a fixed one is taken once the pids
        // go round, as 99998 was by a zombie during task 159's check.
        let free = try XCTUnwrap(
            (2...99_998).reversed().first { pid in
                kill(pid_t(pid), 0) != 0 && errno == ESRCH
            },
            "no pid is free on this machine"
        )
        let nobody = ProcessIdentity(pid: pid_t(free), startTime: 1, uid: me.uid)

        XCTAssertEqual(try adapter.liveIdentities(among: [me, reused, nobody]), [me])
    }

    func testStopSnapshotStillFailsWhenAGroupLookupIsDeniedRatherThanGone() {
        let uid = getuid()
        let helper = process(pid: 42, start: 1, uid: uid, parent: 1, basename: "SaqlumeHelper")
        let adapter = LiveStopProcessProvider(
            provider: FixedProcessProvider(processes: [helper]),
            sessions: LiveStopSessionRegistry(),
            helperPID: 42,
            processGroup: { _ in StopProcessGroupResult(groupID: -1, errorCode: EPERM) }
        )

        XCTAssertThrowsError(try adapter.stopSnapshot())
    }

    /// Somebody takes the bridge away while the new one warms: nothing is
    /// put in its place, and the hooks were never touched (task 481).
    func testBridgeVanishingDuringInstallLeavesTheHooksAsTheyStand() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("hk-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sourceURL = root.appendingPathComponent("source-hook")
        let bridgeURL = root.appendingPathComponent("saqlume-hook")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("new-bridge".utf8))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: sourceURL.path
        )
        FileManager.default.createFile(atPath: bridgeURL.path, contents: Data("old-bridge".utf8))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: bridgeURL.path
        )
        let events = LockedHookEvents()
        let editor = RecordingHookEditor(
            events: events,
            installed: [.codex]
        )
        let manager = StableHookManager(
            sourceURL: sourceURL,
            destinationURL: bridgeURL,
            editor: editor,
            prewarm: { _ in
                try FileManager.default.removeItem(at: bridgeURL)
                return 0
            }
        )

        XCTAssertThrowsError(try manager.install(vendor: .claude)) {
            XCTAssertEqual($0 as? StableHookError, .identityChanged)
        }

        XCTAssertEqual(events.values, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["source-hook"])
    }

    func testLiveStopAdapterSuppliesExactGroupMembershipAndProtectedRoleEvidence() throws {
        let uid = getuid()
        let helper = process(pid: 42, start: 1, uid: uid, parent: 1, basename: "SaqlumeHelper")
        let agent = process(pid: 50, start: 2, uid: uid, parent: 42, basename: "codex")
        let terminal = process(pid: 60, start: 3, uid: uid, parent: 1, basename: "Terminal")
        let sessions = LiveStopSessionRegistry()
        sessions.replace(with: [TrackedAgentSession(
            id: "session-1",
            vendor: .codex,
            rootIdentity: agent.identity,
            state: .working,
            stateSource: .process,
            cwdBasename: "project",
            lastSeenAt: Date()
        )])
        let adapter = LiveStopProcessProvider(
            provider: FixedProcessProvider(processes: [helper, agent, terminal]),
            sessions: sessions,
            helperPID: 42,
            processGroup: { pid in
                StopProcessGroupResult(groupID: pid == 60 ? 600 : 400, errorCode: 0)
            }
        )

        let snapshot = try adapter.stopSnapshot()

        XCTAssertEqual(snapshot.processes.count, 3)
        XCTAssertEqual(snapshot.processes.map(\.processGroupID), [400, 400, 600])
        XCTAssertEqual(snapshot.processes.map(\.role), [.saqlumeHelper, .agentSession, .externalTerminal])
        XCTAssertEqual(snapshot.protectedIdentities, [helper.identity, terminal.identity])
    }

    /// Codex's shared server hangs under the window that started it and runs
    /// the threads of every window. Stopping that window must not take the
    /// server with it, and with it the work of all the others.
    func testStoppingAWindowLeavesTheSharedServerUnderIt() throws {
        let uid = getuid()
        let window = process(pid: 50, start: 2, uid: uid, parent: 1, basename: "codex")
        let server = process(pid: 51, start: 3, uid: uid, parent: 50, basename: "codex")
        let command = process(pid: 52, start: 4, uid: uid, parent: 51, basename: "python3")
        let own = process(pid: 53, start: 5, uid: uid, parent: 50, basename: "rg")
        let sessions = LiveStopSessionRegistry()
        sessions.replace(
            with: [TrackedAgentSession(
                id: "session-1",
                vendor: .codex,
                rootIdentity: window.identity,
                state: .working,
                stateSource: .process,
                cwdBasename: "development",
                lastSeenAt: Date()
            )],
            shape: ProcessTreeShape(detached: [server.identity])
        )
        let adapter = LiveStopProcessProvider(
            provider: FixedProcessProvider(processes: [window, server, command, own]),
            sessions: sessions,
            helperPID: 42,
            processGroup: { pid in StopProcessGroupResult(groupID: pid == 50 ? 500 : pid, errorCode: 0) }
        )

        let snapshot = try adapter.stopSnapshot()
        let plan = try XCTUnwrap(
            StopValidator(effectiveUID: uid).prepare(root: window.identity, snapshot: snapshot).plan
        )

        XCTAssertEqual(snapshot.processes.first(where: { $0.process.identity == server.identity })?.role, .vendorServer)
        XCTAssertEqual(Set(plan.targets.map(\.identity)), [window.identity, own.identity])
        XCTAssertEqual(plan.exclusions, [StopExclusion(identity: server.identity, reason: .explicitlyProtected)])
    }

    func testStartsComponentsInDependencyOrderAndIsolatesTelegramFailure() async throws {
        let events = RuntimeEventRecorder()
        let runtime = HelperRuntime(components: makeComponents(
            recorder: events,
            failingStart: .telegram
        ))

        try await runtime.start()

        let recorded = await events.values()
        XCTAssertEqual(recorded, [
            "paths.start",
            "persistence.start",
            "sessions.start",
            "sleep.start",
            "ipc.start",
            "sampling.start",
            "telegram.start",
        ])
        let status = await runtime.status()
        XCTAssertTrue(status.isRunning)
        XCTAssertEqual(status.telegramFailure, "telegram_unavailable")

        await runtime.shutdown()
    }

    func testIPCStartupFailureIsFatalAndReleasesStartedSleepOwnership() async {
        let events = RuntimeEventRecorder()
        let runtime = HelperRuntime(components: makeComponents(
            recorder: events,
            failingStart: .ipc
        ))

        do {
            try await runtime.start()
            XCTFail("Expected IPC startup to fail")
        } catch {
            XCTAssertEqual(error as? RuntimeFixtureError, .ipcUnavailable)
        }

        let recorded = await events.values()
        XCTAssertEqual(Array(recorded.prefix(5)), [
            "paths.start",
            "persistence.start",
            "sessions.start",
            "sleep.start",
            "ipc.start",
        ])
        XCTAssertEqual(recorded.last, "sleep.shutdown")
        let status = await runtime.status()
        XCTAssertFalse(status.isRunning)
    }

    func testShutdownStopsNewInputThenFlushesAcceptedWorkAndReleasesSleepLast() async throws {
        let events = RuntimeEventRecorder()
        let runtime = HelperRuntime(components: makeComponents(recorder: events))
        try await runtime.start()
        await events.reset()

        await runtime.shutdown()

        let recorded = await events.values()
        let firstFlush = try XCTUnwrap(recorded.firstIndex { $0.hasSuffix(".flush") })
        let lastInputStop = try XCTUnwrap(recorded.lastIndex { $0.hasSuffix(".stopAccepting") })
        XCTAssertLessThan(lastInputStop, firstFlush)
        XCTAssertEqual(recorded.last, "sleep.shutdown")
        XCTAssertEqual(recorded.filter { $0 == "sleep.shutdown" }.count, 1)

        await runtime.shutdown()
        let afterRepeatedShutdown = await events.values()
        XCTAssertEqual(afterRepeatedShutdown, recorded, "Shutdown must be idempotent")
    }

    func testShutdownPublicContractIsNonthrowingAndReportsTerminalDrainFailure() async throws {
        let events = RuntimeEventRecorder()
        let runtime = HelperRuntime(components: makeComponents(
            recorder: events,
            failingFlush: .sampling
        ))
        try await runtime.start()

        let shutdown: @Sendable () async -> Void = runtime.shutdown
        await shutdown()

        let status = await runtime.status()
        XCTAssertFalse(status.isRunning)
        XCTAssertEqual(status.shutdownFailure, "drain_failed")
        let recorded = await events.values()
        XCTAssertFalse(recorded.contains("persistence.shutdown"))
        XCTAssertFalse(recorded.contains("sleep.shutdown"))
    }

    func testShutdownDrainsExternalIPCBeforeFinalRulesAndTelegramFlush() async throws {
        let events = RuntimeEventRecorder()
        let ipcGate = RuntimeShutdownGate()
        func component(_ stage: HelperRuntimeStage) -> HelperRuntimeComponent {
            HelperRuntimeComponent(
                start: {},
                stopAccepting: {
                    await events.append("\(stage.rawValue).stop")
                    if stage == .ipc {
                        await ipcGate.enterAndWait()
                        await events.append("ipc.drained")
                    }
                },
                flush: {
                    await events.append("\(stage.rawValue).flush")
                },
                shutdown: {
                    await events.append("\(stage.rawValue).shutdown")
                }
            )
        }
        let runtime = HelperRuntime(components: HelperRuntimeComponents(
            Dictionary(
                uniqueKeysWithValues: HelperRuntimeStage.allCases.map { ($0, component($0)) }
            )
        ))
        try await runtime.start()

        let shutdown = Task { await runtime.shutdown() }
        await ipcGate.waitUntilEntered()
        let whileIPCDraining = await events.values()
        XCTAssertFalse(whileIPCDraining.contains("sampling.stop"))
        XCTAssertFalse(whileIPCDraining.contains("sampling.flush"))
        await ipcGate.release()
        await shutdown.value

        let recorded = await events.values()
        let ipcDrained = try XCTUnwrap(recorded.firstIndex(of: "ipc.drained"))
        let finalRules = try XCTUnwrap(recorded.firstIndex(of: "sampling.flush"))
        let telegramFlush = try XCTUnwrap(recorded.firstIndex(of: "telegram.flush"))
        let persistenceFlush = try XCTUnwrap(recorded.firstIndex(of: "persistence.flush"))
        XCTAssertLessThan(ipcDrained, finalRules)
        XCTAssertLessThan(finalRules, telegramFlush)
        XCTAssertLessThan(telegramFlush, persistenceFlush)
        XCTAssertEqual(recorded.last, "sleep.shutdown")
    }

    private func makeComponents(
        recorder: RuntimeEventRecorder,
        failingStart: HelperRuntimeStage? = nil,
        failingFlush: HelperRuntimeStage? = nil
    ) -> HelperRuntimeComponents {
        func component(_ stage: HelperRuntimeStage) -> HelperRuntimeComponent {
            HelperRuntimeComponent(
                start: {
                    await recorder.append("\(stage.rawValue).start")
                    guard failingStart != stage else {
                        if stage == .telegram {
                            throw RuntimeFixtureError.telegramUnavailable
                        }
                        throw RuntimeFixtureError.ipcUnavailable
                    }
                },
                stopAccepting: {
                    await recorder.append("\(stage.rawValue).stopAccepting")
                },
                flush: {
                    await recorder.append("\(stage.rawValue).flush")
                    if failingFlush == stage {
                        throw RuntimeFixtureError.drainFailed
                    }
                },
                shutdown: {
                    await recorder.append("\(stage.rawValue).shutdown")
                }
            )
        }

        return HelperRuntimeComponents(
            Dictionary(
                uniqueKeysWithValues: HelperRuntimeStage.allCases.map { ($0, component($0)) }
            )
        )
    }

    private func process(
        pid: Int32,
        start: UInt64,
        uid: uid_t,
        parent: Int32,
        basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: start, uid: uid),
            parentPID: parent,
            resolvedExecutablePath: nil,
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1,
            basename: basename
        )
    }
}

private final class LockedHookEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ value: String) { lock.withLock { storage.append(value) } }
    var values: [String] { lock.withLock { storage } }
}

private struct RecordingHookEditor: HookConfigurationEditing {
    let events: LockedHookEvents
    var installed: Set<AgentVendor> = []

    func installedVendors(bridgeURL: URL) throws -> Set<AgentVendor> { installed }

    func install(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnInstall) throws {
        events.append("install:\(vendor.rawValue):\(bridgeURL.path)")
    }

    func repair(vendor: AgentVendor, bridgeURL: URL) throws {
        events.append("repair:\(vendor.rawValue):\(bridgeURL.path)")
    }

    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnRemove) throws {
        events.append("remove:\(vendor.rawValue):\(bridgeURL.path)")
    }
}

private struct FixedProcessProvider: ProcessProviding {
    let processes: [ProcessSnapshot]
    func snapshot() throws -> [ProcessSnapshot] { processes }
}

private enum RuntimeFixtureError: String, Error, LocalizedError {
    case ipcUnavailable = "ipc_unavailable"
    case telegramUnavailable = "telegram_unavailable"
    case drainFailed = "drain_failed"

    var errorDescription: String? { rawValue }
}

private actor RuntimeEventRecorder {
    private var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }

    func values() -> [String] {
        events
    }

    func reset() {
        events.removeAll(keepingCapacity: true)
    }
}

private actor RuntimeShutdownGate {
    private var entered = false
    private var released = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        let waiters = entryWaiters
        entryWaiters.removeAll()
        waiters.forEach { $0.resume() }
        guard !released else { return }
        await withCheckedContinuation { releaseWaiters.append($0) }
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        released = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}
