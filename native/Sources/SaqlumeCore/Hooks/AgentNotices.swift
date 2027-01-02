import Foundation

/// What Saqlume tells an agent session through its hooks, in the language the
/// owner reads the window in (`AppLanguage`). A notice in English beside an
/// owner who writes in Russian pulls the session's own next line into
/// English: the owner's word of 2026-11-20, after eight lines of a session
/// in English, «все три», the second of them «напоминания хука Saqlume —
/// на языке окна».
///
/// The bridge runs apart from the helper and has no settings: the helper
/// writes the language it resolves beside its socket ([write]) at each of
/// the owner's messages, and the bridge reads it there ([read]). Nothing
/// written yet is English.
enum AgentNotices {
    /// The file of the language, in the folder of the boxes
    /// (`HelperPlaces.boxes`).
    static func languageURL(boxes: URL) -> URL {
        boxes.appendingPathComponent("agent-language", isDirectory: false)
    }

    /// The same, beside [socketURL]: where it is when everything lies under
    /// one folder.
    static func languageURL(socketURL: URL) -> URL {
        languageURL(boxes: socketURL.deletingLastPathComponent())
    }

    static func read(boxes: URL) -> AppLanguage.Resolved {
        guard let data = try? Data(contentsOf: languageURL(boxes: boxes)),
              let word = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return .en }
        return AppLanguage.Resolved(rawValue: word) ?? .en
    }

    static func read(socketURL: URL) -> AppLanguage.Resolved {
        read(boxes: socketURL.deletingLastPathComponent())
    }

    /// Writes [language] when the file says another.
    static func write(_ language: AppLanguage.Resolved, boxes: URL) {
        guard read(boxes: boxes) != language
                || !FileManager.default.fileExists(atPath: languageURL(boxes: boxes).path)
        else { return }
        try? Data(language.rawValue.utf8).write(to: languageURL(boxes: boxes), options: .atomic)
    }

    static func write(_ language: AppLanguage.Resolved, socketURL: URL) {
        write(language, boxes: socketURL.deletingLastPathComponent())
    }

    /// Before the workflow's words to a session without a task
    /// (`TrackerNoTask`, task 612).
    static func noTask(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "Saqlume: you hold no open task in the tracker."
        case .ru: "Saqlume: у тебя нет открытой задачи в трекере."
        }
    }

    /// Beside the owner's message (`HookBridgeRunner.summaryReminder`).
    static func summaryReminder(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: answer the owner's message with text in the chat: the set_summary line "
                + "under the console and your thinking are not an answer. If it came while your turn "
                + "went on, answer it with text in your turn's last message at the latest: a line "
                + "between tool calls does not always reach the owner. "
                + "If this message changes what you work on or what you are doing now, "
                + "call set_summary before going on, and again whenever your step changes. "
                + "Before you end the turn, pass suggestions in set_summary: what the owner might "
                + "send you next, if there are obvious ways to go on, in the order you think best, "
                + "and by their numbers the ones you recommend in recommended "
                + "and the ones the owner has to correct before sending in drafts. "
                + "If something will still wake you after the turn, pass waiting: whether you wait for the "
                + "owner or for work of your own. "
                + "If set_summary is deferred, load it through tool search first."
        case .ru:
            "Saqlume: на сообщение владельца отвечай текстом в чат: строка set_summary под "
                + "консолью и твои размышления — не ответ. Если оно пришло посреди хода, ответь "
                + "на него текстом не позже последнего сообщения хода: строка между вызовами "
                + "доходит до владельца не всегда. "
                + "Если это сообщение меняет то, над чем ты работаешь, или то, что ты делаешь "
                + "сейчас, вызови set_summary, прежде чем продолжать, и снова при каждой смене шага. "
                + "Перед концом хода передай в set_summary suggestions: что владелец может прислать "
                + "тебе дальше, если есть очевидные пути, в лучшем на твой взгляд порядке; их номера — "
                + "в recommended для тех, что советуешь, и в drafts для тех, что владельцу надо "
                + "поправить перед отправкой. Если после хода тебя ещё что-то разбудит, передай waiting: "
                + "ждёшь ты владельца или свою работу. Если set_summary отложен, сперва загрузи его через "
                + "поиск инструментов."
        }
    }

    /// At the end of a turn whose suggestions are still due
    /// (`SummaryStopGuard`).
    static func summaryDue(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: you have not passed suggestions in set_summary since the owner's last message. "
                + "If a set_summary call failed, call it again on its own. Pass suggestions: what the "
                + "owner might send you next, or an empty list if there is nothing to suggest. "
                + "If set_summary is deferred, load it through tool search first. "
                + "Then end the turn again without a word more to the owner: what you said "
                + "before stands, and no line about the suggestions is needed."
        case .ru:
            "Saqlume: с последнего сообщения владельца ты не передал suggestions в set_summary. "
                + "Если вызов set_summary упал, повтори его отдельно. Передай suggestions: что "
                + "владелец может прислать тебе дальше, или пустой список, если предложить нечего. "
                + "Если set_summary отложен, сперва загрузи его через поиск инструментов. "
                + "Затем снова закончи ход, не добавляя владельцу ни слова: сказанное остаётся "
                + "в силе, строка о предложениях не нужна."
        }
    }

    /// [summaryDue] of a turn sent back for the owner's message unanswered
    /// too (`MidTurnAnswerGuard`): the answer is the turn's last message, after
    /// the call, and not «without a word more» (the review of 2026-12-07).
    static func summaryDueWithAnswer(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: you have not passed suggestions in set_summary since the owner's last message. "
                + "If a set_summary call failed, call it again on its own. Pass suggestions: what the "
                + "owner might send you next, or an empty list if there is nothing to suggest. "
                + "If set_summary is deferred, load it through tool search first. "
                + "Write the answer to the owner after that call, as the turn's last message."
        case .ru:
            "Saqlume: с последнего сообщения владельца ты не передал suggestions в set_summary. "
                + "Если вызов set_summary упал, повтори его отдельно. Передай suggestions: что "
                + "владелец может прислать тебе дальше, или пустой список, если предложить нечего. "
                + "Если set_summary отложен, сперва загрузи его через поиск инструментов. "
                + "Ответ владельцу напиши после этого вызова, последним сообщением хода."
        }
    }

    /// At the end of a turn the owner did not start, a background task's
    /// notice or a line of the window, in which the session told the owner
    /// something and passed no suggestions in it: those of before were for
    /// what it said before (task 437) (`SummaryStopGuard`).
    static func summaryDueAfterNotice(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: you told the owner something in a turn they did not start (a background "
                + "task's notice or a line of the window), and passed no suggestions to set_summary "
                + "in it: the ones from before, if any, were for what you said before. Pass "
                + "suggestions for what you said now: what the owner might send you next, the same "
                + "ones if they still fit, or an empty list if there is nothing to suggest. If set_summary is deferred, load it through tool search first. "
                + "Then end the turn again without a word more to the owner: what you said "
                + "before stands, and no line about the suggestions is needed."
        case .ru:
            "Saqlume: ты сказал владельцу что-то в ходе, который начал не он (уведомление фоновой "
                + "задачи или строка окна), а suggestions в set_summary в этом ходе не передал: "
                + "прежние, если есть, — к сказанному раньше. Передай suggestions к сказанному "
                + "сейчас: что владелец может прислать тебе дальше, те же, если они ещё подходят, "
                + "или пустой список, если предложить нечего. Если set_summary отложен, сперва загрузи его через поиск "
                + "инструментов. Затем снова закончи ход, не добавляя владельцу ни слова: сказанное "
                + "остаётся в силе, строка о предложениях не нужна."
        }
    }

    /// At the end of a turn that leaves something to wake the session and no
    /// word of what it waits for (task 529). [before] is what it said it
    /// waits for last; [beside] another reason that asks for `set_summary`
    /// already, [answered] whether the owner's message has its answer.
    static func waitingDue(
        before: String?, beside: Bool, answered: Bool, in language: AppLanguage.Resolved
    ) -> String {
        switch language {
        case .en:
            (beside ? "In the same call pass waiting too: something" : "Saqlume: your turn ends, something")
                + " of yours will still wake you, and the owner is not told whether you wait for them. "
                + (beside ? "The fields of waiting: " : "Call set_summary with waiting: ")
                + "for: owner if without their answer the work goes no further, own if your own work wakes you and "
                + "you need nothing of them; what: what you wait for; overdue_in, with own: after how long something "
                + "is wrong."
                + (before.map { " Last you waited for «\($0)»: if it is the same, repeat what word for word." } ?? "")
                + (beside || !answered ? "" : " If set_summary is deferred, load it through tool search first. Then "
                    + "end the turn again without a word more to the owner: what you said before stands.")
        case .ru:
            (beside ? "Тем же вызовом передай и waiting: тебя" : "Saqlume: ход кончается, тебя")
                + " ещё разбудит что-то своё, а владельцу не сказано, ждёшь ли ты его. "
                + (beside ? "Поля waiting: " : "Вызови set_summary с waiting: ")
                + "for — owner, если без ответа владельца работа дальше не пойдёт, own, если тебя разбудит своя "
                + "работа и от владельца ничего не нужно; what — чего ждёшь; overdue_in, только с own, — через "
                + "сколько что-то не так."
                + (before.map { " В прошлый раз ты ждал «\($0)»: если ждёшь того же, повтори what слово в слово." } ?? "")
                + (beside || !answered ? "" : " Если set_summary отложен, сперва загрузи его через поиск "
                    + "инструментов. Затем снова закончи ход, не добавляя владельцу ни слова: сказанное остаётся "
                    + "в силе.")
        }
    }

    /// At the end of a turn under Claude Code's note that the limit is reached
    /// (task 666), asked once a note: a session with work left is told to go
    /// on after the reset, and the owner is called to any other.
    static func limitWaitDue(beside: Bool, answered: Bool, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            (beside ? "In the same call pass waiting too: the" : "Saqlume: your turn ends, and the")
                + " usage limit is reached. Is work left that needs only the limit? "
                + (beside ? "The fields of waiting: " : "Call set_summary with waiting: ")
                + "for: limit if so, even if something of yours will wake you before the reset: saqlume tells you to "
                + "go on once the limit resets; owner if all is done, or the work goes no further without the "
                + "owner's answer; what: the work left, or what you need of the owner."
                + (beside || !answered ? "" : " If set_summary is deferred, load it through tool search first. Then "
                    + "end the turn again without a word more to the owner: what you said before stands.")
        case .ru:
            (beside ? "Тем же вызовом передай и waiting: лимит" : "Saqlume: ход кончается, а лимит")
                + " исчерпан. Осталась ли работа, которой нужен только лимит? "
                + (beside ? "Поля waiting: " : "Вызови set_summary с waiting: ")
                + "for — limit, если осталась, даже если до сброса тебя разбудит что-то своё: saqlume сама велит "
                + "продолжать, когда лимит сбросится; owner, если всё сделано или без ответа владельца работа дальше "
                + "не пойдёт; what — какая работа осталась или что нужно от владельца."
                + (beside || !answered ? "" : " Если set_summary отложен, сперва загрузи его через поиск "
                    + "инструментов. Затем снова закончи ход, не добавляя владельцу ни слова: сказанное остаётся "
                    + "в силе.")
        }
    }

    /// A turn after a session that is ending said `ready_to_end`: the word was
    /// on the turn before, and a session that told the owner something since
    /// says whether it may still go (`SummaryStopGuard.readyTurnMark`, task
    /// 530).
    static func readyAgain(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: you said this session may be ended, and a turn went on after that, so the word no "
                + "longer stands. If nothing is left to do and you asked the owner nothing, call ready_to_end again. "
                + "Otherwise pass suggestions to set_summary: what the owner might send you next, or an empty list. "
                + "Then end the turn again without a word more to the owner: what you said before stands."
        case .ru:
            "Saqlume: ты сказал, что сессию можно завершить, а после этого прошёл ещё один ход, и те слова больше "
                + "не в силе. Если дел не осталось и ты ни о чём не спросил владельца, позови ready_to_end снова. "
                + "Иначе передай suggestions в set_summary: что владелец может прислать тебе дальше, или пустой "
                + "список. Затем снова закончи ход, не добавляя владельцу ни слова: сказанное остаётся в силе."
        }
    }

    /// The owner's message that came while the session's turn went on and
    /// that the session has written no text to since (task 131): the reason
    /// its turn is sent back (`MidTurnAnswerGuard`). [at] is the message's
    /// time as the owner reads it, [said] its first words.
    static func unansweredOwner(at: String?, said: String, in language: AppLanguage.Resolved) -> String {
        let quote = said.count > 60 ? String(said.prefix(60)) + "…" : said
        switch language {
        case .en:
            let when = at.map { " at \($0)" } ?? ""
            return "Saqlume: there is still no answer of yours in the chat to the owner's message\(when) "
                + "(\"\(quote)\"). If you did answer, it went into your thinking: the owner sees that "
                + "only retold. Answer with plain text now: the set_summary line and your thinking are "
                + "not an answer."
        case .ru:
            let when = at.map { " в \($0)" } ?? ""
            return "Saqlume: на сообщение владельца\(when) («\(quote)») в чате так и нет твоего ответа. "
                + "Если ты уже ответил, ответ ушёл в размышления: владелец видит их только пересказом. "
                + "Ответь ему обычным текстом сейчас: строка set_summary и размышления — не ответ."
        }
    }

    /// At the end of a turn that owes the tracker's feeds something
    /// (`FeedDue`, task 447). A turn that has not [answered] the owner has
    /// its answer to say yet, and is not told to end without a word.
    static func feedDue(_ owed: [FeedDue], answered: Bool, in language: AppLanguage.Resolved) -> String {
        var items: [String] = []
        for case let .answer(item) in owed where !items.contains(item) { items.append(item) }
        let named = items.joined(separator: ", ")
        let records = owed.compactMap { if case let .comments(record) = $0 { record } else { nil } }
        let changes = records.joined(separator: ", ")
        var said: [String] = []
        switch language {
        case .en:
            if !items.isEmpty {
                said.append("The owner wrote to you from the tracker's feed (\(named)) and has no answer there: "
                    + "answer with post_task in that feed, comments on the changes with answer_comments.")
            }
            if !records.isEmpty {
                said.append("The owner's comments on your changes (\(changes)) wait for answers: "
                    + "answer each with answer_comments, changes the name of the changes.")
            }
            if owed.contains(.words) {
                said.append("If the owner's words to you changed a decision, the requirements or the course of "
                    + "the work, write it with post_task into the item they were about: what is decided and "
                    + "what changed, with a short quote. If they changed nothing, write nothing.")
            }
            said.append("If the tool is deferred, load it through tool search first.")
            if answered {
                said.append("Then end the turn again without a word more to the owner: what you said before stands.")
            }
        case .ru:
            if !items.isEmpty {
                said.append("Владелец написал тебе из ленты трекера (\(named)), и ответа там нет: "
                    + "ответь записью post_task в этой ленте, на комментарии к изменениям — answer_comments.")
            }
            if !records.isEmpty {
                said.append("Комментарии владельца к твоим изменениям (\(changes)) ждут ответа: "
                    + "ответь на каждый через answer_comments, в changes — имя изменений.")
            }
            if owed.contains(.words) {
                said.append("Если слова владельца изменили решение, требования или ход работы, запиши это "
                    + "post_task в тот пункт, о котором они были: что решено и что изменилось, с короткой "
                    + "цитатой. Если не изменили ничего, не пиши.")
            }
            said.append("Если инструмент отложен, сперва загрузи его через поиск инструментов.")
            if answered {
                said.append("Затем снова закончи ход, не добавляя владельцу ни слова: сказанное остаётся в силе.")
            }
        }
        return "Saqlume: " + said.joined(separator: " ")
    }

    /// At the end of a turn whose last message is in another writing system
    /// than the owner's last message (`SummaryStopGuard`).
    static func languageDrift(in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: your last message to the owner is not in the language of the owner's own "
                + "last message. Unless the owner asked you for that language, write the message to "
                + "the owner again, whole, in the owner's language, and write your next lines in it "
                + "too; then end the turn. If the owner did ask for it, end the turn as it is."
        case .ru:
            "Saqlume: твоё последнее сообщение владельцу написано не на языке его последнего "
                + "сообщения. Если владелец сам не просил этот язык, напиши сообщение владельцу "
                + "заново, целиком, на языке владельца, и следующие строки пиши на нём же; затем "
                + "закончи ход. Если владелец просил этот язык, закончи ход как есть."
        }
    }

    /// A working session whose line «Сейчас» stands still
    /// (`SessionSummaryBook.staleStep`).
    static func staleStep(_ stale: StaleStep, at moment: Date, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            let why = switch stale {
            case .stepTaken:
                "you took up a step of your task list, and your set_summary line \"now\" "
                    + "still says what you did before. Call set_summary with what you are doing now"
            case let .unchanged(since):
                "your set_summary line \"now\" was last said "
                    + "\(minutes(moment, since)) minutes ago, and you have been "
                    + "working since. If your step has changed, call set_summary with what you are doing now; "
                    + "if not, go on"
            }
            return "Saqlume: \(why). Call it whenever your step changes, with the call that takes the step up. "
                + "If set_summary is deferred, load it through tool search first."
        case .ru:
            let why = switch stale {
            case .stepTaken:
                "ты взялся за шаг своего списка задач, а строка \"now\" в set_summary всё ещё "
                    + "говорит о прежнем. Вызови set_summary с тем, что делаешь сейчас"
            case let .unchanged(since):
                "строку \"now\" в set_summary ты говорил \(minutes(moment, since)) мин назад и с тех пор "
                    + "работаешь. Если шаг сменился, вызови set_summary с тем, что делаешь сейчас; "
                    + "если нет, продолжай"
            }
            return "Saqlume: \(why). Вызывай его при каждой смене шага, тем же вызовом, что берёт шаг. "
                + "Если set_summary отложен, сперва загрузи его через поиск инструментов."
        }
    }

    private static func minutes(_ moment: Date, _ since: Date) -> Int {
        max(1, Int(moment.timeIntervalSince(since) / 60))
    }

    /// The owner asks for a leased phone back (`LeaseHandover`).
    static func handover(
        device: String, toOwner: Bool, until: String, in language: AppLanguage.Resolved
    ) -> String {
        switch language {
        case .en:
            let (ask, after) = toOwner
                ? ("the owner needs the phone \(device) back", "it passes to the owner by itself")
                : (
                    "the owner asks you to let the phone \(device) go",
                    "it passes by itself to the next in line, or is free if nobody waits"
                )
            return "Saqlume: \(ask). Finish calmly: stop what you "
                + "started on it, start nothing new, then call drop_device for it. Your lease now ends at "
                + "\(until); then \(after)."
        case .ru:
            let (ask, after) = toOwner
                ? ("владельцу нужен телефон \(device)", "он сам перейдёт к владельцу")
                : (
                    "владелец просит отпустить телефон \(device)",
                    "он сам перейдёт следующему в очереди или освободится, если никто не ждёт"
                )
            return "Saqlume: \(ask). Заканчивай спокойно: останови начатое на нём, нового не начинай, "
                + "затем вызови для него drop_device. Твоя аренда теперь кончается в \(until); "
                + "потом \(after)."
        }
    }

    /// The owner took a leased phone.
    static func seize(device: String, at clock: String, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: the owner took the phone \(device) at \(clock). Your lease "
                + "on it has ended and commands to it will be refused; call take_device to queue for it again."
        case .ru:
            "Saqlume: владелец забрал телефон \(device) в \(clock). Твоя аренда на него кончилась, "
                + "команды к нему будут отклонены; чтобы снова встать в очередь, вызови take_device."
        }
    }

    /// The owner turned off the simulator or the emulator the session held.
    static func shutDown(device: String, at clock: String, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            "Saqlume: the owner is turning off \(device) (\(clock)). Your lease on it has ended. "
                + "Do not start it again without the owner's word."
        case .ru:
            "Saqlume: владелец выключает \(device) (\(clock)). Твоя аренда на него снята. "
                + "Не включай его снова без слова владельца."
        }
    }

    /// How a note that [device] is the session's begins: what the note is
    /// found by in its box, in whichever language it was left (task 468).
    static func grantOpening(device: String, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "Saqlume: the phone \(device) you waited for is yours until "
        case .ru: "Saqlume: телефон \(device), которого ты ждал, твой до "
        }
    }

    /// Whether [text] is a note that [device] is the session's (`grant`).
    static func isGrant(_ text: String, of device: String) -> Bool {
        AppLanguage.Resolved.allCases.contains { text.hasPrefix(grantOpening(device: device, in: $0)) }
    }

    /// A phone waited for is the session's. With [ofSeveral] it was one of
    /// the devices any one of which would do.
    static func grant(
        device: String, until: String, ofSeveral: Bool = false, in language: AppLanguage.Resolved
    ) -> String {
        let opening = grantOpening(device: device, in: language)
        return switch language {
        case .en:
            opening + "\(until). "
                + "Call take_device for it to keep it; otherwise it goes to the next in line. "
                + (ofSeveral ? "Of the devices you named you wait for the others no more. " : "")
                + "If you hold another device and run nothing on it now, call drop_device for that one."
        case .ru:
            opening + "\(until). "
                + "Чтобы оставить его за собой, вызови для него take_device; иначе он перейдёт "
                + "следующему в очереди. "
                + (ofSeveral ? "Остальных устройств, которые ты назвал вместе с ним, ты больше не ждёшь. " : "")
                + "Если держишь другое устройство и сейчас на нём ничего "
                + "не идёт, отпусти его: drop_device."
        }
    }

    // MARK: - A heavy run past the queue

    /// Why a heavy run was not started, and how to start it (task 463).
    /// The command is quoted as the session wrote it, for it is to be
    /// repeated: the words the bridge knows a run by are no command
    /// (`gradlew` for `./gradlew`). [measured], a run like it was noticed
    /// heavy before, or it is on the list alone.
    ///
    /// It says whose rule it is before anything else: a refusal that read as
    /// the owner's word would have the session stop and ask.
    static func heavyRun(_ run: HeavyRun, measured: Bool, in language: AppLanguage.Resolved) -> String {
        let whole = run.written.map { $0.lead + $0.command }
            ?? run.words.map(DeviceCommandParser.quotedWord).joined(separator: " ")
        let short = whole.count <= LoadRunNotices.commandLength
        let shown = short ? whole : whole.prefix(LoadRunNotices.commandLength) + "…"
        let ready = short ? run.written : nil
        let lead = ready?.lead ?? ""
        let host = HostWords.current
        switch language {
        case .en:
            let why = measured
                ? "a run like it was measured heavy before"
                : run.hidesFiles
                    ? "its files are substituted, and if none come of it, it is the whole test suite; files named in"
                        + " the command itself are seen"
                    : "a whole test suite or a full build, heavy until measured"
            return "Saqlume (the queue's rule, not the owner's word): the command was not started. `\(shown)` is a"
                + " heavy run (\(why)), and it would go past the queue of heavy runs of \(host.thisMachine). Run it"
                + " through the queue: \(lead)\"$SAQLUME_RUN_BIN\" --label <what> -- \(ready?.command ?? "<command>"); unset,"
                + " \(host.runPath). Leave cd and redirections outside, pass a compound line as -- sh -c '…'. Run it"
                + " as a long command: it may wait minutes. If you are sure the run is light, repeat the command with"
                + " a comment at its end: # \(HeavyRunParser.lightMark)"
        case .ru:
            let why = measured
                ? "такой прогон уже замечен тяжёлым"
                : run.hidesFiles
                    ? "список файлов подставлен, и если он пуст, пойдёт полный набор тестов; файлы, названные в самой"
                        + " команде, видны"
                    : "полный набор тестов или сборка, до замера считается тяжёлым"
            return "Saqlume (правило очереди, а не слово владельца): команда не запущена. `\(shown)` — тяжёлый"
                + " прогон (\(why)), а идёт мимо очереди тяжёлых прогонов \(host.thisMachineRu). Запусти его через"
                + " очередь: \(lead)\"$SAQLUME_RUN_BIN\" --label <что> -- \(ready?.command ?? "<команда>"); без переменной —"
                + " \(host.runPath). cd и перенаправления оставь снаружи, составную строку передай как"
                + " -- sh -c '…'. Запускай как долгую команду: она может ждать минуты. Если уверен, что прогон"
                + " лёгкий, повтори команду с комментарием в конце: # \(HeavyRunParser.lightMark)"
        }
    }

    // MARK: - The helper's own files

    /// Why a call that writes the helper's own file was not made, and the way
    /// to do what it was for (`SettingsFileGuard`). It says whose rule it is
    /// before anything else, as ``heavyRun(_:measured:in:)`` does.
    static func settingsFile(_ hit: SettingsFileGuard.Hit, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            let why = switch hit {
            case let .file(name) where name == SettingsFile.name: "Only Saqlume writes `\(name)`."
            case let .file(name): "`\(name)` is Saqlume's own record, and nobody keeps it by hand."
            case let .folder(path): "`\(path)` holds Saqlume's settings and records, and only Saqlume writes them."
            }
            return "Saqlume (the app's rule, not the owner's word): the change was not made. \(why) Change a setting"
                + " with the set_setting tool on the owner's words; describe_settings finds its key. That way the"
                + " value is checked and the journal knows who changed it. Show the owner a line with an error or an"
                + " unknown key. If you have no such tools or they do not answer, tell the owner what to change in"
                + " Settings. You may read the files and copy them elsewhere."
        case .ru:
            let why = switch hit {
            case let .file(name) where name == SettingsFile.name: "`\(name)` пишет только Saqlume."
            case let .file(name): "`\(name)` — запись самой Saqlume, руками её не ведут."
            case let .folder(path): "В `\(path)` лежат настройки и записи Saqlume, их пишет только она."
            }
            return "Saqlume (правило приложения, а не слово владельца): правка не сделана. \(why) Настройку меняй"
                + " инструментом set_setting по словам владельца, ключ найдёт describe_settings: так перемена"
                + " проверяется, а журнал знает, кто её сделал. Строку с ошибкой или незнакомым ключом покажи"
                + " владельцу. Нет этих инструментов или они не отвечают — скажи владельцу, что поменять"
                + " в «Настройках». Читать файлы и копировать их в другое место можно."
        }
    }

    // MARK: - The guard's refusals

    /// Who holds a phone, as a refusal names it to another agent.
    enum Holder: Equatable, Sendable {
        case owner
        /// A session by the name the window shows for it.
        case session(String)
        /// A session with no name to say, by its agent when known.
        case unnamed(vendor: String?)
    }

    /// Why the guard denies a command that touches a phone
    /// (`LiveHelperDaemon.checkDeviceCommand`). `tools` false: the session has
    /// no take_device to call, and is sent to the owner alone.
    enum Refusal: Equatable, Sendable {
        /// A phone someone else holds is closed to the caller.
        case held(device: String, holder: Holder, until: String, tools: Bool)
        /// An install or uninstall on a phone whose holder declared no apps.
        case heldWithNoApps(device: String, holder: Holder, until: String, tools: Bool)
        /// An install or uninstall whose app id the bridge could not read, on
        /// a phone whose holder declared `apps`.
        case heldWithAppUnread(device: String, holder: Holder, apps: [String], until: String)
        /// An install or uninstall of the app the holder works with.
        case heldWithSameApp(device: String, holder: Holder, until: String, app: String, tools: Bool)
        /// The bridge's placeholder phone: no phone is named in the command,
        /// so the advice is to name one, never to take the placeholder.
        case unreadablePhone(tools: Bool)
        /// An install or uninstall on a name the helper does not know: it may
        /// be a held phone in another spelling, so the advice is to name it
        /// as the helper lists it.
        case unknownPhone(name: String, tools: Bool)
        /// A name that fits several phones, `device` among them someone
        /// else's: which of them the tool goes to is the tool's choice.
        case severalPhones(name: String, fits: [String], device: String, holder: Holder, until: String)
        /// A name the guard cannot place while the helper, just started, has
        /// listed no phone: it may be a held one. `nil` for a command that
        /// names no phone, which may go to a held one.
        case unlistedPhones(name: String?)
        /// No phone named, several connected that the tool reaches, and
        /// `device` among them someone else's: which one the tool goes to is
        /// the tool's.
        case severalConnected(device: String, holder: Holder, until: String)
        /// A phone, `target` when known, that the session holds no lease on.
        case noLease(target: String?)
    }

    /// The reason the guard gives for `refusal` of a command that does
    /// `what`, quoted as it is.
    static func refusal(_ refusal: Refusal, of what: String, in language: AppLanguage.Resolved) -> String {
        let reason = switch language {
        case .en: english(refusal)
        case .ru: russian(refusal)
        }
        return "`\(what)`: \(reason)"
    }

    private static func english(_ refusal: Refusal) -> String {
        // The queue first, and the owner told as well: offered as one of two,
        // telling the owner read as enough, and a session that queued
        // nowhere waited for the owner to wake it (tracker task 46).
        func advice(_ tools: Bool) -> String {
            tools
                ? "queue for it with take_device and `wait` (your place outlasts their lease), "
                    + "and tell the owner."
                : "tell the owner."
        }
        switch refusal {
        case let .held(device, holder, until, tools):
            return "phone \(device) is held by \(english(holder)) until \(until). Do not touch it: "
                + advice(tools)
        case let .heldWithNoApps(device, holder, until, tools):
            guard tools else {
                return "phone \(device) is held by \(english(holder)) until \(until), "
                    + "who declared no apps, so installing or removing one needs the lease. "
                    + "Tell the owner."
            }
            return "phone \(device) is held by \(english(holder)) until \(until), who "
                + "declared no apps (take_device with `apps`), so installing or removing one "
                + "needs the lease: " + advice(tools)
        case let .heldWithAppUnread(device, holder, apps, until):
            return "phone \(device) is held by \(english(holder)) "
                + "(\(apps.joined(separator: ", "))) until \(until), and the app id of "
                + "this command cannot be read. Without the lease, install a built file "
                + "(adb install <path>.apk, devicectl device install app <path>.app) or "
                + "uninstall by id."
        case let .heldWithSameApp(device, holder, until, app, tools):
            return "phone \(device) is held by \(english(holder)) until \(until), "
                + "who works with \(app), the same app. Do not touch it: " + advice(tools)
        case let .unreadablePhone(tools):
            return "the command names its phone in a way Saqlume cannot read (a variable, a path, "
                + "adb's `-t`, `-d` or `-e`, or too many phone commands in one line); "
                + "name the phone by its serial or UDID, "
                + (tools ? "take it with take_device, and run the command again." : "and run the command again.")
        case let .unknownPhone(name, tools):
            guard tools else {
                return "Saqlume does not know phone \"\(name)\"; name it by its serial or "
                    + "UDID as `adb devices` or `xcrun devicectl list devices` lists it, and run the "
                    + "command again."
            }
            return "Saqlume does not know phone \"\(name)\"; name it by its serial or UDID as "
                + "describe_devices lists it, take it with take_device, and run the command again."
        case let .severalPhones(name, fits, device, holder, until):
            return "\"\(name)\" fits several phones (\(fits.sorted().joined(separator: ", "))), and "
                + "\(device) is held by \(english(holder)) until \(until). "
                + "Do not touch it: name the phone you mean by its serial or UDID and run the command again."
        case let .unlistedPhones(name?):
            return "Saqlume has not listed the phones since it started, and \"\(name)\" may be "
                + "one someone else holds; run the command again in a few seconds."
        case .unlistedPhones(nil):
            return "Saqlume has not listed the phones since it started, and a command naming no phone "
                + "may go to one someone else holds; run the command again in a few seconds."
        case let .severalConnected(device, holder, until):
            return "several phones are connected and \(device) is held by "
                + "\(english(holder)) until \(until); "
                + "name the phone by its serial or UDID and run the command again."
        case let .noLease(target):
            let named = target.map { " with device \"\($0)\"" } ?? ""
            return "this session holds no lease on \(target ?? "a phone"). "
                + "First call take_device\(named) on its own and read the answer; "
                + "\"held\" means someone else has the phone."
        }
    }

    private static func english(_ holder: Holder) -> String {
        switch holder {
        case .owner: "the owner"
        case let .session(name): "the session \"\(name)\""
        case let .unnamed(vendor): "another \(vendor ?? "agent") session"
        }
    }

    private static func russian(_ refusal: Refusal) -> String {
        // Очередь первой, и владельцу сказать тоже, как в английском.
        func advice(_ tools: Bool) -> String {
            tools
                ? "встань за ним в очередь через take_device с `wait` (место не кончится "
                    + "раньше его аренды) и скажи владельцу."
                : "скажи владельцу."
        }
        switch refusal {
        case let .held(device, holder, until, tools):
            return "телефон \(device) до \(until) держит \(russian(holder)). Не трогай его: "
                + advice(tools)
        case let .heldWithNoApps(device, holder, until, tools):
            return "телефон \(device) до \(until) держит \(russian(holder)), не назвав приложений"
                + (tools ? " (take_device с `apps`)" : "")
                + ", поэтому ставить или удалять приложение можно только с арендой: "
                + advice(tools)
        case let .heldWithAppUnread(device, holder, apps, until):
            return "телефон \(device) до \(until) держит \(russian(holder)) "
                + "(\(apps.joined(separator: ", "))), а id приложения этой команды не прочесть. "
                + "Без аренды ставь собранный файл (adb install <path>.apk, "
                + "devicectl device install app <path>.app) или удаляй по id."
        case let .heldWithSameApp(device, holder, until, app, tools):
            return "телефон \(device) до \(until) держит \(russian(holder)) и работает с тем же "
                + "приложением \(app). Не трогай его: " + advice(tools)
        case let .unreadablePhone(tools):
            return "Saqlume не может прочесть, какой телефон называет команда (он задан переменной, "
                + "путём, ключом `-t`, `-d` или `-e` у adb, или в строке слишком много команд "
                + "к телефонам); назови телефон серийным номером или UDID"
                + (tools ? ", возьми его через take_device и запусти команду снова." : " и запусти команду снова.")
        case let .unknownPhone(name, tools):
            guard tools else {
                return "Saqlume не знает телефона \"\(name)\"; назови его серийным номером или UDID, "
                    + "как его показывает `adb devices` или `xcrun devicectl list devices`, "
                    + "и запусти команду снова."
            }
            return "Saqlume не знает телефона \"\(name)\"; назови его серийным номером или UDID, "
                + "как его показывает describe_devices, возьми через take_device и запусти команду снова."
        case let .severalPhones(name, fits, device, holder, until):
            return "под \"\(name)\" подходит несколько телефонов (\(fits.sorted().joined(separator: ", "))), "
                + "а \(device) до \(until) держит \(russian(holder)). Не трогай его: назови нужный "
                + "телефон серийным номером или UDID и запусти команду снова."
        case let .unlistedPhones(name?):
            return "список телефонов после запуска Saqlume ещё не готов, а \"\(name)\" может "
                + "оказаться телефоном, который держит кто-то другой; запусти команду снова "
                + "через несколько секунд."
        case .unlistedPhones(nil):
            return "список телефонов после запуска Saqlume ещё не готов, а команда, которая "
                + "не называет телефон, может попасть на тот, который держит кто-то другой; "
                + "запусти команду снова через несколько секунд."
        case let .severalConnected(device, holder, until):
            return "подключено несколько телефонов, и \(device) до \(until) держит "
                + "\(russian(holder)); назови телефон серийным номером или UDID и запусти команду снова."
        case let .noLease(target):
            let named = target.map { " с device \"\($0)\"" } ?? ""
            return "у этой сессии нет аренды на \(target ?? "телефон"). "
                + "Сначала отдельно вызови take_device\(named) и прочитай ответ; "
                + "\"held\" значит, что телефон у кого-то другого."
        }
    }

    private static func russian(_ holder: Holder) -> String {
        switch holder {
        case .owner: "владелец"
        case let .session(name): "сессия \"\(name)\""
        case let .unnamed(vendor): vendor.map { "другая сессия \($0)" } ?? "другая сессия агента"
        }
    }
}
