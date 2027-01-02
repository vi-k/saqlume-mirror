import Foundation

final class RuleEngine {
    struct PreparedEvaluation {
        let baseRevision: UInt64
        let transitions: [RuleTransition]
        let states: [RuleStateKey: RuleState]
        let watermarks: [RuleStateKey: Date]
        let groups: [RuleStateKey: RuleGroupState]
    }

    private let rules: [RuleDefinition]
    private var states: [RuleStateKey: RuleState] = [:]
    /// The incidents targets share, keyed by rule and group rather than by
    /// target (`RuleIncidentFold`).
    private var groups: [RuleStateKey: RuleGroupState] = [:]
    private(set) var watermarks: [RuleStateKey: Date] = [:]
    private var revision: UInt64 = 0

    init(rules: [RuleDefinition] = DefaultRules.all) {
        self.rules = rules
    }

    /// An engine that goes on with what [memory] has open. What belongs to a
    /// rule it does not have is left out.
    convenience init(rules: [RuleDefinition] = DefaultRules.all, remembering memory: RuleMemory) {
        self.init(rules: rules)
        let known = Set(rules.map(\.id))
        for one in memory.targets where known.contains(one.rule) {
            states[RuleStateKey(ruleID: one.rule, targetIdentity: one.target)] = RuleState(
                phase: .active, openedAt: one.openedAt, severity: one.severity, reason: one.reason,
                openedReason: one.openedReason, measurements: one.measurements,
                openedMeasurements: one.openedMeasurements, heldSince: one.heldSince,
                continuityToken: one.continuityToken, isRestored: true)
        }
        for one in memory.groups where known.contains(one.rule) {
            groups[RuleStateKey(ruleID: one.rule, targetIdentity: one.group)] = RuleGroupState(
                targetIdentity: one.target, openedAt: one.openedAt, openedReason: one.openedReason,
                openedMeasurements: one.openedMeasurements, severity: one.severity, heldSince: one.heldSince,
                members: Dictionary(one.members.map { ($0.targetIdentity, $0) }, uniquingKeysWith: { $1 }))
        }
    }

    /// What is open now, for the engine after a restart.
    var memory: RuleMemory {
        func before(_ a: RuleStateKey, _ b: RuleStateKey) -> Bool {
            (a.ruleID, a.targetIdentity) < (b.ruleID, b.targetIdentity)
        }
        return RuleMemory(
            targets: states.sorted { before($0.key, $1.key) }.compactMap { key, state in
                guard state.phase == .active || state.phase == .recovering, let openedAt = state.openedAt
                else { return nil }
                return RuleMemory.Target(
                    rule: key.ruleID, target: key.targetIdentity, openedAt: openedAt,
                    severity: state.severity ?? .warning, reason: state.reason, openedReason: state.openedReason,
                    measurements: state.measurements, openedMeasurements: state.openedMeasurements,
                    heldSince: state.heldSince, continuityToken: state.continuityToken)
            },
            groups: groups.sorted { before($0.key, $1.key) }.map { key, group in
                RuleMemory.Group(
                    rule: key.ruleID, group: key.targetIdentity, target: group.targetIdentity,
                    openedAt: group.openedAt, severity: group.severity, openedReason: group.openedReason,
                    openedMeasurements: group.openedMeasurements, heldSince: group.heldSince,
                    members: group.members.values.sorted { $0.targetIdentity < $1.targetIdentity })
            })
    }

    /// How long an incident from before a restart has to stay clear before it
    /// is over. The first cycles of a new helper do not know every process and
    /// session yet, and one that lives would be taken for gone.
    static let restoredRecovery: TimeInterval = 60

    private func recovery(of rule: RuleDefinition, _ state: RuleState) -> TimeInterval {
        state.isRestored ? max(rule.recoveryDuration, Self.restoredRecovery) : rule.recoveryDuration
    }

