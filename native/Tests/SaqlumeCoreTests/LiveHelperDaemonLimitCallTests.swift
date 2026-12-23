import Foundation
import XCTest
@testable import SaqlumeCore

/// The calls about the limits in the running helper (task 446): the cycle
/// asks the book, the book's word opens the incident, goes to Telegram and
/// to the window, and is said once whatever restarts in between.
final class LiveHelperDaemonLimitCallTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let reset = now.addingTimeInterval(3 * 86_400)
    private static let telegram = Settings(sleepMode: .off, monitoringEnabled: true, telegramEnabled: true)
    private static let session = "session:100000:token:"

    func testAThresholdIsToldOnceOverARestart() async throws {
        let fixture = try DaemonFixture(settings: Self.telegram)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")
        try await Self.poll(92, of: running, fixture)
        await running.daemon.runSamplingCycle()

        let opened = await fixture.waitForIncident(ruleID: "limit_low")
        XCTAssertTrue(opened)
        let call = try await Self.onlyCall(running.daemon)
        XCTAssertEqual(call.kind, .low)
        XCTAssertFalse(call.announced)
        XCTAssertEqual(Self.told(fixture), [Self.session + "limit:low:en:" + call.id])
        // Written at once: a helper that falls before the next cycle has it.
        let written = LimitCallBook.load(from: LiveHelperDaemon.limitCallsURL(in: fixture.root))
        XCTAssertEqual(written.calls.map(\.telegram), [true])
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(Self.told(fixture).count, 1, "the next cycle says nothing new")

        _ = try await running.daemon.handle(.limitCallsAnnounced([call.id]), context: .inProcess)
        let shown = try await Self.onlyCall(running.daemon)
        XCTAssertTrue(shown.announced)
        await running.runtime.shutdown()

        fixture.clock.advance(by: 60)
        // The start empties the fixture's log.
        let after = try await fixture.start(token: "100000:token")
        await after.daemon.runSamplingCycle()
        XCTAssertEqual(Self.told(fixture), [], "a restart does not call again")
        let kept = try await Self.onlyCall(after.daemon)
        XCTAssertEqual(kept, shown)
        await after.runtime.shutdown()
    }

    /// The clock alone ends a window: nobody has asked for new numbers.
    func testTheResetComesByTheClock() async throws {
        let fixture = try DaemonFixture(settings: Self.telegram)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")
        try await Self.poll(100, of: running, fixture)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 3 * 86_400 + 60)

        await running.daemon.runSamplingCycle()

        let call = try await Self.onlyCall(running.daemon)
        XCTAssertEqual(call.kind, .reset)
        XCTAssertEqual(Self.told(fixture).last, Self.session + "limit:reset:en:" + call.id)
        XCTAssertEqual(Self.told(fixture).count, 2)
        await running.runtime.shutdown()
    }

    /// The session refuses: the call waits in the book for the next cycle.
    func testAFailedTelegramIsAskedAgain() async throws {
        let fixture = try DaemonFixture(settings: Self.telegram)
        defer { fixture.remove() }
        fixture.telegram.failAccept(token: "100000:token")
        let running = try await fixture.start(token: "100000:token")
        try await Self.poll(92, of: running, fixture)
        await running.daemon.runSamplingCycle()
        let waiting = try await Self.onlyCall(running.daemon)
        XCTAssertFalse(waiting.telegram)
        fixture.telegram.recoverAccept(token: "100000:token")

        await running.daemon.runSamplingCycle()

        let told = try await Self.onlyCall(running.daemon)
        XCTAssertTrue(told.telegram)
        await running.runtime.shutdown()
    }

    /// Telegram turned on after the threshold does not bring the old call.
    func testTelegramTurnedOnLaterIsNotToldWhatWasBefore() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.poll(92, of: running, fixture)

        await running.daemon.runSamplingCycle()

        let call = try await Self.onlyCall(running.daemon)
        XCTAssertTrue(call.telegram)
        XCTAssertFalse(call.announced, "the banner is still owed")
        await running.runtime.shutdown()
    }

    /// The rule turned off is the calls turned off.
    func testTheRuleTurnedOffTellsNothing() async throws {
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off, monitoringEnabled: true, telegramEnabled: true, ruleSensitivities: ["limit_low": .off]))
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")
        try await Self.poll(100, of: running, fixture)

        await running.daemon.runSamplingCycle()

        let calls = await running.daemon.shared.snapshot()?.limitCalls
        XCTAssertEqual(calls, [])
        XCTAssertEqual(Self.told(fixture), [])
        await running.runtime.shutdown()
    }

    func testTheWindowGetsTheCallsOnTheWire() async throws {
        let fixture = try DaemonFixture(settings: Self.telegram)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")
        try await Self.poll(92, of: running, fixture)
        await running.daemon.runSamplingCycle()

        let snapshot = await running.daemon.shared.snapshot()
        let outward = try XCTUnwrap(snapshot).ownSessionsOnly()
        let wire = try ProtocolCodec.encodeDomain(outward)
        guard case let .array(calls)? = wire["limit_calls"], case let .object(call)? = calls.first else {
            return XCTFail("no limit_calls in \(wire.keys.sorted())")
        }
        XCTAssertEqual(call["kind"], .string("low"))
        XCTAssertEqual(call["announced"], .bool(false))
        await running.runtime.shutdown()
    }

    func testOnlyTheWindowSaysABannerWasShown() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        do {
            _ = try await running.daemon.handle(.limitCallsAnnounced(["claude@reset@1"]), context: .unknown)
            XCTFail("a caller unknown was let through")
        } catch let failure as any HelperRouteFailure {
            XCTAssertEqual(failure.routeFailureCode, "owner_only_setting")
        }
        await running.runtime.shutdown()
    }

    func testTheRequestReadsAsTheFixtureSaysIt() throws {
        let line = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("protocol/fixtures/requests/limit_calls_announced.jsonl"), encoding: .utf8)
        let request = try ProtocolCodec.decodeRequest(Data(line.trimmingCharacters(in: .newlines).utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .limitCallsAnnounced, payload: request.payload),
            .limitCallsAnnounced(["claude:c1/seven_day@1@1798016400", "claude:c1@reset@1798102800"]))
        for payload: [String: JSONValue] in [[:], ["ids": .string("a")], ["ids": .array([.number(1)])]] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .limitCallsAnnounced, payload: payload))
        }
    }

    // MARK: - Telegram's words

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func item(_ call: LimitCall, _ language: AppLanguage.Resolved) throws -> TelegramDeliveryItem {
        try .limitCall(call, chatID: 42, language: language, now: now, calendar: utc)
    }

    func testTheMessageHasTheMarkTheHeadingAndALineForEachLimit() throws {
        let fact = LimitFact(.limitReset(.sevenDay, of: "c1"), used: 97)
        let fable = LimitFact(.limitReset(.model("Fable <5>"), of: "c1"), used: 82)
        let call = LimitCall(
            id: "claude:c1@reset@2000000000", kind: .reset, at: Self.now, facts: [fact, fable],
            announced: false, telegram: false, quiet: false)

        let item = try Self.item(call, .ru)

        XCTAssertEqual(item.text, """
            🟢 <b>Лимит сброшен</b>
            c1: неделя сброшена, было занято 97%
            c1: недельный лимит Fable &lt;5&gt; сброшен, было занято 82%
            """)
        XCTAssertEqual(item.parseMode, "HTML")
        XCTAssertEqual(item.chatID, 42)
        XCTAssertEqual(try Self.item(call, .en).stableID, item.stableID, "one call is one message")
    }

    func testTheHeadingFollowsTheThreshold() throws {
        func heading(_ kind: LimitCall.Kind, _ used: Int) throws -> String {
            let call = LimitCall(
                id: "claude/seven_day@1@1", kind: kind, at: Self.now,
                facts: [LimitFact(.limitLow(.sevenDay, of: "Claude", until: Self.reset), used: used)],
                announced: false, telegram: false, quiet: false)
            return String(try Self.item(call, .ru).text.prefix { $0 != "\n" })
        }
        XCTAssertEqual(try heading(.low, 91), "🟠 <b>Лимит на исходе</b>")
        XCTAssertEqual(try heading(.critical, 95), "🔴 <b>Лимит почти кончился</b>")
        XCTAssertEqual(try heading(.critical, 100), "🔴 <b>Лимит кончился</b>")
    }

    // MARK: - Ground

    private static func poll(_ used: Double, of running: RunningDaemon, _ fixture: DaemonFixture) async throws {
        fixture.limits.say(.limits(LimitsNumbers(
            windows: [.sevenDay: RateLimitWindow(usedPercentage: used, resetsAt: reset)], models: [])))
        _ = try await running.daemon.handle(.pollLimits(.claude(storage: "")), context: .inProcess)
    }

    private static func told(_ fixture: DaemonFixture) -> [String] {
        fixture.events.values().filter { $0.hasPrefix(session + "limit:") }
    }

    private static func onlyCall(_ daemon: LiveHelperDaemon) async throws -> LimitCall {
        let calls = await daemon.shared.snapshot()?.limitCalls ?? []
        XCTAssertEqual(calls.count, 1)
        return try XCTUnwrap(calls.first)
    }
}
