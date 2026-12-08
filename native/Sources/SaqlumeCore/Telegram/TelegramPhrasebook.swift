import Foundation

/// What Telegram says around a rule's sentence, in the language the owner chose.
///
/// Kept apart from `RulePhrasebook` because it answers a different question: that
/// one says what happened, this one says what kind of news it is and what the bot
/// replies when asked.
enum TelegramPhrasebook {
    /// The bracket a notification opens with.
    ///
    /// The kind is always said, and the severity only when it is the bad one.
    /// Every transition used to print `[severity] message` alike, so an all-clear
    /// was typographically a warning — the owner read
    /// «[warning] WindowServer has held 0.24 cores…» as a new alert when it was
    /// the message telling him it was over. A warning that is merely opening is
    /// the ordinary case and the kind already says it; `critical` is the word
    /// worth adding.
    static func header(
        kind: RuleTransitionKind,
        severity: RuleSeverity,
        language: AppLanguage.Resolved
    ) -> String {
        let words = kindWord(kind, language: language)
        // Every kind but the all-clear. The word says how bad the machine is,
        // and an all-clear says it is not bad any more: «[отбой · критично]» is
        // a contradiction in its own two words, and the owner read one on
        // 2026-09-08. Which incident it closes is already said by the green
        // circle and by the sentence after it.
        let named = severity == .critical && kind != .recovered
            ? "[\(words) · \(criticalWord(language))]"
            : "[\(words)]"
        return "\(mark(kind: kind, severity: severity)) \(named)"
    }

    /// The glance before the reading.
    ///
    /// A traffic light: the mark says what level the machine is at, and the word
    /// beside it says what just happened. An update therefore repeats the mark of
    /// the level it is reporting rather than having one of its own — the news of
    /// an update is that nothing has changed, and a mark of its own would suggest
    /// something had.
    ///
    /// Escalation is the exception, because there the level is what changed.
    ///
    /// Four coloured circles and nothing else: a set that mixes a sign in among
    /// colours reads as one thing shouting and three reporting, and escalation is
    /// not louder than critical — it is critical arriving.
    private static func mark(kind: RuleTransitionKind, severity: RuleSeverity) -> String {
        switch kind {
        case .opened, .updated: severity == .critical ? "🔴" : "🟠"
        case .escalated: "🟣"
        case .recovered: "🟢"
        }
    }

    private static func kindWord(
        _ kind: RuleTransitionKind,
        language: AppLanguage.Resolved
    ) -> String {
        switch language {
        case .en:
            switch kind {
            case .opened: "opened"
            case .updated: "update"
            case .escalated: "escalated"
            case .recovered: "recovered"
            }
        case .ru:
            switch kind {
            case .opened: "открыто"
            case .updated: "обновление"
            case .escalated: "эскалация"
            case .recovered: "отбой"
            }
        }
    }

    /// How long the incident that just ended was open.
    ///
    /// Said on the all-clear and nowhere else: an opening has lasted nothing yet,
    /// and an update quotes how long the condition has held, which is a different
    /// quantity measured from a different moment.
    static func lasted(_ seconds: TimeInterval, language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            return "lasted " + span(seconds, .en)
        case .ru:
            // Neuter: what lasted is «это», the incident as a thing that
            // happened, not the rule or the process.
            return "длилось " + span(seconds, .ru)
        }
    }

    // The same renderer the rule phrasebook speaks through, and it is handed the
    // seconds rather than a count of minutes: whoever divides by sixty decides
    // whether an incident of two minutes fifty-eight is three minutes or two, and
    // that decision belongs in one place.

    private static func span(
        _ seconds: TimeInterval,
        _ language: AppLanguage.Resolved
    ) -> String {
        SpokenSpan.said(seconds: seconds, language: language)
    }

    private static func criticalWord(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "critical"
        case .ru: "критично"
        }
    }
}

