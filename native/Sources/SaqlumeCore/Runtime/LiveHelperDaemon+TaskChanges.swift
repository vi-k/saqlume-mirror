import Foundation

// The changes of the tracker's tasks (task 452): where a change of the
// tracker parts a task's work, the copy the work is in, and the window's two
// questions. The copy is taken before a session hears its answer; the rest
// waits its turn, one git at a time for a project. See
// `docs/records/2026-12-23-task-changes-design.md`.

/// What the daemon keeps of the changes of tasks.
struct TaskChangesState {
    /// The last work asked for each project: the next one waits for it.
    var work: [String: Task<Void, Never>] = [:]
    /// The copies sessions named, by project and task, till the record on
    /// the disk has them.
    var named: [String: [Int: String]] = [:]
    /// How many boundaries each project had since the helper began: the
    /// window asks again when it grows.
    var marks: [String: Int] = [:]
}

/// What a change of the tracker did to the work of one task.
struct ChangeStep: Equatable, Sendable {
    let number: Int
    let move: ChangeMoment.Move
    var stage: String?
    var round: Int?
    var returned = false
    var brief: Int?
    var packet: Int?
}

/// A live session and the folder it stands in.
struct SessionPlace: Sendable {
    /// Whose it is; none while its id is not known yet.
    let holder: LeaseHolder?
    let folder: String
    let pid: Int32
    /// The processes over its own.
    let above: Set<Int32>
}

extension [SessionPlace] {
    private func isOf(_ holder: LeaseHolder?, _ place: SessionPlace) -> Bool {
        guard let holder, let its = place.holder else { return false }
        return LiveHelperDaemon.same(holder, its)
    }

    /// Where the session [holder] stands.
    func folder(of holder: LeaseHolder?) -> String? { first { isOf(holder, $0) }?.folder }

    /// Where the sessions stand that are not [holder]'s: neither it nor one
    /// it runs, which does its work.
    func folders(besides holder: LeaseHolder?) -> [String] {
        let own = Set(filter { isOf(holder, $0) }.map(\.pid))
        return filter { !isOf(holder, $0) && own.isDisjoint(with: $0.above) }.map(\.folder)
    }
}

extension LiveHelperDaemon {
    /// The steps of the tasks between the lists [before] and [after] a
    /// [change]. [doc] is the file of the task a session's change was about,
    /// [packet] the number of the owner's comments the change sent.
    nonisolated static func changeSteps(
        before: TrackerIndex, after: TrackerIndex, change: TrackerChange, doc: TrackerDocument? = nil,
        packet: Int? = nil
    ) -> [ChangeStep] {
        func isTask(_ item: TrackerItem) -> Bool {
            !item.isEpic && !item.isRelease && !item.isRoutine && !item.duplicate
        }
        func isClosed(_ status: TrackerStatus?) -> Bool {
            status == .done || status == .dropped || status == .deferred
        }
        var steps: [ChangeStep] = []
        for was in before.items where isTask(was) {
            let now = after.item(was.number)
            let status = now?.status
            if now == nil || isClosed(status) {
                if !isClosed(was.status) { steps.append(.init(number: was.number, move: .boundary(.end))) }
            } else if status == was.status {
                continue
            } else if status == .working, was.status == .open || was.status == nil || isClosed(was.status) {
                steps.append(.init(number: was.number, move: .boundary(.start)))
            } else if status == .open, !isClosed(was.status) {
                steps.append(.init(number: was.number, move: .release))
            } else if status == .returned {
                // Named by the gate the owner stood at.
                steps.append(
                    .init(number: was.number, move: .boundary(.rework), stage: was.stage ?? now?.stage, returned: true))
            }
        }
        for now in after.items where isTask(now) && now.status == .working && before.item(now.number) == nil {
            steps.append(.init(number: now.number, move: .boundary(.start)))
        }

        switch change {
        case let .lineComments(number, _, _, _, _, _):
            guard let packet, let item = after.item(number), isTask(item) else { break }
            // Returned with them, the work is parted once.
            if let place = steps.firstIndex(where: { $0.number == number && $0.move == .boundary(.rework) }) {
                steps[place].packet = packet
            } else {
                steps.append(.init(number: number, move: .boundary(.rework), stage: item.stage, packet: packet))
            }
        case let .agentStatus(number, _, .working, _, _, _, _, _, _, _, _, _, _):
            // Taken by another session, or its copy named anew.
            if after.item(number).map(isTask) == true, !steps.contains(where: { $0.number == number }) {
                steps.append(.init(number: number, move: .boundary(.start)))
            }
        case let .agentStage(number, _, stage, _, _, _, rework, _, _, _):
            guard after.item(number).map(isTask) == true else { break }
            let isAsked = rework && before.item(number)?.status == .review && after.item(number)?.status == .working
            steps.append(
                isAsked
                    ? .init(number: number, move: .boundary(.rework), stage: stage) : .init(number: number, move: .copy))
        case let .startReview(number, _, _, _, _, _):
            guard let doc, let run = doc.reviewRun else { break }
            let isDesign = run.stage == TrackerDesk.designStage
            steps.append(
                .init(
                    number: number, move: .boundary(.review), stage: run.stage,
                    round: isDesign
                        ? TrackerDesk.resultsSinceEntry(doc, stage: run.stage).count + 1
                        : TrackerDesk.roundToHand(doc, stage: run.stage),
                    brief: run.brief))
        default: break
        }
        return steps
    }

