import Foundation

/// What a tracker folder holds: a task, an epic, a release or a periodic
/// task (task 84).
enum TrackerItemKind: Sendable {
    case task, epic, release, routine

    /// The item's own file in its folder.
    var file: String {
        switch self {
        case .task: "task.md"
        case .epic: "epic.md"
        case .release: TrackerScan.releaseFile
        case .routine: RoutineFormat.file
        }
    }

    /// Every item's file: a folder with one of them holds an item. A
    /// routine's under its name before task 393 too.
    static let files = ["task.md", "epic.md", TrackerScan.releaseFile, RoutineFormat.file, RoutineFormat.formerFile]
}

/// One task, epic or release of a project's tracker, as the scan sees it.
struct TrackerItem: Equatable, Sendable, Codable {
    let number: Int
    /// The folder, relative to `.saqlume/tracker/` (`14-name` or `3-epic/14-name`).
    let folder: String
    let isEpic: Bool
    /// A release: a folder with `release.md`, no tasks inside it. It has no
    /// `status`; its tasks name it by their own `release`.
    var isRelease = false
    /// A periodic task (task 84): a folder with `periodic.md`. It has no
    /// `status` of a task, no stages, epic or release; its own keys are in
    /// [periodic].
    var isRoutine = false
    /// What a periodic task's header says; nil for any other item, which
    /// the wire leaves out.
    var routine: TrackerItemRoutine? = nil
    /// The routine whose run added this task (`routine` of its header,
    /// task 426); nil for any other. On the wire too, left out while nil.
    var routineOrigin: RoutineKey? = nil
    /// A routine's key (task 426): the item is the carrier of a routine's
    /// feed, files and header, which `TrackerIndex.routines` holds by it,
    /// never `items`; its `number` is 0 and means nothing. Nil for any
    /// other item. On the wire as `key`.
    var routineKey: RoutineKey? = nil
    /// The review the app runs of a task (`review_run`, task 390); nil
    /// for none. On the wire too, left out while nil (`ReviewRun+Wire`).
    var reviewRun: ReviewRun? = nil
    /// The number of the epic this task belongs to.
    let epic: Int?
    let title: String
    let status: TrackerStatus?
    let order: Int
    let created: String?
    let closed: String?
    let entries: Int
    let images: Int
    let headerBroken: Bool
    /// Another live folder has the same number.
    let duplicate: Bool
    /// The holder, `<vendor> <session id>`; the lead for an epic.
    let session: String?
    let mode: TrackerMode
    /// The owner's tags of a task, in the order they were written
    /// (`TrackerDocument.tags`); none for an epic.
    var tags: [String] = []
    /// A task's type (`TrackerDocument.taskType`); none for an epic or a
    /// release. On the wire too, left out while nil.
    var type: TrackerTaskType? = nil
    /// A task's field lines as written, `field.<key>: <value>` by key
    /// (`TrackerDocument.fields`, tasks 425 and 492); none for a release
    /// or a periodic task. The window judges them by the declarations of
    /// the summary; the wire leaves out none.
    var fields: [String: String] = [:]
    /// The current stage's key; nil before the first.
    var stage: String? = nil
    /// The stages entered in this cycle, and those skipped.
    var entered: [String] = []
    var skipped: [String] = []
    /// The gate the owner accepted since the item last entered it. On the
    /// wire too, left out while nil: a window shows a task accepted on its
    /// last stage as waiting for its session, not for the owner. An older
    /// window reads past the key, a newer one takes none from an older
    /// helper as no acceptance.
    var accepted: String? = nil
    /// The session told of the owner's acceptance of a task's last stage
    /// (`TrackerDocument.heard`): a window shows the task accepted while it
    /// lives. On the wire too, left out while nil; with none, from an older
    /// helper too, a window asks after the holder.
    var heard: String? = nil
    /// The gate an epic or a release waits at.
    var atGate: String? = nil
    /// Whether the header carries the `workflow` mark (a new item).
    var marked = false
    /// The number of the wait the item is in (`TrackerDocument.waitSince`).
    var waitSince: Int? = nil
    /// The wait a task at work is in while it stands on a gate the owner
    /// let it go on at with Continue, the session's call answered: their
    /// acceptance of the gate is still open there (task 231, Б1, and its
    /// first review, finding 8). Nil otherwise, which the wire leaves out.
    var resumedWait: Int? = nil
    /// The number of the release a task is in (the header's `release`),
    /// its first one.
    var release: Int? = nil
    /// The other releases the task is in (the header's `also_in`, task
    /// 420), in order; nil for none, which the wire leaves out.
    var alsoIn: [Int]? = nil
    /// Whether a release is the next one (the header's `next`).
    var next = false
    /// The number of the release a task was found in (the header's
    /// `found_in`).
    var foundIn: Int? = nil
    /// The tasks a waiting task waits on still (`TrackerDocument.waits`,
    /// task 135); none for any other.
    var waits: [Int] = []
    /// When the task's wait ended with nobody to tell
    /// (`TrackerDocument.woke`): the window shows it to the owner.
    var woke: String? = nil
    /// The item's offers to the owner, each with where it stands
    /// (`TrackerDocument.offers`, task 167), in their order; nil for none,
    /// which the wire leaves out.
    var offers: [TrackerItemOffer]? = nil
    /// The item's file and the names in its folder, as the scan found them
    /// (`TrackerScan.stamp`): another stamp is another text, header or
    /// file of this item, whatever wrote it. An edit made in an editor
    /// changes nothing else the scan reads, and the window reads a tab's
    /// task again by its own stamp, not on a change of a neighbour's (task
    /// 159). Nil for an archived item, which nothing edits; optional
    /// so that a decoded item without it reads, as an older one does.
    var stamp: String? = nil
    /// A task's counts on the stage with limits it stands on or stopped at
    /// (task 72); nil when it has none, which the wire leaves out.
    var limits: TrackerItemLimits? = nil
    /// The session that held a closed item when it closed
    /// (`TrackerDocument.heldBy`, task 182): its archive row keeps it. On
    /// the wire too, left out while nil.
    var heldBy: String? = nil
    /// The sessions that held the item and let go of it
    /// (`TrackerDocument.heldBefore`, task 182).
    var heldBefore: [String] = []
    /// The place of its close among those held by a session
    /// (`TrackerDocument.closeOrder`, task 182); nil while open, for one
    /// closed with nobody holding it and for one closed before the key. On
    /// the wire too, left out while nil.
    var closeOrder: Int? = nil
    /// The root process of the holder and of `heard`
    /// (`TrackerDocument.sessionProcess`, task 179). On the wire too.
    var sessionProcess: ProcessIdentity? = nil
    var heardProcess: ProcessIdentity? = nil
    /// What the session advises the owner to press on the wait it handed
    /// the item over in, `accept` or `skip`, and why
    /// (`TrackerDocument.advice`, task 267). On the wire too, left out
    /// while nil.
    var advice: String? = nil
    var adviceReason: String? = nil
    /// How many of the owner's comments on the changes of a task are open
    /// (`TrackerLineComments`, task 382): said beside the acceptance. On the
    /// wire too, left out while nil: none, or a file that cannot be read.
    var openComments: Int? = nil

