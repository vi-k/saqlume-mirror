import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/own_rules.dart';
import '../../l10n/app_localizations.dart';

/// A press on a foreign job that no terminal shows: asks whether to show it
/// in the app's console, and makes it Saqlume's when the owner says yes. True
/// when it is Saqlume's now, and the console may open on it. A codex thread
/// no window shows is asked of the same way, and goes on in a terminal of the
/// window rather than in a console.
///
/// It asks because the console is what makes a session Saqlume's, with its
/// tools: the owner's word of 2026-10-20, «давать ей наш терминал и этим самым
/// делать своей можем только после согласия пользователя». See
/// `docs/records/2026-10-20-own-means-our-terminal-design.md`.
///
/// What a yes opens — [show] — opens at once, beside the mark, as the button
/// that makes a session Saqlume's opens it: the owner's word of 2026-10-30,
/// «сразу делать то, что ожидаем. и только потом подтверждать (или
/// отвергать)». A refused mark takes it back by [takeBack]; with none, what
/// was opened stays.
///
/// One question at a time for a session: a press on its row or its banner
/// while the question is up asks nothing more, and opens nothing. The answer
/// counts for the row as it is when the owner gives it: the session may have
/// ended, or become Saqlume's, or gone into a terminal while he read.
///
/// [showsAnotherJob] is the host's word on a terminal gone to another job's
/// console, `PanelHost.showsAnotherJob`: a row still naming one has no
/// terminal, and is shown on a yes as one with none is. See
/// `asksBeforeShowing`.
Future<bool> adoptSession(
  BuildContext context,
  AppController controller,
  AgentSession session, {
  Future<void> Function()? show,
  Future<void> Function()? takeBack,
  bool Function(String tty, String job)? showsAnotherJob,
}) async {
  final asking = _asking[controller] ??= <String>{};
  if (!asking.add(session.id)) return false;
  try {
    return await _adopt(
      context,
      controller,
      session,
      show: show,
      takeBack: takeBack,
      showsAnotherJob: showsAnotherJob,
    );
  } finally {
    asking.remove(session.id);
  }
}

/// The sessions [adoptSession] is asking about, by controller: the panel and
/// the banners ask through the same one.
final _asking = Expando<Set<String>>();

Future<bool> _adopt(
  BuildContext context,
  AppController controller,
  AgentSession session, {
  Future<void> Function()? show,
  Future<void> Function()? takeBack,
  bool Function(String tty, String job)? showsAnotherJob,
}) async {
  // Asked of the navigator, as the remove flow is: it outlives every section
  // the window shows.
  final navigator = Navigator.of(context, rootNavigator: true);
  final approved = await showAppDialog<bool>(
    dialog: ActOf.sessionShow,
    context: navigator.context,
    // By the name its row goes by, `panelLabel` of the panel: the one the
    // owner gave it comes first where Claude Code lost that.
    builder: (context) => _ShowSessionDialog(
      name: session.forgottenName ?? session.name ?? session.cwdBasename,
      thread: session.isThreadRow,
    ),
  );
  if (approved != true) return false;
  // A session gone opens nothing. One Saqlume's already opens with no mark.
  // One a terminal shows now is no longer the app's to open: marked, it
  // would be a foreign terminal's session with Saqlume's tools.
  final now = _rowNow(controller, session);
  if (now == null) return false;
  if (now.own == true) {
    await _quietly(show);
    return true;
  }
  final terminalGone =
      showsAnotherJob != null && terminalGoneTo(now, showsAnotherJob);
  if (!asksBeforeShowing(now, terminalGone: terminalGone)) return false;
  final marking = markOwn(controller, now, own: true);
  await _quietly(show);
  final marked = await marking;
  if (!marked) await _quietly(takeBack);
  return marked;
}

/// The row of [session] as the controller has it now: by its id, else by its
/// job or its thread, which a woken job or thread keeps under a new id.
AgentSession? _rowNow(AppController controller, AgentSession session) {
  final rows = controller.agentRows;
  return rows.where((row) => row.id == session.id).firstOrNull ??
      switch ((session.jobId, session.threadId)) {
        (final job?, _) => rows.where((row) => row.jobId == job).firstOrNull,
        (null, final thread?) =>
          rows.where((row) => row.threadId == thread).firstOrNull,
        (null, null) => null,
      };
}

/// Runs a step of the host's: what it answers is its business, and a press
/// must not throw out of the question.
Future<void> _quietly(Future<void> Function()? step) async {
  if (step == null) return;
  try {
    await step();
  } catch (_) {}
}

/// Marks a row Saqlume's or foreign. An unloaded row of Claude Code by its
/// job: its id is the job's row and no process's, and the conversation woken
/// from it is told apart by its job alone. An unloaded codex thread by its
/// row, which the helper knows by its thread.
///
/// The row wears the mark from the press on; a refusal takes it back.
Future<bool> markOwn(
  AppController controller,
  AgentSession session, {
  required bool own,
}) => switch (session.unloaded?.jobId) {
  final job? => controller.setSessionOwn(jobId: job, row: session.id, own: own),
  null => controller.setSessionOwn(
    sessionId: session.id,
    row: session.id,
    own: own,
  ),
};

class _ShowSessionDialog extends StatelessWidget {
  const _ShowSessionDialog({required this.name, required this.thread});

  final String name;

  /// Whether it is a codex thread, which goes on in a terminal of the window.
  final bool thread;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.showSessionTitle(name),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.showSessionCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.showSessionShow),
        ),
      ],
      children: [
        Text(thread ? words.showSessionBodyThread : words.showSessionBody),
      ],
    );
  }
}
