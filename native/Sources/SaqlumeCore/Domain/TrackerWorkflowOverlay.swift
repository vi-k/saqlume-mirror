import Foundation

/// A workflow file that is an addition to its base instead of a full copy:
/// its sections add to, replace or drop the stages of the base, or put new
/// ones next to them. `parse` reads the text alone; `applied(to:)` composes it
/// over a base and checks the result by the rules of a full file.
struct TrackerWorkflowOverlay: Equatable, Sendable {
    /// The parse-time problems only; composing adds its own to the result.
    let warnings: [TrackerWorkflowIssue]
    /// The list of types its task heading names (`# Задача {types: …}`,
    /// task 424), which stands over the base's; nil without one.
    let offered: [TrackerTypeKey]?
    /// The sign and colour its task heading names (task 424), nil without
    /// either: the feature's when this file is the feature's of its level.
    let taskLook: TrackerTypeHeader?
    /// How it names the project's sessions (`# Sessions`, task 496); its
    /// base's is not its own.
    let sessions: TrackerSessionNaming?
    /// The project's other repositories it lists (`# Repositories`, task
    /// 469), as [sessions].
    let repositories: TrackerRepositories?
    /// What it does to what a session without a task is told (`# Without a
    /// task`, task 612), nil without the heading.
    let noTask: TrackerNoTask?

    fileprivate let firstThing: String
    fileprivate let releases: TrackerReleases?
    fileprivate let cycles: [TrackerCycleKind: Cycle]

    /// One `#` heading of the addition with the sections under it.
    fileprivate struct Cycle: Equatable, Sendable {
        let line: Int
        var sections: [Section] = []
        var events: [Event] = []
        /// The fields under the epic heading and those of the base it takes
        /// away (task 492).
        var fields: [TrackerTypeField] = []
        var fieldDrops: [TrackerTypeFieldDrop] = []
    }

    /// A stage section: what the heading says about itself, not yet what it
    /// does to a base.
    fileprivate struct Section: Equatable, Sendable {
        let line: Int
        let name: String
        let id: String?
        let gate: Bool
        /// `gate: entered`; set only with `gate`, so `isEmpty` reads `gate`.
        let gateOnEntry: Bool
        let optional: Bool
        let replace: Bool
        let drop: Bool
        let after: String?
        let before: String?
        let text: String
        /// `except`, nil without the tag, and the texts of the section's type
        /// sections (task 104); both only in the task cycle.
        let except: Set<TrackerTaskType>?
        let typeTexts: [TrackerTaskType: String]
        /// The text of its `{brief}` section (task 388); in the task cycle.
        let brief: String
        /// The text of its `{judge}` section (task 389), as `brief`.
        let judge: String
        /// Its `{agents}` section (task 390), as `brief`.
        let agents: ReviewAgents
        /// `rounds` and `limit`, nil without the tag; only in the task cycle
        /// (task 72). Unlike `gate` and `optional`, a section changes them
        /// without `replace`: a limit is the stage's setting, not its shape.
        let rounds: TrackerLimitTag?
        let limit: TrackerLimitTag?
        /// `findings` (task 269), like a limit set without `replace`.
        var findings = false
        /// `accept`, nil without the tag (task 256). Like a limit, a
        /// section sets it without `replace`: how the name is said is the
        /// stage's setting too.
        let accept: String?

        /// What the section is called in a message.
        var label: String { id ?? name }

        /// A skeleton heading: nothing but the stage it points at. It never
        /// creates or changes anything.
        var isEmpty: Bool {
            text.isEmpty && !gate && !optional && !replace && !drop && after == nil
                && before == nil && except == nil && typeTexts.isEmpty && brief.isEmpty && judge.isEmpty && agents.isEmpty
                && rounds == nil && limit == nil && !findings && accept == nil
        }

        /// The limits the section gives a stage of its own.
        var limits: TrackerStageLimit {
            TrackerStageLimit.none.over(rounds: rounds, limit: limit, findings: findings)
        }
    }

