#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
#if canImport(os)
import os
#endif

/// A task of a To Do file moved into the tracker.
struct TrackerImportTask: Equatable, Sendable, Codable {
    let title: String
    let body: String?
}

/// A section of a To Do file moved into the tracker as an epic.
struct TrackerImportEpic: Equatable, Sendable, Codable {
    let title: String
    let tasks: [TrackerImportTask]
}

/// Who writes: `holder` is the header's `session` value, `author` the
/// feed's heading word, `process` the root of the session's process when
/// the helper knows it: an id `/clear` handed on is the new one only for a
/// call from the process it went on in (task 179). A caller with none — a
/// thread on Codex's shared server, a case — reads the hand-overs as before.
struct TrackerAgent: Equatable, Sendable {
    let holder: String
    let author: String
    /// The root of the caller's process; nil when unknown — a thread on
    /// Codex's shared server (`TrackedAgentSession.ownProcess`).
    var process: ProcessIdentity? = nil

    /// The caller as the desk writes it into what it takes.
    var held: TrackerHeld { TrackerHeld(id: holder, process: process) }

    /// The session's name as the owner gave it, without the word `session`.
    var title: String {
        author.hasPrefix("session ") ? String(author.dropFirst("session ".count)) : author
    }

    /// [title] as the desk's notes say it: a note tells its reason or the
    /// owner's words by the first `: ` past the name, so a colon the name
    /// has before a space or at its end is written ` - `. Only for a text;
    /// who writes and who holds go by `author` and `holder`.
    var name: String {
        title.replacingOccurrences(of: #"\s*:+(?:\s+|$)"#, with: " - ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The owner's words a session heard in its console, and when the helper
/// heard them (task 187).
struct TrackerHeardWords: Equatable, Sendable {
    let words: String
    let at: Date
}

/// A holder as a header names it: the session's `<vendor> <id>` and the root
/// of its process (`session_process`), nil when unknown — a thread on
/// Codex's shared server, a header written before task 179. Who holds it
/// goes by `heldBy`.
struct TrackerHeld: Equatable, Sendable {
    let id: String
    var process: ProcessIdentity? = nil
}

extension TrackerDocument {
    /// The holder, the epic's or the release's lead.
    var held: TrackerHeld? { session.map { TrackerHeld(id: $0, process: sessionProcess) } }
    /// The session told of the owner's acceptance (`heard`).
    var heardHeld: TrackerHeld? { heard.map { TrackerHeld(id: $0, process: heardProcess) } }

    mutating func setHolder(_ held: TrackerHeld) {
        set("session", held.id)
        setProcess("session_process", held.process)
    }

    mutating func setHeard(_ held: TrackerHeld) {
        set("heard", held.id)
        setProcess("heard_process", held.process)
    }

    /// Takes the holder out, its process with it.
    mutating func dropHolder() {
        header.removeAll { ["session", "session_process"].contains($0.key) }
        unsend()
    }

    private mutating func setProcess(_ key: String, _ process: ProcessIdentity?) {
        if let process { set(key, process.written) } else { header.removeAll { $0.key == key } }
    }
}

extension TrackerItem {
    var held: TrackerHeld? { session.map { TrackerHeld(id: $0, process: sessionProcess) } }
    var heardHeld: TrackerHeld? { heard.map { TrackerHeld(id: $0, process: heardProcess) } }
}

/// What a session is to hear of a change of an item's status, stage or gate
/// (the design's "Events"): chosen in the change, by the workflow it was
/// given and the holder before it. `session` is the live holder to hear it,
/// nil when there is none or it is gone: then a text of the cycle is already
/// in the item's feed, written in the same change. `id` is the item's number
/// and its count of events (the header's `events`, which the same write
/// raises): never given twice, so a session that hears it twice knows by
/// the `[event <id>]` its `text` starts with.
struct TrackerStageEvent: Equatable, Sendable {
    let id: String
    let number: Int
    let session: String?
    let text: String
    /// The process of the holder [session] names, when known: the note of
    /// the event is for its calls only (task 179).
    var process: ProcessIdentity? = nil
}

/// Where the bytes of a file a session puts into a task come from.
enum TrackerFileSource: Equatable, Sendable {
    /// A regular file at an absolute path; a link is refused.
    case copy(path: String)
    case text(String)
}

/// A file of `.saqlume/tracker/` a change of the files of types writes (step 8 of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`): its path relative
/// to `.saqlume/tracker/`, the bytes it had when the change was made of it (nil:
/// none were there), and its new bytes.
struct TrackerFileWrite: Equatable, Sendable {
    let file: String
    let was: Data?
    let bytes: Data
}

/// A file of `.saqlume/tracker/` a change of the files of types deletes, with the
/// bytes it had when the change was made of it.
struct TrackerFileRemoval: Equatable, Sendable {
    let file: String
    let was: Data
}

/// The tasks that go by a type (task 534): the open ones, how many closed
/// ones have it, and whether every task there is could be asked.
struct TrackerTypeUse: Sendable {
    let live: [TrackerItem]
    let closed: Int
    let known: Bool

    /// No task has the type: its file may go.
    var unused: Bool { known && live.isEmpty && closed == 0 }
}

/// One change the owner's window or a session asks of a project's tracker.
enum TrackerChange: Equatable, Sendable {
    /// The `.saqlume/tracker/` folder with an empty `notes.md`.
    case create
    /// `after` nil puts the task last in its list. `slug` names its folder
    /// after its number, as `renameFolder` would; nil, or one with nothing
    /// left, takes the title's. `tags` go into its header as `setTags`
    /// writes them: «теги можно добавить сразу при создании» (the owner,
    /// 2026-12-01, task 50). `type` is its kind, the first type that
    /// applies of [workflow]'s list when left out: a task always has one
    /// (the owner, 2026-12-04, task 82), and one of that list (task 424);
    /// `deferred` makes it put off from the start (task 76). `workflow` nil
    /// is the standard in English.
    case addTask(
        epic: Int?, title: String, body: String?, after: Int?, slug: String? = nil,
        tags: [String] = [], type: TrackerTaskType? = nil, deferred: Bool = false,
        workflow: TrackerWorkflowChoice? = nil)
    /// `after` nil puts the epic last; `slug` as a task's.
    case addEpic(title: String, body: String? = nil, after: Int?, slug: String? = nil)
    case edit(number: Int, title: String?, body: String?)
    /// `seen` is what the window asked the owner about before closing an
    /// epic: the epic's tasks on review, which close with it. Another list
    /// on the desk is `stageStale`; nil checks nothing. `workflow` gives the
    /// stages and the texts of the events; nil is the standard in English.
    case setStatus(
        number: Int, status: TrackerStatus, seen: [Int]? = nil,
        workflow: TrackerWorkflowChoice? = nil)
    /// The owner's "Waits on…": task `number`, not closed, waits on the
    /// tasks `waits` (task 135). Its holder lets go of it, its stage stays;
    /// a new list on a waiting task takes the place of the old one.
    case setWaits(number: Int, waits: [Int])
    /// The owner opened the task's tab: its `woke` goes, as the panel's
    /// note that its wait ended (task 135). Nothing is written without one.
    case lookedAt(number: Int)
    /// `images` are absolute paths; the files are copied into the item's folder.
    /// So are `files`, any regular files up to `largestImage` (or links to
    /// one), each under its own name made safe for a link (`ownFileName`),
    /// with `-2`, `-3` before the extension when the name is taken, and
    /// shown by a link `[name](name)` after the pictures: «файлы в
    /// комментарии» (the owner, 2026-11-30, task 44). `workflow` tells
    /// whether an epic waits where the owner's words pass it, for whom a
    /// comment on it naming no task is said to (`epicAddressee`, task 213);
    /// nil is the standard in English.
    /// With [to], the helper's to give, a comment on an item at work in a
    /// live session goes to that session, and is named so until it answers
    /// it (task 447).
    case comment(
        number: Int, text: String, images: [String], files: [String] = [],
        workflow: TrackerWorkflowChoice? = nil, to: TrackerSentTo? = nil)
    /// Order and epic: `after` nil puts the item first in its list; another
    /// `epic` moves its folder.
    case place(number: Int, epic: Int?, after: Int?)
    /// The slug goes through `TrackerSlug.make`; one with nothing left renames
    /// nothing.
    case renameFolder(number: Int, slug: String)
    /// Loose tasks first, then each epic with its tasks, in the given order,
    /// each task of the first type that applies of [workflow]'s list.
    case importTodo(
        epics: [TrackerImportEpic], tasks: [TrackerImportTask], workflow: TrackerWorkflowChoice? = nil)
    /// The rows of the index without a cycle get their kind, tags and
    /// stages from their snapshots, the cycle by `workflow`
    /// (`fillOldArchiveRows`, task 82). The helper's own, after a list of
    /// the window's that saw such rows; no route makes it.
    case fillArchive(workflow: TrackerWorkflowChoice?)
    /// A session read the item's first `entries` entries: the header's
    /// `read` grows to that, when an entry of the owner's is among those
    /// it adds. Nothing is written otherwise, nor for a broken header.
    /// By the session the owner's comments go to, [addressee], the ones sent
    /// to it are seen (`TrackerDocument.seen`, task 447).
    case markRead(number: Int, entries: Int, addressee: Bool = false)
    /// Removes entry `entry` of the item's feed, counted from 0, with the
    /// pictures only it showed. `at` and `author` are its heading as the
    /// window read it: a feed changed since is refused, not guessed at.
    case deleteEntry(number: Int, entry: Int, at: String, author: String)
    /// Changes entry `entry` of the item's feed, named as `deleteEntry`
    /// names it: with `text`, its words become `text`, followed by the
    /// pictures of `keep` it showed and the copies of `images`; without,
    /// only the pictures not in `keep` leave it. An entry left with nothing
    /// goes. A reply keeps its quote. `files` go as a comment's do, and only
    /// with `text`. `to` as a comment's: an entry the session answered while
    /// the owner was changing it is sent to it again (task 447).
    case editEntry(
        number: Int, entry: Int, at: String, author: String, text: String?, keep: [String],
        images: [String], files: [String] = [], to: TrackerSentTo? = nil)
    /// Deletes file `name` from the item's folder, with its name from the
    /// header's `agent_files` and every note `file <name> by …` from the
    /// feed: «а как удалить файл из задачи?» (the owner, 2026-11-30). A file
    /// already gone still loses its notes. The item's own file, a name with
    /// a slash and a picture the request or a comment shows are refused.
    case deleteFile(number: Int, name: String)
    /// A comment that answers entry `entry`, named as `deleteEntry` names
    /// it: it starts with a quote of it. `workflow` as a comment's.
    case reply(
        number: Int, text: String, images: [String], entry: Int, at: String, author: String,
        files: [String] = [], workflow: TrackerWorkflowChoice? = nil, to: TrackerSentTo? = nil)
    /// The work mode of an epic or of a task started on its own. The same
    /// mode again writes nothing.
    /// A change to auto lets the waits at intermediate gates in its reach
    /// go on (`gate <key> passed: mode auto`).
    case setMode(number: Int, mode: TrackerMode, workflow: TrackerWorkflowChoice? = nil)
    /// The owner's tags of a task, as a whole: none takes the key away. The
    /// same tags again write nothing.
    case setTags(number: Int, tags: [String])
    /// The owner's kind of a task: a type that applies of [workflow]'s list
    /// (task 424). Nil, which the wire still reads, is refused (`badType`):
    /// a task keeps its kind (task 82). The same type again writes nothing
    /// (task 76), one off the list too.
    case setType(number: Int, type: TrackerTaskType?, workflow: TrackerWorkflowChoice? = nil)
    /// The values of fields of task [number] (task 425,
    /// `docs/records/2026-12-22-type-fields-design.md`): each key a field
    /// of the type the task goes by in [workflow], each value as the window
    /// or a session gives it (`TrackerTypeField.normalized`), null taking
    /// it away. All in one commit or nothing. [expected], when given, is
    /// what the one who edits saw of the fields: one that differs from what
    /// the header has now refuses the edit (`fieldChanged`). The same
    /// values again write nothing. [by] is a session's edit, which a field
    /// of the owner's refuses (`fieldOwnerOnly`) and another live session's
    /// task too (`taken`), [expecting] the holder the caller saw; the
    /// owner's edit tells a live holder.
    case setFields(
        number: Int, values: [String: JSONValue], expected: [String: JSONValue]?, by: TrackerAgent? = nil,
        expecting: TrackerHeld? = nil, workflow: TrackerWorkflowChoice? = nil)
    /// The owner lets an epic's lead go: the epic has no lead, and the tasks
    /// the same session held lose it too (working becomes open, review stays).
    case letGo(epic: Int)
    /// The owner removed the session [holder] names (`claude <id>` |
    /// `codex <thread>`), which will never come back: everything it held —
    /// tasks, epics, releases — loses it, as `letGo(epic:)` lets an epic's
    /// lead go (working becomes open, review stays, a lead waits at no
    /// gate). Nothing held is no change (task 193). [process] is the root
    /// of the row's process, when the window knows it: what another running
    /// process holds under the same id is that process's and stays
    /// (`heldBy`, task 179).
    case releaseHolder(holder: String, process: ProcessIdentity? = nil)
    /// The owner removes an item with its folder and the links its old
    /// names left. An epic goes with its tasks when `withTasks`; without,
    /// they first come out of it to where it stood, in their order. The
    /// number is not given out again (`TrackerScan.lastNumberFile`). A
    /// release goes only open and with no task, live or archived, and not
    /// while releases are off in `workflow` (nil the standard): no task is
    /// left naming a release that is gone.
    case remove(number: Int, withTasks: Bool, workflow: TrackerWorkflowChoice? = nil)
    /// The owner brings an archived task or epic back into the open list
    /// from its snapshot, with its number: last in its epic when that is
    /// open, else last at the top. An epic comes back without its tasks.
    /// [tip] is where its new work starts from (`TrackerMainTip`).
    case reopen(number: Int, tip: TrackerMainTip = .own)
    /// The owner forgets an archived row; the history keeps it, and the
    /// number is not given out again. An epic's tasks lose their epic, or
    /// go too when `withTasks`.
    case forget(number: Int, withTasks: Bool)
    // The changes below are a session's, not the window's: they are not on
    // the window's wire.
    /// A held item's holder changes `from` to `to`, as `/clear` moves a
    /// session's id; no note: it is the same session. `process` is the root
    /// of the process `to` lives in, when the helper knows it. Never from
    /// the wire. [bare] false keeps what stands under `from` with no
    /// process: another running process carries `from` too (task 179).
    case rekeyHolder(from: String, to: String, process: ProcessIdentity? = nil, bare: Bool = true)
    /// Every `rekeyHolder` of one cycle at once: who held an item before,
    /// and the archive's rows, are renamed by one mapping of all of them, so
    /// a ring of moves (`A → B` in one process, `B → A` in another) swaps
    /// them instead of folding them under one id (task 179). Never from the
    /// wire.
    case rekeyHolders([TrackerRekey])
    /// A comment of a session's.
    /// A session's entry; [foreign] when another session than the one at
    /// work on the item wrote it (task 252).
    case post(number: Int, by: TrackerAgent, text: String, foreign: Bool = false)
    /// The owner's words to the session `holder`, typed into its console:
    /// an entry of the owner's in the feed of the item it holds, read at
    /// once when no other of theirs waits there, for the session has them.
    /// Its lines naming no task are said to `addressee`, the one task on
    /// review they could approve when typed (`addressed`), 0 for none, each
    /// line by itself (`ownersLines`, task 170); without it,
    /// to the one task on review of this desk's that `holder` holds or
    /// whose epic it leads, and to none when there are more. The helper
    /// names it, having looked at every project and who is live.
    /// Nothing is written when another session holds the item now, or none
    /// does. `process` is the session's the words were typed into.
    /// `workflow` tells, without `addressee`, whether an epic `holder` leads
    /// waits where the owner's words pass it (`onReview`, task 213); nil is
    /// the standard in English. `pictures` are the files of the pictures
    /// sent with the words: one that cannot be copied is passed over, and
    /// the words are written all the same (task 401).
    case ownerSaid(
        number: Int, holder: String, text: String, addressee: Int? = nil,
        process: ProcessIdentity? = nil, workflow: TrackerWorkflowChoice? = nil, pictures: [String] = [])
    /// `status` is working, review or open. `expecting` is the holder the
    /// caller saw: another one in the header now is `taken`. Review hands
    /// over a task working or on review that the session holds, or one of
    /// the epic it leads that nobody else holds; anything else is
    /// `notHeld`. `workflow`
    /// gives the stage rules and texts; nil is the standard in English.
    /// done closes on the owner's words the tracker reads itself
    /// (`ownerApproval`, task 170), and an epic its lead closes on the
    /// owner's verdict on its summary (`epicVerdict`, task 233). `waiting` sets the task to wait on the
    /// tasks `waits` (`agentWait`, task 135); `quote` is the owner's words
    /// since the handing over, for a task on review, and nothing else.
    /// `reason`, with review, is why the session calls the owner: it hands
    /// the task over on any stage and in any mode, and the task stops there
    /// (`over: <stage> stuck`, task 72). `advice`, with review, is what the
    /// session advises the owner to press on the acceptance, and why (task
    /// 267).
    case agentStatus(
        number: Int, by: TrackerAgent, status: TrackerStatus, slug: String?, expecting: TrackerHeld?,
        workflow: TrackerWorkflowChoice? = nil, quote: String? = nil, waits: [Int] = [],
        reason: String? = nil, advice: TrackerStageAdvice? = nil, outcome: TrackerStageOutcome = .unasked,
        files: [String]? = nil, composition: [Int]? = nil)
    /// `set_stage` of a session: the item goes onto stage `stage` of its
    /// cycle in `workflow` by the stage rules (`TrackerStageRules.move`),
    /// stages passed over skipped for the reason `skip`. Only the holder
    /// moves it, or the epic's lead a task of the epic nobody else holds;
    /// `expecting` is the holder the caller saw, as for `agentStatus`. A
    /// step forward from a gate the task waits at, or one past a stop at a
    /// stage's limit, goes on the owner's words the tracker reads itself
    /// (tasks 72 and 170). `rework` marks a step onto the gate the task
    /// waits at as the owner's asking to change the work there (task 269):
    /// its note says so, and a step anywhere else passes it over.
    case agentStage(
        number: Int, by: TrackerAgent, stage: String, skip: String?,
        workflow: TrackerWorkflowChoice, expecting: TrackerHeld? = nil, rework: Bool = false,
        outcome: TrackerStageOutcome = .unasked, files: [String]? = nil, tip: TrackerMainTip = .own)
    /// `start_review` of a session (task 390): the app reviews the task's
    /// stage (`startReview`).
    case startReview(
        number: Int, by: TrackerAgent, start: ReviewStart, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved, expecting: TrackerHeld? = nil)
    /// What happened to run [run] of the review the app runs
    /// (`changeReview`). The helper's own, or the owner's press; no session
    /// makes it.
    case reviewRun(
        number: Int, run: String, change: ReviewRunChange, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved)
    /// The owner's "Accept stage" (and "Accept" on a task's last stage):
    /// taken only while the item still waits at gate `stage` in the wait
    /// numbered `since` (`TrackerDocument.waitSince`), else `stageStale`
    /// with nothing written. `composition` is the tasks the window showed
    /// of a release at its gate before the last stage, which needs it:
    /// another set on the desk, or none, is `stageStale`; other items and
    /// gates do not read it. `skip` is the next stage when the owner lets
    /// the session pass it over (task 267): an optional one, not the last.
    case acceptStage(
        number: Int, stage: String, since: Int, composition: [Int]? = nil,
        workflow: TrackerWorkflowChoice? = nil, skip: String? = nil)
    /// The owner's answer to the stop of task `number` at stage `stage`
    /// (task 72), the wait `since` being the one the window showed: another
    /// one, or no stop there, is `stageStale`. Stop holds a task whose time
    /// ran out and tells its holder to stop; one more and anew let it go on
    /// (`TrackerStageLimits.oneMore`, `anew`). A stop the session called
    /// itself goes on with its count as it is on one more.
    case stageLimit(
        number: Int, stage: String, since: Int, action: TrackerLimitAction,
        workflow: TrackerWorkflowChoice? = nil)
    /// A tick of the stages' clocks (task 72): every task working on a stage
    /// with a time limit whose holder is among `busy` (holders as a header
    /// writes them, any case) counts the time since the last tick or since
    /// a change wrote its clock, none past `TrackerDesk.longestTick`. The
    /// count is the desk's, in memory; it goes
    /// into the header's `worked` every `clockFlush` seconds, when the task
    /// leaves the stage or work, and when the time runs out: then the task
    /// stops for time (`over: <stage> time`, a new wait) and its holder hears
    /// it. Nothing to write is nothing written.
    case stageClock(
        busy: Set<String>, processes: [ProcessIdentity: Bool] = [:], workflow: TrackerWorkflowChoice? = nil)
    /// The owner's "Return" to stage `stage`: the current stage or one
    /// before it. A task becomes returned, an epic leaves its gate; `text`,
    /// when given, is the owner's comment, first in the feed, `images` and
    /// `files` its pictures and files, copied as a comment's are (task 647).
    case returnToStage(
        number: Int, stage: String, text: String?, images: [String] = [], files: [String] = [],
        workflow: TrackerWorkflowChoice? = nil)
    /// The owner's comments on the lines a task changed, sent together
    /// (`sendLineComments`, task 382); [returning], a stage's key, returns
    /// the task to it by the same change. [starts], the helper's to give,
    /// names the boundaries of the work the comments' places name. [to] as a
    /// comment's.
    case lineComments(
        number: Int, packet: TrackerLinePacket, returning: String?, starts: [Int: String] = [:],
        workflow: TrackerWorkflowChoice? = nil, to: TrackerSentTo? = nil)
    /// `answer_comments` of a session (`answerLineComments`).
    case answerLineComments(number: Int, by: TrackerAgent, answers: [TrackerCommentAnswer], expecting: TrackerHeld?)
    /// The owner closes such a comment, or opens it again.
    case closeLineComment(number: Int, comment: Int, closed: Bool)
    /// `set_release closed` of the release's lead: on its last stage, with
    /// the composition the owner accepted, every task of it done; the
    /// release goes into the archive (`TrackerDesk.closeRelease`).
    case closeRelease(number: Int, by: TrackerAgent, workflow: TrackerWorkflowChoice? = nil)
    /// `take_release`: the session becomes the release's lead, as `take_task`
    /// makes it an epic's (`TrackerDesk.takeRelease`). `expecting` is the
    /// holder the caller saw, as for `agentStatus`.
    case takeRelease(
        number: Int, by: TrackerAgent, expecting: TrackerHeld? = nil, workflow: TrackerWorkflowChoice? = nil)
    /// `set_release {title}` of the release's lead: its title, the version
    /// (`TrackerDesk.setReleaseTitle`).
    case setReleaseTitle(number: Int, title: String, by: TrackerAgent, workflow: TrackerWorkflowChoice? = nil)
    /// A task whose feed starts with the note `added by <name>`; `type`
    /// (a feature when left out), `tags` and `deferred` as the owner's
    /// `addTask` (task 76). `from` is the main checkout of another project
    /// the session works in (task 93): the task is deferred whatever
    /// `deferred` says, its feed starts with `added from <from> by <name>`,
    /// and its header names the session in `added_by`.
    ///
    /// A deferred task, and any with `from`, is added only on the owner's
    /// words to the session (task 167, LaterOnlyOnOwnersWord of
    /// `tool/tracker_model/TrackerOffers.tla`): `quote` must stand in them,
    /// else `ownerWord`. They are the owner's entries in the feeds of the
    /// items the session holds or leads here and `heard`, which the helper
    /// gives: the owner's prompts to the session it heard, and, with
    /// `from`, the owner's entries of the session's own project. The first
    /// note then ends ` on the owner's word: <entry>`, the whole entry the
    /// quote stands in (`quoted`), as a done on the owner's words says it.
    /// `periodic` names the periodic task whose run the session holds
    /// (task 84): the new task's header keeps it, and its runs find it.
    /// `type` and `workflow` as `addTask`'s.
    case agentAddTask(
        epic: Int?, title: String, body: String?, slug: String?, type: TrackerTaskType? = nil,
        tags: [String] = [], deferred: Bool = false, by: TrackerAgent, from: String? = nil,
        quote: String? = nil, heard: [String] = [], routine: RoutineKey? = nil, fields: [String: JSONValue] = [:],
        workflow: TrackerWorkflowChoice? = nil)
    /// `add_task` with `schedule` (task 84, the owner at its trial: «делай
    /// так, чтобы сессия могла завести задачу»): a periodic task with
    /// [settings], on the owner's words to the session that `quote` names,
    /// as a deferred task's. Its first note says who added it on what;
    /// [script], when given, is its `run.sh` (question 20 of task 84).
    case agentAddRoutine(
        key: String, title: String, body: String?, settings: RoutineSettings, by: TrackerAgent,
        quote: String?, heard: [String] = [], script: String? = nil)
    /// `set_task` of a session with status deferred, or open on a deferred
    /// task (tasks 187 and 665): `number` goes out of the plan or back into
    /// it, as on the owner's press, on the `grounds` the owner's setting
    /// asks, which the helper reads at the call. `expecting` is the holder
    /// the caller read, gone by then.
    case agentPlan(
        number: Int, by: TrackerAgent, move: TrackerPlanMove, grounds: TrackerPlanGrounds, expecting: TrackerHeld? = nil)
    /// `offer_task` of a session (task 167): an offer to the owner on task
    /// `number` it holds at work or on review, or on the epic it leads, of a
    /// task titled `title` doing `text`; `project` is another project's
    /// main checkout for it. The offer gets the next number of the item, the
    /// header's `offers` names it open, and the feed gets its note
    /// (`TrackerFormat.offerNote`), with the decision the session
    /// recommends in `advice` (task 185) and what its judge found in
    /// `verdict` (task 266), which the route does not let it come without.
    /// [finding] is the one of a round of review it is of (task 390), and
    /// [asked] whether the session's tools could name it.
    /// `expecting` is the holder the caller saw, as for `agentStatus`.
    case agentOffer(
        number: Int, by: TrackerAgent, title: String, text: String, project: String? = nil,
        advice: TrackerOfferAdvice? = nil, verdict: String? = nil, finding: Int? = nil, asked: Bool = false,
        expecting: TrackerHeld? = nil)
    /// `post_review` of a session (task 269): what it does with findings of
    /// a round otherwise than the judge advised (task 390), or why a round
    /// was none (`TrackerDesk.agentReview`). `expecting` is the holder
    /// the caller saw, as for `agentStage`.
    case agentReview(
        number: Int, by: TrackerAgent, review: TrackerReviewPost, workflow: TrackerWorkflowChoice,
        expecting: TrackerHeld? = nil)
    /// The owner's press under offer `offer` of item `number` (task 167):
    /// `task` makes a deferred task of it in this project, `fix` asks its
    /// holder to fix it in the item, `drop` drops it. Only an open offer is
    /// decided (`offerDecided`). `task` and `project` name a task the
    /// helper already made of it in another project: then none is made
    /// here, and the note names that one. Never from the wire with them.
    /// A task made here is of the first type that applies of [workflow]'s
    /// list (task 424).
    case decideOffer(
        number: Int, offer: Int, decision: TrackerOfferState, task: Int? = nil, project: String? = nil,
        workflow: TrackerWorkflowChoice? = nil)
    /// `set_offer` of a session (task 204): offer `offer` of item `number`
    /// it holds at work or on review, or of the epic it leads, decided a
    /// task for later on the owner's words `quote`, said after the offer
    /// (`agentDecideOffer`). `task` is a task of this project made for it
    /// already, which the decision names; nil makes a deferred task of it
    /// as the owner's press does, of `workflow`'s first type. `expecting`
    /// as for `agentOffer`.
    case agentDecideOffer(
        number: Int, by: TrackerAgent, offer: Int, task: Int?, quote: String?, expecting: TrackerHeld? = nil,
        workflow: TrackerWorkflowChoice? = nil)
    /// `ask_owner` of a session (task 267): `question` to the owner on item
    /// `number`, held as for `agentOffer`; its own number is not read.
    /// `optional` may go unanswered.
    case agentAsk(
        number: Int, by: TrackerAgent, question: TrackerQuestion, optional: Bool, expecting: TrackerHeld? = nil)
    /// The owner's answer to question `offer` of item `number` (task 267).
    /// Only an open one is answered (`questionEnded`). [workflow] says
    /// whether the task stands on a gate, whose handing over the answer
    /// makes stale (task 435).
    case answerQuestion(
        number: Int, offer: Int, answer: TrackerOwnersAnswer, workflow: TrackerWorkflowChoice? = nil)
    /// `set_question` of a session: it closes its question with the owner's
    /// words, or takes it back (task 267).
    case agentEndQuestion(
        number: Int, by: TrackerAgent, offer: Int, end: TrackerSessionsEnd, expecting: TrackerHeld? = nil,
        workflow: TrackerWorkflowChoice? = nil)
    /// A deferred task at the top level, made of another project's offer
    /// by the owner's decision (task 167), its feed starting with `note`.
    /// The helper's own; no route makes it. Of the first type that applies
    /// of [workflow]'s list (task 424).
    case offeredTask(title: String, body: String, note: TrackerNote, workflow: TrackerWorkflowChoice? = nil)
    /// A note of the helper's own at the end of item `number`'s feed: what
    /// a task made of another project's offer hears when the decision there
    /// was refused (codex review of task 167, P3-2). No route makes it.
    case helperNote(number: Int, note: TrackerNote)
    /// An epic last among the epics, whose feed starts with the note
    /// `added by <name>` (task 106).
    case agentAddEpic(title: String, body: String?, slug: String?, by: TrackerAgent)
    /// A session moves live task `number` into `epic`, nil for out of the
    /// epics: after task `after` of that place, or last when nil (task 106).
    /// A task closed or deferred and an `after` from another place are
    /// refused; whoever holds the task, it moves. A move into
    /// another epic writes the note `moved … by <name>` into the task's feed.
    case agentPlace(number: Int, epic: Int?, after: Int?, by: TrackerAgent)
    /// `set_request` of a session (task 155): the request of live task or
    /// epic `number` becomes `text`, and the feed gets the note `request
    /// edited by <name>: <reason>` with the line diff of the old request and
    /// the new (`requestEditNote`). Any session edits one no other live
    /// session holds; `expecting` is the holder the caller saw, as for
    /// `agentStatus`. The same request again writes nothing.
    case agentEditRequest(number: Int, by: TrackerAgent, text: String, reason: String, expecting: TrackerHeld?)
    /// `set_title` of a session (task 669): live task or epic `number` takes
    /// the title of `wish`, or the owner gets it proposed
    /// (`agentSetTitle`); held as for `agentEditRequest`.
    case agentTitle(number: Int, by: TrackerAgent, wish: TrackerTitleWish, expecting: TrackerHeld?)
    /// Puts a file into the item's folder; the name it got is the last of the
    /// header's `agent_files`, and the feed gets the note `file <name> by
    /// <session>`, which the window draws as the picture or a link: a session
    /// left to show it on its own forgets (the owner, 2026-11-30).
    /// `fromAnotherProject`: the session works in another project, and puts
    /// files only into the tasks it added here, by its `added_by` (task 93).
    case putFile(
        number: Int, by: TrackerAgent, name: String, source: TrackerFileSource, fromAnotherProject: Bool = false)
    /// The owner's «Make a copy for the project»: `text`, the workflow that
    /// applies now, as `.saqlume/tracker/workflow.md`, never over a file or a link
    /// there (`workflowExists`). `extends` says `text` is a new addition for
    /// the project to write its own paragraphs in. `icon`, the icon of its
    /// own the copy's task heading names, goes into `.saqlume/tracker/types/` in the
    /// same commit while its place is free (task 424); else the copy goes
    /// without it. `was` is the file there when it is of the project's setup
    /// alone (`TrackerWorkflowSetup`, task 533), which `text` carries: it is
    /// written over while it is still these bytes, else `workflowChanged`.
    case copyWorkflow(text: String, extends: Bool = false, icon: TrackerFileWrite? = nil, was: Data? = nil)
    /// The owner's «Replace with the standard»: `text` over
    /// `.saqlume/tracker/workflow.md`; a link in its place is refused. With `was`,
    /// whose setup `text` carries, only over these very bytes.
    case replaceWorkflow(text: String, was: Data? = nil)
    /// The owner's «Back to the shared one»: `.saqlume/tracker/workflow.md` deleted.
    case forgetWorkflow
    /// The owner's «Back to the shared one» for a file with a setup: `text`
    /// of the setup alone over the very bytes `was`.
    case keepSetup(was: Data, text: String)
    /// The project's short name set in the window, nil taken away (task
    /// 533): `.saqlume/tracker/workflow.md` written as `text`, deleted when nil,
    /// while it is still `was` byte for byte (nil: there is none).
    case shortName(String?, was: Data?, text: String?)
    /// The owner's press on a stage's notes (task 103): the workflow file
    /// `file`, relative to `.saqlume/tracker/` — `workflow.md` or a type's
    /// `types/<key>.md` (task 424) — written as `text` while it is still
    /// `was` byte for byte (nil: there is none), else `workflowChanged`; a
    /// link in its place is refused. `was` holds the bytes the text was
    /// made from, a byte order mark included (review of task 162). `stage`,
    /// `task` and `action` say what for, in the commit.
    case noteStage(
        stage: String, task: Int, action: TrackerWorkflowNotes.Action, was: Data?, text: String,
        file: String = "workflow.md")
    /// The owner's «New type…» ([made]) or «Sign and colour…» of the type
    /// [key] (task 424, step 8 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`): each file of
    /// [writes] written while it is still `was` byte for byte, and each of
    /// [removals] deleted while it is still `was`, in one commit, or none of
    /// them: a file changed since is `workflowChanged`, a link in a place
    /// is refused, and what was written before a refusal is put back.
    case typeFiles(key: TrackerTypeKey, made: Bool, writes: [TrackerFileWrite], removals: [TrackerFileRemoval])
    /// The owner's bin at the type [key] (task 534): every open task that
    /// goes by it takes the type [to], [list] is written, and [erasing],
    /// the type's own file and its icon, are deleted, in one commit or none
    /// of them. The desk counts the tasks anew in [workflow], the choice
    /// the change was made of: one there with no [to] is `typeInUse`, and
    /// with any task of the type, open or closed, or an archive that cannot
    /// say, [erasing] stays and the type only leaves the list.
    case dropType(
        key: TrackerTypeKey, to: TrackerTypeKey?, list: TrackerFileWrite, erasing: [TrackerFileRemoval],
        workflow: TrackerWorkflowChoice)
    /// The owner's «Return» of the type [key]: [list] written, as in
    /// `typeFiles`.
    case offerType(key: TrackerTypeKey, list: TrackerFileWrite)
    /// The owner's «Make default» at the type [key]: [list] written, as in
    /// `typeFiles`.
    case defaultType(key: TrackerTypeKey, list: TrackerFileWrite)
    /// The owner's «New release…»: a release named `title`, its folder
    /// slugged from it, never the next one. Refused with releases off
    /// (`releasesOff`); `workflow` says whether they are, nil the standard.
    /// A session's `add_release` names it [by] (task 419).
    case newRelease(title: String, workflow: TrackerWorkflowChoice? = nil, by: TrackerAgent? = nil)
    /// The owner's «Release ▾» of a task, live or in the archive: into an
    /// open release, into the next one (found or made, as `done` finds it)
    /// or out of any. A move into or out of an accepted release withdraws
    /// its acceptance. Refused with releases off, as `newRelease`. A
    /// session's `move_task {release}` names it [by] (task 419).
    case moveToRelease(
        number: Int, release: TrackerReleaseTarget, workflow: TrackerWorkflowChoice? = nil, by: TrackerAgent? = nil,
        from: Int? = nil, add: Bool = false)
    /// The owner's «Found in release ▾» of a task: a closed release of the
    /// archive index, or nil for none. Refused with releases off, as
    /// `newRelease`: the window hides it then.
    case setFoundIn(number: Int, release: Int?, workflow: TrackerWorkflowChoice? = nil)
    /// The owner's title of an open release, typed on its tab: as
    /// `set_release {title}` of its lead (`TrackerDesk.setReleaseTitle`),
    /// with the note `title <title> by owner` and no lead needed. Refused
    /// for a closed release and with releases off, as `newRelease`.
    case retitleRelease(number: Int, title: String, workflow: TrackerWorkflowChoice? = nil)
    /// The owner's new routine (task 84) under its key `key` (task 426).
    case addRoutine(key: String, title: String, body: String?, settings: RoutineSettings)
    /// A change of routine `key`'s feed or files (task 426): `change` is one
    /// of `isRoutineFeed`, made out to `TrackerDesk.routineFeedNumber`, and
    /// is done on the routine as on a task.
    indirect case routineFeed(key: RoutineKey, change: TrackerChange)
    /// The owner's Delete of live routine `key`: its folder goes, kept by
    /// the history (task 426).
    case removeRoutine(key: RoutineKey)
    /// Closed routine `key` back from its archive, or its row gone.
    case reopenRoutine(key: RoutineKey)
    case forgetRoutine(key: RoutineKey)
    /// A change of routine `key`: the owner's or the schedule's.
    case routine(key: RoutineKey, change: RoutineChange)
    /// `propose_edit` of a session (task 334): an edit of routine `key`
    /// that waits for the owner (`TrackerDesk.agentProposeEdit`).
    case agentProposeEdit(key: RoutineKey, by: TrackerAgent, proposal: RoutineEditProposal)
    /// The owner's press on edit `edit` of routine `key`; `base` is the
    /// edit's print the window showed, `scriptPrint` the print of the
    /// script its Allow showed (`TrackerDesk.decideEdit`).
    case decideEdit(key: RoutineKey, edit: Int, decision: RoutineEditDecision, base: String, scriptPrint: String? = nil)
    /// `set_edit` of a session: edit `edit` decided on the owner's words
    /// `quote`, in the feed or among `heard`, the prompts typed into its
    /// console with when (`TrackerDesk.agentSetEdit`).
    case agentSetEdit(
        key: RoutineKey, by: TrackerAgent, edit: Int, decision: RoutineEditDecision, quote: String,
        heard: [TrackerHeardWords] = [])
}

/// Where `moveToRelease` puts a task.
enum TrackerReleaseTarget: Equatable, Sendable {
    /// An open release.
    case number(Int)
    /// The next release, found or made.
    case next
    /// Out of any release.
    case none
}

extension TrackerChange {
    /// Whether the change decides an offer, the owner's press or a
    /// session's on the owner's words: a task it made keeps the decision
    /// that names it, or goes with it (codex review of task 181).
    var decidesAnOffer: Bool {
        switch self {
        case .decideOffer, .agentDecideOffer: true
        default: false
        }
    }

    /// Whether the change goes without a tracker (task 616): one of a
    /// routine, one of who holds what, and the tracker's own making.
    var needsNoTracker: Bool {
        switch self {
        case .create, .addRoutine, .agentAddRoutine, .routineFeed, .removeRoutine, .reopenRoutine,
            .forgetRoutine, .routine, .agentProposeEdit, .decideEdit, .agentSetEdit, .rekeyHolder,
            .rekeyHolders, .releaseHolder:
            true
        default: false
        }
    }

    /// The same change of a feed or of files made out to [number]; nil for
    /// any other.
    func madeOut(to number: Int) -> TrackerChange? {
        switch self {
        case let .comment(_, text, images, files, workflow, to):
            .comment(number: number, text: text, images: images, files: files, workflow: workflow, to: to)
        case let .markRead(_, entries, addressee): .markRead(number: number, entries: entries, addressee: addressee)
        case let .deleteEntry(_, entry, at, author): .deleteEntry(number: number, entry: entry, at: at, author: author)
        case let .deleteFile(_, name): .deleteFile(number: number, name: name)
        case let .editEntry(_, entry, at, author, text, keep, images, files, to):
            .editEntry(
                number: number, entry: entry, at: at, author: author, text: text, keep: keep, images: images,
                files: files, to: to)
        case let .reply(_, text, images, entry, at, author, files, workflow, to):
            .reply(
                number: number, text: text, images: images, entry: entry, at: at, author: author, files: files,
                workflow: workflow, to: to)
        case let .post(_, by, text, foreign): .post(number: number, by: by, text: text, foreign: foreign)
        case let .putFile(_, by, name, source, fromAnotherProject):
            .putFile(number: number, by: by, name: name, source: source, fromAnotherProject: fromAnotherProject)
        case let .edit(_, title, body): .edit(number: number, title: title, body: body)
        default: nil
        }
    }

    /// Whether the change is one of a feed or of files that a routine's
    /// `routineFeed` makes: made out to `routineFeedNumber`.
    var isRoutineFeed: Bool {
        let number: Int
        switch self {
        case let .comment(one, _, _, _, _, _), let .markRead(one, _, _), let .deleteEntry(one, _, _, _),
            let .deleteFile(one, _), let .editEntry(one, _, _, _, _, _, _, _, _), let .reply(one, _, _, _, _, _, _, _, _),
            let .post(one, _, _, _), let .putFile(one, _, _, _, _), let .edit(one, _, _):
            number = one
        default: return false
        }
        return number == TrackerDesk.routineFeedNumber
    }

    /// What the change did, as the tracker's history says it in a commit.
    var summary: String {
        switch self {
        case .create: "Tracker started"
        case let .addRoutine(key, title, _, _): "Add routine @\(key): \(title)"
        case let .routineFeed(key, change):
            change.summary.replacingOccurrences(of: "#\(TrackerDesk.routineFeedNumber)", with: "@\(key)")
        case let .removeRoutine(key): "Remove routine @\(key)"
        case let .reopenRoutine(key): "Reopen routine @\(key)"
        case let .forgetRoutine(key): "Forget routine @\(key)"
        case let .routine(key, change): "@\(key) \(change.summary)"
        case let .addTask(_, title, _, _, _, _, _, _, _): "Add task: \(title)"
        case let .addEpic(title, _, _, _): "Add epic: \(title)"
        case let .edit(number, _, _): "Edit #\(number)"
        case let .setStatus(number, status, _, _): "#\(number) is \(status.rawValue)"
        case let .setWaits(number, waits):
            "#\(number) waits on \(waits.map { "#\($0)" }.joined(separator: ", "))"
        case let .lookedAt(number): "The owner looked at #\(number)"
        case let .comment(number, _, _, _, _, _): "Comment on #\(number)"
        case let .place(number, _, _): "Move #\(number)"
        case let .renameFolder(number, _): "Rename the folder of #\(number)"
        case .importTodo: "Import tasks from To Do"
        case .fillArchive: "Fill the archive index"
        case let .markRead(number, _, _): "A session read #\(number)"
        case let .deleteEntry(number, _, _, _): "Delete a comment on #\(number)"
        case let .deleteFile(number, name): "Delete \(name) of #\(number)"
        case let .editEntry(number, _, _, _, _, _, _, _, _): "Edit a comment on #\(number)"
        case let .reply(number, _, _, _, _, _, _, _, _): "Reply on #\(number)"
        case let .setMode(number, mode, _): "#\(number) works \(mode.rawValue)"
        case let .setTags(number, _): "Tags of #\(number)"
        case let .setType(number, _, _): "Type of #\(number)"
        case let .setFields(number, _, _, _, _, _): "Fields of #\(number)"
        case let .letGo(epic): "Release #\(epic)"
        case .releaseHolder: "Release a removed session's items"
        case let .remove(number, withTasks, _):
            withTasks ? "Remove #\(number) with its tasks" : "Remove #\(number)"
        // `historyMessage` says `epic` for an epic's row.
        case let .reopen(number, _): "Reopen task \(number)"
        case let .forget(number, _): "Forget task \(number)"
        case .rekeyHolder, .rekeyHolders: "Hand #… to another session"
        case let .post(number, _, _, _): "Session post on #\(number)"
        case let .ownerSaid(number, _, _, _, _, _, _): "Owner's words in #\(number)"
        case let .agentStatus(number, _, status, _, _, _, _, _, _, _, _, _, _): "#\(number) is \(status.rawValue) by a session"
        case let .agentStage(number, _, stage, _, _, _, _, _, _, _): "#\(number) on stage \(stage) by a session"
        case let .startReview(number, _, _, _, _, _): "Review of #\(number) begun"
        case let .reviewRun(number, _, change, _, _): "Review of #\(number): \(change.summary)"
        case let .acceptStage(number, stage, _, _, _, _): "Stage \(stage) of #\(number) accepted"
        case let .closeRelease(number, _, _): "Close release #\(number) by a session"
        case let .takeRelease(number, _, _, _): "Release #\(number) led by a session"
        case let .setReleaseTitle(number, title, _, _): "Release #\(number) is \(title) by a session"
        case let .returnToStage(number, stage, _, _, _, _): "#\(number) returned to stage \(stage)"
        case let .lineComments(number, _, returning, _, _, _):
            "Comments on the changes of #\(number)" + (returning.map { ", returned to stage \($0)" } ?? "")
        case let .answerLineComments(number, _, answers, _):
            "Comments \(answers.map { String($0.comment) }.joined(separator: ", ")) on the changes of #\(number) answered"
        case let .closeLineComment(number, comment, closed):
            "Comment \(comment) on the changes of #\(number) is \(closed ? "closed" : "open")"
        case .stageClock: "Stages' clocks"
        case let .stageLimit(number, stage, _, action, _): "Stage \(stage) of #\(number): \(action.rawValue)"
        case let .agentAddTask(_, title, _, _, _, _, _, _, from, _, _, _, _, _):
            from == nil ? "Add task by a session: \(title)" : "Add task by a session of another project: \(title)"
        case let .agentAddRoutine(title, _, _, _, _, _, _, _): "Add routine by a session: \(title)"
        case let .agentPlan(number, _, move, _, _):
            "#\(number) "
                + (move == .putOff ? "deferred" : move == .lift ? "waits no more" : "back into the plan") + " by a session"
        case let .agentOffer(number, _, title, _, _, _, _, _, _, _): "Offer on #\(number) by a session: \(title)"
        case let .agentReview(number, _, review, _, _):
            review.noRound != nil
                ? "No round of review of #\(number) by a session"
                : "Findings of #\(number), round \(review.round ?? 0), decided by a session"
        case let .decideOffer(number, offer, decision, _, _, _):
            "Offer \(offer) of #\(number) decided: \(decision.rawValue)"
        case let .agentDecideOffer(number, _, offer, _, _, _, _):
            "Offer \(offer) of #\(number) decided: task, on the owner's word to a session"
        case let .agentAsk(number, _, question, _, _): "Question on #\(number) by a session: \(question.title)"
        case let .answerQuestion(number, offer, _, _): "Question \(offer) of #\(number) answered"
        case let .agentEndQuestion(number, _, offer, _, _, _): "Question \(offer) of #\(number) ended by a session"
        case let .offeredTask(title, _, _, _): "Add task from an offer: \(title)"
        case let .helperNote(number, _): "Helper's note on #\(number)"
        case let .agentAddEpic(title, _, _, _): "Add epic by a session: \(title)"
        case let .agentPlace(number, _, _, _): "Move #\(number) by a session"
        case let .agentEditRequest(number, _, _, _, _): "Edit the request of #\(number) by a session"
        case let .agentTitle(number, _, _, _): "The title of #\(number) by a session"
        case let .putFile(number, _, name, _, _): "File \(name) on #\(number)"
        case let .copyWorkflow(_, extends, _, _):
            extends ? "Extend the workflow in the project" : "Copy the workflow into the project"
        case .replaceWorkflow: "Replace the project's workflow with the standard"
        case .forgetWorkflow, .keepSetup: "Forget the project's workflow"
        case let .shortName(name?, _, _): "Short name \(name)"
        case .shortName(nil, _, _): "Short name taken away"
        case let .noteStage(stage, task, .add, _, _, _): "Rule of stage \(stage) from #\(task)"
        case let .noteStage(stage, task, .drop, _, _, _): "Drop the rule of stage \(stage) from #\(task)"
        case let .noteStage(stage, task, .dismiss, _, _, _): "Let go the return of #\(task) to stage \(stage)"
        case let .typeFiles(key, true, _, _): "New type \(key)"
        case let .typeFiles(key, false, _, _): "Sign and colour of type \(key)"
        case let .dropType(key, _, _, _, _): "Type \(key) taken away"
        case let .offerType(key, _): "Type \(key) offered again"
        case let .defaultType(key, _): "Type \(key) made the default"
        case let .newRelease(title, _, nil): "New release: \(title)"
        case let .newRelease(title, _, _?): "New release by a session: \(title)"
        case let .moveToRelease(number, .number(release), _, by, _, add):
            (add ? "Add #\(number) to release \(release)" : "Move #\(number) to release \(release)")
                + (by == nil ? "" : " by a session")
        case let .moveToRelease(number, .next, _, _, _, add):
            add ? "Add #\(number) to the next release" : "Move #\(number) to the next release"
        case let .moveToRelease(number, .none, _, by, from, _):
            "Take #\(number) out of " + (from.map { "release \($0)" } ?? "its release")
                + (by == nil ? "" : " by a session")
        case let .setFoundIn(number, release?, _): "#\(number) found in release \(release)"
        case let .setFoundIn(number, nil, _): "#\(number) found in no release"
        case let .retitleRelease(number, title, _): "Release #\(number) is \(title)"
        case let .agentProposeEdit(number, _, _): "Edit of routine #\(number) proposed by a session"
        case let .decideEdit(number, edit, decision, _, _):
            "Edit \(edit) of #\(number) \(decision == .accept ? "accepted" : "rejected") by the owner"
        case let .agentSetEdit(number, _, edit, decision, _, _):
            "Edit \(edit) of #\(number) \(decision == .accept ? "accepted" : "rejected") on the owner's word to a session"
        }
    }
}

/// What lets a session close a task on the owner's word (`ownerApproval`):
/// the owner's Accept on its last stage, or what their last words that count
/// for it say (task 170).
enum OwnersApproval: Equatable {
    case accepted
    case words(OwnersAcceptance)
}

/// What the owner's words since a task's handing over say of the stage it
/// waits at (task 170): nothing said, said and not accepted, or accepted by
/// the entry the notes show, one line, with the stages its skip names.
enum OwnersAcceptance: Equatable {
    case silent
    case notAccepted
    case accepted(entry: String, TrackerAcceptance.Accepted)
}

/// An entry of the owner's that counts for a task: its time and its words
/// without a reply's quote and pictures.
struct OwnersEntry: Equatable {
    let at: String
    /// The lines of the entry said to the task, which decide.
    let words: String
    /// The entry whole, as the note of an acceptance shows it (the codex
    /// review of task 170, round 4); nil when it is [words].
    var whole: String? = nil
    /// An entry of the epic's feed that may be of the very moment of the
    /// handing over, before it or after: it accepts nothing and lets
    /// nothing go on, but a word of the same moment does not outweigh it
    /// (the codex review of task 170, rounds 1 and 2).
    var doubtful = false
    /// Its place among the entries of the feed it is in, and whether that
    /// is the epic's feed: where the window offers «Accept» under it (task
    /// 256).
    var place = 0
    var inEpic = false
}

/// The owner's entry that meant to accept the gate item [item] waits at,
/// and that the tracker did not count (task 256): its place [entry] among
/// the entries of the feed the window shows, and the gate's key [stage].
/// The window offers «Accept» under it; in an epic's feed it may be a
/// task's of the epic, which the press names.
struct TrackerNearAcceptance: Equatable, Sendable {
    let entry: Int
    let stage: String
    let item: Int
}

/// What a session does about a grave fix no round of review has checked
/// (task 332): begin the next round, go back to the stage for one, or, its
/// rounds spent, call the owner, whose phrases [goOn] and [letGo] give a
/// round past the limit and let the task go with the fix unchecked. With
/// the stage's time out too, [timeOut], their go on gives the time first.
enum TrackerFixCheck: Equatable, Sendable {
    case round(timeOut: Bool)
    case back
    case owner(goOn: String, letGo: String, timeOut: Bool)
}

/// Why the desk did not make a change. The texts are fixed: nothing a caller
/// sends reaches them but item numbers and the desk's own folder names.
enum TrackerRefusal: Error, Equatable, HelperRouteFailure {
    case noTracker
    case alreadyExists
    case noSuchItem(Int)
    case headerBroken(Int)
    /// A routine's header that cannot be read (task 426): as `headerBroken`.
    case routineHeaderBroken(RoutineKey)
    case notAnEpic(Int)
    /// A periodic task asked to be changed by a session: only the owner
    /// changes it (task 84). `tracker_routine_owner_only`.
    case routineOwnerOnly(RoutineKey)
    /// A session's edit of a periodic task that changes nothing (task 334).
    /// `tracker_routine_edit_empty`.
    case routineEditEmpty(RoutineKey)
    /// An edit written over the task as it was before a change since, of
    /// periodic task [0]; [1] the edit, nil for one being proposed.
    /// `tracker_routine_edit_stale`.
    case routineEditStale(RoutineKey, Int?)
    /// An accept of an edit of the runner, the command or the script with
    /// no Allow of the script that lies in the folder after it.
    /// `tracker_routine_edit_needs_allow`.
    case routineEditNeedsAllow(RoutineKey, Int)
    /// A session's accept on the owner's words of an edit only their press
    /// accepts. `tracker_routine_edit_needs_press`.
    case routineEditNeedsPress(RoutineKey, Int)
    /// Edit [1] of routine [0] is decided already (task 426): as
    /// `offerDecided`. `tracker_offer_decided`.
    case routineEditDecided(RoutineKey, Int)
    /// Edit [1] of routine [0] is none that waits: as `stageStale`.
    /// `tracker_stage_stale`.
    case routineEditGone(RoutineKey, Int)
    /// No words of the owner's said after edit [1] of task [0] hold the
    /// quote. `tracker_owner_word`.
    case editWord(RoutineKey, Int)
    /// No live routine has the key. `tracker_not_routine`.
    case notRoutine(RoutineKey)
    /// Settings or a moment a periodic task does not take; the code says
    /// which (`routine_rule_too_often`, `routine_no_command`…).
    case badRoutine(String)
    /// A new rule closer than the owner lets routines run, in seconds
    /// (`routines.min_interval`). `routine_rule_too_often`.
    case routineTooOften(least: Int)
    /// A routine's key that is no key: lowercase Latin letters and digits
    /// in dashed words starting with a letter, 2 to 40 characters (task
    /// 426). `tracker_routine_bad_key`.
    case routineBadKey(String)
    /// A key written after `@` in another sense. `tracker_routine_key_reserved`.
    case routineKeyReserved(String)
    /// A key a live or a closed routine has, or a task names: a key is given
    /// once.
    /// `tracker_routine_key_taken`.
    case routineKeyTaken(RoutineKey)
    /// A routine called by a number: routines go by key (task 426). The
    /// key of the run the session holds, when it holds one.
    /// `tracker_routine_by_key`.
    case routineByKey(RoutineKey?)
    /// A periodic task closed: nothing but its archive. `tracker_routine_closed`.
    case routineClosed(RoutineKey)
    /// A periodic task not open asked for what only an open one does: a
    /// pause, a run once. `tracker_routine_not_open`.
    case routineNotOpen(RoutineKey)
    /// Its command runs in the window's terminal, and there is no window
    /// (task 522).
    case routineNeedsWindow(RoutineKey)
    /// A run is going on already. `tracker_routine_running`.
    case routineRunning(RoutineKey)
    /// No such run is going on, or not in that phase.
    /// `tracker_routine_not_running`.
    case routineNotRunning(RoutineKey)
    /// Asked for as a task, which an epic is not: `tracker_no_such_item`, and
    /// the message says what to ask instead.
    case isAnEpic(Int)
    case badStatus(Int)
    /// A status a deferred task does not go to from there: the owner puts
    /// it back in the plan or closes it (task 76). `tracker_bad_status`.
    case deferredStatus(Int)
    /// A task keeps a kind once it has one: nothing takes it away (the
    /// owner, 2026-12-04, task 82), and it is one of the project's list
    /// that applies, [offered] (task 424): [key] nil is the type taken
    /// away, [number] nil a new task's. `tracker_bad_type`.
    case badType(Int?, key: TrackerTypeKey?, offered: [TrackerTypeKey])
    /// The type of task [number], [key] (nil none), goes by no stages in
    /// the project: no file gives it, or its file does not apply, [why]
    /// (task 424). `tracker_type_unknown`.
    case typeUnknown(Int, key: TrackerTypeKey?, why: String)
    /// A field the type of task [number] does not declare, its fields
    /// [declared] (task 425); [number] nil for a new task's; [epic] for one
    /// an epic has not (task 492). `tracker_bad_field`.
    case badField(number: Int?, key: String, declared: [String], epic: Bool = false)
    /// A value field [key] of task [number] does not take, [why]; the
    /// field's [kind] and the keys of its [options] (task 425).
    /// `tracker_bad_field_value`.
    case badFieldValue(number: Int?, key: String, kind: TrackerTypeField.Kind, options: [String], why: TrackerFieldProblem)
    /// The fields of task [number] are no longer what the edit expected:
    /// [now], each field with a value as a session reads it (task 425).
    /// `tracker_field_changed`.
    case fieldChanged(number: Int, now: [String: JSONValue])
    /// A session's edit of field [name] of task [number], which the owner
    /// alone sets (task 425); [number] nil for a new task's. `owner_only`.
    case fieldOwnerOnly(number: Int?, name: String)
    /// No type of the project's list applies, [why], so no task is added
    /// (task 424). `tracker_no_type`.
    case noType(String)
    /// The owner's «New type…» names a type the project has already, its
    /// key [key] (step 8 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`).
    /// `tracker_type_exists`.
    case typeExists(TrackerTypeKey)
    /// The owner takes away the last type a new task could be given, [key]
    /// (task 534). `tracker_last_type`.
    case lastType(TrackerTypeKey)
    /// Tasks of the type [key] the owner takes away were made since they
    /// were asked what to do with none (task 534). `tracker_type_in_use`.
    case typeInUse(TrackerTypeKey, tasks: Int)
    /// A new type's name does not do, or gives no key, [why].
    /// `tracker_bad_type_name`.
    case badTypeName(String)
    /// The file picked to be a type's icon is not copied in, [why].
    /// `tracker_bad_icon`.
    case badIcon(String)
    case busy(Int)
    /// Two live folders carry the number.
    case duplicate(Int)
    case notAnImage(String)
    /// The entry to delete is not where the window saw it.
    case entryChanged(Int)
    /// The file to delete is a picture the request or a comment shows.
    case fileShown(String)
    case imageTooLarge(String)
    /// The reason is the desk's own sentence, never an error's text.
    case writeFailed(String)
    /// The tracker's history needs a git, and there is none.
    case noGit
    /// Another live session holds the task: `by`, its name where the refusal
    /// says it.
    case taken(Int, by: String? = nil)
    /// The owner closed the task (done or dropped).
    case closed(Int)
    /// The owner put the task off: no session takes or moves it until it
    /// is back in the plan, by the owner or as their setting lets a session
    /// (tasks 76, 187 and 665). The helper adds the setting in force.
    case deferred(Int, TrackerDeferPolicy? = nil)
    /// A session defers a task that is deferred (task 665).
    case deferredAlready(Int)
    /// A session moves a task out of the plan or back with no words of the
    /// owner's that fit the setting (tasks 187 and 665): `why` says what is
    /// missing.
    case planWord(Int, TrackerPlanMove, TrackerDeferPolicy, why: String)
    /// A session moves a task by its own decision and does not say why.
    case planReason(Int, TrackerPlanMove)
    /// `set_task open` on a task to put back in the plan that is not
    /// deferred, or no longer: it is `status` (task 187).
    case notDeferred(Int, TrackerStatus)
    /// The task waits on these tasks: no session takes or moves it until
    /// they close or the wait is lifted, by the owner or by a session as
    /// the owner's setting lets it (tasks 135 and 668).
    case waiting(Int, [Int], TrackerDeferPolicy? = nil)
    /// A wait the desk does not set: the reason is the desk's own sentence,
    /// with numbers only (task 135). `tracker_bad_wait`.
    case badWait(Int, String)
    /// Task (the first) cannot wait on task (the second): that one waits on
    /// it already, directly or through others (task 135).
    case waitCycle(Int, Int)
    /// A status a waiting task does not go to from there: the owner lifts
    /// the wait (open), defers it or closes it (task 135).
    /// `tracker_bad_status`.
    case waitingStatus(Int)
    /// The task a session would put a task after is not among the tasks of
    /// the place it goes to: epic `epic`, or out of the epics when nil
    /// (task 106).
    case afterElsewhere(Int, epic: Int?)
    /// The epic a session moves a task into is closed and not yet in the
    /// archive (task 106). `tracker_closed`.
    case epicClosed(Int)
    /// done, dropped and returned are the owner's to set.
    case ownerOnlyStatus(Int)
    /// done, or a step forward from gate `key` (nil for done), on the
    /// owner's words that do not accept by their form: the last of them
    /// since the handing over is no acceptance (task 170). `phrase` is the
    /// phrase that accepts the gate, its number and its stage named, in the
    /// user's language (task 256); `kind`, what the item is, the word the
    /// message names it by (the review of task 213, Minor-1); `near`,
    /// whether the window offers «Accept» under the owner's words
    /// (`nearAcceptances`), which the message names only then (the review
    /// of task 256, finding 2).
    case noAccept(Int, String?, phrase: String, kind: TrackerCycleKind = .task, near: Bool = false)
    /// A round of stage `key` past its limit, or one while the owner decides
    /// on the stage (task 72): the task waits for the owner, or its time ran
    /// out and the session finishes what runs. `rounds` and `limit` are what
    /// the message names: the rounds counted and allowed, or nil for time.
    /// `accepted` is the gate the task stands on, accepted already: only the
    /// owner's "continue" is missing (task 231). `acceptPhrase`, at a stop of
    /// the gate's own (the session's call, its time), is the phrase that
    /// accepts it, which answers the stop as well. `fix` says a grave fix of
    /// the stage's last round is checked by none (task 332) and what comes
    /// of it: the message says the same as `fixUnreviewed` would.
    case stageLimit(
        Int, String, TrackerOverReason, counted: Int?, allowed: Int?, accepted: String? = nil,
        acceptPhrase: String? = nil, fix: TrackerFixCheck? = nil)
    /// Task `Int` steps forward from stage `String`, whose round of review
    /// `round` has no result handed yet (task 269).
    /// [letGo] is how the owner lets it go with none.
    case reviewOwed(Int, String, round: Int, letGo: String)
    /// A round of stage [1] left a critical or important defect fixed in
    /// the task, and no round after it has checked the fix (task 332).
    case fixUnreviewed(Int, String, round: Int, next: TrackerFixCheck)
    /// `post_review` names a round task `Int` has no result of: `last` is
    /// the last there is, 0 for none.
    case noRound(Int, last: Int)
    /// `post_review` with a round's verdicts: the app writes them (task 390).
    case reviewByApp(Int)
    /// A review of the task goes already (task 390).
    case reviewGoing(Int, ReviewRun)
    /// The review waits or was stopped, and the owner has said nothing that
    /// lets it go on.
    case reviewHeld(Int, ReviewRun, zone: TimeZone)
    /// Another review of a design handed over `handed` times already: the
    /// second says how the approach changed, the next the owner's words.
    case designRound(Int, handed: Int)
    /// A design goes on with no review of it since it was entered.
    case designUnreviewed(Int)
    /// Findings of a round to be offered to the owner, with no offer.
    case findingsUnoffered(Int, round: Int, [Int])
    /// `offer_task` names a finding the last round of review has not.
    case noFinding(Int, Int)
    /// A question on the bar: the owner alone answers it, by its options.
    case barQuestion(Int, Int)
    /// The title of item `Int` is another than the one a session replaces:
    /// the one now (task 669).
    case titleChanged(Int, String)
    /// A session closes question (the second) of item (the first), a proposal
    /// of a title, with the owner's words instead of renaming (task 669).
    case titleQuestion(Int, Int)
    /// A title of item `Int` on words the owner did not say (task 669).
    case titleWord(Int)
    /// `no_round` on stage `String` of task `Int`, which had no review yet
    /// (task 269).
    case reviewFirst(Int, String)
    /// A field of `post_review` that does not read (the field, then why).
    case badReview(String, String)
    /// The outcome of the stage a session leaves or hands over (task 322):
    /// missing (`nil` length) or past `TrackerFields.longestOutcome`
    /// characters; the item and the stage.
    case stageOutcome(Int, String, tooLong: Bool)
    case badFileName
    /// A name `files` gives as a document of the gate is no file of the
    /// task's own (task 388): the task and the name.
    case noGateFile(Int, String)
    /// A review asked on a stage that is neither design nor one asking the
    /// results of rounds (task 388): the task and its stage.
    case noReviewHere(Int, String)
    /// A review of a design asked without the design's files.
    case briefFiles(Int)
    /// The folder a review is asked of is no working copy of a repository of
    /// the project's; [among] are the rows of its list the copy may be of,
    /// each with why it does not do (task 469).
    case briefFolder(String, among: [String])
    /// The copy is of a repository the project lists, folder [0], and the
    /// row for it does not do: its line and why (task 469).
    case repositoryBroken(String, line: Int, String)
    /// The work of task [0] begins and nothing says which working copy of
    /// project [1] it is in (task 452), nor, with [among], of which of its
    /// repositories (task 469). `tracker_copy_unnamed`.
    case copyUnnamed(Int, String, among: [String] = [], gone: String? = nil)
    /// Task [0] is named a copy of repository [2] with work done in another
    /// already (task 469): one task is done in one repository.
    case otherRepository(Int, TaskChangeDesk.WorkDone, String)
    /// The working copy holds work not committed: the task, the paths and
    /// how many more.
    case uncommitted(Int, [String], more: Int)
    case fileTooLarge
    /// The file to copy is not a regular file.
    case notAFile
    /// There is no file at the path to copy.
    case noSuchFile
    /// The file to copy is outside the project, or inside its `.saqlume/`.
    case outsideProject
    /// The item is closed and kept in the archive, not in a folder.
    case archived(Int)
    /// The epic still has this many tasks not done or dropped.
    case epicNotFinished(Int, Int)
    /// The project's own git tracks `.saqlume`, so its history is not started.
    case inProjectGit
    /// `archive.jsonl` cannot be read, and no version of it in the history can.
    case archiveBroken
    /// Neither `.last-number` nor the history tells the next number.
    case numberUnknown
    /// Something else is where the folder would go back.
    case placeTaken(String)
    /// Git refused; the text is what it wrote to stderr.
    case gitFailed(String)
    /// The history has lost the commit the archive names for the item.
    case snapshotLost(Int)
    /// The same of closed routine [0] (task 426).
    case routineSnapshotLost(RoutineKey)
    /// The answer about an archived item would not fit a line of the
    /// socket, even without the rows of an epic's tasks.
    case answerTooLarge(Int)
    /// The item waits for the owner at the gate, or a session hands over
    /// where no gate holds; "" for an item on no stage yet. `kind`, what
    /// the item is: whether the owner's words pass its gate too, and the
    /// word the message names it by.
    case gate(Int, String, kind: TrackerCycleKind = .task)
    /// The item waits for the owner at its first stage, or on review on no
    /// stage yet (""): `set_stage` has no stage to step back to. `kind` as
    /// the gate's.
    case noWayBack(Int, String, kind: TrackerCycleKind = .task)
    /// The stage cannot be passed over.
    case stageSkip(Int, String)
    /// The stage is a gate of an interactive item: the owner's to pass.
    case gateSkip(Int, String)
    /// A required stage behind the item it never went through.
    case stageMissed(Int, String)
    /// A session closes a task with the mark on its last stage only, and
    /// an epic's lead its epic (task 233); `kind` names what the item is.
    case stageNotLast(Int, kind: TrackerCycleKind = .task)
    /// The lead closes its epic on its last stage only on the owner's
    /// verdict there, which is missing (task 233): their Accept, or their
    /// words since the handing over, `phrase` the one that accepts.
    /// `tracker_gate`.
    case epicUnaccepted(Int, phrase: String)
    /// The item's cycle has no such stage.
    case noSuchStage(Int, String)
    /// The item is not the caller's to move: `take_task` first.
    case notHeld(Int)
    /// The path a session names as another project is relative, no
    /// folder, the home folder or the root of the disk (task 93).
    case notAProject
    /// The other project a session names has no `.saqlume/tracker/`; `noTracker`
    /// speaks of the session's own (task 93).
    case noTrackerThere
    /// The item of another project is not a task the caller added there:
    /// the only ones it puts files into from its own (task 93).
    case notYours(Int)
    /// The owner's press is about a wait or a stage that is no longer there.
    case stageStale(Int)
    /// The project has a `.saqlume/tracker/workflow.md` already: a copy is not
    /// written over it.
    case workflowExists
    /// A link stands where a workflow file goes (its name): it is not
    /// written through.
    case workflowIsALink(String)
    /// A workflow file could not be written; the reason is the helper's own
    /// sentence.
    case workflowWriteFailed(String)
    /// The project's workflow file does not apply as it stands, or has no
    /// section where a note goes (the reason): no note goes into it, as it
    /// would reach no session (task 103).
    case workflowBroken(String)
    /// The workflow file is not what the window was shown: it changed since,
    /// or the return is a rule or let go already (task 103).
    case workflowChanged
    /// The stage (its key) has its most rules already (task 103).
    case stageNotesFull(String)
    /// A rule's text is empty, too long or holds a comment mark (task 103).
    case badNote
    /// Releases are off in the project's workflow (`{releases: none}` or no
    /// release cycle): open releases are frozen, and nothing goes into one.
    /// The item the change is about, 0 for none.
    case releasesOff(Int)
    /// A closed release takes no task and lets none of its own go.
    case releaseClosed(Int)
    /// Task (the first) is in more than one release, these (task 420): a
    /// move or a taking out of it says which one it leaves (`from`).
    case releaseAmbiguous(Int, [Int])
    /// Task (the first) is in closed release (the second), which keeps it
    /// (task 420): it goes into another one beside it, by `add`.
    case releaseShipped(Int, Int)
    /// Release (the first) still has these tasks not done: it is not
    /// accepted, published or closed with them.
    case releaseUnfinished(Int, [Int])
    /// The owner's words accept release (the first) at its gate, and its
    /// handing over no longer holds (task 290): the composition it named
    /// (nil: one handed over before handings named it) is not the
    /// composition now, or it changed since. The lead hands it over again.
    case releaseChanged(Int, handed: [Int]?, now: [Int])
    /// The lead hands release (the first) over naming the composition
    /// [said] (nil: it named none), and its tasks now are [now] (task 419):
    /// another session moved tasks in or out since the lead read it. The
    /// lead reads the release again and hands over what it has.
    case releaseCompositionDiffers(Int, said: [Int]?, now: [Int])
    /// Release (the first) has these tasks, live or archived: deleting it
    /// would leave them naming a release that is gone.
    case releaseHasTasks(Int, [Int])
    /// Item (the first) has these offers the owner has not decided: no way
    /// closes it until each is (ClosedHoldsNoOpenOffer of
    /// `tool/tracker_model/TrackerOffers.tla`, task 167).
    case offersOpen(Int, [Int])
    /// Offer (the second) of item (the first) is decided already: the
    /// owner's decision stands (DecisionStands, task 167).
    case offerDecided(Int, Int)
    /// Item (the first) has these questions the owner has to answer: no
    /// stage forward, no acceptance and no close by a session until each is
    /// (task 267).
    case questionOpen(Int, [Int])
    /// Question (the second) of item (the first) is answered, withdrawn or
    /// lapsed already.
    case questionEnded(Int, Int)
    /// The item is no task: the owner comments on the changes of one.
    case notATask(Int)
    /// The file of the owner's comments on the changes of a task cannot be
    /// read, so nothing is written over it (task 382).
    case lineCommentsUnread(Int)
    /// A task has no comment on its changes by a number given, [comment] of
    /// several.
    case noSuchLineComment(Int, comment: Int? = nil)
    /// A session says comment [comment] is not done and not why.
    case commentAnswerUnsaid(Int, comment: Int)
    /// More comments on the changes of a task than one entry holds: how many
    /// of the first fit.
    case tooManyLineComments(Int, fits: Int)
    /// The entry holds comments sent to a session: it is not changed.
    case packetKept(Int)
    /// The owner said no such words after question (the second) of item
    /// (the first) was asked.
    case ownerAnswer(Int, Int)
    /// The owner said no such words after offer (the second) of item (the
    /// first) was made (task 204).
    case offerWord(Int, Int)
    /// The task a session names for an offer is no task of this tracker's
    /// list (task 204).
    case offerTaskMissing(Int)
    /// Offer (the second) of item (the first) is of a task in another
    /// project: the owner's press makes it there (task 204).
    case offerElsewhere(Int, Int)
    /// A deferred task, or one into another project, without the owner's
    /// words to the session that ask for it (LaterOnlyOnOwnersWord, task
    /// 167).
    case ownerWord
    /// An offer with no judge's verdict or no decision the judge recommends
    /// (task 266).
    case noVerdict
    /// An offer whose verdict or reason, the field named, does not fit in
    /// one line of `HelperRouteRequest.longestOfferLine` characters
    /// (task 266).
    case offerLineUnfit(String)
    /// A question with no judge's verdict, or with options and no option
    /// the judge recommends, or a reason with none (task 266).
    case questionNoVerdict
    /// A question whose verdict or reason, the field named, does not fit in
    /// one line (task 266).
    case questionLineUnfit(String)
    /// `show` asked with the session's own words, the keys named (task 266).
    case questionShowAlone([String])

    /// `#10`, `#10 and #12`, `#10, #12 and #14`.
    static func numbers(_ list: [Int]) -> String {
        let named = list.map { "#\($0)" }
        guard named.count > 1 else { return named.first ?? "" }
        return named.dropLast().joined(separator: ", ") + " and " + named.last!
    }

    var routeFailureCode: String {
        switch self {
        case .noTracker: "tracker_missing"
        case .alreadyExists: "tracker_exists"
        case .noSuchItem: "tracker_no_such_item"
        case .headerBroken, .routineHeaderBroken: "tracker_header_broken"
        case .notAnEpic: "tracker_not_an_epic"
        case .routineOwnerOnly: "tracker_routine_owner_only"
        case .notRoutine: "tracker_not_routine"
        case let .badRoutine(code): code
        case .routineTooOften: RoutineRuleError.tooOften.rawValue
        case .routineEditEmpty: "tracker_routine_edit_empty"
        case .routineEditStale: "tracker_routine_edit_stale"
        case .routineEditNeedsAllow: "tracker_routine_edit_needs_allow"
        case .routineEditNeedsPress: "tracker_routine_edit_needs_press"
        case .editWord: "tracker_owner_word"
        case .routineClosed: "tracker_routine_closed"
        case .routineBadKey: "tracker_routine_bad_key"
        case .routineKeyReserved: "tracker_routine_key_reserved"
        case .routineKeyTaken: "tracker_routine_key_taken"
        case .routineByKey: "tracker_routine_by_key"
        case .routineNotOpen: "tracker_routine_not_open"
        case .routineNeedsWindow: "tracker_routine_needs_window"
        case .routineRunning: "tracker_routine_running"
        case .routineNotRunning: "tracker_routine_not_running"
        case .isAnEpic: "tracker_no_such_item"
        case .badStatus, .deferredStatus, .waitingStatus: "tracker_bad_status"
        case .badType: "tracker_bad_type"
        case .typeUnknown: "tracker_type_unknown"
        case .badField: "tracker_bad_field"
        case .badFieldValue: "tracker_bad_field_value"
        case .fieldChanged: "tracker_field_changed"
        case .fieldOwnerOnly: "owner_only"
        case .noType: "tracker_no_type"
        case .typeExists: "tracker_type_exists"
        case .lastType: "tracker_last_type"
        case .typeInUse: "tracker_type_in_use"
        case .badTypeName: "tracker_bad_type_name"
        case .badIcon: "tracker_bad_icon"
        case .busy: "tracker_busy"
        case .duplicate: "tracker_duplicate"
        case .notAnImage: "tracker_not_an_image"
        case .imageTooLarge: "tracker_image_too_large"
        case .writeFailed: "tracker_write_failed"
        case .noGit: "tracker_no_git"
        case .entryChanged: "tracker_entry_changed"
        case .fileShown: "tracker_file_shown"
        case .taken: "tracker_taken"
        case .closed: "tracker_closed"
        case .deferred, .deferredAlready: "tracker_deferred"
        case .planReason: "tracker_reason_needed"
        case .waiting: "tracker_waiting"
        case .badWait: "tracker_bad_wait"
        case .waitCycle: "tracker_wait_cycle"
        case .afterElsewhere: "tracker_after_elsewhere"
        case .epicClosed: "tracker_closed"
        case .ownerOnlyStatus: "owner_only"
        case .noAccept: "tracker_no_accept"
        case .stageLimit: "tracker_stage_limit"
        case .reviewOwed: "tracker_review_owed"
        case .fixUnreviewed: "tracker_fix_unreviewed"
        case .noRound: "tracker_no_round"
        case .reviewByApp: "tracker_review_by_app"
        case .reviewGoing: "tracker_review_going"
        case .reviewHeld: "tracker_review_held"
        case .designRound: "tracker_design_round"
        case .designUnreviewed: "tracker_design_unreviewed"
        case .findingsUnoffered: "tracker_findings_unoffered"
        case .noFinding: "tracker_no_finding"
        case .barQuestion: "tracker_bar_question"
        case .titleChanged: "tracker_title_changed"
        case .titleQuestion: "tracker_title_question"
        case .reviewFirst: "tracker_review_first"
        case .badReview: "tracker_bad_review"
        case .stageOutcome: "tracker_stage_outcome"
        case .badFileName: "tracker_bad_file_name"
        case .noGateFile: "tracker_no_gate_file"
        case .noReviewHere: "tracker_no_review_here"
        case .briefFiles: "tracker_brief_files"
        case .briefFolder: "tracker_brief_folder"
        case .repositoryBroken: "tracker_repository_broken"
        case .copyUnnamed: "tracker_copy_unnamed"
        case .otherRepository: "tracker_other_repository"
        case .uncommitted: "tracker_uncommitted"
        case .fileTooLarge: "tracker_file_too_large"
        case .notAFile, .noSuchFile: "tracker_not_a_file"
        case .outsideProject: "tracker_file_outside"
        case .archived: "tracker_archived"
        case .epicNotFinished: "tracker_epic_not_finished"
        case .inProjectGit: "tracker_in_project_git"
        case .archiveBroken: "tracker_archive_broken"
        case .numberUnknown: "tracker_number_unknown"
        case .placeTaken: "tracker_place_taken"
        case .gitFailed: "tracker_git_failed"
        case .snapshotLost, .routineSnapshotLost: "tracker_snapshot_lost"
        case .answerTooLarge: "tracker_answer_too_large"
        case .gate, .noWayBack, .epicUnaccepted: "tracker_gate"
        case .stageSkip: "tracker_stage_skip"
        case .gateSkip: "tracker_gate_skip"
        case .stageMissed: "tracker_stage_missed"
        case .stageNotLast: "tracker_stage_not_last"
        case .noSuchStage: "tracker_no_such_stage"
        case .notHeld: "tracker_not_held"
        case .notAProject: "tracker_not_a_project"
        case .noTrackerThere: "tracker_missing"
        case .notYours: "tracker_not_yours"
        case .stageStale, .routineEditGone: "tracker_stage_stale"
        case .workflowExists: "tracker_exists"
        case .workflowIsALink: "tracker_not_a_file"
        case .workflowWriteFailed: "tracker_write_failed"
        case .workflowBroken: "tracker_workflow_broken"
        case .workflowChanged: "tracker_workflow_changed"
        case .stageNotesFull: "tracker_stage_notes_full"
        case .badNote: "tracker_bad_note"
        case .releasesOff: "tracker_releases_off"
        case .releaseClosed, .releaseShipped: "tracker_closed"
        case .releaseAmbiguous: "tracker_release_ambiguous"
        case .releaseUnfinished: "tracker_release_unfinished"
        case .releaseChanged, .releaseCompositionDiffers: "tracker_release_changed"
        case .releaseHasTasks: "tracker_release_has_tasks"
        case .offersOpen: "tracker_offers_open"
        case .offerDecided, .routineEditDecided: "tracker_offer_decided"
        case .questionOpen: "tracker_question_open"
        case .questionEnded: "tracker_offer_decided"
        case .notATask: "tracker_no_such_item"
        case .lineCommentsUnread: "tracker_line_comments_unread"
        case .noSuchLineComment: "tracker_no_comment"
        case .commentAnswerUnsaid: "tracker_comment_answer_unsaid"
        case .tooManyLineComments: "tracker_too_many_comments"
        case .packetKept: "tracker_packet_kept"
        case .ownerWord, .ownerAnswer, .planWord, .offerWord, .titleWord: "tracker_owner_word"
        case .offerTaskMissing: "tracker_no_such_item"
        case .offerElsewhere: "tracker_offer_elsewhere"
        case .notDeferred: "tracker_not_deferred"
        case .noVerdict: "tracker_no_verdict"
        case .offerLineUnfit: "tracker_offer_line_unfit"
        case .questionNoVerdict: "tracker_question_no_verdict"
        case .questionLineUnfit: "tracker_question_line_unfit"
        case .questionShowAlone: "tracker_question_show_alone"
        }
    }

    private static func goes(_ run: ReviewRun) -> String {
        "its \(run.step.rawValue)" + (run.agent.map { ", \($0.written)," } ?? "") + " works"
    }

    /// The word a refusal names an item of [kind] by, at the head of a
    /// sentence.
    private static func noun(_ kind: TrackerCycleKind) -> String {
        switch kind {
        case .task: "Task"
        case .epic: "Epic"
        case .release: "Release"
        }
    }

    /// What a session does about a grave fix no round has checked, the tail
    /// of `fixUnreviewed`: at the rounds spent the owner decides, and the
    /// word that lets the task go unchecked is theirs alone.
    private static func fixCheck(_ number: Int, _ key: String, _ next: TrackerFixCheck) -> String {
        let step = "set_stage {task: \(number), stage: \"\(key)\"}"
        switch next {
        case let .round(timeOut):
            return "Cover the fixes with tests that fail on the old code, then "
                + (timeOut
                    ? "wait for the owner. The time of the stage ran out: their Continue in the window, or one of "
                        + "\(continueWords) last on a line of their words, gives it more time, and then "
                        + "\(step) begins the next round: "
                    : "begin the next round with \(step): ")
                + "it goes on the delta, by start_review."
        case .back:
            return "Go back to stage \(key) with \(step), cover the fixes with tests that fail on the old "
                + "code and have a round on the delta with start_review."
        case let .owner(goOn, letGo, timeOut):
            return "The stage has no round left: do not go on. Post the table of the rounds into the feed with "
                + "post_task and call the owner with set_task review with reason: name the options, a round "
                + "past the limit or a change of approach, and the one you advise. "
                + ownersWay(step, goOn: goOn, letGo: letGo, timeOut: timeOut)
        }
    }

    /// What the owner's words give a stage with no round left whose grave
    /// fix no round has checked (task 332).
    private static func ownersWay(_ step: String, goOn: String, letGo: String, timeOut: Bool) -> String {
        "Their Continue in the window, or «\(goOn)», "
            + (timeOut
                ? "gives more time first, for the time of the stage ran out too, and \(step) then asks "
                    + "them for the round. "
                : "gives one round past the limit, and \(step) begins it. ")
            + "Only the owner lets the task go with the fixes unchecked, of their own accord, writing "
            + "«\(letGo)»: do not advise it."
    }

    /// The tail of a refused round past the limit, the owner called by the
    /// stop itself, while no round has checked a grave fix (task 332): the
    /// table and the options to give them; nil when none waits.
    private static func ownersOptions(_ number: Int, _ key: String, _ fix: TrackerFixCheck?) -> String? {
        guard case let .owner(goOn, letGo, timeOut)? = fix else { return nil }
        return "No round has checked the fixes of the critical or important defects of the last one. Start "
            + "nothing new: post the table of the rounds into the feed with post_task, name there the "
            + "options, a round past the limit or a change of approach, and the one you advise, and wait for "
            + "their word. "
            + ownersWay(
                "set_stage {task: \(number), stage: \"\(key)\"}", goOn: goOn, letGo: letGo, timeOut: timeOut)
    }

    /// `releaseCompositionDiffers` said: which tasks came and went since
    /// the lead read the release, or that it named none.
    private static func compositionDiffers(_ number: Int, said: [Int]?, now: [Int]) -> String {
        func list(_ numbers: [Int]) -> String {
            numbers.isEmpty ? "no tasks" : numbers.sorted().map { "#\($0)" }.joined(separator: ", ")
        }
        guard let said else {
            return "Release \(number) is handed over with the composition its lead summed up: say it in "
                + "composition, the numbers of its tasks as describe_tracker {release: \(number)} lists them "
                + "(now \(list(now))). Nothing was handed over."
        }
        let came = Set(now).subtracting(said), went = Set(said).subtracting(now)
        var changes: [String] = []
        if !came.isEmpty { changes.append("\(list(Array(came))) came in") }
        if !went.isEmpty { changes.append("\(list(Array(went))) went out") }
        return "Release \(number) has \(list(now)) now, not the composition you named (\(list(said))): "
            + changes.joined(separator: ", ")
            + ". Another session moved tasks since you read it. Nothing was handed over: read it again "
            + "with describe_tracker {release: \(number)}, sum up what it has and hand it over with that."
    }

    /// The words that tell a stopped task to go on, as a refusal names
    /// them: the session says the one of the owner's language.
    private static var continueWords: String {
        TrackerAcceptance.everyContinueWord.map { "«\($0)»" }.joined(separator: ", ")
    }

    var routeFailureMessage: String {
        switch self {
        case .noTracker:
            return "This project has no tracker: its .saqlume/tracker folder is missing."
        case .alreadyExists:
            return "This project already has a .saqlume/tracker folder."
        case let .noSuchItem(number):
            return "The tracker has no task or epic \(number)."
        case let .isAnEpic(number):
            return "Item \(number) is an epic, not a task. Ask for it with `epic` instead of `task`."
        case let .headerBroken(number):
            return "The header of item \(number) cannot be read, so saqlume leaves the file alone. "
                + "Fix the lines between the --- marks; comments still go through."
        case let .routineHeaderBroken(key):
            return "The header of routine @\(key) cannot be read, so saqlume leaves the file alone. "
                + "Fix the lines between the --- marks; comments still go through."
        case let .notAnEpic(number):
            return "Item \(number) is a task, not an epic."
        case let .routineOwnerOnly(key):
            return "Routine @\(key) is the owner's: only they change it. A session writes in its feed "
                + "and its files; one running it takes the run with take_task and ends it with finish_run."
        case let .notRoutine(key):
            return "No live routine is @\(key)."
        case let .routineBadKey(text):
            return "\(text.isEmpty ? "An empty key" : "@" + text) is no routine key: lowercase Latin letters and digits "
                + "in words joined by single dashes, starting with a letter, \(RoutineKey.shortest) to "
                + "\(RoutineKey.longest) characters, as in check-mail."
        case let .routineKeyReserved(text):
            return "@\(text) is written in another sense after @; give the routine another key."
        case let .routineKeyTaken(key):
            return "Routine @\(key) is there already, live or closed, or its tasks are: a key is given once. Give another."
        case let .routineByKey(key?):
            return "Routines go by key, not by number: the run you hold is of @\(key); call it with "
                + "routine: \"\(key)\"."
        case .routineByKey(nil):
            return "This tool takes routine: \"<key>\": routines go by key, not by number. describe_tracker "
                + "lists them under routines."
        case .badRoutine("routine_key_needed"):
            return "A routine goes by its key: give schedule.key, 2 to 40 lowercase letters, digits and dashes, "
                + "beginning with a letter (task 426)."
        case .badRoutine("routine_schedule_alone"):
            return "A routine goes in on its own: in this project, outside the epics, open, with no type, "
                + "tags or routine. Leave those out with schedule."
        case .badRoutine("routine_script_needs_command"):
            return "A script is run by a command: give it with the command or command_then_agent runner."
        case .badRoutine("routine_script_too_long"):
            return "The script is longer than \(RoutineFormat.scriptLimit / 1024) KB."
        case .badRoutine("routine_rule_bad_month_day"):
            return "The day of the month is one whole number from 1 to 31, as in at 09:00 monthly 15. In a month without "
                + "that day it runs on the month's last one; two days of a month are two routines."
        case .badRoutine("routine_rule_unknown_event"):
            return "No such event. A rule on events names one or several of: "
                + RoutineEventKind.all.map { "\($0.name):\($0.moments.map(\.rawValue).joined(separator: ","))" }
                .joined(separator: " ")
                + ", as in on low_disk_space:began,ended apart 1h."
        case .badRoutine("routine_rule_bad_moment"):
            return "The event has no such moment, or none is said: most begin and end (began, ended), some get worse "
                + "between (worse), and a few only happen (happened), as in on low_power_mode:began,ended."
        case .badRoutine("routine_rule_no_event"):
            return "A rule on events names at least one, as in on low_power_mode:began,ended."
        case let .routineTooOften(least):
            return "Runs of a routine are at least \(least / 60) minutes apart (the setting routines.min_interval)."
        case let .badRoutine(code):
            return "The routine does not take that (\(code))."
        case let .routineEditEmpty(key):
            return "The edit changes nothing of routine @\(key): give a title, text, settings or a script "
                + "that differ from what it has."
        case let .routineEditStale(key, nil):
            return "Routine @\(key) changed after you read it: read it again with describe_tracker, write "
                + "your edit over it as it is now and give its base."
        case let .routineEditStale(key, edit?):
            return "Routine @\(key) changed after edit \(edit) was written: it can only be rejected. "
                + "A session may propose it again over the task as it is now."
        case let .routineEditNeedsAllow(key, edit):
            return "Edit \(edit) of routine @\(key) changes what a run executes: it is accepted by Allow "
                + "in the task's tab, which shows the command and the script."
        case let .routineEditNeedsPress(key, edit):
            return "Edit \(edit) of routine @\(key) changes the runner, the command or the script: only the "
                + "owner's Allow in the task's tab accepts it, not their words. A rejection on their words goes."
        case let .editWord(key, edit):
            return "The owner said no such words after edit \(edit) of routine @\(key) was written: quote in "
                + "quote what they wrote in its feed or typed into your console since, as they wrote it."
        case let .routineClosed(key):
            return "Routine @\(key) is closed."
        case let .routineNeedsWindow(key):
            return "Routine @\(key) runs its command in a terminal of Saqlume's window, and the window is not "
                + "open: nothing was started. Ask the owner to open Saqlume."
        case let .routineNotOpen(key):
            return "Routine @\(key) is not open: it is paused, stopped or closed."
        case let .routineRunning(key):
            return "A run of routine @\(key) is going on already."
        case let .routineNotRunning(key):
            return "No run of routine @\(key) waits for that now."
        case let .badStatus(number):
            return "Item \(number) is an epic: the owner sets it done or open, and a session leads it "
                + "(working), lets it go (open), hands it over at a gate (review) or, as its lead, closes it "
                + "on the owner's verdict on its last stage (done)."
        case let .deferredStatus(number):
            return "Task \(number) is deferred: it goes back into the plan (open) or closes (done or dropped), "
                + "nothing else."
        case let .badType(number, key, offered):
            return Self.badTypeMessage(number, key: key, offered: offered)
        case let .typeUnknown(number, key?, why):
            return "Task \(number) is of type \(key), and no stages go with it here: \(Self.clause(why)). "
                + "Change its type with set_type, or bring the type's file back."
        case let .typeUnknown(number, nil, why):
            return "Task \(number) has no type, and the project has no type that applies: \(Self.clause(why)). "
                + "Fix the list types of the task heading in .saqlume/tracker/workflow.md or the type's file in "
                + ".saqlume/tracker/types."
        case let .badField(number, key, declared, true):
            return "Epic \(number ?? 0) has no field \(key): "
                + (declared.isEmpty
                    ? "the project's workflow declares none for an epic."
                    : "an epic's fields are \(declared.joined(separator: ", ")), as epic_fields of "
                        + "describe_tracker names them.")
                + " Nothing was written."
        case let .badField(number, key, declared, false):
            return "The type of \(Self.task(number)) has no field \(key): "
                + (declared.isEmpty
                    ? "it declares none."
                    : "its fields are \(declared.joined(separator: ", ")), as types[].fields of "
                        + "describe_tracker names them.")
                + " Nothing was written."
        case let .badFieldValue(number, key, kind, options, why):
            return "The value of field \(key) of \(Self.item(number)) is \(why.message): "
                + Self.fieldWants(kind, options: options) + " Nothing was written."
        case let .fieldChanged(number, now):
            return "The fields of #\(number) have changed since they were read: now \(Self.fieldsSaid(now)). "
                + "Nothing was written: repeat the edit over these values, with them as expected."
        case let .fieldOwnerOnly(number, name):
            return "The field \"\(name)\" of \(Self.item(number)) is the owner's to set: ask the owner to set it. "
                + "Nothing was written."
        case let .noType(why):
            return "No type of the project's applies, so no task is added: \(Self.clause(why)). Fix the list types "
                + "of the task heading in .saqlume/tracker/workflow.md or the type's file in .saqlume/tracker/types."
        case let .typeExists(key):
            return "The project has a type \(key) already, and its key is made of the name. Give the new type "
                + "another name, or open the type's file."
        case let .lastType(key):
            return "No other type of the project's list applies, so \(key) stays: a new task needs a type. Make "
                + "another type first."
        case let .typeInUse(key, tasks):
            return "\(tasks) open \(tasks == 1 ? "task has" : "tasks have") the type \(key) by now. Nothing was "
                + "written: choose the type they are to take."
        case let .badTypeName(why):
            return "\(Self.clause(why)). A type's key is made of its name: Latin letters, Cyrillic, digits and "
                + "dashes, up to \(TrackerTypeKey.longest) characters, and not none."
        case let .badIcon(why):
            return "\(Self.clause(why)). Nothing was written: pick an SVG, or a PNG with transparency, of up to "
                + "\(TrackerTypeIcon.largest) bytes."
        case let .busy(number):
            return "saqlume is writing into the folder of item \(number). Try again in a moment."
        case let .duplicate(number):
            return "Two folders in .saqlume/tracker carry the number \(number), and saqlume will not choose "
                + "between them. Rename one of them by hand to a free number, then try again."
        case .notAnImage:
            return "Only png, jpg, jpeg, gif, heic and tiff files can go into a comment as images."
        case .imageTooLarge:
            return "An image in a comment can be at most 20 MB."
        case let .writeFailed(reason):
            return "saqlume could not change the tracker folder: \(reason)."
        case .noGit:
            return "git is not installed: install the Xcode Command Line Tools "
                + "(xcode-select --install) or git from Homebrew."
        case let .entryChanged(number):
            return "The feed of item \(number) changed meanwhile, and the entry is not where it was. "
                + "Read the item again, then delete it."
        case let .fileShown(name):
            return "\(name) is a picture of the request or of a comment: take it out of there."
        case let .taken(number, by):
            return (by.map { "The live session \"\($0)\" works on task \(number). " }
                ?? "Another live session works on task \(number). ") + "Leave it to that session, "
                + "or ask the owner to set it open."
        case let .closed(number):
            return "Task \(number) was closed by the owner (done or dropped). "
                + "Ask the owner to reopen it before you take it or change its status."
        case let .deferred(number, policy):
            return "Task \(number) is deferred: it goes back in the plan first, by the owner or by you with set_task "
                + "status open. " + (policy?.asked ?? "On what you may: deferring in the answer of describe_tracker.")
        case let .deferredAlready(number):
            return "Task \(number) is deferred already: nothing changed."
        case let .notDeferred(number, status):
            return "Task \(number) is not deferred and waits on no task: it is \(status.rawValue). Nothing to put back "
                + "into the plan and no wait to lift."
        case let .planWord(number, move, policy, why):
            return "Task \(number) \(move.refused): \(why) " + policy.asked
                + " Without such words ask the owner, or they \(move.button) in the window."
        case let .planReason(number, move):
            return "Task \(number) \(move.refused): say why in reason, one line. "
                + TrackerDeferPolicy.itself.asked
        case let .waiting(number, waits, policy):
            return "Task \(number) waits on \(Self.numbers(waits)): it opens again by itself once "
                + "\(waits.count == 1 ? "that task closes" : "they all close"). When there is nothing left to wait "
                + "for, the owner lifts the wait, or you with set_task status open. "
                + (policy?.asked ?? "On what you may: deferring in the answer of describe_tracker.")
        case let .badWait(number, reason):
            return "Task \(number) cannot wait on that: \(reason). Name tasks of this tracker that are "
                + "not closed, other than the task itself."
        case let .waitCycle(number, other):
            return "Task \(number) cannot wait on #\(other): #\(other) waits on task \(number) already, "
                + "directly or through other tasks, and neither would ever open."
        case let .waitingStatus(number):
            return "Task \(number) waits on other tasks: its wait is lifted (open), or the owner defers it or "
                + "closes it (done or dropped), nothing else."
        case let .afterElsewhere(after, epic):
            return "Task \(after) is not "
                + (epic.map { "among the tasks of epic \($0)" } ?? "among the tasks outside the epics")
                + ", where the task goes: name one of those as after, or leave after out to put it last."
        case let .epicClosed(number):
            return "Epic \(number) is closed: a task goes into an open epic. Ask the owner to reopen it, "
                + "or choose another."
        case let .ownerOnlyStatus(number):
            return "Only the owner sets done, dropped or returned on task \(number). "
                + "Set review when the work is ready, and the owner decides: their words "
                + "since then close it when they name #\(number), or name no task while it is "
                + "your only one on review."
        case let .noAccept(number, key, phrase, kind, near):
            return (key.map { "\(Self.noun(kind)) \(number) waits at the gate \($0)" }
                ?? "\(Self.noun(kind)) \(number) waits on its last stage")
                + ", and the owner's last words for it since it was handed over do not accept "
                + (key == nil ? "the task" : "the stage")
                + ". The tracker reads acceptance by its form, not you: a line of the owner's entry ends "
                + "with the word of acceptance and the stage's name beside it, «\(phrase)», their remarks "
                + "may stand before it, "
                + (key == nil ? "" : "after it only a word of skipping with the stages ahead it names, ")
                + "and a later entry takes it back, but one of «continue» alone; a bare «accept» accepts "
                + "nothing. Wait for the owner: "
                + (near
                    ? "they may press Accept under their own words in the feed or on the stage, or write "
                    : "they may press Accept, or write ")
                + "«\(phrase)». Do not judge their words yourself."
        case let .stageLimit(number, key, reason, counted, allowed, accepted, acceptPhrase, fix):
            switch reason {
            case .rounds where accepted != nil:
                return "Stage \(key) of task \(number) has had \(counted ?? 0) of its \(allowed ?? 0) rounds, and the "
                    + "owner accepted stage \(accepted ?? "") already: only their word to go on past the limit is "
                    + "missing. Start nothing new and wait for it: Continue in the window, or one of "
                    + "\(Self.continueWords) last on a line of their words in the task's feed, after which "
                    + "set_stage goes on. Do not ask them to accept the stage again."
            case .rounds:
                return "Stage \(key) of task \(number) has had \(counted ?? 0) of its \(allowed ?? 0) rounds: "
                    + "the task waits for the owner, who was called. "
                    + (Self.ownersOptions(number, key, fix)
                        ?? "Start nothing new and wait for their word: Continue in the window, or one of "
                            + "\(Self.continueWords) last on a line of their words in the task's feed, after which "
                            + "set_stage goes on.")
            case .time where accepted != nil:
                // The step from an accepted gate onto a stage whose time ran
                // out (the first review of task 231, finding 11).
                return "The time of stage \(key) of task \(number) ran out, and the owner accepted stage "
                    + "\(accepted ?? "") already: only their word to go on onto stage \(key) is missing. "
                    + "Start nothing new and wait for it: Continue in the window, or one of "
                    + "\(Self.continueWords) last on a line of their words in the task's feed, after which "
                    + "set_stage goes on. Do not ask them to accept the stage again."
            case .time:
                return "The time of stage \(key) of task \(number) ran out, and the owner decides whether to "
                    + "stop or go on. Finish what runs, interrupt and reset nothing, and start no new "
                    + (fix == nil
                        ? "round; finishing the stage and going on to the next is open."
                        : "round. Nor is going on past the stage open. "
                            + (Self.ownersOptions(number, key, fix)
                                ?? "No round has checked the fixes of the critical or important defects of its "
                                    + "last one. Wait for their word: Continue in the window, or one of "
                                    + "\(Self.continueWords) last on a line of their words, gives it more time, and "
                                    + "then set_stage begins the next round."))
                    + (acceptPhrase.map { " At this gate their acceptance, Accept stage or «\($0)», lets the "
                        + "task go on to the next stage." } ?? "")
            case .stuck where acceptPhrase != nil:
                return "Task \(number) waits for the owner at the gate \(key): you called them. Wait for their "
                    + "word: their acceptance of the stage, Accept stage in the window or «\(acceptPhrase ?? "")», "
                    + "answers the call too, and set_stage goes on to the next stage; Continue, or one of "
                    + "\(Self.continueWords) last on a line of their words, lets you go on working at the gate."
            case .stuck:
                return "Task \(number) waits for the owner on stage \(key): you called them. Wait for their "
                    + "word: Continue in the window, or one of \(Self.continueWords) last on a line of their "
                    + "words in the task's feed, after which set_stage goes on."
            }
        case let .reviewOwed(number, key, round, letGo):
            return "Round \(round) of stage \(key) of task \(number) has no result: Saqlume reviews the work itself and "
                + "writes it. Call start_review {task: \(number), folder} and end your turn, or, after an earlier round, "
                + "post_review with no_round saying why this one is not done. If start_review is not among your "
                + "tools, call review_brief with the same fields. When nobody is there to review it, call the owner "
                + "with set_task review with reason: only they let the task go with no review, of their own accord, "
                + "writing «\(letGo)»."
        case let .fixUnreviewed(number, key, round, next):
            return "Round \(round) of stage \(key) of task \(number) found critical or important defects to fix here, "
                + "and no round has checked the fixes: in either mode the task goes on past the stage only "
                + "once a round comes out clean of such defects. "
                + Self.fixCheck(number, key, next)
        case let .noRound(number, last):
            return "Task \(number) has no result of such a round of review"
                + (last > 0 ? ": the last is round \(last)." : " yet.")
        case let .reviewByApp(number):
            return "Saqlume reviews the work itself now, and writes the result of a round from the judge's report: do not "
                + "give verdicts. Call start_review {task: \(number), folder}, or review_brief with the same fields "
                + "when start_review is not among your tools, and end your turn: Saqlume tells you the result."
        case let .reviewGoing(number, run):
            return "The review of task \(number) is under way: \(Self.goes(run)). End your turn, Saqlume tells you the result."
        case let .reviewHeld(number, run, zone):
            return (run.phase == .stopped
                ? "The owner stopped the review of task \(number)."
                : "The review of task \(number) waits: nobody is there to start as its \(run.step.rawValue)."
                    + (run.until.map { " It starts by itself at \(RoutineFormat.stamp($0, zone: zone))." } ?? ""))
                + " It goes on from the window, or with start_review and quote: the owner's words since that let it. "
                + "Do not review the work yourself."
        case let .designRound(number, handed):
            return handed == 1
                ? "The design of task \(number) had its review. Fix what it found and go on; a second one is for a "
                    + "changed approach: start_review with reason, one line on how it changed."
                : "The design of task \(number) had \(handed) reviews: one more goes on the owner's words alone, "
                    + "start_review with quote, theirs since the last."
        case let .designUnreviewed(number):
            return "The design of task \(number) has no review since you entered the stage: call start_review {task: "
                + "\(number), folder, files} and end your turn, Saqlume tells you the result. If start_review is not "
                + "among your tools, call review_brief with the same fields. To go on without one, ask the owner: "
                + "set_task review with reason."
        case let .findingsUnoffered(number, round, findings):
            return "The judge advised to offer the owner \(findings.count == 1 ? "finding" : "findings") "
                + findings.map(String.init).joined(separator: ", ")
                + " of round \(round) of task \(number), and no offer was made: call offer_task with finding for each, "
                + "or say with post_review {task: \(number), round: \(round), fates} what you do instead and why."
        case let .noFinding(number, finding):
            return "The last round of review of task \(number) has no finding \(finding): name it by its number in the "
                + "reviewer's report."
        case let .barQuestion(number, question):
            return "Question \(question) of task \(number) is on what is a defect: the owner alone answers it, by one of its "
                + "options in the window. Their answer corrects the result itself."
        case let .titleChanged(number, now):
            return "#\(number) is called «\(now)» now: the title you replace is gone, and the owner may have changed "
                + "it. Nothing was written. Leave it, or, if it says the wrong thing still, call set_title with that "
                + "title in from."
        case let .titleQuestion(number, question):
            return "Question \(question) of #\(number) proposes a title: on the owner's words call set_title with "
                + "quote, which renames and closes it; set_question only takes it back with withdraw."
        case let .titleWord(number):
            return "The owner said no such words about the title of #\(number), in your console, its feed or its "
                + "epic's. Quote them as they wrote them, or leave quote out: the title then goes to the owner to accept."
        case let .reviewFirst(number, stage):
            return "Stage \(stage) of task \(number) had no round yet, or none since the owner returned the task: "
                + "no_round skips a round only after one. Call start_review."
        case let .badReview(field, why):
            return "\(field) of post_review \(why)."
        case let .stageOutcome(number, stage, tooLong):
            return tooLong
                ? "The outcome of stage \(stage) of #\(number) is longer than \(TrackerFields.longestOutcome) "
                    + "characters: one or two sentences."
                : "#\(number) leaves stage \(stage): say in outcome what was done on it, one or two sentences "
                    + "in the owner's words."
        case .badFileName:
            return "The file name must be 1 to 100 characters of letters, digits, dots, dashes and "
                + "underscores, start with a letter or a digit, and not be task.md, epic.md, "
                + "release.md, notes.md or img-<number>.<extension>, nor end in "
                + ".saqlume-taken-back or .saqlume-putting-back. Choose another name."
        case let .noGateFile(number, name):
            return "Task #\(number) has no file \(name): files names the documents of the stage, files you put "
                + "into the task with put_file, by the names put_file gave them. Put it first, or leave it out."
        case let .noReviewHere(number, stage):
            return "Task #\(number) is on stage \(stage.isEmpty ? "none" : stage): the work is reviewed on the design stage "
                + "and on a stage of review rounds only."
        case let .briefFiles(number):
            return "Task #\(number) is on the design stage: files names the files of the task that make the design, "
                + "the ones the reviewer reviews. Put them with put_file first."
        case let .briefFolder(folder, among):
            return "\(folder) is no working copy of this project's repository: name the folder of the copy the work "
                + "is committed in, by its absolute path. A project of several repositories lists the others in its "
                + ".saqlume/tracker/workflow.md, a line each under the heading # Repositories: - <path> {main: <branch>}. "
                + "If the copy is of one it should list, ask the owner to add it."
                + (among.isEmpty ? "" : " The copy may be of one that does not do now: " + among.joined(separator: "; "))
        case let .repositoryBroken(folder, line, problem):
            return "The copy is of \(folder), which the project lists in its .saqlume/tracker/workflow.md, line \(line), and "
                + "that line does not do: \(problem) Ask the owner to mend it, then make this call again."
        case let .copyUnnamed(number, _, _, gone?):
            return "The working copy task #\(number) was done in, \(gone), is gone. Call take_task "
                + "{task: \(number), folder} or set_stage with folder, the root of the copy you go on in, a worktree of "
                + "the same repository on the task's branch, then make this call again."
        case let .copyUnnamed(number, _, among, _) where !among.isEmpty:
            return "The project has several repositories, \(among.joined(separator: ", ")), and Saqlume does not guess "
                + "which one task #\(number) is done in, whatever folder your session stands in. Call take_task "
                + "{task: \(number), folder} or set_stage with folder, the root of the working copy you do its work in, "
                + "then make this call again. It is asked once for a task."
        case let .otherRepository(number, done, other):
            return "One task is done in one repository, and task #\(number) has work in \(done.repository) already: "
                + done.found.joined(separator: "; ") + (done.more > 0 ? "; and \(done.more) more" : "")
                + ". Work in \(other) is another task: offer it to the owner. Do not put it into this one as files: "
                + "the reviewer does not get them. If what is named here is not this "
                + "task's, take it out of the copy, then make this call again."
        case let .copyUnnamed(number, project, _, _):
            return "Saqlume keeps the changes of task #\(number) for the owner and does not know which working copy you "
                + "do it in: your session stands in the main one, \(project), and the project has others. Call "
                + "take_task {task: \(number), folder} with the root of the copy you work in, \(project) itself if "
                + "it is the one, then make this call again. It is asked once."
        case let .uncommitted(number, paths, more):
            return "The copy holds work not committed, and the reviewer sees only the commit of task #\(number): "
                + paths.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
                + ". Commit it, or take it out of the copy, then ask again."
        case .fileTooLarge:
            return "A file put into a task can be at most 20 MB, a text at most 1 MB."
        case .notAFile:
            return "Only a regular file can be put into a task: not a folder and not a link."
        case .noSuchFile:
            return "No such file: check that the path is the file's absolute path, then try again."
        case .outsideProject:
            return "Only a file inside your session's own project folder (the worktrees inside it and .git/wip included) "
                + "can be put into a task, and none from .saqlume. Copy it into the project first, "
                + "or pass its contents as text."
        case let .archived(number):
            return "Item \(number) is closed and kept in the tracker's archive. "
                + "Ask the owner to reopen it before you change it."
        case let .epicNotFinished(number, open):
            return "Epic \(number) still has \(open) task\(open == 1 ? "" : "s") not done or dropped. "
                + "Close them first, then close the epic."
        case .inProjectGit:
            return "The project's own git tracks the .saqlume folder, so the tracker cannot keep its "
                + "own history. Untrack it in the project's git first."
        case .archiveBroken:
            return "The tracker's archive.jsonl cannot be read, and no version of it in the tracker's "
                + "history can either. Closing, reopening, forgetting and removing an epic wait "
                + "until it is fixed."
        case .numberUnknown:
            return "saqlume cannot tell the next free number: .saqlume/tracker/.last-number is missing, "
                + "broken or below a number already in use, and the tracker's history does not "
                + "settle it. Write the highest number used so far into .saqlume/tracker/.last-number."
        case let .placeTaken(path):
            return "Something is already at .saqlume/tracker/\(path), so the item cannot go back there. "
                + "Move it away, then try again."
        case let .gitFailed(error):
            return "git refused to change the tracker's history: \(error)"
        case let .snapshotLost(number):
            return "The tracker's history no longer has the commit that keeps item \(number), "
                + "so it cannot be read or brought back."
        case let .routineSnapshotLost(key):
            return "The tracker's history no longer has the commit that keeps routine @\(key), "
                + "so it cannot be read or brought back."
        case let .answerTooLarge(number):
            return "Item \(number) of the archive is too long to send in one answer: "
                + "its text does not fit a message of the helper."
        case let .gate(number, key, kind) where key.isEmpty:
            return "\(Self.noun(kind)) \(number) is on no stage yet, and no gate holds there. "
                + "Move it onto a stage with set_stage first."
        case let .gate(number, key, kind):
            return "\(Self.noun(kind)) \(number) cannot do that at stage \(key): either it waits there for "
                + "the owner, or no gate holds there to hand it over on. Hand over on a gate or on the "
                + "last stage, and go on only once the owner accepts the stage: their press on Accept"
                + (kind == .release
                    ? "."
                    : ", or, at a gate before the last stage, their last words since the handing over "
                        + "when they accept by their form, which the tracker reads itself.")
        case let .noWayBack(number, key, kind) where key.isEmpty:
            return "\(Self.noun(kind)) \(number) waits for the owner on review and is on no stage yet: there "
                + "is no stage to step back to, and none ahead while it waits. Wait for the owner to "
                + "set it to work again or close it."
        case let .noWayBack(number, key, kind):
            return "\(Self.noun(kind)) \(number) waits for the owner at stage \(key), its first: there is "
                + "no stage to step back to, and none ahead while it waits. "
                + (kind == .release ? "" : "To redo it there, take it back to work with set_stage to \(key); else ")
                + "wait for the owner to accept the stage or return it"
                + (kind == .release
                    ? "."
                    : "; it goes on on their last words since the handing over too, when they accept "
                        + "by their form.")
        case let .stageSkip(number, key):
            return "Stage \(key) of item \(number) cannot be passed over: only an optional stage the item "
                + "never entered, or a trial the owner accepted on this path, can be skipped, and only "
                + "with a reason of at most 500 characters."
        case let .gateSkip(number, key):
            return "Stage \(key) of item \(number) is a gate, and in interactive mode a gate is the "
                + "owner's to pass, whatever the reason: enter it with set_stage, put there what the "
                + "owner is to decide (the proposal to skip it, with the reason, or the options), "
                + "hand over with set_task review and wait. Leaving a gate on the owner's accepting "
                + "words, the step passes over a gate their skip names after the accepting word."
        case let .stageMissed(number, key):
            return "Stage \(key) is behind item \(number), it is required, and the item never went "
                + "through it: the workflow changed since. Go back to it with set_stage and go "
                + "through the stages after it again."
        case let .stageNotLast(number, kind):
            return "\(Self.noun(kind)) \(number) is not on the last stage of its workflow, so a session cannot close it. "
                + "Move it on with set_stage, or ask the owner."
        case let .epicUnaccepted(number, phrase):
            return "Epic \(number) closes on the owner's verdict on its last stage: hand it over there with "
                + "set_task review and wait for the verdict as a live session, their Accept on the epic in the "
                + "window or their words «\(phrase)»; once they accept, post what came of it into the epic's "
                + "feed and set_task done on the epic, whose answer says what to clean up. Your work as its "
                + "lead ends with its close, not before: until then do not end, clear or leave the session, "
                + "and do not offer the owner a command or skill that does."
        case let .noSuchStage(number, key):
            return "The workflow of item \(number) has no stage \(key). Use a stage key it lists."
        case let .notHeld(number):
            return "Item \(number) is not yours to move: take it with take_task first, or leave it to "
                + "the session that holds it."
        case .notAProject:
            return "`project` is not a project's folder: give the whole path of another project's folder, "
                + "or, in a git project, of a folder inside it; not the home folder or the root of the disk."
        case .noTrackerThere:
            return "That project has no tracker: its .saqlume/tracker folder is missing. Outside git a project is "
                + "the folder named itself, so name the one that holds .saqlume/tracker. Otherwise its owner "
                + "starts a tracker in Saqlume's window."
        case let .notYours(number):
            return "Item \(number) of that project is not a task this session added there: from another project "
                + "a session puts files only into the tasks it added."
        case let .stageStale(number):
            return "Item \(number) changed since it was shown: it no longer waits there, or the stage "
                + "is not where it was. Look at it again."
        case .workflowExists:
            return "This project has its own workflow already: .saqlume/tracker/workflow.md. Open it, "
                + "or go back to the shared workflow first."
        case let .workflowIsALink(name):
            return "A link stands where \(name) goes, and saqlume does not write through it. "
                + "Remove the link, then try again."
        case let .workflowWriteFailed(reason):
            return "saqlume could not change the workflow file: \(reason)."
        case let .workflowBroken(reason):
            return "The project's workflow file does not take the change: \(reason). Fix the file first."
        case .workflowChanged:
            return "The project's workflow file changed since it was shown. Look at it again."
        case let .stageNotesFull(key):
            return "Stage \(key) has \(TrackerWorkflowNotes.maximum) rules already. Remove one, "
                + "or merge two into one, first."
        case .badNote:
            return "A rule is one line of up to \(TrackerWorkflowNotes.maximumLength) characters, "
                + "with no <!-- or --> in it."
        case let .releasesOff(number) where number == 0:
            return "Releases are off in this project's workflow ({releases: none}, or no release cycle): "
                + "no release can be made or changed. Switch them on in the workflow first."
        case let .releasesOff(number):
            return "Releases are off in this project's workflow ({releases: none}, or no release cycle): "
                + "item \(number) cannot go into a release or move between them. Switch them on in the "
                + "workflow first."
        case let .releaseClosed(number):
            return "Release \(number) is closed: it keeps what it shipped and takes nothing more. "
                + "Choose an open release."
        case let .releaseAmbiguous(number, releases):
            return "Task \(number) is in more than one release: "
                + releases.map { "#\($0)" }.joined(separator: ", ")
                + ". Say which one it leaves with from, or add it to another one beside them with add: true."
        case let .releaseShipped(number, release):
            return "Release \(release) is closed: it keeps task \(number), which it shipped. To put the task into "
                + "another release too, move it there with add: true."
        case let .releaseUnfinished(number, tasks):
            return "Release \(number) still has \(tasks.count == 1 ? "a task" : "tasks") not done: "
                + tasks.map { "#\($0)" }.joined(separator: ", ")
                + ". It is not accepted, published or closed with them: finish them, "
                + "or ask the owner to move them to another release."
        case let .releaseChanged(number, handed, now):
            // In steps: as one expression Swift 6.1, the compiler of CI's
            // Xcode 16.4, gives it up.
            func list(_ numbers: [Int]) -> String {
                numbers.isEmpty ? "no tasks" : numbers.map { "#\($0)" }.joined(separator: ", ")
            }
            var before = "it was handed over before a handing over named its composition"
            if let handed {
                before = "it was handed over with \(list(handed)), and its composition changed since"
            }
            return "The owner's words accept release \(number), but not the composition it has now (\(list(now))): "
                + before
                + ". Their words accepted nothing: hand it over again (set_task review), and the owner "
                + "accepts the composition it has then."
        case let .releaseCompositionDiffers(number, said, now):
            return Self.compositionDiffers(number, said: said, now: now)
        case let .releaseHasTasks(number, tasks):
            return "Release \(number) has \(tasks.count == 1 ? "a task" : "tasks"): "
                + tasks.map { "#\($0)" }.joined(separator: ", ")
                + ". Move them out of it before deleting it."
        case let .offersOpen(number, offers):
            return "Item \(number) has \(offers.count == 1 ? "an offer" : "offers") the owner has not decided: "
                + (offers.count == 1 ? "offer " : "offers ")
                + TrackerRefusal.numbers(offers).replacingOccurrences(of: "#", with: "")
                + ". It does not close until the owner decides each: a task for later, fix it here, "
                + "or drop it."
        case let .offerDecided(number, offer):
            return "Offer \(offer) of item \(number) is decided already: the owner's decision stands."
        case let .routineEditDecided(key, edit):
            return "Edit \(edit) of routine @\(key) is decided already: the owner's decision stands."
        case let .routineEditGone(key, edit):
            return "Routine @\(key) changed since it was shown: edit \(edit) no longer waits. Look at it again."
        case let .questionOpen(number, questions):
            return "Item \(number) has \(questions.count == 1 ? "a question" : "questions") the owner has not answered: "
                + (questions.count == 1 ? "question " : "questions ")
                + TrackerRefusal.numbers(questions).replacingOccurrences(of: "#", with: "")
                + ". It stays on its stage until each is answered or withdrawn. Ask the owner to press an answer "
                + "under the question: an acceptance they already wrote then still stands. Or to write the answer "
                + "and the acceptance in one message: an answer written alone after it takes it back."
        case let .notATask(number):
            return "Item \(number) is not a task: only a task's changes have comments."
        case let .lineCommentsUnread(number):
            return "The comments on the changes of task \(number) cannot be read: \(TrackerLineComments.file) in its folder "
                + "is broken or written by a later Saqlume. Nothing was written."
        case let .noSuchLineComment(number, comment):
            return "Task \(number) has no comment \(comment.map(String.init) ?? "with this number") on its changes: "
                + "describe_tracker names them in line_comments. Nothing was written."
        case let .commentAnswerUnsaid(number, comment):
            return "Say in text why comment \(comment) on the changes of task \(number) is not done: the owner reads it "
                + "under the comment. Nothing was written."
        case let .tooManyLineComments(number, fits):
            return "Too many comments on the changes of task \(number) at once: the first \(fits) fit. Send them, then the rest."
        case let .packetKept(number):
            return "This entry of task \(number) holds comments sent to the session: it is neither changed nor deleted."
        case let .questionEnded(number, question):
            return "Question \(question) of item \(number) is no longer open."
        case let .ownerAnswer(number, question):
            return "The owner said no such words after question \(question) of item \(number) was asked: quote in quote "
                + "what they wrote in its feed or in your console, as they wrote it."
        case let .offerWord(number, offer):
            return "The owner said no such words after offer \(offer) of item \(number) was made: quote in quote what "
                + "they wrote in its feed or in your console that asks for a task of it, as they wrote it."
        case let .offerTaskMissing(task):
            return "The tracker has no task \(task): give added, the number of a task of this project made for the "
                + "offer, or leave it out to have the tracker make one of the offer."
        case let .offerElsewhere(number, offer):
            return "Offer \(offer) of item \(number) is of a task in another project: the owner's press on «a task "
                + "for later» under it makes the task there. Ask the owner to press it."
        case .ownerWord:
            return "A deferred task, or one in another project, is added only on the owner's words to this "
                + "session that ask for it: quote them in quote, as they wrote them. A finding beyond "
                + "the task you hold is offered to the owner with offer_task instead."
        // Whole in itself: a session started before the app was updated has
        // the tool's old description and the old text of its stage.
        case .noVerdict:
            return "An offer goes to the owner only with a judge's verdict. First look for a task on the finding "
                + "(describe_tracker: the open ones, deferred, archive): if one is open or deferred, add what "
                + "is new to it with post_task and make no offer. Then give a fresh agent, neither you nor "
                + "whoever found it, the finding in three lines (what happens, step by step, and who does it; "
                + "how often, and why so; what the user sees and loses and how they get out of it), the tasks "
                + "you found, the code and the bar of the project the finding is in. Offer it only if the judge "
                + "says to, your text corrected by what the judge found, and call offer_task again with "
                + "verdict, what the judge found, in one line of at most "
                + "\(HelperRouteRequest.longestOfferLine) characters, recommend, the decision the judge "
                + "recommends (task, fix or drop), and, if you like, reason, why, in at most as many. Pass them "
                + "even if your tool's description does not list them."
        case let .offerLineUnfit(field):
            return "The \(field) of an offer is one line of at most \(HelperRouteRequest.longestOfferLine) "
                + "characters, with no NUL, and this one does not fit. Shorten it"
                + (field == "reason" ? ", or leave reason out: it is optional," : "")
                + " and call offer_task again with the rest as it was: the offer was not made."
        case .questionNoVerdict:
            return "A question goes to the owner only with a judge's verdict, but for the one whether to show the "
                + "change in the window: ask that with show: true alone. First see whether the rules, the "
                + "request or the design already decide it: then do so and ask nothing. Then give a fresh "
                + "agent, neither you nor whoever asked it, the question with its options and text, the "
                + "rules, the code and the bar of the project: is it the owner's to decide, are the options "
                + "right and whole, which one does it recommend. Ask only if the judge says to, your words "
                + "corrected by what the judge found, and call ask_owner again with verdict, what the judge "
                + "found, in one line of at most \(HelperRouteRequest.longestOfferLine) characters, and, "
                + "with options, recommend, the number of the option the judge recommends, counted from 1, "
                + "and if you like reason, why, in at most as many; reason goes only with recommend. Pass "
                + "them even if your tool's description does not list them: the question was not asked."
        case let .questionLineUnfit(field):
            return "The \(field) of a question is one line of at most \(HelperRouteRequest.longestOfferLine) "
                + "characters, with no NUL, and this one does not fit. Shorten it"
                + (field == "reason" ? ", or leave reason out: it is optional," : "")
                + " and call ask_owner again with the rest as it was: the question was not asked."
        case let .questionShowAlone(keys):
            return "show: true asks the owner whether to show the change in the window, in the tracker's own "
                + "words: give it with task or epic alone, without \(keys.joined(separator: ", ")). Ask "
                + "anything else without show, with a judge's verdict: the question was not asked."
        }
    }
}

/// The one writer of a project's `.saqlume/tracker/` folder.
///
/// Every change runs on the actor, so two never interleave. A file is read
/// again right before it is changed, so an edit made outside meanwhile is kept,
/// and written whole to a temporary file beside it, then renamed over it: a
/// reader sees the old file or the new one, never half of one. Header changes
/// go through `TrackerFormat.replacingHeader` and feed entries through
/// `appending`, so bytes the change is not about stay as they were.
///
/// Folders are renamed and moved by `move` alone: `rename(2)` that never
/// replaces anything, then a relative symbolic link at the old place, so an old
/// path still leads to the folder. A folder being written into is not moved.
actor TrackerDesk {
    static let log = Logger(subsystem: "com.saqlume.Saqlume.helper", category: "tracker-history")
    static let orderStep = 1024
    static let largestImage = PictureFile.largest
    /// How long a closed item keeps the links of its old names.
    static let aliasLifetime: TimeInterval = 24 * 60 * 60

    /// Points where a test can step into a change. Production leaves them nil.
    struct Hooks: Sendable {
        /// Before a file is written; the folder is relative to `.saqlume/tracker/`
        /// and counts as being written into.
        var beforeCommit: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a folder was renamed, before the link at its old place (the
        /// old folder, relative to `.saqlume/tracker/`) is made.
        var afterMove: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After the commit that snapshots a closed item, before the desk
        /// asks whether it holds the whole folder (the lead's, relative to
        /// `.saqlume/tracker/`).
        var beforeSnapshotCheck: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// Before a closed item and what goes with it are taken into the
        /// archive, before anything is asked (the lead's folder).
        var beforeArchiving: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a snapshot found whole, before the folder is asked again
        /// and taken away.
        var afterSnapshot: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After the index was written, before a folder is taken away (the
        /// folder, relative to `.saqlume/tracker/`).
        var beforeTakingAway: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a folder was moved aside to go, before it is compared with
        /// its snapshot (the folder's own place).
        var afterMovingAside: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a folder moved aside was found as its snapshot holds it,
        /// before anything of it goes (the folder's own place).
        var beforeTakingApart: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a file of a folder going into the archive was moved into
        /// its trash and found as the snapshot holds it, before its name
        /// there is unlinked (the file at its own place, relative to
        /// `.saqlume/tracker/`).
        var beforeUnlinkingTaken: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// Whether a file written as its folder went into the archive is
        /// kept by a copy rather than a clone, as on a volume without
        /// clones.
        var cannotClone = false
        /// Whether a file of a folder going into the archive goes back to
        /// its name as on a volume that cannot rename only where nothing is.
        var cannotRenameExclusively = false
        /// After each piece of a file of a folder going into the archive
        /// was read (the descriptor it is read by).
        var afterReadingPiece: (@Sendable (Int32) -> Void)? = nil
        /// After a refused change's new file was taken aside and found the
        /// desk's own, before it is unlinked (the file, relative to
        /// `.saqlume/tracker/`).
        var beforeUnlinkingMade: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a refused change's new file was taken aside, before it is
        /// read (the file, relative to `.saqlume/tracker/`).
        var afterTakingAside: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// Stands in for `renamex_np` with `RENAME_EXCL` (absolute paths;
        /// sets `errno` as it does).
        var exclusiveRename: (@Sendable (String, String) -> Int32)? = nil
        /// Stands in for the rename of a routine's file under its name
        /// before task 393 (absolute paths): whether it went.
        var renameRoutineFile: (@Sendable (String, String) -> Bool)? = nil
        /// Whether a copy back to the path (absolute) is cut short halfway,
        /// as by a full disk.
        var cutsCopyBackShort: (@Sendable (String) -> Bool)? = nil
        /// After a copy back to the path (absolute) was marked, before the
        /// copy is made.
        var afterMarkingCopyBack: (@Sendable (String) -> Void)? = nil
        /// When a folder is stuck for a file git ignores, after git was
        /// asked, before it is remembered (the folder).
        var beforeSticking: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// When a snapshot stays incomplete, after git named the folder that
        /// is not whole, before it is asked why (that folder).
        var beforeHolding: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After the index was written and the folders taken away, before
        /// the commit that holds both.
        var beforeArchiveCommit: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// Whether a cut-short archiving is left as it is, not rolled back,
        /// as by a helper stopped there (the first folder): true stands for
        /// that stop.
        var leavesCutShort: (@Sendable (isolated TrackerDesk, String) -> Bool)? = nil
        /// After a reopened folder went back to its place, before the index
        /// loses its row (the folder).
        var beforeReopenIndex: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// After a note's workflow file was found as it was read, before
        /// the new one takes its place (the file's path); so too before the
        /// files of a new type or a new look of one are written (the path of
        /// the first).
        var beforeWorkflowNote: (@Sendable (isolated TrackerDesk, String) -> Void)? = nil
        /// In place of `TrackerWorkflowFiles.swapPlaces` for a note's file:
        /// a test steps in around the swap, or fails it.
        var workflowSwap: (@Sendable (String, String) -> Int32)? = nil
    }

    let project: String
    /// The tracker's folder, `.saqlume/tracker`.
    let root: String
    /// The folder `.saqlume` its history is of: the tracker, the routines
    /// and whatever else lies there (task 616).
    let history: HistoryRoot
    let clock: @Sendable () -> Date
    /// The zone a time written without its offset is read in: the
    /// machine's when the desk was made, as feeds from before task 163 were
    /// written.
    let zone: TimeZone
    /// The machine's zone now, which a time is written in with its offset
    /// (task 163): the hours and minutes the owner saw.
    private let currentZone: @Sendable () -> TimeZone
    nonisolated var writingZone: TimeZone { currentZone() }
    /// The desk's clock now.
    var now: Date { clock() }
    /// The index as the last scan and the preparation left it.
    var current: TrackerIndex
    /// Whether `prepare` went through once: from then on it asks git's
    /// presence and looks at what may have changed, nothing more.
    var prepared = false
    /// The blob hash of `archive.jsonl` as the desk last read or wrote it,
    /// nil when there was no file; `archiveChecked` says whether it was
    /// looked at at all. Not `archive.version`: a valid file need not be in
    /// the canonical form.
    var archiveSeen: String?
    var archiveChecked = false
    /// The message of a commit git refused, whose change stands on the
    /// disk alone: the next preparation commits it (`prepare`). Nil when
    /// nothing is owed.
    var unsaved: String?
    /// Whether the project's git leaves `.saqlume` out (`ProjectExclude`), as
    /// last asked; nil when it could not be told.
    var excluded: ProjectExclude.Answer? {
        didSet { current.isSeenByGit = excluded == .seen }
    }
    /// Whether this desk asked it for a folder already there.
    var exclusionAsked = false
    /// Whether `prepareHome` went through once, or a tracker's preparation.
    var homePrepared = false
    /// What the change under way made of `.saqlume`: taken back when it is
    /// refused.
    var madeHome: MadeHome?
    /// The hand-overs of `/clear` made while the project was not there, a
    /// disk away, a cycle's moves at a time in their order: written by the
    /// first preparation that finds the tracker (`settleOwedHandOvers`),
    /// before anything else reads or changes it (the third review of task
    /// 182, finding 2), each with its process and `bare` (task 179).
    var owedHandOvers: [[TrackerRekey]]
    /// Closed folders that did not go into the archive for a reason that
    /// trying again would not change (a folder unlike its snapshot, a
    /// repository of its own, a file git ignores), each with what was in
    /// it then: not tried
    /// again, nor logged again, until it changes.
    var archivingStuck: [String: ArchivingStuck] = [:]
    /// Folders left moved aside by an archiving whose place is taken,
    /// logged once each.
    var asideLogged: Set<String> = []
    /// The files taken of each folder going into the archive whose own
    /// folder came back to its place, relative to it: the rollback puts
    /// back these and nothing else. A folder not here comes back whole.
    var archivingTaken: [String: Set<String>] = [:]
    /// The files the last `takeApart` took and did not put back.
    var lastTaken: Set<String> = []
    /// The mode each file an archiving took had, by path relative to the
    /// tracker: a rollback puts it back (round 5, finding 8).
    var takenModes: [String: mode_t] = [:]
    /// The highest `.last-number` any scan of this desk saw: one lowered
    /// outside goes back up to it (`keepNumberSeen`). Nil until a tracker
    /// is read, and again once it is gone.
    var numberSeen: Int?
    /// The highest `img-<n>` a folder is known to have had, by folder
    /// relative to the tracker: the number of a deleted picture is not given
    /// to another (`nextImageNumber`, task 401).
    private var imageSeen: [String: Int] = [:]
    /// Grows on every write and on every scan that changed the index.
    private(set) var revision = 0
    /// The helper stopped (`stop`): the desk writes into the folder no more.
    private(set) var stopped = false
    private var changeContinuation: AsyncStream<Void>.Continuation?
    /// Writes under way, by folder relative to `.saqlume/tracker/`. While every write
    /// runs synchronously on the actor, no other change can see a count above
    /// zero, so `busy` is unreachable in production today: the gate is there for
    /// writes that will suspend (a large `put_file`), and the tests reach it
    /// through `Hooks.beforeCommit`.
    private var inFlight: [String: Int] = [:]
    /// The id each process `rekeyHolder` renamed goes by now, and the ids it
    /// left, while it runs: what a call under an id the process left with
    /// `/clear`, late after the cycle's rename, takes stands under the id the
    /// process goes by. A call under an id it has not left keeps it. By the
    /// process, not the id: a conversation `/resume`d under the old id in
    /// another process is not renamed (task 179).
    private var ids: [ProcessIdentity: (now: String, left: Set<String>)] = [:]
    private(set) var hooks = Hooks()
    /// What the helper keeps of a routine by its number outside the tracker,
    /// moved to its key by the move apart (task 426): the logs of its runs,
    /// with a link at the old place, and the print of its command, an
    /// awaited Allow too. Called again for a routine moved: it does nothing
    /// then. The project's path, the number, the key.
    let moveRoutineCache: (@Sendable (String, Int, RoutineKey) -> Void)?
    /// The routines of a number this desk moved apart, number to key: the
    /// snapshot tells the window (task 426). The process's memory alone.
    var movedRoutines: [Int: RoutineKey] = [:]
    /// The last `close_order` this desk gave ([nextCloseOrder]): the closes
    /// of one change are not in the scan yet when the next is given.
    private var lastCloseOrder = 0

    /// The `close_order` of the next close held by a session (task 182):
    /// one above every one the live items and the archive's rows have and
    /// the desk gave, so that of two closes in one second the later lists
    /// after (the first review of task 182, finding 6).
    func nextCloseOrder() -> Int {
        let live = current.items.compactMap(\.closeOrder).max() ?? 0
        let archived = current.archive?.rows.compactMap(\.closeOrder).max() ?? 0
        lastCloseOrder = max(lastCloseOrder, live, archived) + 1
        return lastCloseOrder
    }
    /// What the last change took into the archive, as it was before its
    /// folders went: the answer and the notes are told from it, for the
    /// list no longer has the items. Nil after a change that archived
    /// nothing.
    var lastArchived: TrackerArchived?
    /// What the sessions are to hear of the last change that moved an item's
    /// status, stage or gate (the design's "Events"), chosen in the change
    /// by the workflow it was given and the holders before it. Empty after
    /// any other change and after a refusal. Git refusing the commit keeps
    /// them: the change is on the disk then, and the next preparation
    /// commits it, so it stands (ruling 28).
    private(set) var lastEvents: [TrackerStageEvent] = []
    /// A change that wrote and was then refused (task 72: the stop at a
    /// limit is written, and the step that met it refused): its write is
    /// committed all the same, and its events stand.
    private var keptBeforeRefusal = false
    /// What `dropType` wrote, to put back when git refuses its commit, and
    /// how many tasks it gave another type.
    private var fileUndo: [FileDone] = []
    private var retyped = 0
    /// The stages' clocks (task 72): when the last tick was, and each task's
    /// seconds of work counted since its header's `worked` was last written,
    /// with the stage they belong to and when that was.
    private var clockTick: Date?
    private var clockPending: [Int: (stage: String, seconds: Double, since: Date)] = [:]
    /// How many times the desk read its folder: what a case asks of a tick
    /// with nothing due (task 72).
    private(set) var scans = 0
    /// When a change last wrote a task's clock (`foldClock`): the next
    /// tick counts its time from there, not from the desk's last tick (the
    /// codex review of task 72, round 2).
    private var clockStart: [Int: Date] = [:]

    /// Task [number] is back at work from now on a change of the owner's
    /// (task 435): the next tick counts from here.
    func workResumes(_ number: Int) { clockStart[number] = clock() }
    /// The longest stretch one tick counts: the daemon ticks every minute,
    /// and a longer gap is the Mac asleep, which is no work: none of it
    /// counts (the codex review of task 72, round 2).
    static let longestTick: TimeInterval = 180
    /// How often the counted time goes into the header: a restart of the
    /// helper loses at most this much of it.
    static let clockFlush: TimeInterval = 600
    /// The number the last change gave a new item (`makeItem`), nil when it
    /// made none: what a session that added a task hears, not the highest
    /// number of the list, which a folder laid by hand can hold (codex
    /// review 2026-12-01, finding 19).
    private(set) var lastMade: Int?
    /// The routine a `routineFeed` change is being made on: `item` gives it
    /// for `routineFeedNumber` meanwhile (task 426).
    private var routineFocus: RoutineKey?
    /// The number a change of a routine's feed is made out to, which no
    /// item has: numbers start at 1.
    static let routineFeedNumber = 0
    /// The last change wrote something: false when it found nothing to
    /// write (`perform`).
    private(set) var lastWrote = false
    /// Whether the last change named documents of a gate (`nameGateFiles`).
    var lastNamedGateFiles = false
    /// The brief the last change gave a reviewer or a judge (task 388), a new
    /// one or the last again; nil after any other change.
    var lastBrief: TrackerBriefIssued?
    /// The folders the change under way made for new items, relative to
    /// `.saqlume/tracker/`, each with the item's file `makeItem` wrote into it:
    /// taken back when git refuses its commit.
    private var madeFolders: [(folder: String, file: String)] = []
    /// What the desk last wrote into each file of `madeFolders`: one that
    /// holds anything else is someone else's now, and stays.
    private var madeTexts: [String: Data] = [:]
    /// Whether the change under way wrote an offer's decision into its
    /// item's file: a task for later it made is named there from then on,
    /// and stays when the change fails after.
    private var decisionWritten = false
    /// The files whose put back failed with nothing in their place, by the
    /// path they go back to: each preparation tries them again, before
    /// anything commits (round 19, finding 3), and the log names each once
    /// (round 20, finding 5).
    private var leftAside: Set<String> = []
    /// The change under way committed after it made an item (an archive's
    /// snapshot): what it made may be in the history, and stays.
    private var changeCommitted = false
    /// The change git refused to commit is on the disk all the same, for the
    /// next one to commit.
    private var changeStands = false

    /// Whether a live session holds what a header's `session` names: the
    /// daemon's word, for the desk sees no processes. An event for a holder
    /// that is gone goes into the feed instead (`cycleEvent`).
    private let isLive: @Sendable (String) -> Bool
    /// Whether what a header's `session` names sleeps: no process, and a
    /// grey row of its conversation the owner's (task 277). Such a holder
    /// is live (`isLive` says so too) by its id when the process recorded
    /// for it is gone (`heardLive`).
    private let isAsleep: @Sendable (String) -> Bool
    /// Whether a process runs: the daemon's word, from the cycle's table. A
    /// holder whose process runs is that process's alone, and lives
    /// (`heldBy`, task 179).
    private let isRunning: @Sendable (ProcessIdentity) -> Bool
    /// The one running process a live session goes by under a header's
    /// `session` value, or the Codex window that shows the thread, or nil
    /// when none or more than one: the daemon's word
    /// (`LiveHelperDaemon.processUnder`). Who is told in place of a holder
    /// whose process is gone is told by it, and so heard by it (the seventh
    /// and eighth reviews of task 179).
    private let processUnder: @Sendable (String) -> ProcessIdentity?
    /// Whether two headers' `session` values name one session by two ids:
    /// the daemon's word, for the registry may know a `/clear` the desk has
    /// not followed yet (`rekeyHolder`), and a Codex window's threads are
    /// one. What tells a session's other work in an event (`otherWork`,
    /// task 173, codex review finding 1).
    private let sameSession: @Sendable (String, String) -> Bool
    /// The user's language, asked anew at each reading: the owner's words
    /// accept a stage in it and in English (task 170).
    private let language: @Sendable () -> AppLanguage.Resolved
    /// Which tasks words name, of this project and of others, asked anew at
    /// each reading: a project gets a name or a task meanwhile (task 527).
    nonisolated let names: @Sendable () -> TrackerMentions
    /// The owner's settings, asked anew at each use (task 562).
    let tuned: SettingsInForce

    init(
        project: String, clock: @escaping @Sendable () -> Date, zone: TimeZone,
        currentZone: (@Sendable () -> TimeZone)? = nil,
        isLive: @escaping @Sendable (String) -> Bool = { _ in true },
        isAsleep: @escaping @Sendable (String) -> Bool = { _ in false },
        isRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        processUnder: @escaping @Sendable (String) -> ProcessIdentity? = { _ in nil },
        sameSession: @escaping @Sendable (String, String) -> Bool = { $0 == $1 },
        language: @escaping @Sendable () -> AppLanguage.Resolved = { .ru },
        names: @escaping @Sendable () -> TrackerMentions = { .bare },
        tuned: @escaping SettingsInForce = { .untouched },
        owing owedHandOvers: [[TrackerRekey]] = [],
        moveRoutineCache: (@Sendable (String, Int, RoutineKey) -> Void)? = nil
    ) {
        self.project = project
        self.owedHandOvers = owedHandOvers
        self.moveRoutineCache = moveRoutineCache
        self.isLive = isLive
        self.isAsleep = isAsleep
        self.isRunning = isRunning
        self.processUnder = processUnder
        self.sameSession = sameSession
        self.language = language
        self.names = names
        self.tuned = tuned
        self.root = SaqlumeFolder.tracker(project)
        self.history = SaqlumeFolder.history(project)
        self.clock = clock
        self.zone = zone
        self.currentZone = currentZone ?? { zone }
        var first = TrackerScan.scan(project: project)
        // Read as every scan of the desk reads it (`plainScan`): the first
        // rescan finds no change in it, and moves no revision (task 426).
        if first.hasHome { first.routineArchive = Self.readRoutineArchive(project: project) }
        self.current = first
        // The number found when the desk is made counts from the start: a
        // first preparation with nothing to do scans nothing.
        self.numberSeen = current.lastNumber
    }

    deinit {
        changeContinuation?.finish()
    }

    func index() -> TrackerIndex { current }

    /// The helper stops: returns once the turn under way is over, and the
    /// folder is another helper's from then on. Whoever still holds the
    /// desk — a watch's last «changed» on its way, a routine's end —
    /// changes nothing by it: a reading goes by the index the last scan
    /// left and writes nothing, and a change is refused as one asked of a
    /// stopped helper is (`sessionTrackerDesk`). A late reading moved
    /// folders apart under the next helper (task 458).
    func stop() {
        stopped = true
        changeContinuation?.finish()
        changeContinuation = nil
    }

    /// The workflow that applies changed outside the folder — the owner's
    /// own file, or the language of the standard — which no scan of it
    /// sees: a new revision, so the window reads the list, and the workflow
    /// it carries, again.
    func workflowChanged() {
        announce()
    }

    /// Reads the folder again and readies the tracker (`prepare`); a changed
    /// index is a new revision. Nothing once the desk stopped (`stop`).
    /// [foreign] when a file of `.saqlume` no scan reads changed — the
    /// owner's own, or `queues.json`: the history takes it though the index
    /// is as it was.
    func rescan(foreign: Bool = false) {
        guard !stopped else { return }
        let before = current
        current = scanned()
        let outside = current != before
        // First, so that a file lost outside comes back from `HEAD` before
        // its loss is committed.
        let ready = prepareLogged()
        guard foreign || current != before else { return }
        // An edit made outside goes into the history: here, on the actor,
        // so no change of the desk's gets in.
        if outside || foreign, ready, current.git == .ok, historyGoesOn {
            commitHistory("Changed outside saqlume")
        }
        guard current != before else { return }
        announce()
    }

    /// Whether a change made outside goes into the history: with a tracker
    /// always, without one once the history began. A `.saqlume` the owner
    /// made is theirs until Saqlume writes into it.
    private var historyGoesOn: Bool {
        current.exists || (current.hasHome && exists(history.path + "/.git"))
    }

    /// The folder as the scan reads it, with what the desk found of git and
    /// the archive index kept.
    /// A `.last-number` lowered outside is raised back first
    /// (`keepNumberSeen`), so no scan hands the lowered one on.
    func scanned() -> TrackerIndex {
        scans += 1
        var fresh = plainScan()
        if fresh.exists, keepNumberSeen(fresh.lastNumber) { fresh = plainScan() }
        if let number = fresh.lastNumber { numberSeen = max(numberSeen ?? number, number) }
        return fresh
    }

    private func plainScan() -> TrackerIndex {
        var fresh = TrackerScan.scan(project: project)
        fresh.git = current.git
        fresh.isSeenByGit = current.isSeenByGit
        fresh.archive = current.archive
        fresh.archiveWritable = current.archiveWritable
        if fresh.hasHome { fresh.routineArchive = Self.readRoutineArchive(project: project) }
        return fresh
    }

    /// `.last-number` lowered outside a running helper (`disk`, as read)
    /// goes back up to the highest this desk saw, before anything commits
    /// the lowered one: a number removed with its folder is not given again
    /// (codex review 2026-12-01, rounds 2 and 3). Asked by every scan and at
    /// the start of every preparation, for a commit's `add -A` takes the
    /// file as it is. Written as `restoreLastNumber` writes it, and true
    /// then; a failure is logged, and the issue's own checks remain. A file
    /// gone or not a number is `restoreLastNumber`'s.
    func keepNumberSeen(_ disk: Int?) -> Bool {
        guard current.git == .ok, let disk, let seen = numberSeen, disk < seen else { return false }
        do {
            try commit("\(seen)\n", file: TrackerScan.lastNumberFile, folder: "")
            return true
        } catch {
            Self.log.error(
                "A lowered .last-number could not be raised again: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// `prepare` for a reading: a failure is logged, and the reading goes
    /// on with what there is. A changed index is a new revision.
    func ready() {
        guard !stopped else { return }
        let before = current
        prepareLogged()
        if current != before { announce() }
    }

    @discardableResult
    private func prepareLogged() -> Bool {
        do {
            try prepare()
            return true
        } catch {
            Self.log.error(
                "The tracker could not be readied: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Wakes once per change; yields coalesce. There is one subscriber: a new
    /// call finishes the stream the previous call returned.
    func changes() -> AsyncStream<Void> {
        changeContinuation?.finish()
        let (stream, continuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        changeContinuation = continuation
        return stream
    }

    func setHooks(_ hooks: Hooks) {
        self.hooks = hooks
    }

    /// Makes [change] of routine [key], the helper's own. One git would not
    /// commit is made all the same: it is on the disk, and the next one
    /// commits it. Refused, a run whose begin it is would be taken for none,
    /// and found in the header by nobody (task 383).
    func applyRoutine(_ key: RoutineKey, _ change: RoutineChange) throws {
        do {
            _ = try apply(.routine(key: key, change: change))
        } catch {
            guard changeStands else { throw error }
        }
    }

    func apply(_ change: TrackerChange) throws -> TrackerIndex {
        guard !stopped else { throw LiveHelperDaemonError.stageUnavailable }
        lastArchived = nil
        lastEvents = []
        lastMade = nil
        lastWrote = false
        lastNamedGateFiles = false
        lastBrief = nil
        madeHome = nil
        madeFolders = []
        madeTexts = [:]
        fileUndo = []
        retyped = 0
        decisionWritten = false
        changeCommitted = false
        changeStands = false
        rescan()
        try prepare()
        // Every change goes into the history, so none goes without one.
        switch current.git {
        case .ok: break
        case .missing: throw TrackerRefusal.noGit
        case .inProjectGit: throw TrackerRefusal.inProjectGit
        }
        var message = historyMessage(change)
        let wrote: Bool
        do {
            wrote = try perform(change)
            if case let .dropType(_, to?, _, _, _) = change, retyped > 0 {
                message += ", \(retyped == 1 ? "1 task" : "\(retyped) tasks") to \(to)"
            }
            lastWrote = wrote
            // A task the change closed lets go of the tasks waiting on it,
            // in the same commit (task 135).
            if wrote { _ = try wakeWaiters() }
        } catch {
            if keptBeforeRefusal {
                keptBeforeRefusal = false
                lastWrote = true
                current = scanned()
                defer { announce() }
                do {
                    try historyCommit(message)
                    unsaved = nil
                } catch {
                    unsaved = message
                }
                throw error
            }
            if change.decidesAnOffer, !madeFolders.isEmpty, !decisionWritten {
                // A task for later whose decision did not reach the item's
                // file is taken back as a refused commit's items are, before
                // the rescan commits it as an edit from outside: the offer
                // stays open, and a press again makes the task once (codex
                // review of task 181, rounds 2 and 3). `.last-number` keeps
                // its number, skipped; the rescan commits it.
                _ = takeBackMadeFolders()
            }
            takeBackHome()
            // Part of the change may have reached the disk.
            rescan()
            lastEvents = []
            throw error
        }
        if wrote {
            current = scanned()
            defer { announce() }
            // Before the answer and before the next change: the commit
            // holds this change alone. Git refusing it refuses the change,
            // which stays on the disk for the next preparation to commit.
            do {
                try historyCommit(message)
            } catch {
                // A type taken away goes back whole: half of it would be
                // tasks of another type and no word of why (task 534).
                if case .dropType = change {
                    let whole = putBack(fileUndo)
                    current = scanned()
                    if !whole { unsaved = message }
                    throw error
                }
                // The first routine of a project goes with the folder made
                // for it, and nothing of it is owed.
                if takeBackHome() {
                    current = scanned()
                    unsaved = nil
                    lastEvents = []
                    throw error
                }
                // New items git refused to keep are taken back, so that a
                // retry makes them once (codex review 2026-12-01, finding
                // 7); `.last-number` keeps their numbers, skipped, and is
                // owed alone. A decision of an offer keeps the task it made:
                // the decision stays on the disk naming it, and the offer,
                // decided, makes none again (codex review of task 181).
                let every: Bool?
                if change.decidesAnOffer {
                    madeFolders = []
                    madeTexts = [:]
                    every = nil
                } else {
                    every = takeBackMadeFolders()
                }
                // As the disk is now, whatever went meanwhile and by whom.
                current = scanned()
                if every == true {
                    unsaved = unsaved ?? Self.skippedNumbers
                } else {
                    unsaved = message
                    changeStands = true
                }
                // The change stays on the disk and the next preparation
                // commits it: it stands, and so do its events.
                throw error
            }
            // `add -A` took whatever an earlier refusal left owed too.
            unsaved = nil
            // A new tracker's history began with it; its index is read now.
            if change == .create { try prepare() }
        }
        return current
    }

    /// What the commit of numbers skipped says: the items that took them
    /// were taken back when git refused their change.
    static let skippedNumbers = "Skip the numbers of items git refused"

    /// Removes the folders the change made for new items, only as
    /// `makeItem` made them: the item's file, then the folder, which
    /// `rmdir` refuses to remove when anything else was written into it
    /// meanwhile. One that will not go is logged, and stays for the next
    /// preparation to commit. When the change committed already (an
    /// archive's snapshot took the release a close made), or another
    /// client of the history committed any of them, none is taken: the
    /// history and what points at them keep them, an epic with its tasks.
    /// Each file is asked about once more just before it goes, so one
    /// committed meanwhile stays (codex review 2026-12-06, rounds 6 to 9).
    /// Git that cannot say is no commit of the change's: the item goes,
    /// and a retry makes it once. An epic whose task's folder stays keeps
    /// its file too. True when every new item's file is gone, so that only
    /// the skipped numbers are owed; false when one stays; nil when none
    /// was taken.
    private func takeBackMadeFolders() -> Bool? {
        guard !madeFolders.isEmpty else { return nil }
        defer {
            madeFolders = []
            madeTexts = [:]
        }
        guard !changeCommitted else { return nil }
        for (_, file) in madeFolders where TrackerHistory.holds(history, path: Self.inHistory(file)) == true {
            return nil
        }
        var every = true
        var stayed: [String] = []
        // Deepest first: an epic's tasks before the epic.
        for (folder, file) in madeFolders.reversed() {
            if stayed.contains(where: { $0.hasPrefix(folder + "/") })
                || TrackerHistory.holds(history, path: Self.inHistory(file)) == true
            {
                stayed.append(folder)
                every = false
                continue
            }
            guard takeAwayMade(file) else {
                stayed.append(folder)
                every = false
                continue
            }
            if rmdir(absolute(folder)) == 0 || errno == ENOENT { continue }
            stayed.append(folder)
            let reason = String(cString: strerror(errno))
            Self.log.error(
                "A new item git refused stays at \(folder, privacy: .public): \(reason, privacy: .public)")
        }
        return every
    }

    /// The name a refused change's new file has while the desk looks at it
    /// (`takeAwayMade`).
    static let takenAsideSuffix = ".saqlume-taken-back"

    /// Takes a refused change's new file `file` away, unless someone wrote
    /// it since the desk did: then it is theirs, and stays. Whether it is
    /// gone.
    ///
    /// It is taken aside first and read there, after git was asked (round
    /// 10, findings 2 and 3; round 13, finding 2): a writer replacing it
    /// from now on writes a new file in its place, which stays (round 14,
    /// finding 5). A file that is not the desk's, or that cannot be
    /// unlinked, goes back, never over another (round 15, finding 3). A
    /// volume that cannot rename only where nothing is (exFAT) takes it
    /// aside with a plain rename once nothing has the aside name, which no
    /// one writes (round 15, finding 1; round 16, finding 2). One a helper
    /// that stopped midway left aside, the next first preparation puts back
    /// (`restoreTakenAside`).
    private func takeAwayMade(_ file: String) -> Bool {
        let path = absolute(file)
        let aside = path + Self.takenAsideSuffix
        if exclusiveRename(path, aside) != 0 {
            switch errno {
            case ENOENT:
                return true
            case ENOTSUP, EINVAL:
                var info = stat()
                guard lstat(aside, &info) != 0, errno == ENOENT else { return false }
                if rename(path, aside) != 0 { return errno == ENOENT }
            default:
                return false
            }
        }
        hooks.afterTakingAside?(self, file)
        if FileManager.default.contents(atPath: aside) == madeTexts[file] {
            hooks.beforeUnlinkingMade?(self, file)
            if unlink(aside) == 0 || errno == ENOENT { return true }
        }
        putBack(aside, to: path)
        return false
    }

    /// `renamex_np` with `RENAME_EXCL`, or the hooks' stand-in for it.
    private func exclusiveRename(_ from: String, _ to: String) -> Int32 {
        if let rename = hooks.exclusiveRename { return rename(from, to) }
        return renamex_np(from, to, UInt32(RENAME_EXCL))
    }

    /// Moves `aside` back to `path` where nothing is there; one that cannot
    /// go back stays where it is, in the log. Whether it went back.
    ///
    /// A volume that cannot rename only where nothing is (exFAT) gets a copy
    /// in a file made only where nothing is: a plain rename would write
    /// over a file someone made there meanwhile (round 17, finding 1).
    @discardableResult
    private func putBack(_ aside: String, to path: String) -> Bool {
        let again = leftAside.remove(path) != nil
        if exclusiveRename(aside, path) == 0 { return true }
        if errno == ENOTSUP || errno == EINVAL, copyBack(aside, to: path) { return true }
        if !again { Self.log.error("A new item's file is kept at \(aside, privacy: .public)") }
        var info = stat()
        if lstat(path, &info) != 0, errno == ENOENT, lstat(aside, &info) == 0 { leftAside.insert(path) }
        return false
    }

    /// Tries again the put backs that failed with nothing in their place;
    /// one whose file aside is gone is let go. Whether one went back.
    func retryLeftAside() -> Bool {
        var any = false
        for path in leftAside {
            var info = stat()
            guard lstat(path + Self.takenAsideSuffix, &info) == 0 else {
                leftAside.remove(path)
                continue
            }
            any = putBackTakenAside(path) || any
        }
        return any
    }

    /// Whether `bytes` begin with `head`: a copy of them cut short, or whole.
    private static func begins(_ bytes: Data, with head: Data) -> Bool {
        head.count <= bytes.count && bytes.prefix(head.count) == head
    }

    /// What marks a copy back under way (`copyBack`).
    static let puttingBackSuffix = ".saqlume-putting-back"

    /// Copies `aside` into a new file at `path`, made only where nothing is,
    /// and unlinks `aside` once the copy and its name are on the disk.
    ///
    /// A copy cut short goes while it is still the one made here (round
    /// 18, finding 1): left in place it read as a broken item and kept
    /// the whole one aside from ever going back. One a helper that stopped
    /// midway left, the mark beside it names, and the next first
    /// preparation puts the whole one back over it (`putBackTakenAside`).
    private func copyBack(_ aside: String, to path: String) -> Bool {
        var info = stat()
        guard lstat(aside, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            let bytes = FileManager.default.contents(atPath: aside)
        else { return false }
        let marker = path + Self.puttingBackSuffix
        // Only where nothing is: a file by the mark's name is someone's,
        // and the file aside waits while it is there (round 22, finding 1).
        let marked = open(marker, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard marked >= 0 else { return false }
        close(marked)
        // The mark is on the disk before the copy's name can be.
        Self.syncFolder(of: path)
        hooks.afterMarkingCopyBack?(path)
        let made = open(path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, info.st_mode & 0o7777)
        guard made >= 0 else {
            unlink(marker)
            return false
        }
        let handle = FileHandle(fileDescriptor: made, closeOnDealloc: true)
        do {
            if hooks.cutsCopyBackShort?(path) == true {
                try handle.write(contentsOf: bytes.prefix(bytes.count / 2))
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try handle.write(contentsOf: bytes)
            #if os(macOS)
            if fcntl(made, F_FULLFSYNC) != 0 { try handle.synchronize() }
            #else
            try handle.synchronize()  // On Linux fsync is the whole flush.
            #endif
            try handle.close()
        } catch {
            // What is in place is the copy while it is a file whose bytes
            // begin these: exFAT numbers a file anew as it grows, so its
            // inode tells nothing (round 19, finding 1). Any other file,
            // one that cannot be read too, is someone else's and stays
            // (round 20, finding 4); so does the mark if the copy cannot go.
            var there = stat()
            if lstat(path, &there) == 0, there.st_mode & S_IFMT == S_IFREG,
                let read = FileManager.default.contents(atPath: path), Self.begins(bytes, with: read)
            {
                if unlink(path) == 0 || errno == ENOENT { unlink(marker) }
            } else {
                unlink(marker)
            }
            return false
        }
        Self.syncFolder(of: path)
        if unlink(aside) != 0 && errno != ENOENT {
            Self.log.error("A new item's file went back, and its copy stays at \(aside, privacy: .public)")
        }
        // The file aside is gone on the disk before its mark is.
        Self.syncFolder(of: path)
        unlink(marker)
        return true
    }

    /// Puts the folder `path` is in on the disk, its names with it.
    private static func syncFolder(of path: String) {
        let folder = open(path.parentPath, O_RDONLY | O_CLOEXEC)
        guard folder >= 0 else { return }
        #if os(macOS)
        if fcntl(folder, F_FULLFSYNC) != 0 { fsync(folder) }
        #else
        fsync(folder)  // On Linux fsync is the whole flush.
        #endif
        close(folder)
    }

    /// Puts back the item files a taking back a helper stopped midway left
    /// aside (`takeAwayMade`), before anything is read or committed: such a
    /// folder would read as no item, and its file would go into the history
    /// under another name (round 15, finding 2). Only an item's own file,
    /// in an item's folder or an epic's task's that holds no item's file,
    /// is the desk's: another file by the name keeps it (round 16, finding
    /// 3; round 21, finding 2). Whether one went back.
    func restoreTakenAside() -> Bool {
        var any = false
        for folder in Self.folders(in: root) {
            any = Self.itemFiles.reduce(any) { putBackTakenAside(folder + "/" + $1) || $0 }
            for inner in Self.folders(in: folder) {
                any = Self.itemFiles.reduce(any) { putBackTakenAside(inner + "/" + $1) || $0 }
            }
        }
        return any
    }

    /// The files an item's folder has the item in.
    private static let itemFiles = TrackerItemKind.files

    /// The folders, not hidden and not links, right in `path`.
    private static func folders(in path: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.map { path + "/" + $0 }.filter {
            var info = stat()
            return lstat($0, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
        }
    }

    private func putBackTakenAside(_ path: String) -> Bool {
        let aside = path + Self.takenAsideSuffix
        let marker = path + Self.puttingBackSuffix
        var info = stat()
        // A folder already an item's is not the desk's to make one of: an
        // `epic.md` put back beside a `task.md` would read as a broken epic.
        let folder = path.parentPath
        let name = (path as NSString).lastPathComponent
        if Self.itemFiles.contains(where: { $0 != name && lstat(folder + "/" + $0, &info) == 0 }) { return false }
        // Nor is a folder with two items' files aside: which one is the
        // desk's it cannot tell (round 22, finding 4).
        if Self.itemFiles.contains(where: {
            $0 != name && lstat(folder + "/" + $0 + Self.takenAsideSuffix, &info) == 0
        }) {
            return false
        }
        let asideHere = lstat(aside, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        // The desk's mark is an empty plain file; anything else by its name
        // is someone's, and stays (round 21, finding 1).
        if lstat(marker, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == 0 {
            // A copy back a helper stopped midway: what is in place is that
            // copy, whole or cut short, while its bytes begin those aside. A
            // file anyone wrote there since is theirs, and stays (round 19,
            // finding 2).
            if asideHere, lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                let there = FileManager.default.contents(atPath: path),
                let whole = FileManager.default.contents(atPath: aside),
                Self.begins(whole, with: there)
            {
                guard unlink(path) == 0 || errno == ENOENT else { return false }
            }
            unlink(marker)
        }
        guard asideHere else { return false }
        return putBack(aside, to: path)
    }

    /// Commits whatever changed into the tracker's history, as
    /// `TrackerHistory.commit`, and answers `HEAD`. Every commit of the desk
    /// goes through here or `startTrackerHistory`, so `HEAD`'s
    /// `.last-number` never goes down (`holdLastNumber`).
    @discardableResult
    func historyCommit(_ message: String) throws -> String {
        // A git begun in the project since is to leave the folder out.
        if excluded != .excluded { keepOutOfProjectGit() }
        try holdLastNumber()
        let made = try TrackerHistory.commit(history, message: message)
        // A commit before the change made anything holds none of it (an
        // edit outside the scan commits; round 10).
        if !madeFolders.isEmpty { changeCommitted = true }
        return made
    }

    /// Starts the tracker's history, as `TrackerHistory.start`, its first
    /// commit held as `historyCommit` holds every other.
    func startTrackerHistory() throws {
        try holdLastNumber()
        try TrackerHistory.start(history)
    }

    /// Before a commit: a `.last-number` gone, not a number, or below the
    /// highest of `HEAD`'s and the desk's (`numberSeen`) is written back to
    /// that highest first, as `restoreLastNumber` writes it. No commit then
    /// takes a lost or lowered number into `HEAD`, where a helper begun
    /// later would find it (codex review 2026-12-01, round 5). The write
    /// failing refuses the commit: its change stays on the disk, owed.
    private func holdLastNumber() throws {
        // No tracker, no number: the history goes on for the routines.
        guard SaqlumeFolder.isFolder(root) else { return }
        let head = TrackerHistory.show(
            history, revision: "HEAD", path: Self.inHistory(TrackerScan.lastNumberFile))
            .flatMap { TrackerScan.parseLastNumber(String(decoding: $0, as: UTF8.self)) }
        guard let top = [head, numberSeen].compactMap({ $0 }).max() else { return }
        if let disk = TrackerScan.readLastNumber(root), disk >= top { return }
        try commit("\(top)\n", file: TrackerScan.lastNumberFile, folder: "")
    }

    /// Commits into the tracker's history; a refusal is logged, and the
    /// edit stands without its commit until the next preparation's.
    private func commitHistory(_ message: String) {
        do {
            try historyCommit(message)
            unsaved = nil
        } catch {
            unsaved = unsaved ?? message
            Self.log.error(
                "The tracker's history could not commit: \(String(describing: error), privacy: .public)")
        }
    }

    /// Removes the links left by renames whose item has been closed for longer
    /// than `aliasLifetime`. A link whose target cannot be found stays. A
    /// tracker that takes no changes, without git or in the project's git,
    /// keeps them all: removing one would be a change no commit holds, in
    /// the project's tree before the owner untracks it (codex review
    /// 2026-12-01, finding 12).
    func sweepAliases(now: Date) {
        guard !stopped else { return }
        rescan()
        guard current.exists, current.git == .ok else { return }
        var itemsByPath: [String: TrackerItem] = [:]
        for item in current.items {
            if let real = realPath(absolute(item.folder)) { itemsByPath[real] = item }
        }
        var removed = false
        for alias in current.aliases.keys {
            let path = absolute(alias)
            guard isSymbolicLink(path), let real = realPath(path), let item = itemsByPath[real],
                let closed = item.closed.flatMap(Self.parseStamp),
                now.timeIntervalSince(closed) > Self.aliasLifetime
            else { continue }
            if unlink(path) == 0 { removed = true }
        }
        if removed { rescan() }
    }

    /// The change as the history's commit says it: a removed item by its
    /// title too, read while it is still there; an archived epic as an epic.
    private func historyMessage(_ change: TrackerChange) -> String {
        switch change {
        case let .remove(number, _, _):
            if let item = current.item(number) { return "\(change.summary): \(item.title)" }
        case let .reopen(number, _):
            if let row = current.archive?.row(number) { return "Reopen \(row.kind.rawValue) \(number)" }
        case let .forget(number, _):
            if let row = current.archive?.row(number) { return "Forget \(row.kind.rawValue) \(number)" }
        default:
            break
        }
        return change.summary
    }

    func announce() {
        revision += 1
        changeContinuation?.yield()
    }

    // MARK: Changes

    /// Makes the change; false when there was nothing to write.
    private func perform(_ change: TrackerChange) throws -> Bool {
        if !current.exists, routineFocus == nil, !change.needsNoTracker { throw TrackerRefusal.noTracker }
        switch change {
        case .create:
            try create()
            return true
        case let .addRoutine(key, title, body, settings):
            try addRoutine(key: key, title: title, body: body, settings: settings)
            return true
        case let .routineFeed(key, inner):
            guard inner.isRoutineFeed else { throw TrackerRefusal.routineOwnerOnly(key) }
            _ = try routineItem(key)
            routineFocus = key
            defer { routineFocus = nil }
            return try perform(inner)
        case let .removeRoutine(key):
            try removeRoutine(key)
            return true
        case let .reopenRoutine(key):
            try reopenRoutine(key)
            return true
        case let .forgetRoutine(key):
            try forgetRoutine(key)
            return true
        case let .routine(key, routineChange):
            return try performRoutine(key, routineChange)
        case let .agentProposeEdit(key, by, proposal):
            try agentProposeEdit(key: key, by: by, proposal: proposal)
            return true
        case let .decideEdit(key, edit, decision, base, scriptPrint):
            try decideEdit(key: key, edit: edit, decision: decision, base: base, scriptPrint: scriptPrint)
            return true
        case let .agentSetEdit(key, by, edit, decision, quote, heard):
            try agentSetEdit(key: key, by: by, edit: edit, decision: decision, quote: quote, heard: heard)
            return true
        case let .addTask(epic, title, body, after, slug, tags, type, deferred, workflow):
            let type = try Self.newTaskType(type, in: workflow)
            let number = try freshNumber()
            let parent = try parentFolder(epic: epic)
            let place = try placement(in: siblings(epic: epic), after: after, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: number, title: title, body: body, parent: parent,
                order: place.order, kind: .task, slug: slug, tags: tags, type: type,
                deferred: deferred)
            return true
        case let .addEpic(title, body, after, slug):
            let number = try freshNumber()
            let place = try placement(in: siblings(epic: nil), after: after, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: number, title: title, body: body, parent: "",
                order: place.order, kind: .epic, slug: slug)
            return true
        case let .edit(number, title, body):
            return try edit(number: number, title: title, body: body)
        case let .deleteEntry(number, entry, at, author):
            try deleteEntry(number: number, entry: entry, at: at, author: author)
            return true
        case let .deleteFile(number, name):
            try deleteFile(number: number, name: name)
            return true
        case let .editEntry(number, entry, at, author, text, keep, images, files, to):
            try editEntry(
                number: number, entry: entry, at: at, author: author, text: text, keep: keep,
                images: images, files: files, to: to)
            return true
        case let .reply(number, text, images, entry, at, author, files, workflow, to):
            let quoted = try entryNamed(number: number, entry: entry, at: at, author: author)
            try comment(
                number: number, text: text, images: images, files: files,
                quote: TrackerFormat.quoting(quoted), workflow: workflow, to: to)
            return true
        case let .setStatus(number, status, seen, workflow):
            try setStatus(number: number, status: status, seen: seen, workflow: workflow)
            return true
        case let .comment(number, text, images, files, workflow, to):
            try comment(number: number, text: text, images: images, files: files, workflow: workflow, to: to)
            return true
        case let .place(number, epic, after):
            return try place(number: number, epic: epic, after: after)
        case let .renameFolder(number, slug):
            return try renameFolder(number: number, slug: slug)
        case let .importTodo(epics, tasks, workflow):
            try importTodo(epics: epics, tasks: tasks, workflow: workflow)
            return !epics.isEmpty || !tasks.isEmpty
        case let .fillArchive(workflow):
            return try fillOldArchiveRows(workflow: workflow) > 0
        case let .markRead(number, entries, addressee):
            return try markRead(number: number, entries: entries, addressee: addressee)
        case let .setMode(number, mode, workflow):
            return try setMode(number: number, mode: mode, workflow: workflow)
        case let .setType(number, type, workflow):
            return try setType(number: number, type: type, workflow: workflow)
        case let .setTags(number, tags):
            return try setTags(number: number, tags: tags)
        case let .setFields(number, values, expected, by, expecting, workflow):
            return try setFields(
                number: number, values: values, expected: expected, by: by, expecting: expecting, workflow: workflow)
        case let .letGo(epic):
            return try letGo(epic: epic)
        case let .releaseHolder(holder, process):
            return try releaseHolder(holder, process: process)
        case let .remove(number, withTasks, workflow):
            try remove(number: number, withTasks: withTasks, workflow: workflow)
            return true
        case let .reopen(number, tip):
            try reopen(number: number, tip: tip)
            return true
        case let .forget(number, withTasks):
            try forget(number: number, withTasks: withTasks)
            return true
        case let .rekeyHolder(from, to, process, bare):
            return try rekeyHolders([TrackerRekey(from: from, to: to, process: process, bare: bare)])
        case let .rekeyHolders(moves):
            return try rekeyHolders(moves)
        case let .post(number, by, text, foreign):
            try post(number: number, by: by, text: text, foreign: foreign)
            return true
        case let .ownerSaid(number, holder, text, addressee, process, workflow, pictures):
            return try ownerSaid(
                number: number, holder: holder, text: text, addressee: addressee, process: process,
                workflow: workflow, pictures: pictures)
        case let .agentStatus(
            number, by, status, slug, expecting, workflow, quote, waits, reason, advice, outcome, files, composition):
            if status == .waiting {
                try agentWait(number: number, by: by, waits: waits, expecting: expecting, quote: quote)
            } else {
                try agentStatus(
                    number: number, by: by, status: status, slug: slug, expecting: expecting,
                    workflow: workflow, quote: quote, reason: reason, advice: advice, outcome: outcome, files: files,
                    composition: composition)
            }
            return true
        case let .setWaits(number, waits):
            try setWaits(number: number, waits: waits)
            return true
        case let .lookedAt(number):
            return try lookedAt(number: number)
        case let .stageClock(busy, processes, workflow):
            return try stageClock(busy: busy, processes: processes, workflow: workflow)
        case let .stageLimit(number, stage, since, action, workflow):
            try answerStop(number: number, stage: stage, since: since, action: action, workflow: workflow)
            return true
        case let .startReview(number, by, start, workflow, language, expecting):
            return try startReview(
                number: number, by: by, start, workflow: workflow, language: language, expecting: expecting)
        case let .reviewRun(number, run, change, workflow, language):
            return try changeReview(number: number, run: run, change, workflow: workflow, language: language)
        case let .agentStage(number, by, stage, skip, workflow, expecting, rework, outcome, files, tip):
            return try agentStage(
                number: number, by: by, stage: stage, skip: skip, workflow: workflow, expecting: expecting,
                rework: rework, outcome: outcome, files: files, tip: tip)
        case let .acceptStage(number, stage, since, composition, workflow, skip):
            return try acceptStage(
                number: number, stage: stage, since: since, composition: composition, workflow: workflow, skip: skip)
        case let .closeRelease(number, by, workflow):
            try closeRelease(number: number, by: by, workflow: workflow)
            return true
        case let .takeRelease(number, by, expecting, workflow):
            return try takeRelease(number: number, by: by, expecting: expecting, workflow: workflow)
        case let .setReleaseTitle(number, title, by, workflow):
            return try setReleaseTitle(number: number, title: title, by: by, workflow: workflow)
        case let .returnToStage(number, stage, text, images, files, workflow):
            try returnToStage(
                number: number, stage: stage, text: text, images: images, files: files, workflow: workflow)
            return true
        case let .lineComments(number, packet, returning, starts, workflow, to):
            return try sendLineComments(
                number: number, packet: packet, returning: returning, starts: starts, workflow: workflow, to: to)
        case let .answerLineComments(number, by, answers, expecting):
            return try answerLineComments(number: number, by: by, answers: answers, expecting: expecting)
        case let .closeLineComment(number, comment, closed):
            return try closeLineComment(number: number, comment: comment, closed: closed)
        case let .agentAddTask(
            epic, title, body, slug, type, tags, deferred, by, from, quote, heard, routine, values, workflow):
            // Only the session of a run going on adds a task for its
            // periodic task, and only open, here.
            if let routine {
                let owner = try routineItem(routine)
                guard owner.routine?.run != nil, owner.session?.lowercased() == by.holder.lowercased() else {
                    throw TrackerRefusal.routineNotRunning(routine)
                }
                guard !deferred, from == nil else { throw TrackerRefusal.badRoutine("routine_task_open_here") }
            }
            // LaterOnlyOnOwnersWord: before anything is written (task 167).
            // The first note quotes the words, as a done on them does: the
            // owner sees what the task was added on (codex review of task
            // 167, P2-1).
            var said: String?
            if deferred || from != nil {
                let words = heard + (from == nil ? ownersWords(heardBy: by.holder, process: by.process) : [])
                guard let quoted = Self.quoted(quote, in: words) else { throw TrackerRefusal.ownerWord }
                said = quoted
            }
            let type = try Self.newTaskType(type, in: workflow)
            // Its fields are its type's, held to them before anything is
            // written, as `setFields` holds an edit (task 425).
            var lines: [(String, String?)] = routine.map { [("routine", $0.value)] } ?? []
            if !values.isEmpty {
                let chosen = workflow ?? Self.standardWorkflow
                guard let declared = Self.typeChoice(of: type, in: chosen) else {
                    throw Self.typeUnknown(0, type: type, in: chosen)
                }
                let stored = try Self.checkedFields(values, of: declared.fields, number: nil, by: by)
                for field in declared.fields {
                    if case let value?? = stored[field.key] { lines.append((TrackerTypeField.headerPrefix + field.key, value)) }
                }
            }
            let number = try freshNumber()
            let parent = try parentFolder(epic: epic)
            let place = try placement(in: siblings(epic: epic), after: nil, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: number, title: title, body: body, parent: parent, order: place.order,
                kind: .task,
                firstNote: .added(by: by.name, from: from, said: said),
                slug: slug, tags: tags, type: type, deferred: deferred || from != nil,
                addedBy: from == nil ? nil : by.holder,
                fields: lines)
            return true
        case let .agentAddRoutine(key, title, body, settings, by, quote, heard, script):
            // LaterOnlyOnOwnersWord, as a deferred task's (task 167).
            guard let said = Self.quoted(quote, in: heard + ownersWords(heardBy: by.holder, process: by.process))
            else { throw TrackerRefusal.ownerWord }
            try addRoutine(
                key: key, title: title, body: body, settings: settings,
                firstNote: .added(by: by.name, said: said), script: script)
            return true
        case let .agentPlan(number, by, move, grounds, expecting):
            try agentPlan(number: number, by: by, move: move, grounds: grounds, expecting: expecting)
            return true
        case let .agentOffer(number, by, title, text, project, advice, verdict, finding, asked, expecting):
            try agentOffer(
                number: number, by: by, title: title, text: text, project: project, advice: advice,
                verdict: verdict, finding: finding, asked: asked, expecting: expecting)
            return true
        case let .agentReview(number, by, review, workflow, expecting):
            try agentReview(number: number, by: by, review: review, workflow: workflow, expecting: expecting)
            return true
        case let .decideOffer(number, offer, decision, task, project, workflow):
            try decideOffer(
                number: number, offer: offer, decision: decision, task: task, project: project, workflow: workflow)
            return true
        case let .agentDecideOffer(number, by, offer, task, quote, expecting, workflow):
            try agentDecideOffer(
                number: number, by: by, offer: offer, task: task, quote: quote, expecting: expecting,
                workflow: workflow)
            return true
        case let .agentAsk(number, by, question, optional, expecting):
            try agentAsk(number: number, by: by, question: question, optional: optional, expecting: expecting)
            return true
        case let .answerQuestion(number, offer, answer, workflow):
            try answerQuestion(number: number, offer: offer, answer: answer, workflow: workflow)
            return true
        case let .agentEndQuestion(number, by, offer, end, expecting, workflow):
            try agentEndQuestion(
                number: number, by: by, offer: offer, end: end, expecting: expecting, workflow: workflow)
            return true
        case let .offeredTask(title, body, note, workflow):
            let type = try Self.newTaskType(nil, in: workflow)
            let number = try freshNumber()
            let place = try placement(in: siblings(epic: nil), after: nil, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: number, title: title, body: body, parent: "", order: place.order, kind: .task,
                firstNote: note, type: type, deferred: true)
            return true
        case let .helperNote(number, note):
            let item = try item(number)
            let (file, source, _) = try readHeader(of: item)
            try commit(
                TrackerFormat.appending(entry(note: note), to: source), file: file,
                folder: item.folder)
            return true
        case let .agentAddEpic(title, body, slug, by):
            let number = try freshNumber()
            let place = try placement(in: siblings(epic: nil), after: nil, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: number, title: title, body: body, parent: "", order: place.order,
                kind: .epic, firstNote: .added(by: by.name), slug: slug)
            return true
        case let .agentPlace(number, epic, after, by):
            return try agentPlace(number: number, epic: epic, after: after, by: by)
        case let .agentEditRequest(number, by, text, reason, expecting):
            return try agentEditRequest(number: number, by: by, text: text, reason: reason, expecting: expecting)
        case let .agentTitle(number, by, wish, expecting):
            return try agentSetTitle(number: number, by: by, wish: wish, expecting: expecting)
        case let .putFile(number, by, name, source, fromAnotherProject):
            try putFile(number: number, by: by, name: name, source: source, fromAnotherProject: fromAnotherProject)
            return true
        // Written on the actor, and the index read again by `apply` before
        // the commit: the desk's own write is never "Changed outside
        // saqlume" (coupling after the archive, ruling 16).
        case let .copyWorkflow(text, _, icon, was):
            try writing(into: "") {
                if let was {
                    try writeWorkflowFile(Self.workflowFile, was: was, text: text)
                } else {
                    try TrackerWorkflowFiles.create(text, at: absolute(Self.workflowFile))
                }
                guard let icon else { return }
                do {
                    try writeTypeFiles([icon], [])
                } catch {
                    // Its place taken meanwhile, or none for it: the copy
                    // draws the default sign, as it did with no icon.
                    Self.log.error(
                        "The copy's icon was not written: \(String(describing: error), privacy: .public)")
                }
            }
            return true
        case let .replaceWorkflow(text, was):
            try writing(into: "") {
                if let was {
                    try writeWorkflowFile(Self.workflowFile, was: was, text: text)
                } else {
                    try TrackerWorkflowFiles.replace(text, at: absolute(Self.workflowFile))
                }
            }
            return true
        case .forgetWorkflow:
            return try writing(into: "") { try TrackerWorkflowFiles.remove(at: absolute(Self.workflowFile)) }
        case let .keepSetup(was, text):
            try writing(into: "") { try writeWorkflowFile(Self.workflowFile, was: was, text: text) }
            return true
        case let .shortName(_, was, text):
            try writing(into: "") { try writeWorkflowFile(Self.workflowFile, was: was, text: text) }
            return true
        case let .noteStage(_, _, _, was, text, file):
            try writing(into: "") { try writeWorkflowFile(file, was: was, text: text) }
            return true
        case let .typeFiles(_, _, writes, removals):
            try writing(into: "") { _ = try writeTypeFiles(writes, removals) }
            return true
        case let .dropType(key, to, list, erasing, workflow):
            try dropType(key, to: to, list: list, erasing: erasing, workflow: workflow)
            return true
        case let .offerType(_, list), let .defaultType(_, list):
            try writing(into: "") { _ = try writeTypeFiles([list], []) }
            return true
        case let .newRelease(title, workflow, by):
            try newRelease(title: title, workflow: workflow, by: by)
            return true
        case let .moveToRelease(number, release, workflow, by, from, add):
            return try moveToRelease(
                number: number, to: release, from: from, add: add, workflow: workflow, by: by?.name)
        case let .setFoundIn(number, release, workflow):
            return try setFoundIn(number: number, release: release, workflow: workflow)
        case let .retitleRelease(number, title, workflow):
            return try setReleaseTitle(number: number, title: title, by: nil, workflow: workflow)
        }
    }

    /// The project's own workflow, relative to `.saqlume/tracker/`.
    static let workflowFile = "workflow.md"

    /// [text] over [file], relative to `.saqlume/tracker/`, while it is still [was]
    /// byte for byte, nil: there is none; a nil [text] deletes it. Else
    /// `workflowChanged`; a link in its place is refused.
    private func writeWorkflowFile(_ file: String, was: Data?, text: String?) throws {
        let path = absolute(file)
        try TrackerWorkflowFiles.refuseALink(at: path)
        guard FileManager.default.contents(atPath: path) == was else {
            throw TrackerRefusal.workflowChanged
        }
        hooks.beforeWorkflowNote?(self, path)
        // A file saved between the look and the write is not written over
        // (task 162): `create` takes no place that is taken, and `replace`
        // puts back one that is not `was`.
        switch (was, text) {
        case let (was?, text?):
            try TrackerWorkflowFiles.replace(
                text, at: path, expecting: was,
                swap: hooks.workflowSwap ?? TrackerWorkflowFiles.swapPlaces)
        case let (nil, text?):
            do {
                try TrackerWorkflowFiles.create(text, at: path)
            } catch TrackerRefusal.workflowExists {
                throw TrackerRefusal.workflowChanged
            }
        case let (was?, nil):
            guard TrackerWorkflowFiles.holds(path, was) else { throw TrackerRefusal.workflowChanged }
            try TrackerWorkflowFiles.remove(at: path)
        case (nil, nil):
            break
        }
    }

    /// The files of `.typeFiles`: every place looked at before any is
    /// written, so a file changed since the change was made of it leaves
    /// all as they are; then each written or deleted, the writes in their
    /// order, and on a refusal on the way the ones done put back as they
    /// were. A write over a file goes as a note's does: what an editor saved
    /// meanwhile is put back and refuses it (`replace(expecting:)`).
    /// Answers what it did, for `putBack`.
    private func writeTypeFiles(_ writes: [TrackerFileWrite], _ removals: [TrackerFileRemoval]) throws -> [FileDone] {
        // The folder of types a link would lead the writes out of `.saqlume/tracker/`.
        try TrackerWorkflowFiles.refuseALink(at: absolute(TrackerScan.typesFolder))
        for write in writes {
            let path = absolute(write.file)
            try TrackerWorkflowFiles.refuseALink(at: path)
            if let was = write.was {
                guard TrackerWorkflowFiles.holds(path, was) else { throw TrackerRefusal.workflowChanged }
            } else if exists(path) {
                throw TrackerRefusal.workflowChanged
            }
        }
        for removal in removals {
            let path = absolute(removal.file)
            try TrackerWorkflowFiles.refuseALink(at: path)
            guard TrackerWorkflowFiles.holds(path, removal.was) else { throw TrackerRefusal.workflowChanged }
        }
        if let first = writes.first { hooks.beforeWorkflowNote?(self, absolute(first.file)) }
        var done: [FileDone] = []
        do {
            for write in writes {
                let path = absolute(write.file)
                if let was = write.was {
                    try TrackerWorkflowFiles.replace(
                        write.bytes, at: path, expecting: was,
                        swap: hooks.workflowSwap ?? TrackerWorkflowFiles.swapPlaces)
                } else {
                    do {
                        try TrackerWorkflowFiles.create(write.bytes, at: path)
                    } catch TrackerRefusal.workflowExists {
                        throw TrackerRefusal.workflowChanged
                    }
                }
                done.append(FileDone(path: path, was: write.was, now: write.bytes))
            }
            for removal in removals {
                let path = absolute(removal.file)
                guard TrackerWorkflowFiles.holds(path, removal.was) else { throw TrackerRefusal.workflowChanged }
                try TrackerWorkflowFiles.remove(at: path)
                done.append(FileDone(path: path, was: removal.was, now: nil))
            }
        } catch {
            putBack(done)
            throw error
        }
        return done
    }

    /// A file a change wrote or deleted: its bytes before and after, nil
    /// where there is none.
    struct FileDone {
        let path: String
        let was: Data?
        let now: Data?
    }

    /// The files of [done] as they were, the last one first; one that is
    /// not as the change left it was written by someone since, and stays.
    /// True when every one is back.
    @discardableResult
    private func putBack(_ done: [FileDone]) -> Bool {
        var whole = true
        for file in done.reversed() {
            do {
                switch (file.was, file.now) {
                case let (was?, now?): try TrackerWorkflowFiles.replace(was, at: file.path, expecting: now)
                case let (was?, nil): try TrackerWorkflowFiles.create(was, at: file.path)
                case let (nil, now?):
                    guard TrackerWorkflowFiles.holds(file.path, now) else { throw TrackerRefusal.workflowChanged }
                    try TrackerWorkflowFiles.remove(at: file.path)
                case (nil, nil): break
                }
            } catch {
                whole = false
                Self.log.error("A type's file was not put back: \(String(describing: error), privacy: .public)")
            }
        }
        return whole
    }

    /// `dropType`: the open tasks of [key] first, then the list, then what
    /// is erased, so that a stop on the way leaves every task with a type
    /// the project offers.
    private func dropType(
        _ key: TrackerTypeKey, to: TrackerTypeKey?, list: TrackerFileWrite, erasing: [TrackerFileRemoval],
        workflow: TrackerWorkflowChoice
    ) throws {
        if let to {
            guard to != key else {
                throw TrackerRefusal.badType(nil, key: to, offered: Self.offeredTypes(workflow).filter { $0 != key })
            }
            try Self.requireOffered(to, number: nil, in: workflow)
        }
        let use = Self.typeUse(of: key, in: workflow, index: current)
        if to == nil, !use.live.isEmpty { throw TrackerRefusal.typeInUse(key, tasks: use.live.count) }
        var writes: [TrackerFileWrite] = []
        for item in use.live {
            guard let to else { break }
            let file = fileOf(item)
            guard let bytes = FileManager.default.contents(atPath: absolute(file)) else {
                throw TrackerRefusal.writeFailed("could not read \(file)")
            }
            let text = String(decoding: bytes, as: UTF8.self)
            var doc = TrackerFormat.parse(text)
            guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(item.number) }
            doc.set("type", to.rawValue)
            let after = Self.answeringByWord(TrackerFormat.replacingHeader(in: text, with: doc))
            writes.append(TrackerFileWrite(file: file, was: bytes, bytes: Data(after.utf8)))
        }
        retyped = writes.count
        fileUndo = try writing(into: "") { try writeTypeFiles(writes + [list], use.unused ? erasing : []) }
    }

    /// The tasks of the type [key] in [workflow] as the disk has them now.
    func readTypeUse(of key: TrackerTypeKey, in workflow: TrackerWorkflowChoice) -> TrackerTypeUse {
        rescan()
        return Self.typeUse(of: key, in: workflow, index: current)
    }

    /// A task with no type is one of the type it goes by now
    /// (`typeChoice(of:in:)`). A closed one is a row of the archive or a
    /// folder that has not gone into it yet.
    static func typeUse(
        of key: TrackerTypeKey, in workflow: TrackerWorkflowChoice, index: TrackerIndex
    ) -> TrackerTypeUse {
        var live: [TrackerItem] = []
        var closed: Set<Int> = []
        var known = true
        for item in index.items where item.kind == .task {
            if item.headerBroken {
                // Of no type anyone can read: it may be this one.
                known = false
            } else if item.isClosedTaskOrRoutine {
                if item.type == key { closed.insert(item.number) }
            } else if typeChoice(of: item.type, in: workflow)?.key == key {
                live.append(item)
            }
        }
        if let archive = index.archive {
            for row in archive.rows where row.kind == .task {
                if row.type == key { closed.insert(row.number) }
                // A row of before task 82 the fill has not reached.
                if row.type == nil, row.cycle == nil { known = false }
            }
        } else {
            known = false
        }
        return TrackerTypeUse(live: live, closed: closed.count, known: known)
    }

    /// The folder with an empty `notes.md`, `.last-number` at zero and an
    /// empty archive index, committed into the history of `.saqlume`, which
    /// begins here unless a routine or a queue began it. A tracker that was
    /// there before leaves the history first: the new one counts from one.
    /// Without git no folder is made; a failure after it takes away what
    /// was made.
    private func create() throws {
        if exists(root) { throw TrackerRefusal.alreadyExists }
        guard TrackerHistory.git() != nil else { throw TrackerRefusal.noGit }
        let home = try makeHome()
        do {
            numberSeen = nil
            let began = TrackerHistory.hasCommits(history)
            if began { try historyCommit(Self.leftUncommitted) }
            guard mkdir(root, 0o755) == 0 else {
                throw TrackerRefusal.writeFailed("could not create the .saqlume/tracker folder")
            }
            try commit("", file: "notes.md", folder: "")
            try commit("0\n", file: TrackerScan.lastNumberFile, folder: "")
            try commit("", file: TrackerArchive.fileName, folder: "")
            if began { try historyCommit("Start the tracker") } else { try startTrackerHistory() }
        } catch {
            takeAway(root)
            takeBack(home)
            throw error
        }
    }

    /// Leaves `.saqlume`, which is there already, out of the project's git.
    /// A failure is logged and tried again before the next commit: the
    /// tracker does not stop for it.
    func keepOutOfProjectGit() {
        exclusionAsked = true
        do {
            excluded = try ProjectExclude.ensure(project)
        } catch {
            Self.log.error(
                "The .saqlume folder could not be left out of the project's git: \(String(describing: error), privacy: .public)")
        }
    }

    /// A `.git` appeared in the project, or its `.gitignore` is another
    /// (`TrackerWatch`): it may take the folder back, or let it go.
    func projectGitChanged() {
        guard !stopped, historyGoesOn else { return }
        let was = current.isSeenByGit
        keepOutOfProjectGit()
        if current.isSeenByGit != was { announce() }
    }

    /// What `makeHome` made of `.saqlume`.
    struct MadeHome {
        let folder: Bool
        let git: Bool
        /// Whether there was no `routines/` in it.
        let routines: Bool
    }

    /// `.saqlume` for the first thing written into it: made when the project
    /// has none. One the owner made is taken as it is; a link or a file by
    /// that name is refused.
    func makeHome() throws -> MadeHome {
        // First: the project's own `git add -A` never finds the folder.
        excluded = try ProjectExclude.ensure(project)
        let folder = mkdir(history.path, 0o755) == 0
        guard folder || SaqlumeFolder.isFolder(history.path) else {
            throw TrackerRefusal.writeFailed("could not create the .saqlume folder")
        }
        return MadeHome(
            folder: folder, git: folder || !exists(history.path + "/.git"),
            routines: !exists(absolute(RoutineScan.folderName)))
    }

    /// Takes back what a failed first writing made of `.saqlume`, and
    /// nothing of what was there.
    func takeBack(_ made: MadeHome) {
        if made.folder {
            takeAway(history.path)
        } else if made.git {
            takeAway(history.path + "/.git")
        }
    }

    /// Takes back what the refused change made of `.saqlume` for a routine or
    /// the queues (`madeHome`), the routine's folder with it; whether it had
    /// made any.
    @discardableResult
    func takeBackHome() -> Bool {
        guard let made = madeHome, made.folder || made.git else { return false }
        madeHome = nil
        homePrepared = false
        for (folder, _) in madeFolders { takeAway(absolute(folder)) }
        madeFolders = []
        madeTexts = [:]
        if made.routines { rmdir(absolute(RoutineScan.folderName)) }
        takeBack(made)
        return true
    }

    private func takeAway(_ path: String) {
        guard exists(path) else { return }
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            Self.log.error(
                "\(path, privacy: .public), of a start that failed, was not taken away: \(String(describing: error), privacy: .public)"
            )
        }
    }

    private func edit(number: Int, title: String?, body: String?) throws -> Bool {
        let item = try item(number)
        let (file, text, doc) = try readHeader(of: item)
        var out = text
        var lapsed: [TrackerNote] = []
        if let title {
            var changed = doc
            changed.set("title", title)
            // A title a session proposed for the old one is none for this
            // (task 669).
            if title != doc.value("title") { lapsed = Self.lapseTitles(&changed, .retitled) }
            out = TrackerFormat.replacingHeader(in: out, with: changed)
        }
        if let body, let replaced = TrackerFormat.replacingBody(in: out, with: body) {
            out = replaced
        }
        for note in lapsed { out = TrackerFormat.appending(entry(note: note), to: out) }
        guard out != text else { return false }
        try commit(out, file: file, folder: item.folder)
        return true
    }

    /// A task done or dropped, or an epic done, is closed and goes into the
    /// archive in the same change (`archiveClosed`). A task closed off the
    /// last stage of its cycle says where it stopped (`closed at stage`);
    /// its holder before the close hears the cycle's text of the event, or,
    /// with none, the feed keeps it: all but the text of a drop of a task
    /// nobody held (task 118).
    ///
    /// [closer] is the lead closing its epic on the owner's verdict on its
    /// summary (`epicVerdict`, task 233): the close is the owner's as their
    /// own would be, its tasks on review closing with it, and the note and
    /// the event's head name the lead, which hears the text of the close in
    /// its answer; [closer]'s `said`, the owner's entry that accepted, or
    /// nil for their Accept.
    ///
    /// [plan] is the session that defers the task, puts it back into the
    /// plan or lifts its wait, and why (`agentPlan`).
    func setStatus(
        number: Int, status: TrackerStatus, seen: [Int]?, workflow: TrackerWorkflowChoice?,
        plan: (by: TrackerAgent, why: TrackerPlanWhy)? = nil, closer: (by: TrackerAgent, said: String?)? = nil
    ) throws {
        let item = try item(number)
        // A release is no task: its own tools change it.
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let closing = status == .done || (!item.isEpic && status == .dropped)
        // The menu's Close of the offers model: done or dropped, and an
        // epic with its tasks on review (`closeTasks`), only once every
        // offer is decided (task 167).
        if closing { try requireNoOpenOffers(item) }
        if closing { try requireWritableArchive() }
        if item.isEpic, status == .done {
            let open = unfinishedTasks(of: number)
            if open > 0 { throw TrackerRefusal.epicNotFinished(number, open) }
            // The tasks on review close with the epic: the window asked the
            // owner about the ones it saw.
            if let seen {
                let waiting = current.items.filter {
                    $0.epic == number && !$0.isEpic && !$0.isRelease && $0.status == .review
                }.map(\.number)
                guard Set(seen) == Set(waiting) else { throw TrackerRefusal.stageStale(number) }
            }
        }
        let (file, text, doc) = try readHeader(of: item)
        // A deferred task goes back into the plan or closes, nothing else
        // (DeferredLeavesByOwner of the stages model, task 76).
        if !item.isEpic, doc.status == .deferred,
            ![TrackerStatus.open, .done, .dropped, .deferred].contains(status)
        {
            throw TrackerRefusal.deferredStatus(number)
        }
        // A wait is set with the tasks it waits on (setWaits), and it ends in
        // a lift, a deferral or a close (WaitingLeavesAsDesigned of the
        // waits model, task 135).
        if !item.isEpic, status == .waiting {
            throw TrackerRefusal.badWait(number, "no task to wait on was named")
        }
        if !item.isEpic, doc.status == .waiting,
            ![TrackerStatus.open, .done, .dropped, .deferred].contains(status)
        {
            throw TrackerRefusal.waitingStatus(number)
        }
        let cycle = cycle(of: item, in: workflow)
        let stages = TrackerStageRules.state(of: doc)
        var changed = doc
        // Closing what is already closed keeps its date: the owner's verdict
        // and the sweep of old links both count from the first closing.
        let alreadyClosed =
            item.isEpic || doc.status == .done || doc.status == .dropped ? doc.closed : nil
        let stamp = alreadyClosed ?? Self.stamp(clock(), zone: writingZone)
        var notes: [TrackerNote] = []
        if !item.isEpic {
            // The owner's own change is the owner's look at the task, and a
            // wait goes with the status it gave.
            changed.header.removeAll { $0.key == "woke" }
            if doc.status == .waiting {
                changed.setWaits([])
                if status == .open { notes.append(plan.map { .waitLiftedBy($0.by.name, $0.why) } ?? .waitLifted) }
            }
        }
        // The owner closes it without an answer: the questions were the
        // work's, and it is over (task 267).
        if closing { notes += Self.lapse(&changed, .closed) }
        var events: [TrackerStageEvent] = []
        var told: (event: TrackerEvent, head: String)?
        // The tasks this change makes done, for the next release; the open
        // release a dropped task leaves.
        var gathering: [Int] = []
        var left: [Int] = []
        if item.isEpic {
            switch status {
            case .done:
                changed.set("closed", stamp)
                if doc.closed == nil, let closer {
                    notes.append(.done(by: closer.by.name, said: closer.said))
                    told = (.done, "Saqlume: \(Self.label(item, doc)) is closed.")
                } else if doc.closed == nil {
                    notes.append(.closedByOwner)
                    told = (.done, "Saqlume: the owner closed \(Self.label(item, doc)).")
                }
                events = try closeTasks(
                    of: number, stamp: stamp, workflow: workflow, byLead: closer != nil, closed: &gathering)
            case .open: changed.set("closed", nil)
            default: throw TrackerRefusal.badStatus(number)
            }
        } else {
            changed.set("status", status.rawValue)
            changed.set("closed", closing ? stamp : nil)
            if plan != nil {
                // A review the owner stopped stays stopped once the task is
                // back: a session lifts no stop of theirs.
                changed.leaveReviewRun()
            } else if closing || status == .deferred || status == .returned {
                changed.dropReviewRun()
            }
            if status == .done, doc.status != .done { gathering = [number] }
            // Dropped does not go into a release: it leaves an open one,
            // releases on or off (the model's Drop).
            if status == .dropped, doc.status != .dropped {
                left = doc.releases.filter { openRelease($0) != nil }
                if !left.isEmpty { changed.setReleases(doc.releases.filter { openRelease($0) == nil }) }
            }
            if closing, doc.status != status {
                notes.append(status == .done ? .closedByOwner : .droppedByOwner)
                if status == .done, let key = stages.stage, key != cycle?.last.id {
                    notes.append(.closedAtStage(key))
                }
            }
            // The owner's review is a new wait, as a session's handing over:
            // an acceptance pressed in an earlier wait no longer counts.
            if status == .review, doc.status != .review {
                changed.set("wait", String(doc.wait + 1))
                changed.dropAcceptance()
            }
            // An acceptance does not outlive a return, an opening, a
            // deferral or a reopening of a done task the archive left in
            // place.
            if status == .open || status == .returned || status == .deferred {
                changed.dropAcceptance()
                changed.header.removeAll { $0.key == "at_gate" }
            }
            let putOff = status == .deferred && doc.status != .deferred
            let putBack = status == .open && doc.status == .deferred
            if putOff { notes.append(plan.map { .deferredBy($0.by.name, $0.why) } ?? .deferred) }
            if putBack { notes.append(plan.map { .plannedBy($0.by.name, $0.why) } ?? .planned) }
            if putOff || putBack {
                // The moment the owner's words on the next move are read
                // against, which no deleted note moves (tasks 187 and 665).
                changed.set("plan_moved_at", TrackerFormat.preciseStamp(clock(), zone: writingZone))
                changed.header.removeAll { $0.key == "deferred_at" }
            }
            if doc.status != status {
                switch status {
                case .done: told = (.done, "Saqlume: the owner closed \(Self.label(item, doc)).")
                case .dropped: told = (.dropped, "Saqlume: the owner dropped \(Self.label(item, doc)).")
                case .returned:
                    told = (.returned, "Saqlume: the owner returned \(Self.label(item, doc)).")
                default: break
                }
            }
        }
        // Open lets the task go, so another session may take it: the way the
        // `taken` refusal names. Deferred lets it go too, and no session
        // takes it (DeferredHeldByNobody). A closed item has no holder in
        // the archive; the one to tell hears of it from the change. Returned
        // and review keep the holder, whom a verdict after review is for.
        // The holder at the close stays as `held_by`, one let go of joins
        // `held_before`, and an item opened again keeps who held it at its
        // close among them (task 182).
        if closing {
            changed.closeHold(heldBy: doc.session, order: nextCloseOrder())
        } else {
            changed.reopenHold()
            if !item.isEpic && (status == .open || status == .deferred) { changed.letGoOfHolder() }
        }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        // Moved by a session, the epic's live lead hears of it, unless it is
        // the session that did it (tasks 187 and 665).
        if let plan, let lead = live(epicDoc(of: item)?.held), !isHeld(lead, by: plan.by) {
            let why = switch plan.why {
            case .reason(let reason): ": \(reason)"
            case .word: " on the owner's word"
            }
            let moved = status == .deferred
                ? "deferred \(Self.label(item, doc))\(why)"
                : doc.status == .waiting
                    ? "lifted the wait of \(Self.label(item, doc))\(why)"
                    : "put \(Self.label(item, doc)) back in the plan\(why)"
            let end = moved.last.map { ".!?…".contains($0) } == true ? " " : ". "
            events.append(
                event(
                    number, session: lead,
                    text: "Saqlume: \(plan.by.title) \(moved)\(end)"
                        + (status == .deferred
                            ? "Nobody works on it until it is back in the plan."
                            : "It is open, nobody holds it: take it with take_task to go on."),
                    out: &out))
        }
        // Only an item that lives by the stages hears the texts of its cycle,
        // a close's only with a holder before it (`eventText`).
        if let told, TrackerStageRules.signed(stages) {
            let text = Self.eventText(told.event, of: cycle, holder: doc.session)
            // The lead closing its epic hears it in its answer, alive by its
            // call.
            events.append(
                cycleEvent(
                    number, session: closer?.by.held ?? doc.held, calling: closer != nil, head: told.head,
                    text: text, closing: told.event == .returned ? [] : closingWith(item), out: &out))
        }
        try commit(out, file: file, folder: item.folder)
        // Gathered before the archive takes the items away.
        lastEvents = events
        for release in left { try withdrawAcceptance(release: release, moved: number, cause: .dropped) }
        // Into the next release before the archive's snapshot, which holds
        // the release with them.
        if !gathering.isEmpty, releasesOn(workflow) { try assignToNext(gathering) }
        guard closing else { return }
        current = scanned()
        lastArchived = try archiveClosed(closedSet(of: number), workflow: workflow ?? Self.standardWorkflow)
    }

    // MARK: - A task waiting on others (task 135)

    /// The tasks [waits] for task [number] to wait on, each once in the
    /// order given, as the desk takes them: none empty, not the task itself,
    /// tasks of this tracker not closed, none that waits on the task already,
    /// directly or through others (WaitList of `tool/tracker_model/
    /// TrackerWaits.tla`, NoWaitCycle).
    private func waitList(_ number: Int, _ waits: [Int]) throws -> [Int] {
        var seen: Set<Int> = []
        let list = waits.filter { seen.insert($0).inserted }
        guard !list.isEmpty else { throw TrackerRefusal.badWait(number, "no task to wait on was named") }
        if list.contains(number) { throw TrackerRefusal.badWait(number, "a task does not wait on itself") }
        for other in list {
            guard let item = current.item(other), !item.duplicate else {
                if current.archive?.row(other) != nil {
                    throw TrackerRefusal.badWait(number, "#\(other) is closed")
                }
                throw TrackerRefusal.badWait(number, "the tracker has no task #\(other)")
            }
            if item.isEpic || item.isRelease || item.isRoutine {
                throw TrackerRefusal.badWait(number, "#\(other) is an epic, a release or a routine, not a task")
            }
            if item.status == .done || item.status == .dropped || item.closed != nil {
                throw TrackerRefusal.badWait(number, "#\(other) is closed")
            }
            if waitsAhead(of: other).contains(number) { throw TrackerRefusal.waitCycle(number, other) }
        }
        return list
    }

    /// The tasks [number] waits on, and those they wait on in turn, by the
    /// header's `waits` of the waiting tasks the scan read.
    private func waitsAhead(of number: Int) -> Set<Int> {
        var ahead: Set<Int> = []
        var front = [number]
        while let next = front.popLast() {
            guard let item = current.item(next), item.status == .waiting else { continue }
            for other in item.waits where ahead.insert(other).inserted { front.append(other) }
        }
        return ahead
    }

    /// The header of a task set to wait on [list]: nobody holds it, a wait
    /// for the owner and an acceptance go, the stage stays.
    private func waiting(_ doc: TrackerDocument, on list: [Int]) -> TrackerDocument {
        var changed = doc
        changed.set("status", TrackerStatus.waiting.rawValue)
        changed.setWaits(list)
        // The moment the owner's words that lift it are read against, which
        // no deleted note moves (task 668).
        let now = clock()
        changed.set("waits_at", TrackerFormat.preciseStamp(now, zone: writingZone))
        // The note of it comes next in the feed.
        changed.setWaited(place: doc.entries.count, at: TrackerFormat.entryTime(now, zone: writingZone))
        // Let go of: the holder joins `held_before` (task 182).
        changed.letGoOfHolder()
        changed.header.removeAll { ["at_gate", "woke"].contains($0.key) }
        changed.dropAcceptance()
        changed.leaveReviewRun()
        return changed
    }

    /// `set_task waiting`: the holder of a task at work sets it to wait on
    /// [waits]; on review, on the owner's words since the handing over,
    /// which [quote] names; the epic's lead on an open task of the epic
    /// nobody holds (AgentMayWait of the waits model).
    private func agentWait(
        number: Int, by caller: TrackerAgent, waits: [Int], expecting: TrackerHeld?, quote: String?
    ) throws {
        let by = caller
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.badStatus(number) }
        let (file, text, doc) = try readHeader(of: item)
        switch doc.status {
        case .done?, .dropped?: throw TrackerRefusal.closed(number)
        case .deferred?: throw TrackerRefusal.deferred(number)
        case .waiting?: throw TrackerRefusal.waiting(number, doc.waits)
        default: break
        }
        if let held = doc.held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        let holds = isHeld(doc.held, by: by)
        let leads = isHeld(epicDoc(of: item)?.held, by: by)
        var said: String?
        switch doc.status {
        case .working? where holds:
            break
        case .review? where holds:
            let words = try ownersWords(by, task: item, doc: doc, waitsOn: Set(waits))
            guard !words.isEmpty else {
                throw TrackerRefusal.badWait(
                    number, "it waits for the owner on review, and they have said nothing since it was "
                        + "handed over; a task on review waits on others only on their words")
            }
            guard let quoted = Self.quoted(quote, in: words) else {
                throw TrackerRefusal.badWait(
                    number, "on review it waits on others on the owner's words: quote them as they "
                        + "wrote them since it was handed over")
            }
            said = quoted
        case .open?, nil:
            // `where` on a case of two patterns binds the last alone.
            guard leads, doc.session == nil else { throw TrackerRefusal.notHeld(number) }
        default:
            throw TrackerRefusal.notHeld(number)
        }
        let list = try waitList(number, waits)
        let out = TrackerFormat.appending(
            entry(note: .waits(on: list, by: by.name, said: said)),
            to: TrackerFormat.replacingHeader(in: text, with: waiting(doc, on: list)))
        try commit(out, file: file, folder: item.folder)
    }

    /// The owner's "Waits on…": any task not closed, whoever holds it.
    private func setWaits(number: Int, waits: [Int]) throws {
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.badStatus(number) }
        let (file, text, doc) = try readHeader(of: item)
        if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
        let list = try waitList(number, waits)
        let out = TrackerFormat.appending(
            entry(note: .waits(on: list, by: nil)),
            to: TrackerFormat.replacingHeader(in: text, with: waiting(doc, on: list)))
        try commit(out, file: file, folder: item.folder)
    }

    /// The owner looked at the task: its `woke` goes. False when it had none.
    private func lookedAt(number: Int) throws -> Bool {
        let item = try item(number)
        let (file, text, doc) = try readHeader(of: item)
        guard doc.woke != nil else { return false }
        var changed = doc
        changed.header.removeAll { $0.key == "woke" }
        try commit(TrackerFormat.replacingHeader(in: text, with: changed), file: file, folder: item.folder)
        return true
    }

    /// How task [number] stands closed, as the scan reads it now: done or
    /// dropped, live or in the archive; nil while it is not closed, and for
    /// a number the tracker no longer knows (the owner lifts that wait).
    private func closedAs(_ number: Int) -> TrackerWaitedEnd? {
        if let item = current.item(number) {
            guard !item.isEpic, !item.isRelease, !item.duplicate else { return nil }
            return item.status == .done ? .done : item.status == .dropped ? .dropped : nil
        }
        guard let archive = current.archive else { return nil }
        switch archive.row(number)?.status {
        case .done?: return .done
        case .dropped?: return .dropped
        // Removed with its folder, and in no index row: nothing is left to
        // wait for (the codex review of task 135, finding M4).
        case nil: return .removed
        default: return nil
        }
    }

    /// Whether a task waits on one that closed without its waiters left:
    /// closed outside, or by a change cut short before `wakeWaiters`.
    private var waitersOwed: Bool {
        current.items.contains { task in
            task.status == .waiting && !task.isEpic && !task.isRelease
                && task.waits.contains { closedAs($0) != nil }
        }
    }

    /// The waits a preparation finds ended (`waitersOwed`): with no change
    /// to answer, nobody is told, and a task whose wait is over gets `woke`
    /// for the owner's panel (the codex review of task 135, finding 2).
    /// Committed by the preparation's `unsaved`.
    func wakeOwedWaiters() throws {
        guard waitersOwed, try wakeWaiters(tellingTheLead: false) else { return }
        unsaved = unsaved ?? "Let the tasks waiting on closed ones go"
    }

    /// The tasks waiting on a task the change closed leave it (wakeWaiters
    /// of the waits model, CloseAs), in the same change and its commit: a
    /// task whose `waits` empties is open again on its stage. The epic's
    /// live lead hears of it, when the task is an epic's; with none, the
    /// header gets `woke` for the owner's panel (WakeIsHeard). Every way a
    /// task closes comes through here, the owner's, a session's, the epic's
    /// and Accept's. True when it wrote. A preparation's tells no lead
    /// ([tellingTheLead] false): there is no change to carry the event.
    private func wakeWaiters(tellingTheLead: Bool = true) throws -> Bool {
        current = scanned()
        var wrote = false
        for task in current.items where task.status == .waiting && !task.isEpic && !task.isRelease {
            let closed = task.waits.compactMap { other in closedAs(other).map { (other, $0) } }
            guard !closed.isEmpty, let (file, text, doc) = try? readHeader(of: task),
                  doc.status == .waiting
            else { continue }
            let left = doc.waits.filter { other in !closed.contains { $0.0 == other } }
            var changed = doc
            changed.setWaits(left)
            var notes = closed.map { TrackerNote.waitedClosed($0.0, how: $0.1) }
            let lead = left.isEmpty && tellingTheLead ? live(epicDoc(of: task)?.held) : nil
            if left.isEmpty {
                changed.set("status", TrackerStatus.open.rawValue)
                notes.append(.waitOver(stage: doc.stage))
                if lead == nil { changed.set("woke", Self.stamp(clock(), zone: writingZone)) }
            }
            var out = TrackerFormat.replacingHeader(in: text, with: changed)
            for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
            if let lead {
                let what = TrackerRefusal.numbers(closed.map(\.0))
                let at = doc.stage.map { " at stage \($0)" } ?? ""
                lastEvents.append(
                    event(
                        task.number, session: lead,
                        text: "Saqlume: \(Self.label(task, doc)) no longer waits: \(what) closed. "
                            + "It is open\(at), nobody holds it: take it with take_task to go on.",
                        out: &out))
            }
            try commit(out, file: file, folder: task.folder)
            wrote = true
        }
        if wrote { current = scanned() }
        return wrote
    }

    // MARK: - Offers to the owner (task 167)

    /// `offer_task`: the session holding task [number] at work or on review,
    /// or leading epic [number], offers the owner a task beyond it (Offer of
    /// `tool/tracker_model/TrackerOffers.tla`, OfferByTheHolder). It comes
    /// in open (OfferComesOpen), numbered after the item's offers so far,
    /// those of the header and those of the feed's notes. The recommendation
    /// (task 185) and the judge's verdict (task 266) go into the note alone:
    /// the header holds what the owner decided, and the model knows neither.
    private func agentOffer(
        number: Int, by caller: TrackerAgent, title: String, text: String, project: String?,
        advice: TrackerOfferAdvice?, verdict: String?, finding: Int?, asked: Bool, expecting: TrackerHeld?
    ) throws {
        let by = caller
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, source, doc) = try readHeader(of: item)
        try requireOffering(item, doc, by: by, expecting: expecting)
        let next = Self.nextOffer(in: doc)
        var changed = doc
        var states = doc.offers
        states[next] = .open
        changed.setOffers(states)
        let note = TrackerNote.offer(
            TrackerOffer(
                number: next, title: title, text: text, by: by.name, project: project, advice: advice,
                verdict: verdict,
                finding: try finding.map { try Self.offered($0, doc, of: number) }
                    ?? (asked ? nil : Self.firstOwed(doc))))
        try commit(
            TrackerFormat.appending(
                entry(note: note), to: TrackerFormat.replacingHeader(in: source, with: changed)),
            file: file, folder: item.folder)
    }

    // MARK: - Results of review (task 269)

    /// `post_review`: the holder of task [number], or its epic's lead as in
    /// `set_stage`, says what it does with findings of a round otherwise than
    /// the judge advised: the result of that round is corrected by it, its
    /// verdicts as they were. Or, with `no_round`, why a round is none: it
    /// undoes the open one, and only where the stage had a result before. The
    /// result itself is the app's alone (`changeReview`, task 390).
    private func agentReview(
        number: Int, by caller: TrackerAgent, review: TrackerReviewPost, workflow: TrackerWorkflowChoice,
        expecting: TrackerHeld?
    ) throws {
        let by = caller
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
        let held = doc.held
        if let held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        let mayHand =
            isHeld(held, by: by) || (isHeld(epicDoc(of: item)?.held, by: by) && (held == nil || held == expecting))
        guard mayHand, doc.status == .working || doc.status == .review else { throw TrackerRefusal.notHeld(number) }
        if Self.cycle(of: .task, type: doc.taskType, in: workflow) == nil {
            throw Self.typeUnknown(number, type: doc.taskType, in: workflow)
        }
        if review.hasVerdicts { throw TrackerRefusal.reviewByApp(number) }
        var changed = doc
        let note: TrackerNote
        if let reason = review.noRound {
            guard review.round == nil, review.fates == nil else {
                throw TrackerRefusal.badReview("no_round", "goes alone, with task only")
            }
            let reason = reason.split { $0.isWhitespace }.joined(separator: " ")
            guard !reason.isEmpty else { throw TrackerRefusal.badReview("no_round", "is empty") }
            guard reason.count <= TrackerReviewPost.longestReason else {
                throw TrackerRefusal.badReview(
                    "no_round", "is longer than \(TrackerReviewPost.longestReason) characters")
            }
            // The stage the task stands on when it asks results, else the one
            // whose round is open behind it.
            var counts = doc.stageCounts
            let asking = Self.cycle(of: .task, type: doc.taskType, in: workflow)?.stages.filter(\.limits.findings) ?? []
            guard let key = (asking.first { $0.id == doc.stage } ?? asking.first { counts[$0.id]?.isOpen == true })?.id
            else { throw TrackerRefusal.noRound(number, last: 0) }
            if let run = doc.liveReviewRun, run.goes { throw TrackerRefusal.reviewGoing(number, run) }
            // One that waits or that the owner stopped is a round something
            // ran in: skipped here, it would begin again with no word of
            // theirs (codex review of task 390, round 1, finding 1).
            if let run = doc.reviewRun, run.stage == key, run.phase == .waiting || run.phase == .stopped {
                throw TrackerRefusal.reviewHeld(number, run, zone: writingZone)
            }
            // Counted before the app wrote results, or written since. The
            // owner's return asks for a review of what was done since: a
            // result from before it is none (task 390, offer 9); the return
            // begins the counts anew too.
            let cycle = Self.cycle(of: .task, type: doc.taskType, in: workflow)
            guard (counts[key]?.reviewed ?? 0) > 0
                || cycle.map({ Self.resultSinceReset(doc, stage: key, cycle: $0) }) ?? false
            else { throw TrackerRefusal.reviewFirst(number, key) }
            let begun = TrackerStageLimits.rounds(counts[key], onIt: doc.stage == key)
            let handed = counts[key]?.reviewed ?? max(begun - 1, 0)
            if begun > handed {
                counts[key, default: .zero].rounds = handed
                counts[key, default: .zero].reviewed = handed
            }
            foldClock(number, into: &counts)
            changed.setStageCounts(counts, order: Self.cycle(of: .task, type: doc.taskType, in: workflow)?.order ?? [])
            changed.dropReviewRun()
            note = .noRound(stage: key, by: by.name, reason: reason)
        } else {
            guard let round = review.round, round > 0 else {
                throw TrackerRefusal.badReview("round", "is a number from 1")
            }
            guard let fates = review.fates, !fates.isEmpty else {
                throw TrackerRefusal.badReview("fates", "is missing: the findings you decide otherwise, or do not call")
            }
            note = .review(try corrected(doc, round: round, fates, of: number, by: by.name))
        }
        try commit(
            TrackerFormat.appending(entry(note: note), to: TrackerFormat.replacingHeader(in: text, with: changed)),
            file: file, folder: item.folder)
    }

    /// Offer [offer] of item [number] as its note says it, while it waits
    /// for the owner's decision: what the helper makes another project's
    /// task of before the decision is written.
    func openOffer(number: Int, offer: Int) throws -> TrackerOffer {
        rescan()
        return try openOffer(of: try item(number), offer)
    }

    /// `offerDecided` once the owner decided it, `stageStale` when the item
    /// has no such offer. An open offer whose note is gone is still the
    /// owner's to decide (OfferHasAWayOut): it reads with a title of its own.
    private func openOffer(of item: TrackerItem, _ offer: Int) throws -> TrackerOffer {
        let doc = try readHeader(of: item).doc
        guard let state = doc.offers[offer], !state.isQuestion else { throw TrackerRefusal.stageStale(item.number) }
        guard state == .open else { throw TrackerRefusal.offerDecided(item.number, offer) }
        return TrackerFormat.offers(in: doc).first { $0.number == offer }
            ?? TrackerOffer(number: offer, title: "Offer \(offer) of #\(item.number)", text: "", by: "", project: nil)
    }

    /// The owner's press under offer [offer] of item [number] (Decide of the
    /// offers model): only an open one, once (DecisionStands). `task` makes
    /// a deferred task of it at the top level first, whose feed says where
    /// it came from, so that a decision never names a task that is not
    /// there; [task] and [project] name one the helper made in another
    /// project, which only it makes. `fix` and `drop` write the decision
    /// alone. The holder hears of every decision as of the owner's other
    /// words, typed by the window into its console, or else in the helper's
    /// note (`trackerNote`, `delivered`; task 181).
    private func decideOffer(
        number: Int, offer: Int, decision: TrackerOfferState, task: Int?, project: String?,
        workflow: TrackerWorkflowChoice? = nil, onWord word: TrackerNote? = nil
    ) throws {
        let item = try item(number)
        guard TrackerOfferState.decisions.contains(decision) else { throw TrackerRefusal.stageStale(number) }
        let found = try openOffer(of: item, offer)
        var decided = TrackerOfferDecision(offer: offer, state: decision, task: task, project: project)
        if decision == .task, task == nil {
            // Another project's task is the helper's to make there first.
            guard found.project == nil else { throw TrackerRefusal.stageStale(number) }
            let type = try Self.newTaskType(nil, in: workflow)
            let made = try freshNumber()
            let place = try placement(in: siblings(epic: nil), after: nil, atEnd: true)
            try renumber(place.renumber)
            _ = try makeItem(
                number: made, title: found.title, body: found.taskBody(language()), parent: "", order: place.order,
                kind: .task,
                firstNote: .addedFromOffer(offer, of: number), type: type, deferred: true)
            decided.task = made
        }
        // Read again: the new task's place may have moved this one's order.
        let (file, text, doc) = try readHeader(of: item)
        var changed = doc
        var states = doc.offers
        states[offer] = decision
        changed.setOffers(states)
        // A session's word goes before the decision, which stays the
        // feed's last of the offer (task 204).
        var written = TrackerFormat.replacingHeader(in: text, with: changed)
        if let word { written = TrackerFormat.appending(entry(note: word), to: written) }
        try commit(
            TrackerFormat.appending(entry(note: .offerDecided(decided)), to: written),
            file: file, folder: item.folder)
        decisionWritten = true
    }

    /// `set_offer` (task 204): the holder of item [number] at work or on
    /// review, or the lead of epic [number], decides its open offer [offer]
    /// a task for later on the owner's words, as the owner's press does
    /// (`decideOffer`). [quote] must stand in an entry of the owner's said
    /// after the offer, as for `set_question`. [task] names a task of this
    /// list made for it already; nil makes one of the offer, which an offer
    /// of another project's task leaves to the owner's press
    /// (`offerElsewhere`).
    private func agentDecideOffer(
        number: Int, by: TrackerAgent, offer: Int, task: Int?, quote: String?, expecting: TrackerHeld?,
        workflow: TrackerWorkflowChoice?
    ) throws {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let doc = try readHeader(of: item).doc
        try requireOffering(item, doc, by: by, expecting: expecting)
        let found = try openOffer(of: item, offer)
        if let task {
            guard let named = current.items.first(where: { $0.number == task }), !named.isEpic, !named.isRelease
            else { throw TrackerRefusal.offerTaskMissing(task) }
        } else if found.project != nil {
            throw TrackerRefusal.offerElsewhere(number, offer)
        }
        let made = doc.entries.firstIndex { TrackerFormat.offer(in: $0)?.number == offer }
        guard let quoted = Self.quoted(quote, in: ownersSaid(after: made, in: item, doc, naming: task)) else {
            throw TrackerRefusal.offerWord(number, offer)
        }
        // The owner sees what the session took for their word, as a done on
        // it says (the review of task 204, round 1).
        try decideOffer(
            number: number, offer: offer, decision: .task, task: task, project: nil, workflow: workflow,
            onWord: .offerDecidedOnWord(offer, by: by.name, said: quoted))
    }

    /// Whether offer [offer] of item [number] stands decided as task [task]
    /// of [project]: its header says `task`, and its last decision note
    /// names that task. What the helper asks when the decision's write was
    /// refused after it made the task: git refusing the commit leaves the
    /// decision on the disk (codex review of task 167, P3-2).
    func offerNames(number: Int, offer: Int, task: Int, project: String) -> Bool {
        rescan()
        guard let item = try? item(number), let doc = try? readHeader(of: item).doc, doc.offers[offer] == .task
        else { return false }
        let last = doc.entries.compactMap(TrackerFormat.offerDecision(in:)).last { $0.offer == offer }
        return last?.task == task && last?.project == project
    }

    /// The owner's words to [holder] in this tracker: their entries in the
    /// feeds of the live items it holds or leads, written any time, without
    /// the quotes of others' words and the pictures, as `ownersWords` reads
    /// them. What a session adds a deferred task on (task 167). [process]
    /// is the root of the caller's process, when known (`heldBy`); the feeds
    /// of items [except] are left out (task 669).
    func ownersWords(heardBy holder: String, process: ProcessIdentity? = nil, except: Set<Int> = []) -> [String] {
        let caller = TrackerHeld(id: holder, process: process)
        return current.items.filter {
            isHeld($0.held, by: caller) && $0.closed == nil && !except.contains($0.number)
        }.flatMap { item -> [String] in
            guard let doc = try? readHeader(of: item).doc else { return [] }
            // Their answer to a question is their word too (task 267).
            return doc.entries.indices.compactMap { Self.ownersWord(at: $0, of: doc) }
        }
    }

    /// Refuses a close of [item] while an offer of it waits for the owner's
    /// decision (`offersOpen`; NoOpenOffers, which every way to close of
    /// `tool/tracker_model/TrackerOffers.tla` asks first, task 167); an
    /// epic's, while a task of it on review, which closes with it
    /// (`closeTasks`), has one too. A header that cannot be read has none
    /// to count: its close is refused for that elsewhere.
    private func requireNoOpenOffers(_ item: TrackerItem) throws {
        var items = [item]
        if item.isEpic {
            items += current.items.filter { $0.epic == item.number && !$0.isEpic && !$0.isRelease }
        }
        for one in items {
            guard let doc = try? readHeader(of: one).doc else { continue }
            if one.number != item.number, doc.status != .review { continue }
            let open = doc.openOffers
            if !open.isEmpty { throw TrackerRefusal.offersOpen(one.number, open) }
        }
    }

    /// The epic's tasks that keep it from closing: open, at work, returned,
    /// with no status, with a broken header or a twin.
    private func unfinishedTasks(of epic: Int) -> Int {
        let finished: Set<TrackerStatus> = [.review, .done, .dropped]
        return current.items.filter { task in
            task.epic == epic && !task.isEpic && !task.isRelease
                && (task.duplicate || task.headerBroken || !finished.contains(task.status ?? .open))
        }.count
    }

    /// What closing item `number` takes into the archive, as the scan reads
    /// it now: a task alone, an epic with all its tasks. A release is never
    /// archived as a task: it has a set of its own, nothing here.
    func closedSet(of number: Int) throws -> [TrackerItem] {
        let item = try item(number)
        guard !item.isRelease else { return [] }
        guard item.isEpic else { return [item] }
        return [item] + current.items.filter { $0.epic == number && !$0.isEpic && !$0.isRelease }
    }

    /// The owner closes an epic once none of its tasks is open or at work
    /// (the window's ⋯): those waiting on review close with it, the owner's
    /// word of 2026-11-23, each off its last stage saying where it stopped
    /// (`closed at stage`). No task keeps a holder: all of them go into the
    /// archive with the epic. The events of the tasks closed, one for each
    /// holder before the close; a gone holder's text stays in its task's
    /// feed, and a task nobody holds keeps only its notes (`eventText`).
    /// [closed] gets the numbers of the tasks closed.
    /// [byLead]: the epic's lead closed it on the owner's verdict (task
    /// 233), and the heads say the epic is closed, not that the owner did.
    private func closeTasks(
        of epic: Int, stamp: String, workflow: TrackerWorkflowChoice?, byLead: Bool = false, closed: inout [Int]
    ) throws -> [TrackerStageEvent] {
        var events: [TrackerStageEvent] = []
        for task in current.items where task.epic == epic && !task.isEpic && !task.isRelease {
            let (file, text, doc) = try readHeader(of: task)
            var changed = doc
            // Each keeps who held it as `held_by` (task 182).
            changed.closeHold(heldBy: doc.session, order: nextCloseOrder())
            var out: String
            if doc.status == .review {
                changed.set("status", TrackerStatus.done.rawValue)
                changed.set("closed", stamp)
                closed.append(task.number)
                let lapsed = Self.lapse(&changed, .closed)
                out = TrackerFormat.replacingHeader(in: text, with: changed)
                for note in lapsed { out = TrackerFormat.appending(entry(note: note), to: out) }
                out = TrackerFormat.appending(
                    entry(note: .closedWithEpic(epic)), to: out)
                let stages = TrackerStageRules.state(of: doc)
                let cycle = cycle(of: task, in: workflow)
                if let key = stages.stage, key != cycle?.last.id {
                    out = TrackerFormat.appending(
                        entry(note: .closedAtStage(key)), to: out)
                }
                if TrackerStageRules.signed(stages) {
                    events.append(
                        cycleEvent(
                            task.number, session: doc.held,
                            head: (byLead
                                ? "Saqlume: epic \(epic) is closed" : "Saqlume: the owner closed epic \(epic)")
                                + ", and \(Self.label(task, doc)) with it.",
                            text: Self.eventText(.done, of: cycle, holder: doc.session),
                            closing: closingWith(current.item(epic)),
                            out: &out))
                }
            } else {
                guard doc.session != nil else { continue }
                out = TrackerFormat.replacingHeader(in: text, with: changed)
            }
            try commit(out, file: file, folder: task.folder)
        }
        return events
    }

    /// Whether the owner's words in the feed of [item] go to a live session
    /// at work on it, in the turn that writes: the rule of the note that
    /// tells it of them (`LiveHelperDaemon.trackerRecipient`), so that the
    /// two agree (task 447).
    func isSent(_ to: TrackerSentTo?, of item: TrackerItem) -> Bool {
        guard let to else { return false }
        return [item.session, item.isEpic || item.isRelease ? nil : item.epic.flatMap { current.item($0)?.session }]
            .contains { $0.map { isLive($0) || (to.typing != nil && LiveHelperDaemon.trackerHolder($0) == to.typing) } ?? false }
    }

    private func comment(
        number: Int, text: String, images: [String], files: [String] = [], quote: String = "",
        workflow: TrackerWorkflowChoice? = nil, to: TrackerSentTo? = nil
    ) throws {
        let item = try item(number)
        let sent = isSent(to, of: item)
        var sources: [(path: String, ext: String)] = []
        for image in images { sources.append(try checkImage(image)) }
        let others = try files.map(checkFile)

        let file = fileOf(item)
        // Whom a comment naming no task is said to, now (task 63): a task,
        // or on an epic the one of its tasks on review and the epic waiting
        // where the owner's words pass it (task 213), none when there are
        // more. A quote pasted into it names no task of the owner's.
        let addressee: Int? =
            Self.everyLineNamesATask(text, by: names()) ? nil
            : !item.isEpic ? number
            : Self.epicAddressee(
                of: item, in: current.items, workflow: workflow ?? Self.standardWorkflow, text: text,
                language: language(), by: names()) ?? 0
        try writing(into: item.folder) {
            var copied: [String] = []
            do {
                copied = try copyImages(sources, into: item.folder)
                let pictures = copied
                let attached = try copyFiles(others, into: item.folder)
                copied += attached
                let body = quote + Self.said(text, pictures: pictures, files: attached)
                // Read last, so an edit made while the images were copied is kept.
                let source = try read(file)
                var written = Self.addressing(
                    TrackerFormat.appending(entry(author: "owner", text: body), to: source),
                    after: source, to: addressee)
                // A comment on a task is said to it whole (task 156): its
                // feed keeps that it was one. An epic's comment names the
                // task of the epic it is said to, as before.
                if !item.isEpic || sent {
                    let doc = TrackerFormat.parse(source)
                    var after = TrackerFormat.parse(written)
                    if !doc.headerBroken, !after.headerBroken {
                        if !item.isEpic { after.setCommented(doc.commented + [doc.entries.count]) }
                        if sent { after.setSent(doc.sent + [doc.entries.count]) }
                        written = TrackerFormat.replacingHeader(in: written, with: after)
                    }
                }
                try commit(written, file: file, folder: item.folder)
            } catch {
                for name in copied { unlink(absolute(item.folder + "/" + name)) }
                throw error
            }
        }
        if item.isEpic { try closeOnTheOwnersVerdict(number, workflow: workflow) }
    }

    /// Closes epic [number] on the owner's words that accept its summary,
    /// its last stage, as their Accept does with no live lead (task 233,
    /// requirement 5, and its first review's P2): with a live lead the lead
    /// closes it (`epicVerdict`). Refused as the owner's close is (a task
    /// not finished, an offer or a question open, the archive not
    /// writable), the words stay in the feed and the epic open at its gate,
    /// where Accept says why. Only the entry just written closes it, when
    /// it counts for the epic: an acceptance refused before, a task of it
    /// on review since, is no verdict to a later word of the owner's
    /// («#2 переделай», the second review of task 233).
    private func closeOnTheOwnersVerdict(_ number: Int, workflow: TrackerWorkflowChoice?) throws {
        current = scanned()
        guard let epic = try? item(number), epic.isEpic, epic.closed == nil,
              let cycle = cycle(of: epic, in: workflow),
              let doc = try? readHeader(of: epic).doc,
              let place = doc.entries.indices.last, doc.entries[place].author == "owner"
        else { return }
        // Counted as `gateAcceptance` counts it: a line naming the epic, or
        // naming none in an entry said to it. Counting, it is the last of
        // those it reads, and so the one that accepts.
        let words = TrackerFormat.withoutPictures(Self.ownWords(doc.entries[place].text))
        let unnamed = doc.addressed[place] == number
        guard Self.ownersLines(words, by: names()).contains(where: { line in
            !line.blank && line.isSaid(to: number, unnamed: unnamed)
        }) else { return }
        let last = cycle.last.id
        let stages = TrackerStageRules.state(of: doc)
        guard stages.stage == last, stages.atGate == last, live(doc.held) == nil,
              case .accepted = gateAcceptance(of: epic, doc: doc, gate: last, cycle: cycle),
              unfinishedTasks(of: number) == 0,
              (try? requireNoOpenOffers(epic)) != nil,
              (try? Self.requireNoOpenQuestions(number, doc)) != nil,
              (try? requireWritableArchive()) != nil
        else { return }
        try setStatus(number: number, status: .done, seen: nil, workflow: workflow)
    }

    /// The images at `sources` copied into `folder` under the next free
    /// `img-N` names, which it answers. A copy that fails takes the ones
    /// made before it away.
    private func copyImages(
        _ sources: [(path: String, ext: String)], into folder: String
    ) throws -> [String] {
        var copied: [String] = []
        do {
            var next = nextImageNumber(in: folder)
            for image in sources {
                let name = "img-\(next).\(image.ext)"
                try copyImage(image.path, to: folder + "/" + name)
                copied.append(name)
                imageSeen[folder] = next
                next += 1
            }
        } catch {
            for name in copied { unlink(absolute(folder + "/" + name)) }
            throw error
        }
        return copied
    }

    /// The files at `sources` copied into `folder` under their names, each
    /// made free there (`freeOwnFileName`), which it answers. A copy that
    /// fails takes the ones made before it away.
    private func copyFiles(
        _ sources: [(path: String, name: String)], into folder: String
    ) throws -> [String] {
        var copied: [String] = []
        do {
            for source in sources {
                let name = Self.freeOwnFileName(source.name) {
                    exists(absolute(folder + "/" + $0))
                }
                try copyImage(source.path, to: folder + "/" + name)
                copied.append(name)
            }
        } catch {
            for name in copied { unlink(absolute(folder + "/" + name)) }
            throw error
        }
        return copied
    }

    /// What a comment of the owner's says: the words, then a line for each
    /// picture after a blank line, then one for each file, a link to it.
    private static func said(_ text: String, pictures: [String], files: [String] = []) -> String {
        var words = text
        while let last = words.unicodeScalars.last, last == "\n" || last == "\r" {
            words.unicodeScalars.removeLast()
        }
        let links = (pictures.map { "![](\($0))" } + files.map(fileLink))
            .joined(separator: "\n")
        return links.isEmpty ? words : words.isEmpty ? links : words + "\n\n" + links
    }

    /// `[name](name)`: a file of the folder as a comment shows it, its name
    /// escaped where markdown would read a mark in it.
    static func fileLink(_ name: String) -> String {
        var label = ""
        for character in name {
            if "`*_~!".contains(character) { label.append("\\") }
            label.append(character)
        }
        return "[\(label)](\(name))"
    }

    /// `name`, the last part of a path, as a file of a comment is named in
    /// the folder: white space, controls and the marks a link or a path
    /// reads (`()[]<>\\:#|`) become a dash, a run of dashes one, and dots
    /// and tildes in front go (a hidden file is not listed). Cut to 200
    /// bytes, the extension kept; «file» when nothing is left.
    static func ownFileName(_ name: String) -> String {
        var out = ""
        for scalar in name.unicodeScalars {
            let bad =
                CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
                || "()[]<>\\:#|/".unicodeScalars.contains(scalar)
            let next: Unicode.Scalar = bad ? "-" : scalar
            if next == "-", out.unicodeScalars.last == "-" { continue }
            out.unicodeScalars.append(next)
        }
        while out.hasPrefix(".") || out.hasPrefix("~") { out.removeFirst() }
        // Nor in the shape of an atomic write's file, which the scan leaves
        // out (`TrackerScan.isTaskFileName`): the dot before `sb-` goes.
        if !TrackerScan.isTaskFileName(out), let dot = out.range(of: ".sb-", options: .backwards) {
            out.replaceSubrange(dot, with: "-sb-")
        }
        if out.utf8.count > 200 {
            let ns = out as NSString
            let ext = ns.pathExtension
            var stem = ext.isEmpty ? out : ns.deletingPathExtension
            let room = 200 - (ext.isEmpty ? 0 : ext.utf8.count + 1)
            while stem.utf8.count > room { stem.removeLast() }
            out = ext.isEmpty ? stem : stem + "." + ext
        }
        return out.isEmpty || out == "-" ? "file" : out
    }

    /// `name` when nothing is there and the tracker keeps no file of its own
    /// under it (`ownFiles`, `img-N.ext`); otherwise `name` with
    /// `-2`, `-3` before the extension, the first free.
    static func freeOwnFileName(_ name: String, exists: (String) -> Bool) -> String {
        func taken(_ candidate: String) -> Bool {
            let lower = candidate.lowercased()
            if Self.ownFiles.contains(lower) { return true }
            if lower.hasPrefix("img-") {
                let rest = lower.dropFirst(4)
                let digits = rest.prefix { $0.isASCII && $0.isNumber }
                if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(".") { return true }
            }
            return exists(candidate)
        }
        if !taken(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : ns.deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
            if !taken(candidate) { return candidate }
            n += 1
        }
    }

    /// Entry `index` of item `number`'s feed, if its heading is still the
    /// one the window saw.
    private func entryNamed(number: Int, entry index: Int, at: String, author: String) throws
        -> TrackerEntry
    {
        let doc = TrackerFormat.parse(try read(fileOf(try item(number))))
        guard !doc.headerBroken, index < doc.entries.count,
            doc.entries[index].at == at, doc.entries[index].author == author
        else { throw TrackerRefusal.entryChanged(number) }
        return doc.entries[index]
    }

    /// The owner's comments on the changes went to the session as they are:
    /// their entry is neither changed nor deleted (task 382).
    private func requireNoPacket(_ index: Int, of doc: TrackerDocument, _ number: Int) throws {
        if doc.isPacket(index) { throw TrackerRefusal.packetKept(number) }
    }

    /// The owner's words of 2026-11-20 in TODO.md: «редактировать
    /// комментарий», «удалять картинки из сообщения».
    private func editEntry(
        number: Int, entry index: Int, at: String, author: String, text: String?,
        keep: [String], images: [String], files: [String] = [], to: TrackerSentTo? = nil
    ) throws {
        let item = try item(number)
        let sent = isSent(to, of: item)
        var sources: [(path: String, ext: String)] = []
        for image in images { sources.append(try checkImage(image)) }
        let others = try (text == nil ? [] : files).map(checkFile)
        let file = fileOf(item)
        let old = try entryNamed(number: number, entry: index, at: at, author: author).text
        try requireNoPacket(index, of: TrackerFormat.parse(try read(file)), number)
        let kept = Set(keep)
        let gone = Set(TrackerFormat.pictures(in: old)).subtracting(kept)
        if text == nil, gone.isEmpty { return }

        try writing(into: item.folder) {
            var copied: [String] = []
            do {
                copied = try copyImages(sources, into: item.folder)
                let pictures = copied
                let attached = try copyFiles(others, into: item.folder)
                copied += attached
                let words: String
                if let text {
                    let (quote, _) = TrackerFormat.splitQuote(old)
                    let shown = TrackerFormat.pictures(in: old).filter(kept.contains)
                    let body = Self.said(text, pictures: shown + pictures, files: attached)
                    words = body.isEmpty ? "" : quote + body
                } else {
                    let (quote, rest) = TrackerFormat.splitQuote(old)
                    let left = TrackerFormat.withoutPictures(rest, only: gone)
                    let bare = TrackerFormat.withoutPictures(left)
                    words =
                        bare.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && TrackerFormat.pictures(in: left).isEmpty
                        ? "" : quote + left
                }
                let source = try read(file)
                guard
                    let changed = words.isEmpty
                        ? TrackerFormat.removingEntry(index, from: source)
                        : TrackerFormat.replacingEntry(index, with: words, in: source)
                else { throw TrackerRefusal.entryChanged(number) }
                let doc = TrackerFormat.parse(source)
                let text =
                    words.isEmpty
                    ? Self.counting(removalOf: index, from: doc, in: changed)
                    : Self.counting(editOf: index, from: doc, in: changed, sent: sent)
                try commit(text, file: file, folder: item.folder)
                unlinkUnshown(gone, of: text, in: item.folder)
            } catch {
                for name in copied { unlink(absolute(item.folder + "/" + name)) }
                throw error
            }
        }
    }

    /// Deletes the pictures of `names` the task file `text` shows nowhere.
    private func unlinkUnshown(_ names: Set<String>, of text: String, in folder: String) {
        let rest = TrackerFormat.parse(text)
        let shown = Set(
            ([rest.body] + rest.entries.map(\.text)).flatMap(TrackerFormat.pictures(in:)))
        keepImageSeen(in: folder)
        for name in names where !shown.contains(name) {
            unlink(absolute(folder + "/" + name))
        }
    }

    /// The owner's word of 2026-11-20 in TODO.md: «добавь удаление
    /// комментариев». The `read` count of the header loses the entry too,
    /// when it was among those read.
    private func deleteEntry(number: Int, entry index: Int, at: String, author: String) throws {
        let item = try item(number)
        let file = fileOf(item)
        try writing(into: item.folder) {
            let source = try read(file)
            let doc = TrackerFormat.parse(source)
            guard !doc.headerBroken, index < doc.entries.count,
                doc.entries[index].at == at, doc.entries[index].author == author,
                let removed = TrackerFormat.removingEntry(index, from: source)
            else { throw TrackerRefusal.entryChanged(number) }
            try requireNoPacket(index, of: doc, number)
            var text = Self.counting(removalOf: index, from: doc, in: removed)
            // A deleted note moves no deferral: one from before the key is
            // put into the header first (the codex review of task 187,
            // round 2).
            var pinned = TrackerFormat.parse(text)
            if !item.isEpic, !item.isRelease { Self.pinPlanMove(of: doc, in: &pinned, zone: writingZone) }
            if pinned.header != TrackerFormat.parse(text).header {
                text = TrackerFormat.replacingHeader(in: text, with: pinned)
            }
            // An open offer whose note goes is dropped, said by a note of
            // the decision: the owner's delete is the owner's decision, and
            // an offer with no note would keep the item from closing unseen
            // (OfferNeverLost of the offers model, task 167).
            if let offer = TrackerFormat.offer(in: doc.entries[index]), doc.offers[offer.number] == .open {
                var after = TrackerFormat.parse(text)
                var states = after.offers
                states[offer.number] = .drop
                after.setOffers(states)
                text = TrackerFormat.appending(
                    entry(note: .offerDecided(TrackerOfferDecision(offer: offer.number, state: .drop))),
                    to: TrackerFormat.replacingHeader(in: text, with: after))
            }
            // An edit waiting whose note goes is the owner's rejection, as a
            // deleted offer is their drop (task 334).
            if let edit = RoutineEdits.edit(in: doc.entries[index]), doc.offers[edit.number] == .edit {
                var after = TrackerFormat.parse(text)
                var states = after.offers
                states[edit.number] = .rejected
                after.setOffers(states)
                text = TrackerFormat.appending(
                    entry(note: .editEnded(RoutineEditOutcome(edit: edit.number, end: .owner(.reject)))),
                    to: TrackerFormat.replacingHeader(in: text, with: after))
            }
            // So does an open question whose note goes: nobody could answer
            // what nobody sees (task 267).
            if let question = TrackerFormat.question(in: doc.entries[index]),
               doc.offers[question.number].map({ $0.isQuestion && $0.isOpen }) == true {
                var after = TrackerFormat.parse(text)
                var states = after.offers
                states[question.number] = .lapsed
                after.setOffers(states)
                text = TrackerFormat.appending(
                    entry(
                        note: .questionEnded(
                            TrackerQuestionOutcome(question: question.number, end: .lapsed(.deleted)))),
                    to: TrackerFormat.replacingHeader(in: text, with: after))
            }
            try commit(text, file: file, folder: item.folder)
            // Its pictures, unless the request or another entry shows them.
            unlinkUnshown(
                Set(TrackerFormat.pictures(in: doc.entries[index].text)), of: text,
                in: item.folder)
        }
    }

    private func deleteFile(number: Int, name: String) throws {
        let item = try item(number)
        // In any case: a volume that does not tell case finds `task.md` by
        // `Task.md` too.
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix("."),
            !Self.ownFiles.contains(name.lowercased())
        else { throw TrackerRefusal.badFileName }
        let file = fileOf(item)
        let path = absolute(item.folder + "/" + name)
        try writing(into: item.folder) {
            let source = try read(file)
            let doc = TrackerFormat.parse(source)
            guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(number) }
            // A reply's quote draws no picture: the one it copied is not
            // shown there (codex review 2026-11-30, finding 11).
            // An edit of the request draws its lines as words (codex review
            // of task 155, finding 3).
            let shown = ([doc.body] + doc.entries.filter { !Self.isRequestEditNote($0) }.map { Self.unquoted($0.text) })
                .flatMap(Self.shownPictures(in:))
            guard !shown.contains(name) else { throw TrackerRefusal.fileShown(name) }
            var info = stat()
            let there = lstat(path, &info) == 0
            guard there || errno == ENOENT else {
                throw TrackerRefusal.writeFailed("could not read \(name)")
            }
            // A link or a folder is not listed, and is not the window's to delete.
            guard !there || info.st_mode & S_IFMT == S_IFREG else { throw TrackerRefusal.notAFile }
            var text = source
            // The last first: the places before it stay where they are.
            for index in doc.entries.indices.reversed()
            where Self.isPutNote(doc.entries[index], of: name) {
                let before = TrackerFormat.parse(text)
                guard let removed = TrackerFormat.removingEntry(index, from: text) else {
                    throw TrackerRefusal.entryChanged(number)
                }
                text = Self.counting(removalOf: index, from: before, in: removed)
            }
            if doc.agentFiles.contains(name) {
                var changed = TrackerFormat.parse(text)
                let rest = changed.agentFiles.filter { $0 != name }
                if rest.isEmpty {
                    changed.header.removeAll { $0.key == "agent_files" }
                } else {
                    changed.set("agent_files", rest.joined(separator: ", "))
                }
                text = TrackerFormat.replacingHeader(in: text, with: changed)
            }
            guard there || text != source else { throw TrackerRefusal.noSuchFile }
            if there {
                // The dialog says the history keeps it: a file the owner
                // put by hand is in no commit yet. Git refusing it keeps the
                // file.
                try historyCommit("Changed outside saqlume")
                keepImageSeen(in: item.folder)
                // The file first: one that will not go keeps its notes.
                guard unlink(path) == 0 || errno == ENOENT else {
                    throw TrackerRefusal.writeFailed("could not delete \(name)")
                }
            }
            if text != source { try commit(text, file: file, folder: item.folder) }
        }
    }

    /// Whether `entry` is, all of it, the note `file <name> by <session>`
    /// that `putFile` writes: the grammar the window reads it by.
    private static func isPutNote(_ entry: TrackerEntry, of name: String) -> Bool {
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(text.startIndex..., in: text)
        guard entry.author == "note",
            let match = putNotePattern.firstMatch(in: text, range: range),
            let named = Range(match.range(at: 1), in: text)
        else { return false }
        return text[named] == name
    }

    /// `trackerPutFile`'s grammar in `lib/tracker/tracker_page.dart`.
    private static let putNotePattern = try! NSRegularExpression(
        pattern: #"^file ([A-Za-z0-9][A-Za-z0-9._-]*) by ([^\n]+)$"#)

    /// The files the window draws as pictures in `text`: any
    /// `![caption](name)`, as `trackerPictureLink` in
    /// `lib/tracker/tracker_model.dart` reads it, not only the `img-N` ones
    /// a paste makes.
    private static func shownPictures(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return shownPicturePattern.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static let shownPicturePattern = try! NSRegularExpression(
        pattern: #"!\[[^\]]*\]\(([^)\s/]+)\)"#)

    /// `text` without the quote a reply starts with, as `trackerSplitQuote`
    /// in `lib/tracker/tracker_page.dart` reads one: a first line
    /// `> <at> · <author>`, or `> request` for the task's request, which the
    /// window quotes itself (`trackerRequestQuote`), the lines after it that
    /// start with `>`, and one blank line. A text that does not start so is
    /// all its own words: a task the request names was taken for the one
    /// the reply spoke to (codex review of task 115, finding 2).
    /// The task numbers the owner's own words in [text] name: a reply's
    /// quote and the pictures aside, as [ownerApproval] reads them, line by
    /// line, as [saidTo] does: a second reading of what is code sent an
    /// acceptance past its feed (the review of task 646, round 2).
    static func ownersNamedTasks(in text: String, by names: TrackerMentions) -> Set<Int> {
        saidTo(text, addressee: nil, by: names)
    }

    /// The lines of the owner's [words], already without a reply's quote
    /// and pictures, each with the tasks it names: each line is said by
    /// itself (the owner's word of 2026-12-08, task 170): «принимаю» on one
    /// line is said to the task the entry is said to, «бери #143» on the
    /// next to task 143. The two on one line are said so too (task 530,
    /// `TrackerAcceptance.apartFromTheNext`). A line inside a fenced block of
    /// code names none.
    static func ownersLines(_ words: String, by names: TrackerMentions) -> [OwnersLine] {
        var code = TrackerAcceptance.FencedCode()
        return words.scalarComponents(separatedBy: "\n").flatMap(TrackerAcceptance.apartFromTheNext).map { line in
            let blank = line.replacingOccurrences(of: #"\[Image #\d+\]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces).isEmpty
            if code.takes(line) { return OwnersLine(text: line, named: .nobody, code: true, blank: blank) }
            return OwnersLine(text: line, named: namedTasks(in: line, by: names), code: false, blank: blank)
        }
    }

    /// A line of the owner's words, as [ownersLines] reads it.
    struct OwnersLine {
        let text: String
        /// Whom it names: nobody in a block of code.
        let named: TrackerMentions.Named
        /// A line of a fenced block of code, or its fence.
        let code: Bool
        /// Nothing on it but spaces and Claude Code's marks of pictures
        /// (`[Image #1]`): it is said to no one (the codex review of task
        /// 170, round 4).
        let blank: Bool

        /// Whether it is said to item [number]: it names it, or names nobody
        /// in an entry whose [unnamed] lines are said to it. A line that
        /// names only another project's tasks is said to none here (task
        /// 527): «tez #41 требования принимаю» is no word on this one.
        func isSaid(to number: Int, unnamed: Bool) -> Bool {
            switch named {
            case .nobody: unnamed
            case .own(let tasks): tasks.contains(number)
            case .onlyOthers: false
            }
        }
    }

    /// Whether every line of the owner's [text] that has words, but for a
    /// block of code, names a task: then the entry is said to no task
    /// besides the ones it names (task 63), and nobody else is its
    /// addressee (task 170).
    static func everyLineNamesATask(_ text: String, by names: TrackerMentions) -> Bool {
        let lines = ownersLines(TrackerFormat.withoutPictures(ownWords(text)), by: names).filter { !$0.blank && !$0.code }
        return !lines.isEmpty && lines.allSatisfy { $0.named != .nobody }
    }

    /// The tasks the owner's [text] is said to, line by line: the ones its
    /// lines name, and [addressee], the task it was said to, when a line
    /// names none (task 170).
    static func saidTo(_ text: String, addressee: Int?, by names: TrackerMentions) -> Set<Int> {
        var tasks = ownersLines(TrackerFormat.withoutPictures(ownWords(text)), by: names)
            .reduce(into: Set<Int>()) { $0.formUnion($1.named.tasks) }
        if !everyLineNamesATask(text, by: names), let addressee, addressee > 0 { tasks.insert(addressee) }
        return tasks
    }

    /// The lines of the owner's [text] that name no task, but for a block
    /// of code: the words whose addressee the helper decides (the codex
    /// review of task 170, round 4).
    static func unnamedLines(_ text: String, by names: TrackerMentions) -> String {
        ownersLines(TrackerFormat.withoutPictures(ownWords(text)), by: names)
            .filter { !$0.blank && !$0.code && $0.named == .nobody }
            .map(\.text).joined(separator: "\n")
    }

    /// [text] without the quote a reply starts with.
    static func unquoted(_ text: String) -> String { TrackerFormat.splitQuote(text).rest }

    /// The owner's own words in [text], an entry of theirs or a prompt: with
    /// neither a reply's quote nor the lines they quoted from a page (task
    /// 646). Whatever the tracker does on the owner's word it reads here:
    /// «> Done, #12 accept task» quoted is the agent's line, not theirs.
    static func ownWords(_ text: String) -> String { TrackerFormat.withoutQuotes(unquoted(text)) }

    /// `text`, entry `index` of `doc` taken out of it, with a header that
    /// counts it: one read fewer when it was read, and the edited and the
    /// addressed after it a place up.
    private static func counting(
        removalOf index: Int, from doc: TrackerDocument, in text: String
    ) -> String {
        var counted = TrackerFormat.parse(text)
        let before = counted.header
        if index < doc.read { counted.set("read", String(doc.read - 1)) }
        // An acceptance from before a wait counts for nothing, the note of
        // the wait deleted too (the codex review of task 668, finding 3).
        if let waited = doc.waited, index <= waited.place {
            counted.setWaited(place: waited.place - 1, at: waited.at)
        }
        func moved(_ places: [Int]) -> [Int] {
            places.compactMap { $0 == index ? nil : $0 > index ? $0 - 1 : $0 }
        }
        counted.setEdited(moved(doc.edited))
        counted.setCommented(moved(doc.commented))
        counted.setForeign(moved(doc.foreign))
        counted.setTyped(moved(doc.typed))
        counted.setSent(moved(doc.sent))
        counted.setSeen(moved(doc.seen))
        func moved(_ pairs: [Int: Int]) -> [Int: Int] {
            Dictionary(uniqueKeysWithValues: pairs.compactMap { place, value in
                place == index ? nil : (place > index ? place - 1 : place, value)
            })
        }
        counted.setAddressed(moved(doc.addressed))
        counted.setPackets(moved(doc.packets))
        return counted.header == before ? text : TrackerFormat.replacingHeader(in: text, with: counted)
    }

    /// `text`, entry `index` of `doc` changed in it, with a header that names
    /// it edited when a session had read it, and seen no more when it was
    /// sent to one (task 447). The feed lets no entry of `typed` be changed:
    /// one that is was answered while the owner was changing it, and the
    /// answer is to the words before. It is back in the feed, [sent] to the
    /// session again, or a comment when none is live (codex review of task
    /// 447, round 1, finding 1).
    private static func counting(
        editOf index: Int, from doc: TrackerDocument, in text: String, sent: Bool
    ) -> String {
        let read = index < doc.read && !doc.edited.contains(index), seen = doc.seen.contains(index)
        let answered = doc.typed.contains(index)
        guard read || seen || answered else { return text }
        var counted = TrackerFormat.parse(text)
        // Saved as it was, there is nothing to read again (round 2, finding 3).
        guard counted.entries.indices.contains(index), counted.entries[index].text != doc.entries[index].text
        else { return text }
        if read { counted.setEdited(doc.edited + [index]) }
        if seen { counted.setSeen(doc.seen.filter { $0 != index }) }
        if answered {
            counted.setTyped(doc.typed.filter { $0 != index })
            if sent { counted.setSent(doc.sent + [index]) }
        }
        return TrackerFormat.replacingHeader(in: text, with: counted)
    }

    /// The owner's entries up to `entries` are read, and every entry edited
    /// is read again.
    private func markRead(number: Int, entries: Int, addressee: Bool = false) throws -> Bool {
        let item = try item(number)
        let file = fileOf(item)
        let text = try read(file)
        let doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { return false }
        let upTo = min(entries, doc.entries.count)
        // Another session's entries are read as the owner's are (task 252).
        let foreign = Set(doc.foreign)
        let fresh =
            upTo > doc.read
            && (doc.read..<upTo).contains(where: { doc.entries[$0].author == "owner" || foreign.contains($0) })
        // Those sent to the session that reads, up to what it read.
        let seen = addressee ? doc.sent.filter { $0 < upTo } : doc.seen
        guard fresh || !doc.edited.isEmpty || seen != doc.seen else { return false }
        var changed = doc
        if seen != doc.seen { changed.setSeen(seen) }
        if fresh { changed.set("read", String(upTo)) }
        changed.setEdited([])
        try commit(
            TrackerFormat.replacingHeader(in: text, with: changed), file: file,
            folder: item.folder)
        return true
    }

    // MARK: A session's changes

    /// The holder named in the header of task or epic `number`, read anew.
    func holder(of number: Int) throws -> String? {
        rescan()
        let (_, _, doc) = try readHeader(of: try item(number))
        return doc.session
    }

    /// How many entries of item [number]'s feed a session has read (the
    /// header's `read`) and whether it is still open, read anew; nil when
    /// the item is gone or its header broken (task 277).
    func readMark(of number: Int) -> (read: Int, open: Bool)? {
        rescan()
        guard let item = current.item(number), let (_, _, doc) = try? readHeader(of: item) else { return nil }
        return (doc.read, doc.closed == nil && doc.status != .done && doc.status != .dropped)
    }

    /// The holder named in the header of task or epic `number` with its
    /// process, read anew: what the caller expects to find there when it
    /// writes (`expecting`).
    func held(of number: Int) throws -> TrackerHeld? {
        rescan()
        return try readHeader(of: try item(number)).doc.held
    }

    /// Whether what [held] holds is [caller]'s (`heldBy`).
    func isHeld(_ held: TrackerHeld?, by caller: TrackerHeld) -> Bool {
        guard let held else { return false }
        return heldBy(
            (id: held.id, process: held.process), caller: (id: caller.id, process: caller.process),
            running: isRunning)
    }

    func isHeld(_ held: TrackerHeld?, by caller: TrackerAgent) -> Bool {
        isHeld(held, by: caller.held)
    }

    /// Whether [held] is of [caller]'s process, a known one.
    private static func sameProcess(_ held: TrackerHeld?, _ caller: TrackerAgent) -> Bool {
        held?.process != nil && held?.process == caller.process
    }

    /// [by] takes what [doc] names. A holder of the caller's own process
    /// keeps the id it has: the cycle keeps that id the process's current
    /// one (`rekeyHolder`), and a call under the id before a `/clear`, late
    /// after it, would name the holder by an id no conversation goes by any
    /// more — one a `/resume` after the process is gone could not take up.
    /// [epic] is the one of the task taken, if any.
    private func take(_ doc: inout TrackerDocument, by: TrackerAgent, epic: Int? = nil) {
        guard !Self.sameProcess(doc.held, by) else { return }
        let id = currentId(of: by)
        // What the owner sent to the session before goes back into the feed
        // as a comment (task 447). What they sent to a task nobody held went
        // to its epic's lead, who takes it with them (codex review of task
        // 447, round 1, finding 6); under a holder's name, though gone, it
        // may have been that one's to read (round 2, finding 1).
        let wasTheLeads = doc.held == nil && epic.map { isHeld(current.item($0)?.held, by: by) } ?? false
        if doc.session != id, !wasTheLeads { doc.unsend() }
        doc.setHolder(TrackerHeld(id: id, process: by.process))
    }

    /// The id [by]'s process goes by now: the one `rekeyHolder` gave it
    /// when the call comes under an id it left, late after the rename;
    /// else the id it calls under.
    private func currentId(of by: TrackerAgent) -> String {
        if let process = by.process, let named = ids[process], named.left.contains(by.holder) { return named.now }
        return by.holder
    }

    private func post(number: Int, by: TrackerAgent, text: String, foreign: Bool = false) throws {
        let item = try item(number)
        let file = fileOf(item)
        try writing(into: item.folder) {
            let source = try read(file)
            var written = TrackerFormat.appending(entry(author: by.author, text: text), to: source)
            // Another session's words: the feed keeps that they were, for the
            // window to draw them so and the item's own session to read them
            // as new (task 252). The item's own session's answer what the
            // owner sent it and it has read (task 447).
            let doc = TrackerFormat.parse(source)
            if foreign || !doc.seen.isEmpty {
                var after = TrackerFormat.parse(written)
                if !doc.headerBroken, !after.headerBroken {
                    // Its comments on the changes are answered each, by
                    // `answer_comments` (task 382).
                    if foreign {
                        after.setForeign(doc.foreign + [doc.entries.count])
                    } else {
                        after.answer(doc.seen.filter { !doc.isPacket($0) })
                    }
                    written = TrackerFormat.replacingHeader(in: written, with: after)
                }
            }
            try commit(written, file: file, folder: item.folder)
        }
    }

    /// The longest words of the owner's an entry keeps: a paste longer than
    /// this ends in `…`.
    static let longestOwnersWords = 20_000

    /// [process] is the session's the words were typed into: what another
    /// running process holds under [holder] gets none (`heldBy`, task 179).
    private func ownerSaid(
        number: Int, holder: String, text: String, addressee: Int?, process: ProcessIdentity? = nil,
        workflow: TrackerWorkflowChoice?, pictures: [String]
    ) throws -> Bool {
        let caller = TrackerHeld(id: holder, process: process)
        let item = try item(number)
        let file = fileOf(item)
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return false }
        if words.count > Self.longestOwnersWords {
            words = String(words.prefix(Self.longestOwnersWords - 1)) + "…"
        }
        let named = Self.everyLineNamesATask(words, by: names())
        let said =
            named
            ? nil
            : addressee
                ?? Self.addressee(
                    among: onReview(closableBy: caller, workflow: workflow ?? Self.standardWorkflow).compactMap { one in
                        current.items.first { $0.number == one }
                    },
                    text: words, workflow: workflow ?? Self.standardWorkflow, language: language(), by: names()) ?? 0
        func takes(_ doc: TrackerDocument) -> Bool { !doc.headerBroken && isHeld(doc.held, by: caller) }
        let wrote = try writing(into: item.folder) {
            guard takes(TrackerFormat.parse(try read(file))) else { return false }
            let copied = copyPrompted(pictures, into: item.folder)
            func takeBack() {
                for name in copied { unlink(absolute(item.folder + "/" + name)) }
            }
            do {
                // Read last, so an edit made while the pictures were copied
                // is kept.
                let source = try read(file)
                let doc = TrackerFormat.parse(source)
                guard takes(doc) else {
                    takeBack()
                    return false
                }
                var written = Self.addressing(
                    TrackerFormat.appending(
                        entry(author: "owner", text: Self.said(words, pictures: copied)), to: source),
                    after: source, to: said)
                // The session's, not the feed's: kept there for what the
                // tracker decides by them, and not shown (task 447).
                var after = TrackerFormat.parse(written)
                after.setTyped(doc.typed + [doc.entries.count])
                // Read when no word of the owner's before it waits for the
                // session: the count says nothing of anyone else's entries.
                let unread = doc.entries[min(doc.read, doc.entries.count)...]
                if !unread.contains(where: { $0.author == "owner" }) {
                    after.set("read", String(after.entries.count))
                }
                written = TrackerFormat.replacingHeader(in: written, with: after)
                try commit(written, file: file, folder: item.folder)
            } catch {
                takeBack()
                throw error
            }
            return true
        }
        // The lead's words to a process the helper does not see live: the
        // owner's verdict closes the epic as in its feed.
        if wrote, item.isEpic { try closeOnTheOwnersVerdict(number, workflow: workflow) }
        return wrote
    }

    /// The pictures at [paths], sent with the owner's words, copied into
    /// [folder] one by one, which it answers under their names there. One
    /// that cannot be, gone or of another kind or with no room for it, is
    /// passed over and said in the log without its path: the words are
    /// written all the same (task 401).
    private func copyPrompted(_ paths: [String], into folder: String) -> [String] {
        paths.flatMap { path -> [String] in
            do {
                return try copyImages([checkImage(path)], into: folder)
            } catch {
                let code = (error as? TrackerRefusal)?.routeFailureCode ?? "unknown"
                Self.log.error("a picture of the owner's words was not copied: \(code, privacy: .public)")
                return []
            }
        }
    }

    /// [written], [source] with an entry of the owner's appended, naming in
    /// `addressed` whom the entry was said to; as it is with no
    /// [addressee], or when the header is broken and has nothing to keep it.
    private static func addressing(_ written: String, after source: String, to addressee: Int?) -> String {
        let doc = TrackerFormat.parse(source)
        guard let addressee, !doc.headerBroken else { return written }
        var after = TrackerFormat.parse(written)
        guard !after.headerBroken else { return written }
        var pairs = doc.addressed
        pairs[doc.entries.count] = addressee
        after.setAddressed(pairs)
        return TrackerFormat.replacingHeader(in: written, with: after)
    }

    /// The open tasks on review [holder] may close: those it holds and
    /// those of the epics it leads; and the epics and releases it leads
    /// waiting where the owner's words pass them in [workflow]
    /// (`waitsOnWords`, tasks 213 and 290).
    private func onReview(closableBy holder: TrackerHeld, workflow: TrackerWorkflowChoice) -> [Int] {
        let led = Set(current.items.filter { $0.isEpic && isHeld($0.held, by: holder) }.map(\.number))
        return current.items.filter { item in
            item.closed == nil
                && (item.isRelease
                    ? isHeld(item.held, by: holder) && Self.waitsOnWords(item, in: workflow)
                    : item.isEpic
                    ? led.contains(item.number) && Self.waitsOnWords(item, in: workflow)
                    : item.status == .review
                        && (isHeld(item.held, by: holder) || (item.epic.map(led.contains) ?? false)))
        }.map(\.number)
    }

    /// The one number of [numbers], nil when there are none or more.
    static func only(_ numbers: [Int]) -> Int? {
        numbers.count == 1 ? numbers[0] : nil
    }

    private func agentStatus(
        number: Int, by caller: TrackerAgent, status: TrackerStatus, slug: String?, expecting: TrackerHeld?,
        workflow: TrackerWorkflowChoice?, quote: String? = nil, reason: String? = nil,
        advice: TrackerStageAdvice? = nil, outcome: TrackerStageOutcome = .unasked, files: [String]? = nil,
        composition: [Int]? = nil
    ) throws {
        let reason = reason.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        let by = caller
        let item = try item(number)
        // A release is no task: its lead only hands it over at a gate, and
        // its own tools change it otherwise.
        if item.isRelease {
            guard status == .review else { throw TrackerRefusal.noSuchItem(number) }
            try requireLiveRelease(item, workflow)
        }
        let isTask = !item.isEpic && !item.isRelease
        let cycle = cycle(of: item, in: workflow)
        // A task whose type goes by no stages here is not taken, handed
        // over or closed by a session (task 424): its file first. Letting
        // go of it goes by no stage: its session lets it go.
        if isTask, cycle == nil, status != .open {
            throw Self.typeUnknown(number, type: item.type, in: workflow ?? Self.standardWorkflow)
        }
        var ownersQuote: String?
        if item.isEpic {
            // An epic's status comes from its tasks: a session leads it, lets
            // it go or hands it over at a gate, and its lead closes it on the
            // owner's verdict on its summary (task 233), nothing else.
            guard status == .working || status == .open || status == .review || status == .done else {
                throw TrackerRefusal.badStatus(number)
            }
            if status == .done {
                let said = try epicVerdict(item, by: by, workflow: workflow)
                if let slug, !TrackerSlug.make(slug).isEmpty {
                    // Before the archive takes the folder: the row keeps its name.
                    if try renameFolder(number: number, slug: slug) { current = scanned() }
                }
                try setStatus(number: number, status: .done, seen: nil, workflow: workflow, closer: (by, said))
                return
            }
        } else if isTask {
            // DeferredHeldByNobody, said before what the stages or the
            // owner's approval would say of a deferred task: done on it is
            // the owner's, put back in the plan first (review of task 76).
            if (try? readHeader(of: item))?.2.status == .deferred { throw TrackerRefusal.deferred(number) }
            // WaitingHeldByNobody of the waits model: no session takes a
            // waiting task, nor hands it over or closes it (task 135).
            if let seen = (try? readHeader(of: item))?.2, seen.status == .waiting {
                throw TrackerRefusal.waiting(number, seen.waits)
            }
            // A task with the mark closes on its last stage only, whatever
            // the owner said (AgentDoneOnlyAtLast).
            if status == .done, let (_, _, seen) = try? readHeader(of: item), let cycle,
               case let .failure(refusal) = TrackerStageRules.done(
                   TrackerStageRules.state(of: seen), cycle: cycle)
            {
                throw Self.refusal(refusal, number, kind: .task)
            }
            let approval = status == .done ? (try? ownerApproval(by, task: item, cycle: cycle)) ?? nil : nil
            // The owner spoke and did not accept: the tracker says so, not
            // the session (task 170).
            if case .words(.notAccepted) = approval {
                let doc = try readHeader(of: item).doc
                throw TrackerRefusal.noAccept(
                    number, nil, phrase: acceptPhrase(item, doc: doc, workflow: workflow),
                    near: nearAcceptance(task: item, doc: doc, workflow: workflow ?? Self.standardWorkflow) != nil)
            }
            let closes = approval != nil
            guard status == .working || status == .review || status == .open || closes else {
                throw TrackerRefusal.ownerOnlyStatus(number)
            }
            // Closing on the owner's words names them: the note shows the
            // entry that accepted.
            if case let .words(.accepted(entry, _)) = approval { ownersQuote = entry }
            // AgentDone of the offers model: every offer decided first
            // (task 167).
            if closes { try requireNoOpenOffers(item) }
            if closes, let doc = try? readHeader(of: item).doc {
                try Self.requireNoOpenQuestions(number, doc)
                // Their acceptance is of the work they saw: with a grave fix
                // unchecked since, they say it again (task 332).
                if let cycle, let words = try acceptedWithTheFix(by, task: item, doc: doc, cycle: cycle) {
                    ownersQuote = words
                }
            }
            if closes { try requireWritableArchive() }
        }
        let (file, text, doc) = try readHeader(of: item)
        if isTask, doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
        // DeferredHeldByNobody: no session takes a deferred task.
        if isTask, doc.status == .deferred { throw TrackerRefusal.deferred(number) }
        if isTask, doc.status == .waiting { throw TrackerRefusal.waiting(number, doc.waits) }
        if let held = doc.held, !isHeld(held, by: by), held != expecting {
            throw TrackerRefusal.taken(number)
        }
        let stages = TrackerStageRules.state(of: doc)
        let signed = TrackerStageRules.signed(stages)
        // The outcome of the stage handed over (task 322): asked of a
        // session shown the field, unless it calls the owner with a reason;
        // a release's handing over has none.
        var outcomeNotes: [TrackerNote] = []
        if status == .review, !item.isRelease, let stage = stages.stage {
            if let line = outcome.line {
                guard line.count <= TrackerFields.longestOutcome else {
                    throw TrackerRefusal.stageOutcome(number, stage, tooLong: true)
                }
                outcomeNotes.append(.outcome(stage: stage, by: by.name, text: line))
            } else if outcome.asked, reason == nil {
                throw TrackerRefusal.stageOutcome(number, stage, tooLong: false)
            }
        }
        // take_task of a task with the mark on review: the holder changes,
        // review stays; the holder itself has nothing to take there.
        let takesReview = isTask && signed && status == .working && doc.status == .review
        if takesReview, isHeld(doc.held, by: by) {
            throw TrackerRefusal.gate(number, stages.stage ?? "")
        }
        // take_task of a task let go while it waited at a stop for the owner
        // (its rounds, its call, their Stop or its call at its time): it waits on, now
        // held, and the window calls nobody again (the codex review of task
        // 72, round 2).
        let stillStopped =
            isTask && status == .working
            && doc.over.map { $0.reason != .time || Self.heldForOwner(doc, $0) } == true
        var changed = doc
        if isTask {
            changed.set("status", (takesReview || stillStopped ? TrackerStatus.review : status).rawValue)
            changed.set("closed", status == .done ? Self.stamp(clock(), zone: writingZone) : nil)
        }
        let note: TrackerNote
        switch status {
        case .working:
            // A holder the caller found gone lets go of it (task 182); the
            // caller's own process under another id is not another holder.
            if let held = doc.session, held != by.holder, !Self.sameProcess(doc.held, by) {
                changed.rememberHolder(held)
            }
            take(&changed, by: by, epic: isTask ? item.epic : nil)
            // Taken, its wait's end is heard (task 135).
            changed.header.removeAll { $0.key == "woke" }
            note = item.isEpic ? .led(by: by.name) : .taken(by: by.name)
        case .review where !isTask:
            // The epic or the release waits at its gate: only its lead
            // hands it over.
            guard isHeld(doc.held, by: by) else { throw TrackerRefusal.notHeld(number) }
            guard let cycle else {
                throw TrackerRefusal.gate(number, stages.stage ?? "", kind: Self.kind(of: item))
            }
            // The lead names the composition it summed up, and it is the
            // release's now: one another session changed since it read the
            // release is not handed over (task 419).
            if item.isRelease {
                let now = releaseTasks(number).map(\.number)
                guard let composition, Set(composition) == Set(now) else {
                    throw TrackerRefusal.releaseCompositionDiffers(number, said: composition, now: now)
                }
            }
            // A release handed over whose handing no longer holds is
            // handed over again (task 290).
            let anew = item.isRelease
                && stages.atGate.flatMap { Self.releaseHanding(in: doc, at: $0) }.map {
                    $0.stale || $0.composition == nil
                } == true
            let next = try Self.ruled(
                TrackerStageRules.review(
                    stages, mode: doc.mode, cycle: cycle, kind: Self.kind(of: item), anew: anew),
                number, kind: Self.kind(of: item))
            Self.write(next, over: stages, into: &changed)
            changed.set("wait", String(doc.wait + 1))
            // An acceptance belongs to the wait it was pressed in.
            changed.dropAcceptance()
            changed.advice = advice
            // A release's handing over names its composition: the owner's
            // words accept only that (task 290).
            note = .atGate(
                next.atGate ?? "", by: by.name,
                composition: item.isRelease ? releaseTasks(number).map(\.number) : nil)
        case .review:
            // A session hands over only what it holds (the model's
            // HandOverHeld): the holder, or the epic's lead a task nobody
            // holds or whose holder the caller found gone, as set_stage
            // moves it; from work or from review again. An open or returned
            // task takes take_task first, an old one without the sign too.
            let held = doc.held
            guard isHeld(held, by: by) || (isHeld(epicDoc(of: item)?.held, by: by) && (held == nil || held == expecting)),
                  doc.status == .working || doc.status == .review
            else { throw TrackerRefusal.notHeld(number) }
            // With a reason the session calls the owner on any stage and in
            // any mode, and the task stops there (task 72); without one the
            // gates decide.
            if signed, reason == nil {
                guard let cycle else { throw TrackerRefusal.gate(number, stages.stage ?? "") }
                _ = try Self.ruled(
                    TrackerStageRules.review(stages, mode: mode(of: item, doc), cycle: cycle, kind: .task),
                    number, kind: .task)
                // Nor is the work handed over with a grave fix no round has
                // checked (task 332), unless the owner's words let it go.
                if let unchecked = Self.uncheckedFix(doc, leaving: stages.stage, cycle: cycle) {
                    guard case let .accepted(words, _) = try ownersAcceptance(
                        by, task: item, doc: doc, gate: unchecked.stage, cycle: cycle,
                        after: Self.ownersSince(unchecked.fix))
                    else {
                        throw fixUnreviewed(
                            number, doc: doc, unchecked, counts: doc.stageCounts, cycle: cycle, over: doc.over)
                    }
                    outcomeNotes.insert(.stageAcceptedOnWord(unchecked.stage, by: by.name, said: words), at: 0)
                }
            }
            // Every handing over is a new wait, one on review again too: it
            // writes a new entry the owner answers, and an acceptance
            // pressed in an earlier wait no longer counts.
            changed.set("wait", String(doc.wait + 1))
            // The acceptance a stop of the stage ahead kept stays while that
            // stop does: it waits for the owner's "continue" alone (the first
            // review of task 231, finding 3).
            // So does one the gate's own time kept, through a handing over
            // again with no reason (the third review of task 231, finding 1).
            let keptAtStop = doc.over.map { stop in
                doc.accepted != nil && doc.accepted == stages.stage
                    && (stop.stage != doc.accepted || (stop.reason == .time && reason == nil))
            } ?? false
            if !keptAtStop { changed.dropAcceptance() }
            // An acceptance kept is the owner's answer already: an advice to
            // accept it again is none (codex review of task 267, round 3).
            changed.advice = keptAtStop ? nil : advice
            if let reason {
                // A stop the owner has not answered stays the stop: the
                // call does not take its time or its Stop away (the codex
                // review of task 72, round 2).
                if let stage = stages.stage, doc.over == nil {
                    changed.setOver(TrackerStageOver(stage: stage, reason: .stuck))
                }
                note = .readyForReview(by: by.name, reason: reason)
            } else {
                // A handing over with no question ends the session's own
                // call: the gate waits as any gate does (task 231). A stop
                // at a limit stays the owner's.
                if doc.over?.reason == .stuck { changed.setOver(nil) }
                note = .readyForReview(by: by.name)
                // The documents of the stage handed over (task 388): the
                // owner accepts them, and a reviewer reads them so.
                if isTask, let stage = stages.stage {
                    // A design goes to the owner reviewed (task 390), or with
                    // a call that says why it is not.
                    if signed { try requireReviewed(number, doc, leaving: stage, cycle: cycle) }
                    try nameGateFiles(files, of: item, stage: stage, in: &changed, by: by.name, notes: &outcomeNotes)
                }
            }
        case .done:
            // Closed, it goes into the archive, where nobody holds it: the
            // session that held it at the close stays as `held_by` (task
            // 182), read in this turn as the close is written. The lead
            // closing a task nobody holds, or one whose holder it found
            // gone, does not become its holder: none stays, or the one gone
            // (the first review of task 182, finding 1). The holder's own
            // process, late under the id before a `/clear`, closes it under
            // the id the desk has: the header's (task 179).
            changed.closeHold(heldBy: doc.session, order: nextCloseOrder())
            changed.dropReviewRun()
            note = .done(by: by.name, said: ownersQuote)
        default:
            // Let go of, it remembers who held it (task 182).
            changed.letGoOfHolder()
            // Let go, a task keeps its stage; an acceptance goes with the wait.
            // An epic its lead lets go of waits at no gate, as on the owner's
            // release: nobody leads it to go on. Its tasks stay as they are;
            // the owner's release lets go of the lead's tasks too (the model's
            // LetGoEpic and Release).
            if item.isEpic {
                changed.header.removeAll { $0.key == "at_gate" }
            } else {
                changed.dropAcceptance()
            }
            note = .released(by: by.name)
        }
        // Off work, the clock's seconds go into the header with the change.
        if isTask, status != .working, clockPending[number] != nil {
            var counts = changed.stageCounts
            foldClock(number, into: &counts)
            changed.setStageCounts(counts, order: cycle?.order ?? [])
        }
        // Work begins here: the next tick counts from now, not from the tick
        // before. A take of a task already at work cuts nothing (the codex
        // review of task 72, round 3).
        if isTask, doc.status != .working, changed.status == .working { clockStart[number] = clock() }
        let lapsed = status == .done ? Self.lapse(&changed, .closed) : []
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in lapsed + outcomeNotes + [note] {
            out = TrackerFormat.appending(entry(note: note), to: out)
        }
        // The session closing on the owner's word hears the cycle's text in
        // its answer.
        if status == .done, signed {
            lastEvents = [
                cycleEvent(
                    number, session: by.held, calling: true,
                    head: "Saqlume: \(Self.label(item, doc)) is closed.",
                    text: cycle?.events[.done], closing: [number], out: &out)
            ]
        }
        try commit(out, file: file, folder: item.folder)
        if let slug, !TrackerSlug.make(slug).isEmpty {
            // Before the archive takes the folder: the row keeps its name.
            _ = try renameFolder(number: number, slug: slug)
        }
        guard status == .done, !item.isEpic else { return }
        if releasesOn(workflow) { try assignToNext([number]) }
        current = scanned()
        lastArchived = try archiveClosed(closedSet(of: number), workflow: workflow ?? Self.standardWorkflow)
    }

    /// The owner's verdict on epic [epic]'s summary, its last stage, that
    /// lets its lead [by] close it with set_task done (task 233, the owner's
    /// word 2026-12-14 «давай как советуешь»), as a task's holder closes it
    /// on its last stage: their Accept there (`accepted`, which every new
    /// handing over drops), or, the epic handed over there, their last
    /// words since that count for it and accept by their form
    /// (`gateAcceptance`), the entry returned for the note. Only the lead
    /// closes it (`notHeld`); off the last stage `stageNotLast`; with no
    /// verdict `epicUnaccepted`, with words that do not accept `noAccept`.
    /// A question of the lead's the owner has not answered holds it, as a
    /// task's (task 267). The epic's tasks and offers are `setStatus`'s to
    /// check, as at the owner's close.
    private func epicVerdict(
        _ epic: TrackerItem, by: TrackerAgent, workflow: TrackerWorkflowChoice?
    ) throws -> String? {
        let number = epic.number
        let doc = try readHeader(of: epic).doc
        guard isHeld(doc.held, by: by) else { throw TrackerRefusal.notHeld(number) }
        guard let cycle = cycle(of: epic, in: workflow) else { throw TrackerRefusal.badStatus(number) }
        let stages = TrackerStageRules.state(of: doc)
        let last = cycle.last.id
        guard stages.stage == last else { throw TrackerRefusal.stageNotLast(number, kind: .epic) }
        let phrase = acceptPhrase(epic, doc: doc, workflow: workflow)
        let said: String?
        if stages.accepted == last {
            said = nil
        } else if stages.atGate == last {
            switch gateAcceptance(of: epic, doc: doc, gate: last, cycle: cycle) {
            case .silent:
                throw TrackerRefusal.epicUnaccepted(number, phrase: phrase)
            case .notAccepted:
                throw TrackerRefusal.noAccept(
                    number, last, phrase: phrase, kind: .epic,
                    near: Self.epicNearAcceptance(
                        epic, doc: doc, workflow: workflow ?? Self.standardWorkflow, language: language(),
                        by: names()) != nil)
            case let .accepted(entry, _):
                said = entry
            }
        } else {
            throw TrackerRefusal.epicUnaccepted(number, phrase: phrase)
        }
        try Self.requireNoOpenQuestions(number, doc)
        return said
    }

    /// What lets [by] close [task] on the owner's word, nil when nothing
    /// does: the task waits for review, and the owner has spoken since it
    /// was handed over, in its feed (a comment, or words typed into the
    /// console of the session holding it) or in its epic's feed, where the
    /// lead asks for several tasks to be looked at together and where the
    /// owner may name one another session holds (task 63). The session
    /// holding the task or its epic's lead closes
    /// it then, in any mode: the owner approves once and does not close as
    /// well; a session never closes what the owner has not seen. The
    /// owner's word of 2026-11-30, which took back closing on its own in
    /// auto mode (task 37 of the tracker, and the epic's lead of 2026-11-23).
    ///
    /// Words count for the task they name (`#48`, [namedTasks]), as they
    /// read now; words that name no task count only for the task the feed
    /// says they were said to (`addressed`, task 63): «#45 принимаю» is no
    /// word on #48, neither is «посмотри» said with both on review, even
    /// once #45 is closed, nor words written before the feed kept whom they
    /// were said to; a comment in the task's own feed is the owner's word
    /// on it. Whether the
    /// words approve is the session's to read, and it quotes them to close
    /// (`.words`); the owner's word of 2026-12-02 (task 60).
    ///
    /// The owner's "Accept" on the last stage of [cycle] is the owner's word
    /// by itself (`.accepted`), as the model's Accept sets `spoke`: the task
    /// keeps `accepted` on its last stage, and the note of it stands after
    /// the last handing over, or anywhere in the feed when the owner put the
    /// task on review and no session handed it over. Acceptance is one
    /// action of the owner's (2026-11-30). Every new wait (a handing over,
    /// the owner's review) drops `accepted`, so an Accept counts in its own
    /// wait only, as the model's Review takes the owner's words before it
    /// away.
    private func ownerApproval(_ by: TrackerAgent, task: TrackerItem, cycle: TrackerCycle?) throws -> OwnersApproval? {
        let (_, _, doc) = try readHeader(of: task)
        guard doc.status == .review else { return nil }
        let handed = doc.entries.lastIndex(where: {
            $0.author == "note" && $0.text.hasPrefix("ready for review by ")
        })
        let after = doc.entries[(handed.map { $0 + 1 } ?? 0)...]
        let stages = TrackerStageRules.state(of: doc)
        let acceptedLast =
            cycle.map { cycle in
                stages.stage == cycle.last.id && stages.accepted == cycle.last.id
                    && after.contains { Self.acceptedStage($0) == cycle.last.id }
            } ?? false
        guard try mayClose(by, task: task, doc: doc) else { return nil }
        if acceptedLast { return .accepted }
        let said = try ownersAcceptance(by, task: task, doc: doc, gate: stages.stage, cycle: cycle)
        return said == .silent ? nil : .words(said)
    }

    /// Whether [by] holds [task] or leads its epic: who closes it, or
    /// passes its gate, on the owner's word.
    private func mayClose(_ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument) throws -> Bool {
        let lead = try task.epic.flatMap { try readHeader(of: try item($0)).doc }
        return isHeld(doc.held, by: by) || isHeld(lead?.held, by: by)
    }

    /// The owner's words that count for [task], waiting for review in
    /// [doc], since it was handed over, as [ownerApproval] reads them: in
    /// its feed, and in its epic's feed for the session holding it or the
    /// lead. Empty when [by] neither holds it nor leads its epic, or when
    /// it is not on review or was never handed over.
    ///
    /// In the task's own feed, words that name only tasks of [waitsOn]
    /// count too: the owner's «пусть ждёт #10» is said to the task that
    /// waits (task 135). Only while it is the one task on review [by] may
    /// close: words typed into its console go into the feed of each task it
    /// holds, and would let all of them wait (the codex review of task 135,
    /// finding 4).
    private func ownersWords(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, waitsOn: Set<Int> = []
    ) throws -> [String] {
        let (own, epic) = try ownersEntries(by, task: task, doc: doc, waitsOn: waitsOn)
        return (own + epic).map(\.words)
    }

    /// The owner's words of [ownersWords], each with its entry's time, in
    /// the task's feed and in its epic's, each in its feed's order.
    ///
    /// [strict] counts the epic's words of the very moment of the handing
    /// over as before it: the two feeds do not tell which came first, and a
    /// decision the tracker takes itself counts only words surely after it
    /// (the codex review of task 170, finding 1).
    private func ownersEntries(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, waitsOn: Set<Int> = [],
        strict: Bool = false, accepting: Bool = false
    ) throws -> (task: [OwnersEntry], epic: [OwnersEntry]) {
        guard doc.status == .review, try mayClose(by, task: task, doc: doc) else { return ([], []) }
        guard let handed = doc.entries.lastIndex(where: {
            $0.author == "note" && $0.text.hasPrefix("ready for review by ")
        }) else { return ([], []) }
        return try ownersEntries(
            task: task, doc: doc, after: handed, waitsOn: waitsOn, by: by, strict: strict, accepting: accepting)
    }

    /// The owner's words that count for [task] after entry [handed] of its
    /// feed [doc], in its feed and in its epic's, as [ownersEntries] reads
    /// them; whether [by] may read them is the caller's to check.
    ///
    /// [accepting] counts only those said since the task was last set to wait
    /// on others too: what the owner accepted before it they are shown again
    /// after it (task 668).
    private func ownersEntries(
        task: TrackerItem, doc: TrackerDocument, after handed: Int, waitsOn: Set<Int> = [],
        by: TrackerAgent?, strict: Bool, accepting: Bool = false
    ) throws -> (task: [OwnersEntry], epic: [OwnersEntry]) {
        var handed = handed
        var handedAt = doc.entries.indices.contains(handed) ? doc.entries[handed].at : nil
        if accepting, let waited = doc.waited, waited.place >= handed {
            handed = waited.place
            handedAt = waited.at
        }
        let lead = try task.epic.flatMap { try readHeader(of: try item($0)).doc }
        let names = names()
        // A reply's quote of the session's words and the pictures are not
        // the owner's words: only what they wrote themselves counts.
        func owners(
            of feed: TrackerDocument, epic: Bool = false, waitsOn: Set<Int> = [],
            where keep: (Int, TrackerEntry) -> Bool
        ) -> [OwnersEntry] {
            let addressed = feed.addressed
            // Only a task's own feed has comments said to it whole (task
            // 156): `comment` names none on an epic, whose feed names its
            // tasks.
            let commented = Set(feed.commented)
            return feed.entries.enumerated().compactMap { place, entry in
                guard entry.author == "owner", keep(place, entry) else { return nil }
                // The owner's comments on the changes are a word of theirs
                // that decides nothing, whatever stands in them: one said
                // before is not the last any more (task 382).
                if feed.isPacket(place) { return OwnersEntry(at: entry.at, words: "", place: place, inEpic: epic) }
                let words = TrackerFormat.withoutPictures(Self.ownWords(entry.text))
                // Each line by itself (the owner's word of 2026-12-08):
                // the lines that name the task, and those naming none when
                // the entry was said to it. Words a waiting task waits on
                // count when all the entry names is among them, as before
                // (the codex review of task 170, round 4). A comment in the
                // task's own feed is its own whole: a number in it is a
                // reference (task 156).
                let waited = !waitsOn.isEmpty
                    && names.mentions(in: words).allSatisfy { $0.owner == .own && waitsOn.contains($0.number) }
                let unnamed = addressed[place] == task.number
                let whole = commented.contains(place)
                let lines = Self.ownersLines(words, by: names).filter { line in
                    whole || line.isSaid(to: task.number, unnamed: unnamed) || (waited && line.named != .nobody)
                }
                guard lines.contains(where: { !$0.blank }) else { return nil }
                return OwnersEntry(
                    at: entry.at, words: lines.map(\.text).joined(separator: "\n"), whole: words, place: place,
                    inEpic: epic)
            }
        }
        // Words a waiting task waits on count only while it is the one task
        // [by] may close; with none asked about, no one needs to be.
        let alone = !waitsOn.isEmpty && by.map { by in
            !current.items.contains { other in
                other.number != task.number && !other.isEpic && !other.isRelease && other.status == .review
                    && (isHeld(other.held, by: by) || isHeld(other.epic.flatMap { current.item($0)?.held }, by: by))
            }
        } ?? false
        let said = owners(of: doc, waitsOn: alone ? waitsOn : []) { place, _ in place > handed }
        // The epic's feed keeps its own order: an entry stamped after the
        // moment of the handing over came after it. Of that moment, where
        // [epicWordsPlace] puts it: words of a wait the task answered in
        // that moment before handing over accepted the wait before (the
        // codex review of task 65, finding 1), as the stage figures hear
        // them (task 164).
        // By the moment each time names: the feeds may be written in
        // different zones (task 163).
        func moment(_ entry: TrackerEntry) -> Date { TrackerFormat.moment(entry.at, zone: zone) ?? .distantPast }
        // A handing over of no moment (a day written by hand that no
        // calendar has) has no words of the epic after it: any it took
        // would be the owner's from before (review of task 163).
        // Nor has a place before the whole feed, -1.
        guard let handedAt, let since = TrackerFormat.moment(handedAt, zone: zone) else { return (said, []) }
        // Strict, for what accepts or goes on: the epic's words that may be
        // of the moment of the handing over are doubtful, whatever place the
        // stage figures give them.
        if strict, let handedSpan = TrackerFormat.span(handedAt, zone: zone) {
            func doubtful(_ entry: OwnersEntry) -> OwnersEntry {
                var entry = entry
                entry.doubtful = TrackerFormat.span(entry.at, zone: zone)?.overlaps(handedSpan) ?? true
                return entry
            }
            let epic: [OwnersEntry] =
                lead.map { lead in
                    owners(of: lead, epic: true) { _, entry in
                        (TrackerFormat.span(entry.at, zone: zone)?.upperBound ?? .distantPast)
                            > handedSpan.lowerBound
                    }.map(doubtful)
                } ?? []
            return (said, epic)
        }
        guard handed >= 0 else { return (said, []) }
        var first = handed
        while first > 0, moment(doc.entries[first - 1]) == since { first -= 1 }
        var end = handed + 1
        while end < doc.entries.count, moment(doc.entries[end]) == since { end += 1 }
        let place = Self.epicWordsPlace(
            in: doc.entries[first..<end], waiting: Self.waitsForTheOwner(after: doc.entries[..<first]))
        let ofThatMoment = first + place > handed
        let epic =
            lead.map { lead in
                owners(of: lead, epic: true) { _, entry in
                    ofThatMoment ? moment(entry) >= since : moment(entry) > since
                }
            } ?? []
        return (said, epic)
    }

    /// The owner's acceptance of the stage [task] waits at, [doc] its file
    /// (task 170): the tracker reads it, not the session. The owner's last
    /// entry that counts for the task since its handing over decides
    /// ([ownersEntries]), by its form (`TrackerAcceptance`) in the user's
    /// language and English, with the stages after [gate] of [cycle] for
    /// the skip. A later entry takes an acceptance back, but one of nothing
    /// but «continue» (task 292): it goes on, as the same word on the
    /// acceptance's line does, and the entry before it decides. The last entries of
    /// the task's feed and its epic's that may be of one moment (one
    /// second, or one minute for an entry written without seconds) are
    /// told apart by nothing: both must accept, alike, or the gate holds.
    private func ownersAcceptance(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, gate: String?, cycle: TrackerCycle?,
        after since: Int? = nil
    ) throws -> OwnersAcceptance {
        var (own, epic) = try since.map { since in
            try mayClose(by, task: task, doc: doc)
                ? ownersEntries(task: task, doc: doc, after: since, by: by, strict: true, accepting: true) : ([], [])
        } ?? ownersEntries(by, task: task, doc: doc, strict: true, accepting: true)
        let language = language()
        let names = names()
        var last = lastOfTheOwners(own, epic)
        guard !last.isEmpty else { return .silent }
        // Entries of «continue» alone, last, take nothing back (task 292);
        // with no acceptance before them they accept nothing, as before.
        var wentOn = false
        while !last.isEmpty, !last.contains(where: \.doubtful),
            last.allSatisfy({ TrackerAcceptance.continuesAlone($0.words, language: language, by: names) })
        {
            wentOn = true
            for entry in last {
                if own.last == entry { own.removeLast() } else if epic.last == entry { epic.removeLast() }
            }
            last = lastOfTheOwners(own, epic)
        }
        guard !last.isEmpty else { return .notAccepted }
        // The last words may be from before the handing over: no word yet,
        // or one of them that does not count, which holds the gate.
        if last.contains(where: \.doubtful) {
            return last.allSatisfy(\.doubtful) && !wentOn ? .silent : .notAccepted
        }
        let ahead = cycle.flatMap { cycle in
            gate.flatMap(cycle.index(of:)).map { Array(cycle.stages[($0 + 1)...]) }
        } ?? []
        let at = TrackerAcceptance.Gate(gate, of: cycle, closing: true)
        let read = last.map { TrackerAcceptance.parse($0.words, language: language, gate: at, ahead: ahead, by: names) }
        guard let first = read.first, let accepted = first, read.allSatisfy({ $0 == accepted }) else {
            return .notAccepted
        }
        return .accepted(entry: Self.oneLine(last[0].whole ?? last[0].words), accepted)
    }

    /// The owner's acceptance of gate [gate] epic [epic] waits at, [doc]
    /// its file (task 213), read as a task's ([ownersAcceptance], task
    /// 170): the owner's last entry in the epic's feed since its lead
    /// handed it over there (`at gate <gate> by …`) that counts for the
    /// epic decides, by its form, with the stages after [gate] of [cycle]
    /// for the skip. An entry counts by its lines: those naming the epic
    /// (`#207`), and those naming no task when the entry was said to the
    /// epic (`addressed`: while it waited at a gate before its last stage
    /// and no task that could take them waited on review, `epicAddressee`
    /// and the helper's `addressee`). Lines naming only
    /// tasks are the tasks' words. The epic's own feed keeps its order:
    /// nothing in it is of a doubtful moment.
    private func gateAcceptance(
        of epic: TrackerItem, doc: TrackerDocument, gate: String, cycle: TrackerCycle
    ) -> OwnersAcceptance {
        guard let handed = doc.entries.lastIndex(where: { Self.isEpicHandingOver($0, at: gate) }) else {
            return .silent
        }
        let addressed = doc.addressed
        let names = names()
        let said: [OwnersEntry] = doc.entries.enumerated().compactMap { place, entry in
            guard place > handed, entry.author == "owner" else { return nil }
            let words = TrackerFormat.withoutPictures(Self.ownWords(entry.text))
            let unnamed = addressed[place] == epic.number
            let lines = Self.ownersLines(words, by: names).filter { $0.isSaid(to: epic.number, unnamed: unnamed) }
            guard lines.contains(where: { !$0.blank }) else { return nil }
            return OwnersEntry(at: entry.at, words: lines.map(\.text).joined(separator: "\n"), whole: words)
        }
        guard let last = said.last else { return .silent }
        let ahead = cycle.index(of: gate).map { Array(cycle.stages[($0 + 1)...]) } ?? []
        let at = TrackerAcceptance.Gate(gate, of: cycle, kind: Self.kind(of: epic))
        guard let accepted = TrackerAcceptance.parse(
            last.words, language: language(), gate: at, ahead: ahead, by: names)
        else {
            return .notAccepted
        }
        return .accepted(entry: Self.oneLine(last.whole ?? last.words), accepted)
    }

    /// The owner's entries of [item]'s own feed [doc] that meant to accept
    /// a gate, and did not (task 256), in their order: under each the
    /// window offers «Accept», which accepts as Accept stage of the item it
    /// names. In a task's feed, its own ([nearAcceptance(task:doc:workflow:)]);
    /// in an epic's, its own ([epicNearAcceptance]) and those of its tasks
    /// on review whose owner's last words are there: the words typed into
    /// the lead's console go to the epic's feed (`feeds(of:heldBy:)`), and
    /// acceptance reads them there (the review of task 256, finding 1).
    func nearAcceptances(
        of item: TrackerItem, doc: TrackerDocument, workflow: TrackerWorkflowChoice
    ) -> [TrackerNearAcceptance] {
        // A release's own, at its gate before publishing (task 290).
        if item.isRelease {
            return Self.epicNearAcceptance(item, doc: doc, workflow: workflow, language: language(), by: names()).map {
                [TrackerNearAcceptance(entry: $0.entry, stage: $0.stage, item: item.number)]
            } ?? []
        }
        guard item.isEpic else {
            guard let near = nearAcceptance(task: item, doc: doc, workflow: workflow), !near.inEpic else { return [] }
            return [TrackerNearAcceptance(entry: near.place, stage: near.stage, item: item.number)]
        }
        var found: [TrackerNearAcceptance] = []
        if let near = Self.epicNearAcceptance(item, doc: doc, workflow: workflow, language: language(), by: names()) {
            found.append(TrackerNearAcceptance(entry: near.entry, stage: near.stage, item: item.number))
        }
        for task in current.items
        where task.epic == item.number && !task.isEpic && !task.isRelease && !task.duplicate && task.closed == nil
            && task.status == .review
        {
            guard let taskDoc = try? readHeader(of: task).doc,
                  let near = nearAcceptance(task: task, doc: taskDoc, workflow: workflow), near.inEpic
            else { continue }
            found.append(TrackerNearAcceptance(entry: near.place, stage: near.stage, item: task.number))
        }
        return found.sorted { ($0.entry, $0.item) < ($1.entry, $1.item) }
    }

    /// The owner's entry that meant to accept the gate task [task] waits
    /// at, [doc] its file, and did not (task 256): of the entries
    /// [ownersAcceptance] reads ([ownersEntries], strict), the last, when a
    /// line of it has a word of acceptance (`mentionsAccepting`) and it
    /// does not accept the gate by its form. Nil when the task waits at no
    /// gate its cycle in [workflow] has, or is stopped at a stage's limit;
    /// when the last words accept, say nothing of accepting, or may be of
    /// the moment of the handing over, which holds the gate whatever they
    /// say. Its place in the feed it is in, whether that is the epic's,
    /// and the gate's key.
    private func nearAcceptance(
        task: TrackerItem, doc: TrackerDocument, workflow: TrackerWorkflowChoice
    ) -> (place: Int, inEpic: Bool, stage: String)? {
        guard !task.isEpic, !task.isRelease, doc.status == .review, doc.over == nil, let stage = doc.stage,
              let cycle = Self.cycle(of: task, in: workflow), TrackerStageRules.isGate(stage, in: cycle),
              let handed = doc.entries.lastIndex(where: {
                  $0.author == "note" && $0.text.hasPrefix("ready for review by ")
              }),
              let (own, epic) = try? ownersEntries(task: task, doc: doc, after: handed, by: nil, strict: true)
        else { return nil }
        let last = lastOfTheOwners(own, epic)
        guard !last.isEmpty, !last.contains(where: \.doubtful) else { return nil }
        let language = language()
        let names = names()
        let ahead = cycle.index(of: stage).map { Array(cycle.stages[($0 + 1)...]) } ?? []
        let gate = TrackerAcceptance.Gate(stage, of: cycle, closing: true)
        let read = last.map { TrackerAcceptance.parse($0.words, language: language, gate: gate, ahead: ahead, by: names) }
        if let first = read.first, let accepted = first, read.allSatisfy({ $0 == accepted }) { return nil }
        guard let near = zip(last, read).first(where: { entry, accepted in
            accepted == nil && TrackerAcceptance.mentionsAccepting(entry.words, language: language)
        })?.0 else { return nil }
        return (near.place, near.inEpic, stage)
    }

    /// The owner's entry of epic [epic]'s feed [doc] that meant to accept
    /// the gate it waits at, and did not (task 256): the owner's last entry
    /// that counts for it since its handing over there, as
    /// [epicAcceptance] reads them, when a line of it has a word of
    /// acceptance and it does not accept the gate by its form. Nil when the
    /// epic waits at no gate the owner's words pass (`waitsOnWords`: a key
    /// its cycle no longer has as a gate), or the last entry accepts
    /// or says nothing of accepting. Its place among [doc]'s entries, and
    /// the gate's key.
    static func epicNearAcceptance(
        _ epic: TrackerItem, doc: TrackerDocument, workflow: TrackerWorkflowChoice, language: AppLanguage.Resolved,
        by names: TrackerMentions
    ) -> (entry: Int, stage: String)? {
        guard epic.isEpic || epic.isRelease, let cycle = cycle(of: epic, in: workflow),
              waitsOnWords(epic, in: workflow),
              let key = epic.atGate,
              let handed = doc.entries.lastIndex(where: { isEpicHandingOver($0, at: key) })
        else { return nil }
        let addressed = doc.addressed
        var last: (place: Int, words: String)?
        for (place, entry) in doc.entries.enumerated() where place > handed && entry.author == "owner" {
            let words = TrackerFormat.withoutPictures(ownWords(entry.text))
            let unnamed = addressed[place] == epic.number
            let lines = ownersLines(words, by: names).filter { $0.isSaid(to: epic.number, unnamed: unnamed) }
            guard lines.contains(where: { !$0.blank }) else { continue }
            last = (place, lines.map(\.text).joined(separator: "\n"))
        }
        guard let last, TrackerAcceptance.mentionsAccepting(last.words, language: language) else { return nil }
        let gate = TrackerAcceptance.Gate(key, of: cycle, kind: kind(of: epic))
        let ahead = cycle.index(of: key).map { Array(cycle.stages[($0 + 1)...]) } ?? []
        guard TrackerAcceptance.parse(last.words, language: language, gate: gate, ahead: ahead, by: names) == nil else {
            return nil
        }
        return (last.place, key)
    }

    /// Whether [entry] is the lead's handing over of an epic at gate [gate]:
    /// the desk's note `at gate <gate> by <name>`.
    static func isEpicHandingOver(_ entry: TrackerEntry, at gate: String) -> Bool {
        entry.author == "note"
            && entry.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("at gate \(gate) by ")
    }

    /// Whom the owner's words [text] in epic [epic]'s feed that name no
    /// task are said to (tasks 63 and 213), by [items], the index's: of the
    /// epic's open tasks on review and the epic itself waiting where the
    /// owner's words pass it in [workflow] (`waitsOnWords`), the one
    /// [addressee] leaves. Nil when it leaves none or more: words naming
    /// none and fitting both are said to neither, and the owner names the
    /// one they mean (`#207`, `#48`).
    static func epicAddressee(
        of epic: TrackerItem, in items: [TrackerItem], workflow: TrackerWorkflowChoice, text: String,
        language: AppLanguage.Resolved, by names: TrackerMentions
    ) -> Int? {
        let tasks = items.filter { $0.epic == epic.number && $0.closed == nil && $0.status == .review }
        return addressee(
            among: tasks + (waitsOnWords(epic, in: workflow) ? [epic] : []), text: text, workflow: workflow,
            language: language, by: names)
    }

    /// Of [candidates], the one the owner's words [text] naming none of
    /// them are said to: the only one, or with more, the only one whose
    /// gate takes [text] by its form, as its acceptance reads it in the
    /// user's [language] (the first review of task 233: «Fine, accept task»
    /// on an epic's summary with a task of it on review is the task's, «#1
    /// эпик принимаю» without the number the epic's). Nil when none or more
    /// are left.
    static func addressee(
        among candidates: [TrackerItem], text: String, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved, by names: TrackerMentions
    ) -> Int? {
        guard candidates.count > 1 else { return only(candidates.map(\.number)) }
        let words = unnamedLines(text, by: names)
        return only(
            candidates.filter { takesByForm(words, $0, workflow: workflow, language: language, by: names) }.map(\.number))
    }

    /// Whether [words] accept the gate [item] waits at by their form: a
    /// task's stage, its last when it is on none, an epic's or a release's
    /// gate, with the stages after it for a skip.
    static func takesByForm(
        _ words: String, _ item: TrackerItem, workflow: TrackerWorkflowChoice, language: AppLanguage.Resolved,
        by names: TrackerMentions
    ) -> Bool {
        let kind = kind(of: item)
        let cycle = cycle(of: item, in: workflow)
        let key = kind == .task ? item.stage : item.atGate
        let ahead = cycle.flatMap { cycle in
            key.flatMap(cycle.index(of:)).map { Array(cycle.stages[($0 + 1)...]) }
        } ?? []
        let gate = TrackerAcceptance.Gate(key, of: cycle, kind: kind, closing: kind == .task)
        return TrackerAcceptance.parse(words, language: language, gate: gate, ahead: ahead, by: names) != nil
    }

    /// Whether epic [epic] waits where the owner's words pass it, as
    /// `agentStage` reads them (task 213): open, standing at the gate it
    /// waits at, a gate of its cycle in [workflow]. On its last stage, the
    /// summary, their words are the owner's verdict as their Accept is,
    /// and the lead closes the epic on them (task 233, the owner's word
    /// 2026-12-14). Only then is it among those the owner's words naming
    /// no task are said to (the review of task 213, P2-1): at a key its
    /// cycle no longer has as a gate their words pass nothing, and the one
    /// task on review keeps them.
    /// A release waits on them at its gate before publishing, with
    /// releases on (task 290): at another gate of its own, as «Версия»,
    /// and frozen with releases off, only the press passes it.
    static func waitsOnWords(_ epic: TrackerItem, in workflow: TrackerWorkflowChoice) -> Bool {
        guard epic.isEpic || epic.isRelease, epic.closed == nil, let gate = epic.atGate, epic.stage == gate,
              let cycle = cycle(of: epic, in: workflow), let index = cycle.index(of: gate)
        else { return false }
        if epic.isRelease {
            return workflow.workflow.releases == .accumulate
                && TrackerStageRules.publishes(index, cycle: cycle, kind: .release)
        }
        return TrackerStageRules.isGate(gate, in: cycle)
    }

    /// The owner's last entry of the task's feed [own] and of its epic's
    /// [epic]: the later of the two, or both when they may be of one moment
    /// (one second, or one minute for an entry written without seconds),
    /// which nothing tells apart.
    private func lastOfTheOwners(_ own: [OwnersEntry], _ epic: [OwnersEntry]) -> [OwnersEntry] {
        let last = [own.last, epic.last].compactMap { $0 }
        if last.count == 2,
           let mine = TrackerFormat.span(last[0].at, zone: zone),
           let theirs = TrackerFormat.span(last[1].at, zone: zone), !mine.overlaps(theirs)
        {
            return [mine.lowerBound > theirs.lowerBound ? last[0] : last[1]]
        }
        return last
    }

    /// [text], a tracker's file about to be written, with the owner's
    /// comments sent to a session that the tracker went on by answered: the
    /// line saying what they decided quotes them, whichever of the steps on
    /// the owner's words wrote it (task 447).
    static func answeringByWord(_ text: String) -> String {
        guard text.contains("\nsent:"), text.contains(" on the owner's word") else { return text }
        var doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { return text }
        let answered = doc.sent.filter { place in
            let words = oneLine(TrackerFormat.withoutPictures(ownWords(doc.entries[place].text)))
            guard !words.isEmpty else { return false }
            return doc.entries[(place + 1)...].contains { entry in
                guard entry.author == "note", let word = entry.text.range(of: " on the owner's word") else { return false }
                // `: <words>`, or after how the stop stood, ` (was …): <words>`.
                let said = oneLine(String(entry.text[word.upperBound...]))
                return said == ": " + words || (said.hasPrefix("(was ") && said.hasSuffix("): " + words))
            }
        }
        guard !answered.isEmpty else { return text }
        doc.answer(answered)
        return TrackerFormat.replacingHeader(in: text, with: doc)
    }

    /// The owner's entry whole on one line, as a note of the tracker shows
    /// it (task 170): its lines joined by spaces.
    static func oneLine(_ words: String) -> String {
        words.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Whether [entry] is a step of a task that the owner's words may ask
    /// for: taking it, a stage entered, accepted, skipped or returned to, a
    /// gate passed, a handing over withdrawn, closing, dropping, deferring,
    /// putting it back in the plan or reopening it (task 164), setting it to
    /// wait on others (task 668).
    static func isStepOfTheTask(_ entry: TrackerEntry) -> Bool {
        guard entry.author == "note" else { return false }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = [
            "taken by ", "stage ", "gate ", "returned to stage ", "review withdrawn by ",
            "review withdrawn for rework by ", "done by ", "closed ", "dropped by ", "deferred by ",
            "put back in the plan ", "reopened by ", waitsNote,
        ]
        // A handing over the owner's answer made stale ends the wait as a
        // withdrawal does (task 435).
        return steps.contains { text.hasPrefix($0) } || isStaleHandover(entry)
    }

    /// Whether [entry] is the task's handing over to the owner.
    static func isHandingOver(_ entry: TrackerEntry) -> Bool {
        entry.author == "note"
            && entry.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("ready for review by ")
    }

    /// Whether the task waits for the owner after [entries], its feed so
    /// far: its last handing over came after its last step.
    static func waitsForTheOwner(after entries: some BidirectionalCollection<TrackerEntry>) -> Bool {
        for entry in entries.reversed() {
            if isHandingOver(entry) { return true }
            if isStepOfTheTask(entry) { return false }
        }
        return false
    }

    /// Where the owner's words of the epic's feed stand among [group], the
    /// task's entries of the moment the words name, in its feed's order:
    /// how many of them come before the words (task 164). A time without
    /// seconds, written before task 164, names a minute, and the feeds do
    /// not say which came first in it. The words answer the task: a task
    /// [waiting] for the owner then is answered by them before its first
    /// step of the moment (`isStepOfTheTask`), which they asked for; one
    /// not waiting is answered after its last handing over of the moment,
    /// before the step after it. A stage accepted as the moment's first
    /// step tells the task waited, whatever its feed before says (the
    /// codex review of task 65, finding 1).
    static func epicWordsPlace(in group: some Collection<TrackerEntry>, waiting: Bool) -> Int {
        let entries = Array(group)
        let step = entries.firstIndex(where: isStepOfTheTask)
        var from = 0
        if !waiting, !(step.map { acceptsAWait(entries[$0]) } ?? false),
            let last = entries.lastIndex(where: isHandingOver)
        {
            from = last + 1
        }
        return entries[from...].firstIndex(where: isStepOfTheTask) ?? entries.count
    }

    /// Whether [entry] is a stage's acceptance, which ends a wait.
    private static func acceptsAWait(_ entry: TrackerEntry) -> Bool {
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return entry.author == "note" && text.hasPrefix("stage ") && text.contains(" accepted by ")
    }

    /// The task numbers [words] name: `#` and digits with no leading zero,
    /// not inside a word, a path, a fenced block, a code span, a link or
    /// an autolink, nor before a letter or a digit (`C#5`, `#48abc`,
    /// `[issue #48](https://…)` name none). Claude Code's mark of a pasted
    /// picture, `[Image #1]`, names none either. The window's rule
    /// (`MdNumberLinks`, `_number` in `md_inline.dart`) is the same for a
    /// number written alone; a number in a link by label, in an address
    /// written bare or in raw HTML, `[#12][t]`, `https://x/?ref=#12`,
    /// `<!-- #12 -->`, `<a href="#12">`, names its task here, while the
    /// window links it where that link goes or keeps it as written.
    static func namedTasks(in words: String, by names: TrackerMentions) -> TrackerMentions.Named {
        names.named(in: words)
    }

    /// The owner's words the note of closing shows, when [quote] stands in
    /// one of the owner's entries [said]: spaces and case aside, without
    /// quotation marks around it, with a letter, a digit or a symbol in it
    /// (an approval may be «👍»). The note shows the whole entry on one
    /// line, not the session's piece of it: «принимаю» quoted from «#48 пока
    /// не принимаю» shows the «не». An entry longer than [longest]
    /// characters is cut so that the words before the quote and the quote's
    /// end stay.
    static func quoted(_ quote: String?, in said: [String], longest: Int = longestQuote) -> String? {
        guard let (entry, found) = quotedEntry(quote, in: said) else { return nil }
        guard entry.count > longest else { return entry }
        let end = entry.distance(from: entry.startIndex, to: found.upperBound)
        let chars = Array(entry)
        if end <= longest - 1 { return String(chars[..<(longest - 1)]) + "…" }
        let start = end - (longest - 2)
        return "…" + String(chars[start..<end]) + (end < chars.count ? "…" : "")
    }

    /// The owner's entry of [said] that [quote] stands in, as [quoted]
    /// chooses it, on one line, with where the quote is in it.
    private static func quotedEntry(_ quote: String?, in said: [String]) -> (String, Range<String.Index>)? {
        func plain(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        guard let quote else { return nil }
        let marks = CharacterSet(charactersIn: "«»\"“”„'‘’").union(.whitespacesAndNewlines)
        let words = plain(quote.trimmingCharacters(in: marks))
        guard words.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol }) else { return nil }
        // A message quoted whole is the one shown, not an earlier one that
        // holds it («Пока не принимаю» before «Принимаю»: the codex review
        // of task 65, finding 4).
        let entries = said.map(plain)
        let exact = entries.first { $0.compare(words, options: .caseInsensitive) == .orderedSame }
        guard let entry = exact ?? entries.first(where: { $0.range(of: words, options: .caseInsensitive) != nil }),
              let found = entry.range(of: words, options: .caseInsensitive)
        else { return nil }
        return (entry, found)
    }

    static let longestQuote = 300

    // MARK: Stages

    /// `set_stage`: the holder moves the item by the stage rules, or the
    /// epic's lead a task of the epic nobody else holds; a free item is
    /// taken first. The holder is checked in the turn that writes: one let
    /// go or changed since the caller looked is refused with nothing
    /// written (the model's SetStageEnd). False when the item is already on
    /// the stage.
    ///
    /// A task waiting at a gate that is not its last stage goes forward on
    /// the owner's words as on their Accept stage, in the same write: the
    /// tracker reads them, not the session ([ownersAcceptance], task 170).
    /// The owner's last entry for it since the handing over accepts by its
    /// form, and the note of the acceptance shows it; words that do not
    /// accept are `noAccept`; with no words the gate holds (task 65, the
    /// owner's word of 2026-12-02). That step passes over the stages ahead
    /// the entry's skip names as optional stages, entered before or not,
    /// and the note of each skip shows the entry (tasks 127 and 170).
    /// An epic its lead handed over at a gate that is not its last stage
    /// goes forward on the owner's words in its feed alike ([epicAcceptance],
    /// task 213): at_gate goes, and the epic has no status to set.
    ///
    /// A release moves by its lead while releases are on and it is open.
    /// Its first step that goes through takes `next` off (`next taken off:
    /// started`): it gathers no more (StartStopsGathering). Its step onto
    /// the last stage needs every task of it done (`releaseUnfinished`),
    /// the owner's acceptance and the composition accepted, the same as
    /// the tasks naming it now (`gate`; PublishOnlyAsAccepted).
    ///
    /// On a stage with `findings` (task 269) a round is a review whose
    /// result `post_review` hands: the step onto the stage begins one only
    /// when none is open, the step forward from it is refused while one is
    /// (`reviewOwed`) or a critical or important defect of the last one was
    /// fixed with no round after it (`fixUnreviewed`, task 332), and a step
    /// onto it from another stage past its rounds begins none instead of
    /// stopping. The design is task 269's `design.md`, part 2.
    func agentStage(
        number: Int, by caller: TrackerAgent, stage key: String, skip: String?,
        workflow: TrackerWorkflowChoice, expecting: TrackerHeld?, rework: Bool = false,
        outcome: TrackerStageOutcome = .unasked, files: [String]? = nil, tip: TrackerMainTip = .own
    ) throws -> Bool {
        let by = caller
        let item = try item(number)
        if item.isRelease { try requireLiveRelease(item, workflow) }
        let isTask = !item.isEpic && !item.isRelease
        let (file, text, doc) = try readHeader(of: item)
        if isTask, doc.status == .done || doc.status == .dropped {
            throw TrackerRefusal.closed(number)
        }
        // Nor moves one, the epic's lead included.
        if isTask, doc.status == .deferred { throw TrackerRefusal.deferred(number) }
        if isTask, doc.status == .waiting { throw TrackerRefusal.waiting(number, doc.waits) }
        let held = doc.held
        if let held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        // The lead moves a task nobody holds, or one whose holder the caller
        // found gone (`expecting`), never another live session's.
        let mayMove =
            isHeld(held, by: by) || (isHeld(epicDoc(of: item)?.held, by: by) && (held == nil || held == expecting))
        guard mayMove else { throw TrackerRefusal.notHeld(number) }
        let kind = Self.kind(of: item)
        // The type as the header has it now: set_type changes it at any
        // moment, and the task goes by the new type's stages at once.
        guard let cycle = Self.cycle(of: kind, type: doc.taskType, in: workflow) else {
            throw isTask
                ? Self.typeUnknown(number, type: doc.taskType, in: workflow) : TrackerRefusal.noSuchStage(number, key)
        }
        let before = TrackerStageRules.state(of: doc)
        // Before the limits of the stages, which may write a stop into the
        // file on their way to a refusal.
        if cycle.index(of: key) != nil, before.stage != key, !TrackerStageRules.isBack(from: before, to: key, cycle: cycle) {
            try Self.requireNoOpenQuestions(number, doc)
        }
        // The outcome of the stage the step leaves forward (task 322), asked
        // of a session shown the field before anything is written: unless
        // the session wrote it handing the stage over and has not opened it
        // again since. A release's stages have none.
        let outcomeLine = item.isRelease ? nil : outcome.line
        if let line = outcomeLine, line.count > TrackerFields.longestOutcome {
            throw TrackerRefusal.stageOutcome(number, before.stage ?? key, tooLong: true)
        }
        if !item.isRelease, outcome.asked, outcomeLine == nil, let left = before.stage, left != key,
           cycle.index(of: key) != nil, !TrackerStageRules.isBack(from: before, to: key, cycle: cycle),
           !Self.outcomeWritten(doc, stage: left)
        {
            throw TrackerRefusal.stageOutcome(number, left, tooLong: false)
        }
        let outcomeNote = before.stage.flatMap { left in
            outcomeLine.map { TrackerNote.outcome(stage: left, by: by.name, text: $0) }
        }
        var from = before
        var status = isTask ? doc.status ?? .open : nil
        // Task 72: the limits of the stage stepped onto, the counts and the
        // stop the owner has not answered yet. Their "continue", which the
        // tracker reads itself (task 170), gives the stopped stage what
        // their Continue › One more round does (task 288); else
        // a stop on review holds every step, and one for time holds a new
        // round of its stage.
        let limits = isTask ? cycle.stage(key)?.limits ?? .none : .none
        var counts = isTask ? doc.stageCounts : [:]
        var over = isTask ? doc.over : nil
        var resumed: String?
        // The stop the owner's "continue" answered (task 288), and what that
        // gave its stage ([given]).
        var answered: TrackerStageOver?
        var given = TrackerOverReason.stuck
        // The gate the task stands on, forward from which the step goes: the
        // owner's acceptance of it decides the step (task 170).
        let gateAhead: String? = before.stage.flatMap { gate in
            guard isTask, TrackerStageRules.isGate(gate, in: cycle), gate != cycle.last.id,
                  let at = cycle.index(of: gate), let to = cycle.index(of: key), to > at
            else { return nil }
            return gate
        }
        // The owner's Continue on that gate, or their answer to a stop of
        // the stage ahead, since the gate was handed over on this visit:
        // their words since that handing over may accept it (task 231, Б1).
        let resumedAt = gateAhead.flatMap { Self.resumedOnGate(doc, $0) }
        // Task 332: a grave fix no round has checked, which holds the step
        // forward, and the owner's words that let the task go with it: those
        // that accept the stage, though it is no gate.
        let unchecked = isTask && cycle.index(of: key) != nil && before.stage != key
            && !TrackerStageRules.isBack(from: before, to: key, cycle: cycle)
            ? Self.uncheckedFix(doc, leaving: before.stage, cycle: cycle) : nil
        var released: (entry: String, accepted: TrackerAcceptance.Accepted)?
        // Task 390: a round of review open on the stage it leaves forward,
        // which the owner's acceptance of that stage, their words or their
        // press at a gate, lets go with no result as well: nobody may be
        // there to review it.
        let openRound: String? = before.stage.flatMap { left in
            isTask && left != key && cycle.stage(left)?.limits.findings == true && counts[left]?.isOpen == true
                && doc.accepted != left && !TrackerStageRules.isBack(from: before, to: key, cycle: cycle)
                ? left : nil
        }
        var unreviewed: (entry: String, accepted: TrackerAcceptance.Accepted)?
        // Task 231: the owner's acceptance of that gate, said since the stop,
        // with their "continue" or without it.
        var stopAccepted: (entry: String, accepted: TrackerAcceptance.Accepted)?
        if let stop = over {
            let answer = try stopAnswer(
                by, task: item, doc: doc, gate: gateAhead ?? unchecked?.stage ?? openRound, cycle: cycle,
                unchecked: unchecked)
            stopAccepted = answer.accepted
            // A stop of the gate's own, the session's call on it or its time
            // run out, is answered by the acceptance: it is done with.
            let ownStop = gateAhead != nil && stop.stage == gateAhead && stop.reason != .rounds
            // Pressed before its time ran out and kept through a handing
            // over again, the acceptance answers it too (the third review
            // of task 231, finding 1).
            if ownStop, answer.accepted != nil || doc.accepted == gateAhead, doc.status == .review {
                over = nil
            } else if let unchecked, let accepted = answer.accepted, stop.stage == before.stage,
                gateAhead == nil || gateAhead == unchecked.stage
            {
                // The owner lets the task go with the fix unchecked: the stop
                // of the stage it leaves, its limit of rounds too, is done
                // with.
                released = accepted
                over = nil
                status = .working
            } else if unchecked == nil, openRound != nil, let accepted = answer.accepted, stop.stage == before.stage,
                gateAhead == nil || gateAhead == openRound
            {
                // Nor is a round with no result, on their word.
                unreviewed = accepted
                over = nil
                status = .working
            } else if let words = answer.goesOn {
                // Their "continue" taken by the step that leaves the stage
                // it answers: the stage went on past an outcome written
                // when the session called them, which is a middle one; the
                // step asks the last, as after Continue pressed (codex
                // review of task 322, round 2, finding 5).
                if !item.isRelease, outcome.asked, outcomeLine == nil, let left = before.stage, left != key,
                   left == stop.stage, cycle.index(of: key) != nil,
                   !TrackerStageRules.isBack(from: before, to: key, cycle: cycle)
                {
                    throw TrackerRefusal.stageOutcome(number, left, tooLong: false)
                }
                let stopped = cycle.stage(stop.stage)?.limits ?? .none
                given = Self.given(doc, stop, limits: stopped, cycle: cycle, knowing: answer.knowsTheFix)
                counts[stop.stage] = TrackerStageLimits.goOn(
                    counts[stop.stage], over: given, limit: stopped,
                    worked: workedSeconds(number, stage: stop.stage, counts: counts), more: moreTime)
                answered = stop
                over = nil
                resumed = words
                if status == .review { status = .working }
            } else if doc.status == .review || Self.heldForOwner(doc, stop)
                || (stop.reason == .time && key == stop.stage)
            {
                // The acceptance said since a stop of the stage ahead stays
                // for the owner's "continue" (task 231): it is said once.
                if let gate = gateAhead, !ownStop, let accepted = answer.accepted, doc.accepted != gate {
                    var kept = doc
                    kept.set("accepted", gate)
                    kept.acceptedSkips = accepted.accepted.skips
                    var out = TrackerFormat.replacingHeader(in: text, with: kept)
                    out = TrackerFormat.appending(
                        entry(note: .stageAcceptedOnWord(gate, by: by.name, said: accepted.entry)), to: out)
                    try commit(out, file: file, folder: item.folder)
                    keptBeforeRefusal = true
                }
                // The owner's Stop holds a task let go and taken again too:
                // its wait is the note, not the status (the codex review of
                // task 72, finding 6).
                throw stopRefusal(
                    number, stop, counts: counts, workflow: workflow, doc: doc,
                    accepted: gateAhead.flatMap { gate in
                        !ownStop && (answer.accepted != nil || doc.accepted == gate) ? gate : nil
                    },
                    acceptPhrase: ownStop ? acceptPhrase(item, doc: doc, workflow: workflow) : nil)
            }
        }
        // A round of review open on the stage the task leaves forward: its
        // result first (task 269), or the owner's acceptance of the stage
        // since the round began (task 390). Back is open, and the round
        // stays open.
        if let left = openRound, unreviewed == nil, released == nil || unchecked?.stage != left {
            let fix = unchecked?.stage == left ? unchecked?.fix : nil
            guard case let .accepted(entry, accepted) = try ownersAcceptance(
                by, task: item, doc: doc, gate: left, cycle: cycle,
                after: Self.ownersSince(fix, after: Self.roundBegan(doc, stage: left)))
            else {
                throw TrackerRefusal.reviewOwed(
                    number, left, round: counts[left]?.rounds ?? 1,
                    letGo: TrackerAcceptance.phrase(
                        number: number, gate: TrackerAcceptance.Gate(left, of: cycle, closing: true),
                        language: language()))
            }
            if fix == nil { unreviewed = (entry, accepted) } else { released = (entry, accepted) }
        }
        // Nor does it leave with a grave fix no round has checked (task
        // 332), in either mode, but on the owner's words since the result.
        if let unchecked, released == nil {
            guard case let .accepted(entry, accepted) = try ownersAcceptance(
                by, task: item, doc: doc, gate: unchecked.stage, cycle: cycle, after: Self.ownersSince(unchecked.fix))
            else { throw fixUnreviewed(number, doc: doc, unchecked, counts: counts, cycle: cycle, over: over) }
            released = (entry, accepted)
        }
        // Nor past a review: a design unreviewed, a finding the judge advised
        // to offer and nobody did (task 390). The owner's acceptance of the
        // stage lets it go as it is, and at a gate of theirs it is checked
        // as the gate is handed over.
        if isTask, let left = before.stage, left != key, cycle.index(of: key) != nil, released == nil,
            unreviewed == nil,
            !TrackerStageRules.isBack(from: before, to: key, cycle: cycle),
            gateAhead == nil || (mode(of: item, doc) == .auto && doc.accepted != left && stopAccepted == nil
                && doc.status != .review)
        {
            try requireReviewed(number, doc, leaving: left, cycle: cycle)
        }
        // A new round of a stage whose time ran out, the clock not having
        // ticked yet: the task stops for time here, as the tick would stop it.
        // A step back onto it from another stage is a new round as well: the
        // time stays run out until the owner answers (the codex review of
        // task 72, finding 2). The session's own call does not end it: a
        // task let go after it and taken again stops here too (the model's
        // SpentHoldsARound).
        // The owner's word answers the stopped stage, not the one the step
        // goes to, and the time of another stage running out stops no stage
        // but its own (the codex review of task 72, round 2). Their word
        // for time gives half an hour, which the step onto that stage is
        // held to as after their button (task 288). Their word at the
        // session's call, the session stepping back onto the stage it
        // stands on, goes on with the work begun and begins no round
        // (task 288, the review of its design, finding 3): the clock's tick
        // holds it to the time as after Continue. Where their word gave the
        // round a grave fix waits for (task 332), the step begins it.
        let resumesWork = answered?.stage == key && given == .stuck && before.stage == key
        if isTask, !resumesWork, over.map({ $0.reason == .stuck || $0.stage != key }) ?? true,
            doc.status == .working || doc.status == .review,
            limits.seconds != nil
        {
            let worked = workedSeconds(number, stage: key, counts: counts)
            if TrackerStageLimits.timeIsOut(worked: worked, count: counts[key], limit: limits) {
                // The owner's word for a stop is taken all the same, written
                // with the stop (the codex review of task 72, round 3).
                var taken: (counts: [String: TrackerStageCount], dropping: String?, note: TrackerNote)?
                if let words = resumed, let stop = answered {
                    taken = (
                        counts, nil,
                        wordNote(number, doc: doc, stop: stop, gives: given, cycle: cycle, by: by, words: words)
                    )
                }
                // The gate the step leaves, accepted, stays accepted for the
                // owner's "continue" alone (task 231), as at a limit of rounds.
                // Their words since their Continue on the gate count as at
                // the step below (task 231, Б1), and the stages the
                // acceptance skips stay with it (the first review of task
                // 231, findings 2 and 5).
                var kept: (gate: String, note: TrackerNote?, skips: [String])?
                if let gate = gateAhead {
                    if doc.accepted == gate {
                        kept = (gate, nil, doc.acceptedSkips)
                    } else if let (entry, accepted) = stopAccepted {
                        kept = (gate, .stageAcceptedOnWord(gate, by: by.name, said: entry), accepted.skips)
                    } else if resumed == nil, doc.status == .review || resumedAt != nil,
                              case let .accepted(entry, accepted) = try ownersAcceptance(
                                  by, task: item, doc: doc, gate: gate, cycle: cycle, after: resumedAt)
                    {
                        kept = (gate, .stageAcceptedOnWord(gate, by: by.name, said: entry), accepted.skips)
                    }
                }
                try stopForTime(
                    item, file: file, text: text, doc: doc, stage: key, worked: worked, cycle: cycle,
                    taken: taken, kept: kept)
                keptBeforeRefusal = true
                throw TrackerRefusal.stageLimit(
                    number, key, .time, counted: nil, allowed: nil, accepted: kept?.gate,
                    fix: fixWaiting(
                        number, doc: doc, at: key, counts: counts, cycle: cycle,
                        over: TrackerStageOver(stage: key, reason: .time)))
            }
        }
        // On the owner's words the gate the task waits at is accepted, and
        // the step goes from there as after their Accept stage.
        var passed: (gate: String, words: String)?
        // The stages ahead the owner's accepting words skip: the step passes
        // over them on those words (tasks 127 and 170).
        var ownerSkips: [String: String] = [:]
        // So does the stage they let pass with their press (task 267), and
        // those their accepting words named, kept through a stop (task 231).
        if let gate = before.stage, before.accepted == gate {
            let words = Self.lastAcceptedWords(doc, gate) ?? "accept and skip"
            for next in doc.acceptedSkips { ownerSkips[next] = words }
        }
        // And those named beside the words that let a grave fix go unchecked.
        // Or a round go with no result.
        for word in [released, unreviewed] {
            if let word { for next in word.accepted.skips { ownerSkips[next] = word.entry } }
        }
        // An acceptance kept from before a stop (task 231) is the gate's
        // already; one said since the stop is the owner's answer; else their
        // last words since the handing over decide, or, on the gate the
        // owner let go on at, since their Continue (task 231, Б1).
        if let gate = gateAhead, before.accepted == gate {
            from.accepted = gate
            status = .working
        } else if let gate = gateAhead, let (entry, accepted) = stopAccepted {
            passed = (gate, entry)
            from.accepted = gate
            status = .working
            for key in accepted.skips { ownerSkips[key] = entry }
        } else if let gate = gateAhead, resumed == nil,
            doc.status == .review
                || resumedAt != nil
                    // On its own past a gate it passes, the owner's word
                    // that let it go on refuses nothing, as their Continue
                    // does not (the review of task 291, round 2, finding 1).
                    && !(mode(of: item, doc) == .auto && TrackerStageRules.passesInAuto(gate, cycle: cycle) != nil)
        {
            switch try ownersAcceptance(by, task: item, doc: doc, gate: gate, cycle: cycle, after: resumedAt) {
            case .silent:
                break
            case .notAccepted:
                // Their word for a fix of a stage behind is said once: it is
                // kept, and the gate waits for its own (task 332).
                if let released, let unchecked, unchecked.stage != gate {
                    let out = TrackerFormat.appending(
                        entry(note: .stageAcceptedOnWord(unchecked.stage, by: by.name, said: released.entry)), to: text)
                    try commit(out, file: file, folder: item.folder)
                    keptBeforeRefusal = true
                }
                throw TrackerRefusal.noAccept(
                    number, gate, phrase: acceptPhrase(item, doc: doc, workflow: workflow),
                    near: nearAcceptance(task: item, doc: doc, workflow: workflow) != nil)
            case let .accepted(entry, accepted):
                passed = (gate, entry)
                from.accepted = gate
                status = .working
                // The stages ahead the entry's skip names, each with the
                // entry its note shows (tasks 127 and 170).
                for key in accepted.skips { ownerSkips[key] = entry }
            }
        }
        // An epic waiting at a gate that is not its last stage goes forward
        // on the owner's words in its feed the same way: the gate accepted,
        // at_gate gone (task 213). On its last stage their words let the
        // lead close it (`epicVerdict`, task 233).
        if item.isEpic, let gate = before.atGate, before.stage == gate,
           TrackerStageRules.isGate(gate, in: cycle), gate != cycle.last.id,
           let at = cycle.index(of: gate), let to = cycle.index(of: key), to > at
        {
            switch gateAcceptance(of: item, doc: doc, gate: gate, cycle: cycle) {
            case .silent:
                break
            case .notAccepted:
                throw TrackerRefusal.noAccept(
                    number, gate, phrase: acceptPhrase(item, doc: doc, workflow: workflow), kind: .epic,
                    near: Self.epicNearAcceptance(
                        item, doc: doc, workflow: workflow, language: language(), by: names()) != nil)
            case let .accepted(entry, accepted):
                passed = (gate, entry)
                from.atGate = nil
                from.accepted = gate
                for key in accepted.skips { ownerSkips[key] = entry }
            }
        }
        // A release waiting at its gate before publishing goes on on the
        // owner's words in its feed as an epic does (task 290), but only
        // with the composition it was handed over with: their words accept
        // as their Accept does, and the step goes on from there.
        if item.isRelease, let gate = before.atGate, before.stage == gate, Self.waitsOnWords(item, in: workflow),
           let at = cycle.index(of: gate), let to = cycle.index(of: key), to > at
        {
            switch gateAcceptance(of: item, doc: doc, gate: gate, cycle: cycle) {
            case .silent:
                break
            case .notAccepted:
                throw TrackerRefusal.noAccept(
                    number, gate, phrase: acceptPhrase(item, doc: doc, workflow: workflow), kind: .release,
                    near: Self.epicNearAcceptance(
                        item, doc: doc, workflow: workflow, language: language(), by: names()) != nil)
            case let .accepted(entry, _):
                try acceptReleaseOnWords(item, file: file, text: text, doc: doc, gate: gate, by: by, words: entry)
                return try agentStage(
                    number: number, by: caller, stage: key, skip: skip, workflow: workflow, expecting: expecting,
                    rework: rework, outcome: outcome, tip: tip)
            }
        }
        // A stage the owner accepted before is passed over with a reason
        // (task 188), but not with a grave fix of its last round unchecked,
        // unless their leave to skip it, pressed or said, came since the fix
        // was unchecked (task 332).
        if isTask, let to = cycle.index(of: key) {
            let ahead = (before.stage.flatMap(cycle.index(of:)) ?? -1) + 1
            if ahead < to, let waiting = Self.uncheckedFix(doc, in: ahead..<to, cycle: cycle) {
                let since = Self.ownersSince(waiting.fix)
                let pressed = doc.entries.indices.contains { place in
                    place > since && doc.entries[place].author == "note"
                        && doc.entries[place].text.trimmingCharacters(in: .whitespacesAndNewlines)
                            == "stage \(waiting.stage) may be skipped, by owner"
                }
                var said = false
                if !pressed, ownerSkips[waiting.stage] != nil,
                    case let .accepted(_, accepted) = try ownersAcceptance(
                        by, task: item, doc: doc, gate: before.stage, cycle: cycle, after: since)
                {
                    said = accepted.skips.contains(waiting.stage)
                }
                guard ownerSkips[waiting.stage] != nil, pressed || said else {
                    throw fixUnreviewed(number, doc: doc, waiting, counts: counts, cycle: cycle, over: over)
                }
            }
        }
        let after = try Self.ruled(
            TrackerStageRules.move(
                from: from, to: key, skip: skip, mode: mode(of: item, doc), cycle: cycle,
                status: status, kind: kind, ownerSkips: Set(ownerSkips.keys)),
            number, kind: kind)
        if item.isRelease, key == cycle.last.id, before.stage != key {
            try requirePublishable(item, doc, accepted: after.accepted, cycle: cycle)
        }
        var notes: [TrackerNote] = []
        if let resumed, let answered {
            if doc.status == .review { notes.append(.reviewWithdrawn(by: by.name)) }
            notes.append(
                wordNote(number, doc: doc, stop: answered, gives: given, cycle: cycle, by: by, words: resumed))
            // Work goes on from the owner's word: the time before it waited.
            if doc.status == .review { clockStart[number] = clock() }
        }
        // A step onto a stage with limits is its next round (task 72): the
        // step onto the stage the task stands on too, which is otherwise
        // nothing. One past the limit is not taken: the task waits for the
        // owner instead, and the session hears why.
        var round: Int?
        // On a stage with findings (task 269) a round open goes on, and a
        // step onto the stage from another past its rounds begins none: the
        // session goes on with a small fix tested, or steps onto it again
        // for the owner to decide.
        let goesOn = limits.findings && counts[key]?.isOpen == true
        let next = TrackerStageLimits.rounds(counts[key], onIt: before.stage == key) + 1
        let mayBegin = TrackerStageLimits.mayBegin(round: next, count: counts[key], limit: limits)
        let beginsNone = limits.findings && before.stage != key && !mayBegin
        if isTask, !limits.isEmpty, !goesOn, !beginsNone, !resumesWork {
            guard mayBegin else {
                var stopped = doc
                let stop = TrackerStageOver(stage: key, reason: .rounds)
                stopped.set("status", TrackerStatus.review.rawValue)
                stopped.set("wait", String(doc.wait + 1))
                // The gate accepted on the way stays accepted: the owner's
                // "continue" alone lets the task on past the limit (task 231).
                if let gate = gateAhead, from.accepted == gate {
                    stopped.set("accepted", gate)
                    // With the stages its words let pass (the first review
                    // of task 231, finding 5).
                    stopped.acceptedSkips = cycle.order.filter { ownerSkips[$0] != nil }
                    if let passed, doc.accepted != gate {
                        notes.append(.stageAcceptedOnWord(gate, by: by.name, said: passed.words))
                    }
                } else {
                    stopped.dropAcceptance()
                }
                stopped.setOver(stop)
                foldClock(number, into: &counts)
                stopped.setStageCounts(counts, order: cycle.order)
                let allowed = (limits.rounds ?? 0) + (counts[key]?.extraRounds ?? 0)
                notes.append(.roundsReached(by: by.name, stage: key, allowed: allowed))
                var out = TrackerFormat.replacingHeader(in: text, with: stopped)
                for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
                try commit(out, file: file, folder: item.folder)
                keptBeforeRefusal = true
                throw TrackerRefusal.stageLimit(
                    number, key, .rounds, counted: next - 1, allowed: allowed,
                    accepted: gateAhead.flatMap { from.accepted == $0 ? $0 : nil },
                    fix: fixWaiting(number, doc: doc, at: key, counts: counts, cycle: cycle, over: stop))
            }
            // A task from before findings: the rounds it had are handed.
            if limits.findings, counts[key]?.reviewed == nil {
                counts[key, default: .zero].reviewed = next - 1
            }
            counts[key, default: .zero].rounds = next
            round = next
        }
        // A step on from a stage whose time ran out ends that stop: the
        // stage is done with (task 72).
        if let stop = over, stop.reason == .time, before.stage == stop.stage, key != stop.stage,
            !TrackerStageRules.isBack(from: before, to: key, cycle: cycle)
        {
            over = nil
            notes.append(.pastItsTime(stage: stop.stage))
        }
        var changed = doc
        Self.write(after, over: before, into: &changed)
        // The session's advice was on the handing over this step ends, on the
        // same stage too: a withdrawal (codex review of task 267, round 2).
        changed.advice = nil
        if isTask { writeStart(into: &changed, entering: key, before: before, tip: tip) }
        // The review the app runs is of the stage left.
        if isTask, before.stage != key {
            // Up to its stage the owner's stop holds; past it the review is
            // over.
            if let of = doc.reviewRun.flatMap({ cycle.index(of: $0.stage) }), let to = cycle.index(of: key), to <= of {
                changed.leaveReviewRun()
            } else {
                changed.dropReviewRun()
            }
        }
        if isTask {
            foldClock(number, into: &counts)
            // A task from before the limits leaving the stage it stood on
            // takes its first round there with it (the codex review of task
            // 72, round 2).
            if let left = before.stage, left != key, cycle.stage(left)?.limits.isEmpty == false,
                counts[left]?.rounds == nil
            {
                counts[left, default: .zero].rounds = 1
            }
            changed.setStageCounts(counts, order: cycle.order)
            changed.setOver(over)
            if resumed != nil { changed.set("status", TrackerStatus.working.rawValue) }
        }
        // The release's first step stops its gathering.
        let started = item.isRelease && doc.next
        if started { changed.header.removeAll { $0.key == "next" } }
        // A step back, or one to the stage the item waits on, is the way out
        // of a wait: review and at_gate go (the owner's word 2026-12-10).
        let withdraws = passed == nil && resumed == nil && released == nil && unreviewed == nil
            && (isTask ? doc.status == .review : before.atGate != nil)
        // Already there: only a missing mark is written, with no note, a new
        // round of a stage with limits with its note, and the wait withdrawn.
        if before.stage == key {
            if withdraws {
                if isTask { changed.set("status", TrackerStatus.working.rawValue) }
                // The owner asked for a change at the gate (task 269): the
                // session says so, as their words alone do not tell it
                // from an answer to a question. An epic's lead too: the
                // card of the stage counts the rework (codex review of task
                // 322, finding 13).
                let gate = rework && TrackerStageRules.isGate(key, in: cycle)
                notes.append(.reviewWithdrawn(by: by.name, forRework: gate))
            }
            if let outcomeNote { notes.append(outcomeNote) }
            if let round { notes.append(.round(round, stage: key, by: by.name)) }
            guard after != before || started || !notes.isEmpty || changed != doc else { return false }
            if started { notes.append(.nextStarted) }
            var out = TrackerFormat.replacingHeader(in: text, with: changed)
            for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
            try commit(out, file: file, folder: item.folder)
            return true
        }
        if let passed {
            // An epic's status comes from its tasks: it has none to set.
            if isTask { changed.set("status", TrackerStatus.working.rawValue) }
            if doc.accepted != passed.gate {
                notes.append(.stageAcceptedOnWord(passed.gate, by: by.name, said: passed.words))
            }
            notes += Self.lapse(&changed, .accepted(stage: passed.gate))
        } else if let gate = gateAhead, before.accepted == gate {
            // An acceptance kept at a stop goes on now (task 231): the
            // questions it lets go unanswered lapse with it (task 267).
            notes += Self.lapse(&changed, .accepted(stage: gate))
        }
        // The owner's word for the fix no round checked, kept in the feed: the
        // result asks for no round more (`TrackerFormat.uncheckedFix`).
        if let released, let unchecked, passed?.gate != unchecked.stage {
            changed.set("status", TrackerStatus.working.rawValue)
            notes.append(.stageAcceptedOnWord(unchecked.stage, by: by.name, said: released.entry))
        }
        // Nor is the round with no result theirs to hear of again.
        if let unreviewed, let openRound, passed?.gate != openRound {
            changed.set("status", TrackerStatus.working.rawValue)
            notes.append(.stageAcceptedOnWord(openRound, by: by.name, said: unreviewed.entry))
        }
        if withdraws {
            if isTask { changed.set("status", TrackerStatus.working.rawValue) }
            notes.append(.reviewWithdrawn(by: by.name))
        }
        if let outcomeNote { notes.append(outcomeNote) }
        let reason = (skip ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for skipped in after.skipped where !before.skipped.contains(skipped) {
            if let words = ownerSkips[skipped] {
                notes.append(.stageSkippedOnWord(skipped, by: by.name, said: words))
            } else if before.entered.contains(skipped), before.cleared.contains(skipped) {
                // The trial the owner accepted before (task 188).
                // The mark stands before the name: a name of the session's
                // own cannot make a plain skip read as this one.
                notes.append(.stageSkippedAsAccepted(skipped, by: by.name, reason: reason))
            } else {
                notes.append(.stageSkipped(skipped, by: by.name, reason: reason))
            }
        }
        // The documents of the gate a task leaves forward are recorded as
        // passed (task 388): as the owner accepted them, by words now or by
        // the press before (which recorded them then), or, in auto, as the
        // session names them stepping on, which the owner never accepted.
        if isTask, let left = before.stage, left != key, TrackerStageRules.isGate(left, in: cycle),
            !TrackerStageRules.isBack(from: before, to: key, cycle: cycle)
        {
            if mode(of: item, doc) == .auto {
                if files != nil {
                    try nameGateFiles(files, of: item, stage: left, in: &changed, by: by.name, notes: &notes)
                }
            }
            recordGateFiles(of: left, in: &changed, item: item, byOwner: passed != nil || doc.accepted == left)
        }
        notes.append(.stage(key, by: by.name))
        if started { notes.append(.nextStarted) }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
        return true
    }

    /// Refuses a way on from [stage] before its review is done with (task
    /// 390): a review the app runs under way, a design with no result since
    /// it was entered, a finding to offer with no offer made.
    private func requireReviewed(
        _ number: Int, _ doc: TrackerDocument, leaving stage: String, cycle: TrackerCycle?
    ) throws {
        if let run = doc.liveReviewRun, run.goes { throw TrackerRefusal.reviewGoing(number, run) }
        if stage == Self.designStage, !Self.designReviewed(doc) { throw TrackerRefusal.designUnreviewed(number) }
        if let owed = Self.findingsToOffer(doc, stage: stage, cycle: cycle) {
            throw TrackerRefusal.findingsUnoffered(number, round: owed.round, owed.findings)
        }
    }

    /// The stage whose last round of review left a critical or important
    /// defect fixed here that no round has checked (task 332), and that
    /// holds task [doc] on [stage] of [cycle] from going forward: [stage]
    /// itself, or the nearest one behind it whose fix is unchecked since the
    /// task last went past it ([lastPassed]), its result corrected then.
    /// One the task went past with the fix, before it had this rule or on
    /// the owner's word to skip the stage, holds nothing.
    static func uncheckedFix(
        _ doc: TrackerDocument, leaving stage: String?, cycle: TrackerCycle
    ) -> (stage: String, fix: TrackerUncheckedFix)? {
        guard let stage, let at = cycle.index(of: stage) else { return nil }
        if cycle.stages[at].limits.findings, let fix = TrackerFormat.uncheckedFix(in: doc, at: stage) {
            return (stage, fix)
        }
        return uncheckedFix(doc, in: 0..<at, cycle: cycle)
    }

    /// The last stage of [stages] of [cycle], none of which task [doc]
    /// stands on, whose fix is unchecked since the task last went past it.
    private static func uncheckedFix(
        _ doc: TrackerDocument, in stages: Range<Int>, cycle: TrackerCycle
    ) -> (stage: String, fix: TrackerUncheckedFix)? {
        for index in stages.reversed() where cycle.stages[index].limits.findings {
            let key = cycle.stages[index].id
            if let fix = TrackerFormat.uncheckedFix(in: doc, at: key), fix.since > lastPassed(doc, index, cycle: cycle) {
                return (key, fix)
            }
        }
        return nil
    }

    /// The place in [doc]'s feed of the last step that took the task past
    /// stage [index] of [cycle]: from it or from before it to one after it;
    /// -1 with none. A step back, and those the task makes among the stages
    /// after it, do not pass it. A stage the cycle no longer has counts as
    /// before the first when left, and as after the last when entered: what
    /// the task passed under another type or file holds nothing.
    static func lastPassed(_ doc: TrackerDocument, _ index: Int, cycle: TrackerCycle) -> Int {
        var passed = -1
        var at = -1
        for (place, entry) in doc.entries.enumerated() where entry.author == "note" {
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = arrivalNote.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                let key = Range(match.range(at: 1), in: text)
            else { continue }
            let to = cycle.index(of: String(text[key]))
            if at <= index, to ?? Int.max > index { passed = place }
            at = to ?? -1
        }
        return passed
    }

    /// The words that close task [doc] on the owner's approval while a grave
    /// fix no round has checked waits (task 332), [ownerApproval] having
    /// found one: their acceptance of the last stage has to come after the
    /// fix turned unchecked, as their words, which are returned, or as their
    /// Accept, nil. Nil with no such fix too; with the acceptance older, the
    /// refusal of a step past it.
    private func acceptedWithTheFix(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, cycle: TrackerCycle
    ) throws -> String? {
        guard let unchecked = Self.uncheckedFix(doc, leaving: doc.stage, cycle: cycle) else { return nil }
        let since = Self.ownersSince(unchecked.fix)
        if doc.accepted == cycle.last.id,
            doc.entries.indices.contains(where: { $0 > since && Self.acceptedStage(doc.entries[$0]) == cycle.last.id })
        {
            return nil
        }
        let handed = doc.entries.lastIndex { $0.author == "note" && $0.text.hasPrefix("ready for review by ") } ?? -1
        guard case let .accepted(words, _) = try ownersAcceptance(
            by, task: task, doc: doc, gate: doc.stage, cycle: cycle, after: Self.ownersSince(unchecked.fix, after: handed))
        else {
            throw fixUnreviewed(
                task.number, doc: doc, unchecked, counts: doc.stageCounts, cycle: cycle, over: doc.over)
        }
        return words
    }

    /// The place in the feed after which the owner's word or press answers
    /// grave fix [fix] no round has checked (task 332): after [place] and
    /// after the note since which the fix is unchecked. Their acceptance of
    /// the stage, their answer to a stop, their leave to skip the stage and
    /// their acceptance of the task are read after it, a press's note
    /// counts after it: what came before was said of another result.
    static func ownersSince(_ fix: TrackerUncheckedFix?, after place: Int = -1) -> Int {
        max(place, fix?.since ?? -1)
    }

    /// The refusal of task [number], [doc] its file, held by [unchecked]
    /// (task 332): what the session does next by the rounds [counts] and
    /// the stop [over] the change leaves.
    private func fixUnreviewed(
        _ number: Int, doc: TrackerDocument, _ unchecked: (stage: String, fix: TrackerUncheckedFix),
        counts: [String: TrackerStageCount], cycle: TrackerCycle, over: TrackerStageOver?
    ) -> TrackerRefusal {
        .fixUnreviewed(
            number, unchecked.stage, round: unchecked.fix.round,
            next: fixCheck(number, doc: doc, at: unchecked.stage, counts: counts, cycle: cycle, over: over))
    }

    /// What comes of the grave fix of stage [key] no round has checked, for
    /// a refusal at the stage's limit: nil when none waits there.
    private func fixWaiting(
        _ number: Int, doc: TrackerDocument, at key: String, counts: [String: TrackerStageCount],
        cycle: TrackerCycle?, over: TrackerStageOver?
    ) -> TrackerFixCheck? {
        guard let cycle, cycle.stage(key)?.limits.findings == true,
            TrackerFormat.uncheckedFix(in: doc, at: key) != nil
        else { return nil }
        return fixCheck(number, doc: doc, at: key, counts: counts, cycle: cycle, over: over)
    }

    /// What the session of task [number], [doc] its file, does about the
    /// grave fix of stage [key] no round has checked, by the rounds [counts]
    /// leaves and the stop [over] stands after the change: the one the
    /// owner's word answered is gone, a time run out they gave half an hour
    /// for no longer asks one.
    private func fixCheck(
        _ number: Int, doc: TrackerDocument, at key: String, counts: [String: TrackerStageCount],
        cycle: TrackerCycle, over: TrackerStageOver?
    ) -> TrackerFixCheck {
        guard doc.stage == key else { return .back }
        let timeOut = over == TrackerStageOver(stage: key, reason: .time)
        if Self.hasARound(counts[key], limits: cycle.stage(key)?.limits ?? .none) { return .round(timeOut: timeOut) }
        return .owner(
            goOn: TrackerAcceptance.continuePhrase(number: number, language: language()),
            letGo: TrackerAcceptance.phrase(
                number: number, gate: TrackerAcceptance.Gate(key, of: cycle, closing: true), language: language()),
            timeOut: timeOut)
    }

    /// Whether the stage a task stands on, [count] its count, has a round
    /// open or may begin one under [limits].
    static func hasARound(_ count: TrackerStageCount?, limits: TrackerStageLimit) -> Bool {
        count?.isOpen == true
            || TrackerStageLimits.mayBegin(
                round: TrackerStageLimits.rounds(count, onIt: true) + 1, count: count, limit: limits)
    }

    /// What the owner's go on at stop [stop] of [doc] gives its stage, pressed
    /// or said: what the stop asks ([TrackerStageLimits.goOn]), and at the
    /// session's call on a stage with no round left, whose grave fix no
    /// round has checked (task 332), a round past the limit: the task does
    /// not leave the stage without one. Not so at the time run out, where
    /// they gave half an hour by its name, nor on words said before the fix
    /// was theirs to know of ([knowing] false, `StopAnswer.knowsTheFix`):
    /// the next step onto the stage asks them for the round.
    ///
    /// So too where the task came back onto the stage from one after it
    /// since its last result (task 407): a grave defect found there, on the
    /// check, is one no result names. A call on the stage it never left
    /// since goes on with the work alone (task 288).
    static func given(
        _ doc: TrackerDocument, _ stop: TrackerStageOver, limits: TrackerStageLimit, cycle: TrackerCycle?,
        knowing: Bool = true
    ) -> TrackerOverReason {
        guard knowing, stop.reason == .stuck, limits.findings, doc.stage == stop.stage,
            !hasARound(doc.stageCounts[stop.stage], limits: limits),
            TrackerFormat.uncheckedFix(in: doc, at: stop.stage) != nil
                || cycle.map({ cameBack(doc, to: stop.stage, cycle: $0) }) == true
        else { return stop.reason }
        return .rounds
    }

    /// Whether task [doc] went on from stage [stage] of [cycle] to a stage
    /// after it since the stage's last result, and so came back to it
    /// (task 407). False with no result of the stage. A correction of a
    /// result, the owner's answer on the bar said later, is no new one (the
    /// first review of task 407, finding 1).
    static func cameBack(_ doc: TrackerDocument, to stage: String, cycle: TrackerCycle) -> Bool {
        guard let at = cycle.index(of: stage),
            let last = doc.entries.lastIndex(where: { entry in
                TrackerFormat.reviewResult(in: entry).map { $0.stage == stage && !$0.corrected } ?? false
            })
        else { return false }
        return lastPassed(doc, at, cycle: cycle) > last
    }

    /// Whether the session wrote the outcome of stage [stage] since the
    /// task last stepped onto it and has not opened it again since (task
    /// 322): handed over with its outcome, the stage needs none on the step
    /// on after the owner's acceptance.
    static func outcomeWritten(_ doc: TrackerDocument, stage: String) -> Bool {
        for entry in doc.entries.reversed() where entry.author == "note" {
            if let said = TrackerFormat.outcome(in: entry) { return said.stage == stage }
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("review withdrawn ") { return false }
            if stepNote.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return false }
            // The owner's go on, by a press or in words: the stage goes on,
            // and an outcome before it is of the work before it (codex
            // review of task 322, finding 7).
            if goOnNote.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return false }
        }
        return false
    }

    /// The note of a step onto a stage: `stage <k> by <name>`.
    private static let stepNote = try! NSRegularExpression(pattern: #"^stage \S+ by "#)
    /// The note of the task's coming onto a stage, by a step or by the
    /// owner's Return: `stage <k> by …`, `returned to stage <k> by owner`.
    private static let arrivalNote = try! NSRegularExpression(pattern: #"^(?:returned to )?stage (\S+) by "#)
    /// The note of the owner's go on at a stop (`answerStop`, `wordNote`):
    /// `stage <k> <what it gives> by <name>`.
    private static let goOnNote = try! NSRegularExpression(
        pattern: #"^stage \S+ (?:\#(TrackerGoOn.pattern)|limits anew|counted anew) by "#)

    /// `stageLimit`: the owner's answer to a stop at a stage's limit.
    private func answerStop(
        number: Int, stage key: String, since: Int, action: TrackerLimitAction, workflow: TrackerWorkflowChoice?
    ) throws {
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.stageStale(number) }
        let (file, text, doc) = try readHeader(of: item)
        if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
        guard doc.status == .working || doc.status == .review, let stop = doc.over, stop.stage == key,
            doc.wait == since, action != .stop || (stop.reason == .time && doc.status == .working)
        else { throw TrackerRefusal.stageStale(number) }
        let cycle = cycle(of: item, in: workflow)
        let limits = cycle?.stage(key)?.limits ?? .none
        let name = cycle?.stage(key)?.name ?? key
        var counts = doc.stageCounts
        var changed = doc
        let note: TrackerNote
        let said: String
        switch action {
        case .stop:
            changed.set("status", TrackerStatus.review.rawValue)
            note = .stoppedByOwner
            said = "stopped \(Self.label(item, doc)) at stage \"\(name)\", whose time ran out: stop what "
                + "runs and wait for their word."
        case .oneMore:
            let given = Self.given(doc, stop, limits: limits, cycle: cycle)
            counts[key] = TrackerStageLimits.goOn(
                counts[key], over: given, limit: limits,
                worked: workedSeconds(number, stage: key, counts: counts), more: moreTime)
            changed.setOver(nil)
            changed.set("status", TrackerStatus.working.rawValue)
            let more = goOnWords(given, limits: limits)
            note = .goesOn(stage: key, more)
            said = given == .stuck
                ? "let \(Self.label(item, doc)) go on at stage \"\(name)\": go on with it."
                : "gave stage \"\(name)\" of \(Self.label(item, doc)) \(more.words): go on with it."
        case .anew:
            let was = Self.countBefore(
                counts[key], worked: workedSeconds(number, stage: key, counts: counts),
                onIt: doc.stage == key, limits: limits)
            counts[key] = TrackerStageLimits.anew(
                over: stop.reason, findings: limits.findings, count: counts[key])
            changed.setOver(nil)
            changed.set("status", TrackerStatus.working.rawValue)
            note = .limitsAnew(stage: key, was: was)
            said = "counted stage \"\(name)\" of \(Self.label(item, doc)) anew: go on with it."
        }
        foldClock(number, into: &counts, dropping: action == .anew ? key : nil)
        // Work goes on from the owner's answer: the time before it waited.
        if doc.status != .working, changed.status == .working { clockStart[number] = clock() }
        changed.setStageCounts(counts, order: cycle?.order ?? [])
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        out = TrackerFormat.appending(entry(note: note), to: out)
        let told = event(number, session: live(doc.held), text: "Saqlume: the owner " + said, out: &out)
        try commit(out, file: file, folder: item.folder)
        lastEvents = [told]
    }

    /// The seconds of work on [stage] the clock counted for task [number]
    /// and has not written yet.
    private func pendingSeconds(_ number: Int, stage: String) -> Int {
        guard let pending = clockPending[number], pending.stage == stage else { return 0 }
        return Int(pending.seconds)
    }

    /// The seconds task [number] worked on [stage] by [counts], those the
    /// clock has not written yet in.
    private func workedSeconds(_ number: Int, stage: String, counts: [String: TrackerStageCount]) -> Int {
        (counts[stage]?.worked ?? 0) + pendingSeconds(number, stage: stage)
    }

    /// The tasks of the index by number, epics, releases and twins aside.
    private var clockTasks: [Int: TrackerItem] {
        Dictionary(
            current.items.filter { !$0.isEpic && !$0.isRelease && !$0.duplicate }.map { ($0.number, $0) },
            uniquingKeysWith: { one, _ in one })
    }

    /// A tick of the stages' clocks in memory (task 72): each task at work
    /// on a stage with a time limit, its holder busy, counts the time since
    /// the last tick. Reads the index the desk has, no file: the helper
    /// ticks every desk each minute, and a desk with nothing due is not
    /// scanned (the design's «Проверка времени», the codex review of task
    /// 72, finding 7). Whether a write is due: a time run out, a stage or
    /// work left, or the counted time old enough; `stageClock` writes it.
    /// [processes] are the roots of the sessions running now, each with
    /// whether it is busy: a holder of one of them is busy by its process,
    /// whatever another process under its id does (`heldBy`, task 179); a
    /// holder of none, or of a process gone, by its id among [busy].
    func countStageClocks(
        busy: Set<String>, processes: [ProcessIdentity: Bool] = [:], workflow: TrackerWorkflowChoice?
    ) -> Bool {
        let now = clock()
        let step = clockTick.map { last -> TimeInterval in
            let gap = max(now.timeIntervalSince(last), 0)
            return gap > Self.longestTick ? 0 : gap
        } ?? 0
        clockTick = now
        let busy = Set(busy.map { $0.lowercased() })
        let tasks = clockTasks
        for item in tasks.values.sorted(by: { $0.number < $1.number }) {
            // A review the app runs for it keeps its holder at work (task 390).
            guard item.status == .working, item.closed == nil, let stage = item.stage,
                let session = item.session,
                item.reviewRun?.goes == true
                    || item.held?.process.flatMap({ processes[$0] }) ?? busy.contains(session.lowercased()),
                let cycle = cycle(of: item, in: workflow), cycle.stage(stage)?.limits.seconds != nil
            else { continue }
            // A stage left: its seconds stay to be written, the new stage's
            // count begins on the next tick.
            if let pending = clockPending[item.number], pending.stage != stage { continue }
            // The first stretch began a step ago: its seconds count toward
            // the ten minutes too.
            let counted = clockStart.removeValue(forKey: item.number).map {
                min(step, max(now.timeIntervalSince($0), 0))
            } ?? step
            var pending = clockPending[item.number] ?? (stage: stage, seconds: 0, since: now - counted)
            pending.seconds += counted
            clockPending[item.number] = pending
        }
        return clockPending.keys.contains { number in
            guard let pending = clockPending[number], let item = tasks[number],
                let cycle = cycle(of: item, in: workflow)
            else { return true }
            return clockDue(item, pending: pending, cycle: cycle, now: now)
        }
    }

    /// Whether the clock's count of [item] is to be written now, by the
    /// index: off its stage or off work, its time run out, or old enough.
    private func clockDue(
        _ item: TrackerItem, pending: (stage: String, seconds: Double, since: Date), cycle: TrackerCycle, now: Date
    ) -> Bool {
        guard item.status == .working, item.closed == nil, item.stage == pending.stage else { return true }
        if now.timeIntervalSince(pending.since) >= Self.clockFlush { return true }
        // A stop for the time of another stage, the one a step back was
        // refused at: the index holds that stage's count, not this one's,
        // so the header says whether this stage's time ran out too (the
        // codex review of task 72, round 2).
        if let over = item.limits?.over, over == TrackerOverReason.time.rawValue,
            item.limits?.stage != pending.stage
        {
            return true
        }
        guard item.limits?.over == nil, let limits = cycle.stage(pending.stage)?.limits else { return false }
        let count = item.limits?.stage == pending.stage ? item.limits : nil
        let worked = (count?.worked ?? 0) + Int(pending.seconds)
        let added = TrackerStageCount(
            rounds: nil, worked: 0, extraRounds: count?.extraRounds ?? 0, extraSeconds: count?.extraSeconds ?? 0)
        return TrackerStageLimits.timeIsOut(worked: worked, count: added, limit: limits)
    }

    /// `stageClock`: a tick of the stages' clocks (task 72), and what is due
    /// written.
    private func stageClock(
        busy: Set<String>, processes: [ProcessIdentity: Bool], workflow: TrackerWorkflowChoice?
    ) throws -> Bool {
        _ = countStageClocks(busy: busy, processes: processes, workflow: workflow)
        let now = clock()
        let tasks = clockTasks
        var events: [TrackerStageEvent] = []
        var wrote = false
        // Write what is due: a time run out, a stage or work left, or the
        // counted time old enough.
        for number in clockPending.keys.sorted() {
            guard let item = tasks[number], item.closed == nil,
                ![TrackerStatus.done, .dropped].contains(item.status),
                let cycle = cycle(of: item, in: workflow)
            else {
                clockPending[number] = nil
                continue
            }
            wrote = try flushClock(item, cycle: cycle, now: now, events: &events) || wrote
        }
        lastEvents = events
        return wrote
    }

    /// Writes the clock's count of [item] when it is due, and stops the task
    /// for time when its time ran out. Whether it wrote.
    private func flushClock(
        _ item: TrackerItem, cycle: TrackerCycle, now: Date, events: inout [TrackerStageEvent]
    ) throws -> Bool {
        guard let pending = clockPending[item.number],
            clockDue(item, pending: pending, cycle: cycle, now: now)
        else { return false }
        let (file, text, doc) = try readHeader(of: item)
        var counts = doc.stageCounts
        let worked = (counts[pending.stage]?.worked ?? 0) + Int(pending.seconds)
        let onIt = doc.status == .working && doc.stage == pending.stage
        // A stop for another stage's time leaves this stage's own to run out.
        let unstopped = doc.over.map { $0.reason == .time && $0.stage != pending.stage } ?? true
        if onIt, unstopped, let limits = cycle.stage(pending.stage)?.limits,
            TrackerStageLimits.timeIsOut(worked: worked, count: counts[pending.stage], limit: limits)
        {
            // The gate's acceptance pressed on it stays through its own time
            // running out (the second review of task 231, finding 2).
            let kept = doc.accepted == pending.stage ? (pending.stage, nil as TrackerNote?, doc.acceptedSkips) : nil
            events += try stopForTime(
                item, file: file, text: text, doc: doc, stage: pending.stage, worked: worked, cycle: cycle,
                kept: kept)
            return true
        }
        guard !onIt || now.timeIntervalSince(pending.since) >= Self.clockFlush else { return false }
        clockPending[item.number] = nil
        guard Int(pending.seconds) > 0 else { return false }
        counts[pending.stage, default: .zero].worked = worked
        var changed = doc
        changed.setStageCounts(counts, order: cycle.order)
        try commit(TrackerFormat.replacingHeader(in: text, with: changed), file: file, folder: item.folder)
        return true
    }

    /// What the owner's go on gives at a stop for [reason] (task 288), the
    /// words of its note: as the first item of their Continue says it.
    func goOnWords(_ reason: TrackerOverReason, limits: TrackerStageLimit) -> TrackerGoOn {
        reason == .stuck ? .goesOn : reason == .time || limits.rounds == nil ? .moreTime(minutes: moreTime / 60) : .oneRound
    }

    /// What the owner's go on adds to a stage's time, in seconds.
    private var moreTime: Int { tuned()[.moreTime] * 60 }

    /// What the notes of the owner's go on in words say after the stage's
    /// key, [goOnWords] and, in task files from before task 288, «counted
    /// anew»: [resumedOnGate] reads them.
    /// The owner's answer pressed in the window.
    static let pressedAnswer = " (?:\(TrackerGoOn.pattern)|limits anew) by owner"
    static let wordAnswer = "^(?:\(TrackerGoOn.pattern)|counted anew) by "

    /// The note of the owner's «continue» answering stop [stop] (task 288):
    /// what it gives, [given], as their Continue does, and the count before
    /// it, but at the session's call, which changes no count.
    private func wordNote(
        _ number: Int, doc: TrackerDocument, stop: TrackerStageOver, gives given: TrackerOverReason,
        cycle: TrackerCycle, by: TrackerAgent, words: String
    ) -> TrackerNote {
        let stage = stop.stage
        let limits = cycle.stage(stage)?.limits ?? .none
        let was = given == .stuck ? "" : Self.countBefore(
            doc.stageCounts[stage], worked: workedSeconds(number, stage: stage, counts: doc.stageCounts),
            onIt: doc.stage == stage, limits: limits)
        return .goesOnOnWord(
            stage: stage, goOnWords(given, limits: limits), by: by.name, was: was, said: words)
    }

    /// Stops task [item] for time on [stage], [worked] seconds of work
    /// counted (task 72): it stays at work, a new wait begins, the feed says
    /// so and the live holder hears to finish what runs and begin nothing
    /// new. The events, which the caller gives `lastEvents`.
    @discardableResult
    private func stopForTime(
        _ item: TrackerItem, file: String, text: String, doc: TrackerDocument, stage: String, worked: Int,
        cycle: TrackerCycle, taken: (counts: [String: TrackerStageCount], dropping: String?, note: TrackerNote)? = nil,
        kept: (gate: String, note: TrackerNote?, skips: [String])? = nil
    ) throws -> [TrackerStageEvent] {
        // The seconds of another stage, the one the task stands on when the
        // step back to [stage] is refused, are written (the codex review of
        // task 72, round 2); [worked] holds those of [stage]. The owner's
        // word taken on the way keeps what it gave its stage (task 288).
        var counts = taken?.counts ?? doc.stageCounts
        foldClock(item.number, into: &counts, dropping: taken?.dropping)
        counts[stage, default: .zero].worked = worked
        var changed = doc
        changed.setStageCounts(counts, order: cycle.order)
        changed.setOver(TrackerStageOver(stage: stage, reason: .time))
        changed.set("wait", String(doc.wait + 1))
        // A gate [kept] accepted on the way stays so (task 231).
        if let kept {
            changed.set("accepted", kept.gate)
            changed.acceptedSkips = kept.skips
        } else {
            changed.dropAcceptance()
        }
        let limits = cycle.stage(stage)?.limits ?? .none
        let allowed = (limits.seconds ?? 0) + (counts[stage]?.extraSeconds ?? 0)
        let spent = TrackerStageLimit.duration(allowed)
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        if let taken { out = TrackerFormat.appending(entry(note: taken.note), to: out) }
        if let note = kept?.note { out = TrackerFormat.appending(entry(note: note), to: out) }
        out = TrackerFormat.appending(
            entry(note: .timeReached(stage: stage, limit: allowed)), to: out)
        let name = cycle.stage(stage)?.name ?? stage
        let waiting = limits.findings && TrackerFormat.uncheckedFix(in: doc, at: stage) != nil
        let head =
            "Saqlume: the time of stage \"\(name)\" of \(Self.label(item, doc)) ran out (\(spent)). "
            + "Finish what runs — a review, a run, a check — and interrupt or reset nothing. Start no "
            + "new round of the stage: the owner decides whether to stop or go on. "
            + (waiting
                ? "Going on to the next stage waits for a round clean of critical and important defects."
                : "Going on to the next stage is open.")
        let told = event(item.number, session: live(doc.held), text: head, out: &out)
        try commit(out, file: file, folder: item.folder)
        lastEvents.append(told)
        return [told]
    }

    /// The owner's answer to the stop [doc] has (tasks 72, 170 and 231):
    /// their entries since the stop's note, the handing over after it or
    /// their Stop, read back from the last for as long as each tells the
    /// task to go on (`TrackerAcceptance.continues`) or accepts [gate] of
    /// [cycle] the task stands on, or both. The two words count so in
    /// either order, in two entries or in one; an entry that is neither
    /// ends the answer and takes back what came before it. The entries
    /// count as for an acceptance ([ownersEntries]): in the task's feed and
    /// its epic's, for the task they name, or, naming none, the one they
    /// were said to (the codex review of task 170, findings 2 and 3).
    ///
    /// With [unchecked] a grave fix of [gate]'s own last round, an
    /// acceptance said before that fix was unchecked accepts nothing (task
    /// 332): it would be read of a defect the owner had not heard of.
    private func stopAnswer(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, gate: String?, cycle: TrackerCycle,
        unchecked: (stage: String, fix: TrackerUncheckedFix)? = nil
    ) throws -> StopAnswer {
        var answer = StopAnswer()
        guard let stop = doc.over, try mayClose(by, task: task, doc: doc) else { return answer }
        // From the start of the stop: a handing over again with no reason
        // starts no new one, and the answer said to it stays (the second
        // review of task 231, finding 1).
        // A stop for rounds writes no note: the first handing over with no
        // reason since the session's last step starts it.
        let notes = doc.entries.indices.filter { doc.entries[$0].author == "note" }
        func text(_ index: Int) -> String { doc.entries[index].text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let starts = notes.last { index in
            let text = text(index)
            return (text.hasPrefix("ready for review by ") && text.contains(": "))
                || text.hasPrefix("stage \(stop.stage) time limit ")
                || text.hasPrefix(Self.ownersStopNote)
        }
        let stepped = notes.last { index in
            let text = text(index)
            return (text.hasPrefix("stage ") && text.contains(" by ") && !text.contains(" by owner")
                && !text.contains(" accepted by "))
                || text.hasPrefix("returned to stage ")
        }
        let bare = notes.first { index in
            index > max(starts ?? -1, stepped ?? -1) && text(index).hasPrefix("ready for review by ")
        }
        let started = starts.flatMap { start in (stepped ?? -1) < start ? start : nil }
        guard let since = started ?? bare ?? starts else { return answer }
        // An acceptance from before the task was set to wait on others is of
        // work the owner is shown again after it: the stop stays, the
        // acceptance does not (the codex review of task 668's design,
        // finding 2).
        let floor = Self.ownersSince(gate.flatMap { gate in unchecked.flatMap { $0.stage == gate ? $0.fix : nil } })
        answer = try readStopAnswer(by, task: task, doc: doc, after: since, gate: gate, cycle: cycle)
        if answer.accepted != nil {
            answer.accepted = try readStopAnswer(
                by, task: task, doc: doc, after: max(since, floor), gate: gate, cycle: cycle, accepting: true
            ).accepted
        }
        if answer.goesOn != nil, let fix = TrackerFormat.uncheckedFix(in: doc, at: stop.stage), fix.since > since {
            answer.knowsTheFix = try readStopAnswer(
                by, task: task, doc: doc, after: fix.since, gate: gate, cycle: cycle
            ).goesOn != nil
        }
        // The gate's own time run out after the owner's Continue on it: their
        // acceptance since the handing over they answered counts, as before
        // the clock stopped it (task 231, Б1, and its second review, finding
        // 2), the task at work then. Their "continue" then answered that
        // call, not this stop (the third review of task 231, findings 1 and 2).
        if answer.accepted == nil, stop.reason == .time, let gate, stop.stage == gate, doc.stage == gate,
            let timed = notes.last(where: { text($0).hasPrefix("stage \(gate) time limit ") })
        {
            var before = doc
            before.entries = Array(doc.entries[..<timed])
            before.setOver(nil)
            before.set("status", TrackerStatus.working.rawValue)
            if let handed = Self.resumedOnGate(before, gate) {
                answer.accepted = try readStopAnswer(
                    by, task: task, doc: doc, after: max(handed, floor), gate: gate, cycle: cycle, accepting: true
                ).accepted
            }
        }
        return answer
    }

    /// The owner's answer [stopAnswer] reads in the feed of [doc] after
    /// entry [since].
    private func readStopAnswer(
        _ by: TrackerAgent, task: TrackerItem, doc: TrackerDocument, after since: Int, gate: String?,
        cycle: TrackerCycle, accepting: Bool = false
    ) throws -> StopAnswer {
        var answer = StopAnswer()
        var (own, epic) = try ownersEntries(
            task: task, doc: doc, after: since, by: by, strict: true, accepting: accepting)
        let language = language()
        let names = names()
        let at = gate.map { TrackerAcceptance.Gate($0, of: cycle, closing: true) }
        let ahead = gate.flatMap(cycle.index(of:)).map { Array(cycle.stages[($0 + 1)...]) } ?? []
        while true {
            let last = lastOfTheOwners(own, epic)
            guard !last.isEmpty, !last.contains(where: \.doubtful) else { break }
            let read = at.map { at in
                last.map { TrackerAcceptance.parse($0.words, language: language, gate: at, ahead: ahead, by: names) }
            } ?? []
            // Its word of going on last on a line, or beside the acceptance
            // either way round (the first review of task 231, finding 6).
            let goesOn = last.indices.allSatisfy { index in
                TrackerAcceptance.continues(last[index].words, language: language, by: names)
                    || (index < read.count && read[index]?.goesOn == true)
            }
            let accepts = read.first.flatMap { $0 }.flatMap { first in read.allSatisfy { $0 == first } ? first : nil }
            guard goesOn || accepts != nil else { break }
            if goesOn, answer.goesOn == nil { answer.goesOn = Self.oneLine(last[0].words) }
            if let accepts, answer.accepted == nil {
                answer.accepted = (Self.oneLine(last[0].whole ?? last[0].words), accepts)
            }
            for entry in last {
                if own.last == entry { own.removeLast() } else if epic.last == entry { epic.removeLast() }
            }
        }
        return answer
    }

    /// The owner's answer to a stop ([stopAnswer]): the entry that goes on,
    /// on one line, whether one said since a grave fix of the stopped stage
    /// is unchecked does (task 332), and the one that accepts the gate, with
    /// what it accepts.
    private struct StopAnswer {
        var goesOn: String?
        var knowsTheFix = true
        var accepted: (entry: String, accepted: TrackerAcceptance.Accepted)?
    }

    /// Whether the owner's acceptance of the gate task [item] stands on
    /// answers its stop as well (task 231): the session's call on that gate,
    /// or the gate's time run out. A task stopped so is the owner's to
    /// accept or to let go on: the session names both phrases. On the last
    /// stage too: there the acceptance closes the task, which the stop does
    /// not hold (task 413).
    static func acceptanceAnswersStop(_ item: TrackerItem, in workflow: TrackerWorkflowChoice) -> Bool {
        guard !item.isEpic, !item.isRelease, let limits = item.limits, let over = limits.over,
              over != TrackerOverReason.rounds.rawValue, let stage = item.stage, limits.stage == stage,
              let cycle = cycle(of: item, in: workflow)
        else { return false }
        return TrackerStageRules.isGate(stage, in: cycle)
    }

    /// Whether task [item], at work with a `resumedWait`, stands on a gate
    /// before its last stage: the owner's acceptance of it is open there
    /// after their Continue (task 231, Б1), by press or by words.
    static func acceptanceOpenAfterContinue(_ item: TrackerItem, in workflow: TrackerWorkflowChoice) -> Bool {
        guard !item.isEpic, !item.isRelease, item.resumedWait != nil, let stage = item.stage,
              let cycle = cycle(of: item, in: workflow)
        else { return false }
        return TrackerStageRules.isGate(stage, in: cycle) && stage != cycle.last.id
    }

    /// The note of gate [gate] accepted on the owner's [words].
    /// The handing over of [doc] at work on gate [gate] that the owner's
    /// Continue answered, after the session's call or the gate's time
    /// (task 231, Б1): their words since it accept the gate as on review,
    /// those said before the press too (requirement 4), while no step,
    /// handing over or other note of the task came after the press.
    static func resumedOnGate(_ doc: TrackerDocument, _ gate: String) -> Int? {
        guard doc.status == .working, doc.over == nil, doc.stage == gate else { return nil }
        guard let at = doc.entries.lastIndex(where: { isStepOfTheTask($0) || isHandingOver($0) }) else { return nil }
        let text = doc.entries[at].text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The answer to a stop of the gate's own, or of the stage ahead the
        // step met (the first review of task 231, finding 2).
        // The owner's «continue» in words is the button's answer too: the
        // session's step on it notes what it gave the stage of the stop on
        // their word, the gate's own or the one ahead ([wordNote], task 288;
        // «counted anew» in a task file from before it; the comparison of
        // reviewers, N3, and the review of task 291, round 1, finding 2).
        let pressed = text.range(of: pressedAnswer, options: .regularExpression) != nil
        // What follows the stage's key: «stage review one more round by …».
        let afterKey = text.split(separator: " ", maxSplits: 2).dropFirst(2).first ?? ""
        let said = text.contains(" on the owner's word")
            && afterKey.range(of: wordAnswer, options: .regularExpression) != nil
        guard text.hasPrefix("stage "), pressed || said else { return nil }
        // The handing over of this visit to the gate: one before the task
        // last stepped onto it does not count (the first review of task 231,
        // finding 1).
        let entered = doc.entries[..<at].lastIndex { entry in
            let line = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return entry.author == "note"
                && (line.hasPrefix("stage \(gate) by ") || line.hasPrefix("returned to stage \(gate) "))
        }
        guard let handed = doc.entries[..<at].lastIndex(where: isHandingOver), handed > entered ?? -1
        else { return nil }
        // One the owner's answer made stale is over (task 435): a stop met
        // after it, and Continue, do not bring it back.
        guard !doc.entries[handed..<at].contains(where: isStaleHandover) else { return nil }
        // Nor does one from before the task was set to wait on others: it is
        // handed over again (the codex review of task 668, finding 1).
        if let waited = doc.waited, waited.place >= handed { return nil }
        return handed
    }

    /// The wait of [doc] while [resumedOnGate] holds on the stage it stands
    /// on: the row's `resumedWait`, the wait an Accept stage pressed there
    /// names. Whether that stage is a gate the cycle tells, not the doc.
    static func resumedWait(_ doc: TrackerDocument) -> Int? {
        guard let stage = doc.stage, resumedOnGate(doc, stage) != nil else { return nil }
        return doc.wait
    }

    /// The owner's words of the last acceptance of [gate] the feed of [doc]
    /// noted, when words accepted it rather than their press.
    static func lastAcceptedWords(_ doc: TrackerDocument, _ gate: String) -> String? {
        let prefix = "stage \(gate) accepted by "
        guard let note = doc.entries.last(where: {
            $0.author == "note" && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(prefix)
        }) else { return nil }
        let line = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = line.range(of: " on the owner's word: ") else { return nil }
        return String(line[range.upperBound...])
    }

    /// The note of the owner's Stop at a stage's time.
    static let ownersStopNote = "stopped at the stage limit by owner"

    /// Whether stop [stop] of [doc] for time waits for the owner's word: their
    /// Stop, or the session's call (`ready for review by …`, the codex review
    /// of task 72, round 3), stands after the note of the time running out.
    /// A task let go and taken again keeps waiting for their word then.
    static func heldForOwner(_ doc: TrackerDocument, _ stop: TrackerStageOver) -> Bool {
        guard stop.reason == .time else { return false }
        let notes = doc.entries.enumerated().filter { $0.element.author == "note" }
        guard let pressed = notes.last(where: {
            $0.element.text.hasPrefix(ownersStopNote) || $0.element.text.hasPrefix("ready for review by ")
        })?.offset
        else { return false }
        let ran = notes.last(where: { $0.element.text.hasPrefix("stage \(stop.stage) time limit ") })?.offset ?? -1
        return pressed > ran
    }

    /// The clock's seconds of task [number] not yet written, into
    /// [counts], and forgotten: a step, a handing over, the owner's answer
    /// or return writes them with its own change (the design's Д1-б, the
    /// codex review of task 72, finding 4). The seconds of stage
    /// [dropping], which the change counts anew, go.
    func foldClock(
        _ number: Int, into counts: inout [String: TrackerStageCount], dropping: String? = nil
    ) {
        guard let pending = clockPending.removeValue(forKey: number), pending.stage != dropping,
            Int(pending.seconds) > 0
        else { return }
        counts[pending.stage, default: .zero].worked += Int(pending.seconds)
    }

    /// What a stage counted before the owner's "Anew" or «continue», for its
    /// note: the rounds it is in or had and the time it worked, each with
    /// the limit it had.
    static func countBefore(
        _ count: TrackerStageCount?, worked: Int, onIt: Bool, limits: TrackerStageLimit
    ) -> String {
        [
            limits.rounds.map {
                "\(TrackerStageLimits.rounds(count, onIt: onIt)) of \($0 + (count?.extraRounds ?? 0)) rounds"
            },
            limits.seconds.map {
                "\(TrackerStageLimit.duration(worked)) of \(TrackerStageLimit.duration($0 + (count?.extraSeconds ?? 0)))"
            },
        ].compactMap { $0 }.joined(separator: ", ")
    }

    /// The refusal of a step while the task waits at stop [stop], with the
    /// counts the message names.
    private func stopRefusal(
        _ number: Int, _ stop: TrackerStageOver, counts: [String: TrackerStageCount],
        workflow: TrackerWorkflowChoice, doc: TrackerDocument, accepted: String? = nil,
        acceptPhrase: String? = nil
    ) -> TrackerRefusal {
        let cycle = Self.cycle(of: .task, type: doc.taskType, in: workflow)
        let limits = cycle?.stage(stop.stage)?.limits
        let count = counts[stop.stage]
        return TrackerRefusal.stageLimit(
            number, stop.stage, stop.reason,
            counted: limits?.rounds == nil ? count?.rounds
                : TrackerStageLimits.rounds(count, onIt: doc.stage == stop.stage),
            allowed: limits?.rounds.map { $0 + (count?.extraRounds ?? 0) }, accepted: accepted,
            acceptPhrase: acceptPhrase,
            fix: fixWaiting(number, doc: doc, at: stop.stage, counts: counts, cycle: cycle, over: stop))
    }

    /// The owner's "Accept stage": only while the item still waits at gate
    /// [key] in the wait numbered [since], else `stageStale` with nothing
    /// written and nobody told (the model's Accept). At an intermediate
    /// gate the task goes on working, the epic leaves the gate, and the
    /// holder hears to go on. On a task's last stage it is the owner's word:
    /// the holder, or the epic's lead, closes it and hears what to clean up
    /// in the answer; with neither, the task closes now. Pressed there again
    /// while the holder lives, it is stale: the word is said already; with
    /// only the lead live, the lead hears it, with no second note. On
    /// an epic's last stage, its summary, it is the owner's verdict too
    /// (task 233, the owner's word 2026-12-14): the live lead hears to
    /// close the epic with set_task done (`epicVerdict`), whose answer says
    /// what to clean up (task 358); with none, the epic closes now as at the owner's
    /// close (`setStatus`), its tasks on review with it, and one with a task
    /// not finished refuses the press, writing nothing.
    ///
    /// A release waits at its gates as an epic does, while releases are on
    /// and it is open. At its gate before the last stage the owner accepts
    /// the composition the window showed, [composition]: another set than
    /// the tasks naming the release now, or none, is stale; a task of it not
    /// done refuses it (`releaseUnfinished`). The desk writes it as the
    /// section `## Composition` (`TrackerComposition`), which the step onto
    /// the last stage and the closing check (the design's «Приёмка держит
    /// состав»).
    private func acceptStage(
        number: Int, stage key: String, since: Int, composition: [Int]?, workflow: TrackerWorkflowChoice?,
        skip: String? = nil
    ) throws -> Bool {
        let item = try item(number)
        if item.isRelease { try requireLiveRelease(item, workflow) }
        let isTask = !item.isEpic && !item.isRelease
        let (file, text, doc) = try readHeader(of: item)
        let stages = TrackerStageRules.state(of: doc)
        let waits = isTask ? doc.status == .review : stages.atGate == key
        // A task the owner let go on at its own gate with Continue, the
        // session's call answered, still waits for their acceptance of the
        // gate there (task 231, Б1, and its first review, finding 8).
        let resumedOnIt = isTask && Self.resumedOnGate(doc, key) != nil
        if isTask, cycle(of: item, in: workflow) == nil {
            throw Self.typeUnknown(number, type: item.type, in: workflow ?? Self.standardWorkflow)
        }
        // A task waiting on a stage its cycle lacks (its type took the stage
        // out, task 104, or the file changed) is accepted as at an
        // intermediate gate: the last stage is in every cycle. Refused, the
        // wait would keep its button and never end (the model's
        // AcceptEndsTheWait).
        guard let cycle = cycle(of: item, in: workflow), stages.stage == key,
              waits || (resumedOnIt && TrackerStageRules.isGate(key, in: cycle) && key != cycle.last.id),
              (doc.waitSince ?? (resumedOnIt ? doc.wait : nil)) == since
        else { throw TrackerRefusal.stageStale(number) }
        let index = cycle.index(of: key)
        guard index != nil || isTask else { throw TrackerRefusal.stageStale(number) }
        // The stage the owner lets pass is the next one, as the window
        // named it on the button.
        if let skip {
            guard !item.isRelease, let index, cycle.skippable(after: index)?.id == skip
            else { throw TrackerRefusal.stageStale(number) }
        }
        try Self.requireNoOpenQuestions(number, doc)
        // The composition the owner accepts, at a release's gate before
        // publishing.
        var accepted: [TrackerComposition.Line]?
        // A handing over a change of the composition staled holds no more
        // for the press than for the words (task 419, the first review's
        // finding 2), at any gate of the release (task 443, the first
        // review's finding 2): the lead hands it over again with what it
        // holds now.
        if item.isRelease, Self.releaseHanding(in: doc, at: key)?.stale == true {
            throw TrackerRefusal.stageStale(number)
        }
        if item.isRelease, let index, TrackerStageRules.publishes(index, cycle: cycle, kind: .release) {
            let members = releaseTasks(number)
            guard let composition, Set(composition) == Set(members.map(\.number)) else {
                throw TrackerRefusal.stageStale(number)
            }
            let unfinished = members.filter { !$0.done }.map(\.number)
            guard unfinished.isEmpty else { throw TrackerRefusal.releaseUnfinished(number, unfinished) }
            accepted = members.map { TrackerComposition.Line(number: $0.number, commit: nil, title: $0.title) }
        }
        let last = key == cycle.last.id
        let lastOfTask = last && isTask
        // The live holder, else the epic's live lead: a gone one cleans up
        // nothing, and the task closes now.
        let recipient = live(doc.held) ?? live(epicDoc(of: item)?.held)
        let closes = lastOfTask && recipient == nil
        // An epic accepted on its summary with no live lead closes now
        // (task 233): refused as the owner's close is, before a line goes in.
        let closesEpic = last && item.isEpic && recipient == nil
        if closesEpic {
            let open = unfinishedTasks(of: number)
            if open > 0 { throw TrackerRefusal.epicNotFinished(number, open) }
            try requireNoOpenOffers(item)
            try requireWritableArchive()
        }
        // Accepted already in this wait: while the session told of it lives
        // (`heard`; before the key, the holder), the word is with it and the
        // press is stale. With it gone, the one left may never have heard
        // it: it hears it now, and the feed keeps the one acceptance.
        let again = lastOfTask && stages.accepted == key
        if again, heardLive(doc.heardHeld) ?? (live(doc.held) != nil) { throw TrackerRefusal.stageStale(number) }
        // Accept of the offers model: with no live session the desk closes
        // the task, once every offer is decided (task 167). With one, the
        // press is the owner's word, and the session's done asks.
        if closes { try requireNoOpenOffers(item) }
        if closes { try requireWritableArchive() }
        var changed = doc
        changed.set("accepted", key)
        changed.acceptedSkips = skip.map { [$0] } ?? []
        // The documents the gate named, as the owner accepted them (task 388).
        if isTask, !last { recordGateFiles(of: key, in: &changed, item: item, byOwner: true) }
        // Accepted, the advice is answered: a second «Accept» after the
        // session that heard it went offers none (codex review of task 267,
        // round 2).
        changed.advice = nil
        let lapsed = Self.lapse(&changed, lastOfTask || closesEpic ? .closed : .accepted(stage: key))
        // The owner's acceptance answers a stop at the gate too (task 72):
        // the session that called them goes on.
        if isTask { changed.setOver(nil) }
        if !isTask {
            changed.header.removeAll { $0.key == "at_gate" }
        } else if !last {
            changed.set("status", TrackerStatus.working.rawValue)
        } else if closes {
            changed.set("status", TrackerStatus.done.rawValue)
            changed.set("closed", Self.stamp(clock(), zone: writingZone))
            // Closed, it goes into the archive, where nobody holds it: the
            // holder gone stays as `held_by` (task 182).
            changed.closeHold(heldBy: doc.session, order: nextCloseOrder())
            changed.header.removeAll { ["heard", "heard_process"].contains($0.key) }
        }
        // Who hears the word on a task's last stage: while it lives, a
        // second Accept is stale, and the window says accepted.
        if lastOfTask, let recipient { changed.setHeard(recipient) }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        if let accepted { out = try Self.withComposition(accepted, in: out, number: number) }
        if !again {
            out = TrackerFormat.appending(entry(note: .stageAccepted(key)), to: out)
        }
        if let skip {
            out = TrackerFormat.appending(
                entry(note: .stageMaySkip(skip)), to: out)
        }
        for note in lapsed { out = TrackerFormat.appending(entry(note: note), to: out) }
        var events: [TrackerStageEvent] = []
        let name = cycle.stage(key)?.name ?? key
        let label = Self.label(item, doc)
        if closes {
            out = TrackerFormat.appending(entry(note: .closedByOwner), to: out)
            events.append(
                cycleEvent(
                    number, session: nil, head: "Saqlume: the owner accepted and closed \(label).",
                    text: Self.eventText(.done, of: cycle, holder: doc.session), closing: [number],
                    out: &out))
        } else if let recipient {
            let head: String
            if lastOfTask {
                head = "Saqlume: the owner accepted \(label): close it with set_task done; its answer "
                    + "says what to clean up."
            } else if last {
                // The owner's verdict on the summary: the lead closes the
                // epic itself (task 233) and cleans up by the text of its
                // close, as a task's holder does (task 358).
                head = "Saqlume: the owner accepted stage \"\(name)\", the last of \(label): their verdict "
                    + "on the epic. Post what came of it into the epic's feed, then close it with set_task "
                    + "done; its answer says what to clean up. Until it is closed, keep the session: do not "
                    + "end, clear or leave it."
            } else {
                head = "Saqlume: the owner accepted stage \"\(name)\" of \(label): go on to the next "
                    + "stage with set_stage."
                    + (skip.map {
                        " They let you pass over stage \"\(cycle.stage($0)?.name ?? $0)\": go to the stage after it, "
                            + "with skip."
                    } ?? "")
            }
            events.append(event(number, session: recipient, text: head, out: &out))
        }
        try commit(out, file: file, folder: item.folder)
        lastEvents = events
        if closes {
            if releasesOn(workflow) { try assignToNext([number]) }
            current = scanned()
            lastArchived = try archiveClosed(closedSet(of: number), workflow: workflow ?? Self.standardWorkflow)
        }
        // The epic closes as the owner's close closes it, with its tasks on
        // review: its events and archive are the change's.
        if closesEpic { try setStatus(number: number, status: .done, seen: nil, workflow: workflow) }
        return true
    }

    /// The owner's "Return" with the pictures and files of their comment
    /// (task 647): copied into the folder first, and gone from it again when
    /// the return is refused or not written.
    private func returnToStage(
        number: Int, stage: String, text: String?, images: [String], files: [String],
        workflow: TrackerWorkflowChoice?
    ) throws {
        if images.isEmpty, files.isEmpty {
            return try returnToStage(number: number, stage: stage, text: text, workflow: workflow)
        }
        let folder = try item(number).folder
        var sources: [(path: String, ext: String)] = []
        for image in images { sources.append(try checkImage(image)) }
        let others = try files.map(checkFile)
        try writing(into: folder) {
            var copied: [String] = []
            do {
                let pictures = try copyImages(sources, into: folder)
                copied = pictures
                let attached = try copyFiles(others, into: folder)
                copied += attached
                try returnToStage(
                    number: number, stage: stage, text: Self.said(text ?? "", pictures: pictures, files: attached),
                    workflow: workflow)
            } catch {
                for name in copied { unlink(absolute(folder + "/" + name)) }
                throw error
            }
        }
    }

    /// The owner's "Return": to the current stage or one before it, a
    /// skipped one too, entered as on a step back (the model's ReturnTo). A
    /// task becomes returned and keeps its holder, an epic leaves its gate.
    /// The owner's words come first in the feed, the note after them; the
    /// live holder, else the epic's live lead, as on "Accept", hears the
    /// cycle's text of `returned`.
    ///
    /// [adding] writes the owner's words itself, in their place: their
    /// comments on the changes (`sendLineComments`, task 382).
    func returnToStage(
        number: Int, stage key: String, text words: String?, workflow: TrackerWorkflowChoice?,
        adding: ((String) -> String)? = nil
    ) throws {
        let item = try item(number)
        if item.isRelease { try requireLiveRelease(item, workflow) }
        let isTask = !item.isEpic && !item.isRelease
        let (file, text, doc) = try readHeader(of: item)
        if isTask {
            if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
            guard doc.status == .working || doc.status == .review else {
                throw TrackerRefusal.stageStale(number)
            }
        }
        guard let cycle = cycle(of: item, in: workflow) else {
            throw isTask
                ? Self.typeUnknown(number, type: item.type, in: workflow ?? Self.standardWorkflow)
                : TrackerRefusal.noSuchStage(number, key)
        }
        let before = TrackerStageRules.state(of: doc)
        let after = try Self.ruled(
            TrackerStageRules.returning(from: before, to: key, cycle: cycle), number, kind: Self.kind(of: item))
        var changed = doc
        Self.write(after, over: before, into: &changed)
        // Returned, to the same stage too, the advice is answered.
        changed.advice = nil
        if isTask {
            changed.set("status", TrackerStatus.returned.rawValue)
            changed.dropReviewRun()
            // The owner's Return begins the counts anew from its stage on
            // (task 72): the return is the stage's first round, and a stop
            // the owner has not answered goes with it.
            // The clock's seconds of a stage before it stay (the codex
            // review of task 72, finding 4).
            var all = doc.stageCounts
            foldClock(number, into: &all)
            var counts = TrackerStageLimits.reset(all, from: key, order: cycle.order)
            // On a stage with findings the round is open: its result is
            // what the owner asked for (task 269).
            if let limits = cycle.stage(key)?.limits, !limits.isEmpty {
                counts[key] = TrackerStageCount(rounds: 1, reviewed: limits.findings ? 0 : nil)
            }
            changed.setStageCounts(counts, order: cycle.order)
            changed.setOver(nil)
        }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        let said = (words ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !said.isEmpty { out = TrackerFormat.appending(entry(author: "owner", text: said), to: out) }
        if let adding { out = adding(out) }
        out = TrackerFormat.appending(
            entry(note: .returned(stage: key)), to: out)
        let name = cycle.stage(key)?.name ?? key
        let head =
            "Saqlume: the owner returned \(Self.label(item, doc)) to stage \"\(name)\""
            + (adding != nil
                ? " with comments on the changes: read them with describe_tracker and answer each with "
                    + "answer_comments."
                : said.isEmpty ? "." : " with a comment: read it with describe_tracker.")
        let told = cycleEvent(
            number, session: live(doc.held) ?? live(epicDoc(of: item)?.held), head: head,
            text: cycle.events[.returned], out: &out)
        try commit(out, file: file, folder: item.folder)
        lastEvents = [told]
    }

    /// `set_release closed` of the lead of release [number]: on the last
    /// stage of its cycle only (`stageNotLast`), in any mode, with every
    /// task of it done (`releaseUnfinished`), the owner's acceptance
    /// standing and the composition accepted the set of its tasks now
    /// (`gate`); releases on (`releasesOff`). The closing writes `closed`,
    /// the note `closed by <name>` and, to each line of the composition, the
    /// commit of its task's snapshot from the task's row of the index (a
    /// task with no row gets none); then the release goes into the archive
    /// as an epic does (`archiveClosed`): its row `kind: release`, `status:
    /// closed`, its folder gone. Its composition is what it shipped from
    /// then on (ClosedReleaseIsFrozen). No event: the release's cycle has
    /// no text of its own for it.
    func closeRelease(number: Int, by caller: TrackerAgent, workflow: TrackerWorkflowChoice?) throws {
        let by = caller
        if current.item(number) == nil, current.archive?.row(number)?.kind == .release {
            throw TrackerRefusal.releaseClosed(number)
        }
        let item = try item(number)
        guard item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        try requireLiveRelease(item, workflow)
        let (file, text, doc) = try readHeader(of: item)
        if let held = doc.held, !isHeld(held, by: by) { throw TrackerRefusal.taken(number) }
        guard isHeld(doc.held, by: by) else { throw TrackerRefusal.notHeld(number) }
        guard let cycle = cycle(of: item, in: workflow), doc.stage == cycle.last.id else {
            throw TrackerRefusal.stageNotLast(number)
        }
        try requirePublishable(item, doc, accepted: TrackerStageRules.state(of: doc).accepted, cycle: cycle)
        try requireWritableArchive()
        let commits = Dictionary(
            releaseTasks(number).map { ($0.number, $0.commit) }, uniquingKeysWith: { first, _ in first })
        let shipped = (TrackerComposition.parse(doc.body) ?? []).map {
            TrackerComposition.Line(number: $0.number, commit: commits[$0.number] ?? nil, title: $0.title)
        }
        var changed = doc
        changed.set("closed", Self.stamp(clock(), zone: writingZone))
        // Closed, it goes into the archive, where nobody leads it: its lead
        // stays as `held_by` (task 182): the one its header names, the
        // caller itself by the guard above, its own process late under the
        // id before a `/clear` too (task 179).
        changed.closeHold(heldBy: doc.session, order: nextCloseOrder())
        var out = try Self.withComposition(
            shipped, in: TrackerFormat.replacingHeader(in: text, with: changed), number: number)
        out = TrackerFormat.appending(entry(note: .closed(by: by.name)), to: out)
        try commit(out, file: file, folder: item.folder)
        current = scanned()
        lastArchived = try archiveClosed([try self.item(number)], workflow: workflow ?? Self.standardWorkflow)
    }

    /// `take_release` of [caller]: it becomes the lead of release [number],
    /// as `take_task {epic}` makes a session an epic's: `session` and the
    /// note `led by <name>`. Another live holder keeps it (`taken`) unless
    /// it is the one the caller saw ([expecting]); the lead taking it again
    /// changes nothing (false). A task or an epic is no release
    /// (`noSuchItem`); a closed release is frozen (`releaseClosed`);
    /// releases on (`releasesOff`).
    func takeRelease(
        number: Int, by caller: TrackerAgent, expecting: TrackerHeld?, workflow: TrackerWorkflowChoice?
    ) throws -> Bool {
        let by = caller
        let (item, file, text, doc) = try liveRelease(number, workflow)
        if let held = doc.held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        guard doc.held != by.held, !Self.sameProcess(doc.held, by) else { return false }
        var changed = doc
        take(&changed, by: by)
        let out = TrackerFormat.appending(
            entry(note: .led(by: by.name)), to: TrackerFormat.replacingHeader(in: text, with: changed))
        try commit(out, file: file, folder: item.folder)
        return true
    }

    /// `set_release {title}` of the lead of release [number]: `title` in its
    /// header, the version it ships, and the note `title <title> by <name>`.
    /// The same title again changes nothing (false). Only the lead names it
    /// (`taken`, `notHeld`), as in `closeRelease`; the owner ([caller] nil,
    /// `retitleRelease`) names it whoever leads it, `by owner`.
    func setReleaseTitle(
        number: Int, title: String, by caller: TrackerAgent?, workflow: TrackerWorkflowChoice?
    ) throws -> Bool {
        let (item, file, text, doc) = try liveRelease(number, workflow)
        let name: String?
        if let caller {
            let by = caller
            if let held = doc.held, !isHeld(held, by: by) { throw TrackerRefusal.taken(number) }
            guard isHeld(doc.held, by: by) else { throw TrackerRefusal.notHeld(number) }
            name = by.name
        } else {
            name = nil
        }
        guard doc.title != title else { return false }
        var changed = doc
        changed.set("title", title)
        let out = TrackerFormat.appending(
            entry(note: .title(title, by: name)),
            to: TrackerFormat.replacingHeader(in: text, with: changed))
        try commit(out, file: file, folder: item.folder)
        return true
    }

    /// Release [number], open, with its file read: a closed one is frozen
    /// (`releaseClosed`), a task or an epic is no release (`noSuchItem`).
    private func liveRelease(
        _ number: Int, _ workflow: TrackerWorkflowChoice?
    ) throws -> (item: TrackerItem, file: String, text: String, doc: TrackerDocument) {
        if current.item(number) == nil, current.archive?.row(number)?.kind == .release {
            throw TrackerRefusal.releaseClosed(number)
        }
        let item = try item(number)
        guard item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        try requireLiveRelease(item, workflow)
        let (file, text, doc) = try readHeader(of: item)
        return (item, file, text, doc)
    }

    /// The workflow a change gives, or the standard in English for one that
    /// gives none: the window's and the daemon's changes until they pass the
    /// workflow that applies.
    static let standardWorkflow = TrackerWorkflowChoice.standard(.en)

    /// The phrase that accepts the gate [item] waits at, [doc] its header,
    /// after its number, in the user's language (task 256): what a session
    /// names to the owner, and what a refusal names.
    private func acceptPhrase(
        _ item: TrackerItem, doc: TrackerDocument, workflow: TrackerWorkflowChoice?
    ) -> String {
        Self.acceptPhrase(
            item, stage: item.isEpic ? doc.atGate ?? doc.stage : doc.stage,
            workflow: workflow ?? Self.standardWorkflow, language: language())
    }

    /// The phrase that accepts gate [key] of [item] by [workflow], after
    /// its number, in [language] (task 256): «#256 требования принимаю»,
    /// on a task's last stage, or one on no stage of its cycle, «#256
    /// задачу принимаю».
    static func acceptPhrase(
        _ item: TrackerItem, stage key: String?, workflow: TrackerWorkflowChoice, language: AppLanguage.Resolved
    ) -> String {
        let kind = kind(of: item)
        let gate = TrackerAcceptance.Gate(key, of: cycle(of: item, in: workflow), kind: kind, closing: kind == .task)
        return TrackerAcceptance.phrase(number: item.number, gate: gate, language: language)
    }

    /// The cycle [item] goes by in [workflow]: a release's, an epic's or a
    /// task's, a task's by its type (task 104).
    private func cycle(of item: TrackerItem, in workflow: TrackerWorkflowChoice?) -> TrackerCycle? {
        Self.cycle(of: item, in: workflow ?? Self.standardWorkflow)
    }

    /// The cycle [item] goes by in [workflow]: a task's is the variant of
    /// its type (`TrackerCycle.variant`), the one every reader of a task's
    /// stages goes by — the rules here, the session's answer and the
    /// archive's row (task 104).
    static func cycle(of item: TrackerItem, in workflow: TrackerWorkflowChoice) -> TrackerCycle? {
        cycle(of: kind(of: item), type: item.type, in: workflow)
    }

    /// The cycle of [kind] in [workflow], a task's by [type] (task 424): its
    /// type's as the project has it, its variant taken; none for a type the
    /// project has not or one that does not apply. A task with no type goes
    /// by the feature's whole cycle when the feature is on the list and
    /// applies, else by the first type of the list that applies, else by
    /// none. A task with no cycle is refused what goes by stages
    /// (`typeUnknown`).
    static func cycle(
        of kind: TrackerCycleKind, type: TrackerTaskType?, in workflow: TrackerWorkflowChoice
    ) -> TrackerCycle? {
        guard kind == .task else { return workflow.workflow.cycles[kind] }
        if let type { return workflow.type(type)?.cycle }
        if workflow.type(.feature)?.offered == true, let feature = workflow.workflow.cycles[.task] { return feature }
        return workflow.types.first { $0.offered }?.cycle
    }

    /// The type a task of [type] goes by in [workflow], as
    /// `cycle(of:type:in:)` picks its cycle: its own, or for a task with no
    /// type the feature or the first type of the list that applies; nil for
    /// a type the project has not, or none to go by. Its intro follows the
    /// workflow's first thing (step 7b of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`).
    static func typeChoice(of type: TrackerTaskType?, in workflow: TrackerWorkflowChoice) -> TrackerTypeChoice? {
        if let type { return workflow.type(type) }
        if workflow.type(.feature)?.offered == true, workflow.workflow.cycles[.task] != nil {
            return workflow.type(.feature)
        }
        return workflow.types.first { $0.offered }
    }

    /// The fields declared for an epic ([ofEpic], task 492), or for a task of
    /// [type] as `typeChoice(of:in:)` picks it (task 425); nil for a type the
    /// project has not.
    static func declaredFields(
        ofEpic: Bool, type: TrackerTaskType?, in workflow: TrackerWorkflowChoice
    ) -> [TrackerTypeField]? {
        ofEpic ? workflow.workflow.epicFields : typeChoice(of: type, in: workflow)?.fields
    }

    /// The refusal of a stage's change of task [number] of [type], which goes
    /// by no cycle in [workflow] (`cycle(of:type:in:)`): what the project
    /// has of the type, or of its list for a task with none.
    static func typeUnknown(
        _ number: Int, type: TrackerTaskType?, in workflow: TrackerWorkflowChoice
    ) -> TrackerRefusal {
        guard let type else { return .typeUnknown(number, key: nil, why: noTypeWhy(workflow)) }
        let why = workflow.type(type).map { $0.problem ?? "it does not apply" } ?? "the project has no such type"
        return .typeUnknown(number, key: type, why: why)
    }

    /// The types of [workflow]'s list that apply, in its order: those a
    /// task may be given (task 424).
    static func offeredTypes(_ workflow: TrackerWorkflowChoice) -> [TrackerTypeKey] {
        workflow.types.filter(\.offered).map(\.key)
    }

    /// Why no type of [workflow]'s list applies: each key of it with the
    /// problem of its type.
    static func noTypeWhy(_ workflow: TrackerWorkflowChoice) -> String {
        guard !workflow.offered.isEmpty else { return "its list of types names none" }
        return workflow.offered.map { key in
            "\(key.rawValue): \(workflow.type(key)?.problem ?? TrackerTypeBuild.noFile(key))"
        }.joined(separator: "; ")
    }

    /// Refuses [type] for task [number], or a new task with nil, unless it
    /// is a type of [workflow]'s list that applies.
    static func requireOffered(_ type: TrackerTaskType, number: Int?, in workflow: TrackerWorkflowChoice) throws {
        guard workflow.type(type)?.offered != true else { return }
        let offered = offeredTypes(workflow)
        guard !offered.isEmpty else { throw TrackerRefusal.noType(noTypeWhy(workflow)) }
        throw TrackerRefusal.badType(number, key: type, offered: offered)
    }

    /// The type a new task gets in [workflow], nil the standard (task 424):
    /// [asked] when it is one of its list that applies, none asked the
    /// first such; `badType` or `noType` before anything is written.
    static func newTaskType(_ asked: TrackerTaskType?, in workflow: TrackerWorkflowChoice?) throws -> TrackerTaskType {
        let chosen = workflow ?? standardWorkflow
        if let asked {
            try requireOffered(asked, number: nil, in: chosen)
            return asked
        }
        guard let first = chosen.types.first(where: \.offered)?.key else {
            throw TrackerRefusal.noType(noTypeWhy(chosen))
        }
        return first
    }

    /// The kind of cycle [item] goes by.
    static func kind(of item: TrackerItem) -> TrackerCycleKind {
        item.isRelease ? .release : item.isEpic ? .epic : .task
    }

    /// The header of the epic [item] belongs to, read anew; nil for an epic,
    /// a loose task or an epic whose header cannot be read.
    func epicDoc(of item: TrackerItem) -> TrackerDocument? {
        guard !item.isEpic, let epic = item.epic, let lead = try? self.item(epic) else { return nil }
        return try? readHeader(of: lead).doc
    }

    /// The mode [item] works in: a task of an epic works in the epic's.
    func mode(of item: TrackerItem, _ doc: TrackerDocument) -> TrackerMode {
        epicDoc(of: item)?.mode ?? doc.mode
    }

    /// Writes into [doc] the stage keys of [state] that differ from [old];
    /// the others stay as they are written, and the mark comes once.
    private static func write(
        _ state: TrackerStageState, over old: TrackerStageState, into doc: inout TrackerDocument
    ) {
        func put(_ key: String, _ value: String?) {
            if let value { doc.set(key, value) } else { doc.header.removeAll { $0.key == key } }
        }
        if state.stage != old.stage {
            put("stage", state.stage)
            // The session's advice was on the stage it handed over (task 267).
            doc.advice = nil
        }
        if state.entered != old.entered { doc.setKeys("entered", state.entered) }
        if state.skipped != old.skipped { doc.setKeys("skipped", state.skipped) }
        if state.cleared != old.cleared { doc.setKeys("cleared", state.cleared) }
        if state.accepted != old.accepted {
            // Who heard an acceptance goes with it.
            doc.dropAcceptance()
            put("accepted", state.accepted)
        }
        if state.atGate != old.atGate { put("at_gate", state.atGate) }
        if state.marked, !doc.workflowMark { doc.set("workflow", TrackerFormat.workflowMark) }
    }

    /// The state the rules give, or their refusal about item [number] of
    /// [kind].
    private static func ruled(
        _ result: Result<TrackerStageState, TrackerStageRefusal>, _ number: Int, kind: TrackerCycleKind
    ) throws -> TrackerStageState {
        switch result {
        case let .success(state): return state
        case let .failure(refusal): throw Self.refusal(refusal, number, kind: kind)
        }
    }

    private static func refusal(
        _ refusal: TrackerStageRefusal, _ number: Int, kind: TrackerCycleKind
    ) -> TrackerRefusal {
        switch refusal {
        case let .gate(key): .gate(number, key, kind: kind)
        case let .noWayBack(key): .noWayBack(number, key, kind: kind)
        case let .stageSkip(key): .stageSkip(number, key)
        case let .gateSkip(key): .gateSkip(number, key)
        case let .stageMissed(key): .stageMissed(number, key)
        case .stageNotLast: .stageNotLast(number, kind: kind)
        case let .noSuchStage(key): .noSuchStage(number, key)
        case .notHeld: .notHeld(number)
        case .stageStale: .stageStale(number)
        }
    }

    /// The stage [entry] notes the owner's acceptance of, nil when it is no
    /// such note. The desk writes it (`acceptStage`) as a note, whose author
    /// no session can take; the whole text is `stage <key> accepted by
    /// owner` with a stage key, so a note that only ends so (a skip's
    /// reason, say) is not one.
    static func acceptedStage(_ entry: TrackerEntry) -> String? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.trimmingCharacters(in: .newlines)
        let head = "stage ", tail = " accepted by owner"
        guard text.hasPrefix(head), text.hasSuffix(tail), text.count > head.count + tail.count
        else { return nil }
        let key = String(text.dropFirst(head.count).dropLast(tail.count))
        return TrackerStageRules.isKey(key) ? key : nil
    }

    /// How an event names an item: `task 5 "Title"`.
    private static func label(_ item: TrackerItem, _ doc: TrackerDocument) -> String {
        "\(kind(of: item).rawValue) \(item.number) \"\(doc.title ?? item.title)\""
    }

    /// What the holder hears when a change to auto passes its gate.
    private static func goOn(
        _ item: TrackerItem, _ doc: TrackerDocument, gate: String, cycle: TrackerCycle?
    ) -> String {
        let name = cycle?.stage(gate)?.name ?? gate
        return "Saqlume: the owner set \(label(item, doc)) to work on its own, so gate \"\(name)\" "
            + "no longer waits for the owner: go on to the next stage with set_stage."
    }

    /// An event about item [number] for [session], numbered by the item's
    /// count of events, which it raises in the header of [out], the item's
    /// file about to be written.
    private func event(
        _ number: Int, session: TrackerHeld?, text: String, out: inout String
    ) -> TrackerStageEvent {
        var doc = TrackerFormat.parse(out)
        let count = min(doc.events + 1, TrackerDocument.longestWait)
        doc.set("events", String(count))
        out = TrackerFormat.replacingHeader(in: out, with: doc)
        let id = "\(number)-\(count)"
        return TrackerStageEvent(
            id: id, number: number, session: session?.id, text: "[event \(id)] \(text)", process: session?.process)
    }

    /// Whether the session that heard the owner's word [heard] lives: its
    /// process, when known, runs. Another process under the same id never
    /// heard it, and is told it again (the fifth review of task 179). Nil
    /// for nobody heard. With its process gone and its conversation asleep,
    /// it still heard it: a session unloaded is the one that wakes, and no
    /// other process goes by the id (task 277).
    private func heardLive(_ heard: TrackerHeld?) -> Bool? {
        guard let heard else { return nil }
        if let process = heard.process {
            return isRunning(process) || isAsleep(heard.id) && processUnder(heard.id) == nil
        }
        return isLive(heard.id)
    }

    /// [held] when a live session holds it, else nil: its process runs, or,
    /// with the process gone or unknown, a session lives under its id — the
    /// conversation opened again, which takes it up (`heldBy`).
    private func live(_ held: TrackerHeld?) -> TrackerHeld? {
        guard let held else { return nil }
        if let process = held.process, isRunning(process) { return held }
        // The process gone, the session living under the id is the one told:
        // by its own process when that is the one there, else by the id; not
        // by the process gone, whose console is nowhere (the sixth review of
        // task 179). Its process is who heard, so that a later process under
        // the id is told again once it is gone (the seventh).
        guard isLive(held.id) else { return nil }
        let under = processUnder(held.id).flatMap { isRunning($0) ? $0 : nil }
        return TrackerHeld(id: held.id, process: under)
    }

    /// The cycle's text of [event] for an item whose header names [holder]
    /// before the change. The text of a close (`done`, `dropped`) is the
    /// holder's word to stop and clean up after itself: an item no session
    /// holds then (nobody took it, or it was let go or deferred since) has
    /// nobody to say it to, and its feed keeps only the notes of the change
    /// (task 118). A holder gone still held it, and finds the text in the
    /// feed. The text of a return is for whoever works on the task next.
    private static func eventText(
        _ event: TrackerEvent, of cycle: TrackerCycle?, holder: String?
    ) -> String? {
        if holder == nil, event != .returned { return nil }
        return cycle?.events[event]
    }

    /// The event of a status change that has a text in the cycle: for
    /// [holder], the holder before the change, when it is live. With none,
    /// or one gone, the text goes into the feed [out] as a note in the same
    /// write, and the event names nobody: the next session to open the item
    /// reads it there. A close's text comes only with a holder
    /// (`eventText`). [calling] says [holder] is the session making
    /// the change: alive by its call, whatever the registry knows of it (a
    /// Codex thread the registry shows only as a row).
    /// [closing] names the items the change closes, when it closes [number]:
    /// a session with other work hears it named between the head and the
    /// text, and that the text is about [number] alone (task 173). A text
    /// such as "end the session", written ahead for a task's close, no
    /// longer reads as the end of all the session's work.
    private func cycleEvent(
        _ number: Int, session holder: TrackerHeld?, calling: Bool = false, head: String, text: String?,
        closing: Set<Int> = [], out: inout String
    ) -> TrackerStageEvent {
        let session = calling ? holder : live(holder)
        let body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if session == nil, !body.isEmpty {
            out = TrackerFormat.appending(entry(note: .workflowText(body)), to: out)
        }
        var parts = [head]
        if let session, !closing.isEmpty,
            let rest = otherWork(of: session, besides: closing, about: number, before: !body.isEmpty)
        {
            parts.append(rest)
        }
        if !body.isEmpty { parts.append(body) }
        return event(number, session: session, text: parts.joined(separator: "\n\n"), out: &out)
    }

    /// The items of [items] that are open work of [holder]: a task it
    /// holds, an epic or a release it leads, as `heldBy` reads the holders —
    /// under either id of a `/clear` in the same process. Between holders
    /// of which one has no process (a thread on Codex's shared server, a
    /// header from before task 179) the daemon's word joins two ids of one
    /// session (`sameSession`), asked once for each other holder: it reads
    /// the session table. Deferred and waiting tasks have no holder; a stale
    /// `session` left in their header is no work to go on with.
    private func work(in items: [TrackerItem], of holder: TrackerHeld) -> [TrackerItem] {
        var known: [String: Bool] = [:]
        return items.filter { item in
            guard let other = item.held, !item.duplicate, item.closed == nil,
                ![TrackerStatus.done, .dropped, .deferred, .waiting].contains(item.status)
            else { return false }
            if isHeld(other, by: holder) { return true }
            guard other.process == nil || holder.process == nil else { return false }
            if let same = known[other.id] { return same }
            let same = sameSession(other.id, holder.id)
            known[other.id] = same
            return same
        }
    }

    /// The open items [holder] holds or leads now (`work(in:of:)`).
    func openWork(of holder: TrackerHeld) -> [TrackerItem] {
        work(in: current.items, of: holder)
    }

    /// The index with the numbers of the open items [holder] holds or leads
    /// (`work(in:of:)`), read at one moment: what `describe_tracker` lists
    /// and marks `yours`, so that a session told to end finds its other work
    /// whatever id it goes by (task 173, codex review rounds 2 and 3).
    /// [process] is the root of the caller's process, when known.
    func listing(
        for holder: String?, process: ProcessIdentity? = nil
    ) -> (index: TrackerIndex, mine: Set<Int>) {
        guard let holder else { return (current, []) }
        let held = TrackerHeld(id: holder, process: process)
        return (current, Set(work(in: current.items, of: held).map(\.number)))
    }

    /// What a close of [item] closes: an epic closes with its tasks, which
    /// lose their holder with it (`closeTasks`).
    private func closingWith(_ item: TrackerItem?) -> Set<Int> {
        guard let item else { return [] }
        guard item.isEpic else { return [item.number] }
        return Set(current.items.filter { $0.epic == item.number }.map(\.number)).union([item.number])
    }

    /// The line naming the open items [session] holds or leads besides
    /// [closing] (`work(in:of:)`), or nil with none: read from the index before
    /// the change. [before] says a text of the workflow follows the line.
    private func otherWork(
        of session: TrackerHeld, besides closing: Set<Int>, about number: Int, before: Bool
    ) -> String? {
        let rest = work(in: current.items.filter { !closing.contains($0.number) }, of: session)
            .sorted { $0.number < $1.number }
        guard !rest.isEmpty else { return nil }
        let named = rest.map { item in
            "\(Self.kind(of: item).rawValue) \(item.number) \"\(item.title)\""
                + (item.stage.map { " (stage \($0))" } ?? "")
        }
        let kind = current.item(number).map { Self.kind(of: $0).rawValue } ?? "item"
        let line = "You still have other work here: \(named.joined(separator: ", ")). "
        // A text such as "end the session", written for the close of the
        // session's last task, said to a lead whose epic is open still: the
        // lead of epic #105 offered the owner the end of its session at its
        // summary (task 233). The text is the user's, and so are the
        // commands it names: the line names none (task 343).
        let keep = "Your work here ends when that work is closed, not before: until then do not run or offer "
            + "the owner a command or skill that ends or clears the session, and do not say it may be closed"
        guard before else {
            return line + "This close is about \(kind) \(number) alone: go on with the rest, and keep the "
                + "session and whatever that work uses. \(keep): clean up only after \(kind) \(number)."
        }
        return line + "What follows is about \(kind) \(number) alone: do it for that \(kind), go on with "
            + "the rest, and keep the session and whatever that work uses. \(keep), whatever follows says: "
            + "clean up only after \(kind) \(number)."
    }

    /// A change to auto lets go of the waits at intermediate gates in its
    /// reach: the item itself (an epic's `at_gate`, a loose task on review)
    /// and an epic's tasks, which work in its mode. Not as the owner's
    /// acceptance: the note says the mode passed the gate, and the holder
    /// hears to go on. Back to interactive changes nothing at once: gates
    /// hold by the mode at the exit (the model's Mode).
    private func setMode(
        number: Int, mode: TrackerMode, workflow: TrackerWorkflowChoice?
    ) throws -> Bool {
        let item = try item(number)
        if item.isRelease { try requireLiveRelease(item, workflow) }
        let (file, text, doc) = try readHeader(of: item)
        guard doc.mode != mode else { return false }
        var changed = doc
        changed.set("mode", mode.rawValue)
        var notes = [TrackerNote.mode(mode)]
        var events: [TrackerStageEvent] = []
        let toAuto = mode == .auto
        let cycle = cycle(of: item, in: workflow)
        var passed: String?
        if toAuto, let cycle {
            let stages = TrackerStageRules.state(of: doc)
            if item.isEpic || item.isRelease {
                // A release's gate before publishing holds in auto too.
                passed = TrackerStageRules.passesInAuto(
                    stages.atGate, cycle: cycle, kind: Self.kind(of: item), unknownToo: true)
                if passed != nil { changed.header.removeAll { $0.key == "at_gate" } }
            } else if item.epic == nil, doc.status == .review, doc.over == nil, TrackerStageRules.signed(stages) {
                // A stop at a stage's limit is the owner's to answer, not a
                // gate auto passes (the codex review of task 72, finding 6).
                // A stage the task's cycle lacks (its type took it out, task
                // 104) is no last stage: the wait there goes too.
                passed = TrackerStageRules.passesInAuto(stages.stage, cycle: cycle, unknownToo: true)
                if passed != nil { changed.set("status", TrackerStatus.working.rawValue) }
            }
        }
        if let passed { notes.append(.gatePassed(passed)) }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        if let passed, let holder = live(doc.held) {
            events.append(
                event(number, session: holder, text: Self.goOn(item, doc, gate: passed, cycle: cycle), out: &out))
        }
        try commit(out, file: file, folder: item.folder)
        if toAuto, item.isEpic {
            for task in current.items where task.epic == number && !task.isEpic && !task.duplicate {
                guard let (taskFile, taskText, taskDoc) = try? readHeader(of: task),
                      taskDoc.status == .review, taskDoc.over == nil
                else { continue }
                let stages = TrackerStageRules.state(of: taskDoc)
                guard TrackerStageRules.signed(stages),
                      let taskCycle = self.cycle(of: task, in: workflow),
                      let gate = TrackerStageRules.passesInAuto(
                          stages.stage, cycle: taskCycle, unknownToo: true)
                else { continue }
                var taskChanged = taskDoc
                taskChanged.set("status", TrackerStatus.working.rawValue)
                var taskOut = TrackerFormat.appending(
                    entry(note: .gatePassed(gate)),
                    to: TrackerFormat.replacingHeader(in: taskText, with: taskChanged))
                // Its live holder, else the epic's live lead.
                if let holder = live(taskDoc.held) ?? live(doc.held) {
                    events.append(
                        event(
                            task.number, session: holder,
                            text: Self.goOn(task, taskDoc, gate: gate, cycle: taskCycle), out: &taskOut))
                }
                try commit(taskOut, file: taskFile, folder: task.folder)
            }
        }
        lastEvents = events
        return true
    }

    /// Tags are the owner's word on the task, like its title: no note in the
    /// feed, and no session is told.
    private func setTags(number: Int, tags: [String]) throws -> Bool {
        let item = try item(number)
        guard !item.isEpic else { throw TrackerRefusal.isAnEpic(number) }
        // A release has no tags: it is no task.
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        let tags = TrackerFormat.tags(tags)
        // The list it already reads is no change, however the header spells
        // it (`ui,db` by hand): the file stays as written.
        guard tags != doc.tags else { return false }
        var changed = doc
        if tags.isEmpty {
            changed.header.removeAll { $0.key == "tags" }
        } else {
            changed.set("tags", tags.joined(separator: ", "))
        }
        try commit(TrackerFormat.replacingHeader(in: text, with: changed), file: file, folder: item.folder)
        return true
    }

    /// As `setTags`: a task's only. A type is one of [workflow]'s list that
    /// applies (task 424); the one the task has already writes nothing, off
    /// the list too. A word off the key rule by hand reads as none, so
    /// taking the type away leaves it written.
    private func setType(number: Int, type: TrackerTaskType?, workflow: TrackerWorkflowChoice?) throws -> Bool {
        let item = try item(number)
        guard !item.isEpic else { throw TrackerRefusal.isAnEpic(number) }
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let chosen = workflow ?? Self.standardWorkflow
        guard let type else { throw TrackerRefusal.badType(number, key: nil, offered: Self.offeredTypes(chosen)) }
        let (file, text, doc) = try readHeader(of: item)
        guard type != doc.taskType else { return false }
        try Self.requireOffered(type, number: number, in: chosen)
        var changed = doc
        changed.set("type", type.rawValue)
        try commit(TrackerFormat.replacingHeader(in: text, with: changed), file: file, folder: item.folder)
        return true
    }

    /// The fields of task [number] take [values] (task 425): its type's, the
    /// one it goes by in [workflow] as its cycle is picked
    /// (`typeChoice(of:in:)`), or of epic [number] those the workflow gives
    /// an epic (task 492). A release or a periodic task has none
    /// (`noSuchItem`), a closed item is the archive's (`archived`). One
    /// value refused refuses the edit, and so does [expected] that is not
    /// what the header has now; the same values write nothing. A session's
    /// edit, [by], is refused on another live session's task and for a
    /// field of the owner's; the owner's tells the live holder.
    private func setFields(
        number: Int, values: [String: JSONValue], expected: [String: JSONValue]?, by: TrackerAgent?,
        expecting: TrackerHeld?, workflow: TrackerWorkflowChoice?
    ) throws -> Bool {
        if current.item(number) == nil, let kind = current.archive?.row(number)?.kind, kind == .task || kind == .epic {
            throw TrackerRefusal.archived(number)
        }
        let item = try item(number)
        guard item.kind == .task || item.isEpic else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        if let by, let held = doc.held, !isHeld(held, by: by), held != expecting {
            throw TrackerRefusal.taken(number)
        }
        let chosen = workflow ?? Self.standardWorkflow
        if !item.isEpic, Self.typeChoice(of: doc.taskType, in: chosen)?.cycle == nil {
            throw Self.typeUnknown(number, type: doc.taskType, in: chosen)
        }
        let fields = Self.declaredFields(ofEpic: item.isEpic, type: doc.taskType, in: chosen) ?? []
        let stored = try Self.checkedFields(values, of: fields, epic: item.isEpic, number: number, by: by)
        let written = doc.fields
        if let expected {
            for key in expected.keys.sorted() where !fields.contains(where: { $0.key == key }) {
                throw TrackerRefusal.badField(
                    number: number, key: key, declared: fields.map(\.key), epic: item.isEpic)
            }
            for field in fields where expected.keys.contains(field.key) {
                guard Self.fieldValue(field, given: expected[field.key]!) == Self.fieldValue(field, written: written[field.key])
                else { throw TrackerRefusal.fieldChanged(number: number, now: Self.fieldsRead(written, of: fields)) }
            }
        }
        var changed = doc
        var said: [String] = []
        var notes: [TrackerNote] = []
        for field in fields {
            guard let value = stored[field.key] else { continue }
            guard value != Self.fieldValue(field, written: written[field.key]) else { continue }
            changed.setField(field.key, value)
            said.append(
                value.map { "set field \"\(field.name)\" of #\(number) to \($0)" }
                    ?? "removed field \"\(field.name)\" of #\(number)")
            // A session's edit is the feed's, a note a field (task 425).
            if let by { notes.append(.fieldSet(key: field.key, by: by.name, value: value)) }
        }
        guard !said.isEmpty else { return false }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        var told: TrackerStageEvent?
        if by == nil, let holder = live(doc.held) {
            told = event(
                number, session: holder, text: "Saqlume: the owner " + said.joined(separator: "; "), out: &out)
        }
        try commit(out, file: file, folder: item.folder)
        if let told { lastEvents = [told] }
        return true
    }

    /// [values] as a header stores them, by key, nil taking one away, for a
    /// task whose type declares [fields] (task 425), or an [epic]: a key not among them, a field
    /// of the owner's given by a session [by] and a value the field does not
    /// take are refused, in the order of the keys. [number] names the task,
    /// nil a new one.
    static func checkedFields(
        _ values: [String: JSONValue], of fields: [TrackerTypeField], epic: Bool = false, number: Int?,
        by: TrackerAgent?
    ) throws -> [String: String?] {
        var stored: [String: String?] = [:]
        for key in values.keys.sorted() {
            guard let field = fields.first(where: { $0.key == key }) else {
                throw TrackerRefusal.badField(number: number, key: key, declared: fields.map(\.key), epic: epic)
            }
            if by != nil, field.owner { throw TrackerRefusal.fieldOwnerOnly(number: number, name: field.name) }
            switch field.normalized(values[key]!) {
            case .success(let value): stored[key] = .some(value)
            case .failure(let why):
                throw TrackerRefusal.badFieldValue(
                    number: number, key: key, kind: field.kind, options: field.options.map(\.key), why: why)
            }
        }
        return stored
    }

    /// The value of [field] a header has, [raw], as an edit compares it: as
    /// stored when it reads, as written when it does not; nil for none.
    static func fieldValue(_ field: TrackerTypeField, written raw: String?) -> String? {
        guard let raw else { return nil }
        switch field.reading(raw) {
        case .value(.null): return nil
        case .value(let value):
            guard case .success(let stored) = field.normalized(value) else { return raw }
            return stored
        case .problem: return raw
        }
    }

    /// The value of [field] an edit expects, [given], as it compares it with
    /// the header's: as stored when the field takes it; one it does not, a
    /// value no option has any more, as the header would have it written.
    static func fieldValue(_ field: TrackerTypeField, given: JSONValue) -> String? {
        switch field.normalized(given) {
        case .success(let stored): return stored
        case .failure:
            switch given {
            case .string(let text): return text
            case .array(let items):
                return items.map { item in
                    if case .string(let text) = item { return text }
                    return "\(item)"
                }.joined(separator: ", ")
            default: return "\(given)"
            }
        }
    }

    /// Those of [fields] [raw] has values of, as a session reads them
    /// (task 425): a value of `choices` a list of keys, of the others a
    /// string; one the field does not take as written.
    static func fieldsRead(_ raw: [String: String], of fields: [TrackerTypeField]) -> [String: JSONValue] {
        var read: [String: JSONValue] = [:]
        for field in fields {
            guard let value = raw[field.key] else { continue }
            switch field.reading(value) {
            case .value(.null): continue
            case .value(let value): read[field.key] = value
            case .problem(let raw, _): read[field.key] = .string(raw)
            }
        }
        return read
    }

    /// The epic loses its lead, and so do the tasks the same session held;
    /// each gets the note. An epic with no lead has nothing to release.
    private func letGo(epic: Int) throws -> Bool {
        let lead = try item(epic)
        guard lead.isEpic else { throw TrackerRefusal.notAnEpic(epic) }
        let (leadFile, leadText, leadDoc) = try readHeader(of: lead)
        guard let holder = leadDoc.held else { return false }
        for task in current.items where task.epic == epic && !task.isEpic && !task.duplicate {
            guard let (file, text, doc) = try? readHeader(of: task), isHeld(doc.held, by: holder) else {
                continue
            }
            var changed = doc
            changed.letGoOfHolder()
            if doc.status == .working { changed.set("status", TrackerStatus.open.rawValue) }
            try commit(
                TrackerFormat.appending(
                    entry(note: .releasedByOwner),
                    to: TrackerFormat.replacingHeader(in: text, with: changed)),
                file: file, folder: task.folder)
        }
        var changed = leadDoc
        // Without a lead nobody waits at the gate (the model's Release).
        changed.letGoOfHolder()
        changed.header.removeAll { $0.key == "at_gate" }
        try commit(
            TrackerFormat.appending(
                entry(note: .releasedByOwner),
                to: TrackerFormat.replacingHeader(in: leadText, with: changed)),
            file: leadFile, folder: lead.folder)
        return true
    }

    /// Everything [holder] holds loses it, each with the note: a task at
    /// work opens, one on review waits on; an epic or a release waits at no
    /// gate, nobody leading it on (the model's ReleaseHolder). A header
    /// names its holder as the window finds it ([holderKey]). With
    /// [process], what another running process holds under the id stays:
    /// it is that process's (task 179).
    private func releaseHolder(_ holder: String, process: ProcessIdentity? = nil) throws -> Bool {
        var wrote = false
        let key = Self.holderKey(holder)
        func releases(_ held: TrackerHeld?) -> Bool {
            guard let held, Self.holderKey(held.id) == key else { return false }
            guard let process, let of = held.process, of != process else { return true }
            return !isRunning(of)
        }
        for item in current.items
        where releases(item.held) && !item.duplicate {
            guard let (file, text, doc) = try? readHeader(of: item), releases(doc.held)
            else { continue }
            var changed = doc
            changed.dropHolder()
            if item.isEpic || item.isRelease {
                changed.header.removeAll { $0.key == "at_gate" }
            } else if doc.status == .working {
                changed.set("status", TrackerStatus.open.rawValue)
            }
            try commit(
                TrackerFormat.appending(
                    entry(note: .sessionRemoved),
                    to: TrackerFormat.replacingHeader(in: text, with: changed)),
                file: file, folder: item.folder)
            wrote = true
        }
        return wrote
    }

    /// A holder as `releaseHolder` compares it: its vendor and its id, the
    /// spaces about them and their case aside, as the window finds the row
    /// of a holder (`trackerHolderRows`) and so names what the row holds.
    static func holderKey(_ holder: String) -> String {
        holder.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// The note `releaseHolder` leaves: the window says it in its words
    /// (`trackerNoted`).
    static let sessionRemovedNote = "session removed by owner"

    /// `rekeyHolders` for a project not there, a disk away: the moves of a
    /// cycle are written once the tracker is back, by the preparation that
    /// finds it, before anything else reads or changes it
    /// (`settleOwedHandOvers`), with their processes and `bare` (task 179).
    /// Its tracker, gone with the disk, was taken for one removed and
    /// forgotten, and back, kept the old id, live and in its archive (the
    /// third review of task 182, finding 2).
    func owe(handOvers moves: [TrackerRekey]) {
        guard !moves.isEmpty else { return }
        owedHandOvers.append(moves)
    }

    /// Writes the hand-overs owed (`owe`), a cycle's moves at a time in
    /// their order, in one commit; those are let go once written. The end
    /// of a preparation that found the tracker.
    func settleOwedHandOvers() throws {
        guard !owedHandOvers.isEmpty else { return }
        var wrote = false
        for moves in owedHandOvers {
            if try rekeyHolders(moves) { wrote = true }
        }
        owedHandOvers = []
        guard wrote else { return }
        current = scanned()
        commitHistory(historyMessage(.rekeyHolders([])))
    }

    /// Whether the tracker of [project] names what [move] would hand on
    /// (`rekeyHolders`), read without a write: no preparation, which
    /// commits what it finds uncommitted. An archive index that does not
    /// read, or is not there, may: the preparation restores it from the
    /// history. A `/clear` readies a tracker the helper has not opened
    /// only when it does (the third review of task 182, finding 3). A
    /// holder or hearer written with the move's process is named under any
    /// id: the process takes it along by `heldBy`, also one written under
    /// an id it left before (the review of the merge of task 179).
    nonisolated static func names(_ move: TrackerRekey, project: String) -> Bool {
        let holder = move.from
        let index = TrackerScan.scan(project: project)
        // A routine's run is held too: its session goes on under a new id
        // (task 426, D36).
        let live = (index.items + index.routines.sorted).contains { item in
            !item.duplicate
                && (item.session == holder || item.heard == holder || item.heldBy == holder
                    || item.heldBefore.contains(holder)
                    || move.process.map { item.sessionProcess == $0 || item.heardProcess == $0 } == true)
        }
        if live { return true }
        guard index.exists else { return false }
        let path = SaqlumeFolder.path(of: TrackerArchive.fileName, in: project)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = FileManager.default.contents(atPath: path),
              let archive = TrackerArchive.parse(data)
        else { return true }
        return archive.handingHolders([holder: holder]) != nil
    }

    /// The process [process] went on as [to] from [from] (`/clear`, or a
    /// `/resume` in place): what [from] of that process holds goes to [to],
    /// and the acceptances it heard (`heard`) — what `heldBy` gives the
    /// caller [from] in [process]: the process's own under any id, and
    /// under [from] one of a process gone, or of none. Calls under [from]
    /// still on their way are the holder's by the process
    /// (`heldBy`); no hand-over is kept.
    ///
    /// The moves of one cycle come together ([moves]): what a holder holds
    /// goes by the first move whose caller it is, and who held an item
    /// before by one mapping of every move's ids (`rekeyHolders`).
    private func rekeyHolders(_ moves: [TrackerRekey]) throws -> Bool {
        for move in moves {
            guard let process = move.process else { continue }
            ids = ids.filter { isRunning($0.key) }
            let was = ids[process]
            ids[process] = (
                move.to, (was.map { $0.left.union([$0.now]) } ?? []).union([move.from]).subtracting([move.to])
            )
        }
        // A record with no process under `from` stays when another running
        // process carries `from` ([bare] false): which of the two made it,
        // nothing says, and the first call under `from` takes it up.
        func mover(_ held: TrackerHeld?) -> TrackerHeld? {
            for move in moves {
                let new = TrackerHeld(id: move.to, process: move.process)
                guard held != new, move.bare || held?.process != nil || move.process == nil,
                      isHeld(held, by: TrackerHeld(id: move.from, process: move.process))
                else { continue }
                return new
            }
            return nil
        }
        // Who held an item before names no process: it goes with the id
        // only when one process left the id and no other running process
        // carries it. Else nothing says whose it is, and it stays (the
        // fifth review of task 179).
        let leaving = Dictionary(moves.map { ($0.from, 1) }, uniquingKeysWith: +)
        let renamed = Dictionary(
            moves.filter { $0.bare && leaving[$0.from] == 1 }.map { ($0.from, $0.to) },
            uniquingKeysWith: { _, last in last })
        var wrote = false
        // Who held an item before, and who held a closed one when it closed,
        // go with the session too (task 182): its Conversation keeps its
        // done tasks and the folders of the tasks it let go of. They name
        // no process, and go by the id, as the archive's rows do: all at
        // once, so that a ring of moves swaps them (task 179).
        func names(_ heldBy: String?, _ before: [String]) -> Bool {
            heldBy.map { renamed[$0] != nil } == true || before.contains { renamed[$0] != nil }
        }
        for item in current.items + current.routines.sorted
        where (mover(item.held) != nil || mover(item.heardHeld) != nil || names(item.heldBy, item.heldBefore))
            && !item.duplicate {
            guard let (file, text, doc) = try? readHeader(of: item),
                  mover(doc.held) != nil || mover(doc.heardHeld) != nil || names(doc.heldBy, doc.heldBefore)
            else { continue }
            var changed = doc
            if let new = mover(doc.held) { changed.setHolder(new) }
            if let new = mover(doc.heardHeld) { changed.setHeard(new) }
            if let heldBy = doc.heldBy, let to = renamed[heldBy] { changed.set("held_by", to) }
            if doc.heldBefore.contains(where: { renamed[$0] != nil }) {
                var list: [String] = []
                for held in doc.heldBefore.map({ renamed[$0] ?? $0 }) where !list.contains(held) {
                    list.append(held)
                }
                changed.setKeys("held_before", list)
            }
            try commit(
                TrackerFormat.replacingHeader(in: text, with: changed), file: file,
                folder: item.folder)
            wrote = true
        }
        // The archive's rows the session held when they closed: a broken
        // index, or one changed on disk since it was read, keeps them as
        // they are, and the live items go on.
        if let handed = current.archive?.handingHolders(renamed) {
            do {
                _ = try writableArchive()
                try rewriteArchive(handed)
                wrote = true
            } catch {
                Self.log.error(
                    "The archive's rows of a session handed on stay as they were: \(String(describing: error), privacy: .public)")
            }
        }
        return wrote
    }

    private static let reservedFileNames: Set<String> =
        ownFiles.union(["release.md", "notes.md"])

    /// The names in an item's folder nobody but the desk writes or takes
    /// away: an item's own file, and a periodic task's history and memory,
    /// which a file laid beside before its first run would forge (task 84).
    static let ownFiles: Set<String> = [
        "task.md", "epic.md", RoutineFormat.file, RoutineFormat.formerFile, RoutineFormat.runsFile,
        RoutineFormat.stateFile, TrackerLineComments.file,
    ]

    private static func isGoodFileName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...100).contains(scalars.count) else { return false }
        func alnum(_ c: Unicode.Scalar) -> Bool {
            (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9")
        }
        guard alnum(scalars[0]) else { return false }
        guard scalars.allSatisfy({ alnum($0) || $0 == "." || $0 == "_" || $0 == "-" }) else {
            return false
        }
        let lower = name.lowercased()
        if reservedFileNames.contains(lower) { return false }
        // The names a refused item's taking back uses: a file by one would
        // be put back as the item's own, or unlinked as a mark (round 21,
        // findings 1 and 2).
        if lower.hasSuffix(takenAsideSuffix) || lower.hasSuffix(puttingBackSuffix) { return false }
        if lower.hasPrefix("img-") {
            let rest = lower.dropFirst(4)
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(".") { return false }
        }
        // A file the scan leaves out would be put and gone at once: the feed
        // calls a file it does not list deleted (codex review 2026-12-06).
        return TrackerScan.isTaskFileName(name)
    }

    func putFile(
        number: Int, by: TrackerAgent, name: String, source: TrackerFileSource, fromAnotherProject: Bool = false
    ) throws {
        // Read in the same turn as the write: no change gets between. From
        // another project every item but the caller's own task is refused
        // alike, so its refusals tell nothing of that tracker.
        if fromAnotherProject {
            guard let item = try? item(number), !item.isEpic, !item.isRelease,
                  (try? readHeader(of: item))?.doc.addedBy == by.holder else {
                throw TrackerRefusal.notYours(number)
            }
        }
        let item = try item(number)
        guard Self.isGoodFileName(name) else { throw TrackerRefusal.badFileName }
        var copyFrom: String?
        switch source {
        case let .copy(path):
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                throw TrackerRefusal.notAFile
            }
            guard info.st_size <= Self.largestImage else { throw TrackerRefusal.fileTooLarge }
            copyFrom = path
        case let .text(text):
            guard text.utf8.count <= 1024 * 1024 else { throw TrackerRefusal.fileTooLarge }
        }
        let file = fileOf(item)
        _ = try readHeader(of: item)

        try writing(into: item.folder) {
            // The reports Saqlume laid are not a session's to replace: one of
            // its own under such a name goes beside it (codex review of task
            // 390, round 1, finding 4).
            let feed = TrackerFormat.parse(try read(file))
            let reports = by == Self.appAgent ? [] : Self.filesOfTheApp(feed)
            let listed = feed.agentFiles.filter { !reports.contains($0) }
            let given = Self.freeFileName(name, listed: listed) {
                exists(absolute(item.folder + "/" + $0))
            }
            let target = item.folder + "/" + given
            let path = absolute(target)
            let existed = exists(path)
            let temp = Self.temporaryPath(for: path)
            let failed = TrackerRefusal.writeFailed("could not write \(target)")
            do {
                if let copyFrom {
                    try FileManager.default.copyItem(atPath: copyFrom, toPath: temp)
                } else if case let .text(text) = source {
                    try Data(text.utf8).write(
                        to: URL(fileURLWithPath: temp), options: .withoutOverwriting)
                }
            } catch {
                unlink(temp)
                throw failed
            }
            guard rename(temp, path) == 0 else {
                unlink(temp)
                throw failed
            }
            do {
                // Read last, so an edit made while the file was copied is kept.
                let text = try read(file)
                var doc = TrackerFormat.parse(text)
                guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(number) }
                doc.set(
                    "agent_files",
                    (doc.agentFiles.filter { $0 != given } + [given]).joined(separator: ", "))
                let out = TrackerFormat.appending(
                    entry(note: .file(given, by: by.name)),
                    to: TrackerFormat.replacingHeader(in: text, with: doc))
                try commit(out, file: file, folder: item.folder)
            } catch {
                if !existed { unlink(path) }
                throw error
            }
        }
    }

    /// `name` when a session put it before or nothing is there; otherwise
    /// `name` with `-2`, `-3` before the extension, the first nothing is at.
    private static func freeFileName(
        _ name: String, listed: [String], exists: (String) -> Bool
    ) -> String {
        if listed.contains(name) || !exists(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : ns.deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    /// A session's move (`agentPlace`): what the window would not carry is
    /// refused here, on the list as the desk reads it now.
    private func agentPlace(number: Int, epic: Int?, after: Int?, by: TrackerAgent) throws -> Bool {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        guard !item.isEpic else { throw TrackerRefusal.isAnEpic(number) }
        if item.closed != nil || item.status == .done || item.status == .dropped {
            throw TrackerRefusal.closed(number)
        }
        if item.status == .deferred { throw TrackerRefusal.deferred(number) }
        // A waiting task stays where it was set to wait (the codex review of
        // task 135, finding M1): its wait's end goes to that epic's lead.
        if item.status == .waiting { throw TrackerRefusal.waiting(number, item.waits) }
        // Closing takes an item into the archive (`tracker_archived` from the
        // daemon's check): a closed one still live is one the archive could
        // not take, and stays where it is.
        if let epic {
            let target = try self.item(epic)
            guard target.isEpic else { throw TrackerRefusal.notAnEpic(epic) }
            if target.closed != nil { throw TrackerRefusal.epicClosed(epic) }
        }
        let staying = item.epic == epic
        if let after, !(staying && after == number),
           !siblings(epic: epic).contains(where: { $0.number == after && !$0.isEpic }) {
            throw TrackerRefusal.afterElsewhere(after, epic: epic)
        }
        return try place(
            number: number, epic: epic, after: after, atEnd: true,
            note: Self.moveNote(from: item.epic, to: epic, by: by.name))
    }

    /// A session's new request (`agentEditRequest`, task 155): the item's
    /// request becomes [text], with the note of the edit in the same write.
    /// A release is no task (`noSuchItem`); a closed item is `closed`;
    /// another live session's is `taken`: the one that holds it edits it.
    private func agentEditRequest(
        number: Int, by caller: TrackerAgent, text: String, reason: String, expecting: TrackerHeld?
    ) throws -> Bool {
        let by = caller
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, source, doc) = try readHeader(of: item)
        if item.closed != nil || doc.closed != nil || doc.status == .done || doc.status == .dropped {
            throw TrackerRefusal.closed(number)
        }
        if let held = doc.held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        // The blank lines around a request are none of it: the last would
        // become the feed's, and the note could not say them (codex review
        // of task 155, findings 5 and 6).
        let text = Self.requestLines(text).joined(separator: "\n")
        // Against the text as the file keeps it: a line that reads as an
        // entry heading is written kept off by a space, and the same request
        // again changes nothing (codex review of task 164, second round).
        guard Self.requestLines(doc.body) != Self.requestLines(TrackerFormat.plainText(text)) else { return false }
        guard let replaced = TrackerFormat.replacingBody(in: source, with: text) else {
            throw TrackerRefusal.headerBroken(number)
        }
        let after = TrackerFormat.parse(replaced)
        let note = TrackerNote.requestEdited(by: by.name, reason: reason, from: doc.body, to: after.body)
        try commit(
            TrackerFormat.appending(entry(note: note), to: replaced),
            file: file, folder: item.folder)
        return true
    }

    /// The note of a session's edit of a request (task 155): `request edited
    /// by <name>: <reason>`, then every line of the old request and the new
    /// as a line diff: `  ` before a line both keep, `- ` before one only
    /// the old has, `+ ` before one only the new has; an empty line is
    /// `""`, `-` or `+`. Both requests can be read back from it, and it
    /// says what this edit changed whatever the owner writes after it.
    static func requestEditNote(by name: String, reason: String, from old: String, to new: String) -> String {
        (["request edited by \(name): \(reason)"] + TrackerTextDiff.written(from: old, to: new))
            .joined(separator: "\n")
    }

    /// A session's edit of a request: the note `requestEditNote` wrote.
    static func isRequestEditNote(_ entry: TrackerEntry) -> Bool {
        entry.author == "note" && entry.text.hasPrefix("request edited by ")
    }

    /// The lines of request [body], without the blank lines around it.
    static func requestLines(_ body: String) -> [String] { TrackerTextDiff.lines(of: body) }

    /// What a move from epic `from` to epic `to` (nil: out of the epics)
    /// says, as `moved into epic 5`; nil when the epic stays.
    static func moveNote(from: Int?, to: Int?, by name: String) -> TrackerNote? {
        switch (from, to) {
        case let (from?, to?) where from != to: .movedBetween(epic: from, into: to, by: name)
        case let (nil, to?): .movedInto(epic: to, by: name)
        case let (from?, nil): .movedOut(of: from, by: name)
        default: nil
        }
    }

    /// `after` nil puts the item first, or last when `atEnd`; `note`, when
    /// given, goes into its feed with the new order, in the same write.
    private func place(
        number: Int, epic: Int?, after: Int?, atEnd: Bool = false, note: TrackerNote? = nil
    ) throws -> Bool {
        let item = try item(number)
        // A release has no place among the tasks, and inside an epic the
        // scan would not see it.
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        if item.isEpic, epic != nil {
            throw TrackerRefusal.writeFailed("an epic cannot go inside another epic")
        }
        let parent = try parentFolder(epic: epic)
        let staying = parent == Self.parent(of: item.folder)
        if after == number, staying { return false }
        _ = try readHeader(of: item)
        let others = siblings(epic: epic).filter { $0.number != number }
        let place = try placement(in: others, after: after, atEnd: atEnd)

        var folder = item.folder
        if !staying {
            let target = Self.join(parent, Self.name(of: item.folder))
            try move(item, to: target)
            folder = target
        }
        try renumber(place.renumber)
        try setOrder(place.order, folder: folder, file: item.file, number: number, note: note)
        return true
    }

    /// An epic's tasks in the archive come out of it with the tasks that
    /// are live, or go with it when `withTasks`, in the same commit. While
    /// the index is broken, whether an epic has any cannot be told, and its
    /// removal is refused. A release goes only while releases are on in
    /// [workflow] and it is open (`requireLiveRelease`), and with no task,
    /// live or archived (`releaseHasTasks`): none is left naming it;
    /// `withTasks` takes none with it. Its emptiness, too, waits for an
    /// index that reads. A task that goes — the item itself, or the epic's
    /// tasks, live and archived, with `withTasks` — changes the composition
    /// of each open release it stood in: once it is gone, each such release
    /// is told once, `deleted` (task 443), as a row forgotten is.
    private func remove(number: Int, withTasks: Bool, workflow: TrackerWorkflowChoice?) throws {
        let item = try item(number)
        if item.isRelease {
            try requireLiveRelease(item, workflow)
            _ = try writableArchive()
            let tasks = releaseTasks(number).map(\.number)
            guard tasks.isEmpty else { throw TrackerRefusal.releaseHasTasks(number, tasks) }
        }
        guard !isBusy(item.folder) else { throw TrackerRefusal.busy(number) }
        var archiveAfter: TrackerArchive?
        if item.isEpic {
            let archive = try writableArchive()
            let archived = archive.rows.filter { $0.epic == number }
            if !archived.isEmpty {
                archiveAfter =
                    withTasks
                    ? archive.removing(Set(archived.map(\.number))) : archive.detaching(epic: number)
            }
        }
        // Read before anything goes: the tasks' releases go with them.
        var leaving: [(task: Int, releases: [Int])] = []
        if !item.isEpic, !item.isRelease {
            leaving.append((number, item.releases))
        } else if item.isEpic, withTasks {
            leaving += siblings(epic: number).map { ($0.number, $0.releases) }
            leaving += (try writableArchive()).rows
                .filter { $0.epic == number && $0.kind == .task }.map { ($0.number, $0.releases) }
        }
        if item.isEpic, !withTasks {
            let tasks = siblings(epic: number)
            // What can be seen to refuse a move is asked before any task
            // moves; a failure after that leaves the epic with the rest.
            for task in tasks {
                _ = try self.item(task.number)
                _ = try readHeader(of: task)
                // The name it takes at the top is free, or a link of its own.
                let name = Self.name(of: task.folder)
                let target = absolute(name)
                if exists(target),
                    !isSymbolicLink(target) || realPath(target) != realPath(absolute(task.folder))
                {
                    throw TrackerRefusal.writeFailed("\(name) already exists")
                }
            }
            let top = siblings(epic: nil)
            var after = top.firstIndex { $0.number == number }
                .flatMap { $0 > 0 ? top[$0 - 1].number : nil }
            for task in tasks {
                _ = try place(number: task.number, epic: nil, after: after)
                after = task.number
                // The next move reads where this one put the task.
                current = scanned()
            }
        }
        try keepNumber()
        guard let real = realPath(absolute(item.folder)) else {
            throw TrackerRefusal.writeFailed("could not remove \(item.folder)")
        }
        try dropAliases(of: item.folder, real: real) {
            try FileManager.default.removeItem(atPath: absolute(item.folder))
        }
        if let archiveAfter { try rewriteArchive(archiveAfter) }
        guard leaving.contains(where: { !$0.releases.isEmpty }) else { return }
        current = scanned()
        var told = Set<Int>()
        for (task, releases) in leaving.sorted(by: { $0.task < $1.task }) {
            for release in releases where told.insert(release).inserted {
                try withdrawAcceptance(release: release, moved: task, cause: .deleted)
            }
        }
    }

    /// The owner's Delete of live routine [key] (task 426): its folder goes,
    /// the history keeps it. Not while a run goes: its command or session
    /// writes there.
    func removeRoutine(_ key: RoutineKey) throws {
        let item = try routineItem(key)
        if item.routine?.isRunning == true { throw TrackerRefusal.routineRunning(key) }
        guard !isBusy(item.folder) else { throw TrackerRefusal.writeFailed("\(item.folder) is being written") }
        do {
            try FileManager.default.removeItem(atPath: absolute(item.folder))
        } catch {
            throw TrackerRefusal.writeFailed("could not remove \(item.folder)")
        }
    }

    /// Takes `folder` (relative to `.saqlume/tracker/`, at the real path `real`)
    /// away with `removing`, and the links its old names left outside it: a
    /// name that led into it goes with it; one that led through it, by
    /// whatever chain of links, to a folder still there leads there straight.
    /// Where each name leads is read while the folder is there: none of them
    /// changes unless the folder goes.
    func dropAliases(of folder: String, real: String, removing: () throws -> Void) throws {
        guard let realHome = realPath(history.path) else {
            throw TrackerRefusal.writeFailed("could not remove \(folder)")
        }
        func inside(_ path: String, _ base: String) -> Bool { path == base || path.hasPrefix(base + "/") }
        var names: [(alias: String, path: String, target: String)] = []
        for alias in current.aliases.keys where !inside(alias, folder) {
            let path = absolute(alias)
            guard isSymbolicLink(path), let target = realPath(path) else { continue }
            names.append((alias, path, target))
        }
        do {
            try removing()
        } catch let kept as ArchivingKept {
            throw kept
        } catch {
            throw TrackerRefusal.writeFailed("could not remove \(folder)")
        }
        for (alias, path, target) in names {
            if inside(target, real) {
                // A name of what went, goes with it.
                unlink(path)
            } else if realPath(path) == nil, inside(target, realHome), target != realHome,
                let goal = SaqlumeFolder.short(HistoryPath(text: String(target.dropFirst(realHome.count + 1))))
            {
                // A name that led through the folder, by whatever chain of
                // links, now leads straight to where it led.
                unlink(path)
                symlink(Self.relativeLink(from: alias, to: goal), path)
            }
        }
    }

    /// Keeps the highest number given out, so that a removed item's is not
    /// given again: the history and the sessions know an item by it. A
    /// number not known is not made up here.
    private func keepNumber() throws {
        guard current.lastNumber != nil else { return }
        try commit(
            "\(current.highestNumber)\n", file: TrackerScan.lastNumberFile, folder: "")
    }

    private func renameFolder(number: Int, slug: String) throws -> Bool {
        let item = try item(number)
        let made = TrackerSlug.make(slug)
        guard !made.isEmpty else { return false }
        let name = TrackerFolderName(number: number, slug: made).name
        let target = Self.join(Self.parent(of: item.folder), name)
        guard target != item.folder else { return false }
        try move(item, to: target)
        return true
    }

    private func importTodo(
        epics: [TrackerImportEpic], tasks: [TrackerImportTask], workflow: TrackerWorkflowChoice?
    ) throws {
        if epics.isEmpty, tasks.isEmpty { return }
        // Before anything is written: an epic alone needs no type.
        let type = tasks.isEmpty && epics.allSatisfy(\.tasks.isEmpty)
            ? TrackerTypeKey.feature : try Self.newTaskType(nil, in: workflow)
        var number = try freshNumber(count: tasks.count + epics.reduce(0) { $0 + 1 + $1.tasks.count })
        var topOrder = siblings(epic: nil).last?.order ?? 0
        func nextTop() -> Int {
            topOrder = Self.after(topOrder)
            return topOrder
        }
        for task in tasks {
            _ = try makeItem(
                number: number, title: task.title, body: task.body, parent: "",
                order: nextTop(), kind: .task, type: type)
            number += 1
        }
        for epic in epics {
            let folder = try makeItem(
                number: number, title: epic.title, body: nil, parent: "", order: nextTop(),
                kind: .epic)
            number += 1
            var order = 0
            for task in epic.tasks {
                order = Self.after(order)
                _ = try makeItem(
                    number: number, title: task.title, body: task.body, parent: folder,
                    order: order, kind: .task, type: type)
                number += 1
            }
        }
    }

    // MARK: Items

    /// The item a change is addressed to. A number two live folders share is
    /// refused: which one is meant is for the owner to say, not the desk.
    func item(_ number: Int) throws -> TrackerItem {
        if number == Self.routineFeedNumber, let key = routineFocus { return try routineItem(key) }
        guard let item = current.item(number) else { throw TrackerRefusal.noSuchItem(number) }
        guard !item.duplicate else { throw TrackerRefusal.duplicate(number) }
        return item
    }

    /// The folder new tasks of `epic` go into: "" for the top level.
    private func parentFolder(epic: Int?) throws -> String {
        guard let epic else { return "" }
        let item = try item(epic)
        guard item.isEpic else { throw TrackerRefusal.notAnEpic(epic) }
        return item.folder
    }

    /// The list an item of `epic` sits in, in order: an epic's tasks, or the
    /// epics and loose tasks of the top level. A release is no sibling: it
    /// has no `order`, and the one the scan gives it would move the tasks.
    func siblings(epic: Int?) -> [TrackerItem] {
        current.items.filter {
            !$0.isRelease && (epic == nil ? $0.epic == nil : $0.epic == epic && !$0.isEpic)
        }
    }

    func fileOf(_ item: TrackerItem) -> String {
        item.folder + "/" + item.file
    }

    /// The item's file as it is on disk now, refused when its header is broken.
    func readHeader(
        of item: TrackerItem
    ) throws -> (file: String, text: String, doc: TrackerDocument) {
        let file = fileOf(item)
        let text = try read(file)
        let doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(item.number) }
        return (file, text, doc)
    }

    /// The number the next task or epic gets: one past `.last-number`, and
    /// none while that is not known or lower than the highest the desk saw
    /// (`numberSeen`), or while it or one of the `count`
    /// after it is already taken: a live folder, a link of an old name or
    /// a row of the index has it. A number is never given twice.
    func freshNumber(count: Int = 1) throws -> Int {
        guard let last = current.lastNumber else { throw TrackerRefusal.numberUnknown }
        // Lowered outside and not raised again (`keepNumberSeen` failed):
        // the numbers above it may have been given already.
        if let seen = numberSeen, last < seen { throw TrackerRefusal.numberUnknown }
        let first = current.nextNumber()
        let end = first.addingReportingOverflow(max(count, 1) - 1)
        guard !end.overflow else { throw TrackerRefusal.numberUnknown }
        var taken = Set(current.items.map(\.number))
        for alias in current.aliases.keys {
            let name = (alias as NSString).lastPathComponent
            if let number = TrackerFolderName(name)?.number { taken.insert(number) }
        }
        for number in first...end.partialValue
        where taken.contains(number) || current.archive?.row(number) != nil {
            throw TrackerRefusal.numberUnknown
        }
        return first
    }

    /// A new task, epic or release folder with its file; the folder relative
    /// to `.saqlume/tracker/`. `.last-number` takes `number` first, in the commit of
    /// the change: a folder that then fails to come leaves a number unused,
    /// never one given twice. A release has no order and, with an empty
    /// title, no `title` until its version is set; `next` makes it the next.
    func makeItem(
        number: Int, title: String, body: String?, parent: String, order: Int, kind: TrackerItemKind,
        firstNote: TrackerNote = .created, slug folderSlug: String? = nil, tags: [String] = [],
        type: TrackerTaskType? = nil, deferred: Bool = false, next: Bool = false, addedBy: String? = nil,
        fields: [(String, String?)] = []
    ) throws -> String {
        try commit("\(number)\n", file: TrackerScan.lastNumberFile, folder: "")
        lastMade = number
        let own = TrackerSlug.make(folderSlug ?? "")
        let slug = own.isEmpty ? TrackerSlug.make(title) : own
        let name = TrackerFolderName(number: number, slug: slug.isEmpty ? nil : slug).name
        let folder = Self.join(parent, name)
        let path = absolute(folder)
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        } catch {
            throw TrackerRefusal.writeFailed("could not create \(folder)")
        }
        var doc = TrackerDocument(
            header: [], headerBroken: false, body: TrackerFormat.plainText(body ?? ""),
            entries: [])
        if kind != .release || !title.isEmpty { doc.set("title", title) }
        if kind == .task {
            doc.set("status", (deferred ? TrackerStatus.deferred : .open).rawValue)
            if deferred { doc.set("plan_moved_at", TrackerFormat.preciseStamp(clock(), zone: writingZone)) }
        }
        if kind != .release { doc.set("order", String(order)) }
        doc.set("created", Self.stamp(clock(), zone: writingZone))
        doc.set("closed", nil)
        // Where `setTags` would write them into a file made without: after
        // the keys every new file has.
        let made = TrackerFormat.tags(tags)
        if kind == .task, !made.isEmpty { doc.set("tags", made.joined(separator: ", ")) }
        if kind == .task, let type { doc.set("type", type.rawValue) }
        if kind == .task, let addedBy { doc.set("added_by", addedBy) }
        for (key, value) in fields { doc.set(key, value) }
        // A periodic task goes by no stages: no mark puts it under their
        // rules (task 84).
        if kind != .routine { doc.set("workflow", TrackerFormat.workflowMark) }
        if next { doc.set("next", "true") }
        let text = TrackerFormat.appending(
            entry(note: firstNote), to: TrackerFormat.render(doc))
        let file = folder + "/" + kind.file
        do {
            try commit(text, file: file, folder: folder)
        } catch {
            rmdir(path)
            throw error
        }
        madeFolders.append((folder, file))
        madeTexts[file] = Data(text.utf8)
        return folder
    }

    /// A new routine's folder `routines/<key>` with its `routine.md`
    /// (task 426): no number, no order and no stage mark. The folder
    /// relative to `.saqlume/tracker/`.
    func makeRoutineFolder(
        key: RoutineKey, title: String, body: String?, firstNote: TrackerNote, fields: [(String, String?)]
    ) throws -> String {
        let folder = RoutineScan.folder(of: key)
        let base = absolute(RoutineScan.folderName)
        var info = stat()
        if lstat(base, &info) != 0 {
            guard mkdir(base, 0o755) == 0 || errno == EEXIST else {
                throw TrackerRefusal.writeFailed("could not create \(RoutineScan.folderName)")
            }
        } else if info.st_mode & S_IFMT != S_IFDIR {
            throw TrackerRefusal.writeFailed("\(RoutineScan.folderName) is not a folder")
        }
        let path = absolute(folder)
        guard mkdir(path, 0o755) == 0 else {
            if errno == EEXIST { throw TrackerRefusal.routineKeyTaken(key) }
            throw TrackerRefusal.writeFailed("could not create \(folder)")
        }
        var doc = TrackerDocument(
            header: [], headerBroken: false, body: TrackerFormat.plainText(body ?? ""), entries: [])
        doc.set("title", title)
        doc.set("created", Self.stamp(clock(), zone: writingZone))
        doc.set("closed", nil)
        for (key, value) in fields { doc.set(key, value) }
        let text = TrackerFormat.appending(entry(note: firstNote), to: TrackerFormat.render(doc))
        let file = folder + "/" + RoutineFormat.file
        do {
            try commit(text, file: file, folder: folder)
        } catch {
            rmdir(path)
            throw error
        }
        madeFolders.append((folder, file))
        madeTexts[file] = Data(text.utf8)
        return folder
    }

    /// The helper's own entry: what it says is a `TrackerNote`, never a text
    /// made here, so that the window knows how to say it (task 361).
    func entry(note: TrackerNote) -> TrackerEntry { entry(author: note.author, text: note.text) }

    func entry(author: String, text: String) -> TrackerEntry {
        TrackerEntry(at: TrackerFormat.entryTime(clock(), zone: writingZone), author: author, text: text)
    }

    // MARK: Order

    struct Placement {
        let order: Int
        /// Folders of the list that get a new order, so that `order` fits.
        let renumber: [(item: TrackerItem, order: Int)]
    }

    /// Where an item goes in `list` (ordered, without the item): after the
    /// item `after`, or first (last when `atEnd`) when it is nil. Between two
    /// neighbours it takes the middle; with no room the whole list is laid out
    /// again at `orderStep`.
    func placement(in list: [TrackerItem], after: Int?, atEnd: Bool) throws -> Placement {
        let position: Int
        if let after {
            guard let index = list.firstIndex(where: { $0.number == after }) else {
                throw TrackerRefusal.noSuchItem(after)
            }
            position = index + 1
        } else {
            position = atEnd ? list.count : 0
        }
        let previous = position > 0 ? list[position - 1].order : nil
        let next = position < list.count ? list[position].order : nil
        switch (previous, next) {
        case (nil, nil):
            return Placement(order: Self.orderStep, renumber: [])
        case let (previous?, nil):
            let (order, overflow) = previous.addingReportingOverflow(Self.orderStep)
            if !overflow { return Placement(order: order, renumber: []) }
        case let (nil, next?):
            let (order, overflow) = next.subtractingReportingOverflow(Self.orderStep)
            if !overflow { return Placement(order: order, renumber: []) }
        case let (previous?, next?):
            let (gap, overflow) = next.subtractingReportingOverflow(previous)
            if !overflow, gap >= 2 {
                return Placement(order: previous + gap / 2, renumber: [])
            }
        }
        var renumber: [(item: TrackerItem, order: Int)] = []
        for (index, item) in list.enumerated() {
            let slot = index < position ? index : index + 1
            let order = (slot + 1) * Self.orderStep
            if item.order != order, !item.headerBroken { renumber.append((item, order)) }
        }
        return Placement(order: (position + 1) * Self.orderStep, renumber: renumber)
    }

    /// New orders for a list being laid out again. A file whose header went
    /// bad since the scan is left alone.
    func renumber(_ plan: [(item: TrackerItem, order: Int)]) throws {
        for (item, order) in plan {
            let file = fileOf(item)
            let text = try read(file)
            var doc = TrackerFormat.parse(text)
            guard !doc.headerBroken else { continue }
            doc.set("order", String(order))
            try commit(
                TrackerFormat.replacingHeader(in: text, with: doc), file: file,
                folder: item.folder)
        }
    }

    private func setOrder(
        _ order: Int, folder: String, file name: String, number: Int, note: TrackerNote? = nil
    ) throws {
        let file = folder + "/" + name
        let text = try read(file)
        var doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(number) }
        doc.set("order", String(order))
        var out = TrackerFormat.replacingHeader(in: text, with: doc)
        if let note { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: folder)
    }

    private static func after(_ order: Int) -> Int {
        let (next, overflow) = order.addingReportingOverflow(orderStep)
        return overflow ? order : next
    }

    // MARK: Moving folders

    /// Renames or moves an item's folder to `target` (relative to `.saqlume/tracker/`)
    /// and leaves a relative link at the old place. Refused while the folder or
    /// one below it is being written into; never replaces anything at
    /// `target` but a link that already leads to this folder (the trace of an
    /// earlier name). When the old place is taken by the time the link is
    /// made, the item's feed gets a note instead.
    private func move(_ item: TrackerItem, to target: String) throws {
        guard !isBusy(item.folder) else { throw TrackerRefusal.busy(item.number) }
        let from = absolute(item.folder)
        let to = absolute(target)
        let taken = TrackerRefusal.writeFailed("\(target) already exists")

        var trace: String?
        if isSymbolicLink(to) {
            guard let real = realPath(to), real == realPath(from),
                let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: to)
            else { throw taken }
            guard unlink(to) == 0 else { throw taken }
            trace = destination
        }
        guard Self.renameExclusively(from, to) else {
            let failure = errno
            if let trace { symlink(trace, to) }
            throw failure == EEXIST || failure == ENOTEMPTY
                ? taken : TrackerRefusal.writeFailed("could not move \(item.folder) to \(target)")
        }

        hooks.afterMove?(self, item.folder)
        let link = Self.relativeLink(from: item.folder, to: target)
        if symlink(link, from) != 0 {
            let file = target + "/" + item.file
            // The move is done whatever happens to the note: it must not
            // turn the answer into a failure.
            if let text = try? read(file) {
                try? commit(
                    TrackerFormat.appending(entry(note: .oldNameTaken(from: item.folder, to: target)), to: text),
                    file: file, folder: target)
            }
        }
    }

    /// `rename(2)` that fails rather than replace what is at `to`.
    static func renameExclusively(_ from: String, _ to: String) -> Bool {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return true }
        guard errno == ENOTSUP else { return false }
        // A volume without exclusive rename: look first, then rename.
        var info = stat()
        if lstat(to, &info) == 0 {
            errno = EEXIST
            return false
        }
        return rename(from, to) == 0
    }

    private func isBusy(_ folder: String) -> Bool {
        inFlight.keys.contains { $0 == folder || $0.hasPrefix(folder + "/") }
    }

    /// The path of `target` as seen from the folder that holds `old`.
    static func relativeLink(from old: String, to target: String) -> String {
        let base = inHistory(old).text.split(separator: "/").dropLast().map(String.init)
        let goal = inHistory(target).text.split(separator: "/").map(String.init)
        var common = 0
        while common < base.count, common < goal.count, base[common] == goal[common] {
            common += 1
        }
        let up = Array(repeating: "..", count: base.count - common)
        return (up + goal[common...]).joined(separator: "/")
    }

    // MARK: Writing

    func writing<T>(into folder: String, _ body: () throws -> T) rethrows -> T {
        inFlight[folder, default: 0] += 1
        defer {
            if let count = inFlight[folder], count > 1 {
                inFlight[folder] = count - 1
            } else {
                inFlight[folder] = nil
            }
        }
        return try body()
    }

    /// Writes `text` to `file` (relative to `.saqlume/tracker/`) through a temporary
    /// file in the same folder and `rename(2)`; the file's mode is kept.
    func commit(_ text: String, file: String, folder: String) throws {
        let text = Self.answeringByWord(text)
        try writing(into: folder) {
            hooks.beforeCommit?(self, folder)
            let path = absolute(file)
            let temp = Self.temporaryPath(for: path)
            let failed = TrackerRefusal.writeFailed("could not write \(file)")
            let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions]
            do {
                try Data(text.utf8).write(to: URL(fileURLWithPath: temp), options: .withoutOverwriting)
                if let mode {
                    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temp)
                }
            } catch {
                unlink(temp)
                throw failed
            }
            guard rename(temp, path) == 0 else {
                unlink(temp)
                throw failed
            }
            if madeTexts[file] != nil { madeTexts[file] = Data(text.utf8) }
        }
    }

    private func copyImage(_ source: String, to file: String) throws {
        let path = absolute(file)
        let temp = Self.temporaryPath(for: path)
        let failed = TrackerRefusal.writeFailed("could not copy a file to \(file)")
        do {
            try FileManager.default.copyItem(atPath: source, toPath: temp)
        } catch {
            unlink(temp)
            throw failed
        }
        guard Self.renameExclusively(temp, path) else {
            unlink(temp)
            throw failed
        }
    }

    /// `.<name>.tmp-<8 hex>` beside the file; the scan does not read it.
    /// The workflow files' writes take theirs here too.
    static func temporaryPath(for path: String) -> String {
        let directory = path.parentPath
        let name = (path as NSString).lastPathComponent
        let suffix = String(format: "%08x", UInt32.random(in: .min ... .max))
        return (directory as NSString).appendingPathComponent(".\(name).tmp-\(suffix)")
    }

    /// A file of the tracker as it is now. A link is refused, as the scan
    /// does not read one either: its target may lie outside `.saqlume/tracker/`, and
    /// a write would put what is there into the folder.
    func read(_ file: String) throws -> String {
        var info = stat()
        if lstat(absolute(file), &info) == 0, info.st_mode & S_IFMT != S_IFREG {
            throw TrackerRefusal.writeFailed("\(file) is not a regular file")
        }
        guard let text = try? String(contentsOfFile: absolute(file), encoding: .utf8) else {
            throw TrackerRefusal.writeFailed("could not read \(file)")
        }
        return text
    }

    // MARK: Images

    /// The real path and lowercased extension of an image a comment may take.
    private func checkImage(_ path: String) throws -> (path: String, ext: String) {
        do {
            return try PictureFile.check(path)
        } catch PictureFile.Refusal.tooLarge {
            throw TrackerRefusal.imageTooLarge(path)
        } catch {
            throw TrackerRefusal.notAnImage(path)
        }
    }

    /// The real path of a file a comment takes, and the name it goes under
    /// (`ownFileName`): a regular file, or a link to one, of at most
    /// `largestImage`.
    private func checkFile(_ path: String) throws -> (path: String, name: String) {
        var info = stat()
        guard path.hasPrefix("/"), stat(path, &info) == 0 else { throw TrackerRefusal.noSuchFile }
        guard info.st_mode & S_IFMT == S_IFREG, let real = realPath(path) else {
            throw TrackerRefusal.notAFile
        }
        guard info.st_size <= Self.largestImage else { throw TrackerRefusal.fileTooLarge }
        return (real, Self.ownFileName((path as NSString).lastPathComponent))
    }

    /// One past the highest `img-<n>` the folder has or is known to have had
    /// (`imageSeen`), so a number an old entry links to is never given to
    /// another picture, nor is a deleted one's: the window keeps a picture by
    /// its path and would draw the deleted one for the new (task 401).
    private func nextImageNumber(in folder: String) -> Int {
        max(highestImage(in: folder), imageSeen[folder] ?? 0) + 1
    }

    /// Remembers the folder's highest picture before one is deleted.
    private func keepImageSeen(in folder: String) {
        imageSeen[folder] = max(highestImage(in: folder), imageSeen[folder] ?? 0)
    }

    private func highestImage(in folder: String) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: absolute(folder))) ?? []
        var highest = 0
        for name in names where name.lowercased().hasPrefix("img-") {
            let digits = name.dropFirst(4).prefix { $0.isASCII && $0.isNumber }
            if let number = Int(digits) { highest = max(highest, number) }
        }
        return highest
    }

    // MARK: Paths

    func absolute(_ relative: String) -> String {
        SaqlumeFolder.path(of: relative, in: project)
    }

    /// Where the short path [short] lies in the history.
    static func inHistory(_ short: String) -> HistoryPath { SaqlumeFolder.inHistory(short) }

    private static func parent(of folder: String) -> String {
        guard let slash = folder.lastIndex(of: "/") else { return "" }
        return String(folder[..<slash])
    }

    static func name(of folder: String) -> String {
        guard let slash = folder.lastIndex(of: "/") else { return folder }
        return String(folder[folder.index(after: slash)...])
    }

    static func join(_ parent: String, _ name: String) -> String {
        parent.isEmpty ? name : parent + "/" + name
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: Time

    /// ISO 8601 with the zone's offset, like `2026-11-19T15:40:00+05:00`.
    static func stamp(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }

    static func parseStamp(_ text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }
}

/// That a comment of the owner's goes to the live session at work on its
/// item (task 447). [typing] is the session the window types into, live as
/// the window has its console, whatever the registry knows of it yet.
struct TrackerSentTo: Equatable, Sendable {
    var typing: LeaseHolder? = nil
}

/// One move of `TrackerChange.rekeyHolders`: the process [process] went on
/// as [to] from [from]; [bare] false keeps where it is what stands under
/// [from] with no process (task 179).
struct TrackerRekey: Equatable, Sendable {
    let from: String
    let to: String
    let process: ProcessIdentity?
    let bare: Bool

    init(from: String, to: String, process: ProcessIdentity? = nil, bare: Bool = true) {
        self.from = from
        self.to = to
        self.process = process
        self.bare = bare
    }
}

extension TrackerRefusal {
    /// The words of `badType`: the type taken away, or one off the
    /// project's list, with the list (task 424).
    static func badTypeMessage(_ number: Int?, key: TrackerTypeKey?, offered: [TrackerTypeKey]) -> String {
        let list = offered.map(\.rawValue).joined(separator: ", ")
        guard let key else {
            guard let number else { return "A task keeps a type: one of \(list)." }
            return offered.isEmpty ? "Task \(number) keeps a type." : "Task \(number) keeps a type: one of \(list)."
        }
        let whose = number.map { " for task \($0)" } ?? ""
        return "The project has no type \(key)\(whose) to choose: its types are \(list)."
    }

    /// Task [number] as a refusal of a field names it, a new task with none.
    private static func task(_ number: Int?) -> String {
        number.map { "task \($0)" } ?? "the new task"
    }

    /// The task or epic of a refusal of its fields.
    private static func item(_ number: Int?) -> String {
        number.map { "#\($0)" } ?? "the new task"
    }

    /// What a field of [kind] takes, for the words of `badFieldValue`.
    static func fieldWants(_ kind: TrackerTypeField.Kind, options: [String]) -> String {
        let keys = options.joined(separator: ", ")
        switch kind {
        case .date: return "give a day as YYYY-MM-DD, or null to take the value away."
        case .choice: return "give one of the keys \(keys), or null to take the value away."
        case .choices: return "give a list of the keys \(keys), each once, or an empty list to take the value away."
        case .text:
            return "give one line of at most \(TrackerTypeField.longestText) characters, or null to take the value away."
        }
    }

    /// [fields] as a refusal says them: JSON with its keys in order.
    static func fieldsSaid(_ fields: [String: JSONValue]) -> String {
        guard !fields.isEmpty else { return "no field has a value" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(fields) else { return "\(fields.keys.sorted())" }
        return String(decoding: data, as: UTF8.self)
    }

    /// [text] to go on after a colon: without the full stop it ends with.
    static func clause(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
