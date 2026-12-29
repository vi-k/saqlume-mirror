#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

protocol HookConfigurationEditing {
    func installedVendors(bridgeURL: URL) throws -> Set<AgentVendor>
    func inspect(vendor: AgentVendor, bridgeURL: URL) -> HookConfigurationReading
    func install(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnInstall) throws
    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnRemove) throws
    func serverState(vendor: AgentVendor, serverURL: URL) -> MCPServerState
    func installServer(vendor: AgentVendor, serverURL: URL) throws
    func removeServer(vendor: AgentVendor, serverURL: URL) throws

    /// One short word for «the hook configurations are what they were».
    ///
    /// Travels on every snapshot so the panel can ask what stands in them when
    /// something moved, and only then: the answer itself costs four files and
    /// the fingerprint of a seven-megabyte bridge, which is why it is asked for
    /// rather than streamed.
    func configurationStamp() -> String
}

extension HookConfigurationEditing {
    func installedVendors(bridgeURL _: URL) throws -> Set<AgentVendor> { [] }

    /// A double that models no files has nothing that can move.
    func configurationStamp() -> String { "" }

    /// A double that does not model configuration files says nothing stands in
    /// them, which is what a test about publishing the bridge means by silence.
    func inspect(vendor _: AgentVendor, bridgeURL _: URL) -> HookConfigurationReading {
        HookConfigurationReading(state: .absent, configPath: "")
    }

    /// A double about hooks has no server in it to speak of.
    func serverState(vendor _: AgentVendor, serverURL _: URL) -> MCPServerState { .unsupported }
    func installServer(vendor _: AgentVendor, serverURL _: URL) throws {}
    func removeServer(vendor _: AgentVendor, serverURL _: URL) throws {}
}

extension HookConfigurationEditor: HookConfigurationEditing {}

enum StableHookError: Error, Equatable, Sendable {
    case unavailable
    case unsafeArtifact
    case prewarmFailed
    case identityChanged
    case copyFailed
    case rollbackFailed
}

struct StableHookManager: @unchecked Sendable {
    typealias Prewarm = @Sendable (URL) throws -> Int32

    private struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private let sourceURL: URL
    private let bridgeURL: URL
    private let editor: any HookConfigurationEditing
    private let prewarm: Prewarm
    /// Whether the programs beside the bridge are links to one file
    /// (`RoleLinks`, Linux, task 110): the bridge is then a link of ours,
    /// missing links are laid again before anything is published, and the
    /// links of the routine commands are `RoleLinks`' too.
    private let roleLinks: Bool

    init(
        bridgeURL: URL,
        roleLinks: Bool = false,
        editor: any HookConfigurationEditing = HookConfigurationEditor(),
        prewarm: @escaping Prewarm = { try StableHookManager.runSilentPrewarm($0) }
    ) {
        sourceURL = bridgeURL
        self.bridgeURL = bridgeURL
        self.roleLinks = roleLinks
        self.editor = editor
        self.prewarm = prewarm
    }


    init(
        sourceURL: URL,
        destinationURL: URL,
        editor: any HookConfigurationEditing = HookConfigurationEditor(),
        prewarm: @escaping Prewarm = { try StableHookManager.runSilentPrewarm($0) }
    ) {
        self.sourceURL = sourceURL
        bridgeURL = destinationURL
        roleLinks = false
        self.editor = editor
        self.prewarm = prewarm
    }

    private init(_ usual: StableHookManager, editor: any HookConfigurationEditing) {
        sourceURL = usual.sourceURL
        bridgeURL = usual.bridgeURL
        roleLinks = usual.roleLinks
        prewarm = usual.prewarm
        self.editor = editor
    }

    /// The same bridge for the hooks of one agent in a folder of settings of
    /// its own (task 590): the usual files are none of its business.
    func on(_ folder: AgentFolder) -> StableHookManager {
        StableHookManager(self, editor: HookConfigurationEditor(folder: folder.url, of: folder.vendor))
    }

