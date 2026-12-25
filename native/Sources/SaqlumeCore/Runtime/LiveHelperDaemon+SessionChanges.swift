import Foundation

// The changes of sessions (task 453): the copy of the project a session
// works in is taken as its turn begins and ends and as the owner says
// something, at once and off the daemon's turn; what is written of it waits
// for the project's turn. See
// `docs/records/2026-12-24-session-changes-design.md`.

/// What the daemon keeps of the changes of sessions, by the name of a
/// session in the store (`ChangeOwner`).
struct SessionChangesState {
    var sessions: [String: SessionWork] = [:]
    /// The sessions at work in each copy.
    var copies: [String: Set<String>] = [:]
    /// The copies not taken again till then: the last taking of each did
    /// not end in time.
    var quiet: [String: Date] = [:]
    /// Grows with every boundary of a session; none where nothing is kept.
    var marks: [String: Int] = [:]
    /// When what is kept was last looked over.
    var sweptAt: Date?
    /// The owner's comments on the changes, and the packets of them that
    /// have yet to reach their sessions, by the words the window says of
    /// them.
    let comments = SessionCommentDesk()
    var waiting: [String: WaitingPacket] = [:]

    /// Nothing is kept of session [key], and it is at work nowhere.
    mutating func leave(_ key: String) {
        marks[key] = nil
        for root in copies.keys { copies[root]?.remove(key) }
    }
}

/// A packet of the owner's comments, by the record of the changes it is on.
struct SessionPacket: Equatable, Sendable {
    let record: String
    let number: Int
}

struct SessionWork {
    let vendor: AgentVendor
    let id: String
    var turns = SessionTurns()
    /// Whether a cycle has seen its row, and when the helper first heard
    /// of it.
    var wasSeen = false
    let since: Date
    /// Another session runs it: what it does is of that one.
    var isAnothers: Bool?
    /// The copy as it was last taken, and everything written of it.
    var taken: Task<TakenCopy, Never>?
    var written: Task<Void, Never>?
    /// How much of it is not written yet.
    var pending = 0
    /// The session was asked to name its copy.
    var wasAsked = false

    var holder: LeaseHolder { .session(vendor: vendor, sessionID: id) }
}

/// The copy of a project a session stands in, taken at a moment of its work.
struct TakenCopy: Sendable {
    /// Where the session stands, and the copy it named there.
    var folder: String?
    var named: NamedCopy?
    var place: Place?
    /// The copy it stands in, and the project whose tasks it does when the
    /// one it named is of another repository of that project.
    var stands: Place?
    var home: SessionHome?
    var capture: ChangeCapture?
    var failed: String?
    /// The copy it was in before, when that is another, as it is now.
    var before: Place?
    var left: ChangeCapture?
    var began = 0
    var at = 0

    struct Place: Equatable, Sendable {
        /// The project as the trackers name it, and its main copy.
        let tracker: String
        let project: String
        let root: String
    }
}

/// The number in the Conversation of the words a turn begins with: known a
/// moment after the copy is taken.
final class SaidPlace: Sendable {
    typealias Value = (place: Int, isFirst: Bool)
    private let values: AsyncStream<Value>
    private let said: AsyncStream<Value>.Continuation

    init() { (values, said) = AsyncStream.makeStream(of: Value.self) }

    func say(_ value: Value?) {
        if let value { said.yield(value) }
        said.finish()
    }

    var value: Value? {
        get async {
            for await value in values { return value }
            return nil
        }
    }
}

extension LiveHelperDaemon {
    /// How long a copy is left alone after a taking of it that did not end
    /// in time.
    nonisolated static let changesQuiet: TimeInterval = 600

