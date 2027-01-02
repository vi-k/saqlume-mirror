import 'package:intl/intl.dart';

import '../core/model/adb_facts.dart';
import '../core/model/agent_session.dart';
import '../core/model/device_lease.dart';
import '../core/model/hook_state.dart';
import '../core/model/host_sample.dart';
import '../core/model/incident.dart';
import '../core/model/protocol_values.dart';
import '../core/model/snapshot.dart';
import '../core/model/stop.dart';
import '../l10n/app_localizations.dart';

/// The English the dashboard speaks.
///
/// Every measurement the helper sends is a bare number in a known unit; this is
/// the one place that turns it into words, so the same quantity does not appear
/// as "18.5" on one page and "19%" on another.

/// A number with a decimal point in any language of the window: «7.5 ГБ»,
/// never «7,5 ГБ». The point is the owner's decision of 2026-09-05
/// (`docs/conventions.md`): saqlume is written for programmers, and only the
/// words and units are the language's. The window's language is never passed
/// in on purpose. This is the one `NumberFormat` of `lib/`:
/// `test/app/decimal_point_test.dart` lets no other in, as one given the
/// window's language writes «7,5». `toStringAsFixed`, as in [formatBytes],
/// writes a point too.
///
/// [digits] is how many places stand after the point at most, rounded as
/// `intl` rounds; with [keepNoughts] they stand always, `12.0`, and without
/// a nought at the end goes, `16`.
String formatDecimal(num value, {int digits = 1, bool keepNoughts = false}) {
  final places = (keepNoughts ? '0' : '#') * digits;
  final pattern = digits == 0 ? '0' : '0.$places';
  return NumberFormat(pattern, 'en').format(value);
}

/// What a process is called wherever the owner reads its name: a build daemon
/// by what it is, since the program of every one of them is `java`, and any
/// other process by its program.
String processNameOf(AppLocalizations words, TopConsumer process) =>
    switch (process.buildDaemon) {
      BuildDaemon.gradle => words.processGradleDaemon,
      BuildDaemon.kotlin => words.processKotlinDaemon,
      null => process.programName,
    };

/// Processor use as a share of the whole machine, which is the base the helper
/// normalises against: 100% means every core is busy at once.
String formatMachineCPU(double percent) => formatWholePercent(percent);

/// A share in whole percents, a half rounded up: `32%`. The tenth decides
/// nothing read at a glance — the processor's load, a Claude limit — and only
/// lengthens the line.
String formatWholePercent(double percent) => '${percent.round()}%';

/// A share somebody set, or one counted from it: with its tenth, where there
/// is one, `8.4%`.
String formatSetPercent(double percent) {
  final tenths = (percent * 10).round();
  return tenths % 10 == 0
      ? '${tenths ~/ 10}%'
      : '${(tenths / 10).toStringAsFixed(1)}%';
}

/// Processor use as a share of one core, which is how `top` and Activity Monitor
/// say it and how a rule's threshold is stated: 100% is one core saturated, and a
/// process may pass it. The unit belongs beside the column rather than on every
/// row, so this prints the number alone.
String formatCoreShare(double cores) {
  final percent = cores * 100;
  // Whole numbers: the tenth decided nothing and only lengthened the line. But a
  // program listed among the busiest and shown as `0%` would read as a mistake,
  // so anything that rounds to nothing says so in words instead.
  if (percent > 0 && percent < 0.5) return '<1%';
  return '${percent.round()}%';
}