    /// A new field of the item goes here too, or it is lost from the wire.
    private enum CodingKeys: String, CodingKey {
        case number, folder, isEpic, epic, title, status, order, created, closed, entries
        case images, headerBroken, duplicate, session, mode, tags, type, fields
        case stage, entered, skipped, accepted, heard, atGate, marked, waitSince, resumedWait
        case isRelease, release, alsoIn, next, foundIn, waits, woke, offers, stamp, limits
        case heldBy, heldBefore, closeOrder, sessionProcess, heardProcess, advice, adviceReason
        case openComments
        case isRoutine, routine, routineOrigin, reviewRun
        case routineKey = "key"
    }

    var kind: TrackerItemKind {
        isEpic ? .epic : isRelease ? .release : isRoutine ? .routine : .task
    }

    /// The item's own file in its folder.
    var file: String { kind.file }

    /// A task done or dropped, or a periodic task closed: what goes into the
    /// archive alone.
    var isClosedTaskOrRoutine: Bool {
        // Not while a run goes on: it ends `closed by owner` first, and
        // its line goes into the history the archive keeps.
        if isRoutine { return routine.map { $0.status.isClosed && $0.run == nil } ?? false }
        return kind == .task && (status == .done || status == .dropped)
    }

    /// Every release the task is in: `release`, then `alsoIn`.
    var releases: [Int] { (release.map { [$0] } ?? []) + (alsoIn ?? []) }

    /// The numbers of the offers that wait for the owner's decision.
    var openOffers: [Int] { (offers ?? []).filter { $0.state == .open }.map(\.number) }
}

