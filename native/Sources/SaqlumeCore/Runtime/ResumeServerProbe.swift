import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Whether an agent's server answers at all (task 642).
protocol ResumeServerAsking: Sendable {
    func answers(_ agent: String) async -> Bool
}

/// Asks with a `HEAD` of the server's root: no login, no words, nothing of
/// the owner's. The server sees the computer's address, as from the agent
/// itself. Any answer under 500 says it is there.
struct ResumeServerProbe: ResumeServerAsking {
    static let servers = [
        AgentVendor.claude.rawValue: URL(string: "https://api.anthropic.com/")!,
        AgentVendor.codex.rawValue: URL(string: "https://chatgpt.com/")!,
    ]

    private let session: URLSession

    init(session: URLSession = GitHubReleaseChecker.makeSession()) { self.session = session }

    func answers(_ agent: String) async -> Bool {
        guard let url = Self.servers[agent] else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse).map { $0.statusCode < 500 } ?? false
    }
}

/// What outlives the helper of the sessions that go on by themselves
/// (`ResumeBook.Saved`), in `resumes.json` beside the settings.
struct ResumeFile: Sendable {
    static let name = "resumes.json"

    private let url: URL

    init(folder: URL) { url = folder.appendingPathComponent(Self.name) }

    /// Nothing when there is no file.
    func read() throws -> ResumeBook.Saved? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ResumeBook.Saved.self, from: Data(contentsOf: url))
    }

    func write(_ saved: ResumeBook.Saved) throws {
        try JSONEncoder().encode(saved).write(to: url, options: .atomic)
    }
}

/// When the limit that ended a Claude Code turn resets, as the error's own
/// record in the conversation says (`quotaLimits`): the hook does not.
enum ClaudeLimitReset {
    static let firstLook = 262_144

    /// Of the last error of the limit in the conversation at [url], not one
    /// from before [moment].
    static func read(_ url: URL, since moment: Date) -> Date? {
        guard let read = ConversationTail.markedLines(
            url, from: nil, mark: Array(#""quotaLimits""#.utf8), firstLook: firstLook, mostRead: firstLook)
        else { return nil }
        return read.lines.reversed().lazy.compactMap { reset(in: $0, since: moment) }.first
    }

    static func reset(in line: Data, since moment: Date) -> Date? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["isApiErrorMessage"] as? Bool == true,
              let at = (object["timestamp"] as? String).flatMap(ProtocolCodec.moment(from:)), at >= moment,
              let resetsAt = (object["quotaLimits"] as? [String: Any])?["resetsAt"] as? Double
        else { return nil }
        return Date(timeIntervalSince1970: resetsAt)
    }
}
