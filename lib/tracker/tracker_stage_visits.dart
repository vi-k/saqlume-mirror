/// The stays of an item on its stages and an epic's rows of its tasks, as
/// the helper's answer about one item carries them for the card of a stage
/// (task 322): `stage_visits` and `epic_tasks`.
library;

/// How a gate was passed: by the owner's press, by their words, by the
/// item's close, or on its own in mode auto.
enum TrackerGatePass {
  pressed,
  words,
  closed,
  auto;

  static TrackerGatePass? tryParse(Object? value) => switch (value) {
    'pressed' => pressed,
    'words' => words,
    'closed' => closed,
    'auto' => auto,
    _ => null,
  };
}

/// What a session said of a stage it left or handed over, and when.
typedef TrackerStageSaid = ({DateTime at, String text});

/// A file put into the item during a stay, and when.
typedef TrackerStageFile = ({DateTime at, String name});

/// A step back to a stage: from which, by whom, with the owner's words.
final class TrackerStageBack {
  const TrackerStageBack({
    required this.at,
    this.from,
    this.byOwner = false,
    this.words = const [],
  });

  static TrackerStageBack? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final at = _moment(json['at']);
    if (at == null) return null;
    return TrackerStageBack(
      at: at,
      from: json['from'] as String?,
      byOwner: json['by_owner'] == true,
      words: List.unmodifiable([
        for (final word in json['words'] as List<Object?>? ?? const [])
          if (word is String) word,
      ]),
    );
  }

  final DateTime at;

  /// The stage it came back from; none when the feed does not say it.
  final String? from;
  final bool byOwner;
  final List<String> words;
}

/// The verdict of a finding of a round of review.
enum TrackerFindingVerdict { defect, notDefect, unconfirmed }

/// The severity a judge gave a defect (task 322), on the owner's
/// «бери critical/important/minor» (2026-12-14).
enum TrackerFindingSeverity { critical, important, minor }

/// One finding of a round as the helper read it.
final class TrackerRoundFinding {
  const TrackerRoundFinding({
    required this.title,
    required this.verdict,
    required this.fate,
    this.rule,
    this.severity,
    this.fromFix = false,
  });

  static TrackerRoundFinding? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final title = json['title'];
    final verdict = switch (json['verdict']) {
      'defect' => TrackerFindingVerdict.defect,
      'not_defect' => TrackerFindingVerdict.notDefect,
      'unconfirmed' => TrackerFindingVerdict.unconfirmed,
      _ => null,
    };
    if (title is! String || verdict == null) return null;
    return TrackerRoundFinding(
      title: title,
      verdict: verdict,
      fate: json['fate'] as String? ?? '',
      rule: json['rule'] as String?,
      severity: switch (json['severity']) {
        // p1 and p2 from a helper of the scale before.
        'critical' || 'p1' => TrackerFindingSeverity.critical,
        'important' || 'p2' => TrackerFindingSeverity.important,
        'minor' => TrackerFindingSeverity.minor,
        _ => null,
      },
      fromFix: json['from_fix'] == true,
    );
  }

  final String title;
  final TrackerFindingVerdict verdict;

  /// What became of it: `fix`, `task`, `offer` or `none`.
  final String fate;

  /// The point of the bar that decided it; none when none did.
  final String? rule;

  /// A defect's severity; none for any other verdict and for one written
  /// before task 322.
  final TrackerFindingSeverity? severity;

  /// A fix of an earlier round brought it in.
  final bool fromFix;
}

/// A round of review of a stay: its result, or why there was none.
final class TrackerVisitRound {
  const TrackerVisitRound({
    required this.at,
    this.round,
    this.reviewer,
    this.corrected = false,
    this.models = const {},
    this.findings = const [],
    this.noRound,
  });

  static TrackerVisitRound? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final at = _moment(json['at']);
    if (at == null) return null;
    return TrackerVisitRound(
      at: at,
      round: (json['round'] as num?)?.toInt(),
      reviewer: json['reviewer'] as String?,
      corrected: json['corrected'] == true,
      models: Map.unmodifiable({
        for (final MapEntry(:key, :value)
            in (json['models'] as Map<String, Object?>? ?? const {}).entries)
          if (value is String) key: value,
      }),
      findings: List.unmodifiable([
        for (final finding in json['findings'] as List<Object?>? ?? const [])
          ?TrackerRoundFinding.tryFromJson(finding),
      ]),
      noRound: json['no_round'] as String?,
    );
  }

  final DateTime at;

  /// Its number; none for a round that was none ([noRound]).
  final int? round;
  final String? reviewer;

  /// Handed again after a verdict or a fate changed.
  final bool corrected;

  /// The models by their part: `reviewer`, `effort`, `judge`, `author`.
  final Map<String, String> models;
  final List<TrackerRoundFinding> findings;

  /// Why the round begun was none.
  final String? noRound;

  /// How many defects of severity [severity]; none, those without one.
  int defects(TrackerFindingSeverity? severity) => findings
      .where(
        (finding) =>
            finding.verdict == TrackerFindingVerdict.defect &&
            finding.severity == severity,
      )
      .length;

  /// How many findings of [verdict].
  int count(TrackerFindingVerdict verdict) =>
      findings.where((finding) => finding.verdict == verdict).length;

  /// How many findings a fix brought in.
  int get fromFix => findings.where((finding) => finding.fromFix).length;
}

