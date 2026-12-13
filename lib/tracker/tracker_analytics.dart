/// The analytics of a project's tracker as `tracker_analytics` answers
/// them (task 269): what review, the bar, the gates, the offers and the
/// times came to over a period and the one before it, the rows over steps
/// of time, the changes along it and the reviewers. See task 269's
/// `design.md`, parts 3 and 4.
library;

/// The period the page asks: the last 7 or 30 days, all time, or from a
/// change ([since]) to now.
final class TrackerAnalyticsAsk {
  const TrackerAnalyticsAsk.days(int this.days) : since = null;
  const TrackerAnalyticsAsk.all() : days = null, since = null;
  const TrackerAnalyticsAsk.since(DateTime this.since) : days = null;

  final int? days;
  final DateTime? since;

  /// The request's payload past the project.
  Map<String, Object?> get payload => switch (since) {
    final since? => {'since': since.toUtc().toIso8601String()},
    null => {'days': days},
  };

  /// The same period: the same moment, whatever zone it is written in.
  @override
  bool operator ==(Object other) =>
      other is TrackerAnalyticsAsk &&
      other.days == days &&
      other.since?.microsecondsSinceEpoch == since?.microsecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(days, since?.microsecondsSinceEpoch);

  @override
  String toString() => 'TrackerAnalyticsAsk($payload)';
}

int _int(Object? value) => (value as num?)?.toInt() ?? 0;

double? _double(Object? value) => (value as num?)?.toDouble();

