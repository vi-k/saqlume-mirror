import '../core/model/incident.dart';
import '../core/model/limit_call.dart';
import '../core/model/rule_catalogue.dart';
import '../core/model/rule_reason.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../shared/rules/rule_copy.dart';
import 'formatting.dart';

/// One place where a reason becomes a sentence, the way the helper has one for
/// Telegram.
///
/// The panel builds its own rather than showing what the helper stored, because
/// what the helper stored is English: `incident.message` is the canonical record
/// and does not move with the reader. An incident written before reasons existed
/// has only that record, and it is shown as it stands — a reason cannot be
/// recovered after the fact, and guessing it from the text would be lying.
/// How long the condition had to hold before the incident could open.
///
/// Not the catalogue's `hold`. That is the rule's fallback wait, and a rule whose
/// wait moves with its setting states the real one as a `holdsFor` threshold:
/// `stuck_process` declares an hour in the first and waits fifteen minutes at the
/// sensitivity it runs at. Reading the fallback put the start of the trouble
/// three quarters of an hour before it happened.
Duration ruleWait(RuleDescription? rule) {
  if (rule == null) return Duration.zero;
  for (final threshold in rule.thresholds) {
    if (threshold.role == RuleThresholdRole.holdsFor &&
        threshold.unit == RuleThresholdUnit.seconds &&
        threshold.number != null) {
      return Duration(seconds: threshold.number!.round());
    }
  }
  return rule.hold;
}

/// When the condition behind an incident became true.
///
/// The moment the helper recorded beats anything reconstructed here: it is the
/// reading the streak actually began with, and it is what the message about this
/// incident counted from. Subtracting a wait from the opening is the fallback
/// for an incident written before the helper carried it — and even then the
/// incident's own record of the wait beats the catalogue's, because the setting
/// can have moved since it opened.
DateTime conditionTrueSince(Incident incident, RuleDescription? rule) {
  final since = incident.heldSince;
  if (since != null) return since;
  final minutes = incident.openedReason?.minutes;
  final wait = minutes != null ? Duration(minutes: minutes) : ruleWait(rule);
  return incident.openedAt.subtract(wait);
}

/// What an incident that is over says on its card.
///
/// Its opening sentence is written in the present tense about a single reading —
/// «WindowServer держит 43% ядра без перерыва уже 15 мин» — and on an incident
/// that has ended all three parts of that mislead. It no longer holds; 43% was
/// one sample rather than the whole streak; and fifteen minutes is the wait the
/// rule sat through before it spoke, not how long the trouble lasted. What is
/// known about the streak as a whole is that it stayed above the threshold, and
/// for how long.
///
/// Only for an incident a rule actually closed. An interrupted one ended because
/// the run watching it stopped, so how long it really held is not known and the
/// card keeps saying what opened it.
String closedIncidentSentence(
  AppLocalizations words,
  Incident incident,
  RuleDescription? rule,
) {
  final reason = incident.openedReason;
  final closedAt = incident.closedAt;
  final trigger = _trigger(rule);
  if (reason != null &&
      closedAt != null &&
      trigger != null &&
      incident.status == IncidentStatus.recovered &&
      reason.code == RuleReasonCode.stuckProcessHolding) {
    final program = reason.program ?? words.reasonProcessGone;
    final held = formatDuration(
      words,
      closedAt.difference(conditionTrueSince(incident, rule)),
    );
    // The mark is today's, and the incident may have opened at a lower one:
    // what it opened with says whether it was above.
    final opened = incident.openedMeasurements
        .where((one) => one.subject == RuleMeasurementSubject.processCPU)
        .firstOrNull
        ?.number;
    return opened == null || opened > trigger
        ? words.reasonStuckProcessHeld(program, formatCoreShare(trigger), held)
        : words.reasonStuckProcessHeldLong(program, held);
  }
  return incidentSentence(
    words,
    reason,
    incident.openedMeasurements,
    incident.openedMessage,
    past: true,
  );
}

