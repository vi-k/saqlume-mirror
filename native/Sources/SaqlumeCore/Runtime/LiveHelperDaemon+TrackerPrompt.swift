import Foundation

// The owner's words to a session that leads an epic go into the epic's feed:
// «мои промпты можно было бы синхронизировать и пересылать в эпик в чистом
// виде, как мои комментарии» (the owner, 2026-11-28). See
// `docs/records/2026-11-28-tracker-feed-design.md`. They go into the feed of
// a task the session holds as well, where its approval lets the session
// close it (task 58, 2026-12-01: «#45, #46 и #48 принимаю» was refused with
// owner_only, the words being in no feed).

extension LiveHelperDaemon {
    /// Puts `prompt`, the owner's message to a session from its
    /// `UserPromptSubmit`, into the feed of every open epic the session
    /// leads and of every open task it holds outside them ([feeds]), as a
    /// comment of the owner's that the session has read: it has the words,
    /// and nothing is typed into its console. An item another session holds
    /// is not written: the live holder of a task of the epic that the words
    /// name is told to read them there, where they count for it (task 63).
    ///
    /// Words naming no task are said to the one task on review the session
    /// may close or epic it leads waiting where the owner's words pass it
    /// (task 213), across every project ([addressee]), and to none when
    /// there are more; a «продолжай» by its form to the one task stopped at
    /// a stage's limit, when there is one. Decided once, before any feed is
    /// written, so one prompt is said to the same task in every feed.
    ///
    /// Every prompt of every session comes here, so the desks the helper
    /// has are asked first, from the index they keep (the desk checks the
    /// holder in the file before it writes). The processes are scanned only
    /// when none of those has an item the session holds, and once per
    /// session: its project may have no desk yet, as after the helper's
    /// restart.
    ///
    /// [process] is the session's, when its bridge found it: what another
    /// running process holds under the same id — a conversation `/resume`d
    /// there — gets none of the words (`heldBy`, task 179).
    ///
    /// [pictures], the files of those sent with the words, go where the
    /// words go, a copy into each item's folder (task 401); they choose no
    /// feed.
    func putOwnersWordsIntoTheFeeds(
        _ prompt: String, vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil,
        at moment: Date? = nil, pictures: [String] = []
    ) async {
        guard let words = Self.ownersWordsForTheFeed(prompt) else { return }
        // The session's own thread, not its root: a Codex subagent's thread
        // is told its task by the lead, and those are not the owner's words.
        let holder = "\(vendor.rawValue) \(sessionID)"
        rememberOwnersPrompt(words, to: holder, process: process, at: moment)
        let registry = sessionRegistry
        let mine = Self.holds(holder, process: process) { registry.running($0) }
        var held: [(desk: TrackerDesk, number: Int)] = []
        for project in trackerState.desks.keys.sorted() {
            guard let desk = trackerState.desks[project] else { continue }
            held += await Self.feeds(of: desk, heldBy: mine, words: words, by: desk.names()).map { (desk, $0) }
        }
        if held.isEmpty,
           let own = await trackerProjectOfSession(vendor: vendor, sessionID: sessionID, process: process),
           trackerState.desks[own] == nil, let desk = try? sessionTrackerDesk(project: own) {
            held = await Self.feeds(of: desk, heldBy: mine, words: words, by: desk.names()).map { (desk, $0) }
        }
        // Each line is said by itself (task 170): a line naming no task
        // goes to the addressee, though another names one.
        let addressee = await addressee(of: mine, in: held.map(\.desk), words: words)
        var owed = false
        for (desk, number) in held {
            do {
                let project = await desk.index().project
                let workflow = trackerWorkflow(project: project)
                let names = desk.names()
                let named = TrackerDesk.ownersNamedTasks(in: words, by: names)
                let (index, revision) = try await desk.applying(
                    .ownerSaid(
                        number: number, holder: holder, text: words,
                        addressee: addressee.map { $0.desk === desk ? $0.number : 0 } ?? 0,
                        process: process, workflow: workflow, pictures: pictures))
                if !Self.onlyDecides(words, in: workflow, language: trackerLanguage()(), by: names) { owed = true }
                await noteTrackerRevision(project: index.project, revision: revision)
                guard let epic = index.item(number), epic.isEpic, mine(epic) else { continue }
                let at = await Self.lastSaid(in: number, on: desk)
                for task in index.items where task.epic == number && task.closed == nil && named.contains(task.number) {
                    tellTheHolder(of: task, named: "in words to the lead of epic \(number)", at: at, in: index)
                }
            } catch {
                logFailure(component: "tracker", operation: "owners_words", error: error)
            }
        }
        if owed { owesTheFeed(.words, holder: .session(vendor: vendor, sessionID: sessionID)) }
    }

