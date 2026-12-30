import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum GitHubReleaseCheckerError: Error, Equatable, LocalizedError, Sendable {
    case invalidFeedURL
    case invalidVersion
    case httpStatus(Int)
    case responseTooLarge
    case invalidResponse
    /// The transport never got an answer: no network, no route, a name that does
    /// not resolve, a connection that timed out.
    case unreachable

    /// The one place these sentences live. `errorDescription` hands them to
    /// anything that logs an error and `routeFailureMessage` puts the same words on
    /// the wire; a fallback between the two would be a branch nothing can reach.
    var message: String {
        switch self {
        case .invalidFeedURL:
            "The GitHub release feed URL is invalid."
        case .invalidVersion:
            "The current application version is invalid."
        case let .httpStatus(status):
            "The GitHub release feed returned HTTP status \(status)."
        case .responseTooLarge:
            "The GitHub release response exceeds the size limit."
        case .invalidResponse:
            "The GitHub release response is invalid."
        case .unreachable:
            "saqlume could not reach the GitHub release feed."
        }
    }

    var errorDescription: String? { message }
}

/// Every way an update check can fail used to reach the owner as one sentence —
/// "The helper request could not be completed" — because the router flattens any
/// error it does not recognise. A feed that answered 404 and one that could not be
/// reached at all said the same nothing. The sentences already existed here; this
/// is what puts them on the wire.
extension GitHubReleaseCheckerError: HelperRouteFailure {
    var routeFailureCode: String {
        switch self {
        case .invalidFeedURL: "release_feed_url_invalid"
        case .invalidVersion: "release_version_invalid"
        // The repository answers so while it has no release out.
        case .httpStatus(404): "release_feed_empty"
        case .httpStatus: Self.statusCode
        case .responseTooLarge: "release_response_too_large"
        case .invalidResponse: "release_response_invalid"
        case .unreachable: "release_feed_unreachable"
        }
    }

    /// Fixed sentences, and the single value allowed to reach one: an HTTP status
    /// is a bounded number read off the status line, not anything a request
    /// carried. That is what keeps this inside the narrow exception.
    var routeFailureMessage: String { message }

    fileprivate static let statusCode = "release_feed_http_status"
}

/// The status is what tells a feed that is gone apart from one that is rate
/// limited, and the journal is where that has to survive. The window gets one
/// code for every status but 404, so the two forms are not the same string.
extension GitHubReleaseCheckerError: DiagnosticallyNameable {
    var diagnosticReason: String {
        switch self {
        case let .httpStatus(status):
            "\(Self.statusCode)_\(status)"
        case .invalidFeedURL, .invalidVersion, .responseTooLarge, .invalidResponse,
             .unreachable:
            routeFailureCode
        }
    }
}

protocol GitHubReleaseChecking: Sendable {
    func check(feedURL: URL, currentVersion: String) async throws -> ReleaseStatus
}

final class GitHubReleaseChecker: GitHubReleaseChecking, @unchecked Sendable {
    static let maximumResponseByteCount = 1_048_576
    static let apiVersion = "2026-03-10"

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlURL: URL

        private enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    private let session: URLSession

    /// Whether `url` is a page the window may open as a release's.
    static func isReleasePage(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
    }

    static func makeSession() -> URLSession { URLSession(configuration: makeConfiguration()) }

