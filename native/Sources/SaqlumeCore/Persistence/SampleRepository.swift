import Foundation

enum PersistenceRepositoryError: Error, Equatable, LocalizedError, Sendable {
    case valueOutOfRange

    var errorDescription: String? {
        switch self {
        case .valueOutOfRange:
            "A monitoring value exceeds the supported database range."
        }
    }
}

struct SessionPersistenceRecord: Equatable, Sendable {
    let id: String
    let vendor: AgentVendor
    let state: AgentSessionState
    let cwdBasename: String
    let startedAt: Date
    let endedAt: Date?

    init(
        id: String,
        vendor: AgentVendor,
        state: AgentSessionState,
        cwdBasename: String,
        startedAt: Date,
        endedAt: Date?
    ) {
        self.id = id
        self.vendor = vendor
        self.state = state
        self.cwdBasename = cwdBasename
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    func merging(_ incoming: SessionPersistenceRecord) -> SessionPersistenceRecord {
        precondition(id == incoming.id, "Session records with different stable IDs cannot merge.")
        let endCandidates = [endedAt, incoming.endedAt].compactMap { $0 }
        let terminal = !endCandidates.isEmpty || state == .ended || incoming.state == .ended
        let authoritative = (endedAt != nil || state == .ended) ? self : incoming
        return SessionPersistenceRecord(
            id: id,
            vendor: authoritative.vendor,
            state: terminal ? .ended : incoming.state,
            cwdBasename: authoritative.cwdBasename,
            startedAt: min(startedAt, incoming.startedAt),
            endedAt: endCandidates.min()
        )
    }
}

struct SampleRepository: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func insert(host sample: HostSample) async throws {
        let statement = Self.hostInsertStatement(sample)
        try await connection.execute(statement.sql, parameters: statement.parameters)
    }

    func insert(agent sample: AgentSample) async throws {
        try await connection.executeTransaction(Self.agentInsertStatements(sample))
    }

    /// What the sampling cycle writes about a session it can see right now.
    ///
    /// A record without a closing time opens a row that carries one again, and this
    /// path is the only one allowed to do it. It speaks for this moment: the tracker
    /// built the record from a process it observed this cycle. What closes a session
    /// behind the daemon's back is a restart — the sweep at database open closes
    /// whatever the previous run left open — and a session the owner is still
    /// working in has to survive that, or the history of every long session he keeps
    /// ends in the second it began.
    func upsert(session: SessionPersistenceRecord) async throws {
        try await connection.execute(
            """
            INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                vendor = excluded.vendor,
                state = CASE
                    WHEN excluded.ended_at IS NULL THEN excluded.state ELSE 'ended'
                END,
                cwd_basename = excluded.cwd_basename,
                started_at = MIN(sessions.started_at, excluded.started_at),
                ended_at = CASE
                    WHEN excluded.ended_at IS NULL THEN NULL
                    WHEN sessions.ended_at IS NULL THEN excluded.ended_at
                    ELSE MIN(sessions.ended_at, excluded.ended_at)
                END
            """,
            parameters: Self.sessionParameters(session)
        )
    }

    /// What was buffered while the database was unavailable, laid down later.
    ///
    /// A closing time stays final here, unlike on the live path: these records speak
    /// for a moment already past. One captured while a session was alive says
    /// nothing about whether it still is, and laying it down after the session ended
    /// would raise the dead.
    func replay(sessions: [SessionPersistenceRecord]) async throws {
        try await connection.executeTransaction(sessions.map { session in
            SQLiteStatement(
                """
                INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    vendor = excluded.vendor,
                    state = CASE
                        WHEN sessions.ended_at IS NOT NULL OR excluded.ended_at IS NOT NULL
                        THEN 'ended' ELSE excluded.state
                    END,
                    cwd_basename = excluded.cwd_basename,
                    started_at = MIN(sessions.started_at, excluded.started_at),
                    ended_at = CASE
                        WHEN sessions.ended_at IS NULL THEN excluded.ended_at
                        WHEN excluded.ended_at IS NULL THEN sessions.ended_at
                        ELSE MIN(sessions.ended_at, excluded.ended_at)
                    END
                """,
                parameters: Self.sessionParameters(session)
            )
        })
    }

