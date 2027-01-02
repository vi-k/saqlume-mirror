import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../app/formatting.dart';
import '../../core/model/snapshot.dart';
import '../../core/model/stop.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import 'session_held_lines.dart';

/// Runs a stop from end to end: prepare, confirm, report, and — only if
/// something survived — offer force and confirm that separately.
///
/// Nothing is signalled by opening a dialog. Each stage asks the helper for a
/// fresh challenge, and the helper re-verifies the tree before it acts, so a
/// dialog left open does not turn into a stale licence to kill.
///
/// A session the owner stops is no longer watched either: the owner's word of
/// 2026-10-18, «задачу, которую пользователь останавливает сам, надо
/// переводить в неотслеживаемую». Claude Code keeps a stopped background
/// conversation as an unloaded row, and an unloaded row nobody silenced
/// stands bright among the waits — one the owner put away must not. The
/// silence is given before the signal rather than after it: the helper hands
/// it on to the unloaded row by the conversation it read off the live row,
/// and the live row may not live to the next cycle once the signal is sent.
/// A stop that signalled nothing takes the silence back, unless it had been
/// given before.
///
/// [turn] says whether the session has a turn going, whose answer is lost,
/// as it stands while the question is up; [held]
/// is what it holds in the trackers, which stays its own (task 193).
///
/// True when the tree went, all of it.
Future<bool> runStopFlow(
  BuildContext context,
  AppController controller,
  String sessionID, {
  SessionTurn? turn,
  SessionHeld? held,
}) {
  final silencedAlready = controller.settings.mutedSessions.contains(sessionID);
  return _runFlow(
    context,
    controller,
    claim: sessionID,
    of: StopSubject.session,
    row: _sessionRow(controller, sessionID),
    prepare: () => controller.prepareStop(sessionID),
    graceful: (ready, _, _) =>
        _GracefulStopDialog(challenge: ready, turn: turn, held: held),
    silence: silencedAlready
        ? null
        : (muted) => controller.setSessionTracking(sessionID, muted: muted),
  );
}

/// The stop of a session the owner said yes to in another question: the
/// codex window «Выгрузить» or «Удалить» closes, which asked first. The
/// same helper and the same reports as [runStopFlow], with no question of
/// its own. True when the tree went; when it did not, the owner has been
/// told why.
Future<bool> runAskedStopFlow(
  BuildContext context,
  AppController controller,
  String sessionID, {
  Future<void> Function(bool muted)? silence,
}) => _runFlow(
  context,
  controller,
  claim: sessionID,
  of: StopSubject.session,
  row: _sessionRow(controller, sessionID),
  prepare: () => controller.prepareStop(sessionID),
  silence: silence,
);

/// The same conversation about one process of the owner's own.
///
/// The same stages, the same helper, the same re-verification before every
/// signal — only the target is a row of the panel rather than a session, and
/// what dies is that process alone. A process the helper cannot be asked about
/// — one from a helper too old to say which process a row is — is not asked
/// about: there is nothing to name it with.
Future<void> runProcessStopFlow(
  BuildContext context,
  AppController controller,
  TopConsumer process,
) async {
  final pid = process.pid;
  final startedAt = process.startedAt;
  final claim = process.identity;
  if (pid == null || startedAt == null || claim == null) return;
  await _runFlow(
    context,
    controller,
    claim: claim,
    of: StopSubject.process,
    row: (
      show: () => controller.showStoppedProcess(process),
      forget: () => controller.forgetStoppedProcess(process),
    ),
    prepare: () =>
        controller.prepareProcessStop(pid: pid, startedAt: startedAt),
    check: controller.checkStop,
    graceful: (ready, check, _) => _GracefulProcessStopDialog(
      challenge: ready,
      check: check,
      process: process,
    ),
  );
}

