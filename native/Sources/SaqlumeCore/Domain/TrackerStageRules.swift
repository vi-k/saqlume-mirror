import Foundation

/// The stage keys of an item's header the stage rules read and write. A key
/// that is not a stage key (`TrackerStageRules.isKey`) counts as absent: a
/// `stage` with one is no stage, a list loses it.
struct TrackerStageState: Equatable, Sendable {
    var stage: String?
    var entered: [String]
    var skipped: [String]
    var accepted: String?
    var atGate: String?
    /// The header's `workflow` mark: the item lives by the stage rules.
    var marked: Bool
    /// The header's `cleared`: the gates that hold once entered (the trial)
    /// the item left forward on the owner's acceptance, and has not entered
    /// or been returned from since (task 188).
    var cleared: [String] = []
}

/// Why the stage rules refuse a step. The desk names the item and turns it
/// into a `TrackerRefusal`.
enum TrackerStageRefusal: Error, Equatable, Sendable {
    /// The item waits for the owner at gate `key` ("" when it is on no stage
    /// yet), or hands over where no gate holds.
    case gate(String)
    /// The item waits for the owner at `key`, the first stage of its cycle,
    /// or on review on no stage yet (""): there is no stage to step back to.
    case noWayBack(String)
    /// Stage `key` cannot be passed over: it is not optional, it was entered
    /// before, or no reason (at most 500 characters) was given.
    case stageSkip(String)
    /// Stage `key` is a gate and the item is interactive: the session
    /// enters it and hands over, the owner decides (task 116).
    case gateSkip(String)
    /// Required stage `key` is behind the item and it never went through
    /// it (the workflow changed since): the session goes back to it first
    /// (task 116).
    case stageMissed(String)
    /// A session closes a task with the mark on its last stage only.
    case stageNotLast
    /// The cycle has no stage `key`.
    case noSuchStage(String)
    /// The item moves after `take_task`, not while open or returned.
    case notHeld
    /// The owner's press is about a wait or a stage that is no longer there.
    case stageStale
}

/// The rules of stages and gates, with no disk: what `set_stage`, `set_task
/// review`, `set_task done` and the owner's "Return" may do to an item's
/// stage keys. The source is `tool/tracker_model/TrackerStages.tla` and the
/// design `docs/records/2026-11-30-tracker-stages-design.md` ("Transitions",
/// "Status and stage", "Gates").
enum TrackerStageRules {
    /// The longest reason for skipping stages, in characters.
    static let longestReason = 500

    /// Whether [text] is a stage key: `^[a-z0-9][a-z0-9-]{0,39}$`.
    static func isKey(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard (1...TrackerWorkflow.longestID).contains(scalars.count) else { return false }
        func plain(_ c: Unicode.Scalar) -> Bool { (c >= "a" && c <= "z") || (c >= "0" && c <= "9") }
        return plain(scalars[0]) && scalars.dropFirst().allSatisfy { plain($0) || $0 == "-" }
    }

    /// The stage keys of a header, each one that is no stage key left out.
    static func state(of doc: TrackerDocument) -> TrackerStageState {
        func key(_ value: String?) -> String? { value.flatMap { isKey($0) ? $0 : nil } }
        return TrackerStageState(
            stage: key(doc.stage), entered: doc.entered.filter(isKey),
            skipped: doc.skipped.filter(isKey), accepted: key(doc.accepted),
            atGate: key(doc.atGate), marked: doc.workflowMark, cleared: doc.cleared.filter(isKey))
    }

    /// [next]'s `cleared` once the item leaves [from]'s stage for [to]
    /// (task 188): a gate that holds once entered, left forward on the
    /// owner's acceptance, comes in; the stage entered goes out, an old
    /// acceptance no longer speaking for it. The stage left going back is
    /// not in it: it went out on the entry, so the owner sending the item
    /// back from the trial leaves it out.
    private static func clearing(
        _ next: inout TrackerStageState, from: TrackerStageState, to: String, forward: Bool,
        cycle: TrackerCycle
    ) {
        if forward, let left = from.stage, from.accepted == left, cycle.stage(left)?.gateOnEntry == true,
            !next.cleared.contains(left)
        {
            next.cleared.append(left)
        }
        next.cleared.removeAll { $0 == to }
    }

