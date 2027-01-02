import Foundation

/// A moment kept as the protocol writes it, to the millisecond. The summary
/// book's own dates lose their fractions on disk, and the window tells one
/// wait from the next by its beginning: a helper restarted would name the
/// same wait anew and ring again (task 529).
struct ExactMoment: Codable, Equatable, Comparable, Sendable {
    let date: Date

    init(_ date: Date) {
        self.date = Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let date = ProtocolCodec.moment(from: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a moment")
        }
        self.init(date)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ProtocolCodec.wireMoment(date))
    }

    static func < (a: ExactMoment, b: ExactMoment) -> Bool { a.date < b.date }
}

/// What a session said it waits for when its turn ends (`set_summary`'s
/// `waiting`, task 529): the owner, or work of its own that will wake it. The
/// owner's words of 2026-12-26: «можем с помощью mcp наладить контакт, чтобы
/// сессия сама говорила, когда она ждёт, а когда нет?».
struct SessionWait: Codable, Equatable, Sendable {
    enum Whom: String, Codable, Sendable {
        /// Without the owner's answer the work goes no further.
        case owner
        /// Something else wakes the session: it calls nobody.
        case own
        /// A note of the limit told it to wrap up, and it has work left that
        /// needs nobody: it goes on after the reset (task 666). Without such
        /// a note in force it waits for the owner (`onRow`).
        case limit

        /// As the row says it: where the limit is what it waits for, the row
        /// says that by `AgentSession.resuming`, and elsewhere the owner has
        /// to let it go on.
        var onRow: Whom { self == .limit ? .owner : self }
    }

    let whom: Whom
    /// What it waits for, in the session's words.
    let what: String
    /// When it was said last.
    var saidAt: ExactMoment
    /// The end of the turn it was said in, and the name of the wait from
    /// then on: neither a turn that said nothing nor a restart moves it.
    var since: ExactMoment?
    /// The start of a turn the owner did not begin, while it goes on: the
    /// word stands again if the turn says nothing to the owner.
    var carriedAt: ExactMoment?
    /// When something is wrong if it still waits; none given, none.
    var term: Term?
    /// The term said again with the same words in a turn that carries the
    /// wait: it counts if that turn ends on other work than the wait began
    /// with, a second build after the first.
    var renewal: Term?
    /// What was to wake the session when the wait began: ids of tasks,
    /// `review`, `queue:<device>`, `timer`.
    var basis: [String]
    /// The owner has seen its call.
    var seen: Bool

    /// A wait's limit: [seconds] from [from], the Mac awake.
    struct Term: Codable, Equatable, Sendable {
        var seconds: TimeInterval
        var from: ExactMoment
        /// The clock that stops while the Mac sleeps, at [from].
        var uptime: TimeInterval
    }

    /// The limits a session may give: the book keeps a summary three days.
    static let shortestTerm: TimeInterval = 60
    static let longestTerm: TimeInterval = 48 * 3_600

    /// Whether the word holds: its turn is over and no other goes on.
    var stands: Bool { since != nil && carriedAt == nil }

    /// When the wait is overdue, the Mac's sleep left out: the work slept
    /// with it. A clock that went back is another boot's.
    func until(now: Date, uptime nowUp: TimeInterval) -> Date? {
        guard let term else { return nil }
        let awake = nowUp - term.uptime
        let slept = awake < 0 ? 0 : now.timeIntervalSince(term.from.date) - awake
        let extra = slept > LiveHelperDaemon.shortestSleepWorthNoticing ? slept : 0
        return term.from.date.addingTimeInterval(term.seconds + extra)
    }
}

/// What a row says of the wait its session named (`AgentSession.waiting`).
struct WaitMark: Codable, Equatable, Sendable {
    /// `SessionWait.Whom`.
    let `for`: String
    /// Nothing while the wait is only [carried].
    var what: String? = nil
    /// The wait's beginning and its name: the window calls once by it.
    let since: Date
    var until: Date? = nil
    /// The limit passed, and the work it was given for still goes on.
    var overdue: Bool? = nil
    /// A turn the owner did not begin goes on, and may end in this wait.
    var carried: Bool? = nil

    var isOwn: Bool { self.for == SessionWait.Whom.own.rawValue }
}

