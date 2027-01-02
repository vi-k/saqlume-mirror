import Foundation

/// A session as the book of those that go on by themselves sees it.
struct ResumeRow: Equatable, Sendable {
    /// Whether saqlume may tell it to go on: its own, begun by the owner,
    /// one whose console the window can bring up.
    var mayGoOn: Bool
    /// A periodic task's run goes in it, or failed in it: `RoutineDesk` looks
    /// after it.
    var holdsRun = false
    /// A turn goes, or it asks the owner something.
    var busy = false
    var login: String? = nil
    /// When its process began; none of an unloaded one.
    var startedAt: Date? = nil
    /// Codex in a terminal of another program: the window types nothing
    /// there.
    var outOfReach = false
}

/// What a session that goes on by itself waits for, on its row (task 642):
/// it does not call the owner meanwhile.
struct ResumeMark: Codable, Equatable, Sendable {
    /// Of this error alone: the window types the words only while the row
    /// carries the one it was asked for.
    let episode: String
    /// `ResumeBook.Why`.
    let why: String
}

/// What is known of a login's limits (`LoginRateLimits`).
struct ResumeLimits: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        var used: Double
        var resetsAt: Date?
    }

    /// None: never polled, the windows are what its sessions said.
    var polledAt: Date?
    /// The account's windows and the limits of single models.
    var windows: [Window]
}

/// The world as one tick finds it.
struct ResumeWorld: Sendable {
    var now: Date
    /// The Mac has not slept for a minute (`RoutineBook.awakeForASession`).
    var awake = true
    var hasNameService = true
    /// The helper goes over the processes, so a session it does not name is
    /// gone.
    var sessionsSeen = true
    /// By holder, `claude <conversation>` or `codex <thread>`.
    var rows: [String: ResumeRow] = [:]
    /// By agent and login (`ResumeBook.account`).
    var limits: [String: ResumeLimits] = [:]
}

/// The sessions an error stopped and that go on by themselves once it is
/// over (task 642): which wait, for what, and when each is told to go on.
/// And those Claude Code's note of the limit told to wrap up, with no error
/// at the turn's end (task 666): each such end is a wait for the reset, while
/// the note is in force and work is left.
///
/// Pure: the time, the sessions and the network come in as arguments.
/// `LiveHelperDaemon+Resume` feeds it and carries out what it says.
struct ResumeBook: Equatable, Sendable {
    /// How many times in a row a session is told to go on with no step made
    /// between.
    static let mostAttempts = 3
    /// How long an error waits for its session's row and for the window to
    /// call the session saqlume's own.
    static let claimedWithin: TimeInterval = 120
    /// How long the row of an error of the login may still show the process
    /// before the one that failed.
    static let rowSettles: TimeInterval = 15
    /// How long after the words went a turn may take to begin.
    static let beginsWithin: TimeInterval = 120
    /// How long a turn told to go on is waited for once the session stands
    /// idle: its end was not heard.
    static let endHeardWithin: TimeInterval = 600
    /// How long a session has to be missing before it is forgotten.
    static let forgottenAfter: TimeInterval = 600
    /// When words that did not go are tried again.
    static let refusedPause: TimeInterval = 60
    /// Between two sessions of one login.
    static let betweenSessions: TimeInterval = 20
    /// After the reset a limit names.
    static let afterReset: TimeInterval = 60
    /// How much later than the error a poll was asked for its numbers to be
    /// of after it, and how long it is believed.
    static let pollAfterError: TimeInterval = 60
    /// How long a note is kept: the week's limit resets within it.
    static let noteKept: TimeInterval = 8 * 86_400
    static let pollBelieved: TimeInterval = 1_200
    /// Between tries where nothing says the error is over.
    static let blindLimit: [TimeInterval] = [900, 3_600, 10_800]
    static let blindConnection: [TimeInterval] = [600, 3_600, 10_800]
    static let overloadPauses: [TimeInterval] = [60, 180, 600]
    /// After an error that came again though the server answers.
    static let connectionPauses: [TimeInterval] = [0, 60, 300]
    /// Between the questions whether the server answers.
    static let serverPauses: [TimeInterval] = [5, 10, 15, 60]

