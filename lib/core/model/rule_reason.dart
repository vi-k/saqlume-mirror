import 'protocol_values.dart';

/// Why a rule spoke.
///
/// A closed vocabulary rather than a finished sentence: the sentence has a
/// language, and the same incident is read here and sent to Telegram by a helper
/// that has no notion of one. Both build their own out of this and the facts
/// beside it.
///
/// The list is held to `protocol/fixtures/reasons.json` from both sides, because
/// there are now two tables of sentences and two copies of one piece of
/// knowledge drift apart at the first edit.
enum RuleReasonCode {
  hostCPUBusy,
  memoryPressure,
  swapGrowthUnavailable,
  swapGrew,
  swapPressureEased,
  swapGrowthSlowed,
  thermalState,
  newProcessCountUnavailable,
  processBurst,
  identicalDescendants,
  agentTreeGone,
  hookEvidenceUnavailable,
  agentLoopSuspected,
  agentSessionGone,
  forgottenDescendant,
  processGone,
  stuckProcessHolding,
  stuckProcessReleased,
  diskFree,
  ptysInUse,
  lidHoldBatteryLow,
  lidHoldTimeRunningOut,
  lidHoldReleasedOnBattery,
  lidHoldReleasedOnHeat,
  lidHoldReleasedOnTime,
  lidHoldSteady,
  networkGone,
  networkGoneWithLidClosed,
  networkBack,
  networkBackAfterLidClosed,
  lidHoldBrokenByClamshell,
  lidHoldBroken,
  lidHoldAtRiskFromCharger,
  helperStalled,
  helperAnswering,
  batteryLow,
  batteryOnCharger,
  lowPowerModeOn,
  lowPowerModeOff,
  limitLow,
  limitReset,
  limitEased,
  alertTurnedOff,
}

/// Who, if anyone, is still waiting for what a process produces.
enum DescendantWatch { working, quiet, ended }

/// Why a rule spoke, with the words its sentence quotes.
///
/// Flat, and read exactly as the helper writes it. The numbers travel beside it
/// as measurements; these are not numbers — a program name is the subject of the
/// sentence, not a quantity.
class RuleReason {
  const RuleReason({
    required this.code,
    this.program,
    this.directory,
    this.session,
    this.watch,
    this.minutes,
    this.sleeps,
    this.limit,
    this.until,
  });

  final RuleReasonCode code;
  final String? program;
  final String? directory;

  /// The agent session the sentence is about, by the word its row in the panel
  /// went by when the rule spoke. Absent on a reason about no one session, and
  /// on one written before the helper carried it.
  final String? session;
  final DescendantWatch? watch;
  final int? minutes;

  /// Whether letting the lid go puts the machine to sleep (Linux, task 113):
  /// Plasma leaves a shut lid alone at an external screen. `null` where the
  /// helper does not say, the Mac's case.
  final bool? sleeps;

  /// Which limit the sentence is about, for the reasons about limits of
  /// Claude and codex (task 446): `five_hour`, `seven_day` or
  /// `model:<name>`. Whose it is stands in [program]: a login's word, Claude
  /// or Codex; nobody for Claude's shared login beside others.
  final String? limit;

  /// When that limit resets, where the helper knows.
  final DateTime? until;

  /// A reason from a later build reads as no reason rather than failing the
  /// snapshot: the incident then shows the sentence the helper stored with it,
  /// which is what an incident written before reasons existed shows too.
  static RuleReason? fromJson(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final code = _code(value['code']);
    if (code == null) return null;
    return RuleReason(
      code: code,
      program: value['program'] as String?,
      directory: value['directory'] as String?,
      session: value['session'] as String?,
      watch: _watch(value['watch']),
      minutes: (value['minutes'] as num?)?.toInt(),
      sleeps: value['sleeps'] as bool?,
      limit: value['limit'] as String?,
      until: switch (value['until']) {
        final num seconds => DateTime.fromMillisecondsSinceEpoch(
          (seconds * 1000).round(),
          isUtc: true,
        ),
        _ => null,
      },
    );
  }

  static RuleReasonCode? _code(Object? value) =>
      enumFromWireName(value, RuleReasonCode.values);

  static DescendantWatch? _watch(Object? value) =>
      enumFromWireName(value, DescendantWatch.values);

  @override
  bool operator ==(Object other) =>
      other is RuleReason &&
      other.code == code &&
      other.program == program &&
      other.directory == directory &&
      other.session == session &&
      other.watch == watch &&
      other.minutes == minutes &&
      other.sleeps == sleeps &&
      other.limit == limit &&
      other.until == until;

  @override
  int get hashCode => Object.hash(
    code,
    program,
    directory,
    session,
    watch,
    minutes,
    sleeps,
    limit,
    until,
  );
}
