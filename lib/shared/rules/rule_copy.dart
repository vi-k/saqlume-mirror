import '../../app/formatting.dart';
import '../../core/model/rule_catalogue.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';

/// What each rule means, in words.
///
/// The helper owns the facts and this side owns the sentences, because a sentence
/// has a language and a background daemon has no notion of one. Keyed by the same
/// identifiers the helper reports; `protocol/fixtures/rules.json` holds both halves
/// to the same list, so a rule added on one side and forgotten here fails a test
/// rather than reaching the owner as an alert nothing explains.
class RuleCopy {
  const RuleCopy({required this.title, required this.watches});

  /// A name the owner can recognise, rather than the identifier on the wire.
  final String title;

  /// What the rule is looking at, and why that is the thing worth looking at.
  final String watches;
}

/// What each rule means, in the language the owner reads.
///
/// A function rather than a constant map: the words come from the catalogue now,
/// and the catalogue is chosen per build of the widget tree.
///
/// Built once per catalogue and kept. A dozen entries is nothing to build, and
/// this was building them for every row of every repaint — on the alerts page,
/// up to fifty-one times over, five seconds apart, and twice more inside one
/// explanation dialog. The catalogue is the key: the framework hands out the
/// same instance while the language stands still, so a change of language
/// builds the table again and nothing else does.
Map<String, RuleCopy> ruleCopy(AppLocalizations words) {
  final remembered = _remembered;
  if (remembered != null && identical(remembered.$1, words)) {
    return remembered.$2;
  }
  // Unmodifiable because it is now shared rather than made fresh for each
  // reader: one caller sorting or stripping it in place would be doing it to
  // everyone.
  final built = Map<String, RuleCopy>.unmodifiable(_ruleCopy(words));
  _remembered = (words, built);
  return built;
}

(AppLocalizations, Map<String, RuleCopy>)? _remembered;

Map<String, RuleCopy> _ruleCopy(AppLocalizations words) => {
  'host_cpu_sustained': RuleCopy(
    title: words.ruleHostCpuSustainedTitle,
    watches: words.ruleHostCpuSustainedWatches,
  ),
  'memory_pressure': RuleCopy(
    title: words.ruleMemoryPressureTitle,
    watches: words.ruleMemoryPressureWatches,
  ),
  'swap_growth': RuleCopy(
    title: words.ruleSwapGrowthTitle,
    watches: words.ruleSwapGrowthWatches,
  ),
  'thermal_pressure': RuleCopy(
    title: words.ruleThermalPressureTitle,
    watches: words.ruleThermalPressureWatches,
  ),
  'process_burst': RuleCopy(
    title: words.ruleProcessBurstTitle,
    watches: words.ruleProcessBurstWatches,
  ),
  'identical_descendants': RuleCopy(
    title: words.ruleIdenticalDescendantsTitle,
    watches: words.ruleIdenticalDescendantsWatches,
  ),
  'suspected_agent_loop': RuleCopy(
    title: words.ruleSuspectedAgentLoopTitle,
    watches: words.ruleSuspectedAgentLoopWatches,
  ),
  'forgotten_descendant': RuleCopy(
    title: words.ruleForgottenDescendantTitle,
    watches: words.ruleForgottenDescendantWatches,
  ),
  'stuck_process': RuleCopy(
    title: words.ruleStuckProcessTitle,
    watches: words.ruleStuckProcessWatches,
  ),
  'low_disk_space': RuleCopy(
    title: words.ruleLowDiskSpaceTitle,
    watches: words.ruleLowDiskSpaceWatches,
  ),
  'pty_pool_low': RuleCopy(
    title: words.rulePtyPoolLowTitle,
    watches: words.rulePtyPoolLowWatches,
  ),
  'lid_hold_ending': RuleCopy(
    title: words.ruleLidHoldEndingTitle,
    watches: keysAreLinux
        ? words.ruleLidHoldEndingWatchesLinux
        : words.ruleLidHoldEndingWatches,
  ),
  'network_gone': RuleCopy(
    title: words.ruleNetworkGoneTitle,
    watches: keysAreLinux
        ? words.ruleNetworkGoneWatchesLinux
        : words.ruleNetworkGoneWatches,
  ),
  'helper_stalled': RuleCopy(
    title: words.ruleHelperStalledTitle,
    watches: keysAreLinux
        ? words.ruleHelperStalledWatchesLinux
        : words.ruleHelperStalledWatches,
  ),
  'lid_hold_broken': RuleCopy(
    title: words.ruleLidHoldBrokenTitle,
    watches: keysAreLinux
        ? words.ruleLidHoldBrokenWatchesLinux
        : words.ruleLidHoldBrokenWatches,
  ),
  'lid_hold_at_risk': RuleCopy(
    title: words.ruleLidHoldAtRiskTitle,
    watches: words.ruleLidHoldAtRiskWatches,
  ),
  'battery_low': RuleCopy(
    title: words.ruleBatteryLowTitle,
    watches: keysAreLinux
        ? words.ruleBatteryLowWatchesLinux
        : words.ruleBatteryLowWatches,
  ),
  'low_power_mode': RuleCopy(
    title: words.ruleLowPowerModeTitle,
    watches: words.ruleLowPowerModeWatches,
  ),
  'limit_low': RuleCopy(
    title: words.ruleLimitLowTitle,
    watches: words.ruleLimitLowWatches,
  ),
};