/// One stay of an item on a stage: from its entering to its leaving.
final class TrackerStageVisit {
  const TrackerStageVisit({
    required this.stage,
    required this.entered,
    this.left,
    this.away = Duration.zero,
    this.handovers = 0,
    this.waited = Duration.zero,
    this.waitingSince,
    this.passed,
    this.outcomes = const [],
    this.files = const [],
    this.cameBack,
    this.reworks = const [],
    this.rounds = const [],
  });

  static TrackerStageVisit? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final stage = json['stage'];
    final entered = _moment(json['entered']);
    if (stage is! String || entered == null) return null;
    return TrackerStageVisit(
      stage: stage,
      entered: entered,
      left: _moment(json['left']),
      away: _seconds(json['away']),
      handovers: (json['handovers'] as num?)?.toInt() ?? 0,
      waited: _seconds(json['waited']),
      waitingSince: _moment(json['waiting_since']),
      passed: TrackerGatePass.tryParse(json['passed']),
      outcomes: List.unmodifiable([
        for (final said in json['outcomes'] as List<Object?>? ?? const [])
          if (said case {'at': final Object at, 'text': final String text})
            if (_moment(at) case final at?) (at: at, text: text),
      ]),
      files: List.unmodifiable([
        for (final file in json['files'] as List<Object?>? ?? const [])
          if (file case {'at': final Object at, 'name': final String name})
            if (_moment(at) case final at?) (at: at, name: name),
      ]),
      cameBack: TrackerStageBack.tryFromJson(json['came_back']),
      reworks: List.unmodifiable([
        for (final back in json['reworks'] as List<Object?>? ?? const [])
          ?TrackerStageBack.tryFromJson(back),
      ]),
      rounds: List.unmodifiable([
        for (final round in json['rounds'] as List<Object?>? ?? const [])
          ?TrackerVisitRound.tryFromJson(round),
      ]),
    );
  }

  /// The stays of an answer's `stage_visits`, in their order; a stay this
  /// build cannot read is passed over. None when the answer has none.
  static List<TrackerStageVisit> listFromJson(Object? json) =>
      List.unmodifiable([
        for (final visit in json as List<Object?>? ?? const [])
          ?tryFromJson(visit),
      ]);

  final String stage;
  final DateTime entered;

  /// Its leaving; none while the item stays on it.
  final DateTime? left;

  /// The time its task was closed during the stay: a task closed on the
  /// stage and reopened goes on with the same stay.
  final Duration away;

  /// How often the stay was handed over to the owner.
  final int handovers;

  /// How long the stay waited for the owner.
  final Duration waited;

  /// The wait for the owner going on now; none when none is.
  final DateTime? waitingSince;

  /// How its gate was passed; none for a stage that is no gate or not
  /// passed yet.
  final TrackerGatePass? passed;
  final List<TrackerStageSaid> outcomes;
  final List<TrackerStageFile> files;

  /// The step back that began this stay; none for a stay come forward.
  final TrackerStageBack? cameBack;

  /// The owner's words to redo it said during the stay.
  final List<TrackerStageBack> reworks;
  final List<TrackerVisitRound> rounds;
}

/// One row of an epic's tasks for its card «Work» (task 322).
final class TrackerEpicTaskRow {
  const TrackerEpicTaskRow({
    required this.number,
    required this.title,
    required this.status,
    this.stage,
    this.archived = false,
    this.rounds = 0,
    this.returns = 0,
    this.critical = 0,
    this.important = 0,
    this.minor = 0,
    this.unrated = 0,
    this.notDefect = 0,
    this.unconfirmed = 0,
    this.fromFix = 0,
  });

  static TrackerEpicTaskRow? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final number = json['number'];
    final title = json['title'];
    if (number is! num || title is! String) return null;
    int count(String key) => (json[key] as num?)?.toInt() ?? 0;
    return TrackerEpicTaskRow(
      number: number.toInt(),
      title: title,
      status: json['status'] as String? ?? '',
      stage: json['stage'] as String?,
      archived: json['archived'] == true,
      rounds: count('rounds'),
      returns: count('returns'),
      // p1 and p2 from a helper of the scale before.
      critical: count('critical') + count('p1'),
      important: count('important') + count('p2'),
      minor: count('minor'),
      unrated: count('unrated'),
      notDefect: count('not_defect'),
      unconfirmed: count('unconfirmed'),
      fromFix: count('from_fix'),
    );
  }

  /// The rows of an answer's `epic_tasks`; none when it has none.
  static List<TrackerEpicTaskRow> listFromJson(Object? json) =>
      List.unmodifiable([
        for (final row in json as List<Object?>? ?? const []) ?tryFromJson(row),
      ]);

  final int number;
  final String title;
  final String status;
  final String? stage;
  final bool archived;
  final int rounds;
  final int returns;
  final int critical;
  final int important;
  final int minor;

  /// Defects written before task 322, without a severity.
  final int unrated;
  final int notDefect;
  final int unconfirmed;
  final int fromFix;
}

DateTime? _moment(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

Duration _seconds(Object? value) => value is num
    ? Duration(milliseconds: (value * 1000).round())
    : Duration.zero;
