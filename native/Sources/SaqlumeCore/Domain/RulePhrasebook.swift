import Foundation

/// One place where a reason becomes a sentence.
///
/// A `switch` in Swift rather than a `.strings` catalogue or the bundle's own
/// locale: the language is chosen by a setting, not by the language the process
/// happened to start in, and `launchd` starts the helper with whatever locale it
/// has. The `switch` also gives what a catalogue cannot — a phrase nobody wrote
/// does not compile.
enum RulePhrasebook {
    /// How the sentence is marked up.
    ///
    /// The record kept in the database is plain, and so is everything the panel
    /// renders; Telegram is the one reader that can show emphasis, and the program
    /// a sentence is about is the word worth emphasising — it is what the owner
    /// scans for on a phone.
    enum Style {
        case plain
        /// Telegram's HTML: the program name in bold, and anything that came off
        /// the machine escaped, because a program may be named `<b`.
        case telegramHTML
    }

    /// When and by whose calendar a sentence is read, for the ones that name
    /// a moment ahead. No [now] is the record's own sentence, which is read at
    /// any time.
    struct ReadingMoment {
        let now: Date?
        let calendar: Calendar
    }

    static func sentence(
        _ reason: RuleReason,
        measurements: [RuleMeasurement],
        language: AppLanguage.Resolved,
        style: Style = .plain,
        host: HostWords = .current,
        now: Date? = nil,
        calendar: Calendar = .current
    ) -> String {
        let reason = reason.styled(style)
        let read = ReadingMoment(now: now, calendar: calendar)
        switch language {
        case .en:
            return english(reason, measurements: measurements, style: style, host: host, read: read)
        case .ru:
            return russian(reason, measurements: measurements, style: style, host: host, read: read)
        }
    }

    /// [text] with its first letter a capital, for a machine's name that
    /// opens a sentence.
    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// How a release under the shut lid ends, said after the reason (task
    /// 113): the machine goes to sleep, or Plasma's power settings leave it
    /// up. [subject] opens the sentence.
    private static func englishRelease(_ reason: RuleReason, _ subject: String) -> String {
        reason.sleeps == false
            ? "\(subject) will not sleep by itself, as Plasma's power settings say"
            : "\(subject) will sleep"
    }

    private static func russianRelease(_ reason: RuleReason, _ subject: String) -> String {
        reason.sleeps == false
            ? "Сам \(subject) не уснёт, так велят настройки питания Plasma"
            : "\(capitalised(subject)) уснёт"
    }

    /// Not a translation but the record. `incident.message` is stored in English,
    /// the panel shows an incident by it, and the notification a rule sent
    /// yesterday has to read the same today. Every sentence here is the one its
    /// rule used to build for itself.
    /// The one value in a sentence worth finding without reading the sentence.
    ///
    /// Telegram is the only reader that can show emphasis, so on every other one
    /// this is the text itself. The program a sentence is about is emphasised
    /// already, by the reason it is built from; this is for a number that matters
    /// more than the numbers beside it.
    private static func emphasised(_ text: String, _ style: Style) -> String {
        switch style {
        case .plain: text
        case .telegramHTML: "<b>" + text + "</b>"
        }
    }

