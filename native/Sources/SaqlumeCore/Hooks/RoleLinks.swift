#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The links of the roles beside the installed program on Linux (task 110):
/// `<data>/bin` holds one file, `saqlume-helper`, and every other name of
/// `ProgramRole.names` as a relative link to it. A relative link goes with
/// the folder and follows the file when an update renames a new one over it,
/// so every role changes at once.
enum RoleLinks {
    /// The program the links name.
    static let target = ProgramRole.helperName

    /// Every name but the program's own.
    static var names: [String] {
        ProgramRole.names.map(\.name).filter { $0 != target }
    }

    /// Whether [url] is one of ours: a link whose text is exactly
    /// `saqlume-helper`, the file in its own folder. An absolute link, or
    /// one to anything else, is a stranger's.
    static func isOurs(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == target
    }

    /// The names in [folder] with no link standing, while the program itself
    /// is there; empty when it is not, as there is nothing to link to.
    static func missing(in folder: URL) -> [String] {
        guard isProgram(folder.appendingPathComponent(target)) else { return [] }
        return names.filter { name in
            var status = stat()
            return lstat(folder.appendingPathComponent(name).path, &status) != 0 && errno == ENOENT
        }
    }

    /// Lays every missing link in [folder], each under a name nobody uses and
    /// renamed into place, so that a reader never meets half a link. Whatever
    /// else stands at a name is left alone: a stranger's file is not ours to
    /// replace, and the hook manager refuses it (`StableHookError`). The names
    /// laid, in `names` order.
    @discardableResult
    static func lay(in folder: URL) throws -> [String] {
        var laid: [String] = []
        for name in missing(in: folder) {
            let staged = folder.appendingPathComponent(".\(name).stage-\(UUID().uuidString)")
            guard symlink(target, staged.path) == 0 else { throw StableHookError.copyFailed }
            defer { _ = unlink(staged.path) }
            // Exclusive: a link that appeared meanwhile, ours or not, stays.
            if renamex_np(staged.path, folder.appendingPathComponent(name).path, UInt32(RENAME_EXCL)) == 0 {
                laid.append(name)
            } else if errno != EEXIST {
                throw StableHookError.copyFailed
            }
        }
        return laid
    }

    /// A regular file that runs.
    private static func isProgram(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0
            && status.st_mode & S_IFMT == S_IFREG
            && status.st_mode & 0o111 != 0
    }
}
