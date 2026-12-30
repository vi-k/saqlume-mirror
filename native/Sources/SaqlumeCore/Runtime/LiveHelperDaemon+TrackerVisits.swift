import Foundation

/// What the window's card of a stage shows (task 322): the stays of an item
/// on its stages (`stage_visits`) and, for an epic, a row on each of its
/// tasks (`epic_tasks`). Read from the feeds by `TrackerStageJourney`, the
/// one reader of a task's way; the window draws them as they come.
extension LiveHelperDaemon {
    /// The fields of [view]'s answer for the card of a stage: its stays, and
    /// an epic's tasks. [index] is the tracker's, for the epic's feed and
    /// tasks; [root] the tracker's folder, for the archived ones.
    static func visitFields(
        of view: TrackerTaskView, index: TrackerIndex, root: HistoryRoot?, workflow: TrackerWorkflowChoice,
        went: [TrackerArchiveStage]? = nil, zone: TimeZone, by names: TrackerMentions
    ) -> [String: JSONValue] {
        let order = went?.map(\.id) ?? TrackerDesk.cycle(of: view.item, in: workflow)?.order
        let journey = journey(of: view, index: index, order: order, zone: zone, by: names)
        var fields: [String: JSONValue] = ["stage_visits": .array(journey.visits.map(visitObject))]
        if view.item.isEpic {
            fields["epic_tasks"] = .array(
                epicTasks(of: view.item.number, index: index, root: root, workflow: workflow, zone: zone))
        }
        return fields
    }

    /// [view]'s way through its stages, read from its feed as the analytics
    /// read it: a task's own entries with its epic's words said to it; an
    /// epic's by `TrackerStageJourney.readEpic`.
    static func journey(
        of view: TrackerTaskView, index: TrackerIndex, order: [String]?, zone: TimeZone, by names: TrackerMentions
    ) -> TrackerStageJourney {
        if view.item.isEpic {
            if let doc = view.doc {
                return TrackerStageJourney.readEpic(
                    doc.entries, epic: view.item.number, order: order, zone: zone, addressed: doc.addressed,
                    by: names)
            }
            return TrackerStageJourney.readEpic(
                view.entries, epic: view.item.number, order: order, zone: zone, by: names)
        }
        let own = view.doc.map { ownEntries(of: view.item.number, feed: $0, by: names) } ?? view.entries
        let epic = view.item.epic.flatMap { index.item($0) }.flatMap { liveFeed(of: $0, in: index) }
        let words = epic.map { epicWords($0, by: names)[view.item.number] ?? [] } ?? []
        return TrackerStageJourney.read(
            stageFeed(of: view.item.number, entries: own, words: words, zone: zone), order: order, zone: zone)
    }

    /// The rows of epic [number]'s tasks, open and archived, in its order:
    /// what each went through on its review and how often it went back.
    static func epicTasks(
        of number: Int, index: TrackerIndex, root: HistoryRoot?, workflow: TrackerWorkflowChoice, zone: TimeZone
    ) -> [JSONValue] {
        var rows: [JSONValue] = []
        for item in index.items where item.epic == number && !item.isEpic && !item.duplicate {
            let feed = liveFeed(of: item, in: index)
            rows.append(epicTaskRow(
                number: item.number, title: item.title, status: item.status?.rawValue ?? "open",
                stage: item.stage, archived: false, entries: feed?.entries ?? [],
                order: TrackerDesk.cycle(of: item, in: workflow)?.order, zone: zone))
        }
        for row in index.archive?.rows ?? [] where row.epic == number && row.kind == .task {
            var entries: [TrackerEntry] = []
            if let root, case let .file(data) = TrackerHistory.shown(root, revision: row.commit, path: row.path.appending("task.md")) {
                entries = TrackerFormat.parse(String(decoding: data, as: UTF8.self)).entries
            }
            rows.append(epicTaskRow(
                number: row.number, title: row.title, status: row.status.rawValue, stage: nil, archived: true,
                entries: entries,
                // A row from before its order was kept goes by its type's
                // cycle of now (task 424).
                order: archivedOrder(
                    row,
                    cycle: TrackerDesk.cycle(of: .task, type: row.type, in: workflow)
                        ?? TrackerDesk.cycle(of: .task, type: nil, in: workflow)),
                zone: zone))
        }
        return rows
    }