    /// How the owner's comments on the changes of task [number] name the
    /// parts of the work they are on, by the boundary each begins at (task
    /// 382).
    func changeStarts(of number: Int, project: String) async -> [Int: String] {
        let base = baseDirectory.path
        return await Task.detached {
            let boundaries = Self.changeDesk(base: base, project: project).store(number).load()?.boundaries ?? []
            return Dictionary(boundaries.map { ($0.id, Self.changeStart($0)) }, uniquingKeysWith: { $1 })
        }.value
    }

    nonisolated static func changeStart(_ boundary: ChangeBoundary, zone: TimeZone = .current) -> String {
        let stage = boundary.stage.map { " of stage \($0)" } ?? ""
        let what =
            switch boundary.kind {
            case .start: "from the start of the work"
            case .review: "after review\(boundary.round.map { " \($0)" } ?? "")\(stage)"
            case .rework:
                (boundary.packet.map { "after comments of packet \($0)" } ?? "after the owner asked for changes")
                    + (boundary.stage.map { " at stage \($0)" } ?? "")
            case .end: "after the task was closed"
            }
        return what + ", " + TrackerDesk.stamp(Date(timeIntervalSince1970: TimeInterval(boundary.at)), zone: zone)
    }

    /// The desk of the changes of [project]'s tasks. Asks git for the main
    /// copy's own name: call it off the daemon's turn.
    /// [repositories] are those its tasks may be done in, its own alone
    /// where the question is not of a copy.
    nonisolated static func changeDesk(
        base: String, project: String, repositories: ProjectRepositories? = nil
    ) -> TaskChangeDesk {
        let repositories = repositories ?? ProjectRepositories(project: project)
        return TaskChangeDesk(base: base, project: repositories.own.folder, repositories: repositories)
    }

    /// The repositories of [project], by its workflow as it is now.
    func repositories(of project: String) -> ProjectRepositories {
        ProjectRepositories(project: project, choice: trackerWorkflow(project: project))
    }

