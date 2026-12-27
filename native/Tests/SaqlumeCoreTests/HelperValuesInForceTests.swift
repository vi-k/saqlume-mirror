import Foundation
import XCTest

@testable import SaqlumeCore

/// The helper's own numbers changed while it works (task 562): each case goes
/// through the daemon or the desk, not through the function that counts.
final class HelperValuesInForceTests: XCTestCase {
    // MARK: - The snapshot

    func testTheWindowHearsTheNumbersAndEachChangeOfThem() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try write("tracker.more_time = 45\n", in: fixture)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()?.helperValues
        XCTAssertEqual(first?["tracker.more_time"], 45)
        XCTAssertEqual(first?["history.days"], 30)

        fixture.clock.advance(by: 60)
        try write("tracker.more_time = 20\nruns.idle_after = 40\n", in: fixture)
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let next = await running.daemon.shared.snapshot()?.helperValues
        XCTAssertEqual(next?["tracker.more_time"], 20)
        XCTAssertNil(next?["runs.idle_after"], "a number the window says nowhere")
        await running.runtime.shutdown()
    }

    // MARK: - The lines of a session

    /// The term is kept while the helper works, not only at its start.
    func testTheLinesOfAQuietSessionGoAtTheirTerm() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try write("sessions.summary_kept = 1\n", in: fixture)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let (lines, talks) = (running.daemon.sessionSummaries, running.daemon.sessionConversations)
        func say(_ id: String) throws {
            try lines.set(vendor: .claude, sessionID: id, overall: "the lid", now: nil, at: fixture.clock.now())
            talks.add(.answer, text: "done", vendor: .claude, sessionID: id, at: fixture.clock.now())
        }
        func known(_ id: String) -> [Bool] {
            [lines.summary(vendor: .claude, ids: [id]) != nil,
             talks.conversation(vendor: .claude, ids: [id])?.entries.isEmpty == false]
        }
        try say("quiet")
        fixture.clock.advance(by: 86_400 - 60)
        await running.daemon.runRetentionCycle()
        XCTAssertEqual(known("quiet"), [true, true])
        try say("busy")
        fixture.clock.advance(by: 120)
        await running.daemon.runRetentionCycle()
        XCTAssertEqual(known("quiet"), [false, false])
        XCTAssertEqual(known("busy"), [true, true])
        await running.runtime.shutdown()
    }

    // MARK: - The lid

    /// Raised over the charge of a lid held shut, the mark lets it go two
    /// minutes later, with the alert first; a lid already below the mark goes
    /// at once.
    func testAMarkRaisedOverTheChargeWarnsBeforeItLetsGo() async throws {
        let controller = RecordingSleepController()
        let battery = FixtureBattery(percent: 40, isCharging: false)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .always, lidHoldEnabled: true, monitoringEnabled: true),
            sleepController: { _ in controller }, clamshell: FixtureClamshell(closed: true), battery: battery)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(controller.intents.last?.holdLid, true)

        fixture.clock.advance(by: 60)
        try write("sleep.lid_release_charge = 50\nsleep.lid_resume_charge = 60\n", in: fixture)
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(controller.intents.last?.holdLid, true, "the alert comes first")
        let warned = try await fixture.openIncidentRuleIDs()
        XCTAssertTrue(warned.contains("lid_hold_ending"), "\(warned)")

        fixture.clock.advance(by: LidReleaseGrace.span + 1)
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(controller.intents.last?.holdLid, false)
        XCTAssertEqual(controller.intents.last?.lidRefusal, .battery)
        await running.runtime.shutdown()
    }

    func testAMarkPutBackInTheTwoMinutesHoldsOn() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .always, lidHoldEnabled: true, monitoringEnabled: true),
            sleepController: { _ in controller }, clamshell: FixtureClamshell(closed: true),
            battery: FixtureBattery(percent: 40, isCharging: false))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        for text in ["sleep.lid_release_charge = 50\nsleep.lid_resume_charge = 60\n", ""] {
            fixture.clock.advance(by: 60)
            try write(text, in: fixture)
            await running.daemon.runSamplingCycle()
        }
        fixture.clock.advance(by: 300)
        await running.daemon.runSamplingCycle()
        XCTAssertFalse(controller.intents.contains { !$0.holdLid && $0.lidRefusal == .battery })
        XCTAssertEqual(controller.intents.last?.holdLid, true)
        await running.runtime.shutdown()
    }

    /// Whatever the mark, the alert opens above it: said together with the
    /// release it would be a report.
    func testTheWarningIsAboveAnyMark() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        func warns(_ percent: Double, release: Double, _ sensitivity: RuleSensitivity) throws -> Bool {
            let lid = LidHoldRuleInput(
                isHoldingLid: true, refusal: nil, lidIsClosed: true,
                battery: BatteryReading(percent: percent, isCharging: false, isOnWallPower: false),
                closedLidFor: 600, lidTimeLimit: nil, releasePercent: release)
            let input = RuleInput(
                host: try HostSample(
                    capturedAt: at, cpuPercent: MachineCPUShare(percent: 0), memoryUsedBytes: 0, memoryTotalBytes: 1),
                swapGrowthBytesInLastFiveMinutes: nil, newProcessCountInLastTwoMinutes: nil, agents: nil,
                lidHold: lid, sensitivities: [DefaultRules.lidHoldEnding.id: sensitivity])
            return !RuleEngine(rules: [DefaultRules.lidHoldEnding]).evaluate(input: input, at: at).isEmpty
        }
        for release in [5.0, 20, 90] {
            for sensitivity in [RuleSensitivity.low, .medium, .high] {
                XCTAssertTrue(try warns(release + 1, release: release, sensitivity), "\(release) \(sensitivity)")
            }
        }
        XCTAssertFalse(try warns(40, release: 5, .high))
        XCTAssertFalse(try warns(31, release: 20, .medium))
    }

    // MARK: - What is kept

    /// A shorter time to keep leaves more than one batch to delete, and one
    /// round deletes it all.
    func testOneRoundDeletesAllThatIsPastItsTime() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        defer { fixture.remove() }
        let running = try await fixture.start()
        let now = fixture.clock.now()
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await connection.executeTransaction((0..<5_200).map { index in
            SQLiteStatement(
                "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
                parameters: [
                    .text("kept-\(index)"), .text("important"),
                    .double(now.addingTimeInterval(-10 * 86_400).timeIntervalSince1970),
                ])
        })
        await connection.close()
        await running.daemon.runRetentionCycle()
        let month = try await old(in: fixture)
        XCTAssertEqual(month, 5_200)

        fixture.clock.advance(by: 60)
        try write("history.days = 7\n", in: fixture)
        await running.daemon.runSamplingCycle()
        await running.daemon.runRetentionCycle()
        let week = try await old(in: fixture)
        XCTAssertEqual(week, 0)
        await running.runtime.shutdown()
    }

    /// A book opened before the settings are read deletes nothing by a time
    /// that is not the owner's.
    func testABookKeepsAllUntilItIsToldHowLong() throws {
        let url = URL(fileURLWithPath: testTemporaryRoot + "/summaries-\(UUID().uuidString.prefix(8)).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let said = Date(timeIntervalSince1970: 1_800_000_000), week = said.addingTimeInterval(7 * 86_400)
        try SessionSummaryBook(url: url, now: said)
            .set(vendor: .claude, sessionID: "aaa", overall: "Чиню панель", now: nil, at: said)
        let book = SessionSummaryBook(url: url, now: week, keptFor: nil)
        XCTAssertNotNil(book.summary(vendor: .claude, ids: ["aaa"]))
        book.keep(for: 10 * 86_400, now: week)
        XCTAssertNotNil(book.summary(vendor: .claude, ids: ["aaa"]))
        XCTAssertNotNil(SessionSummaryBook(url: url, now: week, keptFor: nil).summary(vendor: .claude, ids: ["aaa"]))
        book.keep(for: 3 * 86_400, now: week)
        XCTAssertNil(book.summary(vendor: .claude, ids: ["aaa"]))
    }

    // MARK: - Support

    private func old(in fixture: DaemonFixture) async throws -> Int {
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let count = try await connection.intScalar("SELECT COUNT(*) FROM events WHERE id LIKE 'kept-%'") ?? 0
        await connection.close()
        return Int(count)
    }

    /// The file with [text] after what the helper put there itself, whatever
    /// a write before this one added gone.
    private func write(_ text: String, in fixture: DaemonFixture) throws {
        let url = fixture.root.appendingPathComponent(SettingsFile.name)
        let mark = "# added by the case\n"
        let own = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").components(separatedBy: mark)[0]
        try Data((own + mark + text).utf8).write(to: url)
    }
}
