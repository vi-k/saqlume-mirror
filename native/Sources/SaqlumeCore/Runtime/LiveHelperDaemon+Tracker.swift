#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// The window's tracker routes: a desk and a watch per project, made on the
// first question about it and kept until the helper stops; the revisions they
// reach travel in the snapshot. See
// `docs/records/2026-11-19-task-tracker-design.md`.

/// The project trackers the helper reads, by the main checkout's path.
struct TrackerState {
    var desks: [String: TrackerDesk] = [:]
    /// The periodic tasks of every project (task 84), made once one is
    /// known.
    var routine: RoutineDesk?
    /// The prints of the routines' commands, made once: the desk of
    /// routines and the move apart of every tracker share them (task 426).
    var routinePrints: RoutinePrints?
    /// The routines each tracker's desk moved apart, number to key, as the
    /// snapshot carries them (task 426).
    var movedRoutines: [String: [Int: RoutineKey]] = [:]
    /// The reviews the app runs (task 390), made on first use.
    var review: ReviewDesk?
    /// The sessions that wait for a review of theirs, as the desk last named
    /// them, for the snapshot.
    var reviewHolders: Set<String> = []
    /// Those the result of theirs does not reach, the same way.
    var reviewUnheard: Set<String> = []
    /// The words about a review on their way to its session, by run and phase
    /// (`tellReview`).
    var reviewWords: [String: ReviewWords] = [:]
    /// The changes of the tasks at work (task 452).
    var changes = TaskChangesState()
    /// The tasks whose session was asked to offer the name a filled field
    /// gave (`fillOffer`, task 496), by project, number and holder: once is
    /// enough. Gone with the helper.
    var namesOffered: Set<String> = []
    /// What the snapshot says of the periodic tasks, as the desk last
    /// summed them up.
    var routineSummary: [RoutineSummary] = []
    /// The terminal's `PATH` for the periodic commands, asked once.
    let terminalPath = TerminalPath()
    /// Every project the helper has had a desk for, this run's and those
    /// the database names from runs before (`024_tracker_projects.sql`):
    /// `/clear` hands the old id on in each, one whose desk this run has
    /// not opened yet too (the second review of task 182, finding 2).
    var projects: Set<String> = []
    /// The hand-overs of `/clear` owed to a known project with no desk that
    /// was not there, a disk away, a cycle's moves at a time in their
    /// order, by project: its desk, once made, writes them before anything
    /// reads or changes the tracker (`TrackerDesk.owe(handOvers:)`; the
    /// third review of task 182, finding 2), each with its process and
    /// `bare` (task 179). For this run: a restart forgets them.
    var owedHandOvers: [String: [[TrackerRekey]]] = [:]
    /// When the stages' clocks last ticked (task 72), on the monotonic clock.
    var stageClock: TimeInterval?
    var watches: [String: TrackerWatch] = [:]
    /// One per desk: hears the desk's changes and publishes its revision.
    var feeds: [String: Task<Void, Never>] = [:]
    /// What the snapshot says of each desk.
    var revisions: [String: Int] = [:]
    /// Clears the links of old folder names, once an hour.
    var sweep: Task<Void, Never>?
    /// The archived items unpacked for reading, made on first use.
    var snapshots: TrackerSnapshots?
    /// The archived tasks' and epics' files the stage figures read, parsed,
    /// by project and `<commit>:<path>` of their archive row: a snapshot
    /// never changes, so each is read once a run (task 102). Each is kept
    /// as its file is: a task's way and its epic's words are put together
    /// on the asking, so a snapshot read for one asking never brings
    /// another's words (codex review of task 165, round 3, finding 1). Kept
    /// as `TrackerArchivedFile`: what the figures read of it alone.
    var archivedFeeds: [String: TrackerArchivedFile] = [:]
    /// The readings of archived files under way, by project and the same
    /// key: a second asking of the project waits on the reading the first
    /// began (task 165). Another project reads its own: a clone may lack a
    /// snapshot this one has (codex review of task 165, finding 3).
    var archivedReading: [String: Task<TrackerArchivedReading, Never>] = [:]
    /// The archived files the history does not have, by project and the
    /// same key: their commit's tree, read whole, has no such file. A
    /// commit's tree never changes, so they are not read again (task 165;
    /// codex review of task 165, round 3, findings 3, 4, 6 and 7).
    var archivedLost: Set<String> = []
    /// How the stage figures read an archived file, `TrackerHistory.shown`
    /// when nil; a test counts the readings with it.
    var archivedShow: (@Sendable (_ root: HistoryRoot, _ revision: String, _ path: HistoryPath) -> TrackerHistory.Shown)?
    /// Called each time the analytics sort an epic's words out by task
    /// (`epicWords`), archived or live; a test counts the sortings with it
    /// (task 298).
    var epicSorted: (@Sendable () -> Void)?
    /// Set when the helper stops: no desk is made after it.
    var stopped = false
    /// The projects whose archive rows without a cycle are being filled
    /// (`fillArchive`, task 82), and those whose fill failed this run, which
    /// is not tried again until the helper's next.
    var filling: Set<String> = []
    /// The project of a session the owner's words came to, by
    /// `"<vendor> <id>"`, empty for one with no tracker: the owner's words
    /// go into the epic it leads (`putOwnersWordsIntoTheFeeds`).
    var sessionProjects: [String: String] = [:]
    /// The owner's last prompts to each session the helper heard, by
    /// `"<vendor> <id>"`, the newest last, at most `ownersPromptsKept` each
    /// (`putOwnersWordsIntoTheFeeds`): the words a session with no task
    /// quotes to add a deferred one (task 167), with when the helper heard
    /// each: a deferred task goes back into the plan only on words said
    /// since it was deferred (task 187). In memory alone: a restart of the
    /// helper forgets them.
    var ownersPrompts: [String: [TrackerHeardWords]] = [:]
    /// The one source of the workflows every path asks, the window's, a
    /// session's write and a reading alike, made on first use
    /// (`trackerWorkflow`): its cache of parsed files is shared.
    var workflowSource: TrackerWorkflowSource?
    /// The events of the owner's changes the window was given to print, by
    /// project and id, until it says it printed them (`tracker_events_seen`)
    /// or did not (`tracker_events_missed`), or the helper's patience is
    /// over and it tells them itself. The notes of the owner's words the
    /// window types are held here too, as events of item 0 (tasks 178 and
    /// 180, `holdTrackerWord`).
    var unseenEvents: [String: [String: TrackerStageEvent]] = [:]
    /// Of `unseenEvents`, by project and id, the end of the patience the
    /// window asked for afresh (`tracker_events_wait`, task 411): it keeps
    /// them for a console that asks the owner something where its prompt
    /// was. Their patience over before then, they wait till it.
    var waitedEvents: [String: [String: ContinuousClock.Instant]] = [:]
    /// Of `unseenEvents`, by project, the ids of the notes of another
    /// session's entry (`holdSessionWord`, task 252): born of no change of
    /// the window's, they reach it in the list it reads after the entry
    /// (`words`), read again as `wordMarks` moves.
    var sessionWords: [String: [String]] = [:]
    /// By project, the serial of the last word put into `sessionWords`, as
    /// the snapshot carries it (`SnapshotTracker.words`, task 530).
    var wordMarks: [String: Int] = [:]
    /// The last id given to a held word (`0-<serial>`), from the clock in
    /// milliseconds at the first: a window's late word on an id of an
    /// earlier run of the helper names none of this one.
    var wordSerial = 0
    /// The owner's workflow file and the language of the standard as the
    /// lists the window read last carried them; nil before the first look
    /// (`noticeTrackerWorkflowChange`).
    var workflowStamp: TrackerWorkflowStamp?
    /// How many times `workflowStamp` changed since the helper started: the
    /// snapshot's `trackerWorkflowMark`.
    var workflowMark = 0
    /// The projects with a tracker, as words name their tasks (task 527).
    let directory = TrackerDirectory()
    /// The look at the directory under way (`noticeTrackerDirectoryChange`).
    var directoryLook: Task<Void, Never>?
    /// The file each watched tracker's `.saqlume/tracker/workflow.md` leads to and
    /// its folder of types, by project, as the last look saw them
    /// (`noticeProjectWorkflowChanges`); a desk absent before its first look.
    var projectWorkflowStamps: [String: TrackerProjectWorkflowStamp] = [:]
    /// Where a test steps in just before the desk applies the owner's
    /// change, as a session's call the daemon takes meanwhile would.
    /// Production leaves it nil.
    var beforeOwnersChange: (@Sendable () async -> Void)?
    /// Where a test steps in between a session's reading of the desk and
    /// its change, as a change of the owner's the daemon takes meanwhile
    /// would. Production leaves it nil.
    var beforeAgentWrite: (@Sendable () async -> Void)?
    /// The offers whose decision the owner's change is making now, its
    /// task in another project and its note: a second decision of one is
    /// refused (codex review of task 167, P3-2).
    var decidingOffers: Set<TrackerOfferKey> = []
    /// Where a test steps in between the task another project got of an
    /// offer and the decision that names it. Production leaves it nil.
    var afterOfferedTask: (@Sendable () async -> Void)?
    /// The holders woken by the bridge of the session awake, which took
    /// their waking notes and left its receipts (`noteBridgeReceipts`), by
    /// `trackerSessionKey`: the items those notes bid it read. Until the
    /// holder itself reads one of them through describe_tracker, or one
    /// closes or is gone, it is owed nothing however many notes come: they
    /// wait in its box for its bridge or the next waking (task 277, «один раз
    /// до чтения»). A receipt not counted yet outlives a restart of the
    /// helper; what it was counted into does not, and the holder may be
    /// woken once more.
    var wokenByBridge: [String: [TrackerWoken]] = [:]
    /// The same for the window's borrowing of the notes to type them into
    /// the console of the session it woke (`tracker_notes_take`): apart from
    /// the bridge's, for a note given back or kept past its loan takes this
    /// waking away and leaves the bridge's (the second review of task 277,
    /// finding 3; `Events.Return`).
    var wokenByLoan: [String: [TrackerWoken]] = [:]
    /// The notes lent by the borrowing behind `wokenByLoan`: given back,
    /// they were never typed, and that waking did not happen.
    var wokenLends: [String: Set<String>] = [:]
    /// Each holder woken, by both: what it is waited on to read.
    var woken: [String: [TrackerWoken]] {
        var all = wokenByBridge
        for (key, items) in wokenByLoan {
            let there = all[key] ?? []
            all[key] = there + items.filter { !there.contains($0) }
        }
        return all
    }
    /// The receipts of the bridge whose holder nothing named yet, by name,
    /// with when the cycle first found them so: one left past
    /// `trackerReceiptPatience` goes.
    var strayReceipts: [String: Date] = [:]
    /// Where a test steps in while the cycle weighs the bridge's receipts,
    /// before it counts them (`noteBridgeReceipts`), as a holder's reading
    /// the daemon takes meanwhile would. Production leaves it nil.
    var amidBridgeReceipts: (@Sendable () async -> Void)?
    /// Where a test steps in just after the cycle told the registry its
    /// sessions, before the snapshot is published, as a session's call the
    /// daemon takes meanwhile would. Production leaves it nil.
    var afterRegistryReplace: (@Sendable () async -> Void)?
    /// This helper's name on the notes it lends (`LeaseNoticeBox.lend`): a
    /// note lent by another, a helper before this one, goes back into the
    /// box at the first look.
    let lender = UUID().uuidString.replacingOccurrences(of: "-", with: "")
}

/// An item a holder was woken about, in its project (task 277).
struct TrackerWoken: Equatable, Sendable {
    let project: String
    let number: Int
}

/// A session as its box knows it: a vendor and an id.
struct TrackerHolderID: Equatable, Sendable {
    var vendor: AgentVendor
    var sessionID: String
}

/// An offer of an item of a tracker: what a decision of it locks.
struct TrackerOfferKey: Hashable, Sendable {
    let project: String
    let number: Int
    let offer: Int
}

/// What of the workflow that applies lies outside every project's folder,
/// where no watch of a tracker hears it change: the owner's own file (its
/// size, modification time and inode; nil when there is none), the owner's
/// folder of types beside it, each file and icon of it so (task 424,
/// `TrackerScan.folderFingerprint`), and the language the standard is read
/// in.
struct TrackerWorkflowStamp: Equatable, Sendable {
    let userFile: [Int64]?
    let userTypes: [String: [Int64]]?
    let language: AppLanguage.Resolved
}

/// What of a project's workflow its tracker's watch may not hear: the file
/// `.saqlume/tracker/workflow.md` leads to, and its folder of types (task 424).
struct TrackerProjectWorkflowStamp: Equatable, Sendable {
    let workflowFile: [Int64]?
    let typesFiles: [String: [Int64]]?
}

/// Why a tracker route was refused before any desk saw it.
enum TrackerRouteRefusal: Error, Equatable, HelperRouteFailure, DiagnosticallyNameable {
    /// A change, or a reading that makes a desk, from anyone but the owner's
    /// window.
    case ownerOnly
    /// The path is the home folder, the root of the disk, or no folder: a
    /// tracker there would watch everything under it ([trackerProject]).
    /// Named as a payload the route cannot read, which is what it is to the
    /// window.
    case notAProject

    var routeFailureCode: String {
        switch self {
        case .ownerOnly: "owner_only"
        case .notAProject: "invalid_request"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .ownerOnly:
            "Only the owner's window may change the tracker or open it this way; "
                + "a session reads it with describe_tracker."
        case .notAProject:
            "A tracker is kept in a project's folder, not in the home folder or at the root of the disk."
        }
    }

    var diagnosticReason: String {
        switch self {
        case .ownerOnly: "owner_only"
        case .notAProject: "not_a_project"
        }
    }
}

extension LiveHelperDaemon {
    static let trackerSweepInterval: Duration = .seconds(60 * 60)

    /// The window's list. Owner-only, as `tracker_task` is: each makes a desk
    /// with a watch on the project, which no one else is to start.
    func trackerList(project: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        // The owner's file and the language as this list carries them: a
        // change of either from now on is a new revision.
        await noticeTrackerWorkflowChange()
        let (index, revision) = await desk.listing()
        let workflow = trackerWorkflow(project: index.project)
        // The old rows of the archive, after this answer, without it waiting:
        // the window hears the new version as after any change.
        let project = index.project
        if index.archive?.rows.contains(where: { $0.cycle == nil }) == true,
            trackerState.filling.insert(project).inserted
        {
            Task { [weak self] in
                do {
                    _ = try await desk.apply(.fillArchive(workflow: workflow))
                    await self?.doneFilling(project)
                } catch {
                    TrackerDesk.log.error(
                        "The archive index was not filled: \(String(describing: error), privacy: .public)")
                }
            }
        }
        let answer = Self.trackerAnswer(
            index, revision: revision, workflow: workflow, language: trackerLanguage()())
        let words = heldSessionWords(project: project)
        guard !words.isEmpty else { return answer }
        var payload = answer.payload
        payload["words"] = .array(words)
        return HelperRouteResponse(type: answer.type, payload: payload)
    }

    /// The fill of [project]'s archive is over: a row archived later
    /// without a cycle (a folder closed by hand) is filled at a later list.
    private func doneFilling(_ project: String) {
        trackerState.filling.remove(project)
    }

    /// The window's answer about one item: its feed, and its stages as the
    /// workflow that applies says them, without the texts a session reads,
    /// with the latest reason of each stage it skips (`skip_reasons`).
    func trackerTask(
        project: String, number: Int, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let workflow = trackerWorkflow(project: await desk.index().project)
        let (view, near) = try await desk.windowTask(number, workflow: workflow)
        let index = await desk.index()
        var payload = try Self.taskAnswer(view, mode: Self.workingMode(of: view.item, in: index)).payload
        Self.addLineComments(of: view, to: &payload)
        payload.merge(Self.windowStageFields(of: view, by: workflow, zone: desk.zone)) { $1 }
        // The stays on its stages for the card of a stage (task 322).
        let root = desk.history
        let zone = desk.zone
        let names = trackerMentions(in: index.project)()
        payload.merge(
            await Task.detached {
                Self.visitFields(of: view, index: index, root: root, workflow: workflow, zone: zone, by: names)
            }.value) { $1 }
        // The log of the review the app runs of the task (task 390).
        if let run = view.item.reviewRun,
            let path = reviewLogPath(project: index.project, number: number, run: run)
        {
            payload["review_log_path"] = .string(path)
        }
        // The owner's entries that meant to accept a gate, and did not: the
        // window offers «Accept» under each, for the item it names, a task's
        // in its epic's feed (task 256).
        if !near.isEmpty {
            payload["near_accepts"] = .array(near.map { near in
                .object([
                    "entry": .number(Double(near.entry)), "stage": .string(near.stage),
                    "item": .number(Double(near.item)),
                ])
            })
        }
        return try Self.fittingALine(type: "tracker_task", payload: payload, number: number)
    }

    /// The window's answer about live routine [key] (task 426): its feed, as
    /// a task's, with its rule, memory, runs and the tasks its runs added
    /// over it; it goes by no stages.
    func trackerRoutine(
        project: String, key: RoutineKey, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let view = try await desk.routineTask(key)
        let index = await desk.index()
        var payload = try Self.taskAnswer(view).payload
        payload.merge(
            Self.routineFields(of: view.item, in: index, project: index.project, runs: Self.routineRunsInTab)
        ) { $1 }
        // Its edits for their cards, and what Allow sends back (task 334).
        payload.merge(Self.routineEditFields(of: view)) { $1 }
        // A command edited past the window waits for the owner's Allow
        // (`command_changed`), as the snapshot's summary says it.
        if let routine = view.item.routine, routine.runner != .agent, let desk = routineDesk() {
            let script = RoutineSettings.script(project: index.project, folder: view.item.folder)
            let print = RoutineSettings.print(
                runner: routine.runner, command: routine.command, script: script, place: routine.place)
            let matches = await desk.printMatches(project: index.project, routineKey: key, print: print)
            payload["command_changed"] = .bool(!matches)
            // The script, for the owner to read before Allow (question 20 of
            // task 84). Its print goes back with Allow: what the owner read
            // is what is allowed (task 84, review round 1).
            if let script {
                payload["script"] = .string(String(decoding: script, as: UTF8.self))
                payload["script_print"] = .string(RoutineSettings.scriptPrint(script))
            }
        }
        // Where each run's log is, for the tab to open it as a file; none
        // for a log gone.
        if let runs = payload["runs"] {
            payload["runs"] = routineRunsWithLogs(runs, project: index.project, routine: key)
        }
        return try Self.fittingALine(type: "tracker_task", payload: payload, number: 0)
    }

    /// Closed routine [key] for the owner's window, read from its snapshot
    /// in the cache (task 426): `tracker_task`'s fields with `archived`, its
    /// `row` and its runs. A row whose commit the history lost answers `lost`
    /// with the row alone.
    func trackerArchivedRoutine(
        project: String, key: RoutineKey, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let index = await desk.listing().index
        guard index.hasHome else { throw TrackerRefusal.noTracker }
        guard let archive = index.routineArchive else { throw TrackerRefusal.archiveBroken }
        guard let row = archive.row(key) else { throw TrackerRefusal.notRoutine(key) }
        let folder: String
        do {
            folder = try await trackerSnapshots().folder(project: index.project, routine: row)
        } catch TrackerRefusal.routineSnapshotLost {
            return HelperRouteResponse(type: "tracker_task", payload: [
                "archived": .bool(true), "row": Self.routineRowObject(row), "lost": .bool(true),
            ])
        }
        let view = try TrackerTaskView.read(archivedRoutine: row, folder: folder)
        var payload = try Self.taskAnswer(view).payload
        payload["archived"] = .bool(true)
        payload["row"] = Self.routineRowObject(row)
        // Its runs, as its tab showed them open (task 320): its history from
        // the snapshot, its logs while the helper keeps them.
        payload["runs"] = routineRunsWithLogs(
            Self.routineRuns(in: folder, shown: Self.routineRunsInTab), project: index.project, routine: key)
        return try Self.fittingALine(type: "tracker_task", payload: payload, number: 0)
    }

    /// A row of the routines' archive as the wire spells it (task 426).
    static func routineRowObject(_ row: RoutineArchiveRow) -> JSONValue {
        var object: [String: JSONValue] = [
            "key": .string(row.key.value), "title": .string(row.title), "status": .string(row.status.rawValue),
            "created": row.created.map(JSONValue.string) ?? .null, "closed": row.closed.map(JSONValue.string) ?? .null,
        ]
        if row.once { object["once"] = .bool(true) }
        if row.manual { object["manual"] = .bool(true) }
        if row.onEvent { object["event"] = .bool(true) }
        return .object(object)
    }

    /// The window printed events into their holders' consoles: the helper
    /// does not tell them itself. An id it does not hold (told already, or
    /// of another helper) is passed over.
    func trackerEventsSeen(
        project: String, ids: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        guard let key = Self.trackerProject(of: project) else { throw TrackerRouteRefusal.notAProject }
        await sessionPacketsSeen(ids)
        for id in ids {
            trackerState.unseenEvents[key]?.removeValue(forKey: id)
        }
        if trackerState.unseenEvents[key]?.isEmpty == true { trackerState.unseenEvents[key] = nil }
        forgetWaits(project: key, ids: ids)
        return HelperRouteResponse(type: "tracker_events_seen", payload: [:])
    }

    /// The window keeps events or words it was given to print waiting: the
    /// holder's console asks the owner something where its prompt was, and
    /// they go once it takes words again (task 411). Each one the helper
    /// holds waits a whole patience more from now; the window asks again
    /// before that ends, and a window gone asks no more. An id it does not
    /// hold (told already, or of another helper) is answered `gone`.
    func trackerEventsWait(
        project: String, ids: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        guard let key = Self.trackerProject(of: project) else { throw TrackerRouteRefusal.notAProject }
        let until = ContinuousClock.now + dependencies.trackerEventPatience
        var gone: [JSONValue] = []
        for id in ids {
            if trackerState.unseenEvents[key]?[id] != nil {
                trackerState.waitedEvents[key, default: [:]][id] = until
            } else if holdSessionPacket(id) {
                continue
            } else {
                gone.append(.string(id))
            }
        }
        // The ids it no longer holds: told already, maybe as its patience
        // ended while the Mac slept, or never of this helper's. The window
        // types none of them, or the holder would hear them twice (codex
        // review of task 411, round 1, finding 3).
        return HelperRouteResponse(type: "tracker_events_wait", payload: ["gone": .array(gone)])
    }

    /// Forgets the waits the window asked for [ids] of [project]
    /// (`trackerEventsWait`).
    func forgetWaits(project: String, ids: [String]) {
        for id in ids {
            trackerState.waitedEvents[project]?.removeValue(forKey: id)
        }
        if trackerState.waitedEvents[project]?.isEmpty == true { trackerState.waitedEvents[project] = nil }
    }

    /// The window did not get events or words to their holders' consoles:
    /// the helper tells them now, not at the end of its patience (tasks 178
    /// and 180). An id it does not hold (told already, or of another
    /// helper) is passed over.
    func trackerEventsMissed(
        project: String, ids: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        guard let key = Self.trackerProject(of: project) else { throw TrackerRouteRefusal.notAProject }
        await sessionPacketsMissed(ids)
        tellUnseenTrackerEvents(project: key, ids: ids)
        return HelperRouteResponse(type: "tracker_events_missed", payload: [:])
    }

    /// The most rows one page of the archive carries.
    static let trackerArchivePageRows = 500
    /// The most bytes one page's answer takes, the envelope included: the
    /// window drops a line longer than a mebibyte.
    static let trackerArchivePageBytes = 512 * 1_024
    /// What of `trackerArchivePageBytes` is left for the envelope and the
    /// fields beside the rows.
    private static let trackerArchiveEnvelopeBytes = 4 * 1_024

    /// A page of the archive index, for the owner's window. The rows are in
    /// `search` order, each with the keys the index file has; `next` is the
    /// position the next page starts at, nil after the last. A `version` the
    /// index no longer has is stale: no rows, and the version it has now.
    /// The version is nil while the index is not read.
    func trackerArchive(
        project: String, page: TrackerArchivePage, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let archive = await desk.listing().index.archive
        let version = archive?.version
        func answer(_ rows: [JSONValue], next: Int?, stale: Bool = false) -> HelperRouteResponse {
            var payload: [String: JSONValue] = [
                "version": version.map(JSONValue.string) ?? .null,
                "rows": .array(rows),
                "next": next.map { .string(String($0)) } ?? .null,
            ]
            if stale { payload["stale"] = .bool(true) }
            return HelperRouteResponse(type: "tracker_archive", payload: payload)
        }
        if let asked = page.version, asked != version { return answer([], next: nil, stale: true) }
        guard let archive else { return answer([], next: nil) }
        if let number = page.number {
            return answer(archive.row(number).map { [Self.archiveRowObject($0)] } ?? [], next: nil)
        }
        let choice = trackerWorkflow(project: desk.project)
        let found = Self.archivePage(archive.search(page.query ?? "", limit: nil, declared: Self.archivedFields(in: choice)),
            from: page.cursor ?? 0)
        return answer(found.rows, next: found.next)
    }

