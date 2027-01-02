/// Payloads shaped exactly as the helper encodes them, so a test that reads a
/// field wrong fails here rather than passing against a friendlier fake.
library;

const fixedCapturedAt = '2026-08-24T09:00:00.000Z';

Map<String, Object?> hostSampleJson({
  String capturedAt = fixedCapturedAt,
  double cpuPercent = 18.5,
  int memoryUsedBytes = 12 * 1024 * 1024 * 1024,
  int memoryTotalBytes = 32 * 1024 * 1024 * 1024,
  int memoryCompressedBytes = 512 * 1024 * 1024,
  String memoryPressure = 'normal',
  int swapDeltaBytes = 0,
  String thermalState = 'nominal',
  int diskFreeBytes = 240 * 1024 * 1024 * 1024,
  double diskFreePercent = 48.0,
  int userProcessCount = 412,
  bool lidHeld = false,
  bool lidClosed = false,
  int? lidDisplayState,
  bool? hasNameService = true,
}) => {
  'captured_at': capturedAt,
  'cpu_percent': cpuPercent,
  'memory_used_bytes': memoryUsedBytes,
  'memory_total_bytes': memoryTotalBytes,
  'memory_compressed_bytes': memoryCompressedBytes,
  'memory_pressure': memoryPressure,
  'swap_delta_bytes': swapDeltaBytes,
  'thermal_state': thermalState,
  'disk_free_bytes': diskFreeBytes,
  'disk_free_percent': diskFreePercent,
  'user_process_count': userProcessCount,
  'lid_held': lidHeld,
  'lid_closed': lidClosed,
  'lid_display_state': lidDisplayState,
  'has_name_service': hasNameService,
};

Map<String, Object?> agentSessionJson({
  String id = 'session-1',
  String vendor = 'codex',
  String state = 'working',
  String cwdBasename = 'saqlume',
  String? cwd,
  String? project,
  String? startedAt = '2026-08-24T08:00:00.000Z',
  String? conversationStartedAt,
  String? conversationId,
  String? name,
  String? stateSource,
  int? pid = 4242,
  double? cpuCores = 1.05,
  int? memoryBytes = 912 * 1024 * 1024,
  int? processCount = 7,
  String? startedBy,
  String? waitingSince,
  String? workingSince,
  String? backgroundSince,
  String? jobHeldSince,
  String? stateSince,
  String? askingSince,
  bool? jobAsksOutLoud,
  String? askedMidTurnSince,
  String? askedMidTurnText,
  String? turnFailure,
  String? attention,
  String? tty,
  int? ttyLeader,
  String? ancestorTty,
  String? jobId,
  String? threadId,
  String? previousThreadId,
  String? forgottenName,
  String? jobDetail,
  String? model,
  String? modelSource,
  String? accountSlot,
  String? cliVersion,
  String? parentName,
  String? parentPath,
  String? parentPlugin,
  String? parentSessionName,
  String? parentSessionId,
  bool? own,
  Map<String, Object?>? waiting,
}) => {
  'id': id,
  'vendor': vendor,
  'state': state,
  'cwd_basename': cwdBasename,
  'cwd': ?cwd,
  'project': ?project,
  'started_at': ?startedAt,
  'conversation_started_at': ?conversationStartedAt,
  'conversation_id': ?conversationId,
  'name': ?name,
  'state_source': ?stateSource,
  'pid': ?pid,
  'cpu_cores': ?cpuCores,
  'memory_bytes': ?memoryBytes,
  'process_count': ?processCount,
  'started_by': ?startedBy,
  'waiting_since': ?waitingSince,
  'working_since': ?workingSince,
  'background_since': ?backgroundSince,
  'job_held_since': ?jobHeldSince,
  'state_since': ?stateSince,
  'asking_since': ?askingSince,
  'job_asks_out_loud': ?jobAsksOutLoud,
  'asked_mid_turn_since': ?askedMidTurnSince,
  'asked_mid_turn_text': ?askedMidTurnText,
  'waiting': ?waiting,
  'turn_failure': ?turnFailure,
  'attention': ?attention,
  'tty': ?tty,
  'tty_leader': ?ttyLeader,
  'ancestor_tty': ?ancestorTty,
  'job_id': ?jobId,
  'thread_id': ?threadId,
  'previous_thread_id': ?previousThreadId,
  'forgotten_name': ?forgottenName,
  'job_detail': ?jobDetail,
  'model': ?model,
  'model_source': ?modelSource,
  'account_slot': ?accountSlot,
  'cli_version': ?cliVersion,
  'parent_name': ?parentName,
  'parent_path': ?parentPath,
  'parent_plugin': ?parentPlugin,
  'parent_session_name': ?parentSessionName,
  'parent_session_id': ?parentSessionId,
  'own': ?own,
};

