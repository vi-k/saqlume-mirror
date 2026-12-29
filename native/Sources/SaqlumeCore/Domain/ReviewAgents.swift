import Foundation

/// An agent that reviews or judges (task 390): its vendor, and the model
/// and the effort it is started with; nil is what its program takes itself.
struct ReviewAgent: Equatable, Hashable, Sendable {
    var vendor: AgentVendor
    var model: String?
    var effort: String?

    init(vendor: AgentVendor, model: String? = nil, effort: String? = nil) {
        self.vendor = vendor
        self.model = model
        self.effort = effort
    }

    /// The vendors whose program can review unseen: `codex exec` and
    /// `claude -p`.
    static let vendors: [AgentVendor] = [.codex, .claude]

    /// As a line of the `{agents}` section names it: `codex gpt-6.3 high`,
    /// `-` for a model left to the program while an effort is named.
    var written: String {
        var words = [vendor.rawValue]
        if model != nil || effort != nil { words.append(model ?? "-") }
        if let effort { words.append(effort) }
        return words.joined(separator: " ")
    }

    /// The agent [text] names, or nil. The words go into a command line:
    /// nothing a shell reads, and nothing a program would take for an option.
    init?(written text: String) {
        let words = text.split { $0.isWhitespace }.map { String($0) }
        guard (1...3).contains(words.count), let vendor = AgentVendor(rawValue: words[0]),
            Self.vendors.contains(vendor)
        else { return nil }
        self.vendor = vendor
        if words.count > 1, words[1] != "-" {
            guard words[1].range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,59}$"#, options: .regularExpression) != nil
            else { return nil }
            model = words[1]
        }
        if words.count > 2 {
            guard words[2].range(of: #"^[a-z]{1,12}$"#, options: .regularExpression) != nil else { return nil }
            effort = words[2]
        }
    }
}

/// Who reviews the work and who judges the findings (task 390), as the
/// `### … {agents}` section of a stage says it, a line a key:
///
/// ```
/// reviewer: codex gpt-6.3-astra high, claude opus high
/// judge: claude opus high, codex
/// writes: ~/fvm, ~/.pub-cache
/// ```
///
/// Each is a list in its order: the first, then who stands in for it. A key
/// nil is one the section does not name, and the layer below answers.
/// `writes` are the folders beside its own clone an agent may write into,
/// for the tests it runs; only the owner's own file gives them
/// (`TrackerWorkflowSource`), a project's may have come with somebody
/// else's repository.
struct ReviewAgents: Equatable, Sendable {
    var reviewer: [ReviewAgent]?
    var judge: [ReviewAgent]?
    var writes: [String]?

    init(reviewer: [ReviewAgent]? = nil, judge: [ReviewAgent]? = nil, writes: [String]? = nil) {
        self.reviewer = reviewer
        self.judge = judge
        self.writes = writes
    }

    /// Who does with nothing named, good for anyone: codex on the model it
    /// takes itself, for the names of its models grow old.
    static let standard = ReviewAgents(
        reviewer: [ReviewAgent(vendor: .codex), ReviewAgent(vendor: .claude, model: "opus", effort: "high")],
        judge: [ReviewAgent(vendor: .claude, model: "opus", effort: "high"), ReviewAgent(vendor: .codex)])

    var isEmpty: Bool { self == ReviewAgents() }

    /// The reviewers in the order they are tried for the work of a session
    /// of [author]: those of another vendor first, then its own.
    func reviewers(author: AgentVendor?) -> [ReviewAgent] {
        let list = reviewer ?? Self.standard.reviewer ?? []
        guard let author else { return list }
        return list.filter { $0.vendor != author } + list.filter { $0.vendor == author }
    }

    /// The judges in the order they are tried.
    var judges: [ReviewAgent] { judge ?? Self.standard.judge ?? [] }

    /// This with [above] over it: a key it names stands in for this one's.
    func under(_ above: ReviewAgents) -> ReviewAgents {
        ReviewAgents(
            reviewer: above.reviewer ?? reviewer, judge: above.judge ?? judge, writes: above.writes ?? writes)
    }

