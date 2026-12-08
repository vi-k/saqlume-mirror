import Foundation

/// Where the lease journal is kept between helper runs.
protocol DeviceLeaseJournalStore: Sendable {
    /// Newest first: by `at`, and among records of one moment the one written
    /// last first.
    func journal() async throws -> [DeviceLeaseJournalRecord]
    /// Written in the order given, so the last of them is the newest.
    func append(_ records: [DeviceLeaseJournalRecord]) async throws
    /// Removes every record before `since`, then all but the `keep` newest of
    /// each phone.
    func prune(keep: Int, since: Date) async throws
}

/// One row per record, as the migration `018_device_lease_journal.sql` lays
/// it out.
struct SQLiteDeviceLeaseJournalStore: DeviceLeaseJournalStore {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func append(_ records: [DeviceLeaseJournalRecord]) async throws {
        for record in records {
            try await connection.execute(
                """
                INSERT INTO device_lease_journal
                    (device, platform, at, what, app, session_vendor, session_id)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                parameters: [
                    .text(record.device),
                    .text(record.platform.rawValue),
                    .double(record.at.timeIntervalSince1970),
                    .text(record.what),
                    record.app.map(SQLiteValue.text) ?? .null,
                    .text(record.vendor.rawValue),
                    .text(record.sessionID),
                ]
            )
        }
    }

    func prune(keep: Int, since: Date) async throws {
        try await connection.execute(
            "DELETE FROM device_lease_journal WHERE at < ?",
            parameters: [.double(since.timeIntervalSince1970)]
        )
        try await connection.execute(
            """
            DELETE FROM device_lease_journal WHERE id IN (
                SELECT id FROM (
                    SELECT id, ROW_NUMBER() OVER (
                        PARTITION BY device ORDER BY at DESC, id DESC
                    ) AS place
                    FROM device_lease_journal
                ) WHERE place > ?
            )
            """,
            parameters: [.int(Int64(keep))]
        )
    }

    /// A row that does not parse is skipped rather than thrown, as a lease is:
    /// one record with a platform or a vendor this build does not know must
    /// not hide the rest.
    func journal() async throws -> [DeviceLeaseJournalRecord] {
        let rows = try await connection.rows(
            """
            SELECT device, platform, at, what, app, session_vendor, session_id
            FROM device_lease_journal
            ORDER BY at DESC, id DESC
            """
        )
        return rows.compactMap(Self.record(from:))
    }

    private static func record(from row: [String: SQLiteValue]) -> DeviceLeaseJournalRecord? {
        guard case let .text(device)? = row["device"],
              case let .text(platformName)? = row["platform"],
              let platform = DevicePlatform(rawValue: platformName),
              case let .double(at)? = row["at"],
              case let .text(what)? = row["what"],
              case let .text(vendorName)? = row["session_vendor"],
              let vendor = AgentVendor(rawValue: vendorName),
              case let .text(sessionID)? = row["session_id"] else { return nil }
        var app: String?
        if case let .text(id)? = row["app"] { app = id }
        return DeviceLeaseJournalRecord(
            device: device,
            platform: platform,
            at: Date(timeIntervalSince1970: at),
            what: what,
            app: app,
            vendor: vendor,
            sessionID: sessionID
        )
    }
}