    /// The rows of `ordered` from `start` that fit one page, and where the
    /// next page starts. A row too long for a page of its own still goes
    /// alone, so that the reading moves on.
    static func archivePage(_ ordered: [TrackerArchiveRow], from start: Int) -> (rows: [JSONValue], next: Int?) {
        guard start < ordered.count else { return ([], nil) }
        let encoder = JSONEncoder()
        let budget = trackerArchivePageBytes - trackerArchiveEnvelopeBytes
        var rows: [JSONValue] = []
        var bytes = 0
        var end = start
        while end < ordered.count, rows.count < trackerArchivePageRows {
            let row = archiveRowObject(ordered[end])
            // Measured as the wire writes it, with the comma before it.
            let size = ((try? encoder.encode(row))?.count ?? budget) + 1
            guard rows.isEmpty || bytes + size <= budget else { break }
            rows.append(row)
            bytes += size
            end += 1
        }
        return (rows, end < ordered.count ? end : nil)
    }

    /// An archived task or epic, for the owner's window: `tracker_task`'s
    /// fields read from its snapshot in the cache, `folder` the snapshot's,
    /// with `archived`, its `row`, and for an epic the rows of its archived
    /// tasks. A row whose commit the history lost answers `lost` with the
    /// row alone.
    func trackerArchivedTask(
        project: String, number: Int, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let index = await desk.listing().index
        guard index.exists else { throw TrackerRefusal.noTracker }
        guard let archive = index.archive else { throw TrackerRefusal.archiveBroken }
        guard let row = archive.row(number) else { throw TrackerRefusal.noSuchItem(number) }
        let folder: String
        do {
            folder = try await trackerSnapshots().folder(project: index.project, row: row)
        } catch TrackerRefusal.snapshotLost {
            return HelperRouteResponse(type: "tracker_task", payload: [
                "archived": .bool(true), "row": Self.archiveRowObject(row), "lost": .bool(true),
            ])
        }
        let view = try TrackerTaskView.read(archived: row, folder: folder)
        var payload = try Self.taskAnswer(view, mode: Self.workingMode(of: view.item, in: index)).payload
        Self.addLineComments(of: view, to: &payload)
        // Where it stopped: the closed card's one source of its stage, as
        // the list carries no archived rows (coupling after the archive,
        // ruling 12).
        let workflow = trackerWorkflow(project: index.project)
        payload.merge(Self.windowStageFields(of: view, by: workflow, went: row.cycle, zone: desk.zone)) { $1 }
        // The stays on its stages, by the order it went (task 322).
        let root = desk.history
        let zone = desk.zone
        let names = trackerMentions(in: index.project)()
        let went = row.cycle
        payload.merge(
            await Task.detached {
                Self.visitFields(
                    of: view, index: index, root: root, workflow: workflow, went: went, zone: zone, by: names)
            }.value) { $1 }
        payload["archived"] = .bool(true)
        payload["row"] = Self.archiveRowObject(row)
        if row.kind == .epic {
            payload["tasks"] = .array(archive.rows.filter { $0.epic == number }.map(Self.archiveRowObject))
        }
        return try Self.fittingALine(type: "tracker_task", payload: payload, number: number)
    }

    /// The most bytes a line between the helper and the window holds, its
    /// newline included: the window drops a longer one and the connection
    /// with it.
    static let trackerLineBytes = 1_048_576
    /// What of a line is kept for the envelope: the request's id, which the
    /// answer repeats, and the fields around the payload.
    private static let trackerLineEnvelopeBytes = 16 * 1_024

    /// An answer about one item, made to fit a line: the stays of its
    /// stages and an epic's rows for the card of a stage go first (task
    /// 322), then an epic's `tasks` cut to the first rows that fit, with
    /// `tasks_truncated`; an answer too long without any of them, as a feed
    /// longer than a line, refused as `answerTooLarge` (codex review
    /// 2026-12-01, finding 17).
    static func fittingALine(
        type: String, payload given: [String: JSONValue], number: Int
    ) throws -> HelperRouteResponse {
        let budget = trackerLineBytes - trackerLineEnvelopeBytes
        func size(_ payload: [String: JSONValue]) -> Int {
            guard let envelope = try? ResponseEnvelope(requestID: "r", type: type, payload: payload),
                let encoded = try? ProtocolCodec.encodeResponse(envelope)
            else { return Int.max }
            return encoded.count
        }
        if size(given) <= budget { return HelperRouteResponse(type: type, payload: given) }
        var payload = given
        if payload["stage_visits"] != nil || payload["epic_tasks"] != nil {
            payload["stage_visits"] = nil
            payload["epic_tasks"] = nil
            if size(payload) <= budget { return HelperRouteResponse(type: type, payload: payload) }
        }
        // Then the code the comments on the changes were put on (task 382).
        if let comments = payload["line_comments"] {
            for open in [true, false] {
                payload["line_comments"] = cuttingCode(comments, keepingOpen: open)
                if size(payload) <= budget { return HelperRouteResponse(type: type, payload: payload) }
            }
        }
        guard case let .array(tasks)? = payload["tasks"] else { throw TrackerRefusal.answerTooLarge(number) }
        var cut = payload
        cut["tasks"] = .array([])
        cut["tasks_truncated"] = .bool(true)
        var bytes = size(cut)
        guard bytes <= budget else { throw TrackerRefusal.answerTooLarge(number) }
        // Each row as the wire writes it, with the comma before it.
        let encoder = JSONEncoder()
        var kept = 0
        for task in tasks {
            let row = ((try? encoder.encode(task))?.count ?? budget) + 1
            guard bytes + row <= budget else { break }
            bytes += row
            kept += 1
        }
        cut["tasks"] = .array(Array(tasks.prefix(kept)))
        // Measured whole once more: the rows were measured apart.
        while kept > 0, size(cut) > budget {
            kept -= max(1, kept / 16)
            cut["tasks"] = .array(Array(tasks.prefix(kept)))
        }
        return HelperRouteResponse(type: type, payload: cut)
    }

    /// A row of the archive index, with the keys the index file has.
    static func archiveRowObject(_ row: TrackerArchiveRow) -> JSONValue {
        var object: [String: JSONValue] = [
            "number": .number(Double(row.number)),
            "kind": .string(row.kind.rawValue),
            "status": .string(row.status.rawValue),
            "title": .string(row.title),
            "epic": row.epic.map { .number(Double($0)) } ?? .null,
            "release": row.release.map { .number(Double($0)) } ?? .null,
            "path": .string(row.folder),
            "created": row.created.map(JSONValue.string) ?? .null,
            "closed": row.closed.map(JSONValue.string) ?? .null,
            "commit": .string(row.commit),
        ]
        // The keys of task 82, as the file has them: absent from an old row.
        if let type = row.type { object["type"] = .string(type.rawValue) }
        // Task 420's: absent from a row of one release or of none; every
        // one of a task in some, beside the first.
        if !row.alsoIn.isEmpty { object["also_in"] = .array(row.alsoIn.map { .number(Double($0)) }) }
        if !row.releases.isEmpty { object["releases"] = .array(row.releases.map { .number(Double($0)) }) }
        if !row.tags.isEmpty { object["tags"] = .array(row.tags.map(JSONValue.string)) }
        // Task 425's: raw, as the row keeps them; absent with none.
        if !row.fields.isEmpty { object["fields"] = .object(row.fields.mapValues(JSONValue.string)) }
        if let cycle = row.cycle {
            object["cycle"] = .array(
                cycle.map {
                    var fields: [String: JSONValue] = [
                        "id": .string($0.id), "name": .string($0.name), "gate": .bool($0.gate),
                        "optional": .bool($0.optional),
                    ]
                    if $0.gateOnEntry { fields["gate_entered"] = .bool(true) }
                    return .object(fields)
                })
        }
        if let stage = row.stage { object["stage"] = .string(stage) }
        if !row.entered.isEmpty { object["entered"] = .array(row.entered.map(JSONValue.string)) }
        if !row.skipped.isEmpty { object["skipped"] = .array(row.skipped.map(JSONValue.string)) }
        // Task 182: absent from a row closed with nobody holding it.
        if let held = row.heldBy { object["held_by"] = .string(held) }
        if !row.heldBefore.isEmpty { object["held_before"] = .array(row.heldBefore.map(JSONValue.string)) }
        if let order = row.closeOrder { object["close_order"] = .number(Double(order)) }
        // The routine whose run added it (task 84), by its key (task 426).
        if let origin = row.routine { object["routine"] = .string(origin.value) }
        // A periodic task's rule ran once (task 393): its sign in the list.
        if row.once { object["once"] = .bool(true) }
        return .object(object)
    }

    /// An agent reads the tracker of the project its session stands in,
    /// through the project's one desk, which readies it first as it does for
    /// the window. A project without a `.saqlume/tracker` folder gets no desk. No
    /// watch is started: a watch is the window's. The list is of what is
    /// open; a closed item is read from the archive, which `archive`
    /// searches. A Codex thread no window shows is refused, as its writes
    /// are (`agentTrackerDesk`): its folder is the shared server's, which
    /// may be another project's, and the reading would ready that tracker
    /// (codex review 2026-12-01, finding 13). The list leaves the deferred
    /// tasks out and says how many; `deferred` searches them, and an epic's
    /// answer lists its own with the rest (task 76).
    func describeTracker(
        epic: Int?, task: Int?, archive: String?, release: Int? = nil, deferred: String? = nil,
        feed: Bool = false, routine: RoutineKey? = nil, routineArchive: String? = nil, words: Bool = false,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let place = try await callerFolderPlace(context)
        if place?.ofThreadServer == true { throw TrackerAgentRefusal.threadFolderUnknown }
        let project = place.flatMap { Self.trackerProject(of: $0.path) }
        guard let project else { return Self.noTrackerAnswer(project: nil) }
        if trackerState.desks[project] == nil, !TrackerScan.hasHome(project: project) {
            return Self.noTrackerAnswer(project: project)
        }
        let desk = try sessionTrackerDesk(project: project)
        await desk.rescan()
        let index = await desk.index()
        // Without a tracker the routines are read all the same (task 616).
        guard index.exists || (index.hasHome && (routine != nil || routineArchive != nil)) else {
            return Self.noTrackerAnswer(project: project, routines: index)
        }
        // Every answer says where the free notes are; the window's
        // `tracker_task` does not, and stays as it was.
        let notes = index.notes.map(JSONValue.string) ?? .null

        if let archive {
            let choice = trackerWorkflow(project: project)
            let found = try Self.sessionArchive(of: index).search(
                archive, limit: Self.trackerArchiveSearchRows, declared: Self.archivedFields(in: choice))
            return HelperRouteResponse(type: "tracker_archive_search", payload: [
                "rows": .array(found.map { Self.sessionArchiveRow($0, choice: choice) }), "notes": notes,
            ])
        }
        if let deferred {
            let choice = trackerWorkflow(project: project)
            let found = index.deferredTasks(matching: deferred, limit: Self.trackerArchiveSearchRows) {
                TrackerDesk.declaredFields(ofEpic: false, type: $0.type, in: choice) ?? []
            }
            return HelperRouteResponse(type: "tracker_deferred_search", payload: [
                "rows": .array(found.map { Self.compact($0, in: index, choice: choice) }), "notes": notes,
            ])
        }
        if let release { return try await describeRelease(
                release, index: index, notes: notes, words: words, context: context) }
        // The routines' archive, by key and title (task 426).
        if let routineArchive {
            guard let archive = index.routineArchive else { throw TrackerRefusal.archiveBroken }
            let found = archive.search(routineArchive, limit: Self.trackerArchiveSearchRows)
            return HelperRouteResponse(type: "tracker_routine_archive_search", payload: [
                "rows": .array(found.map(Self.routineRowObject)), "notes": notes,
            ])
        }
        if let routine {
            return try await describeRoutine(routine, index: index, project: project, feed: feed, notes: notes)
        }
        if let number = epic ?? task {
            if index.item(number) == nil, let row = index.archive?.row(number) {
                return try await describeArchived(row, asEpic: epic != nil, index: index, notes: notes, words: words)
            }
            // A release is read as a release, never as a task or an epic.
            if index.item(number)?.isRelease == true { throw TrackerRefusal.noSuchItem(number) }
            // The bridge's receipts there before the reading: the notes they
            // stand for came before it, and it read what they bid (task 277).
            let receipts = trackerNoticeBox?.receipts() ?? []
            let view = try TrackerTaskView.read(index: index, number: number)
            // Which of two folders is meant is for the owner to say.
            if view.item.duplicate { throw TrackerRefusal.duplicate(number) }
            let addressee = await readsAsAddressee(view, in: index, context: context)
            let read = await markRead(
                project: project, number: number, entries: view.entries.count, addressee: addressee)
            // A session woken about the item read it: it may be woken again
            // (task 277).
            if !receipts.isEmpty || !trackerState.wokenByBridge.isEmpty || !trackerState.wokenByLoan.isEmpty {
                await noteWokenReading(project: project, number: number, context: context, receipts: receipts)
            }
            // The mode it works in, as the desk goes by: a task of an epic,
            // the epic's.
            var payload = try Self.taskAnswer(view, mode: Self.workingMode(of: view.item, in: index)).payload
            payload["entries"] = Self.markingNew(payload["entries"], of: view, addressee: addressee)
            Self.sessionFeed(&payload, words: words)
            // The answer says what the file says now, this reading counted.
            if let read { payload["read"] = .number(Double(read)) }
            payload["notes"] = notes
            let choice = trackerWorkflow(project: project)
            payload.merge(Self.stageFields(of: view.item, by: choice)) { $1 }
            Self.mergeSessionFields(of: view.item, in: choice, into: &payload)
            // The item's offers and where each stands, so that a session
            // after a compaction sees what still waits for the owner (task
            // 167).
            let offers = Self.offerObjects(of: view.entries, states: view.item.offers)
            if !offers.isEmpty { payload["offers"] = .array(offers) }
            Self.addOpenComments(of: view, to: &payload)
            if epic != nil {
                guard view.item.isEpic else { throw TrackerRefusal.notAnEpic(number) }
                payload["tasks"] = .array(
                    index.items.filter { $0.epic == number }.map { Self.compact($0, in: index, choice: choice) })
                // How a lead works the MCP server adds (`MCPServer.withLead`).
                return HelperRouteResponse(type: "tracker_epic", payload: payload)
            }
            // `tracker_task` reads an epic too; here that is the other
            // parameter's.
            guard !view.item.isEpic else { throw TrackerRefusal.isAnEpic(number) }
            return HelperRouteResponse(type: "tracker_task", payload: payload)
        }
        // The caller's own open work is marked, by whatever id it goes by:
        // a session told to end checks it before it cleans up (task 173).
        // Who calls is settled first, and the list and its marks are read
        // at one moment: a take or a release in between would mark a row
        // the list shows otherwise. `you` says who that is; without it the
        // list could not tell (the window, a process outside a session,
        // monitoring off), and no row's want of `yours` says the caller has
        // no work.
        let caller = try? await trackerAgent(context)
        let (listed, mine) = await desk.listing(for: caller?.holder, process: caller?.process)
        let planned = listed.items.filter { $0.status != .deferred }
        let choice = trackerWorkflow(project: project)
        var payload: [String: JSONValue] = [
            "project": .string(project),
            "exists": .bool(true),
            "items": .array(planned.map { item in
                let row = Self.compact(item, in: listed, choice: choice)
                guard mine.contains(item.number), case var .object(fields) = row else { return row }
                fields["yours"] = .bool(true)
                return .object(fields)
            }),
            "deferred": .number(Double(listed.items.count - planned.count)),
            // On what a session defers a task and puts it back (task 665).
            "deferring": .string(shared.settings().deferPolicy.asked),
            "notes": listed.notes.map(JSONValue.string) ?? .null,
            // The routines apart from the tasks (task 426): the live ones,
            // and how many the archive keeps.
            "routines": .array(listed.routines.sorted.map(Self.routineRow)),
            "routines_closed": .number(Double(listed.routineArchive?.rows.count ?? 0)),
            // The keys add_task and set_type take (task 424), and the
            // fields of each (task 425).
            "types": Self.sessionTypes(choice),
            // And those of an epic (task 492).
            "epic_fields": .array(choice.workflow.epicFields.map(Self.fieldSummary)),
        ]
        if let caller { payload["you"] = .string(caller.holder) }
        return HelperRouteResponse(type: "tracker_overview", payload: payload)
    }

    /// A live routine in `describe_tracker`'s list (task 426): its key, title,
    /// state, next run and the session of its run.
    static func routineRow(_ item: TrackerItem) -> JSONValue {
        var fields: [String: JSONValue] = [
            "key": item.routineKey.map { .string($0.value) } ?? .null,
            "title": .string(item.title),
            "session": item.session.map(JSONValue.string) ?? .null,
        ]
        if let routine = item.routine {
            fields["status"] = .string(routine.status.rawValue)
            fields["next"] = routine.next.map(JSONValue.string) ?? .null
            fields["run"] = routine.run.map(JSONValue.string) ?? .null
        }
        return .object(fields)
    }

    /// `describe_tracker {routine}`: a live routine as a session reads it,
    /// its feed marked read, with its rule, memory, runs and the tasks its
    /// runs added; a closed one from its snapshot, with `archived`.
    private func describeRoutine(
        _ key: RoutineKey, index: TrackerIndex, project: String, feed: Bool, notes: JSONValue
    ) async throws -> HelperRouteResponse {
        guard index.routine(key) != nil else {
            guard let row = index.routineArchive?.row(key) else { throw TrackerRefusal.notRoutine(key) }
            let folder = try await trackerSnapshots().folder(project: index.project, routine: row)
            let view = try TrackerTaskView.read(archivedRoutine: row, folder: folder)
            var payload = try Self.taskAnswer(view).payload
            payload["archived"] = .bool(true)
            payload["row"] = Self.routineRowObject(row)
            payload["notes"] = notes
            payload["runs"] = Self.routineRuns(in: folder, shown: Self.routineRunsShown)
            return HelperRouteResponse(type: "tracker_task", payload: payload)
        }
        let view = try TrackerTaskView.read(index: index, routine: key)
        let read = await markRead(
            project: project,
            change: .routineFeed(
                key: key, change: .markRead(number: TrackerDesk.routineFeedNumber, entries: view.entries.count)),
            reread: { try await $0.routineTask(key).read })
        var payload = try Self.taskAnswer(view).payload
        payload["entries"] = Self.markingNew(payload["entries"], of: view)
        if let read { payload["read"] = .number(Double(read)) }
        payload["notes"] = notes
        payload.merge(
            Self.routineFields(of: view.item, in: index, project: project, choice: trackerWorkflow(project: project))
        ) { $1 }
        payload["events"] = await routineEventsTold(key, project: project, run: view.item.routine?.run)
        // Its print, which an edit names, and its edits (task 334).
        payload.merge(Self.routineEditFields(of: view)) { $1 }
        // Its feed grows by a note a found: the last ones unless the whole
        // is asked.
        if !feed, case let .array(entries)? = payload["entries"], entries.count > Self.routineFeedShown {
            payload["entries"] = .array(Array(entries.suffix(Self.routineFeedShown)))
            payload["entries_left_out"] = .number(Double(entries.count - Self.routineFeedShown))
        }
        return HelperRouteResponse(type: "tracker_task", payload: payload)
    }

    /// The most rows a session's search of the archive answers.
    static let trackerArchiveSearchRows = 50

    /// The archive index a session searches. Without one, why: git is
    /// missing or tracks `.saqlume`, as a change is refused, or the index
    /// is broken.
    private static func sessionArchive(of index: TrackerIndex) throws -> TrackerArchive {
        if let archive = index.archive { return archive }
        switch index.git {
        case .ok: throw TrackerRefusal.archiveBroken
        case .missing: throw TrackerRefusal.noGit
        case .inProjectGit: throw TrackerRefusal.inProjectGit
        }
    }

    /// An archived task or epic as a session reads it: the window's answer
    /// (`trackerArchivedTask`) from the snapshot, with `archived` and the
    /// notes, and without the marks of reading, which the archive neither
    /// keeps nor sets: nobody answers there. An epic lists the rows of its
    /// archived tasks.
    private func describeArchived(
        _ row: TrackerArchiveRow, asEpic: Bool, index: TrackerIndex, notes: JSONValue, words: Bool
    ) async throws -> HelperRouteResponse {
        if row.kind == .release { throw TrackerRefusal.noSuchItem(row.number) }
        if asEpic, row.kind != .epic { throw TrackerRefusal.notAnEpic(row.number) }
        if !asEpic, row.kind == .epic { throw TrackerRefusal.isAnEpic(row.number) }
        let folder = try await trackerSnapshots().folder(project: index.project, row: row)
        let view = try TrackerTaskView.read(archived: row, folder: folder)
        let unmarked = TrackerTaskView(
            item: view.item, folder: view.folder, body: view.body, entries: view.entries, read: 0, edited: [],
            foreign: view.foreign, typed: view.typed, files: view.files)
        var payload = try Self.taskAnswer(unmarked, mode: Self.workingMode(of: view.item, in: index)).payload
        Self.sessionFeed(&payload, words: words)
        payload["read"] = nil
        payload["archived"] = .bool(true)
        payload["notes"] = notes
        // Where it stopped, without the texts: nobody works on it there.
        let choice = trackerWorkflow(project: index.project)
        payload.merge(Self.stageFields(of: view.item, by: choice, texts: false, went: row.cycle)) { $1 }
        Self.mergeSessionFields(of: view.item, in: choice, into: &payload)
        guard asEpic else { return try Self.fittingALine(type: "tracker_task", payload: payload, number: row.number) }
        let tasks = (index.archive?.rows ?? []).filter { $0.epic == row.number }
        payload["tasks"] = .array(tasks.map { Self.sessionArchiveRow($0, choice: choice) })
        return try Self.fittingALine(type: "tracker_epic", payload: payload, number: row.number)
    }

    /// Release [number] as a session reads it, open or closed, while
    /// releases are on or off: the answer about one item, its stages and
    /// `tasks`, each `{number, title, status, archived, request}`, the
    /// request being the task's text. An open release's tasks are the live
    /// tasks naming it and the rows of the archive index naming it; a closed
    /// one's, its `## Composition`, what it shipped, with each line's title,
    /// whatever became of the tasks since (ClosedReleaseIsFrozen). A closed
    /// release is read from its snapshot, without the marks of reading, as
    /// an archived epic is. A task or an epic is no release (`noSuchItem`).
    private func describeRelease(
        _ number: Int, index: TrackerIndex, notes: JSONValue, words: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let workflow = trackerWorkflow(project: index.project)
        guard let item = index.item(number) else {
            guard let row = index.archive?.row(number), row.kind == .release else {
                throw TrackerRefusal.noSuchItem(number)
            }
            let folder = try await trackerSnapshots().folder(project: index.project, row: row)
            let view = try TrackerTaskView.read(archived: row, folder: folder)
            let unmarked = TrackerTaskView(
                item: view.item, folder: view.folder, body: view.body, entries: view.entries, read: 0, edited: [],
                foreign: view.foreign, typed: view.typed, files: view.files)
            var payload = try Self.taskAnswer(unmarked).payload
            Self.sessionFeed(&payload, words: words)
            payload["read"] = nil
            payload["archived"] = .bool(true)
            payload["notes"] = notes
            payload.merge(Self.stageFields(of: view.item, by: workflow, texts: false, went: row.cycle)) { $1 }
            let shipped = (TrackerComposition.parse(view.body) ?? []).map { ($0.number, $0.title) }
            payload["tasks"] = .array(await releaseTaskObjects(shipped, index: index))
            return try Self.fittingALine(type: "tracker_release", payload: payload, number: number)
        }
        guard item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let view = try TrackerTaskView.read(index: index, number: number)
        if view.item.duplicate { throw TrackerRefusal.duplicate(number) }
        let addressee = await readsAsAddressee(view, in: index, context: context)
        let read = await markRead(
            project: index.project, number: number, entries: view.entries.count, addressee: addressee)
        var payload = try Self.taskAnswer(view).payload
        payload["entries"] = Self.markingNew(payload["entries"], of: view, addressee: addressee)
        Self.sessionFeed(&payload, words: words)
        if let read { payload["read"] = .number(Double(read)) }
        payload["notes"] = notes
        payload.merge(Self.stageFields(of: view.item, by: workflow)) { $1 }
        // A live task outranks a row of the same number, as on the desk.
        let live = index.items.filter { !$0.isEpic && !$0.isRelease && $0.releases.contains(number) }
        let rows = (index.archive?.rows ?? []).filter {
            $0.kind == .task && $0.releases.contains(number) && index.item($0.number) == nil
        }
        let members = (live.map { ($0.number, $0.title) } + rows.map { ($0.number, $0.title) })
            .sorted { $0.0 < $1.0 }
        payload["tasks"] = .array(await releaseTaskObjects(members, index: index))
        // How a lead works the MCP server adds (`MCPServer.withLead`), and
        // not to a release frozen while releases are off: take_release
        // refuses it then.
        if workflow.workflow.releases != .accumulate { payload["releases_off"] = .bool(true) }
        return try Self.fittingALine(type: "tracker_release", payload: payload, number: number)
    }

