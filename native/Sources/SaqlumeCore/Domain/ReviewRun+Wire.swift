import Foundation

// The review the app runs as the window reads it with a task's item
// (`review_run`, task 390): an object, its times written as the header
// writes them, with their offset.

extension ReviewAgent: Codable {
    private enum CodingKeys: String, CodingKey { case vendor, model, effort }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            vendor: try container.decode(AgentVendor.self, forKey: .vendor),
            model: try container.decodeIfPresent(String.self, forKey: .model),
            effort: try container.decodeIfPresent(String.self, forKey: .effort))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(vendor, forKey: .vendor)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(effort, forKey: .effort)
    }
}

extension ReviewOut.Why: Codable {}

extension ReviewOut: Codable {
    private enum CodingKeys: String, CodingKey { case agent, why, until, said }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            agent: try container.decode(ReviewAgent.self, forKey: .agent),
            why: try container.decode(Why.self, forKey: .why),
            until: try ReviewRun.moment(container.decodeIfPresent(String.self, forKey: .until)),
            said: try container.decodeIfPresent(String.self, forKey: .said))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(agent, forKey: .agent)
        try container.encode(why, forKey: .why)
        try container.encodeIfPresent(until.map(ReviewRun.stamp), forKey: .until)
        try container.encodeIfPresent(said, forKey: .said)
    }
}

extension ReviewRun.Phase: Codable {}
extension ReviewRun.Step: Codable {}

extension ReviewRun: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, phase, step, stage, brief, judgeBrief, agent, reviewer, found, since, until, again, told, unheard, out
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let since = try Self.moment(container.decode(String.self, forKey: .since)) else {
            throw DecodingError.dataCorruptedError(forKey: .since, in: container, debugDescription: "no moment")
        }
        self.init(
            id: try container.decode(String.self, forKey: .id),
            phase: try container.decode(Phase.self, forKey: .phase),
            step: try container.decode(Step.self, forKey: .step),
            stage: try container.decode(String.self, forKey: .stage),
            brief: try container.decode(Int.self, forKey: .brief),
            judgeBrief: try container.decodeIfPresent(Int.self, forKey: .judgeBrief),
            agent: try container.decodeIfPresent(ReviewAgent.self, forKey: .agent),
            reviewer: try container.decodeIfPresent(ReviewAgent.self, forKey: .reviewer),
            found: try container.decodeIfPresent(Int.self, forKey: .found),
            since: since,
            until: try Self.moment(container.decodeIfPresent(String.self, forKey: .until)),
            again: try container.decodeIfPresent(Bool.self, forKey: .again) ?? false,
            told: try container.decodeIfPresent(Bool.self, forKey: .told) ?? false,
            unheard: try container.decodeIfPresent(Bool.self, forKey: .unheard) ?? false,
            out: try container.decodeIfPresent([ReviewOut].self, forKey: .out) ?? [])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(phase, forKey: .phase)
        try container.encode(step, forKey: .step)
        try container.encode(stage, forKey: .stage)
        try container.encode(brief, forKey: .brief)
        try container.encodeIfPresent(judgeBrief, forKey: .judgeBrief)
        try container.encodeIfPresent(agent, forKey: .agent)
        try container.encodeIfPresent(reviewer, forKey: .reviewer)
        try container.encodeIfPresent(found, forKey: .found)
        try container.encode(Self.stamp(since), forKey: .since)
        try container.encodeIfPresent(until.map(Self.stamp), forKey: .until)
        if again { try container.encode(true, forKey: .again) }
        if told { try container.encode(true, forKey: .told) }
        if unheard { try container.encode(true, forKey: .unheard) }
        if !out.isEmpty { try container.encode(out, forKey: .out) }
    }

    /// A moment as the wire writes it: the machine's zone, with its offset.
    static func stamp(_ date: Date) -> String { RoutineFormat.stamp(date, zone: .current) }

    static func moment(_ text: String?) throws -> Date? {
        guard let text else { return nil }
        guard let date = RoutineFormat.moment(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no moment: \(text)"))
        }
        return date
    }
}
