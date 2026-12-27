import Foundation

/// What a session put to the owner about a queue (task 544), and whose it is.
struct QueueAsk: Equatable, Sendable {
    struct Session: Equatable, Sendable {
        /// The row it is shown on; nil for a session with none.
        var row: String?
        let name: String
        /// As the tracker writes it, `claude <id>`.
        let holder: String
        /// Nil for a thread on Codex's shared server.
        let process: ProcessIdentity?
        /// One of the owner's: the window can type into it.
        var own: Bool

        /// After `/clear` a session goes on under another id in its process.
        func isOf(_ holder: String, process: ProcessIdentity?) -> Bool {
            if let mine = self.process, let process { return mine == process }
            return self.holder == holder
        }
    }

    let id: String
    let proposal: QueueProposal
    /// What the queue was when it was asked; nil when there was none. The
    /// owner's press is about this very queue.
    let was: QueueProposal.Shape?
    var session: Session
    let at: Date
    /// When the owner declined it. It is not shown then, and is kept for the
    /// session not to ask the same again.
    var declinedAt: Date?

    var isOfLandings: Bool { proposal.name == LandingRule.askName }

    var kind: QueueProposalShown.Kind {
        proposal.shape == nil ? .remove : was == nil ? .make : .change
    }
}

/// What sessions ask of the owner about queues. Kept with the helper alone:
/// the words the owner may answer with are too.
struct QueueAsks: Equatable, Sendable {
    private(set) var all: [QueueAsk] = []

    /// The oldest go past so many.
    static let kept = 64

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

    /// Puts it to the owner. The same again keeps its time, for the owner may
    /// have answered; another thing about the queue takes its place.
    mutating func propose(_ proposal: QueueProposal, was: QueueProposal.Shape?, by session: QueueAsk.Session, at now: Date) {
        guard proposedAt(proposal, by: session.holder, process: session.process) == nil else { return }
        drop { $0.declinedAt == nil && Self.isSame($0, proposal.project, proposal.name, session) }
        all.append(QueueAsk(
            id: UUID().uuidString.lowercased(), proposal: proposal, was: was, session: session, at: now))
        all = Array(all.suffix(Self.kept))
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

    /// Each ask goes with its session, wherever its row is now; nil from
    /// `now` is a session that is gone.
    mutating func follow(_ now: (QueueAsk.Session) -> QueueAsk.Session?) {
        all = all.compactMap { ask in
            guard let session = now(ask.session) else { return nil }
            var ask = ask
            ask.session = session
            return ask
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
            QueueProposalShown(
                id: ask.id, kind: ask.kind, project: ask.proposal.project, name: ask.proposal.name,
                places: ask.isOfLandings ? nil : ask.proposal.shape?.places,
                purpose: ask.isOfLandings ? nil : ask.proposal.shape?.purpose,
                placesWas: ask.isOfLandings ? nil : ask.was?.places,
                purposeWas: ask.isOfLandings ? nil : ask.was?.purpose,
                landing: ask.proposal.shape?.landing, landingWas: ask.was?.landing,
                session: ask.session.row, sessionName: ask.session.name,
                foreign: ask.session.own ? nil : true, at: ask.at)
        }
    }
}
