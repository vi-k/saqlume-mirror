import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:xterm2/xterm.dart';

import '../core/model/agent_session.dart';
import 'bottom_terminal.dart';
import 'codex_draft.dart';
import 'console_session.dart';
import 'owner_sends.dart';
import 'pasted_paths.dart';
import 'project_history.dart';
import 'routine_runs.dart';
import 'shell_place.dart';
import 'terminal_reports.dart';
import 'terminal_row.dart';

/// A terminal of the window with no agent: the owner's login shell in the
/// centre, its row at the top of the block of agents, named by the folder
/// its shell stands in. See
/// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
///
/// The engine is the bottom terminal's, with a history of its own under
/// `terminals/<id>/` and the folder asked with what it runs. It lives until
/// its shell exits or the owner closes it; a terminal the window remembered
/// from its last run is [BottomTerminal.asleep] and starts its shell once the
/// owner comes in.
final class ShellTerminal {
  ShellTerminal({
    required this.id,
    required this.startsIn,
    required ConsoleRuntime runtime,
    bool asleep = false,
  }) : directory = terminalShellHistory(runtime.shells.root, id).directory,
       shell = BottomTerminal(
         job: id,
         runtime: runtime,
         own: terminalShellHistory(runtime.shells.root, id),
         followsFolder: true,
         journalWord: 'terminal',
         screenFile:
             '${terminalShellHistory(runtime.shells.root, id).directory}'
             '/screen.ans',
         asleep: asleep,
       ) {
    shell.holdsKeys = _holdsKeys;
  }

  /// `t` and eight hexadecimal digits: see [isTerminalId].
  final String id;

  /// Where its shell starts: the folder it was opened in, or the one its
  /// last shell stood in before the window's last run ended.
  final String startsIn;

  final BottomTerminal shell;

  /// Its own folder, `<root>/terminals/<id>/`: its shell's history, and the
  /// files codex's draft passes through (`codex_draft.dart`).
  final String directory;

  /// Whether its screen shows a question of codex's where its composer was
  /// ([showsCodexQuestion], task 411): read again a quarter of a second
  /// after the screen changes, and told only as it changes, not at each
  /// frame codex draws. Watched from the first ask on.
  ValueListenable<bool> get codexQuestion =>
      _codexQuestion ??= _watchQuestion();
  ValueNotifier<bool>? _codexQuestion;
  Timer? _questionRead;

  /// Lets its shell go ([BottomTerminal.dispose]), and the read of codex's
  /// question still to come with it.
  void dispose() {
    _disposed = true;
    _questionRead?.cancel();
    _questionRead = null;
    _keysWaitNoMore();
    shell.dispose();
  }

  var _disposed = false;

  ValueNotifier<bool> _watchQuestion() {
    final terminal = shell.terminal;
    final asks = ValueNotifier(showsCodexQuestion(terminal));
    terminal.addListener(() {
      if (_disposed) return;
      _questionRead ??= Timer(const Duration(milliseconds: 250), () {
        _questionRead = null;
        asks.value = showsCodexQuestion(terminal);
      });
    });
    return asks;
  }

  /// The id of the row a codex launched in it stands as until the helper's
  /// row of its window comes ([launching]).
  String get launchId => 'launch:$id';

  /// Whether [row] is the row of a codex window in this terminal, or of the
  /// launch of one, whose terminal is not known for its first two seconds.
  bool holdsCodex(AgentSession row) =>
      row.vendor == AgentVendor.codex &&
      !row.isThreadRow &&
      (row.id == launchId || (row.tty != null && row.tty == shell.tty));

  /// The codex conversation this terminal was opened to resume, until the
  /// window has marked the codex window on its terminal Saqlume's: the press
  /// on the conversation's row was the owner's word for it. See
  /// `docs/records/2026-10-22-own-codex-session-design.md`.
  String? resuming;

  /// The codex conversation this terminal was opened to resume, while codex
  /// is in it ([forCodex]) and shows it: the side stands the conversation's
  /// row and its window's as one. Unlike [resuming], kept once the window is
  /// marked; gone once the helper shows the window on another.
  String? resumed;

  /// The codex conversation whose `codex resume` ended here with an error,
  /// and when: the next wake of it runs in this terminal, while nothing else
  /// has (`ConsoleConductor.wakeTerminal`).
  ({String thread, DateTime endedAt})? failedResume;