Map<String, Object?> incidentJson({
  String id = 'incident-1',
  String ruleId = 'host.memory_pressure',
  String severity = 'warning',
  String status = 'active',
  String message = 'Memory pressure is high.',
  String openedAt = fixedCapturedAt,
  String? closedAt,
  String? openedMessage,
  List<Map<String, Object?>>? measurements,
  List<Map<String, Object?>>? openedMeasurements,
  Map<String, Object?>? reason,
  Map<String, Object?>? openedReason,
}) => {
  'id': id,
  'rule_id': ruleId,
  'severity': severity,
  'status': status,
  'message': message,
  'opened_at': openedAt,
  // Absent while the incident is still open, and absent from a helper that
  // predates the field. Both mean the same thing to the panel.
  'closed_at': ?closedAt,
  // Left out entirely when absent: that is how a helper from before the field
  // answers, and the panel has to read that answer too.
  'opened_message': ?openedMessage,
  'measurements': ?measurements,
  'opened_measurements': ?openedMeasurements,
  // Absent on an incident written before reasons existed, which is a thing the
  // panel still has to read.
  'reason': ?reason,
  'opened_reason': ?openedReason,
};

Map<String, Object?> settingsJson({
  String sleepMode = 'agents_only',
  bool lidHoldEnabled = false,
  int lidHoldTimeLimitSeconds = 8 * 60 * 60,
  bool monitoringEnabled = true,
  bool telegramEnabled = false,
  bool updateChecksEnabled = false,
  String language = 'system',
  String theme = 'system',
  int telegramUpdateSeconds = 900,
  List<Map<String, Object?>>? compactBlocks,
  List<String>? mutedSessions,
  Map<String, String>? mutedSince,
  List<String>? compactFolded,
  List<String>? pinnedDevices,
  List<String>? pinnedFolders,
  int? compactProcessRows,
  int? consentArmMilliseconds,
  List<Map<String, Object?>>? agentSections,
  Map<String, String>? sessionSections,
  List<String>? sectionOrder,
  List<Map<String, Object?>>? sectionColours,
  String agentCapturePolicy = 'ask',
  String agentRunPolicy = 'ask',
  String deferPolicy = 'itself',
  String awayReturn = 'lower',
}) => {
  'sleep_mode': sleepMode,
  'lid_hold_enabled': lidHoldEnabled,
  'lid_hold_time_limit_seconds': lidHoldTimeLimitSeconds,
  'monitoring_enabled': monitoringEnabled,
  'telegram_enabled': telegramEnabled,
  'update_checks_enabled': updateChecksEnabled,
  'language': language,
  'theme': theme,
  'telegram_update_seconds': telegramUpdateSeconds,
  // Absent unless a case says otherwise, which is how the helper spells «the
  // owner never chose».
  'compact_blocks': ?compactBlocks,
  'muted_sessions': ?mutedSessions,
  'muted_since': ?mutedSince,
  'compact_folded': ?compactFolded,
  'pinned_devices': ?pinnedDevices,
  'pinned_folders': ?pinnedFolders,
  'compact_process_rows': ?compactProcessRows,
  'consent_arm_ms': ?consentArmMilliseconds,
  'agent_sections': ?agentSections,
  'session_sections': ?sessionSections,
  'section_order': ?sectionOrder,
  'section_colours': ?sectionColours,
  'agent_capture_policy': agentCapturePolicy,
  'agent_run_policy': agentRunPolicy,
  'defer_policy': deferPolicy,
  'away_return': awayReturn,
};

/// A section of the owner's, as it travels.
Map<String, Object?> agentSectionJson(
  String id, {
  required String folder,
  required String name,
}) => {'id': id, 'folder': folder, 'name': name};

/// A section's colour, as it travels.
Map<String, Object?> sectionColourJson(String name, String colour) => {
  'name': name,
  'colour': colour,
};

/// What the helper says it is actually holding.
Map<String, Object?> sleepStateJson({
  bool isPreventingSystemSleep = false,
  bool isHoldingLid = false,
  String? lidRefusal = 'not_enabled',
  bool releasePending = false,
  String? lastError,
  String? lidHoldFirmness,
  bool? lidPresent,
  bool? lidReleaseSleeps,
}) => {
  'is_preventing_system_sleep': isPreventingSystemSleep,
  'is_holding_lid': isHoldingLid,
  'lid_refusal': ?lidRefusal,
  'release_pending': releasePending,
  'last_error': ?lastError,
  'lid_hold_firmness': ?lidHoldFirmness,
  'lid_present': ?lidPresent,
  'lid_release_sleeps': ?lidReleaseSleeps,
};