/// The stretch a finished incident covered, said once on its card.
///
/// The sentence says what was wrong; this says when. The day is written only
/// where the reader would otherwise have to guess it, by the owner's word:
/// nothing for today, once in front for another single day, and at both ends
/// for a stretch that ran over midnight.
String? incidentPeriod(
  AppLocalizations words,
  Incident incident,
  DateTime? now,
) {
  final closedAt = incident.closedAt;
  if (closedAt == null) return null;
  bool sameDay(DateTime left, DateTime right) =>
      left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;
  // The stretch the trouble covered, not the stretch the incident was open: a
  // rule speaks after its wait, and one that reads a window speaks about samples
  // older than itself. The message the owner already has about this incident
  // counts from the same moment, and one stretch must not have two lengths.
  final began = incident.troubleSince;
  final from = began.toLocal();
  final to = closedAt.toLocal();
  if (!sameDay(from, to)) {
    // A stretch that ended today needs no day at its end: the reader is here
    // now, and «по 5 сент. 12:30» tells him what he already knows. By the
    // owner's word — «с 4 сент. 20:24 по 12:30».
    final endedToday = now != null && sameDay(to, now.toLocal());
    return words.alertsPeriod(
      formatDayAndTime(words, began),
      endedToday
          ? formatClockTime(words, closedAt)
          : formatDayAndTime(words, closedAt),
    );
  }
  final opened = formatClockTime(words, began);
  final closed = formatClockTime(words, closedAt);
  // Today is read against the snapshot's own clock, not the machine's: every
  // other number on this card belongs to the data on screen.
  if (now != null && sameDay(from, now.toLocal())) {
    return words.alertsPeriod(opened, closed);
  }
  return words.alertsPeriodOnDay(formatDay(words, began), opened, closed);
}

/// The share of a core a rule opens at, when it is judged by one.
double? _trigger(RuleDescription? rule) {
  for (final threshold in rule?.thresholds ?? const <RuleThreshold>[]) {
    if (threshold.role == RuleThresholdRole.opens &&
        threshold.unit == RuleThresholdUnit.cores) {
      return threshold.number;
    }
  }
  return null;
}

String incidentSentence(
  AppLocalizations words,
  RuleReason? reason,
  List<RuleMeasurement> measurements,
  String stored, {
  bool past = false,
  DateTime? now,
}) {
  if (reason == null) return stored;
  return _sentence(words, reason, measurements, past: past, now: now);
}

/// How many copies of one program an incident about forgotten processes
/// counts. One when it says nothing: every incident about a single process,
/// and every one written before copies were counted.
int _copies(List<RuleMeasurement> measurements) {
  for (final measured in measurements) {
    if (measured.subject == RuleMeasurementSubject.forgottenProcesses) {
      return measured.number?.round() ?? 1;
    }
  }
  return 1;
}

