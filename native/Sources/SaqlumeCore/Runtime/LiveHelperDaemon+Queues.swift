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

/// What `set_landing` asks (task 545).
struct LandingChangeRequest: Equatable, Sendable {
    var into: String?
    var by: String?
    var check: String?
    var remove = false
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

        let session = await queueAsker(agent, context: context)
        let said = try await ownersWords(
            asked.quote, for: QueueProposal(project: project, name: asked.name, shape: shape), was: was?.shape,
            by: agent, session, context: context)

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

    /// The owner's words that allow `proposal`. Without them it is put to the
    /// owner, and refused till they answer.
    private func ownersWords(
        _ quote: String?, for proposal: QueueProposal, was: QueueProposal.Shape?, by agent: TrackerAgent,
        _ session: QueueAsk.Session, context: RequestContext
    ) async throws -> TrackerHeardWords {
        let (project, name) = (proposal.project, proposal.name)
        let heard = try await heardSinceDeclined(proposal, by: agent, context: context)
        if let said = QueuePermission.words(
            quote, of: name == LandingRule.askName ? nil : name,
            since: queueAsks.proposedAt(proposal, by: agent.holder, process: agent.process), among: heard)
        { return said }
        queueAsks.propose(proposal, was: was, by: session, at: dependencies.clock())
        await publishIncidentSnapshot()
        throw QueueRefusal.ownerWord(name, own: session.own)
    }

    /// The owner's words to the session, those before they last declined it
    /// anything of this queue left out. Refused when they declined this very
    /// thing and have not written since.
    func heardSinceDeclined(
        _ proposal: QueueProposal, by agent: TrackerAgent, context: RequestContext
    ) async throws -> [TrackerHeardWords] {
        let (project, name) = (proposal.project, proposal.name)
        var heard = heardPrompts(heardBy: agent.holder, process: agent.process)
        // The owner's words in the tracker, their press on an answer among
        // them; a project may have no tracker.
        if let place = try? await agentTrackerDesk(context) {
            heard += await place.desk.heardWords(heardBy: agent.holder, process: agent.process)
        }
        // The owner declined it with a press: what they said before is no
        // answer to it any more.
        if let declined = queueAsks.declinedAt(name, in: project, by: agent.holder, process: agent.process) {
            heard.removeAll { $0.at <= declined }
            if heard.isEmpty, queueAsks.isDeclined(proposal, by: agent.holder, process: agent.process) {
                throw QueueRefusal.declined(name)
            }
        }
        return heard
    }

    /// Allows the branches of the caller's project to be landed (task 545),
    /// says how, or ends it: on the owner's words about this very thing.
    func setLanding(_ asked: LandingChangeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        let project = try await queueProject(context)
        let agent: TrackerAgent
        do {
            agent = try await trackerAgent(context)
        } catch TrackerAgentRefusal.notInASession {
            throw QueueRefusal.notInASession
        }
        let was = hall.store.shape(project: project, name: LandingRule.askName)
        var shape: LandingShape?
        if asked.remove {
            if case .none = hall.store.landing(of: project) { throw QueueRefusal.unknown(LandingRule.askName) }
        } else {
            guard let into = asked.into, LandingBranch.isBranch(into), await Self.hasBranch(into, in: project) else {
                throw QueueRefusal.badBranch(asked.into)
            }
            guard let by = asked.by.flatMap(LandingRule.Way.init) else { throw QueueRefusal.badWay }
            let check = asked.check?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (check?.count ?? 0) <= LandingRule.maximumCheck else { throw QueueRefusal.badCheck }
            shape = LandingShape(into: into, by: by, check: check?.isEmpty == false ? check : nil)
            if let shape, shape == was?.landing { return Self.landingSet(shape, changed: false) }
        }
        let session = await queueAsker(agent, context: context)
        let said = try await ownersWords(
            asked.quote,
            for: QueueProposal(
                project: project, name: LandingRule.askName,
                shape: shape.map { QueueProposal.Shape(places: 1, purpose: "", landing: $0) }),
            was: was, by: agent, session, context: context)
        let rule = shape.flatMap {
            LandingRule(
                project: project, into: $0.into, by: $0.by, check: $0.check,
                allowed: .init(words: said.words, at: said.at, session: agent.title, own: session.own ? true : nil))
        }
        switch await hall.changeLanding(project: project, to: rule) {
        case .busy, .moved: throw QueueRefusal.busy(LandingRule.askName)
        case let .failed(reason): throw QueueRefusal.failed(LandingRule.askName, reason)
        case .done: break
        }
        queueAsks.settled(LandingRule.askName, in: project, by: session)
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        guard let shape else {
            return HelperRouteResponse(type: "landing_set", payload: ["removed": .bool(true), "changed": .bool(true)])
        }
        return Self.landingSet(shape, changed: true)
    }