DateTime? _moment(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

String _string(Object? value) => value is String ? value : '';

List<int> _items(Object? value) => List.unmodifiable([
  for (final item in (value as List<Object?>? ?? const []))
    if (item is num) item.toInt(),
]);

List<Map<String, Object?>> _objects(Object? value) => [
  for (final item in (value as List<Object?>? ?? const []))
    if (item is Map<String, Object?>) item,
];

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : const {};

/// A number with the tasks behind it, the newest first.
final class TrackerAnalyticsCount {
  const TrackerAnalyticsCount({this.count = 0, this.items = const []});

  factory TrackerAnalyticsCount.fromJson(Object? json) {
    final fields = _object(json);
    return TrackerAnalyticsCount(
      count: _int(fields['count']),
      items: _items(fields['items']),
    );
  }

  static const none = TrackerAnalyticsCount();

  final int count;
  final List<int> items;
}

/// [hits] of [cases], with the tasks of the cases.
final class TrackerAnalyticsShare {
  const TrackerAnalyticsShare({
    this.hits = 0,
    this.cases = 0,
    this.items = const [],
  });

  factory TrackerAnalyticsShare.fromJson(Object? json) {
    final fields = _object(json);
    return TrackerAnalyticsShare(
      hits: _int(fields['hits']),
      cases: _int(fields['cases']),
      items: _items(fields['items']),
    );
  }

  final int hits;
  final int cases;
  final List<int> items;

  /// The share, none of no cases.
  double? get value => cases == 0 ? null : hits / cases;
}

/// A gate the owner looks at the work at: handings over whose wait ended,
/// accepted at the first, changes asked and made there, steps back.
final class TrackerAnalyticsGate {
  const TrackerAnalyticsGate({
    required this.stage,
    this.handed = TrackerAnalyticsCount.none,
    this.firstTime = const TrackerAnalyticsShare(),
    this.reworks = TrackerAnalyticsCount.none,
    this.returns = TrackerAnalyticsCount.none,
  });

  factory TrackerAnalyticsGate.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsGate(
        stage: _string(json['stage']),
        handed: TrackerAnalyticsCount.fromJson(json['handed']),
        firstTime: TrackerAnalyticsShare.fromJson(json['first_time']),
        reworks: TrackerAnalyticsCount.fromJson(json['reworks']),
        returns: TrackerAnalyticsCount.fromJson(json['returns']),
      );

  final String stage;
  final TrackerAnalyticsCount handed;
  final TrackerAnalyticsShare firstTime;
  final TrackerAnalyticsCount reworks;
  final TrackerAnalyticsCount returns;
}

Map<String, TrackerAnalyticsCount> _counts(Object? json) => Map.unmodifiable({
  for (final MapEntry(:key, :value) in _object(json).entries)
    key: TrackerAnalyticsCount.fromJson(value),
});

/// The figures of one period.
final class TrackerAnalyticsFigures {
  const TrackerAnalyticsFigures({
    this.reviewed = TrackerAnalyticsCount.none,
    this.byRounds = const {},
    this.limited = TrackerAnalyticsCount.none,
    this.defectsByRound = const {},
    this.firstRounds = TrackerAnalyticsCount.none,
    this.results = TrackerAnalyticsCount.none,
    this.verdicts = const {},
    this.rules = const {},
    this.silent = TrackerAnalyticsCount.none,
    this.withBar = 0,
    this.findings = 0,
    this.unused = const [],
    this.gates = const [],
    this.offers = const {},
    this.advised = const TrackerAnalyticsShare(),
    this.closed = const {},
    this.closedAll = TrackerAnalyticsCount.none,
    this.untyped = TrackerAnalyticsCount.none,
    this.hours,
    this.waitShare,
    this.timed = TrackerAnalyticsCount.none,
    this.ruleItems = const {},
  });

  factory TrackerAnalyticsFigures.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsFigures(
        reviewed: TrackerAnalyticsCount.fromJson(json['reviewed']),
        byRounds: _counts(json['by_rounds']),
        limited: TrackerAnalyticsCount.fromJson(json['limited']),
        defectsByRound: _counts(json['defects_by_round']),
        firstRounds: TrackerAnalyticsCount.fromJson(json['first_rounds']),
        results: TrackerAnalyticsCount.fromJson(json['results']),
        verdicts: _counts(json['verdicts']),
        rules: Map.unmodifiable({
          for (final MapEntry(:key, :value) in _object(json['rules']).entries)
            key: Map<String, int>.unmodifiable({
              for (final verdict in _object(value).entries)
                verdict.key: _int(verdict.value),
            }),
        }),
        ruleItems: Map.unmodifiable({
          for (final MapEntry(:key, :value) in _object(
            json['rule_items'],
          ).entries)
            key: _counts(value),
        }),
        silent: TrackerAnalyticsCount.fromJson(json['silent']),
        withBar: _int(json['with_bar']),
        findings: _int(json['findings_count']),
        unused: List.unmodifiable([
          for (final point in (json['unused'] as List<Object?>? ?? const []))
            if (point is String) point,
        ]),
        gates: List.unmodifiable(
          _objects(json['gates']).map(TrackerAnalyticsGate.fromJson),
        ),
        offers: _counts(json['offers']),
        advised: TrackerAnalyticsShare.fromJson(json['advised']),
        closed: _counts(json['closed']),
        closedAll: TrackerAnalyticsCount.fromJson(json['closed_all']),
        untyped: TrackerAnalyticsCount.fromJson(json['untyped']),
        hours: _double(json['hours']),
        waitShare: _double(json['wait_share']),
        timed: TrackerAnalyticsCount.fromJson(json['timed']),
      );

  /// Tasks closed done with a result of review, and by the rounds of
  /// their longest series: `1`, `2`, `3` (three and more).
  final TrackerAnalyticsCount reviewed;
  final Map<String, TrackerAnalyticsCount> byRounds;

  /// Of [reviewed], those that met the limit of rounds.
  final TrackerAnalyticsCount limited;

  /// Defects by the round of the series they were found in, and the first
  /// rounds handed.
  final Map<String, TrackerAnalyticsCount> defectsByRound;
  final TrackerAnalyticsCount firstRounds;

  /// The results handed, of any round: a clean later one is review too.
  final TrackerAnalyticsCount results;

  /// Findings by verdict (`defect`, `not_defect`, `unconfirmed`), and by
  /// point of the bar and verdict.
  final Map<String, TrackerAnalyticsCount> verdicts;
  final Map<String, Map<String, int>> rules;

  /// The tasks behind each number of [rules], by point and verdict.
  final Map<String, Map<String, TrackerAnalyticsCount>> ruleItems;

  /// Findings the bar said nothing of, of the [withBar] with a bar known;
  /// all [findings]; the points of the bars handed that caught nothing.
  final TrackerAnalyticsCount silent;
  final int withBar;
  final int findings;
  final List<String> unused;

  /// The gates the owner looks at the work at, in the cycle's order.
  final List<TrackerAnalyticsGate> gates;

  /// Offers decided, by decision (`task`, `fix`, `drop`), and decided as
  /// advised of those with advice.
  final Map<String, TrackerAnalyticsCount> offers;
  final TrackerAnalyticsShare advised;

  /// Tasks closed done, by type, all and those with no type said; the
  /// median hours from the first take to the close and the median share
  /// of it waiting for the owner, of the [timed] tasks.
  final Map<String, TrackerAnalyticsCount> closed;
  final TrackerAnalyticsCount closedAll;
  final TrackerAnalyticsCount untyped;
  final double? hours;
  final double? waitShare;
  final TrackerAnalyticsCount timed;

  /// The tasks the findings are of, whatever their verdict.
  List<int> get findingTasks =>
      {for (final count in verdicts.values) ...count.items}.toList();

  /// Of [reviewed], the share passed at the first round.
  double? get firstPass =>
      reviewed.count == 0 ? null : (byRounds['1']?.count ?? 0) / reviewed.count;

  /// Of the findings, the share that were defects.
  double? get defectShare =>
      findings == 0 ? null : (verdicts['defect']?.count ?? 0) / findings;
}

/// A finding as the bar's block lists it.
final class TrackerAnalyticsFinding {
  const TrackerAnalyticsFinding({
    required this.task,
    required this.round,
    required this.title,
    required this.verdict,
    this.at,
    this.rule,
    this.fate = 'none',
  });

  factory TrackerAnalyticsFinding.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsFinding(
        task: _int(json['task']),
        round: _int(json['round']),
        at: _moment(json['at']),
        title: _string(json['title']),
        verdict: _string(json['verdict']),
        rule: json['rule'] as String?,
        fate: _string(json['fate']),
      );

  final int task;
  final int round;
  final DateTime? at;
  final String title;
  final String verdict;
  final String? rule;
  final String fate;
}

/// The owner's words before a return to a [stage] or a change asked at it
/// ([rework]), neither made a rule nor let go: [task], [at] as the feed
/// writes it and [nth] name it, as a rule's marks do.
final class TrackerAnalyticsWords {
  const TrackerAnalyticsWords({
    required this.stage,
    required this.task,
    required this.at,
    required this.words,
    this.nth = 1,
    this.from,
    this.rework = false,
  });

  factory TrackerAnalyticsWords.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsWords(
        stage: _string(json['stage']),
        task: _int(json['task']),
        at: _string(json['at']),
        nth: json['nth'] is num ? _int(json['nth']) : 1,
        from: json['from'] as String?,
        rework: json['rework'] == true,
        words: _string(json['words']),
      );

  final String stage;
  final int task;
  final String at;
  final int nth;
  final String? from;
  final bool rework;
  final String words;
}

/// A rule of a [stage]: its [text], the return it came of ([task], [at],
/// [nth]), when it was [added], and the returns to the stage after.
final class TrackerAnalyticsRule {
  const TrackerAnalyticsRule({
    required this.stage,
    required this.text,
    required this.task,
    required this.at,
    required this.added,
    this.nth = 1,
    this.returnsAfter = 0,
  });

  factory TrackerAnalyticsRule.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsRule(
        stage: _string(json['stage']),
        text: _string(json['text']),
        task: _int(json['task']),
        at: _string(json['at']),
        nth: json['nth'] is num ? _int(json['nth']) : 1,
        added: _string(json['added']),
        returnsAfter: _int(json['returns_after']),
      );

  final String stage;
  final String text;
  final int task;
  final String at;
  final int nth;
  final String added;
  final int returnsAfter;
}

/// An offer the owner decided, with the session's advice.
final class TrackerAnalyticsOffer {
  const TrackerAnalyticsOffer({
    required this.item,
    required this.offer,
    required this.title,
    required this.decision,
    this.advice,
  });

  factory TrackerAnalyticsOffer.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsOffer(
        item: _int(json['item']),
        offer: _int(json['offer']),
        title: _string(json['title']),
        decision: _string(json['decision']),
        advice: json['advice'] as String?,
      );

  final int item;
  final int offer;
  final String title;
  final String decision;
  final String? advice;
}

/// One point of a row: the step it starts at, its value (a share, a mean
/// or hours; none is a gap), and the hits and cases it came of.
final class TrackerAnalyticsPoint {
  const TrackerAnalyticsPoint({
    required this.start,
    this.value,
    this.hits = 0,
    this.cases = 0,
    this.items = const [],
  });

  factory TrackerAnalyticsPoint.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsPoint(
        start: _moment(json['start']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        value: _double(json['value']),
        hits: _int(json['hits']),
        cases: _int(json['cases']),
        items: _items(json['items']),
      );

  final DateTime start;
  final double? value;
  final int hits;
  final int cases;
  final List<int> items;
}

/// A row over the steps of the period: `first_pass`, `first_defects`,
/// `defect_share`, `bar_silent`, `gate_first:<stage>`, `advised`, `hours`.
final class TrackerAnalyticsRow {
  const TrackerAnalyticsRow({required this.key, this.points = const []});

  factory TrackerAnalyticsRow.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsRow(
        key: _string(json['key']),
        points: List.unmodifiable(
          _objects(json['points']).map(TrackerAnalyticsPoint.fromJson),
        ),
      );

  final String key;
  final List<TrackerAnalyticsPoint> points;
}

/// A change on the time axis: the model of the reviewer, the judge or the
/// author ([kind] `reviewer`, `judge`, `author`; [was] the model before),
/// a rule added to a [stage] (`rule`), a point new to the bar (`bar`).
final class TrackerAnalyticsChange {
  const TrackerAnalyticsChange({
    required this.kind,
    required this.at,
    required this.what,
    this.task,
    this.was,
    this.stage,
  });

  factory TrackerAnalyticsChange.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsChange(
        kind: _string(json['kind']),
        at: _moment(json['at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        task: json['task'] is num ? _int(json['task']) : null,
        what: _string(json['what']),
        was: json['was'] as String?,
        stage: json['stage'] as String?,
      );

  final String kind;
  final DateTime at;
  final int? task;
  final String what;
  final String? was;
  final String? stage;
}

/// The results of one model and effort of the reviewer over the period.
final class TrackerAnalyticsReviewer {
  const TrackerAnalyticsReviewer({
    required this.model,
    this.rounds = 0,
    this.firstRounds = 0,
    this.firstDefects = 0,
    this.findings = 0,
    this.defects = 0,
    this.followed = 0,
    this.foundMore = 0,
    this.items = const [],
    this.firstItems = const [],
    this.findingItems = const [],
    this.followedItems = const [],
  });

  factory TrackerAnalyticsReviewer.fromJson(Map<String, Object?> json) =>
      TrackerAnalyticsReviewer(
        model: _string(json['model']),
        rounds: _int(json['rounds']),
        firstRounds: _int(json['first_rounds']),
        firstDefects: _int(json['first_defects']),
        findings: _int(json['findings']),
        defects: _int(json['defects']),
        followed: _int(json['followed']),
        foundMore: _int(json['found_more']),
        items: _items(json['items']),
        firstItems: _items(json['first_items']),
        findingItems: _items(json['finding_items']),
        followedItems: _items(json['followed_items']),
      );

  final String model;
  final int rounds;
  final int firstRounds;
  final int firstDefects;
  final int findings;
  final int defects;

  /// Of its rounds a next round of the same series followed, those whose
  /// next one found a defect still.
  final int followed;
  final int foundMore;
  final List<int> items;

  /// The tasks of its first rounds, of its findings, and of its rounds a
  /// next one followed: what each of its numbers came of.
  final List<int> firstItems;
  final List<int> findingItems;
  final List<int> followedItems;
}

/// A stage of the task cycle: its key, name and whether it is a gate.
typedef TrackerAnalyticsStage = ({String stage, String name, bool gate});

/// The analytics of a project's tracker.
final class TrackerAnalytics {
  const TrackerAnalytics({
    required this.to,
    this.from,
    this.before,
    this.step = 'week',
    this.figures = const TrackerAnalyticsFigures(),
    this.previous,
    this.openOffers = TrackerAnalyticsCount.none,
    this.rows = const [],
    this.changes = const [],
    this.reviewers = const [],
    this.previousReviewers,
    this.gates = const [],
    this.stages = const [],
    this.barKnown = false,
    this.barSince,
    this.rules = const [],
    this.findings = const [],
    this.findingsMore = 0,
    this.words = const [],
    this.wordsMore = 0,
    this.offersDecided = const [],
    this.titles = const {},
    this.unread = 0,
    this.tasks = 0,
  });

  factory TrackerAnalytics.fromJson(Map<String, Object?> json) =>
      TrackerAnalytics(
        from: _moment(json['from']),
        to: _moment(json['to']) ?? DateTime.now(),
        before: _moment(json['before']),
        step: _string(json['step']),
        figures: TrackerAnalyticsFigures.fromJson(_object(json['figures'])),
        previous: switch (json['previous']) {
          final Map<String, Object?> previous =>
            TrackerAnalyticsFigures.fromJson(previous),
          _ => null,
        },
        openOffers: TrackerAnalyticsCount.fromJson(json['open_offers']),
        rows: List.unmodifiable(
          _objects(json['rows']).map(TrackerAnalyticsRow.fromJson),
        ),
        changes: List.unmodifiable(
          _objects(json['changes']).map(TrackerAnalyticsChange.fromJson),
        ),
        reviewers: List.unmodifiable(
          _objects(json['reviewers']).map(TrackerAnalyticsReviewer.fromJson),
        ),
        previousReviewers: switch (json['previous_reviewers']) {
          final List<Object?> _ => List.unmodifiable(
            _objects(json['previous_reviewers'])
                .map(TrackerAnalyticsReviewer.fromJson),
          ),
          _ => null,
        },
        gates: List.unmodifiable([
          for (final gate in (json['gates'] as List<Object?>? ?? const []))
            if (gate is String) gate,
        ]),
        stages: List.unmodifiable([
          for (final stage in _objects(json['stages']))
            (
              stage: _string(stage['stage']),
              name: _string(stage['name']),
              gate: stage['gate'] == true,
            ),
        ]),
        barKnown: json['bar_known'] == true,
        barSince: _moment(json['bar_since']),
        rules: List.unmodifiable(
          _objects(json['rules']).map(TrackerAnalyticsRule.fromJson),
        ),
        findings: List.unmodifiable(
          _objects(json['findings']).map(TrackerAnalyticsFinding.fromJson),
        ),
        findingsMore: _int(json['findings_more']),
        words: List.unmodifiable(
          _objects(json['words']).map(TrackerAnalyticsWords.fromJson),
        ),
        wordsMore: _int(json['words_more']),
        offersDecided: List.unmodifiable(
          _objects(json['offers_decided']).map(TrackerAnalyticsOffer.fromJson),
        ),
        titles: Map.unmodifiable({
          for (final title in _objects(json['titles']))
            _int(title['item']): _string(title['title']),
        }),
        unread: _int(json['unread']),
        tasks: _int(json['tasks']),
      );

  final DateTime? from;
  final DateTime to;

  /// The start of the period before, of as long; none for all time.
  final DateTime? before;

  /// The step of the rows: `day`, `week` or `month` (thirty days).
  final String step;
  final TrackerAnalyticsFigures figures;
  final TrackerAnalyticsFigures? previous;

  /// The offers waiting for the owner's decision now.
  final TrackerAnalyticsCount openOffers;
  final List<TrackerAnalyticsRow> rows;
  final List<TrackerAnalyticsChange> changes;
  final List<TrackerAnalyticsReviewer> reviewers;

  /// The reviewers of the period before; null for all time.
  final List<TrackerAnalyticsReviewer>? previousReviewers;

  /// The gates the owner looks at the work at, by key, in the cycle's
  /// order, and the stages of the cycle with their names.
  final List<String> gates;
  final List<TrackerAnalyticsStage> stages;

  /// Some result handed a bar: the bar's block has something to show.
  final bool barKnown;

  /// The first result that handed a bar: a finding of no point from it on
  /// is one the bar said nothing of.
  final DateTime? barSince;

  /// The rules of every stage, with the returns after each.
  final List<TrackerAnalyticsRule> rules;

  /// The period's findings, the owner's words before returns and the
  /// offers decided, the newest first, and how many of the first two the
  /// answer left out to stay within its size.
  final List<TrackerAnalyticsFinding> findings;
  final int findingsMore;
  final List<TrackerAnalyticsWords> words;
  final int wordsMore;
  final List<TrackerAnalyticsOffer> offersDecided;

  /// The titles of the items named, by number.
  final Map<int, String> titles;

  /// Archived feeds the history did not give, of the period; the tasks
  /// read.
  final int unread;
  final int tasks;

  /// The name of the stage [key], or the key when the cycle has none.
  String stageName(String key) =>
      stages.where((stage) => stage.stage == key).firstOrNull?.name ?? key;

  /// The row of [key], none when the answer has none.
  TrackerAnalyticsRow? row(String key) =>
      rows.where((row) => row.key == key).firstOrNull;
}
