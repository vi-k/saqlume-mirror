import Foundation
import XCTest
@testable import SaqlumeCore

/// Where the programs keep what they keep (task 110). The Linux rules are
/// pure functions of the environment and the running file, so macOS runs
/// them too.
final class HelperPlacesTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/home/someone", isDirectory: true)

    func testEverythingUnderOneFolderIsHowMacOSHasIt() {
        let base = URL(fileURLWithPath: "/Users/someone/Library/Application Support/Saqlume", isDirectory: true)
        let places = HelperPlaces(base: base)

        XCTAssertEqual(places.data.path, base.path)
        XCTAssertEqual(places.logs.path, base.path + "/logs")
        XCTAssertEqual(places.socketURL.path, base.path + "/run/helper.sock")
        XCTAssertEqual(places.boxes.path, base.path + "/run")
        XCTAssertNil(places.cache)
        XCTAssertFalse(places.isInstalled)
    }

    func testLinuxTakesTheXDGFolders() {
        let places = HelperPlaces.fromEnvironment([
            "XDG_DATA_HOME": "/d", "XDG_STATE_HOME": "/s", "XDG_CACHE_HOME": "/c", "XDG_RUNTIME_DIR": "/r",
        ], home: home, uid: 1000)

        XCTAssertEqual(places.data.path, "/d/saqlume")
        XCTAssertEqual(places.logs.path, "/s/saqlume")
        XCTAssertEqual(places.cache?.path, "/c/saqlume")
        XCTAssertEqual(places.socketURL.path, "/r/saqlume/helper.sock")
        // The notices outlive the session: in the data, not the runtime folder.
        XCTAssertEqual(places.boxes.path, "/d/saqlume/run")
    }

    /// The standard: an unset, empty or relative variable is as good as
    /// none, and the folder is its default.
    func testLinuxFallsBackOnTheDefaultsForWhatIsUnsetEmptyOrRelative() {
        for environment in [[:], ["XDG_DATA_HOME": "", "XDG_STATE_HOME": "rel", "XDG_RUNTIME_DIR": ""]] {
            let places = HelperPlaces.fromEnvironment(environment, home: home, uid: 1234)
            XCTAssertEqual(places.data.path, "/home/someone/.local/share/saqlume", "\(environment)")
            XCTAssertEqual(places.logs.path, "/home/someone/.local/state/saqlume", "\(environment)")
            XCTAssertEqual(places.cache?.path, "/home/someone/.cache/saqlume", "\(environment)")
            XCTAssertEqual(places.socketURL.path, "/run/user/1234/saqlume/helper.sock", "\(environment)")
        }
    }

    func testAnInstalledCopyReadsItsPlacesAndNotTheEnvironment() throws {
        let data = try temporaryFolder().appendingPathComponent("share/saqlume", isDirectory: true)
        try write(places: #"{"format":1,"logs":"/st/saqlume","socketFolder":"/run/user/7/saqlume","cache":"/ca/saqlume"}"#,
                  data: data)
        let executable = data.appendingPathComponent("bin/saqlume-helper").path

        let places = HelperPlaces.linux(
            environment: ["XDG_RUNTIME_DIR": "/elsewhere", "XDG_DATA_HOME": "/elsewhere"],
            home: home, uid: 1000, executable: executable)

        XCTAssertTrue(places.isInstalled)
        XCTAssertEqual(places.data.path, data.path)
        XCTAssertEqual(places.logs.path, "/st/saqlume")
        XCTAssertEqual(places.socketURL.path, "/run/user/7/saqlume/helper.sock")
        XCTAssertEqual(places.cache?.path, "/ca/saqlume")
        XCTAssertEqual(places.boxes.path, data.path + "/run")
    }

    /// A program out of a build folder, a `places.json` of another format,
    /// one that does not read, or one with a relative folder: the
    /// environment's places, as for any program that is not installed.
    func testAnythingButAGoodPlacesFileIsTheEnvironments() throws {
        let data = try temporaryFolder().appendingPathComponent("saqlume", isDirectory: true)
        let environment = ["XDG_RUNTIME_DIR": "/r", "XDG_DATA_HOME": "/d"]
        let expected = HelperPlaces.fromEnvironment(environment, home: home, uid: 1000)
        let bad = [
            nil,
            #"{"format":2,"logs":"/l","socketFolder":"/s","cache":"/c"}"#,
            #"{"format":1,"logs":"/l"}"#,
            "not json",
            #"{"format":1,"logs":"l","socketFolder":"/s","cache":"/c"}"#,
        ]
        for file in bad {
            try? FileManager.default.removeItem(at: data)
            if let file { try write(places: file, data: data) } else {
                try FileManager.default.createDirectory(
                    at: data.appendingPathComponent("bin"), withIntermediateDirectories: true)
            }
            let places = HelperPlaces.linux(
                environment: environment, home: home, uid: 1000,
                executable: data.appendingPathComponent("bin/saqlume-helper").path)
            XCTAssertEqual(places, expected, file ?? "no file")
        }
        // A good file, but the program is not in `bin`.
        try write(places: #"{"format":1,"logs":"/l","socketFolder":"/s","cache":"/c"}"#, data: data)
        XCTAssertEqual(HelperPlaces.linux(
            environment: environment, home: home, uid: 1000,
            executable: data.appendingPathComponent("saqlume-helper").path), expected)
    }

    func testThePlacesFileAnInstallationWritesReadsBack() throws {
        let data = try temporaryFolder().appendingPathComponent("saqlume", isDirectory: true)
        let made = HelperPlaces.fromEnvironment(["XDG_DATA_HOME": data.deletingLastPathComponent().path],
                                                home: home, uid: 42)
        try FileManager.default.createDirectory(at: made.binURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(made.placesFile()).write(to: made.placesFileURL)

        let read = try XCTUnwrap(HelperPlaces.installed(executable: made.binURL.appendingPathComponent("saqlume-helper").path))
        XCTAssertEqual(read, HelperPlaces(data: made.data, logs: made.logs, socketFolder: made.socketFolder,
                                          boxes: made.boxes, cache: made.cache, isInstalled: true))
    }

    /// The window's program goes into `places.json` and back; a file
    /// written before task 111 has none, and a relative one is not taken.
    func testTheWindowsProgramReadsBackAndAnOlderFileHasNone() throws {
        let data = try temporaryFolder().appendingPathComponent("saqlume", isDirectory: true)
        let made = HelperPlaces.fromEnvironment(["XDG_DATA_HOME": data.deletingLastPathComponent().path],
                                                home: home, uid: 42)
        try FileManager.default.createDirectory(at: made.binURL, withIntermediateDirectories: true)
        let program = made.binURL.appendingPathComponent("saqlume-helper").path

        try JSONEncoder().encode(made.with(window: "/opt/saqlume/saqlume").placesFile()).write(to: made.placesFileURL)
        XCTAssertEqual(HelperPlaces.installed(executable: program)?.window, "/opt/saqlume/saqlume")

        try JSONEncoder().encode(made.placesFile()).write(to: made.placesFileURL)
        XCTAssertFalse(try String(contentsOf: made.placesFileURL, encoding: .utf8).contains("window"))
        XCTAssertNotNil(HelperPlaces.installed(executable: program))
        XCTAssertNil(HelperPlaces.installed(executable: program)?.window)

        try JSONEncoder().encode(made.with(window: "saqlume").placesFile()).write(to: made.placesFileURL)
        XCTAssertNil(HelperPlaces.installed(executable: program)?.window)
    }

    /// `/proc/self/exe` of a file an update renamed over.
    func testTheKernelsDeletedMarkIsDropped() {
        XCTAssertEqual(HelperPlaces.withoutDeletedMark("/a/bin/saqlume-helper (deleted)"), "/a/bin/saqlume-helper")
        XCTAssertEqual(HelperPlaces.withoutDeletedMark("/a/bin/saqlume-helper"), "/a/bin/saqlume-helper")
    }

    /// On Linux an installed copy is the account's own wherever its data
    /// lies; anything else only at `~/.local/share/saqlume`.
    func testAnInstalledCopyIsTheAccountsOwn() {
        let real = URL(fileURLWithPath: "/home/someone", isDirectory: true)
        let installed = HelperPlaces(
            data: URL(fileURLWithPath: "/data/saqlume"), logs: URL(fileURLWithPath: "/l"),
            socketFolder: URL(fileURLWithPath: "/s"), boxes: URL(fileURLWithPath: "/data/saqlume/run"),
            cache: nil, isInstalled: true)

        XCTAssertTrue(HelperInstallation.isTheAccountsOwn(
            baseDirectory: URL(fileURLWithPath: "/data/saqlume"), realHome: real, installed: installed))
        XCTAssertFalse(HelperInstallation.isTheAccountsOwn(
            baseDirectory: URL(fileURLWithPath: "/tmp/case"), realHome: real, installed: installed))
        XCTAssertTrue(HelperInstallation.isTheAccountsOwn(
            baseDirectory: HelperInstallation.installedBaseDirectory(realHome: real), realHome: real, installed: nil))
    }

    func testTheBoxesFolderIsWhereTheNoticesAndTheLanguageGo() throws {
        let boxes = try temporaryFolder().appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: boxes, withIntermediateDirectories: true)

        AgentNotices.write(.ru, boxes: boxes)
        XCTAssertEqual(AgentNotices.read(boxes: boxes), .ru)
        XCTAssertTrue(FileManager.default.fileExists(atPath: boxes.appendingPathComponent("agent-language").path))
        XCTAssertEqual(
            LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.trackerFolder).directory,
            boxes.appendingPathComponent(LeaseNoticeBox.trackerFolder, isDirectory: true))
        // Beside a socket in the same folder, the same box as before.
        XCTAssertEqual(
            LeaseNoticeBox(socketURL: boxes.appendingPathComponent("helper.sock")).directory,
            LeaseNoticeBox(boxes: boxes).directory)
    }

    private func temporaryFolder() throws -> URL {
        let folder = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("places-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func write(places: String, data: URL) throws {
        try FileManager.default.createDirectory(
            at: data.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data(places.utf8).write(to: data.appendingPathComponent("places.json"))
    }
}