/// The same conversation about every process of a gathered row — `node ×3`,
/// one program of one session — asked once and stopped in one stop. The
/// owner's word of 2026-11-06: «давай кнопку остановки у собранного ряда».
///
/// The helper checks each process as it checks one, and leaves out one that
/// ended meanwhile. A row of one is that process's own stop.
///
/// [row] says what the row has now, for a question that is open while it
/// grows, and [claim] keeps two questions about it apart: without them it is
/// the row of the processes block. The load block has rows of its own, where a
/// program of a session's run is not the session's `dart` beside it (task
/// 606).
Future<void> runProcessesStopFlow(
  BuildContext context,
  AppController controller,
  List<TopConsumer> processes, {
  List<TopConsumer> Function()? row,
  String? claim,
}) async {
  final named = [
    for (final process in processes)
      if (process.pid != null &&
          process.startedAt != null &&
          process.identity != null)
        process,
  ];
  if (named.isEmpty) return;
  if (named.length == 1) {
    return runProcessStopFlow(context, controller, named.single);
  }
  final key = named.first.rowKey;
  // What the stop takes: the row as it was pressed, and the row as it grew
  // while the question was up.
  var members = named;
  Future<StopChallenge?> prepare(List<TopConsumer> processes) async {
    final challenge = await controller.prepareProcessesStop([
      for (final process in processes)
        (pid: process.pid!, startedAt: process.startedAt!),
    ]);
    if (challenge is StopChallengeReady) members = processes;
    return challenge;
  }

  await _runFlow(
    context,
    controller,
    claim: claim ?? 'row:$key',
    of: StopSubject.row,
    row: (
      show: () {
        for (final process in members) {
          controller.showStoppedProcess(process);
        }
      },
      forget: () {
        for (final process in members) {
          controller.forgetStoppedProcess(process);
        }
      },
    ),
    prepare: () => prepare(named),
    check: controller.checkStop,
    grow: (
      named: named,
      changes: controller,
      row: () => [
        for (final process
            in row?.call() ??
                controller.topConsumers.where((one) => one.rowKey == key))
          if (process.pid != null &&
              process.startedAt != null &&
              process.identity != null)
            process,
      ],
      prepare: prepare,
    ),
    graceful: (ready, check, asking) => _GracefulRowStopDialog(
      challenge: ready,
      check: check,
      processes: asking ?? named,
    ),
  );
}

/// How a question about a gathered row grows with it: the row as it was
/// pressed ([named]), where to hear of the panel's list changing
/// ([changes]), the row in that list now ([row]), and how to ask the helper
/// again about a row that grew ([prepare]).
typedef _Growth = ({
  List<TopConsumer> named,
  Listenable changes,
  List<TopConsumer> Function() row,
  Future<StopChallenge?> Function(List<TopConsumer> processes) prepare,
});

/// What [_Asking] gives a question to draw: the helper's challenge, what is
/// left of it, and — while the helper is asked again about a row that grew —
/// the processes it is asked about, with no challenge to agree to yet.
typedef _QuestionBuilder = Widget Function(
  StopChallengeReady? ready,
  StopCheck? check,
  List<TopConsumer>? asking,
);

/// What a stop does to the row it stops: [show] stands it stopped, [forget]
/// gives it back to the helper's word.
typedef _StoppedRow = ({void Function() show, void Function() forget});

_StoppedRow _sessionRow(AppController controller, String sessionID) => (
  show: () {
    unawaited(
      controller.endSessionWait(
        controller.agentRows.where((row) => row.id == sessionID).firstOrNull,
      ),
    );
    controller.showStopped(sessionID);
  },
  forget: () => controller.forgetStopped(sessionID),
);

