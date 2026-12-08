import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart' show formatDuration;
import '../console/console_font.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../panel/blocks/section_colours.dart';
import 'tracker_grid.dart';
import 'tracker_model.dart';
import 'tracker_row_parts.dart' show trackerGlyph;
import 'tracker_stage_actions.dart' show trackerStageOf;

/// Where a stage of a cycle stands for an item, as the helper's
/// `stageFields` says it to the sessions: [passed] before the current one
/// and entered, [skipped], [missed] before the current one and neither
/// entered nor skipped — added to the workflow since — the [current] one,
/// and [ahead].
enum TrackerStageState { passed, skipped, missed, current, ahead }

/// Where each stage of [cycle] stands for [item]: the current one first,
/// then a stage it skipped is skipped; before the current one, passed when
/// entered, missed otherwise; after it, ahead. With its stage not in the
/// cycle, a stage it skipped is still skipped, the ones it entered are
/// passed and the rest ahead. A closed
/// item has no current stage: the one it closed on is passed when the item
/// is done — an epic or a release closed, which has no status but its
/// `closed`, as the helper's archive reads it — and ahead when it is
/// dropped: «в выполненных задач этап приёмки выделен жирным, будто он
/// до сих пор выполняется» (the owner, task 122).
List<TrackerStageState> trackerStageStates(
  List<TrackerStageMark> cycle,
  TrackerItem item,
) {
  final key = trackerStageOf(item);
  final at = key == null ? -1 : cycle.indexWhere((stage) => stage.id == key);
  final done = item.isEpic || item.isRelease
      ? item.closed != null
      : item.status == TrackerStatus.done;
  return [
    for (final (index, stage) in cycle.indexed)
      if (index == at)
        done
            ? TrackerStageState.passed
            : item.status == TrackerStatus.dropped
            ? TrackerStageState.ahead
            : TrackerStageState.current
      else if (item.skipped.contains(stage.id))
        TrackerStageState.skipped
      else if (at < 0)
        item.entered.contains(stage.id)
            ? TrackerStageState.passed
            : TrackerStageState.ahead
      else if (index < at)
        item.entered.contains(stage.id)
            ? TrackerStageState.passed
            : TrackerStageState.missed
      else
        TrackerStageState.ahead,
  ];
}

/// The stages of [cycle] in one line of the console's grid, as a task's tab
/// says them under its heading: a stage passed in [colour] with a tick in
/// the palette's green before it, one skipped quiet and struck out with a
/// cross in the palette's red before it and the reason [reasons] says over
/// it, one not passed quiet with a dashed line under it and why
/// over it, the current one bold (a closed item has none,
/// [trackerStageStates]), those ahead quiet. A key [item] stands at
/// that the cycle no longer has goes first, quiet, with that said over it.
/// A stage with limits (task 72) the item stands on or stopped at says its
/// counts after its name, quiet: «круг 2 из 3 · 40 мин из 2 ч»; in the
/// colour of a call once the task stopped at a limit of it.
/// When the tab is narrower than the line, it goes on below, a stage with
/// the arrow and the tick before it: «не делай перемотку при ряд
/// не влезает. делай перенос на другую строку. стрелку слева переноси
/// вместе с этапом».
class TrackerStageStrip extends StatelessWidget {
  const TrackerStageStrip({
    super.key,
    required this.cycle,
    required this.item,
    required this.reasons,
    this.colour,
  });

  final List<TrackerStageMark> cycle;
  final TrackerItem item;

  /// Why a session skipped a stage, by the stage's key
  /// ([TrackerTask.skipReasons]).
  final Map<String, String> reasons;

