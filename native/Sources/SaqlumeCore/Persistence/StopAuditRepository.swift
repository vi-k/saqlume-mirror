import Foundation

struct SQLiteStopAuditStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func insertIntent(_ record: StopAuditRecord) async throws {
        guard record.state == .intent, record.completedAt == nil, Self.isValid(record) else {
            throw StopAuditPersistenceError.invalidRecord
        }
        let payload = try Self.encode(record)
        try await connection.executeTransaction([
            SQLiteStatement(
                "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?) ON CONFLICT(id) DO NOTHING",
                parameters: [
                    .text(record.resultID), .text("stop_audit"),
                    .double(record.startedAt.timeIntervalSince1970),
                ]
            ),
            SQLiteStatement(
                "INSERT INTO stop_audits (event_id, version, result_id, record_json) VALUES (?, ?, ?, ?) ON CONFLICT(event_id) DO NOTHING",
                parameters: [
                    .text(record.resultID), .int(Int64(record.version)),
                    .text(record.resultID), .text(payload),
                ]
            ),
        ])
    }

    func finalize(_ record: StopAuditRecord) async throws {
        guard record.state != .intent, record.completedAt != nil, Self.isValid(record) else {
            throw StopAuditPersistenceError.invalidRecord
        }
        let payload = try Self.encode(record)
        try await connection.executeTransaction([
            SQLiteStatement(
                "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?) ON CONFLICT(id) DO NOTHING",
                parameters: [
                    .text(record.resultID), .text("stop_audit"),
                    .double(record.startedAt.timeIntervalSince1970),
                ]
            ),
            SQLiteStatement(
                """
                INSERT INTO stop_audits (event_id, version, result_id, record_json)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(event_id) DO UPDATE SET
                    version = excluded.version,
                    result_id = excluded.result_id,
                    record_json = excluded.record_json
                """,
                parameters: [
                    .text(record.resultID), .int(Int64(record.version)),
                    .text(record.resultID), .text(payload),
                ]
            ),
        ])
    }

    func replay(_ records: [StopAuditRecord]) async throws {
        for record in records.prefix(StopResult.maximumRecordedEntries) {
            if record.state == .intent {
                try await insertIntent(record)
            } else {
                try await finalize(record)
            }
        }
    }

    func loadAll() async throws -> [StopAuditRecord] {
        let payloads = try await connection.textColumn(
            "SELECT record_json FROM stop_audits ORDER BY event_id"
        )
        return try payloads.map(Self.decode)
    }

    static func isValid(_ record: StopAuditRecord) -> Bool {
        record.version == StopAuditRecord.version
            && (22...128).contains(record.resultID.utf8.count)
            && record.identities.count <= StopValidator.maximumTargetCount
            && record.attemptedSignals.count <= StopResult.maximumRecordedEntries
            && record.exclusions.count <= StopResult.maximumRecordedEntries
            && record.identities.allSatisfy { $0.pid > 1 }
    }

    private static func encode(_ record: StopAuditRecord) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(record)
        guard data.count <= 262_144 else { throw StopAuditPersistenceError.invalidRecord }
        return String(decoding: data, as: UTF8.self)
    }

    private static func decode(_ payload: String) throws -> StopAuditRecord {
        guard payload.utf8.count <= 262_144 else { throw StopAuditPersistenceError.invalidRecord }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let record = try decoder.decode(StopAuditRecord.self, from: Data(payload.utf8))
        guard isValid(record) else { throw StopAuditPersistenceError.invalidRecord }
        return record
    }
}
