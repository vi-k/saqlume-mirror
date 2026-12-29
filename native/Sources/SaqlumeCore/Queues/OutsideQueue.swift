import Foundation

/// A queue saqlume shows and does not keep (task 604): a line for `sh` that
/// prints its state. The window runs it while the owner looks at the block; the
/// helper only keeps what the owner allowed, for the whole computer.
struct OutsideQueue: Codable, Equatable, Sendable {
    static let most = 16
    static let maximumCommand = 500

    let name: String
    let command: String
    let allowed: QueueDescription.Allowed

    var shape: QueueProposal.Shape { .outside(command) }

    /// The command as it is kept; nil for one that cannot be: none, too long,
    /// or of several lines, for the owner is shown one.
    static func command(_ said: String?) -> String? {
        guard let line = said?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty,
              line.count <= maximumCommand, !line.contains(where: { $0.isNewline || $0 == "\0" })
        else { return nil }
        return line
    }
}

extension QueueProposal {
    /// The project of an ask about an outside queue: none, and no real one is
    /// written so, for a root begins with a slash.
    static let noProject = ""

    var isOutside: Bool { project == Self.noProject }
}

extension QueueProposal.Shape {
    static func outside(_ command: String) -> Self { Self(places: 1, purpose: "", outside: command) }
}

/// The outside queues on disk, `outside-queues.json` beside `queue-asks.json`.
/// Not in a project's folder: a project cloned from elsewhere would bring a
/// command with it.
struct OutsideQueuesFile: Sendable {
    static let name = "outside-queues.json"

    private let url: URL

    init(folder: URL) { url = folder.appendingPathComponent(Self.name) }

    /// None when there is no file.
    func read() throws -> [OutsideQueue] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([OutsideQueue].self, from: Data(contentsOf: url))
    }

    func write(_ queues: [OutsideQueue]) throws {
        try JSONEncoder().encode(queues).write(to: url, options: .atomic)
    }
}

/// An outside queue as the snapshot shows it.
struct OutsideQueueShown: Codable, Equatable, Sendable {
    let name: String
    let command: String
    var allowed: ProjectQueueState.Allowed

    init(_ queue: OutsideQueue) {
        name = queue.name
        command = queue.command
        allowed = ProjectQueueState.Allowed(
            words: nil, at: queue.allowed.at, sessionName: queue.allowed.session, own: queue.allowed.own)
    }
}

/// What `show_queue` asks.
struct OutsideQueueRequest: Equatable, Sendable {
    let name: String
    var command: String?
    var remove = false
}
