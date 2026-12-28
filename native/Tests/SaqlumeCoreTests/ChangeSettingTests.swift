import Foundation
import XCTest

@testable import SaqlumeCore

/// One setting changed, by the window, a session or a hand in the file (task
/// 559), and what follows from it.
final class ChangeSettingTests: XCTestCase {
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func setUpWithError() throws {
        fixture = try DaemonFixture(settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true))
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture.remove()
    }

    private func start(token: String? = nil) async throws { running = try await fixture.start(token: token) }

    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }

    private func edit(_ text: String) throws {
        try Data(text.utf8).write(to: file)
        // Old enough to be read at the first look.
        try FileManager.default.setAttributes(
            [.modificationDate: fixture.clock.now().addingTimeInterval(-60)], ofItemAtPath: file.path)
    }

    private func press(_ key: String, _ value: JSONValue?) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: key, value: value, reset: value == nil)), context: .inProcess)
    }

    private func settings() async -> Settings { await running.daemon.shared.settings() }
    private func desk() async throws -> SettingsDesk { try await running.daemon.requireFoundation().settings }

    // MARK: - The window

    func testAPressChangesOneSettingAndLeavesWhatChangedMeanwhile() async throws {
        try await start()
        try edit("processes.rows = 9\n")
        let answer = try await press("app.theme", .string("dark"))
        XCTAssertEqual(answer.payload, ["was": .string("system"), "now": .string("dark")])
        let now = await settings()
        XCTAssertEqual(now.theme, .dark)
        XCTAssertEqual(now.compactProcessRows, 9, "the hand in the file stands")
        XCTAssertEqual(try Settings.kept(in: fixture.root), now)
        let authors = try await desk().journal.changes.map(\.by)
        XCTAssertEqual(authors, [.file, .window])
        let back = try await press("app.theme", nil)
        XCTAssertEqual(back.payload["now"], .string("system"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "processes.rows = 9\n")
    }

    /// The keys and the words the window writes by are a fixture its own tests
    /// hold it to: every setting of the helper's is among them, and each value
    /// is one it may have.
    func testWhatTheWindowWritesIsWhatTheCatalogueReads() async throws {
        try await start()
        let lines = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/requests/change_setting.jsonl"),
            encoding: .utf8).split(separator: "\n")
        var keys: Set<String> = []
        for line in lines {
            let sent = try ProtocolCodec.decodeRequest(Data(line.utf8))
            let decoded = try HelperRouteRequest.decode(kind: .changeSetting, payload: sent.payload)
            guard case let .changeSetting(asked) = decoded else { return XCTFail(String(line)) }
            keys.insert(asked.key)
            let value = try await running.daemon.askedValue(asked)
            XCTAssertEqual(value == nil, asked.reset, String(line))
        }
        XCTAssertEqual(keys, Set((HelperSettings.fields.map(\.key) + SettingCatalog.ofWindow.map(\.key))))
    }

    func testWhatMayNotBeIsRefused() async throws {
        try await start()
        for (key, value, code) in [
            ("app.theme", JSONValue.string("blue"), "setting_not_allowed"), ("app.colour", .string("x"), "setting_unknown"),
            ("agents.watch", .string("maybe"), "setting_not_allowed"), ("sleep.lid_limit", .number(-1), "setting_not_allowed"),
        ] {
            do {
                _ = try await press(key, value)
                XCTFail("\(key) took \(value)")
            } catch { XCTAssertEqual((error as? any HelperRouteFailure)?.routeFailureCode, code) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// The whole object of an earlier window: each setting that differs is
    /// changed, and the rest of what it sends is state.
    func testTheWholeObjectChangesWhatDiffers() async throws {
        try await start()
        try edit("processes.rows = 9\n")
        await running.daemon.runSamplingCycle()
        var sent = await settings()
        sent.theme = .dark
        sent.agentCapturePolicy = .deny
        sent.ruleSensitivities = ["swap_growth": .off]
        let answer = try await running.daemon.handle(
            .updateSettings(sent.withFold("charts", folded: true)), context: .inProcess)
        XCTAssertEqual(answer.type, "settings_updated")
        let now = await settings()
        XCTAssertEqual(now, sent.withFold("charts", folded: true))
        XCTAssertEqual(try Settings.kept(in: fixture.root), now)
        let changed = try await desk().journal.changes.filter { $0.by == .window }.map(\.key)
        XCTAssertEqual(Set(changed), ["app.theme", "agents.take_pictures", "incidents.swap_growth"])
    }

    /// What the window shows of a rule, and how it turns one on with the
    /// numbers it had (task 563).
    func testTheRulesAreDescribedWithTheOwnersNumbers() async throws {
        try await start()
        let rule = "incidents.battery_low"
        func described() async throws -> RuleDescription {
            let answer = try await running.daemon.handle(.describeRules, context: .inProcess)
            let rules = try ProtocolCodec.decodeDomain(RuleCatalogue.self, from: answer.payload).rules
            return try XCTUnwrap(rules.first { $0.id == "battery_low" })
        }
        var found = try await described()
        XCTAssertNil(found.ownNumbers)
        XCTAssertNil(found.ownGrade)
        _ = try await press(rule, .string("high"))
        _ = try await press("\(rule).warns_at", .number(40))
        found = try await described()
        XCTAssertEqual([found.ownNumbers, found.sensitivity == .high, found.ownGrade == .high], [true, true, true])
        XCTAssertEqual(found.thresholds.map(\.number), [15, 40, 43])
        _ = try await press(rule, .string("off"))
        found = try await described()
        XCTAssertEqual([found.ownNumbers, found.sensitivity == .off, found.ownGrade == .high], [true, true, true])
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: rule, value: .string("high"), keepNumbers: true)), context: .inProcess)
        found = try await described()
        XCTAssertEqual(found.thresholds.map(\.number), [15, 40, 43])
        _ = try await press(rule, .string("high"))
        found = try await described()
        XCTAssertNil(found.ownNumbers)
        XCTAssertEqual(found.thresholds.map(\.number), [15, 30, 33])
    }

    // MARK: - What follows

    /// Sleep is settled with the change, before any cycle, whoever made it.
    func testSleepFollowsAtOnceWhoeverChangedIt() async throws {
        fixture.remove()
        let holder = RecordingSleepController()
        fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), sleepController: { _ in holder })
        try await start()
        // The agents are counted: before that a release waits for the count.
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(holder.intents.last?.holdIdle, false)
        _ = try await press("sleep.prevent", .string("always"))
        XCTAssertEqual(holder.intents.last?.holdIdle, true)
        try edit("sleep.prevent = \"off\"\n")
        // A session that only reads the settings finds the edit first.
        try await desk().look()
        XCTAssertEqual(holder.intents.last?.holdIdle, false)
        try edit("sleep.prevent = \"always\"\n")
        _ = try await desk().preview("app.theme", to: .text("dark"))
        XCTAssertEqual(holder.intents.last?.holdIdle, true)
    }

    func testTheSnapshotCarriesAnEditByHand() async throws {
        try await start()
        await running.daemon.runSamplingCycle()
        try edit("app.theme = \"dark\"\n")
        try await desk().look()
        let followed = await running.daemon.followingUp
        await followed?.value
        let shown = await running.daemon.shared.snapshot()?.settings.theme
        XCTAssertEqual(shown, .dark)
    }

    // MARK: - Telegram

    private func sessions() -> [String] { fixture.telegram.activeTokens() }
    private func settled() async throws {
        let telegram = await running.daemon.telegramSettling
        try await telegram?.value
    }

    func testTelegramIsNotTurnedOnWithoutItsToken() async throws {
        try await start()
        do {
            _ = try await press("telegram.on", .bool(true))
            XCTFail("on with no token")
        } catch { XCTAssertEqual(error as? LiveHelperDaemonError, .telegramTokenMissing) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // The line in the file waits for the token, and says so.
        try edit("telegram.on = true\n")
        await running.daemon.runSamplingCycle()
        let waits = try await desk().problems
        XCTAssertEqual([waits?.kind, waits?.key, waits?.needs], ["needs", "telegram.on", "telegram_token"])
        var on = await settings().telegramEnabled
        XCTAssertFalse(on)

        _ = try await running.daemon.handle(.setTelegramToken("100000:token"), context: .inProcess)
        on = await settings().telegramEnabled
        XCTAssertTrue(on)
        XCTAssertEqual(sessions(), ["100000:token"])
        let none = try await desk().problems
        XCTAssertNil(none)
    }

    /// A line that says off asks for no token.
    func testALineThatSaysOffWaitsForNothing() async throws {
        try await start()
        try edit("telegram.on = true\n")
        await running.daemon.runSamplingCycle()
        let waits = try await desk().problems
        XCTAssertEqual(waits?.kind, "needs")

        try edit("telegram.on = false\n# off for now\n")
        await running.daemon.runSamplingCycle()
        let none = try await desk().problems
        XCTAssertNil(none)
        let on = await settings().telegramEnabled
        XCTAssertFalse(on)
    }

    func testAWaitingLineIsPutRightByAPress() async throws {
        try await start()
        try edit("telegram.on = true\n")
        await running.daemon.runSamplingCycle()
        _ = try await press("telegram.on", .bool(false))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "")
        let none = try await desk().problems
        XCTAssertNil(none)
    }

    /// The bot starts and stops by the file whoever read it first.
    func testTheBotFollowsTheFileWhoeverReadsIt() async throws {
        try await start(token: "100000:token")
        XCTAssertEqual(sessions(), [])
        try edit("telegram.on = true\n")
        do {
            _ = try await press("app.theme", .string("blue"))
            XCTFail("a refused change")
        } catch {}
        try await desk().look()
        try await settled()
        XCTAssertEqual(sessions(), ["100000:token"])
        try edit("")
        _ = try await desk().preview("app.theme", to: .text("dark"))
        try await settled()
        XCTAssertEqual(sessions(), [])
    }

    /// The last word stands, however close they come.
    func testTurningItOnAndOffAtOnceEndsAsTheLastWord() async throws {
        try await start(token: "100000:token")
        for last in [true, false] {
            for on in [!last, last, !last, last] { try edit("telegram.on = \(on)\n"); try await desk().look(now: true) }
            try? await settled()
            XCTAssertEqual(sessions(), last ? ["100000:token"] : [])
        }
    }

    /// A bot that does not start leaves the setting off, by Saqlume and not by
    /// the owner: the words they turned it on with serve again.
    func testABotThatDoesNotStartTurnsTheSettingOff() async throws {
        try await start(token: "100000:token")
        fixture.telegram.failStart(token: "100000:token")
        do {
            _ = try await press("telegram.on", .bool(true))
            XCTFail("it started")
        } catch {}
        let on = await settings().telegramEnabled
        XCTAssertFalse(on)
        XCTAssertFalse(try Settings.kept(in: fixture.root).telegramEnabled)
        let journal = try await desk().journal
        XCTAssertEqual(journal.changes.map(\.by), [.window, .helper])
        XCTAssertEqual(journal.lastChosen("telegram.on")?.by, .window)
    }
}