    enum Phase: String, Codable, Sendable {
        /// No row, or none known for saqlume's own yet.
        case unclaimed
        case armed
        /// The window was asked to type the words and has not answered.
        case sending
        /// They went, or may have.
        case sent
        /// Waits no more, but for another login.
        case parked
    }

    /// What the session waits for, as its row says it.
    enum Why: String, Codable, Sendable {
        case limit, connection, overload
        case youngLogin = "young_login"
        case newLogin = "new_login"
    }

    /// Why this moment: what the next error of the same kind means depends
    /// on it.
    enum Ground: String, Codable, Sendable {
        case known, poll, blind
    }

    struct Entry: Codable, Equatable, Sendable {
        /// Of this error alone: a new one has another.
        var episode: String
        var cause: ResumeCause
        var failedAt: Date
        var phase: Phase
        var login: String? = nil
        var resetsAt: Date? = nil
        /// Not told before, whatever else says it may.
        var notBefore: Date? = nil
        /// A poll that says there is room is not believed before: the last
        /// one that said so was wrong of this session's model.
        var pollFrom: Date? = nil
        var attempts = 0
        /// Tries made with nothing known, and refusals by the limit.
        var blind = 0
        /// The login is another since the error.
        var newLogin = false
        var ground: Ground? = nil
        var sentAt: Date? = nil
        var beganAt: Date? = nil
        /// A step was made in the turn it was told to begin.
        var stepped = false
        /// `ResumeRow.outOfReach`: it calls meanwhile. Optional for the files
        /// written before it.
        var outOfReach: Bool? = nil

        var why: Why? {
            if newLogin { return .newLogin }
            return switch cause {
            case .limit: .limit
            case .connection: .connection
            case .overload: .overload
            case .youngLogin: .youngLogin
            case .login: nil
            }
        }
    }

    /// What outlives the helper.
    struct Saved: Codable, Equatable, Sendable {
        /// Since when sessions go on by themselves; none while they do not.
        var enabledSince: Date?
        var entries: [String: Entry]
        /// Claude Code's notes of the limit, by holder (task 666). This and
        /// the next are optional for the files written before them.
        var notes: [String: Note]? = nil
        /// Since when the notes count: a session that stopped by one before
        /// the helper knew of them is left alone.
        var notesSince: Date? = nil
    }

    /// The last note that told a session to wrap up.
    struct Note: Codable, Equatable, Sendable {
        var at: Date
        /// The owner's message came since, they stopped the session, or it
        /// was told to go on: the note holds no more.
        var spent: Bool? = nil
        /// When the session was asked whether it has work left: once a note.
        var askedAt: Date? = nil
        /// Whether it has, as it said last; none before it said.
        var goesOn: Bool? = nil
    }

    /// A session to be told to go on.
    struct Step: Equatable, Sendable {
        let holder: String
        let episode: String
        let why: Why
    }

    enum Outcome: Sendable { case went, refused, unknown }

    private struct Server: Equatable, Sendable {
        var askedAt: Date?
        var asked = 0
        var answeredAt: Date?
    }

    private(set) var saved: Saved
    private var servers: [String: Server] = [:]
    private var missingSince: [String: Date] = [:]
    /// By account: when words last went to a session of it.
    private var lastSent: [String: Date] = [:]
    /// The wait before the one that stands, of a session told to go on: what
    /// its error counts for is found anew once it proves to be of the limit.
    private var followed: [String: Entry] = [:]
    /// When the last turn of each session began, as the helper heard it.
    private(set) var turns: [String: Date] = [:]
    /// When each session's notes were last spent: one not read yet may be
    /// from before.
    private var notesSpent: [String: Date] = [:]

    init(_ saved: Saved = Saved(enabledSince: nil, entries: [:])) {
        self.saved = saved
        // The helper that asked the window is gone: the words may have gone.
        for (holder, entry) in saved.entries where entry.phase == .sending {
            self.saved.entries[holder]?.phase = .sent
            self.saved.notes?[holder]?.spent = true
        }
    }