    fileprivate struct Event: Equatable, Sendable {
        let line: Int
        let event: TrackerEvent
        let replace: Bool
        let drop: Bool
        let after: String?
        let before: String?
        let text: String

        var isEmpty: Bool { text.isEmpty && !replace && !drop && after == nil && before == nil }
    }

    /// Parses the text, or names the first fatal problem and its line, and
    /// a code block left open after it (task 169's review). The mark is not
    /// looked at: `TrackerWorkflowDocument` decides by it.
    static func parse(_ text: String, scan known: TrackerWorkflowScan? = nil)
        -> Result<TrackerWorkflowOverlay, TrackerWorkflowIssue>
    {
        guard text.utf8.count <= TrackerWorkflow.maximumBytes else {
            return .failure(
                TrackerWorkflowIssue(
                    line: 1,
                    message: "The file is longer than \(TrackerWorkflow.maximumBytes) bytes."))
        }
        let scan = known ?? TrackerWorkflowScan(text)
        return parsing(scan).mapError { $0.naming(openFenceAt: scan.openFence.map { $0.line + 1 }) }
    }

    private static func parsing(_ scan: TrackerWorkflowScan)
        -> Result<TrackerWorkflowOverlay, TrackerWorkflowIssue>
    {
        var warnings = scan.warnings
        func warn(_ line: Int, _ message: String) {
            warnings.append(TrackerWorkflowIssue(line: line, message: message))
        }
        func fail(_ line: Int, _ message: String)
            -> Result<TrackerWorkflowOverlay, TrackerWorkflowIssue>
        {
            .failure(TrackerWorkflowIssue(line: line, message: message))
        }

        var cycles: [TrackerCycleKind: Cycle] = [:]
        var releases: TrackerReleases?
        var offered: [TrackerTypeKey]?
        var taskLook: TrackerTypeHeader?
        var sessions: TrackerSessionNaming?
        var repositories: TrackerRepositories?
        var noTask: TrackerNoTask?
        var current: (kind: TrackerCycleKind, cycle: Cycle)?
        var skipping = false
        var inNoTask = false

        for heading in scan.headings {
            if heading.level == 1 {
                if let done = current { cycles[done.kind] = done.cycle }
                current = nil
                skipping = false
                inNoTask = false
                if TrackerNoTask.isHeading(heading) {
                    skipping = true
                    inNoTask = true
                    if noTask == nil {
                        noTask = TrackerNoTask.read(heading, warn: warn)
                    } else {
                        warn(heading.line, TrackerNoTask.describedTwice)
                    }
                    continue
                }
                if TrackerSessionNaming.isHeading(heading) {
                    skipping = true
                    if sessions == nil {
                        sessions = TrackerSessionNaming.read(heading, warn: warn)
                    } else {
                        warn(heading.line, TrackerSessionNaming.describedTwice)
                    }
                    continue
                }
                if TrackerRepositories.isHeading(heading) {
                    skipping = true
                    if repositories == nil {
                        repositories = TrackerRepositories.read(heading, warn: warn)
                    } else {
                        warn(heading.line, TrackerRepositories.describedTwice)
                    }
                    continue
                }
                guard let named = TrackerWorkflowReading.cycle(heading, warn: warn) else {
                    skipping = true
                    continue
                }
                let kind = named.kind
                if cycles[kind] != nil {
                    return fail(heading.line, TrackerWorkflowReading.describedTwice(kind))
                }
                if let mode = named.releases { releases = mode }
                if kind == .task {
                    offered = named.offered
                    taskLook = named.look
                }
                var cycle = Cycle(line: heading.line)
                TrackerWorkflowReading.warnTypeSectionsInCycle(heading, of: kind, warn: warn)
                if kind == .epic {
                    (cycle.fields, cycle.fieldDrops) = TrackerTypeField.declared(in: heading.chunks, warn: warn)
                }
                current = (kind, cycle)
                continue
            }

            guard !skipping, var open = current else {
                if inNoTask { warn(heading.line, TrackerNoTask.unread(heading)) }
                if !skipping { TrackerWorkflowReading.warnBeforeCycles(heading, warn: warn) }
                continue
            }
            var replace = false
            var drop = false
            var after: String?
            var before: String?
            let tags = TrackerWorkflowReading.sectionTags(heading, warn: warn) { tag in
                switch tag.key {
                case "replace": replace = true
                case "drop": drop = true
                case "after", "before":
                    guard let value = tag.value, !value.isEmpty else {
                        warn(heading.line, "The tag \(tag.key) needs a stage; it is ignored.")
                        return true
                    }
                    if tag.key == "after" { after = value } else { before = value }
                default: return false
                }
                return true
            }
            let typed = open.kind == .task && !tags.isEvent
            if tags.except != nil, open.kind != .task, !tags.isEvent {
                warn(heading.line, "except is read in the task cycle alone; ignored.")
            }
            if tags.limits, open.kind != .task, !tags.isEvent {
                warn(heading.line, TrackerWorkflowReading.limitsOutsideTasks)
            }
            let texts = TrackerWorkflowReading.texts(heading, typed: typed, warn: warn)
            let text = texts.text
            if tags.isEvent {
                guard let event = TrackerWorkflowReading.event(tags, line: heading.line, warn: warn)
                else { continue }
                if open.cycle.events.contains(where: { $0.event == event }) {
                    return .failure(TrackerWorkflowReading.eventTwice(event, line: heading.line))
                }
                open.cycle.events.append(
                    Event(
                        line: heading.line, event: event, replace: replace, drop: drop,
                        after: after, before: before, text: text))
                current = open
                continue
            }

            if let issue = TrackerWorkflowReading.nameIssue(heading) { return .failure(issue) }
            // A section that finds its stage needs no key of its own.
            if let id = tags.id {
                if let issue = TrackerWorkflowReading.keyIssue(id, line: heading.line) {
                    return .failure(issue)
                }
            } else if after != nil || before != nil,
                let issue = TrackerWorkflowReading.keyIssue(
                    TrackerSlug.make(heading.name), line: heading.line)
            {
                return .failure(issue)
            }
            open.cycle.sections.append(
                Section(
                    line: heading.line, name: heading.name, id: tags.id, gate: tags.gate,
                    gateOnEntry: tags.gateOnEntry,
                    optional: tags.optional, replace: replace, drop: drop, after: after,
                    before: before, text: text, except: typed ? tags.except : nil,
                    typeTexts: texts.types, brief: texts.brief, judge: texts.judge, agents: texts.agents,
                    rounds: typed ? tags.rounds : nil,
                    limit: typed ? tags.limit : nil, findings: typed && tags.findings,
                    accept: tags.accept))
            current = open
        }
        if let done = current { cycles[done.kind] = done.cycle }

        return .success(
            TrackerWorkflowOverlay(
                warnings: warnings, offered: offered, taskLook: taskLook, sessions: sessions,
                repositories: repositories, noTask: noTask, firstThing: TrackerWorkflowScan.joined(scan.preamble),
                releases: releases, cycles: cycles))
    }

