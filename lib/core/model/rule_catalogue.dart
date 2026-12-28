import '../ipc/protocol_codec.dart';
import 'protocol_values.dart';

/// How readily a rule opens an incident.
///
/// Higher means more readily. The word matters in the interface: `low` on its own
/// could as easily mean a low threshold, which is the opposite.
enum RuleSensitivity { off, low, medium, high }

/// The case's own name is the name on the wire. The table that used to stand
/// here said exactly that, one line at a time, and was read with a `!` after
/// it: a fifth level would have been a crash in the moment the owner chose it.
String sensitivityWireName(RuleSensitivity value) => value.name;

RuleSensitivity? sensitivityFromWire(Object? value) =>
    enumFromWireName(value, RuleSensitivity.values);

/// The case's own name is the name on the wire, so there is no table to keep:
/// the two sides are held to one file instead — `protocol/fixtures/threshold-units.json`.
RuleThresholdUnit unitFromWire(Object? value) =>
    enumFromWireName(value, RuleThresholdUnit.values) ??
    RuleThresholdUnit.unknown;

/// What a threshold is for.
enum RuleThresholdRole {
  opens,
  opensCritical,
  callsAgain,
  staysOpen,
  silence,
  waitsWhileWorking,
  waitsWhileIdle,
  holdsFor,
  unknown,
}

/// What a threshold is measured in.
enum RuleThresholdUnit {
  percentOfMachine,
  percentOfDisk,
  percentOfCharge,
  percentOfPtyPool,
  percentOfLimit,
  bytes,
  count,
  cores,
  seconds,
  state,
  unknown,
}

/// One number — or one state — a rule is measuring by right now.
///
/// A role, a unit and a value. The sentence is built here, because a sentence has
/// a language; the numbers come from the helper, because it is the one measuring
/// by them and an explanation that could drift from the behaviour it explains is
/// worse than none.
class RuleThreshold {
  const RuleThreshold({
    required this.role,
    required this.unit,
    this.number,
    this.state,
  });

  final RuleThresholdRole role;
  final RuleThresholdUnit unit;
  final double? number;
  final String? state;

  factory RuleThreshold.fromJson(Map<String, Object?> json) => RuleThreshold(
    // A role or a unit this build has never heard of is kept as unknown rather
    // than guessed at. The dialog leaves such a line out; inventing a sentence
    // for it would be inventing a fact.
    role:
        enumFromWireName(json['role'], RuleThresholdRole.values) ??
        RuleThresholdRole.unknown,
    unit: unitFromWire(json['unit']),
    number: (json['number'] as num?)?.toDouble(),
    state: json['state'] as String?,
  );
}

/// What a measurement is of.
enum RuleMeasurementSubject {
  machineCPU,
  memoryPressure,
  memoryUsed,
  memoryTotal,
  memoryCompressed,
  swapGrowth,
  thermalState,
  newProcesses,
  identicalDescendants,
  agentCPU,
  descendantCPU,
  forgottenProcesses,
  forgottenProcessesCPU,
  processCPU,
  hookSilence,
  diskFree,
  ptysInUse,
  ptyLimit,
  ptysHeld,
  ptyHolderProcesses,
  batteryCharge,
  lidHoldRemaining,
  sleepLength,
  helperStall,
  limitUsed,
  unknown,
}

/// One quantity behind an observation, as a fact rather than a sentence.
///
/// The helper measures and this side words it, which is what lets a measurement
/// be shown in the same units as the threshold it is judged against. Reading
/// `Opens at 1.0 GB` beside `Swap grew by 313851904 bytes` is what this exists to
/// stop.
class RuleMeasurement {
  const RuleMeasurement({
    required this.subject,
    required this.unit,
    this.number,
    this.state,
  });

  final RuleMeasurementSubject subject;
  final RuleThresholdUnit unit;
  final double? number;
  final String? state;

  factory RuleMeasurement.fromJson(
    Map<String, Object?> json,
  ) => RuleMeasurement(
    // The wire name is the case name on both sides, so it is read as one rather
    // than transcribed. The hand-written table this replaces had eleven of the
    // fourteen subjects and silently turned the other three into `unknown`: the
    // owner read «занято Неизвестно из Неизвестно» where three numbers should
    // have been, and nothing failed anywhere.
    subject:
        enumFromWireName(json['subject'], RuleMeasurementSubject.values) ??
        RuleMeasurementSubject.unknown,
    unit: unitFromWire(json['unit']),
    number: (json['number'] as num?)?.toDouble(),
    state: json['state'] as String?,
  );

  static List<RuleMeasurement> listFromJson(Object? value) => [
    for (final item in (value as List<Object?>? ?? const []))
      if (item is Map<String, Object?>) RuleMeasurement.fromJson(item),
  ];

