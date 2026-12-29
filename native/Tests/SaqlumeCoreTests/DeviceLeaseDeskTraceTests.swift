import XCTest

@testable import SaqlumeCore

/// The lease model's traces (`tool/lease_model/traces.jsonl`) replayed on
/// `DeviceLeaseDesk`, with its SQLite store, its timer and its cycle.
///
/// `DeviceLeaseTraceTests` makes each step on a bare book, as the desk would
/// call it; here the desk itself is called. A session's step is the desk's
/// call; `timer` lets the desk's own timer wake, if it sleeps until a time
/// already come; `notice` is the cycle's `tick()`; `restart` is a new desk on
/// the same database and its `load()`. A `take_device` that lands (`land`) is
/// given the id it was named by before the cycle's rekey, and the desk must
/// hold it for the id the model resolved: the desk's memory of the id each
/// process goes by is the model's `renamed`. A session's ids are its
/// process's: the model names them by the session's letter and a count of
/// its `/clear` (`a1`, `a2`), and the replay gives each letter a process
/// (task 179). Every call of a session is made by the id it is
/// named by (`as`); the desk is told the other id of its process before the
/// rekey (`mates`), as the helper asks its registry, and must take the call
/// under the id the model does (`who`, the model's `Own`). A write the model let fail fails in the store
/// too: the desk's call throws, with its outcome when the call is about one
/// phone (`DeviceLeaseUnsaved`), and its next writes must catch up as the
/// model's do. After every step the desk's book must be the model's, and
/// SQLite the model's SQLite.
///
/// The model counts gone holders from the start (its header says it allows
/// more than the code), the desk only `goneGrace` after it began. So a trace's
/// first desk begins `goneGrace` before the trace's clock, and after a restart
/// the traces have no cycle that would count one so early (`CountsNobodyYet`
/// in `Trace.tla`): a desk begun again begins now, and waits for the waiters
/// it took up as long as the model does.
final class DeviceLeaseDeskTraceTests: XCTestCase {
    /// What the traces must reach on the desk, or the replay holds for want
    /// of a case.
    private static let reached = [
        "land: handed on", "timer: woke", "notice", "restart", "rekey: moved",
        "not saved", "restart: SQLite behind", "take: as its other id", "drop: as its other id",
        "restart: a queue", "restart: a queue SQLite is behind on", "notice: a waiter found",
        "a phone waits for its first waiter",
    ]

    func testTheModelsTracesReplayOnTheDesk() async throws {
        let file = try LeaseTraceFile.read()
        var counts: [String: Int] = [:]
        for (number, states) in file.traces.enumerated() {
            if let failure = try await Self.replay(states, step: file.step, counts: &counts) {
                return XCTFail("trace \(number) (line \(number + 2)): \(failure)")
            }
        }
        let missing = Self.reached.filter { (counts[$0] ?? 0) == 0 }
        XCTAssertEqual(
            missing, [], "never reached; reached: \(counts.sorted { $0.key < $1.key })")
    }

    /// A waiter a restart took up queues for another phone before the cycle
    /// finds it: one waiter at two phones, waited for at both. The walks
    /// below are the model's, too rare for `traces.jsonl` to have them.
    func testAWaiterTakenUpQueuesAnewBeforeTheCycleFindsIt() async throws {
        try await replay(
            Self.waits + [
                #"{"step": {"act": "restart"}}"#,
                #"{"step": {"act": "take", "queue": true, "term": 10, "d": "d2", "as": "b1", "who": "b1", "mates": []}, "queue": {"d1": [["b1", 40]], "d2": [["b1", 40]]}}"#,
                #"{"step": {"act": "drop", "d": "d2", "as": "c1", "who": "c1", "mates": []}, "lease": {"d1": ["a1", 30, false, 90]}}"#,
                #"{"step": {"act": "notice"}, "lease": {"d1": ["a1", 30, false, 90], "d2": ["b1", 10, true, 70]}, "queue": {"d1": [["b1", 40]]}}"#,
            ])
    }

