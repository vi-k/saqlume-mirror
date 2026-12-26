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
        root.appendingPathComponent(RoutineCommandRunner.projectDigest(project), isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    func read(project: String, name: String) -> Found {
        guard QueueDescription.isName(name) else { return .none }
        let file = Self.file(in: folder(project: project, name: name))
        guard let data = try? Data(contentsOf: file) else {
            return FileManager.default.fileExists(atPath: file.path) ? .unreadable : .none
        }
        guard let read = Self.decode(data), read.project == project, read.name == name else { return .unreadable }
        return .queue(read)
    }

    /// The queues of `project`, by name.
    func queues(of project: String) -> [QueueDescription] {
        queues(in: root.appendingPathComponent(RoutineCommandRunner.projectDigest(project), isDirectory: true))
            .filter { $0.project == project }
    }

    /// Every project's queues.
    func all() -> [QueueDescription] {
        Self.names(in: root).flatMap { queues(in: root.appendingPathComponent($0, isDirectory: true)) }
    }

    func write(_ queue: QueueDescription) throws {
        let folder = folder(project: queue.project, name: queue.name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Stored(version: Stored.current, queue: queue)).write(to: Self.file(in: folder), options: .atomic)
    }

    /// The queue goes with its desk's state: one made later under the name is
    /// another queue.
    func remove(project: String, name: String) throws {
        guard QueueDescription.isName(name) else { return }
        let folder = folder(project: project, name: name)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - The file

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
