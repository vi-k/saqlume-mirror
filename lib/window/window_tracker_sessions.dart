import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../app/app_scope.dart' show Same;
import '../console/console_conductor.dart';
import '../console/console_session.dart';
import '../console/conversation_prompt.dart'
    show conversationPromptDrafts, promptDraftKey;
import '../console/held_sends.dart' show HeldKind, heldSends;
import '../console/job_removal.dart';
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import '../core/native/native_control.dart';
import '../launch/new_session_rules.dart' show absoluteFolder;
import '../panel/blocks/agents_block.dart' show panelLabel;
import '../panel/panel_host.dart';
import '../panel/session_presses.dart' show SessionPresses;
import '../tracker/tracker_book.dart';
import '../tracker/tracker_filter.dart'
    show TrackerPlacing, trackerEpicShelf, trackerTaskClosed;
import '../tracker/tracker_holding.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_pill.dart' show trackerReleaseTitled;
import '../tracker/tracker_sessions.dart';
import '../tracker/tracker_stage_actions.dart'
    show trackerAcceptedLast, trackerStageName;
import 'centre.dart';
import 'tracker_held_tabs.dart' show rowTabsKey;

/// The window's sessions as the tracker sees them: a holder (`claude <id>`,
/// `codex <thread>`) is live while the snapshot names it among the sessions
/// the helper calls live (`Snapshot.liveSessions`), the rule its desk
/// refuses by; from a helper that names none, while the helper shows its
/// row, a row of a process and not an unloaded conversation. One the
/// snapshot names asleep (`Snapshot.sleepingSessions`) is live too, with
/// no console: its ▶ opens its grey row (task 277). Its console is
/// the window's console of the row's job, or the terminal codex runs in,
/// or the one Claude Code runs in, which ▶ shows and nothing types into;
/// one live with no row has none. ▶ starts a new
/// session as «+» over the agents does ([PanelHost.newSession]); [openRow]
/// is a press on a session's row, which a press on the holder's name does.
/// Words the helper was told were typed and were not sound the alert and go
/// to the app's log ([NativeControl.consoleNote]). See «Доставка» of
/// `docs/records/2026-11-21-tracker-sessions-design.md`.
TrackerSessions windowTrackerSessions(
  AppController controller,
  ConsoleConductor consoles,
  PanelHost host,
  NativeControl native, {
  void Function(String rowId) openRow = _noRow,
  void Function(String key) showConversation = _noKey,
}) {
  List<AgentSession> rows() => controller.snapshot?.agentRows ?? const [];
  bool sleeps(String holder) =>
      controller.snapshot?.sleepingSessions.contains(_liveKey(holder)) ?? false;
  // The grey row of a sleeping holder: its conversation unloaded, and
  // Saqlume's own (task 277).
  AgentSession? sleeperRow(String holder) => sleeps(holder)
      ? trackerHolderRows(
          holder,
          rows(),
        ).where((row) => row.unloaded?.own == true).firstOrNull
      : null;
  void alert(String line) => _alert(native, line);

  return TrackerSessions(
    console: (holder) =>
        _input(holder, rows(), consoles, host, alert, showConversation),
    processConsole: (holder, process) => _input(
      holder,
      rows(),
      consoles,
      host,
      alert,
      showConversation,
      process: process,
    ),
    // The process the tracker wrote gone, and the holder's conversation
    // asleep: the holder lives by its id, as the helper's desk judges it
    // («Одно правило» of task 277's design).
    processLive: (holder, process) =>
        _rowOf(holder, rows(), process: process) != null || sleeps(holder),
    processRowId: (holder, process) =>
        (_rowOf(holder, rows(), process: process) ?? sleeperRow(holder))?.id,
    holderProcess: (holder) => switch (_rowOf(holder, rows())) {
      final row? => TrackerProcess.ofRow(row.pid, row.startedAt),
      null => null,
    },
    live: (holder) =>
        switch (controller.snapshot?.liveSessions) {
          final live? => live.contains(_liveKey(holder)),
          null => _rowOf(holder, rows()) != null,
        } ||
        sleeps(holder),
    asleep: (holder, process) =>
        _rowOf(holder, rows(), process: process) == null &&
        sleeperRow(holder) != null,
    name: (holder) => switch (_rowOf(holder, rows()) ?? sleeperRow(holder)) {
      final row? => panelLabel(row),
      null => null,
    },
    // Among the rows the panel stands, which its sections are told by: a
    // thread a window shows has its window's row there and not the
    // server's, and an unloaded conversation keeps its row in its section.
    rowId: (holder) {
      final rows = trackerHolderRows(holder, controller.agentRows);
      return (rows.where((row) => row.unloaded == null).firstOrNull ??
              rows.firstOrNull)
          ?.id;
    },
    raise: (holder, process) {
      final row = _rowOf(holder, rows(), process: process);
      final job = row?.jobId;
      if (row == null ||
          row.vendor != AgentVendor.claude ||
          row.unloaded != null ||
          job == null ||
          consoles.consoleShowing(job)?.state is ConsoleLive) {
        return null;
      }
      final console = consoles.wake(job);
      return () => consoles.letWakeGo(console);
    },
    finished: (holder, process) {
      final named = trackerHolderOf(holder);
      if (named == null) return;
      unawaited(
        controller.leaveDeviceQueues(
          vendor: named.vendor,
          sessionId: named.id,
          process: process,
        ),
      );
    },
    open: openRow,
    start: host.newSession,
    missed: alert,
  );
}

