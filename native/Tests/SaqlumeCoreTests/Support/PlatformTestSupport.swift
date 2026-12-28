import Foundation
import SaqlumeCore

/// What the tests need of the system that has another name on Linux.

/// A file's access and modification times, for `futimens`.
func accessAndModificationTimes(_ info: stat) -> [timespec] {
    #if os(macOS)
    [info.st_atimespec, info.st_mtimespec]
    #else
    [info.st_atim, info.st_mtim]
    #endif
}

#if !canImport(ObjectiveC)
/// Without Objective-C nothing is autoreleased: the body is the scope.
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    try body()
}
#endif

/// A test's socket, kept from `SIGPIPE` the way the helper keeps its own:
/// `SO_NOSIGPIPE` on macOS; Linux's sockets have no such option, and the
/// test process ignores the signal as a whole, as the helper's main does.
func keepTestSocketFromSigPipe(_ descriptor: Int32) {
    Libc.keepFromSigPipe(descriptor)
    #if !os(macOS)
    ignoreSIGPIPEInThisProcess()
    #endif
}

/// Make writes into this pipe answer `EPIPE` rather than end the test run when
/// its reader is gone: `F_SETNOSIGPIPE` on macOS. Linux has no such option for
/// a pipe, so the test process ignores `SIGPIPE` as a whole, as the helper does.
@discardableResult
func keepPipeFromSigPipe(_ descriptor: Int32) -> Int32 {
    #if os(macOS)
    fcntl(descriptor, F_SETNOSIGPIPE, 1)
    #else
    ignoreSIGPIPEInThisProcess()
    return 0
    #endif
}

/// Where the tests lay their folders: the real name of the temporary
/// folder, the one a resolved path comes back as. macOS's `/tmp` is a link
/// to `/private/tmp`; Linux's is the folder itself.
#if os(macOS)
let testTemporaryRoot = "/private/tmp"
#else
let testTemporaryRoot = "/tmp"
#endif

/// A name for a case's folder in [testTemporaryRoot] that says whose it is:
/// `scripts/reap_test_helpers.sh` of a run beside this one takes away the
/// folders of runs that are gone, and leaves this process's alone.
func testHomeName() -> String {
    "sq-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(6).lowercased())"
}

/// Where SwiftPM put the package's built programs (`saqlume-run`,
/// `saqlume-hook`): beside the test bundle on macOS; on Linux the tests are a
/// program of their own in that folder, and `Bundle(for:)` names another.
var testProductsDirectory: URL {
    #if os(macOS)
    Bundle(for: PlatformTestSupportAnchor.self).bundleURL.deletingLastPathComponent()
    #else
    URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
    #endif
}

private final class PlatformTestSupportAnchor {}

/// Where the built programs keep their data under `home`: what
/// `FileManager` answers for the application support folder there.
func testApplicationSupport(in home: URL) -> URL {
    #if os(macOS)
    home.appendingPathComponent("Library/Application Support", isDirectory: true)
    #else
    home.appendingPathComponent(".local/share", isDirectory: true)
    #endif
}

/// Where the built programs look for the helper's socket under `home`
/// (`HelperPlaces`): in the data on macOS, in `$XDG_RUNTIME_DIR/saqlume` on
/// Linux, which `pointHome` puts under `home` too.
func testSocketFolder(in home: URL) -> URL {
    #if os(macOS)
    testApplicationSupport(in: home).appendingPathComponent("Saqlume/run", isDirectory: true)
    #else
    home.appendingPathComponent(".run/saqlume", isDirectory: true)
    #endif
}

/// Points a child's home at `home`: `CFFIXED_USER_HOME` on macOS, which
/// Foundation reads there; on Linux the home and every XDG folder under it,
/// the runtime one and the state one too, so that no child of a case talks
/// to the owner's helper or writes into the owner's journal.
func pointHome(of environment: inout [String: String], at home: URL) {
    #if os(macOS)
    environment["CFFIXED_USER_HOME"] = home.path
    #else
    environment["HOME"] = home.path
    environment["XDG_DATA_HOME"] = testApplicationSupport(in: home).path
    environment["XDG_CACHE_HOME"] = home.appendingPathComponent(".cache").path
    environment["XDG_CONFIG_HOME"] = home.appendingPathComponent(".config").path
    environment["XDG_STATE_HOME"] = home.appendingPathComponent(".local/state").path
    environment["XDG_RUNTIME_DIR"] = home.appendingPathComponent(".run").path
    #endif
}

/// Lets the clock file times are stamped by move on: Linux stamps them with
/// a coarse clock whose tick is a few milliseconds, and a file written in
/// the tick a watch starts in counts as written after the start. macOS
/// stamps them finely.
func waitForTheFileClockToTick() {
    #if !os(macOS)
    Thread.sleep(forTimeInterval: 0.02)
    #endif
}

/// `count` copies of an ASCII byte as a string, made in one go. Fedora's
/// Swift ships a standard library with its invariant checks on, and there
/// `String(repeating:count:)` checks the whole string after every character
/// it appends: a megabyte took minutes, and a case waiting three seconds
/// for it failed. The official toolchains have no such checks.
func asciiRepeating(_ character: Character, count: Int) -> String {
    String(decoding: [UInt8](repeating: character.asciiValue!, count: count), as: UTF8.self)
}