    /// This addition with [more] parse-time problems among its own, in the
    /// order of their lines: a type's file says those of its header
    /// (`TrackerTypeFile`, task 424).
    func warning(_ more: [TrackerWorkflowIssue]) -> TrackerWorkflowOverlay {
        TrackerWorkflowOverlay(
            warnings: TrackerWorkflowIssue.byLine(warnings + more), offered: offered, taskLook: taskLook,
            sessions: sessions, repositories: repositories, noTask: noTask, firstThing: firstThing,
            releases: releases, cycles: cycles)
    }

    // MARK: - Composing

    /// The base with this addition laid over it, or the first rule the result
    /// breaks. Warnings are the addition's: its parse and its composing, not
    /// the base's. Stage lines point into the addition.
    /// A code block left open is not named in the problem here: the
    /// addition's warnings, shown beside it, already say so.
    func applied(to base: TrackerWorkflow) -> Result<TrackerWorkflow, TrackerWorkflowIssue> {
        var warnings = self.warnings
        var composed: [TrackerCycleKind: TrackerCycle] = [:]
        for kind in [TrackerCycleKind.task, .epic, .release] {
            switch compose(kind, over: base.cycles[kind], warnings: &warnings) {
            case .success(let cycle): composed[kind] = cycle
            case .failure(let issue): return .failure(issue)
            }
        }

        let epicFields = composedEpicFields(over: base.epicFields, of: composed[.epic], warnings: &warnings)
        let mode: TrackerReleases
        if composed[.release] == nil {
            mode = .none
        } else if base.cycles[.release] != nil {
            mode = releases ?? base.releases
        } else {
            mode = releases ?? .accumulate
        }
        let told =
            noTask.map { own in
                own.over(
                    base.noTask, append: Self.append,
                    warn: { warnings.append(TrackerWorkflowIssue(line: $0, message: $1)) })
            } ?? base.noTask
        return .success(
            TrackerWorkflow(
                version: base.version,
                firstThing: Self.append(base.firstThing, firstThing),
                cycles: composed, releases: mode, warnings: warnings,
                offered: offered ?? base.offered, taskLook: taskLook.map { $0.over(base.taskLook) } ?? base.taskLook,
                sessions: sessions, repositories: repositories, epicFields: epicFields, noTask: told))
    }