    /// The same waiter, its process gone before the first cycle, after a
    /// `/clear` and a call that came late under the id before it.
    func testAWaiterTakenUpEndsBeforeTheCycleFindsIt() async throws {
        try await replay(
            Self.waits + [
                #"{"step": {"act": "restart"}}"#,
                #"{"step": {"act": "ask", "who": "b1", "d": "d2"}}"#,
                #"{"step": {"act": "clear", "who": "b1"}, "live": ["Owner", "a1", "b1", "b2", "c1"]}"#,
                #"{"step": {"act": "rekey", "old": "b1", "new": "b2"}, "live": ["Owner", "a1", "b2", "c1"], "queue": {"d1": [["b2", 40]]}}"#,
                #"{"step": {"act": "land", "queue": true, "term": 10, "d": "d2", "as": "b1", "resolved": "b2", "who": "b2", "mates": []}, "queue": {"d1": [["b2", 40]], "d2": [["b2", 40]]}}"#,
                #"{"step": {"act": "drop", "d": "d2", "as": "c1", "who": "c1", "mates": []}, "lease": {"d1": ["a1", 30, false, 90]}}"#,
                #"{"step": {"act": "die", "who": "b2"}, "live": ["Owner", "a1", "c1"]}"#,
                #"{"step": {"act": "notice"}}"#,
            ] + Array(repeating: #"{"step": {"act": "tick"}}"#, count: 5) + [
                #"{"step": {"act": "timer"}, "queue": {}}"#
            ])
    }

    /// The process ended before the restart, and its rekey comes after it.
    func testAWaiterTakenUpHadEndedBeforeItsRekey() async throws {
        try await replay(
            Self.waits + [
                #"{"step": {"act": "clear", "who": "b1"}, "live": ["Owner", "a1", "b1", "b2", "c1"]}"#,
                #"{"step": {"act": "die", "who": "b2"}, "live": ["Owner", "a1", "c1"]}"#,
                #"{"step": {"act": "restart"}}"#,
                #"{"step": {"act": "rekey", "old": "b1", "new": "b2"}, "queue": {"d1": [["b2", 40]]}}"#,
                #"{"step": {"act": "notice"}}"#,
            ] + Array(repeating: #"{"step": {"act": "tick"}}"#, count: 5) + [
                #"{"step": {"act": "timer"}, "queue": {}}"#
            ])
    }

    /// A lease extended without its write while `b1` waits, so that both have
    /// one limit, and the time of both gone: the model sees no lag any more,
    /// and no row was written. The cycle clears it.
    func testAnUnwrittenLeaseRunsOut() async throws {
        try await replay(
            Self.waits + [
                #"{"step": {"act": "take", "queue": false, "term": 2, "d": "d1", "as": "a1", "who": "a1", "mates": []}, "lease": {"d1": ["a1", 2, false, 90], "d2": ["c1", 30, false, 90]}}"#,
                #"{"step": {"act": "tick"}}"#,
                #"{"step": {"act": "take", "queue": false, "term": 2, "d": "d1", "as": "a1", "who": "a1", "mates": []}, "lease": {"d1": ["a1", 3, false, 90], "d2": ["c1", 30, false, 90]}, "lag": {"d1": {"lease": ["a1", 2, false, 90], "queue": [["b1", 40]]}}}"#,
                #"{"step": {"act": "tick"}}"#,
                #"{"step": {"act": "tick"}, "lag": {}}"#,
                #"{"step": {"act": "notice"}, "lease": {"d1": ["b1", 13, true, 73], "d2": ["c1", 30, false, 90]}, "queue": {}}"#,
            ])
    }

    private static let first =
        #"{"step": {"act": "init"}, "live": ["Owner", "a1", "b1", "c1"], "lease": {}, "queue": {}, "handover": {}, "gone": {}, "lag": {}}"#

    /// `b1` waits for `d1`, and both phones are held.
    private static let waits = [
        first,
        #"{"step": {"act": "take", "queue": false, "term": 30, "d": "d1", "as": "a1", "who": "a1", "mates": []}, "lease": {"d1": ["a1", 30, false, 90]}}"#,
        #"{"step": {"act": "take", "queue": false, "term": 30, "d": "d2", "as": "c1", "who": "c1", "mates": []}, "lease": {"d1": ["a1", 30, false, 90], "d2": ["c1", 30, false, 90]}}"#,
        #"{"step": {"act": "take", "queue": true, "term": 10, "d": "d1", "as": "b1", "who": "b1", "mates": []}, "queue": {"d1": [["b1", 40]]}}"#,
    ]

