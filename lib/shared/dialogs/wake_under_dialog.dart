import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../console/job_login.dart';
import '../../l10n/app_localizations.dart';
import '../../launch/launch_login.dart';

/// A login picked in the card of a conversation of Saqlume's: [wake] moves
/// the job to it — an unloaded one and nothing more, one with its process
/// unloaded first and woken after — and only a job left where it was says
/// anything — why, in a dialog. A conversation that moved is its own
/// answer: its row names the new login from the press on, as [wake] has it.
///
/// [cutsTurn] is a conversation asking a permission mid-turn: the restart
/// cuts that turn off, and the owner is asked first, as «Выгрузить» asks.
Future<void> runWakeUnderFlow(
  BuildContext context, {
  required String job,
  required LaunchLogin login,
  required Future<JobLoginChange> Function(String job, LaunchLogin login) wake,
  bool cutsTurn = false,
}) async {
  // Asked of the navigator, as the other flows of a row are: it outlives the
  // card the press came from.
  final navigator = Navigator.of(context, rootNavigator: true);
  if (cutsTurn) {
    final approved = await showAppDialog<bool>(
      dialog: ActOf.sessionLogin,
      context: navigator.context,
      builder: (context) => const _CutsTurnDialog(),
    );
    if (approved != true || !navigator.mounted) return;
  }
  final change = await wake(job, login);
  if (change is! JobLoginNotChanged || !navigator.mounted) return;
  await showAppDialog<void>(
    dialog: ActOf.sessionLoginFailed,
    context: navigator.context,
    builder: (context) => _NotChangedDialog(trouble: change.trouble),
  );
}

class _CutsTurnDialog extends StatelessWidget {
  const _CutsTurnDialog();

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return AppDialog(
      title: words.wakeUnderCutsTurnTitle,
      actions: [
        TextButton(
          // The focus goes to the way out: a turn cut off is not given back.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.wakeUnderCutsTurnRestart),
        ),
      ],
      children: [
        Text(words.wakeUnderCutsTurnBody),
        const SizedBox(height: 8),
        Text(words.wakeUnderCutsTurnKept),
      ],
    );
  }
}

class _NotChangedDialog extends StatelessWidget {
  const _NotChangedDialog({required this.trouble});

  final JobLoginTrouble trouble;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.wakeUnderFailedTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopClose),
        ),
      ],
      children: [
        Text(switch (trouble) {
          JobLoginTrouble.notAJob => words.wakeUnderNotAJob,
          JobLoginTrouble.gone => words.wakeUnderGone,
          JobLoginTrouble.unreadable => words.wakeUnderUnreadable,
          JobLoginTrouble.notWritten => words.wakeUnderNotWritten,
          JobLoginTrouble.notUnloaded => words.wakeUnderNotUnloaded,
          JobLoginTrouble.atWork => words.wakeUnderAtWork,
          JobLoginTrouble.changing => words.wakeUnderChanging,
        }),
      ],
    );
  }
}