    /// The fields of an epic: this addition's over [base], by the rules of a
    /// type's (`TrackerTypeField.composed`, `limited`), a field of its own
    /// warned of at its line and one of the base at the epic heading (task
    /// 492). None without [cycle], as a full file has none.
    private func composedEpicFields(
        over base: [TrackerTypeField], of cycle: TrackerCycle?, warnings: inout [TrackerWorkflowIssue]
    ) -> [TrackerTypeField] {
        guard let own = cycles[.epic] else { return base }
        guard cycle != nil else {
            if let field = own.fields.first {
                warnings.append(
                    TrackerWorkflowIssue(
                        line: field.line, message: "The workflow has no epic cycle; the epic's fields are skipped."))
            }
            return []
        }
        let composed = TrackerTypeField.composed(base: base, own: own.fields, drops: own.fieldDrops) {
            warnings.append(TrackerWorkflowIssue(line: $0, message: $1))
        }
        return TrackerTypeField.limited(composed, of: "An epic") { field, message in
            warnings.append(
                TrackerWorkflowIssue(line: own.fields.contains(field) ? field.line : own.line, message: message))
        }
    }

    /// The task cycle of this addition laid over [base], with the
    /// addition's warnings, or the first rule the result breaks: what a
    /// type's file over another, or the task cycle of a workflow file over
    /// the feature below it, gives (task 424). The other cycles are not
    /// looked at.
    func taskCycle(over base: TrackerCycle?)
        -> Result<(cycle: TrackerCycle?, warnings: [TrackerWorkflowIssue]), TrackerWorkflowIssue>
    {
        var warnings = self.warnings
        return compose(.task, over: base, warnings: &warnings).map { ($0, warnings) }
    }

    /// Whether the task cycle has a section of a stage or of an event, a
    /// skeleton one too: then the task heading of a workflow file is the
    /// feature's file of its level (task 424), and its `types` tag alone
    /// does not make it one.
    var hasTaskSections: Bool {
        guard let task = cycles[.task] else { return false }
        return !task.sections.isEmpty || !task.events.isEmpty
    }

    /// The type keys the task cycle's sections name, by `except` and by
    /// `### … {type: …}`, each with its section's line, in the order of
    /// lines: the build of the project's types warns of those no type of
    /// the project has (task 424).
    var typeKeys: [(line: Int, key: TrackerTypeKey)] {
        (cycles[.task]?.sections ?? []).flatMap { section in
            Set((section.except ?? []).union(section.typeTexts.keys)).sorted { $0.rawValue < $1.rawValue }
                .map { (section.line, $0) }
        }
    }

