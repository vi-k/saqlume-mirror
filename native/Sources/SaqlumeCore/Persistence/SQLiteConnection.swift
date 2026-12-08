import Foundation
import SQLite3

enum SQLiteValue: Equatable, Sendable {
    case int(Int64)
    case double(Double)
    case text(String)
    case null
}

struct SQLiteStatement: Sendable {
    let sql: String
    let parameters: [SQLiteValue]

    init(_ sql: String, parameters: [SQLiteValue] = []) {
        self.sql = sql
        self.parameters = parameters
    }
}

enum SQLiteConnectionError: Error, Equatable, LocalizedError, Sendable {
    case openFailed(code: Int32, message: String)
    case closed
    case prepareFailed(code: Int32, message: String)
    case parameterCount(expected: Int, actual: Int)
    case bindFailed(code: Int32, message: String)
    case stepFailed(code: Int32, message: String)
    case scriptFailed(code: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case let .openFailed(code, message):
            "Could not open the monitoring database (SQLite \(code)): \(message)"
        case .closed:
            "The monitoring database connection is closed."
        case let .prepareFailed(code, message):
            "Could not prepare a database operation (SQLite \(code)): \(message)"
        case let .parameterCount(expected, actual):
            "The database operation expected \(expected) parameters but received \(actual)."
        case let .bindFailed(code, message):
            "Could not bind a database parameter (SQLite \(code)): \(message)"
        case let .stepFailed(code, message):
            "Could not execute a database operation (SQLite \(code)): \(message)"
        case let .scriptFailed(code, message):
            "Could not apply a database migration (SQLite \(code)): \(message)"
        }
    }
}

/// A handle to statements running inside an open transaction. It exists so the body
/// of `withTransaction` can execute synchronously: it already runs on the connection
/// actor, so no `await` is needed and none is possible.
struct SQLiteTransaction {
    fileprivate let connection: SQLiteConnection

    func execute(_ sql: String, parameters: [SQLiteValue] = []) throws {
        try connection.assumeIsolated { try $0.execute(sql, parameters: parameters) }
    }

    func executeReturningChanges(_ sql: String, parameters: [SQLiteValue] = []) throws -> Int {
        try connection.assumeIsolated {
            try $0.executeReturningChanges(sql, parameters: parameters)
        }
    }

    func rows(_ sql: String, parameters: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        try connection.assumeIsolated { try $0.rows(sql, parameters: parameters) }
    }
}

