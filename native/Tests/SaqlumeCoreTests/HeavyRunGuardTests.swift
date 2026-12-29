import XCTest
@testable import SaqlumeCore

/// The guard of the queue of heavy runs in the bridge (task 463): what it
/// refuses, what it asks the helper, and when it says nothing.
final class HeavyRunGuardTests: XCTestCase {
    private let session = "0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"
    private var folder: String!

    override func setUpWithError() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("heavy-guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folder = url.path
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }

    private static let queued = JSONValue.object(["verdict": .string("deny")])

    private func heavy(
        _ line: any DeviceGuardLine, memory: HeavyRunMemory = HeavyRunMemory(),
        environment: [String: String] = [:], language: AppLanguage.Resolved = .ru, wrapper: Bool = true
    ) -> HeavyRunGuard {
        HeavyRunGuard(
            line: line, environment: environment, memory: { memory }, language: { language },
            hasWrapper: { wrapper })
    }

    private func refusal(
        _ command: String, answer: JSONValue? = queued, memory: HeavyRunMemory = HeavyRunMemory(),
        environment: [String: String] = [:], wrapper: Bool = true
    ) -> String? {
        heavy(StubDeviceGuardLine(answer: answer), memory: memory, environment: environment, wrapper: wrapper)
            .refusal(vendor: .claude, sessionID: session, process: nil, command: command, cwd: folder)
    }

    private func memory(_ verdict: HeavyRunMemory.Verdict, of command: String) throws -> HeavyRunMemory {
        var memory = HeavyRunMemory()
        let run = try XCTUnwrap(HeavyRunParser.runs(in: command, cwd: folder, home: nil).first)
        memory.record(verdict, of: try XCTUnwrap(HeavyRunFingerprint(run)), at: Date())
        return memory
    }

