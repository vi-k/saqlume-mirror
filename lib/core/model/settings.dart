import '../ipc/protocol_codec.dart';
import 'protocol_values.dart';
import 'rule_catalogue.dart';

enum SleepMode { agentsOnly, always, off }

/// What language saqlume writes in.
///
/// `system` means the owner has not chosen and the machine speaks for him. The
/// helper resolves it; the panel only carries the choice.
enum AppLanguage { system, en, ru }

/// How the windows are painted.
///
/// `system` means the owner has not chosen and the machine speaks for him. It
/// travels with the settings rather than living in the application's own
/// defaults because there are two windows on two engines: the helper publishing
/// one snapshot to both is what keeps them from being painted differently.
enum AppTheme { system, light, dark }

/// What the window does when an agent asks it to run a command: ask the owner
/// once for each session, or run, or refuse, for every session, because he
/// answered once and told it to remember.
///
/// Carried by the helper and applied here, by the window: the answers «for
/// this session» live beside the plaque that asks for them. The wire names are
/// the cases' own.
enum AgentRunPolicy { ask, allow, deny }

/// One block of the compact panel, as the owner arranged it: what it is and
/// whether he wants to see it.
///
/// The identifier is carried as written rather than as an enumeration case.
/// Settings travel back to the helper whole, and a reader that kept only the
/// blocks it could name would silently undo an arrangement made in a later
/// build. What the name means is the panel's business; this is for carrying.
class CompactBlockChoice {
  const CompactBlockChoice({
    required this.id,
    required this.shown,
    this.charts,
  });

  final String id;
  final bool shown;
  final CompactChartChoice? charts;

  static CompactBlockChoice? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final shown = value['shown'];
    if (id is! String || shown is! bool) return null;
    return CompactBlockChoice(
      id: id,
      shown: shown,
      charts: CompactChartChoice.fromJson(value['charts']),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'shown': shown,
    if (charts case final choice?) 'charts': choice.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is CompactBlockChoice &&
      other.id == id &&
      other.shown == shown &&
      other.charts == charts;

  @override
  int get hashCode => Object.hash(id, shown, charts);
}

/// A section the owner made inside one folder of his sessions, by his word of
/// 2026-10-12: «внутри одной папки уже можно создать свой пользовательский
/// раздел. переносить сессии туда можно только внутри папки».
///
/// [folder] is the folder as the snapshot writes it — `~/…` under the home
/// folder — and the section stays in it for as long as it lives. The [id] is
/// given by the big window that made it. See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
class AgentSectionChoice {
  const AgentSectionChoice({
    required this.id,
    required this.folder,
    required this.name,
  });

  final String id;
  final String folder;
  final String name;

  static AgentSectionChoice? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final folder = value['folder'];
    final name = value['name'];
    if (id is! String || folder is! String || name is! String) return null;
    return AgentSectionChoice(id: id, folder: folder, name: name);
  }

  Map<String, Object?> toJson() => {'id': id, 'folder': folder, 'name': name};

  @override
  bool operator ==(Object other) =>
      other is AgentSectionChoice &&
      other.id == id &&
      other.folder == folder &&
      other.name == name;

  @override
  int get hashCode => Object.hash(id, folder, name);

  @override
  String toString() => 'AgentSectionChoice($id, $folder, $name)';
}

/// The colour the owner chose for a section of the agents block, by the name
/// the panel folds and orders it under: a key of the panel's set. See
/// `docs/records/2026-10-21-section-colours-design.md`.
class SectionColourEntry {
  const SectionColourEntry({required this.name, required this.colour});

  final String name;
  final String colour;

  /// An entry a helper of an older build marked `by_owner: false` is a colour
  /// the panel once gave on its own, and reads as nothing.
  static SectionColourEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final name = value['name'];
    final colour = value['colour'];
    if (name is! String || colour is! String) return null;
    if (value['by_owner'] == false) return null;
    return SectionColourEntry(name: name, colour: colour);
  }

  Map<String, Object?> toJson() => {'name': name, 'colour': colour};

  @override
  bool operator ==(Object other) =>
      other is SectionColourEntry &&
      other.name == name &&
      other.colour == colour;

  @override
  int get hashCode => Object.hash(name, colour);

  @override
  String toString() => 'SectionColourEntry($name, $colour)';
}

