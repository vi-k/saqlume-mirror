import Foundation

// The window's route to the stage figures (`tracker_stage_stats`, task 102):
// how each stage of the task cycle goes over the newest tasks. See
// `docs/records/2026-12-05-stage-stats-design.md`.

/// An archived file as the stage figures keep it, once a run: of a task,
/// the entries of its feed said to it and the type its header says; of an
/// epic, the owner's words it said, by the task they were said to. Nothing
/// else of either is kept (codex review of task 165, round 4, finding 7),
/// and an epic's words are sorted out once a snapshot, not once a task an
/// asking (round 4, finding 1).
enum TrackerArchivedFile: Sendable {
    case task(entries: [TrackerEntry], type: TrackerTaskType?)
    case epic(words: [Int: [TrackerEntry]])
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

extension LiveHelperDaemon {
    /// The stage figures of `project`, for the owner's window alone. Read on
    /// the asking, outside the desk's queue: the live tasks from their files,
    /// as `tracker_task` reads them, the archived ones from the history of
    /// the tracker, each once a run (`TrackerState.archivedFeeds`), with
    /// the owner's words their epics' feeds said to them.
    func trackerStageStats(
        project: String, last: Int?, type: TrackerTaskType?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let desk = try await trackerDesk(for: project)
        let index = await desk.listing().index
        guard index.exists else { throw TrackerRefusal.noTracker }
        guard trackerWorkflow(project: index.project).workflow.cycles[.task] != nil else {
            return HelperRouteResponse(
                type: "tracker_stage_stats", payload: Self.stageStatsPayload(nil, cycle: nil, notes: [:], zone: desk.zone))
        }
        let root = desk.root
        // The zone a time written without its offset is read in (task 163).
        let zone = desk.zone
        let archive = index.archive?.rows ?? []
        let rows = archive.filter { $0.kind == .task && $0.status != .dropped }
        let archivedEpics = Dictionary(
            archive.filter { $0.kind == .epic }.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        let liveEpics = Dictionary(
            index.items.filter(\.isEpic).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        // The files of one commit at once (codex review of task 165, round
        // 5, finding 2); a test's reading of one file at a time stops at a
        // commit the history lacks, as `shownAll` does.
        let showAll: @Sendable (String, String, [String]) -> [String: TrackerHistory.Shown] =
            if let one = trackerState.archivedShow {
                { root, commit, paths in
                    var found: [String: TrackerHistory.Shown] = [:]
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
        // The project's reading of a key: another project's may miss what
        // this one has (codex review of task 165, finding 3).
        func place(_ key: String) -> String { root + "\n" + key }
        func file(_ row: TrackerArchiveRow) -> String { row.path + (row.kind == .epic ? "/epic.md" : "/task.md") }
        // The archived files to read: the tasks', and the archived epics'
        // whose words their tasks, archived or live, hold.
        var epicsAsked = Set<Int>()
        let epicRows = (rows.compactMap(\.epic) + index.items.filter { !$0.isEpic }.compactMap(\.epic))
            .compactMap { number -> TrackerArchiveRow? in
                guard liveEpics[number] == nil, epicsAsked.insert(number).inserted else { return nil }
                return archivedEpics[number]
            }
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
                                        ? .epic(words: Self.epicWords(doc))
                                        : .task(
                                            entries: Self.ownEntries(of: row.number, feed: doc), type: doc.taskType))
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
                    let words = known[number] ?? Self.liveFeed(of: epic, in: index).map(Self.epicWords)
                    known[number] = .some(words)
                    return (words != nil, words ?? [:])
                }
                guard let row = archivedEpics[number] else { return (false, [:]) }
                guard case let .epic(words)? = feeds[place(Self.archivedFeedKey(row))] else { return (false, [:]) }
                return (true, words)
            }
        }
        // The workflow and its rules as one reading of the project's file
        // gives them, after the archive (codex review of task 165, finding
        // 6; round 2, finding 7).
        let (current, file) = consistentWorkflow(project: index.project)
        guard let cycle = current.workflow.cycles[.task] else {
            return HelperRouteResponse(
                type: "tracker_stage_stats", payload: Self.stageStatsPayload(nil, cycle: nil, notes: [:], zone: zone))
        }
        let read = await Task.detached { () -> (samples: [TrackerStageSample], unread: [TrackerArchiveRow]) in
            let epic = epicWords()
            let live = index.items.filter { !$0.isEpic && !$0.isRelease && !$0.duplicate }.compactMap {
                item -> TrackerStageSample? in
                guard let feed = Self.liveFeed(of: item, in: index) else { return nil }
                let entries = Self.stageFeed(
                    of: item.number, entries: Self.ownEntries(of: item.number, feed: feed),
                    words: epic(item.epic).words[item.number] ?? [], zone: zone)
                // By the whole cycle's order: a step from a stage its type
                // has since left out is still a step back (review of task
                // 104); the figures pick the stages of its type.
                return TrackerStageSample(
                    number: item.number, type: item.type,
                    journey: TrackerStageJourney.read(entries, cycle: cycle, zone: zone))
            }
            var archived: [TrackerStageSample] = []
            var unread: [TrackerArchiveRow] = []
            for row in rows {
                guard case let .task(entries, type)? = feeds[place(Self.archivedFeedKey(row))] else {
                    unread.append(row)
                    continue
                }
                // A row from before task 104 says no type: its snapshot's
                // header does (task 165), for the unread too (codex review
                // of task 165, round 4, finding 6).
                var row = row
                if row.type == nil { row.type = type }
                let words = epic(row.epic)
                guard words.read else {
                    unread.append(row)
                    continue
                }
                let way = Self.stageFeed(of: row.number, entries: entries, words: words.words[row.number] ?? [], zone: zone)
                archived.append(Self.archivedSample(row, entries: way, cycle: cycle, zone: zone))
            }
            return (live + archived, unread)
        }.value
        let samples = read.samples
        let stats = TrackerStageStats.count(samples, cycle: cycle, last: last, type: type)
        // The archived tasks of the choice the history lost: of the type
        // chosen, or of none their row says; of the newest chosen, closed
        // no earlier than the oldest taken (codex review of task 165,
        // finding 4).
        let unread: Int
        if let last, last <= 0 {
            unread = 0
        } else {
            let oldest = last.flatMap { stats.taken >= $0 ? stats.oldest : nil }
            // The desk writes `closed` as ISO 8601 (`TrackerDesk.stamp`);
            // a feed's time is read too (codex review of task 165, round 2,
            // finding 3).
            let reader = ISO8601DateFormatter()
            unread = read.unread.filter { row in
                if let type, let its = row.type, its != type { return false }
                guard let oldest,
                    let closed = row.closed.flatMap({ reader.date(from: $0) ?? TrackerStageJourney.time($0, zone: zone) })
                else { return true }
                return closed >= oldest
            }.count
        }
        // The rules and the returns let go, read from the project's own file
        // on every asking: it is small (task 103). Only from a file that
        // applies: one passed over gives the sessions none of its rules,
        // and its marks hide nothing (review of task 103, finding 4).
        var notes: [String: TrackerWorkflowNotes.Marks] = [:]
        if let file {
            for stage in cycle.stages { notes[stage.id] = TrackerWorkflowNotes.marks(in: file, stage: stage) }
        }
        var payload = Self.stageStatsPayload(stats, cycle: cycle, notes: notes, zone: zone)
        payload["unread"] = .number(Double(unread))
        return HelperRouteResponse(type: "tracker_stage_stats", payload: payload)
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

    /// The most comments a stage's answer carries, the newest.
    static let stageCommentsShown = 50
    /// The most characters of a comment's words the answer carries: a rule
    /// is no longer, and fifty long ones a stage stay well under a line the
    /// window takes (review of task 103, finding 18).
    static let stageCommentLength = TrackerWorkflowNotes.maximumLength
    /// The most bytes a comment's words, a skip's reason and a rule's text
    /// take in the answer, as a JSON string, its quotes and escapes
    /// included: five hundred characters of joined emoji are twenty
    /// kilobytes, of control characters three (codex review of task 165,
    /// finding 5; round 2, findings 1 and 6).
    static let stageCommentBytes = 2000
    /// The most stages a stage's returns are counted from by name: an
    /// archive of old cycles names many (codex review of task 165,
    /// finding 1). Only names a stage may have: a hand-edited feed may
    /// name anything.
    static let stageReturnSourcesShown = 20
    /// The bytes the answer may take, as JSON: the line the window takes is
    /// 1 MiB, and the envelope around the answer is the rest. A stage of
    /// the answer without its words and reasons takes at most some 30 KB
    /// (ten rules of [stageCommentBytes], twenty sources: 27.6 KB with a
    /// name of 60 characters as round 3 of the review measured; the name,
    /// cut as a word is, adds at most [stageCommentBytes] more), twenty of
    /// them some 60 percent of this; the returns' words and the skips'
    /// reasons take turns in the rest, the newest of each stage first
    /// (task 165; codex review, round 2, findings 1 and 6; round 3,
    /// finding 10; round 4, finding 9).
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
        row.commit + ":" + row.path + (row.kind == .epic ? "" : "#\(row.number)")
    }

