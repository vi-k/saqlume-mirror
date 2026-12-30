import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/formatting.dart' show agentSessionStateLabel;
import '../console/busy_question.dart' show busyPairs;
import '../console/job_login.dart';
import '../console/job_removal.dart';
import '../core/model/agent_session.dart';
import '../core/model/own_rules.dart' show isCodexWindow;
import '../l10n/app_localizations.dart';
import '../launch/launch_login.dart';
import '../launch/new_session_rules.dart'
    show cutsTurnToSwitchLogin, switchesLoginNow;
import '../shared/dialogs/busy_dialog.dart';
import '../shared/dialogs/remove_dialog.dart';
import '../shared/dialogs/session_held_lines.dart';
import '../shared/dialogs/show_session_dialog.dart';
import '../shared/dialogs/stop_dialog.dart';
import '../shared/dialogs/wake_under_dialog.dart';
import 'blocks/agent_sections.dart' show sameAgentFolder;
import 'blocks/agents_block.dart'
    show
        endsOnlyInCentre,
        isAtWork,
        isCalling,
        panelLabel,
        panelRowName,
        sessionMark;
import 'compact_panel.dart' show openSession;
import 'panel_host.dart';

/// What a session's card does when a button in it is pressed, wherever the
/// card stands: beside the session's row on the Agents block, and over the
/// session's name in the window's line of state — «сделай кнопки
/// всегда, и у карточки сессии тоже», «сделай так же, как с трекером» (the
/// owner's task 74, 2026-12-04). The panel and the line's cards
/// (`SessionHeldCards`) both carry it.
mixin SessionPresses<T extends StatefulWidget> on State<T> {
  /// The app's state the presses read and change.
  AppController get sessionsController;

  /// What the presses ask of the window.
  PanelHost get sessionsHost;

  /// Closes the card before a press that changes what it describes or asks
  /// first: the panel's card; the line's goes as the pointer leaves it.
  void closeSessionCard();

  /// </> in a session's card, while the Mac has an editor to open with.
  void Function(String folder)? get openSessionFolderInEditor =>
      sessionsHost.codeEditors.installed.isEmpty
      ? null
      : (folder) => unawaited(sessionsHost.openInEditor(context, folder));

  /// The same two-step conversation the main window's button opens: the panel
  /// gets the button, not a second road to an irreversible thing.
  void stopSession(AgentSession session) {
    closeSessionCard();
    final seen = _SeenSession(sessionsController, session);
    unawaited(
      runStopFlow(
        context,
        sessionsController,
        session.id,
        turn: _turnOf(seen),
        held: _heldOf(seen),
      ).whenComplete(seen.dispose),
    );
  }

  /// Work is going while the cup is up, and while the session waits for a
  /// permission or has gone quiet too: an unload cuts each off.
  static bool _workGoing(AgentSession session) =>
      isAtWork(session) ||
      session.state == AgentSessionState.waitingPermission ||
      session.state == AgentSessionState.possiblyStuck;

  /// A turn is going, whose answer a stop or a removal loses: work going
  /// but a job the agent left running after its turn ended.
  static bool _midTurn(AgentSession session) =>
      _workGoing(session) && session.state != AgentSessionState.backgroundJob;

  /// Whether the session [seen] has a turn going ([_midTurn]), as it stands
  /// while a question is up: one that begins meanwhile is said then.
  SessionTurn _turnOf(
    _SeenSession seen, {
    bool Function(AgentSession session) going = _midTurn,
  }) => SessionTurn(sessionsController, () => going(seen.now));

  /// The plate a question that ends [pressed] names it by (task 395): its row
  /// as the panel shows it now ([AppController.agentRows], with the name
  /// Claude Code lost), its sign, state word, folder and job. A job of
  /// Claude Code by its job: a `/clear` gives it another conversation, and
  /// the job is what goes. A codex row by the thread pressed, which is what
  /// goes: the state word is the row's now only while it goes by that thread
  /// still (review of the design, round 1, finding 1).
  SessionPlateSource _plateOf(AgentSession pressed) {
    final controller = sessionsController;
    return SessionPlateSource(controller, (context) {
      final rows = controller.agentRows;
      final job = pressed.jobId;
      final AgentSession row;
      if (job != null) {
        row = rows.where((row) => row.jobId == job).firstOrNull ?? pressed;
      } else {
        final now = rows.where((row) => row.id == pressed.id).firstOrNull;
        row = now != null && now.threadId == pressed.threadId ? now : pressed;
      }
      final words = AppLocalizations.of(context)!;
      final muted = controller.settings.mutedSessions.toSet();
      return (
        mark: sessionMark(
          row,
          Theme.of(context),
          isMuted: muted.contains(row.id),
          unseen: isCalling(row, muted: muted),
        ),
        name: panelRowName(row),
        line: [
          agentSessionStateLabel(words, row),
          row.cwdBasename,
          job ?? (row.vendor == AgentVendor.codex ? 'codex' : null),
        ].nonNulls.join(' · '),
      );
    });
  }

  /// What the session [seen] holds in the window's trackers, for a question
  /// that takes it away to name (task 193); none without trackers. By each
  /// conversation it went by while the question was up: a `/clear` gives a
  /// job of Claude Code's another, and the job is what goes. Else by the rows
  /// [by] gives: a codex window that went on to another thread meanwhile
  /// keeps that one.
  SessionHeld? _heldOf(_SeenSession seen, {List<AgentSession> Function()? by}) {
    final holding = sessionsHost.trackerHolding;
    if (holding == null) return null;
    // A tracker read and the row's next conversation come in either order:
    // the lines are asked again on each (codex review of task 193, round 3).
    return SessionHeld(Listenable.merge([holding, sessionsController]), () {
      final named = <(String, int)>{};
      return [
        for (final row in by?.call() ?? seen.seen)
          for (final item in holding.heldBy(row))
            if (named.add((item.project, item.number))) item,
      ];
    });
  }

  /// After a removal that went: what the session [seen] held is let go, for
  /// it never comes back. By the conversations [_heldOf] names it by.
  Future<void> Function()? _releaseHeldOf(
    _SeenSession seen, {
    bool following = true,
  }) {
    final holding = sessionsHost.trackerHolding;
    if (holding == null) return null;
    return () => holding.release(following ? seen.seen : [seen.pressed]);
  }

  /// The jobs «Удалить» is asking about or Claude Code is deleting, and those
  /// it deleted: a second press would ask the owner again about a job that
  /// is gone.
  ///
  /// One set for every card of the app, the panel's and the line's:
  /// a press in one while the other's is on its way asks nothing more.
  Set<String> get _removing => _removingOf[sessionsController] ??= {};
  static final _removingOf = Expando<Set<String>>();

  /// Whether [session] waits for the centre, which shows another now: the
  /// second lock of task 395, behind the dead buttons of its card. The card
  /// is built of the world as it was at its last frame, and the moment of
  /// the press decides. Nothing happens, and the card stays.
  bool _notInCentre(AgentSession session) {
    final controller = sessionsController;
    return endsOnlyInCentre(
      session,
      centre: controller.centreShows,
      consoleTerminals: controller.consoleTerminals,
      windowTerminals: controller.windowTerminals,
    );
  }

  /// «Удалить» on a row of a job, with its process or without. The card goes
  /// first, as for a stop. The row goes as the owner confirms, and comes back
  /// when Claude Code did not delete the job. The centre on its console goes
  /// back to what it showed before (task 637). [asked], the owner has said
  /// yes under its Conversation: nothing is asked again.
  Future<void> removeSession(AgentSession session, {bool asked = false}) async {
    if (_notInCentre(session)) return;
    closeSessionCard();
    if (session.isThreadRow) return _removeThread(session, asked: asked);
    if (isCodexWindow(session)) {
      return _removeCodexWindow(session, asked: asked);
    }
    final job = session.jobId;
    if (job == null || !_removing.add(job)) return;
    final controller = sessionsController;
    final host = sessionsHost;
    final seen = _SeenSession(controller, session);
    final project = projectOf(session);
    var removed = false;
    try {
      removed = await runRemoveFlow(
        context,
        asked: asked,
        job: job,
        remove: (job) async {
          controller.hideRemovedJob(job);
          JobRemoval? removal;
          try {
            return removal = await host.removeJob(job, project: project);
          } finally {
            if (removal is! JobRemoved) controller.showUnremovedJob(job);
          }
        },
        atWork: session.unloaded == null,
        turn: _turnOf(seen),
        held: _heldOf(seen),
        removed: _releaseHeldOf(seen),
        plate: _plateOf(session),
      );
    } finally {
      seen.dispose();
      if (!removed) _removing.remove(job);
    }
  }

  /// «Удалить» on the row of a codex thread no window shows, asked first:
  /// codex deletes the thread for good. The row goes at once, and comes back
  /// when codex did not delete it.
  Future<void> _removeThread(
    AgentSession session, {
    required bool asked,
  }) async {
    final thread = session.threadId;
    if (thread == null || !_removing.add(thread)) return;
    final controller = sessionsController;
    final host = sessionsHost;
    final seen = _SeenSession(controller, session);
    var removed = false;
    try {
      removed = await runRemoveFlow(
        context,
        asked: asked,
        job: session.name ?? thread,
        codex: true,
        turn: _turnOf(seen),
        held: _heldOf(seen, by: () => [seen.pressed]),
        removed: _releaseHeldOf(seen, following: false),
        plate: _plateOf(session),
        remove: (_) async {
          controller.hideRemovedThread(thread);
          JobRemoval? removal;
          try {
            return removal = await host.removeThread(
              thread,
              project: projectOf(session),
            );
          } finally {
            if (removal is! JobRemoved) controller.showUnremovedThread(thread);
          }
        },
      );
    } finally {
      seen.dispose();
      if (!removed) _removing.remove(thread);
    }
  }

  /// «Удалить» on the row of a codex window, asked first: the window closes,
  /// and codex then deletes its conversation for good. One with no
  /// conversation yet — codex saves none before its name or first turn —
  /// has nothing to delete: the window closes, as a stop asks it.
  ///
  /// From the stop until codex has answered, the window leaves the terminal
  /// alone ([AppController.holdCodexWindow]): the host closes it once the
  /// conversation is gone, and a centre that still showed it goes back, as
  /// from a job's console (task 637). One with no conversation goes the same
  /// way once it is stopped.
  Future<void> _removeCodexWindow(
    AgentSession session, {
    required bool asked,
  }) async {
    final thread = session.threadId;
    final controller = sessionsController;
    final seen = _SeenSession(controller, session);
    final host = sessionsHost;
    final tty = session.tty;
    if (thread == null) {
      if (tty != null) controller.holdCodexWindow(tty);
      try {
        final stopped = await runStopFlow(
          context,
          controller,
          session.id,
          turn: _turnOf(seen),
          // No thread to keep: the one the window goes by now is its own,
          // and one it left meanwhile is not stopped.
          held: _heldOf(seen, by: () => [seen.now]),
        );
        if (stopped && tty != null) {
          host.closeCodexWindow(tty, project: projectOf(session));
        }
      } finally {
        if (tty != null) controller.letCodexWindowGo(tty);
        seen.dispose();
      }
      return;
    }
    if (!_removing.add(thread)) return seen.dispose();
    var removed = false;
    try {
      removed = await runRemoveFlow(
        context,
        asked: asked,
        job: session.name ?? thread,
        codex: true,
        atWork: true,
        turn: _turnOf(seen),
        held: _heldOf(seen, by: () => [seen.pressed]),
        removed: _releaseHeldOf(seen, following: false),
        plate: _plateOf(session),
        first: () {
          if (tty != null) controller.holdCodexWindow(tty);
          return runAskedStopFlow(context, controller, session.id);
        },
        remove: (_) async {
          controller.hideRemovedThread(thread);
          JobRemoval? removal;
          try {
            return removal = await host.removeThread(
              thread,
              project: projectOf(session),
              tty: tty,
            );
          } finally {
            if (removal is! JobRemoved) controller.showUnremovedThread(thread);
          }
        },
      );
    } finally {
      // Deleted, its terminal is closed; not, the window takes it back as
      // the codex in it ended.
      if (tty != null) controller.letCodexWindowGo(tty);
      seen.dispose();
      if (!removed) _removing.remove(thread);
    }
  }

  /// The sessions «Выгрузить» is unloading or unloaded: the process stays
  /// until the helper looks again, under a row that already stands unloaded
  /// ([AppController.showStopped]), and a second press would ask Claude Code
  /// to stop a job that stopped. By the session rather than by the job: a
  /// conversation brought back is another process, and another session.
  ///
  /// One set for every card of the app, as [_removing].
  Set<String> get _unloading => _unloadingOf[sessionsController] ??= {};
  static final _unloadingOf = Expando<Set<String>>();

  /// «Выгрузить» on a row at work, asked first: a turn going is cut off. The
  /// card goes first, as for a stop.
  Future<void> unloadSession(AgentSession session) async {
    if (_notInCentre(session)) return;
    closeSessionCard();
    final job = session.jobId;
    final attach = session.attachCommand;
    if (job == null || attach == null || !_unloading.add(session.id)) return;
    final controller = sessionsController;
    final silencedAlready = controller.settings.mutedSessions.contains(
      session.id,
    );
    final seen = _SeenSession(controller, session);
    var unloaded = false;
    try {
      unloaded = await runUnloadFlow(
        context,
        job: job,
        attach: attach,
        unload: sessionsHost.unloadJob,
        turn: _turnOf(seen, going: _workGoing),
        held: _heldOf(seen),
        silence: silencedAlready
            ? null
            : (muted) =>
                  controller.setSessionTracking(session.id, muted: muted),
        shown: () => controller.showStopped(session.id),
        takenBack: () => controller.forgetStopped(session.id),
        plate: _plateOf(session),
      );
    } finally {
      seen.dispose();
      if (!unloaded) _unloading.remove(session.id);
    }
  }

  /// A login picked in the card of a conversation of Saqlume's: the card
  /// goes, as for every press that acts. An unloaded conversation is only
  /// moved to that login; one with its process is unloaded, moved and
  /// woken under it.
  /// See `docs/records/2026-10-23-a-session-woken-under-another-login-design.md`
  /// and `docs/records/2026-10-28-a-waiting-session-moved-to-another-login-design.md`.
  Future<void> wakeSessionUnder(AgentSession session, LaunchLogin login) async {
    closeSessionCard();
    final job = session.jobId;
    if (job == null) return;
    final host = sessionsHost;
    await runWakeUnderFlow(
      context,
      job: job,
      login: login,
      cutsTurn: cutsTurnToSwitchLogin(session),
      wake: session.unloaded != null
          ? (job, login) => _movedAtOnce(job, login, host.moveJobUnder)
          : (job, login) async {
              // The menu stood open while the row went on: asked again of
              // the row as it is now, before the turn could be cut off.
              final now = sessionsController.snapshot?.agentRows
                  .where((row) => row.id == session.id)
                  .firstOrNull;
              if (now == null || !switchesLoginNow(now)) {
                return const JobLoginNotChanged(JobLoginTrouble.atWork);
              }
              return _movedAtOnce(job, login, host.restartJobUnder);
            },
    );
  }

  /// [move] carries [job] to [login], and its rows name that login from the
  /// press on, not from the helper's next look: the owner's word of
  /// 2026-10-30, «сразу делать то, что ожидаем. и только потом подтверждать
  /// (или отвергать)». A job left where it was names its own login again.
  Future<JobLoginChange> _movedAtOnce(
    String job,
    LaunchLogin login,
    Future<JobLoginChange> Function(String job, LaunchLogin login) move,
  ) async {
    final controller = sessionsController..showMovedJob(job, login.word);
    var moved = false;
    try {
      final change = await move(job, login);
      moved = change is! JobLoginNotChanged;
      return change;
    } finally {
      if (!moved) controller.forgetMovedJob(job);
    }
  }

  /// «Сделать своей» opens the job in the app's console, which is what makes
  /// it Saqlume's: the owner's words of 2026-10-20, «когда делаем своей
  /// автоматически даём ей терминал и открываем её», and
  /// `docs/records/2026-10-20-own-means-our-terminal-design.md`. There is
  /// no way back: «будет делать только своей. один раз и навсегда», the
  /// owner's word of 2026-10-24.
  ///
  /// The console opens with the press, as the mark comes on the row, and
  /// goes again when the helper refused the mark: the owner's word of
  /// 2026-10-30, «сразу делать то, что ожидаем. и только потом подтверждать
  /// (или отвергать)».
  Future<void> makeSessionOwn(AgentSession session) async {
    final marking = markOwn(sessionsController, session, own: true);
    final job = session.jobId;
    if (job != null) {
      final opening = sessionsHost
          .openConsole(job)
          .catchError((Object _) => false);
      final marked = await marking;
      await opening;
      if (marked) return;
      await sessionsHost
          .closeConsoleShowing(job)
          .catchError((Object _) => false);
      return;
    }
    // A codex thread gone on in the background opens where a background job
    // of Claude Code would: in the window, by `codex resume`, from the press.
    // A refusal leaves it going: the press was the owner's word for it, and
    // the window marks the codex resumed there once its row comes.
    if ((session.threadId, session.cwd) case (final thread?, final folder?)
        when session.isThreadRow) {
      sessionsHost.resumeThread(folder, thread);
    }
    await marking;
  }

  /// A second press while the question is up asks nothing more:
  /// [adoptSession] asks once for a session, wherever the press comes from.
  Future<void> activateSession(AgentSession session, {String? typing}) =>
      openSession(
        sessionsHost,
        session,
        consoleTerminals: sessionsController.consoleTerminals,
        windowTerminals: sessionsController.windowTerminals,
        typing: typing,
        adopt: (session, {show, takeBack}) => adoptSession(
          context,
          sessionsController,
          session,
          show: show,
          takeBack: takeBack,
          showsAnotherJob: sessionsHost.showsAnotherJob,
        ),
      );

  /// Stops or resumes watching a session, through the helper.
  ///
  /// A session the owner stops watching leaves the app's own console too, when
  /// the console is where it is: their word of 2026-10-15 — «при нажатии
  /// на кнопку "не отслеживать" закрывай окно сессии, если оно открыто». Asked
  /// by the row's own terminal, not [AgentSession.reachableTty]: a session
  /// started by the one the console shows has that tab only as its ancestor's,
  /// and silencing it closes nothing.
  ///
  /// A conversation with a job of Claude Code that is watched again comes
  /// back as a press on its row brings it: their word of 2026-10-17 —
  /// «"отслеживать" не показывает консоль. а надо». A session with no job
  /// stays where it is.
  void trackSession(String id, {required bool muted}) {
    final rows = sessionsController.snapshot?.agentRows ?? const [];
    if (muted) {
      unawaited(_stopWatching(id, rows));
      return;
    }
    unawaited(sessionsController.setSessionTracking(id, muted: false));
    for (final session in rows) {
      if (session.id == id && session.jobId != null) {
        unawaited(activateSession(session));
      }
    }
  }

  /// «Не отслеживать»: the session's consoles close, and with them what their
  /// bottom terminals run; the owner is asked about that first. With nothing
  /// running, nothing is waited for. The one in the centre leaves the page of
  /// the session's project there (task 299).
  Future<void> _stopWatching(String id, List<AgentSession> rows) async {
    final ttys = [
      for (final session in rows)
        if (session.tty case final tty? when session.id == id)
          (tty: tty, name: panelLabel(session), project: projectOf(session)),
    ];
    final busy = <({String agent, List<String> programs})>[];
    for (final (:tty, :name, project: _) in ttys) {
      final programs = await sessionsHost
          .busyCommandsOn(tty)
          .onError((_, _) => const <String>[]);
      if (programs.isNotEmpty) busy.add((agent: name, programs: programs));
    }
    if (busy.isNotEmpty) {
      if (!mounted) return;
      final stop = await confirmStopWatchingBusy(
        context,
        name: busy.first.agent,
        pairs: busyPairs(busy),
      );
      if (!stop || !mounted) return;
    }
    unawaited(sessionsController.setSessionTracking(id, muted: true));
    for (final (:tty, name: _, :project) in ttys) {
      unawaited(
        sessionsHost
            .closeConsole(tty, project: project)
            .catchError((Object _) => false),
      );
    }
  }

  /// The project whose page stands in for the console of [session] once it is
  /// not watched (task 299) or deleted (task 342): the main checkout its
  /// folder is a worktree of, or its folder itself; none for a session with
  /// no folder or in the home one, which has no project's page in the panel
  /// either.
  static String? projectOf(AgentSession session) =>
      switch (session.project ?? session.cwd) {
        final folder?
            when folder.trim().isNotEmpty && !sameAgentFolder(folder, '~') =>
          folder,
        _ => null,
      };
}

