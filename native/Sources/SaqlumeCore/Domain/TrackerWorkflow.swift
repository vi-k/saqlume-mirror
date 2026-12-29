import Foundation

/// One stage of a workflow cycle. `id` is the permanent key a task header
/// stores; `name` is only shown. `line` is the 1-based line of its heading.
///
/// `gateOnEntry` (`gate: entered`, only with `gate`) is a gate that holds
/// only once the item entered it: in interactive it may be passed over with
/// a reason as an optional stage, and entered it waits for the owner as any
/// gate (the trial, task 121).
///
/// `except` (`except: bug debt`) names the task types the stage is not for,
/// and `typeTexts` holds what a task of a type gets after `text`, from the
/// stage's `### … {type: …}` sections (task 104). Both are of the task
/// cycle alone: an epic and a release have no type.
///
/// `limits` (`rounds: 3, limit: 2h`) are the stage's limits, of the task
/// cycle alone too (task 72); `findings` among them asks a result of each
/// round of review (task 269).
///
/// `acceptName` (`accept: ручную проверку`) is a gate's name as the
/// owner's word of acceptance says it, which the tracker's phrase takes
/// first and reads back as the name (task 256, the owner's word of
/// 2026-12-11): a name the tracker would put wrong into the phrase gets the
/// form written out. Only a gate has one.
struct TrackerStage: Equatable, Sendable {
    let id: String
    let name: String
    let gate: Bool
    let optional: Bool
    let gateOnEntry: Bool
    let text: String
    let line: Int
    let except: Set<TrackerTaskType>
    let typeTexts: [TrackerTaskType: String]
    let limits: TrackerStageLimit
    let acceptName: String?
    /// The text of the stage's `### … {brief}` section (task 388): what the
    /// owner and the project add to the core of a reviewer's brief, which
    /// the app holds. Never part of the stage's text a session reads.
    let brief: String
    /// The additions to a judge's brief of the stage (`### … {judge}`, task
    /// 389), as written: not a part of `text`.
    let judge: String
    /// Who reviews and who judges (`### … {agents}`, task 390).
    var agents: ReviewAgents

    init(
        id: String, name: String, gate: Bool, optional: Bool, gateOnEntry: Bool = false,
        text: String, line: Int, except: Set<TrackerTaskType> = [],
        typeTexts: [TrackerTaskType: String] = [:], limits: TrackerStageLimit = .none,
        acceptName: String? = nil, brief: String = "", judge: String = "", agents: ReviewAgents = ReviewAgents()
    ) {
        self.id = id
        self.name = name
        self.gate = gate
        self.optional = optional
        self.gateOnEntry = gate && gateOnEntry
        self.text = text
        self.line = line
        self.except = except
        self.typeTexts = typeTexts
        self.limits = limits
        self.acceptName = gate ? acceptName : nil
        self.brief = brief
        self.judge = judge
        self.agents = agents
    }
}

/// A stage's limits (task 72): at most `rounds` rounds and `seconds` of
/// work on it before the owner decides. nil is no limit.
struct TrackerStageLimit: Equatable, Sendable {
    var rounds: Int?
    var seconds: Int?
    /// `findings` (task 269): a round of the stage is a review whose result
    /// the session hands over with `post_review`, and the stage is not left
    /// with a round open.
    var findings = false

    static let none = TrackerStageLimit()

    /// No limit and no findings: the stage counts no rounds.
    var isEmpty: Bool { rounds == nil && seconds == nil && !findings }

    static let mostRounds = 99
    static let shortest = 60
    static let longest = 24 * 3600

    /// `rounds`/`limit` of a section with [tags] over [old]: a tag a
    /// section names sets or clears its limit, an unnamed one keeps it.
    /// `findings` only sets: a section of an addition that wants none
    /// replaces the stage.
    func over(
        rounds: TrackerLimitTag?, limit: TrackerLimitTag?, findings: Bool = false
    ) -> TrackerStageLimit {
        var next = self
        if let rounds { next.rounds = rounds.value }
        if let limit { next.seconds = limit.value }
        if findings { next.findings = true }
        return next
    }

    /// The duration a `limit` tag writes: `2h`, `45m`, `1h30m`.
    static func duration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        switch (hours, minutes) {
        case (0, _): return "\(minutes)m"
        case (_, 0): return "\(hours)h"
        default: return "\(hours)h\(minutes)m"
        }
    }
}

/// What a section's `rounds` or `limit` tag says: a limit, or `none`.
enum TrackerLimitTag: Equatable, Sendable {
    case set(Int)
    case cleared

    var value: Int? {
        if case .set(let value) = self { return value }
        return nil
    }
}

/// The three cycles a workflow file describes.
enum TrackerCycleKind: String, Codable, Sendable {
    case task, epic, release
}

/// The events a cycle may give its own text to.
enum TrackerEvent: String, Sendable {
    case returned, done, dropped
}

/// Whether releases accumulate changes (`# Release {releases: accumulate}`).
enum TrackerReleases: String, Sendable {
    case accumulate, none
}

/// The stages of one cycle in file order and the texts of its event sections.
/// A cycle always has at least one stage.
struct TrackerCycle: Equatable, Sendable {
    let stages: [TrackerStage]
    let events: [TrackerEvent: String]
    /// The keys of the whole cycle in its order: a variant's too, which
    /// lacks some of them (task 104). What lies behind a stage is read by it,
    /// so a stage a task's type leaves out keeps its place.
    let order: [String]

    init(stages: [TrackerStage], events: [TrackerEvent: String], order: [String]? = nil) {
        self.stages = stages
        self.events = events
        self.order = order ?? stages.map(\.id)
    }

    func stage(_ id: String) -> TrackerStage? {
        stages.first { $0.id == id }
    }

    func index(of id: String) -> Int? {
        stages.firstIndex { $0.id == id }
    }

    var last: TrackerStage { stages[stages.count - 1] }

    /// The stage after the one at [index] when the owner may let a session
    /// pass it over as they accept that one (task 267): an optional one,
    /// and not the last, which every cycle ends with.
    func skippable(after index: Int) -> TrackerStage? {
        let next = index + 1
        guard next < stages.count - 1, stages[next].optional else { return nil }
        return stages[next]
    }

    /// The cycle a task of [type] goes by (task 104): without the stages
    /// whose `except` names the type, each stage's text followed, through an
    /// empty line, by its text for the type. A task without a type goes by
    /// every stage and their own texts. The last stage is in every variant,
    /// so a variant is never empty: `problem` refuses an `except` of a
    /// standard key there, and another key's is kept out of its way until
    /// the build of the project's types refuses it too (task 424).
    func variant(for type: TrackerTaskType?) -> TrackerCycle {
        guard let type else { return self }
        let last = stages.last?.id
        let kept = stages.filter { $0.id == last || !$0.except.contains(type) }.map { stage -> TrackerStage in
            guard let more = stage.typeTexts[type], !more.isEmpty else { return stage }
            return TrackerStage(
                id: stage.id, name: stage.name, gate: stage.gate, optional: stage.optional,
                gateOnEntry: stage.gateOnEntry,
                text: stage.text.isEmpty ? more : stage.text + "\n\n" + more, line: stage.line,
                except: stage.except, typeTexts: stage.typeTexts, limits: stage.limits,
                acceptName: stage.acceptName, brief: stage.brief, judge: stage.judge, agents: stage.agents)
        }
        return TrackerCycle(stages: kept, events: events, order: order)
    }
}

