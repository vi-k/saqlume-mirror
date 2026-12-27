import Foundation

/// Whether a run asks for next to no processor (task 552): a place it holds is
/// held for nothing (`PlaceWatch`), and beside it the machine works for nobody
/// with a place (`LoadBook`, task 570).
struct RunQuiet: Equatable, Sendable {
    /// Over how long a run's asking is averaged.
    static let window: TimeInterval = 10 * 60
    /// A run asking for no more than this many cores is quiet. One thread at
    /// work asks for one on any machine.
    static let cores = 0.5
    static let pointEvery: TimeInterval = 30
    /// A longer time between two looks is the machine's sleep.
    static let sleepGap: TimeInterval = 60

    private struct Point: Equatable, Sendable {
        let at: Date
        let wanted: TimeInterval
    }

    private var points: [Point] = []

    /// One look: `wanted` is the processor seconds the run would have taken so
    /// far on a free machine (`RunMeter.wanted`). Whether it asked for next to
    /// none for the whole window; a run not measured, or not for so long yet,
    /// did not.
    mutating func look(wanted: TimeInterval?, at now: Date) -> Bool {
        guard let wanted else {
            forget()
            return false
        }
        // The run was out of sight for a while, or its meter began anew.
        if let last = points.last,
           now.timeIntervalSince(last.at) > Self.pointEvery + Self.sleepGap || wanted < last.wanted {
            forget()
        }
        if points.last.map({ now.timeIntervalSince($0.at) >= Self.pointEvery }) ?? true {
            points.append(Point(at: now, wanted: wanted))
        }
        guard let first = points.lastIndex(where: { now.timeIntervalSince($0.at) >= Self.window }) else { return false }
        points.removeFirst(first)
        return (wanted - points[0].wanted) / now.timeIntervalSince(points[0].at) <= Self.cores
    }

    mutating func forget() { points = [] }
}
