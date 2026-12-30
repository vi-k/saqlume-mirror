#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The folders of archived items, unpacked from their snapshot commits into
/// a cache for the window and the sessions to read: «Задача из архива» in
/// `docs/records/2026-11-30-tracker-archive-design.md`.
///
/// A snapshot lies at `<cache>/<project>/<number>-<commit>`, the project
/// named by the first 16 hex digits of the SHA-256 of its path. It is
/// unpacked once, into `.<number>-<commit>.partial-<UUID>` beside it, checked
/// to hold folders and plain files only, all inside the item's path, made
/// read-only (folders 0700, files 0400) and renamed into place. Two asks for
/// one snapshot wait for one unpacking. The cache is one to throw away:
/// what is swept is unpacked again when asked for.
actor TrackerSnapshots {
    /// How long a snapshot nobody asked for is kept.
    static let kept: TimeInterval = 30 * 24 * 60 * 60

    private static let partialMark = ".partial-"

    let cache: String

    /// The unpackings under way, by the snapshot's place.
    private var running: [String: Task<Void, Error>] = [:]

    /// How many unpackings began; internal for the tests.
    private(set) var extractions = 0

    init(cache: String) {
        self.cache = cache
    }

    /// The path of the row's folder inside its unpacked snapshot. A
    /// snapshot already there is touched, so the sweep counts from its last
    /// use. The commit gone from the history is `snapshotLost`; a link or a
    /// path outside the folder in the snapshot is refused, with nothing
    /// left in the cache.
    func folder(project: String, row: TrackerArchiveRow) async throws -> String {
        try await folder(
            project: project,
            Snapshot(
                name: String(row.number), commit: row.commit, path: row.path, epic: row.kind == .epic,
                lost: TrackerRefusal.snapshotLost(row.number)))
    }

    /// The same of a closed routine's row (task 426), its snapshot named
    /// `@<key>-<commit>`: no number's.
    func folder(project: String, routine row: RoutineArchiveRow) async throws -> String {
        try await folder(
            project: project,
            Snapshot(
                name: "@" + row.key.value, commit: row.commit, path: row.path, epic: false,
                lost: TrackerRefusal.routineSnapshotLost(row.key)))
    }

    /// What a snapshot is unpacked by: its name in the cache before the
    /// commit, the folder in the commit, and the refusal of a commit gone.
    struct Snapshot: Sendable {
        let name: String
        let commit: String
        let path: HistoryPath
        let epic: Bool
        let lost: TrackerRefusal
    }

    private func folder(project: String, _ row: Snapshot) async throws -> String {
        let place = Self.place(cache: cache, project: project, name: row.name, commit: row.commit)
        let folder = place + "/" + row.path.text
        if let unpacking = running[place] {
            try await unpacking.value
            return folder
        }
        if Self.isFolder(place) {
            utimes(place, nil)
            return folder
        }
        extractions += 1
        let unpacking = Task.detached {
            try Self.extract(project: project, row: row, place: place)
        }
        running[place] = unpacking
        defer { running[place] = nil }
        try await unpacking.value
        return folder
    }

    /// Removes what an unpacking cut short left and every snapshot not
    /// used for `kept` before `now`. An unpacking under way is left alone.
    func sweep(now: Date, kept: TimeInterval = TrackerSnapshots.kept) {
        let fm = FileManager.default
        for project in (try? fm.contentsOfDirectory(atPath: cache)) ?? [] {
            let folder = cache + "/" + project
            guard Self.isFolder(folder) else { continue }
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + name
                if name.hasPrefix("."), let mark = name.range(of: Self.partialMark) {
                    let place = folder + "/" + name[name.index(after: name.startIndex)..<mark.lowerBound]
                    if running[place] == nil { Self.remove(path) }
                    continue
                }
                var info = stat()
                guard lstat(path, &info) == 0 else { continue }
                let used = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
                if now.timeIntervalSince(used) > kept { Self.remove(path) }
            }
        }
    }

    // MARK: Unpacking

    static func place(cache: String, project: String, row: TrackerArchiveRow) -> String {
        place(cache: cache, project: project, name: String(row.number), commit: row.commit)
    }

    static func place(cache: String, project: String, name: String, commit: String) -> String {
        let digest = SHA256.hash(data: Data(project.utf8)).map { String(format: "%02x", $0) }.joined()
        return cache + "/" + digest.prefix(16) + "/\(name)-\(commit)"
    }

    private static func extract(project: String, row: Snapshot, place: String) throws {
        let root = SaqlumeFolder.history(project)
        guard TrackerHistory.hasCommit(root, row.commit) else { throw row.lost }
        let parent = place.parentPath
        let temp =
            parent + "/." + (place as NSString).lastPathComponent + partialMark + UUID().uuidString
        do {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        } catch {
            throw TrackerRefusal.writeFailed("could not create the snapshot cache")
        }
        guard mkdir(temp, 0o700) == 0 else {
            throw TrackerRefusal.writeFailed("could not create the snapshot cache")
        }
        do {
            try TrackerHistory.unpack(commit: row.commit, path: row.path, lost: row.lost, root: root, into: temp)
            try seal(temp, path: row.path.text, epic: row.epic)
            guard rename(temp, place) == 0 else {
                // Another helper put it there first: theirs is as good.
                guard isFolder(place) else {
                    throw TrackerRefusal.writeFailed("could not put the snapshot of \(row.path) in place")
                }
                remove(temp)
                return
            }
            utimes(place, nil)
        } catch {
            remove(temp)
            throw error
        }
    }

    /// Checks that everything under `top` is a folder or a plain file, none
    /// a link, and is `path`, a folder on the way to it, or inside it; then
    /// makes folders 0700 and files 0400. A link of an old name the tracker
    /// keeps (`isOldName`) is taken out instead: moving a task out of an
    /// epic leaves one in the epic, which would keep its snapshot from
    /// ever being read (codex review 2026-12-01, finding 11).
    private static func seal(_ top: String, path: String, epic: Bool) throws {
        chmod(top, 0o700)
        var folders = [""]
        while let relative = folders.popLast() {
            let folder = relative.isEmpty ? top : top + "/" + relative
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: folder)
            } catch {
                throw TrackerRefusal.writeFailed("could not read the snapshot of \(path)")
            }
            for name in names {
                let inner = relative.isEmpty ? name : relative + "/" + name
                let full = top + "/" + inner
                guard inner == path || inner.hasPrefix(path + "/") || path.hasPrefix(inner + "/") else {
                    throw TrackerRefusal.writeFailed("the snapshot of \(path) holds \(inner), outside it")
                }
                var info = stat()
                guard lstat(full, &info) == 0 else {
                    throw TrackerRefusal.writeFailed("could not read the snapshot of \(path)")
                }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    chmod(full, 0o700)
                    folders.append(inner)
                case S_IFREG:
                    chmod(full, 0o400)
                case S_IFLNK:
                    guard epic, isOldName(Self.short(inner), in: Self.short(path)), unlink(full) == 0 else {
                        throw TrackerRefusal.writeFailed("the snapshot of \(path) holds a link at \(inner)")
                    }
                default:
                    throw TrackerRefusal.writeFailed("the snapshot of \(path) holds \(inner), not a file")
                }
            }
        }
    }

    /// The path in a snapshot as the desk calls it, or the path itself in a
    /// snapshot of before task 616.
    private static func short(_ path: String) -> String {
        SaqlumeFolder.short(HistoryPath(text: path)) ?? path
    }

    /// Whether the link at `inner` is one the tracker keeps for an old
    /// name, as the scan tells them (`TrackerScan`): named as a task or an
    /// epic, right inside a top-level item's folder `path`. A link deeper
    /// in, or named otherwise, is no such link. `seal` asks only for an
    /// epic's snapshot: the scan keeps such links in an epic's folder, and
    /// one in a task's folder is the task's own.
    static func isOldName(_ inner: String, in path: String) -> Bool {
        guard !path.contains("/"), inner.hasPrefix(path + "/") else { return false }
        let name = String(inner.dropFirst(path.count + 1))
        return !name.contains("/") && TrackerFolderName(name) != nil
    }

    private static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// Removes `path` and all in it, a folder left without write first
    /// opened: a removal that fails is left for the next sweep.
    private static func remove(_ path: String) {
        if isFolder(path) { chmod(path, 0o700) }
        if let inner = FileManager.default.enumerator(atPath: path) {
            for case let relative as String in inner where isFolder(path + "/" + relative) {
                chmod(path + "/" + relative, 0o700)
            }
        }
        try? FileManager.default.removeItem(atPath: path)
    }
}