    /// The rules this engine actually runs.
    ///
    /// Read rather than rebuilt from `DefaultRules`, so a catalogue cannot describe
    /// a set of rules different from the one being evaluated.
    func descriptions(settings asked: RuleSettings) -> [RuleDescription] {
        let settings = asked.settings
        return rules.filter(\.isEnabled).map { rule in
            let chosen = settings.sensitivity(for: rule.id)
            let grade = asked.grade(of: rule)
            return RuleDescription(
                id: rule.id,
                sensitivities: rule.sensitivities,
                sensitivity: chosen,
                holdSeconds: grade.map(rule.wait) ?? rule.duration,
                // What the owner chose, not what the rule declared: the panel says
                // this number back to him as «repeats no more than once in X», and
                // a rule's own cooldown stopped deciding that when the setting
                // arrived. A rule that announces nothing repeats nothing.
                cooldownSeconds: rule.announces == .nothing ? 0 : settings.telegramUpdateSeconds,
                thresholds: grade.map { rule.thresholds($0, asked) } ?? [],
                ownNumbers: asked.hasNumbers(rule) ? true : nil,
                ownGrade: asked.hasNumbers(rule) && chosen != .off ? chosen : nil
            )
        }
    }

    func evaluate(input: RuleInput, at date: Date) -> [RuleTransition] {
        let evaluation = prepare(
            input: input,
            dateOverride: date,
            monotonicTime: date.timeIntervalSinceReferenceDate
        )
        commit(evaluation)
        return evaluation.transitions
    }

    func prepare(input: RuleInput, monotonicTime: TimeInterval) -> PreparedEvaluation {
        prepare(input: input, dateOverride: nil, monotonicTime: monotonicTime)
    }

    /// A target identifier is unique per agent run and the daemon runs for weeks,
    /// so a watermark kept forever grows the map and, through `targetPhases`, the
    /// work of every five-second evaluation. A stale duplicate observation cannot
    /// arrive an hour late, so nothing is lost by forgetting.
    static let watermarkRetention: TimeInterval = 3_600
    static let watermarkCapacity = 1_024

    private func pruneWatermarks(observedAt now: Date) {
        let cutoff = now.addingTimeInterval(-Self.watermarkRetention)
        watermarks = watermarks.filter { $0.value >= cutoff }
        guard watermarks.count > Self.watermarkCapacity else { return }
        let survivors = watermarks
            .sorted { $0.value > $1.value }
            .prefix(Self.watermarkCapacity)
        watermarks = Dictionary(uniqueKeysWithValues: survivors.map { ($0.key, $0.value) })
    }

    private func prepare(
        input: RuleInput,
        dateOverride: Date?,
        monotonicTime: TimeInterval
    ) -> PreparedEvaluation {
        let working = RuleEngine(rules: rules)
        working.states = states
        working.watermarks = watermarks
        working.groups = groups
        let transitions = working.evaluateInPlace(
            input: input,
            dateOverride: dateOverride,
            monotonicTime: monotonicTime
        )
        return PreparedEvaluation(
            baseRevision: revision,
            transitions: transitions,
            states: working.states,
            watermarks: working.watermarks,
            groups: working.groups
        )
    }

    func commit(_ evaluation: PreparedEvaluation) {
        precondition(
            evaluation.baseRevision == revision,
            "Rule evaluation was committed out of order."
        )
        states = evaluation.states
        watermarks = evaluation.watermarks
        groups = evaluation.groups
        revision += 1
    }

