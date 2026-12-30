import Foundation

@testable import SaqlumeCore

extension QueueStore {
    /// A queue there: the project says it and the owner allowed it.
    func write(_ queue: QueueDescription) throws {
        try QueueFile.make(
            .queue(name: queue.name, QueueFile.Queue(name: queue.name, places: queue.places, purpose: queue.purpose)),
            in: queue.project)
        try allow(queue)
    }

    func write(_ rule: LandingRule) throws {
        try QueueFile.make(.landing(rule.shape), in: rule.project)
        try allow(rule)
    }
}

extension QueueFile {
    /// Makes [edit] in the file of [project], with no desk and no history.
    static func make(_ edit: Edit, in project: String) throws {
        var said = Contents()
        if case let .contents(found) = read(project) { said = found }
        try FileManager.default.createDirectory(
            atPath: SaqlumeFolder.home(project), withIntermediateDirectories: true)
        try encode(said.making(edit)).write(to: URL(fileURLWithPath: path(of: project)), options: .atomic)
    }

    /// What a hall of a case makes the changes by.
    static let bare: QueueHall.Describing = { try make($1, in: $0) }
}