Future<bool> _runFlow(
  BuildContext context,
  AppController controller, {
  required String claim,
  required StopSubject of,
  _StoppedRow? row,
  required Future<StopChallenge?> Function() prepare,
  Future<StopCheck?> Function(String id)? check,
  _Growth? grow,
  _QuestionBuilder? graceful,
  Future<void> Function(bool muted)? silence,
}) async {
  // The flow is claimed for as long as it runs, not for the length of one
  // request: between the dialogs the screen stands still, and that is when a
  // second press arrives.
  if (!controller.claimStop(claim)) return false;
  // Taken before the first `await`, and everything after it is asked of the
  // navigator rather than of the page.
  //
  // The page is not the right thing to stand on for the length of a kill. The
  // compact panel runs on another engine in another window, a modal in this one
  // does not hold it, and a click in it asks the host to open a section here —
  // so the agents page can leave while the helper is still signalling. It used
  // to leave with the flow: `confirmStop` had already killed the tree, the
  // `mounted` check after it said no, and the owner was told neither what died
  // nor what survived it. The navigator outlives every section this window
  // shows, so the report follows the owner to wherever he went.
  final navigator = Navigator.of(context, rootNavigator: true);
  try {
    return await _runStopFlow(
      navigator,
      controller,
      of,
      prepare,
      check,
      grow,
      graceful,
      silence,
      row,
    );
  } finally {
    controller.releaseStop(claim);
  }
}

/// True when the tree went, all of it.
///
/// The [row] stands stopped from the confirming press on, and
/// comes back when the stop did not go clean: the owner's word of
/// 2026-10-30, «сразу делать то, что ожидаем. и только потом подтверждать
/// (или отвергать)».
Future<bool> _runStopFlow(
  NavigatorState navigator,
  AppController controller,
  StopSubject of,
  Future<StopChallenge?> Function() prepare,
  Future<StopCheck?> Function(String id)? check,
  _Growth? grow,
  _QuestionBuilder? graceful,
  Future<void> Function(bool muted)? silence,
  _StoppedRow? row,
) async {
  Future<StopResult?> confirm(String id) async {
    row?.show();
    StopResult? result;
    try {
      return result = await controller.confirmStop(id);
    } finally {
      if (result == null || !_isClean(result)) row?.forget();
    }
  }

  // The question is up at the press, and the helper's answer fills it in:
  // a helper reading a busy machine took thirteen seconds to answer, and the
  // owner waited that long for anything at all — the owner's word of
  // 2026-11-06, «очень долго ждал появления окна. за это время можно
  // несколько раз нажать».
  final pending = prepare();
  final StopChallengeReady ready;
  if (graceful != null) {
    final answer = await showAppDialog<_Answer>(
      dialog: ActOf.sessionStop,
      context: navigator.context,
      builder: (context) =>
          _Asking(pending: pending, check: check, grow: grow, build: graceful),
    );
    switch (answer) {
      case _Go(ready: final agreed):
        // The question the owner agreed to, which is not the first one when
        // the row grew under it.
        ready = agreed;
      case _Refused(:final rejected):
        if (navigator.mounted) await _showRefusal(navigator, rejected, of);
        return false;
      case null:
        return false;
    }
  } else {
    final challenge = await pending;
    if (challenge == null || !navigator.mounted) return false;
    if (challenge case final StopChallengeRejected rejected) {
      await _showRefusal(navigator, rejected, of);
      return false;
    }
    ready = challenge as StopChallengeReady;
  }

  row?.show();
  await silence?.call(true);
  final result = await confirm(ready.id);
  if (result is! StopCarriedOut) await silence?.call(false);
  if (result == null) return false;
  if (_isClean(result)) return true;
  if (!navigator.mounted) return false;
  // What comes back is the identifier a force stop would be escalated from, and
  // nothing when there is nothing to escalate. It used to be a `bool`, and the
  // identifier was fetched afterwards with a `!` on a field that was allowed to
  // be absent.
  final escalateFrom = await showAppDialog<String>(
    dialog: ActOf.sessionStopped,
    context: navigator.context,
    builder: (context) => _StopResultDialog(result: result, of: of),
  );
  if (escalateFrom == null || !navigator.mounted) return false;

  final forceChallenge = await controller.prepareForceStop(escalateFrom);
  if (forceChallenge == null || !navigator.mounted) return false;
  if (forceChallenge case final StopChallengeRejected rejected) {
    await _showRefusal(navigator, rejected, of);
    return false;
  }
  final forceReady = forceChallenge as StopChallengeReady;
  final forceApproved = await showAppDialog<bool>(
    dialog: ActOf.sessionStopForce,
    context: navigator.context,
    builder: (context) =>
        _ForceStopDialog(challenge: forceReady, remaining: result.remaining),
  );
  if (forceApproved != true || !navigator.mounted) return false;

  final forceResult = await confirm(forceReady.id);
  if (forceResult == null) return false;
  if (_isClean(forceResult)) return true;
  if (!navigator.mounted) return false;
  await showAppDialog<String>(
    dialog: ActOf.sessionStopped,
    context: navigator.context,
    builder: (context) => _StopResultDialog(result: forceResult, of: of),
  );
  return false;
}

