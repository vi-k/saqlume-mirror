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
    /// may close, across every project ([addressee]), and to none when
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
    func putOwnersWordsIntoTheFeeds(_ prompt: String, vendor: AgentVendor, sessionID: String) async {
        guard let words = Self.ownersWordsForTheFeed(prompt) else { return }
        // The session's own thread, not its root: a Codex subagent's thread
        // is told its task by the lead, and those are not the owner's words.
        let holder = "\(vendor.rawValue) \(sessionID)"
        rememberOwnersPrompt(words, to: holder)
        var held: [(desk: TrackerDesk, number: Int)] = []
        for project in trackerState.desks.keys.sorted() {
            guard let desk = trackerState.desks[project] else { continue }
            held += await Self.feeds(of: desk, heldBy: holder, words: words).map { (desk, $0) }
        }
        if held.isEmpty, let own = await trackerProjectOfSession(vendor: vendor, sessionID: sessionID),
           trackerState.desks[own] == nil, let desk = try? sessionTrackerDesk(project: own) {
            held = await Self.feeds(of: desk, heldBy: holder, words: words).map { (desk, $0) }
        }
        let named = TrackerDesk.ownersNamedTasks(in: words)
        // Only the lines naming no task choose their addressee: a
        // «#143 продолжай» is no «продолжай» to it (the codex review of
        // task 170, round 4).
        let continuing = TrackerAcceptance.continues(
            TrackerDesk.unnamedLines(words), language: trackerLanguage()())
        // Each line is said by itself (task 170): a line naming no task
        // goes to the addressee, though another names one.
        let addressee =
            TrackerDesk.everyLineNamesATask(words)
            ? nil : await addressee(of: holder, in: held.map(\.desk), continuing: continuing)
        for (desk, number) in held {
            do {
                let (index, revision) = try await desk.applying(
                    .ownerSaid(
                        number: number, holder: holder, text: words,
                        addressee: addressee.map { $0.desk === desk ? $0.number : 0 } ?? 0))
                await noteTrackerRevision(project: index.project, revision: revision)
                guard let epic = index.item(number), epic.isEpic, epic.session == holder else { continue }
                for task in index.items where task.epic == number && task.closed == nil && named.contains(task.number) {
                    tellTheHolder(of: task, named: "in words to the lead of epic \(number)", in: index)
                }
            } catch {
                logFailure(component: "tracker", operation: "owners_words", error: error)
            }
        }
    }

    /// Keeps [words] among the owner's last prompts to [holder]
    /// (`TrackerState.ownersPrompts`, task 167): a session with no task in
    /// any feed quotes them to add a deferred task. Past
    /// `sessionProjectsKept` sessions the helper forgets them all, as it
    /// forgets their projects.
    func rememberOwnersPrompt(_ words: String, to holder: String) {
        if trackerState.ownersPrompts[holder] == nil, trackerState.ownersPrompts.count >= Self.sessionProjectsKept {
            trackerState.ownersPrompts.removeAll()
        }
        var kept = trackerState.ownersPrompts[holder] ?? []
        kept.append(words)
        trackerState.ownersPrompts[holder] = Array(kept.suffix(Self.ownersPromptsKept))
    }

    /// The most prompts of the owner's kept for one session.
    static let ownersPromptsKept = 50

    /// The one task on review, of the [desks] that have the session's items,
    /// that [holder] may close: one it holds, or one of an epic it leads
    /// that no other live session holds. Nil when there are none or more.
    /// Words [continuing], a «продолжай» by its form, go to the one such
    /// task on review or at work stopped at a stage's limit, whose
    /// «продолжай» the desk reads, when there are any (task 170, the codex
    /// review, rounds 2 and 3): other words keep to the task on review, a
    /// stop of another task taking nothing from it.
    private func addressee(
        of holder: String, in desks: [TrackerDesk], continuing: Bool
    ) async -> (desk: TrackerDesk, number: Int)? {
        var found: [(desk: TrackerDesk, number: Int)] = []
        var stopped: [(desk: TrackerDesk, number: Int)] = []
        var seen: Set<ObjectIdentifier> = []
        for desk in desks where seen.insert(ObjectIdentifier(desk)).inserted {
            let items = await desk.index().items.filter { $0.closed == nil }
            let led = Set(items.filter { $0.isEpic && $0.session == holder }.map(\.number))
            for item in items where !item.isEpic && (item.status == .review || item.status == .working) {
                let mine = item.session == holder
                let others = item.session.flatMap(Self.trackerHolder).map { trackerLive($0) } ?? false
                guard mine || ((item.epic.map(led.contains) ?? false) && !others) else { continue }
                if item.status == .review { found.append((desk, item.number)) }
                if item.limits?.over != nil { stopped.append((desk, item.number)) }
            }
        }
        let pool = continuing && !stopped.isEmpty ? stopped : found
        return pool.count == 1 ? pool[0] : nil
    }

    /// Tells the live session holding [task], when it is not the one the
    /// words were said to, that the owner named the task [where]: words it
    /// reads in the epic's feed, where they count for it (task 63).
    func tellTheHolder(of task: TrackerItem, named place: String, in index: TrackerIndex) {
        tellTheHolder(of: task, "the owner named task \(task.number) \"\(task.title)\" \(place)", in: index)
    }

    /// The same for words naming no task, said to [task] as the epic's one
    /// task on review: they count for it as well (the codex review of task
    /// 65, finding 3).
    func tellTheHolder(of task: TrackerItem, saidTo place: String, in index: TrackerIndex) {
        tellTheHolder(
            of: task,
            "the owner's words \(place), naming no task, are said to task \(task.number) "
                + "\"\(task.title)\", the epic's one task on review",
            in: index)
    }

    private func tellTheHolder(of task: TrackerItem, _ what: String, in index: TrackerIndex) {
        guard let epic = task.epic, let value = task.session,
              index.item(epic)?.session != value,
              let holder = Self.trackerHolder(value), trackerLive(holder)
        else { return }
        tellTracker(holder, "Saqlume: \(what). Read it with describe_tracker, epic \(epic).")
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
    static func feeds(of desk: TrackerDesk, heldBy holder: String, words: String) async -> [Int] {
        let items = await desk.index().items.filter { $0.closed == nil }
        let held = items.filter { $0.session == holder }
        let led = Set(held.filter(\.isEpic).map(\.number))
        let mentioned = TrackerDesk.namedTasks(in: words)
        // A line naming no task beside them goes to the addressee, whose
        // feed has to have it (task 170, the codex review, round 4).
        let named = TrackerDesk.everyLineNamesATask(words) && items.contains { item in
            !item.isEpic && mentioned.contains(item.number)
                && (item.session == holder || (item.epic.map(led.contains) ?? false))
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

    /// The project the session's folder is in, when it has a tracker, from
    /// a scan of the processes; nil when it has none, or when the session
    /// or its folder is not known yet. A session keeps its folder, so the
    /// answer is kept for it, unless it was not known.
    private func trackerProjectOfSession(vendor: AgentVendor, sessionID: String) async -> String? {
        let key = "\(vendor.rawValue) \(sessionID)"
        if let known = trackerState.sessionProjects[key] { return known.isEmpty ? nil : known }
        guard let processes = try? await processScans.fresh() else { return nil }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        guard let session = Self.tracked(vendor, sessionID, sessions: sessions, shape: shape),
              let folder = processes.first(where: { $0.identity == session.rootIdentity })?.cwd
        else { return nil }
        let project = Self.trackerProject(of: folder).flatMap { project in
            trackerState.desks[project] != nil || TrackerScan.scan(project: project).exists ? project : nil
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
