import Foundation

// The window's route to the analytics of a project's tracker
// (`tracker_analytics`, task 269): what review, the bar, the gates, the
// offers and the times came to over a period, and how they changed. The
// reading of feeds, live and archived, came of the stage figures (task
// 102, `docs/records/2026-12-05-stage-stats-design.md`).

/// An archived file as the analytics keep it, once a run: of a task, the
/// entries of its feed said to it and the type its header says; of an
/// epic, the owner's words it said, by the task they were said to, and its
/// notes of offers and their decisions. Nothing else of either is kept
/// (codex review of task 165, round 4, finding 7), and an epic's words are
/// sorted out once a snapshot, not once a task an asking (round 4,
/// finding 1).
enum TrackerArchivedFile: Sendable {
    case task(entries: [TrackerEntry], type: TrackerTaskType?)
    case epic(words: [Int: [TrackerEntry]], offers: [TrackerEntry])
}

/// What a reading of archived files found, by key.
struct TrackerArchivedReading: Sendable {
    enum Found: Sendable {
        case feed(TrackerArchivedFile)
        /// The history has no such snapshot.
        case missing
        /// Git failed: read again on the next asking (codex review of task
        /// 165, round 2, finding 5).
        case failed
    }

    let feeds: [String: Found]
}

/// The period the window asks the analytics of: the last days (7, 30) or
/// all time (nil), or from a change to now.
enum TrackerAnalyticsAsked: Equatable, Sendable {
    case days(Int?)
    case since(Date)
}