    /// Hears an event of a session's hook, right as the tracker of sessions
    /// does. Gives where to say the number of the owner's words in the
    /// Conversation, which has to be said or let go.
    func noteSessionTurn(_ event: HookEvent) -> SaidPlace? {
        guard event.vendor != .agy, event.subagentID == nil,
            let key = ChangeOwner.session(vendor: event.vendor, id: event.sessionID)?.folder
        else { return nil }
        let isScheduled =
            event.event == "UserPromptSubmit"
            && (event.prompt.flatMap(SessionSummary.armedText).map {
                sessionSummaries.isArmed($0, vendor: event.vendor, sessionID: event.sessionID)
            } ?? false)
        var work =
            sessionChanges.sessions[key]
            ?? SessionWork(vendor: event.vendor, id: event.sessionID.lowercased(), since: dependencies.clock())
        // A reviewer or a judge the helper itself runs: the brief is no word
        // of the owner's, and the clone goes with the run.
        if event.cwd?.hasPrefix(Self.reviewRuns(baseDirectory: baseDirectory) + "/") == true { work.isAnothers = true }
        let word = work.turns.take(event, isScheduled: isScheduled)
        sessionChanges.sessions[key] = work
        guard let word, work.isAnothers != true else { return nil }
        let isMessage = if case .message = word { true } else { false }
        let said = isMessage ? SaidPlace() : nil
        keepSession(key, word, folder: event.cwd, said: said, process: event.process?.identity)
        return said
    }

    /// The owner sent the session comments: they part its work as a message
    /// does, whether it has read them or not.
    func partSessionWork(_ key: String, by packet: SessionPacket, process: ProcessIdentity?) {
        let parts = key.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2, let vendor = AgentVendor(rawValue: parts[0]) else { return }
        var work =
            sessionChanges.sessions[key] ?? SessionWork(vendor: vendor, id: parts[1], since: dependencies.clock())
        let word = work.turns.takeComments()
        sessionChanges.sessions[key] = work
        guard work.isAnothers != true else { return }
        keepSession(key, word, packet: packet, process: process)
    }

    /// Hears what the rows of a cycle say of the turns, in the very turn of
    /// the daemon the cycle read the hooks in: an event taken between the
    /// two would be read as over.
    func settleSessionTurns(_ delta: SessionDelta) {
        noteTakenNotices()
        let now = dependencies.clock()
        if sessionChanges.sweptAt.map({ now.timeIntervalSince($0) >= 3_600 }) ?? true {
            sessionChanges.sweptAt = now
            Task { await sweepSessionChanges() }
        }
        guard !sessionChanges.sessions.isEmpty else { return }
        var rows: [String: TrackedAgentSession] = [:]
        // A window of codex goes by its process's session and by the thread
        // it shows.
        for session in delta.sessions {
            for id in [delta.shownThreads[session.id], delta.threads[session.id]?.id, session.agentSessionID] {
                guard let id, let key = ChangeOwner.session(vendor: session.vendor, id: id)?.folder else { continue }
                rows[key] = session
            }
        }
        for (key, was) in sessionChanges.sessions {
            var work = was
            let row = rows[key]
            work.wasSeen = work.wasSeen || row != nil
            if work.isAnothers == nil, let row {
                work.isAnothers = row.parentSessionID != nil
                if work.isAnothers == true { dropSessionChanges(key) }
            }
            var word: SessionTurns.Word?
            if let row {
                word = work.turns.take(state: row.state, isAsking: row.askingSince != nil)
            } else if work.wasSeen || now.timeIntervalSince(work.since) > 60 {
                word = work.turns.take(state: nil)
                if word == nil {
                    // Gone, once nothing is left to write.
                    if work.pending == 0 { sessionChanges.sessions[key] = nil }
                    continue
                }
            }
            sessionChanges.sessions[key] = work
            if let word, work.isAnothers != true { keepSession(key, word) }
        }
    }

    /// Whether session [holder] has yet to say which of the project's copies
    /// it works in: it stands in the main one, and there are others. Asked
    /// of a session once.
    func isCopyUnsure(of holder: LeaseHolder) async -> Bool {
        guard case let .session(vendor, id) = holder, let key = ChangeOwner.session(vendor: vendor, id: id)?.folder,
            let work = sessionChanges.sessions[key], !work.wasAsked, work.isAnothers != true,
            let taken = await work.taken?.value, taken.named == nil, let place = taken.place, place.root == place.project
        else { return false }
        let base = baseDirectory.path
        guard await Task.detached(operation: { TaskChangeDesk(base: base, project: place.project).hasOtherCopies }).value,
            sessionChanges.sessions[key]?.wasAsked == false
        else { return false }
        sessionChanges.sessions[key]?.wasAsked = true
        return true
    }

