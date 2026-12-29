#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

enum HookConfigurationEditorError: Error, Equatable, Sendable {
    case invalidBridgeURL
    /// A vendor Saqlume recognises without writing anything of its own into it.
    case vendorWithoutConfiguration
    case malformedConfiguration
    case unsafeConfigurationFile
    case concurrentModification
    case atomicReplacementFailed
    indirect case rollbackFailed(
        forward: HookConfigurationEditorError,
        rollback: [HookConfigurationEditorError]
    )
}

enum HookConfigurationArtifactKind: Equatable, Sendable {
    case forward
    case rollback
    case backup
}

enum HookConfigurationRenamePhase: Equatable, Sendable {
    case forward
    case rollback
}

/// What installing Claude's hooks does to Claude Code's status line.
///
/// The line is the user's, and only a press of the owner's changes what
/// runs there: the first launch of a new installation, and «Install» or
/// «Repair» on Claude Code's row. Everything else that writes the hooks —
/// the helper mending a stale bridge after an update, a press on another
/// agent's row that republishes the bridge under Claude's hooks — finds the
/// line as the owner left it and leaves it so. Codex and agy have no status
/// line, and for them this says nothing.
enum StatusLineOnInstall: Equatable, Sendable {
    /// The user's line goes inside ours, keeping the keys beside it; ours is
    /// written anew at this bridge with the line it holds; with no line,
    /// ours stands alone.
    case wrap

    /// The line stays as it stands: a line of the user's is not wrapped,
    /// and ours is not given back. Ours naming another bridge is moved to
    /// this one with the line it holds, so that it does not run a bridge the
    /// hooks have left.
    case repathOurs

    /// The line is not read at all: the hooks taken off and put back around
    /// a bridge swap, and every rollback of one, which must leave the line
    /// exactly as it was.
    case untouched
}

/// What removing Claude's hooks does to Claude Code's status line.
enum StatusLineOnRemove: Equatable, Sendable {
    /// The user's line goes back into `command`, and ours alone goes away:
    /// «Remove» on Claude Code's row, and removing saqlume.
    case unwrap

    /// The line is not read at all: the hooks taken off around a bridge
    /// swap, and every rollback of one.
    case untouched
}

extension HookConfigurationEditorError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidBridgeURL:
            "The hook bridge must be an absolute local file URL."
        case .vendorWithoutConfiguration:
            "saqlume installs no hooks for this agent and does not edit its configuration."
        case .malformedConfiguration:
            "The hook configuration is malformed and was not changed."
        case .unsafeConfigurationFile:
            "The hook configuration path is not a regular file."
        case .concurrentModification:
            "The hook configuration changed during editing and was not replaced."
        case .atomicReplacementFailed:
            "The hook configuration could not be replaced atomically."
        case let .rollbackFailed(forward, rollback):
            "Forward hook installation failed: \(forward.localizedDescription) "
                + "Rollback also failed: "
                + rollback.map(\.localizedDescription).joined(separator: "; ")
        }
    }
}

struct HookConfigurationEditor {
    private enum Operation {
        case install
        case remove
    }

    /// The one change a write makes to Claude Code's status line, out of
    /// `StatusLineOnInstall` and `StatusLineOnRemove`.
    private enum StatusLineChange {
        case wrap
        case repathOurs
        case unwrap
        case untouched

        init(_ install: StatusLineOnInstall) {
            switch install {
            case .wrap: self = .wrap
            case .repathOurs: self = .repathOurs
            case .untouched: self = .untouched
            }
        }

        init(_ remove: StatusLineOnRemove) {
            switch remove {
            case .unwrap: self = .unwrap
            case .untouched: self = .untouched
            }
        }
    }

    private enum Snapshot {
        case absent
        case existing(data: Data, permissions: mode_t)
    }

    private struct PreparedMutation {
        let url: URL
        let original: Snapshot
        let replacement: Data?
    }

    private struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private struct StagedBackup {
        let temporaryURL: URL
        let destinationURL: URL
    }

    private struct StagedMutation {
        let mutation: PreparedMutation
        let forwardURL: URL
        let forwardIdentity: FileIdentity
        var rollbackURL: URL?
        var backup: StagedBackup?
    }

    private static let ownerPrefix = "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 "

    private let codexHooksURL: URL
    private let codexConfigURL: URL
    private let claudeSettingsURL: URL

