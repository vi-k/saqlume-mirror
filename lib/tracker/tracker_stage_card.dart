/// The card of a stage over its plate in a tab (task 322): what the stage
/// went through — what the session said of it, how long it took and
/// waited, the steps back, its files, its rounds of review in a table —
/// and an epic's tasks on its stage of work. Only the tabs have it: «на
/// панели остаётся свой карточка задачи. другой там не надо. карточка
/// этапа только во вкладках» (the owner, 2026-12-14).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart' show panelRule;
import '../panel/hover_card.dart' show HoverCardSurface, cardQuietColour;
import '../shared/anchored_card.dart';
import 'tracker_model.dart';
import 'tracker_stage_pills.dart' show trackerStageNow;
import 'tracker_stage_strip.dart';

/// A plate [child] of stage [id] on a strip of stages: under a
/// [TrackerStageHover] it opens the stage's card, its [tip] read by
/// VoiceOver; elsewhere, as on the panel's rows, [tip] is a tooltip.
Widget trackerStagePlate(
  BuildContext context,
  String id,
  String? tip,
  Widget child,
) {
  final hover = context
      .dependOnInheritedWidgetOfExactType<_StageHoverScope>()
      ?.state;
  if (hover == null) {
    return tip == null ? child : Tooltip(message: tip, child: child);
  }
  return Semantics(
    tooltip: tip,
    child: MouseRegion(
      onEnter: (_) => hover._enter(id),
      child: KeyedSubtree(key: hover._keyOf(id), child: child),
    ),
  );
}

/// The words [child] that name the stage now with no plate of another beside
/// them — after a strip's cells, alone on an epic's band or in a line: under
/// a [TrackerStageHover] the card over them is that stage's, whichever the
/// pointer came over before, and goes on to the next stage as they do;
/// [cut], they have a tooltip of their own with all they say, and no card
/// opens beside it (the review of task 500).
Widget trackerStageWords(
  BuildContext context,
  Widget child, {
  required bool cut,
}) {
  final hover = context
      .dependOnInheritedWidgetOfExactType<_StageHoverScope>()
      ?.state;
  if (hover == null) return child;
  return MouseRegion(
    onEnter: (_) => hover._enterWords(cut: cut),
    child: KeyedSubtree(key: hover._words, child: child),
  );
}

/// One owner of the pointer over a strip of stages, [child]: the card of
/// the stage under the pointer over its plate, the first after the wait of
/// the panel's cards, a neighbour's at once as the pointer goes on to it,
/// so that the dense cells do not blink. Beside its plates
/// ([trackerStagePlate]) and the words that name the stage now
/// ([trackerStageWords]) the strip has no card: it is as wide as the plate
/// it stands on (task 542).
///
/// What the card says is [task]'s, read already in the task's tab; or, in
/// the Conversation, read by [read] as the card opens — a pointer crossing
/// the strip reads nothing — and again on the next opening once [fresh],
/// the stamps of what the card reads, has changed. A refused read is not
/// kept, and an answer to a stamp gone by is dropped.
final class TrackerStageHover extends StatefulWidget {
  const TrackerStageHover({
    super.key,
    required this.cycle,
    required this.item,
    this.task,
    this.read,
    this.fresh,
    this.onRead,
    this.reasons = const {},
    required this.child,
  });

  final List<TrackerStageMark> cycle;
  final TrackerItem item;
  final TrackerTask? task;
  final Future<TrackerTask> Function()? read;
  final Object? fresh;

  /// Told of each read that is kept: the strip says why a stage was
  /// skipped from it.
  final void Function(TrackerTask task)? onRead;

  /// Why a stage was skipped, by its key, while the card has read nothing.
  final Map<String, String> reasons;

  final Widget child;

  @override
  State<TrackerStageHover> createState() => _TrackerStageHoverState();
}

final class _TrackerStageHoverState extends State<TrackerStageHover> {
  final _under = ValueNotifier<String?>(null);
  final _said = ValueNotifier<int>(0);

  /// The pointer came last over words with a tooltip of their own: no card
  /// till it comes over a cell, not even while a card would stay after the
  /// pointer left the strip.
  final _tipped = ValueNotifier<bool>(false);
  late final _refresh = Listenable.merge([_under, _said, _tipped]);
  final _keys = <String, GlobalKey>{};
  final _words = GlobalKey();
  TrackerTask? _read;
  Object? _readFresh;
  bool _reading = false;
  int _reads = 0;