    /// The `tasks` of a release's answer for [members], each by number and
    /// title: a live task with its status, `archived: false` and its text;
    /// an archived one with its row's status, `archived: true` and the text
    /// its snapshot holds. A task neither live nor in the index (forgotten
    /// since) has nulls; a text that cannot be read, a null request.
    private func releaseTaskObjects(
        _ members: [(number: Int, title: String)], index: TrackerIndex
    ) async -> [JSONValue] {
        func request(_ view: TrackerTaskView?) -> JSONValue {
            view.map { .string($0.body.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? .null
        }
        var objects: [JSONValue] = []
        for (number, title) in members {
            var fields: [String: JSONValue] = [
                "number": .number(Double(number)), "title": .string(title),
                "status": .null, "archived": .null, "request": .null,
            ]
            if let item = index.item(number), !item.isEpic, !item.isRelease {
                fields["status"] = item.status.map { .string($0.rawValue) } ?? .null
                fields["archived"] = .bool(false)
                fields["request"] = request(try? TrackerTaskView.read(index: index, number: number))
            } else if let row = index.archive?.row(number), row.kind == .task {
                fields["status"] = .string(row.status.rawValue)
                fields["archived"] = .bool(true)
                let folder = try? await trackerSnapshots().folder(project: index.project, row: row)
                fields["request"] = request(folder.flatMap { try? TrackerTaskView.read(archived: row, folder: $0) })
            }
            objects.append(.object(fields))
        }
        return objects
    }

    /// `entries` of a session's answer, the owner's entries no session had
    /// read before this reading (`view.read`, as the file said) marked
    /// `new: true`: the words a session told of a comment is to answer,
    /// which it would otherwise take for history (live probe 2026-11-23).
    /// The window's answer has no such mark. What the owner sent to the
    /// session that reads, [addressee], is new till it has read it as it
    /// stands, whoever read the feed before it (task 447).
    static func markingNew(
        _ entries: JSONValue?, of view: TrackerTaskView, addressee: Bool = false
    ) -> JSONValue? {
        guard case let .array(list)? = entries else { return entries }
        let foreign = Set(view.foreign), unseen = Set(view.sent).subtracting(view.seen)
        return .array(list.enumerated().map { place, entry in
            // Another session's words are new as the owner's are: the item's
            // own session was told of them to read them (task 252).
            guard (place >= view.read && (view.entries[place].author == "owner" || foreign.contains(place)))
                    || (addressee && unseen.contains(place)),
                  case var .object(fields) = entry else { return entry }
            fields["new"] = .bool(true)
            return .object(fields)
        })
    }

    /// [payload] of an answer about one item as a session reads it (task
    /// 447): the owner's words to the session, which the feed does not show,
    /// left out unless it asked for them with `words`, and counted in
    /// `owner_words`; the window's `seen` is not said.
    static func sessionFeed(_ payload: inout [String: JSONValue], words: Bool) {
        guard case let .array(list)? = payload["entries"] else { return }
        var kept: [JSONValue] = [], typed = 0
        for entry in list {
            guard case var .object(fields) = entry else { kept.append(entry); continue }
            if fields["typed"] != nil {
                typed += 1
                if !words { continue }
            }
            fields["seen"] = nil
            kept.append(.object(fields))
        }
        payload["entries"] = .array(kept)
        if typed > 0 { payload["owner_words"] = .number(Double(typed)) }
    }

    /// Whether the caller is the session the owner's comments on item
    /// [view] go to (`trackerOwnSession`). It then owes an answer in that
    /// feed to what it had not read of them (`FeedDue`), but for words that
    /// only decide: the tracker writes their line itself.
    func readsAsAddressee(_ view: TrackerTaskView, in index: TrackerIndex, context: RequestContext) async -> Bool {
        guard let own = trackerOwnSession(of: view.item.number, in: index),
              let agent = try? await trackerAgent(context), isCaller(own, agent)
        else { return false }
        let unread = Array(Set(view.sent).subtracting(view.seen))
        if let doc = view.doc, wantsAnswer(unread, of: doc, comments: view.comments, project: index.project),
           let holder = Self.trackerHolder(agent.holder) {
            owesTheFeed(Self.answerDue(view.item), holder: holder)
        }
        return true
    }

    /// The offer or question [change] decides with the owner's press, and
    /// how it then stands; nil for any other change. One path for both: one
    /// decision at a time, and its holder told of it (tasks 167 and 267).
    static func decided(by change: TrackerChange) -> (number: Int, offer: Int, state: TrackerOfferState)? {
        switch change {
        case let .decideOffer(number, offer, decision, _, _, _): (number, offer, decision)
        case let .answerQuestion(number, offer, _, _): (number, offer, .answered)
        default: nil
        }
    }

    /// Whether [change] is the owner's decision of what waits for them: an
    /// offer, a question, or an edit of a routine (task 334, 426) — whose
    /// note the helper gives, not the window.
    static func isDecision(_ change: TrackerChange) -> Bool {
        if case .decideEdit = change { return true }
        return decided(by: change) != nil
    }

    /// Where offer [offer] of item [number] stands in [index]; nil when the
    /// item or the offer is not there.
    static func offerState(_ offer: Int, of number: Int, in index: TrackerIndex) -> TrackerOfferState? {
        index.item(number)?.offers?.first { $0.number == offer }?.state
    }

    /// The offers of a feed's notes, in their order, each `{number, title,
    /// state, by}`, with `project` for another project's task, `task`, the
    /// task the owner's decision made (task 167), `recommend` and `reason`,
    /// the recommendation (task 185), and `verdict`, what its judge found
    /// (task 266). The state is the header's ([states]); an offer it does
    /// not name is open. A session's questions stand among them (task 267),
    /// told apart by `kind`, `finding` or `question`.
    static func offerObjects(of entries: [TrackerEntry], states: [TrackerItemOffer]?) -> [JSONValue] {
        let doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: entries)
        var made: [Int: Int] = [:]
        for decision in entries.compactMap(TrackerFormat.offerDecision(in:)) {
            if let task = decision.task { made[decision.offer] = task }
        }
        let state = Dictionary((states ?? []).map { ($0.number, $0.state) }) { _, last in last }
        var answers: [Int: TrackerQuestionEnd] = [:]
        for end in entries.compactMap(TrackerFormat.questionEnd(in:)) { answers[end.question] = end.end }
        let questions = TrackerFormat.questions(in: doc).map { question in
            (number: question.number, object: questionObject(
                question, state: state[question.number] ?? .answered, end: answers[question.number]))
        }
        let findings = TrackerFormat.offers(in: doc).map { offer -> (number: Int, object: JSONValue) in
            var fields: [String: JSONValue] = [
                "kind": .string("finding"),
                "number": .number(Double(offer.number)), "title": .string(offer.title),
                "state": .string((state[offer.number] ?? .open).rawValue), "by": .string(offer.by),
            ]
            if let project = offer.project { fields["project"] = .string(project) }
            if let task = made[offer.number] { fields["task"] = .number(Double(task)) }
            adding(offer, to: &fields)
            return (offer.number, .object(fields))
        }
        return (findings + questions).sorted { $0.number < $1.number }.map(\.object)
    }

    /// A question as a session reads it: what it asked, the answers it
    /// offered, the one it recommended, counted from 1; while open, whether
    /// it may go unanswered; then the owner's answer.
    private static func questionObject(
        _ question: TrackerQuestion, state: TrackerOfferState, end: TrackerQuestionEnd?
    ) -> JSONValue {
        var fields: [String: JSONValue] = [
            "kind": .string("question"), "number": .number(Double(question.number)),
            "title": .string(question.title), "state": .string(state.isOpen ? "open" : state.rawValue),
            "by": .string(question.by),
        ]
        if !question.options.isEmpty { fields["options"] = .array(question.options.map(JSONValue.string)) }
        if let recommended = question.recommended { fields["recommend"] = .number(Double(recommended)) }
        if let reason = question.reason { fields["reason"] = .string(reason) }
        if let verdict = question.verdict { fields["verdict"] = .string(verdict) }
        if state.isOpen { fields["optional"] = .bool(state != .ask) }
        if let retitle = question.retitle { fields["proposed_title"] = .string(retitle.to) }
        switch end {
        case .option(_, let option): fields["answer"] = .string(option)
        case .words(let words): fields["answer"] = .string(words)
        case .onWord(_, let answer, _): fields["answer"] = .string(answer)
        case .withdrawn, .lapsed, nil: break
        }
        return .object(fields)
    }

    /// The offers of [doc] that wait for the owner's decision, each
    /// `{kind, number, title}`, with `recommend`, `reason` and `verdict`
    /// when the offer has them (tasks 185 and 266): what a session lists to the owner before the
    /// task can close (task 167). One whose note is gone keeps a title of
    /// its own.
    static func openOfferObjects(of doc: TrackerDocument) -> [JSONValue] {
        let notes = TrackerFormat.offers(in: doc)
        let questions = TrackerFormat.questions(in: doc)
        return doc.offers.filter(\.value.isOpen).keys.sorted().map { number in
            if let state = doc.offers[number], state.isQuestion {
                let question = questions.first { $0.number == number }
                    ?? TrackerQuestion(number: number, title: "Question \(number)", text: "", by: "")
                return questionObject(question, state: state, end: nil)
            }
            let note = notes.first { $0.number == number }
            var fields: [String: JSONValue] = [
                "kind": .string("finding"), "number": .number(Double(number)), "title": .string(note?.title ?? "Offer \(number)"),
            ]
            if let note { adding(note, to: &fields) }
            return .object(fields)
        }
    }

    /// An offer's recommendation in its answer: `recommend`, and `reason`
    /// when there is one; and `verdict`, its judge's.
    private static func adding(_ offer: TrackerOffer, to fields: inout [String: JSONValue]) {
        if let verdict = offer.verdict { fields["verdict"] = .string(verdict) }
        guard let advice = offer.advice else { return }
        fields["recommend"] = .string(advice.decision.rawValue)
        if let reason = advice.reason { fields["reason"] = .string(reason) }
    }

    /// A session read the item's feed: the owner's entries in it are read,
    /// and the window marks them. Through the project's one desk
    /// (`sessionTrackerDesk`), so that a session's writes and this one never
    /// interleave, and the window's revision moves when the window has the
    /// desk. A failed write leaves the answer as it was: the reading is what
    /// was asked.
    /// The count the header holds after it, or nil when the write failed.
    private func markRead(project: String, number: Int, entries: Int, addressee: Bool = false) async -> Int? {
        await markRead(
            project: project, change: .markRead(number: number, entries: entries, addressee: addressee),
            reread: { try await $0.task(number).read })
    }

    /// [change], a mark of reading, made; the mark as [reread] reads it
    /// after.
    private func markRead(
        project: String, change: TrackerChange, reread: (TrackerDesk) async throws -> Int
    ) async -> Int? {
        guard let desk = try? sessionTrackerDesk(project: project),
              let (index, revision) = try? await desk.applying(change) else { return nil }
        // Nothing to tell when the window has not opened the tracker.
        await noteTrackerRevision(project: index.project, revision: revision)
        return try? await reread(desk)
    }

    /// The one desk of `project`, shared by the window and the sessions: one
    /// actor, so two writes never interleave and a session's check of who
    /// holds a task holds. Made for a session without a watch or a feed,
    /// which the window's first question adds (`trackerDesk(for:)`). None
    /// after the helper stopped.
    func sessionTrackerDesk(project: String) throws -> TrackerDesk {
        if let desk = trackerState.desks[project] { return desk }
        guard !trackerState.stopped else { throw LiveHelperDaemonError.stageUnavailable }
        let desk = makeTrackerDesk(project: project)
        trackerState.desks[project] = desk
        return desk
    }

    /// A desk of `project` that asks the session registry which holders are
    /// live: an event for one gone goes into the feed (coupling after the
    /// archive, ruling 18).
    private func makeTrackerDesk(project: String) -> TrackerDesk {
        let registry = sessionRegistry
        // Written to the database with the cycle's other memory.
        trackerState.projects.insert(project)
        return TrackerDesk(
            project: project, clock: dependencies.clock, zone: dependencies.timeZone(),
            currentZone: dependencies.timeZone,
            isLive: { [shared] value in
                LiveHelperDaemon.trackerHolder(value).map {
                    let snapshot = shared.snapshot()
                    return LiveHelperDaemon.isLive($0, in: registry, rows: snapshot?.agents ?? [])
                        || LiveHelperDaemon.asleep($0, among: snapshot?.unloadedSessions ?? [], in: registry)
                } ?? false
            },
            isAsleep: { [shared] value in
                LiveHelperDaemon.trackerHolder(value).map {
                    LiveHelperDaemon.asleep($0, among: shared.snapshot()?.unloadedSessions ?? [], in: registry)
                } ?? false
            },
            isRunning: { registry.running($0) },
            processUnder: { value in
                LiveHelperDaemon.trackerHolder(value).flatMap {
                    LiveHelperDaemon.processUnder($0, in: registry)
                }
            },
            sameSession: { one, other in
                LiveHelperDaemon.trackerSameSession(one, other, in: registry)
            },
            language: trackerLanguage(),
            names: trackerMentions(in: project),
            tuned: inForce,
            owing: trackerState.owedHandOvers.removeValue(forKey: project) ?? [],
            moveRoutineCache: { [prints = routinePrints(), logs = Self.routineLogs(baseDirectory: baseDirectory)]
                project, number, key in
                prints.move(project: project, number: number, to: key)
                RoutineCommandRunner.moveNumbered(root: logs, project: project, number: number, key: key)
            })
    }

    /// The user's language for the tracker, read anew at each call: the
    /// owner's words accept a stage in it and in English (task 170).
    func trackerLanguage() -> @Sendable () -> AppLanguage.Resolved {
        let preferred = dependencies.preferredLanguages.preferredLanguages
        return { [shared] in shared.settings().language.resolved(preferring: preferred) }
    }

    /// The one running process the registry has a session of [holder]
    /// under, or nil when it has none or more than one. A Codex thread no
    /// session goes by is the window's that shows it (`rootByThread`), as
    /// `tracked` finds it: a window keeps its thread after `/new`, its
    /// session gone by the new one (the eighth review of task 179). None for
    /// a window onto the shared server (`TrackedAgentSession.ownProcess`).
    nonisolated static func processUnder(
        _ holder: LeaseHolder, in registry: LiveStopSessionRegistry
    ) -> ProcessIdentity? {
        guard case .session(let vendor, let id) = holder else { return nil }
        let (sessions, shape) = registry.sessionsAndShape()
        let named = sessions.filter { $0.vendor == vendor && $0.agentSessionID.map { same($0, id) } == true }
        let found = Set(named.compactMap(\.ownProcess).filter { registry.running($0) })
        if !named.isEmpty { return found.count == 1 ? found.first : nil }
        guard vendor == .codex, let window = shape.rootByThread[id.lowercased()], window.pid != 0,
            registry.running(window),
            !sessions.contains(where: { $0.rootIdentity == window && $0.onSharedServer })
        else { return nil }
        return window
    }

    /// Whether two headers' `session` values name one session: one id, or
    /// two the cycle under way joins (`goesOn`, `onOneWindow`), as
    /// `oneSession` joins a call to its holder.
    nonisolated static func trackerSameSession(
        _ one: String, _ other: String, in registry: LiveStopSessionRegistry
    ) -> Bool {
        guard let a = trackerHolder(one), let b = trackerHolder(other) else { return one == other }
        return same(a, b) || goesOn(a, to: b, in: registry) || goesOn(b, to: a, in: registry)
            || onOneWindow(a, b, in: registry)
    }

    /// Whether [holder] lives for the tracker, as its desk and the window
    /// judge it: by the registry and by the rows of the last snapshot, which
    /// alone show a Codex thread the registry does not track (the review of
    /// the stages branch 2026-12-02, M6), or asleep (`asleep`): what is said
    /// to it waits in its box and wakes it (task 277). The lease desk goes
    /// by `isLive` for who holds a phone: a session asleep keeps its place in
    /// a queue (`fate(of:in:)`), and a phone it took no longer than one gone.
    func trackerLive(_ holder: LeaseHolder) -> Bool {
        let snapshot = shared.snapshot()
        return Self.isLive(holder, in: sessionRegistry, rows: snapshot?.agents ?? [])
            || Self.asleep(holder, among: snapshot?.unloadedSessions ?? [], in: sessionRegistry)
    }

    /// Whether [holder] sleeps now, by the last snapshot's grey rows
    /// (`asleep`).
    func trackerAsleep(_ holder: LeaseHolder) -> Bool {
        Self.asleep(holder, among: shared.snapshot()?.unloadedSessions ?? [], in: sessionRegistry)
    }

    /// `asleep`, or a Claude Code conversation the cycle under way found
    /// asleep before the snapshot names its grey row
    /// (`LiveStopSessionRegistry.isAsleep`).
    nonisolated static func asleep(
        _ holder: LeaseHolder, among unloaded: [UnloadedSession], in registry: LiveStopSessionRegistry
    ) -> Bool {
        if asleep(holder, among: unloaded) { return true }
        guard case let .session(vendor, id) = holder, vendor == .claude else { return false }
        return registry.isAsleep(id)
    }

    /// Whether [holder] sleeps: a grey row of the owner's (`own`) names its
    /// conversation, a Claude Code job by the conversation it goes on with,
    /// a Codex thread by its id, either case. A conversation not the owner's
    /// does not sleep for the tracker, it is gone, as before (the owner's
    /// answer of 2026-12-12: «А — ушедшая, будить только свои»).
    nonisolated static func asleep(_ holder: LeaseHolder, among unloaded: [UnloadedSession]) -> Bool {
        sleepingRow(of: holder, among: unloaded) != nil
    }

    /// The grey row [holder] sleeps in (`asleep`), nil when it does not.
    nonisolated static func sleepingRow(
        of holder: LeaseHolder, among unloaded: [UnloadedSession]
    ) -> UnloadedSession? {
        guard case let .session(vendor, id) = holder else { return nil }
        return unloaded.first { row in
            row.own == true && row.vendor == vendor && sleepingID(of: row).map { same($0, id) } == true
        }
    }

    /// The id a holder sleeping in [row] goes by: a job's conversation, a
    /// thread's own id.
    nonisolated static func sleepingID(of row: UnloadedSession) -> String? {
        row.vendor == .codex ? row.threadId : row.conversationId
    }

    /// Every holder asleep in [unloaded], written as a tracker writes its
    /// holder and in lower case, sorted, as `liveHolders` names the live
    /// ones: the snapshot's `sleeping_sessions`.
    nonisolated static func sleepingHolders(_ unloaded: [UnloadedSession]) -> [String] {
        Set(unloaded.compactMap { row -> String? in
            guard row.own == true, let id = sleepingID(of: row), !id.isEmpty else { return nil }
            return "\(row.vendor.rawValue) \(id.lowercased())"
        }).sorted()
    }

    /// Whether a live session holds [held], as the tracker's desk reads it
    /// (`TrackerDesk.live`): its process runs, or, with the process gone or
    /// unknown, a session lives under its id (task 179).
    func trackerLive(_ held: TrackerHeld) -> Bool {
        if let process = held.process, sessionRegistry.running(process) { return true }
        return Self.trackerHolder(held.id).map(trackerLive) ?? false
    }

    /// The workflow that applies to `project` now: its own file, the
    /// owner's, or the standard in the language the app speaks, which is
    /// read here, on the actor, before the files are. Read anew on every
    /// call through the daemon's one source, so an edit applies at once.
    func trackerWorkflow(project: String) -> TrackerWorkflowChoice {
        let language = resolvedLanguage()
        return trackerWorkflowSource().choose(project: URL(fileURLWithPath: project), language: language)
    }

    /// The daemon's one source of workflows (coupling after the archive,
    /// ruling 10), made on first use; the owner's file is `workflow.md` in
    /// the helper's folder.
    func trackerWorkflowSource() -> TrackerWorkflowSource {
        if let made = trackerState.workflowSource { return made }
        let source = TrackerWorkflowSource(userFile: baseDirectory.appendingPathComponent("workflow.md"))
        trackerState.workflowSource = source
        return source
    }

    /// The folder the caller works in: its session's, or its own when it is in
    /// none; nil when the helper cannot place it or the kernel gave no folder.
    /// With it, whether it is only the folder of a process under
    /// Codex's shared server (`CallerSession.Place.threadServer`): a thread
    /// no window and no row shows, whose own folder the helper does not know.
    /// The server's folder may be any project's.
    func callerFolderPlace(_ context: RequestContext) async throws -> (path: String, ofThreadServer: Bool)? {
        guard let caller = context.callerIdentity,
              let (place, processes) = try await placeOfCaller(context) else { return nil }
        if place == .unsettled { throw LiveHelperDaemonError.sessionUnsettled }
        if case let .session(found) = place,
           let folder = sessionRegistry.sessionsAndShape().shape.folder(of: found.rootIdentity, among: processes) {
            return (folder, false)
        }
        guard let folder = processes.first(where: { $0.identity == caller })?.cwd else { return nil }
        return (folder, place == .threadServer)
    }

    /// The answer where there is no tracker, with the project's routines when
    /// it has some, live or closed: they need none (task 616).
    private static func noTrackerAnswer(project: String?, routines index: TrackerIndex? = nil) -> HelperRouteResponse {
        var payload: [String: JSONValue] = [
            "project": project.map(JSONValue.string) ?? .null,
            "exists": .bool(false),
            "notes": .null,
        ]
        if let index {
            let closed = index.routineArchive?.rows.count ?? 0
            if !index.routines.live.isEmpty || closed > 0 {
                payload["routines"] = .array(index.routines.sorted.map(routineRow))
                payload["routines_closed"] = .number(Double(closed))
            }
        }
        return HelperRouteResponse(type: "tracker_overview", payload: payload)
    }

    /// One line of the list an agent reads, with the mode the item works in
    /// by [index]: a task of an epic, the epic's.
    static func compact(_ item: TrackerItem, in index: TrackerIndex, choice: TrackerWorkflowChoice?) -> JSONValue {
        var fields: [String: JSONValue] = [
            "number": .number(Double(item.number)),
            "title": .string(item.title),
            "status": item.status.map { .string($0.rawValue) } ?? .null,
            "epic": item.epic.map { .number(Double($0)) } ?? .null,
            "is_epic": .bool(item.isEpic),
            "is_release": .bool(item.isRelease),
            "closed": item.closed.map(JSONValue.string) ?? .null,
            "session": item.session.map(JSONValue.string) ?? .null,
            "mode": .string(workingMode(of: item, in: index).rawValue),
        ]
        // Only where there are some: a list without tags reads as it did.
        if !item.tags.isEmpty { fields["tags"] = .array(item.tags.map(JSONValue.string)) }
        if let type = item.type { fields["type"] = .string(type.rawValue) }
        // What a waiting task waits on (task 135).
        if !item.waits.isEmpty { fields["waits"] = .array(item.waits.map { .number(Double($0)) }) }
        // A periodic task's own status, where a task's is null (task 84).
        if let routine = item.routine {
            fields["is_routine"] = .bool(true)
            fields["routine_status"] = .string(routine.status.rawValue)
        }
        if let origin = item.routineOrigin { fields["routine"] = .string(origin.value) }
        // The fields of its type it has values of (task 425), with [choice].
        if let choice { fields.merge(sessionFields(item.fields, ofEpic: item.isEpic, type: item.type, in: choice)) { $1 } }
        return .object(fields)
    }

    /// The fields an archive's row is searched by (task 492): its type's, an
    /// epic's own.
    static func archivedFields(in choice: TrackerWorkflowChoice) -> (TrackerArchiveRow) -> [TrackerTypeField] {
        { TrackerDesk.declaredFields(ofEpic: $0.kind == .epic, type: $0.type, in: choice) ?? [] }
    }

    /// The values of the fields of a task of [type] in [choice], or of an
    /// epic ([ofEpic]), its header has, [raw], as a session reads them (task 425): `fields`, a value of
    /// `choices` a list of keys and of the others a string, and
    /// `field_problems`, why a value does not do, which `fields` carries as
    /// written; each left out with none. A field the type does not declare
    /// is not shown.
    static func sessionFields(
        _ raw: [String: String], ofEpic: Bool, type: TrackerTaskType?, in choice: TrackerWorkflowChoice
    ) -> [String: JSONValue] {
        guard !raw.isEmpty, let declared = TrackerDesk.declaredFields(ofEpic: ofEpic, type: type, in: choice)
        else { return [:] }
        var fields: [String: JSONValue] = [:]
        var problems: [String: JSONValue] = [:]
        for field in declared {
            guard let value = raw[field.key] else { continue }
            switch field.reading(value) {
            case .value(.null): continue
            case .value(let read): fields[field.key] = read
            case .problem(let written, let why):
                fields[field.key] = .string(written)
                problems[field.key] = .string(why.message)
            }
        }
        var out: [String: JSONValue] = [:]
        if !fields.isEmpty { out["fields"] = .object(fields) }
        if !problems.isEmpty { out["field_problems"] = .object(problems) }
        return out
    }

    /// A session's answer about [item] with its fields as it reads them
    /// (`sessionFields`), not the raw lines its `item` carries.
    static func mergeSessionFields(
        of item: TrackerItem, in choice: TrackerWorkflowChoice, into payload: inout [String: JSONValue]
    ) {
        if case var .object(object)? = payload["item"] {
            object["fields"] = nil
            payload["item"] = .object(object)
        }
        payload.merge(sessionFields(item.fields, ofEpic: item.isEpic, type: item.type, in: choice)) { $1 }
    }

    /// A row of the archive as a session's search reads it: the index's
    /// keys, its fields as `sessionFields` reads them (task 425).
    static func sessionArchiveRow(_ row: TrackerArchiveRow, choice: TrackerWorkflowChoice) -> JSONValue {
        guard case var .object(object) = archiveRowObject(row) else { return archiveRowObject(row) }
        object["fields"] = nil
        object.merge(sessionFields(row.fields, ofEpic: row.kind == .epic, type: row.type, in: choice)) { $1 }
        return .object(object)
    }

    /// An item as the window's answers carry it: always with `session` (null
    /// when nobody holds it) and `mode`, which the codec leaves out of a nil.
    /// [mode], when given, stands for the item's own: the one it works in.
    private static func itemObject(_ item: TrackerItem, mode: TrackerMode? = nil) throws -> [String: JSONValue] {
        var fields = try ProtocolCodec.encodeDomain(item)
        // The window's list alone carries it (`trackerAnswer`): a session
        // has no use for it, nor an answer about one item.
        fields["stamp"] = nil
        fields["session"] = item.session.map(JSONValue.string) ?? .null
        fields["mode"] = .string((mode ?? item.mode).rawValue)
        // Every release a task is in (task 420), beside its first.
        if !item.releases.isEmpty { fields["releases"] = .array(item.releases.map { .number(Double($0)) }) }
        // A task's field lines raw (task 425), keys as written: the codec's
        // snake case is for the names of its own keys. None, no key.
        fields["fields"] = item.fields.isEmpty ? nil : .object(item.fields.mapValues(JSONValue.string))
        return fields
    }

    /// What a session's answer says of [item]'s stages by the workflow
    /// [choice]: `stages`, its cycle's stages each with its `state`;
    /// `stage`, the key it is on or null; `workflow`, where the workflow
    /// comes from. With [texts], also `stage_text`, the text of the stage it
    /// is on (null on a stage the cycle lacks), and, on no stage yet,
    /// `first_thing`: what the session reads before it chooses its first
    /// stage with set_stage. On a stage the cycle lacks (the file changed
    /// mid-work) `first_thing` says so first: the holder sets any stage of
    /// the new cycle (the design's "Файл сменили посреди работы"). A stage before the current one is passed when
    /// the item entered it, skipped when it was passed over and missed when
    /// neither (added to the file since); on a stage the cycle lacks, one
    /// skipped is still skipped, the ones entered are passed and the rest
    /// ahead. The stage a closed item
    /// closed on is passed when it is done (an epic or a release closed)
    /// and ahead when it is dropped. An archived item passes [went], the
    /// cycle its row keeps, when it has one: the stages it went by, which the
    /// window draws too, whatever the workflow or its type says today.
    /// A task goes by its type's cycle (task 424): with the texts its
    /// `first_thing` has the type's intro after the workflow's through an
    /// empty line, and one whose type gives no cycle has no stages and
    /// `type_problem`, the words its stages are refused with
    /// (`tracker_type_unknown`).
    static func stageFields(
        of item: TrackerItem, by choice: TrackerWorkflowChoice, texts: Bool = true,
        went: [TrackerArchiveStage]? = nil
    ) -> [String: JSONValue] {
        // A periodic task goes by no stages (task 84): nothing calls its
        // run to set_stage.
        if item.isRoutine { return [:] }
        // A task's by its type: the stages and the texts it goes by (task 104).
        let cycle = went.map(Self.cycle(of:)) ?? TrackerDesk.cycle(of: item, in: choice)
        let current = item.stage.flatMap { TrackerStageRules.isKey($0) ? $0 : nil }
        let at = current.flatMap { cycle?.index(of: $0) }
        let entered = Set(item.entered), skipped = Set(item.skipped)
        // A closed item has no current stage: the one it closed on is passed
        // when it is done — an epic or a release closed, which has no status
        // but its `closed`, as the archive reads it — and ahead when it is
        // dropped (task 122), as the window's strip draws it. A deferred
        // one's is ahead too, till it is back in the plan (task 508).
        let done = item.isEpic || item.isRelease ? item.closed != nil : item.status == .done
        let stages: [JSONValue] = (cycle?.stages ?? []).enumerated().map { place, stage in
            let state: String
            if stage.id == current {
                let still = item.status == .dropped || item.status == .deferred
                state = done ? "passed" : still ? "ahead" : "current"
            } else if skipped.contains(stage.id) {
                state = "skipped"
            } else if let at, place < at {
                state = entered.contains(stage.id) ? "passed" : "missed"
            } else if at == nil, current != nil, entered.contains(stage.id) {
                state = "passed"
            } else {
                state = "ahead"
            }
            var marks = stageMarks(stage)
            marks["state"] = .string(state)
            // The counts of the stage the task stands on or stopped at
            // (task 72).
            if let limits = item.limits, limits.stage == stage.id {
                marks["round"] = .number(Double(limits.round))
                marks["worked"] = .number(Double(limits.worked))
                if let reviewed = limits.reviewed { marks["reviewed"] = .number(Double(reviewed)) }
                if let over = limits.over { marks["over"] = .string(over) }
            }
            return .object(marks)
        }
        var fields: [String: JSONValue] = [
            "stages": .array(stages),
            "stage": current.map(JSONValue.string) ?? .null,
            "workflow": .string(choice.origin.rawValue),
        ]
        guard texts else { return fields }
        let text = current.flatMap { cycle?.stage($0)?.text }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        fields["stage_text"] = text.map(JSONValue.string) ?? .null
        let kind = TrackerDesk.kind(of: item)
        // A task with no cycle says why, in the words its stages are
        // refused with (task 424).
        if kind == .task, went == nil, cycle == nil {
            fields["type_problem"] = .string(
                TrackerDesk.typeUnknown(item.number, type: item.type, in: choice).routeFailureMessage)
        }
        // The intro of the task's type after the workflow's (task 424).
        let common = choice.workflow.firstThing.trimmingCharacters(in: .whitespacesAndNewlines)
        let intro =
            kind == .task
            ? (TrackerDesk.typeChoice(of: item.type, in: choice)?.intro ?? "").trimmingCharacters(
                in: .whitespacesAndNewlines) : ""
        let first = [common, intro].filter { !$0.isEmpty }.joined(separator: "\n\n")
        if let current, at == nil {
            fields["first_thing"] = .string(
                "Stage \(current) is no longer in the workflow: set_stage onto any of its stages, "
                    + "then go by its rules.\n\n" + first)
        } else if current == nil {
            fields["first_thing"] = .string(first)
        }
        return fields
    }

    /// The stages an archive row keeps, as a cycle without texts.
    static func cycle(of went: [TrackerArchiveStage]) -> TrackerCycle {
        TrackerCycle(
            stages: went.map {
                TrackerStage(
                    id: $0.id, name: $0.name, gate: $0.gate, optional: $0.optional,
                    gateOnEntry: $0.gateOnEntry, text: "", line: 0)
            },
            events: [:])
    }

    /// What the window's answer about [view] says of its stages:
    /// `stageFields` without the texts, and `skip_reasons`, the latest
    /// reason the feed gives for each stage it skips now, by key. A stage
    /// skipped again after a step back has the reason of the latest skip.
    static func windowStageFields(
        of view: TrackerTaskView, by choice: TrackerWorkflowChoice, went: [TrackerArchiveStage]? = nil,
        zone: TimeZone = .current
    ) -> [String: JSONValue] {
        var fields = stageFields(of: view.item, by: choice, texts: false, went: went)
        let skipped = Set(view.item.skipped)
        var reasons: [String: JSONValue] = [:]
        var skippers: [String: JSONValue] = [:]
        for entry in view.entries {
            guard let (key, reason) = skipReason(entry), skipped.contains(key) else { continue }
            reasons[key] = .string(reason)
            // Who skipped it and when, for the card of a stage (task 322).
            var by: [String: JSONValue] = [:]
            if let name = skipper(entry) { by["by"] = .string(name) }
            if let at = TrackerFormat.moment(entry.at, zone: zone) { by["at"] = .string(isoMoment(at)) }
            skippers[key] = .object(by)
        }
        // Built by hand, as `aliases`: the keys are the workflow's.
        fields["skip_reasons"] = .object(reasons)
        fields["skip_by"] = .object(skippers)
        return fields
    }

    /// The name of the session that wrote a note of a skip ([skipReason]):
    /// all between `by ` and the first `: ` after it; nil for any other
    /// entry.
    static func skipper(_ entry: TrackerEntry) -> String? {
        guard skipReason(entry) != nil else { return nil }
        let text = entry.text.trimmingCharacters(in: .newlines)
        for by in [" skipped as accepted before by ", " skipped by "] {
            guard let start = text.range(of: by),
                let colon = text[start.upperBound...].range(of: ": ")
            else { continue }
            let name = text[start.upperBound..<colon.lowerBound]
            let word = " on the owner's word"
            return String(name.hasSuffix(word) ? name.dropLast(word.count) : name)
        }
        return nil
    }

    /// The stage and the reason of a note `stage <key> skipped by <name>:
    /// <reason>`, or `stage <key> skipped as accepted before by <name>:
    /// <reason>` (task 188), as the desk writes one on a skip; nil for any
    /// other entry. The key is read first, up to its space. The reason is all
    /// after the first `: ` that follows the name, which has none of its own
    /// (`TrackerAgent.name`) and stands before the reason.
    static func skipReason(_ entry: TrackerEntry) -> (key: String, reason: String)? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.trimmingCharacters(in: .newlines)
        let head = "stage "
        guard text.hasPrefix(head) else { return nil }
        let rest = text.dropFirst(head.count)
        guard let space = rest.firstIndex(of: " ") else { return nil }
        let key = String(rest[..<space])
        let tail = rest[space...]
        guard TrackerStageRules.isKey(key),
            let by = [" skipped by ", " skipped as accepted before by "].first(where: { tail.hasPrefix($0) }),
            let colon = tail.dropFirst(by.count).range(of: ": ")
        else { return nil }
        return (key, String(tail[colon.upperBound...]))
    }