    func testAListedRunIsRefusedWithTheWayToRunIt() throws {
        let text = try XCTUnwrap(refusal("flutter test > ../t20.txt 2>&1; tail -3 ../t20.txt"))
        XCTAssertTrue(text.hasPrefix("Saqlume (правило очереди, а не слово владельца): команда не запущена."), text)
        XCTAssertTrue(text.contains(#""$SAQLUME_RUN_BIN" --label <что> -- flutter test;"#), text)
        XCTAssertTrue(text.contains(HostWords.current.runPath), text)
        XCTAssertTrue(text.hasSuffix("# saqlume: light"), text)
        XCTAssertFalse(text.contains("t20.txt"), text)
    }

    /// A list the line does not show may be empty: the session hears why,
    /// and the way to run it (task 497).
    func testARunWithASubstitutedListIsRefusedWithItsReason() throws {
        let text = try XCTUnwrap(refusal("for p in a b; do (flutter test $(cat md_$p) > $p.log) & done"))
        XCTAssertTrue(text.contains("`flutter test $(cat md_$p)` — тяжёлый прогон (список файлов подставлен"), text)
        XCTAssertTrue(text.contains(#""$SAQLUME_RUN_BIN" --label <что> -- flutter test $(cat md_$p);"#), text)
        XCTAssertNil(refusal("flutter test $(cat list) # saqlume: light"))
        XCTAssertNil(refusal("F='test/a test/b'; flutter test $F"))
    }

    /// The words a run is known by are no command to repeat.
    func testTheRefusalQuotesTheCommandAsWritten() throws {
        let ways = [
            "./gradlew assembleDebug": #""$SAQLUME_RUN_BIN" --label <что> -- ./gradlew assembleDebug;"#,
            "fvm flutter test --no-pub": #""$SAQLUME_RUN_BIN" --label <что> -- fvm flutter test --no-pub;"#,
            "python3 -m pytest -q | tail": #""$SAQLUME_RUN_BIN" --label <что> -- python3 -m pytest -q;"#,
            "TZ=UTC flutter test": #": TZ=UTC "$SAQLUME_RUN_BIN" --label <что> -- flutter test;"#,
            "flutter build apk --dart-define=T=$TOKEN":
                #""$SAQLUME_RUN_BIN" --label <что> -- flutter build apk --dart-define=T=$TOKEN;"#,
            "flutter build apk --dart-define=T=\(String(repeating: "x", count: 400))":
                #""$SAQLUME_RUN_BIN" --label <что> -- <команда>;"#,
        ]
        for (command, way) in ways {
            let text = try XCTUnwrap(refusal(command), command)
            XCTAssertTrue(text.contains(way), text)
        }
    }

    /// The refusal of the queue sends a command to the wrapper: the phones
    /// are asked for it there.
    func testThePhonesAreAskedForACommandUnderTheWrapper() throws {
        let phones = StubDeviceGuardLine(answer: .object(["verdict": .string("deny"), "reason": .string("held")]))
        let guardian = DeviceGuard(
            line: phones, environment: [:], heavyRuns: heavy(StubDeviceGuardLine(answer: Self.queued)),
            reader: { _ in NoticeReader(ancestors: [], running: { _ in true }, session: nil) })
        let command = "xcodebuild test -scheme R -destination id=00008110-001600DE0E0B801E"
        XCTAssertTrue(try reason(guardian, command).contains("правило очереди"))
        XCTAssertEqual(phones.requests.count, 0)
        XCTAssertEqual(try reason(guardian, "\"$SAQLUME_RUN_BIN\" --label x -- " + command), "saqlume: held")
        XCTAssertEqual(phones.requests.count, 1)
    }

    func testTheMeasureOverrulesTheList() throws {
        XCTAssertNil(refusal("flutter test", memory: try memory(.light, of: "flutter test")))
        XCTAssertNil(refusal("dart test"))
        let measured = try XCTUnwrap(refusal("dart test", memory: try memory(.heavy, of: "dart test")))
        XCTAssertTrue(measured.contains("уже замечен тяжёлым"), measured)
        // One test is let go whatever was measured of the whole.
        XCTAssertNil(refusal("dart test test/a_test.dart", memory: try memory(.heavy, of: "dart test")))
        // Without a place there is no measure, and the list judges.
        XCTAssertNotNil(refusal("cd $X && flutter test", memory: try memory(.light, of: "flutter test")))
    }

    /// What task 609 began with: a run measured heavy went past the queue
    /// when a function of the line started it.
    func testARunMeasuredHeavyIsRefusedThroughAFunctionToo() throws {
        let heavy = try memory(.heavy, of: "TZ=UTC flutter test test/window")
        let function = #"run(){ TZ=UTC flutter test "${@:2}" > /tmp/$1.log 2>&1; }; "#
        let text = try XCTUnwrap(refusal(function + "run panel test/panel & run win test/window & wait", memory: heavy))
        XCTAssertTrue(text.contains("уже замечен тяжёлым"), text)
        XCTAssertTrue(text.contains(#": TZ=UTC "$SAQLUME_RUN_BIN" --label <что> -- flutter test test/window;"#), text)
        XCTAssertNil(refusal(function + "run panel test/panel", memory: heavy))
        XCTAssertNotNil(refusal(function + "run all"))
    }

    func testWhatTheSessionMaySayAndWhereItAlreadyIs() {
        XCTAssertNil(refusal("flutter test # saqlume: light"))
        XCTAssertNil(refusal(#""$SAQLUME_RUN_BIN" --label x -- flutter test"#))
        XCTAssertNil(refusal("flutter test", environment: ["SAQLUME_RUN_PLACE": "t"]))
        XCTAssertNotNil(refusal("flutter test", environment: ["SAQLUME_RUN_PLACE": ""]))
    }

    func testEveryDoubtLetsTheCommandGo() {
        let answers: [JSONValue?] = [nil, .string("deny"), .object([:]), .object(["verdict": .string("allow")])]
        for answer in answers { XCTAssertNil(refusal("flutter test", answer: answer), "\(String(describing: answer))") }
        XCTAssertNil(refusal("flutter test", wrapper: false))
    }

    func testTheHelperIsAskedOnlyForARefusalAndTellsItNothingOfTheCommand() throws {
        let line = StubDeviceGuardLine(answer: Self.queued)
        let process = ProcessIdentity(pid: 4_242, startTime: 7, uid: getuid())
        let guardian = heavy(line)
        for command in ["ls", "dart test", "flutter test # saqlume: light"] {
            _ = guardian.refusal(vendor: .codex, sessionID: session, process: process, command: command, cwd: folder)
        }
        XCTAssertEqual(line.requests.count, 0)
        _ = guardian.refusal(vendor: .codex, sessionID: session, process: process, command: "flutter test", cwd: folder)
        XCTAssertEqual(line.requests, [[
            "vendor": .string("codex"), "session_id": .string(session),
            "process": .object(["pid": .number(4_242), "start_time": .number(7)]),
        ]])
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .checkHeavyRun, payload: line.requests[0]),
            .checkHeavyRun(HeavyRunCheck(vendor: .codex, sessionID: session, process: process)))
        XCTAssertThrowsError(try HelperRouteRequest.decode(
            kind: .checkHeavyRun, payload: ["vendor": .string("codex"), "session_id": .string(session), "x": .null]))
    }

    /// The queue's refusal ends the matter: the phones are not asked, for
    /// the helper would write down an install that never ran. A command the
    /// queue lets go is theirs as before, and its refusal reads as before.
    func testTheQueueIsAskedBeforeThePhones() throws {
        let phones = StubDeviceGuardLine(answer: .object(["verdict": .string("deny"), "reason": .string("held")]))
        let guardian = DeviceGuard(
            line: phones, environment: [:], heavyRuns: heavy(StubDeviceGuardLine(answer: Self.queued), language: .en),
            reader: { _ in NoticeReader(ancestors: [], running: { _ in true }, session: nil) })

        let both = try reason(guardian, "flutter build apk && adb install a.apk")
        XCTAssertTrue(both.hasPrefix("Saqlume (the queue's rule, not the owner's word)"), both)
        XCTAssertEqual(phones.requests.count, 0)

        XCTAssertEqual(try reason(guardian, "adb install a.apk"), "saqlume: held")
        XCTAssertEqual(phones.requests.count, 1)
    }

    /// What a session is told waits in its box whatever the guard says.
    func testANoticeRidesWithTheRefusal() throws {
        let box = LeaseNoticeBox(boxes: URL(fileURLWithPath: folder))
        try box.put("the phone is yours", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], notices: box,
            heavyRuns: heavy(StubDeviceGuardLine(answer: Self.queued)),
            reader: { _ in NoticeReader(ancestors: [], running: { _ in true }, session: nil) })
        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("flutter test")))
        let text = String(decoding: output, as: UTF8.self)
        XCTAssertTrue(text.contains("the phone is yours"), text)
        XCTAssertTrue(text.contains("правило очереди"), text)
    }

    private func reason(_ guardian: DeviceGuard, _ command: String) throws -> String {
        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash(command)), command)
        let read = try JSONSerialization.jsonObject(with: output) as? [String: [String: String]]
        return try XCTUnwrap(read?["hookSpecificOutput"]?["permissionDecisionReason"])
    }

    private func bash(_ command: String) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "session_id": session, "cwd": folder!, "hook_event_name": "PreToolUse", "tool_name": "Bash",
            "tool_input": ["command": command],
        ] as [String: Any])
    }
}
