import Foundation

struct ApplicationPaths: Sendable {
    let baseDirectory: URL
    let databaseURL: URL
    let runURL: URL
    let socketURL: URL
    let logsURL: URL
    let binURL: URL

    init(baseDirectory: URL) throws {
        self.baseDirectory = baseDirectory
        databaseURL = baseDirectory.appendingPathComponent("saqlume.sqlite3")
        runURL = baseDirectory.appendingPathComponent("run", isDirectory: true)
        socketURL = runURL.appendingPathComponent("helper.sock")
        logsURL = baseDirectory.appendingPathComponent("logs", isDirectory: true)
        binURL = baseDirectory.appendingPathComponent("bin", isDirectory: true)

        for directory in [baseDirectory, runURL, logsURL, binURL] {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
        }
    }
}