/// What each setting is called where the owner chooses it.
String sensitivityLabel(AppLocalizations words, RuleSensitivity value) =>
    switch (value) {
      RuleSensitivity.off => words.sensitivityOff,
      RuleSensitivity.low => words.sensitivityLow,
      RuleSensitivity.medium => words.sensitivityMedium,
      RuleSensitivity.high => words.sensitivityHigh,
    };

/// Everything [rule] is judged by now: its thresholds, and how long the
/// condition has to hold.
List<String> ruleNumbers(AppLocalizations words, RuleDescription rule) => [
  ...thresholdSentences(words, rule.thresholds),
  if (rule.hold > Duration.zero &&
      !rule.thresholds.any(_saysItsWait(rule.hold)))
    words.explanationHold(formatSetDuration(words, rule.hold)),
];

/// Whether a threshold says how long the condition has to hold, and [hold] on
/// top of it would be the same again, or for a rule with two waits a third.
bool Function(RuleThreshold) _saysItsWait(Duration hold) =>
    (threshold) => switch (threshold.role) {
      RuleThresholdRole.holdsFor ||
      RuleThresholdRole.waitsWhileWorking ||
      RuleThresholdRole.waitsWhileIdle => true,
      RuleThresholdRole.opens =>
        threshold.unit == RuleThresholdUnit.seconds &&
            threshold.number == hold.inSeconds,
      _ => false,
    };

/// The lines that say what a rule is measuring by right now.
///
/// One line per role, because a role can carry more than one fact: free space
/// runs out as bytes and as a share of the disk at once, and either one opens the
/// incident. A critical mark by a measure the usual one has not may be the
/// higher of the two, on a large disk, and the helper waits for the usual one
/// then: the line says so. A role or a unit this build cannot name is left out rather than
/// rendered as a token — a sentence with a raw word in it reads as a bug, and
/// inventing words for it would be inventing facts.
List<String> thresholdSentences(
  AppLocalizations words,
  List<RuleThreshold> thresholds,
) {
  final byRole = <RuleThresholdRole, List<String>>{};
  final order = <RuleThresholdRole>[];
  for (final threshold in thresholds) {
    final value = _thresholdValue(words, threshold);
    if (value == null) continue;
    if (!byRole.containsKey(threshold.role)) order.add(threshold.role);
    byRole.putIfAbsent(threshold.role, () => []).add(value);
  }
  final states = {
    for (final threshold in thresholds)
      if (threshold.unit == RuleThresholdUnit.state) threshold.role,
  };
  Set<RuleThresholdUnit> units(RuleThresholdRole role) => {
    for (final threshold in thresholds)
      if (threshold.role == role) threshold.unit,
  };
  final usual = units(RuleThresholdRole.opens);
  final waits =
      usual.isNotEmpty &&
      !usual.containsAll(units(RuleThresholdRole.opensCritical));
  return [
    for (final role in order)
      if ((role == RuleThresholdRole.opensCritical && waits
              ? words.thresholdOpensCriticalNotBefore('{}')
              : _roleSentence(words, role, isState: states.contains(role)))
          case final phrase?)
        phrase.replaceFirst('{}', byRole[role]!.reduce(words.thresholdEither)),
  ];
}

