import Foundation
import XCTest
@testable import SaqlumeCore

/// Which helper may touch the one thing an installation cannot have a copy of:
/// the machine-wide closed-lid flag. See
/// `docs/records/2026-09-09-lid-hold-cleared-by-own-tests-report.md`.
final class HelperInstallationTests: XCTestCase {
    private let realHome = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    func testTheInstalledDirectoryIsTheAccountsOwn() {
        #if os(Linux)
        let installed = "/Users/someone/.local/share/saqlume"
        #else
        let installed = "/Users/someone/Library/Application Support/Saqlume"
        #endif
        XCTAssertTrue(HelperInstallation.isTheAccountsOwn(
            baseDirectory: URL(fileURLWithPath: installed),
            realHome: realHome,
            installed: nil
        ))
    }

    /// How `verify_bundle.sh` starts the helper it is checking, and how both
    /// suites start theirs.
    func testAHelperOnATemporaryHomeIsNotTheAccountsOwn() {
        XCTAssertFalse(HelperInstallation.isTheAccountsOwn(
            baseDirectory: URL(
                fileURLWithPath:
                    testTemporaryRoot + "/sq-verify-a1b2c3/Library/Application Support/Saqlume"),
            realHome: realHome
        ))
    }

    /// Near is not the same as the same: only the one directory answers yes.
    func testANeighbourInsideTheRealHomeIsNotTheAccountsOwn() {
        XCTAssertFalse(HelperInstallation.isTheAccountsOwn(
            baseDirectory: URL(
                fileURLWithPath: "/Users/someone/Library/Application Support/Saqlume Copy"),
            realHome: realHome
        ))
    }

    /// `/tmp` is a symlink to `/private/tmp` and `mktemp` hands back either, so
    /// two names for one directory must not read as two directories.
    func testOnePlaceReachedByTwoNamesIsStillTheAccountsOwn() throws {
        let root = try makeTemporaryDirectory()
        let real = root.appendingPathComponent("home", isDirectory: true)
        let installed = HelperInstallation.installedBaseDirectory(realHome: real)
        try FileManager.default.createDirectory(
            at: installed, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertTrue(HelperInstallation.isTheAccountsOwn(
            baseDirectory: HelperInstallation.installedBaseDirectory(realHome: link),
            realHome: real
        ))
    }

    /// The keychain has been asking this same question since 2026-09-01, and it
    /// has to keep getting the same answer: the name the owner's token is stored
    /// under is the one that must never change.
    func testTheKeychainNameAgreesWithThisAnswer() {
        let installed = HelperInstallation.installedBaseDirectory(realHome: realHome)
        let elsewhere = URL(fileURLWithPath: testTemporaryRoot + "/sq-1/Library/Application Support/Saqlume")

        XCTAssertEqual(
            TelegramKeychainService.name(
                baseDirectory: installed, realHomeDirectory: realHome),
            TelegramKeychainService.installed
        )
        XCTAssertNotEqual(
            TelegramKeychainService.name(
                baseDirectory: elsewhere, realHomeDirectory: realHome),
            TelegramKeychainService.installed
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-installation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
