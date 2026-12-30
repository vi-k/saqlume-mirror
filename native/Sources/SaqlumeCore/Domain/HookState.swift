import Foundation

/// What the helper found when it looked at a vendor's hook configuration.
///
/// The panel used to offer «Install» and «Repair» side by side because nothing
/// on the wire said which of the two words was true. Both call the same
/// idempotent operation, so what was missing was never the action — it was the
/// knowledge.
enum HookInstallationState: String, CaseIterable, Codable, Equatable, Sendable {
    /// No handler of ours stands in the vendor's configuration.
    case absent

    /// A handler stands on every event of this build, points at the published
    /// bridge, and the bridge is the one this helper ships.
    case ready

    /// A handler stands, but something about it is wrong. `reasons` says what.
    case needsRepair

    /// The configuration does not parse, or is not a plain file. Installing and
    /// removing would fail on it too, so the owner is told rather than offered a
    /// button that always refuses.
    case unreadable
}

/// Why a standing hook still needs a hand.
///
/// Several can hold at once — a bridge that lags and a handler that misses an
/// event are one press apart but two facts — so this travels as a list.
enum HookRepairReason: String, CaseIterable, Codable, Equatable, Sendable {
    /// The configuration names a bridge that is not there.
    case bridgeMissing

    /// The published bridge is not the one inside this helper's bundle. The
    /// helper republishes it when it starts and when the bundle changes under
    /// it, so this is what stays when that republishing failed, and what a
    /// copy not allowed to publish goes on saying.
    case bridgeStale

    /// Our handler points somewhere other than the bridge this helper publishes.
    case commandElsewhere

    /// Our handler stands on some of this build's events but not all: it was
    /// written by an older build that knew fewer.
    case eventsMissing

    /// The event handlers stand, and the device guard beside them does not:
    /// it is missing, stands on another event or behind another matcher, or
    /// is asynchronous — which a guard cannot be, since the command it
    /// answers for has already run by the time it speaks. The hooks report
    /// everything, and nothing stops a command aimed at a phone someone else
    /// holds.
    case guardMissing

    /// The event handlers stand, and the guard before the session's calls of
    /// the tracker does not (`DeviceGuard.trackerTools`, task 509), as in an
    /// installation of a build before it: the owner's words that did not reach
    /// the console wait for the session's next Bash command.
    case trackerGuardMissing

    /// The event handlers stand, and the guard before the tools that edit
    /// files does not (`SettingsFileGuard`, task 579), as in an installation
    /// of a build before it: a session's edit of the settings file goes past
    /// the checks and the journal.
    case fileGuardMissing

    /// The event handlers stand, and the summary's stop guard
    /// (`SummaryStopGuard`) does not, or stands in a shape that stops
    /// nothing: a session whose call to `set_summary` failed ends its turn
    /// without saying so, and the owner is left with no ways to go on.
    case stopGuardMissing

    /// The event handlers stand, and the guard before the owner's message
    /// does not (`NoTaskGuard`, task 612), as in an installation of a build
    /// before it: a session without a task is not told to offer one.
    case taskGuardMissing

    /// Codex hooks are switched off in `config.toml` by an explicit `false`.
    /// A missing key is not this: Codex needs no key to run hooks, and the
    /// installer never writes one that was not already there.
    case hooksDisabledInConfig

    /// Codex has not been shown this hook, so it will not run it. Trust is
    /// recorded per handler under `[hooks.state]` in `config.toml`, and Codex
    /// says of a handler without one: «1 hook needs review before it can run».
    /// Saqlume writes the handler and never the trust — that review is Codex's
    /// own, and it is where the owner sees the command before it runs inside
    /// his loop.
    case hooksNotTrusted

    /// The event handlers stand, and the question guards on
    /// `PermissionRequest` (`PickerGuard`, `PermissionGuard`) do not, or
    /// stand in a shape that answers nothing — behind the picker alone, as
    /// before the answers to questions of permission: Claude Code's picker
    /// and its questions of permission are answered only in the terminal,
    /// not in the window's conversation.
    case questionGuardMissing

    /// The event handlers stand, and Claude Code's status line does not run
    /// the bridge: the user's own line stands there unwrapped — `/statusline`
    /// writes it anew — or ours names another bridge, or there is none. The
    /// rate limits Claude Code hands only to its status line never reach
    /// the helper. A press wraps the line standing there and keeps it inside.
    case statusLineMissing
}

