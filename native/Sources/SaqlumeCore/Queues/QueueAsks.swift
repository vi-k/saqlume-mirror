import Foundation

/// What a session put to the owner about a queue (task 544), and whose it is.
struct QueueAsk: Codable, Equatable, Sendable {
    struct Session: Codable, Equatable, Sendable {
        /// The row it is shown on; nil for a session with none.
        var row: String?
        let name: String
        /// As the tracker writes it, `claude <id>`.
        var holder: String
        /// Nil for a thread on Codex's shared server.
        var process: ProcessIdentity?
        /// One of the owner's: the window can type into it.
        var own: Bool

        /// After `/clear` a session goes on under another id in its process,
        /// and started anew, under its id in another process.
        func isOf(_ holder: String, process: ProcessIdentity?) -> Bool {
            if let mine = self.process, let process, mine == process { return true }
            return self.holder == holder
        }
    }

    let id: String
    let proposal: QueueProposal
    /// What the queue was when it was asked; nil when there was none. The
    /// owner's press is about this very queue.
    let was: QueueProposal.Shape?
    /// What the project's file said of it when it was asked; nil when it said
    /// nothing. The press writes over this very thing, and no later edit.
    var says: QueueProposal.Shape? = nil
    var session: Session
    let at: Date
    /// When the owner declined it. It is not shown then, and is kept for the
    /// session not to ask the same again.
    var declinedAt: Date?
    /// Since when its session is not found; nil while it is there.
    var lostAt: Date?

    var isOfLandings: Bool { proposal.name == LandingRule.askName }

    var kind: QueueProposalShown.Kind {
        proposal.shape == nil ? .remove : was == nil ? .make : .change
    }
}

/// What sessions ask of the owner about queues, and what the owner declined.
struct QueueAsks: Equatable, Sendable {
    private(set) var all: [QueueAsk]

    init(_ all: [QueueAsk] = []) { self.all = all }

    /// What the next helper is to know: a session told that its ask stands
    /// waits for the press. One with no row is found by nobody there, and its
    /// ask would never go.
    var kept: [QueueAsk] { all.filter { $0.session.row != nil } }

    /// The oldest go past so many.
    static let most = 64

    /// The asks a session has of one queue.
    private func asks(
        of name: String, in project: String, by holder: String, process: ProcessIdentity?
    ) -> [QueueAsk] {
        all.filter {
            $0.proposal.project == project && $0.proposal.name == name && $0.session.isOf(holder, process: process)
        }
    }

    /// When the session put this very thing to the owner and has had no
    /// answer; nil when it did not, or asked another thing since.
    func proposedAt(_ proposal: QueueProposal, by holder: String, process: ProcessIdentity?) -> Date? {
        asks(of: proposal.name, in: proposal.project, by: holder, process: process)
            .first { $0.declinedAt == nil && $0.proposal == proposal }?.at
    }

    /// When the owner last declined the session anything about this queue: no
    /// words said before it allow a thing.
    func declinedAt(_ name: String, in project: String, by holder: String, process: ProcessIdentity?) -> Date? {
        asks(of: name, in: project, by: holder, process: process).compactMap(\.declinedAt).max()
    }

    /// Whether the owner declined the session this very thing.
    func isDeclined(_ proposal: QueueProposal, by holder: String, process: ProcessIdentity?) -> Bool {
        asks(of: proposal.name, in: proposal.project, by: holder, process: process)
            .contains { $0.declinedAt != nil && $0.proposal == proposal }
    }

    /// Takes away the session's ask of this very thing when the queue is
    /// another than the one it was asked of: the owner did not see this one.
    mutating func dropStale(
        _ proposal: QueueProposal, was: QueueProposal.Shape?, says: QueueProposal.Shape?, by session: QueueAsk.Session
    ) {
        drop {
            $0.declinedAt == nil && $0.proposal == proposal && ($0.was != was || $0.says != says)
                && $0.session.isOf(session.holder, process: session.process)
        }
    }