    private static func english(
        _ reason: RuleReason,
        measurements: [RuleMeasurement],
        style: Style = .plain,
        host: HostWords,
        read: ReadingMoment
    ) -> String {
        let laptop = host.theLaptop
        return switch reason.code {
        case .hostCPUBusy:
            "Host CPU is \(value(measurements, .machineCPU, .percentOfMachine)) of the machine"
        case .memoryPressure:
            "Memory pressure is \(value(measurements, .memoryPressure, .state)); "
                + "\(value(measurements, .memoryUsed, .bytes)) of "
                + "\(value(measurements, .memoryTotal, .bytes)) used, "
                + emphasised(value(measurements, .memoryCompressed, .bytes), style)
                + " compressed"
        case .swapGrowthUnavailable:
            "Swap growth is unavailable"
        case .swapGrew:
            "Swap grew by \(value(measurements, .swapGrowth, .bytes)) in five minutes"
        case .swapPressureEased:
            "Memory pressure is back to normal"
        case .swapGrowthSlowed:
            "Swap growth has slowed to "
                + "\(value(measurements, .swapGrowth, .bytes)) in five minutes"
        case .thermalState:
            "Thermal state is \(value(measurements, .thermalState, .state))"
        case .newProcessCountUnavailable:
            "New-process count is unavailable"
        case .processBurst:
            "Detected \(value(measurements, .newProcesses, .count)) new processes in two minutes"
        case .identicalDescendants:
            "Agent tree\(reason.session.map { " of «\($0)»" } ?? "") has "
                + "\(value(measurements, .identicalDescendants, .count)) identical descendants"
        case .agentTreeGone:
            "Agent tree is no longer present"
        case .hookEvidenceUnavailable:
            "Fresh hook progress evidence is unavailable"
        case .agentLoopSuspected:
            "Agent\(reason.session.map { " «\($0)»" } ?? "") is using "
                + "\(value(measurements, .agentCPU, .cores)) of a core; "
                + "last hook progress was \(value(measurements, .hookSilence, .seconds)) "
                + "seconds ago"
        case .agentSessionGone:
            "Agent session is no longer present"
        case .forgottenDescendant where copies(measurements) > 1:
            "\(reason.program ?? unknownProgram) ×\(copies(measurements))"
                + "\(reason.session.map { " from «\($0)»" } ?? "") in "
                + "\(reason.directory ?? "an unknown directory") have been holding "
                + "\(value(measurements, .forgottenProcessesCPU, .cores)) of a core "
                + "for \(englishDuration(reason.minutes ?? 0)); \(clause(reason.watch))"
        case .forgottenDescendant:
            "\(reason.program ?? unknownProgram)\(reason.session.map { " from «\($0)»" } ?? "") in "
                + "\(reason.directory ?? "an unknown directory") has been holding "
                + "\(value(measurements, .descendantCPU, .cores)) of a core "
                + "for \(englishDuration(reason.minutes ?? 0)); \(clause(reason.watch))"
        case .processGone:
            reason.program.map { "\($0) is no longer running" }
                ?? "The process is no longer running"
        case .stuckProcessHolding:
            "\(reason.program ?? unknownProgram) has held "
                + "\(value(measurements, .processCPU, .cores)) of a core "
                + "without a break for \(englishDuration(reason.minutes ?? 0))"
        case .stuckProcessReleased:
            "\(reason.program ?? unknownProgram) has dropped to "
                + "\(value(measurements, .processCPU, .cores)) of a core"
        case .diskFree:
            "Disk has \(value(measurements, .diskFree, .bytes)) "
                + "(\(value(measurements, .diskFree, .percentOfDisk))) free"
        case .ptysInUse:
            "\(value(measurements, .ptysInUse, .count)) of \(value(measurements, .ptyLimit, .count)) "
                + "pseudo-terminals in use (\(value(measurements, .ptysInUse, .percentOfPtyPool)))"
                + ptyHolderClause(reason, measurements)
        case .lidHoldBatteryLow:
            "Holding the lid shut with \(value(measurements, .batteryCharge, .percentOfCharge)) "
                + "of battery left"
        case .lidHoldTimeRunningOut:
            "Holding the lid shut, \(englishDuration(remainingMinutes(measurements))) of the "
                + "budget left"
        case .lidHoldReleasedOnBattery:
            "Let the lid go: battery down to "
                + "\(value(measurements, .batteryCharge, .percentOfCharge)). "
                + englishRelease(reason, capitalised(laptop))
        case .lidHoldReleasedOnHeat:
            "Let the lid go: \(laptop) got too hot. " + englishRelease(reason, "It")
        case .lidHoldReleasedOnTime:
            "Let the lid go: the shut-lid budget is spent. " + englishRelease(reason, capitalised(laptop))
        case .lidHoldSteady:
            "The lid hold is steady again"
        case .networkGone:
            "No name service: the agents cannot reach anything by name"
        case .networkGoneWithLidClosed:
            "No name service: the lid is shut, and the Wi-Fi aerials are in it"
        case .networkBack:
            "The network was gone for \(englishDuration(reason.minutes ?? 0))"
        case .networkBackAfterLidClosed:
            "The network was gone for \(englishDuration(reason.minutes ?? 0)) — "
                + "the lid was shut, and the Wi-Fi aerials are in it"
        case .lidHoldBrokenByClamshell:
            "\(capitalised(laptop)) slept for \(englishDuration(sleptMinutes(measurements))) with the lid "
                + "shut while the hold was standing — the kernel put it down as "
                + "clamshell sleep"
        case .lidHoldBroken:
            "\(capitalised(laptop)) slept for \(englishDuration(sleptMinutes(measurements))) while the lid "
                + "hold was standing"
        case .lidHoldAtRiskFromCharger:
            "The charger went in with the lid shut — about a minute from now macOS "
                + "may put the Mac to sleep. Open the lid to keep the agents running"
        case .helperStalled:
            "The helper did not answer for "
                + englishDuration(SpokenSpan.minutes(seconds: seconds(measurements, .helperStall)))
                + (has(measurements, .batteryCharge)
                    ? "; the battery was at \(value(measurements, .batteryCharge, .percentOfCharge))"
                    : "")
        case .helperAnswering:
            "The helper is answering again"
        case .batteryLow:
            "On battery with \(value(measurements, .batteryCharge, .percentOfCharge)) left"
        case .batteryOnCharger:
            "On the charger again at \(value(measurements, .batteryCharge, .percentOfCharge))"
        case .lowPowerModeOn:
            "Low Power Mode is on: the processor runs slower, and the agents with it"
        case .lowPowerModeOff:
            "Low Power Mode is off"
        case .limitLow, .limitReset, .limitEased:
            LimitPhrases.sentence(reason, measurements: measurements, language: .en, read: read)
        case .alertTurnedOff:
            "This alert was turned off"
        }
    }

