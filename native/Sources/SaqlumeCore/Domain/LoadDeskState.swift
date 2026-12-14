import Foundation

/// The load desk as the snapshot shows it (R16): who holds the places, who
/// waits, which places runs outside the desk hold, and whether the owner
/// holds the queue. The window (task 151) and MCP (task 149) read it; the
/// tokens are those `stop_load_run` takes.
struct LoadDeskState: Codable, Equatable, Sendable {
    let held: Bool
    let places: Int
    let share: LoadShare
    /// Whether the desk sees the file queue's folder. Without it places are
    /// handed out without files, and runs of the file queue are not counted.
    let files: Bool
    /// The requests granted or holding a place, by place.
    let holders: [LoadDeskHolder]
    /// The queue, in the order it is served.
    let waiting: [LoadDeskWaiter]
    /// The places locked by runs the desk does not count, by place.
    let outside: [LoadTakenPlace]
}

/// A request given a place.
struct LoadDeskHolder: Codable, Equatable, Sendable {
    let token: String
    let place: Int
    let session: String?
    let cwd: String
    let label: String
    let command: [String]
    /// When the request first stood in a queue.
    let since: Date
    /// When it said it locked the file; nil while the grant waits for that.
    let heldSince: Date?
    /// Whether the owner asked it to stop.
    let stopping: Bool
    /// The session's name as the window shows it.
    var sessionName: String? = nil
}

/// A request in the queue.
struct LoadDeskWaiter: Codable, Equatable, Sendable {
    let token: String
    /// From 1.
    let position: Int
    let session: String?
    let cwd: String
    let label: String
    let command: [String]
    let since: Date
    /// The session's name as the window shows it.
    var sessionName: String? = nil
}

/// A place whose file is locked by a run the desk does not count: a perl
/// holder of `scripts/check_queue.sh` (an old copy, hisbible, the owner's
/// terminal) or a wrapper whose connection is gone.
struct LoadTakenPlace: Codable, Equatable, Sendable {
    let place: Int
    /// The first line of the file, which the holder writes when it takes the
    /// lock; nil when the file is empty or cannot be read.
    let label: String?
}