    /// The session [holder] works in the copy [root], whatever folder it
    /// stands in.
    func nameCopy(_ root: String, of holder: LeaseHolder?) {
        guard case let .session(vendor, id)? = holder, let key = ChangeOwner.session(vendor: vendor, id: id)?.folder,
            sessionChanges.sessions[key] != nil
        else { return }
        keepSession(key, .look, named: root)
    }

    /// The tasks sessions hold are others in [after] than in [before].
    func noteHeldTasks(before: TrackerIndex, after: TrackerIndex) {
        guard !sessionChanges.sessions.isEmpty else { return }
        for (key, work) in sessionChanges.sessions where work.isAnothers != true && work.turns.isOpen {
            let held = Self.heldTasks(work.holder, in: after)
            if held != Self.heldTasks(work.holder, in: before) { keepSession(key, .look, tasks: held) }
        }
    }

    /// The tasks sessions [ids] hold may be others: their trackers gave them
    /// those of the sessions they went on from.
    func noteHeldTasks(of holders: [LeaseHolder]) {
        for case let .session(vendor, id) in holders {
            guard let key = ChangeOwner.session(vendor: vendor, id: id)?.folder,
                sessionChanges.sessions[key]?.turns.isOpen == true
            else { continue }
            keepSession(key, .look)
        }
    }

    /// The tasks [holder] is at work on: those that wait for the owner too.
    nonisolated static func heldTasks(_ holder: LeaseHolder, in index: TrackerIndex) -> [Int] {
        index.items.filter { item in
            !item.isEpic && !item.isRelease && !item.isRoutine && !item.duplicate
                && [.working, .returned, .waiting, .review].contains(item.status)
                && item.session.flatMap(trackerHolder).map { same($0, holder) } == true
        }.map(\.number).sorted()
    }

    // MARK: Taking and writing

    /// Takes the copy session [key] stands in and leaves the writing to its
    /// turn, after everything written of the session before.
    @discardableResult
    func keepSession(
        _ key: String, _ word: SessionTurns.Word, folder: String? = nil, named: String? = nil, said: SaidPlace? = nil,
        tasks: [Int]? = nil, packet: SessionPacket? = nil, process: ProcessIdentity? = nil
    ) -> Task<Void, Never>? {
        guard let work = sessionChanges.sessions[key], !trackerState.stopped else { return nil }
        let base = baseDirectory.path
        let quiet = sessionChanges.quiet
        let clock = dependencies.clock
        let isMessage = if case .message = word { true } else { false }
        let holder = work.holder
        let prior = work.taken
        let taken = Task.detached { [weak self] () -> TakenCopy in
            var was = await prior?.value ?? TakenCopy()
            if folder == nil, was.folder == nil { was.folder = await self?.sessionPlaces().folder(of: holder) }
            let began = Int(clock().timeIntervalSince1970)
            var made = Self.take(
                key, after: was, folder: folder, named: named, isMessage: isMessage, quiet: quiet, base: base, clock: clock)
            if let stands = made.stands, let place = made.place, stands.project != place.project {
                let repository = await self?.repositories(of: stands.tracker).copy(of: place.root)?.repository
                if let repository, !repository.isOwn {
                    made.home = SessionHome(tracker: stands.tracker, main: repository.main)
                }
            }
            made.began = began
            made.at = Int(clock().timeIntervalSince1970)
            return made
        }
        let before = work.written
        let written = Task { [weak self] in
            await before?.value
            await self?.write(await taken.value, of: key, word, said: said, tasks: tasks, packet: packet, process: process)
            await self?.endWriting(of: key)
        }
        sessionChanges.sessions[key]?.pending += 1
        sessionChanges.sessions[key]?.taken = taken
        sessionChanges.sessions[key]?.written = written
        return written
    }

    private func endWriting(of key: String) { sessionChanges.sessions[key]?.pending -= 1 }