    /// The mode [item] works in by [index]: a task of an epic works in the
    /// epic's, whatever its own header says (the model's Mode).
    static func workingMode(of item: TrackerItem, in index: TrackerIndex) -> TrackerMode {
        guard !item.isEpic, let epic = item.epic, let lead = index.item(epic) else { return item.mode }
        return lead.mode
    }

    /// [task] as the answers about one item carry it; [mode], when given,
    /// is the mode the window shows, the one it works in.
    static func taskAnswer(_ task: TrackerTaskView, mode: TrackerMode? = nil) throws -> HelperRouteResponse {
        HelperRouteResponse(type: "tracker_task", payload: [
            "item": .object(try itemObject(task.item, mode: mode)),
            "session": task.item.session.map(JSONValue.string) ?? .null,
            "mode": .string((mode ?? task.item.mode).rawValue),
            "folder": .string(task.folder),
            "body": .string(task.body),
            "entries": .array(task.entries.enumerated().map { place, entry in
                var fields: [String: JSONValue] = [
                    "at": .string(entry.at), "author": .string(entry.author), "text": .string(entry.text),
                ]
                // Only where it is so: an answer without edits stays as it was.
                if task.edited.contains(place) { fields["edited"] = .bool(true) }
                // Another session's words (task 252), drawn as theirs.
                if task.foreign.contains(place) { fields["foreign"] = .bool(true) }
                // The owner's words to the session (task 447): not shown, or
                // shown till it answers, and whether it has read them.
                if task.typed.contains(place) { fields["typed"] = .bool(true) }
                if task.sent.contains(place) { fields["sent"] = .bool(true) }
                if task.seen.contains(place) { fields["seen"] = .bool(true) }
                return .object(fields)
            }),
            "files": .array(task.files.map(JSONValue.string)),
            "read": .number(Double(task.read)),
        ])
    }

    /// The owner's comments on the changes of [view] for the window (task
    /// 382): `line_comments`, the file as it is, and the entries of the
    /// packets named by `packet`, without the words, which the window draws
    /// of the file. While the file cannot be read, `line_comments_unread`,
    /// and the entries keep them.
    static func addLineComments(of view: TrackerTaskView, to payload: inout [String: JSONValue]) {
        if view.commentsUnread { payload["line_comments_unread"] = .bool(true) }
        guard let comments = view.comments else { return }
        payload["line_comments"] = comments.json
        guard let packets = view.doc?.packets, case var .array(entries)? = payload["entries"] else { return }
        for (place, packet) in packets
        where entries.indices.contains(place) && comments.packets.contains(where: { $0.number == packet }) {
            guard case var .object(entry) = entries[place] else { continue }
            entry["packet"] = .number(Double(packet))
            entry["text"] = .string("")
            entries[place] = .object(entry)
        }
        payload["entries"] = .array(entries)
    }

    /// The owner's open comments on the changes of [view] for a session (task
    /// 382): `line_comments`, those waiting for an answer first, each with
    /// its last packet, its place, the owner's words and the last answer, and
    /// `more`, how many did not fit. The code is in the packets' entries.
    static func addOpenComments(of view: TrackerTaskView, to payload: inout [String: JSONValue]) {
        if view.commentsUnread { payload["line_comments_unread"] = .bool(true) }
        let open = (view.comments?.comments ?? []).filter { !$0.closed }
        guard !open.isEmpty else { return }
        var room = TrackerLineComments.longestEntry
        var said: [JSONValue] = []
        for comment in open.filter(\.isDue) + open.filter({ !$0.isDue }) {
            var fields: [String: JSONValue] = [
                "comment": .number(Double(comment.number)), "packet": .number(Double(comment.asked)),
                "file": .string(comment.place.file), "lines": .string(comment.place.linesSaid),
                "words": .string(comment.words()), "answered": .bool(comment.isAnswered),
            ]
            if let last = comment.thread.last(where: { $0.answer != nil }), let answer = last.answer {
                fields["answer"] = .object([
                    "fixed": .bool(answer.fixed), "text": .string(last.text), "by": .string(answer.by),
                ])
            }
            let object = JSONValue.object(fields)
            room -= (try? JSONEncoder().encode(object).count) ?? 0
            guard room >= 0 else { break }
            said.append(object)
        }
        var fields: [String: JSONValue] = ["comments": .array(said)]
        if said.count < open.count { fields["more"] = .number(Double(open.count - said.count)) }
        payload["line_comments"] = .object(fields)
    }

    /// `line_comments` without the code of its comments, of the closed ones
    /// alone while [open] keep it: what a long answer goes without.
    private static func cuttingCode(_ value: JSONValue, keepingOpen open: Bool) -> JSONValue {
        guard case var .object(file) = value, case let .array(comments)? = file["comments"] else { return value }
        file["comments"] = .array(comments.map { comment in
            guard case var .object(fields) = comment, !open || fields["closed"] == .bool(true),
                  case var .object(place)? = fields["place"], place["code"] != nil
            else { return comment }
            place["code"] = nil
            fields["place"] = .object(place)
            fields["code_cut"] = .bool(true)
            return .object(fields)
        })
        return .object(file)
    }

    /// Sets [TrackerState.beforeOwnersChange]; for tests.
    func setBeforeOwnersChange(_ step: (@Sendable () async -> Void)?) {
        trackerState.beforeOwnersChange = step
    }

    /// Sets [TrackerState.archivedShow]; for tests.
    func setArchivedShow(_ show: (@Sendable (HistoryRoot, String, HistoryPath) -> TrackerHistory.Shown)?) {
        trackerState.archivedShow = show
    }

    /// Sets [TrackerState.epicSorted]; for tests.
    func setEpicSorted(_ sorted: (@Sendable () -> Void)?) {
        trackerState.epicSorted = sorted
    }

    /// Sets [TrackerState.afterRegistryReplace]; for tests.
    func setAfterRegistryReplace(_ step: (@Sendable () async -> Void)?) {
        trackerState.afterRegistryReplace = step
    }

    /// Sets [TrackerState.beforeAgentWrite]; for tests.
    func setBeforeAgentWrite(_ step: (@Sendable () async -> Void)?) {
        trackerState.beforeAgentWrite = step
    }

    /// Sets [TrackerState.afterOfferedTask]; for tests.
    func setAfterOfferedTask(_ step: (@Sendable () async -> Void)?) {
        trackerState.afterOfferedTask = step
    }

    func trackerChange(
        project: String, change: TrackerChange, delivered: Bool = true, typing: LeaseHolder? = nil,
        typingProcess: ProcessIdentity? = nil, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let deskProject = await desk.index().project
        // One decision of an offer at a time: a second press on the same
        // offer while the first makes another project's task and writes the
        // decision is refused as decided, and never makes a second task
        // there (codex review of task 167, P3-2).
        let deciding: TrackerOfferKey?
        if let (number, offer, _) = Self.decided(by: change) {
            let key = TrackerOfferKey(project: deskProject, number: number, offer: offer)
            guard trackerState.decidingOffers.insert(key).inserted else {
                throw TrackerRefusal.offerDecided(number, offer)
            }
            deciding = key
        } else {
            deciding = nil
        }
        defer { if let deciding { trackerState.decidingOffers.remove(deciding) } }
        await trackerState.beforeOwnersChange?()
        // "A task for later" of an offer into another project: the task is
        // made there first, and the decision here names it, so that a
        // decision never names a task that is not there (task 167).
        var change = change
        // The window names a removed row's process by the row's start, kept
        // to the millisecond: the session's own process, as the registry
        // has it, is the one the desk compares (task 179).
        if case let .releaseHolder(holder, process?) = change {
            change = .releaseHolder(
                holder: holder, process: Self.rowProcess(process, among: sessionRegistry.sessions()))
        }
        // The entry names the part of the work each comment is on.
        if case let .lineComments(number, packet, returning, _, workflow, to) = change {
            change = .lineComments(
                number: number, packet: packet, returning: returning,
                starts: await changeStarts(of: number, project: deskProject), workflow: workflow, to: to)
        }
        // Its new work starts from the main branch of its own repository.
        if case let .reopen(number, _) = change {
            change = .reopen(number: number, tip: await mainTip(number, named: nil, project: deskProject))
        }
        var madeElsewhere: (task: Int, project: String)?
        if case let .decideOffer(number, offer, .task, nil, nil, _) = change {
            let found = try await desk.openOffer(number: number, offer: offer)
            if let into = found.project {
                let made = try await makeOfferedTask(found, of: number, from: deskProject, into: into)
                madeElsewhere = made
                change = .decideOffer(
                    number: number, offer: offer, decision: .task, task: made.task, project: made.project)
                await trackerState.afterOfferedTask?()
            }
        }
        // The index before the change, read in the turn of the desk that
        // makes it: a release or an open lets the holder go, and the note is
        // still for it. Read apart, a session that took the item between the
        // two never heard of the change (tool/delivery_model, world desk).
        let (before, outcome, events, standing) = await desk.attempting(
            Self.sending(withTrackerWorkflow(change, project: deskProject), typing: typing))
        let answered = await Self.answerSaid(by: change, on: desk)
        let retitle = await Self.titleAsked(by: change, on: desk)
        let sentAgain = await Self.changesWhatWasSent(change, on: desk)
        let applied: (index: TrackerIndex, revision: Int, archived: TrackerArchived?)
        do {
            applied = try outcome.get()
        } catch {
            // A change git did not commit stands on the disk: its events are
            // told all the same, and so is a move.
            let endings = await noteEndings(before: before, after: standing)
            tellTrackerEvents(adding(endings, to: events).events)
            if case let .place(number, _, _) = change {
                tellTrackerMove(of: number, before: before, after: standing)
            }
            // So is a deleted session's release: the leads hear of the
            // tasks it let go (codex review of task 193, round 2).
            if case let .releaseHolder(holder, _) = change {
                tellTheLeads(ofTasksReleasedFrom: holder, before: before, after: standing)
            }
            // And a deletion: its folder is gone, and the owner cannot press
            // it again (the review of task 486).
            if case let .remove(number, withTasks, _) = change,
               before.item(number) != nil, standing.item(number) == nil {
                if let note = trackerNote(
                    for: change, before: before, after: standing, archived: nil, typing: typing) {
                    tellTracker(note.holder, note.text, process: note.process, about: number)
                }
                if withTasks {
                    tellTheHolders(
                        ofTasksRemovedWith: number, before: before,
                        lead: trackerRecipient(of: number, in: before, typing: typing))
                }
            }
            if let madeElsewhere, case let .decideOffer(number, offer, _, _, _, _) = change {
                await noteUndecidedOffer(
                    offer, of: number, in: deskProject, madeElsewhere, desk: desk, because: error)
            }
            // A decision that stands on the disk all the same is decided: a
            // press again is refused as decided, and the window, refused,
            // typed nothing. The holder hears of it here, once (codex review
            // of task 167, round 2, P2-4; every decision since task 181).
            if let (number, offer, decision) = Self.decided(by: change),
               Self.offerState(offer, of: number, in: before) != decision,
               Self.offerState(offer, of: number, in: standing) == decision,
               let note = trackerNote(
                   for: change, before: before, after: standing, archived: nil, typing: typing,
                   answered: answered, sentAgain: sentAgain) {
                tellTracker(note.holder, note.text, process: note.process, about: Self.noteNumber(of: change))
            }
            // So are comments sent, which the window finds there and takes
            // for sent (task 382): they part the work, and the holder hears.
            if case let .lineComments(number, sent, _, _, _, _) = change,
               before.item(number)?.stamp != standing.item(number)?.stamp,
               let packet = (try? await desk.task(number))?.comments?.packet(sent.id)?.number {
                await keepChanges(
                    Self.changeSteps(before: before, after: standing, change: change, packet: packet), before: before,
                    after: standing, desk: desk)
                if let note = trackerNote(
                    for: change, before: before, after: standing, archived: nil, typing: typing) {
                    tellTracker(note.holder, note.text, process: note.process, about: Self.noteNumber(of: change))
                }
            }
            throw error
        }
        let (index, revision, archived) = applied
        // The documents of a handing over the owner's answer made stale
        // (task 435), which the note asks the session to hand over again.
        let staleFiles: [String]? =
            if case let .answerQuestion(number, _, _, _) = change { await desk.staleHandoverFiles(number) } else { nil }
        // Before the holder hears of it and goes on (task 452).
        noteHeldTasks(before: before, after: index)
        let endings = await noteEndings(before: before, after: index)
        var packet: Int?
        if case let .lineComments(number, sent, _, _, _, _) = change {
            packet = (try? await desk.task(number))?.comments?.packet(sent.id)?.number
        }
        await keepChanges(
            Self.changeSteps(before: before, after: index, change: change, packet: packet), before: before,
            after: index, desk: desk)
        forgetAnswersDue(before: before, after: index)
        // Taken back, the words want no answer (task 447), nor does a comment
        // on the changes the owner closed (task 382).
        let withdrawn: Int? =
            switch change {
            case let .deleteEntry(number, _, _, _), let .closeLineComment(number, _, true): number
            default: nil
            }
        if let number = withdrawn, let item = index.item(number),
           let holder = trackerOwnSession(of: number, in: index).flatMap({ Self.trackerHolder($0.id) }),
           let view = try? await desk.task(number), let doc = view.doc,
           !wantsAnswer(view.seen, of: doc, comments: view.comments, project: index.project) {
            paidTheFeed(Self.answerDue(item), holder: holder)
        }
        // At once, not when the feed hears it: the window that made the change
        // reads the snapshot next.
        await noteTrackerRevision(project: index.project, revision: revision)
        await noteRoutineOwnersChange(change, desk: desk, project: index.project)
        // The events of the stages, each for the live holder it names: the
        // answer gives them to the window to print into the holder's
        // console, and the helper tells the ones the window does not say it
        // printed. One that names nobody is in the item's feed already.
        // A session whose last work it closed hears in the same words that it
        // ends, and one whose task goes by no stages hears it as an event too
        // (task 530).
        let (told, shown) = holdTrackerEvents(
            adding(endings, to: events).events, project: Self.trackerProject(of: project) ?? index.project)
        // After the change took (a change the desk did not apply leaves the
        // index as it was), and only for words the window does not type into
        // the session's console itself. The window names the session it is
        // to type them into (`typing`), live as it has its console; when the
        // helper knows another to hear them — the holder the window saw no
        // row of — the note goes to that one, and the answer names it for
        // the window to type nothing. An item whose holder heard an event of
        // the change hears no note of it besides (coupling after the
        // archive, ruling 19).
        var note =
            index == before
            ? nil
            : trackerNote(
                for: change, before: before, after: index, archived: archived, typing: typing, answered: answered,
                sentAgain: sentAgain, staleFiles: staleFiles, retitle: retitle)
        // The console's session is the holder by `heldBy`: another running
        // process under its id is not (task 179). When it is, the note is
        // for the console's process.
        let registry = sessionRegistry
        let typedToTheHolder = note.map { note in
            typing.map { typing in
                heldBy(
                    (id: note.holder, process: note.process), caller: (id: typing, process: typingProcess),
                    running: { registry.running($0) })
            } ?? false
        } ?? false
        if typedToTheHolder, let process = typingProcess { note?.process = process }
        let elsewhere = typing != nil && note != nil && !typedToTheHolder
        // A decision the window names no console for went untyped: a window
        // from before it was typed sends it so, with nothing said of
        // delivery, and the holder would hear of it nowhere (codex review of
        // task 167, round 2, P2-3; every decision since task 181).
        // Nor does the window type of a question gone with its entry (task
        // 267).
        let untypedDecision: Bool
        if case .deleteEntry = change {
            untypedDecision = true
        } else {
            untypedDecision = Self.isDecision(change) && typing == nil
        }
        var noted = false
        var refused: LeaseHolder?
        var word: JSONValue?
        if !delivered || elsewhere || untypedDecision, !Self.toldOfItself(change, told), let note {
            noted = tellTracker(note.holder, note.text, process: note.process, about: Self.noteNumber(of: change))
            // The id the box was asked for, as the window knows its console
            // (codex review of task 181, round 6).
            if !noted { refused = note.holder }
        } else if typing != nil, !Self.toldOfItself(change, told), let note {
            // The window types the words into the holder's console: the
            // note is held until it says they went with Enter or did not,
            // and goes when it says nothing (tasks 178 and 180; the model's
            // `held`, tool/delivery_model).
            word = holdTrackerWord(
                note.text, for: note.holder, process: note.process, project: Self.trackerProject(of: project) ?? index.project)
        }
        // A comment on an epic that names a task of it another session
        // holds counts for that task: its holder reads it in the epic. One
        // naming none counts for the epic's one task on review, as the desk
        // addressed it: not while the epic waits where the owner's words
        // pass it too (task 213).
        switch change {
        case let .place(number, _, _):
            // The window types nothing of a move: the helper tells the
            // holder and the leads of both epics (task 106).
            tellTrackerMove(of: number, before: before, after: index)
        case .setStatus(let number, .deferred, _, _):
            tellTheLead(ofDeferred: number, before: before, after: index, typing: typing)
        case let .comment(number, text, _, _, _, _), let .reply(number, text, _, _, _, _, _, _, _):
            if index != before, index.item(number)?.isEpic == true {
                let workflow = trackerWorkflow(project: index.project)
                let names = trackerMentions(in: index.project)()
                let named = TrackerDesk.ownersNamedTasks(in: text, by: names)
                let at = await Self.lastSaid(in: number, on: desk)
                let open = index.items.filter { $0.epic == number && $0.closed == nil }
                for task in open where named.contains(task.number) {
                    tellTheHolder(of: task, named: "in a comment on epic \(number)", at: at, in: index)
                }
                // A line naming no task is said to it, though another
                // names one (task 170, the codex review, round 4).
                if !TrackerDesk.everyLineNamesATask(text, by: names), let epic = before.item(number),
                   let one = TrackerDesk.epicAddressee(
                       of: epic, in: before.items, workflow: workflow, text: text, language: trackerLanguage()(),
                       by: names),
                   one != number,
                   let task = index.item(one) {
                    tellTheHolder(of: task, saidTo: "in a comment on epic \(number)", at: at, in: index)
                }
            }
        case let .releaseHolder(holder, _):
            // The session the owner deleted hears nothing: it is gone. The
            // live lead of an epic whose task it held hears the task is
            // free, as of a task the owner took back.
            tellTheLeads(ofTasksReleasedFrom: holder, before: before, after: index)
        case .remove(let number, withTasks: true, _):
            tellTheHolders(
                ofTasksRemovedWith: number, before: before,
                lead: trackerRecipient(of: number, in: before, typing: typing))
        default:
            break
        }
        var payload = Self.trackerAnswer(
            index, revision: revision, workflow: trackerWorkflow(project: index.project),
            language: trackerLanguage()()
        ).payload
        if !shown.isEmpty { payload["events"] = .array(shown) }
        if let word { payload["word"] = word }
        // A decision's note the box would not take is named to nobody: the
        // window then types it where it can (codex review of task 181,
        // round 4).
        let decision = Self.isDecision(change)
        if elsewhere, noted || !decision, case let .session(vendor, sessionID)? = note?.holder {
            payload["recipient"] = .string("\(vendor.rawValue) \(sessionID)")
        }
        // Whether a decision's holder got its note: one the helper knows
        // nobody to give it to, the window types into the holder it sees,
        // a session the helper has not heard of yet (codex review of task
        // 181, round 3).
        if decision { payload["noted"] = .bool(noted) }
        // A press on a proposed title is done: nobody is to hear of it, the
        // window's own typing included (task 669).
        // Their own words go to the holder with the title they answer.
        if Self.isQuiet(change, retitle: retitle) {
            payload["quiet"] = .bool(true)
        } else if let retitle {
            payload["retitle_from"] = .string(retitle.from)
        }
        // The holder a decision's note was for when the box would not take
        // it: the window types it into that one's console, not one of its
        // own choosing (codex review of task 181, round 5).
        if decision, case let .session(vendor, sessionID)? = refused {
            payload["note_for"] = .string("\(vendor.rawValue) \(sessionID)")
        }
        // The number the new task, epic or release got, as `.last-number`
        // has it now: «New release…» moves the task into it next, and a new
        // one's tab becomes its tab. A new routine's is its key (task 426).
        switch change {
        case .addTask, .addEpic, .newRelease:
            if let made = index.lastNumber { payload["made"] = .number(Double(made)) }
        case let .addRoutine(key, _, _, _):
            payload["made"] = .string(key)
        // The task the owner's "a task for later" made, and its project when
        // it is another one: the window opens its tab (task 167).
        case let .decideOffer(_, _, .task, task, other, _):
            if let made = task ?? index.lastNumber { payload["task"] = .number(Double(made)) }
            // The answer's `project` is the list's own; another project's
            // path goes by a key of its own.
            if let other { payload["task_project"] = .string(other) }
        default:
            break
        }
        // What went into the archive: the window keeps an open tab of it,
        // read from the archive now.
        if let rows = archived?.rows, !rows.isEmpty {
            payload["archived"] = .array(rows.map(\.number).sorted().map { .number(Double($0)) })
        }
        return HelperRouteResponse(type: "tracker", payload: payload)
    }