    /// The cycle of [kind] with the addition's sections over [existing],
    /// nil when neither has one, or the first rule the result breaks.
    private func compose(
        _ kind: TrackerCycleKind, over existing: TrackerCycle?, warnings: inout [TrackerWorkflowIssue]
    ) -> Result<TrackerCycle?, TrackerWorkflowIssue> {
        switch (cycles[kind], existing) {
        case (nil, nil):
            return .success(nil)
        case (nil, let existing?):
            return .success(
                TrackerCycle(stages: existing.stages.map { $0.moved(to: 1) }, events: existing.events))
        case (let over?, let existing?):
            var builder = Builder(
                kind: kind, line: over.line,
                stages: existing.stages.map { $0.moved(to: over.line) },
                events: existing.events)
            if let issue = builder.applyExisting(over, warnings: &warnings) {
                return .failure(issue)
            }
            return builder.finished().map { $0 }
        case (let over?, nil):
            // Only skeleton sections left: the base has no such cycle, and
            // the addition adds none.
            if over.sections.allSatisfy(\.isEmpty) && over.events.allSatisfy(\.isEmpty) {
                return .success(nil)
            }
            var builder = Builder(kind: kind, line: over.line, stages: [], events: [:])
            if let issue = builder.applyWhole(over, warnings: &warnings) {
                return .failure(issue)
            }
            return builder.finished().map { $0 }
        }
    }

    /// Own text goes after the base's through an empty line; an empty side
    /// leaves the other as it is.
    /// [own] after [base], each read as its own file says it: a code block
    /// [base] leaves open is closed and a `<!--` it keeps is escaped
    /// (`TrackerWorkflowScan.literal`), or [own] would read on inside them
    /// (task 169's review).
    private static func append(_ base: String, _ own: String) -> String {
        if own.isEmpty { return base }
        if base.isEmpty { return own }
        return TrackerWorkflowScan.literal(base) + "\n\n" + own
    }

    /// One cycle while the sections go over it, each over what the ones above
    /// it left.
    private struct Builder {
        let kind: TrackerCycleKind
        let line: Int
        var stages: [TrackerStage]
        var events: [TrackerEvent: String]

        func finished() -> Result<TrackerCycle, TrackerWorkflowIssue> {
            if let issue = TrackerCycle.problem(kind, stages: stages, line: line) {
                return .failure(issue)
            }
            return .success(TrackerCycle(stages: stages, events: events))
        }

        /// Where the section's stage is: with an id, by the id alone, so a
        /// typo in it is not saved by the name; without one, by name without
        /// regard to case, then by the key the name gives.
        private func find(id: String?, name: String) -> Int? {
            if let id { return stages.firstIndex(where: { $0.id == id }) }
            let lowered = name.lowercased()
            if let index = stages.firstIndex(where: { $0.name.lowercased() == lowered }) {
                return index
            }
            let slug = TrackerSlug.make(name)
            if !slug.isEmpty, let index = stages.firstIndex(where: { $0.id == slug }) {
                return index
            }
            return nil
        }

        /// Puts a new stage at `index` unless that breaks a rule met on the
        /// way, so the failure points at the section that caused it.
        private mutating func insert(_ stage: TrackerStage, at index: Int)
            -> TrackerWorkflowIssue?
        {
            if stages.contains(where: { $0.id == stage.id }) {
                return TrackerWorkflowReading.duplicateID(stage.id, line: stage.line)
            }
            if stages.count == TrackerWorkflow.maximumStages {
                return TrackerWorkflowReading.tooManyStages(line: stage.line)
            }
            stages.insert(stage, at: index)
            return nil
        }

        /// The stage [section] makes on its own, as a new one or in place
        /// of one by `replace`, with [key] its key.
        private func newStage(_ section: Section, key: String, warn: TrackerWorkflowReading.Warn)
            -> TrackerStage
        {
            TrackerStage(
                id: key, name: section.name,
                gate: section.gate, optional: section.optional,
                gateOnEntry: section.gateOnEntry, text: section.text, line: section.line,
                except: section.except ?? [], typeTexts: section.typeTexts,
                limits: section.limits,
                acceptName: TrackerWorkflowReading.accept(
                    section.accept, gate: section.gate, line: section.line, warn: warn),
                brief: section.brief, judge: section.judge, agents: section.agents)
        }

