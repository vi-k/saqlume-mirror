/// The project page's analytics of its tracker (task 269): how review goes
/// and from which round it passes, how the bar sorts the findings, what
/// reaches the owner at the gates, the offers and the times, over a period
/// beside the one before it, or over time with the changes along it. It
/// takes the place of «Как идут этапы» of the workflow dialog (tasks 102
/// and 103), and the owner's words before returns with the stages' rules
/// move here. See «Окно» of task 269's `design.md`.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../app/helper_absence_said.dart';
import '../core/ipc/helper_client.dart';
import '../core/model/window_values.dart';
import '../dashboard/desktop_controls.dart';
import '../l10n/app_localizations.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import 'tracker_analytics.dart';
import 'tracker_analytics_charts.dart';
import 'tracker_model.dart'
    show TrackerTypeKey, TrackerWorkflowRef, trackerTypeChoices;
import 'tracker_offers.dart' show trackerRefusalReason;
import 'tracker_page.dart' show trackerWhen;
import 'tracker_row_parts.dart' show trackerTypeName;

/// One `tracker_analytics` request over the period [ask] names.
typedef TrackerAnalyticsCall = Future<TrackerAnalytics> Function(
  TrackerAnalyticsAsk ask,
);

/// One press on a stage's notes, `tracker_workflow` [action]
/// `add_stage_note` (with [text]), `drop_stage_note` or `dismiss_return`:
/// about the return of task [task] at [at] to stage [stage] (task 103),
/// the [nth] of the task's returns to it in that minute (task 163).
typedef TrackerStageNoteCall = Future<void> Function(
  String action, {
  required String stage,
  required int task,
  required String at,
  int nth,
  String? text,
});

/// A return as the keys of its rows name it: the task and the minute, and
/// the number in the minute from the second on, as the workflow file
/// writes it (task 163).
String _returnName(int task, String at, int nth) =>
    nth > 1 ? '$task-$at/$nth' : '$task-$at';

/// The longest rule, in characters, as the helper takes it
/// (`TrackerWorkflowNotes.maximumLength`), and the most rules of a stage
/// (`TrackerWorkflowNotes.maximum`).
const trackerStageRuleLength = 500;
const trackerStageRulesMost = 10;

/// The periods the owner chooses from, in days; null is all time.
const trackerAnalyticsPeriods = <int?>[7, 30, null];

/// The page stands open long, unlike the dialog the stage figures stood
/// in: a change of the tracker counts them again at most this often.
const trackerAnalyticsCalm = Duration(seconds: 5);

/// What the page shows: the numbers of the period, or how they went.
enum TrackerAnalyticsMode { numbers, overTime }

/// The period, the choice of view and the blocks. Asks once shown, on a
/// choice, and again when [mark] moves, as [changes] tell, at most every
/// [trackerAnalyticsCalm]. A task named under a number opens by
/// [onOpenTask]; the owner's words become rules or are let go by [note].
class TrackerAnalyticsView extends StatefulWidget {
  const TrackerAnalyticsView({
    super.key,
    required this.call,
    this.note,
    this.onOpenTask,
    this.changes,
    this.mark,
    this.workflow,
  });

  final TrackerAnalyticsCall call;
  final TrackerStageNoteCall? note;
  final ValueChanged<int>? onOpenTask;
  final Listenable? changes;

  /// What the numbers are counted again by: the project tracker's revision
  /// and the workflow mark.
  final Object? Function()? mark;

  /// The workflow of the project: the closed tasks are counted by its types
  /// ([trackerTypeChoices]), each by its name (task 424).
  final TrackerWorkflowRef? workflow;

  @override
  State<TrackerAnalyticsView> createState() => _TrackerAnalyticsViewState();
}

/// A number of a block: what it is, its value, the period before's
/// ([was]), its share of the longest in its group when it stands as a bar
/// ([amount]), and the tasks behind it, with the findings when they are
/// what it counts.
final class _Figure {
  const _Figure({
    required this.key,
    required this.label,
    required this.value,
    this.was,
    this.amount,
    this.items = const [],
    this.wasItems = const [],
    this.findings,
  });

  final String key;
  final String label;
  final String value;
  final String? was;
  final double? amount;
  final List<int> items;

  /// The tasks the number of the period before came of.
  final List<int> wasItems;
  final List<TrackerAnalyticsFinding>? findings;

  bool get opens =>
      items.isNotEmpty ||
      wasItems.isNotEmpty ||
      (findings?.isNotEmpty ?? false);
}

/// The most tasks or findings' tasks a number opens before «and N more».
const trackerAnalyticsOpenMost = 5;

class _TrackerAnalyticsViewState extends State<TrackerAnalyticsView> {
  /// The period shown until the owner chooses another is a setting.
  late int? _days = switch (WindowValues.now(context).analyticsPeriod) {
    AnalyticsPeriod.week => 7,
    AnalyticsPeriod.month => 30,
    AnalyticsPeriod.all => null,
  };

  /// The change «До и после» counts from, while it is chosen.
  DateTime? _since;
  TrackerAnalyticsChange? _sinceChange;
  TrackerAnalyticsMode _mode = TrackerAnalyticsMode.numbers;

  TrackerAnalytics? _data;

  /// The period [_data] was counted for: a request for another that fails
  /// leaves no numbers of another period under it.
  TrackerAnalyticsAsk? _dataFor;
  String? _line;
  bool _busy = false;

  /// A choice or the mark moved while a request was under way: ask again
  /// after it.
  bool _stale = false;
  Object? _mark;
  DateTime? _askedAt;
  Timer? _later;

  /// The number whose tasks are open under its block.
  String? _open;

  /// Whether the number open shows all its tasks, past the first few.
  bool _openAll = false;

  /// The words a rule is being written of, its field, a press under way
  /// and what the last one was refused by.
  String? _editing;
  final _rule = TextEditingController();
  bool _noting = false;
  String? _noteLine;

  TrackerAnalyticsAsk get _asked => switch ((_since, _days)) {
    (final since?, _) => TrackerAnalyticsAsk.since(since),
    (null, final days?) => TrackerAnalyticsAsk.days(days),
    (null, null) => const TrackerAnalyticsAsk.all(),
  };