    static func agent(_ holder: String) -> String { String(holder.prefix { $0 != " " }) }
    static func account(_ agent: String, _ login: String?) -> String { "\(agent) \(login ?? "")" }

    func entry(_ holder: String) -> Entry? { saved.entries[holder] }

    /// What [holder] waits for before it goes on by itself: its row does not
    /// call the owner meanwhile. None once it waits no more.
    func resuming(_ holder: String) -> ResumeMark? {
        guard let entry = saved.entries[holder], entry.outOfReach != true, let why = entry.why else { return nil }
        let waits = switch entry.phase {
        case .armed, .sending: true
        case .sent: entry.beganAt == nil
        case .unclaimed, .parked: false
        }
        return waits ? ResumeMark(episode: entry.episode, why: why.rawValue) : nil
    }

    /// Of every session that waits, by holder.
    var marks: [String: ResumeMark] {
        saved.entries.keys.reduce(into: [:]) { marks, holder in marks[holder] = resuming(holder) }
    }

    /// The accounts whose limits are worth a poll now.
    var awaitedAccounts: Set<String> {
        Set(saved.entries.compactMap { holder, entry in
            entry.phase == .armed && entry.why == .limit ? Self.account(Self.agent(holder), entry.login) : nil
        })
    }

    // MARK: - The switch

    /// Turned off, every wait ends and the sessions call. Turned on, errors
    /// from before are left alone.
    mutating func enable(_ on: Bool, at now: Date) {
        if on {
            if saved.enabledSince == nil { saved.enabledSince = now }
            if saved.notesSince == nil { saved.notesSince = now }
            if let notes = saved.notes, notes.contains(where: { now.timeIntervalSince($0.value.at) > Self.noteKept }) {
                let kept = notes.filter { now.timeIntervalSince($0.value.at) <= Self.noteKept }
                saved.notes = kept.isEmpty ? nil : kept
            }
        } else {
            saved = Saved(enabledSince: nil, entries: [:])
            missingSince = [:]
            followed = [:]
        }
    }

    // MARK: - What the sessions say

    /// A turn of [holder] ended on an error with an end that can be seen.
    mutating func failed(
        _ holder: String, cause: ResumeCause, at: Date, resetsAt: Date? = nil, episode: String,
        row: ResumeRow?
    ) {
        guard let since = saved.enabledSince, at >= since else { return }
        let before = saved.entries[holder]
        if let before, before.failedAt >= at { return }
        var entry = Entry(episode: episode, cause: cause, failedAt: at, phase: .unclaimed)
        entry.resetsAt = resetsAt.flatMap { $0 > at ? $0 : nil }
        if let before, before.phase == .sent || before.phase == .sending {
            followed[holder] = before
            follow(before, by: &entry)
        } else if let before {
            // Said again with no turn between: nothing was tried.
            entry.attempts = before.attempts
            entry.blind = before.blind
            entry.pollFrom = before.pollFrom
        }
        saved.entries[holder] = entry
        if before == nil { missingSince[holder] = nil }
        claim(holder, row: row, now: at)
    }

    // MARK: - The note of the limit

    /// The last note in the conversation of [holder].
    mutating func noted(_ holder: String, _ note: ClaudeLimitNote) {
        guard let since = saved.notesSince, note.at >= since else { return }
        if let known = saved.notes?[holder], known.at >= note.at { return }
        switch note.kind {
        case .release:
            saved.notes?[holder] = nil
            if saved.notes?.isEmpty == true { saved.notes = nil }
        case .wrapUp:
            if let spent = notesSpent[holder], note.at <= spent { return }
            saved.notes = (saved.notes ?? [:]).merging([holder: Note(at: note.at)]) { $1 }
        }
    }

    /// The note that [holder] stands under; none once it is spent.
    func note(_ holder: String) -> Note? {
        saved.notes?[holder].flatMap { $0.spent == true ? nil : $0 }
    }

    /// The session of [holder] is asked whether it has work left.
    mutating func asksOfNote(_ holder: String, at: Date) { saved.notes?[holder]?.askedAt = at }