/// One row of the compact panel's arrangement, as it travels.
Map<String, Object?> compactBlockJson(String id, {bool shown = true}) => {
  'id': id,
  'shown': shown,
};

Map<String, Object?> telegramChannelJson({
  bool hasToken = false,
  bool chatLinked = false,
  bool bindPending = false,
  bool storeLocked = false,
}) => {
  'has_token': hasToken,
  'chat_linked': chatLinked,
  'bind_pending': bindPending,
  'store_locked': storeLocked,
};

Map<String, Object?> snapshotJson({
  String capturedAt = fixedCapturedAt,
  Map<String, Object?>? host,
  List<Map<String, Object?>> agents = const [],
  List<Map<String, Object?>> unloadedSessions = const [],
  List<Map<String, Object?>> viewers = const [],
  List<Map<String, Object?>> incidents = const [],
  Map<String, Object?>? settings,
  Map<String, Object?>? telegram,
  Map<String, Object?>? sleep,
  List<Map<String, Object?>> topConsumers = const [],
  bool systemProcessesVisible = true,
  List<String> pinnedNotRunning = const [],
  int pinnedHidden = 0,
  String? ownerTerminal,
  String hookConfigurationStamp = '',
  List<String>? liveSessions,
  List<String>? sleepingSessions,
  List<Map<String, Object?>>? trackerOwed,

  List<Object?>? rateLimits,
  Map<String, Object?>? codexRateLimits,
  List<Object?>? limitCalls,
  Map<String, Object?>? settingsProblems,
  Map<String, Object?>? updates,
  Map<String, Object?>? windowSettings,
  Map<String, Object?>? windowValues,
  Map<String, int>? helperValues,
  List<Object?>? settingAsks,
  Map<String, Object?>? loadDesk,
  List<Object?>? queues,
  List<Object?>? queueProposals,
  List<Object?>? outsideQueues,
}) => {
  'captured_at': capturedAt,
  'host': host ?? hostSampleJson(capturedAt: capturedAt),
  'agents': agents,
  'incidents': incidents,
  'settings': settings ?? settingsJson(),
  'telegram': telegram ?? telegramChannelJson(),
  'sleep': sleep ?? sleepStateJson(),
  'top_consumers': topConsumers,
  'system_processes_visible': systemProcessesVisible,
  'pinned': {'not_running': pinnedNotRunning, 'hidden': pinnedHidden},
  'owner_terminal': ?ownerTerminal,
  'hook_configuration_stamp': hookConfigurationStamp,
  'unloaded_sessions': unloadedSessions,
  'viewers': viewers,
  'helper_values': ?helperValues,
  'live_sessions': ?liveSessions,
  'sleeping_sessions': ?sleepingSessions,
  'tracker_owed': ?trackerOwed,

  'rate_limits': ?rateLimits,
  'codex_rate_limits': ?codexRateLimits,
  'limit_calls': ?limitCalls,
  'settings_problems': ?settingsProblems,
  'updates': ?updates,
  'window_settings': ?windowSettings,
  'window_values': ?windowValues,
  'setting_asks': ?settingAsks,
  'load_desk': ?loadDesk,
  'queues': ?queues,
  'queue_proposals': ?queueProposals,
  'outside_queues': ?outsideQueues,
};

/// What the helper knows of new releases (task 520); [newer] is the version
/// of one that is out.
Map<String, Object?> updatesJson({
  bool ask = false,
  String? checkedAt,
  String? newer,
  bool dismissed = false,
}) => {
  'ask': ask,
  'current_version': '0.6.0',
  'checked_at': ?checkedAt,
  if (newer != null)
    'newer': {
      'version': newer,
      'url': 'https://github.com/vi-k/saqlume-mirror/releases/tag/v$newer',
      'dismissed': dismissed,
    },
};

/// A queue of another program the owner allowed to be shown (task 604).
Map<String, Object?> outsideQueueJson({
  String name = 'cluster',
  String command = 'cluster list --json',
}) => {
  'name': name,
  'command': command,
  'allowed': {'at': fixedCapturedAt, 'session_name': 'sq#604'},
};