    /// Puts it to the owner. The same again keeps its time, for the owner may
    /// have answered; another thing about the queue takes its place.
    mutating func propose(_ proposal: QueueProposal, was: QueueProposal.Shape?, says: QueueProposal.Shape? = nil, by session: QueueAsk.Session, at now: Date) {
        guard proposedAt(proposal, by: session.holder, process: session.process) == nil else { return }
        drop { $0.declinedAt == nil && Self.isSame($0, proposal.project, proposal.name, session) }
        all.append(QueueAsk(
            id: UUID().uuidString.lowercased(), proposal: proposal, was: was, says: says, session: session, at: now))
        all = Array(all.suffix(Self.most))
    }

    /// The one that waits under `id`.
    subscript(id: String) -> QueueAsk? { all.first { $0.id == id && $0.declinedAt == nil } }

    mutating func decline(_ id: String, at now: Date) {
        guard let place = all.firstIndex(where: { $0.id == id }) else { return }
        all[place].declinedAt = now
    }

    /// The owner allowed the session what it asked of this queue, by a press
    /// or in words, or wrote to it after declining.
    mutating func settled(_ name: String, in project: String, by session: QueueAsk.Session) {
        drop { Self.isSame($0, project, name, session) }
    }

    /// Takes out those `gone` says yes to, and returns them.
    @discardableResult
    mutating func drop(_ gone: (QueueAsk) -> Bool) -> [QueueAsk] {
        let left = all.filter { !gone($0) }
        guard left.count != all.count else { return [] }
        defer { all = left }
        return all.filter(gone)
    }

    /// How long an ask waits for a session that is not found: one started
    /// anew is in no process for a moment.
    static let waitForSession: TimeInterval = 120

    /// Each ask goes with its session, wherever its row is now; nil from
    /// `now` is a session that is not found.
    mutating func follow(at moment: Date, _ now: (QueueAsk.Session) -> QueueAsk.Session?) {
        all = all.compactMap { ask in
            var ask = ask
            if let session = now(ask.session) {
                (ask.session, ask.lostAt) = (session, nil)
                return ask
            }
            let lost = ask.lostAt ?? moment
            ask.lostAt = lost
            return moment.timeIntervalSince(lost) < Self.waitForSession ? ask : nil
        }
    }

    private static func isSame(
        _ ask: QueueAsk, _ project: String, _ name: String, _ session: QueueAsk.Session
    ) -> Bool {
        ask.proposal.project == project && ask.proposal.name == name
            && ask.session.isOf(session.holder, process: session.process)
    }

    /// What the window shows, the oldest first; nil when nothing waits.
    var shown: [QueueProposalShown]? {
        let open = all.filter { $0.declinedAt == nil }
        guard !open.isEmpty else { return nil }
        return open.map { ask in
            let kept = !ask.isOfLandings && !ask.proposal.isOutside
            // The owner sees what goes: what the file says, where it is not
            // what they allowed.
            let was = ask.was == nil ? nil : ask.says ?? ask.was
            return QueueProposalShown(
                id: ask.id, kind: ask.kind, project: ask.proposal.project, name: ask.proposal.name,
                places: kept ? ask.proposal.shape?.places : nil,
                purpose: kept ? ask.proposal.shape?.purpose : nil,
                placesWas: kept ? was?.places : nil,
                purposeWas: kept ? was?.purpose : nil,
                landing: ask.proposal.shape?.landing, landingWas: was?.landing,
                outside: ask.proposal.shape?.outside, outsideWas: ask.was?.outside,
                session: ask.session.row, sessionName: ask.session.name,
                foreign: ask.session.own ? nil : true, at: ask.at)
        }
    }
}

/// `QueueAsks.kept` across helpers, in `queue-asks.json` beside the settings.
struct QueueAsksFile: Sendable {
    static let name = "queue-asks.json"

    private let url: URL

    init(folder: URL) { url = folder.appendingPathComponent(Self.name) }

    /// Nothing when there is no file.
    func read() throws -> QueueAsks {
        guard FileManager.default.fileExists(atPath: url.path) else { return QueueAsks() }
        return QueueAsks(try JSONDecoder().decode([QueueAsk].self, from: Data(contentsOf: url)))
    }

    /// The times whole, not to a second: words count by whether they were said
    /// before the ask or after it.
    func write(_ asks: [QueueAsk]) throws {
        try JSONEncoder().encode(asks).write(to: url, options: .atomic)
    }
}
