import Foundation

/// The projects' queues on disk: `queues/<project>/<name>/queue.json` in the
/// helper's data (task 543). The helper alone writes them, on the owner's word;
/// the wrapper reads them itself, so a queue keeps its limit with no helper.
///
/// They are not in the project's folder: any session could change a file
/// there, and the owner's permission with it.
struct QueueStore: Sendable {
    /// What reading one queue's description came to. A file that is there and
    /// does not read is not a queue that is not there: a run is refused either
    /// way, but told the truth.
    enum Found: Equatable, Sendable {
        case queue(QueueDescription)
        case none
        case unreadable
    }

    let root: URL

    init(data: URL) {
        root = data.appendingPathComponent("queues", isDirectory: true)
    }

    /// The folder of the queue: its description and its desk's state.
    func folder(project: String, name: String) -> URL {
        folder(of: project).appendingPathComponent(LandingBranch.folder(name), isDirectory: true)
    }

    private func folder(of project: String) -> URL {
        root.appendingPathComponent(RoutineCommandRunner.projectDigest(project), isDirectory: true)
    }

    /// The queue of a branch (`@main`) is there while the project's landings
    /// are allowed.
    func read(project: String, name: String) -> Found {
        if let branch = LandingBranch.branch(of: name) {
            return switch landing(of: project) {
            case let .rule(rule): .queue(QueueDescription(landing: rule, branch: branch))
            case .none: .none
            case .unreadable: .unreadable
            }
        }
        guard QueueDescription.isName(name) else { return .none }
        let file = Self.file(in: folder(project: project, name: name))
        guard let data = try? Data(contentsOf: file) else {
            return FileManager.default.fileExists(atPath: file.path) ? .unreadable : .none
        }
        guard let read = Self.decode(data), read.project == project, read.name == name else { return .unreadable }
        return .queue(read)
    }

    /// The queues `project` made itself, by name: not its branches'.
    func queues(of project: String) -> [QueueDescription] {
        queues(in: folder(of: project)).filter { $0.project == project }
    }

    /// Every project's own queues.
    func all() -> [QueueDescription] {
        Self.names(in: root).flatMap { queues(in: root.appendingPathComponent($0, isDirectory: true)) }
    }

    func write(_ queue: QueueDescription) throws {
        let folder = folder(project: queue.project, name: queue.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(Stored(version: Stored.current, queue: queue)).write(to: Self.file(in: folder), options: .atomic)
    }

    /// The queue goes with its desk's state: one made later under the name is
    /// another queue.
    func remove(project: String, name: String) throws {
        guard LandingBranch.isQueue(name) else { return }
        let folder = folder(project: project, name: name)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// The queue as an ask speaks of it, or the landings by their name.
    func shape(project: String, name: String) -> QueueProposal.Shape? {
        if name == LandingRule.askName {
            guard case let .rule(rule) = landing(of: project) else { return nil }
            return QueueProposal.Shape(places: 1, purpose: "", landing: rule.shape)
        }
        guard case let .queue(found) = read(project: project, name: name) else { return nil }
        return found.shape
    }

    // MARK: - Landings

    enum Landing: Equatable, Sendable {
        case rule(LandingRule)
        case none
        case unreadable
    }

    /// How the branches of `project` are landed.
    func landing(of project: String) -> Landing {
        let file = Self.landingFile(in: folder(of: project))
        guard let data = try? Data(contentsOf: file) else {
            return FileManager.default.fileExists(atPath: file.path) ? .unreadable : .none
        }
        guard let rule = Self.decodeLanding(data), rule.project == project else { return .unreadable }
        return .rule(rule)
    }

    /// Every project's.
    func landings() -> [LandingRule] {
        Self.names(in: root).compactMap {
            (try? Data(contentsOf: Self.landingFile(in: root.appendingPathComponent($0, isDirectory: true))))
                .flatMap(Self.decodeLanding)
        }
    }

    func write(_ rule: LandingRule) throws {
        let folder = folder(of: rule.project)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(StoredLanding(version: StoredLanding.current, landing: rule))
            .write(to: Self.landingFile(in: folder), options: .atomic)
    }

    /// The landings are allowed no more: the rule goes first, and with it the
    /// queues of the branches.
    func removeLanding(of project: String) throws {
        let folder = folder(of: project)
        let file = Self.landingFile(in: folder)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        for name in Self.names(in: folder) where name.hasPrefix("@") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Notes which branch the folder of its queue is of: its name is a digest.
    func noteBranch(_ branch: String, project: String) throws {
        let folder = folder(project: project, name: LandingBranch.queue(branch))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(BranchNote(branch: branch)).write(to: Self.branchFile(in: folder), options: .atomic)
    }

    /// The branches of `project` whose queues have folders.
    func branches(of project: String) -> [String] {
        let folder = folder(of: project)
        return Self.names(in: folder).filter { $0.hasPrefix("@") }.compactMap { name in
            let file = Self.branchFile(in: folder.appendingPathComponent(name, isDirectory: true))
            guard let note = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(BranchNote.self, from: $0) }),
                  LandingBranch.folder(LandingBranch.queue(note.branch)) == name
            else { return nil }
            return note.branch
        }
    }

    private struct BranchNote: Codable { let branch: String }

    private struct StoredLanding: Codable {
        static let current = 1
        let version: Int
        let landing: LandingRule
    }

    private static func landingFile(in folder: URL) -> URL { folder.appendingPathComponent("landing.json") }
    private static func branchFile(in folder: URL) -> URL { folder.appendingPathComponent("branch.json") }

    private static func decodeLanding(_ data: Data) -> LandingRule? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let read = try? decoder.decode(StoredLanding.self, from: data), read.version == StoredLanding.current
        else { return nil }
        // Through the initializer, for its limits.
        return LandingRule(
            project: read.landing.project, into: read.landing.into, by: read.landing.by, check: read.landing.check,
            allowed: read.landing.allowed)
    }

    // MARK: - The file

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private struct Stored: Codable {
        static let current = 1
        let version: Int
        let queue: QueueDescription
    }

    private static func file(in folder: URL) -> URL { folder.appendingPathComponent("queue.json") }

    private static func decode(_ data: Data) -> QueueDescription? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let read = try? decoder.decode(Stored.self, from: data), read.version == Stored.current else { return nil }
        // Through the initializer, for its limits: a file edited by hand is
        // held to them too.
        return QueueDescription(
            project: read.queue.project, name: read.queue.name, places: read.queue.places,
            purpose: read.queue.purpose, allowed: read.queue.allowed)
    }

    private func queues(in folder: URL) -> [QueueDescription] {
        Self.names(in: folder).compactMap { name in
            let file = Self.file(in: folder.appendingPathComponent(name, isDirectory: true))
            guard let read = (try? Data(contentsOf: file)).flatMap(Self.decode), read.name == name else { return nil }
            return read
        }
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
}
