#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

final class StatusLineBridgeTests: XCTestCase {
    /// 2026-12-03T13:00:00Z: the fixture's windows reset two hours and five
    /// days after it.
    private let receivedAt = Date(timeIntervalSince1970: 1_796_302_800)

    /// Of the whole status line, the session and the two windows: the
    /// percentage as Claude Code says it, fractional or not, and the reset
    /// in whole seconds of Unix time.
    func testTheReportTakesTheSessionAndBothWindowsOfTheStatusLine() throws {
        let report = try XCTUnwrap(StatusLineBridge.report(from: try statusLine(), receivedAt: receivedAt))

        XCTAssertEqual(report.sessionID, "claude-status-line")
        XCTAssertEqual(report.timestamp, receivedAt)
        XCTAssertEqual(report.windows, [
            .fiveHour: RateLimitWindow(
                usedPercentage: 32.5, resetsAt: Date(timeIntervalSince1970: 1_796_310_000)),
            .sevenDay: RateLimitWindow(
                usedPercentage: 57, resetsAt: Date(timeIntervalSince1970: 1_796_720_400)),
        ])
        XCTAssertEqual(
            report.context,
            ContextWindow(usedPercentage: 31, totalInputTokens: 61_234, contextWindowSize: 200_000))
    }

    /// The report names the login of the line's own process, as its
    /// environment picks the store: the numbers are that login's (task 246).
    /// Only the two variables that pick it go into the report.
    func testTheReportNamesTheLoginOfItsOwnEnvironment() throws {
        let environment = [
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/someone/.claude-auth-2",
            "CLAUDE_CONFIG_DIR": "/Users/someone/.claude-work",
            "HOME": "/Users/someone",
        ]
        let login = try XCTUnwrap(StatusLineBridge.login(environment: environment))
        XCTAssertEqual(login, ClaudeLogin(
            storage: "/Users/someone/.claude-auth-2", configDirectory: "/Users/someone/.claude-work"))
        XCTAssertEqual(login.accountSlot, "c2")
        XCTAssertEqual(StatusLineBridge.login(environment: ["HOME": "/Users/someone"]), .unnamed)
        XCTAssertEqual(
            StatusLineBridge.login(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR": ""]), ClaudeLogin(storage: ""))
        // A folder the route would refuse with the whole report names no
        // login: the row names it then.
        XCTAssertNil(StatusLineBridge.login(environment: ["CLAUDE_CONFIG_DIR": "/Users/someone/.claude\n-work"]))
        XCTAssertNil(StatusLineBridge.login(
            environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR": String(repeating: "a", count: 4_097)]))

        let report = try XCTUnwrap(
            StatusLineBridge.report(from: try statusLine(), receivedAt: receivedAt, login: login))
        XCTAssertEqual(report.login, login)
        let frame = try StatusLineBridge.frame(for: report, requestID: "status-line-1")
        let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
        XCTAssertEqual(request.payload["login"], .object([
            "storage": .string("/Users/someone/.claude-auth-2"),
            "config_directory": .string("/Users/someone/.claude-work"),
        ]))
        XCTAssertNil(frame.range(of: Data("HOME".utf8)))
    }

    /// The context of the line: its percentage of the window before the
    /// compaction (Claude Code 2.1.336 and later), clamped to 0…100, the
    /// tokens in it and the whole window. A number of another shape leaves
    /// the context out, and the limits stay.
    func testTheReportTakesTheContextAndLeavesOutOneOfAnotherShape() throws {
        let over = try statusLine(context: [
            "used_percentage": 104.5, "total_input_tokens": 1_050_000, "context_window_size": 1_000_000,
        ])
        XCTAssertEqual(
            try XCTUnwrap(StatusLineBridge.report(from: over, receivedAt: receivedAt)).context,
            ContextWindow(usedPercentage: 100, totalInputTokens: 1_050_000, contextWindowSize: 1_000_000))

        let misread: [[String: Any]] = [
            ["used_percentage": NSNull(), "total_input_tokens": 0, "context_window_size": 200_000],
            ["total_input_tokens": 0, "context_window_size": 200_000],
            ["used_percentage": true, "total_input_tokens": 0, "context_window_size": 200_000],
            ["used_percentage": 10, "total_input_tokens": -1, "context_window_size": 200_000],
            ["used_percentage": 10, "total_input_tokens": 1.5, "context_window_size": 200_000],
            ["used_percentage": 10, "total_input_tokens": 1, "context_window_size": 0],
            ["used_percentage": 10, "total_input_tokens": 1, "context_window_size": "200000"],
            ["used_percentage": 10, "total_input_tokens": 1, "context_window_size": 4_000_000_000_000],
        ]
        for fields in misread {
            let input = try statusLine(context: fields)
            let report = try XCTUnwrap(StatusLineBridge.report(from: input, receivedAt: receivedAt), "\(fields)")
            XCTAssertNil(report.context, "\(fields)")
            XCTAssertEqual(report.windows.count, 2, "\(fields)")
        }
    }

    /// A percentage past either end is clamped to it: the helper reads only
    /// 0…100, and a number Claude Code overshot is still the window full.
    func testAPercentageOutsideTheRangeIsClampedToIt() throws {
        let over = try statusLine { limits in
            limits["five_hour"] = ["used_percentage": 140, "resets_at": 1_796_310_000]
            limits["seven_day"] = ["used_percentage": -3, "resets_at": 1_796_720_400]
        }

        let report = try XCTUnwrap(StatusLineBridge.report(from: over, receivedAt: receivedAt))

        XCTAssertEqual(report.windows[.fiveHour]?.usedPercentage, 100)
        XCTAssertEqual(report.windows[.sevenDay]?.usedPercentage, 0)
    }

    /// A reset no window of the two can have — more than eight days ahead or
    /// more than a day gone — is a number misread, and its window is left
    /// out rather than shown; the other window stays.
    func testAResetOutsideReasonDropsItsWindowAndOnlyIt() throws {
        let day: TimeInterval = 86_400
        for resetsAt in [
            receivedAt.addingTimeInterval(10 * day),
            receivedAt.addingTimeInterval(-2 * day),
        ] {
            let far = try statusLine { limits in
                limits["seven_day"] = [
                    "used_percentage": 57, "resets_at": Int(resetsAt.timeIntervalSince1970),
                ]
            }

            let report = try XCTUnwrap(StatusLineBridge.report(from: far, receivedAt: receivedAt))

            XCTAssertNil(report.windows[.sevenDay], "\(resetsAt)")
            XCTAssertNotNil(report.windows[.fiveHour], "\(resetsAt)")
        }

        let edges = try statusLine { limits in
            limits["five_hour"] = [
                "used_percentage": 1, "resets_at": Int(self.receivedAt.timeIntervalSince1970 - day),
            ]
            limits["seven_day"] = [
                "used_percentage": 2, "resets_at": Int(self.receivedAt.timeIntervalSince1970 + 8 * day),
            ]
        }
        let kept = try XCTUnwrap(StatusLineBridge.report(from: edges, receivedAt: receivedAt))
        XCTAssertEqual(Set(kept.windows.keys), [.fiveHour, .sevenDay], "the bounds themselves are in")
    }

    /// A window that is not two numbers, the reset a whole one, is not a
    /// window: a flag is not a percentage, and a fraction of a second is not
    /// the shape the status line gives.
    func testAWindowOfAnotherShapeIsLeftOut() throws {
        let shapes: [Any] = [
            ["used_percentage": true, "resets_at": 1_796_310_000] as [String: Any],
            ["used_percentage": "32", "resets_at": 1_796_310_000] as [String: Any],
            ["used_percentage": 32, "resets_at": 1_796_310_000.5] as [String: Any],
            ["used_percentage": 32, "resets_at": "1796310000"] as [String: Any],
            ["used_percentage": 32] as [String: Any],
            "32%",
            NSNull(),
        ]
        for shape in shapes {
            let odd = try statusLine { $0["five_hour"] = shape }

            let report = try XCTUnwrap(StatusLineBridge.report(from: odd, receivedAt: receivedAt))

            XCTAssertNil(report.windows[.fiveHour], "\(shape)")
            XCTAssertNotNil(report.windows[.sevenDay], "\(shape)")
        }
    }

    /// No limits in the line — a key login, or no answer yet in the session —
    /// and no context is nothing to say, and neither are limits with no
    /// window left: the helper would change nothing for them. With a context
    /// the report goes, its windows none.
    func testNoLimitsIsNoReportAndNoWindowsIsAnEmptyOne() throws {
        var object = try statusLineObject()
        object["context_window"] = nil
        object["rate_limits"] = nil
        XCTAssertNil(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))
        object["rate_limits"] = NSNull()
        XCTAssertNil(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))

        object["rate_limits"] = [String: Any]()
        XCTAssertNil(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))
        object["rate_limits"] = ["five_hour": ["used_percentage": "12"]]
        XCTAssertNil(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt),
            "no window read is none")

        let gone = try statusLine { $0 = [:] }
        let empty = try XCTUnwrap(StatusLineBridge.report(from: gone, receivedAt: receivedAt))
        XCTAssertEqual(empty.windows, [:])
        XCTAssertNotNil(empty.context)
        XCTAssertEqual(empty.sessionID, "claude-status-line")
    }