    func replay(
        hostSamples: [HostSample],
        agentSamples: [AgentSample]
    ) async throws {
        let agentStatements = try agentSamples.flatMap(Self.agentInsertStatements)
        let statements = hostSamples.map(Self.hostInsertStatement) + agentStatements
        try await connection.executeTransaction(statements)
    }

    private static func hostInsertStatement(_ sample: HostSample) -> SQLiteStatement {
        SQLiteStatement(
            """
            INSERT INTO host_samples (
                captured_at, cpu_percent, memory_used_bytes, memory_total_bytes,
                memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                thermal_state, disk_free_bytes, disk_free_percent, user_process_count,
                lid_held, lid_closed, lid_display_state, has_name_service
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            parameters: [
                .double(sample.capturedAt.timeIntervalSince1970),
                .double(sample.cpuPercent.percent),
                .int(Int64(sample.memoryUsedBytes)),
                .int(Int64(sample.memoryTotalBytes)),
                .int(Int64(sample.memoryCompressedBytes)),
                .text(sample.memoryPressure.rawValue),
                .int(Int64(sample.swapDeltaBytes)),
                .text(sample.thermalState.rawValue),
                .int(Int64(sample.diskFreeBytes)),
                .double(sample.diskFreePercent),
                .int(Int64(sample.userProcessCount)),
                .int(sample.lidHeld ? 1 : 0),
                .int(sample.lidClosed ? 1 : 0),
                sample.lidDisplayState.map { .int(Int64($0.rawValue)) } ?? .null,
                sample.hasNameService.map { .int($0 ? 1 : 0) } ?? .null,
            ]
        )
    }

    private static func sessionParameters(_ session: SessionPersistenceRecord) -> [SQLiteValue] {
        [
            .text(session.id),
            .text(session.vendor.rawValue),
            .text(session.state.rawValue),
            .text(session.cwdBasename),
            .double(session.startedAt.timeIntervalSince1970),
            session.endedAt.map { .double($0.timeIntervalSince1970) } ?? .null,
        ]
    }

    private static func agentInsertStatements(_ sample: AgentSample) throws -> [SQLiteStatement] {
        guard sample.memoryBytes <= UInt64(Int64.max) else {
            throw PersistenceRepositoryError.valueOutOfRange
        }
        return [
            SQLiteStatement(
                """
                INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
                VALUES (?, ?, ?, ?, ?, NULL)
                ON CONFLICT(id) DO NOTHING
                """,
                parameters: [
                    .text(sample.sessionID),
                    .text("unknown"),
                    .text("active"),
                    .text(""),
                    .double(sample.capturedAt.timeIntervalSince1970),
                ]
            ),
            SQLiteStatement(
                "INSERT INTO agent_samples (session_id, captured_at, cpu_percent, memory_bytes) VALUES (?, ?, ?, ?)",
                parameters: [
                    .text(sample.sessionID),
                    .double(sample.capturedAt.timeIntervalSince1970),
                    .double(sample.cpuPercent.percent),
                    .int(Int64(sample.memoryBytes)),
                ]
            ),
        ]
    }

    func query(
        from: Date,
        to: Date,
        cursor: HistoryCursor? = nil,
        limit: Int = 2_000
    ) async throws -> HistoryPage {
        let boundedLimit = min(max(limit, 1), 2_000)
        let cursorTimestamp = cursor?.timestamp.timeIntervalSince1970 ?? 0
        let cursorKind = cursor?.recordKind ?? 0
        let cursorRowID = cursor?.rowID ?? 0
        let records = try await connection.rows(
            Self.historySQL,
            parameters: [
                .double(from.timeIntervalSince1970),
                .double(to.timeIntervalSince1970),
                .int(cursor == nil ? 0 : 1),
                .double(cursorTimestamp),
                .double(cursorTimestamp),
                .int(Int64(cursorKind)),
                .double(cursorTimestamp),
                .int(Int64(cursorKind)),
                .int(cursorRowID),
                .int(Int64(boundedLimit + 1)),
            ]
        )
        let hasMore = records.count > boundedLimit
        let pageRecords = Array(records.prefix(boundedLimit))
        var hostSamples: [HostSample] = []
        var agentSamples: [AgentSample] = []
        var incidents: [Incident] = []
        for record in pageRecords {
            switch try record.requiredInt("record_kind") {
            case 0:
                hostSamples.append(try Self.hostSample(from: record))
            case 1:
                agentSamples.append(try Self.agentSample(from: record))
            case 2:
                incidents.append(try Self.incident(from: record))
            default:
                throw SQLiteConnectionError.stepFailed(code: -1, message: "Unexpected history record type")
            }
        }
        let nextCursor: HistoryCursor?
        if hasMore, let last = pageRecords.last {
            nextCursor = HistoryCursor(
                timestamp: Date(timeIntervalSince1970: try last.requiredDouble("sort_time")),
                recordKind: Int(try last.requiredInt("record_kind")),
                rowID: try last.requiredInt("row_id")
            )
        } else {
            nextCursor = nil
        }
        return HistoryPage(
            hostSamples: hostSamples,
            agentSamples: agentSamples,
            incidents: incidents,
            nextCursor: nextCursor
        )
    }

    /// Host history thinned into buckets, which is the only shape a day of it
    /// fits into one answer.
    ///
    /// The grouping is done here rather than after the rows cross the socket:
    /// seventeen thousand rows a day exist to be aggregated, and the index on
    /// `captured_at` already orders them for it.
    func hostSeries(
        from: Date,
        to: Date,
        bucketSeconds: Int
    ) async throws -> [HostSeriesBucket] {
        let width = max(bucketSeconds, 1)
        let records = try await connection.rows(
            Self.hostSeriesSQL,
            parameters: [
                .double(Double(width)),
                .double(from.timeIntervalSince1970),
                .double(to.timeIntervalSince1970),
                .double(Double(width)),
                .int(Int64(HostSeries.maximumBucketCount)),
            ]
        )
        return try records.map { row in
            HostSeriesBucket(
                start: Date(
                    timeIntervalSince1970: try row.requiredDouble("bucket_index")
                        * Double(width)
                ),
                sampleCount: Int(try row.requiredInt("sample_count")),
                cpuPercentAverage: MachineCPUShare(
                    percent: try row.requiredDouble("cpu_percent_average")
                ),
                cpuPercentPeak: MachineCPUShare(
                    percent: try row.requiredDouble("cpu_percent_peak")
                ),
                memoryUsedBytesAverage: Self.byteCount(
                    try row.requiredDouble("memory_used_bytes_average")
                ),
                memoryUsedBytesPeak: UInt64(max(try row.requiredInt("memory_used_bytes_peak"), 0)),
                memoryCompressedBytesAverage: Self.byteCount(
                    try row.requiredDouble("memory_compressed_bytes_average")
                ),
                memoryCompressedBytesPeak: UInt64(
                    max(try row.requiredInt("memory_compressed_bytes_peak"), 0)
                ),
                swapDeltaBytes: UInt64(max(try row.requiredInt("swap_delta_bytes"), 0)),
                memoryPressure: MemoryPressureLevel.ofRank(
                    Int(try row.requiredInt("memory_pressure_rank"))
                ),
                thermalState: ThermalLevel.ofRank(
                    Int(try row.requiredInt("thermal_state_rank"))
                ),
                lidHeld: (try row.requiredInt("lid_held")) != 0,
                lidClosed: (try row.requiredInt("lid_closed")) != 0,
                lidDisplayState: try row.optionalInt("lid_display_state").flatMap { LidDisplayState(rawValue: Int($0)) },
                hasNameService: try row.optionalInt("has_name_service").map { $0 != 0 }
            )
        }
    }

    private static func byteCount(_ value: Double) -> UInt64 {
        guard value.isFinite, value > 0 else { return 0 }
        return UInt64(min(value.rounded(), Double(Int64.max)))
    }

    private static func hostSample(from row: [String: SQLiteValue]) throws -> HostSample {
        try HostSample(
            capturedAt: Date(timeIntervalSince1970: row.requiredDouble("sort_time")),
            cpuPercent: MachineCPUShare(percent: row.requiredDouble("cpu_percent")),
            memoryUsedBytes: UInt64(row.requiredInt("memory_used_bytes")),
            memoryTotalBytes: UInt64(row.requiredInt("memory_total_bytes")),
            memoryCompressedBytes: UInt64(row.requiredInt("memory_compressed_bytes")),
            memoryPressure: MemoryPressureLevel(rawValue: row.requiredText("memory_pressure")) ?? .unknown,
            swapDeltaBytes: UInt64(row.requiredInt("swap_delta_bytes")),
            thermalState: ThermalLevel(rawValue: row.requiredText("thermal_state")) ?? .nominal,
            diskFreeBytes: UInt64(row.requiredInt("disk_free_bytes")),
            diskFreePercent: row.requiredDouble("disk_free_percent"),
            userProcessCount: Int(row.requiredInt("user_process_count")),
            lidHeld: (try? row.requiredInt("lid_held")).map { $0 != 0 } ?? false,
            lidClosed: (try? row.requiredInt("lid_closed")).map { $0 != 0 } ?? false,
            lidDisplayState: try row.optionalInt("lid_display_state").flatMap { LidDisplayState(rawValue: Int($0)) },
            hasNameService: try row.optionalInt("has_name_service").map { $0 != 0 }
        )
    }

    private static func agentSample(from row: [String: SQLiteValue]) throws -> AgentSample {
        AgentSample(
            sessionID: try row.requiredText("session_id"),
            capturedAt: Date(timeIntervalSince1970: try row.requiredDouble("sort_time")),
            cpuPercent: MachineCPUShare(percent: try row.requiredDouble("cpu_percent")),
            memoryBytes: UInt64(try row.requiredInt("memory_bytes"))
        )
    }

    private static func incident(from row: [String: SQLiteValue]) throws -> Incident {
        Incident(
            id: try row.requiredText("incident_id"),
            ruleID: try row.requiredText("rule_id"),
            severity: try row.requiredText("severity"),
            status: try row.requiredText("status"),
            message: try row.requiredText("message"),
            openedAt: Date(timeIntervalSince1970: try row.requiredDouble("sort_time"))
        )
    }

    // Buckets are floored against the epoch, not against the window, so a chart
    // that slides forward keeps its columns where they were instead of shifting
    // them under the line on every refresh.
    private static let hostSeriesSQL = """
        SELECT CAST(captured_at / ? AS INTEGER) AS bucket_index,
               COUNT(*) AS sample_count,
               AVG(cpu_percent) AS cpu_percent_average,
               MAX(cpu_percent) AS cpu_percent_peak,
               AVG(memory_used_bytes) AS memory_used_bytes_average,
               MAX(memory_used_bytes) AS memory_used_bytes_peak,
               AVG(memory_compressed_bytes) AS memory_compressed_bytes_average,
               MAX(memory_compressed_bytes) AS memory_compressed_bytes_peak,
               SUM(swap_delta_bytes) AS swap_delta_bytes,
               MAX(CASE memory_pressure
                       WHEN 'normal' THEN 1
                       WHEN 'warning' THEN 2
                       WHEN 'critical' THEN 3
                       ELSE 0
                   END) AS memory_pressure_rank,
               MAX(CASE thermal_state
                       WHEN 'nominal' THEN 1
                       WHEN 'fair' THEN 2
                       WHEN 'serious' THEN 3
                       WHEN 'critical' THEN 4
                       ELSE 0
                   END) AS thermal_state_rank,
               MAX(lid_held) AS lid_held,
               MAX(lid_closed) AS lid_closed,
               MAX(lid_display_state) AS lid_display_state,
               CASE
                   WHEN SUM(CASE WHEN has_name_service = 0 THEN 1 ELSE 0 END) > 0 THEN 0
                   WHEN COUNT(has_name_service) = COUNT(*) THEN 1
                   ELSE NULL
               END AS has_name_service
        FROM host_samples
        WHERE captured_at >= ? AND captured_at <= ?
        GROUP BY CAST(captured_at / ? AS INTEGER)
        ORDER BY bucket_index
        LIMIT ?
        """

    private static let historySQL = """
        SELECT * FROM (
            SELECT 0 AS record_kind, id AS row_id, captured_at AS sort_time,
                   cpu_percent, memory_used_bytes, memory_total_bytes,
                   memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                   thermal_state, disk_free_bytes, disk_free_percent,
                   user_process_count, lid_held, lid_closed,
                   NULL AS session_id, NULL AS memory_bytes,
                   NULL AS incident_id, NULL AS rule_id, NULL AS severity,
                   NULL AS status, NULL AS message,
                   has_name_service AS has_name_service, lid_display_state AS lid_display_state
            FROM host_samples
            UNION ALL
            SELECT 1, id, captured_at,
                   cpu_percent, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
                   NULL, NULL, NULL, session_id, memory_bytes,
                   NULL, NULL, NULL, NULL, NULL, NULL, NULL
            FROM agent_samples
            UNION ALL
            SELECT 2, rowid, opened_at,
                   NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
                   NULL, NULL, NULL, NULL,
                   id, rule_id, severity, status, message, NULL, NULL
            FROM incidents
        )
        WHERE sort_time >= ? AND sort_time <= ?
          AND (
              ? = 0 OR sort_time > ?
              OR (sort_time = ? AND record_kind > ?)
              OR (sort_time = ? AND record_kind = ? AND row_id > ?)
          )
        ORDER BY sort_time, record_kind, row_id
        LIMIT ?
        """
}

extension Dictionary where Key == String, Value == SQLiteValue {
    func requiredInt(_ key: String) throws -> Int64 {
        guard case let .int(value)? = self[key] else {
            throw SQLiteConnectionError.stepFailed(code: -1, message: "Unexpected integer database value")
        }
        return value
    }

    func requiredDouble(_ key: String) throws -> Double {
        switch self[key] {
        case let .double(value): return value
        case let .int(value): return Double(value)
        default:
            throw SQLiteConnectionError.stepFailed(code: -1, message: "Unexpected numeric database value")
        }
    }

    func optionalInt(_ key: String) throws -> Int64? {
        switch self[key] {
        case .null, .none: return nil
        default: return try requiredInt(key)
        }
    }

    /// A column that is allowed to be absent, told apart from one that is
    /// malformed: `NULL` is an answer here, anything unreadable is not.
    func optionalDouble(_ key: String) throws -> Double? {
        switch self[key] {
        case .null, .none: return nil
        default: return try requiredDouble(key)
        }
    }

    func requiredText(_ key: String) throws -> String {
        guard case let .text(value)? = self[key] else {
            throw SQLiteConnectionError.stepFailed(code: -1, message: "Unexpected text database value")
        }
        return value
    }

    /// Told apart from a malformed column the same way `optionalDouble` is:
    /// `NULL` is an answer, and a column added by a later migration answers it for
    /// every row written before the migration ran.
    func optionalText(_ key: String) throws -> String? {
        switch self[key] {
        case .null, .none: return nil
        default: return try requiredText(key)
        }
    }
}
