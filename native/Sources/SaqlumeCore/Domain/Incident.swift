import Foundation

struct Incident: Codable, Equatable, Sendable {
    let id: String
    let ruleID: String
    let severity: String
    let status: String
    let message: String
    let openedAt: Date

    /// What the incident said when it opened, kept apart from what it says now.
    ///
    /// One upsert writes every observation, and it used to overwrite `message`
    /// each time — so the sentence that closed an incident destroyed the one that
    /// opened it, and a recovered incident always read as healthy beside a warning
    /// icon. Nothing updates this after the insert.
    let openedMessage: String

    /// When the trouble began: the first bad reading of the streak, which is
    /// earlier than the opening by the wait the rule makes — and, for a rule that
    /// reads a window, by the age of the oldest sample its number was built from.
    ///
    /// The same moment the transition carries and the all-clear counts from, held
    /// here so the card and the message about one incident name one stretch. `nil`
    /// on a row written before the column existed and on an answer from a helper
    /// that predates it; a reader falls back to the opening, which is what every
    /// reader did until now.
    let heldSince: Date?

    /// When it closed, or `nil` while it is still open.
    ///
    /// How long an incident held is the distance between two moments, and only the
    /// first was ever on the wire. Without this the panel can say how long ago an
    /// incident opened, which for a recovered one is a fact about today rather than
    /// about the incident.
    let closedAt: Date?

    /// What the latest observation measured, and what the one that opened this
    /// incident measured. Facts rather than a sentence, so the panel can show a
    /// measurement in the same units as the threshold it is judged against.
    ///
    /// Empty on an incident written before this existed, and on one from a helper
    /// that predates it. Both mean the same thing to a reader: there is only the
    /// sentence.
    let measurements: [RuleMeasurement]
    let openedMeasurements: [RuleMeasurement]

    /// Why the rule spoke, and why it spoke when this incident opened.
    ///
    /// What the sentence was built from, so a reader with another language can
    /// build his own out of the same reason and the same facts. `message` stays
    /// English and stays the record; this is what makes another language possible
    /// without keeping two copies of one piece of knowledge.
    ///
    /// Absent on an incident written before this existed, and it will stay absent:
    /// a reason cannot be recovered after the fact, and guessing it from the text
    /// would be lying. Such an incident has its sentence, which is what it always
    /// had.
    let reason: RuleReason?
    let openedReason: RuleReason?

    /// `openedMessage` defaults to `message` because that is what an incident
    /// opening actually means: the two are the same sentence until a later
    /// observation moves one of them. Only a reader that already holds the
    /// opening evidence — the database, or the live state — passes it explicitly.
    init(
        id: String,
        ruleID: String,
        severity: String,
        status: String,
        message: String,
        openedAt: Date,
        openedMessage: String? = nil,
        heldSince: Date? = nil,
        closedAt: Date? = nil,
        measurements: [RuleMeasurement] = [],
        openedMeasurements: [RuleMeasurement]? = nil,
        reason: RuleReason? = nil,
        openedReason: RuleReason? = nil
    ) {
        self.id = id
        self.ruleID = ruleID
        self.severity = severity
        self.status = status
        self.message = message
        self.openedAt = openedAt
        self.openedMessage = openedMessage ?? message
        self.heldSince = heldSince
        self.closedAt = closedAt
        self.measurements = measurements
        // Same reasoning as the opening sentence: an incident opening means the
        // two are one until a later observation moves the current one.
        self.openedMeasurements = openedMeasurements ?? measurements
        self.reason = reason
        self.openedReason = openedReason ?? reason
    }

