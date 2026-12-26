import Foundation
import XCTest

@testable import SaqlumeCore

/// What a session is told of its project's queues, and where (task 543).
final class QueueWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "\(testTemporaryRoot)/qw-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("app/.git"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func queue(_ name: String, places: Int = 1, purpose: String = "Merges") throws -> QueueDescription {
        try XCTUnwrap(QueueDescription(
            project: QueueProject.root(of: root.appendingPathComponent("app").path), name: name, places: places,
            purpose: purpose, allowed: .init(words: "yes", at: Date(timeIntervalSince1970: 1_798_000_000), session: nil)))
    }

    func testAProjectWithNoQueuesIsToldNothing() {
        XCTAssertNil(QueueWords.paragraph([]))
    }

    func testTheCommandStaysWhateverIsCut() throws {
        for language in AppLanguage.Resolved.allCases {
            for count in 1...30 {
                for purpose in ["Merges", String(repeating: "о", count: QueueDescription.maximumPurpose)] {
                    let queues = try (1...count).map {
                        try queue("q\($0)-" + String(repeating: "n", count: 36), purpose: purpose)
                    }
                    let told = try XCTUnwrap(QueueWords.paragraph(queues, in: language))
                    XCTAssertLessThanOrEqual(told.count, QueueWords.maximumLength, "\(count) \(language)")
                    XCTAssertTrue(told.hasPrefix("Saqlume: "))
                    let command = language == .ru ? QueueWords.command("<имя>", "<команда>") : QueueWords.command("<name>")
                    XCTAssertTrue(told.contains(command), told)
                    XCTAssertTrue(told.contains("describe_queues"), told)
                    XCTAssertTrue(told.contains("q1-"), "not one queue is named: \(told)")
                }
            }
        }
    }

    func testAPurposeWithAFullStopDoesNotDoubleIt() throws {
        for language in AppLanguage.Resolved.allCases {
            let told = try XCTUnwrap(QueueWords.paragraph([try queue("one", purpose: "Merges.")], in: language))
            XCTAssertTrue(told.contains("one (1): Merges. "), told)
        }
    }

    func testPurposesGoBeforeNames() throws {
        let purpose = String(repeating: "p", count: 60)
        let queues = try ["one", "two", "three", "four"].map { try queue($0, places: 2, purpose: purpose) }
        let told = try XCTUnwrap(QueueWords.paragraph(queues))
        XCTAssertTrue(told.contains("one (2): \(purpose); two (2)"), told)
        XCTAssertTrue(told.contains("; four (2)."), told)
        let many = try (1...40).map { try queue("queue-\($0)") }
        XCTAssertNotNil(try XCTUnwrap(QueueWords.paragraph(many)).range(of: #"; and \d+ more\."#, options: .regularExpression))
    }

    /// Beside the owner's message, for Claude Code and Codex alike, by the
    /// folder the hook names; another project's session hears nothing.
    func testTheHookTellsTheQueuesOfTheFoldersProject() throws {
        let data = root.appendingPathComponent("data")
        try QueueStore(data: data).write(try queue("landing"))
        func told(_ vendor: String, _ folder: String) throws -> String {
            var said = Data()
            let input = try JSONSerialization.data(withJSONObject: [
                "hook_event_name": "UserPromptSubmit", "session_id": "s", "prompt": "go",
                "cwd": root.appendingPathComponent(folder).path,
            ])
            _ = HookBridgeRunner().run(
                arguments: ["--vendor", vendor], input: input, transport: SilentHookTransport(),
                languageIn: root, queuesIn: data, output: { said.append($0) })
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
            return try XCTUnwrap((object["hookSpecificOutput"] as? [String: Any])?["additionalContext"] as? String)
        }
        for vendor in ["claude", "codex"] {
            let here = try told(vendor, "app")
            XCTAssertTrue(here.contains("landing (1): Merges"), here)
            let elsewhere = try told(vendor, "other")
            XCTAssertFalse(elsewhere.contains("--queue"), elsewhere)
        }
    }
}

private struct SilentHookTransport: HookBridgeTransport {
    func send(_ frame: Data) throws {}
}
