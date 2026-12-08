/// «Как идут этапы» of the project workflow dialog: how each stage of the
/// task cycle went over the newest tasks (task 102), and under it, for a
/// stage chosen by its returns, its rules and the owner's words before
/// returns to it (task 103). See «Окно» of
/// `docs/records/2026-12-05-stage-stats-design.md` and of
/// `docs/records/2026-12-06-returns-to-stage-text-design.md`.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../core/ipc/helper_client.dart';
import '../dashboard/desktop_controls.dart';
import '../l10n/app_localizations.dart';
import 'tracker_model.dart';
import 'tracker_page.dart' show trackerWhen;

/// One `tracker_stage_stats` request: the [last] newest tasks (all when
/// null), of [type] when one is given.
typedef TrackerStageStatsCall = Future<TrackerStageStats> Function({
  int? last,
  TrackerTaskType? type,
});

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

/// The choices of how many newest tasks are taken; null is all of them.
const trackerStageStatsCounts = <int?>[10, 20, 50, null];

/// How many are taken until the owner chooses.
const trackerStageStatsDefault = 20;

/// The heading, the two choices, the count taken and the table: a row a
/// stage. Asks once shown, on a choice, and again whenever [mark] moves, as
/// [changes] tell. The longest time of a cell opens its task
/// ([onOpenTask]). With [note], a stage's count of returns opens under the
/// table its rules and the owner's words before returns to it, each word
/// made a rule or let go by a press (task 103).
class TrackerStageStatsSection extends StatefulWidget {
  const TrackerStageStatsSection({
    super.key,
    required this.call,
    this.note,
    this.onOpenTask,
    this.changes,
    this.mark,
  });

  final TrackerStageStatsCall call;
  final TrackerStageNoteCall? note;
  final ValueChanged<int>? onOpenTask;
  final Listenable? changes;

  /// What the figures are counted again by: the project tracker's revision
  /// and the workflow mark.
  final Object? Function()? mark;

  @override
  State<TrackerStageStatsSection> createState() =>
      _TrackerStageStatsSectionState();
}

class _TrackerStageStatsSectionState extends State<TrackerStageStatsSection> {
  int? _last = trackerStageStatsDefault;
  TrackerTaskType? _type;
  TrackerStageStats? _stats;

  /// The choices [_stats] was counted by: a request for others that fails
  /// leaves no figures of another choice under them (codex review of task
  /// 102, finding 9).
  (int?, TrackerTaskType?)? _statsFor;
  String? _line;
  bool _busy = false;

  /// A choice or the mark moved while a request was under way: ask again
  /// after it.
  bool _stale = false;
  Object? _mark;