/// Two independent chart slots. Null leaves a slot empty; unknown names survive
/// writes so that changing another setting never destroys a newer selection.
class CompactChartChoice {
  const CompactChartChoice({this.left, this.right});

  final String? left;
  final String? right;

  static CompactChartChoice? fromJson(Object? value) {
    if (value is! Map) return null;
    return CompactChartChoice(
      left: value['left'] is String ? value['left'] as String : null,
      right: value['right'] is String ? value['right'] as String : null,
    );
  }

  Map<String, Object?> toJson() => {'left': left, 'right': right};

  @override
  bool operator ==(Object other) =>
      other is CompactChartChoice && other.left == left && other.right == right;

  @override
  int get hashCode => Object.hash(left, right);
}

class Settings {
  const Settings({
    required this.sleepMode,
    this.lidHoldEnabled = false,
    this.lidHoldTimeLimit = defaultLidHoldTimeLimit,
    this.monitoringEnabled = true,
    this.telegramEnabled = false,
    this.updateChecksEnabled = false,
    this.language = AppLanguage.system,
    this.theme = AppTheme.system,
    this.telegramUpdateInterval = defaultTelegramUpdateInterval,
    this.compactBlocks,
    this.mutedSessions = const [],
    this.mutedSince = const {},
    this.pinnedPrograms = const [],
    this.ruleSensitivities = const {},
    this.compactFolded = const [],
    this.pinnedDevices = const [],
    this.pinnedFolders = const [],
    this.compactProcessRows = defaultCompactProcessRows,
    this.agentSections = const [],
    this.sessionSections = const {},
    this.sectionOrder = const [],
    this.sectionColours = const [],
    this.agentCapturePolicy = AgentRunPolicy.ask,
    this.agentRunPolicy = AgentRunPolicy.ask,
    this.keepConversations = false,
  });

  final SleepMode sleepMode;

  /// Whether a closed lid should also be held awake, not only an idle Mac.
  ///
  /// Its own consent rather than a wider reading of [sleepMode]: not sleeping
  /// with the lid up is a screen left burning, and not sleeping with it shut is
  /// a Mac warming up in a bag. A switch flipped under the first promise never
  /// agreed to the second. Subordinate to the mode, so with [SleepMode.off]
  /// there is nothing for it to be subordinate to and the panel does not offer
  /// it.
  final bool lidHoldEnabled;

  /// How long a shut lid may be held. [Duration.zero] is no limit.
  ///
  /// Settable rather than a constant, unlike the heat and charge thresholds
  /// beside it: what those should be is a question about the machine, and what
  /// this should be is a question about the owner's day.
  final Duration lidHoldTimeLimit;

  /// A night. The lid hold exists for the owner who shut his Mac and walked
  /// away while an agent worked, and a night is the commonest shape of that.
  static const Duration defaultLidHoldTimeLimit = Duration(hours: 8);

  final bool monitoringEnabled;
  final bool telegramEnabled;
  final bool updateChecksEnabled;

  /// Whether each session's conversation is kept on disk while it lives, not
  /// in the helper's memory alone. Off by default: the first open of History
  /// offers to turn it on («по умолчанию в памяти», the owner, 2026-11-12).
  final bool keepConversations;
  final AppLanguage language;

  /// What the windows are painted with. See [AppTheme].
  final AppTheme theme;

  /// How long a held condition waits before it repeats itself in Telegram.
  ///
  /// [Duration.zero] is the owner asking for no repeats. Only a repeat waits: an
  /// incident opening, escalating or ending is an event rather than a repetition,
  /// and those are announced whatever this says.
  final Duration telegramUpdateInterval;