  /// The conversation the helper last named for the codex window in this
  /// terminal, while codex is in it ([forCodex]): it stands while the
  /// helper has lost the window's row for a while, as it reconnects, so the
  /// centre keeps the tabs it shows under the conversation. Unlike
  /// [resumed], learned for a «New Session» too, and a later conversation
  /// of the same window replaces it. Gone when the window left it at work
  /// and the conversation has a row of its own.
  String? threadSeen;

  /// The codex «New Session» started in this terminal, until the window has
  /// marked its row Saqlume's and named its conversation. See
  /// `docs/records/2026-10-22-codex-new-session-design.md`.
  CodexLaunch? launching;

  /// The launch the window waited for no longer, whose row the helper has
  /// not shown yet: nothing more is typed for it, and its row still takes
  /// its mark, its section and what was written in its Conversation when it
  /// comes, while its codex goes (task 566).
  CodexLaunch? late;

  /// The name «New Session» asked for the codex it started here and the
  /// window could not type in time ([CodexLaunch]), until codex calls its
  /// conversation by it or leaves: the card of its row offers the
  /// `/rename`, as for a name Claude Code lost.
  String? unnamed;

  /// The routine it was opened for (task 522), kept over the window's restart:
  /// its next run by ▶ goes here again. [routineTitle] is what the routine is
  /// called, and with it the terminal; none before a snapshot said.
  RoutineRef? routine;
  String? routineTitle;

  /// Whether it was opened for codex — «New Session» or a press on a
  /// conversation's row — and codex has not left it yet: while it is, its
  /// row is codex's, not one of «Terminals», and codex leaving it closes
  /// it. See `docs/records/2026-10-22-agent-window-leaves-design.md`.
  var forCodex = false;

  /// Whether the owner typed or pasted anything into it, a launched codex's
  /// since its composer came: see [ConsoleSession.ownerTyped].
  var ownerTyped = false;

  /// Where its shell stands now, or will start.
  String get folder => shell.standsIn ?? startsIn;

  /// The project [folder] belongs to ([projectOf]), read again only when
  /// the folder changes: the tracker of a codex in it is that project's.
  String get project {
    final folder = this.folder;
    if (_projectOf case (final known, final project) when known == folder) {
      return project;
    }
    final project = projectOf(folder);
    _projectOf = (folder, project);
    return project;
  }

  (String, String)? _projectOf;

