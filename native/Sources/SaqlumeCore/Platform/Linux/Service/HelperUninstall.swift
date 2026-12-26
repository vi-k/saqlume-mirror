#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What uninstalling does with its hands beyond the service manager (task
/// 110, design §4): the helper's route or its own removal of the hooks and
/// the token, Claude Code's MCP server, the Trash. A protocol, so that the
/// suites run the order on doubles.
protocol UninstallHands: Sendable {
    /// `remove_integrations` asked of the running helper: what of Telegram
    /// may be left (`telegram_left`), or nil.
    func askHelperToRemove(socket: URL) throws -> String?
    /// The same without a helper: the hooks of every agent, Codex's MCP
    /// server, the channel written off, the token and the binding.
    func removeWithoutHelper(places: HelperPlaces) throws -> String?
    /// Whether Claude Code's MCP server `saqlume` is ours (`installed`).
    func claudeServerState(serverURL: URL) -> MCPServerState
    /// `claude mcp remove --scope user saqlume`; how it went.
    func removeClaudeServer() -> ClaudeServerRemoval
    /// Refuses before anything moves when one of [urls] cannot go to the
    /// Trash by a rename.
    func checkTrash(_ urls: [URL]) throws
    /// Moves [url] to the desktop's Trash.
    func trash(_ url: URL) throws
}

enum ClaudeServerRemoval: Equatable, Sendable {
    case ran(code: Int32)
    case noClaude
    case timedOut
}

/// Hands that do nothing: a case about the service alone.
struct InertHands: UninstallHands {
    func askHelperToRemove(socket _: URL) throws -> String? { nil }
    func removeWithoutHelper(places _: HelperPlaces) throws -> String? { nil }
    func claudeServerState(serverURL _: URL) -> MCPServerState { .missing }
    func removeClaudeServer() -> ClaudeServerRemoval { .noClaude }
    func checkTrash(_: [URL]) throws {}
    func trash(_: URL) throws {}
}

extension HelperInstaller {
    enum UninstallFailure: Error, Equatable {
        case unsuitable(Unsuitable)
        /// The hooks or the token could not be taken out: the system's word.
        case integrations(String)
        case systemctl(SystemctlFailure)
        case remove(path: String, reason: String)
        /// The Trash is on another file system than [path].
        case trashElsewhere(path: String)
        case trash(path: String, reason: String)
    }

    enum ClaudeServer: Equatable {
        /// Not ours, or not there: left alone.
        case untouched
        case removed
        /// Ours, and still there after `claude mcp remove`.
        case left
    }

    struct Uninstalled: Equatable {
        let places: HelperPlaces
        /// Whether there was anything to remove.
        let wasInstalled: Bool
        let telegramLeft: String?
        let claudeServer: ClaudeServer
        let trashed: Bool
    }

