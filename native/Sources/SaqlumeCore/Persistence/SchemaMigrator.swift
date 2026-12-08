import Foundation

enum SchemaMigrationError: Error, Equatable, LocalizedError, Sendable {
    case missingBundledMigration
    case unreadableBundledMigration
    case unsupportedVersion(Int64)

    var errorDescription: String? {
        switch self {
        case .missingBundledMigration:
            "The bundled database migration is missing."
        case .unreadableBundledMigration:
            "The bundled database migration could not be read."
        case let .unsupportedVersion(version):
            "Database schema version \(version) is not supported."
        }
    }
}

struct SchemaMigrator: Sendable {
    typealias MigrationLoader = @Sendable (_ version: Int64) throws -> String

    private let connection: SQLiteConnection
    private let migrationLoader: MigrationLoader

    init(connection: SQLiteConnection) {
        self.connection = connection
        migrationLoader = Self.loadBundledMigration
    }

    init(connection: SQLiteConnection, migrationLoader: @escaping MigrationLoader) {
        self.connection = connection
        self.migrationLoader = migrationLoader
    }

    /// The version this build's migrations take the schema to.
    ///
    /// Read off the migrations themselves rather than written here as a number:
    /// they are all compiled in, so the newest of them is the answer, and a
    /// migration added without touching this file still runs. A number written
    /// twice is a number that can disagree with itself — on 2026-09-23 the
    /// fourteenth migration was added, generated into the build, and silently
    /// not applied, because this line still said thirteen.
    static let latestVersion: Int64 = BundledMigrations.byVersion.keys.max() ?? 1

    func migrate() async throws {
        _ = try await connection.textScalar("PRAGMA journal_mode=WAL")
        try await connection.execute("PRAGMA foreign_keys=ON")
        let version = try await connection.intScalar("PRAGMA user_version") ?? 0
        let latest = Self.latestVersion
        guard version <= latest else {
            throw SchemaMigrationError.unsupportedVersion(version)
        }
        guard version < latest else { return }

        let versions = (version + 1)...latest
        var migrations: [String] = []
        for nextVersion in versions {
            migrations.append(try migrationLoader(nextVersion))
        }
        do {
            try await connection.executeScript(
                "BEGIN IMMEDIATE;\n\(migrations.joined(separator: "\n"))\nCOMMIT;"
            )
        } catch {
            try? await connection.executeScript("ROLLBACK;")
            throw error
        }
    }

    static func bundledInitialMigration() throws -> String {
        try bundledMigration(version: 1)
    }

    /// The migration that takes the schema to `version`, as text.
    ///
    /// Read from the source compiled into this build rather than from a file
    /// beside it. A SwiftPM resource bundle has to sit somewhere, and inside a
    /// signed application there is nowhere: `Contents/Resources` is not where
    /// the generated accessor looks, and the bundle root costs the signature.
    /// The helper died in that accessor on every machine but the one that built
    /// it — see
    /// `docs/records/2026-09-09-helper-cannot-start-report.md`.
    static func bundledMigration(version: Int64) throws -> String {
        guard let migration = BundledMigrations.byVersion[version] else {
            throw SchemaMigrationError.missingBundledMigration
        }
        return migration
    }

    private static func loadBundledMigration(version: Int64) throws -> String {
        try bundledMigration(version: version)
    }
}