  /// A task from the tracker pasted into codex's composer and sent, as a console
  /// sends one: the owner's word of 2026-10-30 of the panel's tasks over a
  /// codex, «почему там "Сессия не открыта"?». Nothing where no composer is
  /// on the screen ([showsCodexComposer]): a key typed into one of codex's
  /// lists chooses. Without bracketed paste the comment's paragraphs join
  /// the words, or each new line would send.
  ///
  /// The Return comes [_taskPause] after the paste, while the composer is
  /// still there: codex takes a Return within 120 ms of fast keys as a new
  /// line of them, see `_renamePause` of the window.
  ///
  /// A list of codex's over the composer when the Return is due, an
  /// approval say, would take the Return as its choice: the Return waits,
  /// asked again every [_taskPoll], for the composer to come back. Back,
  /// the Return sends only the words pasted, all of them and nothing else:
  /// codex hands its draft whole on Ctrl-G ([takeCodexDraft]), pastes
  /// spelled out and new lines kept, where the screen shows a long paste as
  /// `[Pasted Content N chars]` and wraps lines as it likes. A draft that
  /// is not they — another note, the owner's words, nothing, or one codex
  /// did not hand over in [_draftPatience] — is not sent, and the words are
  /// given up on (the third review of task 277, finding 1). A composer not
  /// back in [_taskPatience] gives them up too, the words left where they
  /// are: no key wipes codex's composer surely, and Ctrl-C twice would
  /// close codex.
  ///
  /// Whether the task went into the composer: false where none is shown.
  /// Taken, it calls [onSent] once its Return was pressed, or [onDropped]
  /// if the Return never comes: the composer back with other words than
  /// these, or not back in [_taskPatience], the terminal closed or let go
  /// first ([dropTask]). Exactly one of them, once, as a console's prompt
  /// calls them (the reviews of task 277).
  ///
  /// What the owner types meanwhile waits and goes right after the Return
  /// ([_holdsKeys]): the Return would send it with the words (task 474).
  ///
  /// [images] go first, each a paste of its own: codex takes a path for a
  /// picture only alone in its paste, one to a paste (task 282, measured
  /// 2026-12-13). A prompt of pictures alone pastes no words.
  ///
  /// With [stands] the words are of use only while it says so, and only by
  /// themselves: the answers to a question of codex's ([taskAlone]). It is
  /// asked again as the Return is due; no more, the words are wiped off the
  /// composer and dropped, not sent as the start of another turn (the
  /// review of task 518, findings 1 and 2).
  bool sendTask(
    String text, {
    List<String> images = const [],
    bool Function()? stands,
    void Function()? onSent,
    void Function()? onDropped,
  }) {
    if (taskAlone || stands != null && taskWaits) return false;
    final screen = shell.terminal;
    if (images.isNotEmpty) {
      if (!showsCodexComposer(screen)) return false;
      _asWindow(() {
        for (final image in images) {
          screen.paste(pastedPaths([image]));
        }
      });
    }
    final pasted = images.isNotEmpty && text.isEmpty
        ? ''
        : _asWindow(() => _paste(text));
    if (pasted == null) return false;
    if (!taskWaits) {
      _taskText = '';
      _taskImages = 0;
      _taskPictures = const [];
      taskNote = null;
      _taskSent.clear();
      _taskDropped.clear();
      _taskStands = stands;
      _taskWaited = Duration.zero;
    }
    // A draft being checked is no longer the whole: the next Return checks
    // it again.
    _checking = false;
    _check++;
    _taskText += pasted;
    _taskImages += images.length;
    _taskPictures = [..._taskPictures, ...images];
    if (onSent != null) _taskSent.add(onSent);
    if (onDropped != null) _taskDropped.add(onDropped);
    // Whoever pasted this, what was told of the words before is told the
    // whole now: the Return sends it as one.
    taskNote?.grew(_taskText, images: _taskImages, pictures: _taskPictures);
    _taskReturn?.cancel();
    _taskReturn = Timer(_taskPause, _returnDue);
    return true;
  }

  /// [sendTask]'s Return, due: pressed where the composer shows, else
  /// waited with.
  void _returnDue() {
    final screen = shell.terminal;
    if (!showsCodexComposer(screen)) {
      // A command pasted (`!…`), a session's suggestion say, puts the
      // composer into codex's shell mode, which marks it `!` for `›`: due as
      // pasted, the words read there, its Return runs it (task 367). Only
      // so: the window types nothing else into a line in shell mode, where
      // its words would run as the owner's command.
      if (_taskWaited == Duration.zero &&
          codexShellLineReads(screen, _taskText)) {
        return _pressReturn();
      }
      if (_taskWaited >= _taskPatience) {
        _dropTask();
        return;
      }
      _taskWaited += _taskPoll;
      _taskReturn = Timer(_taskPoll, _returnDue);
      return;
    }
    if (!_stillStands) return _wipeTask();
    // Due as pasted: the words are there.
    if (_taskWaited == Duration.zero) return _pressReturn();
    // Back after a list: sent only if the draft is the words, whole.
    if (!showsCodexDraft(screen) || !codexDraftReachable(directory)) {
      return _dropTask();
    }
    _checking = true;
    unawaited(_returnIfTheWords(++_check, _taskText));
  }

  /// Asks codex for its draft, and presses the Return if it is [words],
  /// else gives them up; nothing if the task changed meanwhile ([check]).
  Future<void> _returnIfTheWords(int check, String words) async {
    final draft = await takeCodexDraft(
      directory,
      shell.type,
      within: _draftPatience,
    );
    if (check != _check || !_checking) return;
    _checking = false;
    if (draft != null &&
        _draftText(draft) == _draftText(words) &&
        showsCodexComposer(shell.terminal)) {
      _stillStands ? _pressReturn() : _wipeTask();
    } else {
      _dropTask();
    }
  }

  /// See [sendTask]'s `stands`.
  bool Function()? _taskStands;
  bool get _stillStands => _taskStands?.call() ?? true;

  /// Whether the task that waits goes by itself: another is refused till
  /// its Return, or till it is dropped ([afterTask]).
  bool get taskAlone => taskWaits && _taskStands != null;

