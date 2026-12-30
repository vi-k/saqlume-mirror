#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What a project says of its queues and of how its branches are landed:
/// `.saqlume/queues.json` (task 616). It goes with the project's files, and
/// anybody who works there may change it; so it allows nothing by itself. What
/// the owner allowed is the helper's, and `QueueStore` puts the two together.
enum QueueFile {
    static let name = "queues.json"
    static let maximumBytes = 64 * 1024

    struct Queue: Codable, Equatable, Sendable {
        let name: String
        let places: Int
        let purpose: String

        /// Nil for what a queue cannot have (`QueueDescription`).
        init?(name: String, places: Int, purpose: String) {
            guard let held = QueueDescription(
                project: "", name: name, places: places, purpose: purpose, allowed: .init(words: "", at: .distantPast, session: nil))
            else { return nil }
            (self.name, self.places, self.purpose) = (held.name, held.places, held.purpose)
        }

        var shape: QueueProposal.Shape { QueueProposal.Shape(places: places, purpose: purpose) }
    }

    /// All the file says.
    struct Contents: Equatable, Sendable {
        var landing: LandingShape?
        /// By name.
        var queues: [Queue] = []

        func queue(_ name: String) -> Queue? { queues.first { $0.name == name } }

        func making(_ edit: Edit) -> Contents {
            var made = self
            switch edit {
            case let .queue(name, queue):
                made.queues.removeAll { $0.name == name }
                if let queue { made.queues.append(queue) }
                made.queues.sort { $0.name < $1.name }
            case let .landing(shape):
                made.landing = shape
            }
            return made
        }
    }

    /// A change of the file, on the owner's word.
    enum Edit: Equatable, Sendable {
        case queue(name: String, Queue?)
        case landing(LandingShape?)

        /// As the history of `.saqlume` says it.
        var summary: String {
            switch self {
            case let .queue(name, queue): queue == nil ? "Remove queue \(name)" : "Set queue \(name)"
            case let .landing(shape): shape == nil ? "Land no branches" : "Set how branches are landed"
            }
        }
    }

    enum Read: Equatable, Sendable {
        case contents(Contents)
        case none
        /// It is there and says nothing that can be gone by, or is no file.
        case unreadable
    }

    static func path(of project: String) -> String { project + "/" + SaqlumeFolder.name + "/" + name }

    /// The whole file or nothing of it: a queue passed over would be taken for
    /// one that is not there.
    static func read(_ project: String) -> Read {
        guard SaqlumeFolder.isThere(project) else { return .none }
        let path = path(of: project)
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .none : .unreadable }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= maximumBytes,
              let data = FileManager.default.contents(atPath: path), let contents = decode(data)
        else { return .unreadable }
        return .contents(contents)
    }

    private struct Stored: Codable {
        static let current = 1
        let version: Int
        let landing: LandingShape?
        let queues: [Queue]?
    }

    static func decode(_ data: Data) -> Contents? {
        guard data.count <= maximumBytes, let read = try? JSONDecoder().decode(Stored.self, from: data),
              read.version == Stored.current
        else { return nil }
        // Through the initializers, for their limits.
        let said = read.queues ?? []
        let queues = said.compactMap { Queue(name: $0.name, places: $0.places, purpose: $0.purpose) }
        guard queues.count == said.count, Set(queues.map(\.name)).count == queues.count else { return nil }
        var landing: LandingShape?
        if let said = read.landing {
            guard let held = LandingRule(
                project: "", into: said.into, by: said.by, check: said.check,
                allowed: .init(words: "", at: .distantPast, session: nil))
            else { return nil }
            landing = held.shape
        }
        return Contents(landing: landing, queues: queues.sorted { $0.name < $1.name })
    }

    static func encode(_ contents: Contents) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(
            Stored(version: Stored.current, landing: contents.landing, queues: contents.queues)) + Data("\n".utf8)
    }
}