/// Memory on a scale, in the one unit the whole scale is read in.
///
/// The unit is chosen from the largest reading the scale shows rather than from
/// each label on its own, because the labels of an axis are read against each
/// other: [formatBytes] left to itself would write the nought of a 32 GB
/// machine as `0 B`, and a scale whose unit changes between one label and the
/// next is not a scale. Within that one unit the chart says memory the way the
/// rest of the dashboard says it, by the owner's word — gigabytes on today's
/// machines, not five digits of megabytes.
///
/// A decimal appears only where the number needs one: an axis is read at a
/// glance, and `8.0` says nothing `8` does not. It is a point in any language,
/// `4.5 ГБ`, by the owner's decision ([formatDecimal]).
String formatBytesOnScale(AppLocalizations words, int bytes, int scaleBytes) {
  final units = words.bytePrefixes.split(' ');
  var scale = scaleBytes.toDouble();
  var divisor = 1.0;
  var unit = 0;
  while (scale >= 1024 && unit < units.length - 1) {
    scale /= 1024;
    divisor *= 1024;
    unit += 1;
  }
  final value = (bytes / divisor * 10).round() / 10;
  final digits = value == value.roundToDouble() ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// Binary prefixes, and the letters the language writes them with. The rule for
/// how many digits does not move with the language: that is a property of the
/// quantity, and one reading shown two ways would be two readings. Nor does
/// the mark: a point in any language, `7.5 ГБ`, by the owner's decision
/// ([formatDecimal]).
String formatBytes(AppLocalizations words, int bytes) {
  final units = words.bytePrefixes.split(' ');
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  final digits = value >= 100 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// [bytes] somebody set: [formatBytes], but with as many digits, up to two,
/// as it takes to say that number and no other: `1.46 GB` for 1500 MB.
String formatSetBytes(AppLocalizations words, int bytes) {
  final units = words.bytePrefixes.split(' ');
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  for (final (digits, places) in const [(0, 1), (1, 10)]) {
    if (digits == 0 && value < 100 && unit > 0) continue;
    if ((value * places - (value * places).round()).abs() < 1e-6) {
      return '${value.toStringAsFixed(digits)} ${units[unit]}';
    }
  }
  return '${value.toStringAsFixed(2)} ${units[unit]}';
}

/// A count of tokens as Claude Code writes it in `/context`, in any language:
/// `850`, `1.2K`, `123K`, `1M`, `1.5M`. Thousands and millions are decimal,
/// and a tenth stands only below ten of the unit, where it still says
/// something, and only when it is not nought.
String formatTokens(int tokens) {
  String scaled(double value, String unit) {
    final tenths = (value * 10).round();
    if (tenths < 100 && tenths % 10 != 0) {
      return '${(tenths / 10).toStringAsFixed(1)}$unit';
    }
    return '${value.round()}$unit';
  }

  if (tokens < 1000) return '$tokens';
  // 999,600 tokens round to a thousand thousands: that is a million.
  if ((tokens / 1000).round() < 1000) return scaled(tokens / 1000, 'K');
  return scaled(tokens / 1000000, 'M');
}

/// [path] with the owner's [home] written `~`, as the helper writes a
/// session's folder: a folder reads the same on a row and on a page.
String formatHomePath(String path, {required String home}) {
  if (home.isEmpty || home == '/') return path;
  if (path == home) return '~';
  if (path.startsWith('$home/')) return '~${path.substring(home.length)}';
  return path;
}

/// How old something is, in the coarsest unit that still says it.
///
/// Which form the noun takes is ICU's business, not ours: Russian puts it into
/// one of three after a number, and the same table was written by hand on the
/// helper side because a background daemon has no locale to ask.
String formatAge(AppLocalizations words, Duration age) {
  if (age.inSeconds < 5) return words.ageJustNow;
  if (age.inSeconds < 60) return words.ageSeconds(age.inSeconds);
  final minutes = _whole(age, Duration.secondsPerMinute);
  if (minutes < 60) return words.ageMinutes(minutes);
  final hours = _whole(age, Duration.secondsPerHour);
  if (hours < 24) return words.ageHours(hours);
  return words.ageDays(_whole(age, Duration.secondsPerDay));
}

/// How much of the past something covers, in the coarsest unit that says it.
String formatSpan(AppLocalizations words, Duration span) {
  if (span.inSeconds < 60) return words.spanFewSeconds;
  final minutes = _whole(span, Duration.secondsPerMinute);
  if (minutes < 90) return words.spanMinutes(minutes);
  final hours = _whole(span, Duration.secondsPerHour);
  if (hours < 36) return words.spanHours(hours);
  return words.spanDays(_whole(span, Duration.secondsPerDay));
}

/// A length in whole units of its own, the way the reader counts them: the
/// nearest unit rather than the one already finished.
///
/// `Duration.inMinutes` and its neighbours throw the remainder away, and an hour
/// fifty-nine then reads as one hour. The helper says the same quantities to the
/// same owner — `SpokenSpan` on the native side rounds for this reason — and a
/// card that disagrees with the message about it is the defect this exists to
/// prevent. Chosen by the unit that is actually printed: where two units are
/// shown together nothing is lost, and the rounding happens at the smaller one.
int _whole(Duration length, int unitSeconds) =>
    (length.inSeconds / unitSeconds).round();

/// How long something has been running.
///
/// Abbreviated, unlike the two above: this stands in a line of data beside a
/// memory figure and a process count, not in a sentence. Telegram spells the
/// same quantity out in full for the same reason in reverse — there it is a
/// sentence read on a phone.
String formatDuration(AppLocalizations words, Duration length) {
  if (length.inSeconds < 60) return words.durationUnderMinute;
  final whole = _whole(length, Duration.secondsPerMinute);
  if (whole < Duration.minutesPerHour) return words.durationMinutes(whole);
  if (whole < Duration.minutesPerDay) {
    final hours = whole ~/ Duration.minutesPerHour;
    final minutes = whole % Duration.minutesPerHour;
    return minutes == 0
        ? words.durationHours(hours)
        : words.durationHoursMinutes(hours, minutes);
  }
  final days = whole ~/ Duration.minutesPerDay;
  final hours = whole % Duration.minutesPerDay ~/ Duration.minutesPerHour;
  return hours == 0
      ? words.durationDays(days)
      : words.durationDaysHours(days, hours);
}

/// A [length] somebody set: [formatDuration], but with the seconds of less
/// than an hour, `10 s` and `1 min 30 s`.
String formatSetDuration(AppLocalizations words, Duration length) {
  final seconds = length.inSeconds % Duration.secondsPerMinute;
  if (seconds == 0 || length.inHours > 0) return formatDuration(words, length);
  return length.inMinutes == 0
      ? words.durationSeconds(seconds)
      : words.durationMinutesSeconds(length.inMinutes, seconds);
}

/// [formatDuration] that keeps its minutes past a day: «2 д 3 ч 14 мин»
/// rather than «2 д 3 ч». For the heading over a session's words, where the
/// owner can ask for it (`SessionHeading.exactTimes`).
String formatExactDuration(AppLocalizations words, Duration length) {
  final whole = _whole(length, Duration.secondsPerMinute);
  if (whole < Duration.minutesPerDay) return formatDuration(words, length);
  return words.durationDaysHoursMinutes(
    whole ~/ Duration.minutesPerDay,
    whole % Duration.minutesPerDay ~/ Duration.minutesPerHour,
    whole % Duration.minutesPerHour,
  );
}

/// The wall clock, written the way the locale writes one rather than the way we
/// used to assemble it by hand.
String formatClockTime(AppLocalizations words, DateTime moment) =>
    DateFormat.Hm(words.localeName).format(moment.toLocal());

/// The day, without the year, the way the locale abbreviates it.
String formatDay(AppLocalizations words, DateTime moment) =>
    DateFormat.MMMd(words.localeName).format(moment.toLocal());

/// The day as [formatDay] says it, `30 нояб.`, `Nov 30`, with its year
/// when that is not [now]'s: `30 нояб. 2025 г.`, `Nov 30, 2025`.
String formatDayWithYear(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  if (local.year == now.toLocal().year) return formatDay(words, moment);
  return DateFormat.yMMMd(words.localeName).format(local);
}

/// The day and the wall clock, for a moment that is not obviously today.
///
/// A finished incident is read days after it ended, and a bare time then says
/// which hour but not which day.
String formatDayAndTime(AppLocalizations words, DateTime moment) =>
    DateFormat.MMMd(words.localeName).add_Hm().format(moment.toLocal());

/// When [moment] was, read at [now]: the wall clock alone for today, after
/// «вчера» for yesterday, after the day for anything older or ahead. The
/// owner's word of 2026-11-28 of the conversation's times: «вчера писать
/// как "вчера"».
String formatTimeNear(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final today = now.toLocal();
  bool on(DateTime day) =>
      local.year == day.year &&
      local.month == day.month &&
      local.day == day.day;
  if (on(today)) return formatClockTime(words, moment);
  // The calendar's day before, whatever the clock does to its length.
  if (on(DateTime(today.year, today.month, today.day - 1))) {
    return words.yesterdayAt(formatClockTime(words, moment));
  }
  return formatDayAndTime(words, moment);
}

/// [formatTimeNear], with the year for a day of another year than [now]'s
/// that is neither today nor yesterday: a list that spans years, as the
/// tracker's archive does.
String formatTimeNearWithYear(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final today = now.toLocal();
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  final near =
      !local.isBefore(yesterday) &&
      local.isBefore(DateTime(today.year, today.month, today.day + 1));
  if (near || local.year == today.year) {
    return formatTimeNear(words, moment, now: now);
  }
  return DateFormat.yMMMd(words.localeName).add_Hm().format(local);
}

/// The wall clock of a moment ahead, with its day when that is not [now]'s
/// day here: a lease taken at 23:00 for two hours ends at «1:00», and without
/// the day that read as an hour already past.
String formatClockTimeAhead(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final today = now.toLocal();
  final sameDay =
      local.year == today.year &&
      local.month == today.month &&
      local.day == today.day;
  return sameDay
      ? formatClockTime(words, moment)
      : formatDayAndTime(words, moment);
}

/// A moment ahead inside a sentence, read at [now]: «сегодня в 19:00»,
/// «завтра в 15:00», «5 дек. в 15:00». For when a limit of Claude resets,
/// «при наведении на лимиты показывай дату сброса» (the owner, 2026-12-03).
///
/// Not [formatClockTimeAhead]: that one says when a phone's lease ends, on
/// its row and in its card, where a bare clock reads as today and the day is
/// written only when it is another. Here the clock follows «сброс» in a line
/// of a tooltip, and today and tomorrow are said by their words.
String formatTimeAhead(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final today = now.toLocal();
  bool on(DateTime day) =>
      local.year == day.year &&
      local.month == day.month &&
      local.day == day.day;
  final time = formatClockTime(words, moment);
  if (on(today)) return words.todayAt(time);
  // The calendar's day after, whatever the clock does to its length.
  if (on(DateTime(today.year, today.month, today.day + 1))) {
    return words.tomorrowAt(time);
  }
  return words.dayAt(formatDay(words, moment), time);
}

/// The day of a moment ahead, read at [now]: «сегодня», «завтра», «1 янв.».
/// For when a week's limit runs out at the pace so far (task 648).
String formatDayAhead(
  AppLocalizations words,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final today = now.toLocal();
  bool on(DateTime day) =>
      local.year == day.year &&
      local.month == day.month &&
      local.day == day.day;
  if (on(today)) return words.dayToday;
  if (on(DateTime(today.year, today.month, today.day + 1))) {
    return words.dayTomorrow;
  }
  return formatDay(words, moment);
}

/// The day of the week of [moment], short: «пт».
String formatWeekday(AppLocalizations words, DateTime moment) =>
    DateFormat.E(words.localeName).format(moment.toLocal());

String vendorLabel(AppLocalizations words, AgentVendor vendor) =>
    switch (vendor) {
      AgentVendor.codex => words.vendorCodex,
      AgentVendor.claude => words.vendorClaude,
      AgentVendor.agy => words.vendorAgy,
    };

/// How the phone is reached when it is ready, and what is wrong with it when it
/// is not, in one word.
///
/// The card's words, and the row's only for a state this build has no sign
/// for — since 2026-09-22 the row says all the rest with a mark instead, and
/// the mark column costs it nothing where these words cost it a name. One
/// vocabulary all the same, because the two say the same thing about the same
/// phone and a word kept in two places drifts. A state this build cannot name
/// travels as the adb server's own word.
String deviceDetailLabel(AppLocalizations words, AdbDevice device) =>
    switch (device.state) {
      AdbDeviceState.device => deviceLinkLabel(words, device),
      AdbDeviceState.offline => words.deviceStateOffline,
      AdbDeviceState.unauthorized => words.deviceStateUnauthorized,
      _ => device.stateText ?? device.state.name,
    };

/// How the phone is reached: the cable, Wi-Fi, or Android's «Wireless
/// debugging», named apart from Wi-Fi by the owner's word of 2026-10-15,
/// «пусть карточка называет «Беспроводную отладку»» — the same phone on
/// `adb tcpip` can stand beside it under the same name. An Android emulator
/// is reached by the server on its own and is said to be one, by the owner's
/// word of 2026-11-05: it read as a phone on Wi-Fi.
String deviceLinkLabel(AppLocalizations words, AdbDevice device) =>
    switch (device.link) {
      _ when device.isEmulator => words.deviceLinkEmulator,
      AdbDeviceLink.usb => words.deviceLinkCable,
      _ when device.wirelessDebugging => words.deviceLinkWirelessDebugging,
      _ => words.deviceLinkWifi,
    };

/// Why a standing hook still needs a hand, in words — and nothing for the two
/// that belong to the bridge.
///
/// The bridge is one file for every vendor, so a fault in it is a fault of the
/// section rather than of a row: it is said once above the rows, and printing it
/// again in each of them would read as several faults where there is one. A word
/// from a later helper is left out for its own reason — the button beside it
/// already says that something is wrong.
String? hookRepairReasonLabel(
  AppLocalizations words,
  HookRepairReason reason,
) => switch (reason) {
  HookRepairReason.bridgeMissing || HookRepairReason.bridgeStale => null,
  HookRepairReason.commandElsewhere => words.settingsHookReasonCommandElsewhere,
  HookRepairReason.eventsMissing => words.settingsHookReasonEventsMissing,
  HookRepairReason.fileGuardMissing => words.settingsHookReasonFileGuardMissing,
  HookRepairReason.guardMissing => words.settingsHookReasonGuardMissing,
  HookRepairReason.hooksDisabledInConfig =>
    words.settingsHookReasonHooksDisabledInConfig,
  HookRepairReason.hooksNotTrusted => words.settingsHookReasonHooksNotTrusted,
  HookRepairReason.questionGuardMissing =>
    words.settingsHookReasonQuestionGuardMissing,
  HookRepairReason.statusLineMissing =>
    words.settingsHookReasonStatusLineMissing,
  HookRepairReason.stopGuardMissing => words.settingsHookReasonStopGuardMissing,
  HookRepairReason.taskGuardMissing => words.settingsHookReasonTaskGuardMissing,
  HookRepairReason.trackerGuardMissing =>
    words.settingsHookReasonTrackerGuardMissing,
  HookRepairReason.unknown => null,
};

/// The fault of the bridge every hook runs, when the bridge is what is wrong:
/// the first one named, since it is one file for all of them.
HookRepairReason? hookBridgeFault(Iterable<HookState> hooks) {
  for (final hook in hooks) {
    for (final reason in hook.reasons) {
      if (reason == HookRepairReason.bridgeMissing ||
          reason == HookRepairReason.bridgeStale) {
        return reason;
      }
    }
  }
  return null;
}

/// The one sentence for a bridge every hook shares, or nothing when the bridge
/// is not what is wrong.
String? hookBridgeSentence(AppLocalizations words, HookRepairReason? fault) =>
    switch (fault) {
      HookRepairReason.bridgeMissing => words.settingsHooksBridgeMissing,
      HookRepairReason.bridgeStale => words.settingsHooksBridgeStale,
      _ => null,
    };

String agentStateLabel(
  AppLocalizations words,
  AgentSessionState state, {
  required String name,
}) => switch (state) {
  AgentSessionState.working => words.agentStateWorking,
  AgentSessionState.waitingPermission => words.agentStateWaitingPermission,
  AgentSessionState.waitingInput => words.agentStateWaitingInput,
  AgentSessionState.runningSubagents => words.agentStateRunningSubagents,
  AgentSessionState.backgroundJob => words.agentStateBackgroundJob,
  AgentSessionState.activeInferred => words.agentStateActive,
  AgentSessionState.idleInferred => words.agentStateIdle,
  AgentSessionState.ended => words.agentStateEnded,
  AgentSessionState.possiblyStuck => words.agentStatePossiblyStuck,
  AgentSessionState.unloaded => words.agentStateUnloaded,
  AgentSessionState.viewer => words.agentStateViewer,
  AgentSessionState.launching => words.agentStateLaunching,
  // A state this build cannot name is shown as the helper spelled it, the way
  // an unnamed rule and an unnamed severity are.
  AgentSessionState.unknown => name,
};

/// The kinds the helper names a turn cut by someone other than the owner
/// with, beside Claude Code's own for an API error (`HookEvent.cutKind`,
/// task 189): Claude Code itself on a refused permission, on anything else
/// of its, another session.
const turnCutPrefix = 'interrupt.';
const turnCutByPermission = 'interrupt.permission_denied';
const turnCutByClaude = 'interrupt.other';
const turnCutBySession = 'interrupt.session';

/// The word for what ended a waiting session's turn: one of four, for the
/// thirteen kinds Claude Code 2.1.337 names (`StopFailure`'s `error`). What
/// the owner does next decides the four: wait and write again, wait for the
/// limit, sign in, change what he asked. A kind this build does not know is
/// the connection's, the commonest. A turn cut by Claude Code or by another
/// session says who cut it (task 189).
String turnFailureLabel(AppLocalizations words, String kind) => switch (kind) {
  turnCutByPermission => words.turnFailurePermissionDenied,
  turnCutBySession => words.turnStoppedBySession,
  _ when kind.startsWith(turnCutPrefix) => words.turnFailureCutByClaude,
  'rate_limit' => words.turnFailureLimit,
  'authentication_failed' ||
  'oauth_org_not_allowed' ||
  'verification_required' ||
  'cloud_credential_error' ||
  'billing_error' ||
  'account_on_hold' => words.turnFailureSignIn,
  'invalid_request' ||
  'model_not_found' ||
  'max_output_tokens' => words.turnFailureRequest,
  _ => words.turnFailureConnection,
};

/// Whether what ended the turn ([turnFailureLabel]) went wrong, for the row's
/// red robots: another session stops a turn on purpose, and its wait is
/// said in words alone (task 189). Nothing ended it when [kind] is null.
bool turnEndIsAFailure(String? kind) =>
    kind != null && kind != turnCutBySession;

/// The banner's words for a wait after a turn [kind] ended: «ход оборвался:»
/// before the word, but for a word that is a clause of its own.
String turnEndBanner(AppLocalizations words, String kind) {
  final label = turnFailureLabel(words, kind);
  return kind.startsWith(turnCutPrefix) && kind != turnCutByPermission
      ? label
      : words.agentTurnFailed(label);
}

/// The state whose colour a session's state wears: work while its context
/// is compacted, whatever the agent's files made of the row (task 318).
AgentSessionState agentSessionShownState(AgentSession session) =>
    session.compactingSince != null ||
        session.agentCompactingSince != null ||
        session.goesOnUnasked
    ? AgentSessionState.working
    : session.state;

/// Since when a session's state is as it is said: its compaction's start
/// while its context is compacted ([agentSessionStateLabel]), not the
/// turn's it goes on in (the review of task 318, round 1, finding 9).
DateTime? agentSessionShownSince(AgentSession session) =>
    session.compactingSince ??
    session.agentCompactingSince ??
    session.stateSince;

/// The session's state in words, with what ended its turn after them when an
/// API error, Claude Code itself or another session did: «ждёт ввода · связь
/// оборвалась, ход не дописан», «ждёт ввода · отказ в разрешении». Every
/// place that writes a session's state writes it through this, so the card,
/// the console's line and the conversation do not part.
///
/// A compaction, the owner's or the agent's own, is said in its place, in
/// the colour of work ([agentSessionShownState]):
/// «сделай вместо статуса "работает"» (the owner on task 318,
/// 2026-12-14). So is the review the app runs of its task (task 390).
String agentSessionStateLabel(AppLocalizations words, AgentSession session) {
  if (session.compactingSince != null || session.agentCompactingSince != null) {
    return words.agentStateCompacting;
  }
  // A turn ended on the review the app runs says the review, in the colour
  // of work, and not a wait for the owner (task 390).
  if (session.reviewing) return words.agentStateReviewing;
  // And one that goes on by itself after an error, unloaded or not, says
  // after what (task 642).
  if (session.resuming case final resuming?) {
    return resumingLabel(words, resuming.reason);
  }
  // So does one that said it waits for something of its own (task 529).
  if (session.waitsOwn) return words.agentStateWaitsOwn;
  final state = agentStateLabel(words, session.state, name: session.stateName);
  final failure = session.turnFailure;
  return failure == null || !session.isWaitingForOwner
      ? state
      : '$state · ${turnFailureLabel(words, failure)}';
}

/// What a session that goes on by itself waits for, with no time: the limits
/// reset earlier or later than they say («зачем вообще писать о времени», the
/// owner on task 642, 2026-12-31).
String resumingLabel(AppLocalizations words, ResumeReason? reason) =>
    switch (reason) {
      ResumeReason.limit => words.agentResumesAfterLimit,
      ResumeReason.connection => words.agentResumesAfterConnection,
      ResumeReason.overload => words.agentResumesAfterOverload,
      ResumeReason.youngLogin => words.agentResumesAfterYoungLogin,
      ResumeReason.newLogin => words.agentResumesAfterNewLogin,
      null => words.agentResumes,
    };

/// Where the state came from, and how much of it is the agent's own word.
///
/// A hook is an event the agent sent. Its session file is what it publishes
/// about itself. Processor use is the helper's guess, and the card says so
/// rather than letting the three read alike.
String agentStateSourceLabel(AppLocalizations words, AgentSession session) {
  final source = session.stateSource;
  if (source == null) {
    // An older helper sends no source. The state value still separates the two
    // it used to have.
    return session.state.isReported
        ? words.stateSourceReported
        : words.stateSourceInferred;
  }
  return switch (source) {
    AgentStateSource.hook => words.stateSourceReported,
    AgentStateSource.agentFile => words.stateSourceReportedBy(
      vendorLabel(words, session.vendor),
    ),
    AgentStateSource.process => words.stateSourceInferred,
  };
}

/// The same word said where nothing precedes it.
///
/// A level is stored the way it is said inside a sentence — «давление на память —
/// повышенное» — because that is where it is said most often, and a word that
/// carries a capital into the middle of a sentence looks like a mistake in every
/// language the panel has. A tile shows the same word standing alone, and there
/// the capital belongs to the position rather than to the word.
String capitalized(String word) =>
    word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);

String memoryPressureLabel(AppLocalizations words, MemoryPressureLevel level) =>
    switch (level) {
      MemoryPressureLevel.unknown => words.memoryPressureUnknown,
      MemoryPressureLevel.normal => words.memoryPressureNormal,
      MemoryPressureLevel.warning => words.memoryPressureWarning,
      MemoryPressureLevel.critical => words.memoryPressureCritical,
    };

String thermalLabel(AppLocalizations words, ThermalLevel level) =>
    switch (level) {
      ThermalLevel.unknown => words.thermalUnknown,
      ThermalLevel.nominal => words.thermalNominal,
      ThermalLevel.fair => words.thermalFair,
      ThermalLevel.serious => words.thermalSerious,
      ThermalLevel.critical => words.thermalCritical,
    };

/// The thermal level as an adjective for "heat", where a language gives
/// the word a gender of its own.
String heatLabel(AppLocalizations words, ThermalLevel level) => switch (level) {
  ThermalLevel.unknown => words.heatUnknown,
  ThermalLevel.nominal => words.heatNominal,
  ThermalLevel.fair => words.heatFair,
  ThermalLevel.serious => words.heatSerious,
  ThermalLevel.critical => words.heatCritical,
};

String severityLabel(
  AppLocalizations words,
  IncidentSeverity severity, {
  required String name,
}) => switch (severity) {
  IncidentSeverity.warning => words.severityWarning,
  IncidentSeverity.critical => words.severityCritical,
  // A severity this build cannot name is shown as the helper spelled it.
  IncidentSeverity.unknown => name,
};

/// What a stop is of: a session's whole tree, one process, or the processes
/// of a gathered row. Its refusal and its report speak of that and of nothing
/// else (task 535).
enum StopSubject { session, process, row }

/// Why the helper would not issue a confirmation at all.
///
/// A refusal this build cannot name is still a refusal, and the general
/// sentence is what the owner can act on: ask again, or look at the log.
String stopRefusalLabel(
  AppLocalizations words,
  StopRefusalReason reason, {
  required StopSubject of,
}) => switch ((reason, of)) {
  (StopRefusalReason.unsafeTarget, StopSubject.process) =>
    words.stopProcessUnsafe,
  (StopRefusalReason.unsafeTarget, StopSubject.row) => words.stopRowUnsafe,
  (StopRefusalReason.noRemainingTargets, StopSubject.process) =>
    words.stopProcessEnded,
  (
    StopRefusalReason.targetNotFound || StopRefusalReason.noRemainingTargets,
    StopSubject.row,
  ) =>
    words.stopRowEnded,
  (
    StopRefusalReason.previousResultUnavailable,
    StopSubject.process || StopSubject.row,
  ) =>
    words.stopProcessPreviousResult,
  _ => switch (reason) {
    StopRefusalReason.sessionNotFound => words.stopRefusalSessionNotFound,
    StopRefusalReason.targetNotFound => words.stopRefusalTargetNotFound,
    StopRefusalReason.snapshotUnavailable =>
      words.stopRefusalSnapshotUnavailable,
    StopRefusalReason.unsafeTarget => words.stopRefusalUnsafeTarget,
    StopRefusalReason.secureIdentifierUnavailable =>
      words.stopRefusalSecureIdentifier,
    StopRefusalReason.noRemainingTargets => words.stopRefusalNoRemaining,
    StopRefusalReason.previousResultUnavailable =>
      words.stopRefusalPreviousResult,
    StopRefusalReason.capacityUnavailable => words.stopRefusalCapacity,
    StopRefusalReason.unknown => words.stopRefusalGeneric,
  },
};

/// Why a confirmed stop did not happen — a different vocabulary from the one
/// above, and the reason this pair of functions exists at all. Both were read
/// through the table written for refusals, so seven of these eight words
/// reached the owner as «the helper refused the request».
String stopResultReasonLabel(
  AppLocalizations words,
  StopResultReason reason, {
  required StopSubject of,
}) => switch (reason) {
  StopResultReason.unknownChallenge when of != StopSubject.session =>
    words.stopProcessUnknownChallenge,
  StopResultReason.expired when of != StopSubject.session =>
    words.stopProcessExpired,
  StopResultReason.noVerifiedTargets when of != StopSubject.session =>
    words.stopProcessNoVerifiedTargets,
  StopResultReason.unknownChallenge => words.stopResultUnknownChallenge,
  StopResultReason.expired => words.stopResultExpired,
  StopResultReason.unauthorized => words.stopResultUnauthorized,
  StopResultReason.invalidated => words.stopResultInvalidated,
  // The one word the two vocabularies share, and it means the same thing in
  // both: the helper could not read the process tree just then.
  StopResultReason.snapshotUnavailable => words.stopRefusalSnapshotUnavailable,
  StopResultReason.auditUnavailable => words.stopResultAuditUnavailable,
  StopResultReason.noVerifiedTargets => words.stopResultNoVerifiedTargets,
  StopResultReason.cancelled => words.stopResultCancelledReason,
  StopResultReason.unknown => words.stopRefusalGeneric,
};

/// Why the helper left a process out of a stop. An unknown reason is shown as
/// the helper spelled it rather than hidden: a process nobody can account for
/// is the one worth reading about.
String stopExclusionLabel(AppLocalizations words, StopExclusion exclusion) =>
    switch (exclusion.reason) {
      StopExclusionReason.otherUID => words.stopExclusionOtherUID,
      StopExclusionReason.pidReused => words.stopExclusionPidReused,
      StopExclusionReason.ambiguousPID => words.stopExclusionAmbiguousPID,
      StopExclusionReason.ambiguousIdentity =>
        words.stopExclusionAmbiguousIdentity,
      StopExclusionReason.changedAncestry => words.stopExclusionChangedAncestry,
      StopExclusionReason.missingRoot => words.stopExclusionMissingRoot,
      StopExclusionReason.cycle => words.stopExclusionCycle,
      StopExclusionReason.invalidProcessGroup =>
        words.stopExclusionInvalidProcessGroup,
      StopExclusionReason.reservedPID => words.stopExclusionReservedPID,
      StopExclusionReason.protectedRole => words.stopExclusionProtectedRole,
      StopExclusionReason.explicitlyProtected =>
        words.stopExclusionExplicitlyProtected,
      StopExclusionReason.externalProcess => words.stopExclusionExternalProcess,
      StopExclusionReason.unsafeAncestor => words.stopExclusionUnsafeAncestor,
      StopExclusionReason.newDescendant => words.stopExclusionNewDescendant,
      StopExclusionReason.snapshotUnavailable =>
        words.stopExclusionSnapshotUnavailable,
      // A reason nobody can account for is the one worth reading literally, and
      // this is the only vocabulary where the raw word survives that far: the
      // list is a report about processes deliberately left alive.
      StopExclusionReason.unknown => exclusion.reasonName,
    };

/// A session holding or waiting for a phone, by what its row shows: the
/// conversation's name, and with none its vendor and the folder it works in —
/// the folder's own name, as the agents block calls its sections. A session
/// the helper no longer sees comes with neither, and is its vendor alone.
String leaseHolderName(AppLocalizations words, SessionHolder holder) {
  if (holder.name case final name? when name.isNotEmpty) return name;
  final vendor = switch (enumFromWireName(holder.vendor, AgentVendor.values)) {
    final known? => vendorLabel(words, known),
    null => holder.vendor,
  };
  final folder = holder.cwd
      ?.split('/')
      .where((part) => part.isNotEmpty)
      .lastOrNull;
  return [vendor, ?folder].join(' · ');
}