/// What the trackers' pages may say of the sessions, compared by `==`: which
/// live, which sleep, by what names, in which processes. A page names the
/// sessions its feed does, and only it knows which: so all of them, without
/// their states and readings, which it does not say.
Object windowSessionsKnown(AppController controller) => Same([
  controller.snapshot?.liveSessions,
  controller.snapshot?.sleepingSessions,
  for (final row in controller.agentRows)
    (
      id: row.id,
      name: panelLabel(row),
      job: row.jobId,
      tty: row.tty,
      pid: row.pid,
      startedAt: row.startedAt,
      conversation: row.knownConversationId,
      thread: row.threadId,
      before: row.previousThreadId,
      unloaded: row.unloaded != null,
      own: row.unloaded?.own,
    ),
]);

void _noRow(String rowId) {}

void _noKey(String key) {}

/// [holder] as `Snapshot.liveSessions` names it: the vendor, one space and
/// the id, in lower case, as the helper reads a holder
/// (`LiveHelperDaemon.trackerHolder`).
String _liveKey(String holder) {
  final space = holder.indexOf(' ');
  if (space <= 0) return holder.toLowerCase();
  final vendor = holder.substring(0, space);
  return '$vendor ${holder.substring(space + 1).trim()}'.toLowerCase();
}

/// The row of [holder] among [rows]: Claude Code's by its conversation,
/// codex's by its thread or the thread its window left and still holds
/// under ([AgentSession.previousThreadId]), an unloaded conversation none. Of [process], when
/// given, the row of that process, whatever conversation it shows now: a
/// row of the same conversation in another process is a conversation
/// `/resume`d there (task 179). A process with no row is gone, and the
/// holder is the session under its id, as the helper's `heldBy` and
/// [trackerHeldBy] read it: a background session Claude Code started
/// again goes on in a new process (offer 2 of epic 186).
AgentSession? _rowOf(
  String holder,
  List<AgentSession> rows, {
  TrackerProcess? process,
}) {
  if (process != null) {
    final vendor = trackerHolderOf(holder)?.vendor;
    for (final row in rows) {
      if (row.unloaded == null &&
          row.vendor.name == vendor &&
          process.isRow(row.pid, row.startedAt)) {
        return row;
      }
    }
  }
  return trackerHolderRows(
    holder,
    rows,
  ).where((row) => row.unloaded == null).firstOrNull;
}

/// Every row of [holder] among [rows], unloaded conversations too: an
/// unloaded conversation of Claude Code's by the conversation its job goes
/// on with ([UnloadedSession.conversationId]).
Iterable<AgentSession> trackerHolderRows(
  String holder,
  List<AgentSession> rows,
) {
  final named = trackerHolderOf(holder);
  if (named == null) return const [];
  final id = named.id.toLowerCase();
  bool same(String? other) => other != null && other.toLowerCase() == id;
  return rows.where(
    (row) => switch (named.vendor) {
      'claude' =>
        row.vendor == AgentVendor.claude && same(row.knownConversationId),
      'codex' =>
        row.vendor == AgentVendor.codex &&
            (same(row.threadId) ||
                same(row.conversationId) ||
                same(row.previousThreadId)),
      _ => false,
    },
  );
}