actor SQLiteConnection {
    private let handle: SQLiteHandle
    nonisolated let url: URL

    init(at url: URL) throws {
        self.url = url
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(
            url.path,
            &opened,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard code == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let opened {
                sqlite3_close_v2(opened)
            }
            throw SQLiteConnectionError.openFailed(code: code, message: message)
        }
        handle = SQLiteHandle(opened)
        let timeoutCode = sqlite3_busy_timeout(opened, 2_000)
        guard timeoutCode == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(opened))
            handle.close()
            throw SQLiteConnectionError.openFailed(code: timeoutCode, message: message)
        }
    }

    func close() {
        handle.close()
    }

    func execute(_ sql: String, parameters: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, parameters: parameters)
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE else {
            throw SQLiteConnectionError.stepFailed(code: code, message: errorMessage())
        }
    }

    func executeReturningChanges(
        _ sql: String,
        parameters: [SQLiteValue] = []
    ) throws -> Int {
        try execute(sql, parameters: parameters)
        guard let database = handle.pointer else { throw SQLiteConnectionError.closed }
        return Int(sqlite3_changes(database))
    }

    /// Lets the caller draw the transaction boundary and decide what to run next from
    /// what the previous statement did. Without it the only way to make two domains
    /// atomic was another protocol method for that exact combination, which is why
    /// the persistence protocol grew by combinations rather than by entities. The
    /// body runs on this actor, so nothing interleaves with it.
    func withTransaction<Value>(
        _ body: (SQLiteTransaction) throws -> Value
    ) throws -> Value {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body(SQLiteTransaction(connection: self))
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func executeTransaction(_ statements: [SQLiteStatement]) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            for statement in statements {
                try execute(statement.sql, parameters: statement.parameters)
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func rows(_ sql: String, parameters: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        let statement = try prepare(sql, parameters: parameters)
        defer { sqlite3_finalize(statement) }
        var result: [[String: SQLiteValue]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE {
                return result
            }
            guard code == SQLITE_ROW else {
                throw SQLiteConnectionError.stepFailed(code: code, message: errorMessage())
            }
            var row: [String: SQLiteValue] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, index))
                row[name] = value(in: statement, at: index)
            }
            result.append(row)
        }
    }

    func textScalar(_ sql: String, parameters: [SQLiteValue] = []) throws -> String? {
        guard let value = try rows(sql, parameters: parameters).first?.values.first else { return nil }
        if case let .text(text) = value { return text }
        return nil
    }

    func intScalar(_ sql: String, parameters: [SQLiteValue] = []) throws -> Int64? {
        guard let value = try rows(sql, parameters: parameters).first?.values.first else { return nil }
        if case let .int(integer) = value { return integer }
        return nil
    }

    func textColumn(_ sql: String, parameters: [SQLiteValue] = []) throws -> [String] {
        try rows(sql, parameters: parameters).compactMap { row in
            guard let value = row.values.first, case let .text(text) = value else { return nil }
            return text
        }
    }

    func executeScript(_ sql: String) throws {
        guard let database = handle.pointer else { throw SQLiteConnectionError.closed }
        var errorPointer: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(database, sql, nil, nil, &errorPointer)
        defer { sqlite3_free(errorPointer) }
        guard code == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? errorMessage()
            throw SQLiteConnectionError.scriptFailed(code: code, message: message)
        }
    }

    private func prepare(_ sql: String, parameters: [SQLiteValue]) throws -> OpaquePointer {
        guard let database = handle.pointer else { throw SQLiteConnectionError.closed }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            if let statement {
                sqlite3_finalize(statement)
            }
            throw SQLiteConnectionError.prepareFailed(code: code, message: errorMessage())
        }
        do {
            let expected = Int(sqlite3_bind_parameter_count(statement))
            guard expected == parameters.count else {
                throw SQLiteConnectionError.parameterCount(expected: expected, actual: parameters.count)
            }
            for (offset, parameter) in parameters.enumerated() {
                try bind(parameter, to: statement, at: Int32(offset + 1))
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    private func bind(_ value: SQLiteValue, to statement: OpaquePointer, at index: Int32) throws {
        let code: Int32
        switch value {
        case let .int(integer):
            code = sqlite3_bind_int64(statement, index, integer)
        case let .double(double):
            code = sqlite3_bind_double(statement, index, double)
        case let .text(text):
            code = sqlite3_bind_text(statement, index, text, -1, Self.sqliteTransient)
        case .null:
            code = sqlite3_bind_null(statement, index)
        }
        guard code == SQLITE_OK else {
            throw SQLiteConnectionError.bindFailed(code: code, message: errorMessage())
        }
    }

    private func value(in statement: OpaquePointer, at index: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            .int(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            .double(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            .text(String(cString: sqlite3_column_text(statement, index)))
        default:
            .null
        }
    }

    private func errorMessage() -> String {
        guard let database = handle.pointer else { return "The database connection is closed" }
        return String(cString: sqlite3_errmsg(database))
    }

    private nonisolated static let sqliteTransient = unsafeBitCast(
        -1,
        to: sqlite3_destructor_type.self
    )
}

private final class SQLiteHandle: @unchecked Sendable {
    var pointer: OpaquePointer?

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        close()
    }

    func close() {
        guard let pointer else { return }
        sqlite3_close_v2(pointer)
        self.pointer = nil
    }
}
