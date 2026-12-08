import Foundation

/// Processor consumption as a share of the whole machine: 100 means every core is
/// busy at once.
///
/// The wire format is unchanged — this encodes and decodes as the same bare number —
/// but the base of the normalisation now travels with the value. Three different
/// quantities used to share the name `cpuPercent`, and the boundary where they met
/// is where B1 lived: units of mach absolute time were read as nanoseconds, and the
/// threshold that decides whether an agent is working compared against an unlabelled
/// number.
struct MachineCPUShare: Codable, Equatable, Comparable, Sendable {
    let percent: Double

    init(percent: Double) {
        self.percent = percent
    }

    /// Fully busy cores are not a share of the machine until the core count is known,
    /// so the conversion demands it rather than assuming it.
    init(cores: CoreEquivalents, processorCount: Int) {
        percent = cores.cores / Double(max(processorCount, 1)) * 100
    }

    func cores(processorCount: Int) -> CoreEquivalents {
        CoreEquivalents(cores: percent / 100 * Double(max(processorCount, 1)))
    }

    var isFinite: Bool { percent.isFinite }

    static func < (lhs: MachineCPUShare, rhs: MachineCPUShare) -> Bool {
        lhs.percent < rhs.percent
    }

    static func + (lhs: MachineCPUShare, rhs: MachineCPUShare) -> MachineCPUShare {
        MachineCPUShare(percent: lhs.percent + rhs.percent)
    }

    init(from decoder: Decoder) throws {
        percent = try decoder.singleValueContainer().decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(percent)
    }
}

/// Processor consumption in fully busy cores: 1 means one core saturated, whatever
/// the machine has. A threshold like "half a core" is expressible here and nowhere
/// else.
struct CoreEquivalents: Codable, Equatable, Comparable, Sendable {
    let cores: Double

    init(cores: Double) {
        self.cores = cores
    }

    static func < (lhs: CoreEquivalents, rhs: CoreEquivalents) -> Bool {
        lhs.cores < rhs.cores
    }

    /// A bare number on the wire, like the share beside it: the name of the field
    /// says which of the two this is, and nesting an object around one Double
    /// would only make both sides unwrap it.
    init(from decoder: Decoder) throws {
        cores = try decoder.singleValueContainer().decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(cores)
    }
}
