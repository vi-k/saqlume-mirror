import Foundation
import SQLite3

// Opening the database, classifying what went wrong when it will not open,
// quarantining what cannot be repaired, and deciding when to try again.
//
// This is the only thing named "recovery" in the persistence layer. Everything the
// helper does while the database is unavailable lives in PersistenceMode.swift,
// which is where to look for why a session was not saved in bounded mode.

enum DatabaseRecoveryError: Error, Equatable, LocalizedError, Sendable {
    case integrityCheckFailed

    var errorDescription: String? {
        switch self {
        case .integrityCheckFailed:
            "The monitoring database failed its integrity check."
        }
    }
}

enum RuleTransitionPersistenceError: Error, Equatable, LocalizedError, Sendable {
    case unsupported
    case importantCapacityReached

    var errorDescription: String? {
        switch self {
        case .unsupported: "Rule transition durability is unavailable."
        case .importantCapacityReached: "The bounded important-transition store is full."
        }
    }
}

/// What recovery is allowed to do to a live persistence facade while deciding
/// whether to promote it back onto a database.
///
/// These four were `fileprivate`, which made the file itself the boundary: the only
/// reason recovery could reach them was that it happened to be written below them in
/// the same 1782 lines. Naming the surface lets the two live apart and says which
/// direction the control runs.
protocol PersistenceFailoverControlling: AnyObject, Sendable {
    func invalidate() async
    func retryAllowed(at date: Date) async -> Bool
    func deferRetry(until date: Date) async
    func waitForCleanup() async
    func install(
        _ store: any PersistentPersistenceBackend,
        generation expectedGeneration: UInt64
    ) async -> Bool
}

extension PersistenceMode: PersistenceFailoverControlling {}