    /// The deferred task [offer] of item [number] of [project] makes in
    /// project [other], as `add_task {project}` of a session makes one there
    /// (task 93), its feed saying where it came from: its number, and that
    /// project's main checkout. A project gone or without a tracker since
    /// the offer is refused, and nothing is decided.
    private func makeOfferedTask(
        _ offer: TrackerOffer, of number: Int, from project: String, into other: String
    ) async throws -> (task: Int, project: String) {
        let target = try Self.anotherProject(other)
        if trackerState.desks[target] == nil, !TrackerScan.scan(project: target).exists {
            throw TrackerRefusal.noTrackerThere
        }
        let desk = try sessionTrackerDesk(project: target)
        let written = try await desk.applyingForAgent(
            .offeredTask(
                title: offer.title, body: offer.taskBody(trackerLanguage()()),
                note: .addedFromOffer(offer.number, of: number, project: project),
                workflow: trackerWorkflow(project: target)),
            number: nil)
        await noteTrackerRevision(project: written.index.project, revision: written.revision)
        // The decision names the task: a link from the first reading.
        await refreshTrackerDirectory([written.index.project])
        return (written.item.number, written.index.project)
    }

    /// Task [made] of another project, made of offer [offer] of item
    /// [number] of [project] whose decision [desk] then refused, hears so
    /// in its feed: `offer <N> of #<M> in <project> was not decided:
    /// <reason>`, and the owner sees the task stands without a decision
    /// naming it (codex review of task 167, P3-2). A decision git refused to
    /// commit stands on the disk and names the task: nothing is noted then.
    /// A note that cannot be written is logged, and the refusal goes on.
    private func noteUndecidedOffer(
        _ offer: Int, of number: Int, in project: String, _ made: (task: Int, project: String),
        desk: TrackerDesk, because error: Error
    ) async {
        if await desk.offerNames(number: number, offer: offer, task: made.task, project: made.project) { return }
        let reason = ((error as? HelperRouteFailure)?.routeFailureMessage ?? String(describing: error))
            .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        do {
            let there = try sessionTrackerDesk(project: made.project)
            let written = try await there.applying(
                .helperNote(
                    number: made.task,
                    note: .offerNotDecided(offer, of: number, project: project, reason: reason)))
            await noteTrackerRevision(project: written.index.project, revision: written.revision)
        } catch {
            TrackerDesk.log.error(
                "No note of an undecided offer in the task made of it: \(String(describing: error), privacy: .public)")
        }
    }