    /// Replays a walk written as `traces.jsonl` writes one, a state a line.
    private func replay(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        let states = try lines.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any], $0)
        }
        var counts: [String: Int] = [:]
        if let failure = try await Self.replay(states, step: 60, counts: &counts) {
            XCTFail(failure, file: file, line: line)
        }
    }

    /// Replays one walk on a desk with a SQLite of its own; nil if it held.
    private static func replay(
        _ states: [[String: Any]], step: TimeInterval, counts: inout [String: Int]
    ) async throws -> String? {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-lease-trace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()

        let replay = DeskTraceReplay(
            step: step, store: FailingLeaseStore(SQLiteDeviceLeaseStore(connection: connection)))
        let failure = try await replay.run(states, counts: &counts)
        await connection.close()
        return failure
    }
}

/// One trace replayed on a desk, with the clock, liveness and timer it runs on.
private final class DeskTraceReplay {
    static let start = Date(timeIntervalSince1970: 1_000_000)

    let step: TimeInterval
    let store: FailingLeaseStore
    let clock = TraceClock(DeskTraceReplay.start)
    let live = TraceLive()
    let mates = TraceMates()
    var sleeper = TraceSleeper()
    var desk: DeviceLeaseDesk
    /// The timer's turns this desk took, all of them let by the replay.
    var turns = 0
    var model = LeaseTraceModel()
    var times = LeaseTraceTimes()
    /// The phones a write was refused for and no row was seen written since.
    /// The model's `lagging` forgets one whose leases, the book's and
    /// SQLite's, both ran out: with no time left they are the same to it.
    var behind: Set<String> = []
    /// The processes, by their letter, that ended before the last restart or
    /// end before the first cycle after it (`knowFromHere`).
    var doomed: Set<Character> = []
    var trail: [String] = []

    init(step: TimeInterval, store: FailingLeaseStore) {
        self.step = step
        self.store = store
        desk = Self.desk(
            store: store, clock: clock, live: live, mates: mates, sleeper: sleeper,
            ago: DeviceLeaseBook.goneGrace)
    }

    /// A desk that began `ago` before the clock's now.
    private static func desk(
        store: FailingLeaseStore, clock: TraceClock, live: TraceLive, mates: TraceMates,
        sleeper: TraceSleeper, ago: TimeInterval
    ) -> DeviceLeaseDesk {
        let now = clock.now
        clock.set(now.addingTimeInterval(-ago))
        defer { clock.set(now) }
        return DeviceLeaseDesk(
            store: store, clock: { clock.now }, isLive: { live.isLive($0) },
            oneCaller: { mates.oneCaller($0, $1) },
            isRunning: { live.runs($0) },
            sleeper: { try await sleeper.sleep($0) })
    }

    /// Nil if the desk and its store were the model's after every step, else
    /// where they were not.
    func run(_ states: [[String: Any]], counts: inout [String: Int]) async throws -> String? {
        for (index, state) in states.enumerated() {
            let label = state["step"] as? [String: Any] ?? [:]
            let act = label["act"] as? String ?? "?"
            if act == "restart" { knowFromHere(states[index...]) }
            if index > 0 {
                let ownTurns = await desk.timerTurns
                if ownTurns != turns {
                    return failure(index, label, "the desk's timer woke by itself")
                }
                live.set(model.live)
                // The writes the model let fail in this step: the phones
                // SQLite lags on after it.
                var next = model
                next.enter(state)
                store.fail(next.lagging)
                let note = try await apply(act, label, counts: &counts)
                trail.append("\(index): \(LeaseTraceText.describe(label))\(note)")
                if note.hasPrefix(" !") { return failure(index, label, String(note.dropFirst(2))) }
            }
            model.enter(state)
            let book = await desk.book
            if let told = times.differ(model, book, now: clock.now, step: step, restarted: act == "restart") {
                return failure(index, label, "model: \(told.model)\ndesk:  \(told.code)")
            }
            if book.queues.keys.contains(where: { book.leases[$0] == nil }) {
                counts["a phone waits for its first waiter", default: 0] += 1
            }
            let records = try await store.records()
            let stored = LeaseTraceText.store(records, now: clock.now, step: step)
            if stored != model.store {
                return failure(
                    index, label, "model SQLite: \(model.store)\nSQLite:       \(stored)")
            }
            // A row that was written is the book's, the times of its places
            // included. The cycle writes what no call did.
            behind.formUnion(model.lagging)
            for phone in Set(records.map(\.device)).union(book.records.keys).subtracting(model.lagging) {
                let row = FailingLeaseStore.told(
                    records.first { $0.device == phone } ?? DeviceLeaseRecord(device: phone), known: [])
                let kept = FailingLeaseStore.told(book.record(of: phone), known: [])
                if row == kept {
                    behind.remove(phone)
                } else if !behind.contains(phone) || act == "notice" {
                    return failure(index, label, "SQLite: \(row)\ndesk:   \(kept)")
                }
            }
        }
        return nil
    }

