import XCTest

@testable import SaqlumeCore

/// The behaviours of the lease's TLA+ model (`tool/lease_model/`), replayed on
/// the code.
///
/// TLC walks the model at random (`Trace.tla`, `trace.cfg`) and `trace.py`
/// writes what it walked to `tool/lease_model/traces.jsonl`: every step with
/// what it did, who was live, and the book after it. This test makes the same
/// step on a real `DeviceLeaseBook`, the call and then `settle` as the desk
/// makes them, and asks after every step that the book is the model's:
/// the same leases with the same time left and claims, the same queues in
/// the same order, handovers and countdowns of gone holders. The chain test
/// (`DeviceLeaseBookChainTests`) asks that the code keeps the model's
/// properties; this one asks that the code is the model, so neither can be
/// changed alone. `DeviceLeaseDeskTraceTests` replays the same file on the
/// desk, with its store, timer and cycle. The traces are made again by
/// `tool/lease_model/check.sh`, which fails when the file is not what the
/// model walks now.
///
/// Time in the model is a count of steps of a minute; the code's durations
/// must be whole steps of it, and the header of the file says which of the
/// model's constants stand for which of the code's. The file tells an end as
/// the step it comes at, counted from the start of the trace. The times of a
/// queue a restart took up are compared by what they decide
/// (`LeaseTraceTimes`).
final class DeviceLeaseTraceTests: XCTestCase {
    /// What the traces must reach, or the replay holds for want of a case.
    private static let reached = [
        "take: taken", "take: extended", "take: extended while others wait", "take: cut at the limit", "take: kept", "take: held", "take: queued",
        "hand over: handing over", "hand over: seized", "hand over: dropped", "hand over: free",
        "settle: a claim", "settle: the owner's after a handover",
        "settle: a gone holder let go", "settle: a late phone's queue",
        "rekey: moved", "rekey: nothing moved", "rekey: a countdown carried",
        "ask", "land", "land: handed on", "take: as its other id", "drop: as its other id",
        "drop", "owner take", "owner drop", "seize", "timer", "notice", "tick", "die", "clear",
        "restart", "restart: SQLite behind", "restart: a queue", "restart: a queue SQLite is behind on",
        "notice: a waiter found", "settle: a waiter never found",
        "settle: a phone waits for its first waiter",
    ]

    func testTheModelsTracesReplayOnTheBook() throws {
        let file = try LeaseTraceFile.read()
        file.checkConstants()
        var counts: [String: Int] = [:]
        for (number, states) in file.traces.enumerated() {
            var replay = TraceReplay(step: file.step)
            if let failure = replay.run(states, counts: &counts) {
                return XCTFail("trace \(number) (line \(number + 2)): \(failure)")
            }
        }
        let missing = Self.reached.filter { (counts[$0] ?? 0) == 0 }
        XCTAssertEqual(
            missing, [], "never reached; reached: \(counts.sorted { $0.key < $1.key })")
    }
}

/// `traces.jsonl`, read: the model's time step, its constants and the traces.
struct LeaseTraceFile {
    let step: TimeInterval
    let constants: [String: Int]
    let traces: [[[String: Any]]]

    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // SaqlumeCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // native
        .deletingLastPathComponent()  // the repository
        .appendingPathComponent("tool/lease_model/traces.jsonl")

    static func read() throws -> LeaseTraceFile {
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.split(separator: "\n")
        let header = try XCTUnwrap(lines.first.flatMap { json($0) as? [String: Any] })
        let traces = try lines.dropFirst().enumerated().map { number, line in
            try XCTUnwrap(json(line) as? [[String: Any]], "trace \(number)")
        }
        XCTAssertFalse(traces.isEmpty, "no traces in \(url.path)")
        return LeaseTraceFile(
            step: try XCTUnwrap(header["seconds_per_step"] as? Double),
            constants: try XCTUnwrap(header["constants"] as? [String: Int]),
            traces: traces)
    }

