import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../console/job_removal.dart';
import '../../core/model/window_values.dart';
import '../../l10n/app_localizations.dart';
import 'session_held_lines.dart';

/// «Удалить» on a row of a job: asks, has Claude Code delete [job], and says
/// what came of it only when the job is still there. True when it is gone.
///
/// A job that went says nothing more: its row leaves the list at the helper's
/// next look, and that is the answer. [atWork] is a row whose process is
/// still there: the question says Claude Code stops it first.
///
/// [first] is what goes before the removal once the owner said yes — a
/// codex window closed, whose conversation codex then deletes — and says
/// whether it went: one that did not has said why itself, and the removal
/// is not asked.
///
/// [turn] says whether the session has a turn going, as it stands while the
/// question is up: the question says the answer it began is lost, rather
/// than only that it runs. [held] is what it holds
/// in the trackers, named with what becomes of it; [removed] goes after a
/// removal that went, to let that go (task 193).
///
/// [asked], the owner has said yes elsewhere, under the session's own
/// Conversation (task 583): no question of its own, all the rest the same.
///
/// [plate] names the session at the top, as its row does: the question is
/// read at a glance, and a deletion of the wrong row shows at once (task
/// 395, the owner's word of 2026-12-16, «нужно сделать так, чтобы можно было
/// быстро прочитать»).
Future<bool> runRemoveFlow(
  BuildContext context, {
  required String job,
  required Future<JobRemoval> Function(String job) remove,
  bool atWork = false,
  SessionTurn? turn,
  bool codex = false,
  Future<bool> Function()? first,
  SessionHeld? held,
  Future<void> Function()? removed,
  SessionPlateSource? plate,
  bool asked = false,
}) async {
  // Asked of the navigator, as the stop flow is: it outlives every section
  // the window shows.
  final navigator = Navigator.of(context, rootNavigator: true);
  final approved =
      asked ||
      (await showAppDialog<bool>(
            dialog: ActOf.sessionRemove,
            context: navigator.context,
            builder: (context) => _RemoveConfirmDialog(
              plate: plate,
              atWork: atWork,
              turn: turn,
              codex: codex,
              held: held,
            ),
          ) ??
          false);
  if (!approved || !navigator.mounted) return false;
  if (first != null && !await first()) return false;
  final removal = await remove(job);
  if (removal is JobRemoved) {
    await removed?.call();
    return true;
  }
  if (!navigator.mounted) return false;
  await showAppDialog<void>(
    dialog: ActOf.sessionRemoveFailed,
    context: navigator.context,
    builder: (context) => _NotDoneDialog(
      title: AppLocalizations.of(context)!.removeFailedTitle,
      codex: codex,
      answer: switch (removal) {
        JobNotRemoved(:final said) => said,
        _ => null,
      },
      trouble: switch (removal) {
        JobRemovalFailed(:final trouble) => trouble,
        _ => null,
      },
    ),
  );
  return false;
}

/// «Выгрузить» on a row at work: asks, has Claude Code stop [job] and keep
/// its conversation, and the row comes back as the unloaded one, which
/// `claude attach` wakes. True when Claude Code said it stopped.
///
/// It asks because the stop takes the process away mid-turn: the owner's
/// word of 2026-10-19, «призрак остановит выполняющуся работу в сессии? если
/// да, то надо его красным. и диалог с предупреждением». [turn] says whether
/// the session has work going, whose work is cut off where it stands, as it
/// stands while the question is up; the question says so.
///
/// A session the owner unloads is not watched, as one the owner stops is not
/// (`runStopFlow`): [silence] is given before Claude Code is asked and taken
/// back when it did not stop. Null when the session was silenced already.
///
/// The row stands unloaded from the press on ([shown]) and comes back when
/// Claude Code did not stop ([takenBack]): the owner's word of 2026-10-30,
/// «сразу делать то, что ожидаем. и только потом подтверждать (или
/// отвергать)».
///
/// [plate] names the session at the top, as for a removal.
Future<bool> runUnloadFlow(
  BuildContext context, {
  required String job,
  required String attach,
  required Future<JobUnload> Function(String job) unload,
  SessionTurn? turn,
  SessionHeld? held,
  Future<void> Function(bool muted)? silence,
  void Function()? shown,
  void Function()? takenBack,
  SessionPlateSource? plate,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final approved = await showAppDialog<bool>(
    dialog: ActOf.sessionUnload,
    context: navigator.context,
    builder: (context) => _UnloadConfirmDialog(
      plate: plate,
      attach: attach,
      turn: turn,
      held: held,
    ),
  );
  if (approved != true || !navigator.mounted) return false;
  shown?.call();
  JobUnload? result;
  try {
    await silence?.call(true);
    result = await unload(job);
  } finally {
    if (result is! JobUnloaded) takenBack?.call();
  }
  if (result is JobUnloaded) return true;
  await silence?.call(false);
  if (!navigator.mounted) return false;
  await showAppDialog<void>(
    dialog: ActOf.sessionUnloadFailed,
    context: navigator.context,
    builder: (context) => _NotDoneDialog(
      title: AppLocalizations.of(context)!.unloadFailedTitle,
      answer: switch (result) {
        JobNotUnloaded(:final said) => said,
        _ => null,
      },
      trouble: switch (result) {
        JobUnloadFailed(:final trouble) => trouble,
        _ => null,
      },
    ),
  );
  return false;
}

class _RemoveConfirmDialog extends StatelessWidget {
  const _RemoveConfirmDialog({
    required this.plate,
    required this.atWork,
    required this.turn,
    required this.codex,
    required this.held,
  });

  /// The session it deletes, as its row names it.
  final SessionPlateSource? plate;

  /// Its process is there: Claude Code stops it first, codex's window is
  /// closed first.
  final bool atWork;

  /// Whether a turn is going: the answer it began is lost.
  final SessionTurn? turn;
  final SessionHeld? held;

  /// A codex thread, which codex deletes: no worktree, nothing to stop.
  final bool codex;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return AppDialog(
      title: words.removeConfirmTitle,
      actions: [
        TextButton(
          // The focus goes to the way out: what waits behind the other button
          // is not undoable.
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
          child: Text(words.agentsRemoveSession),
        ),
      ],
      // One line that says what goes, and only the lines that are about this
      // session: the owner's word of 2026-12-16, «его читать невозможно»
      // (task 395).
      children: [
        SessionPlate(source: plate),
        if (codex) ...[
          Text(words.removeCodexDialogBody),
          SessionTurnLine(
            turn: turn,
            text: words.removeCodexDialogMidTurn,
            loud: true,
          ),
          if (atWork) _Quiet(words.removeCodexDialogWindow),
          SessionHeldLines(held: held, letGo: true, brief: true),
        ] else ...[
          Text(words.removeDialogBody),
          SessionTurnLine(
            turn: turn,
            text: words.removeDialogMidTurn,
            otherwise: atWork ? words.removeDialogStopsFirst : null,
            loud: true,
          ),
          SessionHeldLines(held: held, letGo: true, brief: true),
          _Quiet(words.removeDialogKept),
        ],
      ],
    );
  }
}