/// A periodic task's header as the list carries it (task 84): the window
/// draws its row and its tab from it.
struct TrackerItemRoutine: Equatable, Sendable, Codable {
    var status: RoutineStatus
    var rule: String?
    var zone: String?
    var next: String?
    var nextReason: String?
    var runner: RoutineRunner
    var command: String?
    /// Where the command runs, as the header has it (task 522); nil in the
    /// background.
    var place: String?
    var agent: String?
    var login: String?
    var model: String?
    /// The limit of a run, seconds; 0 when the header names none.
    var limit: Int
    /// The run going on: its id, phase, start and the start of its phase.
    var run: String?
    var phase: RoutinePhase?
    var runStarted: String?
    var phaseStarted: String?
    var runs: Int
    /// The edit a session proposed that waits for the owner (task 334):
    /// the chat's list of what waits finds a session's own by it, with no
    /// feed read.
    var editOpen: TrackerItemEditOpen?
    /// The condition over the rule, `when: away` (task 152).
    var when: RoutineCondition?
    /// What its run does once the owner is back, `on_return`; nil for the
    /// setting's.
    var onReturn: AwayReturn?
    /// The due moment of a run waiting in phase `away`.
    var due: String?

    /// A run is going that has begun: one waiting in phase `away` has not,
    /// and Run now starts it rather than being refused (task 152).
    var isRunning: Bool { run != nil && phase != .away }

    /// The terminal its command runs in (`TrackerDocument.routineTerminalPlace`);
    /// nil in the background.
    var terminalPlace: RoutinePlace? {
        guard runner == .command, let rule, case let .success(read) = RoutineRule.parse(rule, zone: zone),
            read.isManual
        else { return nil }
        return place.flatMap(RoutinePlace.init(rawValue:))
    }

    init?(_ doc: TrackerDocument, zone writing: TimeZone = .current) {
        guard let status = doc.routineStatus, let runner = doc.routineRunner else { return nil }
        self.status = status
        rule = doc.nonEmpty("rule")
        zone = doc.nonEmpty("zone")
        next = doc.nonEmpty("next")
        nextReason = doc.routineNextReason
        self.runner = runner
        command = doc.routineCommand
        place = doc.routinePlace
        agent = doc.routineAgent
        login = doc.routineLogin
        model = doc.routineModel
        limit = doc.routineLimit ?? 0
        let going = doc.routineRun
        run = going?.id
        phase = going?.phase
        runStarted = going.map { RoutineFormat.stamp($0.started, zone: writing) }
        phaseStarted = going.map { RoutineFormat.stamp($0.phaseStarted, zone: writing) }
        runs = doc.routineRuns
        when = doc.routineWhen
        onReturn = doc.routineOnReturn
        due = going.flatMap { $0.phase == .away ? RoutineFormat.stamp($0.due, zone: writing) : nil }
        editOpen = doc.openEdit.flatMap { open in
            RoutineEdits.edits(in: doc).first { $0.number == open }.map {
                TrackerItemEditOpen(number: open, session: $0.session, title: $0.reason)
            }
        }
    }
}

/// A periodic task's edit waiting for the owner, as the list carries it:
/// its number, the id of the session that proposed it (`claude <id>`) and
/// its reason.
struct TrackerItemEditOpen: Equatable, Sendable, Codable {
    var number: Int
    var session: String?
    var title: String
}

/// A task's counts on one stage (task 72), as the list carries them: the
/// stage it stopped at, else the one it stands on; the round it is in, the
/// seconds of work the header holds (the clock's last ten minutes not yet
/// in), what the owner added, and why it stopped, when it did. The stage's
/// limits are the workflow's (`rounds`, `limit` of its marks).
struct TrackerItemLimits: Equatable, Sendable, Codable {
    let stage: String
    let round: Int
    let worked: Int
    let extraRounds: Int
    let extraSeconds: Int
    let over: String?
    /// The results of review handed on the stage (task 269), nil for a
    /// stage without findings or a task from before them.
    var reviewed: Int? = nil

    /// The counts of task [doc], nil when it has none on its stage and has
    /// not stopped.
    init?(_ doc: TrackerDocument) {
        let stop = doc.over
        guard let stage = stop?.stage ?? doc.stage else { return nil }
        let count = doc.stageCounts[stage]
        guard count != nil || stop != nil else { return nil }
        self.stage = stage
        round = TrackerStageLimits.rounds(count, onIt: doc.stage == stage)
        worked = count?.worked ?? 0
        extraRounds = count?.extraRounds ?? 0
        extraSeconds = count?.extraSeconds ?? 0
        over = stop?.reason.rawValue
        reviewed = count?.reviewed
    }
}