  @override
  bool operator ==(Object other) =>
      other is RuleMeasurement &&
      other.subject == subject &&
      other.unit == unit &&
      other.number == number &&
      other.state == state;

  @override
  int get hashCode => Object.hash(subject, unit, number, state);
}

/// One rule as the helper describes it: facts only.
///
/// The sentence explaining what the rule watches is written on this side, keyed by
/// [id], because that sentence has a language and a background daemon has no notion
/// of one. What the helper must not be second-guessed on is the numbers.
class RuleDescription {
  const RuleDescription({
    required this.id,
    required this.sensitivities,
    required this.sensitivityName,
    required this.hold,
    required this.cooldown,
    this.thresholds = const [],
    this.ownNumbers = false,
    this.ownGrade,
  });

  final String id;

  /// Only the settings this panel can render. A helper offering one this build has
  /// never heard of is not an error worth showing — it is simply not offered here.
  final List<RuleSensitivity> sensitivities;

  /// Kept as written. A level this build cannot name still has to be shown as
  /// something rather than silently read as a level it is not.
  final String sensitivityName;

  final Duration hold;
  final Duration cooldown;

  /// What the rule is measuring by at the setting it runs at. Empty when it is
  /// off, because a rule that is off is measuring by nothing.
  final List<RuleThreshold> thresholds;

  /// Whether the owner named numbers of it over the grade's (task 563).
  /// A helper from before them never says so.
  final bool ownNumbers;

  /// The grade those numbers stand on, for turning the rule on with them.
  final RuleSensitivity? ownGrade;

  /// Whether it is judged by them now: off, it is judged by nothing.
  bool get runsByOwnNumbers => ownNumbers && sensitivity != RuleSensitivity.off;

  RuleSensitivity? get sensitivity => sensitivityFromWire(sensitivityName);

  /// The same rule running at [value], measuring by the same thresholds
  /// until the helper says the new ones.
  RuleDescription runningAt(RuleSensitivity value) =>
      _with(sensitivityName: sensitivityWireName(value));

  /// The same rule without the owner's numbers.
  RuleDescription get withoutOwnNumbers => _with(ownNumbers: false);

  RuleDescription _with({String? sensitivityName, bool? ownNumbers}) =>
      RuleDescription(
        id: id,
        sensitivities: sensitivities,
        sensitivityName: sensitivityName ?? this.sensitivityName,
        hold: hold,
        cooldown: cooldown,
        thresholds: thresholds,
        ownNumbers: ownNumbers ?? this.ownNumbers,
        ownGrade: ownGrade,
      );

  factory RuleDescription.fromJson(
    Map<String, Object?> json,
  ) => RuleDescription(
    id: requiredString(json, 'id'),
    sensitivities: [
      for (final value in (json['sensitivities'] as List<Object?>? ?? const []))
        ?sensitivityFromWire(value),
    ],
    sensitivityName: requiredString(json, 'sensitivity'),
    hold: Duration(seconds: requiredDouble(json, 'hold_seconds').round()),
    cooldown: Duration(
      seconds: requiredDouble(json, 'cooldown_seconds').round(),
    ),
    thresholds: [
      for (final value in (json['thresholds'] as List<Object?>? ?? const []))
        if (value is Map<String, Object?>) RuleThreshold.fromJson(value),
    ],
    ownNumbers: json['own_numbers'] == true,
    ownGrade: sensitivityFromWire(json['own_grade']),
  );
}

/// Where the machine's load stops being ordinary, by the rule that watches it.
///
/// Two numbers from `host_cpu_sustained` at the setting it runs at: below
/// [retain] the rule is quiet, between the two it would hold an incident open,
/// above [trigger] it would open one if the load held. The chart colours its
/// height by these, so the chart is red exactly where the rule would speak.
class LoadBands {
  const LoadBands({required this.retain, required this.trigger});

  final double retain;
  final double trigger;

  /// The rule's medium setting, used until the helper has said what it runs at.
  static const fallback = LoadBands(retain: 75, trigger: 85);

  /// The bands the catalogue states, or nothing when it does not state both.
  static LoadBands? of(List<RuleDescription> rules) {
    for (final rule in rules) {
      if (rule.id != 'host_cpu_sustained') continue;
      double? number(RuleThresholdRole role) {
        for (final threshold in rule.thresholds) {
          if (threshold.role == role &&
              threshold.unit == RuleThresholdUnit.percentOfMachine) {
            return threshold.number;
          }
        }
        return null;
      }

      final retain = number(RuleThresholdRole.staysOpen);
      final trigger = number(RuleThresholdRole.opens);
      if (retain == null || trigger == null || retain > trigger) return null;
      return LoadBands(retain: retain, trigger: trigger);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is LoadBands && other.retain == retain && other.trigger == trigger;

  @override
  int get hashCode => Object.hash(retain, trigger);

  @override
  String toString() => 'LoadBands($retain, $trigger)';
}
