import Foundation

/// A tree others' changes were laid into, and the paths where they and the
/// session's cannot be parted.
struct LaidTree: Codable, Equatable, Sendable {
    var tree: String
    var mixed: [String] = []

    init(_ tree: String, _ mixed: [String] = []) {
        self.tree = tree
        self.mixed = mixed
    }

    init(_ laid: TreeCarry.Result, with mixed: [String] = []) {
        tree = laid.tree
        self.mixed = Set(laid.mixed.map(\.text)).union(mixed).sorted()
    }
}

/// The copy as it was at a moment of a session's work (task 453).
struct SessionSnap: Codable, Equatable, Sendable {
    let id: Int
    /// Seconds since the epoch.
    let at: Int
    let root: String
    let turn: Int
    let capture: ChangeCapture
    /// Taken as the turn ended.
    var isEnd = false
    /// Another session worked in the copy since the state before in the
    /// turn; nil where the record is of before a state said it, and its
    /// turn does.
    var isShared: Bool?

    // Worked out when somebody asks.

    /// The change others brought between the state before and this one; none
    /// when they brought nothing.
    var step: Step?
    /// The state the turn began on with what others brought since.
    var foreign: LaidTree?
    /// The state the work in this copy began on with what others brought
    /// since: what stands at the left of the whole of the work here.
    var whole: LaidTree?
    /// This state with the work brought from the copy the session came
    /// from, which got here a little later.
    var arrived: LaidTree?
    /// Whether the work in the copy the session came from got here; nil
    /// where it came from none, or while that is not known.
    var hasArrived: Bool?
    /// The copy the session came from went before its last state was taken,
    /// and nothing of what was done there is seen here.
    var isCut: Bool?

    struct Step: Codable, Equatable, Sendable {
        let from: String
        let to: String
        var mixed: [String] = []
    }

    /// What this state is compared by.
    var state: String? { arrived?.tree ?? capture.tree }
    var isWorkedOut: Bool { whole != nil }
}

/// A time the session worked without a stop in one copy.
struct SessionTurn: Codable, Equatable, Sendable {
    let id: Int
    let root: String
    let start: Int
    /// Nil while it goes on.
    var end: Int?
    /// What the journal of the copy's `HEAD` got meanwhile, kept as the
    /// turn ended: the journal goes with its copy.
    var journal: [RefJournal.Entry]?
    /// The commits of the project's other work then, when the turn merged
    /// anything.
    var claimed: [String] = []
    /// Another session worked in the same copy since the turn's last state.
    var isShared = false
}

/// A copy a session named as the one it works in, while it stood in
/// [folder]: gone elsewhere, it is where it stands again.
struct NamedCopy: Codable, Equatable, Sendable {
    let folder: String
    let root: String
}

/// The project whose tasks a session does in the copy of another of its
/// repositories (task 469).
struct SessionHome: Codable, Equatable, Sendable {
    /// The project as the trackers name it.
    let tracker: String
    /// The branch everybody's work comes to in the copy's repository, as the
    /// project lists it.
    let main: String?
}

/// What parts the work of a session.
enum SessionBoundaryKind: String, Codable, Sendable {
    /// The owner said something, or sent comments on the changes.
    case message
    /// The session took a task, or holds others than before.
    case task
    /// The work stayed in a copy the session left.
    case end
}

struct SessionBoundary: Codable, Equatable, Sendable {
    let id: Int
    let kind: SessionBoundaryKind
    let at: Int
    /// The state it stands at; nil where it was not taken.
    var snap: Int?
    /// Why there is no state.
    var failed: String?
    /// The owner's words, and the number of their record in the
    /// Conversation.
    var said: String?
    var saidOf: Int?
    /// The tasks the session holds from here on.
    var tasks: [Int] = []
    /// The packet of the owner's comments it is.
    var packet: Int?
    /// The work goes on after the same words in another copy.
    var isContinued = false
}

/// Everything kept of a session's changes, `changes.json` in its folder of
/// the store. See `docs/records/2026-12-24-session-changes-design.md`.
struct SessionChangeRecord: Codable, Equatable, Sendable {
    static let version = 1

    var version = SessionChangeRecord.version
    /// Eight letters that name the record: a session may have several, one
    /// for each repository and each time it began anew.
    let id: String
    let project: String
    /// The session, `<vendor>-<id>`.
    let session: String
    /// The session had messages before its changes were kept.
    var isLate = false
    var turns: [SessionTurn] = []
    var snaps: [SessionSnap] = []
    var boundaries: [SessionBoundary] = []
    /// The owner's last words, for a stretch that begins with no new ones.
    var said: String?
    var saidOf: Int?
    /// The counts of the stretches between boundaries, `<from>-<to>`.
    var counts: [String: ChangeCount] = [:]
    var renames: [String: [[String]]] = [:]
    /// The texts the owner's comments stand on.
    var kept: [String] = []
    /// The copy the session said its work is in.
    var named: NamedCopy?
    /// Nil while the session stands in the repository its work is in.
    var home: SessionHome?

    init(project: String, session: String, id: String = SessionChangeRecord.name()) {
        self.project = project
        self.session = session
        self.id = id
    }

    /// Letters no two of which are easily taken for one another: the owner
    /// and the session read them.
    static func name() -> String { String((0..<8).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! }) }

    var isOpen: Bool { turns.last.map { $0.end == nil } ?? false }

    /// The tasks the session held at the last boundary.
    var tasks: [Int] { boundaries.last { $0.kind != .end }?.tasks ?? [] }

    /// Every task it ever held.
    var allTasks: Set<Int> { Set(boundaries.flatMap(\.tasks)) }

    func place(of snap: Int?) -> Int? { snap.flatMap { id in snaps.firstIndex { $0.id == id } } }

    /// The commits written in the copies by turn [last] and before it.
    func made(through last: Int) -> [String] {
        var seen: Set<String> = []
        return turns.filter { $0.id <= last }.flatMap { $0.journal ?? [] }.compactMap { entry in
            TaskOwnership.action(entry.message).isWritten && seen.insert(entry.new).inserted ? entry.new : nil
        }
    }
}