  /// Calls [then] once the task that waits was sent or dropped, before the
  /// keys kept meanwhile go: what [then] pastes, they come after. False,
  /// the terminal closes or is let go, and nothing is to be pasted.
  void afterTask(void Function(bool open) then) => _afterTask.add(then);
  final _afterTask = <void Function(bool open)>[];

  void _callAfterTask({bool open = true}) {
    final calls = [..._afterTask];
    _afterTask.clear();
    for (final call in calls) {
      call(open);
    }
  }

  /// The words of the task that waits wiped off codex's composer, then
  /// dropped. Ctrl+C on a composer with words in it clears them and nothing
  /// more (`BottomPane::on_ctrl_c`, 0.180.0); on an empty one it would cut
  /// the turn or arm the quit, so none is pressed there.
  void _wipeTask() {
    if (shell.commandSince != null && showsCodexDraft(shell.terminal)) {
      shell.type('\x03');
    }
    _dropTask();
  }

  /// [text] as a draft is compared: its line ends codex's own, none after
  /// its last line.
  static String _draftText(String text) =>
      text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trimRight();

  void _pressReturn() {
    final sent = [..._taskSent];
    _forgetTask();
    shell.type('\r');
    for (final call in sent) {
      call();
    }
    _callAfterTask();
    _letKeysGo();
  }

  /// What the owner pressed in codex's composer since [sendTask] pasted
  /// there, in order, to go once its Return was pressed. Codex 0.180.0
  /// sends the words alone and keeps the keys in its composer, however
  /// close they come after the Return.
  final _keysHeld = <String>[];

  /// Whether the window pastes its own words now ([_asWindow]).
  var _pastes = false;

  T _asWindow<T>(T Function() pastes) {
    final was = _pastes;
    _pastes = true;
    try {
      return pastes();
    } finally {
      _pastes = was;
    }
  }

  /// Keeps [data] for after the Return of the task that waits ([_keysHeld]).
  /// The terminal's own answers go at once, and so do keys into a list over
  /// the composer, and the owner's Return, which sends the words, and
  /// Ctrl+C, unless keys before them wait.
  bool _holdsKeys(String data) {
    // Not the answer to codex's question of trust, before its composer.
    if (!_pastes && launching?.typed != false && !isTerminalReport(data)) {
      ownerTyped = true;
    }
    if (!_pastes && data == '\r' && _ownersWordsStand) {
      if (shell.tty case final tty?) ownerSends.said(sentKeyOfTerminal(tty));
    }
    if (_pastes || !taskWaits || isTerminalReport(data)) return false;
    if (_keysHeld.isEmpty && (data == '\r' || isCtrlC(data))) return false;
    if (!_showsTask) return false;
    _keysHeld.add(data);
    return true;
  }

  /// Whether words the owner's Return would send stand in codex's composer
  /// or in its shell mode.
  bool get _ownersWordsStand =>
      shell.commandSince != null &&
      (showsCodexComposer(shell.terminal) && showsCodexDraft(shell.terminal) ||
          showsCodexShellDraft(shell.terminal));

  /// Whether the line the task was pasted into is on the screen: codex's
  /// composer, or its shell mode with a command pasted.
  bool get _showsTask =>
      showsCodexComposer(shell.terminal) ||
      codexShellLineReads(shell.terminal, _taskText);

  /// Sends what [_keysHeld] kept, each as it was pressed, into the line it
  /// was pressed in, once the task's Return was [pressed].
  ///
  /// Never pressed, the window's words stay in the composer, told as
  /// dropped: the owner's Return is not pressed either, or it would send
  /// them. Under a list the rest waits for the composer to come back
  /// ([_keysWait]): a key there chooses.
  void _letKeysGo({bool pressed = true}) {
    if (!pressed) _keysHeld.removeWhere((key) => key == '\r');
    if (_disposed) _keysHeld.clear();
    // Another task went in first ([afterTask]): they go after its Return.
    if (_keysHeld.isEmpty || taskWaits) return;
    if (!pressed && !showsCodexComposer(shell.terminal)) return _keysWait();
    final keys = [..._keysHeld];
    _keysHeld.clear();
    keys.forEach(shell.type);
  }