    /// The owner spoke to [holder] or stopped it, or it was told to go on.
    mutating func spendNote(_ holder: String, at: Date) {
        notesSpent[holder] = at
        saved.notes?[holder]?.spent = true
    }

    /// A turn of [holder] ended well under a note, with [word] of its wait
    /// standing: it waits for the reset, unless it said since it was asked
    /// that it needs the owner. Asked and silent, or never asked, it waits:
    /// better told to go on for nothing than left with its work undone. One
    /// that waits for work of its own is woken by it, and its next end is
    /// weighed anew.
    mutating func wrappedUp(_ holder: String, word: SessionWait?, episode: String, row: ResumeRow?, at: Date) {
        guard let note = note(holder) else { return ended(holder, answered: true, at: at) }
        let answered = note.askedAt.flatMap { asked in word.map { $0.saidAt.date >= asked } } ?? false
        var goesOn = note.goesOn ?? true
        switch word?.whom {
        case .limit:
            goesOn = true
            saved.notes?[holder]?.goesOn = true
        case .owner where answered:
            goesOn = false
            saved.notes?[holder]?.goesOn = false
        case .own where answered:
            goesOn = false
        default:
            break
        }
        guard goesOn else { return ended(holder, answered: true, at: at) }
        heard(Self.agent(holder), at: at)
        failed(holder, cause: .limit, at: at, episode: episode, row: row)
    }

    /// The error came though the session had been told to go on: whether
    /// that was an attempt spent.
    private func follow(_ before: Entry, by entry: inout Entry) {
        entry.attempts = before.stepped ? 0 : before.attempts
        entry.blind = before.stepped ? 0 : before.blind
        switch entry.cause {
        case .limit where before.cause == .limit && !before.newLogin:
            entry.blind += 1
            if before.ground == .poll {
                entry.pollFrom = entry.resetsAt.map { $0.addingTimeInterval(Self.afterReset) }
                    ?? entry.failedAt.addingTimeInterval(Self.pause(Self.blindLimit, before.blind))
            }
        case .limit:
            break
        case .connection where before.ground == .blind:
            entry.blind += 1
        case .youngLogin where before.cause == .youngLogin:
            // One attempt: the login has ended after all.
            entry.cause = .login
        default:
            if !before.stepped { entry.attempts += 1 }
        }
    }

    /// A turn of [holder] began. [ours] when the words may be the window's,
    /// [byOwner] when they are the owner's.
    mutating func began(_ holder: String, ours: Bool, byOwner: Bool = false, at: Date) {
        turns[holder] = at
        if byOwner { spendNote(holder, at: at) }
        // Under a note such a turn ends in the same wait, its tries kept.
        if !byOwner, let entry = saved.entries[holder], entry.phase == .armed, entry.cause == .limit,
           note(holder) != nil { return }
        guard var entry = saved.entries[holder], at >= entry.failedAt else { return }
        guard ours, entry.phase == .sending || entry.phase == .sent, entry.beganAt == nil else {
            forget(holder)
            return
        }
        entry.beganAt = at
        saved.entries[holder] = entry
    }

    /// A tool of the session's own turn has run.
    mutating func stepped(_ holder: String, at: Date) {
        heard(Self.agent(holder), at: at)
        guard let entry = saved.entries[holder], entry.phase == .sent, let began = entry.beganAt, at >= began
        else { return }
        saved.entries[holder]?.stepped = true
    }

    /// A turn of [holder] ended well, or the owner cut it or cleared the
    /// conversation: nothing is left to wait for.
    mutating func ended(_ holder: String, answered: Bool, at: Date) {
        if answered { heard(Self.agent(holder), at: at) }
        guard let entry = saved.entries[holder], at >= entry.failedAt else { return }
        forget(holder)
    }

    private mutating func forget(_ holder: String) {
        saved.entries[holder] = nil
        missingSince[holder] = nil
        followed[holder] = nil
    }

    /// The owner stopped the session of [holder]: it is not told to go on,
    /// under another login neither.
    mutating func stopped(_ holder: String, at: Date) {
        spendNote(holder, at: at)
        forget(holder)
    }

