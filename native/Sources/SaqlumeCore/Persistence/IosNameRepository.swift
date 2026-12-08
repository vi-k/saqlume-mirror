import Foundation

/// One row per iOS device: what it last said about itself.
///
/// Newest first, like the addresses next door, and for the same reason — these
/// rows are not history, they are the last word of each phone.
struct SQLiteIosNameStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    /// Replaces whatever that phone said before. A phone renamed on the cable
    /// arrives here under the same UDID, so the row moves with it.
    func remember(_ remembered: RememberedIosDevice) async throws {
        try await connection.execute(
            """
            INSERT INTO ios_device_names (udid, name, model, system_version, remembered_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(udid) DO UPDATE SET
                name = excluded.name,
                model = excluded.model,
                system_version = excluded.system_version,
                remembered_at = excluded.remembered_at
            """,
            parameters: [
                .text(remembered.udid),
                remembered.details.name.map(SQLiteValue.text) ?? .null,
                remembered.details.model.map(SQLiteValue.text) ?? .null,
                remembered.details.systemVersion.map(SQLiteValue.text) ?? .null,
                .double(remembered.rememberedAt.timeIntervalSince1970),
            ]
        )
    }

    /// Takes the phone out for good, by a press of the owner's. Nothing else
    /// prunes this table.
    ///
    /// Nothing to forget is not a failure: the press was made on a row the
    /// panel drew a moment ago, and a press that changed nothing has nothing to
    /// report.
    func forget(udid: String) async throws {
        try await connection.execute(
            "DELETE FROM ios_device_names WHERE udid = ?",
            parameters: [.text(udid)]
        )
    }

    func all() async throws -> [RememberedIosDevice] {
        let rows = try await connection.rows(
            """
            SELECT udid, name, model, system_version, remembered_at
            FROM ios_device_names
            ORDER BY remembered_at DESC
            """
        )
        return rows.compactMap(Self.device(from:))
    }

    private static func device(
        from row: [String: SQLiteValue]
    ) -> RememberedIosDevice? {
        guard case let .text(udid)? = row["udid"],
              case let .double(moment)? = row["remembered_at"] else { return nil }
        return RememberedIosDevice(
            udid: udid,
            details: IosDeviceDetails(
                name: Self.spoken(row["name"]),
                model: Self.spoken(row["model"]),
                systemVersion: Self.spoken(row["system_version"])
            ),
            rememberedAt: Date(timeIntervalSince1970: moment)
        )
    }

    private static func spoken(_ value: SQLiteValue?) -> String? {
        guard case let .text(said)? = value else { return nil }
        return said
    }
}