  /// Keeps [_keysHeld] until codex's composer is back, looking at each frame
  /// it draws; codex left meanwhile, they go nowhere: a shell would run
  /// them.
  void _keysWait() {
    if (_keysWaiting != null) return;
    final codex = shell.commandSince;
    final screen = shell.terminal;
    void drawn() {
      if (shell.commandSince != codex) {
        _keysHeld.clear();
      } else if (!showsCodexComposer(screen)) {
        return;
      }
      _keysWaitNoMore();
      _letKeysGo();
    }

    _keysWaiting = drawn;
    screen.addListener(drawn);
  }

  void _keysWaitNoMore() {
    final waiting = _keysWaiting;
    _keysWaiting = null;
    if (waiting != null) shell.terminal.removeListener(waiting);
  }

  void Function()? _keysWaiting;

  /// Codex's draft being asked for ([_returnIfTheWords]): the task waits
  /// still, and [_check] tells which ask is of the task as it is now.
  var _checking = false;
  var _check = 0;

  /// How long [sendTask]'s Return has waited for a list over the composer
  /// to go.
  var _taskWaited = Duration.zero;

  /// The task waiting for its Return given up on: the terminal closes or
  /// is let go, and no Return will come. Its senders are told it was
  /// dropped ([sendTask]); nothing when none waits.
  void dropTask() {
    if (!taskWaits) return;
    _taskReturn?.cancel();
    _dropTask(open: false);
  }

  void _dropTask({bool open = true}) {
    final note = taskNote;
    final dropped = [..._taskDropped];
    _forgetTask();
    note?.unsent();
    for (final call in dropped) {
      call();
    }
    _callAfterTask(open: open);
    _letKeysGo(pressed: false);
  }

  void _forgetTask() {
    _checking = false;
    _check++;
    _taskText = '';
    _taskImages = 0;
    _taskPictures = const [];
    taskNote = null;
    _taskSent.clear();
    _taskDropped.clear();
    _taskStands = null;
  }

  /// What the senders of [taskText] are to call once its Return was
  /// pressed, or once it never will be.
  final _taskSent = <void Function()>[];
  final _taskDropped = <void Function()>[];

  /// The words [sendTask] pasted that wait for its Return, all of them,
  /// whoever sent them: the Return sends them as one prompt. Empty when
  /// none waits.
  String get taskText => taskWaits ? _taskText : '';
  String _taskText = '';

  /// How many pictures went before [taskText]'s words (task 282).
  int get taskImages => taskWaits ? _taskImages : 0;
  var _taskImages = 0;

  /// Those pictures by the paths pasted, the window's copies (task 405).
  List<String> get taskPictures => taskWaits ? _taskPictures : const [];
  var _taskPictures = const <String>[];

  /// What the sender of [taskText] tied to it, till its Return: History's
  /// prompt sent ([ShellView]), told the whole once more is pasted after
  /// it, by the tracker too.
  TaskNote? taskNote;

  /// [text] pasted into codex's composer and left there, for the owner to
  /// finish: one of the session's suggestions ([SessionSuggestions]), its new
  /// line at the end kept where bracketed paste is on. Whether
  /// it went in: false where no composer is shown ([showsCodexComposer]).
  bool putTask(String text) => _paste(text) != null;

  /// Gives its screen the keys, while a view shows it (`ShellView`).
  void Function()? takeKeys;

  /// [text] pasted into codex's composer as [putTask] pastes it: what went
  /// in, null where no composer is shown.
  String? _paste(String text) {
    final screen = shell.terminal;
    if (!showsCodexComposer(screen)) return null;
    final pasted = screen.bracketedPasteMode
        ? text
        : text.replaceAll(RegExp(r'\s*\n+\s*'), ' ');
    screen.paste(pasted);
    return pasted;
  }

  Timer? _taskReturn;

  /// Whether a task pasted by [sendTask] still waits for its Return: a
  /// second one goes into the composer after it, and the Return sends both
  /// as one.
  bool get taskWaits => (_taskReturn?.isActive ?? false) || _checking;

  /// Whether keys of the owner's wait for that Return, to go into the line
  /// after it.
  bool get keysWait => _keysHeld.isNotEmpty;

  static const _taskPause = Duration(milliseconds: 500);

  /// How often a Return kept by a list over the composer asks again, and
  /// for how long: less than the two minutes the helper lends a sleeping
  /// holder's notes for (task 277), so that one given up on goes back
  /// before the helper takes it back itself.
  static const _taskPoll = Duration(milliseconds: 250);
  static const _taskPatience = Duration(seconds: 90);