/// One offer of an item as the list carries it (task 167): its number and
/// where it stands.
struct TrackerItemOffer: Equatable, Sendable, Codable {
    let number: Int
    let state: TrackerOfferState

    /// [states] as the list carries them, in the offers' order; nil for none.
    static func list(_ states: [Int: TrackerOfferState]) -> [TrackerItemOffer]? {
        states.isEmpty ? nil : states.keys.sorted().map { TrackerItemOffer(number: $0, state: states[$0]!) }
    }
}

/// Whether a tracker can keep its history (`TrackerHistory`), which every
/// change of it needs.
enum TrackerGitState: String, Sendable {
    case ok
    /// No git on this Mac: the tracker is read, not changed.
    case missing
    /// The project's own git tracks `.saqlume`, so no history of its own is
    /// started there.
    case inProjectGit = "in_project_git"
}

/// The result of scanning `<project>/.saqlume/`: its tracker and routines.
struct TrackerIndex: Equatable, Sendable {
    let project: String
    /// Whether the project has a tracker, `.saqlume/tracker/`.
    let exists: Bool
    /// Epics and loose tasks in order, each epic followed by its tasks.
    let items: [TrackerItem]
    /// Old folder path to new folder path, both relative to `.saqlume/tracker/`.
    let aliases: [String: String]
    /// The largest number seen: folders, symbolic links and `.last-number`.
    /// It gives no number out; an old tracker's first `.last-number` is it.
    let highestNumber: Int
    /// The highest number given out, as `.last-number` says; nil when the
    /// file is missing or does not read as a number.
    let lastNumber: Int?
    let notes: String?
    /// The names in each item's folder, by the folder, sorted: never on the
    /// wire, only so that a file laid or taken away by hand is a change and
    /// an open tab reads its folder again (codex review 2026-11-30,
    /// finding 6).
    var contents: [String: [String]] = [:]
    /// Whether there is a `.saqlume` with no tracker in it (task 616): its
    /// routines go on without one.
    var hasBareHome = false
    /// Whether the project has a `.saqlume`: routines need no more.
    var hasHome: Bool { exists || hasBareHome }
    /// What the desk found of git; the scan alone says `ok`.
    var git: TrackerGitState = .ok
    /// Whether the project's git sees `.saqlume` in spite of the line in its
    /// `info/exclude`, and `git add -A` would take it (`ProjectExclude`).
    var isSeenByGit = false
    /// The routines (task 426), apart from `items`.
    var routines: RoutineIndex = .empty
    /// The archive of closed routines the desk read (task 426); nil before
    /// it is read, or when it does not read.
    var routineArchive: RoutineArchive? = nil
    /// The archive index the desk read; nil before it is read, or when it
    /// is broken and no version of it in the history reads.
    var archive: TrackerArchive? = nil
    /// Whether changes that write the archive index may go: false while it
    /// is broken.
    var archiveWritable = true
    /// The size, modification time and inode of `.saqlume/tracker/workflow.md`, or
    /// of the file a link there leads to; nil when there is none. Never on
    /// the wire: an edit of the file outside is a change of the index, as an
    /// edit of a task is.
    var workflowFile: [Int64]? = nil
    /// The same of every entry of `.saqlume/tracker/types/`, by its name — the files
    /// of the project's types and their icons (task 424) — as `lstat` sees
    /// it; nil when there is no folder. Never on the wire, as
    /// `workflowFile`.
    var typesFiles: [String: [Int64]]? = nil

    func item(_ number: Int) -> TrackerItem? {
        items.first { $0.number == number }
    }

    /// Live routine [key]'s item.
    func routine(_ key: RoutineKey) -> TrackerItem? { routines.live[key] }

    /// The deferred tasks a session's search finds, by the archive's rule
    /// (`TrackerSearch`), with the fields [declared] gives a task; the
    /// larger number first, at most [limit] (task 76).
    func deferredTasks(
        matching query: String, limit: Int, declared: (TrackerItem) -> [TrackerTypeField] = { _ in [] }
    ) -> [TrackerItem] {
        let search = TrackerSearch(query)
        let deferred = items.filter { $0.kind == .task && $0.status == .deferred }
            .sorted { $0.number > $1.number }
        let found = deferred.filter { item in
            search.finds(number: item.number, title: item.title, values: item.fields) { declared(item) }
        }
        return Array(found.prefix(max(limit, 0)))
    }

    /// The number the next task or epic gets.
    func nextNumber() -> Int {
        let last = lastNumber ?? 0
        return last == Int.max ? Int.max : last + 1
    }
}