        private func newStage(_ section: Section, warn: TrackerWorkflowReading.Warn) -> TrackerStage {
            newStage(section, key: section.id ?? TrackerSlug.make(section.name), warn: warn)
        }

        mutating func applyExisting(
            _ over: Cycle, warnings: inout [TrackerWorkflowIssue]
        ) -> TrackerWorkflowIssue? {
            func warn(_ line: Int, _ message: String) {
                warnings.append(TrackerWorkflowIssue(line: line, message: message))
            }
            for section in over.sections {
                if section.isEmpty { continue }
                let label = section.label
                if section.replace && section.drop {
                    warn(
                        section.line,
                        "replace and drop do not go together; the section is skipped.")
                    continue
                }
                let anchored = section.after != nil || section.before != nil
                if section.replace || section.drop {
                    if anchored {
                        warn(
                            section.line,
                            "after and before go only with a new stage; ignored.")
                    }
                    guard let index = find(id: section.id, name: section.name) else {
                        warn(
                            section.line,
                            "The base has no stage \(label); the section is skipped.")
                        continue
                    }
                    if section.drop {
                        stages.remove(at: index)
                    } else {
                        // replace takes every tag and every text: an except
                        // of the base goes unless the section says it again.
                        stages[index] = newStage(section, key: stages[index].id, warn: warn)
                    }
                } else if anchored {
                    let side = section.after != nil
                    let anchor = (section.after ?? section.before) ?? ""
                    guard
                        let at = find(id: anchor, name: anchor)
                            ?? find(id: nil, name: anchor)
                    else {
                        warn(
                            section.line,
                            "The base has no stage \(anchor); \(label) is not added.")
                        continue
                    }
                    if side, section.before != nil {
                        warn(section.line, "after and before do not go together; before is ignored.")
                    }
                    if let issue = insert(newStage(section, warn: warn), at: side ? at + 1 : at) {
                        return issue
                    }
                } else {
                    guard let index = find(id: section.id, name: section.name) else {
                        warn(
                            section.line,
                            "The base has no stage \(label); the section is skipped.")
                        continue
                    }
                    for (flag, tag) in [(section.gate, "gate"), (section.optional, "optional")]
                    where flag {
                        warn(
                            section.line,
                            "Only replace changes a stage's tags; \(tag) is ignored.")
                    }
                    // An except adds to the base's, a type's text goes after
                    // the base's text for the type (task 104).
                    let old = stages[index]
                    var typeTexts = old.typeTexts
                    for (type, own) in section.typeTexts {
                        typeTexts[type] = TrackerWorkflowOverlay.append(typeTexts[type] ?? "", own)
                    }
                    stages[index] = TrackerStage(
                        id: old.id, name: old.name, gate: old.gate, optional: old.optional,
                        gateOnEntry: old.gateOnEntry,
                        text: TrackerWorkflowOverlay.append(old.text, section.text),
                        line: section.line, except: old.except.union(section.except ?? []),
                        typeTexts: typeTexts,
                        limits: old.limits.over(
                            rounds: section.rounds, limit: section.limit, findings: section.findings),
                        acceptName: TrackerWorkflowReading.accept(
                            section.accept, gate: old.gate, line: section.line, warn: warn)
                            ?? old.acceptName,
                        // Additions to a brief go after the base's (tasks 388, 389).
                        brief: TrackerWorkflowOverlay.append(old.brief, section.brief),
                        judge: TrackerWorkflowOverlay.append(old.judge, section.judge),
                        // A key the section names stands in for the base's
                        // (task 390).
                        agents: old.agents.under(section.agents))
                }
            }
            for event in over.events where !event.isEmpty {
                for (flag, tag) in [
                    (event.drop, "drop"), (event.after != nil, "after"),
                    (event.before != nil, "before"),
                ] where flag {
                    warnings.append(
                        TrackerWorkflowIssue(
                            line: event.line,
                            message: "The base has the \(kind.rawValue) cycle; \(tag) is ignored."))
                }
                let own = event.text
                events[event.event] =
                    event.replace
                    ? own : TrackerWorkflowOverlay.append(events[event.event] ?? "", own)
            }
            return nil
        }