    private func evaluateInPlace(
        input: RuleInput,
        dateOverride: Date?,
        monotonicTime: TimeInterval
    ) -> [RuleTransition] {
        var transitions: [RuleTransition] = []
        pruneWatermarks(observedAt: dateOverride ?? input.host.capturedAt)

        for rule in rules where rule.isEnabled {
            guard let level = (input.sensitivities[rule.id] ?? .medium).active else {
                transitions += folded(
                    silencing(rule: rule, at: dateOverride ?? input.host.capturedAt),
                    for: rule
                )
                continue
            }
            let grade = RuleGrade(level, input.numbers[rule.id] ?? [:])
            var targetPhases: [String: RulePhase] = [:]
            for (key, state) in states where key.ruleID == rule.id {
                targetPhases[key.targetIdentity] = state.phase
            }
            for key in watermarks.keys
            where key.ruleID == rule.id && targetPhases[key.targetIdentity] == nil {
                targetPhases[key.targetIdentity] = .normal
            }
            let observations = rule.evaluator(input, dateOverride, targetPhases, grade)
                .sorted { $0.targetIdentity < $1.targetIdentity }

            var spoken: [(group: String?, transition: RuleTransition)] = []
            for observation in observations {
                let key = RuleStateKey(
                    ruleID: rule.id,
                    targetIdentity: observation.targetIdentity
                )
                // Ordering is independent per rule/target; the first observation
                // accepted at a timestamp wins over duplicates at that timestamp.
                if let watermark = watermarks[key], observation.observedAt <= watermark {
                    continue
                }
                watermarks[key] = observation.observedAt
                // A target that has gone is no longer in the rule's list and says
                // no group of its own; the group it was open in says it for it.
                let group = observation.incidentGroup ?? openGroup(of: key)
                if let transition = apply(
                    observation,
                    to: key,
                    for: rule,
                    wait: rule.wait(at: grade),
                    monotonicTime: monotonicTime
                ) {
                    spoken.append((group, transition))
                }
            }
            transitions += folded(spoken, for: rule)
        }

        return transitions
    }

    private func apply(
        _ observation: RuleObservation,
        to key: RuleStateKey,
        for rule: RuleDefinition,
        wait: TimeInterval,
        monotonicTime: TimeInterval
    ) -> RuleTransition? {
        var state = states[key] ?? RuleState()
        let observedAt = observation.observedAt

        switch state.phase {
        case .normal:
            guard case let .triggered(severity) = observation.disposition else {
                return nil
            }
            // The wait belongs to the observation when the observation states one:
            // a rule whose wait depends on what it just saw cannot express that in
            // a definition written once at startup.
            let hold = observation.hold ?? wait
            if hold == 0 {
                state = activeState(
                    openedAt: observedAt,
                    severity: severity,
                    observation: observation,
                    heldSince: Self.troubleBegan(with: observation)
                )
                states[key] = state
                return transition(.opened, key: key, state: state, rule: rule, at: observedAt)
            }
            state.phase = .pending
            state.phaseStartedAt = monotonicTime
            // The streak starts here whether or not it ever opens an incident: this
            // reading is the first bad one, and it is the one the owner is told
            // about if the wait is served out.
            state.heldSince = Self.troubleBegan(with: observation)
            state.severity = severity
            state.reason = observation.reason
            state.measurements = observation.measurements
            state.continuityToken = observation.continuityToken
            states[key] = state
            return nil

        case .pending:
            guard case let .triggered(severity) = observation.disposition else {
                states.removeValue(forKey: key)
                return nil
            }
            guard state.continuityToken == observation.continuityToken,
                  let pendingSince = state.phaseStartedAt else {
                state.phaseStartedAt = monotonicTime
                // A different target behind the same key is a different trouble,
                // and it began now rather than when the last one did.
                state.heldSince = Self.troubleBegan(with: observation)
                state.severity = severity
                state.reason = observation.reason
                state.measurements = observation.measurements
                state.continuityToken = observation.continuityToken
                states[key] = state
                return nil
            }
            state.severity = higher(state.severity ?? severity, severity)
            state.reason = observation.reason
            state.measurements = observation.measurements
            // Read from this observation rather than from the one that started the
            // waiting: a session that goes quiet over a process already burning
            // should shorten the wait, not serve out the one it began with.
            let hold = observation.hold ?? wait
            guard monotonicTime - pendingSince >= hold else {
                states[key] = state
                return nil
            }
            state = activeState(
                openedAt: observedAt,
                severity: state.severity ?? severity,
                observation: observation,
                // What the waiting began with, not the opening less the wait: the
                // two differ by however late the cycle that opened it ran.
                heldSince: state.heldSince ?? observedAt.addingTimeInterval(-hold)
            )
            states[key] = state
            return transition(.opened, key: key, state: state, rule: rule, at: observedAt)

        case .active:
            return applyToActive(
                observation,
                key: key,
                state: &state,
                rule: rule,
                at: observedAt,
                monotonicTime: monotonicTime
            )

        case .recovering:
            switch observation.disposition {
            case .unavailable:
                return nil
            case .clear:
                if state.isRestored, observation.isPartial { return nil }
                guard let recoveringSince = state.phaseStartedAt else {
                    state.phaseStartedAt = monotonicTime
                    states[key] = state
                    return nil
                }
                state.reason = observation.reason
                state.measurements = observation.measurements
                guard monotonicTime - recoveringSince >= recovery(of: rule, state) else {
                    states[key] = state
                    return nil
                }
                let recovered = transition(
                    .recovered,
                    key: key,
                    state: state,
                    rule: rule,
                    at: observedAt
                )
                states.removeValue(forKey: key)
                return recovered
            case .retained, .triggered:
                state.phase = .active
                state.phaseStartedAt = nil
                states[key] = state
                return applyToActive(
                    observation,
                    key: key,
                    state: &state,
                    rule: rule,
                    at: observedAt,
                    monotonicTime: monotonicTime
                )
            }
        }
    }