/// A stop with nothing to report: every process went and none was left
/// alone. The row says the session is unloaded, and a report of it was one
/// more press for nothing — the owner's word of 2026-10-18: «там ещё есть
/// диалог "Сессия остановлена", где тоже надо нажать кнопку. а зачем?»
bool _isClean(StopResult result) => switch (result) {
  StopCarriedOut(
    outcome: StopOutcome.completed,
    remaining: [],
    exclusions: [],
  ) =>
    true,
  _ => false,
};

Future<void> _showRefusal(
  NavigatorState navigator,
  StopChallengeRejected challenge,
  StopSubject of,
) => showAppDialog<void>(
  dialog: ActOf.sessionStopRefused,
  context: navigator.context,
  builder: (context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: of == StopSubject.session
          ? words.stopRefusedTitle
          : words.stopNotStartedTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopClose),
        ),
      ],
      children: [Text(stopRefusalLabel(words, challenge.reason, of: of))],
    );
  },
);

/// How a question about a stop ends: [_Go] at the owner's press, with the
/// question he agreed to; [_Refused] when the helper refused before he
/// answered. Nothing — the way out, Escape, a click beside it — leaves
/// everything running.
sealed class _Answer {
  const _Answer();
}

final class _Go extends _Answer {
  const _Go(this.ready);

  final StopChallengeReady ready;
}

final class _Refused extends _Answer {
  const _Refused(this.rejected);

  final StopChallengeRejected rejected;
}

/// A question about a stop, up before the helper has answered it.
///
/// [build] is given nothing until the helper's challenge comes, and the way on
/// stays shut until then: the window can say what it knows, but only the
/// helper can say what it may signal. A refusal closes the question, and the
/// flow says why.
///
/// With [check], the question stays current while it is read: every second
/// the helper says which of its processes still run, and [build] is given
/// that too — the owner's word of 2026-11-06, «если данные изменились, в окне
/// это отобразится?». Not from the window's own list: that list carries only
/// what is busy, and a process gone quiet leaves it as surely as one that
/// ended. A question the helper no longer holds is not checked again; the
/// press says why.
///
/// With [grow], it grows with its row too: a process of the row the panel
/// shows and the question does not name is asked about again with the rest,
/// and the way on is shut until the helper answers — the owner's word of
/// 2026-11-06, «пусть не замораживает список - если в него добавляются
/// процессы, то и в окно пусть добавляются». The panel's list is good for
/// that much: a process in it runs.
class _Asking extends StatefulWidget {
  const _Asking({
    required this.pending,
    required this.build,
    this.check,
    this.grow,
  });

  final Future<StopChallenge?> pending;
  final Future<StopCheck?> Function(String id)? check;
  final _Growth? grow;
  final _QuestionBuilder build;

  @override
  State<_Asking> createState() => _AskingState();
}

class _AskingState extends State<_Asking> {
  static const _checkEvery = Duration(seconds: 1);

  StopChallengeReady? _ready;
  StopCheck? _check;
  Timer? _next;

  /// While the helper is asked again about a row that grew: what it is asked
  /// about.
  List<TopConsumer>? _asking;