    /// Whether the owner's [words] only accept a gate or let a task go on
    /// (`TrackerAcceptance.onlyDecides`): the tracker writes the line itself.
    nonisolated static func onlyDecides(
        _ words: String, in workflow: TrackerWorkflowChoice, language: AppLanguage.Resolved, by names: TrackerMentions
    ) -> Bool {
        TrackerAcceptance.onlyDecides(
            TrackerFormat.withoutPictures(TrackerDesk.ownWords(words)), language: language,
            workflow: workflow.workflow, by: names)
    }

    /// Leaves [holder] what it owes a feed, once however often it is said
    /// (task 447). Nothing stands at the end of agy's turn to ask for it.
    func owesTheFeed(_ due: FeedDue, holder: LeaseHolder) {
        guard case let .session(vendor, sessionID) = holder, vendor != .agy else { return }
        paidTheFeed(due, holder: holder)
        _ = try? feedDueBox?.post(due.notice, vendor: vendor, sessionID: sessionID)
    }

    /// Takes away what [holder] owed a feed: it wrote, or cannot any more.
    func paidTheFeed(_ due: FeedDue, holder: LeaseHolder) {
        guard case let .session(vendor, sessionID) = holder else { return }
        _ = feedDueBox?.withdraw(due.notice, vendor: vendor, sessionID: sessionID)
    }

    /// What a session owes the feed of [item] for what the owner sent it.
    nonisolated static func answerDue(_ item: TrackerItem) -> FeedDue {
        .answer("\(item.isEpic ? "epic" : item.isRelease ? "release" : "task") \(item.number)")
    }

    /// Whether a session that has read the entries at [places] of a feed owes
    /// an answer there: not to words that only decide, for which the tracker
    /// writes the line itself, nor to a packet whose [comments] on the
    /// changes are all answered or closed (task 382).
    func wantsAnswer(
        _ places: [Int], of doc: TrackerDocument, comments: TrackerLineComments?, project: String
    ) -> Bool {
        guard !places.isEmpty else { return false }
        let workflow = trackerWorkflow(project: project), language = trackerLanguage()()
        let names = trackerMentions(in: project)()
        let packets = doc.packets
        return places.contains { place in
            guard doc.entries.indices.contains(place) else { return false }
            if let packet = packets[place] { return comments?.due(in: packet).isEmpty == false }
            return !Self.onlyDecides(doc.entries[place].text, in: workflow, language: language, by: names)
        }
    }

    /// Takes away the answers owed on the items that a change from [before]
    /// to [after] closed, or took from the session at work on them: the
    /// session cannot answer in the archive, and what waited is a comment to
    /// whoever takes the item (task 447).
    func forgetAnswersDue(before: TrackerIndex, after: TrackerIndex) {
        for item in before.items {
            guard let holder = item.session.flatMap(Self.trackerHolder) else { continue }
            let now = after.item(item.number)
            if now?.session != item.session || now?.closed != nil {
                paidTheFeed(Self.answerDue(item), holder: holder)
            }
        }
    }

    /// Keeps [words] among the owner's last prompts to [holder]
    /// (`TrackerState.ownersPrompts`, task 167): a session with no task in
    /// any feed quotes them to add a deferred task. Past
    /// `sessionProjectsKept` sessions the helper forgets them all, as it
    /// forgets their projects.
    ///
    /// Without what they quote ([TrackerDesk.ownWords]): a session quotes the
    /// owner's own words alone.
    ///
    /// Kept by [process] too, when known: another process under the same id
    /// quotes none of them (task 179).
    ///
    /// [moment] is when the hook fired, not later than now: a hook that
    /// reaches the helper late keeps the moment the owner said the words
    /// (task 187).
    func rememberOwnersPrompt(
        _ words: String, to holder: String, process: ProcessIdentity? = nil, at moment: Date? = nil
    ) {
        let key = Self.promptsKey(holder, process)
        if trackerState.ownersPrompts[key] == nil, trackerState.ownersPrompts.count >= Self.sessionProjectsKept {
            trackerState.ownersPrompts.removeAll()
        }
        var kept = trackerState.ownersPrompts[key] ?? []
        let now = dependencies.clock()
        kept.append(TrackerHeardWords(words: TrackerDesk.ownWords(words), at: min(moment ?? now, now)))
        trackerState.ownersPrompts[key] = Array(kept.suffix(Self.ownersPromptsKept))
        forgetRefusals(of: holder, process: process, before: min(moment ?? now, now))
    }

