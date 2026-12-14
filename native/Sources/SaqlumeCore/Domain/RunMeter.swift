import Foundation

/// How much of the machine a run, or a holder of the load desk, has been
/// using: processor seconds counted look by look over the members of its
/// tree, and averages of them over a window (task 150, design §2).
///
/// A look gets each member's `RunTimes`, its own time and its reaped
/// children's, and counts what grew since the last look:
///
/// - a member seen at the last look too: what its own and reaped time grew;
/// - a new member started after the last look: all of its time;
/// - a new member older than that (the first look, a process that moved in):
///   nothing, its time is from before the meter watched;
/// - a member gone from the table of processes: all of what it was last seen
///   with is taken away again, since the member of the run that reaped it
///   now holds all of it in its reaped time — what was before the first look
///   too (round 2 of the design's review, finding 3);
/// - a member that left the tree alive, under launchd: let go without a
///   minus, as its parent will never reap it.
///
/// A look that would count less than nothing counts zero. Pure: the reading
/// is the caller's (`RunTimeReading`), off the daemon's actor.
struct RunMeter: Equatable, Sendable {
    /// How many looks the ring keeps: more than the 150 s the longest
    /// question needs (`LoadRunWatch.noticeWindow` of 30-second averages)
    /// at a look every five seconds.
    static let capacity = 40

    private struct Point: Equatable, Sendable {
        let at: Date
        let used: TimeInterval
    }

    /// The members of the last look and what each had then.
    private var members: [ProcessIdentity: RunTimes] = [:]
    /// When the last look was, or the moment the run's processes count from.
    private var lastLook: Date?
    private var ring: [Point] = []

    /// Processor seconds counted since the meter began.
    private(set) var used: TimeInterval = 0

    /// A meter of a run first seen now. With [since], the look before (the
    /// cycle that did not see the run yet): a member started after it is
    /// counted whole at the first look, and the averages start there.
    init(since: Date? = nil) {
        lastLook = since
        if let since { ring = [Point(at: since, used: 0)] }
    }

    /// How many looks the ring holds.
    var looks: Int { ring.count }

    /// One look at the run: [members] are its tree in this cycle with the
    /// times read of them; [running] says whether a process is in this
    /// cycle's table at all.
    mutating func look(
        at now: Date, members current: [ProcessIdentity: RunTimes], running: (ProcessIdentity) -> Bool
    ) {
        var grown: TimeInterval = 0
        for (identity, times) in current {
            if let before = members[identity] {
                grown += times.total - before.total
            } else if let lastLook, Self.started(identity) > lastLook {
                grown += times.total
            }
        }
        for (identity, before) in members where current[identity] == nil && !running(identity) {
            grown -= before.total
        }
        used += max(0, grown)
        members = current
        lastLook = now
        let point = Point(at: now, used: used)
        if let last = ring.last, last.at == now {
            ring[ring.count - 1] = point
        } else {
            ring.append(point)
        }
        if ring.count > Self.capacity { ring.removeFirst(ring.count - Self.capacity) }
    }

    /// The cores the run used on average over the last [window] seconds up
    /// to [now], from the earliest look in it; a run younger than the window
    /// is averaged since its first look. Nil with no stretch to average.
    func cores(over window: TimeInterval, at now: Date) -> Double? {
        guard let last = ring.last else { return nil }
        let from = now.addingTimeInterval(-window - 0.001)
        guard let first = ring.first(where: { $0.at >= from }) else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        guard span > 0 else { return nil }
        return (last.used - first.used) / span
    }

    /// When a process started, by its identity (microseconds of the epoch).
    private static func started(_ identity: ProcessIdentity) -> Date {
        Date(timeIntervalSince1970: TimeInterval(identity.startTime) / 1_000_000)
    }
}
