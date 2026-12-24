import Foundation
import XCTest
@testable import SaqlumeCore

/// A rule used to build its own English sentence, which made translating one an
/// exercise in finding every place a sentence was spelled. The rule now reports
/// why it spoke; the sentence is built here, once per language.
///
/// The compiler guarantees the catalogue is complete — a reason nobody taught the
/// phrasebook to say does not build. These cases guarantee the rest: that no two
/// reasons were left saying the same thing, and that the English a rule said
/// yesterday is the English it says today.
final class RulePhrasebookTests: XCTestCase {
    private struct Sample {
        let reason: RuleReason
        let measurements: [RuleMeasurement]
        let english: String
        let russian: String
    }

    /// A `switch` rather than a dictionary, and deliberately: a reason added
    /// without a sample here has to be a compile error, not a case that quietly
    /// goes unchecked.
    /// A hold shorter than a minute is a real reading, and «0 минут» said the
    /// opposite of what had just happened. The engine measures the hold back
    /// from where the window began, so an outage barely longer than its own
    /// window clears with less than a minute on the clock — which is exactly
    /// what reached the owner's phone on 2026-09-09.
    func testAHoldShorterThanAMinuteIsSaidRatherThanRoundedAway() {
        let reason = RuleReason.networkBack(minutes: 0)

        XCTAssertEqual(
            RulePhrasebook.sentence(reason, measurements: [], language: .en),
            "The network was gone for less than a minute"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(reason, measurements: [], language: .ru),
            "Сети не было меньше минуты"
        )
    }

    /// The clause the bot puts after an all-clear, from the other phrasebook and
    /// on the same clock: «длилось 0 минут» under an incident that had just
    /// happened.
    func testAnIncidentShorterThanAMinuteSaysSoRatherThanNought() {
        XCTAssertEqual(
            TelegramPhrasebook.lasted(35, language: .en),
            "lasted less than a minute"
        )
        XCTAssertEqual(
            TelegramPhrasebook.lasted(35, language: .ru),
            "длилось меньше минуты"
        )
    }

    /// Two minutes fifty-eight seconds, said as «длилось 2 минуты»: the owner read
    /// it under the swap pair of 2026-09-11 and asked what was wrong with the time
    /// again. A minute nearly finished is nearer the next one than the last, and
    /// throwing its seconds away lost almost a whole minute of a three-minute
    /// incident.
    func testAlmostAWholeMinuteIsSaidAsTheNearestMinute() {
        XCTAssertEqual(
            TelegramPhrasebook.lasted(178.25, language: .ru),
            "длилось 3 минуты"
        )
        XCTAssertEqual(
            TelegramPhrasebook.lasted(178.25, language: .en),
            "lasted 3 min"
        )
        XCTAssertEqual(
            TelegramPhrasebook.lasted(89, language: .ru),
            "длилось 1 минуту"
        )
        XCTAssertEqual(
            TelegramPhrasebook.lasted(91, language: .ru),
            "длилось 2 минуты"
        )
    }

    /// Rounding must not swallow the clause that exists because rounding once did:
    /// anything under a minute is still said in words, however close to sixty it
    /// comes.
    func testASpanUnderAMinuteIsStillSaidInWordsAfterRounding() {
        XCTAssertEqual(
            TelegramPhrasebook.lasted(59.9, language: .ru),
            "длилось меньше минуты"
        )
        XCTAssertEqual(
            TelegramPhrasebook.lasted(59.9, language: .en),
            "lasted less than a minute"
        )
    }