/// What a rule saw, in the tense the card is read in.
///
/// An incident that is over is read as history, and a card that says «the
/// processor is loaded» about something that ended an hour ago is telling the
/// owner about now. Only the reasons a rule can open on have a past form: the
/// rest are what a rule says while closing one, and those are never the opening
/// sentence a finished card shows.
String _sentence(
  AppLocalizations words,
  RuleReason reason,
  List<RuleMeasurement> measurements, {
  required bool past,
  required DateTime? now,
}) {
  String value(RuleMeasurementSubject subject, RuleThresholdUnit unit) =>
      _value(words, measurements, subject, unit);
  final program = reason.program ?? words.reasonProcessGone;

  return switch (reason.code) {
    RuleReasonCode.hostCPUBusy =>
      (past ? words.reasonHostCPUBusyPast : words.reasonHostCPUBusy)(
        value(
          RuleMeasurementSubject.machineCPU,
          RuleThresholdUnit.percentOfMachine,
        ),
      ),
    RuleReasonCode.memoryPressure =>
      (past ? words.reasonMemoryPressurePast : words.reasonMemoryPressure)(
        _pressureWord(
          words,
          _state(words, measurements, RuleMeasurementSubject.memoryPressure),
        ),
        value(RuleMeasurementSubject.memoryUsed, RuleThresholdUnit.bytes),
        value(RuleMeasurementSubject.memoryTotal, RuleThresholdUnit.bytes),
        value(RuleMeasurementSubject.memoryCompressed, RuleThresholdUnit.bytes),
      ),
    RuleReasonCode.swapGrowthUnavailable => words.reasonSwapGrowthUnavailable,
    RuleReasonCode.swapGrew => words.reasonSwapGrew(
      value(RuleMeasurementSubject.swapGrowth, RuleThresholdUnit.bytes),
    ),
    RuleReasonCode.swapPressureEased => words.reasonSwapPressureEased,
    RuleReasonCode.swapGrowthSlowed => words.reasonSwapGrowthSlowed(
      value(RuleMeasurementSubject.swapGrowth, RuleThresholdUnit.bytes),
    ),
    RuleReasonCode.thermalState =>
      (past ? words.reasonThermalStatePast : words.reasonThermalState)(
        _thermalWord(
          words,
          _state(words, measurements, RuleMeasurementSubject.thermalState),
        ),
      ),
    RuleReasonCode.newProcessCountUnavailable =>
      words.reasonNewProcessCountUnavailable,
    RuleReasonCode.processBurst => words.reasonProcessBurst(
      value(RuleMeasurementSubject.newProcesses, RuleThresholdUnit.count),
    ),
    RuleReasonCode.identicalDescendants => switch (reason.session) {
      final session? =>
        (past
            ? words.reasonIdenticalDescendantsNamedPast
            : words.reasonIdenticalDescendantsNamed)(
          session,
          value(
            RuleMeasurementSubject.identicalDescendants,
            RuleThresholdUnit.count,
          ),
        ),
      null =>
        (past
            ? words.reasonIdenticalDescendantsPast
            : words.reasonIdenticalDescendants)(
          value(
            RuleMeasurementSubject.identicalDescendants,
            RuleThresholdUnit.count,
          ),
        ),
    },
    RuleReasonCode.agentTreeGone => words.reasonAgentTreeGone,
    RuleReasonCode.hookEvidenceUnavailable =>
      words.reasonHookEvidenceUnavailable,
    RuleReasonCode.agentLoopSuspected => switch (reason.session) {
      final session? =>
        (past
            ? words.reasonAgentLoopSuspectedNamedPast
            : words.reasonAgentLoopSuspectedNamed)(
          session,
          value(RuleMeasurementSubject.agentCPU, RuleThresholdUnit.cores),
          value(RuleMeasurementSubject.hookSilence, RuleThresholdUnit.seconds),
        ),
      null =>
        (past
            ? words.reasonAgentLoopSuspectedPast
            : words.reasonAgentLoopSuspected)(
          value(RuleMeasurementSubject.agentCPU, RuleThresholdUnit.cores),
          value(RuleMeasurementSubject.hookSilence, RuleThresholdUnit.seconds),
        ),
    },
    RuleReasonCode.agentSessionGone => words.reasonAgentSessionGone,
    // Several copies of one program left by one session are one incident by
    // the owner's word of 2026-09-25, and the sentence counts them.
    RuleReasonCode.forgottenDescendant when _copies(measurements) > 1 =>
      switch (reason.session) {
        final session? =>
          (past
              ? words.reasonForgottenDescendantsNamedPast
              : words.reasonForgottenDescendantsNamed)(
            program,
            '${_copies(measurements)}',
            session,
            reason.directory ?? words.reasonUnknownDirectory,
            value(
              RuleMeasurementSubject.forgottenProcessesCPU,
              RuleThresholdUnit.cores,
            ),
            _watch(words, reason.watch, past: past),
          ),
        null =>
          (past
              ? words.reasonForgottenDescendantsPast
              : words.reasonForgottenDescendants)(
            program,
            '${_copies(measurements)}',
            reason.directory ?? words.reasonUnknownDirectory,
            value(
              RuleMeasurementSubject.forgottenProcessesCPU,
              RuleThresholdUnit.cores,
            ),
            _watch(words, reason.watch, past: past),
          ),
      },
    RuleReasonCode.forgottenDescendant => switch (reason.session) {
      final session? =>
        (past
            ? words.reasonForgottenDescendantNamedPast
            : words.reasonForgottenDescendantNamed)(
          program,
          session,
          reason.directory ?? words.reasonUnknownDirectory,
          value(RuleMeasurementSubject.descendantCPU, RuleThresholdUnit.cores),
          _watch(words, reason.watch, past: past),
        ),
      null =>
        (past
            ? words.reasonForgottenDescendantPast
            : words.reasonForgottenDescendant)(
          program,
          reason.directory ?? words.reasonUnknownDirectory,
          value(RuleMeasurementSubject.descendantCPU, RuleThresholdUnit.cores),
          _watch(words, reason.watch, past: past),
        ),
    },
    // Named when the incident that opened knew the name, and said plainly when
    // it did not: the rule notices a process is gone by its absence from a list,
    // and by then there is no name left in it.
    RuleReasonCode.processGone =>
      reason.program == null
          ? words.reasonProcessGone
          : words.reasonProcessGoneNamed(reason.program!),
    RuleReasonCode.stuckProcessHolding =>
      (past
          ? words.reasonStuckProcessHoldingPast
          : words.reasonStuckProcessHolding)(
        program,
        value(RuleMeasurementSubject.processCPU, RuleThresholdUnit.cores),
        formatDuration(words, Duration(minutes: reason.minutes ?? 0)),
      ),
    RuleReasonCode.stuckProcessReleased => words.reasonStuckProcessReleased(
      program,
      value(RuleMeasurementSubject.processCPU, RuleThresholdUnit.cores),
    ),
    RuleReasonCode.diskFree =>
      (past ? words.reasonDiskFreePast : words.reasonDiskFree)(
        value(RuleMeasurementSubject.diskFree, RuleThresholdUnit.bytes),
        value(RuleMeasurementSubject.diskFree, RuleThresholdUnit.percentOfDisk),
      ),
    RuleReasonCode.ptysInUse => _ptySentence(
      words,
      reason,
      measurements,
      past: past,
    ),
    RuleReasonCode.lidHoldBatteryLow =>
      (past
          ? words.reasonLidHoldBatteryLowPast
          : words.reasonLidHoldBatteryLow)(
        value(
          RuleMeasurementSubject.batteryCharge,
          RuleThresholdUnit.percentOfCharge,
        ),
      ),
    RuleReasonCode.lidHoldTimeRunningOut =>
      (past
          ? words.reasonLidHoldTimeRunningOutPast
          : words.reasonLidHoldTimeRunningOut)(
        value(
          RuleMeasurementSubject.lidHoldRemaining,
          RuleThresholdUnit.seconds,
        ),
      ),
    // On Linux the laptop's, and the helper says whether the release puts it
    // to sleep: Plasma leaves a shut lid alone at an external screen (task
    // 113).
    RuleReasonCode.lidHoldReleasedOnBattery =>
      (switch ((keysAreLinux, reason.sleeps == false)) {
        (true, true) => words.reasonLidHoldReleasedOnBatteryAwakeLinux,
        (true, false) => words.reasonLidHoldReleasedOnBatteryLinux,
        (false, _) => words.reasonLidHoldReleasedOnBattery,
      })(
        value(
          RuleMeasurementSubject.batteryCharge,
          RuleThresholdUnit.percentOfCharge,
        ),
      ),
    RuleReasonCode.lidHoldReleasedOnHeat => switch ((
      keysAreLinux,
      reason.sleeps == false,
    )) {
      (true, true) => words.reasonLidHoldReleasedOnHeatAwakeLinux,
      (true, false) => words.reasonLidHoldReleasedOnHeatLinux,
      (false, _) => words.reasonLidHoldReleasedOnHeat,
    },
    RuleReasonCode.lidHoldReleasedOnTime => switch ((
      keysAreLinux,
      reason.sleeps == false,
    )) {
      (true, true) => words.reasonLidHoldReleasedOnTimeAwakeLinux,
      (true, false) => words.reasonLidHoldReleasedOnTimeLinux,
      (false, _) => words.reasonLidHoldReleasedOnTime,
    },
    RuleReasonCode.lidHoldSteady => words.reasonLidHoldSteady,
    RuleReasonCode.networkGone => words.reasonNetworkGone,
    RuleReasonCode.networkGoneWithLidClosed =>
      words.reasonNetworkGoneWithLidClosed,
    RuleReasonCode.networkBack => words.reasonNetworkBack(
      formatDuration(words, Duration(minutes: reason.minutes ?? 0)),
    ),
    RuleReasonCode.networkBackAfterLidClosed =>
      words.reasonNetworkBackAfterLidClosed(
        formatDuration(words, Duration(minutes: reason.minutes ?? 0)),
      ),
    // How long it slept comes from the measurements, not from the reason's
    // minutes: the engine owns those and rewrites them with how long the
    // condition held, which for this rule is nothing at all.
    RuleReasonCode.lidHoldBrokenByClamshell =>
      words.reasonLidHoldBrokenByClamshell(
        value(RuleMeasurementSubject.sleepLength, RuleThresholdUnit.seconds),
      ),
    RuleReasonCode.lidHoldBroken =>
      (keysAreLinux
          ? words.reasonLidHoldBrokenLinux
          : words.reasonLidHoldBroken)(
        value(RuleMeasurementSubject.sleepLength, RuleThresholdUnit.seconds),
      ),
    RuleReasonCode.lidHoldAtRiskFromCharger =>
      words.reasonLidHoldAtRiskFromCharger,
    // Said once, by the cycle that came back, about a stretch already over:
    // the length is a measurement for the same reason a sleep's is. The
    // charge is there only when the Mac ran on battery.
    RuleReasonCode.helperStalled => _helperStallSentence(words, measurements),
    RuleReasonCode.helperAnswering => words.reasonHelperAnswering,
    RuleReasonCode.batteryLow =>
      (switch ((past, keysAreLinux)) {
        (true, true) => words.reasonBatteryLowPastLinux,
        (true, false) => words.reasonBatteryLowPast,
        (false, true) => words.reasonBatteryLowLinux,
        (false, false) => words.reasonBatteryLow,
      })(
        value(
          RuleMeasurementSubject.batteryCharge,
          RuleThresholdUnit.percentOfCharge,
        ),
      ),
    RuleReasonCode.batteryOnCharger =>
      (keysAreLinux
          ? words.reasonBatteryOnChargerLinux
          : words.reasonBatteryOnCharger)(
        value(
          RuleMeasurementSubject.batteryCharge,
          RuleThresholdUnit.percentOfCharge,
        ),
      ),
    RuleReasonCode.lowPowerModeOn =>
      past ? words.reasonLowPowerModeOnPast : words.reasonLowPowerModeOn,
    RuleReasonCode.lowPowerModeOff => words.reasonLowPowerModeOff,
    RuleReasonCode.limitLow ||
    RuleReasonCode.limitReset ||
    RuleReasonCode.limitEased => _limitSentence(
      words,
      reason,
      value(RuleMeasurementSubject.limitUsed, RuleThresholdUnit.percentOfLimit),
      past: past,
      now: now ?? DateTime.now(),
    ),
    RuleReasonCode.alertTurnedOff => words.reasonAlertTurnedOff,
  };
}

