import Foundation

/// The move of routines apart from tasks (task 426, «Переход» of
/// `docs/records/2026-12-19-routines-apart-design.md`).
extension TrackerDesk {
    /// The commit of the move.
    static let routinesMovedApart = "Move routines apart from tasks"

    /// Whether a routine of a number is still where a build before task 426
    /// kept it: a top folder the scan of tasks would have read as one, or a
    /// routine's row in the archive of tasks; or a link the move left at a
    /// routine's old place waits to go (`dropRoutineSwapLinks`).
    func hasFormerRoutines() -> Bool {
        !TrackerScan.formerRoutineFolders(project: project).isEmpty
            || current.archive?.rows.contains { $0.kind == .routine } == true
            || current.aliases.values.contains { $0.hasPrefix(RoutineScan.folderName + "/") }
    }

    /// Whether [project]'s tracker may hold a routine of a number, read from
    /// the disk alone, as the helper starts: a top folder of one, or a line
    /// of the archive of tasks that names one (`routine_task`, before task
    /// 393 `periodic_task`).
    static func mayHoldFormerRoutines(project: String) -> Bool {
        if !TrackerScan.formerRoutineFolders(project: project).isEmpty { return true }
        let path = SaqlumeFolder.path(of: TrackerArchive.fileName, in: project)
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return text.contains("\"routine_task\":true") || text.contains("\"periodic_task\":true")
    }

    /// Whether a routine of a number is left where a build before task 426
    /// kept it, after a preparation: its move did not go.
    func formerRoutinesLeft() -> Bool {
        !TrackerScan.formerRoutineFolders(project: project).isEmpty
            || current.archive?.rows.contains { $0.kind == .routine } == true
    }

    /// Whether a live routine waits to go into the archive of routines, or a
    /// key is both live and archived (`finishRoutineArchiving`).
    func hasRoutinesToArchive() -> Bool {
        current.routines.live.values.contains { item in
            guard let key = item.routineKey else { return false }
            if current.routineArchive?.row(key) != nil { return true }
            return !item.headerBroken && item.routine.map { $0.status.isClosed && $0.run == nil } == true
        }
    }

    /// One routine of a number and the key the move gives it.
    struct RoutineMoveStep: Equatable, Sendable {
        let number: Int
        let key: RoutineKey
        /// A live one's folder, `<N>-<slug>`, relative to `.saqlume/tracker/`; nil
        /// for a row of the archive of tasks.
        let folder: String?
        /// A closed one's row of the archive of tasks; nil for a live one.
        let row: TrackerArchiveRow?
        /// The row is in the archive of routines already, by its `commit`
        /// and `path`: a move cut short after that write.
        let archived: Bool
    }

    /// The plan of the move, a function of the disk alone: every live
    /// routine of a number and every routine's row of the archive of tasks,
    /// by ascending number, each with its key — from its folder's slug (a
    /// row's last part of `path`), else its title, else `routine-<N>`,
    /// unlike a live key, a key of the archive of routines and a key before
    /// it in the plan. A row the archive of routines holds already by its
    /// `commit` and `path` keeps the key it has there. Done again after a
    /// move cut short, it gives what is left of the same plan.
    func routineMovePlan() -> [RoutineMoveStep] {
        let routineArchive = current.routineArchive ?? .empty
        var taken = Set(current.routines.live.keys).union(routineArchive.rows.map(\.key))
        let live = TrackerScan.formerRoutineFolders(project: project)
        let rows = (current.archive?.rows ?? []).filter { $0.kind == .routine }
        // Live before closed at one number, a twin of a reopen cut short.
        let formers: [(number: Int, folder: String?, row: TrackerArchiveRow?)] =
            (live.map { ($0.number, $0.folder, nil) } + rows.map { ($0.number, nil, $0) })
            .enumerated()
            .sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
            .map(\.element)
        var plan: [RoutineMoveStep] = []
        for former in formers {
            if let row = former.row,
                let moved = routineArchive.rows.first(where: { $0.commit == row.commit && $0.path == row.path })
            {
                plan.append(RoutineMoveStep(number: former.number, key: moved.key, folder: nil, row: row, archived: true))
                continue
            }
            let name = ((former.folder ?? former.row?.folder ?? "") as NSString).lastPathComponent
            let title = former.row?.title ?? former.folder.flatMap(formerRoutineHeader)?.title ?? ""
            let key = RoutineKey.derive(
                slug: TrackerFolderName(name)?.slug, title: title, number: former.number, taken: taken)
            taken.insert(key)
            plan.append(
                RoutineMoveStep(number: former.number, key: key, folder: former.folder, row: former.row, archived: false))
        }
        return plan
    }