    /// The section's lines.
    var text: String {
        var lines: [String] = []
        if let reviewer { lines.append("reviewer: " + reviewer.map(\.written).joined(separator: ", ")) }
        if let judge { lines.append("judge: " + judge.map(\.written).joined(separator: ", ")) }
        if let writes { lines.append("writes: " + writes.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    /// The most agents a line names, and folders.
    static let most = 10

    /// Reads a section's [text]. What does not read is left out with a
    /// warning, and a line with nothing left names nothing.
    static func parse(_ text: String, warn: (String) -> Void) -> ReviewAgents {
        var agents = ReviewAgents()
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            // The lines may stand in a code block.
            if line.isEmpty || line.hasPrefix("```") { continue }
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                warn("The agents section takes lines \"reviewer: …\", \"judge: …\" and \"writes: …\"; \"\(line)\" is ignored.")
                continue
            }
            let items = parts[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            func list() -> [ReviewAgent]? {
                let read = items.compactMap { item -> ReviewAgent? in
                    if let agent = ReviewAgent(written: item) { return agent }
                    warn("\"\(item)\" names no agent: codex or claude, then a model or -, then an effort; ignored.")
                    return nil
                }
                return read.isEmpty ? nil : Array(read.prefix(most))
            }
            switch parts[0].trimmingCharacters(in: .whitespaces).lowercased() {
            case "reviewer": agents.reviewer = list() ?? agents.reviewer
            case "judge": agents.judge = list() ?? agents.judge
            case "writes":
                let folders = items.filter { folder in
                    let whole = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
                    let reads = (whole.hasPrefix("/") && whole != "/" || whole.hasPrefix("~/") && whole != "~/")
                        && !folder.contains("\"")
                    if !reads {
                        warn("writes takes folders from / or ~/, and neither whole; \"\(folder)\" is ignored.")
                    }
                    return reads
                }
                if !folders.isEmpty { agents.writes = Array(folders.prefix(most)) }
            default:
                warn("The agents section has no key \"\(parts[0])\"; ignored.")
            }
        }
        return agents
    }
}

extension TrackerCycle {
    /// Who reviews and judges by this cycle: as its first stage with
    /// `findings` that says so says it, for every stage that has reviews,
    /// the design's too.
    var reviewAgents: ReviewAgents {
        stages.first { $0.limits.findings && !$0.agents.isEmpty }?.agents
            ?? stages.first { !$0.agents.isEmpty }?.agents ?? ReviewAgents()
    }
}

extension TrackerWorkflow {
    /// This workflow of a project's file with the folders the owner's own
    /// file [base] lets a reviewer write into, whatever the project's says:
    /// its file may have come with somebody else's repository, and would open
    /// the home folder to what runs there. One it names itself warns.
    func withWrites(of base: TrackerWorkflow) -> TrackerWorkflow {
        guard let cycle = cycles[.task] else { return self }
        let owned = cycle.withWrites(of: base.cycles[.task])
        var cycles = cycles
        cycles[.task] = owned.cycle
        return TrackerWorkflow(
            version: version, firstThing: firstThing, cycles: cycles, releases: releases,
            warnings: warnings + owned.warnings, offered: offered, taskLook: taskLook, sessions: sessions,
            repositories: repositories, epicFields: epicFields, noTask: noTask)
    }
}

extension TrackerCycle {
    /// This cycle of a project's file with the folders the same cycle of the
    /// owner's files below it, [base], lets a reviewer write into, and the
    /// warnings of the ones it names itself: `TrackerWorkflow.withWrites`
    /// for the cycle of any type (task 424), whose file may have come with
    /// somebody else's repository as well.
    func withWrites(of base: TrackerCycle?) -> (cycle: TrackerCycle, warnings: [TrackerWorkflowIssue]) {
        let owners = base?.reviewAgents.writes
        var warnings: [TrackerWorkflowIssue] = []
        var stages = stages
        for index in stages.indices {
            if let own = stages[index].agents.writes, own != owners {
                warnings.append(
                    TrackerWorkflowIssue(
                        line: stages[index].line,
                        message: "writes is read in the owner's own workflow alone; ignored."))
            }
            stages[index].agents.writes = nil
        }
        if let owners, let place = stages.firstIndex(where: { $0.limits.findings && !$0.agents.isEmpty })
            ?? stages.firstIndex(where: { !$0.agents.isEmpty }) ?? stages.firstIndex(where: \.limits.findings)
        {
            stages[place].agents.writes = owners
        }
        return (TrackerCycle(stages: stages, events: events, order: order), warnings)
    }
}
