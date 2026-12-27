import Foundation

/// The marks a limit is called about at, in whole percent used
/// (`DefaultRules.limitBand`). A limit used up is one of them whatever the
/// others are (the owner, 2026-12-23).
struct LimitBand: Codable, Equatable, Sendable {
    let low: Int
    let critical: Int

    /// The mark after the critical one, where that comes before 100%.
    var usedUp: Int? { critical < 100 ? 100 : nil }

    private var marks: [Int] { [low, critical] + (usedUp.map { [$0] } ?? []) }

    func level(of used: Int) -> Int {
        marks.lastIndex { used >= $0 }.map { $0 + 1 } ?? 0
    }

    func mark(of level: Int) -> Int {
        marks[min(max(level, 1), marks.count) - 1]
    }
}

/// Whose limits: a login of Claude, `slot` none for the shared one, or
/// codex's one account.
struct LimitAccount: Codable, Hashable, Sendable {
    let vendor: AgentVendor
    let slot: String?

    var key: String { vendor.rawValue + (slot.map { ":" + $0 } ?? "") }
}

/// One limit as the books of numbers have it now.
struct LimitReading: Equatable, Sendable {
    let account: LimitAccount
    let kind: LimitKind
    /// The word the login goes by in a sentence; none for Claude's shared
    /// login beside others, whose word depends on the language.
    let login: String?
    /// Whole percent, rounded as the bar rounds it: a call must not come at
    /// a number the bar does not show, nor miss one it does.
    let used: Int
    let resetsAt: Date?
    /// When the number was last known to be right.
    let at: Date

    /// What the limit is known by, its incident too.
    var target: String { account.key + "/" + kind.wire }

    static func kind(ofTarget target: String) -> LimitKind? {
        target.firstIndex(of: "/").flatMap { LimitKind(wire: String(target[target.index(after: $0)...])) }
    }

    static func readings(claude: RateLimitBook, codex: CodexRateLimitBook) -> [LimitReading] {
        let alone = claude.entries.count == 1
        return claude.entries.flatMap { entry in
            readings(
                of: entry, account: LimitAccount(vendor: .claude, slot: entry.accountSlot),
                login: alone ? "Claude" : entry.accountSlot)
        } + (codex.entry.map {
            readings(of: $0, account: LimitAccount(vendor: .codex, slot: nil), login: "Codex")
        } ?? [])
    }

    private static func readings(
        of entry: LoginRateLimits, account: LimitAccount, login: String?
    ) -> [LimitReading] {
        let windows = RateLimitWindowKind.allCases.compactMap { kind in
            entry.windows[kind].map {
                LimitReading(
                    account: account, kind: LimitKind(kind), login: login,
                    used: Int($0.usedPercentage.rounded()), resetsAt: $0.resetsAt, at: entry.checkedAt)
            }
        }
        let models = entry.polled.map { polled in
            polled.models.map {
                LimitReading(
                    account: account, kind: .model($0.name), login: login,
                    used: Int($0.usedPercentage.rounded()), resetsAt: $0.resetsAt, at: polled.at)
            }
        }
        return windows + (models ?? [])
    }
}

/// One limit in a call: why, and how much was used.
struct LimitFact: Codable, Equatable, Sendable {
    let reason: RuleReason
    let measurements: [RuleMeasurement]

    init(_ reason: RuleReason, used: Int) {
        self.reason = reason
        measurements = [RuleMeasurement(subject: .limitUsed, unit: .percentOfLimit, number: Double(used))]
    }
}

/// One thing to tell the owner about their limits, once by each channel.
struct LimitCall: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case low
        case critical
        case reset
    }

    /// The same after a restart of the helper: the banner and the message
    /// are known by it.
    let id: String
    let kind: Kind
    let at: Date
    var facts: [LimitFact]
    /// The window showed the banner.
    var announced = false
    /// Telegram took the message, or is off and is not to be told later.
    var telegram = false
    /// The words grew after the banner was shown: one still standing takes
    /// the new ones without a sound, and one put away is not shown again.
    var quiet = false
}

/// What the rule `limit_low` is told of one cycle.
struct LimitStandings: Equatable, Sendable {
    struct Standing: Equatable, Sendable {
        let target: String
        let severity: RuleSeverity
        let since: Date
        let fact: LimitFact
        /// Whether the step moved its percent, its level or its term: a week
        /// stands for days, and an incident updated every cycle would write
        /// the base and publish a snapshot for nothing.
        let moved: Bool
    }

