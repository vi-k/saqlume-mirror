import Foundation

/// What a session proposes to change in a periodic task (`propose_edit`,
/// task 334). What it leaves nil stays as it is.
struct RoutineEditProposal: Equatable, Sendable {
    var reason: String
    /// What its judge found, and the decision it recommends: the route
    /// refuses an edit without them (`tracker_no_verdict`).
    var verdict: String?
    var recommend: RoutineEditDecision?
    var recommendReason: String? = nil
    /// The task's print as the session read it (`RoutineEdits.base`); nil
    /// writes the edit over the task as it is now.
    var base: String? = nil
    var title: String? = nil
    /// The whole new text.
    var text: String? = nil
    /// Header keys of `RoutineEdits.keys` with their new values; a nil
    /// value takes the key away.
    var settings: [String: String?] = [:]
    /// The whole new script, `run.sh`.
    var script: String? = nil
}

extension RoutineSettings {
    /// The settings periodic task [doc] has, nil when its header names no
    /// rule or no runner it can read.
    init?(_ doc: TrackerDocument) {
        guard let rule = doc.nonEmpty("rule"), let runner = doc.routineRunner else { return nil }
        self.init(
            rule: rule, zone: doc.nonEmpty("zone"), runner: runner, command: doc.routineCommand,
            agent: doc.routineAgent, login: doc.routineLogin, model: doc.routineModel, limit: doc.routineLimit,
            when: doc.nonEmpty("when"), setsWhen: true, onReturn: doc.nonEmpty("on_return"), setsOnReturn: true)
        // The place goes with the schedule or the session its header has; a
        // word this build does not know is left as it is (task 522).
        let known = doc.routinePlace.flatMap(RoutinePlace.init(rawValue:))
        place = takesPlace ? known?.rawValue : nil
        setsPlace = known != nil || doc.routinePlace == nil || !takesPlace
    }
}

extension TrackerDesk {
    /// A periodic task's script as its folder [folder] has it now, nil for
    /// none.
    func routineScript(folder: String) -> Data? {
        FileManager.default.contents(atPath: absolute(folder + "/" + RoutineFormat.scriptFile))
    }

    /// [scriptPrint(after:folder:doc:)] of the task in [path], the whole path
    /// of its folder.
    static func scriptPrint(after edit: RoutineEdit, path: String, doc: TrackerDocument) -> String? {
        scriptAfter(edit, path: path, doc: doc).map { $0.map(RoutineSettings.scriptPrint) ?? "" }
    }

    /// The script that lies in the task's folder at [path] once [edit] is
    /// accepted and runs: the edit's own, or the folder's `run.sh`; an
    /// inner nil for a runner with no command or a task with no script. Nil
    /// when the edit's script is gone. Allow shows it and allows its print,
    /// a `run.sh` left by an agent's task too (codex review of task 334,
    /// round 1, finding 1).
    static func scriptAfter(_ edit: RoutineEdit, path: String, doc: TrackerDocument) -> Data?? {
        var after = doc
        for (key, change) in edit.settings { after.set(key, change.now) }
        if after.routineRunner == .agent { return .some(nil) }
        if let name = edit.script {
            guard let data = FileManager.default.contents(atPath: path + "/" + name) else { return nil }
            return .some(data)
        }
        return .some(FileManager.default.contents(atPath: path + "/" + RoutineFormat.scriptFile))
    }

    /// Routine task [number]'s print as an edit is written over it now.
    func routineBase(_ number: RoutineKey) throws -> String {
        let (item, _, _, doc) = try routineDocument(number)
        return RoutineEdits.base(doc, script: routineScript(folder: item.folder))
    }

    /// The print of the script that lies in the task's folder once [edit]
    /// is accepted: the edit's own, or the folder's `run.sh`; empty for a
    /// runner with no command or a task with no script. The window's Allow
    /// sends it back from what it showed. Nil when the edit's script is
    /// gone from the folder.
    func scriptPrint(after edit: RoutineEdit, folder: String, doc: TrackerDocument) -> String? {
        Self.scriptPrint(after: edit, path: absolute(folder), doc: doc)
    }

