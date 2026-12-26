import Foundation

/// What parts the work of a task (task 452): a round of review, work the
/// owner asked to change, and its ends.
enum ChangeBoundaryKind: String, Codable, Sendable {
    case start, review, rework, end
}

/// A moment of a task's work kept whole: the copy as it was, and the world
/// without the task then.
struct ChangeBoundary: Codable, Equatable, Sendable {
    let id: Int
    let kind: ChangeBoundaryKind
    /// The stage it was at, by its key.
    var stage: String?
    /// The round of a review, as the feed counts them.
    var round: Int?
    /// Whether the owner returned the task rather than asked in words.
    var returned = false
    /// The brief of a review: one given again is no new boundary.
    var brief: Int?
    /// The packet of the owner's comments on the changes the work goes on
    /// after (task 382), by its number: of a `rework`, for a helper from
    /// before them reads no other kind.
    var packet: Int?
    /// Seconds since the epoch.
    let at: Int
    /// The working copy.
    var root: String?
    var capture = ChangeCapture()
    /// The world without the task; nil while it is not worked out.
    var world: String?
    /// Paths where the task's lines and others' cannot be parted.
    var mixed: [String] = []
    /// Others worked in the same folder, or whose the work is cannot be
    /// told.
    var isShared = false
    /// What was not committed then is not known.
    var isBare = false
    /// It is the last look at a copy gone since: what was done after it is
    /// not here. Nil in a record of before it was kept.
    var isCut: Bool?
    /// Why there is no state here.
    var failed: String?

    /// Whether a change can be counted from here or to here.
    var isWhole: Bool { failed == nil && (capture.tree == nil || world != nil) }
}

/// How much a stretch of work changed.
struct ChangeCount: Codable, Equatable, Sendable {
    var files = 0
    var added = 0
    var removed = 0
}

/// Everything kept of a task's changes, `changes.json` in its folder of the
/// store.
struct TaskChangeRecord: Codable, Equatable, Sendable {
    static let version = 1

    var version = TaskChangeRecord.version
    var project: String
    var number: Int
    /// The copy the work goes on in, and whether the session named it.
    var root: String?
    var isNamed = false
    /// The other repository of the project the copy is of (task 469), nil
    /// for the tracker's own. The record outlives the copy and the line of
    /// the project's list that named it.
    var repository: Repository?
    var spans: [Span] = []
    /// The task's commits found so far.
    var own: [String] = []
    /// The commits of others' that are the task's work squashed, each with
    /// the paths where not all is its own. Nil in a record of before they
    /// were kept.
    var squashes: [String: [String]]?
    var boundaries: [ChangeBoundary] = []
    /// The copy as it was let go with nobody at work on the task since.
    var released: ChangeBoundary?
    /// Comments of the owner's sent while nobody was at work on the task:
    /// the work goes on after them from when it is taken (task 382).
    var awaiting: Awaiting?
    /// The files renamed between two boundaries, `<from>-<to>`, as pairs of
    /// the name before and after.
    var renames: [String: [[String]]]?
    /// The copy as the window last asked of it.
    var live: ChangeBoundary?
    /// What `live` was worked out of; the same again needs no working out.
    var liveKey: String?
    /// Put together from the tracker's own records: the task began before
    /// its changes were kept.
    var isOld = false
    /// Of an old task whose copy is gone the rounds of review are all there
    /// is.
    var hasReviewsOnly = false
    /// The counts of the stretches between boundaries, `<from>-<to>`.
    var counts: [String: ChangeCount] = [:]
    /// The counts of the stretches up to `live`, by where each begins, and
    /// the state of it they are of.
    var liveCounts: LiveCounts?

    struct LiveCounts: Codable, Equatable, Sendable {
        let state: String
        var from: [Int: ChangeCount] = [:]
    }

    /// A time the task was held, and the copy it was held in.
    struct Span: Codable, Equatable, Sendable {
        var root: String?
        var work: WorkSpan
    }

