#if os(Linux)
import CSaqlumeLinux
import Foundation
import SystemLibC

// macOS names the helper's code calls, given to Linux with the same signature
// and the nearest meaning, so that the code itself does not change. Each says
// what it stands for; where the meaning differs, the caller has its own
// `#if os(Linux)` instead (spawning) or goes through `Libc` (`SIGPIPE`).

// MARK: Types

/// The status the macOS frameworks answer with; on Linux only a carrier for
/// the errors that keep its shape.
public typealias OSStatus = Int32

// MARK: Renames

/// macOS `renamex_np` flags; Linux takes them through `renameat2`.
public let RENAME_EXCL: Int32 = 0x0000_0004
public let RENAME_SWAP: Int32 = 0x0000_0002

/// `renamex_np(from, to, flags)` over `renameat2`; `ENOTSUP` where the file
/// system cannot do it, as macOS says.
public func renamex_np(_ from: UnsafePointer<CChar>, _ to: UnsafePointer<CChar>, _ flags: UInt32) -> Int32 {
    renameatx_np(AT_FDCWD, from, AT_FDCWD, to, flags)
}

/// `renameatx_np` over `renameat2`, with the same flag meanings.
public func renameatx_np(
    _ fromDirectory: Int32, _ from: UnsafePointer<CChar>, _ toDirectory: Int32, _ to: UnsafePointer<CChar>, _ flags: UInt32
) -> Int32 {
    var linux: UInt32 = 0
    if flags & UInt32(RENAME_EXCL) != 0 { linux |= UInt32(RENAME_NOREPLACE_LINUX) }
    if flags & UInt32(RENAME_SWAP) != 0 { linux |= UInt32(RENAME_EXCHANGE_LINUX) }
    return saqlume_renameat2(fromDirectory, from, toDirectory, to, linux)
}

private let RENAME_NOREPLACE_LINUX: Int32 = 1 << 0
private let RENAME_EXCHANGE_LINUX: Int32 = 1 << 1

// MARK: Files

/// macOS `O_SEARCH`: open a folder only to name it to the `*at` calls.
public let O_SEARCH: Int32 = saqlume_o_path()

/// macOS `MAXPATHLEN`.
public let MAXPATHLEN: Int32 = PATH_MAX

/// macOS's "dataless" file flag: Linux has no files whose content lives
/// elsewhere, and its `stat` has no flags, so nothing is ever dataless.
public let SF_DATALESS: UInt32 = 0x4000_0000

extension stat {
    /// macOS `st_flags`: Linux keeps none in `stat`.
    public var st_flags: UInt32 { 0 }
    /// macOS `st_mtimespec`.
    public var st_mtimespec: timespec { st_mtim }
    /// macOS `st_ctimespec`.
    public var st_ctimespec: timespec { st_ctim }
    /// macOS `st_atimespec`.
    public var st_atimespec: timespec { st_atim }
}

/// macOS `_NSGetExecutablePath`: the running executable's path, from `/proc/self/exe`.
/// Asked with too small a buffer it answers -1 and the size it needs, as macOS does.
public func _NSGetExecutablePath(_ buffer: UnsafeMutablePointer<CChar>?, _ size: UnsafeMutablePointer<UInt32>) -> Int32 {
    guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") else { return -1 }
    let bytes = Array(path.utf8CString)
    guard let buffer, Int(size.pointee) >= bytes.count else {
        size.pointee = UInt32(bytes.count)
        return -1
    }
    for (index, byte) in bytes.enumerated() { buffer[index] = byte }
    return 0
}

extension dirent {
    /// macOS `d_namlen`: Linux ends the name with a zero instead.
    public var d_namlen: UInt16 {
        withUnsafeBytes(of: d_name) { UInt16($0.firstIndex(of: 0) ?? $0.count) }
    }
}

/// macOS `fclonefileat`: Linux has no clone of this kind; the caller copies.
public func fclonefileat(_ source: Int32, _ directory: Int32, _ name: UnsafePointer<CChar>, _ flags: UInt32) -> Int32 {
    errno = ENOTSUP
    return -1
}