/// Whether Saqlume's MCP server, `saqlume-mcp`, stands in a vendor's own list
/// of servers. Beside the hook rather than inside its state: the two are
/// installed by one press and stand in different files, and either may be
/// there without the other.
enum MCPServerState: String, CaseIterable, Codable, Equatable, Sendable {
    /// A server named `saqlume` runs the published `saqlume-mcp`.
    case installed

    /// No server named `saqlume`.
    case missing

    /// A server named `saqlume` that is not ours: another command, or a shape
    /// Saqlume does not write. It is left as it stands, and the press does not
    /// touch it.
    case conflict

    /// Saqlume does not install its server into this vendor.
    case unsupported
}

/// Every vendor's answer, as `describe_hooks` gives it.
struct HookStates: Codable, Equatable, Sendable {
    let hooks: [HookState]

    /// The path of `saqlume-mcp` as this helper published it, word for word as
    /// it judges a server's command (`serverState`), or nil while it has none
    /// published. Always on the wire, nil as `null`: the window writes
    /// Claude's server by this path (task 455), where its own environment may
    /// name another folder, and a key missing means a helper from before.
    let mcpServer: String?

    /// The folders of settings of their own beside the usual ones, each with
    /// its `folder` named (task 590).
    let folders: [HookState]

    /// The window is asked to add the server to Claude Code unasked by the
    /// owner: a new installation where it has not stood yet (task 624). On
    /// the wire only when so.
    let claudeServerPending: Bool

    init(
        hooks: [HookState], folders: [HookState] = [], mcpServer: String? = nil, claudeServerPending: Bool = false
    ) {
        self.hooks = hooks
        self.folders = folders
        self.mcpServer = mcpServer
        self.claudeServerPending = claudeServerPending
    }

    private enum CodingKeys: String, CodingKey {
        case hooks
        case folders
        case mcpServer
        case claudeServerPending
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hooks = try container.decode([HookState].self, forKey: .hooks)
        folders = try container.decodeIfPresent([HookState].self, forKey: .folders) ?? []
        mcpServer = try container.decodeIfPresent(String.self, forKey: .mcpServer)
        claudeServerPending = try container.decodeIfPresent(Bool.self, forKey: .claudeServerPending) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hooks, forKey: .hooks)
        try container.encode(folders, forKey: .folders)
        // `encode`, not `encodeIfPresent`: a helper with nothing published
        // says so with `null`, unlike one that knows nothing of the key.
        try container.encode(mcpServer, forKey: .mcpServer)
        if claudeServerPending { try container.encode(true, forKey: .claudeServerPending) }
    }
}

/// What `settle_hook_folder` keeps of a folder.
enum HookFolderWord: String, Equatable, Sendable {
    case told
    case declined
}

/// One vendor's answer.
struct HookState: Codable, Equatable, Sendable {
    let vendor: AgentVendor
    let state: HookInstallationState
    let reasons: [HookRepairReason]

    /// The file the owner would open to see this for himself.
    let configPath: String

    let mcp: MCPServerState

    /// The folder of settings of its own this is about, with what is kept of
    /// it (`AgentFolder`); nil for the agent's usual one.
    var folder: String?
    var told: Bool?
    var declined: Bool?
    /// The file of another folder this one's hooks are linked to: read there,
    /// and never written (`AgentFolder.linksHooks`).
    var linkedTo: String?

    init(
        vendor: AgentVendor,
        state: HookInstallationState,
        reasons: [HookRepairReason] = [],
        configPath: String,
        mcp: MCPServerState = .unsupported
    ) {
        self.vendor = vendor
        self.state = state
        self.reasons = reasons
        self.configPath = configPath
        self.mcp = mcp
    }
}

/// What one configuration file says, before anything is known about the bridge
/// underneath it. The editor reads files; the bridge belongs to the manager that
/// publishes it, and neither reaches into the other's half.
struct HookConfigurationReading: Equatable, Sendable {
    let state: HookInstallationState
    let reasons: [HookRepairReason]
    let configPath: String

    init(
        state: HookInstallationState,
        reasons: [HookRepairReason] = [],
        configPath: String
    ) {
        self.state = state
        self.reasons = reasons
        self.configPath = configPath
    }
}