        /// A cycle the base lacks: its sections describe it whole.
        mutating func applyWhole(
            _ over: Cycle, warnings: inout [TrackerWorkflowIssue]
        ) -> TrackerWorkflowIssue? {
            func ignored(_ line: Int, _ tag: String) {
                warnings.append(
                    TrackerWorkflowIssue(
                        line: line,
                        message: "The base has no \(kind.rawValue) cycle; \(tag) is ignored."))
            }
            func ignoredTags(
                _ line: Int, replace: Bool, drop: Bool, after: String?, before: String?
            ) {
                if replace { ignored(line, "replace") }
                if drop { ignored(line, "drop") }
                if after != nil { ignored(line, "after") }
                if before != nil { ignored(line, "before") }
            }
            for section in over.sections where !section.isEmpty {
                ignoredTags(
                    section.line, replace: section.replace, drop: section.drop,
                    after: section.after, before: section.before)
                if let issue = TrackerWorkflowReading.keyIssue(
                    section.id ?? TrackerSlug.make(section.name), line: section.line)
                {
                    return issue
                }
                if let issue = insert(
                    newStage(section) { warnings.append(TrackerWorkflowIssue(line: $0, message: $1)) },
                    at: stages.count)
                {
                    return issue
                }
            }
            for event in over.events where !event.isEmpty {
                ignoredTags(
                    event.line, replace: event.replace, drop: event.drop, after: event.after,
                    before: event.before)
                events[event.event] = event.text
            }
            return nil
        }
    }
}

private extension TrackerStage {
    func moved(to line: Int) -> TrackerStage {
        TrackerStage(
            id: id, name: name, gate: gate, optional: optional, gateOnEntry: gateOnEntry,
            text: text, line: line, except: except, typeTexts: typeTexts, limits: limits,
            acceptName: acceptName, brief: brief, judge: judge, agents: agents)
    }
}

/// A workflow file read by its mark: a full file, or an addition to a base.
enum TrackerWorkflowDocument: Equatable, Sendable {
    case full(TrackerWorkflow)
    case overlay(TrackerWorkflowOverlay)

    /// The first line that marks a file as an addition.
    static let extendsMark = "<!-- saqlume-workflow: extends -->"

    static func parse(_ text: String) -> Result<TrackerWorkflowDocument, TrackerWorkflowIssue> {
        read(text).document
    }

    /// The document and whether the file is marked as an addition, from one
    /// scan of the text. A text over the size limit is not scanned at all.
    static func read(_ text: String)
        -> (document: Result<TrackerWorkflowDocument, TrackerWorkflowIssue>, extends: Bool)
    {
        guard text.utf8.count <= TrackerWorkflow.maximumBytes else {
            return (TrackerWorkflow.parse(text).map(TrackerWorkflowDocument.full), false)
        }
        let scan = TrackerWorkflowScan(text)
        if case .extends(let key) = scan.mark {
            // The base a key names is a type's (task 424): a workflow file
            // lies over what is below it alone.
            if let key {
                return (
                    .failure(
                        TrackerWorkflowIssue(
                            line: 1,
                            message:
                                "The file extends the type \(key); a type's base is named in the type's own file alone.")),
                    true
                )
            }
            return (
                TrackerWorkflowOverlay.parse(text, scan: scan).map(TrackerWorkflowDocument.overlay),
                true
            )
        }
        return (TrackerWorkflow.parse(text, scan: scan).map(TrackerWorkflowDocument.full), false)
    }
}
