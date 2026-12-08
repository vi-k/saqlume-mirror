import Foundation
import XCTest
@testable import SaqlumeCore

/// The owner's word of 2026-11-20, «все три», after a session answered an
/// owner who writes in Russian in English for eight lines: the end of a turn
/// in another writing system than the owner's message is sent back, and the
/// hooks speak to sessions in the window's language.
final class AgentLanguageTests: XCTestCase {
    // MARK: - Writing systems

    func testTheProseOfAMessageSaysItsWritingSystemNotItsCode() {
        XCTAssertEqual(WritingScript.dominant(in: "почини панель, пожалуйста"), "Cyrillic")
        XCTAssertEqual(WritingScript.dominant(in: "fix the panel, please"), "Latin")
        XCTAssertEqual(WritingScript.dominant(in: "διόρθωσε το πάνελ σε παρακαλώ"), "Greek")
        // Code, paths, names and versions are Latin in every language.
        let russian = """
            Готово: `MdRich` рисует таблицу в lib/markdown/md_rich.dart, коммит 82181855b,
            ветка worktree-history-chat влита в `main`.
            ```
            swift build && flutter test test/console/conversation_chat_test.dart
            ```
            """
        XCTAssertEqual(WritingScript.dominant(in: russian), "Cyrillic")
        XCTAssertGreaterThan(WritingScript.share(of: "Cyrillic", in: russian).share, 0.9)
        // Too little prose, or no one system most of it, says none.
        XCTAssertNil(WritingScript.dominant(in: "ок"))
        XCTAssertNil(WritingScript.dominant(in: "`swift build` lib/a.dart"))
        XCTAssertNil(WritingScript.dominant(in: "half of it here, половина здесь"))
    }

    // MARK: - The stop guard