  GlobalKey _keyOf(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  /// Whether [position] is over a stage's plate or the words that name the
  /// stage now.
  bool _over(Offset position) => [..._keys.values, _words].any(
    (key) => switch (key.currentContext?.findRenderObject()) {
      final RenderBox box when box.hasSize => (Offset.zero & box.size).contains(
        box.globalToLocal(position),
      ),
      _ => false,
    },
  );

  void _enter(String id) {
    _under.value = id;
    _tipped.value = false;
  }

  void _enterWords({required bool cut}) {
    _under.value = null;
    _tipped.value = cut;
  }

  @override
  void didUpdateWidget(TrackerStageHover old) {
    super.didUpdateWidget(old);
    if (old.item.number != widget.item.number) {
      _read = null;
      _readFresh = null;
      _reading = false;
      _reads++;
      _under.value = null;
      _tipped.value = false;
    }
  }

  @override
  void dispose() {
    _under.dispose();
    _said.dispose();
    _tipped.dispose();
    super.dispose();
  }

  void _opening() {
    if (widget.task != null || widget.read == null) return;
    if (_read != null && _readFresh == widget.fresh) return;
    if (_reading) return;
    unawaited(_load());
  }

  Future<void> _load() async {
    final read = ++_reads;
    final fresh = widget.fresh;
    _reading = true;
    _said.value++;
    try {
      final task = await widget.read!();
      if (!mounted || read != _reads || fresh != widget.fresh) return;
      _read = task;
      _readFresh = fresh;
      widget.onRead?.call(task);
    } on Object {
      // Not kept: the next opening reads again.
    } finally {
      if (mounted && read == _reads) {
        _reading = false;
        _said.value++;
      }
    }
  }

  @override
  Widget build(BuildContext context) => _StageHoverScope(
    state: this,
    child: AnchoredCard(
      // The strip of another view too: a turn of the view keeps this state
      // (`heldReadStages`), and the plate the card stands over goes.
      of: (widget.item.number, widget.child.runtimeType),
      region: const ValueKey('tracker-stage-card'),
      anchor: () => switch (_under.value) {
        final id? => _keys[id],
        null => null,
      },
      over: _over,
      refresh: _refresh,
      onShow: _opening,
      fitsWords: true,
      maxWidth: TrackerStageCard.widest,
      card: _card,
      child: widget.child,
    ),
  );

  Widget? _card(BuildContext context) {
    if (_tipped.value) return null;
    // None under the pointer: it is over the words, which name the stage now.
    final id = _under.value ?? trackerStageNow(widget.cycle, widget.item)?.id;
    if (id == null) return null;
    final task = widget.task ?? (_readFresh == widget.fresh ? _read : null);
    return TrackerStageCard(
      cycle: widget.cycle,
      item: widget.item,
      stage: id,
      task: task,
      reading: task == null && _reading,
      reasons: task?.skipReasons ?? widget.reasons,
    );
  }
}

final class _StageHoverScope extends InheritedWidget {
  const _StageHoverScope({required this.state, required super.child});

  final _TrackerStageHoverState state;

  @override
  bool updateShouldNotify(_StageHoverScope old) => state != old.state;
}

/// The stage of an epic's [cycle] its tasks are worked on: `work`, as the
/// standard workflow names it, or else its first stage that is no gate.
String? trackerEpicWorkStage(List<TrackerStageMark> cycle) =>
    cycle.where((stage) => stage.id == 'work').firstOrNull?.id ??
    cycle.where((stage) => !stage.gate).firstOrNull?.id;

/// What the card of [stage] of [item]'s [cycle] says, from [task]'s stays
/// on it: its state; why it was skipped or not passed, or, ahead, whether
/// it is a gate and its limits; then each stay, the last first — what the
/// session said of it, how long it took and waited for the owner, the step
/// back that began it and the owner's words, how its gate was passed, its
/// files, its rounds of review in a framed table and the defects under it;
/// an epic's tasks on its stage of work.
final class TrackerStageCard extends StatelessWidget {
  const TrackerStageCard({
    super.key,
    required this.cycle,
    required this.item,
    required this.stage,
    this.task,
    this.reading = false,
    this.reasons = const {},
    this.now,
  });

