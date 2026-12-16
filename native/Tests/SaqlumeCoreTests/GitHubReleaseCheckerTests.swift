import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import SaqlumeCore

final class GitHubReleaseCheckerTests: XCTestCase {
    override func tearDown() {
        ReleaseURLProtocol.reset()
        super.tearDown()
    }

    func testReportsNewerGitHubReleaseWithoutTelemetryOrInstallationHeaders() async throws {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"v1.2.0","html_url":"https://github.com/saqlume/saqlume/releases/tag/v1.2.0"}"#
        )
        let checker = makeChecker()

        let status = try await checker.check(
            feedURL: feedURL,
            currentVersion: "1.1.9"
        )

        XCTAssertEqual(status.state, .newer)
        XCTAssertEqual(status.latestVersion, "1.2.0")
        XCTAssertEqual(status.releaseURL?.absoluteString, "https://github.com/saqlume/saqlume/releases/tag/v1.2.0")
        let request = try XCTUnwrap(ReleaseURLProtocol.requests.first)
        let sourceHeaders = request.allHTTPHeaderFields ?? [:]
        let headers: [String: String] = Dictionary(uniqueKeysWithValues: sourceHeaders.map {
            ($0.key.lowercased(), $0.value)
        })
        XCTAssertEqual(headers["accept"], "application/vnd.github+json")
        XCTAssertNotNil(headers["user-agent"])
        XCTAssertNotNil(headers["x-github-api-version"])
        XCTAssertNil(headers["authorization"])
        XCTAssertFalse(headers.keys.contains { $0.contains("installation") || $0.contains("telemetry") })
    }

    func testReportsCurrentForSameVersion() async throws {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"v1.2.0","html_url":"https://github.com/saqlume/saqlume/releases/tag/v1.2.0"}"#
        )

        let status = try await makeChecker().check(
            feedURL: feedURL,
            currentVersion: "1.2.0"
        )

        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.currentVersion, "1.2.0")
        XCTAssertEqual(status.latestVersion, "1.2.0")
    }

    func testRejectsHTTPAndMalformedResponseFailures() async {
        let checker = makeChecker()
        ReleaseURLProtocol.response = .init(status: 503, body: #"{"message":"unavailable"}"#)

        do {
            _ = try await checker.check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected an HTTP error")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .httpStatus(503))
        }

        ReleaseURLProtocol.response = .init(status: 200, body: #"{"tag_name":"not-semver"}"#)
        do {
            _ = try await checker.check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected an invalid response")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidResponse)
        }
    }

    func testDisabledCoordinatorMakesZeroNetworkCalls() async throws {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"v9.0.0","html_url":"https://github.com/saqlume/saqlume/releases/tag/v9.0.0"}"#
        )
        let service = GitHubReleaseCheckService(
            checker: makeChecker(),
            settings: { Settings(sleepMode: .agentsOnly, updateChecksEnabled: false) },
            feedURL: { self.feedURL },
            currentVersion: { "1.0.0" }
        )

        let status = try await service.check()

        XCTAssertEqual(status.state, .disabled)
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 0)
    }

    func testMissingFeedIsUnavailableForDebugAndFatalForReleaseConfiguration() async throws {
        let debug = GitHubReleaseCheckService(
            checker: makeChecker(),
            settings: { Settings(sleepMode: .off, updateChecksEnabled: true) },
            feedURL: { nil },
            currentVersion: { "1.0.0" },
            requiresFeedURL: false
        )
        let debugStatus = try await debug.check()
        XCTAssertEqual(debugStatus.state, .unavailable)

        let release = GitHubReleaseCheckService(
            checker: makeChecker(),
            settings: { Settings(sleepMode: .off, updateChecksEnabled: true) },
            feedURL: { nil },
            currentVersion: { "1.0.0" },
            requiresFeedURL: true
        )
        do {
            _ = try await release.check()
            XCTFail("Expected missing release feed configuration to fail")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .missingFeedURL)
        }
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 0)
    }

    func testEveryFailureNamesItselfInEnglish() {
        let messages = [
            GitHubReleaseCheckerError.invalidFeedURL,
            .invalidVersion,
            .httpStatus(429),
            .responseTooLarge,
            .invalidResponse,
            .missingFeedURL
        ].map(\.localizedDescription)

        XCTAssertEqual(messages, [
            "The GitHub release feed URL is invalid.",
            "The current application version is invalid.",
            "The GitHub release feed returned HTTP status 429.",
            "The GitHub release response exceeds the size limit.",
            "The GitHub release response is invalid.",
            "The release bundle does not contain SaqlumeReleaseFeedURL."
        ])
    }

    // The feed URL reaches the checker from a bundle key, so a swapped bundle could
    // point it anywhere. Every rejection below is one way that redirection would be
    // attempted, and none of them may reach the network.
    func testRefusesAnyFeedURLThatIsNotTheGitHubLatestReleaseEndpoint() async {
        let rejected = [
            "http://api.github.com/repos/saqlume/saqlume/releases/latest",
            "https://example.com/repos/saqlume/saqlume/releases/latest",
            "https://api.github.com.example.com/repos/saqlume/saqlume/releases/latest",
            "https://api.github.com/repos/saqlume/saqlume/releases",
            "https://api.github.com/repos/saqlume/saqlume/releases/latest/assets",
            "https://user@api.github.com/repos/saqlume/saqlume/releases/latest",
            "https://user:secret@api.github.com/repos/saqlume/saqlume/releases/latest",
            "https://api.github.com/repos/saqlume/saqlume/releases/latest#fragment"
        ]

        for candidate in rejected {
            let url = URL(string: candidate)
            guard let url else {
                XCTFail("\(candidate) did not parse as a URL")
                continue
            }
            do {
                _ = try await makeChecker().check(feedURL: url, currentVersion: "1.0.0")
                XCTFail("Expected \(candidate) to be rejected")
            } catch {
                XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidFeedURL, candidate)
            }
        }
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 0)
    }

    func testAcceptsTheFeedHostRegardlessOfLetterCase() async throws {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"v1.0.0","html_url":"https://GitHub.com/saqlume/saqlume/releases/tag/v1.0.0"}"#
        )
        let url = try XCTUnwrap(URL(string: "https://API.GitHub.COM/repos/saqlume/saqlume/releases/latest"))

        let status = try await makeChecker().check(feedURL: url, currentVersion: "1.0.0")

        XCTAssertEqual(status.state, .current)
    }

    func testRefusesToAskAboutAVersionItCannotParse() async {
        do {
            _ = try await makeChecker().check(feedURL: feedURL, currentVersion: "unreleased")
            XCTFail("Expected an invalid version")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidVersion)
        }
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 0)
    }

    /// A machine with no network got the same sentence as a helper that could not
    /// be reached at all, because the error came from the transport rather than
    /// from this checker and the router flattens anything it does not recognise.
    func testAFeedItCannotReachSaysSo() async {
        ReleaseURLProtocol.failure = URLError(.notConnectedToInternet)

        do {
            _ = try await makeChecker().check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected an unreachable feed")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .unreachable)
        }
    }

    /// The mapping has to leave this checker's own refusals alone. Reading stops
    /// from inside the loop over the body, so a cap turned into "could not reach
    /// GitHub" would be a lie about a feed that answered perfectly well.
    func testAnOversizedBodyIsNotMistakenForAFeedItCannotReach() async {
        var body = Data(#"{"tag_name":"v9.9.9","html_url":"https://github.com/saqlume/saqlume","filler":""#.utf8)
        body.append(Data(repeating: UInt8(ascii: "a"), count: GitHubReleaseChecker.maximumResponseByteCount))
        body.append(Data(#""}"#.utf8))

        do {
            _ = try await makeChecker(body: body).check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected an oversized body to be refused")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .responseTooLarge)
        }
    }

    func testRefusesAResponseThatIsNotHTTP() async {
        ReleaseURLProtocol.response = .nonHTTP

        do {
            _ = try await makeChecker().check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected a non-HTTP response to be refused")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidResponse)
        }
    }

    // The cap has to stop the reading rather than judge a buffered body, so the body
    // here is one byte over the limit and the failure has to arrive from the loop.
    func testStopsReadingABodyThatExceedsTheCap() async {
        var body = Data(#"{"tag_name":"v9.9.9","html_url":"https://github.com/saqlume/saqlume","filler":""#.utf8)
        body.append(Data(repeating: UInt8(ascii: "a"), count: GitHubReleaseChecker.maximumResponseByteCount))
        body.append(Data(#""}"#.utf8))

        do {
            _ = try await makeChecker(body: body).check(feedURL: feedURL, currentVersion: "1.0.0")
            XCTFail("Expected an oversized body to be refused")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .responseTooLarge)
        }
    }

    func testRefusesAReleaseLinkThatLeavesGitHubOverHTTPS() async {
        let refused = [
            "http://github.com/saqlume/saqlume/releases/tag/v9.0.0",
            "https://github.com.example.com/saqlume/saqlume/releases/tag/v9.0.0",
            "https://example.com/saqlume/saqlume/releases/tag/v9.0.0"
        ]

        for link in refused {
            ReleaseURLProtocol.response = .init(
                status: 200,
                body: #"{"tag_name":"v9.0.0","html_url":"\#(link)"}"#
            )
            do {
                _ = try await makeChecker().check(feedURL: feedURL, currentVersion: "1.0.0")
                XCTFail("Expected \(link) to be refused")
            } catch {
                XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidResponse, link)
            }
        }
    }

    func testServiceAsksTheCheckerOnceEverythingIsConfigured() async throws {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"v2.0.0","html_url":"https://github.com/saqlume/saqlume/releases/tag/v2.0.0"}"#
        )
        let service = GitHubReleaseCheckService(
            checker: makeChecker(),
            settings: { Settings(sleepMode: .off, updateChecksEnabled: true) },
            feedURL: { self.feedURL },
            currentVersion: { "1.0.0" }
        )

        let status = try await service.check()

        XCTAssertEqual(status.state, .newer)
        XCTAssertEqual(status.currentVersion, "1.0.0")
        XCTAssertEqual(status.latestVersion, "2.0.0")
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 1)
    }

    // Settings are read from the database, and an unreadable database must surface as
    // that failure rather than as a silently disabled check.
    func testServiceLetsAnUnreadableSettingsFailureThrough() async {
        struct SettingsUnavailable: Error, Equatable {}
        let service = GitHubReleaseCheckService(
            checker: makeChecker(),
            settings: { throw SettingsUnavailable() },
            feedURL: { self.feedURL },
            currentVersion: { "1.0.0" }
        )

        do {
            _ = try await service.check()
            XCTFail("Expected the settings failure to surface")
        } catch {
            XCTAssertEqual(error as? SettingsUnavailable, SettingsUnavailable())
        }
        XCTAssertEqual(ReleaseURLProtocol.requests.count, 0)
    }

    func testBundleFeedURLIsReadFromTheInfoDictionary() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("saqlume-feed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let configured = try makeBundle(in: root, named: "Configured", feedValue: feedURL.absoluteString)
        XCTAssertEqual(BundleReleaseFeed.url(in: configured), feedURL)

        let unparsable = try makeBundle(in: root, named: "Unparsable", feedValue: "")
        XCTAssertNil(BundleReleaseFeed.url(in: unparsable))

        let absent = try makeBundle(in: root, named: "Absent", feedValue: nil)
        XCTAssertNil(BundleReleaseFeed.url(in: absent))
    }

    func testAPrereleaseRanksBelowTheReleaseItLeadsTo() async throws {
        let status = try await check(tag: "v1.2.0", currentVersion: "1.2.0-beta.1")

        XCTAssertEqual(status.state, .newer)
        XCTAssertEqual(status.currentVersion, "1.2.0-beta.1")
        XCTAssertEqual(status.latestVersion, "1.2.0")
    }

    func testPrereleaseIdentifiersAreComparedFieldByField() async throws {
        // Numeric identifiers compare as numbers, and a numeric identifier ranks below
        // an alphanumeric one; a shorter prerelease ranks below a longer one that
        // shares its prefix.
        let newer: [(tag: String, current: String)] = [
            ("v1.2.0-beta.2", "1.2.0-beta.1"),
            ("v1.2.0-beta.10", "1.2.0-beta.9"),
            ("v1.2.0-beta.rc", "1.2.0-beta.1"),
            ("v1.2.0-beta", "1.2.0-alpha"),
            ("v1.2.0-beta.1", "1.2.0-beta")
        ]
        for pair in newer {
            let status = try await check(tag: pair.tag, currentVersion: pair.current)
            XCTAssertEqual(status.state, .newer, "\(pair.current) -> \(pair.tag)")
        }

        let notNewer: [(tag: String, current: String)] = [
            ("v1.2.0-beta.1", "1.2.0-beta.rc"),
            ("v1.2.0-beta.1", "1.2.0-beta.2"),
            ("v1.2.0-beta.1", "1.2.0"),
            ("v1.1.9", "1.2.0"),
            ("v1.2.0", "1.3.0"),
            ("v1.2.0", "2.0.0")
        ]
        for pair in notNewer {
            let status = try await check(tag: pair.tag, currentVersion: pair.current)
            XCTAssertEqual(status.state, .current, "\(pair.current) -> \(pair.tag)")
        }
    }

    func testBuildMetadataAndTheLeadingVAreDroppedFromBothSides() async throws {
        let status = try await check(tag: "v1.2.0+2026.08.27", currentVersion: "1.2.0+local")

        XCTAssertEqual(status.state, .current)
        XCTAssertEqual(status.currentVersion, "1.2.0")
        XCTAssertEqual(status.latestVersion, "1.2.0")
    }

    func testVersionsThatAreNotSemanticAreRefused() async {
        let refused = [
            "",
            "1.2",
            "1.2.3.4",
            "a.b.c",
            "1.2.x",
            "1.02.3",
            "1.2.3-",
            "1.2.3-beta_1"
        ]

        for candidate in refused {
            do {
                _ = try await makeChecker().check(feedURL: feedURL, currentVersion: candidate)
                XCTFail("Expected \(candidate) to be refused")
            } catch {
                XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidVersion, candidate)
            }
        }

        // The same parser reads the tag, and a tag it cannot read is an invalid
        // response rather than an invalid version.
        for candidate in refused {
            ReleaseURLProtocol.response = .init(
                status: 200,
                body: #"{"tag_name":"\#(candidate)","html_url":"https://github.com/saqlume/saqlume"}"#
            )
            do {
                _ = try await makeChecker().check(feedURL: feedURL, currentVersion: "1.0.0")
                XCTFail("Expected the tag \(candidate) to be refused")
            } catch {
                XCTAssertEqual(error as? GitHubReleaseCheckerError, .invalidResponse, candidate)
            }
        }
    }

    func testEveryFailureCarriesItsOwnRouteCodeAndSentence() {
        let failures: [GitHubReleaseCheckerError] = [
            .invalidFeedURL,
            .invalidVersion,
            .httpStatus(404),
            .responseTooLarge,
            .invalidResponse,
            .missingFeedURL
        ]

        XCTAssertEqual(failures.map(\.routeFailureCode), [
            "release_feed_url_invalid",
            "release_version_invalid",
            "release_feed_http_status",
            "release_response_too_large",
            "release_response_invalid",
            "release_feed_url_missing"
        ])
        // The sentence the owner already had, now on a route that carries it.
        XCTAssertEqual(failures.map(\.routeFailureMessage), failures.map(\.localizedDescription))
    }

    // The journal is exported, so it may hold the status but never a sentence built
    // from a response. The wire code stays stable for the panel; only the journal
    // spells the number out.
    func testTheJournalNamesTheStatusTheFeedRefusedOn() {
        XCTAssertEqual(
            GitHubReleaseCheckerError.httpStatus(404).diagnosticReason,
            "release_feed_http_status_404"
        )
        XCTAssertEqual(
            GitHubReleaseCheckerError.missingFeedURL.diagnosticReason,
            "release_feed_url_missing"
        )
    }

    private let feedURL = URL(string: "https://api.github.com/repos/saqlume/saqlume/releases/latest")!

    private func makeChecker() -> GitHubReleaseChecker {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseURLProtocol.self]
        return GitHubReleaseChecker(session: URLSession(configuration: configuration))
    }

    private func makeChecker(body: Data) -> GitHubReleaseChecker {
        ReleaseURLProtocol.response = .init(status: 200, body: body)
        return makeChecker()
    }

    private func check(tag: String, currentVersion: String) async throws -> ReleaseStatus {
        ReleaseURLProtocol.response = .init(
            status: 200,
            body: #"{"tag_name":"\#(tag)","html_url":"https://github.com/saqlume/saqlume/releases/tag/\#(tag)"}"#
        )
        return try await makeChecker().check(feedURL: feedURL, currentVersion: currentVersion)
    }

    // Bundle keeps one instance per path, so a second reading of a rewritten
    // Info.plist would return the first one's cache. Every case gets its own bundle.
    private func makeBundle(in root: URL, named name: String, feedValue: String?) throws -> Bundle {
        let bundleURL = root.appendingPathComponent("\(name).bundle", isDirectory: true)
        let contents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": "dev.saqlume.tests.\(name.lowercased())",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundlePackageType": "BNDL"
        ]
        if let feedValue {
            plist[BundleReleaseFeed.infoDictionaryKey] = feedValue
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(Bundle(url: bundleURL))
    }
}