    private struct Run {
        let folder: URL
        var socket: URL { folder.appendingPathComponent("helper.sock") }
        var owners: LeaseNoticeBox { LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder) }
        var due: LeaseNoticeBox { LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder) }

        func stop(_ said: String?, vendor: AgentVendor = .claude, active: Bool = false) throws -> String? {
            var object: [String: Any] = [
                "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop",
                "stop_hook_active": active,
            ]
            object["last_assistant_message"] = said
            let input = try JSONSerialization.data(withJSONObject: object)
            guard let output = HookBridgeRunner().guardAnswer(
                arguments: ["--guard", "--vendor", vendor.rawValue], input: input, socketURL: socket
            ) else { return nil }
            let printed = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
            XCTAssertEqual(printed["decision"] as? String, "block")
            return printed["reason"] as? String
        }
    }

    private func scratch() -> Run {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("language-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return Run(folder: folder)
    }

    static let english = """
        I've made all six changes you asked for in «История 2», and they're in the window. \
        The build is from 14:31:49 and the window restarted at 14:31:55.
        """
    static let russian = """
        Все шесть правок «Истории 2» в окне: сборка 14:31:49, окно поднято в 14:31:55. \
        Таблица в `md_rich.dart` теперь своей раскладкой.
        """

    func testAnAnswerInAnotherWritingSystemThanTheOwnersIsSentBackOnce() throws {
        let run = scratch()
        for vendor in [AgentVendor.claude, .codex] {
            try run.owners.put("Cyrillic", vendor: vendor, sessionID: "session-1")
            let reason = try XCTUnwrap(try run.stop(Self.english, vendor: vendor), "\(vendor)")
            XCTAssertTrue(reason.hasPrefix("Saqlume: your last message to the owner is not in the language"), reason)
            XCTAssertNil(try run.stop(Self.english, vendor: vendor, active: true), "rewritten once, \(vendor)")
            XCTAssertNil(try run.stop(Self.russian, vendor: vendor), "\(vendor)")
            // Read, not taken: the next turn of the same message is held too.
            XCTAssertNotNil(try run.stop(Self.english, vendor: vendor), "\(vendor)")
        }
        try run.owners.put("Cyrillic", vendor: .agy, sessionID: "session-1")
        XCTAssertNil(try run.stop(Self.english, vendor: .agy))
    }

    func testAShortOrUnknownAnswerOrOwnerSendsNothingBack() throws {
        let run = scratch()
        XCTAssertNil(try run.stop(Self.english), "the owner's system unknown")
        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop("Done, see `main`."), "too few letters")
        XCTAssertNil(try run.stop(nil), "no message")
        XCTAssertNil(try run.stop("```\nswift build && swift test --filter AgentLanguageTests\n```"), "code only")
        try run.owners.put("Latin", vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop(Self.english), "the owner writes in Latin")
        XCTAssertNotNil(try run.stop(Self.russian), "and the answer is in Cyrillic")
    }

    /// Both reasons at once go back in one word: the second round, which
    /// the vendor marks as sent back, would say neither.
    func testADriftAndASummaryDueGoBackTogether() throws {
        let run = scratch()
        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        try run.due.put("due", vendor: .claude, sessionID: "session-1")
        let reason = try XCTUnwrap(try run.stop(Self.english))
        XCTAssertTrue(reason.contains("not in the language"), reason)
        XCTAssertTrue(reason.contains("you have not passed suggestions"), reason)
    }

    /// A turn the owner did not start — a background task's notice, a line
    /// of the window — owes its suggestions only when it tells the owner
    /// something (task 57): a quiet turn ends as it is, and the notice goes
    /// with it either way.
    func testATurnTheOwnerDidNotStartIsSentBackOnlyWhenItSaysSomething() throws {
        let run = scratch()
        for vendor in [AgentVendor.claude, .codex] {
            try run.due.put(SummaryStopGuard.noticeTurnMark, vendor: vendor, sessionID: "session-1")
            let reason = try XCTUnwrap(try run.stop(Self.russian, vendor: vendor), "\(vendor)")
            XCTAssertTrue(reason.hasPrefix("Saqlume: you told the owner something in a turn they did not start"), reason)
            XCTAssertNil(try run.stop(Self.russian, vendor: vendor), "once, \(vendor)")

            for quiet in [nil, "Проверка ещё идёт.", "«\(Self.english)»", "```\n\(Self.english)\n```"] {
                try run.due.put(SummaryStopGuard.noticeTurnMark, vendor: vendor, sessionID: "session-1")
                XCTAssertNil(try run.stop(quiet, vendor: vendor), "\(String(describing: quiet)), \(vendor)")
                XCTAssertNil(run.due.read(vendor: vendor, sessionID: "session-1"), "taken, \(vendor)")
            }
        }
        // Forty letters tell the owner something, thirty-nine do not.
        try run.due.put(SummaryStopGuard.noticeTurnMark, vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop(String(repeating: "а", count: 39)))
        try run.due.put(SummaryStopGuard.noticeTurnMark, vendor: .claude, sessionID: "session-1")
        XCTAssertNotNil(try run.stop(String(repeating: "а", count: 40)))

        // The owner's message owes them however short the answer.
        try run.due.put("due", vendor: .claude, sessionID: "session-1")
        let reason = try XCTUnwrap(try run.stop("Ок."))
        XCTAssertTrue(reason.hasPrefix("Saqlume: you have not passed suggestions"), reason)
    }

    /// Quotes are someone else's words: a Russian answer that quotes a rule
    /// in English at length is still in Russian (task 57).
    func testQuotesDoNotSayTheAnswersWritingSystem() throws {
        let rule = "Before you end a turn, pass suggestions: what the owner might send you next, "
            + "in the order you think best."
        for quoted in ["«\(rule)»", "“\(rule)”", "\"\(rule)\"", "„\(rule)“"] {
            let answer = "Правило звучит так: \(quoted) Значит, подсказки нужны и тут."
            XCTAssertEqual(WritingScript.dominant(in: answer), "Cyrillic", answer)
        }
        let block = "Вот что сказано в инструкции:\n> \(rule)\n> \(rule)\nЗначит, подсказки нужны."
        XCTAssertEqual(WritingScript.dominant(in: block), "Cyrillic", block)
        // Quotes in quotes go whole, and a mark without its pair keeps the rest.
        XCTAssertEqual(
            WritingScript.withoutQuotes("а «б „c d“ е» ж").split(separator: " ").joined(separator: " "), "а ж"
        )
        XCTAssertTrue(WritingScript.prose("он сказал « и ушёл домой").contains("ушёл"))
        XCTAssertTrue(WritingScript.prose("один \" и дальше").contains("дальше"))
        // Inches are no quote (task 57's review).
        let inches = WritingScript.prose("На 24\" проверка прошла успешно, на 27\" тоже.")
        XCTAssertTrue(inches.contains("проверка") && inches.contains("успешно"), inches)
        XCTAssertFalse(WritingScript.prose("он сказал \"Done and dusted\".").contains("Done"))

        let run = scratch()
        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop("Правило звучит так: «\(rule) \(rule)» Значит, подсказки нужны и тут."))
        // English outside the quotes is still a drift.
        XCTAssertNotNil(try run.stop("\(Self.english) «\(Self.russian)»"))
    }

    // MARK: - The window's language

    func testTheHooksSpeakInTheLanguageTheHelperLeft() throws {
        let run = scratch()
        XCTAssertEqual(AgentNotices.read(socketURL: run.socket), .en, "nothing left yet")
        AgentNotices.write(.ru, socketURL: run.socket)
        XCTAssertEqual(AgentNotices.read(socketURL: run.socket), .ru)

        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        try run.due.put("due", vendor: .claude, sessionID: "session-1")
        let reason = try XCTUnwrap(try run.stop(Self.english))
        XCTAssertTrue(reason.hasPrefix("Saqlume: твоё последнее сообщение владельцу"), reason)
        XCTAssertTrue(reason.contains("ты не передал suggestions"), reason)

        var said = Data()
        HookBridgeRunner().run(
            arguments: ["--vendor", "claude"],
            input: Data(#"{"session_id":"s","cwd":"/tmp/p","hook_event_name":"UserPromptSubmit","prompt":"почини"}"#.utf8),
            transport: SilentTransport(),
            languageBeside: run.socket,
            output: { said.append($0) }
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
        let context = try XCTUnwrap(
            (object["hookSpecificOutput"] as? [String: Any])?["additionalContext"] as? String
        )
        XCTAssertTrue(context.hasPrefix("Saqlume: на сообщение владельца отвечай текстом в чат"), context)
    }

    func testEveryNoticeHasBothLanguages() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        for language in AppLanguage.Resolved.allCases {
            let notices = [
                AgentNotices.summaryReminder(in: language),
                AgentNotices.summaryDue(in: language),
                AgentNotices.summaryDueAfterNotice(in: language),
                AgentNotices.summaryDueWithAnswer(in: language),
                AgentNotices.languageDrift(in: language),
                AgentNotices.unansweredOwner(at: "13:32", said: "?", in: language),
                AgentNotices.unansweredOwner(at: nil, said: "?", in: language),
                AgentNotices.staleStep(.stepTaken, at: moment, in: language),
                AgentNotices.staleStep(.unchanged(since: moment.addingTimeInterval(-600)), at: moment, in: language),
                AgentNotices.handover(device: "R5CX", toOwner: true, until: "14:00", in: language),
                AgentNotices.handover(device: "R5CX", toOwner: false, until: "14:00", in: language),
                AgentNotices.seize(device: "R5CX", at: "14:00", in: language),
                AgentNotices.grant(device: "R5CX", until: "14:00", in: language),
            ]
            let script = language == .ru ? "Cyrillic" : "Latin"
            for notice in notices {
                XCTAssertTrue(notice.hasPrefix("Saqlume: "), notice)
                XCTAssertEqual(WritingScript.dominant(in: notice), script, notice)
            }
        }
    }

    /// Every refusal of the guard in both languages, the command quoted
    /// first and the phone named as the helper lists it.
    func testEveryGuardRefusalHasBothLanguages() {
        let session = AgentNotices.Holder.session("lease-a")
        var refusals: [AgentNotices.Refusal] = [
            .heldWithAppUnread(device: "R5CX", holder: session, apps: ["com.example.a"], until: "14:00"),
            .unlistedPhones(name: "R5CX"),
            .unlistedPhones(name: nil),
            .severalPhones(name: "R5CX", fits: ["R5CX", "R5CY"], device: "R5CX", holder: .owner, until: "14:00"),
            .severalConnected(device: "R5CX", holder: .unnamed(vendor: "codex"), until: "14:00"),
            .severalConnected(device: "R5CX", holder: .unnamed(vendor: nil), until: "14:00"),
            .noLease(target: "R5CX"),
        ]
        for tools in [true, false] {
            refusals += [
                .held(device: "R5CX", holder: session, until: "14:00", tools: tools),
                .heldWithNoApps(device: "R5CX", holder: session, until: "14:00", tools: tools),
                .heldWithSameApp(device: "R5CX", holder: session, until: "14:00", app: "com.example.a", tools: tools),
                .unreadablePhone(tools: tools),
                .unknownPhone(name: "R5CX", tools: tools),
            ]
        }
        for language in AppLanguage.Resolved.allCases {
            let script = language == .ru ? "Cyrillic" : "Latin"
            for refusal in refusals {
                let said = AgentNotices.refusal(refusal, of: "adb install", in: language)
                XCTAssertTrue(said.hasPrefix("`adb install`: "), said)
                XCTAssertEqual(WritingScript.dominant(in: said), script, said)
                if case .unreadablePhone = refusal { continue }
                if case .unlistedPhones(nil) = refusal { continue }
                XCTAssertTrue(said.contains("R5CX"), said)
            }
        }
        // A phone the session holds no lease on, with no name to give.
        for language in AppLanguage.Resolved.allCases {
            let said = AgentNotices.refusal(.noLease(target: nil), of: "flutter run", in: language)
            XCTAssertFalse(said.contains("device \""), said)
        }
    }

    // MARK: - The helper

    /// The owner's message leaves its writing system for the stop guard,
    /// and the window's language for the bridge.
    func testTheOwnersMessageLeavesItsWritingSystemAndTheWindowsLanguage() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func prompt(_ words: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "session-1",
                cwdBasename: "project", timestamp: fixture.clock.now(), prompt: words
            )), context: .unknown)
        }
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)

        try await prompt("расскажи, почему ты перешёл на английский")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Cyrillic")
        XCTAssertEqual(AgentNotices.read(socketURL: socket), .ru)

        try await prompt("now in English, please")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Latin")

        try await prompt("ок")
        XCTAssertNil(owners.read(vendor: .codex, sessionID: "session-1"), "a message that says none")
        await running.runtime.shutdown()
    }

    /// A line the window typed into the console is not the owner's message:
    /// neither a note (`Saqlume: …`) nor an event of the tracker's stages
    /// (`[event 50-1] Saqlume: …`) says the writing system the session
    /// answers the owner in (task 64).
    func testAWindowsLineLeavesTheOwnersWritingSystem() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func prompt(_ words: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "session-1",
                cwdBasename: "project", timestamp: fixture.clock.now(), prompt: words
            )), context: .unknown)
        }
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)

        try await prompt("возьми задачу и доведи до приёмки")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Cyrillic")

        try await prompt("Saqlume: the owner closed task 50 \"Fix the login\".")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Cyrillic", "a note of the window")

        try await prompt(
            "[event 50-1] Saqlume: the owner accepted stage \"Requirements\" of task 50 \"Fix the login\": "
                + "go on to the next stage with set_stage.")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Cyrillic", "an event of the stages")

        // The window prints the events of one change together.
        try await prompt(
            "[event 50-2] Saqlume: the owner returned task 50 \"Fix the login\" to stage \"Design\".\n\n"
                + "[event 50-3] Saqlume: the owner set task 50 \"Fix the login\" to work on its own.")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Cyrillic", "events together")

        // Words that only quote an event are the owner's.
        try await prompt("why did [event 50-1] Saqlume: the owner accepted come up twice?")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Latin")
        try await prompt("[event 50] Saqlume: what is this event without a count?")
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: "session-1"), "Latin")
        await running.runtime.shutdown()
    }
}

/// A transport that takes every frame and keeps none.
private struct SilentTransport: HookBridgeTransport {
    func send(_ frame: Data) throws {}
}
