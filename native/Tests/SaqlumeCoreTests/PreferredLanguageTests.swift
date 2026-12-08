import Foundation
import XCTest
@testable import SaqlumeCore

/// `system` has to become a language before anything can be written in it, and
/// where it becomes one matters: the helper is started by `launchd` with whatever
/// locale `launchd` has, and the tests run on a machine whose owner may read
/// anything at all. The machine's preference is injected for the same reason the
/// clock and the signal sender are — a suite that read the real one would pass
/// here and fail on the runner, which is the one class of failure this codebase
/// has already been caught by twice.
final class PreferredLanguageTests: XCTestCase {
    func testSystemFollowsTheMachineWhenTheMachineReadsRussian() {
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["ru-RU"]), .ru)
    }

    /// A region we have no words for is not a reason to fall back: `ru-RU`,
    /// `ru-KZ` and `ru` are one language here.
    func testARegionWeHaveNoWordsForIsStillTheLanguage() {
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["ru-KZ"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["EN-GB"]), .en)
    }

    func testALanguageWeDoNotSpeakFallsBackToEnglish() {
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["ja-JP"]), .en)
    }

    /// A list rather than one value, because that is what the machine offers: an
    /// owner who reads Japanese first and Russian second should get Russian, not
    /// the English we fall back to when nothing matches.
    func testTheFirstLanguageWeRecogniseWins() {
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["ja-JP", "ru"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["ru", "en"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferring: ["en", "ru"]), .en)
    }

    func testAMachineThatNamesNoLanguageReadsAsEnglish() {
        XCTAssertEqual(AppLanguage.system.resolved(preferring: []), .en)
    }

    func testAnExplicitChoiceOverridesTheMachine() {
        XCTAssertEqual(AppLanguage.en.resolved(preferring: ["ru-RU"]), .en)
        XCTAssertEqual(AppLanguage.ru.resolved(preferring: ["en-US"]), .ru)
    }

    /// The daemon has to take the preference from its dependencies rather than
    /// from the process, or the case above would say nothing about production.
    func testTheDaemonResolvesTheSettingAgainstTheInjectedPreference() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, language: .system),
            preferredLanguages: ["ru-RU"]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        let resolved = await running.daemon.resolvedLanguage()

        XCTAssertEqual(resolved, .ru)
        await running.runtime.shutdown()
    }
}