/// What the sessions at work on [list] do now, in their own words
/// ([SessionSummary.now]), by the number of the task or the epic its line
/// stands under on the tab «In progress» of a project's page (task 532): a
/// session holding one task, under it; one leading an epic in progress or
/// holding several of its tasks, once under the epic. None where the line
/// has no one place, its things standing apart; none under a task the owner
/// has on review, and none of a session not at work ([_works]). A session
/// may hold things of several projects: one that holds something in one of
/// [others], the lists of the others, has none either.
Map<int, String> trackerSteps(
  TrackerList list,
  List<AgentSession> rows, {
  Iterable<TrackerList> others = const [],
}) {
  final placing = TrackerPlacing.of(list);
  // What each session holds, by its row, with the epic whose section it
  // stands in: its own for an epic, none for a thing standing alone.
  final held = <String, List<({TrackerItem item, TrackerItem? epic})>>{};
  final sessions = <String, AgentSession>{};
  AgentSession? holderOf(TrackerItem item) => switch (item.session) {
    final holder? when item.closed == null && !trackerTaskClosed(item) =>
      _rowOf(holder, rows, process: item.sessionProcess),
    _ => null,
  };
  for (final item in list.items) {
    final row = holderOf(item);
    if (row == null) continue;
    sessions[row.id] = row;
    final epic = item.isEpic ? item : placing.epicOf(item);
    (held[row.id] ??= []).add((
      item: item,
      epic: epic != null && trackerEpicShelf(epic) == null ? epic : null,
    ));
  }
  final elsewhere = {
    for (final other in others)
      if (other.project != list.project)
        for (final item in other.items) ?holderOf(item)?.id,
  };
  final steps = <int, String>{};
  for (final MapEntry(key: id, value: things) in held.entries) {
    if (elsewhere.contains(id)) continue;
    final session = sessions[id]!;
    final step = session.summary?.now?.trim() ?? '';
    if (step.isEmpty || !_works(session)) continue;
    final TrackerItem under;
    if (things.length == 1) {
      under = things.single.item;
      if (under.isRelease ||
          under.status == TrackerStatus.review &&
              !trackerAcceptedLast(under, list.workflow)) {
        continue;
      }
    } else {
      final epics = {for (final thing in things) thing.epic?.folder};
      final epic = things.first.epic;
      if (epics.length > 1 || epic == null) continue;
      under = epic;
    }
    // Two folders of one number: the line cannot say whose it is.
    if (!under.duplicate) steps[under.number] = step;
  }
  return steps;
}

/// Whether what [session] last said it does now still goes: its turn, its
/// subagents, a review or a job it left running, such as the full check. One
/// waiting for the owner, idle, stuck or ended does it no more.
bool _works(AgentSession session) =>
    session.reviewing ||
    switch (session.state) {
      AgentSessionState.working ||
      AgentSessionState.runningSubagents ||
      AgentSessionState.activeInferred ||
      AgentSessionState.backgroundJob => true,
      _ => false,
    };

TrackerSessionInput? _input(
  String holder,
  List<AgentSession> rows,
  ConsoleConductor consoles,
  PanelHost host,
  void Function(String line) alert,
  void Function(String key) showConversation, {
  TrackerProcess? process,
}) {
  final row =
      _rowOf(holder, rows, process: process) ??
      _wakingRow(holder, rows, consoles);
  if (row == null) return null;
  return _inputOf(
    row,
    trackerHolderOf(holder)!.id,
    rows,
    consoles,
    host,
    alert,
    showConversation,
  );
}

/// The grey row of [holder] whose session comes up in a console of the
/// window's already, no process of it shown yet: what is decided for it
/// waits for its input line there, as it does once its row is live
/// ([_ClaudeInput.asksInstead]; the review of task 572, round 1, finding
/// 5). And, once the line stands, for the helper's snapshot to show its
/// process ([_ClaudeInput._unseen]): let go of then, the words went as a
/// note no idle session reads (round 2, finding 2).
AgentSession? _wakingRow(
  String holder,
  List<AgentSession> rows,
  ConsoleConductor consoles,
) => trackerHolderRows(holder, rows)
    .where(
      (row) => switch ((row.vendor, row.unloaded, row.jobId)) {
        (AgentVendor.claude, != null, final job?) => switch (consoles
            .consoleShowing(job)) {
          final console? =>
            console.queues ||
                console.state is ConsoleLive &&
                    !console.leftForList &&
                    (console.promptStands || console.asksInstead),
          null => false,
        },
        _ => false,
      },
    )
    .firstOrNull;

/// The way the window has into the session of [row] itself, whatever names
/// it, an unloaded job of Claude Code's among them (`SessionEnder`, task
/// 530), and an unloaded conversation of codex's a terminal resumes already,
/// till the helper sees its window (the review of task 583, round 2, finding
/// 1).
TrackerSessionInput? windowRowInput(
  AgentSession row,
  AppController controller,
  ConsoleConductor consoles,
  PanelHost host,
  NativeControl native,
) => _inputOf(
  row,
  row.threadId ?? row.conversationId ?? '',
  controller.agentRows,
  consoles,
  host,
  (line) => _alert(native, line),
  _noKey,
  resumed: true,
);

