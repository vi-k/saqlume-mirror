#if canImport(CryptoKit)
import CryptoKit
#endif
import XCTest

@testable import SaqlumeCore

/// A session's edit of a periodic task as the task's file keeps it (task
/// 334): files users keep, so each shape is spelled out here.
final class PeriodicEditsFormatTests: XCTestCase {
    private func note(_ text: String) -> TrackerEntry { TrackerEntry(at: "", author: "note", text: text) }

    private let full = PeriodicEdit(
        number: 3, by: "app: one", session: "claude 9fc2", reason: "findings go as tasks",
        recommend: .accept, recommendReason: "fixes what the first run found",
        verdict: "No defect: the text's accuracy", base: "3f9a0c1e7b2d4a55",
        title: PeriodicEditChange(was: "What is new", now: "What is new in the CLIs"),
        settings: [
            "limit": PeriodicEditChange(was: "1h", now: "90m"),
            "rule": PeriodicEditChange(was: "at 10:00 mon,thu", now: "at 10:00 mon"),
        ],
        script: "edit-3.sh",
        text: PeriodicEditChange(was: "Goal.\n\n6. Offers.\n7. Finish.", now: "Goal.\n\n6. Tasks.\n7. Finish."))

    func testAnEditIsWrittenAndReadBack() {
        let said = PeriodicEdits.note(full)
        XCTAssertEqual(
            said,
            """
            edit 3 by app - one: findings go as tasks
            session: claude 9fc2
            recommend: accept: fixes what the first run found
            verdict: No defect: the text's accuracy
            base: 3f9a0c1e7b2d4a55
            title: "What is new" → "What is new in the CLIs"
            set rule: "at 10:00 mon,thu" → "at 10:00 mon"
            set limit: "1h" → "90m"
            script: edit-3.sh
            text:
              Goal.

            - 6. Offers.
            + 6. Tasks.
              7. Finish.
            """)
        // The feed keeps a newline after an entry's words.
        let read = PeriodicEdits.edit(in: note(said + "\n"))
        XCTAssertEqual(read, PeriodicEdit(
            number: 3, by: "app - one", session: "claude 9fc2", reason: full.reason,
            recommend: .accept, recommendReason: full.recommendReason, verdict: full.verdict,
            base: full.base, title: full.title, settings: full.settings, script: full.script, text: full.text))
        XCTAssertEqual(read?.touchesCommand, true)
        XCTAssertNil(TrackerFormat.offer(in: note(said)))
        XCTAssertNil(TrackerFormat.question(in: note(said)))
        XCTAssertNil(PeriodicEdits.end(in: note(said)))
    }

    func testABareEditSaysItsBaseAlone() {
        let edit = PeriodicEdit(
            number: 1, by: "s", reason: "longer runs", base: "00",
            settings: ["limit": PeriodicEditChange(was: "1h", now: "2h")])
        let said = PeriodicEdits.note(edit)
        XCTAssertEqual(said, "edit 1 by s: longer runs\nbase: 00\nset limit: \"1h\" → \"2h\"")
        XCTAssertEqual(PeriodicEdits.edit(in: note(said)), edit)
        XCTAssertEqual(edit.touchesCommand, false)
        XCTAssertNil(PeriodicEdits.edit(in: note("edit 1 by s: no base")))
        XCTAssertNil(PeriodicEdits.edit(in: TrackerEntry(at: "", author: "owner", text: said)))
    }