    /// The owner's prompts [holder] of [process] heard: those told it, and
    /// those told its id with no process known, which are any process's.
    func ownersPrompts(heardBy holder: String, process: ProcessIdentity?) -> [String] {
        heardPrompts(heardBy: holder, process: process).map(\.words)
    }

    /// [ownersPrompts] with when the helper heard each (task 187).
    func heardPrompts(heardBy holder: String, process: ProcessIdentity?) -> [TrackerHeardWords] {
        let bare = trackerState.ownersPrompts[holder] ?? []
        guard process != nil else { return bare }
        return bare + (trackerState.ownersPrompts[Self.promptsKey(holder, process)] ?? [])
    }

    /// The key [ownersPrompts] and the projects of sessions are kept by.
    nonisolated static func promptsKey(_ holder: String, _ process: ProcessIdentity?) -> String {
        process.map { "\(holder) \($0.written)" } ?? holder
    }

    /// Whether what an item holds is [holder] of [process]'s (`heldBy`).
    nonisolated static func holds(
        _ holder: String, process: ProcessIdentity?, running: @escaping (ProcessIdentity) -> Bool
    ) -> (TrackerItem) -> Bool {
        { item in
            guard let held = item.held else { return false }
            return heldBy(
                (id: held.id, process: held.process), caller: (id: holder, process: process), running: running)
        }
    }

    /// The most prompts of the owner's kept for one session.
    static let ownersPromptsKept = 50

    /// The one task on review, of the [desks] that have the session's items,
    /// that [holder] may close: one it holds, or one of an epic it leads
    /// that no other live session holds; an epic it leads waiting where the
    /// owner's words pass it (`TrackerDesk.waitsOnWords`: at a gate of its
    /// cycle before its last stage) counts as one more (task 213), and so
    /// does a release it leads waiting at its gate before publishing (task
    /// 290). With more, the one whose gate [words] accept by their form
    /// (`TrackerDesk.takesByForm`, the first review of task 233); nil when
    /// none or more are left.
    /// Words that go on, a «продолжай» by its form, go to the one such
    /// task on review or at work stopped at a stage's limit, whose
    /// «продолжай» the desk reads, when there are any (task 170, the codex
    /// review, rounds 2 and 3): other words keep to the task on review, a
    /// stop of another task taking nothing from it.
    private func addressee(
        of holder: (TrackerItem) -> Bool, in desks: [TrackerDesk], words: String
    ) async -> (desk: TrackerDesk, number: Int)? {
        var found: [(desk: TrackerDesk, number: Int)] = []
        // The items of [found] with their workflows, to read the words at
        // their gates.
        var gates: [(item: TrackerItem, workflow: TrackerWorkflowChoice, unnamed: String, names: TrackerMentions)] = []
        var stopped: [(desk: TrackerDesk, number: Int)] = []
        var seen: Set<ObjectIdentifier> = []
        let language = trackerLanguage()()
        for desk in desks where seen.insert(ObjectIdentifier(desk)).inserted {
            // By the names its project's words have (task 527). Only the
            // lines naming no task choose their addressee: a «#143
            // продолжай» is no «продолжай» to it (the codex review of task
            // 170, round 4).
            let names = desk.names()
            guard !TrackerDesk.everyLineNamesATask(words, by: names) else { continue }
            let unnamed = TrackerDesk.unnamedLines(words, by: names)
            let continuing = TrackerAcceptance.continues(unnamed, language: language, by: names)
            let index = await desk.index()
            let items = index.items.filter { $0.closed == nil }
            let led = Set(items.filter { $0.isEpic && holder($0) }.map(\.number))
            // An epic it leads waiting where the owner's words pass it (task
            // 213), on its last stage too (task 233): at a key its cycle no
            // longer has as a gate they pass nothing, and a task keeps them.
            let workflow = trackerWorkflow(project: index.project)
            for epic in items where led.contains(epic.number) && TrackerDesk.waitsOnWords(epic, in: workflow) {
                found.append((desk, epic.number))
                gates.append((epic, workflow, unnamed, names))
            }
            // A release it leads waiting at its gate before publishing, as
            // an epic (task 290).
            for release in items where release.isRelease && holder(release)
                && TrackerDesk.waitsOnWords(release, in: workflow)
            {
                found.append((desk, release.number))
                gates.append((release, workflow, unnamed, names))
            }
            for item in items where !item.isEpic && (item.status == .review || item.status == .working) {
                let mine = holder(item)
                let others = item.session.flatMap(Self.trackerHolder).map { trackerLive($0) } ?? false
                guard mine || ((item.epic.map(led.contains) ?? false) && !others) else { continue }
                if item.status == .review {
                    found.append((desk, item.number))
                    gates.append((item, workflow, unnamed, names))
                }
                if continuing, item.limits?.over != nil { stopped.append((desk, item.number)) }
            }
        }
        let pool = stopped.isEmpty ? found : stopped
        if pool.count == 1 { return pool[0] }
        guard pool.count > 1, stopped.isEmpty else { return nil }
        let fit = found.indices.filter {
            TrackerDesk.takesByForm(
                gates[$0].unnamed, gates[$0].item, workflow: gates[$0].workflow, language: language, by: gates[$0].names)
        }
        return fit.count == 1 ? found[fit[0]] : nil
    }