/// A project's queue (task 544), with [holders] and [waiting] as the desk of
/// the heavy runs has them.
Map<String, Object?> queueJson({
  String project = '/p/app',
  String name = 'landing',
  int places = 1,
  String purpose = 'Вливание в main, по одному',
  String? words = 'да, заводи',
  String? sessionName = 'app-12',
  bool held = false,
  List<Object?> holders = const [],
  List<Object?> waiting = const [],
  List<Object?> outside = const [],
  Map<String, Object?>? landing,
}) => {
  'project': project,
  'name': name,
  'places': places,
  'purpose': purpose,
  'landing': ?landing,
  'allowed': {
    'words': ?words,
    'at': fixedCapturedAt,
    'session_name': ?sessionName,
  },
  'desk': {
    'held': held,
    'places': places,
    'files': true,
    'holders': holders,
    'waiting': waiting,
    'outside': outside,
    'orders': 0,
  },
};

/// How a project's branches are landed (task 545).
Map<String, Object?> landingJson({
  String into = 'main',
  String by = 'rebase',
  String? check = 'scripts/quick_check.sh',
}) => {'into': into, 'by': by, 'check': ?check};

/// What a session asks about a queue (task 544).
Map<String, Object?> queueProposalJson({
  String id = 'ask-1',
  String kind = 'make',
  String project = '/p/app',
  String name = 'landing',
  int? places = 1,
  String? purpose = 'Вливание в main, по одному',
  int? placesWas,
  String? purposeWas,
  Map<String, Object?>? landing,
  Map<String, Object?>? landingWas,
  String? outside,
  String? outsideWas,
  String? session,
  String? sessionName = 'app-12',
  bool foreign = false,
  bool fromFile = false,
}) => {
  'id': id,
  'kind': kind,
  'project': project,
  'name': name,
  'places': ?places,
  'purpose': ?purpose,
  'places_was': ?placesWas,
  'purpose_was': ?purposeWas,
  'landing': ?landing,
  'landing_was': ?landingWas,
  'outside': ?outside,
  'outside_was': ?outsideWas,
  'session': ?session,
  'session_name': ?sessionName,
  if (foreign) 'foreign': true,
  if (fromFile) 'from_file': true,
  'at': fixedCapturedAt,
};

/// A change of a setting only the owner allows, waiting for their press: a
/// session's, or with no [session] a line's of the settings file.
Map<String, Object?> settingAskJson({
  String id = 's0a-1',
  String key = 'agents.run_commands',
  Object now = 'ask',
  Object asked = 'allow',
  String? session = 'session-1',
  String? name = 'bench17',
  String? folder = '~/development/tez/app',
  String? why = 'Builds wait for a press each time',
  String at = '2026-08-19T23:59:00Z',
}) => {
  'id': id,
  'key': key,
  'now': now,
  'asked': asked,
  'by': session == null ? 'file' : 'session',
  if (session != null) ...{
    'session_id': session,
    'session_name': ?name,
    'session_cwd': ?folder,
    'why': ?why,
  },
  'at': at,
};

/// A tab that shows Claude Code's background conversations, as the helper
/// lists it beside the sessions: `claude agents` in its list, unless a case
/// says otherwise.
Map<String, Object?> viewerSessionJson({
  int pid = 51840,
  String name = 'claude agents',
  String tty = 'ttys012',
  int? ttyLeader,
  String cwd = '~/development/my/saqlume',
  bool inConversation = false,
  bool? stopped,
  String? accountSlot,
}) => {
  'id': 'viewer-claude-501-$pid-1792034400000000',
  'vendor': 'claude',
  'name': name,
  'pid': pid,
  'started_at': '2026-08-24T08:00:00.000Z',
  'tty': tty,
  'tty_leader': ?ttyLeader,
  'cwd': cwd,
  'cwd_basename': cwd.split('/').last,
  'in_conversation': inConversation,
  'stopped': ?stopped,
  'account_slot': ?accountSlot,
};

/// A conversation Claude Code keeps as a background job with no process, as
/// the helper lists it beside the sessions.
Map<String, Object?> unloadedSessionJson({
  String jobId = 'bb0b8993',
  String? conversationId,
  String? name = 'dartboard',
  String cwd = '~/development/my/dartboard',
  String? cwdBasename,
  String? jobState = 'done',
  String? unloadedAt = '2026-08-24T08:15:00.000Z',
  String? accountSlot,
  String? forgottenName,
  String? cliVersion,
  bool? own,
  Map<String, Object?>? conversation,
}) => {
  'id': 'job-claude-501-$jobId',
  'vendor': 'claude',
  'job_id': jobId,
  'conversation_id': ?conversationId,
  'name': ?name,
  'cwd': cwd,
  'cwd_basename': cwdBasename ?? cwd.split('/').last,
  'job_state': ?jobState,
  'unloaded_at': ?unloadedAt,
  'account_slot': ?accountSlot,
  'forgotten_name': ?forgottenName,
  'cli_version': ?cliVersion,
  'own': ?own,
  'conversation': ?conversation,
};