// MARK: Clocks

/// macOS `clock_gettime_nsec_np`: the clock's reading in nanoseconds.
public func clock_gettime_nsec_np(_ clock: clockid_t) -> UInt64 {
    var time = timespec()
    guard clock_gettime(clock, &time) == 0 else { return 0 }
    return UInt64(time.tv_sec) &* 1_000_000_000 &+ UInt64(time.tv_nsec)
}

// MARK: Sockets

/// Glibc types the socket kinds as an enum; macOS code passes them as `Int32`,
/// and so does musl.
#if canImport(Glibc)
public let SOCK_STREAM = Int32(SystemLibC.SOCK_STREAM.rawValue)
public let SOCK_DGRAM = Int32(SystemLibC.SOCK_DGRAM.rawValue)
#else
public let SOCK_STREAM = SystemLibC.SOCK_STREAM
public let SOCK_DGRAM = SystemLibC.SOCK_DGRAM
#endif

public let SHUT_RD = Int32(SystemLibC.SHUT_RD)
public let SHUT_WR = Int32(SystemLibC.SHUT_WR)
public let SHUT_RDWR = Int32(SystemLibC.SHUT_RDWR)

/// Glibc gives the interface flags as `Int`; macOS code masks them as `Int32`.
public let IFF_UP = Int32(SystemLibC.IFF_UP)
public let IFF_LOOPBACK = Int32(SystemLibC.IFF_LOOPBACK)

/// Glibc gives the message flags as an enum; macOS code passes them as `Int32`.
public let MSG_PEEK = Int32(SystemLibC.MSG_PEEK)
public let MSG_DONTWAIT = Int32(SystemLibC.MSG_DONTWAIT)

extension sockaddr_in {
    /// macOS `sin_len`: Linux addresses carry no length; writes are dropped.
    public var sin_len: UInt8 {
        get { UInt8(MemoryLayout<sockaddr_in>.size) }
        set {}
    }
}

extension sockaddr_un {
    /// macOS `sun_len`: Linux addresses carry no length; writes are dropped.
    public var sun_len: UInt8 {
        get { UInt8(MemoryLayout<sockaddr_un>.size) }
        set {}
    }
}

// MARK: Randomness

/// Security's default generator, as the code asks it for identifiers.
public let kSecRandomDefault = 0
public let errSecSuccess: OSStatus = 0

/// Security's `SecRandomCopyBytes` over the kernel's `getrandom`, the source
/// the system's own generators draw from: blocks only until the pool is first
/// seeded at boot, then never.
public func SecRandomCopyBytes(_ generator: Int, _ count: Int, _ bytes: UnsafeMutableRawPointer) -> OSStatus {
    var filled = 0
    while filled < count {
        let got = saqlume_getrandom(bytes + filled, UInt(count - filled))
        if got < 0 {
            if errno == EINTR { continue }
            return -1
        }
        filled += got
    }
    return errSecSuccess
}

// MARK: JSON numbers

/// CoreFoundation's type check, as the code uses it: is this `NSNumber` a
/// JSON `true`/`false`? `JSONSerialization` on Linux hands those out as
/// instances of its own boolean subclass of `NSNumber`, as CoreFoundation's
/// `kCFBooleanTrue` is on macOS.
public func CFGetTypeID(_ number: NSNumber) -> UInt {
    type(of: number) == booleanNumberClass ? cfBooleanTypeID : cfNumberTypeID
}

public func CFBooleanGetTypeID() -> UInt { cfBooleanTypeID }

/// Whether the number was a fraction in the JSON it came from.
public func CFNumberIsFloatType(_ number: NSNumber) -> Bool {
    let type = String(cString: number.objCType)
    return type == "d" || type == "f"
}

private let booleanNumberClass: AnyClass = type(of: NSNumber(value: true))
private let cfBooleanTypeID: UInt = 21
private let cfNumberTypeID: UInt = 22