/// What the tracker of sessions is told of a session's word before a cycle.
struct HeardWait: Equatable, Sendable {
    let word: SessionWait
    let until: Date?
    /// A review, a phone's queue or a phone given will wake the session.
    let hasWaker: Bool
    /// The process whose timers will, if any stand.
    let timersOf: HookEvent.Process?
    /// The last `Stop` named tasks still out. Trusted only until the agent's
    /// own file has had time to say so.
    var tasksOut = false
}

/// `waiting` of `set_summary` as the session wrote it.
struct SessionWaitWord: Equatable, Sendable {
    var whom: String?
    var what: String?
    var overdueIn: String?
}

/// A session's word of its wait and the turn it is weighed by. The order is
/// the events' own moments, not their coming: the hooks and the MCP call go
/// different ways.
struct SessionWaitState: Codable, Equatable, Sendable {
    static let review = "review"
    static let timer = "timer"
    static func queue(_ device: String) -> String { "queue:\(device)" }

    var word: SessionWait?
    /// The session's `set_summary` has the field: only such a session is
    /// asked for it.
    var knows = false
    /// The field takes `limit` (task 666). Optional for the files written
    /// before it.
    var knowsLimit: Bool?
    var turnStartedAt: ExactMoment?
    /// The turn told the owner something before the guard sent it back: its
    /// next `Stop`, empty as it is asked to be, is no silent one.
    var spoke = false
    /// Whether the turn of the last `Stop` told them something: [spoke], once
    /// the guard takes that `Stop` back. Kept apart, or the next turn, whose
    /// beginning was not heard, would pass for one that spoke.
    var stopSpoke: Bool?
    var stopAt: ExactMoment?
    /// The state [stopped] found, for the guard's word that takes the stop
    /// back.
    var stopBefore: ExactMoment?
    var wordBefore: SessionWait?
    /// The guard's word that came before its `Stop`.
    var sentBackAt: ExactMoment?
    /// The background tasks and the timers the last `Stop` named, and the
    /// process they live in: a conversation taken up in another has not all
    /// of its timers back.
    var tasks: [String] = []
    var timers = 0
    var process: HookEvent.Process?
    /// When any of it last changed: the book forgets it with the summary.
    var touchedAt: ExactMoment

    init(touchedAt: Date) { self.touchedAt = ExactMoment(touchedAt) }

    private static func pairs(_ a: ExactMoment, _ b: ExactMoment) -> Bool {
        SessionTracker.pairs(a.date, b.date)
    }

    private var turnIsOpen: Bool {
        turnStartedAt.map { start in stopAt.map { start > $0 } ?? true } ?? false
    }

    /// Whether timers of the last `Stop` still live in [process].
    func hasTimers(in process: HookEvent.Process?) -> Bool {
        timers > 0 && self.process != nil && self.process == process
    }

    /// The session said what it waits for. The same wait said again after its
    /// `Stop` stays that wait, whether the beginning of the notice's turn was
    /// heard or not: else every such turn that wrote «the check still runs»
    /// would ring again and count its time anew. [alive] is what can wake the
    /// session now.
    mutating func say(
        _ whom: SessionWait.Whom, what: String, overdueIn: TimeInterval?, at moment: Date, uptime: TimeInterval,
        alive: Set<String>
    ) {
        let at = ExactMoment(moment)
        touchedAt = max(touchedAt, at)
        let term = overdueIn.map { SessionWait.Term(seconds: $0, from: at, uptime: uptime) }
        if var same = word, same.since != nil, same.whom == whom, same.what == what,
           whom != .own || same.basis.isEmpty || !alive.isDisjoint(with: same.basis) {
            same.saidAt = at
            same.term = same.term ?? term
            same.renewal = term
            word = same
            return
        }
        word = SessionWait(
            whom: whom, what: what, saidAt: at, since: nil, carriedAt: nil, term: term, renewal: nil,
            basis: [], seen: false
        )
    }

    /// A message began a turn, the owner's or not.
    mutating func turnBegan(at moment: Date, byOwner: Bool) {
        let at = ExactMoment(moment)
        touchedAt = max(touchedAt, at)
        if byOwner {
            if let word, word.saidAt < at { self.word = nil }
        } else {
            // A notice heard while the turn goes on begins no other.
            guard !turnIsOpen, stopAt.map({ at > $0 }) ?? true else { return }
            if let word, word.saidAt < at { self.word?.carriedAt = at }
        }
        guard turnStartedAt.map({ at > $0 }) ?? true else { return }
        turnStartedAt = at
        spoke = false
        wordBefore = nil
        stopBefore = nil
    }