    /// Who is to hear of an item: its holder when live; for a task of an epic
    /// whose holder is gone or none, the epic's live lead; else nobody. The
    /// one rule the window's console delivery follows too. `typing`, the
    /// session the window types into, is live: the window has its console,
    /// where the registry may know nothing of it yet, as before the first
    /// cycle of a helper just started.
    func trackerRecipient(
        of number: Int, in index: TrackerIndex, typing: LeaseHolder? = nil
    ) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
        func live(_ item: TrackerItem?) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
            guard let value = item?.session, let holder = Self.trackerHolder(value),
                  holder == typing || trackerLive(holder) else { return nil }
            return (holder, item?.sessionProcess)
        }
        guard let item = index.item(number) else { return nil }
        if let holder = live(item) { return holder }
        guard !item.isEpic, let epic = item.epic else { return nil }
        return live(index.item(epic))
    }

    /// Tells the live lead of each epic whose task [holder] held that the
    /// task is free, the owner having deleted that session
    /// (`release_holder`, task 193): open to take, or on the owner's review
    /// still. A task the holder led no epic for, nobody hears of.
    func tellTheLeads(ofTasksReleasedFrom holder: String, before: TrackerIndex, after: TrackerIndex) {
        let key = TrackerDesk.holderKey(holder)
        for task in before.items
        where !task.isEpic && !task.isRelease && !task.duplicate && task.epic != nil
            && task.session.map(TrackerDesk.holderKey) == key {
            guard let now = after.item(task.number), now.session == nil,
                  let lead = trackerRecipient(of: task.number, in: after)
            else { continue }
            let state = now.status == .review
                ? "it waits on the owner's review still"
                : "it is open, take it with take_task to go on"
            tellTracker(
                lead.holder,
                "Saqlume: the owner deleted the session that held task \(now.number) \"\(now.title)\": \(state).",
                process: lead.process, about: now.number)
        }
    }

    /// Tells the live lead of an epic that the owner deferred task [number]
    /// of it another live session held: the holder heard it as any verdict,
    /// and the lead counts on the task no more (task 665). With no live
    /// holder the note of the change went to the lead (`trackerRecipient`).
    func tellTheLead(
        ofDeferred number: Int, before: TrackerIndex, after: TrackerIndex, typing: LeaseHolder?
    ) {
        guard let was = before.item(number), was.status != .deferred, let now = after.item(number),
              now.status == .deferred, let epic = was.epic,
              let holder = trackerRecipient(of: number, in: before, typing: typing),
              let lead = trackerRecipient(of: epic, in: after, typing: typing), lead.holder != holder.holder
        else { return }
        tellTracker(
            lead.holder, "Saqlume: the owner deferred task \(number) \"\(now.title)\".", process: lead.process,
            about: number)
    }

    /// Tells the live holders of the tasks of epic [number], which the owner
    /// deleted with them, each once and of its own tasks (task 486). Its
    /// [lead] heard of the epic whole, whatever task of it it held.
    func tellTheHolders(
        ofTasksRemovedWith number: Int, before: TrackerIndex,
        lead: (holder: LeaseHolder, process: ProcessIdentity?)?
    ) {
        guard let epic = before.item(number), epic.isEpic else { return }
        let held = before.items.compactMap {
            task -> (task: TrackerItem, by: (holder: LeaseHolder, process: ProcessIdentity?))? in
            guard task.epic == number, task.closed == nil, !task.duplicate, let value = task.session,
                  let holder = Self.trackerHolder(value), trackerLive(holder)
            else { return nil }
            return (task, (holder, task.sessionProcess))
        }
        for one in trackerHearers(held.map(\.by), mover: lead?.holder, moverProcess: lead?.process) {
            // Those whose holder is this one, by any id it goes by.
            let own = held.filter {
                trackerHearers([$0.by], mover: one.holder, moverProcess: one.process).isEmpty
            }.map(\.task)
            tellTracker(
                one.holder,
                "Saqlume: the owner deleted epic \(number) \"\(epic.title)\" with its tasks, "
                    + own.map { "task \($0.number) \"\($0.title)\"" }.joined(separator: ", ")
                    + " among them: stop working on \(own.count == 1 ? "it" : "them").",
                process: one.process, about: number)
        }
    }

    /// Tells of the owner's move of task [number] between [before] and
    /// [after] whoever `trackerMoveNotes` names.
    func tellTrackerMove(of number: Int, before: TrackerIndex, after: TrackerIndex) {
        for note in trackerMoveNotes(of: number, before: before, after: after, by: "the owner", mover: nil) {
            tellTracker(note.holder, note.text, process: note.process, about: number)
        }
    }

    /// Who is to hear that task [number] went from one epic to another
    /// between [before] and [after], and what [who] did: its live holder,
    /// the live lead of the epic it left and of the one it came into, each
    /// once and never [mover] (task 106). Nothing when its epic stayed: a
    /// task moved within its place changes no one's work.
    func trackerMoveNotes(
        of number: Int, before: TrackerIndex, after: TrackerIndex, by who: String, mover: LeaseHolder?,
        moverProcess: ProcessIdentity? = nil
    ) -> [(holder: LeaseHolder, text: String, process: ProcessIdentity?)] {
        guard let was = before.item(number), let now = after.item(number), !now.isEpic, was.epic != now.epic
        else { return [] }
        func live(_ item: TrackerItem?) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
            guard let value = item?.session, let holder = Self.trackerHolder(value), trackerLive(holder)
            else { return nil }
            return (holder, item?.sessionProcess)
        }
        func epic(_ epic: Int, in index: TrackerIndex) -> String {
            "epic \(epic) \"\(index.item(epic)?.title ?? "")\""
        }
        let way: String
        switch (was.epic, now.epic) {
        case let (from?, to?): way = "from \(epic(from, in: before)) into \(epic(to, in: after))"
        case let (nil, to?): way = "into \(epic(to, in: after))"
        case let (from?, nil): way = "out of \(epic(from, in: before))"
        case (nil, nil): return []
        }
        let text = "Saqlume: \(who) moved task \(number) \"\(now.title)\" \(way)."
        let leads = [live(now), was.epic.flatMap { live(before.item($0)) }, now.epic.flatMap { live(after.item($0)) }]
        return trackerHearers(leads.compactMap { $0 }, mover: mover, moverProcess: moverProcess).map {
            ($0.holder, text, $0.process)
        }
    }

    /// Who is to hear that a session [who] moved task [number] from the
    /// releases [from] into the releases [to], between [before] and [after]
    /// (task 419; several, task 420): the task's live holder and the live
    /// leads of each release it left or went into, each once and never
    /// [mover]. A done task in the archive has no holder.
    func trackerReleaseMoveNotes(
        of number: Int, from: [Int], to: [Int], before: TrackerIndex, after: TrackerIndex, by who: String,
        mover: LeaseHolder?, moverProcess: ProcessIdentity? = nil
    ) -> [(holder: LeaseHolder, text: String, process: ProcessIdentity?)] {
        let left = from.filter { !to.contains($0) }, went = to.filter { !from.contains($0) }
        guard !left.isEmpty || !went.isEmpty else { return [] }
        func live(_ item: TrackerItem?) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
            guard let value = item?.session, let holder = Self.trackerHolder(value), trackerLive(holder)
            else { return nil }
            return (holder, item?.sessionProcess)
        }
        func releases(_ numbers: [Int], in index: TrackerIndex) -> String {
            (numbers.count == 1 ? "release " : "releases ")
                + numbers.map { "\($0) \"\(index.item($0)?.title ?? "")\"" }.joined(separator: ", ")
        }
        let way: String
        switch (left.isEmpty, went.isEmpty) {
        case (false, false): way = "from \(releases(left, in: before)) into \(releases(went, in: after))"
        case (true, _): way = "into \(releases(went, in: after))"
        case (false, true): way = "out of \(releases(left, in: before))"
        }
        let title = after.item(number)?.title ?? after.archive?.row(number)?.title ?? ""
        let text = "Saqlume: \(who) moved task \(number) \"\(title)\" \(way)."
        let leads = [live(after.item(number))] + left.map { live(before.item($0)) } + went.map { live(after.item($0)) }
        return trackerHearers(leads.compactMap { $0 }, mover: mover, moverProcess: moverProcess).map {
            ($0.holder, text, $0.process)
        }
    }

    /// [leads] once each, but [mover]: by its process where both are known,
    /// else by any id it goes by, or another thread of its Codex window (as
    /// `heldElsewhere`).
    private func trackerHearers(
        _ leads: [(holder: LeaseHolder, process: ProcessIdentity?)], mover: LeaseHolder?,
        moverProcess: ProcessIdentity?
    ) -> [(holder: LeaseHolder, process: ProcessIdentity?)] {
        func one(
            _ lead: (holder: LeaseHolder, process: ProcessIdentity?), _ other: LeaseHolder,
            _ process: ProcessIdentity?
        ) -> Bool {
            // By their processes while both run: one written before the
            // conversation was resumed says nothing (`heldBy`).
            if let process, let own = lead.process, sessionRegistry.running(process), sessionRegistry.running(own) {
                return process == own
            }
            return oneSession(lead.holder, other)
        }
        var heard: [(holder: LeaseHolder, process: ProcessIdentity?)] = []
        for lead in leads {
            // The mover by its process, or by any id it goes by, or another
            // thread of its Codex window (as `heldElsewhere`).
            if let mover,
               one(lead, mover, moverProcess) || Self.onOneWindow(lead.holder, mover, in: sessionRegistry) {
                continue
            }
            if heard.contains(where: { one($0, lead.holder, lead.process) }) { continue }
            heard.append(lead)
        }
        return heard
    }

    /// Whether [one] and [other] are one session by two ids: one is going
    /// on as the other in the cycle under way. Either may be the old id: the
    /// tracker and the call follow a session at their own pace (codex review
    /// 2026-12-06, findings 2 and 3).
    func oneSession(_ one: LeaseHolder, _ other: LeaseHolder) -> Bool {
        Self.same(one, other) || Self.goesOn(one, to: other, in: sessionRegistry)
            || Self.goesOn(other, to: one, in: sessionRegistry)
    }

    /// [change] with the workflow that applies to [project] now, for the
    /// owner's changes that go by one and came without it: the stages and
    /// the texts of the events are the project's, not the standard's
    /// (coupling after the archive, ruling 20).
    /// How often the stages' clocks tick (task 72).
    static let stageClockStep: TimeInterval = 60

    /// A tick of the stages' clocks of every desk made (task 72), once a
    /// minute: the window's and those of sessions with no window alike. The
    /// time of a stage runs while its holder is busy (the design's Д1-б);
    /// a holder told its time ran out hears it here.
    func tickTrackerStageClocks() async {
        let now = dependencies.monotonicClock()
        if let last = trackerState.stageClock, now - last < Self.stageClockStep { return }
        trackerState.stageClock = now
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let busy = Self.busyHolders(sessions: sessions, shape: shape, rows: shared.snapshot()?.agents ?? [])
        let processes = Self.busyProcesses(sessions: sessions)
        for (project, desk) in trackerState.desks.sorted(by: { $0.key < $1.key }) {
            // Counted in memory; the desk is read and written only when a
            // write is due (the codex review of task 72, finding 7).
            let workflow = trackerWorkflow(project: project)
            // A desk a session made has no watch until the window opens it:
            // its index is read anew here, or an edit from outside would go
            // unseen (the codex review of task 72, round 2).
            if trackerState.watches[project] == nil { await desk.rescan() }
            guard await desk.countStageClocks(busy: busy, processes: processes, workflow: workflow)
            else { continue }
            let (before, outcome, events, after) = await desk.attempting(
                .stageClock(busy: busy, processes: processes, workflow: workflow))
            if case let .success(applied) = outcome, after != before {
                await noteTrackerRevision(project: applied.index.project, revision: applied.revision)
            }
            _ = tellTrackerEvents(events)
        }
    }

    /// The states in which a session works, for a stage's clock (task 72):
    /// at work itself or through subagents, a job it started running under
    /// it (a review handed to another agent's CLI), or busy by its processor.
    /// Waiting for the owner, idle and gone are not.
    nonisolated static let busyStates: Set<AgentSessionState> = [
        .working, .runningSubagents, .backgroundJob, .activeInferred,
    ]

    /// Every holder that is busy now (`busyStates`), written as a tracker
    /// writes its holder and in lower case, as `liveHolders` names the live
    /// ones: a session by the id its agent gave it, a Codex thread by the
    /// session its window or row belongs to, or by its row.
    nonisolated static func busyHolders(
        sessions: [TrackedAgentSession], shape: ProcessTreeShape, rows: [AgentSession]
    ) -> Set<String> {
        func holder(_ vendor: AgentVendor, _ id: String) -> String { "\(vendor.rawValue) \(id.lowercased())" }
        var busy = Set<String>()
        for session in sessions where busyStates.contains(session.state) {
            if let id = session.agentSessionID { busy.insert(holder(session.vendor, id)) }
        }
        for (thread, root) in shape.rootByThread.merging(shape.rowByThread, uniquingKeysWith: { one, _ in one }) {
            if sessions.contains(where: { $0.rootIdentity == root && busyStates.contains($0.state) }) {
                busy.insert(holder(.codex, thread))
            }
        }
        for row in rows where row.vendor == .codex {
            if let thread = row.threadId, let state = AgentSessionState(rawValue: row.state),
                busyStates.contains(state)
            {
                busy.insert(holder(.codex, thread))
            }
        }
        return busy
    }

    /// The root of every session running now, with whether one of its
    /// sessions is busy (`busyStates`): a holder of a process is busy by it,
    /// not by its id, which another process may carry too (task 179).
    nonisolated static func busyProcesses(sessions: [TrackedAgentSession]) -> [ProcessIdentity: Bool] {
        var processes: [ProcessIdentity: Bool] = [:]
        for session in sessions {
            guard let process = session.ownProcess else { continue }
            processes[process] = processes[process] == true || busyStates.contains(session.state)
        }
        return processes
    }

    func withTrackerWorkflow(_ change: TrackerChange, project: String) -> TrackerChange {
        switch change {
        // Whether the task stands on a gate its answer makes stale (task 435).
        case let .answerQuestion(number, offer, answer, nil):
            .answerQuestion(number: number, offer: offer, answer: answer, workflow: trackerWorkflow(project: project))
        case let .agentEndQuestion(number, by, offer, end, expecting, nil):
            .agentEndQuestion(
                number: number, by: by, offer: offer, end: end, expecting: expecting,
                workflow: trackerWorkflow(project: project))
        case let .setStatus(number, status, seen, nil):
            .setStatus(number: number, status: status, seen: seen, workflow: trackerWorkflow(project: project))
        case let .setMode(number, mode, nil):
            .setMode(number: number, mode: mode, workflow: trackerWorkflow(project: project))
        case let .acceptStage(number, stage, since, composition, nil, skip):
            .acceptStage(
                number: number, stage: stage, since: since, composition: composition,
                workflow: trackerWorkflow(project: project), skip: skip)
        case let .returnToStage(number, stage, text, images, files, nil):
            .returnToStage(
                number: number, stage: stage, text: text, images: images, files: files,
                workflow: trackerWorkflow(project: project))
        case let .lineComments(number, packet, returning, starts, nil, to):
            .lineComments(
                number: number, packet: packet, returning: returning, starts: starts,
                workflow: trackerWorkflow(project: project), to: to)
        case let .stageLimit(number, stage, since, action, nil):
            .stageLimit(
                number: number, stage: stage, since: since, action: action,
                workflow: trackerWorkflow(project: project))
        case let .stageClock(busy, processes, nil):
            .stageClock(busy: busy, processes: processes, workflow: trackerWorkflow(project: project))
        // Whether releases are on is the project's workflow's to say.
        case let .newRelease(title, nil, by):
            .newRelease(title: title, workflow: trackerWorkflow(project: project), by: by)
        case let .moveToRelease(number, release, nil, by, from, add):
            .moveToRelease(
                number: number, release: release, workflow: trackerWorkflow(project: project), by: by, from: from,
                add: add)
        case let .setFoundIn(number, release, nil):
            .setFoundIn(number: number, release: release, workflow: trackerWorkflow(project: project))
        case let .retitleRelease(number, title, nil):
            .retitleRelease(number: number, title: title, workflow: trackerWorkflow(project: project))
        // Removing a release is a change of it, refused while they are off.
        case let .remove(number, withTasks, nil):
            .remove(number: number, withTasks: withTasks, workflow: trackerWorkflow(project: project))
        // Whom a comment on an epic naming no task is said to: whether the
        // epic waits where the owner's words pass it (task 213).
        case let .comment(number, text, images, files, nil, _):
            .comment(
                number: number, text: text, images: images, files: files,
                workflow: trackerWorkflow(project: project))
        case let .reply(number, text, images, entry, at, author, files, nil, _):
            .reply(
                number: number, text: text, images: images, entry: entry, at: at, author: author,
                files: files, workflow: trackerWorkflow(project: project))
        // A new task's type and a type set are of the project's list (task
        // 424).
        case let .addTask(epic, title, body, after, slug, tags, type, deferred, nil):
            .addTask(
                epic: epic, title: title, body: body, after: after, slug: slug, tags: tags, type: type,
                deferred: deferred, workflow: trackerWorkflow(project: project))
        case let .setType(number, type, nil):
            .setType(number: number, type: type, workflow: trackerWorkflow(project: project))
        // A task's fields are its type's (task 425).
        case let .setFields(number, values, expected, by, expecting, nil):
            .setFields(
                number: number, values: values, expected: expected, by: by, expecting: expecting,
                workflow: trackerWorkflow(project: project))
        case let .decideOffer(number, offer, decision, task, other, nil):
            .decideOffer(
                number: number, offer: offer, decision: decision, task: task, project: other,
                workflow: trackerWorkflow(project: project))
        case let .importTodo(epics, tasks, nil):
            .importTodo(epics: epics, tasks: tasks, workflow: trackerWorkflow(project: project))
        default:
            change
        }
    }

    /// The events of the owner's change, for the window to print into the
    /// holders' consoles (the design's «Доставка»): each naming a holder is
    /// kept unseen for `trackerEventPatience`, after which the helper tells
    /// the ones the window did not say it printed (`tracker_events_seen`)
    /// as a note the session takes on its next call. No patience tells them
    /// at once and gives the window none: a session would hear each twice,
    /// printed and noted. The numbers of the items whose holders hear of
    /// them one way or the other, and the events as the answer carries them.
    func holdTrackerEvents(
        _ events: [TrackerStageEvent], project: String
    ) -> (told: Set<Int>, shown: [JSONValue]) {
        var told: Set<Int> = []
        var shown: [JSONValue] = []
        var held: [String] = []
        let patience = dependencies.trackerEventPatience
        var asleep: [TrackerStageEvent] = []
        for event in events {
            guard let session = event.session, let holder = Self.trackerHolder(session) else { continue }
            told.insert(event.number)
            guard patience > .zero else { continue }
            // A holder asleep has no console to print into: its note goes
            // into its box now, waking it, and the window is given nothing
            // to print once it wakes it (task 277).
            if trackerAsleep(holder) {
                asleep.append(event)
                continue
            }
            // With the holder's process: the window prints the event into
            // that process's console, not into another row of the same
            // conversation (task 179).
            var fields: [String: JSONValue] = [
                "id": .string(event.id), "number": .number(Double(event.number)),
                "session": .string(session), "text": .string(event.text),
            ]
            if let process = event.process { fields["process"] = Self.processObject(process) }
            shown.append(.object(fields))
            trackerState.unseenEvents[project, default: [:]][event.id] = event
            held.append(event.id)
        }
        tellTrackerEvents(patience <= .zero ? events : asleep)
        if patience > .zero, !held.isEmpty {
            Task { [weak self] in
                try? await Task.sleep(for: patience)
                await self?.tellUnseenTrackerEventsAfterPatience(project: project, ids: held)
            }
        }
        return (told, shown)
    }

    /// The note of the owner's words the window types into [holder]'s
    /// console, held like an event the window prints (tasks 178 and 180):
    /// gone when the window says the text went with Enter
    /// (`tracker_events_seen`), told at once when it says it did not
    /// (`tracker_events_missed`), and told when the patience is over and
    /// the window said nothing. The word as the answer carries it, its id
    /// and the session; nil with no patience: the window types alone, as
    /// before.
    ///
    /// Held for a holder the helper calls asleep too (task 277): the window
    /// names the console it types into, so the session is up there, its row
    /// grey only until the cycle sees its process. Left in the box now, the
    /// word would come twice, typed and by the bridge.
    func holdTrackerWord(
        _ text: String, for holder: LeaseHolder, process: ProcessIdentity? = nil, project: String
    ) -> JSONValue? {
        let patience = dependencies.trackerEventPatience
        guard patience > .zero, case let .session(vendor, sessionID) = holder else { return nil }
        let session = "\(vendor.rawValue) \(sessionID)"
        let id = nextWordID()
        trackerState.unseenEvents[project, default: [:]][id] =
            TrackerStageEvent(id: id, number: 0, session: session, text: text, process: process)
        Task { [weak self] in
            try? await Task.sleep(for: patience)
            await self?.tellUnseenTrackerEventsAfterPatience(project: project, ids: [id])
        }
        return .object(["id": .string(id), "session": .string(session)])
    }

    /// The process of [sessions] a row names by its pid and its start to the
    /// millisecond ([asked]); [asked] itself when none is.
    nonisolated static func rowProcess(
        _ asked: ProcessIdentity, among sessions: [TrackedAgentSession]
    ) -> ProcessIdentity {
        sessions.lazy.map(\.rootIdentity).first { process in
            process.pid != 0 && process.pid == asked.pid && process.uid == asked.uid
                && (process.startTime > asked.startTime
                    ? process.startTime - asked.startTime : asked.startTime - process.startTime) < 1_000
        } ?? asked
    }

    /// Holds the note [text] of another session's entry for [held], the
    /// session at work on the item, as an event of the owner's change is
    /// held (task 252): the snapshot's mark moves (`SnapshotTracker.words`),
    /// the window reads the list by it, finds the note in `words`, prints it
    /// into that session's console and says so
    /// (`tracker_events_seen`), or says it could not (`tracker_events_missed`)
    /// and the helper leaves it as a note at once; said nothing of in the
    /// patience, it is left as a note then. No patience leaves it at once.
    ///
    /// For a holder asleep the note goes into its box at once, waking it
    /// about item [number]: it has no console the window could print into
    /// (task 277).
    func holdSessionWord(_ text: String, for held: TrackerHeld, project: String, about number: Int? = nil) {
        guard let holder = Self.trackerHolder(held.id) else { return }
        let patience = dependencies.trackerEventPatience
        guard patience > .zero, !trackerAsleep(holder) else {
            tellTracker(holder, text, process: held.process, about: number)
            return
        }
        let id = nextWordID()
        trackerState.unseenEvents[project, default: [:]][id] =
            TrackerStageEvent(id: id, number: 0, session: held.id, text: text, process: held.process)
        trackerState.sessionWords[project, default: []].append(id)
        trackerState.wordMarks[project] = trackerState.wordSerial
        Task { [weak self] in
            await self?.publishTrackers()
            try? await Task.sleep(for: patience)
            await self?.tellUnseenTrackerEventsAfterPatience(project: project, ids: [id])
        }
    }

    /// The notes of other sessions' entries in [project] the helper holds
    /// still, as the list carries them (`words`): each with its id, its
    /// session, its text and the session's process. The ids of the ones
    /// printed or told meanwhile are forgotten.
    func heldSessionWords(project: String) -> [JSONValue] {
        let key = Self.trackerProject(of: project) ?? project
        let held = trackerState.unseenEvents[key] ?? [:]
        let ids = (trackerState.sessionWords[key] ?? []).filter { held[$0] != nil }
        trackerState.sessionWords[key] = ids.isEmpty ? nil : ids
        return ids.compactMap { held[$0] }.map { event in
            var fields: [String: JSONValue] = [
                "id": .string(event.id), "number": .number(Double(event.number)),
                "session": .string(event.session ?? ""), "text": .string(event.text),
            ]
            if let process = event.process { fields["process"] = Self.processObject(process) }
            return .object(fields)
        }
    }

    /// A holder's process as the window's answers carry it: its pid and its
    /// start, in microseconds since the epoch, as the list's
    /// `session_process` does.
    nonisolated static func processObject(_ process: ProcessIdentity) -> JSONValue {
        .object(["pid": .number(Double(process.pid)), "start_time": .number(Double(process.startTime))])
    }

    /// The patience over for events or words [ids] of [project]: the ones
    /// the window asked to keep waiting (`trackerEventsWait`, task 411)
    /// wait till their new end and are looked at again then, the rest are
    /// told now (`tellUnseenTrackerEvents`).
    func tellUnseenTrackerEventsAfterPatience(project: String, ids: [String]) {
        let now = ContinuousClock.now
        var later: [String] = []
        var due: [String] = []
        var first: ContinuousClock.Instant?
        for id in ids {
            if trackerState.unseenEvents[project]?[id] != nil,
               let until = trackerState.waitedEvents[project]?[id], until > now {
                later.append(id)
                first = min(first ?? until, until)
            } else {
                due.append(id)
            }
        }
        if !due.isEmpty { tellUnseenTrackerEvents(project: project, ids: due) }
        guard let first else { return }
        Task { [weak self] in
            try? await Task.sleep(until: first, clock: .continuous)
            await self?.tellUnseenTrackerEventsAfterPatience(project: project, ids: later)
        }
    }

    /// Tells the events [ids] of [project] the window has not said it
    /// printed, and forgets them. One the box did not take is held again
    /// and told after another patience: forgotten, it would be heard
    /// neither printed nor noted (the first review of tasks 178 and 180).
    func tellUnseenTrackerEvents(project: String, ids: [String]) {
        var events: [TrackerStageEvent] = []
        for id in ids {
            if let event = trackerState.unseenEvents[project]?.removeValue(forKey: id) { events.append(event) }
        }
        forgetWaits(project: project, ids: ids)
        if trackerState.unseenEvents[project]?.isEmpty == true { trackerState.unseenEvents[project] = nil }
        var again: [String] = []
        for event in events {
            guard let session = event.session, let holder = Self.trackerHolder(session),
                  !tellTracker(holder, event.text, process: event.process, about: event.number)
            else { continue }
            trackerState.unseenEvents[project, default: [:]][event.id] = event
            again.append(event.id)
        }
        let patience = dependencies.trackerEventPatience
        guard !again.isEmpty, patience > .zero else { return }
        Task { [weak self] in
            try? await Task.sleep(for: patience)
            await self?.tellUnseenTrackerEventsAfterPatience(project: project, ids: again)
        }
    }

    /// Tells each event of a change to the live holder it names, as a note
    /// it reads on its next call; an event naming nobody is in the item's
    /// feed already. The numbers of the items told about. A session's own
    /// change and a change git refused are told so; the owner's are held
    /// for the window first (`holdTrackerEvents`).
    @discardableResult
    func tellTrackerEvents(_ events: [TrackerStageEvent], except caller: String? = nil) -> Set<Int> {
        var told: Set<Int> = []
        for event in events {
            guard let session = event.session, session != caller,
                  let holder = Self.trackerHolder(session) else { continue }
            tellTracker(holder, event.text, process: event.process, about: event.number)
            told.insert(event.number)
        }
        return told
    }

    /// Leaves `text` for [holder]'s next call in the tracker's box: for the
    /// calls of [process] only, when known (`LeaseNoticeBox.post`). To a
    /// holder asleep (`trackerAsleep`) the notice wakes it, about item
    /// [number] (0 for none known): the window wakes it and types its notes
    /// (`tracker_owed`, task 277). The right to wake is the holder's as it
    /// is told, whatever it holds after: a close or a release leaves it its
    /// cleaning up. The bridge that takes a waking notice leaves a receipt
    /// of it in the box (`noteBridgeReceipts`).
    @discardableResult
    func tellTracker(
        _ holder: LeaseHolder, _ text: String, process: ProcessIdentity? = nil, about number: Int? = nil
    ) -> Bool {
        guard trackerAsleep(holder), case let .session(vendor, sessionID) = holder, let box = trackerNoticeBox
        else { return Self.tell(holder, text, in: trackerNoticeBox, process: process) }
        let item = number ?? 0
        return (try? box.post(text, vendor: vendor, sessionID: sessionID, process: process, wake: item)) != nil
    }

    /// The item the owner's [change] tells its holder about
    /// (`trackerNote`): the item itself, or the epic a task went into.
    static func noteNumber(of change: TrackerChange) -> Int? {
        switch change {
        case let .comment(number, _, _, _, _, _), let .reply(number, _, _, _, _, _, _, _, _),
            let .editEntry(number, _, _, _, _, _, _, _, _),
            let .setStatus(number, _, _, _), let .setMode(number, _, _), let .setWaits(number, _),
            let .decideOffer(number, _, _, _, _, _), let .answerQuestion(number, _, _, _),
            let .deleteEntry(number, _, _, _), let .remove(number, _, _), let .reopen(number, _),
            let .lineComments(number, _, _, _, _, _):
            number
        case let .letGo(epic):
            epic
        case let .addTask(epic, _, _, _, _, _, _, _, _):
            epic
        default:
            nil
        }
    }

    /// Whether the item [change] is about heard of it in an event: its own
    /// note would say the same twice.
    static func toldOfItself(_ change: TrackerChange, _ told: Set<Int>) -> Bool {
        switch change {
        case let .setStatus(number, _, _, _), let .setMode(number, _, _):
            told.contains(number)
        default:
            false
        }
    }

    /// What a decided offer leaves [item]'s holder to do: nothing (task 181).
    private static func offerLetsGo(_ item: TrackerItem) -> String {
        "Nothing to do here: it no longer holds the \(item.isEpic ? "epic" : "task") open."
    }

    /// [change] as the desk is to make it: the owner's comment goes to the
    /// live session at work on its item, if any (task 447).
    private static func sending(_ change: TrackerChange, typing: LeaseHolder?) -> TrackerChange {
        let to = TrackerSentTo(typing: typing)
        return switch change {
        case let .comment(number, text, images, files, workflow, _):
            .comment(number: number, text: text, images: images, files: files, workflow: workflow, to: to)
        case let .reply(number, text, images, entry, at, author, files, workflow, _):
            .reply(
                number: number, text: text, images: images, entry: entry, at: at, author: author, files: files,
                workflow: workflow, to: to)
        case let .editEntry(number, entry, at, author, text, keep, images, files, _):
            .editEntry(
                number: number, entry: entry, at: at, author: author, text: text, keep: keep, images: images,
                files: files, to: to)
        case let .lineComments(number, packet, returning, starts, workflow, _):
            .lineComments(
                number: number, packet: packet, returning: returning, starts: starts, workflow: workflow, to: to)
        default:
            change
        }
    }

    /// Whether [change], made on [desk], left other words in an entry sent
    /// to a session that has not answered it (task 447): one it answered
    /// while the owner was changing it is sent to it again by then, and one
    /// saved as it was is not.
    private static func changesWhatWasSent(_ change: TrackerChange, on desk: TrackerDesk) async -> Bool {
        guard case let .editEntry(number, entry, at, author, _, _, _, _, _) = change,
              let view = try? await desk.task(number), view.sent.contains(entry)
        else { return false }
        return view.entries[entry].at == at && view.entries[entry].author == author
    }

    /// The longest answer a note says itself, in characters.
    static let longestAnswerSaid = 300

    /// The owner's answer as the note to the session says it: the option's
    /// words, or their own when they are one line of at most
    /// `longestAnswerSaid`; nil for a longer one, which the session reads
    /// with describe_tracker, and for any other change (task 267).
    private static func answerSaid(by change: TrackerChange, on desk: TrackerDesk) async -> String? {
        guard case let .answerQuestion(number, offer, answer, _) = change else { return nil }
        switch answer {
        case .words(let words):
            return words.contains("\n") || words.count > longestAnswerSaid ? nil : words
        case .option(let option):
            guard let entries = try? await desk.task(number).entries else { return nil }
            let question = entries.lazy.compactMap(TrackerFormat.question(in:)).first { $0.number == offer }
            return question.flatMap { $0.options.indices.contains(option - 1) ? $0.options[option - 1] : nil }
        }
    }

    /// The titles of the proposal [change] answers (task 669); nil for an
    /// answer to any other question and for any other change.
    private static func titleAsked(by change: TrackerChange, on desk: TrackerDesk) async -> TrackerRetitle? {
        guard case let .answerQuestion(number, offer, _, _) = change,
              let entries = try? await desk.task(number).entries
        else { return nil }
        return entries.lazy.compactMap(TrackerFormat.question(in:)).first { $0.number == offer }?.retitle
    }

    /// Whether [change] is a press on a proposed title, [retitle] its titles:
    /// it is carried out as it is pressed, and wakes no session.
    private static func isQuiet(_ change: TrackerChange, retitle: TrackerRetitle?) -> Bool {
        guard retitle != nil, case .answerQuestion(_, _, .option, _) = change else { return false }
        return true
    }

    /// What the owner's own words on a proposed title ask of the session.
    static func retitleText(_ retitle: TrackerRetitle, isEpic: Bool, number: Int) -> String {
        " The question proposed a title. If the words ask for another, call set_title {\(isEpic ? "epic" : "task"): "
            + "\(number), from: \"\(retitle.from)\", title, reason, quote}, quote being those words."
    }

    /// What an answer leaves [item]'s holder to wait for: the questions the
    /// owner has to answer still, or nothing more (task 267). The session
    /// takes the answers in together, once the last has come.
    private static func questionsLeft(_ item: TrackerItem) -> String {
        let left = (item.offers ?? []).filter { $0.state == .ask }.map(\.number)
        if left.isEmpty { return " No other question waits for an answer." }
        return " Still waiting for an answer: \(left.map(String.init).joined(separator: ", ")); "
            + "wait for the last before you take them in."
    }

    /// The session to tell and what to tell it, for a change of the owner's;
    /// nil when the change is not one a session needs to hear. `typing`, the
    /// session the window types into, is live (`trackerRecipient`).
    private func trackerNote(
        for change: TrackerChange, before: TrackerIndex, after: TrackerIndex, archived: TrackerArchived?,
        typing: LeaseHolder? = nil, answered: String? = nil, sentAgain: Bool = false, staleFiles: [String]? = nil,
        retitle: TrackerRetitle? = nil
    ) -> (holder: LeaseHolder, text: String, process: ProcessIdentity?)? {
        func recipient(_ number: Int, in index: TrackerIndex) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
            trackerRecipient(of: number, in: index, typing: typing)
        }
        func note(_ number: Int, _ text: (TrackerItem) -> String) -> (holder: LeaseHolder, text: String, process: ProcessIdentity?)? {
            // An item the change took into the archive is gone from the
            // list: its title is the one it had before.
            let wentIntoTheArchive = archived?.rows.contains { $0.number == number } == true
            guard let item = after.item(number) ?? (wentIntoTheArchive ? before.item(number) : nil),
                  let holder = recipient(number, in: before)
            else { return nil }
            return (holder.holder, text(item), holder.process)
        }
        func kind(_ item: TrackerItem) -> String {
            item.isRelease ? "release" : item.isEpic ? "epic" : "task"
        }
        func label(_ item: TrackerItem) -> String {
            "\(kind(item)) \(item.number) \"\(item.title)\""
        }
        switch change {
        case let .comment(number, _, _, _, _, _), let .reply(number, _, _, _, _, _, _, _, _):
            // The words are not in the note: the session reads them with the
            // tool, which marks them read for the owner and says which are
            // new (the owner's word of 2026-11-27 on a comment answered with
            // no check by it).
            return note(number) { item in
                "Saqlume: the owner wrote to you from the feed of \(label(item)). Read it with describe_tracker, "
                    + "\(kind(item)) \(item.number), and answer in that feed with post_task."
            }
        case let .lineComments(number, packet, returning, _, _, _):
            // With a return its event says it.
            guard returning == nil else { return nil }
            let count = packet.comments.count
            return note(number) { item in
                "Saqlume: the owner sent you \(count == 1 ? "1 comment" : "\(count) comments") on the changes of "
                    + "\(label(item)). Read \(count == 1 ? "it" : "them") with describe_tracker, \(kind(item)) \(item.number), "
                    + "and answer \(count == 1 ? "it" : "each") with answer_comments."
            }
        case let .editEntry(number, _, _, _, _, _, _, _, _):
            // Read before, it would be answered as it stood (task 447).
            guard sentAgain else { return nil }
            return note(number) { item in
                "Saqlume: the owner changed what they wrote to you from the feed of \(label(item)). "
                    + "Read it again with describe_tracker, \(kind(item)) \(item.number), "
                    + "and answer in that feed with post_task."
            }
        case let .setStatus(number, status, _, _):
            // Back from deferred, the task is free to take (task 76).
            if status == .open, before.item(number)?.status == .deferred {
                return note(number) { "Saqlume: the owner put \(label($0)) back in the plan." }
            }
            // A lifted wait: the task is free to take, at the stage it
            // stood on (task 135). Nobody held it: the epic's lead hears.
            if status == .open, before.item(number)?.status == .waiting {
                return note(number) {
                    "Saqlume: the owner lifted the wait of \(label($0)): it is open"
                        + ($0.stage.map { " at stage \($0)" } ?? "") + ", take it with take_task to go on."
                }
            }
            let verb: String
            switch status {
            case .done: verb = "closed"
            case .dropped: verb = "dropped"
            case .open: verb = "took back"
            case .deferred: verb = "deferred"
            default: return nil
            }
            // An epic set open is only reopened: its lead keeps it.
            return note(number) {
                "Saqlume: the owner \($0.isEpic && status == .open ? "reopened" : verb) \(label($0))."
            }
        case let .setMode(number, mode, _):
            // By the gates, as the window types it (`trackerToldMode`):
            // the last gate holds in either mode (task 78).
            return note(number) {
                "Saqlume: the owner set \(label($0)) to "
                    + (mode == .interactive
                        ? "interactive mode: wait for the owner's word at every gate you enter."
                        : "auto mode: pass the gates in between on your own, wait for the owner's word at the last.")
            }
        case let .setWaits(number, _):
            // Its holder before, or the epic's lead: the task is nobody's
            // now (task 135).
            return note(number) {
                "Saqlume: the owner set \(label($0)) to wait on "
                    + TrackerRefusal.numbers($0.waits)
                    + ": stop working on it; it opens again once "
                    + ($0.waits.count == 1 ? "that task closes" : "they all close")
                    + " or its wait is lifted."
            }
        case let .decideOffer(number, offer, decision, task, project, _):
            // Its holder, or the epic's lead, hears every decision: a fix is
            // its work before the item closes (task 167), and a task for
            // later or a drop lets the item close, which a session that
            // heard only the offers of its handover would deny (task 181).
            let what: (TrackerItem) -> String
            switch decision {
            case .fix:
                what = { "fix it in this \($0.isEpic ? "epic" : "task") before you hand it over." }
            case .drop:
                what = { "dropped. " + Self.offerLetsGo($0) }
            case .task:
                // A task of this project is the newest number: the desk
                // made it in the change.
                guard let made = task ?? after.lastNumber else { return nil }
                let there = project.map { " in \($0)" } ?? ""
                what = { "a task for later, #\(made)\(there). " + Self.offerLetsGo($0) }
            default:
                return nil
            }
            // For whoever holds the item once decided: a decision leaves
            // the holder as it was, so one who let go meanwhile is not
            // told, as the window, reading the same list, types nothing
            // (codex review of task 181, round 2).
            guard let item = after.item(number), let holder = recipient(number, in: after) else { return nil }
            return (
                holder.holder, "Saqlume: the owner decided offer \(offer) of \(label(item)): " + what(item),
                holder.process)
        case let .decideEdit(key, edit, decision, _, _):
            // The session that proposed it, by the id its note names, while
            // it lives: it may not hold the routine, or anything (task 334).
            guard let item = after.routine(key) ?? before.routine(key),
                  let open = before.routine(key)?.routine?.editOpen, open.number == edit,
                  let session = open.session, let holder = Self.trackerHolder(session), trackerLive(holder)
            else { return nil }
            return (
                holder,
                "Saqlume: the owner \(decision == .accept ? "accepted" : "rejected") edit \(edit) of routine "
                    + "@\(key) \"\(item.title)\".",
                nil)
        case let .answerQuestion(number, offer, _, _):
            if Self.isQuiet(change, retitle: retitle) { return nil }
            guard let item = after.item(number), let holder = recipient(number, in: after) else { return nil }
            // The gate's handing over is stale after the answer (task 435):
            // the session hands it over again.
            let stale = staleFiles
            return (
                holder.holder,
                "Saqlume: the owner answered question \(offer) of \(label(item))"
                    + (answered.map { ": \"\($0)\"." }
                        ?? ". Read the answer with describe_tracker, \(item.isEpic ? "epic" : "task") \(number).")
                    + (retitle.map { Self.retitleText($0, isEpic: item.isEpic, number: number) } ?? "")
                    + Self.questionsLeft(item)
                    + (stale.map {
                        " " + TrackerDesk.handOverAgainText(
                            files: $0, left: (item.offers ?? []).filter { $0.state == .ask }.map(\.number))
                    } ?? ""),
                holder.process)
        case let .deleteEntry(number, _, _, _):
            // Only a question that went with its entry: the session may be
            // waiting for its answer (task 267).
            func open(_ item: TrackerItem?) -> Set<Int> {
                Set((item?.offers ?? []).filter { $0.state.isQuestion && $0.state.isOpen }.map(\.number))
            }
            guard let gone = open(before.item(number)).subtracting(open(after.item(number))).min() else { return nil }
            return note(number) {
                "Saqlume: the owner deleted question \(gone) of \(label($0)): no answer will come."
                    + Self.questionsLeft($0)
            }
        case let .letGo(epic):
            return note(epic) {
                "Saqlume: the owner released epic \($0.number) \"\($0.title)\": stop working on it and its tasks."
            }
        case let .remove(number, withTasks, _):
            // The item is gone with its feed: the note names it as it was.
            guard let item = before.item(number), let holder = recipient(number, in: before)
            else { return nil }
            let what =
                item.isRelease
                ? "release \(number) \"\(item.title)\": stop working on it."
                : !item.isEpic
                ? "task \(number) \"\(item.title)\": stop working on it."
                : withTasks
                    ? "epic \(number) \"\(item.title)\" with its tasks: stop working on them."
                    : "epic \(number) \"\(item.title)\"; its tasks stay, out of the epic: "
                        + "stop working on the epic."
            return (holder.holder, "Saqlume: the owner deleted " + what, holder.process)
        case let .reopen(number, _):
            // Back from the archive with no holder of its own: a task is its
            // open epic's lead's to hear of.
            guard let item = after.item(number), let holder = recipient(number, in: after)
            else { return nil }
            return (holder.holder, "Saqlume: the owner reopened \(label(item)).", holder.process)
        case let .addTask(epic, _, _, _, _, _, _, deferred, _):
            // The new task is the newest number; it has no holder of its own.
            // A deferred one is the lead's to know of, not to take (task 76).
            let known = Set(before.items.map(\.number))
            guard let epic, let added = after.items.first(where: { !known.contains($0.number) }),
                  let holder = recipient(epic, in: before) else { return nil }
            let what = deferred ? "deferred task" : "task"
            return (
                holder.holder, "Saqlume: the owner added \(what) \(added.number) \"\(added.title)\" to epic \(epic).",
                holder.process)
        default:
            return nil
        }
    }

    /// The project a tracker of `path` is kept in: the main checkout of its
    /// git repository, or the folder itself outside git (the owner's word of
    /// 2026-11-20 on a tracker outside git: «пусть будет»). Nil for the home
    /// folder and the root of the disk, whose watch would hear everything
    /// under them, and for a path that is no folder.
    static func trackerProject(of path: String) -> String? {
        let project = GitProject.of(path)
        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: project, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return nil }
        let standard = URL(fileURLWithPath: project).standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard standard != "/", standard != home else { return nil }
        return project
    }

    /// The desk of the project `path` is in, with its watch and its feed
    /// from the window's first question on. A worktree's path is its main
    /// checkout's. A desk a session made before has neither: it gets them
    /// here, and is read anew, since nothing watched the folder until now.
    func trackerDesk(for path: String) async throws -> TrackerDesk {
        guard let project = Self.trackerProject(of: path) else {
            throw TrackerRouteRefusal.notAProject
        }
        if let desk = trackerState.desks[project], trackerState.watches[project] != nil { return desk }
        guard !trackerState.stopped else { throw LiveHelperDaemonError.stageUnavailable }

        let made = trackerState.desks[project]
        let desk = made ?? makeTrackerDesk(project: project)
        let watch = TrackerWatch(
            folder: project,
            events: dependencies.trackerWatchEvents,
            every: dependencies.trackerWatchEvery,
            onForeign: { Task { await desk.rescan(foreign: true) } },
            onGit: { Task { await desk.projectGitChanged() } }
        ) {
            Task { await desk.rescan() }
        }
        trackerState.desks[project] = desk
        trackerState.watches[project] = watch
        trackerState.revisions[project] = 0
        let clock = dependencies.clock
        trackerState.feeds[project] = Task { [weak self] in
            let changes = await desk.changes()
            // Once now, then with the others every hour: a helper restarted
            // more often than hourly would otherwise never sweep. After
            // listening, so the links it removes are a revision heard.
            await desk.sweepAliases(now: clock())
            // A change made before the feed listened is not missed.
            await self?.noteTrackerRevision(project: project, revision: desk.revision)
            for await _ in changes {
                guard let self else { return }
                await self.noteTrackerRevision(project: project, revision: desk.revision)
            }
        }
        watch.start()
        if trackerState.sweep == nil {
            let snapshots = trackerSnapshots()
            let tuned = inForce
            trackerState.sweep = Task { [weak self] in
                // Once now: what an unpacking cut short by the last helper
                // left. Then with the links, every hour.
                await snapshots.sweep(now: clock(), kept: tuned().seconds(.snapshotsKept, per: SettingValues.day))
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.trackerSweepInterval)
                    guard !Task.isCancelled, let self else { return }
                    await self.sweepTrackerAliases()
                    await snapshots.sweep(now: clock(), kept: tuned().seconds(.snapshotsKept, per: SettingValues.day))
                }
            }
        }
        // Last, after all the state is set: a second question during this
        // wait finds the watch and goes no further. The feed hears what the
        // reading changes and publishes it.
        if made != nil { await desk.rescan() }
        return desk
    }

    /// The cache of archived items' snapshots, one for the helper.
    func trackerSnapshots() -> TrackerSnapshots {
        if let made = trackerState.snapshots { return made }
        let made = TrackerSnapshots(cache: Self.trackerSnapshotCache(baseDirectory: baseDirectory))
        trackerState.snapshots = made
        return made
    }

    /// `<Caches>/com.saqlume.Saqlume.helper/tracker-archive` for the
    /// account's own helper; a helper on a temporary home, as the suites
    /// start it, keeps the cache in that home and never sweeps the real one.
    static func trackerSnapshotCache(baseDirectory: URL) -> String {
        let own = HelperInstallation.isTheAccountsOwn(baseDirectory: baseDirectory)
        #if os(Linux)
        // `$XDG_CACHE_HOME/saqlume` (task 110).
        let folder = (own ? HelperPlaces.current.cache : nil) ?? baseDirectory
        #else
        let caches = own ? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first : nil
        let folder = caches?.appendingPathComponent("com.saqlume.Saqlume.helper", isDirectory: true)
            ?? baseDirectory
        #endif
        return folder.appendingPathComponent("tracker-archive", isDirectory: true).path
    }

    func sweepTrackerAliases() async {
        for desk in trackerState.desks.values {
            await desk.sweepAliases(now: dependencies.clock())
        }
    }

    /// The trackers as the snapshot carries them, by project: each the
    /// window asked about with its revision, and each whose routines this
    /// helper moved apart with its map, asked about or not (task 426): the
    /// map is this process's alone, and the window's drafts of a project it
    /// has not opened yet move by it too.
    var trackerEntries: [SnapshotTracker] {
        let moved = trackerState.movedRoutines.filter { !$0.value.isEmpty }
        return Set(trackerState.revisions.keys).union(moved.keys).sorted()
            .map { project in
                SnapshotTracker(
                    project: project, revision: trackerState.revisions[project],
                    movedRoutines: moved[project].map { routines in
                        Dictionary(uniqueKeysWithValues: routines.map { (String($0.key), $0.value.value) })
                    },
                    changes: trackerState.changes.marks[project], words: trackerState.wordMarks[project])
            }
    }

    /// Keeps a desk's revision and publishes the snapshot again when it grew.
    /// A revision older than the one kept is one heard late, and dropped.
    /// Before the first sampling cycle there is no snapshot to publish, and
    /// the cycle carries the revision.
    func noteTrackerRevision(project: String, revision: Int) async {
        guard let kept = trackerState.revisions[project], revision > kept else { return }
        trackerState.revisions[project] = revision
        if let desk = trackerState.desks[project] { trackerState.movedRoutines[project] = await desk.movedRoutines }
        await publishTrackers()
        // After the snapshot is out: a second call for the same revision,
        // heard while this one waits, returns at once, and a reader after it
        // must find the revision published.
        await noteRoutineChange(project: project)
        await noteReviewChange(project: project)
        await sweepBriefCopies(project: project)
        await sweepChanges(project: project)
    }

    /// Publishes the snapshot again with the trackers as they are now.
    private func publishTrackers() async {
        guard let current = shared.snapshot() else { return }
        await publish(replacingTrackers(in: current))
    }

    /// Stops every watch, which nothing else frees, every feed and every
    /// desk, and returns once no desk is at work: the folders are the next
    /// helper's from then on (`TrackerDesk.stop`, task 458).
    func stopTrackers() async {
        // What the window has not said it printed is told now, not lost:
        // the box outlives the helper's run.
        for (project, events) in trackerState.unseenEvents {
            tellUnseenTrackerEvents(project: project, ids: Array(events.keys))
        }
        trackerState.unseenEvents = [:]
        trackerState.waitedEvents = [:]
        trackerState.sessionWords = [:]
        trackerState.stopped = true
        for watch in trackerState.watches.values { watch.stop() }
        for feed in trackerState.feeds.values { feed.cancel() }
        trackerState.sweep?.cancel()
        trackerState.watches = [:]
        trackerState.feeds = [:]
        let desks = trackerState.desks.values
        trackerState.desks = [:]
        if isStoppingForUninstall, let desk = trackerState.routine { removedDesk = desk }
        trackerState.routine = nil
        loadDeskWiring.set(routine: nil)
        trackerState.revisions = [:]
        trackerState.projectWorkflowStamps = [:]
        trackerState.sweep = nil
        // Last, after all the state is gone: nobody finds a desk while this
        // waits.
        for desk in desks { await desk.stop() }
    }

    /// The window's list. Each row says the mode its item works in (a task
    /// of an epic, the epic's) and where it stands in its cycle; the cycles
    /// themselves come once, in `workflow`, beside the rows.
    static func trackerAnswer(
        _ index: TrackerIndex, revision: Int, workflow: TrackerWorkflowChoice?,
        language: AppLanguage.Resolved = .en
    ) -> HelperRouteResponse {
        let names = TrackerSessionNames(project: index.project, choice: workflow)
        var payload: [String: JSONValue] = [
            "project": .string(index.project),
            // What a new session of the project is called, and each item its
            // own (task 496): the window makes no name itself.
            "session_base": .string(names.base),
            "exists": .bool(index.exists),
            "revision": .number(Double(revision)),
            "items": .array(index.items.compactMap { item in
                guard var fields = try? itemObject(item, mode: workingMode(of: item, in: index))
                else { return nil }
                // A tab reads its task again when its stamp changes, not on
                // a change of a neighbour's (task 159).
                if let stamp = item.stamp { fields["stamp"] = .string(stamp) }
                fields["session_name"] = .string(names.name(of: item))
                return .object(fields)
            }),
            // Built by hand: the codec's key strategy would rewrite folder
            // names that are keys.
            "aliases": .object(index.aliases.mapValues(JSONValue.string)),
            "notes": index.notes.map(JSONValue.string) ?? .null,
            // Whether the tracker can be changed: every change is a commit.
            "git": .string(index.git.rawValue),
            "seen_by_git": .bool(index.isSeenByGit),
            "archive": archiveSummary(index),
            // The routines apart from the items (task 426): the live ones
            // as items are, their archive whole — the window's block folds
            // the closed ones and the new routine's key is checked on it.
            "routines": .array(index.routines.sorted.compactMap { item in
                guard var fields = try? itemObject(item) else { return nil }
                if let stamp = item.stamp { fields["stamp"] = .string(stamp) }
                return .object(fields)
            }),
            "routine_archive": .array((index.routineArchive?.rows ?? []).map(routineRowObject)),
        ]
        if let workflow { payload["workflow"] = workflowSummary(workflow, language: language) }
        return HelperRouteResponse(type: "tracker", payload: payload)
    }

    /// A stage's key, name and marks, as the list and the answers give them:
    /// `gate_entered` only on a gate that holds only once entered (task
    /// 121), so the fields of every other stage are as before.
    static func stageMarks(_ stage: TrackerStage) -> [String: JSONValue] {
        var marks: [String: JSONValue] = [
            "id": .string(stage.id), "name": .string(stage.name), "gate": .bool(stage.gate),
            "optional": .bool(stage.optional),
        ]
        if stage.gateOnEntry { marks["gate_entered"] = .bool(true) }
        // The stage's limits (task 72): its rounds, its time in seconds.
        if let rounds = stage.limits.rounds { marks["rounds"] = .number(Double(rounds)) }
        if let seconds = stage.limits.seconds { marks["limit"] = .number(Double(seconds)) }
        // A review whose result the tracker asks (task 269).
        if stage.limits.findings { marks["findings"] = .bool(true) }
        return marks
    }

    /// What the list says of the workflow that applies: where it comes
    /// from, why each file passed over was (`problems`), and the stages of
    /// each cycle (task, epic, release) with their names and marks, and
    /// whether releases accumulate. Not the texts: those are the
    /// sessions' to read. The task cycle is the common one; a stage some
    /// types go without has `except`, the types' keys, and the window picks
    /// a task's stages by its type (task 104). A gate has `accept`, the
    /// phrase that accepts it in [language] without a number (task 256):
    /// the window's line under «Accept stage» names it.
    ///
    /// `types` are the project's task types (task 424,
    /// `TrackerWorkflowChoice.types`): each with its key, its name in
    /// [language], its sign as the heading names it (`sign`, null for the
    /// default), its own icon's path and stamp when it passed, its colour,
    /// whether a task may be given it (`offered`), why it does not apply
    /// (`problem`) and its cycle built, null when it does not apply. Its
    /// `origin` is the level of its top file, `project`, `user` or
    /// `standard`, null when no file gives it, as «New type…» refuses a key
    /// of a type with one (`typeExists`). Its `base` is what the top file of it lies over (`typeBase`), and its
    /// `inherited` the look it would take were «Sign and colour…» to take
    /// the tags off its file (`typeInherited`), for the window to draw what
    /// «As the base's» gives; `own` the tags of these two that file names
    /// itself (`typeOwnTags`), for the window to keep one that says what
    /// `inherited` does.
    /// `listed` says the project's list names it, applying or not, `file`
    /// is the project's own `types/<key>.md` to open, null for none, and
    /// `file_problem` what is wrong with that file while a lower one
    /// applies in its place (task 534).
    /// `default_type` is the first type of the choice, null with none. The
    /// task cycle stays the feature's, null when the feature does not
    /// apply, for the window of before.
    static func workflowSummary(_ choice: TrackerWorkflowChoice, language: AppLanguage.Resolved = .en) -> JSONValue {
        func marks(_ cycle: TrackerCycle, kind: TrackerCycleKind, except: Bool) -> JSONValue {
            .array(
                cycle.stages.map { stage in
                    var marks = stageMarks(stage)
                    if stage.gate {
                        let gate = TrackerAcceptance.Gate(stage.id, of: cycle, kind: kind)
                        marks["accept"] = .string(TrackerAcceptance.phrase(gate: gate, language: language))
                    }
                    let left = TrackerTypeKey.ordered(stage.except)
                    if except, !left.isEmpty {
                        marks["except"] = .array(left.map { .string($0.rawValue) })
                    }
                    return .object(marks)
                })
        }
        func stages(_ kind: TrackerCycleKind) -> JSONValue {
            guard let cycle = choice.workflow.cycles[kind] else { return kind == .task ? .null : .array([]) }
            return marks(cycle, kind: kind, except: kind == .task)
        }
        let types: [JSONValue] = choice.types.map { type in
            .object([
                "key": .string(type.key.rawValue),
                "name": .string(type.name),
                "sign": type.signWord.map(JSONValue.string) ?? .null,
                "icon": type.icon.map(iconSummary) ?? .null,
                "colour": .string(type.colour),
                "origin": type.origin.map { .string($0.rawValue) } ?? .null,
                "base": typeBase(type),
                "inherited": typeInherited(type),
                "own": typeOwnTags(type),
                "offered": .bool(type.offered),
                "listed": .bool(choice.offered.contains(type.key)),
                "file": typeOwnFile(type, in: choice).map(JSONValue.string) ?? .null,
                "file_problem": typeFileProblem(type, in: choice).map(JSONValue.string) ?? .null,
                "problem": type.problem.map(JSONValue.string) ?? .null,
                "cycle": type.cycle.map { marks($0, kind: .task, except: false) } ?? .null,
                // Task 425: the fields as built, none for a type that does
                // not apply.
                "fields": .array(type.fields.map(fieldSummary)),
            ])
        }
        let problems: [JSONValue] = choice.files.compactMap { file in
            guard let problem = file.problem else { return nil }
            return .object([
                "origin": .string(file.origin.rawValue), "path": .string(file.path),
                "line": .number(Double(problem.line)), "message": .string(problem.message),
            ])
        }
        return .object([
            "origin": .string(choice.origin.rawValue),
            "problems": .array(problems),
            "cycles": .object([
                "task": stages(.task), "epic": stages(.epic), "release": stages(.release),
            ]),
            // Whether releases accumulate the tasks done: with no release
            // cycle, or `{releases: none}`, they do not.
            "releases": .bool(choice.workflow.releases == .accumulate),
            "types": .array(types),
            // The fields an epic has (task 492).
            "epic_fields": .array(choice.workflow.epicFields.map(fieldSummary)),
            "default_type": TrackerDesk.offeredTypes(choice).first.map { .string($0.rawValue) } ?? .null,
            // The project's own short name, null without one, and the keys
            // of the fields a task's session goes by before it (task 533).
            "short_name": choice.sessions?.name.map(JSONValue.string) ?? .null,
            "session_fields": .array((choice.sessions?.fields ?? []).map(JSONValue.string)),
        ])
    }

    /// A field a type declares as the window's summary and a session's
    /// `types` carry it (task 425, `protocol/fixtures/tracker-type-fields.json`):
    /// its key, name, kind, options with their names, the links of a text's
    /// numbers when there are some (task 492), whether it is
    /// important, whether the owner alone sets it, and its hint.
    static func fieldSummary(_ field: TrackerTypeField) -> JSONValue {
        var summary: [String: JSONValue] = [
            "key": .string(field.key),
            "name": .string(field.name),
            "kind": .string(field.kind.rawValue),
            "options": .array(field.options.map { .object(["key": .string($0.key), "name": .string($0.name)]) }),
            "important": .bool(field.important),
            "owner": .bool(field.owner),
            "hint": .string(field.hint),
        ]
        if !field.links.isEmpty {
            summary["links"] = .array(
                field.links.map { .object(["pattern": .string($0.pattern), "address": .string($0.address)]) })
        }
        return .object(summary)
    }

    /// The project's own file of [type]: its `.saqlume/tracker/types/<key>.md`,
    /// broken or not, though not a link. Nil for a type of none, and for the
    /// feature of the project's task heading: its `workflow.md` is the order
    /// of the whole project, which the window opens on its own (the owner,
    /// 2026-12-26).
    private static func typeOwnFile(_ type: TrackerTypeChoice, in choice: TrackerWorkflowChoice) -> String? {
        guard let own = projectTypeFile(type.key, in: choice) else { return nil }
        var info = stat()
        return lstat(own.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG ? own.path : nil
    }

    /// Why the project's own file of [type] is passed over while the type
    /// applies by a lower one, worded as `problem` is.
    private static func typeFileProblem(_ type: TrackerTypeChoice, in choice: TrackerWorkflowChoice) -> String? {
        guard type.problem == nil, let own = projectTypeFile(type.key, in: choice), let issue = own.problem
        else { return nil }
        return "types/\(type.key).md, line \(issue.line): \(issue.message)"
    }

    private static func projectTypeFile(_ key: TrackerTypeKey, in choice: TrackerWorkflowChoice) -> TrackerWorkflowFile? {
        choice.typeFiles.first { $0.origin == .project && ($0.path as NSString).lastPathComponent == "\(key).md" }
    }

    /// What the top file of [type] lies over (task 424, step 12 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`), by its chain:
    /// null for a full file, and for a type that does not apply; the key of
    /// the type an addition `extends <key>` lies over; `below` for an
    /// addition over the same type of the level below. A tag the top file
    /// leaves out is then the base's.
    static func typeBase(_ type: TrackerTypeChoice) -> JSONValue {
        guard let top = type.chain.first, top.addition else { return .null }
        if type.chain.count > 1, type.chain[1].key != top.key { return .string(type.chain[1].key.rawValue) }
        return .string("below")
    }

    /// The look [type] would take were «Sign and colour…» to take the tags
    /// `sign` and `colour` off the file it changes
    /// (`TrackerTypeChoice.inherited`, step 12a of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`): its sign as a
    /// heading names it, null for the default, its own icon when it passed,
    /// and its colour; null for a type that does not apply.
    static func typeInherited(_ type: TrackerTypeChoice) -> JSONValue {
        guard let look = type.inherited else { return .null }
        return .object([
            "sign": look.signWord.map(JSONValue.string) ?? .null,
            "icon": look.icon.map(iconSummary) ?? .null,
            "colour": .string(look.colour),
        ])
    }

    /// The tags of `sign` and `colour` the file «Sign and colour…» changes
    /// names of its own (`TrackerTypeChoice.ownTags`, review of task 424,
    /// round 2, finding 4), `sign` first: the values are the type's
    /// `sign`, `icon` and `colour`. Empty for a type of no file of the
    /// project, null for one that does not apply. A window that left out
    /// a tag saying what `inherited` does took the tag off the file.
    static func typeOwnTags(_ type: TrackerTypeChoice) -> JSONValue {
        guard let own = type.ownTags else { return .null }
        return .array(["sign", "colour"].filter(own.contains).map(JSONValue.string))
    }

    /// A type's own icon as the list names it: its path and stamp.
    private static func iconSummary(_ icon: TrackerTypeIcon) -> JSONValue {
        .object([
            "path": .string(icon.path), "size": .number(Double(icon.size)), "modified": .number(icon.modified),
        ])
    }

    /// The project's task types as a session's list names them (task 424):
    /// key, name, whether a task may be given it (`offered`), its sign as
    /// the heading names it, null for the default, and its problem: why it
    /// does not apply, or what its file says of an icon that did not pass.
    static func sessionTypes(_ choice: TrackerWorkflowChoice) -> JSONValue {
        .array(
            choice.types.map { type in
                .object([
                    "key": .string(type.key.rawValue),
                    "name": .string(type.name),
                    "offered": .bool(type.offered),
                    "sign": type.signWord.map(JSONValue.string) ?? .null,
                    "problem": (type.problem ?? type.refusedIcon?.message).map(JSONValue.string) ?? .null,
                    // Its fields, as the window's summary has them (task 425).
                    "fields": .array(type.fields.map(fieldSummary)),
                ])
            })
    }

    /// What the list says of the archive: not its rows, which the window
    /// reads by pages (`tracker_archive`) at this version, but how many
    /// archived tasks of each epic are done and dropped. Built by hand, as
    /// `aliases`: the keys are numbers.
    private static func archiveSummary(_ index: TrackerIndex) -> JSONValue {
        var epics: [String: JSONValue] = [:]
        for (epic, count) in index.archive?.epicCounts() ?? [:] {
            epics[String(epic)] = .object([
                "done": .number(Double(count.done)), "dropped": .number(Double(count.dropped)),
            ])
        }
        var releases: [String: JSONValue] = [:]
        for (release, count) in index.archive?.releaseCounts() ?? [:] {
            releases[String(release)] = .number(Double(count))
        }
        return .object([
            "version": index.archive.map { .string($0.version) } ?? .null,
            "writable": .bool(index.archiveWritable),
            "epics": .object(epics),
            "releases": .object(releases),
        ])
    }
}