    /// `propose_edit`: a session's edit of periodic task [number] waits for
    /// the owner, numbered after the task's edits; one waiting is replaced,
    /// in the same commit. Any session of the project may propose one.
    func agentProposeEdit(key number: RoutineKey, by: TrackerAgent, proposal: RoutineEditProposal) throws {
        guard proposal.verdict != nil, proposal.recommend != nil else { throw TrackerRefusal.noVerdict }
        let (item, file, text, doc) = try routineDocument(number)
        guard let status = doc.routineStatus else { throw TrackerRefusal.routineHeaderBroken(number) }
        guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
        let script = routineScript(folder: item.folder)
        let base = RoutineEdits.base(doc, script: script)
        // Written over a task the owner changed since the session read it,
        // it would take back their lines (review bar, Д9).
        if let read = proposal.base, read != base { throw TrackerRefusal.routineEditStale(number, nil) }

        var title: RoutineEditChange?
        if let said = proposal.title {
            let new = TrackerFormat.singleLine(said).trimmingCharacters(in: .whitespaces)
            guard !new.isEmpty else { throw TrackerRefusal.badRoutine("routine_bad_value") }
            if new != doc.title { title = RoutineEditChange(was: doc.title, now: new) }
        }
        var body: RoutineEditChange?
        if let said = proposal.text,
            TrackerTextDiff.lines(of: doc.body) != TrackerTextDiff.lines(of: TrackerFormat.plainText(said))
        {
            body = RoutineEditChange(
                was: TrackerTextDiff.lines(of: doc.body).joined(separator: "\n"),
                now: TrackerTextDiff.lines(of: said).joined(separator: "\n"))
        }
        let (settings, merged) = try Self.settingChanges(proposal.settings, of: doc)
        // A rule of one run in the past is refused as the owner's would be
        // (task 393); one the task keeps is not looked at.
        if settings["rule"] != nil || settings["zone"] != nil,
            let refusal = merged.newRuleRefusal(now: now, least: leastInterval)
        {
            throw refusal
        }
        var scriptText: String?
        if let said = proposal.script {
            if let refusal = merged.scriptRefusal(said) { throw TrackerRefusal.badRoutine(refusal) }
            if script != Data(said.utf8) { scriptText = said }
        }
        let next = max(doc.offers.keys.max() ?? 0, RoutineEdits.edits(in: doc).map(\.number).max() ?? 0) + 1
        let edit = RoutineEdit(
            number: next, by: by.name, session: by.holder,
            reason: RoutineFormat.line(proposal.reason, limit: RoutineFormat.reasonLimit),
            recommend: proposal.recommend, recommendReason: proposal.recommendReason,
            verdict: proposal.verdict, base: base, title: title, settings: settings,
            script: scriptText.map { _ in RoutineEdits.scriptFile(next) }, text: body)
        guard !edit.isEmpty else { throw TrackerRefusal.routineEditEmpty(number) }

        var changed = doc
        var states = doc.offers
        var notes: [TrackerNote] = []
        if let open = doc.openEdit {
            states[open] = .replaced
            notes.append(.editEnded(RoutineEditOutcome(edit: open, end: .replaced(by: next))))
        }
        states[next] = .edit
        changed.setOffers(states)
        notes.append(.edit(edit))
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        if let scriptText {
            try commit(scriptText, file: item.folder + "/" + RoutineEdits.scriptFile(next), folder: item.folder)
        }
        try commit(out, file: file, folder: item.folder)
    }

    /// The settings [named] changes in [doc], by header key, and the
    /// settings the task has with them; refused as the window's would be.
    static func settingChanges(
        _ named: [String: String?], of doc: TrackerDocument
    ) throws -> ([String: RoutineEditChange], RoutineSettings) {
        var after = doc
        for (key, value) in named {
            guard RoutineEdits.keys.contains(key) else { throw TrackerRefusal.badRoutine("routine_bad_value") }
            let value = value.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            if let value, value.contains(where: \.isNewline) { throw TrackerRefusal.badRoutine("routine_bad_value") }
            // A rule, a runner and a limit every task has.
            if value == nil, ["rule", "runner", "limit"].contains(key) {
                throw TrackerRefusal.badRoutine("routine_bad_value")
            }
            switch key {
            case "runner" where RoutineRunner(rawValue: value ?? "") == nil:
                throw TrackerRefusal.badRoutine("routine_bad_value")
            case "limit" where RoutineFormat.limit(value ?? "") == nil:
                throw TrackerRefusal.badRoutine("routine_limit_out_of_range")
            case "place" where value.map { RoutinePlace(rawValue: $0) == nil } ?? false:
                throw TrackerRefusal.badRoutine("routine_bad_value")
            default:
                break
            }
            after.set(key, value)
        }
        guard let merged = RoutineSettings(after) else { throw TrackerRefusal.badRoutine("routine_bad_value") }
        // Asked for in this very edit, a terminal under a schedule or a
        // session is a mistake; one the header had goes quietly.
        if after.routinePlace != nil, (named["place"] ?? nil) != nil, !merged.takesPlace {
            throw TrackerRefusal.badRoutine("routine_place_needs_manual_command")
        }
        if let refusal = merged.refusal { throw TrackerRefusal.badRoutine(refusal) }
        var changes: [String: RoutineEditChange] = [:]
        guard !named.isEmpty else { return (changes, merged) }
        for (key, value) in settingFields(merged) where doc.nonEmpty(key) != value {
            changes[key] = RoutineEditChange(was: doc.nonEmpty(key), now: value)
        }
        return (changes, merged)
    }

