import XCTest
@testable import SaqlumeCore

/// What is kept of a session's runs (task 463).
final class HeavyRunMemoryTests: XCTestCase {
    private var root: URL!
    private let day0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("heavy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func folder(_ path: String) throws -> String {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    private func print(_ command: String, in cwd: String) -> HeavyRunFingerprint? {
        HeavyRunParser.runs(in: command, cwd: cwd, home: nil).first.flatMap { HeavyRunFingerprint($0) }
    }

    func testAWorktreeSharesTheRunsOfItsProject() throws {
        let app = try folder("main/app")
        _ = try folder("main/.git/worktrees/w")
        let copy = try folder("copies/w/app")
        let gitdir = root.appendingPathComponent("main/.git/worktrees/w")
        try Data("gitdir: \(gitdir.path)\n".utf8).write(to: root.appendingPathComponent("copies/w/.git"))
        try Data("../..\n".utf8).write(to: gitdir.appendingPathComponent("commondir"))

        let main = try XCTUnwrap(print("flutter test", in: app))
        XCTAssertEqual(print("flutter test --no-pub", in: copy), main)
        XCTAssertEqual(print("cd app && flutter test", in: root.appendingPathComponent("copies/w").path), main)
        let other = try XCTUnwrap(print("flutter test", in: root.appendingPathComponent("main").path))
        XCTAssertNotEqual(other.run, main.run)
        XCTAssertEqual(other.words, main.words)
        XCTAssertNotEqual(print("flutter test test/a test/b", in: app)?.words, main.words)
    }

    /// The one run a function of the line makes is remembered as the same
    /// run written out (task 609).
    func testARunByAFunctionIsRememberedAsWrittenOut() throws {
        let app = try folder("main/app")
        let plain = try XCTUnwrap(HeavyRunCall(command: "flutter test test/window", cwd: app, home: nil).fingerprint)
        let line = #"run(){ flutter test "${@:2}" > $1.log; }; run win test/window"#
        XCTAssertEqual(HeavyRunCall(command: line, cwd: app, home: nil).fingerprint, plain)
    }

    func testScriptsOfOneNameAreTwoRuns() throws {
        _ = try folder("main/.git")
        let main = root.appendingPathComponent("main").path
        _ = try folder("main/client")
        _ = try folder("main/server")
        let client = try XCTUnwrap(print("./client/check.sh", in: main))
        XCTAssertNotEqual(print("./server/check.sh", in: main)?.run, client.run)
        XCTAssertNotEqual(print("check.sh", in: main)?.run, client.run)
        for same in ["client/check.sh", "\(main)/client/check.sh", "server/../client/check.sh"] {
            XCTAssertEqual(print(same, in: main), client, same)
        }
        // As the queue is handed the same command.
        XCTAssertEqual(
            HeavyRunParser.runs(ofWrapped: ["./client/check.sh"], cwd: main, home: nil).first.flatMap { HeavyRunFingerprint($0) },
            client)
    }

    func testAPackageOfItsOwnFolder() throws {
        _ = try folder("main/.git")
        let main = root.appendingPathComponent("main").path
        _ = try folder("main/native")
        XCTAssertNotEqual(print("env -C native flutter test", in: main)?.run, print("flutter test", in: main)?.run)
        XCTAssertEqual(
            print("env -C native flutter test", in: main), try XCTUnwrap(print("cd native && flutter test", in: main)))
    }

    func testAFolderReachedByALinkIsTheSame() throws {
        let app = try folder("p")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: app))
        XCTAssertEqual(print("make", in: link.path), try XCTUnwrap(print("make", in: app)))
    }

    func testARunWithoutAPlaceHasNone() throws {
        XCTAssertNil(print("cd $X && flutter test", in: root.path))
        XCTAssertNil(print("cd nowhere && flutter test", in: root.path))
        XCTAssertNil(print("python3 -", in: root.path))
    }

    private func made(_ number: Int) -> HeavyRunFingerprint {
        HeavyRunFingerprint(run: String(format: "%032x", number), words: String(format: "%032x", 0))
    }

    func testTheLastMeasureCounts() {
        var memory = HeavyRunMemory()
        XCTAssertNil(memory.verdict(of: made(1)))
        XCTAssertTrue(memory.record(.light, of: made(1), at: day0))
        XCTAssertFalse(memory.record(.light, of: made(1), at: day0))
        XCTAssertTrue(memory.record(.heavy, of: made(1), at: day0))
        XCTAssertEqual(memory.verdict(of: made(1)), .heavy)
        XCTAssertTrue(memory.record(.light, of: made(1), at: day0))
        XCTAssertEqual(memory.verdict(of: made(1)), .light)
    }

    func testTheOldAndTheMostGo() {
        var memory = HeavyRunMemory()
        memory.record(.heavy, of: made(1), at: day0)
        memory.record(.heavy, of: made(2), at: day0.addingTimeInterval(59 * 86_400))
        XCTAssertEqual(memory.verdict(of: made(1)), .heavy)
        memory.record(.heavy, of: made(3), at: day0.addingTimeInterval(60 * 86_400))
        XCTAssertNil(memory.verdict(of: made(1)))
        XCTAssertEqual(memory.verdict(of: made(2)), .heavy)
        for number in 10..<(10 + HeavyRunMemory.keptRuns) {
            memory.record(.light, of: made(number), at: day0.addingTimeInterval(61 * 86_400))
        }
        XCTAssertEqual(memory.entries.count, HeavyRunMemory.keptRuns)
        XCTAssertNil(memory.verdict(of: made(2)))
    }

    func testTheFile() throws {
        var memory = HeavyRunMemory()
        memory.record(.heavy, of: made(1), at: day0)
        memory.record(.light, of: made(2), at: day0)
        try memory.write(boxes: root)
        XCTAssertEqual(HeavyRunMemory.read(boxes: root), memory)

        let file = HeavyRunMemory.url(boxes: root)
        try Data("saqlume heavy-runs 2\n\(made(1).run) heavy 1\n".utf8).write(to: file)
        XCTAssertEqual(HeavyRunMemory.read(boxes: root), HeavyRunMemory())
        try Data([0xFF, 0xFE, 0x00]).write(to: file)
        XCTAssertEqual(HeavyRunMemory.read(boxes: root), HeavyRunMemory())
        try Data("\(HeavyRunMemory.header)\nx heavy 1\n\(made(1).run) odd 1\n\(made(2).run) light 7\n".utf8).write(to: file)
        XCTAssertEqual(HeavyRunMemory.read(boxes: root).entries.count, 1)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(HeavyRunMemory.read(boxes: root), HeavyRunMemory())
    }
}
