import XCTest

@testable import SaqlumeCore

/// The settings in force (task 558): the owner's edit of the file and a
/// session's change, with a clock and a file of the case's own.
final class SettingsDeskTests: XCTestCase {
    /// A clock the case moves.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = Date()
        var now: Date { lock.withLock { time } }
        func pass(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
    }

    private actor Heard {
        private(set) var values: [Int] = []
        func hear(_ value: Int) { values.append(value) }
    }

    private var data: URL!
    private var clock: Clock!
    private let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
    private let runs = "runs.at_once"

    override func setUpWithError() throws {
        data = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        clock = Clock()
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: data) }

    private var file: URL { data.appendingPathComponent(SettingsFile.name) }

    private func desk() -> SettingsDesk {
        SettingsDesk(data: data, catalog: catalog, clock: { [clock] in clock!.now })
    }

    /// The owner's edit, `ago` seconds old by the case's clock.
    private func edit(_ text: String?, ago: TimeInterval = 5) throws {
        guard let text else { return try FileManager.default.removeItem(at: file) }
        try Data(text.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes(
            [.modificationDate: clock.now.addingTimeInterval(-ago)], ofItemAtPath: file.path)
    }

    private func said(_ words: String = "пусть идут три") -> SettingChange.Author {
        .session(id: "claude 1", name: "sq#1", words: words, wordsAt: clock.now)
    }

    private func onDisk() throws -> String { String(decoding: try Data(contentsOf: file), as: UTF8.self) }

    // MARK: - Two that go together (task 562)

    private let (term, longest) = ("devices.default_term", "devices.longest_term")

    func testAPairThatDoesNotAgreeInTheFileLeavesBothAsTheyWere() async throws {
        let desk = desk()
        try edit("\(term) = 120\n\(longest) = 180\n")
        await desk.look()
        clock.pass(60)
        try edit("\(term) = 180\n\(longest) = 60\nruns.at_once = 3\n")
        await desk.look()
        let values = await desk.values
        XCTAssertEqual([values[.leaseTerm], values[.leaseLongest], values[.runsAtOnce]], [120, 180, 3])
        let told = await desk.problems
        let problems = try XCTUnwrap(told)
        XCTAssertEqual(problems.kind, "against")
        XCTAssertEqual(problems.line, 1)
        XCTAssertEqual(problems.count, 1)
        XCTAssertEqual([problems.key, problems.found, problems.kept], [term, "180", "120"])
        XCTAssertEqual([problems.other, problems.otherFound, problems.otherKept], [longest, "60", "180"])
        XCTAssertEqual(problems.side, "at_most")
        // The journal has nothing of what was never in force.
        let journal = await desk.journal
        XCTAssertFalse(journal.changes.contains { $0.now == .integer(60) })
    }

    /// At a start there is what the journal says was in force, and the
    /// defaults where it says nothing.
    func testAPairThatDoesNotAgreeAtAStart() async throws {
        try edit("\(longest) = 60\n")
        let first = await desk().values
        XCTAssertEqual([first[.leaseTerm], first[.leaseLongest]], [240, 1_440])
        XCTAssertEqual(SettingsReading.effective(data: data, catalog: catalog)[.leaseLongest], 1_440, "another process")
        try edit("\(term) = 60\n\(longest) = 60\n")
        _ = desk()
        try edit("\(term) = 90\n\(longest) = 60\n")
        let next = await desk().values
        XCTAssertEqual([next[.leaseTerm], next[.leaseLongest]], [60, 60])
    }

    func testASessionPutsHalfAPairOnlyOnItsSide() async throws {
        let desk = desk()
        func change(_ key: String, _ value: Int?) async -> SettingsDesk.Refusal? {
            do {
                _ = try await desk.change(key, to: value.map(SettingValue.integer), by: said())
                return nil
            } catch { return error as? SettingsDesk.Refusal }
        }
        var refused = await change(longest, 60)
        XCTAssertEqual(refused, .against(longest, other: term, value: .integer(240), side: .atLeast))
        XCTAssertNil(try? onDisk())
        refused = await change(term, 60)
        XCTAssertNil(refused)
        refused = await change(longest, 60)
        XCTAssertNil(refused)
        // Back to its default the other way is past the half that stays.
        refused = await change(term, nil)
        XCTAssertEqual(refused, .against(term, other: longest, value: .integer(60), side: .atMost))
        XCTAssertEqual(try onDisk().components(separatedBy: "\n").filter { $0.hasPrefix("devices.") }.count, 2)
        // By what the file says, not by what is in force: the owner may have
        // written the other half a moment ago.
        try edit("\(term) = 60\n\(longest) = 90\n", ago: 0.2)
        refused = await change(term, 80)
        XCTAssertNil(refused)
    }

    /// One who keeps the values for themselves hears those in force at once,
    /// and each change after.
    func testAFollowerHasTheValuesFromTheStart() async throws {
        try edit("history.days = 7\n")
        let desk = desk()
        let heard = Heard()
        await desk.follow([.historyDays]) { await heard.hear($0[.historyDays]) }
        var told = await heard.values
        XCTAssertEqual(told, [7])
        clock.pass(60)
        try edit("history.days = 9\nruns.at_once = 3\n")
        await desk.look()
        clock.pass(60)
        try edit("history.days = 9\nruns.at_once = 4\n")
        await desk.look()
        told = await heard.values
        XCTAssertEqual(told, [7, 9])
    }

    // MARK: - The owner's edit

    func testAnEditTakesEffectAtTheNextLook() async throws {
        let desk = desk()
        let heard = Heard()
        await desk.onChange(.runsAtOnce) { await heard.hear($0) }
        try edit("runs.at_once = 3\n")
        await desk.look()
        await desk.look()
        let values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 3)
        let told = await heard.values
        XCTAssertEqual(told, [3])
        let journal = await desk.journal
        XCTAssertEqual(journal.changes.map(\.by), [.file])
        XCTAssertEqual(journal.changes.map(\.now), [.integer(3)])
    }

    func testAFileUnderTheEditorsPenWaitsForTheNextLook() async throws {
        let desk = desk()
        try edit("runs.at_once = 3\n", ago: 0.2)
        await desk.look()
        var values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 2)
        // It stood still since: read, whatever its time says.
        await desk.look()
        values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 3)
    }

    func testAFileOfATimeToComeIsReadAllTheSame() async throws {
        let desk = desk()
        try edit("runs.at_once = 3\n", ago: -3600)
        await desk.look()
        await desk.look()
        let values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 3)
    }

    func testASpoiledLineLeavesWhatWasInForceAfterARestartToo() async throws {
        try edit("runs.at_once = 3\n")
        let desk = desk()
        try edit("runs.at_once = 33\n")
        await desk.look()
        for one in [desk, self.desk()] {
            let values = await one.values
            XCTAssertEqual(values[.runsAtOnce], 3)
            let problems = await one.settled.reading.problems
            XCTAssertEqual(problems.map(\.kind), [.notAllowed("a whole number from 1 to 8")])
            let journal = await one.journal
            XCTAssertEqual(journal.changes.count, 1)
        }
    }

    /// The `=` left out: the limit of one does not become the default two.
    func testALineWithoutItsSignLeavesWhatWasInForce() async throws {
        try edit("runs.at_once = 1\n")
        let desk = desk()
        try edit("runs.at_once 4\n")
        await desk.look()
        let values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 1)
        let problems = await desk.problems
        XCTAssertEqual([problems?.kind, problems?.key, problems?.kept], ["malformed", runs, "1"])
    }

    /// The edit is noted as of when it was made, so what the owner says to a
    /// session right after it is newer.
    func testAnEditIsNotedAsOfWhenItWasMade() async throws {
        let desk = desk()
        await desk.look()
        clock.pass(10)
        try edit("runs.at_once = 4\n", ago: 3)
        let saved = clock.now.addingTimeInterval(-3)
        await desk.look()
        var last = await desk.journal.last(of: runs)
        XCTAssertEqual(last?.at.timeIntervalSince1970, saved.timeIntervalSince1970.rounded(.down))

        // A file put there with an older time, or one yet to come, changed no
        // earlier than the last look: when, nobody knows.
        for ago in [3600.0, -3600] {
            clock.pass(10)
            try edit("runs.at_once = \(ago > 0 ? 5 : 6)\n", ago: ago)
            await desk.look()
            await desk.look()
            last = await desk.journal.last(of: runs)
            XCTAssertEqual(last?.at.timeIntervalSince1970, clock.now.timeIntervalSince1970.rounded(.down))
        }
    }

    func testAFileGoneIsTheDefaultsOnceItStaysGone() async throws {
        try edit("runs.at_once = 3\n")
        let desk = desk()
        try edit(nil)
        await desk.look()
        var values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 3)
        await desk.look()
        values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 2)
    }

    func testAnEditMadeWhileTheHelperWasAwayIsNoted() async throws {
        let first = desk()
        _ = try await first.change(runs, to: .integer(3), by: said())
        try edit("runs.at_once = 4\n")
        let second = desk()
        let values = await second.values
        XCTAssertEqual(values[.runsAtOnce], 4)
        let last = await second.journal.last(of: runs)
        XCTAssertEqual(last?.by, .file)
        XCTAssertEqual(last?.was, .integer(3))
    }

    func testAFileThatCannotBeReadLeavesEverythingInForce() async throws {
        try edit("runs.at_once = 3\n")
        let desk = desk()
        try edit(nil)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        clock.pass(10)
        await desk.look()
        await desk.look()
        let values = await desk.values
        XCTAssertEqual(values[.runsAtOnce], 3)
        let settled = await desk.settled
        XCTAssertEqual(settled.trouble, .notAFile)
    }

    // MARK: - A session's change

    func testAChangeIsWrittenNotedAndToldBeforeItIsAnswered() async throws {
        let desk = desk()
        let heard = Heard()
        await desk.onChange(.runsAtOnce) { await heard.hear($0) }
        let outcome = try await desk.change(runs, to: .integer(3), by: said())
        XCTAssertEqual(outcome, .init(was: .integer(2), now: .integer(3), changed: true))
        let told = await heard.values
        XCTAssertEqual(told, [3])
        XCTAssertEqual(try onDisk(), SettingsFile.header + "runs.at_once = 3\n")
        let changes = await desk.journal.changes
        XCTAssertEqual(changes, [
            SettingChange(at: clock.now, key: runs, was: nil, now: .integer(3), by: said()),
        ])
    }

    func testTheDefaultAskedForLeavesNoLine() async throws {
        let desk = desk()
        _ = try await desk.change(runs, to: .integer(3), by: said())
        let back = try await desk.change(runs, to: .integer(2), by: said())
        XCTAssertEqual(back, .init(was: .integer(3), now: .integer(2), changed: true))
        XCTAssertEqual(try onDisk(), SettingsFile.header)
        let changes = await desk.journal.changes
        XCTAssertEqual(changes.map(\.now), [.integer(3), nil])
    }

    func testWhatIsSoAlreadyIsNoChange() async throws {
        let desk = desk()
        let same = try await desk.change(runs, to: .integer(2), by: said())
        XCTAssertEqual(same, .init(was: .integer(2), now: .integer(2), changed: false))
        let reset = try await desk.change(runs, to: nil, by: said())
        XCTAssertFalse(reset.changed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let changes = await desk.journal.changes
        XCTAssertEqual(changes, [])
    }

    func testASpoiledLineIsPutRightByAskingForWhatIsInForce() async throws {
        try edit("runs.at_once = 3\n")
        let desk = desk()
        try edit("runs.at_once = 33\n")
        let outcome = try await desk.change(runs, to: .integer(3), by: said())
        XCTAssertTrue(outcome.changed)
        XCTAssertEqual(try onDisk(), "runs.at_once = 3\n")
        let problems = await desk.settled.reading.problems
        XCTAssertEqual(problems, [])
        let changes = await desk.journal.changes
        XCTAssertEqual(changes.map(\.by), [.file])
    }

    func testRepeatedLinesArePutRightByAskingForWhatIsInForce() async throws {
        for text in ["runs.at_once = 1\nruns.at_once = 9\n", "runs.at_once = 1\nruns.at_once = 1\n"] {
            try edit(text)
            let desk = desk()
            let outcome = try await desk.change(runs, to: .integer(1), by: said())
            XCTAssertEqual(outcome, .init(was: .integer(1), now: .integer(1), changed: true))
            XCTAssertEqual(try onDisk(), "runs.at_once = 1\n")
            let problems = await desk.problems
            XCTAssertNil(problems)
        }
    }

    /// The edit is a second old and no look has seen it: the change is made
    /// upon it, and both are noted.
    func testAChangeIsMadeUponAnEditNotSeenYet() async throws {
        let desk = desk()
        try edit("# mine\nruns.at_once = 5\n", ago: 0.1)
        let outcome = try await desk.change(runs, to: .integer(3), by: said())
        XCTAssertEqual(outcome.was, .integer(5))
        XCTAssertEqual(try onDisk(), "# mine\nruns.at_once = 3\n")
        let changes = await desk.journal.changes
        XCTAssertEqual(changes.map(\.now), [.integer(5), .integer(3)])
    }

    func testARefusedChangeWritesNothing() async throws {
        let desk = desk()
        for (key, value, refusal) in [
            ("runs.none", SettingValue.integer(1), SettingsDesk.Refusal.unknown("runs.none")),
            (runs, .integer(9), .notAllowed(runs, allowed: "a whole number from 1 to 8")),
            (runs, .text("3"), .notAllowed(runs, allowed: "a whole number from 1 to 8")),
        ] {
            do {
                _ = try await desk.change(key, to: value, by: said())
                XCTFail("\(key) took \(value)")
            } catch { XCTAssertEqual(error as? SettingsDesk.Refusal, refusal) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testASettingUnderTheOwnersLockIsNotASessionsToChange() async throws {
        let locked = SettingCatalog(
            specs: [SettingSpec(
                key: "agents.allowed", brief: "a lock of the owner's", what: "A lock of the owner's, for this case alone.", unit: nil,
                applies: .atOnce, lock: .owner(place: "Agents"), kind: { _ in .flag }, byDefault: { _ in .flag(false) })],
            host: catalog.host)
        let desk = SettingsDesk(data: data, catalog: locked)
        do {
            _ = try await desk.change("agents.allowed", to: .flag(true), by: said())
            XCTFail("the lock opened")
        } catch { XCTAssertEqual(error as? SettingsDesk.Refusal, .ownerOnly("agents.allowed")) }
    }

    func testChangesOneUponAnotherAreToldInOrder() async throws {
        let desk = desk()
        let heard = Heard()
        await desk.onChange(.runsAtOnce) { value in
            // The first is slow to take effect.
            if value == 3 { try? await Task.sleep(for: .milliseconds(100)) }
            await heard.hear(value)
        }
        let (key, author) = (runs, said())
        async let first = desk.change(key, to: .integer(3), by: author)
        try await Task.sleep(for: .milliseconds(20))
        async let second = desk.change(key, to: .integer(4), by: author)
        _ = try await (first, second)
        let told = await heard.values
        XCTAssertEqual(told, [3, 4])
    }
}