/// A session as a question about it sees it, from the press until the
/// question and what it asked are done: the row as it [pressed], as it
/// [now] stands — as it last stood while the helper listed it, so a row
/// gone meanwhile says what it last said — and each conversation it went by
/// meanwhile ([seen]). Read as asked, and on each change of the app's
/// state, so a conversation the row went by for a moment is not missed.
///
/// The session is the row pressed, and for a job of Claude Code's any row
/// of that job: unloaded and back meanwhile, it is another process. A
/// conversation it went by that another session goes by now is that one's,
/// and not [seen]: `claude --resume` takes up an old one in another job
/// (codex review of task 193, round 3).
final class _SeenSession {
  _SeenSession(this._controller, this.pressed)
    : _last = pressed,
      _seen = [pressed] {
    _controller.addListener(_look);
  }

  final AppController _controller;
  final AgentSession pressed;
  AgentSession _last;
  final List<AgentSession> _seen;

  AgentSession get now {
    _look();
    return _last;
  }

  /// [pressed], then the row by each other conversation it went by since;
  /// none another session goes by now and the session, listed, does not.
  /// A process the job left stays listed a cycle by the job's conversation:
  /// that one is the session's still (codex review of task 193, round 4).
  /// The session gone from the list, the conversation is the one's that
  /// goes by it now (`claude --resume`, round 5).
  List<AgentSession> get seen {
    _look();
    final rows = _controller.snapshot?.agentRows ?? const <AgentSession>[];
    final mine = {
      for (final row in rows)
        if (_ours(row)) ?_conversationOf(row),
    };
    final others = {
      for (final row in rows)
        if (!_ours(row)) ?_conversationOf(row),
    }.difference(mine);
    return List.unmodifiable(
      _seen.where((row) => !others.contains(_conversationOf(row))),
    );
  }

  bool _ours(AgentSession row) =>
      row.id == pressed.id ||
      (pressed.jobId != null && row.jobId == pressed.jobId);

  /// The conversation of Claude Code [row] goes by, loaded or not, as the
  /// tracker knows its holder: spaces and case aside.
  static String? _conversationOf(AgentSession row) =>
      row.vendor == AgentVendor.claude
      ? row.knownConversationId?.trim().toLowerCase()
      : null;

  /// Each row of the session listed now is seen. It stands as the one the
  /// job went on to, when the job's old process is still listed too.
  void _look() {
    final rows = _controller.snapshot?.agentRows ?? const <AgentSession>[];
    final ours = rows.where(_ours).toList();
    if (ours.isEmpty) return;
    _last = ours.where((row) => row.id != pressed.id).firstOrNull ?? ours.first;
    for (final row in ours) {
      if (!_seen.any(
        (other) =>
            other.conversationId == row.conversationId &&
            other.threadId == row.threadId,
      )) {
        _seen.add(row);
      }
    }
  }

  void dispose() => _controller.removeListener(_look);
}