  /// What every rule was declared with, and therefore what the owner had before
  /// he was given the choice.
  static const Duration defaultTelegramUpdateInterval = Duration(minutes: 15);

  /// Which blocks the compact panel shows, in the order it shows them.
  ///
  /// `null` is the owner never having chosen, and then the panel stands as the
  /// code arranges it. An empty list is a different sentence: he hid every block
  /// there is. A block this build knows and this list does not name is shown
  /// last — a block added by a later build has to appear on its own, because
  /// silence reads as «there is no such thing».
  final List<CompactBlockChoice>? compactBlocks;

  /// The sessions the owner told the panel to stop watching, by identifier.
  ///
  /// Written by the helper on his request rather than by a window: two windows
  /// sending whole settings objects would race for the same field. Carried here
  /// so both windows read one answer, and carried back whole so a window never
  /// undoes what it did not understand.
  final List<String> mutedSessions;

  /// When each of [mutedSessions] was silenced, by identifier, for the panel
  /// to say how long a row has gone unwatched. Written by the helper with the
  /// list, and not sent back, as the sections are not: the helper keeps its
  /// own. A silence from a helper too old to keep the time has none here.
  final Map<String, DateTime> mutedSince;

  /// The programs the owner watches whatever they are doing, by the name the
  /// panel shows them under.
  ///
  /// Written by the helper on his request, like the muted sessions above, and
  /// carried back whole for the same reason.
  final List<String> pinnedPrograms;

  /// How readily each rule fires, by rule identifier, exactly as written.
  ///
  /// Kept as raw strings rather than parsed. Settings travel back to the helper
  /// whole, so anything this build cannot name — a rule from a later one, a level
  /// from a later one — would be erased by a reader that only kept what it
  /// understood, and the owner would find a setting he made silently undone. The
  /// value to display comes from the rule catalogue, where the helper has already
  /// said what it is; this map is for carrying, not for interpreting.
  final Map<String, String> ruleSensitivities;

  /// The parts of the panel the owner has folded away, by name.
  ///
  /// Not blocks: a block he does not want is hidden in [compactBlocks], and this
  /// is the milder thing beside it — a run of rows, or a row of charts, he wants
  /// kept and wants out of the way. Empty is nothing folded, which is where
  /// every owner starts, so absent says the same thing.
  ///
  /// Written by the helper on the panel's own narrow route, like the muted
  /// sessions and the pins: two windows sending settings whole would race for
  /// every other field in them. Names this build cannot place are carried
  /// rather than dropped, for the same reason as everything else here. What a
  /// name means is the panel's business — see `PanelFold`.
  final List<String> compactFolded;

  /// The emulators the owner pinned to the Devices block, by AVD name: a closed
  /// one keeps its row there. Written by the helper on `set_device_pin`, like
  /// the folds above, and carried back whole: a window that sent the settings
  /// without them would take every pin away.
  final List<String> pinnedDevices;

  /// The folders of his sessions the owner pinned as sections of the agents
  /// block, as the snapshot writes a folder: each keeps its heading with one
  /// session in it or none. Written by the helper on `set_folder_pin` and
  /// carried back whole, as the device pins above are.
  final List<String> pinnedFolders;

  /// How many programs the panel's list of processes shows.
  ///
  /// Read rather than chosen here: the helper composes that list, because it is
  /// the only side that sees every process, and how long it is decides how much
  /// naming it pays for. So the panel asks on its own narrow route and draws
  /// what comes back. Which numbers it offers is its own business — see
  /// `processRowChoices`.
  final int compactProcessRows;

  /// The sections the owner made, in the order he made them.
  ///
  /// These three are read and never written back. The helper writes them on
  /// their own narrow routes and keeps them through a whole write of the
  /// settings, so [toJson] leaves them out: a big window that opened before a
  /// move in the panel would otherwise put the session back where it was.
  final List<AgentSectionChoice> agentSections;

