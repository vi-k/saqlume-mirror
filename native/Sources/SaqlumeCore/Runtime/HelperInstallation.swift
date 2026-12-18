import Foundation

/// Which installation this process is: the one the account has, or a copy of it
/// running beside the real one.
///
/// Saqlume starts copies of itself constantly. `HelperExecutableTests` raises a
/// real helper, the Dart lifecycle cases raise another, and `verify_bundle.sh`
/// raises the one out of a freshly built bundle to see whether it lives at all.
/// Each gets a temporary home, and with it its own database, socket, settings and
/// keychain item. What none of them can be given is its own kernel: the closed-lid
/// hold is a single machine-wide flag with no owner and no reference count, so a
/// copy that puts it down puts down the account's hold.
///
/// On 2026-09-09 that is what happened. A `swift test` run under a closed lid
/// started a helper, the helper cleared the flag on the way up, and the kernel
/// latched `Clamshell Sleep` a millisecond later — a latch that raising the flag
/// again does not undo. See
/// `docs/records/2026-09-09-lid-hold-cleared-by-own-tests-report.md`.
///
/// Told apart by the home rather than by a flag on purpose. The harnesses redirect
/// `CFFIXED_USER_HOME` and `getpwuid` does not follow, so the answer is true by
/// construction; a flag would have to be remembered by every caller written after
/// this one, and the caller who forgets is the one who reproduces the bug.
enum HelperInstallation {
    /// Where the account's own helper keeps its data.
    static func installedBaseDirectory(realHome: URL = realHomeDirectory()) -> URL {
        #if os(Linux)
        realHome
            .appendingPathComponent(".local/share", isDirectory: true)
            .appendingPathComponent(HelperPlaces.linuxFolderName, isDirectory: true)
        #else
        realHome
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent("Saqlume", isDirectory: true)
        #endif
    }

    /// Whether a helper working out of `baseDirectory` is the account's own — the
    /// only one allowed to touch state that belongs to the machine rather than to
    /// an installation.
    ///
    /// On Linux an installed copy is the account's own too, wherever
    /// `$XDG_DATA_HOME` put it when it was installed (task 110).
    static func isTheAccountsOwn(
        baseDirectory: URL,
        realHome: URL = realHomeDirectory(),
        installed: HelperPlaces? = installedPlaces()
    ) -> Bool {
        if let installed, canonical(baseDirectory) == canonical(installed.data) { return true }
        return canonical(baseDirectory) == canonical(installedBaseDirectory(realHome: realHome))
    }

    /// This process's places when it is an installed copy; nil otherwise and
    /// on macOS.
    static func installedPlaces() -> HelperPlaces? {
        #if os(Linux)
        HelperPlaces.current.isInstalled ? HelperPlaces.current : nil
        #else
        nil
        #endif
    }

    /// The home the account has, not the home the process was told about.
    ///
    /// `NSHomeDirectory()` honours `CFFIXED_USER_HOME`, which is precisely what the
    /// suites redirect — asking it would let a test answer the question the test is
    /// being asked.
    static func realHomeDirectory() -> URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// `/tmp` is a symlink to `/private/tmp`, and `mktemp` hands back either form,
    /// so two names for one directory have to become one string before they are
    /// compared.
    static func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath()
            .standardizedFileURL.path
    }
}