/// A threshold that is a state does not read like one that is a number: nothing
/// "opens at warning", it opens once the state is warning.
String? _roleSentence(
  AppLocalizations words,
  RuleThresholdRole role, {
  required bool isState,
}) => switch ((role, isState)) {
  (RuleThresholdRole.opens, false) => words.thresholdOpensAt('{}'),
  (RuleThresholdRole.opens, true) => words.thresholdOpensState('{}'),
  (RuleThresholdRole.opensCritical, false) => words.thresholdOpensCriticalAt(
    '{}',
  ),
  (RuleThresholdRole.opensCritical, true) => words.thresholdOpensCriticalState(
    '{}',
  ),
  (RuleThresholdRole.callsAgain, _) => words.thresholdCallsAgainAt('{}'),
  (RuleThresholdRole.staysOpen, _) => words.thresholdStaysOpen('{}'),
  (RuleThresholdRole.silence, _) => words.thresholdSilence('{}'),
  // Which wait is in force is what the reader needs, not just how long it is:
  // the same process burning is worth an hour of patience while its session
  // works and ten minutes once nobody is watching it.
  (RuleThresholdRole.waitsWhileWorking, _) => words.thresholdWaitsWorking('{}'),
  (RuleThresholdRole.waitsWhileIdle, _) => words.thresholdWaitsIdle('{}'),
  // "Without a break" is the whole rule: a build takes more than this and lets
  // go, and letting go is what tells the two apart.
  (RuleThresholdRole.holdsFor, _) => words.thresholdHoldsFor('{}'),
  (RuleThresholdRole.unknown, _) => null,
};

String? _thresholdValue(AppLocalizations words, RuleThreshold threshold) {
  // What was set is said to the last digit of it, a measurement as closely as
  // it is read.
  final value = switch ((threshold.unit, threshold.number)) {
    (RuleThresholdUnit.bytes, final number?) => formatSetBytes(
      words,
      number.round(),
    ),
    // Where an alert ends is a fifth above where it comes: 8.4% for 7%.
    (RuleThresholdUnit.percentOfDisk, final number?) => formatSetPercent(
      number,
    ),
    // A budget nobody set says nothing: the lid's, held without an end.
    (RuleThresholdUnit.seconds, 0) => null,
    (RuleThresholdUnit.seconds, final number?) => formatSetDuration(
      words,
      Duration(seconds: number.round()),
    ),
    (final unit, final number) => unitText(
      words,
      unit,
      number,
      threshold.state,
    ),
  };
  if (value == null) return null;
  // A threshold stands alone in its sentence, so a bare percentage in it would
  // not say a percentage of what. A measurement is read inside a phrase that
  // already says — "585 GB / 63.1% free" — and repeating it there would be noise.
  return switch (threshold.unit) {
    RuleThresholdUnit.percentOfDisk => words.thresholdOfTheDisk(value),
    RuleThresholdUnit.percentOfCharge => words.thresholdOfTheCharge(value),
    RuleThresholdUnit.percentOfPtyPool => words.thresholdOfThePtyPool(value),
    RuleThresholdUnit.percentOfLimit => words.thresholdOfTheLimit(value),
    _ => value,
  };
}

/// The bare reading, with no noun naming what it is of.
///
/// A rule's sentence supplies that noun itself — «47% of a core» is the
/// phrase's business, not the number's — while a threshold stands alone and
/// needs one. Both round the same way, which is the whole point: the reader is
/// meant to compare them.
String? measurementValue(
  AppLocalizations words,
  RuleThresholdUnit unit,
  double? number,
  String? state,
) {
  if (unit == RuleThresholdUnit.state) return state;
  if (number == null) return null;
  return switch (unit) {
    RuleThresholdUnit.percentOfMachine => formatMachineCPU(number),
    RuleThresholdUnit.percentOfDisk => formatMachineCPU(number),
    // A share of the charge, rounded the way every other percentage here rounds.
    RuleThresholdUnit.percentOfCharge => formatMachineCPU(number),
    RuleThresholdUnit.percentOfPtyPool => formatMachineCPU(number),
    RuleThresholdUnit.percentOfLimit => formatMachineCPU(number),
    RuleThresholdUnit.bytes => formatBytes(words, number.round()),
    RuleThresholdUnit.count => number.round().toString(),
    // A share of one core, as the alert says it and as `top` prints it. Stated as
    // cores, the threshold could not be compared with either without dividing.
    RuleThresholdUnit.cores => formatCoreShare(number),
    RuleThresholdUnit.seconds => formatDuration(
      words,
      Duration(seconds: number.round()),
    ),
    RuleThresholdUnit.state || RuleThresholdUnit.unknown => null,
  };
}

