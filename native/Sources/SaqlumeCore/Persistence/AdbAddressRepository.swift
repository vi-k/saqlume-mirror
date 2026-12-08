import Foundation

/// One row per device: the address that last worked.
///
/// Newest first, because that is the order the panel shows them in and the only
/// order that means anything here — these rows are not history, they are the
/// last known place of each phone.
struct SQLiteAdbAddressStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    /// One row per place, and not merely per name. A phone can arrive here
    /// under two names: the serial printed on its back, which both presses now
    /// go to the trouble of learning, and — for a phone that would not say it —
    /// the address, which is the only name the server has for a device on the
    /// network. Both name one place, and two rows for one place put the same
    /// sentence twice in the panel, which is what the live database held on
    /// 2026-09-22. So the older name at this address goes, in the same
    /// transaction as the write, and a phone that starts answering for itself
    /// replaces the row it was keeping under an IP.
    func remember(_ remembered: RememberedAdbAddress) async throws {
        try await connection.executeTransaction([
            SQLiteStatement(
                "DELETE FROM adb_device_addresses WHERE address = ? AND serial <> ?",
                parameters: [.text(remembered.address), .text(remembered.serial)]
            ),
            SQLiteStatement(
                """
                INSERT INTO adb_device_addresses
                    (serial, model, manufacturer, phone_name, android_release,
                     android_sdk, address, remembered_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(serial) DO UPDATE SET
                    model = excluded.model,
                    manufacturer = excluded.manufacturer,
                    phone_name = excluded.phone_name,
                    android_release = excluded.android_release,
                    android_sdk = excluded.android_sdk,
                    address = excluded.address,
                    remembered_at = excluded.remembered_at
                """,
                parameters: [
                    .text(remembered.serial),
                    remembered.model.map(SQLiteValue.text) ?? .null,
                    remembered.manufacturer.map(SQLiteValue.text) ?? .null,
                    remembered.phoneName.map(SQLiteValue.text) ?? .null,
                    remembered.androidRelease.map(SQLiteValue.text) ?? .null,
                    remembered.androidSdk.map { SQLiteValue.int(Int64($0)) } ?? .null,
                    .text(remembered.address),
                    .double(remembered.rememberedAt.timeIntervalSince1970),
                ]
            ),
        ])
    }

    /// Every row standing at this place, by one press of the owner's.
    ///
    /// By place rather than by name, because the row he presses is a place: the
    /// panel keys a remembered row by its address, and the table can hold an
    /// older row at the same address under another name — see `remember`. The
    /// name he sees is the newest of them, and forgetting only that one would
    /// put its shadow back in the block on the next read.
    ///
    /// Nothing to forget is not a failure. The row can go between the press and
    /// the write — the phone answers at that address again, and the address is
    /// filed under its serial — and a press that changed nothing has nothing to
    /// report.
    func forget(address: String) async throws {
        try await connection.execute(
            "DELETE FROM adb_device_addresses WHERE address = ?",
            parameters: [.text(address)]
        )
    }

    /// One row per address here too, and not only on the way in: rows written
    /// before that rule existed are still in the live database, and the panel
    /// keys its rows by address — two rows at one address are siblings with one
    /// key, which is a broken block rather than a repeated line.
    func all() async throws -> [RememberedAdbAddress] {
        let rows = try await connection.rows(
            """
            SELECT serial, model, manufacturer, phone_name, android_release,
                   android_sdk, address, remembered_at
            FROM adb_device_addresses
            ORDER BY remembered_at DESC
            """
        )
        var seen = Set<String>()
        // Newest first, so the first row at an address is the one that worked
        // last.
        return rows.compactMap(Self.address(from:)).filter { seen.insert($0.address).inserted }
    }

    private static func address(
        from row: [String: SQLiteValue]
    ) -> RememberedAdbAddress? {
        guard case let .text(serial)? = row["serial"],
              case let .text(address)? = row["address"],
              case let .double(moment)? = row["remembered_at"] else { return nil }
        var model: String?
        if case let .text(name)? = row["model"] { model = name }
        var manufacturer: String?
        if case let .text(name)? = row["manufacturer"] { manufacturer = name }
        var phoneName: String?
        if case let .text(name)? = row["phone_name"] { phoneName = name }
        var androidRelease: String?
        if case let .text(release)? = row["android_release"] { androidRelease = release }
        var androidSdk: Int?
        if case let .int(level)? = row["android_sdk"] { androidSdk = Int(level) }
        return RememberedAdbAddress(
            serial: serial,
            model: model,
            manufacturer: manufacturer,
            phoneName: phoneName,
            androidRelease: androidRelease,
            androidSdk: androidSdk,
            address: address,
            rememberedAt: Date(timeIntervalSince1970: moment)
        )
    }
}