    /// The numbers are declined rather than abbreviated, and the words the kernel
    /// names — a pressure level, a thermal state — are translated by their own
    /// small dictionaries: they reach here as the raw words the kernel uses, and
    /// leaving them through would give a Russian sentence an English noun in the
    /// middle of it.
    private static func russian(
        _ reason: RuleReason,
        measurements: [RuleMeasurement],
        style: Style = .plain,
        host: HostWords,
        read: ReadingMoment
    ) -> String {
        let laptop = host.theLaptopRu
        return switch reason.code {
        case .hostCPUBusy:
            "Процессор машины загружен на "
                + "\(ru(measurements, .machineCPU, .percentOfMachine))"
        case .memoryPressure:
            "Давление на память — \(pressure(state(measurements, .memoryPressure))); "
                + "занято \(ru(measurements, .memoryUsed, .bytes)) из "
                + "\(ru(measurements, .memoryTotal, .bytes)), "
                + "сжато "
                + emphasised(ru(measurements, .memoryCompressed, .bytes), style)
        case .swapGrowthUnavailable:
            "Рост swap недоступен"
        case .swapGrew:
            "Swap вырос на \(ru(measurements, .swapGrowth, .bytes)) за пять минут"
        case .swapPressureEased:
            "Давление на память вернулось к норме"
        case .swapGrowthSlowed:
            "Рост swap замедлился до "
                + "\(ru(measurements, .swapGrowth, .bytes)) за пять минут"
        case .thermalState:
            "Тепловое состояние — \(thermal(state(measurements, .thermalState)))"
        case .newProcessCountUnavailable:
            "Число новых процессов недоступно"
        case .processBurst:
            "За две минуты появилось "
                + "\(RussianGrammar.processes(count(measurements, .newProcesses)))"
        case .identicalDescendants:
            "В дереве агента\(reason.session.map { " «\($0)»" } ?? "") "
                + "\(RussianGrammar.identicalDescendants(count(measurements, .identicalDescendants)))"
        case .agentTreeGone:
            "Дерево агента больше не существует"
        case .hookEvidenceUnavailable:
            "Свежих свидетельств хука нет"
        case .agentLoopSuspected:
            "Агент\(reason.session.map { " «\($0)»" } ?? "") занимает "
                + "\(ru(measurements, .agentCPU, .cores)) ядра; "
                + "последний признак работы хука — "
                + "\(RussianGrammar.seconds(count(measurements, .hookSilence))) назад"
        case .agentSessionGone:
            "Сессия агента больше не существует"
        case .forgottenDescendant where copies(measurements) > 1:
            "\(reason.program ?? unknownProgramRU) ×\(copies(measurements))"
                + "\(reason.session.map { " у «\($0)»" } ?? "") в "
                + "\(reason.directory.map { "\($0)" } ?? "неизвестном каталоге") держат "
                + "\(ru(measurements, .forgottenProcessesCPU, .cores)) ядра "
                + "уже \(russianDuration(reason.minutes ?? 0)); \(clauseRU(reason.watch))"
        case .forgottenDescendant:
            "\(reason.program ?? unknownProgramRU)\(reason.session.map { " у «\($0)»" } ?? "") в "
                + "\(reason.directory.map { "\($0)" } ?? "неизвестном каталоге") держит "
                + "\(ru(measurements, .descendantCPU, .cores)) ядра "
                + "уже \(russianDuration(reason.minutes ?? 0)); \(clauseRU(reason.watch))"
        case .processGone:
            reason.program.map { "\($0) больше не работает" }
                ?? "Процесс больше не работает"
        case .stuckProcessHolding:
            "\(reason.program ?? unknownProgramRU) держит "
                + "\(ru(measurements, .processCPU, .cores)) ядра "
                + "без перерыва уже \(russianDuration(reason.minutes ?? 0))"
        case .stuckProcessReleased:
            "\(reason.program ?? unknownProgramRU) сбросил нагрузку до "
                + "\(ru(measurements, .processCPU, .cores)) ядра"
        case .diskFree:
            "На диске свободно \(ru(measurements, .diskFree, .bytes)) "
                + "(\(ru(measurements, .diskFree, .percentOfDisk)))"
        case .ptysInUse:
            "Псевдотерминалов занято \(ru(measurements, .ptysInUse, .count)) из "
                + "\(ru(measurements, .ptyLimit, .count)) "
                + "(\(ru(measurements, .ptysInUse, .percentOfPtyPool)))"
                + ptyHolderClauseRU(reason, measurements)
        case .lidHoldBatteryLow:
            "Держу крышку закрытой, заряд \(ru(measurements, .batteryCharge, .percentOfCharge))"
        case .lidHoldTimeRunningOut:
            "Держу крышку закрытой, от бюджета осталось "
                + "\(russianDuration(remainingMinutes(measurements)))"
        case .lidHoldReleasedOnBattery:
            "Отпустил крышку: заряд \(ru(measurements, .batteryCharge, .percentOfCharge)). "
                + russianRelease(reason, laptop)
        case .lidHoldReleasedOnHeat:
            "Отпустил крышку: \(laptop) перегрелся. " + russianRelease(reason, "он")
        case .lidHoldReleasedOnTime:
            "Отпустил крышку: время под закрытой крышкой вышло. " + russianRelease(reason, laptop)
        case .lidHoldSteady:
            "Крышка снова держится"
        case .networkGone:
            "Нет службы имён: агентам некуда достучаться по имени"
        case .networkGoneWithLidClosed:
            "Нет службы имён: крышка закрыта, а антенны Wi-Fi в ней"
        case .networkBack:
            "Сети не было \(russianDuration(reason.minutes ?? 0))"
        case .networkBackAfterLidClosed:
            "Сети не было \(russianDuration(reason.minutes ?? 0)) — крышка была "
                + "закрыта, а антенны Wi-Fi в ней"
        case .lidHoldBrokenByClamshell:
            "\(capitalised(laptop)) проспал \(russianDuration(sleptMinutes(measurements))) с закрытой крышкой, "
                + "хотя удержание стояло, — ядро усыпило его по крышке"
        case .lidHoldBroken:
            "\(capitalised(laptop)) проспал \(russianDuration(sleptMinutes(measurements))), хотя удержание "
                + "крышки стояло"
        case .lidHoldAtRiskFromCharger:
            "Адаптер воткнут при закрытой крышке — примерно через минуту macOS может "
                + "усыпить Mac. Открой крышку, чтобы агенты не встали"
        case .helperStalled:
            "Helper не отвечал "
                + russianDuration(SpokenSpan.minutes(seconds: seconds(measurements, .helperStall)))
                + (has(measurements, .batteryCharge)
                    ? "; заряд был \(ru(measurements, .batteryCharge, .percentOfCharge))"
                    : "")
        case .helperAnswering:
            "Helper снова отвечает"
        case .batteryLow:
            "\(capitalised(host.theMachineRu)) на батарее, заряд \(ru(measurements, .batteryCharge, .percentOfCharge))"
        case .batteryOnCharger:
            "\(capitalised(host.theMachineRu)) снова на зарядке, заряд \(ru(measurements, .batteryCharge, .percentOfCharge))"
        case .lowPowerModeOn:
            "Включён режим энергосбережения: процессор работает медленнее, а с ним и агенты"
        case .lowPowerModeOff:
            "Режим энергосбережения выключен"
        case .limitLow, .limitReset, .limitEased:
            LimitPhrases.sentence(reason, measurements: measurements, language: .ru, read: read)
        case .alertTurnedOff:
            "Это правило выключено"
        }
    }

