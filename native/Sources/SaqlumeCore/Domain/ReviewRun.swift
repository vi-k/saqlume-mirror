import Foundation

/// Why an agent does not do this step of a review (task 390).
struct ReviewOut: Equatable, Sendable {
    enum Why: String, Sendable, CaseIterable {
        case notInstalled = "not_installed"
        /// Its account's limit is spent.
        case limit
        case login
        /// It did not answer in its time (`ReviewBook.patience`).
        case silent
        case crashed
        case badReport = "bad_report"

        /// Whether it is true of everything the vendor's program would do
        /// now, whichever the model.
        var ofVendor: Bool {
            switch self {
            case .notInstalled, .limit, .login: true
            case .silent, .crashed, .badReport: false
            }
        }
    }

    let agent: ReviewAgent
    let why: Why
    /// When the limit is back, if known.
    var until: Date? = nil
    /// What it said last, or what its report lacks: for the feed alone, the
    /// header does not keep it.
    var said: String? = nil

    /// How much of what it said goes into the feed.
    static let longestSaid = 300
}

/// A review the app runs, as a task's header keeps it in `review_run`:
/// `<id> <phase> stage=<stage> brief=<N> agent=<vendor>[:<model>:<effort>]
/// since=<when>` and what else there is to say. No key: nothing goes.
///
/// The reader passes over a word it does not know, and takes one with no
/// phase it knows for none.
struct ReviewRun: Equatable, Sendable {
    enum Phase: String, Sendable, CaseIterable {
        /// The reviewer's program goes.
        case reviewer
        /// The judge's.
        case judge
        /// Nobody is left to start (`until`: when it starts by itself).
        case waiting
        /// The owner stopped it.
        case stopped
        /// The result is written, and the session has not heard of it.
        case judged
    }

    /// What is done by an agent, and done again after a wait or a stop.
    enum Step: String, Sendable {
        case reviewer, judge
    }

    /// The id of the run going, its folder's name; a new one a program.
    var id: String
    var phase: Phase
    var step: Step
    var stage: String
    /// The reviewer's brief, and the judge's once given.
    var brief: Int
    var judgeBrief: Int? = nil
    /// Who goes; nil in a phase where nobody does.
    var agent: ReviewAgent? = nil
    /// Who reviewed, once the report lies in the task.
    var reviewer: ReviewAgent? = nil
    /// How many findings the reviewer's report lists, once it lies in the
    /// task: what the window says of the judge's step.
    var found: Int? = nil
    var since: Date
    /// When a waiting run starts by itself; nil for only by the owner.
    var until: Date? = nil
    /// The agent is at it a second time: the Mac cut it off.
    var again = false
    /// The session heard of the wait or the stop.
    var told = false
    /// The session was at rest and the words did not reach it for a while:
    /// the window calls the owner to it (task 632).
    var unheard = false
    /// Who does not do this step, and why.
    var out: [ReviewOut] = []

    /// Whether a program goes.
    var goes: Bool { phase == .reviewer || phase == .judge }

    /// Whether it goes on only by the owner's word or the limit's return:
    /// it waits for nobody to review, or the owner stopped it.
    var isHeld: Bool { phase == .waiting || phase == .stopped }

    /// Whether the session that holds the task waits for the review rather
    /// than for the owner: a program goes, or Saqlume is about to tell it
    /// what came of it and still can.
    var holdsSession: Bool { goes || (!told && !unheard) }
}

extension ReviewAgent {
    /// As a word of a header: `codex`, `claude:opus:high`, `codex::high`.
    /// With a model or an effort both colons stand, as a model's name may
    /// have one.
    var word: String {
        model == nil && effort == nil ? vendor.rawValue : "\(vendor.rawValue):\(model ?? ""):\(effort ?? "")"
    }

    init?(word: String) {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let vendor = AgentVendor(rawValue: parts[0]), Self.vendors.contains(vendor) else { return nil }
        let model = parts.count > 2 ? parts[1..<(parts.count - 1)].joined(separator: ":") : parts.dropFirst().first
        let effort = parts.count > 2 ? parts.last : nil
        self.init(
            vendor: vendor, model: model.flatMap { $0.isEmpty ? nil : $0 },
            effort: effort.flatMap { $0.isEmpty ? nil : $0 })
    }
}