  /// The processes of the question by pid, and every pid it has ever named:
  /// a process the check found gone is not asked about again when the panel,
  /// a cycle behind, still shows it.
  late final Map<int, TopConsumer> _named = {
    for (final process in widget.grow?.named ?? const <TopConsumer>[])
      process.pid!: process,
  };
  late final Set<int> _known = {..._named.keys};

  @override
  void initState() {
    super.initState();
    widget.grow?.changes.addListener(_changed);
    unawaited(
      widget.pending.then((challenge) {
        if (!mounted) return;
        switch (challenge) {
          case final StopChallengeReady ready:
            setState(() => _ready = ready);
            _checkLater();
            unawaited(_grow());
          case final StopChallengeRejected rejected:
            Navigator.of(context).pop(_Refused(rejected));
          case null:
            Navigator.of(context).pop();
        }
      }),
    );
  }

  /// One check at a time, the next a second after the last came back: a
  /// helper slow to answer is not asked again over its own answer.
  void _checkLater() {
    final check = widget.check;
    final ready = _ready;
    if (check == null || ready == null) return;
    _next?.cancel();
    _next = Timer(_checkEvery, () async {
      final answer = await check(ready.id);
      // An answer about a question since replaced is about nothing.
      if (!mounted || _ready?.id != ready.id) return;
      if (answer == null) return _checkLater();
      if (!answer.live) return;
      setState(() => _check = answer);
      if (answer.pids.isNotEmpty) _checkLater();
    });
  }

  void _changed() => unawaited(_grow());

  /// Asks the helper again when the row in the panel has a process the
  /// question does not name: what still runs of the question, and the new.
  Future<void> _grow() async {
    final grow = widget.grow;
    final ready = _ready;
    if (grow == null || ready == null || _asking != null) return;
    final added = [
      for (final process in grow.row())
        if (!_known.contains(process.pid)) process,
    ];
    if (added.isEmpty) return;
    _known.addAll([for (final process in added) process.pid!]);
    final running = _check?.pids ?? ready.summary.pids ?? _named.keys;
    final asked = [for (final pid in running) ?_named[pid], ...added];
    setState(() => _asking = asked);
    final challenge = await grow.prepare(asked);
    if (!mounted) return;
    setState(() {
      _asking = null;
      if (challenge case final StopChallengeReady grown) {
        _ready = grown;
        _check = null;
        _named
          ..clear()
          ..addAll({for (final process in asked) process.pid!: process});
      }
    });
    _checkLater();
    // The row may have grown again while the helper was asked.
    unawaited(_grow());
  }

  @override
  void dispose() {
    widget.grow?.changes.removeListener(_changed);
    _next?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _asking == null
      ? widget.build(_ready, _check, null)
      : widget.build(null, null, _asking);
}

/// The two buttons every question about a stop ends with. The focus goes to
/// the way out, not to the way on: what waits behind the other button is not
/// undoable, and a dialog answering Enter with it would be a trap. The way on
/// opens when the helper has answered.
List<Widget> _stopActions(
  BuildContext context,
  StopChallengeReady? ready,
  String go, {
  bool nothingLeft = false,
}) {
  final words = AppLocalizations.of(context)!;
  if (nothingLeft) {
    return [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(),
        child: Text(words.stopClose),
      ),
    ];
  }
  return [
    TextButton(
      autofocus: true,
      onPressed: () => Navigator.of(context).pop(),
      child: Text(words.stopCancel),
    ),
    FilledButton(
      onPressed: ready == null
          ? null
          : () => Navigator.of(context).pop(_Go(ready)),
      child: Text(go),
    ),
  ];
}