    /// The copy session [key] stands in now, [was] being where it stood.
    private nonisolated static func take(
        _ key: String, after was: TakenCopy, folder: String?, named: String?, isMessage: Bool, quiet: [String: Date],
        base: String, clock: @Sendable () -> Date
    ) -> TakenCopy {
        var made = TakenCopy()
        made.folder = folder ?? was.folder
        let files = FileManager.default
        if let folder = made.folder {
            let stands = place(of: folder)
            var said = named.map { NamedCopy(folder: folder, root: $0) } ?? was.named
            if said == nil, was.place == nil, let stands {
                // Kept with the work, which may be in another repository.
                said = SessionChangeDesk.kept(base: base, session: key).lazy
                    .compactMap { desk in desk.load(key).map { (desk.project, $0.named) } }
                    .first { $0.0 == stands.project || $0.1?.folder == folder }?.1
            }
            // Gone elsewhere, it is where it stands.
            if said?.folder == folder, let root = said?.root, files.fileExists(atPath: root) { made.named = said }
            made.stands = stands
            made.place = made.named.flatMap { place(of: $0.root) } ?? stands
        }
        // The first of it may be taken and not written yet.
        var isKept = isMessage || was.capture != nil
        if let before = was.place, before != made.place {
            made.before = before
            let desk = SessionChangeDesk(base: base, project: before.project)
            let has = desk.has(key)
            isKept = isKept || has
            if has, files.fileExists(atPath: before.root) {
                made.left = desk.capture(key, root: before.root).capture
            }
        }
        guard let place = made.place else { return made }
        let desk = SessionChangeDesk(base: base, project: place.project)
        // Till the owner says something there is nothing to keep.
        guard isKept || desk.has(key) else { return made }
        if let until = quiet[place.root], clock() < until {
            made.failed = "not taken: the copy is too large"
            return made
        }
        let taken = desk.capture(key, root: place.root)
        made.capture = taken.capture
        made.failed = taken.failed
        return made
    }

    /// The copy [folder] is in; nil outside git, and in the home folder's
    /// own repository.
    nonisolated static func place(of folder: String) -> TakenCopy.Place? {
        guard let root = ProjectGit.root(of: folder), let tracker = trackerProject(of: root) else { return nil }
        return TakenCopy.Place(tracker: tracker, project: ProjectGit.root(of: tracker) ?? tracker, root: root)
    }

