import Foundation

/// The two windows of a Claude Code subscription that its status line reports.
enum RateLimitWindowKind: String, Codable, CaseIterable, Sendable {
    case fiveHour = "five_hour"
    case sevenDay = "seven_day"
}

/// How much of a window is used and when it resets, as the status line or
/// the poll (`LimitsProbe`) says.
///
/// A window nobody has worked in since its reset has no reset yet: the poll
/// says 0% and no date (measured on c3, 2026-12-22, task 385). A status line
/// always says one.
///
/// `Codable` is for the snapshot only, where `resetsAt` is written as every
/// other moment of the snapshot is. The `rate_limits` route does not decode
/// it: there `resets_at` is whole Unix seconds, read by hand.
struct RateLimitWindow: Codable, Equatable, Sendable {
    var usedPercentage: Double
    var resetsAt: Date?

    /// Whether the window's reset has passed at `moment`; one with no reset
    /// yet has not.
    func isOver(at moment: Date) -> Bool {
        resetsAt.map { $0 <= moment } ?? false
    }
}

/// What only a poll says of a login (task 385): the sessions' words never
/// touch it, so it keeps a moment of its own.
struct PolledLimits: Codable, Equatable, Sendable {
    /// When the poll was asked.
    var at: Date
    /// The week's limit of single models, by the name the answer gives.
    var models: [ModelLimit] = []
    /// What is left of the credits; nothing where the answer has no balance.
    var credits: CreditBalance?
    /// How many credits that reset a limit the codex account has.
    var resetCredits: Int?

    struct ModelLimit: Codable, Equatable, Sendable {
        var name: String
        var usedPercentage: Double
        var resetsAt: Date?
    }

    struct CreditBalance: Codable, Equatable, Sendable {
        /// None when there is no end to them.
        var amount: Double?
        /// The money's code, as `USD`; none where credits are counted.
        var currency: String?
        var unlimited = false
    }
}

/// The body of the `rate_limits` route: what one session's status line said.
/// Either window may be missing, and both at once: Claude Code leaves out what
/// it does not know. The route carries the session's context too (task 94):
/// a key login has no limits and still a context, and one frame keeps the
/// bridge's time in the user's line what it was.
struct RateLimitReport: Equatable, Sendable {
    let sessionID: String
    let windows: [RateLimitWindowKind: RateLimitWindow]
    let timestamp: Date
    /// How full the session's context is; nothing before its first answer.
    var context: ContextWindow? = nil
    /// Whether the line said the session has no number now: `null` where
    /// the percentage stands, as after `/compact` until the next answer.
    /// The number kept before goes then.
    var contextCleared = false
    /// The login the status line's own process signs in with, as its
    /// environment names it: whose numbers these are. Nothing from a bridge
    /// that does not say it, and the session's row names the login then.
    ///
    /// The process's environment, not the one the helper reads off it: a
    /// background job's spare is started under any login and has the job's
    /// written into its environment at the handover, which its children, the
    /// status line among them, inherit (measured 2026-12-09, Claude Code
    /// 2.1.340: the spare's own environment named no login, its shell's
    /// `.claude-auth-2`). A job moved to another login runs its next line
    /// under the new one before the helper's cycle reads the job's saved
    /// login again (task 246).
    var login: ClaudeLogin? = nil
}

/// The limits of one login. Sessions of the same account share them, so they
/// are kept by login and not by session; `nil` is the shared login.
struct LoginRateLimits: Codable, Equatable, Sendable {
    let accountSlot: String?
    var windows: [RateLimitWindowKind: RateLimitWindow]
    /// When the windows last changed: the moment of the report that changed
    /// them. A report that only repeats them does not move it, or an idle
    /// session saying hour-old numbers every second would make them read as
    /// fresh. The database keeps the same moment, written only on a change.
    var receivedAt: Date
    /// When the windows were last known to be right: a poll's answer or a new
    /// answer of a session's model, though it said the same numbers. What
    /// «updated at» says and the bar's ages count from (task 385). An idle
    /// session's repeat does not move it, nor does a session's first word.
    var checkedAt: Date
    /// What the last poll alone said; nothing before one.
    var polled: PolledLimits?