actor DatabaseRecovery {
    private var schemaIsFromANewerBuild = false

    /// Reported so the daemon can say why history stopped: bounded memory otherwise
    /// looks exactly like a full disk.
    func databaseIsFromANewerBuild() -> Bool { schemaIsFromANewerBuild }

    typealias OpenBoundary = @Sendable (URL) async throws -> any PersistentPersistenceBackend

    private struct InFlight: Sendable {
        let id: UInt64
        let url: URL
        let generation: UInt64
        let task: Task<PersistenceMode, Never>
    }

    private struct Activation: Sendable {
        let url: URL
        let generation: UInt64
        let facade: PersistenceMode
        let previousFacade: PersistenceMode?
    }

    private let fileSystem: any PersistenceFileSystem
    private let clock: @Sendable () -> Date
    private let openBoundary: OpenBoundary?
    private var activeURL: URL?
    private var generation: UInt64 = 0
    private var nextAttemptID: UInt64 = 0
    private var facade: PersistenceMode?
    private var inFlight: InFlight?
    private var lastOpenAttempt: Date?
    private var pendingRecoveryEvent: ImportantEvent?

    init(
        fileSystem: any PersistenceFileSystem = LocalPersistenceFileSystem(),
        clock: @escaping @Sendable () -> Date = Date.init,
        open: OpenBoundary? = nil
    ) {
        self.fileSystem = fileSystem
        self.clock = clock
        openBoundary = open
    }

    func openOrQuarantine(at url: URL) async -> PersistenceMode {
        let activation = activateDatabase(at: url)
        if let previousFacade = activation.previousFacade {
            await previousFacade.invalidate()
        }
        guard activeURL == activation.url,
              generation == activation.generation,
              facade === activation.facade else {
            return activation.facade
        }
        let facade = activation.facade
        let currentGeneration = activation.generation
        if let inFlight, inFlight.url == url, inFlight.generation == currentGeneration {
            return await inFlight.task.value
        }
        if await facade.backendKind() == .persistent {
            return facade
        }
        guard activeURL == url, generation == currentGeneration, self.facade === facade else {
            return facade
        }
        if let inFlight, inFlight.url == url, inFlight.generation == currentGeneration {
            return await inFlight.task.value
        }
        let eligibilityTime = clock()
        guard await facade.retryAllowed(at: eligibilityTime) else {
            return facade
        }
        await facade.waitForCleanup()
        guard activeURL == url, generation == currentGeneration, self.facade === facade else {
            return facade
        }
        if let inFlight, inFlight.url == url, inFlight.generation == currentGeneration {
            return await inFlight.task.value
        }
        if await facade.backendKind() == .persistent {
            return facade
        }
        guard activeURL == url, generation == currentGeneration, self.facade === facade else {
            return facade
        }
        if let inFlight, inFlight.url == url, inFlight.generation == currentGeneration {
            return await inFlight.task.value
        }
        let attemptTime = clock()
        if let lastOpenAttempt, attemptTime.timeIntervalSince(lastOpenAttempt) < 60 {
            return facade
        }
        lastOpenAttempt = attemptTime
        nextAttemptID &+= 1
        let attemptID = nextAttemptID
        let attemptGeneration = currentGeneration
        let task = Task {
            await self.performOpenAttempt(
                at: url,
                generation: attemptGeneration,
                attemptID: attemptID,
                facade: facade,
                attemptedAt: attemptTime
            )
        }
        inFlight = InFlight(
            id: attemptID,
            url: url,
            generation: attemptGeneration,
            task: task
        )
        return await task.value
    }

    private func performOpenAttempt(
        at url: URL,
        generation: UInt64,
        attemptID: UInt64,
        facade: PersistenceMode,
        attemptedAt: Date
    ) async -> PersistenceMode {
        let firstResult = await openResult(at: url)
        guard isCurrent(url: url, generation: generation, attemptID: attemptID, facade: facade) else {
            await closeIfOpened(firstResult)
            return facade
        }

        switch firstResult {
        case let .success(store):
            return await publish(
                store,
                at: url,
                generation: generation,
                attemptID: attemptID,
                facade: facade
            )
        case let .failure(error):
            if Self.isSchemaFromANewerBuild(error) {
                // The database is intact and this build is the old one: quarantining
                // would destroy good data, and retrying every minute only repeats the
                // same refusal. Wait long enough for an app update to arrive.
                schemaIsFromANewerBuild = true
                await facade.deferRetry(until: clock().addingTimeInterval(
                    Self.newerSchemaRetryInterval
                ))
                finish(attemptID: attemptID, generation: generation)
                return facade
            }
            guard Self.isCorruption(error), fileSystem.fileExists(at: url) else {
                finish(attemptID: attemptID, generation: generation)
                return facade
            }
        }

        do {
            try quarantineDatabase(at: url, quarantinedAt: attemptedAt)
            pendingRecoveryEvent = ImportantEvent(
                id: "database-recovery-\(Self.timestamp(for: attemptedAt))",
                type: "critical_database_recovery",
                occurredAt: attemptedAt
            )
        } catch {
            finish(attemptID: attemptID, generation: generation)
            return facade
        }

        let replacementResult = await openResult(at: url)
        guard isCurrent(url: url, generation: generation, attemptID: attemptID, facade: facade) else {
            await closeIfOpened(replacementResult)
            return facade
        }
        switch replacementResult {
        case let .success(store):
            return await publish(
                store,
                at: url,
                generation: generation,
                attemptID: attemptID,
                facade: facade
            )
        case .failure:
            finish(attemptID: attemptID, generation: generation)
            return facade
        }
    }

    private func publish(
        _ store: any PersistentPersistenceBackend,
        at url: URL,
        generation: UInt64,
        attemptID: UInt64,
        facade: PersistenceMode
    ) async -> PersistenceMode {
        do {
            try await emitPendingRecoveryEvent(in: store)
        } catch {
            await store.close()
            finish(attemptID: attemptID, generation: generation)
            return facade
        }
        guard isCurrent(url: url, generation: generation, attemptID: attemptID, facade: facade) else {
            await store.close()
            return facade
        }
        _ = await facade.install(store, generation: generation)
        finish(attemptID: attemptID, generation: generation)
        return facade
    }

    private func openResult(
        at url: URL
    ) async -> Result<any PersistentPersistenceBackend, any Error> {
        do {
            if let openBoundary {
                return .success(try await openBoundary(url))
            }
            return .success(try await PersistentPersistence.open(at: url))
        } catch {
            return .failure(error)
        }
    }

    private func emitPendingRecoveryEvent(
        in store: any PersistentPersistenceBackend
    ) async throws {
        guard let pendingRecoveryEvent else { return }
        try await store.append(event: pendingRecoveryEvent)
        self.pendingRecoveryEvent = nil
    }

    private func closeIfOpened(
        _ result: Result<any PersistentPersistenceBackend, any Error>
    ) async {
        if case let .success(store) = result {
            await store.close()
        }
    }

    private func isCurrent(
        url: URL,
        generation: UInt64,
        attemptID: UInt64,
        facade: PersistenceMode
    ) -> Bool {
        guard activeURL == url, self.generation == generation, self.facade === facade,
              let inFlight else { return false }
        return inFlight.id == attemptID && inFlight.generation == generation && inFlight.url == url
    }

    private func finish(attemptID: UInt64, generation: UInt64) {
        guard inFlight?.id == attemptID, inFlight?.generation == generation else { return }
        inFlight = nil
    }

    private func activateDatabase(at url: URL) -> Activation {
        if activeURL == url, let facade {
            return Activation(
                url: url,
                generation: generation,
                facade: facade,
                previousFacade: nil
            )
        }
        let previousFacade = facade
        generation &+= 1
        activeURL = url
        let activatedFacade = PersistenceMode(
            generation: generation,
            clock: clock
        )
        facade = activatedFacade
        inFlight = nil
        lastOpenAttempt = nil
        pendingRecoveryEvent = nil
        return Activation(
            url: url,
            generation: generation,
            facade: activatedFacade,
            previousFacade: previousFacade
        )
    }

    static let newerSchemaRetryInterval: TimeInterval = 3_600

    static func isSchemaFromANewerBuild(_ error: Error) -> Bool {
        guard case .unsupportedVersion = error as? SchemaMigrationError else { return false }
        return true
    }

    /// Whether the failure means the disk is gone rather than the statement is
    /// wrong. Read by the persistence mode when deciding to fall back.
    static func isStorageUnavailable(_ error: Error) -> Bool {
        if let posixError = error as? POSIXError, posixError.code == .ENOSPC {
            return true
        }
        guard let code = sqliteCode(from: error) else { return false }
        switch code & 0xFF {
        case SQLITE_FULL, SQLITE_IOERR, SQLITE_CANTOPEN, SQLITE_READONLY:
            return true
        default:
            return false
        }
    }

    private static func isCorruption(_ error: Error) -> Bool {
        if error is DatabaseRecoveryError { return true }
        guard let code = sqliteCode(from: error) else { return false }
        let primaryCode = code & 0xFF
        return primaryCode == SQLITE_CORRUPT || primaryCode == SQLITE_NOTADB
    }

    private static func sqliteCode(from error: Error) -> Int32? {
        guard let sqliteError = error as? SQLiteConnectionError else { return nil }
        switch sqliteError {
        case let .openFailed(code, _), let .prepareFailed(code, _),
             let .bindFailed(code, _), let .stepFailed(code, _),
             let .scriptFailed(code, _):
            return code
        case .closed, .parameterCount:
            return nil
        }
    }

    private func quarantineDatabase(at url: URL, quarantinedAt date: Date) throws {
        let destination = Self.quarantineURL(for: url, at: date)
        try fileSystem.moveItem(at: url, to: destination)
        for suffix in Self.companionSuffixes {
            let companion = Self.companionURL(for: url, suffix: suffix)
            guard fileSystem.fileExists(at: companion) else { continue }
            try fileSystem.moveItem(
                at: companion,
                to: Self.companionURL(for: destination, suffix: suffix)
            )
        }
    }

    private static let companionSuffixes = ["-wal", "-shm"]

    private static func companionURL(for databaseURL: URL, suffix: String) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            databaseURL.lastPathComponent + suffix
        )
    }

    private static func quarantineURL(for databaseURL: URL, at date: Date) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            "\(databaseURL.lastPathComponent).corrupt-\(timestamp(for: date))"
        )
    }

    private static func timestamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}
