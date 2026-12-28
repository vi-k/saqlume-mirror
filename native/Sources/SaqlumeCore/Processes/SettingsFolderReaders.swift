import Foundation

/// The folder of settings of its own a process was started with: Claude
/// Code's `CLAUDE_CONFIG_DIR`, Codex's `CODEX_HOME`; nil for the usual one.
/// The variables are inherited by everything a session starts, so only the
/// one of the process's own agent counts.
extension EphemeralArguments {
    func settingsFolder(of vendor: AgentVendor) -> String? {
        let folder: String? = switch vendor {
        case .claude: login.configDirectory
        case .codex: codexHome
        case .agy: nil
        }
        return folder.flatMap { $0.hasPrefix("/") ? $0 : nil }
    }
}

/// Reads what a session publishes about itself where it publishes it: in the
/// folder of settings its process was started with, and in the usual one for
/// every other (task 590).
///
/// Which session a process runs is what its hooks' events are placed by. Read
/// in the usual folders alone, one run with a folder of its own had no
/// identifier, and of two such in one project neither could take an event:
/// two accounts in one project is what such folders are for.
final class SettingsFolderReaders: AgentSessionMetadataReading, @unchecked Sendable {
    typealias Make = @Sendable (AgentVendor, URL) -> (any AgentSessionMetadataReading)?

    private struct Place: Hashable {
        let vendor: AgentVendor
        let folder: String
    }

    private let usual: any AgentSessionMetadataReading
    private let arguments: any EphemeralArgumentReading
    private let make: Make
    private let home: URL
    private let lock = NSLock()
    /// The folder of each process, read once: a running one cannot change it.
    private var folders: [ProcessIdentity: String?] = [:]
    private var readers: [Place: any AgentSessionMetadataReading] = [:]
    /// What each folder's server held when it could last be asked.
    private var lastThreads: [Place: [LoadedAgentThread]] = [:]
    static let capacity = 256

    init(
        usual: any AgentSessionMetadataReading,
        arguments: any EphemeralArgumentReading = DarwinEphemeralArgumentReader(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        make: @escaping Make = SettingsFolderReaders.live
    ) {
        self.usual = usual
        self.arguments = arguments
        self.home = home
        self.make = make
    }

    static let live: Make = { vendor, folder in
        switch vendor {
        case .claude:
            DarwinAgentSessionMetadataReader(
                directories: [.claude: folder.appendingPathComponent("sessions", isDirectory: true)])
        case .codex: CodexSessionNameReader(codexHome: folder)
        case .agy: nil
        }
    }

    func metadata(for identity: ProcessIdentity, vendor: AgentVendor) -> AgentSessionMetadata? {
        // A background job's process may carry another folder than the job
        // runs with: what its own does not have, the usual one may.
        place(of: identity, vendor: vendor)
            .flatMap { reader(at: $0)?.metadata(for: identity, vendor: vendor) }
            ?? usual.metadata(for: identity, vendor: vendor)
    }

    func name(ofSession sessionID: String, vendor: AgentVendor) -> String? {
        if let name = usual.name(ofSession: sessionID, vendor: vendor) { return name }
        let others = lock.withLock { readers.filter { $0.key.vendor == vendor }.map(\.value) }
        return others.lazy.compactMap { $0.name(ofSession: sessionID, vendor: vendor) }.first
    }

    func settingsFolder(of identity: ProcessIdentity, vendor: AgentVendor) -> String? {
        place(of: identity, vendor: vendor)?.folder
    }

    /// Each server is asked in its own folder: codex keeps one a folder.
    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        let byPlace = Dictionary(grouping: servers) { place(of: $0, vendor: vendor) }
        guard byPlace.keys.contains(where: { $0 != nil }) else {
            return usual.threads(loadedBy: servers, vendor: vendor)
        }
        var loaded: [LoadedAgentThread] = []
        if let ofUsual = byPlace[nil] {
            guard let threads = usual.threads(loadedBy: ofUsual, vendor: vendor) else { return nil }
            loaded = threads
        }
        for case let (place?, servers) in byPlace {
            // One folder that could not be asked is not to silence the rest.
            let threads = reader(at: place)?.threads(loadedBy: servers, vendor: vendor)?.map {
                var thread = $0
                thread.folder = place.folder
                return thread
            }
            loaded += lock.withLock {
                if let threads { lastThreads[place] = threads }
                return lastThreads[place] ?? []
            }
        }
        return loaded
    }

    private func place(of identity: ProcessIdentity, vendor: AgentVendor) -> Place? {
        guard vendor != .agy else { return nil }
        if let known = lock.withLock({ folders[identity] }) {
            return known.map { Place(vendor: vendor, folder: $0) }
        }
        guard let read = try? arguments.arguments(of: identity) else { return nil }
        // By its real path, as Codex takes it: a window and its server may name
        // one folder in two ways, and the usual one by its name as well.
        let folder = read.settingsFolder(of: vendor)
            .map { AgentFolderRules.real($0) ?? $0 }
            .flatMap { $0 == usualFolder(of: vendor) ? nil : $0 }
        lock.withLock {
            if folders.count >= Self.capacity { folders.removeAll() }
            folders.updateValue(folder, forKey: identity)
        }
        return folder.map { Place(vendor: vendor, folder: $0) }
    }

    private func usualFolder(of vendor: AgentVendor) -> String? {
        AgentFolderRules.usualFolder(of: vendor, home: home).flatMap { AgentFolderRules.real($0.path) }
    }

    private func reader(at place: Place) -> (any AgentSessionMetadataReading)? {
        lock.withLock {
            if let reader = readers[place] { return reader }
            let reader = make(place.vendor, URL(fileURLWithPath: place.folder, isDirectory: true))
            if readers.count >= Self.capacity { readers.removeAll() }
            readers[place] = reader
            return reader
        }
    }
}
