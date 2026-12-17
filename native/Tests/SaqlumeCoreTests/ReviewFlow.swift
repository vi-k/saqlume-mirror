import Foundation
import XCTest

@testable import SaqlumeCore

/// A review the app runs (task 390), taken on the desk with no program
/// behind it: it begins, and the reports of its agents are laid as their
/// programs would bring them.
struct ReviewFlow {
    let desk: TrackerDesk
    let by: TrackerAgent
    /// The working copy it is asked of.
    let folder: String
    let workflow: TrackerWorkflowChoice

    static let reviewer = ReviewAgent(vendor: .codex, model: "gpt-6.3", effort: "high")
    static let judge = ReviewAgent(vendor: .claude, model: "opus", effort: "high")

    static func newID() -> String { UUID().uuidString.lowercased() }

    /// A clean round of the design's review laid by hand into the task
    /// file at [path], as the app ends one: the stage may be handed over.
    static func layDesignReviewed(_ path: String, zone: TimeZone, desk: TrackerDesk) async throws {
        let note = TrackerFormat.reviewNote(
            TrackerReviewResult(
                round: 1, stage: "design", by: TrackerDesk.app, reviewer: "codex",
                models: TrackerReviewModels(reviewer: "gpt-6.3"), bar: [], findings: []))
        try TrackerFormat.appending(
            TrackerEntry(at: TrackerFormat.entryTime(Date(), zone: zone), author: "note", text: note),
            to: String(contentsOfFile: path, encoding: .utf8))
            .write(toFile: path, atomically: false, encoding: .utf8)
        await desk.rescan()
    }

    func start(
        files: [String]? = nil, reason: String? = nil, quote: String? = nil,
        reviewer: ReviewStep = .run(ReviewFlow.reviewer, out: []), judge: ReviewStep = .run(ReviewFlow.judge, out: []),
        by caller: TrackerAgent? = nil
    ) -> TrackerChange {
        .startReview(
            number: 1, by: caller ?? by,
            start: ReviewStart(
                folder: folder, files: files, reason: reason, quote: quote, id: Self.newID(), reviewer: reviewer,
                judge: judge),
            workflow: workflow, language: .ru)
    }

    func work(file: StaticString = #filePath, line: UInt = #line) async throws -> ReviewWork {
        let work = try await desk.reviewWork(1)
        return try XCTUnwrap(work, "no review goes", file: file, line: line)
    }

    /// [change] of the run under way, or of run [run].
    func change(_ change: ReviewRunChange, run: String? = nil) async throws {
        var id = run
        if id == nil { id = try await work().run.id }
        _ = try await desk.apply(
            .reviewRun(number: 1, run: id!, change: change, workflow: workflow, language: .ru))
    }

    /// The reviewer's report comes with findings of [titles].
    func reviewed(_ titles: [String], judge: ReviewStep = .run(ReviewFlow.judge, out: [])) async throws {
        let id = try await work().brief.id
        try await change(.reviewed(Self.report(id, titles), judge: judge, id: Self.newID()))
    }

    /// The judge's report comes with [findings], numbered as the reviewer's.
    func judged(_ findings: [TrackerFinding], bar: [String] = [], author: String? = nil) async throws {
        let work = try await work()
        try await change(.judged(Self.judgement(work.brief.id, findings, bar: bar), author: author))
    }

    /// A round from its beginning to its result.
    func round(
        _ findings: [TrackerFinding] = [], bar: [String] = [], files: [String]? = nil, reason: String? = nil,
        quote: String? = nil
    ) async throws {
        _ = try await desk.apply(start(files: files, reason: reason, quote: quote))
        try await reviewed(findings.map(\.title))
        if !findings.isEmpty { try await judged(findings, bar: bar) }
    }

    static func report(_ id: String, _ titles: [String]) -> String {
        let rows = titles.enumerated().map { ["finding": $0.offset + 1, "title": $0.element] as [String: Any] }
        return "Задание \(id)\n\nРазбор.\n\n```json\n\(json(rows))\n```\n"
    }

    static func judgement(_ id: String, _ findings: [TrackerFinding], bar: [String] = []) -> String {
        let rows = findings.enumerated().map { place, finding in
            [
                "finding": place + 1, "verdict": finding.verdict.rawValue,
                "rule": finding.rule as Any? ?? NSNull(),
                "severity": (finding.ask?.severity ?? finding.severity)?.rawValue as Any? ?? NSNull(),
                "from_fix": finding.fromFix, "fate": finding.fate.rawValue, "task": finding.task as Any? ?? NSNull(),
                "reason": finding.reason ?? "так и есть", "ask": finding.ask?.text as Any? ?? NSNull(),
            ] as [String: Any]
        }
        return "Задание \(id)\n\nРазбор.\n\n```json\n\(json(["bar": bar, "findings": rows]))\n```\n"
    }

    private static func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }
}
