import Foundation
import XCTest
@testable import SaqlumeCore

/// Both suites start a real helper with `CFFIXED_USER_HOME` pointed at a temporary
/// home. That moves the database, the socket and the logs — but not the keychain,
/// which belongs to the user and knows nothing about a redirected home. So a test
/// helper asked macOS for the owner's real Telegram token, and every relink of an
/// ad-hoc signed binary made that a password prompt.
final class TelegramKeychainServiceTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/owner", isDirectory: true)

    func testTheInstalledDirectoryKeepsTheInstalledService() {
        XCTAssertEqual(
            TelegramKeychainService.name(baseDirectory: installed, realHomeDirectory: home),
            TelegramKeychainService.installed
        )
    }

    /// The safety property that matters most here. If a cosmetic difference in how
    /// the path is spelled produced a different name, the owner's token would be
    /// orphaned and Telegram would go quiet with nothing to show for it.
    func testTheInstalledDirectorySpelledDifferentlyIsStillTheInstalledOne() {
        let (support, name) = (Self.support, Self.folder)
        let spellings = [
            "/Users/owner/\(support)/\(name)/",
            "/Users/owner/\(support)/./\(name)",
            "/Users/owner/\(support)/\(name)/logs/..",
            "/Users/owner/Downloads/../\(support)/\(name)",
        ]

        for spelling in spellings {
            XCTAssertEqual(
                TelegramKeychainService.name(
                    baseDirectory: URL(fileURLWithPath: spelling),
                    realHomeDirectory: home
                ),
                TelegramKeychainService.installed,
                spelling
            )
        }
    }

    func testAnInstallationSomewhereElseCannotNameTheInstalledService() {
        let elsewhere = URL(fileURLWithPath: testTemporaryRoot + "/saqlume-test-1", isDirectory: true)

        let name = TelegramKeychainService.name(
            baseDirectory: elsewhere,
            realHomeDirectory: home
        )

        XCTAssertNotEqual(name, TelegramKeychainService.installed)
        // No item is stored under it, so the lookup ends in "not found" rather than
        // in a prompt — which is the whole point.
        XCTAssertTrue(name.hasPrefix(TelegramKeychainService.installed + "."), name)
    }

    func testTheSameDirectoryAlwaysNamesTheSameServiceAndADifferentOneDoesNot() {
        let first = URL(fileURLWithPath: testTemporaryRoot + "/saqlume-test-1", isDirectory: true)
        let second = URL(fileURLWithPath: testTemporaryRoot + "/saqlume-test-2", isDirectory: true)

        let name = { (url: URL) in
            TelegramKeychainService.name(baseDirectory: url, realHomeDirectory: self.home)
        }

        // Stable, so a helper that stores a token can read it back within a run.
        XCTAssertEqual(name(first), name(first))
        XCTAssertNotEqual(name(first), name(second))
    }

    /// A home that merely starts with the same characters is a different home.
    func testANeighbouringHomeIsNotTheOwnersHome() {
        let neighbour = URL(
            fileURLWithPath: "/Users/owner2/\(Self.support)/\(Self.folder)",
            isDirectory: true
        )

        XCTAssertNotEqual(
            TelegramKeychainService.name(baseDirectory: neighbour, realHomeDirectory: home),
            TelegramKeychainService.installed
        )
    }

    func testTheRealHomeIsReadFromTheAccountRatherThanTheEnvironment() throws {
        // CFFIXED_USER_HOME is exactly what the suites redirect, so a real home read
        // through it would answer the test's question with the test's own answer.
        let real = TelegramKeychainService.realHomeDirectory()

        XCTAssertTrue(real.path.hasPrefix("/"), real.path)
        XCTAssertFalse(real.path.hasPrefix(FileManager.default.temporaryDirectory.path), real.path)
    }

    /// The resolver is only half of it. This holds the wiring: the helper that runs
    /// in production must still name the service the owner's token is stored under,
    /// and the same helper started on a temporary home must not.
    func testTheDaemonNamesItsSecretsAfterTheInstallationItActuallyIs() {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-\(UUID().uuidString)", isDirectory: true)
        // `~/Library/Application Support/Saqlume` on macOS,
        // `~/.local/share/saqlume` on Linux (task 110).
        let real = HelperInstallation.installedBaseDirectory()

        XCTAssertEqual(
            LiveHelperDaemon.installedCredentialStore(baseDirectory: real).service,
            TelegramKeychainService.installed
        )
        XCTAssertNotEqual(
            LiveHelperDaemon.installedCredentialStore(baseDirectory: temporary).service,
            TelegramKeychainService.installed
        )
    }

    /// `~/Library/Application Support/Saqlume` on macOS,
    /// `~/.local/share/saqlume` on Linux (task 110).
    private var installed: URL {
        HelperInstallation.installedBaseDirectory(realHome: home)
    }

    #if os(Linux)
    private static let (support, folder) = (".local/share", "saqlume")
    #else
    private static let (support, folder) = ("Library/Application Support", "Saqlume")
    #endif
}