    /// When the limit [holder] waits for resets, found after its error: one
    /// that did not say it was a limit is one, and no attempt spent.
    mutating func learned(_ holder: String, episode: String, resetsAt: Date) {
        guard var entry = saved.entries[holder], entry.episode == episode, resetsAt > entry.failedAt else { return }
        entry.resetsAt = resetsAt
        if entry.cause == .overload {
            entry.cause = .limit
            if let before = followed[holder] { follow(before, by: &entry) }
            if entry.phase == .parked, entry.attempts < Self.mostAttempts { entry.phase = .armed }
        }
        if entry.pollFrom != nil { entry.pollFrom = resetsAt.addingTimeInterval(Self.afterReset) }
        saved.entries[holder] = entry
    }

    // MARK: - The server

    /// The agent's server answered one of its sessions, or the helper.
    private mutating func heard(_ agent: String, at: Date) {
        servers[agent, default: Server()].answeredAt = max(at, servers[agent]?.answeredAt ?? at)
    }

    /// The agents whose server is to be asked now whether it answers.
    func serversToAsk(_ world: ResumeWorld) -> [String] {
        guard world.awake, world.hasNameService else { return [] }
        let waiting = saved.entries.filter { holder, entry in
            entry.phase == .armed && entry.why == .connection && !answers(Self.agent(holder), after: entry.failedAt)
        }
        let latest = Dictionary(grouping: waiting) { Self.agent($0.key) }
            .compactMapValues { $0.map(\.value.failedAt).max() }
        return latest.compactMap { agent, failedAt in
            let server = servers[agent]
            // An error since the last question begins the count anew.
            let fresh = server?.askedAt.map { $0 < failedAt } ?? true
            let from = fresh ? failedAt : server?.askedAt ?? failedAt
            let pause = Self.pause(Self.serverPauses, fresh ? 0 : server?.asked ?? 0)
            return world.now >= from.addingTimeInterval(pause) ? agent : nil
        }.sorted()
    }

    /// The helper asks the server of [agent] at [at].
    mutating func asks(_ agent: String, at: Date) {
        let newest = saved.entries.filter { Self.agent($0.key) == agent && $0.value.why == .connection }
            .map(\.value.failedAt).max()
        var server = servers[agent] ?? Server()
        let fresh = server.askedAt.map { asked in newest.map { asked < $0 } ?? false } ?? true
        server.asked = fresh ? 1 : server.asked + 1
        server.askedAt = at
        servers[agent] = server
    }

    /// The server answered the question asked at [at].
    mutating func answered(_ agent: String, at: Date) { heard(agent, at: at) }

    private func answers(_ agent: String, after moment: Date) -> Bool {
        servers[agent]?.answeredAt.map { $0 > moment } ?? false
    }

    // MARK: - A tick

    /// Who is told to go on now, the longest stopped first and one of an
    /// account at a time; one whose words did not go stands behind those not
    /// asked since. The caller says `sends` of each before it asks the
    /// window, and `sent` after.
    mutating func tick(_ world: ResumeWorld) -> [Step] {
        for holder in saved.entries.keys.sorted() { look(holder, world) }
        guard world.awake else { return [] }

        var taken = Set(saved.entries.compactMap { holder, entry in
            entry.phase == .sending ? Self.account(Self.agent(holder), entry.login) : nil
        })
        // One session tries a server nobody knows to answer.
        var tried = Set(saved.entries.compactMap { holder, entry in
            entry.ground == .blind && entry.why == .connection && (entry.phase == .sending || entry.phase == .sent)
                ? Self.agent(holder) : nil
        })
        var steps: [Step] = []
        let line = saved.entries.sorted {
            ($0.value.notBefore ?? .distantPast, $0.value.failedAt, $0.key)
                < ($1.value.notBefore ?? .distantPast, $1.value.failedAt, $1.key)
        }
        for (holder, entry) in line {
            guard entry.phase == .armed, let why = entry.why, let row = world.rows[holder], !row.busy,
                  !row.outOfReach,
                  entry.notBefore.map({ $0 <= world.now }) ?? true,
                  let ground = due(holder, entry, row, world)
            else { continue }
            let account = Self.account(Self.agent(holder), entry.login)
            if taken.contains(account) { continue }
            if let last = lastSent[account], world.now.timeIntervalSince(last) < Self.betweenSessions { continue }
            if why == .connection, ground == .blind, !tried.insert(Self.agent(holder)).inserted { continue }
            taken.insert(account)
            saved.entries[holder]?.ground = ground
            steps.append(Step(holder: holder, episode: entry.episode, why: why))
        }
        return steps
    }