    /// The returns to [stage] the live tasks' feeds have in the minute of
    /// [at], a rule's time as a feed writes one: what the rule names as
    /// seen, so that a return of the minute after it counts as after (task
    /// 163). [zone] reads a time written without its offset. A task closed
    /// since the minute began is read from the archive's commit in [root]:
    /// the figures count its returns too (review of task 163, finding 4).
    static func returnsSeen(
        to stage: String, at: String, index: TrackerIndex, root: String, cycle: TrackerCycle, zone: TimeZone
    ) -> Set<TrackerWorkflowNotes.Key> {
        var seen: Set<TrackerWorkflowNotes.Key> = []
        guard let moment = TrackerStageJourney.time(at, zone: zone) else { return seen }
        func look(_ number: Int, _ journey: TrackerStageJourney) {
            for (back, nth) in journey.returns(to: stage) where back.at == moment {
                seen.insert(TrackerWorkflowNotes.Key(task: number, at: at, nth: nth))
            }
        }
        for item in index.items where !item.isEpic && !item.isRelease && !item.duplicate {
            guard let feed = liveFeed(of: item, in: index) else { continue }
            look(
                item.number,
                TrackerStageJourney.read(
                    stageFeed(of: item.number, feed: feed, epic: nil, zone: zone), cycle: cycle, zone: zone))
        }
        for row in index.archive?.rows ?? [] where row.kind == .task && row.status != .dropped {
            // Read as the figures read it, the history's own objects (codex
            // review of task 165, round 5, finding 4).
            guard let closed = row.closed.flatMap(TrackerDesk.parseStamp), closed >= moment,
                case let .file(data) = TrackerHistory.shown(root, revision: row.commit, path: row.path + "/task.md")
            else { continue }
            let feed = TrackerFormat.parse(String(decoding: data, as: UTF8.self))
            look(
                row.number,
                archivedSample(
                    row, entries: stageFeed(of: row.number, feed: feed, epic: nil, zone: zone), cycle: cycle,
                    zone: zone
                ).journey)
        }
        return seen
    }