/// Sounds the alert and writes [line] to the app's log.
void _alert(NativeControl native, String line) {
  unawaited(SystemSound.play(SystemSoundType.alert));
  unawaited(native.consoleNote(line));
}

/// The input of [row], codex's by its thread [id]. An unloaded thread has
/// one only when asked for [resumed], in the terminal that resumes it.
TrackerSessionInput? _inputOf(
  AgentSession row,
  String id,
  List<AgentSession> rows,
  ConsoleConductor consoles,
  PanelHost host,
  void Function(String line) alert,
  void Function(String key) showConversation, {
  bool resumed = false,
}) {
  // The session comes up on its Conversation: «кнопка открыть задачу пусть
  // переводит в Беседу» (the owner, task 157). A row with no console of the
  // window's, Claude Code in a terminal, has none and shows its terminal.
  final key = rowTabsKey(row, rows, consoles.shellTerminals);
  void conversation() {
    if (key != null) showConversation(key);
  }

  if (row.vendor == AgentVendor.claude) {
    final job = row.jobId;
    if (job != null) {
      return _ClaudeInput(row, job, consoles, host, alert, conversation);
    }
    // Claude Code the owner ran in a terminal of the window: ▶ shows it
    // there. The owner's word of 2026-12-04, «бери малую: ▶ открывает
    // терминал».
    final tty = row.tty;
    if (tty == null) return null;
    for (final terminal in consoles.shellTerminals) {
      if (terminal.shell.tty == tty) {
        return _ClaudeTerminal(row, terminal, host);
      }
    }
    return null;
  }
  // An unloaded thread has no terminal, and codex keeps it itself.
  if (row.unloaded != null && !resumed) return null;
  final thread = id.toLowerCase();
  bool kept() => consoles.codexDrafts.of(id) != null;
  final terminals = consoles.shellTerminals;
  // The terminal of the row first: another terminal showing the thread is
  // another process's (the sixth review of task 179). One that shows the
  // thread with no row of its own yet is the row's, unless the row is in a
  // terminal of its own outside the window (the seventh).
  for (final terminal in terminals) {
    if (codexRowOn(terminal, rows)?.id == row.id) {
      return _CodexInput(row, terminal, host, conversation, kept);
    }
  }
  for (final terminal
      in row.tty == null ? terminals : const <ShellTerminal>[]) {
    if (codexRowOn(terminal, rows) == null &&
        codexThreadOn(terminal, rows)?.toLowerCase() == thread) {
      return _CodexInput(row, terminal, host, conversation, kept);
    }
  }
  // A conversation of codex's server, in no terminal of the window: ▶
  // resumes it there, and nothing is typed into it meanwhile.
  if (row.isThreadRow && row.unloaded == null) {
    return _ResumedThread(row, row.threadId!, host, conversation);
  }
  return null;
}

/// The console of a job of Claude Code: ready while it is up on the job's
/// viewer with nothing waiting to be typed.
final class _ClaudeInput implements TrackerSessionInput {
  _ClaudeInput(
    this._row,
    this._job,
    this._consoles,
    this._host,
    this._alert,
    this._conversation,
  );

  final AgentSession _row;
  final String _job;
  final ConsoleConductor _consoles;
  final PanelHost _host;

  /// Sounds the alert and writes the line to the app's log.
  final void Function(String line) _alert;

  /// Puts the row on its Conversation, before [open] shows it.
  final void Function() _conversation;

  @override
  bool get askingOwner => _row.state == AgentSessionState.waitingPermission;

  /// Only while its console is shown, the one words are typed into: one
  /// not shown is told by the helper's note (codex review of task 411,
  /// round 3, finding 3).
  @override
  bool get compacting =>
      _consoles.consoleShowing(_job) != null && _row.compactingSince != null;

  /// Its viewer shows a question of Claude Code's where the prompt was
  /// (`ConsoleSession.asksInstead`, task 411): from its first frame, not
  /// [ConsoleSession.asking]'s second later, or a press in that second went
  /// as a note (codex review of task 411, round 1, finding 5). A redraw
  /// without the input line keeps words a moment longer, no more. And
  /// for [ConsoleSession.answeredSettle] after a question that stood
  /// ([ConsoleSession.askedLately]): a compaction chosen in it shows on the
  /// row only on the helper's next sweep (round 2, finding 1). And while its
  /// session comes up, its prompt never drawn yet, or what the owner sent
  /// it meanwhile has not all gone ([ConsoleSession.queues], task 572).
  @override
  bool get asksInstead =>
      _questionStands ||
      _unseen ||
      (_consoles.consoleShowing(_job)?.queues ?? false);

