import Foundation
import XCTest

@testable import SaqlumeCore

/// When a place counts as held for nothing (task 552).
final class PlaceWatchTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)
    private static let landing = QueueKey.project(root: "/p", name: "landing")

    private var watch = PlaceWatch()
    private var now = PlaceWatchTests.start
    private var wanted: TimeInterval = 0

    // MARK: - Heavy runs

    func testAnIdleRunIsNamedAtHalfAnHour() {
        XCTAssertEqual(go(29.5, asking: 0.15), [])
        XCTAssertEqual(go(0.5, asking: 0.15), ["t"])
        XCTAssertEqual(go(1, asking: 0.15), ["t"], "named till it is told")
    }

    /// What it asks, not what it gets, and for the last ten minutes only.
    func testARunIsIdleByWhatItAskedForTenMinutes() {
        XCTAssertEqual(go(40, asking: 0.6), [])
        XCTAssertEqual(go(9, asking: 0), ["t"], "nine idle minutes of ten are 0.06 of a core")
        XCTAssertEqual(go(3, asking: 4), [])
        XCTAssertEqual(go(8, asking: 0), [], "two busy minutes are still in the window")
        XCTAssertEqual(go(2, asking: 0), ["t"])
    }

    /// A new helper has the time of the hold and none of the measures.
    func testARunBackAtANewHelperIsMeasuredForTenMinutesFirst() {
        XCTAssertEqual(go(9.5, asking: 0, heldFor: 60), [])
        XCTAssertEqual(go(0.5, asking: 0, heldFor: 60), ["t"])
    }

    func testARunNotMeasuredIsNotNamed() {
        for _ in 0..<80 {
            now += 30
            XCTAssertEqual(watch.look(at: [place(wanted: nil)], now: now), [])
        }
    }

    // MARK: - Who waits, and what goes

    func testNobodyIsNamedWithNoOneToTakeThePlace() {
        _ = go(40, asking: 0, waiting: 0)
        XCTAssertEqual(go(0.5, asking: 0, waiting: 0), [])
        XCTAssertEqual(go(0.5, asking: 0, waiting: 1), ["t"])
        XCTAssertEqual(go(0.5, asking: 0, isGoing: false), [])
    }

    /// A run that stood takes a place anew: its half hour begins anew too.
    func testTheTimeBeforeAPauseDoesNotCount() {
        XCTAssertEqual(go(29, asking: 0), [])
        let again = now
        XCTAssertEqual(go(29, asking: 0, since: again), [])
        XCTAssertEqual(go(1.5, asking: 0, since: again), ["t"])
    }

    func testTheSleepOfTheMachineDoesNotCount() {
        XCTAssertEqual(go(20, asking: 0), [])
        now += 8 * 3_600
        XCTAssertEqual(go(9.5, asking: 0), [])
        XCTAssertEqual(go(1, asking: 0), ["t"])
    }

    /// The sleep takes no processor and must not thin what the run asked for,
    /// wherever in the half minute between two points it falls.
    func testAShortSleepDoesNotMakeABusyRunIdle() {
        for sleep in [61.0, 65, 85, 120] {
            watch = PlaceWatch()
            now = Self.start
            wanted = 0
            XCTAssertEqual(go(40, asking: 0.51), [])
            now += sleep
            XCTAssertEqual(watch.look(at: [place(wanted: wanted)], now: now), [], "\(sleep)")
            XCTAssertEqual(go(12, asking: 0.51), [], "\(sleep)")
        }
    }

    // MARK: - Queues of projects

    func testAQueuesPlaceIsNamedWhateverItAsks() {
        XCTAssertEqual(go(29.5, asking: 8, in: Self.landing), [])
        XCTAssertEqual(go(0.5, asking: 8, in: Self.landing), ["t"])
    }

    /// The wait for a place of a run counts neither here nor at a new helper,
    /// which hears another time of the same hold from the wrapper.
    func testTheWaitInsideDoesNotCountAcrossHelpers() {
        XCTAssertEqual(go(25, asking: 0, in: Self.landing, inside: true), [])
        let held = Self.start - 1
        watch = PlaceWatch(watch.saved)
        XCTAssertEqual(go(29, asking: 0, in: Self.landing, since: held), [])
        XCTAssertEqual(go(1.5, asking: 0, in: Self.landing, since: held), ["t"])
    }

    /// The time before a restart is not lost.
    func testAPlaceHeldAcrossARestartIsNamedInTime() {
        XCTAssertEqual(go(25, asking: 0, in: Self.landing), [])
        watch = PlaceWatch(watch.saved)
        XCTAssertEqual(go(4, asking: 0, in: Self.landing), [])
        XCTAssertEqual(go(1, asking: 0, in: Self.landing), ["t"])
    }

    // MARK: - What is kept

    func testWordsThatMayHaveGoneAreSaidAtANewHelper() {
        _ = go(1, asking: 0)
        XCTAssertEqual(watch.saved, [:], "a place there is nothing to say of is not kept")
        let note = SessionNote(text: "w", holder: "claude a", process: nil)
        for (words, back) in [
            (PlaceWatch.Words.boxed(note), PlaceWatch.Words.boxed(note)), (.sending, .said), (.said, .said),
        ] {
            watch.set(words, of: "t")
            XCTAssertEqual(PlaceWatch(watch.saved).words(of: "t"), back)
        }
        now += 25 * 3_600
        _ = watch.look(at: [], now: now)
        XCTAssertEqual(watch.saved, [:], "a place nobody showed for a day is kept")
    }

    /// A weekend asleep: the place is held still, and was told of.
    func testAPlaceToldOfIsNotForgottenOverALongSleep() {
        XCTAssertEqual(go(31, asking: 0, in: Self.landing), ["t"])
        watch.set(.said, of: "t")
        now += 60 * 3_600
        _ = go(1, asking: 0, in: Self.landing)
        XCTAssertEqual(watch.words(of: "t"), .said)
    }

    // MARK: - Places of the queues

    func testWhoWaitsInsideIsFoundByTheTokenAndTheProcess() {
        let holder = entry("h", state: .holding(place: 1, since: Self.start), root: 10)
        func inside(_ waiter: LoadEntry) -> Bool? {
            PlaceWatch.places(
                in: [
                    Self.landing: LoadWatched(holders: [holder], waiting: [], wouldGo: 2),
                    .runs: LoadWatched(holders: [], waiting: [waiter], wouldGo: 1),
                ], wanted: ["h": 5]).first?.waitsInside
        }
        XCTAssertEqual(inside(entry("w", within: ["h"], ancestry: [20, 10])), true)
        XCTAssertEqual(inside(entry("w", within: ["h"], ancestry: [20])), false)
        XCTAssertEqual(inside(entry("w", within: [], ancestry: [10])), false)
    }

    func testAPlaceIsReadFromItsEntry() {
        var stopped = entry("s", state: .holding(place: 2, since: Self.start), root: 11)
        stopped.stops = 1
        let places = PlaceWatch.places(
            in: [.runs: LoadWatched(
                holders: [
                    entry("h", state: .holding(place: 1, since: Self.start), root: 10), stopped,
                    entry("g", state: .granted(place: 3, at: Self.start), root: 12),
                ], waiting: [], wouldGo: 3)], wanted: ["h": 5])
        XCTAssertEqual(places.map(\.token), ["h", "s"], "a place not locked yet is held by nobody")
        XCTAssertEqual(places.map(\.isGoing), [true, false])
        XCTAssertEqual(places.map(\.waiting), [3, 3])
        XCTAssertEqual(places.map(\.wanted), [5, nil])
    }

    func testAPlaceWhoseCommandWaitsForTheOwnerIsNotWatched() {
        let state = LoadEntryState.holding(place: 1, since: Self.start)
        let asks = LoadEntry(
            token: "o", connection: LoadConnection(1), ask: LoadAsk(label: "o", waitsOwner: true), since: Self.start,
            seq: 0, turn: LoadTurn(at: Self.start, seq: 0), state: state)
        let places = PlaceWatch.places(
            in: [Self.landing: LoadWatched(holders: [asks, entry("h", state: state)], waiting: [], wouldGo: 1)],
            wanted: [:])
        XCTAssertEqual(places.map(\.token), ["h"])
    }

    // MARK: - Parts

    /// [minutes] of looks, one in thirty seconds; the tokens the last named.
    private func go(
        _ minutes: Double, asking cores: Double, in queue: QueueKey = .runs, since: Date? = nil,
        heldFor: Double = 0, waiting: Int = 1, isGoing: Bool = true, inside: Bool = false
    ) -> [String] {
        var named: [String] = []
        if watch == PlaceWatch() {
            _ = watch.look(at: [place(queue, since: since ?? Self.start - heldFor * 60, wanted: wanted)], now: now)
        }
        for _ in 0..<Int(minutes * 2) {
            now += 30
            wanted += cores * 30
            named = watch.look(
                at: [place(
                    queue, since: since ?? Self.start - heldFor * 60, waiting: waiting, isGoing: isGoing,
                    inside: inside, wanted: wanted)], now: now).map(\.token)
        }
        return named
    }

    private func place(
        _ queue: QueueKey = .runs, since: Date = PlaceWatchTests.start, waiting: Int = 1, isGoing: Bool = true,
        inside: Bool = false, wanted: TimeInterval?
    ) -> WatchedPlace {
        WatchedPlace(
            token: "t", queue: queue, heldSince: since, command: ["x"], label: "x", session: nil, thread: nil,
            isGoing: isGoing, waiting: waiting, waitsInside: inside, wanted: wanted)
    }

    private func entry(
        _ token: String, state: LoadEntryState = .waiting, root: Int32 = 1, within: [String] = [],
        ancestry: [Int32] = []
    ) -> LoadEntry {
        func process(_ pid: Int32) -> ProcessIdentity { ProcessIdentity(pid: pid, startTime: 1, uid: 501) }
        return LoadEntry(
            token: token, connection: LoadConnection(1),
            ask: LoadAsk(label: token, root: process(root), within: within, ancestry: ancestry.map(process)),
            since: Self.start, seq: 0, turn: LoadTurn(at: Self.start, seq: 0), state: state)
    }
}