    init(
        accountSlot: String?, windows: [RateLimitWindowKind: RateLimitWindow], receivedAt: Date,
        checkedAt: Date? = nil, polled: PolledLimits? = nil
    ) {
        self.accountSlot = accountSlot
        self.windows = windows
        self.receivedAt = receivedAt
        self.checkedAt = checkedAt ?? receivedAt
        self.polled = polled
    }

    /// How far `checkedAt` moves at least when nothing else does: a session at
    /// work confirms its numbers with every message, and each move is written
    /// and published.
    static let checkedStep: TimeInterval = 60

    /// Moves `checkedAt` on to `moment` if it is a step later; whether it did.
    mutating func check(at moment: Date) -> Bool {
        guard moment.timeIntervalSince(checkedAt) >= Self.checkedStep else { return false }
        checkedAt = moment
        return true
    }

    /// Spelled by hand: a dictionary keyed by an enumeration is written by
    /// `Codable` as an array of pairs, and the snapshot gives each window its
    /// own key, so that a window may be missing and the other side may read
    /// it by name. The names are camel case because the codec's key strategy
    /// turns them into `five_hour` and `seven_day` and back.
    private enum CodingKeys: String, CodingKey {
        case accountSlot
        case fiveHour
        case sevenDay
        case receivedAt
        case checkedAt
        case polled
    }

    private static func key(_ kind: RateLimitWindowKind) -> CodingKeys {
        switch kind {
        case .fiveHour: .fiveHour
        case .sevenDay: .sevenDay
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(accountSlot, forKey: .accountSlot)
        for kind in RateLimitWindowKind.allCases {
            try container.encodeIfPresent(windows[kind], forKey: Self.key(kind))
        }
        try container.encode(receivedAt, forKey: .receivedAt)
        try container.encode(checkedAt, forKey: .checkedAt)
        try container.encodeIfPresent(polled, forKey: .polled)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountSlot = try container.decodeIfPresent(String.self, forKey: .accountSlot)
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        for kind in RateLimitWindowKind.allCases {
            windows[kind] = try container.decodeIfPresent(RateLimitWindow.self, forKey: Self.key(kind))
        }
        self.windows = windows
        receivedAt = try container.decode(Date.self, forKey: .receivedAt)
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt) ?? receivedAt
        polled = try container.decodeIfPresent(PolledLimits.self, forKey: .polled)
    }
}

/// The last limits heard for each login.
struct RateLimitBook: Equatable, Sendable {
    /// One entry per login, in the order of `accountSlot` with `nil` first.
    var entries: [LoginRateLimits] = []

    /// The session whose new numbers set each login's windows last, and when,
    /// by the login's slot (`""` for the shared login), the session's id in
    /// lower case; none when the numbers on file are of no known session —
    /// read from the base at the start, or merged from a first word. Memory
    /// of this helper alone: not written, and not part of what the book
    /// says, so two books with the same entries are equal.
    private var setBy: [String: Setter] = [:]

    private struct Setter: Sendable {
        let session: String
        let at: Date
    }

    /// How long another session's new numbers hold off a word whose context
    /// alone changed (`Source.newContext`): longer than two answers of two
    /// sessions overlap, as one model request lasts seconds to a minute.
    /// Past it the word is taken, so late numbers that set the windows hold
    /// no longer than this. The second review round of task 262: without
    /// it, an older answer's numbers come late held the number back for
    /// minutes, and for hours on a login whose week stays at 0%.
    static let newNumbersHold: TimeInterval = 120

    static func == (lhs: RateLimitBook, rhs: RateLimitBook) -> Bool {
        lhs.entries == rhs.entries
    }

    /// What a report is to the book (`SessionLimitsBook.Hearing`).
    enum Source: Equatable, Sendable {
        /// A first word of a session: merged by the larger number, a window
        /// it leaves out kept.
        case firstWord
        /// The session's windows changed since its last word: its new
        /// answer's numbers, taken as they are.
        case newNumbers(session: String)
        /// Only the session's context changed: an answer went on. Its
        /// numbers are the ones of the answer's start, and another session's
        /// new numbers since may be newer.
        case newContext(session: String)
    }

