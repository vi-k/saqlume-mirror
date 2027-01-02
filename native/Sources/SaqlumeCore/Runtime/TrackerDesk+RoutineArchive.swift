import Foundation

/// The archive of closed routines (task 426): `routines/archive.jsonl`, a
/// row a closed routine with the commit that holds its folder, as the
/// archive of tasks keeps a task — apart from it, by key.
extension TrackerDesk {
    /// The archive of [project]'s routines: empty when its file
    /// is not there; nil when it does not read, which refuses every change
    /// that writes it.
    static func readRoutineArchive(project: String) -> RoutineArchive? {
        let path = SaqlumeFolder.path(of: RoutineArchive.path, in: project)
        guard let data = FileManager.default.contents(atPath: path) else {
            var info = stat()
            return lstat(path, &info) != 0 && errno == ENOENT ? .empty : nil
        }
        return RoutineArchive.parse(data)
    }

    func writableRoutineArchive() throws -> RoutineArchive {
        guard let archive = current.routineArchive else { throw TrackerRefusal.archiveBroken }
        return archive
    }

    func writeRoutineArchive(_ archive: RoutineArchive) throws {
        try commit(
            String(decoding: archive.rendered(), as: UTF8.self), file: RoutineArchive.path,
            folder: RoutineScan.folderName)
        current.routineArchive = archive
    }

    /// Closed routine [item] into the archive: a commit that holds its
    /// folder as it is, then its row and the folder gone, in a second. A
    /// routine with a run going waits for its end (`RoutineChange.finish`
    /// archives it then). A folder changed while it went, or not as the
    /// snapshot holds it, stays live and closed for the next preparation.
    func archiveClosedRoutine(_ item: TrackerItem) throws {
        guard let key = item.routineKey, let routine = item.routine, routine.status.isClosed, routine.run == nil
        else { return }
        let archive = try writableRoutineArchive()
        guard archive.row(key) == nil else {
            throw TrackerRefusal.writeFailed("routine @\(key) is in the archive already")
        }
        let snapshot = try historyCommit("Close routine @\(key): \(item.title)")
        guard (try? TrackerHistory.isClean(history, path: Self.inHistory(item.folder))) == true else {
            Self.log.error("Routine @\(key, privacy: .public) stays live, out of the archive for now: its folder changed")
            return
        }
        var row = RoutineArchiveRow(
            key: key, title: item.title, status: routine.status == .dropped ? .dropped : .done,
            created: item.created, closed: item.closed, commit: snapshot,
            path: Self.inHistory(item.folder))
        row.once = routine.rule?.hasPrefix("once ") == true
        row.manual = routine.rule == RoutineRule.manualWord
        row.onEvent = routine.rule?.hasPrefix(RoutineRule.eventWord + " ") == true
        let updated = archive.adding([row])
        try writeRoutineArchive(updated)
        do {
            try FileManager.default.removeItem(atPath: absolute(item.folder))
        } catch {
            // The row goes again: the routine stays live, and closed.
            try? writeRoutineArchive(archive)
            current = scanned()
            throw TrackerRefusal.writeFailed("could not remove \(item.folder)")
        }
        try historyCommit("Archive routine @\(key)")
        current = scanned()
    }