    /// The turn ended. [silent] says it told the owner nothing; [others] is
    /// what may wake the session besides its tasks and timers. [resumed] says
    /// a hook had sent the turn back: one not of Saqlume leaves the `Stop`
    /// before it standing, and what the turn then says is said to that hook,
    /// so the word that `Stop` left stands. The guard asks no second time.
    mutating func stopped(
        at moment: Date, silent: Bool, tasks: [String], timers: Int, process: HookEvent.Process?, others: Set<String>,
        resumed: Bool = false
    ) {
        let at = ExactMoment(moment)
        if let sentBackAt, Self.pairs(sentBackAt, at) {
            self.sentBackAt = nil
            spoke = spoke || !silent
            return
        }
        if let stopAt, Self.pairs(stopAt, at) || at < stopAt { return }
        touchedAt = max(touchedAt, at)
        self.tasks = tasks
        self.timers = timers
        self.process = process
        let start = turnIsOpen ? turnStartedAt : stopAt
        let sameTurn = resumed && !turnIsOpen && !spoke && word?.stands == true
        let quiet = silent && !spoke
        stopBefore = stopAt
        wordBefore = word
        stopAt = at
        spoke = false
        stopSpoke = !quiet
        guard var word else { return }
        guard quiet || sameTurn || start.map({ word.saidAt > $0 }) ?? true else {
            self.word = nil
            return
        }
        let alive = others.union(tasks)
        // The owner is waited for whatever else goes on or ends: the same
        // words are the same question, and one they saw stays seen.
        let basisIsGone = word.whom == .own && word.since != nil && !word.basis.isEmpty
            && (timers > 0 ? alive.union([Self.timer]) : alive).isDisjoint(with: word.basis)
        // Said again in this turn over other work: another wait.
        let isAnother = basisIsGone && start.map { word.saidAt > $0 } ?? false
        if word.since == nil || isAnother {
            word.since = at
            word.term = isAnother ? word.renewal : word.term
            word.seen = false
            // A timer beside other work would hold the time given for that
            // work after it is done.
            word.basis = alive.isEmpty && timers > 0 ? [Self.timer] : alive.sorted()
        } else if basisIsGone {
            word.term = nil
        }
        word.renewal = nil
        word.carriedAt = nil
        self.word = word
    }

    /// The session said it may be ended: it waits for nothing it named
    /// before, and no `Stop` taken back brings that word again.
    mutating func finished(at moment: Date) {
        let at = ExactMoment(moment)
        touchedAt = max(touchedAt, at)
        if let word, word.saidAt <= at { self.word = nil }
        if let wordBefore, wordBefore.saidAt <= at { self.wordBefore = nil }
    }

    /// The guard sent back the turn the `Stop` of [moment] ended: it goes on.
    mutating func sentBack(at moment: Date) {
        let at = ExactMoment(moment)
        guard let stopAt, Self.pairs(stopAt, at) else {
            sentBackAt = at
            return
        }
        if word.map({ $0.saidAt < stopAt }) ?? true { word = wordBefore }
        self.stopAt = stopBefore
        spoke = stopSpoke == true
        stopSpoke = nil
        wordBefore = nil
        stopBefore = nil
    }

    /// The turn was cut: by the owner's Esc or an error.
    mutating func cut(at moment: Date) {
        let at = ExactMoment(moment)
        guard stopAt.map({ at > $0 }) ?? true else { return }
        touchedAt = max(touchedAt, at)
        if let word, word.saidAt < at { self.word = nil }
        stopAt = at
        stopBefore = nil
        wordBefore = nil
        spoke = false
        stopSpoke = nil
    }

    /// Whether a word is left once the turn ends with the `Stop` of [moment],
    /// for the guard, which asks before or after that `Stop` is heard.
    func keepsAWord(afterStopAt moment: Date, silent: Bool) -> Bool {
        var after = self
        after.stopped(at: moment, silent: silent, tasks: [], timers: 0, process: nil, others: [])
        return after.word != nil
    }
}
