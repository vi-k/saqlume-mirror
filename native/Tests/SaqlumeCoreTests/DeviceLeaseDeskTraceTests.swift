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
/// more than the code), the desk only `goneGrace` after it began: so each desk
/// here begins `goneGrace` before the trace's clock.
final class DeviceLeaseDeskTraceTests: XCTestCase {
    /// What the traces must reach on the desk, or the replay holds for want
    /// of a case.
    private static let reached = [
        "land: handed on", "timer: woke", "notice", "restart", "rekey: moved",
        "not saved", "restart: SQLite behind", "take: as its other id", "drop: as its other id",
    ]

    func testTheModelsTracesReplayOnTheDesk() async throws {
        let file = try LeaseTraceFile.read()
        var counts: [String: Int] = [:]
        for (number, states) in file.traces.enumerated() {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("saqlume-lease-trace-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
            try await SchemaMigrator(connection: connection).migrate()

            let replay = DeskTraceReplay(
                step: file.step,
                store: FailingLeaseStore(SQLiteDeviceLeaseStore(connection: connection)))
            let failure = try await replay.run(states, counts: &counts)
            await connection.close()
            if let failure {
                return XCTFail("trace \(number) (line \(number + 2)): \(failure)")
            }
        }
        let missing = Self.reached.filter { (counts[$0] ?? 0) == 0 }
        XCTAssertEqual(
            missing, [], "never reached; reached: \(counts.sorted { $0.key < $1.key })")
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
    var trail: [String] = []

    init(step: TimeInterval, store: FailingLeaseStore) {
        self.step = step
        self.store = store
        desk = Self.desk(store: store, clock: clock, live: live, mates: mates, sleeper: sleeper)
    }

    /// A desk that began `goneGrace` before the clock's now.
    private static func desk(
        store: FailingLeaseStore, clock: TraceClock, live: TraceLive, mates: TraceMates,
        sleeper: TraceSleeper
    ) -> DeviceLeaseDesk {
        let now = clock.now
        clock.set(now.addingTimeInterval(-DeviceLeaseBook.goneGrace))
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
            let expected = model.book
            let code = LeaseTraceText.book(book, now: clock.now, live: model.live, step: step)
            if expected != code {
                return failure(index, label, "model: \(expected)\ndesk:  \(code)")
            }
            let stored = LeaseTraceText.store(
                try await store.all(), now: clock.now, step: step)
            if stored != model.store {
                return failure(
                    index, label, "model SQLite: \(model.store)\nSQLite:       \(stored)")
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
            let named = LeaseTraceText.holder(label["as"] as? String ?? "")
            if let wrong = await calledAs(named, act, label, phone: phone.key, counts: &counts) {
                return wrong
            }
            let term = label["term"] as? Int ?? 0
            note = LeaseTraceText.kind(
                try await desk.take(
                    phone, by: named, process: Self.process(of: named), for: Double(term) * step, apps: nil,
                    queue: label["queue"] as? Bool ?? false))
        case "ask", "die", "clear":
            break
        case "drop":
            let named = LeaseTraceText.holder(label["as"] as? String ?? "")
            if let wrong = await calledAs(named, act, label, phone: phone.key, counts: &counts) {
                return wrong
            }
            _ = try await desk.drop(device: phone.key, by: named, process: Self.process(of: named))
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
            try await desk.tick()
        case "tick":
            clock.set(clock.now.addingTimeInterval(step))
            model.tick()
        case "rekey":
            let old = LeaseTraceText.holder(label["old"] as? String ?? "")
            let moved = try await desk.rekey(
                from: old, to: LeaseTraceText.holder(label["new"] as? String ?? ""),
                process: Self.process(of: old))
            note = moved ? "moved" : "nothing moved"
            if moved { counts["rekey: moved", default: 0] += 1 }
        case "restart":
            if !model.lagging.isEmpty { counts["restart: SQLite behind", default: 0] += 1 }
            sleeper = TraceSleeper()
            desk = Self.desk(store: store, clock: clock, live: live, mates: mates, sleeper: sleeper)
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
            base = await desk.current(named, process: Self.process(of: named))
            if LeaseTraceText.name(base) != label["resolved"] as? String {
                return "!the desk holds a call named \(label["as"]!) for "
                    + "\(LeaseTraceText.name(base)), the model for \(label["resolved"]!)"
            }
            if base != named { counts["land: handed on", default: 0] += 1 }
        }
        let taken = await desk.caller(named, at: phone, process: Self.process(of: named))
        if LeaseTraceText.name(taken) != label["who"] as? String {
            return "!the desk takes a call named \(label["as"]!) under "
                + "\(LeaseTraceText.name(taken)), the model under \(label["who"]!)"
        }
        if taken != base { counts["\(act): as its other id", default: 0] += 1 }
        return nil
    }

    /// The process of a session of the model: one for each letter its ids
    /// start with; none for the owner.
    static func process(of holder: LeaseHolder) -> ProcessIdentity? {
        guard case let .session(_, id) = holder, let letter = id.unicodeScalars.first else { return nil }
        return ProcessIdentity(pid: Int32(letter.value), startTime: 1, uid: 501)
    }

    /// Lets the desk's timer sleep end and waits for its turn: the sleep may
    /// not have begun yet, since the timer is a task of its own.
    private func wakeTimer() async -> String? {
        var slept = false
        for _ in 0..<100_000 {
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

    init(_ inner: SQLiteDeviceLeaseStore) { self.inner = inner }

    func fail(_ devices: Set<String>) { lock.withLock { failing = devices } }

    private func refuses(_ device: String) -> Bool { lock.withLock { failing.contains(device) } }

    /// The leases alone: the traces were walked by a model whose restart lost
    /// the queues, as the helper's did before task 467, and a desk begun on
    /// such a store goes on as they do. The model has the queues stored since,
    /// and its traces are to be walked anew once its runs are let again;
    /// then the queues are read here too.
    func records() async throws -> [DeviceLeaseRecord] {
        try await inner.records().compactMap { record in
            record.lease.map { DeviceLeaseRecord(device: record.device, lease: $0) }
        }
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