    /// Whether the item lives by the stage rules: it has the mark, or a
    /// stage (a model's `Signed`). An old task without either lives by the
    /// rules from before the stages.
    static func signed(_ state: TrackerStageState) -> Bool {
        state.marked || state.stage != nil
    }

    /// Whether a step from [from] to [to] goes back: to an earlier stage, or
    /// from a stage the cycle no longer has. Such a step withdraws a wait.
    static func isBack(from: TrackerStageState, to: String, cycle: TrackerCycle) -> Bool {
        guard let stage = from.stage, let target = cycle.index(of: to) else { return false }
        guard let current = cycle.index(of: stage) else { return true }
        return target < current
    }

    /// `set_stage`: the state after a step to stage [to]. `status` is the
    /// task's, nil for an epic or a release, whose wait is `atGate`.
    ///
    /// Forward goes only while working and not at a gate: leaving a gate
    /// the item entered waits in interactive (the mode now, at the exit)
    /// for the owner's acceptance since the entry, and every stage passed
    /// over is optional, never entered, and needs a reason; in interactive
    /// (the mode now) none of them is a gate but one that holds only once
    /// entered, `gate: entered`, or one in [ownerSkips]: the stages the
    /// owner's words name on the step that leaves a gate on those words
    /// (tasks 116, 121 and 127, the model's GateNotSkippedInInteractive,
    /// OnEntry and named), which may have been entered before (task 170,
    /// SkipOnlyOptionalUnentered). Back goes to
    /// any earlier stage from working or review: `entered` keeps growing,
    /// `skipped` keeps only the stages of the cycle before the target, and
    /// `accepted` and `atGate` go. A current stage the cycle no longer has
    /// lets any stage in. The step writes the mark.
    ///
    /// While the item waits (a task on review, an epic at its gate) no step
    /// forward goes: a step back withdraws the wait, and so does a step to
    /// the stage it waits on, the item at work there again with no
    /// acceptance (the owner's word 2026-12-10: what they ask to redo at a
    /// gate is redone on it, not by way of an earlier stage). Not on the
    /// last stage, nor a release's: a redo there goes back, so the review
    /// and the checks, a release's build, come again after it. An `atGate` or `accepted` on a key that is no longer a
    /// gate of [cycle] (the file changed) holds nothing, and the step drops
    /// it (the design's "Файл сменили посреди работы").
    ///
    /// A release's gate before its last stage holds in any mode, entered or
    /// not (`holdsInAuto`), and the step off it onto the last stage keeps
    /// `accepted`: the owner's permission to publish, which the closing
    /// reads (the model's PublishGateHeldInAuto).
    static func move(
        from: TrackerStageState, to: String, skip: String?, mode: TrackerMode, cycle: TrackerCycle,
        status: TrackerStatus? = .working, kind: TrackerCycleKind = .task, ownerSkips: Set<String> = []
    ) -> Result<TrackerStageState, TrackerStageRefusal> {
        guard let target = cycle.index(of: to) else { return .failure(.noSuchStage(to)) }
        if let status, status != .working, status != .review { return .failure(.notHeld) }
        var next = from
        next.marked = true
        if let gate = next.atGate, !isGate(gate, in: cycle) { next.atGate = nil }
        if let key = next.accepted, !isGate(key, in: cycle) { next.accepted = nil }
        let current = from.stage.flatMap { cycle.index(of: $0) }
        let waits = status == .review || next.atGate != nil
        if from.stage == to {
            if waits {
                guard kind != .release, current != cycle.stages.count - 1 else {
                    return .failure(waiting(from, at: current, gate: next.atGate))
                }
                next.accepted = nil
                next.atGate = nil
            }
            return .success(next)
        }
        if isBack(from: from, to: to, cycle: cycle) {
            clearing(&next, from: from, to: to, forward: false, cycle: cycle)
            next.stage = to
            if !next.entered.contains(to) { next.entered.append(to) }
            next.skipped = skippedBefore(target, of: next, cycle: cycle)
            next.accepted = nil
            next.atGate = nil
            return .success(next)
        }
        // Forward: from the stage the item is on, or from before the first.
        if waits { return .failure(waiting(from, at: current, gate: next.atGate)) }
        if let stage = from.stage, let index = current, cycle.stages[index].gate, next.accepted != stage,
           publishes(index, cycle: cycle, kind: kind)
            || (from.entered.contains(stage) && mode == .interactive)
        {
            return .failure(.gate(stage))
        }
        // A required stage behind it never gone through holds the step
        // (task 116). Only the owner's acceptance of a release's publish gate
        // goes past it: a release put on that gate by hand publishes on
        // their word; accepting any other gate says nothing of the missed
        // stage.
        let publishAccepted =
            next.accepted != nil && next.accepted == from.stage
            && current.map { publishes($0, cycle: cycle, kind: kind) } == true
        if !publishAccepted, let key = missedBehind(from, cycle: cycle) {
            return .failure(.stageMissed(key))
        }
        let passed = Array(cycle.stages[((current ?? -1) + 1)..<target])
        // A stage the item entered before is passed over only when the
        // owner's words name it: a session may have stepped onto it by
        // mistake and back (task 170, the owner's word of 2026-12-07).
        // Nor does a session pass over one it entered, but the trial the
        // owner accepted on this path (`cleared`): with a reason, as one
        // never entered (task 188).
        for stage in passed
        where !stage.optional
            || (from.entered.contains(stage.id) && !ownerSkips.contains(stage.id)
                && !acceptedBefore(stage, in: from))
        {
            return .failure(.stageSkip(stage.id))
        }
        // In interactive a gate is the owner's to pass, whatever the reason
        // (task 116): the session enters it and hands over there. A gate
        // that holds only once entered (the trial) is passed over with a
        // reason as an optional stage (task 121).
        // A gate the owner's words name, on the step that leaves a gate on
        // those words ([ownerSkips]), is passed over as the trial is (task
        // 127).
        for stage in passed
        where stage.gate && !stage.gateOnEntry && mode == .interactive && !ownerSkips.contains(stage.id) {
            return .failure(.gateSkip(stage.id))
        }
        if let first = passed.first {
            let reason = (skip ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reason.isEmpty, reason.count <= longestReason else {
                return .failure(.stageSkip(first.id))
            }
        }
        clearing(&next, from: from, to: to, forward: true, cycle: cycle)
        next.stage = to
        if !next.entered.contains(to) { next.entered.append(to) }
        for stage in passed where !next.skipped.contains(stage.id) { next.skipped.append(stage.id) }
        // Off a release's publish gate the acceptance stays: it lets the
        // release publish and close.
        if !(kind == .release && target == cycle.stages.count - 1) { next.accepted = nil }
        return .success(next)
    }

    /// The first required stage behind the item's stage that it neither
    /// entered nor skipped (missed: the workflow file changed since, a stage
    /// added or moved behind it). A step forward waits for it, after the gate
    /// the item is on and unless the owner accepted a release's publish
    /// gate; handing over on the last stage does not, the owner sees it
    /// there. A missed optional stage, a gate too, holds nothing: the window
    /// shows it, and going back to it would make the owner accept again the
    /// gates after it (the review of task 116, finding 2). Nil when there is
    /// none, and on a stage the cycle lacks, where any stage lets the item
    /// in. The model has such a stage since task 104 (a task's type took it
    /// out, `Off`), where its StageOK lets any stage in too; the missed
    /// stage behind is the code's rule (task 116).
    static func missedBehind(_ state: TrackerStageState, cycle: TrackerCycle) -> String? {
        guard let stage = state.stage, let index = cycle.index(of: stage) else { return nil }
        let behind = cycle.stages[..<index]
        return behind.first { stage in
            !stage.optional && !state.entered.contains(stage.id) && !state.skipped.contains(stage.id)
        }?.id
    }

    /// Whether gate [index] of [cycle] holds in auto too: the last stage
    /// (acceptance is the owner's in any mode), and a release's gate before
    /// its last, which lets it publish (the design's «Цикл выпуска»).
    static func holdsInAuto(_ index: Int, cycle: TrackerCycle, kind: TrackerCycleKind) -> Bool {
        index == cycle.stages.count - 1 || publishes(index, cycle: cycle, kind: kind)
    }

    /// Whether stage [index] of [cycle] is a release's gate before its last
    /// stage: the owner's acceptance of the composition, held in any mode.
    static func publishes(_ index: Int, cycle: TrackerCycle, kind: TrackerCycleKind) -> Bool {
        kind == .release && index == cycle.stages.count - 2 && cycle.stages[index].gate
    }

    /// The stem of a word of a stage's name (task 127): in lower
    /// case, «ё» as «е», the vowels, «й» and «ь» at its end cut off, and
    /// then an English plural «s».
    static func stem(of part: String) -> String {
        let soft = Set("aeiouyаеиоуыэюяйь")
        var stem = String(fold(Substring(part)).reversed().drop(while: { soft.contains($0) }).reversed())
        if stem.count > 3, stem.hasSuffix("s") { stem.removeLast() }
        return stem
    }

    /// The word [text] in lower case with «ё» as «е».
    private static func fold(_ text: Substring) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// The words of [text]: runs of letters, digits and dashes.
    static func wordRanges(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start: String.Index?
        var at = text.startIndex
        while at < text.endIndex {
            let c = text[at]
            if c.isLetter || c.isNumber || c == "-" {
                if start == nil { start = at }
            } else if let from = start {
                out.append(from..<at)
                start = nil
            }
            at = text.index(after: at)
        }
        if let from = start { out.append(from..<text.endIndex) }
        return out
    }

    /// Whether [key] is a gate of [cycle]: one the cycle no longer has is not.
    static func isGate(_ key: String, in cycle: TrackerCycle) -> Bool {
        cycle.stage(key)?.gate == true
    }

    /// Why an item that waits for the owner (at [gate] for an epic, on
    /// review for a task) takes no step but back: its first stage, or no
    /// stage yet, has none behind it to step back to.
    private static func waiting(
        _ from: TrackerStageState, at current: Int?, gate: String?
    ) -> TrackerStageRefusal {
        guard let stage = from.stage else { return .noWayBack("") }
        let key = gate ?? stage
        return current == 0 ? .noWayBack(key) : .gate(key)
    }

    /// `set_task review` of a session: a task hands over on a gate in
    /// interactive or on the last stage; an epic or a release waits at a
    /// gate (`atGate`), once, on the last stage in auto too, and a release
    /// at its gate before the last in auto too (`holdsInAuto`). A task
    /// without the mark or a stage hands over as before the stages. A
    /// release whose handing over no longer holds ([anew]: its composition
    /// changed since, or it was handed over before the handing named one,
    /// task 290) is handed over at its gate again.
    static func review(
        _ state: TrackerStageState, mode: TrackerMode, cycle: TrackerCycle, kind: TrackerCycleKind,
        anew: Bool = false
    ) -> Result<TrackerStageState, TrackerStageRefusal> {
        let atGate = kind != .task
        if !atGate, !signed(state) { return .success(state) }
        // An at_gate on a key no longer a gate holds nothing (the file
        // changed): the epic hands over anew.
        if atGate, let gate = state.atGate, isGate(gate, in: cycle), !(kind == .release && anew && state.stage == gate) {
            return .failure(.gate(gate))
        }
        guard let key = state.stage, let index = cycle.index(of: key) else {
            return .failure(.gate(state.stage ?? ""))
        }
        let stage = cycle.stages[index]
        let holds = stage.gate && (mode == .interactive || holdsInAuto(index, cycle: cycle, kind: kind))
        guard index == cycle.stages.count - 1 || holds else { return .failure(.gate(key)) }
        if atGate {
            guard stage.gate else { return .failure(.gate(key)) }
            var next = state
            next.atGate = key
            return .success(next)
        }
        return .success(state)
    }

    /// `set_task done` of a session: a task with the mark closes on the last
    /// stage of its cycle only. The state does not change.
    static func done(
        _ state: TrackerStageState, cycle: TrackerCycle
    ) -> Result<TrackerStageState, TrackerStageRefusal> {
        guard signed(state) else { return .success(state) }
        return state.stage == cycle.last.id ? .success(state) : .failure(.stageNotLast)
    }

    /// The owner's "Return" to stage [to]: the current stage or one before
    /// it, a skipped one too; any stage of the cycle when the current one is
    /// no longer in it. The item enters the stage as on a step back.
    static func returning(
        from: TrackerStageState, to: String, cycle: TrackerCycle
    ) -> Result<TrackerStageState, TrackerStageRefusal> {
        guard let target = cycle.index(of: to) else { return .failure(.noSuchStage(to)) }
        guard let stage = from.stage else { return .failure(.stageStale) }
        let current = cycle.index(of: stage)
        if let current, target > current { return .failure(.stageStale) }
        var next = from
        next.marked = true
        clearing(&next, from: from, to: to, forward: false, cycle: cycle)
        next.stage = to
        if !next.entered.contains(to) { next.entered.append(to) }
        next.skipped = skippedBefore(target, of: next, cycle: cycle)
        next.accepted = nil
        next.atGate = nil
        return .success(next)
    }

    /// Whether [stage] is a gate that holds once entered which the owner
    /// accepted on [state]'s path (`cleared`): a session passes over it
    /// with a reason though the item entered it (task 188).
    static func acceptedBefore(_ stage: TrackerStage, in state: TrackerStageState) -> Bool {
        stage.gateOnEntry && state.cleared.contains(stage.id)
    }

    /// What stays skipped on a step back or a Return onto stage [target] of
    /// [cycle]: the skipped stages before it in the whole cycle's order. From
    /// a stage the cycle lacks too. A skipped stage a task's type leaves out
    /// stays when it lies behind: the type may put it back, and its skip
    /// with its reason still holds there; one ahead goes, or it would show
    /// skipped ahead of the task (task 104 and its review, the model's
    /// SkippedOnlyBehind). A key the file no longer has goes.
    private static func skippedBefore(
        _ target: Int, of state: TrackerStageState, cycle: TrackerCycle
    ) -> [String] {
        let key = cycle.stages[target].id
        let at = cycle.order.firstIndex(of: key) ?? 0
        let before = Set(cycle.order[..<at])
        return state.skipped.filter { before.contains($0) }
    }

    /// The gate a change to auto lets go of: [key], a task's stage on review
    /// or an epic's or a release's `atGate`, when it is a gate of [cycle]
    /// that does not hold in auto (`holdsInAuto`: the last stage, a
    /// release's gate before it; the model's Mode). A key the cycle no
    /// longer has passes too when [unknownToo]: an `at_gate` there no longer
    /// holds. Nil when nothing waits there.
    static func passesInAuto(
        _ key: String?, cycle: TrackerCycle, kind: TrackerCycleKind = .task, unknownToo: Bool = false
    ) -> String? {
        guard let key else { return nil }
        guard let index = cycle.index(of: key) else { return unknownToo ? key : nil }
        let stage = cycle.stages[index]
        return stage.gate && !holdsInAuto(index, cycle: cycle, kind: kind) ? key : nil
    }
}

extension TrackerWorkflowChoice {
    /// The standard workflow in [language], as if no file were found: the
    /// build of the standard level alone (task 424), its task cycle the
    /// feature's.
    static func standard(_ language: AppLanguage.Resolved) -> TrackerWorkflowChoice {
        let level = TrackerTypeLevel.standard(language, workflowPath: "workflow-standard.md")
        let built = TrackerTypeBuild.build([level], language: language)
        return TrackerWorkflowChoice(
            workflow: TrackerWorkflowStandard.workflow(language), origin: .standard, files: [], standardIsNewer: false,
            types: built.types, offered: built.offered, language: language)
    }
}