    /// A warning this cycle ended, and by what: a limit's absence among
    /// `standing` does not tell a reset from a drop.
    struct Closing: Equatable, Sendable {
        let target: String
        let fact: LimitFact
    }

    var standing: [Standing] = []
    var closed: [Closing] = []
}

/// What the owner was told about the limits of Claude and codex, and what
/// there is to tell now (task 446).
///
/// The one place that decides it: the incidents, Telegram and the window's
/// banner all speak from this book, so they cannot disagree. A step a cycle
/// over the numbers of `RateLimitBook` and `CodexRateLimitBook` and over the
/// clock. Kept in a file beside the settings: a week stands above its mark
/// for days, and a restart of the helper must not call about it again.
///
/// `docs/records/2026-12-23-limit-warnings-design.md` has the reasons for
/// each step.
struct LimitCallBook: Equatable, Sendable {
    /// How long before a number's own check it is too old to call by.
    static let freshFor: TimeInterval = 3_600
    /// How far under its mark a number goes before the level goes down: two
    /// sessions at work roll the percent back and forth.
    static let slack = 5
    /// Limits of one login that reset this close together are one call: the
    /// week and a model's week have one term, said by different roads.
    static let together: TimeInterval = 60
    /// How long a reset is news.
    static let resetLives: TimeInterval = 86_400

    private struct Record: Codable, Equatable, Sendable {
        let account: LimitAccount
        let limit: String
        var login: String?
        var used: Int
        var resetsAt: Date?
        /// 0, 1 past the low mark, 2 past the critical one, 3 used up where
        /// the critical mark is under 100%.
        var level = 0
        var since: Date?
        var announced = false
        var telegram = false
        /// The term of the window whose end is already dealt with: the books
        /// keep that window till the next answer.
        var lastTerm: Date?
        /// Not among the login's numbers now.
        var absent = false
        /// When the number first said 0% after 1–4% in the same window.
        var zero: Date?
        /// The call about a reset this limit may have reset with, its own
        /// numbers not heard since.
        var with: Join?
        /// The highest mark the owner was called about in this window, while
        /// the number stands by it: other marks do not make it news again.
        var told: Int?
        /// The window has been used up, whatever another session says a
        /// percent or two under it.
        var spent: Bool?

        struct Join: Codable, Equatable, Sendable {
            let call: String
            let at: Date
        }

        var kind: LimitKind? { LimitKind(wire: limit) }
        var target: String { account.key + "/" + limit }
        var stands: Bool { level > 0 && !absent }

        var isCritical: Bool { level >= 2 }

        /// Whether a reset of it is worth a call: a week or a model's week
        /// from any number, the five hours only when they had run out (the
        /// owner, 2026-12-23).
        var resetIsNews: Bool { atMost >= (kind == .fiveHour ? 100 : 1) }

        var atMost: Int { spent == true ? 100 : used }

        /// The window begins anew with nothing used.
        mutating func startOver() {
            used = 0
            resetsAt = nil
            zero = nil
            with = nil
            told = nil
            spent = nil
            lower(to: 0)
        }

        /// Down without a word: what is left standing was already said.
        mutating func lower(to level: Int) {
            guard level < self.level else { return }
            self.level = level
            announced = true
            telegram = true
            if level == 0 { since = nil }
        }

        /// The marks have changed. One the owner was already called about is
        /// not called about again by its new number: 100% is the second mark
        /// of one step and the third of another.
        mutating func judge(by band: LimitBand, after old: LimitBand?, at now: Date) {
            let told = told ?? (level > 0 ? old?.mark(of: level) : nil)
            lower(to: band.level(of: used))
            guard let told, band.level(of: told) > level else { return }
            level = band.level(of: told)
            since = since ?? now
        }

        /// Takes a number of the window that goes on.
        mutating func hear(_ used: Int, until term: Date?, slack: Int) {
            self.used = used
            resetsAt = term
            if used >= 100 { spent = true } else if used <= 100 - slack { spent = nil }
        }

        /// Down by a number that fell far enough under the marks.
        mutating func ease(by band: LimitBand, slack: Int) {
            while level > 0, used <= band.mark(of: level) - slack { lower(to: level - 1) }
            if let told, used <= told - slack {
                self.told = level > 0 ? min(told, band.mark(of: level)) : nil
            }
        }

