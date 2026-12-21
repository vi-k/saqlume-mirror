import Foundation
import XCTest
@testable import SaqlumeCore

/// The helper's user service on Linux (task 110, design §3).
final class ServiceUnitTests: XCTestCase {
    func testTheUnitIsTheDesignsWord() throws {
        XCTAssertEqual(try ServiceUnit.text(
            program: "/home/a/.local/share/saqlume/bin/saqlume-helper",
            off: "/home/a/.local/share/saqlume/service-off"), """
            [Unit]
            Description=Saqlume helper
            PartOf=graphical-session.target
            After=graphical-session.target
            StartLimitIntervalSec=0
            ConditionPathExists=!/home/a/.local/share/saqlume/service-off

            [Service]
            Type=exec
            ExecStart="/home/a/.local/share/saqlume/bin/saqlume-helper"
            Restart=on-failure
            RestartSec=1
            RestartSteps=5
            RestartMaxDelaySec=10
            KillMode=process
            OOMPolicy=continue
            TimeoutStopSec=20
            UMask=0077

            [Install]
            WantedBy=graphical-session.target

            """)
    }

    /// What systemd would read as something else is escaped; a space needs
    /// only the quotes.
    func testThePathIsOneWordWhateverItHoldsButANewline() throws {
        XCTAssertEqual(try ServiceUnit.quoted("/a b/x"), #""/a b/x""#)
        XCTAssertEqual(try ServiceUnit.quoted("/a%b/x"), #""/a%%b/x""#)
        XCTAssertEqual(try ServiceUnit.quoted("/a$HOME/x"), #""/a$$HOME/x""#)
        XCTAssertEqual(try ServiceUnit.quoted(#"/a"b/x"#), #""/a\"b/x""#)
        XCTAssertEqual(try ServiceUnit.quoted(#"/a\b/x"#), #""/a\\b/x""#)
        XCTAssertThrowsError(try ServiceUnit.quoted("/a\nb/x")) {
            XCTAssertEqual($0 as? ServiceUnit.Refusal, .newlineInPath)
        }
    }

    /// The condition's path is the rest of its line: a specifier doubled,
    /// a space as it is, a line break refused (task 415).
    func testTheMarksPathIsTheRestOfTheConditionsLine() throws {
        XCTAssertEqual(try ServiceUnit.conditionPath("/a b%c/service-off"), "/a b%%c/service-off")
        XCTAssertThrowsError(try ServiceUnit.conditionPath("/a\nb")) {
            XCTAssertEqual($0 as? ServiceUnit.Refusal, .newlineInPath)
        }
    }

    func testTheProgramIsReadBackFromWhatSystemctlShows() {
        XCTAssertEqual(ServiceUnit.program(inShownExecStart:
            "{ path=/a b/saqlume-helper ; argv[]=/a b/saqlume-helper ; ignore_errors=no ; pid=0 ; status=0/0 }"),
            "/a b/saqlume-helper")
        XCTAssertNil(ServiceUnit.program(inShownExecStart: ""))
    }

    func testWhatShowSaysOfTheService() {
        let shown = ServiceShow(shown: """
            LoadState=loaded
            ActiveState=active
            UnitFileState=linked
            MainPID=4242
            ExecMainStatus=0
            ExecStart={ path=/d/bin/saqlume-helper ; argv[]=/d/bin/saqlume-helper ; status=0/0 }

            """)
        XCTAssertTrue(shown.isLoaded)
        XCTAssertTrue(shown.isEnabled)
        XCTAssertTrue(shown.isRunning)
        XCTAssertEqual(shown.mainPID, 4242)
        XCTAssertEqual(shown.program, "/d/bin/saqlume-helper")

        let none = ServiceShow(shown: "LoadState=not-found\nActiveState=inactive\nUnitFileState=\nMainPID=0\n")
        XCTAssertFalse(none.isLoaded)
        XCTAssertFalse(none.isEnabled)
        XCTAssertFalse(none.isRunning)
        XCTAssertNil(none.program)
    }

    #if os(Linux)
    /// systemd itself reads the unit: no warning, on this system's systemd.
    func testSystemdReadsTheUnitWithoutAWord() throws {
        guard let analyze = ["/usr/bin/systemd-analyze", "/bin/systemd-analyze"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
        else { throw XCTSkip("no systemd-analyze here") }
        let folder = try temporaryFolder()
        let program = folder.appendingPathComponent("a b%c/saqlume-helper")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let unit = folder.appendingPathComponent(ServiceUnit.name)
        try Data(try ServiceUnit.text(
            program: program.path, off: folder.appendingPathComponent("a b%c/service-off").path).utf8).write(to: unit)

        let result = try ChildRun.run(analyze, ["--user", "verify", unit.path], patience: 30)

        XCTAssertEqual(result.code, 0, result.stderr)
        XCTAssertEqual(result.stderr, "", "systemd had something to say")
    }

    /// The real `systemctl --user` on a throwaway service that ends itself:
    /// enabled by its full path, started, shown, stopped and taken away.
    func testTheLiveManagerOnAThrowawayService() throws {
        let systemd = LiveSystemdUser()
        guard systemd.isPresent, systemd.answers() else { throw XCTSkip("no user service manager here") }
        let name = "saqlume-case-\(UUID().uuidString.prefix(8).lowercased()).service"
        let folder = try temporaryFolder()
        let unit = folder.appendingPathComponent(name)
        try Data("""
            [Service]
            Type=exec
            ExecStart=/bin/sleep 300

            [Install]
            WantedBy=default.target

            """.utf8).write(to: unit)
        addTeardownBlock {
            try? systemd.stop(name)
            try? systemd.disable(name)
            try? systemd.daemonReload()
            try? systemd.resetFailed(name)
        }

        try systemd.enable(path: unit.path)
        try systemd.restart(name)
        let running = try systemd.show(name)
        XCTAssertTrue(running.isEnabled, "\(running)")
        XCTAssertTrue(running.isRunning, "\(running)")
        XCTAssertEqual(running.program, "/bin/sleep")

        try systemd.stop(name)
        XCTAssertFalse(try systemd.show(name).isRunning, "stopped while still loaded")
        try systemd.disable(name)
        try systemd.daemonReload()
        let gone = try systemd.show(name)
        XCTAssertFalse(gone.isEnabled, "\(gone)")
        XCTAssertFalse(gone.isRunning, "\(gone)")
        // A unit systemd let go of: reset-failed refuses it (design §4).
        XCTAssertThrowsError(try systemd.resetFailed(name))
    }

    func testTheProbeHearsNobodyWhereNothingListens() throws {
        let socket = try temporaryFolder().appendingPathComponent("helper.sock")
        XCTAssertNil(LiveHelperProbe().ask(socket: socket))
    }
    #endif

    private func temporaryFolder() throws -> URL {
        let folder = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("unit-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