    /// How long, in words a phone can be read at a glance.
    ///
    /// Minutes up to an hour and hours past it: a daemon that has not let go since
    /// breakfast would otherwise be reported as holding for «312 min», which is a
    /// number the reader has to divide before it means anything.
    // The two below are the one renderer under the two names the sentences
    // above already call it by. `SpokenSpan` holds what they used to hold a copy
    // of each — including the reading shorter than a minute, which both copies
    // used to round away to «0 минут».

    private static func englishDuration(_ minutes: Int) -> String {
        SpokenSpan.said(minutes: minutes, language: .en)
    }

    private static func russianDuration(_ minutes: Int) -> String {
        SpokenSpan.said(minutes: minutes, language: .ru)
    }

    /// Who holds the most, when this reading asked. By the measurement rather
    /// than by the name: an all-clear is handed the name its incident opened
    /// with (`RuleReason.naming`), and a count from then said beside a reading
    /// from now would be two moments in one sentence.
    private static func ptyHolderClause(
        _ reason: RuleReason,
        _ measurements: [RuleMeasurement]
    ) -> String {
        guard has(measurements, .ptysHeld) else { return "" }
        let processes = count(measurements, .ptyHolderProcesses)
        return "; \(reason.program ?? unknownProgram) holds the most: "
            + "\(value(measurements, .ptysHeld, .count)) in "
            + "\(value(measurements, .ptyHolderProcesses, .count)) "
            + (processes == 1 ? "process" : "processes")
    }

