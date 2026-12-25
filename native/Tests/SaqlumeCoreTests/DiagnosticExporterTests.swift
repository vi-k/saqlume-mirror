import Foundation
import XCTest
@testable import SaqlumeCore

final class DiagnosticExporterTests: XCTestCase {
    func testExportKeepsThePermissionsOfADirectoryTheOwnerChose() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dx-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(
            at: destination,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )

        try DiagnosticExporter.prepareDestination(destination)

        let mode = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions]
        XCTAssertEqual(mode as? NSNumber, 0o755)
    }

    func testExportNarrowsOnlyTheDirectoryItCreates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dn-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("created", isDirectory: true)

        try DiagnosticExporter.prepareDestination(destination)

        let mode = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions]
        XCTAssertEqual(mode as? NSNumber, 0o700)
    }

    func testLoggerRotatesStructuredRecordsAndDropsSensitiveFields() throws {
        let fixture = try DiagnosticFixture()
        defer { fixture.remove() }
        let logger = try DiagnosticsLogger(
            logsDirectory: fixture.logsDirectory,
            maximumFileByteCount: 220,
            retainedFileCount: 2,
            now: { Date(timeIntervalSince1970: 1_777_000_000) }
        )

        for index in 0..<20 {
            try logger.log(
                level: .info,
                event: "sample.accepted",
                fields: [
                    "component": .string("sampling"),
                    "count": .number(Double(index)),
                    "prompt": .string(fixture.promptCanary),
                    "token": .string(fixture.tokenCanary),
                    "project_path": .string(fixture.pathCanary),
                ]
            )
        }

        let files = try logger.rotatedLogURLs()
        XCTAssertEqual(files.count, 3)
        let combined = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        XCTAssertFalse(combined.contains(fixture.promptCanary))
        XCTAssertFalse(combined.contains(fixture.tokenCanary))
        XCTAssertFalse(combined.contains(fixture.pathCanary))
        XCTAssertTrue(combined.split(separator: "\n").allSatisfy { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil
        })
    }

    func testPreviewListsEveryExportedFileAndFieldAndExactHashApprovesExport() throws {
        let fixture = try DiagnosticFixture()
        defer { fixture.remove() }
        try fixture.writeHostileLog()
        let exporter = DiagnosticExporter(
            logsDirectory: fixture.logsDirectory,
            settings: {
                Settings(
                    sleepMode: .agentsOnly,
                    monitoringEnabled: true,
                    telegramEnabled: false,
                    updateChecksEnabled: false
                )
            },
            integrity: { DiagnosticIntegrityResult(status: .ok) },
            snapshot: { try fixture.snapshot() },
            now: { Date(timeIntervalSince1970: 1_777_000_000) }
        )

        let preview = try exporter.preview()

        XCTAssertEqual(Set(preview.files.map(\.path)), Set([
            "logs/saqlume.log",
            "settings.json",
            "integrity.json",
            "aggregate_snapshot.json",
        ]))
        XCTAssertTrue(preview.files.allSatisfy { !$0.fields.isEmpty })
        XCTAssertEqual(preview.approvalHash.count, 64)
        let previewData = try ProtocolCodec.encodeDomain(preview)
        let previewText = String(describing: previewData)
        fixture.assertNoCanaries(in: previewText)

        let archive = try exporter.export(
            approvedManifestHash: preview.approvalHash,
            to: fixture.exportDirectory
        )
        let archiveText = try String(contentsOf: archive, encoding: .utf8)
        fixture.assertNoCanaries(in: archiveText)
        XCTAssertTrue(archive.lastPathComponent.hasSuffix(".json"))

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(archiveText.utf8)) as? [String: Any]
        )
        let files = try XCTUnwrap(object["files"] as? [[String: Any]])
        XCTAssertEqual(Set(files.compactMap { $0["path"] as? String }), Set(preview.files.map(\.path)))
        XCTAssertTrue(files.contains { file in
            file["path"] as? String == "aggregate_snapshot.json"
                && (file["content"] as? String)?.contains("active_agent_count") == true
        })
    }

    func testExportRejectsAnythingExceptTheExactCachedPreviewHash() throws {
        let fixture = try DiagnosticFixture()
        defer { fixture.remove() }
        let exporter = DiagnosticExporter(
            logsDirectory: fixture.logsDirectory,
            settings: { Settings(sleepMode: .off) },
            integrity: { DiagnosticIntegrityResult(status: .boundedMemory) },
            snapshot: { nil }
        )
        let preview = try exporter.preview()
        var wrong = preview.approvalHash
        let replacement = wrong.first == "f" ? "e" : "f"
        wrong.replaceSubrange(wrong.startIndex...wrong.startIndex, with: replacement)

        XCTAssertThrowsError(try exporter.export(
            approvedManifestHash: wrong,
            to: fixture.exportDirectory
        )) { error in
            XCTAssertEqual(error as? DiagnosticExporterError, .previewMismatch)
        }
    }

    func testExporterIgnoresSymlinkedAndUnknownFiles() throws {
        let fixture = try DiagnosticFixture()
        defer { fixture.remove() }
        let outside = fixture.root.appendingPathComponent("outside.log")
        try Data(fixture.tokenCanary.utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: fixture.logsDirectory.appendingPathComponent("saqlume.log.1"),
            withDestinationURL: outside
        )
        try Data(fixture.promptCanary.utf8).write(
            to: fixture.logsDirectory.appendingPathComponent("unknown.log")
        )
        let exporter = DiagnosticExporter(
            logsDirectory: fixture.logsDirectory,
            settings: { Settings(sleepMode: .agentsOnly) },
            integrity: { DiagnosticIntegrityResult(status: .ok) },
            snapshot: { nil }
        )

        let preview = try exporter.preview()

        XCTAssertFalse(preview.files.contains { $0.path.contains("outside") || $0.path.contains("unknown") })
        XCTAssertFalse(preview.files.contains { $0.path == "logs/saqlume.log.1" })
    }
}

