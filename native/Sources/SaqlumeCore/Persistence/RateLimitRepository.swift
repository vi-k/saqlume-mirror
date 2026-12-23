import Foundation

/// One row per Claude login, as `023_rate_limits.sql` lays it out.
///
/// The helper reads the rows once, when it starts, and from then on writes
/// a login's row only when its numbers change: a status line says the same
/// numbers again after every answer, and on its interval every second.
struct SQLiteRateLimitStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    /// Replaces whatever was on file for the login.
    func save(_ entry: LoginRateLimits) async throws {
        try await connection.execute(
            """
            INSERT INTO rate_limits (
                account_slot, five_hour_percent, five_hour_resets_at,
                seven_day_percent, seven_day_resets_at, received_at, checked_at, polled
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_slot) DO UPDATE SET
                five_hour_percent = excluded.five_hour_percent,
                five_hour_resets_at = excluded.five_hour_resets_at,
                seven_day_percent = excluded.seven_day_percent,
                seven_day_resets_at = excluded.seven_day_resets_at,
                received_at = excluded.received_at,
                checked_at = excluded.checked_at,
                polled = excluded.polled
            """,
            parameters: [.text(Self.key(entry.accountSlot))]
                + Self.columns(entry.windows[.fiveHour])
                + Self.columns(entry.windows[.sevenDay])
                + [
                    .double(entry.receivedAt.timeIntervalSince1970),
                    .double(entry.checkedAt.timeIntervalSince1970),
                    try Self.polled(entry.polled),
                ]
        )
    }

    /// Every login on file, the shared one first, as the book orders them.
    func all() async throws -> [LoginRateLimits] {
        let rows = try await connection.rows(
            """
            SELECT account_slot, five_hour_percent, five_hour_resets_at,
                   seven_day_percent, seven_day_resets_at, received_at, checked_at, polled
            FROM rate_limits
            ORDER BY account_slot
            """
        )
        return rows.compactMap { row in
            guard case let .text(key)? = row["account_slot"],
                  let received = Self.number(row["received_at"]) else { return nil }
            var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
            windows[.fiveHour] = Self.window(row["five_hour_percent"], row["five_hour_resets_at"])
            windows[.sevenDay] = Self.window(row["seven_day_percent"], row["seven_day_resets_at"])
            return LoginRateLimits(
                accountSlot: key.isEmpty ? nil : key,
                windows: windows,
                receivedAt: Date(timeIntervalSince1970: received),
                checkedAt: Self.number(row["checked_at"]).map(Date.init(timeIntervalSince1970:)),
                polled: Self.polled(row["polled"])
            )
        }
    }

    /// The key cannot be null, and no word of a login is empty: see
    /// `DarwinEphemeralArgumentReader.accountSlot(ofDirectory:)`.
    private static func key(_ accountSlot: String?) -> String {
        accountSlot ?? ""
    }

    /// What the last poll said, as JSON; what cannot be read is left out, as
    /// the next poll says it again.
    private static func polled(_ polled: PolledLimits?) throws -> SQLiteValue {
        guard let polled else { return .null }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return .text(String(decoding: try encoder.encode(polled), as: UTF8.self))
    }

    private static func polled(_ value: SQLiteValue?) -> PolledLimits? {
        guard case let .text(json)? = value else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(PolledLimits.self, from: Data(json.utf8))
    }

    /// The percentage and the reset in whole seconds, two nulls for a window
    /// there is none of, and a null reset for one not begun yet. The route
    /// takes a reset only in whole seconds; one that is not a number of them
    /// is no window to keep.
    private static func columns(_ window: RateLimitWindow?) -> [SQLiteValue] {
        guard let window else { return [.null, .null] }
        guard let resetsAt = window.resetsAt else { return [.double(window.usedPercentage), .null] }
        guard let seconds = Int64(exactly: resetsAt.timeIntervalSince1970.rounded()) else {
            return [.null, .null]
        }
        return [.double(window.usedPercentage), .int(seconds)]
    }

    /// A window when its percentage is there; without a reset it has not
    /// begun.
    private static func window(_ percent: SQLiteValue?, _ resetsAt: SQLiteValue?) -> RateLimitWindow? {
        guard let percent = number(percent) else { return nil }
        guard case let .int(seconds)? = resetsAt else {
            return RateLimitWindow(usedPercentage: percent, resetsAt: nil)
        }
        return RateLimitWindow(usedPercentage: percent, resetsAt: Date(timeIntervalSince1970: Double(seconds)))
    }

    /// A REAL column reads back as a double; an integer is taken as well, so
    /// that a row is not lost to how SQLite chose to hand a whole number.
    private static func number(_ value: SQLiteValue?) -> Double? {
        switch value {
        case let .double(number)?: number
        case let .int(number)?: Double(number)
        default: nil
        }
    }
}

enum RateLimitPersistenceError: Error, Equatable {
    /// The backend was never taught to keep the limits of logins.
    case unsupported
}
