import Foundation

/// The incidents as events for routines (task 383).
///
/// An engine of its own beside the one the panel, the base and the messages
/// are fed by. That one forgets what is open when the helper restarts, and
/// loses a cycle's transitions when the base cannot be written — on a full
/// disk, the very thing a routine may wait for. This one goes on with what it
/// had open (`RuleMemory`), and nothing of it is shown.
final class RoutineIncidents {
    private let engine: RuleEngine
    private var lastTime: TimeInterval = 0
    /// Who is open and in which group, as [memory] had it last.
    private var members: Set<[String]> = []
    /// The sources closed for nobody watches them any more: whether they are
    /// over nobody knows.
    private var unwatched: Set<String> = []

    init(rules: [RuleDefinition] = DefaultRules.all, remembering memory: RuleMemory = RuleMemory()) {
        engine = RuleEngine(rules: rules, remembering: memory)
        members = Self.members(of: self.memory)
    }

    /// What [input] began, made worse and ended; [changed] is whether
    /// [memory] is to be written, as it is not for a reading alone.
    func take(_ input: RuleInput) -> (events: [RoutineEvent], changed: Bool) {
        lastTime = max(lastTime, input.monotonicTime ?? lastTime)
        let evaluation = engine.prepare(input: input, monotonicTime: lastTime)
        engine.commit(evaluation)
        for transition in evaluation.transitions
        where transition.kind == .recovered && Self.isSilenced(transition.ruleID, under: input) {
            unwatched.insert(Self.source(of: transition))
        }
        // One that joined or left a group is an update of it, and a restart
        // that does not know of it ends the group or begins it again.
        let before = members
        members = Self.members(of: memory)
        return (
            evaluation.transitions.compactMap { Self.event(of: $0, under: input) },
            members != before || evaluation.transitions.contains { $0.kind != .updated })
    }

    private static func members(of memory: RuleMemory) -> Set<[String]> {
        Set(memory.targets.map { [$0.rule, $0.target] })
            .union(memory.groups.flatMap { group in
                group.members.map { [group.rule, group.target, $0.targetIdentity] }
            })
    }

    /// What to remember over a restart. What only happens is not in it: it
    /// was over before it was noticed, and remembered as open it would hide
    /// the next one.
    var memory: RuleMemory {
        func lasts(_ rule: String) -> Bool { RoutineEventKind.named(rule)?.moments != [.happened] }
        let memory = engine.memory
        return RuleMemory(
            targets: memory.targets.filter { lasts($0.rule) }, groups: memory.groups.filter { lasts($0.rule) })
    }

    /// The sources of events that stand now (`RoutineEvent.source`).
    var standing: Set<String> {
        let memory = engine.memory
        let inGroups = Set(memory.groups.flatMap { group in
            group.members.map { RuleStateKey(ruleID: group.rule, targetIdentity: $0.targetIdentity) }
        })
        let alone = memory.targets.filter {
            !inGroups.contains(RuleStateKey(ruleID: $0.rule, targetIdentity: $0.target))
        }
        return Set(
            alone.map { Self.source(RuleStateKey(ruleID: $0.rule, targetIdentity: $0.target), $0.openedAt) }
                + memory.groups.map {
                    Self.source(RuleStateKey(ruleID: $0.rule, targetIdentity: $0.target), $0.openedAt)
                })
    }

    /// The sources not known to be over: those that stand, and those nobody
    /// has watched since.
    var notOver: Set<String> { standing.union(unwatched) }

    private static func source(of transition: RuleTransition) -> String {
        source(
            RuleStateKey(ruleID: transition.ruleID, targetIdentity: transition.targetIdentity), transition.openedAt)
    }

    private static func source(_ key: RuleStateKey, _ openedAt: Date) -> String {
        "\(key.incidentID)@\(Int(openedAt.timeIntervalSince1970.rounded(.down)))"
    }

    static func event(of transition: RuleTransition, under input: RuleInput) -> RoutineEvent? {
        guard let kind = RoutineEventKind.named(transition.ruleID) else { return nil }
        let moment: RoutineMoment
        switch transition.kind {
        case .updated: return nil
        case .opened: moment = kind.moments == [.happened] ? .happened : .began
        case .escalated: moment = .worse
        case .recovered:
            // Nobody watches it any more, and so nobody knows that it is over.
            guard !isSilenced(transition.ruleID, under: input) else { return nil }
            moment = .ended
        }
        guard kind.moments.contains(moment) else { return nil }
        let incident = Incident(from: transition)
        var data: [String: JSONValue] = [
            "severity": .string(incident.severity), "text": .string(incident.message),
            "measurements": JSONValue(of: incident.measurements),
        ]
        if let since = incident.heldSince { data["since"] = .string(RoutineFormat.stamp(since, zone: .current)) }
        if let reason = incident.reason { data["reason"] = JSONValue(of: reason) }
        if moment == .ended {
            data["seconds"] = .number(
                transition.occurredAt.timeIntervalSince(incident.heldSince ?? incident.openedAt).rounded())
        }
        // What is over may know no name: the process or the session is gone,
        // and only the opening said whose it was.
        if moment != .began, moment != .happened, let opened = incident.openedReason {
            data["opened"] = JSONValue(of: opened)
        }
        return RoutineEvent(
            id: UUID().uuidString.lowercased(), kind: kind.name, moment: moment, at: transition.occurredAt,
            source: source(of: transition), data: data)
    }

    /// Whether the rule is off as [input] has it: by its sensitivity, or with
    /// every number of it at zero.
    private static func isSilenced(_ rule: String, under input: RuleInput) -> Bool {
        guard let level = (input.sensitivities[rule] ?? .medium).active else { return true }
        guard rule == DefaultRules.lowDiskSpace.id else { return false }
        let grade = RuleGrade(level, input.numbers[rule] ?? [:])
        return DefaultRules.lowDiskSpace.numbers.allSatisfy { grade[$0] == 0 }
    }
}

extension JSONValue {
    /// [value] as its own coding writes it; null for one that does not write.
    init(of value: some Encodable) {
        self = (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))) ?? .null
    }
}
