import Foundation

/// The projects with a tracker the helper knows, as words name their tasks
/// (task 527): `tez#41` is the task 41 of the project tez. Read without a
/// desk, which commits what it finds: a scan of the folder, the numbers of
/// `archive.jsonl`, and the short name of `workflow.md`. The desks ask it on
/// their own actors, hence the lock.
final class TrackerDirectory: @unchecked Sendable {
    /// The size, modification time and inode of what a row is read from: a
    /// task made, closed or moved out of an epic, a name or a routine changed
    /// moves one of them.
    struct Print: Equatable, Sendable {
        fileprivate let stamps: [[Int64]?]

        fileprivate init(project: String) {
            let root = (project as NSString).appendingPathComponent(TrackerScan.folderName) as NSString
            stamps = [
                "", TrackerScan.lastNumberFile, TrackerArchive.fileName, "workflow.md", RoutineScan.folderName,
                RoutineArchive.path,
            ].map { name in
                var info = stat()
                guard stat(name.isEmpty ? root as String : root.appendingPathComponent(name), &info) == 0 else {
                    return nil
                }
                let time = info.st_mtimespec
                return [
                    Int64(info.st_size), Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec),
                    Int64(bitPattern: UInt64(info.st_ino)),
                ]
            }
        }
    }

    struct Row: Equatable, Sendable {
        let neighbour: TrackerNeighbour
        let print: Print
    }

    private let lock = NSLock()
    private var rows: [String: Row] = [:]
    private var moved = 0

    /// How many times what it says changed since the helper started: the
    /// snapshot's `trackerDirectoryMark`.
    var mark: Int { lock.withLock { moved } }

    /// The prints of the rows it has, for the next reading.
    var prints: [String: Print] { lock.withLock { rows.mapValues(\.print) } }

    /// The projects, by path, and the mark they are of.
    func listing() -> (mark: Int, projects: [TrackerNeighbour]) {
        lock.withLock { (moved, rows.values.map(\.neighbour).sorted { $0.project < $1.project }) }
    }

    /// How words written in [project] name tasks now.
    func mentions(in project: String) -> TrackerMentions {
        lock.withLock {
            TrackerMentions(
                own: rows[project]?.neighbour.names ?? [Self.folderName(project)],
                others: rows.values.map(\.neighbour).filter { $0.project != project }
                    .sorted { $0.project < $1.project })
        }
    }

    /// The name words written in [project] name the tasks of [other] by, its
    /// short one before its folder's: one that names it alone there. Nil when
    /// there is none, two folders being called alike.
    func name(of other: String, in project: String) -> String? {
        lock.withLock {
            rows[other]?.neighbour.names.first { name in
                let taken = rows.values.flatMap { row in
                    row.neighbour.project == other ? [] : row.neighbour.names
                } + (rows[project] == nil ? [Self.folderName(project)] : [])
                return !taken.contains { $0.lowercased() == name.lowercased() }
            }
        }
    }

    /// Takes what [read] found: a row anew, or nil for a project with no
    /// tracker any more. Whether that changed what it says.
    func take(_ read: [String: Row?]) -> Bool {
        lock.withLock {
            let before = rows.mapValues(\.neighbour)
            for (project, row) in read { rows[project] = row }
            guard rows.mapValues(\.neighbour) != before else { return false }
            moved += 1
            return true
        }
    }

    /// Those of [projects] whose files are not of the print in [known], read
    /// anew, and those of [known] whose tracker is gone.
    static func read(
        _ projects: Set<String>, known: [String: Print], source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) -> [String: Row?] {
        var found: [String: Row?] = [:]
        for project in projects {
            guard TrackerScan.exists(project: project) else {
                if known[project] != nil { found[project] = .some(nil) }
                continue
            }
            // Before the reading: a change in the middle of it is another
            // print at the next look.
            let print = Print(project: project)
            if known[project] == print { continue }
            found[project] = Row(neighbour: neighbour(project, source: source, language: language), print: print)
        }
        return found
    }

    private static func neighbour(
        _ project: String, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) -> TrackerNeighbour {
        let index = TrackerScan.scan(project: project)
        let root = (project as NSString).appendingPathComponent(TrackerScan.folderName)
        let archive = (root as NSString).appendingPathComponent(TrackerArchive.fileName)
        let closed = FileManager.default.contents(atPath: archive).flatMap(TrackerArchive.parse)?.rows ?? []
        let ended = TrackerDesk.readRoutineArchive(root: root)?.rows ?? []
        let short = source.choose(project: URL(fileURLWithPath: project), language: language).sessions?.name
        let folder = folderName(project)
        let names = [short?.precomposedStringWithCanonicalMapping, folder].compactMap { $0 }
        return TrackerNeighbour(
            project: project, names: names[0].lowercased() == folder.lowercased() ? [names[0]] : names,
            numbers: TrackerNumberSet(
                index.items.map(\.number) + closed.filter { $0.kind != .routine }.map(\.number)),
            routines: Set(index.routines.live.keys.map(\.value) + ended.map(\.key.value)).sorted())
    }

    /// The name of the project's folder, its letters composed.
    static func folderName(_ project: String) -> String {
        (project as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
    }
}

