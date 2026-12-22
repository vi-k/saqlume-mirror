import Foundation

/// What changed the composition of an accepted release, as the note of
/// `withdrawAcceptance` says it.
enum TrackerReleaseLeaving: String, CaseIterable, Sendable {
    /// The owner moved a task into the release or out of it.
    case moved
    /// A task of the release was dropped.
    case dropped
    /// A task of the release came back from the archive.
    case reopened
    /// A task of the release, its row in the archive, was deleted from it
    /// («Удалить из архива», task 290).
    case forgotten
    /// A task of the release was deleted, on its own or with its epic, its
    /// row in the archive with it (task 443).
    case deleted
}

/// A task of a release as the desk reads it now (`releaseTasks`): live, or
/// a row of the archive index, whose snapshot is `commit`.
struct TrackerReleaseTask: Equatable, Sendable {
    let number: Int
    let title: String
    let done: Bool
    let commit: String?
}

/// Releases gathering done tasks («Накопление»), the owner's moves between
/// them («Перенос»), releases switched off («Без выпусков») and the release a
/// task was found in («Сопровождение»), as the design's «Выпуск» says and
/// `tool/tracker_model/TrackerReleases.tla` checks. A task names its release
/// in its own header (`release`); the release's folder holds no tasks.
extension TrackerDesk {
    // MARK: Releases

    /// Whether releases gather done tasks in [workflow], the standard in
    /// English for none: `{releases: accumulate}` with a release cycle.
    /// Off, open releases are frozen: nothing goes into one and they take
    /// no edits, but a task still leaves one on its own (dropped, reopened).
    func releasesOn(_ workflow: TrackerWorkflowChoice?) -> Bool {
        (workflow ?? Self.standardWorkflow).workflow.releases == .accumulate
    }

    /// Release [number] while it is live and open: no `closed`. Nil for a
    /// closed one, one in the archive, a twin or a number of no release.
    func openRelease(_ number: Int) -> TrackerItem? {
        guard let item = current.item(number), item.isRelease, !item.duplicate, item.closed == nil
        else { return nil }
        return item
    }

    /// Whether [number] is a closed release: live with `closed`, or a row
    /// of the archive index.
    func isClosedRelease(_ number: Int) -> Bool {
        if let item = current.item(number) { return item.isRelease && item.closed != nil }
        return current.archive?.row(number)?.kind == .release
    }

    /// The next release: the open one with `next`, or, with [creating], a
    /// new one made now (`<number>-release`, no title, `next: true`, the
    /// note `next by saqlume`). Two of them after an edit by hand: the
    /// smaller number stays next, each other one loses `next` with the
    /// note `next taken off: #<smaller> is next`. One operation of the
    /// desk, no `await` inside, so the task it is for gets the release in
    /// the same change.
    func nextRelease(creating: Bool) throws -> Int? {
        let gathering = current.items.filter {
            $0.isRelease && !$0.duplicate && !$0.headerBroken && $0.closed == nil && $0.next
        }.sorted { $0.number < $1.number }
        if let kept = gathering.first {
            for other in gathering.dropFirst() {
                let (file, text, doc) = try readHeader(of: other)
                var changed = doc
                changed.header.removeAll { $0.key == "next" }
                let out = TrackerFormat.appending(
                    entry(note: .nextTakenOff(for: kept.number)),
                    to: TrackerFormat.replacingHeader(in: text, with: changed))
                try commit(out, file: file, folder: other.folder)
            }
            if gathering.count > 1 { current = scanned() }
            return kept.number
        }
        guard creating else { return nil }
        let number = try freshNumber()
        _ = try makeItem(
            number: number, title: "", body: nil, parent: "", order: 0, kind: .release,
            firstNote: .nextRelease, slug: "release", next: true)
        current = scanned()
        return number
    }