    /// Claude Code's own `~/.claude.json`, where `claude mcp add-json --scope
    /// user` keeps its servers, but for an older one (`claudeConfig`). Read and never written: the file is Claude's
    /// whole state, rewritten by every session it starts.
    private let claudeConfigURL: URL
    private let agyHooksURL: URL
    /// The one agent whose files these are, for a folder of settings of its
    /// own; nil for the usual files of all.
    private let only: AgentVendor?
    private let now: () -> Date
    private let beforeReplace: (URL) throws -> Void
    private let beforeStageArtifact: (URL, HookConfigurationArtifactKind) throws -> Void
    private let beforeRename: (URL, HookConfigurationRenamePhase) throws -> Void
    private let beforeDirectorySync: (URL) throws -> Void

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        codexHooksURL = homeDirectory.appendingPathComponent(".codex/hooks.json")
        codexConfigURL = homeDirectory.appendingPathComponent(".codex/config.toml")
        claudeSettingsURL = homeDirectory.appendingPathComponent(".claude/settings.json")
        claudeConfigURL = homeDirectory.appendingPathComponent(".claude.json")
        // The global one of agy's two. A workspace file is read only in a folder
        // its owner has trusted, and Saqlume knows nothing of which folders those
        // are; this one is read wherever agy runs.
        agyHooksURL = homeDirectory.appendingPathComponent(".gemini/config/hooks.json")
        only = nil
        now = Date.init
        beforeReplace = { _ in }
        beforeStageArtifact = { _, _ in }
        beforeRename = { _, _ in }
        beforeDirectorySync = { _ in }
    }

    init(
        codexHooksURL: URL,
        codexConfigURL: URL,
        claudeSettingsURL: URL,
        claudeConfigURL: URL? = nil,
        agyHooksURL: URL,
        now: @escaping () -> Date,
        beforeReplace: @escaping (URL) throws -> Void = { _ in },
        beforeStageArtifact: @escaping (
            URL,
            HookConfigurationArtifactKind
        ) throws -> Void = { _, _ in },
        beforeRename: @escaping (URL, HookConfigurationRenamePhase) throws -> Void = { _, _ in },
        beforeDirectorySync: @escaping (URL) throws -> Void = { _ in }
    ) {
        self.codexHooksURL = codexHooksURL
        self.codexConfigURL = codexConfigURL
        self.claudeSettingsURL = claudeSettingsURL
        self.claudeConfigURL = claudeConfigURL ?? claudeSettingsURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".claude.json")
        self.agyHooksURL = agyHooksURL
        only = nil
        self.now = now
        self.beforeReplace = beforeReplace
        self.beforeStageArtifact = beforeStageArtifact
        self.beforeRename = beforeRename
        self.beforeDirectorySync = beforeDirectorySync
    }

    /// The files of [vendor] alone in a folder of settings of its own, the
    /// one `CLAUDE_CONFIG_DIR` or `CODEX_HOME` names (task 590). Claude Code
    /// keeps its servers inside such a folder, not beside it.
    init(folder: URL, of vendor: AgentVendor) {
        codexHooksURL = folder.appendingPathComponent("hooks.json")
        codexConfigURL = folder.appendingPathComponent("config.toml")
        claudeSettingsURL = folder.appendingPathComponent("settings.json")
        claudeConfigURL = folder.appendingPathComponent(".claude.json")
        agyHooksURL = folder.appendingPathComponent("hooks.json")
        only = vendor
        now = Date.init
        beforeReplace = { _ in }
        beforeStageArtifact = { _, _ in }
        beforeRename = { _, _ in }
        beforeDirectorySync = { _ in }
    }

    /// Writes this vendor's hooks at `bridgeURL`, and for Claude does to its
    /// status line what `statusLine` says: there is no default, because
    /// only some of the callers are the owner's press.
    func install(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnInstall) throws {
        try apply(.install, vendor: vendor, bridgeURL: bridgeURL, statusLine: StatusLineChange(statusLine))
    }

    func installedVendors(bridgeURL: URL) throws -> Set<AgentVendor> {
        _ = try Self.command(vendor: .codex, bridgeURL: bridgeURL)
        var vendors: Set<AgentVendor> = []
        // A config Saqlume cannot parse says nothing about the other vendor. Reading
        // it must not block an operation on a file that is perfectly fine.
        for vendor in AgentVendor.installationOrder {
            guard let url = configurationURL(for: vendor) else { continue }
            let snapshot = try? snapshot(at: url)
            guard let snapshot,
                  (try? containsOwnedHandler(in: snapshot, vendor: vendor)) == true else {
                continue
            }
            vendors.insert(vendor)
        }
        return vendors
    }

    /// What stands in this vendor's configuration right now.
    ///
    /// Reading only, and every answer is a state rather than a thrown error: the
    /// caller is a panel that has to show something, and «this file does not
    /// parse» is as much an answer as «nothing of ours is here».
    func inspect(vendor: AgentVendor, bridgeURL: URL) -> HookConfigurationReading {
        // Nothing of Saqlume's stands in a configuration Saqlume never writes.
        // The panel does not come here for one either: `describe_hooks` walks the
        // installation order, and a vendor outside it gets no row at all.
        guard let configurationURL = configurationURL(for: vendor) else {
            return HookConfigurationReading(state: .absent, configPath: "")
        }
        let path = configurationURL.path
        let configuration: Data
        let standing: [OwnedHandler]
        do {
            // Codex in a folder of settings of its own reads its hooks through
            // a link, and so is it judged; writing goes past no link.
            let read = only == .codex ? configurationURL.resolvingSymlinksInPath() : configurationURL
            guard case let .existing(data, _) = try snapshot(at: read) else {
                return HookConfigurationReading(state: .absent, configPath: path)
            }
            configuration = data
            standing = try Self.ownedHandlers(inConfiguration: data, vendor: vendor)
        } catch {
            return HookConfigurationReading(state: .unreadable, configPath: path)
        }
        guard !standing.isEmpty else {
            return HookConfigurationReading(state: .absent, configPath: path)
        }

        var reasons: [HookRepairReason] = []
        if standing.contains(where: { $0.path != bridgeURL.path }) {
            reasons.append(.commandElsewhere)
        }
        // The guard stands on `PreToolUse` too, and is not its event handler:
        // an installation with the guard and without that handler still
        // misses the event.
        let events = Set(standing.filter { !$0.isGuard }.map(\.event))
        if !Set(Self.supportedEvents(for: vendor)).isSubset(of: events) {
            reasons.append(.eventsMissing)
        }
        for (shape, _, reason) in Self.guards(for: vendor)
            where !standing.contains(where: { $0.isGuard(of: shape) }) {
            reasons.append(reason)
        }
        // Asked only once a hook of ours stands, like everything above: a
        // status line alone is nothing installed, and the row says so.
        if vendor == .claude,
           !Self.statusLineStands(inConfiguration: configuration, bridgeURL: bridgeURL) {
            reasons.append(.statusLineMissing)
        }
        if vendor == .codex {
            do {
                if try codexHooksTurnedOff() { reasons.append(.hooksDisabledInConfig) }
                // Every handler of ours, the guard among them, is asked after
                // where it stands. A guard written into an installation the
                // owner had already trusted is a handler Codex has not shown
                // him, and lands here rather than as missing: what lifts it is
                // his review in `/hooks`, not another press.
                let shown = try codexShownHandlers()
                if standing.contains(where: { !shown.contains($0.codexTrustKey) }) {
                    reasons.append(.hooksNotTrusted)
                }
            } catch {
                // The handlers are readable and the file that switches them on is
                // not. Installing would fail on the same file, so this is the same
                // answer as an unreadable hooks file.
                return HookConfigurationReading(state: .unreadable, configPath: path)
            }
        }
        return HookConfigurationReading(
            state: reasons.isEmpty ? .ready : .needsRepair,
            reasons: reasons,
            configPath: path
        )
    }

    /// The four files, as they stand: each one's path, the moment it was last
    /// written and its size, run through one digest.
    ///
    /// Identity rather than content: reading four files every five seconds to
    /// answer a question that is almost always «nothing moved» is the cost this
    /// exists to avoid. A file that is not there says so and says it the same
    /// way every time, because a machine without Codex is not a machine whose
    /// configuration keeps changing.
    ///
    /// The published bridge is not in it. It changes when the owner presses a
    /// button here — and that press asks again by itself — or when the helper is
    /// rebuilt, and a rebuilt helper is a new connection, which asks too.
    func configurationStamp() -> String {
        var hasher = SHA256()
        for url in [codexHooksURL, codexConfigURL, claudeSettingsURL, agyHooksURL] {
            hasher.update(data: Data(url.path.utf8))
            // `stat` rather than `URL.resourceValues`: the latter answers from a
            // cache once it has answered, and these four URLs live as long as
            // the helper does. Built that way the stamp was computed once and
            // repeated for days — the owner's `config.toml` was rewritten at
            // 15:15:08 on 2026-09-15 and the stamp did not move, while a helper
            // started a minute later read a different one.
            var status = stat()
            if stat(url.path, &status) == 0 {
                let written = status.st_mtimespec
                hasher.update(data: Data(
                    "\(written.tv_sec).\(written.tv_nsec):\(status.st_size)".utf8
                ))
            } else {
                hasher.update(data: Data("absent".utf8))
            }
        }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The handlers Codex has been shown, out of `[hooks.state]`, each as
    /// `event:group:handler` — `pre_tool_use:1:0`.
    ///
    /// Codex will not run a handler its owner has not reviewed — it says «1 hook
    /// needs review before it can run» — and records each review as a table of
    /// its own, keyed by the file the handler stands in, the event in snake
    /// case, and the indices of the matcher group and of the handler inside it.
    /// The indices are read where our handlers stand rather than assumed: the
    /// guard is a second group on `PreToolUse`, and an owner's own group ahead
    /// of ours moves every index of ours on that event by one.
    ///
    /// Only the presence of the record is read, never the hash in it: the hash
    /// is Codex's own and cannot be recomputed here, so a handler rewritten
    /// after it was trusted still reads as shown. That case arrives the moment
    /// Saqlume itself writes the file, which is a moment Saqlume knows about;
    /// the case this catches is the one nobody knows about — a fresh
    /// installation, where every handler stands, counts as enabled, and none of
    /// them has ever run.
    private func codexShownHandlers() throws -> Set<String> {
        guard case let .existing(data, _) = try snapshot(at: codexConfigURL) else { return [] }
        guard let source = String(data: data, encoding: .utf8) else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        var lexer = TOMLStatementLexer()
        var shown: Set<String> = []
        let prefix = codexHooksURL.path + ":"
        for line in source.scalarComponents(separatedBy: "\n") {
            guard let code = try lexer.code(in: line) else { continue }
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("["), !trimmed.hasPrefix("[["),
                  trimmed.hasSuffix("]"), trimmed.count > 2 else { continue }
            let inner = String(trimmed.dropFirst().dropLast())
            guard let parsed = Self.tomlPath(inner), parsed.components.count == 3,
                  parsed.components[0] == "hooks", parsed.components[1] == "state",
                  parsed.components[2].hasPrefix(prefix) else { continue }
            let rest = parsed.components[2]
                .dropFirst(prefix.count)
                .components(separatedBy: ":")
            guard rest.count == 3 else { continue }
            shown.insert(rest.joined(separator: ":"))
        }
        return shown
    }

    /// `PreToolUse` as Codex keys it: `pre_tool_use`.
    fileprivate static func codexTrustKey(for event: String) -> String {
        event.reduce(into: "") { key, character in
            if character.isUppercase, !key.isEmpty { key.append("_") }
            key.append(contentsOf: character.lowercased())
        }
    }

    private func codexHooksTurnedOff() throws -> Bool {
        guard case let .existing(data, _) = try snapshot(at: codexConfigURL) else { return false }
        guard let source = String(data: data, encoding: .utf8) else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        return try Self.hooksDisabled(inTOML: source)
    }

    /// Takes this vendor's hooks out, and for Claude does to its status line
    /// what `statusLine` says.
    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnRemove) throws {
        try apply(.remove, vendor: vendor, bridgeURL: bridgeURL, statusLine: StatusLineChange(statusLine))
    }

    /// The file `claude mcp` keeps its user's servers in: the older
    /// `~/.claude/.config.json` while it has words in it, else
    /// `~/.claude.json`. Claude Code 2.1.358 writes to the older one then, and
    /// never makes the other (task 471); the window reads the same way
    /// (`claudeGlobalConfigPath`).
    private func claudeConfig() -> Data? {
        let legacy = claudeSettingsURL.deletingLastPathComponent().appendingPathComponent(".config.json")
        for url in [legacy, claudeConfigURL] {
            if case let .existing(data, _)? = try? snapshot(at: url), !data.isEmpty { return data }
        }
        return nil
    }

    /// Whether `saqlume-mcp` at `serverURL` stands in this vendor's servers.
    ///
    /// Reading only, like `inspect`. A file that does not parse says nothing
    /// of ours stands in it: the hook row beside it says what is wrong with
    /// the file, and installing would fail on it out loud.
    func serverState(vendor: AgentVendor, serverURL: URL) -> MCPServerState {
        switch vendor {
        case .codex:
            guard case let .existing(data, _)? = try? snapshot(at: codexConfigURL) else { return .missing }
            guard let source = String(data: data, encoding: .utf8),
                  let reading = try? Self.codexServer(inTOML: source) else { return .missing }
            return Self.state(of: reading, serverURL: serverURL)
        case .claude:
            guard let data = claudeConfig(),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let servers = root["mcpServers"] as? [String: Any],
                  let ours = servers["saqlume"] else { return .missing }
            return (ours as? [String: Any])?["command"] as? String == serverURL.path ? .installed : .conflict
        case .agy:
            // agy keeps a `mcp_config.json` beside its hooks, and that it is
            // agy's own list rather than the IDE's was not measured: no agy
            // was on the machine to ask on 2026-10-20.
            return .unsupported
        }
    }

    /// Writes `[mcp_servers.saqlume]` into Codex's `config.toml`, creating
    /// the file when there is none; nothing else in it moves. A server of that
    /// name that is not ours is left as it stands. Claude's server is added by
    /// the window through `claude mcp add-json` and agy gets none, so for them
    /// this does nothing.
    func installServer(vendor: AgentVendor, serverURL: URL) throws {
        guard vendor == .codex else { return }
        let command = try Self.tomlString(serverURL.path)
        try mutateCodexConfig { source in
            guard case .missing = try Self.codexServer(inTOML: source) else { return nil }
            let separator = source.isEmpty ? "" : source.hasSuffix("\n") ? "\n" : "\n\n"
            return source + separator + "[mcp_servers.saqlume]\ncommand = \(command)\ntool_timeout_sec = 180\n"
        }
    }

    /// Takes our `[mcp_servers.saqlume]` out of Codex's `config.toml`, with
    /// the blank line written before it, and nothing else. One that is not
    /// ours stays.
    ///
    /// Comments after our keys stay too: the owner wrote them for what
    /// follows, the next table or the end of the file. Until 2026-10-30 they
    /// went with ours.
    func removeServer(vendor: AgentVendor, serverURL: URL) throws {
        guard vendor == .codex, case .existing = try snapshot(at: codexConfigURL) else { return }
        try mutateCodexConfig { source in
            let reading = try Self.codexServer(inTOML: source)
            guard Self.state(of: reading, serverURL: serverURL) == .installed,
                  case let .table(start, end, _) = reading else { return nil }
            var lines = source.scalarComponents(separatedBy: "\n")
            var last = end
            var comments: Int?
            while last > start + 1 {
                let line = lines[last - 1].trimmingCharacters(in: .whitespaces)
                guard line.isEmpty || line.hasPrefix("#") else { break }
                last -= 1
                if !line.isEmpty { comments = last }
            }
            if let comments {
                // The blank line before ours now parts what came before from
                // the comments.
                lines.removeSubrange(start..<comments)
            } else {
                let first = start > 0 && lines[start - 1].trimmingCharacters(in: .whitespaces).isEmpty
                    ? start - 1
                    : start
                lines.removeSubrange(first..<last)
            }
            return lines.joined(separator: "\n")
        }
    }

    /// Rewrites Codex's `config.toml` by `transform`, under the lock the hook
    /// installer takes for the same file; `nil` from it leaves the file alone.
    private func mutateCodexConfig(_ transform: (String) throws -> String?) throws {
        let directory = codexConfigURL.deletingLastPathComponent()
        try ensurePrivateDirectory(at: directory)
        let lock = try HookConfigurationLock.acquire(
            at: directory.appendingPathComponent(".saqlume-hooks.lock")
        )
        defer { lock.release() }

        let original = try snapshot(at: codexConfigURL)
        let source: String
        switch original {
        case .absent:
            source = ""
        case let .existing(data, _):
            guard let decoded = String(data: data, encoding: .utf8) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            source = decoded
        }
        guard let replacement = try transform(source), replacement != source else { return }
        try backupIfNeeded(url: codexConfigURL, snapshot: original)
        try atomicWrite(Data(replacement.utf8), to: codexConfigURL, replacing: original)
    }

    /// What Codex's `config.toml` says of a server named `saqlume`.
    private enum CodexServerReading: Equatable {
        case missing

        /// `[mcp_servers.saqlume]` on line `start`, running up to the next
        /// table's header or the end of the file at `end`.
        case table(start: Int, end: Int, command: String?)

        /// Defined some other way: dotted keys, an inline table, a table of
        /// its own under it. Saqlume writes none of these, so none is ours.
        case foreign
    }

    private static func state(of reading: CodexServerReading, serverURL: URL) -> MCPServerState {
        switch reading {
        case .missing: .missing
        case .foreign: .conflict
        case let .table(_, _, command): command == serverURL.path ? .installed : .conflict
        }
    }

    private static func codexServer(inTOML source: String) throws -> CodexServerReading {
        let ours = ["mcp_servers", "saqlume"]
        let lines = source.scalarComponents(separatedBy: "\n")
        var lexer = TOMLStatementLexer()
        var tablePath: [String] = []
        var found: (start: Int, end: Int?, command: String?)?
        for (index, line) in lines.enumerated() {
            guard let code = try lexer.code(in: line) else { continue }
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("[") {
                let isArray = trimmed.hasPrefix("[[")
                let opening = isArray ? 2 : 1
                guard trimmed.hasSuffix(isArray ? "]]" : "]"), trimmed.count > opening * 2,
                      let parsed = tomlPath(String(trimmed.dropFirst(opening).dropLast(opening))) else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                if let open = found, open.end == nil { found = (open.start, index, open.command) }
                tablePath = parsed.components
                if tablePath.starts(with: ours) {
                    guard !isArray, tablePath.count == 2, found == nil else { return .foreign }
                    found = (index, nil, nil)
                }
                continue
            }
            guard let equals = topLevelEquals(in: code), let key = tomlPath(
                String(code[..<equals]).trimmingCharacters(in: .whitespacesAndNewlines)
            ) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            let fullPath = tablePath + key.components
            guard fullPath.starts(with: ours) else { continue }
            guard tablePath == ours, let open = found, open.end == nil else { return .foreign }
            if key.components == ["command"] {
                let value = String(code[code.index(after: equals)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                found = (open.start, nil, simpleTOMLString(value))
            }
        }
        guard lexer.isComplete else { throw HookConfigurationEditorError.malformedConfiguration }
        guard let found else { return .missing }
        return .table(start: found.start, end: found.end ?? lines.count, command: found.command)
    }

    /// `value` as a TOML string `simpleTOMLString` reads back as it is.
    private static func tomlString(_ value: String) throws -> String {
        if !value.contains("\""), !value.contains("\\") { return "\"\(value)\"" }
        if !value.contains("'") { return "'\(value)'" }
        throw HookConfigurationEditorError.invalidBridgeURL
    }

    private func apply(
        _ operation: Operation,
        vendor: AgentVendor,
        bridgeURL: URL,
        statusLine: StatusLineChange
    ) throws {
        let command = try Self.command(vendor: vendor, bridgeURL: bridgeURL)
        guard let configurationURL = configurationURL(for: vendor) else {
            throw HookConfigurationEditorError.vendorWithoutConfiguration
        }
        if vendor == .codex, operation == .install {
            try installCodex(command: command, bridgeURL: bridgeURL)
            return
        }
        if vendor == .codex, operation == .remove {
            try removeCodex(command: command, bridgeURL: bridgeURL)
            return
        }
        try mutateJSON(
            at: configurationURL,
            operation: operation,
            vendor: vendor,
            command: command,
            bridgeURL: bridgeURL,
            statusLine: statusLine
        )
    }

    /// Installing the Codex hook turns the feature flag on. Removing the last hook
    /// turns it back off, so an owner who had disabled the mechanism does not keep
    /// it enabled because of Saqlume. A config that still lists other hooks keeps
    /// the flag: those hooks need it.
    private func removeCodex(command: String, bridgeURL: URL) throws {
        let directory = codexHooksURL.deletingLastPathComponent()
        if case .absent = try snapshot(at: codexHooksURL) { return }
        let lock = try HookConfigurationLock.acquire(
            at: directory.appendingPathComponent(".saqlume-hooks.lock")
        )
        defer { lock.release() }

        let hooksSnapshot = try snapshot(at: codexHooksURL)
        let hooksMutation = try prepareJSON(
            at: codexHooksURL,
            snapshot: hooksSnapshot,
            operation: .remove,
            vendor: .codex,
            command: command,
            bridgeURL: bridgeURL,
            statusLine: .untouched
        )
        let remaining = hooksMutation.replacement ?? {
            if case let .existing(data, _) = hooksSnapshot { return data }
            return Data()
        }()
        let configMutation = try prepareCodexConfig(
            snapshot: try snapshot(at: codexConfigURL),
            disablingWhenNoHooksRemainIn: remaining
        )
        try commitCodex(config: configMutation, hooks: hooksMutation)
    }

    static func supportedEvents(for vendor: AgentVendor) -> [String] {
        switch vendor {
        case .codex: CodexHookAdapter.events
        case .claude: ClaudeHookAdapter.events
        case .agy: AgyHookAdapter.events
        }
    }

    /// Where this vendor's hooks are written. Optional because a vendor may be
    /// one Saqlume recognises without writing anything of its own into it, and
    /// then installing has to fail out loud rather than guess at a file.
    private func configurationURL(for vendor: AgentVendor) -> URL? {
        guard only == nil || only == vendor else { return nil }
        return switch vendor {
        case .codex: codexHooksURL
        case .claude: claudeSettingsURL
        case .agy: agyHooksURL
        }
    }

    private func installCodex(command: String, bridgeURL: URL) throws {
        let directory = codexHooksURL.deletingLastPathComponent()
        try ensurePrivateDirectory(at: directory)
        let lock = try HookConfigurationLock.acquire(
            at: directory.appendingPathComponent(".saqlume-hooks.lock")
        )
        defer { lock.release() }

        let hooksSnapshot = try snapshot(at: codexHooksURL)
        let configSnapshot = try snapshot(at: codexConfigURL)
        let configMutation = try prepareCodexConfig(snapshot: configSnapshot)
        let hooksMutation = try prepareJSON(
            at: codexHooksURL,
            snapshot: hooksSnapshot,
            operation: .install,
            vendor: .codex,
            command: command,
            bridgeURL: bridgeURL,
            statusLine: .untouched
        )
        try commitCodex(config: configMutation, hooks: hooksMutation)
    }

    private func mutateJSON(
        at url: URL,
        operation: Operation,
        vendor: AgentVendor,
        command: String,
        bridgeURL: URL,
        statusLine: StatusLineChange
    ) throws {
        if operation == .remove, case .absent = try snapshot(at: url) {
            return
        }
        try ensurePrivateDirectory(at: url.deletingLastPathComponent())
        let lock = try HookConfigurationLock.acquire(
            at: url.deletingLastPathComponent().appendingPathComponent(".saqlume-hooks.lock")
        )
        defer { lock.release() }

        let original = try snapshot(at: url)
        let mutation = try prepareJSON(
            at: url,
            snapshot: original,
            operation: operation,
            vendor: vendor,
            command: command,
            bridgeURL: bridgeURL,
            statusLine: statusLine
        )
        guard let replacement = mutation.replacement else { return }
        try backupIfNeeded(url: url, snapshot: original)
        try atomicWrite(replacement, to: url, replacing: original)
    }

    private func prepareJSON(
        at url: URL,
        snapshot original: Snapshot,
        operation: Operation,
        vendor: AgentVendor,
        command: String,
        bridgeURL: URL,
        statusLine: StatusLineChange
    ) throws -> PreparedMutation {
        let root: [String: Any]
        switch original {
        case .absent:
            root = [:]
        case let .existing(data, _):
            guard let decoded = try? JSONSerialization.jsonObject(with: data),
                  let object = decoded as? [String: Any] else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            root = object
        }

        let transformed = try transformedJSON(
            root,
            operation: operation,
            vendor: vendor,
            command: command,
            bridgeURL: bridgeURL,
            statusLine: statusLine
        )
        if NSDictionary(dictionary: root).isEqual(to: transformed) {
            return PreparedMutation(url: url, original: original, replacement: nil)
        }
        if operation == .remove, case .absent = original {
            return PreparedMutation(url: url, original: original, replacement: nil)
        }

        let encoded: Data
        do {
            encoded = try JSONSerialization.data(
                withJSONObject: transformed,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            ) + Data([0x0A])
        } catch {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        return PreparedMutation(url: url, original: original, replacement: encoded)
    }

    private func containsOwnedHandler(
        in snapshot: Snapshot,
        vendor: AgentVendor
    ) throws -> Bool {
        guard case let .existing(data, _) = snapshot else { return false }
        return try !Self.ownedHandlers(inConfiguration: data, vendor: vendor).isEmpty
    }

    /// One handler of ours as it stands: on which event, at which group and
    /// place inside it, running which bridge, and in what shape.
    private struct OwnedHandler {
        let event: String
        let group: Int
        let index: Int
        let path: String
        let isGuard: Bool

        /// The matcher of the group it stands in, when there is one.
        let matcher: String?
        let isAsync: Bool

        /// The handler's `timeout` in seconds: none when it has none, which
        /// leaves the vendor its own default, and zero for one of a shape
        /// Saqlume does not write — a string, a flag.
        let timeout: Double?

        /// Whether this is one of the vendor's guards in the shape that
        /// guards: on its event, behind its matcher or none, synchronous, and
        /// given time to answer. A guard in any other shape is still ours to
        /// rewrite, and stops nothing.
        func isGuard(of shape: GuardShape) -> Bool {
            isGuard && event == shape.event && matcher == shape.matcher && !isAsync && waits(as: shape)
        }

        /// Whether the vendor gives the handler the time [shape] needs: a
        /// guard that answers at once, no `timeout` or one of at least
        /// `minimumGuardTimeout` seconds; one that holds the call, its own
        /// seconds and no fewer. The picker guard cut to two seconds took
        /// the card from the window as soon as it was shown.
        func waits(as shape: GuardShape) -> Bool {
            guard let timeout else { return shape.holds == nil }
            return timeout >= shape.holds ?? HookConfigurationEditor.minimumGuardTimeout
        }

        /// Where Codex records its owner's review of this handler.
        var codexTrustKey: String {
            "\(HookConfigurationEditor.codexTrustKey(for: event)):\(group):\(index)"
        }
    }

    /// The shortest `timeout` a guard may stand under and still answer.
    ///
    /// The bridge gives the whole guard a second and a half from its start
    /// (`DeviceGuard.overallPatience`); a vendor that cuts it sooner kills it
    /// before the helper has spoken, and the command goes as if there were no
    /// guard. Two seconds clears that with room for the process to start.
    static let minimumGuardTimeout = 2.0

    /// A handler's `timeout` (`OwnedHandler.timeout`): none when absent,
    /// and zero for anything but a number.
    private static func timeout(of handler: [String: Any]) -> Double? {
        guard let value = handler["timeout"] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return 0
        }
        return number.doubleValue
    }

    /// Where a guard stands: its event and the tool it stands behind, none
    /// for an event without tools; and how long it holds the call, none for
    /// a guard that answers at once.
    typealias GuardShape = (event: String, matcher: String?, holds: Double?)

    /// The guards this vendor gets, each with its group: the device guard
    /// before a Bash command, the one that hands a session its notices before
    /// its calls of the tracker (task 509), the one that keeps the helper's own
    /// files from the tools that edit (task 579), the summary's stop guard at
    /// the end of a turn (`SummaryStopGuard`), the one that has a session
    /// without a task offer one (`NoTaskGuard`, task 612), and for Claude Code
    /// the picker guard at the picker's permission request (`PickerGuard`). All
    /// run the same line; the payload says which of them answers.
    /// Each guard comes with the reason the panel gives when it is missing.
    private static func guards(
        for vendor: AgentVendor
    ) -> [(shape: GuardShape, entry: (String) -> [String: Any], missing: HookRepairReason)] {
        switch vendor {
        case .claude: [
            (
                (ClaudeHookAdapter.guardEvent, ClaudeHookAdapter.guardMatcher, nil),
                ClaudeHookAdapter.guardEntry, .guardMissing
            ),
            (
                (ClaudeHookAdapter.guardEvent, ClaudeHookAdapter.trackerGuardMatcher, nil),
                ClaudeHookAdapter.trackerGuardEntry, .trackerGuardMissing
            ),
            (
                (ClaudeHookAdapter.guardEvent, ClaudeHookAdapter.fileGuardMatcher, nil),
                ClaudeHookAdapter.fileGuardEntry, .fileGuardMissing
            ),
            ((ClaudeHookAdapter.stopGuardEvent, nil, nil), ClaudeHookAdapter.stopGuardEntry, .stopGuardMissing),
            ((ClaudeHookAdapter.taskGuardEvent, nil, nil), ClaudeHookAdapter.taskGuardEntry, .taskGuardMissing),
            (
                (
                    ClaudeHookAdapter.questionGuardEvent, ClaudeHookAdapter.questionGuardMatcher,
                    Double(ClaudeHookAdapter.questionGuardTimeout)
                ),
                ClaudeHookAdapter.questionGuardEntry, .questionGuardMissing
            ),
        ]
        // Codex's picker was never measured, and a new hook asks its owner
        // for a new review in `/hooks`: it gets no picker guard.
        case .codex: [
            (
                (CodexHookAdapter.guardEvent, CodexHookAdapter.guardMatcher, nil),
                CodexHookAdapter.guardEntry, .guardMissing
            ),
            (
                (CodexHookAdapter.guardEvent, CodexHookAdapter.trackerGuardMatcher, nil),
                CodexHookAdapter.trackerGuardEntry, .trackerGuardMissing
            ),
            (
                (CodexHookAdapter.guardEvent, CodexHookAdapter.fileGuardMatcher, nil),
                CodexHookAdapter.fileGuardEntry, .fileGuardMissing
            ),
            ((CodexHookAdapter.stopGuardEvent, nil, nil), CodexHookAdapter.stopGuardEntry, .stopGuardMissing),
            ((CodexHookAdapter.taskGuardEvent, nil, nil), CodexHookAdapter.taskGuardEntry, .taskGuardMissing),
        ]
        // agy runs every hook synchronously inside its own loop, and its
        // payload is not read for a command; it gets no guard.
        case .agy: []
        }
    }


    /// Every handler of ours, where it stands and the bridge it runs.
    ///
    /// One walk answers every question asked of a configuration that already
    /// has a hook in it: whether it stands everywhere this build expects,
    /// whether the guard stands beside it in its shape, where Codex would have
    /// recorded each review, and whether it points at the bridge this helper
    /// publishes.
    private static func ownedHandlers(
        inConfiguration data: Data,
        vendor: AgentVendor
    ) throws -> [OwnedHandler] {
        if vendor == .agy { return try agyOwnedHandlers(inConfiguration: data) }
        guard let decoded = try? JSONSerialization.jsonObject(with: data),
              let root = decoded as? [String: Any] else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        guard let rawHooks = root["hooks"] else { return [] }
        guard let hooks = rawHooks as? [String: Any] else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        var owned: [OwnedHandler] = []
        for (event, value) in hooks {
            guard let groups = value as? [Any] else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            for (groupIndex, value) in groups.enumerated() {
                guard let group = value as? [String: Any],
                      let handlers = group["hooks"] as? [Any] else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                for (handlerIndex, value) in handlers.enumerated() {
                    guard let handler = value as? [String: Any] else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    if let command = ownedCommand(handler: handler, vendor: vendor) {
                        owned.append(OwnedHandler(
                            event: event,
                            group: groupIndex,
                            index: handlerIndex,
                            path: command.path,
                            isGuard: command.isGuard,
                            matcher: group["matcher"] as? String,
                            isAsync: handler["async"] as? Bool == true,
                            timeout: timeout(of: handler)
                        ))
                    }
                }
            }
        }
        return owned
    }

    /// agy's configuration is a map of hook names, and only one of them is ours.
    ///
    /// Everything beside `saqlume` is another person's hook — from a plugin, from
    /// the owner's own hand — and is neither read nor rewritten nor counted. Ours
    /// is written whole: installing is repairing, and an entry switched off with
    /// `enabled: false` comes back on because the button that wrote it says so.
    private static func transformedAgyJSON(
        _ root: [String: Any],
        operation: Operation,
        bridgeURL: URL
    ) throws -> [String: Any] {
        var root = root
        if let standing = root[AgyHookAdapter.hookName], !(standing is [String: Any]) {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        switch operation {
        case .install:
            var entry: [String: Any] = [:]
            for event in AgyHookAdapter.events {
                let command = try command(vendor: .agy, bridgeURL: bridgeURL, event: event)
                entry[event] = [AgyHookAdapter.entry(event: event, command: command)]
            }
            root[AgyHookAdapter.hookName] = entry
        case .remove:
            root.removeValue(forKey: AgyHookAdapter.hookName)
        }
        return root
    }

    /// Every event of ours standing in agy's file, and the bridge each one runs.
    ///
    /// A hook switched off with `enabled: false` stands in the file and does
    /// nothing, so nothing of ours is reported as standing: the panel then says
    /// «not installed» and offers the press that writes the entry back on, which
    /// is the truth about what the owner would get from it.
    private static func agyOwnedHandlers(inConfiguration data: Data) throws -> [OwnedHandler] {
        guard let decoded = try? JSONSerialization.jsonObject(with: data),
              let root = decoded as? [String: Any] else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        guard let standing = root[AgyHookAdapter.hookName] else { return [] }
        guard let entry = standing as? [String: Any] else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        if let enabled = entry["enabled"] as? Bool, !enabled { return [] }
        var owned: [OwnedHandler] = []
        for event in AgyHookAdapter.events {
            guard let values = entry[event] else { continue }
            guard let values = values as? [Any] else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            for (groupIndex, value) in values.enumerated() {
                let handlers: [Any]
                var matcher: String?
                if AgyHookAdapter.isGrouped(event: event) {
                    guard let group = value as? [String: Any],
                          let inner = group["hooks"] as? [Any] else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    handlers = inner
                    matcher = group["matcher"] as? String
                } else {
                    handlers = [value]
                }
                for (handlerIndex, handler) in handlers.enumerated() {
                    guard let handler = handler as? [String: Any] else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    if let command = ownedCommand(handler: handler, vendor: .agy) {
                        owned.append(OwnedHandler(
                            event: event,
                            group: groupIndex,
                            index: handlerIndex,
                            path: command.path,
                            isGuard: command.isGuard,
                            matcher: matcher,
                            isAsync: handler["async"] as? Bool == true,
                            timeout: timeout(of: handler)
                        ))
                    }
                }
            }
        }
        return owned
    }

    private func transformedJSON(
        _ root: [String: Any],
        operation: Operation,
        vendor: AgentVendor,
        command: String,
        bridgeURL: URL,
        statusLine: StatusLineChange
    ) throws -> [String: Any] {
        // agy's file is shaped by name rather than by event, and the names beside
        // ours belong to other people. It gets its own walk rather than a branch
        // inside this one.
        if vendor == .agy {
            return try Self.transformedAgyJSON(root, operation: operation, bridgeURL: bridgeURL)
        }
        var root = root
        let originalHooks = root["hooks"]
        guard originalHooks == nil || originalHooks is [String: Any] else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        var hooks = originalHooks as? [String: Any] ?? [:]
        let supported = Self.supportedEvents(for: vendor)
        let guards = operation == .install ? Self.guards(for: vendor) : []
        let guardLine = guards.isEmpty
            ? nil : try Self.command(vendor: vendor, bridgeURL: bridgeURL, isGuard: true)
        func eventGroup(_ event: String) -> [String: Any] {
            let handler = vendor == .codex
                ? CodexHookAdapter.handler(event: event, command: command)
                : ClaudeHookAdapter.handler(event: event, command: command)
            return ["hooks": [handler]]
        }
        // The events whose handler a group of ours already stands for, and the
        // guards, by their place among [guards]: written anew in its place.
        var placedHandlers: Set<String> = []
        var placedGuards: Set<Int> = []
        // The guard a group of ours on `event` is written anew as: the one
        // behind the same matcher, so that of two guards on one event neither
        // takes the other's place; behind a matcher of no guard, the first
        // one of the event no group stands for.
        func guardIndex(on event: String, matcher: String?, standing: [String?]) -> Int? {
            let free = guards.indices.filter { guards[$0].shape.event == event && !placedGuards.contains($0) }
            return free.first { guards[$0].shape.matcher == matcher }
                ?? free.first { !standing.contains(guards[$0].shape.matcher) }
        }

        for event in hooks.keys {
            guard let groups = hooks[event] as? [Any] else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            var retainedGroups: [[String: Any]] = []
            let standingGuards = groups.compactMap { value -> String?? in
                guard let group = value as? [String: Any], let values = group["hooks"] as? [[String: Any]],
                      !values.isEmpty,
                      values.allSatisfy({ Self.ownedCommand(handler: $0, vendor: vendor)?.isGuard == true })
                else { return nil }
                return .some(group["matcher"] as? String)
            }
            for value in groups {
                guard var group = value as? [String: Any],
                      let values = group["hooks"] as? [Any] else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                var retainedHandlers: [[String: Any]] = []
                var removedOwnedHandler = false
                var removedGuard = false
                for value in values {
                    guard let handler = value as? [String: Any] else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    if let owned = Self.ownedCommand(handler: handler, vendor: vendor) {
                        removedOwnedHandler = true
                        removedGuard = removedGuard || owned.isGuard
                    } else {
                        retainedHandlers.append(handler)
                    }
                }
                if retainedHandlers.isEmpty, removedOwnedHandler {
                    // A group of ours alone is written anew where it stands,
                    // not dropped and appended: Codex keys its owner's review
                    // of a handler by its place (`pre_tool_use:1:0`), and a
                    // group of someone else's after ours would move into our
                    // place and read as changed. A second group of ours for
                    // the same handler goes.
                    if removedGuard {
                        if let guardLine,
                           let index = guardIndex(
                               on: event, matcher: group["matcher"] as? String, standing: standingGuards) {
                            placedGuards.insert(index)
                            retainedGroups.append(guards[index].entry(guardLine))
                        }
                    } else if operation == .install, supported.contains(event),
                              placedHandlers.insert(event).inserted {
                        retainedGroups.append(eventGroup(event))
                    }
                    continue
                }
                if !retainedHandlers.isEmpty || !removedOwnedHandler {
                    group["hooks"] = retainedHandlers
                    retainedGroups.append(group)
                }
            }
            if retainedGroups.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = retainedGroups
            }
        }

        if operation == .install {
            for event in supported where !placedHandlers.contains(event) {
                var groups = hooks[event] as? [[String: Any]] ?? []
                groups.append(eventGroup(event))
                hooks[event] = groups
            }
            // The guard after the event handler, so the handler keeps the
            // place it had before there was a guard, and with it whatever
            // review Codex recorded of it there.
            if let guardLine {
                for index in guards.indices where !placedGuards.contains(index) {
                    let event = guards[index].shape.event
                    var groups = hooks[event] as? [[String: Any]] ?? []
                    groups.append(guards[index].entry(guardLine))
                    hooks[event] = groups
                }
            }
        }
        // Removing from a config that never had a hooks section must leave it byte
        // identical: adding an empty section here would rewrite and back up a file
        // Saqlume never touched.
        if !hooks.isEmpty || originalHooks != nil {
            root["hooks"] = hooks
        }
        if vendor == .claude {
            Self.transformStatusLine(in: &root, change: statusLine, bridgeURL: bridgeURL)
        }
        return root
    }

    private static let statusLineKey = "statusLine"

    /// Claude Code's status line, wrapped by the owner's install and given
    /// back by his remove (`StatusLineOnInstall`, `StatusLineOnRemove`). It
    /// is the only place Claude Code hands out its rate limits, and a user
    /// has one line, so ours stands there and runs his.
    ///
    /// Wrapping puts his line inside ours and leaves every other key of the
    /// entry as he wrote it. A line of ours is written anew at this bridge
    /// with the line it already held, so ours never ends up inside ours. A
    /// line Claude Code could not run — not an object, or with no command to
    /// read — is no line of his to keep: ours stands alone in its place.
    ///
    /// Moving ours touches only a line of ours at another bridge, and only
    /// its command: the line inside goes with it as it was.
    ///
    /// Unwrapping gives his line back into `command`, with the keys beside
    /// it, and takes an entry that was ours alone away. A line that is not
    /// ours is left as it is, so a file with nothing of ours stays as it was.
    private static func transformStatusLine(
        in root: inout [String: Any],
        change: StatusLineChange,
        bridgeURL: URL
    ) {
        let standing = root[statusLineKey] as? [String: Any]
        let command = standing?["command"] as? String
        let owned = command.flatMap(ownedStatusLine)
        switch change {
        case .untouched:
            return
        case .repathOurs:
            guard var line = standing, let owned, owned.bridgePath != bridgeURL.path else { return }
            line["command"] = statusLineCommand(bridgeURL: bridgeURL, then: owned.then)
            root[statusLineKey] = line
        case .wrap:
            guard var line = standing, let command else {
                root[statusLineKey] = [
                    "type": "command",
                    "command": statusLineCommand(bridgeURL: bridgeURL, then: nil),
                ]
                return
            }
            let then: String? = if let owned { owned.then } else { command }
            line["type"] = "command"
            line["command"] = statusLineCommand(bridgeURL: bridgeURL, then: then)
            root[statusLineKey] = line
        case .unwrap:
            guard var line = standing, let owned else { return }
            if let then = owned.then {
                line["command"] = then
                root[statusLineKey] = line
            } else {
                root.removeValue(forKey: statusLineKey)
            }
        }
    }

    /// Whether Claude Code's status line runs this bridge: ours, at this
    /// path, under the one type Claude Code runs a line of.
    ///
    /// A line of ours at another bridge is not standing, whatever the hooks
    /// beside it say: the bridge it names may be one that predates the
    /// status-line mode, and the press that moves the hooks moves it too.
    private static func statusLineStands(inConfiguration data: Data, bridgeURL: URL) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let line = root[statusLineKey] as? [String: Any],
              line["type"] as? String == "command",
              let command = line["command"] as? String,
              let owned = ownedStatusLine(command) else {
            return false
        }
        return owned.bridgePath == bridgeURL.path
    }

    private func prepareCodexConfig(snapshot: Snapshot) throws -> PreparedMutation {
        guard case let .existing(data, _) = snapshot else {
            return PreparedMutation(url: codexConfigURL, original: snapshot, replacement: nil)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        let enabled = try Self.enablingHooks(inTOML: source)
        return PreparedMutation(
            url: codexConfigURL,
            original: snapshot,
            replacement: enabled == source ? nil : Data(enabled.utf8)
        )
    }

    private func prepareCodexConfig(
        snapshot: Snapshot,
        disablingWhenNoHooksRemainIn hooks: Data
    ) throws -> PreparedMutation {
        guard case let .existing(data, _) = snapshot else {
            return PreparedMutation(url: codexConfigURL, original: snapshot, replacement: nil)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        guard Self.hasNoHandlers(in: hooks) else {
            return PreparedMutation(url: codexConfigURL, original: snapshot, replacement: nil)
        }
        let disabled = Self.disablingHooks(inTOML: source)
        return PreparedMutation(
            url: codexConfigURL,
            original: snapshot,
            replacement: disabled == source ? nil : Data(disabled.utf8)
        )
    }

    static func hasNoHandlers(in hooks: Data) -> Bool {
        guard !hooks.isEmpty,
              let decoded = try? JSONSerialization.jsonObject(with: hooks),
              let root = decoded as? [String: Any] else {
            return true
        }
        guard let events = root["hooks"] as? [String: Any] else { return true }
        return events.values.allSatisfy { ($0 as? [Any])?.isEmpty ?? true }
    }

    static func disablingHooks(inTOML source: String) -> String {
        source.replacingOccurrences(of: "hooks = true", with: "hooks = false")
    }

    private func commitCodex(
        config: PreparedMutation,
        hooks: PreparedMutation
    ) throws {
        let mutations = [config, hooks].filter { $0.replacement != nil }
        guard !mutations.isEmpty else { return }

        var staged: [StagedMutation] = []
        var temporaryURLs: [URL] = []
        do {
            for mutation in mutations {
                let forward = try stageArtifact(
                    mutation.replacement!,
                    for: mutation.url,
                    permissions: permissions(for: mutation.original),
                    kind: .forward
                )
                temporaryURLs.append(forward.url)
                staged.append(StagedMutation(
                    mutation: mutation,
                    forwardURL: forward.url,
                    forwardIdentity: forward.identity,
                    rollbackURL: nil,
                    backup: nil
                ))
            }
            for index in staged.indices {
                guard case let .existing(originalData, permissions) = staged[index].mutation.original
                else { continue }
                let rollback = try stageArtifact(
                    originalData,
                    for: staged[index].mutation.url,
                    permissions: permissions,
                    kind: .rollback
                )
                staged[index].rollbackURL = rollback.url
                temporaryURLs.append(rollback.url)
            }
            for index in staged.indices {
                guard let destination = try backupDestinationIfNeeded(
                    url: staged[index].mutation.url,
                    snapshot: staged[index].mutation.original
                ), case let .existing(originalData, _) = staged[index].mutation.original else {
                    continue
                }
                let backup = try stageArtifact(
                    originalData,
                    for: destination,
                    permissions: 0o600,
                    kind: .backup
                )
                staged[index].backup = StagedBackup(
                    temporaryURL: backup.url,
                    destinationURL: destination
                )
                temporaryURLs.append(backup.url)
            }
        } catch {
            for url in temporaryURLs { _ = unlink(url.path) }
            throw Self.editorError(error)
        }
        defer {
            for url in temporaryURLs { _ = unlink(url.path) }
        }

        guard try snapshotMatches(config.original, at: config.url),
              try snapshotMatches(hooks.original, at: hooks.url) else {
            throw HookConfigurationEditorError.concurrentModification
        }

        for item in staged {
            if let backup = item.backup {
                try publishBackup(backup)
            }
        }

        var applied: [StagedMutation] = []
        do {
            for item in staged {
                try replaceWithForwardArtifact(item)
                applied.append(item)
                try syncDirectory(containing: item.mutation.url)
            }
        } catch {
            let forwardError = Self.editorError(error)
            var rollbackErrors: [HookConfigurationEditorError] = []
            for item in applied.reversed() {
                do {
                    try rollback(item)
                } catch {
                    rollbackErrors.append(Self.editorError(error))
                }
            }
            guard !rollbackErrors.isEmpty else { throw forwardError }
            throw HookConfigurationEditorError.rollbackFailed(
                forward: forwardError,
                rollback: rollbackErrors
            )
        }
    }

    private func replaceWithForwardArtifact(_ item: StagedMutation) throws {
        do {
            try beforeReplace(item.mutation.url)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        guard try snapshotMatches(item.mutation.original, at: item.mutation.url) else {
            throw HookConfigurationEditorError.concurrentModification
        }
        do {
            try beforeRename(item.mutation.url, .forward)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }

        let result: Int32
        switch item.mutation.original {
        case .absent:
            result = renamex_np(
                item.forwardURL.path,
                item.mutation.url.path,
                UInt32(RENAME_EXCL)
            )
        case .existing:
            result = Libc.rename(item.forwardURL.path, item.mutation.url.path)
        }
        guard result == 0 else {
            if errno == EEXIST { throw HookConfigurationEditorError.concurrentModification }
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
    }

    private func rollback(_ item: StagedMutation) throws {
        guard let replacement = item.mutation.replacement,
              try installedArtifactMatches(
                  url: item.mutation.url,
                  identity: item.forwardIdentity,
                  data: replacement,
                  permissions: permissions(for: item.mutation.original)
              ) else {
            throw HookConfigurationEditorError.concurrentModification
        }
        do {
            try beforeRename(item.mutation.url, .rollback)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }

        switch item.mutation.original {
        case .absent:
            guard unlink(item.mutation.url.path) == 0 else {
                throw HookConfigurationEditorError.atomicReplacementFailed
            }
        case .existing:
            guard let rollbackURL = item.rollbackURL,
                  Libc.rename(rollbackURL.path, item.mutation.url.path) == 0 else {
                throw HookConfigurationEditorError.atomicReplacementFailed
            }
        }
        try syncDirectory(containing: item.mutation.url)
    }

    private static func enablingHooks(inTOML source: String) throws -> String {
        let parsed = try hooksAssignment(inTOML: source)
        guard let effective = parsed.assignment, !effective.enabled else { return source }
        var lines = parsed.lines
        lines[effective.lineIndex] = try replacingFalseTOMLValue(in: lines[effective.lineIndex])
        return lines.joined(separator: "\n")
    }

    /// Whether Codex hooks are switched off by an explicit `false`.
    ///
    /// A key that is not there is not «off». The installer never writes one that
    /// was not already there, and the owner's own `config.toml` carries no
    /// `[features]` section at all while his Codex hooks run — so calling a
    /// missing key a fault would declare a working installation broken.
    private static func hooksDisabled(inTOML source: String) throws -> Bool {
        guard let assignment = try hooksAssignment(inTOML: source).assignment else { return false }
        return !assignment.enabled
    }

    private static func hooksAssignment(
        inTOML source: String
    ) throws -> (lines: [String], assignment: TOMLFeatureAssignment?) {
        let lines = source.scalarComponents(separatedBy: "\n")
        var lexer = TOMLStatementLexer()
        var tablePath: [String] = []
        var relevantTables = Set<TOMLPath>()
        var assignmentsByLayer: [String: TOMLFeatureAssignment] = [:]
        var seenAssignments = Set<TOMLPath>()
        var configuredProfile: String?

        for (lineIndex, line) in lines.enumerated() {
            guard let code = try lexer.code(in: line) else {
                continue
            }
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[") {
                let isArray = trimmed.hasPrefix("[[")
                let openingCount = isArray ? 2 : 1
                let closing = isArray ? "]]" : "]"
                guard trimmed.hasSuffix(closing),
                      trimmed.count > openingCount + closing.count else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                let inner = String(trimmed.dropFirst(openingCount).dropLast(closing.count))
                guard let parsed = tomlPath(inner) else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                tablePath = parsed.components
                if isRelevantTOMLPath(parsed.components), parsed.containsQuotedComponent {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                if parsed.components.first == "features"
                    || parsed.components.first == "profiles" {
                    guard !isArray,
                          relevantTables.insert(TOMLPath(parsed.components)).inserted else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                }
                continue
            }

            guard let equalsIndex = topLevelEquals(in: code) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            let rawKey = String(code[..<equalsIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValue = String(code[code.index(after: equalsIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let keyPath = tomlPath(rawKey) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            let fullPath = tablePath + keyPath.components
            if isRelevantTOMLPath(fullPath), keyPath.containsQuotedComponent {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            let assignmentIdentity = TOMLPath(fullPath)

            if fullPath == ["profile"] {
                guard configuredProfile == nil,
                      seenAssignments.insert(assignmentIdentity).inserted,
                      let profile = simpleTOMLString(rawValue),
                      isBareTOMLComponent(profile),
                      profile.utf8.count <= 128 else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                configuredProfile = profile
                continue
            }

            if let feature = try featureAssignment(
                fullPath: fullPath,
                lineIndex: lineIndex,
                rawValue: rawValue
            ) {
                guard seenAssignments.insert(assignmentIdentity).inserted else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                let layerIdentity = feature.layer ?? "<root>"
                guard assignmentsByLayer[layerIdentity] == nil else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                assignmentsByLayer[layerIdentity] = feature
                continue
            }

            if isUnsupportedRelevantPath(fullPath) {
                throw HookConfigurationEditorError.malformedConfiguration
            }
        }

        guard lexer.isComplete else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        let rootAssignment = assignmentsByLayer["<root>"]
        return (lines, configuredProfile.flatMap { assignmentsByLayer[$0] } ?? rootAssignment)
    }

    private enum TOMLMultilineDelimiter: String, CaseIterable {
        case basic = "\"\"\""
        case literal = "'''"

        init?(character: Character) {
            switch character {
            case "\"": self = .basic
            case "'": self = .literal
            default: return nil
            }
        }

        var quote: Character {
            switch self {
            case .basic: "\""
            case .literal: "'"
            }
        }
    }

    private struct TOMLStatementLexer {
        private var valueLexer: TOMLValueLexer?

        var isComplete: Bool { valueLexer == nil }

        mutating func code(in line: String) throws -> String? {
            if var valueLexer {
                try valueLexer.consumeContinuation(line)
                self.valueLexer = valueLexer.isComplete ? nil : valueLexer
                return nil
            }

            let characters = Array(line)
            var start = 0
            skipHorizontalWhitespace(in: characters, index: &start)
            if start == characters.count
                || isTerminalCarriageReturn(in: characters, at: start)
                || characters[start] == "#" {
                return nil
            }

            if characters[start] == "[" {
                return try standaloneCode(in: characters)
            }

            guard let equalsIndex = try assignmentEquals(in: characters, startingAt: start) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            var value = TOMLValueLexer()
            let codeEnd = try value.consume(
                characters,
                startingAt: equalsIndex + 1
            )
            valueLexer = value.isComplete ? nil : value
            return String(characters[..<codeEnd])
        }

        private func standaloneCode(in characters: [Character]) throws -> String {
            var quote: Character?
            var escaped = false
            var index = 0
            while index < characters.count {
                let character = characters[index]
                if let activeQuote = quote {
                    if activeQuote == "\"", character == "\\", !escaped {
                        escaped = true
                    } else {
                        if character == activeQuote, !escaped { quote = nil }
                        escaped = false
                    }
                    index += 1
                    continue
                }
                if character == "\"" || character == "'" {
                    guard repeatedCharacterCount(
                        character,
                        in: characters,
                        startingAt: index
                    ) < 3 else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    quote = character
                } else if character == "#" {
                    return String(characters[..<index])
                }
                index += 1
            }
            guard quote == nil else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            return String(characters)
        }

        private func assignmentEquals(
            in characters: [Character],
            startingAt start: Int
        ) throws -> Int? {
            var quote: Character?
            var escaped = false
            var index = start
            while index < characters.count {
                let character = characters[index]
                if let activeQuote = quote {
                    if activeQuote == "\"", character == "\\", !escaped {
                        escaped = true
                    } else {
                        if character == activeQuote, !escaped { quote = nil }
                        escaped = false
                    }
                } else if character == "\"" || character == "'" {
                    guard repeatedCharacterCount(
                        character,
                        in: characters,
                        startingAt: index
                    ) < 3 else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    quote = character
                } else if character == "=" {
                    return index
                } else if character == "#" || character == "[" || character == "]"
                            || character == "{" || character == "}" || character == "," {
                    return nil
                }
                index += 1
            }
            guard quote == nil else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            return nil
        }
    }

    private struct TOMLValueLexer {
        private enum RootPhase: Equatable {
            case value
            case complete
        }

        private enum ArrayPhase: Equatable {
            case valueOrEnd
            case separatorOrEnd
        }

        private enum InlineTablePhase {
            case keyOrEnd(allowsClose: Bool)
            case value
            case separatorOrEnd
        }

        private enum Container {
            case array(ArrayPhase)
            case inlineTable(InlineTablePhase)
        }

        private var rootPhase = RootPhase.value
        private var containers: [Container] = []
        private var multilineDelimiter: TOMLMultilineDelimiter?

        var isComplete: Bool {
            rootPhase == .complete && containers.isEmpty && multilineDelimiter == nil
        }

        mutating func consumeContinuation(_ line: String) throws {
            _ = try consume(Array(line), startingAt: 0)
        }

        mutating func consume(
            _ characters: [Character],
            startingAt start: Int
        ) throws -> Int {
            var codeEnd = characters.count
            var index = start

            while index < characters.count {
                if let delimiter = multilineDelimiter {
                    try consumeMultilineString(
                        delimiter,
                        in: characters,
                        index: &index
                    )
                    if multilineDelimiter != nil { break }
                    try completeValue()
                    continue
                }

                switch currentExpectation() {
                case .rootValue:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    guard index < characters.count,
                          !isTerminalCarriageReturn(in: characters, at: index),
                          characters[index] != "#" else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    try consumeValue(in: characters, index: &index)

                case .rootEnd:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    if index == characters.count
                        || isTerminalCarriageReturn(in: characters, at: index) {
                        index = characters.count
                    } else if characters[index] == "#" {
                        codeEnd = index
                        index = characters.count
                    } else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }

                case .arrayValueOrEnd:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    if index == characters.count
                        || isTerminalCarriageReturn(in: characters, at: index) {
                        index = characters.count
                    } else if characters[index] == "#" {
                        codeEnd = index
                        index = characters.count
                    } else if characters[index] == "]" {
                        containers.removeLast()
                        index += 1
                        try completeValue()
                    } else {
                        try consumeValue(in: characters, index: &index)
                    }

                case .arraySeparatorOrEnd:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    if index == characters.count
                        || isTerminalCarriageReturn(in: characters, at: index) {
                        index = characters.count
                    } else if characters[index] == "#" {
                        codeEnd = index
                        index = characters.count
                    } else if characters[index] == "," {
                        containers[containers.count - 1] = .array(.valueOrEnd)
                        index += 1
                    } else if characters[index] == "]" {
                        containers.removeLast()
                        index += 1
                        try completeValue()
                    } else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }

                case let .inlineKeyOrEnd(allowsClose):
                    skipHorizontalWhitespace(in: characters, index: &index)
                    guard index < characters.count,
                          !isTerminalCarriageReturn(in: characters, at: index),
                          characters[index] != "#" else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    if characters[index] == "}" {
                        guard allowsClose else {
                            throw HookConfigurationEditorError.malformedConfiguration
                        }
                        containers.removeLast()
                        index += 1
                        try completeValue()
                    } else {
                        try consumeInlineKey(in: characters, index: &index)
                    }

                case .inlineValue:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    guard index < characters.count,
                          !isTerminalCarriageReturn(in: characters, at: index),
                          characters[index] != "#" else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    try consumeValue(in: characters, index: &index)

                case .inlineSeparatorOrEnd:
                    skipHorizontalWhitespace(in: characters, index: &index)
                    guard index < characters.count,
                          !isTerminalCarriageReturn(in: characters, at: index),
                          characters[index] != "#" else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    if characters[index] == "," {
                        containers[containers.count - 1] = .inlineTable(
                            .keyOrEnd(allowsClose: false)
                        )
                        index += 1
                    } else if characters[index] == "}" {
                        containers.removeLast()
                        index += 1
                        try completeValue()
                    } else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                }
            }

            if multilineDelimiter == nil,
               let finalContainer = containers.last,
               case .inlineTable = finalContainer {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            if multilineDelimiter == nil,
               containers.isEmpty,
               rootPhase == .value {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            return codeEnd
        }

        private enum Expectation {
            case rootValue
            case rootEnd
            case arrayValueOrEnd
            case arraySeparatorOrEnd
            case inlineKeyOrEnd(allowsClose: Bool)
            case inlineValue
            case inlineSeparatorOrEnd
        }

        private func currentExpectation() -> Expectation {
            guard let container = containers.last else {
                return rootPhase == .value ? .rootValue : .rootEnd
            }
            switch container {
            case let .array(phase):
                return phase == .valueOrEnd ? .arrayValueOrEnd : .arraySeparatorOrEnd
            case let .inlineTable(phase):
                switch phase {
                case let .keyOrEnd(allowsClose):
                    return .inlineKeyOrEnd(allowsClose: allowsClose)
                case .value:
                    return .inlineValue
                case .separatorOrEnd:
                    return .inlineSeparatorOrEnd
                }
            }
        }

        private mutating func consumeValue(
            in characters: [Character],
            index: inout Int
        ) throws {
            let character = characters[index]
            if character == "[" {
                containers.append(.array(.valueOrEnd))
                index += 1
                return
            }
            if character == "{" {
                containers.append(.inlineTable(.keyOrEnd(allowsClose: true)))
                index += 1
                return
            }
            if let delimiter = TOMLMultilineDelimiter(character: character),
               repeatedCharacterCount(character, in: characters, startingAt: index) >= 3 {
                multilineDelimiter = delimiter
                index += 3
                return
            }
            if character == "\"" || character == "'" {
                try consumeSingleLineString(in: characters, index: &index)
                try completeValue()
                return
            }

            let start = index
            while index < characters.count,
                  !isBareValueBoundary(characters[index]) {
                index += 1
            }
            let rawValue = String(characters[start..<index])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard isConservativeBareTOMLValue(rawValue) else {
                throw HookConfigurationEditorError.malformedConfiguration
            }
            try completeValue()
        }

        private mutating func consumeSingleLineString(
            in characters: [Character],
            index: inout Int
        ) throws {
            let quote = characters[index]
            index += 1
            var escaped = false
            while index < characters.count {
                let character = characters[index]
                if quote == "\"", character == "\\", !escaped {
                    escaped = true
                    index += 1
                    continue
                }
                if character == quote, !escaped {
                    index += 1
                    return
                }
                if character == "\r" || character == "\n" {
                    break
                }
                escaped = false
                index += 1
            }
            throw HookConfigurationEditorError.malformedConfiguration
        }

        private mutating func consumeMultilineString(
            _ delimiter: TOMLMultilineDelimiter,
            in characters: [Character],
            index: inout Int
        ) throws {
            while index < characters.count {
                guard characters[index] == delimiter.quote else {
                    index += 1
                    continue
                }
                let quoteCount = repeatedCharacterCount(
                    delimiter.quote,
                    in: characters,
                    startingAt: index
                )
                let escapedQuoteCount: Int
                if delimiter == .basic,
                   !consecutiveBackslashCount(
                       in: characters,
                       before: index
                   ).isMultiple(of: 2) {
                    escapedQuoteCount = 1
                } else {
                    escapedQuoteCount = 0
                }
                let delimiterQuoteCount = quoteCount - escapedQuoteCount
                guard delimiterQuoteCount <= 5 else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                index += quoteCount
                guard delimiterQuoteCount >= 3 else { continue }
                multilineDelimiter = nil
                return
            }
        }

        private mutating func consumeInlineKey(
            in characters: [Character],
            index: inout Int
        ) throws {
            let start = index
            var quote: Character?
            var escaped = false
            while index < characters.count {
                let character = characters[index]
                if let activeQuote = quote {
                    if activeQuote == "\"", character == "\\", !escaped {
                        escaped = true
                    } else {
                        if character == activeQuote, !escaped { quote = nil }
                        escaped = false
                    }
                    index += 1
                    continue
                }
                if character == "\"" || character == "'" {
                    guard repeatedCharacterCount(
                        character,
                        in: characters,
                        startingAt: index
                    ) < 3 else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    quote = character
                    index += 1
                } else if character == "=" {
                    let rawKey = String(characters[start..<index])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard tomlPath(rawKey) != nil else {
                        throw HookConfigurationEditorError.malformedConfiguration
                    }
                    containers[containers.count - 1] = .inlineTable(.value)
                    index += 1
                    return
                } else if character == "#" || character == "{" || character == "}"
                            || character == "[" || character == "]" || character == ","
                            || isTerminalCarriageReturn(in: characters, at: index) {
                    break
                } else {
                    index += 1
                }
            }
            throw HookConfigurationEditorError.malformedConfiguration
        }

        private mutating func completeValue() throws {
            guard let container = containers.last else {
                guard rootPhase == .value else {
                    throw HookConfigurationEditorError.malformedConfiguration
                }
                rootPhase = .complete
                return
            }
            switch container {
            case .array(.valueOrEnd):
                containers[containers.count - 1] = .array(.separatorOrEnd)
            case .inlineTable(.value):
                containers[containers.count - 1] = .inlineTable(.separatorOrEnd)
            default:
                throw HookConfigurationEditorError.malformedConfiguration
            }
        }

        private func isBareValueBoundary(_ character: Character) -> Bool {
            character == "," || character == "]" || character == "}"
                || character == "#" || character == "[" || character == "{"
                || character == "\"" || character == "'"
        }

        private func isConservativeBareTOMLValue(_ source: String) -> Bool {
            if ["true", "false", "inf", "+inf", "-inf", "nan", "+nan", "-nan"]
                .contains(source) {
                return true
            }
            let patterns = [
                #"^[+-]?(?:0|[1-9](?:_?[0-9])*)$"#,
                #"^0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*$"#,
                #"^0o[0-7](?:_?[0-7])*$"#,
                #"^0b[01](?:_?[01])*$"#,
                #"^[+-]?(?:(?:0|[1-9](?:_?[0-9])*)\.[0-9](?:_?[0-9])*(?:[eE][+-]?[0-9](?:_?[0-9])*)?|(?:0|[1-9](?:_?[0-9])*)[eE][+-]?[0-9](?:_?[0-9])*)$"#,
                #"^(?:[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:[0-9]{2})?)?|[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?)$"#,
            ]
            return patterns.contains { source.range(of: $0, options: .regularExpression) != nil }
        }
    }

    private struct TOMLFeatureAssignment {
        let layer: String?
        let lineIndex: Int
        let enabled: Bool
    }

    private struct TOMLPath: Hashable {
        let components: [String]

        init(_ components: [String]) {
            self.components = components
        }
    }

    private struct ParsedTOMLPath {
        let components: [String]
        let containsQuotedComponent: Bool
    }

    private static func featureAssignment(
        fullPath: [String],
        lineIndex: Int,
        rawValue: String
    ) throws -> TOMLFeatureAssignment? {
        let layer: String?
        if fullPath.count == 2,
           fullPath[0] == "features",
           fullPath[1] == "hooks" || fullPath[1] == "codex_hooks" {
            layer = nil
        } else if fullPath.count == 4,
                  fullPath[0] == "profiles",
                  fullPath[2] == "features",
                  fullPath[3] == "hooks" || fullPath[3] == "codex_hooks" {
            guard isBareTOMLComponent(fullPath[1]) else { return nil }
            layer = fullPath[1]
        } else {
            return nil
        }
        guard rawValue == "true" || rawValue == "false" else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        return TOMLFeatureAssignment(
            layer: layer,
            lineIndex: lineIndex,
            enabled: rawValue == "true"
        )
    }

    private static func isUnsupportedRelevantPath(_ path: [String]) -> Bool {
        if path == ["features"] || path == ["profiles"] { return true }
        if path.first == "profile" { return true }
        if path.first == "profiles", path.contains("features") {
            return path.last == "hooks" || path.last == "codex_hooks"
                || path.last == "features"
        }
        return path.first == "features"
            && (path.last == "hooks" || path.last == "codex_hooks")
    }

    private static func isRelevantTOMLPath(_ path: [String]) -> Bool {
        path.first == "profile" || path.first == "profiles" || path.first == "features"
    }

    private static func tomlPath(_ source: String) -> ParsedTOMLPath? {
        let characters = Array(source)
        var index = 0
        var components: [String] = []
        var containsQuotedComponent = false

        func skipWhitespace(_ index: inout Int) {
            while index < characters.count,
                  characters[index] == " " || characters[index] == "\t" {
                index += 1
            }
        }

        skipWhitespace(&index)
        while index < characters.count {
            let component: String
            if characters[index] == "\"" || characters[index] == "'" {
                let quote = characters[index]
                containsQuotedComponent = true
                index += 1
                var value = ""
                var closed = false
                while index < characters.count {
                    let character = characters[index]
                    if character == quote {
                        index += 1
                        closed = true
                        break
                    }
                    if quote == "\"", character == "\\" {
                        index += 1
                        guard index < characters.count else { return nil }
                        let escaped = characters[index]
                        switch escaped {
                        case "\"", "\\":
                            value.append(escaped)
                            index += 1
                        case "b":
                            value.append("\u{0008}")
                            index += 1
                        case "t":
                            value.append("\t")
                            index += 1
                        case "n":
                            value.append("\n")
                            index += 1
                        case "f":
                            value.append("\u{000C}")
                            index += 1
                        case "r":
                            value.append("\r")
                            index += 1
                        case "u", "U":
                            let count = escaped == "u" ? 4 : 8
                            index += 1
                            guard index + count <= characters.count else { return nil }
                            let digits = String(characters[index..<(index + count)])
                            guard digits.allSatisfy({ $0.isHexDigit }),
                                  let valueNumber = UInt32(digits, radix: 16),
                                  let scalar = UnicodeScalar(valueNumber) else { return nil }
                            value.unicodeScalars.append(scalar)
                            index += count
                        default:
                            return nil
                        }
                        continue
                    }
                    guard !character.unicodeScalars.contains(where: {
                        CharacterSet.controlCharacters.contains($0)
                    }) else { return nil }
                    value.append(character)
                    index += 1
                }
                guard closed else { return nil }
                component = value
            } else {
                let start = index
                while index < characters.count,
                      characters[index] != ".",
                      characters[index] != " ",
                      characters[index] != "\t" {
                    index += 1
                }
                let value = String(characters[start..<index])
                guard isBareTOMLComponent(value) else { return nil }
                component = value
            }
            components.append(component)
            skipWhitespace(&index)
            guard index < characters.count else { break }
            guard characters[index] == "." else { return nil }
            index += 1
            skipWhitespace(&index)
            guard index < characters.count else { return nil }
        }
        guard !components.isEmpty else { return nil }
        return ParsedTOMLPath(
            components: components,
            containsQuotedComponent: containsQuotedComponent
        )
    }

    private static func isBareTOMLComponent(_ component: String) -> Bool {
        !component.isEmpty && component.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 97...122, 45, 95:
                true
            default:
                false
            }
        }
    }

    private static func simpleTOMLString(_ source: String) -> String? {
        guard source.count >= 2,
              let first = source.first,
              first == "\"" || first == "'",
              source.last == first else {
            return nil
        }
        let value = String(source.dropFirst().dropLast())
        guard !value.contains("\\"), !value.contains(first) else { return nil }
        return value
    }

    private static func topLevelEquals(in source: String) -> String.Index? {
        var quote: Character?
        var escaped = false
        var index = source.startIndex
        while index < source.endIndex {
            let character = source[index]
            if let activeQuote = quote {
                if activeQuote == "\"", character == "\\", !escaped {
                    escaped = true
                } else {
                    if character == activeQuote, !escaped { quote = nil }
                    escaped = false
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "=" {
                return index
            }
            index = source.index(after: index)
        }
        return nil
    }

    private static func repeatedCharacterCount(
        _ character: Character,
        in characters: [Character],
        startingAt start: Int
    ) -> Int {
        var index = start
        while index < characters.count, characters[index] == character {
            index += 1
        }
        return index - start
    }

    private static func skipHorizontalWhitespace(
        in characters: [Character],
        index: inout Int
    ) {
        while index < characters.count,
              characters[index] == " " || characters[index] == "\t" {
            index += 1
        }
    }

    private static func isTerminalCarriageReturn(
        in characters: [Character],
        at index: Int
    ) -> Bool {
        index == characters.count - 1 && characters[index] == "\r"
    }

    private static func consecutiveBackslashCount(
        in characters: [Character],
        before end: Int
    ) -> Int {
        var index = end
        while index > 0, characters[index - 1] == "\\" {
            index -= 1
        }
        return end - index
    }

    private static func replacingFalseTOMLValue(in line: String) throws -> String {
        guard let equalsIndex = topLevelEquals(in: line) else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        var valueStart = line.index(after: equalsIndex)
        while valueStart < line.endIndex,
              line[valueStart] == " " || line[valueStart] == "\t" {
            valueStart = line.index(after: valueStart)
        }
        guard let valueEnd = line.index(valueStart, offsetBy: 5, limitedBy: line.endIndex),
              line[valueStart..<valueEnd] == "false" else {
            throw HookConfigurationEditorError.malformedConfiguration
        }
        var rewritten = line
        rewritten.replaceSubrange(valueStart..<valueEnd, with: "true")
        return rewritten
    }

    /// The line a handler of ours runs. `isGuard` makes it the device guard's
    /// (`--guard`); the bridge refuses a line asking for both that and an
    /// event, so no line here carries both.
    private static func command(
        vendor: AgentVendor,
        bridgeURL: URL,
        event: String? = nil,
        isGuard: Bool = false
    ) throws -> String {
        let path = bridgeURL.path
        guard bridgeURL.isFileURL,
              path.hasPrefix("/"),
              !path.isEmpty,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            throw HookConfigurationEditorError.invalidBridgeURL
        }
        let event = event.map { " --event \($0)" } ?? ""
        let guardFlag = isGuard ? " --guard" : ""
        // The vendor stays last, and that is load-bearing: it is the suffix by
        // which a handler is recognised as Saqlume's however the rest grows.
        return ownerPrefix + shellQuote(path) + event + guardFlag + " --vendor \(vendor.rawValue)"
    }

    /// What a handler of ours runs: the bridge, and whether as the guard.
    private struct OwnedCommand {
        let path: String
        let isGuard: Bool
    }

    /// The bridge our handler runs and whether it runs it as the guard, or
    /// nothing when the handler is not ours.
    ///
    /// The path used to be read and thrown away: any absolute path counted as
    /// ours. That is the right question for «is this mine to rewrite» and the
    /// wrong one for «does it point where I publish», which is what tells an
    /// installation that needs a hand from one that does not.
    private static func ownedCommand(handler: [String: Any], vendor: AgentVendor) -> OwnedCommand? {
        guard handler["type"] as? String == "command",
              handler["args"] == nil,
              let command = handler["command"] as? String else {
            return nil
        }
        let suffix = " --vendor \(vendor.rawValue)"
        guard command.hasPrefix(ownerPrefix),
              command.hasSuffix(suffix),
              command.count >= ownerPrefix.count + suffix.count else {
            return nil
        }
        let tokenStart = command.index(command.startIndex, offsetBy: ownerPrefix.count)
        let tokenEnd = command.index(command.endIndex, offsetBy: -suffix.count)
        var token = String(command[tokenStart..<tokenEnd])
        // What stands between the bridge and the vendor is the guard's flag,
        // or the event, for the vendor whose payload does not name its own.
        // The event is dropped rather than checked: this answers «is this
        // handler mine and where does it point», and which event it stands on
        // is asked of the configuration, not here. The flag is kept: a guard
        // is not the event handler of the event it stands on.
        let guardFlag = " --guard"
        let isGuard = token.hasSuffix(guardFlag)
        if isGuard {
            token.removeLast(guardFlag.count)
        } else if let marker = token.range(of: " --event ", options: .backwards),
                  marker.upperBound < token.endIndex,
                  !token[marker.upperBound...].contains(" ") {
            token = String(token[token.startIndex..<marker.lowerBound])
        }
        guard let path = unquote(token), path.hasPrefix("/") else { return nil }
        guard !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return nil
        }
        return OwnedCommand(path: path, isGuard: isGuard)
    }

    /// Claude Code's status line as Saqlume writes it: the bridge in its
    /// status-line mode, handing over to the user's own line when there was
    /// one.
    ///
    /// The user's line travels inside the entry, quoted into one word, rather
    /// than in Saqlume's data: removing then gives it back out of the same
    /// file, whatever became of the data directory. The bridge is the one the
    /// hooks of the same press run — `apply` has already refused a bridge URL
    /// a hook line could not name — and the vendor stays last, as in every
    /// line of ours.
    static func statusLineCommand(bridgeURL: URL, then: String?) -> String {
        let then = then.map { " --then " + shellQuote($0) } ?? ""
        return ownerPrefix + shellQuote(bridgeURL.path) + statusLineFlag + then
            + " --vendor \(AgentVendor.claude.rawValue)"
    }

    /// The bridge our status line runs and the user's line it hands over to,
    /// or nothing when the line is not ours.
    ///
    /// The vendor is cut off the end and the rest read from the left, a word
    /// at a time, rather than by prefix and suffix alone as a hook line is:
    /// the user's line inside may itself end in ` --vendor claude` or hold
    /// ` --status-line`, and only the quoting says where the bridge stops.
    /// Each quoted word must be exactly what `shellQuote` writes, so
    /// whatever `statusLineCommand` wrote reads back here as it went in, and
    /// a line with anything more or less in it is not ours.
    ///
    /// All of it by Unicode scalars, as `shellQuote` writes and the shell
    /// reads. By characters, a line starting with a combining mark or ending
    /// with a prepended one fused with the quote beside it, and our own
    /// wrapper read as someone else's: every repair wrapped it once more, and
    /// removing left it standing.
    static func ownedStatusLine(_ command: String) -> (bridgePath: String, then: String?)? {
        var rest = command.unicodeScalars[...]
        guard take(ownerPrefix, from: &rest),
              takeSuffix(" --vendor \(AgentVendor.claude.rawValue)", from: &rest),
              let path = takeQuotedWord(from: &rest),
              path.unicodeScalars.first == "/",
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              take(statusLineFlag, from: &rest) else {
            return nil
        }
        if rest.isEmpty { return (path, nil) }
        // What is left is the one word of the user's line and nothing after
        // it: the vendor was cut off the end above.
        guard take(" --then ", from: &rest),
              let then = takeQuotedWord(from: &rest),
              rest.isEmpty else {
            return nil
        }
        return (path, then)
    }

    private static let statusLineFlag = " --status-line"

    /// Moves `text` past `literal` when it starts with it, scalar for scalar.
    private static func take(_ literal: String, from text: inout Substring.UnicodeScalarView) -> Bool {
        guard text.starts(with: literal.unicodeScalars) else { return false }
        text = text.dropFirst(literal.unicodeScalars.count)
        return true
    }

    /// Cuts `literal` off the end of `text` when it ends with it, scalar for
    /// scalar.
    private static func takeSuffix(_ literal: String, from text: inout Substring.UnicodeScalarView) -> Bool {
        guard text.reversed().starts(with: literal.unicodeScalars.reversed()) else { return false }
        text = text.dropLast(literal.unicodeScalars.count)
        return true
    }

    /// The word `shellQuote` wrote at the start of `text`, unquoted, with
    /// `text` moved past it; nothing when `text` does not start with one.
    /// A quote closes the word unless `\''` follows it, which is a quote
    /// inside it.
    private static func takeQuotedWord(from text: inout Substring.UnicodeScalarView) -> String? {
        guard text.first == "'" else { return nil }
        let escapedQuote = "\\''".unicodeScalars
        var rest = text.dropFirst()
        var word = String.UnicodeScalarView()
        while let close = rest.firstIndex(of: "'") {
            word.append(contentsOf: rest[..<close])
            rest = rest[rest.index(after: close)...]
            guard rest.starts(with: escapedQuote) else {
                text = rest
                return String(word)
            }
            word.append("'")
            rest = rest.dropFirst(escapedQuote.count)
        }
        return nil
    }

    /// `value` as one single-quoted word of the shell, each quote in it
    /// written `'\''`.
    ///
    /// Scalar by scalar, because the shell reads bytes and a quote is one
    /// byte in UTF-8 that no other scalar contains. Foundation's search
    /// compares composed characters instead and passed over a quote that a
    /// combining mark follows (`'\u{301}`), leaving the shell an unclosed
    /// quote: the line failed to parse while every reading here said it
    /// stood. A value without such a pair comes out as it always did.
    private static func shellQuote(_ value: String) -> String {
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in value.unicodeScalars {
            if scalar == "'" {
                quoted.append(contentsOf: "'\\''".unicodeScalars)
            } else {
                quoted.append(scalar)
            }
        }
        quoted.append("'")
        return String(quoted)
    }

    /// What `shellQuote` was given, when `token` is exactly one word it
    /// wrote, and nothing otherwise.
    private static func unquote(_ token: String) -> String? {
        var scalars = token.unicodeScalars[...]
        guard let word = takeQuotedWord(from: &scalars), scalars.isEmpty else { return nil }
        return word
    }

    private func snapshot(at url: URL) throws -> Snapshot {
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            if errno == ENOENT { return .absent }
            throw HookConfigurationEditorError.unsafeConfigurationFile
        }
        guard status.st_mode & S_IFMT == S_IFREG else {
            throw HookConfigurationEditorError.unsafeConfigurationFile
        }
        do {
            return .existing(
                data: try Data(contentsOf: url),
                permissions: status.st_mode & 0o777
            )
        } catch {
            throw HookConfigurationEditorError.unsafeConfigurationFile
        }
    }

    private func ensurePrivateDirectory(at url: URL) throws {
        var status = stat()
        if lstat(url.path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFDIR else {
                throw HookConfigurationEditorError.unsafeConfigurationFile
            }
            return
        }
        guard errno == ENOENT else {
            throw HookConfigurationEditorError.unsafeConfigurationFile
        }
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: url.path
            )
            guard lstat(url.path, &status) == 0,
                  status.st_mode & S_IFMT == S_IFDIR else {
                throw HookConfigurationEditorError.unsafeConfigurationFile
            }
        } catch {
            if let error = error as? HookConfigurationEditorError { throw error }
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
    }

    private func permissions(for snapshot: Snapshot) -> mode_t {
        switch snapshot {
        case .absent:
            0o600
        case let .existing(_, permissions):
            permissions
        }
    }

    private func stageArtifact(
        _ data: Data,
        for destination: URL,
        permissions: mode_t,
        kind: HookConfigurationArtifactKind
    ) throws -> (url: URL, identity: FileIdentity) {
        let url = destination.deletingLastPathComponent().appendingPathComponent(
            ".\(destination.lastPathComponent).saqlume-tmp-\(UUID().uuidString)"
        )
        do {
            try beforeStageArtifact(url, kind)
            try writeNewFile(data, to: url, permissions: permissions)
            return (url, try fileIdentity(at: url))
        } catch {
            _ = unlink(url.path)
            throw Self.editorError(error)
        }
    }

    private func fileIdentity(at url: URL) throws -> FileIdentity {
        var status = stat()
        guard lstat(url.path, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        return FileIdentity(device: status.st_dev, inode: status.st_ino)
    }

    private func installedArtifactMatches(
        url: URL,
        identity: FileIdentity,
        data: Data,
        permissions: mode_t
    ) throws -> Bool {
        do {
            guard try fileIdentity(at: url) == identity,
                  case let .existing(currentData, currentPermissions) = try snapshot(at: url) else {
                return false
            }
            return currentData == data && currentPermissions == permissions
        } catch {
            return false
        }
    }

    private func backupDestinationIfNeeded(url: URL, snapshot: Snapshot) throws -> URL? {
        guard case .existing = snapshot else { return nil }
        let directory = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent + ".saqlume-backup-"
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        guard !names.contains(where: { $0.hasPrefix(prefix) }) else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return directory.appendingPathComponent(prefix + formatter.string(from: now()))
    }

    private func publishBackup(_ backup: StagedBackup) throws {
        guard renamex_np(
            backup.temporaryURL.path,
            backup.destinationURL.path,
            UInt32(RENAME_EXCL)
        ) == 0 else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        try syncDirectory(containing: backup.destinationURL)
    }

    private func syncDirectory(containing url: URL) throws {
        do {
            try beforeDirectorySync(url)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        let descriptor = Libc.open(
            url.deletingLastPathComponent().path,
            O_RDONLY | O_CLOEXEC
        )
        guard descriptor >= 0 else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        defer { Libc.close(descriptor) }
        guard fsync(descriptor) == 0 else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
    }

    private static func editorError(_ error: Error) -> HookConfigurationEditorError {
        error as? HookConfigurationEditorError ?? .atomicReplacementFailed
    }

    private func backupIfNeeded(url: URL, snapshot: Snapshot) throws {
        guard case let .existing(data, _) = snapshot,
              let backup = try backupDestinationIfNeeded(url: url, snapshot: snapshot) else {
            return
        }
        do {
            try beforeStageArtifact(backup, .backup)
            try writeNewFile(data, to: backup, permissions: 0o600)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
    }

    private func atomicWrite(
        _ data: Data,
        to url: URL,
        replacing snapshot: Snapshot,
        invokeBeforeReplace: Bool = true,
        artifactKind: HookConfigurationArtifactKind = .forward
    ) throws {
        let temporaryURL = url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.lastPathComponent).saqlume-tmp-\(UUID().uuidString)"
        )
        let permissions: mode_t
        switch snapshot {
        case .absent:
            permissions = 0o600
        case let .existing(_, existingPermissions):
            permissions = existingPermissions
        }
        do {
            try beforeStageArtifact(temporaryURL, artifactKind)
            try writeNewFile(data, to: temporaryURL, permissions: permissions)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        defer { _ = unlink(temporaryURL.path) }

        if invokeBeforeReplace {
            do {
                try beforeReplace(url)
            } catch {
                throw HookConfigurationEditorError.atomicReplacementFailed
            }
        }
        guard try snapshotMatches(snapshot, at: url) else {
            throw HookConfigurationEditorError.concurrentModification
        }
        do {
            try beforeRename(url, artifactKind == .rollback ? .rollback : .forward)
        } catch {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }

        let result: Int32
        switch snapshot {
        case .absent:
            result = renamex_np(temporaryURL.path, url.path, UInt32(RENAME_EXCL))
        case .existing:
            result = Libc.rename(temporaryURL.path, url.path)
        }
        guard result == 0 else {
            if errno == EEXIST { throw HookConfigurationEditorError.concurrentModification }
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        let directoryDescriptor = Libc.open(
            url.deletingLastPathComponent().path,
            O_RDONLY | O_CLOEXEC
        )
        if directoryDescriptor >= 0 {
            _ = fsync(directoryDescriptor)
            Libc.close(directoryDescriptor)
        }
    }

    private func snapshotMatches(_ expected: Snapshot, at url: URL) throws -> Bool {
        switch (expected, try snapshot(at: url)) {
        case (.absent, .absent):
            true
        case let (.existing(expectedData, expectedMode), .existing(actualData, actualMode)):
            expectedData == actualData && expectedMode == actualMode
        default:
            false
        }
    }

    private func writeNewFile(_ data: Data, to url: URL, permissions: mode_t) throws {
        let descriptor = Libc.open(
            url.path,
            O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
            permissions
        )
        guard descriptor >= 0 else { throw HookConfigurationEditorError.atomicReplacementFailed }
        var succeeded = false
        defer {
            Libc.close(descriptor)
            if !succeeded { _ = unlink(url.path) }
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Libc.write(
                    descriptor,
                    base.advanced(by: offset),
                    bytes.count - offset
                )
                if count < 0, errno == EINTR { continue }
                guard count > 0 else {
                    throw HookConfigurationEditorError.atomicReplacementFailed
                }
                offset += count
            }
        }
        guard fchmod(descriptor, permissions) == 0, fsync(descriptor) == 0 else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        succeeded = true
    }
}

private final class HookConfigurationLock {
    private let stateLock = NSLock()
    private var descriptor: Int32?

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        release()
    }

    static func acquire(at url: URL) throws -> HookConfigurationLock {
        let descriptor = Libc.open(
            url.path,
            O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
            mode_t(0o600)
        )
        guard descriptor >= 0 else {
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        guard fchmod(descriptor, 0o600) == 0, flock(descriptor, LOCK_EX) == 0 else {
            Libc.close(descriptor)
            throw HookConfigurationEditorError.atomicReplacementFailed
        }
        return HookConfigurationLock(descriptor: descriptor)
    }

    func release() {
        stateLock.lock()
        let descriptor = descriptor
        self.descriptor = nil
        stateLock.unlock()
        if let descriptor {
            _ = flock(descriptor, LOCK_UN)
            Libc.close(descriptor)
        }
    }
}