    /// `saqlume-helper uninstall [--data-to-trash]`: the integrations, the
    /// service, the programs; the data stays, or goes to the Trash. A step
    /// that fails stops the ones after it; running it again goes on.
    func uninstall(dataToTrash: Bool) -> Result<Uninstalled, UninstallFailure> {
        if system.uid == 0 { return .failure(.unsuitable(.root)) }
        if !system.systemd.isPresent { return .failure(.unsuitable(.noSystemctl)) }
        if !system.systemd.answers() { return .failure(.unsuitable(.noManager)) }
        let places = located()
        if Self.socketIsAmongData(places) { return .failure(.unsuitable(.socketAmongData)) }
        let hands = system.hands
        do {
            let shown = try system.systemd.show(ServiceUnit.name)
            let manager = FileManager.default
            let wasInstalled = shown.isLoaded || manager.fileExists(atPath: places.binURL.path)
                || manager.fileExists(atPath: unitURL(places).path)
            guard wasInstalled || dataToTrash else {
                return .success(Uninstalled(
                    places: places, wasInstalled: false, telegramLeft: nil, claudeServer: .untouched, trashed: false))
            }
            if dataToTrash { try hands.checkTrash(places.trashable) }

            // 1. The integrations: by the helper when it answers, else here.
            var telegramLeft: String?
            do {
                if shown.isRunning, let answer = system.probe.ask(socket: places.socketURL),
                   answer.pid == shown.mainPID {
                    telegramLeft = try hands.askHelperToRemove(socket: places.socketURL)
                } else if wasInstalled {
                    telegramLeft = try hands.removeWithoutHelper(places: places)
                }
            } catch {
                throw UninstallFailure.integrations("\(error)")
            }
            let mcp = places.binURL.appendingPathComponent("saqlume-mcp")
            var claude = ClaudeServer.untouched
            if hands.claudeServerState(serverURL: mcp) == .installed {
                _ = hands.removeClaudeServer()
                // Judged by the file read again, not by the code.
                claude = hands.claudeServerState(serverURL: mcp) == .installed ? .left : .removed
            }

            // 2. The service: stopped while it is still loaded, then its
            // links go (SystemdUser.disable says why not `disable --now`).
            if shown.isLoaded { try system.systemd.stop(ServiceUnit.name) }
            if shown.isLoaded || shown.isEnabled { try system.systemd.disable(ServiceUnit.name) }
            try removeItem(unitURL(places))
            try removeItem(places.serviceOffURL)
            if shown.isLoaded || shown.isEnabled { try system.systemd.daemonReload() }
            if (try? system.systemd.show(ServiceUnit.name))?.isFailed == true {
                try system.systemd.resetFailed(ServiceUnit.name)
            }

            // 3. The programs and the socket's folder.
            try removeItem(places.binURL)
            try removeItem(places.placesFileURL)
            try removeItem(places.socketFolder)

            // 4. The data, on the word.
            if dataToTrash {
                for url in places.trashable where manager.fileExists(atPath: url.path) {
                    do {
                        try hands.trash(url)
                    } catch let failure as UninstallFailure {
                        throw failure
                    } catch {
                        throw UninstallFailure.trash(path: url.path, reason: "\(error)")
                    }
                }
            }
            return .success(Uninstalled(
                places: places, wasInstalled: wasInstalled, telegramLeft: telegramLeft, claudeServer: claude,
                trashed: dataToTrash))
        } catch let failure as UninstallFailure {
            return .failure(failure)
        } catch let failure as SystemctlFailure {
            return .failure(.systemctl(failure))
        } catch {
            return .failure(.remove(path: places.data.path, reason: "\(error)"))
        }
    }

    private func removeItem(_ url: URL) throws {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw UninstallFailure.remove(path: url.path, reason: error.localizedDescription)
        }
    }
}

extension HelperPlaces {
    /// What `--data-to-trash` takes: the data, the journal, the caches.
    var trashable: [URL] {
        [data, logs] + (cache.map { [$0] } ?? [])
    }
}

/// The desktop's Trash in the home (FreeDesktop's Trash specification):
/// `Trash/files/<name>` and `Trash/info/<name>.trashinfo` under
/// `$XDG_DATA_HOME`. A folder on another file system is refused, not
/// copied: the specification gives such a folder a Trash of its own, which
/// file managers do not all show.
struct FreedesktopTrash: Sendable {
    let root: URL
    var deviceOf: @Sendable (String) -> UInt64? = { path in
        var status = stat()
        return lstat(path, &status) == 0 ? UInt64(status.st_dev) : nil
    }
    var now: @Sendable () -> Date = { Date() }

    init(dataHome: URL) {
        root = dataHome.appendingPathComponent("Trash", isDirectory: true)
    }

    /// Refuses before anything moves when one of [urls] would leave its
    /// file system.
    func check(_ urls: [URL]) throws {
        let home = deviceOf(root.path) ?? deviceOf(root.deletingLastPathComponent().path)
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            guard let device = deviceOf(url.path), device == home else {
                throw HelperInstaller.UninstallFailure.trashElsewhere(path: url.path)
            }
        }
    }

    func move(_ url: URL) throws {
        let files = root.appendingPathComponent("files", isDirectory: true)
        let info = root.appendingPathComponent("info", isDirectory: true)
        for folder in [files, info] {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let base = url.lastPathComponent
        var attempt = 1
        while true {
            let name = attempt == 1 ? base : "\(base).\(attempt)"
            let infoURL = info.appendingPathComponent(name + ".trashinfo")
            // The info file first, made exclusively: it is what reserves the name.
            let descriptor = open(infoURL.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            if descriptor < 0 {
                guard errno == EEXIST else {
                    throw HelperInstaller.UninstallFailure.trash(path: url.path, reason: String(cString: strerror(errno)))
                }
                attempt += 1
                continue
            }
            let text = Data(trashInfo(for: url).utf8)
            _ = text.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            close(descriptor)
            guard rename(url.path, files.appendingPathComponent(name).path) == 0 else {
                let reason = String(cString: strerror(errno))
                unlink(infoURL.path)
                throw HelperInstaller.UninstallFailure.trash(path: url.path, reason: reason)
            }
            return
        }
    }

    func trashInfo(for url: URL) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "%"))
        let path = url.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? url.path
        return "[Trash Info]\nPath=\(path)\nDeletionDate=\(formatter.string(from: now()))\n"
    }
}