    /// Writes down what [word] did to the work of session [key].
    private func write(
        _ taken: TakenCopy, of key: String, _ word: SessionTurns.Word, said: SaidPlace?, tasks: [Int]?,
        packet: SessionPacket?, process: ProcessIdentity?
    ) async {
        let number = await said?.value
        guard let work = sessionChanges.sessions[key], work.isAnothers != true else { return }
        let base = baseDirectory.path
        var word = word
        if let packet {
            // On the changes in a copy it has left since: nothing here parts.
            let desk = taken.place.map { SessionChangeDesk(base: base, project: $0.project) }
            if await Task.detached(operation: { desk?.load(key)?.id }).value != packet.record { word = .look }
        }
        if work.isAnothers == nil, case .message = word {
            let isAnothers = await isAnothers(work, process: process)
            // A cycle may have found it meanwhile.
            guard sessionChanges.sessions[key]?.isAnothers != true else { return }
            sessionChanges.sessions[key]?.isAnothers = isAnothers
            if isAnothers == true { return dropSessionChanges(key) }
        }
        if taken.capture == nil, let root = taken.place?.root, taken.failed != nil,
            sessionChanges.quiet[root].map({ $0 <= dependencies.clock() }) ?? true
        {
            sessionChanges.quiet[root] = dependencies.clock().addingTimeInterval(Self.changesQuiet)
        }

        // Whoever else is at work in the copy: both do what changes in it.
        let root = taken.place?.root
        for (other, sessions) in sessionChanges.copies where other != root && sessions.contains(key) {
            sessionChanges.copies[other]?.remove(key)
        }
        var isShared = false
        if let place = taken.place, word != .look || work.turns.isOpen {
            let others = (sessionChanges.copies[place.root] ?? []).subtracting([key])
            isShared = !others.isEmpty
            if word == .end {
                sessionChanges.copies[place.root]?.remove(key)
            } else {
                sessionChanges.copies[place.root, default: []].insert(key)
                for other in others {
                    let moment = SessionMoment(move: .shared, at: taken.at, root: place.root)
                    _ = inChangesTurn(of: place.tracker) {
                        try SessionChangeDesk(base: base, project: place.project).keep(moment, of: other)
                    }
                }
            }
            if !isShared { isShared = await hasUnheardAgents(in: place.root, besides: work.holder) }
        }

        let held: [Int]
        if let tasks { held = tasks } else if let place = taken.place {
            held = await heldTasks(work.holder, tracker: taken.home?.tracker ?? place.tracker)
        } else { held = [] }
        var moment = SessionMoment(
            move: .look, at: taken.at, began: taken.began, root: root ?? "", capture: taken.capture, failed: taken.failed,
            left: taken.left, tasks: held, isShared: isShared, named: taken.named, home: taken.home)
        if number?.isFirst == false {
            moment.isLate = await Task.detached { SessionChangeDesk.kept(base: base, session: key).isEmpty }.value
        }
        switch word {
        case let .message(words): moment.move = .message(said: words, of: number?.place, packet: packet?.number)
        case .begin: moment.move = .begin
        case .end: moment.move = .end
        case .sentBack: moment.move = .sentBack
        case .look: moment.move = .look
        }

        // Another repository has a record of its own: the work in the one
        // before ends, and goes on by the same words.
        var words: (said: String, of: Int?)?
        if let before = taken.before, before.project != taken.place?.project {
            var last = SessionMoment(
                move: .end, at: taken.at, root: before.root, capture: taken.left, failed: "gone", tasks: [])
            last.named = nil
            let end = last
            let kept = await inChangesTurn(of: before.tracker) { () -> SessionChangeRecord? in
                let desk = SessionChangeDesk(base: base, project: before.project)
                guard var record = desk.load(key), record.isOpen else { return nil }
                var end = end
                end.tasks = record.tasks
                end.home = record.home
                try desk.keep(end, of: key)
                record = desk.load(key) ?? record
                return record
            }.value
            if case let .success(record?) = kept, let said = record.said { words = (said, record.saidOf) }
        }
        guard let place = taken.place else { return }
        if let words, moment.move == .look || moment.move == .begin || moment.move == .sentBack {
            moment.move = .message(said: words.said, of: words.of, packet: nil)
            moment.isLate = false
        }
        let done = moment
        let result = await inChangesTurn(of: place.tracker) {
            try SessionChangeDesk(base: base, project: place.project).keep(done, of: key)
        }.value
        switch result {
        case let .success(record?): await noteSessionChanges(of: key, record)
        case .success: break
        case let .failure(error):
            TrackerDesk.log.error("Changes of a session are not kept: \(String(describing: error), privacy: .public)")
        }
    }

    /// Tells the window session [key] has a boundary more, or is in another
    /// copy.
    private func noteSessionChanges(of key: String, _ record: SessionChangeRecord) async {
        sessionChanges.marks[key] = max((sessionChanges.marks[key] ?? 0) + 1, record.boundaries.count)
        await publishSessionChanges()
    }

    /// Tells it there is something new of the comments on them.
    func touchSessionChanges(_ key: String) async {
        guard let mark = sessionChanges.marks[key] else { return }
        sessionChanges.marks[key] = mark + 1
        await publishSessionChanges()
    }

    private func publishSessionChanges() async {
        guard !trackerState.stopped, let current = shared.snapshot() else { return }
        await publish(current)
    }

