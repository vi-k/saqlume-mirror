import Foundation
import SQLite3
import XCTest
@testable import SaqlumeCore

/// The wrapper every stored row passes through.
///
/// Its happy path is exercised by every persistence case in the suite; what was
/// never read is how it refuses. That matters more here than elsewhere: a refusal
/// that arrives as the wrong error is what decides whether the helper falls over to
/// bounded memory, keeps writing to a database that is gone, or quarantines one that
/// was fine.
final class SQLiteConnectionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("sc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Refusals

    func testADatabaseThatCannotBeOpenedSaysSoRatherThanHandingBackAHandle() throws {
        let unreachable = root
            .appendingPathComponent("no-such-directory", isDirectory: true)
            .appendingPathComponent("saqlume.sqlite3")

        XCTAssertThrowsError(try SQLiteConnection(at: unreachable)) { error in
            guard case let .openFailed(code, message) = error as? SQLiteConnectionError else {
                return XCTFail("not an open failure: \(error)")
            }
            XCTAssertEqual(code & 0xFF, SQLITE_CANTOPEN)
            XCTAssertFalse(message.isEmpty, "the failure arrived with nothing to read")
        }
    }

    /// The count is checked before a single parameter is bound, so a statement that
    /// disagrees with its arguments is refused rather than run with the rest left
    /// unbound — which SQLite would happily treat as NULL.
    func testAStatementGivenTheWrongNumberOfParametersIsRefusedBeforeItRuns() async throws {
        let connection = try await makeConnection()

        do {
            try await connection.execute(
                "INSERT INTO notes (id, body) VALUES (?, ?)",
                parameters: [.int(1)]
            )
            XCTFail("Expected the statement to be refused")
        } catch {
            XCTAssertEqual(
                error as? SQLiteConnectionError,
                .parameterCount(expected: 2, actual: 1)
            )
        }

        let remaining = try await connection.intScalar("SELECT COUNT(*) FROM notes")
        XCTAssertEqual(remaining, 0)
        await connection.close()
    }

    func testSqlThatCannotBePreparedIsNamedAsAPreparationFailure() async throws {
        let connection = try await makeConnection()

        do {
            try await connection.execute("SELECT FROM WHERE")
            XCTFail("Expected the statement to be refused")
        } catch {
            guard case let .prepareFailed(_, message) = error as? SQLiteConnectionError else {
                return XCTFail("not a preparation failure: \(error)")
            }
            XCTAssertFalse(message.isEmpty)
        }
        await connection.close()
    }

    /// The code travels with the failure because the recovery layer reads it: this
    /// one is a rejected row, and treating it as storage going away would abandon a
    /// database that is working.
    func testARejectedRowArrivesAsAStepFailureCarryingItsCode() async throws {
        let connection = try await makeConnection()
        try await connection.execute(
            "INSERT INTO notes (id, body) VALUES (?, ?)",
            parameters: [.int(1), .text("first")]
        )

        do {
            try await connection.execute(
                "INSERT INTO notes (id, body) VALUES (?, ?)",
                parameters: [.int(1), .text("again")]
            )
            XCTFail("Expected the duplicate to be refused")
        } catch {
            guard case let .stepFailed(code, _) = error as? SQLiteConnectionError else {
                return XCTFail("not a step failure: \(error)")
            }
            XCTAssertEqual(code & 0xFF, SQLITE_CONSTRAINT)
            XCTAssertFalse(
                DatabaseRecovery.isStorageUnavailable(error),
                "a rejected row would have been read as a broken disk"
            )
        }
        await connection.close()
    }

    func testAMigrationScriptThatWillNotApplyIsNamedAsAScriptFailure() async throws {
        let connection = try await makeConnection()

        do {
            try await connection.executeScript("CREATE TABLE notes (id INTEGER); NOT SQL;")
            XCTFail("Expected the script to be refused")
        } catch {
            guard case let .scriptFailed(_, message) = error as? SQLiteConnectionError else {
                return XCTFail("not a script failure: \(error)")
            }
            XCTAssertFalse(message.isEmpty)
        }
        await connection.close()
    }

    /// Every route through a closed connection has to say the same thing. A closed
    /// handle answering some other way is how a shutdown in flight turns into a
    /// quarantine of a healthy database.
    func testEveryRouteThroughAClosedConnectionReportsItAsClosed() async throws {
        let connection = try await makeConnection()
        await connection.close()

        await assertClosed { try await connection.execute("SELECT 1") }
        await assertClosed { _ = try await connection.rows("SELECT 1") }
        await assertClosed { _ = try await connection.executeScript("SELECT 1") }
        await assertClosed {
            _ = try await connection.executeReturningChanges("SELECT 1")
        }
    }

    // MARK: - Answers

    /// A scalar reader answers nil rather than reinterpreting what it found. Reading
    /// a count out of a text column as zero would be a silently wrong number in
    /// every place that asks for one.
    func testAScalarReaderAnswersNothingRatherThanGuessingAtAnotherType() async throws {
        let connection = try await makeConnection()
        try await connection.execute(
            "INSERT INTO notes (id, body) VALUES (?, ?)",
            parameters: [.int(1), .text("first")]
        )

        let textFromAnInteger = try await connection.textScalar("SELECT id FROM notes")
        let integerFromText = try await connection.intScalar("SELECT body FROM notes")
        let textFromNothing = try await connection.textScalar(
            "SELECT body FROM notes WHERE id = 99"
        )
        let integerFromNothing = try await connection.intScalar(
            "SELECT id FROM notes WHERE id = 99"
        )

        XCTAssertNil(textFromAnInteger)
        XCTAssertNil(integerFromText)
        XCTAssertNil(textFromNothing)
        XCTAssertNil(integerFromNothing)
        await connection.close()
    }

    /// The transaction handle exists so the body can decide what to do next from what
    /// the last statement did — and the whole of it has to disappear when the body
    /// gives up, including the rows it had already written and read back.
    func testATransactionThatGivesUpLeavesNothingItWroteBehind() async throws {
        let connection = try await makeConnection()
        try await connection.execute(
            "INSERT INTO notes (id, body) VALUES (?, ?)",
            parameters: [.int(1), .text("kept")]
        )

        do {
            try await connection.withTransaction { transaction in
                try transaction.execute(
                    "INSERT INTO notes (id, body) VALUES (?, ?)",
                    parameters: [.int(2), .text("abandoned")]
                )
                let seenInside = try transaction.rows("SELECT id FROM notes ORDER BY id")
                XCTAssertEqual(seenInside.count, 2, "the transaction could not see its own write")
                throw SQLiteFixtureError.giveUp
            }
            XCTFail("Expected the body's failure to travel")
        } catch {
            XCTAssertEqual(error as? SQLiteFixtureError, .giveUp)
        }

        let ids = try await connection.rows("SELECT id FROM notes ORDER BY id")
        XCTAssertEqual(ids.count, 1, "an abandoned transaction left its rows behind")
        XCTAssertEqual(ids.first?["id"], .int(1))
        await connection.close()
    }

    // MARK: - What the owner reads

    /// These reach the diagnostics journal and, through it, the owner. Read here
    /// rather than left to whatever `String(describing:)` would make of the cases.
    func testEveryDatabaseFailureSaysWhatWentWrongInPlainEnglish() {
        XCTAssertEqual(
            SQLiteConnectionError.openFailed(code: 14, message: "unable to open").errorDescription,
            "Could not open the monitoring database (SQLite 14): unable to open"
        )
        XCTAssertEqual(
            SQLiteConnectionError.closed.errorDescription,
            "The monitoring database connection is closed."
        )
        XCTAssertEqual(
            SQLiteConnectionError.prepareFailed(code: 1, message: "syntax error").errorDescription,
            "Could not prepare a database operation (SQLite 1): syntax error"
        )
        XCTAssertEqual(
            SQLiteConnectionError.parameterCount(expected: 2, actual: 1).errorDescription,
            "The database operation expected 2 parameters but received 1."
        )
        XCTAssertEqual(
            SQLiteConnectionError.bindFailed(code: 7, message: "out of memory").errorDescription,
            "Could not bind a database parameter (SQLite 7): out of memory"
        )
        XCTAssertEqual(
            SQLiteConnectionError.stepFailed(code: 19, message: "constraint failed").errorDescription,
            "Could not execute a database operation (SQLite 19): constraint failed"
        )
        XCTAssertEqual(
            SQLiteConnectionError.scriptFailed(code: 1, message: "near NOT").errorDescription,
            "Could not apply a database migration (SQLite 1): near NOT"
        )
    }

    // MARK: - Fixtures

    private func makeConnection() async throws -> SQLiteConnection {
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await connection.execute(
            "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)"
        )
        return connection
    }

    private func assertClosed(
        _ operation: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected the closed connection to refuse", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? SQLiteConnectionError, .closed, file: file, line: line)
        }
    }
}

private enum SQLiteFixtureError: Error, Equatable {
    case giveUp
}