    private static func hasBranch(_ branch: String, in project: String) async -> Bool {
        let ref = "refs/heads/\(branch)"
        return await Task.detached { ProjectGit.refs([ref], in: project)[ref] != nil }.value
    }

    private static func fields(_ landing: LandingShape) -> [String: JSONValue] {
        [
            "into": .string(landing.into), "by": .string(landing.by.rawValue),
            "check": landing.check.map(JSONValue.string) ?? .null, "run": .string(QueueWords.landCommand),
        ]
    }

    private static func landingSet(_ landing: LandingShape, changed: Bool) -> HelperRouteResponse {
        var payload = fields(landing)
        payload["changed"] = .bool(changed)
        return HelperRouteResponse(type: "landing_set", payload: payload)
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
        var standing: [(queue: QueueDescription, state: LoadDeskState)] = []
        for queue in hall.store.queues(of: project) {
            if let desk = await hall.desk(queue.key) { standing.append((queue, await desk.state())) }
        }
        standing += await hall.branchQueues(of: project).map { ($0.queue, $0.state) }
        var queues: [JSONValue] = []
        for (queue, state) in standing {
            let read = LoadDeskReading.payload(
                state, runs: .queued, mine: session.flatMap(Self.sessionID), myName: nil,
                name: { Self.rowName($0, in: rows) }, home: home)
            var fields: [String: JSONValue] = [
                "name": .string(queue.name), "places": .number(Double(queue.places)),
                "purpose": .string(queue.purpose), "run": .string(QueueWords.command(queue.name)),
            ]
            // A branch's queue is there by the landings' own permission.
            if LandingBranch.branch(of: queue.name) == nil { fields["allowed"] = Self.shown(queue.allowed) }
            if state.held { fields["held_by_owner"] = .bool(true) }
            for key in ["holders", "waiting", "outside"] { fields[key] = read[key] }
            if case let .object(you)? = read["you"] {
                fields["you"] = .object(you.filter { ["waiting", "holding"].contains($0.key) })
            }
            queues.append(.object(fields))
        }
        var payload: [String: JSONValue] = [
            "project": .string(Self.homeRelative(project, home: home)), "queues": .array(queues),
        ]
        if case let .rule(rule) = hall.store.landing(of: project) {
            payload["landing"] = .object(
                Self.fields(rule.shape).merging(["allowed": Self.shown(rule.allowed)]) { $1 })
        }
        // The names alone: the tool is every project's, and a command may hold
        // an address or a key.
        if !outsideQueues.isEmpty { payload["outside"] = .array(outsideQueues.map { .string($0.name) }) }
        return HelperRouteResponse(type: "queues", payload: payload)
    }

    // MARK: - The owner's presses

    /// `remove_queue`: the owner takes away a queue nobody stands in.
    func removeQueue(project: String, name: String, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        if case .none = hall.store.read(project: project, name: name) { throw QueueRefusal.unknown(name) }
        let changed: QueueHall.Changed
        if let branch = LandingBranch.branch(of: name) {
            // The landings go with the queue of the branch they go into;
            // another branch's goes by itself.
            guard hall.store.shape(project: project, name: LandingRule.askName)?.landing?.into == branch else {
                throw QueueRefusal.goesByItself(name)
            }
            changed = await hall.changeLanding(project: project, to: nil)
        } else {
            changed = await hall.change(project: project, name: name, to: nil)
        }
        switch changed {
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
            let allowed = QueueDescription.Allowed(
                words: "", at: dependencies.clock(), session: ask.session.name, pressed: true,
                own: ask.session.own ? true : nil)
            let changed: QueueHall.Changed
            if ask.proposal.isOutside {
                let queue = ask.proposal.shape?.outside.map { OutsideQueue(name: name, command: $0, allowed: allowed) }
                changed = changeOutside(name, to: queue, was: .some(ask.was))
            } else if ask.isOfLandings {
                let rule = ask.proposal.shape?.landing.flatMap {
                    LandingRule(project: project, into: $0.into, by: $0.by, check: $0.check, allowed: allowed)
                }
                changed = await hall.changeLanding(project: project, to: rule, was: .some(ask.was))
            } else {
                let queue = ask.proposal.shape.flatMap {
                    QueueDescription(
                        project: project, name: name, places: $0.places, purpose: $0.purpose, allowed: allowed)
                }
                changed = await hall.change(project: project, name: name, to: queue, was: .some(ask.was))
            }
            switch changed {
            case .busy: throw QueueRefusal.busy(name)
            case let .failed(reason): throw QueueRefusal.failed(name, reason)
            case .moved:
                settleQueueAsks(hall)
                await publishIncidentSnapshot()
                throw QueueRefusal.proposalGone
            case .done: break
            }
            queueAsks.drop { $0.id == id }
            tell(ask, Self.allowed(ask))
        } else {
            queueAsks.decline(id, at: dependencies.clock())
            tell(ask, "the owner declined your proposal about \(ask.subject). Do not propose the same again until they "
                + "write to you.")
        }
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        return HelperRouteResponse(type: "queue_proposal_answered", payload: ["allowed": .bool(allow)])
    }