        mutating func raise(by band: LimitBand, at now: Date) {
            let level = band.level(of: used)
            guard level > self.level else { return }
            self.level = level
            told = max(told ?? 0, band.mark(of: level))
            since = now
            announced = false
            telegram = false
        }
    }

    private struct Stored: Codable, Equatable, Sendable {
        /// The marks the levels were judged by; none while the warning is off.
        var band: LimitBand?
        var records: [Record] = []
        var resets: [LimitCall] = []
    }

    private var stored = Stored()

    /// Whether the book holds what its file does not.
    private(set) var unsaved = false

    // MARK: - What there is to tell

    /// The warnings that stand and the resets not told yet, the earlier first.
    var calls: [LimitCall] {
        let warnings = stored.records.compactMap { record -> LimitCall? in
            guard record.stands, let since = record.since, let fact = Self.low(record) else { return nil }
            return LimitCall(
                id: "\(record.target)@\(record.level)@\(Self.stamp(since))",
                kind: record.isCritical ? .critical : .low, at: since, facts: [fact],
                announced: record.announced, telegram: record.telegram)
        }
        return (warnings + stored.resets).sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The window showed the banners of `ids`.
    mutating func announced(_ ids: Set<String>) {
        mark(ids, record: \.announced, call: \.announced)
    }

    /// Telegram took the message of the call `id`, or is off.
    mutating func toldTelegram(_ id: String) {
        mark([id], record: \.telegram, call: \.telegram)
    }

    private mutating func mark(
        _ ids: Set<String>, record flag: WritableKeyPath<Record, Bool>, call: WritableKeyPath<LimitCall, Bool>
    ) {
        let before = stored
        for index in stored.records.indices {
            let record = stored.records[index]
            guard record.stands, let since = record.since,
                  ids.contains("\(record.target)@\(record.level)@\(Self.stamp(since))") else { continue }
            stored.records[index][keyPath: flag] = true
        }
        for index in stored.resets.indices where ids.contains(stored.resets[index].id) {
            stored.resets[index][keyPath: call] = true
        }
        if stored != before { unsaved = true }
    }

    // MARK: - The step

    /// Takes the numbers and the clock of one cycle. No `band` is the warning
    /// turned off: numbers and terms go on, nothing is told.
    mutating func step(
        _ readings: [LimitReading], band: LimitBand?, slack: Int = LimitCallBook.slack, now: Date
    ) -> LimitStandings {
        let before = stored
        let stood = stored.records.filter(\.stands)
        var step = Step(band: band, slack: slack, now: now)

        let said = Dictionary(readings.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
        for index in stored.records.indices {
            guard let reading = said[stored.records[index].target] else {
                stored.records[index].absent = true
                stored.records[index].zero = nil
                continue
            }
            stored.records[index].login = reading.login
        }
        if let band, stored.band != band {
            for index in stored.records.indices {
                stored.records[index].judge(by: band, after: stored.band, at: now)
            }
        }
        stored.band = band

        endByTheClock(&step)
        for reading in said.values.sorted(by: Self.precedes) { take(reading, &step) }
        endWithTheRest(&step, said)
        tell(&step, said)
        settle(now: now)

        if stored != before { unsaved = true }
        return standings(after: stood, step)
    }

    private struct Step {
        let band: LimitBand?
        let slack: Int
        let now: Date
        /// The resets of each login to tell in one call.
        var news: [LimitAccount: [LimitFact]] = [:]
        /// The resets heard ahead of their terms: the term, and the moment of
        /// the number that said so.
        var early: [LimitAccount: [(term: Date, at: Date)]] = [:]
        /// Every limit that reset, told or not, with what was used.
        var reset: [String: LimitFact] = [:]
    }

    /// The windows whose reset has come. No number is needed, so a hidden
    /// window and silent sessions do not delay it.
    private mutating func endByTheClock(_ step: inout Step) {
        let now = step.now
        let ended = Set(stored.records.filter { $0.resetsAt.map { $0 <= now } ?? false }.map(\.account))
        for index in stored.records.indices {
            let record = stored.records[index]
            guard ended.contains(record.account), let term = record.resetsAt,
                  term <= now.addingTimeInterval(Self.together) else { continue }
            if !record.absent {
                note(record, &step, isNews: now.timeIntervalSince(term) <= Self.resetLives)
            }
            stored.records[index].startOver()
            stored.records[index].lastTerm = term
        }
    }

    private func note(_ record: Record, _ step: inout Step, isNews: Bool = true) {
        guard let kind = record.kind else { return }
        let fact = LimitFact(.limitReset(kind, of: record.login), used: record.atMost)
        step.reset[record.target] = fact
        if isNews, step.band != nil, record.resetIsNews {
            step.news[record.account, default: []].append(fact)
        }
    }

    private mutating func take(_ reading: LimitReading, _ step: inout Step) {
        let now = step.now
        let index: Int
        if let known = stored.records.firstIndex(where: { $0.target == reading.target }) {
            index = known
            stored.records[index].absent = false
        } else {
            if let term = reading.resetsAt, term <= now { return }
            index = stored.records.endIndex
            stored.records.append(Record(
                account: reading.account, limit: reading.kind.wire, login: reading.login,
                used: reading.used, resetsAt: reading.resetsAt))
        }
        guard !Self.isGoneBy(reading, stored.records[index], now: now) else { return }

        let joined = stored.records[index].with.flatMap { reading.at > $0.at ? $0 : nil }
        switch heard(reading, in: &stored.records[index], isJoined: joined != nil, now: now) {
        case .waits:
            return
        case .reset:
            let record = stored.records[index]
            if let joined {
                add(record, to: joined.call, &step)
            } else {
                note(record, &step)
                if let term = record.resetsAt { step.early[record.account, default: []].append((term, reading.at)) }
            }
            stored.records[index].startOver()
            if let term = record.resetsAt, let next = reading.resetsAt,
               next.timeIntervalSince(term) > RateLimitBook.sameWindowTolerance {
                stored.records[index].lastTerm = term
            }
        case .goesOn:
            if joined != nil { stored.records[index].with = nil }
        }
        stored.records[index].hear(reading.used, until: reading.resetsAt, slack: step.slack)

        guard let band = step.band else { return }
        stored.records[index].ease(by: band, slack: step.slack)
        if now.timeIntervalSince(reading.at) <= Self.freshFor { stored.records[index].raise(by: band, at: now) }
    }

    /// A few percent gone to nothing wait two minutes to be a reset, but not
    /// when a limit of the same login and term reset in this very step.
    private mutating func endWithTheRest(_ step: inout Step, _ said: [String: LimitReading]) {
        for (account, resets) in step.early {
            for index in stored.records.indices {
                let record = stored.records[index]
                guard record.account == account, record.zero != nil, let term = record.resetsAt,
                      resets.contains(where: { abs(term.timeIntervalSince($0.term)) <= Self.together })
                else { continue }
                note(record, &step)
                stored.records[index].startOver()
                stored.records[index].resetsAt = said[record.target]?.resetsAt
            }
        }
    }

    /// A number of a window that is over: its term has passed, or is the one
    /// already dealt with, named by another session a few seconds apart.
    private static func isGoneBy(_ reading: LimitReading, _ record: Record, now: Date) -> Bool {
        if let term = reading.resetsAt, term <= now { return true }
        guard let last = record.lastTerm else { return false }
        guard let term = reading.resetsAt else { return reading.at < min(last, now) }
        return term.timeIntervalSince(last) <= RateLimitBook.sameWindowTolerance
    }

    private enum Heard {
        case goesOn
        /// 0% after a few, which two sessions at work may roll back.
        case waits
        case reset
    }

    /// Whether the number says the window began anew ahead of its term. Any
    /// other drop is a change of plan: codex's week went from 99% to 50% with
    /// its term where it was on 2026-10-30.
    private func heard(
        _ reading: LimitReading, in record: inout Record, isJoined: Bool, now: Date
    ) -> Heard {
        guard record.used > 0 else { return .goesOn }
        if let term = record.resetsAt, let next = reading.resetsAt,
           next.timeIntervalSince(term) > RateLimitBook.sameWindowTolerance {
            return .reset
        }
        if reading.used <= 5, record.used - reading.used >= 5 { return .reset }
        guard reading.used == 0 else {
            record.zero = nil
            return .goesOn
        }
        // The rest of the login has reset: nothing to wait for.
        if isJoined { return .reset }
        guard let zero = record.zero else {
            record.zero = now
            return .waits
        }
        return now.timeIntervalSince(zero) >= RateLimitBook.newNumbersHold ? .reset : .waits
    }

    /// The reset of a limit whose number came after the call about the rest
    /// of its login: a line more in that call, not a second one.
    private mutating func add(_ record: Record, to call: String, _ step: inout Step) {
        guard let kind = record.kind else { return }
        let fact = LimitFact(.limitReset(kind, of: record.login), used: record.atMost)
        step.reset[record.target] = fact
        guard step.band != nil, record.resetIsNews,
              let index = stored.resets.firstIndex(where: { $0.id == call }) else { return }
        stored.resets[index].facts.append(fact)
        if stored.resets[index].announced {
            stored.resets[index].announced = false
            stored.resets[index].quiet = true
        }
    }

    /// One call for each login that has resets to tell, and the limits that
    /// may have reset with them and have not said yet wait for their numbers.
    private mutating func tell(_ step: inout Step, _ said: [String: LimitReading]) {
        for (account, facts) in step.news {
            let id = "\(account.key)@reset@\(Self.stamp(step.now))"
            stored.resets.append(LimitCall(id: id, kind: .reset, at: step.now, facts: facts))
            for early in step.early[account] ?? [] {
                for index in stored.records.indices {
                    let record = stored.records[index]
                    guard record.account == account, !record.absent, record.resetIsNews,
                          step.reset[record.target] == nil,
                          let term = record.resetsAt, abs(term.timeIntervalSince(early.term)) <= Self.together,
                          let reading = said[record.target], reading.at < early.at else { continue }
                    stored.records[index].with = .init(call: id, at: early.at)
                }
            }
        }
    }

    /// Drops what there is no more use for.
    private mutating func settle(now: Date) {
        if stored.band == nil {
            stored.resets = []
            for index in stored.records.indices {
                stored.records[index].lower(to: 0)
                stored.records[index].told = nil
                stored.records[index].with = nil
            }
        }
        stored.records.removeAll { record in
            guard record.absent, record.resetsAt == nil else { return false }
            return record.lastTerm.map { now.timeIntervalSince($0) > RateLimitBook.sameWindowTolerance } ?? true
        }
        let awaited = Set(stored.records.compactMap { $0.with?.call })
        stored.resets.removeAll { call in
            now.timeIntervalSince(call.at) > Self.resetLives
                || (call.announced && call.telegram && !awaited.contains(call.id))
        }
    }

    private func standings(after stood: [Record], _ step: Step) -> LimitStandings {
        var result = LimitStandings()
        for record in stored.records where record.stands {
            guard let since = record.since, let fact = Self.low(record) else { continue }
            let was = stood.first { $0.target == record.target }
            result.standing.append(.init(
                target: record.target, severity: record.isCritical ? .critical : .warning,
                since: since, fact: fact, moved: was.map { Self.differ($0, record) } ?? true))
        }
        guard step.band != nil else { return result }
        let standing = Set(result.standing.map(\.target))
        for record in stood where !standing.contains(record.target) {
            guard let kind = record.kind else { continue }
            let now = stored.records.first { $0.target == record.target }?.used ?? record.used
            result.closed.append(.init(
                target: record.target,
                fact: step.reset[record.target] ?? LimitFact(.limitEased(kind, of: record.login), used: now)))
        }
        return result
    }

    /// Sessions name one term a few seconds apart, which moves nothing the
    /// owner reads.
    private static func differ(_ lhs: Record, _ rhs: Record) -> Bool {
        if lhs.used != rhs.used || lhs.level != rhs.level { return true }
        guard let one = lhs.resetsAt, let other = rhs.resetsAt else { return lhs.resetsAt != rhs.resetsAt }
        return abs(one.timeIntervalSince(other)) >= Self.together
    }

    private static func low(_ record: Record) -> LimitFact? {
        record.kind.map {
            LimitFact(.limitLow($0, of: record.login, until: record.resetsAt), used: record.used)
        }
    }

    private static func precedes(_ lhs: LimitReading, _ rhs: LimitReading) -> Bool {
        lhs.account.key == rhs.account.key
            ? LimitKind.precedes(lhs.kind, rhs.kind) : lhs.account.key < rhs.account.key
    }

    private static func stamp(_ moment: Date) -> Int {
        Int(moment.timeIntervalSince1970.rounded())
    }

    // MARK: - The file

    /// The book its file holds; an empty one when there is no file or it
    /// cannot be read, at the price of one call too many.
    static func load(from url: URL) -> LimitCallBook {
        var book = LimitCallBook()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024,
              let stored = try? decoder.decode(Stored.self, from: data) else { return book }
        book.stored = stored
        return book
    }

    /// Writes the book to its file, readable by the owner alone.
    mutating func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(stored).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        unsaved = false
    }
}