    private func applyToActive(
        _ observation: RuleObservation,
        key: RuleStateKey,
        state: inout RuleState,
        rule: RuleDefinition,
        at date: Date,
        monotonicTime: TimeInterval
    ) -> RuleTransition? {
        switch observation.disposition {
        case let .triggered(severity):
            state.isRestored = false
            let previousSeverity = state.severity ?? severity
            state.severity = higher(previousSeverity, severity)
            state.reason = observation.reason
            state.measurements = observation.measurements
            state.continuityToken = observation.continuityToken
            states[key] = state
            let kind: RuleTransitionKind = severity.rank > previousSeverity.rank
                ? .escalated
                : .updated
            return transition(kind, key: key, state: state, rule: rule, at: date)

        case .retained:
            state.isRestored = false
            state.reason = observation.reason
            state.measurements = observation.measurements
            states[key] = state
            return transition(.updated, key: key, state: state, rule: rule, at: date)

        case .clear:
            if state.isRestored, observation.isPartial { return nil }
            state.reason = observation.reason
            state.measurements = observation.measurements
            if recovery(of: rule, state) == 0 {
                let recovered = transition(
                    .recovered,
                    key: key,
                    state: state,
                    rule: rule,
                    at: date
                )
                states.removeValue(forKey: key)
                return recovered
            }
            state.phase = .recovering
            state.phaseStartedAt = monotonicTime
            states[key] = state
            return nil

        case .unavailable:
            return nil
        }
    }

    /// What a rule owes the owner on its way out.
    ///
    /// An incident is closed by the rule that opened it noticing the condition has
    /// passed. A rule that has been turned off will never notice anything again, so
    /// an incident it left open would stay open for as long as the helper runs, and
    /// nothing on the panel would explain why.
    private func silencing(
        rule: RuleDefinition,
        at date: Date
    ) -> [(group: String?, transition: RuleTransition)] {
        var closed: [(group: String?, transition: RuleTransition)] = []
        for key in states.keys where key.ruleID == rule.id {
            let group = openGroup(of: key)
            guard var state = states.removeValue(forKey: key) else { continue }
            // A rule still counting towards its hold has opened nothing, so there is
            // nothing to announce; it simply stops counting.
            guard state.phase == .active || state.phase == .recovering else { continue }
            state.reason = .alertTurnedOff
            closed.append((
                group,
                transition(.recovered, key: key, state: state, rule: rule, at: date)
            ))
        }
        return closed.sorted { $0.transition.targetIdentity < $1.transition.targetIdentity }
    }

    /// The group a target's open incident belongs to, if its rule folds them.
    private func openGroup(of key: RuleStateKey) -> String? {
        groups.first { group in
            group.key.ruleID == key.ruleID && group.value.members[key.targetIdentity] != nil
        }?.key.targetIdentity
    }