  /// Whether its session is up in a console of the window and the helper
  /// shows it unloaded still: its next snapshot, seconds away, brings the
  /// row of its process, and what is typed waits for it, as it did before
  /// such a row had a way in ([_wakingRow]).
  bool get _unseen =>
      _row.unloaded != null &&
      _consoles.consoleShowing(_job)?.state is ConsoleLive;

  bool get _questionStands => switch (_consoles.consoleShowing(_job)) {
    final console? => console.asksInstead || console.askedLately,
    null => false,
  };

  @override
  bool get ready => switch (_consoles.consoleShowing(_job)) {
    final console? =>
      console.state is ConsoleLive &&
          !_unseen &&
          console.promptStands &&
          !console.typingWaits &&
          !console.hasDraft,
    null => false,
  };

  @override
  bool get types => true;

  @override
  bool get drafting => _consoles.consoleShowing(_job)?.hasDraft ?? false;

  /// What its console keeps to type later among them: out of the sends
  /// held, and in no prompt yet (the review of task 572, round 1, finding
  /// 9).
  @override
  bool get ownerWords => unsentMessage || _historyWords(_row);

  @override
  bool get unsentMessage =>
      drafting ||
      (_consoles.consoleShowing(_job)?.holdsWords ?? false) ||
      _historyMessage(_row);

  @override
  bool get listOrMessage => false;

  @override
  void open() {
    _conversation();
    unawaited(_host.openConsole(_job));
  }

  /// Given `alone`: the owner typing into the prompt while it waits drops
  /// it, not glued to the owner's draft (task 180).
  @override
  bool send(
    String text, {
    void Function()? onDropped,
    void Function()? onSent,
  }) {
    final console = _consoles.consoleShowing(_job);
    if (console == null) return false;
    _waiting = true;
    console.type(
      text,
      send: true,
      alone: true,
      onDropped: () {
        _waiting = false;
        onDropped?.call();
      },
      onSent: () {
        _waiting = false;
        onSent?.call();
      },
    );
    return true;
  }

  /// Whether the text [send] gave the console has not gone with Enter yet,
  /// nor been dropped.
  var _waiting = false;

  @override
  bool get typing => _waiting;

  /// A text put in would take the place of one still waiting.
  @override
  bool put(String text) => false;

  @override
  bool get canEnd => true;

  @override
  bool get atWork =>
      _rowAtWork(_row) ||
      (_consoles.consoleShowing(_job)?.typingWaits ?? false);

  @override
  bool get resting => _rowResting(_row) && !_questionStands && !drafting;

  /// `claude stop`, as the red stop square of its row runs it.
  @override
  void end() => unawaited(_host.unloadJob(_job));

  @override
  DateTime? get readyToEndAt => _row.readyToEndAt;

  @override
  SessionEnding? get ending => _row.ending;

  @override
  DateTime? get heardAt => _row.lastHookEventAt;

  /// `claude rm`, as «Удалить» on its row runs it; a job Claude Code keeps
  /// is unloaded, and what it said goes to the log with the alert. Its
  /// console in the centre leaves the page of its project there, as the
  /// row's «Удалить» does (task 342).
  @override
  Future<bool> remove() async {
    final removal = await _host.removeJob(
      _job,
      project: SessionPresses.projectOf(_row),
    );
    if (removal is JobRemoved) return true;
    await _host.unloadJob(_job);
    final why = switch (removal) {
      JobNotRemoved(:final said) => said,
      JobRemovalFailed(:final trouble) => trouble.name,
      JobRemoved() => '',
    };
    _alert(
      'tracker: Claude Code kept job $_job the tracker removed, '
      'and it was unloaded instead: $why',
    );
    return false;
  }
}

/// Whether the owner's words for [row] stand in the field of its History
/// or in a send of History's still held, as the window keeps them by the
/// session (task 391).
bool _historyWords(AgentSession row) =>
    _historyMessage(row) || heldSends.of(row.id).isNotEmpty;

/// Those of [_historyWords] that are a message to the session, not the
/// answer to a picker of its own.
bool _historyMessage(AgentSession row) =>
    !(conversationPromptDrafts[promptDraftKey(row)]?.isEmpty ?? true) ||
    heldSends.of(row.id).any((send) => send.kind != HeldKind.picker);

/// A row whose session an end would cut short: anything but a turn over
/// with nothing under it.
bool _rowAtWork(AgentSession row) => !const {
  AgentSessionState.waitingInput,
  AgentSessionState.idleInferred,
  AgentSessionState.ended,
}.contains(row.state);