    private func failure(_ index: Int, _ label: [String: Any], _ what: String) -> String {
        """
        step \(index), \(LeaseTraceText.describe(label)):
        \(what)
        \(trail.suffix(12).joined(separator: "\n"))
        """
    }

    /// Makes the trace's step on the desk and says what came of it; a note
    /// starting with « !» is a failure.
    private func apply(_ act: String, _ label: [String: Any], counts: inout [String: Int])
        async throws -> String
    {
        let phone = LeasablePhone(
            key: label["d"] as? String ?? "", platform: .android,
            names: [label["d"] as? String ?? ""], title: nil, connected: true)
        let who = (label["who"] as? String).map(LeaseTraceText.holder)
        mates.set(label["mates"] as? [String] ?? [])
        var note = ""
        do {
            note = try await call(act, label, phone: phone, who: who, counts: &counts)
        } catch let error where Self.refused(error) {
            counts["not saved", default: 0] += 1
            note = "not saved"
        }
        if note.hasPrefix("!") { return " \(note)" }
        counts[act, default: 0] += 1
        return note.isEmpty ? "" : " \(note)"
    }

    /// Whether the desk's call threw for a write the store refused: bare, as
    /// the cycle's calls throw it, or with the call's outcome.
    private static func refused(_ error: any Error) -> Bool {
        error is FailingLeaseStore.Refused
            || (error as? any UnsavedLeaseCall)?.cause is FailingLeaseStore.Refused
    }

    /// The desk's call for the step; throws what the desk threw.
    private func call(
        _ act: String, _ label: [String: Any], phone: LeasablePhone, who: LeaseHolder?,
        counts: inout [String: Int]
    ) async throws -> String {
        var note = ""
        switch act {
        case "take", "land":
            let named = caller(label)
            if let wrong = await calledAs(named, act, label, phone: phone.key, counts: &counts) {
                return wrong
            }
            let term = label["term"] as? Int ?? 0
            note = LeaseTraceText.kind(
                try await desk.take(
                    phone, by: named, process: process(of: named), for: Double(term) * step, apps: nil,
                    queue: label["queue"] as? Bool ?? false))
        case "ask", "die", "clear":
            break
        case "drop":
            let named = caller(label)
            if let wrong = await calledAs(named, act, label, phone: phone.key, counts: &counts) {
                return wrong
            }
            _ = try await desk.drop(device: phone.key, by: named, process: process(of: named))
        case "owner take":
            _ = try await desk.take(
                phone, by: .owner, for: DeviceLeaseBook.defaultTerm, apps: nil, queue: false)
        case "owner drop":
            _ = try await desk.drop(device: phone.key, by: nil)
        case "seize":
            _ = try await desk.seize(device: phone.key, platform: .android)
        case "hand over":
            let target: HandoverTarget = label["to"] as? String == "owner" ? .owner : .queue
            note = LeaseTraceText.kind(try await desk.handOver(device: phone.key, to: target))
        case "timer":
            // The model's timer may come late, never early: the desk's wakes
            // only once the deadline it sleeps until has come.
            guard let armed = await desk.armedDeadline, armed <= clock.now else {
                counts["timer: not due", default: 0] += 1
                return "not due"
            }
            if let failure = await wakeTimer() { return "!\(failure)" }
            counts["timer: woke", default: 0] += 1
            return "woke"
        case "notice":
            // Told before the turn: a turn whose write fails throws.
            if await desk.book.unfound.contains(where: { live.isLive($0.holder) }) {
                counts["notice: a waiter found", default: 0] += 1
            }
            try await desk.tick()
        case "tick":
            clock.set(clock.now.addingTimeInterval(step))
            model.tick()
        case "rekey":
            let old = LeaseTraceText.holder(label["old"] as? String ?? "")
            let moved = try await desk.rekey(
                from: old, to: LeaseTraceText.holder(label["new"] as? String ?? ""),
                process: process(of: old))
            note = moved ? "moved" : "nothing moved"
            if moved { counts["rekey: moved", default: 0] += 1 }
        case "restart":
            if !model.lagging.isEmpty { counts["restart: SQLite behind", default: 0] += 1 }
            if !model.storedQueues.isEmpty { counts["restart: a queue", default: 0] += 1 }
            if !model.storedQueues.isDisjoint(with: model.queuesBehind) {
                counts["restart: a queue SQLite is behind on", default: 0] += 1
            }
            sleeper = TraceSleeper()
            desk = Self.desk(
                store: store, clock: clock, live: live, mates: mates, sleeper: sleeper, ago: 0)
            turns = 0
            try await desk.load()
        default:
            return "!unknown step"
        }
        return note
    }