    /// The model's constants are the code's, in steps.
    func checkConstants(file: StaticString = #filePath, line: UInt = #line) {
        let pairs: [(String, TimeInterval)] = [
            ("MaxTerm", DeviceLeaseBook.defaultTerm), ("Claim", DeviceLeaseBook.claim),
            ("Extra", DeviceLeaseBook.queuedExtension),
            ("Grace", DeviceLeaseBook.handoverGrace), ("GoneGrace", DeviceLeaseBook.goneGrace),
        ]
        for (name, code) in pairs {
            XCTAssertEqual(
                Double(constants[name] ?? 0) * step, code, name, file: file, line: line)
        }
    }

    private static func json(_ line: Substring) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(line.utf8))
    }
}

/// The model's side of a replay: its book as the trace has it so far, part
/// by part, and the steps of time so far.
struct LeaseTraceModel {
    private var expected: [String: Any] = [:]
    private(set) var ticks = 0
    private(set) var live: Set<String> = []

    /// Takes in a state of the trace: the parts its step changed, and a tick.
    mutating func enter(_ state: [String: Any]) {
        for part in ["live", "lease", "queue", "handover", "gone", "lag"] {
            if let value = state[part] { expected[part] = value }
        }
        live = Set(expected["live"] as? [String] ?? [])
    }

    mutating func tick() { ticks += 1 }

    /// The phones whose last write failed, by the model.
    var lagging: Set<String> { Set((expected["lag"] as? [String: Any] ?? [:]).keys) }

    /// What the model's SQLite holds, by phone: the book's lease and queue,
    /// unless the phone's write failed.
    private var stored: [String: (lease: [Any]?, queue: [[Any]])] {
        var rows: [String: (lease: [Any]?, queue: [[Any]])] = [:]
        for (phone, lease) in expected["lease"] as? [String: [Any]] ?? [:] {
            rows[phone, default: (nil, [])].lease = lease
        }
        for (phone, queue) in expected["queue"] as? [String: [[Any]]] ?? [:] {
            rows[phone, default: (nil, [])].queue = queue
        }
        for (phone, row) in expected["lag"] as? [String: [String: Any]] ?? [:] {
            rows[phone] = (row["lease"] as? [Any], row["queue"] as? [[Any]] ?? [])
        }
        return rows.filter { $0.value.lease != nil || !$0.value.queue.isEmpty }
    }

    /// The model's SQLite as records, for a replay that starts again from it.
    func storedRecords(start: Date, step: TimeInterval) -> [DeviceLeaseRecord] {
        let end: (Any) -> Date = { start.addingTimeInterval(Double($0 as? Int ?? 0) * step) }
        return stored.map { phone, row in
            var record = DeviceLeaseRecord(device: phone)
            if let held = row.lease {
                var lease = DeviceLease(
                    device: phone, platform: .android,
                    holder: LeaseTraceText.holder(held[0] as? String ?? ""), until: end(held[1]),
                    apps: [], takenAt: start)
                lease.claim = held[2] as? Bool == true
                // The model tells no limit and one `queuedExtension` past the
                // end alike; the code holds none until one is set, and a claim
                // is asked back only with one.
                let limit = end(held[3])
                lease.furthest = limit == lease.queuedLimit ? nil : limit
                record.lease = lease
            }
            record.queue = row.queue.map {
                LeaseWaiter(
                    holder: LeaseTraceText.holder($0[0] as? String ?? ""), until: end($0[1]), since: start)
            }
            record.queuePlatform = row.queue.isEmpty ? nil : .android
            return record
        }
    }

    /// The phones SQLite has a queue for, by the model.
    var storedQueues: Set<String> { Set(stored.filter { !$0.value.queue.isEmpty }.keys) }

    /// The phones whose queue SQLite is behind on, not their lease alone.
    var queuesBehind: Set<String> {
        let queues = expected["queue"] as? [String: [[Any]]] ?? [:]
        return lagging.filter { phone in
            (stored[phone]?.queue ?? []) as NSArray != (queues[phone] ?? []) as NSArray
        }
    }

