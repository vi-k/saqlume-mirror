import Foundation
import XCTest

@testable import SaqlumeCore

/// What the helper writes into a feed and what the window says of it, tied
/// by `protocol/fixtures/tracker-notes.json` (task 361): here a sample of
/// every kind of note and every word one carries stands there with the text
/// the code writes, and `test/tracker/tracker_notes_test.dart` wants the
/// window to say each in Russian. A note added without a translation fails
/// one of the two. Each sample says too where the feed has it ([Part], task
/// 449), and the window's `trackerNotePart` is to answer the same.
final class TrackerNoteTests: XCTestCase {
    /// Where the window's feed has a note: folded into its stage's row, that
    /// row itself, or on show.
    private enum Part: String, Codable {
        case service, stage, shown
    }

    /// The part of [note] in the feed: folded is a step of the work that
    /// decides nothing; what the owner did, or a session on their words, is
    /// on show, and so is all that turns the work. No default: a new note
    /// says here whether it folds.
    private static func part(of note: TrackerNote) -> Part {
        switch note {
        case .stage: .stage
        case let .added(_, _, said): said == nil ? .service : .shown
        case .taken, .led, .released: .service
        case let .readyForReview(_, reason): reason == nil ? .service : .shown
        case .atGate, .reviewWithdrawn, .gatePassed, .round: .service
        case .gateFiles, .briefGiven, .judgeBriefGiven, .reviewGoes, .reviewOut: .service
        case let .reviewWaits(_, until, _): until == nil ? .shown : .service
        case let .reviewAsked(by, _, said): by == nil || said != nil ? .shown : .service
        case let .questionEnded(outcome):
            switch outcome.end {
            case .option, .words, .onWord: .shown
            case .withdrawn, .lapsed: .service
            }
        // A picture and a page are what the owner looks at; any other file is
        // a link that stands under the request too.
        case let .file(name, _): name.hasSuffix(".png") || name.hasSuffix(".html") ? .shown : .service
        case .movedInto, .movedOut, .movedBetween, .releaseTaskIn, .releaseTaskOut: .service
        case .nextRelease, .nextTakenOff, .nextStarted, .releaseGathered: .service
        case let .releaseChosen(_, by), let .releaseLeft(_, by): by == nil ? .shown : .service
        case .waitedClosed: .service
        case .created, .addedFromOffer, .releasedByOwner, .sessionRemoved, .roundsReached: .shown
        case .done, .closedByOwner, .closed, .droppedByOwner, .closedAtStage, .closedWithEpic: .shown
        case .reopened, .deferred, .planned, .deferredBy, .plannedBy, .waits, .waitLifted: .shown
        case .waitLiftedBy, .waitOver: .shown
        case .stageSkipped, .stageSkippedAsAccepted, .stageSkippedOnWord, .stageMaySkip: .shown
        case .stageAccepted, .stageAcceptedOnWord, .returned, .outcome, .mode, .noRound, .review: .shown
        case .commentsAnswered: .shown
        case .timeReached, .stoppedByOwner, .goesOn, .limitsAnew, .goesOnOnWord, .pastItsTime: .shown
        case .resultWithoutBrief, .handedWithoutBrief, .resultWithoutJudgeBrief, .handedWithoutJudgeBrief: .shown
        case .reviewStopped, .offer, .offerDecided, .offerDecidedOnWord, .offerNotDecided, .question: .shown
        case .edit, .editEnded, .requestEdited, .renamed, .fieldSet, .title, .oldNameTaken: .shown
        case .handoverStale, .handingStale, .acceptanceWithdrawn, .run, .nextRunOnce, .workflowText: .shown
        }
    }

    private struct Sample: Codable, Equatable {
        let note: String
        /// The item whose feed it goes into.
        let on: String
        /// Whose entry it is, when not the helper's own.
        let by: String?
        let text: String
        let feed: Part
        /// What Linux writes instead, when it writes another word (task 421).
        let textLinux: String?

        enum CodingKeys: String, CodingKey {
            case note, on, by, text, feed
            case textLinux = "text_linux"
        }

        init(_ note: TrackerNote, on item: String = "task") {
            self.note = note.kind.rawValue
            on = item
            by = note.author == "note" ? nil : note.author
            text = note.text
            feed = TrackerNoteTests.part(of: note)
            textLinux = nil
        }

        /// A run's note, as each system writes it, whichever runs the case.
        init(run: RoutineRunNote) {
            note = TrackerNote.Kind.run.rawValue
            on = "periodic"
            by = nil
            text = run.text(onLinux: false)
            feed = TrackerNoteTests.part(of: .run(run))
            let linux = run.text(onLinux: true)
            textLinux = linux == text ? nil : linux
        }
    }

