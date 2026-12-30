import Foundation

/// The folder `.saqlume` Saqlume keeps in a project (task 616): one git
/// history of its own for all of it, the tracker in `tracker/`, the routines
/// in `routines/`, the descriptions of the project's queues in
/// `queues.json`, and whatever the owner puts beside them.
///
/// The tracker's desk calls everything by a short path: `616-slug`,
/// `archive.jsonl`, `routines/<key>`. The window and the sessions know items
/// by it. Where a file lies in `.saqlume`, and in its history, is another
/// path, and only `inHistory` and `short` turn one into the other.
enum SaqlumeFolder {
    static let name = ".saqlume"
    /// The tracker's folder in it.
    static let trackerName = "tracker"

    /// `<project>/.saqlume`.
    static func home(_ project: String) -> String {
        (project as NSString).appendingPathComponent(name)
    }

    /// `<project>/.saqlume/tracker`.
    static func tracker(_ project: String) -> String { home(project) + "/" + trackerName }

    /// The history of [project]'s folder.
    static func history(_ project: String) -> HistoryRoot { HistoryRoot(path: home(project)) }

    /// Where the short path [short] lies in [project].
    static func path(of short: String, in project: String) -> String {
        home(project) + "/" + inHistory(short).text
    }

    /// The path in the history of what the desk calls [short]; the tracker's
    /// own folder for an empty one.
    static func inHistory(_ short: String) -> HistoryPath {
        if short.isEmpty { return HistoryPath(text: trackerName) }
        return HistoryPath(text: isRoutines(short) ? short : trackerName + "/" + short)
    }

    /// What the desk calls [path], or nil for one that is none of the
    /// tracker's or the routines': `queues.json`, a file of the owner's.
    static func short(_ path: HistoryPath) -> String? {
        if isRoutines(path.text) { return path.text }
        if path.text == trackerName { return "" }
        let prefix = trackerName + "/"
        return path.text.hasPrefix(prefix) ? String(path.text.dropFirst(prefix.count)) : nil
    }

    private static func isRoutines(_ path: String) -> Bool {
        path == RoutineScan.folderName || path.hasPrefix(RoutineScan.folderName + "/")
    }

    /// Whether [project] has a `.saqlume` of its own: a folder, not a link.
    static func isThere(_ project: String) -> Bool { isFolder(home(project)) }

    /// Whether [path] is a folder, a link to one not among them.
    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}

/// The folder a history is of: a type of its own, so that the tracker's
/// folder, which is inside it, is never taken for it.
struct HistoryRoot: Hashable, Sendable, CustomStringConvertible {
    let path: String
    var description: String { path }
}

/// A path from a history's root: a type of its own, so that a short path of
/// the desk (`SaqlumeFolder`) never reaches git untranslated.
struct HistoryPath: Hashable, Comparable, Sendable, CustomStringConvertible {
    let text: String
    var description: String { text }

    func appending(_ inner: String) -> HistoryPath { HistoryPath(text: text + "/" + inner) }

    static func < (one: HistoryPath, other: HistoryPath) -> Bool { one.text < other.text }
}

extension TrackerArchiveRow {
    /// The folder the row's item had, as the desk calls folders. A row of
    /// before task 616 keeps the path of its commit, which is that already.
    var folder: String { SaqlumeFolder.short(path) ?? path.text }
}

extension RoutineArchiveRow {
    /// As a task's row.
    var folder: String { SaqlumeFolder.short(path) ?? path.text }
}