    /// Lays the role links that are missing (`RoleLinks`); true when one was.
    /// Nothing without them: so «Repair» brings back a bridge someone deleted.
    private func layRoleLinks() throws -> Bool {
        guard roleLinks else { return false }
        return try !RoleLinks.lay(in: bridgeURL.deletingLastPathComponent()).isEmpty
    }

    /// Installing is also repairing: the write is idempotent, and it republishes
    /// the bridge whenever the published one is not the one this build ships. The
    /// two used to be separate names for this same call, which is how the panel
    /// came to offer two buttons that did one thing.
    ///
    /// The same press puts Saqlume's MCP server beside the hook, published
    /// first: a configuration naming a file that is not there would have the
    /// agent fail to start it at every session.
    ///
    /// This is the owner's press — on a row, or the first launch of a new
    /// installation — and for Claude Code it wraps his status line. A press
    /// on another vendor's row leaves Claude's line as it stands.
    func install(vendor: AgentVendor) throws {
        _ = try layRoleLinks()
        try activate(vendor: vendor, statusLine: .wrap)
        _ = try publishMCP()
        if try optionalIdentity(at: mcpURL) != nil {
            try editor.installServer(vendor: vendor, serverURL: mcpURL)
        }
    }

    /// What the owner would be told about this vendor's hook without touching it.
    ///
    /// The configuration half comes from the editor; the bridge half is this
    /// type's own, because publishing it is. A hook that is not installed says
    /// only that: a complaint about the bridge under a hook that does not exist
    /// would put «Repair» where «Install» belongs.
    func state(vendor: AgentVendor) -> HookState {
        let reading = editor.inspect(vendor: vendor, bridgeURL: bridgeURL)
        let mcp = editor.serverState(vendor: vendor, serverURL: mcpURL)
        guard reading.state == .ready || reading.state == .needsRepair else {
            return HookState(
                vendor: vendor,
                state: reading.state,
                reasons: reading.reasons,
                configPath: reading.configPath,
                mcp: mcp
            )
        }
        let reasons = Self.ordered(reading.reasons + bridgeReasons())
        return HookState(
            vendor: vendor,
            state: reasons.isEmpty ? .ready : .needsRepair,
            reasons: reasons,
            configPath: reading.configPath,
            mcp: mcp
        )
    }

    /// Publishes this build's bridge when the one the installed hooks call is
    /// not it. True when something was published.
    ///
    /// Asked of every vendor's state rather than of the file: a bridge is
    /// faulted only under a hook that stands, so one whose hooks the owner
    /// removed is left as it lies, and a vendor he removed gets nothing back —
    /// publishing rewrites the configurations that are installed and no other.
    ///
    /// Nor is it his press: Claude Code's status line stays as he left it.
    /// A line of his is not wrapped — the row goes on asking for the one
    /// press that does — and ours is not given back; ours naming another
    /// bridge is only moved to this one.
    ///
    /// A guard a former build did not know goes in too, under a bridge that
    /// is this build's already (tasks 509, 579 and 612): on Linux the bridge is
    /// the program itself and never lags behind, and on a Mac the helper of the former
    /// build may publish the new bridge before it goes, with the entries it
    /// knows.
    func mendBridge() throws -> Bool {
        var mended = try layRoleLinks()
        let faults: Set<HookRepairReason> = [.bridgeMissing, .bridgeStale]
        if let vendor = AgentVendor.installationOrder.first(where: {
            !faults.isDisjoint(with: state(vendor: $0).reasons)
        }) {
            try activate(vendor: vendor, statusLine: .repathOurs)
            mended = true
        }
        var refusal: (any Error)?
        let unknown: Set<HookRepairReason> = [.trackerGuardMissing, .fileGuardMissing, .taskGuardMissing]
        for vendor in AgentVendor.installationOrder
            where !unknown.isDisjoint(with: state(vendor: vendor).reasons) && !hooksTurnedOff(vendor) {
            do {
                try activate(vendor: vendor, statusLine: .repathOurs)
                mended = true
            } catch {
                // One vendor's file that refuses leaves the other's to write.
                refusal = refusal ?? error
            }
        }
        if let refusal { throw refusal }
        return mended
    }