  /// The widest the card's words are: the mock's.
  static const width = 360.0;

  /// The widest a table may make the card: wider than [width] only when a
  /// table needs it, its heads breaking between their words only (the
  /// severities in words, «бери critical/important/minor», the owner
  /// 2026-12-14, did not fit 360 in the window's face).
  static const widest = 520.0;

  final List<TrackerStageMark> cycle;
  final TrackerItem item;
  final String stage;
  final TrackerTask? task;
  final bool reading;
  final Map<String, String> reasons;

  /// The moment the card is read at; the clock's when none.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final ink = _CardInk(theme, MediaQuery.textScalerOf(context));
    final now = this.now ?? clock.now();
    final index = cycle.indexWhere((mark) => mark.id == stage);
    final mark = index < 0 ? null : cycle[index];
    final state = index < 0 ? null : trackerStageStates(cycle, item)[index];
    String nameOf(String? key) =>
        cycle.where((mark) => mark.id == key).firstOrNull?.name ?? key ?? '?';
    final visits = [
      for (final visit in task?.visits ?? const <TrackerStageVisit>[])
        if (visit.stage == stage) visit,
    ];
    final rounds = visits
        .expand((visit) => visit.rounds)
        .where((round) => round.round != null)
        .length;
    final epicRows = item.isEpic && stage == trackerEpicWorkStage(cycle)
        ? task?.epicTasks ?? const <TrackerEpicTaskRow>[]
        : const <TrackerEpicTaskRow>[];
    final status = [
      switch (state) {
        TrackerStageState.passed => words.trackerStageCardPassed,
        TrackerStageState.skipped => words.trackerStageCardSkipped,
        TrackerStageState.missed => words.trackerStageCardMissed,
        TrackerStageState.current => words.trackerStageCardNow,
        TrackerStageState.ahead => words.trackerStageCardAhead,
        null => words.trackerStageCardGone,
      },
      if (rounds > 0) words.trackerStageCardRounds(rounds),
      if (visits.length > 1) words.trackerStageCardVisits(visits.length),
      if (epicRows.isNotEmpty)
        words.trackerStageCardEpicTasks(
          epicRows.length,
          epicRows.where((row) => row.archived || row.status == 'done').length,
        ),
    ].join(' · ');

    final children = <Widget?>[
      ink.head(mark?.name ?? stage, status),
      switch (state) {
        TrackerStageState.skipped => switch (reasons[stage]) {
          final reason? => ink.says(reason),
          null => null,
        },
        TrackerStageState.missed => ink.fact(words.trackerStageMissedTip),
        null => ink.fact(words.trackerStageGone(stage)),
        _ => null,
      },
      if (state == TrackerStageState.skipped)
        if (task?.skippers[stage] case (:final by, :final at))
          ink.fact(
            words.trackerStageCardSkippedBy(
              by,
              at == null ? '' : ' · ${formatDayAndTime(words, at)}',
            ),
          ),
      if (state == TrackerStageState.ahead && mark != null)
        for (final line in [
          if (mark.gate) words.trackerStageCardGate,
          if (mark.optional) words.trackerStageCardOptional,
          if (mark.rounds case final rounds?)
            words.trackerStageCardRoundsLimit(rounds),
          if (mark.limit case final limit?)
            words.trackerStageCardTimeLimit(formatDuration(words, limit)),
        ])
          ink.fact(line),
      if (state == TrackerStageState.current)
        if (trackerLimitCounts(words, mark!, item) case final counts?)
          ink.fact(counts),
    ].nonNulls.toList();

