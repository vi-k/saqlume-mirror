import Foundation

enum DefaultRules {
    /// Every band below reads the same way: `medium` is the tuning this project
    /// measured on a working machine and shipped. `low` and `high` were stated
    /// rather than measured when the settings were introduced, and were then
    /// checked against a day of that machine's own record — fifteen thousand host
    /// samples and a hundred and twenty thousand agent samples. What that check
    /// could reach is noted at the band it concerns; two rules it could not reach
    /// at all, because the quantity they measure is derived per cycle and never
    /// stored. Retuning any of them is a matter of changing the set, not the rule.
    private struct HostCPUBand {
        let trigger: MachineCPUShare
        let retain: MachineCPUShare
    }

    /// Held against the same day: half the samples sit under 9.3% of the machine,
    /// the 99th percentile is 65.6% and the busiest single reading 96.9%. Medium
    /// opens between the 99th and the 99.9th, which with a five-minute hold is
    /// sustained load rather than work.
    private static func hostCPUBand(_ sensitivity: RuleSensitivity.Active) -> HostCPUBand {
        switch sensitivity {
        case .low:
            HostCPUBand(
                trigger: MachineCPUShare(percent: 95),
                retain: MachineCPUShare(percent: 85)
            )
        case .medium:
            HostCPUBand(
                trigger: MachineCPUShare(percent: 85),
                retain: MachineCPUShare(percent: 75)
            )
        case .high:
            HostCPUBand(
                trigger: MachineCPUShare(percent: 70),
                retain: MachineCPUShare(percent: 60)
            )
        }
    }

    static let sustainedHostCPU = RuleDefinition(
        id: "host_cpu_sustained",
        duration: 300,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = hostCPUBand(sensitivity)
            return [
                RuleThreshold(role: .opens, unit: .percentOfMachine, number: band.trigger.percent),
                RuleThreshold(role: .staysOpen, unit: .percentOfMachine, number: band.retain.percent),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = hostCPUBand(sensitivity)
        let value = input.host.cpuPercent
        let measured = RuleMeasurement(
            subject: .machineCPU,
            unit: .percentOfMachine,
            number: value.percent
        )
        let observedAt = hostObservationDate(input, override: dateOverride)
        let disposition: RuleDisposition
        if value > band.trigger {
            disposition = .triggered(.warning)
        } else if isActive(hostTarget, in: targetPhases), value > band.retain {
            disposition = .retained
        } else {
            disposition = .clear
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: disposition,
            reason: .hostCPUBusy,
            continuityToken: nil,
            measurements: [measured]
        )]
    }

    /// The only two rules whose condition is a state the kernel names rather than a
    /// number crossing a threshold. Every other rule holds an open incident through a
    /// band — it opens above one bound and stays open until the value falls under a
    /// lower one — and a value wandering around the threshold therefore costs nothing.
    /// These two have no band to give them, and no `duration` either, so a machine
    /// oscillating between `normal` and `warning` opened and closed an incident every
    /// five seconds, and both halves of every pair went to Telegram unthrottled. A
    /// minute of quiet before recovery is declared folds that flapping into the one
    /// incident it is.
    /// The two settings a discrete rule can tell apart: report every state the
    /// kernel calls abnormal, or only the one it calls critical. Nothing is more
    /// eager than the former, so these rules offer no `high` for the panel to show
    /// — and `high` shares the case with `medium` here rather than becoming a
    /// branch nothing can reach.
    private static func reportsTheLesserState(_ sensitivity: RuleSensitivity.Active) -> Bool {
        switch sensitivity {
        case .low: false
        case .medium, .high: true
        }
    }

