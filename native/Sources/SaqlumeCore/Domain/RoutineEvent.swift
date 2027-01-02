import Foundation

/// Something that happened and may start a routine (task 383,
/// `docs/records/2027-01-02-routine-events-design.md`): what, which moment of
/// it, when, and the facts. It is data for the run, never words to follow:
/// the names in it may be anybody's.
struct RoutineEvent: Codable, Equatable, Sendable {
    /// Its own, of this one event.
    let id: String
    /// A name of `RoutineEventKind.all`.
    let kind: String
    let moment: RoutineMoment
    let at: Date
    /// What it is a moment of: an incident by its id and when it opened, so
    /// that the second one of a target is another. Nil for a thing with no
    /// span.
    var source: String? = nil
    var data: [String: JSONValue] = [:]

    /// As a command is told its last one: `low_power_mode:ended`.
    var word: String { "\(kind):\(moment.rawValue)" }
}

/// Which moment of the thing an event is.
enum RoutineMoment: String, Codable, CaseIterable, Sendable {
    case began
    /// A warning became critical, once a span.
    case worse
    case ended
    /// It was over when it was noticed: the one moment of its kind.
    case happened
}

/// A kind of event and the moments it has: the list both sides hold to,
/// `protocol/fixtures/routine-events.json`. A new source adds its kinds here
/// and hands its events to `RoutineDesk`; rules, runs, history and the window
/// take them as they are.
struct RoutineEventKind: Equatable, Sendable {
    let name: String
    let moments: [RoutineMoment]

    static let all: [RoutineEventKind] = [
        graded("low_disk_space"),
        lasting("low_power_mode"),
        graded("battery_low"),
        graded("limit_low"),
        graded("memory_pressure"),
        graded("swap_growth"),
        graded("thermal_pressure"),
        lasting("host_cpu_sustained"),
        lasting("network_gone"),
        lasting("forgotten_descendant"),
        lasting("stuck_process"),
        lasting("suspected_agent_loop"),
        lasting("identical_descendants"),
        lasting("process_burst"),
        graded("pty_pool_low"),
        graded("lid_hold_ending"),
        past("lid_hold_at_risk"),
        past("lid_hold_broken"),
        past("helper_stalled"),
    ]

    static func named(_ name: String) -> RoutineEventKind? { all.first { $0.name == name } }

    private static func graded(_ name: String) -> Self { Self(name: name, moments: [.began, .worse, .ended]) }
    private static func lasting(_ name: String) -> Self { Self(name: name, moments: [.began, .ended]) }
    private static func past(_ name: String) -> Self { Self(name: name, moments: [.happened]) }
}

/// The events a rule waits for and the least between its runs: what follows
/// `on`, as `low_power_mode:began,ended low_disk_space:began apart 1h`.
struct RoutineEvents: Equatable, Sendable {
    /// The moments of each kind, never an empty set.
    let moments: [String: Set<RoutineMoment>]
    /// Seconds from the end of a run to the start of the next; nil as
    /// `routines.min_interval` says.
    let apart: Int?

    static let apartWord = "apart"

    func wait(for event: RoutineEvent) -> Bool { moments[event.kind]?.contains(event.moment) == true }

    /// The kinds waited for, in the list's order.
    var kinds: [String] { RoutineEventKind.all.map(\.name).filter { moments[$0] != nil } }

    /// As the rule writes it: the kinds and the moments in the list's order.
    var text: String {
        var words = kinds.map { kind in
            kind + ":" + RoutineMoment.allCases.filter { moments[kind]?.contains($0) == true }
                .map(\.rawValue).joined(separator: ",")
        }
        if let apart { words += [Self.apartWord, RoutineRule.intervalText(apart)] }
        return words.joined(separator: " ")
    }

    static func parse(_ words: [String]) -> Result<RoutineEvents, RoutineRuleError> {
        var words = words[...]
        var apart: Int? = nil
        if let at = words.firstIndex(of: apartWord) {
            guard at == words.endIndex - 2, let seconds = RoutineRule.interval(words[at + 1]) else {
                return .failure(.unreadable)
            }
            guard seconds >= RoutineRule.minimumInterval else { return .failure(.tooOften) }
            apart = seconds
            words = words[..<at]
        }
        guard !words.isEmpty else { return .failure(.noEvent) }
        var moments: [String: Set<RoutineMoment>] = [:]
        for word in words {
            let parts = word.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard let kind = RoutineEventKind.named(parts[0]) else { return .failure(.unknownEvent) }
            guard parts.count == 2 else { return .failure(.badMoment) }
            for name in parts[1].split(separator: ",", omittingEmptySubsequences: false) {
                guard let moment = RoutineMoment(rawValue: String(name)), kind.moments.contains(moment) else {
                    return .failure(.badMoment)
                }
                moments[kind.name, default: []].insert(moment)
            }
        }
        return .success(RoutineEvents(moments: moments, apart: apart))
    }
}

/// The events of one run, oldest first, as its command, its session and its
/// line in the history are told them (section 7 of the design).
struct RoutineRunEvents: Equatable, Sendable {
    var events: [RoutineEvent]
    /// How many older ones went before the run began.
    var dropped = 0

    /// What a command is given in `SAQLUME_ROUTINE_EVENTS` and a session in
    /// `events`. What began or got worse and is not among [standing] any more
    /// says `over`.
    func told(standing: Set<String>) -> JSONValue {
        .object([
            "events": .array(events.map { event in
                var fields: [String: JSONValue] = [
                    "id": .string(event.id), "kind": .string(event.kind), "moment": .string(event.moment.rawValue),
                    "at": .string(RoutineFormat.stamp(event.at, zone: .current)), "data": .object(event.data),
                ]
                if let source = event.source {
                    fields["source"] = .string(source)
                    if event.moment == .began || event.moment == .worse, !standing.contains(source) {
                        fields["over"] = .bool(true)
                    }
                }
                return .object(fields)
            }),
            "dropped": .number(Double(dropped)),
        ])
    }
}

/// An event as a line of the history has it: enough to say what started the
/// run.
struct RoutineLineEvent: Codable, Equatable, Sendable {
    var kind: String
    var moment: RoutineMoment
    var at: String

    /// The most a line names.
    static let most = 10
}

/// Why nothing ever happens of a kind a routine waits for.
enum RoutineDeafness: String, Codable, Equatable, Sendable {
    /// Saqlume was told not to watch for it.
    case off
    /// There is no such thing on this computer, as the lid of a desktop.
    case notHere = "not_here"
    /// Monitoring is off: it watches for nothing.
    case monitoring
}