    struct Repository: Codable, Equatable, Sendable {
        /// Its main clone.
        let folder: String
        /// Its main branch as the project listed it.
        var main: String?
    }

    struct Awaiting: Codable, Equatable, Sendable {
        let packet: Int
        var stage: String?
        var returned = false
    }

    var isOpen: Bool { spans.last.map { $0.work.end == nil } ?? false }
}

/// Whose work a folder of changes is of: a task's by its number, or a
/// session's by its vendor and id (task 453).
enum ChangeOwner: Hashable, Sendable {
    case task(Int)
    case session(String)

    /// The owner that is the session [id] of [vendor]; nil for an id that is
    /// no plain name: it stands in a path.
    static func session(vendor: AgentVendor, id: String) -> ChangeOwner? {
        let name = "\(vendor.rawValue)-\(id.lowercased())"
        return isSession(name) ? .session(name) : nil
    }

    /// Whether [name] can be a session's folder: a vendor, and an id. One of
    /// digits alone would be a task's.
    static func isSession(_ name: String) -> Bool {
        name.range(of: #"^[a-z][a-z0-9]*-[a-z0-9][a-z0-9_-]{0,99}$"#, options: .regularExpression) != nil
    }

    /// The name of its folder in the project's.
    var folder: String {
        switch self {
        case let .task(number): String(number)
        case let .session(name): name
        }
    }
}

/// The folder of one owner's changes: its objects, its record and the files
/// of a run. Nothing of it is in the project or its tracker, and taking the
/// folder away takes everything kept of the work.
struct TaskChangeStore: Sendable {
    let folder: String

    var objects: String { folder + "/objects" }
    var scratch: String { folder + "/scratch" }
    var recordPath: String { folder + "/changes.json" }
    /// Stands in for the project's repository where there is none.
    var repository: String { folder + "/repository" }

    /// Where the changes of [project]'s tasks are, under the helper's
    /// folder [base], by the project's last name and a digest of its path.
    static func folder(base: String, project: String) -> String {
        let digest = TrackerBriefPackage.sha256(Data(project.utf8)).prefix(12)
        return base + "/changes/\((project as NSString).lastPathComponent)-\(digest)"
    }

    init(base: String, project: String, owner: ChangeOwner) {
        folder = Self.folder(base: base, project: project) + "/" + owner.folder
    }