/// The heading of a call about a limit, as Telegram's message has it.
String limitCallTitle(AppLocalizations words, LimitCall call) =>
    switch (call.kind) {
      LimitCallKind.low => words.limitCallLow,
      LimitCallKind.critical when call.used < 100 => words.limitCallAlmost,
      LimitCallKind.critical => words.limitCallCritical,
      LimitCallKind.reset => words.limitCallReset,
    };

/// What a call about a limit says, a line for each limit, read at [now].
String limitCallBody(
  AppLocalizations words,
  LimitCall call, {
  required DateTime now,
}) => [
  for (final fact in call.facts)
    incidentSentence(words, fact.reason, fact.measurements, '', now: now),
].join('\n');

/// A limit of Claude or codex: whose, which, how much of it is used, and when
/// it resets, read at [now]. A finished card leaves the reset out: it is over.
String _limitSentence(
  AppLocalizations words,
  RuleReason reason,
  String percent, {
  required bool past,
  required DateTime now,
}) {
  final login = reason.program ?? words.limitLoginShared;
  const modelPrefix = 'model:';
  // The names the sentences choose by; a limit this build has never heard of
  // is said as «the limit».
  final (limit, model) = switch (reason.limit) {
    'five_hour' => ('fiveHour', ''),
    'seven_day' => ('sevenDay', ''),
    final named? when named.startsWith(modelPrefix) => (
      'model',
      named.substring(modelPrefix.length),
    ),
    _ => ('other', ''),
  };
  return switch (reason.code) {
    RuleReasonCode.limitReset => words.reasonLimitReset(
      login,
      limit,
      model,
      percent,
    ),
    RuleReasonCode.limitEased => words.reasonLimitEased(login, limit, model),
    _ when past => words.reasonLimitLowPast(login, limit, model, percent),
    _ => switch (reason.until) {
      final reset? => words.reasonLimitLowResets(
        words.reasonLimitLow(login, limit, model, percent),
        formatTimeAhead(words, reset, now: now),
      ),
      null => words.reasonLimitLow(login, limit, model, percent),
    },
  };
}