/// One task or epic as `tracker_task` answers it.
struct TrackerTaskView: Sendable {
    let item: TrackerItem
    /// The whole path of its folder.
    let folder: String
    let body: String
    let entries: [TrackerEntry]
    /// How many of `entries` a session has read: see `TrackerDocument.read`.
    let read: Int
    /// Which of them the owner changed after: see `TrackerDocument.edited`.
    let edited: [Int]
    /// Which of them another session wrote: see `TrackerDocument.foreign`.
    var foreign: [Int] = []
    /// Which of them the feed does not show, which it shows as sent to the
    /// session, and which of these it has read: see `TrackerDocument.typed`,
    /// `sent` and `seen` (task 447).
    var typed: [Int] = []
    var sent: [Int] = []
    var seen: [Int] = []
    /// What else is in the folder, by name: pictures and documents.
    let files: [String]
    /// The item's file as read, for what the window's answer reads of it
    /// beyond the feed (task 256); nil for a view made by hand.
    var doc: TrackerDocument? = nil
    /// The owner's comments on the lines a task changed (task 382), nil when
    /// there are none, and whether there are some that cannot be read.
    var comments: TrackerLineComments? = nil
    var commentsUnread = false

    /// The item `number` of `index` as its folder holds it now.
    /// Live routine [key] as [index] has it (task 426).
    static func read(index: TrackerIndex, routine key: RoutineKey) throws -> TrackerTaskView {
        guard index.hasHome else { throw TrackerRefusal.noTracker }
        guard let item = index.routine(key) else { throw TrackerRefusal.notRoutine(key) }
        let folder = SaqlumeFolder.path(of: item.folder, in: index.project)
        let (doc, files) = try contents(of: folder, file: item.file, number: 0)
        return TrackerTaskView(item: item, folder: folder, doc: doc, files: files)
    }

