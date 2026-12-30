#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// Readying a tracker before it is read or changed, and closing into the
// archive: «Подготовка трекера» and «Закрытие» in
// `docs/records/2026-11-30-tracker-archive-design.md`.

/// What a change took into the archive, as it was before its folders went.
struct TrackerArchived: Equatable, Sendable {
    let items: [TrackerItem]
    let rows: [TrackerArchiveRow]
}

/// A folder that did not go into the archive, all of it kept: it changed
/// while it went, or its place was taken again (`TrackerDesk.takeAway`).
struct ArchivingKept: Error {
    let reason: String
}

/// Why closed folders stay live for now: one holds a file git ignores,
/// an atomic write's among them, and is stuck until it changes
/// (`TrackerDesk.incomplete`). Not a refusal of the change that closed
/// them.
struct ArchivingHeld: Error {
    let reason: String
}

/// A closed folder passed over by archiving until it changes
/// (`TrackerDesk.archivingStuck`): the folder and each thing in it by
/// path relative to it, as `lstat(2)` saw them. Asked on every
/// preparation's quick way out, so no file is read (codex review
/// 2026-12-01, round 3); the Finder's files (`.DS_Store`, `._*`), which
/// the history never holds, do not count. Nil when the folder cannot be
/// listed.
struct ArchivingStuck: Equatable {
    struct Stamp: Equatable {
        let mode: mode_t
        let size: off_t
        let modified: Int
        let inode: ino_t
    }

    let stamps: [String: Stamp]?

    init(folder path: String) {
        var stamps: [String: Stamp] = [:]
        self.stamps = Self.walk(path, relative: "", into: &stamps) ? stamps : nil
    }

    private static func walk(_ path: String, relative: String, into stamps: inout [String: Stamp]) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        let modified = Int(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int(info.st_mtimespec.tv_nsec)
        stamps[relative] = Stamp(mode: info.st_mode, size: info.st_size, modified: modified, inode: info.st_ino)
        guard info.st_mode & S_IFMT == S_IFDIR else { return true }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        for name in names where !TrackerHistory.isFinderFile(path + "/" + name) {
            let inner = relative.isEmpty ? name : relative + "/" + name
            guard walk((path as NSString).appendingPathComponent(name), relative: inner, into: &stamps) else {
                return false
            }
        }
        return true
    }
}

extension TrackerDesk {
    /// Readies the tracker, each step repeatable: git is there and the
    /// project's own git does not track `.saqlume` (1); the history is
    /// started (2); `.last-number` is known (3); `archive.jsonl` is read (4);
    /// closed folders go into the archive (5, `finishArchiving`); a
    /// routine's `periodic.md` is renamed `routine.md` before that.
    /// Git's presence is asked every time; the rest once it went through,
    /// and again when the scan lost `.last-number` or the index file changed;
    /// step 5 also whenever the scan finds a closed folder, and the rest
    /// whenever a number is both live and in the index, or a commit is owed.
    /// Without git, or with `.saqlume` in the project's git, nothing is
    /// written: the tracker is read, and changes are refused (`apply`).
    /// What a change git refused left on disk, and on a helper's first
    /// preparation whatever is not committed, is committed last.
    func prepare() throws {
        current.git = gitState()
        if !current.exists {
            // A tracker made again later is readied anew.
            prepared = false
            archiveChecked = false
            current.archive = nil
            current.archiveWritable = true
            numberSeen = nil
        }
        if !current.hasHome { homePrepared = false }
        guard current.hasHome, current.git == .ok else { return }
        guard current.exists else { return try prepareHome() }
        if !exclusionAsked || excluded == .seen { keepOutOfProjectGit() }
        // A reading prepares without a scan, and what it commits takes the
        // file as it is: one lowered since the last scan goes back up first.
        if keepNumberSeen(TrackerScan.readLastNumber(root)) { current = scanned() }
        // A file that could not go back before tries again, and is read.
        if retryLeftAside() { current = scanned() }
        let ready = prepared && current.lastNumber != nil && exists(history.path + "/.git") && archiveIsAsSeen()
        if ready, unsaved == nil, pendingSets().isEmpty, !hasTwins(), owedHandOvers.isEmpty,
            !hasFormerRoutines(), !hasRoutinesToArchive()
        { return }
        let first = !prepared
        // The number `HEAD` keeps, read before anything here commits: the
        // index's first commit takes a `.last-number` gone from the disk
        // along with it, and `HEAD` may be all that knew it.
        let kept =
            ready
            ? nil
            : TrackerHistory.show(history, revision: "HEAD", path: Self.inHistory(TrackerScan.lastNumberFile))
                .flatMap { TrackerScan.parseLastNumber(String(decoding: $0, as: UTF8.self)) }
        // Before anything commits: a reopen's unpacked snapshot is no one's;
        // a folder an archiving moved aside is someone's, and comes back.
        removeReopenLeftovers()
        restoreArchivingLeftovers()
        // A file put back is an item the scan before missed.
        if first, restoreTakenAside() { current = scanned() }
        if !ready { try startHistory() }
        // A closing cut short is settled before the index is read, and the
        // index is read before the number: its numbers count for it.
        try settleArchiving()
        try readArchive()
        settleReopening()
        // The number before any folder goes («Номер»): an old tracker's
        // highest number counts the folders and links archiving takes away.
        if !ready {
            try restoreLastNumber(kept: kept, first: first)
            prepared = true
        }
        // What the first preparation found counts as seen, `HEAD`'s number
        // too: one lowered outside later goes back up to it
        // (`keepNumberSeen`).
        if first {
            let found = [numberSeen, current.lastNumber, kept].compactMap { $0 }
            numberSeen = found.max()
        }
        // A change git refused before this helper began is on the disk
        // alone; this helper's own are owed by `unsaved` already.
        if first { unsaved = unsaved ?? Self.leftUncommitted }
        // Routines of a number, before task 426, move apart from the
        // tasks, before the archiving: a closed one goes into their own
        // archive, not the tasks'.
        moveRoutinesApart()
        finishArchiving()
        finishRoutineArchiving()
        try wakeOwedWaiters()
        commitUnsaved()
        // A `/clear` made while the project was not there, before anything
        // reads or changes the tracker back (`owe(handOvers:)`).
        try settleOwedHandOvers()
        homePrepared = true
    }

    /// Readies a `.saqlume` without a tracker for its routines (task 616),
    /// as `prepare` does with one: what a reopen cut short left goes, closed
    /// routines go into their archive, and what is not committed is. A
    /// folder with no history and no routine in it is the owner's own, and
    /// nothing is written into it.
    private func prepareHome() throws {
        let began = exists(history.path + "/.git")
        guard began || !current.routines.live.isEmpty else { return }
        if !exclusionAsked || excluded == .seen { keepOutOfProjectGit() }
        if homePrepared, began, unsaved == nil, owedHandOvers.isEmpty, !hasRoutinesToArchive() { return }
        removeReopenLeftovers()
        if !TrackerHistory.hasCommits(history) {
            try startTrackerHistory()
            current = scanned()
        }
        if !homePrepared { unsaved = unsaved ?? Self.leftUncommitted }
        homePrepared = true
        finishRoutineArchiving()
        commitUnsaved()
        try settleOwedHandOvers()
    }

    /// The commit of what a helper finds uncommitted when it begins.
    static let leftUncommitted = "Commit what was left uncommitted"

    /// Whether a number is both a live folder and a row of the index: a
    /// reopen cut short, for `settleReopening`.
    private func hasTwins() -> Bool {
        guard let archive = current.archive else { return false }
        return current.items.contains { archive.row($0.number) != nil }
    }

    /// Commits what `unsaved` owes; git refusing again keeps it owed, and
    /// the change at hand goes on: its own commit says git's reason.
    private func commitUnsaved() {
        guard let message = unsaved else { return }
        do {
            try historyCommit(message)
            unsaved = nil
        } catch {
            Self.log.error(
                "The tracker's history could not commit: \(String(describing: error), privacy: .public)")
        }
    }

    /// Refuses a change that writes the archive index while it is broken.
    func requireWritableArchive() throws {
        guard current.archiveWritable else { throw TrackerRefusal.archiveBroken }
    }

    /// The index a change writes over: refused while it is broken, and while
    /// the file on disk is not the one the desk read, whose rows the change
    /// would otherwise write over.
    func writableArchive() throws -> TrackerArchive {
        try requireWritableArchive()
        guard let archive = current.archive else { throw TrackerRefusal.archiveBroken }
        guard archiveIsAsSeen() else {
            throw TrackerRefusal.writeFailed("the archive index changed since it was read")
        }
        return archive
    }

    /// Writes `archive` as the index, for the change's own commit.
    func rewriteArchive(_ archive: TrackerArchive) throws {
        let data = archive.rendered()
        try writeIndex(data)
        keep(archive, seen: TrackerArchive.blobHash(data))
    }

    // MARK: Git

    private func gitState() -> TrackerGitState {
        guard TrackerHistory.git() != nil else { return .missing }
        // Asked once per desk, until the tracker is ready; a tracker the
        // project's git took is asked again on every reading, so that
        // untracking it is seen without a restart.
        let ask = !(current.exists ? prepared : homePrepared) || current.git == .inProjectGit
        if ask, current.hasHome, TrackerHistory.isTrackedByProject(project) {
            return .inProjectGit
        }
        return .ok
    }

    /// An old tracker without a history gets one: its number and an empty
    /// index first, so the first commit holds them (the number is the
    /// highest the scan sees: folders, links and the file).
    private func startHistory() throws {
        guard !TrackerHistory.hasCommits(history) else {
            // The Finder's files an older build committed leave it.
            TrackerHistory.untrackFinderFiles(history)
            return
        }
        if current.lastNumber != current.highestNumber {
            try commit("\(current.highestNumber)\n", file: TrackerScan.lastNumberFile, folder: "")
        }
        if !exists(absolute(TrackerArchive.fileName)) {
            try commit("", file: TrackerArchive.fileName, folder: "")
        }
        try startTrackerHistory()
        current = scanned()
    }

    // MARK: The number

    /// On a helper's first preparation, `.last-number` is the highest of
    /// the file, its version in `HEAD` as it was before the preparation
    /// committed anything (`kept`), the index's numbers and the live
    /// folders' and links' numbers (`highestNumber`) and the highest this
    /// desk saw (`numberSeen`); one that is gone, not
    /// a number or lower is written and committed. Later only one gone or
    /// not a number is. A history that never had the file, as the
    /// previous version's often did not, still has the others. Only a
    /// tracker with items that none of them proves anything for gives out
    /// no number (`numberUnknown`).
    private func restoreLastNumber(kept: Int?, first: Bool) throws {
        let disk = current.lastNumber
        // A helper already running refuses a number that is taken instead
        // (`numberUnknown`): only a file gone is written again then.
        guard first || disk == nil else { return }
        let archived = current.archive?.rows.map(\.number).max()
        let folders = current.highestNumber > 0 ? current.highestNumber : nil
        // The highest this desk saw counts too: the file gone outside, a
        // commit may have taken its loss into `HEAD` before a scan saw it.
        let proofs = [disk, kept, archived, folders, numberSeen].compactMap { $0 }
        if proofs.isEmpty, !current.items.isEmpty || !current.aliases.isEmpty { return }
        let number = proofs.max() ?? 0
        guard number != disk else { return }
        try commit("\(number)\n", file: TrackerScan.lastNumberFile, folder: "")
        try historyCommit("Restore the last number")
        current = scanned()
    }

    // MARK: The archive index