    /// Where the live sessions stand.
    func sessionPlaces() async -> [SessionPlace] {
        guard let processes = try? await processScans.fresh() else { return [] }
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { $1 })
        return sessionRegistry.sessions().compactMap { session in
            let process = session.ownProcess ?? session.rootIdentity
            guard let found = byPID[process.pid], found.identity == process, let folder = found.cwd else { return nil }
            var above: Set<Int32> = []
            var next = found.parentPID
            while next > 1, above.insert(next).inserted, let parent = byPID[next] { next = parent.parentPID }
            return SessionPlace(
                holder: session.agentSessionID.map { .session(vendor: session.vendor, sessionID: $0.lowercased()) },
                folder: folder, pid: process.pid, above: above)
        }
    }

    /// Takes the copies of the tasks [steps] are of, before anybody hears of
    /// the change, and leaves the working out to its turn. [named] is the
    /// copy the session named, a root of the project's; [caller] the session
    /// and the folder it stands in. Gives the copy of each task.
    @discardableResult
    func keepChanges(
        _ steps: [ChangeStep], before: TrackerIndex, after: TrackerIndex, desk: TrackerDesk, named: String? = nil,
        caller: (holder: String, folder: String?)? = nil
    ) async -> [Int: String] {
        let steps = steps.filter { $0.move != .copy || named != nil }
        guard !steps.isEmpty else { return [:] }
        let project = after.project
        // Who else stands in the copy is known by a scan of the processes: the
        // session's answer does not wait for it, unless the folder of a task
        // the owner changed is to be known by it.
        let scanned = Task { await self.sessionPlaces() }
        let at = Int(dependencies.clock().timeIntervalSince1970)
        let base = baseDirectory.path
        let repositories = repositories(of: project)
        var copies: [Int: String] = [:]
        var last: Task<Void, Never>?
        for step in steps {
            let item = after.item(step.number) ?? before.item(step.number)
            let holder = after.item(step.number)?.session ?? before.item(step.number)?.session
            let key = holder.flatMap(Self.trackerHolder)
            let isCallers = caller != nil && holder.map(TrackerDesk.holderKey) == caller.map { TrackerDesk.holderKey($0.holder) }
            let stands =
                isCallers || named != nil || key == nil
                ? (isCallers ? caller?.folder : nil)
                : await scanned.value.folder(of: key)
            let others = Self.others(of: holder, besides: step.number, in: after)
            let view = await changedTask(step.number, desk: desk, index: after)
            if let named { trackerState.changes.named[project, default: [:]][step.number] = named }
            let said = trackerState.changes.named[project] ?? [:]
            let kept = said[step.number]
            let past = Self.past(of: view, item: item, index: after, root: desk.history, zone: desk.zone)

            let (moment, copy, old) = await Task.detached { () -> (ChangeMoment, TaskChangeDesk.Copy, OldTask?) in
                let changes = Self.changeDesk(base: base, project: project, repositories: repositories)
                let copy = changes.copy(
                    step.number, named: named, kept: kept, cwd: stands, isStart: step.move == .boundary(.start))
                let texts = view.map { TaskDocuments.texts(in: $0.folder, files: $0.files, entries: $0.entries) } ?? [:]
                let taken = changes.capture(step.number, root: copy.root, documents: texts)
                let old = changes.needsPast(step.number, copy: copy) ? past() : nil
                return (
                    ChangeMoment(
                        move: step.move, stage: step.stage, round: step.round, returned: step.returned,
                        brief: step.brief, packet: step.packet, at: at, root: copy.root, isNamed: copy.isNamed,
                        isShared: changes.isShared(copy.root, with: others, named: said),
                        capture: taken.capture, failed: taken.failed), copy, old
                )
            }.value
            copies[step.number] = copy.isGone ? nil : copy.root
            let turn = inChangesTurn(of: project) {
                let changes = Self.changeDesk(base: base, project: project, repositories: repositories)
                let others = await scanned.value.folders(besides: key)
                var moment = moment
                moment.isShared = moment.isShared || changes.isShared(copy.root, by: others)
                try changes.keep(moment, of: step.number, old: old)
            }
            let done = Task { [weak self] in
                do {
                    try await turn.value.get()
                } catch {
                    TrackerDesk.log.error(
                        "Changes of a task are not kept: \(String(describing: error), privacy: .public)")
                }
                await self?.noteChanges(of: project)
            }
            if step.move == .release || step.move == .boundary(.end) { last = done }
        }
        // A task ended or let go: its session may take the copy away the
        // moment it is answered, and the journal the work is told by with it.
        if let last { await Self.wait(for: last, upTo: Self.endPatience) }
        return copies
    }

    /// The tasks the session [holder] is at work on besides [number]: what
    /// it does in one copy is of them all.
    private nonisolated static func others(of holder: String?, besides number: Int, in index: TrackerIndex) -> [Int] {
        guard let key = holder.map(TrackerDesk.holderKey) else { return [] }
        return index.items.filter {
            !$0.isEpic && !$0.isRelease && $0.number != number && $0.status == .working
                && $0.session.map(TrackerDesk.holderKey) == key
        }.map(\.number)
    }

    /// How long the end of a task waits for its last stretch to be worked
    /// out.
    private static let endPatience: Duration = .seconds(5)

    private nonisolated static func wait(for work: Task<Void, Never>, upTo limit: Duration) async {
        let (ends, end) = AsyncStream.makeStream(of: Void.self)
        let clock = Task {
            try? await Task.sleep(for: limit)
            end.yield()
        }
        Task {
            await work.value
            end.yield()
        }
        for await _ in ends { break }
        clock.cancel()
    }

    /// Runs [work] after everything asked for [project] before it.
    func inChangesTurn<T: Sendable>(
        of project: String, _ work: @escaping @Sendable () async throws -> T
    ) -> Task<Result<T, Error>, Never> {
        let prior = trackerState.changes.work[project]
        let task = Task.detached { () -> Result<T, Error> in
            await prior?.value
            do { return .success(try await work()) } catch { return .failure(error) }
        }
        trackerState.changes.work[project] = Task { _ = await task.value }
        return task
    }

    /// Tells the window a task of [project] has a boundary more.
    private func noteChanges(of project: String) async {
        trackerState.changes.marks[project, default: 0] += 1
        guard !trackerState.stopped, let current = shared.snapshot() else { return }
        await publish(replacingTrackers(in: current))
    }

    /// Task [number] as its folder or its archive has it.
    private func changedTask(_ number: Int, desk: TrackerDesk, index: TrackerIndex) async -> TrackerTaskView? {
        if index.item(number) != nil { return try? await desk.task(number) }
        guard let row = index.archive?.row(number),
            let folder = try? await trackerSnapshots().folder(project: index.project, row: row)
        else { return nil }
        return try? TrackerTaskView.read(archived: row, folder: folder)
    }

    /// Reads what the tracker has of the past of a task, when asked: git has
    /// to look for its documents.
    private nonisolated static func past(
        of view: TrackerTaskView?, item: TrackerItem?, index: TrackerIndex, root: HistoryRoot, zone: TimeZone
    ) -> @Sendable () -> OldTask? {
        guard let view else { return { nil } }
        let row = index.item(view.item.number) == nil ? index.archive?.row(view.item.number) : nil
        let path = row?.path ?? SaqlumeFolder.inHistory(item?.folder ?? view.item.folder)
        let briefs = view.doc?.briefs ?? []
        return {
            OldTask.read(
                entries: view.entries, briefs: briefs, closed: row?.closed, path: path, root: root, zone: zone)
        }
    }

    // MARK: The copy a session names

    /// The copy a review of task [number] begun in [folder] names. A design
    /// is reviewed before the work has a copy, its documents in the
    /// tracker: the main copy there says nothing of where the work will be.
    func reviewedCopy(_ number: Int, folder: String, index: TrackerIndex) async -> String? {
        guard let root = try? await namedCopy(folder, project: index.project) else { return nil }
        guard index.item(number)?.stage == TrackerDesk.designStage else { return root }
        let project = index.project
        // Nor does any copy where there are several repositories: a task may
        // turn out to be of another.
        if repositories(of: project).hasOthers { return nil }
        let main = await Task.detached { ProjectGit.root(of: project) ?? project }.value
        return root == main ? nil : root
    }

    /// The root of the project's copy [folder] is in, as a session named it.
    func namedCopy(_ folder: String?, project: String) async throws -> String? {
        guard let folder else { return nil }
        let repositories = repositories(of: project)
        return try await Task.detached { try repositories.find(folder).root }.value
    }

    /// Refuses the copy [named] for task [number] when it is of another
    /// repository than the one its work is in already (task 469).
    func checkOneRepository(_ number: Int, named: String?, project: String) async throws {
        guard let named else { return }
        let base = baseDirectory.path
        let repositories = repositories(of: project)
        let kept = trackerState.changes.named[project]?[number]
        let next = await Task.detached { () -> String? in
            let changes = Self.changeDesk(base: base, project: project, repositories: repositories)
            let record = changes.store(number).load()
            guard let next = repositories.copy(of: named)?.repository.folder,
                let now = kept.flatMap({ repositories.copy(of: $0)?.repository.folder })
                    ?? record.flatMap({ $0.isNamed ? changes.repository($0).folder : nil }), now != next
            else { return nil }
            return next
        }.value
        guard let next else { return }
        let places = await sessionPlaces()
        let holder = await trackerState.desks[project]?.index().item(number)?.session.flatMap(Self.trackerHolder)
        let others = places.folders(besides: holder)
        // In its turn: what the task did a moment ago is in its record then.
        let done = try await inChangesTurn(of: project) {
            try Self.changeDesk(base: base, project: project, repositories: repositories)
                .workDone(number, others: others)
        }.value.get()
        if let done { throw TrackerRefusal.otherRepository(number, done, next) }
    }

    /// Whether [folder] is in the copy named for task [number].
    func isNamedCopy(_ folder: String, of number: Int, project: String) async -> Bool {
        let kept = trackerState.changes.named[project]?[number]
        let base = baseDirectory.path
        return await Task.detached {
            let record = Self.changeDesk(base: base, project: project).store(number).load()
            guard let named = kept ?? record.flatMap({ $0.isNamed ? $0.root : nil }) else { return false }
            return ProjectGit.root(of: folder) == named
        }.value
    }

    /// Where the main branch stands in the repository task [number] is done
    /// in, by the copy [named] now or before.
    func mainTip(_ number: Int, named: String?, project: String) async -> TrackerMainTip {
        let repositories = repositories(of: project)
        let kept = named ?? trackerState.changes.named[project]?[number]
        let base = baseDirectory.path
        return await Task.detached { () -> TrackerMainTip in
            let changes = Self.changeDesk(base: base, project: project, repositories: repositories)
            let home = kept.flatMap { repositories.copy(of: $0)?.repository }
                ?? changes.store(number).load().map(changes.repository)
            guard let home, !home.isOwn else { return .own }
            return .of(repositories.trunk(of: home)?.tip)
        }.value
    }

    /// What `take_task` says to a session that stands in another copy of the
    /// task's repository than the task's: one it took after another session,
    /// whose own work the owner would not be shown (task 469). In a copy of
    /// another repository it stands only to have the tracker. Nil where the
    /// copy follows the session by itself.
    func copyNote(_ number: Int, copy: String?, folder: String?, project: String) async -> String? {
        let repositories = repositories(of: project)
        guard repositories.hasOthers, let copy, let folder else { return nil }
        let (stands, home) = await Task.detached {
            (repositories.copy(of: folder), repositories.copy(of: copy)?.repository)
        }.value
        guard let stands, stands.root != copy, stands.root != stands.repository.folder, stands.repository == home
        else { return nil }
        return "The copy of task #\(number) is \(copy), as it was named before; you stand in \(stands.root). If you do "
            + "its work there, name it with folder now: Saqlume shows the owner the changes of the copy named."
    }

    /// Refuses a step into the work of task [number] while nothing but the
    /// folder of its session says where the work is, and that is the main
    /// copy of a project that has others: a session whose own folder does
    /// not follow its worktree would have the main copy's changes shown as
    /// the task's.
    func checkCopyIsKnown(_ number: Int, place: AgentTrackerPlace) async throws {
        let project = place.index.project
        let kept = trackerState.changes.named[project]?[number]
        let base = baseDirectory.path
        let folder = place.folder
        let repositories = repositories(of: project)
        let refused = await Task.detached { () -> TrackerRefusal? in
            let changes = Self.changeDesk(base: base, project: project, repositories: repositories)
            let copy = changes.copy(number, named: nil, kept: kept, cwd: folder, isStart: false)
            guard copy.isGuess else { return nil }
            if copy.isGone { return .copyUnnamed(number, project, gone: copy.root) }
            if repositories.hasOthers {
                return .copyUnnamed(number, project, among: repositories.all.map(\.folder))
            }
            return changes.hasOtherCopies ? .copyUnnamed(number, project) : nil
        }.value
        if let refused { throw refused }
    }

    /// Whether a step onto stage [key], or a handing over with no stages,
    /// begins or goes on the work itself.
    nonisolated static func isWork(_ item: TrackerItem?, stage key: String?, in workflow: TrackerWorkflowChoice) -> Bool {
        guard let item, !item.isEpic, !item.isRelease else { return false }
        guard let key, let cycle = TrackerDesk.cycle(of: item, in: workflow), !cycle.stages.isEmpty else {
            return key == nil && (TrackerDesk.cycle(of: item, in: workflow)?.stages.isEmpty ?? true)
        }
        guard let build = cycle.order.firstIndex(of: TrackerDesk.buildStage) else { return true }
        return cycle.order.firstIndex(of: key).map { $0 >= build } ?? false
    }

    // MARK: The window's questions

    /// `describe_task_changes`: the stretches of a task's work with how much
    /// each changed; with [renames], the files that changed their names too.
    /// With [kept] it is what was known when they were last worked out, or
    /// `kept` false: given at once, past the turn of the project, for the
    /// window to show while the same asked without it is worked out.
    func describeTaskChanges(
        project: String, number: Int, renames: Bool, kept isKept: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let index = await desk.listing().index
        guard index.exists else { throw TrackerRefusal.noTracker }
        guard index.item(number) != nil || index.archive?.row(number) != nil else {
            throw TrackerRefusal.noSuchItem(number)
        }
        if isKept {
            let base = baseDirectory.path
            let home = index.project
            let repositories = repositories(of: home)
            let summary = try await Task.detached {
                try Self.changeDesk(base: base, project: home, repositories: repositories).kept(number)
            }.value
            guard let summary else {
                return HelperRouteResponse(type: "task_changes", payload: ["kept": .bool(false)])
            }
            var payload = Self.changesPayload(summary, project: home, number: number)
            payload["line_comments"] = .bool(true)
            payload["kept"] = .bool(true)
            return HelperRouteResponse(type: "task_changes", payload: payload)
        }
        let view = await changedTask(number, desk: desk, index: index)
        let item = index.item(number)
        let past = Self.past(of: view, item: item, index: index, root: desk.history, zone: desk.zone)
        let repositories = repositories(of: index.project)
        let isAtWork = item.map { [.working, .review, .returned, .waiting].contains($0.status) } ?? false
        let holder = item?.session.flatMap(Self.trackerHolder)
        let places = isAtWork ? await sessionPlaces() : []
        let stands = places.folder(of: holder)
        let others = places.folders(besides: holder)
        let besides = isAtWork ? Self.others(of: item?.session, besides: number, in: index) : []
        let said = trackerState.changes.named[index.project] ?? [:]
        let kept = said[number]
        let at = Int(dependencies.clock().timeIntervalSince1970)
        let base = baseDirectory.path
        let home = index.project
        let (summary, renamed) = try await inChangesTurn(of: home) {
            () -> (TaskChangeSummary, [TaskChangeDesk.Rename]?) in
            let changes = Self.changeDesk(base: base, project: home, repositories: repositories)
            let copy = changes.copy(number, named: nil, kept: kept, cwd: stands, isStart: false)
            let isNew = isAtWork ? changes.needsPast(number, copy: copy) : changes.store(number).load() == nil
            let old = isNew ? past() : nil
            var live: ChangeMoment?
            if isAtWork {
                let texts = view.map { TaskDocuments.texts(in: $0.folder, files: $0.files, entries: $0.entries) } ?? [:]
                let taken = changes.capture(number, root: copy.root, documents: texts, seconds: 30)
                live = ChangeMoment(
                    move: .copy, at: at, root: copy.root, isNamed: copy.isNamed,
                    isShared: changes.isShared(copy.root, with: besides, named: said)
                        || changes.isShared(copy.root, by: others), capture: taken.capture, failed: taken.failed)
            }
            let summary = try changes.summary(number, live: live, old: old)
            return (summary, renames ? try changes.renames(number) : nil)
        }.value.get()
        var payload = Self.changesPayload(summary, project: home, number: number)
        // The owner may comment on the lines (task 382).
        payload["line_comments"] = .bool(true)
        // Nobody is to name the copy any more.
        if summary.isUnnamed, item.map({ [.done, .dropped].contains($0.status) }) ?? true {
            payload["closed"] = .bool(true)
        }
        if let renamed { payload["renames"] = Self.renamesPayload(renamed) }
        return HelperRouteResponse(type: "task_changes", payload: payload)
    }

    nonisolated static func renamesPayload(_ renamed: [TaskChangeDesk.Rename]) -> JSONValue {
        .array(renamed.prefix(mostRenames).map { one in
            .object([
                "from": .number(Double(one.from)), "to": one.to.map { .number(Double($0)) } ?? .null,
                "was": .string(one.was), "now": .string(one.now),
            ])
        })
    }

    /// The most renames an answer names: past them a folder of a thousand
    /// files moved, and the comments in it are found by where they were put.
    nonisolated static let mostRenames = 2_000

    /// `keep_change_texts`: the texts the owner's comments stand on, kept
    /// with the task's changes (task 382). Answers those there are not.
    func keepChangeTexts(
        project: String, number: Int, blobs: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let home = await (try await trackerDesk(for: project)).index().project
        let base = baseDirectory.path
        let missing = try await inChangesTurn(of: home) {
            try Self.changeDesk(base: base, project: home).keepTexts(number, blobs)
        }.value.get()
        return HelperRouteResponse(
            type: "change_texts_kept", payload: ["missing": .array(missing.map(JSONValue.string))])
    }

    nonisolated static func changesPayload(_ summary: TaskChangeSummary, project: String, number: Int)
        -> [String: JSONValue]
    {
        func count(_ count: ChangeCount) -> [String: JSONValue] {
            [
                "files": .number(Double(count.files)), "added": .number(Double(count.added)),
                "removed": .number(Double(count.removed)),
            ]
        }
        func stretch(_ one: TaskChangeSummary.Stretch) -> JSONValue {
            var fields = count(one.count)
            fields["from"] = .number(Double(one.from.id))
            fields["to"] = one.to.map { .number(Double($0.id)) } ?? .null
            fields["kind"] = .string(one.from.kind.rawValue)
            fields["at"] = .number(Double(one.from.at))
            if let to = one.to {
                fields["to_kind"] = .string(to.kind.rawValue)
                if let stage = to.stage { fields["to_stage"] = .string(stage) }
                if let round = to.round { fields["to_round"] = .number(Double(round)) }
                if let packet = to.packet { fields["to_packet"] = .number(Double(packet)) }
                fields["to_at"] = .number(Double(to.at))
            }
            if let stage = one.from.stage { fields["stage"] = .string(stage) }
            if let round = one.from.round { fields["round"] = .number(Double(round)) }
            if one.from.returned { fields["returned"] = .bool(true) }
            if let packet = one.from.packet { fields["packet"] = .number(Double(packet)) }
            if one.isShared { fields["shared"] = .bool(true) }
            if one.isBare { fields["bare"] = .bool(true) }
            if one.isJoined { fields["joined"] = .bool(true) }
            if one.isCut { fields["cut"] = .bool(true) }
            return .object(fields)
        }
        var uncommitted = summary.uncommitted.map(count)
        if summary.isUncommittedShared { uncommitted?["shared"] = .bool(true) }
        var payload: [String: JSONValue] = [
            "project": .string(project), "number": .number(Double(number)),
            "stretches": .array(summary.stretches.map(stretch)),
            "total": summary.total.map(stretch) ?? .null,
            "uncommitted": uncommitted.map(JSONValue.object) ?? .null,
            "old": .bool(summary.isOld), "reviews_only": .bool(summary.hasReviewsOnly),
            "lost": .bool(summary.isLost), "code": .bool(summary.hasCode),
            "repository": .string(summary.repository), "objects": .string(summary.objects),
            "alternates": .string(summary.alternates),
            "copy": summary.root.map(JSONValue.string) ?? .null,
        ]
        if summary.isUnnamed { payload["unnamed"] = .bool(true) }
        return payload
    }

    /// The most files one answer names, and the most bytes of their paths:
    /// a line between the helper and the window has its limit.
    nonisolated static let changedFilesPage = 500
    nonisolated static let changedFilesBytes = 400 * 1024

    /// `task_changes_files`: the files of a stretch from the place [offset],
    /// with `next` when there are more. Out of the project's turn: it reads
    /// the record, which is written whole, and waiting for another task to
    /// be worked out would keep the window empty.
    func taskChangesFiles(
        project: String, number: Int, range: ChangeRange, offset: Int, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let home = await desk.index().project
        let base = baseDirectory.path
        let files = try await Task.detached {
            try Self.changeDesk(base: base, project: home).files(number, range)
        }.value
        return Self.changedFilesResponse(files, offset: offset)
    }

    /// A page of [files] from the place [offset].
    nonisolated static func changedFilesResponse(_ files: [ChangedFile], offset: Int) -> HelperRouteResponse {
        var rows: [JSONValue] = []
        var bytes = 0
        var place = min(offset, files.count)
        while place < files.count, rows.count < changedFilesPage, bytes < changedFilesBytes {
            let file = files[place]
            bytes += file.path.utf8.count + (file.oldPath?.utf8.count ?? 0)
            rows.append(changedFile(file))
            place += 1
        }
        return HelperRouteResponse(type: "task_changes_files", payload: [
            "files": .array(rows), "next": place < files.count ? .number(Double(place)) : .null,
        ])
    }

    private nonisolated static func changedFile(_ file: ChangedFile) -> JSONValue {
        var fields: [String: JSONValue] = [
            "path": .string(file.path), "status": .string(file.status.rawValue),
            "added": .number(Double(file.added)), "removed": .number(Double(file.removed)),
        ]
        if let old = file.oldPath { fields["old_path"] = .string(old) }
        if let old = file.old { fields["old"] = .string(old) }
        if let new = file.new { fields["new"] = .string(new) }
        if file.isDocument { fields["document"] = .bool(true) }
        if file.isMixed { fields["mixed"] = .bool(true) }
        if file.isBinary { fields["binary"] = .bool(true) }
        if file.isLarge { fields["large"] = .bool(true) }
        return .object(fields)
    }

    /// Takes away what is kept of the tasks that are neither in the list nor
    /// in the archive any more. A tracker that does not read takes nothing.
    func sweepChanges(project: String) async {
        guard let desk = trackerState.desks[project] else { return }
        let index = await desk.index()
        guard let archive = index.archive, !index.items.isEmpty || !archive.rows.isEmpty else { return }
        let numbers = Set(index.items.map(\.number) + archive.rows.map(\.number))
        let base = baseDirectory.path
        guard FileManager.default.fileExists(atPath: base + "/changes") else { return }
        _ = inChangesTurn(of: project) {
            let folder = TaskChangeStore.folder(base: base, project: Self.changeDesk(base: base, project: project).project)
            Self.sweepBriefCopies(in: folder) { numbers.contains($0) }
        }
    }
}
