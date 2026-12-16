import Foundation
import XCTest
@testable import SaqlumeCore

/// What Claude Code's viewers and supervisor write about the conversations
/// they show and run, and how little of it is read. See
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
final class ClaudeViewerReaderTests: XCTestCase {
    /// `claude agents` in `my-a9` on 2026-10-15, with `kj` open in it: every
    /// key the trace had, with the values it had or values like them.
    private func trace(_ changes: [String: Any?] = [:]) throws -> Data {
        var object: [String: Any] = [
            "attachCold": false,
            "attachMs": 412,
            "attempt": 1,
            "gestureId": "4b3f0f2e-7c1d-4a8e-9f60-2d1e5c7b9a10",
            "interactiveReached": true,
            "marksExpected": ["content_paint", "prompt_idle"],
            "msgsInJsonl": 212,
            "msgsLoaded": 212,
            "msgsRenderedAtFirstPaint": 40,
            "pid": 2238,
            "procStart": "Thu Oct 15 05:43:57 2026",
            "startedAtEpochMs": 1_792_043_100_250,
            "surface": "fleet",
            "via": "fleet",
        ]
        for (key, value) in changes {
            object[key] = value
        }
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// The roster of the supervisor 16869 with one conversation, and the
    /// secrets a worker is reached with standing beside what is read.
    private func roster(proto: Any = 1, workers: [String: Any]? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "proto": proto,
            "supervisorPid": 16869,
            "workers": workers ?? [
                "975e0f1b": [
                    "replPid": 43793,
                    "replProcStart": "Thu Oct 15 05:43:57 2026",
                    "rvAuth": "the worker's secret",
                    "ptyAuth": "the terminal's secret",
                    "firedInteractiveMarks": [
                        ["kind": "content_paint", "msgsLoaded": 212, "msgsInJsonl": 212, "msgsRenderedAtFirstPaint": 40],
                        ["kind": "prompt_idle"],
                    ],
                ],
            ],
        ])
    }

    func testATraceGivesItsViewerItsStartAndWhatItLoaded() throws {
        let record = try XCTUnwrap(DarwinClaudeViewerReader.record(in: trace()))

        XCTAssertEqual(record, ClaudeViewerRecord(
            pid: 2238,
            processStart: 1_792_043_037,
            openedAt: 1_792_043_100_250,
            surface: .fleet,
            paint: ClaudePaint(loaded: 212, inTranscript: 212, renderedAtFirstPaint: 40)
        ))
        XCTAssertEqual(
            Mirror(reflecting: record).children.compactMap(\.label),
            ["pid", "processStart", "openedAt", "surface", "paint"]
        )
    }

    /// `claude attach` writes `bg_cli`, and a conversation that sent its
    /// supervisor no mark leaves its viewers' traces without numbers.
    func testAnAttachWithoutNumbersIsStillATrace() throws {
        let record = try XCTUnwrap(DarwinClaudeViewerReader.record(in: trace([
            "surface": "bg_cli", "via": "spare",
            "msgsLoaded": nil, "msgsInJsonl": nil, "msgsRenderedAtFirstPaint": nil,
        ])))

        XCTAssertEqual(record.surface, .attach)
        XCTAssertNil(record.paint)
        XCTAssertEqual(
            try XCTUnwrap(DarwinClaudeViewerReader.record(in: trace(["surface": "somewhere new"]))).surface,
            .other
        )
        XCTAssertNil(
            try XCTUnwrap(DarwinClaudeViewerReader.record(in: trace(["msgsLoaded": 1.5]))).paint,
            "two numbers of three are none"
        )
    }

    /// Without a viewer to check it against, a trace is nothing.
    func testATraceThatCannotNameItsViewerIsNone() throws {
        for (name, changes) in [
            ("no pid", ["pid": nil]),
            ("pid zero", ["pid": 0]),
            ("pid a flag", ["pid": true]),
            ("pid beyond a pid", ["pid": 4_294_967_296]),
            ("no start", ["procStart": nil]),
            ("a start in another spelling", ["procStart": "2026-10-15T05:43:57Z"]),
            ("a start of no month", ["procStart": "Thu Foo 15 05:43:57 2026"]),
            ("a start of no hour", ["procStart": "Thu Oct 15 25:43:57 2026"]),
            ("no opening", ["startedAtEpochMs": nil]),
            ("an opening of no number", ["startedAtEpochMs": "soon"]),
        ] as [(String, [String: Any?])] {
            XCTAssertNil(DarwinClaudeViewerReader.record(in: try trace(changes)), name)
        }
        XCTAssertNil(DarwinClaudeViewerReader.record(in: Data("{\"pid\":".utf8)), "broken JSON")
        XCTAssertNil(DarwinClaudeViewerReader.record(in: Data("[2238]".utf8)), "not an object")
        let padded = try trace(["gestureId": String(repeating: "x", count: 8 * 1024)])
        XCTAssertNil(DarwinClaudeViewerReader.record(in: padded), "beyond the cap Claude Code reads with")
    }

    /// `ps -o lstart` pads a day below ten with a space, and the viewer writes
    /// its start the same way.
    func testAStartIsReadAsTheKernelWritesIt() {
        XCTAssertEqual(DarwinClaudeViewerReader.processStart(from: "Thu Oct 15 05:43:57 2026"), 1_792_043_037)
        XCTAssertEqual(DarwinClaudeViewerReader.processStart(from: "Thu Oct  1 05:43:57 2026"), 1_790_833_437)
        XCTAssertNil(DarwinClaudeViewerReader.processStart(from: "Thu Oct 15 05:43 2026"))
        XCTAssertNil(DarwinClaudeViewerReader.processStart(from: "Thu Oct 32 05:43:57 2026"))
        XCTAssertNil(DarwinClaudeViewerReader.processStart(from: ""))
    }

    /// The roster carries what each conversation is reached with. Four words
    /// of a worker are read, and nothing else leaves the parse.
    func testTheRosterGivesEachJobItsProcessAndItsMark() throws {
        let workers = DarwinClaudeViewerReader.workers(in: try roster())

        XCTAssertEqual(workers, [ClaudeWorker(
            job: "975e0f1b",
            replPID: 43793,
            replStart: 1_792_043_037,
            paint: ClaudePaint(loaded: 212, inTranscript: 212, renderedAtFirstPaint: 40)
        )])
        XCTAssertFalse(String(reflecting: workers).contains("secret"))
        XCTAssertEqual(
            Mirror(reflecting: try XCTUnwrap(workers.first)).children.compactMap(\.label),
            ["job", "replPID", "replStart", "paint"]
        )
    }

    /// The mark is found among the first few, whichever comes first; a worker
    /// the supervisor has not brought up yet has none, and no process.
    func testAWorkerSaysWhatItHasAndNoMore() throws {
        let paint: [String: Any] = [
            "kind": "content_paint", "msgsLoaded": 3, "msgsInJsonl": 3, "msgsRenderedAtFirstPaint": 3,
        ]
        let workers = DarwinClaudeViewerReader.workers(in: try roster(workers: [
            "0a1b2c3d": ["firedInteractiveMarks": [["kind": "prompt_idle"], paint]],
            "1c2d3e4f": [:],
            "2d3e4f5a": [
                "replPid": true,
                "firedInteractiveMarks": Array(repeating: ["kind": "prompt_idle"], count: 8) + [paint],
            ],
            "not-a-job": ["replPid": 1],
            "3E4F5A6B": ["replPid": 1],
        ]))

        XCTAssertEqual(workers, [
            ClaudeWorker(
                job: "0a1b2c3d", replPID: nil, replStart: nil,
                paint: ClaudePaint(loaded: 3, inTranscript: 3, renderedAtFirstPaint: 3)
            ),
            ClaudeWorker(job: "1c2d3e4f", replPID: nil, replStart: nil, paint: nil),
            ClaudeWorker(job: "2d3e4f5a", replPID: nil, replStart: nil, paint: nil),
        ])
    }

    /// Another protocol may mean the same words differently.
    func testARosterOfAnotherShapeIsNone() throws {
        XCTAssertEqual(DarwinClaudeViewerReader.workers(in: try roster(proto: 2)), [])
        XCTAssertEqual(DarwinClaudeViewerReader.workers(in: try roster(proto: "1")), [])
        XCTAssertEqual(DarwinClaudeViewerReader.workers(in: Data("{\"proto\":1,\"workers\":[]}".utf8)), [])
        XCTAssertEqual(DarwinClaudeViewerReader.workers(in: Data("{\"proto\":1,".utf8)), [])
    }

    /// The journal is listed every scan and a trace read only when it changed;
    /// a name of another shape is never stat'd, and a file beyond the cap is
    /// never opened.
    func testTheJournalIsReadOnlyWhereItChanged() throws {
        let directory = URL(fileURLWithPath: testTemporaryRoot + "/saqlume-daemon")
        let journal = directory.appendingPathComponent("attach-journal")
        let opened = Counter()
        let size = Box<off_t>(200)
        let body = try trace()
        let reader = DarwinClaudeViewerReader(
            directory: directory,
            list: { url in
                XCTAssertEqual(url.standardizedFileURL.path, journal.path)
                return ["4b3f0f2e-7c1d-4a8e-9f60-2d1e5c7b9a10.json", "../roster.json", "notes.txt", ".json"]
            },
            contents: { url in
                opened.add(url.lastPathComponent)
                return body
            },
            stamp: { url in
                XCTAssertEqual(url.lastPathComponent, "4b3f0f2e-7c1d-4a8e-9f60-2d1e5c7b9a10.json", url.path)
                return .init(modified: 1, size: size.value)
            }
        )

        XCTAssertEqual(reader.records().map(\.pid), [2238])
        XCTAssertEqual(reader.records().map(\.pid), [2238])
        XCTAssertEqual(opened.count, 1, "the same stamp is the same trace")

        size.value = 8 * 1024 + 1
        XCTAssertEqual(reader.records(), [])
        XCTAssertEqual(opened.count, 1)
    }

    /// A machine has a handful of viewers; the journal is cut off where no
    /// machine's would reach.
    func testTheJournalIsCutOff() {
        let names = (0..<100).map { String(format: "gesture-%03d.json", $0) }
        let reader = DarwinClaudeViewerReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-daemon"),
            list: { _ in names },
            contents: { _ in nil },
            stamp: { _ in .init(modified: 1, size: 10) }
        )
        let asked = Counter()
        let counting = DarwinClaudeViewerReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-daemon"),
            list: { _ in names },
            contents: { url in asked.add(url.lastPathComponent); return nil },
            stamp: { _ in .init(modified: 1, size: 10) }
        )

        XCTAssertEqual(reader.records(), [])
        _ = counting.records()
        XCTAssertEqual(asked.count, DarwinClaudeViewerReader.maximumRecordCount)
    }

    /// The roster is read again only when it changed, and not at all beyond
    /// its cap; a supervisor that left none has no workers.
    func testTheRosterIsReadOnlyWhenItChanged() throws {
        let opened = Counter()
        let stamp = Box<DarwinClaudeViewerReader.Stamp?>(.init(modified: 1, size: 300))
        let body = try roster()
        let reader = DarwinClaudeViewerReader(
            directory: URL(fileURLWithPath: testTemporaryRoot + "/saqlume-daemon"),
            list: { _ in [] },
            contents: { url in
                XCTAssertEqual(url.lastPathComponent, "roster.json")
                opened.add(url.lastPathComponent)
                return body
            },
            stamp: { _ in stamp.value }
        )

        XCTAssertEqual(reader.workers().map(\.job), ["975e0f1b"])
        XCTAssertEqual(reader.workers().map(\.job), ["975e0f1b"])
        XCTAssertEqual(opened.count, 1)
        stamp.value = .init(modified: 2, size: 1024 * 1024 + 1)
        XCTAssertEqual(reader.workers(), [])
        XCTAssertEqual(opened.count, 1)
        stamp.value = nil
        XCTAssertEqual(reader.workers(), [])
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    func add(_ name: String) { lock.withLock { names.append(name) } }
    var count: Int { lock.withLock { names.count } }
}

private final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