    if (reading) {
      children.add(ink.fact(words.trackerStageCardReading));
    } else if (task != null &&
        visits.isEmpty &&
        state == TrackerStageState.passed) {
      children.add(ink.fact(words.trackerStageCardNoSummary));
    }
    for (final (index, visit) in visits.reversed.indexed) {
      if (index > 0 || children.length > 1) children.add(ink.rule());
      final number = visits.length - index;
      if (visits.length > 1) {
        final from =
            '${formatDay(words, visit.entered)} '
            '${formatClockTime(words, visit.entered)}';
        final span = switch (visit.left) {
          final left? => '$from–${formatClockTime(words, left)}',
          null => '$from–',
        };
        children.add(ink.label(words.trackerStageCardVisit(number, span)));
      }
      children.addAll(
        _visit(
          words,
          ink,
          visit,
          nameOf,
          now,
          stay: number,
          current: visit.left == null,
        ),
      );
    }
    if (epicRows.isNotEmpty) {
      children
        ..add(ink.rule())
        ..add(_epicTable(words, ink, epicRows));
    }
    return Semantics(
      container: true,
      child: HoverCardSurface(
        children: [
          // Taller than the window, the card scrolls: the card is cut to
          // the window's height, and a stay with many defects and rounds
          // ran past its bottom with the counts and files out of reach.
          Flexible(
            child: SingleChildScrollView(
              key: const ValueKey('tracker-stage-card-scroll'),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(width - 24, ink.tables),
                ),
                child: Column(
                  key: const ValueKey('tracker-stage-card-body'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _visit(
    AppLocalizations words,
    _CardInk ink,
    TrackerStageVisit visit,
    String Function(String? key) nameOf,
    DateTime now, {
    required int stay,
    required bool current,
  }) {
    final lines = <Widget>[];
    // The mock's order: what the session said, the rounds and the
    // defects, then the counts, the steps back, the gate and the files.
    // The last outcome of the stay alone: each handover writes the stage
    // over again, and five of them on the trial of task 322 made «очень
    // большая карточка» (the owner, 2026-12-14).
    if (visit.outcomes case [..., final last]) lines.add(ink.says(last.text));
    if (visit.rounds.isNotEmpty) {
      lines
        ..add(const SizedBox(height: 4))
        ..add(_roundsTable(words, ink, visit.rounds, stay: stay));
      final defects = [
        for (final round in visit.rounds)
          for (final finding in round.findings)
            if (finding.verdict == TrackerFindingVerdict.defect) finding,
      ];
      if (defects.isNotEmpty) {
        lines
          ..add(ink.rule())
          ..add(ink.label(words.trackerStageCardDefects));
        for (final defect in defects) {
          lines.add(
            ink.fate(
              switch (defect.fate) {
                'fix' => words.trackerStageCardFateFix,
                'task' => words.trackerStageCardFateTask,
                'offer' => words.trackerStageCardFateOffer,
                _ => words.trackerStageCardFateNone,
              },
              [
                ?_severityWord(words, defect.severity),
                defect.title,
              ].join(' · '),
            ),
          );
        }
      }
      lines.add(ink.rule());
    }
    // The time its task was closed is not the stage's: a task reopened
    // goes on with the stay it closed on.
    final took = switch (visit.left) {
      final left? => words.trackerStageCardTook(
        formatDuration(words, left.difference(visit.entered) - visit.away),
      ),
      null => words.trackerStageCardSince(
        formatClockTime(words, visit.entered),
        formatDuration(words, now.difference(visit.entered) - visit.away),
      ),
    };
    lines.add(
      ink.fact(
        [
          took,
          if (visit.waited > Duration.zero)
            words.trackerStageCardWaited(formatDuration(words, visit.waited)),
          if (visit.handovers > 0 || visit.rounds.isNotEmpty)
            words.trackerStageCardHandovers(visit.handovers),
        ].join(' · '),
      ),
    );
    if (current && visit.outcomes.isEmpty) {
      lines.add(ink.fact(words.trackerStageCardOutcomeLater));
    }
    if (visit.waitingSince case final since?) {
      lines.add(
        ink.fact(
          words.trackerStageCardWaitingSince(formatClockTime(words, since)),
        ),
      );
    }
    if (visit.cameBack case final back?) {
      if (back.byOwner) {
        lines.add(
          ink.fact(words.trackerStageCardBackByOwner(nameOf(back.from))),
        );
        if (back.words case [..., final said]) {
          lines.add(ink.quoted(formatClockTime(words, back.at), said));
        }
      } else if (back.words case [..., final said]) {
        // The session stepped back: the owner's last words before it are
        // quoted, not called its reason, as the session may have gone on
        // its own after a question (codex review of task 322, round 2).
        lines
          ..add(
            ink.fact(
              words.trackerStageCardBackBySessionAfter(nameOf(back.from)),
            ),
          )
          ..add(ink.quoted(formatClockTime(words, back.at), said));
      } else {
        lines.add(
          ink.fact(words.trackerStageCardBackBySession(nameOf(back.from))),
        );
      }
    }
    if (visit.reworks.isNotEmpty) {
      lines.add(ink.fact(words.trackerStageCardRework));
      // The owner's last words before each step back alone: those that
      // asked for it. Before them stand the questions and answers on the
      // way, eight entries before «бери critical/important/minor» on the
      // trial of task 322 («очень большая карточка», the owner).
      for (final rework in visit.reworks) {
        if (rework.words case [..., final said]) {
          lines.add(ink.quoted(formatClockTime(words, rework.at), said));
        }
      }
    }
    if (visit.passed case final passed?) {
      lines.add(
        ink.fact(switch (passed) {
          TrackerGatePass.pressed => words.trackerStageCardPassPressed,
          TrackerGatePass.words => words.trackerStageCardPassWords,
          TrackerGatePass.closed => words.trackerStageCardPassClosed,
          TrackerGatePass.auto => words.trackerStageCardPassAuto,
        }),
      );
    }
    if (visit.files.isNotEmpty) {
      lines.add(
        ink.fact(words.trackerStageCardFiles(trackerFileNames(visit.files))),
      );
    }
    return lines;
  }

  /// The rounds of a stay in a framed table, a row a round: its number,
  /// its defects by severity, those without one when any is, what was
  /// below the bar, not confirmed, brought in by fixes; under each row,
  /// across the table, who reviewed it and on which models. A round that
  /// was none says why in a row of its own.
  Widget _roundsTable(
    AppLocalizations words,
    _CardInk ink,
    List<TrackerVisitRound> rounds, {
    required int stay,
  }) {
    final unrated = rounds.any((round) => round.defects(null) > 0);
    final heads = [
      words.trackerStageCardRound,
      words.trackerStageCardCritical,
      words.trackerStageCardImportant,
      words.trackerStageCardMinor,
      if (unrated) words.trackerStageCardUnrated,
      words.trackerStageCardBelowBar,
      words.trackerStageCardUnconfirmed,
      words.trackerStageCardFromFix,
    ];
    final tips = [
      null,
      null,
      null,
      null,
      if (unrated) words.trackerStageCardUnratedTip,
      words.trackerStageCardBelowBarTip,
      words.trackerStageCardUnconfirmedTip,
      words.trackerStageCardFromFixTip,
    ];
    return ink.framed(
      // A key a stay: two stays of review with rounds put two tables in
      // one Column, and one key for both was a red screen (2026-12-14).
      key: ValueKey('tracker-stage-rounds-$stay'),
      rest: heads.length - 1,
      heads: heads,
      tips: tips,
      rows: [
        for (final round in rounds)
          if (round.round case final number?)
            (
              cells: [
                '$number',
                '${round.defects(TrackerFindingSeverity.critical)}',
                '${round.defects(TrackerFindingSeverity.important)}',
                '${round.defects(TrackerFindingSeverity.minor)}',
                if (unrated) '${round.defects(null)}',
                '${round.count(TrackerFindingVerdict.notDefect)}',
                '${round.count(TrackerFindingVerdict.unconfirmed)}',
                '${round.fromFix}',
              ],
              loud: const {1, 2},
              note: [
                if (round.corrected) words.trackerStageCardCorrected,
                ?_models(words, round),
              ].join(' · '),
            )
          else
            (
              cells: const <String>[],
              loud: const <int>{},
              note: words.trackerStageCardNoRound(round.noRound ?? ''),
            ),
      ],
    );
  }

  /// Who reviewed a round and on which models: `codex gpt-6.2-sol xhigh ·
  /// судья opus`; none when nothing is named.
  static String? _models(AppLocalizations words, TrackerVisitRound round) {
    final models = round.models;
    final reviewer = [
      ?round.reviewer,
      ?models['reviewer'],
      ?models['effort'],
    ].join(' ');
    final said = [
      if (reviewer.isNotEmpty) reviewer,
      if (models['judge'] case final judge?)
        words.trackerNoteReviewJudge(judge),
    ];
    return said.isEmpty ? null : said.join(' · ');
  }

  /// An epic's tasks in a framed table, scrolled within the card past six
  /// rows: number, title, rounds, defects by severity, those without one
  /// when any task has them, as in the rounds table, steps back.
  Widget _epicTable(
    AppLocalizations words,
    _CardInk ink,
    List<TrackerEpicTaskRow> rows,
  ) {
    // Defects of rounds before severities would read as clean rounds in
    // the three columns alone (codex review of task 322, finding 14).
    final unrated = rows.any((row) => row.unrated > 0);
    return ink.framed(
      key: const ValueKey('tracker-stage-epic-tasks'),
      rest: 1,
      restUpTo: 200,
      heads: [
        '',
        words.trackerStageCardTask,
        words.trackerStageCardTaskRounds,
        words.trackerStageCardCritical,
        words.trackerStageCardImportant,
        words.trackerStageCardMinor,
        if (unrated) words.trackerStageCardUnrated,
        words.trackerStageCardReturns,
      ],
      tips: [
        null,
        null,
        null,
        null,
        null,
        null,
        if (unrated) words.trackerStageCardUnratedTip,
        null,
      ],
      leftColumns: const {0, 1},
      maxRows: 6,
      quietFirst: true,
      rows: [
        for (final row in rows)
          (
            cells: [
              '#${row.number}',
              row.title,
              '${row.rounds}',
              '${row.critical}',
              '${row.important}',
              '${row.minor}',
              if (unrated) '${row.unrated}',
              '${row.returns}',
            ],
            loud: const {3, 4},
            note: null,
          ),
      ],
    );
  }
}

String? _severityWord(
  AppLocalizations words,
  TrackerFindingSeverity? severity,
) => switch (severity) {
  TrackerFindingSeverity.critical => words.trackerStageCardSeverityCritical,
  TrackerFindingSeverity.important => words.trackerStageCardSeverityImportant,
  TrackerFindingSeverity.minor => words.trackerStageCardSeverityMinor,
  null => null,
};

/// A row of a framed table: its [cells], those of [loud] in red when not
/// naught, and a [note] under it across the table. A row of no cells is
/// its note alone.
typedef _FramedRow = ({List<String> cells, Set<int> loud, String? note});

/// The type and the parts of the card, as the mock draws them.
final class _CardInk {
  _CardInk(this.theme, this.textScaler)
    : base = (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
        fontSize: 12,
        height: 1.35,
        color: theme.colorScheme.onSurface,
      ),
      quiet = cardQuietColour(theme);

  final ThemeData theme;
  final TextScaler textScaler;
  final TextStyle base;
  final Color quiet;

  /// The width the widest table built so far needs whole, up to the card's
  /// widest: the card's body is as wide when its words are narrower.
  double tables = 0;

  Widget head(String name, String state) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: name,
            style: base.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          TextSpan(
            text: '  $state',
            style: base.copyWith(color: quiet),
          ),
        ],
      ),
    ),
  );

  Widget says(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: base),
  );

  Widget fact(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Text(text, style: base.copyWith(color: quiet)),
  );

  Widget rule() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Container(height: 1, color: panelRule(theme)),
  );

