import Foundation
import XCTest
@testable import SaqlumeCore

/// `poll_limits`: the window orders it, the books take the answer, and the
/// snapshot and the database say it (task 385).
final class LiveHelperDaemonLimitsPollTests: XCTestCase {
    private static let reset = Date(timeIntervalSince1970: 2_000_010_000)
    private static let numbers = LimitsNumbers(
        windows: [.sevenDay: RateLimitWindow(usedPercentage: 61, resetsAt: reset)],
        models: [PolledLimits.ModelLimit(name: "Fable", usedPercentage: 82, resetsAt: reset)])

    func testAClaudeLoginsAnswerIsInTheSnapshotAndTheBase() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.limits.say(.limits(Self.numbers))
        let storage = "/private/home/.claude-auth-2"
        let now = fixture.clock.now()

        let answer = try await running.daemon.handle(.pollLimits(.claude(storage: storage)), context: .inProcess)

        XCTAssertEqual(answer.type, "limits_polled")
        XCTAssertEqual(answer.payload, ["outcome": .string("answered")])
        XCTAssertEqual(fixture.limits.asked, [.claude(storage: storage)])
        let expected = LoginRateLimits(
            accountSlot: ClaudeLogin(storage: storage).accountSlot, windows: Self.numbers.windows, receivedAt: now,
            polled: Self.numbers.polled(at: now))
        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.rateLimits, [expected])
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [expected])
        await running.runtime.shutdown()
    }

    /// Codex's go to its own book, and to its file at once.
    func testCodexsAnswerIsKeptOverARestart() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.limits.say(.limits(Self.numbers))
        _ = try await running.daemon.handle(.pollLimits(.codex), context: .inProcess)
        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.codexRateLimits?.windows, Self.numbers.windows)
        XCTAssertEqual(snapshot?.rateLimits, [])
        await running.runtime.shutdown()

        let after = try await fixture.start()
        let kept = await after.daemon.codexRateLimitBook.entry
        XCTAssertEqual(kept?.windows, Self.numbers.windows)
        XCTAssertEqual(kept?.polled?.models, Self.numbers.models)
        await after.runtime.shutdown()
    }

    func testAFailureAndNoLoginLeaveTheNumbers() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.limits.say(.limits(Self.numbers))
        _ = try await running.daemon.handle(.pollLimits(.claude(storage: "")), context: .inProcess)
        let before = await running.daemon.rateLimitBook.entries
        XCTAssertEqual(before.map(\.accountSlot), [nil])
        for (said, word) in [(LimitsAnswer.failed, "failed"), (LimitsAnswer.none, "none")] {
            fixture.limits.say(said)
            let answer = try await running.daemon.handle(.pollLimits(.claude(storage: "")), context: .inProcess)
            XCTAssertEqual(answer.payload, ["outcome": .string(word)])
        }
        let after = await running.daemon.rateLimitBook.entries
        XCTAssertEqual(after, before)
        await running.runtime.shutdown()
    }

    /// Nobody asks any more: the folders with the account's name still go.
    func testTheUnusedFoldersGoWithNoPoll() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        defer { fixture.remove() }
        let running = try await fixture.start()
        let before = fixture.limits.cleanings
        await running.daemon.runRetentionCycle()
        XCTAssertEqual(fixture.limits.cleanings, before + 1)
        XCTAssertEqual(fixture.limits.asked, [])
        await running.runtime.shutdown()
    }

    /// The logger drops a field whose name it does not know, silently.
    func testTheLogSaysHowThePollEndedAndNoLogin() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.limits.say(.failed)
        _ = try await running.daemon.handle(
            .pollLimits(.claude(storage: "/private/home/.claude-auth-2")), context: .inProcess)
        await running.runtime.shutdown()

        let log = try String(
            contentsOf: fixture.root.appendingPathComponent("logs/saqlume.log"), encoding: .utf8)
        let line = try XCTUnwrap(log.split(separator: "\n").first { $0.contains("\"limits.poll\"") })
        let fields = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(fields["status"] as? String, "failed")
        XCTAssertEqual(fields["vendor"] as? String, "claude")
        XCTAssertEqual(
            Set(fields.keys), ["timestamp", "level", "event", "component", "vendor", "status", "duration_ms"])
    }

    func testOnlyTheWindowMayAsk() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        do {
            _ = try await running.daemon.handle(.pollLimits(.codex), context: .unknown)
            XCTFail("a caller unknown was let through")
        } catch let failure as any HelperRouteFailure {
            XCTAssertEqual(failure.routeFailureCode, "owner_only_setting")
        }
        XCTAssertEqual(fixture.limits.asked, [])
        await running.runtime.shutdown()
    }

    /// The program being asked is an agent like any other to a scan.
    func testTheProgramAskedIsNoSession() async throws {
        func codex(_ pid: Int32) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: 1_999_999_000_000_000, uid: getuid()), parentPID: 1,
                resolvedExecutablePath: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
                cwd: "/private/x\(pid)", cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1, basename: "codex")
        }
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[codex(7_001), codex(7_002)]])
        defer { fixture.remove() }
        fixture.limits.own([7_002])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let agents = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(agents?.map(\.pid), [7_001])
        await running.runtime.shutdown()
    }

    func testTheRoutesPayload() throws {
        XCTAssertTrue(HelperRouteKind.pollLimits.leavesTheLine)
        func decode(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
            try HelperRouteRequest.decode(kind: .pollLimits, payload: payload)
        }
        XCTAssertEqual(
            try decode(["vendor": .string("claude"), "storage": .string("/x/c2")]), .pollLimits(.claude(storage: "/x/c2")))
        XCTAssertEqual(try decode(["vendor": .string("codex")]), .pollLimits(.codex))
        for bad: [String: JSONValue] in [
            [:], ["vendor": .string("agy")], ["vendor": .string("claude")],
            ["vendor": .string("claude"), "storage": .string("c2")],
            ["vendor": .string("claude"), "storage": .string("/x\ny")],
            ["vendor": .string("codex"), "storage": .string("/x")],
            ["vendor": .string("codex"), "more": .bool(true)],
        ] { XCTAssertThrowsError(try decode(bad), "\(bad)") }
    }
}