    /// Whether another session runs this one, or it is a subagent's thread:
    /// a `codex exec` of an agent's turn does that agent's work. Nil while
    /// neither its row nor its process says so.
    private func isAnothers(_ work: SessionWork, process: ProcessIdentity?) async -> Bool? {
        if work.vendor == .codex, dependencies.codexThreads.records(of: [work.id])?[work.id]?.isTopLevel == false {
            return true
        }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let row = sessions.first { session in
            session.vendor == work.vendor && session.agentSessionID?.lowercased() == work.id
        }
        if let row { return row.parentSessionID != nil }
        // Its first words come before a cycle sees it.
        guard let process, let processes = try? await processScans.fresh() else { return nil }
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { $1 })
        guard let own = byPID[process.pid], own.identity == process else { return nil }
        let above = SessionTracker.sessionAbove(
            own, among: byPID,
            sessionsByPID: Dictionary(
                sessions.map { ($0.rootIdentity.pid, (id: $0.id, vendor: $0.vendor)) }, uniquingKeysWith: { $1 }),
            shape: shape)
        return above?.parentSessionID != nil
    }

    /// Whether an agent whose turns the helper does not hear of stands in the
    /// copy [root]: it may be at work there.
    private func hasUnheardAgents(in root: String, besides holder: LeaseHolder) async -> Bool {
        let unheard = Set(
            sessionRegistry.sessions().filter { $0.vendor == .agy || $0.lastHookEventAt == nil }.map {
                ($0.ownProcess ?? $0.rootIdentity).pid
            })
        guard !unheard.isEmpty else { return false }
        let places = await sessionPlaces()
        let folders = Set(places.filter { unheard.contains($0.pid) }.map(\.folder)).intersection(places.folders(besides: holder))
        guard !folders.isEmpty else { return false }
        return await Task.detached { folders.contains { ProjectGit.root(of: $0) == root } }.value
    }

    /// The tasks [holder] holds in the tracker of [project], opened for it
    /// if need be.
    private func heldTasks(_ holder: LeaseHolder, tracker project: String) async -> [Int] {
        var desk = trackerState.desks[project]
        if desk == nil, TrackerScan.exists(project: project) { desk = try? sessionTrackerDesk(project: project) }
        guard let desk else { return [] }
        return Self.heldTasks(holder, in: await desk.index())
    }
}

// MARK: The window's questions

/// Whose changes the window asks for.
enum ChangeSubject: Equatable, Sendable {
    case task(project: String, number: Int)
    /// A session by its name in the store; its record by the record's own
    /// name, the one of where it works now when none is said.
    case session(String, record: String?)
}

extension LiveHelperDaemon {
    /// The changes of session [key] its window shows: those in the project it
    /// works in, or the last it worked in.
    private func sessionDesk(_ key: String, record: String?) async -> (desk: SessionChangeDesk?, place: TakenCopy.Place?) {
        let place = await sessionChanges.sessions[key]?.taken?.value.place
        let base = baseDirectory.path
        return await Task.detached {
            let kept = SessionChangeDesk.kept(base: base, session: key)
            if let record { return (kept.first { $0.load(key)?.id == record }, place) }
            return (kept.first { $0.project == place?.project } ?? kept.first, place)
        }.value
    }

    /// `describe_task_changes` of a session: the stretches of its work, each
    /// with the words it begins at. As that of a task, with [kept] at once
    /// and as it was known last.
    func describeSessionChanges(
        _ key: String, renames: Bool, kept isKept: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let (desk, place) = await sessionDesk(key, record: nil)
        guard let desk else {
            if isKept { return HelperRouteResponse(type: "task_changes", payload: ["kept": .bool(false)]) }
            // Nothing was said since, or it stands where there is no git.
            return HelperRouteResponse(
                type: "task_changes",
                payload: [
                    "session": .string(key), "record": .null, "stretches": .array([]), "totals": .array([]),
                    "uncommitted": .null, "late": .bool(false),
                    "code": .bool(place != nil || sessionChanges.sessions[key]?.taken == nil),
                ])
        }
        if isKept {
            let summary = try await Task.detached { try desk.kept(key) }.value
            guard let summary else {
                return HelperRouteResponse(type: "task_changes", payload: ["kept": .bool(false)])
            }
            let tracker = await Task.detached { Self.trackerProject(of: desk.project) }.value ?? desk.project
            var payload = Self.sessionChangesPayload(
                summary, session: key, project: tracker, packets: packetCounts(key, at: desk))
            payload["kept"] = .bool(true)
            return HelperRouteResponse(type: "task_changes", payload: payload)
        }
        let at = Int(dependencies.clock().timeIntervalSince1970)
        let copies = sessionChanges.copies
        let tracker = await Task.detached { Self.trackerProject(of: desk.project) }.value ?? desk.project
        let (summary, renamed) = try await inChangesTurn(of: tracker) {
            () -> (SessionChangeSummary?, [TaskChangeDesk.Rename]?) in
            var live: SessionMoment?
            if let root = desk.load(key)?.snaps.last?.root, FileManager.default.fileExists(atPath: root) {
                let taken = desk.capture(key, root: root, seconds: 30)
                live = SessionMoment(
                    move: .look, at: at, root: root, capture: taken.capture, failed: taken.failed,
                    isShared: !(copies[root] ?? []).subtracting([key]).isEmpty)
            }
            let summary = try desk.summary(key, live: live)
            return (summary, renames ? try desk.renames(key) : nil)
        }.value.get()
        guard let summary else {
            return HelperRouteResponse(type: "task_changes", payload: ["kept": .bool(false)])
        }
        var payload = Self.sessionChangesPayload(
            summary, session: key, project: tracker, packets: packetCounts(key, at: desk))
        if let renamed { payload["renames"] = Self.renamesPayload(renamed) }
        return HelperRouteResponse(type: "task_changes", payload: payload)
    }