  /// How long codex is given to hand its draft over on Ctrl-G, as at a
  /// quit (`SaqlumeWindow`).
  static const _draftPatience = Duration(milliseconds: 1500);

  /// What its card says, see [TerminalFacts]. The files behind it — git's
  /// `HEAD` and the project's history — are read again only when the folder
  /// changes or a command starts or ends: the window asks at every change of
  /// its own.
  TerminalFacts get facts {
    final key = (folder, shell.commandSince, shell.lastCommand?.endedAt);
    if (key != _factsKey) {
      _factsKey = key;
      final project = projectOf(folder);
      _read = (
        project: project != folder && Directory('$project/.git').existsSync()
            ? project.split('/').last
            : null,
        branch: gitBranchOf(folder),
        commands: shell.history.countOf(folder),
      );
    }
    final read = _read!;
    return (
      project: read.project,
      branch: read.branch,
      shell: shell.shell.split('/').last,
      openedAt: shell.openedAt,
      runningSince: shell.commandSince,
      last: shell.lastCommand,
      commands: read.commands,
    );
  }

  Object? _factsKey;
  ({String? project, String? branch, int? commands})? _read;

  static final _random = Random.secure();

  /// A new id, none of [taken].
  static String newId(Iterable<String> taken) {
    final used = taken.toSet();
    while (true) {
      final id =
          't${[for (var i = 0; i < 4; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
      if (!used.contains(id)) return id;
    }
  }
}

/// The name each of [terminals] goes by, by id: its folder whole, [home] in
/// it written `~` — `~/development/my/saqlume`. Two in one folder are told
/// apart by the order they were opened in: `~/work`, `~/work 2`.
Map<String, String> terminalNames(
  List<({String id, String folder})> terminals, {
  required String home,
}) {
  final seen = <String, int>{};
  return {
    for (final (:id, :folder) in terminals)
      id: switch (seen.update(
        _nameOf(folder, home),
        (count) => count + 1,
        ifAbsent: () => 1,
      )) {
        1 => _nameOf(folder, home),
        final count => '${_nameOf(folder, home)} $count',
      },
  };
}

/// [path] as a terminal's name begins: [home] in it written `~`, no slash at
/// its end.
String terminalFolderName(String path, {required String home}) =>
    _nameOf(path, home);

String _nameOf(String path, String home) {
  final folder = path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  if (home.isEmpty || home == '/') return folder;
  if (folder == home) return '~';
  if (folder.startsWith('$home/')) return '~${folder.substring(home.length)}';
  return folder;
}

/// What «New Session» asked of a codex it started in a terminal of the
/// window: the [name] its conversation gets by `/rename`, codex having no
/// flag for it, and the owner's section it goes into, [sectionId]. [at]: when
/// it was asked, to give up waiting for the row. [prompt] is the session's
/// first message: it goes in only after the name has been sent.
final class CodexLaunch {
  CodexLaunch({
    required this.name,
    required this.at,
    required this.patience,
    this.sectionId,
    this.prompt,
  });

  final String name;
  final DateTime at;

  /// How long it waits for its composer: a launch keeps what the settings
  /// said when it began.
  final Duration patience;
  final String? sectionId;
  final String? prompt;

  /// The row of its window was marked Saqlume's and put in its section.
  var marked = false;

  /// `/rename <name>` was typed into its window, with no Return yet.
  var typed = false;

  /// When codex was first seen to read it: see `codexComposerReads`.
  DateTime? read;

  /// Its Return was typed too.
  var named = false;

  /// The [prompt] went into the composer: sent, or only put there.
  var prompted = false;
}

/// Whether [terminal] shows a question of codex's where its composer was:
/// the last line on its screen that opens with `›` is a numbered list's
/// chosen entry — `› 1. Yes, proceed` on an approval, `› 1. Trust and
/// continue` on its folder screen, `› 3. Skip until next version` on its
/// update one — and the list of agents is not up (task 411). Words with
/// Return would answer it. The lists codex opens over a composer it still
/// shows stand above the composer, and are no question.
bool showsCodexQuestion(Terminal terminal) {
  if (showsCodexAgentList(terminal)) return false;
  if (_showsRaisedQuestion(terminal)) return true;
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = buffer.height - 1; y >= first; y--) {
    final line = buffer.lines[y].getText().trim();
    if (line == '›') return false;
    if (line.startsWith('› ')) return _listEntry.hasMatch(line);
  }
  return false;
}