  /// Which section each placed session stands in: the session's row id to the
  /// section's id. A session that is not here stands in its folder.
  final Map<String, String> sessionSections;

  /// The owner's order of neighbouring sections, by the names their folds are
  /// stored by. A section not named stands after the named ones, where it
  /// would stand anyway.
  final List<String> sectionOrder;

  /// The colour of each section the owner gave one, in the order the helper
  /// wrote them. Written on `set_section_colour` alone, and like
  /// the sections above never sent back with the whole settings.
  final List<SectionColourEntry> sectionColours;

  /// Whether an agent's picture of the window is taken, waits for the owner,
  /// or is refused: the three answers of [agentRunPolicy], asking by default,
  /// by the owner's word of 2026-10-19. The helper refuses a capture on
  /// «never» before the window is asked.
  final AgentRunPolicy agentCapturePolicy;

  /// Whether an agent's command runs, waits for the owner, or is refused. See
  /// [AgentRunPolicy].
  final AgentRunPolicy agentRunPolicy;

  /// The helper defaults every flag it does not find, so a settings object from
  /// an older writer stays readable instead of failing the whole snapshot.
  factory Settings.fromJson(Map<String, Object?> json) => Settings(
    sleepMode: _sleepMode(json),
    lidHoldEnabled: _flag(json, 'lid_hold_enabled', orElse: false),
    lidHoldTimeLimit: _lidHoldTimeLimit(json),
    monitoringEnabled: _flag(json, 'monitoring_enabled', orElse: true),
    telegramEnabled: _flag(json, 'telegram_enabled', orElse: false),
    updateChecksEnabled: _flag(json, 'update_checks_enabled', orElse: false),
    keepConversations: _flag(json, 'keep_conversations', orElse: false),
    language: _language(json),
    theme: _theme(json),
    telegramUpdateInterval: _updateInterval(json),
    compactBlocks: _compactBlocks(json),
    mutedSessions: _mutedSessions(json),
    mutedSince: _mutedSince(json),
    pinnedPrograms: _pinnedPrograms(json),
    ruleSensitivities: _ruleSensitivities(json),
    compactFolded: _compactFolded(json),
    pinnedDevices: _pinnedDevices(json),
    pinnedFolders: _pinnedFolders(json),
    compactProcessRows: _compactProcessRows(json),
    agentSections: _agentSections(json),
    sessionSections: _sessionSections(json),
    sectionOrder: _sectionOrder(json),
    sectionColours: _sectionColours(json),
    agentCapturePolicy: _agentCapturePolicy(json),
    agentRunPolicy: _agentRunPolicy(json),
  );

  Map<String, Object?> toJson() => {
    'sleep_mode': _sleepModeName(sleepMode),
    'lid_hold_enabled': lidHoldEnabled,
    'lid_hold_time_limit_seconds': lidHoldTimeLimit.inSeconds,
    'monitoring_enabled': monitoringEnabled,
    'telegram_enabled': telegramEnabled,
    'update_checks_enabled': updateChecksEnabled,
    'keep_conversations': keepConversations,
    'language': language.name,
    'theme': theme.name,
    'telegram_update_seconds': telegramUpdateInterval.inSeconds,
    // Absent rather than null when he never chose: the helper reads a missing
    // field as «never chose», and writing the key with nothing in it would say
    // something else on a round trip.
    if (compactBlocks case final blocks?)
      'compact_blocks': [for (final block in blocks) block.toJson()],
    'muted_sessions': mutedSessions,
    'pinned_programs': pinnedPrograms,
    'rule_sensitivities': ruleSensitivities,
    'compact_folded': compactFolded,
    'pinned_devices': pinnedDevices,
    'pinned_folders': pinnedFolders,
    'compact_process_rows': compactProcessRows,
    'agent_capture_policy': agentCapturePolicy.name,
    'agent_run_policy': agentRunPolicy.name,
  };

