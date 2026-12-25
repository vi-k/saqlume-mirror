import Foundation
import XCTest

@testable import SaqlumeCore

/// The notes a session is left about its heavy run past the queue (task
/// 150, design §4).
final class LoadRunNoticesTests: XCTestCase {
    private static let key = ProcessIdentity(pid: 6_000, startTime: 1_000, uid: 501)

    private static func note(_ why: LoadRunWhy, thread: String? = nil, command: [String] = ["flutter", "test"],
        cores: Double = 11.6, wanted: Double? = nil)
        -> LoadRunNote
    {
        LoadRunNote(
            key: key, naming: LoadRunNaming(session: "row-1", thread: thread), command: command, cores: cores,
            wanted: wanted ?? cores, minutes: 3, why: why)
    }

    /// Each reason in each language: the helper's observation, never the
    /// owner's word, with the command, the cores rounded, the Mac's cores
    /// and the minutes in it.
    func testEachNoteSaysItIsTheHelpersObservationWithTheRunsMeasures() {
        for why in LoadRunWhy.allCases {
            let english = LoadRunNotices.text(Self.note(why), of: 14, in: .en)
            XCTAssertTrue(english.hasPrefix("Saqlume noticed (the helper's observation, not the owner's word):"), english)
            XCTAssertTrue(english.contains("`flutter test` has used about 12 of"), english)
            XCTAssertTrue(english.contains("14 cores for 3 min"), english)
            let russian = LoadRunNotices.text(Self.note(why), of: 14, in: .ru)
            XCTAssertTrue(russian.hasPrefix("Saqlume заметил (наблюдение helper, а не слово владельца):"), russian)
            XCTAssertTrue(russian.contains("`flutter test` ест около 12 из 14 ядер"), russian)
            XCTAssertTrue(russian.contains("3 мин"), russian)
            for text in [english, russian] {
                XCTAssertFalse(text.contains("Saqlume: the owner"), text)
                XCTAssertFalse(text.contains("\n"), text)
            }
        }
    }

    /// A run a busy Mac starves got two cores of fourteen, which alone reads
    /// as a light one: the note says what it would take. A little waiting, as
    /// on any Mac, is not worth a word (task 462).
    func testANoteOfAStarvedRunSaysWhatItWouldTake() {
        for why in LoadRunWhy.allCases {
            let starved = Self.note(why, cores: 1.8, wanted: 6.6)
            let english = LoadRunNotices.text(starved, of: 14, in: .en)
            XCTAssertTrue(english.contains("14 cores (it would take about 7 if they were free) for 3 min"), english)
            let russian = LoadRunNotices.text(starved, of: 14, in: .ru)
            XCTAssertTrue(russian.contains("ест около 2 из 14 ядер"), russian)
            XCTAssertTrue(russian.contains(" (взял бы около 7, будь они свободны) уже 3 мин"), russian)
            let fed = LoadRunNotices.text(Self.note(why, cores: 7, wanted: 8), of: 14, in: .en)
            XCTAssertFalse(fed.contains("would take"), fed)
        }
    }

    /// The reasons say what is the session's to do: a run without the
    /// wrapper is told how to queue the next one; one the sandbox kept from
    /// the socket hears it is the owner's setting; one the helper did not
    /// answer, that the next goes as usual.
    func testEachReasonSaysWhatIsTheSessionsToDo() {
        let bare = LoadRunNotices.text(Self.note(.noWrapper), of: 14, in: .en)
        XCTAssertTrue(bare.contains(#""$SAQLUME_RUN_BIN" -- <command>"#), bare)
        XCTAssertTrue(bare.contains(HostWords.current.runPath + "."), bare)
        XCTAssertTrue(bare.contains("If it is the run you meant, let it finish"), bare)
        XCTAssertTrue(bare.contains("If it is not (the whole suite in place of some files), stop it."), bare)
        let sandbox = LoadRunNotices.text(Self.note(.sandbox), of: 14, in: .ru)
        XCTAssertTrue(sandbox.contains("Это настройка песочницы владельца (README saqlume, «Heavy runs»)"), sandbox)
        let unanswered = LoadRunNotices.text(Self.note(.notQueued), of: 14, in: .en)
        XCTAssertTrue(unanswered.contains("as the helper did not answer it then"), unanswered)
        XCTAssertFalse(unanswered.contains("$SAQLUME_RUN_BIN"), unanswered)
    }

    /// Only the command's first 80 characters are quoted.
    func testALongCommandIsCutToEightyCharacters() {
        let long = ["swift", "test", "--filter", String(repeating: "A", count: 200)]
        let text = LoadRunNotices.text(Self.note(.noWrapper, command: long), of: 14, in: .en)
        let quoted = String(long.joined(separator: " ").prefix(80))
        XCTAssertTrue(text.contains("`\(quoted)` has used"), text)
    }

    /// A command of codex's shared server goes to the thread that named it,
    /// with no process; any other to the conversation of the session's hook
    /// and its root; a session that names none yet is told nothing.
    func testTheNoteGoesWhereTheBridgeReadsIt() throws {
        let root = ProcessIdentity(pid: 4_242, startTime: 900, uid: 501)
        let sessions = [
            "row-1": LoadRunSession(id: "row-1", vendor: .claude, root: root, conversation: "conv-1"),
            "row-2": LoadRunSession(id: "row-2", vendor: .codex, root: root),
        ]
        let thread = "019a0000-0000-7000-8000-000000000150"
        let threaded = try XCTUnwrap(LoadRunNotices.addressee(of: Self.note(.sandbox, thread: thread), sessions: [:]))
        XCTAssertEqual(threaded.holder, .session(vendor: .codex, sessionID: thread))
        XCTAssertNil(threaded.process)
        let direct = try XCTUnwrap(LoadRunNotices.addressee(of: Self.note(.noWrapper), sessions: sessions))
        XCTAssertEqual(direct.holder, .session(vendor: .claude, sessionID: "conv-1"))
        XCTAssertEqual(direct.process, root)
        let unnamed = LoadRunNote(
            key: Self.key, naming: LoadRunNaming(session: "row-2", thread: nil), command: ["make"], cores: 9,
            wanted: 9, minutes: 2, why: .noWrapper)
        XCTAssertNil(LoadRunNotices.addressee(of: unnamed, sessions: sessions))
    }
}
