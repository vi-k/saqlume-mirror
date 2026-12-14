import Darwin
import Foundation

/// What one look at the place files found.
struct LoadPlaceProbe: Equatable, Sendable {
    /// Whether the files could be looked at. When not, the desk hands out
    /// places without files and says so in the snapshot: a queue that
    /// cannot be set up never stops a run (`check_queue.sh` goes on without
    /// it too).
    let available: Bool
    /// The places asked about whose lock was free.
    let free: [Int]
    /// The places asked about whose lock somebody else holds.
    let taken: [LoadTakenPlace]

    static let unavailable = LoadPlaceProbe(available: false, free: [], taken: [])
}

/// The files of the places, as the desk sees them. The desk holds no lock
/// of its own: a lock held by the helper would go with every restart of it,
/// and a waiting perl holder would take the place of a run still going.
protocol LoadPlaceFiles: Sendable {
    /// Looks at the files of `places`: tries each lock and lets it go at
    /// once, and reads the label of a file somebody holds. The desk asks only
    /// about places it does not count as granted or held, so its look never
    /// stands in the way of its own wrapper taking the lock it was granted.
    func probe(_ places: [Int]) -> LoadPlaceProbe
}

/// The place files in a folder: `/tmp/check-slots-<uid>/1…N` by default, the
/// same files `scripts/check_queue.sh` locks, so runs through the desk and
/// runs of the file queue share one set of places.
struct DirectoryLoadPlaceFiles: LoadPlaceFiles {
    let directory: String

    /// The file queue's folder for this user: `CHECK_QUEUE_DIR`'s default.
    static var defaultDirectory: String { "/tmp/check-slots-\(getuid())" }

    init(directory: String = DirectoryLoadPlaceFiles.defaultDirectory) {
        self.directory = directory
    }

    func probe(_ places: [Int]) -> LoadPlaceProbe {
        guard Self.prepare(directory) else { return .unavailable }
        var free: [Int] = []
        var taken: [LoadTakenPlace] = []
        for place in places.sorted() where place > 0 {
            switch Self.look(at: "\(directory)/\(place)") {
            case .free: free.append(place)
            case .taken(let label): taken.append(LoadTakenPlace(place: place, label: label))
            }
        }
        return LoadPlaceProbe(available: true, free: free, taken: taken)
    }

    private enum Look {
        case free
        case taken(String?)
    }

    /// The folder is there or made; false when neither.
    private static func prepare(_ directory: String) -> Bool {
        if mkdir(directory, 0o700) == 0 { return true }
        guard errno == EEXIST else { return false }
        var info = stat()
        guard stat(directory, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR
    }

    /// Tries the lock of one file and lets it go. A file that cannot be
    /// opened is taken: no wrapper could lock it either, and a place handed
    /// out on it would come back missed for ever.
    ///
    /// The descriptor is close-on-exec, so a process the helper spawns
    /// meanwhile cannot carry the lock away with it.
    private static func look(at path: String) -> Look {
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .taken(nil) }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return .free
        }
        return .taken(firstLine(of: descriptor))
    }

    /// The first line of the file, as `_check_slot_holders` reads it with
    /// `head -1`; nil for an empty one.
    private static func firstLine(of descriptor: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { return nil }
        let bytes = buffer.prefix(count).prefix { $0 != UInt8(ascii: "\n") }
        let line = String(decoding: bytes, as: UTF8.self)
        return line.isEmpty ? nil : line
    }
}