  Widget label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Text(
      text.toUpperCase(),
      style: base.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: quiet,
      ),
    ),
  );

  Widget quoted(String when, String words) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$when  ',
            style: TextStyle(color: quiet),
          ),
          TextSpan(
            text: '«$words»',
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ],
      ),
      style: base,
    ),
  );

  Widget fate(String mark, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 82,
          child: Text(mark, style: base.copyWith(color: quiet)),
        ),
        Expanded(child: Text(text, style: base)),
      ],
    ),
  );

  /// A table in frames: a line round it and between its rows and columns,
  /// its heads on a ground a little darker (the owner's word 2026-12-14:
  /// «таблице сделай рамки»). A column of no width takes the rest; past
  /// [maxRows] the rows scroll under the heads. The card widens for the
  /// table whole and, up to [restUpTo], for the widest value of [rest].
  Widget framed({
    required Key key,
    required int rest,
    double restUpTo = 0,
    required List<String> heads,
    required List<_FramedRow> rows,
    List<String?> tips = const [],
    Set<int> leftColumns = const {0},
    int? maxRows,
    bool quietFirst = false,
  }) {
    final rule = panelRule(theme);
    final side = BorderSide(color: rule);
    final cell = base.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final headStyle = cell.copyWith(fontSize: 11, color: quiet);
    final red = sectionHueColour(SectionHue.red, theme.brightness);
    // Every column but [rest] is as wide as its widest value or the widest
    // word of its head, measured in the font the card draws with: a head
    // breaks between its words, never inside one, and nothing is cut
    // (task 322: «обрезаны названия»). [rest] takes what is left.
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    double widest(Iterable<double> widths) =>
        widths.fold(0.0, math.max).ceilToDouble() + 7;
    double wordsOf(String head) =>
        widest([for (final word in head.split(' ')) measure(word, headStyle)]);
    final loudStyle = cell.copyWith(fontWeight: FontWeight.w600);
    final measured = [
      for (final (i, head) in heads.indexed)
        if (i == rest)
          null
        else
          math.max(
            wordsOf(head),
            widest([
              for (final row in rows)
                if (i < row.cells.length) measure(row.cells[i], loudStyle),
            ]),
          ),
    ];
    // In a font wider than the card was made for, or under a larger text
    // size, the columns give way together and a word breaks: the table
    // never runs out of the card.
    final restWords = math.max(
      wordsOf(heads[rest]),
      math.min(
        restUpTo,
        widest([
          for (final row in rows)
            if (rest < row.cells.length) measure(row.cells[rest], cell),
        ]),
      ),
    );
    final room = TrackerStageCard.widest - 24 - 2 - restWords;
    final total = measured.nonNulls.fold(0.0, (sum, width) => sum + width);
    tables = math.max(
      tables,
      math.min(total + 2 + restWords, TrackerStageCard.widest - 24),
    );
    final scale = total > room && total > 0 ? math.max(room, 0) / total : 1.0;
    final widths = [
      for (final width in measured)
        if (width == null) null else (width * scale).floorToDouble(),
    ];
    Widget box(int i, String text, TextStyle style, {bool head = false}) {
      final last = i == widths.length - 1;
      Widget inner = Container(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        decoration: BoxDecoration(border: last ? null : Border(right: side)),
        alignment: head ? Alignment.bottomCenter : null,
        child: Text(
          text,
          style: style,
          textAlign: leftColumns.contains(i)
              ? TextAlign.left
              : TextAlign.center,
          maxLines: head ? null : 1,
          softWrap: head,
          overflow: head ? null : TextOverflow.ellipsis,
        ),
      );
      if (head && i < tips.length) {
        if (tips[i] case final tip?) {
          inner = Tooltip(message: tip, child: inner);
        }
      }
      return switch (widths[i]) {
        final width? => SizedBox(width: width, child: inner),
        null => Expanded(child: inner),
      };
    }

    Widget line(List<Widget> cells) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: cells,
      ),
    );
    TextStyle valueStyle(int i, String value, Set<int> loud) {
      if (i == 0) {
        return quietFirst
            ? cell.copyWith(color: quiet)
            : cell.copyWith(fontWeight: FontWeight.w600);
      }
      if (value == '0') {
        return cell.copyWith(color: quiet.withValues(alpha: 0.6));
      }
      if (loud.contains(i)) {
        return cell.copyWith(color: red, fontWeight: FontWeight.w600);
      }
      return cell;
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows)
          Container(
            decoration: BoxDecoration(border: Border(top: side)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (row.cells.isNotEmpty)
                  line([
                    for (final (i, value) in row.cells.indexed)
                      box(i, value, valueStyle(i, value, row.loud)),
                  ]),
                if (row.note case final note? when note.isNotEmpty)
                  Container(
                    decoration: row.cells.isEmpty
                        ? null
                        : BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                color: rule.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                    padding: const EdgeInsets.fromLTRB(4, 1, 4, 2),
                    child: Text(
                      note,
                      style: base.copyWith(fontSize: 10.5, color: quiet),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
    return Container(
      key: key,
      decoration: BoxDecoration(
        border: Border.fromBorderSide(side),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
            child: line([
              for (final (i, head) in heads.indexed)
                box(i, head, headStyle, head: true),
            ]),
          ),
          if (maxRows != null && rows.length > maxRows)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: maxRows * (cell.fontSize! * cell.height! + 5),
              ),
              child: SingleChildScrollView(child: body),
            )
          else
            body,
        ],
      ),
    );
  }
}

/// The files a stay put, each named once in the order it first came: the
/// feed keeps every putting, the card says what is there (task 322:
/// «почему на плашке требования трижды один и тот же файл?», «не надо ×3»).
String trackerFileNames(Iterable<TrackerStageFile> files) =>
    {for (final file in files) file.name}.join(', ');
