import Foundation

/// What a measurement is of.
///
/// A closed vocabulary rather than free text: the panel turns each of these into
/// a phrase, and a subject nobody has taught it to say has to be a compile error
/// there rather than a sentence with a raw token in it.
enum RuleMeasurementSubject: String, Codable, Equatable, Sendable, CaseIterable {
    case machineCPU
    case memoryPressure
    /// The three numbers the kernel weighed to call the pressure what it called
    /// it. A level on its own is an adjective, and the owner asked what the
    /// adjective meant — which is the same complaint that started the whole
    /// measurement work: `Opens at 1.0 GB` beside `Swap grew by 313851904 bytes`.
    case memoryUsed
    case memoryTotal
    case memoryCompressed
    case swapGrowth
    case thermalState
    case newProcesses
    case identicalDescendants
    case agentCPU
    /// One process inside an agent's tree, as against `agentCPU` for the whole tree.
    case descendantCPU
    /// How many copies of one program a session left burning, when the incident
    /// about them is about more than one (`DefaultRules.forgottenTogether`).
    case forgottenProcesses
    /// What those copies held together. Its own subject rather than a sum under
    /// `descendantCPU`, which the panel reads as «the process was using»: the
    /// mark it is judged against is still the one for a single process, and the
    /// sum is only what the owner is told.
    case forgottenProcessesCPU
    /// One process that belongs to no tree of ours, the machine's own daemons
    /// included. It reads the same as `descendantCPU` today and means something
    /// else: there is nobody whose session could explain this one.
    case processCPU
    case hookSilence
    case diskFree
    /// Pseudo-terminals taken, as a count and as a share of the limit — one
    /// subject in two units, the way `diskFree` is.
    case ptysInUse
    /// How many pseudo-terminals the machine can hand out at all.
    case ptyLimit
    /// How many the biggest holder holds. The holder's name is the reason's
    /// `program`, not a measurement: it is the subject of the sentence.
    case ptysHeld
    /// How many processes of that program hold them.
    case ptyHolderProcesses
    /// What is left in the battery, as the sleep decision reads it.
    case batteryCharge
    /// What is left of the budget the owner gave a shut lid.
    case lidHoldRemaining
    /// How long the machine spent asleep. A measurement rather than the reason's
    /// `minutes`, which the engine owns: that one is how long the condition has
    /// held, and this rule's condition held for no time at all — it reports
    /// something that had already finished by the time anyone looked.
    case sleepLength
    /// How long the helper stood still between two looks at the machine. A
    /// measurement for the reason `sleepLength` is one: the stretch was over
    /// before the cycle that saw it began.
    case helperStall
    /// How much of a limit of Claude or codex is used (task 446).
    case limitUsed
}

/// One quantity behind an observation, as a fact rather than a sentence.
///
/// The rule builds its own message out of these, which is the point: the owner
/// read `Opens at 1.0 GB` beside `Swap grew by 313851904 bytes` and had to divide
/// in his head to find out whether the two agreed. Sharing one number between the
/// sentence and the fact means they cannot drift, and giving the panel the fact
/// means it can render a measurement in the same units it renders a threshold.
struct RuleMeasurement: Codable, Equatable, Sendable {
    let subject: RuleMeasurementSubject
    let unit: RuleThresholdUnit
    /// Set for every unit but `state`.
    let number: Double?
    /// Set only for `state`.
    let state: String?

    init(subject: RuleMeasurementSubject, unit: RuleThresholdUnit, number: Double) {
        self.subject = subject
        self.unit = unit
        self.number = number
        state = nil
    }

    init(subject: RuleMeasurementSubject, state: String) {
        self.subject = subject
        unit = .state
        number = nil
        self.state = state
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subject = try container.decode(RuleMeasurementSubject.self, forKey: .subject)
        unit = try container.decode(RuleThresholdUnit.self, forKey: .unit)
        number = try container.decodeIfPresent(Double.self, forKey: .number)
        state = try container.decodeIfPresent(String.self, forKey: .state)
    }
}

extension RuleMeasurement {
    /// The value as the rule's own sentence says it.
    ///
    /// The sentence is built from this, so the number the owner reads and the
    /// number the panel is handed are the same one. Byte counts read the way the
    /// panel writes them — the whole complaint that started this was a threshold
    /// shown as `1.0 GB` beside evidence shown as `313851904 bytes`.
    var text: String { text(in: .en) }

    /// The same value with the language's own separator and its own names for the
    /// binary prefixes. How many digits a unit gets does not move with the
    /// language: that is a property of the quantity, and a reading shown one way
    /// in the panel and another in a notification would be two readings.
    ///
    /// Percentages are whole numbers. The tenth was noise in every sentence that
    /// quoted one — nothing is decided differently by 45% than by 45.2%, and the
    /// digit only lengthened a line read on a phone.
    func text(in language: AppLanguage.Resolved) -> String {
        if unit == .state { return state ?? "unknown" }
        guard let number else { return "unknown" }
        switch unit {
        case .bytes:
            return Self.bytes(number, in: language)
        case .percentOfMachine, .percentOfDisk, .percentOfCharge, .percentOfPtyPool, .percentOfLimit:
            return Self.decimals(number, digits: 0, in: language) + "%"
        case .cores:
            // A share of one core, the way `top` and Activity Monitor say what a
            // process is holding — and the way the panel now lists it. Cores read
            // naturally in a threshold and badly in a sentence beside every other
            // tool on the machine: the owner compared «0.45 cores» with `top`'s
            // 45% and had to divide by hand to see they agreed.
            return Self.decimals(number * 100, digits: 0, in: language) + "%"
        case .seconds, .count:
            return String(format: "%.0f", number)
        case .state:
            return state ?? "unknown"
        }
    }

    private static func decimals(
        _ value: Double,
        digits: Int,
        in language: AppLanguage.Resolved
    ) -> String {
        let text = String(format: "%.\(digits)f", value)
        switch language {
        case .en: return text
        case .ru: return text.replacingOccurrences(of: ".", with: ",")
        }
    }

    /// Mirrors the panel's own byte formatter, down to calling 1024 bytes a
    /// kilobyte. Being consistent with the rest of the interface matters more here
    /// than being right about the prefix.
    private static func bytes(_ value: Double, in language: AppLanguage.Resolved) -> String {
        let units: [String]
        switch language {
        case .en: units = ["B", "KB", "MB", "GB", "TB"]
        case .ru: units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        }
        var value = value
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        let digits = value >= 100 || unit == 0 ? 0 : 1
        return decimals(value, digits: digits, in: language) + " " + units[unit]
    }
}