/// Where the helper's word goes while it is not in yet.
class _Checking extends StatelessWidget {
  const _Checking();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      AppLocalizations.of(context)!.stopChecking,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _GracefulStopDialog extends StatelessWidget {
  const _GracefulStopDialog({
    required this.challenge,
    required this.turn,
    required this.held,
  });

  final StopChallengeReady? challenge;

  /// Whether a turn is going: the answer it began is lost.
  final SessionTurn? turn;
  final SessionHeld? held;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final summary = challenge?.summary;
    return AppDialog(
      title: words.stopConfirmTitle,
      actions: _stopActions(context, challenge, words.agentsStopSession),
      children: [
        if (summary == null)
          const _Checking()
        else
          Text(
            words.stopSummary(
              summary.processCount,
              formatBytes(words, summary.residentBytes),
            ),
          ),
        SessionTurnLine(turn: turn, text: words.stopConfirmMidTurn),
        SessionHeldLines(held: held, letGo: false),
        const SizedBox(height: 16),
        Text(words.stopWill),
        const SizedBox(height: 8),
        _Step(words.stopStepInterrupt),
        _Step(words.stopStepWait),
        _Step(words.stopStepTerminate),
        const SizedBox(height: 12),
        Text(words.stopNothingKilled),
      ],
    );
  }
}

/// What the owner is agreeing to when the target is one process.
///
/// A different sentence from a session's, because a different thing happens:
/// one signal, to one process, and whatever it started keeps running. The steps
/// are the same steps, said of a process rather than of a tree — the helper
/// does not have a second way to stop something.
class _GracefulProcessStopDialog extends StatelessWidget {
  const _GracefulProcessStopDialog({
    required this.challenge,
    required this.check,
    required this.process,
  });

  final StopChallengeReady? challenge;
  final StopCheck? check;
  final TopConsumer process;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final children = challenge?.summary.childCount ?? 0;
    final ended = check?.pids.isEmpty ?? false;
    return AppDialog(
      title: words.stopProcessTitle(processNameOf(words, process)),
      actions: _stopActions(
        context,
        challenge,
        words.stopProcessConfirm,
        nothingLeft: ended,
      ),
      children: [
        if (ended)
          Text(words.stopProcessEnded)
        else
          Text(words.stopProcessBody),
        if (process.pid case final pid?) ...[
          const SizedBox(height: 8),
          Text(words.pidLabel('$pid')),
        ],
        if (challenge == null) ...[
          const SizedBox(height: 8),
          const _Checking(),
        ] else if (children > 0) ...[
          const SizedBox(height: 8),
          Text(
            (keysAreLinux
                ? words.stopProcessChildrenLinux
                : words.stopProcessChildren)('$children'),
          ),
        ],
        const SizedBox(height: 16),
        Text(words.stopWill),
        const SizedBox(height: 8),
        _Step(words.stopStepInterruptProcess),
        _Step(words.stopStepWaitProcess),
        _Step(words.stopStepTerminate),
        const SizedBox(height: 12),
        Text(words.stopNothingKilled),
      ],
    );
  }
}

/// What the owner is agreeing to when the target is a gathered row: each of
/// its processes, one signal each, and nothing they started.
///
/// Until the helper answers, the row as the window drew it, or as it grew;
/// then the processes the helper will signal, which are fewer when some ended
/// meanwhile — the owner's word of 2026-11-06, «проверь содержимое», over a
/// question that named six pids and counted two.
class _GracefulRowStopDialog extends StatelessWidget {
  const _GracefulRowStopDialog({
    required this.challenge,
    required this.check,
    required this.processes,
  });