    /// How long after a poll a session's first word leaves the polled windows
    /// alone: until the next poll is due. The word may be hours old, and after
    /// a restart of the helper every idle session says one.
    static let pollHold: TimeInterval = 900

    enum Outcome: Equatable, Sendable {
        /// The windows of the login became other ones, or the login is new;
        /// the entry's moment is the report's.
        case changed
        /// Nothing in the entry moved: the report said the numbers on file,
        /// or numbers the merge drops, as a stale or an empty report's. The
        /// caller need not write the base or publish a snapshot for it.
        case confirmed
        /// The numbers are the ones on file, and are now known to be right at
        /// a later moment (`LoginRateLimits.checkedAt`): to be written and
        /// published as a change is.
        case checked
    }

    /// Takes a login's entry read back from the base, as it was written.
    mutating func restore(_ entry: LoginRateLimits) {
        entries.removeAll { $0.accountSlot == entry.accountSlot }
        entries.append(entry)
        entries.sort { ($0.accountSlot ?? "") < ($1.accountSlot ?? "") }
    }

    /// How far apart two resets may be and still be one window. A new
    /// five-hour window starts at or after the old one's reset, so its reset
    /// is about five hours later, and a new week's is days later; what
    /// sessions of one window say differs by seconds at most, and seconds
    /// must not read as a new window.
    static let sameWindowTolerance: TimeInterval = 3_600

    /// Merges what one session said into its login, window by window.
    ///
    /// Each Claude Code process says the numbers of its own last answer
    /// (Claude Code 2.1.335): an idle session repeats old ones, and a session
    /// before its first answer says none. So a window the report leaves out
    /// keeps the one on file; a window with a reset within
    /// `sameWindowTolerance` of the one on file is the same window, and keeps
    /// the larger number and the later reset, since usage does not go down
    /// inside a window; a reset later than that is the next window, taken
    /// whole; an earlier one is a window gone by, from a session idle since.
    /// The window whose reset has passed is the reader's to hide.
    /// `receivedAt` becomes the entry's moment only when the windows change,
    /// and never one before the moment on file: of two sessions racing, the
    /// one that read the clock first may arrive second.
    ///
    /// A session's new answer (`SessionLimitsBook`) is not merged: its
    /// windows are the login's now, taken as they are, a lower number of the
    /// same window too, and a window it does not say is one the login no
    /// longer has. A change of plan put c2's week from 98% to 0%, its reset
    /// where it was, and took its five-hour window away (task 262). The
    /// rule of the larger number and of the kept window is for what is not
    /// known to be new: the first word of a session (`Source.firstWord`).
    ///
    /// Claude Code takes the numbers from the headers at the start of an
    /// answer, and runs the status line on each message of it. So a word
    /// whose context alone changed (`Source.newContext`) says the numbers of
    /// its answer's start, and another session's answer started later may
    /// have said more since: two sessions at work would roll the number back
    /// and forth. Such a word sets the windows only when no other session's
    /// new numbers set them within `newNumbersHold` (`setBy`): its own did,
    /// or numbers of no known session stand, as the base's after a restart,
    /// whose week stays at 0% for hours while every answer only grows its
    /// context, or the other session's are older than the hold.
    mutating func apply(
        accountSlot: String?,
        windows: [RateLimitWindowKind: RateLimitWindow],
        receivedAt: Date,
        source: Source = .firstWord
    ) -> Outcome {
        let key = accountSlot ?? ""
        // Said before the last poll was asked and heard after its answer.
        if source != .firstWord,
           let polledAt = entries.first(where: { $0.accountSlot == accountSlot })?.polled?.at,
           receivedAt < polledAt {
            return .confirmed
        }
        let taken: Bool
        switch source {
        case .firstWord:
            taken = false
        case let .newNumbers(session):
            taken = true
            setBy[key] = Setter(session: session.lowercased(), at: receivedAt)
        case let .newContext(session):
            if let owner = setBy[key], owner.session != session.lowercased(),
               receivedAt.timeIntervalSince(owner.at) <= Self.newNumbersHold {
                return .confirmed
            }
            taken = true
        }
        if let index = entries.firstIndex(where: { $0.accountSlot == accountSlot }) {
            let stored = entries[index].windows
            var merged: [RateLimitWindowKind: RateLimitWindow] = [:]
            for kind in RateLimitWindowKind.allCases {
                merged[kind] = taken
                    ? windows[kind]
                    : Self.merged(
                        stored[kind], windows[kind], at: receivedAt, polledAt: entries[index].polled?.at)
            }
            guard merged != stored else {
                return taken && entries[index].check(at: receivedAt) ? .checked : .confirmed
            }
            if !taken { setBy[key] = nil }
            entries[index].windows = merged
            entries[index].receivedAt = max(entries[index].receivedAt, receivedAt)
            entries[index].checkedAt = max(entries[index].checkedAt, receivedAt)
            return .changed
        }
        entries.append(LoginRateLimits(
            accountSlot: accountSlot, windows: windows, receivedAt: receivedAt))
        entries.sort { ($0.accountSlot ?? "") < ($1.accountSlot ?? "") }
        return .changed
    }

