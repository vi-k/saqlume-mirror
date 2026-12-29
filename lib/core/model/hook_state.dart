import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';
import 'agent_session.dart';
import 'protocol_values.dart';

/// What the helper found in a vendor's hook configuration.
///
/// The list is held to `protocol/fixtures/hook-states.json` from both sides. The
/// panel used to offer «Install» and «Repair» beside each other because nothing
/// on the wire said which word was true; both call the same idempotent
/// operation, so the missing piece was never the action.
enum HookInstallationState {
  /// Nothing of saqlume's stands in the vendor's configuration.
  absent,

  /// A handler stands on every event this build knows, points at the published
  /// bridge, and the bridge is the one the running helper ships.
  ready,

  /// A handler stands, but something about it is wrong. The reasons say what.
  needsRepair,

  /// The configuration does not parse. Installing and removing would fail on it
  /// too, so the owner is told instead of being offered a button that refuses.
  unreadable,

  /// A word from a later helper. Never sent, only read.
  unknown;

  static HookInstallationState fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// Why a standing hook still needs a hand.
///
/// The list is held to `protocol/fixtures/hook-repair-reasons.json` from both
/// sides. Several can hold at once, so this arrives as a list.
enum HookRepairReason {
  /// The configuration names a bridge that is not there.
  bridgeMissing,

  /// The published bridge is not the one the running helper ships. It is
  /// republished only when a button is pressed, so it lags every rebuild until
  /// then — which is exactly the state that used to be invisible.
  bridgeStale,

  /// The handler points somewhere other than the bridge this helper publishes.
  commandElsewhere,

  /// The handler stands on some of this build's events but not all: an older
  /// build wrote it, and it knew fewer.
  eventsMissing,

  /// The event handlers stand and the phone guard beside them does not, or
  /// stands in a shape that stops nothing: commands aimed at a phone someone
  /// else holds go through.
  guardMissing,

  /// The event handlers stand and the guard before the tools that edit files
  /// does not, as an older build left them: a session may edit saqlume's
  /// settings file past its checks and its journal.
  fileGuardMissing,

  /// Codex hooks are switched off in `config.toml` by an explicit `false`.
  hooksDisabledInConfig,

  /// Codex has not been shown this hook, so it will not run it. It stands in
  /// the file and counts as enabled all the same, which is what used to read
  /// as a working installation.
  hooksNotTrusted,

  /// The event handlers stand and Claude Code's question guards beside them
  /// do not, or stand behind the picker alone: the picker and the questions
  /// of permission are answered only in the terminal, not in the session's
  /// conversation.
  questionGuardMissing,

  /// The event handlers stand and Claude Code's status line does not run
  /// saqlume's bridge: the user's own line stands unwrapped, or saqlume's
  /// names another bridge, or there is none. The rate limits Claude Code
  /// hands only to its status line do not reach the helper.
  statusLineMissing,

  /// The event handlers stand and the summary's stop guard beside them does
  /// not: a session whose summary failed ends its turn without trying again.
  stopGuardMissing,

  /// The event handlers stand and the guard before the user's message does
  /// not, as an older build left them: a session that holds no task of the
  /// project's tracker is not told to offer one.
  taskGuardMissing,

  /// The event handlers stand and the guard before a session's calls of the
  /// tracker does not, as an older build left them: the owner's words that
  /// did not reach the console wait for the session's next command.
  trackerGuardMissing,

  /// A word from a later helper. Never sent, only read.
  unknown;

  static HookRepairReason fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// Whether Saqlume's MCP server stands in a vendor's own list of servers.
///
/// The list is held to `protocol/fixtures/mcp-server-states.json` from both
/// sides. One press installs it beside the hook, and either may stand without
/// the other.
enum McpServerState {
  /// A server named `saqlume` runs the published `saqlume-mcp`.
  installed,

  /// No server named `saqlume`.
  missing,

  /// A server named `saqlume` that is not Saqlume's. Left as it stands.
  conflict,

  /// Saqlume does not install its server into this vendor.
  unsupported,

  /// A word from a later helper, or none from an earlier one.
  unknown;

  static McpServerState fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// Whose hooks a press is about: an agent's, in its usual folder or in a
/// [folder] of settings of its own (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, task
/// 590).
typedef HookPlace = ({AgentVendor vendor, String? folder});

/// One vendor's hook, as `describe_hooks` describes it.
class HookState {
  const HookState({
    required this.vendor,
    required this.state,
    required this.reasons,
    required this.configPath,
    this.mcp = McpServerState.unknown,
    this.folder,
    this.told = false,
    this.declined = false,
    this.linkedTo,
  });

