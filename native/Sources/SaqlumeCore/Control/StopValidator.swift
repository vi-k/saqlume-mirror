#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

struct StopValidation: Equatable, Sendable {
    let plan: StopPlan?
    let exclusions: [StopExclusion]
    let rejection: StopExclusionReason?

    init(
        plan: StopPlan?,
        exclusions: [StopExclusion],
        rejection: StopExclusionReason?
    ) {
        self.plan = plan
        self.exclusions = exclusions
        self.rejection = rejection
    }
}

struct StopRevalidation: Equatable, Sendable {
    let targetsLeafToRoot: [StopTarget]
    let exclusions: [StopExclusion]

    init(targetsLeafToRoot: [StopTarget], exclusions: [StopExclusion]) {
        self.targetsLeafToRoot = targetsLeafToRoot
        self.exclusions = exclusions
    }
}

struct StopValidator: Sendable {
    static let maximumTargetCount = 256

    private let effectiveUID: uid_t

    init(effectiveUID: uid_t) {
        self.effectiveUID = effectiveUID
    }

    func prepare(
        root: ProcessIdentity,
        snapshot: StopControlSnapshot
    ) -> StopValidation {
        guard root.pid > 1 else { return rejected(.reservedPID) }
        guard root.uid == effectiveUID else { return rejected(.otherUID) }

        let byIdentity = Dictionary(grouping: snapshot.processes, by: { $0.process.identity })
        let byPID = Dictionary(grouping: snapshot.processes, by: { $0.process.identity.pid })
        guard let rootMatches = byIdentity[root], !rootMatches.isEmpty else {
            return rejected(byPID[root.pid]?.isEmpty == false ? .pidReused : .missingRoot)
        }
        guard rootMatches.count == 1 else { return rejected(.ambiguousIdentity) }
        guard byPID[root.pid]?.count == 1 else { return rejected(.ambiguousPID) }
        let rootProcess = rootMatches[0]
        if let reason = unsafeReason(for: rootProcess, snapshot: snapshot) {
            return rejected(reason)
        }
        guard !hasReachableCycle(rootPID: root.pid, processes: snapshot.processes) else {
            return rejected(.cycle)
        }

        var targets: [StopTarget] = [StopTarget(
            identity: root,
            originalParentIdentity: nil,
            originalParentPID: rootProcess.process.parentPID,
            depth: 0,
            processGroupID: rootProcess.processGroupID,
            residentBytes: rootProcess.process.residentBytes
        )]
        var exclusions: [StopExclusion] = []
        var pending: [(StopControlProcess, Int)] = [(rootProcess, 0)]
        var visited = Set([root])

        while !pending.isEmpty {
            let (parent, depth) = pending.removeFirst()
            let children = snapshot.processes.filter {
                $0.process.parentPID == parent.process.identity.pid
                    && $0.process.identity != root
            }.sorted(by: controlProcessOrder)
            for child in children {
                let identity = child.process.identity
                let duplicates = byIdentity[identity]?.count ?? 0
                let pidOwners = byPID[identity.pid]?.count ?? 0
                let reason: StopExclusionReason?
                if duplicates > 1 {
                    reason = .ambiguousIdentity
                } else if pidOwners > 1 {
                    reason = .ambiguousPID
                } else if child.process.parentPID != parent.process.identity.pid
                            || identity.startTime < parent.process.identity.startTime {
                    reason = .changedAncestry
                } else {
                    reason = unsafeReason(for: child, snapshot: snapshot)
                }
                if let reason {
                    exclusions.append(StopExclusion(identity: identity, reason: reason))
                    continue
                }
                guard visited.insert(identity).inserted else {
                    return rejected(.cycle)
                }
                guard targets.count < Self.maximumTargetCount else {
                    exclusions.append(StopExclusion(identity: identity, reason: .unsafeAncestor))
                    continue
                }
                let target = StopTarget(
                    identity: identity,
                    originalParentIdentity: parent.process.identity,
                    originalParentPID: child.process.parentPID,
                    depth: depth + 1,
                    processGroupID: child.processGroupID,
                    residentBytes: child.process.residentBytes
                )
                targets.append(target)
                pending.append((child, depth + 1))
            }
        }

        let boundedExclusions = Array(exclusions.prefix(StopResult.maximumRecordedEntries))
        return StopValidation(
            plan: StopPlan(
                root: root,
                ownerUID: effectiveUID,
                targets: targets,
                exclusions: boundedExclusions
            ),
            exclusions: boundedExclusions,
            rejection: nil
        )
    }