  /// The stage whose returns are open under the table, the comment a rule
  /// is being written of (`task at`), its field, a press under way and
  /// what the last one was refused by (task 103).
  String? _open;
  String? _editing;
  final _rule = TextEditingController();
  bool _noting = false;
  String? _noteLine;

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
  void didUpdateWidget(TrackerStageStatsSection old) {
    super.didUpdateWidget(old);
    if (!identical(old.changes, widget.changes)) {
      old.changes?.removeListener(_onChanges);
      widget.changes?.addListener(_onChanges);
    }
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_onChanges);
    _rule.dispose();
    super.dispose();
  }

  /// One press on [stage]'s notes, then the figures again: the answer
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
      // Held until the figures it changed come: no press goes on what the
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
          HelperProtocolException(:final message) => message,
          _ => error.toString(),
        }),
      );
    } finally {
      if (mounted) setState(() => _noting = false);
    }
  }

  /// Whether [stage] has anything to open under the table: its rules, or
  /// words before returns to it.
  bool _hasNotes(TrackerStageFigures stage) =>
      widget.note != null &&
      (stage.comments.isNotEmpty ||
          stage.commentsMore > 0 ||
          stage.rules.isNotEmpty);

  void _onChanges() {
    final mark = widget.mark?.call();
    if (mark == _mark) return;
    _mark = mark;
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_busy) {
      _stale = true;
      return;
    }
    setState(() => _busy = true);
    final asked = (_last, _type);
    try {
      final stats = await widget.call(last: asked.$1, type: asked.$2);
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _statsFor = asked;
        _line = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      final words = AppLocalizations.of(context)!;
      setState(() {
        if (_statsFor != asked) _stats = null;
        _line = words.trackerStagesUnread(switch (error) {
          HelperProtocolException(:final message) => message,
          _ => error.toString(),
        });
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_stale && mounted) {
      _stale = false;
      await _ask();
    }
  }

  /// Takes a choice and counts again by it.
  void _choose(VoidCallback change) {
    setState(change);
    unawaited(_ask());
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final faint = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final stats = _stats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(words.trackerStagesTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _choice<int?>(
              key: const Key('tracker-stages-last'),
              value: _last,
              items: {
                for (final count in trackerStageStatsCounts)
                  count: count == null
                      ? words.trackerStagesAll
                      : words.trackerStagesLast(count),
              },
              onChanged: (value) => _choose(() => _last = value),
            ),
            _choice<TrackerTaskType?>(
              key: const Key('tracker-stages-type'),
              value: _type,
              items: {
                null: words.trackerStagesType('all'),
                for (final type in TrackerTaskType.values)
                  type: words.trackerStagesType(type.name),
              },
              onChanged: (value) => _choose(() => _type = value),
            ),
            if (stats != null)
              Text(
                words.trackerStagesTaken(stats.taken, stats.total),
                key: const Key('tracker-stages-taken'),
                style: small,
              ),
            // Closed tasks whose snapshot the history lost (task 165).
            if (stats != null && stats.unread > 0)
              Tooltip(
                message: words.trackerStagesArchiveUnreadHint,
                child: Text(
                  words.trackerStagesArchiveUnread(stats.unread),
                  key: const Key('tracker-stages-unread'),
                  style: faint,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        // No tasks taken and no rules to look at: nothing to show. Rules
        // keep the table, so they can be read and taken out (review of task
        // 103, finding 2).
        if (stats != null && stats.taken == 0 && !stats.stages.any(_hasNotes))
          Text(words.trackerStagesNone, style: small)
        else if (stats != null) ...[
          _table(context, words, stats),
          // A stage left with nothing to open closes (review of task 103,
          // finding 2).
          if (stats.stages
                  .where((stage) => stage.stage == _open && _hasNotes(stage))
                  .firstOrNull
              case final stage?)
            _notes(context, words, stats, stage),
        ],
        if (_line case final line?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              line,
              style: small?.copyWith(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  Widget _choice<T>({
    required Key key,
    required T value,
    required Map<T, String> items,
    required ValueChanged<T?> onChanged,
  }) => DropdownButtonHideUnderline(
    child: DropdownButton<T>(
      key: key,
      value: value,
      isDense: true,
      iconSize: 16,
      style: Theme.of(context).textTheme.bodySmall,
      items: [
        for (final MapEntry(:key, :value) in items.entries)
          DesktopMenuItem(value: key, child: Text(value)),
      ],
      onChanged: _busy ? null : onChanged,
    ),
  );

  Widget _table(
    BuildContext context,
    AppLocalizations words,
    TrackerStageStats stats,
  ) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final faint = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final names = {for (final stage in stats.stages) stage.stage: stage.name};
    Widget cell(List<Widget> lines) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: lines,
      ),
    );
    Widget head(String text) =>
        cell([Text(text, style: faint?.copyWith(fontWeight: FontWeight.w600))]);
    const none = Text('—');
    Widget spread(TrackerTimeSpread? spread, String key) {
      if (spread == null) return cell(const [none]);
      final open = widget.onOpenTask;
      return cell([
        Tooltip(
          message: words.trackerStagesSpreadTip,
          child: Text(formatDuration(words, spread.median)),
        ),
        Tooltip(
          message: words.trackerStagesLongestTip(spread.longestTask),
          child: InkWell(
            key: Key('tracker-stages-$key'),
            onTap: open == null ? null : () => open(spread.longestTask),
            child: Text(
              formatDuration(words, spread.longest),
              style: faint?.copyWith(
                decoration: open == null ? null : TextDecoration.underline,
              ),
            ),
          ),
        ),
      ]);
    }

    return Table(
      key: const Key('tracker-stages-table'),
      columnWidths: const {
        0: FlexColumnWidth(1.4),
        1: FlexColumnWidth(),
        2: FlexColumnWidth(1.2),
        3: FlexColumnWidth(1.2),
        4: FlexColumnWidth(),
        5: FlexColumnWidth(),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.top,
      children: [
        TableRow(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.dividerColor)),
          ),
          children: [
            head(words.trackerStagesStage),
            head(words.trackerStagesPassed),
            head(words.trackerStagesFirstTime),
            head(words.trackerStagesReturns),
            head(words.trackerStagesWork),
            head(words.trackerStagesWaited),
          ],
        ),
        for (final stage in stats.stages)
          TableRow(
            key: ValueKey('tracker-stages-${stage.stage}'),
            children: [
              cell([Text(stage.name)]),
              cell([
                Text('${stage.passed}'),
                if (stage.skipped > 0)
                  Tooltip(
                    message: [
                      for (final skip in stage.skips)
                        skip.reason.isEmpty
                            ? '#${skip.task}'
                            : '#${skip.task}: ${skip.reason}',
                      if (stage.skipsMore > 0)
                        words.trackerStagesSkipsMore(stage.skipsMore),
                    ].join('\n'),
                    child: Text(
                      words.trackerStagesSkipped(stage.skipped),
                      key: Key('tracker-stages-skipped-${stage.stage}'),
                      style: faint,
                    ),
                  ),
              ]),
              cell([
                if (stage.decided == 0)
                  none
                else
                  Text(words.trackerStagesOf(stage.firstTime, stage.decided)),
                if (stage.hint case final hint?)
                  Tooltip(
                    message: switch (hint) {
                      TrackerStageHint.letGo => words.trackerStagesLetGoTip,
                      TrackerStageHint.hold => words.trackerStagesHoldTip,
                    },
                    child: Text(
                      switch (hint) {
                        TrackerStageHint.letGo => words.trackerStagesLetGo,
                        TrackerStageHint.hold => words.trackerStagesHold,
                      },
                      style: small?.copyWith(
                        color: switch (hint) {
                          TrackerStageHint.letGo => theme.colorScheme.primary,
                          TrackerStageHint.hold => theme.colorScheme.error,
                        },
                      ),
                    ),
                  ),
              ]),
              cell([
                // A stage with rules opens with no returns too: a rule that
                // helped is looked at there (review of task 103, finding 2).
                if (_hasNotes(stage))
                  Tooltip(
                    message: words.trackerStagesReturnsTip,
                    child: InkWell(
                      key: Key('tracker-stages-returns-${stage.stage}'),
                      onTap: _noting || _busy
                          ? null
                          : () => setState(() {
                              _open = _open == stage.stage ? null : stage.stage;
                              _editing = null;
                              _noteLine = null;
                            }),
                      child: Text(
                        '${stage.returns}',
                        style: TextStyle(
                          decoration: TextDecoration.underline,
                          fontWeight: _open == stage.stage
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                    ),
                  )
                else if (stage.returns == 0)
                  none
                else
                  Text('${stage.returns}'),
                if (stage.returnsFrom.isNotEmpty)
                  Tooltip(
                    message: words.trackerStagesReturnsFromTip,
                    child: Text(
                      [
                        for (final MapEntry(:key, :value)
                            in stage.returnsFrom.entries.toList()..sort(
                              (a, b) => b.value != a.value
                                  ? b.value.compareTo(a.value)
                                  : a.key.compareTo(b.key),
                            ))
                          '${names[key] ?? (key.isEmpty ? '?' : key)} $value',
                      ].join(', '),
                      style: faint,
                    ),
                  ),
              ]),
              spread(stage.work, 'work-${stage.stage}'),
              spread(stage.waited, 'waited-${stage.stage}'),
            ],
          ),
      ],
    );
  }

  /// The block of [stage] under the table: its rules, each with when it was
  /// written, the returns after and «Remove»; then the owner's words before
  /// returns to it, each with its task, «To a rule» and «Not needed».
  Widget _notes(
    BuildContext context,
    AppLocalizations words,
    TrackerStageStats stats,
    TrackerStageFigures stage,
  ) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final faint = small?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final names = {for (final stage in stats.stages) stage.stage: stage.name};
    final open = widget.onOpenTask;
    // Nothing is pressed while the figures are asked again: they may be
    // of another choice (review of task 103, finding 3).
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
      child: Text(label, style: small),
    );
    return Padding(
      key: Key('tracker-stages-notes-${stage.stage}'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            words.trackerStagesNotesTitle(stage.name),
            style: theme.textTheme.titleSmall,
          ),
          if (stage.rules.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(words.trackerStagesRules, style: faint),
            for (final rule in stage.rules)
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
                          Text(rule.text, style: small),
                          Text(
                            // As the feed says a time: the local offset
                            // is no news (review of task 163, finding 7).
                            words.trackerStagesRuleAdded(
                              trackerWhen(words, rule.added),
                              rule.returnsAfter,
                            ),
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
                          stage.stage,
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
          const SizedBox(height: 6),
          if (stage.comments.isEmpty && stage.commentsMore == 0)
            Text(words.trackerStagesNoComments, style: faint)
          else ...[
            Text(words.trackerStagesComments, style: faint),
            for (final comment in stage.comments)
              Padding(
                key: Key(
                  'tracker-stages-comment-${_returnName(comment.task, comment.at, comment.nth)}',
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
                          onTap: open == null ? null : () => open(comment.task),
                          child: Text(
                            '#${comment.task}',
                            style: small?.copyWith(
                              decoration: open == null
                                  ? null
                                  : TextDecoration.underline,
                            ),
                          ),
                        ),
                        Text(switch (comment.from) {
                          final from? => words.trackerStagesCommentFrom(
                            trackerWhen(words, comment.at),
                            names[from] ?? from,
                          ),
                          null => trackerWhen(words, comment.at),
                        }, style: faint),
                      ],
                    ),
                    Tooltip(
                      message: comment.words,
                      child: Text(
                        comment.words,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    ),
                    if (_editing ==
                        _returnName(comment.task, comment.at, comment.nth))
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
                                      stage.stage,
                                      task: comment.task,
                                      at: comment.at,
                                      nth: comment.nth,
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
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          button(
                            words.trackerStagesToRule,
                            Key(
                              'tracker-stages-to-rule-${_returnName(comment.task, comment.at, comment.nth)}',
                            ),
                            () => setState(() {
                              _editing = _returnName(
                                comment.task,
                                comment.at,
                                comment.nth,
                              );
                              _rule.text = comment.words
                                  .split(RegExp(r'\s+'))
                                  .where((word) => word.isNotEmpty)
                                  .join(' ');
                              _noteLine = null;
                            }),
                          ),
                          button(
                            words.trackerStagesDismiss,
                            Key(
                              'tracker-stages-dismiss-${_returnName(comment.task, comment.at, comment.nth)}',
                            ),
                            () => unawaited(
                              _press(
                                'dismiss_return',
                                stage.stage,
                                task: comment.task,
                                at: comment.at,
                                nth: comment.nth,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            // The older words the answer left out to stay within its size
            // (task 165).
            if (stage.commentsMore > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  words.trackerStagesCommentsMore(stage.commentsMore),
                  key: Key('tracker-stages-comments-more-${stage.stage}'),
                  style: faint,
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
      ),
    );
  }
}