/// A row whose turn is over, whatever goes on under it, with no question to
/// the owner standing and no compaction going. A state guessed from the load
/// or unknown counts as a turn.
bool _rowResting(AgentSession row) =>
    const {
      AgentSessionState.waitingInput,
      AgentSessionState.idleInferred,
      AgentSessionState.backgroundJob,
      AgentSessionState.runningSubagents,
    }.contains(row.state) &&
    row.askedMidTurnSince == null &&
    row.compactingSince == null;

/// Codex in a terminal of the window: ready while its composer is on the
/// screen and holds nothing the owner typed.
final class _CodexInput implements TrackerSessionInput {
  _CodexInput(
    this._row,
    this._terminal,
    this._host,
    this._conversation,
    this._draftKept,
  );

  final AgentSession _row;
  final ShellTerminal _terminal;
  final PanelHost _host;

  /// Puts the row on its Conversation, before [open] shows it.
  final void Function() _conversation;

  /// Whether the draft Cmd-Q took from it waits to be given back
  /// (`CodexDrafts`).
  final bool Function() _draftKept;

  @override
  bool get askingOwner => _row.state == AgentSessionState.waitingPermission;

  @override
  bool get compacting => _row.compactingSince != null;

  /// Codex runs and shows a question of its own where its composer was
  /// ([showsCodexQuestion], task 411).
  @override
  bool get asksInstead =>
      _terminal.shell.commandSince != null &&
      showsCodexQuestion(_terminal.shell.terminal);

  @override
  bool get ready {
    final screen = _terminal.shell.terminal;
    return _terminal.shell.commandSince != null &&
        showsCodexComposer(screen) &&
        !showsCodexDraft(screen);
  }

  @override
  bool get types => true;

  @override
  bool get drafting {
    final screen = _terminal.shell.terminal;
    return showsCodexComposer(screen) && showsCodexDraft(screen);
  }

  /// A command typed in codex's shell mode counts too: its line is no
  /// composer for [drafting] (task 367), and closing the terminal would
  /// take it (the second review of task 391).
  @override
  bool get ownerWords => _lineTaken || _historyWords(_row);

  bool get _lineTaken =>
      drafting ||
      showsCodexShellDraft(_terminal.shell.terminal) ||
      _terminal.keysWait;

  /// Words pasted that wait for the window's own Return are no draft of the
  /// owner's: a prompt of theirs among them said itself as it was sent
  /// (`ownerSends`). Their keys kept for after it are. So is a draft on its
  /// way back while the conversation comes up, no process of it seen yet.
  @override
  bool get unsentMessage =>
      (_terminal.taskWaits ? _terminal.keysWait : _lineTaken) ||
      _historyMessage(_row) ||
      (_row.unloaded != null && _draftKept());

  /// By the screen alone, unlike [asksInstead]: a shell that marks no
  /// commands never says that codex runs in it (the review of task 583,
  /// round 2, finding 2).
  @override
  bool get listOrMessage => showsCodexQuestion(_terminal.shell.terminal);

  @override
  void open() {
    _conversation();
    _host.showTerminal(_terminal.id);
  }

  /// Pasted at once or not at all, and sent with the Return
  /// [ShellTerminal.sendTask] presses after it: [onSent] once it was
  /// pressed, [onDropped] when a list of codex's came over the composer
  /// first, or the terminal went (the review of task 277, finding 1).
  @override
  bool send(
    String text, {
    void Function()? onDropped,
    void Function()? onSent,
  }) => _terminal.sendTask(text, onSent: onSent, onDropped: onDropped);

  /// Till the Return after the paste.
  @override
  bool get typing => _terminal.taskWaits;

  /// Like [ready], put only while codex runs: a composer left on the screen
  /// of an ended codex would put the words into the shell's line.
  @override
  bool put(String text) {
    final screen = _terminal.shell.terminal;
    if (_terminal.shell.commandSince == null ||
        !showsCodexComposer(screen) ||
        showsCodexDraft(screen)) {
      return false;
    }
    return _terminal.putTask(text);
  }

  /// Only a terminal the window opened for codex: closing one the owner
  /// opened would take their shell with it.
  @override
  bool get canEnd => _terminal.forCodex;

  @override
  bool get atWork => _rowAtWork(_row);

  @override
  bool get resting => _rowResting(_row) && !asksInstead && !drafting;

  /// Its terminal closed, as «×» on its row closes it. A conversation of
  /// codex's server stays there, and codex unloads it itself.
  @override
  void end() => _host.closeTerminal(_terminal.id);

  @override
  DateTime? get readyToEndAt => _row.readyToEndAt;

  @override
  SessionEnding? get ending => _row.ending;

