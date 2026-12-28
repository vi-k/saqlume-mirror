/// How the queues of the machine's heavy runs and the projects' own differ
/// where one mechanism keeps them both (task 548). What a run alone can do, be
/// paused, give its place up or wait for the machine to be free, is not here:
/// the desk does it to whoever asks for it, and a project's queue has none.
extension QueueKey {
    /// Kept by saqlume itself: it has no description on the disk, and nobody
    /// makes, changes or removes it.
    var isMachine: Bool {
        if case .machine = self { true } else { false }
    }

    /// What closes a circle is refused here. A run is never put off for the
    /// queue's sake: it goes at once, past it.
    var turnsAway: Bool { !isMachine }

    /// Whether a place is held for nothing is judged by what its command asks
    /// of the processor. One of a project's queue may ask for little and be at
    /// its work, a merge that waits for a server.
    var goesByWork: Bool { isMachine }

    /// Whoever has a place and left no name in its file.
    var nameless: String { isMachine ? "a run" : "a command" }
}
