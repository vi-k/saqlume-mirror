import Foundation

/// Where phone leases are kept between the moments the desk decides.
protocol DeviceLeaseStore: Sendable {
    func all() async throws -> [DeviceLease]
    /// Upsert by device: a phone has one lease at a time.
    func save(_ lease: DeviceLease) async throws
    func delete(device: String) async throws
}

/// One row per phone, as the migrations `017_device_leases.sql`,
/// `021_device_lease_claim.sql` and `024_device_lease_holder_process.sql`
/// lay it out.
struct SQLiteDeviceLeaseStore: DeviceLeaseStore {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func save(_ lease: DeviceLease) async throws {
        var kind = "owner"
        var vendor = SQLiteValue.null
        var session = SQLiteValue.null
        if case let .session(holderVendor, sessionID) = lease.holder {
            kind = "session"
            vendor = .text(holderVendor.rawValue)
            session = .text(sessionID)
        }
        try await connection.execute(
            """
            INSERT INTO device_leases
                (device, platform, holder_kind, holder_vendor, holder_session,
                 until, apps, taken_at, claim, holder_process)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(device) DO UPDATE SET
                platform = excluded.platform,
                holder_kind = excluded.holder_kind,
                holder_vendor = excluded.holder_vendor,
                holder_session = excluded.holder_session,
                until = excluded.until,
                apps = excluded.apps,
                taken_at = excluded.taken_at,
                claim = excluded.claim,
                holder_process = excluded.holder_process
            """,
            parameters: [
                .text(lease.device),
                .text(lease.platform.rawValue),
                .text(kind),
                vendor,
                session,
                .double(lease.until.timeIntervalSince1970),
                .text(Self.encode(apps: lease.apps)),
                .double(lease.takenAt.timeIntervalSince1970),
                .int(lease.claim ? 1 : 0),
                lease.process.map { .text($0.written) } ?? .null,
            ]
        )
    }

    /// Nothing to delete is not a failure: the lease can end between the
    /// decision and the write.
    func delete(device: String) async throws {
        try await connection.execute(
            "DELETE FROM device_leases WHERE device = ?",
            parameters: [.text(device)]
        )
    }

    /// A row that does not parse is skipped rather than thrown: one lease with
    /// a platform or a vendor this build does not know — written by a newer
    /// one — must not keep every other phone from being leased.
    func all() async throws -> [DeviceLease] {
        let rows = try await connection.rows(
            """
            SELECT device, platform, holder_kind, holder_vendor, holder_session,
                   until, apps, taken_at, claim, holder_process
            FROM device_leases
            ORDER BY taken_at, device
            """
        )
        return rows.compactMap(Self.lease(from:))
    }

    private static func encode(apps: [String]) -> String {
        guard let data = try? JSONEncoder().encode(apps),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    private static func lease(from row: [String: SQLiteValue]) -> DeviceLease? {
        guard case let .text(device)? = row["device"],
              case let .text(platformName)? = row["platform"],
              let platform = DevicePlatform(rawValue: platformName),
              case let .text(kind)? = row["holder_kind"],
              case let .double(until)? = row["until"],
              case let .double(takenAt)? = row["taken_at"] else { return nil }
        let holder: LeaseHolder
        switch kind {
        case "owner":
            holder = .owner
        case "session":
            guard case let .text(vendorName)? = row["holder_vendor"],
                  let vendor = AgentVendor(rawValue: vendorName),
                  case let .text(sessionID)? = row["holder_session"] else { return nil }
            holder = .session(vendor: vendor, sessionID: sessionID)
        default:
            return nil
        }
        var apps: [String] = []
        if case let .text(json)? = row["apps"],
           let decoded = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) {
            apps = decoded
        }
        return DeviceLease(
            device: device,
            platform: platform,
            holder: holder,
            until: Date(timeIntervalSince1970: until),
            apps: apps,
            takenAt: Date(timeIntervalSince1970: takenAt),
            claim: row["claim"] == .int(1),
            process: Self.process(from: row["holder_process"])
        )
    }

    /// A process written beside the holder; none for a row from before, or
    /// one that does not read.
    private static func process(from value: SQLiteValue?) -> ProcessIdentity? {
        guard case let .text(written)? = value else { return nil }
        return ProcessIdentity(written: written)
    }
}

enum DeviceLeasePersistenceError: Error, Equatable {
    /// The backend was never taught to keep leases.
    case unsupported
}