  Settings copyWith({
    SleepMode? sleepMode,
    bool? lidHoldEnabled,
    Duration? lidHoldTimeLimit,
    bool? monitoringEnabled,
    bool? telegramEnabled,
    bool? updateChecksEnabled,
    bool? keepConversations,
    AppLanguage? language,
    AppTheme? theme,
    Duration? telegramUpdateInterval,
    List<CompactBlockChoice>? compactBlocks,
    List<String>? mutedSessions,
    Map<String, DateTime>? mutedSince,
    List<String>? pinnedPrograms,
    Map<String, String>? ruleSensitivities,
    List<String>? compactFolded,
    List<String>? pinnedDevices,
    List<String>? pinnedFolders,
    int? compactProcessRows,
    List<AgentSectionChoice>? agentSections,
    Map<String, String>? sessionSections,
    List<String>? sectionOrder,
    List<SectionColourEntry>? sectionColours,
    AgentRunPolicy? agentCapturePolicy,
    AgentRunPolicy? agentRunPolicy,
  }) => Settings(
    sleepMode: sleepMode ?? this.sleepMode,
    lidHoldEnabled: lidHoldEnabled ?? this.lidHoldEnabled,
    lidHoldTimeLimit: lidHoldTimeLimit ?? this.lidHoldTimeLimit,
    monitoringEnabled: monitoringEnabled ?? this.monitoringEnabled,
    telegramEnabled: telegramEnabled ?? this.telegramEnabled,
    updateChecksEnabled: updateChecksEnabled ?? this.updateChecksEnabled,
    keepConversations: keepConversations ?? this.keepConversations,
    language: language ?? this.language,
    theme: theme ?? this.theme,
    telegramUpdateInterval:
        telegramUpdateInterval ?? this.telegramUpdateInterval,
    compactBlocks: compactBlocks ?? this.compactBlocks,
    mutedSessions: mutedSessions ?? this.mutedSessions,
    mutedSince: mutedSince ?? this.mutedSince,
    pinnedPrograms: pinnedPrograms ?? this.pinnedPrograms,
    ruleSensitivities: ruleSensitivities ?? this.ruleSensitivities,
    compactFolded: compactFolded ?? this.compactFolded,
    pinnedDevices: pinnedDevices ?? this.pinnedDevices,
    pinnedFolders: pinnedFolders ?? this.pinnedFolders,
    compactProcessRows: compactProcessRows ?? this.compactProcessRows,
    agentSections: agentSections ?? this.agentSections,
    sessionSections: sessionSections ?? this.sessionSections,
    sectionOrder: sectionOrder ?? this.sectionOrder,
    sectionColours: sectionColours ?? this.sectionColours,
    agentCapturePolicy: agentCapturePolicy ?? this.agentCapturePolicy,
    agentRunPolicy: agentRunPolicy ?? this.agentRunPolicy,
  );

  /// The same settings with one rule moved, and every other rule left exactly as
  /// it was written — including ones this build cannot name.
  Settings withRuleSensitivity(String ruleId, RuleSensitivity value) =>
      copyWith(
        ruleSensitivities: {
          ...ruleSensitivities,
          ruleId: sensitivityWireName(value),
        },
      );

  @override
  bool operator ==(Object other) =>
      other is Settings &&
      other.sleepMode == sleepMode &&
      other.lidHoldEnabled == lidHoldEnabled &&
      other.lidHoldTimeLimit == lidHoldTimeLimit &&
      other.monitoringEnabled == monitoringEnabled &&
      other.telegramEnabled == telegramEnabled &&
      other.updateChecksEnabled == updateChecksEnabled &&
      other.keepConversations == keepConversations &&
      other.language == language &&
      other.theme == theme &&
      other.telegramUpdateInterval == telegramUpdateInterval &&
      _sameBlocks(other.compactBlocks, compactBlocks) &&
      _sameIdentifiers(other.mutedSessions, mutedSessions) &&
      _sameMoments(other.mutedSince, mutedSince) &&
      _sameIdentifiers(other.pinnedPrograms, pinnedPrograms) &&
      _sameSensitivities(other.ruleSensitivities, ruleSensitivities) &&
      _sameIdentifiers(other.compactFolded, compactFolded) &&
      _sameIdentifiers(other.pinnedDevices, pinnedDevices) &&
      _sameIdentifiers(other.pinnedFolders, pinnedFolders) &&
      other.compactProcessRows == compactProcessRows &&
      _sameSections(other.agentSections, agentSections) &&
      _sameSensitivities(other.sessionSections, sessionSections) &&
      _sameIdentifiers(other.sectionOrder, sectionOrder) &&
      _sameColours(other.sectionColours, sectionColours) &&
      other.agentCapturePolicy == agentCapturePolicy &&
      other.agentRunPolicy == agentRunPolicy;

