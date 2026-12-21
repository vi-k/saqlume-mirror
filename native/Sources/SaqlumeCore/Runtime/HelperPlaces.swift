#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Where Saqlume's programs keep what they keep (task 110): the data, the
/// journal, the helper's socket, the notices left for the bridge and the
/// caches. Every program asks here, so that the helper, the bridge, the MCP
/// server and `saqlume-run` agree on one socket whatever the environment of
/// whoever started them.
///
/// On macOS everything is under one folder, `~/Library/Application
/// Support/Saqlume`, as it always was. On Linux the folders are the XDG ones:
/// data in `$XDG_DATA_HOME/saqlume`, the journal in `$XDG_STATE_HOME/saqlume`,
/// the socket in `$XDG_RUNTIME_DIR/saqlume`, caches in
/// `$XDG_CACHE_HOME/saqlume`. An installed copy (`saqlume-helper install`)
/// lies in `<data>/bin` beside `places.json`, which names the others as the
/// installation found them: it reads them there and asks no environment, so
/// an agent started from `tmux`, `cron` or a stranger's shell still finds the
/// socket.
public struct HelperPlaces: Equatable, Sendable {
    /// The database, the settings and everything the helper keeps.
    public let data: URL
    /// The helper's diagnostic journal.
    public let logs: URL
    /// The folder of the socket and its lock.
    public let socketFolder: URL
    /// The notices the helper leaves for the bridge and the language they
    /// are in (`LeaseNoticeBox`, `AgentNotices`). Beside the socket on macOS;
    /// on Linux in the data, as `$XDG_RUNTIME_DIR` is emptied when the
    /// session ends and the tracker's notices carry the owner's word.
    public let boxes: URL
    /// The caches; nil where the helper keeps them as it always did
    /// (`LiveHelperDaemon.trackerSnapshotCache`).
    public let cache: URL?
    /// Whether these were read off an installed copy's `places.json`.
    public let isInstalled: Bool
    /// The window's program on Linux, as the window named it installing the
    /// helper (`install --window`, task 111): the helper lets the owner's
    /// commands through from that program alone (`passesOwnersLocks`). Nil
    /// on macOS, where the helper finds the app around itself, and on Linux
    /// before the window installed it.
    public let window: String?

    public static let socketName = "helper.sock"
    /// The file an installation writes beside `bin`.
    public static let placesFileName = "places.json"
    /// The folder of the published programs, in the data.
    public static let binName = "bin"
    /// The mark `saqlume-helper unregister` leaves in the data on Linux: while
    /// it is there, the service's condition keeps systemd from starting it
    /// (task 415).
    public static let serviceOffName = "service-off"

    public var socketURL: URL { socketFolder.appendingPathComponent(Self.socketName) }
    public var binURL: URL { data.appendingPathComponent(Self.binName, isDirectory: true) }
    public var placesFileURL: URL { data.appendingPathComponent(Self.placesFileName) }
    public var serviceOffURL: URL { data.appendingPathComponent(Self.serviceOffName) }

    public init(
        data: URL, logs: URL, socketFolder: URL, boxes: URL, cache: URL?, isInstalled: Bool = false,
        window: String? = nil
    ) {
        self.data = data
        self.logs = logs
        self.socketFolder = socketFolder
        self.boxes = boxes
        self.cache = cache
        self.isInstalled = isInstalled
        self.window = window
    }

    /// These places with [window] as the window's program.
    public func with(window: String?) -> HelperPlaces {
        HelperPlaces(
            data: data, logs: logs, socketFolder: socketFolder, boxes: boxes, cache: cache,
            isInstalled: isInstalled, window: window)
    }

    /// Everything under [base], as macOS has it and the suites lay it out:
    /// the socket and the notices in `run`, the journal in `logs`.
    public init(base: URL) {
        let run = base.appendingPathComponent("run", isDirectory: true)
        self.init(
            data: base, logs: base.appendingPathComponent("logs", isDirectory: true),
            socketFolder: run, boxes: run, cache: nil)
    }

    /// This process's places, worked out once.
    public static let current: HelperPlaces = {
        #if os(macOS)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return HelperPlaces(base: support.appendingPathComponent("Saqlume", isDirectory: true))
        #else
        return linux(
            environment: ProcessInfo.processInfo.environment,
            home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
            uid: getuid(),
            executable: runningExecutable())
        #endif
    }()

