import 'package:material_ui/material_ui.dart';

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
/// what waits behind the other button cannot be undone.
///
/// True when the owner agreed; false for the way out, Escape, or a click
/// outside.
Future<bool> askLoadStop(
  BuildContext context, {
  required LoadHolder holder,
  required String who,
  required int places,
  required bool kill,
  required DateTime now,
}) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => _LoadStopDialog(
      holder: holder,
      who: who,
      places: places,
      kill: kill,
      now: now,
    ),
  );
  return agreed ?? false;
}

class _LoadStopDialog extends StatelessWidget {
  const _LoadStopDialog({
    required this.holder,
    required this.who,
    required this.places,
    required this.kill,
    required this.now,
  });

  final LoadHolder holder;
  final String who;
  final int places;
  final bool kill;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final length = formatDuration(
      words,
      now.difference(holder.heldSince ?? holder.since),
    );
    final facts = [
      Text(words.loadStopWho(who, holder.label)),
      Text(
        words.loadStopFacts(
          holder.command.join(' '),
          holder.place,
          places,
          length,
        ),
        style: quiet,
      ),
    ];
    if (kill) {
      return AppDialog(
        title: words.loadKillTitle,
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
          Text(words.loadKillBody),
          const SizedBox(height: 12),
          Text(words.loadKillWarning),
        ],
      );
    }
    return AppDialog(
      title: words.loadStopTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.rowActionStopRun),
        ),
      ],
      children: [
        ...facts,
        const SizedBox(height: 16),
        Text(words.stopWill),
        const SizedBox(height: 8),
        _Step(words.loadStopStepTell),
        _Step(words.loadStopStepTerm),
        _Step(words.loadStopStepPlace),
        const SizedBox(height: 12),
        Text(words.loadStopSessionStays),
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