    /// The window is about to be asked: written to disk before it is.
    mutating func sends(_ step: Step, at now: Date) {
        guard saved.entries[step.holder]?.episode == step.episode else { return }
        saved.entries[step.holder]?.phase = .sending
        saved.entries[step.holder]?.sentAt = now
        saved.entries[step.holder]?.beganAt = nil
        saved.entries[step.holder]?.stepped = false
        lastSent[Self.account(Self.agent(step.holder), saved.entries[step.holder]?.login)] = now
    }

    /// What became of the words.
    mutating func sent(_ step: Step, _ outcome: Outcome, at now: Date) {
        guard let entry = saved.entries[step.holder], entry.episode == step.episode, entry.phase == .sending
        else { return }
        // The turn's own beginning is heard before the window's answer.
        let account = Self.account(Self.agent(step.holder), entry.login)
        if outcome == .refused, entry.beganAt == nil {
            // Nothing went: the next of the login need not wait.
            lastSent[account] = nil
            saved.entries[step.holder]?.phase = .armed
            saved.entries[step.holder]?.sentAt = nil
            saved.entries[step.holder]?.notBefore = now.addingTimeInterval(Self.refusedPause)
        } else {
            // From here, not from the asking: a console may take long to
            // come up.
            lastSent[account] = now
            saved.entries[step.holder]?.phase = .sent
            spendNote(step.holder, at: entry.sentAt ?? now)
        }
    }

    /// What the tick finds of one session before anybody is told.
    private mutating func look(_ holder: String, _ world: ResumeWorld) {
        guard let entry = saved.entries[holder] else { return }
        let row = world.rows[holder]
        if entry.phase == .unclaimed {
            claim(holder, row: row, now: world.now)
            if saved.entries[holder]?.phase == .unclaimed,
               world.now.timeIntervalSince(entry.failedAt) > Self.claimedWithin { forget(holder) }
            return
        }
        guard let row else {
            guard world.sessionsSeen else { return }
            let since = missingSince[holder] ?? world.now
            missingSince[holder] = since
            if world.now.timeIntervalSince(since) >= Self.forgottenAfter { forget(holder) }
            return
        }
        missingSince[holder] = nil
        if row.holdsRun {
            forget(holder)
            return
        }
        switch entry.phase {
        case .armed, .parked:
            saved.entries[holder]?.outOfReach = row.outOfReach ? true : nil
            if row.login != entry.login { moved(holder, to: row.login, world) }
        case .sent:
            let sentAt = entry.sentAt ?? entry.failedAt
            if let began = entry.beganAt {
                if !row.busy, world.now.timeIntervalSince(began) > Self.endHeardWithin { forget(holder) }
            } else if !row.busy, world.now.timeIntervalSince(sentAt) > Self.beginsWithin {
                // Words lost on the way, or typed where no turn begins.
                saved.entries[holder]?.attempts += 1
                saved.entries[holder]?.phase = entry.attempts + 1 >= Self.mostAttempts ? .parked : .armed
            }
        case .sending, .unclaimed:
            break
        }
    }