// MARK: Reading a file handle

extension FileHandle {
    /// Foundation's `bytes` on macOS: the handle's bytes as they come, to its
    /// end. Read on a thread of its own, a block at a time; a failed read
    /// ends the sequence with the error.
    public var bytes: AsyncThrowingStream<UInt8, any Error> {
        let descriptor = fileDescriptor
        return AsyncThrowingStream { continuation in
            let reader = Thread {
                var block = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let count = Libc.read(descriptor, &block, block.count)
                    if count > 0 {
                        for byte in block.prefix(count) { continuation.yield(byte) }
                    } else if count == 0 {
                        continuation.finish()
                        return
                    } else if Libc.errno != EINTR {
                        continuation.finish(throwing: POSIXError(POSIXErrorCode(rawValue: Libc.errno) ?? .EIO))
                        return
                    }
                }
            }
            reader.start()
        }
    }
}

// MARK: Spawning

// macOS declares `posix_spawn_file_actions_t` and `posix_spawnattr_t` as
// opaque pointers, and the code keeps them in optionals; glibc's are
// structures. These take the optional and work on the structure inside it,
// so the declarations stay as they are. `POSIX_SPAWN_CLOEXEC_DEFAULT` and
// `posix_spawn_file_actions_addinherit_np` have no glibc counterpart: their
// callers close what the child must not get with
// `posix_spawn_file_actions_addclosefrom_np` under `#if os(Linux)`.

public func posix_spawn_file_actions_init(_ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>) -> Int32 {
    var made = posix_spawn_file_actions_t()
    let result = SystemLibC.posix_spawn_file_actions_init(&made)
    actions.pointee = made
    return result
}

public func posix_spawn_file_actions_destroy(_ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>) -> Int32 {
    guard var held = actions.pointee else { return EINVAL }
    let result = SystemLibC.posix_spawn_file_actions_destroy(&held)
    actions.pointee = nil
    return result
}

private func change(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>,
    _ body: (UnsafeMutablePointer<posix_spawn_file_actions_t>) -> Int32
) -> Int32 {
    guard var held = actions.pointee else { return EINVAL }
    let result = body(&held)
    actions.pointee = held
    return result
}

public func posix_spawn_file_actions_addopen(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ descriptor: Int32,
    _ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t
) -> Int32 {
    change(actions) { SystemLibC.posix_spawn_file_actions_addopen($0, descriptor, path, flags, mode) }
}

public func posix_spawn_file_actions_adddup2(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ descriptor: Int32, _ target: Int32
) -> Int32 {
    change(actions) { SystemLibC.posix_spawn_file_actions_adddup2($0, descriptor, target) }
}

public func posix_spawn_file_actions_addclose(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ descriptor: Int32
) -> Int32 {
    change(actions) { SystemLibC.posix_spawn_file_actions_addclose($0, descriptor) }
}

public func posix_spawn_file_actions_addchdir_np(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ path: UnsafePointer<CChar>
) -> Int32 {
    change(actions) { SystemLibC.posix_spawn_file_actions_addchdir_np($0, path) }
}

/// Keep every descriptor from `lowest` up from the child: Linux's way to
/// give it only what was named, where macOS sets
/// `POSIX_SPAWN_CLOEXEC_DEFAULT`.
///
/// Not an action of the child's: musl has no `addclosefrom_np`, and glibc
/// only from 2.34. This process marks those descriptors close-on-exec at
/// once, so `exec` drops them; what the child is to get it gets through
/// `adddup2`, which clears the mark on the child's copy. A descriptor
/// another thread opens without `O_CLOEXEC` between this call and the spawn
/// still slips through: the window is that short (task 109).
public func posix_spawn_file_actions_addclosefrom_np(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ lowest: Int32
) -> Int32 {
    guard actions.pointee != nil else { return EINVAL }
    return saqlume_cloexec_from(lowest) == 0 ? 0 : errno
}

