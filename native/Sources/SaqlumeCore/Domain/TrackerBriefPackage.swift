#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// The package of a reviewer's brief (task 388): `brief.md`, `about.md`,
/// the copies they name, and `manifest.txt`, a line a file but itself,
/// sorted by path: the path, a space, the SHA-256 of its bytes. `brief.md`
/// is counted with `TrackerBrief.idMark` in place of its fingerprint, and
/// the fingerprint is the first 12 characters of the SHA-256 of the
/// manifest: the owner can count it again.
struct TrackerBriefPackage: Equatable, Sendable {
    /// The files by path in the package, `brief.md` with its fingerprint,
    /// `manifest.txt` among them.
    let files: [String: Data]
    let id: String

    static let manifest = "manifest.txt"
    static let brief = "brief.md"
    static let about = "about.md"

    /// The package of the brief [brief] writes, with `TrackerBrief.idMark`
    /// for its fingerprint when given none, and of the [other] files by
    /// path. The text says the mark only where the fingerprint goes: one in
    /// the workflow's additions stays as written.
    init(brief: (_ id: String?) -> String, other: [String: Data]) {
        var counted = other
        counted[Self.brief] = Data(brief(nil).utf8)
        counted[Self.manifest] = nil
        let manifest = Self.manifestText(counted)
        let id = Self.id(manifest: Data(manifest.utf8))
        var files = counted
        files[Self.brief] = Data(brief(id).utf8)
        files[Self.manifest] = Data(manifest.utf8)
        self.files = files
        self.id = id
    }

    /// The fingerprint of the package whose `manifest.txt` is [manifest].
    static func id(manifest: Data) -> String { String(sha256(manifest).prefix(12)) }

    static func manifestText(_ counted: [String: Data]) -> String {
        counted.keys.sorted().map { "\($0) \(sha256(counted[$0]!))\n" }.joined()
    }

    /// Whether [found], the files of a copy by path, are a package's whole
    /// and unchanged: its manifest's files with their hashes, `brief.md`
    /// with the fingerprint the manifest counts, and nothing else.
    static func isWhole(_ found: [String: Data]) -> Bool {
        guard let manifest = found[Self.manifest].flatMap({ String(data: $0, encoding: .utf8) }) else { return false }
        let id = id(manifest: Data(manifest.utf8))
        var counted = found
        counted[Self.manifest] = nil
        guard let brief = counted[Self.brief].flatMap({ String(data: $0, encoding: .utf8) }), brief.contains(id) else {
            return false
        }
        counted[Self.brief] = Data(brief.replacingOccurrences(of: id, with: TrackerBrief.idMark).utf8)
        return manifestText(counted) == manifest
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
