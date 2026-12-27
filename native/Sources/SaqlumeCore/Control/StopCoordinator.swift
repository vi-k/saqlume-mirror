import Foundation
#if canImport(Security)
import Security
#endif

struct TelegramStopCapability: Equatable, Sendable {
    fileprivate let challengeID: String
    fileprivate let identity: TelegramIdentity

    static func consume(
        data: String,
        identity: TelegramIdentity,
        registry: TelegramCallbackRegistry
    ) async -> TelegramStopCapability? {
        guard let challengeID = await registry.consume(data: data, identity: identity) else {
            return nil
        }
        return TelegramStopCapability(challengeID: challengeID, identity: identity)
    }
}

actor StopCoordinator {
    typealias RandomBytes = @Sendable (_ count: Int) throws -> [UInt8]
    typealias CooperativeYield = @Sendable () async -> Void

    private static let challengeLifetime: TimeInterval = 60
    /// How long a stopped process may take to end by itself, unless the owner
    /// set `sessions.stop_patience`.
    static let gracefulWait: TimeInterval = 10
    private static let stateCapacity = 128

    private struct Prepared: Sendable {
        let challengeID: String
        let resultID: String
        let plan: StopPlan
        let channel: StopChannel
        let operation: StopOperation
        let expiresAtMonotonic: TimeInterval
        let startedAt: Date
    }

    private enum ChallengeEntry: Sendable {
        case pending(Prepared)
        case running(Prepared, Task<StopResult, Never>)
        case completed(Prepared, StopResult)
        case invalidated(Prepared)
    }

    private struct CompletedContext: Sendable {
        let result: StopResult
        let plan: StopPlan
        let channel: StopChannel
    }

    private let sessions: any StopSessionProviding
    private let processes: any StopControlProcessProviding
    private let signals: any StopSignalSending
    private let audits: any StopAuditPersisting
    private let validator: StopValidator
    private let randomBytes: RandomBytes
    private let monotonicNow: @Sendable () -> TimeInterval
    private let wallClock: @Sendable () -> Date
    private let sleeper: any StopSleeping
    private let pollInterval: TimeInterval
    private let gracefulWait: @Sendable () -> TimeInterval
    private let cooperativeYield: CooperativeYield
    private var challenges: [String: ChallengeEntry] = [:]
    private var challengeOrder: [String] = []
    private var completedContexts: [String: CompletedContext] = [:]
    private var completedOrder: [String] = []
    private var pendingFinalizations: [String: StopAuditRecord] = [:]
    private var pendingFinalizationOrder: [String] = []

    init(
        sessions: any StopSessionProviding,
        processes: any StopControlProcessProviding,
        signals: any StopSignalSending = DarwinSignalSender(),
        audits: any StopAuditPersisting,
        effectiveUID: uid_t,
        randomBytes: @escaping RandomBytes = StopCoordinator.secureRandomBytes,
        monotonicNow: @escaping @Sendable () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        },
        wallClock: @escaping @Sendable () -> Date = Date.init,
        sleeper: any StopSleeping = MonotonicStopSleeper(),
        pollInterval: TimeInterval = 0.1,
        gracefulWait: @escaping @Sendable () -> TimeInterval = { StopCoordinator.gracefulWait },
        cooperativeYield: @escaping CooperativeYield = { await Task.yield() }
    ) {
        self.sessions = sessions
        self.processes = processes
        self.signals = signals
        self.audits = audits
        validator = StopValidator(effectiveUID: effectiveUID)
        self.randomBytes = randomBytes
        self.monotonicNow = monotonicNow
        self.wallClock = wallClock
        self.sleeper = sleeper
        self.pollInterval = min(max(pollInterval, 0.01), 1)
        self.cooperativeYield = cooperativeYield
        self.gracefulWait = gracefulWait
    }

    func prepare(sessionID: String, channel: StopChannel) -> StopChallenge {
        guard let session = sessions.session(id: sessionID) else {
            return rejectedChallenge(
                reason: .sessionNotFound,
                channel: channel.kind,
                operation: .graceful
            )
        }
        let snapshot: StopControlSnapshot
        do {
            snapshot = try processes.stopSnapshot()
        } catch {
            return rejectedChallenge(
                reason: .snapshotUnavailable,
                channel: channel.kind,
                operation: .graceful
            )
        }
        let validation = validator.prepare(root: session.rootIdentity, snapshot: snapshot)
        guard let plan = validation.plan else {
            return rejectedChallenge(
                reason: .unsafeTarget,
                channel: channel.kind,
                operation: .graceful
            )
        }
        return makeChallenge(plan: plan, channel: channel, operation: .graceful)
    }

    /// One process, chosen from the panel's list of what is busy.
    ///
    /// The moment on the wire is a millisecond, because that is all the protocol
    /// writes; the identity a signal is authorised against is the microsecond one
    /// the kernel gave, taken from the live table here. So the caller says which
    /// process it means and the helper decides what that is — the same division
    /// as everywhere else in this flow.
    func prepare(
        pid: Int32,
        startedAt: Date,
        channel: StopChannel
    ) -> StopChallenge {
        let snapshot: StopControlSnapshot
        do {
            snapshot = try processes.stopSnapshot()
        } catch {
            return rejectedChallenge(
                reason: .snapshotUnavailable,
                channel: channel.kind,
                operation: .graceful
            )
        }
        let matches = snapshot.processes.filter {
            $0.process.identity.pid == pid
                && Self.sameMoment($0.process.identity.startTime, startedAt)
        }
        guard matches.count == 1, let process = matches.first else {
            return rejectedChallenge(
                reason: .targetNotFound,
                channel: channel.kind,
                operation: .graceful
            )
        }
        let validation = validator.prepareOne(
            root: process.process.identity,
            snapshot: snapshot
        )
        guard let plan = validation.plan else {
            return rejectedChallenge(
                reason: .unsafeTarget,
                channel: channel.kind,
                operation: .graceful
            )
        }
        return makeChallenge(
            plan: plan,
            channel: channel,
            operation: .graceful,
            childCount: snapshot.processes.count { $0.process.parentPID == pid },
            namesPIDs: true
        )
    }

    /// Every process of a gathered row — `node ×3`, one program of one
    /// session — in one stop, each checked as [prepare(pid:startedAt:channel:)]
    /// checks one: its own pair, its own owner, nothing protected, and none of
    /// its children with it. One stop rather than one each, because the
    /// window's requests are answered in turn: three stops of ten seconds' wait
    /// each held the window's line for thirty.
    ///
    /// A process of the row that has already ended is left out, the way a
    /// stop leaves out what went by itself. One the helper must not signal
    /// refuses the whole stop: the owner was asked about the row, and a row
    /// stopped but for one is not what he agreed to.
    func prepare(
        processes named: [NamedProcess],
        channel: StopChannel
    ) -> StopChallenge {
        let snapshot: StopControlSnapshot
        do {
            snapshot = try processes.stopSnapshot()
        } catch {
            return rejectedChallenge(
                reason: .snapshotUnavailable,
                channel: channel.kind,
                operation: .graceful
            )
        }
        var targets: [StopTarget] = []
        var ownerUID: uid_t?
        for process in named {
            let matches = snapshot.processes.filter {
                $0.process.identity.pid == process.pid
                    && Self.sameMoment($0.process.identity.startTime, process.startedAt)
            }
            guard matches.count == 1, let match = matches.first else { continue }
            let validation = validator.prepareOne(
                root: match.process.identity,
                snapshot: snapshot
            )
            guard let plan = validation.plan else {
                return rejectedChallenge(
                    reason: .unsafeTarget,
                    channel: channel.kind,
                    operation: .graceful
                )
            }
            targets.append(contentsOf: plan.targets)
            ownerUID = plan.ownerUID
        }
        guard let first = targets.first, let ownerUID else {
            return rejectedChallenge(
                reason: .targetNotFound,
                channel: channel.kind,
                operation: .graceful
            )
        }
        let identities = Set(targets.map(\.identity))
        let pids = Set(targets.map(\.identity.pid))
        return makeChallenge(
            plan: StopPlan(
                root: first.identity,
                roots: identities,
                ownerUID: ownerUID,
                targets: targets,
                exclusions: []
            ),
            channel: channel,
            operation: .graceful,
            childCount: snapshot.processes.count {
                pids.contains($0.process.parentPID)
                    && !identities.contains($0.process.identity)
            },
            namesPIDs: true
        )
    }

    /// Whether a start time the kernel keeps in microseconds is the one a caller
    /// named in milliseconds. Within a millisecond, same process: a pid is not
    /// reused twice inside one.
    ///
    /// A distance, not two counts of milliseconds: the protocol's spelling
    /// rounds the moment, so …253508 µs reaches the window as …254 ms, and
    /// cutting the kernel's time down to …253 called a running process gone.
    private static func sameMoment(_ startTime: UInt64, _ named: Date) -> Bool {
        let asked = (named.timeIntervalSince1970 * 1_000_000).rounded()
        return abs(Double(startTime) - asked) < 1_000
    }

    func prepareForce(previousResultID: String) -> StopChallenge {
        guard let context = completedContexts[previousResultID],
              context.result.operation == .graceful,
              context.result.state != .rejected,
              !context.result.remaining.isEmpty else {
            return rejectedChallenge(
                reason: .previousResultUnavailable,
                channel: .local,
                operation: .force
            )
        }
        let remaining = Set(context.result.remaining)
        let plan = context.plan.restricted(to: remaining)
        guard !plan.targets.isEmpty else {
            return rejectedChallenge(
                reason: .noRemainingTargets,
                channel: context.channel.kind,
                operation: .force
            )
        }
        return makeChallenge(plan: plan, channel: context.channel, operation: .force)
    }

    /// Which processes of a question the owner has not answered still run.
    ///
    /// Asked of each process rather than of the machine's table, so that a
    /// question can be kept current while it is read: the table took thirteen
    /// seconds on a busy machine, a call per process takes none. The press
    /// still checks everything again — this only keeps the question honest.
    /// Only the window's own questions are answered: a Telegram challenge is
    /// not the window's to look into.
    func check(challengeID: String) throws -> StopCheck {
        guard case let .pending(prepared)? = challenges[challengeID],
              prepared.channel.kind == .local,
              monotonicNow() < prepared.expiresAtMonotonic,
              wallClock() < prepared.startedAt.addingTimeInterval(Self.challengeLifetime)
        else {
            return .expired
        }
        let live = try processes.liveIdentities(
            among: prepared.plan.targets.map(\.identity)
        )
        let running = prepared.plan.targets.filter { live.contains($0.identity) }
        return StopCheck(
            state: .live,
            processCount: running.count,
            residentBytes: running.reduce(UInt64(0)) { total, target in
                let (sum, overflow) = total.addingReportingOverflow(target.residentBytes)
                return overflow ? UInt64.max : sum
            },
            pids: running.map(\.identity.pid).sorted()
        )
    }

    func confirm(challengeID: String) async -> StopResult {
        await confirmReserved(challengeID: challengeID, telegramCapability: nil)
    }

    func confirm(
        challengeID: String,
        telegramCapability: TelegramStopCapability?
    ) async -> StopResult {
        await confirmReserved(
            challengeID: challengeID,
            telegramCapability: telegramCapability
        )
    }

    func confirmTelegramCallback(
        data: String,
        identity: TelegramIdentity,
        registry: TelegramCallbackRegistry
    ) async -> StopResult? {
        guard let capability = await TelegramStopCapability.consume(
            data: data,
            identity: identity,
            registry: registry
        ) else { return nil }
        return await confirmReserved(
            challengeID: capability.challengeID,
            telegramCapability: capability
        )
    }

    func invalidate(challengeID: String) {
        guard let entry = challenges[challengeID] else { return }
        switch entry {
        case let .pending(prepared):
            challenges[challengeID] = .invalidated(prepared)
        case let .running(prepared, task):
            challenges[challengeID] = .running(prepared, task)
            task.cancel()
        case .completed, .invalidated:
            break
        }
    }

    func flushPendingFinalizations() async {
        for resultID in pendingFinalizationOrder {
            guard let record = pendingFinalizations[resultID] else { continue }
            do {
                try await audits.finalizeStopAudit(record)
                pendingFinalizations.removeValue(forKey: resultID)
            } catch {
                continue
            }
        }
        pendingFinalizationOrder.removeAll { pendingFinalizations[$0] == nil }
    }

    func pendingFinalizationCount() -> Int {
        pendingFinalizations.count
    }

    private func confirmReserved(
        challengeID: String,
        telegramCapability: TelegramStopCapability?
    ) async -> StopResult {
        guard let entry = challenges[challengeID] else {
            return rejectedResult(operation: .graceful, reason: .unknownChallenge)
        }
        let prepared: Prepared
        switch entry {
        case let .pending(value), let .running(value, _),
             let .completed(value, _), let .invalidated(value):
            prepared = value
        }
        guard isAuthorized(prepared: prepared, capability: telegramCapability) else {
            return rejectedResult(operation: prepared.operation, reason: .unauthorized)
        }
        switch entry {
        case let .completed(_, result):
            return result
        case .invalidated:
            return rejectedResult(operation: prepared.operation, reason: .invalidated)
        case let .running(_, task):
            let result = await task.value
            publishCompletion(prepared: prepared, result: result)
            return result
        case .pending:
            // The monotonic clock stops during system sleep and the wall clock can
            // jump backwards. A confirmation is fresh only while both say so, and the
            // wall-clock bound is the one the caller was shown.
            guard monotonicNow() < prepared.expiresAtMonotonic,
                  wallClock() < prepared.startedAt.addingTimeInterval(Self.challengeLifetime)
            else {
                let result = rejectedResult(operation: prepared.operation, reason: .expired)
                challenges[challengeID] = .completed(prepared, result)
                return result
            }
            let task = Task { await self.execute(prepared) }
            challenges[challengeID] = .running(prepared, task)
            let result = await task.value
            publishCompletion(prepared: prepared, result: result)
            return result
        }
    }

    private func publishCompletion(prepared: Prepared, result: StopResult) {
        // Eviction walks the order, so a key reinstated here without its place in
        // that order would never be evicted again.
        if !challengeOrder.contains(prepared.challengeID) {
            challengeOrder.append(prepared.challengeID)
            trimChallengeState()
        }
        challenges[prepared.challengeID] = .completed(prepared, result)
        remember(result: result, plan: prepared.plan, channel: prepared.channel)
    }

    private func execute(_ prepared: Prepared) async -> StopResult {
        guard pendingFinalizations.count < Self.stateCapacity else {
            return rejectedResult(operation: prepared.operation, reason: .auditUnavailable)
        }
        let confirmationSnapshot: StopControlSnapshot
        do {
            confirmationSnapshot = try processes.stopSnapshot()
        } catch {
            return rejectedResult(operation: prepared.operation, reason: .snapshotUnavailable)
        }
        let initial = validator.revalidate(
            plan: prepared.plan,
            snapshot: confirmationSnapshot
        )
        var exclusions = deduplicated(prepared.plan.exclusions + initial.exclusions)
        let intent = StopAuditRecord(
            resultID: prepared.resultID,
            operation: prepared.operation,
            channel: prepared.channel.kind,
            identities: prepared.plan.targets.map(\.identity),
            attemptedSignals: [],
            exclusions: exclusions,
            state: .intent,
            startedAt: prepared.startedAt,
            completedAt: nil
        )
        do {
            try await audits.insertStopAuditIntent(intent)
        } catch {
            let result = rejectedResult(
                id: prepared.resultID,
                operation: prepared.operation,
                reason: .auditUnavailable,
                exclusions: exclusions
            )
            let aborted = StopAuditRecord(
                resultID: prepared.resultID,
                operation: prepared.operation,
                channel: prepared.channel.kind,
                identities: prepared.plan.targets.map(\.identity),
                attemptedSignals: [],
                exclusions: exclusions,
                state: .rejected,
                resultReason: .auditUnavailable,
                startedAt: prepared.startedAt,
                completedAt: wallClock()
            )
            do {
                try await audits.finalizeStopAudit(aborted)
            } catch {
                retainPendingFinalization(aborted)
            }
            return result
        }

        var attempts: [StopSignalAttempt] = []
        var cancellation = false
        if prepared.operation == .graceful {
            cancellation = await executeGraceful(
                prepared: prepared,
                confirmationSnapshot: confirmationSnapshot,
                initial: initial,
                attempts: &attempts,
                exclusions: &exclusions
            )
        } else {
            cancellation = await executeForce(
                prepared: prepared,
                initial: initial,
                attempts: &attempts,
                exclusions: &exclusions
            )
        }

        let finalSnapshot = try? processes.stopSnapshot()
        if finalSnapshot == nil {
            exclusions.append(contentsOf: prepared.plan.targets.map {
                StopExclusion(identity: $0.identity, reason: .snapshotUnavailable)
            })
        }
        exclusions = deduplicated(exclusions)
        let allIdentities = prepared.plan.targets.map(\.identity)
        let remaining: [ProcessIdentity]
        let exited: [ProcessIdentity]
        if let finalSnapshot {
            let finalIdentities = Set(finalSnapshot.processes.map { $0.process.identity })
            remaining = allIdentities.filter { finalIdentities.contains($0) }
            exited = allIdentities.filter { !finalIdentities.contains($0) }
        } else {
            remaining = allIdentities
            exited = []
        }
        let hasSignalFailure = attempts.contains {
            $0.outcome == .denied || $0.outcome == .failed || $0.outcome == .invalidTarget
        }
        let state: StopResultState
        let reason: StopResultReason?
        if cancellation {
            state = .cancelled
            reason = .cancelled
        } else if remaining.isEmpty && !hasSignalFailure {
            state = .completed
            reason = nil
        } else {
            state = .partial
            reason = nil
        }
        let result = StopResult(
            id: prepared.resultID,
            operation: prepared.operation,
            state: state,
            reason: reason,
            exited: exited,
            remaining: remaining,
            exclusions: exclusions,
            signalAttempts: attempts
        )
        let finalRecord = StopAuditRecord(
            resultID: prepared.resultID,
            operation: prepared.operation,
            channel: prepared.channel.kind,
            identities: allIdentities,
            attemptedSignals: attempts,
            exclusions: exclusions,
            state: auditState(for: state),
            resultReason: reason,
            startedAt: prepared.startedAt,
            completedAt: wallClock()
        )
        do {
            try await audits.finalizeStopAudit(finalRecord)
        } catch {
            retainPendingFinalization(finalRecord)
        }
        return result
    }

    private func executeGraceful(
        prepared: Prepared,
        confirmationSnapshot: StopControlSnapshot,
        initial: StopRevalidation,
        attempts: inout [StopSignalAttempt],
        exclusions: inout [StopExclusion]
    ) async -> Bool {
        let validatedPlan = prepared.plan.restricted(to: Set(initial.targetsLeafToRoot.map(\.identity)))
        let interruptTargets = validator.interruptTargets(
            for: validatedPlan,
            snapshot: confirmationSnapshot
        )
        for target in interruptTargets {
            if Task.isCancelled { return true }
            switch target {
            case let .process(identity):
                signalIndividual(
                    .interrupt,
                    identity: identity,
                    prepared: prepared,
                    attempts: &attempts,
                    exclusions: &exclusions
                )
                if await cancellationBoundary() { return true }
            case let .processGroup(groupID):
                if await signalGroupOrIndividuals(
                    groupID,
                    prepared: prepared,
                    attempts: &attempts,
                    exclusions: &exclusions
                ) { return true }
            }
        }

        let waitStarted = monotonicNow()
        let gracefulWait = gracefulWait()
        while true {
            if Task.isCancelled { return true }
            // A failed sample says nothing about the targets. Keep waiting out the
            // deadline instead of escalating: the survivors snapshot below decides.
            if let snapshot = try? processes.stopSnapshot() {
                let live = Set(snapshot.processes.map { $0.process.identity })
                if prepared.plan.targets.allSatisfy({ !live.contains($0.identity) }) { break }
            }
            let remainingWait = gracefulWait - (monotonicNow() - waitStarted)
            if remainingWait <= 0.000_000_001 { break }
            do {
                try await sleeper.sleep(for: min(pollInterval, remainingWait))
            } catch {
                return true
            }
        }

        guard !Task.isCancelled else { return true }
        guard let survivorsSnapshot = try? processes.stopSnapshot() else {
            exclusions.append(contentsOf: prepared.plan.targets.map {
                StopExclusion(identity: $0.identity, reason: .snapshotUnavailable)
            })
            return false
        }
        let survivors = validator.revalidate(
            plan: prepared.plan,
            snapshot: survivorsSnapshot
        )
        exclusions.append(contentsOf: survivors.exclusions)
        for target in survivors.targetsLeafToRoot {
            if Task.isCancelled { return true }
            signalIndividual(
                .terminate,
                identity: target.identity,
                prepared: prepared,
                attempts: &attempts,
                exclusions: &exclusions
            )
            if await cancellationBoundary() { return true }
        }
        return false
    }

    private func executeForce(
        prepared: Prepared,
        initial: StopRevalidation,
        attempts: inout [StopSignalAttempt],
        exclusions: inout [StopExclusion]
    ) async -> Bool {
        exclusions.append(contentsOf: initial.exclusions)
        for target in initial.targetsLeafToRoot {
            if Task.isCancelled { return true }
            signalIndividual(
                .kill,
                identity: target.identity,
                prepared: prepared,
                attempts: &attempts,
                exclusions: &exclusions
            )
            if await cancellationBoundary() { return true }
        }
        return false
    }

    private func signalGroupOrIndividuals(
        _ groupID: Int32,
        prepared: Prepared,
        attempts: inout [StopSignalAttempt],
        exclusions: inout [StopExclusion]
    ) async -> Bool {
        guard let snapshot = try? processes.stopSnapshot() else {
            exclusions.append(contentsOf: prepared.plan.targets
                .filter { $0.processGroupID == groupID }
                .map { StopExclusion(identity: $0.identity, reason: .snapshotUnavailable) })
            return await cancellationBoundary()
        }
        let current = validator.revalidate(
            plan: prepared.plan,
            snapshot: snapshot
        )
        exclusions.append(contentsOf: current.exclusions)
        let currentPlan = prepared.plan.restricted(to: Set(current.targetsLeafToRoot.map(\.identity)))
        if validator.interruptTargets(for: currentPlan, snapshot: snapshot)
            .contains(.processGroup(groupID)) {
            let outcome = signals.send(.interrupt, to: .processGroup(groupID))
            record(
                StopSignalAttempt(signal: .interrupt, target: .processGroup(groupID), outcome: outcome),
                in: &attempts
            )
            return await cancellationBoundary()
        }
        let fallbackTargets = current.targetsLeafToRoot.filter { $0.processGroupID == groupID }
        guard !fallbackTargets.isEmpty else { return await cancellationBoundary() }
        for target in fallbackTargets {
            if Task.isCancelled { return true }
            signalIndividual(
                .interrupt,
                identity: target.identity,
                prepared: prepared,
                attempts: &attempts,
                exclusions: &exclusions
            )
            if await cancellationBoundary() { return true }
        }
        return false
    }

    private func signalIndividual(
        _ signal: StopSignal,
        identity: ProcessIdentity,
        prepared: Prepared,
        attempts: inout [StopSignalAttempt],
        exclusions: inout [StopExclusion]
    ) {
        guard !Task.isCancelled else { return }
        guard let snapshot = try? processes.stopSnapshot() else {
            exclusions.append(StopExclusion(identity: identity, reason: .snapshotUnavailable))
            return
        }
        let current = validator.revalidate(plan: prepared.plan, snapshot: snapshot)
        guard current.targetsLeafToRoot.contains(where: { $0.identity == identity }) else {
            exclusions.append(contentsOf: current.exclusions.filter {
                $0.identity == identity || $0.reason == .newDescendant
            })
            return
        }
        let target = StopSignalTarget.process(identity)
        let outcome = signals.send(signal, to: target)
        record(StopSignalAttempt(signal: signal, target: target, outcome: outcome), in: &attempts)
    }

    private func cancellationBoundary() async -> Bool {
        await cooperativeYield()
        return Task.isCancelled
    }

    private func makeChallenge(
        plan: StopPlan,
        channel: StopChannel,
        operation: StopOperation,
        childCount: Int? = nil,
        namesPIDs: Bool = false
    ) -> StopChallenge {
        guard makeRoomForChallenge() else {
            return rejectedChallenge(
                reason: .capacityUnavailable,
                channel: channel.kind,
                operation: operation
            )
        }
        do {
            let challengeID = try opaqueID(excluding: Set(challenges.keys))
            let excludedResultIDs = reservedResultIDs().union([challengeID])
            let resultID = try opaqueID(excluding: excludedResultIDs)
            let monotonicExpiry = monotonicNow() + Self.challengeLifetime
            let startedAt = wallClock()
            let prepared = Prepared(
                challengeID: challengeID,
                resultID: resultID,
                plan: plan,
                channel: channel,
                operation: operation,
                expiresAtMonotonic: monotonicExpiry,
                startedAt: startedAt
            )
            challenges[challengeID] = .pending(prepared)
            challengeOrder.append(challengeID)
            trimChallengeState()
            let residentBytes = plan.targets.reduce(UInt64(0)) { total, target in
                let (sum, overflow) = total.addingReportingOverflow(target.residentBytes)
                return overflow ? UInt64.max : sum
            }
            return StopChallenge(
                id: challengeID,
                state: .ready,
                reason: nil,
                channel: channel.kind,
                operation: operation,
                summary: StopChallengeSummary(
                    processCount: plan.targets.count,
                    residentBytes: residentBytes,
                    childCount: childCount,
                    pids: namesPIDs ? plan.targets.map(\.identity.pid) : nil
                ),
                expiresAt: startedAt.addingTimeInterval(Self.challengeLifetime)
            )
        } catch {
            return rejectedChallenge(
                reason: .secureIdentifierUnavailable,
                channel: channel.kind,
                operation: operation
            )
        }
    }

    private func isAuthorized(
        prepared: Prepared,
        capability: TelegramStopCapability?
    ) -> Bool {
        switch prepared.channel {
        case .local:
            return capability == nil
        case let .telegram(identity):
            guard let capability else { return false }
            return capability.challengeID == prepared.challengeID
                && capability.identity == identity
        }
    }

    private func remember(result: StopResult, plan: StopPlan, channel: StopChannel) {
        guard let resultID = result.id, result.state != .rejected else { return }
        if completedContexts[resultID] == nil { completedOrder.append(resultID) }
        completedContexts[resultID] = CompletedContext(result: result, plan: plan, channel: channel)
        while completedOrder.count > Self.stateCapacity {
            completedContexts.removeValue(forKey: completedOrder.removeFirst())
        }
    }

    private func retainPendingFinalization(_ record: StopAuditRecord) {
        if pendingFinalizations[record.resultID] == nil {
            pendingFinalizationOrder.append(record.resultID)
        }
        pendingFinalizations[record.resultID] = record
    }

    private func trimChallengeState() {
        while challengeOrder.count > Self.stateCapacity {
            guard let removableIndex = challengeOrder.firstIndex(where: { id in
                guard let entry = challenges[id] else { return true }
                return switch entry {
                case .completed, .invalidated: true
                case .pending, .running: false
                }
            }) else { return }
            let id = challengeOrder.remove(at: removableIndex)
            challenges.removeValue(forKey: id)
        }
    }

    private func makeRoomForChallenge() -> Bool {
        while challenges.count >= Self.stateCapacity {
            guard let removableIndex = challengeOrder.firstIndex(where: { id in
                guard let entry = challenges[id] else { return true }
                return switch entry {
                case .completed, .invalidated: true
                case .pending, .running: false
                }
            }) else { return false }
            let id = challengeOrder.remove(at: removableIndex)
            challenges.removeValue(forKey: id)
        }
        return true
    }

    private func reservedResultIDs() -> Set<String> {
        var result = Set(completedContexts.keys)
        for entry in challenges.values {
            switch entry {
            case let .pending(prepared), let .running(prepared, _),
                 let .completed(prepared, _), let .invalidated(prepared):
                result.insert(prepared.resultID)
            }
        }
        return result
    }

    private func opaqueID(excluding: Set<String>) throws -> String {
        let bytes = try randomBytes(16)
        guard bytes.count == 16 else { throw StopChallengeReason.secureIdentifierUnavailable }
        let value = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        guard !excluding.contains(value) else { throw StopChallengeReason.secureIdentifierUnavailable }
        return value
    }

    private func rejectedChallenge(
        reason: StopChallengeReason,
        channel: StopChannelKind,
        operation: StopOperation
    ) -> StopChallenge {
        StopChallenge(
            id: nil,
            state: .rejected,
            reason: reason,
            channel: channel,
            operation: operation,
            summary: nil,
            expiresAt: nil
        )
    }

    private func rejectedResult(
        id: String? = nil,
        operation: StopOperation,
        reason: StopResultReason,
        exclusions: [StopExclusion] = []
    ) -> StopResult {
        StopResult(
            id: id,
            operation: operation,
            state: .rejected,
            reason: reason,
            exclusions: exclusions
        )
    }

    private func auditState(for state: StopResultState) -> StopAuditState {
        switch state {
        case .completed: .completed
        case .partial: .partial
        case .cancelled: .cancelled
        case .rejected: .rejected
        }
    }

    private func record(_ attempt: StopSignalAttempt, in attempts: inout [StopSignalAttempt]) {
        guard attempts.count < StopResult.maximumRecordedEntries else { return }
        attempts.append(attempt)
    }

    private func deduplicated(_ exclusions: [StopExclusion]) -> [StopExclusion] {
        var seen = Set<StopExclusion>()
        return exclusions.filter { seen.insert($0).inserted }
            .prefix(StopResult.maximumRecordedEntries).map { $0 }
    }

    static func secureRandomBytes(_ count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw StopChallengeReason.secureIdentifierUnavailable
        }
        return bytes
    }
}

extension StopChallengeReason: Error {}
