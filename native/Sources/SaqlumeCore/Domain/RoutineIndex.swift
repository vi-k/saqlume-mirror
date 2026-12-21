import Foundation

/// A project's routines (task 426): the live ones by their keys, each the
/// carrier of its feed, files and header (`TrackerItem` with a
/// `routineKey`), and the archive of closed ones. Apart from the tasks:
/// a routine has no number, no place in the order of tasks and no row in
/// the archive of tasks.
struct RoutineIndex: Equatable, Sendable {
    /// The live routines, by key.
    var live: [RoutineKey: TrackerItem] = [:]
    /// The names in each routine's folder, by the folder, as
    /// `TrackerIndex.contents` holds a task's.
    var contents: [String: [String]] = [:]

    static let empty = RoutineIndex()

    /// The live routines in the order of their keys.
    var sorted: [TrackerItem] { live.keys.sorted().compactMap { live[$0] } }

    func item(_ key: RoutineKey) -> TrackerItem? { live[key] }
}
