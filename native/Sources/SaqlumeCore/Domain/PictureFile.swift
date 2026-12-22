#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A picture the helper keeps a copy of: one sent with the owner's words,
/// for a task's feed or for the Conversation (tasks 401 and 405).
///
/// Both take the same pictures by the same rules: a kind the window draws,
/// at most `largest` bytes. A copy kept by its content (`keep`) is named by
/// it, so one picture always has one name and a name never stands for
/// another picture: the window keeps a picture by its path (the review of
/// task 401, finding 3).
enum PictureFile {
    /// The extensions of pictures: what a comment takes, what the scan
    /// counts and what the Conversation keeps. Every kind the window sends
    /// as a picture (`trackerPictureKinds` in `lib/tracker/tracker_model.dart`)
    /// must be here, or the comment with it is refused.
    static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff",
    ]
    /// The kinds the window draws (`trackerPictureKinds`): the Conversation
    /// keeps only these, as a copy it cannot draw would only take room.
    static let drawn: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
    /// The most bytes a picture may have.
    static let largest = 20 * 1024 * 1024

    enum Refusal: Error, Equatable {
        /// Gone, not a regular file or not of a kind in `extensions`.
        case notAPicture
        /// More than `largest` bytes.
        case tooLarge
        /// The copy could not be written.
        case writeFailed
    }

    /// The real path and lowercased extension of the picture at [path].
    static func check(_ path: String) throws -> (path: String, ext: String) {
        let ext = (path as NSString).pathExtension.lowercased()
        var info = stat()
        guard extensions.contains(ext), stat(path, &info) == 0,
            info.st_mode & S_IFMT == S_IFREG,
            let resolved = realpath(path, nil)
        else { throw Refusal.notAPicture }
        defer { free(resolved) }
        guard info.st_size <= largest else { throw Refusal.tooLarge }
        return (String(cString: resolved), ext)
    }

    /// The extension of the picture [data] is, by its first bytes, of the
    /// kinds `drawn`: what codex's log names its kind is not taken on trust.
    static func kind(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        func starts(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
            head.count >= offset + bytes.count && Array(head[offset..<offset + bytes.count]) == bytes
        }
        if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8)) { return "gif" }
        if starts(Array("RIFF".utf8)), starts(Array("WEBP".utf8), at: 8) { return "webp" }
        return nil
    }

    /// The name a copy of [data] goes under: the first 16 hex digits of its
    /// SHA-256 and [ext].
    static func name(of data: Data, ext: String) -> String {
        let digest = SHA256.hash(data: data)
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(hex).\(ext)"
    }

    /// [data], a picture of kind [ext], kept in [folder] under its name
    /// (`name(of:ext:)`), the folder made when missing. Answers the name and
    /// whether this call wrote the file: one already there is left as it is.
    static func keep(_ data: Data, ext: String, in folder: URL) throws -> (name: String, made: Bool) {
        guard data.count <= largest else { throw Refusal.tooLarge }
        let name = name(of: data, ext: ext)
        let path = folder.appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: path) { return (name, false) }
        try make(folder)
        let temp = temporary(beside: path)
        guard FileManager.default.createFile(atPath: temp, contents: data) else {
            throw Refusal.writeFailed
        }
        return (name, try place(temp, at: path))
    }

    /// The picture at [path], checked (`check`) and of a kind `drawn`, kept
    /// in [folder] under its name. The copy is a clone where the volume makes
    /// one (APFS): it takes no room while the original stays.
    static func keep(copyOf path: String, in folder: URL) throws -> (name: String, made: Bool) {
        let source = try check(path)
        guard drawn.contains(source.ext) else { throw Refusal.notAPicture }
        guard let data = FileManager.default.contents(atPath: source.path) else {
            throw Refusal.notAPicture
        }
        guard data.count <= largest else { throw Refusal.tooLarge }
        let name = name(of: data, ext: source.ext)
        let target = folder.appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: target) { return (name, false) }
        try make(folder)
        let temp = temporary(beside: target)
        do {
            try FileManager.default.copyItem(atPath: source.path, toPath: temp)
        } catch {
            unlink(temp)
            throw Refusal.writeFailed
        }
        return (name, try place(temp, at: target))
    }

    private static func make(_ folder: URL) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Refusal.writeFailed
        }
    }

    /// `.<name>.tmp-<8 hex>` beside the file.
    private static func temporary(beside path: String) -> String {
        let directory = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let suffix = String(format: "%08x", UInt32.random(in: .min ... .max))
        return (directory as NSString).appendingPathComponent(".\(name).tmp-\(suffix)")
    }

    /// [temp] put at [path] unless a file is there already, which is then
    /// the same picture: answers whether it was put.
    private static func place(_ temp: String, at path: String) throws -> Bool {
        defer { unlink(temp) }
        if link(temp, path) == 0 { return true }
        if errno == EEXIST { return false }
        throw Refusal.writeFailed
    }
}
