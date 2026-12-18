import Foundation

struct ApplicationPaths: Sendable {
    let baseDirectory: URL
    let databaseURL: URL
    /// The notices for the bridge and the macOS lid's marker
    /// (`HelperPlaces.boxes`): beside the socket on macOS, in the data on
    /// Linux.
    let runURL: URL
    let socketURL: URL
    let logsURL: URL
    let binURL: URL

    init(baseDirectory: URL) throws {
        try self.init(places: HelperPlaces(base: baseDirectory))
    }

    init(places: HelperPlaces) throws {
        baseDirectory = places.data
        databaseURL = places.data.appendingPathComponent("saqlume.sqlite3")
        runURL = places.boxes
        socketURL = places.socketURL
        logsURL = places.logs
        binURL = places.binURL

        for directory in [places.data, places.boxes, places.socketFolder, places.logs, places.binURL] {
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