    /// A percentage of `null` — after `/compact`, until the session's next
    /// answer — says the session has no number now, and the number before it
    /// goes: the report says so on its own and beside the limits. A context
    /// without the key, or of another shape, says nothing of the kind.
    func testANullPercentageSaysTheContextIsGone() throws {
        let cleared: [String: Any] = [
            "used_percentage": NSNull(), "total_input_tokens": 0, "context_window_size": 200_000,
        ]
        var object = try statusLineObject()
        object["context_window"] = cleared
        let beside = try XCTUnwrap(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))
        XCTAssertTrue(beside.contextCleared)
        XCTAssertNil(beside.context)
        XCTAssertEqual(beside.windows.count, 2)

        object["rate_limits"] = nil
        let alone = try XCTUnwrap(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))
        XCTAssertTrue(alone.contextCleared)
        XCTAssertEqual(alone.windows, [:])

        // No tokens at all — the usage of nothing after a compaction — is no
        // number either, as Claude Code's `/context` reads it.
        object["context_window"] = [
            "used_percentage": 0, "total_input_tokens": 0, "context_window_size": 200_000,
        ]
        let empty = try XCTUnwrap(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))
        XCTAssertTrue(empty.contextCleared)
        XCTAssertNil(empty.context)

        for fields: [String: Any] in [
            ["total_input_tokens": 0, "context_window_size": 200_000],
            ["used_percentage": "41", "total_input_tokens": 0, "context_window_size": 200_000],
        ] {
            object["context_window"] = fields
            XCTAssertNil(StatusLineBridge.report(
                from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt), "\(fields)")
        }
        let full = try XCTUnwrap(StatusLineBridge.report(from: try statusLine(), receivedAt: receivedAt))
        XCTAssertFalse(full.contextCleared)
    }

    /// A key login has no limits, and its line still says the context: that
    /// alone is a report.
    func testAContextWithoutLimitsIsAReportOfItsOwn() throws {
        var object = try statusLineObject()
        object["rate_limits"] = nil

        let report = try XCTUnwrap(StatusLineBridge.report(
            from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt))

        XCTAssertEqual(report.windows, [:])
        XCTAssertEqual(report.context?.usedPercentage, 31)
    }

    /// Without a session the helper cannot say whose login the numbers are,
    /// and an id it would refuse is not sent at all.
    func testNoSessionOrOneTheHelperWouldRefuseIsNoReport() throws {
        var accepted = try statusLineObject()
        accepted["session_id"] = "1f0c9a3e-58d2-4b7e-9c1a-6d2e8f4b7a05"
        XCTAssertEqual(
            StatusLineBridge.report(
                from: try JSONSerialization.data(withJSONObject: accepted), receivedAt: receivedAt
            )?.sessionID,
            "1f0c9a3e-58d2-4b7e-9c1a-6d2e8f4b7a05"
        )

        let sessions: [Any?] = [nil, "", "two words", String(repeating: "s", count: 257), 42]
        for session in sessions {
            var object = try statusLineObject()
            object["session_id"] = session
            XCTAssertNil(
                StatusLineBridge.report(
                    from: try JSONSerialization.data(withJSONObject: object), receivedAt: receivedAt),
                "\(String(describing: session))"
            )
        }
        for input in [Data(), Data("not json".utf8), Data("[1, 2]".utf8)] {
            XCTAssertNil(StatusLineBridge.report(from: input, receivedAt: receivedAt))
        }
    }

    /// An input past the hook's limit is not read for limits: the bridge
    /// still hands it whole to the user's line, but parses no more than a
    /// hook would.
    func testAnInputPastTheHookLimitIsNoReport() throws {
        /// The fixture's object, spaced out to exactly `size` bytes.
        func padded(to size: Int) throws -> Data {
            var input = try JSONSerialization.data(withJSONObject: try statusLineObject())
            XCTAssertEqual(input.removeLast(), UInt8(ascii: "}"))
            input.append(Data(repeating: 0x20, count: size - input.count - 1))
            input.append(Data("}".utf8))
            return input
        }
        let limit = HookSanitizer.maximumInputByteCount
        let within = try padded(to: limit)
        let past = try padded(to: limit + 1)
        XCTAssertEqual(within.count, limit)
        XCTAssertEqual(past.count, limit + 1)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: past))

        XCTAssertNotNil(StatusLineBridge.report(from: within, receivedAt: receivedAt))
        XCTAssertNil(StatusLineBridge.report(from: past, receivedAt: receivedAt))
    }

    /// Only the session, the windows, the context's three numbers and, when
    /// the bridge names one, the login's two folders travel: not the
    /// session's folder, the model, the cost, the tokens of the last answer
    /// or the session's name.
    func testTheFrameCarriesNoFolderModelOrCost() throws {
        let input = try statusLine()
        let report = try XCTUnwrap(StatusLineBridge.report(from: input, receivedAt: receivedAt))

        let frame = try StatusLineBridge.frame(for: report, requestID: "status-line-1")

        XCTAssertEqual(frame.last, 0x0A)
        XCTAssertEqual(frame.dropLast().filter { $0 == 0x0A }.count, 0)
        let source = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
        let canaries = try XCTUnwrap(source["synthetic_test_canaries"] as? [String])
        XCTAssertFalse(canaries.isEmpty)
        for canary in canaries {
            XCTAssertNil(frame.range(of: Data(canary.utf8)), canary)
        }
        let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
        XCTAssertEqual(request.requestID, "status-line-1")
        XCTAssertEqual(request.type, "rate_limits")
        XCTAssertEqual(
            Set(request.payload.keys), ["vendor", "session_id", "five_hour", "seven_day", "context", "timestamp"])
        XCTAssertEqual(request.payload["vendor"], .string("claude"))
    }

    /// The frame the bridge sends is the one the helper reads, back to the
    /// same report: one shape on both sides of the socket, with either
    /// window missing and both.
    func testTheFrameDecodesBackToTheSameReport() throws {
        let full = try XCTUnwrap(StatusLineBridge.report(from: try statusLine(), receivedAt: receivedAt))
        let reports = [
            full,
            RateLimitReport(
                sessionID: full.sessionID, windows: [.sevenDay: full.windows[.sevenDay]!], timestamp: receivedAt),
            RateLimitReport(sessionID: full.sessionID, windows: [:], timestamp: receivedAt),
            RateLimitReport(
                sessionID: full.sessionID, windows: [:], timestamp: receivedAt,
                context: ContextWindow(usedPercentage: 41.5, totalInputTokens: 0, contextWindowSize: 1)),
            RateLimitReport(sessionID: full.sessionID, windows: [:], timestamp: receivedAt, contextCleared: true),
            RateLimitReport(
                sessionID: full.sessionID, windows: full.windows, timestamp: receivedAt,
                login: ClaudeLogin(storage: "/Users/someone/.claude-auth-1")),
            RateLimitReport(
                sessionID: full.sessionID, windows: full.windows, timestamp: receivedAt,
                login: ClaudeLogin(configDirectory: "/Users/someone/.claude-work")),
            RateLimitReport(
                sessionID: full.sessionID, windows: full.windows, timestamp: receivedAt,
                login: ClaudeLogin(storage: "")),
            RateLimitReport(sessionID: full.sessionID, windows: full.windows, timestamp: receivedAt, login: .unnamed),
        ]

        for report in reports {
            let frame = try StatusLineBridge.frame(for: report, requestID: "status-line-1")
            let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
            let kind = try XCTUnwrap(HelperRouteKind(rawValue: request.type))
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: kind, payload: request.payload),
                .rateLimits(report)
            )
        }
    }

    /// The helper reads a context of the exact shape the bridge writes and
    /// refuses any other: a key more or less, a percentage outside 0…100,
    /// tokens that are not whole or a window of none.
    func testTheRouteRefusesAContextOfAnotherShape() throws {
        let good: [String: JSONValue] = [
            "used_percentage": .number(41), "total_input_tokens": .number(123_000),
            "context_window_size": .number(1_000_000),
        ]
        func payload(_ context: [String: JSONValue]) -> [String: JSONValue] {
            [
                "vendor": .string("claude"), "session_id": .string("session-1"),
                "timestamp": .string("2026-12-03T13:00:00Z"), "context": .object(context),
            ]
        }
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .rateLimits, payload: payload(good)))

        var extra = good
        extra["remaining_percentage"] = .number(59)
        var missing = good
        missing["total_input_tokens"] = nil
        var over = good
        over["used_percentage"] = .number(100.5)
        var fractional = good
        fractional["total_input_tokens"] = .number(1.5)
        var empty = good
        empty["context_window_size"] = .number(0)
        for context in [extra, missing, over, fractional, empty] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: .rateLimits, payload: payload(context)), "\(context)")
        }
    }

    /// The helper reads a login of the exact shape the bridge writes and
    /// refuses any other: a key it does not know, a value that is not a
    /// string, a folder past a path's length or one with a control in it.
    func testTheRouteRefusesALoginOfAnotherShape() throws {
        func payload(_ login: JSONValue) -> [String: JSONValue] {
            [
                "vendor": .string("claude"), "session_id": .string("session-1"),
                "timestamp": .string("2026-12-03T13:00:00Z"), "login": login,
            ]
        }
        XCTAssertNoThrow(try HelperRouteRequest.decode(
            kind: .rateLimits, payload: payload(.object(["storage": .string("/Users/someone/.claude-auth-1")]))))
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .rateLimits, payload: payload(.object([:]))))

        let refused: [JSONValue] = [
            .null,
            .string("c1"),
            .object(["storage": .number(1)]),
            .object(["storage": .null]),
            .object(["slot": .string("c1")]),
            .object(["storage": .string(String(repeating: "a", count: 4_097))]),
            .object(["config_directory": .string("/Users/someone/.claude\n-auth-1")]),
        ]
        for login in refused {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: .rateLimits, payload: payload(login)), "\(login)")
        }
    }

    /// Each line of the route's fixture reads the same as a frame the bridge
    /// built — the numbers, the login, and the `null` of a context gone: the
    /// two are one contract.
    func testTheRouteFixtureIsTheShapeTheBridgeSends() throws {
        let fixture = try String(
            contentsOf: repositoryRoot.appendingPathComponent("protocol/fixtures/requests/rate_limits.jsonl"),
            encoding: .utf8
        )
        let lines = fixture.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        var cleared = 0
        var named = 0
        for line in lines {
            let fromFixture = try ProtocolCodec.decodeRequest(Data(line.utf8))
            guard case let .rateLimits(report) = try HelperRouteRequest.decode(
                kind: .rateLimits, payload: fromFixture.payload
            ) else { return XCTFail("not a rate_limits request") }
            if report.contextCleared { cleared += 1 }
            if report.login != nil { named += 1 }

            let frame = try StatusLineBridge.frame(for: report, requestID: fromFixture.requestID)
            let built = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))

            XCTAssertEqual(Set(built.payload.keys), Set(fromFixture.payload.keys))
            XCTAssertEqual(built.type, fromFixture.type)
            for key in ["vendor", "session_id", "five_hour", "seven_day", "context", "login"] {
                XCTAssertEqual(built.payload[key], fromFixture.payload[key], key)
            }
        }
        XCTAssertEqual(cleared, 1, "the line of a context gone")
        XCTAssertEqual(named, 1, "a line naming its login, and one of a bridge that does not")
    }

    /// A report the helper never got is said out loud, as a lost event is
    /// (`HookDeliveryLog`), and nothing is raised: the user's line goes on.
    func testALostReportIsSaidOutLoud() throws {
        let report = try XCTUnwrap(StatusLineBridge.report(from: try statusLine(), receivedAt: receivedAt))
        var failures: [HookDeliveryFailure] = []

        StatusLineBridge.send(
            report, through: FailingTransport(), requestID: "status-line-1", failures: { failures.append($0) })

        XCTAssertEqual(failures.count, 1)
        let failure = try XCTUnwrap(failures.first)
        XCTAssertEqual(failure.vendor, "claude")
        XCTAssertEqual(failure.event, "rate_limits")
        XCTAssertEqual(failure.sessionID, "claude-status-line")
        XCTAssertFalse(failure.reason.isEmpty)

        let delivered = RecordingTransport()
        StatusLineBridge.send(
            report, through: delivered, requestID: "status-line-1", failures: { failures.append($0) })
        // Read back rather than compared byte for byte: a dictionary's keys
        // come out in no fixed order.
        XCTAssertEqual(delivered.frames.count, 1)
        let sent = try ProtocolCodec.decodeRequest(Data(try XCTUnwrap(delivered.frames.first).dropLast()))
        XCTAssertEqual(sent.type, "rate_limits")
        XCTAssertEqual(try HelperRouteRequest.decode(kind: .rateLimits, payload: sent.payload), .rateLimits(report))
        XCTAssertEqual(failures.count, 1, "a report that arrived is not news")
    }

    /// The user's command reads its input from a pipe when the pipe holds it
    /// whole, and otherwise from a file no folder names any more, read from
    /// its start: in both, every byte and then the end.
    func testTheUsersCommandGetsEveryByteThroughAPipeOrAnUnnamedFile() throws {
        let small = Data((0..<StatusLineBridge.pipeCapacity).map { UInt8(truncatingIfNeeded: $0) })
        let large = Data((0..<(200 * 1024)).map { UInt8(truncatingIfNeeded: $0 &* 7) })

        for (bytes, kind) in [(Data(), S_IFIFO), (small, S_IFIFO), (large, S_IFREG)] {
            let descriptor = try StatusLineBridge.stdinForChild(bytes)
            defer { Libc.close(descriptor) }
            var status = stat()
            XCTAssertEqual(fstat(descriptor, &status), 0)
            XCTAssertEqual(status.st_mode & S_IFMT, kind, "\(bytes.count) bytes")
            if kind == S_IFREG {
                XCTAssertEqual(status.st_nlink, 0, "the file is still in a folder")
                XCTAssertEqual(lseek(descriptor, 0, SEEK_CUR), 0)
            }
            XCTAssertEqual(try readToEnd(descriptor), bytes, "\(bytes.count) bytes")
        }
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// The user's line has a stdin whatever the reading came to: an ended
    /// input's bytes, the bridge's own stdin when nothing was read by the
    /// deadline, and `/dev/null` for a read that failed and for a stdin that
    /// could not be built — the line runs all the same and waits for nothing
    /// that will not come.
    func testTheUsersLineGetsAStdinWhateverTheReadingCameTo() throws {
        let ended = try XCTUnwrap(StatusLineBridge.childInput(for: .ended(Data("abc".utf8))))
        defer { Libc.close(ended) }
        XCTAssertEqual(try readToEnd(ended), Data("abc".utf8))

        XCTAssertNil(StatusLineBridge.childInput(for: .open(Data())), "the bridge's own stdin, untouched")

        let failing: (Data) throws -> Int32 = { _ in throw POSIXError(.ENOSPC) }
        let readings: [BoundedHookInputReader.Prefix] = [
            .unreadable, .ended(Data("abc".utf8)), .open(Data("abc".utf8)),
        ]
        for reading in readings {
            let descriptor = try XCTUnwrap(
                StatusLineBridge.childInput(for: reading, stdinForChild: failing), "\(reading)"
            )
            defer { Libc.close(descriptor) }
            XCTAssertTrue(try isDevNull(descriptor), "\(reading)")
        }
    }

    /// The relay hands the line the bytes the bridge read and then the rest
    /// of the input as it comes — through a pipe and past one's capacity
    /// through the file — and ends when the input ends: `cat` holds no end
    /// of the line's pipe but its own.
    func testTheRelayHandsOnTheBytesReadAndThenTheRest() throws {
        let tail = Data(#","model":{"id":"claude"}}"#.utf8)
        for prefix in [Data(#"{"session_id":"s""#.utf8), Data(repeating: 0x61, count: 20 * 1024)] {
            var rest = [Int32](repeating: -1, count: 2)
            guard Libc.pipe(&rest) == 0 else { throw POSIXError(.EMFILE) }
            let descriptor = try StatusLineBridge.relay(prefix, then: rest[0])
            defer { Libc.close(descriptor) }
            Libc.close(rest[0])
            XCTAssertEqual(tail.withUnsafeBytes { Libc.write(rest[1], $0.baseAddress, $0.count) }, tail.count)
            Libc.close(rest[1])

            XCTAssertEqual(
                BoundedHookInputReader.readPrefix(
                    descriptor: descriptor, maximumByteCount: 1_048_576, by: .now() + .seconds(5)
                ),
                .ended(prefix + tail),
                "\(prefix.count) bytes read"
            )
        }
    }

    private func isDevNull(_ descriptor: Int32) throws -> Bool {
        var opened = stat()
        var null = stat()
        guard fstat(descriptor, &opened) == 0, stat("/dev/null", &null) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return (opened.st_mode & S_IFMT) == S_IFCHR && opened.st_rdev == null.st_rdev
    }

    private func statusLineObject() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/hooks/claude/status-line.json")
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// The fixture, its `rate_limits` changed by `change` when there is one.
    /// The line with `context_window` replaced by `fields`.
    private func statusLine(context fields: [String: Any]) throws -> Data {
        var object = try statusLineObject()
        object["context_window"] = fields
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func statusLine(_ change: ((inout [String: Any]) -> Void)? = nil) throws -> Data {
        guard let change else {
            return try Data(contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Fixtures/hooks/claude/status-line.json"))
        }
        var object = try statusLineObject()
        var limits = try XCTUnwrap(object["rate_limits"] as? [String: Any])
        change(&limits)
        object["rate_limits"] = limits
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func readToEnd(_ descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8_192)
        while true {
            let count = buffer.withUnsafeMutableBytes { Libc.read(descriptor, $0.baseAddress, $0.count) }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

private struct FailingTransport: HookBridgeTransport {
    func send(_ frame: Data) throws {
        throw POSIXError(.ECONNREFUSED)
    }
}

private final class RecordingTransport: HookBridgeTransport {
    private(set) var frames: [Data] = []

    func send(_ frame: Data) throws {
        frames.append(frame)
    }
}