    /// The model's SQLite as one line, as `LeaseTraceText.store` tells the
    /// code's.
    var store: String {
        let left: (Any) -> Int = { max(0, ($0 as? Int ?? 0) - ticks) }
        return stored.keys.sorted().map { phone in
            let row = stored[phone]!
            var told = phone
            if let lease = row.lease {
                let claim = lease[2] as? Bool == true ? " claim" : ""
                told += " \(lease[0]) \(left(lease[1])) limit \(left(lease[3]))\(claim)"
            }
            if !row.queue.isEmpty { told += " queue " + row.queue.map { "\($0[0])" }.joined(separator: ", ") }
            return told
        }.joined(separator: "; ")
    }

    /// The model's book as one line, with its time left in steps; a place of
    /// a phone in `loose` as `~`.
    func book(loose: Set<String> = []) -> String {
        let left: (Any) -> Int = { max(0, ($0 as? Int ?? 0) - ticks) }
        var parts: [String] = []
        let leases = expected["lease"] as? [String: [Any]] ?? [:]
        for phone in leases.keys.sorted() {
            let lease = leases[phone]!
            let claim = lease[2] as? Bool == true ? " claim" : ""
            parts.append("lease \(phone) \(lease[0]) \(left(lease[1])) limit \(left(lease[3]))\(claim)")
        }
        let queues = expected["queue"] as? [String: [[Any]]] ?? [:]
        for phone in queues.keys.sorted() {
            let places = queues[phone]!.map { "\($0[0]) \(loose.contains(phone) ? "~" : "\(left($0[1]))")" }
            parts.append("queue \(phone) \(places.joined(separator: ", "))")
        }
        let handovers = expected["handover"] as? [String: [Any]] ?? [:]
        for phone in handovers.keys.sorted() {
            let handover = handovers[phone]!
            parts.append("handover \(phone) \(handover[0]) \(left(handover[1]))")
        }
        let gone = expected["gone"] as? [String: Int] ?? [:]
        for holder in gone.keys.sorted() {
            parts.append("gone \(holder) \(left(gone[holder]!))")
        }
        return parts.joined(separator: "; ")
    }
}

/// Whether the code's book is the model's, and at which phones the times of
/// the queue are told by what they decide alone.
///
/// A free phone that waits for a waiter not found since a restart has no lease
/// to hold its queue on by, and nobody's patience runs out there. The model
/// stops the places' time; the code lets it run and gives a place past its end
/// `claim` more (`DeviceLeaseBook.waiting`), and a place read past its due
/// time it may give a little more than the model. So from a restart or such a
/// wait on, a place's time is asked only what it decides: that it outlasts the
/// lease ahead and the claim after it (`holdPlaces`), as the model's does by
/// its invariant `PlaceOutlastsTheLease`. Who waits, and in what order, is
/// compared always. Once the two tell the same times of a leased phone again
/// they are compared again.
struct LeaseTraceTimes {
    private var loose: Set<String> = []

    /// Nil when `book` is the model's after a step; else both, told.
    mutating func differ(
        _ model: LeaseTraceModel, _ book: DeviceLeaseBook, now: Date, step: TimeInterval, restarted: Bool
    ) -> (model: String, code: String)? {
        if restarted { loose.formUnion(book.queues.keys) }
        loose.formUnion(book.queues.keys.filter { book.leases[$0] == nil })
        loose.formIntersection(book.queues.keys)
        for phone in loose.sorted() where book.leases[phone] != nil {
            let others = loose.subtracting([phone])
            if model.book(loose: others)
                == LeaseTraceText.book(book, now: now, live: model.live, step: step, loose: others)
            {
                loose.remove(phone)
            }
        }
        let told = (
            model: model.book(loose: loose),
            code: LeaseTraceText.book(book, now: now, live: model.live, step: step, loose: loose)
        )
        return told.model == told.code ? nil : told
    }
}