/// Whether [terminal] shows codex's composer, where `/rename` can be typed:
/// the last line on its screen that opens with `›`, when it is no list's
/// entry. Codex's lists mark the chosen entry the same way, but numbered:
/// `› 1. Trust and continue` on its folder screen, `› 3. Skip until next
/// version` on its update one, `› 1. Yes, proceed` on an approval. A key
/// typed there chooses, and the `n` of `/rename` would close codex. Such a
/// list hides the composer; a message sent above keeps its `›` and is no
/// composer. The lists codex opens over a composer it still shows — its
/// commands, mentions, skills — stand above it. The composer takes keys from
/// its first frame on, as a draft codex sends once its conversation is up.
/// Its list of agents, see [showsCodexAgentList], marks the chosen task with
/// an unnumbered `›`, and is no composer either.
bool showsCodexComposer(Terminal terminal) => _composerLine(terminal) != null;

/// The line of codex's composer on [terminal]'s screen, see
/// [showsCodexComposer].
int? _composerLine(Terminal terminal) {
  if (showsCodexAgentList(terminal)) return null;
  if (_showsRaisedQuestion(terminal)) return null;
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = buffer.height - 1; y >= first; y--) {
    final line = buffer.lines[y].getText().trim();
    if (line == '›') return y;
    if (line.startsWith('› ')) return _listEntry.hasMatch(line) ? null : y;
  }
  return null;
}

/// Whether [terminal] shows a question codex asked while its turn goes on
/// raised in the composer's place, told by the keys under it, `enter submit
/// ⌃] skip` (0.180.0): one with no ways has no `›` of its own, and the last
/// line that opens with it is a message sent above, which read as the
/// composer. What was pasted then went into the question as its answer (the
/// owner's task 518). The keys may be the owner's own and wrap in a narrow
/// window; cut there, they tell nothing.
bool _showsRaisedQuestion(Terminal terminal) {
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  final foot = <String>[];
  for (var y = buffer.height - 1; y >= first && foot.length < 3; y--) {
    final line = buffer.lines[y].getText().trim();
    if (line.isNotEmpty) foot.insert(0, line);
  }
  return _raisedKeys.hasMatch(foot.join('\n'));
}

/// Two hints of keys apart by their spaces or by a wrap: words of the owner's
/// own in the composer read otherwise.
final _raisedKeys = RegExp(
  r'^\S+ submit(?: {2,}|\n)\S+ skip(?=\s|$)',
  multiLine: true,
);

/// Whether codex's composer on [terminal]'s screen reads [text] and nothing
/// else: codex has read the keys typed into it. A codex just started draws
/// its composer before it reads the keyboard, and keys typed meanwhile wait
/// in the terminal and reach it at once, as a paste, with a Return among
/// them a new line of it rather than a send — the owner's word of
/// 2026-10-26, 01:16, «появилось /rename bubble-2, но сообщение не
/// отправилось».
bool codexComposerReads(Terminal terminal, String text) {
  final composer = _composerLine(terminal);
  if (composer == null) return false;
  final buffer = terminal.buffer;
  if (buffer.lines[composer].getText().trim() != '› $text') return false;
  // A paste's new line stands as a line of its own under it.
  final next = composer + 1;
  return next >= buffer.height || buffer.lines[next].getText().trim().isEmpty;
}

/// Whether [terminal] shows codex's composer in its shell mode reading the
/// command [text] pasted into it: [text] opens with `!`, and the last line
/// on the screen that opens with `!` in its first column or with `›` is a
/// `!` one, its words the command's or, wrapped, their start. Codex 0.178.0
/// marks its composer `!` for `›` once its words open with `!`, and runs
/// them as a command on Return: the owner's word of 2026-12-16, «команды ты
/// можешь предлагать подсказкой» (task 367). Such a line is no composer for
/// [showsCodexComposer]: the window's own words, a note of the tracker's,
/// typed there would run as a command.
bool codexShellLineReads(Terminal terminal, String text) {
  if (!text.startsWith('!')) return false;
  final command = text.substring(1).trim();
  if (command.isEmpty) return false;
  final words = _shellLineWords(terminal);
  return words != null && words.isNotEmpty && command.startsWith(words);
}

