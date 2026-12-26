import Foundation
import XCTest

@testable import SaqlumeCore

/// `settings.json` moved into the settings file and the state's own (task
/// 559): nothing the owner chose is lost, wherever the move is cut short.
final class SettingsMoveTests: XCTestCase {
    private var fixture: DaemonFixture!

    /// Every setting and every list moved from where it ships.
    private static let chosen: Settings = {
        var settings = Settings(sleepMode: .always, monitoringEnabled: false, compactFolded: ["charts"])
        for field in HelperSettings.fields {
            guard let spec = SettingCatalog()[field.key] else { continue }
            let other = HelperSettingsTests.values(of: spec.kind(.current)).first { $0 != spec.byDefault(.current) }
            // No token in these cases, and no channel then.
            if let other, field.key != "telegram.on" { field.set(&settings, other) }
        }
        return settings.withProgram("Xcode", pinned: true)
    }()

    override func setUpWithError() throws { fixture = try DaemonFixture(settings: Self.chosen) }
    override func tearDown() { fixture.remove() }

    private var former: URL { fixture.root.appendingPathComponent(HelperStateFile.formerName) }
    private var state: URL { fixture.root.appendingPathComponent(HelperStateFile.name) }
    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }

    /// What the helper lives by once it started on the files as they lie.
    private func started(_ body: (RunningDaemon) async throws -> Void = { _ in }) async throws -> Settings {
        let running = try await fixture.start()
        try await body(running)
        let settings = await running.daemon.shared.settings()
        await running.runtime.shutdown()
        return settings
    }

    func testEveryChoiceIsMovedAndTheFormerFileStays() async throws {
        let before = try Data(contentsOf: former)
        let settings = try await started()
        XCTAssertEqual(settings, Self.chosen)
        XCTAssertEqual(try Data(contentsOf: former), before, "an earlier version reads it")

        let values = SettingsReading.effective(data: fixture.root)
        let written = HelperSettings.changed(in: Self.chosen, host: .current)
        XCTAssertEqual(values.changed, written)
        XCTAssertEqual(written.count, HelperSettings.ofFile.count - 1)
        let changes = SettingsJournal(data: fixture.root).changes
        XCTAssertEqual(Set(changes.map(\.key)), Set(written.keys))
        XCTAssertTrue(changes.allSatisfy { $0.by == .moved })
        // Those under the lock are shown there too, and set nothing.
        let shown = SettingsFile.parse(try Data(contentsOf: file), catalog: SettingCatalog()).locked
        XCTAssertEqual(shown, HelperSettings.locked(in: Self.chosen, catalog: SettingCatalog()))
        XCTAssertEqual(shown.count, HelperSettings.ofState.count)

        let kept = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: state))
        for field in HelperSettings.ofFile { XCTAssertNil(kept[field.stored.rawValue], field.key) }
        // What limits the agents outlives the restarts that follow.
        for _ in 0..<2 {
            let again = try await started()
            XCTAssertEqual(again, Self.chosen)
        }
        XCTAssertEqual(SettingsJournal(data: fixture.root).changes.count, changes.count)
    }

    func testDefaultsAreNotWritten() async throws {
        try JSONEncoder().encode(Settings(sleepMode: .agentsOnly)).write(to: former)
        _ = try await started()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: state.path))
    }

    /// Cut short after the settings were written: the state is not there, and
    /// the move begins anew to the same end.
    func testAMoveCutShortIsBegunAnew() async throws {
        let whole = try await started()
        let text = try Data(contentsOf: file)
        // Before the journal, and before the state.
        for cut in [[state], [state, fixture.root.appendingPathComponent(SettingsJournal.name)]] {
            for url in cut { try FileManager.default.removeItem(at: url) }
            let again = try await started()
            XCTAssertEqual(again, whole)
            XCTAssertEqual(try Data(contentsOf: file), text)
            let changes = SettingsJournal(data: fixture.root).changes
            XCTAssertEqual(Set(changes.map(\.key)).count, changes.count, "each is told once")
        }
    }

    func testALineThatStandsIsStronger() async throws {
        try Data("app.theme = \"light\"  # mine\n".utf8).write(to: file)
        let settings = try await started()
        XCTAssertEqual(settings.theme, .light)
        XCTAssertEqual(settings.compactProcessRows, Self.chosen.compactProcessRows)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).hasPrefix("app.theme = \"light\"  # mine\n"))
    }

    /// Too large for an earlier version to read back, and read here.
    func testAFormerFileGrownPastItsLimitIsMoved() async throws {
        var large = Self.chosen
        for index in 0..<30 {
            large = large.withFold(String(repeating: "f", count: 700) + "\(index)", folded: true)
        }
        try JSONEncoder().encode(large).write(to: former)
        XCTAssertGreaterThan(try Data(contentsOf: former).count, HelperStateFile.formerMaximumBytes)
        let settings = try await started()
        XCTAssertEqual(settings, large)
    }

    func testAFormerFileThatIsNotReadStaysAsItWas() async throws {
        let spoiled = Data("{\"sleepMode\": ".utf8)
        try spoiled.write(to: former)
        let settings = try await started { running in
            _ = try await running.daemon.handle(.setPanelFold(name: "charts", folded: true))
        }
        XCTAssertEqual(settings.sleepMode, .agentsOnly)
        XCTAssertEqual(try Data(contentsOf: former), spoiled)
        XCTAssertEqual(try Settings.kept(in: fixture.root).compactFolded, ["charts"])
    }

    /// A setting of a rule there is no more would be an unknown setting to the
    /// owner, and a grade the rule never had is the nearest it has.
    func testARuleThereIsNotIsLeftBehind() async throws {
        var odd = Settings(sleepMode: .agentsOnly)
        odd.ruleSensitivities = ["of_a_later_build": .off, "memory_pressure": .high, "swap_growth": .low]
        try JSONEncoder().encode(odd).write(to: former)
        let settings = try await started()
        XCTAssertEqual(settings.ruleSensitivities, ["swap_growth": .low])
        XCTAssertNil(SettingsReading.settle(
            SettingsStore(data: fixture.root).read(), before: [:], catalog: SettingCatalog()).reading.problems.first)
    }

    /// While the file cannot be written everything goes on in the former one,
    /// a change is refused with the reason, and the move is made as soon as it
    /// can be.
    func testAMoveThatCannotBeMadeWaits() async throws {
        for blocked in [file, state] {
            for url in [file, state, former] { try? FileManager.default.removeItem(at: url) }
            try JSONEncoder().encode(Self.chosen).write(to: former)
            try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
            if blocked == state {
                // A folder that is not empty is not replaced by a file.
                try Data().write(to: blocked.appendingPathComponent("x"))
            }
            let running = try await fixture.start()
            let daemon = running.daemon
            var settings = await daemon.shared.settings()
            XCTAssertEqual(settings.theme, Self.chosen.theme, blocked.lastPathComponent)
            _ = try await daemon.handle(.setPanelFold(name: "agents", folded: true))
            do {
                try await daemon.changeSetting("app.theme", to: .text("dark"), by: .window)
                XCTFail("changed with \(blocked.lastPathComponent) in the way")
            } catch { XCTAssertEqual((error as? SettingRefusal)?.routeFailureCode, "setting_not_written") }

            try FileManager.default.removeItem(at: blocked)
            await daemon.runSamplingCycle()
            settings = await daemon.shared.settings()
            XCTAssertEqual(settings.compactFolded, ["charts", "agents"])
            XCTAssertEqual(settings.theme, Self.chosen.theme)
            try await daemon.changeSetting("app.theme", to: .text("dark"), by: .window)
            await running.runtime.shutdown()
            let kept = try Settings.kept(in: fixture.root)
            XCTAssertEqual(kept.compactFolded, ["charts", "agents"])
            XCTAssertEqual(kept.theme, .dark)
        }
    }

    func testANewInstallationStartsOnTheDefaults() async throws {
        try FileManager.default.removeItem(at: former)
        let settings = try await started()
        XCTAssertEqual(settings, Settings(sleepMode: .agentsOnly))
        XCTAssertFalse(FileManager.default.fileExists(atPath: former.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