    /// `archive.jsonl` as it is on disk: nil when there is none, or what is
    /// there is not a regular file.
    private func archiveBytes() -> Data? {
        let path = absolute(TrackerArchive.fileName)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    /// Whether the file is what the desk last read or wrote.
    private func archiveIsAsSeen() -> Bool {
        archiveChecked && archiveBytes().map(TrackerArchive.blobHash) == archiveSeen
    }

    /// Reads the index when its file changed since the desk last saw it. A
    /// file that does not read, or one gone that the history knew, comes
    /// back as its last version that reads, written and committed; with
    /// none, the index is broken, and what is on disk stays as it is. One
    /// neither on disk nor in the history is an old tracker's: it starts
    /// empty, and a stale `.last-number` rises to the highest number in
    /// the same commit.
    private func readArchive() throws {
        let bytes = archiveBytes()
        let seen = bytes.map(TrackerArchive.blobHash)
        if archiveChecked, seen == archiveSeen { return }
        if let bytes, let archive = TrackerArchive.parse(bytes) {
            keep(archive, seen: seen)
            return
        }
        let name = TrackerArchive.fileName
        let log = TrackerHistory.fileLog(history, path: Self.inHistory(name))
        if bytes == nil, log.isEmpty {
            // An old tracker's first preparation, its history begun by the
            // previous version: that wrote `.last-number` only when it
            // removed an item, so the file may be below a live folder.
            if let last = current.lastNumber, last < current.highestNumber {
                try commit("\(current.highestNumber)\n", file: TrackerScan.lastNumberFile, folder: "")
            }
            try writeArchive(TrackerArchive(rows: []), message: "Start the archive index")
            return
        }
        for revision in ["HEAD"] + log {
            guard let data = TrackerHistory.show(history, revision: revision, path: Self.inHistory(name)),
                let found = TrackerArchive.parse(data)
            else { continue }
            try writeArchive(found, message: "Restore the archive index")
            return
        }
        current.archive = nil
        current.archiveWritable = false
        archiveSeen = seen
        archiveChecked = true
    }

    private func keep(_ archive: TrackerArchive, seen: String?) {
        current.archive = archive
        current.archiveWritable = true
        archiveSeen = seen
        archiveChecked = true
    }

    /// Writes the index whole, in its canonical form, with no commit of the
    /// history: the move of routines apart commits once (task 426).
    func writeArchiveForMove(_ archive: TrackerArchive) throws {
        let data = archive.rendered()
        try commit(String(decoding: data, as: UTF8.self), file: TrackerArchive.fileName, folder: "")
        keep(archive, seen: TrackerArchive.blobHash(data))
    }

    /// Writes the index whole, in its canonical form, and commits it.
    private func writeArchive(_ archive: TrackerArchive, message: String) throws {
        let data = archive.rendered()
        try commit(String(decoding: data, as: UTF8.self), file: TrackerArchive.fileName, folder: "")
        keep(archive, seen: TrackerArchive.blobHash(data))
        try historyCommit(message)
        current = scanned()
    }

    // MARK: Closing into the archive

    /// The temporary file the index is written to before `rename`; one left
    /// by a crash is never the index.
    private static let indexTemporary = TrackerArchive.fileName + ".tmp"

    /// Step 5: every closed folder the scan finds goes into the archive,
    /// after `prepare` settled a closing cut short and read the index. A
    /// folder that does not go is logged and stays for the next time: the
    /// tracker is read and changed meanwhile. A failure that leaves the
    /// index on disk unlike the one read (its cleanup could not be undone)
    /// stops the rest: the next would write its rows over that index.
    func finishArchiving() {
        for set in pendingSets() {
            do {
                // No change, so no workflow: the rows wait for the fill.
                try archiveClosed(set, workflow: nil)
            } catch {
                Self.log.error(
                    "A closed folder did not go into the archive: \(String(describing: error), privacy: .public)"
                )
                if !archiveIsAsSeen() { break }
            }
        }
    }

    /// `closedSets` and `closedReleases` without the sets a folder of which
    /// is stuck (`archivingStuck`) and unchanged since. A stuck folder that
    /// changed, or is no longer closed, is forgotten, and tried again.
    func pendingSets() -> [[TrackerItem]] {
        let sets = closedSets() + closedReleases()
        let closed = Set(sets.flatMap { Self.outermost(of: $0).map(\.folder) })
        for folder in archivingStuck.keys where !closed.contains(folder) {
            archivingStuck[folder] = nil
        }
        return sets.filter { set in
            !Self.outermost(of: set).contains { item in
                guard let stuck = archivingStuck[item.folder] else { return false }
                if ArchivingStuck(folder: absolute(item.folder)) == stuck { return true }
                archivingStuck[item.folder] = nil
                return false
            }
        }
    }

    /// The items of `set` whose folders are not inside another's: an
    /// epic's tasks go with its folder.
    static func outermost(of set: [TrackerItem]) -> [TrackerItem] {
        set.filter { item in !set.contains { item.folder.hasPrefix($0.folder + "/") } }
    }

    /// Remembers `folder` as stuck with what is in it now, or with what
    /// was in it before the check that refused it (`seen`), and says why
    /// once (a `why` of nil leaves it to the caller's refusal): until the
    /// folder changes, `pendingSets` passes it over.
    private func stick(_ folder: String, why: String?, seen: ArchivingStuck? = nil) {
        hooks.beforeSticking?(self, folder)
        archivingStuck[folder] = seen ?? ArchivingStuck(folder: absolute(folder))
        if let why { Self.log.error("\(why, privacy: .public); it is tried again once it changes") }
    }

    /// The closed folders the scan finds, as `archiveClosed` takes them: an
    /// epic closed with all its tasks done or dropped, and every other
    /// task done or dropped alone. An epic closed with a task still open
    /// stays; so does an item with a broken header or a twin, and one whose
    /// number the index already has. Nothing while the index is broken.
    func closedSets() -> [[TrackerItem]] {
        guard current.archiveWritable, let archive = current.archive else { return [] }
        func closed(_ task: TrackerItem) -> Bool {
            !task.duplicate && !task.headerBroken && task.isClosedTaskOrRoutine
        }
        func free(_ item: TrackerItem) -> Bool { archive.row(item.number) == nil }
        var sets: [[TrackerItem]] = []
        var taken = Set<Int>()
        for epic in current.items
        where epic.isEpic && epic.closed != nil && !epic.duplicate && !epic.headerBroken {
            let tasks = current.items.filter { $0.epic == epic.number && !$0.isEpic && !$0.isRelease }
            let set = [epic] + tasks
            guard tasks.allSatisfy(closed), set.allSatisfy(free) else { continue }
            sets.append(set)
            taken.formUnion(set.map(\.number))
        }
        for task in current.items
        where !task.isEpic && !task.isRelease && closed(task) && free(task) && !taken.contains(task.number) {
            sets.append([task])
        }
        return sets
    }

    /// Each live release whose header is closed and whose number the index
    /// has not, alone, as `closeRelease` takes it into the archive: one
    /// whose archiving broke after `closed` was committed is finished on
    /// the next pass. Apart from `closedSets`, which are sets of tasks.
    /// Nothing while the index is broken.
    func closedReleases() -> [[TrackerItem]] {
        guard current.archiveWritable, let archive = current.archive else { return [] }
        return current.items
            .filter { item in
                item.isRelease && item.closed != nil && !item.duplicate && !item.headerBroken
                    && archive.row(item.number) == nil
            }
            .map { [$0] }
    }

    /// Steps 3 and 4 of «Закрытие» for `items`, a closed task or a closed
    /// epic with its tasks, its lead first: a commit that snapshots them,
    /// checked whole; then their rows in the index, their folders and the
    /// links into them gone, in one commit. Answers what went, as it was
    /// before the folders did. A snapshot that stays incomplete refuses with
    /// the folders in place and the status committed; a failure after the
    /// index was written brings the index and the folders back as the
    /// snapshot has them, or, when that fails too, leaves them to
    /// `settleArchiving`. An index on disk unlike the one the desk read is
    /// refused before anything is written. Nil, with the folders live and
    /// closed and the reason in the log, when a folder holds a git
    /// repository of its own, or changed while it went (`takeAway`): the
    /// change itself stands.
    @discardableResult
    func archiveClosed(_ items: [TrackerItem], workflow: TrackerWorkflowChoice?) throws -> TrackerArchived? {
        if let lead = items.first { hooks.beforeArchiving?(self, lead.folder) }
        try requireWritableArchive()
        guard let archive = current.archive, let lead = items.first else {
            throw TrackerRefusal.archiveBroken
        }
        // The rows are added to the index the desk read: one on disk that
        // is not it (a cleanup cut short, an edit) would lose its own rows
        // when the new index is written over it.
        guard archiveIsAsSeen() else {
            throw TrackerRefusal.writeFailed("the archive index changed since it was read")
        }
        for item in items where archive.row(item.number) != nil {
            throw TrackerRefusal.writeFailed("item \(item.number) is in the archive already")
        }
        let what = "\(Self.kind(of: lead).rawValue) \(lead.number)"
        let folders = items.map(\.folder)
        // The folders as they lie before git is asked about them: a folder
        // stuck for a file git ignores is remembered so, and a change made
        // between the check and the remembering (an atomic write's file
        // renamed away) tries it again (codex review 2026-12-06, round 2,
        // finding 1).
        var seen: [String: ArchivingStuck] = [:]
        for folder in folders { seen[folder] = ArchivingStuck(folder: absolute(folder)) }
        // A name changed only in case, which git does not see on a volume
        // blind to case, goes into the snapshot by its new spelling (offers
        // 16 and 17 of task 174).
        try TrackerHistory.respell(history, folders: folders.map(Self.inHistory))
        var snapshot = ""
        var taken: [TrackerItem] = []
        do {
            // Step 4 asks again: an edit made after the snapshot goes into a
            // second one, never away with the folder.
            for round in 1...2 {
                snapshot = try snapshotting(
                    folders, message: "Close \(what): \(lead.title)", lead: lead.folder, seen: seen)
                hooks.afterSnapshot?(self, lead.folder)
                // The folders as the snapshot holds them, read before the check
                // that says so.
                current = scanned()
                taken = try items.map { item in
                    guard let fresh = current.item(item.number) else { throw TrackerRefusal.noSuchItem(item.number) }
                    // Reopened by an edit outside meanwhile: it stays live.
                    let closed =
                        fresh.isEpic || fresh.isRelease ? fresh.closed != nil : fresh.isClosedTaskOrRoutine
                    guard closed, !fresh.headerBroken else {
                        throw TrackerRefusal.writeFailed("\(fresh.folder) was reopened meanwhile")
                    }
                    return fresh
                }
                guard let dirty = try firstUnclean(folders) else { break }
                if round == 2 { throw incomplete(dirty, of: folders, seen: seen) }
            }
            // A save going on, whatever git made of its file: a line of the
            // owner's own may take it in, and the folder would go from under
            // the writer (codex review 2026-12-06, round 6, finding 1).
            for folder in folders where !folders.contains(where: { folder.hasPrefix($0 + "/") }) {
                guard let save = Self.atomicWriteFile(in: absolute(folder)) else { continue }
                stick(folder, why: nil, seen: seen[folder])
                throw ArchivingHeld(reason: "\(folder)/\(save) is a save going on; it is tried again once it changes")
            }
        } catch let held as ArchivingHeld {
            // The item is closed: the change that closed it stands, and
            // what follows from it (a waiting task woken) with it (round 5,
            // finding 4).
            Self.log.error(
                "\(what, privacy: .public) stays live, out of the archive for now: \(held.reason, privacy: .public)")
            return nil
        }

        // An epic's tasks go with its folder.
        let outermost = Self.outermost(of: taken)
        // What each folder is in the snapshot, read before anything goes,
        // and the folder compared with it before the index or the folder
        // is touched; it is compared again once moved aside (`takeAway`).
        // One holding a git repository of its own stays live: the snapshot
        // keeps only a link to that repository, whose files and history
        // would go with it. One unlike its snapshot as it lies (git's
        // attributes made its blobs other than its bytes) stays live too.
        // Neither is tried again until it changes (`pendingSets`): each try
        // would only touch the folder and the index for nothing.
        var held: [String: TrackerFolderContent] = [:]
        for item in outermost {
            let content = try TrackerFolderContent.inCommit(
                root: history, commit: snapshot, folder: Self.inHistory(item.folder))
            if let nested = content.repositories.first {
                stick(
                    item.folder,
                    why:
                        "\(what) stays live, out of the archive: \(item.folder)/\(nested) is a git repository of its own",
                    seen: seen[item.folder])
                return nil
            }
            let found = try? TrackerFolderContent.onDisk(absolute(item.folder), hashLength: snapshot.count)
            guard found == content else {
                // Changed since the snapshot, git says so too: the next
                // preparation snapshots the change. Unlike it with git
                // seeing nothing changed: it stays so.
                // Remembered as it was before git was asked: a save that
                // ended meanwhile tries it again (round 5, finding 3).
                if try firstUnclean([item.folder]) == nil {
                    stick(
                        item.folder,
                        why: "\(what) stays live, out of the archive: \(item.folder) is not as its snapshot holds it",
                        seen: seen[item.folder])
                } else {
                    Self.log.error(
                        "\(what, privacy: .public) stays live, out of the archive for now: \(item.folder, privacy: .public) changed")
                }
                return nil
            }
            held[item.folder] = content
        }

        let rows = taken.map { item in
            Self.row(for: item, commit: snapshot, cycle: workflow.map { Self.archiveStages(of: item, in: $0) })
        }
        let updated = archive.adding(rows)
        let data = updated.rendered()
        try writeIndex(data)
        archivingTaken = [:]
        takenModes = [:]
        // What this archiving took is its own: kept past it, it held a
        // task's paths until the next one (offer 9 of task 174). A
        // rollback left to a preparation keeps `archivingTaken`.
        defer {
            lastTaken = []
            takenModes = [:]
        }
        do {
            for item in outermost {
                hooks.beforeTakingAway?(self, item.folder)
                guard let real = realPath(absolute(item.folder)) else {
                    throw TrackerRefusal.writeFailed("could not remove \(item.folder)")
                }
                try dropAliases(of: item.folder, real: real) {
                    try takeAway(item.folder, holding: held[item.folder] ?? TrackerFolderContent(), as: snapshot)
                }
            }
            hooks.beforeArchiveCommit?(self, lead.folder)
            // A folder made again at its place after `takeAway` let go of
            // it would go into the commit beside its row (round 2, finding
            // 6): the archiving does not stand, and the rollback fills the
            // folder from the snapshot.
            if let again = outermost.first(where: { Self.isFolder(absolute($0.folder)) }) {
                throw ArchivingKept(reason: "\(again.folder) was made again before the archive's commit")
            }
            try historyCommit("Archive \(what)")
        } catch {
            // The folders stay live: what went of them comes back as the
            // snapshot has it, beside whatever is in them now: of a folder
            // back at its place only the files taken of it, of one gone
            // from it all that is missing (round 4, findings 4, 6 and 10);
            // and then the
            // index as `HEAD` has it, so the number is in one place and
            // nothing written into them is lost. A folder that cannot come
            // back leaves the index alone, the number in its rows; that, or
            // an index that cannot come back, leaves the cleanup to
            // `settleArchiving`, and the index on disk unlike the one read
            // stops every other archiving until then.
            let stopped = hooks.leavesCutShort?(self, lead.folder) == true
            var restored = !stopped
            for item in outermost where !stopped {
                do {
                    try TrackerHistory.restoreMissing(
                        history, folder: Self.inHistory(item.folder), only: archivingTaken[item.folder], modes: modes(in: item.folder),
                        rescuing: true)
                } catch let restoring {
                    restored = false
                    Self.log.error(
                        "\(item.folder, privacy: .public) did not come back from a cut-short archiving: \(String(describing: restoring), privacy: .public)"
                    )
                }
            }
            // A task back that the scan does not read, its header a link
            // whose target is not there yet, would lose its number with the
            // row (round 4, finding 2), each task in an epic as well as the
            // epic (round 5, finding 1): the rows stay, and the preparation
            // settles them once the tasks read.
            let fresh = scanned()
            if restored, let unread = rows.first(where: { fresh.item($0.number) == nil }) {
                restored = false
                Self.log.error(
                    "\(unread.path, privacy: .public) came back from a cut-short archiving, but its task does not read: its row stays")
            }
            // A folder a writer renamed only in case goes into the next
            // snapshot by the writer's spelling: `respell` (round 5, finding
            // 6; offers 16 and 17 of task 174).
            if restored {
                do {
                    try TrackerHistory.restore(history, paths: [Self.inHistory(TrackerArchive.fileName)])
                } catch let restoring {
                    restored = false
                    Self.log.error(
                        "\(what, privacy: .public) did not come back from a cut-short archiving: \(String(describing: restoring), privacy: .public)"
                    )
                }
            }
            current = scanned()
            // A folder that changed while it went stays live, and is closed
            // again by the next preparation, its change in the snapshot.
            if restored, let kept = error as? ArchivingKept {
                Self.log.error(
                    "\(what, privacy: .public) stays live, out of the archive for now: \(kept.reason, privacy: .public)")
                return nil
            }
            if let kept = error as? ArchivingKept { throw TrackerRefusal.writeFailed(kept.reason) }
            throw error
        }
        keep(updated, seen: TrackerArchive.blobHash(data))
        current = scanned()
        return TrackerArchived(items: taken, rows: rows)
    }

    /// The hidden name, in `.saqlume/tracker`, a folder going into the archive is
    /// moved aside to: `.archiving-<number>-<random>`, short and never one
    /// already there, so that nothing left by an earlier archiving stands
    /// in its way. A dot name, which the scan does not read. Beside it,
    /// `<name>.place` says where the folder came from, for an archiving cut
    /// short (`restoreArchivingLeftovers`).
    private func archivingAside(_ folder: String) -> String? {
        let last = String(folder.split(separator: "/").last ?? "")
        let number = TrackerFolderName(last).map { String($0.number) } ?? "item"
        for _ in 0..<8 {
            let name = Self.archivingPrefix + number + "-" + String(UInt32.random(in: .min ... .max), radix: 36)
            guard !exists(absolute(name)), !exists(absolute(name + Self.placeSuffix)),
                !exists(absolute(name + Self.trashSuffix))
            else { continue }
            let made = open(absolute(name + Self.placeSuffix), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
            guard made >= 0 else { continue }
            let bytes = Array(folder.utf8)
            let written = bytes.withUnsafeBytes { Libc.write(made, $0.baseAddress, $0.count) }
            close(made)
            guard written == bytes.count else {
                unlink(absolute(name + Self.placeSuffix))
                return nil
            }
            return name
        }
        return nil
    }

    private static let archivingPrefix = ".archiving-"
    private static let placeSuffix = ".place"

    /// Takes `folder` away for the archive: moved aside first, so that
    /// nothing written under its name from then on goes with it; then the
    /// folder moved aside is compared with its snapshot (`held`, of the
    /// commit `snapshot`). The same, and nothing at its place again, it is
    /// deleted file by file, each compared once more as it goes
    /// (`takeApart`). Otherwise, or when something in it changed as it
    /// went, nothing more is: it comes back to its place, or, when its
    /// place was taken again meanwhile, stays aside under its hidden name,
    /// said in the log, what went of it coming back into it from the
    /// snapshot; either is `ArchivingKept`, and the archiving is undone,
    /// what went of it coming back from the snapshot. A folder made again
    /// at its place while it was taken apart keeps the archiving from
    /// standing too (review finding 7): the number would be both live and
    /// archived.
    private func takeAway(_ folder: String, holding held: TrackerFolderContent, as snapshot: String) throws {
        let place = absolute(folder)
        lastTaken = []
        guard let asideName = archivingAside(folder) else {
            throw TrackerRefusal.writeFailed("could not move \(folder) aside")
        }
        let aside = absolute(asideName)
        let placeFile = aside + Self.placeSuffix
        guard Self.renameExclusively(place, aside) else {
            unlink(placeFile)
            throw TrackerRefusal.writeFailed("could not move \(folder) aside")
        }
        hooks.afterMovingAside?(self, folder)
        let found = try? TrackerFolderContent.onDisk(aside, hashLength: snapshot.count)
        if found == held, !exists(place) {
            hooks.beforeTakingApart?(self, folder)
            switch takeApart(aside, as: folder, holding: held, hashLength: snapshot.count) {
            case .gone:
                unlink(placeFile)
                // The rollback fills the folder made again from the
                // snapshot. A file or a link at its place is a writer's,
                // and stays; the folder went, and the archiving stands
                // (round 2, finding 5).
                if Self.isFolder(place) {
                    throw ArchivingKept(reason: "\(folder) was made again while it went into the archive")
                }
                return
            case .changed:
                // What is left of it comes back below, and the rollback
                // fills in the rest from the snapshot.
                break
            case .failed:
                if !exists(place), Self.renameExclusively(aside, place) {
                    unlink(placeFile)
                    archivingTaken[folder] = lastTaken
                } else {
                    keepAside(asideName, of: folder, snapshot: snapshot)
                }
                throw TrackerRefusal.writeFailed("could not remove \(folder)")
            }
        }
        if !exists(place), Self.renameExclusively(aside, place) {
            unlink(placeFile)
            archivingTaken[folder] = lastTaken
            throw ArchivingKept(reason: "\(folder) changed while it went into the archive")
        }
        keepAside(asideName, of: folder, snapshot: snapshot)
        throw ArchivingKept(
            reason: "\(folder) was made again while it went into the archive; the folder that went is kept at \(asideName)")
    }

    /// Whether a folder, not a link to one, is at `path`.
    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// Keeps the folder moved aside as `asideName`, its place taken again:
    /// no longer a leftover to put back, whatever becomes of its place. The
    /// files taken of it come back into it from the snapshot, so that
    /// whoever holds it open finds it whole (review finding 7). One a
    /// writer moved away from its hidden name got them back where it is
    /// now (`renamed`), and nothing is made at the name (round 4, finding
    /// 6).
    ///
    /// When they cannot all come back, a note beside it, `<name>.missing`,
    /// says which, of which snapshot, and each preparation tries again
    /// until they are in (round 5, finding 5).
    private func keepAside(_ asideName: String, of folder: String, snapshot: String) {
        unlink(absolute(asideName + Self.placeSuffix))
        asideLogged.insert(asideName)
        guard Self.isFolder(absolute(asideName)) else { return }
        let modes = modes(in: folder)
        do {
            try TrackerHistory.restoreMissing(
                history, folder: Self.inHistory(folder), into: absolute(asideName), only: lastTaken, modes: modes, rescuing: true)
        } catch {
            Self.log.error(
                "\(asideName, privacy: .public) did not get back what went of it: \(String(describing: error), privacy: .public)"
            )
            var fields = [snapshot, folder]
            for path in lastTaken.sorted() {
                fields += [String(modes[path] ?? 0, radix: 8), path]
            }
            // A folder's, by its path after a slash: made again, it gets
            // its mode back (round 7, finding 5).
            for (path, mode) in modes.sorted(by: { $0.key < $1.key }) where !lastTaken.contains(path) {
                fields += [String(mode, radix: 8), "/" + path]
            }
            let note = Data(fields.joined(separator: "\0").utf8)
            if (try? note.write(to: URL(fileURLWithPath: absolute(asideName + Self.missingSuffix)), options: .atomic)) == nil {
                Self.log.error("\(asideName, privacy: .public): the note of what it misses was not written")
            }
        }
    }

    /// The note beside a folder kept aside of the files that did not come
    /// back into it (`keepAside`).
    static let missingSuffix = ".missing"

    /// Tries again to bring back what a folder kept aside misses, by its
    /// note `name`; the note goes once they are in, or once the folder is
    /// gone from its hidden name, its writer having moved it.
    private func refillKeptAside(_ name: String) {
        let aside = String(name.dropLast(Self.missingSuffix.count))
        guard let note = FileManager.default.contents(atPath: absolute(name)) else { return }
        let fields = note.split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        guard fields.count >= 2, fields.count % 2 == 0, fields[0].count >= 40,
            fields[0].allSatisfy(\.isHexDigit), TrackerHistory.isSafe(fields[1])
        else { return }
        guard Self.isFolder(absolute(aside)) else {
            unlink(absolute(name))
            return
        }
        var only: Set<String> = []
        var modes: [String: mode_t] = [:]
        for index in stride(from: 2, to: fields.count, by: 2) {
            var path = fields[index + 1]
            if path.hasPrefix("/") {
                path.removeFirst()
            } else {
                only.insert(path)
            }
            if let mode = mode_t(fields[index], radix: 8), mode != 0 { modes[path] = mode }
        }
        do {
            try TrackerHistory.restoreMissing(
                history, folder: Self.inHistory(fields[1]), into: absolute(aside), only: only, revision: fields[0], modes: modes,
                rescuing: true)
            unlink(absolute(name))
        } catch {
            guard !asideLogged.contains(name) else { return }
            asideLogged.insert(name)
            Self.log.error(
                "\(aside, privacy: .public) still misses what went of it: \(String(describing: error), privacy: .public)")
        }
    }

    /// The modes the files taken of `folder` had, by path relative to it.
    private func modes(in folder: String) -> [String: mode_t] {
        var found: [String: mode_t] = [:]
        for (path, mode) in takenModes where path.hasPrefix(folder + "/") {
            found[String(path.dropFirst(folder.count + 1))] = mode
        }
        return found
    }

    /// How taking a folder apart ended (`takeApart`).
    enum TakingApart: Equatable {
        /// Every file of it went, each as its snapshot holds it, and the
        /// folder with them.
        case gone
        /// Something in it is not as the snapshot holds it, or came after
        /// it was looked at: that stays in the folder, and the folder stays.
        case changed
        /// The disk refused to move, read or remove something; nothing
        /// written is lost, except where the log says otherwise.
        case failed
    }

    /// The folder beside a folder moved aside that each of its files goes
    /// through on its way out (`takeApart`); no one else knows it.
    static let trashSuffix = ".trash"

    /// Whether `name` is a trash `takeApart` makes, exactly as
    /// `archivingAside` writes it: `.archiving-`, a number or `item`, `-`, a
    /// 32-bit number in base 36, `.trash`; no one else's folder by a like
    /// name (task 174, review finding 11, round 2 finding 9).
    static func isArchivingTrash(_ name: String) -> Bool {
        name.hasSuffix(trashSuffix) && isArchivingAside(String(name.dropLast(trashSuffix.count)))
    }

    /// Whether `name` is a folder moved aside as `archivingAside` names
    /// it: `.archiving-`, a number above zero or `item`, `-`, a 32-bit
    /// number in base 36 (round 3, finding 11).
    /// Whether `text` is what `archivingAside` writes beside `aside`: the
    /// path of a task's or an epic's folder, a task in an epic at most,
    /// each name numbered, the last by the aside's number. A note of an
    /// `item` aside, whose path says nothing so sure, is never taken for
    /// the desk's (round 6, finding 5).
    static func isPlaceNote(_ text: String, of aside: String) -> Bool {
        guard let number = asideNumber(aside) else { return false }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count), parts.allSatisfy({ TrackerFolderName($0) != nil }) else { return false }
        return TrackerFolderName(parts[parts.count - 1])?.number == number
    }

    /// The number of the folder moved aside as `name`; nil for a name the
    /// desk does not make, or `item`'s (round 4, finding 12).
    static func asideNumber(_ name: String) -> Int? {
        guard isArchivingAside(name) else { return nil }
        return Int(name.dropFirst(archivingPrefix.count).prefix { $0 != "-" })
    }

    static func isArchivingAside(_ name: String) -> Bool {
        guard name.hasPrefix(archivingPrefix) else { return false }
        let parts = name.dropFirst(archivingPrefix.count).split(separator: "-", omittingEmptySubsequences: false)
            .map(String.init)
        guard parts.count == 2,
            parts[0] == "item" || Int(parts[0]).map { $0 > 0 && String($0) == parts[0] } == true
        else { return false }
        return UInt32(parts[1], radix: 36).map { String($0, radix: 36) } == parts[1]
    }

    /// Deletes the folder moved aside at `aside` file by file, so that
    /// nothing written into it after it was compared with its snapshot
    /// (`held`) goes with it (task 174): a writer holding the folder or a
    /// file in it open writes there by its descriptor, not by its old place.
    ///
    /// The folder is walked by descriptors, each one opened without
    /// following a link and checked to be the folder listed, so a folder
    /// renamed or swapped for a link meanwhile is a change, never a way
    /// out of it (review findings 8 and 12). Each file is moved into the
    /// folder's trash, where no one writes by name, and read there whole
    /// between two looks at its stamp (size, time of change) that agree,
    /// so a write during the reading is never read half (finding 1); it is
    /// compared with its snapshot. Then its name is unlinked, and the file
    /// is read once more by the descriptor the desk holds: the last look
    /// comes after the file has no name, so a write made through a
    /// descriptor held open up to then is seen. A file unlike its snapshot
    /// goes back to its name; one written after its name went is cloned
    /// again in the trash and put back from there; either only where
    /// nothing is at its name, else it stays in the trash, said in the log.
    /// Each folder goes by `rmdir`, which a name made in it after it was
    /// listed keeps; when the Finder's files are all that came, they go and
    /// it is tried again (finding 9). Only a write through a descriptor
    /// after the last look is lost, as with any file deleted under the
    /// writer. A file the snapshot holds that a writer deleted meanwhile is
    /// not missed: the archive keeps it.
    private func takeApart(
        _ aside: String, as folder: String, holding held: TrackerFolderContent, hashLength: Int
    ) -> TakingApart {
        let trashPath = aside + Self.trashSuffix
        guard mkdir(trashPath, 0o700) == 0 else {
            Self.log.error(
                "Could not make the trash of \(folder, privacy: .public): \(String(cString: strerror(errno)), privacy: .public)")
            return .failed
        }
        let trash = open(trashPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        let top = open(aside, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        defer {
            if top >= 0 { close(top) }
            if trash >= 0 { close(trash) }
            if rmdir(trashPath) != 0 {
                Self.log.error(
                    "A file of \(folder, privacy: .public) that changed as it went into the archive is kept at \(trashPath, privacy: .public)"
                )
            }
        }
        guard trash >= 0, top >= 0 else { return .failed }
        let walk = TakingApartWalk(folder: folder, held: held, hashLength: hashLength, trash: trash)
        let ended = takeApart(top, at: AT_FDCWD, aside, relative: "", walk)
        lastTaken = walk.taken.paths
        for (inner, mode) in walk.taken.modes { takenModes[folder + "/" + inner] = mode }
        guard ended == .gone else { return ended }
        return Self.removeEmpty(AT_FDCWD, aside, top)
    }

    /// What every step of one `takeApart` shares.
    private struct TakingApartWalk {
        let folder: String
        let held: TrackerFolderContent
        let hashLength: Int
        let trash: Int32
        /// Every file taken so far and not put back, relative to the
        /// folder.
        let taken = TakenPaths()
    }

    /// The files a `takeApart` took and did not put back, relative to the
    /// folder.
    private final class TakenPaths {
        var paths: Set<String> = []
        /// The mode each had, by the same paths.
        var modes: [String: mode_t] = [:]
    }

    /// Takes everything in the folder open at `directory`, `relative` to
    /// the folder going, out; `.gone` once it is empty. Before each name
    /// the folder is checked to be still at `name` in `parent`: one a
    /// writer renamed is a change, and gets back from the snapshot what
    /// was taken of it, where it is now (round 2, finding 7).
    private func takeApart(_ directory: Int32, at parent: Int32, _ named: String, relative: String, _ walk: TakingApartWalk)
        -> TakingApart
    {
        guard let names = Self.names(in: directory) else { return .failed }
        for name in names.sorted() {
            guard Self.isBound(directory, at: parent, named) else {
                return renamed(directory, relative: relative, walk)
            }
            let inner = relative.isEmpty ? name : relative + "/" + name
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                // Gone since the listing, renamed perhaps: what is new in
                // the folder keeps it, and nothing here is taken.
                if errno == ENOENT { continue }
                return .failed
            }
            let ended: TakingApart
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(directory, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else {
                    return [ENOENT, ENOTDIR, ELOOP].contains(errno) ? .changed : .failed
                }
                var opened = stat()
                if fstat(child, &opened) != 0 || opened.st_ino != info.st_ino || opened.st_dev != info.st_dev {
                    ended = .changed
                } else {
                    let inside = takeApart(child, at: directory, name, relative: inner, walk)
                    ended = inside == .gone ? Self.removeEmpty(directory, name, child) : inside
                    // Made again by a rollback, it gets its mode back
                    // (round 6, finding 4).
                    if ended == .gone { walk.taken.modes[inner] = info.st_mode & 0o7777 }
                }
                close(child)
            } else if TrackerHistory.isFinderEntry(directory, name) {
                // The history never holds it.
                ended = unlinkat(directory, name, 0) == 0 || errno == ENOENT ? .gone : .failed
            } else {
                ended = takeOut(name, from: directory, relative: inner, walk)
                if ended == .gone {
                    walk.taken.paths.insert(inner)
                    walk.taken.modes[inner] = info.st_mode & 0o7777
                }
            }
            guard ended == .gone else {
                // A change seen in a folder a writer renamed: it gets back
                // what was taken of it all the same (round 3, finding 8).
                if !Self.isBound(directory, at: parent, named),
                    renamed(directory, relative: relative, walk) == .failed
                {
                    return .failed
                }
                return ended
            }
        }
        guard Self.isBound(directory, at: parent, named) else {
            return renamed(directory, relative: relative, walk)
        }
        return .gone
    }

    /// Whether the folder open at `folder` is the one at `name` in
    /// `parent`, by that very name: on a volume that does not tell case
    /// apart, a folder renamed only in case is found by its old name too,
    /// and only its own name says (round 4, finding 11).
    private static func isBound(_ folder: Int32, at parent: Int32, _ name: String) -> Bool {
        var held = stat()
        var found = stat()
        guard fstat(folder, &held) == 0, fstatat(parent, name, &found, AT_SYMLINK_NOFOLLOW) == 0,
            held.st_ino == found.st_ino, held.st_dev == found.st_dev
        else { return false }
        #if !os(macOS)
        // Linux gives a folder made at once the number of one just removed:
        // the open one, removed, is bound to no name, whatever has its
        // number now (task 108).
        guard held.st_nlink > 0 else { return false }
        #endif
        guard let path = Libc.path(of: folder) else { return true }
        return (path as NSString).lastPathComponent == (name as NSString).lastPathComponent
    }

    /// A folder, the one going or one inside, renamed by a writer as it
    /// was taken apart: the files taken of it, and only those, come back
    /// into it from the snapshot, through its descriptor, wherever it is
    /// now (round 3, findings 9 and 15; round 4, finding 6), so that the
    /// writer finds it whole, and are no longer the rollback's to bring
    /// back, nor a folder's around it (round 4, finding 10). When they
    /// could not all come back they stay the rollback's, at the old name
    /// (round 4, finding 4), and it is `.failed` (round 3, finding 8). A
    /// folder the writer deleted, a package saved anew at its name perhaps,
    /// keeps the writer's choice: what was taken of it is in the snapshot
    /// (round 4, finding 15). Otherwise `.changed`.
    private func renamed(_ directory: Int32, relative: String, _ walk: TakingApartWalk) -> TakingApart {
        let inner = relative.isEmpty ? "" : relative + "/"
        let taken = walk.taken.paths.filter { $0.hasPrefix(inner) }
        guard !taken.isEmpty else { return .changed }
        var held = stat()
        var there = stat()
        #if os(macOS)
        let deleted = false
        #else
        // macOS still names a removed folder by its last path, and what is
        // there now differs; Linux names it "(deleted)", which
        // `Libc.path(of:)` answers nil, and may give the folder made at its
        // name its very number: a removed folder is one the writer deleted
        // (task 108).
        let deleted = fstat(directory, &held) == 0 && held.st_nlink == 0
        #endif
        if deleted || Libc.path(of: directory).map({ path in
            fstat(directory, &held) == 0
                && (lstat(path, &there) == 0
                    ? there.st_ino != held.st_ino || there.st_dev != held.st_dev : errno == ENOENT)
        }) == true {
            walk.taken.paths.subtract(taken)
            return .changed
        }
        let folder = relative.isEmpty ? walk.folder : walk.folder + "/" + relative
        var modes: [String: mode_t] = [:]
        for (path, mode) in walk.taken.modes where path.hasPrefix(inner) { modes[String(path.dropFirst(inner.count))] = mode }
        do {
            try TrackerHistory.restoreMissing(
                history, folder: Self.inHistory(folder), into: directory, only: Set(taken.map { String($0.dropFirst(inner.count)) }),
                modes: modes)
        } catch {
            Self.log.error(
                "\(folder, privacy: .public), renamed as it went into the archive, did not get back what went of it: \(String(describing: error), privacy: .public)"
            )
            return .failed
        }
        walk.taken.paths.subtract(taken)
        return .changed
    }

    /// Removes the empty folder `name` in `parent`, open at `folder`. A
    /// name made in it meanwhile keeps it, unless all such names are the
    /// Finder's, which go, and it is tried again; a folder gone from its
    /// name, or another one at it, is a change (round 2, finding 8).
    private static func removeEmpty(_ parent: Int32, _ name: String, _ folder: Int32) -> TakingApart {
        for _ in 0..<3 {
            guard isBound(folder, at: parent, name) else { return .changed }
            if unlinkat(parent, name, AT_REMOVEDIR) == 0 { return .gone }
            switch errno {
            case ENOTEMPTY, EEXIST:
                guard let names = names(in: folder) else { return .failed }
                for left in names {
                    var info = stat()
                    guard fstatat(folder, left, &info, AT_SYMLINK_NOFOLLOW) == 0,
                        info.st_mode & S_IFMT != S_IFDIR, TrackerHistory.isFinderEntry(folder, left)
                    else { return .changed }
                    guard unlinkat(folder, left, 0) == 0 || errno == ENOENT else { return .failed }
                }
            case ENOENT, ENOTDIR:
                return .changed
            default:
                return .failed
            }
        }
        return .changed
    }

    /// The names in the folder open at `folder`, without `.` and `..`; nil
    /// when it cannot be read.
    private static func names(in folder: Int32) -> [String]? {
        let copy = dup(folder)
        guard copy >= 0 else { return nil }
        guard let listing = fdopendir(copy) else {
            close(copy)
            return nil
        }
        defer { closedir(listing) }
        rewinddir(listing)
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(listing) else { return errno == 0 ? names : nil }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
    }

    /// Takes the file `name` of the folder open at `directory` out through
    /// the trash, when it is as the snapshot holds it (`takeApart`).
    private func takeOut(_ name: String, from directory: Int32, relative: String, _ walk: TakingApartWalk)
        -> TakingApart
    {
        let trash = walk.trash
        // The trash is the desk's own and empty: nothing there is replaced.
        guard renameat(directory, name, trash, name) == 0 else { return errno == ENOENT ? .gone : .failed }
        let expected = walk.held.entries[relative]
        var info = stat()
        // Whatever goes wrong from here, the file goes back first (review
        // finding 13).
        guard fstatat(trash, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            return bringBack(name, from: trash, to: directory, failed: true)
        }
        switch info.st_mode & S_IFMT {
        case S_IFLNK:
            // No one writes a link through a descriptor.
            var target = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let length = readlinkat(trash, name, &target, target.count - 1)
            guard length >= 0 else { return bringBack(name, from: trash, to: directory, failed: true) }
            let bytes = Data(target.prefix(length).map { UInt8(bitPattern: $0) })
            guard
                expected
                    == TrackerFolderContent.Entry(
                        kind: .link, hash: TrackerFolderContent.blobHash(bytes, hashLength: walk.hashLength))
            else { return bringBack(name, from: trash, to: directory) }
            return unlinkat(trash, name, 0) == 0
                ? .gone : bringBack(name, from: trash, to: directory, failed: true)
        case S_IFREG:
            let file = openat(trash, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard file >= 0 else { return bringBack(name, from: trash, to: directory, failed: true) }
            defer { close(file) }
            let read = Self.readSteadily(file, piece: hooks.afterReadingPiece)
            guard case .read(let bytes, let stamp) = read else {
                return bringBack(name, from: trash, to: directory, failed: read == .failed)
            }
            guard
                expected
                    == TrackerFolderContent.Entry(
                        kind: .file, hash: TrackerFolderContent.blobHash(bytes, hashLength: walk.hashLength))
            else { return bringBack(name, from: trash, to: directory) }
            hooks.beforeUnlinkingTaken?(self, walk.folder + "/" + relative)
            guard unlinkat(trash, name, 0) == 0 else {
                return bringBack(name, from: trash, to: directory, failed: true)
            }
            // The last look, the file without a name: what a descriptor
            // held open wrote up to now is in it.
            if case .read(let last, let now) = Self.readSteadily(file, piece: hooks.afterReadingPiece), now == stamp, last == bytes {
                return .gone
            }
            return keepWritten(file, name: name, in: directory, walk)
        default:
            return bringBack(name, from: trash, to: directory)
        }
    }

    /// A file's stamp: what a write to it changes.
    struct FileStamp: Equatable {
        let size: off_t
        let seconds: Int
        let nanoseconds: Int

        init(_ info: stat) {
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    /// What `readSteadily` read.
    enum SteadyRead: Equatable {
        case read(Data, FileStamp)
        /// Written all the while it was read.
        case changing
        case failed
    }

    /// The whole of the file open at `file`, read from its start between
    /// two looks at its stamp that agree, and at its status change time,
    /// which every write moves and no writer sets: a writer putting the
    /// time of change back is seen too (round 2, finding 1). Tried again a
    /// few times when a write came between them.
    static func readSteadily(_ file: Int32, piece: (@Sendable (Int32) -> Void)? = nil) -> SteadyRead {
        for _ in 0..<4 {
            var before = stat()
            guard fstat(file, &before) == 0, let bytes = readWhole(file, piece: piece) else { return .failed }
            var after = stat()
            guard fstat(file, &after) == 0 else { return .failed }
            if FileStamp(before) == FileStamp(after), before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
                before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec
            {
                return .read(bytes, FileStamp(after))
            }
        }
        return .changing
    }

    /// Keeps a file taken out that was written after its name went: a
    /// clone of it is made in the trash, from the descriptor, and put back
    /// at its name only where nothing is (`bringBack`). Without clones on
    /// the volume, a copy is written there, with its mode (review finding
    /// 10). `.changed`; a file that could not be kept is `.failed`, said in
    /// the log.
    private func keepWritten(_ file: Int32, name: String, in directory: Int32, _ walk: TakingApartWalk)
        -> TakingApart
    {
        var info = stat()
        guard fstat(file, &info) == 0 else { return lost(name, walk) }
        if hooks.cannotClone || fclonefileat(file, walk.trash, name, 0) != 0 {
            // Made in the trash, the desk's own: what is unlinked on a
            // failure is the desk's copy and nothing else (review finding
            // 6).
            // A writer writing on all the while: its newest bytes are
            // kept, not the snapshot's (round 2, finding 2).
            let bytes: Data
            switch Self.readSteadily(file, piece: hooks.afterReadingPiece) {
            case .read(let steady, _):
                bytes = steady
            case .changing:
                guard let newest = Self.readWhole(file) else { return lost(name, walk) }
                Self.log.error(
                    "A file written into \(walk.folder, privacy: .public) as it went into the archive, \(name, privacy: .public), was still being written as it was kept")
                bytes = newest
            case .failed:
                return lost(name, walk)
            }
            let made = openat(walk.trash, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard made >= 0 else { return lost(name, walk) }
            let whole = bytes.withUnsafeBytes { Self.writeAll(made, $0) } && fchmod(made, info.st_mode & 0o7777) == 0
            close(made)
            guard whole else {
                unlinkat(walk.trash, name, 0)
                return lost(name, walk)
            }
        }
        return bringBack(name, from: walk.trash, to: directory)
    }

    /// Says in the log that a file written as it went into the archive
    /// could not be kept.
    private func lost(_ name: String, _ walk: TakingApartWalk) -> TakingApart {
        Self.log.error(
            "A file written into \(walk.folder, privacy: .public) as it went into the archive, \(name, privacy: .public), could not be kept: \(String(cString: strerror(errno)), privacy: .public)"
        )
        return .failed
    }

    /// Moves `name` from the trash back into the folder open at `directory`
    /// only where nothing is there: by a rename that refuses a name taken,
    /// or, on a volume without one, by a link. One that cannot go back
    /// stays in the trash, where `takeApart` says so (review finding 4).
    /// `.changed`, or `.failed` for a file the disk would not let go.
    private func bringBack(_ name: String, from trash: Int32, to directory: Int32, failed: Bool = false)
        -> TakingApart
    {
        let refused =
            hooks.cannotRenameExclusively
            ? { errno = ENOTSUP; return true }() : renameatx_np(trash, name, directory, name, UInt32(RENAME_EXCL)) != 0
        if refused, errno == ENOTSUP || errno == EINVAL,
            linkat(trash, name, directory, name, 0) == 0
        {
            unlinkat(trash, name, 0)
        }
        return failed ? .failed : .changed
    }

    /// Writes all of `bytes` to `file`.
    private static func writeAll(_ file: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        var done = 0
        while done < bytes.count {
            let wrote = Libc.write(file, bytes.baseAddress! + done, bytes.count - done)
            if wrote < 0, errno == EINTR { continue }
            guard wrote > 0 else { return false }
            done += wrote
        }
        return true
    }

    /// The whole of the file open at `file`, read from its start; nil when
    /// it cannot be read.
    static func readWhole(_ file: Int32, piece: (@Sendable (Int32) -> Void)? = nil) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var offset: off_t = 0
        while true {
            let read = buffer.withUnsafeMutableBytes { pread(file, $0.baseAddress, $0.count, offset) }
            if read < 0, errno == EINTR { continue }
            guard read >= 0 else { return nil }
            if read == 0 { return data }
            data.append(contentsOf: buffer[0..<read])
            offset += off_t(read)
            piece?(file)
        }
    }

    /// The first regular file by an atomic write's name in `folder`, at
    /// any depth, relative to it; nil when there is none.
    static func atomicWriteFile(in folder: String, relative: String = "") -> String? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return nil }
        // The Finder's file aside, as the folder's stamp leaves it (round
        // 10); a folder by its name is searched (round 11).
        for name in names.sorted() where !TrackerHistory.isFinderFile(folder + "/" + name) {
            let path = folder + "/" + name
            let inner = relative.isEmpty ? name : relative + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            switch info.st_mode & S_IFMT {
            case S_IFREG where TrackerHistory.isAtomicWriteName(name): return inner
            case S_IFDIR:
                if let found = atomicWriteFile(in: path, relative: inner) { return found }
            default: break
            }
        }
        return nil
    }

    /// Drops from a folder the reopen lays out the files of an atomic write
    /// a snapshot took before the history left them out: no save is going
    /// on in them any more, the snapshot keeps their bytes, and one left
    /// would keep the folder out of the archive for good, as a file git
    /// ignores (codex review 2026-12-06, round 2, finding 4). A folder by
    /// that shape is the task's, and stays. One that cannot be dropped
    /// stays too, said in the log: the reopen goes on, and the folder waits
    /// in the list as one holding a save would (round 5, finding 5).
    private func dropAtomicWriteFiles(in folder: String) {
        let path = absolute(folder)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for name in names {
            var info = stat()
            guard lstat(path + "/" + name, &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                dropAtomicWriteFiles(in: folder + "/" + name)
            } else if TrackerHistory.isAtomicWriteName(name), unlink(path + "/" + name) != 0 {
                Self.log.error(
                    "A reopen could not drop \(folder, privacy: .public)/\(name, privacy: .public): \(String(cString: strerror(errno)), privacy: .public)")
            }
        }
    }

    /// What an archiving cut short left moved aside goes back to its place
    /// (its `.place` file) when nothing is there. Otherwise it stays where
    /// it is, said in the log once, and the next commit takes it into the
    /// history: nothing of it is deleted. A `.place` file with no folder is
    /// an archiving cut short before the folder moved, and goes. So does an
    /// empty trash (`takeApart`); one with a file in it, the file it was
    /// taking out when it stopped or one it kept, stays as a folder aside
    /// that cannot go back does.
    private func restoreArchivingLeftovers() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        for name in names where name.hasPrefix(Self.archivingPrefix) {
            if name.hasSuffix(Self.trashSuffix) {
                // Only a trash by the shape the desk makes; anyone else's
                // folder by a like name is left alone.
                guard Self.isArchivingTrash(name) else { continue }
                if rmdir(absolute(name)) == 0 || asideLogged.contains(name) { continue }
                asideLogged.insert(name)
                Self.log.error("\(name, privacy: .public), left by an archiving, stays: a file is in it")
                continue
            }
            if name.hasSuffix(Self.missingSuffix) {
                if Self.isArchivingAside(String(name.dropLast(Self.missingSuffix.count))) { refillKeptAside(name) }
                continue
            }
            if name.hasSuffix(Self.placeSuffix) {
                // Only one beside an aside by the shape the desk makes
                // (round 4, finding 8), saying what `archivingAside` writes:
                // the path of a folder of the aside's number, nothing else
                // (round 5, finding 7).
                let aside = String(name.dropLast(Self.placeSuffix.count))
                if Self.isArchivingAside(aside), !exists(absolute(aside)),
                    let text = try? String(contentsOfFile: absolute(name), encoding: .utf8),
                    Self.isPlaceNote(text, of: aside)
                {
                    unlink(absolute(name))
                }
                continue
            }
            guard Self.isArchivingAside(name) else { continue }
            let placeFile = absolute(name + Self.placeSuffix)
            let folder = (try? String(contentsOfFile: placeFile, encoding: .utf8)) ?? ""
            let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
            let safe = !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
            if safe, !exists(absolute(folder)), Self.renameExclusively(absolute(name), absolute(folder)) {
                unlink(placeFile)
                continue
            }
            guard !asideLogged.contains(name) else { continue }
            asideLogged.insert(name)
            Self.log.error(
                "\(name, privacy: .public), left by an archiving, stays: its place \(folder, privacy: .public) is taken, not known or cannot be reached"
            )
        }
    }

    /// Step 3: commits the tracker and checks that each of `folders` is
    /// whole in the commit; one that is not gets one more commit. Answers
    /// the commit that holds them.
    private func snapshotting(
        _ folders: [String], message: String, lead: String, seen: [String: ArchivingStuck]
    ) throws -> String {
        var snapshot = try historyCommit(message)
        hooks.beforeSnapshotCheck?(self, lead)
        guard let unclean = try firstUnclean(folders) else { return snapshot }
        do {
            snapshot = try historyCommit(message)
        } catch TrackerRefusal.gitFailed(let reason) {
            // Git's reason says which file it could not take.
            throw TrackerRefusal.gitFailed("the snapshot of \(unclean) is incomplete: \(reason)")
        }
        if let dirty = try firstUnclean(folders) {
            throw incomplete(dirty, of: folders, seen: seen)
        }
        return snapshot
    }

    /// The refusal of a snapshot of `folders` that stays incomplete at
    /// `dirty`. A file git ignores keeps it so for as long as it is there:
    /// the folder that holds it is stuck (`archivingStuck`) until it
    /// changes, for every try would only commit again (codex review
    /// 2026-12-01, round 3). So does an atomic write's file: a save going
    /// on, which the archive never deletes (codex review 2026-12-06,
    /// round 4). The folder is remembered as it was before git was asked
    /// (`seen`). That one is `ArchivingHeld`, no refusal: the item is
    /// closed all the same, and the reason logged.
    private func incomplete(_ dirty: String, of folders: [String], seen: [String: ArchivingStuck]) -> Error {
        hooks.beforeHolding?(self, dirty)
        let outer = folders.first { folder in
            (dirty == folder || dirty.hasPrefix(folder + "/"))
                && !folders.contains { folder.hasPrefix($0 + "/") }
        }
        guard let outer else { return Self.incomplete(dirty) }
        if TrackerHistory.holdsIgnored(history, path: Self.inHistory(dirty)) {
            stick(outer, why: nil, seen: seen[outer])
        } else {
            // Git failing to say is a refusal, not a hold (round 8,
            // finding 3).
            let clean: Bool
            do { clean = try TrackerHistory.isClean(history, path: Self.inHistory(dirty)) } catch { return error }
            // Not whole after two commits and as it was seen: git cannot
            // take something in it (a repository of its own with a changed
            // file). Tried again once it changes, not on every read (round
            // 6, finding 6).
            if !clean && ArchivingStuck(folder: absolute(outer)) == seen[outer] {
                stick(outer, why: nil, seen: seen[outer])
                return ArchivingHeld(
                    reason: "\(dirty) is not whole in its commit, a repository of its own in it maybe; it is tried again once it changes")
            }
        }
        // Otherwise changed since it was seen, or clean by now: what kept
        // it so went meanwhile (an atomic write's file renamed away, over
        // another file or not). Held, not stuck: the next preparation
        // tries it again (codex review 2026-12-06, rounds 6 and 7).
        return ArchivingHeld(
            reason: "\(dirty) holds a file git ignores, or a save going on; it is tried again once it changes")
    }

    private static func incomplete(_ folder: String) -> TrackerRefusal {
        .gitFailed("the snapshot of \(folder) is incomplete")
    }

    /// The first of `folders` that is not as `HEAD` has it.
    private func firstUnclean(_ folders: [String]) throws -> String? {
        for folder in folders where !(try TrackerHistory.isClean(history, path: Self.inHistory(folder))) {
            return folder
        }
        return nil
    }

    /// The row of the index for [item], closed, in the snapshot [commit]:
    /// an epic and a release are `closed`, in no epic or release, and of no
    /// kind. [cycle] is the stages it went by (`archiveStages`), nil where
    /// the workflow is not known: the fill completes the row (task 82).
    static func row(for item: TrackerItem, commit: String, cycle: [TrackerArchiveStage]?) -> TrackerArchiveRow {
        let ownCycle = item.isEpic || item.isRelease
        let dropped = item.isRoutine ? item.routine?.status == .dropped : item.status == .dropped
        let kind: TrackerArchiveKind =
            switch item.kind {
            case .task: .task
            case .epic: .epic
            case .release: .release
            case .routine: .routine
            }
        var row = TrackerArchiveRow(
            number: item.number, kind: kind,
            status: ownCycle ? .closed : dropped ? .dropped : .done,
            title: item.title, epic: ownCycle ? nil : item.epic,
            release: ownCycle ? nil : item.release, path: Self.inHistory(item.folder),
            created: item.created, closed: item.closed, commit: commit)
        row.type = ownCycle ? nil : item.type
        if !ownCycle { row.alsoIn = item.alsoIn ?? [] }
        row.tags = item.tags
        row.fields = item.isRelease ? [:] : item.fields
        row.cycle = cycle
        row.stage = item.stage
        row.entered = item.entered
        row.skipped = item.skipped
        row.heldBy = item.heldBy
        row.heldBefore = item.heldBefore
        row.closeOrder = item.closeOrder
        row.routine = item.routineOrigin
        row.once = item.isRoutine && item.routine?.rule?.hasPrefix("once ") == true
        return row
    }

    /// The stages of the cycle [item] goes by in [workflow], as its row keeps
    /// them; none for a kind the workflow gives no cycle.
    static func archiveStages(of item: TrackerItem, in workflow: TrackerWorkflowChoice) -> [TrackerArchiveStage] {
        // A periodic task goes by no stages (task 84).
        if item.isRoutine { return [] }
        return archiveStages(of: kind(of: item), type: item.type, in: workflow)
    }

    /// A task's by its type: the stages it went by (task 104).
    private static func archiveStages(
        of kind: TrackerCycleKind, type: TrackerTaskType?, in workflow: TrackerWorkflowChoice
    ) -> [TrackerArchiveStage] {
        (cycle(of: kind, type: type, in: workflow)?.stages ?? []).map {
            TrackerArchiveStage(
                id: $0.id, name: $0.name, gate: $0.gate, optional: $0.optional,
                gateOnEntry: $0.gateOnEntry)
        }
    }

    // MARK: Filling old rows (task 82)

    /// Completes the rows of the index that have no cycle: a row from before
    /// task 82, one a helper from before it wrote back without the keys, one
    /// archived where no workflow was known. Each takes its kind, tags and
    /// stages from the header of its snapshot (`commit` and `path`), read
    /// from the history without unpacking the folder, and the cycle of its
    /// kind in [workflow], the one of now: the one it closed by is not known
    /// any more. A snapshot that does not read leaves an empty cycle and
    /// nothing else, so the next fill passes the row by. The index is written
    /// for the change's commit; the number of rows it completed, none when
    /// every row has its cycle.
    func fillOldArchiveRows(workflow: TrackerWorkflowChoice?) throws -> Int {
        guard current.archive?.rows.contains(where: { $0.cycle == nil }) == true else { return 0 }
        let archive = try writableArchive()
        let chosen = workflow ?? Self.standardWorkflow
        var filled = 0
        let rows = archive.rows.map { row -> TrackerArchiveRow in
            guard row.cycle == nil else { return row }
            filled += 1
            return Self.filled(row, header: snapshotHeader(of: row), workflow: chosen)
        }
        try rewriteArchive(TrackerArchive(rows: rows))
        return filled
    }

    /// [row] with the keys its snapshot's [header] gives, the cycle of its
    /// kind in [workflow]; with no header, an empty cycle alone.
    static func filled(
        _ row: TrackerArchiveRow, header: TrackerDocument?, workflow: TrackerWorkflowChoice
    ) -> TrackerArchiveRow {
        var row = row
        guard let doc = header else {
            row.cycle = []
            return row
        }
        let kind: TrackerCycleKind
        switch row.kind {
        case .task: kind = .task
        case .epic: kind = .epic
        case .release: kind = .release
        case .routine:
            row.cycle = []
            return row
        }
        if row.kind == .task {
            row.type = doc.taskType
            row.tags = doc.tags
        }
        if row.kind == .task || row.kind == .epic { row.fields = doc.fields }
        row.cycle = archiveStages(of: kind, type: row.type, in: workflow)
        row.stage = doc.stage
        row.entered = doc.entered
        row.skipped = doc.skipped
        return row
    }

    /// The header of [row]'s item file as its snapshot holds it; nil when
    /// the history has no such commit or file.
    private func snapshotHeader(of row: TrackerArchiveRow) -> TrackerDocument? {
        let file =
            switch row.kind {
            case .task: "task.md"
            case .epic: "epic.md"
            case .release: TrackerScan.releaseFile
            // Never read for a routine's row (`filled`), so the name it had
            // before task 393 need not be.
            case .routine: RoutineFormat.file
            }
        guard let data = TrackerHistory.show(history, revision: row.commit, path: row.path.appending(file)) else {
            return nil
        }
        return TrackerFormat.parse(String(decoding: data, as: UTF8.self))
    }

    /// The index written whole through `archive.jsonl.tmp` and `rename(2)`.
    private func writeIndex(_ data: Data) throws {
        let temp = absolute(Self.indexTemporary)
        let failed = TrackerRefusal.writeFailed("could not write \(TrackerArchive.fileName)")
        unlink(temp)
        do {
            try data.write(to: URL(fileURLWithPath: temp), options: .withoutOverwriting)
        } catch {
            unlink(temp)
            throw failed
        }
        guard rename(temp, absolute(TrackerArchive.fileName)) == 0 else {
            unlink(temp)
            throw failed
        }
    }

    // MARK: Reopen and forget

    /// The folder a reopen unpacks item `number`'s snapshot into, inside
    /// `.saqlume/tracker`: a dot name, which the scan does not read.
    static func reopenTemporary(_ number: Int) -> String { reopenPrefix + String(number) }

    private static let reopenPrefix = ".reopen-"

    /// «Вернуть в открытые»: the row's folder comes back from its snapshot
    /// under its last name, last in its epic when that epic is open, else
    /// last at the top; an epic without the folders of its tasks. Its
    /// header is open, with no `closed` and no holder, and the feed says
    /// so; the row goes. One commit (`apply`'s). Something at the name
    /// refuses with nothing touched; a failure on the way leaves the row
    /// and takes the unpacked snapshot away. A task leaves its release when
    /// it is still open, releases on or off, and an acceptance of it is
    /// withdrawn; a closed one keeps its number (the model's Reopen).
    func reopen(number: Int, tip: TrackerMainTip = .own) throws {
        let archive = try writableArchive()
        guard let row = archive.row(number) else { throw TrackerRefusal.noSuchItem(number) }
        // A closed release is not changed: it is what it shipped.
        guard row.kind != .release else { throw TrackerRefusal.noSuchItem(number) }
        // A live folder with the number (one `settleReopening` could not
        // settle) would make it twice.
        if current.item(number) != nil {
            throw TrackerRefusal.writeFailed("item \(number) is in the list already")
        }
        guard TrackerHistory.hasCommit(history, row.commit) else { throw TrackerRefusal.snapshotLost(number) }
        let epic = row.epic.flatMap { current.item($0) }.flatMap { $0.isEpic && !$0.duplicate ? $0 : nil }
        let name = Self.name(of: row.folder)
        // A folder the scan would not read as this item would lose its number.
        guard TrackerFolderName(name)?.number == number else {
            throw TrackerRefusal.writeFailed("the archive keeps item \(number) at \(row.path), not a folder of it")
        }
        let target = Self.join(epic?.folder ?? "", name)
        guard !exists(absolute(target)) else { throw TrackerRefusal.placeTaken(target) }

        let temp = Self.reopenTemporary(number)
        removeTemporary(temp)
        defer { removeTemporary(temp) }
        try unpack(row, into: temp)
        let folder = temp + "/" + row.path.text
        if row.kind == .epic { try dropTaskFolders(in: folder) }
        dropAtomicWriteFiles(in: folder)
        let place = try placement(in: siblings(epic: epic?.number), after: nil, atEnd: true)
        let left = try reopenHeader(of: row, in: folder, order: place.order, tip: tip)
        try renumber(place.renumber)
        // What the reopen itself laid out, to tell it from anything written
        // into the folder once it is back.
        let laidOut = try? TrackerFolderContent.onDisk(absolute(folder))
        guard Self.renameExclusively(absolute(folder), absolute(target)) else {
            let failure = errno
            throw failure == EEXIST || failure == ENOTEMPTY
                ? TrackerRefusal.placeTaken(target)
                : TrackerRefusal.writeFailed("could not move \(row.path) back to \(target)")
        }
        hooks.beforeReopenIndex?(self, target)
        do {
            try rewriteArchive(archive.removing([number]))
        } catch {
            // The row stays, so the folder goes: the number in one place.
            // A folder holding anything the reopen did not lay out stays
            // live instead, and the next preparation finishes the reopen
            // (`settleReopening`): nothing written into it is lost.
            let same = laidOut != nil && (try? TrackerFolderContent.onDisk(absolute(target))) == laidOut
            if same {
                do {
                    try FileManager.default.removeItem(atPath: absolute(target))
                } catch let removal {
                    Self.log.error(
                        "A reopen cut short left \(target, privacy: .public): \(String(describing: removal), privacy: .public)"
                    )
                }
            } else {
                Self.log.error(
                    "A reopen cut short left \(target, privacy: .public) live: something was written into it")
            }
            current = scanned()
            throw error
        }
        current = scanned()
        for release in left { try withdrawAcceptance(release: release, moved: number, cause: .reopened) }
    }

    /// The row's folder in its commit, unpacked into `temp`
    /// (`TrackerHistory.unpack`).
    private func unpack(_ row: TrackerArchiveRow, into temp: String) throws {
        let path = absolute(temp)
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        } catch {
            throw TrackerRefusal.writeFailed("could not create \(temp)")
        }
        try TrackerHistory.unpack(row, root: history, into: path)
    }

    /// An epic comes back alone: the folders of its tasks, and the links
    /// their old names left, are taken out of its snapshot.
    private func dropTaskFolders(in folder: String) throws {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: absolute(folder))) ?? []
        for name in names where TrackerFolderName(name) != nil {
            let path = absolute(folder + "/" + name)
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            let kind = info.st_mode & S_IFMT
            let item = kind == S_IFDIR && (exists(path + "/task.md") || exists(path + "/epic.md"))
            guard kind == S_IFLNK || item else { continue }
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                throw TrackerRefusal.writeFailed("could not take \(name) out of the snapshot")
            }
        }
    }

    /// The header open again: a task's status open, no `closed` and no
    /// holder, the order given; the feed says who reopened it. A task's
    /// releases are its row's in the index, which a move in the archive
    /// edits and the snapshot does not know: the open ones go (answered, the
    /// releases it left), and the closed ones stay (task 420).
    private func reopenHeader(of row: TrackerArchiveRow, in folder: String, order: Int, tip: TrackerMainTip) throws -> [Int] {
        let file = folder + "/"
            + (row.kind == .epic ? "epic.md" : row.kind == .routine ? RoutineFormat.file(in: absolute(folder)) : "task.md")
        let text = try read(file)
        var doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(row.number) }
        if row.kind == .task {
            doc.set("status", TrackerStatus.open.rawValue)
            // The routine whose run added it by the row's key: the move of
            // routines apart rewrote the row, and the snapshot keeps the
            // number of before (task 426).
            if let key = row.routine {
                doc.set("routine", key.value)
                doc.set("periodic", nil)
            }
        }
        if row.kind == .routine {
            // Open again with no run going, its next run by the rule from
            // now, as Resume counts it: one due while it lay in the archive
            // is no missed run, and one due before the next tick is not
            // passed over (task 335).
            doc.set("status", RoutineStatus.open.rawValue)
            for key in ["run", "run_process", "run_report", "next", "next_reason", "session", "session_process"] {
                doc.set(key, nil)
            }
            let next = doc.routineRule.flatMap { $0.next(after: now) }
            doc.set("next", next.map { RoutineFormat.stamp($0, zone: writingZone) })
            // A routine of one run that ran, or whose moment passed while it
            // lay there, waits for the owner's new moment or Run now: no run
            // the owner did not ask for again (task 393).
            if doc.routineRule?.isOnce == true, doc.routineRuns > 0 || next == nil {
                doc.set("status", RoutineStatus.stopped.rawValue)
                doc.set("next", nil)
            }
        }
        // The stage stays; an acceptance and a gate do not outlive the close,
        // nor the counts of the stages' limits (task 72): going on with a
        // closed task is the owner's decision, as their Return is. Who held
        // it at the close is one who held it before now, as the row names
        // them: `/clear` hands the row on, not the snapshot (task 182). So
        // are those who let go of it before, the row's when it names any;
        // a row from before its key leaves the snapshot's (the first review
        // of task 182, finding 2).
        if !row.heldBefore.isEmpty { doc.setKeys("held_before", row.heldBefore) }
        doc.reopenHold(heldBy: row.heldBy)
        doc.header.removeAll {
            [
                "closed", "session", "session_process", "accepted", "accepted_skips", "heard", "heard_process", "at_gate",
                "rounds", "worked", "extra", "reviewed", "over", "sent", "seen",
            ]
                .contains($0.key)
        }
        var left: [Int] = []
        if row.kind == .task {
            left = row.releases.filter { openRelease($0) != nil }
            doc.setReleases(row.releases.filter { openRelease($0) == nil })
        }
        doc.set("order", String(order))
        if row.kind == .task { reopenStart(of: row, in: &doc, tip: tip) }
        let out = TrackerFormat.appending(
            entry(note: .reopened),
            to: TrackerFormat.replacingHeader(in: text, with: doc))
        try commit(out, file: file, folder: folder)
        return left
    }

    private func removeTemporary(_ temp: String) {
        guard exists(absolute(temp)) else { return }
        do {
            try FileManager.default.removeItem(atPath: absolute(temp))
        } catch {
            Self.log.error("\(temp, privacy: .public) was not taken away: \(String(describing: error), privacy: .public)")
        }
    }

    /// What a reopen cut short by a crash left unpacked.
    private func removeReopenLeftovers() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        for name in names where name.hasPrefix(Self.reopenPrefix) { removeTemporary(name) }
        let routines = (try? FileManager.default.contentsOfDirectory(atPath: absolute(RoutineScan.folderName))) ?? []
        for name in routines where name.hasPrefix(Self.reopenPrefix) {
            removeTemporary(RoutineScan.folderName + "/" + name)
        }
        // A rollback's files laid out from `HEAD`, left by a stop: copies,
        // in the history's own folder for them (round 2, 3 and 4, finding
        // 3 and 5).
        for path in TrackerHistory.stagingLeftovers(history) {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                Self.log.error("\(path, privacy: .public) was not taken away: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// A reopen cut short between putting the folder back and writing the
    /// index leaves the number twice: a live folder and its row. A folder
    /// that holds nothing its snapshot does not (the snapshot's bytes, some
    /// of its files perhaps missing) goes, and the row stays, to be
    /// reopened again. A folder with a file the snapshot has not, or holds
    /// otherwise, the reopen's own header among them, stays live, and the
    /// reopen is finished: the row goes, in a commit of its own. Nothing
    /// written into the folder is lost. A snapshot git cannot read, or a
    /// folder that cannot be read, leaves both, said in the log; an item
    /// inside a folder that went (an epic put back by hand with its tasks)
    /// keeps its row.
    private func settleReopening() {
        guard current.archiveWritable, let archive = current.archive else { return }
        var finished: [TrackerArchiveRow] = []
        var removedFolders: [String] = []
        for item in current.items {
            guard let row = archive.row(item.number), !finished.contains(where: { $0.number == row.number })
            else { continue }
            // Inside a folder that went already (an epic put back with its
            // tasks): its row stays, as the epic's does.
            if removedFolders.contains(where: { item.folder.hasPrefix($0 + "/") }) { continue }
            let part: Bool
            do {
                let held = try TrackerFolderContent.inCommit(root: history, commit: row.commit, folder: row.path)
                // A folder that cannot be read says nothing: the reopen is
                // not finished on its account.
                guard
                    let found = try? TrackerFolderContent.onDisk(
                        absolute(item.folder), hashLength: row.commit.count)
                else {
                    Self.log.error(
                        "A reopen cut short left \(item.folder, privacy: .public) beside its row: the folder cannot be read"
                    )
                    continue
                }
                part = found.isPart(of: held)
            } catch {
                Self.log.error(
                    "A reopen cut short left \(item.folder, privacy: .public) beside its row: \(String(describing: error), privacy: .public)"
                )
                continue
            }
            guard part else {
                finished.append(row)
                continue
            }
            do {
                try FileManager.default.removeItem(atPath: absolute(item.folder))
                removedFolders.append(item.folder)
            } catch {
                Self.log.error(
                    "A reopen cut short left \(item.folder, privacy: .public): \(String(describing: error), privacy: .public)"
                )
            }
        }
        if let lead = finished.first {
            let message = "Reopen \(lead.kind.rawValue) \(lead.number)"
            do {
                try rewriteArchive(archive.removing(Set(finished.map(\.number))))
                unsaved = unsaved ?? message
            } catch {
                Self.log.error(
                    "A reopen cut short could not be finished: \(String(describing: error), privacy: .public)")
            }
        }
        if !removedFolders.isEmpty { unsaved = unsaved ?? "Undo a reopen cut short" }
        if !removedFolders.isEmpty || !finished.isEmpty { current = scanned() }
    }

    /// «Удалить из архива»: the row goes, and so, for an epic, do its
    /// tasks' rows when `withTasks`; without, they lose their epic. Every
    /// number stays given out: `.last-number` is kept at least as high.
    func forget(number: Int, withTasks: Bool) throws {
        let archive = try writableArchive()
        guard let row = archive.row(number) else { throw TrackerRefusal.noSuchItem(number) }
        var updated = archive.removing([number])
        if row.kind == .epic {
            updated =
                withTasks
                ? updated.removing(Set(updated.rows.filter { $0.epic == number }.map(\.number)))
                : updated.detaching(epic: number)
        }
        let gone = Set(archive.rows.map(\.number)).subtracting(updated.rows.map(\.number))
        let highest = gone.max() ?? 0
        if (current.lastNumber ?? 0) < highest {
            let kept = max(highest, current.highestNumber, current.lastNumber ?? 0)
            try commit("\(kept)\n", file: TrackerScan.lastNumberFile, folder: "")
        }
        try rewriteArchive(updated)
        current = scanned()
        // A done task of an open release lives in the archive until the
        // release closes: its row gone, the release's composition changed,
        // its acceptance or handing over no longer holds (task 290).
        var seen = Set<Int>()
        for row in archive.rows where row.kind == .task && gone.contains(row.number) {
            for release in row.releases where seen.insert(release).inserted {
                try withdrawAcceptance(release: release, moved: row.number, cause: .forgotten)
            }
        }
    }

    // MARK: A closing cut short

    /// One line of `git status --porcelain`.
    private struct Change {
        let code: String
        let path: String
        var deleted: Bool { code.contains("D") }
    }

    /// A closing cut short after the index was written leaves it changed
    /// and uncommitted, its folders gone or going. When the change is
    /// exactly that archiving (each row added names a folder of `HEAD`,
    /// gone, and snapshotted in `HEAD`; nothing else changed but those
    /// folders and the links into them), it is committed. Otherwise the
    /// index and the folders come back as `HEAD` has them, and step 5 closes
    /// them again. An index changed with no closing under way is left to
    /// `readArchive` and the scan's commit.
    private func settleArchiving() throws {
        unlink(absolute(Self.indexTemporary))
        let asked = TrackerHistory.run(
            ["status", "--porcelain", "-z", "--untracked-files=all", "--no-renames"], root: history)
        guard asked.status == 0 else { return }
        let changes = asked.output.split(separator: 0).compactMap { entry -> Change? in
            let line = String(decoding: entry, as: UTF8.self)
            guard line.count > 3 else { return nil }
            // What is none of the tracker's or the routines' says nothing
            // of a closing: `queues.json`, a file of the owner's.
            return SaqlumeFolder.short(HistoryPath(text: String(line.dropFirst(3)))).map {
                Change(code: String(line.prefix(2)), path: $0)
            }
        }
        guard changes.contains(where: { $0.path == TrackerArchive.fileName }),
            let head = TrackerHistory.head(history)
        else { return }
        let tree = headTree()
        let before: TrackerArchive?
        if tree[TrackerArchive.fileName] == nil {
            before = TrackerArchive(rows: [])
        } else {
            before = TrackerHistory.show(history, revision: "HEAD", path: Self.inHistory(TrackerArchive.fileName))
                .flatMap(TrackerArchive.parse)
        }
        // `HEAD`'s own index broken is `readArchive`'s to mend.
        guard let before else { return }
        let after = archiveBytes().flatMap(TrackerArchive.parse)

        func isItemFolder(_ path: String) -> Bool {
            TrackerItemKind.files.contains { tree[path + "/" + $0] != nil }
        }
        /// The deepest item folder of `HEAD` a path lies in.
        func itemFolder(of path: String) -> String? {
            var prefix = ""
            var found: String?
            for part in path.split(separator: "/").dropLast().prefix(2) {
                prefix = prefix.isEmpty ? String(part) : prefix + "/" + part
                if isItemFolder(prefix) { found = prefix }
            }
            return found
        }
        func inside(_ path: String, _ folder: String) -> Bool {
            path == folder || path.hasPrefix(folder + "/")
        }
        let added = after?.rows.filter { before.row($0.number) == nil } ?? []
        // The folders the closing took. An index that reads names them in
        // its new rows; a live folder that lost a file meanwhile is none of
        // them, and its edits stay. Only an index that does not read leaves
        // the folders with files gone to stand for them.
        let taken: Set<String>
        if after != nil {
            guard added.contains(where: { $0.commit == head && isItemFolder($0.folder) }) else { return }
            taken = Set(added.map(\.folder).filter(isItemFolder))
        } else {
            taken = Set(changes.filter(\.deleted).compactMap { itemFolder(of: $0.path) })
            guard !taken.isEmpty else { return }
        }

        let exact =
            after != nil && !added.isEmpty
            && before.rows.allSatisfy { after?.row($0.number) == $0 }
            && added.allSatisfy { row in
                row.commit == head && isItemFolder(row.folder) && !Self.isFolder(absolute(row.folder))
                    && TrackerFolderName(String(row.folder.split(separator: "/").last ?? ""))?.number
                        == row.number
            }
            && changes.allSatisfy { change in
                change.path == TrackerArchive.fileName
                    || added.contains { inside(change.path, $0.folder) }
                    // A link at an old name, gone or led straight.
                    || tree[change.path] == "120000"
                    // A folder the desk kept aside, its place taken by a
                    // file (round 2, finding 5): the scan's commit would
                    // take it just the same.
                    || (!change.deleted && change.path.contains("/")
                        && Self.asideNumber(String(change.path.prefix { $0 != "/" }))
                            .map { number in added.contains { $0.number == number } } == true)
            }
        if exact, let lead = added.first(where: { $0.kind == .epic }) ?? added.min(by: { $0.number < $1.number }) {
            try historyCommit("Archive \(lead.kind.rawValue) \(lead.number)")
        } else {
            let outermost = taken.filter { path in !taken.contains { path.hasPrefix($0 + "/") } }
            // The index back as `HEAD` has it; of the folders only the files
            // that are gone come back. A file there stays as it is, whether
            // `HEAD` knows it or not, changed or not: it may be someone's
            // work saved after the snapshot, and the folder's next snapshot
            // takes it along. Losing nothing the owner wrote comes before
            // the folder being exactly `HEAD`.
            // A folder whose place holds a writer's file cannot come back
            // and need not: it went, its row stands, and the scan's commit
            // takes both along with whatever else changed. Nothing is
            // rolled back, and other tasks go on (round 3, finding 6).
            // Only with the index read, which keeps the row: one that does
            // not read would be put back as `HEAD` has it, without the
            // number (round 4, finding 1); it waits as it is. A file at a
            // folder around the place blocks it the same (finding 3).
            if let blocked = outermost.sorted().first(where: isBlocked) {
                guard after != nil else {
                    throw TrackerRefusal.writeFailed(
                        "\(blocked) cannot come back, a file is at its place, and the archive index does not read")
                }
                if !asideLogged.contains(blocked) {
                    asideLogged.insert(blocked)
                    Self.log.error(
                        "\(blocked, privacy: .public) stays archived: its place is taken or gone, and the archiving is left to the next commit")
                }
                current = scanned()
                return
            }
            // The folders first: one that cannot come back throws with the
            // index untouched, its number still in its rows.
            for folder in outermost.sorted() {
                try TrackerHistory.restoreMissing(
                    history, folder: Self.inHistory(folder), rescuing: true, guarded: true)
            }
            // A task back that the scan does not read keeps its row until it
            // does (round 4, finding 2), in an epic too (round 5, finding 1).
            let fresh = scanned()
            if let unread = taken.sorted().first(where: { !isLive($0, in: fresh) }) {
                if !asideLogged.contains(unread) {
                    asideLogged.insert(unread)
                    Self.log.error("\(unread, privacy: .public) came back, but its task does not read: its row stays")
                }
                current = scanned()
                return
            }
            try TrackerHistory.restore(history, paths: [Self.inHistory(TrackerArchive.fileName)])
        }
        current = scanned()
    }

    /// Whether the scan reads the item of the folder `path` live, by the
    /// number in its name.
    private func isLive(_ path: String, in index: TrackerIndex) -> Bool {
        guard let number = TrackerFolderName(String(path.split(separator: "/").last ?? ""))?.number else {
            return true
        }
        return index.item(number) != nil
    }

    /// Whether something else than a folder, a writer's, is at `path` or
    /// at a folder on the way to it, or a folder on the way is gone, moved
    /// by a writer (round 5, finding 2): the folder cannot come back where
    /// it was.
    private func isBlocked(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        var prefix = ""
        for (index, part) in parts.enumerated() {
            prefix = prefix.isEmpty ? String(part) : prefix + "/" + part
            var info = stat()
            guard lstat(absolute(prefix), &info) == 0 else { return index < parts.count - 1 }
            if info.st_mode & S_IFMT != S_IFDIR { return true }
        }
        return false
    }

    /// The mode of every file of the tracker's and the routines' in `HEAD`,
    /// by the path the desk calls it.
    private func headTree() -> [String: String] {
        let listed = TrackerHistory.run(["ls-tree", "-r", "-z", "HEAD"], root: history)
        guard listed.status == 0 else { return [:] }
        var tree: [String: String] = [:]
        for entry in listed.output.split(separator: 0) {
            let line = String(decoding: entry, as: UTF8.self)
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let mode = line[..<tab].split(separator: " ").first.map(String.init) ?? ""
            guard let path = SaqlumeFolder.short(HistoryPath(text: String(line[line.index(after: tab)...]))) else {
                continue
            }
            tree[path] = mode
        }
        return tree
    }
}