    /// The same checks, and one target: the process the owner pointed at, with
    /// nothing else signalled because of it.
    ///
    /// A tree is what a session is; a process is what a row of the panel is. The
    /// guards are the same ones — the pid, the owner, an identity that is still
    /// exactly one process, and the roles this program must never signal — and
    /// only the walk down to the children is missing. What those children do
    /// after their parent goes is between them and `launchd` (on Linux the
    /// user's `systemd`).
    func prepareOne(
        root: ProcessIdentity,
        snapshot: StopControlSnapshot
    ) -> StopValidation {
        guard root.pid > 1 else { return rejected(.reservedPID) }
        guard root.uid == effectiveUID else { return rejected(.otherUID) }

        let byIdentity = Dictionary(grouping: snapshot.processes, by: { $0.process.identity })
        let byPID = Dictionary(grouping: snapshot.processes, by: { $0.process.identity.pid })
        guard let matches = byIdentity[root], !matches.isEmpty else {
            return rejected(byPID[root.pid]?.isEmpty == false ? .pidReused : .missingRoot)
        }
        guard matches.count == 1 else { return rejected(.ambiguousIdentity) }
        guard byPID[root.pid]?.count == 1 else { return rejected(.ambiguousPID) }
        let process = matches[0]
        if let reason = unsafeReason(for: process, snapshot: snapshot) {
            return rejected(reason)
        }
        return StopValidation(
            plan: StopPlan(
                root: root,
                ownerUID: effectiveUID,
                targets: [StopTarget(
                    identity: root,
                    originalParentIdentity: nil,
                    originalParentPID: process.process.parentPID,
                    depth: 0,
                    processGroupID: process.processGroupID,
                    residentBytes: process.process.residentBytes
                )],
                exclusions: []
            ),
            exclusions: [],
            rejection: nil
        )
    }

    func revalidate(
        plan: StopPlan,
        snapshot: StopControlSnapshot
    ) -> StopRevalidation {
        let byIdentity = Dictionary(grouping: snapshot.processes, by: { $0.process.identity })
        let byPID = Dictionary(grouping: snapshot.processes, by: { $0.process.identity.pid })
        let plannedIdentities = Set(plan.targets.map(\.identity))
        let rootIsExact = byIdentity[plan.root]?.count == 1 && byPID[plan.root.pid]?.count == 1
        // An exited root is the ordinary graceful case: SIGINT usually ends it. The
        // targets stay identity-checked, so the mode adds nothing to the decision.
        let rootMayHaveExited = byIdentity[plan.root]?.isEmpty != false
            && byPID[plan.root.pid]?.isEmpty != false
        var safe: [StopTarget] = []
        var exclusions: [StopExclusion] = []

        for target in plan.targetsLeafToRoot {
            let exactMatches = byIdentity[target.identity] ?? []
            guard exactMatches.count == 1 else {
                if byPID[target.identity.pid]?.isEmpty == false {
                    exclusions.append(StopExclusion(identity: target.identity, reason: .pidReused))
                }
                continue
            }
            guard byPID[target.identity.pid]?.count == 1 else {
                exclusions.append(StopExclusion(identity: target.identity, reason: .ambiguousPID))
                continue
            }
            let current = exactMatches[0]
            if let reason = unsafeReason(for: current, snapshot: snapshot) {
                exclusions.append(StopExclusion(identity: target.identity, reason: reason))
                continue
            }
            // A target that is a root of its own has just been found exactly,
            // and the root of the tree says nothing about it: in a gathered
            // row, the first process gone or its pid reused must not leave
            // the others running.
            let ownRoot = plan.roots.contains(target.identity)
            guard ownRoot || rootIsExact || rootMayHaveExited else {
                exclusions.append(StopExclusion(identity: target.identity, reason: .missingRoot))
                continue
            }
            if !ownRoot,
               let ancestryFailure = ancestryFailureReason(
                   target: target,
                   current: current,
                   root: plan.root,
                   byIdentity: byIdentity,
                   byPID: byPID,
                   ancestryEvidence: plan.ancestryEvidence,
                   snapshot: snapshot,
               ) {
                exclusions.append(StopExclusion(
                    identity: target.identity,
                    reason: ancestryFailure
                ))
                continue
            }
            safe.append(target)
        }

        exclusions.append(contentsOf: newDescendantExclusions(
            plan: plan,
            snapshot: snapshot,
            plannedIdentities: plannedIdentities
        ))
        return StopRevalidation(
            targetsLeafToRoot: safe.sorted(by: StopPlan.leafFirst),
            exclusions: deduplicated(exclusions)
        )
    }

