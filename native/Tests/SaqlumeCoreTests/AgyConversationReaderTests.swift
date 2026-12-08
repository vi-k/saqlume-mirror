import Foundation
import XCTest
@testable import SaqlumeCore

/// agy publishes no file of its own and no directory in its hook payload, but it
/// holds one lock open, and the lock is named by the conversation its hooks
/// report. That descriptor is the only thing that ties an event to a process —
/// and, through the summaries agy keeps, the only way to the name the owner
/// gave it. Every case here is about reading the lock and about refusing to
/// guess when it does not answer plainly.
final class AgyConversationReaderTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/example")
    private let identity = ProcessIdentity(pid: 42, startTime: 100, uid: 501)
    private static let stamp = DarwinAgentSessionMetadataReader.Stamp(modified: 7, size: 3)

    func testTheConversationIsTheLockTheProcessHoldsOpen() {
        let reader = makeReader(openFiles: [
            "/Users/example/.gemini/antigravity-cli/presence/"
                + "f4269583-6961-4e8b-b796-8ad3ceaddaa2.lock",
            "/Users/example/.gemini/antigravity-cli/brain/x/transcript.jsonl",
            "/dev/null",
        ])

        let metadata = reader.metadata(for: identity, vendor: .agy)

        XCTAssertEqual(metadata?.sessionID, "f4269583-6961-4e8b-b796-8ad3ceaddaa2")
        XCTAssertNil(metadata?.name, "this conversation has no title of its own")
        XCTAssertNil(metadata?.reportedState, "no state either: that is the hooks' word")
    }

    /// The identifier is asked by the process, the name by the identifier — and
    /// the name is the one agy shows, because `/rename` is what wrote it.
    func testTheNameIsTheTitleOfTheConversationTheLockNames() {
        let reader = makeReader(
            openFiles: [
                "/Users/example/.gemini/antigravity-cli/presence/"
                    + "f4269583-6961-4e8b-b796-8ad3ceaddaa2.lock"
            ],
            titles: { $0 == "f4269583-6961-4e8b-b796-8ad3ceaddaa2" ? "agy" : nil }
        )

        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.name, "agy")
    }

    /// A rename moves the summaries and not the lock, so the name has to be
    /// asked again on a cycle that answers the identifier from what it
    /// remembered. The reader beside this one keeps its own clock.
    func testARenameIsHeardThroughTheAnswerTheReaderRemembers() {
        let names = NameBox("user")
        let reader = makeReader(
            openFiles: [
                "/Users/example/.gemini/antigravity-cli/presence/"
                    + "f4269583-6961-4e8b-b796-8ad3ceaddaa2.lock"
            ],
            titles: { _ in names.value }
        )

        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.name, "user")
        names.value = "agy"

        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.name, "agy")
    }

    /// A process holding two has never been seen — every agy session measured
    /// held exactly one — and choosing between them would put one conversation's
    /// word on another's row.
    func testSeveralLocksAreTheSameAnswerAsNone() {
        let directory = "/Users/example/.gemini/antigravity-cli/presence/"
        let reader = makeReader(openFiles: [
            directory + "f4269583-6961-4e8b-b796-8ad3ceaddaa2.lock",
            directory + "9842e147-fe9f-4252-b758-800db9fe11dd.lock",
        ])

        XCTAssertNil(reader.metadata(for: identity, vendor: .agy)?.sessionID)
    }

    func testALockThatIsNotAConversationIsNotOne() {
        let directory = "/Users/example/.gemini/antigravity-cli/presence/"
        for name in ["../escape", "not a uuid", String(repeating: "a", count: 300)] {
            let reader = makeReader(openFiles: [directory + name + ".lock"])
            XCTAssertNil(reader.metadata(for: identity, vendor: .agy)?.sessionID, name)
        }
    }

    /// Listing a process's descriptors is the whole cost of this reader — a
    /// hundred and twenty of them on the owner's machine — and every session of
    /// every other vendor would pay it to be told this has nothing to say.
    func testAnotherVendorCostsNoDescriptorScan() {
        let scans = ScanCounter()
        let reader = AgyConversationReader(
            home: home,
            openFiles: { _ in scans.count() },
            stamp: { _ in Self.stamp }
        )

        XCTAssertNil(reader.metadata(for: identity, vendor: .claude))
        XCTAssertNil(reader.metadata(for: identity, vendor: .codex))
        XCTAssertEqual(scans.scans, 0)
    }

    /// The answer holds while the directory does, and a lock appearing in it is
    /// a new conversation somewhere — which is exactly when it must be read again.
    func testTheAnswerIsReadAgainOnlyWhenTheDirectoryMoves() {
        let scans = ScanCounter()
        let directory = "/Users/example/.gemini/antigravity-cli/presence/"
        scans.paths = [directory + "f4269583-6961-4e8b-b796-8ad3ceaddaa2.lock"]
        let stamps = StampBox(Self.stamp)
        let reader = AgyConversationReader(
            home: home,
            openFiles: { _ in scans.count() },
            stamp: { _ in stamps.value }
        )

        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.sessionID,
                       "f4269583-6961-4e8b-b796-8ad3ceaddaa2")
        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.sessionID,
                       "f4269583-6961-4e8b-b796-8ad3ceaddaa2")
        XCTAssertEqual(scans.scans, 1, "the same directory is the same answer")

        scans.paths = [directory + "9842e147-fe9f-4252-b758-800db9fe11dd.lock"]
        stamps.value = DarwinAgentSessionMetadataReader.Stamp(modified: 8, size: 4)

        XCTAssertEqual(reader.metadata(for: identity, vendor: .agy)?.sessionID,
                       "9842e147-fe9f-4252-b758-800db9fe11dd")
        XCTAssertEqual(scans.scans, 2)
    }

    func testNoPresenceDirectoryIsNoAnswer() {
        let reader = AgyConversationReader(
            home: home,
            openFiles: { _ in ["/Users/example/.gemini/antigravity-cli/presence/a-b.lock"] },
            stamp: { _ in nil }
        )

        XCTAssertNil(reader.metadata(for: identity, vendor: .agy))
    }

    /// The case the live check had to find instead.
    ///
    /// Every case above hands the reader a stamp, so all of them passed while the
    /// stamp it actually ships with returned nothing: the one beside it takes a
    /// stamp only from a regular file, and what this watches is a directory. On
    /// the owner's machine that made every agy session go on reading its state
    /// from processor use with the hooks installed and delivering.
    func testTheStampItShipsWithReadsADirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a-b.lock")
        try Data().write(to: file)

        XCTAssertNotNil(AgyConversationReader.currentStamp(directory))
        XCTAssertNil(
            AgyConversationReader.currentStamp(file),
            "a file is not what this reader watches"
        )
        XCTAssertNil(AgyConversationReader.currentStamp(directory.appendingPathComponent("gone")))
    }

    private func makeReader(
        openFiles: [String],
        titles: @escaping AgyConversationReader.Titling = { _ in nil }
    ) -> AgyConversationReader {
        AgyConversationReader(
            home: home,
            openFiles: { _ in openFiles },
            stamp: { _ in Self.stamp },
            titles: titles
        )
    }
}

private final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counted = 0
    var paths: [String] = []

    var scans: Int { lock.withLock { counted } }

    func count() -> [String] {
        lock.withLock { counted += 1 }
        return paths
    }
}

private final class StampBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: DarwinAgentSessionMetadataReader.Stamp

    init(_ stamp: DarwinAgentSessionMetadataReader.Stamp) {
        stored = stamp
    }

    var value: DarwinAgentSessionMetadataReader.Stamp {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class NameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String

    init(_ name: String) {
        stored = name
    }

    var value: String {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