  @override
  DateTime? get heardAt => _row.lastHookEventAt;

  /// As [end]: the thread stays in codex's own history.
  @override
  Future<bool> remove() async {
    end();
    return true;
  }
}

/// Claude Code in a terminal of the window, with no job of its daemon:
/// opened by ▶, typed into never, for the window does not read Claude
/// Code's prompt off a terminal's screen as it reads codex's.
final class _ClaudeTerminal implements TrackerSessionInput {
  _ClaudeTerminal(this._row, this._terminal, this._host);

  final AgentSession _row;
  final ShellTerminal _terminal;
  final PanelHost _host;

  @override
  bool get askingOwner => _row.state == AgentSessionState.waitingPermission;

  /// Typed into never: its words wait for no compaction, the helper's note
  /// tells them (codex review of task 411, round 3, finding 3).
  @override
  bool get compacting => false;

  /// No console to show a question in.
  @override
  bool get asksInstead => false;

  @override
  bool get ready => false;

  @override
  bool get types => false;

  @override
  bool get drafting => false;

  @override
  bool get ownerWords => false;

  @override
  bool get unsentMessage => false;

  @override
  bool get listOrMessage => false;

  @override
  void open() => _host.showTerminal(_terminal.id);

  @override
  bool send(
    String text, {
    void Function()? onDropped,
    void Function()? onSent,
  }) => false;

  @override
  bool get typing => false;

  @override
  bool put(String text) => false;

  /// Closing the terminal would take the owner's shell with it.
  @override
  bool get canEnd => false;

  @override
  bool get atWork => _rowAtWork(_row);

  @override
  bool get resting => _rowResting(_row);

  @override
  void end() {}

  @override
  DateTime? get readyToEndAt => _row.readyToEndAt;

  @override
  SessionEnding? get ending => _row.ending;

  @override
  DateTime? get heardAt => _row.lastHookEventAt;

  @override
  Future<bool> remove() async => false;
}

/// A conversation of codex's server the window can resume: opened by ▶,
/// typed into never.
final class _ResumedThread implements TrackerSessionInput {
  _ResumedThread(this._row, this._thread, this._host, this._conversation);

  final AgentSession _row;
  final String _thread;
  final PanelHost _host;

  /// Puts the row on its Conversation, before [open] shows it.
  final void Function() _conversation;

  @override
  bool get askingOwner => _row.state == AgentSessionState.waitingPermission;

  /// Typed into never: as [_ClaudeTerminal.compacting].
  @override
  bool get compacting => false;

  /// No console to show a question in.
  @override
  bool get asksInstead => false;

  @override
  bool get ready => false;

  @override
  bool get types => false;

  @override
  bool get drafting => false;

  @override
  bool get ownerWords => false;

  @override
  bool get unsentMessage => false;

  @override
  bool get listOrMessage => false;

  @override
  void open() {
    _conversation();
    _host.resumeThread(_row.cwd ?? '~', _thread);
  }

  @override
  bool send(
    String text, {
    void Function()? onDropped,
    void Function()? onSent,
  }) => false;

  @override
  bool get typing => false;

  @override
  bool put(String text) => false;

  /// Codex's server unloads it itself, half an hour after its last window.
  @override
  bool get canEnd => false;

  @override
  bool get atWork => _rowAtWork(_row);

  @override
  bool get resting => _rowResting(_row);

  @override
  void end() {}

  @override
  DateTime? get readyToEndAt => _row.readyToEndAt;

  @override
  SessionEnding? get ending => _row.ending;

  @override
  DateTime? get heardAt => _row.lastHookEventAt;

  @override
  Future<bool> remove() async => false;
}

/// What [row] holds among [lists]: each item whose holder names it as
/// [trackerHolderRows] would find it, leads first (epics, then releases),
/// then tasks, each by number, and project by project in [lists]' order.
/// A folder two items carry is left out: the helper writes to neither.
///
/// An item whose holder's process is known is the row's when it is the
/// row's process, or when that process has no row among [rows]: another
/// running process under the same id holds its own (task 179).
List<TrackerHeldItem> trackerHeldBy(
  AgentSession row,
  Iterable<TrackerList> lists, {
  List<AgentSession> rows = const [],
}) {
  bool runsElsewhere(TrackerProcess? process) =>
      process != null &&
      !process.isRow(row.pid, row.startedAt) &&
      rows.any(
        (other) =>
            other.unloaded == null && process.isRow(other.pid, other.startedAt),
      );
  final held = <TrackerHeldItem>[];
  for (final list in lists) {
    final mine =
        [
          for (final item in list.items)
            if (item.session case final holder?
                when !item.duplicate &&
                    !runsElsewhere(item.sessionProcess) &&
                    trackerHolderRows(holder, [row]).isNotEmpty)
              (
                project: list.project,
                kind: item.isRelease
                    ? TrackerHeldKind.release
                    : item.isEpic
                    ? TrackerHeldKind.epic
                    : TrackerHeldKind.task,
                number: item.number,
                // A release with no name of its own goes by its number, as
                // the tracker names it (`trackerReleaseName`).
                title: item.isRelease && !trackerReleaseTitled(item)
                    ? null
                    : item.title,
                stage: trackerStageName(item, list.workflow),
              ),
        ]..sort(
          (a, b) => a.kind == b.kind
              ? a.number.compareTo(b.number)
              : _leadsFirst(a.kind).compareTo(_leadsFirst(b.kind)),
        );
    held.addAll(mine);
  }
  return held;
}