extension LiveHelperDaemon {
    /// Which tasks words written in [project] name, asked anew at each call.
    func trackerMentions(in project: String) -> @Sendable () -> TrackerMentions {
        { [directory = trackerState.directory] in directory.mentions(in: project) }
    }

    /// Every project the helper knows a tracker of: with a desk of this run,
    /// or named by the database from runs before.
    private var trackerDirectoryProjects: Set<String> {
        Set(trackerState.desks.keys).union(trackerState.projects).union(trackerState.directory.prints.keys)
    }

    /// Reads the directory of projects for the first time, before anything
    /// reads the owner's words or a request comes.
    func readTrackerDirectory() async {
        _ = await readTrackerDirectory(trackerDirectoryProjects)
    }

    /// Looks whether a project's tracker changed since the directory read
    /// it, on every sampling cycle, watched or not. Apart from the caller: a
    /// project on a slow disk holds up no cycle, and a look still going is
    /// left to finish. A change goes out at once, as a cycle with the
    /// monitoring off publishes no snapshot.
    func noticeTrackerDirectoryChange() {
        guard trackerState.directoryLook == nil else { return }
        let projects = trackerDirectoryProjects
        trackerState.directoryLook = Task { [weak self] in
            await self?.refreshTrackerDirectory(projects)
            await self?.endTrackerDirectoryLook()
        }
    }

    private func endTrackerDirectoryLook() { trackerState.directoryLook = nil }

    /// Reads [projects] again if they changed, and publishes the new mark.
    func refreshTrackerDirectory(_ projects: Set<String>) async {
        guard await readTrackerDirectory(projects), let current = shared.snapshot() else { return }
        await publish(replacingTrackers(in: current))
    }

    private func readTrackerDirectory(_ projects: Set<String>) async -> Bool {
        let directory = trackerState.directory
        let known = directory.prints
        let source = trackerWorkflowSource()
        let language = resolvedLanguage()
        return directory.take(
            await Task.detached {
                TrackerDirectory.read(projects, known: known, source: source, language: language)
            }.value)
    }

    /// [snapshot] with the trackers' revisions and marks as they are now.
    func replacingTrackers(in snapshot: Snapshot) -> Snapshot {
        snapshot.replacingTrackers(
            trackerEntries, workflowMark: trackerState.workflowMark, directoryMark: trackerState.directory.mark)
    }

    /// [names] as words may spell them, for the window, which compares code
    /// units: composed, and with the letters apart (NFD), as a name pasted
    /// from macOS's file system may be.
    nonisolated static func spellings(of names: [String]) -> [String] {
        names.flatMap { name in
            let apart = name.decomposedStringWithCanonicalMapping
            return name.unicodeScalars.elementsEqual(apart.unicodeScalars) ? [name] : [name, apart]
        }
    }

    /// `tracker_directory`: the projects whose tasks the window makes links
    /// of, the owner's window alone being told of them.
    func trackerDirectory(context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let (mark, projects) = trackerState.directory.listing()
        return HelperRouteResponse(
            type: "tracker_directory",
            payload: [
                "mark": .number(Double(mark)),
                "projects": .array(
                    projects.map { project in
                        .object([
                            "project": .string(project.project),
                            "names": .array(Self.spellings(of: project.names).map(JSONValue.string)),
                            "numbers": .array(
                                project.numbers.ranges.map {
                                    .array([.number(Double($0.lowerBound)), .number(Double($0.upperBound))])
                                }),
                            "routines": .array(project.routines.map(JSONValue.string)),
                        ])
                    }),
            ])
    }
}
