import Foundation
import XCTest
@testable import SaqlumeCore

final class LiveHelperDaemonHookTests: XCTestCase {
    func testHistoryBudgetIsSharedAcrossKindsAndFullyUsed() {
        XCTAssertEqual(LiveHelperDaemon.share(limit: 9, demands: [100, 100, 100]), [3, 3, 3])
        XCTAssertEqual(LiveHelperDaemon.share(limit: 10, demands: [100, 2, 1]), [7, 2, 1])
        XCTAssertEqual(LiveHelperDaemon.share(limit: 5, demands: [1, 0, 0]), [1, 0, 0])
        XCTAssertEqual(LiveHelperDaemon.share(limit: 0, demands: [5, 5, 5]), [0, 0, 0])
    }

    func testDaemonInstallsEmbeddedSourceAtFinalStablePathBeforeEnablingVendor() async throws {
        let events = FixtureEventLog()
        let prewarm = FixturePrewarm(events: events)
        let fixture = try makeFixture(events: events, prewarm: prewarm)
        defer { fixture.remove() }
        let runtime = try await fixture.start()

        _ = try await runtime.daemon.handle(.installHook(.codex))

        let finalURL = fixture.root
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("saqlume-hook")
        XCTAssertEqual(try Data(contentsOf: finalURL), Data("version-one".utf8))
        XCTAssertNotEqual(try fileIdentity(fixture.embeddedHookURL), try fileIdentity(finalURL))
        XCTAssertEqual(try permissions(finalURL), 0o755)
        // The subject is the order of publication, not what the sleep controller was
        // doing while it happened.
        XCTAssertEqual(fixture.events.values().filter { $0.hasPrefix("hook:") }, [
            "hook:prewarm:\(finalURL.path):version-one",
            "hook:install:codex:\(finalURL.path)",
        ])
        XCTAssertEqual(fixture.hookEditor.installed(), [.codex])
        await runtime.runtime.shutdown()
    }

    func testChangedHookDisablesEveryVendorAndRestoresOldInodeAndConfigurationWhenPrewarmFails() async throws {
        let events = FixtureEventLog()
        let prewarm = FixturePrewarm(events: events)
        let fixture = try makeFixture(events: events, prewarm: prewarm)
        defer { fixture.remove() }
        let runtime = try await fixture.start()
        _ = try await runtime.daemon.handle(.installHook(.codex))
        _ = try await runtime.daemon.handle(.installHook(.claude))

        let finalURL = fixture.root
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("saqlume-hook")
        let oldIdentity = try fileIdentity(finalURL)
        try Data("version-two".utf8).write(to: fixture.embeddedHookURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: fixture.embeddedHookURL.path
        )
        prewarm.reject(contents: "version-two")

        try await XCTAssertThrowsErrorAsync {
            _ = try await runtime.daemon.handle(.installHook(.codex))
        } verify: {
            XCTAssertEqual($0 as? StableHookError, .prewarmFailed)
        }

        XCTAssertEqual(try fileIdentity(finalURL), oldIdentity)
        XCTAssertEqual(try Data(contentsOf: finalURL), Data("version-one".utf8))
        XCTAssertEqual(fixture.hookEditor.installed(), [.codex, .claude])
        let recorded = fixture.events.values()
        let failedPrewarm = try XCTUnwrap(recorded.lastIndex {
            $0 == "hook:prewarm:\(finalURL.path):version-two"
        })
        XCTAssertTrue(recorded[..<failedPrewarm].contains("hook:remove:codex"))
        XCTAssertTrue(recorded[..<failedPrewarm].contains("hook:remove:claude"))
        XCTAssertTrue(recorded[failedPrewarm...].contains("hook:install:codex:\(finalURL.path)"))
        XCTAssertTrue(recorded[failedPrewarm...].contains("hook:install:claude:\(finalURL.path)"))
        await runtime.runtime.shutdown()
    }

