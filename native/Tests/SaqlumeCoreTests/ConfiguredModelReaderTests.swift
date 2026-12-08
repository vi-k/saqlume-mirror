import Foundation
import XCTest

@testable import SaqlumeCore

/// The model a session did not name is the one its vendor is set to, and that
/// lives in a file of the vendor's own. It is read for one key and nothing else.
final class ConfiguredModelReaderTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("saqlume-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".claude"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".codex"),
            withIntermediateDirectories: true
        )
        addTeardownBlock { [home] in
            if let home { try? FileManager.default.removeItem(at: home) }
        }
    }

    func testReadsTheModelClaudeIsSetTo() throws {
        try write(claude: #"{"theme": "dark", "model": "opus[1m]"}"#)

        XCTAssertEqual(ConfiguredModelReader(homeDirectory: home).model(for: .claude), "opus[1m]")
    }

    /// Codex keeps its own in TOML, as a bare top-level assignment. Read by the
    /// one line it is on rather than by parsing the file: everything under a
    /// `[section]` header below belongs to that section and not to this key.
    func testReadsTheModelCodexIsSetTo() throws {
        try write(codex: """
        model = "gpt-5.6-luna"
        model_reasoning_effort = "high"

        [tui]
        model = "not-this-one"
        """)

        XCTAssertEqual(ConfiguredModelReader(homeDirectory: home).model(for: .codex), "gpt-5.6-luna")
    }

    func testSaysNothingWhenTheFileIsMissingOrSaysNothing() throws {
        let reader = ConfiguredModelReader(homeDirectory: home)
        XCTAssertNil(reader.model(for: .claude))
        XCTAssertNil(reader.model(for: .codex))

        try write(claude: #"{"theme": "dark"}"#)
        try write(codex: "[tui]\nmodel = \"not-this-one\"\n")

        XCTAssertEqual(reader.model(for: .claude), nil)
        XCTAssertEqual(reader.model(for: .codex), nil)
    }

    func testAFileThatIsNotReadableSaysNothingRatherThanThrowing() throws {
        try write(claude: "{ this is not json")

        XCTAssertNil(ConfiguredModelReader(homeDirectory: home).model(for: .claude))
    }

    /// The cycle runs every five seconds; the settings change about never. The
    /// file is stamped each time and parsed only when the stamp moves.
    func testTheFileIsParsedAgainOnlyWhenItChanges() throws {
        let reads = ReadCounter()
        try write(claude: #"{"model": "opus[1m]"}"#)
        let reader = ConfiguredModelReader(
            homeDirectory: home,
            contents: { url in
                reads.bump()
                return try? Data(contentsOf: url)
            }
        )

        XCTAssertEqual(reader.model(for: .claude), "opus[1m]")
        XCTAssertEqual(reader.model(for: .claude), "opus[1m]")
        XCTAssertEqual(reads.count, 1)

        try write(claude: #"{"model": "sonnet"}"#)

        XCTAssertEqual(reader.model(for: .claude), "sonnet")
        XCTAssertEqual(reads.count, 2)
    }

    private func write(claude contents: String) throws {
        try contents.write(
            to: home.appendingPathComponent(".claude/settings.json"),
            atomically: true,
            encoding: .utf8
        )
    }

    private func write(codex contents: String) throws {
        try contents.write(
            to: home.appendingPathComponent(".codex/config.toml"),
            atomically: true,
            encoding: .utf8
        )
    }
}

private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0

    func bump() { lock.withLock { reads += 1 } }
    var count: Int { lock.withLock { reads } }
}