extension ReviewRun {
    func written(zone: TimeZone) -> String {
        func stamp(_ date: Date) -> String { RoutineFormat.stamp(date, zone: zone) }
        var words = [id, phase.rawValue]
        if step != Self.step(of: phase) { words.append("step=\(step.rawValue)") }
        words += ["stage=\(stage)", "brief=\(brief)"]
        if let judgeBrief { words.append("judge=\(judgeBrief)") }
        if let agent { words.append("agent=\(agent.word)") }
        if let reviewer { words.append("by=\(reviewer.word)") }
        if let found { words.append("found=\(found)") }
        words.append("since=\(stamp(since))")
        if let until { words.append("until=\(stamp(until))") }
        if again { words.append("again=1") }
        if told { words.append("told=1") }
        if unheard { words.append("unheard=1") }
        if !out.isEmpty {
            words.append("out=" + out.map { out in
                ([out.agent.word, out.why.rawValue] + (out.until.map { [stamp($0)] } ?? [])).joined(separator: "|")
            }.joined(separator: ","))
        }
        return words.joined(separator: " ")
    }

    /// The step a phase that names none is of.
    private static func step(of phase: Phase) -> Step {
        switch phase {
        case .judge, .judged: .judge
        case .reviewer, .waiting, .stopped: .reviewer
        }
    }

    init?(written: String) {
        let words = written.split(separator: " ").map(String.init)
        guard words.count > 2, let phase = Phase(rawValue: words[1]) else { return nil }
        var said: [String: String] = [:]
        for word in words.dropFirst(2) {
            let sides = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if sides.count == 2 { said[String(sides[0])] = String(sides[1]) }
        }
        guard let stage = said["stage"], !stage.isEmpty, let brief = said["brief"].flatMap({ Int($0) }), brief > 0,
            let since = said["since"].flatMap(RoutineFormat.moment)
        else { return nil }
        self.init(
            id: words[0], phase: phase, step: said["step"].flatMap(Step.init(rawValue:)) ?? Self.step(of: phase),
            stage: stage, brief: brief, judgeBrief: said["judge"].flatMap { Int($0) },
            agent: said["agent"].flatMap(ReviewAgent.init(word:)),
            reviewer: said["by"].flatMap(ReviewAgent.init(word:)),
            found: said["found"].flatMap { Int($0) }.flatMap { $0 >= 0 ? $0 : nil }, since: since,
            until: said["until"].flatMap(RoutineFormat.moment), again: said["again"] == "1", told: said["told"] == "1",
            unheard: said["unheard"] == "1",
            out: (said["out"] ?? "").split(separator: ",").compactMap { item in
                let sides = item.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard sides.count > 1, let agent = ReviewAgent(word: sides[0]), let why = ReviewOut.Why(rawValue: sides[1])
                else { return nil }
                return ReviewOut(agent: agent, why: why, until: sides.count > 2 ? RoutineFormat.moment(sides[2]) : nil)
            })
    }
}

extension TrackerDocument {
    /// The review the app runs of the task (task 390).
    var reviewRun: ReviewRun? { nonEmpty("review_run").flatMap(ReviewRun.init(written:)) }

    mutating func setReviewRun(_ run: ReviewRun?, zone: TimeZone) {
        if let run {
            set("review_run", run.written(zone: zone))
        } else {
            header.removeAll { $0.key == "review_run" }
        }
    }
}

/// What the reviewer of a round is given of its task, as the answer of
/// `start_review` tells the session (task 575): it had put a change to another
/// repository into the task as files, and five rounds passed on work the
/// reviewer never saw.
struct ReviewerGets: Equatable, Sendable {
    /// A document accepted at a gate, given as it was accepted.
    struct Document: Equatable, Sendable {
        let stage: String
        let name: String
        /// The task's file is another now: the reviewer has the older text.
        let changed: Bool
    }

    /// The commit the reviewer's clone stands on; nil in a project outside
    /// git, whose folder is read as it is.
    let commit: String?
    /// The files of the task the stage's work is: a design's.
    let subject: [String]
    let accepted: [Document]

    /// In English, as all the tools say to an agent.
    var text: String {
        let work = commit.map { "a clone of commit \($0.prefix(12))" } ?? "the project's folder as it is"
        let files =
            subject + accepted.map {
                "\($0.name) as accepted at stage \($0.stage)"
                    + ($0.changed ? ", without what was changed in it since" : "")
            }
        return "The reviewer gets \(work), the task's request with the owner's words and answers, and "
            + (files.isEmpty
                ? "none of the files put into the task: "
                : "of the files put into the task only " + files.joined(separator: "; ") + ". No other reaches them: ")
            + "a change to another repository put there is not reviewed and needs a task of its own."
    }
}
