import Foundation
import XCTest

@testable import SaqlumeCore

/// The asks about settings under the owner's lock, by themselves (task 560).
final class SettingAsksTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let commands = "agents.run_commands"
    private let pictures = "agents.take_pictures"
    private lazy var keys = [commands, pictures, "agents.watch"]

    private func session(_ row: String) -> SettingAsk.Session {
        SettingAsk.Session(row: row, name: row, cwd: nil, holder: "claude \(row)", process: nil)
    }

    func testASessionHasOneAsk() {
        var asks = SettingAsks(mark: "m")
        let first = asks.ask(commands, to: .text("allow"), by: session("a"), why: "one", at: now)
        let same = asks.ask(commands, to: .text("allow"), by: session("a"), why: "two", at: now + 5)
        XCTAssertEqual(same, first)
        let other = asks.ask(commands, to: .text("allow"), by: session("b"), why: "three", at: now + 6)
        XCTAssertNotEqual(other.id, first.id)
        let next = asks.ask(pictures, to: .text("allow"), by: session("a"), why: "four", at: now + 7)
        XCTAssertNotEqual(next.id, first.id)
        XCTAssertEqual(asks.all, [other, next])
        XCTAssertNil(asks[first.id])
        XCTAssertEqual(asks.waiting(of: "a"), next)
    }

    /// A Codex thread is itself on whatever row, and the next thread of its
    /// window is another session on the row it left.
    func testACodexThreadTakesItsAskToAnotherRow() {
        func thread(_ id: String, on row: String) -> SettingAsk.Session {
            SettingAsk.Session(row: row, name: nil, cwd: nil, holder: "codex \(id)", process: nil)
        }
        var asks = SettingAsks(mark: "m")
        let old = asks.ask(commands, to: .text("allow"), by: thread("old", on: "window"), why: "one", at: now)
        let new = asks.ask(commands, to: .text("allow"), by: thread("new", on: "window"), why: "two", at: now + 1)
        XCTAssertNotEqual(new.id, old.id)
        XCTAssertEqual(new.why, "two")
        asks.follow { $0.session?.holder == "codex old" ? "server" : $0.session?.row }
        XCTAssertEqual(asks.all.map(\.id), [old.id, new.id])
        XCTAssertEqual(asks.all.map { $0.session?.row }, ["server", "window"])
        let again = asks.ask(commands, to: .text("allow"), by: thread("old", on: "server"), why: "three", at: now + 2)
        XCTAssertEqual(again.id, old.id)
    }

    func testALineWrittenOtherwiseIsAnotherAsk() {
        var asks = SettingAsks(mark: "m")
        asks.offer([commands: .text("allow"), pictures: .text("deny")], keys: keys, at: now)
        let first = asks.all
        XCTAssertEqual(first.map(\.key), [commands, pictures])
        asks.offer([commands: .text("deny"), pictures: .text("deny")], keys: keys, at: now + 5)
        XCTAssertEqual(asks.all.map(\.key), [pictures, commands], "the one that stands is the older")
        XCTAssertEqual(asks.all.first, first.last)
        XCTAssertNotEqual(asks.all.last?.id, first.first?.id)
        asks.offer([:], keys: keys, at: now + 9)
        XCTAssertEqual(asks.all, [])
    }

    /// While the answer is under way the file still says what it said.
    func testAnAnsweredOfferIsNotOfferedAgainMeanwhile() throws {
        var asks = SettingAsks(mark: "m")
        let offered = [commands: SettingValue.text("allow")]
        asks.offer(offered, keys: keys, at: now)
        let id = try XCTUnwrap(asks.all.first?.id)
        let ask = try XCTUnwrap(asks.take(id))
        XCTAssertNil(asks.take(id), "a second press")
        asks.offer(offered, keys: keys, at: now)
        XCTAssertEqual(asks.all, [])
        asks.answered(ask, failed: true)
        asks.offer(offered, keys: keys, at: now)
        XCTAssertEqual(asks.all.map(\.id), [id])
    }

    func testAnAnswerThatFailedLeavesTheAskWaiting() throws {
        var asks = SettingAsks(mark: "m")
        let ask = asks.ask(commands, to: .text("allow"), by: session("a"), why: "one", at: now)
        _ = asks.take(ask.id)
        asks.answered(ask, failed: true)
        XCTAssertEqual(asks.all, [ask])

        _ = asks.take(ask.id)
        let next = asks.ask(pictures, to: .text("allow"), by: session("a"), why: "two", at: now)
        asks.answered(ask, failed: true)
        XCTAssertEqual(asks.all, [next])
    }

    func testWhatIsSoAlreadyAndWhoIsGoneLeave() {
        var asks = SettingAsks(mark: "m")
        let first = asks.ask(commands, to: .text("allow"), by: session("a"), why: "one", at: now)
        let second = asks.ask(commands, to: .text("deny"), by: session("b"), why: "one", at: now)
        XCTAssertEqual(asks.settle { _ in .text("allow") }, [first])
        XCTAssertEqual(asks.all, [second])
        asks.offer([pictures: .text("deny")], keys: keys, at: now)
        asks.follow { $0.session?.row == "a" ? "a" : nil }
        XCTAssertEqual(asks.all.map(\.key), [pictures])
    }

    func testSoManyRefusalsAreKept() {
        var locks = SettingLocks()
        for number in 0..<70 {
            locks.refuse(RefusedSetting(
                holder: "claude \(number)", process: nil, key: commands, value: .string("allow"), at: now))
        }
        XCTAssertEqual(locks.refused.count, SettingLocks.refusedKept)
        XCTAssertEqual(locks.refused.first?.holder, "claude 6")
    }
}