    private static func allowed(_ ask: QueueAsk) -> String {
        let name = ask.proposal.name
        if ask.proposal.isOutside {
            return ask.proposal.shape == nil
                ? "the owner allowed it: queue \(name) is shown no more."
                : "the owner allowed it: queue \(name) is shown in saqlume's window, in the block of queues kept elsewhere."
        }
        guard let shape = ask.proposal.shape else {
            return ask.isOfLandings
                ? "the owner allowed it: this project's branches are landed through saqlume no more."
                : "the owner allowed it: queue \(name) is removed."
        }
        if let landing = shape.landing {
            return "the owner allowed it: branches are landed into \(landing.into) unless another is named, by "
                + "\(landing.by.rawValue), \(landing.check.map { "checked with `\($0)`" } ?? "with no check"). Land one, "
                + "once the project's rules let you, as \(QueueWords.landCommand) <branch>."
        }
        let places = shape.places == 1 ? "1 place" : "\(shape.places) places"
        return "the owner allowed it: queue \(name) \(ask.was == nil ? "is made" : "is changed"), \(places). "
            + "Run a command in it as \(QueueWords.command(name))."
    }

    /// Drops what there is nothing left to ask of: the queue is so already, or
    /// is another than the one the session spoke of, and the owner's press
    /// would undo what they allowed since. Then the sessions are told all there
    /// is to tell.
    func settleQueueAsks(_ hall: QueueHall) {
        func now(_ ask: QueueAsk) -> QueueProposal.Shape? {
            ask.proposal.isOutside
                ? outsideQueue(ask.proposal.name)?.shape
                : hall.store.shape(project: ask.proposal.project, name: ask.proposal.name)
        }
        for ask in queueAsks.drop({ now($0) != $0.was }) where ask.declinedAt == nil {
            tell(ask, now(ask) == ask.proposal.shape
                ? "\(ask.subject) is so already: nothing is left to ask."
                : "\(ask.subject) has changed since you proposed, and the proposal is dropped. See "
                    + "describe_queues, and propose anew if it is still needed.")
        }
        sayAnswers()
    }

    /// Before any session is answered: a new ask would write over the old.
    func readQueueAsks(from folder: URL) {
        let file = QueueAsksFile(folder: folder)
        do {
            queueAsks = try file.read()
        } catch {
            logFailure(component: "queue_asks", operation: "read", error: error)
        }
        queueAsksFile = file
    }

    func saveQueueAsks() {
        do {
            try queueAsksFile?.write(queueAsks.kept)
        } catch {
            logFailure(component: "queue_asks", operation: "write", error: error)
        }
    }

    private func tell(_ ask: QueueAsk, _ words: String) {
        guard let row = ask.session.row else { return }
        ownerAnswers.append(OwnerAnswer(
            id: UUID(), row: row, holder: ask.session.holder, text: Self.windowsMark + words))
    }

    /// The caller as an ask of its keeps it. A session with no row yet is
    /// taken for one the window cannot type into.
    func queueAsker(_ agent: TrackerAgent, context: RequestContext) async -> QueueAsk.Session {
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
        queueAsks.follow(at: dependencies.clock()) { asked in
            guard let now = Self.asker(asked.holder, row: asked.row ?? "", among: sessions, shape: shape) else {
                return asked.row == nil ? asked : nil
            }
            var asked = asked
            (asked.row, asked.own) = (now.id, isOwn(now))
            // A Codex thread stays who asked. Another agent's session has the
            // id and the process it is in now: either may change next.
            if now.vendor != .codex {
                asked.process = now.rootIdentity
                if let id = now.agentSessionID { asked.holder = "\(now.vendor.rawValue) \(id)" }
            }
            return asked
        }
        if queueAsks != before { await publishIncidentSnapshot() }
    }