    /// Every closed live routine with no run going goes into the archive,
    /// and a key both live and archived is settled: a closing cut short
    /// after its row was written takes the folder away when it is as the
    /// snapshot holds it, else the row goes; a reopen cut short keeps the
    /// live folder, and the row goes. A failure is logged and tried again by
    /// the next preparation.
    func finishRoutineArchiving() {
        guard let archive = current.routineArchive else { return }
        for item in current.routines.sorted {
            guard let key = item.routineKey else { continue }
            do {
                if let row = archive.row(key) {
                    try settleRoutineTwin(item, row: row)
                } else if item.routine.map({ $0.status.isClosed && $0.run == nil }) == true, !item.headerBroken {
                    try archiveClosedRoutine(item)
                }
            } catch {
                Self.log.error(
                    "Routine @\(key, privacy: .public) did not go into the archive: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func settleRoutineTwin(_ item: TrackerItem, row: RoutineArchiveRow) throws {
        guard let archive = current.routineArchive else { return }
        let closed = item.routine.map { $0.status.isClosed && $0.run == nil } == true
        if closed, row.folder == item.folder,
            let held = try? TrackerFolderContent.inCommit(root: history, commit: row.commit, folder: row.path),
            (try? TrackerFolderContent.onDisk(absolute(item.folder), hashLength: row.commit.count)) == held
        {
            try FileManager.default.removeItem(atPath: absolute(item.folder))
            try historyCommit("Archive routine @\(row.key)")
        } else {
            try writeRoutineArchive(archive.removing([row.key]))
            try historyCommit("Keep routine @\(row.key) live")
        }
        current = scanned()
    }

    /// «Вернуть»: closed routine [key] comes back from its snapshot as
    /// `routines/<key>`, open, with no run and no holder, its next run by its
    /// rule from now; the row goes. A snapshot of a routine closed before
    /// task 393 holds `periodic.md`, renamed `routine.md` before the folder
    /// is put in place.
    func reopenRoutine(_ key: RoutineKey) throws {
        let archive = try writableRoutineArchive()
        guard let row = archive.row(key) else { throw TrackerRefusal.notRoutine(key) }
        let target = RoutineScan.folder(of: key)
        guard current.routine(key) == nil, !exists(absolute(target)) else { throw TrackerRefusal.placeTaken(target) }
        guard TrackerHistory.hasCommit(history, row.commit) else { throw TrackerRefusal.routineSnapshotLost(key) }
        let base = absolute(RoutineScan.folderName)
        if !exists(base) {
            guard mkdir(base, 0o755) == 0 || errno == EEXIST else {
                throw TrackerRefusal.writeFailed("could not create \(RoutineScan.folderName)")
            }
        }
        let temp = Self.reopenTemporary(key)
        try? FileManager.default.removeItem(atPath: absolute(temp))
        defer { try? FileManager.default.removeItem(atPath: absolute(temp)) }
        do {
            try FileManager.default.createDirectory(atPath: absolute(temp), withIntermediateDirectories: false)
        } catch {
            throw TrackerRefusal.writeFailed("could not create \(temp)")
        }
        try TrackerHistory.unpack(
            commit: row.commit, path: row.path,
            lost: TrackerRefusal.routineSnapshotLost(key),
            root: history, into: absolute(temp))
        let folder = temp + "/" + row.path.text
        let former = absolute(folder + "/" + RoutineFormat.formerFile)
        let file = folder + "/" + RoutineFormat.file
        if exists(former), !exists(absolute(file)) {
            guard rename(former, absolute(file)) == 0 else {
                throw TrackerRefusal.writeFailed("could not rename the file of routine @\(key)")
            }
        }
        try reopenRoutineHeader(file: file, folder: folder)
        guard Self.renameExclusively(absolute(folder), absolute(target)) else {
            throw TrackerRefusal.placeTaken(target)
        }
        do {
            try writeRoutineArchive(archive.removing([key]))
        } catch {
            try? FileManager.default.removeItem(atPath: absolute(target))
            current = scanned()
            throw error
        }
        current = scanned()
    }

    /// The temporary folder a reopen of routine [key] unpacks into: among
    /// the routines, for there may be no tracker.
    static func reopenTemporary(_ key: RoutineKey) -> String {
        RoutineScan.folderName + "/" + reopenTemporary(0) + "@" + key.value
    }

    private func reopenRoutineHeader(file: String, folder: String) throws {
        let text = try read(file)
        var doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.writeFailed("the header of the snapshot does not read") }
        // Open again with no run going, its next run by the rule from now,
        // as Resume counts it: one due while it lay in the archive is no
        // missed run (task 335).
        doc.set("status", RoutineStatus.open.rawValue)
        for name in ["run", "run_process", "run_report", "next", "next_reason", "session", "session_process"] {
            doc.set(name, nil)
        }
        let next = doc.routineRule.flatMap { $0.next(after: now) }
        doc.set("next", next.map { RoutineFormat.stamp($0, zone: writingZone) })
        // A routine of one run that ran, or whose moment passed, waits for
        // the owner's new moment or Run now (task 393).
        if doc.routineRule?.isOnce == true, doc.routineRuns > 0 || next == nil {
            doc.set("status", RoutineStatus.stopped.rawValue)
            doc.set("next", nil)
        }
        doc.header.removeAll { $0.key == "closed" || $0.key == "order" }
        let out = TrackerFormat.appending(entry(note: .reopened), to: TrackerFormat.replacingHeader(in: text, with: doc))
        try commit(out, file: file, folder: folder)
    }

    /// Removes closed routine [key] from the archive: its row goes, its
    /// snapshot stays in the history.
    func forgetRoutine(_ key: RoutineKey) throws {
        let archive = try writableRoutineArchive()
        guard archive.row(key) != nil else { throw TrackerRefusal.notRoutine(key) }
        try writeRoutineArchive(archive.removing([key]))
    }
}
