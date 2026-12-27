import Foundation

/// What `PreToolUse` says of a Bash call to the measure of heavy runs (task
/// 463): the fingerprint of its one run, or nothing when it has none, has
/// several, or its run cannot be told again. There on every Bash call, for
/// the empty one tells the helper that a Bash call began.
struct HeavyRunCall: Codable, Equatable, Sendable {
    let run: String?
    let words: String?

    init(_ fingerprint: HeavyRunFingerprint?) {
        run = fingerprint?.run
        words = fingerprint?.words
    }

    /// The call of [command] in [cwd]. [home] is read for `~`.
    init(command: String, cwd: String?, home: String?) {
        let runs = HeavyRunParser.runs(in: command, cwd: cwd, home: home)
        self.init(runs.count == 1 ? HeavyRunFingerprint(runs[0]) : nil)
    }

    var fingerprint: HeavyRunFingerprint? {
        guard let run, let words else { return nil }
        return HeavyRunFingerprint(run: run, words: words)
    }

    /// Whether it has the shape the bridge sends: both digests or neither.
    var isWellFormed: Bool {
        (run == nil) == (words == nil) && [run, words].compactMap { $0 }.allSatisfy(HeavyRunFingerprint.isDigest)
    }
}

/// The last Bash calls of each conversation, for a run noticed heavy to be
/// found among them: the bridge alone saw its words and folder before it
/// started, and a process tells neither after (design, «Тяжёлый»). Kept in
/// the helper's memory only.
struct HeavyRunCalls: Sendable {
    /// The top process of a noticed run.
    enum Root: Equatable, Sendable {
        /// A shell with its command line, by the words of the one run in it
        /// (`HeavyRunFingerprint.words`); nil when it has not one.
        case shell(words: String?)
        /// The command itself, which took its shell's place.
        case program
    }

    static let keptCalls = 64
    static let keptConversations = 256
    /// How far after its process a call may be stamped: the bridge that
    /// stamps it runs beside the guard the command waits for.
    static let slack: TimeInterval = 0.5
    /// How long before a program its call may have come. An older one may be
    /// another command's, and the program the owner's own, typed after `!`.
    static let programPatience: TimeInterval = 10
    /// Calls nearer than this are not told apart by time.
    static let apart: TimeInterval = 1

    private struct Conversation: Hashable {
        let vendor: AgentVendor
        let id: String

        init(_ vendor: AgentVendor, _ id: String) {
            self.vendor = vendor
            self.id = id.lowercased()
        }
    }

    private var calls: [Conversation: [(at: Date, run: HeavyRunFingerprint?)]] = [:]

    init() {}

    mutating func note(_ call: HeavyRunCall, vendor: AgentVendor, sessionID: String, at moment: Date) {
        let key = Conversation(vendor, sessionID)
        var kept = calls[key] ?? []
        // Bridges run side by side and may come out of turn.
        let place = kept.lastIndex { $0.at <= moment }.map { $0 + 1 } ?? 0
        kept.insert((moment, call.fingerprint), at: place)
        calls[key] = Array(kept.suffix(Self.keptCalls))
        if calls.count > Self.keptConversations,
           let oldest = calls.min(by: { ($0.value.last?.at ?? .distantPast) < ($1.value.last?.at ?? .distantPast) }) {
            calls[oldest.key] = nil
        }
    }

    mutating func drop(vendor: AgentVendor, sessionID: String) { calls[Conversation(vendor, sessionID)] = nil }

    /// The run of the call that started a process at [started], or nil when
    /// no call or not one alone can have.
    func run(vendor: AgentVendor, sessionID: String, root: Root, started: Date) -> HeavyRunFingerprint? {
        let kept = calls[Conversation(vendor, sessionID)] ?? []
        let before = kept.filter { $0.at <= started.addingTimeInterval(Self.slack) }
        switch root {
        case let .shell(words):
            guard let words else { return nil }
            return before.last { $0.run?.words == words }?.run
        case .program:
            guard let last = before.last, started.timeIntervalSince(last.at) <= Self.programPatience,
                  kept.filter({ abs($0.at.timeIntervalSince(last.at)) < Self.apart }).count == 1,
                  // Its own call may be one stamped late.
                  !kept.contains(where: { $0.at > started.addingTimeInterval(Self.slack)
                      && $0.at <= started.addingTimeInterval(Self.slack + Self.apart) })
            else { return nil }
            return last.run
        }
    }
}

/// A run that ended in the queue and proved light (`LoadDesk.leave`), till
/// its wrapper is seen gone: a connection that broke is not the run's end.
struct LightRunEnding: Equatable, Sendable {
    let run: HeavyRunFingerprint
    let keeper: ProcessIdentity
    /// A cycle found the wrapper alive after its connection ended.
    var seenAlive = false
}

extension LoadEntry {
    /// The run of a request that leaves, when it says the run is light: one
    /// that queued inside for itself, or held its place, unbroken by a stop,
    /// a pause or a helper's restart, for less than a heavy run is watched.
    func light(at now: Date, under limit: TimeInterval) -> LightRunEnding? {
        guard let run = ask.heavyRun, let keeper = ask.keeper, case let .holding(_, since) = state else { return nil }
        let short = !cameBack && !hasStood && stops == 0 && now.timeIntervalSince(since) < limit
        return short || nestedInside ? LightRunEnding(run: run, keeper: keeper) : nil
    }
}

/// The memory of heavy runs as the helper keeps it: read once at the start,
/// written whole at each change, under a lock of its own.
final class HeavyRunLedger: @unchecked Sendable {
    private let lock = NSLock()
    private let boxes: URL
    private var memory: HeavyRunMemory

    init(boxes: URL) {
        self.boxes = boxes
        memory = HeavyRunMemory.read(boxes: boxes)
    }

    /// Takes the measures in; throws when the file could not be written. The
    /// memory has them all the same, for the next write.
    func record(_ verdict: HeavyRunMemory.Verdict, of runs: [HeavyRunFingerprint], at now: Date, keeping days: Int) throws {
        try lock.withLock {
            var changed = false
            for run in runs where memory.record(verdict, of: run, at: now, keeping: days) { changed = true }
            if changed { try memory.write(boxes: boxes) }
        }
    }

    func verdict(of run: HeavyRunFingerprint) -> HeavyRunMemory.Verdict? { lock.withLock { memory.verdict(of: run) } }
}
