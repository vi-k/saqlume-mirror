import Foundation
import XCTest
@testable import SaqlumeCore

/// The hands of `saqlume-helper uninstall` (task 110, design §4) in a
/// temporary home: the Trash, and the removal without a helper.
final class HelperUninstallTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("uninst-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - The Trash

    func testAFolderGoesToTheTrashWithItsInfoAndAFreeName() throws {
        var trash = FreedesktopTrash(dataHome: root.appendingPathComponent("share"))
        trash.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        for _ in 0..<2 {
            let folder = root.appendingPathComponent("my data/saqlume")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("settings.json"))
            try trash.move(folder)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        }

        let files = trash.root.appendingPathComponent("files")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.path).sorted(), ["saqlume", "saqlume.2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.appendingPathComponent("saqlume/settings.json").path))
        let info = try String(
            contentsOf: trash.root.appendingPathComponent("info/saqlume.2.trashinfo"), encoding: .utf8)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        XCTAssertEqual(info, """
            [Trash Info]
            Path=\(root.path)/my%20data/saqlume
            DeletionDate=\(formatter.string(from: Date(timeIntervalSince1970: 1_800_000_000)))

            """)
    }

    func testAFolderOnAnotherFileSystemIsRefused() throws {
        let data = root.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        var trash = FreedesktopTrash(dataHome: root)
        trash.deviceOf = { path in path.hasPrefix(data.path) ? 2 : 1 }

        XCTAssertThrowsError(try trash.check([data, root.appendingPathComponent("missing")])) { error in
            XCTAssertEqual(error as? HelperInstaller.UninstallFailure, .trashElsewhere(path: data.path))
        }
        trash.deviceOf = { _ in 1 }
        XCTAssertNoThrow(try trash.check([data]))
    }

    // MARK: - Without a helper

    /// The hooks of every agent and Codex's server come off, the owner's
    /// lines stay, the channel is written off and the token removed.
    func testTheCommandRemovesTheIntegrationsItselfAndLeavesTheOwnersLines() throws {
        let (hands, places, keychain) = try arrange(store: .open)

        XCTAssertEqual(try hands.removeWithoutHelper(places: places), IntegrationsLeft())

        let codex = try String(contentsOf: root.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertFalse(codex.contains("mcp_servers.saqlume"), codex)
        XCTAssertTrue(codex.contains("[mcp_servers.other]\ncommand = \"/usr/bin/other\""), codex)
        XCTAssertEqual(keychain.stored(), [])
        XCTAssertFalse(try Settings.kept(in: places.data).telegramEnabled)
    }

    /// Off in the settings file and in the one from before it, whichever of
    /// them is there: an installation on the same data starts no bot.
    func testTelegramIsOffInWhicheverFilesAreThere() throws {
        let (hands, places, _) = try arrange(store: .unavailable, telegram: false)
        let settings = places.data.appendingPathComponent("settings.conf")
        try Data("app.theme = \"dark\"\ntelegram.on = true\n".utf8).write(to: settings)

        XCTAssertEqual(try hands.removeWithoutHelper(places: places).telegram, "unavailable")

        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "app.theme = \"dark\"\n")
        try FileManager.default.removeItem(at: places.data.appendingPathComponent("settings.json"))
        try Data("telegram.on = true\n".utf8).write(to: settings)
        XCTAssertEqual(try hands.removeWithoutHelper(places: places).telegram, "unavailable")
        XCTAssertEqual(try hands.removeWithoutHelper(places: places), IntegrationsLeft())
    }

    func testALockedStoreLeavesNoHookAndSaysATokenMayBeLeft() throws {
        let (hands, places, keychain) = try arrange(store: .locked)

        XCTAssertEqual(try hands.removeWithoutHelper(places: places).telegram, "locked")

        let codex = try String(contentsOf: root.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertFalse(codex.contains("mcp_servers.saqlume"))
        XCTAssertEqual(keychain.stored().count, 1, "the token stays where nothing could reach it")
    }

    func testNoStoreIsSaidOnlyWhenTheChannelWasOn() throws {
        let (on, onPlaces, _) = try arrange(store: .unavailable, telegram: true)
        XCTAssertEqual(try on.removeWithoutHelper(places: onPlaces).telegram, "unavailable")
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let (off, offPlaces, _) = try arrange(store: .unavailable, telegram: false)
        XCTAssertNil(try off.removeWithoutHelper(places: offPlaces).telegram)
    }

    /// The token is the installation's, under the name its helper kept it:
    /// the command run from an unpacked copy names that one (task 110,
    /// review round 1), not a store of its own.
    func testTheTokensStoreIsTheInstallationsWhereverTheCommandRuns() {
        let places = HelperPlaces(
            data: root.appendingPathComponent("elsewhere/saqlume"), logs: root, socketFolder: root, boxes: root,
            cache: nil, isInstalled: true)

        XCTAssertEqual(
            LiveUninstallHands(trashBin: FreedesktopTrash(dataHome: root)).credentials(places).service,
            TelegramKeychainService.installed)
    }

    // MARK: -

    private func arrange(
        store: FakeKeychain.State, telegram: Bool = true
    ) throws -> (LiveUninstallHands, HelperPlaces, FakeKeychain) {
        let places = HelperPlaces.fromEnvironment(
            ["XDG_DATA_HOME": root.appendingPathComponent("share").path,
             "XDG_RUNTIME_DIR": root.appendingPathComponent("run").path],
            home: root, uid: 1000)
        try FileManager.default.createDirectory(at: places.data, withIntermediateDirectories: true)
        let settings = Settings(sleepMode: .off, monitoringEnabled: true, telegramEnabled: telegram)
        try JSONEncoder().encode(settings).write(to: places.data.appendingPathComponent("settings.json"))
        let codex = root.appendingPathComponent(".codex/config.toml")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mcp = places.binURL.appendingPathComponent("saqlume-mcp").path
        try Data("""
            [mcp_servers.other]
            command = "/usr/bin/other"

            [mcp_servers.saqlume]
            command = "\(mcp)"
            tool_timeout_sec = 180

            """.utf8).write(to: codex)
        let keychain = FakeKeychain(state: store)
        try keychain.set(KeychainItem(
            service: "case", account: "telegram.bot-token.v1", value: Data("1234567890:TRIAL_not_a_real_token_000000000".utf8),
            accessibility: .afterFirstUnlockThisDeviceOnly, synchronizable: false))
        var hands = LiveUninstallHands(trashBin: FreedesktopTrash(dataHome: root))
        hands.home = root
        hands.credentials = { _ in KeychainStore(client: keychain, service: "case") }
        return (hands, places, keychain)
    }
}

/// A secret store that is open, locked or not there.
private final class FakeKeychain: KeychainAccessing, @unchecked Sendable {
    enum State { case open, locked, unavailable }
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    var state: State

    init(state: State) { self.state = state }

    func stored() -> [String] { lock.withLock { items.keys.sorted() } }

    func set(_ item: KeychainItem) throws {
        lock.withLock { items[item.account] = item.value }
    }

    func data(service _: String, account: String) throws -> Data? {
        try refuse()
        return lock.withLock { items[account] }
    }

    func remove(service _: String, account: String) throws {
        try refuse()
        _ = lock.withLock { items.removeValue(forKey: account) }
    }

    func checkWritable() throws { try refuse() }

    private func refuse() throws {
        switch state {
        case .open: return
        case .locked: throw KeychainStoreError.locked
        case .unavailable: throw KeychainStoreError.unavailable
        }
    }
}