/// The words themselves (task 552).
final class PlaceNoticesTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 2_000_000_000)

    /// Typed into a console, they must not pass for the owner's.
    func testTheWordsAreTheWindowsInOneLine() {
        for language in [AppLanguage.Resolved.en, .ru] {
            for queue in [QueueKey.runs, .project(root: "/p", name: "landing")] {
                let text = PlaceNotices.text(place(queue, ["sh", "-c", "a\nb\u{1b}[31m\r\nc"]), at: since + 2_520, in: language)
                XCTAssertTrue(LiveHelperDaemon.isWindowsLine(text), text)
                XCTAssertNil(text.rangeOfCharacter(from: .controlCharacters.union(.newlines)), text)
                XCTAssertTrue(text.contains("`sh -c a b [31m c`"), text)
                XCTAssertTrue(text.contains(LiveHelperDaemon.leaseClock(since)), text)
                XCTAssertTrue(text.contains("42"), text)
                XCTAssertTrue(text.contains(": 5"), text)
                XCTAssertEqual(text.contains("landing"), queue != .runs)
            }
        }
    }

    func testACommandNotGivenIsItsLabelAndALongOneIsCut() {
        XCTAssertTrue(PlaceNotices.text(place(.runs, []), at: since, in: .en).contains("`label`"))
        let long = PlaceNotices.text(place(.runs, [String(repeating: "x", count: 200)]), at: since, in: .en)
        XCTAssertTrue(long.contains("`\(String(repeating: "x", count: 80))`"), long)
    }

    private func place(_ queue: QueueKey, _ command: [String]) -> WatchedPlace {
        WatchedPlace(
            token: "t", queue: queue, heldSince: since, command: command, label: "label", session: nil, thread: nil,
            isGoing: true, waiting: 5, waitsInside: false, wanted: nil)
    }
}