/// A problem in a workflow file: fatal as a `.failure`, otherwise a warning.
/// `line` is 1-based.
struct TrackerWorkflowIssue: Equatable, Sendable, Error {
    let line: Int
    let message: String
}

/// A parsed workflow file: the text before the first heading, the cycles and
/// the releases mode.
///
/// `offered` is the list of the project's task types the task heading's
/// `types` tag names, in its order (`# Задача {types: post feature}`, task
/// 424), nil without one. With it the task cycle may have no stages, its
/// types each in a file of its own: `cycles[.task]` is then nil, and so the
/// level has no file of the feature (the build of the project's types, step
/// 4a of `docs/records/2026-12-21-types-in-own-files-plan.md`).
struct TrackerWorkflow: Equatable, Sendable {
    let version: Int?
    let firstThing: String
    let cycles: [TrackerCycleKind: TrackerCycle]
    let releases: TrackerReleases
    let warnings: [TrackerWorkflowIssue]
    let offered: [TrackerTypeKey]?
    /// The sign and colour the task heading names (`# Задача {sign: pencil,
    /// colour: green}`, task 424), nil without either: the feature's when
    /// this file is the feature's of its level. Its name is nil.
    let taskLook: TrackerTypeHeader?
    /// How the file names the project's sessions (`# Sessions`, task 496),
    /// nil without the heading. Only a project's own file is heeded
    /// (`TrackerWorkflowSource`).
    let sessions: TrackerSessionNaming?
    /// The project's other repositories (`# Repositories`, task 469), nil
    /// without the heading; heeded as [sessions] are.
    let repositories: TrackerRepositories?
    /// The fields an epic has (task 492), the sections `### … {field: …}`
    /// under `# Epic` before its first stage, as built over its base's.
    let epicFields: [TrackerTypeField]
    /// What a session that holds no task is told (`# Without a task`, task
    /// 612): empty to tell it nothing, nil in a file that does not say, for
    /// which `TrackerWorkflowSource` takes the standard's. No default in the
    /// `init`: a copy of a workflow that forgot it would lose it silently.
    let noTask: String?

    init(
        version: Int?, firstThing: String, cycles: [TrackerCycleKind: TrackerCycle],
        releases: TrackerReleases, warnings: [TrackerWorkflowIssue], offered: [TrackerTypeKey]? = nil,
        taskLook: TrackerTypeHeader? = nil, sessions: TrackerSessionNaming? = nil,
        repositories: TrackerRepositories? = nil, epicFields: [TrackerTypeField] = [], noTask: String?
    ) {
        self.version = version
        self.firstThing = firstThing
        self.cycles = cycles
        self.releases = releases
        self.warnings = warnings
        self.offered = offered
        self.taskLook = taskLook
        self.sessions = sessions
        self.repositories = repositories
        self.epicFields = epicFields
        self.noTask = noTask
    }

    static let maximumBytes = 65_536
    static let maximumStages = 20
    static let longestName = 60
    static let longestID = 40

    /// Parses the text, or names the first fatal problem and its line.
    static func parse(_ text: String, scan known: TrackerWorkflowScan? = nil)
        -> Result<TrackerWorkflow, TrackerWorkflowIssue>
    {
        guard text.utf8.count <= maximumBytes else {
            return .failure(
                TrackerWorkflowIssue(
                    line: 1, message: "The file is longer than \(maximumBytes) bytes."))
        }
        let scan = known ?? TrackerWorkflowScan(text)
        if case .extends = scan.mark {
            return .failure(
                TrackerWorkflowIssue(
                    line: 1,
                    message: "The file extends another workflow; it is read over its base."))
        }
        var parser = Parser(scan)
        return parser.run().mapError { $0.naming(openFenceAt: scan.openFence.map { $0.line + 1 }) }
    }

    /// Reads [scan], of [text], as the one task cycle of a task type's own
    /// file (`TrackerTypeFile`, task 424): its `#` heading stands for the
    /// type's, it needs no epic cycle and has no other. The limits are a
    /// full file's.
    static func parseTypeCycle(_ text: String, scan: TrackerWorkflowScan)
        -> Result<TrackerWorkflow, TrackerWorkflowIssue>
    {
        guard text.utf8.count <= maximumBytes else {
            return .failure(
                TrackerWorkflowIssue(
                    line: 1, message: "The file is longer than \(maximumBytes) bytes."))
        }
        var parser = Parser(scan, typeCycle: true)
        return parser.run().mapError { $0.naming(openFenceAt: scan.openFence.map { $0.line + 1 }) }
    }
}

extension TrackerWorkflow {
    /// This workflow with [more] warnings among its own, in the order of
    /// their lines: a type's file says those of its header
    /// (`TrackerTypeFile`, task 424).
    func warning(_ more: [TrackerWorkflowIssue]) -> TrackerWorkflow {
        TrackerWorkflow(
            version: version, firstThing: firstThing, cycles: cycles, releases: releases,
            warnings: TrackerWorkflowIssue.byLine(warnings + more), offered: offered, taskLook: taskLook,
            sessions: sessions, repositories: repositories, epicFields: epicFields, noTask: noTask)
    }
}

extension TrackerWorkflowIssue {
    /// [issues] in the order of their lines, those of one line as they
    /// came.
    static func byLine(_ issues: [TrackerWorkflowIssue]) -> [TrackerWorkflowIssue] {
        issues.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }.map(\.element)
    }

    /// The warning at a code block left open (task 169).
    static let openFence = "A code block is not closed; the rest of the file reads as code."

    /// This problem with the code block left open at [line] named after it:
    /// what such a block hides is often what the file lacks, and the problem
    /// alone does not say so (task 169's review).
    func naming(openFenceAt line: Int?) -> TrackerWorkflowIssue {
        guard let line else { return self }
        return TrackerWorkflowIssue(
            line: self.line,
            message: message + " A code block opened on line \(line) is not closed; the rest of the file reads as code.")
    }
}

// MARK: - Scan

/// A heading line of a workflow file with the lines under it up to the next
/// heading. Only `#` and `##` count; `line` is the 1-based line in the file.
/// `chunks` cut `body` at each `### … {type: …}` heading (task 104).
struct TrackerWorkflowHeading {
    let level: Int
    let line: Int
    let name: String
    let tags: [(key: String, value: String?)]
    var body: [String] = []
    var chunks: [TrackerWorkflowChunk] = []
}

/// A piece of a section's body: its own text before the first type section,
/// or a `### … {type: …}` section (`typed`: its heading's line and tags) up
/// to the next one. `lines` are as written, a type section's heading first.
/// A `### … {field: …}` section is cut so too (task 425): `field` tells it.
struct TrackerWorkflowChunk {
    let typed: (line: Int, tags: [(key: String, value: String?)])?
    var lines: [String]