/// Everything the bot says that is not a rule's sentence.
///
/// A closed vocabulary rather than strings at their call sites, for the reason
/// `RuleReasonCode` is closed: a phrase nobody has translated has to be a compile
/// error. The stop flow is in here beside `/status`, because it is the part of the
/// channel the owner touches most, and a bot that asks in English and reports in
/// Russian is the half-finished thing this wave exists to avoid.
enum BotPhrase: Equatable, Sendable {
    case starting
    case summary(agents: Int, incidents: Int)
    case noAgents
    case historyUnavailable
    case latestAggregate(timestamp: String, incidents: Int)
    case sessionNotFound
    case bindingCompleted
    case dataUnavailable

    case stopUnpreparable
    case stopRejected
    case stopQuestion(processes: Int, memory: String)
    case stopUnconfirmable
    case stopCancelled
    case stopCompleted(exited: Int)
    case stopPartial(exited: Int, remaining: Int)
    case stopRefused

    case confirmButton
    case cancelButton
}

extension TelegramPhrasebook {
    static func say(_ phrase: BotPhrase, in language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: english(phrase)
        case .ru: russian(phrase)
        }
    }

    private static func english(_ phrase: BotPhrase) -> String {
        switch phrase {
        case .starting:
            "saqlume is starting."
        case let .summary(agents, incidents):
            "saqlume: \(agents) active agents, \(incidents) incidents."
        case .noAgents:
            "No active coding agents."
        case .historyUnavailable:
            "History is not available yet."
        case let .latestAggregate(timestamp, incidents):
            "Latest aggregate at \(timestamp); \(incidents) incidents."
        case .sessionNotFound:
            "Agent session not found."
        case .bindingCompleted:
            "saqlume Telegram binding completed."
        case .dataUnavailable:
            "Unable to retrieve data right now."
        case .stopUnpreparable:
            "Unable to prepare a stop request."
        case .stopRejected:
            "Stop request rejected."
        case let .stopQuestion(processes, memory):
            "Stop \(processes) processes using \(memory)?"
        case .stopUnconfirmable:
            "Unable to prepare a stop confirmation."
        case .stopCancelled:
            "Stop cancelled."
        case let .stopCompleted(exited):
            "Stop completed: \(exited) processes exited."
        case let .stopPartial(exited, remaining):
            "Stop partial: \(exited) exited, \(remaining) remain."
        case .stopRefused:
            "Stop rejected."
        case .confirmButton:
            "Confirm"
        case .cancelButton:
            "Cancel"
        }
    }

    private static func russian(_ phrase: BotPhrase) -> String {
        switch phrase {
        case .starting:
            "saqlume запускается."
        case let .summary(agents, incidents):
            "saqlume: \(RussianGrammar.activeAgents(Double(agents))), "
                + "\(RussianGrammar.incidents(Double(incidents)))."
        case .noAgents:
            "Активных агентов нет."
        case .historyUnavailable:
            "История пока недоступна."
        case let .latestAggregate(timestamp, incidents):
            "Последняя сводка в \(timestamp); "
                + "\(RussianGrammar.incidents(Double(incidents)))."
        case .sessionNotFound:
            "Сессия агента не найдена."
        case .bindingCompleted:
            "saqlume привязан к этому чату."
        case .dataUnavailable:
            "Сейчас данные недоступны."
        case .stopUnpreparable:
            "Не удалось подготовить остановку."
        case .stopRejected:
            "Запрос на остановку отклонён."
        case let .stopQuestion(processes, memory):
            "Остановить \(RussianGrammar.processes(Double(processes))), "
                + "занимающих \(memory)?"
        case .stopUnconfirmable:
            "Не удалось подготовить подтверждение остановки."
        case .stopCancelled:
            "Остановка отменена."
        case let .stopCompleted(exited):
            "Остановка выполнена: завершено "
                + "\(RussianGrammar.processes(Double(exited)))."
        case let .stopPartial(exited, remaining):
            "Остановка частичная: завершено \(exited), осталось "
                + "\(RussianGrammar.processes(Double(remaining)))."
        case .stopRefused:
            "Остановка отклонена."
        case .confirmButton:
            "Подтвердить"
        case .cancelButton:
            "Отмена"
        }
    }
}
