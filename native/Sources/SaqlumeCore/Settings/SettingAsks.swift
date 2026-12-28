import Foundation

/// A change of a setting under the owner's lock that waits for their press
/// (task 560): asked for by a session, or read in the settings file.
struct SettingAsk: Equatable, Sendable {
    struct Session: Equatable, Sendable {
        /// The row it is shown on.
        var row: String
        let name: String?
        let cwd: String?
        /// As the tracker writes it, `claude <id>`.
        let holder: String
        let process: ProcessIdentity?

        var seat: String { Self.seat(row: row, holder: holder) }

        /// What tells it from another session: its row, the same under every id
        /// the agent gives itself, and for Codex the thread. A thread its window
        /// left by `/new` in the middle of a turn goes on in a row of its own,
        /// and the window's row is the new thread's.
        static func seat(row: String, holder: String?) -> String {
            if let holder, holder.hasPrefix("\(AgentVendor.codex.rawValue) ") { holder.lowercased() } else { row }
        }
    }

    enum Asker: Equatable, Sendable {
        case session(Session)
        case file
    }

    let id: String
    let key: String
    let value: SettingValue
    let asker: Asker
    let why: String?
    let at: Date

    var session: Session? {
        if case let .session(session) = asker { session } else { nil }
    }

    /// Who asked, as the journal keeps it.
    var asked: SettingChange.Asker {
        switch asker {
        case .file: .file
        case let .session(session): .session(id: session.holder, name: session.name)
        }
    }
}

/// The asks that wait. Those of the sessions are kept with the state, over a
/// restart of the helper too: a session is told not to ask again while one
/// waits (task 594). Those of the file are read out of it anew.
struct SettingAsks: Equatable, Sendable {
    /// What a reason may take of the plaque.
    static let longestReason = 300

    /// Tells the asks this helper took from those of the one before.
    let mark: String
    private var count = 0
    private var ofSessions: [SettingAsk] = []
    private var ofFile: [SettingAsk] = []
    /// Offers of the file whose answer is under way.
    private var answering: Set<String> = []

    init(mark: String) { self.mark = mark }

    /// The oldest first.
    var all: [SettingAsk] {
        (ofSessions + ofFile).enumerated()
            .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }

    subscript(id: String) -> SettingAsk? { (ofSessions + ofFile).first { $0.id == id } }

    func waiting(of seat: String) -> SettingAsk? { ofSessions.first { $0.session?.seat == seat } }

    /// A session has one ask: the same again is the one that waits, another
    /// takes its place.
    mutating func ask(
        _ key: String, to value: SettingValue, by session: SettingAsk.Session, why: String, at now: Date
    ) -> SettingAsk {
        if let standing = waiting(of: session.seat) {
            if standing.key == key, standing.value == value { return standing }
            ofSessions.removeAll { $0.id == standing.id }
        }
        count += 1
        let ask = SettingAsk(
            id: "s\(mark)-\(count)", key: key, value: value, asker: .session(session), why: why, at: now)
        ofSessions.append(ask)
        return ask
    }

    /// The sessions' asks, for the state to keep.
    var kept: [KeptSettingAsk] { ofSessions.compactMap(KeptSettingAsk.init) }

    /// Takes up what the helper before this one kept.
    mutating func recall(_ kept: [KeptSettingAsk]) { ofSessions = kept.compactMap(\.ask) }

    /// Whether `ask` was taken by a helper before this one.
    func isRecalled(_ ask: SettingAsk) -> Bool { ask.session != nil && !ask.id.hasPrefix("s\(mark)-") }

    /// What the settings file proposes now, in the order of `keys`: a line
    /// written otherwise is another ask, one that stands keeps its place.
    mutating func offer(_ offered: [String: SettingValue], keys: [String], at now: Date) {
        ofFile = keys.compactMap { key in
            guard let value = offered[key] else { return nil }
            let id = "f-" + SettingsProblems.digest([key, value.literal])
            guard !answering.contains(id) else { return nil }
            return ofFile.first { $0.id == id }
                ?? SettingAsk(id: id, key: key, value: value, asker: .file, why: nil, at: now)
        }
    }

    /// Takes away what sessions asked for and `inForce` says is so already.
    mutating func settle(_ inForce: (String) -> SettingValue?) -> [SettingAsk] {
        let done = ofSessions.filter { inForce($0.key) == $0.value }
        ofSessions.removeAll { done.contains($0) }
        return done
    }

    /// Puts each ask on the row its session is on now; one that `row` finds on
    /// none is gone, and its ask with it.
    mutating func follow(_ row: (SettingAsk) -> String?) {
        ofSessions = ofSessions.compactMap { ask in
            guard var session = ask.session, let now = row(ask) else { return nil }
            session.row = now
            return SettingAsk(
                id: ask.id, key: ask.key, value: ask.value, asker: .session(session), why: ask.why, at: ask.at)
        }
    }

    /// The ask `id`, taken to be answered: a second press finds none.
    mutating func take(_ id: String) -> SettingAsk? {
        guard let ask = self[id] else { return nil }
        ofSessions.removeAll { $0.id == id }
        ofFile.removeAll { $0.id == id }
        if ask.asker == .file { answering.insert(id) }
        return ask
    }

    /// The answer to `ask` is done; one that `failed` waits again, unless the
    /// session has asked for something else.
    mutating func answered(_ ask: SettingAsk, failed: Bool) {
        answering.remove(ask.id)
        if failed, let session = ask.session, waiting(of: session.seat) == nil { ofSessions.append(ask) }
    }
}

/// An ask as the window is shown it.
struct SettingAskShown: Codable, Equatable, Sendable {
    /// So many go into the snapshot, the oldest first; the rest are counted.
    static let shown = 8

    let id: String
    let key: String
    let now: JSONValue
    let asked: JSONValue
    /// `session` or `file`.
    let by: String
    var sessionID: String?
    var sessionName: String?
    var sessionCwd: String?
    var why: String?
    let at: Date

    private enum CodingKeys: String, CodingKey {
        // As `ConsumerRow` spells it, for the strategies of the wire.
        case id, key, now, asked, by, sessionID = "sessionId", sessionName, sessionCwd, why, at
    }

    init(_ ask: SettingAsk, now: SettingValue) {
        id = ask.id
        key = ask.key
        self.now = now.json
        asked = ask.value.json
        why = ask.why
        at = ask.at
        by = ask.session == nil ? "file" : "session"
        sessionID = ask.session?.row
        sessionName = ask.session?.name
        sessionCwd = ask.session?.cwd
    }
}
