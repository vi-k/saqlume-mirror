import XCTest

@testable import SaqlumeCore

/// The settings file on disk and the journal beside it (task 558).
final class SettingsJournalTests: XCTestCase {
    private var data: URL!
    private let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
    private let noon = Date(timeIntervalSince1970: 1_800_000_000.75)

    override func setUpWithError() throws {
        data = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: data) }

    private var file: URL { data.appendingPathComponent(SettingsFile.name) }
    private var journal: URL { data.appendingPathComponent(SettingsJournal.name) }

    private func write(_ text: String, to url: URL? = nil) throws {
        try Data(text.utf8).write(to: url ?? file)
    }

    private func text(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }

    private func change(_ now: Int?, was: Int? = nil, key: String = "runs.at_once") -> SettingChange {
        SettingChange(
            at: noon, key: key, was: was.map(SettingValue.integer), now: now.map(SettingValue.integer),
            by: .session(id: "claude 1", name: "sq#1", words: "пусть идут три", wordsAt: noon))
    }

    // MARK: - Who asked and what was refused

    func testWhoAskedAndWhatWasRefusedAreKept() throws {
        var journal = SettingsJournal(data: data)
        let agreed = SettingChange(
            at: noon, key: "agents.run_commands", was: nil, now: .text("allow"), by: .window,
            askedBy: .session(id: "claude 1", name: "sq#1"))
        let refused = SettingChange(
            at: noon, key: "agents.watch", was: nil, now: nil, by: .window, askedBy: .file, refused: .flag(false))
        try journal.add(agreed)
        try journal.add(refused)
        XCTAssertEqual(SettingsJournal(data: data).changes, [agreed, refused])
        // Neither puts a setting under the lock in force.
        XCTAssertEqual(SettingsJournal(data: data).inForce(catalog), [:])
        XCTAssertTrue(try text(journal.url).contains(#""refused":false"#))
    }

    // MARK: - The file

    func testAFileIsMadeForItsOwnerAlone() throws {
        try SettingsStore(data: data).change { _ in Data("a\n".utf8) }
        XCTAssertEqual(try text(file), "a\n")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: data.path), [SettingsFile.name])
    }

    func testNothingNewWritesNothing() throws {
        try SettingsStore(data: data).change { $0 }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnEditWithinAWriteIsNotLost() throws {
        try write("one\n")
        var calls = 0
        try SettingsStore(data: data).change { old in
            calls += 1
            if calls == 1 { try? Data("one\ntwo\n".utf8).write(to: self.file) }
            return old + Data("mine\n".utf8)
        }
        XCTAssertEqual(try text(file), "one\ntwo\nmine\n")
        XCTAssertEqual(calls, 2)
    }

    func testAFileThatKeepsChangingIsLeftAlone() throws {
        try write("0")
        var calls = 0
        XCTAssertThrowsError(try SettingsStore(data: data).change { old in
            calls += 1
            try? Data(String(repeating: "x", count: calls + 1).utf8).write(to: self.file)
            return old + Data("mine".utf8)
        }) { XCTAssertEqual($0 as? SettingsStore.Failure, .busy) }
        XCTAssertEqual(try text(file), "xxxx")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: data.path), [SettingsFile.name])
    }

    func testALinkStaysALink() throws {
        let kept = data.appendingPathComponent("dotfiles")
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try write("one\n", to: kept.appendingPathComponent("mine.conf"))
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "dotfiles/mine.conf")
        try SettingsStore(data: data).change { $0 + Data("two\n".utf8) }
        XCTAssertEqual(try text(kept.appendingPathComponent("mine.conf")), "one\ntwo\n")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: file.path), "dotfiles/mine.conf")
    }

    func testWhatIsNoSettingsFileIsNeitherReadNorReplaced() throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let store = SettingsStore(data: data)
        XCTAssertEqual(store.read(), .trouble(.notAFile))
        XCTAssertThrowsError(try store.change { _ in Data("a".utf8) }) {
            XCTAssertEqual($0 as? SettingsStore.Failure, .trouble(.notAFile))
        }
        try FileManager.default.removeItem(at: file)
        try Data(count: SettingsStore.maximumBytes + 1).write(to: file)
        XCTAssertEqual(store.read(), .trouble(.tooLarge))
    }

    // MARK: - The journal

    func testAChangeReadsBackAsItWas() throws {
        var written = SettingsJournal(data: data)
        try written.add(change(3))
        try written.add(SettingChange(at: noon, key: "look.theme", was: .text("dark"), now: nil, by: .file))
        XCTAssertEqual(SettingsJournal(data: data).changes, written.changes)
        XCTAssertEqual(try text(journal).split(separator: "\n").count, 2)
        let attributes = try FileManager.default.attributesOfItem(atPath: journal.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testALongMessageIsCut() {
        let long = SettingChange(
            at: noon, key: "a.b", was: nil, now: nil,
            by: .session(id: "1", name: nil, words: String(repeating: "я", count: 900), wordsAt: noon))
        guard case let .session(_, _, words, _) = long.by else { return XCTFail("no session") }
        XCTAssertEqual(words.count, SettingChange.longestWords)
        XCTAssertTrue(words.hasSuffix("…"))
    }

    func testASpoiledLineOfTheJournalIsPassedOver() throws {
        var written = SettingsJournal(data: data)
        try written.add(change(3))
        try write(try text(journal) + "{\"at\":\n" + "{\"key\":\"runs", to: journal)
        var again = SettingsJournal(data: data)
        XCTAssertEqual(again.changes, written.changes)
        // Cut off in the middle of a line, it takes the next one whole.
        try again.add(change(4, was: 3))
        XCTAssertEqual(SettingsJournal(data: data).changes, again.changes)
    }

    func testTheOldestGoButTheLastOfEachSettingStays() throws {
        var written = SettingsJournal(data: data)
        try written.add(change(7, key: "sleep.minutes"))
        for index in 0..<SettingsJournal.longest { try written.add(change(index % 2 + 3)) }
        XCTAssertEqual(written.changes.count, SettingsJournal.kept + 1)
        XCTAssertEqual(written.last(of: "sleep.minutes")?.now, .integer(7))
        XCTAssertEqual(SettingsJournal(data: data).changes, written.changes)
    }

    func testAJournalNotWrittenIsMadeUpForByTheNextChange() throws {
        var written = SettingsJournal(data: data)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        XCTAssertThrowsError(try written.add(change(3)))
        try FileManager.default.removeItem(at: journal)
        try written.add(change(4, was: 3))
        XCTAssertEqual(SettingsJournal(data: data).changes.map(\.now), [.integer(3), .integer(4)])
    }

    // MARK: - With no helper to ask

    func testTheValuesAreReadWithNoHelper() throws {
        XCTAssertEqual(SettingsReading.effective(data: data, catalog: catalog)[.runsAtOnce], 2)
        try write("runs.at_once = 5\n")
        XCTAssertEqual(SettingsReading.effective(data: data, catalog: catalog)[.runsAtOnce], 5)
    }

    func testASpoiledLineLeavesWhatTheJournalSaysWasInForce() throws {
        var written = SettingsJournal(data: data)
        try written.add(change(3))
        for spoiled in ["runs.at_once = 40\n", "runs.at_once = \n"] {
            try write(spoiled)
            XCTAssertEqual(SettingsReading.effective(data: data, catalog: catalog)[.runsAtOnce], 3, spoiled)
        }
        // A value this computer no longer allows is none.
        try written.add(change(30, was: 3))
        XCTAssertEqual(SettingsReading.effective(data: data, catalog: catalog)[.runsAtOnce], 2)
    }
}