    /// Whether the published bridge is not this build's, whoever's hooks call
    /// it: asked before a mend, for the folders beside the usual files.
    var bridgeLags: Bool { !bridgeReasons().isEmpty }

    /// Mends the hooks of [folder] where they stand, and nowhere else. Where
    /// the bridge [lagged], they are all written again, as its publishing
    /// writes the usual ones; otherwise only a guard a former build did not
    /// know goes in. True when something was written.
    func mend(_ folder: AgentFolder, lagged: Bool) throws -> Bool {
        let manager = on(folder)
        let state = manager.state(vendor: folder.vendor).state
        guard state == .ready || state == .needsRepair, !folder.linksHooks else { return false }
        guard lagged, !manager.hooksTurnedOff(folder.vendor) else { return try manager.mendBridge() }
        try manager.activate(vendor: folder.vendor, statusLine: .repathOurs)
        return true
    }

    /// Whether the user switched this vendor's hooks off in its own settings.
    /// Writing the entries switches them on again (`installCodex`), which only
    /// a press on that vendor's row may do.
    private func hooksTurnedOff(_ vendor: AgentVendor) -> Bool {
        state(vendor: vendor).reasons.contains(.hooksDisabledInConfig)
    }

    private func bridgeReasons() -> [HookRepairReason] {
        guard let published = try? optionalIdentity(at: bridgeURL), published != nil else {
            return [.bridgeMissing]
        }
        // In the one-file arrangement the bridge is the shipped file, so there is
        // nothing for it to lag behind.
        guard sourceURL != bridgeURL else { return [] }
        guard let matches = try? fingerprint(sourceURL) == fingerprint(bridgeURL) else {
            // The bundle is where this helper runs from. If its copy cannot be
            // read, the owner is not the one who can act on that, and inventing a
            // fault out of it would send him pressing a button that cannot help.
            return []
        }
        return matches ? [] : [.bridgeStale]
    }

    /// In the order the vocabulary declares them, so the panel prints them
    /// without sorting and two runs read the same.
    private static func ordered(_ reasons: [HookRepairReason]) -> [HookRepairReason] {
        HookRepairReason.allCases.filter(Set(reasons).contains)
    }

    /// The hook and the server beside it, as one press installed them, and
    /// for Claude Code its status line given back.
    func remove(vendor: AgentVendor) throws {
        try editor.remove(vendor: vendor, bridgeURL: bridgeURL, statusLine: .unwrap)
        try editor.removeServer(vendor: vendor, serverURL: mcpURL)
    }

    /// Takes what is saqlume's out of [folder]. One with no hooks of ours is
    /// not gone through as if it had some: Codex's `hooks` switch there is the
    /// user's (`disablingHooks`).
    func remove(from folder: AgentFolder) throws {
        let manager = on(folder)
        let found = manager.state(vendor: folder.vendor)
        if found.state != .absent, !folder.linksHooks {
            try manager.remove(vendor: folder.vendor)
        } else if found.mcp == .installed {
            try manager.editor.removeServer(vendor: folder.vendor, serverURL: mcpURL)
        }
    }

    /// The same for every one of [folders], for the removal of saqlume, and
    /// the paths of those where something of ours may be left: a file that
    /// cannot be read in one is not to keep saqlume on the machine, nor its
    /// hooks in the others.
    func removeAll(in folders: [AgentFolder]) -> [String] {
        folders.filter { folder in
            do {
                try remove(from: folder)
                return false
            } catch {
                // The hooks could not go; the server is in a file of its own.
                try? on(folder).editor.removeServer(vendor: folder.vendor, serverURL: mcpURL)
                return true
            }
        }.map(\.path)
    }

    /// Where agents' MCP configurations find `saqlume-mcp`: beside the
    /// bridge, for the same reason — the bundle may be moved or replaced, and
    /// a configuration pointing into it would break with it.
    var mcpURL: URL {
        bridgeURL.deletingLastPathComponent().appendingPathComponent("saqlume-mcp")
    }

