#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

final class InitialHookInstallationTests: XCTestCase {
    /// Codex comes out of a first launch standing but unshown, and that is not
    /// a fault of the setup: Saqlume writes the handler, and the review that
    /// lets Codex run it belongs to Codex's own screen. Every state below is
    /// what a new owner's machine is actually in the moment the helper is done.
    func testFirstLaunchCreatesBothAgentConfigurationsAndPublishesTheBridge() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture)

        try await assertStates(daemon, [.needsRepair, .ready, .ready])
        let editor = HookConfigurationEditor(homeDirectory: home(fixture))
        let bridge = data(fixture).appendingPathComponent("bin/saqlume-hook")
        XCTAssertEqual(
            editor.inspect(vendor: .codex, bridgeURL: bridge).reasons,
            [.hooksNotTrusted],
            "the handler is written and Codex has not been asked to trust it"
        )
        for path in [
            "home/.codex/hooks.json",
            "home/.claude/settings.json",
            "home/.gemini/config/hooks.json",
        ] {
            let text = try String(contentsOf: fixture.root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(text.contains("SAQLUME_HOOK_OWNER=saqlume-v1"))
            XCTAssertTrue(text.contains("data/bin/saqlume-hook"))
        }
        XCTAssertEqual(
            try Data(contentsOf: fixture.root.appendingPathComponent("data/bin/saqlume-hook")),
            Data("embedded-hook".utf8)
        )
    }

    func testAnEmptyInstallationDirectoryIsAlsoNew() async throws {
        let fixture = try fixture()
        try FileManager.default.createDirectory(at: data(fixture), withIntermediateDirectories: true)

        let daemon = try await start(fixture)

        try await assertStates(daemon, [.needsRepair, .ready, .ready])
    }

    #if os(macOS)
    /// macOS only: installations older than the mark exist there. On Linux
    /// none does, and the installation lays its own files in the data before
    /// the first start, so only the mark tells (task 110,
    /// `RoleLinksTests.testANewInstallationIsOneWithoutTheMark`).
    func testExistingInstallationArtifactsDoNotEnableHooksOnUpgrade() async throws {
        // A database, settings or old logs alone are all evidence of an existing
        // installation, including one whose database was quarantined or removed.
        for artifact in ["settings.json", "saqlume.sqlite3", "logs", "saqlume.sqlite3.quarantine"] {
            let fixture = try fixture()
            try FileManager.default.createDirectory(at: data(fixture), withIntermediateDirectories: true)
            let contents = artifact == "settings.json" ? Data("{}".utf8) : Data()
            if artifact == "logs" {
                try FileManager.default.createDirectory(at: data(fixture).appendingPathComponent(artifact), withIntermediateDirectories: true)
            } else {
                try contents.write(to: data(fixture).appendingPathComponent(artifact))
            }
            let daemon = try await makeDaemon(fixture)
            try await daemon.startPaths()
            addTeardownBlock { await daemon.shutdownPaths() }

            try await assertStates(daemon, [.absent, .absent, .absent])
            XCTAssertFalse(FileManager.default.fileExists(atPath: home(fixture).path), artifact)
        }
    }

    #endif

    func testRemovedHooksStayRemovedWhenTheHelperStartsAgain() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture)
        try await assertStates(daemon, [.needsRepair, .ready, .ready])
        _ = try await daemon.handle(.removeHook(.codex))
        _ = try await daemon.handle(.removeHook(.claude))
        _ = try await daemon.handle(.removeHook(.agy))
        let codex = fixture.root.appendingPathComponent("home/.codex/hooks.json")
        let claude = fixture.root.appendingPathComponent("home/.claude/settings.json")
        let agy = fixture.root.appendingPathComponent("home/.gemini/config/hooks.json")
        let before = try [Data(contentsOf: codex), Data(contentsOf: claude), Data(contentsOf: agy)]
        // Paths alone are enough to exercise a new helper's initial setup; the
        // first helper still owns its store and socket until test teardown.
        let restarted = try await makeDaemon(fixture)
        try await restarted.startPaths()
        addTeardownBlock { await restarted.shutdownPaths() }

        try await assertStates(restarted, [.absent, .absent, .absent])
        XCTAssertEqual(
            try [Data(contentsOf: codex), Data(contentsOf: claude), Data(contentsOf: agy)],
            before
        )
    }

    /// A new build ships a new bridge, and the published one is then the old
    /// build's. The owner asked on 2026-10-08 that the app mend this itself:
    /// until someone pressed «Repair», every rebuild and every update left the
    /// agents talking through a bridge the helper no longer shipped.
    func testAHelperOfANewerBuildRepublishesTheBridgeItFindsStale() async throws {
        let fixture = try fixture()
        _ = try await start(fixture)
        let restarted = try await newerBuild(over: fixture)

        try await assertStates(restarted, [.needsRepair, .ready, .ready])
        let editor = HookConfigurationEditor(homeDirectory: home(fixture))
        let bridge = data(fixture).appendingPathComponent("bin/saqlume-hook")
        XCTAssertEqual(
            editor.inspect(vendor: .codex, bridgeURL: bridge).reasons,
            [.hooksNotTrusted],
            "showing the hook to Codex is still the owner's, and the only thing left"
        )
        XCTAssertEqual(try Data(contentsOf: bridge), Data("newer-hook".utf8))
    }

    /// Mending the bridge is not installing: an agent whose hook the owner
    /// removed gets nothing back, and with no hook standing there is no bridge
    /// to mend.
    func testANewerBuildLeavesRemovedHooksAndTheirBridgeAlone() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture)
        for vendor in AgentVendor.installationOrder {
            _ = try await daemon.handle(.removeHook(vendor))
        }
        let restarted = try await newerBuild(over: fixture)

        try await assertStates(restarted, [.absent, .absent, .absent])
        XCTAssertEqual(
            try Data(contentsOf: data(fixture).appendingPathComponent("bin/saqlume-hook")),
            Data("embedded-hook".utf8)
        )
    }

    /// Mending the bridge is not the owner's press either: every update
    /// mends it, and a status line he put back by hand — or Claude Code's
    /// `/statusline` wrote anew — stays his, byte for byte. The row asks for
    /// the one press that wraps it again.
    func testANewerBuildLeavesAStatusLineTheOwnerUnwrapped() async throws {
        let fixture = try fixture()
        _ = try await start(fixture)
        let settings = home(fixture).appendingPathComponent(".claude/settings.json")
        try setStatusLine(["type": "command", "command": "~/.claude/statusline.sh", "padding": 0], in: settings)
        let before = try statusLine(in: settings)

        let restarted = try await newerBuild(over: fixture)

        try await assertStates(restarted, [.needsRepair, .needsRepair, .ready])
        XCTAssertEqual(
            try Data(contentsOf: data(fixture).appendingPathComponent("bin/saqlume-hook")),
            Data("newer-hook".utf8),
            "the bridge was mended"
        )
        XCTAssertEqual(try statusLine(in: settings), before)
        let claude = try await reasons(restarted, .claude)
        XCTAssertEqual(claude, [.statusLineMissing])
    }

    /// The line the owner's press wrapped stays wrapped across the mend,
    /// with his line inside it as it was.
    func testANewerBuildKeepsTheStatusLineThePressWrapped() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture)
        let settings = home(fixture).appendingPathComponent(".claude/settings.json")
        try setStatusLine(["type": "command", "command": "~/.claude/statusline.sh", "padding": 0], in: settings)
        _ = try await daemon.handle(.installHook(.claude))
        let wrapped = try statusLine(in: settings)
        let bridge = data(fixture).appendingPathComponent("bin/saqlume-hook")
        let line = try XCTUnwrap(JSONSerialization.jsonObject(with: wrapped) as? [String: Any])
        XCTAssertEqual(
            line["command"] as? String,
            HookConfigurationEditor.statusLineCommand(bridgeURL: bridge, then: "~/.claude/statusline.sh"),
            "the press wraps it"
        )

        let restarted = try await newerBuild(over: fixture)

        try await assertStates(restarted, [.needsRepair, .ready, .ready])
        XCTAssertEqual(try Data(contentsOf: bridge), Data("newer-hook".utf8), "the bridge was mended")
        XCTAssertEqual(try statusLine(in: settings), wrapped)
    }

    func testACopyNotAllowedToSetUpHooksDoesNotRepublishTheBridge() async throws {
        let fixture = try fixture()
        _ = try await start(fixture)
        let restarted = try await newerBuild(over: fixture, enabled: false)

        let states = try await states(restarted)
        XCTAssertEqual(states[1], .needsRepair)
        XCTAssertEqual(
            try Data(contentsOf: data(fixture).appendingPathComponent("bin/saqlume-hook")),
            Data("embedded-hook".utf8)
        )
    }

    /// The bundle is rebuilt or updated under a helper that goes on running,
    /// and nothing restarts it for a while: the helper sees the new file on
    /// its own cycle and publishes it, and whoever asks about the hooks
    /// meanwhile is answered after that.
    func testARunningHelperRepublishesTheBridgeWhenItsBundleChanges() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture)
        try rebuildBridge(of: fixture)

        await daemon.noticeBridgeSource()

        try await assertStates(daemon, [.needsRepair, .ready, .ready])
        let bridge = data(fixture).appendingPathComponent("bin/saqlume-hook")
        XCTAssertEqual(try Data(contentsOf: bridge), Data("rebuilt-hook".utf8))
        XCTAssertEqual(
            HookConfigurationEditor(homeDirectory: home(fixture)).inspect(vendor: .codex, bridgeURL: bridge).reasons,
            [.hooksNotTrusted]
        )
    }

    func testARunningCopyNotAllowedToSetUpHooksLeavesAChangedBridgeAlone() async throws {
        let fixture = try fixture()
        _ = try await start(fixture)
        let copy = try await makeDaemon(fixture, enabled: false)
        try await copy.startPaths()
        addTeardownBlock { await copy.shutdownPaths() }
        try rebuildBridge(of: fixture)

        await copy.noticeBridgeSource()

        let states = try await states(copy)
        XCTAssertEqual(states[1], .needsRepair)
        XCTAssertEqual(
            try Data(contentsOf: data(fixture).appendingPathComponent("bin/saqlume-hook")),
            Data("embedded-hook".utf8)
        )
    }

    /// The MCP server travels with the bridge: published by the first launch,
    /// again by the helper of a newer build, and again by a running helper
    /// whose bundle changed under it.
    func testTheMCPServerIsPublishedWheneverTheBridgeIsMended() async throws {
        let fixture = try fixture()
        try shipMCP("embedded-mcp", in: fixture)
        let daemon = try await start(fixture)
        _ = try await states(daemon)
        let published = data(fixture).appendingPathComponent("bin/saqlume-mcp")
        XCTAssertEqual(try Data(contentsOf: published), Data("embedded-mcp".utf8))

        try shipMCP("rebuilt-mcp", in: fixture)
        try rebuildBridge(of: fixture)
        await daemon.noticeBridgeSource()
        _ = try await states(daemon)
        XCTAssertEqual(try Data(contentsOf: published), Data("rebuilt-mcp".utf8))

        let restarted = try await newerBuild(over: fixture, mcp: "newer-mcp")
        _ = try await states(restarted)
        XCTAssertEqual(try Data(contentsOf: published), Data("newer-mcp".utf8))
    }

    func testOneMalformedConfigurationDoesNotBlockTheOtherAgentOrGetOverwritten() async throws {
        let fixture = try fixture()
        let codex = fixture.root.appendingPathComponent("home/.codex/hooks.json")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        let malformed = Data("{ broken owner's config".utf8)
        try malformed.write(to: codex)
        let claude = fixture.root.appendingPathComponent("home/.claude/settings.json")
        try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"theme":"dark","hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"/usr/bin/other"}]}]}}"#.utf8).write(to: claude)

        let daemon = try await start(fixture)

        try await assertStates(daemon, [.unreadable, .ready, .ready])
        XCTAssertEqual(try Data(contentsOf: codex), malformed)
        let text = try String(contentsOf: claude, encoding: .utf8)
        XCTAssertTrue(text.contains("/usr/bin/other") || text.contains(#"\/usr\/bin\/other"#))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: claude)) as? [String: Any])
        XCTAssertEqual(object["theme"] as? String, "dark")
    }

    func testACopyNotAllowedToSetUpHooksDoesNotCreateAgentConfigurations() async throws {
        let fixture = try fixture()
        let daemon = try await start(fixture, enabled: false)

        try await assertStates(daemon, [.absent, .absent, .absent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: home(fixture).path))
    }

    func testFailedInitialSetupIsNotRetriedAndManualInstallationStillWorks() async throws {
        let fixture = try fixture(prewarm: { _ in throw StableHookError.prewarmFailed })
        let daemon = try await start(fixture)
        try await assertStates(daemon, [.absent, .absent, .absent])
        let editor = HookConfigurationEditor(homeDirectory: home(fixture))
        let replacement = try DaemonFixture(embeddedHookSource: "working-hook")
        addTeardownBlock { replacement.remove() }
        let restarted = try await replacement.makeDaemon(
            baseDirectory: data(fixture), hookConfigurationEditor: editor,
            installsHooksOnFirstLaunch: true
        )
        try await restarted.startPaths()
        addTeardownBlock { await restarted.shutdownPaths() }

        try await assertStates(restarted, [.absent, .absent, .absent])
        _ = try await restarted.handle(.installHook(.codex))
        try await assertStates(restarted, [.needsRepair, .absent, .absent])
    }

    func testShutdownWaitsForInitialSetupBeforeReleasingItsPaths() async throws {
        let gate = SetupPrewarmGate()
        defer { gate.release() }
        let fixture = try fixture(prewarm: gate.call)
        let daemon = try await makeDaemon(fixture)
        try await daemon.startPaths()
        addTeardownBlock { gate.release(); await daemon.shutdownPaths() }
        await fulfillment(of: [gate.entered], timeout: 2)
        let finished = FixtureEventLog()
        let shutdown = Task {
            await daemon.shutdownPaths()
            finished.append("stopped")
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(finished.values(), [])
        gate.release()
        await shutdown.value

        let editor = HookConfigurationEditor(homeDirectory: home(fixture))
        let bridge = data(fixture).appendingPathComponent("bin/saqlume-hook")
        XCTAssertEqual(editor.inspect(vendor: .codex, bridgeURL: bridge).state, .needsRepair)
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridge).state, .ready)
        let foundation = await daemon.foundation
        XCTAssertNil(foundation)
    }

    func testSlowSetupDoesNotHoldStartupAndManualRemovalWaitsForIt() async throws {
        let gate = SetupPrewarmGate()
        defer { gate.release() }
        let fixture = try fixture(prewarm: gate.call)
        let daemon = try await makeDaemon(fixture)
        let runtime = HelperRuntime(components: await daemon.components())
        addTeardownBlock { gate.release(); await runtime.shutdown() }
        let started = expectation(description: "Monitoring starts while the bridge is being prepared")
        let startup = Task {
            try await runtime.start()
            started.fulfill()
        }
        await fulfillment(of: [gate.entered, started], timeout: 2)
        let removed = FixtureEventLog()
        let removal = Task {
            _ = try await daemon.handle(.removeHook(.claude))
            removed.append("finished")
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(removed.values(), [])
        gate.release()
        try await startup.value
        try await removal.value

        try await assertStates(daemon, [.needsRepair, .absent, .ready])
    }

    func testSocketDrainWaitsForTheInitialSetupThatAnActiveQueryIsAwaiting() async throws {
        let gate = SetupPrewarmGate()
        defer { gate.release() }
        let queried = expectation(description: "The socket is handling describe_hooks")
        let fixture = try DaemonFixture(
            embeddedHookSource: "embedded-hook", hookPrewarm: gate.call,
            makeIPCServer: { url, router in
                UnixSocketServer(
                    socketURL: url,
                    router: RequestRouter(runtimeHandler: HookQueryObserver(router: router, entered: queried)),
                    lifecycleHooks: UnixSocketServerLifecycleHooks(),
                    drainTimeout: 0.01, cancellationTimeout: 0.01
                )
            }
        )
        addTeardownBlock { fixture.remove() }
        let daemon = try await makeDaemon(fixture)
        try await daemon.startPaths()
        addTeardownBlock {
            gate.release()
            try? await daemon.stopIPC()
            await daemon.shutdownPaths()
        }
        try await daemon.startIPC()
        let socket = data(fixture).appendingPathComponent("run/helper.sock")
        let client = try queryHooks(at: socket)
        defer { Libc.close(client) }
        await fulfillment(of: [gate.entered, queried], timeout: 2)

        let stopping = Task { try await daemon.stopIPC() }
        // Longer than both drain deadlines while the request is still waiting.
        try await Task.sleep(for: .milliseconds(100))
        gate.release()
        do {
            try await stopping.value
        } catch {
            XCTFail("Stopping IPC must finish initial setup before draining its clients: \(error)")
        }
        try await assertStates(daemon, [.needsRepair, .ready, .ready])
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
    }

    private func fixture(
        prewarm: @escaping StableHookManager.Prewarm = { _ in 0 }
    ) throws -> DaemonFixture {
        let fixture = try DaemonFixture(embeddedHookSource: "embedded-hook", hookPrewarm: prewarm)
        addTeardownBlock { fixture.remove() }
        return fixture
    }

    private func queryHooks(at socket: URL) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard socket.path.utf8.count < capacity else { throw POSIXError(.ENAMETOOLONG) }
        socket.path.withCString { path in
            withUnsafeMutablePointer(to: &address.sun_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    _ = strlcpy($0, path, capacity)
                }
            }
        }
        let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EMFILE) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        let frame = Data("{\"protocol_version\":1,\"request_id\":\"hooks\",\"type\":\"describe_hooks\",\"payload\":{}}\n".utf8)
        guard connected == 0,
              frame.withUnsafeBytes({ Libc.write(descriptor, $0.baseAddress, $0.count) }) == frame.count else {
            Libc.close(descriptor)
            throw POSIXError(.EIO)
        }
        return descriptor
    }

    private func data(_ fixture: DaemonFixture) -> URL {
        fixture.root.appendingPathComponent("data", isDirectory: true)
    }

    private func home(_ fixture: DaemonFixture) -> URL {
        fixture.root.appendingPathComponent("home", isDirectory: true)
    }

    private func makeDaemon(_ fixture: DaemonFixture, enabled: Bool = true) async throws -> LiveHelperDaemon {
        try await fixture.makeDaemon(
            baseDirectory: data(fixture),
            hookConfigurationEditor: HookConfigurationEditor(homeDirectory: home(fixture)),
            installsHooksOnFirstLaunch: enabled
        )
    }

    /// A new installation asks the window to add the server to Claude Code
    /// (task 624), until a server of the name stands there, ours or another's,
    /// or the owner takes the hooks out; and never again after.
    func testTheWindowIsAskedForClaudesServerUntilOneStandsOrTheHooksAreTakenOut() async throws {
        for ending in ["ours", "another's", "removed"] {
            let fixture = try fixture()
            try shipMCP("embedded-mcp", in: fixture)
            let daemon = try await start(fixture)
            let first = try await hookStates(daemon)
            XCTAssertTrue(first.claudeServerPending, ending)
            let again = try await hookStates(daemon)
            XCTAssertTrue(again.claudeServerPending, "asked until it is done")
            let list = home(fixture).appendingPathComponent(".claude.json")
            func lists(_ command: String?) throws {
                let servers = command.map { ["saqlume": ["type": "stdio", "command": $0]] } ?? [:]
                try JSONSerialization.data(withJSONObject: ["mcpServers": servers]).write(to: list)
            }
            switch ending {
            case "ours": try lists(XCTUnwrap(first.mcpServer))
            case "another's": try lists("/elsewhere/saqlume-mcp")
            default: _ = try await daemon.handle(.removeHook(.claude))
            }
            let settled = try await hookStates(daemon)
            XCTAssertFalse(settled.claudeServerPending, ending)
            if ending != "removed" { try lists(nil) }
            let later = try await hookStates(daemon)
            XCTAssertFalse(later.claudeServerPending, "taken out by the owner, it stays out")
            XCTAssertEqual(later.hooks.first { $0.vendor == .claude }?.mcp, .missing)
        }
    }

    func testAnOlderInstallationIsNotAskedForClaudesServer() async throws {
        let fixture = try fixture()
        try FileManager.default.createDirectory(at: data(fixture), withIntermediateDirectories: true)
        try Data().write(to: data(fixture).appendingPathComponent(InitialHookSetup.markerName))
        let daemon = try await start(fixture)
        let found = try await hookStates(daemon)
        XCTAssertFalse(found.claudeServerPending)
    }

    /// The load desk's wrapper travels with the MCP server (task 148): the
    /// first launch publishes it, and a running helper whose bundle changed
    /// publishes the new one, at the path scripts know.
    func testTheWrapperIsPublishedWheneverTheBridgeIsMended() async throws {
        let fixture = try fixture()
        try ship("saqlume-run", "embedded-run", in: fixture)
        let daemon = try await start(fixture)
        _ = try await states(daemon)
        let published = data(fixture).appendingPathComponent("bin/saqlume-run")
        XCTAssertEqual(try Data(contentsOf: published), Data("embedded-run".utf8))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: published.path))

        try ship("saqlume-run", "rebuilt-run", in: fixture)
        try rebuildBridge(of: fixture)
        await daemon.noticeBridgeSource()
        _ = try await states(daemon)
        XCTAssertEqual(try Data(contentsOf: published), Data("rebuilt-run".utf8))
    }

    private func rebuildBridge(of fixture: DaemonFixture) throws {
        try Data("rebuilt-hook".utf8).write(to: fixture.embeddedHookURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fixture.embeddedHookURL.path
        )
    }

    /// The bundle's `saqlume-mcp`, beside the bridge it ships.
    private func shipMCP(_ contents: String, in fixture: DaemonFixture) throws {
        try ship("saqlume-mcp", contents, in: fixture)
    }

    /// A program of the bundle beside the bridge it ships.
    private func ship(_ name: String, _ contents: String, in fixture: DaemonFixture) throws {
        let url = fixture.embeddedHookURL.deletingLastPathComponent().appendingPathComponent(name)
        try Data(contents.utf8).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A helper that ships another bridge, started over the data and the home
    /// the fixture's own helper left. Paths alone are enough: the first helper
    /// still owns its store and socket until teardown.
    private func newerBuild(
        over fixture: DaemonFixture,
        enabled: Bool = true,
        mcp: String? = nil
    ) async throws -> LiveHelperDaemon {
        let replacement = try DaemonFixture(embeddedHookSource: "newer-hook")
        addTeardownBlock { replacement.remove() }
        if let mcp { try shipMCP(mcp, in: replacement) }
        let restarted = try await replacement.makeDaemon(
            baseDirectory: data(fixture),
            hookConfigurationEditor: HookConfigurationEditor(homeDirectory: home(fixture)),
            installsHooksOnFirstLaunch: enabled
        )
        try await restarted.startPaths()
        addTeardownBlock { await restarted.shutdownPaths() }
        return restarted
    }

    /// A helper started as launchd would, once its start is over: its loop has
    /// taken the first turn and its first-launch setup is done. A case goes on
    /// to change the bundle or start another copy, and under load either used
    /// to land in the middle: the loop's first look at the bridge came after
    /// the change and published it, or the setup was installing the hooks
    /// while the bridge they copy was replaced.
    private func start(_ fixture: DaemonFixture, enabled: Bool = true) async throws -> LiveHelperDaemon {
        let daemon = try await makeDaemon(fixture, enabled: enabled)
        let runtime = HelperRuntime(components: await daemon.components())
        addTeardownBlock { await runtime.shutdown() }
        try await runtime.start()
        if !(await fixture.waitForSamplingParked(timeout: 60)) {
            XCTFail("the helper's sampling loop never took its first turn")
        }
        // The hook routes wait for the first-launch setup before they answer.
        _ = try await states(daemon)
        return daemon
    }

    private func assertStates(
        _ daemon: LiveHelperDaemon,
        _ expected: [HookInstallationState],
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let actual = try await states(daemon)
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func hookStates(_ daemon: LiveHelperDaemon) async throws -> HookStates {
        try await ProtocolCodec.decodeDomain(HookStates.self, from: daemon.handle(.describeHooks).payload)
    }

    private func states(_ daemon: LiveHelperDaemon) async throws -> [HookInstallationState] {
        let response = try await daemon.handle(.describeHooks)
        return try ProtocolCodec.decodeDomain(HookStates.self, from: response.payload).hooks.map(\.state)
    }

    private func reasons(_ daemon: LiveHelperDaemon, _ vendor: AgentVendor) async throws -> [HookRepairReason] {
        let response = try await daemon.handle(.describeHooks)
        let hooks = try ProtocolCodec.decodeDomain(HookStates.self, from: response.payload).hooks
        return try XCTUnwrap(hooks.first { $0.vendor == vendor }).reasons
    }

    /// Claude Code's status line in `settings`, keys sorted: equal bytes are
    /// the same line.
    private func statusLine(in settings: URL) throws -> Data {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        return try JSONSerialization.data(
            withJSONObject: try XCTUnwrap(object["statusLine"] as? [String: Any]), options: [.sortedKeys]
        )
    }

    private func setStatusLine(_ line: [String: Any], in settings: URL) throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        object["statusLine"] = line
        try JSONSerialization.data(withJSONObject: object).write(to: settings)
    }
}

private struct HookQueryObserver: HelperRequestHandling {
    let router: RequestRouter
    let entered: XCTestExpectation

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        entered.fulfill()
        let response = await router.handle(
            RequestEnvelope(requestID: "hooks", type: "describe_hooks", payload: [:]),
            context: context
        )
        return HelperRouteResponse(type: response.type, payload: response.payload ?? [:])
    }
}

private final class SetupPrewarmGate: @unchecked Sendable {
    let entered = XCTestExpectation(description: "Initial hook preparation began")
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var released = false

    init() { group.enter() }

    func call(_ url: URL) throws -> Int32 {
        entered.fulfill()
        guard group.wait(timeout: .now() + 5) == .success else { throw StableHookError.prewarmFailed }
        return 0
    }

    func release() {
        lock.withLock {
            if !released { released = true; group.leave() }
        }
    }
}