extension LiveHelperDaemon {
    /// The analytics of `project`, for the owner's window alone. Read on
    /// the asking, outside the desk's queue: the live items from their
    /// files, as `tracker_task` reads them, the archived ones from the
    /// history of the tracker, each once a run (`TrackerState.archivedFeeds`),
    /// with the owner's words their epics' feeds said to them. Dropped tasks
    /// and epics count too: their results and offers do. With [type] only
    /// the tasks of that type count, a task with no type by the type it
    /// goes by, and no epic: the stages, the gates and the rules are of
    /// that type's cycle and of the project's files it is built of (task
    /// 424). A key the project has not is refused with its types.
    func trackerAnalytics(
        project: String, asked: TrackerAnalyticsAsked, type typeAsked: TrackerTypeKey? = nil,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let index = await desk.listing().index
        guard index.exists else { throw TrackerRefusal.noTracker }
        let root = desk.history
        // The zone a time written without its offset is read in (task 163).
        let zone = desk.zone
        let archive = index.archive?.rows ?? []
        let rows = archive.filter { $0.kind == .task }
        let archivedEpics = Dictionary(
            archive.filter { $0.kind == .epic }.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        let liveEpics = Dictionary(
            index.items.filter(\.isEpic).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        // The files of one commit at once (codex review of task 165, round
        // 5, finding 2); a test's reading of one file at a time stops at a
        // commit the history lacks, as `shownAll` does.
        let showAll: @Sendable (HistoryRoot, String, [HistoryPath]) -> [HistoryPath: TrackerHistory.Shown] =
            if let one = trackerState.archivedShow {
                { root, commit, paths in
                    var found: [HistoryPath: TrackerHistory.Shown] = [:]
                    for path in paths where found[path] == nil {
                        found[path] = one(root, commit, path)
                        if found[path] == .failed, !TrackerHistory.hasCommit(root, commit) {
                            for rest in paths where found[rest] == nil { found[rest] = .failed }
                        }
                    }
                    return found
                }
            } else {
                { TrackerHistory.shownAll($0, revision: $1, paths: $2) }
            }
        // An epic's words sorted out by task, counted for a test (task 298).
        let sorted = trackerState.epicSorted
        let names = trackerMentions(in: index.project)()
        let sortWords: @Sendable (TrackerDocument) -> [Int: [TrackerEntry]] = { doc in
            sorted?()
            return Self.epicWords(doc, by: names)
        }
        // The project's reading of a key: another project's may miss what
        // this one has (codex review of task 165, finding 3).
        func place(_ key: String) -> String { root.path + "\n" + key }
        func file(_ row: TrackerArchiveRow) -> HistoryPath {
            row.path.appending(row.kind == .epic ? "epic.md" : "task.md")
        }
        // The archived files to read: the tasks' and the epics', whose
        // words their tasks hold and whose offers count.
        let epicRows = archive.filter { $0.kind == .epic && liveEpics[$0.number] == nil }
        let unknown = (rows + epicRows).filter {
            let key = place(Self.archivedFeedKey($0))
            return trackerState.archivedFeeds[key] == nil && !trackerState.archivedLost.contains(key)
        }
        if !unknown.isEmpty {
            var waiting: [Task<TrackerArchivedReading, Never>] = []
            var fresh: [TrackerArchiveRow] = []
            var asked = Set<String>()
            for row in unknown {
                let key = Self.archivedFeedKey(row)
                guard asked.insert(key).inserted else { continue }
                // One under way, begun by an asking before: wait on it
                // (task 165). What it reads is of the snapshot alone, the
                // same at any head of the history (codex review of task
                // 165, round 3, finding 7).
                if let under = trackerState.archivedReading[place(key)] {
                    if !waiting.contains(under) { waiting.append(under) }
                } else {
                    fresh.append(row)
                }
            }
            if !fresh.isEmpty {
                let reading = Task.detached { () -> TrackerArchivedReading in
                    var read: [String: TrackerArchivedReading.Found] = [:]
                    // By commit: one listing and one reading of blobs for
                    // all its files; a commit the history lacks is asked
                    // once (codex review of task 165, round 4, finding 4).
                    var commits: [String] = []
                    var ofCommit: [String: [TrackerArchiveRow]] = [:]
                    for row in fresh {
                        if ofCommit[row.commit] == nil { commits.append(row.commit) }
                        ofCommit[row.commit, default: []].append(row)
                    }
                    for commit in commits {
                        let rows = ofCommit[commit] ?? []
                        let shown = showAll(root, commit, rows.map(file))
                        for row in rows {
                            let key = Self.archivedFeedKey(row)
                            switch shown[file(row)] ?? .failed {
                            case .file(let data):
                                let doc = TrackerFormat.parse(String(decoding: data, as: UTF8.self))
                                read[key] = .feed(
                                    row.kind == .epic
                                        ? .epic(words: sortWords(doc), offers: Self.offerNotes(doc))
                                        : .task(
                                            entries: Self.ownEntries(of: row.number, feed: doc, by: names), type: doc.taskType))
                            case .missing: read[key] = .missing
                            case .failed: read[key] = .failed
                            }
                        }
                    }
                    return TrackerArchivedReading(feeds: read)
                }
                // Set before the first wait: an asking that comes meanwhile
                // finds the reading under way.
                for row in fresh { trackerState.archivedReading[place(Self.archivedFeedKey(row))] = reading }
                waiting.append(reading)
            }
            for reading in waiting {
                let read = await reading.value
                for (key, found) in read.feeds {
                    if trackerState.archivedReading[place(key)] == reading {
                        trackerState.archivedReading[place(key)] = nil
                    }
                    switch found {
                    case .feed(let feed): trackerState.archivedFeeds[place(key)] = feed
                    case .missing: trackerState.archivedLost.insert(place(key))
                    // Unread this asking, read again on the next.
                    case .failed: break
                    }
                }
            }
        }
        let feeds = trackerState.archivedFeeds
        let lost = trackerState.archivedLost
        // An epic's words by task, live or archived: the owner's words said
        // there to its tasks; a live epic's read once an asking. `read`
        // false of an archived one git failed to give this asking, or whose
        // snapshot the history lacks, of a live one whose file cannot be
        // read, and of one neither the list nor the archive has: its tasks'
        // ways are not whole (codex review of task 165, round 3, finding 2;
        // round 4, finding 2; round 5, finding 3).
        func epicWords() -> (Int?) -> (read: Bool, words: [Int: [TrackerEntry]]) {
            var known: [Int: [Int: [TrackerEntry]]?] = [:]
            return { number in
                guard let number else { return (true, [:]) }
                if let epic = liveEpics[number] {
                    let words = known[number] ?? Self.liveFeed(of: epic, in: index).map(sortWords)
                    known[number] = .some(words)
                    return (words != nil, words ?? [:])
                }
                guard let row = archivedEpics[number] else { return (false, [:]) }
                guard case let .epic(words, _)? = feeds[place(Self.archivedFeedKey(row))] else { return (false, [:]) }
                return (true, words)
            }
        }
        // The workflow and its rules as one reading of the project's file
        // gives them, after the archive (codex review of task 165, finding
        // 6; round 2, finding 7).
        let (current, file) = consistentWorkflow(project: index.project)
        if let typeAsked, current.type(typeAsked) == nil {
            throw TrackerRefusal.badType(nil, key: typeAsked, offered: current.types.map(\.key))
        }
        // The cycle of a task with no type, or of the type asked, whose
        // stages the answer names; each task's way by its type's (task 424).
        let cycle = TrackerDesk.cycle(of: .task, type: typeAsked, in: current)
        let way = { (type: TrackerTaskType?) in Self.analyticsWay(type: type, in: current, common: cycle) }
        // Whether a task of [key] counts: every one, or one of the type
        // asked, a task with no type by the type it goes by.
        let untypedGoesBy = TrackerDesk.typeChoice(of: nil, in: current)?.key
        let counts = { (key: TrackerTaskType?) -> Bool in typeAsked == nil || (key ?? untypedGoesBy) == typeAsked }
        let read = await Task.detached { () -> (items: [TrackerAnalyticsItem], unread: [TrackerArchiveRow]) in
            let epic = epicWords()
            var items: [TrackerAnalyticsItem] = []
            // A periodic task goes by no stages (task 84): no figures.
            for item in index.items where !item.isRelease && !item.isRoutine && !item.duplicate {
                if item.isEpic ? typeAsked != nil : !counts(item.type) { continue }
                guard let feed = Self.liveFeed(of: item, in: index) else { continue }
                if item.isEpic {
                    items.append(
                        TrackerAnalyticsItem(
                            number: item.number, title: item.title, isEpic: true, entries: Self.offerNotes(feed)))
                    continue
                }
                let entries = Self.stageFeed(
                    of: item.number, entries: Self.ownEntries(of: item.number, feed: feed, by: names),
                    words: epic(item.epic).words[item.number] ?? [], zone: zone)
                // By its type's whole order: a step from a stage its type
                // has since left out is still a step back (review of task
                // 104).
                let (order, gates) = way(item.type)
                items.append(
                    TrackerAnalyticsItem(
                        number: item.number, title: item.title, type: item.type, entries: entries,
                        order: order, gates: gates))
            }
            var unread: [TrackerArchiveRow] = []
            for row in epicRows where typeAsked == nil {
                guard case let .epic(_, offers)? = feeds[place(Self.archivedFeedKey(row))] else {
                    unread.append(row)
                    continue
                }
                items.append(TrackerAnalyticsItem(number: row.number, title: row.title, isEpic: true, entries: offers))
            }
            for row in rows {
                guard case let .task(entries, type)? = feeds[place(Self.archivedFeedKey(row))] else {
                    // Of the type asked, as far as its row tells.
                    if counts(row.type) { unread.append(row) }
                    continue
                }
                if !counts(row.type ?? type) { continue }
                let words = epic(row.epic)
                guard words.read else {
                    unread.append(row)
                    continue
                }
                let steps = Self.stageFeed(
                    of: row.number, entries: entries, words: words.words[row.number] ?? [], zone: zone)
                // A row from before task 104 says no type: its snapshot's
                // header does (task 165). Its way by the order it went by,
                // which its row keeps (`archivedOrder`), else its type's
                // now.
                let now = way(row.type ?? type)
                items.append(
                    TrackerAnalyticsItem(
                        number: row.number, title: row.title, type: row.type ?? type, entries: steps,
                        order: row.cycle?.map(\.id) ?? now.order,
                        gates: row.cycle.map { Set($0.filter(\.gate).map(\.id)) } ?? now.gates))
            }
            return (items, unread)
        }.value
        // The stages and gates the answer names: of the type asked, its
        // cycle's; without one, those of the types of the project's list
        // and of the tasks counted, so the rules and gates of a type the
        // common cycle has not are there too (review of task 424, round 1,
        // finding 6).
        var shown: (cycle: TrackerCycle?, gates: [String]?) = (cycle, nil)
        if typeAsked == nil {
            let counted = Set(read.items.compactMap(\.type))
            let every = Self.analyticsStages(current, common: cycle) { $0.offered || counted.contains($0.key) }
            shown = (every.cycle, every.gates)
        }
        // The rules and the returns let go, read from the project's own file
        // on every asking: it is small (task 103). Only from a file that
        // applies: one passed over gives the sessions none of its rules,
        // and its marks hide nothing (review of task 103, finding 4). The
        // project's files of types that a type applying is built of take
        // rules too (task 424), each read as it is now.
        var notes: [String: TrackerWorkflowNotes.Marks] = [:]
        if let cycle = shown.cycle {
            let texts = Self.analyticsNoteTexts(current, workflowText: file, type: typeAsked)
            for stage in cycle.stages {
                var marks = TrackerWorkflowNotes.Marks()
                for (text, kind) in texts {
                    let more = TrackerWorkflowNotes.marks(in: text, stage: stage, kind: kind)
                    marks.rules += more.rules.filter { rule in !marks.rules.contains { $0.key == rule.key } }
                    marks.dismissed.formUnion(more.dismissed)
                }
                notes[stage.id] = marks
            }
        }
        let rules = (shown.cycle?.stages ?? []).flatMap { stage in
            (notes[stage.id]?.rules ?? []).compactMap { rule in
                TrackerStageJourney.time(rule.added, zone: zone).map {
                    TrackerAnalyticsRule(stage: stage.id, text: rule.text, added: $0)
                }
            }
        }
        let now = dependencies.clock()
        let period: TrackerAnalyticsPeriod =
            switch asked {
            case let .days(days?): .days(days)
            case .days(nil): .all
            case let .since(date): .since(date)
            }
        let analytics = TrackerAnalytics.count(
            read.items, cycle: cycle, gates: shown.gates, rules: rules, period: period, now: now, zone: zone)
        // The archived files the history lost of the period: closed in it,
        // or of no known close (codex review of task 165, finding 4).
        let reader = ISO8601DateFormatter()
        let unread = read.unread.filter { row in
            guard let from = analytics.before ?? analytics.from,
                let closed = row.closed.flatMap({ reader.date(from: $0) ?? TrackerStageJourney.time($0, zone: zone) })
            else { return true }
            return closed >= from
        }.count
        let titles = Dictionary(read.items.map { ($0.number, $0.title) }, uniquingKeysWith: { first, _ in first })
        var payload = Self.analyticsPayload(
            analytics, cycle: shown.cycle, notes: notes, titles: titles, zone: zone)
        payload["unread"] = .number(Double(unread))
        // The tasks read, live and archived, dropped ones too.
        payload["tasks"] = .number(Double(read.items.filter { !$0.isEpic }.count))
        return HelperRouteResponse(type: "tracker_analytics", payload: payload)
    }

    /// The workflow that applies to [project] and the text of its own file
    /// when that applies, of one reading of the file: the stages and the
    /// rules of an answer are of one file (codex review of task 165,
    /// finding 6; round 2, finding 7).
    func consistentWorkflow(project: String) -> (TrackerWorkflowChoice, String?) {
        let (choice, text) = trackerWorkflowSource().chooseReading(
            project: URL(fileURLWithPath: project), language: resolvedLanguage())
        return (choice, choice.origin == .project ? text : nil)
    }

    /// The texts of the project's own files of types that the types of
    /// [choice] applying are built of, by path (task 424).
    static func typeNoteTexts(_ choice: TrackerWorkflowChoice) -> [(String, TrackerWorkflowNotes.Kind)] {
        typeNoteTexts(choice.types.flatMap(\.chain))
    }

    private static func typeNoteTexts(_ links: [TrackerTypeLink]) -> [(String, TrackerWorkflowNotes.Kind)] {
        let paths = Set(links.filter { $0.origin == .project && $0.typeFile }.map(\.path))
        return paths.sorted().compactMap { path in
            (try? String(contentsOfFile: path, encoding: .utf8)).map { ($0, .type) }
        }
    }

    /// The texts the analytics read the owner's rules of: the project's
    /// `workflow.md` [workflowText] as it applies and its files of types;
    /// of [type] alone, the project's files its chain is built of, its
    /// `workflow.md` only when that file's task cycle is of the chain (task
    /// 424).
    static func analyticsNoteTexts(
        _ choice: TrackerWorkflowChoice, workflowText: String?, type: TrackerTypeKey?
    ) -> [(String, TrackerWorkflowNotes.Kind)] {
        guard let type else {
            return (workflowText.map { [($0, TrackerWorkflowNotes.Kind.workflow)] } ?? []) + typeNoteTexts(choice)
        }
        let chain = choice.type(type)?.chain ?? []
        let ofWorkflow = chain.contains { $0.origin == .project && !$0.typeFile }
        return (ofWorkflow ? workflowText.map { [($0, TrackerWorkflowNotes.Kind.workflow)] } ?? [] : [])
            + typeNoteTexts(chain)
    }

    /// The most characters of a comment's words the answer carries: a rule
    /// is no longer (review of task 103, finding 18).
    static let stageCommentLength = TrackerWorkflowNotes.maximumLength
    /// The most bytes a comment's words, a skip's reason and a rule's text
    /// take in the answer, as a JSON string, its quotes and escapes
    /// included: five hundred characters of joined emoji are twenty
    /// kilobytes, of control characters three (codex review of task 165,
    /// finding 5; round 2, findings 1 and 6).
    static let stageCommentBytes = 2000
    /// The bytes the answer may take, as JSON: the line the window takes is
    /// 1 MiB, and the envelope around the answer is the rest. The numbers
    /// go in first, then the lists take turns in the rest, the newest of
    /// each first (task 165; codex review, round 2, findings 1 and 6;
    /// round 3, finding 10; round 4, finding 9; task 269).
    static let stageAnswerBytes = (1 << 20) - 32 * 1024

    /// Of each of [lists], its first items, taken in turns: the first of
    /// every list, then the second of every list, and so on, while each
    /// item's bytes as JSON and a comma fit in what [budget] has left. A
    /// list whose next item does not fit takes no more. So the newest of
    /// each list goes in before any second one, and what one list does
    /// not take the others do (codex review of task 165, finding 8; round
    /// 2, findings 6 and 8).
    static func fill(_ lists: [[JSONValue]], budget: Int) -> [[JSONValue]] {
        let encoder = JSONEncoder()
        var counts = lists.map { _ in 0 }
        var open = lists.indices.filter { !lists[$0].isEmpty }
        var left = max(0, budget)
        while !open.isEmpty {
            open = open.filter { place in
                let item = lists[place][counts[place]]
                guard let size = (try? encoder.encode(item).count).map({ $0 + 1 }), size <= left else {
                    return false
                }
                left -= size
                counts[place] += 1
                return counts[place] < lists[place].count
            }
        }
        return lists.indices.map { Array(lists[$0].prefix(counts[$0])) }
    }

    /// The bytes [character] takes in a JSON string at most: an escape for
    /// a quote, a backslash, a slash and a control character.
    static func jsonBytes(_ character: Character) -> Int {
        character.unicodeScalars.reduce(0) { sum, scalar in
            switch scalar.value {
            case 0x22, 0x5C, 0x2F, 0x08, 0x09, 0x0A, 0x0C, 0x0D: sum + 2
            case 0..<0x20: sum + 6
            default: sum + String(scalar).utf8.count
            }
        }
    }

    /// [words] cut to at most [stageCommentLength] characters and
    /// [stageCommentBytes] bytes as a JSON string, «…» included when cut
    /// (codex review of task 165, round 2, findings 1 and 9).
    static func cutWords(_ words: String) -> String {
        // The quotes around the string.
        var bytes = 2
        var count = 0
        var whole = true
        for character in words {
            bytes += jsonBytes(character)
            count += 1
            if count > stageCommentLength || bytes > stageCommentBytes {
                whole = false
                break
            }
        }
        if whole { return words }
        let ellipsis = jsonBytes("…")
        var cut = ""
        var kept = 0
        bytes = 2 + ellipsis
        for character in words {
            let size = jsonBytes(character)
            if kept + 1 >= stageCommentLength || bytes + size > stageCommentBytes { break }
            cut.append(character)
            kept += 1
            bytes += size
        }
        return cut + "…"
    }

    /// The key of [row]'s file in `TrackerState.archivedFeeds`: its
    /// snapshot, and of a task its number, which picks the entries kept of
    /// it (codex review of task 165, round 5, finding 6).
    static func archivedFeedKey(_ row: TrackerArchiveRow) -> String {
        row.commit + ":" + row.path.text + (row.kind == .epic ? "" : "#\(row.number)")
    }

    /// The returns to [stage] the live tasks' feeds have in the minute of
    /// [at], a rule's time as a feed writes one, the changes asked at it
    /// too (task 269): what the rule names as seen, so that a return of the
    /// minute after it counts as after (task 163). [zone] reads a time
    /// written without its offset. A task closed since the minute began is
    /// read from the archive's commit in [root]: the analytics count its
    /// returns too (review of task 163, finding 4).
    static func returnsSeen(
        to stage: String, at: String, index: TrackerIndex, root: HistoryRoot, cycle: TrackerCycle, zone: TimeZone,
        by names: TrackerMentions
    ) -> Set<TrackerWorkflowNotes.Key> {
        var seen: Set<TrackerWorkflowNotes.Key> = []
        guard let moment = TrackerStageJourney.time(at, zone: zone) else { return seen }
        func look(_ number: Int, _ journey: TrackerStageJourney) {
            for (back, nth) in journey.returnsAndReworks(to: stage) where back.at == moment {
                seen.insert(TrackerWorkflowNotes.Key(task: number, at: at, nth: nth))
            }
        }
        for item in index.items where item.kind == .task && !item.duplicate {
            guard let feed = liveFeed(of: item, in: index) else { continue }
            look(
                item.number,
                TrackerStageJourney.read(
                    stageFeed(of: item.number, feed: feed, epic: nil, zone: zone, by: names), cycle: cycle, zone: zone))
        }
        for row in index.archive?.rows ?? [] where row.kind == .task && row.status != .dropped {
            // Read as the figures read it, the history's own objects (codex
            // review of task 165, round 5, finding 4).
            guard let closed = row.closed.flatMap(TrackerDesk.parseStamp), closed >= moment,
                case let .file(data) = TrackerHistory.shown(root, revision: row.commit, path: row.path.appending("task.md"))
            else { continue }
            let feed = TrackerFormat.parse(String(decoding: data, as: UTF8.self))
            look(
                row.number,
                TrackerStageJourney.read(
                    stageFeed(of: row.number, feed: feed, epic: nil, zone: zone, by: names),
                    order: archivedOrder(row, cycle: cycle), zone: zone))
        }
        return seen
    }

    /// The order archived [row]'s task went by, which its row keeps: the
    /// workflow may have moved its stages since; [cycle]'s, today's whole
    /// order, for a row from before the order was kept.
    static func archivedOrder(_ row: TrackerArchiveRow, cycle: TrackerCycle?) -> [String]? {
        row.cycle?.map(\.id) ?? cycle?.order
    }

    /// The stages the analytics of every type name (review of task 424,
    /// round 1, finding 6): those of [common], the cycle of a task with no
    /// type, then each stage of the types [shown] picks among those that
    /// apply that it has not, in the order of the types and of each one's
    /// cycle; and the gates the figures watch, those each of these cycles
    /// watches (`TrackerAnalytics.watchedGates`), in the order of the
    /// stages.
    static func analyticsStages(
        _ workflow: TrackerWorkflowChoice, common: TrackerCycle?, shown: (TrackerTypeChoice) -> Bool
    ) -> (cycle: TrackerCycle?, gates: [String]) {
        let cycles = [common].compactMap { $0 } + workflow.types.filter(shown).compactMap(\.cycle)
        guard let first = cycles.first else { return (nil, []) }
        var stages = first.stages
        var known = Set(stages.map(\.id))
        for cycle in cycles.dropFirst() {
            for stage in cycle.stages where !known.contains(stage.id) {
                stages.append(stage)
                known.insert(stage.id)
            }
        }
        let watched = Set(cycles.flatMap(TrackerAnalytics.watchedGates))
        let merged = TrackerCycle(stages: stages, events: first.events)
        return (merged, stages.map(\.id).filter(watched.contains))
    }

    /// The order and the gates a task of [type] goes by in [workflow] (task
    /// 424): its type's whole order, and the gates of it, a stage its type
    /// leaves out by [common]'s, the cycle of a task with no type; a type
    /// with no cycle by [common] alone, whose gates the figures read.
    static func analyticsWay(
        type: TrackerTaskType?, in workflow: TrackerWorkflowChoice, common: TrackerCycle?
    ) -> (order: [String]?, gates: Set<String>?) {
        guard let cycle = TrackerDesk.cycle(of: .task, type: type, in: workflow) else { return (common?.order, nil) }
        let gates = cycle.order.filter { (cycle.stage($0) ?? common?.stage($0))?.gate == true }
        return (cycle.order, Set(gates))
    }

    /// The file of live [item] in [index], parsed; nil when it cannot be read.
    static func liveFeed(of item: TrackerItem, in index: TrackerIndex) -> TrackerDocument? {
        let file = SaqlumeFolder.path(of: item.folder, in: index.project) + "/"
            + item.file
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        return TrackerFormat.parse(text)
    }

    /// The entries task [number]'s way is read from: its [feed] without the
    /// owner's words said to another task, and the owner's words of its
    /// [epic]'s feed said to it, in time order, as the desk hears both
    /// (`TrackerDesk.ownersWords`; codex review of task 102, finding 6).
    /// Words name a task by its number, or were said to the task their
    /// feed's `addressed` names; in the task's own feed words from before
    /// `addressed` were said to the task. [zone] reads a time written
    /// without its offset (task 163). Of one moment — the minute of a time
    /// written without seconds, before task 164 — the epic's words stand
    /// where `TrackerDesk.epicWordsPlace` puts them, as the desk hears them
    /// (task 164).
    static func stageFeed(
        of number: Int, feed: TrackerDocument, epic: TrackerDocument?, zone: TimeZone, by names: TrackerMentions
    ) -> [TrackerEntry] {
        stageFeed(
            of: number, entries: ownEntries(of: number, feed: feed, by: names),
            words: epic.map { epicWords($0, by: names)[number] ?? [] } ?? [], zone: zone)
    }

    /// The entries of task [number]'s own [feed] said to it: all but the
    /// owner's words said to another task.
    static func ownEntries(
        of number: Int, feed: TrackerDocument, by names: TrackerMentions
    ) -> [TrackerEntry] {
        let addressed = feed.addressed
        let commented = Set(feed.commented)
        return feed.entries.enumerated().filter { place, entry in
            guard entry.author == "owner" else { return true }
            // A comment in the task's own feed is its own whole (task 156).
            if commented.contains(place) { return true }
            // Line by line (task 170): a line naming no task is said to
            // the entry's addressee, though another names one.
            return TrackerDesk.saidTo(entry.text, addressee: addressed[place] ?? number, by: names).contains(number)
        }.map(\.element)
    }

    /// The owner's words of [epic]'s feed, by the task each was said to:
    /// the tasks it names, or the one its feed's `addressed` names; in the
    /// epic's order.
    static func epicWords(_ epic: TrackerDocument, by names: TrackerMentions) -> [Int: [TrackerEntry]] {
        let lead = epic.addressed
        var words: [Int: [TrackerEntry]] = [:]
        for (place, entry) in epic.entries.enumerated() where entry.author == "owner" {
            // `addressed` 0 names no task: such words are kept for none
            // (codex review of task 165, round 5, finding 7). Line by line
            // (task 170): the tasks the lines name, and the addressee of
            // those naming none.
            let to = TrackerDesk.saidTo(entry.text, addressee: lead[place], by: names)
            for task in to.sorted() where task > 0 { words[task, default: []].append(entry) }
        }
        return words
    }

    /// Task [number]'s own [entries] and the epic's [words] said to it, in
    /// time order, as the desk hears both.
    static func stageFeed(
        of number: Int, entries: [TrackerEntry], words: [TrackerEntry], zone: TimeZone
    ) -> [TrackerEntry] {
        func moment(_ entry: TrackerEntry) -> Date { TrackerFormat.moment(entry.at, zone: zone) ?? .distantPast }
        var merged: [TrackerEntry] = []
        var next = 0
        for word in words {
            // By the moment each names: the two feeds' times may be written
            // in different zones (task 163).
            let said = moment(word)
            while next < entries.count, moment(entries[next]) < said {
                merged.append(entries[next])
                next += 1
            }
            var end = next
            while end < entries.count, moment(entries[end]) == said { end += 1 }
            let place = TrackerDesk.epicWordsPlace(
                in: entries[next..<end], waiting: TrackerDesk.waitsForTheOwner(after: merged))
            merged += entries[next..<(next + place)]
            next += place
            merged.append(word)
        }
        return merged + entries[next...]
    }

    /// The notes of [feed] that make offers and decide them: all an epic's
    /// feed counts for.
    static func offerNotes(_ feed: TrackerDocument) -> [TrackerEntry] {
        feed.entries.filter { TrackerFormat.offer(in: $0) != nil || TrackerFormat.offerDecision(in: $0) != nil }
    }

    /// The most findings, words and offers decided the answer lists of a
    /// period, the newest: what does not fit [analyticsAnswerBytes] is cut
    /// before.
    static let analyticsListed = 500

    /// The answer (task 269): the period and the one before it, each
    /// period's figures with the tasks behind each number, the rows over
    /// steps, the changes, the reviewers, the owner's words before a return
    /// that [notes] neither makes a rule nor lets go, the rules of each
    /// stage with the returns after each, and the titles of the items
    /// named. Numbers and the items behind them go in whole; the findings,
    /// the words, the offers decided and the titles share the rest of
    /// [stageAnswerBytes], the newest of each first. Moments are ISO 8601;
    /// a return's `at` is as its feed writes it, which a rule's marks name
    /// it by.
    static func analyticsPayload(
        _ analytics: TrackerAnalytics, cycle: TrackerCycle?, notes: [String: TrackerWorkflowNotes.Marks],
        titles: [Int: String], zone: TimeZone
    ) -> [String: JSONValue] {
        let iso = ISO8601DateFormatter()
        func moment(_ date: Date?) -> JSONValue { date.map { .string(iso.string(from: $0)) } ?? .null }
        func number(_ value: Int) -> JSONValue { .number(Double(value)) }
        // The most items behind a number, the newest: none but a huge
        // archive meets it, and then the numbers still go in whole.
        var cap: Int?
        func items(_ list: [Int]) -> JSONValue {
            let sorted = list.sorted(by: >)
            return .array((cap.map { Array(sorted.prefix($0)) } ?? sorted).map(number))
        }
        func count(_ count: TrackerAnalyticsCount?) -> JSONValue {
            .object(["count": number(count?.count ?? 0), "items": items(count?.items ?? [])])
        }
        func reviewers(_ reviewers: [TrackerAnalyticsReviewer]) -> JSONValue {
            .array(
                reviewers.map { reviewer in
                    .object([
                        "model": .string(cutWords(reviewer.model)), "rounds": number(reviewer.rounds),
                        "first_rounds": number(reviewer.firstRounds), "first_defects": number(reviewer.firstDefects),
                        "findings": number(reviewer.findings), "defects": number(reviewer.defects),
                        "followed": number(reviewer.followed), "found_more": number(reviewer.foundMore),
                        "items": items(reviewer.items), "first_items": items(reviewer.firstItems),
                        "finding_items": items(reviewer.findingItems),
                        "followed_items": items(reviewer.followedItems),
                    ])
                })
        }
        func share(_ share: TrackerAnalyticsShare) -> JSONValue {
            .object(["hits": number(share.hits), "cases": number(share.cases), "items": items(share.items)])
        }
        func counts<Key>(_ map: [Key: TrackerAnalyticsCount], _ name: (Key) -> String) -> JSONValue {
            .object(Dictionary(uniqueKeysWithValues: map.map { (name($0.key), count($0.value)) }))
        }
        func figures(_ figures: TrackerAnalyticsFigures) -> JSONValue {
            let rules = figures.byRule.filter { $0.key.count <= TrackerReviewPost.longestRule }
            return .object([
                "reviewed": count(figures.reviewed),
                "by_rounds": counts(figures.byRounds) { String($0) },
                "limited": count(figures.limited),
                "defects_by_round": counts(figures.defectsByRound) { String($0) },
                "first_rounds": count(figures.firstRounds),
                "results": count(figures.results),
                "verdicts": counts(figures.byVerdict) { $0.rawValue },
                "rules": .object(
                    Dictionary(
                        uniqueKeysWithValues: rules.map { rule, verdicts in
                            (rule, .object(Dictionary(uniqueKeysWithValues: verdicts.map { ($0.key.rawValue, number($0.value)) })))
                        })),
                "rule_items": .object(
                    Dictionary(
                        uniqueKeysWithValues: rules.keys.map { rule in
                            (rule, counts(figures.ruleItems[rule] ?? [:]) { $0.rawValue })
                        })),
                "silent": count(figures.silent),
                "with_bar": number(figures.withBar),
                "findings_count": number(figures.findings.count),
                "unused": .array(figures.unused.map(JSONValue.string)),
                "gates": .array(
                    figures.gates.map { gate in
                        .object([
                            "stage": .string(gate.stage), "handed": count(gate.handed),
                            "first_time": share(gate.firstTime), "reworks": count(gate.reworks),
                            "returns": count(gate.returns),
                        ])
                    }),
                "offers": counts(figures.offers) { $0.rawValue },
                "advised": share(figures.advised),
                "closed": counts(figures.closed) { $0.rawValue },
                "closed_all": count(figures.closedAll),
                "untyped": count(figures.untyped),
                "hours": figures.hours.map(JSONValue.number) ?? .null,
                "wait_share": figures.waitShare.map(JSONValue.number) ?? .null,
                "timed": count(figures.timed),
            ])
        }
        // The returns with words the marks leave: as the feed writes the
        // time, the mark names it so; before task 163 a mark named a return
        // by the minute it was read as (review of task 163, finding 5).
        let words = analytics.figures.words.filter { said in
            let marks = notes[said.stage] ?? TrackerWorkflowNotes.Marks()
            if marks.knows(TrackerWorkflowNotes.Key(task: said.task, at: said.stamp, nth: said.nth)) { return false }
            if !TrackerFormat.hasOffset(said.stamp) {
                let read = String(TrackerFormat.entryTime(said.at, zone: zone).prefix(16))
                if read != said.stamp, marks.knows(TrackerWorkflowNotes.Key(task: said.task, at: read)) { return false }
            }
            return true
        }
        let shownWords = words.prefix(analyticsListed).map { said -> JSONValue in
            .object([
                "stage": .string(said.stage), "task": number(said.task), "at": .string(said.stamp),
                "nth": number(said.nth), "from": said.from.map(JSONValue.string) ?? .null,
                "rework": .bool(said.rework), "words": .string(cutWords(said.words)),
            ])
        }
        let findings = analytics.figures.findings.sorted { ($0.at, $0.task) > ($1.at, $1.task) }
        let shownFindings = findings.prefix(analyticsListed).map { found -> JSONValue in
            .object([
                "task": number(found.task), "round": number(found.round), "at": moment(found.at),
                "title": .string(cutWords(found.finding.title)), "verdict": .string(found.finding.verdict.rawValue),
                "rule": found.finding.rule.map(JSONValue.string) ?? .null,
                "fate": .string(found.finding.fate.rawValue),
            ])
        }
        let shownOffers = analytics.figures.decided.prefix(analyticsListed).map { offer -> JSONValue in
            .object([
                "item": number(offer.item), "offer": number(offer.offer), "title": .string(cutWords(offer.title)),
                "decision": .string(offer.decision.rawValue),
                "advice": offer.advice.map { .string($0.rawValue) } ?? .null,
            ])
        }
        let named = Set(titles.keys)
        let shownTitles = named.sorted(by: >).map { item -> JSONValue in
            .object(["item": number(item), "title": .string(cutWords(titles[item] ?? ""))])
        }
        // The rules of each stage, all of them, with the returns to the
        // stage after each was written (task 103).
        let rules = (cycle?.stages ?? []).flatMap { stage -> [JSONValue] in
            let backs = analytics.returns[stage.id] ?? []
            return (notes[stage.id]?.rules ?? []).prefix(TrackerWorkflowNotes.maximum).map { rule -> JSONValue in
                let added = TrackerStageJourney.time(rule.added, zone: zone)
                let after =
                    added.map { added in
                        backs.filter { back in
                            rule.isAfter(
                                TrackerWorkflowNotes.Key(task: back.task, at: back.stamp, nth: back.nth),
                                at: back.at, added: added)
                        }.count
                    } ?? 0
                return .object([
                    "stage": .string(stage.id), "text": .string(cutWords(rule.text)),
                    "task": number(rule.key.task), "at": .string(rule.key.at), "nth": number(rule.key.nth),
                    "added": .string(rule.added), "returns_after": number(after),
                ])
            }
        }
        let stages = (cycle?.stages ?? []).map { stage -> JSONValue in
            .object(["stage": .string(stage.id), "name": .string(cutWords(stage.name)), "gate": .bool(stage.gate)])
        }
        func numbers() -> [String: JSONValue] { [
            "from": moment(analytics.from), "to": moment(analytics.to), "before": moment(analytics.before),
            "step": .string(analytics.step.rawValue),
            "figures": figures(analytics.figures),
            "previous": analytics.previous.map(figures) ?? .null,
            "open_offers": count(analytics.openOffers),
            "rows": .array(
                analytics.rows.map { row in
                    .object([
                        "key": .string(row.key),
                        "points": .array(
                            row.points.map { point in
                                .object([
                                    "start": moment(point.start), "value": point.value.map(JSONValue.number) ?? .null,
                                    "hits": number(point.hits), "cases": number(point.cases), "items": items(point.items),
                                ])
                            }),
                    ])
                }),
            "changes": .array(
                analytics.changes.map { change in
                    .object([
                        "kind": .string(change.kind.rawValue), "at": moment(change.at),
                        "task": change.task.map(number) ?? .null, "what": .string(cutWords(change.what)),
                        "was": change.was.map { .string(cutWords($0)) } ?? .null,
                        "stage": change.stage.map(JSONValue.string) ?? .null,
                    ])
                }),
            "reviewers": reviewers(analytics.reviewers),
            "previous_reviewers": analytics.previousReviewers.map(reviewers) ?? .null,
            "gates": .array(analytics.gates.map(JSONValue.string)),
            "stages": .array(stages),
            "bar_known": .bool(analytics.barKnown),
            "bar_since": moment(analytics.barSince),
            "rules": .array(rules),
        ] }
        // What the answer takes without the lists: they share the rest.
        var payload = numbers()
        var size = (try? JSONEncoder().encode(JSONValue.object(payload)).count) ?? stageAnswerBytes
        for less in [100, 10, 0] where size > stageAnswerBytes / 2 {
            cap = less
            payload = numbers()
            size = (try? JSONEncoder().encode(JSONValue.object(payload)).count) ?? stageAnswerBytes
        }
        let rest = stageAnswerBytes - size
        let kept = fill([shownFindings, shownWords, shownOffers, shownTitles], budget: rest)
        payload["findings"] = .array(kept[0])
        payload["findings_more"] = number(findings.count - kept[0].count)
        payload["words"] = .array(kept[1])
        payload["words_more"] = number(words.count - kept[1].count)
        payload["offers_decided"] = .array(kept[2])
        payload["titles"] = .array(kept[3])
        return payload
    }
}
