import '../app/formatting.dart' show formatDuration;
import '../l10n/app_localizations.dart';
import 'tracker_model.dart';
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
/// до сих пор выполняется» (the owner, task 122). A deferred one has none
/// either, no work going on it: its stage is ahead till it is back in the
/// plan (task 508).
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
            : item.status == TrackerStatus.dropped ||
                  item.status == TrackerStatus.deferred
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