    func testMissingFinalHookDisablesAllOwnedVendorsBeforePublicationAndRestoresAbsenceOnPrewarmFailure() async throws {
        let events = FixtureEventLog()
        let prewarm = FixturePrewarm(events: events)
        prewarm.reject(contents: "version-one")
        let fixture = try makeFixture(
            events: events,
            prewarm: prewarm,
            installedVendors: [.codex, .claude]
        )
        defer { fixture.remove() }
        let runtime = try await fixture.start()
        let finalURL = fixture.root
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("saqlume-hook")

        try await XCTAssertThrowsErrorAsync {
            _ = try await runtime.daemon.handle(.installHook(.codex))
        } verify: {
            XCTAssertEqual($0 as? StableHookError, .prewarmFailed)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: finalURL.path))
        XCTAssertEqual(fixture.hookEditor.installed(), [.codex, .claude])
        let recorded = fixture.events.values()
        let prewarmIndex = try XCTUnwrap(recorded.firstIndex {
            $0 == "hook:prewarm:\(finalURL.path):version-one"
        })
        XCTAssertTrue(recorded[..<prewarmIndex].contains("hook:remove:codex"))
        XCTAssertTrue(recorded[..<prewarmIndex].contains("hook:remove:claude"))
        XCTAssertTrue(recorded[prewarmIndex...].contains("hook:install:codex:\(finalURL.path)"))
        XCTAssertTrue(recorded[prewarmIndex...].contains("hook:install:claude:\(finalURL.path)"))
        await runtime.runtime.shutdown()
    }

    /// What the settings page draws its buttons from. It is asked when the page
    /// opens and again after every install, so the answer has to follow the
    /// write rather than describe the state the helper started in.
    func testDescribeHooksNamesEveryVendorAndFollowsAnInstall() async throws {
        let events = FixtureEventLog()
        let prewarm = FixturePrewarm(events: events)
        let fixture = try makeFixture(events: events, prewarm: prewarm)
        defer { fixture.remove() }
        let runtime = try await fixture.start()

        let before = try await runtime.daemon.handle(.describeHooks)
        _ = try await runtime.daemon.handle(.installHook(.codex))
        let after = try await runtime.daemon.handle(.describeHooks)

        XCTAssertEqual(before.type, "hook_states")
        XCTAssertEqual(try states(in: before).map(\.vendor), AgentVendor.installationOrder)
        XCTAssertEqual(try states(in: before).map(\.state), [.absent, .absent, .absent])
        XCTAssertEqual(
            try states(in: after).first { $0.vendor == .codex }?.state,
            .ready
        )
        XCTAssertEqual(
            try states(in: after).first { $0.vendor == .claude }?.state,
            .absent
        )
        await runtime.runtime.shutdown()
    }

    /// Task 455: the window writes Claude's server by the path the helper
    /// names, its own environment may name another folder. Nothing published
    /// is said with `null`, so the window can tell it from a helper from
    /// before, which sends no key at all.
    func testDescribeHooksNamesThePublishedServerAndNullWithoutOne() async throws {
        let events = FixtureEventLog()
        let prewarm = FixturePrewarm(events: events)
        let fixture = try makeFixture(events: events, prewarm: prewarm)
        defer { fixture.remove() }
        let runtime = try await fixture.start()

        _ = try await runtime.daemon.handle(.installHook(.codex))
        let unpublished = try await runtime.daemon.handle(.describeHooks)
        XCTAssertEqual(unpublished.payload["mcp_server"], .null)

        let install = try XCTUnwrap(events.values().first { $0.hasPrefix("hook:install:codex:") })
        let bridge = URL(fileURLWithPath: String(install.dropFirst("hook:install:codex:".count)))
        let server = bridge.deletingLastPathComponent().appendingPathComponent("saqlume-mcp")
        try Data("server".utf8).write(to: server)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
        let published = try await runtime.daemon.handle(.describeHooks)
        XCTAssertEqual(published.payload["mcp_server"], .string(server.path))
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(HookStates.self, from: published.payload).mcpServer,
            server.path
        )
        await runtime.runtime.shutdown()
    }

    private func states(in response: HelperRouteResponse) throws -> [HookState] {
        try ProtocolCodec.decodeDomain(HookStates.self, from: response.payload).hooks
    }

    private func makeFixture(
        events: FixtureEventLog,
        prewarm: FixturePrewarm,
        installedVendors: Set<AgentVendor> = []
    ) throws -> DaemonFixture {
        try DaemonFixture(
            events: events,
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            embeddedHookSource: "version-one",
            installedVendors: installedVendors,
            hookPrewarm: prewarm.call
        )
    }

    private func fileIdentity(_ url: URL) throws -> HookTestIdentity {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { throw POSIXError(.ENOENT) }
        return HookTestIdentity(device: UInt64(status.st_dev), inode: UInt64(status.st_ino))
    }

    private func permissions(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}

private struct HookTestIdentity: Equatable {
    let device: UInt64
    let inode: UInt64
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    verify: (any Error) throws -> Void
) async rethrows {
    do {
        try await expression()
        XCTFail("Expected an error")
    } catch {
        try verify(error)
    }
}