  /// The colour of a stage passed; the text's own when none.
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final brightness = Theme.of(context).brightness;
    final ink = colour ?? DefaultTextStyle.of(context).style.color;
    final plain = grid.text.copyWith(color: ink);
    final quiet = grid.text.copyWith(
      color: ink == null ? null : timeColour(brightness, ink),
    );
    Widget said(String id, String text, TextStyle style, {String? tip}) {
      final word = Text(
        text,
        key: ValueKey('tracker-stage-$id'),
        style: style,
        strutStyle: grid.strut,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
      return tip == null
          ? word
          : Tooltip(
              message: tip,
              waitDuration: const Duration(milliseconds: 400),
              child: word,
            );
    }

    Widget arrow(String id) => Text(
      '› ',
      key: ValueKey('tracker-stage-arrow-$id'),
      style: quiet,
      strutStyle: grid.strut,
      maxLines: 1,
      softWrap: false,
    );
    // A sign before a stage's word, in [hue] of the palette, going with the
    // word when the line wraps. A word longer than the line is cut there,
    // its sign kept (review of task 89, finding 1).
    Widget signed(String key, String sign, SectionHue hue, Widget word) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$sign ',
          key: ValueKey(key),
          style: grid.text.copyWith(color: sectionHueColour(hue, brightness)),
          strutStyle: grid.strut,
          maxLines: 1,
          softWrap: false,
        ),
        Flexible(child: word),
      ],
    );
    // «сделай галочку у пройденных этапов» (the owner, 2026-12-03): on the
    // last stage nothing ahead is dimmed, and the colour alone did not say
    // what was passed. The tick is the tracker's own sign of done, in the
    // palette's green, and a stage skipped is crossed in its red:
    // «галочку выполнения этапа сделать зелёной (из палитры), а отменённым
    // этапам добавь красный (из палитры) крестик» (the owner's task 89).
    Widget ticked(String id, String text) => signed(
      'tracker-stage-tick-$id',
      trackerGlyph(TrackerStatus.done),
      SectionHue.green,
      said(id, text, plain),
    );
    Widget crossed(String id, Widget word) =>
        signed('tracker-stage-cross-$id', '✗', SectionHue.red, word);
    // The counts of the stage the item stands on, an item of the line of
    // their own after its word: on a line too short for both they go on
    // below, and the word keeps its line (review of task 89, round 2).
    Widget? counts(TrackerStageMark stage) {
      final counts = trackerLimitCounts(words, stage, item);
      if (counts == null) return null;
      return Text(
        '· $counts',
        key: ValueKey('tracker-stage-limits-${stage.id}'),
        style: item.limits?.over == null
            ? quiet
            : grid.text.copyWith(color: markCalling(brightness)),
        strutStyle: grid.strut,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
    }

    final key = trackerStageOf(item);
    final gone = key != null && !cycle.any((stage) => stage.id == key);
    final states = trackerStageStates(cycle, item);
    // Each stage with whether an arrow stands before it: the first does
    // not, nor the counts after the current one.
    final stages = <(String, Widget, bool)>[
      if (gone)
        (key, said(key, key, quiet, tip: words.trackerStageGone(key)), false),
      for (final (index, stage) in cycle.indexed) ...[
        (
          stage.id,
          switch (states[index]) {
            TrackerStageState.passed => ticked(stage.id, stage.name),
            TrackerStageState.skipped => crossed(
              stage.id,
              said(
                stage.id,
                stage.name,
                quiet.copyWith(decoration: TextDecoration.lineThrough),
                tip: switch (reasons[stage.id]) {
                  final reason? => words.trackerStageSkippedTip(reason),
                  null => null,
                },
              ),
            ),
            TrackerStageState.missed => said(
              stage.id,
              stage.name,
              quiet.copyWith(
                decoration: TextDecoration.underline,
                decorationStyle: TextDecorationStyle.dashed,
              ),
              tip: words.trackerStageMissedTip,
            ),
            TrackerStageState.current => said(
              stage.id,
              stage.name,
              grid.bold.copyWith(color: ink),
            ),
            TrackerStageState.ahead => said(stage.id, stage.name, quiet),
          },
          gone || index > 0,
        ),
        if (states[index] == TrackerStageState.current)
          if (counts(stage) case final counts?) (stage.id, counts, false),
      ],
    ];
    return Wrap(
      key: const ValueKey('tracker-task-stages'),
      spacing: grid.across(1),
      children: [
        for (final (id, stage, arrowed) in stages)
          !arrowed
              ? stage
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    arrow(id),
                    Flexible(child: stage),
                  ],
                ),
      ],
    );
  }
}

/// The counts of [item] on the stage with limits it stands on (task 72), as
/// its cycle in [ref] marks the stage; none without them.
String? trackerItemLimitCounts(
  AppLocalizations words,
  TrackerItem item,
  TrackerWorkflowRef? ref,
) {
  final key = item.limits?.stage;
  if (key == null) return null;
  final stage = ref?.cycleOf(item)?.where((mark) => mark.id == key).firstOrNull;
  return stage == null ? null : trackerLimitCounts(words, stage, item);
}

/// The counts of [stage] for [item] (task 72): its round of the rounds
/// allowed and its time of work of the time allowed, with what the owner
/// added, as far as the stage has those limits; none for a stage without
/// limits or one [item] has no counts on.
String? trackerLimitCounts(
  AppLocalizations words,
  TrackerStageMark stage,
  TrackerItem item,
) {
  final limits = item.limits;
  if (limits == null || limits.stage != stage.id) return null;
  final rounds = stage.rounds;
  final limit = stage.limit;
  final parts = [
    if (rounds != null)
      words.trackerLimitRounds(limits.round, rounds + limits.extraRounds),
    if (limit != null)
      words.trackerLimitTime(
        formatDuration(words, limits.worked),
        formatDuration(words, limit + limits.extraTime),
      ),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