/// The code's book told as the model tells its own, and the names both use.
enum LeaseTraceText {
    /// The code's book as the model would have it: time left in steps,
    /// never below zero, and a late phone's queue waiting from when the phone
    /// came due. A place of a phone in `loose` is told as `~`, unless it does
    /// not outlast the lease ahead and the claim after it.
    static func book(
        _ book: DeviceLeaseBook, now: Date, live: Set<String>, step: TimeInterval, loose: Set<String> = []
    ) -> String {
        let isLive: (LeaseHolder) -> Bool = { live.contains(name($0)) }
        let steps: (Date, Date) -> String = { end, date in
            // A time between steps is told as such, which the model never has.
            let left = end.timeIntervalSince(date) / step
            guard left == left.rounded() else { return "\(left)?" }
            return "\(max(0, Int(left)))"
        }
        var parts: [String] = []
        for phone in book.leases.keys.sorted() {
            let lease = book.leases[phone]!
            let claim = lease.claim ? " claim" : ""
            parts.append("lease \(phone) \(name(lease.holder)) \(steps(lease.until, now)) limit \(steps(lease.queuedLimit, now))\(claim)")
        }
        for phone in book.queues.keys.sorted() {
            let from = book.leases[phone].map { dueAt($0, in: book, isLive: isLive) }
                .map { min($0, now) }
            let held = book.leases[phone]?.until.addingTimeInterval(DeviceLeaseBook.claim) ?? .distantPast
            let places = book.queues[phone]!.map {
                let time = loose.contains(phone) && $0.until >= held ? "~" : steps($0.until, from ?? now)
                return "\(name($0.holder)) \(time)"
            }
            parts.append("queue \(phone) \(places.joined(separator: ", "))")
        }
        for phone in book.handovers.keys.sorted() {
            let handover = book.handovers[phone]!
            let to = handover.to == .owner ? "owner" : "queue"
            parts.append("handover \(phone) \(to) \(steps(handover.until, now))")
        }
        for (holder, since) in book.goneSince.sorted(by: { name($0.key) < name($1.key) }) {
            let end = since.addingTimeInterval(DeviceLeaseBook.goneGrace)
            parts.append("gone \(name(holder)) \(steps(end, now))")
        }
        return parts.joined(separator: "; ")
    }

    /// When `book` has `lease`'s phone come due for its queue.
    static func dueAt(
        _ lease: DeviceLease, in book: DeviceLeaseBook, isLive: (LeaseHolder) -> Bool
    ) -> Date {
        guard lease.holder != .owner, let since = book.goneSince[lease.holder],
            !isLive(lease.holder)
        else { return lease.until }
        return min(lease.until, since.addingTimeInterval(DeviceLeaseBook.goneGrace))
    }

    static func holder(_ name: String) -> LeaseHolder {
        name == "Owner" ? .owner : .session(vendor: .claude, sessionID: name)
    }

    static func name(_ holder: LeaseHolder) -> String {
        switch holder {
        case .owner: return "Owner"
        case .session(_, let id): return id
        }
    }

    /// What SQLite holds, told as `LeaseTraceModel.store` tells the model's:
    /// a queue by who waits, in order. The times of its places are asked of
    /// the desk's own book, whose record the row must be.
    static func store(_ records: [DeviceLeaseRecord], now: Date, step: TimeInterval) -> String {
        records.sorted { $0.device < $1.device }.map { record in
            var told = record.device
            if let lease = record.lease {
                let steps: (Date) -> String = { end in
                    let left = end.timeIntervalSince(now) / step
                    return left == left.rounded() ? "\(max(0, Int(left)))" : "\(left)?"
                }
                told += " \(name(lease.holder)) \(steps(lease.until)) limit \(steps(lease.queuedLimit))"
                told += lease.claim ? " claim" : ""
            }
            if !record.queue.isEmpty {
                told += " queue " + record.queue.map { name($0.holder) }.joined(separator: ", ")
            }
            return told
        }.joined(separator: "; ")
    }

    static func describe(_ label: [String: Any]) -> String {
        let act = label["act"] as? String ?? "?"
        let rest = label.keys.filter { $0 != "act" }.sorted().map { "\($0) \(label[$0]!)" }
        return ([act] + rest).joined(separator: " ")
    }

    static func kind(_ outcome: TakeOutcome) -> String {
        switch outcome {
        case .taken: return "taken"
        case .extended: return "extended"
        case .kept: return "kept"
        case .held: return "held"
        case .queued: return "queued"
        }
    }

