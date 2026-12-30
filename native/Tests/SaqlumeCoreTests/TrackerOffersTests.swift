import Foundation
import XCTest

@testable import SaqlumeCore

/// Offers to the owner (task 167): the desk's side of the offers model
/// (`tool/tracker_model/TrackerOffers.tla`). Each case names the property or
/// the rule of the model it holds.
final class TrackerOffersTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let other = TrackerAgent(holder: "claude B", author: "session other")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/to-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func desk(live: Set<String> = ["claude A", "claude B", "claude L"]) async throws -> TrackerDesk {
        let start = ISO8601DateFormatter().date(from: "2026-12-06T05:00:00Z")!
        let desk = TrackerDesk(
            project: project, clock: { start }, zone: zone, isLive: { live.contains($0) })
        _ = try await desk.apply(.create)
        return desk
    }

    private func read(_ relative: String) -> String {
        (try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)) ?? "<missing>"
    }

    private func write(_ relative: String, _ text: String) {
        try? text.write(toFile: place(relative, in: tracker), atomically: false, encoding: .utf8)
    }

    /// Task [title] made and its header changed: the workflow mark taken
    /// off (a task from before the stages, unless [lines] put it back) and
    /// [lines] put in place of `status: open`. Its file.
    @discardableResult
    private func task(
        _ desk: TrackerDesk, _ title: String, epic: Int? = nil, _ lines: String = "status: open\n"
    ) async throws -> String {
        let index = try await desk.apply(.addTask(epic: epic, title: title, body: nil, after: nil))
        let file = try XCTUnwrap(index.items.first { $0.title == title }?.folder) + "/task.md"
        write(
            file,
            read(file).replacingOccurrences(of: "workflow: 1\n", with: "")
                .replacingOccurrences(of: "status: open\n", with: lines))
        await desk.rescan()
        return file
    }

    /// Epic [title] made, led by [by]. Its file.
    @discardableResult
    private func epic(_ desk: TrackerDesk, _ title: String, ledBy by: TrackerAgent) async throws -> String {
        let index = try await desk.apply(.addEpic(title: title, after: nil))
        let file = try XCTUnwrap(index.items.first { $0.title == title }?.folder) + "/epic.md"
        let text = read(file)
        write(file, "---\nsession: \(by.holder)\n" + text.dropFirst("---\n".count))
        await desk.rescan()
        return file
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func notes(_ file: String) -> [String] {
        TrackerFormat.parse(read(file)).entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @discardableResult
    private func offer(
        _ desk: TrackerDesk, _ number: Int, by: TrackerAgent? = nil, title: String = "Export drops the zone",
        text: String = "Not this task's work: the reports show the wrong hour.", project: String? = nil,
        advice: TrackerOfferAdvice? = nil, verdict: String? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentOffer(
                number: number, by: by ?? agent, title: title, text: text, project: project, advice: advice,
                verdict: verdict))
    }

    private func decide(_ desk: TrackerDesk, _ number: Int, _ offer: Int, _ decision: TrackerOfferState)
        async throws -> TrackerIndex
    {
        try await desk.apply(.decideOffer(number: number, offer: offer, decision: decision))
    }

    /// The holder hands task [number] over and the owner says
    /// «принимаю»: what the session's done closes it on.
    private func handOverAndAccept(_ desk: TrackerDesk, _ number: Int) async throws {
        _ = try await desk.apply(.agentStatus(number: number, by: agent, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.comment(number: number, text: "задачу принимаю", images: []))
    }

    private func done(_ desk: TrackerDesk, _ number: Int) async throws -> TrackerIndex {
        try await desk.apply(
            .agentStatus(number: number, by: agent, status: .done, slug: nil, expecting: nil, quote: "задачу принимаю"))
    }

    // MARK: Making an offer

    /// Offer, OfferComesOpen: the holder of a task at work offers; each
    /// offer comes in open under the next number, its note in the feed,
    /// and the list carries it.
    func testTheHolderOffersAndTheOfferComesOpen() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")

        try await offer(desk, 1, title: "Export: drops the zone")
        let index = try await offer(
            desk, 1, title: "flutter_svg flips the arrow", text: "A bug of the library.",
            project: "/Users/owner/dev/flutter_svg")

        let doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.value("offers"), "1=open,2=open")
        XCTAssertEqual(doc.offers, [1: .open, 2: .open])
        XCTAssertEqual(
            index.item(1)?.offers,
            [TrackerItemOffer(number: 1, state: .open), TrackerItemOffer(number: 2, state: .open)])
        XCTAssertEqual(index.item(1)?.openOffers, [1, 2])
        let first = notes(file).first { $0.hasPrefix("offer 1 ") }
        XCTAssertEqual(
            first, "offer 1 by app: Export: drops the zone\n\nNot this task's work: the reports show the wrong hour.")
        let second = notes(file).first { $0.hasPrefix("offer 2 ") }
        XCTAssertEqual(
            second,
            "offer 2 by app: flutter_svg flips the arrow\ninto: /Users/owner/dev/flutter_svg\n\nA bug of the library.")
        XCTAssertEqual(
            TrackerFormat.offers(in: doc),
            [
                TrackerOffer(
                    number: 1, title: "Export: drops the zone",
                    text: "Not this task's work: the reports show the wrong hour.", by: "app", project: nil),
                TrackerOffer(
                    number: 2, title: "flutter_svg flips the arrow", text: "A bug of the library.", by: "app",
                    project: "/Users/owner/dev/flutter_svg"),
            ])
    }

    /// The list leaves `offers` out when an item has none, and writes it as
    /// the window reads it when it has some.
    func testTheListCarriesOffersOnlyWhenThereAreSome() async throws {
        func encoded(_ item: TrackerItem) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        }
        let desk = try await desk()
        try await task(desk, "Login", "status: working\nsession: claude A\n")
        let listed = await desk.index()
        var item = try XCTUnwrap(listed.item(1))
        XCTAssertNil(item.offers)
        XCTAssertNil(try encoded(item)["offers"])
        item.offers = TrackerItemOffer.list([2: .fix, 1: .open])
        let offers = try XCTUnwrap(try encoded(item)["offers"] as? [[String: Any]])
        XCTAssertEqual(offers.map { $0["number"] as? Int }, [1, 2])
        XCTAssertEqual(offers.map { $0["state"] as? String }, ["open", "fix"])
        XCTAssertNil(TrackerItemOffer.list([:]))
    }

    /// The header: an unknown state reads as open, a bad pair is skipped,
    /// an empty list takes the key away.
    func testTheHeaderReadsWhatItCan() {
        var doc = TrackerFormat.parse("---\nstatus: working\noffers: 1=open, 2=later,x=task,0=drop,3=task\n---\nBody.\n")
        XCTAssertEqual(doc.offers, [1: .open, 2: .open, 3: .task])
        XCTAssertEqual(doc.openOffers, [1, 2])
        doc.setOffers([:])
        XCTAssertNil(doc.value("offers"))
    }

    /// OfferByTheHolder: the lead offers on its epic; a session offers on
    /// no task another holds, nor on one nobody holds or that is open.
    func testOnlyTheHolderOrTheLeadOffers() async throws {
        let desk = try await desk()
        try await task(desk, "Held", "status: working\nsession: claude A\n")
        try await task(desk, "Loose")
        try await task(desk, "Deferred", "status: deferred\n")
        try await epic(desk, "Payments", ledBy: lead)

        let taken = await refusal { try await self.offer(desk, 1, by: self.other) }
        XCTAssertEqual(taken, .taken(1))
        let loose = await refusal { try await self.offer(desk, 2) }
        XCTAssertEqual(loose, .notHeld(2))
        let deferred = await refusal { try await self.offer(desk, 3) }
        XCTAssertEqual(deferred, .notHeld(3))
        let notTheLead = await refusal { try await self.offer(desk, 4) }
        XCTAssertEqual(notTheLead, .taken(4), "another session leads it")
        let index = try await offer(desk, 4, by: lead)
        XCTAssertEqual(index.item(4)?.openOffers, [1])
        // On review the holder still offers.
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        let onReview = try await offer(desk, 1)
        XCTAssertEqual(onReview.item(1)?.openOffers, [1])
    }

    /// OfferByTheHolder: holding a task is not enough; it is at work or on
    /// review. A task returned to its holder, or open with its holder left
    /// in the header, takes no offer (codex review of task 167, P3-4).
    func testTheHolderOffersOnlyAtWorkOrOnReview() async throws {
        let desk = try await desk()
        let returned = try await task(desk, "Returned", "status: returned\nsession: claude A\n")
        let open = try await task(desk, "Open", "status: open\nsession: claude A\n")
        let before = [read(returned), read(open)]

        let onReturned = await refusal { try await self.offer(desk, 1) }
        XCTAssertEqual(onReturned, .notHeld(1))
        let onOpen = await refusal { try await self.offer(desk, 2) }
        XCTAssertEqual(onOpen, .notHeld(2))
        XCTAssertEqual([read(returned), read(open)], before, "nothing written")
    }

    /// A `: ` in the session's name does not cut the title: the note writes
    /// it ` - `, and the offer reads back whole (codex review of task 167,
    /// P3-1).
    func testASessionNameWithAColonKeepsTheTitleWhole() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        let named = TrackerAgent(holder: "claude A", author: "session task 167: offers")

        try await offer(desk, 1, by: named, title: "Export drops the zone")

        let offers = TrackerFormat.offers(in: TrackerFormat.parse(read(file)))
        XCTAssertEqual(offers.map(\.title), ["Export drops the zone"])
        XCTAssertEqual(offers.map(\.by), ["task 167 - offers"])
        XCTAssertEqual(
            notes(file).first { $0.hasPrefix("offer 1 ") },
            "offer 1 by task 167 - offers: Export drops the zone\n\n"
                + "Not this task's work: the reports show the wrong hour.")
    }

    // MARK: The session's recommendation (task 185)

    /// The note names the session's recommendation on its own line, after
    /// `into:` and before the blank line, its reason after it; the offer
    /// reads it back, and its text stays without the line.
    func testAnOfferNamesItsRecommendation() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")

        try await offer(
            desk, 1, advice: TrackerOfferAdvice(decision: .task, reason: "Old menus: this task did not touch them."))
        try await offer(
            desk, 1, title: "flutter_svg flips the arrow", text: "A bug of the library.",
            project: "/Users/owner/dev/flutter_svg", advice: TrackerOfferAdvice(decision: .drop))

        XCTAssertEqual(
            notes(file).first { $0.hasPrefix("offer 1 ") },
            "offer 1 by app: Export drops the zone\nrecommend: task: Old menus: this task did not touch them.\n\n"
                + "Not this task's work: the reports show the wrong hour.")
        XCTAssertEqual(
            notes(file).first { $0.hasPrefix("offer 2 ") },
            "offer 2 by app: flutter_svg flips the arrow\ninto: /Users/owner/dev/flutter_svg\nrecommend: drop\n\n"
                + "A bug of the library.")
        XCTAssertEqual(
            TrackerFormat.offers(in: TrackerFormat.parse(read(file))),
            [
                TrackerOffer(
                    number: 1, title: "Export drops the zone",
                    text: "Not this task's work: the reports show the wrong hour.", by: "app", project: nil,
                    advice: TrackerOfferAdvice(decision: .task, reason: "Old menus: this task did not touch them.")),
                TrackerOffer(
                    number: 2, title: "flutter_svg flips the arrow", text: "A bug of the library.", by: "app",
                    project: "/Users/owner/dev/flutter_svg", advice: TrackerOfferAdvice(decision: .drop)),
            ])
        // The header holds the states alone: a recommendation decides nothing.
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("offers"), "1=open,2=open")
    }

    /// An offer with no recommendation is written as before task 185, byte
    /// for byte.
    func testAnOfferWithNoRecommendationIsWrittenAsBefore() {
        XCTAssertEqual(
            TrackerFormat.offerNote(number: 3, by: "app", title: "T", text: "X.", project: "/p"),
            "offer 3 by app: T\ninto: /p\n\nX.\n")
        XCTAssertEqual(
            TrackerFormat.offerNote(number: 3, by: "app", title: "T", text: "X.", project: nil, advice: nil),
            "offer 3 by app: T\n\nX.\n")
        XCTAssertEqual(
            TrackerFormat.offerNote(
                number: 3, by: "app", title: "T", text: "X.", project: nil,
                advice: TrackerOfferAdvice(decision: .fix, reason: "Two\nlines")),
            "offer 3 by app: T\nrecommend: fix: Two lines\n\nX.\n")
    }

    /// An old note reads as it did; a recommendation of a word the tracker
    /// does not know, `open` among them, is no recommendation, and its line
    /// leaves the text.
    func testAnUnknownRecommendationReadsAsNone() {
        func offer(_ text: String) -> TrackerOffer? {
            TrackerFormat.offer(in: TrackerEntry(at: "2026-12-09 10:00", author: "note", text: text))
        }
        XCTAssertEqual(
            offer("offer 1 by app: T\n\nrecommend: task\nX.\n"),
            TrackerOffer(number: 1, title: "T", text: "recommend: task\nX.", by: "app", project: nil),
            "a line of the text after the blank one is the text")
        for word in ["maybe", "open", "", "task:"] {
            XCTAssertEqual(
                offer("offer 1 by app: T\ninto: /p\nrecommend: \(word)\n\nX.\n"),
                TrackerOffer(number: 1, title: "T", text: "X.", by: "app", project: "/p"), word)
        }
        XCTAssertEqual(
            offer("offer 1 by app: T\nrecommend: fix\n\nX.")?.advice,
            TrackerOfferAdvice(decision: .fix))
        XCTAssertEqual(
            offer("offer 1 by app: T\nrecommend: drop: \n\nX.")?.advice,
            TrackerOfferAdvice(decision: .drop), "an empty reason is none")
    }

    /// A task made of an offer carries its text alone, not the
    /// recommendation's line.
    func testATaskOfARecommendedOfferCarriesNoRecommendation() async throws {
        let desk = try await desk()
        try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1, advice: TrackerOfferAdvice(decision: .task, reason: "Big."))

        let index = try await decide(desk, 1, 1, .task)

        let made = try XCTUnwrap(index.item(2))
        let text = read(made.folder + "/task.md")
        XCTAssertFalse(text.contains("recommend"), text)
        XCTAssertEqual(
            TrackerFormat.parse(text).body.trimmingCharacters(in: .whitespacesAndNewlines),
            "Not this task's work: the reports show the wrong hour.")
    }

    // MARK: The judge's verdict (task 266)

    /// The note names what the judge found on the last line before the blank
    /// one, in one line; the offer reads it back, and its text stays without
    /// the line.
    func testAnOfferNamesItsVerdict() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")

        try await offer(
            desk, 1, project: "/Users/owner/dev/lib", advice: TrackerOfferAdvice(decision: .task, reason: "Big."),
            verdict: "A defect: the code\nbears it out.")

        XCTAssertEqual(
            notes(file).first { $0.hasPrefix("offer 1 ") },
            "offer 1 by app: Export drops the zone\ninto: /Users/owner/dev/lib\nrecommend: task: Big.\n"
                + "verdict: A defect: the code bears it out.\n\n"
                + "Not this task's work: the reports show the wrong hour.")
        XCTAssertEqual(
            TrackerFormat.offers(in: TrackerFormat.parse(read(file))),
            [
                TrackerOffer(
                    number: 1, title: "Export drops the zone",
                    text: "Not this task's work: the reports show the wrong hour.", by: "app",
                    project: "/Users/owner/dev/lib", advice: TrackerOfferAdvice(decision: .task, reason: "Big."),
                    verdict: "A defect: the code bears it out.")
            ])
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("offers"), "1=open")
    }

    /// A line of the text that starts as a verdict does is the text; an
    /// empty verdict is none, and a verdict stands without a recommendation.
    func testAVerdictIsReadOnlyOverTheBlankLine() {
        func offer(_ text: String) -> TrackerOffer? {
            TrackerFormat.offer(in: TrackerEntry(at: "2026-12-12 10:00", author: "note", text: text))
        }
        XCTAssertEqual(
            offer("offer 1 by app: T\nrecommend: fix\n\nverdict: mine\nX.\n"),
            TrackerOffer(
                number: 1, title: "T", text: "verdict: mine\nX.", by: "app", project: nil,
                advice: TrackerOfferAdvice(decision: .fix)))
        XCTAssertEqual(
            offer("offer 1 by app: T\nverdict: \n\nX.\n"),
            TrackerOffer(number: 1, title: "T", text: "X.", by: "app", project: nil))
        XCTAssertEqual(
            offer("offer 1 by app: T\nverdict: A defect.\n\nX.\n"),
            TrackerOffer(number: 1, title: "T", text: "X.", by: "app", project: nil, verdict: "A defect."))
    }

    /// A task made of a judged offer opens with the verdict, named in the
    /// user's language, over the session's text: the feed the offer was made
    /// in may be archived by the time the task is read.
    func testATaskOfAJudgedOfferOpensWithTheVerdict() async throws {
        let desk = try await desk()
        try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(
            desk, 1, advice: TrackerOfferAdvice(decision: .task, reason: "Big."), verdict: "дефект, код подтверждает.")

        let index = try await decide(desk, 1, 1, .task)

        let made = try XCTUnwrap(index.item(2))
        XCTAssertEqual(
            TrackerFormat.parse(read(made.folder + "/task.md")).body.trimmingCharacters(in: .whitespacesAndNewlines),
            "Судья: дефект, код подтверждает.\n\nNot this task's work: the reports show the wrong hour.")
        let offer = TrackerOffer(number: 1, title: "T", text: "X.", by: "app", project: nil, verdict: "A defect.")
        XCTAssertEqual(offer.taskBody(.en), "Judge: A defect.\n\nX.")
    }

    /// The standard has every offer judged, wherever it is made: the words
    /// before the first stage, the epic's Work and Verify say so, in both
    /// languages, and a copy hears of it by the new version (the owner's
    /// word 2026-12-11).
    func testTheStandardHasEveryOfferJudged() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 18)
        let says: [AppLanguage.Resolved: (first: [String], review: String, verify: String, work: String)] = [
            .en: (
                [
                    "Whatever you offer the owner with offer_task, from any stage, a fresh judge judges first",
                    "look for a task on it yourself", "make no offer", "correct it first",
                ],
                "offer_task with the judge's verdict and recommendation", "give the failure to a fresh judge",
                "a fresh judge judges first"
            ),
            .ru: (
                [
                    "Всё, что ты предлагаешь владельцу через offer_task, с любого этапа сначала судит свежий судья",
                    "сам поищи об этом задачу", "не предлагай", "сначала исправь их",
                ],
                "offer_task с вердиктом и рекомендацией судьи", "отдай падение свежему судье",
                "сначала судит свежий судья"
            ),
        ]
        func flat(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for language in AppLanguage.Resolved.allCases {
            let said = try XCTUnwrap(says[language])
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            for phrase in said.first {
                XCTAssertTrue(flat(workflow.firstThing).contains(phrase), "\(language): \(phrase)")
            }
            let task = try XCTUnwrap(workflow.cycles[.task]).stages
            let epic = try XCTUnwrap(workflow.cycles[.epic]).stages
            for (stages, id, phrase) in [
                (task, "review", said.review), (task, "verify", said.verify), (epic, "work", said.work),
            ] {
                let text = flat(try XCTUnwrap(stages.first { $0.id == id }).text)
                XCTAssertTrue(text.contains(phrase), "\(language) \(id): \(phrase)")
            }
        }
    }

    /// The standard workflow asks a session to name its recommendation, in
    /// both languages, and a copy hears of it by the new version: in Review
    /// the judge gives one, which goes to an offer and to a question about a
    /// kind of finding and is followed until the owner answers (task 251);
    /// in Design the judge's advice is the question's recommend (task 267);
    /// handing a stage over, the session's own advice on the acceptance,
    /// `recommend` and `recommend_reason`, in both languages (task 267);
    /// every question carries the judge's recommend (task 266). Since
    /// version 36 Saqlume asks the question of a kind of finding and follows
    /// the judge itself (task 390), so Review no longer says so to a session.
    func testTheStandardWorkflowAsksForTheRecommendation() {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 22)
        XCTAssertEqual(TrackerWorkflowStandard.copyText(.en).components(separatedBy: "recommend").count - 1, 6)
        XCTAssertEqual(
            TrackerWorkflowStandard.copyText(.ru).components(separatedBy: "рекомендаци").count - 1, 2)
        for language in [AppLanguage.Resolved.en, .ru] {
            let text = TrackerWorkflowStandard.copyText(language)
            XCTAssertTrue(text.contains("recommend accept"), "\(language)")
            XCTAssertTrue(text.contains("recommend_reason"), "\(language)")
        }
    }

    // MARK: No close with an open offer

    /// AgentDone of the model, ClosedHoldsNoOpenOffer: the session's done
    /// on the owner's words waits for every offer.
    func testTheSessionsDoneWaitsForTheOffers() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        try await offer(desk, 1, title: "Second")
        try await handOverAndAccept(desk, 1)
        let before = read(file)

        let refused = await refusal { try await self.done(desk, 1) }

        XCTAssertEqual(refused, .offersOpen(1, [1, 2]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_offers_open")
        XCTAssertEqual(
            refused?.routeFailureMessage,
            "Item 1 has offers the owner has not decided: offers 1 and 2. It does not close until the owner "
                + "decides each: a task for later, fix it here, or drop it.")
        XCTAssertEqual(read(file), before, "nothing written")
        _ = try await decide(desk, 1, 1, .drop)
        let one = await refusal { try await self.done(desk, 1) }
        XCTAssertEqual(one, .offersOpen(1, [2]))
        _ = try await decide(desk, 1, 2, .fix)
        let index = try await done(desk, 1)
        XCTAssertNil(index.item(1), "closed into the archive")
    }

    /// The menu's Close: done and dropped wait for every offer.
    func testTheOwnersCloseWaitsForTheOffers() async throws {
        let desk = try await desk()
        try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)

        for status in [TrackerStatus.done, .dropped] {
            let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: status)) }
            XCTAssertEqual(refused, .offersOpen(1, [1]), "\(status)")
        }
        _ = try await decide(desk, 1, 1, .drop)
        let index = try await desk.apply(.setStatus(number: 1, status: .dropped))
        XCTAssertNil(index.item(1))
    }

    /// The menu's Close of an epic: its own offers, and those of its tasks
    /// on review, which close with it (`closeTasks`).
    func testAnEpicsCloseWaitsForItsOffersAndItsTasksOnReview() async throws {
        let desk = try await desk()
        try await epic(desk, "Payments", ledBy: lead)
        try await task(desk, "Refunds", epic: 1, "status: working\nsession: claude A\n")
        try await offer(desk, 1, by: lead)
        try await offer(desk, 2)
        _ = try await desk.apply(.agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))

        let own = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, seen: [2])) }
        XCTAssertEqual(own, .offersOpen(1, [1]))
        _ = try await decide(desk, 1, 1, .drop)
        let ofTask = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, seen: [2])) }
        XCTAssertEqual(ofTask, .offersOpen(2, [1]))
        _ = try await decide(desk, 2, 1, .drop)
        let index = try await desk.apply(.setStatus(number: 1, status: .done, seen: [2]))
        XCTAssertNil(index.item(2), "the task on review closed with the epic")
    }

    /// Accept of the model: on the last stage with no live session the desk
    /// closes the task itself, once every offer is decided.
    func testAcceptOnTheLastStageWaitsForTheOffers() async throws {
        let desk = try await desk(live: [])
        let file = try await task(
            desk, "Login",
            "status: working\nsession: claude A\nworkflow: 1\nstage: acceptance\nentered: acceptance\n")
        try await offer(desk, 1)
        let index = try await desk.apply(.setStatus(number: 1, status: .review, workflow: .standard(.en)))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        let before = read(file)
        let accept = TrackerChange.acceptStage(number: 1, stage: "acceptance", since: wait, workflow: .standard(.en))

        let refused = await refusal { try await desk.apply(accept) }

        XCTAssertEqual(refused, .offersOpen(1, [1]))
        XCTAssertEqual(read(file), before, "nothing written")
        _ = try await decide(desk, 1, 1, .fix)
        let closed = try await desk.apply(accept)
        XCTAssertNil(closed.item(1))
    }

    // MARK: The owner's decision

    /// Decide, task: a deferred task at the top level, from the offer's
    /// title and text, its feed saying where it came from; the decision
    /// names it.
    func testATaskForLaterMakesADeferredTask() async throws {
        let desk = try await desk()
        try await epic(desk, "Payments", ledBy: lead)
        let file = try await task(desk, "Refunds", epic: 1, "status: working\nsession: claude A\n")
        try await offer(desk, 2)

        let index = try await decide(desk, 2, 1, .task)

        let made = try XCTUnwrap(index.items.first { $0.title == "Export drops the zone" })
        XCTAssertEqual(made.number, 3)
        XCTAssertEqual(index.lastNumber, 3)
        XCTAssertNil(made.epic)
        XCTAssertEqual(made.status, .deferred)
        let doc = TrackerFormat.parse(read(made.folder + "/task.md"))
        XCTAssertEqual(doc.body.trimmingCharacters(in: .whitespacesAndNewlines),
                       "Not this task's work: the reports show the wrong hour.")
        XCTAssertEqual(doc.entries.first?.text.trimmingCharacters(in: .newlines),
                       "added from offer 1 of #2 by the owner")
        XCTAssertEqual(TrackerFormat.parse(read(file)).offers, [1: .task])
        XCTAssertEqual(notes(file).last, "offer 1 decided by the owner: task #3")
        let decision = try XCTUnwrap(TrackerFormat.parse(read(file)).entries.last)
        XCTAssertEqual(TrackerFormat.offerDecision(in: decision), TrackerOfferDecision(offer: 1, state: .task, task: 3))
    }

    /// Decide, fix and drop: the decision alone.
    func testFixAndDropWriteTheDecision() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        try await offer(desk, 1)

        _ = try await decide(desk, 1, 1, .fix)
        let index = try await decide(desk, 1, 2, .drop)

        XCTAssertEqual(index.items.count, 1, "no task made")
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("offers"), "1=fix,2=drop")
        XCTAssertEqual(Array(notes(file).suffix(2)), [
            "offer 1 decided by the owner: fix it here", "offer 2 decided by the owner: dropped",
        ])
        XCTAssertEqual(index.item(1)?.openOffers, [])
    }

    /// A decision note of a task in another project reads back with its
    /// path; the desk writes the one the helper made there.
    func testADecisionNamesAnotherProjectsTask() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1, project: "/Users/owner/dev/lib")

        let index = try await desk.apply(
            .decideOffer(number: 1, offer: 1, decision: .task, task: 7, project: "/Users/owner/dev/lib"))

        XCTAssertEqual(index.items.count, 1, "nothing made here")
        XCTAssertEqual(notes(file).last, "offer 1 decided by the owner: task #7 in /Users/owner/dev/lib")
        let entry = try XCTUnwrap(TrackerFormat.parse(read(file)).entries.last)
        XCTAssertEqual(
            TrackerFormat.offerDecision(in: entry),
            TrackerOfferDecision(offer: 1, state: .task, task: 7, project: "/Users/owner/dev/lib"))
        // The desk alone makes no task in another project.
        try await offer(desk, 1, project: "/Users/owner/dev/lib")
        let alone = await refusal { try await self.decide(desk, 1, 2, .task) }
        XCTAssertEqual(alone, .stageStale(1))
    }

    // MARK: A session's decision on the owner's words (task 204)

    private func setOffer(
        _ desk: TrackerDesk, _ number: Int, _ offer: Int, task: Int? = nil, quote: String?,
        by: TrackerAgent? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentDecideOffer(number: number, by: by ?? agent, offer: offer, task: task, quote: quote))
    }

    /// The owner asked in words for a task of the offer and the session
    /// added it: the decision names that task, as the owner's press would
    /// name the one it made, and makes none.
    func testTheSessionNamesTheTaskItAddedForAnOffer() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        _ = try await desk.apply(.comment(number: 1, text: "1 заводи задачей", images: []))
        try await task(desk, "Export drops the zone", "status: deferred\n")

        let index = try await setOffer(desk, 1, 1, task: 2, quote: "заводи задачей")

        XCTAssertEqual(index.items.map(\.number), [1, 2], "no task made")
        XCTAssertEqual(TrackerFormat.parse(read(file)).offers, [1: .task])
        // The session's word stands by the decision, which the window reads
        // as the press's (the review of task 204, round 1).
        XCTAssertEqual(Array(notes(file).suffix(2)), [
            "offer 1 decided by app on the owner's word: 1 заводи задачей",
            "offer 1 decided by the owner: task #2",
        ])
        let word = try XCTUnwrap(TrackerFormat.parse(read(file)).entries.dropLast().last)
        XCTAssertNil(TrackerFormat.offerDecision(in: word))
        XCTAssertNil(TrackerFormat.offer(in: word))
        let entry = try XCTUnwrap(TrackerFormat.parse(read(file)).entries.last)
        XCTAssertEqual(TrackerFormat.offerDecision(in: entry), TrackerOfferDecision(offer: 1, state: .task, task: 2))
        XCTAssertEqual(index.item(1)?.openOffers, [])
    }

    /// With no task named, the tracker makes it as the owner's press does.
    func testTheSessionHasTheTrackerMakeTheTaskOfAnOffer() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        _ = try await desk.apply(.comment(number: 1, text: "заводи задачей", images: []))

        let index = try await setOffer(desk, 1, 1, quote: "заводи задачей")

        let made = try XCTUnwrap(index.items.first { $0.title == "Export drops the zone" })
        XCTAssertEqual(made.number, 2)
        XCTAssertEqual(made.status, .deferred)
        let doc = TrackerFormat.parse(read(made.folder + "/task.md"))
        XCTAssertEqual(doc.entries.first?.text.trimmingCharacters(in: .newlines),
                       "added from offer 1 of #1 by the owner")
        XCTAssertEqual(notes(file).last, "offer 1 decided by the owner: task #2")
    }

    /// Only on the owner's words said after the offer, only by its holder,
    /// only an open offer, only a task of this list; another project's
    /// offer with no task named is the owner's press. Nothing is written
    /// on a refusal.
    func testTheSessionDecidesAnOfferOnlyOnTheOwnersWordsAfterIt() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        _ = try await desk.apply(.comment(number: 1, text: "заводи задачей", images: []))
        try await offer(desk, 1)
        try await offer(desk, 1, project: "/Users/owner/dev/lib")
        try await epic(desk, "Payments", ledBy: lead)
        let before = read(file)

        let early = await refusal { try await self.setOffer(desk, 1, 1, quote: "заводи задачей") }
        XCTAssertEqual(early, .offerWord(1, 1))
        XCTAssertEqual(early?.routeFailureCode, "tracker_owner_word")
        _ = try await desk.apply(.comment(number: 1, text: "1 и 2 тоже заводи", images: []))
        let words = read(file)
        let theirs = await refusal { try await self.setOffer(desk, 1, 1, quote: "тоже заводи", by: self.other) }
        XCTAssertEqual(theirs, .taken(1))
        let missing = await refusal { try await self.setOffer(desk, 1, 1, task: 9, quote: "тоже заводи") }
        XCTAssertEqual(missing, .offerTaskMissing(9))
        XCTAssertEqual(missing?.routeFailureCode, "tracker_no_such_item")
        let anEpic = await refusal { try await self.setOffer(desk, 1, 1, task: 2, quote: "тоже заводи") }
        XCTAssertEqual(anEpic, .offerTaskMissing(2))
        let elsewhere = await refusal { try await self.setOffer(desk, 1, 2, quote: "тоже заводи") }
        XCTAssertEqual(elsewhere, .offerElsewhere(1, 2))
        XCTAssertEqual(elsewhere?.routeFailureCode, "tracker_offer_elsewhere")
        XCTAssertEqual(read(file), words)
        XCTAssertNotEqual(read(file), before)

        // Another project's offer takes a task of this list the owner named.
        try await task(desk, "Lib arrow", "status: deferred\n")
        _ = try await setOffer(desk, 1, 2, task: 3, quote: "тоже заводи")
        XCTAssertEqual(notes(file).last, "offer 2 decided by the owner: task #3")
        _ = try await decide(desk, 1, 1, .drop)
        let decided = await refusal { try await self.setOffer(desk, 1, 1, task: 3, quote: "тоже заводи") }
        XCTAssertEqual(decided, .offerDecided(1, 1))
    }

    /// The owner's words in the epic's feed count for the task they name,
    /// not for its sibling (the review of task 204, round 1): a line naming
    /// #2 is no word to #3; one naming the task made for the offer, or no
    /// task, is.
    func testTheEpicsWordsCountForTheTaskTheyName() async throws {
        let desk = try await desk()
        try await epic(desk, "Payments", ledBy: lead)
        try await task(desk, "Login", epic: 1, "status: working\nsession: claude A\n")
        let sibling = try await task(desk, "Export", epic: 1, "status: working\nsession: claude B\n")
        try await task(desk, "Refunds later", "status: deferred\n")
        try await offer(desk, 2)
        try await offer(desk, 3, by: other)
        try await offer(desk, 3, by: other)
        // The epic's words count only from a later second than the offer.
        let after = ISO8601DateFormatter().date(from: "2026-12-06T05:01:00Z")!
        let later = TrackerDesk(project: project, clock: { after }, zone: zone, isLive: { _ in true })
        let toTwo = "#2: по предложению 1 заводи задачу"
        _ = try await later.apply(.comment(number: 1, text: toTwo, images: []))

        let theirs = await refusal { try await self.setOffer(later, 3, 1, quote: toTwo, by: self.other) }
        XCTAssertEqual(theirs, .offerWord(3, 1))
        XCTAssertEqual(TrackerFormat.parse(read(sibling)).offers[1], .open)
        _ = try await setOffer(later, 2, 1, quote: toTwo)

        let toMade = "#4 и есть задача по находке Export"
        _ = try await later.apply(.comment(number: 1, text: toMade, images: []))
        _ = try await setOffer(later, 3, 1, task: 4, quote: toMade, by: other)
        let unnamed = "вторую находку Export тоже заводи"
        _ = try await later.apply(.comment(number: 1, text: unnamed, images: []))
        _ = try await setOffer(later, 3, 2, quote: unnamed, by: other)
        XCTAssertEqual(TrackerFormat.parse(read(sibling)).offers, [1: .task, 2: .task])
    }

    /// The owner's press on the epic's question about a task's offer is the
    /// word of the task the title names, not of its sibling (task 414).
    func testThePressOnTheEpicsQuestionDecidesTheOfferOfTheTaskItNames() async throws {
        let desk = try await desk()
        try await epic(desk, "Payments", ledBy: lead)
        try await task(desk, "Login", epic: 1, "status: working\nsession: claude A\n")
        let sibling = try await task(desk, "Export", epic: 1, "status: working\nsession: claude B\n")
        try await offer(desk, 2)
        try await offer(desk, 3, by: other)
        let after = ISO8601DateFormatter().date(from: "2026-12-06T05:01:00Z")!
        let later = TrackerDesk(project: project, clock: { after }, zone: zone, isLive: { _ in true })
        _ = try await later.apply(
            .agentAsk(
                number: 1, by: lead,
                question: TrackerQuestion(
                    number: 0, title: "#2, предложение 1: завести задачу?", text: "Как у #3.", by: "",
                    options: ["Завести", "Снять"], recommended: 1, reason: "r"),
                optional: false))
        _ = try await later.apply(.answerQuestion(number: 1, offer: 1, answer: .option(1)))

        let theirs = await refusal { try await self.setOffer(later, 3, 1, quote: "Завести", by: self.other) }
        XCTAssertEqual(theirs, .offerWord(3, 1))
        XCTAssertEqual(TrackerFormat.parse(read(sibling)).offers[1], .open)
        _ = try await setOffer(later, 2, 1, quote: "Завести")
    }

    /// DecisionStands: a decided offer is not decided again; an offer that
    /// is not there is a stale press.
    func testADecisionStands() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        _ = try await decide(desk, 1, 1, .drop)
        let before = read(file)

        for decision in [TrackerOfferState.task, .fix, .drop] {
            let again = await refusal { try await self.decide(desk, 1, 1, decision) }
            XCTAssertEqual(again, .offerDecided(1, 1), "\(decision)")
            XCTAssertEqual(again?.routeFailureCode, "tracker_offer_decided")
        }
        let missing = await refusal { try await self.decide(desk, 1, 5, .drop) }
        XCTAssertEqual(missing, .stageStale(1))
        XCTAssertEqual(read(file), before)
    }

    /// OfferNeverLost: the owner's delete of an offer's note drops it,
    /// and the decision says so; the task closes then.
    func testDeletingAnOffersNoteDropsIt() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        try await offer(desk, 1)
        let doc = TrackerFormat.parse(read(file))
        let at = try XCTUnwrap(doc.entries.firstIndex { TrackerFormat.offer(in: $0) != nil })

        _ = try await desk.apply(.deleteEntry(number: 1, entry: at, at: doc.entries[at].at, author: "note"))

        let after = TrackerFormat.parse(read(file))
        XCTAssertEqual(after.offers, [1: .drop])
        XCTAssertTrue(TrackerFormat.offers(in: after).isEmpty)
        XCTAssertEqual(notes(file).last, "offer 1 decided by the owner: dropped")
        let index = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertNil(index.item(1))
    }

    // MARK: A deferred task only on the owner's word

    /// LaterOnlyOnOwnersWord: a deferred task without the owner's words is
    /// refused; with words quoted from the feed of a task it holds, or from
    /// the prompts the helper heard, it goes in.
    func testADeferredTaskNeedsTheOwnersWords() async throws {
        let desk = try await desk()
        try await task(desk, "Login", "status: working\nsession: claude A\n")
        _ = try await desk.apply(.comment(number: 1, text: "Заведи отложенную на парсер.", images: []))
        func add(_ quote: String?, heard: [String] = []) -> TrackerChange {
            .agentAddTask(
                epic: nil, title: "Parser", body: nil, slug: nil, deferred: true, by: agent, quote: quote,
                heard: heard)
        }

        let none = await refusal { try await desk.apply(add(nil)) }
        XCTAssertEqual(none, .ownerWord)
        XCTAssertEqual(none?.routeFailureCode, "tracker_owner_word")
        let invented = await refusal { try await desk.apply(add("заведи всё, что найдёшь")) }
        XCTAssertEqual(invented, .ownerWord)
        // Another session's words are not this one's.
        let theirs = await refusal {
            try await desk.apply(
                .agentAddTask(
                    epic: nil, title: "Parser", body: nil, slug: nil, deferred: true, by: self.other,
                    quote: "отложенную на парсер"))
        }
        XCTAssertEqual(theirs, .ownerWord)
        let unchanged = await desk.index()
        XCTAssertEqual(unchanged.items.count, 1, "nothing made")

        let fromFeed = try await desk.apply(add("отложенную на парсер"))
        XCTAssertEqual(fromFeed.items.last?.status, .deferred)
        let fromPrompt = try await desk.apply(add("и на лексер", heard: ["Заведи и на лексер тоже"]))
        XCTAssertEqual(fromPrompt.items.count, 3)
        // The first note quotes the whole entry the quote stands in, as a
        // done on the owner's words does (codex review of task 167, P2-1).
        XCTAssertEqual(
            firstNote(of: try XCTUnwrap(fromFeed.items.last)),
            "added by app on the owner's word: Заведи отложенную на парсер.")
        XCTAssertEqual(
            firstNote(of: try XCTUnwrap(fromPrompt.items.last)),
            "added by app on the owner's word: Заведи и на лексер тоже")
    }

    /// A long entry is quoted as a done quotes it: cut to `longestQuote`
    /// around the quote (codex review of task 167, P2-1).
    func testADeferredTaskQuotesALongEntryCut() async throws {
        let desk = try await desk()
        let long = String(repeating: "слово ", count: 80) + "заведи отложенную на парсер"
        let index = try await desk.apply(
            .agentAddTask(
                epic: nil, title: "Parser", body: nil, slug: nil, deferred: true, by: agent,
                quote: "отложенную на парсер", heard: [long]))

        let said = try XCTUnwrap(TrackerDesk.quoted("отложенную на парсер", in: [long]))
        XCTAssertLessThanOrEqual(said.count, TrackerDesk.longestQuote)
        XCTAssertEqual(
            firstNote(of: try XCTUnwrap(index.items.last)), "added by app on the owner's word: \(said)")
    }

    /// The session's own words in the feed are not the owner's: a deferred
    /// task quoting its post is refused (codex review of task 167, P3-4).
    func testASessionDoesNotQuoteItself() async throws {
        let desk = try await desk()
        let file = try await task(desk, "Login", "status: working\nsession: claude A\n")
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Заведу отложенную на парсер."))
        let before = read(file)

        let refused = await refusal {
            try await desk.apply(
                .agentAddTask(
                    epic: nil, title: "Parser", body: nil, slug: nil, deferred: true, by: self.agent,
                    quote: "отложенную на парсер"))
        }

        XCTAssertEqual(refused, .ownerWord)
        XCTAssertEqual(read(file), before)
        let index = await desk.index()
        XCTAssertEqual(index.items.count, 1, "nothing made")
    }

    /// The text of the first entry of [item]'s feed.
    private func firstNote(of item: TrackerItem) -> String? {
        TrackerFormat.parse(read(item.folder + "/task.md")).entries.first?.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An open task needs no quote; nor does a lead's split of its epic.
    func testAnOpenTaskNeedsNoQuote() async throws {
        let desk = try await desk()
        try await epic(desk, "Payments", ledBy: lead)

        let open = try await desk.apply(
            .agentAddTask(epic: nil, title: "Logout", body: nil, slug: nil, by: agent))
        let split = try await desk.apply(
            .agentAddTask(epic: 1, title: "Refunds", body: nil, slug: nil, by: lead))

        XCTAssertEqual(open.items.first { $0.title == "Logout" }?.status, .open)
        XCTAssertEqual(split.items.first { $0.title == "Refunds" }?.epic, 1)
        let deferredSplit = await refusal {
            try await desk.apply(
                .agentAddTask(epic: 1, title: "Receipts", body: nil, slug: nil, deferred: true, by: self.lead))
        }
        XCTAssertEqual(deferredSplit, .ownerWord)
    }

    /// A task into another project needs the owner's words the helper
    /// gives, deferred or not.
    func testATaskFromAnotherProjectNeedsAQuote() async throws {
        let desk = try await desk()
        func add(_ quote: String?, heard: [String]) -> TrackerChange {
            .agentAddTask(
                epic: nil, title: "Loses the tab", body: nil, slug: nil, by: agent, from: "/Users/owner/dev/app",
                quote: quote, heard: heard)
        }

        let none = await refusal { try await desk.apply(add(nil, heard: ["заведи им задачу"])) }
        XCTAssertEqual(none, .ownerWord)
        let unheard = await refusal { try await desk.apply(add("заведи им задачу", heard: [])) }
        XCTAssertEqual(unheard, .ownerWord)

        let index = try await desk.apply(add("заведи им задачу", heard: ["Заведи им задачу на вкладки."]))
        let made = try XCTUnwrap(index.items.first)
        XCTAssertEqual(made.status, .deferred)
        // The note of the project it came from, then the owner's words
        // (codex review of task 167, P2-1).
        XCTAssertEqual(
            firstNote(of: made),
            "added from /Users/owner/dev/app by app on the owner's word: Заведи им задачу на вкладки.")
    }
}
