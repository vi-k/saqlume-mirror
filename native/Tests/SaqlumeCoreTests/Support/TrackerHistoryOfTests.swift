import Foundation

@testable import SaqlumeCore

/// The history of what a case calls [folder]: of the `.saqlume` a tracker's
/// folder lies in, or of [folder] itself, a repository of the case's own.
func history(_ folder: String) -> HistoryRoot {
    HistoryRoot(path: isTracker(folder) ? folder.parentPath : folder)
}

private func isTracker(_ folder: String) -> Bool {
    folder.hasSuffix("/" + SaqlumeFolder.name + "/" + SaqlumeFolder.trackerName)
}

/// Where [short] lies in the history of [folder]: a tracker's files are
/// called by the desk's short path in a case, as the desk calls them.
private func path(_ short: String, in folder: String) -> HistoryPath {
    isTracker(folder) ? SaqlumeFolder.inHistory(short) : HistoryPath(text: short)
}

/// `TrackerHistory` for the cases, which name a tracker by its folder and its
/// files by their short paths.
extension TrackerHistory {
    static func start(_ root: String) throws { try start(history(root)) }

    @discardableResult
    static func commit(_ root: String, message: String) throws -> String { try commit(history(root), message: message) }

    static func run(_ arguments: [String], root: String) -> TrackerGitRun { run(arguments, root: history(root)) }

    static func head(_ root: String) -> String? { head(history(root)) }
    static func hasCommits(_ root: String) -> Bool { hasCommits(history(root)) }
    static func hasCommit(_ root: String, _ hash: String) -> Bool { hasCommit(history(root), hash) }
    static func untrackFinderFiles(_ root: String) { untrackFinderFiles(history(root)) }
    static func excludesFile(_ root: String) -> String { excludesFile(history(root)) }
    static func gitFolder(_ root: String) -> String { gitFolder(history(root)) }

    static func show(_ root: String, revision: String, path short: String) -> Data? {
        show(history(root), revision: revision, path: path(short, in: root))
    }

    static func shown(_ root: String, revision: String, path short: String) -> Shown {
        shown(history(root), revision: revision, path: path(short, in: root))
    }

    static func shownAll(_ root: String, revision: String, paths: [String]) -> [String: Shown] {
        let found = shownAll(history(root), revision: revision, paths: paths.map { path($0, in: root) })
        return Dictionary(paths.map { ($0, found[path($0, in: root)] ?? .failed) }, uniquingKeysWith: { one, _ in one })
    }

    static func isClean(_ root: String, path short: String) throws -> Bool {
        try isClean(history(root), path: path(short, in: root))
    }

    static func holdsIgnored(_ root: String, path short: String) -> Bool {
        holdsIgnored(history(root), path: path(short, in: root))
    }

    static func fileLog(_ root: String, path short: String) -> [String] {
        fileLog(history(root), path: path(short, in: root))
    }

    static func restore(_ root: String, paths: [String]) throws {
        try restore(history(root), paths: paths.map { path($0, in: root) })
    }

    static func restoreMissing(_ root: String, folder: String) throws {
        try restoreMissing(history(root), folder: path(folder, in: root))
    }

    static func respell(_ root: String, folders: [String]) throws {
        try respell(history(root), folders: folders.map { path($0, in: root) })
    }

    static func unpack(_ row: TrackerArchiveRow, root: String, into: String) throws {
        try unpack(row, root: history(root), into: into)
    }
}

extension HistoryPath: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    public init(stringLiteral text: String) { self.init(text: text) }
}

extension LiveHelperDaemon {
    /// `setArchivedShow` by the tracker's folder and the short paths.
    func setArchivedShort(_ show: @escaping @Sendable (String, String, String) -> TrackerHistory.Shown) {
        setArchivedShow { root, revision, path in
            show(root.path + "/" + SaqlumeFolder.trackerName, revision, SaqlumeFolder.short(path) ?? path.text)
        }
    }
}

/// Where what the desk calls [short] lies, [tracker] being its folder.
func place(_ short: String, in tracker: String) -> String {
    history(tracker).path + "/" + SaqlumeFolder.inHistory(short).text
}