    /// Nil when the desk takes a call named `named` about `phone` under the
    /// id the model does (`who`), and a landing call's name for the id the
    /// model resolved it to; else a failure, starting with «!».
    private func calledAs(
        _ named: LeaseHolder, _ act: String, _ label: [String: Any], phone: String,
        counts: inout [String: Int]
    ) async -> String? {
        var base = named
        if act == "land" {
            base = await desk.current(named, process: process(of: named))
            if LeaseTraceText.name(base) != label["resolved"] as? String {
                return "!the desk holds a call named \(label["as"]!) for "
                    + "\(LeaseTraceText.name(base)), the model for \(label["resolved"]!)"
            }
            if base != named { counts["land: handed on", default: 0] += 1 }
        }
        let taken = await desk.caller(named, at: phone, process: process(of: named))
        if LeaseTraceText.name(taken) != label["who"] as? String {
            return "!the desk takes a call named \(label["as"]!) under "
                + "\(LeaseTraceText.name(taken)), the model under \(label["who"]!)"
        }
        if taken != base { counts["\(act): as its other id", default: 0] += 1 }
        return nil
    }

    /// Whose process a desk begun again with `states` is told of, by its
    /// store and by the calls after.
    ///
    /// The model knows no processes, and by one the code knows more than the
    /// model does. The first cycle's table tells it at once that a waiter has
    /// ended, where the model waits for the id; and a lease brought back under
    /// the id before a `/clear`, the rekey's write lost, is still the same
    /// process's to use, where the model takes it for a stranger's (its
    /// `lost_rekey`). So a holder or a waiter whose id is not live comes back
    /// by its id alone: no call names that id again. One whose process ended,
    /// or ends before the first cycle, does too, and its calls and its rekey
    /// name no process either: with one, the same waiter would stand at two
    /// phones as two. Everyone else keeps the process.
    private func knowFromHere(_ states: ArraySlice<[String: Any]>) {
        doomed = Set("abc").subtracting(model.live.compactMap(\.first))
        for state in states {
            let label = state["step"] as? [String: Any] ?? [:]
            if label["act"] as? String == "notice" { break }
            if label["act"] as? String == "die", let letter = (label["who"] as? String)?.first {
                doomed.insert(letter)
            }
        }
        store.know(model.live.filter { name in !doomed.contains { name.first == $0 } })
    }

    /// The id a call is named by. The desk tells whom an id was handed on to
    /// by the process, so a call of one of the `doomed` is named by the id
    /// the model resolved it to.
    private func caller(_ label: [String: Any]) -> LeaseHolder {
        let named = label["as"] as? String ?? ""
        guard let letter = named.first, doomed.contains(letter) else { return LeaseTraceText.holder(named) }
        return LeaseTraceText.holder(label["resolved"] as? String ?? named)
    }

    /// The process of a session of the model: one for each letter its ids
    /// start with; none for the owner and for the `doomed`.
    private func process(of holder: LeaseHolder) -> ProcessIdentity? {
        guard case let .session(_, id) = holder, let letter = id.unicodeScalars.first,
            !doomed.contains(Character(letter))
        else { return nil }
        return ProcessIdentity(pid: Int32(letter.value), startTime: 1, uid: 501)
    }

