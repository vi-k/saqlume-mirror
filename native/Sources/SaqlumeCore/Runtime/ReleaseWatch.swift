import Foundation

/// Where the helper asks about releases, and as what version (task 520). A
/// dependency, so no case reaches the network or waits a minute.
struct ReleaseSource: Sendable {
    let checker: any GitHubReleaseChecking
    let feedURL: @Sendable (Bundle) -> URL?
    let version: @Sendable (Bundle) -> String?
    let sleep: @Sendable (TimeInterval) async throws -> Void

    static let live = ReleaseSource(
        checker: GitHubReleaseChecker(),
        feedURL: BundleReleaseFeed.shipped(in:),
        version: HelperVersion.of,
        sleep: { try await Task.sleep(for: .seconds($0)) })
}

/// When the helper asks about a new release on its own.
enum UpdateSchedule {
    static let afterAnswer: TimeInterval = 24 * 3600
    static let afterFailure: TimeInterval = 3600

    /// A time later than now is of a clock set back since: it tells nothing,
    /// and waiting for it could take years.
    static func isDue(now: Date, triedAt: Date?, checkedAt: Date?) -> Bool {
        guard let triedAt, triedAt <= now else { return true }
        guard let checkedAt else { return now >= triedAt.addingTimeInterval(afterFailure) }
        guard checkedAt <= now else { return true }
        return checkedAt >= triedAt
            ? now >= checkedAt.addingTimeInterval(afterAnswer)
            : now >= triedAt.addingTimeInterval(afterFailure)
    }
}

/// What the helper remembers of updates between its runs: `updates.json`.
/// Not settings: nobody changes these, and a window sends `Settings` whole.
struct UpdateMemory: Codable, Equatable, Sendable {
    struct Release: Codable, Equatable, Sendable {
        let version: String
        let url: URL
    }

    static let name = "updates.json"
    static let maximumBytes = 16_384

    /// Whether a person said if updates are to be looked for.
    var answered = false
    var triedAt: Date?
    var checkedAt: Date?
    var latest: Release?
    /// The version whose line in the window was put away.
    var dismissed: String?

    private enum CodingKeys: String, CodingKey {
        case answered, latest, dismissed
        case triedAt = "tried_at"
        case checkedAt = "checked_at"
    }

    static func url(in directory: URL) -> URL { directory.appendingPathComponent(name) }

    /// Nil when there is no file. One that does not read throws: the caller
    /// goes on with an empty memory, and the worst of it is a question asked
    /// again.
    static func read(from url: URL) throws -> UpdateMemory? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var memory = try decoder.decode(UpdateMemory.self, from: data)
        // The window opens this address at a press.
        if let page = memory.latest?.url, !GitHubReleaseChecker.isReleasePage(page) { memory.latest = nil }
        return memory
    }

    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The last release found, when it is newer than `version`: one installed
    /// since is no news.
    func newer(than version: String) -> Release? {
        guard let latest, let found = SemanticVersion(latest.version), let current = SemanticVersion(version),
              found > current else { return nil }
        return latest
    }
}

/// Updates as the snapshot shows them to the window.
struct UpdatesShown: Codable, Equatable, Sendable {
    struct Newer: Codable, Equatable, Sendable {
        let version: String
        let url: URL
        /// Its line was put away: the settings page still names it.
        let dismissed: Bool
    }

    /// Whether the window is to ask if updates are to be looked for.
    let ask: Bool
    let currentVersion: String
    let checkedAt: Date?
    let newer: Newer?
}
