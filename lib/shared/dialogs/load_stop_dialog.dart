import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../app/formatting.dart';
import '../../core/model/load_desk.dart';
import '../../l10n/app_localizations.dart';

/// Asks the owner before a run of the load desk is stopped, or killed when
/// it is stopping already and TERM did not end it ([kill]) — task 151, R12.
///
/// The look of the questions before a process is stopped, and nothing else
/// of that flow: the run is stopped, not its session, which goes on and sees
/// its command end. [who] is the session's name as the window calls it,
/// [places] how many places the desk has. The focus goes to the way out:
/// what waits behind the other button cannot be undone. With [ofQueue] it is
/// a command of a project's queue (task 544).
///
/// True when the owner agreed; false for the way out, Escape, or a click
/// outside.
Future<bool> askLoadStop(
  BuildContext context, {
  required LoadRun run,
  required String who,
  required int places,
  required bool kill,
  required DateTime now,
  bool ofQueue = false,
}) async {
  final agreed = await showAppDialog<bool>(
    dialog: ActOf.loadStop,
    context: context,
    builder: (context) => _LoadStopDialog(
      run: run,
      who: who,
      places: places,
      kill: kill,
      now: now,
      ofQueue: ofQueue,
    ),
  );
  return agreed ?? false;
}

class _LoadStopDialog extends StatelessWidget {
  const _LoadStopDialog({
    required this.run,
    required this.who,
    required this.places,
    required this.kill,
    required this.now,
    required this.ofQueue,
  });

  final LoadRun run;
  final String who;
  final int places;
  final bool kill;
  final DateTime now;
  final bool ofQueue;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final command = run.command.join(' ');
    String ofTime(DateTime moment) =>
        formatDuration(words, now.difference(moment));
    final facts = [
      Text(words.loadStopWho(who, run.label)),
      Text(switch (run) {
        LoadHolder(:final place, :final heldSince, :final since) =>
          words.loadStopFacts(
            command,
            place,
            places,
            ofTime(heldSince ?? since),
          ),
        LoadStanding(:final stoodAt) => words.loadStopStandingFacts(
          command,
          ofTime(stoodAt),
        ),
        LoadWaiter() => command,
      }, style: quiet),
    ];
    if (kill) {
      return AppDialog(
        title: ofQueue ? words.queueKillTitle : words.loadKillTitle,
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopLeaveRunning),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.loadKillConfirm),
          ),
        ],
        children: [
          ...facts,
          const SizedBox(height: 12),
          Text(ofQueue ? words.queueKillBody : words.loadKillBody),
          const SizedBox(height: 12),
          Text(ofQueue ? words.queueKillWarning : words.loadKillWarning),
        ],
      );
    }
    return AppDialog(
      title: ofQueue ? words.queueStopTitle : words.loadStopTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            ofQueue ? words.queueStopCommand : words.rowActionStopRun,
          ),
        ),
      ],
      children: [
        ...facts,
        const SizedBox(height: 16),
        Text(words.stopWill),
        const SizedBox(height: 8),
        _Step(ofQueue ? words.queueStopStepTell : words.loadStopStepTell),
        _Step(ofQueue ? words.queueStopStepTerm : words.loadStopStepTerm),
        if (run is LoadHolder) _Step(words.loadStopStepPlace),
        const SizedBox(height: 12),
        // A periodic task's run is no session's (task 152). One that stands
        // is stopped whole: none of its command goes on without the part that
        // stood. Of one going only this step is, and its script goes on as it
        // would after a command that failed.
        Text(switch (run.routine) {
          final routine? =>
            run is LoadStanding
                ? words.loadStopTaskStays(routine.key)
                : words.loadStopTaskStep(routine.key),
          null when !ofQueue => words.loadStopSessionStays,
          null
              when run.session != null ||
                  run.sessionName != null ||
                  run.foreign =>
            words.queueStopSessionStays,
          null => words.queueStopTerminalStays,
        }),
      ],
    );
  }
}

/// One thing the stop will do, after a dot.
class _Step extends StatelessWidget {
  const _Step(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('· '),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// Asks the owner before the command of a routine's run is stopped from the
/// load block (task 606), called [title].
Future<bool> askRoutineRunStop(
  BuildContext context, {
  required String title,
}) async {
  final agreed = await showAppDialog<bool>(
    dialog: ActOf.loadStop,
    context: context,
    builder: (context) {
      final words = AppLocalizations.of(context)!;
      return AppDialog(
        title: words.routineRunStopTitle,
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.routineRunStopConfirm),
          ),
        ],
        children: [Text(words.routineRunStopBody(title))],
      );
    },
  );
  return agreed ?? false;
}