    static func kind(_ outcome: HandOverOutcome) -> String {
        switch outcome {
        case .handingOver: return "handing over"
        case .seized: return "seized"
        case .dropped: return "dropped"
        case .free: return "free"
        }
    }
}

/// One trace replayed: the book, the clock, and the model's book beside them.
private struct TraceReplay {
    static let start = Date(timeIntervalSince1970: 1_000_000)

    let step: TimeInterval
    var book = DeviceLeaseBook()
    var now = start
    var model = LeaseTraceModel()
    var times = LeaseTraceTimes()
    var trail: [String] = []
    /// When a waiter a restart took up is waited for no more; the first start
    /// has nobody to find.
    var unfoundUntil = Date.distantPast

    init(step: TimeInterval) { self.step = step }

    /// Nil if the book was the model's after every step, else where it was not.
    mutating func run(_ states: [[String: Any]], counts: inout [String: Int]) -> String? {
        for (index, state) in states.enumerated() {
            let label = state["step"] as? [String: Any] ?? [:]
            let act = label["act"] as? String ?? "?"
            if index > 0 {
                let note = apply(act, label, counts: &counts)
                trail.append("\(index): \(LeaseTraceText.describe(label))\(note)")
            }
            model.enter(state)
            if let told = times.differ(model, book, now: now, step: step, restarted: act == "restart") {
                return """
                    step \(index), \(LeaseTraceText.describe(label)):
                    model: \(told.model)
                    code:  \(told.code)
                    \(trail.suffix(12).joined(separator: "\n"))
                    """
            }
        }
        return nil
    }

    /// Counts a session's call the model took under another id of its
    /// process (`who`, its `Own`) than the one it lives under: `as`, or for
    /// a call that landed the id the desk resolved it to.
    private static func countOtherId(_ act: String, _ label: [String: Any], counts: inout [String: Int]) {
        let base = act == "land" ? label["resolved"] : label["as"]
        if let base = base as? String, base != label["who"] as? String {
            counts["\(act): as its other id", default: 0] += 1
        }
    }

