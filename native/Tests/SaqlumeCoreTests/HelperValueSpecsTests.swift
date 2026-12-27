import Foundation
import XCTest

@testable import SaqlumeCore

/// The values that stood in the helper's code alone, as settings (task 562).
final class HelperValueSpecsTests: XCTestCase {
    private static let host = SettingHost(cores: 8, memoryBytes: 16 << 30)
    private let catalog = SettingCatalog(host: host)

    /// What each was in the code before it could be changed: a helper updated
    /// over an untouched file acts as it did.
    private static let before: [String: Int] = [
        "runs.memory_share": 50, "runs.yield_patience": 30, "runs.restart_grace": 10, "runs.heavy_share": 75,
        "runs.heavy_after": 2, "runs.light_after": 3, "runs.heavy_memory": 60, "runs.idle_after": 30,
        "runs.busy_share": 50, "runs.free_share": 33,
        "devices.default_term": 240, "devices.longest_term": 1_440, "devices.claim_time": 10,
        "devices.handover_time": 5, "devices.gone_after": 5, "devices.journal_days": 7,
        "routines.run_limit": 120, "routines.min_interval": 5, "routines.missed_after": 2,
        "routines.history_runs": 500, "routines.logs": 30,
        "reviews.patience": 90, "tracker.more_time": 30, "tracker.snapshots_kept": 30,
        "sessions.remind_after": 10, "sessions.summary_kept": 3, "sessions.language_letters": 40,
        "sessions.language_share": 30, "sessions.own_kept": 30, "sessions.stop_patience": 10,
        "sleep.lid_release_charge": 20, "sleep.lid_resume_charge": 25, "sleep.tell_from": 10,
        "limits.step_back": 5, "watch.every": 5, "history.samples_hours": 24, "history.days": 30,
    ]

    private func values(_ changed: [String: Int]) -> SettingValues {
        SettingValues(catalog: catalog, changed: changed.mapValues(SettingValue.integer))
    }

    func testUntouchedEachIsWhatItWasInTheCode() {
        let said = SettingCatalog.ofHelper.reduce(into: [String: Int]()) { found, spec in
            if case let .integer(number) = spec.byDefault(Self.host) { found[spec.key] = number }
        }
        XCTAssertEqual(said, Self.before)
    }

    func testEverySettingHasShortWordsOfItsOwn() {
        let briefs = SettingCatalog.all.map(\.brief)
        XCTAssertEqual(Set(briefs).count, briefs.count)
        for spec in SettingCatalog.all {
            XCTAssertTrue((5...60).contains(spec.brief.count), "\(spec.key): \(spec.brief.count)")
        }
    }

