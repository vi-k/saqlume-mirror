import Foundation
import XCTest
@testable import SaqlumeCore

/// The grant for the lid's flag is asked through `sudo -l`, a child process
/// of up to five seconds. The flag asked it on every raise, twice a cycle,
/// on the helper's actor: 0.29 s in fifteen on 2026-11-18 while every route
/// waited. The answer is known now and asked again beside the cycle.
final class RememberedSleepGrantTests: XCTestCase {
    func testTheFirstQuestionIsAskedAndTheNextAreRemembered() {
        let fixture = GrantFixture()

        XCTAssertTrue(fixture.grant.isGranted())
        XCTAssertTrue(fixture.grant.isGranted())
        fixture.clock.advance(by: RememberedSleepGrant.freshFor - 1)
        XCTAssertTrue(fixture.grant.isGranted())

        XCTAssertEqual(fixture.inner.asked, 1)
        XCTAssertTrue(fixture.later.isEmpty)
    }

    /// Past its time the answer is still given at once, and asked again
    /// beside the caller: the next question after that has the new answer.
    func testAnOldAnswerIsGivenAndAskedAgainAside() {
        let fixture = GrantFixture()
        XCTAssertTrue(fixture.grant.isGranted())
        fixture.inner.granted = false
        fixture.clock.advance(by: RememberedSleepGrant.freshFor)

        XCTAssertTrue(fixture.grant.isGranted(), "the old answer, not a wait")
        XCTAssertTrue(fixture.grant.isGranted())
        XCTAssertEqual(fixture.inner.asked, 1, "nothing asked on the caller")
        XCTAssertEqual(fixture.later.count, 1, "asked aside once, not once a question")

        fixture.runLater()
        XCTAssertEqual(fixture.inner.asked, 2)
        XCTAssertFalse(fixture.grant.isGranted())
        XCTAssertEqual(fixture.inner.asked, 2)
    }

    /// A write that failed may mean the grant went away: the next question
    /// asks rather than trusting what was known.
    func testAFailedWriteForgetsTheAnswer() {
        let fixture = GrantFixture()
        XCTAssertTrue(fixture.grant.isGranted())
        fixture.inner.granted = false
        fixture.inner.failure = SystemSleepFlagError.commandRejected("no")

        XCTAssertThrowsError(
            try fixture.grant.write(disabled: true, started: { _ in }) { _ in }
        )

        XCTAssertFalse(fixture.grant.isGranted())
        XCTAssertEqual(fixture.inner.asked, 2)
    }

    func testAWriteGoesThrough() throws {
        let fixture = GrantFixture()

        try fixture.grant.write(disabled: true, started: { _ in }) { _ in }
        try fixture.grant.write(disabled: false, started: { _ in }) { _ in }

        XCTAssertEqual(fixture.inner.writes, [true, false])
    }
}

private final class GrantFixture: @unchecked Sendable {
    let inner = CountingSleepDisableWriter()
    let clock = GrantClock()
    private let lock = NSLock()
    private var pending: [@Sendable () -> Void] = []
    var later: [@Sendable () -> Void] { lock.withLock { pending } }
    lazy var grant = RememberedSleepGrant(
        asking: inner,
        now: { [clock] in clock.now },
        aside: { [weak self] work in self?.lock.withLock { self?.pending.append(work) } }
    )

    func runLater() {
        let work = lock.withLock { defer { pending = [] }; return pending }
        work.forEach { $0() }
    }
}

private final class GrantClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 2_000_000_000)
    var now: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private final class CountingSleepDisableWriter: SleepDisableWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var _granted = true
    private var _asked = 0
    private var _writes: [Bool] = []
    private var _failure: Error?

    var granted: Bool {
        get { lock.withLock { _granted } }
        set { lock.withLock { _granted = newValue } }
    }
    var failure: Error? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }
    var asked: Int { lock.withLock { _asked } }
    var writes: [Bool] { lock.withLock { _writes } }

    func isGranted() -> Bool {
        lock.withLock {
            _asked += 1
            return _granted
        }
    }

    func write(
        disabled: Bool,
        started: (Int32) -> Void,
        ended: @escaping @Sendable (LateSleepWrite) -> Void
    ) throws {
        if let failure { throw failure }
        lock.withLock { _writes.append(disabled) }
    }
}
