import Foundation

/// Where phone leases and the queues for the phones are kept between the
/// moments the desk decides.
protocol DeviceLeaseStore: Sendable {
    func records() async throws -> [DeviceLeaseRecord]
    /// Replaces all that is kept of the phone, its lease and its queue at
    /// once; an empty record leaves nothing of it.
    func write(_ record: DeviceLeaseRecord) async throws
}

/// One row per phone, as the migrations `017_device_leases.sql`,
/// `021_device_lease_claim.sql`, `025_device_lease_holder_process.sql` and
/// `029_device_lease_furthest.sql` lay it out, and one per place in a queue (`027_device_lease_queue.sql`,
/// `028_device_lease_any_of.sql`).
struct SQLiteDeviceLeaseStore: DeviceLeaseStore {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    /// In one transaction: a crash between the lease and the queue would
    /// leave the new holder waiting for its own phone, or a session neither
    /// holding the phone nor waiting for it.
    func write(_ record: DeviceLeaseRecord) async throws {
        try await connection.withTransaction { transaction in
            if let lease = record.lease {
                try Self.save(lease, in: transaction)
            } else {
                try transaction.execute(
                    "DELETE FROM device_leases WHERE device = ?", parameters: [.text(record.device)])
            }
            try transaction.execute(
                "DELETE FROM device_lease_queue WHERE device = ?", parameters: [.text(record.device)])
            guard let platform = record.queuePlatform else { return }
            for (place, waiter) in record.queue.enumerated() {
                try transaction.execute(
                    """
                    INSERT INTO device_lease_queue
                        (device, place, platform, holder_kind, holder_vendor, holder_session,
                         holder_process, until, since, among)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    parameters: [
                        .text(record.device), .int(Int64(place)), .text(platform.rawValue),
                    ] + Self.columns(of: waiter.holder) + [
                        waiter.process.map { .text($0.written) } ?? .null,
                        .double(waiter.until.timeIntervalSince1970),
                        .double(waiter.since.timeIntervalSince1970),
                        waiter.among.isEmpty ? .null : .text(Self.encode(waiter.among)),
                    ]
                )
            }
        }
    }

    private static func save(_ lease: DeviceLease, in transaction: SQLiteTransaction) throws {
        try transaction.execute(
            """
            INSERT INTO device_leases
                (device, platform, holder_kind, holder_vendor, holder_session,
                 until, apps, taken_at, claim, holder_process, furthest)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(device) DO UPDATE SET
                platform = excluded.platform,
                holder_kind = excluded.holder_kind,
                holder_vendor = excluded.holder_vendor,
                holder_session = excluded.holder_session,
                until = excluded.until,
                apps = excluded.apps,
                taken_at = excluded.taken_at,
                claim = excluded.claim,
                holder_process = excluded.holder_process,
                furthest = excluded.furthest
            """,
            parameters: [
                .text(lease.device),
                .text(lease.platform.rawValue),
            ] + columns(of: lease.holder) + [
                .double(lease.until.timeIntervalSince1970),
                .text(encode(lease.apps)),
                .double(lease.takenAt.timeIntervalSince1970),
                .int(lease.claim ? 1 : 0),
                lease.process.map { .text($0.written) } ?? .null,
                lease.furthest.map { .double($0.timeIntervalSince1970) } ?? .null,
            ]
        )
    }

    /// A holder's kind, vendor and session, as both tables write them.
    private static func columns(of holder: LeaseHolder) -> [SQLiteValue] {
        switch holder {
        case .owner: [.text("owner"), .null, .null]
        case let .session(vendor, sessionID): [.text("session"), .text(vendor.rawValue), .text(sessionID)]
        }
    }

    /// A row that does not parse is skipped rather than thrown: one lease with
    /// a platform or a vendor this build does not know — written by a newer
    /// one — must not keep every other phone from being leased. A place that
    /// does not parse is skipped the same way, and the rest keep their order.
    func records() async throws -> [DeviceLeaseRecord] {
        // Two reads, and a write may come between them: the desk, the one
        // writer, takes nothing read of a phone it has decided about since.
        let leases = try await connection.rows(
            """
            SELECT device, platform, holder_kind, holder_vendor, holder_session,
                   until, apps, taken_at, claim, holder_process, furthest
            FROM device_leases
            ORDER BY taken_at, device
            """
        )
        let places = try await connection.rows(
            """
            SELECT device, platform, holder_kind, holder_vendor, holder_session,
                   holder_process, until, since, among
            FROM device_lease_queue
            ORDER BY device, place
            """
        )
        var records = leases.compactMap(Self.lease(from:)).map { DeviceLeaseRecord(device: $0.device, lease: $0) }
        var index = Dictionary(uniqueKeysWithValues: records.enumerated().map { ($1.device, $0) })
        for row in places {
            guard case let .text(device)? = row["device"], let platform = Self.platform(from: row),
                  let waiter = Self.waiter(from: row) else { continue }
            if index[device] == nil {
                index[device] = records.count
                records.append(DeviceLeaseRecord(device: device))
            }
            guard let at = index[device] else { continue }
            records[at].queue.append(waiter)
            records[at].queuePlatform = platform
        }
        return records
    }

    private static func encode(_ list: [String]) -> String {
        guard let data = try? JSONEncoder().encode(list),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    private static func list(from value: SQLiteValue?) -> [String] {
        guard case let .text(json)? = value else { return [] }
        return (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
    }

    private static func platform(from row: [String: SQLiteValue]) -> DevicePlatform? {
        guard case let .text(name)? = row["platform"] else { return nil }
        return DevicePlatform(rawValue: name)
    }

    private static func holder(from row: [String: SQLiteValue]) -> LeaseHolder? {
        guard case let .text(kind)? = row["holder_kind"] else { return nil }
        switch kind {
        case "owner":
            return .owner
        case "session":
            guard case let .text(vendorName)? = row["holder_vendor"],
                  let vendor = AgentVendor(rawValue: vendorName),
                  case let .text(sessionID)? = row["holder_session"] else { return nil }
            return .session(vendor: vendor, sessionID: sessionID)
        default:
            return nil
        }
    }

    private static func waiter(from row: [String: SQLiteValue]) -> LeaseWaiter? {
        guard let holder = holder(from: row),
              case let .double(until)? = row["until"],
              case let .double(since)? = row["since"] else { return nil }
        return LeaseWaiter(
            holder: holder,
            until: Date(timeIntervalSince1970: until),
            since: Date(timeIntervalSince1970: since),
            process: process(from: row["holder_process"]),
            among: list(from: row["among"])
        )
    }

    private static func lease(from row: [String: SQLiteValue]) -> DeviceLease? {
        guard case let .text(device)? = row["device"],
              let platform = platform(from: row),
              let holder = holder(from: row),
              case let .double(until)? = row["until"],
              case let .double(takenAt)? = row["taken_at"] else { return nil }
        var furthest: Date?
        if case let .double(limit)? = row["furthest"] { furthest = Date(timeIntervalSince1970: limit) }
        return DeviceLease(
            device: device,
            platform: platform,
            holder: holder,
            until: Date(timeIntervalSince1970: until),
            apps: list(from: row["apps"]),
            takenAt: Date(timeIntervalSince1970: takenAt),
            claim: row["claim"] == .int(1),
            process: Self.process(from: row["holder_process"]),
            furthest: furthest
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
    /// The database is unavailable and the helper runs on its memory.
    case unavailable
}