    /// Whether this is a field's section: its heading has the tag `field`,
    /// whatever else it has, or a field's kind left without it (task 425,
    /// `TrackerWorkflowReading.isFieldSection`).
    var field: Bool { typed.map { TrackerWorkflowReading.isFieldSection($0.tags) } ?? false }
}

/// The first-line mark of a workflow file: its format version, or "this file
/// is an addition to another one". The addition of a task type's own file
/// may name the type it lies over (`extends feature`, task 424); without a
/// key it lies over what is below it, as the addition of a workflow file
/// does, which names no key.
enum TrackerWorkflowMark: Equatable {
    case version(Int)
    case extends(TrackerTypeKey?)
}

/// One pass over the lines of a workflow file, shared by the full file and
/// the addition: the mark, HTML comments dropping out, code fences and
/// headings. Comments leave empty lines behind, so line numbers stay true.
struct TrackerWorkflowScan {
    let mark: TrackerWorkflowMark?
    /// The lines before the first heading, without the mark line.
    let preamble: [String]
    let headings: [TrackerWorkflowHeading]
    /// Comment problems; the reader adds them to its own warnings.
    let warnings: [TrackerWorkflowIssue]
    /// Each line as the reader takes it, without its comments; nil for the
    /// mark line and a code block, its fences included (task 103: the
    /// owner's notes are found as the reader finds `###`).
    let outside: [String?]
    /// The code block still open at the end of the text: the 0-based index
    /// of its opening line and the fence that would close it. Markdown runs
    /// such a block to the end, and so does the reader (task 169).
    let openFence: (line: Int, closing: String)?
    /// Each `<!--` with no `-->` after it that stays text: its line, 0-based,
    /// and where it stands in the line, in characters. A `-->` put after it
    /// would end it as a comment (task 169's review).
    let keptOpeners: [(line: Int, at: Int)]
    /// For each line, whether a comment is still open at its end: what is
    /// put in after it lands inside the comment (task 169's review).
    let commentOpen: [Bool]

    init(_ text: String) {
        // A byte order mark is not the first line's: whether decoding the
        // file dropped it is Foundation's to say, and macOS 15's keeps it.
        let unmarked = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = unmarked.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // The mark is read from the raw first non-empty line, before comments go.
        var mark: TrackerWorkflowMark?
        var markIndex: Int?
        // An `extends` mark whose key is off the rule: its line and word.
        var badMark: (line: Int, word: String)?
        if let index = lines.firstIndex(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            let prefix = "<!-- saqlume-workflow:"
            if line.hasPrefix(prefix), line.hasSuffix("-->") {
                let inside = line.dropFirst(prefix.count).dropLast(3)
                    .trimmingCharacters(in: .whitespaces)
                let words = inside.split(whereSeparator: \.isWhitespace).map(String.init)
                if words.first == "extends", words.count <= 2 {
                    if let word = words.dropFirst().first {
                        if let key = TrackerTypeKey(rawValue: word) {
                            mark = .extends(key)
                            markIndex = index
                        } else {
                            badMark = (index + 1, word)
                        }
                    } else {
                        mark = .extends(nil)
                        markIndex = index
                    }
                } else if let number = Int(inside) {
                    mark = .version(number)
                    markIndex = index
                }
            }
        }

        var preamble: [String] = []
        var headings: [TrackerWorkflowHeading] = []
        var warnings: [TrackerWorkflowIssue] = []
        if let badMark {
            warnings.append(
                TrackerWorkflowIssue(
                    line: badMark.line,
                    message: "\"\(badMark.word)\" is not a task type key; the line marks nothing."))
        }
        var outside: [String?] = []
        var fence: (character: Character, length: Int)?
        var fenceLine = 0
        var keptOpeners: [(line: Int, at: Int)] = []
        var commentOpen: [Bool] = []
        var inComment = false
        // Whether a `-->` stands on a line after `offset`: found once, so a
        // file of unclosed `<!--` lines is not scanned again for each of them.
        let lastClose = lines.lastIndex { $0.contains("-->") } ?? -1
        for (offset, raw) in lines.enumerated() {
            defer { commentOpen.append(inComment) }
            if offset == markIndex {
                outside.append(nil)
                continue
            }
            var line = raw
            if let open = fence {
                // A code block keeps its text, comments included.
                if Self.closes(line, open) { fence = nil }
                outside.append(nil)
            } else {
                line = Self.strippingComments(
                    raw, inComment: &inComment,
                    hasClose: { lastClose > offset },
                    unclosed: { at in
                        // The rest of the line is text: every `<!--` in it
                        // outside code is kept.
                        let spans = Self.codeSpans(raw)
                        var from = at
                        while let found = raw[from...].range(of: "<!--") {
                            if !spans.contains(where: { $0.contains(found.lowerBound) }) {
                                keptOpeners.append(
                                    (offset, raw.distance(from: raw.startIndex, to: found.lowerBound)))
                            }
                            from = found.upperBound
                        }
                        warnings.append(
                            TrackerWorkflowIssue(
                                line: offset + 1,
                                message: "A comment is not closed; it stays in the text."))
                    })
                // A comment at a line's end takes the spaces before it along:
                // a rule's mark leaves no space at its end (task 103).
                if line != raw {
                    while line.last == " " || line.last == "\t" { line.removeLast() }
                }
                if let opened = Self.opens(line) {
                    fence = opened
                    fenceLine = offset
                    outside.append(nil)
                } else {
                    outside.append(line)
                    if let heading = Self.heading(line, number: offset + 1) {
                        headings.append(heading)
                        continue
                    }
                }
            }
            let typed = fence == nil ? Self.typeHeading(line, number: offset + 1) : nil
            if headings.isEmpty {
                if let typed {
                    let field = TrackerWorkflowReading.isFieldSection(typed.tags)
                    warnings.append(
                        field
                            ? TrackerWorkflowReading.strayField(line: typed.line)
                            : TrackerWorkflowReading.strayTypeSection(line: typed.line))
                }
                preamble.append(line)
            } else {
                let last = headings.count - 1
                headings[last].body.append(line)
                // A plain `###` closes a type section, a field's too: what
                // follows is the section's own text again.
                let plain = fence == nil && typed == nil && line.hasPrefix("### ")
                let inTyped = headings[last].chunks.last?.typed != nil
                if let typed {
                    headings[last].chunks.append(TrackerWorkflowChunk(typed: typed, lines: [line]))
                } else if headings[last].chunks.isEmpty || (plain && inTyped) {
                    headings[last].chunks.append(TrackerWorkflowChunk(typed: nil, lines: [line]))
                } else {
                    headings[last].chunks[headings[last].chunks.count - 1].lines.append(line)
                }
            }
        }
        if let fence {
            warnings.append(TrackerWorkflowIssue(line: fenceLine + 1, message: TrackerWorkflowIssue.openFence))
        }
        openFence = fence.map { (fenceLine, String(repeating: $0.character, count: $0.length)) }
        self.keptOpeners = keptOpeners
        self.commentOpen = commentOpen
        self.mark = mark
        self.preamble = preamble
        self.headings = headings
        self.warnings = warnings
        self.outside = outside
    }

