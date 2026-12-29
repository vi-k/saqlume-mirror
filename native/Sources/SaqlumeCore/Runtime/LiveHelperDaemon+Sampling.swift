#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// The sampling path: take one look at the machine, turn it into a rule input, and
// drain what that produced into storage, into the incident projection and out to
// the notification channel.
//
// This is the hot path, and the reason the daemon stays one actor: the pending
// buffers below are read and written by the sampler and by the drain workers, and
// an actor hop between them would be paid on every tick.

extension LiveHelperDaemon {
    func samplingLoop() async {
        while !Task.isCancelled {
            await runSamplingCycle()
            await reportDropsIfAny()
            do {
                try await dependencies.samplingSleep(tuned.seconds(.watchEvery, per: 1))
            } catch {
                return
            }
        }
    }

    func retentionLoop() async {
        while !Task.isCancelled {
            do {
                try await dependencies.retentionSleep(300)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await runRetentionCycle()
        }
    }

    /// Forgets the lines and the conversations of sessions quiet for longer
    /// than the owner has them kept.
    func keepSessionWords(for values: SettingValues) {
        let span = values.seconds(.summaryKept, per: SettingValues.day)
        sessionSummaries.keep(for: span, now: dependencies.clock())
        sessionConversations.keep(for: span, now: dependencies.clock())
    }

    /// Deletes what is past its time, in batches, to the end or for `limit`: a
    /// term made shorter leaves hundreds of thousands of samples to delete, and
    /// what is left waits for the next cycle.
    func runRetentionCycle(within limit: TimeInterval = 20) async {
        limitsProbe().dropUnusedFolders()
        keepSessionWords(for: tuned)
        guard let persistence = store?.persistence else { return }
        let started = dependencies.monotonicClock()
        let terms = RetentionTerms(tuned)
        while dependencies.monotonicClock() - started < limit, !Task.isCancelled {
            do {
                let result = try await persistence.runRetention(
                    now: dependencies.clock(), keeping: terms, batchSize: 500)
                guard result.totalDeleted == 500 else { return }
                await Task.yield()
            } catch {
                logFailure(component: "persistence", operation: "retention", error: error)
                return
            }
        }
    }

    /// One turn of `samplingLoop`: the loop runs this very cycle, and so do
    /// the cases.
    ///
    /// It was `sampleOnce()` alone, and that hid a real defect: the loop applies
    /// sleep before the pass and the pass applies it again, so anything
    /// `applySleep` derives from the previous reading is derived twice a cycle
    /// and the rules read the second answer. Every case drove a shape the
    /// product does not have, and the first rule to depend on that shape shipped
    /// unable to fire. A case has to drive the seam the product ships with.
    /// Then it was a copy of the loop's steps, and the copies drifted: the
    /// look at the owner's workflow file and the stages' clocks went into
    /// this one alone, and on 2026-12-07 a stage's time ran in every case and
    /// in no helper (task 72).
    func runSamplingCycle() async {
        // Sleep ownership is reconciled on every cycle, monitoring on or off:
        // a failed release only heals on the next attempt, and with monitoring
        // disabled the sampling pass below never reaches one.
        noteLoopTurn()
        takePace()
        applySleep(activeAgentCount: shared.snapshot()?.agents.count ?? 0)
        await noticeBridgeSource()
        // Monitoring on or off: the owner's workflow file is edited in an
        // editor outside, and nothing watches it but this.
        await noticeTrackerWorkflowChange()
        await noticeSettings()
        noticeTrackerDirectoryChange()
        await tickTrackerStageClocks()
        await gateAwayRuns()
        await tickRoutineTasks()
        await tickReviewTasks()
        await reviewWokenTrackerHolders()
        giveBackLentGrants()
        await retryTelegramWhileStoreLocked()
        await sampleOnce()
        await settleSettingSessions()
        await settleQueueSessions()
        // Monitoring on or off: the first cycle starts the grace of every queue,
        // and a waiter back from the helper before is served after it
        // whether or not sessions are watched.
        await loadDeskWiring.hall?.cycle()
        // A child born to a paused run since, a wrapper that died.
        await settleFreeze()
    }

    /// Writes the contexts to their file once a cycle at most, when the book
    /// holds what the file does not: a busy session's line speaks after
    /// every answer, and a helper killed within a turn loses that turn's
    /// numbers alone. Called from `sampleOnce()`, which the loop, the cases'
    /// cycle and the last pass of a shutdown all run; it stood in
    /// `runSamplingCycle()` at first, which the loop does not call, and the
    /// helper on the owner's screen wrote no file.
    ///
    /// The sessions' last limits go to their file the same way
    /// (`SessionLimitsBook`): a session whose last word the file lacks says
    /// it again after a restart as a session never heard of, merged by the
    /// larger number.
    func saveSessionContext() {
        guard let base = foundation?.paths.baseDirectory else { return }
        if sessionContextBook.unsaved {
            do {
                try sessionContextBook.save(to: Self.sessionContextURL(in: base))
            } catch {
                logFailure(component: "sampling", operation: "session_context", error: error)
            }
        }
        if sessionLimitsBook.unsaved {
            do {
                try sessionLimitsBook.save(to: Self.sessionLimitsURL(in: base))
            } catch {
                logFailure(component: "sampling", operation: "session_limits", error: error)
            }
        }
        if codexRateLimitBook.unsaved {
            do {
                try codexRateLimitBook.save(to: Self.codexLimitsURL(in: base))
            } catch {
                logFailure(component: "sampling", operation: "codex_limits", error: error)
            }
        }
    }

    /// How long since the loop last turned, said to `helper_stalled` when it was
    /// long enough to have kept everyone waiting.
    ///
    /// Every turn, monitoring on or off, so a stretch with monitoring off is
    /// still five-second turns and not one long gap. Before `applySleep`, which
    /// reads the battery again: the reading still held is the one from the turn
    /// before the stretch, when the trouble began.
    /// Tells what counts looks how often they come (`watch.every`).
    private func takePace() {
        let pace = WatchPace(every: tuned.seconds(.watchEvery, per: 1))
        deviceLeaseState.set(pace: pace)
        sessions?.set(pace: pace)
        unloadedJobWatch.pace = pace
        codexThreadMemory.pace = pace
        leaseSleeperWatch.pace = pace
        watchPace = pace
    }

    func noteLoopTurn() {
        let now = dependencies.monotonicClock()
        let previous = lastLoopTurn
        lastLoopTurn = now
        guard let previous, now - previous > dependencies.helperStallThreshold else {
            pendingHelperStall = nil
            return
        }
        pendingHelperStall = HelperStallRuleInput(
            seconds: now - previous,
            battery: lastLidHold?.battery
        )
    }

    /// A turn is five seconds of sleep and a cycle of a second or two. A
    /// minute is twice the half-minute the window waits for an answer before
    /// it gives up: by then the owner has been kept waiting, not just slowed.
    static let longestTurnNotWorthTelling: TimeInterval = 60

    func persistenceRecoveryLoop() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                return
            }
            guard let foundation else { return }
            let mode = await databaseRecovery.openOrQuarantine(at: foundation.paths.databaseURL)
            guard mode === store?.persistence else { continue }
            let kind = await mode.backendKind()
            shared.set(integrity: DiagnosticIntegrityResult(
                status: kind == .persistent ? .ok : .boundedMemory
            ))
            // Bounded memory otherwise reads the same as a full disk, and this cause
            // has a plain remedy: install the newer build again.
            if kind != .persistent, await databaseRecovery.databaseIsFromANewerBuild() {
                try? foundation.logger.log(
                    level: .error,
                    event: "runtime.database.newerSchema",
                    fields: [
                        "component": .string("persistence"),
                        "status": .string("bounded_memory"),
                    ]
                )
            }
        }
    }

    /// The machine's measurements with the lid stamped on them: whether it was
    /// shut, and whether Saqlume was holding it that way.
    ///
    /// Called after `applySleep`, which is what reads the lid and decides about
    /// the hold: the stored sample and the published snapshot must say the same
    /// thing, and a reading taken twice would answer twice.
    ///
    /// No decision yet means neither — the same answer the cycle gave before
    /// either fact was recorded, and the honest one: a helper that has not read
    /// the lid is not reporting it open.
    func stamped(_ host: HostSample) -> HostSample {
        host.withLid(
            held: lastLidHold?.holdingShut ?? false,
            closed: lastLidHold?.lidIsClosed ?? false,
            lidDisplayState: dependencies.lidDisplayReading()
        )
    }

    /// The sleep gap is handed in rather than measured here: it belongs to the
    /// cycle, and this path is one of two the cycle can take. Measuring it again
    /// would read the clocks a second time and report the stretch as nothing.
    func acceptHostWithoutProcessReconciliation(
        _ host: HostSample,
        ptyPool: PtyPoolRuleInput?,
        sleepGap gap: SleepGapRuleInput?
    ) async {
        let previousAgents = shared.snapshot()?.agents ?? []
        let previousUnloaded = shared.snapshot()?.unloadedSessions ?? []
        let previousViewers = shared.snapshot()?.viewers ?? []
        applySleep(activeAgentCount: previousAgents.count)
        await lookWithoutRuns(host)
        // The scan failed, not the host metrics: memory pressure, thermal state and
        // low disk are exactly the rules that matter when a machine is degraded
        // enough for the scan to fail, so they still run against this sample.
        let measured = stamped(host)
        let limits = stepLimitCalls(at: host.capturedAt)
        await supervisor.accept(
            sample: measured,
            ruleInput: RuleInput(
                host: host,
                swapGrowthBytesInLastFiveMinutes: nil,
                newProcessCountInLastTwoMinutes: nil,
                agents: nil,
                lidHold: lastLidHold,
                hasNameService: host.hasNameService,
                ptyPool: ptyPool,
                sleepGap: gap,
                helperStall: pendingHelperStall,
                lowPowerMode: dependencies.lowPowerMode(),
                limits: limits,
                monotonicTime: dependencies.monotonicClock(),
                sensitivities: shared.settings().ruleSensitivities,
                numbers: ruleSettings.numbers
            )
        )
        await tellTelegramOfLimits()
        pendingHelperStall = nil
        // The rules have looked. Whatever the charger did before this is theirs
        // now, and the next attach is a new one.
        wallPowerAttachPending = false
        schedulePersistenceDrain()
        // Read in turn with the lease watches, and kept until published.
        let (leaseBook, leaseJournal) = await takeLeaseTurn()
        defer { releaseLeaseTurn() }
        let snapshot = Snapshot(
            capturedAt: measured.capturedAt,
            host: measured,
            // With the contexts heard while the cycle waited for its turn.
            agents: previousAgents.map(withHeardContext),
            incidents: incidentState.snapshot,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            // The scan failed, so this cycle knows nothing about who is using the
            // machine. Carrying the last list forward would date it silently.
            topConsumers: [],
            systemProcessesVisible: false,
            ownerTerminal: sessions?.ownerTerminal,
            // Read as the full cycle reads it: a stamp left out here is an
            // empty one, which the window takes for changed hooks.
            hookConfigurationStamp: hookStamp,
            unloadedSessions: previousUnloaded,
            viewers: previousViewers,
            // The desk knows its leases whatever the scan did; only the rows
            // that name their holders are the last cycle's.
            deviceLeases: deviceLeaseEntries(leaseBook, rows: previousAgents),
            deviceQueues: deviceQueueEntries(leaseBook, rows: previousAgents),
            deviceLeaseJournal: deviceLeaseJournalEntries(leaseJournal, rows: previousAgents),
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// The lowest load worth carrying into the rules.
    ///
    /// A machine runs hundreds of processes and this input rides the rule queue every
    /// cycle. The floor sits below the most sensitive band the rule has — half a core
    /// — so it cannot hide anything the rule would have spoken about. Argued in
    /// `docs/records/2026-08-30-forgotten-descendant-design.md`.
    static let descendantCPUFloor = CoreEquivalents(cores: 0.3)

    /// The same where the owner named a lower mark: what the rule judges has to
    /// reach it.
    var descendantFloor: CoreEquivalents {
        ruleSettings.grade(of: DefaultRules.forgottenDescendant)
            .map { min(Self.descendantCPUFloor, DefaultRules.forgottenDescendantFloor($0)) } ?? Self.descendantCPUFloor
    }

    var stuckProcessFloor: CoreEquivalents {
        ruleSettings.grade(of: DefaultRules.stuckProcess)
            .map { min(Self.stuckProcessCPUFloor, DefaultRules.stuckProcessFloor($0)) } ?? Self.stuckProcessCPUFloor
    }

    /// What the rules are judged by now.
    nonisolated var ruleSettings: RuleSettings { RuleSettings(shared.settings(), tuned) }

    /// And no more than this many in one cycle, busiest first. Twenty processes over
    /// a third of a core each is already a machine in trouble, and the twenty-first
    /// would say nothing the first twenty do not.
    static let maxDescendantsPerCycle = 20

    /// The sessions a rule may name this cycle (`Snapshot.rulesMayName`):
    /// the rows the last cycle marked the owner's, and the ended ones marked
    /// so before that a rule's input still points at — a process an own
    /// session left behind keeps its name. A session with a row is named by
    /// its row alone: one the owner made foreign again is not named.
    func sessionsRulesMayName(referenced: Set<String>) -> Set<String>? {
        let rows = shared.snapshot()?.agents ?? []
        guard let ownNow = Snapshot.rulesMayName(rows) else { return nil }
        rulesNamedSessions = rulesNamedSessions.intersection(referenced)
            .subtracting(rows.map(\.id)).union(ownNow)
        return rulesNamedSessions
    }

    /// What agents left running, as the rules need to see it.
    ///
    /// Static and pure so it can be put under test directly: the daemon around it is
    /// an actor with a database, a socket and a clock, and none of that has anything
    /// to say about which process belongs to whom.
    static func descendantRuleInputs(
        processes: [ProcessSnapshot],
        sessions: [TrackedAgentSession],
        aggregatesBySession: [String: ProcessTreeAggregate],
        membership: inout DescendantMembership,
        processorCount: Int,
        observedAt: Date,
        adopters: ProcessAdopters? = nil,
        sharedServers: Set<ProcessIdentity> = [],
        floor: CoreEquivalents = descendantCPUFloor
    ) -> [DescendantRuleInput] {
        for session in sessions {
            guard let aggregate = aggregatesBySession[session.id] else { continue }
            membership.remember(
                sessionID: session.id,
                label: session.rowName,
                descendants: aggregate.identities.filter {
                    $0 != session.rootIdentity && !sharedServers.contains($0)
                }
            )
        }
        membership.release(sharedServers)
        let roots = Set(sessions.map(\.rootIdentity))
        membership.claimStrays(
            among: processes, roots: roots, adopters: adopters ?? ProcessAdopters(processes: processes),
            servers: sharedServers
        )
        membership.forgetProcessesThatAreGone(alive: Set(processes.map(\.identity)))

        let sessionsByID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let carried = processes.compactMap { process -> DescendantRuleInput? in
            guard let sessionID = membership.sessionID(of: process.identity),
                  !roots.contains(process.identity) else { return nil }
            let cores = process.cpuPercent.cores(processorCount: processorCount)
            guard cores >= floor else { return nil }
            let session = sessionsByID[sessionID]
            return DescendantRuleInput(
                targetIdentity: descendantTarget(process.identity),
                programName: process.basename,
                directoryName: process.cwd.map { URL(fileURLWithPath: $0).lastPathComponent },
                cpuCores: cores,
                sessionID: sessionID,
                sessionName: membership.label(of: sessionID),
                sessionPresence: session == nil ? .gone : .present,
                hookProgress: session?.lastHookEventAt.map {
                    HookProgressEvidence(lastProgressAt: $0, observedAt: observedAt)
                },
                observedAt: observedAt
            )
        }
        return carried
            .sorted {
                $0.cpuCores == $1.cpuCores
                    ? $0.targetIdentity < $1.targetIdentity
                    : $0.cpuCores > $1.cpuCores
            }
            .prefix(maxDescendantsPerCycle)
            .map { $0 }
    }

    private static func descendantTarget(_ identity: ProcessIdentity) -> String {
        "\(identity.pid)-\(identity.startTime)"
    }

    /// The load the loop rule holds against an agent: its whole tree, less every
    /// process `forgotten_descendant` is already judging on its own.
    ///
    /// One process, one judge — the line `stuckProcessRuleInputs` draws between a
    /// tree and the rest of the machine, drawn again inside the tree. On 2026-09-25
    /// two test runs a silent session had left burning were three incidents: one
    /// each as themselves, and one as «the agent is using 202% of a core», which
    /// was theirs to the last percent. What stays with the agent is the agent
    /// itself and whatever in its tree is too light to be judged alone; a process
    /// past the cycle's cap stays too, since nothing else is judging it.
    static func coresLeftToTheAgent(
        of aggregate: ProcessTreeAggregate,
        judgedOnTheirOwn descendants: [DescendantRuleInput],
        processorCount: Int
    ) -> CoreEquivalents {
        // Back to the base the provider normalised against, which it carries so
        // this does not have to guess it.
        let tree = aggregate.totalCPUPercent.cores(processorCount: processorCount)
        let members = Set(aggregate.identities.map(descendantTarget))
        let judged = descendants
            .filter { members.contains($0.targetIdentity) }
            .reduce(0) { $0 + $1.cpuCores.cores }
        // The two are summed in different orders, and a difference that should be
        // nothing can come out a hair under it.
        return CoreEquivalents(cores: max(tree.cores - judged, 0))
    }

    /// The lowest share worth judging, and the most processes one cycle carries.
    ///
    /// The floor sits under the most sensitive band this rule has — a quarter of a
    /// core — so it cannot hide anything the rule would have spoken about. The cap is
    /// larger than the one on descendants because this list covers the whole machine
    /// rather than one tree. Argued in
    /// `docs/records/2026-08-30-stuck-process-design.md`.
    static let stuckProcessCPUFloor = CoreEquivalents(cores: 0.2)
    static let maxStuckCandidatesPerCycle = 40

    /// Every process the stuck-process rule may judge, from both sources at once.
    ///
    /// Static and pure for the same reason `descendantRuleInputs` is: what belongs to
    /// whom has nothing to do with the database, the socket or the clock around it.
    static func stuckProcessRuleInputs(
        processes: [ProcessSnapshot],
        sessionRoots: Set<ProcessIdentity>,
        membership: DescendantMembership,
        measuredSystemProcesses: [(sample: SystemProcessSample, cores: CoreEquivalents)],
        processorCount: Int,
        observedAt: Date,
        floor: CoreEquivalents = stuckProcessCPUFloor
    ) -> [StuckProcessRuleInput] {
        var carried: [StuckProcessRuleInput] = []

        for process in processes {
            // Left to the rule that knows whose tree this is and how long that tree's
            // session has been silent. Judged here as well, one process would give the
            // owner two incidents about it.
            guard membership.sessionID(of: process.identity) == nil,
                  !sessionRoots.contains(process.identity) else { continue }
            let cores = process.cpuPercent.cores(processorCount: processorCount)
            guard cores >= floor else { continue }
            carried.append(StuckProcessRuleInput(
                targetIdentity: "owner-\(process.identity.pid)-\(process.identity.startTime)",
                programName: process.basename,
                origin: .owner,
                cpuCores: cores,
                observedAt: observedAt
            ))
        }

        for (sample, cores) in measuredSystemProcesses where cores >= floor {
            carried.append(StuckProcessRuleInput(
                targetIdentity: sample.identityKey,
                programName: sample.basename,
                origin: .system,
                cpuCores: cores,
                observedAt: observedAt
            ))
        }

        return carried
            .sorted {
                $0.cpuCores == $1.cpuCores
                    ? $0.targetIdentity < $1.targetIdentity
                    : $0.cpuCores > $1.cpuCores
            }
            .prefix(maxStuckCandidatesPerCycle)
            .map { $0 }
    }

    /// Who started each session that a program started, by name and by path.
    ///
    /// One step up from the session's own process, unless a plugin stands
    /// further up — see below. The answer is there or it is not: an adopter
    /// (`ProcessAdopters`: `launchd`, or on Linux the user's `systemd`) takes
    /// in an orphan, and «started by launchd» is true of everything on the
    /// machine.
    ///
    /// The path is the point of the line. `bun` names a runtime and tells the
    /// owner nothing; the file that runtime was given to run names the plugin.
    /// So when the parent's first argument is a path, that is the path shown —
    /// and when it is anything else it is left alone, because the neighbour of
    /// this case is `node -e <the whole program>`, whose first argument is `-e`
    /// and whose second belongs on no screen.
    ///
    /// Only for what a program started. The owner's own sessions were started by
    /// his shell, and their row already says which terminal that is.
    ///
    /// A plugin of Claude Code is named by its own name, and is looked for
    /// further up than one step: the owner took the observers of claude-mem for
    /// Claude's own work, by his word of 2026-10-19 — «я был уверен, что это сам
    /// claude их запускает» — and a plugin may run its session through a shell.
    /// The climb stops at the first plugin, at an adopter, at a parent younger
    /// than its child (a number reused) and at `pluginClimbLimit` steps. Found,
    /// the plugin's process is the one named and pointed at.
    static func launchers(
        of sessions: [TrackedAgentSession],
        among processes: [ProcessSnapshot],
        home: String,
        invocations: any EphemeralArgumentReading,
        adopters: ProcessAdopters? = nil
    ) -> [ProcessIdentity: (name: String, path: String?, plugin: String?)] {
        let byPID = Dictionary(
            processes.map { ($0.identity.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let pathOf = { (process: ProcessSnapshot) -> String? in
            let script = (try? invocations.arguments(of: process.identity))?.first
            return script.flatMap(Self.pathArgument) ?? process.resolvedExecutablePath
        }
        let adopters = adopters ?? ProcessAdopters(processes: processes)
        var launchers: [ProcessIdentity: (name: String, path: String?, plugin: String?)] = [:]
        for session in sessions where session.origin == .program {
            guard let root = byPID[session.rootIdentity.pid],
                  root.identity == session.rootIdentity,
                  root.parentPID > 0, !adopters.adopted(root),
                  let parent = byPID[root.parentPID] else { continue }
            var named = (process: parent, path: pathOf(parent), plugin: String?.none)
            var child = root
            var current = parent
            for _ in 0..<Self.pluginClimbLimit {
                guard current.identity.startTime <= child.identity.startTime else { break }
                let path = pathOf(current)
                if let plugin = path.flatMap(Self.claudePlugin(at:)) {
                    named = (current, path, plugin)
                    break
                }
                guard current.parentPID > 0, !adopters.adopted(current),
                      let above = byPID[current.parentPID] else { break }
                child = current
                current = above
            }
            launchers[session.rootIdentity] = (
                name: Self.consumerName(of: named.process, invocations: invocations),
                path: named.path.map { Self.homeRelative($0, home: home) },
                plugin: named.plugin
            )
        }
        return launchers
    }

    /// How many steps up a session's launcher is looked for a plugin, the
    /// tracker's own bound on a climb: a process table is not collected in an
    /// instant, and a climb without end would follow a stranger's ancestry.
    static let pluginClimbLimit = 16

    /// The plugin of Claude Code a file belongs to, from where Claude Code keeps
    /// what it installs: `<configuration>/plugins/cache/<marketplace>/<plugin>/
    /// <version>/…`, the configuration being `~/.claude` or one of the owner's
    /// logins beside it, `~/.claude-auth-1`. Nothing for any other path — a
    /// directory merely called `plugins/cache` is not Claude's.
    static func claudePlugin(at path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let plugins = parts.indices.dropFirst().first(where: {
                  parts[$0] == "plugins"
                      && (parts[$0 - 1] == ".claude" || parts[$0 - 1].hasPrefix(".claude-"))
              }),
              parts.count > plugins + 4,
              parts[plugins + 1] == "cache" else { return nil }
        return String(parts[plugins + 3])
    }

    /// The session each session came out of — the word on its row and whose it
    /// is — keyed by the root of the one that came out of it.
    ///
    /// The climb that found the parent answers with an identifier, because that
    /// is the machine's answer and the only one a process table can give. The
    /// word the owner reads lives on the parent's own row, so it is picked up
    /// here, where the list of rows is. A parent that is on no row — one whose
    /// hook said it had ended — names nothing rather than a guess. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    ///
    /// The identifier comes with the word because the two answer different
    /// questions: the word is what the card says, and the identifier is how the
    /// panel finds the parent's row to stand its children beside. Two sessions
    /// of one project wear one word, so the word cannot do that job. See
    /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
    static func parentSessions(
        of sessions: [TrackedAgentSession]
    ) -> [ProcessIdentity: (id: String, name: String)] {
        let rows = Dictionary(
            sessions.map { ($0.id, (id: $0.id, name: $0.rowName)) },
            uniquingKeysWith: { first, _ in first }
        )
        return sessions.reduce(into: [:]) { parents, session in
            guard let parent = session.parentSessionID,
                  let row = rows[parent] else { return }
            parents[session.rootIdentity] = row
        }
    }

    /// An argument that is a path to a file rather than a flag or a program
    /// written out in one string. Absolute only: a relative path is read against
    /// a working directory the owner is not looking at.
    static func pathArgument(_ argument: String) -> String? {
        guard argument.hasPrefix("/"),
              argument.utf8.count <= 1024,
              !argument.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }) else {
            return nil
        }
        return argument
    }

    /// How long the list is when nobody says.
    ///
    /// The owner's own default, named here so a case that does not care about
    /// the choice need not make one. Why that number is what it is belongs to
    /// the choice itself — see `Settings.defaultCompactProcessRows`.
    static let topConsumerCount = Settings.defaultCompactProcessRows

    /// How many rows a cycle composes whatever length is asked for.
    ///
    /// The longest length the panel offers — `processRowChoices` in
    /// `lib/panel/blocks/consumers_block.dart`. A cycle composes this many and
    /// publishes the length the owner asked for, so his press of the length
    /// control is answered from what is already in hand instead of waiting for
    /// the next cycle. The rows he does not see cost one read of another
    /// process's arguments each, which is why the number is the longest choice
    /// rather than `Settings.maximumCompactProcessRows`. Twenty since the
    /// owner's switch of 2026-11-11, 5/7/10/15/20.
    static let readyConsumerCount = 20

    /// The busiest programs on the machine, ours and its own together.
    ///
    /// Deliberately not the rule's list: this one keeps agent trees in, because the
    /// question «who is eating the machine» knows nothing about which rule watches
    /// what, and an owner looking at a heavy build wants to see the build.
    static func topConsumers(
        processes: [ProcessSnapshot],
        measuredSystemProcesses: [(sample: SystemProcessSample, cores: CoreEquivalents)],
        systemProcesses: [SystemProcessSample],
        processorCount: Int,
        home: String,
        pinnedPrograms: [String] = [],
        count: Int = topConsumerCount,
        invocations: any EphemeralArgumentReading,
        membership: DescendantMembership = DescendantMembership(),
        sessionRoots: [ProcessIdentity: (id: String, name: String)] = [:],
        buildDaemons: [ProcessIdentity: BuildDaemonKind] = [:]
    ) -> ConsumerList {
        consumerComposition(
            processes: processes,
            measuredSystemProcesses: measuredSystemProcesses,
            systemProcesses: systemProcesses,
            processorCount: processorCount,
            home: home,
            pinnedPrograms: pinnedPrograms,
            count: count,
            invocations: invocations,
            membership: membership,
            sessionRoots: sessionRoots,
            buildDaemons: buildDaemons
        ).cut(to: count)
    }

    /// The same list, composed to a length and cuttable to any shorter one.
    ///
    /// A cycle composes once and the daemon keeps what it composed, so the length
    /// control in the panel is answered by a cut rather than by a measurement.
    /// Measuring again off-cycle is not an option: another user's processes are
    /// metered by difference, and taking that difference twice would consume the
    /// meter's memory of the first reading.
    static func consumerComposition(
        processes: [ProcessSnapshot],
        measuredSystemProcesses: [(sample: SystemProcessSample, cores: CoreEquivalents)],
        systemProcesses: [SystemProcessSample],
        processorCount: Int,
        home: String,
        pinnedPrograms: [String] = [],
        count: Int = topConsumerCount,
        invocations: any EphemeralArgumentReading,
        membership: DescendantMembership = DescendantMembership(),
        sessionRoots: [ProcessIdentity: (id: String, name: String)] = [:],
        adopters: ProcessAdopters? = nil,
        buildDaemons: [ProcessIdentity: BuildDaemonKind] = [:],
        sharedServers: Set<ProcessIdentity> = [],
        helperPID: Int32 = getpid()
    ) -> ConsumerComposition {
        // Our own processes are measured as a share of the machine and the
        // machine's own in cores; the list speaks cores, so the conversion happens
        // here rather than leaving two units in one column.
        var candidates = processes.map {
            ConsumerCandidate(
                process: $0,
                fallbackName: $0.basename,
                cpuCores: $0.cpuPercent.cores(processorCount: processorCount),
                origin: .owner,
                pid: $0.identity.pid,
                startedAt: Date(
                    timeIntervalSince1970: TimeInterval($0.identity.startTime) / 1_000_000
                ),
                residentBytes: $0.residentBytes,
                programPath: $0.resolvedExecutablePath,
                parentPID: $0.parentPID
            )
        }
        candidates += measuredSystemProcesses.map {
            // Nothing to refine for another user's process: its arguments are not
            // ours to read, and its path is already a whole name.
            ConsumerCandidate(
                process: nil,
                fallbackName: $0.sample.basename,
                cpuCores: $0.cores,
                origin: .system,
                pid: $0.sample.pid,
                startedAt: $0.sample.startedAt,
                residentBytes: $0.sample.residentBytes,
                programPath: $0.sample.programPath,
                parentPID: $0.sample.parentPID
            )
        }
        // Whoever started a row, looked up by pid across both tables. Built once
        // for the whole list rather than searched per row, and from every process
        // on the machine rather than from the candidates: a parent is rarely busy
        // enough to be a candidate itself.
        let ownByPID = Dictionary(
            processes.map { ($0.identity.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let systemNamesByPID = Dictionary(
            systemProcesses.map { ($0.pid, $0.basename) },
            uniquingKeysWith: { first, _ in first }
        )
        // Asked once per parent, not once per row: seven helpers of one browser
        // have one parent between them, and its arguments cost the same read every
        // time. The budget this keeps is the one the case below guards.
        var namedParents: [Int32: String?] = [:]
        func parentName(of pid: Int32) -> String? {
            if let known = namedParents[pid] { return known }
            let name = ownByPID[pid].map {
                Self.consumerName(of: $0, invocations: invocations)
            } ?? systemNamesByPID[pid]
            namedParents[pid] = name
            return name
        }
        func name(of candidate: ConsumerCandidate) -> String {
            candidate.process.map {
                Self.consumerName(of: $0, invocations: invocations)
            } ?? candidate.fallbackName
        }
        // A process a session claimed, that is no session itself, and that
        // an adopter has taken in (`ProcessAdopters`: launchd, or on Linux the
        // user's `systemd`): its parent died under it. Only our own can be —
        // see the claim below — and the root of a session is never one, whoever
        // its parent is.
        let adopters = adopters ?? ProcessAdopters(processes: processes)
        func isLetGo(_ process: ProcessSnapshot) -> Bool {
            adopters.adopted(process) && sessionRoots[process.identity] == nil
                && membership.sessionID(of: process.identity) != nil
        }
        // A build daemon is let go with the one that started it, too: Gradle
        // starts the Kotlin daemon as its child, and a later build may, which
        // no session claims (task 524).
        func isOrphan(_ candidate: ConsumerCandidate) -> Bool {
            guard let process = candidate.process else { return false }
            if isLetGo(process) { return true }
            guard buildDaemons[process.identity] != nil, sessionRoots[process.identity] == nil else {
                return false
            }
            var seen: Set<Int32> = [process.identity.pid]
            var above = process.parentPID
            while seen.insert(above).inserted, let ancestor = ownByPID[above] {
                if buildDaemons[ancestor.identity] != nil, isLetGo(ancestor) { return true }
                above = ancestor.parentPID
            }
            return false
        }
        func buildDaemon(_ candidate: ConsumerCandidate) -> BuildDaemonKind? {
            candidate.process.flatMap { buildDaemons[$0.identity] }
        }
        // The judge the stop itself goes by, so that the window offers no stop
        // it would be refused (task 535). Another user's process has no stop to
        // refuse: the helper cannot signal it.
        let stopRoles = StopRoles(
            helperPID: helperPID,
            sessionRoots: Set(sessionRoots.keys),
            sharedServers: sharedServers,
            adopters: adopters
        )
        func row(_ candidate: ConsumerCandidate, named name: String, pinned: Bool) -> TopConsumer {
            // Only our own processes can have been claimed: another user's tree is
            // not ours to walk, and nothing in it descends from an agent of ours.
            // The agent's own process is its session's before any claim: a session
            // started inside another is the outer one's descendant too, and its
            // process is still its own.
            let session: (id: String, name: String?)? = candidate.process.flatMap { process in
                if let root = sessionRoots[process.identity] { return (root.id, root.name) }
                return membership.sessionID(of: process.identity).map {
                    ($0, membership.label(of: $0))
                }
            }
            return TopConsumer(
                programName: name,
                cpuCores: candidate.cpuCores,
                origin: candidate.origin,
                pid: candidate.pid,
                startedAt: candidate.startedAt,
                residentBytes: candidate.residentBytes,
                programPath: candidate.programPath.map {
                    Self.homeRelative($0, home: home)
                },
                parentName: parentName(of: candidate.parentPID),
                pinned: pinned,
                sessionID: session?.id,
                sessionName: session?.name,
                orphaned: isOrphan(candidate),
                buildDaemon: buildDaemon(candidate),
                stopProtection: candidate.process.flatMap { stopRoles.role(of: $0).protection }
            )
        }
        let byLoad: (ConsumerCandidate, ConsumerCandidate) -> Bool = {
            $0.cpuCores == $1.cpuCores
                ? $0.fallbackName < $1.fallbackName
                : $0.cpuCores > $1.cpuCores
        }
        // The session a candidate came out of, as `row` will say it: only our
        // own processes can have one.
        func sessionID(of candidate: ConsumerCandidate) -> String? {
            candidate.process.flatMap { process in
                sessionRoots[process.identity]?.id ?? membership.sessionID(of: process.identity)
            }
        }
        // The processes of one program in one session are one row, `node ×3`,
        // gathered by what the panel gathers them by — `ConsumersBlock.rowKey`
        // in `lib/panel/blocks/consumers_block.dart`: the session, whether it is
        // an orphan, which build daemon it is, and the name. A process no
        // session claimed is a row of its own, and is named only once it has a
        // place: two `node` of nobody's may be two programs, and the name costs
        // a read.
        //
        // The rows stand by what their processes hold together and are cut by
        // rows, so a list of seven is seven rows however many processes they
        // gather — the owner's word of 2026-11-06, «если мы склеиваем только из
        // тех 10, которые нам присылает helper, значит пропускаем те, что он
        // не присылает. и показывать всегда 10 рядов».
        typealias Gathered = [(candidate: ConsumerCandidate, name: String?)]
        func gathered(
            _ group: [ConsumerCandidate],
            named known: [Int32: String] = [:]
        ) -> [Gathered] {
            var rows: [Gathered] = []
            var places: [String: Int] = [:]
            for candidate in group.sorted(by: byLoad) {
                guard let session = sessionID(of: candidate) else {
                    rows.append([(candidate, known[candidate.pid])])
                    continue
                }
                let name = known[candidate.pid] ?? name(of: candidate)
                let key = [
                    session, isOrphan(candidate) ? "orphan" : "",
                    buildDaemon(candidate)?.wireName ?? "", name,
                ].joined(separator: "\u{0}")
                if let place = places[key] {
                    rows[place].append((candidate, name))
                } else {
                    places[key] = rows.count
                    rows.append([(candidate, name)])
                }
            }
            // Rows holding the same stand as their busiest processes do.
            let load = rows.map { row in
                row.reduce(0) { $0 + $1.candidate.cpuCores.cores }
            }
            return rows.indices
                .sorted { load[$0] == load[$1] ? $0 < $1 : load[$0] > load[$1] }
                .map { rows[$0] }
        }
        func rows(_ gathered: some Sequence<Gathered>, pinned: Bool) -> [[TopConsumer]] {
            gathered.map { members in
                members.map {
                    row($0.candidate, named: $0.name ?? name(of: $0.candidate), pinned: pinned)
                }
            }
        }
        // Orphans are their own group under the busy rows, idle ones too: an
        // orphan holding nothing is the one the busy list never showed, and it
        // is still nobody's. Out of the busy rows, so that one is not two rows.
        // All of them, whatever the length: «сирот надо показать всех». The
        // build daemons among them come first, under a line of their own in
        // the window: other builds still come to those (`buildDaemon`).
        let orphans = candidates.filter(isOrphan)
        func strayRows(_ strays: [ConsumerCandidate], named names: [Int32: String] = [:]) -> [[TopConsumer]] {
            rows(gathered(strays.filter { buildDaemon($0) != nil }, named: names), pinned: false)
                + rows(gathered(strays.filter { buildDaemon($0) == nil }, named: names), pinned: false)
        }
        let busy = candidates.filter { $0.cpuCores.cores > 0 && !isOrphan($0) }
        let pinnedNames = Set(pinnedPrograms)
        guard !pinnedNames.isEmpty else {
            // Named only once the row has a place in the list: the good name costs
            // a read of the process arguments, and the machine has six hundred
            // processes to the list's five. The parent of a row that made it is
            // named the same way and on the same terms.
            return ConsumerComposition(
                pinnedRows: [],
                plainRows: rows(gathered(busy).prefix(count), pinned: false),
                orphanRows: strayRows(orphans),
                notRunning: [],
                pinnedTotal: 0
            )
        }
        // With a pin, every process has to be named: a pinned name is looked for
        // wherever it stands, and it stands nowhere in particular. Measured on
        // 2026-09-06 — 897 processes, 7-9 ms — which is why this is affordable at
        // all, and why it is paid only by an owner who has pinned something.
        //
        // Not filtered by load, unlike the list itself: a pinned program holding
        // nothing is exactly the case the pin exists for, and dropping it here
        // would report it as not running.
        let names = Dictionary(
            candidates.map { ($0.pid, name(of: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        func isPinned(_ candidate: ConsumerCandidate) -> Bool {
            names[candidate.pid].map(pinnedNames.contains) ?? false
        }
        // A pinned orphan stays with the pins, where the owner asked to see it,
        // and says there that it is one.
        let pinnedByLoad = gathered(candidates.filter(isPinned), named: names)
        let rest = gathered(busy.filter { !isPinned($0) }, named: names)
        return ConsumerComposition(
            pinnedRows: rows(pinnedByLoad.prefix(count), pinned: true),
            plainRows: rows(rest.prefix(count), pinned: false),
            orphanRows: strayRows(orphans.filter { !isPinned($0) }, named: names),
            notRunning: pinnedPrograms.filter { pinned in
                !names.values.contains(pinned)
            },
            pinnedTotal: pinnedByLoad.count
        )
    }

    /// The rows of the processes block and what became of the pins that are not
    /// rows. Together because they are one composition: which pin is missing and
    /// how many were left out can only be said by whoever chose the rows.
    struct ConsumerList {
        let rows: [TopConsumer]
        let pinned: PinnedPrograms
    }

    /// A composed list that has not been cut to a length yet.
    ///
    /// A row here is the processes the panel draws as one — `node ×3` — the
    /// busiest first, and the length counts rows, not processes.
    ///
    /// The three groups are kept apart because the length applies to two of
    /// them: a list of five is up to five pinned rows and up to five busy ones,
    /// so cutting them together would drop a pinned row the owner asked to keep
    /// in sight. The orphans are all there whatever the length: the group is
    /// there to show them, the build daemons among them first. How many pinned
    /// rows there are at all is carried as a number rather than derived from
    /// the rows, because a pin can be running and still be too quiet to have
    /// become a row.
    struct ConsumerComposition {
        let pinnedRows: [[TopConsumer]]
        let plainRows: [[TopConsumer]]
        let orphanRows: [[TopConsumer]]
        let notRunning: [String]
        let pinnedTotal: Int

        /// A length is a cut, not a measurement: every row here was measured by
        /// the cycle that composed it, and a shorter list is the same rows with
        /// fewer of them.
        func cut(to count: Int) -> ConsumerList {
            ConsumerList(
                rows: (Array(pinnedRows.prefix(count)) + Array(plainRows.prefix(count)) + orphanRows)
                    .flatMap { $0 },
                pinned: PinnedPrograms(
                    notRunning: notRunning,
                    hidden: pinnedTotal - min(count, pinnedTotal)
                )
            )
        }
    }

    struct ConsumerCandidate {
        let process: ProcessSnapshot?
        let fallbackName: String
        let cpuCores: CoreEquivalents
        let origin: ProcessOrigin
        let pid: Int32
        let startedAt: Date
        let residentBytes: UInt64
        let programPath: String?
        let parentPID: Int32
    }

    /// The checkout [folder] is a worktree of, as the owner would write it,
    /// and nothing when the folder is its own project. See `GitProject`.
    func project(of folder: String, home: String) -> String? {
        let project = gitProjects.project(of: folder)
        return project == folder ? nil : Self.homeRelative(project, home: home)
    }

    /// The path as the owner would write it, with his home as `~`.
    ///
    /// Folded before the path leaves this process, so the user name is not on the
    /// wire at all. A path outside the home is sent as it stands: `~` there would
    /// be a lie, and `/opt/homebrew/var` is not a secret.
    static func homeRelative(_ path: String, home: String) -> String {
        let root = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !root.isEmpty, root != "/" else { return path }
        if path == root { return "~" }
        guard path.hasPrefix(root + "/") else { return path }
        return "~" + path.dropFirst(root.count)
    }

    /// What to call a process in the list the owner reads to find out who is
    /// eating his machine.
    ///
    /// `argv[0]` first, because the kernel's own name is not always a name: Claude
    /// Code executes `~/.local/share/claude/versions/2.1.259`, so both the kernel
    /// name and the path say «2.1.259», and the owner saw two version numbers
    /// sitting between Finder and WindowServer. What it was *started* as says
    /// `claude`. The same read fixes the other half: the kernel truncates its name
    /// at thirty-one characters, which turned a helper of his editor into
    /// «Antigravity IDE Helper (Rendere».
    static func consumerName(
        of process: ProcessSnapshot,
        invocations: any EphemeralArgumentReading
    ) -> String {
        if let invocation = try? invocations.arguments(of: process.identity).invocation,
           let named = Self.programName(startedAs: invocation) {
            return named
        }
        if let path = process.resolvedExecutablePath {
            // Off the string, not `URL(fileURLWithPath:)`, which asks the disk
            // whether the path is a folder: see `SystemProcessSample.basename`.
            let name = (path as NSString).lastPathComponent
            if !name.isEmpty { return name }
        }
        return process.basename
    }

    static func programName(startedAs invocation: String) -> String? {
        guard !invocation.isEmpty else { return nil }
        var name = (invocation as NSString).lastPathComponent
        // A login shell is started as `-zsh`: the dash is the shell's own signal
        // to itself, not part of what the program is called.
        if name.hasPrefix("-") { name.removeFirst() }
        guard !name.isEmpty, name != "/", name != "." else { return nil }
        return name
    }

    /// The stamp of every hook configuration the helper knows of: the usual
    /// ones and the folders of settings of their own.
    var hookStamp: String {
        HookConfigurationEditor.stamp(dependencies.hookEditor.configurationStamp(), with: agentFolders.present)
    }

    /// The folder of settings of its own a session runs with, by the job's
    /// word where it runs one.
    static func settingsFolder(
        of session: TrackedAgentSession, runningJob job: String?, in jobs: any ClaudeJobReading
    ) -> String? {
        session.vendor == .codex
            ? session.codexHome : login(of: session, runningJob: job, in: jobs).configDirectory
    }

    /// A bundle rebuilt or updated under a running helper carries a bridge the
    /// published one is not, and the helper that would mend it at its start
    /// has not started. By the owner's word of 2026-10-08 this one does:
    /// the notification about a repair used to arrive in exactly that minute.
    ///
    /// The mending rides the task every hook route already waits for, so a
    /// question asked while the file settles is answered after it, with the
    /// bridge in place.
    func noticeBridgeSource() async {
        guard let watched = bridgeSource, let foundation else { return }
        let stamp = BridgeSourceStamp(at: watched.url)
        guard stamp != watched.stamp else { return }
        bridgeSource = (watched.url, stamp)
        // A bundle taken away has nothing to publish.
        guard stamp != nil else { return }
        let previous = initialHookSetup
        initialHookSetup = InitialHookSetup.mendWhenSettled(
            source: watched.url,
            after: previous,
            settle: dependencies.bridgeSettleDelay,
            manager: foundation.hookManager,
            folders: agentFolders,
            logger: foundation.logger
        )
    }

    /// The window's `cmux events` that outlived it, stopped from the same
    /// snapshot the cycle reads. The reader and the sender are the ones the
    /// cycle and the stops use, so a case that invents processes signals none
    /// of the machine's.
    func reapOrphans(_ processes: [ProcessSnapshot]) {
        var reaper = orphanReaper ?? OrphanReaper(
            arguments: dependencies.processInvocations,
            signals: dependencies.stopSignals,
            clock: dependencies.monotonicClock
        )
        reaper.reap(processes, journal: foundation?.logger)
        orphanReaper = reaper
    }

    /// The pool for the rule, with its biggest holder once the pool is high
    /// enough for the name to matter. `processes` is `nil` on a cycle whose
    /// scan failed: the pool is still judged, and simply not named.
    func ptyPoolInput(_ pool: PtyPool?, processes: [ProcessSnapshot]?) -> PtyPoolRuleInput? {
        guard let pool else { return nil }
        guard let processes,
              DefaultRules.ptyPoolNamesHolders(pool, at: ruleSettings.grade(of: DefaultRules.ptyPoolLow)) else {
            return PtyPoolRuleInput(pool: pool, holders: nil)
        }
        var census = ptyHolderCensus ?? PtyHolderCensus(
            openFiles: dependencies.openFiles,
            clock: dependencies.monotonicClock
        )
        let holders = census.top(of: processes)
        ptyHolderCensus = census
        return PtyPoolRuleInput(pool: pool, holders: holders)
    }

    func sampleOnce() async {
        // Monitoring on or off: the status line speaks either way.
        defer { saveSessionContext() }
        // Nothing is watched with monitoring off, and nothing measured of
        // heavy runs stays on the screen (task 150).
        if !shared.settings().monitoringEnabled, loadRunsShown != nil || !loadRunWatch.book.isEmpty {
            clearLoadRuns()
            if let current = shared.snapshot() { await publish(current) }
        }
        guard shared.settings().monitoringEnabled,
              let sessions,
              store != nil else { return }
        let began = ContinuousClock.now
        // The actor is held from the start to the wait for `ps` and from
        // there to the supervisor: the two stretches together, less the scan
        // of the processes, which runs off it.
        var held: Duration?
        var steps = CycleSteps(began: began)
        defer {
            noteIfSlowCycle(took: ContinuousClock.now - began, held: held, steps: steps.durations)
        }
        // Both of these read the clocks and the registry, and both must happen
        // once per cycle whatever the cycle goes on to do: the gap is measured
        // from the previous cycle, and a cycle that skipped the measurement would
        // hand the next one a stretch of time nobody can account for.
        let gap = sleepGapSinceLastCycle()
        recordHoldEffectIfItDisagrees()
        let rawHost: HostSample
        do {
            rawHost = try dependencies.hostSample()
        } catch {
            logFailure(component: "sampling", operation: "host", error: error)
            return
        }
        // One reading belongs to one sample. The rule and both process-scan paths
        // consume this stamped fact instead of asking the monitor independently.
        let host = rawHost.withNameService(dependencies.nameService.hasNameService())
        steps.mark("host_ms")
        let pool = dependencies.ptyPool()
        steps.mark("pty_pool_ms")
        // Every process of the owner through `libproc`, off the actor: on
        // 2026-11-04 it took four to eight seconds a cycle on a loaded machine
        // while every route waited behind it. Routes come in meanwhile.
        let processes: [ProcessSnapshot]
        let scanBegan = ContinuousClock.now
        let scanned = await Task.detached { [provider = processProvider] in
            Result { try provider.snapshot() }
        }.value
        let scanTook = ContinuousClock.now - scanBegan
        do {
            processes = limitsProbe().leavingOwn(try scanned.get())
            steps.mark("processes_ms")
        } catch {
            logFailure(component: "sampling", operation: "process_scan", error: error)
            await acceptHostWithoutProcessReconciliation(
                host,
                ptyPool: ptyPoolInput(pool, processes: nil),
                sleepGap: gap
            )
            return
        }
        // A child process and up to five seconds: it runs beside the cycle,
        // and the cycle waits for it only where its answer is needed. On
        // 2026-11-04 it overran twice on a starved processor while every
        // route waited behind the cycle. Its output is parsed here too: on the
        // actor, the parse, dates most of all, held it two seconds of every
        // thirty under a load of thirty, measured 2026-11-18.
        let systemProcessRead = Task.detached { [listing = dependencies.systemProcesses] in
            Result { try listing.samples() }
        }
        let jobsRead = readClaudeJobs()
        reapOrphans(processes)
        await tellWaits(to: sessions, at: host.capturedAt)
        let delta = sessions.reconcile(processes: processes, events: [], now: host.capturedAt)
        keepSeenWaits()
        settleSessionTurns(delta)
        for session in delta.started + delta.updated {
            enqueueSessionRecord(session, endedAt: nil)
        }
        for session in delta.ended {
            enqueueSessionRecord(session, endedAt: host.capturedAt)
        }
        // Worked out before the registry hears the new ids: the old ones —
        // Claude Code's and the threads of Codex windows alike — stay live
        // there until the leases and the tracker follow them, below.
        let conversationMoves = claudeConversationMoves(of: delta.sessions, jobs: delta.jobs, now: host.capturedAt)
        let threadMoves = codexThreadMoves(of: delta.sessions, shape: delta.treeShape)
        // The registry hears the new ids at once; the Claude Code sessions
        // whose processes went stay live in it while the jobs are read.
        sessionRegistry.replace(
            with: delta.sessions, shape: delta.treeShape, seen: Set(processes.map(\.identity)),
            goingOn: Dictionary(
                (conversationMoves + threadMoves).map { ($0.from, $0.to) },
                uniquingKeysWith: { first, _ in first }),
            settling: true
        )
        let jobs = await jobsRead.value
        let unloaded = unloadedJobs(beside: delta, jobs: jobs)
        // A job unloaded before a cycle saw the id its process went on under
        // (`/clear`): its grey row names the new id first, and what the old
        // one held goes to it as the row's own move would have taken it
        // (finding 6 of the review of task 277). The old id stays live in
        // the registry till then, as a row's own move keeps it.
        let unloadedMoves = claudeRowConversations.moves(
            ofUnloaded: unloaded.map { .init(job: $0.job.id, conversation: $0.job.sessionID) }, now: host.capturedAt)
        readOwnByOrigin()
        let ownKeys = ownSessionKeys()
        sessionRegistry.settle(
            goingOn: Dictionary(unloadedMoves.map { ($0.from, $0.to) }, uniquingKeysWith: { first, _ in first }),
            // Asleep from now on, before the snapshot names their grey rows:
            // a holder unloaded this cycle is no process and no grey row
            // till then, and its task is not another's meanwhile (task 277).
            asleep: Set(unloaded.filter { ownKeys.contains(.job($0.job.id)) }.compactMap(\.job.sessionID))
        )
        await trackerState.afterRegistryReplace?()
        await borrowConversations(of: unloaded.map(\.job))
        let unloadedThreads = await unloadedCodexThreads(beside: delta)
        await settleTheSleepers(
            delta, jobs: jobs, asleep: unloaded.map(\.job), threads: unloadedThreads.map(\.thread), own: ownKeys)
        // A conversation with no process is a row like any other for a silence
        // and a place, a job of Claude Code and a thread of codex alike.
        let unloadedRows = unloaded.map { (id: $0.id, conversation: $0.job.sessionID) }
            + unloadedThreads.map { (id: $0.id, conversation: Optional($0.thread.id)) }
        let unsettled = delta.unsettledRows
        handTheSilencesToTheirConversations(
            delta.sessions, unloaded: unloadedRows, viewed: delta.viewedConversations,
            resumed: delta.resumedThreads, unsettled: unsettled
        )
        watchAgainWhatIsWorkingAgain(
            delta.sessions,
            stopping: sessions.sessionsStopping,
            heldForTheGuard: sessions.sessionsHeldForTheGuard,
            backAtWork: sessions.sessionsBackAtWork,
            unloaded: Set(unloadedRows.map(\.id)).union(unsettled)
        )
        forgetTheSectionsOfWhatIsGone(
            delta.sessions, unloaded: unloadedRows, viewed: delta.viewedConversations,
            unsettled: unsettled
        )
        rememberTheConversationsOfTheRows(delta.sessions, unloaded: unloadedRows)
        await handTheLeasesToTheirNewSessions(
            conversationMoves + unloadedMoves, threadMoves: threadMoves, sessions: delta.sessions, processes: processes,
            projects: Set(unloaded.compactMap { grey in
                unloadedMoves.contains { $0.to == grey.job.sessionID } ? trackerProjectOfTheFolder(grey.job.cwd) : nil
            }))
        // Only now are the old ids no longer live: what they held has gone
        // with their processes to the new ones.
        sessionRegistry.handedOn(Set((conversationMoves + unloadedMoves + threadMoves).map(\.from)))
        await settleTheDeviceLeases()
        noteHeldTasks(of: (conversationMoves + unloadedMoves).map { .session(vendor: .claude, sessionID: $0.to) }
            + threadMoves.map { .session(vendor: .codex, sessionID: $0.to) })
        ensureStopCoordinator()
        // The tracker's shape, so the load, the process count and every rule
        // below see the same trees it inferred its states from.
        let tree = ProcessTreeBuilder(processes: processes, shape: delta.treeShape)
        deviceLeaseState.set(sessionsWithoutLeaseTools: Self.sessionsWithoutLeaseTools(
            delta.sessions, processes: processes, tree: tree))
        readCodexLeaseTools()
        var aggregatesBySession: [String: ProcessTreeAggregate] = [:]
        let agentSamples = delta.sessions.compactMap { session -> AgentSample? in
            guard let aggregate = tree.aggregate(root: session.rootIdentity) else { return nil }
            aggregatesBySession[session.id] = aggregate
            return AgentSample(
                sessionID: session.id,
                capturedAt: host.capturedAt,
                cpuPercent: aggregate.totalCPUPercent,
                memoryBytes: aggregate.totalResidentBytes
            )
        }
        let descendants = Self.descendantRuleInputs(
            processes: processes,
            sessions: delta.sessions,
            aggregatesBySession: aggregatesBySession,
            membership: &descendantMembership,
            processorCount: processProvider.processorCount,
            observedAt: host.capturedAt,
            sharedServers: delta.treeShape.detached,
            floor: descendantFloor
        )
        let agentRuleInputs = delta.sessions.compactMap { session -> AgentRuleInput? in
            guard let aggregate = aggregatesBySession[session.id] else { return nil }
            return AgentRuleInput(
                targetIdentity: session.id,
                cpuCores: Self.coresLeftToTheAgent(
                    of: aggregate,
                    judgedOnTheirOwn: descendants,
                    processorCount: processProvider.processorCount
                ),
                identicalDescendantCount: max((aggregate.executableHistogram.values.max() ?? 1) - 1, 0),
                observedAt: host.capturedAt,
                hookProgress: session.lastHookEventAt.map {
                    HookProgressEvidence(
                        lastProgressAt: $0,
                        observedAt: host.capturedAt
                    )
                },
                sessionName: session.rowName
            )
        }
        // Another user's processes are invisible to `libproc`, and a failed call is
        // not a reason to stop judging the ones we can see.
        var systemProcesses: [SystemProcessSample] = []
        var systemProcessesVisible = true
        steps.mark("reconcile_ms")
        let heldBeforePs = ContinuousClock.now - began - scanTook
        let listed = await systemProcessRead.value
        steps.mark("system_processes_ms")
        let resumed = ContinuousClock.now
        do {
            systemProcesses = try listed.get()
        } catch {
            systemProcessesVisible = false
            logFailure(component: "sampling", operation: "system_process_scan", error: error)
        }
        // Measured once and read twice: the rule's input and the panel's list are two
        // readings of the same cycle, and taking the difference twice would consume
        // the meter's memory of the first.
        let measuredSystemProcesses = systemProcessCPU.cores(
            of: systemProcesses.filter { $0.uid != getuid() },
            at: host.capturedAt,
            processorCount: processProvider.processorCount
        )
        let stuckCandidates = Self.stuckProcessRuleInputs(
            processes: processes,
            sessionRoots: Set(delta.sessions.map(\.rootIdentity)),
            membership: descendantMembership,
            measuredSystemProcesses: measuredSystemProcesses,
            processorCount: processProvider.processorCount,
            observedAt: host.capturedAt,
            floor: stuckProcessFloor
        )
        pendingAgentSamples.append(contentsOf: agentSamples)
        if pendingAgentSamples.count > 360 {
            pendingAgentSamples.removeFirst(pendingAgentSamples.count - 360)
        }
        hasCountedAgents = true
        applySleep(activeAgentCount: delta.sessions.count)
        let windows = ruleWindows.windows(
            host: host,
            processIdentities: processes.map(\.identity)
        )
        let measured = stamped(host)
        held = heldBeforePs + (ContinuousClock.now - resumed)
        // Only the owner's sessions are named on Linux: what the rules say
        // leaves the helper as it is said (task 109).
        let mayName = sessionsRulesMayName(
            referenced: Set(delta.sessions.map(\.id)).union(descendants.map(\.sessionID)))
        let limits = stepLimitCalls(at: host.capturedAt)
        await supervisor.accept(
            sample: measured,
            ruleInput: RuleInput(
                host: host,
                swapGrowthBytesInLastFiveMinutes: windows.swapGrowthBytesInLastFiveMinutes,
                swapGrowthSince: windows.swapGrowthSince,
                newProcessCountInLastTwoMinutes: windows.newProcessCountInLastTwoMinutes,
                newProcessesSince: windows.newProcessesSince,
                agents: agentRuleInputs.map { $0.named(by: mayName) },
                descendants: descendants.map { $0.named(by: mayName) },
                stuckCandidates: stuckCandidates,
                lidHold: lastLidHold,
                hasNameService: host.hasNameService,
                ptyPool: ptyPoolInput(pool, processes: processes),
                sleepGap: gap,
                helperStall: pendingHelperStall,
                lowPowerMode: dependencies.lowPowerMode(),
                limits: limits,
                monotonicTime: dependencies.monotonicClock(),
                sensitivities: shared.settings().ruleSensitivities,
                numbers: ruleSettings.numbers
            )
        )
        await tellTelegramOfLimits()
        pendingHelperStall = nil
        // The rules have looked. Whatever the charger did before this is theirs
        // now, and the next attach is a new one.
        wallPowerAttachPending = false
        schedulePersistenceDrain()
        scheduleRuleDrain()
        // Where each session works, from the process rather than the tracker: the
        // whole path is a live fact like the load, and the tracker keeps what the
        // database keeps — the last component and nothing more.
        let rootDirectories = Dictionary(
            processes.compactMap { process in
                process.cwd.map { (process.identity, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        // What each session's process runs, for the version its path names.
        let executables = Dictionary(
            processes.compactMap { process in
                process.resolvedExecutablePath.map { (process.identity, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let launchers = Self.launchers(
            of: delta.sessions,
            among: processes,
            home: home,
            invocations: dependencies.processInvocations
        )
        let parentSessions = Self.parentSessions(of: delta.sessions)
        // The owner's own sessions alone: what a program or another session
        // starts runs with the folder it was given.
        for session in delta.sessions
        where session.origin == .owner && session.parentSessionID == nil
            && parentSessions[session.rootIdentity] == nil {
            if let folder = Self.settingsFolder(
                of: session, runningJob: delta.jobs[session.id], in: dependencies.claudeJobs) {
                agentFolders.note(folder, of: session.vendor)
            }
        }
        let sessionRoots = Dictionary(
            delta.sessions.map { ($0.rootIdentity, (id: $0.id, name: $0.rowName)) },
            uniquingKeysWith: { first, _ in first }
        )
        let commandLines = dependencies.commandLines
        let buildDaemons = buildDaemonReadings.daemons(
            among: processes, commandLine: { commandLines.commandLine(of: $0) })
        // Composed with rows in hand beyond the ones published: the owner's press
        // of the length control is then a cut of this rather than a wait for the
        // cycle after it. See `readyConsumerCount`. And the measurement is kept
        // ready to be composed again, so that his press of a pin is answered the
        // same way — see `republishPins()`.
        let composeConsumers = {
            [
                systemProcesses,
                descendantMembership,
                sessionRoots,
                buildDaemons,
                sharedServers = delta.treeShape.detached,
                processorCount = processProvider.processorCount,
                invocations = dependencies.processInvocations
            ] (settings: Settings) in
            Self.consumerComposition(
                processes: processes,
                measuredSystemProcesses: measuredSystemProcesses,
                systemProcesses: systemProcesses,
                processorCount: processorCount,
                home: home,
                pinnedPrograms: settings.pinnedPrograms,
                count: max(settings.compactProcessRows, Self.readyConsumerCount),
                invocations: invocations,
                membership: descendantMembership,
                sessionRoots: sessionRoots,
                buildDaemons: buildDaemons,
                sharedServers: sharedServers
            )
        }
        let composition = composeConsumers(shared.settings())
        consumerComposer = composeConsumers
        lastConsumerComposition = composition
        // Before the snapshot: keeping the list may write the settings it
        // carries. The window reads a list of 256 as cut (`Snapshot.agentLimit`)
        // and takes nobody missing from it for gone.
        // A Codex row's conversation is the thread a window shows, when it
        // shows one; every other row's is the session its agent names. A
        // window on a thread nothing names yet, after `/new`, shows that
        // thread when the helper knows it, and none when it does not —
        // never the one it left, whose hooks it may still be bound to
        // (task 308).
        func conversation(of session: TrackedAgentSession) -> String? {
            if delta.rowsOnUnknownThreads.contains(session.id) { return delta.unnamedThreads[session.id] }
            return delta.threads[session.id]?.id ?? delta.shownThreads[session.id] ?? session.agentSessionID
        }
        // What the files of a conversation are read by: a thread nothing
        // names yet has none, and a reader asked about it now would not look
        // again for its 30 seconds once codex writes it down (task 308).
        func writtenConversation(of session: TrackedAgentSession) -> String? {
            delta.rowsOnUnknownThreads.contains(session.id) ? nil : conversation(of: session)
        }
        // Where a row's summary and Conversation are found: by its session
        // and the thread its window shows, unless the window's hooks are
        // still bound to a thread it has left — then by the one it shows
        // alone, and the old thread's words stay off it (task 308).
        func spokenIDs(of session: TrackedAgentSession) -> [String?] {
            let shown = conversation(of: session)
            guard session.vendor == .codex,
                  session.agentSessionID?.lowercased() != shown?.lowercased()
            else { return [session.agentSessionID, delta.threads[session.id]?.id ?? delta.shownThreads[session.id]] }
            return [shown]
        }
        // The thread a Codex window still holds what it holds under, when it
        // is not the one it shows: until the cycle hands its leases and
        // tasks on (`CodexWindowThreads`). Not one another process names, nor
        // one with a row of its own: that one is not this row's to let go of.
        func previousThread(of session: TrackedAgentSession) -> String? {
            guard session.vendor == .codex, delta.threads[session.id] == nil,
                  let left = codexWindowThreads.remembered[session.rootIdentity] else { return nil }
            let key = left.lowercased()
            guard conversation(of: session)?.lowercased() != key,
                  !delta.sharedThreads.contains(key),
                  !delta.treeShape.rowByThread.keys.contains(where: { $0.lowercased() == key }),
                  delta.treeShape.rootByThread.allSatisfy({ $0.key.lowercased() != key || $0.value == session.rootIdentity })
            else { return nil }
            return left
        }
        // A turn the owner runs with `!` in codex calls no hook at all, and
        // its command waited for the session's next event: each cycle reads
        // it instead, before the rows take their conversations' marks. «в
        // codex !ls появляется только, когда после него я пишу обычный
        // промпт» (the owner, 2026-11-28). A file that has not grown is read
        // for nothing (`DarwinOwnerShellCommands`).
        // Nor does a turn an error ended: its error is read the same way
        // (`takeCodexTurnFailures`, the owner's task 228).
        // And the questions codex asked the owner while its turn goes on,
        // which call him (task 403): the next cycle's tracker reads their
        // moments and their first lines together, so the banner says the
        // question whose episode the row shows.
        var openQuestions: [String: [OpenQuestion]] = [:]
        // And those he may still answer, for the window (task 518).
        var openAsks: [String: [PendingCodexQuestion]] = [:]
        for session in delta.sessions.prefix(256) where session.vendor == .codex {
            guard let id = writtenConversation(of: session) else { continue }
            takeCodexTurnFailures(threadID: id, cwdBasename: session.cwdBasename)
            takeOwnerCommands(vendor: .codex, sessionID: id)
            openAsks[session.id] = sessionConversations.openAsks(sessionID: id)
            let open = openCodexQuestions(sessionID: id)
            guard !open.isEmpty else { continue }
            openQuestions[session.id] = open.map { (at: $0.at, words: Self.questionWords($0.text)) }
        }
        sessions.setOpenQuestions(openQuestions)
        // Nor does a text Claude Code wrote before a tool call reach its file
        // by the call's `PreToolUse`: it is written seconds after, and waited
        // for the tool to end. «я только сейчас увидел твои сообщения
        // в Беседе, а в консоли они появлись давно» (the owner's task 568,
        // 2026-12-26).
        for session in delta.sessions.prefix(256) where session.vendor == .claude {
            guard let id = session.agentSessionID else { continue }
            takeOwnerCommands(vendor: .claude, sessionID: id)
        }
        // Nor does a `/compact` Claude Code refused: its end is read the same
        // way (`takeCompactionEnds`, the review of task 318).
        for session in delta.sessions.prefix(256) where session.vendor == .claude {
            guard let since = session.compactingSince, let id = session.agentSessionID else { continue }
            takeCompactionEnds(
                sessionID: id, since: since, lastEventAt: session.lastHookEventAt,
                cwdBasename: session.cwdBasename
            )
        }
        codexRowsOnUnknownThreads = delta.rowsOnUnknownThreads
        conversationsTakenAt = delta.conversationsTakenAt
        await takeCodexTokenCounts(of: delta.sessions.prefix(256).compactMap { session in
            session.vendor == .codex ? writtenConversation(of: session) : nil
        })
        let conversationStarted = conversationStarts.starts(
            of: delta.sessions.prefix(256).compactMap { session in
                writtenConversation(of: session).map { (vendor: session.vendor, id: $0) }
            },
            now: measured.capturedAt
        )
        // Linux: a session the window started is his without a mark, and
        // the window, shown only his rows, would never see it to mark it
        // (`OwnSessionOrigin`, task 111).
        let fromWindow = Self.isLinux
            ? OwnSessionOrigin.fromWindow(
                roots: delta.sessions.prefix(256).map { (id: $0.id, root: $0.rootIdentity) },
                processes: processes, shape: delta.treeShape, window: dependencies.windowExecutable)
            : []
        let consoleQuestions = readConsoleQuestions(
            of: delta.sessions.prefix(256), jobs: delta.jobs, at: measured.capturedAt
        )
        let agentRows = ownershipMarked(delta.sessions.prefix(256).map {
                AgentSession(
                    id: $0.id,
                    vendor: $0.vendor,
                    state: $0.state.rawValue,
                    cwdBasename: $0.cwdBasename,
                    startedAt: $0.rootIdentity.startDate,
                    conversationStartedAt: conversation(of: $0).flatMap { conversationStarted[$0] },
                    conversationId: conversation(of: $0),
                    // A thread's own row is no process: where it works is
                    // the thread's.
                    pid: delta.threads[$0.id] == nil ? $0.rootIdentity.pid : nil,
                    cwd: (delta.threads[$0.id]?.cwd ?? rootDirectories[$0.rootIdentity]).map {
                        Self.homeRelative($0, home: home)
                    },
                    project: (delta.threads[$0.id]?.cwd ?? rootDirectories[$0.rootIdentity]).flatMap {
                        project(of: $0, home: home)
                    },
                    name: $0.name,
                    stateSource: $0.stateSource.rawValue,
                    lastHookEventAt: $0.lastHookEventAt,
                    cpuCores: aggregatesBySession[$0.id]?.totalCPUPercent
                        .cores(processorCount: processProvider.processorCount)
                        ?? CoreEquivalents(cores: 0),
                    memoryBytes: aggregatesBySession[$0.id]?.totalResidentBytes ?? 0,
                    processCount: aggregatesBySession[$0.id]?.identities.count ?? 0,
                    startedBy: $0.origin.rawValue,
                    waitingSince: $0.waitingSince,
                    workingSince: $0.workingSince,
                    backgroundSince: $0.backgroundSince,
                    stateSince: $0.stateSince,
                    askingSince: $0.askingSince,
                    jobHeldSince: $0.jobHeldSince,
                    // Only while the call stands: a session not calling says
                    // nothing here, the way a helper too old to call says nothing.
                    jobAsksOutLoud: $0.jobAsksOutLoud ? true : nil,
                    turnFailure: $0.turnFailure,
                    // The question while the row waits on it, for the
                    // Conversation: the socket's alone, never the disk's.
                    // With the answers the window may give while the guard
                    // holds it; the guard's own, asked again over a restart,
                    // while the file says it stands.
                    permissionAsk: PermissionAsk.shown(
                        held: $0.permissionAsk,
                        pending: permissionDesk.question(vendor: $0.vendor, ids: [$0.agentSessionID]),
                        askingSince: $0.askingSince
                    ),
                    compactingSince: $0.compactingSince,
                    agentCompactingSince: $0.agentCompactingSince,
                    lastCompaction: $0.lastCompaction,
                    attention: $0.attention?.rawValue,
                    askedMidTurnSince: $0.askedMidTurnSince,
                    askedMidTurnText: $0.askedMidTurnText,
                    model: $0.model,
                    modelSource: $0.modelSource?.rawValue,
                    accountSlot: Self.login(of: $0, runningJob: delta.jobs[$0.id], in: dependencies.claudeJobs)
                        .accountSlot,
                    cliVersion: cliVersions.version(of: $0.rootIdentity, executable: executables[$0.rootIdentity]),
                    parentName: launchers[$0.rootIdentity]?.name,
                    parentPath: launchers[$0.rootIdentity]?.path,
                    parentPlugin: launchers[$0.rootIdentity]?.plugin,
                    parentSessionName: parentSessions[$0.rootIdentity]?.name,
                    parentSessionId: parentSessions[$0.rootIdentity]?.id,
                    tty: $0.tty,
                    ttyLeader: $0.ttyLeader,
                    ancestorTty: $0.ancestorTTY,
                    jobId: delta.jobs[$0.id],
                    forgottenName: delta.jobs[$0.id]
                        .flatMap(dependencies.claudeJobs.job(id:))
                        .flatMap(dependencies.claudeJobs.forgottenName(of:)),
                    // For the card of the row, the owner's word of 2026-11-06:
                    // «в карточке сделай полное описание».
                    jobDetail: delta.jobs[$0.id]
                        .flatMap(dependencies.claudeJobs.job(id:))?.detail,
                    // A Codex row goes by its process's session and by the
                    // thread a window shows, and either may be the one the
                    // thread said its summary as.
                    summary: sessionSummaries.summary(vendor: $0.vendor, ids: spokenIDs(of: $0)),
                    // Found as the summary is.
                    conversation: sessionConversations.mark(vendor: $0.vendor, ids: spokenIDs(of: $0)),
                    picker: pickerDesk.picker(vendor: $0.vendor, ids: [$0.agentSessionID]),
                    consoleQuestions: consoleQuestions[$0.id],
                    codexQuestions: openAsks[$0.id],
                    threadId: delta.threads[$0.id]?.id ?? delta.shownThreads[$0.id],
                    previousThreadId: previousThread(of: $0),
                    waiting: $0.waiting
                )
}, at: measured.capturedAt, fromWindow: fromWindow)
        // Read before the snapshot is built, so nothing awaits between the
        // rows and their publication; in turn with the lease watches, and the
        // turn kept until published (`takeLeaseTurn()`).
        await watchLoadRuns(
            sessions: delta.sessions, rows: agentRows, processes: processes, shape: delta.treeShape,
            buildDaemons: buildDaemons, host: host)
        let (leaseBook, leaseJournal) = await takeLeaseTurn()
        defer { releaseLeaseTurn() }
        // The contexts as the book holds them now: a status line heard while
        // the cycle waited for its turn is newer than the rows built before.
        let heardRows = agentRows.map(withHeardContext)
        relistLeasablePhones(for: leaseBook)
        // Cut after the turn, not before it: a pin pressed while the cycle
        // waited recomposed `lastConsumerComposition` and published it, and a
        // list cut before the wait put the old pin back until the next cycle.
        // The owner's word of 2026-11-06: «я закрепил dartfm, потом открепил.
        // но закрепленные dartfm появились снова и какое-то время висели».
        let consumers = (lastConsumerComposition ?? composition)
            .cut(to: shared.settings().compactProcessRows)
        let greyRows = unloaded.map {
            let ownKeys = OwnSessionRule.keys(in: shared.settings().ownSessions)
            return UnloadedSession(
                id: $0.id,
                jobId: $0.job.id,
                conversationId: $0.job.sessionID,
                name: $0.job.name,
                cwd: Self.homeRelative($0.job.cwd, home: home),
                cwdBasename: URL(fileURLWithPath: $0.job.cwd).lastPathComponent,
                project: project(of: $0.job.cwd, home: home),
                jobState: $0.job.state,
                unloadedAt: $0.job.updatedAt,
                // What the conversation goes on with when it is brought
                // back, whichever spare takes it: see `login(of:runningJob:in:)`.
                accountSlot: $0.job.login.accountSlot,
                forgottenName: dependencies.claudeJobs.forgottenName(of: $0.job),
                cliVersion: $0.job.cliVersion,
                own: ownKeys.contains(.job($0.job.id)),
                // The conversation the job goes on with, as its row
                // will carry it once a process wakes it.
                conversation: sessionConversations.mark(vendor: .claude, ids: [$0.job.sessionID])
            ).with(endingOf: sessionSummaries.summary(vendor: .claude, ids: [$0.job.sessionID]))
        } + unloadedThreads.map {
            let facts = $0.thread.facts
            return UnloadedSession(
                id: $0.id,
                vendor: .codex,
                jobId: nil,
                threadId: $0.thread.id,
                name: dependencies.codexThreads.name(of: $0.thread.id),
                cwd: Self.homeRelative(facts.cwd, home: home),
                cwdBasename: (facts.cwd as NSString).lastPathComponent,
                project: project(of: facts.cwd, home: home),
                jobState: nil,
                unloadedAt: facts.updatedAt,
                own: ownSessionKeys().contains(.thread($0.thread.id)),
                conversation: sessionConversations.mark(vendor: .codex, ids: [$0.thread.id])
            ).with(endingOf: sessionSummaries.summary(vendor: .codex, ids: [$0.thread.id]))
        }
        let snapshot = Snapshot(
            capturedAt: measured.capturedAt,
            host: measured,
            agents: heardRows,
            incidents: incidentState.snapshot,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            topConsumers: consumers.rows,
            systemProcessesVisible: systemProcessesVisible,
            pinned: consumers.pinned,
            ownerTerminal: sessions.ownerTerminal,
            hookConfigurationStamp: hookStamp,
            unloadedSessions: greyRows,
            viewers: delta.viewers.prefix(256).map {
                ViewerSession(
                    id: $0.id,
                    vendor: $0.vendor,
                    name: $0.name,
                    pid: $0.rootIdentity.pid,
                    startedAt: $0.rootIdentity.startDate,
                    tty: $0.tty,
                    ttyLeader: $0.ttyLeader,
                    cwd: Self.homeRelative($0.cwd, home: home),
                    cwdBasename: URL(fileURLWithPath: $0.cwd).lastPathComponent,
                    inConversation: $0.inConversation,
                    stopped: $0.stopped,
                    accountSlot: $0.accountSlot
                )
            },
            deviceLeases: deviceLeaseEntries(leaseBook, rows: agentRows, unloaded: greyRows),
            deviceQueues: deviceQueueEntries(leaseBook, rows: agentRows, unloaded: greyRows),
            deviceLeaseJournal: deviceLeaseJournalEntries(leaseJournal, rows: agentRows),
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// The login a row signs in with: its process's own, and for a process that
    /// runs a background job, what the job saved laid over it.
    ///
    /// Claude Code 2.1.302 runs a job in a spare it started beforehand, under
    /// its supervisor, and the spare's environment is the supervisor's — of
    /// whichever window started it, or of none. Read from the process alone,
    /// `sprint_57 plan` said no login on 2026-10-17 and TT-2375 said `c2`;
    /// both jobs saved `c1`, and `/usage` in TT-2375 said `c1`.
    static func login(
        of session: TrackedAgentSession,
        runningJob job: String?,
        in jobs: any ClaudeJobReading
    ) -> ClaudeLogin {
        guard let saved = job.flatMap(jobs.job(id:))?.login else { return session.login }
        return session.login.overridden(by: saved)
    }

    /// Claude Code's jobs as their files say, read off this actor.
    func readClaudeJobs() -> Task<[ClaudeJob], Never> {
        Task.detached { [reader = dependencies.claudeJobs] in
            reader.jobIDs().compactMap(reader.job(id:))
        }
    }

    /// The jobs of Claude Code that no live process runs, with the ids their
    /// rows go by: `job-claude-<uid>-<job>`, held by the job, so that a place
    /// or a silence the owner gave the row outlives every process the
    /// conversation is given. See `UnloadedJobWatch`.
    ///
    /// [jobs] is the listing, read off this actor beside the cycle by
    /// `readClaudeJobs()`: a directory and a file a job, which every route
    /// waited behind on 2026-11-18.
    func unloadedJobs(
        beside delta: SessionDelta,
        jobs: [ClaudeJob]
    ) -> [(id: String, job: ClaudeJob)] {
        unloadedJobWatch.unloaded(
            jobs: jobs,
            named: delta.namedJobs,
            conversations: Set(delta.sessions.compactMap(\.agentSessionID)),
            ended: delta.jobsEnded
        )
        .prefix(256)
        .map { (id: "job-claude-\(getuid())-\($0.id)", job: $0) }
    }

    /// The conversations of sleeping jobs the book has none of, taken from
    /// Claude Code's transcripts, off this actor: their rows carry them, and
    /// so does the job's row once a process wakes it, till its first
    /// message goes into the book (`SessionConversationBook.borrow`). The
    /// book keeps a conversation three days, and most sleeping jobs are
    /// older: «да, бери старые из журнала claude code» (the owner,
    /// 2026-11-29).
    ///
    /// At most [borrowingTime] a cycle: a transcript read took up to 1.5 s
    /// on the owner's machine that day, and the fourteen sleeping jobs there
    /// 4 s at the first cycle, which the snapshot would have waited for. The
    /// rest are read at the next cycles; one read is checked again only when
    /// its transcript changed.
    func borrowConversations(of jobs: [ClaudeJob]) async {
        let book = sessionConversations
        await Task.detached { [reader = dependencies.claudeJobs] in
            let clock = ContinuousClock()
            let start = clock.now
            for job in jobs {
                guard clock.now - start < Self.borrowingTime else { break }
                guard let id = job.sessionID else { continue }
                book.borrow(vendor: .claude, sessionID: id) { reader.conversationSource(of: job) }
            }
        }.value
    }

    /// How long a cycle reads transcripts for ([borrowConversations]).
    static let borrowingTime: Duration = .milliseconds(300)

    /// The codex threads the panel showed as rows that no row carries now,
    /// with the ids their rows go by: `thread-codex-<uid>-<thread>`, held by
    /// the thread, as a job's row is held by the job. See
    /// `CodexThreadMemory`.
    func unloadedCodexThreads(
        beside delta: SessionDelta
    ) async -> [(id: String, thread: CodexThreadMemory.Unloaded)] {
        let codexRows = Set(delta.sessions.filter { $0.vendor == .codex }.map(\.id))
        let carried = Set(delta.threads.filter { codexRows.contains($0.key) }.map(\.value.id))
            .union(delta.shownThreads.filter { codexRows.contains($0.key) }.map(\.value))
        let reader = dependencies.codexThreads
        let asked = codexThreadMemory.ask(
            carried: carried,
            conversations: Set(delta.sessions.compactMap(\.agentSessionID)),
            now: dependencies.clock()
        )
        // Off this actor: the table lists `~/.codex` and opens a database.
        // Nothing else changes the memory, so the two halves meet as one.
        let candidates = asked.candidates
        let fresh = candidates.isEmpty
            ? nil
            : await Task.detached { reader.facts(of: candidates) }.value
        let settled = codexThreadMemory.settle(candidates, read: fresh)
        let (unloaded, changed) = (settled.unloaded, asked.changed || settled.changed)
        if changed, let base = foundation?.paths.baseDirectory {
            do {
                try codexThreadMemory.save(to: Self.codexThreadsURL(in: base))
            } catch {
                logFailure(component: "sampling", operation: "codex_threads", error: error)
            }
        }
        return unloaded.prefix(256).map { (id: "thread-codex-\(getuid())-\($0.id)", thread: $0) }
    }

    /// A session the owner stopped watching is watched again once it is working
    /// again. See `Settings.watchingAgain(sessionsAtWorkAgain:)` for why the
    /// choice belongs to the episode rather than to the session.
    ///
    /// This used to ask the other question — who has just left a wait — and that
    /// is an edge between two cycles, held in this process's memory. Three ways
    /// of missing it, all met on the owner's machine 2026-09-14: a session that
    /// idled as a held background job never entered a wait to leave; a session
    /// with no word of its own was only ever guessed at, and a guess never waits;
    /// and a helper restarted between the two cycles remembers nobody, so the
    /// transition happened to nothing. Six silences stood, one of them on the
    /// session he was talking to. Work is a state rather than an edge, so it can
    /// be seen whole in one cycle and survives a restart by not needing to be
    /// remembered.
    ///
    /// A session that is gone has left everything it will ever leave, and that is
    /// the second half of the same rule rather than a second rule. Without it a
    /// silence outlived what it silenced: the release only fired on a session the
    /// helper could still see, and it cannot see a dead one — so a session that
    /// died while waiting, or died while the helper itself was down, kept its
    /// name in the list for good. The owner's list carried one from 26 August.
    ///
    /// And the work has to be work the session went back to. One silenced while
    /// it was working is silenced for the stop that work ends in; released by the
    /// work already going on, it lasted one cycle, and the owner watched the row
    /// he had just muted come back lit (2026-09-27). Such a session waits in
    /// `silencedAtWork` until a cycle sees it anything but working — a stop
    /// still being confirmed included, which is what `stopping` names.
    ///
    /// Work a cycle did not see counts as well, when the hooks say there was
    /// some: a wait answered and the agent asking again, both between two
    /// cycles, is what `backAtWork` names, with the moment of the answer. A
    /// silence given after that moment is for the wait asked since, and the
    /// answer before it does not end it (the third codex review of
    /// 2026-12-03). One given before it is spent by it even when the row was
    /// drawn at work as it was given: a request held for its delay is drawn
    /// so, and the owner silenced the request he then answered.
    ///
    /// Nor is a stop held a second for the guard's word work the session
    /// went back to (`heldForTheGuard`): it is drawn at work, and a silence
    /// given at the stop before it is for that stop (the fourth codex review
    /// of 2026-12-03).
    func watchAgainWhatIsWorkingAgain(
        _ sessions: [TrackedAgentSession],
        stopping: Set<String> = [],
        heldForTheGuard: Set<String> = [],
        backAtWork: [String: Date] = [:],
        unloaded: Set<String> = []
    ) {
        let settings = shared.settings()
        let answeredSinceTheSilence = Set(backAtWork.filter { id, answeredAt in
            settings.mutedSince[id].map { answeredAt > $0 } ?? true
        }.keys)
        // Answered before the silence, though the screen still said the
        // wait when he gave it: the session was at work then, and the
        // silence is for the stop that work ends in (the fifth codex review
        // of 2026-12-03).
        let answeredBeforeTheSilence = Set(backAtWork.filter { id, answeredAt in
            settings.mutedSince[id].map { answeredAt <= $0 } ?? false
        }.keys)
        // A wait still held is still drawn as work, and is not
        // work the session went back to.
        // A conversation Claude Code unloaded is a row the owner can still
        // silence, and it never works: it is present, and nothing more.
        let atWork = Set(sessions.filter(\.isAtWork).map(\.id)).subtracting(stopping)
        silencedAtWork.formUnion(answeredBeforeTheSilence.intersection(atWork)
            .intersection(settings.mutedSessions))
        silencedAtWork.formIntersection(atWork)
        silencedAtWork.subtract(answeredSinceTheSilence)
        let workingNow = atWork.subtracting(heldForTheGuard).union(answeredSinceTheSilence)
        // Absent for two cycles running, not one, and more when the looks come
        // often (`WatchPace.looksToBeGone`). A live session can be late to
        // be recognised — a signature is validated off this thread, and the pass
        // that waits for it reports nothing — and releasing on a single quiet
        // cycle would hand the owner back sessions he had silenced, at random and
        // without a reason he could see.
        let absentNow = Set(settings.mutedSessions)
            .subtracting(sessions.map(\.id))
            .subtracting(unloaded)
        let gone = watchPace.gone(absentNow, counted: &absentSilences)
        guard !settings.mutedSessions.isEmpty else { return }
        let watched = settings.watchingAgain(
            sessionsAtWorkAgain: workingNow.subtracting(silencedAtWork)
                .union(gone)
        )
        guard watched != settings else { return }
        do {
            try persist(settings: watched)
            shared.set(settings: watched)
        } catch {
            logFailure(component: "settings", operation: "unmute", error: error)
        }
    }

    /// A silence goes where its conversation goes, as a place does. The owner
    /// silences a row, and a row is a process: a window that sends its
    /// conversation to the background, `claude -r`, the supervisor unloading
    /// a conversation and the owner bringing it back all carry the same
    /// conversation on under a new id. The silence used to stay behind on the
    /// old one until it was released as gone, and the conversation called him
    /// again though he had silenced it — his choice of 2026-10-15 in
    /// `docs/records/2026-10-15-a-silence-follows-its-conversation-design.md`.
    ///
    /// It goes on the cycle its row is gone, to a row that carries the same
    /// conversation — a process or an unloaded conversation, never a viewer —
    /// and goes as it was. One given at work takes its place in
    /// `silencedAtWork` along, so the work the conversation carries on with
    /// does not release it; one given at a wait is released by the heir's
    /// first work, as the row's own work would have released it. With nobody
    /// to carry it on, a silence is released on its second absent cycle by
    /// `watchAgainWhatIsWorkingAgain`, which runs after this.
    ///
    /// A window that became a viewer names its conversation through `viewed`,
    /// and that name wins over the one its row was seen carrying: a
    /// conversation sent to the background is given a new agent session —
    /// measured on four windows, 2026-10-15 — so the window's own names no
    /// row that will ever stand.
    ///
    /// A row that comes to carry the conversation of a silenced row still
    /// standing is silenced at once, beside it, as that row is. A window the
    /// owner opens on a silenced thread of codex, `codex resume`, is a row of
    /// its own while the thread's row stands a cycle longer — named by the
    /// server, or before it by its command line through `resumed` — and it
    /// called the owner for those seconds, every time: the owner's question
    /// of 2026-10-27, measured the same day — the window carried the thread
    /// from its first snapshot, the thread's row silenced beside it. Only a
    /// row new to the conversation since the last cycle, and once: one
    /// unsilenced since stays heard, and so does one the owner left heard
    /// beside a silenced one before the helper came up.
    func handTheSilencesToTheirConversations(
        _ sessions: [TrackedAgentSession],
        unloaded: [(id: String, conversation: String?)] = [],
        viewed: [String: String] = [:],
        resumed: [String: String] = [:],
        unsettled: Set<String> = []
    ) {
        let settings = shared.settings()
        let muted = Set(settings.mutedSessions)
        let rows = sessions.map { (id: $0.id, conversation: $0.agentSessionID ?? resumed[$0.id]) }
            + unloaded
        for row in rows where muted.contains(row.id) {
            if let conversation = row.conversation {
                silencedConversations[row.id] = conversation
            }
        }
        for (id, conversation) in viewed where muted.contains(id) {
            silencedConversations[id] = conversation
        }
        silencedConversations = silencedConversations.filter { muted.contains($0.key) }
        // A process not settled yet is not gone, and its silence stays on it.
        let present = Set(rows.map(\.id)).union(unsettled)
        var next = settings
        var atWork = silencedAtWork
        var carried = silencedConversations
        var lent = silencesLent.intersection(present)
        for row in rows.sorted(by: { $0.id < $1.id })
        where rowConversationsKnown && !muted.contains(row.id) && !lent.contains(row.id) {
            guard let conversation = row.conversation, rowConversations[row.id] != conversation,
                  let silenced = settings.mutedSessions.first(where: {
                      present.contains($0) && carried[$0] == conversation
                  }) else { continue }
            next = next.withSession(row.id, muted: true, since: next.mutedSince[silenced])
            if atWork.contains(silenced) {
                atWork.insert(row.id)
            }
            carried[row.id] = conversation
            lent.insert(row.id)
        }
        for id in settings.mutedSessions where !present.contains(id) {
            guard let conversation = carried[id],
                  let heir = rows.first(where: { $0.conversation == conversation }) else { continue }
            // An heir silenced already keeps the silence it has; one lent the
            // silence and unsilenced by the owner since is heard.
            let silencedAlready = next.mutedSessions.contains(heir.id)
            if lent.contains(heir.id), !silencedAlready {
                next = next.withSession(id, muted: false)
                atWork.remove(id)
                carried[id] = nil
                continue
            }
            let since = next.mutedSince[id]
            next = next.withSession(id, muted: false)
                .withSession(heir.id, muted: true, since: since)
            if atWork.remove(id) != nil, !silencedAlready {
                atWork.insert(heir.id)
            }
            carried[id] = nil
            carried[heir.id] = conversation
        }
        guard next != settings else {
            silencesLent = lent
            return
        }
        do {
            try persist(settings: next)
            shared.set(settings: next)
            silencedAtWork = atWork
            silencedConversations = carried
            silencesLent = lent
        } catch {
            logFailure(component: "settings", operation: "hand_over_silences", error: error)
        }
    }

    /// What each row carries, kept for a silence or a place given before the
    /// next cycle: the press takes its conversation from here. Read only on
    /// the cycles a row stands silenced or placed, the conversation was missed
    /// whenever the row was gone by the next one — and silencing an unloaded
    /// conversation and opening it in the console at once does that, for the
    /// process the console brings names the job on the very next cycle.
    /// Only the rows: a window that became a viewer is drawn under an id of
    /// its own, and the owner can press nothing under the one it had.
    func rememberTheConversationsOfTheRows(
        _ sessions: [TrackedAgentSession],
        unloaded: [(id: String, conversation: String?)] = []
    ) {
        var conversations: [String: String] = [:]
        for session in sessions {
            conversations[session.id] = session.agentSessionID
        }
        for row in unloaded {
            conversations[row.id] = row.conversation
        }
        rowConversations = conversations
        rowConversationsKnown = true
    }

    /// A session placed in a section of the owner's and then gone leaves its
    /// place behind for good: the id is the process row's, and a process that
    /// ended does not come back. Absent two cycles running, not one, for the
    /// reason a silence is: a live session can be late to be recognised. The
    /// section itself stays — it is the owner's to delete.
    ///
    /// Unless the conversation goes on. A conversation resumed under a new
    /// process — `claude -r` — is a new id, and it used to stand in its folder
    /// as if he had never placed it; the owner's word of 2026-10-14 was «а
    /// TT-2375, я уверен, стоял с ярлыком "основная работа"». On the cycle
    /// that would forget the place, it goes to the live session carrying the
    /// same agent session instead — after the same two cycles, so that a row
    /// only late to be recognised does not hand its place to another. Only to
    /// a session not placed already: a place he gave it himself is his latest
    /// word.
    ///
    /// A conversation Claude Code unloaded is the same conversation without a
    /// process, so it is a row here like any other: the place goes from the
    /// process to the job's row when the supervisor takes the process away,
    /// and back to a process when the owner brings the conversation back.
    ///
    /// A window that sent its conversation to the background is a viewer and
    /// no row (`viewed`), and its place goes to that conversation's row the
    /// same way — also when the helper came up after the window became one,
    /// and so never saw its row stand. And also when it did: the conversation
    /// the window names wins over the one its row was seen carrying, for
    /// sending a conversation to the background gives it a new agent session.
    /// Kept by the window's own, the place waited for a row that never came
    /// and was forgotten on the second cycle — found 2026-10-15 by a one-off
    /// case, while the silence was being taught to follow the same way.
    func forgetTheSectionsOfWhatIsGone(
        _ sessions: [TrackedAgentSession],
        unloaded: [(id: String, conversation: String?)] = [],
        viewed: [String: String] = [:],
        unsettled: Set<String> = []
    ) {
        let settings = shared.settings()
        let rows = sessions.map { (id: $0.id, conversation: $0.agentSessionID) }
            + unloaded
        for row in rows where settings.sessionSections[row.id] != nil {
            if let conversation = row.conversation {
                placedConversations[row.id] = conversation
            }
        }
        for (id, conversation) in viewed where settings.sessionSections[id] != nil {
            placedConversations[id] = conversation
        }
        placedConversations = placedConversations.filter { settings.sessionSections[$0.key] != nil }
        // A process not settled yet is not gone either: see
        // `SessionDelta.unsettledRows`.
        let absentNow = Set(settings.sessionSections.keys)
            .subtracting(rows.map(\.id))
            .subtracting(unsettled)
        let absentLong = watchPace.gone(absentNow, counted: &absentPlacements)
        // A place goes at once to a row that carries the same conversation and
        // has none of its own: the job's row stands the cycle the process's
        // goes, and a cycle of it outside the section would be a jump the owner
        // sees. With nobody to take it, it waits out the second cycle.
        let handedOver = absentNow.filter { id in
            guard let conversation = placedConversations[id] else { return false }
            return rows.contains { $0.conversation == conversation && settings.sessionSections[$0.id] == nil }
        }
        let gone = absentLong.union(handedOver)
        guard !gone.isEmpty else { return }
        var next = settings.forgettingSections(ofSessionsGone: gone)
        for id in gone.sorted() {
            let conversation = placedConversations.removeValue(forKey: id)
            guard let conversation,
                  let section = settings.sessionSections[id],
                  let heir = rows.first(where: {
                      $0.conversation == conversation && next.sessionSections[$0.id] == nil
                  }) else {
                noteASectionForgotten(row: id, knewConversation: conversation != nil, rows: rows.count)
                continue
            }
            next = next.withSessionSection(heir.id, section)
            placedConversations[heir.id] = conversation
        }
        do {
            try persist(settings: next)
            shared.set(settings: next)
        } catch {
            logFailure(component: "settings", operation: "forget_sections", error: error)
        }
    }

    /// A place let go with nobody to take it, in the journal: the owner sees
    /// only that a section is gone from a row, and a place lost some other way
    /// than the one found on 2026-11-06 is then a line to read and not a guess.
    func noteASectionForgotten(row: String, knewConversation: Bool, rows: Int) {
        try? foundation?.logger.log(
            level: .warning,
            event: "runtime.section.forgotten",
            fields: [
                "component": .string("settings"),
                "session_id": .string(row),
                "knew_conversation": .bool(knewConversation),
                "rows": .number(Double(rows)),
            ]
        )
    }

    func schedulePersistenceDrain() {
        guard persistenceDrainTask == nil else { return }
        persistenceDrainTask = Task { [weak self] in
            await self?.drainPersistence()
        }
    }

    func enqueueSessionRecord(_ session: TrackedAgentSession, endedAt: Date?) {
        let startedAt = session.rootIdentity.startDate
        if pendingSessionRecords[session.id] == nil {
            pendingSessionOrder.append(session.id)
        }
        let record = SessionPersistenceRecord(
            id: session.id,
            vendor: session.vendor,
            state: endedAt == nil ? session.state : .ended,
            cwdBasename: session.cwdBasename,
            startedAt: startedAt,
            endedAt: endedAt
        )
        pendingSessionRecords[session.id] = pendingSessionRecords[session.id]?.merging(record) ?? record
        while pendingSessionOrder.count > 500 {
            pendingSessionRecords.removeValue(forKey: pendingSessionOrder.removeFirst())
        }
    }

    /// Reads back which session claimed which process before the last restart.
    ///
    /// Claims of processes that ended since are read too: the first cycle drops
    /// them from memory as it drops any other, and the write after it from the
    /// database. A read that fails starts from nothing on disk, so the claims of
    /// this run are still written; what the failed read held is left to the next
    /// start, and a row of a process that ended matches nothing alive.
    func restoreDescendantMembership(from persistence: PersistenceMode) async {
        do {
            let claims = try await persistence.processMembership()
            descendantMembership.restore(claims)
            membershipOnDisk = DescendantMembership(claims: claims)
        } catch {
            logFailure(component: "persistence", operation: "membership_load", error: error)
            membershipOnDisk = DescendantMembership()
        }
    }

    /// Brings the database's copy of the claims up to the one in memory.
    ///
    /// The copy in memory is taken before the write and recorded as on disk only
    /// after it, so a cycle that claims more while the write is under way is
    /// written by the next drain, and a write that fails is retried whole.
    func writeDescendantMembership(to persistence: PersistenceMode) async {
        guard let disk = membershipOnDisk else { return }
        let current = descendantMembership
        let changes = current.changes(since: disk)
        guard !changes.isEmpty else { return }
        do {
            try await persistence.applyProcessMembership(changes)
            membershipOnDisk = current
        } catch {
            logFailure(component: "persistence", operation: "membership_write", error: error)
        }
    }

    /// Reads back the conversation each Claude Code row last named before the
    /// last restart, so that the first cycle hands on what a `/clear` made
    /// while the helper was down. A read that fails starts from nothing, as
    /// `restoreDescendantMembership` does.
    func restoreClaudeRowConversations(from persistence: PersistenceMode) async {
        do {
            let read = try await persistence.claudeRowConversations()
            claudeRowConversations = ClaudeRowConversations(restoring: read, now: dependencies.clock())
            claudeRowConversationsOnDisk = read
        } catch {
            logFailure(component: "persistence", operation: "claude_conversations_load", error: error)
            claudeRowConversationsOnDisk = [:]
        }
    }

    /// Brings the database's copy of `claudeRowConversations` up to memory,
    /// as `writeDescendantMembership` does the claims.
    func writeClaudeRowConversations(to persistence: PersistenceMode) async {
        guard let disk = claudeRowConversationsOnDisk else { return }
        let current = claudeRowConversations.conversations
        let changes = claudeRowConversations.changes(since: disk)
        guard !changes.isEmpty else { return }
        do {
            try await persistence.applyClaudeRowConversations(changes)
            claudeRowConversationsOnDisk = current
        } catch {
            logFailure(component: "persistence", operation: "claude_conversations_write", error: error)
        }
    }

    /// Reads back the thread each Codex window last showed alone before the
    /// last restart, so that the first cycle hands on what a `/new` made
    /// while the helper was down, as `restoreClaudeRowConversations` does for
    /// Claude Code.
    func restoreCodexWindowThreads(from persistence: PersistenceMode) async {
        do {
            let read = try await persistence.codexWindowThreads()
            codexWindowThreads = CodexWindowThreads(restoring: read)
            codexWindowThreadsOnDisk = read
        } catch {
            logFailure(component: "persistence", operation: "codex_window_threads_load", error: error)
            codexWindowThreadsOnDisk = [:]
        }
    }

    /// Brings the database's copy of `codexWindowThreads` up to memory, as
    /// `writeDescendantMembership` does the claims.
    func writeCodexWindowThreads(to persistence: PersistenceMode) async {
        guard let disk = codexWindowThreadsOnDisk else { return }
        let current = codexWindowThreads.remembered
        let changes = codexWindowThreads.changes(since: disk)
        guard !changes.isEmpty else { return }
        do {
            try await persistence.applyCodexWindowThreads(changes)
            codexWindowThreadsOnDisk = current
        } catch {
            logFailure(component: "persistence", operation: "codex_window_threads_write", error: error)
        }
    }

    /// Reads back the projects the helper had tracker desks for before the
    /// last restart, so that a `/clear` hands the old id on in those this
    /// run has not opened yet; added to those a desk made before the read
    /// names. A read that fails starts from these, as
    /// `restoreDescendantMembership` does from nothing.
    func restoreTrackerProjects(from persistence: PersistenceMode) async {
        do {
            let read = try await persistence.trackerProjects()
            trackerState.projects.formUnion(read)
            trackerProjectsOnDisk = read
        } catch {
            logFailure(component: "persistence", operation: "tracker_projects_load", error: error)
            trackerProjectsOnDisk = []
        }
    }

    /// Brings the database's copy of `trackerState.projects` up to memory,
    /// as `writeDescendantMembership` does the claims. A write the database
    /// did not take, gone or failing over, leaves the copy as it was: the
    /// cycle after the database is back writes what changed since (the
    /// third review of task 182, finding 4).
    func writeTrackerProjects(to persistence: PersistenceMode) async {
        guard let disk = trackerProjectsOnDisk else { return }
        let current = trackerState.projects
        let changes = TrackerProjectChanges(from: disk, to: current)
        guard !changes.isEmpty else { return }
        do {
            if try await persistence.applyTrackerProjects(changes) { trackerProjectsOnDisk = current }
        } catch {
            logFailure(component: "persistence", operation: "tracker_projects_write", error: error)
        }
    }

    /// The limits of the codex subscription the files of [threads] last
    /// said, the threads of the cycle's codex rows, into the book
    /// (`CodexRateLimitBook`); the snapshot the cycle publishes carries them.
    /// codex has no status line to run a command of ours: the numbers are in
    /// the `token_count` event it writes to the thread's file after each
    /// answer of the model (`CodexTokenCount`), read off this actor, each
    /// file on from where it was read last (`DarwinCodexTokenCounts`).
    ///
    /// Every live thread's file, not only the one the centre shows: the bar
    /// shows the limits of every Claude login whichever session the centre
    /// shows (task 232), and codex's are one account's: the latest request
    /// of any of its threads says them (`CodexRateLimitBook`).
    ///
    /// The same reading says each thread's context, for its own row
    /// (`codexContexts`, task 197), as a status line says a Claude
    /// session's: the rows the cycle builds next take it
    /// (`withHeardContext`). A thread whose file says no tokens, or is not
    /// found, has none.
    func takeCodexTokenCounts(of threads: [String]) async {
        let counts = await Task.detached { [reader = dependencies.codexTokenCounts] in
            reader.tokenCounts(of: threads)
        }.value
        _ = codexRateLimitBook.apply(counts)
        codexContexts = Dictionary(
            counts.compactMap { thread, count in count.usage?.context.map { (thread.lowercased(), $0) } },
            uniquingKeysWith: { first, _ in first })
    }

    /// Reads back the limits each login last said before the last restart:
    /// a status line speaks again only after the next answer of the model,
    /// and the week's number is worth showing before it. A read that fails
    /// starts from nothing, as `restoreDescendantMembership` does.
    func restoreRateLimits(from persistence: PersistenceMode) async {
        do {
            var book = RateLimitBook()
            for entry in try await persistence.rateLimits() {
                book.restore(entry)
            }
            rateLimitBook = book
        } catch {
            logFailure(component: "persistence", operation: "rate_limits_load", error: error)
        }
    }

    func drainPersistence() async {
        defer { persistenceDrainTask = nil }
        guard let persistence = store?.persistence else { return }
        await writeDescendantMembership(to: persistence)
        await writeClaudeRowConversations(to: persistence)
        await writeCodexWindowThreads(to: persistence)
        await writeTrackerProjects(to: persistence)
        let hosts = await supervisor.drainPersistence()
        let agents = pendingAgentSamples
        let sessionRecords = pendingSessionOrder.compactMap { pendingSessionRecords[$0] }
        pendingAgentSamples.removeAll(keepingCapacity: true)
        pendingSessionRecords.removeAll(keepingCapacity: true)
        pendingSessionOrder.removeAll(keepingCapacity: true)
        for session in sessionRecords {
            do { try await persistence.upsert(session: session) }
            catch { logFailure(component: "persistence", operation: "session_upsert", error: error) }
        }
        for host in hosts {
            do { try await persistence.insert(host: host) }
            catch { logFailure(component: "persistence", operation: "host_insert", error: error) }
        }
        for agent in agents {
            do { try await persistence.insert(agent: agent) }
            catch { logFailure(component: "persistence", operation: "agent_insert", error: error) }
        }
    }

    func scheduleRuleDrain() {
        guard ruleDrainTask == nil else {
            ruleDrainRequested = true
            return
        }
        ruleDrainTask = Task { [weak self] in
            await self?.drainRules()
        }
    }

    func drainRules() async {
        // Both are cleared without an await between the loop's last test and here, so
        // a request can only either set the flag this loop still reads or find no task
        // and start its own.
        defer {
            ruleDrainTask = nil
            ruleDrainRequested = false
        }
        guard let incidents = store?.incidents else { return }
        var changedLiveState = false
        repeat {
            ruleDrainRequested = false
            for input in await supervisor.drainRules() {
                do {
                    let result = try await incidents.evaluate(input: input)
                    try await incidents.flushPendingPersistence()
                    // What the panel shows is fed from here rather than from the
                    // outbox. The outbox is the queue for the owner's phone, and
                    // it only ever carries what is worth a message: a rule that
                    // says nothing at its close — `lid_hold_broken` — left the
                    // row on his screen for four hours after the database had
                    // closed the incident. A transition not worth telling him
                    // about is still worth taking off the screen. See
                    // `docs/records/2026-09-13-lid-hold-cleared-by-powerd-report.md`.
                    for transition in result.transitions {
                        incidentState.apply(Incident(from: transition))
                        changedLiveState = true
                    }
                } catch {
                    logFailure(component: "rules", operation: "evaluate", error: error)
                }
            }
            await drainDurableTransitions()
            // Inside the loop, before its test: the publish suspends, and a cycle
            // that asked for a drain during it set a flag the loop had already
            // read. The defer then cleared it, and that cycle's input waited for
            // the next one — on 2026-11-04 a stall opening beside a low charge
            // waited that way.
            if changedLiveState {
                changedLiveState = false
                await publishIncidentSnapshot()
            }
        } while ruleDrainRequested
    }

    /// Delivery, and nothing but delivery. What the panel shows is applied where
    /// the evaluation happens — see `drainRules`.
    func drainDurableTransitions() async {
        guard let persistence = store?.persistence else { return }
        for _ in 0..<8 {
            if Task.isCancelled { break }
            let transitions: [RuleTransition]
            do {
                transitions = try await persistence.loadRuleTransitions(limit: 64)
            } catch {
                logFailure(component: "rules", operation: "outbox_load", error: error)
                break
            }
            guard !transitions.isEmpty else { break }
            var madeProgress = false
            for transition in transitions {
                let channels = notificationChannels
                if !channels.isEmpty,
                   await store?.incidents.shouldNotify(
                       transition: transition,
                       repeatEvery: shared.settings().telegramUpdateSeconds
                   ) ?? true {
                    do {
                        for channel in channels {
                            try await channel.announce(transition)
                        }
                        await store?.incidents.recordNotification(for: transition)
                    } catch {
                        logFailure(component: "rules", operation: "outbox_fanout", error: error)
                    }
                }
                do {
                    try await persistence.acknowledgeRuleTransition(
                        stableID: transition.stableID
                    )
                } catch {
                    logFailure(component: "rules", operation: "outbox_acknowledge", error: error)
                    break
                }
                madeProgress = true
            }
            guard madeProgress else { break }
        }
    }

    /// Keeps `snapshot` as the newest and hands it to the window. Every
    /// snapshot the helper publishes goes through here: the number
    /// `set(snapshot:)` gives it lets the router drop one whose hop arrives
    /// after a newer one's (`RequestRouter.updateSnapshot(_:generation:)`).
    func publish(_ snapshot: Snapshot) async {
        // Every snapshot names who is live as the registry has it now, with
        // its own rows, and who sleeps in its grey rows: the window's tracker
        // judges a holder by both, as the desk judges one (`trackerLive`).
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        // And the load desk as it last changed (`showLoadDesk`), and codex's
        // limits as their book has them, whichever path built the rest, and
        // what there is to tell about them.
        let snapshot = snapshot.naming(
            live: Self.liveHolders(sessions: sessions, shape: shape, rows: snapshot.agents),
            sleeping: Self.sleepingHolders(snapshot.unloadedSessions),
            owed: trackerOwed(snapshot.unloadedSessions),
            routine: trackerState.routineSummary
        )
        .marking(reviewing: trackerState.reviewHolders, changes: sessionChanges.marks)
        .showing(loadDesk: loadDeskShown?.measured(by: loadRunsShown))
        .showing(queues: queuesShown, proposals: queueAsks.shown)
        .showing(outsideQueues: outsideQueues.map(OutsideQueueShown.init))
        .showing(presence: lastPresence.map {
            SnapshotPresence(away: $0.away, why: $0.why, since: $0.since, hold: lastAwayGate?.hold)
        })
        .showing(codexRateLimits: codexRateLimitBook.entry)
        .showing(limitCalls: limitCallBook.calls)
        .showing(settingsProblems: settingsProblemsShown)
        .showing(windowSettings: windowSettingsShown)
        .showing(helperValues: helperValuesShown)
        .showing(windowValues: windowValuesShown)
        .showing(settingAsks: settingAsksShown, more: settingAsksUnshown)
        let generation = shared.set(snapshot: snapshot)
        // The helper keeps the whole snapshot; the window gets what may leave
        // it (on Linux, the owner's own sessions alone).
        await socket?.router.updateSnapshot(snapshot.outward(), generation: generation)
    }

    func publishIncidentSnapshot() async {
        guard let current = shared.snapshot() else {
            // Nothing has been sampled yet, so there is no snapshot to refresh; the
            // first sampling cycle will carry the new settings.
            return
        }
        let snapshot = Snapshot(
            capturedAt: current.capturedAt,
            host: current.host,
            agents: current.agents,
            incidents: incidentState.snapshot,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            // Nothing was sampled here: this republishes the same cycle with a
            // different incident list, so what it measured travels unchanged.
            topConsumers: current.topConsumers,
            systemProcessesVisible: current.systemProcessesVisible,
            pinned: current.pinned,
            // Read now rather than carried over: this republish may be the one
            // the owner's move to another tab asked for.
            ownerTerminal: sessions?.ownerTerminal,
            hookConfigurationStamp: current.hookConfigurationStamp,
            unloadedSessions: current.unloadedSessions,
            viewers: current.viewers,
            deviceLeases: current.deviceLeases,
            deviceQueues: current.deviceQueues,
            deviceLeaseJournal: current.deviceLeaseJournal,
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// The same cycle again with one thing changed about its agents.
    ///
    /// The owner's hand on a session is answered by the next tick anyway; this is
    /// for the second before it, so the panel moves when he clicks and not five
    /// seconds later. Nothing is sampled: what the cycle measured travels unchanged.
    ///
    /// An overload rather than a default `unloaded: { $0 }`: a default is built
    /// on the caller's side, and Swift 6.1, which the nightly runner builds with,
    /// refuses to send that closure into the actor from a test.
    /// `row` with the context the book holds for its conversation now: the
    /// cycle and a status line's report read it after their last wait, so
    /// that neither publishes an older number over a newer one. A codex
    /// row's is its thread's, as the cycle last read its file
    /// (`codexContexts`); none while its window shows a thread nothing names
    /// yet, whose conversation may still be the one before `/new`.
    ///
    /// With the model its conversation's hooks last named, too, the same
    /// way (task 329): none for a codex window on a thread nothing names
    /// yet, nor one named before the row's process took the conversation —
    /// a past run's. Where the book has none, the row keeps the model the
    /// cycle gave it: its command line's or the vendor's setting.
    func withHeardContext(_ row: AgentSession) -> AgentSession {
        let heard = switch row.vendor {
        case .codex:
            row.with(contextWindow: codexRowsOnUnknownThreads.contains(row.id)
                ? nil : row.conversationId.flatMap { codexContexts[$0.lowercased()] })
        default:
            row.with(contextWindow: sessionContextBook.window(vendor: row.vendor, ids: [row.conversationId]))
        }
        return heard.with(reportedModel: heardModel(of: row))
    }

    /// The model the hooks of [row]'s conversation named since its process
    /// took it, where the row may show one (`withHeardContext`).
    func heardModel(of row: AgentSession) -> String? {
        guard let conversation = row.conversationId,
              !(row.vendor == .codex && codexRowsOnUnknownThreads.contains(row.id)) else { return nil }
        let took = max(row.startedAt, conversationsTakenAt[row.id] ?? row.startedAt)
        return sessionModelBook.model(vendor: row.vendor, sessionID: conversation, notBefore: took)
    }

    func republishAgents(_ transform: (AgentSession) -> AgentSession) async {
        await republishAgents(transform, unloaded: { $0 })
    }

    /// ``republishAgents(_:)`` with the unloaded rows changed too.
    func republishAgents(
        _ transform: (AgentSession) -> AgentSession,
        unloaded unloadedTransform: (UnloadedSession) -> UnloadedSession
    ) async {
        guard let current = shared.snapshot() else { return }
        let snapshot = Snapshot(
            capturedAt: current.capturedAt,
            host: current.host,
            agents: current.agents.map(transform),
            incidents: current.incidents,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            topConsumers: current.topConsumers,
            systemProcessesVisible: current.systemProcessesVisible,
            pinned: current.pinned,
            // Read now rather than carried over: this republish may be the one
            // the owner's move to another tab asked for.
            ownerTerminal: sessions?.ownerTerminal,
            hookConfigurationStamp: current.hookConfigurationStamp,
            unloadedSessions: current.unloadedSessions.map(unloadedTransform),
            viewers: current.viewers,
            deviceLeases: current.deviceLeases,
            deviceQueues: current.deviceQueues,
            deviceLeaseJournal: current.deviceLeaseJournal,
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// The same cycle again with the pins as they are now.
    ///
    /// Composed again from what the cycle measured, not patched onto the rows it
    /// published: only the composer sees every process on the machine, so only
    /// it can bring up the processes of a program too quiet to have been rows,
    /// put one let go back where its load stands among the rest, and say what
    /// became of the pins that are not rows. The rows used to take the pin at
    /// once and their place with the next cycle, and the owner read those five
    /// seconds as a pin that works late (2026-09-27). Nothing is measured here —
    /// see `consumerComposition` for why nothing may be.
    func republishPins() async {
        if let compose = consumerComposer {
            lastConsumerComposition = compose(shared.settings())
        }
        await republishConsumerRows()
    }

    /// The same cycle again, cut to the length the owner has just asked for.
    ///
    /// Nothing is measured: the cycle composed more rows than it published, and a
    /// longer list is those rows. So the press is answered on the spot — the
    /// owner who pressed it saw five seconds of an unchanged list and read the
    /// control as broken (2026-09-22). A length longer than what is in hand — a
    /// number written into the settings file by hand — gets what there is, and
    /// the next cycle composes the rest.
    ///
    /// The composition is as new as the pins: a pin composes it again before it
    /// comes here, see `republishPins()`.
    func republishConsumerRows() async {
        guard let current = shared.snapshot() else { return }
        guard let composition = lastConsumerComposition else {
            // Nothing composed yet: the settings still have to travel, and the
            // first cycle will compose at the new length anyway.
            await publishIncidentSnapshot()
            return
        }
        let list = composition.cut(to: shared.settings().compactProcessRows)
        let snapshot = Snapshot(
            capturedAt: current.capturedAt,
            host: current.host,
            agents: current.agents,
            incidents: current.incidents,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            topConsumers: list.rows,
            systemProcessesVisible: current.systemProcessesVisible,
            pinned: list.pinned,
            ownerTerminal: sessions?.ownerTerminal,
            hookConfigurationStamp: current.hookConfigurationStamp,
            unloadedSessions: current.unloadedSessions,
            viewers: current.viewers,
            deviceLeases: current.deviceLeases,
            deviceQueues: current.deviceQueues,
            deviceLeaseJournal: current.deviceLeaseJournal,
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// A dropped warning is invisible by construction: the queue reports success and
    /// nothing downstream knows a message is missing. Recording the count is the only
    /// evidence an investigation would have.
    /// What the machine did between the previous cycle and this one, when what it
    /// did was sleep — and what the hold was doing when it went down.
    ///
    /// Two clocks held against each other. The wall clock runs through a sleep and
    /// `systemUptime` does not, so the difference between their deltas is the
    /// sleep itself. Measured on the owner's Mac on 2026-09-09: 235 578 wall
    /// seconds since boot against 199 482 of uptime, ten hours that neither clock
    /// could have shown alone.
    ///
    /// The tolerance is there for clock adjustments, not for jitter: the two reads
    /// are microseconds apart and the cycle's own lateness moves both clocks
    /// equally. Ten seconds sits far above any correction NTP makes in one step
    /// and far below any sleep worth telling the owner about.
    ///
    /// One sleep is reported per `SleepEpisode`, and the kernel's word on the
    /// cause is taken from the episode rather than from the registry at the
    /// moment of reporting. Both because a Mac that has gone down under a held
    /// lid goes down again every quarter of an hour until someone opens it, and
    /// none of those later sleeps is news: the first one is the whole story, and
    /// the registry has stopped telling it by the time the second arrives.
    func sleepGapSinceLastCycle() -> SleepGapRuleInput? {
        let wall = dependencies.clock()
        let monotonic = dependencies.monotonicClock()
        let holdStanding = shared.sleepState().isHoldingLid
        let previous = lastCycle
        lastCycle = (wall: wall, monotonic: monotonic, holdStanding: holdStanding)
        guard let previous else { return nil }

        // A hold let go and taken again is a story of its own. Nothing about
        // the clock says so: the machine may have been down the whole time.
        if holdStanding, !previous.holdStanding {
            sleepEpisode = SleepEpisode()
        }

        let slept = wall.timeIntervalSince(previous.wall) - (monotonic - previous.monotonic)
        guard slept > Self.shortestSleepWorthNoticing else {
            if let endedAt = sleepEpisode.lastSleepEndedAt,
               monotonic - endedAt > Self.awakeForReal {
                sleepEpisode = SleepEpisode()
            }
            return nil
        }
        sleepEpisode.lastSleepEndedAt = monotonic
        // Whether the hold stood as the machine went down, by the system's own
        // word where it gives one (logind's `PrepareForSleep`, task 113):
        // the previous cycle's state misses a release that came between, as
        // the debounced one after the agents finish does, and the sleep
        // Saqlume itself asked for then reads as a hold broken.
        let holdWasStanding = sleepController?.holdStoodAtSleep(since: previous.wall) ?? previous.holdStanding
        // Asked at every sleep, however short, and remembered: the sleep the
        // lid causes is the first of the episode and the one too short to
        // report. `nil` from a registry that would not answer is not a claim
        // that the lid was innocent, but the sentence has to pick one of two
        // and the one that blames nothing is the honest default.
        if dependencies.clamshellFacts.lastSleepWasClamshell() == true {
            sleepEpisode.kernelBlamedTheLid = true
        }

        guard slept > tuned.seconds(.tellSleepFrom, per: 1) else { return nil }
        if holdWasStanding {
            guard !sleepEpisode.breakWasTold else { return nil }
            sleepEpisode.breakWasTold = true
        }
        return SleepGapRuleInput(
            seconds: slept,
            holdWasStanding: holdWasStanding,
            kernelBlamedTheLid: sleepEpisode.kernelBlamedTheLid
        )
    }

    /// Below this the two clocks disagree because one of them was corrected,
    /// not because the machine was off. Well above a single NTP step and well
    /// below the two seconds the lid took the Mac down for on 2026-09-13.
    static let shortestSleepWorthNoticing: TimeInterval = 1.5

    /// Below this a sleep is not worth a word to the owner, unless they set
    /// `sleep.tell_from`: the tolerance this detector shipped with.
    static let shortestSleepWorthTelling: TimeInterval = 10

    /// How long the Mac has to stay up before its next sleep is a new story.
    ///
    /// A maintenance dark wake lasted three-quarters of a minute on 2026-09-13,
    /// and the system caps its own sleep-service window at three (`cap
    /// time=180 secs` in the power log). Five minutes clears that cap without
    /// waiting so long that a genuine second break goes untold.
    static let awakeForReal: TimeInterval = 300

    /// A. The measurement behind `docs/records/2026-09-09-lid-hold-break-design.md`:
    /// does the effect of the hold ever disagree with the intent, and for how long?
    ///
    /// Journal only — no rule, no incident, nothing that reaches the owner. One
    /// line when they part and one when they meet again, because a line every five
    /// seconds for as long as it lasts is not a measurement, it is noise with a
    /// timestamp.
    func recordHoldEffectIfItDisagrees() {
        let intent = shared.sleepState().isHoldingLid
        guard intent, let wouldSleep = dependencies.clamshellFacts.clamshellWouldSleep() else {
            holdEffectDisagreed = false
            return
        }
        guard wouldSleep != holdEffectDisagreed else { return }
        holdEffectDisagreed = wouldSleep
        try? foundation?.logger.log(
            level: wouldSleep ? .error : .info,
            event: "runtime.lidhold.effect",
            fields: [
                "component": .string("sleep"),
                "operation": .string("lidHoldEffect"),
                "status": .string(wouldSleep ? "disagreed" : "agreed"),
            ]
        )
    }

    func reportDropsIfAny() async {
        let dropped = await supervisor.droppedUnderPressure()
        guard dropped > reportedDropCount else { return }
        reportedDropCount = dropped
        try? foundation?.logger.log(level: .error, event: "runtime.pressure.dropped", fields: [
            "component": .string("runtime"),
            "status": .string("dropped"),
            "count": .number(Double(dropped)),
        ])
    }
}

extension TrackedAgentSession {
    /// Whether the session is moving, as far as a silence is concerned: the
    /// agent's own word, and the guess by processor use with it. The guess
    /// flickers at its threshold, which is why no row says «working since» on
    /// it — but this door only opens: a flicker costs the owner a row back in his
    /// own list, and a session nobody has a word about has nothing else to say it
    /// is moving.
    var isAtWork: Bool {
        state.isWorking || state == .activeInferred
    }
}