    /// `mcpURL`'s path while a `saqlume-mcp` stands there, nil otherwise: what
    /// `describe_hooks` tells the window to write Claude's server with. A file
    /// that cannot be looked at counts as none, as `install` would not put a
    /// server beside the hook either.
    func publishedMCPPath() -> String? {
        (try? optionalIdentity(at: mcpURL)) != nil ? mcpURL.path : nil
    }

    /// Publishes this build's `saqlume-mcp` at `mcpURL` when the copy there is
    /// not it. True when something was published.
    ///
    /// Unlike the bridge, nothing is rewired around it: a configuration names
    /// the path and never the file, and a server that is running keeps the
    /// file it started from when a new one is renamed over it. A build that
    /// ships none — the helper alone, as the cases build it — publishes none.
    ///
    /// `saqlume-run-routine` goes with it (task 84): a link to it, by name,
    /// in the same folder, and `saqlume-run-periodic`, its name before task
    /// 393, beside it.
    func publishMCP() throws -> Bool {
        if roleLinks { return try layRoleLinks() }
        let published = try publishCompanion(at: mcpURL)
        let linked = try linkRunCommand(at: runCommandURL)
        let formerLinked = try linkRunCommand(at: formerRunCommandURL)
        return published || linked || formerLinked
    }

    /// Where scripts find `saqlume-run`, the load desk's wrapper (task 148):
    /// beside the bridge, at a path no rebuild or move of the app changes.
    /// Its name and place are what other projects' scripts lean on, so they
    /// stay as they are.
    var runURL: URL {
        bridgeURL.deletingLastPathComponent().appendingPathComponent("saqlume-run")
    }

    /// Where the helper finds `saqlume-run` to keep a periodic command with
    /// (task 357): published, where no update touches the file of one that
    /// runs, else as shipped, for a helper that publishes nothing.
    var keeperURLs: [URL] {
        [runURL, sourceURL.deletingLastPathComponent().appendingPathComponent(runURL.lastPathComponent)]
    }

    /// Publishes this build's `saqlume-run` at `runURL` when the copy there is
    /// not it, as `publishMCP` does the server: a wrapper that is running
    /// keeps the file it started from. True when something was published.
    func publishRun() throws -> Bool {
        if roleLinks { return try layRoleLinks() }
        return try publishCompanion(at: runURL)
    }

    /// A program the bundle ships beside the bridge, published under its own
    /// name beside the published bridge: atomically, by a rename over the old
    /// copy, and only when the copy there is another build's.
    private func publishCompanion(at publishedURL: URL) throws -> Bool {
        let shipped = sourceURL.deletingLastPathComponent().appendingPathComponent(publishedURL.lastPathComponent)
        guard sourceURL != bridgeURL, let sourceIdentity = try optionalIdentity(at: shipped) else {
            return false
        }
        if try optionalIdentity(at: publishedURL) != nil, try fingerprint(shipped) == fingerprint(publishedURL) {
            return false
        }
        let stagedURL = try stage(shipped, as: publishedURL, sourceIdentity: sourceIdentity)
        defer { _ = unlink(stagedURL.path) }
        guard Libc.rename(stagedURL.path, publishedURL.path) == 0 else { throw StableHookError.copyFailed }
        return true
    }

    /// `saqlume-run-routine`, for scripts and git hooks: the MCP server's
    /// binary started by that name.
    var runCommandURL: URL {
        bridgeURL.deletingLastPathComponent().appendingPathComponent(RoutineRunCommand.name)
    }

    /// `saqlume-run-periodic`, its name before task 393.
    var formerRunCommandURL: URL {
        bridgeURL.deletingLastPathComponent().appendingPathComponent(RoutineRunCommand.formerName)
    }