    /// What one cycle of a rule tells the owner, once the targets that share an
    /// incident have been said together.
    ///
    /// The targets' own transitions stay exactly what they were — each opened
    /// after its own wait, by its own mark — and are then read as membership: a
    /// target that opens joins its group, one that recovers leaves it. The group
    /// opens with its first member, closes with its last, and says every change
    /// in between as an update, so a second process joining is not a second
    /// alarm and the first one leaving is not an all-clear.
    private func folded(
        _ spoken: [(group: String?, transition: RuleTransition)],
        for rule: RuleDefinition
    ) -> [RuleTransition] {
        guard let fold = rule.foldsIncidents else { return spoken.map(\.transition) }
        var alone: [RuleTransition] = []
        var byGroup: [String: [RuleTransition]] = [:]
        for (group, transition) in spoken {
            if let group {
                byGroup[group, default: []].append(transition)
            } else {
                alone.append(transition)
            }
        }
        var said = alone
        for (group, members) in byGroup.sorted(by: { $0.key < $1.key }) {
            let key = RuleStateKey(ruleID: rule.id, targetIdentity: group)
            if let transition = gathering(members, into: key, by: fold, for: rule) {
                said.append(transition)
            }
        }
        return said
    }

    private func gathering(
        _ transitions: [RuleTransition],
        into key: RuleStateKey,
        by fold: RuleIncidentFold,
        for rule: RuleDefinition
    ) -> RuleTransition? {
        let before = groups[key]
        var members = before?.members ?? [:]
        var leaving: [RuleTransition] = []
        for transition in transitions {
            if transition.kind == .recovered {
                members.removeValue(forKey: transition.targetIdentity)
                leaving.append(transition)
            } else {
                members[transition.targetIdentity] = transition
            }
        }
        guard let date = transitions.map(\.occurredAt).max() else { return nil }

        guard !members.isEmpty else {
            groups.removeValue(forKey: key)
            // A target recovering was open, so its group was too; the guard is for
            // the one that cannot happen rather than a crash when it does.
            guard let before else { return nil }
            return groupTransition(
                .recovered,
                group: before,
                speaking: leaving,
                by: fold,
                for: rule,
                at: date
            )
        }

        let present = members.values.sorted { $0.targetIdentity < $1.targetIdentity }
        let severity = present.map(\.severity).reduce(before?.severity ?? present[0].severity) {
            higher($0, $1)
        }
        let heldSince = ([before?.heldSince] + present.map(\.heldSince)).compactMap { $0 }.min()
        let kind: RuleTransitionKind
        var group: RuleGroupState
        if var before {
            kind = severity.rank > before.severity.rank ? .escalated : .updated
            before.severity = severity
            before.heldSince = heldSince
            group = before
        } else {
            // Whoever opened first names it; two opening in one cycle are told
            // apart the way everything else here is, by target.
            let opener = present.first { $0.kind == .opened } ?? present[0]
            let said = groupFacts(present, heldSince: heldSince, by: fold, at: date)
            kind = .opened
            group = RuleGroupState(
                targetIdentity: opener.targetIdentity,
                openedAt: opener.openedAt,
                openedReason: said.reason,
                openedMeasurements: said.measurements,
                severity: severity,
                heldSince: heldSince,
                members: [:]
            )
        }
        group.members = members
        groups[key] = group
        return groupTransition(kind, group: group, speaking: present, by: fold, for: rule, at: date)
    }

    /// What the group says: the reason of whoever has held longest, moved on to
    /// how long the group has, and the facts of one target or of all of them.
    private func groupFacts(
        _ speakers: [RuleTransition],
        heldSince: Date?,
        by fold: RuleIncidentFold,
        at date: Date
    ) -> (reason: RuleReason?, measurements: [RuleMeasurement]) {
        let longest = speakers.min { lhs, rhs in
            switch (lhs.heldSince, rhs.heldSince) {
            case let (left?, right?) where left != right: left < right
            case (_?, nil): true
            case (nil, _?): false
            default: lhs.targetIdentity < rhs.targetIdentity
            }
        }
        let reason = heldSince.map { since in
            longest?.reason?.held(
                forMinutes: SpokenSpan.minutes(seconds: date.timeIntervalSince(since))
            )
        } ?? longest?.reason
        let measurements = speakers.count == 1
            ? speakers[0].measurements
            : fold.measurements(speakers)
        return (reason, measurements)
    }

