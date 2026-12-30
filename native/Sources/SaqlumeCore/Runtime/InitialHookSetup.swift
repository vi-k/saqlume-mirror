#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// First-launch setup belongs to the installation, not to helper registration:
/// registration also runs on upgrades and must not undo a removed hook.
enum InitialHookSetup {
    static func isNewInstallation(at directory: URL) -> Bool {
        #if os(Linux)
        // The installation lays `bin` and `places.json` in the data before
        // the helper's first start (task 110): only the mark tells.
        var mark = stat()
        return lstat(directory.appendingPathComponent(markerName).path, &mark) != 0 && errno == ENOENT
        #else
        var status = stat()
        guard lstat(directory.path, &status) == 0 else { return errno == ENOENT }
        guard status.st_mode & S_IFMT == S_IFDIR else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true
        #endif
    }

    /// The mark of a first start that tried to put the hooks in.
    static let markerName = "initial-hooks-attempted"

    /// The mark that the window has yet to add Saqlume's MCP server to Claude
    /// Code (task 624). Left by the first start of a new installation alone:
    /// the helper adds Codex's server with its hooks and only reads Claude's
    /// file (`ClaudeMcpRegistration` in the window says why), so it asks the
    /// window for it by `describe_hooks`.
    static let claudeServerMarkerName = "claude-server-pending"

    /// Whether the window is still asked for Claude's server, [state] being
    /// what stands in Claude's file. Once a server of the name stands there,
    /// ours or another's, the mark goes and never comes back: one the owner
    /// takes out later stays out.
    static func claudeServerPending(in directory: URL, state: MCPServerState?) -> Bool {
        let marker = directory.appendingPathComponent(claudeServerMarkerName)
        guard FileManager.default.fileExists(atPath: marker.path) else { return false }
        if state == .missing { return true }
        settleClaudeServer(in: directory)
        return false
    }