    func testValuesReadBackWhateverTheyHold() {
        // An arrow, a dash, quotes, a backslash, a slash inside a command
        // (codex review of the design, finding 11).
        let tricky = #"sh -c "a → b" — c\d /e"#
        let edit = PeriodicEdit(
            number: 2, by: "s", reason: "r", base: "00",
            settings: [
                "command": PeriodicEditChange(was: nil, now: tricky),
                "model": PeriodicEditChange(was: "—", now: nil),
            ])
        let said = PeriodicEdits.note(edit)
        XCTAssertTrue(said.contains(#"set command: null → "sh -c \"a → b\" — c\\d /e""#), said)
        XCTAssertTrue(said.contains(#"set model: "—" → null"#), said)
        XCTAssertEqual(PeriodicEdits.edit(in: note(said)), edit)
        XCTAssertNil(PeriodicEdits.change(#""a" -> "b""#))
        XCTAssertNil(PeriodicEdits.change(#""a" → "b" tail"#))
        XCTAssertNil(PeriodicEdits.change(#""a → "b""#))
        XCTAssertNil(PeriodicEdits.edit(in: note("edit 2 by s: r\nbase: 00\nset colour: \"a\" → \"b\"")))
    }

    func testTextsWithBlankLinesAndNoneReadBack() {
        for (was, now) in [("", "One\n\nTwo"), ("A\n\nB", ""), ("\nA\n\n\nB\n", "A\nB\nC")] {
            let edit = PeriodicEdit(
                number: 4, by: "s", reason: "r", base: "00", text: PeriodicEditChange(was: was, now: now))
            let read = PeriodicEdits.edit(in: note(PeriodicEdits.note(edit) + "\n"))
            XCTAssertEqual(read?.text?.was, TrackerTextDiff.lines(of: was).joined(separator: "\n"))
            XCTAssertEqual(read?.text?.now, TrackerTextDiff.lines(of: now).joined(separator: "\n"))
        }
        XCTAssertNil(PeriodicEdits.edit(in: note("edit 4 by s: r\nbase: 00\ntext:\n? odd")))
    }

    func testItsEndsAreWrittenAndReadBack() {
        let ends: [(PeriodicEditEnd, String)] = [
            (.owner(.accept), "edit 3 decided by the owner: accepted"),
            (.owner(.reject), "edit 3 decided by the owner: rejected"),
            (.onWord(by: "app: one", .accept, quote: " take it \n"),
             "edit 3 decided by app - one on the owner's word: accepted\ntake it"),
            (.replaced(by: 4), "edit 3 replaced by edit 4"),
            (.lapsed, "edit 3 lapsed: closed"),
        ]
        for (end, said) in ends {
            let outcome = PeriodicEditOutcome(edit: 3, end: end)
            XCTAssertEqual(PeriodicEdits.endNote(outcome), said)
            let read = PeriodicEdits.end(in: note(said))
            if case let .onWord(by, decision, quote) = end {
                XCTAssertEqual(read?.end, .onWord(by: by.replacingOccurrences(of: ": ", with: " - "), decision,
                                                  quote: quote.trimmingCharacters(in: .whitespacesAndNewlines)))
            } else {
                XCTAssertEqual(read, outcome)
            }
            XCTAssertNil(PeriodicEdits.edit(in: note(said)))
        }
        XCTAssertEqual(PeriodicEditEnd.owner(.accept).state, .accepted)
        XCTAssertEqual(PeriodicEditEnd.replaced(by: 1).state, .replaced)
        XCTAssertNil(PeriodicEdits.end(in: note("edit 3 decided by the owner: maybe")))
    }

    func testItsStatesAreKeptInTheHeader() {
        var doc = TrackerFormat.parse("---\ntitle: t\noffers: 1=edit,2=replaced,3=accepted,4=rejected\n---\n")
        XCTAssertEqual(doc.offers, [1: .edit, 2: .replaced, 3: .accepted, 4: .rejected])
        XCTAssertEqual(doc.openEdit, 1)
        doc.setOffers([1: .replaced, 2: .edit])
        XCTAssertEqual(doc.openEdit, 2)
        XCTAssertTrue(TrackerOfferState.edit.isEdit)
        XCTAssertFalse(TrackerOfferState.edit.isQuestion)
    }

    func testTheBaseChangesWithWhatAnEditChangesAndNothingElse() {
        let header = """
            ---
            title: t
            status: open
            rule: every 30m
            runner: command
            command: tool/mail.sh
            limit: 1h
            next: 2026-12-14T09:30:00+05:00
            runs: 2
            ---

            Body.

            """
        let doc = TrackerFormat.parse(header)
        let base = PeriodicEdits.base(doc, script: nil)
        XCTAssertEqual(base.count, 16)
        var retitled = doc
        retitled.set("title", "u")
        XCTAssertNotEqual(PeriodicEdits.base(retitled, script: nil), base)
        XCTAssertNotEqual(PeriodicEdits.base(doc, script: Data("x".utf8)), base)
        for (key, value) in [("rule", "every 1h"), ("command", "other"), ("limit", "2h"), ("model", "m")] {
            var changed = doc
            changed.set(key, value)
            XCTAssertNotEqual(PeriodicEdits.base(changed, script: nil), base, key)
        }
        var moved = doc
        moved.set("next", "2026-12-15T09:30:00+05:00")
        moved.set("runs", "3")
        moved.set("status", "paused")
        XCTAssertEqual(PeriodicEdits.base(moved, script: nil), base)
        let rewritten = TrackerFormat.parse(header.replacingOccurrences(of: "Body.", with: "Body, too."))
        XCTAssertNotEqual(PeriodicEdits.base(rewritten, script: nil), base)
        // The condition (task 152) changes it when set, and a task without
        // one keeps the print it had before the key was known, so an edit
        // written then still applies.
        var away = doc
        away.set("when", "away")
        XCTAssertNotEqual(PeriodicEdits.base(away, script: nil), base)
        var back = doc
        back.set("on_return", "ask")
        XCTAssertNotEqual(PeriodicEdits.base(back, script: nil), base)
        let old = (["t", TrackerTextDiff.lines(of: doc.body).joined(separator: "\n")]
            + ["rule", "zone", "runner", "command", "agent", "login", "model", "limit"].map { doc.nonEmpty($0) ?? "" }
            + [""]).joined(separator: "\u{1F}")
        let oldBase = SHA256.hash(data: Data(old.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(base, oldBase)
    }
}