    private static func shown(_ allowed: QueueDescription.Allowed) -> JSONValue {
        .object([
            allowed.pressed == true ? "pressed" : "words":
                allowed.pressed == true ? .bool(true) : .string(shown(allowed.words)),
            "at": .string(ISO8601DateFormatter().string(from: allowed.at)),
            "session_name": allowed.session.map(JSONValue.string) ?? .null,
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
    case badBranch(String?)
    case badWay
    case badCheck
    /// A branch's queue the owner need not remove (task 545).
    case goesByItself(String)
    case unknown(String)
    /// `own`: the owner's press reaches the session by itself.
    case ownerWord(String, own: Bool)
    /// The owner pressed «decline» and has not written since.
    case declined(String)
    /// What the owner pressed a button of is not asked any more.
    case proposalGone
    case busy(String)
    case failed(String, String)
    /// Of the queues shown and not kept (task 604).
    case badCommand
    case notShown(String)
    case tooManyShown
    /// Only the owner's press allows it; `command` nil to show it no more.
    case ownerPress(String, command: String?, own: Bool)
}

extension QueueAsk {
    /// What it is about, in words.
    var subject: String {
        proposal.isOutside ? "showing queue \(proposal.name)" : QueueRefusal.subject(proposal.name)
    }
}

extension QueueRefusal: HelperRouteFailure, DiagnosticallyNameable {
    /// What a proposal is about, in words.
    static func subject(_ name: String) -> String {
        name == LandingRule.askName ? "landing branches through saqlume" : "queue \(name)"
    }

    var routeFailureCode: String {
        switch self {
        case .notInASession, .threadFolderUnknown: "not_in_a_session"
        case .badName: "queue_bad_name"
        case .badPlaces: "queue_bad_places"
        case .badPurpose: "queue_bad_purpose"
        case .badBranch: "landing_bad_branch"
        case .badWay: "landing_bad_way"
        case .badCheck: "landing_bad_check"
        case .goesByItself: "queue_goes_by_itself"
        case .unknown: "queue_unknown"
        case .ownerWord: "queue_owner_word"
        case .declined: "queue_declined"
        case .proposalGone: "queue_proposal_gone"
        case .busy: "queue_busy"
        case .failed: "queue_not_written"
        case .badCommand: "queue_bad_command"
        case .notShown: "queue_unknown"
        case .tooManyShown: "queue_too_many"
        case .ownerPress: "queue_owner_press"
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
        case let .badBranch(name):
            name.map { "This project has no branch \($0): into names one that is there, letter for letter." }
                ?? "into names the branch the others are landed into, such as main."
        case .badWay:
            "by is rebase or merge: how a branch takes in what is new in its target."
        case .badCheck:
            "check is a line for sh of at most \(LandingRule.maximumCheck) characters; put a longer one into a script "
                + "of the project."
        case let .goesByItself(name):
            "Queue \(name) is a branch's: it goes by itself once nobody stands in it."
        case let .unknown(name):
            name == LandingRule.askName
                ? "The branches of this project are not landed through saqlume." : "This project has no queue \(name)."
        case let .ownerWord(name, own) where name == LandingRule.askName:
            "Nothing changed: branches are landed through saqlume only as the owner allows. They see this proposal in "
                + "the Queues tab of saqlume's window. Tell them the branch, whether by rebase or by merge, and the "
                + "check, or that there is none. "
                + (own
                    ? "A press there comes to you by itself: end your turn or go on with other work, and do not ask "
                        + "again. If they answer you in words, call set_landing again the same with their words in quote"
                    : "A press there does not wake this session: ask them to answer you here in words, then call "
                        + "set_landing again the same with their words in quote")
                + "; only words said after this call count."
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
            "Nothing changed: the owner declined this for \(Self.subject(name)). Do not propose it again until they write to you."
        case .proposalGone:
            "This is not asked any more: the session is gone, or the queue has changed since."
        case let .busy(name) where name == LandingRule.askName || LandingBranch.branch(of: name) != nil:
            "Nothing changed: a command stands in the queue of a branch, or the helper has just started and does not "
                + "know yet who does. Landings are ended with all of them empty."
        case let .busy(name):
            "Nothing changed: a command stands in queue \(name), or the helper has just started and does not know "
                + "yet who does. Only an empty queue is changed or removed."
        case let .failed(name, reason):
            "Nothing changed for \(Self.subject(name)): \(reason)."
        case .badCommand:
            "command is one line for sh of at most \(OutsideQueue.maximumCommand) characters that prints the queue's "
                + "state as JSON; put a longer one into a script."
        case let .notShown(name):
            "saqlume shows no queue \(name) of another program."
        case .tooManyShown:
            "saqlume shows \(OutsideQueue.most) such queues already, and no more: remove one first."
        case let .ownerPress(name, command, own):
            "Nothing changed: only the owner's press allows this, and no words do. The proposal stands in the block of "
                + "queues kept elsewhere, in the Queues tab of saqlume's window unless the owner moved the block. Tell "
                + "the owner where it is and "
                + (command.map { "quote them the command whole, for saqlume will run it by itself while they look: \($0)" }
                    ?? "that queue \(name) would be shown no more")
                + ". "
                + (own
                    ? "The press comes to you by itself: end your turn or go on with other work, and do not ask again."
                    : "The press does not wake this session: once the owner says they pressed, call show_queue again the "
                        + "same, and it answers that it is so.")
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