    /// The header of the routine of a number in [folder], `routine.md` or
    /// its name before task 393.
    private func formerRoutineHeader(_ folder: String) -> TrackerDocument? {
        for name in [RoutineFormat.file, RoutineFormat.formerFile] {
            guard let text = try? read(folder + "/" + name) else { continue }
            let doc = TrackerFormat.parse(text)
            return doc.headerBroken ? nil : doc
        }
        return nil
    }

    /// Moves every routine of a number apart (the plan, `routineMovePlan`):
    /// what the helper keeps of it outside the tracker to its key
    /// (`moveRoutineCache`); then the tasks its runs added name it by its key,
    /// live ones in their headers and closed ones in their rows, a number
    /// with no routine in the plan dropped (Н32); then the closed ones' rows
    /// go into the archive of routines, and out of the archive of tasks;
    /// last the live folders go to `routines/<key>`, with `routine.md`, a
    /// link left at the old place while a command of the routine is going
    /// (`SAQLUME_ROUTINE_FOLDER` names it). One commit of the history. A step
    /// that fails is logged and stops the rest: the next preparation does it
    /// again, from the same plan.
    func moveRoutinesApart() {
        let dropped = dropRoutineSwapLinks()
        if dropped { current = scanned() }
        let plan = routineMovePlan()
        guard !plan.isEmpty else {
            if dropped { commitRoutineMove(Self.routineSwapLinksDropped) }
            return
        }
        do {
            try moveRoutines(plan)
        } catch {
            Self.log.error(
                "Routines did not move apart from tasks: \(String(describing: error), privacy: .public)")
            current = scanned()
            return
        }
        commitRoutineMove(Self.routinesMovedApart)
        current = scanned()
    }

    /// The commit of the links of moved routines gone.
    static let routineSwapLinksDropped = "Drop the links of moved routines"

    private func commitRoutineMove(_ message: String) {
        do {
            try historyCommit(message)
        } catch {
            unsaved = unsaved ?? message
            Self.log.error(
                "The tracker's history could not commit: \(String(describing: error), privacy: .public)")
        }
    }

    private func moveRoutines(_ plan: [RoutineMoveStep]) throws {
        guard let routineArchive = current.routineArchive else { throw TrackerRefusal.archiveBroken }
        let keys = Dictionary(plan.map { ($0.number, $0.key) }, uniquingKeysWith: { first, _ in first })
        movedRoutines.merge(keys) { first, _ in first }
        for step in plan { moveRoutineCache?(project, step.number, step.key) }
        // The tasks first: cut short before the folders, the plan gives the
        // same keys again.
        for item in current.items where !item.isRelease {
            try rekeyRoutineOrigin(of: item, keys: keys)
        }
        let added = plan.compactMap { step -> RoutineArchiveRow? in
            guard let row = step.row, !step.archived else { return nil }
            var moved = RoutineArchiveRow(
                key: step.key, title: row.title, status: row.status == .dropped ? .dropped : .done,
                created: row.created, closed: row.closed, commit: row.commit, path: row.path)
            moved.once = row.once
            return moved
        }
        if !added.isEmpty {
            try makeRoutinesFolder()
            try writeRoutineArchive(routineArchive.adding(added))
        }
        if let archive = current.archive {
            var changed = false
            var rows: [TrackerArchiveRow] = []
            for var row in archive.rows {
                if row.kind == .routine {
                    changed = true
                    continue
                }
                if let origin = row.formerOrigin {
                    row.formerOrigin = nil
                    row.routine = keys[origin]
                    changed = true
                }
                rows.append(row)
            }
            if changed { try writeArchiveForMove(TrackerArchive(rows: rows)) }
        }
        for step in plan {
            guard let folder = step.folder else { continue }
            try moveRoutineFolder(folder, to: step.key)
        }
    }