    /// Archived [row]'s task, its way read from [entries] by the order it
    /// went by, which its row keeps: the workflow may have moved its stages
    /// since; [cycle], today's whole order, for a row from before the order
    /// was kept.
    static func archivedSample(
        _ row: TrackerArchiveRow, entries: [TrackerEntry], cycle: TrackerCycle, zone: TimeZone
    ) -> TrackerStageSample {
        let order = row.cycle?.map(\.id) ?? cycle.order
        return TrackerStageSample(
            number: row.number, type: row.type, journey: TrackerStageJourney.read(entries, order: order, zone: zone))
    }

    /// The file of live [item] in [index], parsed; nil when it cannot be read.
    static func liveFeed(of item: TrackerItem, in index: TrackerIndex) -> TrackerDocument? {
        let file = index.project + "/" + TrackerScan.folderName + "/" + item.folder + "/"
            + (item.isEpic ? "epic.md" : "task.md")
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
        of number: Int, feed: TrackerDocument, epic: TrackerDocument?, zone: TimeZone
    ) -> [TrackerEntry] {
        stageFeed(
            of: number, entries: ownEntries(of: number, feed: feed),
            words: epic.map { epicWords($0)[number] ?? [] } ?? [], zone: zone)
    }

    /// The entries of task [number]'s own [feed] said to it: all but the
    /// owner's words said to another task.
    static func ownEntries(of number: Int, feed: TrackerDocument) -> [TrackerEntry] {
        let addressed = feed.addressed
        let commented = Set(feed.commented)
        return feed.entries.enumerated().filter { place, entry in
            guard entry.author == "owner" else { return true }
            // A comment in the task's own feed is its own whole (task 156).
            if commented.contains(place) { return true }
            // Line by line (task 170): a line naming no task is said to
            // the entry's addressee, though another names one.
            return TrackerDesk.saidTo(entry.text, addressee: addressed[place] ?? number).contains(number)
        }.map(\.element)
    }

