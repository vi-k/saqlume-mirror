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

    /// At a start there is what the journal says was in force.
    func testAPairThatDoesNotAgreeAtAStart() async throws {
        try edit("\(term) = 60\n\(longest) = 60\n")
        _ = desk()
        try edit("\(term) = 90\n\(longest) = 60\n")
        let next = await desk().values
        XCTAssertEqual([next[.leaseTerm], next[.leaseLongest]], [60, 60])
    }

    /// «надо автоматически рассчитывать вторую величину, если она не указана»
    /// (the owner, 2026-12-27).
    func testTheHalfTheFileDoesNotNameGoesByTheOther() async throws {
        func pair(_ text: String) async throws -> [Int] {
            try edit(text)
            let desk = desk()
            let values = await desk.values
            let problems = await desk.problems
            XCTAssertNil(problems, text)
            let apart = SettingsReading.effective(data: data, catalog: catalog)
            XCTAssertEqual(apart[.lidResumeCharge], values[.lidResumeCharge], "another process: \(text)")
            return [values[.lidReleaseCharge], values[.lidResumeCharge], values[.leaseTerm], values[.leaseLongest]]
        }
        var found = try await pair("\(release) = 40\n")
        XCTAssertEqual(found, [40, 45, 240, 1_440])
        found = try await pair("\(release) = 10\n\(longest) = 60\n")
        XCTAssertEqual(found, [10, 15, 60, 60])
        found = try await pair("\(resume) = 50\n")
        XCTAssertEqual(found, [20, 50, 240, 1_440], "the lower one stays while it is below")
        found = try await pair("\(resume) = 15\n")
        XCTAssertEqual(found, [10, 15, 240, 1_440])
        found = try await pair("\(resume) = 6\n")
        XCTAssertEqual(found, [5, 6, 240, 1_440], "no less than it may be")
        found = try await pair("\(release) = 90\n")
        XCTAssertEqual(found, [90, 95, 240, 1_440])
    }

    private let (release, resume) = ("sleep.lid_release_charge", "sleep.lid_resume_charge")

    private func set(_ desk: SettingsDesk, _ key: String, _ value: Int?) async throws -> SettingsDesk.Outcome {
        let value = value.map(SettingValue.integer)
        let seen = try await desk.preview(key, to: value)
        let done = try await desk.change(key, to: value, by: said())
        XCTAssertEqual([seen.was, seen.now], [done.was, done.now], "\(key): the preview says what comes")
        XCTAssertEqual(seen.also, done.also, "\(key)")
        return done
    }

    /// What the owner did on the trial, word for word.
    func testTheLidIsHeldAgainFromFiveAboveWhereItIsLetGo() async throws {
        let desk = desk()
        func now() async -> [Int] {
            let values = await desk.values
            return [values[.lidReleaseCharge], values[.lidResumeCharge]]
        }
        var done = try await set(desk, release, 30)
        XCTAssertEqual(done.also?.json, .object(["key": .string(resume), "was": .number(25), "now": .number(35)]))
        XCTAssertFalse(try onDisk().contains(resume), "the file has what the owner named")
        // Both named: the second is so already.
        done = try await set(desk, resume, 35)
        XCTAssertFalse(done.changed)
        done = try await set(desk, release, 20)
        XCTAssertEqual([done.also?.was, done.also?.now], [.integer(35), .integer(25)])
        var found = await now()
        XCTAssertEqual(found, [20, 25])

        // One named earlier follows too, and its own naming moves nothing.
        done = try await set(desk, resume, 60)
        XCTAssertNil(done.also)
        done = try await set(desk, release, 30)
        XCTAssertEqual([done.also?.was, done.also?.now], [.integer(60), .integer(35)])
        // The default value is a line where it would be another without one.
        _ = try await set(desk, release, 15)
        done = try await set(desk, resume, 25)
        found = await now()
        XCTAssertEqual(found, [15, 25])
        // One below takes the lower down.
        done = try await set(desk, resume, 12)
        XCTAssertEqual([done.also?.was, done.also?.now], [.integer(15), .integer(7)])
        // Back to its default, which goes by the lower.
        done = try await set(desk, release, 40)
        _ = try await set(desk, resume, 70)
        done = try await set(desk, resume, nil)
        XCTAssertEqual([done.was, done.now], [.integer(70), .integer(45)])
        _ = try await set(desk, release, nil)
        found = await now()
        XCTAssertEqual(found, [20, 25])
        XCTAssertFalse(try onDisk().contains("sleep."))
    }

    /// The state the trial left: the lower at its default, the upper with a
    /// line of its own.
    func testTheSameLowerNamedAgainTakesTheUpperAlong() async throws {
        try edit("\(resume) = 35\n")
        let desk = desk()
        let done = try await set(desk, release, 20)
        XCTAssertTrue(done.changed)
        XCTAssertEqual([done.was, done.now, done.also?.was, done.also?.now].map { $0?.literal }, ["20", "20", "35", "25"])
        let journal = await desk.journal
        XCTAssertEqual(journal.changes.last?.key, resume)
        XCTAssertNil(journal.changes.last?.now)
    }

    func testTheOtherTermGoesNoFurtherThanItHasTo() async throws {
        let desk = desk()
        func now() async -> [Int] {
            let values = await desk.values
            return [values[.leaseTerm], values[.leaseLongest]]
        }
        var done = try await set(desk, longest, 60)
        XCTAssertEqual([done.also?.was, done.also?.now], [.integer(240), .integer(60)])
        done = try await set(desk, term, 30)
        XCTAssertNil(done.also)
        // Not to its default of a day: the owner set a limit.
        done = try await set(desk, term, 90)
        XCTAssertEqual([done.also?.was, done.also?.now], [.integer(60), .integer(90)])
        done = try await set(desk, term, nil)
        var found = await now()
        XCTAssertEqual(found, [240, 240])
        _ = try await set(desk, longest, nil)
        found = await now()
        XCTAssertEqual(found, [240, 1_440])
        // By what the file says, not by what is in force: the owner may have
        // written the other half a moment ago.
        try edit("\(term) = 60\n\(longest) = 90\n", ago: 0.2)
        done = try await set(desk, term, 80)
        found = await now()
        XCTAssertEqual(found, [80, 90])
    }

    /// Named, a value is the owner's: the other half, moved later, does not
    /// count it anew.
    func testAValueNamedStaysWhereItWasTheOneTheOtherGave() async throws {
        let desk = desk()
        func now(_ keys: String...) async -> [String?] {
            let values = await desk.values
            return keys.map { values.value(of: $0)?.literal }
        }
        // Both in one message, one after the other.
        _ = try await set(desk, longest, 60)
        _ = try await set(desk, term, 90)
        _ = try await set(desk, longest, 180)
        var found = await now(term, longest)
        XCTAssertEqual(found, ["90", "180"])
        // Named just as it was counted.
        _ = try await set(desk, term, nil)
        _ = try await set(desk, longest, 60)
        let same = try await set(desk, term, 60)
        XCTAssertEqual([same.was, same.now], [.integer(60), .integer(60)])
        let again = try await set(desk, term, 60)
        XCTAssertFalse(again.changed)
        _ = try await set(desk, longest, 180)
        found = await now(term, longest)
        XCTAssertEqual(found, ["60", "180"])

        _ = try await set(desk, resume, 15)
        _ = try await set(desk, release, 10)
        _ = try await set(desk, resume, 50)
        found = await now(release, resume)
        XCTAssertEqual(found, ["10", "50"])
    }

    /// «сделать логирование всех изменений» (the owner, 2026-12-26).
    func testAValueNamedOverACountedOneIsInTheJournal() async throws {
        let desk = desk()
        _ = try await set(desk, longest, 60)
        _ = try await set(desk, term, 90)
        let journal = await desk.journal
        let last = try XCTUnwrap(journal.last(of: term))
        XCTAssertEqual([last.was, last.now], [.integer(60), .integer(90)], "it was 60, not the default")
        XCTAssertEqual(journal.last(of: longest)?.now, .integer(90))
    }

    /// A choice of one half is a choice of the other it takes along: older
    /// words undo neither.
    func testOlderWordsDoNotUndoWhatWentAlong() async throws {
        let desk = desk()
        let earlier = clock.now
        clock.pass(60)
        /// By words said `earlier`, as `SettingPermission.words` has it.
        func late(_ key: String, _ value: Int) async throws {
            let author = said()
            _ = try await desk.change(key, to: .integer(value)) { last in
                if case let .session(_, _, _, wordsAt)? = last?.by, earlier < wordsAt { return nil }
                return author
            }
        }
        _ = try await set(desk, release, 40)
        do {
            try await late(resume, 25)
            XCTFail("the release at 40 is undone")
        } catch { XCTAssertEqual(error as? SettingsDesk.Refusal, .ownerWord(resume)) }

        _ = try await set(desk, release, nil)
        let next = self.desk()
        _ = try await next.change(longest, to: .integer(300), by: said())
        do {
            _ = try await next.change(term, to: .integer(400)) { last in last == nil ? .window : nil }
            XCTFail("the longest at 300 is undone")
        } catch { XCTAssertEqual(error as? SettingsDesk.Refusal, .ownerWord(term)) }
        // One that leaves the other half alone asks nothing of it.
        _ = try await next.change(term, to: .integer(200)) { last in last == nil ? .window : nil }
    }

    /// A mistyped line of the other half is the owner's to put right.
    func testAWrongLineOfTheOtherHalfIsNotWrittenOver() async throws {
        try edit("\(resume) = 35\n")
        let desk = desk()
        clock.pass(60)
        try edit("\(resume) = 4o\n")
        do {
            _ = try await desk.change(release, to: .integer(40), by: said())
            XCTFail("put past the one in force")
        } catch {
            XCTAssertEqual(
                error as? SettingsDesk.Refusal, .against(release, other: resume, value: .integer(35), side: .below))
        }
        _ = try await desk.change(release, to: .integer(30), by: said())
        XCTAssertTrue(try onDisk().contains("\(resume) = 4o"))
    }

    func testTheJournalSaysWhatWentAlong() async throws {
        let desk = desk()
        _ = try await set(desk, release, 30)
        clock.pass(60)
        try edit("\(release) = 50\n")
        await desk.look()
        let journal = await desk.journal
        XCTAssertEqual(journal.changes.map(\.key), [release, release])
        XCTAssertEqual(journal.changes.map(\.also?.now), [.integer(35), .integer(55)])
        XCTAssertEqual(journal.changes.last?.by, .file)
        XCTAssertEqual(SettingsJournal(data: data).changes, journal.changes, "read as written")
        let next = await self.desk().journal
        XCTAssertEqual(next.changes.count, 2, "a start notes nothing twice")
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
