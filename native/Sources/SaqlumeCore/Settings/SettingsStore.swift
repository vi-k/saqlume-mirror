#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The settings file on disk (task 558). The helper alone writes it, but the
/// owner's editor may at any moment: it is read again right before each write
/// and replaced whole, never written into.
struct SettingsStore: Sendable {
    /// Larger is no settings file.
    static let maximumBytes = 256 * 1024
    /// How often a write begins again when the file changed meanwhile.
    static let tries = 3

    /// Why the file as a whole says nothing.
    enum Trouble: Error, Equatable, Sendable {
        case notAFile
        case tooLarge
        case unreadable(String)
    }

    enum Failure: Error, Equatable, Sendable {
        /// Somebody else keeps changing the file.
        case busy
        case trouble(Trouble)
        case notWritten(String)
    }

    enum Look: Equatable, Sendable {
        case absent
        case text(Data)
        case trouble(Trouble)
    }

    /// What tells one state of the file from another without reading it.
    struct Stamp: Equatable, Sendable {
        let device: Int64
        let inode: UInt64
        let size: Int64
        let nanoseconds: Int64

        var modified: Date { Date(timeIntervalSince1970: Double(nanoseconds) / 1_000_000_000) }
    }

    let url: URL

    /// The file of the helper whose data lies in `data`.
    init(data: URL) { url = data.appendingPathComponent(SettingsFile.name) }

    /// Nil when there is no file. A link is followed: the owner may keep the
    /// file among their dotfiles.
    func stamp() -> Stamp? { Self.stamp(of: url.path) }

    private static func stamp(of path: String) -> Stamp? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Stamp(
            device: Int64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size),
            nanoseconds: Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec))
    }

    func read() -> Look { Self.read(url.path) }

    private static func read(_ path: String) -> Look {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return errno == ENOENT ? .absent : .trouble(.unreadable(String(cString: strerror(errno))))
        }
        // Asked before the file is opened: opening a pipe waits for ever.
        guard info.st_mode & S_IFMT == S_IFREG else { return .trouble(.notAFile) }
        guard info.st_size <= maximumBytes else { return .trouble(.tooLarge) }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            return data.count <= maximumBytes ? .text(data) : .trouble(.tooLarge)
        } catch {
            return .trouble(.unreadable(error.localizedDescription))
        }
    }

    /// Replaces the file with what `body` makes of it as it lies now, the
    /// empty text when there is none. `body` runs again when the file changed
    /// under it.
    func change(_ body: (Data) -> Data) throws(Failure) {
        let target = try self.target()
        for _ in 0..<Self.tries {
            let before = Self.stamp(of: target)
            let old: Data
            switch Self.read(target) {
            case .absent: old = Data()
            case let .text(data): old = data
            case let .trouble(trouble): throw .trouble(trouble)
            }
            let new = body(old)
            guard new.count <= Self.maximumBytes else { throw .trouble(.tooLarge) }
            guard new != old else {
                if Self.stamp(of: target) == before { return }
                continue
            }
            let beside = (target as NSString).deletingLastPathComponent + "/.\(SettingsFile.name).\(UUID().uuidString)"
            guard FileManager.default.createFile(
                atPath: beside, contents: new, attributes: [.posixPermissions: 0o600])
            else {
                unlink(beside)
                throw .notWritten("no file can be made beside \(target)")
            }
            guard Self.stamp(of: target) == before else {
                unlink(beside)
                continue
            }
            guard rename(beside, target) == 0 else {
                let reason = String(cString: strerror(errno))
                unlink(beside)
                throw .notWritten(reason)
            }
            return
        }
        throw .busy
    }

    /// The file a link leads to, there or not: replacing the link itself
    /// would cut the owner's own file off.
    private func target() throws(Failure) -> String {
        var path = url.path
        for _ in 0..<16 {
            guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return path }
            path = link.hasPrefix("/") ? link : (path as NSString).deletingLastPathComponent + "/" + link
        }
        throw .trouble(.unreadable("the link leads round in a circle"))
    }
}
