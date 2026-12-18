#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Which keychain service an installation's Telegram secrets belong to.
///
/// Secrets belong to the installation whose data directory this is. That sounds
/// like a truism until a test says otherwise: both suites start a real helper with
/// `CFFIXED_USER_HOME` pointed at a temporary home, which moves the database, the
/// socket and the logs — but not the keychain, which belongs to the user and knows
/// nothing about a redirected home. A test helper therefore asked macOS for the
/// owner's real Telegram token, and because an ad-hoc signed binary is a stranger
/// to that item's access list after every relink, macOS asked the owner for his
/// password to let a test read his token.
///
/// Deriving the name from the directory closes that without a switch anyone can
/// forget to set. A harness that redirects the home gets a name no item is stored
/// under, so the lookup ends in "not found" instead of a prompt, and a harness
/// written next year gets it without knowing this file exists.
enum TelegramKeychainService {
    /// The name the owner's token is already stored under. Nothing may change it:
    /// a rename would orphan the item and Telegram would go quiet with nothing on
    /// screen to say why.
    static let installed = "app.saqlume.telegram"

    /// [installed] is the installation the helper of [baseDirectory] is, when
    /// the asking process is not it: `saqlume-helper uninstall` run from an
    /// unpacked copy names the store of the installation it removes (task 110).
    static func name(
        baseDirectory: URL,
        realHomeDirectory: URL,
        installed places: HelperPlaces? = HelperInstallation.installedPlaces()
    ) -> String {
        guard !HelperInstallation.isTheAccountsOwn(
            baseDirectory: baseDirectory,
            realHome: realHomeDirectory,
            installed: places
        ) else { return installed }
        let base = HelperInstallation.canonical(baseDirectory)
        // Derived rather than fixed so a helper that stores a token can read it back
        // within its own run, and two harnesses running at once cannot collide.
        let digest = SHA256.hash(data: Data(base.utf8)).prefix(8)
        return installed + ".sandbox." + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The home the account has, not the home the process was told about. One
    /// answer for one question: `HelperInstallation` owns it, and the lid hold
    /// asks the same thing of the same place.
    static func realHomeDirectory() -> URL {
        HelperInstallation.realHomeDirectory()
    }
}
