import Foundation

/// The project a folder belongs to: the main checkout of its git repository,
/// whichever worktree the folder is in, or the folder itself outside git.
///
/// The panel's `projectOf` in `lib/console/project_history.dart` says the same
/// in Dart, and the two read the same files the same way, without running git.
/// The first `.git` on the way up is either a directory, and the repository is
/// there, or a worktree's file `gitdir: <path>`, whose `commondir` names the
/// shared `.git`; the main checkout is that one's parent. A repository git
/// finds another way (`GIT_DIR`, a bare one) leaves the folder its own project.
///
/// The owner's sections belong to a folder, and a session in a worktree works
/// in a folder of its own: by his word of 2026-10-21, «сейчас TT-2740 работает
/// в worktree и из-за этого не получает ярлыки», it wears the sections of the
/// checkout too.
enum GitProject {
    static func of(_ folder: String) -> String {
        place(of: folder).project
    }

    /// The project of [folder] and where in its working copy the folder is:
    /// the same two for a folder of the main checkout and its like in any
    /// worktree. Outside git the folder is its own project, at its root.
    static func place(of folder: String) -> (project: String, inside: String) {
        let manager = FileManager.default
        var directory = folder
        while true {
            let dot = directory == "/" ? "/.git" : directory + "/.git"
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: dot, isDirectory: &isDirectory) {
                let inside = String(folder.dropFirst(directory == "/" ? 1 : directory.count + 1))
                if isDirectory.boolValue { return (directory, inside) }
                return (main(named: dot, in: directory) ?? directory, inside)
            }
            let parent = directory.parentPath
            if parent == directory || parent.isEmpty { return (folder, "") }
            directory = parent
        }
    }

    /// The main checkout named by a worktree's `.git` file in [directory], or
    /// nothing when the file names no shared `.git`: a submodule, say.
    private static func main(named file: String, in directory: String) -> String? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8),
              let line = text.split(separator: "\n", omittingEmptySubsequences: false).first,
              line.hasPrefix("gitdir:") else { return nil }
        let gitdir = absolute(
            line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), against: directory
        )
        guard let named = try? String(contentsOfFile: gitdir + "/commondir", encoding: .utf8)
        else { return nil }
        let common = absolute(named.trimmingCharacters(in: .whitespacesAndNewlines), against: gitdir)
        var parts = common.split(separator: "/")
        guard parts.last == ".git" else { return nil }
        parts.removeLast()
        return "/" + parts.joined(separator: "/")
    }

    /// [path] against [base] when it is relative, with `.` and `..` taken out
    /// by the letter: resolving links would turn `/var` into `/private/var`
    /// and part a worktree from its checkout.
    private static func absolute(_ path: String, against base: String) -> String {
        var parts: [Substring] = []
        for part in (path.hasPrefix("/") ? path : base + "/" + path).split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }
}

/// [GitProject] for the folders of a cycle, each read once: every row asks
/// every cycle, and a worktree does not move under a process working in it.
/// Bounded, since folders come and go with the sessions over a long run.
struct GitProjects: Sendable {
    private var known: [String: String] = [:]

    mutating func project(of folder: String) -> String {
        if let project = known[folder] { return project }
        let project = GitProject.of(folder)
        if known.count >= 512 { known.removeAll() }
        known[folder] = project
        return project
    }
}