    private func groupTransition(
        _ kind: RuleTransitionKind,
        group: RuleGroupState,
        speaking speakers: [RuleTransition],
        by fold: RuleIncidentFold,
        for rule: RuleDefinition,
        at date: Date
    ) -> RuleTransition {
        let said = groupFacts(speakers, heldSince: group.heldSince, by: fold, at: date)
        let key = RuleStateKey(ruleID: rule.id, targetIdentity: group.targetIdentity)
        return RuleTransition(
            kind: kind,
            incidentID: key.incidentID,
            ruleID: rule.id,
            targetIdentity: group.targetIdentity,
            severity: group.severity,
            message: said.reason.map {
                RulePhrasebook.sentence($0, measurements: said.measurements, language: .en)
            } ?? "",
            occurredAt: date,
            openedAt: group.openedAt,
            heldSince: group.heldSince,
            cooldown: rule.cooldown,
            measurements: said.measurements,
            openedMeasurements: group.openedMeasurements,
            reason: said.reason,
            openedReason: group.openedReason,
            isAnnounced: rule.announces.carries(kind)
        )
    }

    /// When the trouble an observation reports began: what the rule says, and
    /// otherwise the reading itself.
    ///
    /// A rule that reads a window knows its number reaches back before this cycle;
    /// nothing else does, and for everything else the first bad reading is the
    /// beginning. A rule that dated its trouble in the future is not believed.
    private static func troubleBegan(with observation: RuleObservation) -> Date {
        guard let since = observation.troubleSince, since < observation.observedAt else {
            return observation.observedAt
        }
        return since
    }

    private func activeState(
        openedAt: Date,
        severity: RuleSeverity,
        observation: RuleObservation,
        heldSince: Date
    ) -> RuleState {
        RuleState(
            phase: .active,
            phaseStartedAt: nil,
            openedAt: openedAt,
            severity: severity,
            reason: observation.reason,
            // This observation is the opening one, so the two are the same until a
            // later one moves the first of them.
            openedReason: observation.reason,
            measurements: observation.measurements,
            openedMeasurements: observation.measurements,
            heldSince: heldSince,
            continuityToken: observation.continuityToken
        )
    }

    private func transition(
        _ kind: RuleTransitionKind,
        key: RuleStateKey,
        state: RuleState,
        rule: RuleDefinition,
        at date: Date
    ) -> RuleTransition {
        // How long it has actually held, not the window it once crossed. The rule
        // stated the window because that is all one cycle can see; this is the
        // first place that knows better.
        let reason = (state.heldSince.map { since in
            state.reason?.held(
                forMinutes: SpokenSpan.minutes(seconds: date.timeIntervalSince(since))
            )
        } ?? state.reason)?
            // The all-clear for a process that has gone knows no name of its own:
            // the rule reads a list the process has already left. What opened the
            // incident is still here, and it named it — and, for the reasons that
            // have a version with a cause in them, said what the cause was.
            .naming(state.openedReason?.program)
            .after(state.openedReason)
        return RuleTransition(
            kind: kind,
            incidentID: key.incidentID,
            ruleID: key.ruleID,
            targetIdentity: key.targetIdentity,
            severity: state.severity ?? .warning,
            // English, deliberately, and built here rather than carried: this is
            // the canonical record — what the database stores, what the panel
            // shows, and what the transition is named by. A notification is
            // phrased for its reader when it is delivered, in whatever language
            // the reader has chosen by then.
            message: reason.map {
                RulePhrasebook.sentence($0, measurements: state.measurements, language: .en)
            } ?? "",
            occurredAt: date,
            openedAt: state.openedAt ?? date,
            heldSince: state.heldSince,
            cooldown: rule.cooldown,
            measurements: state.measurements,
            openedMeasurements: state.openedMeasurements,
            reason: reason,
            openedReason: state.openedReason,
            isAnnounced: rule.announces.carries(kind)
        )
    }

    private func higher(_ lhs: RuleSeverity, _ rhs: RuleSeverity) -> RuleSeverity {
        lhs.rank >= rhs.rank ? lhs : rhs
    }
}
