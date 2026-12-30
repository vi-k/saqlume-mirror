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

/// What a folder holds, file by file, as git stores it: every regular file
/// and link by the hash of its blob, by path relative to the folder. A
/// folder on disk and a folder in a commit compare equal only when each
/// holds the same files with the same bytes; empty folders and the
/// Finder's files (`TrackerHistory.isFinderFile`: `.DS_Store`, `._*`),
/// which the history never holds, do not count.
struct TrackerFolderContent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case file
        case link
        /// A git repository of its own (mode 160000 in a commit; a `.git`
        /// on disk is read as files, which no commit holds).
        case repository
        /// Anything else on disk: a socket, a pipe, a device.
        case other
    }

    struct Entry: Equatable, Sendable {
        let kind: Kind
        let hash: String
    }

    var entries: [String: Entry] = [:]

    /// The paths of git repositories of their own the folder holds.
    var repositories: [String] {
        entries.filter { $0.value.kind == .repository }.map(\.key).sorted()
    }

    /// Whether every file here is in `other` with the same bytes: nothing
    /// here that `other` lacks or holds otherwise.
    func isPart(of other: TrackerFolderContent) -> Bool {
        entries.allSatisfy { other.entries[$0.key] == $0.value }
    }

    // MARK: In a commit

    /// `folder`, relative to `root`, as `commit` holds it: `git ls-tree -r`.
    /// Git failing to read it throws; a commit without the folder holds
    /// nothing.
    static func inCommit(root: HistoryRoot, commit: String, folder: HistoryPath) throws -> TrackerFolderContent {
        let listed = TrackerHistory.run(["ls-tree", "-r", "-z", "\(commit):\(folder)"], root: root)
        guard listed.status == 0 else {
            let said = listed.error.isEmpty ? "status \(listed.status)" : listed.error
            throw TrackerRefusal.gitFailed("could not read \(folder) in \(commit): \(said)")
        }
        var content = TrackerFolderContent()
        for record in listed.output.split(separator: 0) {
            let line = String(decoding: record, as: UTF8.self)
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let fields = line[..<tab].split(separator: " ")
            guard fields.count == 3 else { continue }
            let kind: Kind =
                switch fields[0] {
                case "120000": .link
                case "160000": .repository
                case "100644", "100755": .file
                default: .other
                }
            content.entries[String(line[line.index(after: tab)...])] = Entry(kind: kind, hash: String(fields[2]))
        }
        return content
    }

    // MARK: On disk

    /// The folder at `path` as it is on disk, its files hashed as blobs of
    /// the hash `algorithm` git uses: 40 hex digits for SHA-1, 64 for
    /// SHA-256. A file that cannot be read throws.
    static func onDisk(_ path: String, hashLength: Int = 40) throws -> TrackerFolderContent {
        var content = TrackerFolderContent()
        try walk(path, relative: "", hashLength: hashLength, into: &content)
        return content
    }

    private static func walk(
        _ directory: String, relative: String, hashLength: Int, into content: inout TrackerFolderContent
    ) throws {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory)
        } catch {
            throw TrackerRefusal.writeFailed("could not read \(directory)")
        }
        for name in names where !TrackerHistory.isFinderFile(directory + "/" + name) {
            let path = directory + "/" + name
            let rel = relative.isEmpty ? name : relative + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0 else {
                throw TrackerRefusal.writeFailed("could not read \(path)")
            }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                try walk(path, relative: rel, hashLength: hashLength, into: &content)
            case S_IFREG:
                content.entries[rel] = Entry(kind: .file, hash: try fileHash(path, hashLength: hashLength))
            case S_IFLNK:
                guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
                    throw TrackerRefusal.writeFailed("could not read \(path)")
                }
                content.entries[rel] = Entry(kind: .link, hash: blobHash(Data(target.utf8), hashLength: hashLength))
            default:
                content.entries[rel] = Entry(kind: .other, hash: "")
            }
        }
    }

    /// The blob hash of the file at `path`, mapped rather than copied.
    private static func fileHash(_ path: String, hashLength: Int) throws -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else {
            throw TrackerRefusal.writeFailed("could not read \(path)")
        }
        return blobHash(data, hashLength: hashLength)
    }

    static func blobHash(_ data: Data, hashLength: Int) -> String {
        let header = Data("blob \(data.count)\0".utf8)
        if hashLength == 64 {
            var hasher = SHA256()
            hasher.update(data: header)
            hasher.update(data: data)
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
        var hasher = Insecure.SHA1()
        hasher.update(data: header)
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
