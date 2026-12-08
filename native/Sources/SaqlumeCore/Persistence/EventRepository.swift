import Foundation

struct EventRepository: Sendable {
    private let connection: SQLiteConnection
    private let clock: @Sendable () -> Date

    init(
        connection: SQLiteConnection,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.connection = connection
        self.clock = clock
    }

    /// Recent incidents, newest first.
    ///
    /// A page of its own rather than a share of the history answer: thirty days
    /// of incidents are hundreds of rows, while thirty days of measurements are
    /// tens of thousands, and a page that mixes them is all measurements.
    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident] {
        let rows = try await connection.rows(
            """
            SELECT id, rule_id, severity, status, message, opened_at, opened_message,
                   held_since, closed_at, measurements, opened_measurements, reason,
                   opened_reason
            FROM incidents
            WHERE opened_at >= ? AND opened_at <= ?
            ORDER BY opened_at DESC, id DESC
            LIMIT ?
            """,
            parameters: [
                .double(from.timeIntervalSince1970),
                .double(to.timeIntervalSince1970),
                .int(Int64(min(max(limit, 1), 1_000))),
            ]
        )
        return try rows.map { row in
            Incident(
                id: try row.requiredText("id"),
                ruleID: try row.requiredText("rule_id"),
                severity: try row.requiredText("severity"),
                status: try row.requiredText("status"),
                message: try row.requiredText("message"),
                openedAt: Date(timeIntervalSince1970: try row.requiredDouble("opened_at")),
                openedMessage: try row.requiredText("opened_message"),
                // Absent on every row written before the column existed, and the
                // card falls back to the opening for those.
                heldSince: try row.optionalDouble("held_since")
                    .map(Date.init(timeIntervalSince1970:)),
                closedAt: try row.optionalDouble("closed_at").map(Date.init(timeIntervalSince1970:)),
                measurements: Self.measurements(try row.requiredText("measurements")),
                openedMeasurements: Self.measurements(try row.requiredText("opened_measurements")),
                reason: Self.reason(try row.optionalText("reason")),
                openedReason: Self.reason(try row.optionalText("opened_reason"))
            )
        }
    }

    func upsert(incident: Incident) async throws {
        let statement = Self.incidentUpsertStatement(incident, closedAt: clock())
        try await connection.execute(statement.sql, parameters: statement.parameters)
    }

    func commit(
        incident: Incident,
        transition: RuleTransition
    ) async throws {
        // The incident is written whatever happens: it is local, and the panel
        // and the history lose nothing when a notification is not worth sending.
        // Only the queue for the owner's phone is conditional — see
        // `RuleAnnouncement`.
        var statements = [Self.incidentUpsertStatement(incident, closedAt: clock())]
        if transition.isAnnounced {
            statements.append(SQLiteStatement(
                """
                INSERT INTO rule_transition_outbox (
                    stable_id, kind, incident_id, rule_id, target_identity,
                    severity, message, occurred_at, opened_at, held_since,
                    cooldown, measurements, reason
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(stable_id) DO NOTHING
                """,
                parameters: [
                    .text(transition.stableID),
                    .text(transition.kind.rawValue),
                    .text(transition.incidentID),
                    .text(transition.ruleID),
                    .text(transition.targetIdentity),
                    .text(transition.severity.rawValue),
                    .text(transition.message),
                    .double(transition.occurredAt.timeIntervalSince1970),
                    .double(transition.openedAt.timeIntervalSince1970),
                    // Read by delivery: the all-clear counts from here, not from
                    // the opening, and every notification is sent from the row
                    // rather than from the transition in hand.
                    transition.heldSince.map { .double($0.timeIntervalSince1970) } ?? .null,
                    .double(transition.cooldown),
                    // Stored so a transition read back is the transition that was
                    // written. Nothing in delivery reads it.
                    .text(Self.json(transition.measurements)),
                    // Read by delivery, unlike the measurements beside it: a queue
                    // survives exactly what interrupts sending, so a notification
                    // reloaded here is the common case rather than the rare one,
                    // and without the reason it could only be phrased in English.
                    Self.json(transition.reason),
                ]
            ))
        }
        try await connection.executeTransaction(statements)
    }

    func loadRuleTransitions(limit: Int) async throws -> [RuleTransition] {
        let rows = try await connection.rows(
            """
            SELECT kind, incident_id, rule_id, target_identity, severity,
                   message, occurred_at, opened_at, held_since, cooldown,
                   measurements, reason
            FROM rule_transition_outbox
            ORDER BY sequence
            LIMIT ?
            """,
            parameters: [.int(Int64(min(max(limit, 1), 256)))]
        )
        return try rows.map { row in
            guard let kind = RuleTransitionKind(rawValue: try row.requiredText("kind")),
                  let severity = RuleSeverity(rawValue: try row.requiredText("severity")) else {
                throw SQLiteConnectionError.stepFailed(
                    code: -1,
                    message: "Invalid rule transition outbox row"
                )
            }
            return RuleTransition(
                kind: kind,
                incidentID: try row.requiredText("incident_id"),
                ruleID: try row.requiredText("rule_id"),
                targetIdentity: try row.requiredText("target_identity"),
                severity: severity,
                message: try row.requiredText("message"),
                occurredAt: Date(timeIntervalSince1970: try row.requiredDouble("occurred_at")),
                openedAt: Date(timeIntervalSince1970: try row.requiredDouble("opened_at")),
                // Absent on every row written before the column existed, and the
                // caller falls back to the opening for those.
                heldSince: try row.optionalDouble("held_since")
                    .map { Date(timeIntervalSince1970: $0) },
                cooldown: try row.requiredDouble("cooldown"),
                measurements: Self.measurements(try row.requiredText("measurements")),
                reason: Self.reason(try row.optionalText("reason"))
            )
        }
    }

    func acknowledgeRuleTransition(stableID: String) async throws {
        try await connection.execute(
            "DELETE FROM rule_transition_outbox WHERE stable_id = ?",
            parameters: [.text(stableID)]
        )
    }

    /// Facts travel as JSON because a list is a list: a column each would fix how
    /// many measurements a rule may ever take.
    private static func json(_ measurements: [RuleMeasurement]) -> String {
        guard let data = try? JSONEncoder().encode(measurements) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A blob this build cannot read is no facts rather than no incident: the
    /// sentence is still there, and refusing the whole row would lose it too.
    private static func measurements(_ json: String) -> [RuleMeasurement] {
        (try? JSONDecoder().decode([RuleMeasurement].self, from: Data(json.utf8))) ?? []
    }

    /// `NULL` rather than an empty object for a transition or an incident that has
    /// no reason: absent is what it is, and the reader has to tell that apart from
    /// a reason that says nothing.
    private static func json(_ reason: RuleReason?) -> SQLiteValue {
        guard let reason, let data = try? JSONEncoder().encode(reason) else { return .null }
        return .text(String(decoding: data, as: UTF8.self))
    }

    /// Read the same way the facts beside it are: a blob this build cannot read is
    /// no reason rather than no row.
    private static func reason(_ json: String?) -> RuleReason? {
        guard let json else { return nil }
        return try? JSONDecoder().decode(RuleReason.self, from: Data(json.utf8))
    }

    private static func incidentUpsertStatement(
        _ incident: Incident,
        closedAt date: Date
    ) -> SQLiteStatement {
        let closedAt: SQLiteValue = Self.closedStatuses.contains(incident.status.lowercased())
            ? .double(date.timeIntervalSince1970)
            : .null
        return SQLiteStatement(
            """
            INSERT INTO incidents (
                id, rule_id, severity, status, message, opened_at, closed_at,
                opened_message, measurements, opened_measurements, reason,
                opened_reason, held_since
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                rule_id = excluded.rule_id,
                severity = excluded.severity,
                status = excluded.status,
                message = excluded.message,
                reason = excluded.reason,
                -- Rewritten exactly when the moment of opening changes, and not
                -- otherwise. An identifier is the rule and its target, so it is the
                -- same string every time that rule fires and the row is inserted
                -- once and updated forever: "written on insert only" meant "written
                -- for the first incident this rule ever had". `opened_at` is
                -- constant for the life of one incident and moves when a new one
                -- opens, which makes it the one thing that tells them apart.
                measurements = excluded.measurements,
                opened_message = CASE
                    WHEN incidents.opened_at IS excluded.opened_at
                    THEN incidents.opened_message
                    ELSE excluded.opened_message
                END,
                -- The opening facts follow the opening sentence exactly: rewritten
                -- when the moment of opening moves, and never otherwise.
                opened_measurements = CASE
                    WHEN incidents.opened_at IS excluded.opened_at
                    THEN incidents.opened_measurements
                    ELSE excluded.opened_measurements
                END,
                -- And the opening reason follows the opening facts, for the same
                -- reason: it belongs to the moment of opening, not to the latest
                -- reading.
                opened_reason = CASE
                    WHEN incidents.opened_at IS excluded.opened_at
                    THEN incidents.opened_reason
                    ELSE excluded.opened_reason
                END,
                -- The beginning of the trouble belongs to the streak, and the
                -- streak is what one incident is: every transition of it carries
                -- the same moment. A row that has one keeps it when a later
                -- build sends none, so a helper downgraded mid-incident does not
                -- shorten what the card says.
                held_since = COALESCE(excluded.held_since, incidents.held_since),
                opened_at = excluded.opened_at,
                closed_at = CASE
                    WHEN excluded.closed_at IS NULL THEN NULL
                    ELSE COALESCE(incidents.closed_at, excluded.closed_at)
                END
            """,
            parameters: [
                .text(incident.id),
                .text(incident.ruleID),
                .text(incident.severity),
                .text(incident.status),
                .text(incident.message),
                .double(incident.openedAt.timeIntervalSince1970),
                closedAt,
                .text(incident.openedMessage),
                .text(Self.json(incident.measurements)),
                .text(Self.json(incident.openedMeasurements)),
                Self.json(incident.reason),
                Self.json(incident.openedReason),
                incident.heldSince.map { .double($0.timeIntervalSince1970) } ?? .null,
            ]
        )
    }

    func append(event: ImportantEvent) async throws {
        try await connection.execute(
            "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
            parameters: [
                .text(event.id),
                .text(event.type),
                .double(event.occurredAt.timeIntervalSince1970),
            ]
        )
    }

    /// Which statuses mean the row is finished. Read from the vocabulary rather
    /// than listed again: this set held `closed` and `resolved` for as long as it
    /// existed, and nothing has ever written either of them.
    private static let closedStatuses: Set<String> = Set(
        IncidentStatus.allCases.filter(\.isClosed).map(\.rawValue)
    )
}
