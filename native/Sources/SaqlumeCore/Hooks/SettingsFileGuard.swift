#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Keeps agents' sessions from writing the helper's own files (task 579): the
/// settings, the state with the locks the owner keeps on agents, and the
/// journal of changes. A session changes a setting by `set_setting`, which
/// checks the value, keeps the locks and says in the journal whose change it
/// was; a file written past it does none of that.
///
/// It judges a call before it runs, by the call and the disk alone: no helper
/// is asked, and one that is down leaves the files as guarded. Reading them,
/// copying them out and searching them go on. It keeps a session from a
/// mistake, not from a way round it sought on purpose: a script in a file of
/// its own is not read, and whatever is in doubt goes.
struct SettingsFileGuard: Sendable {
    /// What a call would write over.
    enum Hit: Equatable, Sendable {
        /// One of ``names``.
        case file(String)
        /// The folder they lie in, whole.
        case folder(String)
    }

    /// The files guarded, by their names in the data folder.
    static let names = [SettingsFile.name, HelperStateFile.name, SettingsJournal.name]

    let files: SettingsFilePaths
    private let environment: [String: String]
    private let language: @Sendable () -> AppLanguage.Resolved

    /// [data] is the helper's data folder; [environment] gives `HOME` and
    /// `XDG_DATA_HOME`, the only variables read of it; [language] is asked
    /// for a refusal alone.
    init(
        data: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
        language: @escaping @Sendable () -> AppLanguage.Resolved
    ) {
        files = SettingsFilePaths(data: data)
        self.environment = environment
        self.language = language
    }

    /// The refusal of an editing tool's call on the files at [paths], or nil
    /// to let it go.
    func refusal(editing paths: [String], cwd: String?) -> String? {
        paths.lazy.compactMap { absolute($0, cwd: cwd).flatMap(files.written(at:)) }.first.map(words)
    }

    /// The refusal of a Bash command line.
    func refusal(command: String, cwd: String?) -> String? {
        hit(command: command, cwd: cwd).map(words)
    }

    func hit(command: String, cwd: String?) -> Hit? {
        var reader = SettingsCommandReader(files: files, environment: environment)
        return reader.read(command, in: cwd)
    }

    private func absolute(_ path: String, cwd: String?) -> String? {
        SettingsFilePaths.absolute(path, in: cwd, home: environment["HOME"])
    }

    private func words(_ hit: Hit) -> String {
        AgentNotices.settingsFile(hit, in: language())
    }
}

/// Where the guarded files lie, and whether a path is one of them.
struct SettingsFilePaths: Sendable {
    /// The data folder as the helper names it, and past its links.
    let folder: String
    private let realFolder: String
    /// The guarded files' own places: in the data folder, and where a file
    /// that is a link leads, as one kept among dotfiles.
    private let places: [(name: String, path: String)]

    init(data: URL) {
        folder = Self.normal(data.path)
        let real = Self.real(folder) ?? folder
        realFolder = real
        places = SettingsFileGuard.names.flatMap { name -> [(name: String, path: String)] in
            let own = real + "/" + name
            guard let led = Self.real(own), led != own else { return [(name, own)] }
            return [(name, own), (name, led)]
        }
    }

    /// What is written when [path], absolute, is opened to be written: a link
    /// is followed, and another name of the same file is the same file.
    func written(at path: String) -> SettingsFileGuard.Hit? {
        let path = Self.normal(path)
        if let named = named(path) { return .file(named) }
        guard let id = Self.identity(path, following: true) else { return nil }
        return places.first { Self.identity($0.path, following: true) == id }.map { .file($0.name) }
    }

    /// What is gone when [path] itself is removed, moved or put in place of:
    /// a link that leads to a guarded file is not the file.
    func changed(at path: String) -> SettingsFileGuard.Hit? {
        let path = Self.normal(path)
        if let named = named(path) { return .file(named) }
        // Another spelling of the same entry, where names differ by case alone.
        guard let id = Self.identity(path, following: false), let parent = Self.real(Self.parent(path)) else {
            return nil
        }
        return places.first {
            Self.parent($0.path) == parent && Self.identity($0.path, following: false) == id
        }.map { .file($0.name) }
    }

    /// The data folder when it is [path] or lies in it.
    func inside(_ path: String) -> SettingsFileGuard.Hit? {
        let path = Self.normal(path)
        let real = Self.real(path) ?? path
        return Self.contains(real, realFolder) || Self.contains(path, folder) ? .folder(folder) : nil
    }

    /// The guarded files under [path], a folder, each by its way from it.
    func ways(from path: String) -> [(name: String, way: String)] {
        let real = Self.real(path) ?? Self.normal(path)
        return places.compactMap { place in
            Self.contains(real, place.path) ? (place.name, String(place.path.dropFirst(real == "/" ? 1 : real.count + 1))) : nil
        }
    }

    /// The hits of [pattern], an absolute path with `*`, `?` or `[…]`: the
    /// guarded files it names and, with [folders], the folders round them.
    func matching(_ pattern: String, folders: Bool) -> SettingsFileGuard.Hit? {
        let pattern = Self.normal(pattern)
        func matches(_ path: String) -> Bool { fnmatch(pattern, path, FNM_PATHNAME) == 0 }
        for name in SettingsFileGuard.names where matches(folder + "/" + name) || matches(realFolder + "/" + name) {
            return .file(name)
        }
        guard folders else { return nil }
        for start in [folder, realFolder] {
            var path = start
            while path != "/" {
                if matches(path) { return .folder(folder) }
                path = Self.parent(path)
            }
        }
        return nil
    }

    /// A guarded file at [path] by its name, whether it is there yet or not.
    private func named(_ path: String) -> String? {
        for name in SettingsFileGuard.names where path == folder + "/" + name { return name }
        if let place = places.first(where: { $0.path == path }) { return place.name }
        let base = DeviceCommandParser.basename(path)
        guard SettingsFileGuard.names.contains(base), let parent = Self.real(Self.parent(path)) else { return nil }
        return places.first { $0.path == parent + "/" + base }?.name
    }

    // MARK: - Paths

    /// [path] from the root: `~` opened, a relative one joined to
    /// [directory]; nil when the line does not show where it lies.
    static func absolute(_ path: String, in directory: String?, home: String?) -> String? {
        guard !path.isEmpty, let path = DeviceCommandParser.expandUser(path, home: home) else { return nil }
        if path.hasPrefix("/") { return normal(path) }
        return directory.map { normal($0 + "/" + path) }
    }

    /// [path] with no `.`, `..` or doubled slash, by the letter.
    static func normal(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    static func parent(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
    }

    private static func contains(_ outer: String, _ inner: String) -> Bool {
        outer == "/" || inner == outer || inner.hasPrefix(outer + "/")
    }

    static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func exists(_ path: String) -> Bool { identity(path, following: true) != nil }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private struct Identity: Equatable {
        let device: Int64
        let inode: UInt64
    }

    private static func identity(_ path: String, following: Bool) -> Identity? {
        var info = stat()
        guard (following ? stat(path, &info) : lstat(path, &info)) == 0 else { return nil }
        return Identity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }
}

/// `run_in_app` refused for a command that writes the helper's own files. The
/// words are the guard's: nothing of the command is in them.
struct SettingsFileRefusal: HelperRouteFailure, DiagnosticallyNameable {
    let words: String

    var routeFailureCode: String { "settings_file_guarded" }
    var routeFailureMessage: String { words }
    var diagnosticReason: String { routeFailureCode }
}