    /// Makes the trace's step on the book, with who was live before it, and
    /// says what came of it.
    private mutating func apply(_ act: String, _ label: [String: Any], counts: inout [String: Int])
        -> String
    {
        let wasLive = model.live
        let isLive: (LeaseHolder) -> Bool = { wasLive.contains(LeaseTraceText.name($0)) }
        let phone = label["d"] as? String ?? ""
        let who = (label["who"] as? String).map(LeaseTraceText.holder)
        var note = ""
        switch act {
        case "take", "land":
            // A call that lands is taken for the id the model resolved: the
            // book knows no hand-overs, the desk does.
            let term = label["term"] as? Int ?? 0
            let before = book.leases[phone]
            let outcome = book.take(
                phone, platform: .android, by: who ?? .owner, for: Double(term) * step, apps: nil,
                queue: label["queue"] as? Bool ?? false, now: now, isLive: isLive)
            note = LeaseTraceText.kind(outcome)
            if act == "take" { counts["take: \(note)", default: 0] += 1 }
            if case .extended(let lease) = outcome, let before, !before.claim, lease.furthest != nil,
                book.handovers[phone] == nil, lease.until > before.until
            {
                let cut = lease.until < now.addingTimeInterval(Double(term) * step)
                counts["take: \(cut ? "cut at the limit" : "extended while others wait")", default: 0] += 1
            }
            if act == "land", label["as"] as? String != label["resolved"] as? String {
                counts["land: handed on", default: 0] += 1
            }
            Self.countOtherId(act, label, counts: &counts)
        case "ask":
            break
        case "drop":
            _ = book.drop(phone, by: who, now: now, isLive: isLive)
            Self.countOtherId(act, label, counts: &counts)
        case "owner take":
            _ = book.take(
                phone, platform: .android, by: .owner, for: DeviceLeaseBook.defaultTerm,
                apps: nil, queue: false, now: now, isLive: isLive)
        case "owner drop":
            _ = book.drop(phone, by: nil, now: now, isLive: isLive)
        case "seize":
            _ = book.seize(phone, platform: .android, now: now, isLive: isLive)
        case "hand over":
            let target: HandoverTarget = label["to"] as? String == "owner" ? .owner : .queue
            note = LeaseTraceText.kind(
                book.handOver(
                    phone, to: target, grace: DeviceLeaseBook.handoverGrace, now: now,
                    isLive: isLive))
            counts["hand over: \(note)", default: 0] += 1
        case "timer":
            break
        case "notice":
            let unfound = book.unfound.count
            book.look(isLive: isLive)
            if book.unfound.count < unfound { counts["notice: a waiter found", default: 0] += 1 }
            book.notice(now: now, isLive: isLive)
        case "tick":
            now = now.addingTimeInterval(step)
            model.tick()
        case "die", "clear":
            break
        case "rekey":
            let old = LeaseTraceText.holder(label["old"] as? String ?? "")
            let new = LeaseTraceText.holder(label["new"] as? String ?? "")
            let counted = book.goneSince[old] != nil
            let moved = book.rename(old, to: new, now: now)
            counts[moved ? "rekey: moved" : "rekey: nothing moved", default: 0] += 1
            if moved && counted { counts["rekey: a countdown carried", default: 0] += 1 }
            // A rekey that changed nothing is neither settled nor written.
            guard moved else { return " nothing moved" }
        case "restart":
            // The book starts again from what SQLite holds, a failed write
            // and all, as the desk's `load` takes it up.
            if !model.lagging.isEmpty { counts["restart: SQLite behind", default: 0] += 1 }
            if !model.storedQueues.isEmpty { counts["restart: a queue", default: 0] += 1 }
            if !model.storedQueues.isDisjoint(with: model.queuesBehind) {
                counts["restart: a queue SQLite is behind on", default: 0] += 1
            }
            book = DeviceLeaseBook()
            unfoundUntil = now.addingTimeInterval(DeviceLeaseBook.goneGrace)
            for record in model.storedRecords(start: Self.start, step: step) {
                book.adopt(record, now: now, unfoundUntil: unfoundUntil)
            }
        default:
            return " unknown step"
        }
        if !["take", "hand over", "rekey"].contains(act) { counts[act, default: 0] += 1 }
        if ["tick", "die", "clear", "ask"].contains(act) { return note.isEmpty ? "" : " \(note)" }
        countSettle(isLive: isLive, counts: &counts)
        if now >= unfoundUntil, book.unfound.contains(where: { !isLive($0.holder) }) {
            counts["settle: a waiter never found", default: 0] += 1
        }
        let granted = book.settle(now: now, isLive: isLive)
        if book.queues.keys.contains(where: { book.leases[$0] == nil }) {
            counts["settle: a phone waits for its first waiter", default: 0] += 1
        }
        for lease in granted {
            let what = lease.holder == .owner ? "the owner's after a handover" : "a claim"
            counts["settle: \(what)", default: 0] += 1
        }
        let settled = granted.map { "\($0.device) to \(LeaseTraceText.name($0.holder))" }
        return (note.isEmpty ? "" : " \(note)")
            + (settled.isEmpty ? "" : "; settled \(settled.joined(separator: ", "))")
    }

    /// Counts what the coming `settle` will meet: a lease of a holder gone
    /// past its grace, and a phone come due before now with a queue.
    private func countSettle(isLive: (LeaseHolder) -> Bool, counts: inout [String: Int]) {
        for (phone, lease) in book.leases {
            if lease.holder != .owner, let since = book.goneSince[lease.holder],
                !isLive(lease.holder), since + DeviceLeaseBook.goneGrace <= now,
                lease.until > now
            {
                counts["settle: a gone holder let go", default: 0] += 1
            }
            if LeaseTraceText.dueAt(lease, in: book, isLive: isLive) < now,
                book.queues[phone]?.isEmpty == false
            {
                counts["settle: a late phone's queue", default: 0] += 1
            }
        }
    }
}