    func prepare() throws {
        for path in [objects, scratch] {
            try FileManager.default.createDirectory(
                atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    /// Git over the copy [root]; over a repository of the store's own when
    /// the copy is in none.
    func git(root: String?, seconds: TimeInterval = 30) throws -> (git: ChangeGit, hasCode: Bool) {
        try prepare()
        if let root, var git = ChangeGit(folder: root, objects: objects, scratch: scratch) {
            git.seconds = seconds
            return (git, true)
        }
        if !FileManager.default.fileExists(atPath: repository + "/HEAD") {
            let made = TrackerHistory.runInFolder(["init", "-q", "--bare", repository], folder: folder, seconds: seconds)
            guard made.status == 0 else { throw ChangeGitError(what: "init", said: made.error) }
        }
        guard var git = ChangeGit(folder: repository, objects: objects, scratch: scratch) else {
            throw ChangeGitError(what: "init", said: "no repository in the store")
        }
        git.seconds = seconds
        return (git, false)
    }

    /// The record, nil when there is none. One that cannot be read is put
    /// aside, and the task goes by the tracker's records as an old one.
    func load() -> TaskChangeRecord? { load(TaskChangeRecord.self) { $0.version == TaskChangeRecord.version } }

    func load<Record: Decodable>(_ type: Record.Type, isKnown: (Record) -> Bool) -> Record? {
        guard let data = FileManager.default.contents(atPath: recordPath) else { return nil }
        if let record = try? JSONDecoder().decode(type, from: data), isKnown(record) { return record }
        let aside = recordPath + ".unread"
        try? FileManager.default.removeItem(atPath: aside)
        try? FileManager.default.moveItem(atPath: recordPath, toPath: aside)
        return nil
    }

    func save(_ record: some Encodable) throws {
        try prepare()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(record).write(to: URL(fileURLWithPath: recordPath), options: .atomic)
    }

    // MARK: Packs

    /// The most packs a task's folder holds before they become one.
    static let mostPacks = 4

    /// Keeps in one pack everything [trees] and [commits] need that the
    /// main branch at [trunks] does not have: the project may clean away
    /// what a rebase left behind, and the task's work must outlive it.
    /// [blobs] are kept whatever has them.
    func pack(
        trees: [String], commits: [String], trunks: [String], blobs: [String] = [], git: ChangeGit
    ) throws {
        guard !trees.isEmpty || !commits.isEmpty || !blobs.isEmpty else { return }
        // A tree alone would be listed whole: as a commit over the main
        // branch only what differs is.
        let parents = trunks.flatMap { ["-p", $0] }
        var tips = commits
        for tree in trees {
            tips.append(try git.line([
                "-c", "user.name=Saqlume", "-c", "user.email=saqlume@localhost", "-c", "commit.gpgSign=false",
                "commit-tree", tree, "-m", "kept",
            ] + parents))
        }
        var ids = Data(blobs.map { $0 + "\n" }.joined().utf8)
        let asked = tips.joined(separator: "\n") + "\n" + trunks.map { "^\($0)\n" }.joined()
        let listed = tips.isEmpty ? Data() : try git.output(["rev-list", "--objects", "--stdin"], input: Data(asked.utf8))
        for line in listed.split(separator: UInt8(ascii: "\n")) {
            ids.append(contentsOf: line.prefix { $0 != UInt8(ascii: " ") })
            ids.append(UInt8(ascii: "\n"))
        }
        guard !ids.isEmpty else { return }
        try FileManager.default.createDirectory(atPath: objects + "/pack", withIntermediateDirectories: true)
        try git.output(["pack-objects", "-q", objects + "/pack/pack"], input: ids)
        try gatherPacks(git)
    }

    private var packs: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: objects + "/pack")) ?? [])
            .filter { $0.hasSuffix(".pack") }.map { objects + "/pack/" + $0.dropLast(".pack".count) }.sorted()
    }

    /// Makes one pack of many: git looks through each in turn.
    private func gatherPacks(_ git: ChangeGit) throws {
        let old = packs
        guard old.count > Self.mostPacks else { return }
        var ids = Set<String>()
        for pack in old {
            let index = try git.output(["show-index"], file: pack + ".idx")
            for line in String(decoding: index, as: UTF8.self).split(separator: "\n") {
                let parts = line.split(separator: " ")
                if parts.count > 1 { ids.insert(String(parts[1])) }
            }
        }
        let made = try git.line(
            ["pack-objects", "-q", objects + "/pack/pack"], input: Data(ids.sorted().map { $0 + "\n" }.joined().utf8))
        for pack in old where !pack.hasSuffix("pack-" + made) {
            for end in [".idx", ".rev", ".pack"] { try? FileManager.default.removeItem(atPath: pack + end) }
        }
    }

    /// Takes away the loose objects older than [age]: what a boundary needs
    /// is packed, and the rest was the window's looks at the copy.
    func sweepLoose(olderThan age: TimeInterval = 3600, now: Date = Date()) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: objects)) ?? [] where name.count == 2 {
            let path = objects + "/" + name
            for file in (try? fm.contentsOfDirectory(atPath: path)) ?? [] {
                var info = stat()
                guard lstat(path + "/" + file, &info) == 0 else { continue }
                if now.timeIntervalSince1970 - TimeInterval(info.st_mtimespec.tv_sec) > age {
                    try? fm.removeItem(atPath: path + "/" + file)
                }
            }
        }
    }
}