    func interruptTargets(
        for plan: StopPlan,
        snapshot: StopControlSnapshot
    ) -> [StopSignalTarget] {
        let live = revalidate(plan: plan, snapshot: snapshot)
        let liveTargets = live.targetsLeafToRoot
        let targetIdentities = Set(liveTargets.map(\.identity))
        let grouped = Dictionary(grouping: liveTargets, by: \.processGroupID)
        var result: [StopSignalTarget] = []

        for groupID in grouped.keys.sorted() {
            let targets = grouped[groupID] ?? []
            let liveMembers = snapshot.processes.filter { $0.processGroupID == groupID }
            let memberIdentities = Set(liveMembers.map { $0.process.identity })
            let groupIsSafe = groupID > 1
                && groupID != snapshot.callerProcessGroupID
                && liveMembers.count == memberIdentities.count
                && memberIdentities.isSubset(of: targetIdentities)
                && liveMembers.allSatisfy {
                    $0.process.identity.uid == effectiveUID
                        && !$0.role.isProtected
                        && !snapshot.protectedIdentities.contains($0.process.identity)
                }
            if groupIsSafe {
                result.append(.processGroup(groupID))
            } else {
                result.append(contentsOf: targets.sorted(by: StopPlan.leafFirst).map {
                    .process($0.identity)
                })
            }
        }
        return result
    }

    private func unsafeReason(
        for process: StopControlProcess,
        snapshot: StopControlSnapshot
    ) -> StopExclusionReason? {
        let identity = process.process.identity
        if identity.pid <= 1 { return .reservedPID }
        if identity.uid != effectiveUID { return .otherUID }
        if process.processGroupID <= 1 { return .invalidProcessGroup }
        if snapshot.protectedIdentities.contains(identity) { return .explicitlyProtected }
        if process.role == .externalTerminal { return .externalProcess }
        if process.role.isProtected { return .protectedRole }
        return nil
    }

    private func ancestryFailureReason(
        target: StopTarget,
        current: StopControlProcess,
        root: ProcessIdentity,
        byIdentity: [ProcessIdentity: [StopControlProcess]],
        byPID: [Int32: [StopControlProcess]],
        ancestryEvidence: [StopTarget],
        snapshot: StopControlSnapshot,
    ) -> StopExclusionReason? {
        let groupedEvidence = Dictionary(grouping: ancestryEvidence, by: \.identity)
        guard groupedEvidence.values.allSatisfy({ $0.count == 1 }) else {
            return .changedAncestry
        }
        let evidenceByIdentity = groupedEvidence.compactMapValues(\.first)
        var childEvidence = target
        var childCurrent = current
        var visited: Set<ProcessIdentity> = []

        while let originalParent = childEvidence.originalParentIdentity {
            guard visited.insert(childEvidence.identity).inserted else {
                return .changedAncestry
            }
            let parentMatches = byIdentity[originalParent] ?? []
            if parentMatches.count == 1, byPID[originalParent.pid]?.count == 1 {
                guard childCurrent.process.parentPID == originalParent.pid,
                      let parentEvidence = evidenceByIdentity[originalParent] else {
                    return .changedAncestry
                }
                let parentCurrent = parentMatches[0]
                if unsafeReason(for: parentCurrent, snapshot: snapshot) != nil {
                    return .unsafeAncestor
                }
                childEvidence = parentEvidence
                childCurrent = parentCurrent
                continue
            }

            guard parentMatches.isEmpty,
                  byPID[originalParent.pid]?.isEmpty != false else {
                return .changedAncestry
            }
            if childCurrent.process.parentPID == 1 {
                let launchdEntries = byPID[1] ?? []
                return launchdEntries.isEmpty || launchdEntries.allSatisfy { $0.role == .launchd }
                    ? nil
                    : .changedAncestry
            }
            // Adopted by the user's `systemd` on Linux (task 428), as by
            // launchd: the snapshot names it among its adopters, and it is
            // not in the table of our own processes; whatever of ours is on
            // its number is launchd's kind or the ancestry changed.
            if snapshot.adopters.contains(childCurrent.process.parentPID) {
                let entries = byPID[childCurrent.process.parentPID] ?? []
                return entries.allSatisfy { $0.role == .launchd } ? nil : .changedAncestry
            }
            if let rootEvidence = evidenceByIdentity[root],
               childCurrent.process.parentPID == rootEvidence.originalParentPID,
               byPID[rootEvidence.originalParentPID]?.isEmpty != false {
                return nil
            }
            guard let survivingAncestor = originalAncestor(
                of: originalParent,
                withPID: childCurrent.process.parentPID,
                evidenceByIdentity: evidenceByIdentity
            ),
                let ancestorMatches = byIdentity[survivingAncestor.identity],
                ancestorMatches.count == 1,
                byPID[survivingAncestor.identity.pid]?.count == 1 else {
                return .changedAncestry
            }
            let ancestorCurrent = ancestorMatches[0]
            if unsafeReason(for: ancestorCurrent, snapshot: snapshot) != nil {
                return .unsafeAncestor
            }
            childEvidence = survivingAncestor
            childCurrent = ancestorCurrent
        }
        return childEvidence.identity == root ? nil : .changedAncestry
    }

