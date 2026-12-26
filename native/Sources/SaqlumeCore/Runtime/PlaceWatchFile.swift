import Foundation

/// What the watch of idle places keeps across helpers (`PlaceWatch.Saved`), in
/// `place-watch.json` beside the settings.
struct PlaceWatchFile: Sendable {
    static let name = "place-watch.json"

    private let url: URL

    init(folder: URL) { url = folder.appendingPathComponent(Self.name) }

    /// Nothing when there is no file.
    func read() throws -> [String: PlaceWatch.Saved] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: PlaceWatch.Saved].self, from: Data(contentsOf: url))
    }

    func write(_ saved: [String: PlaceWatch.Saved]) throws {
        try JSONEncoder().encode(saved).write(to: url, options: .atomic)
    }
}