    private static func ptyHolderClauseRU(
        _ reason: RuleReason,
        _ measurements: [RuleMeasurement]
    ) -> String {
        guard has(measurements, .ptysHeld) else { return "" }
        return "; больше всех держит \(reason.program ?? unknownProgramRU): "
            + "\(ru(measurements, .ptysHeld, .count)) "
            + RussianGrammar.inProcesses(count(measurements, .ptyHolderProcesses))
    }

    private static func has(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject
    ) -> Bool {
        measurements.contains { $0.subject == subject }
    }

    /// Said in the sentence, because the reason for the wait is the only thing
    /// that makes the wait make sense.
    private static func clause(_ watch: DescendantWatch?) -> String {
        switch watch {
        case .working: "the session is working"
        case .quiet: "the session has been quiet for five minutes"
        case .ended, nil: "the session has ended"
        }
    }

    private static func clauseRU(_ watch: DescendantWatch?) -> String {
        switch watch {
        case .working: "сессия работает"
        case .quiet: "сессия молчит уже пять минут"
        case .ended, nil: "сессия закончилась"
        }
    }

    /// The kernel's own word for how hard memory is being pressed. An unknown one
    /// is said as unknown rather than passed through: the whole point of naming
    /// these is that a Russian sentence should not have an English noun in it.
    private static func pressure(_ state: String) -> String {
        switch state {
        case "normal": "нормальное"
        case "warning": "повышенное"
        case "critical": "критическое"
        default: "неизвестно"
        }
    }