    /// Words of people and projects are Cyrillic here, so that the window's
    /// case finds an English word left behind.
    private var samples: [Sample] {
        let who = "Оля"
        let word = "продолжай: так и надо"
        let colon = TrackerAgent(holder: "claude A", author: "session Оля: чат").name
        var samples: [Sample] = [
            Sample(.created), Sample(.created, on: "epic"), Sample(.created, on: "release"),
            Sample(.added(by: who)), Sample(.added(by: who), on: "epic"),
            Sample(.added(by: who, said: word)), Sample(.added(by: who, from: "/Users/я/дела/почта")),
            Sample(.added(by: who, from: "/Users/я/дела/почта", said: word)),
            Sample(.addedFromOffer(2, of: 7)), Sample(.addedFromOffer(2, of: 7, project: "/Users/я/дела/почта")),
            Sample(.taken(by: who)), Sample(.led(by: who), on: "epic"), Sample(.led(by: who), on: "release"),
            Sample(.released(by: who)), Sample(.released(by: who), on: "epic"),
            Sample(.releasedByOwner), Sample(.sessionRemoved), Sample(.sessionRemoved, on: "epic"),
            Sample(.sessionRemoved, on: "release"),
            Sample(.readyForReview(by: who)), Sample(.readyForReview(by: who, reason: "нужен ответ: да или нет\nвторая")),
            Sample(.roundsReached(by: who, stage: "review", allowed: 3)),
            Sample(.atGate("review", by: who), on: "epic"),
            Sample(.atGate("review", by: who, composition: [15, 14]), on: "release"),
            Sample(.atGate("review", by: who, composition: []), on: "release"),
            // A «: » in a session's name, as the desk says the name in a note.
            Sample(.readyForReview(by: colon)), Sample(.readyForReview(by: colon, reason: "нужен ответ")),
            Sample(.stageSkipped("review", by: colon, reason: "правка: мелкая")),
            Sample(.stageSkippedOnWord("review", by: colon, said: word)),
            Sample(.reviewWithdrawn(by: who)), Sample(.reviewWithdrawn(by: who, forRework: true)),
            Sample(.done(by: who)), Sample(.done(by: who), on: "epic"), Sample(.done(by: who, said: word)),
            Sample(.done(by: who, said: word), on: "epic"),
            Sample(.closedByOwner), Sample(.closedByOwner, on: "epic"), Sample(.closed(by: who), on: "release"),
            Sample(.droppedByOwner), Sample(.closedAtStage("review")), Sample(.closedWithEpic(5)),
            Sample(.reopened), Sample(.reopened, on: "epic"), Sample(.deferred), Sample(.planned),
            Sample(.deferredBy(who, .reason("ждёт #4: рано"))), Sample(.deferredBy(who, .word(word))),
            Sample(.plannedBy(who, .reason("ждёт #4: рано"))), Sample(.plannedBy(who, .word(word))),
            Sample(.deferredBy(colon, .reason("ждёт #4: рано"))),
            Sample(.waits(on: [4, 5, 6], by: who)), Sample(.waits(on: [4], by: who, said: word)),
            Sample(.waits(on: [4, 5], by: nil)), Sample(.waitLifted),
            Sample(.waitLiftedBy(who, .reason("#4: не нужна"))), Sample(.waitLiftedBy(who, .word(word))),
            Sample(.waitLiftedBy(colon, .reason("#4: не нужна"))),
            Sample(.waitOver(stage: nil)), Sample(.waitOver(stage: "review")),
            Sample(.stage("review", by: who)), Sample(.stageSkipped("review", by: who, reason: "правка: мелкая")),
            Sample(.stageSkippedAsAccepted("review", by: who, reason: "уже принят")),
            Sample(.stageSkippedOnWord("review", by: who, said: word)), Sample(.stageMaySkip("review")),
            Sample(.stageAccepted("review")), Sample(.stageAcceptedOnWord("review", by: who, said: word)),
            Sample(.returned(stage: "review")), Sample(.outcome(stage: "review", by: who, text: "Сделано: всё.")),
            Sample(.mode(.auto)), Sample(.mode(.interactive)), Sample(.gatePassed("review")),
            Sample(.round(2, stage: "review", by: who)), Sample(.noRound(stage: "review", by: who, reason: "обрыв")),
            Sample(.timeReached(stage: "review", limit: 4 * 3600)),
            Sample(.timeReached(stage: "review", limit: 90 * 60)),
            Sample(.timeReached(stage: "review", limit: 30 * 60)), Sample(.stoppedByOwner),
            Sample(.limitsAnew(stage: "review", was: "")),
            Sample(.limitsAnew(stage: "review", was: "3 of 3 rounds, 20m of 1h")),
            Sample(.pastItsTime(stage: "review")),
            Sample(
                .offer(
                    TrackerOffer(
                        number: 1, title: "Мигает", text: "Карточка мигает.", by: who, project: nil,
                        advice: TrackerOfferAdvice(decision: .fix, reason: "дёшево"), verdict: "Дефект."))),
            Sample(.offerDecided(TrackerOfferDecision(offer: 1, state: .task, task: 21))),
            Sample(
                .offerDecided(TrackerOfferDecision(offer: 1, state: .task, task: 4, project: "/Users/я/дела/почта"))),
            Sample(.offerDecided(TrackerOfferDecision(offer: 1, state: .fix))),
            Sample(.offerDecided(TrackerOfferDecision(offer: 1, state: .drop))),
            Sample(.offerDecidedOnWord(1, by: who, said: word)),
            Sample(.offerNotDecided(1, of: 7, project: "/Users/я/дела/почта", reason: "причина")),
            Sample(
                .question(
                    TrackerQuestion(
                        number: 3, title: "Какой цвет?", text: "Выбери.", by: who, options: ["Синий", "Серый"],
                        recommended: 1, reason: "спокойнее", verdict: "Решать владельцу."))),
            Sample(.commentsAnswered([.init(comment: 4, packet: 1, fixed: true, text: "")], by: who)),
            Sample(
                .commentsAnswered(
                    [
                        .init(comment: 4, packet: 1, fixed: true, text: "ещё и в соседнем файле"),
                        .init(comment: 6, packet: 2, fixed: false, text: "порядок держит планка:\nона старше"),
                    ], by: who)),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .option(1, "Синий")))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .words("Зелёный")))),
            Sample(
                .questionEnded(TrackerQuestionOutcome(question: 3, end: .onWord(by: who, answer: "Синий", quote: word)))),
            Sample(
                .questionEnded(TrackerQuestionOutcome(question: 3, end: .withdrawn(by: who, reason: "не нужен")))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .lapsed(.accepted(stage: "review"))))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .lapsed(.closed)))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .lapsed(.deleted)))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .lapsed(.retitled)))),
            Sample(.questionEnded(TrackerQuestionOutcome(question: 3, end: .lapsed(.replaced)))),
            Sample(
                .edit(
                    RoutineEdit(
                        number: 2, by: who, reason: "чаще не нужно", base: "0f",
                        title: RoutineEditChange(was: "Почта", now: "Почта вечером"))),
                on: "periodic"),
            Sample(.editEnded(RoutineEditOutcome(edit: 2, end: .replaced(by: 3))), on: "periodic"),
            Sample(.editEnded(RoutineEditOutcome(edit: 2, end: .lapsed)), on: "periodic"),
            Sample(.requestEdited(by: who, reason: "по словам владельца", from: "Было.", to: "Стало.")),
            Sample(
                .question(
                    TrackerQuestion(
                        number: 4, title: "Переименовать задачу в «Стало»?", text: "смысл другой", by: who,
                        options: ["Переименовать", "Оставить"], retitle: TrackerRetitle(from: "Было", to: "Стало")))),
            Sample(.renamed(.session(who, reason: "смысл: другой"), TrackerRetitle(from: "Было", to: "Стало"))),
            Sample(.renamed(.onWord(by: who, quote: word), TrackerRetitle(from: "Было", to: "Стало")), on: "epic"),
            Sample(.renamed(.owner(proposal: 4), TrackerRetitle(from: "Было", to: "Стало"))),
            Sample(.fieldSet(key: "day", by: who, value: "2026-12-24")),
            Sample(.fieldSet(key: "channels", by: who, value: nil)),
            Sample(.file("9.png", by: who)), Sample(.file("9.html", by: who)), Sample(.file("9.md", by: who)),
            Sample(.briefGiven(3, stage: "review", by: who)),
            Sample(.gateFiles(stage: "review", files: ["9.png"], by: who)),
            Sample(.resultWithoutBrief(stage: "review", by: who)),
            Sample(.handedWithoutBrief(stage: "review", by: who)),
            Sample(.judgeBriefGiven(4, on: 3, by: who)),
            Sample(.resultWithoutJudgeBrief(stage: "review", by: who)),
            Sample(.handedWithoutJudgeBrief(stage: "review", by: who)),
            Sample(.reviewGoes(.reviewer, ReviewAgent(vendor: .codex, model: "модель", effort: "вовсю"), brief: 3)),
            Sample(.reviewGoes(.judge, ReviewAgent(vendor: .claude), brief: 4, again: true)),
            Sample(
                .reviewOut(
                    .reviewer,
                    ReviewOut(
                        agent: ReviewAgent(vendor: .codex), why: .limit,
                        until: RoutineFormat.moment("2026-12-17T16:40:00+05:00"), said: "лимит: исчерпан"),
                    zone: TimeZone(identifier: "Asia/Yekaterinburg")!)),
            Sample(.reviewOut(.judge, ReviewOut(agent: ReviewAgent(vendor: .claude), why: .notInstalled), zone: .gmt)),
            Sample(
                .reviewWaits(
                    .reviewer, until: RoutineFormat.moment("2026-12-17T16:40:00+05:00"),
                    zone: TimeZone(identifier: "Asia/Yekaterinburg")!)),
            Sample(.reviewWaits(.judge, until: nil, zone: .gmt)), Sample(.reviewStopped),
            Sample(.reviewAsked(by: nil)), Sample(.reviewAsked(by: who, reason: "клон: вместо копии")),
            Sample(.reviewAsked(by: who, said: word)),
            Sample(.title("1.2", by: who), on: "release"), Sample(.title("1.2", by: nil), on: "release"),
            Sample(.movedInto(epic: 5, by: who)), Sample(.movedOut(of: 5, by: who)),
            Sample(.movedBetween(epic: 5, into: 6, by: who)),
            Sample(.oldNameTaken(from: "7-почта", to: "5-эпик/7-почта")),
            Sample(.nextRelease, on: "release"), Sample(.nextTakenOff(for: 9), on: "release"),
            Sample(.nextStarted, on: "release"), Sample(.releaseGathered(9)), Sample(.releaseChosen(9)),
            Sample(.releaseLeft(9)), Sample(.releaseChosen(9, by: who)), Sample(.releaseLeft(9, by: who)),
            Sample(.releaseTaskIn(12, by: who), on: "release"), Sample(.releaseTaskOut(12, by: who), on: "release"),
            Sample(.nextRunOnce(at: "2026-12-13T17:00:00+05:00", reason: nil), on: "periodic"),
            Sample(.nextRunOnce(at: "2026-12-13T17:00:00+05:00", reason: "после: релиза"), on: "periodic"),
            Sample(.workflowText("Задачу закрыли: убери за собой.")),
        ]
        samples += TrackerWaitedEnd.allCases.map { Sample(.waitedClosed(4, how: $0)) }
        samples += [TrackerGoOn.goesOn, .moreTime(minutes: 30), .moreTime(minutes: 45), .oneRound].flatMap {
            [
                Sample(.goesOn(stage: "review", $0)),
                Sample(.goesOnOnWord(stage: "review", $0, by: who, was: "", said: word)),
                Sample(.goesOnOnWord(stage: "review", $0, by: who, was: "1h5m of 1h", said: word)),
            ]
        }
        samples.append(Sample(.handoverStale(stage: "review", question: 2)))
        samples += TrackerReleaseLeaving.allCases.flatMap {
            [Sample(.handingStale(14, $0), on: "release"), Sample(.acceptanceWithdrawn(14, $0), on: "release")]
        }
        samples += RoutineEditDecision.allCases.flatMap {
            [
                Sample(.editEnded(RoutineEditOutcome(edit: 2, end: .owner($0))), on: "periodic"),
                Sample(.editEnded(RoutineEditOutcome(edit: 2, end: .onWord(by: who, $0, quote: word))), on: "periodic"),
            ]
        }
        // Every verdict, fate and severity of a finding, at least once.
        var findings = TrackerFindingVerdict.allCases.map {
            TrackerFinding(title: "Счёт", verdict: $0, rule: nil, fate: .none)
        }
        findings += TrackerFindingFate.allCases.map {
            TrackerFinding(title: "Счёт", verdict: .defect, rule: "Д1", fate: $0, fromFix: true)
        }
        findings += TrackerFindingSeverity.allCases.map {
            TrackerFinding(title: "Счёт", verdict: .defect, rule: nil, fate: .fix, severity: $0)
        }
        for corrected in [false, true] {
            samples.append(
                Sample(
                    .review(
                        TrackerReviewResult(
                            round: 1, stage: "review", by: who, reviewer: "кодекс",
                            models: TrackerReviewModels(
                                reviewer: "первая", effort: "вовсю", judge: "вторая", author: "третья"),
                            bar: ["Д1"], findings: findings, corrected: corrected))))
        }
        func run(_ note: RoutineRunNote) -> Sample { Sample(run: note) }
        samples += [RoutineOutcome.found, .stopped, .failed].map {
            run(RoutineRunNote(end: .init(id: "84-3", outcome: $0, report: "2 письма")))
        }
        let whys = RoutineWhy.allCases.map(\.rawValue) + [RoutineWhy.exit(2), RoutineWhy.signal(9)]
        samples += whys.map { run(RoutineRunNote(end: .init(id: "84-3", outcome: .failed, why: $0))) }
        samples += [
            run(RoutineRunNote(end: .init(id: "84-3", outcome: .failed, report: "2 письма", why: "timeout"))),
            run(RoutineRunNote(denied: true)), run(RoutineRunNote(lapsedShift: true)),
            run(RoutineRunNote(codexGoesOn: true)),
            run(
                RoutineRunNote(
                    end: .init(id: "84-3", outcome: .failed, report: "строка\nвторая", why: "timeout"), denied: true,
                    lapsedShift: true, codexGoesOn: true)),
        ]
        return samples
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// A note's kind with no sample is a note the window's case never sees.
    func testEveryKindOfNoteHasASample() {
        let sampled = Set(samples.map(\.note))
        for kind in TrackerNote.Kind.allCases where !sampled.contains(kind.rawValue) {
            XCTFail("No sample of the note «\(kind.rawValue)»: add one here and to tracker-notes.json")
        }
    }

    /// On Linux the service has no sandbox: a refused command is the
    /// system's word, not macOS's (task 421).
    func testARefusedCommandIsSaidInTheWordsOfItsSystem() {
        let refused = RoutineRunNote(denied: true)
        XCTAssertEqual(refused.text(onLinux: true), RoutineRunNote.deniedOnLinux)
        XCTAssertFalse(refused.text(onLinux: true).contains("macOS"))
        XCTAssertEqual(refused.text(onLinux: false), RoutineRunNote.deniedOnMac)
        #if os(Linux)
        XCTAssertEqual(refused.text, RoutineRunNote.deniedOnLinux)
        #else
        XCTAssertEqual(refused.text, RoutineRunNote.deniedOnMac)
        #endif
    }

    func testTheFixtureHoldsWhatTheCodeWrites() throws {
        let url = Self.root.appendingPathComponent("protocol/fixtures/tracker-notes.json")
        let fixture = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
        guard fixture != samples else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        XCTFail(
            "protocol/fixtures/tracker-notes.json differs from what the helper writes; it is to be:\n"
                + String(decoding: try encoder.encode(samples), as: UTF8.self))
    }

    /// The one way for the helper's own words into a feed is
    /// `TrackerDesk.entry(note:)`, those it writes as the owner's among
    /// them: an entry made anywhere else would be a text neither case above
    /// knows. The rest are the words of people and sessions: a comment, the
    /// owner's line in a console, what they wrote stepping a stage back, a
    /// session's post, and the owner's comments on the changes.
    func testANoteIsWrittenOnlyAsATrackerNote() throws {
        let sources = Self.root.appendingPathComponent("native/Sources")
        let found = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        // By name: Linux hands them over in the order the disk keeps them.
        let files = found.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .sorted { $0.deletingPathExtension().path < $1.deletingPathExtension().path }
        var made: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") 
            where ["entry(author:", #"author: "note""#, #"author: "owner""#].contains(where: line.contains) {
                made.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(
            made,
            [
                #"TrackerDesk.swift: TrackerFormat.appending(entry(author: "owner", text: body), to: source),"#,
                #"TrackerDesk.swift: var written = TrackerFormat.appending(entry(author: by.author, text: text), to: source)"#,
                #"TrackerDesk.swift: entry(author: "owner", text: Self.said(words, pictures: copied)), to: source),"#,
                #"TrackerDesk.swift: if !said.isEmpty { out = TrackerFormat.appending(entry(author: "owner", text: said), to: out) }"#,
                #"TrackerDesk.swift: func entry(note: TrackerNote) -> TrackerEntry { entry(author: note.author, text: note.text) }"#,
                "TrackerDesk.swift: func entry(author: String, text: String) -> TrackerEntry {",
                #"TrackerDesk+LineComments.swift: let written = TrackerFormat.appending(entry(author: "owner", text: said), to: text)"#,
            ])
    }
}