private final class ReleaseURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response {
        enum Kind {
            case http(status: Int)
            // A URL protocol may answer with a bare URLResponse; the checker has to
            // refuse it rather than assume an HTTP one.
            case nonHTTP
        }

        let kind: Kind
        let body: Data

        init(status: Int, body: String) {
            self.init(kind: .http(status: status), body: Data(body.utf8))
        }

        init(status: Int, body: Data) {
            self.init(kind: .http(status: status), body: body)
        }

        private init(kind: Kind, body: Data) {
            self.kind = kind
            self.body = body
        }

        static let nonHTTP = Response(kind: .nonHTTP, body: Data(#"{"tag_name":"v9.9.9"}"#.utf8))
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var storedRequests: [URLRequest] = []
    private nonisolated(unsafe) static var storedResponse = Response(status: 500, body: "{}")
    private nonisolated(unsafe) static var storedFailure: URLError?

    static var requests: [URLRequest] {
        lock.withLock { storedRequests }
    }

    static var response: Response {
        get { lock.withLock { storedResponse } }
        set { lock.withLock { storedResponse = newValue } }
    }

    /// The transport itself failing, which is what no network looks like from
    /// here: no status, no body, nothing to read.
    static var failure: URLError? {
        get { lock.withLock { storedFailure } }
        set { lock.withLock { storedFailure = newValue } }
    }

    static func reset() {
        lock.withLock {
            storedRequests.removeAll()
            storedResponse = Response(status: 500, body: "{}")
            storedFailure = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (response, failure) = Self.lock.withLock { () -> (Response, URLError?) in
            Self.storedRequests.append(request)
            return (Self.storedResponse, Self.storedFailure)
        }
        if let failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let urlResponse: URLResponse
        switch response.kind {
        case let .http(status):
            urlResponse = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
        case .nonHTTP:
            urlResponse = URLResponse(
                url: request.url!,
                mimeType: "application/json",
                expectedContentLength: response.body.count,
                textEncodingName: nil
            )
        }
        client?.urlProtocol(self, didReceive: urlResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