    /// The tasks among [numbers] that became done go into the next release
    /// (`nextRelease`, made when there is none), each with the note
    /// `release <n> by saqlume`: a task with the workflow's sign and no
    /// open release. One without the sign is not gathered by the key
    /// missing alone; one an open release has stays in it; one that kept a
    /// closed release's number (back from the archive) goes into the next
    /// too, and stays in the closed one (task 420).
    /// Called on every way to done before the archive's snapshot, with
    /// releases on; the next release is found once for all of them.
    func assignToNext(_ numbers: [Int]) throws {
        current = scanned()
        var release: Int?
        for number in numbers {
            let task = try item(number)
            guard !task.isEpic, !task.isRelease else { continue }
            let (file, text, doc) = try readHeader(of: task)
            guard doc.workflowMark, !doc.releases.contains(where: { openRelease($0) != nil }) else { continue }
            if release == nil { release = try nextRelease(creating: true) }
            guard let release else { continue }
            var changed = doc
            changed.setReleases(doc.releases + [release])
            let out = TrackerFormat.appending(
                entry(note: .releaseGathered(release)),
                to: TrackerFormat.replacingHeader(in: text, with: changed))
            try commit(out, file: file, folder: task.folder)
        }
        current = scanned()
    }

    /// The composition of open release [release] changed, by task [moved]:
    /// an acceptance of it (`accepted`) is taken away with the note
    /// `acceptance withdrawn: #<moved> <cause>`, and the release waits for
    /// the owner again. A release not open, or with no acceptance, is left
    /// as it is; so is one whose header cannot be read, which nothing can
    /// publish either. [noting], a session's move of the task in or out
    /// (task 419), goes into the release's feed first, in the same commit,
    /// whether or not anything is withdrawn.
    func withdrawAcceptance(
        release: Int, moved: Int, cause: TrackerReleaseLeaving = .moved, noting: TrackerNote? = nil
    ) throws {
        guard let item = openRelease(release) else { return }
        let file: String, text: String, doc: TrackerDocument
        do {
            (file, text, doc) = try readHeader(of: item)
        } catch TrackerRefusal.headerBroken {
            return
        }
        var notes = noting.map { [$0] } ?? []
        var out = text
        if doc.accepted != nil {
            var changed = doc
            changed.dropAcceptance()
            out = TrackerFormat.replacingHeader(in: text, with: changed)
            notes.append(.acceptanceWithdrawn(moved, cause))
        } else if let gate = doc.atGate, gate == doc.stage {
            // Handed over and not accepted: the handing no longer holds,
            // and the owner's words accept nothing until the lead hands it
            // over again (task 290), even when a second move puts the same
            // tasks back.
            notes.append(.handingStale(moved, cause))
        }
        guard !notes.isEmpty else { return }
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
        current = scanned()
    }

    /// The note that a release's handing over no longer holds: its
    /// composition changed while it waited at its gate (task 290).
    static let staleHanding = "handing stale:"

    /// The note that an acceptance of a release was taken away.
    static let withdrawnAcceptance = "acceptance withdrawn:"

    /// The second line of a release's handing over at its gate (task 290):
    /// `composition: #14, #15`, its tasks then.
    static func compositionLine(_ numbers: [Int]) -> String {
        (["composition:"] + [numbers.sorted().map { "#\($0)" }.joined(separator: ", ")])
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The last handing over of release [doc] at gate [gate] (task 290):
    /// its place in the feed, the composition it named (nil for one
    /// written before handings named it), and whether it is stale: a note
    /// after it says the composition changed or an acceptance was taken
    /// away. Nil when it was never handed over there.
    static func releaseHanding(
        in doc: TrackerDocument, at gate: String
    ) -> (place: Int, composition: [Int]?, stale: Bool)? {
        guard let place = doc.entries.lastIndex(where: { isEpicHandingOver($0, at: gate) }) else { return nil }
        let line = doc.entries[place].text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("composition:") }
        let composition = line.map { line in
            line.dropFirst("composition:".count).split(separator: ",").compactMap { piece in
                Int(piece.trimmingCharacters(in: .whitespaces).drop { $0 == "#" })
            }
        }
        let stale = doc.entries[(place + 1)...].contains { entry in
            entry.author == "note" && [staleHanding, withdrawnAcceptance].contains { entry.text.hasPrefix($0) }
        }
        return (place, composition, stale)
    }

