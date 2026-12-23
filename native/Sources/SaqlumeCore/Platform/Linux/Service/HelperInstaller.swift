#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The device and inode of a file: what tells the program a service runs
/// from from the one that lies in `bin` now.
struct FileStamp: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64

    init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    /// The file at [path], links followed; nil when there is none.
    init?(path: String) {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        device = UInt64(status.st_dev)
        inode = UInt64(status.st_ino)
    }
}

/// What the installer works with (task 110, design §4 and §7): the service
/// manager, the probe of the socket and the facts of this process, so that
/// the suites run it on doubles and temporary folders on both systems.
struct InstallerSystem: Sendable {
    var systemd: any SystemdUser
    var probe: any HelperProbing
    var uid: uid_t
    /// The running program's file, as `/proc/self/exe` names it.
    var running: String?
    /// Where its bytes are read: `/proc/self/exe`, which reads them even
    /// when an update renamed another file over the path.
    var runningSource: String
    /// The places of this environment, for an installation that is new.
    var environmentPlaces: HelperPlaces
    /// The file a process runs from: `/proc/<pid>/exe`.
    var executableOf: @Sendable (Int32) -> FileStamp?
    /// What a program says to `--version`.
    var versionOf: @Sendable (String) -> String?
    /// How long a started helper is given to answer.
    var patience: TimeInterval = 30
    var pause: @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    var now: @Sendable () -> Date = { Date() }
    /// What uninstalling does beyond the service manager.
    var hands: any UninstallHands = InertHands()
}

/// `saqlume-helper install` and `status` on Linux (task 110, design §4).
struct HelperInstaller: Sendable {
    let system: InstallerSystem

    /// Why the service cannot be put here at all; nothing was written.
    enum Unsuitable: Error, Equatable {
        case root
        case noSystemctl
        case noManager
        case noSession
        /// The socket's folder is the data's, or inside or around a folder
        /// of the installation's: `XDG_RUNTIME_DIR` and `XDG_DATA_HOME` (or
        /// the state or cache folder) name one place, and removing the
        /// socket's folder would take the data with it (task 110, offer 4).
        case socketAmongData
    }

    /// Why an installation did not finish.
    enum Failure: Error, Equatable {
        case unsuitable(Unsuitable)
        /// The program's path cannot be written into a unit.
        case newlineInPath(String)
        /// A file could not be written: its path and the system's word.
        case write(path: String, reason: String)
        case systemctl(SystemctlFailure)
        /// Another process answers on the socket.
        case foreignHelper(pid: Int32)
        /// Nobody answered: how the service stands and its last exit code.
        case noAnswer(activeState: String, exitStatus: Int32)
    }

    struct Installed: Equatable {
        let version: String?
        let pid: Int32
        let places: HelperPlaces
        /// Whether anything was written or done.
        let changed: Bool
        /// Whether this program was the installed one already.
        let ranFromInstalled: Bool
    }

    var unitURL: (HelperPlaces) -> URL {
        { $0.data.appendingPathComponent(ServiceUnit.name) }
    }

    // MARK: - install

    /// Installs the service, or brings it up to this program. [window], the
    /// window's program, is written into `places.json` for the helper to
    /// know the window by (task 111); nil keeps the one there, so that an
    /// installation from a terminal does not take the window's away.
    func install(window: String? = nil) -> Result<Installed, Failure> {
        if let unsuitable = unsuitable() { return .failure(.unsuitable(unsuitable)) }
        let found = located()
        let places = found.with(window: window ?? found.window)
        if Self.socketIsAmongData(places) { return .failure(.unsuitable(.socketAmongData)) }
        let program = places.binURL.appendingPathComponent(ProgramRole.helperName)
        guard !program.path.contains(where: { $0 == "\n" || $0 == "\r" }) else {
            return .failure(.newlineInPath(program.path))
        }
        do {
            let lock = try Lock(in: places.socketFolder)
            defer { lock.release() }
            return try installLocked(places: places, program: program)
        } catch let failure as Failure {
            return .failure(failure)
        } catch let failure as SystemctlFailure {
            return .failure(.systemctl(failure))
        } catch {
            return .failure(.write(path: places.data.path, reason: "\(error)"))
        }
    }