    /// [scan] with [preamble] and [headings] in place of its own: how a task
    /// type's own file reads its stages as the task cycle (`TrackerTypeFile`,
    /// task 424). The rest, its lines and comments, is [scan]'s.
    init(_ scan: TrackerWorkflowScan, preamble: [String], headings: [TrackerWorkflowHeading]) {
        mark = scan.mark
        self.preamble = preamble
        self.headings = headings
        warnings = scan.warnings
        outside = scan.outside
        openFence = scan.openFence
        keptOpeners = scan.keptOpeners
        commentOpen = scan.commentOpen
    }

    /// Cuts `<!-- ... -->` out of one line. A comment still open at the line's
    /// end leaves the rest of the line empty and carries on in `inComment`. A
    /// start with no `-->` anywhere after it is no comment: it stays text and
    /// warns.
    private static func strippingComments(
        _ line: String, inComment: inout Bool, hasClose: () -> Bool, unclosed: (String.Index) -> Void
    ) -> String {
        var result = ""
        var rest = Substring(line)
        let spans = codeSpans(line)
        while true {
            if inComment {
                guard let end = rest.range(of: "-->") else { return result }
                rest = rest[end.upperBound...]
                inComment = false
            } else {
                // A `<!--` inside a code span of the line is text.
                var from = rest.startIndex
                var found: Range<String.Index>?
                while let candidate = line.range(of: "<!--", range: from..<rest.endIndex) {
                    if spans.contains(where: { $0.contains(candidate.lowerBound) }) {
                        from = candidate.upperBound
                    } else {
                        found = candidate
                        break
                    }
                }
                guard let start = found else { return result + rest }
                result += rest[..<start.lowerBound]
                let after = rest[start.upperBound...]
                if after.contains("-->") {
                    rest = after
                    inComment = true
                } else if hasClose() {
                    inComment = true
                    return result
                } else {
                    unclosed(start.lowerBound)
                    return result + rest[start.lowerBound...]
                }
            }
        }
    }

    /// The inline code spans of one line: a backtick run closed by a run of
    /// the same length later on the line. A run with no match is literal.
    private static func codeSpans(_ line: String) -> [Range<String.Index>] {
        var spans: [Range<String.Index>] = []
        var index = line.startIndex
        func run(at start: String.Index) -> String.Index {
            var end = start
            while end < line.endIndex, line[end] == "`" { end = line.index(after: end) }
            return end
        }
        while index < line.endIndex {
            guard line[index] == "`" else {
                index = line.index(after: index)
                continue
            }
            let opened = run(at: index)
            let length = line.distance(from: index, to: opened)
            var search = opened
            var closed: String.Index?
            while search < line.endIndex {
                if line[search] == "`" {
                    let end = run(at: search)
                    if line.distance(from: search, to: end) == length {
                        closed = end
                        break
                    }
                    search = end
                } else {
                    search = line.index(after: search)
                }
            }
            if let closed {
                spans.append(index..<closed)
                index = closed
            } else {
                index = opened
            }
        }
        return spans
    }

    /// [text], a stage's or the like as read, as a file must say it for a
    /// reader to take it back as it is, whatever comes after it (task 169):
    /// a code block it leaves open is closed on a line of its own, and every
    /// `<!--` outside code is written `<!\--`, which Markdown shows as `<!--`
    /// and the reader keeps as text. A text read has no comments of its own:
    /// they went when it was read, so any `<!--` in it is text.
    static func literal(_ text: String) -> String {
        var fence: (character: Character, length: Int)?
        var lines: [String] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let open = fence {
                if closes(raw, open) { fence = nil }
                lines.append(raw)
                continue
            }
            let line = escapingOpeners(raw)
            fence = opens(line)
            lines.append(line)
        }
        if let fence { lines.append(String(repeating: fence.character, count: fence.length)) }
        return lines.joined(separator: "\n")
    }

    /// [line] with each `<!--` outside its code spans written `<!\--`, or
    /// only those at [offsets], in characters.
    static func escapingOpeners(_ line: String, at offsets: [Int]? = nil) -> String {
        let spans = codeSpans(line)
        var result = ""
        var index = line.startIndex
        var offset = 0
        while index < line.endIndex {
            let wanted = offsets.map { $0.contains(offset) } ?? true
            if wanted, line[index...].hasPrefix("<!--"), !spans.contains(where: { $0.contains(index) }) {
                result += "<!\\--"
                index = line.index(index, offsetBy: 4)
                offset += 4
                continue
            }
            result.append(line[index])
            index = line.index(after: index)
            offset += 1
        }
        return result
    }

    private static func opens(_ line: String) -> (character: Character, length: Int)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, let first = trimmed.first,
            first == "`" || first == "~"
        else { return nil }
        let length = trimmed.prefix { $0 == first }.count
        return length >= 3 ? (first, length) : nil
    }

    private static func closes(_ line: String, _ open: (character: Character, length: Int))
        -> Bool
    {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return false }
        let run = trimmed.prefix { $0 == open.character }
        return run.count >= open.length
            && trimmed.dropFirst(run.count).allSatisfy { $0 == " " }
    }

    private static func heading(_ line: String, number: Int) -> TrackerWorkflowHeading? {
        let level: Int
        if line == "#" || line.hasPrefix("# ") {
            level = 1
        } else if line == "##" || line.hasPrefix("## ") {
            level = 2
        } else {
            return nil
        }
        let (title, tags) = titleAndTags(line.dropFirst(level))
        return TrackerWorkflowHeading(level: level, line: number, name: title, tags: tags)
    }

    /// A `### name {type: …}` line, the heading of a type section, or a
    /// `### name {brief}` line, of the additions to a reviewer's brief (task
    /// 388), or `{judge}`, to a judge's (task 389), or `{field: …}`, a
    /// field's (task 425), or a field's kind without `field`, a field's that
    /// lacks it: its line and tags. A `###` without any of them is text, as
    /// it always was, and ends the section before it.
    private static func typeHeading(_ line: String, number: Int)
        -> (line: Int, tags: [(key: String, value: String?)])?
    {
        guard line.hasPrefix("### ") else { return nil }
        let tags = titleAndTags(line.dropFirst(3)).tags
        guard
            tags.contains(where: { $0.key == "type" || TrackerWorkflowReading.additionTags.contains($0.key) })
                || TrackerWorkflowReading.isFieldSection(tags)
        else {
            return nil
        }
        return (number, tags)
    }

    /// A heading's title and the tags of its closing `{…}`; [rest] is the
    /// line after its `#` marks.
    static func titleAndTags(_ rest: Substring)
        -> (title: String, tags: [(key: String, value: String?)])
    {
        var title = rest.trimmingCharacters(in: .whitespaces)
        var tags: [(key: String, value: String?)] = []
        if title.hasSuffix("}"), let open = title.lastIndex(of: "{") {
            let inside = title[title.index(after: open)..<title.index(before: title.endIndex)]
            for part in inside.split(separator: ",", omittingEmptySubsequences: true) {
                let piece = part.trimmingCharacters(in: .whitespaces)
                if piece.isEmpty { continue }
                if let colon = piece.firstIndex(of: ":") {
                    let key = piece[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let value = piece[piece.index(after: colon)...]
                        .trimmingCharacters(in: .whitespaces)
                    tags.append((key, value))
                } else {
                    tags.append((piece.lowercased(), nil))
                }
            }
            title = String(title[..<open]).trimmingCharacters(in: .whitespaces)
        }
        return (title, tags)
    }

    /// Trims empty lines off both ends and joins the rest.
    static func joined(_ lines: [String]) -> String {
        var slice = lines[...]
        while let first = slice.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            slice = slice.dropFirst()
        }
        while let last = slice.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            slice = slice.dropLast()
        }
        return slice.joined(separator: "\n")
    }
}

