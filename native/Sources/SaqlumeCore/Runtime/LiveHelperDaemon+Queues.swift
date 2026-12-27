import Foundation

// A project's queues as its sessions see and change them (task 543):
// `describe_queues` and `set_queue`. What stands in them is the hall's
// (`QueueHall`) and the wrapper's. What a session asks for without the owner's
// words waits in the window for their press (task 544).

/// What `set_queue` asks.
struct QueueChangeRequest: Equatable, Sendable {
    let name: String
    var places: Int?
    var purpose: String?
    var remove = false
    /// The owner's words that allow it, as the session quotes them.
    var quote: String?
}

extension LiveHelperDaemon {
    /// The most of the owner's message `describe_queues` shows: it is kept
    /// whole, and the window reads no answer longer than a megabyte.
    static let longestAllowedShown = 2_000

    /// Makes, changes or takes away a queue of the caller's project, on the
    /// owner's words alone. A call without them is the proposal the owner's
    /// next words may answer, or their press in the window.
    func setQueue(_ asked: QueueChangeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        guard QueueDescription.isName(asked.name) else { throw QueueRefusal.badName }
        let project = try await queueProject(context)
        let agent: TrackerAgent
        do {
            agent = try await trackerAgent(context)
        } catch TrackerAgentRefusal.notInASession {
            throw QueueRefusal.notInASession
        }

        var was: QueueDescription?
        switch hall.store.read(project: project, name: asked.name) {
        case let .queue(found): was = found
        case .none: if asked.remove { throw QueueRefusal.unknown(asked.name) }
        // One that does not read is made anew or taken away like any other.
        case .unreadable: break
        }
        var shape: QueueProposal.Shape?
        if !asked.remove {
            guard let places = asked.places, (1...QueueDescription.maximumPlaces).contains(places) else {
                throw QueueRefusal.badPlaces
            }
            let purpose = (asked.purpose ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !purpose.isEmpty, purpose.count <= QueueDescription.maximumPurpose else {
                throw QueueRefusal.badPurpose
            }
            shape = QueueProposal.Shape(places: places, purpose: purpose)
            if let was, was.places == places, was.purpose == purpose {
                return Self.queueSet(was, changed: false)
            }
        }

        let proposal = QueueProposal(project: project, name: asked.name, shape: shape)
        let session = await queueAsker(agent, context: context)
        var heard = heardPrompts(heardBy: agent.holder, process: agent.process)
        // The owner's words in the tracker, their press on an answer among
        // them; a project may have no tracker.
        if let place = try? await agentTrackerDesk(context) {
            heard += await place.desk.heardWords(heardBy: agent.holder, process: agent.process)
        }
        // The owner declined it with a press: what they said before is no
        // answer to it any more.
        if let declined = queueAsks.declinedAt(
            asked.name, in: project, by: agent.holder, process: agent.process)
        {
            heard.removeAll { $0.at <= declined }
            if heard.isEmpty, queueAsks.isDeclined(proposal, by: agent.holder, process: agent.process) {
                throw QueueRefusal.declined(asked.name)
            }
        }
        guard let said = QueuePermission.words(
            asked.quote, of: asked.name,
            since: queueAsks.proposedAt(proposal, by: agent.holder, process: agent.process), among: heard)
        else {
            queueAsks.propose(proposal, was: was?.shape, by: session, at: dependencies.clock())
            await publishIncidentSnapshot()
            throw QueueRefusal.ownerWord(asked.name, own: session.own)
        }

        var queue: QueueDescription?
        if let shape {
            queue = QueueDescription(
                project: project, name: asked.name, places: shape.places, purpose: shape.purpose,
                allowed: .init(
                    words: said.words, at: said.at, session: agent.title, own: session.own ? true : nil))
        }
        switch await hall.change(project: project, name: asked.name, to: queue) {
        case .busy, .moved: throw QueueRefusal.busy(asked.name)
        case let .failed(reason): throw QueueRefusal.failed(asked.name, reason)
        case .done: break
        }
        queueAsks.settled(asked.name, in: project, by: session)
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        guard let queue else {
            return HelperRouteResponse(type: "queue_set", payload: [
                "queue": .string(asked.name), "removed": .bool(true), "changed": .bool(true),
            ])
        }
        return Self.queueSet(queue, changed: true)
    }

    private static func queueSet(_ queue: QueueDescription, changed: Bool) -> HelperRouteResponse {
        HelperRouteResponse(type: "queue_set", payload: [
            "queue": .string(queue.name), "places": .number(Double(queue.places)), "purpose": .string(queue.purpose),
            "changed": .bool(changed), "run": .string(QueueWords.command(queue.name)),
        ])
    }

    /// The queues of the caller's project, who stands in them and where the
    /// caller's own commands do.
    func describeQueues(context: RequestContext) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        let project = try await queueProject(context)
        var session: JSONValue?
        if case let (kind, found)? = try? await standing(of: context), kind != .outside { session = found }
        let rows = shared.snapshot()?.agents ?? []
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var queues: [JSONValue] = []
        for queue in hall.store.queues(of: project) {
            guard let desk = await hall.desk(queue.key) else { continue }
            let state = await desk.state()
            let read = LoadDeskReading.payload(
                state, runs: .queued, mine: session.flatMap(Self.sessionID), myName: nil,
                name: { Self.rowName($0, in: rows) }, home: home)
            var fields: [String: JSONValue] = [
                "name": .string(queue.name), "places": .number(Double(queue.places)),
                "purpose": .string(queue.purpose), "run": .string(QueueWords.command(queue.name)),
                "allowed": .object([
                    queue.allowed.pressed == true ? "pressed" : "words":
                        queue.allowed.pressed == true ? .bool(true) : .string(Self.shown(queue.allowed.words)),
                    "at": .string(ISO8601DateFormatter().string(from: queue.allowed.at)),
                    "session_name": queue.allowed.session.map(JSONValue.string) ?? .null,
                ]),
            ]
            if state.held { fields["held_by_owner"] = .bool(true) }
            for key in ["holders", "waiting", "outside"] { fields[key] = read[key] }
            if case let .object(you)? = read["you"] {
                fields["you"] = .object(you.filter { ["waiting", "holding"].contains($0.key) })
            }
            queues.append(.object(fields))
        }
        return HelperRouteResponse(type: "queues", payload: [
            "project": .string(Self.homeRelative(project, home: home)), "queues": .array(queues),
        ])
    }

