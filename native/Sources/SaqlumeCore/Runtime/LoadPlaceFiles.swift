#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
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

    /// The files of `places` there are, by vnode (`LoadFileID`).
    func fileIDs(_ places: [Int]) -> Set<LoadFileID>

    /// The numbers past `places` that have a file: of when there were more
    /// places, or of a file queue told to have more. A run may go in one.
    func beyond(_ places: Int) -> [Int]

    /// What the file of `place` says of who has it, whoever that is; nil where
    /// the files say nothing but a label, as a run's do.
    func record(_ place: Int) -> QueuePlaceRecord?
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

/// A file as the kernel knows it, whatever path names it: its device and
/// inode. A descriptor of a place opened through `/tmp/check-slots-<uid>`
/// names `/private/tmp/…`, so the place a run holds is told by this, not by
/// its path (task 150).
struct LoadFileID: Hashable, Sendable {
    let device: UInt32
    let inode: UInt64

    init(device: UInt32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    init(_ found: stat) {
        self.init(device: UInt32(truncatingIfNeeded: found.st_dev), inode: UInt64(found.st_ino))
    }
}

extension LoadPlaceFiles {
    /// The files of `places` there are, by vnode; none from a double that
    /// keeps no files.
    func fileIDs(_ places: [Int]) -> Set<LoadFileID> { [] }

    func beyond(_ places: Int) -> [Int] { [] }

    func record(_ place: Int) -> QueuePlaceRecord? { nil }
}

extension DirectoryLoadPlaceFiles {
    /// The files of `places` there are, by vnode, looked at now: a file made
    /// after the last look is found at the next.
    func fileIDs(_ places: [Int]) -> Set<LoadFileID> {
        var found: Set<LoadFileID> = []
        for place in places where place > 0 {
            var info = stat()
            if stat("\(directory)/\(place)", &info) == 0, (info.st_mode & S_IFMT) == S_IFREG {
                found.insert(LoadFileID(info))
            }
        }
        return found
    }

    func beyond(_ places: Int) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.compactMap { name in Int(name).flatMap { String($0) == name && $0 > places ? $0 : nil } }.sorted()
    }
}

/// The files a process has open, by vnode: whether a run of the file queue
/// holds a place's file (task 150).
protocol OpenFileIDReading: Sendable {
    /// The files the process with this identity has open; none when it is
    /// gone or the pid is another process now.
    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID>
}

#if os(macOS)
/// `proc_pidinfo(PROC_PIDLISTFDS)` and `PROC_PIDFDVNODEPATHINFO` of each
/// descriptor, as `CodexSessionNameReader.livePaths` reads them, comparing
/// `vst_dev` and `vst_ino` rather than the path.
struct DarwinOpenFileIDs: OpenFileIDReading {
    init() {}

    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID> {
        let pid = identity.pid
        let sized = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard sized > 0 else { return [] }
        let capacity = Int(sized) / MemoryLayout<proc_fdinfo>.stride + 32
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let listed = descriptors.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard listed > 0 else { return [] }
        let count = min(Int(listed) / MemoryLayout<proc_fdinfo>.stride, capacity)
        var found: Set<LoadFileID> = []
        for index in 0..<count where descriptors[index].proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let read = proc_pidfdinfo(
                pid, descriptors[index].proc_fd, PROC_PIDFDVNODEPATHINFO, &info,
                Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard read > 0 else { continue }
            let stats = info.pvip.vip_vi.vi_stat
            found.insert(LoadFileID(device: stats.vst_dev, inode: stats.vst_ino))
        }
        // Read from whatever holds the pid now: only a process that still
        // has the start time asked for can have been it.
        guard let metadata = try? SystemServices.libprocSystem().processMetadata(pid: pid),
              metadata.identity == identity else { return [] }
        return found
    }
}
#endif
