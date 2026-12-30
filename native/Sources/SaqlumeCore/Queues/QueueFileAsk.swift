#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What a project's `queues.json` says and the owner did not allow, put to
/// them with no session that asks (task 616). It is kept nowhere: it is read of
/// the file and the permission, stands while they differ, and goes with the
/// description or with the owner's answer.
struct QueueFileAsk: Equatable, Sendable {
    static let mark = "file:"

    let project: String
    /// A queue's, or the landings' (`LandingRule.askName`).
    let name: String
    /// What the project says.
    let shape: QueueProposal.Shape
    /// What the owner allowed; nil for nothing.
    let was: QueueProposal.Shape?
    /// When the file was written.
    let at: Date

    /// Of the very thing said: another number of places is another ask, and a
    /// press on the first is not taken for it.
    var id: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let said = (try? encoder.encode(QueueProposal(project: project, name: name, shape: shape))) ?? Data()
        return Self.mark + RoutineCommandRunner.projectDigest(String(decoding: said, as: UTF8.self))
    }

    var isOfLandings: Bool { name == LandingRule.askName }

    var shown: QueueProposalShown {
        QueueProposalShown(
            id: id, kind: was == nil ? .make : .change, project: project, name: name,
            places: isOfLandings ? nil : shape.places, purpose: isOfLandings ? nil : shape.purpose,
            placesWas: isOfLandings ? nil : was?.places, purposeWas: isOfLandings ? nil : was?.purpose,
            landing: shape.landing, landingWas: was?.landing, fromFile: true, at: at)
    }
}

extension QueueStore {
    /// What the file of `project` asks of the owner now, the queues by name
    /// and the landings after them.
    func fileAsks(of project: String) -> [QueueFileAsk] {
        guard case let .contents(said) = QueueFile.read(project) else { return [] }
        let declined = declined(in: project)
        let written = (try? FileManager.default.attributesOfItem(atPath: QueueFile.path(of: project)))?[.modificationDate]
        return (said.queues.map(\.name) + (said.landing == nil ? [] : [LandingRule.askName])).compactMap { name -> QueueFileAsk? in
            guard let shape = self.said(project: project, name: name) else { return nil }
            let was = self.shape(project: project, name: name)
            guard was != shape, declined[name] != shape else { return nil }
            return QueueFileAsk(project: project, name: name, shape: shape, was: was, at: written as? Date ?? .distantPast)
        }
    }

    // MARK: - Declined

    private struct Declined: Codable {
        static let current = 1
        var version = current
        /// By the name; the last thing declined of each.
        var shapes: [String: QueueProposal.Shape]
    }

    private func declinedFile(of project: String) -> URL { folder(of: project).appendingPathComponent("declined.json") }

    /// What the owner declined of the project's file, by name: said again, it
    /// is not asked again.
    func declined(in project: String) -> [String: QueueProposal.Shape] {
        guard let read = (try? Data(contentsOf: declinedFile(of: project)))
            .flatMap({ try? JSONDecoder().decode(Declined.self, from: $0) }), read.version == Declined.current
        else { return [:] }
        return read.shapes
    }

    func decline(_ shape: QueueProposal.Shape, name: String, in project: String) throws {
        var shapes = declined(in: project)
        shapes[name] = shape
        try FileManager.default.createDirectory(at: folder(of: project), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Declined(shapes: shapes)).write(to: declinedFile(of: project), options: .atomic)
    }

    /// The owner allowed something of `name` since: what they declined before
    /// is asked again if it is said again.
    func forgetDeclined(_ name: String, in project: String) {
        var shapes = declined(in: project)
        guard shapes.removeValue(forKey: name) != nil else { return }
        if shapes.isEmpty {
            try? FileManager.default.removeItem(at: declinedFile(of: project))
        } else {
            try? JSONEncoder().encode(Declined(shapes: shapes)).write(to: declinedFile(of: project), options: .atomic)
        }
    }
}

/// The files of the projects' queues as the helper last saw them, and what they
/// ask of the owner.
struct QueueFileAsks: Equatable, Sendable {
    /// When a file was written, its size and its inode; nil for none.
    typealias Print = [Int64]

    private var prints: [String: Print?] = [:]
    private var asks: [String: [QueueFileAsk]] = [:]

    var all: [QueueFileAsk] { asks.keys.sorted().flatMap { asks[$0] ?? [] } }

    subscript(id: String) -> QueueFileAsk? { all.first { $0.id == id } }

    /// Those of `projects` whose file is not as it was seen.
    func changed(_ now: [String: Print?]) -> [String] {
        now.filter { prints[$0.key] != .some($0.value) }.map(\.key).sorted()
    }

    /// Takes what a reading of `project` found; whether that changed anything.
    mutating func take(_ found: [QueueFileAsk], print: Print?, of project: String) -> Bool {
        prints[project] = .some(print)
        let now = found.isEmpty ? nil : found
        guard asks[project] != now else { return false }
        asks[project] = now
        return true
    }

    static func print(of project: String) -> Print? {
        var info = stat()
        guard lstat(QueueFile.path(of: project), &info) == 0 else { return nil }
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        return [
            Int64(info.st_size), Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec),
            Int64(bitPattern: UInt64(info.st_ino)),
        ]
    }
}