    /// The owner's words of [epic]'s feed, by the task each was said to:
    /// the tasks it names, or the one its feed's `addressed` names; in the
    /// epic's order.
    static func epicWords(_ epic: TrackerDocument) -> [Int: [TrackerEntry]] {
        let lead = epic.addressed
        var words: [Int: [TrackerEntry]] = [:]
        for (place, entry) in epic.entries.enumerated() where entry.author == "owner" {
            // `addressed` 0 names no task: such words are kept for none
            // (codex review of task 165, round 5, finding 7). Line by line
            // (task 170): the tasks the lines name, and the addressee of
            // those naming none.
            let to = TrackerDesk.saidTo(entry.text, addressee: lead[place])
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

    /// The answer: the stages of the cycle in order, each with its name, its
    /// gate and its figures, and how many tasks were taken of how many. No
    /// cycle of tasks is no stages and nothing taken. Of task 103: a stage's
    /// `comments`, returns to it with the owner's words that [notes] neither
    /// makes a rule nor lets go, the newest [stageCommentsShown]; and its
    /// `rules`, each with the returns to the stage after it was written.
    /// Times are as a feed writes them, in [zone].
    static func stageStatsPayload(
        _ stats: TrackerStageStats?, cycle: TrackerCycle?, notes: [String: TrackerWorkflowNotes.Marks],
        zone: TimeZone
    ) -> [String: JSONValue] {
        func spread(_ spread: TrackerTimeSpread?) -> JSONValue {
            guard let spread else { return .null }
            return .object([
                "median": .number(spread.median.rounded()), "longest": .number(spread.longest.rounded()),
                "longest_task": .number(Double(spread.longestTask)),
            ])
        }
        let figuresOfStages = stats?.stages ?? []
        // The returns with words the marks leave, by stage: a cheap filter
        // over all, the JSON of the newest fifty alone (codex review of
        // task 165, finding 7).
        let openComments = figuresOfStages.map { figures -> [TrackerStageComment] in
            let marks = notes[figures.stage] ?? TrackerWorkflowNotes.Marks()
            return figures.comments.filter { comment in
                // As the feed writes it: the mark names the return so.
                let at = comment.stamp
                if marks.knows(TrackerWorkflowNotes.Key(task: comment.task, at: at, nth: comment.nth)) { return false }
                // Before task 163 a mark named a return by the minute it was
                // read as, the hour an autumn clock change repeats taken as
                // the minute before it; such a mark still names it (review of
                // task 163, finding 5).
                if !TrackerFormat.hasOffset(at) {
                    let read = String(TrackerFormat.entryTime(comment.at, zone: zone).prefix(16))
                    if read != at, marks.knows(TrackerWorkflowNotes.Key(task: comment.task, at: read)) { return false }
                }
                return true
            }
        }
        let shownComments = openComments.map { comments in
            comments.prefix(stageCommentsShown).map { comment -> JSONValue in
                .object([
                    "task": .number(Double(comment.task)), "at": .string(comment.stamp),
                    "nth": .number(Double(comment.nth)), "from": comment.from.map(JSONValue.string) ?? .null,
                    "words": .string(cutWords(comment.words)),
                ])
            }
        }
        let shownSkips = figuresOfStages.map { figures in
            figures.skips.prefix(stageCommentsShown).map {
                JSONValue.object(["task": .number(Double($0.task)), "reason": .string(cutWords($0.reason))])
            }
        }
        func stage(_ place: Int, comments: [JSONValue], skips: [JSONValue]) -> JSONValue {
            let figures = figuresOfStages[place]
            let stage = cycle?.stages.first { $0.id == figures.stage }
            let marks = notes[figures.stage] ?? TrackerWorkflowNotes.Marks()
            let rules = marks.rules.prefix(TrackerWorkflowNotes.maximum).map { rule -> JSONValue in
                let added = TrackerStageJourney.time(rule.added, zone: zone)
                let after =
                    added.map { added in
                        figures.returnTimes.filter { back in
                            rule.isAfter(
                                TrackerWorkflowNotes.Key(task: back.task, at: back.stamp, nth: back.nth),
                                at: back.at, added: added)
                        }.count
                    } ?? 0
                return .object([
                    "text": .string(cutWords(rule.text)), "task": .number(Double(rule.key.task)),
                    "at": .string(rule.key.at), "nth": .number(Double(rule.key.nth)),
                    "added": .string(rule.added), "returns_after": .number(Double(after)),
                ])
            }
            // The stages most returns came from, as many as a row shows:
            // the count of all stays in `returns` (codex review of task
            // 165, finding 1).
            let sources = figures.returnsFrom.filter { TrackerWorkflow.isValidID($0.key) }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(stageReturnSourcesShown)
            return .object([
                "stage": .string(figures.stage),
                "name": .string(cutWords(stage?.name ?? figures.stage)),
                "gate": .bool(stage?.gate ?? false),
                "passed": .number(Double(figures.passed)),
                "skipped": .number(Double(figures.skipped)),
                "skips": .array(skips),
                "skips_more": .number(Double(figures.skips.count - skips.count)),
                "decided": .number(Double(figures.decided)),
                "first_time": .number(Double(figures.firstTime)),
                "returns": .number(Double(figures.returns)),
                "returns_from": .object(Dictionary(uniqueKeysWithValues: sources.map { ($0.key, .number(Double($0.value))) })),
                "returned_tasks": .number(Double(figures.returnedTasks)),
                "work": spread(figures.work),
                "waited": spread(figures.waited),
                "hint": figures.hint.map { .string($0.rawValue) } ?? .null,
                "comments": .array(comments),
                "comments_more": .number(Double(openComments[place].count - comments.count)),
                "rules": .array(rules),
            ])
        }
        // What the answer takes without the words and the reasons: they
        // share the rest (task 165, codex review finding 1).
        let bare = figuresOfStages.indices.map { stage($0, comments: [], skips: []) }
        let rest = stageAnswerBytes - ((try? JSONEncoder().encode(JSONValue.array(bare)).count) ?? stageAnswerBytes)
        let kept = fill(shownComments + shownSkips, budget: rest)
        let stages = figuresOfStages.indices.map {
            stage($0, comments: kept[$0], skips: kept[figuresOfStages.count + $0])
        }
        return [
            "stages": .array(stages),
            "taken": .number(Double(stats?.taken ?? 0)),
            "total": .number(Double(stats?.total ?? 0)),
        ]
    }
}
