import Foundation
import XCTest
@testable import SaqlumeCore

/// How the helper names the machine to agents (task 110): macOS letter for
/// letter as before, Linux without a word of a Mac.
final class HostWordsTests: XCTestCase {
    func testMacOSSaysWhatItAlwaysSaid() {
        XCTAssertEqual(HostWords.mac.thisMachine, "this Mac")
        XCTAssertEqual(HostWords.mac.theMachine, "the Mac")
        XCTAssertEqual(HostWords.mac.thisMachineRu, "этого Mac")
        XCTAssertEqual(HostWords.mac.app, "the macOS app")
        XCTAssertEqual(HostWords.mac.runPath, "~/Library/Application Support/Saqlume/bin/saqlume-run")
        #if os(macOS)
        XCTAssertEqual(HostWords.current, .mac)
        #endif
    }

    func testLinuxNamesTheComputerAndItsOwnPlaces() {
        let places = HelperPlaces.fromEnvironment([:], home: URL(fileURLWithPath: "/home/a"), uid: 1000)
        let words = HostWords.linux(home: "/home/a", places: places)

        XCTAssertEqual(words.thisMachine, "this computer")
        XCTAssertEqual(words.theMachine, "the computer")
        XCTAssertEqual(words.thisMachineRu, "этого компьютера")
        XCTAssertEqual(words.app, "the desktop app")
        XCTAssertEqual(words.runPath, "~/.local/share/saqlume/bin/saqlume-run")
        XCTAssertEqual(words.dataPath, "~/.local/share/saqlume")
    }

    func testAPathOutsideTheHomeIsSaidWhole() {
        XCTAssertEqual(HostWords.tilde("/data/saqlume/bin/saqlume-run", home: "/home/a"), "/data/saqlume/bin/saqlume-run")
        XCTAssertEqual(HostWords.tilde("/home/ab/x", home: "/home/a"), "/home/ab/x", "a neighbouring home")
        XCTAssertEqual(HostWords.tilde("/home/a/x", home: "/home/a/"), "~/x")
    }

    #if os(Linux)
    /// The texts an agent reads from the helper on Linux: no Mac in them.
    func testNoTextOnLinuxSpeaksOfAMac() throws {
        let notes = LoadRunWhy.allCases.flatMap { why in
            [AppLanguage.Resolved.en, .ru].map { language in
                LoadRunNotices.text(LoadRunNote(
                    key: ProcessIdentity(pid: 6_000, startTime: 1_000, uid: 1000),
                    naming: LoadRunNaming(session: "row-1", thread: nil), command: ["make"], cores: 4,
                    wanted: 8, minutes: 3, why: why), of: 8, in: language)
            }
        }
        let tools = try XCTUnwrap(String(
            data: JSONEncoder().encode(SaqlumeTools.list + SaqlumeTools.leaseList), encoding: .utf8))
        let texts = [
            SaqlumeTools.instructions, SaqlumeTools.foreignInstructions, SaqlumeTools.threadInstructions, tools,
            LoadRunClient.stopWords(.string("hot")), LoadRunClient.pauseWords("on_battery"),
        ] + notes
        for text in texts {
            XCTAssertFalse(text.contains("Mac"), text)
            XCTAssertFalse(text.contains("Application Support"), text)
        }
    }

    func testTheFallbackShellIsTheEnvironmentsThenSh() {
        XCTAssertEqual(TerminalPath.fallbackShell(environment: ["SHELL": "/usr/bin/fish"]), "/usr/bin/fish")
        XCTAssertEqual(TerminalPath.fallbackShell(environment: ["SHELL": "fish"]), "/bin/sh")
        XCTAssertEqual(TerminalPath.fallbackShell(environment: [:]), "/bin/sh")
    }

    func testAdbIsLookedForWhereLinuxPutsIt() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(AdbServerLauncher.defaultCandidates.map(\.path), [
            home + "/Android/Sdk/platform-tools/adb", "/usr/bin/adb", "/usr/local/bin/adb",
            "/opt/android-sdk/platform-tools/adb",
        ])
    }
    #endif

    #if os(macOS)
    func testTheFallbackShellOnMacOSIsZsh() {
        XCTAssertEqual(TerminalPath.fallbackShell(environment: ["SHELL": "/usr/bin/fish"]), "/bin/zsh")
    }
    #endif
}