/// The same reading with the noun a threshold needs to stand alone.
String? unitText(
  AppLocalizations words,
  RuleThresholdUnit unit,
  double? number,
  String? state,
) {
  final value = measurementValue(words, unit, number, state);
  if (value == null) return null;
  return switch (unit) {
    RuleThresholdUnit.percentOfMachine => words.ofTheMachine(value),
    RuleThresholdUnit.cores => words.ofACore(value),
    _ => value,
  };
}

/// What an incident measured, in words and in the units its thresholds are shown
/// in.
///
/// The helper sends the numbers and this side says them, which is what stops a
/// threshold reading `1.0 GB` beside evidence reading `313851904 bytes`. A
/// subject this build cannot name is left out rather than rendered as a token.
String measurementSentence(
  AppLocalizations words,
  List<RuleMeasurement> measurements,
) {
  final bySubject = <RuleMeasurementSubject, List<String>>{};
  final order = <RuleMeasurementSubject>[];
  for (final measured in measurements) {
    final value = unitText(
      words,
      measured.unit,
      measured.number,
      measured.state,
    );
    if (value == null) continue;
    if (!bySubject.containsKey(measured.subject)) order.add(measured.subject);
    bySubject.putIfAbsent(measured.subject, () => []).add(value);
  }
  final parts = <String>[
    for (final subject in order)
      ?_subjectSentence(words, subject, bySubject[subject]!.join(' / ')),
  ];
  return parts.join('; ');
}

/// The finished phrase rather than a template with a hole in it: a placeholder
/// the catalogue does not know is an ICU error, and a hole punched by hand is
/// one the catalogue cannot check.
String? _subjectSentence(
  AppLocalizations words,
  RuleMeasurementSubject subject,
  String value,
) => switch (subject) {
  RuleMeasurementSubject.machineCPU => words.subjectMachineCPU(value),
  RuleMeasurementSubject.memoryPressure => words.subjectMemoryPressure(value),
  RuleMeasurementSubject.memoryUsed => words.subjectMemoryUsed(value),
  RuleMeasurementSubject.memoryTotal => words.subjectMemoryTotal(value),
  RuleMeasurementSubject.memoryCompressed => words.subjectMemoryCompressed(
    value,
  ),
  RuleMeasurementSubject.swapGrowth => words.subjectSwapGrowth(value),
  RuleMeasurementSubject.thermalState => words.subjectThermalState(value),
  RuleMeasurementSubject.newProcesses => words.subjectNewProcesses(value),
  RuleMeasurementSubject.identicalDescendants =>
    words.subjectIdenticalDescendants(value),
  RuleMeasurementSubject.agentCPU => words.subjectAgentCPU(value),
  // One process is one process whether it came out of a tree or out of nothing:
  // which rule is judging it is said by the rule, not by the measurement.
  RuleMeasurementSubject.descendantCPU ||
  RuleMeasurementSubject.processCPU => words.subjectDescendantCPU(value),
  // Several copies said as one incident: how many, and what they held
  // together. Not «the process was using» — the sum is no one process's.
  RuleMeasurementSubject.forgottenProcesses => words.subjectForgottenProcesses(
    value,
  ),
  RuleMeasurementSubject.forgottenProcessesCPU =>
    words.subjectForgottenProcessesCPU(value),
  RuleMeasurementSubject.hookSilence => words.subjectHookSilence(value),
  RuleMeasurementSubject.diskFree => words.subjectDiskFree(value),
  RuleMeasurementSubject.ptysInUse => words.subjectPtysInUse(value),
  RuleMeasurementSubject.ptyLimit => words.subjectPtyLimit(value),
  RuleMeasurementSubject.ptysHeld => words.subjectPtysHeld(value),
  RuleMeasurementSubject.ptyHolderProcesses => words.subjectPtyHolderProcesses(
    value,
  ),
  RuleMeasurementSubject.batteryCharge => words.subjectBatteryCharge(value),
  RuleMeasurementSubject.lidHoldRemaining => words.subjectLidHoldRemaining(
    value,
  ),
  RuleMeasurementSubject.sleepLength => words.subjectSleepLength(value),
  RuleMeasurementSubject.helperStall => words.subjectHelperStall(value),
  RuleMeasurementSubject.limitUsed => words.subjectLimitUsed(value),
  // A subject this build cannot name is left out rather than rendered as a
  // token: a sentence with a raw word in it reads as a bug.
  RuleMeasurementSubject.unknown => null,
};