    /// One row of an epic's tasks: its rounds of review, the defects by
    /// severity (`unrated` for one written before task 322), what was below
    /// the bar or not confirmed, the findings a fix brought in, the returns.
    static func epicTaskRow(
        number: Int, title: String, status: String, stage: String?, archived: Bool, entries: [TrackerEntry],
        order: [String]?, zone: TimeZone
    ) -> JSONValue {
        var feed = TrackerFormat.parse("---\nstatus: open\n---\n")
        feed.entries = entries
        let results = TrackerFormat.reviewResults(in: feed)
        var counts: [String: Int] = ["critical": 0, "important": 0, "minor": 0, "unrated": 0, "not_defect": 0, "unconfirmed": 0, "from_fix": 0]
        for finding in results.flatMap(\.findings) {
            switch finding.verdict {
            case .defect: counts[finding.severity?.rawValue ?? "unrated", default: 0] += 1
            case .notDefect: counts["not_defect", default: 0] += 1
            case .unconfirmed: counts["unconfirmed", default: 0] += 1
            }
            if finding.fromFix { counts["from_fix", default: 0] += 1 }
        }
        let journey = TrackerStageJourney.read(entries, order: order, zone: zone)
        var row: [String: JSONValue] = [
            "number": .number(Double(number)), "title": .string(title), "status": .string(status),
            "archived": .bool(archived), "rounds": .number(Double(results.count)),
            "returns": .number(Double(journey.returns.count)),
        ]
        row["stage"] = stage.map(JSONValue.string) ?? .null
        for (key, value) in counts { row[key] = .number(Double(value)) }
        return .object(row)
    }

    /// One stay as the window takes it.
    static func visitObject(_ visit: TrackerStageVisit) -> JSONValue {
        var object: [String: JSONValue] = [
            "stage": .string(visit.stage),
            "entered": .string(iso(visit.entered)),
            "left": visit.left.map { .string(iso($0)) } ?? .null,
            "away": .number(visit.away.rounded()),
            "handovers": .number(Double(visit.handovers)),
            "waited": .number(visit.waited.rounded()),
            "waiting_since": visit.waits.last.flatMap { $0.to == nil ? .string(iso($0.from)) : nil } ?? .null,
            "passed": visit.passed.map { .string($0.rawValue) } ?? .null,
            "outcomes": .array(visit.outcomes.map { .object(["at": .string(iso($0.at)), "text": .string($0.text)]) }),
            "files": .array(visit.files.map { .object(["at": .string(iso($0.at)), "name": .string($0.text)]) }),
            "came_back": visit.cameBack.map(backObject) ?? .null,
            "reworks": .array(visit.reworks.map(backObject)),
            "rounds": .array(visit.rounds.map(roundObject)),
        ]
        return .object(object)
    }

    private static func backObject(_ back: TrackerStageReturn) -> JSONValue {
        .object([
            "at": .string(iso(back.at)),
            "from": back.from.map(JSONValue.string) ?? .null,
            "by_owner": .bool(back.byOwner),
            "words": .array(back.words.map(JSONValue.string)),
        ])
    }

    private static func roundObject(_ round: TrackerVisitRound) -> JSONValue {
        var object: [String: JSONValue] = ["at": .string(iso(round.at))]
        if let reason = round.noRound {
            object["no_round"] = .string(reason)
            object["findings"] = .array([])
            return .object(object)
        }
        guard let result = round.result else { return .object(object) }
        object["round"] = .number(Double(result.round))
        object["reviewer"] = .string(result.reviewer)
        object["corrected"] = .bool(result.corrected)
        var models: [String: JSONValue] = ["reviewer": .string(result.models.reviewer)]
        if let effort = result.models.effort { models["effort"] = .string(effort) }
        if let judge = result.models.judge { models["judge"] = .string(judge) }
        if let author = result.models.author { models["author"] = .string(author) }
        object["models"] = .object(models)
        object["findings"] = .array(result.findings.map { finding in
            .object([
                "title": .string(finding.title),
                "verdict": .string(finding.verdict.rawValue),
                "fate": .string(finding.fate.rawValue),
                "rule": finding.rule.map(JSONValue.string) ?? .null,
                "severity": finding.severity.map { .string($0.rawValue) } ?? .null,
                "from_fix": .bool(finding.fromFix),
            ])
        })
        return .object(object)
    }

    /// A moment as the window reads one: ISO 8601 with its offset.
    static func isoMoment(_ date: Date) -> String { iso(date) }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