  final AgentVendor vendor;
  final HookInstallationState state;

  /// In the order the helper sent them, which is the order the vocabulary
  /// declares. Nothing here sorts them again.
  final List<HookRepairReason> reasons;

  /// The file the owner would open to see this for himself.
  final String configPath;

  /// Saqlume's MCP server for this vendor.
  final McpServerState mcp;

  /// The folder of settings of its own these hooks stand in, `null` for the
  /// agent's usual one.
  final String? folder;

  /// Whether the banner about [folder] has been shown: one is enough.
  final bool told;

  /// Whether the owner said hooks are not wanted in [folder].
  final bool declined;

  /// The file of another folder these hooks are linked to. saqlume reads it
  /// and does not write it, so no press here can do anything.
  final String? linkedTo;

  HookPlace get place => (vendor: vendor, folder: folder);

  /// Whether the owner is still to say what becomes of [folder]: nothing of
  /// saqlume's stands there, it was not declined, and a press could install.
  bool get offersFolder =>
      folder != null &&
      !declined &&
      linkedTo == null &&
      state == HookInstallationState.absent;

  factory HookState.fromJson(Map<String, Object?> json) {
    final reasons = json['reasons'];
    if (reasons != null && reasons is! List) throw invalidProtocolMessage();
    return HookState(
      vendor: agentVendorFromJson(requiredString(json, 'vendor')),
      state: HookInstallationState.fromWire(json['state']),
      reasons: List.unmodifiable(
        (reasons as List? ?? const [])
            .map(HookRepairReason.fromWire)
            .toList(growable: false),
      ),
      configPath: requiredString(json, 'config_path'),
      mcp: McpServerState.fromWire(json['mcp']),
      folder: json['folder'] as String?,
      told: json['told'] == true,
      declined: json['declined'] == true,
      linkedTo: json['linked_to'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HookState &&
      other.vendor == vendor &&
      other.state == state &&
      listEquals(other.reasons, reasons) &&
      other.configPath == configPath &&
      other.mcp == mcp &&
      other.folder == folder &&
      other.told == told &&
      other.declined == declined &&
      other.linkedTo == linkedTo;

  @override
  int get hashCode => Object.hash(
    vendor,
    state,
    Object.hashAll(reasons),
    configPath,
    mcp,
    folder,
    told,
    declined,
    linkedTo,
  );

  /// The folders of settings beside the usual ones; none from a helper of
  /// before task 590.
  static List<HookState> foldersFromJson(Map<String, Object?> json) =>
      json['folders'] == null ? const [] : _list(json['folders']);

  static List<HookState> listFromJson(Map<String, Object?> json) =>
      _list(json['hooks']);

  static List<HookState> _list(Object? hooks) {
    if (hooks is! List) throw invalidProtocolMessage();
    return List.unmodifiable(
      hooks
          .map((hook) {
            if (hook is! Map<String, Object?>) throw invalidProtocolMessage();
            return HookState.fromJson(hook);
          })
          .toList(growable: false),
    );
  }
}

/// Where the helper published `saqlume-mcp`, as `describe_hooks` says it.
///
/// The window writes Claude's server by this path rather than its own: on
/// Linux the helper may have been set up under another `XDG_DATA_HOME`, and a
/// server by the window's path would name a program that is not there, which
/// the helper then calls another's (task 455).
sealed class McpServerPlace {
  const McpServerPlace();

  /// What [json], the answer of `describe_hooks`, says of it.
  factory McpServerPlace.fromJson(Map<String, Object?> json) {
    if (!json.containsKey('mcp_server')) return const McpServerUnsaid();
    return switch (json['mcp_server']) {
      null => const McpServerUnpublished(),
      final String path when path.startsWith('/') => McpServerAt(path),
      _ => throw invalidProtocolMessage(),
    };
  }
}

/// A helper from before task 455: the window's own path is all there is.
final class McpServerUnsaid extends McpServerPlace {
  const McpServerUnsaid();
}

/// The helper has no `saqlume-mcp` published, and puts no server beside a
/// hook: neither does the window.
final class McpServerUnpublished extends McpServerPlace {
  const McpServerUnpublished();
}

/// Published at [path], word for word as the helper judges a server's command.
final class McpServerAt extends McpServerPlace {
  const McpServerAt(this.path);

  final String path;

  @override
  bool operator ==(Object other) => other is McpServerAt && other.path == path;

  @override
  int get hashCode => path.hashCode;
}