    /// The checks before the first write (design §4, step 1).
    func unsuitable() -> Unsuitable? {
        if system.uid == 0 { return .root }
        if !system.systemd.isPresent { return .noSystemctl }
        if !system.systemd.answers() { return .noManager }
        if !system.systemd.isActive("graphical-session.target") { return .noSession }
        return nil
    }

    /// The installation's places: the one the enabled unit runs, whatever
    /// this terminal's `XDG_DATA_HOME`; else this environment's.
    ///
    /// Physical paths, links resolved: the service finds its places from
    /// `/proc/self/exe`, which names the file without links, and publishes the
    /// bridge and `saqlume-mcp` there; agents' settings name them so, and a
    /// removal by the path with links would take those lines for another's.
    func located() -> HelperPlaces {
        Self.physical(locatedAsWritten())
    }

    private func locatedAsWritten() -> HelperPlaces {
        let environment = system.environmentPlaces
        guard let shown = try? system.systemd.show(ServiceUnit.name), shown.isLoaded,
              let program = shown.program,
              URL(fileURLWithPath: program).lastPathComponent == ProgramRole.helperName
        else { return installed(environment) }
        if let found = HelperPlaces.installed(executable: program) { return found }
        let bin = URL(fileURLWithPath: program).deletingLastPathComponent()
        guard bin.lastPathComponent == HelperPlaces.binName else { return installed(environment) }
        let data = bin.deletingLastPathComponent()
        return HelperPlaces(
            data: data, logs: environment.logs, socketFolder: environment.socketFolder,
            boxes: data.appendingPathComponent("run", isDirectory: true), cache: environment.cache,
            isInstalled: true)
    }

    /// Whether the socket's folder and a folder the installation keeps are
    /// one, or one holds the other.
    static func socketIsAmongData(_ places: HelperPlaces) -> Bool {
        let socket = places.socketFolder.path
        return ([places.data, places.logs] + (places.cache.map { [$0] } ?? [])).contains { folder in
            let kept = folder.path
            return socket == kept || socket.hasPrefix(kept + "/") || kept.hasPrefix(socket + "/")
        }
    }

    static func physical(_ places: HelperPlaces) -> HelperPlaces {
        HelperPlaces(
            data: physical(places.data), logs: physical(places.logs), socketFolder: physical(places.socketFolder),
            boxes: physical(places.boxes), cache: places.cache.map(physical), isInstalled: places.isInstalled,
            window: places.window)
    }

    /// [url] with the links of its longest existing part resolved; what does
    /// not exist yet is kept as it is written.
    static func physical(_ url: URL) -> URL {
        var head = url
        var rest: [String] = []
        while true {
            if let resolved = realpath(head.path, nil) {
                defer { free(resolved) }
                var result = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
                for name in rest.reversed() { result.appendPathComponent(name, isDirectory: true) }
                return result
            }
            guard head.path != "/", !head.path.isEmpty else { return url }
            rest.append(head.lastPathComponent)
            head = head.deletingLastPathComponent()
        }
    }

    private func installed(_ places: HelperPlaces) -> HelperPlaces {
        HelperPlaces(
            data: places.data, logs: places.logs, socketFolder: places.socketFolder, boxes: places.boxes,
            cache: places.cache, isInstalled: true, window: places.window)
    }

