import Foundation
import XCTest
@testable import SaqlumeCore

/// Russian puts a noun after a number into one of three forms, and a fraction
/// into a fourth. Whole words with their endings rather than `6178 с`: the owner
/// reads these on his phone every day, and the twenty lines this costs are
/// written once.
final class RussianGrammarTests: XCTestCase {
    /// Eight numbers on purpose. 1, 21 and 101 take the singular; 2 takes the
    /// small form; 5, 11, 112 and 6178 take the plural — and 11 and 112 are the
    /// exception of the second ten, which a naive rule reading the last digit
    /// alone gets wrong in exactly those two places.
    func testSecondsTakeTheFormTheNumberAsksFor() {
        let expected: [(Double, String)] = [
            (1, "1 секунда"),
            (2, "2 секунды"),
            (4, "4 секунды"),
            (5, "5 секунд"),
            (11, "11 секунд"),
            (21, "21 секунда"),
            (101, "101 секунда"),
            (112, "112 секунд"),
            (6_178, "6178 секунд"),
        ]
        for (value, text) in expected {
            XCTAssertEqual(RussianGrammar.seconds(value), text, "\(value)")
        }
    }

    func testProcessesDecline() {
        XCTAssertEqual(RussianGrammar.processes(1), "1 процесс")
        XCTAssertEqual(RussianGrammar.processes(2), "2 процесса")
        XCTAssertEqual(RussianGrammar.processes(25), "25 процессов")
        XCTAssertEqual(RussianGrammar.processes(11), "11 процессов")
    }

    func testIdenticalDescendantsDeclineWithTheirAdjective() {
        XCTAssertEqual(RussianGrammar.identicalDescendants(1), "1 одинаковый потомок")
        XCTAssertEqual(RussianGrammar.identicalDescendants(2), "2 одинаковых потомка")
        XCTAssertEqual(RussianGrammar.identicalDescendants(20), "20 одинаковых потомков")
        XCTAssertEqual(RussianGrammar.identicalDescendants(21), "21 одинаковый потомок")
    }

    /// A daemon that has not let go since breakfast is reported in hours: «312
    /// минут» is a number the reader has to divide before it means anything.
    func testHoursDecline() {
        XCTAssertEqual(RussianGrammar.hours(1), "1 час")
        XCTAssertEqual(RussianGrammar.hours(2), "2 часа")
        XCTAssertEqual(RussianGrammar.hours(5), "5 часов")
        XCTAssertEqual(RussianGrammar.hours(11), "11 часов")
        XCTAssertEqual(RussianGrammar.hours(21), "21 час")
    }

    func testMinutesDecline() {
        XCTAssertEqual(RussianGrammar.minutes(15), "15 минут")
        XCTAssertEqual(RussianGrammar.minutes(30), "30 минут")
        XCTAssertEqual(RussianGrammar.minutes(60), "60 минут")
        XCTAssertEqual(RussianGrammar.minutes(1), "1 минуту")
        XCTAssertEqual(RussianGrammar.minutes(22), "22 минуты")
    }

    /// Percentages are whole numbers, so a percentage has no separator to move and
    /// the same string serves both languages. The tenth decided nothing in any
    /// sentence that quoted one and only lengthened a line read on a phone.
    func testAPercentageIsWholeAndReadsTheSameInBothLanguages() {
        let cores = RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.474)
        XCTAssertEqual(cores.text(in: .en), "47%")
        XCTAssertEqual(cores.text(in: .ru), "47%")

        let share = RuleMeasurement(subject: .machineCPU, unit: .percentOfMachine, number: 91.2)
        XCTAssertEqual(share.text(in: .en), "91%")
        XCTAssertEqual(share.text(in: .ru), "91%")
    }

    func testRussianNamesBytePrefixesInItsOwnLetters() {
        let bytes = RuleMeasurement(subject: .swapGrowth, unit: .bytes, number: 313_851_904)
        XCTAssertEqual(bytes.text(in: .en), "299 MB")
        XCTAssertEqual(bytes.text(in: .ru), "299 МБ")
    }

    /// A count has no separator to swap and no unit word of its own: the sentence
    /// says what it is counting.
    func testACountReadsTheSameInBothLanguages() {
        let count = RuleMeasurement(subject: .newProcesses, unit: .count, number: 25)
        XCTAssertEqual(count.text(in: .en), "25")
        XCTAssertEqual(count.text(in: .ru), "25")
    }

    /// The property that was there before the language was: `text` is the English
    /// one, and it is what the canonical record is built from.
    func testTheBareTextIsStillTheEnglishOne() {
        let cores = RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.47)
        XCTAssertEqual(cores.text, cores.text(in: .en))
    }

    /// A process may hold more than one core, and then it passes a hundred percent
    /// — which is what `top` prints too, and what the panel warns about in words.
    func testAProcessMayPassAHundredPercentOfACore() {
        let cores = RuleMeasurement(subject: .agentCPU, unit: .cores, number: 1.5)
        XCTAssertEqual(cores.text(in: .en), "150%")
        XCTAssertEqual(cores.text(in: .ru), "150%")
    }
}