    /// When the owner's last entry in item [number]'s feed was written, as
    /// the feed says it.
    static func lastSaid(in number: Int, on desk: TrackerDesk) async -> String? {
        try? await desk.task(number).entries.last { $0.author == "owner" }?.at
    }

    /// Tells the live session holding [task], when it is not the one the
    /// words were said to, that the owner named the task [where]: words it
    /// reads in the epic's feed, where they count for it (task 63).
    func tellTheHolder(of task: TrackerItem, named place: String, at: String?, in index: TrackerIndex) {
        tellTheHolder(of: task, "the owner named task \(task.number) \"\(task.title)\" \(place)", at: at, in: index)
    }

    /// The same for words naming no task, said to [task] as the epic's one
    /// task on review: they count for it as well (the codex review of task
    /// 65, finding 3).
    func tellTheHolder(of task: TrackerItem, saidTo place: String, at: String?, in index: TrackerIndex) {
        tellTheHolder(
            of: task,
            "the owner's words \(place), naming no task, are said to task \(task.number) "
                + "\"\(task.title)\", the epic's one task on review",
            at: at, in: index)
    }

    /// [at] is the entry's moment, by which the holder finds it: `words` asks
    /// for the owner's words to the lead, which the feed does not show and
    /// which may be many (task 447).
    private func tellTheHolder(of task: TrackerItem, _ what: String, at: String?, in index: TrackerIndex) {
        guard let epic = task.epic, let value = task.session,
              !Self.oneSession(task.held, index.item(epic)?.held),
              let holder = Self.trackerHolder(value), trackerLive(holder)
        else { return }
        // About the epic, which the note bids it read: its reading lets the
        // holder woken go (finding 5 of the review of task 277).
        tellTracker(
            holder,
            "Saqlume: \(what). Read it with describe_tracker, epic \(epic) and words true"
                + (at.map { ": the owner's entry at \($0)." } ?? "."),
            process: task.sessionProcess, about: epic)
    }

    /// Whether [a] and [b] are one session: the same id, and the same
    /// process unless one of them is not known. A task's holder running in
    /// another process than the epic's lead under the same id did not hear
    /// the lead's words (the fifth review of task 179).
    nonisolated static func oneSession(_ a: TrackerHeld?, _ b: TrackerHeld?) -> Bool {
        guard let a, let b, a.id == b.id else { return false }
        guard let left = a.process, let right = b.process else { return true }
        return left == right
    }

    /// The items of `desk` whose feeds get [words]: the open epics `holder`
    /// leads, and the open tasks it holds outside them — the epic's feed
    /// already has the words for a task of its own. Words that name some of
    /// the tasks it holds (`#45`, `TrackerDesk.namedTasks`) go into those of them only:
    /// «#45 принимаю» is no word on #48, which the session holds as well,
    /// and «#5 принимаю» on a task of its epic, whoever holds it, is a word
    /// on none of the others (task 63). Words that name none of them go
    /// into all of them, and so do words with a line naming no task
    /// (task 170).
    static func feeds(
        of desk: TrackerDesk, heldBy holder: String, words: String, by names: TrackerMentions
    ) async -> [Int] {
        await feeds(of: desk, heldBy: { $0.session == holder }, words: words, by: names)
    }

