import Foundation
import XCTest
@testable import SaqlumeCore

/// The helper role's commands (task 110, design §4): what they take, what
/// they say and their codes.
final class HelperCommandTests: XCTestCase {
    func testTheArguments() {
        XCTAssertNil(HelperCommand.parse([]), "no arguments: the helper itself")
        XCTAssertEqual(HelperCommand.parse(["install"]), .success(.install(json: false)))
        XCTAssertEqual(HelperCommand.parse(["install", "--json"]), .success(.install(json: true)))
        XCTAssertEqual(HelperCommand.parse(["status", "--json"]), .success(.status(json: true)))
        XCTAssertEqual(HelperCommand.parse(["unregister"]), .success(.unregister(json: false)))
        XCTAssertEqual(HelperCommand.parse(["unregister", "--json"]), .success(.unregister(json: true)))
        XCTAssertEqual(
            HelperCommand.parse(["unregister", "--data-to-trash"]), .failure(.init(word: "--data-to-trash")))
        XCTAssertEqual(HelperCommand.parse(["uninstall"]), .success(.uninstall(dataToTrash: false, json: false)))
        XCTAssertEqual(
            HelperCommand.parse(["uninstall", "--json", "--data-to-trash"]),
            .success(.uninstall(dataToTrash: true, json: true)))
        XCTAssertEqual(HelperCommand.parse(["status", "--data-to-trash"]), .failure(.init(word: "--data-to-trash")))
        XCTAssertEqual(HelperCommand.parse(["--version"]), .success(.version))
        XCTAssertEqual(HelperCommand.parse(["--help"]), .success(.help))
        XCTAssertEqual(HelperCommand.parse(["instal"]), .failure(.init(word: "instal")))
        XCTAssertEqual(HelperCommand.parse(["install", "--force"]), .failure(.init(word: "--force")))
        XCTAssertEqual(HelperCommand.parse(["--version", "x"]), .failure(.init(word: "--version")))
        XCTAssertEqual(
            HelperCommand.parse(["install", "--window", "/opt/saqlume/saqlume", "--json"]),
            .success(.install(json: true, window: "/opt/saqlume/saqlume")))
        XCTAssertEqual(HelperCommand.parse(["install", "--window"]), .failure(.init(word: "--window")))
        XCTAssertEqual(HelperCommand.parse(["install", "--window", "saqlume"]), .failure(.init(word: "--window")))
        XCTAssertEqual(HelperCommand.parse(["status", "--window", "/a"]), .failure(.init(word: "--window")))
    }

    func testWhatAnInstallationSays() {
        let places = HelperPlaces.fromEnvironment([:], home: URL(fileURLWithPath: "/home/a"), uid: 1000)
        let done = HelperInstaller.Installed(
            version: "0.5.0", pid: 42, places: places, changed: true, ranFromInstalled: false)

        XCTAssertEqual(HelperCommand.said(.success(done), json: false), .init(out: """
            Saqlume helper 0.5.0 is installed and running.
            It starts with your Plasma session. This folder is no longer needed.

            """))
        XCTAssertEqual(
            HelperCommand.said(.failure(.unsuitable(.noSession)), json: false),
            .init(err: """
                Not installed: no Plasma session is open for this user.
                Open one and run this again from it. Nothing was changed.

                """, code: 69))
        XCTAssertEqual(
            HelperCommand.said(.failure(.noAnswer(activeState: "failed", exitStatus: 1)), json: false),
            .init(err: """
                Installed, but the helper did not answer: it exits with code 1.
                Its log: journalctl --user -u saqlume-helper

                """, code: 1))
    }