    /// The row of an error's session is here, or not yet.
    private mutating func claim(_ holder: String, row: ResumeRow?, now: Date) {
        guard var entry = saved.entries[holder], let row else { return }
        if row.holdsRun {
            forget(holder)
            return
        }
        guard row.mayGoOn else { return }
        if entry.cause == .youngLogin {
            // The error comes before the row of the new process: the row is
            // still of the conversation unloaded, or of the process before.
            let passed = now.timeIntervalSince(entry.failedAt)
            if let startedAt = row.startedAt {
                if entry.failedAt.timeIntervalSince(startedAt) >= ResumeCause.youngFor {
                    if passed < Self.rowSettles {
                        // A login changed meanwhile is seen as changed.
                        saved.entries[holder]?.login = entry.login ?? row.login
                        return
                    }
                    entry.cause = .login
                }
            } else if passed <= Self.claimedWithin {
                return
            } else {
                entry.cause = .login
            }
        }
        entry.login = entry.login ?? row.login
        entry.outOfReach = row.outOfReach ? true : nil
        entry.phase = entry.cause == .login || entry.attempts >= Self.mostAttempts ? .parked : .armed
        saved.entries[holder] = entry
    }

    /// The session stands under another login since its error.
    private mutating func moved(_ holder: String, to login: String?, _ world: ResumeWorld) {
        guard var entry = saved.entries[holder] else { return }
        entry.login = login
        if [.limit, .login, .youngLogin].contains(entry.cause) {
            entry.attempts = 0
            entry.blind = 0
            entry.pollFrom = nil
            entry.notBefore = nil
            entry.phase = .armed
            let full = world.limits[Self.account(Self.agent(holder), login)].map { Self.full($0, at: world.now) } ?? []
            entry.newLogin = full.isEmpty
            if !full.isEmpty {
                entry.cause = .limit
                entry.resetsAt = full.compactMap(\.resetsAt).max()
            }
        }
        saved.entries[holder] = entry
    }

    /// The windows used up at [now], each till a minute after its reset, or
    /// longer when a poll made after it still says so.
    private static func full(_ limits: ResumeLimits, at now: Date) -> [ResumeLimits.Window] {
        limits.windows.filter { window in
            guard window.used >= 100 else { return false }
            guard let resetsAt = window.resetsAt else { return limits.polledAt != nil }
            return now < resetsAt.addingTimeInterval(afterReset) || limits.polledAt.map { $0 >= resetsAt } ?? false
        }
    }

    private static func pause(_ pauses: [TimeInterval], _ index: Int) -> TimeInterval {
        pauses[min(max(0, index), pauses.count - 1)]
    }

    /// Whether the error of [entry] is over, and how that is known.
    private func due(_ holder: String, _ entry: Entry, _ row: ResumeRow, _ world: ResumeWorld) -> Ground? {
        let now = world.now
        // A young process fails under another login too.
        if entry.newLogin, entry.cause != .youngLogin { return .known }
        func past(_ pause: TimeInterval) -> Bool { now >= entry.failedAt.addingTimeInterval(pause) }
        switch entry.cause {
        case .login:
            return nil
        case .overload:
            return past(Self.pause(Self.overloadPauses, entry.attempts)) ? .known : nil
        case .youngLogin:
            return (row.startedAt.map { now.timeIntervalSince($0) >= ResumeCause.youngFor } ?? true) ? .known : nil
        case .connection:
            guard world.hasNameService else { return nil }
            if answers(Self.agent(holder), after: entry.failedAt) {
                return past(Self.pause(Self.connectionPauses, entry.attempts)) ? .known : nil
            }
            return past(Self.pause(Self.blindConnection, entry.blind)) ? .blind : nil
        case .limit:
            if let limits = world.limits[Self.account(Self.agent(holder), entry.login)],
               let polledAt = limits.polledAt,
               polledAt >= entry.failedAt.addingTimeInterval(Self.pollAfterError),
               now.timeIntervalSince(polledAt) <= Self.pollBelieved {
                if !Self.full(limits, at: now).isEmpty { return nil }
                if entry.pollFrom.map({ now >= $0 }) ?? true { return .poll }
                return nil
            }
            if let resetsAt = entry.resetsAt {
                return now >= resetsAt.addingTimeInterval(Self.afterReset) ? .known : nil
            }
            return past(Self.pause(Self.blindLimit, entry.blind)) ? .blind : nil
        }
    }
}