    private func installLocked(places: HelperPlaces, program: URL) throws -> Result<Installed, Failure> {
        let ranFromInstalled = system.running.map { FileStamp(path: $0) == FileStamp(path: program.path) } ?? false
        try makeFolder(places.binURL)
        let programChanged = ranFromInstalled ? false : try placeProgram(at: program)
        let linksChanged = try !RoleLinks.lay(in: places.binURL).isEmpty
        let placesChanged = try writeIfDifferent(placesJSON(places), to: places.placesFileURL)
        let unit = unitURL(places)
        let unitText: String
        do {
            unitText = try ServiceUnit.text(program: program.path, off: places.serviceOffURL.path)
        } catch {
            throw Failure.newlineInPath(program.path)
        }
        let unitChanged = try writeIfDifferent(Data(unitText.utf8), to: unit)
        // Registered again: the mark of `unregister` goes before the start,
        // or the unit's condition would keep the service down (task 415).
        let wasOff = try removeServiceOff(places)

        var shown = try system.systemd.show(ServiceUnit.name)
        var acted = false
        if !shown.isEnabled {
            try system.systemd.enable(path: unit.path)
            acted = true
        }
        if unitChanged || acted {
            try system.systemd.daemonReload()
            acted = true
        }
        if acted { shown = try system.systemd.show(ServiceUnit.name) }
        let stale = shown.isRunning && system.executableOf(shown.mainPID) != FileStamp(path: program.path)
        if programChanged || placesChanged || unitChanged || wasOff || !shown.isRunning || stale {
            try system.systemd.restart(ServiceUnit.name)
            acted = true
        }
        let changed = programChanged || linksChanged || placesChanged || unitChanged || wasOff || acted
        switch awaitAnswer(places: places) {
        case let .success(answer):
            return .success(Installed(
                version: answer.version, pid: answer.pid, places: places, changed: changed,
                ranFromInstalled: ranFromInstalled))
        case let .failure(failure):
            return .failure(failure)
        }
    }

    /// Waits for the service's own process to answer on the socket: the pid
    /// the kernel names on the connection is the service's main pid.
    func awaitAnswer(places: HelperPlaces) -> Result<HelperAnswer, Failure> {
        let deadline = system.now().addingTimeInterval(system.patience)
        var foreign: Int32?
        var shown = ServiceShow()
        while true {
            shown = (try? system.systemd.show(ServiceUnit.name)) ?? ServiceShow()
            if let answer = system.probe.ask(socket: places.socketURL) {
                if shown.mainPID > 0, answer.pid == shown.mainPID { return .success(answer) }
                foreign = answer.pid
            }
            if system.now() >= deadline { break }
            system.pause(0.25)
        }
        if let foreign { return .failure(.foreignHelper(pid: foreign)) }
        return .failure(.noAnswer(activeState: shown.activeState, exitStatus: shown.execMainStatus))
    }

    // MARK: - status

    enum State: String, Equatable {
        case running, stopped, failed
        case notInstalled = "not_installed"
        /// The unit stays, and its condition keeps the service down
        /// (`unregister`, task 415).
        case unregistered
        /// systemd did not say how the unit stands. Not «not installed»:
        /// the window takes that for a first install and installs, which
        /// would bring back a service the owner unregistered (review of the
        /// design of task 430, round 2, finding 1).
        case unknown
    }

    struct Status: Equatable {
        let state: State
        let version: String?
        let pid: Int32?
        let places: HelperPlaces?
        /// Why it is not running, in the command's words' terms.
        let reason: String?
    }

    func status() -> Status {
        guard system.systemd.isPresent else {
            return Status(state: .notInstalled, version: nil, pid: nil, places: nil, reason: "no_systemctl")
        }
        let shown: ServiceShow
        do {
            shown = try system.systemd.show(ServiceUnit.name)
        } catch {
            return Status(state: .unknown, version: nil, pid: nil, places: nil, reason: "systemctl_show_failed")
        }
        guard shown.isLoaded, let program = shown.program
        else { return Status(state: .notInstalled, version: nil, pid: nil, places: nil, reason: nil) }
        let places = located()
        if shown.isRunning, let answer = system.probe.ask(socket: places.socketURL), answer.pid == shown.mainPID {
            return Status(state: .running, version: answer.version, pid: answer.pid, places: places, reason: nil)
        }
        let version = system.versionOf(program)
        if !shown.isRunning, FileManager.default.fileExists(atPath: places.serviceOffURL.path) {
            return Status(state: .unregistered, version: version, pid: nil, places: places, reason: nil)
        }
        if shown.isFailed {
            return Status(
                state: .failed, version: version, pid: nil, places: places,
                reason: "exit_\(shown.execMainStatus)")
        }
        if shown.isRunning {
            return Status(state: .running, version: version, pid: shown.mainPID, places: places, reason: "no_answer")
        }
        return Status(state: .stopped, version: version, pid: nil, places: places, reason: nil)
    }