    private func originalAncestor(
        of identity: ProcessIdentity,
        withPID pid: Int32,
        evidenceByIdentity: [ProcessIdentity: StopTarget]
    ) -> StopTarget? {
        var nextIdentity: ProcessIdentity? = identity
        var visited: Set<ProcessIdentity> = []
        while let identity = nextIdentity,
              visited.insert(identity).inserted,
              let evidence = evidenceByIdentity[identity] {
            if evidence.identity.pid == pid { return evidence }
            nextIdentity = evidence.originalParentIdentity
        }
        return nil
    }

    private func newDescendantExclusions(
        plan: StopPlan,
        snapshot: StopControlSnapshot,
        plannedIdentities: Set<ProcessIdentity>
    ) -> [StopExclusion] {
        var parentPIDs = Set(plannedIdentities.map(\.pid))
        let plannedPIDs = parentPIDs
        var added = true
        var exclusions: [StopExclusion] = []
        while added {
            added = false
            for process in snapshot.processes
                where parentPIDs.contains(process.process.parentPID)
                    && !plannedIdentities.contains(process.process.identity)
                    && !plannedPIDs.contains(process.process.identity.pid)
                    && !exclusions.contains(where: { $0.identity == process.process.identity }) {
                exclusions.append(StopExclusion(
                    identity: process.process.identity,
                    reason: .newDescendant
                ))
                parentPIDs.insert(process.process.identity.pid)
                added = true
            }
        }
        return exclusions
    }

    private func hasReachableCycle(
        rootPID: Int32,
        processes: [StopControlProcess]
    ) -> Bool {
        let childrenByPID = Dictionary(grouping: processes, by: { $0.process.parentPID })
        var visiting = Set<Int32>()
        var visited = Set<Int32>()

        func visit(_ pid: Int32) -> Bool {
            if visiting.contains(pid) { return true }
            if visited.contains(pid) { return false }
            visiting.insert(pid)
            for child in childrenByPID[pid] ?? [] {
                if visit(child.process.identity.pid) { return true }
            }
            visiting.remove(pid)
            visited.insert(pid)
            return false
        }
        return visit(rootPID)
    }

    private func deduplicated(_ exclusions: [StopExclusion]) -> [StopExclusion] {
        var seen = Set<StopExclusion>()
        return exclusions.filter { seen.insert($0).inserted }
            .prefix(StopResult.maximumRecordedEntries).map { $0 }
    }

    private func rejected(_ reason: StopExclusionReason) -> StopValidation {
        StopValidation(plan: nil, exclusions: [], rejection: reason)
    }

    private func controlProcessOrder(_ lhs: StopControlProcess, _ rhs: StopControlProcess) -> Bool {
        if lhs.process.identity.pid != rhs.process.identity.pid {
            return lhs.process.identity.pid < rhs.process.identity.pid
        }
        return lhs.process.identity.startTime < rhs.process.identity.startTime
    }
}