int _leadsFirst(TrackerHeldKind kind) => switch (kind) {
  TrackerHeldKind.epic => 0,
  TrackerHeldKind.release => 1,
  TrackerHeldKind.task => 2,
};

/// The holders [row]'s session may go by in a tracker's `session` header:
/// Claude Code's by its conversation, codex's by its thread, its
/// conversation and the thread its window left and still holds under
/// (task 308), as [trackerHolderRows] finds them.
Set<String> trackerHoldersOf(AgentSession row) => switch (row.vendor) {
  AgentVendor.claude => {
    if (row.knownConversationId case final id?) 'claude $id',
  },
  AgentVendor.codex => {
    if (row.threadId case final id?) 'codex $id',
    if (row.conversationId case final id?) 'codex $id',
    if (row.previousThreadId case final id?) 'codex $id',
  },
  AgentVendor.agy => const {},
};

/// The window's trackers as the panel's questions ask them: what a row holds
/// in the lists [book] has read, the tracker of the row's folder read when
/// the book does not watch it yet, and a removed session's items let go.
final class BookTrackerHolding implements TrackerHolding {
  BookTrackerHolding(this.book, {String? home, this.rows = _noRows})
    : _home = home ?? Platform.environment['HOME'] ?? '';

  final TrackerBook book;

  /// The panel's rows now: an item another running process holds under a
  /// row's id is not the row's ([trackerHeldBy], task 179).
  final List<AgentSession> Function() rows;

  static List<AgentSession> _noRows() => const [];

  /// The owner's home, which the helper writes `~` in a row's folder.
  final String _home;

  /// The project [row] works in, from the root, when it has a tracker or
  /// a routine:
  /// its main checkout's, the helper's `~` read as the home.
  String? _projectOf(AgentSession row) {
    final folder = absoluteFolder(row.project ?? row.cwd, home: _home);
    if (folder == null || !book.canKeep(folder) || !book.hasHome(folder)) {
      return null;
    }
    return folder;
  }

  @override
  List<TrackerHeldItem> heldBy(AgentSession row) {
    // Read once: another part of the window may be reading it already,
    // and a second read would only come to the same list.
    if (_projectOf(row) case final project? when !book.watches(project)) {
      unawaited(book.watch(project).catchError((Object _) {}));
    }
    return trackerHeldBy(row, book.lists, rows: rows());
  }

  @override
  Future<void> release(List<AgentSession> rows) async {
    final asks = <(String, String, TrackerProcess?)>{};
    final now = this.rows();
    for (final row in rows) {
      final projects = <String>{
        if (_projectOf(row) case final project?)
          book.list(project)?.project ?? project,
      };
      // The helper finds a holder as the window does, spaces and case
      // aside (`TrackerDesk.holderKey`): the row's own ids name it.
      for (final item in trackerHeldBy(row, book.lists, rows: now)) {
        projects.add(item.project);
      }
      // The row's process: what another one holds under its id stays
      // (task 179).
      final process = TrackerProcess.ofRow(row.pid, row.startedAt);
      for (final project in projects) {
        for (final holder in trackerHoldersOf(row)) {
          asks.add((project, holder, process));
        }
      }
    }
    // Said once every change went: a change of the project that went
    // through after a refused one would take its word away.
    final refused = <(String, Object)>[];
    for (final (project, holder, process) in asks) {
      try {
        await book.change(
          project,
          TrackerReleaseHolder(holder: holder, process: process),
          pressed: false,
        );
      } on Object catch (error) {
        refused.add((project, error));
      }
    }
    for (final (project, error) in refused) {
      book.noteRefusal(project, error);
    }
  }

  @override
  void addListener(VoidCallback listener) => book.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => book.removeListener(listener);
}
