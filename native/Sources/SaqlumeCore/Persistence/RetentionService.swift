import Foundation

struct RetentionResult: Equatable, Sendable {
    let hostSamplesDeleted: Int
    let agentSamplesDeleted: Int
    let eventsDeleted: Int
    let sessionsDeleted: Int
    let incidentsDeleted: Int

    init(
        hostSamplesDeleted: Int,
        agentSamplesDeleted: Int,
        eventsDeleted: Int,
        sessionsDeleted: Int,
        incidentsDeleted: Int
    ) {
        self.hostSamplesDeleted = hostSamplesDeleted
        self.agentSamplesDeleted = agentSamplesDeleted
        self.eventsDeleted = eventsDeleted
        self.sessionsDeleted = sessionsDeleted
        self.incidentsDeleted = incidentsDeleted
    }

    var totalDeleted: Int {
        hostSamplesDeleted + agentSamplesDeleted + eventsDeleted
            + sessionsDeleted + incidentsDeleted
    }
}

/// How long what the helper measured and noted is kept.
struct RetentionTerms: Equatable, Sendable {
    /// Of the computer's measurements.
    var samplesHours: Int
    var days: Int

    /// Of the sessions' measurements, many for each of the computer's: no
    /// chart goes back further with them than a day.
    var sessionSamplesHours: Int { min(samplesHours, 24) }

    static let standard = RetentionTerms()

    init(samplesHours: Int = 24, days: Int = 30) {
        self.samplesHours = samplesHours
        self.days = days
    }

    init(_ values: SettingValues) {
        self.init(samplesHours: values[.samplesHours], days: values[.historyDays])
    }
}

struct RetentionService: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func run(
        now: Date, keeping terms: RetentionTerms = .standard, batchSize: Int = 500
    ) async throws -> RetentionResult {
        var remaining = min(max(batchSize, 0), 500)
        guard remaining > 0 else {
            return RetentionResult(
                hostSamplesDeleted: 0,
                agentSamplesDeleted: 0,
                eventsDeleted: 0,
                sessionsDeleted: 0,
                incidentsDeleted: 0
            )
        }
        func cutoff(hours: Int) -> TimeInterval {
            now.addingTimeInterval(-TimeInterval(hours) * 60 * 60).timeIntervalSince1970
        }
        let durableCutoff = cutoff(hours: terms.days * 24)

        // The five deletions are one act of retention, and each budget depends on
        // what the previous one removed. Running them apart leaves the window trimmed
        // for some kinds of record and not for others whenever anything interrupts.
        let plan: [(sql: String, cutoff: TimeInterval)] = [
            (Self.deleteOldHostSamplesSQL, cutoff(hours: terms.samplesHours)),
            (Self.deleteOldAgentSamplesSQL, cutoff(hours: terms.sessionSamplesHours)),
            (Self.deleteOldEventsSQL, durableCutoff),
            (Self.deleteCompletedSessionsSQL, durableCutoff),
            (Self.deleteCompletedIncidentsSQL, durableCutoff),
        ]
        var budget = remaining
        let deleted = try await connection.withTransaction { transaction -> [Int] in
            var counts: [Int] = []
            for entry in plan {
                guard budget > 0 else {
                    counts.append(0)
                    continue
                }
                let performed = try transaction.executeReturningChanges(
                    entry.sql,
                    parameters: [.double(entry.cutoff), .int(Int64(budget))]
                )
                counts.append(performed)
                budget -= performed
            }
            return counts
        }
        let host = deleted[0]
        let agent = deleted[1]
        let events = deleted[2]
        let sessions = deleted[3]
        let incidents = deleted[4]

        return RetentionResult(
            hostSamplesDeleted: host,
            agentSamplesDeleted: agent,
            eventsDeleted: events,
            sessionsDeleted: sessions,
            incidentsDeleted: incidents
        )
    }

    private static let deleteOldHostSamplesSQL = """
        DELETE FROM host_samples
        WHERE id IN (
            SELECT id FROM host_samples
            WHERE captured_at < ?
            ORDER BY captured_at, id
            LIMIT ?
        )
        """

    private static let deleteOldAgentSamplesSQL = """
        DELETE FROM agent_samples
        WHERE id IN (
            SELECT id FROM agent_samples
            WHERE captured_at < ?
            ORDER BY captured_at, id
            LIMIT ?
        )
        """

    private static let deleteOldEventsSQL = """
        DELETE FROM events
        WHERE id IN (
            SELECT id FROM events
            WHERE occurred_at < ?
            ORDER BY occurred_at, id
            LIMIT ?
        )
        """

    private static let deleteCompletedSessionsSQL = """
        DELETE FROM sessions
        WHERE id IN (
            SELECT id FROM sessions
            WHERE ended_at < ? AND ended_at IS NOT NULL
              AND NOT EXISTS (
                  SELECT 1 FROM agent_samples
                  WHERE agent_samples.session_id = sessions.id
              )
            ORDER BY ended_at, id
            LIMIT ?
        )
        """

    private static let deleteCompletedIncidentsSQL = """
        DELETE FROM incidents
        WHERE id IN (
            SELECT id FROM incidents
            WHERE closed_at < ? AND closed_at IS NOT NULL
            ORDER BY closed_at, id
            LIMIT ?
        )
        """
}