    private static func sample(for code: RuleReasonCode) -> Sample {
        switch code {
        case .hostCPUBusy:
            Sample(
                reason: .hostCPUBusy,
                measurements: [
                    RuleMeasurement(subject: .machineCPU, unit: .percentOfMachine, number: 91.2),
                ],
                english: "Host CPU is 91% of the machine",
                russian: "Процессор машины загружен на 91%"
            )
        case .memoryPressure:
            Sample(
                reason: .memoryPressure,
                measurements: [
                    RuleMeasurement(subject: .memoryPressure, state: "warning"),
                    RuleMeasurement(
                        subject: .memoryUsed,
                        unit: .bytes,
                        number: 15_461_882_265
                    ),
                    RuleMeasurement(
                        subject: .memoryTotal,
                        unit: .bytes,
                        number: 17_179_869_184
                    ),
                    RuleMeasurement(
                        subject: .memoryCompressed,
                        unit: .bytes,
                        number: 3_328_599_654
                    ),
                ],
                english: "Memory pressure is warning; 14.4 GB of 16.0 GB used, 3.1 GB compressed",
                russian: "Давление на память — повышенное; занято 14,4 ГБ из 16,0 ГБ, "
                    + "сжато 3,1 ГБ"
            )
        case .swapGrowthUnavailable:
            Sample(
                reason: .swapGrowthUnavailable,
                measurements: [],
                english: "Swap growth is unavailable",
                russian: "Рост swap недоступен"
            )
        case .swapGrew:
            Sample(
                reason: .swapGrew,
                measurements: [
                    RuleMeasurement(subject: .swapGrowth, unit: .bytes, number: 313_851_904),
                ],
                english: "Swap grew by 299 MB in five minutes",
                russian: "Swap вырос на 299 МБ за пять минут"
            )
        case .swapPressureEased:
            Sample(
                reason: .swapPressureEased,
                measurements: [
                    RuleMeasurement(subject: .swapGrowth, unit: .bytes, number: 313_851_904),
                ],
                english: "Memory pressure is back to normal",
                russian: "Давление на память вернулось к норме"
            )
        case .swapGrowthSlowed:
            Sample(
                reason: .swapGrowthSlowed,
                measurements: [
                    RuleMeasurement(subject: .swapGrowth, unit: .bytes, number: 1_048_576),
                ],
                english: "Swap growth has slowed to 1.0 MB in five minutes",
                russian: "Рост swap замедлился до 1,0 МБ за пять минут"
            )
        case .thermalState:
            Sample(
                reason: .thermalState,
                measurements: [RuleMeasurement(subject: .thermalState, state: "serious")],
                english: "Thermal state is serious",
                russian: "Тепловое состояние — серьёзное"
            )
        case .newProcessCountUnavailable:
            Sample(
                reason: .newProcessCountUnavailable,
                measurements: [],
                english: "New-process count is unavailable",
                russian: "Число новых процессов недоступно"
            )
        case .processBurst:
            Sample(
                reason: .processBurst,
                measurements: [RuleMeasurement(subject: .newProcesses, unit: .count, number: 25)],
                english: "Detected 25 new processes in two minutes",
                russian: "За две минуты появилось 25 процессов"
            )
        case .identicalDescendants:
            Sample(
                reason: .identicalDescendants,
                measurements: [
                    RuleMeasurement(subject: .identicalDescendants, unit: .count, number: 21),
                ],
                english: "Agent tree has 21 identical descendants",
                russian: "В дереве агента 21 одинаковый потомок"
            )
        case .agentTreeGone:
            Sample(
                reason: .agentTreeGone,
                measurements: [],
                english: "Agent tree is no longer present",
                russian: "Дерево агента больше не существует"
            )
        case .hookEvidenceUnavailable:
            Sample(
                reason: .hookEvidenceUnavailable,
                measurements: [],
                english: "Fresh hook progress evidence is unavailable",
                russian: "Свежих свидетельств хука нет"
            )
        case .agentLoopSuspected:
            Sample(
                reason: .agentLoopSuspected,
                measurements: [
                    RuleMeasurement(subject: .agentCPU, unit: .cores, number: 1.03),
                    RuleMeasurement(subject: .hookSilence, unit: .seconds, number: 612),
                ],
                english: "Agent is using 103% of a core; last hook progress was 612 seconds ago",
                russian: "Агент занимает 103% ядра; последний признак работы хука — 612 секунд назад"
            )
        case .agentSessionGone:
            Sample(
                reason: .agentSessionGone,
                measurements: [],
                english: "Agent session is no longer present",
                russian: "Сессия агента больше не существует"
            )
        case .forgottenDescendant:
            Sample(
                reason: .forgottenDescendant(
                    program: "node",
                    directory: "saqlume",
                    watch: .working,
                    minutes: 60
                ),
                measurements: [
                    RuleMeasurement(subject: .descendantCPU, unit: .cores, number: 1.5),
                ],
                english: "node in saqlume has been holding 150% of a core for 1 h; the session is working",
                russian: "node в saqlume держит 150% ядра уже 1 час; сессия работает"
            )
        case .processGone:
            Sample(
                reason: .processGone,
                measurements: [],
                english: "The process is no longer running",
                russian: "Процесс больше не работает"
            )
        case .stuckProcessHolding:
            Sample(
                reason: .stuckProcessHolding(program: "WindowServer", minutes: 30),
                measurements: [
                    RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.47),
                ],
                english: "WindowServer has held 47% of a core without a break for 30 min",
                russian: "WindowServer держит 47% ядра без перерыва уже 30 минут"
            )
        case .stuckProcessReleased:
            Sample(
                reason: .stuckProcessReleased(program: "WindowServer"),
                measurements: [
                    RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.24),
                ],
                english: "WindowServer has dropped to 24% of a core",
                russian: "WindowServer сбросил нагрузку до 24% ядра"
            )
        case .diskFree:
            Sample(
                reason: .diskFree,
                measurements: [
                    RuleMeasurement(subject: .diskFree, unit: .bytes, number: 628_318_530_048),
                    RuleMeasurement(subject: .diskFree, unit: .percentOfDisk, number: 62.4),
                ],
                english: "Disk has 585 GB (62%) free",
                russian: "На диске свободно 585 ГБ (62%)"
            )
        case .ptysInUse:
            Sample(
                reason: .ptysInUse(program: "cmux"),
                measurements: Self.pool(used: 480, holders: (450, 450)),
                english: "480 of 511 pseudo-terminals in use (94%); "
                    + "cmux holds the most: 450 in 450 processes",
                russian: "Псевдотерминалов занято 480 из 511 (94%); "
                    + "больше всех держит cmux: 450 в 450 процессах"
            )
        case .lidHoldBatteryLow:
            Sample(
                reason: .lidHoldBatteryLow,
                measurements: [
                    RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 24),
                ],
                english: "Holding the lid shut with 24% of battery left",
                russian: "Держу крышку закрытой, заряд 24%"
            )
        case .lidHoldTimeRunningOut:
            Sample(
                reason: .lidHoldTimeRunningOut,
                measurements: [
                    RuleMeasurement(subject: .lidHoldRemaining, unit: .seconds, number: 720),
                ],
                english: "Holding the lid shut, 12 min of the budget left",
                russian: "Держу крышку закрытой, от бюджета осталось 12 минут"
            )
        case .lidHoldReleasedOnBattery:
            Sample(
                reason: .lidHoldReleasedOnBattery,
                measurements: [
                    RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 19),
                ],
                english: "Let the lid go: battery down to 19%. The Mac will sleep",
                russian: "Отпустил крышку: заряд 19%. Mac уснёт"
            )
        case .lidHoldReleasedOnHeat:
            Sample(
                reason: .lidHoldReleasedOnHeat,
                measurements: [],
                english: "Let the lid go: the Mac got too hot. It will sleep",
                russian: "Отпустил крышку: Mac перегрелся. Он уснёт"
            )
        case .lidHoldReleasedOnTime:
            Sample(
                reason: .lidHoldReleasedOnTime,
                measurements: [],
                english: "Let the lid go: the shut-lid budget is spent. The Mac will sleep",
                russian: "Отпустил крышку: время под закрытой крышкой вышло. Mac уснёт"
            )
        case .lidHoldSteady:
            Sample(
                reason: .lidHoldSteady,
                measurements: [],
                english: "The lid hold is steady again",
                russian: "Крышка снова держится"
            )
        case .networkGone:
            Sample(
                reason: .networkGone,
                measurements: [],
                english: "No name service: the agents cannot reach anything by name",
                russian: "Нет службы имён: агентам некуда достучаться по имени"
            )
        case .networkGoneWithLidClosed:
            Sample(
                reason: .networkGoneWithLidClosed,
                measurements: [],
                english: "No name service: the lid is shut, and the Wi-Fi aerials are in it",
                russian: "Нет службы имён: крышка закрыта, а антенны Wi-Fi в ней"
            )
        case .networkBack:
            Sample(
                reason: .networkBack(minutes: 22),
                measurements: [],
                english: "The network was gone for 22 min",
                russian: "Сети не было 22 минуты"
            )
        case .networkBackAfterLidClosed:
            Sample(
                reason: .networkBackAfterLidClosed(minutes: 22),
                measurements: [],
                english: "The network was gone for 22 min — the lid was shut, and the "
                    + "Wi-Fi aerials are in it",
                russian: "Сети не было 22 минуты — крышка была закрыта, а антенны Wi-Fi в ней"
            )
        case .lidHoldBrokenByClamshell:
            Sample(
                reason: .lidHoldBrokenByClamshell(minutes: 14),
                measurements: [RuleMeasurement(subject: .sleepLength, unit: .seconds, number: 840)],
                english: "The Mac slept for 14 min with the lid shut while the hold "
                    + "was standing — the kernel put it down as clamshell sleep",
                russian: "Mac проспал 14 минут с закрытой крышкой, хотя удержание "
                    + "стояло, — ядро усыпило его по крышке"
            )
        case .lidHoldBroken:
            Sample(
                reason: .lidHoldBroken(minutes: 14),
                measurements: [RuleMeasurement(subject: .sleepLength, unit: .seconds, number: 840)],
                english: "The Mac slept for 14 min while the lid hold was standing",
                russian: "Mac проспал 14 минут, хотя удержание крышки стояло"
            )
        case .lidHoldAtRiskFromCharger:
            Sample(
                reason: .lidHoldAtRiskFromCharger,
                measurements: [],
                english: "The charger went in with the lid shut — about a minute from now "
                    + "macOS may put the Mac to sleep. Open the lid to keep the agents "
                    + "running",
                russian: "Адаптер воткнут при закрытой крышке — примерно через минуту "
                    + "macOS может усыпить Mac. Открой крышку, чтобы агенты не встали"
            )
        case .helperStalled:
            Sample(
                reason: .helperStalled,
                measurements: [
                    RuleMeasurement(subject: .helperStall, unit: .seconds, number: 698),
                    RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 4),
                ],
                english: "The helper did not answer for 12 min; the battery was at 4%",
                russian: "Helper не отвечал 12 минут; заряд был 4%"
            )
        case .helperAnswering:
            Sample(
                reason: .helperAnswering,
                measurements: [],
                english: "The helper is answering again",
                russian: "Helper снова отвечает"
            )
        case .batteryLow:
            Sample(
                reason: .batteryLow,
                measurements: [
                    RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 18),
                ],
                english: "On battery with 18% left",
                russian: "Mac на батарее, заряд 18%"
            )
        case .batteryOnCharger:
            Sample(
                reason: .batteryOnCharger,
                measurements: [
                    RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 9),
                ],
                english: "On the charger again at 9%",
                russian: "Mac снова на зарядке, заряд 9%"
            )
        case .lowPowerModeOn:
            Sample(
                reason: .lowPowerModeOn,
                measurements: [],
                english: "Low Power Mode is on: the processor runs slower, and the agents with it",
                russian: "Включён режим энергосбережения: процессор работает медленнее, а с ним и агенты"
            )
        case .lowPowerModeOff:
            Sample(
                reason: .lowPowerModeOff,
                measurements: [],
                english: "Low Power Mode is off",
                russian: "Режим энергосбережения выключен"
            )
        case .limitLow:
            Sample(
                reason: .limitLow(.sevenDay, of: "c1", until: nil),
                measurements: [
                    RuleMeasurement(subject: .limitUsed, unit: .percentOfLimit, number: 90),
                ],
                english: "c1: the weekly limit is 90% used",
                russian: "c1: неделя занята на 90%"
            )
        case .limitReset:
            Sample(
                reason: .limitReset(.fiveHour, of: "Claude"),
                measurements: [
                    RuleMeasurement(subject: .limitUsed, unit: .percentOfLimit, number: 100),
                ],
                english: "Claude: the five-hour limit has reset, it was 100% used",
                russian: "Claude: пять часов сброшены, было занято 100%"
            )
        case .limitEased:
            Sample(
                reason: .limitEased(.model("Fable"), of: nil),
                measurements: [],
                english: "Claude (shared login): the weekly limit of Fable is no longer near its end",
                russian: "Claude (общий вход): недельный лимит Fable больше не на исходе"
            )
        case .alertTurnedOff:
            Sample(
                reason: .alertTurnedOff,
                measurements: [],
                english: "This alert was turned off",
                russian: "Это правило выключено"
            )
        }
    }

    private static func said(_ code: RuleReasonCode, in language: AppLanguage.Resolved) -> String {
        let sample = sample(for: code)
        return RulePhrasebook.sentence(
            sample.reason,
            measurements: sample.measurements,
            language: language,
            // The Mac's words, letter for letter, wherever the suite runs.
            host: .mac
        )
    }

    /// The English is not a translation but the record: `incident.message` is
    /// stored in it, the panel shows incidents by it, and every case in this suite
    /// that compares an incident's prose compares these bytes. A rule moving its
    /// sentence while moving to a reason would be a silent rewrite of the record.
    func testEveryReasonSaysInEnglishExactlyWhatTheRuleSaid() {
        for code in RuleReasonCode.allCases {
            XCTAssertEqual(Self.said(code, in: .en), Self.sample(for: code).english, "\(code)")
        }
    }

    func testEveryReasonSaysSomething() {
        for code in RuleReasonCode.allCases {
            XCTAssertFalse(Self.said(code, in: .en).isEmpty, "\(code) says nothing")
        }
    }

    /// What the compiler cannot catch: a case filled in by copying its neighbour.
    func testNoTwoReasonsSayTheSameThing() {
        let said = RuleReasonCode.allCases.map { Self.said($0, in: .en) }
        XCTAssertEqual(Set(said).count, said.count, "two reasons say the same thing")
    }

    /// `diskFree` measures one subject twice, in two units, and the sentence names
    /// both. A phrasebook that looked measurements up by subject alone would print
    /// whichever came first, twice.
    func testASubjectMeasuredTwiceIsReadByItsUnit() {
        XCTAssertEqual(Self.said(.diskFree, in: .en), "Disk has 585 GB (62%) free")
    }

    /// A process whose working directory could not be read still has a sentence.
    func testAProcessWithoutAKnownDirectoryStillHasASentence() {
        let text = RulePhrasebook.sentence(
            .forgottenDescendant(program: "node", directory: nil, watch: .ended, minutes: 60),
            measurements: [RuleMeasurement(subject: .descendantCPU, unit: .cores, number: 1.5)],
            language: .en
        )
        XCTAssertEqual(
            text,
            "node in an unknown directory has been holding 150% of a core for 1 h; the session has ended"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .forgottenDescendant(program: "node", directory: nil, watch: .quiet, minutes: 30),
                measurements: [RuleMeasurement(subject: .descendantCPU, unit: .cores, number: 1.5)],
                language: .ru
            ),
            "node в неизвестном каталоге держит 150% ядра уже 30 минут; сессия молчит уже пять минут"
        )
    }

    /// The whole point of the wave: every reason has to reach the owner in his own
    /// language. The compiler guarantees a phrase exists; this guarantees somebody
    /// wrote a Russian one rather than leaving the English through.
    func testEveryReasonSaysInRussianWhatItWasWrittenToSay() {
        for code in RuleReasonCode.allCases {
            XCTAssertEqual(Self.said(code, in: .ru), Self.sample(for: code).russian, "\(code)")
        }
    }

    func testNoReasonWasLeftInEnglish() {
        for code in RuleReasonCode.allCases {
            XCTAssertNotEqual(
                Self.said(code, in: .ru),
                Self.said(code, in: .en),
                "\(code) was left in English"
            )
        }
    }

    func testNoTwoReasonsSayTheSameThingInRussian() {
        let said = RuleReasonCode.allCases.map { Self.said($0, in: .ru) }
        XCTAssertEqual(Set(said).count, said.count, "two reasons say the same thing")
    }

    /// A reason travels to the database and back, so it has to survive the trip —
    /// and a reason written by a build that did not have these fields has to read
    /// as a reason without them rather than as a failure.
    func testAReasonSurvivesEncodingAndAnOlderOneStillDecodes() throws {
        let reason = RuleReason.stuckProcessHolding(program: "WindowServer", minutes: 30)
        let encoded = try JSONEncoder().encode(reason)
        XCTAssertEqual(try JSONDecoder().decode(RuleReason.self, from: encoded), reason)

        let sparse = Data(#"{"code":"processGone"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RuleReason.self, from: sparse), .processGone)
    }

    /// Two copies of one program left by one session are one incident, and the
    /// sentence says there are two and what they hold together. On 2026-09-25 two
    /// `flutter_tester` from «kj» read as two identical incidents, and the owner
    /// asked how he would ever know there were several.
    func testSeveralForgottenCopiesAreCountedAndHeldTogether() {
        let reason = RuleReason.forgottenDescendant(
            program: "flutter_tester", directory: "app", session: "kj",
            watch: .quiet, minutes: 12
        )
        let together = [
            RuleMeasurement(subject: .forgottenProcesses, unit: .count, number: 2),
            RuleMeasurement(subject: .forgottenProcessesCPU, unit: .cores, number: 2),
        ]
        XCTAssertEqual(
            RulePhrasebook.sentence(reason, measurements: together, language: .en),
            "flutter_tester ×2 from «kj» in app have been holding 200% of a core for 12 min; "
                + "the session has been quiet for five minutes"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(reason, measurements: together, language: .ru),
            "flutter_tester ×2 у «kj» в app держат 200% ядра уже 12 минут; сессия молчит уже пять минут"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(
                reason, measurements: together, language: .en, style: .telegramHTML
            ),
            "<b>flutter_tester</b> ×2 from «kj» in app have been holding 200% of a core for "
                + "12 min; the session has been quiet for five minutes"
        )
    }

    /// A reason that knows the session names it, in the words the session's row
    /// goes by. Quoted, because a session is named by whatever its owner typed,
    /// and «что нового?» inside a sentence has to read as a name.
    func testASessionTheReasonKnowsIsNamed() {
        let loop = [
            RuleMeasurement(subject: .agentCPU, unit: .cores, number: 2.02),
            RuleMeasurement(subject: .hookSilence, unit: .seconds, number: 612),
        ]
        let identical = [RuleMeasurement(subject: .identicalDescendants, unit: .count, number: 21)]
        let forgotten = [RuleMeasurement(subject: .descendantCPU, unit: .cores, number: 1)]
        let cases: [(RuleReason, [RuleMeasurement], String, String)] = [
            (
                .agentLoopSuspected(session: "kj"), loop,
                "Agent «kj» is using 202% of a core; last hook progress was 612 seconds ago",
                "Агент «kj» занимает 202% ядра; последний признак работы хука — 612 секунд назад"
            ),
            (
                .identicalDescendants(session: "kj"), identical,
                "Agent tree of «kj» has 21 identical descendants",
                "В дереве агента «kj» 21 одинаковый потомок"
            ),
            (
                .forgottenDescendant(
                    program: "flutter_tester", directory: "app", session: "kj",
                    watch: .quiet, minutes: 10
                ),
                forgotten,
                "flutter_tester from «kj» in app has been holding 100% of a core for 10 min; "
                    + "the session has been quiet for five minutes",
                "flutter_tester у «kj» в app держит 100% ядра уже 10 минут; сессия молчит уже пять минут"
            ),
        ]
        for (reason, measurements, english, russian) in cases {
            XCTAssertEqual(
                RulePhrasebook.sentence(reason, measurements: measurements, language: .en),
                english
            )
            XCTAssertEqual(
                RulePhrasebook.sentence(reason, measurements: measurements, language: .ru),
                russian
            )
        }
    }

    /// The name of a session is typed by its owner and reaches Telegram as it
    /// was typed, so it is escaped like anything else that came off the machine.
    /// It is not marked: the program is the word the owner scans for.
    func testTelegramEscapesTheSessionName() {
        let text = RulePhrasebook.sentence(
            .agentLoopSuspected(session: "a<b"),
            measurements: [
                RuleMeasurement(subject: .agentCPU, unit: .cores, number: 2.02),
                RuleMeasurement(subject: .hookSilence, unit: .seconds, number: 612),
            ],
            language: .en,
            style: .telegramHTML
        )

        XCTAssertEqual(
            text,
            "Agent «a&lt;b» is using 202% of a core; last hook progress was 612 seconds ago"
        )
    }

    /// The name is part of the record: an incident read back from the database
    /// after the session is gone still says whose it was, and every later
    /// transition of the same incident keeps it.
    func testTheSessionNameSurvivesTheDatabaseAndTheIncidentsLaterTransitions() throws {
        let reason = RuleReason.forgottenDescendant(
            program: "flutter_tester", directory: "app", session: "kj", watch: .quiet, minutes: 10
        )

        let decoded = try JSONDecoder().decode(RuleReason.self, from: JSONEncoder().encode(reason))
        XCTAssertEqual(decoded.session, "kj")
        XCTAssertEqual(reason.held(forMinutes: 14).session, "kj")
        XCTAssertEqual(reason.naming("dart").session, "kj")
        XCTAssertEqual(reason.after(nil).session, "kj")
        XCTAssertEqual(reason.styled(.telegramHTML).session, "kj")
    }

    /// The owner scans a phone notification for the name, so the name is what is
    /// marked. Anything that came off the machine is escaped on the way: a program
    /// may be named `<b`, and Telegram would read it as markup rather than print it.
    func testTelegramMarksTheProgramAndEscapesWhatCameOffTheMachine() {
        let text = RulePhrasebook.sentence(
            .stuckProcessHolding(program: "<b>evil", minutes: 30),
            measurements: [RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.47)],
            language: .ru,
            style: .telegramHTML
        )

        XCTAssertEqual(
            text,
            "<b>&lt;b&gt;evil</b> держит 47% ядра без перерыва уже 30 минут"
        )
    }

    /// Three readings travel with a memory alert and only one of them is the
    /// point: compression is the work the machine does to keep things in memory
    /// it does not have, and it is what the owner asked to be able to find
    /// without reading the sentence.
    func testTelegramMarksHowMuchIsCompressed() {
        let measurements = [
            RuleMeasurement(subject: .memoryPressure, state: "warning"),
            RuleMeasurement(subject: .memoryUsed, unit: .bytes, number: 15_461_882_265),
            RuleMeasurement(subject: .memoryTotal, unit: .bytes, number: 17_179_869_184),
            RuleMeasurement(subject: .memoryCompressed, unit: .bytes, number: 3_328_599_654),
        ]

        XCTAssertEqual(
            RulePhrasebook.sentence(
                .memoryPressure,
                measurements: measurements,
                language: .ru,
                style: .telegramHTML
            ),
            "Давление на память — повышенное; занято 14,4 ГБ из 16,0 ГБ, сжато <b>3,1 ГБ</b>"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .memoryPressure,
                measurements: measurements,
                language: .en,
                style: .telegramHTML
            ),
            "Memory pressure is warning; 14.4 GB of 16.0 GB used, <b>3.1 GB</b> compressed"
        )
    }

    /// The record the database keeps and the panel shows carries no markup.
    func testThePlainSentenceIsStillPlain() {
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .stuckProcessReleased(program: "yes"),
                measurements: [RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.24)],
                language: .en
            ),
            "yes has dropped to 24% of a core"
        )
    }

    /// `system` is what the setting may hold and what the phrasebook may never be
    /// handed: the same shape as `RuleSensitivity.Active`, and for the same reason.
    func testTheSettingResolvesToALanguageOrToNothing() {
        XCTAssertNil(AppLanguage.system.resolved)
        XCTAssertEqual(AppLanguage.en.resolved, .en)
        XCTAssertEqual(AppLanguage.ru.resolved, .ru)
    }

    /// A reading of the pool as the rule makes one: the count and the share
    /// under one subject, the limit, and the holder's two numbers when the
    /// census was asked.
    private static func pool(
        used: Int,
        limit: Int = 511,
        holders: (terminals: Int, processes: Int)? = nil
    ) -> [RuleMeasurement] {
        var measurements = [
            RuleMeasurement(subject: .ptysInUse, unit: .count, number: Double(used)),
            RuleMeasurement(
                subject: .ptysInUse,
                unit: .percentOfPtyPool,
                number: Double(used) / Double(limit) * 100
            ),
            RuleMeasurement(subject: .ptyLimit, unit: .count, number: Double(limit)),
        ]
        if let holders {
            measurements += [
                RuleMeasurement(subject: .ptysHeld, unit: .count, number: Double(holders.terminals)),
                RuleMeasurement(
                    subject: .ptyHolderProcesses,
                    unit: .count,
                    number: Double(holders.processes)
                ),
            ]
        }
        return measurements
    }

    /// The all-clear is handed the name its incident opened with, and its own
    /// reading carries no holder: below the mark nobody walked. A count from
    /// the opening beside a reading from now would be two moments in one
    /// sentence, so the clause goes with the numbers, not with the name.
    func testThePoolNamesItsHolderOnlyWhenTheReadingCountedThem() {
        let measurements = Self.pool(used: 200)
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .ptysInUse(program: "cmux"),
                measurements: measurements,
                language: .en
            ),
            "200 of 511 pseudo-terminals in use (39%)"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .ptysInUse(program: nil),
                measurements: measurements,
                language: .ru
            ),
            "Псевдотерминалов занято 200 из 511 (39%)"
        )
    }

    /// One process is a process in either language, and the Russian form
    /// follows the last digit except in the teens.
    func testThePoolDeclinesTheProcessesItCounts() {
        func said(_ processes: Int, _ language: AppLanguage.Resolved) -> String {
            RulePhrasebook.sentence(
                .ptysInUse(program: "tmux"),
                measurements: Self.pool(used: 500, holders: (processes, processes)),
                language: language
            )
        }
        XCTAssertEqual(
            said(1, .en),
            "500 of 511 pseudo-terminals in use (98%); tmux holds the most: 1 in 1 process"
        )
        XCTAssertTrue(said(1, .ru).hasSuffix("tmux: 1 в 1 процессе"), said(1, .ru))
        XCTAssertTrue(said(21, .ru).hasSuffix("tmux: 21 в 21 процессе"), said(21, .ru))
        XCTAssertTrue(said(11, .ru).hasSuffix("tmux: 11 в 11 процессах"), said(11, .ru))
        XCTAssertTrue(said(3, .ru).hasSuffix("tmux: 3 в 3 процессах"), said(3, .ru))
    }

    /// The holder's name came off the machine, and it reaches Telegram the way
    /// every other program name does: marked, and escaped first.
    func testTelegramMarksThePoolsHolderAndEscapesIt() {
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .ptysInUse(program: "<i>x"),
                measurements: Self.pool(used: 480, holders: (450, 450)),
                language: .en,
                style: .telegramHTML
            ),
            "480 of 511 pseudo-terminals in use (94%); "
                + "<b>&lt;i&gt;x</b> holds the most: 450 in 450 processes"
        )
    }

    // MARK: - Linux (task 113)

    private static let linux = HostWords.linux(
        home: "/home/u", places: HelperPlaces(base: URL(fileURLWithPath: "/home/u/.local/share/saqlume")))

    private func linux(_ reason: RuleReason, _ measurements: [RuleMeasurement] = []) -> (String, String) {
        (RulePhrasebook.sentence(reason, measurements: measurements, language: .en, host: Self.linux),
         RulePhrasebook.sentence(reason, measurements: measurements, language: .ru, host: Self.linux))
    }

    /// On Linux the lid's sentences are about the laptop, and a release
    /// says whether the laptop will sleep: Plasma leaves a shut lid alone at
    /// an external screen.
    func testTheLidIsTheLaptopsOnLinuxAndAReleaseSaysWhetherItSleeps() {
        let charge = [RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 19)]
        let sleeps = linux(.lidHoldReleased(.lidHoldReleasedOnBattery, sleeps: true), charge)
        XCTAssertEqual(sleeps.0, "Let the lid go: battery down to 19%. The laptop will sleep")
        XCTAssertEqual(sleeps.1, "Отпустил крышку: заряд 19%. Ноутбук уснёт")

        let awake = linux(.lidHoldReleased(.lidHoldReleasedOnBattery, sleeps: false), charge)
        XCTAssertEqual(
            awake.0,
            "Let the lid go: battery down to 19%. The laptop will not sleep by itself, as Plasma's power settings say")
        XCTAssertEqual(awake.1, "Отпустил крышку: заряд 19%. Сам ноутбук не уснёт, так велят настройки питания Plasma")

        XCTAssertEqual(
            linux(.lidHoldReleased(.lidHoldReleasedOnHeat, sleeps: false)).1,
            "Отпустил крышку: ноутбук перегрелся. Сам он не уснёт, так велят настройки питания Plasma")
        XCTAssertEqual(
            linux(.lidHoldReleased(.lidHoldReleasedOnHeat, sleeps: true)).0,
            "Let the lid go: the laptop got too hot. It will sleep")
        XCTAssertEqual(
            linux(.lidHoldReleased(.lidHoldReleasedOnTime, sleeps: nil)).1,
            "Отпустил крышку: время под закрытой крышкой вышло. Ноутбук уснёт")

        let slept = [RuleMeasurement(subject: .sleepLength, unit: .seconds, number: 600)]
        XCTAssertEqual(linux(.lidHoldBroken(minutes: 10), slept).1, "Ноутбук проспал 10 минут, хотя удержание крышки стояло")
        XCTAssertEqual(
            linux(.batteryLow, charge).1, "Компьютер на батарее, заряд 19%")
    }

    /// No sentence a Linux machine says of its lid or its battery names the Mac.
    func testNoLinuxSentenceNamesTheMac() {
        for code in RuleReasonCode.allCases where code != .lidHoldAtRiskFromCharger {
            let sample = Self.sample(for: code)
            for language in [AppLanguage.Resolved.en, .ru] {
                let text = RulePhrasebook.sentence(
                    sample.reason, measurements: sample.measurements, language: language, host: Self.linux)
                XCTAssertFalse(text.contains("Mac"), "\(code): \(text)")
            }
        }
    }

    /// Whether the release puts the machine to sleep travels with the
    /// reason, and a reason written before it reads as one without it.
    func testTheReleasesSleepTravelsWithTheReason() throws {
        let reason = RuleReason.lidHoldReleased(.lidHoldReleasedOnTime, sleeps: false)
        let decoded = try JSONDecoder().decode(RuleReason.self, from: JSONEncoder().encode(reason))
        XCTAssertEqual(decoded.sleeps, false)
        XCTAssertEqual(reason.held(forMinutes: 3).sleeps, false)
        XCTAssertEqual(reason.styled(.telegramHTML).sleeps, false)
        XCTAssertEqual(RuleReason.lidHoldReleased(.lidHoldReleasedOnTime, sleeps: nil), .lidHoldReleasedOnTime)
    }

    /// The day of a reset is said unless it is the reader's own day, and the
    /// record's sentence, which nobody reads at a known moment, always says it
    /// (task 446).
    func testAResetIsSaidByTheReadersDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Yekaterinburg"))
        // 24 December 2026, 14:00 there.
        let reset = Date(timeIntervalSince1970: 1_798_102_800)
        let used = [RuleMeasurement(subject: .limitUsed, unit: .percentOfLimit, number: 91)]
        func said(_ kind: LimitKind, _ language: AppLanguage.Resolved, now: Date?) -> String {
            RulePhrasebook.sentence(
                .limitLow(kind, of: "Codex", until: reset), measurements: used, language: language,
                now: now, calendar: calendar)
        }
        let dayBefore = reset.addingTimeInterval(-15 * 3_600)
        let sameDay = reset.addingTimeInterval(-13 * 3_600)

        XCTAssertEqual(
            said(.sevenDay, .ru, now: dayBefore), "Codex: неделя занята на 91%, сброс 24 декабря в 14:00")
        XCTAssertEqual(said(.fiveHour, .ru, now: sameDay), "Codex: пять часов заняты на 91%, сброс в 14:00")
        XCTAssertEqual(
            said(.model("Fable"), .ru, now: nil),
            "Codex: недельный лимит Fable занят на 91%, сброс 24 декабря в 14:00")
        XCTAssertEqual(
            said(.sevenDay, .en, now: dayBefore), "Codex: the weekly limit is 91% used, resets Dec 24 at 14:00")
        XCTAssertEqual(
            said(.fiveHour, .en, now: sameDay), "Codex: the five-hour limit is 91% used, resets at 14:00")
    }

    /// A Mac may count its days by a calendar of thirteen months; the names
    /// here are the Gregorian ones, and so is the day.
    func testAResetIsSaidByTheGregorianCalendar() throws {
        var calendar = Calendar(identifier: .hebrew)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // 9 September 2026 is of the thirteenth month there.
        for (reset, day) in [(1_798_034_400.0, "Dec 23 at 14:00"), (1_788_962_400.0, "Sep 9 at 14:00")] {
            XCTAssertEqual(
                RulePhrasebook.sentence(
                    .limitLow(.sevenDay, of: "c1", until: Date(timeIntervalSince1970: reset)),
                    measurements: [RuleMeasurement(subject: .limitUsed, unit: .percentOfLimit, number: 91)],
                    language: .en, now: nil, calendar: calendar),
                "c1: the weekly limit is 91% used, resets \(day)")
        }
    }

    /// Which limit and when it resets go wherever the reason goes: through the
    /// base, and through each of the copies the engine and Telegram make.
    func testTheLimitTravelsWithTheReason() throws {
        let reason = RuleReason.limitLow(
            .model("A<b"), of: "c1", until: Date(timeIntervalSince1970: 1_798_102_800))
        let decoded = try JSONDecoder().decode(RuleReason.self, from: JSONEncoder().encode(reason))
        XCTAssertEqual(decoded, reason)
        XCTAssertEqual(reason.held(forMinutes: 3), reason)
        XCTAssertEqual(reason.after(.networkGone).naming("x"), reason)
        XCTAssertEqual(reason.styled(.telegramHTML).limit, "model:A&lt;b")
        XCTAssertEqual(reason.styled(.telegramHTML).until, 1_798_102_800)
        XCTAssertEqual(
            RuleReason.limitEased(.sevenDay, of: nil).naming("c2").limit, LimitKind.sevenDay.wire)
        for kind in [LimitKind.fiveHour, .sevenDay, .model("Fable")] {
            XCTAssertEqual(LimitKind(wire: kind.wire), kind)
        }
        XCTAssertNil(LimitKind(wire: "model:"))
    }
}