/// The pool, and who holds the most of it when the reading counted them.
///
/// By the measurements rather than by the name, as the helper says it: an
/// all-clear is handed the name its incident opened with, and its own reading
/// below the mark carries no holder. A count from the opening beside a reading
/// from now would be two moments in one sentence.
String _ptySentence(
  AppLocalizations words,
  RuleReason reason,
  List<RuleMeasurement> measurements, {
  required bool past,
}) {
  String value(RuleMeasurementSubject subject, RuleThresholdUnit unit) =>
      _value(words, measurements, subject, unit);
  final used = value(RuleMeasurementSubject.ptysInUse, RuleThresholdUnit.count);
  final limit = value(RuleMeasurementSubject.ptyLimit, RuleThresholdUnit.count);
  final percent = value(
    RuleMeasurementSubject.ptysInUse,
    RuleThresholdUnit.percentOfPtyPool,
  );
  final held = _number(measurements, RuleMeasurementSubject.ptysHeld);
  final processes = _number(
    measurements,
    RuleMeasurementSubject.ptyHolderProcesses,
  );
  if (held == null || processes == null) {
    return (past ? words.reasonPtysInUsePast : words.reasonPtysInUse)(
      used,
      limit,
      percent,
    );
  }
  return (past ? words.reasonPtysInUseHeldPast : words.reasonPtysInUseHeld)(
    used,
    limit,
    percent,
    reason.program ?? words.reasonProcessGone,
    '${held.round()}',
    processes.round(),
  );
}

