import Foundation

/// The project's `queues.json` (task 616): it lies in `.saqlume`, whose
/// history the desk alone writes, so the desk writes the file too.
extension TrackerDesk {
    /// Makes [edit] in the file, in a commit of its own; `.saqlume` and its
    /// history begin here when the queues are the first thing in them. With no
    /// git on the machine the file is written without a history. Refused,
    /// nothing is changed: the file is as it was.
    func describeQueues(_ edit: QueueFile.Edit) throws {
        guard !stopped else { throw LiveHelperDaemonError.stageUnavailable }
        rescan()
        try prepare()
        guard index().git != .inProjectGit else { throw TrackerRefusal.inProjectGit }
        let said: QueueFile.Contents
        switch QueueFile.read(project) {
        case let .contents(found): said = found
        case .none: said = QueueFile.Contents()
        // Written over, the other queues of the file would be lost.
        case .unreadable: throw TrackerRefusal.writeFailed("\(SaqlumeFolder.name)/\(QueueFile.name) cannot be read")
        }
        let now = said.making(edit)
        guard now != said else { return }
        let path = QueueFile.path(of: project)
        let before = FileManager.default.contents(atPath: path)
        madeHome = nil
        var isWritten = false
        do {
            let withHistory = index().git == .ok
            if withHistory { try beginHome() } else { madeHome = try makeHome() }
            isWritten = true
            do {
                try QueueFile.encode(now).write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                throw TrackerRefusal.writeFailed("could not write \(SaqlumeFolder.name)/\(QueueFile.name)")
            }
            if withHistory { try historyCommit(edit.summary) }
            // The folder is new, and the window reads the project by it.
            if madeHome != nil {
                current = scanned()
                announce()
            }
        } catch {
            // Not before: the folder may be no home of ours.
            if isWritten {
                if let before {
                    try? before.write(to: URL(fileURLWithPath: path), options: .atomic)
                } else {
                    unlink(path)
                }
            }
            takeBackHome()
            rescan()
            throw error
        }
    }
}