    // MARK: - Files

    func placesJSON(_ places: HelperPlaces) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(places.placesFile()) + Data("\n".utf8)
    }

    /// Copies the running program to [target] when the bytes there are not
    /// its own: through a file beside it, synced, with the program's time of
    /// change, by which the helper names when it was built, and renamed over
    /// the old one, whose running processes keep it.
    func placeProgram(at target: URL) throws -> Bool {
        let source = system.runningSource
        guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: source), options: .alwaysMapped) else {
            throw Failure.write(path: target.path, reason: "cannot read the running program at \(source)")
        }
        var lstatus = stat()
        if lstat(target.path, &lstatus) == 0, lstatus.st_mode & S_IFMT == S_IFREG,
           let present = try? Data(contentsOf: target, options: .alwaysMapped), present == bytes {
            return false
        }
        var sourceStatus = stat()
        guard stat(source, &sourceStatus) == 0 else {
            throw Failure.write(path: target.path, reason: String(cString: strerror(errno)))
        }
        let staged = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).stage-\(UUID().uuidString)")
        let descriptor = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o755)
        guard descriptor >= 0 else { throw Failure.write(path: staged.path, reason: String(cString: strerror(errno))) }
        var renamed = false
        defer { if !renamed { unlink(staged.path) } }
        let written = bytes.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let count = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        let reason = String(cString: strerror(errno))
        guard written, fchmod(descriptor, 0o755) == 0 else {
            close(descriptor)
            throw Failure.write(path: staged.path, reason: reason)
        }
        var times = [timespec(tv_sec: 0, tv_nsec: Self.timeOmitted), sourceStatus.st_mtimespec]
        guard futimens(descriptor, &times) == 0, fsync(descriptor) == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw Failure.write(path: staged.path, reason: reason)
        }
        close(descriptor)
        guard rename(staged.path, target.path) == 0 else {
            throw Failure.write(path: target.path, reason: String(cString: strerror(errno)))
        }
        renamed = true
        return true
    }

    /// `UTIME_OMIT`, a macro Swift does not see on Linux: `(1 << 30) - 2`.
    #if os(Linux)
    static let timeOmitted = (1 << 30) - 2
    #else
    static let timeOmitted = Int(UTIME_OMIT)
    #endif

    /// Takes away the mark of `unregister`; whether it was there.
    func removeServiceOff(_ places: HelperPlaces) throws -> Bool {
        var status = stat()
        guard lstat(places.serviceOffURL.path, &status) == 0 else { return false }
        do {
            try FileManager.default.removeItem(at: places.serviceOffURL)
        } catch {
            throw Failure.write(path: places.serviceOffURL.path, reason: error.localizedDescription)
        }
        return true
    }

    /// Writes [data] to [url] by a rename, when the file says something else.
    func writeIfDifferent(_ data: Data, to url: URL) throws -> Bool {
        if (try? Data(contentsOf: url)) == data { return false }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw Failure.write(path: url.path, reason: error.localizedDescription)
        }
        return true
    }

    func makeFolder(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw Failure.write(path: url.path, reason: error.localizedDescription)
        }
    }

    /// Two installations at once go one after the other: a lock in the
    /// socket's folder.
    struct Lock {
        let descriptor: Int32

        init(in folder: URL) throws {
            try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let path = folder.appendingPathComponent("install.lock").path
            descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw Failure.write(path: path, reason: String(cString: strerror(errno))) }
            while flock(descriptor, LOCK_EX) != 0 {
                guard errno == EINTR else {
                    let reason = String(cString: strerror(errno))
                    close(descriptor)
                    throw Failure.write(path: path, reason: reason)
                }
            }
        }

        func release() {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
    }
}