    func testTheJSONCarriesTheReasonTheWindowSaysInItsWords() throws {
        let said = HelperCommand.said(.failure(.foreignHelper(pid: 777)), json: true)
        XCTAssertEqual(said.code, 1)
        XCTAssertEqual(said.err, "")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(said.out.utf8)) as? [String: Any])
        XCTAssertEqual(object["result"] as? String, "failed")
        XCTAssertEqual(object["reason"] as? String, "foreign_helper")
        XCTAssertEqual(object["pid"] as? Int, 777)
        XCTAssertEqual(HelperCommand.said(.failure(.unsuitable(.root)), json: true).code, 69)
        let shared = HelperCommand.said(.failure(.unsuitable(.socketAmongData)), json: false)
        XCTAssertEqual(shared.code, 69)
        XCTAssertTrue(shared.err.hasPrefix("Not installed: XDG_RUNTIME_DIR and the folder"), shared.err)
        XCTAssertTrue(
            HelperCommand.said(.failure(.unsuitable(.socketAmongData)), json: false, home: URL(fileURLWithPath: "/h"))
                .err.hasPrefix("Not removed: XDG_RUNTIME_DIR"))
    }

    func testWhatStatusSays() {
        let places = HelperPlaces.fromEnvironment([:], home: URL(fileURLWithPath: "/home/a"), uid: 1000)
        XCTAssertEqual(
            HelperCommand.said(
                HelperInstaller.Status(state: .running, version: "0.5.0", pid: 42, places: places, reason: nil),
                json: false).out,
            "Saqlume helper 0.5.0 is running (process 42).\nData: /home/a/.local/share/saqlume\n")
        XCTAssertEqual(
            HelperCommand.said(
                HelperInstaller.Status(state: .notInstalled, version: nil, pid: nil, places: nil, reason: nil),
                json: true).out,
            "{\"state\":\"not_installed\"}\n")
    }

    /// The window on Linux finds `saqlume-run` and the helper's journal by
    /// these two (`HelperFolders.of`, task 456), with the helper answering or
    /// not.
    func testStatusNamesTheFoldersTheWindowGoesBy() throws {
        let places = HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": "/alt/share", "XDG_STATE_HOME": "/alt/state"],
            home: URL(fileURLWithPath: "/home/a"), uid: 1000)
        for state in [HelperInstaller.State.running, .stopped, .failed, .unregistered] {
            let said = HelperCommand.said(
                HelperInstaller.Status(state: state, version: nil, pid: nil, places: places, reason: nil),
                json: true).out
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(said.utf8)) as? [String: Any])
            XCTAssertEqual(object["state"] as? String, state.rawValue)
            XCTAssertEqual(object["data"] as? String, "/alt/share/saqlume")
            XCTAssertEqual(object["logs"] as? String, "/alt/state/saqlume")
        }
    }

    func testWhatARemovalSays() throws {
        let home = URL(fileURLWithPath: "/home/a")
        let places = HelperPlaces.fromEnvironment([:], home: home, uid: 1000)
        let done = HelperInstaller.Uninstalled(
            places: places, wasInstalled: true, telegramLeft: "locked", hooksLeft: ["/home/a/claude-2"],
            claudeServer: .left, trashed: false)

        XCTAssertEqual(HelperCommand.said(.success(done), json: false, home: home), .init(out: """
            Saqlume helper is removed, with its hooks.
            Left: a Telegram token may still be in your wallet, which is locked.
              Unlock it and delete "Saqlume: telegram.bot-token.v1".
            Left: hooks may still stand in these folders, whose settings cannot be read or changed.
              Take the entries with saqlume-hook out by hand:
              ~/claude-2
            Left: Claude Code still lists the saqlume MCP server. Remove it with:
              claude mcp remove --scope user saqlume
            Your data stays in ~/.local/share/saqlume.

            """))
        let json = HelperCommand.said(.success(done), json: true, home: home)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.out.utf8)) as? [String: Any])
        XCTAssertEqual(object["result"] as? String, "uninstalled")
        XCTAssertEqual(object["telegram_left"] as? String, "locked")
        XCTAssertEqual(object["claude_server_left"] as? Bool, true)
        XCTAssertEqual(object["hooks_left"] as? [String], ["/home/a/claude-2"])

        let refused = HelperCommand.said(
            .failure(.trashElsewhere(path: "/mnt/data/saqlume")), json: false, home: home)
        XCTAssertEqual(refused.code, 1)
        XCTAssertTrue(refused.err.hasPrefix("Not removed: /mnt/data/saqlume is on another file system"))
        XCTAssertEqual(
            HelperCommand.said(.failure(.unsuitable(.noManager)), json: false, home: home).err,
            "Not removed: your user's systemd does not answer.\nNothing was changed.\n")
    }

    func testTheVersionAndTheHelp() {
        let installer = HelperInstaller(system: InstallerSystem(
            systemd: LiveSystemdUser(program: nil), probe: LiveHelperProbe(), uid: 1000, running: nil,
            runningSource: "/nonexistent", environmentPlaces: HelperPlaces(base: URL(fileURLWithPath: "/nonexistent")),
            executableOf: { _ in nil }, versionOf: { _ in nil }))
        XCTAssertEqual(HelperCommand.run(.version, installer: installer, version: "0.5.0").out, "saqlume-helper 0.5.0\n")
        XCTAssertTrue(HelperCommand.run(.help, installer: installer, version: "0.5.0").out.hasPrefix("usage: "))
    }
}