private final class DiagnosticFixture {
    let root: URL
    let logsDirectory: URL
    let exportDirectory: URL
    let promptCanary = "PROMPT_CANARY_DO_NOT_EXPORT"
    let tokenCanary = "123456789:TELEGRAM_TOKEN_CANARY"
    let pathCanary = "/Users/private-owner/secret-project"

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        logsDirectory = root.appendingPathComponent("logs", isDirectory: true)
        exportDirectory = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func writeHostileLog() throws {
        let record: [String: Any] = [
            "timestamp": "2026-04-24T04:26:40Z",
            "level": "info",
            "event": "runtime.started",
            "component": "helper",
            "prompt": promptCanary,
            "token": tokenCanary,
            "project_path": pathCanary,
        ]
        var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        data.append(0x0A)
        try data.write(to: logsDirectory.appendingPathComponent("saqlume.log"))
    }

    func snapshot() throws -> Snapshot {
        Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
                cpuPercent: MachineCPUShare(percent: 42),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: [AgentSession(
                id: promptCanary,
                vendor: .codex,
                state: "working",
                cwdBasename: pathCanary,
                startedAt: Date(timeIntervalSince1970: 1_777_000_000),
                pid: 4_242,
                name: promptCanary
            )],
            incidents: [Incident(
                id: tokenCanary,
                ruleID: "memory_pressure",
                severity: "warning",
                status: "active",
                message: promptCanary,
                openedAt: Date(timeIntervalSince1970: 1_777_000_000)
            )],
            settings: Settings(sleepMode: .agentsOnly),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
    }

    func assertNoCanaries(in text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.contains(promptCanary), file: file, line: line)
        XCTAssertFalse(text.contains(tokenCanary), file: file, line: line)
        XCTAssertFalse(text.contains(pathCanary), file: file, line: line)
    }
}