class _UnloadConfirmDialog extends StatelessWidget {
  const _UnloadConfirmDialog({
    required this.plate,
    required this.attach,
    required this.turn,
    required this.held,
  });

  /// The session it unloads, as its row names it.
  final SessionPlateSource? plate;
  final SessionHeld? held;

  /// The command that brings the conversation back, in the alias of its
  /// login: [AgentSession.attachCommand].
  final String attach;

  /// Whether work is going, which the unload cuts off.
  final SessionTurn? turn;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return AppDialog(
      title: words.unloadConfirmTitle,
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
          child: Text(words.agentsUnloadSession),
        ),
      ],
      children: [
        SessionPlate(source: plate),
        Text(words.unloadDialogBody(attach)),
        SessionTurnLine(
          turn: turn,
          text: words.unloadDialogMidTurn,
          loud: true,
        ),
        SessionHeldLines(held: held, letGo: false, brief: true),
      ],
    );
  }
}

/// A line of a question that the owner may skip: what the deletion leaves
/// or closes besides, after a gap, in the quiet colour.
class _Quiet extends StatelessWidget {
  const _Quiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// What came of asking Claude Code about a job when it did not do it: its
/// [answer] when it gave one, why it was not asked when it was not.
class _NotDoneDialog extends StatelessWidget {
  const _NotDoneDialog({
    required this.title,
    this.answer,
    this.trouble,
    this.codex = false,
  });

  final String title;

  /// Codex was asked, not Claude Code.
  final bool codex;

  /// Claude Code's own words, as it wrote them; empty when it said nothing.
  /// The worktree it kept is named there, and nowhere else, and the owner
  /// may want the path.
  final String? answer;

  /// Why Claude Code was not asked, or did not answer.
  final JobRemovalTrouble? trouble;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AppDialog(
      title: title,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopClose),
        ),
      ],
      children: switch ((answer, trouble)) {
        (_, final trouble?) => [
          Text(switch (trouble) {
            JobRemovalTrouble.notAJob => words.removeNotAJob,
            JobRemovalTrouble.notAThread => words.removeNotAThread,
            JobRemovalTrouble.noClaude => words.consoleNoClaude,
            JobRemovalTrouble.noCodex => words.consoleNoCodex,
            JobRemovalTrouble.notStarted =>
              codex ? words.removeCodexNotStarted : words.removeNotStarted,
            JobRemovalTrouble.noAnswer =>
              (codex ? words.removeCodexNoAnswer : words.removeNoAnswer)(
                WindowValues.of(context)[WindowNumber.removalWait],
              ),
          }),
        ],
        (final said?, _) when said.isNotEmpty => [
          Text(codex ? words.removeCodexSaid : words.removeClaudeSaid),
          const SizedBox(height: 8),
          Text(said, style: theme.textTheme.bodySmall),
        ],
        _ => [Text(codex ? words.removeCodexSilent : words.removeClaudeSilent)],
      },
    );
  }
}
