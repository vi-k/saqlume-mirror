import XCTest
@testable import SaqlumeCore

/// How a run noticed heavy is found among its session's Bash calls (task
/// 463), and what of a call leaves the bridge.
final class HeavyRunCallsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func made(_ number: Int) -> HeavyRunFingerprint {
        HeavyRunFingerprint(run: String(format: "%032x", number), words: String(format: "%032x", 1_000 + number))
    }

    private func calls(_ list: [(TimeInterval, HeavyRunFingerprint?)]) -> HeavyRunCalls {
        var calls = HeavyRunCalls()
        for (at, run) in list {
            calls.note(HeavyRunCall(run), vendor: .claude, sessionID: "S", at: start.addingTimeInterval(at))
        }
        return calls
    }

    private func found(_ calls: HeavyRunCalls, _ root: HeavyRunCalls.Root, at: TimeInterval) -> HeavyRunFingerprint? {
        calls.run(vendor: .claude, sessionID: "s", root: root, started: start.addingTimeInterval(at))
    }

    func testAShellIsFoundByItsWords() {
        let heard = calls([(0, made(1)), (100, made(2)), (100.1, nil), (200, made(1))])
        XCTAssertEqual(found(heard, .shell(words: made(1).words), at: 101), made(1))
        XCTAssertEqual(found(heard, .shell(words: made(2).words), at: 100.2), made(2))
        XCTAssertEqual(found(heard, .shell(words: made(2).words), at: 99.6), made(2), "stamped after the process")
        XCTAssertNil(found(heard, .shell(words: made(2).words), at: 99))
        XCTAssertNil(found(heard, .shell(words: nil), at: 300))
        XCTAssertNil(heard.run(vendor: .codex, sessionID: "s", root: .shell(words: made(1).words), started: start))
    }

    func testAProgramIsTheLastCallAloneAndNotAnOldOne() {
        let heard = calls([(0, made(1)), (100, made(2)), (100.5, made(3)), (200, nil), (300, made(4))])
        XCTAssertEqual(found(heard, .program, at: 1), made(1))
        XCTAssertNil(found(heard, .program, at: 11), "the owner's own command, maybe")
        XCTAssertNil(found(heard, .program, at: 101), "two calls at once")
        XCTAssertNil(found(heard, .program, at: 201), "a call with several runs")
        XCTAssertNil(found(heard, .program, at: 299), "its own call came late")
    }

    func testOnlyTheLastCallsAreKept() {
        var heard = calls((0...HeavyRunCalls.keptCalls).map { (Double($0) * 10, made($0)) })
        XCTAssertNil(found(heard, .shell(words: made(0).words), at: 5_000))
        XCTAssertEqual(found(heard, .shell(words: made(1).words), at: 5_000), made(1))
        heard.drop(vendor: .claude, sessionID: "s")
        XCTAssertNil(found(heard, .shell(words: made(1).words), at: 5_000))
    }

    // MARK: - The event

    private func event(_ command: Any?, tool: String = "Bash", name: String = "PreToolUse") throws -> HookEvent {
        var input: [String: Any] = [:]
        input["command"] = command
        return try HookSanitizer.sanitize(
            vendor: .claude, input: JSONSerialization.data(withJSONObject: [
                "session_id": "s", "cwd": NSTemporaryDirectory(), "hook_event_name": name, "tool_name": tool,
                "tool_input": input,
            ] as [String: Any]),
            receivedAt: start)
    }

    func testABashCallCarriesItsOneRunAsFingerprints() throws {
        let one = try event("flutter pub get && TOKEN=secret flutter test > log.txt")
        let run = try XCTUnwrap(one.run?.fingerprint)
        XCTAssertEqual(try event("flutter test").run?.fingerprint, run)
        let sent = String(decoding: try JSONEncoder().encode(try one.payload()), as: UTF8.self)
        for word in ["flutter", "secret", "log.txt"] { XCTAssertFalse(sent.contains(word), sent) }

        for command in ["ls", "flutter test; dart test", "python3 - <<'E'\n1\nE", "cd $X && dart test"] {
            XCTAssertEqual(try event(command).run, HeavyRunCall(nil), command)
        }
        XCTAssertEqual(try event(nil).run, HeavyRunCall(nil))
        XCTAssertNil(try event("flutter test", tool: "Read").run)
        XCTAssertNil(try event("flutter test", name: "PostToolUse").run)
    }

    func testTheHelpersDoorTakesTheFieldInItsShapeAlone() throws {
        var payload = try event("flutter test").payload()
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .hookEvent, payload: payload))
        payload["run"] = .object([:])
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .hookEvent, payload: payload))
        for bad: JSONValue in [
            .object(["run": .string(made(1).run)]),
            .object(["run": .string("flutter test"), "words": .string(made(1).words)]),
        ] {
            payload["run"] = bad
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .hookEvent, payload: payload), "\(bad)")
        }
        var other = try event("flutter test", name: "PostToolUse").payload()
        other["run"] = .object([:])
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .hookEvent, payload: other))
    }
}