    /// How many comments each packet of the owner's on the changes at [desk]
    /// has.
    private func packetCounts(_ key: String, at desk: SessionChangeDesk) -> [Int: Int] {
        guard let place = SessionCommentPlace(key, desk), let comments = try? sessionChanges.comments.read(place)
        else { return [:] }
        return Dictionary(
            comments.packets.map { ($0.number, comments.said(in: $0.number).count) }, uniquingKeysWith: { $1 })
    }

    /// The most bytes of the owner's words one answer carries, and how long
    /// each may be when all of them whole are more.
    nonisolated static let saidBytes = 400 * 1024
    private nonisolated static let saidLengths = [600, 200, 60, 0]

    nonisolated static func sessionChangesPayload(
        _ summary: SessionChangeSummary, session: String, project: String, packets: [Int: Int] = [:]
    ) -> [String: JSONValue] {
        func count(_ count: ChangeCount) -> [String: JSONValue] {
            [
                "files": .number(Double(count.files)), "added": .number(Double(count.added)),
                "removed": .number(Double(count.removed)),
            ]
        }
        let words = summary.stretches.map { $0.from.said ?? "" }
        var longest = Int.max
        for length in saidLengths where words.reduce(0, { $0 + $1.prefix(longest).utf8.count }) > saidBytes {
            longest = length
        }
        let hasCopies = summary.totals.count > 1
        func stretch(_ one: SessionChangeSummary.Stretch, hasWords: Bool) -> JSONValue {
            var fields = count(one.count)
            fields["from"] = .number(Double(one.from.id))
            fields["to"] = one.to.map { .number(Double($0.id)) } ?? .null
            fields["kind"] = .string(one.from.kind.rawValue)
            fields["at"] = .number(Double(one.from.at))
            if let to = one.to {
                fields["to_kind"] = .string(to.kind.rawValue)
                fields["to_at"] = .number(Double(to.at))
            }
            if hasWords, let said = one.from.said {
                fields["said"] = .string(String(said.prefix(longest)))
                if said.count > longest { fields["said_cut"] = .bool(true) }
                if let of = one.from.saidOf { fields["said_of"] = .number(Double(of)) }
            }
            if hasWords, !one.from.tasks.isEmpty { fields["tasks"] = .array(one.from.tasks.map { .number(Double($0)) }) }
            if let packet = one.from.packet {
                fields["packet"] = .number(Double(packet))
                fields["comments"] = packets[packet].map { .number(Double($0)) }
            }
            if hasCopies { fields["folder"] = .string(one.root) }
            if one.from.isContinued { fields["continued"] = .bool(true) }
            if one.isShared { fields["shared"] = .bool(true) }
            if one.isJoined { fields["joined"] = .bool(true) }
            if one.isMissed { fields["missed"] = .bool(true) }
            if one.isCut { fields["cut"] = .bool(true) }
            if one.isLost { fields["lost"] = .bool(true) }
            return .object(fields)
        }
        return [
            "session": .string(session), "record": .string(summary.id),
            // Whose tasks the numbers are.
            "project": .string(summary.home?.tracker ?? project),
            "stretches": .array(summary.stretches.map { stretch($0, hasWords: true) }),
            "totals": .array(summary.totals.map { stretch($0, hasWords: false) }),
            "uncommitted": summary.uncommitted.map { .object(count($0)) } ?? .null,
            "late": .bool(summary.isLate), "missed": .bool(summary.isMissed), "code": .bool(true),
            "repository": .string(summary.repository), "objects": .string(summary.objects),
            "alternates": .string(summary.alternates),
            "copy": summary.root.isEmpty ? .null : .string(summary.root),
            // The owner may comment on the lines.
            "line_comments": .bool(true),
        ]
    }