    /// Closed routine [row] as its snapshot at [folder] holds it, the
    /// status its row's; nobody holds it. A snapshot of before task 393
    /// holds `periodic.md`.
    static func read(archivedRoutine row: RoutineArchiveRow, folder: String) throws -> TrackerTaskView {
        let (doc, files) = try contents(of: folder, file: RoutineFormat.file(in: folder), number: 0)
        var routine = TrackerItemRoutine(doc)
        if let closed = RoutineStatus(rawValue: row.status.rawValue) { routine?.status = closed }
        var item = TrackerItem(
            number: 0, folder: RoutineScan.folder(of: row.key), isEpic: false, isRelease: false, isRoutine: true,
            routine: routine, epic: nil, title: row.title, status: nil, order: 0, created: row.created,
            closed: row.closed, entries: doc.entries.count - doc.typed.count, images: files.filter(TrackerScan.isImageName).count,
            headerBroken: doc.headerBroken, duplicate: false, session: nil, mode: doc.mode, tags: [], type: nil)
        item.routineKey = row.key
        return TrackerTaskView(item: item, folder: folder, doc: doc, files: files)
    }

    static func read(index: TrackerIndex, number: Int) throws -> TrackerTaskView {
        guard index.exists else { throw TrackerRefusal.noTracker }
        guard let item = index.item(number) else { throw TrackerRefusal.noSuchItem(number) }
        let folder = SaqlumeFolder.path(of: item.folder, in: index.project)
        let (doc, files) = try contents(of: folder, file: item.file, number: number)
        return TrackerTaskView(item: item, folder: folder, doc: doc, files: files)
    }

    /// The archived item of `row` as its snapshot at `folder` holds it: the
    /// row says its number, title, epic, release, status and stamps, the header its
    /// mode and a task's tags, kind and fields; nobody holds it. A release has no
    /// status, and its tasks are not in its folder.
    static func read(archived row: TrackerArchiveRow, folder: String) throws -> TrackerTaskView {
        let isEpic = row.kind == .epic, isRelease = row.kind == .release, isRoutine = row.kind == .routine
        let kind: TrackerItemKind = isEpic ? .epic : isRelease ? .release : isRoutine ? .routine : .task
        let (doc, files) = try contents(
            of: folder, file: isRoutine ? RoutineFormat.file(in: folder) : kind.file, number: row.number)
        var routine = isRoutine ? TrackerItemRoutine(doc) : nil
        if isRoutine, let closed = RoutineStatus(rawValue: row.status.rawValue) { routine?.status = closed }
        var item = TrackerItem(
            number: row.number, folder: row.folder, isEpic: isEpic, isRelease: isRelease,
            isRoutine: isRoutine, routine: routine, epic: row.epic,
            title: row.title,
            status: row.kind == .task ? TrackerStatus(rawValue: row.status.rawValue) : nil,
            order: doc.order ?? row.number * 1024, created: row.created, closed: row.closed,
            entries: doc.entries.count - doc.typed.count, images: files.filter(TrackerScan.isImageName).count,
            headerBroken: doc.headerBroken, duplicate: false, session: nil, mode: doc.mode,
            tags: row.kind == .task ? doc.tags : [], type: row.kind == .task ? doc.taskType : nil,
            stage: doc.stage, entered: doc.entered,
            skipped: doc.skipped, accepted: doc.accepted, atGate: doc.atGate,
            marked: doc.workflowMark, waitSince: doc.waitSince)
        item.routineOrigin = row.routine
        // The release its row names now: a move after closing changes the
        // row alone (task 419).
        if row.kind == .task {
            item.release = row.release
            item.alsoIn = row.alsoIn.isEmpty ? nil : row.alsoIn
        }
        // The values of its fields as its header keeps them (tasks 425, 492).
        if row.kind == .task || row.kind == .epic { item.fields = doc.fields }
        return TrackerTaskView(item: item, folder: folder, doc: doc, files: files)
    }

    /// The item's file `name` in `folder`, parsed, and the other files
    /// beside it.
    private static func contents(
        of folder: String, file name: String, number: Int
    ) throws -> (TrackerDocument, [String]) {
        // A link is not read, whatever it points to: the file could be
        // outside `.saqlume/tracker/`, and its content would go to the agent.
        var info = stat()
        let isRegular = lstat(folder + "/" + name, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        let text = isRegular
            ? (try? String(contentsOfFile: folder + "/" + name, encoding: .utf8)) ?? "" : ""
        let doc = TrackerFormat.parse(text)
        // A folder that cannot be listed is not an empty one: the feed would
        // call every file its notes name deleted (codex review 2026-11-30,
        // finding 6).
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            throw TrackerRefusal.writeFailed("could not list the folder of #\(number)")
        }
        let files = names
            .filter { file in
                // A periodic task's history and memory are the desk's: the
                // window draws the runs from the history (task 84).
                guard !TrackerDesk.ownFiles.contains(file), file != TrackerScan.releaseFile,
                      TrackerScan.isTaskFileName(file)
                else { return false }
                var info = stat()
                // `lstat`: a link is not listed, not even one to a file. The
                // window opens `folder/name`, and a link would lead it out of
                // the folder.
                return lstat(folder + "/" + file, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            }
            .sorted()
        return (doc, files)
    }
}

extension TrackerTaskView {
    fileprivate init(item: TrackerItem, folder: String, doc: TrackerDocument, files: [String]) {
        self.init(
            item: item, folder: folder, body: doc.body, entries: doc.entries,
            read: min(doc.read, doc.entries.count), edited: doc.edited, foreign: doc.foreign,
            typed: doc.typed, sent: doc.sent, seen: doc.seen, files: files, doc: doc
        )
        guard !item.isEpic, !item.isRelease, !item.isRoutine else { return }
        do {
            comments = try TrackerLineComments.read(in: folder)
        } catch { commentsUnread = true }
    }
}

/// The journal names a refused change by its code, as the panel's routes do.
extension TrackerRefusal: DiagnosticallyNameable {
    var diagnosticReason: String { routeFailureCode }
}

extension TrackerDesk {
    /// The index and the revision it is, read in one turn: a revision read
    /// apart could be newer than the index, and the window would not read the
    /// list again when the snapshot reaches it.
    func listing() -> (index: TrackerIndex, revision: Int) {
        ready()
        return (index(), revision)
    }

    /// `apply`, with the revision the change made.
    func applying(_ change: TrackerChange) throws -> (index: TrackerIndex, revision: Int) {
        let index = try apply(change)
        return (index, revision)
    }

    /// `applying`, with what the change took into the archive and the
    /// events it gave the sessions (`lastEvents`), read in the same turn:
    /// another change after it would clear them.
    func changing(
        _ change: TrackerChange
    ) throws -> (
        index: TrackerIndex, revision: Int, archived: TrackerArchived?, events: [TrackerStageEvent]
    ) {
        let index = try apply(change)
        return (index, revision, lastArchived, lastEvents)
    }

    /// `changing` that never throws: the index before the change, its
    /// outcome, the events of the change and the index after it whatever the
    /// outcome, read in the same turn. Git refusing the commit leaves the
    /// change on the disk, where it stands (the next preparation commits
    /// it), and its events stand with it (ruling 28); every other refusal
    /// has none. The index before is the disk's, read again: an edit made
    /// outside that the watch has not brought yet is not the change's
    /// (codex review 2026-12-06, finding 1).
    func attempting(
        _ change: TrackerChange
    ) -> (
        before: TrackerIndex,
        outcome: Result<(index: TrackerIndex, revision: Int, archived: TrackerArchived?), Error>,
        events: [TrackerStageEvent],
        after: TrackerIndex
    ) {
        rescan()
        let before = index()
        do {
            let (index, revision, archived, events) = try changing(change)
            return (before, .success((index, revision, archived)), events, index)
        } catch {
            return (before, .failure(error), lastEvents, index())
        }
    }

    /// The item as it is on disk now. A file that cannot be read is an empty
    /// one, as the scan reads it.
    func task(_ number: Int) throws -> TrackerTaskView {
        rescan()
        return try TrackerTaskView.read(index: index(), number: number)
    }

    /// The item `number` as [task] reads it, and the owner's entries of its
    /// feed under which the window offers «Accept» by [workflow]
    /// (`nearAcceptances`, task 256), read in one turn of the desk: their
    /// places are of the feed the view holds.
    /// Live routine [key] as it is on disk now (task 426).
    func routineTask(_ key: RoutineKey) throws -> TrackerTaskView {
        rescan()
        return try TrackerTaskView.read(index: index(), routine: key)
    }

    func windowTask(
        _ number: Int, workflow: TrackerWorkflowChoice
    ) throws -> (view: TrackerTaskView, near: [TrackerNearAcceptance]) {
        let view = try task(number)
        guard let doc = view.doc else { return (view, []) }
        return (view, nearAcceptances(of: view.item, doc: doc, workflow: workflow))
    }
}

// A holder asleep the window wakes (task 277): who is owed a waking, the
// notes the window borrows to type, finishes and gives back, and «один раз
// до чтения».
extension LiveHelperDaemon {
    /// How long a note stays lent to the window (`tracker_notes_take`)
    /// before it goes back into the box by itself, as given back: the window
    /// types it in seconds, and one that quit or lost the helper meanwhile
    /// never says what became of it.
    static let trackerNoteLoan: TimeInterval = 120

    /// The holders asleep in the owner's grey rows of [unloaded] the window
    /// is to wake now: notes that wake them wait in the tracker's box, and
    /// none was woken and has not read since (`TrackerState.woken`). One a
    /// row, its serial the newest such note's moment in microseconds.
    func trackerOwed(_ unloaded: [UnloadedSession]) -> [TrackerOwed] {
        guard let box = trackerNoticeBox else { return [] }
        var owed: [TrackerOwed] = []
        var seen: Set<String> = []
        for row in unloaded where row.own == true {
            guard let id = Self.sleepingID(of: row), !id.isEmpty else { continue }
            let holder = "\(row.vendor.rawValue) \(id)"
            let key = Self.trackerSessionKey(holder)
            guard trackerState.woken[key] == nil, seen.insert(key).inserted,
                  let newest = box.wakes(vendor: row.vendor, sessionID: id).map(\.posted).max()
            else { continue }
            owed.append(TrackerOwed(
                holder: holder, serial: Int(newest / 1_000), jobId: row.jobId, threadId: row.threadId,
                cwd: row.cwd))
        }
        return owed
    }

    /// How long a receipt of the bridge whose holder nothing names stays
    /// (`noteBridgeReceipts`): its holder ended, or let go of all it held
    /// while awake, and nothing will wait on its reading.
    static let trackerReceiptPatience: TimeInterval = 600

    /// The window borrows [holder]'s notes to type them into the console of
    /// the session it woke: all of them, each by its id, set aside where the
    /// hook bridge does not see them (`LeaseNoticeBox.lend`), so that each
    /// goes one way. They go for good once the window says they were typed
    /// (`trackerNotesDone`), and back into the box when it gives them back
    /// (`trackerNotesReturn`) or keeps them past `trackerNoteLoan`. The items
    /// the waking ones bid the holder read are remembered
    /// (`TrackerState.wokenByLoan`).
    func trackerNotesTake(holder: LeaseHolder, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        guard case let .session(vendor, sessionID) = holder, let box = trackerNoticeBox else {
            return HelperRouteResponse(type: "tracker_notes_take", payload: ["notes": .array([])])
        }
        let lent = box.lend(
            vendor: vendor, sessionID: sessionID, at: Self.nanoseconds(dependencies.clock()),
            by: trackerState.lender)
        if lent.contains(where: { $0.wake != nil }) {
            await rememberWoken(
                holder, about: Set(lent.compactMap(\.wake).filter { $0 > 0 }), by: .loan(Set(lent.map(\.id))))
        }
        return HelperRouteResponse(type: "tracker_notes_take", payload: [
            "notes": .array(lent.map { .object(["id": .string($0.id), "text": .string($0.text)]) }),
        ])
    }

    /// The window typed the notes [ids] it borrowed for [holder]: they go
    /// for good. The waking their borrowing counted stands.
    func trackerNotesDone(
        holder: LeaseHolder, ids: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        if let box = trackerNoticeBox {
            let finished = box.finish(Set(ids))
            for key in trackerState.wokenLends.keys {
                trackerState.wokenLends[key]?.subtract(finished)
                if trackerState.wokenLends[key]?.isEmpty == true { trackerState.wokenLends[key] = nil }
            }
        }
        return HelperRouteResponse(type: "tracker_notes_done", payload: [:])
    }

    /// The window could not type the notes [ids] it borrowed for [holder]:
    /// they wait in a box again as they were, by their moments, waking as
    /// before: in the box of the session each is lent for now, which a
    /// hand-over to another id (`/clear`) moved it to while the window held
    /// it (the second review of task 277, finding 1). The waking their
    /// borrowing counted did not happen: the holder may be woken for them
    /// again, and the bridge that takes them now leaves its receipts.
    func trackerNotesReturn(
        holder: LeaseHolder, ids: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        if let box = trackerNoticeBox {
            box.giveBack(Set(ids))
            forgetWakings(lentAs: Set(ids))
        }
        return HelperRouteResponse(type: "tracker_notes_return", payload: [:])
    }

    /// The wakings counted by the borrowing of any of the notes [ids]: they
    /// did not happen. The bridge's stand.
    private func forgetWakings(lentAs ids: Set<String>) {
        // By their tails, which a hand-over to another id keeps.
        let tails = Set(ids.map { LeaseNoticeBox.tail(ofNotice: $0) }.filter { !$0.isEmpty })
        for (key, lends) in trackerState.wokenLends
        where !lends.isDisjoint(with: ids) || lends.contains(where: { tails.contains(LeaseNoticeBox.tail(ofNotice: $0)) }) {
            trackerState.wokenByLoan[key] = nil
            trackerState.wokenLends[key] = nil
        }
    }

    /// The tracker's project of the folder [row] works in.
    nonisolated static func home(of row: UnloadedSession) -> String? {
        trackerProject(of: ((row.project ?? row.cwd) as NSString).expandingTildeInPath)
    }

    /// What woke a holder (`rememberWoken`): the window's borrowing of the
    /// notes [ids], or its bridge.
    enum TrackerWaking {
        case loan(Set<String>)
        case bridge
    }

    /// [holder] was woken about [items], by [waking]: added to what that
    /// waking woke it about and it has not read yet (`wokenItems`).
    private func rememberWoken(_ holder: LeaseHolder, about items: Set<Int>, by waking: TrackerWaking) async {
        guard case let .session(vendor, sessionID) = holder else { return }
        let woken = await wokenItems(TrackerHolderID(vendor: vendor, sessionID: sessionID), about: items)
        remember(woken, of: Self.trackerSessionKey(Self.trackerSession(vendor: vendor, id: sessionID)), by: waking)
    }

    /// What [holder] woken about [items] is waited on to read: each in the
    /// project whose desk has it held by the holder, or else the holder's
    /// home, the project of its grey row, or else a project whose desk has
    /// the item and something held by the holder. An item closed or gone is
    /// not waited on: the waking it brought was the last about it. Woken
    /// about nothing open, the holder is not held back: nothing it could
    /// read would let it go.
    private func wokenItems(_ holder: TrackerHolderID, about items: Set<Int>) async -> [TrackerWoken] {
        let lease = LeaseHolder.session(vendor: holder.vendor, sessionID: holder.sessionID)
        let key = Self.trackerSessionKey(Self.trackerSession(vendor: holder.vendor, id: holder.sessionID))
        let home = Self.sleepingRow(of: lease, among: shared.snapshot()?.unloadedSessions ?? []).flatMap(Self.home(of:))
        var woken: [TrackerWoken] = []
        for number in items.sorted() {
            var project: String?
            var holding: String?
            for path in Set(trackerState.desks.keys).union(trackerState.projects).sorted() {
                guard let desk = try? sessionTrackerDesk(project: path) else { continue }
                let index = await desk.index()
                if index.item(number)?.session.map(TrackerDesk.holderKey) == TrackerDesk.holderKey(key) {
                    project = path
                    break
                }
                if holding == nil, index.item(number) != nil,
                   index.items.contains(where: { $0.session.map(TrackerDesk.holderKey) == TrackerDesk.holderKey(key) }) {
                    holding = path
                }
            }
            guard let project = project ?? home ?? holding, let desk = try? sessionTrackerDesk(project: project),
                  let mark = await desk.readMark(of: number), mark.open
            else { continue }
            woken.append(TrackerWoken(project: project, number: number))
        }
        return woken
    }

    /// [woken], what holder [key] was woken about by [waking], is waited on
    /// besides what that waking woke it about before.
    private func remember(_ woken: [TrackerWoken], of key: String, by waking: TrackerWaking) {
        guard !woken.isEmpty else { return }
        switch waking {
        case let .loan(lent):
            let there = trackerState.wokenByLoan[key] ?? []
            trackerState.wokenByLoan[key] = there + woken.filter { !there.contains($0) }
            if !lent.isEmpty { trackerState.wokenLends[key, default: []].formUnion(lent) }
        case .bridge:
            let there = trackerState.wokenByBridge[key] ?? []
            trackerState.wokenByBridge[key] = there + woken.filter { !there.contains($0) }
        }
    }

    /// Once a cycle, before the snapshot is made: the notes lent past
    /// `trackerNoteLoan`, or by a helper before this one, go back into the
    /// box, as given back (`trackerNotesReturn`); the bridge's receipts count
    /// their holders woken (`noteBridgeReceipts`); and every holder woken
    /// about an item that closed or is gone is let go of: it may be woken
    /// again.
    func reviewWokenTrackerHolders() async {
        if let box = trackerNoticeBox {
            let now = Self.nanoseconds(dependencies.clock())
            let lender = trackerState.lender
            let loan = UInt64(Self.trackerNoteLoan * 1_000_000_000)
            let back = box.giveBackLent { $0.lender != lender || now > $0.lentAt && now - $0.lentAt > loan }
            if !back.isEmpty { forgetWakings(lentAs: Set(back.keys)) }
            await noteBridgeReceipts(in: box)
        }
        for (key, items) in trackerState.woken {
            var free = false
            for item in items {
                guard let desk = try? sessionTrackerDesk(project: item.project),
                      let mark = await desk.readMark(of: item.number), mark.open
                else {
                    free = true
                    break
                }
            }
            if free, trackerState.woken[key] == items { letGo(key) }
        }
    }

    /// The holder [key] may be woken again: whatever woke it.
    private func letGo(_ key: String) {
        trackerState.wokenByBridge[key] = nil
        trackerState.wokenByLoan[key] = nil
        trackerState.wokenLends[key] = nil
    }

    /// Each receipt the bridge of a session awake left of a waking note it
    /// took (`LeaseNoticeBox.take`) counts its holder woken about the item
    /// the note bade it read (`TrackerState.wokenByBridge`), as if the window
    /// had woken it (finding 4 of the review of task 277), and goes. The
    /// holder's own reading after the bridge took the note took the receipt
    /// first (`noteWokenReading`): it read what the note says, and is not
    /// held back (the third review, finding 3). A receipt stays in the box
    /// till a cycle counts it, a restart of the helper between them too (the
    /// third review, finding 4).
    private func noteBridgeReceipts(in box: LeaseNoticeBox) async {
        let receipts = box.receipts()
        guard !receipts.isEmpty || !trackerState.strayReceipts.isEmpty else { return }
        let holders = await receiptHolders(Set(receipts.map(\.head)), in: box)
        var weighed: [(receipt: LeaseNoticeBox.Receipt, key: String, woken: [TrackerWoken])] = []
        let now = dependencies.clock()
        var stray: [String: Date] = [:]
        for receipt in receipts {
            guard let holder = holders[receipt.head] else {
                let name = receipt.url.lastPathComponent
                let found = trackerState.strayReceipts[name] ?? now
                if now.timeIntervalSince(found) > Self.trackerReceiptPatience {
                    box.discard(receipt)
                } else {
                    stray[name] = found
                }
                continue
            }
            let key = Self.trackerSessionKey(Self.trackerSession(vendor: holder.vendor, id: holder.sessionID))
            weighed.append((receipt, key, await wokenItems(holder, about: receipt.item > 0 ? [receipt.item] : [])))
        }
        trackerState.strayReceipts = stray
        await trackerState.amidBridgeReceipts?()
        // Nothing awaits from here on: a reading of the holder's own after
        // the bridge took the note either took the receipt first, or finds
        // the waking it brings and lets it go.
        for weighed in weighed where box.discard(weighed.receipt) {
            remember(weighed.woken, of: weighed.key, by: .bridge)
        }
    }

    /// The holder of each receipt by the head of its name, the box file of
    /// its session (`LeaseNoticeBox.Receipt.head`): one of the sessions the
    /// registry knows awake, asleep in the grey rows, or holding an item of
    /// a tracker. A head none of them wears is left out.
    private func receiptHolders(_ heads: Set<String>, in box: LeaseNoticeBox) async -> [String: TrackerHolderID] {
        var found: [String: TrackerHolderID] = [:]
        func consider(_ vendor: AgentVendor, _ id: String) {
            guard !id.isEmpty else { return }
            let head = box.file(vendor: vendor, sessionID: id).lastPathComponent
            if heads.contains(head), found[head] == nil { found[head] = TrackerHolderID(vendor: vendor, sessionID: id) }
        }
        guard !heads.isEmpty else { return found }
        for session in sessionRegistry.sessionsAndShape().sessions {
            if let id = session.agentSessionID { consider(session.vendor, id) }
        }
        for row in shared.snapshot()?.unloadedSessions ?? [] {
            if let id = Self.sleepingID(of: row) { consider(row.vendor, id) }
        }
        guard found.count < heads.count else { return found }
        for path in Set(trackerState.desks.keys).union(trackerState.projects).sorted() {
            guard let desk = try? sessionTrackerDesk(project: path) else { continue }
            for item in await desk.index().items {
                guard let session = item.session else { continue }
                let words = session.split(separator: " ", maxSplits: 1)
                guard words.count == 2, let vendor = AgentVendor(rawValue: String(words[0])) else { continue }
                consider(vendor, String(words[1]))
            }
            if found.count == heads.count { break }
        }
        return found
    }

    /// Session [old] of [vendor] went on as [new]: what it was woken about
    /// goes with it, as its notes and the bridge's receipts do
    /// (`handNotices`), so that its reading under the new id lets it go.
    func handWakingsOn(vendor: AgentVendor, from old: String, to new: String) {
        let from = Self.trackerSessionKey(Self.trackerSession(vendor: vendor, id: old))
        let to = Self.trackerSessionKey(Self.trackerSession(vendor: vendor, id: new))
        guard from != to else { return }
        func move(_ memory: inout [String: [TrackerWoken]]) {
            guard let woken = memory.removeValue(forKey: from) else { return }
            let there = memory[to] ?? []
            memory[to] = there + woken.filter { !there.contains($0) }
        }
        move(&trackerState.wokenByBridge)
        move(&trackerState.wokenByLoan)
        if let lends = trackerState.wokenLends.removeValue(forKey: from) {
            trackerState.wokenLends[to, default: []].formUnion(lends)
        }
    }

    /// The caller read item [number] of [project] through describe_tracker:
    /// woken about it, it may be woken again. Only its own reading: another
    /// session's tells nothing of what it read (finding 4 of the review of
    /// task 277). The bridge's receipts of the caller's notes about the item
    /// that were there before the reading ([receipts]) go: it read what those
    /// notes bid, and a cycle counting them after does not hold it back (the
    /// third review, finding 3).
    func noteWokenReading(
        project: String, number: Int, context: RequestContext, receipts: [LeaseNoticeBox.Receipt] = []
    ) async {
        guard let agent = try? await trackerAgent(context) else { return }
        let key = Self.trackerSessionKey(agent.holder)
        var read: [LeaseNoticeBox.Receipt] = []
        let words = agent.holder.split(separator: " ", maxSplits: 1)
        if let box = trackerNoticeBox, words.count == 2, let vendor = AgentVendor(rawValue: String(words[0])) {
            let holder = TrackerHolderID(vendor: vendor, sessionID: String(words[1]))
            let about = receipts.filter {
                $0.item == number && $0.of(box, vendor: vendor, sessionID: holder.sessionID)
            }
            // A note about the item in another project bade it read that one.
            if !about.isEmpty, await wokenItems(holder, about: [number]).allSatisfy({ $0.project == project }) {
                read = about
            }
            // Nothing awaits from here on, as in `noteBridgeReceipts`.
            for receipt in read { box.discard(receipt) }
        }
        if trackerState.woken[key]?.contains(where: { $0.project == project && $0.number == number }) == true {
            letGo(key)
        }
    }

    /// Sets [TrackerState.amidBridgeReceipts]; for tests.
    func setAmidBridgeReceipts(_ step: (@Sendable () async -> Void)?) {
        trackerState.amidBridgeReceipts = step
    }

    /// [date] in nanoseconds since the epoch, as the box writes moments.
    nonisolated static func nanoseconds(_ date: Date) -> UInt64 {
        UInt64(max(0, date.timeIntervalSince1970) * 1_000_000_000)
    }
}