    /// The header of task or epic [item] names the routine whose run added
    /// it by its key, as [keys] has it for its number (`routine: N`, and
    /// `periodic: N` before task 393); a number with no key goes.
    private func rekeyRoutineOrigin(of item: TrackerItem, keys: [Int: RoutineKey]) throws {
        let file = fileOf(item)
        guard let text = try? read(file) else { return }
        var doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { return }
        let number = [doc.nonEmpty("routine"), doc.nonEmpty("periodic")]
            .compactMap { $0.flatMap { Int($0) } }
            .first
        guard let number, number > 0 else { return }
        doc.header.removeAll { $0.key == "periodic" }
        if let key = keys[number] {
            doc.set("routine", key.value)
        } else {
            doc.header.removeAll { $0.key == "routine" }
        }
        try commit(TrackerFormat.replacingHeader(in: text, with: doc), file: file, folder: item.folder)
    }

    /// Routine folder [folder] of a number to `routines/<key>`, its file
    /// `routine.md`, and the links its old names left: a command of it going
    /// gets the folder and a link at its old place in one swap, so that the
    /// path it was told never stands empty (Д35); a volume that cannot swap
    /// moves it and makes the link after. A dangling link a swap cut short
    /// left at the new place goes first.
    private func moveRoutineFolder(_ folder: String, to key: RoutineKey) throws {
        let target = RoutineScan.folder(of: key)
        try makeRoutinesFolder()
        var info = stat()
        if lstat(absolute(target), &info) == 0, info.st_mode & S_IFMT == S_IFLNK { unlink(absolute(target)) }
        let going = formerRoutineHeader(folder)?.routineRun?.phase == .command
        guard let real = realPath(absolute(folder)) else {
            throw TrackerRefusal.writeFailed("could not move \(folder)")
        }
        try dropAliases(of: folder, real: real) {
            guard going ? swapWithLink(folder, target) : Self.renameExclusively(absolute(folder), absolute(target))
            else { throw TrackerRefusal.placeTaken(target) }
        }
        let former = absolute(target + "/" + RoutineFormat.formerFile)
        let file = absolute(target + "/" + RoutineFormat.file)
        if exists(former), !exists(file), rename(former, file) != 0 {
            throw TrackerRefusal.writeFailed("could not rename the file of routine @\(key)")
        }
    }

    private func makeRoutinesFolder() throws {
        guard mkdir(absolute(RoutineScan.folderName), 0o755) == 0 || errno == EEXIST else {
            throw TrackerRefusal.writeFailed("could not create \(RoutineScan.folderName)")
        }
    }

    /// The folder to [target] and a link to it at its old place.
    private func swapWithLink(_ folder: String, _ target: String) -> Bool {
        let from = absolute(folder)
        let to = absolute(target)
        let link = Self.relativeLink(from: folder, to: target)
        guard symlink(link, to) == 0 else { return false }
        if renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 { return true }
        let refused = errno
        unlink(to)
        guard refused == ENOTSUP || refused == EINVAL, Self.renameExclusively(from, to) else { return false }
        symlink(link, from)
        return true
    }

    /// The links the move left at routines' old places, each gone once no
    /// command of its routine is going — at a preparation, and at the end of
    /// a run of routine [ending], whose run the list still has: whether one
    /// went. The caller scans again.
    @discardableResult
    func dropRoutineSwapLinks(ending: RoutineKey? = nil) -> Bool {
        let prefix = RoutineScan.folderName + "/"
        var dropped = false
        for (alias, target) in current.aliases where !alias.contains("/") && target.hasPrefix(prefix) {
            let key = RoutineKey(String(target.dropFirst(prefix.count)))
            let going = key != ending && key.flatMap { current.routine($0) }?.routine?.phase == .command
            guard !going else { continue }
            if unlink(absolute(alias)) == 0 { dropped = true }
        }
        return dropped
    }
}