/// The hands for real.
struct LiveUninstallHands: UninstallHands {
    let trashBin: FreedesktopTrash
    var home = FileManager.default.homeDirectoryForCurrentUser
    /// The token's store of an installation: the one its helper keeps, named
    /// by the installation found, not by the copy this command runs from.
    var credentials: @Sendable (HelperPlaces) -> KeychainStore = {
        LiveHelperDaemon.installedCredentialStore(baseDirectory: $0.data, installed: $0)
    }
    private var editor: HookConfigurationEditor { HookConfigurationEditor(homeDirectory: home) }

    func askHelperToRemove(socket: URL) throws -> String? {
        let line = UnixSocketHelperLine(socketURL: socket, client: "saqlume-helper-uninstall")
        let answer = try line.askBlocking("remove_integrations", [:], patience: .seconds(60))
        guard case let .object(payload) = answer, case let .string(left)? = payload["telegram_left"] else { return nil }
        return left
    }

    func removeWithoutHelper(places: HelperPlaces) throws -> String? {
        let manager = StableHookManager(
            bridgeURL: places.binURL.appendingPathComponent("saqlume-hook"), roleLinks: true, editor: editor)
        for vendor in AgentVendor.installationOrder {
            try manager.remove(vendor: vendor)
        }
        // In both files, the one from before the settings file too: whether
        // the settings were moved is not to matter here.
        let telegram = "telegram.on"
        var wasEnabled = SettingsReading.effective(data: places.data).value(of: telegram) == .flag(true)
        if wasEnabled {
            try SettingsStore(data: places.data).change { SettingsFile.replacing(telegram, with: nil, in: $0) }
        }
        let files = HelperStateFile(data: places.data)
        if var former = try? files.readFormer(), former.telegramEnabled {
            wasEnabled = true
            former.telegramEnabled = false
            try files.writeFormer(former, atMost: HelperStateFile.maximumBytes)
        }
        return try Self.removeTelegram(from: credentials(places), wasEnabled: wasEnabled)
    }

    /// The same rules as the helper's route (`removeTelegramForUninstall`).
    static func removeTelegram(from store: KeychainStore, wasEnabled: Bool) throws -> String? {
        var left: String?
        do {
            try store.checkWritable()
        } catch KeychainStoreError.locked {
            left = "locked"
        } catch KeychainStoreError.unavailable {
            return wasEnabled ? "unavailable" : nil
        }
        do {
            try store.removeToken()
            try store.removeBindingValue()
        } catch KeychainStoreError.locked {
            left = "locked"
        } catch KeychainStoreError.unavailable {
            return wasEnabled ? "unavailable" : left
        }
        return left
    }

    func claudeServerState(serverURL: URL) -> MCPServerState {
        editor.serverState(vendor: .claude, serverURL: serverURL)
    }

    /// `claude` where the window looks for it: `~/.local/bin/claude`, then
    /// the login shell's `PATH`.
    func removeClaudeServer() -> ClaudeServerRemoval {
        guard let claude = Self.findClaude() else { return .noClaude }
        guard let result = try? ChildRun.run(
            claude, ["mcp", "remove", "--scope", "user", "saqlume"], patience: 30)
        else { return .timedOut }
        return .ran(code: result.code)
    }

    static func findClaude() -> String? {
        let local = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/claude").path
        if FileManager.default.isExecutableFile(atPath: local) { return local }
        for folder in (TerminalPath().path() ?? "").split(separator: ":") {
            let candidate = "\(folder)/claude"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    func checkTrash(_ urls: [URL]) throws { try trashBin.check(urls) }
    func trash(_ url: URL) throws { try trashBin.move(url) }
}