/// Whether [terminal] shows codex's composer in its shell mode holding a
/// command, as [codexShellLineReads] finds its line: words the owner typed
/// after `!` and has not sent, which go with the terminal when it closes
/// (the second review of task 391).
bool showsCodexShellDraft(Terminal terminal) =>
    _shellLineWords(terminal)?.isNotEmpty ?? false;

/// The words after `!` on codex's composer in shell mode: the last line on
/// the screen that opens with `!` in its first column, under any that opens
/// with `›`; null when there is none, or codex shows its list of agents.
String? _shellLineWords(Terminal terminal) {
  if (showsCodexAgentList(terminal)) return null;
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = buffer.height - 1; y >= first; y--) {
    final line = buffer.lines[y];
    final text = line.getText();
    if (text.trim().startsWith('›')) return null;
    if (line.length == 0 || line.getCodePoint(0) != _shellMark) continue;
    return text.substring(1).trim();
  }
  return null;
}

/// `!`, codex's mark of its composer in shell mode.
const _shellMark = 0x21;

/// Whether codex's composer on [terminal]'s screen holds words of the
/// owner's: its line, see [showsCodexComposer], and the lines under it up to
/// the blank one over the footer, have a cell past the `›` that is neither
/// blank nor faint. A draft may have a blank line of its own: codex keeps
/// its cursor in the composer, and the lines down to the cursor are the
/// draft's too (the review of task 518, finding 4); one on the screen's last
/// words, the footer, was caught halfway through a frame. An empty composer shows
/// its hint faint, `Ask Codex to do anything`. Codex's own wrap and a blank line
/// of the draft cannot be told from the screen: this says whether there is
/// a draft, not what it is — `takeCodexDraft` asks codex for that.
bool showsCodexDraft(Terminal terminal) {
  final composer = _composerLine(terminal);
  if (composer == null) return false;
  final buffer = terminal.buffer;
  var cursor = terminal.cursorVisibleMode ? buffer.absoluteCursorY : -1;
  if (![for (var y = cursor + 1; y < buffer.height; y++) buffer.lines[y]]
      .any((line) => line.getText().trim().isNotEmpty)) {
    cursor = -1;
  }
  for (var y = composer; y < buffer.height; y++) {
    final line = buffer.lines[y];
    if (y > composer && y > cursor && line.getText().trim().isEmpty) break;
    var x = 0;
    if (y == composer) {
      while (x < line.length && line.getCodePoint(x) != _mark) {
        x++;
      }
      x++;
    }
    for (; x < line.length; x++) {
      final code = line.getCodePoint(x);
      if (code == 0 || code == 0x20) continue;
      if (line.getAttributes(x) & CellAttr.faint != 0) continue;
      return true;
    }
  }
  return false;
}

/// `›`, codex's mark of its composer.
const _mark = 0x203A;

/// Whether [terminal] shows codex's list of agents, the screen `←` opens
/// over its conversation: `Agent command center` at its top and `esc back`
/// among the keys at its bottom. The window takes it for codex left. See
/// `docs/records/2026-10-22-agent-window-leaves-design.md`.
bool showsCodexAgentList(Terminal terminal) {
  var title = false;
  var back = false;
  for (final line in _screenLines(terminal)) {
    title = title || line.startsWith('Agent command center');
    back = back || line.contains('esc back');
  }
  return title && back;
}

/// The lines on [terminal]'s screen, trimmed.
Iterable<String> _screenLines(Terminal terminal) sync* {
  final buffer = terminal.buffer;
  final first = (buffer.height - terminal.viewHeight).clamp(0, buffer.height);
  for (var y = first; y < buffer.height; y++) {
    yield buffer.lines[y].getText().trim();
  }
}

final _listEntry = RegExp(r'^› \d+\. ');

/// What [ShellTerminal.taskNote] holds: told the whole of the words that
/// wait for the Return each time more is pasted after them, and that they
/// were not sent when no composer was there for the Return.
abstract interface class TaskNote {
  /// The words waiting are [whole] now, after [images] pictures, whose
  /// paths pasted are [pictures].
  void grew(String whole, {int images = 0, List<String> pictures = const []});
  void unsent();
}
