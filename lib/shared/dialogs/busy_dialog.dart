import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../console/busy_question.dart';
import '../../l10n/app_localizations.dart';

/// «Не отслеживать» over a bottom terminal that runs a command: closing the
/// console ends it, so the owner is asked first, as at Cmd-Q. True when they
/// said to stop watching.
Future<bool> confirmStopWatchingBusy(
  BuildContext context, {
  required String name,
  required List<({String agent, String program})> pairs,
}) => _confirmClosingBusy(
  context,
  title: (words) => words.stopWatchingBusyTitle(name),
  action: (words) => words.compactStopWatching,
  pairs: pairs,
);

/// The bin on the row of a terminal that has run something: closing it
/// loses what it printed, and ends what its shell runs — [pairs], none when
/// it runs nothing. The owner's word of 2026-10-22: «важно не только
/// выполнение команды, но и вывод в консоли. его нельзя так просто
/// потерять». True when they said to close it.
Future<bool> confirmCloseTerminal(
  BuildContext context, {
  required String name,
  required List<({String agent, String program})> pairs,
}) => _confirmClosingBusy(
  context,
  title: (words) => words.closeTerminalTitle(name),
  action: (words) => words.rowActionCloseTerminal,
  pairs: pairs,
  lost: (words) => words.closeTerminalLosesOutput,
);

Future<bool> _confirmClosingBusy(
  BuildContext context, {
  required String Function(AppLocalizations words) title,
  required String Function(AppLocalizations words) action,
  required List<({String agent, String program})> pairs,
  String Function(AppLocalizations words)? lost,
}) async =>
    await showAppDialog<bool>(
      dialog: ActOf.closeBusy,
      context: context,
      builder: (context) => _ClosingBusyDialog(
        title: title,
        action: action,
        pairs: pairs,
        lost: lost,
      ),
    ) ==
    true;

class _ClosingBusyDialog extends StatelessWidget {
  const _ClosingBusyDialog({
    required this.title,
    required this.action,
    required this.pairs,
    this.lost,
  });

  final String Function(AppLocalizations words) title;
  final String Function(AppLocalizations words) action;
  final List<({String agent, String program})> pairs;

  /// What else goes for good, said after what runs, and the button in the
  /// red of what cannot be undone; nothing keeps the plain one.
  final String Function(AppLocalizations words)? lost;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: title(words),
      actions: [
        TextButton(
          // The way out has the focus: Return must not end a build.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.quitBusyCancel),
        ),
        FilledButton(
          style: lost == null
              ? null
              : FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action(words)),
        ),
      ],
      children: [
        if (pairs.isNotEmpty) Text(busyMessage(words, pairs)),
        if (lost case final lost?) ...[
          if (pairs.isNotEmpty) const SizedBox(height: 8),
          Text(lost(words)),
        ],
      ],
    );
  }
}
