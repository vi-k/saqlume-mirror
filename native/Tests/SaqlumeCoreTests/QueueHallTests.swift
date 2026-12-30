import Foundation
import XCTest

@testable import SaqlumeCore

/// The hall with the desk of the machine's runs among those of the projects'
/// queues (task 548): what it does for all of them, and what for one kind.
final class QueueHallTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let project = testTemporaryRoot + "/queue-hall-" + UUID().uuidString.prefix(8).lowercased()
    private static let landing = QueueKey.project(root: project, name: "landing")

    private var root: URL!
    private var runs: LoadDesk!
    private var hall: QueueHall!
    private var told: Told!
    private var clock: Clock!
    private var nextConnection: UInt64 = 0

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hall-\(UUID().uuidString)")
        let store = QueueStore(data: root)
        try store.write(try XCTUnwrap(QueueDescription(
            project: Self.project, name: "landing", places: 1, purpose: "for the case",
            allowed: .init(words: "yes", at: Self.now, session: nil))))
        let clock = Clock()
        self.clock = clock
        runs = LoadDesk(
            files: DirectoryLoadPlaceFiles(directory: runPlaces.path), stateDirectory: root, places: 1,
            clock: { clock.now() }, settled: true)
        hall = QueueHall(
            store: store, placesRoot: root.appendingPathComponent("places").path, runs: runs,
            clock: { clock.now() }, describe: QueueFile.bare)
        told = Told()
    }

    override func tearDown() async throws {
        await hall.stop()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(atPath: Self.project)
    }

    private var runPlaces: URL { root.appendingPathComponent("check-slots") }

    // MARK: - Which queues

    func testTheRunsAreAQueueOfTheHallAndOfNoProject() async throws {
        let all = await hall.all, projects = await hall.projects
        XCTAssertEqual(Set(all.keys), [.runs, Self.landing])
        XCTAssertEqual(Set(projects.keys), [Self.landing])
        XCTAssertTrue(all[.runs] === runs)
        let found = await hall.desk(.runs)
        XCTAssertTrue(found === runs)

        // Taking a project's queues away, and sweeping its branches', leaves
        // the runs.
        try await ready()
        let changed = await hall.change(project: Self.project, name: "landing", to: nil)
        XCTAssertEqual(changed, .done)
        let landings = await hall.changeLanding(project: Self.project, to: nil)
        XCTAssertEqual(landings, .done)
        await hall.cycle()
        let left = await hall.all
        XCTAssertEqual(Set(left.keys), [.runs])
        let none = await hall.projects
        XCTAssertTrue(none.isEmpty)
    }

    // MARK: - What the project says

    private func said() -> QueueFile.Contents? {
        guard case let .contents(said) = QueueFile.read(Self.project) else { return nil }
        return said
    }

    private func queue(_ places: Int, project: String = QueueHallTests.project) throws -> QueueDescription {
        try XCTUnwrap(QueueDescription(
            project: project, name: "landing", places: places, purpose: "for the case",
            allowed: .init(words: "yes", at: Self.now, session: nil)))
    }

    /// The description is written first, and goes back when the permission is
    /// not written; when it is not written itself, nothing is.
    func testAQueueHalfWrittenIsLeftAsItWas() async throws {
        try await ready()
        let store = QueueStore(data: root)
        let was = try queue(1), wanted = try queue(3)
        let folder = store.folder(project: Self.project, name: "landing").path
        chmod(folder, 0o500)
        let unallowed = await hall.change(project: Self.project, name: "landing", to: wanted)
        chmod(folder, 0o700)
        guard case .failed = unallowed else { return XCTFail("\(unallowed)") }
        XCTAssertEqual(said()?.queue("landing")?.places, 1)
        XCTAssertEqual(store.read(project: Self.project, name: "landing"), .queue(was))

        chmod(SaqlumeFolder.home(Self.project), 0o500)
        let undescribed = await hall.change(project: Self.project, name: "landing", to: wanted)
        chmod(SaqlumeFolder.home(Self.project), 0o700)
        guard case .failed = undescribed else { return XCTFail("\(undescribed)") }
        XCTAssertEqual(store.permission(project: Self.project, name: "landing"), was)

        let changed = await hall.change(project: Self.project, name: "landing", to: wanted)
        XCTAssertEqual(changed, .done)
        XCTAssertEqual(said()?.queue("landing")?.places, 3)
        XCTAssertEqual(store.read(project: Self.project, name: "landing"), .queue(wanted))
    }

    /// A queue the project says another thing of is shown as it was allowed;
    /// one it says nothing of is not, while nobody stands there; and it is
    /// back with the description.
    func testAQueueIsShownWhileTheProjectSaysSomethingOfIt() async throws {
        try QueueFile.make(.queue(name: "landing", QueueFile.Queue(name: "landing", places: 5, purpose: "wider")), in: Self.project)
        let changed = await hall.ownQueues().map(\.queue.places)
        XCTAssertEqual(changed, [1])
        try QueueFile.make(.queue(name: "landing", nil), in: Self.project)
        let gone = await hall.ownQueues()
        XCTAssertTrue(gone.isEmpty)
        try QueueFile.make(.queue(name: "landing", QueueFile.Queue(name: "landing", places: 1, purpose: "for the case")), in: Self.project)
        let back = await hall.ownQueues(of: Self.project).map(\.queue.name)
        XCTAssertEqual(back, ["landing"])
    }

    // MARK: - What is told

    /// A place taken past the desk is found before anybody listens, by the
    /// rules set as the helper starts: that is no change to hear of later.
    func testWhatTheRunsAreIsToldAsTheHallIsWatched() async throws {
        try FileManager.default.createDirectory(at: runPlaces, withIntermediateDirectories: true)
        let held = open(runPlaces.appendingPathComponent("1").path, O_RDWR | O_CREAT, 0o600)
        defer { close(held) }
        XCTAssertEqual(flock(held, LOCK_EX | LOCK_NB), 0)
        await hall.setTerms(LoadTerms())
        await runs.poll()
        await watch()
        let first = await told.runs
        XCTAssertEqual(first.map { $0.outside.map(\.place) }, [[1]])
    }

    func testAChangeOfOneKindIsNotToldOfTheOther() async throws {
        await watch()
        try await runs.setHeld(true)
        try await eventually { await self.told.runs.last?.held == true }
        var queues = await told.queues
        XCTAssertEqual(queues.map { $0.map(\.desk.held) }, [[false]])

        let before = await told.runs.count
        try await hall.desk(Self.landing)?.setHeld(true)
        try await eventually { await self.told.queues.count == 2 }
        queues = await told.queues
        XCTAssertEqual(queues.last?.map(\.desk.held), [true])
        let after = await told.runs.count
        XCTAssertEqual(after, before)

        await hall.stop()
        try await runs.setHeld(false)
        try await Task.sleep(for: .milliseconds(100))
        let stopped = await told.runs.count
        XCTAssertEqual(stopped, before)
    }

    // MARK: - Circles

    /// The desk gave the run its place, and names whose it is: the script the
    /// holder keeps it for, not the holder, which is beside the script's
    /// commands and above none of them.
    func testTheRootOfARunOwnsItsPlace() async throws {
        try await ready()
        let script = process(10), holder = process(11), wrapper = process(12)
        let run = try await granted(LoadAsk(label: "run", root: script, keeper: holder), in: .runs)
        let command = process(20), check = process(21)
        let place = try await granted(LoadAsk(label: "land", root: command, keeper: command), in: Self.landing)

        // In the run its command waits for the queue, and in the queue the
        // command waits for a run's place.
        let inner = await take(
            LoadAsk(label: "inner", root: wrapper, keeper: wrapper, within: [run], ancestry: [script]),
            in: Self.landing)
        guard case .queued = inner else { return XCTFail("\(inner)") }
        await hall.unwind()
        var waiting = await hall.desk(Self.landing)?.state().waiting.count
        XCTAssertEqual(waiting, 1, "no circle yet")
        clock.advance(1)
        _ = await take(
            LoadAsk(label: "check", root: check, keeper: check, within: [place], ancestry: [command]), in: .runs)
        await hall.unwind()
        let runsWaiting = await runs.state().waiting.count
        waiting = await hall.desk(Self.landing)?.state().waiting.count
        XCTAssertEqual(runsWaiting, 0, "the last to come goes at once")
        XCTAssertEqual(waiting, 1)
    }

    /// One the owner keeps from going waits for the owner, not for a place: it
    /// closes no circle and stays where it stands.
    func testARunTheOwnerKeepsIsOfNoCircle() async throws {
        for kept in [true, false] {
            try? FileManager.default.removeItem(at: root)
            try setUpWithError()
            try await ready()
            let script = process(10), wrapper = process(12), command = process(20), step = process(21)
            let run = try await granted(LoadAsk(label: "run", root: script, keeper: script), in: .runs)
            let place = try await granted(LoadAsk(label: "land", root: command, keeper: command), in: Self.landing)
            let routine = LoadRoutine(
                project: Self.project, key: try XCTUnwrap(RoutineKey("night")), title: "Night", run: "night-1")
            _ = await take(
                LoadAsk(
                    label: "step", root: step, routine: routine, pauses: true, keeper: step, within: [place],
                    ancestry: [command]),
                in: .runs, word: kept ? LoadRunWord(reasons: [.owner]) : LoadRunWord())
            _ = await take(
                LoadAsk(label: "inner", root: wrapper, keeper: wrapper, within: [run], ancestry: [script]),
                in: Self.landing)
            await hall.unwind()
            // The desk shows one that is kept apart from those who wait.
            let steps = await runs.standings().waiting.count
            let inners = await hall.desk(Self.landing)?.standings().waiting.count ?? 0
            XCTAssertEqual(steps + inners, kept ? 2 : 1)
        }
    }

    // MARK: - Whose a place is

    /// What a queue's file says goes before what the desk knows, and one whose
    /// command is not written yet is nobody's.
    func testAFileOfAPlaceNamesItsOwnerBeforeTheDesk() async throws {
        try await ready()
        let wrapper = process(10), command = process(11)
        let token = try await granted(LoadAsk(label: "land", root: wrapper, keeper: wrapper), in: Self.landing)
        let desk = await hall.desk(Self.landing)
        let files = hall.files(project: Self.project, name: "landing")

        var standings = await desk?.standings(owners: true)
        XCTAssertEqual(standings?.owners, [1: LoadPlaceOwner(token: token, process: wrapper)])
        guard case let .locked(lock) = files.take(1, label: "land", token: token) else { return XCTFail("no place") }
        standings = await desk?.standings(owners: true)
        XCTAssertEqual(standings?.owners, [:])
        XCTAssertTrue(lock.runs(command))
        standings = await desk?.standings(owners: true)
        XCTAssertEqual(standings?.owners, [1: LoadPlaceOwner(token: token, process: command)])
        XCTAssertEqual(standings?.unnamed, [])
        let unasked = await desk?.standings()
        XCTAssertEqual(unasked?.owners, [:])
        lock.letGo()
    }

    // MARK: - Parts

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var moment = QueueHallTests.now
        func now() -> Date { lock.withLock { moment } }
        func advance(_ seconds: TimeInterval) { lock.withLock { moment += seconds } }
    }

    private actor Told {
        private(set) var runs: [LoadDeskState] = []
        private(set) var queues: [[ProjectQueueState]] = []
        func hear(_ state: LoadDeskState) { runs.append(state) }
        func hear(_ states: [ProjectQueueState]) { queues.append(states) }
    }

    private func watch() async {
        let told = told!
        await hall.watch({ _ in }, runs: { await told.hear($0) }, show: { await told.hear($0) })
    }

    /// Past the first seconds of a new helper, when nobody is given a place.
    private func ready() async throws {
        await hall.cycle()
        clock.advance(LoadBook.grace + 1)
        await hall.cycle()
    }

    private func process(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: UInt64(pid), uid: getuid())
    }

    private func take(_ ask: LoadAsk, in key: QueueKey, word: LoadRunWord? = nil) async -> LoadAnswer? {
        nextConnection += 1
        guard let desk = await hall.desk(key),
              case let .taken(answer, _) = await hall.take(
                  LoadTake(ask: ask, word: word), in: key, desk: desk, connection: LoadConnection(nextConnection))
        else { return nil }
        return answer
    }

    private func granted(_ ask: LoadAsk, in key: QueueKey) async throws -> String {
        guard case let .granted(given)? = await take(ask, in: key) else {
            XCTFail("no place in \(key)")
            throw CancellationError()
        }
        return given.token
    }

    private func eventually(_ line: UInt = #line, _ ready: () async -> Bool) async throws {
        for _ in 0..<300 {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("not in time", line: line)
    }
}