/// macOS: give the child this descriptor even though it is close-on-exec.
/// POSIX says the same of `dup2` onto itself, and glibc (2.29 on) does it.
public func posix_spawn_file_actions_addinherit_np(
    _ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>, _ descriptor: Int32
) -> Int32 {
    posix_spawn_file_actions_adddup2(actions, descriptor, descriptor)
}

/// macOS: the child gets only the descriptors named. Linux has no such flag:
/// it is 0 here, and every caller closes the rest itself with
/// `posix_spawn_file_actions_addclosefrom_np` under `#if os(Linux)`.
public let POSIX_SPAWN_CLOEXEC_DEFAULT: Int32 = 0

public func posix_spawnattr_init(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>) -> Int32 {
    var made = posix_spawnattr_t()
    let result = SystemLibC.posix_spawnattr_init(&made)
    attributes.pointee = made
    return result
}

public func posix_spawnattr_destroy(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>) -> Int32 {
    guard var held = attributes.pointee else { return EINVAL }
    let result = SystemLibC.posix_spawnattr_destroy(&held)
    attributes.pointee = nil
    return result
}

private func change(
    _ attributes: UnsafeMutablePointer<posix_spawnattr_t?>,
    _ body: (UnsafeMutablePointer<posix_spawnattr_t>) -> Int32
) -> Int32 {
    guard var held = attributes.pointee else { return EINVAL }
    let result = body(&held)
    attributes.pointee = held
    return result
}

public func posix_spawnattr_setflags(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ flags: Int16) -> Int32 {
    change(attributes) { SystemLibC.posix_spawnattr_setflags($0, flags) }
}

public func posix_spawnattr_setsigmask(
    _ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ mask: UnsafePointer<sigset_t>
) -> Int32 {
    change(attributes) { SystemLibC.posix_spawnattr_setsigmask($0, mask) }
}

public func posix_spawnattr_setsigdefault(
    _ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ signals: UnsafePointer<sigset_t>
) -> Int32 {
    change(attributes) { SystemLibC.posix_spawnattr_setsigdefault($0, signals) }
}

public func posix_spawnattr_setpgroup(_ attributes: UnsafeMutablePointer<posix_spawnattr_t?>, _ group: pid_t) -> Int32 {
    change(attributes) { SystemLibC.posix_spawnattr_setpgroup($0, group) }
}

public func posix_spawn(
    _ pid: UnsafeMutablePointer<pid_t>?, _ path: UnsafePointer<CChar>,
    _ actions: UnsafePointer<posix_spawn_file_actions_t?>?, _ attributes: UnsafePointer<posix_spawnattr_t?>?,
    _ argv: UnsafePointer<UnsafeMutablePointer<CChar>?>, _ envp: UnsafePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var heldActions = actions?.pointee
    var heldAttributes = attributes?.pointee
    return withOptionalPointer(&heldActions) { actionsPointer in
        withOptionalPointer(&heldAttributes) { attributesPointer in
            SystemLibC.posix_spawn(pid, path, actionsPointer, attributesPointer, argv, envp)
        }
    }
}

public func posix_spawnp(
    _ pid: UnsafeMutablePointer<pid_t>?, _ file: UnsafePointer<CChar>,
    _ actions: UnsafePointer<posix_spawn_file_actions_t?>?, _ attributes: UnsafePointer<posix_spawnattr_t?>?,
    _ argv: UnsafePointer<UnsafeMutablePointer<CChar>?>, _ envp: UnsafePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var heldActions = actions?.pointee
    var heldAttributes = attributes?.pointee
    return withOptionalPointer(&heldActions) { actionsPointer in
        withOptionalPointer(&heldAttributes) { attributesPointer in
            SystemLibC.posix_spawnp(pid, file, actionsPointer, attributesPointer, argv, envp)
        }
    }
}

private func withOptionalPointer<Value, Result>(
    _ value: inout Value?, _ body: (UnsafePointer<Value>?) -> Result
) -> Result {
    guard var held = value else { return body(nil) }
    return withUnsafePointer(to: &held) { body($0) }
}
#endif
