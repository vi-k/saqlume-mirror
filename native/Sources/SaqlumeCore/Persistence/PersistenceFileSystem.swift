import Foundation

// The file operations quarantine needs, behind a seam so a test can refuse them.

protocol PersistenceFileSystem: Sendable {
    func fileExists(at url: URL) -> Bool
    func moveItem(at source: URL, to destination: URL) throws
}

struct LocalPersistenceFileSystem: PersistenceFileSystem {
    init() {}

    func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func moveItem(at source: URL, to destination: URL) throws {
        try FileManager.default.moveItem(at: source, to: destination)
    }
}