    static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        // Without this the session inherits a seven-day resource timeout, so a slow
        // trickle of bytes keeps the check alive indefinitely. Short of the 30
        // seconds the window waits for the helper's answer.
        configuration.timeoutIntervalForResource = 20
        // An ephemeral session keeps both in memory for as long as the helper
        // runs, and GitHub is to be told nothing but what `check` says.
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return configuration
    }

    init(session: URLSession = GitHubReleaseChecker.makeSession()) {
        self.session = session
    }

    func check(
        feedURL: URL,
        currentVersion: String
    ) async throws -> ReleaseStatus {
        guard feedURL.scheme?.lowercased() == "https",
              feedURL.host?.lowercased() == "api.github.com",
              feedURL.path.hasSuffix("/releases/latest"),
              feedURL.user == nil,
              feedURL.password == nil,
              feedURL.fragment == nil else {
            throw GitHubReleaseCheckerError.invalidFeedURL
        }
        guard let current = SemanticVersion(currentVersion) else {
            throw GitHubReleaseCheckerError.invalidVersion
        }

        var request = URLRequest(url: feedURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Saqlume/\(current.normalized)", forHTTPHeaderField: "User-Agent")
        // Unsaid, the system sends the languages the person reads.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")

        // Everything the network can do wrong is one answer to the owner: the feed
        // could not be reached. The refusals this checker makes itself pass through
        // untouched — a body that overran the cap did reach GitHub, and saying
        // otherwise would be a lie about a feed that answered perfectly well.
        let data: Data
        do {
            #if os(macOS)
            let (stream, response) = try await session.bytes(for: request)
            #else
            // Foundation on Linux has no `bytes(for:)`: the body comes whole,
            // and the cap below is judged after it (task 110 owns the update
            // check there).
            let (whole, response) = try await session.data(for: request)
            let stream = AsyncThrowingStream<UInt8, any Error> { continuation in
                for byte in whole { continuation.yield(byte) }
                continuation.finish()
            }
            #endif
            guard let http = response as? HTTPURLResponse else {
                throw GitHubReleaseCheckerError.invalidResponse
            }
            guard http.statusCode == 200 else {
                throw GitHubReleaseCheckerError.httpStatus(http.statusCode)
            }
            // The cap has to stop the reading, not judge it afterwards: checking the
            // size of an already buffered body bounds nothing.
            var read = Data()
            read.reserveCapacity(4_096)
            for try await byte in stream {
                read.append(byte)
                guard read.count <= Self.maximumResponseByteCount else {
                    throw GitHubReleaseCheckerError.responseTooLarge
                }
            }
            data = read
        } catch let failure as GitHubReleaseCheckerError {
            throw failure
        } catch is CancellationError {
            // Not the network's fault and not the owner's business: the check was
            // called off, and a report of an unreachable feed would be wrong.
            throw CancellationError()
        } catch {
            throw GitHubReleaseCheckerError.unreachable
        }
        let release: GitHubRelease
        do {
            release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw GitHubReleaseCheckerError.invalidResponse
        }
        guard let latest = SemanticVersion(release.tagName),
              Self.isReleasePage(release.htmlURL) else {
            throw GitHubReleaseCheckerError.invalidResponse
        }
        return ReleaseStatus(
            state: latest > current ? .newer : .current,
            currentVersion: current.normalized,
            latestVersion: latest.normalized,
            releaseURL: release.htmlURL
        )
    }
}

enum BundleReleaseFeed {
    static let infoDictionaryKey = "SaqlumeReleaseFeedURL"

    /// The releases of the public mirror. A shipped build asks here for as
    /// long as it lives: the repository may be renamed, never deleted. On
    /// macOS `Info.plist` says it, and `BundleWiringTests` holds the two equal.
    static let saqlume = URL(string: "https://api.github.com/repos/vi-k/saqlume-mirror/releases/latest")!

    /// The address this build asks. Linux has no bundle to name one.
    static func shipped(in bundle: Bundle) -> URL? {
        #if os(Linux)
        saqlume
        #else
        url(in: bundle)
        #endif
    }

    static func url(in bundle: Bundle = .main) -> URL? {
        guard let value = bundle.object(forInfoDictionaryKey: infoDictionaryKey) as? String,
              let url = URL(string: value) else { return nil }
        return url
    }
}

struct SemanticVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]
    let normalized: String

    init?(_ value: String) {
        let trimmed = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let withoutBuild = trimmed.split(separator: "+", maxSplits: 1).first.map(String.init) ?? ""
        let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
              let major = Int(numbers[0]),
              let minor = Int(numbers[1]),
              let patch = Int(numbers[2]),
              major >= 0, minor >= 0, patch >= 0,
              numbers.allSatisfy({ $0 == "0" || !$0.hasPrefix("0") }) else { return nil }
        let prerelease = parts.count == 2
            ? parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            : []
        guard prerelease.allSatisfy({ token in
            !token.isEmpty && token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
        normalized = "\(major).\(minor).\(patch)"
            + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty
        }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            if let leftNumber = Int(left), let rightNumber = Int(right) {
                return leftNumber < rightNumber
            }
            if Int(left) != nil { return true }
            if Int(right) != nil { return false }
            return left < right
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