    /// Puts the link [url] → `saqlume-mcp` where the server stands,
    /// relative, so the server's next copy is the command's too; whatever
    /// else stands at that name gives way. True when it was made.
    private func linkRunCommand(at url: URL) throws -> Bool {
        guard try optionalIdentity(at: mcpURL) != nil else { return false }
        let target = mcpURL.lastPathComponent
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == target {
            return false
        }
        let staged = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).stage-\(UUID().uuidString)")
        guard symlink(target, staged.path) == 0 else { throw StableHookError.copyFailed }
        defer { _ = unlink(staged.path) }
        guard Libc.rename(staged.path, url.path) == 0 else { throw StableHookError.copyFailed }
        return true
    }

    /// Runs the bridge at [url] once, so that Gatekeeper's word on a fresh
    /// file, a second or more, is not waited for by an agent's hook. The word
    /// is on the file, not its name: a bridge warmed under another name is
    /// warm at its own once renamed.
    private func prepareStableArtifact(at url: URL) throws {
        let before = try identity(at: url)
        guard try prewarm(url) == 0 else { throw StableHookError.prewarmFailed }
        guard try identity(at: url) == before else { throw StableHookError.identityChanged }
    }

    /// Installs `vendor`'s hooks at this build's bridge, republishing the
    /// bridge first when the one there is not it.
    ///
    /// A swap never takes a hook off, nor the bridge away: the new one is
    /// copied and warmed under a name of its own and renamed over the old
    /// one, whose path the hooks name. An agent that asks meanwhile runs the
    /// old bridge or the new, and there is no moment with neither. Until task
    /// 481 every installed vendor's hooks were off from before the warming
    /// till after it, and a picker asked then never came to the window: its
    /// hook runs once. The new bridge goes in before the configurations are
    /// brought to this build, and each is written only where it differs: a
    /// new bridge answers the lines an older build wrote, and an old one
    /// need not answer this build's.
    ///
    /// A bridge that does not warm is never published, and nothing has been
    /// changed by then. A configuration that fails its write after the swap
    /// puts the old bridge back, by a rename as well, so that the next mend
    /// finds it stale and tries again; the hooks that stood go on standing.
    ///
    /// `statusLine` is what the call does to Claude Code's status line when
    /// `vendor` is Claude: `.wrap` for the owner's press, `.repathOurs` for
    /// the helper's mend. The swap and its rollback write the hooks
    /// `.untouched`, and the line is written once, after the swap has
    /// committed — Claude's by `statusLine` when it is the vendor pressed,
    /// `.repathOurs` when it only stood beside it. A swap that fails
    /// therefore leaves the line exactly as it was, and a line that fails its
    /// own write fails alone, as an atomic write: the bridge and the hooks
    /// are in by then, the line as it was.
    ///
    /// The entries of a vendor whose hooks the user switched off are left as
    /// they stand, but for the owner's press on that very vendor.
    private func activate(vendor: AgentVendor, statusLine: StatusLineOnInstall) throws {
        let pressed = statusLine == .wrap ? vendor : nil
        let untouched = Set(AgentVendor.installationOrder.filter { $0 != pressed && hooksTurnedOff($0) })
        guard sourceURL != bridgeURL else {
            try prepareStableArtifact(at: bridgeURL)
            guard !untouched.contains(vendor) else { return }
            try editor.install(vendor: vendor, bridgeURL: bridgeURL, statusLine: statusLine)
            return
        }

        let sourceIdentity = try identity(at: sourceURL)
        if let finalIdentity = try optionalIdentity(at: bridgeURL),
           try fingerprint(sourceURL) == fingerprint(bridgeURL) {
            guard try identity(at: sourceURL) == sourceIdentity,
                  try identity(at: bridgeURL) == finalIdentity else {
                throw StableHookError.identityChanged
            }
            try prepareStableArtifact(at: bridgeURL)
            guard !untouched.contains(vendor) else { return }
            try editor.install(vendor: vendor, bridgeURL: bridgeURL, statusLine: statusLine)
            return
        }

        let oldIdentity = try optionalIdentity(at: bridgeURL)
        let stagedURL = try stageSource(sourceIdentity: sourceIdentity)
        defer { _ = unlink(stagedURL.path) }
        try prepareStableArtifact(at: stagedURL)
        let stagedIdentity = try identity(at: stagedURL)
        let installed = try editor.installedVendors(bridgeURL: bridgeURL)
        let enabled = installed.union([vendor]).subtracting(untouched)

        let backupURL = bridgeURL.deletingLastPathComponent().appendingPathComponent(
            ".\(bridgeURL.lastPathComponent).rollback-\(UUID().uuidString)"
        )
        defer { _ = unlink(backupURL.path) }
        try publish(stagedURL, over: oldIdentity, keeping: backupURL)
        do {
            guard try identity(at: bridgeURL) == stagedIdentity else { throw StableHookError.identityChanged }
            for enabledVendor in Self.ordered(enabled) {
                try editor.install(vendor: enabledVendor, bridgeURL: bridgeURL, statusLine: .untouched)
            }
        } catch {
            let originalError = error
            var restored = true
            // The vendor pressed had no hooks before the press.
            for added in Self.ordered(enabled.subtracting(installed)) {
                do {
                    try editor.remove(vendor: added, bridgeURL: bridgeURL, statusLine: .untouched)
                } catch {
                    // Its own file is what refused the write: nothing of ours
                    // went into it.
                    restored = restored && (try? editor.installedVendors(bridgeURL: bridgeURL).contains(added)) == false
                }
            }
            guard putBack(backupURL, oldIdentity, insteadOf: stagedIdentity), restored else {
                throw StableHookError.rollbackFailed
            }
            throw originalError
        }
        try settleStatusLine(of: enabled, vendor == .claude ? statusLine : .repathOurs)
    }

    /// Puts [stagedURL] at the bridge's path in one rename, the bridge of
    /// [oldIdentity] kept under [backupURL] as a second name of its file; at
    /// a path that had none, only while it still has none.
    private func publish(_ stagedURL: URL, over oldIdentity: FileIdentity?, keeping backupURL: URL) throws {
        guard let oldIdentity else {
            guard renamex_np(stagedURL.path, bridgeURL.path, UInt32(RENAME_EXCL)) == 0 else {
                throw StableHookError.copyFailed
            }
            return
        }
        guard link(bridgeURL.path, backupURL.path) == 0 else {
            throw errno == ENOENT ? StableHookError.identityChanged : StableHookError.copyFailed
        }
        guard (try? identity(at: backupURL)) == oldIdentity,
              (try? identity(at: bridgeURL)) == oldIdentity else {
            throw StableHookError.identityChanged
        }
        guard Libc.rename(stagedURL.path, bridgeURL.path) == 0 else { throw StableHookError.copyFailed }
    }

    /// The bridge as it was before the swap: the old file back over the new
    /// one in one rename, or none where there was none. A bridge someone else
    /// put there meanwhile is not ours to take: false.
    private func putBack(
        _ backupURL: URL, _ oldIdentity: FileIdentity?, insteadOf published: FileIdentity
    ) -> Bool {
        guard oldIdentity != nil else { return unlinkIfOwned(bridgeURL, identity: published) }
        guard (try? identity(at: bridgeURL)) == published,
              Libc.rename(backupURL.path, bridgeURL.path) == 0 else { return false }
        return (try? identity(at: bridgeURL)) == oldIdentity
    }

    /// Claude Code's status line, once a swap has committed and Claude's
    /// hooks stand at the new bridge: written by `edit` in a write of its
    /// own, which finds the hooks already in place and changes the line
    /// alone. Past the commit there is nothing to roll back; a write that
    /// fails leaves the line as it was, and the call fails with it.
    private func settleStatusLine(of enabled: Set<AgentVendor>, _ edit: StatusLineOnInstall) throws {
        guard enabled.contains(.claude) else { return }
        try editor.install(vendor: .claude, bridgeURL: bridgeURL, statusLine: edit)
    }

    private func stageSource(sourceIdentity: FileIdentity) throws -> URL {
        try stage(sourceURL, as: bridgeURL, sourceIdentity: sourceIdentity)
    }

    /// A copy of `sourceURL` in the folder of `destinationURL`, under a name nobody
    /// else uses, checked byte for byte against the file it was read from.
    private func stage(_ sourceURL: URL, as destinationURL: URL, sourceIdentity: FileIdentity) throws -> URL {
        let directory = destinationURL.deletingLastPathComponent()
        var directoryStatus = stat()
        guard lstat(directory.path, &directoryStatus) == 0,
              directoryStatus.st_mode & S_IFMT == S_IFDIR else {
            throw StableHookError.unsafeArtifact
        }
        let stagedURL = directory.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).stage-\(UUID().uuidString)"
        )
        let source = Libc.open(sourceURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard source >= 0 else { throw StableHookError.unavailable }
        defer { Libc.close(source) }
        var sourceStatus = stat()
        guard fstat(source, &sourceStatus) == 0,
              sourceStatus.st_mode & S_IFMT == S_IFREG,
              sourceStatus.st_mode & 0o111 != 0,
              FileIdentity(device: sourceStatus.st_dev, inode: sourceStatus.st_ino) == sourceIdentity
        else { throw StableHookError.unsafeArtifact }
        let permissions = sourceStatus.st_mode & 0o777
        let destination = Libc.open(
            stagedURL.path,
            O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
            permissions
        )
        guard destination >= 0 else { throw StableHookError.copyFailed }
        var copySucceeded = false
        defer {
            Libc.close(destination)
            if !copySucceeded { _ = unlink(stagedURL.path) }
        }
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Libc.read(source, $0.baseAddress, $0.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw StableHookError.copyFailed }
            if count == 0 { break }
            var offset = 0
            while offset < count {
                let written = buffer.withUnsafeBytes {
                    Libc.write(destination, $0.baseAddress?.advanced(by: offset), count - offset)
                }
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw StableHookError.copyFailed }
                offset += written
            }
        }
        guard fchmod(destination, permissions) == 0,
              fsync(destination) == 0,
              try identity(at: sourceURL) == sourceIdentity,
              try fingerprint(sourceURL) == fingerprint(stagedURL) else {
            throw StableHookError.identityChanged
        }
        copySucceeded = true
        return stagedURL
    }

    private func optionalIdentity(at url: URL) throws -> FileIdentity? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            if errno == ENOENT { return nil }
            throw StableHookError.unavailable
        }
        // A role link of ours stands for the program it names; its identity
        // is the link's own, which a link laid again changes.
        if roleLinks, status.st_mode & S_IFMT == S_IFLNK, RoleLinks.isOurs(url) {
            var program = stat()
            guard stat(url.path, &program) == 0 else {
                if errno == ENOENT { return nil }
                throw StableHookError.unavailable
            }
            guard program.st_mode & S_IFMT == S_IFREG, program.st_mode & 0o111 != 0 else {
                throw StableHookError.unsafeArtifact
            }
            return FileIdentity(device: status.st_dev, inode: status.st_ino)
        }
        guard status.st_mode & S_IFMT == S_IFREG,
              status.st_mode & 0o111 != 0 else {
            throw StableHookError.unsafeArtifact
        }
        return FileIdentity(device: status.st_dev, inode: status.st_ino)
    }

    private func identity(at url: URL) throws -> FileIdentity {
        guard let identity = try optionalIdentity(at: url) else {
            throw StableHookError.unavailable
        }
        return identity
    }

    private func fingerprint(_ url: URL) throws -> SHA256.Digest {
        SHA256.hash(data: try Data(contentsOf: url, options: [.mappedIfSafe]))
    }

    @discardableResult
    private func unlinkIfOwned(_ url: URL, identity: FileIdentity?) -> Bool {
        guard let identity, (try? self.identity(at: url)) == identity else { return false }
        return unlink(url.path) == 0
    }

    private static func ordered(_ vendors: Set<AgentVendor>) -> [AgentVendor] {
        AgentVendor.installationOrder.filter(vendors.contains)
    }

    /// Gatekeeper evaluates a fresh inode on first execution, which takes seconds,
    /// and a wedged child would otherwise be waited on forever.
    static let prewarmTimeout: TimeInterval = 30

    static func runSilentPrewarm(
        _ url: URL,
        timeout: TimeInterval = prewarmTimeout
    ) throws -> Int32 {
        let process = Process()
        process.executableURL = url
        process.arguments = ["--prewarm"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            throw StableHookError.prewarmFailed
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            if finished.wait(timeout: .now() + 1) != .success {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 1)
            }
            throw StableHookError.prewarmFailed
        }
        return process.terminationStatus
    }
}
