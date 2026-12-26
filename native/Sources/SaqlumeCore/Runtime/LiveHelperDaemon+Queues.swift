import Foundation

// A project's queues as its sessions see and change them (task 543):
// `describe_queues` and `set_queue`. What stands in them is the hall's
// (`QueueHall`) and the wrapper's.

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
    /// next words may answer.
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
        let session = Self.promptsKey(agent.holder, agent.process)
        var heard = heardPrompts(heardBy: agent.holder, process: agent.process)
        // The owner's words in the tracker, their press on an answer among
        // them; a project may have no tracker.
        if let place = try? await agentTrackerDesk(context) {
            heard += await place.desk.heardWords(heardBy: agent.holder, process: agent.process)
        }
        guard let said = QueuePermission.words(
            asked.quote, of: asked.name, since: await hall.proposedAt(proposal, by: session), among: heard)
        else {
            await hall.propose(proposal, by: session)
            throw QueueRefusal.ownerWord(asked.name)
        }

        var queue: QueueDescription?
        if let shape {
            queue = QueueDescription(
                project: project, name: asked.name, places: shape.places, purpose: shape.purpose,
                allowed: .init(words: said.words, at: said.at, session: agent.title))
        }
        switch await hall.change(project: project, name: asked.name, to: queue) {
        case .busy: throw QueueRefusal.busy(asked.name)
        case let .failed(reason): throw QueueRefusal.failed(asked.name, reason)
        case .done: break
        }
        await hall.answered(by: session, project: project, name: asked.name)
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
            let read = LoadDeskReading.payload(
                await desk.state(), runs: .queued, mine: session.flatMap(Self.sessionID), myName: nil,
                name: { Self.rowName($0, in: rows) }, home: home)
            var fields: [String: JSONValue] = [
                "name": .string(queue.name), "places": .number(Double(queue.places)),
                "purpose": .string(queue.purpose), "run": .string(QueueWords.command(queue.name)),
                "allowed": .object([
                    "words": .string(Self.shown(queue.allowed.words)),
                    "at": .string(ISO8601DateFormatter().string(from: queue.allowed.at)),
                    "session_name": queue.allowed.session.map(JSONValue.string) ?? .null,
                ]),
            ]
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
    case ownerWord(String)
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
        case let .ownerWord(name):
            "Nothing changed: a queue is made, changed or removed on the owner's words alone, and quote is in none "
                + "that speak of this one. Words count when they name \(name), or were said after this call."
        case let .busy(name):
            "Nothing changed: a command stands in queue \(name), or the helper has just started and does not know "
                + "yet who does. Only an empty queue is changed or removed."
        case let .failed(name, reason):
            "Queue \(name) was not changed: \(reason)."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
