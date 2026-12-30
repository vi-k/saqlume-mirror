import Foundation

/// The projects' queues on disk: what a project says of them, in its
/// `.saqlume/queues.json` (`QueueFile`), and what the owner allowed,
/// `queues/<project>/<name>/queue.json` in the helper's data (tasks 543, 616).
/// The helper alone writes what is allowed, on the owner's word; the wrapper
/// reads both itself, so a queue keeps its limit with no helper.
///
/// A queue is there when the two say the same. The permission is not in the
/// project's folder: any session could change a file there, and the owner's
/// permission with it, and a project cloned would bring its own.
struct QueueStore: Sendable {
    /// What reading one queue's description came to. A file that is there and
    /// does not read is not a queue that is not there: a run is refused either
    /// way, but told the truth.
    enum Found: Equatable, Sendable {
        case queue(QueueDescription)
        /// The project says this, and the owner allowed another thing, or
        /// nothing: no command goes by it till they do.
        case unallowed(QueueProposal.Shape, allowed: QueueDescription?)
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

    func folder(of project: String) -> URL {
        root.appendingPathComponent(RoutineCommandRunner.projectDigest(project), isDirectory: true)
    }

    /// The queue of a branch (`@main`) is there while the project's landings
    /// are allowed.
    func read(project: String, name: String) -> Found {
        if let branch = LandingBranch.branch(of: name) {
            return switch landing(of: project) {
            case let .rule(rule): .queue(QueueDescription(landing: rule, branch: branch))
            case let .unallowed(shape, allowed):
                .unallowed(
                    QueueProposal.Shape(places: 1, purpose: "", landing: shape),
                    allowed: allowed.map { QueueDescription(landing: $0, branch: branch) })
            case .none: .none
            case .unreadable: .unreadable
            }
        }
        guard QueueDescription.isName(name) else { return .none }
        switch QueueFile.read(project) {
        case .none: return .none
        case .unreadable: return .unreadable
        case let .contents(said):
            guard let queue = said.queue(name) else { return .none }
            // A permission that does not read allows nothing.
            let allowed = permission(project: project, name: name)
            guard let allowed, allowed.shape == queue.shape else { return .unallowed(queue.shape, allowed: allowed) }
            return .queue(allowed)
        }
    }

    /// What `reading` comes to, read again a moment later when it is another
    /// thing than allowed: the helper writes the two files one after the other.
    func settled(_ reading: (QueueStore) -> Found) -> Found {
        let first = reading(self)
        guard case .unallowed = first else { return first }
        usleep(Self.betweenWrites)
        return reading(self)
    }

    func settledLanding(of project: String) -> Landing {
        let first = landing(of: project)
        guard case .unallowed = first else { return first }
        usleep(Self.betweenWrites)
        return landing(of: project)
    }

    /// In microseconds.
    private static let betweenWrites: UInt32 = 500_000

    /// What the owner allowed of queue `name`, whatever the project says of it
    /// now; nil for nothing, or a file that does not read.
    func permission(project: String, name: String) -> QueueDescription? {
        guard QueueDescription.isName(name) else { return nil }
        let file = Self.file(in: folder(project: project, name: name))
        guard let read = (try? Data(contentsOf: file)).flatMap(Self.decode), read.project == project, read.name == name
        else { return nil }
        return read
    }

    /// The queues `project` made itself, by name: not its branches', and not
    /// those that wait for the owner.
    func queues(of project: String) -> [QueueDescription] {
        described(of: project).compactMap { said in
            permission(project: project, name: said.name).flatMap { $0.shape == said.shape ? $0 : nil }
        }
    }

    /// The queues `project` says it has, allowed or not, by name.
    func described(of project: String) -> [QueueFile.Queue] {
        guard case let .contents(said) = QueueFile.read(project) else { return [] }
        return said.queues
    }

    /// Every project's own queues.
    func all() -> [QueueDescription] { permissions().filter { read(project: $0.project, name: $0.name) == .queue($0) } }

    /// All the owner allowed of the projects' own queues.
    func permissions() -> [QueueDescription] {
        Self.names(in: root).flatMap { queues(in: root.appendingPathComponent($0, isDirectory: true)) }
    }

    /// Writes what the owner allowed: the project's file says the same or the
    /// queue is not there.
    func allow(_ queue: QueueDescription) throws {
        let folder = folder(project: queue.project, name: queue.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(Stored(version: Stored.current, queue: queue)).write(to: Self.file(in: folder), options: .atomic)
        forgetDeclined(queue.name, in: queue.project)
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
    /// What the owner allowed of it, while the project says anything of it:
    /// another thing said there is what they are asked.
    func shape(project: String, name: String) -> QueueProposal.Shape? {
        if name == LandingRule.askName {
            return switch landing(of: project) {
            case let .rule(rule), let .unallowed(_, rule?):
                QueueProposal.Shape(places: 1, purpose: "", landing: rule.shape)
            case .unallowed, .none, .unreadable: nil
            }
        }
        return switch read(project: project, name: name) {
        case let .queue(found), let .unallowed(_, found?): found.shape
        case .unallowed, .none, .unreadable: nil
        }
    }

    /// What the project's file says of the queue, or of its landings, allowed
    /// or not.
    func said(project: String, name: String) -> QueueProposal.Shape? {
        guard case let .contents(said) = QueueFile.read(project) else { return nil }
        guard name == LandingRule.askName else { return said.queue(name)?.shape }
        return said.landing.map { QueueProposal.Shape(places: 1, purpose: "", landing: $0) }
    }

    // MARK: - Landings

    enum Landing: Equatable, Sendable {
        case rule(LandingRule)
        /// As `Found.unallowed`.
        case unallowed(LandingShape, allowed: LandingRule?)
        case none
        case unreadable
    }

    /// How the branches of `project` are landed.
    func landing(of project: String) -> Landing {
        switch QueueFile.read(project) {
        case .none: return .none
        case .unreadable: return .unreadable
        case let .contents(said):
            guard let shape = said.landing else { return .none }
            let allowed = landingPermission(of: project)
            guard let allowed, allowed.shape == shape else { return .unallowed(shape, allowed: allowed) }
            return .rule(allowed)
        }
    }

    /// What the owner allowed of the landings, whatever the project says now.
    func landingPermission(of project: String) -> LandingRule? {
        let read = (try? Data(contentsOf: Self.landingFile(in: folder(of: project)))).flatMap(Self.decodeLanding)
        return read?.project == project ? read : nil
    }

    /// What the owner allowed of every project's.
    func landings() -> [LandingRule] {
        Self.names(in: root).compactMap {
            (try? Data(contentsOf: Self.landingFile(in: root.appendingPathComponent($0, isDirectory: true))))
                .flatMap(Self.decodeLanding)
        }
    }

    func allow(_ rule: LandingRule) throws {
        let folder = folder(of: rule.project)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(StoredLanding(version: StoredLanding.current, landing: rule))
            .write(to: Self.landingFile(in: folder), options: .atomic)
        forgetDeclined(LandingRule.askName, in: rule.project)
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
