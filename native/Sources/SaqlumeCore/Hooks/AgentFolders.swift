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

/// A folder of settings of its own an agent was run with
/// (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`), beside its usual one: hooks written
/// into the usual one are not read there (task 590).
struct AgentFolder: Codable, Equatable, Sendable {
    let vendor: AgentVendor
    /// The folder's real path (`realpath`): Codex takes `CODEX_HOME` to it
    /// itself, and keeps its trust in a hook under it.
    let path: String
    /// The window has shown the banner about it: one is enough.
    var told = false
    /// The owner said no hooks are wanted there, by the × on its row or by
    /// taking them out.
    var declined = false

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    var isOnDisk: Bool { AgentFolderRules.isDirectory(path) }

    /// Codex's `hooks.json` there is a link: it is read, for the switch and
    /// the trust are the folder's own, and never written, for it is another
    /// folder's file.
    var linksHooks: Bool {
        var status = stat()
        return vendor == .codex && lstat(hooksPath, &status) == 0 && status.st_mode & S_IFMT == S_IFLNK
    }

    /// Where such a link leads, for the window to say; the link itself when
    /// it leads nowhere.
    var hooksLinkedTo: String? {
        linksHooks ? AgentFolderRules.real(hooksPath) ?? hooksPath : nil
    }

    private var hooksPath: String { path + "/hooks.json" }
}

/// Which folders are worth a word to the owner.
struct AgentFolderRules: Sendable {
    let home: URL
    /// The helper's own data: the probes of the limits run in a folder there.
    let data: URL
    /// Where the system keeps what does not last.
    let temporary: [String]

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        data: URL,
        temporary: [String] = Self.systemTemporary
    ) {
        self.home = home
        self.data = data
        self.temporary = temporary.compactMap(Self.real)
    }

    static let systemTemporary = ["/tmp", "/var/tmp", "/var/folders", NSTemporaryDirectory()]

    /// The real path of [folder] when hooks of its own are wanted there: a
    /// folder on disk that is neither the agent's usual one nor a passing
    /// one, and, for Claude Code, whose settings are not the usual ones under
    /// another name. Codex's hooks under another name are another matter:
    /// what switches them on and trusts them is in the folder's own
    /// `config.toml`.
    func taken(_ folder: String, of vendor: AgentVendor) -> String? {
        guard folder.hasPrefix("/"), ClaudeLogin.isSendable(folder),
              let usual = Self.usualFolder(of: vendor, home: home),
              let path = Self.real(folder), Self.isDirectory(path),
              path != Self.real(usual.path),
              !(temporary + [Self.real(data.path)].compactMap { $0 }).contains(where: { Self.isWithin(path, $0) })
        else { return nil }
        if vendor == .claude, let settings = Self.real(path + "/settings.json"),
           settings == Self.real(usual.appendingPathComponent("settings.json").path) { return nil }
        return path
    }

    static func usualFolder(of vendor: AgentVendor, home: URL) -> URL? {
        switch vendor {
        case .claude: home.appendingPathComponent(".claude")
        case .codex: home.appendingPathComponent(".codex")
        case .agy: nil
        }
    }

    private static func isWithin(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    static func real(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    static func isDirectory(_ path: String) -> Bool {
        var status = stat()
        return stat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
    }
}

/// The folders the helper has seen the owner's sessions run with, on disk
/// beside the settings. Whether hooks stand in one is not kept: its files say.
final class AgentFolderBook: @unchecked Sendable {
    static let kept = 32

    private struct Seen: Hashable {
        let vendor: AgentVendor
        let folder: String
    }

    private let url: URL
    private let rules: AgentFolderRules
    private let lock = NSLock()
    private var known: [AgentFolder]
    /// What was judged already: a cycle comes round every five seconds, and
    /// the disk is asked of a folder once in the helper's life.
    private var judged: Set<Seen> = []

    init(url: URL, rules: AgentFolderRules) {
        self.url = url
        self.rules = rules
        known = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([AgentFolder].self, from: $0) } ?? []
    }

    var folders: [AgentFolder] { lock.withLock { known } }

    /// Those whose folder is there now: one on a disk taken out is kept, and
    /// so is the owner's word on it.
    var present: [AgentFolder] { folders.filter(\.isOnDisk) }

    /// Takes the folder a session of the owner's runs with.
    func note(_ folder: String, of vendor: AgentVendor) {
        lock.withLock {
            guard judged.insert(Seen(vendor: vendor, folder: folder)).inserted,
                  let path = rules.taken(folder, of: vendor), !known.contains(where: { $0.vendor == vendor && $0.path == path }) else { return }
            if known.count >= Self.kept {
                known.remove(at: known.firstIndex { !$0.isOnDisk } ?? 0)
            }
            known.append(AgentFolder(vendor: vendor, path: path))
            save()
        }
    }

    /// The folder a request names, one of these alone: the socket is open to
    /// every session, and a path of its own choosing is nowhere to write.
    func folder(_ path: String, of vendor: AgentVendor) throws -> AgentFolder {
        guard let folder = present.first(where: { $0.vendor == vendor && $0.path == path }) else {
            throw LiveHelperDaemonError.unknownHookFolder
        }
        return folder
    }

    func settle(_ folder: AgentFolder, told: Bool? = nil, declined: Bool? = nil) {
        lock.withLock {
            guard let index = known.firstIndex(where: { $0.vendor == folder.vendor && $0.path == folder.path })
            else { return }
            var now = known[index]
            now.told = told ?? now.told
            now.declined = declined ?? now.declined
            guard now != known[index] else { return }
            known[index] = now
            save()
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // One that could not be written is found again by the next helper.
        try? encoder.encode(known).write(to: url, options: .atomic)
    }
}

extension HookConfigurationEditor {
    /// [usual], the stamp of the usual files, with the folders' files and
    /// what is kept of them laid over it: the window asks again when a folder
    /// is found and when its files move.
    static func stamp(_ usual: String, with folders: [AgentFolder]) -> String {
        guard !folders.isEmpty else { return usual }
        var hasher = SHA256()
        hasher.update(data: Data(usual.utf8))
        for folder in folders {
            let editor = HookConfigurationEditor(folder: folder.url, of: folder.vendor)
            hasher.update(data: Data("\(editor.configurationStamp()) \(folder.told) \(folder.declined)".utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