    /// `feeds`, of the items [holder] says are the session's (`holds`).
    static func feeds(
        of desk: TrackerDesk, heldBy holder: (TrackerItem) -> Bool, words: String, by names: TrackerMentions
    ) async -> [Int] {
        let items = await desk.index().items.filter { $0.closed == nil }
        let held = items.filter(holder)
        let led = Set(held.filter(\.isEpic).map(\.number))
        let mentioned = TrackerDesk.ownersNamedTasks(in: words, by: names)
        // A line naming no task beside them goes to the addressee, whose
        // feed has to have it (task 170, the codex review, round 4).
        let named = TrackerDesk.everyLineNamesATask(words, by: names) && items.contains { item in
            !item.isEpic && mentioned.contains(item.number)
                && (holder(item) || (item.epic.map(led.contains) ?? false))
        }
        let tasks = held.filter { item in
            !item.isEpic && !(item.epic.map(led.contains) ?? false)
                && (!named || mentioned.contains(item.number))
        }
        return held.filter(\.isEpic).map(\.number) + tasks.map(\.number)
    }

    /// The owner's words as the feed keeps them, or nil when they are not
    /// words to the epic: a line the window typed (`Saqlume: …`, or an
    /// event of the stages it printed, `[event 3-1] Saqlume: …`), a command
    /// of the agent's program (`/clear`, `/review now`: a first word that
    /// starts with `/` and has no other, so a path such as `/Users/…` stays
    /// words) or of the shell (`!…`). The marks Claude Code puts round a
    /// pasted text go, as the conversation drops them (`unmarkPasted` on the
    /// window's side).
    nonisolated static func ownersWordsForTheFeed(_ prompt: String) -> String? {
        let words = unmarkPasted(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !isWindowsLine(words), !words.hasPrefix("!"),
              words.range(of: #"^/[^\s/]+(\s|$)"#, options: .regularExpression) == nil
        else { return nil }
        return words
    }

    /// [prompt] without `<pasted_content id="…">` on a line before a pasted
    /// text and `</pasted_content id="…">` on one after it.
    nonisolated static func unmarkPasted(_ prompt: String) -> String {
        guard prompt.contains("pasted_content") else { return prompt }
        return prompt
            .replacingOccurrences(
                of: #"<pasted_content(?: id="[^"\n]*")?>[ \t]*\n?"#, with: "", options: .regularExpression)
            .replacingOccurrences(
                of: #"\n?[ \t]*</pasted_content(?: id="[^"\n]*")?>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// [prompt] without the texts the owner pasted into it, each between
    /// `<pasted_content …>` and its closing tag, which may carry more than an
    /// id: the owner's own words, which say the writing system the owner
    /// writes in (task 313). An error pasted in English alone, in a
    /// conversation in Russian, held the next answer in Russian to Latin.
    /// The opening tag stands at the start of a line, as Claude Code puts it:
    /// one named inside a line is the owner's words. A paste with no closing
    /// tag after it runs to the end: the hook carries a message only so long
    /// (`SessionSummary.longestAnswer`), and its cut takes the closing tag
    /// of a longer paste and the words after it (the review of task 313).
    nonisolated static func withoutPasted(_ prompt: String) -> String {
        guard prompt.contains("pasted_content") else { return prompt }
        return prompt.replacingOccurrences(
            of: #"(?m)^[ \t]*<pasted_content(?:\s[^>\n]*)?>[\s\S]*?(?:</pasted_content(?:\s[^>\n]*)?>|\z)"#,
            with: "\n", options: .regularExpression)
    }

    /// The project the session's folder is in, when it has a tracker, from
    /// a scan of the processes; nil when it has none, or when the session
    /// or its folder is not known yet. A session keeps its folder, so the
    /// answer is kept for it, unless it was not known.
    ///
    /// The session of [process], when known: another process under the same
    /// id may work in another folder (task 179).
    private func trackerProjectOfSession(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil
    ) async -> String? {
        let key = Self.promptsKey("\(vendor.rawValue) \(sessionID)", process)
        if let known = trackerState.sessionProjects[key] { return known.isEmpty ? nil : known }
        guard let processes = try? await processScans.fresh() else { return nil }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        guard let session = process.flatMap({ process in sessions.first { $0.ownProcess == process } })
                ?? Self.tracked(vendor, sessionID, sessions: sessions, shape: shape),
              let folder = shape.folder(of: session.rootIdentity, among: processes)
        else { return nil }
        let project = Self.trackerProject(of: folder).flatMap { project in
            trackerState.desks[project] != nil || TrackerScan.hasHome(project: project) ? project : nil
        }
        if trackerState.sessionProjects.count >= Self.sessionProjectsKept {
            trackerState.sessionProjects.removeAll()
        }
        trackerState.sessionProjects[key] = project ?? ""
        return project
    }

    /// The sessions whose projects are kept at most, before the helper
    /// forgets them all and asks the processes again.
    static let sessionProjectsKept = 1_000
}