    /// `task_changes_files` of a session.
    func sessionChangesFiles(
        _ key: String, record: String?, range: ChangeRange, offset: Int, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let (desk, _) = await sessionDesk(key, record: record)
        let files = try await Task.detached { try desk?.files(key, range) ?? [] }.value
        return Self.changedFilesResponse(files, offset: offset)
    }

    /// `keep_change_texts` of a session.
    func keepSessionTexts(
        _ key: String, record: String?, blobs: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let (desk, _) = await sessionDesk(key, record: record)
        var missing = blobs
        if let desk {
            let tracker = await Task.detached { Self.trackerProject(of: desk.project) }.value ?? desk.project
            missing = try await inChangesTurn(of: tracker) { try desk.keepTexts(key, blobs) }.value.get()
        }
        return HelperRouteResponse(
            type: "change_texts_kept", payload: ["missing": .array(missing.map(JSONValue.string))])
    }

    // MARK: How long it is kept

    /// The conversation of a session was cleared: its changes go with it.
    func forgetSessionChanges(vendor: AgentVendor, sessionID: String) {
        guard let key = ChangeOwner.session(vendor: vendor, id: sessionID)?.folder else { return }
        dropSessionChanges(key)
        sessionChanges.sessions[key] = nil
    }

    /// Takes away what is kept of session [key], once what is being written
    /// of it is.
    private func dropSessionChanges(_ key: String) {
        let written = sessionChanges.sessions[key]?.written
        let base = baseDirectory.path
        sessionChanges.leave(key)
        forgetPackets(key)
        Task {
            await written?.value
            sessionChanges.leave(key)
            await Task.detached { SessionChangeDesk.forget(base: base, session: key) }.value
            // One sent meanwhile.
            forgetPackets(key)
            await publishSessionChanges()
        }
    }

    /// Takes away the changes of the sessions whose conversations are
    /// forgotten and what nothing kept stands on. The first time, the
    /// sessions at work when the helper before went are taken up again.
    func sweepSessionChanges() async {
        let base = baseDirectory.path
        guard sessionConversations.isRead else { return }
        let found = await Task.detached { SessionChangeDesk.sessions(base: base) }.value
        var isNew = false
        for (key, desks) in found {
            let parts = key.split(separator: "-", maxSplits: 1).map(String.init)
            guard parts.count == 2, let vendor = AgentVendor(rawValue: parts[0]) else { continue }
            let work = sessionChanges.sessions[key]
            if sessionConversations.mark(vendor: vendor, ids: [parts[1]]) == nil {
                // Its first words are on their way to the book.
                if let work, work.pending > 0 || work.turns.isOpen { continue }
                sessionChanges.marks[key] = nil
                forgetPackets(key)
                await Task.detached { for desk in desks { desk.forget(key) } }.value
                continue
            }
            await takeUpPackets(key, at: desks)
            let records = await Task.detached { desks.compactMap { $0.load(key) } }.value
            if sessionChanges.marks[key] == nil, let count = records.map(\.boundaries.count).max() {
                sessionChanges.marks[key] = count
                isNew = true
            }
            if sessionChanges.sessions[key] == nil, let open = records.first(where: \.isOpen) {
                sessionChanges.sessions[key] = SessionWork(
                    vendor: vendor, id: parts[1], turns: SessionTurns(isOpen: true), since: dependencies.clock(),
                    isAnothers: false)
                if let root = open.turns.last?.root { sessionChanges.copies[root, default: []].insert(key) }
            }
            for desk in desks {
                let tracker = await Task.detached { Self.trackerProject(of: desk.project) }.value ?? desk.project
                _ = inChangesTurn(of: tracker) { try desk.sweepObjects(key) }
            }
        }
        if isNew { await publishSessionChanges() }
    }
}
