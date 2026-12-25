import Foundation

/// What became of a session whose process does not run, by its id: whether
/// its place in a phone's queue stands, and where it moves (task 480).
enum LeaseFate: Equatable, Sendable {
    /// The conversation goes on: in this process, or, with none, by its id
    /// alone, as a thread on Codex's shared server does.
    case live(ProcessIdentity?)
    /// The agent unloaded it for idling, and Saqlume can bring it back.
    case asleep
    /// Its process went and what became of it is not known yet.
    case unsure
    /// There is no such session any more, or none that Saqlume brings back.
    case gone
}

/// Whether Saqlume's window is there to bring a sleeping session back.
enum LeaseWindow: Equatable, Sendable {
    case open
    /// Gone a moment ago, or not seen yet since the helper started: most
    /// likely it is being restarted.
    case away
    case closed
}

/// What the rules of the queue ask about sessions whose process is gone.
struct LeaseSleepers {
    var fate: (LeaseHolder) -> LeaseFate = { _ in .gone }
    var window: LeaseWindow = .open

    /// Nobody sleeps: a place goes with its process.
    static var none: LeaseSleepers { LeaseSleepers() }
}

/// Which sessions of Saqlume's went without a word yet of what became of
/// them: their places wait for that word (`LeaseFate.unsure`).
///
/// The agent's own files say which conversations there are. One of them that
/// is neither live nor asleep is on its way from one to the other: a process
/// gone this very cycle, a job a new process has taken and not named its
/// conversation yet. One whose file is not there is remembered for
/// `memory` cycles: a file read while it is being written looks the same as
/// one deleted. Nothing is in doubt longer than `patience`.
struct LeaseSleeperWatch: Sendable {
    /// Cycles a conversation the files no longer name is still looked for.
    static let memory = 2
    /// Cycles in doubt, two minutes of them: after that it is gone.
    static let patience = 24

    /// Cycles since the files named each conversation.
    private var unnamed: [String: Int] = [:]
    /// Cycles each has been in doubt.
    private var doubted: [String: Int] = [:]

    /// One cycle: [known] are the conversations the files name, [asleep] and
    /// [live] the ones found so, all written as `LiveHelperDaemon.liveHolders`
    /// writes them.
    mutating func unsure(known: Set<String>, asleep: Set<String>, live: Set<String>) -> Set<String> {
        unnamed = unnamed.mapValues { $0 + 1 }.filter { $0.value <= Self.memory }
        for one in known.union(asleep) { unnamed[one] = 0 }
        let doubtful = Set(unnamed.keys).subtracting(asleep).subtracting(live)
        doubted = Dictionary(uniqueKeysWithValues: doubtful.map { ($0, (doubted[$0] ?? 0) + 1) })
        return Set(doubted.filter { $0.value <= Self.patience }.keys)
    }
}