  @override
  void initState() {
    super.initState();
    _mark = widget.mark?.call();
    widget.changes?.addListener(_onChanges);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ask());
    });
  }

  @override
  void didUpdateWidget(TrackerAnalyticsView old) {
    super.didUpdateWidget(old);
    if (!identical(old.changes, widget.changes)) {
      old.changes?.removeListener(_onChanges);
      widget.changes?.addListener(_onChanges);
    }
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_onChanges);
    _later?.cancel();
    _rule.dispose();
    super.dispose();
  }

  void _onChanges() {
    final mark = widget.mark?.call();
    if (mark == _mark) return;
    _mark = mark;
    if (_later?.isActive ?? false) return;
    final since = switch (_askedAt) {
      final asked? => clock.now().difference(asked),
      null => null,
    };
    if (since == null || since >= trackerAnalyticsCalm) {
      unawaited(_ask());
      return;
    }
    _later = Timer(trackerAnalyticsCalm - since, () {
      if (mounted) unawaited(_ask());
    });
  }

  Future<void> _ask() async {
    if (_busy) {
      _stale = true;
      return;
    }
    _later?.cancel();
    _askedAt = clock.now();
    setState(() => _busy = true);
    final asked = _asked;
    try {
      final data = await widget.call(asked);
      if (!mounted) return;
      // An answer for a choice the owner has left is not shown under the
      // one they made: the next request is already coming.
      if (asked == _asked) {
        setState(() {
          _data = data;
          _dataFor = asked;
          _line = null;
        });
      } else {
        _stale = true;
      }
    } on Object catch (error) {
      if (!mounted) return;
      if (asked == _asked) {
        final words = AppLocalizations.of(context)!;
        setState(() {
          if (_dataFor != asked) _data = null;
          _line = words.trackerStagesUnread(switch (error) {
            HelperProtocolException() => trackerRefusalReason(words, error),
            // In the owner's words, as the rest of the window says it: the
            // exception's own text is English for the log.
            HelperDisconnectedException(:final why) => helperAbsenceSaid(
              words,
              why,
            ),
            // An answer this build cannot read: no exception's text either.
            _ => words.failureRequestFailed,
          });
        });
      } else {
        _stale = true;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_stale && mounted) {
      _stale = false;
      await _ask();
    }
  }

  /// Takes a choice of period and counts again by it: the numbers change
  /// at once, and the list open under one closes.
  void _choose(VoidCallback change) {
    setState(() {
      change();
      _open = null;
      _openAll = false;
      _editing = null;
    });
    unawaited(_ask());
  }

  /// One press on [stage]'s notes, then the numbers again: the answer
  /// carries the rules and the words left. A refusal stays as a line.
  Future<void> _press(
    String action,
    String stage, {
    required int task,
    required String at,
    required int nth,
    String? text,
  }) async {
    final note = widget.note;
    if (note == null || _noting) return;
    setState(() {
      _noting = true;
      _noteLine = null;
    });
    try {
      await note(
        action,
        stage: stage,
        task: task,
        at: at,
        nth: nth,
        text: text,
      );
      if (!mounted) return;
      setState(() => _editing = null);
      // Held until the numbers it changed come: no press goes on what the
      // last ones showed (review of task 103, finding 3).
      await _ask();
    } on Object catch (error) {
      if (!mounted) return;
      final words = AppLocalizations.of(context)!;
      setState(
        () => _noteLine = words.trackerStagesNoteRefused(switch (error) {
          HelperProtocolException(code: 'tracker_workflow_broken') =>
            words.trackerStagesWhyBroken,
          HelperProtocolException(code: 'tracker_workflow_changed') =>
            words.trackerStagesWhyChanged,
          HelperProtocolException(code: 'tracker_stage_notes_full') =>
            words.trackerStagesWhyFull(trackerStageRulesMost),
          HelperProtocolException(code: 'tracker_bad_note') =>
            words.trackerStagesWhyBadNote(trackerStageRuleLength),
          _ => trackerRefusalReason(words, error),
        }),
      );
    } finally {
      if (mounted) setState(() => _noting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final faint = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    // Only the numbers of the choice made: those of the one left wait out
    // of sight until its answer comes.
    final data = _dataFor == _asked ? _data : null;
    final since = _since;
    return Column(
      key: const Key('tracker-analytics'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 24,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              words.trackerAnalyticsTitle,
              style: theme.textTheme.titleMedium,
            ),
            Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                // With «Before and after» chosen no period is: it is
                // named under the row with its cross.
                DesktopSegments<int?>(
                  key: const Key('tracker-analytics-period'),
                  width: 252,
                  segments: [
                    for (final days in trackerAnalyticsPeriods)
                      ButtonSegment(
                        value: days,
                        label: Text(
                          days == null
                              ? words.trackerAnalyticsAll
                              : words.trackerAnalyticsDays(days),
                        ),
                      ),
                  ],
                  selected: since == null ? {_days} : const {},
                  reselects: since != null,
                  act: (v) => Act(
                    OwnerAction.trackerView,
                    place: ActOf.analytics,
                    what: ActOf.period,
                    count: v,
                  ),
                  onSelectionChanged: (chosen) => _choose(() {
                    _days = chosen.single;
                    _since = null;
                    _sinceChange = null;
                  }),
                ),
                DesktopSegments<TrackerAnalyticsMode>(
                  key: const Key('tracker-analytics-mode'),
                  width: 220,
                  segments: [
                    ButtonSegment(
                      value: TrackerAnalyticsMode.numbers,
                      label: Text(words.trackerAnalyticsNumbers),
                    ),
                    ButtonSegment(
                      value: TrackerAnalyticsMode.overTime,
                      label: Text(words.trackerAnalyticsOverTime),
                    ),
                  ],
                  selected: {_mode},
                  act: (v) => Act(
                    OwnerAction.trackerView,
                    place: ActOf.analytics,
                    what: ActOf.mode,
                    to: v,
                  ),
                  onSelectionChanged: (chosen) => setState(() {
                    _mode = chosen.single;
                    _open = null;
                  }),
                ),
              ],
            ),
          ],
        ),
        if (since != null)
          Padding(
            key: const Key('tracker-analytics-since'),
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: words.trackerAnalyticsSince(
                            DateFormat.MMMMd(
                              Localizations.localeOf(context).toString(),
                            ).format(since.toLocal()),
                            switch ((_sinceChange, data)) {
                              (final change?, final data?) =>
                                trackerAnalyticsChangeText(words, data, change),
                              _ => '',
                            },
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextSpan(
                          text: '   ${words.trackerAnalyticsSinceWas}',
                          style: faint,
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: words.trackerAnalyticsSinceClear,
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: acted(
                    const Act(
                      OwnerAction.trackerView,
                      what: ActOf.since,
                      on: false,
                    ),
                    () => _choose(() {
                      _since = null;
                      _sinceChange = null;
                    }),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        if (data != null)
          switch (_mode) {
            TrackerAnalyticsMode.numbers => _numbers(context, words, data),
            TrackerAnalyticsMode.overTime => TrackerAnalyticsCharts(
              data: data,
              period: _dataFor,
              onOpenTask: widget.onOpenTask,
              onSince: (change) => _choose(() {
                _since = change.at;
                _sinceChange = change;
                _mode = TrackerAnalyticsMode.numbers;
              }),
            ),
          }
        else if (_busy)
          const Padding(
            padding: EdgeInsets.all(8),
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        if (_line case final line?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              line,
              key: const Key('tracker-analytics-line'),
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  /// The blocks of the numbers: the reviewers across the page, then two
  /// columns in a wide one, one in a narrow; under them what the numbers
  /// leave out.
  Widget _numbers(
    BuildContext context,
    AppLocalizations words,
    TrackerAnalytics data,
  ) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final blocks = _blocks(context, words, data);
    const gap = 12.0;
    Widget column(List<Widget> blocks) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in blocks)
          Padding(
            padding: const EdgeInsets.only(bottom: gap),
            child: block,
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, room) {
        final wide = room.maxWidth >= trackerAnalyticsTwoColumns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (blocks.reviewers case final reviewers?)
              Padding(
                padding: const EdgeInsets.only(bottom: gap),
                child: reviewers,
              ),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: column([blocks.review, blocks.offers, blocks.times]),
                  ),
                  const SizedBox(width: gap),
                  Expanded(child: column([?blocks.bar, blocks.gates])),
                ],
              )
            else
              column([
                blocks.review,
                ?blocks.bar,
                blocks.gates,
                blocks.offers,
                blocks.times,
              ]),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: words.trackerAnalyticsReworksSince),
                  // Closed tasks whose feed the history lost (task 165).
                  if (data.unread > 0)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: Tooltip(
                        message: words.trackerStagesArchiveUnreadHint,
                        child: Text(
                          ' ${words.trackerAnalyticsUnread(data.unread)}',
                          key: const Key('tracker-analytics-unread'),
                          style: faint,
                        ),
                      ),
                    ),
                ],
              ),
              style: faint,
            ),
          ],
        );
      },
    );
  }

  /// The blocks of the numbers, each by its place.
  ({
    Widget? reviewers,
    Widget review,
    Widget? bar,
    Widget gates,
    Widget offers,
    Widget times,
  })
  _blocks(BuildContext context, AppLocalizations words, TrackerAnalytics data) {
    final now = data.figures;
    final was = data.previous;
    String percent(double? share) => switch (share) {
      final share? => words.trackerAnalyticsPercent((share * 100).round()),
      null => '—',
    };
    String? before(String Function(TrackerAnalyticsFigures) of) =>
        was == null ? null : words.trackerAnalyticsWas(of(was));
    String mean(int sum, int over) =>
        over == 0 ? '—' : formatDecimal(sum / over);
    String count(TrackerAnalyticsCount? count) => '${count?.count ?? 0}';
    double? share(int hits, int cases) => cases == 0 ? null : hits / cases;
    String ofAll(TrackerAnalyticsShare share) =>
        share.cases == 0 ? '—' : words.trackerStagesOf(share.hits, share.cases);
    // Either period has [what]: a block empty now shows the period before
    // with its numbers, zero now.
    bool either(bool Function(TrackerAnalyticsFigures) what) =>
        what(now) || (was != null && what(was));
    List<int> wasOf(List<int> Function(TrackerAnalyticsFigures) of) =>
        was == null ? const [] : of(was);

    _Figure counted(
      String key,
      String label,
      TrackerAnalyticsCount? Function(TrackerAnalyticsFigures) of, {
      List<TrackerAnalyticsFinding>? findings,
    }) => _Figure(
      key: key,
      label: label,
      value: count(of(now)),
      was: before((figures) => count(of(figures))),
      amount: (of(now)?.count ?? 0).toDouble(),
      items: of(now)?.items ?? const [],
      wasItems: wasOf((figures) => of(figures)?.items ?? const []),
      findings: findings,
    );

    // Review.
    final reviewed = either(
      (figures) =>
          figures.reviewed.count > 0 ||
          figures.firstRounds.count > 0 ||
          figures.results.count > 0 ||
          figures.defectsByRound.values.any((count) => count.count > 0),
    );
    final review = _card(
      context,
      key: 'review',
      title: words.trackerAnalyticsReview,
      hint: words.trackerAnalyticsReviewHint,
      empty: reviewed ? null : words.trackerAnalyticsReviewNone,
      children: [
        _bars(context, data, [
          for (final rounds in const ['1', '2', '3'])
            counted(
              'rounds:$rounds',
              words.trackerAnalyticsFrom(int.parse(rounds)),
              (figures) => figures.byRounds[rounds],
            ),
          counted(
            'limited',
            words.trackerAnalyticsLimited,
            (figures) => figures.limited,
          ),
        ]),
        _sum(
          context,
          data,
          _Figure(
            key: 'first_pass',
            label: words.trackerAnalyticsFirstPass,
            value: percent(now.firstPass),
            was: before((figures) => percent(figures.firstPass)),
            items: now.reviewed.items,
            wasItems: wasOf((figures) => figures.reviewed.items),
          ),
        ),
        _sub(context, words.trackerAnalyticsDefectsFound),
        _bars(context, data, [
          for (final round in const ['1', '2', '3'])
            counted(
              'defects:$round',
              words.trackerAnalyticsRoundsOf(int.parse(round)),
              (figures) => figures.defectsByRound[round],
              // Only of the tasks the number counts: a dropped task's
              // findings stay the bar's (review of task 269, round 2,
              // finding 4).
              findings: [
                for (final found in data.findings)
                  if (found.verdict == 'defect' &&
                      (now.defectsByRound[round]?.items.contains(found.task) ??
                          false) &&
                      switch (round) {
                        '1' => found.round == 1,
                        '2' => found.round == 2,
                        _ => found.round >= 3,
                      })
                    found,
              ],
            ),
        ]),
        _sum(
          context,
          data,
          _Figure(
            key: 'first_defects',
            label: words.trackerAnalyticsFirstDefects,
            value: mean(
              now.defectsByRound['1']?.count ?? 0,
              now.firstRounds.count,
            ),
            was: before(
              (figures) => mean(
                figures.defectsByRound['1']?.count ?? 0,
                figures.firstRounds.count,
              ),
            ),
            items: now.firstRounds.items,
            wasItems: wasOf((figures) => figures.firstRounds.items),
          ),
        ),
      ],
    );

    // The bar, once some result handed one.
    Widget? bar;
    if (data.barKnown) {
      List<_Figure> why(String verdict) {
        int of(TrackerAnalyticsFigures? figures, String point) =>
            figures?.rules[point]?[verdict] ?? 0;
        // The points of either period: one that caught nothing now still
        // shows what it caught before.
        final points =
            {
              for (final figures in [now, ?was])
                for (final MapEntry(key: point, value: verdicts)
                    in figures.rules.entries)
                  if ((verdicts[verdict] ?? 0) > 0) point,
            }.toList()..sort((a, b) {
              final byCount = of(now, b).compareTo(of(now, a));
              if (byCount != 0) return byCount;
              final byBefore = of(was, b).compareTo(of(was, a));
              return byBefore != 0 ? byBefore : a.compareTo(b);
            });
        return [
          for (final point in points)
            _Figure(
              key: 'rule:$verdict:$point',
              label: point,
              value: '${of(now, point)}',
              was: before((figures) => '${of(figures, point)}'),
              amount: of(now, point).toDouble(),
              items: now.ruleItems[point]?[verdict]?.items ?? const [],
              wasItems: wasOf(
                (figures) =>
                    figures.ruleItems[point]?[verdict]?.items ?? const [],
              ),
              findings: [
                for (final found in data.findings)
                  if (found.rule == point && found.verdict == verdict) found,
              ],
            ),
        ];
      }

      final defects = why('defect');
      final notDefects = why('not_defect');
      bar = _card(
        context,
        key: 'bar',
        title: words.trackerAnalyticsBar,
        hint: words.trackerAnalyticsBarHint,
        empty: either((figures) => figures.findings > 0)
            ? null
            : words.trackerAnalyticsBarNone,
        children: [
          _inline(context, data, [
            for (final verdict in const ['defect', 'not_defect', 'unconfirmed'])
              counted(
                'verdict:$verdict',
                words.trackerAnalyticsVerdict(verdict),
                (figures) => figures.verdicts[verdict],
                findings: [
                  for (final found in data.findings)
                    if (found.verdict == verdict) found,
                ],
              ),
            counted(
              'bar_silent',
              words.trackerAnalyticsSilent,
              (figures) => figures.silent,
              // As the helper counts them: of no point once the bar was
              // known.
              findings: [
                for (final found in data.findings)
                  if (found.rule == null &&
                      switch ((found.at, data.barSince)) {
                        (final at?, final since?) => !at.isBefore(since),
                        _ => false,
                      })
                    found,
              ],
            ),
          ]),
          _sum(
            context,
            data,
            _Figure(
              key: 'defect_share',
              label: words.trackerAnalyticsDefectShare,
              value: percent(now.defectShare),
              was: before((figures) => percent(figures.defectShare)),
              items: now.findingTasks,
              wasItems: wasOf((figures) => figures.findingTasks),
            ),
          ),
          if (defects.isNotEmpty) ...[
            _sub(context, words.trackerAnalyticsWhy('defect')),
            _bars(context, data, defects, label: _pointLabel(context, defects)),
          ],
          if (notDefects.isNotEmpty) ...[
            _sub(context, words.trackerAnalyticsWhy('not_defect')),
            _bars(
              context,
              data,
              notDefects,
              label: _pointLabel(context, notDefects),
            ),
          ],
          if (now.unused.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                words.trackerAnalyticsUnused(now.unused.join(', ')),
                key: const Key('tracker-analytics-unused'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
        ],
      );
    }

    // What reached the owner at the gates, with their words and the rules.
    TrackerAnalyticsGate? gateBefore(TrackerAnalyticsGate gate) =>
        was?.gates.where((other) => other.stage == gate.stage).firstOrNull;
    final handed = either(
      (figures) => figures.gates.any((gate) => gate.handed.count > 0),
    );
    final noted =
        data.rules.isNotEmpty || data.words.isNotEmpty || data.wordsMore > 0;
    final gates = _card(
      context,
      key: 'gates',
      title: words.trackerAnalyticsGates,
      hint: handed ? words.trackerAnalyticsGatesHint : null,
      children: [
        if (!handed)
          _faint(context, words.trackerAnalyticsGatesNone)
        else ...[
          _bars(context, data, [
            for (final gate in now.gates)
              _Figure(
                key: 'gate:${gate.stage}:first_time',
                label: data.stageName(gate.stage),
                value: ofAll(gate.firstTime),
                was: was == null
                    ? null
                    : words.trackerAnalyticsWas(switch (gateBefore(gate)) {
                        final before? => ofAll(before.firstTime),
                        null => '—',
                      }),
                amount: gate.firstTime.value ?? 0,
                items: gate.firstTime.items,
                wasItems: gateBefore(gate)?.firstTime.items ?? const [],
              ),
          ], share: true),
          for (final gate in now.gates)
            if (gate.reworks.count + gate.returns.count > 0 ||
                switch (gateBefore(gate)) {
                  final before? =>
                    before.reworks.count + before.returns.count > 0,
                  null => false,
                })
              _sum(
                context,
                data,
                _Figure(
                  key: 'gate:${gate.stage}:reworks',
                  label: words.trackerAnalyticsGateReworks(
                    data.stageName(gate.stage),
                  ),
                  value: words.trackerAnalyticsReworksReturns(
                    gate.reworks.count,
                    gate.returns.count,
                  ),
                  was: switch (gateBefore(gate)) {
                    final before? => words.trackerAnalyticsWas(
                      words.trackerAnalyticsReworksReturns(
                        before.reworks.count,
                        before.returns.count,
                      ),
                    ),
                    null => null,
                  },
                  items: {
                    ...gate.reworks.items,
                    ...gate.returns.items,
                  }.toList(),
                  wasItems: switch (gateBefore(gate)) {
                    final before? => {
                      ...before.reworks.items,
                      ...before.returns.items,
                    }.toList(),
                    null => const [],
                  },
                ),
                faint: true,
              ),
        ],
        if (noted && widget.note != null) _notes(context, words, data),
      ],
    );

    // Offers.
    final decided = either(
      (figures) => figures.offers.values.any((count) => count.count > 0),
    );
    final offers = _card(
      context,
      key: 'offers',
      title: words.trackerAnalyticsOffers,
      hint: words.trackerAnalyticsOffersHint,
      empty: !decided && data.openOffers.count == 0
          ? words.trackerAnalyticsOffersNone
          : null,
      children: [
        _bars(context, data, [
          for (final decision in const ['task', 'fix', 'drop'])
            counted(
              'decision:$decision',
              words.trackerAnalyticsDecision(decision),
              (figures) => figures.offers[decision],
            ),
        ]),
        _sum(
          context,
          data,
          _Figure(
            key: 'advised',
            label: words.trackerAnalyticsAdvised,
            value: ofAll(now.advised),
            was: before((figures) => ofAll(figures.advised)),
            items: now.advised.items,
            wasItems: wasOf((figures) => figures.advised.items),
          ),
        ),
        _sum(
          context,
          data,
          _Figure(
            key: 'open_offers',
            label: words.trackerAnalyticsOpenOffers,
            value: '${data.openOffers.count}',
            items: data.openOffers.items,
          ),
        ),
      ],
    );

    // Times.
    String hours(double? hours) => switch (hours) {
      final hours? => formatDuration(
        words,
        Duration(minutes: (hours * 60).round()),
      ),
      null => '—',
    };
    // The types the project offers, in its order, then those closed of a
    // type it no longer offers, by key: the bars add up to all closed.
    final workflow = widget.workflow;
    final offered = [for (final type in trackerTypeChoices(workflow)) type.key];
    final closedTypes = [
      ...offered,
      ...{
        ...now.closed.keys,
        ...?was?.closed.keys,
      }.where((key) => !offered.contains(key)).toList()..sort(),
    ];
    final times = _card(
      context,
      key: 'times',
      title: words.trackerAnalyticsTimes,
      hint: words.trackerAnalyticsTimesHint,
      empty: either((figures) => figures.closedAll.count > 0)
          ? null
          : words.trackerAnalyticsTimesNone,
      children: [
        _bars(context, data, [
          for (final key in closedTypes)
            counted(
              'closed:$key',
              words.trackerAnalyticsType(switch (TrackerTypeKey.fromWire(key)) {
                final type? => trackerTypeName(words, workflow, type),
                null => key,
              }),
              (figures) => figures.closed[key],
            ),
          // Closed with no type said: the bars add up to all closed.
          if (either((figures) => figures.untyped.count > 0))
            counted(
              'closed:none',
              words.trackerAnalyticsType(words.trackerTypeNoneName),
              (figures) => figures.untyped,
            ),
        ]),
        _sum(
          context,
          data,
          _Figure(
            key: 'hours',
            label: words.trackerAnalyticsHours,
            value: hours(now.hours),
            was: before((figures) => hours(figures.hours)),
            items: now.timed.items,
            wasItems: wasOf((figures) => figures.timed.items),
          ),
        ),
        _sum(
          context,
          data,
          _Figure(
            key: 'wait_share',
            label: words.trackerAnalyticsWaitShare,
            value: percent(now.waitShare),
            was: before((figures) => percent(figures.waitShare)),
            items: now.timed.items,
            wasItems: wasOf((figures) => figures.timed.items),
          ),
        ),
      ],
    );

    // The reviewers, once two models gave results in either period, each
    // number with the period before's beside it (review of task 269,
    // round 3, finding 4).
    final previousReviewers = data.previousReviewers;
    final models = <String>[
      for (final reviewer in data.reviewers) reviewer.model,
      for (final reviewer in previousReviewers ?? const [])
        if (!data.reviewers.any((other) => other.model == reviewer.model))
          reviewer.model,
    ];
    TrackerAnalyticsReviewer of(
      List<TrackerAnalyticsReviewer>? list,
      String model,
    ) =>
        list?.where((reviewer) => reviewer.model == model).firstOrNull ??
        TrackerAnalyticsReviewer(model: model);
    List<(String, List<int>)> numbers(TrackerAnalyticsReviewer reviewer) => [
      ('${reviewer.rounds}', reviewer.items),
      (mean(reviewer.firstDefects, reviewer.firstRounds), reviewer.firstItems),
      (
        percent(share(reviewer.defects, reviewer.findings)),
        reviewer.findingItems,
      ),
      (
        words.trackerStagesOf(reviewer.foundMore, reviewer.followed),
        reviewer.followedItems,
      ),
    ];
    const columns = ['rounds', 'first', 'share', 'missed'];
    final reviewers = models.length < 2
        ? null
        : _card(
            context,
            key: 'reviewers',
            title: words.trackerAnalyticsReviewers,
            hint: words.trackerAnalyticsReviewersBy,
            children: [
              _reviewers(context, words, data, [
                for (final model in models)
                  if ((
                        of(data.reviewers, model),
                        previousReviewers == null
                            ? null
                            : of(previousReviewers, model),
                      )
                      case (final now, final before))
                    (
                      figure: _Figure(
                        key: 'reviewer:$model',
                        label: model,
                        value: '${now.rounds}',
                        items: now.items,
                        wasItems: before?.items ?? const [],
                      ),
                      cells: [
                        for (final (place, (value, items)) in numbers(
                          now,
                        ).indexed)
                          _Figure(
                            key: 'reviewer:$model:${columns[place]}',
                            label: '',
                            value: value,
                            was: before == null
                                ? null
                                : words.trackerAnalyticsWas(
                                    numbers(before)[place].$1,
                                  ),
                            items: items,
                            wasItems: before == null
                                ? const []
                                : numbers(before)[place].$2,
                          ),
                      ],
                    ),
              ]),
              _faint(context, words.trackerAnalyticsReviewersHint),
            ],
          );
    return (
      reviewers: reviewers,
      review: review,
      bar: bar,
      gates: gates,
      offers: offers,
      times: times,
    );
  }

  /// The room of the names of the bar's points: short codes take little.
  double? _pointLabel(BuildContext context, List<_Figure> figures) =>
      figures.every((figure) => figure.label.length <= 4) ? 56 : null;

  /// A block: its [title] and [hint], then its [children]; [empty] in
  /// place of the hint and the children when there is nothing to count.
  Widget _card(
    BuildContext context, {
    required String key,
    required String title,
    String? hint,
    String? empty,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    return Card(
      key: Key('tracker-analytics-block-$key'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (empty != null) ...[
              const SizedBox(height: 8),
              _faint(context, empty),
            ] else ...[
              if (hint != null) _faint(context, hint),
              const SizedBox(height: 10),
              ...children,
            ],
          ],
        ),
      ),
    );
  }

  Widget _faint(BuildContext context, String text) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  /// A heading inside a block.
  Widget _sub(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: _faint(context, text),
  );

  void _toggle(_Figure figure) => setState(() {
    _open = _open == figure.key ? null : figure.key;
    _openAll = false;
  });

  /// A number as the page writes it: underlined with dots when it opens
  /// its tasks, in the accent once open.
  TextSpan _value(BuildContext context, _Figure figure) {
    final theme = Theme.of(context);
    return TextSpan(
      text: figure.value,
      style: theme.textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
        decoration: figure.opens ? TextDecoration.underline : null,
        decorationStyle: _open == figure.key
            ? TextDecorationStyle.solid
            : TextDecorationStyle.dotted,
        color: _open == figure.key ? theme.colorScheme.primary : null,
      ),
    );
  }

  TextSpan? _was(BuildContext context, _Figure figure) {
    final theme = Theme.of(context);
    return switch (figure.was) {
      final was? => TextSpan(
        text: '  $was',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      null => null,
    };
  }

  /// [figures] as lines: the name, a bar as long as its share of the
  /// longest (of all, with [share]), the number and the period before's.
  /// A line pressed opens its tasks under it.
  Widget _bars(
    BuildContext context,
    TrackerAnalytics data,
    List<_Figure> figures, {
    bool share = false,
    double? label,
  }) {
    final theme = Theme.of(context);
    final longest = share
        ? 1.0
        : figures.fold(
            0.0,
            (most, figure) => math.max(most, figure.amount ?? 0),
          );
    return LayoutBuilder(
      builder: (context, room) {
        final name = label ?? (room.maxWidth * 0.32).clamp(96.0, 220.0);
        // «5 of 6  was 4 of 7» asks more room than «5  was 4».
        final value = share
            ? (room.maxWidth * 0.36).clamp(150.0, 230.0)
            : (room.maxWidth * 0.3).clamp(96.0, 170.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final figure in figures) ...[
              InkWell(
                key: Key('tracker-analytics-fig-${figure.key}'),
                borderRadius: BorderRadius.circular(4),
                onTap: acted(
                  const Act(OwnerAction.trackerView, what: ActOf.figure),
                  figure.opens ? () => _toggle(figure) : null,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: name,
                        child: Text(
                          figure.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Expanded(
                        child: _Bar(
                          part: longest <= 0
                              ? 0
                              : ((figure.amount ?? 0) / longest).clamp(0, 1),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: value,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              _value(context, figure),
                              ?_was(context, figure),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_open == figure.key) _opened(context, data, figure),
            ],
          ],
        );
      },
    );
  }

  /// [figures] side by side, each its name over its number.
  Widget _inline(
    BuildContext context,
    TrackerAnalytics data,
    List<_Figure> figures,
  ) {
    final open = figures.where((figure) => figure.key == _open).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 24,
          runSpacing: 6,
          children: [
            for (final figure in figures)
              InkWell(
                key: Key('tracker-analytics-fig-${figure.key}'),
                borderRadius: BorderRadius.circular(4),
                onTap: acted(
                  const Act(OwnerAction.trackerView, what: ActOf.figure),
                  figure.opens ? () => _toggle(figure) : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _faint(context, figure.label),
                    Text.rich(
                      TextSpan(
                        children: [
                          _value(context, figure),
                          ?_was(context, figure),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (open != null) _opened(context, data, open),
      ],
    );
  }

  /// One number in a line of words: «Name: **value**  was …».
  Widget _sum(
    BuildContext context,
    TrackerAnalytics data,
    _Figure figure, {
    bool faint = false,
  }) {
    final theme = Theme.of(context);
    final style = faint
        ? theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          )
        : theme.textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              key: Key('tracker-analytics-fig-${figure.key}'),
              borderRadius: BorderRadius.circular(4),
              onTap: acted(
                const Act(OwnerAction.trackerView, what: ActOf.figure),
                figure.opens ? () => _toggle(figure) : null,
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${figure.label} '),
                    if (faint)
                      TextSpan(
                        text: figure.value,
                        style: TextStyle(
                          decoration: figure.opens
                              ? TextDecoration.underline
                              : null,
                          decorationStyle: TextDecorationStyle.dotted,
                        ),
                      )
                    else
                      _value(context, figure),
                    ?_was(context, figure),
                  ],
                ),
                style: style,
              ),
            ),
          ),
          if (_open == figure.key) _opened(context, data, figure),
        ],
      ),
    );
  }

  /// The reviewers' table: a model a row, its numbers in [cells] under
  /// the columns' names; a row pressed opens its tasks under the table.
  Widget _reviewers(
    BuildContext context,
    AppLocalizations words,
    TrackerAnalytics data,
    List<({_Figure figure, List<_Figure> cells})> rows,
  ) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final body = theme.textTheme.bodyMedium;
    final open = rows
        .expand((row) => [row.figure, ...row.cells])
        .where((figure) => figure.key == _open)
        .firstOrNull;
    // A number of a model opens the tasks it came of (review of task 269,
    // round 2, finding 8), in the look of the table's numbers.
    Widget number(_Figure figure) => InkWell(
      key: Key('tracker-analytics-fig-${figure.key}'),
      borderRadius: BorderRadius.circular(4),
      onTap: acted(
        const Act(OwnerAction.trackerView, what: ActOf.figure),
        figure.opens ? () => _toggle(figure) : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              figure.value,
              textAlign: TextAlign.end,
              style: body?.copyWith(
                decoration: figure.opens ? TextDecoration.underline : null,
                decorationStyle: _open == figure.key
                    ? TextDecorationStyle.solid
                    : TextDecorationStyle.dotted,
                color: _open == figure.key ? theme.colorScheme.primary : null,
              ),
            ),
            if (figure.was case final was?)
              Text(was, textAlign: TextAlign.end, style: faint),
          ],
        ),
      ),
    );
    Widget cell(String text, TextStyle? style, {bool first = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: Text(
        text,
        textAlign: first ? TextAlign.start : TextAlign.end,
        style: style,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Table(
          columnWidths: const {0: FlexColumnWidth(2)},
          defaultVerticalAlignment: TableCellVerticalAlignment.bottom,
          children: [
            TableRow(
              children: [
                cell('', faint, first: true),
                for (final column in const [
                  'rounds',
                  'first',
                  'share',
                  'missed',
                ])
                  cell(words.trackerAnalyticsReviewerColumn(column), faint),
              ],
            ),
            for (final row in rows)
              TableRow(
                children: [
                  InkWell(
                    key: Key('tracker-analytics-fig-${row.figure.key}'),
                    borderRadius: BorderRadius.circular(4),
                    onTap: acted(
                      const Act(OwnerAction.trackerView, what: ActOf.figure),
                      row.figure.opens ? () => _toggle(row.figure) : null,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 4,
                        horizontal: 6,
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            _value(
                              context,
                              _Figure(
                                key: row.figure.key,
                                label: row.figure.label,
                                value: row.figure.label,
                                items: row.figure.items,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  for (final figure in row.cells) number(figure),
                ],
              ),
          ],
        ),
        if (open != null) _opened(context, data, open),
        const SizedBox(height: 6),
      ],
    );
  }

  /// The tasks behind the number [figure], or its findings by task when
  /// it has them, each task opening; the first few, then «and N more»
  /// that opens the rest.
  Widget _opened(BuildContext context, TrackerAnalytics data, _Figure figure) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium;
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final open = widget.onOpenTask;
    Widget task(int number, {Key? key}) => InkWell(
      key: key,
      borderRadius: BorderRadius.circular(4),
      onTap: open == null ? null : () => open(number),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '#$number',
                style: TextStyle(
                  decoration: open == null ? null : TextDecoration.underline,
                ),
              ),
              if (data.titles[number] case final title?)
                TextSpan(text: wholeCommands('  $title')),
            ],
          ),
          style: body,
        ),
      ),
    );
    Widget more(String text, {String place = ''}) => Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: Key('tracker-analytics-more-${figure.key}$place'),
        borderRadius: BorderRadius.circular(4),
        onTap: acted(
          const Act(OwnerAction.trackerView, what: ActOf.more),
          () => setState(() => _openAll = true),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(text, style: faint),
        ),
      ),
    );
    final children = <Widget>[];
    void plain(List<int> numbers, {String place = ''}) {
      final shown = _openAll ? numbers : numbers.take(trackerAnalyticsOpenMost);
      for (final number in shown) {
        children.add(
          task(
            number,
            key: Key('tracker-analytics-task-${figure.key}$place-$number'),
          ),
        );
      }
      if (!_openAll && numbers.length > trackerAnalyticsOpenMost) {
        children.add(
          more(
            words.trackerAnalyticsMore(
              numbers.length - trackerAnalyticsOpenMost,
            ),
            place: place,
          ),
        );
      }
    }

    final findings = figure.findings;
    if (findings != null && findings.isNotEmpty) {
      final tasks = <int, List<TrackerAnalyticsFinding>>{};
      for (final found in findings) {
        (tasks[found.task] ??= []).add(found);
      }
      // A task whose findings the answer had no room for is still behind
      // the number.
      for (final number in figure.items) {
        tasks.putIfAbsent(number, () => []);
      }
      final shown = _openAll
          ? tasks.entries
          : tasks.entries.take(trackerAnalyticsOpenMost);
      for (final MapEntry(key: number, value: found) in shown) {
        children
          ..add(
            task(
              number,
              key: Key('tracker-analytics-task-${figure.key}-$number'),
            ),
          )
          ..addAll([
            for (final finding in found)
              Padding(
                padding: const EdgeInsets.only(left: 16, bottom: 2),
                child: Text(
                  words.trackerAnalyticsFindingLine(
                    finding.round,
                    finding.rule ?? words.trackerAnalyticsNoRule,
                    wholeCommands(finding.title),
                  ),
                  style: faint,
                ),
              ),
          ]);
      }
      if (!_openAll && tasks.length > trackerAnalyticsOpenMost) {
        children.add(
          more(
            words.trackerAnalyticsMoreTasks(
              tasks.length - trackerAnalyticsOpenMost,
            ),
          ),
        );
      }
      if (data.findingsMore > 0) {
        children.add(
          Text(
            words.trackerAnalyticsFindingsMore(data.findingsMore),
            style: faint,
          ),
        );
      }
    } else {
      plain(figure.items);
    }
    // Then the tasks the number of the period before came of.
    if (figure.wasItems.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Text(
            words.trackerAnalyticsBeforeTasks,
            key: Key('tracker-analytics-before-${figure.key}'),
            style: faint,
          ),
        ),
      );
      plain(figure.wasItems, place: '-was');
    }
    return Padding(
      key: Key('tracker-analytics-open-${figure.key}'),
      padding: const EdgeInsets.only(left: 16, top: 2, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  /// The rules of every stage, each with when it was written, the returns
  /// after and «Remove»; then the owner's words of the period before
  /// returns and changes asked, each with its task and stage, «To a rule»
  /// and «Not needed».
  Widget _notes(
    BuildContext context,
    AppLocalizations words,
    TrackerAnalytics data,
  ) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final body = theme.textTheme.bodyMedium;
    final faint = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final open = widget.onOpenTask;
    // Nothing is pressed while the numbers are asked again: they may be
    // of another period (review of task 103, finding 3).
    final busy = _noting || _busy;
    Widget button(String label, Key key, VoidCallback? onPressed) => TextButton(
      key: key,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: busy ? null : onPressed,
      child: Text(label),
    );
    final stages = [
      for (final stage in data.stages)
        if (data.rules.any((rule) => rule.stage == stage.stage)) stage.stage,
    ];
    return Column(
      key: const Key('tracker-analytics-notes'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (data.words.isNotEmpty || data.wordsMore > 0) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(words.trackerStagesComments, style: faint),
          ),
          for (final said in data.words)
            Padding(
              key: Key(
                'tracker-stages-comment-${_returnName(said.task, said.at, said.nth)}',
              ),
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: open == null ? null : () => open(said.task),
                        child: Text(
                          '#${said.task}',
                          style: body?.copyWith(
                            decoration: open == null
                                ? null
                                : TextDecoration.underline,
                          ),
                        ),
                      ),
                      Text(
                        said.rework
                            ? words.trackerAnalyticsWordsRework(
                                trackerWhen(words, said.at),
                                data.stageName(said.stage),
                              )
                            : words.trackerAnalyticsWordsReturn(
                                trackerWhen(words, said.at),
                                data.stageName(said.stage),
                              ),
                        style: faint,
                      ),
                    ],
                  ),
                  Tooltip(
                    message: said.words,
                    child: Text(
                      wholeCommands(said.words),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: body,
                    ),
                  ),
                  if (_editing == _returnName(said.task, said.at, said.nth))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            key: const Key('tracker-stages-rule-field'),
                            controller: _rule,
                            autofocus: true,
                            minLines: 1,
                            maxLines: 4,
                            maxLength: trackerStageRuleLength,
                            style: small,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: words.trackerStagesRuleHint,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              button(
                                words.stopCancel,
                                const Key('tracker-stages-rule-cancel'),
                                () => setState(() => _editing = null),
                              ),
                              button(
                                words.trackerStagesRuleAdd,
                                const Key('tracker-stages-rule-add'),
                                () => unawaited(
                                  _press(
                                    'add_stage_note',
                                    said.stage,
                                    task: said.task,
                                    at: said.at,
                                    nth: said.nth,
                                    text: _rule.text,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          button(
                            words.trackerStagesToRule,
                            Key(
                              'tracker-stages-to-rule-${_returnName(said.task, said.at, said.nth)}',
                            ),
                            () => setState(() {
                              _editing = _returnName(
                                said.task,
                                said.at,
                                said.nth,
                              );
                              _rule.text = said.words
                                  .split(RegExp(r'\s+'))
                                  .where((word) => word.isNotEmpty)
                                  .join(' ');
                              _noteLine = null;
                            }),
                          ),
                          button(
                            words.trackerStagesDismiss,
                            Key(
                              'tracker-stages-dismiss-${_returnName(said.task, said.at, said.nth)}',
                            ),
                            () => unawaited(
                              _press(
                                'dismiss_return',
                                said.stage,
                                task: said.task,
                                at: said.at,
                                nth: said.nth,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          // The older words the answer left out to stay within its size
          // (task 165).
          if (data.wordsMore > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                words.trackerStagesCommentsMore(data.wordsMore),
                key: const Key('tracker-stages-comments-more'),
                style: faint,
              ),
            ),
        ],
        if (data.rules.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(words.trackerAnalyticsRulesTitle, style: faint),
          ),
        for (final stage in stages) ...[
          for (final rule in data.rules)
            if (rule.stage == stage)
              Padding(
                key: Key(
                  'tracker-stages-rule-${_returnName(rule.task, rule.at, rule.nth)}',
                ),
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(wholeCommands(rule.text), style: body),
                          Text(
                            // As the feed says a time: the local offset
                            // is no news (review of task 163, finding 7).
                            '${data.stageName(rule.stage)} · '
                            '${words.trackerStagesRuleAdded(trackerWhen(words, rule.added), rule.returnsAfter)}',
                            style: faint,
                          ),
                        ],
                      ),
                    ),
                    button(
                      words.trackerStagesRuleDrop,
                      Key(
                        'tracker-stages-rule-drop-${_returnName(rule.task, rule.at, rule.nth)}',
                      ),
                      () => unawaited(
                        _press(
                          'drop_stage_note',
                          rule.stage,
                          task: rule.task,
                          at: rule.at,
                          nth: rule.nth,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
        if (_noteLine case final line?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              line,
              key: const Key('tracker-stages-note-line'),
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// A bar as long as [part] of the room, its end rounded.
class _Bar extends StatelessWidget {
  const _Bar({required this.part});

  final double part;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: FractionallySizedBox(
      // A zero still shows a dot: the line is there, with nothing in it.
      widthFactor: math.max(part, 0.015),
      child: Container(
        height: 8,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(4),
          ),
        ),
      ),
    ),
  );
}