/// A codex thread the panel showed as a row, after codex's server let it go,
/// as the helper lists it beside the jobs of Claude Code.
Map<String, Object?> unloadedThreadJson({
  String threadId = '01a164ad-82ff-7c60-b8ab-944bee4e580a',
  String? name = 'myфф',
  String cwd = '~/development/my/saqlume',
  String? unloadedAt = '2026-10-22T19:00:00.000Z',
  bool? own,
}) => {
  'id': 'thread-codex-501-$threadId',
  'vendor': 'codex',
  'thread_id': threadId,
  'name': ?name,
  'cwd': cwd,
  'cwd_basename': cwd.split('/').last,
  'unloaded_at': ?unloadedAt,
  'own': ?own,
};

Map<String, Object?> topConsumerJson({
  String programName = 'dart',
  double cpuCores = 1.5,
  String origin = 'owner',
  int? pid,
  String? startedAt,
  int? residentBytes,
  String? programPath,
  String? parentName,
  bool pinned = false,
  String? sessionId,
  String? sessionName,
  bool orphaned = false,
  String? buildDaemon,
  String? stopProtection,
}) => {
  'program_name': programName,
  'cpu_cores': cpuCores,
  'origin': origin,
  'pinned': pinned,
  // Left out rather than sent as null when a case does not care: a helper older
  // than the panel leaves them out exactly like this, and that shape has to be
  // the one the cases are written against.
  'pid': ?pid,
  'started_at': ?startedAt,
  'resident_bytes': ?residentBytes,
  'program_path': ?programPath,
  'parent_name': ?parentName,
  'session_id': ?sessionId,
  'session_name': ?sessionName,
  // Sent only when true, the way the helper sends it.
  if (orphaned) 'orphaned': true,
  'build_daemon': ?buildDaemon,
  'stop_protection': ?stopProtection,
};

Map<String, Object?> agentSampleJson({
  String sessionId = 'session-1',
  String capturedAt = fixedCapturedAt,
  double cpuPercent = 24.0,
  int memoryBytes = 900 * 1024 * 1024,
}) => {
  'session_id': sessionId,
  'captured_at': capturedAt,
  'cpu_percent': cpuPercent,
  'memory_bytes': memoryBytes,
};

Map<String, Object?> historyPageJson({
  List<Map<String, Object?>> hostSamples = const [],
  List<Map<String, Object?>> agentSamples = const [],
  List<Map<String, Object?>> incidents = const [],
}) => {
  'host_samples': hostSamples,
  'agent_samples': agentSamples,
  'incidents': incidents,
  'next_cursor': null,
};

Map<String, Object?> hostSeriesBucketJson({
  String start = fixedCapturedAt,
  int sampleCount = 60,
  double cpuPercentAverage = 18.5,
  double cpuPercentPeak = 42.0,
  int memoryUsedBytesAverage = 12 * 1024 * 1024 * 1024,
  int memoryUsedBytesPeak = 14 * 1024 * 1024 * 1024,
  int swapDeltaBytes = 0,
  int? memoryCompressedBytesAverage = 3 * 1024 * 1024 * 1024,
  int? memoryCompressedBytesPeak = 4 * 1024 * 1024 * 1024,
  String? memoryPressure,
  int? lidDisplayState,
  bool? hasNameService = true,
}) => {
  'start': start,
  'sample_count': sampleCount,
  'cpu_percent_average': cpuPercentAverage,
  'cpu_percent_peak': cpuPercentPeak,
  'memory_used_bytes_average': memoryUsedBytesAverage,
  'memory_used_bytes_peak': memoryUsedBytesPeak,
  'swap_delta_bytes': swapDeltaBytes,
  'memory_compressed_bytes_average': ?memoryCompressedBytesAverage,
  'memory_compressed_bytes_peak': ?memoryCompressedBytesPeak,
  // Absent from a helper too old to say, which the chart reads as «unknown»
  // and draws as calm.
  'memory_pressure': ?memoryPressure,
  'lid_display_state': lidDisplayState,
  'has_name_service': hasNameService,
};

Map<String, Object?> hostSeriesJson({
  int bucketSeconds = 300,
  List<Map<String, Object?>> buckets = const [],
}) => {'bucket_seconds': bucketSeconds, 'buckets': buckets};