    /// The owner's words accept release [item] at gate [gate], [doc] its
    /// file [file] read as [text] (task 290), as their Accept does: only
    /// with the composition its handing over named, not changed since
    /// (`releaseChanged`), and every task of it done (`releaseUnfinished`).
    /// Writes `accepted`, the section `## Composition`, and the note of the
    /// acceptance with their [words]; `at_gate` goes.
    func acceptReleaseOnWords(
        _ item: TrackerItem, file: String, text: String, doc: TrackerDocument, gate: String, by: TrackerAgent,
        words: String
    ) throws {
        let members = releaseTasks(item.number)
        let now = members.map(\.number)
        let handing = Self.releaseHanding(in: doc, at: gate)
        guard let handing, let handed = handing.composition, !handing.stale, Set(handed) == Set(now) else {
            throw TrackerRefusal.releaseChanged(item.number, handed: handing?.composition, now: now)
        }
        let unfinished = members.filter { !$0.done }.map(\.number)
        guard unfinished.isEmpty else { throw TrackerRefusal.releaseUnfinished(item.number, unfinished) }
        var changed = doc
        changed.set("accepted", gate)
        changed.acceptedSkips = []
        changed.advice = nil
        changed.header.removeAll { $0.key == "at_gate" }
        let lapsed = Self.lapse(&changed, .accepted(stage: gate))
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        out = try Self.withComposition(
            members.map { TrackerComposition.Line(number: $0.number, commit: nil, title: $0.title) }, in: out,
            number: item.number)
        out = TrackerFormat.appending(
            entry(note: .stageAcceptedOnWord(gate, by: by.name, said: words)), to: out)
        for note in lapsed { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
        current = scanned()
    }

    /// «New release…»: a release named [title], its folder slugged from
    /// it; never the next one. A session's `add_release` names it [by], and
    /// the feed starts with `added by <session>` (task 419).
    func newRelease(title: String, workflow: TrackerWorkflowChoice?, by: TrackerAgent? = nil) throws {
        guard releasesOn(workflow) else { throw TrackerRefusal.releasesOff(0) }
        let number = try freshNumber()
        _ = try makeItem(
            number: number, title: title, body: nil, parent: "", order: 0, kind: .release,
            firstNote: by.map { .added(by: $0.name) } ?? .created)
    }

    /// «Release ▾» of task [number], live or in the archive (task 420): a
    /// move out of one release [from] into [target] (an open release, the
    /// next one, or none: out of [from]), or, with [add], into [target]
    /// beside the releases it is in. [from] left out is the task's one
    /// release; with more than one, a move or a taking out says which
    /// (`releaseAmbiguous`), and nothing is written. A closed release keeps
    /// its tasks: none moves out of it (`releaseClosed`), and a done task it
    /// shipped goes into an open one by [add] alone. The first release is
    /// the header's `release`, the others `also_in`; a task in the archive
    /// changes only its row of the index. The feed says `release <n> by
    /// owner` for one it went into, else `out of release <n> by owner`.
    /// Off releases refuse it; a dropped task goes nowhere. Nothing is
    /// written for a move to where the task is. A move into an accepted
    /// open release or out of one withdraws the acceptance. A session's
    /// move, [by] its name (task 419), names it in the task's note and
    /// writes `#<n> moved in|out by <session>` into the feeds of the open
    /// releases it came out of and went into: a done task in the archive has
    /// no feed of its own. The owner's writes none there.
    func moveToRelease(
        number: Int, to target: TrackerReleaseTarget, from: Int? = nil, add: Bool = false,
        workflow: TrackerWorkflowChoice?, by: String? = nil
    ) throws -> Bool {
        if current.item(number) == nil, let row = current.archive?.row(number) {
            guard row.kind == .task else { throw TrackerRefusal.noSuchItem(number) }
            guard releasesOn(workflow) else { throw TrackerRefusal.releasesOff(number) }
            guard row.status == .done else { throw TrackerRefusal.closed(number) }
            let archive = try writableArchive()
            let before = row.releases
            guard let after = try releases(of: number, before, to: target, from: from, add: add) else {
                return false
            }
            try rewriteArchive(archive.settingReleases(after, of: number))
            current = scanned()
            try withdrawAcceptances(before: before, after: after, moved: number, by: by)
            return true
        }
        let task = try item(number)
        guard !task.isEpic, !task.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        guard releasesOn(workflow) else { throw TrackerRefusal.releasesOff(number) }
        let doc = try readHeader(of: task).doc
        guard doc.status != .dropped else { throw TrackerRefusal.closed(number) }
        let before = doc.releases
        guard let after = try releases(of: number, before, to: target, from: from, add: add) else { return false }
        // `nextRelease` may have read the folders again: the task's file is
        // read again too.
        let moving = try item(number)
        let fresh = try readHeader(of: moving)
        var changed = fresh.doc
        changed.setReleases(after)
        let note: TrackerNote
        if let went = after.first(where: { !before.contains($0) }) {
            note = .releaseChosen(went, by: by)
        } else {
            note = .releaseLeft(before.first { !after.contains($0) } ?? 0, by: by)
        }
        let out = TrackerFormat.appending(
            entry(note: note), to: TrackerFormat.replacingHeader(in: fresh.text, with: changed))
        try commit(out, file: fresh.file, folder: moving.folder)
        current = scanned()
        try withdrawAcceptances(before: before, after: after, moved: number, by: by)
        return true
    }

    /// The releases task [number], in [before], is in after a move from
    /// [from] to [target], or with [add] into it beside them: nil when
    /// nothing changes and nothing is to be written. Refuses a target that
    /// is a closed release or no release, a [from] the task is not in, a
    /// move out of a closed release, and a move or a taking out of a task
    /// in more than one release that names no [from].
    private func releases(
        of number: Int, _ before: [Int], to target: TrackerReleaseTarget, from: Int?, add: Bool
    ) throws -> [Int]? {
        /// The release the move takes the task out of; nil for none.
        func leaving() throws -> Int? {
            let out: Int
            if let from {
                guard before.contains(from) else { throw TrackerRefusal.noSuchItem(from) }
                out = from
            } else {
                switch before.count {
                case 0: return nil
                case 1: out = before[0]
                default: throw TrackerRefusal.releaseAmbiguous(number, before)
                }
            }
            if isClosedRelease(out) { throw TrackerRefusal.releaseShipped(number, out) }
            return out
        }
        /// [before] with [release] in place of [out], or after them.
        func replacing(_ out: Int?, with release: Int) -> [Int]? {
            if before.contains(release) { return out == nil || out == release ? nil : before.filter { $0 != out } }
            guard let out else { return before + [release] }
            return before.map { $0 == out ? release : $0 }
        }
        switch target {
        case .none:
            guard let out = try leaving() else { return nil }
            return before.filter { $0 != out }
        case let .number(release):
            guard openRelease(release) != nil else {
                if isClosedRelease(release) { throw TrackerRefusal.releaseClosed(release) }
                throw TrackerRefusal.noSuchItem(release)
            }
            if add { return before.contains(release) ? nil : before + [release] }
            // Into its one release: nothing to do. Into one of several, the
            // move still names the release it leaves.
            if before == [release], from == nil { return nil }
            return replacing(try leaving(), with: release)
        case .next:
            if add {
                let next = try nextRelease(creating: true)
                guard let next, !before.contains(next) else { return nil }
                return before + [next]
            }
            if from == nil, before.count == 1, openRelease(before[0])?.next == true { return nil }
            let out = try leaving()
            guard let next = try nextRelease(creating: true) else { return nil }
            return replacing(out, with: next)
        }
    }

    /// `withdrawAcceptance` of the open releases a move of task [moved]
    /// took it out of, in [before] and not in [after], and put it into: a
    /// session's move, [by], notes itself in each (task 419).
    private func withdrawAcceptances(before: [Int], after: [Int], moved: Int, by: String?) throws {
        for release in before where !after.contains(release) {
            try withdrawAcceptance(
                release: release, moved: moved, cause: .moved, noting: by.map { .releaseTaskOut(moved, by: $0) })
        }
        for release in after where !before.contains(release) {
            try withdrawAcceptance(
                release: release, moved: moved, cause: .moved, noting: by.map { .releaseTaskIn(moved, by: $0) })
        }
    }

    // MARK: The release's cycle

    /// Refuses a tool of release [item] while releases are off in
    /// [workflow] (OffFreezes; `releasesOff`), or once it is closed.
    func requireLiveRelease(_ item: TrackerItem, _ workflow: TrackerWorkflowChoice?) throws {
        guard releasesOn(workflow) else { throw TrackerRefusal.releasesOff(0) }
        guard item.closed == nil else { throw TrackerRefusal.releaseClosed(item.number) }
    }

    /// The tasks of release [number] now: the live tasks naming it and the
    /// rows of the archive index naming it, among the others they are in
    /// too (task 420), by number. A live task is done
    /// with status done, a readable header and no twin; a row, with status
    /// done.
    func releaseTasks(_ number: Int) -> [TrackerReleaseTask] {
        var tasks: [Int: TrackerReleaseTask] = [:]
        for row in current.archive?.rows ?? [] where row.kind == .task && row.releases.contains(number) {
            tasks[row.number] = TrackerReleaseTask(
                number: row.number, title: row.title, done: row.status == .done, commit: row.commit)
        }
        for task in current.items where !task.isEpic && !task.isRelease && task.releases.contains(number) {
            let done = !task.duplicate && !task.headerBroken && task.status == .done
            tasks[task.number] = TrackerReleaseTask(number: task.number, title: task.title, done: done, commit: nil)
        }
        return tasks.values.sorted { $0.number < $1.number }
    }

    /// Refuses the step of release [item] onto its last stage, or its
    /// closing, unless every task of it is done (`releaseUnfinished`), the
    /// owner accepted it at its gate before the last stage ([accepted],
    /// the header's `accepted` after the step), and the composition written
    /// then is the set of its tasks now (`gate`): PublishOnlyAsAccepted,
    /// UnfinishedHoldsTheRelease.
    func requirePublishable(
        _ item: TrackerItem, _ doc: TrackerDocument, accepted: String?, cycle: TrackerCycle
    ) throws {
        let tasks = releaseTasks(item.number)
        let unfinished = tasks.filter { !$0.done }.map(\.number)
        guard unfinished.isEmpty else { throw TrackerRefusal.releaseUnfinished(item.number, unfinished) }
        let gate = cycle.stages[max(cycle.stages.count - 2, 0)].id
        guard accepted == gate, let composition = TrackerComposition.parse(doc.body),
            Set(composition.map(\.number)) == Set(tasks.map(\.number))
        else { throw TrackerRefusal.gate(item.number, gate, kind: .release) }
    }

    /// [text], the `release.md` of release [number], with its section
    /// `## Composition` listing [lines], before the feed. A text whose
    /// header does not close takes no section, and the acceptance or the
    /// closing that wanted it is refused (`headerBroken`) with nothing
    /// written, never recorded without its composition.
    static func withComposition(
        _ lines: [TrackerComposition.Line], in text: String, number: Int
    ) throws -> String {
        let body = TrackerFormat.parse(text).body
        guard
            let out = TrackerFormat.replacingBody(
                in: text, with: TrackerComposition.replacing(in: body, with: lines))
        else { throw TrackerRefusal.headerBroken(number) }
        return out
    }

    /// «Found in release ▾» of task [number]: a closed release of the
    /// archive index, or nil for none. An open release, or a number of no
    /// release, is no such item. The same value again writes nothing.
    /// Refused with releases off, as the release's other edits.
    func setFoundIn(number: Int, release: Int?, workflow: TrackerWorkflowChoice?) throws -> Bool {
        let task = try item(number)
        guard !task.isEpic, !task.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        guard releasesOn(workflow) else { throw TrackerRefusal.releasesOff(number) }
        if let release {
            guard let archive = current.archive else { throw TrackerRefusal.archiveBroken }
            guard archive.row(release)?.kind == .release else { throw TrackerRefusal.noSuchItem(release) }
        }
        let (file, text, doc) = try readHeader(of: task)
        guard doc.value("found_in") != release.map(String.init) else { return false }
        var changed = doc
        if let release {
            changed.set("found_in", String(release))
        } else {
            changed.header.removeAll { $0.key == "found_in" }
        }
        try commit(TrackerFormat.replacingHeader(in: text, with: changed), file: file, folder: task.folder)
        return true
    }
}