    // MARK: - The owner's presses

    /// `remove_queue`: the owner takes away a queue nobody stands in.
    func removeQueue(project: String, name: String, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        if case .none = hall.store.read(project: project, name: name) { throw QueueRefusal.unknown(name) }
        switch await hall.change(project: project, name: name, to: nil) {
        case .busy, .moved: throw QueueRefusal.busy(name)
        case let .failed(reason): throw QueueRefusal.failed(name, reason)
        case .done: break
        }
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        return HelperRouteResponse(type: "queue_removed", payload: ["queue": .string(name)])
    }

    /// `answer_queue_proposal`: the owner allowed what a session asked of a
    /// queue, or declined it. Allowed is what they saw and of the queue they
    /// saw it of; while somebody stands in it, it waits on.
    func answerQueueProposal(_ id: String, allow: Bool, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        settleQueueAsks(hall)
        guard let ask = queueAsks[id] else {
            await publishIncidentSnapshot()
            throw QueueRefusal.proposalGone
        }
        let (project, name) = (ask.proposal.project, ask.proposal.name)
        if allow {
            let queue = ask.proposal.shape.flatMap {
                QueueDescription(
                    project: project, name: name, places: $0.places, purpose: $0.purpose,
                    allowed: .init(
                        words: "", at: dependencies.clock(), session: ask.session.name, pressed: true,
                        own: ask.session.own ? true : nil))
            }
            switch await hall.change(project: project, name: name, to: queue, was: .some(ask.was)) {
            case .busy: throw QueueRefusal.busy(name)
            case let .failed(reason): throw QueueRefusal.failed(name, reason)
            case .moved:
                settleQueueAsks(hall)
                await publishIncidentSnapshot()
                throw QueueRefusal.proposalGone
            case .done: break
            }
            queueAsks.drop { $0.id == id }
            tell(ask, Self.allowed(ask, queue))
        } else {
            queueAsks.decline(id, at: dependencies.clock())
            tell(ask, "the owner declined your proposal about queue \(name). Do not propose the same again until they "
                + "write to you.")
        }
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        return HelperRouteResponse(type: "queue_proposal_answered", payload: ["allowed": .bool(allow)])
    }

    private static func allowed(_ ask: QueueAsk, _ queue: QueueDescription?) -> String {
        guard let queue else { return "the owner allowed it: queue \(ask.proposal.name) is removed." }
        let places = queue.places == 1 ? "1 place" : "\(queue.places) places"
        return "the owner allowed it: queue \(queue.name) \(ask.was == nil ? "is made" : "is changed"), \(places). "
            + "Run a command in it as \(QueueWords.command(queue.name))."
    }

    /// Drops what there is nothing left to ask of: the queue is so already, or
    /// is another than the one the session spoke of, and the owner's press
    /// would undo what they allowed since. Then the sessions are told all there
    /// is to tell.
    private func settleQueueAsks(_ hall: QueueHall) {
        func now(_ ask: QueueAsk) -> QueueProposal.Shape? {
            guard case let .queue(found) = hall.store.read(project: ask.proposal.project, name: ask.proposal.name)
            else { return nil }
            return found.shape
        }
        for ask in queueAsks.drop({ now($0) != $0.was }) where ask.declinedAt == nil {
            tell(ask, now(ask) == ask.proposal.shape
                ? "queue \(ask.proposal.name) is so already: nothing is left to ask."
                : "queue \(ask.proposal.name) has changed since you proposed, and the proposal is dropped. See "
                    + "describe_queues, and propose anew if it is still needed.")
        }
        sayAnswers()
    }