  final StopChallengeReady? challenge;
  final StopCheck? check;
  final List<TopConsumer> processes;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final summary = challenge?.summary;
    final check = this.check;
    final pids =
        check?.pids ??
        summary?.pids ??
        ([for (final process in processes) ?process.pid]..sort());
    final count =
        check?.processCount ?? summary?.processCount ?? processes.length;
    final children = summary?.childCount ?? 0;
    if (check != null && check.pids.isEmpty) {
      return AppDialog(
        title: words.stopRowTitle(
          processNameOf(words, processes.first),
          '${summary?.processCount ?? processes.length}',
        ),
        actions: _stopActions(
          context,
          challenge,
          words.stopProcessConfirm,
          nothingLeft: true,
        ),
        children: [Text(words.stopRowEnded)],
      );
    }
    return AppDialog(
      title: words.stopRowTitle(
        processNameOf(words, processes.first),
        '$count',
      ),
      actions: _stopActions(context, challenge, words.stopProcessConfirm),
      children: [
        Text(words.stopRowBody),
        const SizedBox(height: 8),
        Text(words.pidLabel(pids.join(', '))),
        if (summary == null)
          const _Checking()
        else ...[
          Text(
            words.stopSummary(
              count,
              formatBytes(words, check?.residentBytes ?? summary.residentBytes),
            ),
          ),
          if (children > 0) ...[
            const SizedBox(height: 8),
            Text(
              (keysAreLinux
                  ? words.stopRowChildrenLinux
                  : words.stopRowChildren)('$children'),
            ),
          ],
        ],
        const SizedBox(height: 16),
        Text(words.stopWill),
        const SizedBox(height: 8),
        _Step(words.stopStepInterruptProcesses),
        _Step(words.stopStepWait),
        _Step(words.stopStepTerminate),
        const SizedBox(height: 12),
        Text(words.stopNothingKilled),
      ],
    );
  }
}

class _StopResultDialog extends StatelessWidget {
  const _StopResultDialog({required this.result, required this.of});

  final StopResult result;
  final StopSubject of;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final session = of == StopSubject.session;
    return AppDialog(
      title: switch (result) {
        StopCarriedOut(outcome: StopOutcome.completed) =>
          session ? words.stopResultCompleted : words.stopProcessCompleted,
        StopCarriedOut(outcome: StopOutcome.partial) =>
          session ? words.stopResultPartial : words.stopProcessPartial,
        StopCarriedOut(outcome: StopOutcome.cancelled) =>
          words.stopResultCancelled,
        StopRefused() =>
          session ? words.stopResultRejected : words.stopNotStartedTitle,
      },
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopClose),
        ),
        if (result case StopCarriedOut(:final id, :final canEscalate)
            when canEscalate)
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(id),
            child: Text(words.stopForceRest),
          ),
      ],
      children: [
        Text(words.stopProcessesExited(result.exited.length)),
        // Its own vocabulary, not the one the challenge refusals use. Read
        // through that table, seven of these eight words came out as «the
        // helper refused the request».
        if (result case StopRefused(:final reason)) ...[
          const SizedBox(height: 8),
          Text(stopResultReasonLabel(words, reason, of: of)),
        ],
        if (result.remaining.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(words.stopStillRunning, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          _IdentityList(identities: result.remaining),
        ],
        if (result.exclusions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(words.stopLeftAlone, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          for (final exclusion in result.exclusions.take(8))
            Text(
              words.stopPidWithReason(
                exclusion.identity.pid,
                stopExclusionLabel(words, exclusion),
              ),
              style: theme.textTheme.bodySmall,
            ),
          // The list beside this one has said «and N more» since it was
          // written, and this one cut at eight and said nothing — in the
          // report of a kill, about the processes deliberately left alive.
          if (result.exclusions.length > 8)
            Text(
              words.andMore('${result.exclusions.length - 8}'),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ],
    );
  }
}

class _ForceStopDialog extends StatelessWidget {
  const _ForceStopDialog({required this.challenge, required this.remaining});

  final StopChallengeReady challenge;
  final List<ProcessIdentity> remaining;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final summary = challenge.summary;
    return AppDialog(
      title: words.stopForceTitle,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopLeaveRunning),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.stopForce),
        ),
      ],
      children: [
        Text(words.stopForceBody(summary.processCount)),
        const SizedBox(height: 8),
        _IdentityList(identities: remaining),
        const SizedBox(height: 12),
        Text(words.stopForceWarning),
      ],
    );
  }
}

class _IdentityList extends StatelessWidget {
  const _IdentityList({required this.identities});

  final List<ProcessIdentity> identities;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final identity in identities.take(12))
          Text(words.stopPid(identity.pid), style: theme.textTheme.bodySmall),
        if (identities.length > 12)
          Text(
            words.andMore('${identities.length - 12}'),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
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
}