    /// The incident a transition is about.
    ///
    /// One initialiser rather than the four hand-written copies it replaces. Each
    /// of those named the fields it remembered, and each forgot a different one:
    /// the row the coordinator stored had no reason, so schema 6 wrote NULL for
    /// every incident it ever saw, and the notification the owner was sent had no
    /// measurements, so «yes держит 1 ядро» reached his phone as
    /// «yes держит 0 ядер». Both were found on the live machine rather than by a
    /// case, because a case existed for each field and none for the copying. A
    /// field added to `Incident` is now carried here or nowhere.
    init(from transition: RuleTransition) {
        self.init(
            id: transition.incidentID,
            ruleID: transition.ruleID,
            severity: transition.severity.rawValue,
            status: (transition.kind == .recovered
                ? IncidentStatus.recovered
                : IncidentStatus.active).rawValue,
            message: transition.message,
            openedAt: transition.openedAt,
            heldSince: transition.heldSince,
            measurements: transition.measurements,
            // Empty is absent, not empty: a transition reloaded from the outbox
            // carries only what it measured now, because the outbox never stored
            // the opening evidence. Falling back to the current reading is what
            // an incident means by opening — the two are one until a later
            // observation moves the first of them.
            openedMeasurements: transition.openedMeasurements.isEmpty
                ? nil
                : transition.openedMeasurements,
            reason: transition.reason,
            openedReason: transition.openedReason ?? transition.reason
        )
    }

    /// The same incident, still remembering what it opened with.
    func remembering(
        openedMessage: String,
        openedMeasurements: [RuleMeasurement],
        openedReason: RuleReason?,
        /// When the trouble began, which belongs to the streak rather than to the
        /// observation in hand — so it is kept from the incident already held,
        /// beside the sentence and the facts it opened with.
        heldSince: Date?
    ) -> Incident {
        Incident(
            id: id,
            ruleID: ruleID,
            severity: severity,
            status: status,
            message: message,
            openedAt: openedAt,
            openedMessage: openedMessage,
            heldSince: heldSince ?? self.heldSince,
            closedAt: closedAt,
            measurements: measurements,
            openedMeasurements: openedMeasurements,
            reason: reason,
            openedReason: openedReason
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case ruleID = "ruleId"
        case severity
        case status
        case message
        case openedAt
        case openedMessage
        case heldSince
        case closedAt
        case measurements
        case openedMeasurements
        case reason
        case openedReason
    }

    /// A helper from before this field answers without it, and that is not an
    /// error: the incident then says it opened with what it says now, which is the
    /// same thing the migration concluded about rows written back then.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            ruleID: try container.decode(String.self, forKey: .ruleID),
            severity: try container.decode(String.self, forKey: .severity),
            status: try container.decode(String.self, forKey: .status),
            message: try container.decode(String.self, forKey: .message),
            openedAt: try container.decode(Date.self, forKey: .openedAt),
            openedMessage: try container.decodeIfPresent(String.self, forKey: .openedMessage),
            heldSince: try container.decodeIfPresent(Date.self, forKey: .heldSince),
            closedAt: try container.decodeIfPresent(Date.self, forKey: .closedAt),
            measurements: try container.decodeIfPresent(
                [RuleMeasurement].self,
                forKey: .measurements
            ) ?? [],
            openedMeasurements: try container.decodeIfPresent(
                [RuleMeasurement].self,
                forKey: .openedMeasurements
            ),
            reason: try container.decodeIfPresent(RuleReason.self, forKey: .reason),
            openedReason: try container.decodeIfPresent(RuleReason.self, forKey: .openedReason)
        )
    }
}

/// What a status says about an incident, drawn from a closed list rather than
/// spelled again at each place that asks.
///
/// The list is held to `protocol/fixtures/incident-statuses.json` from both
/// sides. `Incident.status` itself stays a `String`: a row written by a later
/// build carries its own word through this one unchanged rather than failing to
/// decode, which is the same tolerance the reasons beside it are read with.
enum IncidentStatus: String, CaseIterable, Sendable {
    /// The condition still holds.
    case active
    /// The rule saw the condition end.
    case recovered
    /// The run that owned this incident ended before the rule could close it.
    /// Whether the condition ended is not known and cannot be recovered after
    /// the fact: nobody was watching.
    case interrupted

    /// Whether a row carrying this status is finished. Everything that is not
    /// active is, and a case added later has to answer this to exist.
    var isClosed: Bool { self != .active }
}

/// One answer to `query_incidents`: the incidents themselves and nothing else,
/// newest first.
struct IncidentPage: Codable, Equatable, Sendable {
    let incidents: [Incident]

    init(incidents: [Incident]) {
        self.incidents = incidents
    }
}