    private static func thermal(_ state: String) -> String {
        switch state {
        case "nominal": "номинальное"
        case "fair": "умеренное"
        case "serious": "серьёзное"
        case "critical": "критическое"
        default: "неизвестно"
        }
    }

    /// Looked up by subject **and** unit: free disk space is one subject measured
    /// twice, in bytes and in percent, and the sentence names both. Matching on
    /// the subject alone would print the first of them twice.
    private static func value(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject,
        _ unit: RuleThresholdUnit
    ) -> String {
        measurements.first { $0.subject == subject && $0.unit == unit }?.text(in: .en) ?? "unknown"
    }

    private static func ru(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject,
        _ unit: RuleThresholdUnit
    ) -> String {
        measurements.first { $0.subject == subject && $0.unit == unit }?
            .text(in: .ru) ?? "неизвестно"
    }

    /// How many copies of one program an incident about forgotten processes is
    /// about. One when it does not say: an incident about a single process
    /// carries no count, and reads exactly as it did before there were groups.
    private static func copies(_ measurements: [RuleMeasurement]) -> Int {
        max(Int(count(measurements, .forgottenProcesses)), 1)
    }

    /// The number itself, for a sentence that declines a word after it rather than
    /// printing the reading as it stands.
    private static func count(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject
    ) -> Double {
        measurements.first { $0.subject == subject }?.number ?? 0
    }

    /// What is left of the shut-lid budget, in whole minutes.
    ///
    /// Read from the measurement rather than from `reason.minutes`: that field is
    /// rewritten by the engine to say how long the condition has held, and how long
    /// a warning has stood is not how long is left.
    /// How long the machine slept, in whole minutes. From the measurements rather
    /// than from the reason: the engine owns the reason's `minutes` and rewrites
    /// it with how long the condition held, which here is nothing at all.
    private static func seconds(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject
    ) -> TimeInterval {
        measurements.first { $0.subject == subject && $0.unit == .seconds }?.number ?? 0
    }

    private static func sleptMinutes(_ measurements: [RuleMeasurement]) -> Int {
        let seconds = measurements.first {
            $0.subject == .sleepLength && $0.unit == .seconds
        }?.number ?? 0
        return SpokenSpan.minutes(seconds: seconds)
    }

    private static func remainingMinutes(_ measurements: [RuleMeasurement]) -> Int {
        let seconds = measurements.first {
            $0.subject == .lidHoldRemaining && $0.unit == .seconds
        }?.number ?? 0
        return SpokenSpan.minutes(seconds: seconds)
    }

    private static func state(
        _ measurements: [RuleMeasurement],
        _ subject: RuleMeasurementSubject
    ) -> String {
        measurements.first { $0.subject == subject }?.state ?? "unknown"
    }

    /// A reason that names no program is a reason built wrong, and the factories
    /// do not allow it. The word exists so a sentence stays a sentence rather
    /// than becoming a crash.
    private static let unknownProgram = "An unknown process"
    private static let unknownProgramRU = "Неизвестный процесс"
}
