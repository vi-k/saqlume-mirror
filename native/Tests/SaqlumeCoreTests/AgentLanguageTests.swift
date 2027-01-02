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
                arguments: ["--guard", "--vendor", vendor.rawValue], input: input, socketURL: socket, data: folder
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

    /// How long an answer is judged and how much of it may be in another
    /// alphabet are the owner's (task 562): the bridge reads the file itself.
    func testTheAnswerIsJudgedByTheOwnersNumbers() throws {
        let run = scratch()
        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        let file = run.folder.appendingPathComponent(SettingsFile.name)
        XCTAssertNotNil(try run.stop(Self.english))
        try Data("sessions.language_letters = 1000\n".utf8).write(to: file)
        XCTAssertNil(try run.stop(Self.english), "shorter than the owner has it judged")
        let mixed = "Все шесть правок в окне, сборка новая. " + Self.english
        try Data("sessions.language_share = 5\n".utf8).write(to: file)
        XCTAssertNil(try run.stop(mixed))
        try Data("sessions.language_share = 90\n".utf8).write(to: file)
        XCTAssertNotNil(try run.stop(mixed))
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

    /// A turn after an ending session said it may be ended asks for the word
    /// again when it told the owner anything, a short question too, and not
    /// for one that said nothing (task 530).
    func testATurnAfterReadyToEndAsksForTheWordAgain() throws {
        let run = scratch()
        for vendor in [AgentVendor.claude, .codex] {
            try run.due.put(SummaryStopGuard.readyTurnMark, vendor: vendor, sessionID: "session-1")
            let reason = try XCTUnwrap(try run.stop("Какой взять?", vendor: vendor), "\(vendor)")
            XCTAssertTrue(reason.hasPrefix("Saqlume: you said this session may be ended"), reason)
            XCTAssertNil(try run.stop("Какой взять?", vendor: vendor), "once, \(vendor)")
            for quiet in [nil, "", "…"] {
                try run.due.put(SummaryStopGuard.readyTurnMark, vendor: vendor, sessionID: "session-1")
                XCTAssertNil(try run.stop(quiet, vendor: vendor), "\(String(describing: quiet)), \(vendor)")
            }
        }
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

    /// The answer of task 154, field names and quotes in English and all:
    /// its prose is in Russian, and only the owner's writing system had
    /// held it to Latin (`testAPastedErrorDoesNotSayTheOwnersWritingSystem`).
    func testARussianAnswerFullOfEnglishNamesIsRussian() throws {
        XCTAssertGreaterThan(WritingScript.share(of: "Cyrillic", in: Self.namesInRussian).share, 0.9)
        let run = scratch()
        try run.owners.put("Cyrillic", vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop(Self.namesInRussian))
        // The same answer in English is still sent back.
        XCTAssertNotNil(try run.stop(Self.namesInEnglish))
    }

    static let namesInRussian = """
        **1. Хук `StopFailure` (лучший путь).** В Claude Code 2.1.337 он есть. В описании хука \
        в самом CLI сказано: «Fires instead of Stop when an API error … ended the turn». В событии есть поля:
        - `error` — вид ошибки: `rate_limit`, `overloaded`, `server_error` и другие;
        - `error_details`;
        - `last_assistant_message`.

        **2. Файл сессии (запасной путь).** Ошибка записана в журнал беседы отдельной записью:
        - `"isApiErrorMessage": true`;
        - `model: "<synthetic>"`;
        - текст `API Error: Connection lost mid-response. The response above may be incomplete.`
        """
    static let namesInEnglish = """
        **1. The `StopFailure` hook (the better way).** Claude Code 2.1.337 has it. The CLI's own \
        description of it says: «Fires instead of Stop when an API error … ended the turn». Its event \
        has the fields `error`, `error_details` and `last_assistant_message`.
        """

    /// Chinese, Japanese and Thai put no spaces between their words, so a
    /// phrase was one word of prose, and went whole for a digit in it, or a
    /// name in Latin, or 一 and 什, which are numbers to Swift (task 312).
    func testAWritingWithNoSpacesKeepsItsLettersBesideDigitsAndNames() throws {
        XCTAssertEqual(WritingScript.dominant(in: "这是一个很严重的问题，什么时候能修好？"), "Han")
        let prose = WritingScript.prose("2026年的第3步又失败了，请看Stop的日志")
        for kept in ["年的第", "步又失败了", "请看", "Stop", "的日志"] {
            XCTAssertTrue(prose.contains(kept), "\(kept) in \(prose)")
        }
        XCTAssertFalse(prose.contains(where: \.isNumber), prose)
        XCTAssertEqual(WritingScript.dominant(in: "この問題は一日で直せますか？3つ目の手順で止まります"), "Han")
        XCTAssertEqual(WritingScript.dominant(in: "ขั้นตอนที่3ล้มเหลวอีกครั้งหลังจากรีสตาร์ท"), "Thai")
        // Words with spaces round them keep their rules: a name in code goes.
        XCTAssertFalse(WritingScript.prose("请看MdRich的日志").contains("MdRich"))

        let run = scratch()
        try run.owners.put("Han", vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop(Self.namesInChinese), "an answer in Chinese with names in English")
        XCTAssertNotNil(try run.stop(Self.namesInEnglish), "an answer in English")
    }

    static let namesInChinese = """
        这一轮的答案由 Stop hook 检查一次：如果 last assistant message 的语言不是用户的语言，Saqlume \
        就把这一轮退回一次。 Claude Code 和 Codex 都一样，每一个 Stop hook 都只看 prose 这一部分，\
        不看 code block 里的一行行命令。
        """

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
                AgentNotices.feedDue([.words, .answer("task 1")], answered: true, in: language),
                AgentNotices.summaryDueAfterNotice(in: language),
                AgentNotices.summaryDueWithAnswer(in: language),
                AgentNotices.waitingDue(before: nil, beside: false, answered: true, in: language),
                AgentNotices.limitWaitDue(beside: false, answered: true, in: language),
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

    /// A session whose turn came is asked to give back another device it does
    /// not use, in words that never change: the window looks the note up in
    /// the box by its whole text (task 472).
    func testTheGrantAsksForAnIdleDeviceBack() {
        for (language, asked) in [
            (AppLanguage.Resolved.en, "If you hold another device and run nothing on it now"),
            (.ru, "Если держишь другое устройство и сейчас на нём ничего не идёт"),
        ] {
            let notice = AgentNotices.grant(device: "R5CX", until: "14:00", in: language)
            XCTAssertTrue(notice.contains(asked), notice)
            XCTAssertTrue(notice.contains("drop_device"), notice)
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

    /// An error the owner pasted is not the owner's language: a few words in
    /// Russian before a longer error in English held the session's Russian
    /// answer to Latin and sent it back (task 154; the session of task 125,
    /// 2026-12-05). A message mostly in Latin with words in another system
    /// keeps the system the owner wrote in before, when it is one of them:
    /// Latin is what errors, logs and code are in whatever the language.
    func testAPastedErrorDoesNotSayTheOwnersWritingSystem() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)
        var session = 0
        func prompt(_ words: String) async throws -> String? {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "session-\(session)",
                cwdBasename: "project", timestamp: fixture.clock.now(), prompt: words
            )), context: .unknown)
            return owners.read(vendor: .claude, sessionID: "session-\(session)")
        }
        let error = "∷ API Error: Connection lost mid-response. The response above may be incomplete."

        // The owner's very messages of 2026-12-05.
        session = 1
        let asked = try await prompt("сейчас у тебя возникла ошибка из-за потери соединения. как узнать об этом?")
        XCTAssertEqual(asked, "Cyrillic")
        let pasted = try await prompt("вот текст ошибки: \(error)")
        XCTAssertEqual(pasted, "Cyrillic", "Russian words before a pasted error")
        let shorter = try await prompt("текст ошибки: \(error)")
        XCTAssertEqual(shorter, "Cyrillic", "fewer of them")
        // The guard reads the box as the helper left it.
        let run = scratch()
        try run.owners.put(try XCTUnwrap(shorter), vendor: .claude, sessionID: "session-1")
        XCTAssertNil(try run.stop(Self.namesInRussian), "the answer of 2026-12-05")
        XCTAssertNotNil(try run.stop(Self.namesInEnglish), "an answer in English")

        // With nothing held before, such a message says none.
        session = 2
        let unheld = try await prompt("текст ошибки: \(error)")
        XCTAssertNil(unheld)
        // A bare error, no words of the owner's own, says Latin.
        let bare = try await prompt(error)
        XCTAssertEqual(bare, "Latin")

        session = 3
        let chinese = try await prompt("这个面板在连接断开以后就不再显示任何内容了")
        XCTAssertEqual(chinese, "Han")
        let chineseError = try await prompt("这是错误: \(error)")
        XCTAssertEqual(chineseError, "Han")

        // An owner who writes in English keeps it over words in another system.
        session = 4
        let english = try await prompt("please fix the panel, it stays silent after the connection drops")
        XCTAssertEqual(english, "Latin")
        let named = try await prompt(
            "I pressed Сбросить настройки in the window and now the whole app crashes on every start, "
                + "what should I do?")
        XCTAssertEqual(named, "Latin")
        let button = try await prompt("the button says Отмена, what now?")
        XCTAssertEqual(button, "Latin")
        // Nor do names in Latin unsay a message in Cyrillic.
        let russian = try await prompt("почини, пожалуйста, Stop hook: после обрыва связи панель молчит")
        XCTAssertEqual(russian, "Cyrillic")
        await running.runtime.shutdown()
    }

    /// A text the owner pasted, which Claude Code wraps in
    /// `<pasted_content …>`, is not the owner's words: an error pasted in
    /// English alone, in a conversation in Russian, held the next answer in
    /// Russian to Latin and sent it back (task 313). A paste alone, no word
    /// of the owner's own beside it, keeps the system held, as a line of the
    /// window does; the words beside one say the owner's writing system as a
    /// message of them alone would, and a few say none, as a short message
    /// does.
    func testAPastedTextIsNotTheOwnersWords() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)
        var session = 0
        func prompt(_ words: String) async throws -> String? {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "session-\(session)",
                cwdBasename: "project", timestamp: fixture.clock.now(), prompt: words
            )), context: .unknown)
            return owners.read(vendor: .claude, sessionID: "session-\(session)")
        }
        let error = """
            Error: the build failed because the module cache is stale.
            Remove the derived data and build again; the cache is rebuilt then.
            """
        func pasted(_ text: String, id: String = "1") -> String {
            "<pasted_content id=\"\(id)\">\n\(text)\n</pasted_content id=\"\(id)\">"
        }

        session = 1
        let asked = try await prompt("почини сборку, она снова падает после обновления")
        XCTAssertEqual(asked, "Cyrillic")
        let alone = try await prompt(pasted(error))
        XCTAssertEqual(alone, "Cyrillic", "a paste alone keeps the owner's system")
        let run = scratch()
        if let alone { try run.owners.put(alone, vendor: .claude, sessionID: "session-1") }
        XCTAssertNil(try run.stop(Self.russian), "the next answer in Russian")
        XCTAssertNotNil(try run.stop(Self.english), "the next answer in English")

        // Words beside it say the system as they would alone.
        session = 2
        let beside = try await prompt("вот что пишет сборка, посмотри внимательно\n\(pasted(error))")
        XCTAssertEqual(beside, "Cyrillic")
        let short = try await prompt("глянь\n\(pasted(error, id: "2"))")
        XCTAssertNil(short, "a few words say none, as a short message does")
        // Two pastes and a tag with more to it than an id.
        session = 3
        let two = try await prompt(
            "\(pasted(error))\nи ещё одна ошибка из журнала\n<pasted_content id=\"9\" lines=\"2\">\n\(error)\n"
                + "</pasted_content id=\"9\">")
        XCTAssertEqual(two, "Cyrillic")
        await running.runtime.shutdown()
    }

    /// A paste longer than the hook carries comes cut, its closing tag gone
    /// with the rest (`SessionSummary.longestAnswer`): it runs to the end of
    /// the text then, and the log in it is not the owner's words either
    /// (the review of task 313). A tag named inside a line is no paste.
    func testAPasteTheHookCutIsNotTheOwnersWords() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)
        var session = 0
        func submit(_ prompt: String) async throws -> String? {
            let input = try JSONSerialization.data(withJSONObject: [
                "session_id": "session-\(session)", "cwd": "/Users/example/work/project",
                "hook_event_name": "UserPromptSubmit", "prompt": prompt,
            ])
            let event = try HookSanitizer.sanitize(vendor: .claude, input: input, receivedAt: fixture.clock.now())
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
            return owners.read(vendor: .claude, sessionID: "session-\(session)")
        }
        let log = String(
            repeating: "warning: the module cache is stale and the build goes on without it\n",
            count: SessionSummary.longestAnswer / 60)
        XCTAssertGreaterThan(log.count, SessionSummary.longestAnswer)
        let pasted = "<pasted_content id=\"1\">\n\(log)</pasted_content id=\"1\">"

        session = 1
        let asked = try await submit("почини сборку, она снова падает после обновления")
        XCTAssertEqual(asked, "Cyrillic")
        let alone = try await submit(pasted)
        XCTAssertEqual(alone, "Cyrillic", "a long paste alone")
        let after = try await submit("\(pasted)\nпосмотри, что тут не так, пожалуйста")
        XCTAssertEqual(after, "Cyrillic", "words after a long paste, cut with it")

        // A tag named inside a line is the owner's words, and so is what
        // follows it.
        session = 2
        let named = try await submit("почему в промпте видно <pasted_content id=\"1\"> вместо самого текста ошибки?")
        XCTAssertEqual(named, "Cyrillic")
        await running.runtime.shutdown()
    }

    /// Claude Code's notice that another session went idle comes by the
    /// hook the owner's words come by, with no tag before it: read as the
    /// owner's, it held the owner to Latin and sent Russian answers back
    /// twice on 2026-12-07, and stood in the feed of task 166 as the owner's
    /// (task 311). It is a notice of the program's, as a background task's
    /// is: the owner's writing system, words and conversation keep none of it.
    func testACrossSessionIdleNoticeIsNotTheOwnersWords() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .ru),
            preferredLanguages: ["en-US"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)
        func submit(_ prompt: String) async throws {
            let input = try JSONSerialization.data(withJSONObject: [
                "session_id": "session-1", "cwd": "/Users/example/work/project",
                "hook_event_name": "UserPromptSubmit", "prompt": prompt,
            ])
            let event = try HookSanitizer.sanitize(vendor: .claude, input: input, receivedAt: fixture.clock.now())
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        }

        try await submit("сдавай на приёмку, когда влили исправление")
        XCTAssertEqual(owners.read(vendor: .claude, sessionID: "session-1"), "Cyrillic")
        try await submit(HookSanitizerTests.crossSessionIdleNotice)
        XCTAssertEqual(owners.read(vendor: .claude, sessionID: "session-1"), "Cyrillic", "the owner's system kept")
        let entries = await running.daemon.sessionConversations.entries(key: "claude:session-1")
        XCTAssertEqual(entries.map(\.text), ["сдавай на приёмку, когда влили исправление"], "the conversation")
        let heard = await running.daemon.ownersPrompts(heardBy: "claude session-1", process: nil)
        XCTAssertEqual(heard, ["сдавай на приёмку, когда влили исправление"], "the words for the feeds")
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