    /// A setting nobody reads would be changed and do nothing.
    func testEveryOneIsReadSomewhere() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SaqlumeCore")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let own = try XCTUnwrap(files.first { $0.lastPathComponent == "HelperValueSpecs.swift" })
        let code = try files.filter { $0 != own }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        let handles = try String(contentsOf: own, encoding: .utf8)
            .matches(of: /static let (\w+) = whole\("([a-z._]+)"\)/).map { (String($0.1), String($0.2)) }
        XCTAssertEqual(Set(handles.map(\.1)), Set(Self.before.keys))
        for (handle, key) in handles {
            XCTAssertNotNil(
                code.range(of: "[\\[(]\\.\(handle)\\b", options: .regularExpression), "\(key) (.\(handle)) is read nowhere")
        }
    }

    /// The window's words have the same defaults: its tests read this fixture.
    func testTheWindowsNumbersAreThoseOfTheFixture() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/helper-number-defaults.json")
        let fixture = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))
        XCTAssertEqual(LiveHelperDaemon.helperValues(.untouched), fixture)
    }

    // MARK: - Pairs

    func testAPairStandsOnlyOnItsSide() throws {
        let lid = try XCTUnwrap(catalog.pair(with: "sleep.lid_release_charge"))
        XCTAssertTrue(lid.stands(in: values([:])))
        XCTAssertTrue(lid.stands(in: values(["sleep.lid_release_charge": 24])))
        XCTAssertFalse(
            lid.stands(in: values(["sleep.lid_release_charge": 25, "sleep.lid_resume_charge": 25])), "never the same")
        let term = try XCTUnwrap(catalog.pair(with: "devices.longest_term"))
        XCTAssertTrue(term.stands(in: values(["devices.longest_term": 240])), "the same will do")
        XCTAssertFalse(term.stands(in: values(["devices.longest_term": 239, "devices.default_term": 240])))
        XCTAssertEqual(lid.side(of: "sleep.lid_resume_charge"), .above)
        XCTAssertEqual(term.side(of: "devices.default_term"), .atMost)
    }

    /// Either end of what one half may be leaves a value for the other: no
    /// setting can be put where its other half has nowhere to go.
    func testEitherHalfOfAPairLeavesRoomForTheOther() throws {
        func range(_ key: String) throws -> ClosedRange<Int> {
            guard case let .integer(range) = try XCTUnwrap(catalog[key]).kind(Self.host) else {
                throw XCTSkip("no range")
            }
            return range
        }
        for pair in catalog.pairs {
            let (lower, upper) = (try range(pair.lower), try range(pair.upper))
            let step = pair.strict ? 1 : 0
            XCTAssertLessThanOrEqual(lower.upperBound + pair.gap, upper.upperBound, "the distance fits: \(pair.lower)")
            XCTAssertLessThanOrEqual(lower.upperBound + step, upper.upperBound, pair.lower)
            XCTAssertGreaterThanOrEqual(upper.lowerBound - step, lower.lowerBound, pair.upper)
        }
    }

    // MARK: - Runs

    func testAPlacesShareGoesByTheShareOfTheMemory() {
        XCTAssertEqual(LoadShare.of(ncpu: 8, memsize: 16 << 30, places: 2, memoryPercent: 75).memoryMB, 6_144)
        XCTAssertEqual(LoadShare.of(ncpu: 8, memsize: 16 << 30, places: 2).memoryMB, 4_096)
        let effect = catalog["runs.memory_share"]?.effect?(.integer(75), values([:]))
        let same = catalog["runs.memory_share"]?.effect?(.integer(50), values([:]))
        XCTAssertNotNil(effect)
        XCTAssertNotEqual(effect, same)
    }

    func testARunMayTakeAsLongAsTheOwnerLetsItToEnd() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func ready(grace: TimeInterval) -> [Int] {
            var book = LoadBook(places: 1, grace: grace)
            book.cycled(now: start)
            _ = book.arrive(
                LoadAsk(label: "r", root: nil, loadClass: .default, pauses: true), connection: LoadConnection(1),
                now: start) { String(repeating: "a", count: 32) }
            return [30, 60].map { wait in
                var book = book
                return book.settle(
                    now: start.addingTimeInterval(wait), freePlaces: [1], beyond: [],
                    share: LoadShare(cpus: 4, memoryMB: 4_096)).count
            }
        }
        XCTAssertEqual(ready(grace: 15), [1, 1])
        XCTAssertEqual(ready(grace: 45), [0, 1])
    }

    func testABusyMachineIsBusyFromTheOwnersShare() {
        func answer(busy: Int, others: Double) -> MachineRoom.Answer {
            var now = Date(timeIntervalSince1970: 2_000_000_000)
            var room = MachineRoom(ncpu: 10, limits: MachineRoom.Limits(values(["runs.busy_share": busy])))
            for _ in 0..<40 {
                let since = now
                now += 5
                room.look(MachineLook(
                    at: now, cores: others, runs: .init(since: since, used: 0), pressure: .normal,
                    availableMemory: nil))
            }
            return room.answer(at: now, usual: LoadShare(cpus: 5, memoryMB: 4_096))
        }
        XCTAssertEqual(answer(busy: 50, others: 6), .busy(.cores(6)))
        XCTAssertEqual(answer(busy: 70, others: 6), .usual)
        XCTAssertEqual(answer(busy: 70, others: 8), .busy(.cores(8)))
    }

    /// The machine is looked at less often: its answers stand as much longer.
    func testAnAnswerIsStaleByHowOftenTheMachineIsLookedAt() {
        XCTAssertEqual(MachineRoom.Limits().staleAfter, 30)
        XCTAssertEqual(MachineRoom.Limits(values(["watch.every": 15])).staleAfter, 40)
    }

    func testACommandIsRememberedForTheOwnersDays() {
        let day = SettingValues.day
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func kept(days: Int) -> Bool {
            let run = HeavyRunFingerprint(run: "a", words: "a"), other = HeavyRunFingerprint(run: "b", words: "b")
            var memory = HeavyRunMemory()
            memory.record(.heavy, of: run, at: start, keeping: days)
            memory.record(.heavy, of: other, at: start.addingTimeInterval(10 * day), keeping: days)
            return memory.verdict(of: run) == .heavy
        }
        XCTAssertTrue(kept(days: 30))
        XCTAssertFalse(kept(days: 5))
    }

    // MARK: - Phones

    func testAPhoneGoesByTheOwnersTimesAndAMomentSetStands() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let (alice, bob) = (
            LeaseHolder.session(vendor: .claude, sessionID: "alice"),
            LeaseHolder.session(vendor: .codex, sessionID: "bob"))
        var book = DeviceLeaseBook()
        func take(_ phone: String, _ holder: LeaseHolder, at now: TimeInterval = 0) -> Date? {
            _ = book.take(
                phone, platform: .android, by: holder, for: nil, apps: nil, queue: true,
                now: t0.addingTimeInterval(now), isLive: { _ in true })
            return book.lease(of: phone, now: t0.addingTimeInterval(now + 1))?.until
        }
        XCTAssertEqual(take("one", alice), t0.addingTimeInterval(240 * 60))
        book.terms = DeviceLeaseTerms(values(["devices.default_term": 60, "devices.claim_time": 15]))
        XCTAssertEqual(take("two", alice), t0.addingTimeInterval(60 * 60))
        XCTAssertEqual(
            book.lease(of: "one", now: t0.addingTimeInterval(1))?.until, t0.addingTimeInterval(240 * 60),
            "one taken before stands")
        _ = take("two", bob, at: 10)
        _ = book.drop("two", by: alice, now: t0.addingTimeInterval(20), isLive: { _ in true })
        _ = book.settle(now: t0.addingTimeInterval(20), isLive: { _ in true })
        let claim = book.lease(of: "two", now: t0.addingTimeInterval(21))
        XCTAssertEqual(claim?.holder, bob)
        XCTAssertEqual(claim?.until, t0.addingTimeInterval(20 + 900))
    }

    // MARK: - The pace of the looks

    func testWhatIsGoneIsGoneAsSoonAsAtTheStandardPaceAndNeverAtOneLook() {
        XCTAssertEqual([2, 3, 5, 10, 15].map { WatchPace(every: $0).looksToBeGone }, [4, 3, 2, 2, 2])
        let pace = WatchPace(every: 2)
        var counted: [String: Int] = [:]
        for _ in 0..<3 { XCTAssertEqual(pace.gone(["a"], counted: &counted), []) }
        XCTAssertEqual(pace.gone(["a", "b"], counted: &counted), ["a"])
        XCTAssertEqual(pace.gone(["b"], counted: &counted), [], "found once, counted anew")
        XCTAssertEqual(counted, ["b": 2])
        XCTAssertEqual([2, 5, 15].map { WatchPace(every: $0).looks(in: 120) }, [60, 24, 8])
    }

    /// The question of `runs.heavy_after` is answered however often the looks
    /// come: the ring keeps them all.
    func testAMeterKeepsTheLongestQuestionAtAnyPace() throws {
        for (window, every) in [(1_800.0, 2.0), (1_800, 15), (120, 5), (60, 15)] {
            var book = LoadRunBook()
            book.limits = LoadRunWatch.Limits(values(["runs.heavy_after": Int(window / 60)]))
            XCTAssertEqual(book.limits.noticeWindow, window)
            var meter = RunMeter()
            meter.window = window
            let start = Date(timeIntervalSince1970: 2_000_000_000)
            let root = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
            var at = 0.0
            while at <= window + every {
                meter.look(
                    at: start.addingTimeInterval(at),
                    members: [root: RunTimes(own: at * 6, reaped: 0, waiting: 0)], running: { _ in true })
                at += every
            }
            let level = meter.cores(over: window, at: start.addingTimeInterval(at - every))
            XCTAssertEqual(try XCTUnwrap(level, "\(window) by \(every)"), 6, accuracy: 0.1)
        }
    }

    // MARK: - The lid

    func testTheLidGoesByTheOwnersCharges() {
        func holds(_ charge: Double, held: Bool, release: Double, resume: Double) -> Bool {
            func inputs(_ percent: Double) -> SleepInputs {
                SleepInputs(
                    mode: .always, activeAgentCount: 1, lidHoldEnabled: true, thermal: .nominal,
                    battery: BatteryReading(percent: percent, isCharging: false, isOnWallPower: false),
                    releasePercent: release, resumePercent: resume)
            }
            let first = SleepDecision.decide(inputs(100), previous: .none)
            let previous = held ? first : SleepDecision.decide(inputs(1), previous: first)
            return SleepDecision.decide(inputs(charge), previous: previous).holdLid
        }
        for (release, resume) in [(5.0, 6.0), (20, 25), (90, 95)] {
            XCTAssertTrue(holds(release, held: true, release: release, resume: resume))
            XCTAssertFalse(holds(release - 1, held: true, release: release, resume: resume))
            XCTAssertFalse(holds(resume - 1, held: false, release: release, resume: resume))
            XCTAssertTrue(holds(resume, held: false, release: release, resume: resume))
        }
    }

    // MARK: - Times said to an agent

    func testASpanIsSaidAsOneIsWritten() {
        XCTAssertEqual([1, 59, 60, 90, 240, 1_440].map { SettingValues.span($0 * 60) }, ["1m", "59m", "1h", "90m", "4h", "24h"])
    }
}