    // MARK: - Linux

    /// The name of Saqlume's folder in each XDG folder.
    public static let linuxFolderName = "saqlume"

    /// The places on Linux: an installed copy's when [executable] is one,
    /// else the environment's. Pure, so that macOS's suite runs it too.
    static func linux(environment: [String: String], home: URL, uid: uid_t, executable: String?) -> HelperPlaces {
        if let executable, let installed = installed(executable: executable) { return installed }
        return fromEnvironment(environment, home: home, uid: uid)
    }

    /// The places of the environment: XDG's folders, their defaults where a
    /// variable is unset, empty or relative, which the standard says to
    /// ignore.
    static func fromEnvironment(_ environment: [String: String], home: URL, uid: uid_t) -> HelperPlaces {
        func folder(_ variable: String, _ fallback: @autoclosure () -> URL) -> URL {
            if let value = environment[variable], value.hasPrefix("/") {
                return URL(fileURLWithPath: value, isDirectory: true)
            }
            return fallback()
        }
        let dataHome = folder("XDG_DATA_HOME", home.appendingPathComponent(".local/share", isDirectory: true))
        let stateHome = folder("XDG_STATE_HOME", home.appendingPathComponent(".local/state", isDirectory: true))
        let cacheHome = folder("XDG_CACHE_HOME", home.appendingPathComponent(".cache", isDirectory: true))
        let runtime = folder("XDG_RUNTIME_DIR", URL(fileURLWithPath: "/run/user/\(uid)", isDirectory: true))
        let data = dataHome.appendingPathComponent(linuxFolderName, isDirectory: true)
        return HelperPlaces(
            data: data,
            logs: stateHome.appendingPathComponent(linuxFolderName, isDirectory: true),
            socketFolder: runtime.appendingPathComponent(linuxFolderName, isDirectory: true),
            boxes: data.appendingPathComponent("run", isDirectory: true),
            cache: cacheHome.appendingPathComponent(linuxFolderName, isDirectory: true))
    }

    /// The places of an installed copy: [executable] lies in a folder `bin`,
    /// and beside that folder a readable `places.json` names the rest. Nil
    /// for any other program, or a file that does not read.
    static func installed(executable: String) -> HelperPlaces? {
        let bin = URL(fileURLWithPath: executable).deletingLastPathComponent()
        guard bin.lastPathComponent == binName else { return nil }
        let data = bin.deletingLastPathComponent()
        guard let bytes = try? Data(contentsOf: data.appendingPathComponent(placesFileName)),
              let file = try? JSONDecoder().decode(PlacesFile.self, from: bytes),
              file.format == PlacesFile.currentFormat,
              [file.logs, file.socketFolder, file.cache].allSatisfy({ $0.hasPrefix("/") })
        else { return nil }
        let window = file.window.flatMap { $0.hasPrefix("/") ? $0 : nil }
        return HelperPlaces(
            data: data,
            logs: URL(fileURLWithPath: file.logs, isDirectory: true),
            socketFolder: URL(fileURLWithPath: file.socketFolder, isDirectory: true),
            boxes: data.appendingPathComponent("run", isDirectory: true),
            cache: URL(fileURLWithPath: file.cache, isDirectory: true),
            isInstalled: true, window: window)
    }

    /// What `places.json` says: the folders outside the data, and the
    /// window's program once the window installed the helper. A file
    /// without `window` reads as it did before task 111.
    struct PlacesFile: Codable, Equatable {
        static let currentFormat = 1
        var format: Int
        var logs: String
        var socketFolder: String
        var cache: String
        var window: String?
    }

    /// The file an installation writes for these places.
    func placesFile() -> PlacesFile {
        PlacesFile(
            format: PlacesFile.currentFormat, logs: logs.path, socketFolder: socketFolder.path,
            cache: (cache ?? data.appendingPathComponent("cache", isDirectory: true)).path,
            window: window)
    }

    /// The running program's file, from `/proc/self/exe`, without the
    /// kernel's « (deleted)» for a file an update renamed over.
    static func runningExecutable() -> String? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") else {
            return nil
        }
        return withoutDeletedMark(target)
    }

    static func withoutDeletedMark(_ path: String) -> String {
        let mark = " (deleted)"
        return path.hasSuffix(mark) ? String(path.dropLast(mark.count)) : path
    }
}