String _helperStallSentence(
  AppLocalizations words,
  List<RuleMeasurement> measurements,
) {
  final stood = _value(
    words,
    measurements,
    RuleMeasurementSubject.helperStall,
    RuleThresholdUnit.seconds,
  );
  if (_number(measurements, RuleMeasurementSubject.batteryCharge) == null) {
    return words.reasonHelperStalled(stood);
  }
  return words.reasonHelperStalledOnBattery(
    stood,
    _value(
      words,
      measurements,
      RuleMeasurementSubject.batteryCharge,
      RuleThresholdUnit.percentOfCharge,
    ),
  );
}

double? _number(
  List<RuleMeasurement> measurements,
  RuleMeasurementSubject subject,
) {
  for (final measured in measurements) {
    if (measured.subject == subject && measured.number != null) {
      return measured.number;
    }
  }
  return null;
}

/// The kernel's own word for how hard memory is being pressed, said in the
/// reader's language. Left through, a Russian sentence would have an English
/// noun in the middle of it, which is worse than an English sentence.
String _pressureWord(AppLocalizations words, String state) => switch (state) {
  'normal' => words.memoryPressureNormal,
  'warning' => words.memoryPressureWarning,
  'critical' => words.memoryPressureCritical,
  _ => words.memoryPressureUnknown,
};

String _thermalWord(AppLocalizations words, String state) => switch (state) {
  'nominal' => words.thermalNominal,
  'fair' => words.thermalFair,
  'serious' => words.thermalSerious,
  'critical' => words.thermalCritical,
  _ => words.memoryPressureUnknown,
};

String _watch(
  AppLocalizations words,
  DescendantWatch? watch, {
  required bool past,
}) => switch (watch) {
  DescendantWatch.working => past ? words.watchWorkingPast : words.watchWorking,
  DescendantWatch.quiet => past ? words.watchQuietPast : words.watchQuiet,
  DescendantWatch.ended ||
  null => past ? words.watchEndedPast : words.watchEnded,
};

/// Looked up by subject **and** unit: free disk space is one subject measured
/// twice, in bytes and in percent, and the sentence names both. Matching on the
/// subject alone would print the first of them twice.
String _value(
  AppLocalizations words,
  List<RuleMeasurement> measurements,
  RuleMeasurementSubject subject,
  RuleThresholdUnit unit,
) {
  for (final measured in measurements) {
    if (measured.subject != subject || measured.unit != unit) continue;
    final said = measurementValue(
      words,
      measured.unit,
      measured.number,
      measured.state,
    );
    if (said != null) return said;
  }
  return words.memoryPressureUnknown;
}

String _state(
  AppLocalizations words,
  List<RuleMeasurement> measurements,
  RuleMeasurementSubject subject,
) {
  for (final measured in measurements) {
    if (measured.subject == subject && measured.state != null) {
      return measured.state!;
    }
  }
  return words.memoryPressureUnknown;
}
