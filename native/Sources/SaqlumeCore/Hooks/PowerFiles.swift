#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The files whose edit gives an agent's session new powers or runs code on
/// its own, without a call of its own that would be asked: the guard of the
/// question of permission (`PermissionGuard`) leaves an edit of one to the
/// terminal. The window shows an edit's path and never its body, while the
/// terminal shows the diff; «Да» from the window to such a file would allow
/// a hook, a rule, a server or a line run at login the owner never saw (the
/// owner's word on task 195's first offer: «исправить в этой задаче»). The
/// list is the same on every Mac: it names what the agents and the system
/// read, not what one owner keeps (`AGENTS.md`, «Приложение для всех»).
///
/// - The agents' own settings: a folder `.claude` — settings and their
///   rules, hooks, and the commands, agents and skills whose front matter
///   allows tools (`allowed-tools`) or sets a mode —, `.codex`, `.gemini`
///   (agy's hooks too); Claude Code's `.claude.json`, which keeps the MCP
///   servers of a user and of a project; a project's `.mcp.json`. The
///   folder `$CLAUDE_CONFIG_DIR` and `$CODEX_HOME` name, when the session
///   moved them there.
/// - Git: a folder `.git` — its hooks, and its config, which names hooks,
///   filters, a monitor and aliases that run —, `.githooks`, the usual
///   folder of hooks a project points `core.hooksPath` at, `~/.gitconfig`
///   and `~/.config/git/`.
/// - What a shell runs as it starts or ends: the profiles of zsh and bash,
///   `.profile`, fish's `~/.config/fish/`, direnv's `.envrc`. A profile is
///   a profile in any folder: a repository of dotfiles links it home.
/// - What macOS starts on its own: `Library/LaunchAgents` and
///   `Library/LaunchDaemons`.
/// - `.ssh`: `authorized_keys` lets one in, `config` runs a command on
///   connecting (`ProxyCommand`, `LocalCommand`).
///
/// Not on it: the agents' instructions, `CLAUDE.md` and `AGENTS.md`, which
/// are text that allows nothing — a call they lead to is asked as any other
/// —, and a checkout in a worktree of Claude Code's own
/// (`.claude/worktrees/<name>/`), whose files are the project's; its own
/// `.claude` and `.git` are on it.
enum PowerFiles {
    /// Folders an edit anywhere under is one of power.
    static let folders: Set<String> = [".claude", ".codex", ".gemini", ".git", ".githooks", ".ssh"]

    /// Files of power by their name, in any folder.
    static let names: Set<String> = [
        ".claude.json", ".mcp.json", ".gitconfig",
        ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout",
        ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".profile", ".envrc",
    ]

    /// Folders an edit anywhere under is one of power, by a folder and the
    /// one in it.
    static let nestedFolders: Set<[String]> = [
        [".config", "fish"], [".config", "git"], ["library", "launchagents"], ["library", "launchdaemons"],
    ]

    /// The variables that move an agent's settings out of home.
    static let movedSettings = ["CLAUDE_CONFIG_DIR", "CODEX_HOME"]

    /// Whether an edit of [path] — absolute, from `~`, or from the session's
    /// [cwd] — gives powers. The path is read as the file system reads it:
    /// `..` and `.` taken, any case alike (APFS on a Mac does not tell
    /// `.ZSHRC` from `.zshrc`), whole parts compared, never a piece of one
    /// (`docs/claude.md` is no `.claude`), and links followed as far as they
    /// stand: an edit through a link writes where it leads.
    static func givesPowers(_ path: String, cwd: String?, home: String, environment: [String: String]) -> Bool {
        let paths = seen(path, cwd: cwd, home: home)
        if paths.contains(where: isOfPower) { return true }
        let moved = movedSettings.compactMap { environment[$0] }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .flatMap { seen($0, cwd: nil, home: home) }
            .filter { $0.first == "/" && $0.count > 1 }
        return paths.contains { path in moved.contains { path.starts(with: $0) } }
    }

    /// Whether [parts], a path's parts in lower case, name a file of power.
    private static func isOfPower(_ parts: [String]) -> Bool {
        var index = 0
        while index < parts.count {
            let part = parts[index]
            // A file in a worktree's checkout: its name and what is in it are
            // read on, as a project's.
            if part == ".claude", index + 3 < parts.count, parts[index + 1] == "worktrees" {
                index += 2
                continue
            }
            if folders.contains(part) { return true }
            if index == parts.count - 1, names.contains(part) { return true }
            if index + 1 < parts.count, nestedFolders.contains([part, parts[index + 1]]) { return true }
            index += 1
        }
        return false
    }

    /// [path] as it is written and where its links lead, each in parts in
    /// lower case, an absolute one beginning with `/`.
    private static func seen(_ path: String, cwd: String?, home: String) -> [[String]] {
        var written = path
        if !home.isEmpty, written == "~" || written.hasPrefix("~/") {
            written = home + written.dropFirst()
        }
        if !written.hasPrefix("/"), let cwd, cwd.hasPrefix("/") {
            written = cwd + "/" + written
        }
        var paths = [parts(written)]
        if written.hasPrefix("/"), let real = resolved(written) { paths.append(parts(real)) }
        return paths.map { $0.map { $0.lowercased() } }
    }

    /// [path]'s parts with `.` and `..` taken as written, an absolute one
    /// beginning with `/`. A `..` above the top goes: it leads nowhere a
    /// name of the list could not be seen.
    private static func parts(_ path: String) -> [String] {
        var parts: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true).map(String.init) {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return path.hasPrefix("/") ? ["/"] + parts : parts
    }

    /// Absolute [path] with the links of its longest part that stands
    /// followed, the rest as written; nothing when none of it stands.
    private static func resolved(_ path: String) -> String? {
        var head = path
        var rest: [Substring] = []
        while true {
            if let real = realpath(head, nil) {
                defer { free(real) }
                let base = String(cString: real)
                return rest.isEmpty ? base : ([base] + rest.reversed().map(String.init)).joined(separator: "/")
            }
            guard let slash = head.lastIndex(of: "/"), head != "/" else { return nil }
            rest.append(head[head.index(after: slash)...])
            head = slash == head.startIndex ? "/" : String(head[..<slash])
        }
    }
}