    /// Asks the window no more.
    static func settleClaudeServer(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(claudeServerMarkerName))
    }

    /// The directory's contents distinguish old installations without this marker.
    /// Exclusive creation also gives simultaneous first launches a single winner.
    static func start(
        in directory: URL,
        manager: StableHookManager,
        logger: DiagnosticsLogger
    ) -> Task<Void, Never>? {
        let marker = directory.appendingPathComponent(markerName)
        let descriptor = Libc.open(marker.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            if errno != EEXIST {
                try? logger.log(level: .error, event: "hooks.initial_setup.failed", fields: [
                    "component": .string("hooks"), "reason": .string("marker_unwritable"),
                ])
            }
            return nil
        }
        Libc.close(descriptor)
        // Without the mark the row in the settings offers the server, as ever.
        try? Data().write(to: directory.appendingPathComponent(claudeServerMarkerName))
        return Task.detached {
            publishCompanions(manager: manager, logger: logger, when: "first_launch")
            for vendor in AgentVendor.installationOrder {
                do {
                    try manager.install(vendor: vendor)
                    try? logger.log(level: .info, event: "hooks.initial_setup.installed", fields: [
                        "component": .string("hooks"), "vendor": .string(vendor.rawValue),
                    ])
                } catch {
                    // One unreadable configuration must not stop the other agent
                    // or monitoring. Manual install/repair remains available.
                    try? logger.log(level: .error, event: "hooks.initial_setup.failed", fields: [
                        "component": .string("hooks"), "vendor": .string(vendor.rawValue),
                        "reason": .string(String(describing: type(of: error))),
                    ])
                }
            }
        }
    }

    /// An installation that is not new mends its bridge instead: a build ships
    /// its own `saqlume-hook`, and the published copy is the previous build's
    /// from the moment the helper of the new one starts. The owner used to be
    /// asked to press «Repair» for it after every update; by his word of
    /// 2026-10-08 the helper does it. A failure is only logged — the state
    /// stays what it was, and the panel goes on asking for the press.
    static func mend(
        manager: StableHookManager, folders: AgentFolderBook, logger: DiagnosticsLogger
    ) -> Task<Void, Never> {
        Task.detached { mendNow(manager: manager, folders: folders, logger: logger, when: "start") }
    }

    /// The same for a helper that is already running when its bundle changes
    /// under it. The file is waited out first: it is published once it has
    /// lain unchanged for the whole delay, and a cancelled wait publishes
    /// nothing.
    static func mendWhenSettled(
        source: URL,
        after previous: Task<Void, Never>?,
        settle: Duration,
        manager: StableHookManager,
        folders: AgentFolderBook,
        logger: DiagnosticsLogger
    ) -> Task<Void, Never> {
        Task.detached {
            await previous?.value
            var seen = BridgeSourceStamp(at: source)
            while true {
                do { try await Task.sleep(for: settle) } catch { return }
                let now = BridgeSourceStamp(at: source)
                if now == seen { break }
                seen = now
            }
            guard seen != nil else { return }
            mendNow(manager: manager, folders: folders, logger: logger, when: "bundle_changed")
        }
    }

    /// The usual files first, then every folder of settings of its own where
    /// saqlume's hooks stand (task 590); one that refuses leaves the rest to
    /// mend. Whether the bridge lagged is asked before: the first of them
    /// publishes it.
    private static func mendNow(
        manager: StableHookManager, folders: AgentFolderBook, logger: DiagnosticsLogger, when: String
    ) {
        publishCompanions(manager: manager, logger: logger, when: when)
        let lagged = manager.bridgeLags
        mended(logger: logger, when: when) { try manager.mendBridge() }
        for folder in folders.present {
            mended(folder.vendor, logger: logger, when: when) { try manager.mend(folder, lagged: lagged) }
        }
    }

    private static func mended(
        _ folderOf: AgentVendor? = nil, logger: DiagnosticsLogger, when: String, _ mend: () throws -> Bool
    ) {
        let whose = folderOf.map { ["folder_of": DiagnosticLogValue.string($0.rawValue)] } ?? [:]
        do {
            if try mend() {
                try? logger.log(level: .info, event: "hooks.bridge.mended", fields: [
                    "component": .string("hooks"), "when": .string(when),
                ].merging(whose) { $1 })
            }
        } catch {
            try? logger.log(level: .error, event: "hooks.bridge.mend_failed", fields: [
                "component": .string("hooks"), "when": .string(when),
                "reason": .string(String(describing: type(of: error))),
            ].merging(whose) { $1 })
        }
    }

    /// The MCP server goes wherever the bridge goes, whether or not any hook
    /// stands: an agent may reach Saqlume by its MCP server alone. The load
    /// desk's wrapper goes with it (task 148): scripts run it from there
    /// whatever any hook does. Each is published on its own, so one that
    /// fails leaves the other to go.
    private static func publishCompanions(manager: StableHookManager, logger: DiagnosticsLogger, when: String) {
        publish("mcp", event: "mcp.server", manager.publishMCP, logger: logger, when: when)
        publish("load_desk", event: "load_desk.wrapper", manager.publishRun, logger: logger, when: when)
    }

    private static func publish(
        _ component: String, event: String, _ publish: () throws -> Bool, logger: DiagnosticsLogger, when: String
    ) {
        do {
            if try publish() {
                try? logger.log(level: .info, event: "\(event).published", fields: [
                    "component": .string(component), "when": .string(when),
                ])
            }
        } catch {
            try? logger.log(level: .error, event: "\(event).publish_failed", fields: [
                "component": .string(component), "when": .string(when),
                "reason": .string(String(describing: type(of: error))),
            ])
        }
    }
}

/// What one `stat` says of the bridge in the bundle: enough to tell that the
/// file was replaced or rewritten without reading seven megabytes of it.
struct BridgeSourceStamp: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int

    init?(at url: URL) {
        var status = stat()
        guard stat(url.path, &status) == 0 else { return nil }
        device = status.st_dev
        inode = status.st_ino
        size = status.st_size
        modifiedSeconds = status.st_mtimespec.tv_sec
        modifiedNanoseconds = status.st_mtimespec.tv_nsec
    }
}