extension TrackerWorkflow {
    static func isValidID(_ id: String) -> Bool {
        guard let first = id.first, id.count <= longestID else { return false }
        func plain(_ c: Character) -> Bool {
            ("a"..."z").contains(c) || ("0"..."9").contains(c)
        }
        return plain(first) && id.dropFirst().allSatisfy { plain($0) || $0 == "-" }
    }
}

extension TrackerCycle {
    /// The first rule a cycle breaks, with the line to point at, or nil. The
    /// order is the order the rules are told in: empty, too long, a repeated
    /// key, the gate of a task, the gate of a release.
    static func problem(_ kind: TrackerCycleKind, stages: [TrackerStage], line: Int)
        -> TrackerWorkflowIssue?
    {
        guard let lastStage = stages.last else {
            return TrackerWorkflowIssue(line: line, message: "This cycle has no stages.")
        }
        if stages.count > TrackerWorkflow.maximumStages {
            return TrackerWorkflowReading.tooManyStages(
                line: stages[TrackerWorkflow.maximumStages].line)
        }
        var seen: Set<String> = []
        for stage in stages where !seen.insert(stage.id).inserted {
            return TrackerWorkflowReading.duplicateID(stage.id, line: stage.line)
        }
        if kind == .task, !lastStage.gate {
            return TrackerWorkflowIssue(
                line: lastStage.line,
                message: "The last stage of the task cycle must be a gate.")
        }
        // A task closes on the last stage: a type without it could not close
        // (task 104). With it in every type, no type is left without stages.
        // The reading checks the standard keys alone: whether another key is
        // a type of the project, and so a problem here, the build of the
        // project's types says (step 4a of
        // `docs/records/2026-12-21-types-in-own-files-plan.md`).
        if kind == .task, !lastStage.except.isDisjoint(with: TrackerTypeKey.standard) {
            return TrackerWorkflowIssue(
                line: lastStage.line,
                message:
                    "The last stage of the task cycle is every type's; except cannot leave it out.")
        }
        if kind == .release {
            guard stages.count >= 2 else {
                return TrackerWorkflowIssue(
                    line: line, message: "A release needs a gate before its last stage.")
            }
            let before = stages[stages.count - 2]
            if !before.gate || before.optional {
                return TrackerWorkflowIssue(
                    line: before.line,
                    message:
                        "The stage before the last of a release must be a gate and not optional.")
            }
        }
        return nil
    }
}

// MARK: - Shared reading

/// What the full file and the addition read the same way: which cycle a `#`
/// heading names, what a stage section's tags mean, the limits on a stage and
/// the texts of the problems, so a rule changes in one place.
enum TrackerWorkflowReading {
    typealias Warn = (_ line: Int, _ message: String) -> Void

    private static let namedKinds: [String: TrackerCycleKind] = [
        "task": .task, "задача": .task,
        "epic": .epic, "эпик": .epic,
        "release": .release, "выпуск": .release,
    ]

    /// The cycle a `#` heading names, by a tag or by its name in either
    /// language, with the releases mode of a release heading, the list of
    /// types of a task heading (`types`, task 424): nil without the tag, or
    /// when it keeps no key, and the sign and colour of a task heading
    /// (`TrackerTypeHeader.look`), the feature's when its file is the
    /// feature's: nil without either tag. A heading that names none warns
    /// and gives nil.
    static func cycle(_ heading: TrackerWorkflowHeading, warn: Warn)
        -> (
            kind: TrackerCycleKind, releases: TrackerReleases?, offered: [TrackerTypeKey]?,
            look: TrackerTypeHeader?
        )?
    {
        var kind: TrackerCycleKind?
        var others: [(key: String, value: String?)] = []
        for tag in heading.tags {
            if kind == nil, let named = TrackerCycleKind(rawValue: tag.key) {
                kind = named
            } else {
                others.append(tag)
            }
        }
        if kind == nil { kind = namedKinds[heading.name.lowercased()] }
        guard let kind else {
            warn(heading.line, "The heading \"\(heading.name)\" is not a cycle; skipped.")
            return nil
        }
        var releases: TrackerReleases?
        var offered: [TrackerTypeKey]?
        for tag in others {
            if tag.key == "types" {
                guard kind == .task else {
                    warn(heading.line, "The types tag is read on the task cycle alone; ignored.")
                    continue
                }
                // A key no rule keeps leaves no list: the default stands.
                for key in taskTypes(tag.value, tag: "types", line: heading.line, warn: warn)
                where !(offered ?? []).contains(key) {
                    offered = (offered ?? []) + [key]
                }
            } else if tag.key == "sign" || tag.key == "colour" {
                if kind != .task { warn(heading.line, "The \(tag.key) tag is read on the task cycle alone; ignored.") }
            } else if tag.key == "releases", kind == .release {
                switch tag.value.flatMap(TrackerReleases.init(rawValue:)) {
                case let mode?: releases = mode
                case nil:
                    warn(heading.line, "The releases mode must be accumulate or none.")
                }
            } else {
                warn(heading.line, "Unknown tag \"\(tag.key)\" is ignored.")
            }
        }
        return (kind, releases, offered, kind == .task ? TrackerTypeHeader.look(of: heading, warn: warn) : nil)
    }

    /// A section [heading] above the first cycle, which none takes (task
    /// 503). One that says nothing but its stage or event loses nothing.
    static func warnBeforeCycles(_ heading: TrackerWorkflowHeading, warn: Warn) {
        let says = heading.tags.contains { $0.key != "id" && $0.key != "on" }
            || heading.body.contains { !$0.allSatisfy(\.isWhitespace) }
        guard says else { return }
        warn(heading.line, "The section \"\(heading.name)\" stands before the first cycle; skipped.")
    }

    static func describedTwice(_ kind: TrackerCycleKind) -> String {
        "The \(kind.rawValue) cycle is described twice."
    }

    /// The tags every stage or event section knows.
    struct SectionTags {
        var gate = false
        /// `gate: entered`: a gate that holds only once entered, unless
        /// another `gate` tag of the heading asks for a full one.
        var gateOnEntry: Bool { entered && !fullGate }
        var entered = false
        var fullGate = false
        var optional = false
        var id: String?
        var isEvent = false
        var event: TrackerEvent?
        /// The task types of `except`, nil without the tag (task 104).
        var except: Set<TrackerTaskType>?
        /// `rounds` and `limit`, nil without the tag (task 72).
        var rounds: TrackerLimitTag?
        var limit: TrackerLimitTag?
        /// `findings` (task 269).
        var findings = false