    static let memoryPressure = RuleDefinition(
        id: "memory_pressure",
        duration: 0,
        recoveryDuration: 60,
        cooldown: 900,
        sensitivities: [.off, .low, .medium],
        thresholds: { sensitivity, _ in
            discreteThresholds(sensitivity, lesser: "warning", critical: "critical")
        }
    ) { input, dateOverride, _, sensitivity in
        let disposition: RuleDisposition = switch input.host.memoryPressure {
        case .unknown: .unavailable
        case .normal: .clear
        case .warning: reportsTheLesserState(sensitivity) ? .triggered(.warning) : .clear
        case .critical: .triggered(.critical)
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: hostObservationDate(input, override: dateOverride),
            disposition: disposition,
            reason: .memoryPressure,
            continuityToken: nil,
            measurements: [
                RuleMeasurement(
                    subject: .memoryPressure,
                    state: input.host.memoryPressure.rawValue
                ),
                RuleMeasurement(
                    subject: .memoryUsed,
                    unit: .bytes,
                    number: Double(input.host.memoryUsedBytes)
                ),
                RuleMeasurement(
                    subject: .memoryTotal,
                    unit: .bytes,
                    number: Double(input.host.memoryTotalBytes)
                ),
                // The strongest of the three on this platform: compression is the
                // work the machine does to keep things in memory it does not have.
                RuleMeasurement(
                    subject: .memoryCompressed,
                    unit: .bytes,
                    number: Double(input.host.memoryCompressedBytes)
                ),
            ]
        )]
    }

    private struct ByteBand {
        let trigger: UInt64
        let retain: UInt64
    }

    /// Measured against a day of this project's own machine: swap grew at all in
    /// fifteen samples out of fifteen thousand, and the largest growth seen was
    /// 1.7 GiB. Two gibibytes — the first number written here for `low` — was
    /// above that maximum, which would have made the least sensitive setting
    /// indistinguishable from off. A setting that cannot fire is not a setting.
    private static func swapGrowthBand(_ sensitivity: RuleSensitivity.Active) -> ByteBand {
        switch sensitivity {
        case .low: ByteBand(trigger: 3 * gibibyte / 2, retain: 3 * gibibyte / 4)
        case .medium: ByteBand(trigger: gibibyte, retain: gibibyte / 2)
        case .high: ByteBand(trigger: gibibyte / 2, retain: gibibyte / 4)
        }
    }

    static let swapGrowth = RuleDefinition(
        id: "swap_growth",
        duration: 0,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = swapGrowthBand(sensitivity)
            return [
                RuleThreshold(role: .opens, unit: .bytes, number: Double(band.trigger)),
                RuleThreshold(role: .staysOpen, unit: .bytes, number: Double(band.retain)),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = swapGrowthBand(sensitivity)
        let observedAt = hostObservationDate(input, override: dateOverride)
        guard let growth = input.swapGrowthBytesInLastFiveMinutes else {
            return [unavailableHostObservation(
                .swapGrowthUnavailable,
                observedAt: observedAt
            )]
        }
        let measured = RuleMeasurement(
            subject: .swapGrowth,
            unit: .bytes,
            number: Double(growth)
        )
        let disposition: RuleDisposition
        // Two ways out, and they are different news. The opening sentence asserts
        // that swap grew; sent as the all-clear it reads as the alarm it was, which
        // is the defect this rule shared with the stuck-process one.
        var reason = RuleReason.swapGrew
        switch input.host.memoryPressure {
        case .unknown:
            disposition = .unavailable
        case .normal:
            disposition = .clear
            reason = .swapPressureEased
        case .warning, .critical:
            if growth > band.trigger {
                disposition = .triggered(
                    input.host.memoryPressure == .critical ? .critical : .warning
                )
            } else if isActive(hostTarget, in: targetPhases), growth > band.retain {
                disposition = .retained
            } else {
                disposition = .clear
                reason = .swapGrowthSlowed
            }
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: disposition,
            reason: reason,
            continuityToken: nil,
            measurements: [measured],
            // The bytes are a sum over five minutes, and the rule may only speak
            // when memory pressure says so — which can be minutes after the last
            // of them arrived. Dated by this, an incident says how long the trouble
            // ran; dated by its opening, it said two minutes of a five-minute one.
            troubleSince: input.swapGrowthSince
        )]
    }

    /// Discrete like memory pressure, and damped for the same reason.
    static let thermalPressure = RuleDefinition(
        id: "thermal_pressure",
        duration: 0,
        recoveryDuration: 60,
        cooldown: 900,
        sensitivities: [.off, .low, .medium],
        thresholds: { sensitivity, _ in
            discreteThresholds(sensitivity, lesser: "serious", critical: "critical")
        }
    ) { input, dateOverride, _, sensitivity in
        let disposition: RuleDisposition = switch input.host.thermalState {
        case .unknown, .nominal, .fair: .clear
        case .serious: reportsTheLesserState(sensitivity) ? .triggered(.warning) : .clear
        case .critical: .triggered(.critical)
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: hostObservationDate(input, override: dateOverride),
            disposition: disposition,
            reason: .thermalState,
            continuityToken: nil,
            measurements: [RuleMeasurement(
                subject: .thermalState,
                state: input.host.thermalState.rawValue
            )]
        )]
    }

    /// Sustained rather than instantaneous, and the thresholds are measured
    /// rather than round.
    ///
    /// A machine with a coding agent on it spawns constantly: a two-minute window
    /// on an ordinary working session held sixteen or seventeen young processes,
    /// peaking at thirty, and every one of them was a shell the agent had run.
    /// Against a trigger of twenty and a retention floor of ten, the incident
    /// opened at once and could never close, so the owner was told the same thing
    /// every fifteen minutes for as long as he worked.
    ///
    /// A burst is what ordinary work looks like; what is worth a word is spawning
    /// that does not stop. Hence the hold, which the two other runaway rules —
    /// `host_cpu_sustained` and `suspected_agent_loop` — already use.
    private struct CountBand {
        let trigger: Int
        let retain: Int
    }

    private static func processBurstBand(_ sensitivity: RuleSensitivity.Active) -> CountBand {
        switch sensitivity {
        case .low: CountBand(trigger: 120, retain: 80)
        case .medium: CountBand(trigger: 60, retain: 40)
        case .high: CountBand(trigger: 30, retain: 20)
        }
    }

    static let processBurst = RuleDefinition(
        id: "process_burst",
        duration: 300,
        cooldown: 900,
        thresholds: { sensitivity, _ in countThresholds(processBurstBand(sensitivity)) }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = processBurstBand(sensitivity)
        let observedAt = hostObservationDate(input, override: dateOverride)
        guard let count = input.newProcessCountInLastTwoMinutes else {
            return [unavailableHostObservation(
                .newProcessCountUnavailable,
                observedAt: observedAt
            )]
        }
        let disposition: RuleDisposition
        // Twice the busiest reading taken on a working machine, so a build storm
        // is not an incident.
        if count > band.trigger {
            disposition = .triggered(.warning)
        } else if isActive(hostTarget, in: targetPhases), count > band.retain {
            // Above the ordinary peak rather than below it: a floor inside the
            // normal range is a floor an incident never falls through.
            disposition = .retained
        } else {
            disposition = .clear
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: disposition,
            reason: .processBurst,
            continuityToken: nil,
            measurements: [RuleMeasurement(
                subject: .newProcesses,
                unit: .count,
                number: Double(count)
            )],
            // A burst began with the oldest process it counts, which is up to two
            // minutes before any cycle could see the count cross.
            troubleSince: input.newProcessesSince
        )]
    }

    private static func identicalDescendantBand(
        _ sensitivity: RuleSensitivity.Active
    ) -> CountBand {
        switch sensitivity {
        case .low: CountBand(trigger: 40, retain: 20)
        case .medium: CountBand(trigger: 20, retain: 10)
        case .high: CountBand(trigger: 10, retain: 5)
        }
    }

    /// Sustained rather than instantaneous, for the reason the other runaway rules
    /// are.
    ///
    /// Opening on sight made this rule report parallelism rather than repetition:
    /// every one of the five incidents it produced lived five or six seconds and
    /// recovered on its own, and each landed while a build was fanning out dozens
    /// of copies of the same compiler. What is worth a word is repetition that
    /// does not stop, and the hold is what separates the two — a loop spawning the
    /// same helper holds this for minutes, a build for seconds.
    static let identicalDescendants = RuleDefinition(
        id: "identical_descendants",
        duration: 300,
        cooldown: 900,
        thresholds: { sensitivity, _ in countThresholds(identicalDescendantBand(sensitivity)) }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = identicalDescendantBand(sensitivity)
        guard let observed = input.agents else { return [] }
        let targets = uniqueAgents(observed)
        var observations = targets.map { agent -> RuleObservation in
            let count = agent.identicalDescendantCount
            let disposition: RuleDisposition
            if count > band.trigger {
                disposition = .triggered(.warning)
            } else if isActive(agent.targetIdentity, in: targetPhases), count > band.retain {
                disposition = .retained
            } else {
                disposition = .clear
            }
            return RuleObservation(
                targetIdentity: agent.targetIdentity,
                observedAt: agentObservationDate(
                    agent,
                    input: input,
                    override: dateOverride
                ),
                disposition: disposition,
                reason: .identicalDescendants(session: agent.sessionName),
                continuityToken: nil,
                measurements: [RuleMeasurement(
                    subject: .identicalDescendants,
                    unit: .count,
                    number: Double(count)
                )]
            )
        }
        appendMissingTargetRecoveries(
            to: &observations,
            targetPhases: targetPhases,
            presentTargets: Set(targets.map(\.targetIdentity)),
            observedAt: hostObservationDate(input, override: dateOverride),
            reason: .agentTreeGone
        )
        return observations
    }

    private struct LoopBand {
        let trigger: CoreEquivalents
        let retain: CoreEquivalents
        let silence: TimeInterval
    }

    /// Held against the same day: an agent tree sits at a hundredth of a core
    /// half the time, reaches one core at the 99th percentile and 2.24 at the
    /// 99.9th. Medium's one core is therefore the line ordinary work crosses once
    /// in a hundred readings — and it is the hook silence, not the core, that
    /// decides. Those were whole trees; since 2026-09-25 the rule weighs a tree
    /// less the descendants judged on their own, which can only read lower.
    private static func suspectedLoopBand(_ sensitivity: RuleSensitivity.Active) -> LoopBand {
        switch sensitivity {
        case .low:
            LoopBand(
                trigger: CoreEquivalents(cores: 2),
                retain: CoreEquivalents(cores: 1.5),
                silence: 1_200
            )
        case .medium:
            LoopBand(
                trigger: CoreEquivalents(cores: 1),
                retain: CoreEquivalents(cores: 0.7),
                silence: 600
            )
        case .high:
            LoopBand(
                trigger: CoreEquivalents(cores: 0.7),
                retain: CoreEquivalents(cores: 0.5),
                silence: 300
            )
        }
    }

    static let suspectedLoop = RuleDefinition(
        id: "suspected_agent_loop",
        duration: 300,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = suspectedLoopBand(sensitivity)
            return [
                RuleThreshold(role: .opens, unit: .cores, number: band.trigger.cores),
                RuleThreshold(role: .staysOpen, unit: .cores, number: band.retain.cores),
                RuleThreshold(role: .silence, unit: .seconds, number: band.silence),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = suspectedLoopBand(sensitivity)
        guard let observed = input.agents else { return [] }
        let targets = uniqueAgents(observed)
        var observations = targets.map { agent -> RuleObservation in
            let observedAt = agentObservationDate(
                agent,
                input: input,
                override: dateOverride
            )
            guard let evidence = agent.hookProgress,
                  let lastProgressAt = evidence.lastProgressAt,
                  evidence.observedAt <= observedAt,
                  observedAt.timeIntervalSince(evidence.observedAt) <= hookEvidenceFreshness,
                  lastProgressAt <= observedAt else {
                return RuleObservation(
                    targetIdentity: agent.targetIdentity,
                    observedAt: observedAt,
                    disposition: .unavailable,
                    reason: .hookEvidenceUnavailable,
                    continuityToken: nil
                )
            }

            let progressAge = observedAt.timeIntervalSince(lastProgressAt)
            let cores = RuleMeasurement(
                subject: .agentCPU,
                unit: .cores,
                number: agent.cpuCores.cores
            )
            let silence = RuleMeasurement(
                subject: .hookSilence,
                unit: .seconds,
                number: progressAge
            )
            let disposition: RuleDisposition
            // A loop is one core spinning. Expressed as a share of the machine this
            // was seventy percent, which on a fourteen-core machine is ten busy cores:
            // a single looping process could never reach it, and what did reach it was
            // a long parallel build. The gap in hook progress does the discriminating;
            // this only has to separate burning from waiting.
            if agent.cpuCores > band.trigger, progressAge >= band.silence {
                disposition = .triggered(.warning)
            } else if isActive(agent.targetIdentity, in: targetPhases),
                      agent.cpuCores > band.retain,
                      progressAge >= band.silence {
                disposition = .retained
            } else {
                disposition = .clear
            }
            return RuleObservation(
                targetIdentity: agent.targetIdentity,
                observedAt: observedAt,
                disposition: disposition,
                reason: .agentLoopSuspected(session: agent.sessionName),
                continuityToken: String(lastProgressAt.timeIntervalSinceReferenceDate.bitPattern),
                measurements: [cores, silence]
            )
        }
        appendMissingTargetRecoveries(
            to: &observations,
            targetPhases: targetPhases,
            presentTargets: Set(targets.map(\.targetIdentity)),
            observedAt: hostObservationDate(input, override: dateOverride),
            reason: .agentSessionGone
        )
        return observations
    }

    /// What a forgotten process is judged by, and how long it is given.
    ///
    /// Two waits rather than one: the same load means different things depending on
    /// whether anyone is still reading the output. The bands were stated rather than
    /// measured — nothing in this project's record measures a single process inside a
    /// tree — but the case that started the rule sat at a core and a half for
    /// seventeen hours, well above every one of them.
    private struct DescendantBand {
        let trigger: CoreEquivalents
        let retain: CoreEquivalents
        let whileIdle: TimeInterval
        let whileWorking: TimeInterval
    }

    private static func forgottenDescendantBand(
        _ sensitivity: RuleSensitivity.Active
    ) -> DescendantBand {
        switch sensitivity {
        case .low:
            DescendantBand(
                trigger: CoreEquivalents(cores: 1),
                retain: CoreEquivalents(cores: 0.8),
                whileIdle: 1_800,
                whileWorking: 10_800
            )
        case .medium:
            DescendantBand(
                trigger: CoreEquivalents(cores: 0.7),
                retain: CoreEquivalents(cores: 0.5),
                whileIdle: 600,
                whileWorking: 3_600
            )
        case .high:
            DescendantBand(
                trigger: CoreEquivalents(cores: 0.5),
                retain: CoreEquivalents(cores: 0.35),
                whileIdle: 300,
                whileWorking: 1_800
            )
        }
    }

    /// How long a live session has to have reported nothing before what it left
    /// running counts as unwatched.
    ///
    /// One number across the settings, unlike everything else in this rule: it does
    /// not say how bad the load is, it says whether anybody is there, and that
    /// question does not get more or less sensitive.
    static let descendantSessionQuiet: TimeInterval = 300


    /// Whether anybody is still reading what the process produces, which is the
    /// only thing the wait depends on.
    private static func isWatched(_ watch: DescendantWatch) -> Bool { watch == .working }

    private static func descendantWatch(
        _ descendant: DescendantRuleInput,
        observedAt: Date
    ) -> DescendantWatch {
        guard descendant.sessionPresence == .present else { return .ended }
        guard let evidence = descendant.hookProgress,
              let lastProgressAt = evidence.lastProgressAt,
              evidence.observedAt <= observedAt,
              observedAt.timeIntervalSince(evidence.observedAt) <= hookEvidenceFreshness,
              lastProgressAt <= observedAt else {
            // No word from a session is not evidence that it is working. The loop
            // rule stays silent here because it is accusing the agent itself; this
            // one is only choosing how long to wait, and waiting an hour on a
            // session nothing can be heard from is how the case that started this
            // rule went unreported.
            return .quiet
        }
        return observedAt.timeIntervalSince(lastProgressAt) >= descendantSessionQuiet
            ? .quiet
            : .working
    }

    private static func uniqueDescendants(
        _ descendants: [DescendantRuleInput]
    ) -> [DescendantRuleInput] {
        var byIdentity: [String: DescendantRuleInput] = [:]
        for descendant in descendants {
            byIdentity[descendant.targetIdentity] = descendant
        }
        return byIdentity.values.sorted { $0.targetIdentity < $1.targetIdentity }
    }

    /// Which forgotten processes are one incident: the same program, left by the
    /// same session, in the same directory. By the session's identity rather than
    /// its name — two sessions may go by one name — and the directory is part of
    /// it by the owner's word of 2026-09-25: the sentence names one directory,
    /// and the tests of two packages are two different things left running.
    ///
    /// Length-prefixed the way an incident's name is, so no program or directory
    /// name can run into the next part.
    private static func forgottenGroup(_ descendant: DescendantRuleInput) -> String {
        [descendant.sessionID, descendant.programName, descendant.directoryName ?? ""]
            .map { "\($0.utf8.count):\($0)" }
            .joined()
    }

    /// Several forgotten processes said as one, by the owner's word of
    /// 2026-09-25: two `flutter_tester` from one session had read as two
    /// identical incidents, and nothing said there were two. The load is their
    /// sum and the count stands beside it; each process was still judged alone,
    /// by its own wait and against the mark for one process.
    private static let forgottenTogether = RuleIncidentFold { members in
        let cores = members.reduce(0.0) { sum, member in
            sum + (member.measurements.first { $0.subject == .descendantCPU }?.number ?? 0)
        }
        return [
            RuleMeasurement(
                subject: .forgottenProcesses,
                unit: .count,
                number: Double(members.count)
            ),
            RuleMeasurement(subject: .forgottenProcessesCPU, unit: .cores, number: cores),
        ]
    }

    static let forgottenDescendant = RuleDefinition(
        id: "forgotten_descendant",
        // Every observation states its own wait, so this is only the fallback. It is
        // the patient one deliberately: opening early on a session that is working is
        // the mistake this rule cannot afford to make.
        duration: 3_600,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = forgottenDescendantBand(sensitivity)
            return [
                RuleThreshold(role: .opens, unit: .cores, number: band.trigger.cores),
                RuleThreshold(role: .staysOpen, unit: .cores, number: band.retain.cores),
                RuleThreshold(
                    role: .waitsWhileWorking,
                    unit: .seconds,
                    number: band.whileWorking
                ),
                RuleThreshold(role: .waitsWhileIdle, unit: .seconds, number: band.whileIdle),
            ]
        },
        foldsIncidents: forgottenTogether
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = forgottenDescendantBand(sensitivity)
        guard let observed = input.descendants else { return [] }
        let targets = uniqueDescendants(observed)
        var observations = targets.map { descendant -> RuleObservation in
            let observedAt = dateOverride ?? descendant.observedAt
            let watch = descendantWatch(descendant, observedAt: observedAt)
            let cores = RuleMeasurement(
                subject: .descendantCPU,
                unit: .cores,
                number: descendant.cpuCores.cores
            )
            let disposition: RuleDisposition
            if descendant.cpuCores > band.trigger {
                disposition = .triggered(.warning)
            } else if isActive(descendant.targetIdentity, in: targetPhases),
                      descendant.cpuCores > band.retain {
                disposition = .retained
            } else {
                disposition = .clear
            }
            let wait = isWatched(watch) ? band.whileWorking : band.whileIdle
            return RuleObservation(
                targetIdentity: descendant.targetIdentity,
                observedAt: observedAt,
                disposition: disposition,
                reason: .forgottenDescendant(
                    program: descendant.programName,
                    directory: descendant.directoryName,
                    session: descendant.sessionName,
                    watch: watch,
                    // The wait it must cross, which is exactly how long it has
                    // held at the moment of opening. The engine moves it on from
                    // there: only the engine knows when the streak began.
                    minutes: SpokenSpan.minutes(seconds: wait)
                ),
                // Nothing resets the wait but the process going away. A session
                // falling quiet over a process already burning is meant to shorten
                // the wait, and a token that changed with it would start the wait
                // over instead.
                continuityToken: nil,
                measurements: [cores],
                hold: wait,
                incidentGroup: forgottenGroup(descendant)
            )
        }
        appendMissingTargetRecoveries(
            to: &observations,
            targetPhases: targetPhases,
            presentTargets: Set(targets.map(\.targetIdentity)),
            observedAt: hostObservationDate(input, override: dateOverride),
            reason: .processGone
        )
        return observations
    }

    /// What a stuck process is judged by: a share, and how long it must be held
    /// without a break.
    ///
    /// The numbers come from measured cases rather than from taste: `WindowServer`
    /// sat at 0.45 cores, a forgotten `dart` at 1.5, and Chrome at 0.26 in ordinary
    /// work. Medium would have spoken about the first after half an hour and left the
    /// third alone. `ps` prints percentages of one core, and a share of the machine
    /// would be the wrong measure entirely — 0.45 cores is 3% of a fourteen-core
    /// machine and nothing a machine-wide threshold could ever see.
    private struct StuckBand {
        let trigger: CoreEquivalents
        let holdsFor: TimeInterval
    }

    private static func stuckProcessBand(_ sensitivity: RuleSensitivity.Active) -> StuckBand {
        switch sensitivity {
        case .low: StuckBand(trigger: CoreEquivalents(cores: 0.8), holdsFor: 3_600)
        case .medium: StuckBand(trigger: CoreEquivalents(cores: 0.4), holdsFor: 1_800)
        case .high: StuckBand(trigger: CoreEquivalents(cores: 0.25), holdsFor: 900)
        }
    }

    private static func uniqueStuckCandidates(
        _ candidates: [StuckProcessRuleInput]
    ) -> [StuckProcessRuleInput] {
        var byIdentity: [String: StuckProcessRuleInput] = [:]
        for candidate in candidates {
            byIdentity[candidate.targetIdentity] = candidate
        }
        return byIdentity.values.sorted { $0.targetIdentity < $1.targetIdentity }
    }

    static let stuckProcess = RuleDefinition(
        id: "stuck_process",
        // Every observation states its own wait, since the wait is what the setting
        // moves. This is only the fallback, and it is the most patient of the three.
        duration: 3_600,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = stuckProcessBand(sensitivity)
            return [
                RuleThreshold(role: .opens, unit: .cores, number: band.trigger.cores),
                RuleThreshold(role: .holdsFor, unit: .seconds, number: band.holdsFor),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = stuckProcessBand(sensitivity)
        guard let observed = input.stuckCandidates else { return [] }
        let targets = uniqueStuckCandidates(observed)
        var observations = targets.map { candidate -> RuleObservation in
            let observedAt = dateOverride ?? candidate.observedAt
            let cores = RuleMeasurement(
                subject: .processCPU,
                unit: .cores,
                number: candidate.cpuCores.cores
            )
            // No band to fall back into on the way down, unlike every other rule
            // here, and that is the rule rather than an omission: steadiness is what
            // is being measured, so one reading under the mark ends the wait and
            // closes what it opened. Hysteresis would forgive exactly the pauses
            // that tell a build apart from a daemon that has stopped letting go.
            let disposition: RuleDisposition = candidate.cpuCores > band.trigger
                ? .triggered(.warning)
                : .clear
            // Two sentences, because the reading that ends an incident of this rule
            // is the one that broke the streak. Said with the opening sentence it
            // read «has held 0.24 cores without a break for over 15 min» — untrue in
            // the very message announcing that it is over, and indistinguishable
            // from an alert in Telegram, where every transition is printed alike.
            let reason: RuleReason = disposition == .clear
                ? .stuckProcessReleased(program: candidate.programName)
                : .stuckProcessHolding(
                    program: candidate.programName,
                    minutes: SpokenSpan.minutes(seconds: band.holdsFor)
                )
            return RuleObservation(
                targetIdentity: candidate.targetIdentity,
                observedAt: observedAt,
                disposition: disposition,
                reason: reason,
                continuityToken: nil,
                measurements: [cores],
                hold: band.holdsFor
            )
        }
        appendMissingTargetRecoveries(
            to: &observations,
            targetPhases: targetPhases,
            presentTargets: Set(targets.map(\.targetIdentity)),
            observedAt: hostObservationDate(input, override: dateOverride),
            reason: .processGone
        )
        return observations
    }

    /// The one rule with two dimensions and two severities: free space counts as
    /// low when either the bytes or the share of the disk falls under the mark.
    private struct DiskBand {
        let critical: Double
        let warning: Double
        let retain: Double

        /// Gibibytes and percent move together here, which is what let a single
        /// number describe each step.
        func bytes(_ mark: Double) -> UInt64 { UInt64(mark) * gibibyte }
    }

    /// Not measured, and honestly cannot be from this record: the machine has run
    /// between 585 and 605 GiB free all along, so no reading has ever come near
    /// any of these marks.
    private static func lowDiskBand(_ sensitivity: RuleSensitivity.Active) -> DiskBand {
        switch sensitivity {
        case .low: DiskBand(critical: 2, warning: 5, retain: 6)
        case .medium: DiskBand(critical: 3, warning: 10, retain: 12)
        case .high: DiskBand(critical: 5, warning: 20, retain: 24)
        }
    }

    static let lowDiskSpace = RuleDefinition(
        id: "low_disk_space",
        duration: 0,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = lowDiskBand(sensitivity)
            // Two facts per role, because free space runs out two ways at once and
            // either one opens the incident. Nothing else in the set does this.
            return [
                (RuleThresholdRole.opensCritical, band.critical),
                (.opens, band.warning),
                (.staysOpen, band.retain),
            ].flatMap { role, mark in
                [
                    RuleThreshold(role: role, unit: .bytes, number: Double(band.bytes(mark))),
                    RuleThreshold(role: role, unit: .percentOfDisk, number: mark),
                ]
            }
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        let band = lowDiskBand(sensitivity)
        let bytes = input.host.diskFreeBytes
        let percent = input.host.diskFreePercent
        let freeBytes = RuleMeasurement(
            subject: .diskFree,
            unit: .bytes,
            number: Double(bytes)
        )
        let freeShare = RuleMeasurement(
            subject: .diskFree,
            unit: .percentOfDisk,
            number: percent
        )
        let disposition: RuleDisposition
        if bytes < band.bytes(band.critical) || percent < band.critical {
            disposition = .triggered(.critical)
        } else if bytes < band.bytes(band.warning) || percent < band.warning {
            disposition = .triggered(.warning)
        } else if isActive(hostTarget, in: targetPhases),
                  bytes < band.bytes(band.retain) || percent < band.retain {
            disposition = .retained
        } else {
            disposition = .clear
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: hostObservationDate(input, override: dateOverride),
            disposition: disposition,
            reason: .diskFree,
            continuityToken: nil,
            measurements: [freeBytes, freeShare]
        )]
    }

    /// Shares of the pseudo-terminal pool, in percent of `kern.tty.ptmx_max`.
    private struct PtyPoolBand {
        let critical: Double
        let warning: Double
        let retain: Double
    }

    /// Chosen rather than measured, and the design says so: an ordinary day on
    /// the owner's machine holds 20 to 40 of 511, four to eight percent, and no
    /// work of his comes near 70. The only readings near the top are the one
    /// leak there has been — 511 of 511 on 2026-11-03.
    private static func ptyPoolBand(_ sensitivity: RuleSensitivity.Active) -> PtyPoolBand {
        switch sensitivity {
        case .low: PtyPoolBand(critical: 97, warning: 90, retain: 85)
        case .medium: PtyPoolBand(critical: 95, warning: 80, retain: 75)
        case .high: PtyPoolBand(critical: 90, warning: 70, retain: 65)
        }
    }

    /// Whether this cycle should ask who holds the pool: only from the mark an
    /// open incident stays open at, and never for a rule that is off. Below it
    /// the rule can say nothing that needs a name, and the census walks every
    /// descriptor of every process to find one.
    static func ptyPoolNamesHolders(_ pool: PtyPool, sensitivity: RuleSensitivity) -> Bool {
        guard let active = sensitivity.active else { return false }
        return pool.percent >= ptyPoolBand(active).retain
    }

    /// The machine's pseudo-terminals are running out.
    ///
    /// On 2026-11-03 617 orphaned `cmux events` held all 511, and no terminal
    /// opened anywhere until the owner's script stopped them. The orphan reaper
    /// now stops that leak; this is for the next one, whoever it belongs to.
    /// It names the biggest holder and stops nothing — the holder may be
    /// somebody else's, and a terminal is not something to take away on a
    /// guess.
    ///
    /// No hold: the marks stand far above any working day, so a reading there
    /// is not a spike to wait out, and once the pool is full no terminal opens
    /// — not even the one the owner would look with. Cooldown as every other
    /// rule's; how often an open incident repeats is the owner's setting.
    static let ptyPoolLow = RuleDefinition(
        id: "pty_pool_low",
        duration: 0,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = ptyPoolBand(sensitivity)
            return [
                RuleThreshold(role: .opensCritical, unit: .percentOfPtyPool, number: band.critical),
                RuleThreshold(role: .opens, unit: .percentOfPtyPool, number: band.warning),
                RuleThreshold(role: .staysOpen, unit: .percentOfPtyPool, number: band.retain),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        guard let reading = input.ptyPool else { return [] }
        let band = ptyPoolBand(sensitivity)
        let percent = reading.pool.percent
        var measurements = [
            RuleMeasurement(subject: .ptysInUse, unit: .count, number: Double(reading.pool.used)),
            RuleMeasurement(subject: .ptysInUse, unit: .percentOfPtyPool, number: percent),
            RuleMeasurement(subject: .ptyLimit, unit: .count, number: Double(reading.pool.limit)),
        ]
        if let holders = reading.holders {
            measurements += [
                RuleMeasurement(subject: .ptysHeld, unit: .count, number: Double(holders.terminals)),
                RuleMeasurement(
                    subject: .ptyHolderProcesses,
                    unit: .count,
                    number: Double(holders.processes)
                ),
            ]
        }
        let disposition: RuleDisposition
        if percent >= band.critical {
            disposition = .triggered(.critical)
        } else if percent >= band.warning {
            disposition = .triggered(.warning)
        } else if isActive(hostTarget, in: targetPhases), percent >= band.retain {
            disposition = .retained
        } else {
            disposition = .clear
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: hostObservationDate(input, override: dateOverride),
            disposition: disposition,
            reason: .ptysInUse(program: reading.holders?.program),
            continuityToken: nil,
            measurements: measurements
        )]
    }

    /// Charge at which the warning opens, by setting: that much above `release`,
    /// where the lid is let go, whatever the owner made of it.
    ///
    /// All three stand above it, and that is the point of them: a warning that
    /// arrives together with the thing it warns about is a report.
    private static func lidChargeMark(_ sensitivity: RuleSensitivity.Active, release: Double) -> Double {
        let above: Double = switch sensitivity {
        case .low: 5
        case .medium: 10
        case .high: 20
        }
        return min(release + above, 100)
    }

    /// How much of the shut-lid budget has to be left before the rule speaks.
    ///
    /// The owner's own table, and the two things he put in it. A longer budget earns
    /// more room, but not in proportion to itself — a share of eight hours would
    /// warn an hour and a half out, which is most of the hold rather than a warning
    /// about it. And each step of the setting doubles the room, so the three
    /// settings mean the same thing on every budget.
    ///
    ///     budget    low    medium   high
    ///     1 h       5 min  10 min   20 min
    ///     4 h      10 min  20 min   40 min
    ///     8 h      15 min  30 min   60 min
    ///
    /// The panel offers those three and keeps a setting it does not offer rather
    /// than dropping it, so a budget between them is answered evenly and one past
    /// the ends is answered as the end.
    private static func lidBudgetMark(
        _ sensitivity: RuleSensitivity.Active,
        budget: TimeInterval
    ) -> TimeInterval {
        let hour: TimeInterval = 3_600
        let minute: TimeInterval = 60
        let base: TimeInterval = switch budget {
        case ..<hour: 5 * minute
        case ..<(4 * hour): 5 * minute + (budget - hour) / (3 * hour) * 5 * minute
        case ..<(8 * hour): 10 * minute + (budget - 4 * hour) / (4 * hour) * 5 * minute
        default: 15 * minute
        }
        let step: Double = switch sensitivity {
        case .low: 1
        case .medium: 2
        case .high: 4
        }
        return base * step
    }

    /// The alarm each way of losing the hold gets, and nothing for the ways that
    /// are not losses: `notEnabled` is the owner not asking for a hold, `noAgents`
    /// is nothing to hold it for, and `unsupported` is a machine that never could.
    private static func lidReleaseReason(_ refusal: LidRefusal, sleeps: Bool?) -> RuleReason? {
        let code: RuleReasonCode? = switch refusal {
        case .battery: .lidHoldReleasedOnBattery
        case .thermal: .lidHoldReleasedOnHeat
        case .timeLimit: .lidHoldReleasedOnTime
        case .notEnabled, .noAgents, .unsupported: nil
        }
        return code.map { RuleReason.lidHoldReleased($0, sleeps: sleeps) }
    }

    /// How far back up through the band the charge must climb before the incident
    /// closes. A reading that wanders across one mark would otherwise open and close
    /// an incident every cycle.
    private static let lidChargeRetain: Double = 3

    /// What Saqlume is doing to the machine, rather than what the machine is doing:
    /// the lid is being held shut, and the hold is about to end or has ended.
    ///
    /// Two steps in one rule because they are one story told twice — first that it
    /// is coming, then that it came. Heat appears only in the second: the valve
    /// opens at `serious`, the only step below it is `fair`, and `fair` is where a
    /// Mac with a working agent sits most of the time (see
    /// `SleepDecision.thermalAllows`). A warning that arrives every time says
    /// nothing, so heat is reported rather than predicted.
    static let lidHoldEnding = RuleDefinition(
        id: "lid_hold_ending",
        duration: 0,
        cooldown: 900,
        thresholds: { sensitivity, settings in
            [
                RuleThreshold(
                    role: .opens,
                    unit: .percentOfCharge,
                    number: lidChargeMark(sensitivity, release: settings.lidReleasePercent)
                ),
                // Said in the same unit the measurement beside it is said in, which
                // is only possible because the budget it is computed from arrives
                // here. A budget the owner asked not to have states nothing.
                RuleThreshold(
                    role: .opens,
                    unit: .seconds,
                    number: settings.lidHoldTimeLimitSeconds > 0
                        ? lidBudgetMark(sensitivity, budget: settings.lidHoldTimeLimitSeconds)
                        : 0
                ),
                // Neither of these is a number of this rule's own: they are where
                // the lid is actually let go, and second copies here would drift
                // from the valve that acts on them.
                RuleThreshold(
                    role: .opensCritical,
                    unit: .percentOfCharge,
                    number: settings.lidReleasePercent
                ),
                RuleThreshold(
                    role: .opensCritical,
                    state: SleepDecision.thermalRelease.rawValue
                ),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        // A cycle that could not read the hold is not a cycle in which nothing is
        // held: saying `clear` here would call an open incident recovered on missing
        // evidence.
        guard let lid = input.lidHold else { return [] }
        let observedAt = hostObservationDate(input, override: dateOverride)
        let mark = lidChargeMark(sensitivity, release: lid.releasePercent)
        var measurements: [RuleMeasurement] = []
        if let battery = lid.battery {
            measurements.append(RuleMeasurement(
                subject: .batteryCharge,
                unit: .percentOfCharge,
                number: battery.percent
            ))
        }

        // The hold is gone and the lid is still shut: the Mac is going to sleep, and
        // this is the message that will explain why the work stopped. It comes
        // before the warnings because a warning about what is already over would be
        // the wrong sentence, not a milder one.
        if lid.lidIsClosed,
           !lid.isHoldingLid,
           let refusal = lid.refusal,
           let released = lidReleaseReason(refusal, sleeps: lid.releaseSleeps) {
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .triggered(.critical),
                reason: released,
                continuityToken: nil,
                measurements: measurements
            )]
        }

        // What is left of the budget, and what share of it that is. Both travel:
        // the sentence reads better in minutes, and the threshold can only be
        // stated as a share, because a rule reports its thresholds knowing the
        // sensitivity and not the owner's setting.
        var remaining: TimeInterval?
        var budget: TimeInterval?
        if lid.holdingShut, let limit = lid.lidTimeLimit, limit > 0, let closed = lid.closedLidFor {
            let left = max(limit - closed, 0)
            remaining = left
            budget = limit
            measurements.append(RuleMeasurement(
                subject: .lidHoldRemaining,
                unit: .seconds,
                number: left
            ))
        }

        // A charge that is going up is not a charge about to run out, whatever the
        // number is right now — the same reading `SleepDecision` gives it.
        let falling = lid.holdingShut ? lid.battery.flatMap { $0.isCharging ? nil : $0.percent } : nil
        let running = remaining.flatMap { left in
            budget.map { left < lidBudgetMark(sensitivity, budget: $0) } == true ? left : nil
        }
        let disposition: RuleDisposition
        let reason: RuleReason
        if let falling, falling < mark {
            disposition = .triggered(.warning)
            reason = .lidHoldBatteryLow
        } else if running != nil {
            // After the charge, for the reason `SleepDecision` puts the clock last:
            // the charge names a risk it measured, and the budget names a choice.
            disposition = .triggered(.warning)
            reason = .lidHoldTimeRunningOut
        } else if let falling,
                  isActive(hostTarget, in: targetPhases),
                  falling < mark + lidChargeRetain {
            disposition = .retained
            reason = .lidHoldBatteryLow
        } else {
            disposition = .clear
            reason = .lidHoldSteady
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: disposition,
            reason: reason,
            continuityToken: nil,
            measurements: measurements
        )]
    }

    /// How long the machine may have no name service before this is news.
    ///
    /// Chosen rather than measured, and the owner was told so. A blip while Wi-Fi
    /// changes its mind is over in a dozen seconds; the outage of 2026-09-07
    /// lasted twenty-two minutes.
    static func nameServiceWindow(_ sensitivity: RuleSensitivity.Active) -> TimeInterval {
        switch sensitivity {
        case .low: 120
        case .medium: 60
        case .high: 30
        }
    }

    /// The machine cannot turn a name into an address while agents are working.
    ///
    /// Names, not packets. On 2026-09-07 the path was satisfied the whole time —
    /// interface up, address assigned, gateway known — and every agent died
    /// within seconds anyway, because `mDNSResponder` had begun answering
    /// `no DNS service`. The Wi-Fi aerials live in the lid, and closing it had
    /// taken the signal from −45 dBm to −89 in half a minute.
    ///
    /// The one rule in the set that speaks only its all-clear. While the
    /// condition holds, nothing can leave the machine — the notification would
    /// travel the network that is missing — so the opening would arrive only once
    /// the trouble was over, and «the network is gone» twenty minutes after it
    /// came back is not a late message but an untrue one. The incident is written
    /// and the panel shows it; the phone hears about it once, afterwards, with
    /// the cause and the duration in one sentence. See
    /// `docs/records/2026-09-09-network-gone-rule-design.md`.
    static let networkGone = RuleDefinition(
        id: "network_gone",
        duration: nameServiceWindow(.medium),
        cooldown: 900,
        announces: .recoveryOnly,
        thresholds: { sensitivity, _ in
            [RuleThreshold(
                role: .opens,
                unit: .seconds,
                number: nameServiceWindow(sensitivity)
            )]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        // Two readings that are not «the network is fine»: a cycle that could not
        // ask, and a cycle in which the process scan did not run. The second
        // matters as much as the first here, because «nobody is working» is half
        // of this rule's condition and a missing scan does not mean nobody is.
        guard let hasNames = input.hasNameService, let agents = input.agents else {
            return []
        }
        let observedAt = hostObservationDate(input, override: dateOverride)
        let window = nameServiceWindow(sensitivity)

        // The only thing that closes it. Not «the agents finished»: while the
        // network is still gone the all-clear could not be delivered anyway, and
        // it would be claiming an end to something that has not ended.
        guard !hasNames else {
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .clear,
                // The minutes are the window it required; the engine replaces
                // them with how long it actually held. Whether the lid was the
                // cause is not visible from here — by now it is open, because
                // opening it is what brought the network back — so that is taken
                // from the observation that opened the incident.
                reason: .networkBack(minutes: SpokenSpan.minutes(seconds: window)),
                continuityToken: nil,
                measurements: []
            )]
        }

        // A Mac with nothing running may be off the network as long as it likes.
        // Already open is a different matter: the harm is done and the story is
        // not over until the network comes back.
        guard !agents.isEmpty || isActive(hostTarget, in: targetPhases) else { return [] }
        let lidIsShut = input.lidHold?.holdingShut == true
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: agents.isEmpty ? .retained : .triggered(.warning),
            reason: lidIsShut ? .networkGoneWithLidClosed : .networkGone,
            continuityToken: nil,
            measurements: [],
            hold: window
        )]
    }

    /// The Mac slept while the hold was standing — the harm the hold exists to
    /// prevent, happening anyway.
    ///
    /// The bit behind the hold is one machine-wide flag with no owner and no
    /// reference count. `IOKitClamshellHold` renews it once a second because the
    /// system moves it around lid and display events, and that covers the system.
    /// It does not cover everything: on 2026-09-09 something cleared it and the
    /// kernel latched Clamshell Sleep about a millisecond later, well inside the
    /// second. The hold is repaired once a second and can break instantly, and
    /// nothing can close that gap — so what is left is to notice and say so.
    ///
    /// It announces its opening and nothing else. Every other rule watches a
    /// condition that lasts; this one reports something already finished, and the
    /// hold stands again before the message lands. «It is over» a second after
    /// «it broke» tells the owner nothing he has not just read. See
    /// `docs/records/2026-09-09-lid-hold-break-design.md`.
    static let lidHoldBroken = RuleDefinition(
        id: "lid_hold_broken",
        duration: 0,
        cooldown: 900,
        announces: .openingOnly,
        thresholds: { _, _ in [] },
        gradesAlike: true
    ) { input, dateOverride, _, _ in
        let observedAt = hostObservationDate(input, override: dateOverride)
        // A cycle with no sleep behind it — and a cycle that could not tell —
        // leaves nothing standing. The incident is an event: it exists for the one
        // cycle that noticed and is gone by the next.
        guard let gap = input.sleepGap else {
            // The hold is standing again — it was back within the second, long
            // before anyone read the opening. Said for the panel, which shows a
            // closed incident, and never sent: this rule announces its opening
            // and nothing else.
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .clear,
                reason: .lidHoldSteady,
                continuityToken: nil,
                measurements: []
            )]
        }
        // A Mac is allowed to sleep. What is not allowed is sleeping while we
        // meant to be holding it awake — and a hold Saqlume itself let go, for
        // charge or heat or the budget, is not one we meant to keep. That sleep
        // is `lid_hold_ending`'s to talk about, and it already has.
        guard gap.holdWasStanding else { return [] }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: .triggered(.warning),
            reason: gap.kernelBlamedTheLid
                ? .lidHoldBrokenByClamshell(minutes: gap.minutes)
                : .lidHoldBroken(minutes: gap.minutes),
            continuityToken: nil,
            // How long it slept travels as a measurement, not in the reason. The
            // engine owns `minutes` there and rewrites it at every transition
            // with how long the condition held — which for this rule is nothing,
            // because the condition was over before the cycle that saw it.
            measurements: [RuleMeasurement(
                subject: .sleepLength,
                unit: .seconds,
                number: gap.seconds
            )]
        )]
    }

    /// The charger went in under a shut lid — the hold has about a minute left.
    ///
    /// The only warning about this hold that can arrive before the harm instead
    /// of after it. `PowerChime` takes a display wake when the charger goes in;
    /// with the lid shut there is no display to wake, so it hangs for its whole
    /// seventy-second timeout, and the moment it expires `powerd` recomputes the
    /// lid, counts nothing of its own holding it, and writes zero over the bit
    /// Saqlume holds. The kernel latches clamshell sleep in the same
    /// millisecond; renewing the bit three milliseconds later does not help, and
    /// that is measured. What is left is the seventy seconds, and they are
    /// enough to open the lid.
    ///
    /// Only the charger going **in**. Pulling it out creates no assertion for
    /// `powerd` to count, so its decision never moves and the bit is never
    /// rewritten — two runs on 2026-09-17 sat four minutes each under a shut lid
    /// on battery with nothing happening at all. See
    /// `docs/records/2026-09-17-what-wipes-the-lid-bit-report.md`.
    ///
    /// It announces its opening and nothing else, for the same reason
    /// `lidHoldBroken` does: by the time «it held after all» could be said, the
    /// owner has either opened the lid or read the other rule's message.
    ///
    /// Five minutes of cooldown where every other rule takes fifteen. The others
    /// watch a condition that is still there while it is suppressed; this one
    /// watches an act the owner performs, and every performance starts a fresh
    /// seventy seconds. Fifteen minutes would swallow a second charger going in
    /// ten minutes after the first, which is not noise but the whole danger
    /// happening again.
    static let lidHoldAtRisk = RuleDefinition(
        id: "lid_hold_at_risk",
        duration: 0,
        cooldown: 300,
        announces: .openingOnly,
        thresholds: { _, _ in [] },
        gradesAlike: true
    ) { input, dateOverride, _, _ in
        let observedAt = hostObservationDate(input, override: dateOverride)
        // A cycle that could not read the lid says nothing rather than calling an
        // open incident recovered — the same silence every lid rule keeps.
        guard let lidHold = input.lidHold else { return [] }
        // A firm hold is not at risk from the charger: the bit is wiped the same
        // way and the machine stays awake regardless.
        guard lidHold.wallPowerJustAttached, lidHold.holdingShut, !lidHold.holdIsFirm else {
            // Nothing is in danger this cycle. Said for the panel, which shows a
            // closed incident, and never sent: this rule announces openings only.
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .clear,
                reason: .lidHoldSteady,
                continuityToken: nil,
                measurements: []
            )]
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: .triggered(.warning),
            reason: .lidHoldAtRiskFromCharger,
            continuityToken: nil,
            measurements: []
        )]
    }

    /// The helper stood still — every question to it waited, and the window and
    /// the agents gave up on them.
    ///
    /// On 2026-11-04 the charge fell to 3 %, the kernel cut the processor's
    /// power budget to a fraction, and one sampling cycle held the helper for
    /// eleven minutes. From 17:44 every new connection was refused, and nothing
    /// anywhere said what was going on. Nothing can be said while it lasts —
    /// the helper is the one standing still — so the cycle that comes back
    /// says it, like `lidHoldBroken` says a sleep, and the next one closes it.
    static let helperStalled = RuleDefinition(
        id: "helper_stalled",
        duration: 0,
        cooldown: 900,
        announces: .openingOnly,
        thresholds: { _, _ in [] },
        gradesAlike: true
    ) { input, dateOverride, _, _ in
        let observedAt = hostObservationDate(input, override: dateOverride)
        guard let stall = input.helperStall else {
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .clear,
                reason: .helperAnswering,
                continuityToken: nil,
                measurements: []
            )]
        }
        var measurements = [RuleMeasurement(
            subject: .helperStall,
            unit: .seconds,
            number: stall.seconds
        )]
        // The charge only off the charger: that is when it can be the cause,
        // and a full battery on the mains beside a stall is noise.
        if let battery = stall.battery, !battery.isOnWallPower {
            measurements.append(RuleMeasurement(
                subject: .batteryCharge,
                unit: .percentOfCharge,
                number: battery.percent
            ))
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: .triggered(.warning),
            reason: .helperStalled,
            continuityToken: nil,
            measurements: measurements
        )]
    }

    /// The charges the warning and the alarm open at, by setting.
    ///
    /// The owner's own numbers for the middle one (2026-11-04): «20 % и 10 %».
    /// The other two are chosen around them rather than measured.
    private struct ChargeBand {
        let critical: Double
        let warning: Double
    }

    private static func batteryBand(_ sensitivity: RuleSensitivity.Active) -> ChargeBand {
        switch sensitivity {
        case .low: ChargeBand(critical: 5, warning: 15)
        case .medium: ChargeBand(critical: 10, warning: 20)
        case .high: ChargeBand(critical: 15, warning: 30)
        }
    }

    /// How far the charge has to climb back above the warning before the incident
    /// closes on the battery alone. The same three points the lid's warning keeps.
    private static let batteryRetain: Double = 3

    /// The Mac runs on its battery and the charge is low.
    ///
    /// On 2026-11-04 it fell to 3 % with nothing in the panel saying so, and at
    /// the bottom of it the kernel cut the processor's power budget and the
    /// helper stood still for eleven minutes (`helper_stalled`). macOS says the
    /// same at the same marks, but only to a screen nobody may be looking at.
    ///
    /// Quiet while the lid is shut: then the lid is held and `lid_hold_ending`
    /// speaks about the charge, at marks of its own above the one the hold is
    /// let go at, or the lid is not held and the Mac is going to sleep. A
    /// Linux laptop Plasma leaves awake under its lid is warned of (task 113).
    static let batteryLow = RuleDefinition(
        id: "battery_low",
        duration: 0,
        cooldown: 900,
        thresholds: { sensitivity, _ in
            let band = batteryBand(sensitivity)
            return [
                RuleThreshold(role: .opensCritical, unit: .percentOfCharge, number: band.critical),
                RuleThreshold(role: .opens, unit: .percentOfCharge, number: band.warning),
                RuleThreshold(
                    role: .staysOpen,
                    unit: .percentOfCharge,
                    number: band.warning + batteryRetain
                ),
            ]
        }
    ) { input, dateOverride, targetPhases, sensitivity in
        // No reading is no evidence: a Mac without a battery, a source that would
        // not answer, or a cycle that never read it. `clear` would call an open
        // incident recovered on nothing.
        guard let lid = input.lidHold, let battery = lid.battery else { return [] }
        if lid.lidIsClosed, lid.isHoldingLid || lid.closedLidSleeps { return [] }
        let observedAt = hostObservationDate(input, override: dateOverride)
        let charge = [RuleMeasurement(
            subject: .batteryCharge,
            unit: .percentOfCharge,
            number: battery.percent
        )]
        if battery.isOnWallPower {
            return [RuleObservation(
                targetIdentity: hostTarget,
                observedAt: observedAt,
                disposition: .clear,
                reason: .batteryOnCharger,
                continuityToken: nil,
                measurements: charge
            )]
        }
        let band = batteryBand(sensitivity)
        let disposition: RuleDisposition
        if battery.percent < band.critical {
            disposition = .triggered(.critical)
        } else if battery.percent < band.warning {
            disposition = .triggered(.warning)
        } else if isActive(hostTarget, in: targetPhases),
                  battery.percent < band.warning + batteryRetain {
            disposition = .retained
        } else {
            disposition = .clear
        }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: disposition,
            reason: .batteryLow,
            continuityToken: nil,
            measurements: charge
        )]
    }

    /// macOS has Low Power Mode on.
    ///
    /// The owner asked for it on 2026-11-04, believing the mode was what held
    /// the helper at 3 % that evening. It was not — `powerd` kept `powerMode` at
    /// zero all through, and the kernel's own power budget did it — but the
    /// mode slows the processor all the same, and an agent working through it
    /// is slower for a reason nothing else on the panel names.
    ///
    /// Only the opening travels to the phone: the mode is the owner's own
    /// switch, or a setting of his for the battery, and telling him it went off
    /// again tells him what he just did.
    static let lowPowerMode = RuleDefinition(
        id: "low_power_mode",
        duration: 0,
        cooldown: 900,
        announces: .openingOnly,
        thresholds: { _, _ in [] },
        gradesAlike: true
    ) { input, dateOverride, _, _ in
        guard let on = input.lowPowerMode else { return [] }
        return [RuleObservation(
            targetIdentity: hostTarget,
            observedAt: hostObservationDate(input, override: dateOverride),
            disposition: on ? .triggered(.warning) : .clear,
            reason: on ? .lowPowerModeOn : .lowPowerModeOff,
            continuityToken: nil,
            measurements: []
        )]
    }

    /// The marks a limit is called about at. 90 and 100% are the owner's own
    /// (2026-12-23), the other two steps stand beside them; the high one calls
    /// at 100% too, a third time.
    static func limitBand(_ sensitivity: RuleSensitivity.Active) -> LimitBand {
        switch sensitivity {
        case .low: LimitBand(low: 95, critical: 100)
        case .medium: LimitBand(low: 90, critical: 100)
        case .high: LimitBand(low: 80, critical: 95)
        }
    }

    /// A limit of a login of Claude, or of codex, is running out (task 446).
    ///
    /// The rule judges nothing: `LimitCallBook` did, and remembers through a
    /// restart what it told, so the owner hears of each mark once by the
    /// banner and Telegram both. Here its warnings become incidents, for the
    /// panel and the history, and none of their transitions is announced.
    static let limitLow = RuleDefinition(
        id: "limit_low",
        duration: 0,
        cooldown: 0,
        announces: .nothing,
        thresholds: { sensitivity, _ in
            let band = limitBand(sensitivity)
            return [
                RuleThreshold(role: .opensCritical, unit: .percentOfLimit, number: Double(band.critical)),
                RuleThreshold(role: .opens, unit: .percentOfLimit, number: Double(band.low)),
            ] + (band.usedUp.map {
                [RuleThreshold(role: .callsAgain, unit: .percentOfLimit, number: Double($0))]
            } ?? [])
        }
    ) { input, dateOverride, targetPhases, _ in
        guard let limits = input.limits else { return [] }
        let observedAt = hostObservationDate(input, override: dateOverride)
        func observation(
            _ target: String, _ disposition: RuleDisposition, _ fact: LimitFact?, since: Date? = nil
        ) -> RuleObservation {
            RuleObservation(
                targetIdentity: target, observedAt: observedAt, disposition: disposition,
                reason: fact?.reason ?? .limitEased(LimitReading.kind(ofTarget: target), of: nil),
                continuityToken: nil, measurements: fact?.measurements ?? [], troubleSince: since)
        }
        let standing = limits.standing.filter { $0.moved || !isActive($0.target, in: targetPhases) }
        let known = Set(limits.standing.map(\.target) + limits.closed.map(\.target))
        let lost = targetPhases.keys.filter { isActive($0, in: targetPhases) && !known.contains($0) }
        return standing.map { observation($0.target, .triggered($0.severity), $0.fact, since: $0.since) }
            + limits.closed.map { observation($0.target, .clear, $0.fact) }
            + lost.map { observation($0, .clear, nil) }
    }

    static let all: [RuleDefinition] = [
        sustainedHostCPU,
        memoryPressure,
        swapGrowth,
        thermalPressure,
        processBurst,
        identicalDescendants,
        suspectedLoop,
        forgottenDescendant,
        stuckProcess,
        lowDiskSpace,
        ptyPoolLow,
        lidHoldEnding,
        networkGone,
        lidHoldBroken,
        lidHoldAtRisk,
        helperStalled,
        batteryLow,
        lowPowerMode,
        limitLow,
    ]

    /// The two rules whose condition is a state the kernel names report the states
    /// they speak for rather than a number they do not have.
    private static func discreteThresholds(
        _ sensitivity: RuleSensitivity.Active,
        lesser: String,
        critical: String
    ) -> [RuleThreshold] {
        var thresholds: [RuleThreshold] = []
        if reportsTheLesserState(sensitivity) {
            thresholds.append(RuleThreshold(role: .opens, state: lesser))
        }
        thresholds.append(RuleThreshold(role: .opensCritical, state: critical))
        return thresholds
    }

    private static func countThresholds(_ band: CountBand) -> [RuleThreshold] {
        [
            RuleThreshold(role: .opens, unit: .count, number: Double(band.trigger)),
            RuleThreshold(role: .staysOpen, unit: .count, number: Double(band.retain)),
        ]
    }

    static let hookEvidenceFreshness: TimeInterval = 30
    private static let hostTarget = "host"
    private static let gibibyte = UInt64(1_073_741_824)

    private static func unavailableHostObservation(
        _ reason: RuleReason,
        observedAt: Date
    ) -> RuleObservation {
        RuleObservation(
            targetIdentity: hostTarget,
            observedAt: observedAt,
            disposition: .unavailable,
            reason: reason,
            continuityToken: nil
        )
    }

    private static func uniqueAgents(_ agents: [AgentRuleInput]) -> [AgentRuleInput] {
        var byIdentity: [String: AgentRuleInput] = [:]
        for agent in agents {
            byIdentity[agent.targetIdentity] = agent
        }
        return byIdentity.values.sorted { $0.targetIdentity < $1.targetIdentity }
    }

    private static func appendMissingTargetRecoveries(
        to observations: inout [RuleObservation],
        targetPhases: [String: RulePhase],
        presentTargets: Set<String>,
        observedAt: Date,
        reason: RuleReason
    ) {
        for target in Set(targetPhases.keys).subtracting(presentTargets).sorted() {
            observations.append(RuleObservation(
                targetIdentity: target,
                observedAt: observedAt,
                disposition: .clear,
                reason: reason,
                continuityToken: nil
            ))
        }
    }

    private static func isActive(
        _ target: String,
        in targetPhases: [String: RulePhase]
    ) -> Bool {
        targetPhases[target] == .active || targetPhases[target] == .recovering
    }

    private static func hostObservationDate(
        _ input: RuleInput,
        override: Date?
    ) -> Date {
        override ?? input.host.capturedAt
    }

    private static func agentObservationDate(
        _ agent: AgentRuleInput,
        input: RuleInput,
        override: Date?
    ) -> Date {
        override ?? agent.observedAt ?? input.host.capturedAt
    }
}