    /// The owner's press on edit [edit] of periodic task [number] (task
    /// 334). [base] is the edit's print the window showed; an accept of an
    /// edit of the runner, the command or the script brings [scriptPrint],
    /// the print of the script the window showed in its Allow.
    func decideEdit(
        key number: RoutineKey, edit: Int, decision: RoutineEditDecision, base: String, scriptPrint: String?
    ) throws {
        try endEdit(number: number, edit: edit, decision: decision, shown: (base, scriptPrint)) { _ in
            .owner(decision)
        }
    }

    /// `set_edit`: a session decides edit [edit] of periodic task [number]
    /// on the owner's words [quote], said after the edit: in the task's
    /// feed, or typed into its console ([heard]) since (review bar, Д10).
    /// One of the runner, the command or the script only the owner's press
    /// accepts.
    func agentSetEdit(
        key number: RoutineKey, by: TrackerAgent, edit: Int, decision: RoutineEditDecision, quote: String,
        heard: [TrackerHeardWords]
    ) throws {
        try endEdit(number: number, edit: edit, decision: decision, shown: nil) { found in
            if decision == .accept, found.edit.touchesCommand {
                throw TrackerRefusal.routineEditNeedsPress(number, edit)
            }
            let index = found.index
            let at = found.doc.entries[index].at
            let since = TrackerFormat.span(at, zone: self.writingZone)?.upperBound ?? .distantFuture
            let typed = heard.filter { $0.at >= since }.map(\.words)
            // The session asks of the edit in a task of its own: the
            // periodic task's feed takes no question (task 412, round 1).
            let answered = self.ownersAnswers(heardBy: by.holder, process: by.process, since: since)
            let said = self.ownersSaid(after: index, in: found.item, found.doc) + typed + answered
            guard let quoted = Self.quoted(quote, in: said) else { throw TrackerRefusal.editWord(number, edit) }
            return .onWord(by: by.name, decision, quote: quoted)
        }
    }

    private struct FoundEdit {
        let item: TrackerItem
        let doc: TrackerDocument
        let edit: RoutineEdit
        /// Where its note stands in the feed.
        let index: Int
    }

    /// Ends edit [edit] of periodic task [number] as [ending] says, once
    /// [ending] let it: a rejection writes the end alone, an acceptance
    /// the edit too, both in one commit. [shown] is what the owner's press
    /// saw, nil for a session's on their words.
    private func endEdit(
        number: RoutineKey, edit editNumber: Int, decision: RoutineEditDecision,
        shown: (base: String, scriptPrint: String?)?, ending: (FoundEdit) throws -> RoutineEditEnd
    ) throws {
        let (item, file, text, doc) = try routineDocument(number)
        guard let status = doc.routineStatus else { throw TrackerRefusal.routineHeaderBroken(number) }
        guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
        guard let state = doc.offers[editNumber], state.isEdit || state == .lapsed else {
            throw TrackerRefusal.routineEditGone(number, editNumber)
        }
        guard state == .edit else { throw TrackerRefusal.routineEditDecided(number, editNumber) }
        guard let index = doc.entries.firstIndex(where: { RoutineEdits.edit(in: $0)?.number == editNumber }),
            let edit = RoutineEdits.edit(in: doc.entries[index])
        else { throw TrackerRefusal.routineEditStale(number, editNumber) }
        let found = FoundEdit(item: item, doc: doc, edit: edit, index: index)
        if let shown, shown.base != edit.base { throw TrackerRefusal.routineEditStale(number, editNumber) }
        let end = try ending(found)

        var changed = doc
        var out = text
        var script: String?
        if decision == .accept {
            // Over the task as the session read it, or it would take back
            // what changed since (requirement 7).
            let now = RoutineEdits.base(doc, script: routineScript(folder: item.folder))
            guard now == edit.base else { throw TrackerRefusal.routineEditStale(number, editNumber) }
            if edit.touchesCommand {
                guard let shown, let allowed = shown.scriptPrint,
                    allowed == scriptPrint(after: edit, folder: item.folder, doc: doc)
                else { throw TrackerRefusal.routineEditNeedsAllow(number, editNumber) }
            }
            if let name = edit.script {
                guard let data = FileManager.default.contents(atPath: absolute(item.folder + "/" + name)) else {
                    throw TrackerRefusal.routineEditStale(number, editNumber)
                }
                script = String(decoding: data, as: UTF8.self)
            }
            if let title = edit.title?.now { changed.set("title", title) }
            if !edit.settings.isEmpty {
                var after = doc
                for (key, change) in edit.settings { after.set(key, change.now) }
                guard let settings = RoutineSettings(after) else { throw TrackerRefusal.badRoutine("routine_bad_value") }
                if let refusal = settings.refusal { throw TrackerRefusal.badRoutine(refusal) }
                // A moment that passed while the edit waited is refused as
                // it is set, and so is a new rule under a run going (task 393).
                try checkRuleChange(settings, of: &changed, key: number)
                Self.apply(settings, to: &changed, status: status, now: self.now, zone: writingZone)
            }
        }
        var states = changed.offers
        states[editNumber] = end.state
        changed.setOffers(states)
        out = TrackerFormat.replacingHeader(in: out, with: changed)
        if decision == .accept, let body = edit.text?.now {
            guard let replaced = TrackerFormat.replacingBody(in: out, with: body) else {
                throw TrackerRefusal.routineHeaderBroken(number)
            }
            out = replaced
        }
        out = TrackerFormat.appending(
            entry(note: .editEnded(RoutineEditOutcome(edit: editNumber, end: end))), to: out)
        if let script { try commit(script, file: item.folder + "/" + RoutineFormat.scriptFile, folder: item.folder) }
        try commit(out, file: file, folder: item.folder)
    }
}