    /// Takes a poll's answer (task 385), asked at `polled.at`: the login's
    /// numbers as the server said them then. The windows are taken as they
    /// are, a lower number too, and one the answer does not say is one the
    /// login has not.
    ///
    /// A session's new numbers heard since the poll was asked are the newer
    /// ones, whichever is larger: they stay, and the answer gives only what a
    /// session does not say. A context alone changed waits after a poll as
    /// after another session's new numbers (`newNumbersHold`): its numbers are
    /// of its answer's start.
    mutating func apply(
        poll windows: [RateLimitWindowKind: RateLimitWindow], polled: PolledLimits, accountSlot: String?
    ) -> Outcome {
        let key = accountSlot ?? ""
        guard let index = entries.firstIndex(where: { $0.accountSlot == accountSlot }) else {
            setBy[key] = Setter(session: "", at: polled.at)
            entries.append(LoginRateLimits(
                accountSlot: accountSlot, windows: windows, receivedAt: polled.at, polled: polled))
            entries.sort { ($0.accountSlot ?? "") < ($1.accountSlot ?? "") }
            return .changed
        }
        entries[index].polled = polled
        if let setter = setBy[key], setter.at > polled.at { return .checked }
        setBy[key] = Setter(session: "", at: polled.at)
        entries[index].checkedAt = max(entries[index].checkedAt, polled.at)
        guard entries[index].windows != windows else { return .checked }
        entries[index].windows = windows
        entries[index].receivedAt = max(entries[index].receivedAt, polled.at)
        return .changed
    }

    /// One window of the login after a session's first word said `incoming`
    /// of it at `moment`. See `apply(accountSlot:windows:receivedAt:)`.
    ///
    /// Within `pollHold` of a poll, `polledAt`, the word sets only a window
    /// the poll could not know, one of a later reset or one begun since.
    private static func merged(
        _ stored: RateLimitWindow?, _ incoming: RateLimitWindow?, at moment: Date, polledAt: Date?
    ) -> RateLimitWindow? {
        guard let incoming else { return stored }
        let polledLately = polledAt.map { moment.timeIntervalSince($0) <= pollHold } ?? false
        guard let stored else { return polledLately ? nil : incoming }
        guard let next = incoming.resetsAt else { return stored }
        guard let known = stored.resetsAt else { return next > moment ? incoming : stored }
        let shift = next.timeIntervalSince(known)
        if abs(shift) < sameWindowTolerance {
            if polledLately { return stored }
            return RateLimitWindow(
                usedPercentage: max(stored.usedPercentage, incoming.usedPercentage),
                resetsAt: max(known, next)
            )
        }
        return shift > 0 ? incoming : stored
    }
}