    private func tell(_ ask: QueueAsk, _ words: String) {
        guard let row = ask.session.row else { return }
        ownerAnswers.append(OwnerAnswer(
            id: UUID(), row: row, holder: ask.session.holder, text: Self.windowsMark + words))
    }

    /// The caller as an ask of its keeps it. A session with no row yet is
    /// taken for one the window cannot type into.
    private func queueAsker(_ agent: TrackerAgent, context: RequestContext) async -> QueueAsk.Session {
        let found = try? await standing(of: context)
        return QueueAsk.Session(
            row: found?.1.flatMap(Self.sessionID), name: agent.title, holder: agent.holder, process: agent.process,
            own: found?.0 == .own)
    }

    /// Once a cycle, after the sessions were looked at: the asks of those that
    /// are gone go with them. With monitoring off nobody can be looked for,
    /// and they wait.
    func settleQueueSessions() async {
        guard !queueAsks.all.isEmpty, shared.settings().monitoringEnabled, sessionRegistry.hasCycled else { return }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let before = queueAsks
        queueAsks.follow { asked in
            guard let now = Self.asker(asked.holder, row: asked.row ?? "", among: sessions, shape: shape) else {
                return asked.row == nil ? asked : nil
            }
            var asked = asked
            (asked.row, asked.own) = (now.id, isOwn(now))
            return asked
        }
        if queueAsks != before { await publishIncidentSnapshot() }
    }

    private static func shown(_ words: String) -> String {
        words.count <= longestAllowedShown ? words : words.prefix(longestAllowedShown - 1) + "…"
    }

    /// The project of the folder the caller works in, the same for every
    /// working copy of it.
    func queueProject(_ context: RequestContext) async throws -> String {
        guard let folder = try await callerFolderPlace(context) else { throw QueueRefusal.notInASession }
        if folder.ofThreadServer { throw QueueRefusal.threadFolderUnknown }
        return QueueProject.root(of: folder.path)
    }
}

enum QueueRefusal: Error, Equatable, Sendable {
    case notInASession
    /// A Codex thread no window shows: its folder is the server's.
    case threadFolderUnknown
    case badName
    case badPlaces
    case badPurpose
    case unknown(String)
    /// `own`: the owner's press reaches the session by itself.
    case ownerWord(String, own: Bool)
    /// The owner pressed «decline» and has not written since.
    case declined(String)
    /// What the owner pressed a button of is not asked any more.
    case proposalGone
    case busy(String)
    case failed(String, String)
}

extension QueueRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .notInASession, .threadFolderUnknown: "not_in_a_session"
        case .badName: "queue_bad_name"
        case .badPlaces: "queue_bad_places"
        case .badPurpose: "queue_bad_purpose"
        case .unknown: "queue_unknown"
        case .ownerWord: "queue_owner_word"
        case .declined: "queue_declined"
        case .proposalGone: "queue_proposal_gone"
        case .busy: "queue_busy"
        case .failed: "queue_not_written"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .notInASession:
            "A project's queues are read and set by an agent session standing in the project, and this caller "
                + "is in none that saqlume sees."
        case .threadFolderUnknown:
            "This Codex thread runs on Codex's shared server and no Saqlume window shows it yet, so Saqlume "
                + "does not know its project. A conversation just started shows within a few seconds: try again then."
        case .badName:
            "A queue's name is a lowercase Latin letter and up to 39 more lowercase letters, digits and hyphens."
        case .badPlaces:
            "places is how many commands run in the queue at once, from 1 to \(QueueDescription.maximumPlaces)."
        case .badPurpose:
            "purpose says what the queue is for, in at most \(QueueDescription.maximumPurpose) characters."
        case let .unknown(name):
            "This project has no queue \(name)."
        case let .ownerWord(name, own):
            "Nothing changed: a queue is made, changed or removed only as the owner allows. They see this proposal in "
                + "the Queues tab of saqlume's window. Tell them the queue, its places and what it is for. "
                + (own
                    ? "A press there comes to you by itself: end your turn or go on with other work, and do not ask "
                        + "again. If they answer you in words, call set_queue again the same with their words in quote"
                    : "A press there does not wake this session: ask them to answer you here in words, then call "
                        + "set_queue again the same with their words in quote")
                + "; words count when they name \(name), or were said after this call."
        case let .declined(name):
            "Nothing changed: the owner declined this for queue \(name). Do not propose it again until they write to you."
        case .proposalGone:
            "This is not asked any more: the session is gone, or the queue has changed since."
        case let .busy(name):
            "Nothing changed: a command stands in queue \(name), or the helper has just started and does not know "
                + "yet who does. Only an empty queue is changed or removed."
        case let .failed(name, reason):
            "Queue \(name) was not changed: \(reason)."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