        var limits: Bool { rounds != nil || limit != nil || findings }
        /// The form of `accept`, nil without the tag or with an empty or
        /// too long one (task 256).
        var accept: String?
    }

    /// The form an `accept` tag names, its spaces collapsed: the gate's
    /// name as the word of acceptance says it, at most as long as a name.
    /// An empty or too long one warns and is nil.
    static func accept(_ value: String?, line: Int, warn: Warn) -> String? {
        let form = (value ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if form.isEmpty {
            warn(line, "The accept tag needs the gate's name as the word of acceptance says it; ignored.")
            return nil
        }
        guard form.count <= TrackerWorkflow.longestName else {
            warn(line, "The accept tag takes at most \(TrackerWorkflow.longestName) characters; ignored.")
            return nil
        }
        return form
    }

    /// [form], a stage's `accept`, as a stage keeps it: only a [gate] has
    /// one, another warns and goes without.
    static func accept(_ form: String?, gate: Bool, line: Int, warn: Warn) -> String? {
        guard let form, !gate else { return form }
        warn(line, acceptOutsideGates)
        return nil
    }

    static let acceptOutsideGates = "accept is read at a gate alone; ignored."

    /// The limit a `rounds` tag names: 1 to 99 rounds, or `none`; anything
    /// else warns and is nil.
    static func rounds(_ value: String?, line: Int, warn: Warn) -> TrackerLimitTag? {
        let word = (value ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if word == "none" { return .cleared }
        if let count = Int(word), (1...TrackerStageLimit.mostRounds).contains(count) {
            return .set(count)
        }
        warn(
            line,
            "The rounds tag takes a number from 1 to \(TrackerStageLimit.mostRounds) or none; ignored."
        )
        return nil
    }

    /// The limit a `limit` tag names: hours and minutes (`2h`, `45m`,
    /// `1h30m`) from a minute to a day, or `none`; anything else warns and is
    /// nil.
    static func limit(_ value: String?, line: Int, warn: Warn) -> TrackerLimitTag? {
        let word = (value ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if word == "none" { return .cleared }
        if let seconds = seconds(word),
            (TrackerStageLimit.shortest...TrackerStageLimit.longest).contains(seconds)
        {
            return .set(seconds)
        }
        warn(line, "The limit tag takes a time from 1m to 24h, such as 2h or 1h30m, or none; ignored.")
        return nil
    }

    /// The seconds of `2h`, `45m`, `1h30m`: hours, then minutes, at least one.
    static func seconds(_ word: String) -> Int? {
        var rest = Substring(word)
        var total = 0
        var any = false
        for (unit, size) in [("h", 3600), ("m", 60)] {
            guard let end = rest.firstIndex(of: Character(unit)) else { continue }
            let digits = rest[..<end]
            guard !digits.isEmpty, digits.count <= 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                let count = Int(digits)
            else { return nil }
            total += count * size
            any = true
            rest = rest[rest.index(after: end)...]
        }
        return any && rest.isEmpty ? total : nil
    }

    static let limitsOutsideTasks =
        "rounds, limit and findings are read in the task cycle alone; ignored."

    /// The task types a tag's value names, by space and in any case: any
    /// key by the rule (`TrackerTypeKey`, task 424). A word off the rule
    /// warns and is left out; no value warns. Whether the project has a type
    /// of the key, the reading does not say: a file is read without its
    /// project. The build of the project's types warns of a key it has no
    /// type of and leaves it out (step 4a of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`).
    static func taskTypes(_ value: String?, tag: String, line: Int, warn: Warn)
        -> [TrackerTaskType]
    {
        let words = (value ?? "").split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        if words.isEmpty { warn(line, "The \(tag) tag names no task type.") }
        var types: [TrackerTaskType] = []
        for word in words {
            if let type = TrackerTaskType(rawValue: word) {
                if !types.contains(type) { types.append(type) }
            } else {
                warn(line, "\"\(word)\" is not a task type key; ignored.")
            }
        }
        return types
    }

    /// The tag of a field's section, `### Name {field: <key>, <kind>}`
    /// (task 425).
    static let fieldTag = "field"

    /// Whether a `###` heading of [tags] opens a field's section: with the
    /// tag `field`, or, with no `type` and no tag of an addition, with a
    /// field's kind, a field whose `field` was left out, for its warning
    /// (review of task 425, finding 7). A `###` of other tags is text.
    static func isFieldSection(_ tags: [(key: String, value: String?)]) -> Bool {
        if tags.contains(where: { $0.key == fieldTag }) { return true }
        if tags.contains(where: { $0.key == "type" || additionTags.contains($0.key) }) { return false }
        return tags.contains { TrackerTypeField.Kind(rawValue: $0.key) != nil }
    }

    /// A field's section anywhere but under the `#` heading of a type's own
    /// file or of the epic cycle: no field, and its lines stay where they stand (task 425).
    static func strayField(line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(
            line: line,
            message: "A field is declared under the # heading of a type's file, types/<key>.md, or under # Epic of the "
                + "workflow, before the first stage; it stays in the text.")
    }

    static func strayTypeSection(line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(
            line: line,
            message:
                "A type section belongs under a stage of the task cycle; it stays in the text.")
    }

    /// A type section among a cycle's own lines, which no stage reads.
    static func typeSectionInCycle(line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(
            line: line,
            message: "A type section belongs under a stage of the task cycle; ignored.")
    }

    /// Warns of each type section among a cycle's own lines (a `#` heading's
    /// body before its first stage): those lines are no text of anything. A
    /// field's among an epic's are its fields (task 492).
    static func warnTypeSectionsInCycle(
        _ heading: TrackerWorkflowHeading, of kind: TrackerCycleKind, warn: Warn
    ) {
        for chunk in heading.chunks where !(kind == .epic && chunk.field) {
            if let opened = chunk.typed {
                let issue = chunk.field ? strayField(line: opened.line) : typeSectionInCycle(line: opened.line)
                warn(opened.line, issue.message)
            }
        }
    }

    /// The tag of a stage's section of additions to a reviewer's brief.
    static let briefTag = "brief"
    /// The tag of a stage's section of additions to a judge's brief (task
    /// 389).
    static let judgeTag = "judge"
    /// The tag of a stage's section of who reviews and who judges (task 390).
    static let agentsTag = "agents"
    static let additionTags: Set<String> = [briefTag, judgeTag, agentsTag]

    /// A section's own text and the texts of its type sections by task type
    /// (task 104), each joined, several of one type by an empty line. Type
    /// sections count only where `typed` (a stage of the task cycle);
    /// elsewhere, and with no type it knows, a section warns and its lines
    /// stay in the text where they stand.
    static func texts(_ heading: TrackerWorkflowHeading, typed: Bool, warn: Warn)
        -> (text: String, types: [TrackerTaskType: String], brief: String, judge: String, agents: ReviewAgents)
    {
        var own: [String] = []
        var parts: [TrackerTaskType: [String]] = [:]
        var additions: [String: [String]] = [:]
        var agents = ReviewAgents()
        for chunk in heading.chunks {
            guard let opened = chunk.typed else {
                own += chunk.lines
                continue
            }
            // A field is declared in a type's own file alone (task 425).
            if chunk.field {
                warn(opened.line, strayField(line: opened.line).message)
                own += chunk.lines
                continue
            }
            guard typed else {
                warn(opened.line, strayTypeSection(line: opened.line).message)
                own += chunk.lines
                continue
            }
            // The additions to a reviewer's brief (task 388) or a judge's
            // (task 389): a section of their own, whatever other tag it has.
            if let addition = opened.tags.first(where: { additionTags.contains($0.key) })?.key {
                for tag in opened.tags where tag.key != addition {
                    warn(opened.line, "Unknown tag \"\(tag.key)\" is ignored.")
                }
                let text = TrackerWorkflowScan.joined(Array(chunk.lines.dropFirst()))
                if addition == agentsTag {
                    agents = agents.under(ReviewAgents.parse(text) { warn(opened.line, $0) })
                    continue
                }
                if !text.isEmpty { additions[addition, default: []].append(text) }
                continue
            }
            var types: [TrackerTaskType] = []
            for tag in opened.tags {
                if tag.key == "type" {
                    types += taskTypes(tag.value, tag: "type", line: opened.line, warn: warn)
                } else {
                    warn(opened.line, "Unknown tag \"\(tag.key)\" is ignored.")
                }
            }
            guard !types.isEmpty else {
                own += chunk.lines
                continue
            }
            let text = TrackerWorkflowScan.joined(Array(chunk.lines.dropFirst()))
            for type in Set(types) where !text.isEmpty { parts[type, default: []].append(text) }
        }
        return (
            TrackerWorkflowScan.joined(own),
            parts.mapValues { $0.joined(separator: "\n\n") },
            (additions[briefTag] ?? []).joined(separator: "\n\n"),
            (additions[judgeTag] ?? []).joined(separator: "\n\n"),
            agents
        )
    }

    /// Reads the tags of a section. `extra` sees each tag first and says
    /// whether it took it; the rest that are not known warn.
    static func sectionTags(
        _ heading: TrackerWorkflowHeading, warn: Warn,
        extra: ((key: String, value: String?)) -> Bool = { _ in false }
    ) -> SectionTags {
        var result = SectionTags()
        for tag in heading.tags {
            if extra(tag) { continue }
            switch tag.key {
            case "gate":
                result.gate = true
                switch tag.value {
                case nil: result.fullGate = true
                case "entered": result.entered = true
                case let value?:
                    // Stricter, not looser: a gate it is, whatever else the
                    // heading says (task 121's review).
                    result.fullGate = true
                    warn(
                        heading.line,
                        "The gate tag takes no value or entered; \"\(value)\" is read as a gate.")
                }
            case "optional": result.optional = true
            case "except":
                let types = taskTypes(tag.value, tag: "except", line: heading.line, warn: warn)
                result.except = (result.except ?? []).union(types)
            case "id": result.id = tag.value ?? ""
            case "rounds":
                if let tagged = rounds(tag.value, line: heading.line, warn: warn) {
                    result.rounds = tagged
                }
            case "limit":
                if let tagged = limit(tag.value, line: heading.line, warn: warn) {
                    result.limit = tagged
                }
            case "findings":
                if tag.value != nil {
                    warn(heading.line, "The findings tag takes no value; it is read as findings.")
                }
                result.findings = true
            case "accept": result.accept = accept(tag.value, line: heading.line, warn: warn)
            case "on":
                result.isEvent = true
                result.event = tag.value.flatMap(TrackerEvent.init(rawValue:))
            default: warn(heading.line, "Unknown tag \"\(tag.key)\" is ignored.")
            }
        }
        return result
    }

    /// The event of an event section, or nil with a warning when it names
    /// none; stage tags on it warn and are ignored.
    static func event(_ tags: SectionTags, line: Int, warn: Warn) -> TrackerEvent? {
        if tags.gate || tags.optional || tags.id != nil || tags.except != nil || tags.limits
            || tags.accept != nil
        {
            warn(line, "Stage tags on an event section are ignored.")
        }
        guard let event = tags.event else {
            warn(line, "The event must be returned, done or dropped; skipped.")
            return nil
        }
        return event
    }

    static func eventTwice(_ event: TrackerEvent, line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(
            line: line, message: "The event \(event.rawValue) is described twice in a cycle.")
    }

    static func nameIssue(_ heading: TrackerWorkflowHeading) -> TrackerWorkflowIssue? {
        // A `<!--` a written file escapes counts as shown (task 169's review).
        let shown = heading.name.replacingOccurrences(of: "<!\\--", with: "<!--")
        guard shown.count > TrackerWorkflow.longestName else { return nil }
        return TrackerWorkflowIssue(
            line: heading.line,
            message: "A stage name is longer than \(TrackerWorkflow.longestName) characters.")
    }

    /// Why a stage key is no good: empty or not of the allowed characters.
    static func keyIssue(_ key: String, line: Int) -> TrackerWorkflowIssue? {
        if key.isEmpty {
            return TrackerWorkflowIssue(
                line: line, message: "The stage has no id and its name gives none.")
        }
        guard TrackerWorkflow.isValidID(key) else {
            return TrackerWorkflowIssue(
                line: line,
                message:
                    "The stage id must be 1 to \(TrackerWorkflow.longestID) characters of a-z, 0-9 and -, starting with a letter or a digit."
            )
        }
        return nil
    }

    static func duplicateID(_ id: String, line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(line: line, message: "Two stages of a cycle have the id \(id).")
    }

    static func tooManyStages(line: Int) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(
            line: line,
            message: "A cycle has more than \(TrackerWorkflow.maximumStages) stages.")
    }
}

// MARK: - Parser

private struct Parser {
    private let preamble: [String]
    private let headings: [TrackerWorkflowHeading]
    private let mark: TrackerWorkflowMark?
    private var warnings: [TrackerWorkflowIssue]
    /// The task cycle of a type's own file: no epic cycle is missed.
    private let typeCycle: Bool

    init(_ scan: TrackerWorkflowScan, typeCycle: Bool = false) {
        preamble = scan.preamble
        headings = scan.headings
        mark = scan.mark
        warnings = scan.warnings
        self.typeCycle = typeCycle
    }

    private mutating func warn(_ line: Int, _ message: String) {
        warnings.append(TrackerWorkflowIssue(line: line, message: message))
    }

    private func fail(_ line: Int, _ message: String)
        -> Result<TrackerWorkflow, TrackerWorkflowIssue>
    {
        .failure(TrackerWorkflowIssue(line: line, message: message))
    }

    /// The cycle being collected while its sections go by.
    private struct Draft {
        let kind: TrackerCycleKind
        let line: Int
        var stages: [TrackerStage] = []
        var events: [TrackerEvent: String] = [:]

        func stage(_ id: String) -> TrackerStage? { stages.first { $0.id == id } }
    }

    mutating func run() -> Result<TrackerWorkflow, TrackerWorkflowIssue> {
        var version: Int?
        if case .version(let number)? = mark { version = number }
        let firstThing = TrackerWorkflowScan.joined(preamble)

        var cycles: [TrackerCycleKind: TrackerCycle] = [:]
        // The cycles described, a task's of no stages too (task 424).
        var described: Set<TrackerCycleKind> = []
        var releases: TrackerReleases?
        var offered: [TrackerTypeKey]?
        var taskLook: TrackerTypeHeader?
        var sessions: TrackerSessionNaming?
        var repositories: TrackerRepositories?
        var epicFields: [TrackerTypeField] = []
        var noTask: TrackerNoTask?
        var draft: Draft?
        var skipping = false
        var inNoTask = false

        func finish(_ draft: Draft) -> Result<Void, TrackerWorkflowIssue> {
            if let issue = TrackerCycle.problem(
                draft.kind, stages: draft.stages, line: draft.line)
            {
                return .failure(issue)
            }
            return .success(())
        }

        func store(_ draft: Draft) {
            cycles[draft.kind] = TrackerCycle(stages: draft.stages, events: draft.events)
        }

        /// A task cycle of no stages and no events whose heading lists the
        /// types: each of them has a file of its own, and the file no task
        /// cycle (task 424). Events want stages to stand by.
        func listsTypesAlone(_ draft: Draft) -> Bool {
            draft.kind == .task && offered != nil && draft.stages.isEmpty && draft.events.isEmpty
        }

        func close(_ draft: Draft) -> Result<Void, TrackerWorkflowIssue> {
            if listsTypesAlone(draft) { return .success(()) }
            if case .failure(let issue) = finish(draft) { return .failure(issue) }
            store(draft)
            return .success(())
        }

        for heading in headings {
            if heading.level == 1 {
                if let done = draft {
                    if case .failure(let issue) = close(done) { return .failure(issue) }
                    draft = nil
                }
                skipping = false
                inNoTask = false
                if TrackerNoTask.isHeading(heading) {
                    skipping = true
                    inNoTask = true
                    if noTask == nil {
                        noTask = TrackerNoTask.read(heading, warn: { warn($0, $1) })
                    } else {
                        warn(heading.line, TrackerNoTask.describedTwice)
                    }
                    continue
                }
                if TrackerSessionNaming.isHeading(heading) {
                    skipping = true
                    if sessions == nil {
                        sessions = TrackerSessionNaming.read(heading, warn: { warn($0, $1) })
                    } else {
                        warn(heading.line, TrackerSessionNaming.describedTwice)
                    }
                    continue
                }
                if TrackerRepositories.isHeading(heading) {
                    skipping = true
                    if repositories == nil {
                        repositories = TrackerRepositories.read(heading, warn: { warn($0, $1) })
                    } else {
                        warn(heading.line, TrackerRepositories.describedTwice)
                    }
                    continue
                }
                guard let named = TrackerWorkflowReading.cycle(heading, warn: { warn($0, $1) })
                else {
                    skipping = true
                    continue
                }
                let kind = named.kind
                if !described.insert(kind).inserted {
                    return fail(heading.line, TrackerWorkflowReading.describedTwice(kind))
                }
                if let mode = named.releases { releases = mode }
                if kind == .task {
                    offered = named.offered
                    taskLook = named.look
                }
                draft = Draft(kind: kind, line: heading.line)
                // A cycle's own lines are no text of anything; a type
                // section among them still warns.
                TrackerWorkflowReading.warnTypeSectionsInCycle(heading, of: kind, warn: { warn($0, $1) })
                if kind == .epic {
                    let declared = TrackerTypeField.declared(in: heading.chunks, warn: { warn($0, $1) })
                    epicFields = TrackerTypeField.limited(
                        TrackerTypeField.composed(
                            base: [], own: declared.own, drops: declared.drops, warn: { warn($0, $1) }),
                        of: "An epic", warn: { warn($0.line, $1) })
                }
                continue
            }

            guard !skipping, var current = draft else {
                if inNoTask { warn(heading.line, TrackerNoTask.unread(heading)) }
                if !skipping { TrackerWorkflowReading.warnBeforeCycles(heading, warn: { warn($0, $1) }) }
                continue
            }
            let tags = TrackerWorkflowReading.sectionTags(heading, warn: { warn($0, $1) })
            let typed = current.kind == .task && !tags.isEvent
            if tags.except != nil, current.kind != .task, !tags.isEvent {
                warn(heading.line, "except is read in the task cycle alone; ignored.")
            }
            if tags.limits, current.kind != .task, !tags.isEvent {
                warn(heading.line, TrackerWorkflowReading.limitsOutsideTasks)
            }
            let texts = TrackerWorkflowReading.texts(heading, typed: typed, warn: { warn($0, $1) })
            let text = texts.text
            if tags.isEvent {
                guard
                    let event = TrackerWorkflowReading.event(
                        tags, line: heading.line, warn: { warn($0, $1) })
                else { continue }
                if current.events[event] != nil {
                    return .failure(TrackerWorkflowReading.eventTwice(event, line: heading.line))
                }
                current.events[event] = text
                draft = current
                continue
            }

            if let issue = TrackerWorkflowReading.nameIssue(heading) { return .failure(issue) }
            let key = tags.id ?? TrackerSlug.make(heading.name)
            if let issue = TrackerWorkflowReading.keyIssue(key, line: heading.line) {
                return .failure(issue)
            }
            if current.stage(key) != nil {
                return .failure(TrackerWorkflowReading.duplicateID(key, line: heading.line))
            }
            if current.stages.count == TrackerWorkflow.maximumStages {
                return .failure(TrackerWorkflowReading.tooManyStages(line: heading.line))
            }
            current.stages.append(
                TrackerStage(
                    id: key, name: heading.name, gate: tags.gate, optional: tags.optional,
                    gateOnEntry: tags.gateOnEntry,
                    text: text, line: heading.line,
                    except: typed ? tags.except ?? [] : [], typeTexts: texts.types,
                    limits: typed
                        ? TrackerStageLimit.none.over(
                            rounds: tags.rounds, limit: tags.limit, findings: tags.findings)
                        : .none,
                    acceptName: TrackerWorkflowReading.accept(
                        tags.accept, gate: tags.gate, line: heading.line, warn: { warn($0, $1) }),
                    brief: texts.brief, judge: texts.judge, agents: texts.agents))
            draft = current
        }
        if let done = draft {
            if case .failure(let issue) = close(done) { return .failure(issue) }
        }

        guard cycles[.task] != nil || offered != nil else {
            return fail(1, "The file has no task cycle.")
        }
        if cycles[.epic] == nil, !typeCycle {
            warn(1, "The file has no epic cycle; epics go without stages.")
        }
        // Before the warnings are handed over: it may add one.
        let told = noTask?.whole(warn: { warn($0, $1) }) ?? nil
        return .success(
            TrackerWorkflow(
                version: version, firstThing: firstThing, cycles: cycles,
                releases: cycles[.release] == nil ? .none : (releases ?? .accumulate),
                warnings: warnings, offered: offered, taskLook: taskLook, sessions: sessions,
                repositories: repositories, epicFields: epicFields, noTask: told))
    }
}