    /// Lets the desk's timer sleep end and waits for its turn: the sleep may
    /// not have begun yet, since the timer is a task of its own. Bounded by
    /// time, not by turns of the loop: on a busy Mac a hundred thousand of
    /// them went by before the timer's one.
    private func wakeTimer() async -> String? {
        var slept = false
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            // Once: after its turn the desk sleeps anew, and that sleep is
            // not this one.
            if !slept, sleeper.release() { slept = true }
            if await desk.timerTurns > turns {
                turns += 1
                return nil
            }
            await Task.yield()
        }
        return slept ? "the timer woke and took no turn" : "the desk's timer never slept"
    }

}

/// `DeviceLeaseUnsaved` whatever its outcome, for its cause.
private protocol UnsavedLeaseCall {
    var cause: any Error { get }
}

extension DeviceLeaseUnsaved: UnsavedLeaseCall {}

/// SQLite whose writes for the phones the trace names fail.
private final class FailingLeaseStore: DeviceLeaseStore, @unchecked Sendable {
    struct Refused: Error {}

    private let inner: SQLiteDeviceLeaseStore
    private let lock = NSLock()
    private var failing: Set<String> = []
    private var known: Set<String> = []

    init(_ inner: SQLiteDeviceLeaseStore) { self.inner = inner }

    func fail(_ devices: Set<String>) { lock.withLock { failing = devices } }

    private func refuses(_ device: String) -> Bool { lock.withLock { failing.contains(device) } }

    /// The names whose process the rows tell (`DeskTraceReplay.knowFromHere`).
    func know(_ names: Set<String>) { lock.withLock { known = names } }

    func records() async throws -> [DeviceLeaseRecord] {
        let known = lock.withLock { self.known }
        return try await inner.records().map { Self.told($0, known: known) }
    }

    /// `record` with the processes of the `known` alone; the others hold and
    /// wait by their id.
    static func told(_ record: DeviceLeaseRecord, known: Set<String>) -> DeviceLeaseRecord {
        var record = record
        if let lease = record.lease, !known.contains(LeaseTraceText.name(lease.holder)) {
            record.lease?.process = nil
        }
        for index in record.queue.indices
        where !known.contains(LeaseTraceText.name(record.queue[index].holder)) {
            record.queue[index].process = nil
        }
        return record
    }

    func write(_ record: DeviceLeaseRecord) async throws {
        if refuses(record.device) { throw Refused() }
        try await inner.write(record)
    }
}

private final class TraceClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date { lock.withLock { current } }

    func set(_ date: Date) { lock.withLock { current = date } }
}

/// Who is live, by the model's names.
private final class TraceLive: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []

    func set(_ live: Set<String>) { lock.withLock { names = live } }

    func isLive(_ holder: LeaseHolder) -> Bool {
        lock.withLock { names.contains(LeaseTraceText.name(holder)) }
    }

    /// Whether a process of the model runs: some id of its letter is live
    /// (`process(of:)`).
    func runs(_ process: ProcessIdentity) -> Bool {
        lock.withLock { names.contains { $0.unicodeScalars.first.map { Int32($0.value) } == process.pid } }
    }
}

/// The other ids of the calling session's process before its rekey, by the
/// model's names: the step's `mates`, about the id it is named by.
private final class TraceMates: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []

    func set(_ mates: [String]) { lock.withLock { names = Set(mates) } }

    /// Whether either is a mate: the desk asks about the calling id and a
    /// holder of the phone, and the calling id is never its own mate.
    func oneCaller(_ one: LeaseHolder, _ other: LeaseHolder) -> Bool {
        lock.withLock {
            names.contains(LeaseTraceText.name(one)) || names.contains(LeaseTraceText.name(other))
        }
    }
}

/// The desk's timer sleeps until the replay lets it go. A cancelled sleep
/// leaves at once, under the lock, so a replaced timer is never the one let
/// go.
private final class TraceSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
    private var cancelled: Set<Int> = []
    private var next = 0

    func sleep(_ duration: Duration) async throws {
        let id = lock.withLock {
            next += 1
            return next
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                let early = lock.withLock {
                    if cancelled.remove(id) != nil { return true }
                    pending[id] = continuation
                    return false
                }
                if early { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                if let waiting = pending.removeValue(forKey: id) { return waiting }
                cancelled.insert(id)
                return nil
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    /// Lets every sleep go; whether there was one.
    func release() -> Bool {
        let all = lock.withLock {
            defer { pending = [:] }
            return pending
        }
        for continuation in all.values { continuation.resume() }
        return !all.isEmpty
    }
}