/// An edit of a periodic task as the answers about the task give it.
struct RoutineEditView: Equatable, Sendable {
    let edit: RoutineEdit
    let state: TrackerOfferState
    /// The task changed after it was written: it can only be rejected.
    let stale: Bool
    /// The script it proposes, as its file holds it.
    let script: String?
    /// The print of the script in the folder once it is accepted, for one
    /// of the runner, the command or the script waiting: what Allow sends
    /// back (`TrackerDesk.scriptPrint(after:folder:doc:)`).
    let scriptPrint: String?
    /// The text of that script, for Allow to show what it allows: none for
    /// a runner with no command or a task with no script.
    let scriptAfter: String?
    /// The folder's `run.sh` as it is, for Allow to mark what changes: an
    /// agent's task keeps one the tab is not given (codex review of task
    /// 334, round 2, finding 2). Empty for none; nil when Allow is not
    /// asked.
    let scriptWas: String?
}

extension TrackerDesk {
    /// Routine task [number]'s print now and its edits, in the order of
    /// the feed; a state the header lacks reads from the edit's end notes.
    func routineEdits(_ number: RoutineKey) throws -> (base: String, edits: [RoutineEditView]) {
        let (item, _, _, doc) = try routineDocument(number)
        return Self.routineEdits(doc, path: absolute(item.folder))
    }

    /// [periodicEdits(_:)] of the task [doc] in [path], the whole path of
    /// its folder.
    static func routineEdits(_ doc: TrackerDocument, path: String) -> (base: String, edits: [RoutineEditView]) {
        let folderScript = FileManager.default.contents(atPath: path + "/" + RoutineFormat.scriptFile)
        let base = RoutineEdits.base(doc, script: folderScript)
        var ends: [Int: TrackerOfferState] = [:]
        for end in doc.entries.compactMap(RoutineEdits.end(in:)) { ends[end.edit] = end.end.state }
        let views = RoutineEdits.edits(in: doc).map { edit -> RoutineEditView in
            let state = doc.offers[edit.number] ?? ends[edit.number] ?? .edit
            let waiting = state == .edit
            let script = edit.script.flatMap { FileManager.default.contents(atPath: path + "/" + $0) }
                .map { String(decoding: $0, as: UTF8.self) }
            let after = waiting && edit.touchesCommand ? scriptAfter(edit, path: path, doc: doc) : nil
            return RoutineEditView(
                edit: edit, state: state, stale: waiting && edit.base != base, script: script,
                scriptPrint: after.map { $0.map(RoutineSettings.scriptPrint) ?? "" },
                scriptAfter: after.flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) },
                scriptWas: after == nil ? nil : folderScript.map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
        return (base, views)
    }

    /// Edit [edit] of periodic task [number] as its note says it, nil when
    /// there is none.
    func routineEdit(_ number: RoutineKey, _ edit: Int) -> RoutineEdit? {
        guard let doc = try? routineDocument(number).doc else { return nil }
        return RoutineEdits.edits(in: doc).first { $0.number == edit }
    }
}