  @override
  int get hashCode => Object.hash(
    sleepMode,
    lidHoldEnabled,
    lidHoldTimeLimit,
    monitoringEnabled,
    telegramEnabled,
    // Twenty is as many as Object.hash takes.
    Object.hash(updateChecksEnabled, keepConversations),
    language,
    theme,
    telegramUpdateInterval,
    compactBlocks == null ? null : Object.hashAll(compactBlocks!),
    Object.hash(
      Object.hashAll(mutedSessions),
      Object.hashAllUnordered(
        mutedSince.entries.map((e) => Object.hash(e.key, e.value)),
      ),
    ),
    Object.hashAll(pinnedPrograms),
    Object.hashAllUnordered(
      ruleSensitivities.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    // Twenty is as many as Object.hash takes, so the lists the panel folds
    // and pins go as one.
    Object.hash(
      Object.hashAll(compactFolded),
      Object.hashAll(pinnedDevices),
      Object.hashAll(pinnedFolders),
    ),
    compactProcessRows,
    Object.hashAll(agentSections),
    Object.hashAllUnordered(
      sessionSections.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    // Twenty is as many as Object.hash takes.
    Object.hash(Object.hashAll(sectionOrder), Object.hashAll(sectionColours)),
    agentCapturePolicy,
    agentRunPolicy,
  );

  /// The one name on the wire that is not the case's own: two words, and the
  /// protocol writes them with an underscore. A switch rather than a table, so
  /// that a fourth mode is a compile error here rather than a `null` in the
  /// settings the helper is asked to save — it refuses the whole write, and the
  /// owner sees a setting that would not stick and no reason why.
  static String _sleepModeName(SleepMode value) => sleepModeWireName(value);
}

/// A language this build cannot name reads as `system` rather than failing the
/// whole snapshot. `sleep_mode` refuses an unknown value because the panel acts
/// on it; this one only decides what the helper writes, and refusing it would
/// take the whole page down over a setting a later build understands.
/// Absent means the owner never chose, and what he had before the choice existed
/// is what every rule was declared with. A number below zero is nonsense rather
/// than a shorter wait, and reads as the helper reads it: no repeats.
/// Absent is settings written before there was a limit at all, and that is not
/// the same sentence as the owner having chosen «no limit» — which is what a
/// zero here would say.
/// The one name on the wire that is not the case's own: two words, and the
/// protocol writes them with an underscore. A switch rather than a table, so
/// that a fourth mode is a compile error here rather than a `null` in the
/// settings the helper is asked to save — it refuses the whole write, and the
/// owner sees a setting that would not stick and no reason why.
///
/// Top level because two callers need it now: the settings object on its way to
/// the helper, and the panel's narrow route, which sends the mode without the
/// object around it.
String sleepModeWireName(SleepMode value) => switch (value) {
  SleepMode.agentsOnly => 'agents_only',
  SleepMode.always => 'always',
  SleepMode.off => 'off',
};

Duration _lidHoldTimeLimit(Map<String, Object?> json) {
  final seconds = json['lid_hold_time_limit_seconds'];
  if (seconds is! num) return Settings.defaultLidHoldTimeLimit;
  return Duration(seconds: seconds < 0 ? 0 : seconds.round());
}

Duration _updateInterval(Map<String, Object?> json) {
  final seconds = json['telegram_update_seconds'];
  if (seconds is! num) return Settings.defaultTelegramUpdateInterval;
  return Duration(seconds: seconds < 0 ? 0 : seconds.round());
}

/// Absent means the owner never chose, which is what `system` says. A word this
/// build has no case for reads the same way rather than failing the snapshot.
AppTheme _theme(Map<String, Object?> json) =>
    enumFromWireName(json['theme'], AppTheme.values) ?? AppTheme.system;

/// Absent is a helper older than the choice, and a word this build has no case
/// for is a newer one; both read as the policy that lends nothing without him.
/// The policy as written wins. Before it there was a switch, on by default
/// and written always, so «on» cannot tell the owner's choice from the
/// default: it becomes the question. «Off» was always his word and stays
/// «never». The helper reads the old key the same way.
AgentRunPolicy _agentCapturePolicy(Map<String, Object?> json) =>
    enumFromWireName(json['agent_capture_policy'], AgentRunPolicy.values) ??
    (json['agent_captures_enabled'] == false
        ? AgentRunPolicy.deny
        : AgentRunPolicy.ask);

AgentRunPolicy _agentRunPolicy(Map<String, Object?> json) =>
    enumFromWireName(json['agent_run_policy'], AgentRunPolicy.values) ??
    AgentRunPolicy.ask;

AppLanguage _language(Map<String, Object?> json) {
  switch (json['language']) {
    case 'en':
      return AppLanguage.en;
    case 'ru':
      return AppLanguage.ru;
    default:
      return AppLanguage.system;
  }
}

SleepMode _sleepMode(Map<String, Object?> json) {
  switch (requiredString(json, 'sleep_mode')) {
    case 'agents_only':
      return SleepMode.agentsOnly;
    case 'always':
      return SleepMode.always;
    case 'off':
      return SleepMode.off;
    default:
      throw invalidProtocolMessage();
  }
}

bool _flag(Map<String, Object?> json, String key, {required bool orElse}) {
  final value = json[key];
  if (value == null) return orElse;
  if (value is! bool) throw invalidProtocolMessage();
  return value;
}

bool _sameMoments(Map<String, DateTime> left, Map<String, DateTime> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}

bool _sameSensitivities(Map<String, String> left, Map<String, String> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}

/// Absent is the owner never having chosen; an empty list is his having hidden
/// every block. Folding one into the other would lose the difference the panel
/// acts on. An entry that is not a name and a flag is dropped, and the rest of
/// the arrangement is kept: one unreadable row is not a reason to lose it all.
List<CompactBlockChoice>? _compactBlocks(Map<String, Object?> json) {
  final value = json['compact_blocks'];
  if (value is! List) return null;
  return List.unmodifiable([
    for (final entry in value) ?CompactBlockChoice.fromJson(entry),
  ]);
}

/// Absent means nobody is muted. Anything that is not a string is dropped rather
/// than guessed at, and every string is kept whether or not this build has ever
/// seen the session.
List<String> _mutedSessions(Map<String, Object?> json) {
  final value = json['muted_sessions'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// When each muted session was silenced. Absent is a helper from before the
/// time was kept; an entry that is not a readable moment is dropped rather
/// than taking the settings down with it, as is one for a session not muted.
Map<String, DateTime> _mutedSince(Map<String, Object?> json) {
  final value = json['muted_since'];
  if (value is! Map) return const {};
  final muted = _mutedSessions(json).toSet();
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String && muted.contains(key) && value is String)
        if (DateTime.tryParse(value) case final moment?) key: moment.toUtc(),
  });
}

/// The pinned names, by the same rule as the muted sessions: anything that is
/// not a string is not a name, and a list that is not a list is no pins at all.
List<String> _pinnedPrograms(Map<String, Object?> json) {
  final value = json['pinned_programs'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// What the helper composes when nobody has chosen, said here too so the panel
/// can draw a control that knows where it stands before the first answer
/// arrives. Held to `Settings.defaultCompactProcessRows` on the helper's side.
const defaultCompactProcessRows = 5;

/// Absent is a helper too old to have been asked, or an owner who has never
/// chosen; both get the number he had before there was a choice. A number that
/// is not a whole positive number is not a length, so it is read the same way —
/// the helper bounds what it stores, and the panel does not second-guess it.
int _compactProcessRows(Map<String, Object?> json) {
  final value = json['compact_process_rows'];
  if (value is! int || value < 1) return defaultCompactProcessRows;
  return value;
}

/// Absent is nothing folded, by the same rule as the muted sessions: anything
/// that is not a string is not a name, and a list that is not a list is no folds
/// at all.
List<String> _compactFolded(Map<String, Object?> json) {
  final value = json['compact_folded'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// Absent is nothing pinned, by the rule of the pinned programs.
List<String> _pinnedDevices(Map<String, Object?> json) {
  final value = json['pinned_devices'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// Absent is nothing pinned, by the rule of the pinned programs.
List<String> _pinnedFolders(Map<String, Object?> json) {
  final value = json['pinned_folders'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// A section that is not an id, a folder and a name is dropped and the rest
/// kept, by the rule the block arrangement is read by.
List<AgentSectionChoice> _agentSections(Map<String, Object?> json) {
  final value = json['agent_sections'];
  if (value is! List) return const [];
  // The first of an id and no other: the panel keys a section's ground and
  // its menu item by the id, and a repeated key takes the whole panel down.
  final seen = <String>{};
  return List.unmodifiable([
    for (final entry in value)
      if (AgentSectionChoice.fromJson(entry) case final section?
          when seen.add(section.id))
        section,
  ]);
}

/// A place that is not a string to a string is dropped, as a sensitivity is.
Map<String, String> _sessionSections(Map<String, Object?> json) {
  final value = json['session_sections'];
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final entry in value.entries)
      if (entry.key is String && entry.value is String)
        entry.key as String: entry.value as String,
  });
}

/// By the rule the folds are read by.
List<String> _sectionOrder(Map<String, Object?> json) {
  final value = json['section_order'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value)
      if (entry is String) entry,
  ]);
}

/// An entry that does not read is dropped, as a section is.
List<SectionColourEntry> _sectionColours(Map<String, Object?> json) {
  final value = json['section_colours'];
  if (value is! List) return const [];
  return List.unmodifiable([
    for (final entry in value) ?SectionColourEntry.fromJson(entry),
  ]);
}

bool _sameColours(
  List<SectionColourEntry> left,
  List<SectionColourEntry> right,
) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameSections(
  List<AgentSectionChoice> left,
  List<AgentSectionChoice> right,
) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameIdentifiers(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameBlocks(
  List<CompactBlockChoice>? left,
  List<CompactBlockChoice>? right,
) {
  if (left == null || right == null) return left == right;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

/// Anything that is not a string is dropped rather than guessed at, and anything
/// that is one is kept whether or not this build knows the rule or the level.
Map<String, String> _ruleSensitivities(Map<String, Object?> json) {
  final value = json['rule_sensitivities'];
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final entry in value.entries)
      if (entry.key is String && entry.value is String)
        entry.key as String: entry.value as String,
  });
}

/// [order] with a run of neighbouring sections stood in the order [names]
/// gives, where the first of them stood before; names [order] never held join
/// it at the end. The helper's own rule (`Settings.withSectionOrder`), for
/// the panel to show an order before the helper has written it.
List<String> withSectionOrder(List<String> order, List<String> names) {
  final moved = names.toSet();
  final first = order.indexWhere(moved.contains);
  final rest = [
    for (final name in order)
      if (!moved.contains(name)) name,
  ];
  final at = first < 0 ? rest.length : first;
  return [...rest.take(at), ...names, ...rest.skip(at)];
}
