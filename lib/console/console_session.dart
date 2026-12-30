import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:xterm2/xterm.dart';

import '../core/model/window_values.dart';
import '../core/platform/host_commands.dart';
import 'bottom_terminal.dart';
import 'claude_prompt.dart';
import 'console_launch.dart';
import 'console_palette.dart';
import 'console_pty.dart';
import 'console_title.dart';
import 'held_sends.dart' show pressTurn;
import 'job_removal.dart';
import 'launch_reader.dart';
import 'owner_sends.dart';
import 'pasted_paths.dart';
import 'saqlume_run_bin.dart';
import 'sent_prompts.dart';
import 'terminal_reports.dart';

sealed class ConsoleState {
  const ConsoleState();
}

final class ConsoleStarting extends ConsoleState {
  const ConsoleStarting();
}

final class ConsoleLive extends ConsoleState {
  const ConsoleLive();
}

/// The viewer left by itself: `claude rm`, `claude stop`, the service fell.
final class ConsoleClosed extends ConsoleState {
  const ConsoleClosed();
}

final class ConsoleFailed extends ConsoleState {
  const ConsoleFailed(this.why);
  final ConsoleFailure why;
}

enum ConsoleFailure { noClaude, didNotStart }

/// `claude --bg` ended without a job: [code] or [signal], or neither when
/// the exit could not be read; its output stays on the screen.
final class ConsoleLaunchFailed extends ConsoleState {
  const ConsoleLaunchFailed({this.code, this.signal});
  final int? code;
  final int? signal;
}

/// `claude attach` ended with [code], not 0: Claude Code could not wake,
/// attach or reconnect to the job, as for a folder not trusted; its words
/// stay on the screen. A viewer that leaves the usual way, Ctrl-C or the
/// job ended or stopped, exits with 0 and closes the console
/// ([ConsoleClosed]). See
/// `docs/records/2026-11-30-a-failed-wake-keeps-its-words-design.md`.
final class ConsoleAttachFailed extends ConsoleState {
  const ConsoleAttachFailed(this.code);
  final int code;
}

/// The step the viewer left at.
enum ConsoleRelease { ctrlZ, hangUp, kill, alreadyGone }

/// What a console needs of the world: how to start a pty and find Claude
/// Code, what the host knows, and where the journal is. One for every
/// console; the cases build theirs from `FakeConsoleWorld`.
final class ConsoleRuntime {
  ConsoleRuntime({
    required this.spawn,
    required this.claude,
    required this.claudeShell,
    required this.terminalOf,
    required this.viewerWord,
    required this.folderOf,
    required this.note,
    required this.home,
    required this.environment,
    required this.brightness,
    required this.remove,
    required this.unload,
    required this.shells,
    this.removeThread,
    this.claudeTheme,
    this.claudeServer,
    this.patience = const Duration(seconds: 1),
    this.viewerPoll = const Duration(seconds: 1),
    this.clock = DateTime.now,
    this.values = WindowValues.defaults,
    SentPrompts? sent,
  }) : sent = sent ?? sentPrompts;

  final ConsolePtyFactory spawn;

  /// The window's numbers in force, asked each time.
  final WindowValues Function() values;

  /// `AgentLocator.find`: asked anew for every console, so a console started
  /// again looks again.
  final Future<String?> Function() claude;

  /// The shell named in the journal when [claude] found nothing.
  final String claudeShell;

  /// The host's name for the terminal of a process, `ttys…`.
  final Future<String?> Function(int pid) terminalOf;

  /// `NativeControl.viewerWord`: the first argument of a viewer, by its pid;
  /// `agents` once `←` has made it Claude Code's list.
  final Future<String?> Function(int pid) viewerWord;

  /// `jobFolder`: the folder a job's conversation runs in.
  final Future<String?> Function(String job) folderOf;

  /// One line of the console's journal, written by the host.
  final void Function(String line) note;

  final String home;

  /// `consoleEnvironment(...)`: the viewer's whole environment.
  final Map<String, String> environment;

  /// The brightness the app is painted in now.
  final Brightness Function() brightness;

  /// `removeClaudeJob`: `claude rm <job>`, by the same `claude` and in the
  /// same environment as a viewer.
  final Future<JobRemoval> Function(String job) remove;

  /// `unloadClaudeJob`: `claude stop <job>`, the same way as [remove].
  final Future<JobUnload> Function(String job) unload;

  /// `removeCodexThread`: `codex delete --force <thread>`, in the same
  /// environment. Without it a thread is not asked about, and stays.
  final Future<JobRemoval> Function(String thread)? removeThread;

  /// What the consoles' bottom terminals start their shells with.
  final ShellRuntime shells;

  /// `ClaudeThemeKeeper.install`: the theme of Claude Code a session launched
  /// in this brightness wears, its file put in place first; null, or none at
  /// all, launches it in the user's own.
  final Future<String?> Function(Brightness brightness)? claudeTheme;

  /// `AppController.addPendingClaudeServer`: puts Saqlume's MCP server into
  /// Claude Code's list where it is still owed, so that the session launched
  /// has it; done at once everywhere else.
  final Future<void> Function()? claudeServer;

  /// Between the steps of letting a viewer go, or a bottom terminal's shell.
  final Duration patience;

  /// How often a live viewer is asked whether it went to the list; null
  /// never asks, for a world with no host to ask.
  final Duration? viewerPoll;

  final DateTime Function() clock;

  /// Where a prompt a console sends as the owner's is told at once, for its
  /// conversation's page to show it before its hook brings it: the window's
  /// [sentPrompts], which its pages read, unless a case gives its own.
  final SentPrompts sent;
}

/// One console: Claude Code's own viewer, `claude attach <job>`, on a pty of
/// its own, and the terminal that draws it.
///
/// The console is a terminal, not a reader of conversations: what it shows is
/// whatever the viewer draws, and nothing here reads it. `←` at an empty
/// prompt has `claude attach` exec Claude Code's list in its own place; the
/// console asks the host the viewer's first argument every
/// [ConsoleRuntime.viewerPoll] and says so ([leftForList]), and the
/// conductor puts a viewer on its job in its place, by the owner's word of
/// 2026-10-21. What the console shows in between is the helper's to say
/// ([follow]).
///
/// A console can launch the session it then shows: `claude --bg` first, its
/// output read for the job it started and for nothing else, then the viewer
/// on that job in the same console ([ConsoleSession.launch]).
final class ConsoleSession extends ChangeNotifier {
  ConsoleSession({required String job, required ConsoleRuntime runtime})
    : this._(runtime, job, null);

  /// A console that launches a session: `claude --bg` in [launch]'s folder,
  /// then `claude attach` on the job it says, in this same console.
  ConsoleSession.launch({
    required LaunchRequest launch,
    required ConsoleRuntime runtime,
  }) : this._(runtime, null, launch);

  ConsoleSession._(this._runtime, this._job, this.launch)
    : _showing = _job,
      _folder = launch?.folder {
    terminal = Terminal(
      platform: HostCommands.current.terminalPlatform,
      onOutput: _keyed,
      onResize: _resized,
      onTitleChange: _titled,
      onColorQuery: _colourQuery,
      onColorSchemeQuery: _colourScheme,
      // OSC 52 with `?` would have TerminalView read the owner's clipboard to
      // the program. The view installs its answer only where none is set, so
      // the one set here, before any view, refuses for good.
      onClipboardQuery: (selector) => null,
    );
  }

  final ConsoleRuntime _runtime;

  /// How long the keys wait for a paste of the window's own at most
  /// ([holdForPaste]): writing a large photo from the clipboard takes under
  /// two seconds, and past this the owner's typing would seem dead.
  static const pasteHoldLimit = Duration(seconds: 5);

  /// The job the console was opened on; for a launch, the one it learned,
  /// null until then.
  String? get job => _job;
  String? _job;

  /// What it was launched with; null for a console opened on a job.
  final LaunchRequest? launch;

  /// A launch with no job yet: nothing leads to it but the centre.
  bool get isLaunching => launch != null && _job == null;

  /// The journal's name for it: the job, else `launch <folder name>`.
  ///
  /// A folder's name and never its path: the path is the owner's home.
  String get name => _job ?? 'launch ${_lastPart(launch!.folder)}';

  /// The job it shows now: [job] at first, then what the helper says after
  /// `←`; null once it shows the list of conversations.
  String? get showing => _showing;
  String? _showing;

  /// Takes what the helper says the console shows, and reads that
  /// conversation's folder for the links.
  void follow(String? job) {
    if (_disposed || job == _showing) return;
    // The helper names no session on the viewer's terminal till Claude Code
    // has woken it: that is no list, whose viewer names itself
    // ([leftForList]), and what waits for the session stays (task 572).
    if (job == null && awaitsPrompt) return;
    _showing = job;
    if (job != null) _promptSeen = promptStands;
    _followKept(job);
    // What waits to go is for the conversation shown when it was given
    // ([type]): another one shown, or the list, drops it and says so, its
    // Enter never sent there. A launch's text, given before its job was
    // known, is for the first one shown (tasks 178 and 180; before them the
    // text and its Enter went to whatever conversation stood then).
    if (_typing != null || _entering) {
      if (_boundTo == null && job != null) {
        _bindTo(job);
      } else if (job != _boundTo) {
        _dropHold();
        _ending('another conversation shown', _giveUp);
      }
    }
    // Another conversation's prompt: a way put into the one shown before
    // is not before what goes now, and the owner's draft there is not this
    // one's.
    _ending('another conversation shown', () => _pastedGone(sent: false));
    _undrafted();
    _dropHold();
    // Another conversation's question is not this one's: it settles anew.
    _asksSettling?.cancel();
    _asksSettling = null;
    _asksHeld = false;
    _lately?.cancel();
    _lately = null;
    _askedAgain();
    // One given up on above under a question is kept again.
    _followKept(job);
    notifyListeners();
    unawaited(_readFolder());
  }

  /// Whether Claude Code's prompt stands: the viewer takes pastes and shows
  /// its input line ([showsClaudePrompt]). Its menus and questions take
  /// pastes too, and an Enter there answers them (task 346).
  bool get promptStands =>
      terminal.bracketedPasteMode && showsClaudePrompt(terminal);

  /// Whether Claude Code asks something where its input line was: the
  /// viewer takes pastes and shows no input line. A text dropped then was
  /// dropped for it, and the owner is to answer in the terminal.
  bool get asksInstead =>
      !_disposed &&
      !_leaving &&
      _state is ConsoleLive &&
      terminal.bracketedPasteMode &&
      !showsClaudePrompt(terminal);

  /// Whether Claude Code has shown a question where its input line was
  /// ([asksInstead]) for [_asksSettle] now: its question as it resumes a
  /// long conversation, a menu of its own, one no hook names (task 411).
  /// A frame drawn in two reads, or a redraw while it starts, does not
  /// count. Listeners hear when it starts and when it ends.
  bool get asking => _asksHeld && asksInstead;

  /// Whether [asksInstead] has held since the last frame without it for
  /// [_asksSettle] ([asking]).
  var _asksHeld = false;
  Timer? _asksSettling;
  static const _asksSettle = Duration(seconds: 1);

  /// Whether the session is still coming up: the console starts or its
  /// viewer runs, and the input line of the conversation shown never stood
  /// yet. A session unloaded comes up in seconds or, the Mac busy, in
  /// minutes, and may ask a question first: what is given meanwhile waits
  /// with no limit (task 572).
  bool get awaitsPrompt =>
      !_promptSeen &&
      !_disposed &&
      !_leaving &&
      !_inList &&
      (_state is ConsoleStarting || _state is ConsoleLive);

  /// Whether the input line stood since the viewer shows this conversation.
  var _promptSeen = false;

  /// What is kept to be typed in turn: the owner's prompts from History
  /// given while Claude Code asks a question where its input line was
  /// ([typeOnceAnswered]), and all that is given while the session comes up
  /// ([queues]). The first first.
  final _kept = <_KeptWord>[];

  /// The one of [_kept] being typed now, till it went or was dropped.
  _KeptWord? _keptTyped;

  /// Whether something given while the session came up has not gone yet.
  bool get holdsWaking =>
      _kept.any((word) => word.waking) || (_keptTyped?.waking ?? false);

  /// Whether something the owner sent has not gone yet: given while the
  /// session came up, or while a question stood where its input line was.
  bool get holdsUnsent => _kept.isNotEmpty || _keptTyped != null;

  /// Whether what is given now waits its turn behind what was given
  /// before, none in the place of another: the session comes up, or what
  /// was given meanwhile has not all gone yet (task 572). Once it is up and
  /// the queue is empty, [type] is as it always was.
  bool get queues => awaitsPrompt || holdsWaking;

  /// Asks every [_answeredPace] whether the next of [_kept] may go
  /// ([_answeredGo]), while there is any.
  Timer? _answering;
  static const _answeredPace = Duration(milliseconds: 250);

  /// How long after a question it was [asking] went it is still
  /// [askedLately]: a compaction the owner chose in it begins a moment
  /// later, and the window's snapshot says so only on the helper's next
  /// sweep of its sessions, five seconds apart (`sampleInterval` of the
  /// helper; codex review of task 411, rounds 1 and 2, finding 1).
  static const answeredSettle = Duration(seconds: 7);

  /// Whether a question it was [asking] went less than [answeredSettle]
  /// ago: what was kept for it waits a moment more, for the compaction
  /// chosen in it to show.
  bool get askedLately => _lately != null;
  Timer? _lately;

  /// Whether it keeps words of the owner's to type later ([_kept]):
  /// History says when they go.
  bool get holdsWords => _kept.isNotEmpty;

  /// The words it keeps, the first first: History shows them over its
  /// field, that they are not lost (the owner at the show of task 411: «его
  /// не было видно ни в Беседе, ни в строке промпта»).
  List<String> get heldWords => [for (final each in _kept) each.text];

  /// [text], the owner's prompt from History, typed and sent as [type]
  /// types it, but kept while Claude Code asks a question where its input
  /// line was ([asksInstead]): typed once the question goes, in the order
  /// given (task 411: the owner's «#411 пробу принимаю», pressed while
  /// `/model` stood, came back refused and did not go once it closed). One
  /// dropped by a question that came as it was being typed is kept too.
  /// [onDropped] is told once if it never goes: the console let go of, or
  /// another conversation shown. Once the question went it waits
  /// [answeredSettle] more, and while [holds] says so: the session's row
  /// says the owner's compaction goes, whose agent drops what is typed
  /// meanwhile (codex review of task 411, round 1, finding 1).
  ///
  /// While the session comes up it waits as all that is given then does
  /// ([queues]), and so does one [queued]: pressed while the session came
  /// up and given only now, held a few seconds first. [turn], the place of
  /// that press among the owner's (`pressTurn`), is its place in the queue.
  /// [onTakenBack] is told in the place of [onDropped] where the owner
  /// takes it back ([takeBack]).
  void typeOnceAnswered(
    String text, {
    List<String> images = const [],
    required void Function() onDropped,
    void Function()? onTakenBack,
    bool Function()? holds,
    bool queued = false,
    int? turn,
  }) {
    if (_disposed || _leaving) return onDropped();
    final word = _KeptWord(
      text: text,
      images: images,
      send: true,
      onDropped: onDropped,
      onTakenBack: onTakenBack,
      holds: holds,
      boundTo: _showing ?? _job,
      waking: queued || queues,
      turn: turn ?? pressTurn(),
    );
    // Given a moment after the question went, or while the session
    // compacts, it waits as one kept through the question does (codex
    // review of task 411, round 3, finding 1).
    if (word.waking ||
        asksInstead ||
        askedLately ||
        (holds?.call() ?? false) ||
        _kept.isNotEmpty) {
      _keep(word);
    } else {
      _typeWord(word);
    }
  }

  /// [word] in [_kept] after those pressed before it, or [first]: the one
  /// that was being typed.
  ///
  /// One to send makes the session the owner's again at once, as one typed
  /// at once does ([SentPrompts.add]): one ending is not removed with the
  /// word in it (the review of task 572, round 1, finding 9).
  void _keep(_KeptWord word, {bool first = false}) {
    final till = awaitsPrompt
        ? 'till the session is up'
        : asksInstead || !word.waking
        ? 'for the question in its place'
        : 'for its turn';
    _note('word ${wordPrint(word.text)} kept $till');
    final after = _kept.indexWhere((other) => other.turn > word.turn);
    _kept.insert(first ? 0 : (after < 0 ? _kept.length : after), word);
    if (word.boundTo case final job? when word.send) {
      ownerSends.said(sentKeyOfJob(job));
    }
    _answerLater();
    notifyListeners();
  }

  /// Asks [_answeredGo] every [_answeredPace]; not while the session comes
  /// up, maybe for minutes: its input line comes with a frame ([_drew]).
  void _answerLater() {
    if (awaitsPrompt) return;
    _answering ??= Timer.periodic(_answeredPace, (_) => _answeredGo());
  }

  /// Types [word], kept again in its place if a question that came as it
  /// was being typed dropped it.
  void _typeWord(_KeptWord word) => _type(
    word.text,
    send: word.send,
    images: word.images,
    onDropped: () {
      if (identical(_keptTyped, word)) _keptTyped = null;
      if (_takingBack) {
        (word.onTakenBack ?? word.onDropped)?.call();
      } else if (!_disposed && !_leaving && asksInstead) {
        _keep(word, first: true);
      } else {
        word.onDropped?.call();
      }
    },
    onSent: () {
      if (identical(_keptTyped, word)) _keptTyped = null;
      word.onSent?.call();
    },
  );

  /// Types the next of [_kept] once the session is up, its question went
  /// [answeredSettle] ago ([askedLately]), nothing holds it and nothing else
  /// waits to be typed; gives them all back if the input line holds words
  /// of the owner's then. What goes with Enter goes first, in turn: one only
  /// put in before it would go glued to it.
  void _answeredGo() {
    if (_kept.isEmpty || _disposed || _leaving || awaitsPrompt) {
      _answering?.cancel();
      _answering = null;
      return;
    }
    _answerLater();
    if (asksInstead || askedLately || typingWaits) return;
    final next = _kept.where((word) => word.send).firstOrNull ?? _kept.first;
    if (next.holds?.call() ?? false) return;
    // Not over the owner's own words in the input line either: glued to
    // them, they would go unfinished (codex review of task 411, round 2,
    // finding 3). Nor kept for them: the window cannot tell a line typed
    // and wiped out from one written, and would keep them for ever
    // (round 3, finding 2). They come back into History's field.
    if (hasDraft) {
      _note('words kept given back: the line holds words');
      _dropKept();
      notifyListeners();
      return;
    }
    _kept.remove(next);
    _keptTyped = next;
    _note('word ${wordPrint(next.text)} goes in its turn');
    // Typed as given: one more question meanwhile keeps it again.
    _typeWord(next);
    if (_kept.isEmpty) {
      _answering?.cancel();
      _answering = null;
    }
    notifyListeners();
  }

  /// Escape in the Conversation: all that was given while the session came
  /// up and is not in its input line yet comes back, each told by its
  /// `onTakenBack`, the last first; false with none (task 572). With
  /// [after], only what was pressed after that place among the owner's
  /// presses. Not what a session already up keeps for a question of its
  /// own.
  bool takeBack({int? after}) {
    bool taken(_KeptWord word) => after == null || word.turn > after;
    final typed = _keptTyped;
    final typing = typed != null && _typing != null && taken(typed);
    if (!holdsWaking || (!typing && !_kept.any(taken))) return false;
    _takingBack = true;
    try {
      _dropKept(taken);
      if (typing) _ending('taken back', _giveUp);
    } finally {
      _takingBack = false;
    }
    notifyListeners();
    return true;
  }

  /// Whether what is dropped now is the owner's to take back ([takeBack]).
  var _takingBack = false;

  /// Drops of [_kept] what was given for a conversation other than [job],
  /// now shown. What a launch was given before its job was known is for
  /// the first one shown.
  void _followKept(String? job) {
    if (job != null) {
      for (final word in _kept) {
        word.boundTo ??= job;
      }
    }
    _dropKept((word) => word.boundTo != job);
  }

  /// Tells each of [_kept], or those that are [which], that it never goes,
  /// the last first: each told puts its words before those put back
  /// already, and History's field gets them in the order given (codex
  /// review of task 411, round 1, finding 8).
  void _dropKept([bool Function(_KeptWord word)? which]) {
    final dropped = [
      for (final word in _kept)
        if (which?.call(word) ?? true) word,
    ];
    _kept.removeWhere(dropped.contains);
    if (_kept.isEmpty) {
      _answering?.cancel();
      _answering = null;
    }
    for (final word in dropped.reversed) {
      _note(
        'word ${wordPrint(word.text)} '
        '${_takingBack ? 'taken back' : 'given back, never typed'}',
      );
      (_takingBack ? word.onTakenBack ?? word.onDropped : word.onDropped)
          ?.call();
    }
  }

  /// The program is over: all that waits comes back, what was being typed
  /// last, as the first given.
  void _nothingGoes(String why) {
    _dropKept();
    _ending(why, _giveUp);
    // Given up on under a question, it was kept again.
    _dropKept();
  }

  /// [asking] read again after a frame or a change of what the console
  /// shows: a question in the input line's place starts [_asksSettling],
  /// one gone ends it at once.
  void _askedAgain() {
    if (_disposed) return;
    if (asksInstead) {
      if (_asksHeld || _asksSettling != null) return;
      _asksSettling = Timer(_asksSettle, () {
        _asksSettling = null;
        if (_disposed || !asksInstead) return;
        _asksHeld = true;
        _lately?.cancel();
        _lately = null;
        notifyListeners();
      });
      return;
    }
    _asksSettling?.cancel();
    _asksSettling = null;
    if (!_asksHeld) return;
    _asksHeld = false;
    _lately = Timer(answeredSettle, () {
      _lately = null;
      if (_disposed) return;
      notifyListeners();
      _answeredGo();
    });
    notifyListeners();
  }

  /// What waits to go, given before a launch knew its job, is for [job]:
  /// the one it learned or, for a text given before, the first shown.
  void _bindTo(String job) {
    for (final word in _kept) {
      word.boundTo ??= job;
    }
    if (_boundTo != null || (_typing == null && !_entering)) return;
    _boundTo = job;
    for (final told in [_told, _toldPasted]) {
      told?.moveTo(sentKeyOfJob(job));
    }
  }

  /// Folder of the shown conversation, for links (folderOf(showing ?? job));
  /// for a launch, its folder from the start.
  String? get folder => _folder;
  String? _folder;

  String? get tty => _tty;
  String? _tty;

  /// The process [tty] was opened with, while it runs.
  int? get ttyLeader => switch (_pty) {
    // A launch's pty is not its viewer's, whose tty is asked anew.
    final pty? when !pty.hasExited && pty.pid == _ttyLeader => _ttyLeader,
    _ => null,
  };
  int? _ttyLeader;

  ConsoleState get state => _state;
  ConsoleState _state = const ConsoleStarting();

  late final Terminal terminal;

  /// Every pointer input, taps and scrolls as well as drags and moves: Claude
  /// Code asks for any-event reporting and selects by itself.
  final controller = TerminalController(
    pointerInputs: const PointerInputs.all(),
  );

  DateTime? get startedAt => _startedAt;
  DateTime? _startedAt;

  bool get isLeaving => _leaving;
  var _leaving = false;

  /// «Закрыть» was pressed under the launch while it went on ([cancel]).
  bool get isCancelled => _cancelled;
  var _cancelled = false;

  /// The viewer has become Claude Code's list of conversations: the host
  /// named its first argument `agents`.
  bool get leftForList => _inList;
  var _inList = false;
  Timer? _watch;
  var _askingViewer = false;
  var _readingFolder = false;
  var _quitting = false;

  ConsolePty? _pty;
  StreamSubscription<String>? _output;
  Future<void>? _starting;
  Future<ConsoleRelease>? _releasing;
  var _titledName = '';
  var _disposed = false;

  /// Finds claude, spawns `claude attach <job>` at [columns]×[rows], asks the
  /// host its tty (five tries, 100 ms apart). A launch spawns `claude --bg`
  /// first and asks no tty of it.
  Future<void> start({required int columns, required int rows}) =>
      _starting ??= _start(columns, rows);

  Future<void> _start(int columns, int rows) async {
    // Before anything waits: a view laid out meanwhile sizes the terminal
    // over this, and a console nothing shows keeps the grid of the centre it
    // will be shown in rather than xterm2's 80×24.
    terminal.resize(columns, rows);
    final request = launch;
    if (request != null) return _launchThenAttach(request);
    return _attach(_job!);
  }

  /// `claude attach <job>`, with the [claude] a launch found, or looked for.
  Future<void> _attach(String job, {String? claude}) async {
    if (!isJobName(job)) {
      // Never a command line from a name of another shape, and never the
      // name in the journal: it came from outside.
      _runtime.note('console: no viewer for a job of the wrong shape');
      _fail(ConsoleFailure.didNotStart);
      return;
    }
    final found = claude ?? await _findClaude();
    if (found == null || _leaving || _disposed) return;
    final pty = await _goLive(
      // The terminal's size now, not the one asked for: a view may have laid
      // it out while claude was being looked for.
      spawn: () => attachSpawn(
        claude: found,
        job: job,
        home: _runtime.home,
        environment: _runtime.environment,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
      ),
      command: '$found attach $job',
      named: 'console $job',
      live: 'opened',
      onText: _drew,
    );
    if (pty == null) return;
    unawaited(pty.exited.then((_) => _ended(pty)));
    unawaited(_readFolder());
    if (_runtime.viewerPoll case final poll?) {
      // The folder is read again on the way: a conversation goes into a
      // worktree and out of it while the console shows it.
      _watch = Timer.periodic(poll, (_) {
        unawaited(_askViewer(pty));
        if (_readingFolder) return;
        _readingFolder = true;
        unawaited(_readFolder().whenComplete(() => _readingFolder = false));
      });
    }
    await _askTerminal(pty);
  }

  /// Whether the viewer on [pty] went to the list. Only `agents` says so:
  /// until its `execve`, the child of flutter_pty2 carries the app's own
  /// command line. A poll does not ask over one still waiting.
  Future<void> _askViewer(ConsolePty pty) async {
    if (_askingViewer) return;
    _askingViewer = true;
    final String? word;
    try {
      word = await _runtime.viewerWord(pty.pid);
    } finally {
      _askingViewer = false;
    }
    if (word != 'agents' || _disposed || _leaving || _inList) return;
    if (!identical(pty, _pty) || pty.hasExited) return;
    _stopWatching();
    _inList = true;
    _runtime.note('console $name: left for the list');
    notifyListeners();
  }

  void _stopWatching() {
    _watch?.cancel();
    _watch = null;
  }

  /// Spawns what [spawn] builds, its output to [onText] and [onDone], and
  /// makes the console live on it; the pty, or null when it did not start or
  /// the console was let go while it was made.
  ///
  /// The journal names it [named], and a spawn that fails by [command].
  Future<ConsolePty?> _goLive({
    required ConsoleSpawn Function() spawn,
    required String command,
    required String named,
    required String live,
    required void Function(String text) onText,
    void Function()? onDone,
  }) async {
    final ConsoleSpawn spawned;
    final ConsolePty pty;
    try {
      spawned = spawn();
      pty = await _runtime.spawn(spawned);
    } catch (error) {
      _runtime.note('console: $command did not start: ${spawnFailure(error)}');
      _runtime.note('$named: failed');
      _fail(ConsoleFailure.didNotStart);
      return null;
    }
    _pty = pty;
    // Read to the end even once nothing draws it: output nobody reads holds
    // the native session open.
    _output = pty.text.listen(_disposed ? (_) {} : onText, onDone: onDone);
    if (_leaving || _disposed) {
      // Let go while the pty was being made: what it runs goes the usual
      // way, now that there is one.
      unawaited(_releasing ??= _letGo(pty));
      return null;
    }
    // A view laid out while the pty was being made told no pty of it.
    if (terminal.viewWidth != spawned.columns ||
        terminal.viewHeight != spawned.rows) {
      pty.resize(terminal.viewWidth, terminal.viewHeight);
    }
    _startedAt = _runtime.clock();
    _state = const ConsoleLive();
    _runtime.note('$named: $live');
    notifyListeners();
    // A launch closed while its pty was made goes now, its output read on.
    if (_cancelled) unawaited(_releasing ??= _letGo(pty));
    return pty;
  }

  /// Claude Code, or null once the console has said it is not found or has
  /// been let go meanwhile.
  Future<String?> _findClaude() async {
    final claude = await _runtime.claude();
    if (_leaving || _disposed) return null;
    if (claude == null) {
      _runtime.note(
        'console: no claude in ~/.local/bin or in ${_runtime.claudeShell}',
      );
      _fail(ConsoleFailure.noClaude);
    }
    return claude;
  }

  /// `claude --bg` in [request]'s folder, then the viewer on the job it says.
  ///
  /// Its output goes to the terminal and to a [LaunchReader], and nowhere
  /// else. The launch is over at its exit and the end of its output, but no
  /// later than [ConsoleRuntime.patience] after the exit: the service it
  /// starts may hold the pty open, and then the output never ends.
  Future<void> _launchThenAttach(LaunchRequest request) async {
    final claude = await _findClaude();
    if (claude == null) return;
    if (_cancelled) return _closedLaunch(null);
    final theme = await _runtime.claudeTheme?.call(_runtime.brightness());
    if (_leaving || _disposed) return;
    if (_cancelled) return _closedLaunch(null);
    if (saqlumeRunBinKnown() case final known?) {
      await known;
      if (_leaving || _disposed) return;
      if (_cancelled) return _closedLaunch(null);
    }
    if (_runtime.claudeServer case final add?) {
      await add();
      if (_leaving || _disposed) return;
      if (_cancelled) return _closedLaunch(null);
    }
    final reader = LaunchReader();
    final outputEnded = Completer<void>();
    final pty = await _goLive(
      // A folder or a storage that is not a path throws as the spawn is
      // built, and a folder gone from the disk throws in the spawn: either
      // way, nothing runs.
      spawn: () => launchSpawn(
        claude: claude,
        request: request,
        environment: _runtime.environment,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
        theme: theme,
        // Asked at every launch: the helper lays it out as it starts, and
        // that may come after the window.
        runBin: saqlumeRunBin(_runtime.home),
      ),
      command: '$claude --bg',
      named: name,
      live: 'started',
      onText: (text) {
        terminal.write(text);
        reader.add(text);
      },
      onDone: outputEnded.complete,
    );
    if (pty == null) return;
    await pty.exited;
    await outputEnded.future.timeout(_runtime.patience, onTimeout: () {});
    if (_leaving || _disposed) return;
    // What it says from now on is nobody's: the reader has had its chance.
    unawaited(_output?.cancel());
    _output = null;
    _pty = null;
    final job = reader.job;
    if (_cancelled) return _closedLaunch(job);
    if (pty.exitCode == 0 && job != null) {
      _runtime.note('$name: backgrounded $job');
      // The viewer starts on a terminal as new: RIS takes the screens, the
      // selection, the modes and kitty's flags. Its ESC ends any sequence
      // the launch left half-written, so it lands even then.
      terminal.write('\x1bc');
      _job = job;
      _showing = job;
      _bindTo(job);
      notifyListeners();
      await _attach(job, claude: claude);
      return;
    }
    _runtime.note('$name: ${_launchFailure(pty)}');
    _state = ConsoleLaunchFailed(code: pty.exitCode, signal: pty.exitSignal);
    _nothingGoes('the launch failed');
    notifyListeners();
  }

  /// «Закрыть» under a launch that goes on: `claude --bg` is hung up and,
  /// after [ConsoleRuntime.patience], killed, as at [release], but its
  /// output is read to its end. A job it says it started all the same is
  /// the launch's [job], with no viewer on it: the window marks it
  /// Saqlume's and places it, and it is never left foreign (task 289). The
  /// console ends [ConsoleClosed] either way.
  ///
  /// Nothing for a viewer, a launch that knows its job, or one let go.
  void cancel() {
    if (!isLaunching || _cancelled || _leaving || _disposed) return;
    _cancelled = true;
    _runtime.note('$name: closed');
    // Still looking for claude or making the pty: the launch goes the
    // moment there is one.
    if (_pty case final pty?) unawaited(_releasing ??= _letGo(pty));
    notifyListeners();
  }

  void _closedLaunch(String? job) {
    if (job == null) {
      _runtime.note('$name: closed with no job');
    } else {
      _runtime.note('$name: closed, backgrounded $job');
      _job = job;
    }
    _state = const ConsoleClosed();
    _nothingGoes('the launch closed');
    notifyListeners();
  }

  static String _launchFailure(ConsolePty pty) =>
      switch ((pty.exitCode, pty.exitSignal)) {
        (0, _) => 'failed no job',
        (final int code, _) => 'failed code $code',
        (_, final int signal) => 'failed signal $signal',
        _ => 'failed',
      };

  void _fail(ConsoleFailure why) {
    // Disposed while claude was looked for or the pty made: there is nobody
    // left to tell.
    if (_disposed) return;
    _state = ConsoleFailed(why);
    _nothingGoes('nothing started');
    notifyListeners();
  }

  /// The host names the pty's terminal by its pid. The child becomes the
  /// leader of its session before `execve`, but Dart has the pid sooner, so
  /// the host is asked a few times.
  Future<void> _askTerminal(ConsolePty pty) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (pty.hasExited || _disposed) return;
      final tty = await _runtime.terminalOf(pty.pid);
      if (_disposed) return;
      if (tty != null) {
        _tty = tty;
        _ttyLeader = pty.pid;
        notifyListeners();
        return;
      }
    }
  }

  /// The folder is read for the conversation shown when it was asked, and an
  /// answer that comes after the console moved on is dropped. The job a
  /// launch started keeps the launch's folder until its state says one.
  Future<void> _readFolder() async {
    final asked = _showing ?? _job;
    if (asked == null) return;
    final folder =
        await _runtime.folderOf(asked) ??
        (asked == _job ? launch?.folder : null);
    if (_disposed || asked != (_showing ?? _job) || folder == _folder) return;
    _folder = folder;
    notifyListeners();
  }

  void _ended(ConsolePty pty) {
    _stopWatching();
    if (_disposed || _leaving) return;
    // Nothing written now reaches the session: what waits never goes.
    final code = pty.exitCode;
    if (code != null && code != 0) {
      _runtime.note('console $name: failed code $code');
      _state = ConsoleAttachFailed(code);
    } else {
      _state = const ConsoleClosed();
    }
    _nothingGoes('the viewer ended');
    notifyListeners();
  }

  /// Ctrl+Z in the current keyboard mode (`CSI 122;5u` under kitty, 0x1a
  /// otherwise), after [ConsoleRuntime.patience] SIGHUP, after another SIGKILL;
  /// when [quitting], returns right after SIGHUP and sends no SIGKILL.
  ///
  /// Asked again, it is the same letting go: a viewer gets one Ctrl+Z. Asked
  /// again when [quitting], a letting go under way stops at its SIGHUP too.
  ///
  /// A launch with no job is sent no Ctrl+Z: `claude --bg` is not a viewer,
  /// and it starts at the hang-up. So does a viewer [leftForList]: what
  /// Ctrl+Z does to the list was never measured.
  Future<ConsoleRelease> release({bool quitting = false}) {
    if (isLaunching && !_leaving) _runtime.note('$name: let go');
    _leaving = true;
    _stopWatching();
    // A viewer let go of is pasted into never: a text still waiting says it
    // was dropped, where the owner's word of the tracker went unheard with
    // no word of it (tool/delivery_model, world console).
    _dropKept();
    _ending('console let go', () {
      _giveUp();
      _pastedGone(sent: false);
    });
    if (quitting) _quitting = true;
    final pty = _pty;
    // Still looking for claude or making the pty: start() lets the viewer go
    // the moment there is one.
    if (pty == null) return Future.value(ConsoleRelease.alreadyGone);
    return _releasing ??= _letGo(pty);
  }

  Future<ConsoleRelease> _letGo(ConsolePty pty) async {
    if (pty.hasExited) return ConsoleRelease.alreadyGone;
    if (!isLaunching && !_inList) {
      // As the keyboard is now: under kitty's flags Claude Code reads keys as
      // CSI u, and a bare 0x1a may not reach it as Ctrl+Z.
      pty.write(terminal.kittyKeyboardMode != 0 ? '\x1b[122;5u' : '\x1a');
      if (await _endsWithin(pty)) {
        return _released(ConsoleRelease.ctrlZ, 'ctrl-z');
      }
    }
    _signal(pty, ConsoleSignal.hangUp);
    // At quit nobody waits for the last step: once the app is gone, the
    // kernel closes the pty's master and ends what is left.
    if (_quitting) return _released(ConsoleRelease.hangUp, 'hang-up');
    if (await _endsWithin(pty) || _quitting) {
      return _released(ConsoleRelease.hangUp, 'hang-up');
    }
    _signal(pty, ConsoleSignal.kill);
    return _released(ConsoleRelease.kill, 'kill');
  }

  /// Never by the pid of a viewer that has exited: the number may be another
  /// process's by now.
  void _signal(ConsolePty pty, ConsoleSignal signal) {
    if (pty.hasExited) return;
    pty.signal(signal);
  }

  Future<bool> _endsWithin(ConsolePty pty) {
    if (pty.hasExited) return Future.value(true);
    return pty.exited
        .then((_) => true)
        .timeout(_runtime.patience, onTimeout: () => false);
  }

  ConsoleRelease _released(ConsoleRelease step, String how) {
    _runtime.note('console ${_tty ?? name}: released by $how');
    return step;
  }

  void _send(String data) => _pty?.write(data);

  /// What the terminal sends: the window's pastes ([_pasting]), the
  /// owner's keys and pastes, and the terminal's own answers and pointer
  /// reports ([isTerminalReport]). The owner's Enter sends the prompt's line
  /// ([_lineSent]), Ctrl+C clears it ([_lineCleared]), and any other key or
  /// paste edits it ([_lineEdited]): the bytes say a key, not what it did
  /// there (the fourth and fifth reviews of 2026-12-06).
  ///
  /// An Enter while no prompt stands (a question, a menu, the list of
  /// conversations) answers what stands there and sends no line. A press of
  /// the owner's pointer may pick another conversation before the helper
  /// says so ([follow] comes with its next snapshot): a text given `alone`
  /// is dropped then, as on a key (the first review of tasks 178 and 180).
  /// What went to the program while a paste of the window's own was in
  /// flight, in order, each paste in its place ([holdForPaste]).
  final _held = Queue<_HeldOutput>();

  /// Whether [_held] is being let go: what it runs goes straight on.
  var _lettingGo = false;

  /// Holds what goes to the program from now on until the call returned,
  /// which puts `paste` in its place, before the keys pressed meanwhile:
  /// Command-V that writes the clipboard's picture to a file first, and an
  /// Enter pressed at once would send the words without it (codex's review
  /// of task 401, finding 2). Past [pasteHoldLimit] the keys go on without
  /// the paste, which then goes as it comes.
  void Function(void Function()? paste) holdForPaste() {
    final place = _HeldOutput();
    _held.add(place);
    final limit = Timer(pasteHoldLimit, () {
      if (place.done) return;
      place.done = true;
      _letHeldGo();
    });
    return (paste) {
      limit.cancel();
      if (place.done) {
        // Let go without it already: it goes now, as it came, but not in
        // before the window's Enter.
        if (paste == null || _disposed) return;
        if (_awaitsEnter) _holdForEnter();
        if (_untilEnter == null) return _letGoWith(paste);
        _held.add(
          _HeldOutput()
            ..run = paste
            ..done = true,
        );
        return;
      }
      place
        ..run = paste
        ..done = true;
      _letHeldGo();
    };
  }

  /// [_held] let go from its head as far as a paste still in flight; none
  /// of it before the window's Enter, when that is due ([_untilEnter]).
  void _letHeldGo() {
    if (_held.isNotEmpty && _held.first.done && _awaitsEnter) _holdForEnter();
    while (_held.isNotEmpty && _held.first.done && !_disposed) {
      final next = _held.removeFirst();
      if (next.run case final run?) _letGoWith(run);
    }
  }

  void _letGoWith(void Function() run) {
    final was = _lettingGo;
    _lettingGo = true;
    try {
      run();
    } finally {
      _lettingGo = was;
    }
  }

  /// Whether the owner typed or pasted anything into the viewer since the
  /// job was known: a launch that did not hear a key of theirs goes on to
  /// its Conversation (task 565). A click and the wheel are none.
  bool get ownerTyped => _ownerTyped;
  var _ownerTyped = false;

  /// Says the owner had words put into the line, to finish there: they are
  /// their own, and the console stays with them as with typed ones.
  void ownerPut() => _ownerTyped = true;

  void _keyed(String data) {
    if (!_pasting && _job != null && !isTerminalReport(data)) {
      _ownerTyped = true;
    }
    if (_startsHold(data)) _holdForEnter();
    // The terminal's own answers and the window's text wait for no key; a
    // key into what stands where the prompt was goes there at once.
    if (_held.isNotEmpty &&
        !_lettingGo &&
        !_pasting &&
        (_untilEnter == null
            ? !isTerminalReport(data)
            : _promptAbout &&
                  (!isTerminalReport(data) || isPointerReport(data)))) {
      _held.add(
        _HeldOutput(key: data)
          ..run = (() => _keyed(data))
          ..done = true,
      );
      return;
    }
    if (_pasting) {
    } else if (isTerminalReport(data)) {
      if (!holdsPointerPress(data)) {
      } else if (_promptAbout) {
        _ending("the owner's press in the viewer", _aloneLetGo);
      } else {
        _ending("the owner's press outside the prompt", _ownerTookOver);
      }
    } else if (!_promptAbout) {
      // The list of conversations or a dialog: no line is edited, and the
      // owner may be picking another conversation or answering for it.
      _ending("the owner's key outside the prompt", _ownerTookOver);
      // But for a paste: over a tool's permission Claude Code opens its
      // input line with it.
      if (terminal.bracketedPasteMode && data.startsWith('\x1b[200~')) {
        _drafted();
      }
    } else if (data == '\r') {
      _ending("the owner's Enter", _lineSent);
    } else if (isCtrlC(data)) {
      _ending('the line cleared', _lineCleared);
    } else {
      _ending("the owner's key in the line", () => _lineEdited(data));
    }
    _send(data);
  }

  /// The place in [_held] of the window's Enter: from the first key or press
  /// of the owner's after the window's paste until that Enter went, they
  /// wait and go right after it. Else the window's words and the owner's
  /// stood in the line together, neither sent (task 475). Claude Code
  /// 2.1.358 sends the words alone and keeps the keys, however close they
  /// come after the Enter. Null while nothing waits.
  _HeldOutput? _untilEnter;

  /// First in [_held], before a paste of the owner's still in flight: all
  /// that is there is theirs.
  void _holdForEnter() => _held.addFirst(_untilEnter = _HeldOutput());

  /// Whether [data] is the first of the owner's to wait for the window's
  /// Enter ([_untilEnter]). Their Enter sends the line and Ctrl+C clears it
  /// at once; what stands where the prompt was is answered at once too.
  bool _startsHold(String data) =>
      _awaitsEnter &&
      (isTerminalReport(data)
          ? holdsPointerPress(data)
          : data != '\r' && !isCtrlC(data));

  /// Whether the window's words stand in the line, its Enter still to come,
  /// and nothing of the owner's waits for it yet: a text pasted, or one a
  /// second overtook and goes under the Enter of ([_pasted]).
  bool get _awaitsEnter =>
      _untilEnter == null &&
      (_entering || (_typing != null && _sending && _pastedSent != null)) &&
      !_lettingGo &&
      !_pasting &&
      _promptAbout;

  /// The window's Enter went or never will: the owner's keys that waited for
  /// it ([_untilEnter]) go into the prompt, as soon as it stands.
  void _holdOver() {
    final place = _untilEnter;
    if (place == null || _entering || _typing != null || !promptStands) return;
    _untilEnter = null;
    place.done = true;
    _letHeldGo();
  }

  /// The window's words stay in the line, given up on: the owner's Enter
  /// pressed while theirs waited is not pressed, or it would send those
  /// words, told as dropped already. The owner's keys stay in the line.
  void _dropHeldEnters() => _held.removeWhere((held) => held.key == '\r');

  /// The keys that waited for the window's Enter go nowhere: they were for
  /// a conversation no longer shown.
  void _dropHold() {
    final place = _untilEnter;
    if (place == null) return;
    _untilEnter = null;
    place.done = true;
    while (_held.isNotEmpty && _held.first.done) {
      _held.removeFirst();
    }
  }

  /// The owner went about the viewer outside its prompt — the list of
  /// conversations or a dialog: every text that waits goes no further,
  /// what of it was pasted left in the line. The window gives way to the
  /// owner rather than guess which conversation it shows next: it learns
  /// that only from the helper's snapshot, seconds later (the third review
  /// of tasks 178 and 180).
  void _ownerTookOver() {
    if (_typing != null || _entering) {
      if (_entering) _drafted();
      _giveUp();
    } else if (_pastedSent != null || _pastedDropped != null) {
      _drafted();
      _pastedDone(sent: false);
    }
  }

  /// The owner pressed the pointer in the viewer, or the prompt went: a
  /// text given `alone` that waits goes no further, what of it was pasted
  /// left in the line.
  void _aloneLetGo() {
    if (!_aloneWaits) return;
    if (_pastedAlone) {
      _drafted();
      _pastedDone(sent: false);
    }
    if (_alone && (_typing != null || _entering)) {
      if (_entering) _drafted();
      _giveUp();
    }
  }

  /// Whether a text given `alone` waits for its paste or Enter, or was
  /// pasted and waits for another's Enter ([_aloneLetGo]).
  bool get _aloneWaits =>
      _pastedAlone || (_alone && (_typing != null || _entering));

  /// Whether the window is pasting its own text ([_typeNow]).
  var _pasting = false;

  /// The owner sent the prompt's line. What the window pasted there went
  /// with it: one waiting for the window's Enter stays told as sent, its
  /// Enter not sent after it, and a way put in before a text waiting is
  /// told the book as sent on its own, the text waiting alone.
  void _lineSent() {
    if ((_hasDraft, _showing ?? _job) case (true, final job?)) {
      ownerSends.said(sentKeyOfJob(job));
    }
    // The text waiting for the window's Enter went with the owner's: sent.
    final sent = _entering ? _onSent : null;
    if (_entering) _dropTyping();
    _toldPasted = null;
    if ((_told, _typing) case (final told?, final typing?)) {
      if (_pasted.isNotEmpty) {
        _sentOf(_pasted, send: true, images: _pastedImages);
      }
      told.retell(typing);
    }
    _pastedGone(sent: true);
    _undrafted();
    sent?.call();
  }

  /// The owner cleared the prompt's line: what the window pasted there is
  /// sent by none, its Enter to an empty prompt not sent either.
  void _lineCleared() {
    _toldPasted?.unsend();
    // The text waiting for its Enter is cleared with the line: dropped.
    if (_entering) _giveUp();
    _toldPasted = null;
    if ((_told, _typing) case (final told?, final typing?)) {
      told.retell(typing);
    }
    _pastedGone(sent: false);
    _undrafted();
  }

  /// The owner edited the prompt's line: the window no longer knows its
  /// words. It still goes under the window's next Enter, as one prompt with
  /// what goes then, told the book as that alone. A text given [type]
  /// `alone` is not glued to the owner's draft: it is dropped and says so,
  /// what of it was pasted left in the owner's line (task 180).
  void _lineEdited(String data) {
    if (onlyErases(data)) {
      _hasDraft = true;
      _erasedLast = true;
    } else {
      _drafted();
    }
    // A key begins the wait anew: the screen may not show it yet.
    _erasedNoMore();
    _erasedAgain();
    // Pasted, then overtaken by a text not alone: its words are no longer
    // the ones it pasted, and it does not go glued to the owner's.
    if (_pastedAlone) _pastedDone(sent: false);
    if (_alone && _typing != null) {
      _giveUp();
      _pastedGone(sent: false);
      return;
    }
    _pasted = '';
    _pastedImages = 0;
    if ((_told, _typing) case (final told?, final typing?)) {
      told.retell(typing);
    }
  }

  /// Whether Claude Code's prompt holds words, as far as the window saw what
  /// went into it: a key of the owner's other than Enter and Ctrl+C
  /// ([_lineEdited]), Backspace among them, the window's own paste with no
  /// Enter, and a text whose Enter never went. Enter, the owner's or the
  /// window's, Ctrl+C, another conversation shown and the words erased to the
  /// last ([_erasedAgain]) clear it. A doubt counts as words: the owner's
  /// word of the tracker then goes as a note rather than glued to the
  /// owner's draft (task 180).
  bool get hasDraft => _hasDraft || _untilEnter != null;
  var _hasDraft = false;

  /// Words went into the prompt's line that no Enter sent, or may have.
  void _drafted() {
    _hasDraft = true;
    _unseen = true;
    _erasedLast = false;
    _erasedNoMore();
  }

  void _undrafted() {
    _hasDraft = false;
    _unseen = false;
    _erasedLast = false;
    _erasedNoMore();
  }

  /// Whether something went into the line since the viewer last showed words
  /// in it: an empty line on the screen is then only a line not drawn yet.
  var _unseen = false;

  /// Whether the last that went into the line was the owner's Backspace or
  /// its like ([onlyErases]).
  var _erasedLast = false;

  /// The line has stood empty since the owner's last key, for less than
  /// [_erasedSettles] yet; [_unseenSettles] where the words were never on
  /// the screen, typed and erased before Claude Code drew them.
  Timer? _erased;
  static const _erasedSettles = Duration(seconds: 1);
  static const _unseenSettles = Duration(seconds: 5);

  void _erasedNoMore() {
    _erased?.cancel();
    _erased = null;
  }

  /// Watches a draft for its end by Backspace, asked at each frame and each
  /// key: the words were on the screen, and the line has stood empty there
  /// ([showsEmptyClaudePrompt]) for [_erasedSettles] with no key pressed.
  /// The owner's draft is over then as by Ctrl+C (task 473). Words never
  /// seen are waited for longer, and only after a key that erases.
  ///
  /// Only a frame [drawn] says the words were seen: at a key the screen is
  /// still as it was before it.
  void _erasedAgain({bool drawn = false}) {
    if (!_hasDraft) return;
    final stands = promptStands;
    final empty = stands && showsEmptyClaudePrompt(terminal);
    if (drawn && stands && !empty) _unseen = false;
    if (!empty || (_unseen && !_erasedLast) || _entering || _typing != null) {
      _erasedNoMore();
      return;
    }
    _erased ??= Timer(_unseen ? _unseenSettles : _erasedSettles, () {
      _erased = null;
      if (!_disposed) _ending('the line erased', _lineCleared);
    });
  }

  /// Text waiting for the viewer: see [type].
  String? _typing;

  /// What [type] was told to call if [_typing] never goes, and once it
  /// went as a message.
  void Function()? _onDropped;
  void Function()? _onSent;

  /// Whether [_typing] was given `alone` ([type]).
  var _alone = false;

  /// The conversation [_typing] was given for: the one shown then ([type]);
  /// null for a launch's, given before its job was known.
  String? _boundTo;

  /// What [_typing] sends, as told [ConsoleRuntime.sent], and how to take
  /// it back; once pasted, what waits for its Enter ([_entering]).
  _Told? _told;
  _Told? _toldPasted;

  /// What the window pasted and is still in the prompt, no Enter sent
  /// since: a text whose Enter a later one took the place of, and a way to
  /// go on put in without one. The text in [_typing] goes after it, under
  /// one Enter, whatever takes [_typing]'s place. The window's Enter, any
  /// key of the owner's ([_keyed]) and another conversation shown
  /// ([follow]) let it go.
  String _pasted = '';

  /// How many pictures went before [_pasted]'s words: the record of the
  /// page counts them with what goes under the same Enter (task 282).
  var _pastedImages = 0;

  /// The pictures [_typing] goes after, by the paths of their copies: one
  /// paste of them all, then the words (task 282).
  List<String> _images = const [];

  /// What [type] was told to call for texts pasted and waiting for an
  /// Enter that [_pasted] carries: they go or are dropped with it.
  void Function()? _pastedDropped;
  void Function()? _pastedSent;

  /// Whether a text [_pastedDropped] and [_pastedSent] speak for was given
  /// `alone`.
  var _pastedAlone = false;

  /// [_pasted] is gone from the prompt: [sent] with an Enter, or not.
  void _pastedGone({required bool sent}) {
    _pasted = '';
    _pastedImages = 0;
    _pastedDone(sent: sent);
  }

  /// The texts [_pasted] carries are told whether they went: [sent] with
  /// an Enter, or not. What they put in may stay in the prompt.
  void _pastedDone({required bool sent}) {
    _pastedAlone = false;
    final (dropped, went) = (_pastedDropped, _pastedSent);
    _pastedDropped = null;
    _pastedSent = null;
    (sent ? went : dropped)?.call();
  }

  Timer? _quiet;
  Timer? _givingUp;
  Timer? _busy;

  /// When the viewer first drew Claude Code's prompt, since it last drew
  /// without one: see [type]. A frame that came in two reads, the prompt
  /// gone for less than [_promptFlicker], does not count as without.
  DateTime? _promptSince;

  /// When the viewer drew the prompt gone, bracketed paste still on; null
  /// while it stands.
  DateTime? _promptLost;

  /// Whether the prompt stands, or is gone for no longer than between two
  /// reads of one frame.
  bool get _promptAbout =>
      promptStands ||
      (terminal.bracketedPasteMode && _promptSince != null && !_lostLong);

  /// Whether the prompt has been gone for longer than [_promptFlicker].
  bool get _lostLong => switch (_promptLost) {
    final lost? => _runtime.clock().isAfter(lost.add(_promptFlicker)),
    null => false,
  };

  /// Whether Claude Code's prompt has been up for [_promptSettles].
  bool get _promptUp => switch (_promptSince) {
    final since? => !_runtime.clock().isBefore(since.add(_promptSettles)),
    null => false,
  };

  /// Whether Enter follows [_typing] ([type]'s `send`), and whether it is
  /// waiting for the viewer to draw what was pasted.
  bool _sending = false;
  bool _entering = false;

  /// Pastes [text] into the session with no Enter: the owner reads it there
  /// and sends it, by the choice of 2026-10-20 (the card's
  /// `/rename`). With [send], Enter follows once the viewer has drawn the
  /// paste and gone quiet again: a task sent from the tracker, by the owner's
  /// word of 2026-10-30, «вставить и отправить».
  ///
  /// Not while the viewer is still drawing: `claude attach` takes input only
  /// once Claude Code's prompt is up, and what reached it before was lost.
  /// The prompt is up once the viewer asks for bracketed paste and shows its
  /// input line ([promptStands]); the text goes [_typingQuiet] after the last
  /// thing the viewer drew. One that shows none within [_typingPatience], or
  /// a question of Claude Code's in its place, is given nothing
  /// ([asksInstead]). A second text takes the place
  /// of one still waiting; with [after] it joins one waiting to be put in
  /// without Enter, as the session's suggestions gather: «чтобы можно было
  /// за раз выбрать несколько вариантов» (the owner's TODO.md, 2026-11-13).
  ///
  /// A prompt up for [_promptSettles] already is not waited on for longer
  /// than [_typingBusy], for the paste and for its Enter; one that settles
  /// later, for no longer than [_typingBusy] after the first thing the
  /// viewer draws once it has: a `/rename` given before the prompt settled
  /// was lost under the spinner, by the owner's task 90. And a working
  /// agent's spinner never goes quiet: the task sent then was given up on while
  /// its row said it went, by the owner's word of 2026-11-06: «во время
  /// твоей работы я нажал на кнопку "В консоль сессии" для предыдущего
  /// промпта. ряд в ToDo стал зелёным, но задача в консоль не перенеслась».
  /// The prompt takes it during the turn and keeps it for after, as it keeps
  /// what the owner types.
  ///
  /// Exactly one of [onDropped] and [onSent] is called, once. [onSent]
  /// when [text] went as a message: the window's Enter after it, or the
  /// owner's Enter sending the line with it; without [send], once it is
  /// pasted. [onDropped] when it never goes: given up on before the paste
  /// or before its Enter, its place taken by a second text, the line
  /// cleared by Ctrl+C before its Enter, another conversation shown
  /// ([follow]: a text is for the conversation shown when it was given), or
  /// the console let go of ([release], [dispose]). A text pasted and
  /// waiting for its Enter that a second one joins goes or stays with it.
  ///
  /// [alone]: not to go glued to the owner's words. The owner typing into
  /// the line while it waits drops it ([hasDraft]), what of it was pasted
  /// left in the line for the owner (tasks 178 and 180).
  ///
  /// With [send], what it will send — [text], after what it joined — is
  /// told [ConsoleRuntime.sent] at once, and taken back if it is dropped:
  /// its conversation's page shows it before the hook brings it (the
  /// owner's task 99).
  ///
  /// While the session comes up none of [_typingPatience], and none in the
  /// place of another: it waits its turn for the input line ([queues]), and
  /// for [holds] to let it go, as [typeOnceAnswered]'s; ways gathered with
  /// [after] still join each other. [turn] is the place of its press among
  /// the owner's (`pressTurn`), now with none. Told the book only as it is typed:
  /// History shows what waits by [heldWords]. Not one given [alone], whose
  /// sender keeps it itself.
  void type(
    String text, {
    bool send = false,
    bool after = false,
    bool alone = false,
    List<String> images = const [],
    void Function()? onDropped,
    void Function()? onSent,
    void Function()? onTakenBack,
    bool Function()? holds,
    int? turn,
  }) {
    if (alone || _disposed || _leaving || !queues) {
      return _type(
        text,
        send: send,
        after: after,
        alone: alone,
        images: images,
        onDropped: onDropped,
        onSent: onSent,
      );
    }
    final word = _KeptWord(
      text: text,
      images: images,
      send: send,
      gathers: after && !send,
      onDropped: onDropped,
      onSent: onSent,
      onTakenBack: onTakenBack,
      holds: holds,
      boundTo: _showing ?? _job,
      waking: true,
      turn: turn ?? pressTurn(),
    );
    final gathered = after
        ? _kept.where((word) => word.gathers).lastOrNull
        : null;
    if (gathered == null) return _keep(word);
    _kept.remove(gathered);
    _keep(gathered.joinedBy(word));
  }

  /// [type] with no turn to wait for.
  void _type(
    String text, {
    bool send = false,
    bool after = false,
    bool alone = false,
    List<String> images = const [],
    void Function()? onDropped,
    void Function()? onSent,
  }) {
    // What becomes of it, in the journal, by its print and never its words
    // (task 205): the window wrote nothing of what it typed, and a word
    // lost could not be followed.
    final mark = wordPrint(text);
    _note(
      'word $mark given'
      '${send ? ', to send' : ''}${after ? ', after' : ''}'
      '${alone ? ', alone' : ''}'
      '${images.isEmpty ? '' : ', ${images.length} pictures'}',
    );
    void whenDropped() {
      _note('word $mark dropped: ${_why ?? 'no reason told'}');
      onDropped?.call();
    }

    void whenSent() {
      _note('word $mark sent: ${_why ?? 'no reason told'}');
      onSent?.call();
    }

    if (_disposed) return _ending('console let go', whenDropped);
    // A text pasted and waiting for its Enter goes under the Enter of what
    // comes after it ([_pasted]), or never: it is told so with it.
    if (_entering) {
      _pastedDropped = _both(_pastedDropped, _onDropped);
      _pastedSent = _both(_pastedSent, _onSent);
      _pastedAlone = _pastedAlone || _alone;
      _onDropped = null;
      _onSent = null;
      // Its words stand in the prompt until an Enter takes them.
      _drafted();
    }
    final joins = _typing != null && after && !_sending;
    // A text joined goes or stays with this one; any other waiting is
    // replaced, and dropped.
    final keeps = joins;
    final replaced = keeps ? null : _onDropped;
    final typing = _typing = switch (_typing) {
      final waiting? when joins => '$waiting$text',
      _ => text,
    };
    // A text pasted and waiting for its Enter is not sent alone: the Enter
    // it waited for goes after this one too, or never.
    if (_entering) {
      _pasted = _toldPasted?.text ?? '';
      _pastedImages = _toldPasted?.images ?? 0;
      _toldPasted?.unsend();
      _toldPasted = null;
    }
    _images = joins ? [..._images, ...images] : images;
    final told = _told = _sentOf(
      '$_pasted$typing',
      send: send,
      images: _pastedImages + _images.length,
      pictures: _images,
    );
    final dropped = switch (told) {
      final told? => () {
        told.unsend();
        whenDropped();
      },
      null => whenDropped,
    };
    // A text joined to the one waiting goes or stays with it.
    _onDropped = _both(keeps ? _onDropped : null, dropped);
    _onSent = _both(keeps ? _onSent : null, whenSent);
    _alone = (keeps && _alone) || alone;
    _boundTo = _showing ?? _job;
    _sending = send;
    _entering = false;
    _givingUp?.cancel();
    _givingUp = Timer(
      _typingPatience,
      () => _ending(
        'no prompt to paste into in ${_typingPatience.inSeconds} s$_askedNote',
        _giveUp,
      ),
    );
    _quietAgain();
    _busyAgain();
    if (replaced != null) _ending('another word took its place', replaced);
  }

  /// What the journal says ended the words that end now, sent or dropped
  /// ([type]): set around the step that ends them ([_ending]).
  String? _why;

  /// Runs [step] with [why] as what ends the words it ends.
  void _ending(String why, void Function() step) {
    final was = _why;
    _why = why;
    try {
      step();
    } finally {
      _why = was;
    }
  }

  /// What the journal adds of a text given up on under a question.
  String get _askedNote => asksInstead ? ', a question in its place' : '';

  /// One line of the console's journal about it.
  void _note(String what) => _runtime.note('console $name: $what');

  /// [a] then [b], either of them missing.
  static void Function()? _both(void Function()? a, void Function()? b) =>
      a == null || b == null
      ? a ?? b
      : () {
          a();
          b();
        };

  /// [typing] told [ConsoleRuntime.sent] as sent to the job shown; null
  /// when it is not sent, there is no job, or the book does not show it.
  _Told? _sentOf(
    String typing, {
    required bool send,
    int images = 0,
    List<String> pictures = const [],
  }) {
    final book = _runtime.sent;
    final job = _showing ?? _job;
    if (!send || job == null) return null;
    final key = sentKeyOfJob(job);
    final sent = book.add(
      key,
      withImageLabels(typing, images),
      images: images,
      pictures: pictures,
    );
    return sent == null
        ? null
        : _Told(book, typing, key, sent, images, pictures);
  }

  /// Whether a text given to [type] still waits for the viewer: a second
  /// one would take its place.
  bool get typingWaits => _typing != null || _entering;

  /// Whether a text given to [type] to send has not gone yet: one put in
  /// after it would take its place, or leave it without its Enter.
  bool get sendWaits => _entering || (_typing != null && _sending);

  /// Whether a text given to [type] is not pasted yet. Its Enter may still
  /// wait once it is pasted ([typingWaits]), and its `onDropped` or
  /// `onSent` come then.
  bool get pasteWaits => _typing != null;

  /// Whether the console was let go of ([dispose]): a text still waiting
  /// then was dropped, its `onDropped` called, and is never pasted.
  bool get isDisposed => _disposed;

  static const _typingQuiet = Duration(milliseconds: 250);
  static const _typingPatience = Duration(seconds: 10);
  static const _typingBusy = Duration(milliseconds: 500);
  static const _promptSettles = Duration(seconds: 1);

  /// How long the prompt may be gone before a word `alone` that waits for
  /// it is let go of: Claude Code redraws it off and on in one breath, and
  /// the bytes may come in two reads ([_promptWent]).
  static const _promptFlicker = Duration(milliseconds: 250);
  Timer? _promptGone;

  /// The prompt stayed gone: a dialog or the list stands where it was, and
  /// a word alone is not kept waiting for it, its note goes now (task 178).
  void _promptWent() {
    _promptGone = null;
    if (!_disposed && !promptStands) {
      _ending('the prompt gone for a dialog or the list', _aloneLetGo);
    }
  }

  void _drew(String text) {
    terminal.write(text);
    if (!terminal.bracketedPasteMode) {
      _promptSince = null;
      _promptLost = null;
      if (_aloneWaits) _promptGone ??= Timer(_promptFlicker, _promptWent);
    } else if (promptStands) {
      if (_lostLong) _promptSince = null;
      _promptSince ??= _runtime.clock();
      _promptLost = null;
      _promptGone?.cancel();
      _promptGone = null;
    } else if (_promptSince != null) {
      // Gone for a question, or for the rest of a frame. Before the prompt
      // was first drawn it is only not up yet, and a word waits for it.
      _promptLost ??= _runtime.clock();
      if (_aloneWaits) _promptGone ??= Timer(_promptFlicker, _promptWent);
    }
    if (!_promptSeen && promptStands) {
      _promptSeen = true;
      if (_kept.isNotEmpty) notifyListeners();
    }
    _askedAgain();
    _answeredGo();
    _erasedAgain(drawn: true);
    _holdOver();
    if (_typing == null && !_entering) return;
    _quietAgain();
    if (!_promptUp) {
      // The prompt went: its paste or Enter does not go to what stands
      // there instead.
      _busy?.cancel();
    } else if (!(_busy?.isActive ?? false)) {
      // The prompt settled after the text or its paste: a working agent's
      // spinner never goes quiet, and nothing else would wake it. Task 90,
      // «из Беседы не выполнилась команда /rename».
      _busyAgain();
    }
  }

  /// [_typeNow] in [_typingBusy] whether or not the viewer goes quiet, once
  /// the prompt has been up a while ([type]); not yet, the viewer drawing
  /// arms it once it is ([_drew]).
  void _busyAgain() {
    _busy?.cancel();
    _busy = _promptUp ? Timer(_typingBusy, _typeNow) : null;
  }

  void _quietAgain() {
    _quiet?.cancel();
    _quiet = Timer(_typingQuiet, _typeNow);
  }

  void _typeNow() {
    if (_disposed) return;
    if (_entering) {
      // A dialog stands where the prompt was: an Enter would answer it.
      if (!promptStands) return;
      final sent = _onSent;
      _dropTyping();
      _undrafted();
      _send('\r');
      _ending("the window's Enter", () {
        _pastedGone(sent: true);
        sent?.call();
      });
      _holdOver();
      return;
    }
    final text = _typing;
    if (text == null || !promptStands) return;
    final images = _images;
    final send = _sending;
    final told = _told;
    final (dropped, sent, alone, bound) = (
      _onDropped,
      _onSent,
      _alone,
      _boundTo,
    );
    _dropTyping();
    // The line is not empty any more, whatever the screen shows yet.
    _erasedNoMore();
    _pasting = true;
    try {
      if (images.isEmpty) {
        terminal.paste(text);
      } else {
        // A path is a picture to Claude Code only in a paste of paths
        // alone; it takes the words after it in turn, however long the
        // picture takes to read (task 282, measured 2026-12-13).
        terminal.paste(pastedPaths(images));
        if (text.isNotEmpty) terminal.paste(' $text');
      }
    } finally {
      _pasting = false;
    }
    _note(
      'word ${wordPrint(text)} pasted'
      '${images.isEmpty ? '' : ' after ${images.length} pictures'}'
      '${send ? ', its Enter to follow' : ''}',
    );
    // Put in without its Enter, it stays in the prompt before what comes.
    if (!send) {
      _pasted = '$_pasted$text';
      _drafted();
      // The texts pasted before waited for an Enter no window's text brings
      // now: they never went.
      if (_pastedSent != null) _dropHeldEnters();
      _ending(
        'a word pasted after it with no Enter',
        () => _pastedDone(sent: false),
      );
      _ending('pasted, no Enter asked', () => sent?.call());
      _holdOver();
      return;
    }
    _toldPasted = told;
    _entering = true;
    _onDropped = dropped;
    _onSent = sent;
    _alone = alone;
    _boundTo = bound;
    _givingUp = Timer(
      _typingPatience,
      () => _ending(
        'no prompt for its Enter in ${_typingPatience.inSeconds} s$_askedNote',
        _enterGivenUp,
      ),
    );
    _quietAgain();
    _busyAgain();
  }

  /// [_typingPatience] is over, or the text is let go of: what still waits
  /// goes, and a text that never went says so.
  void _giveUp() {
    if (_entering || _pastedSent != null) _dropHeldEnters();
    final dropped = _onDropped;
    _dropTyping();
    dropped?.call();
    _pastedDone(sent: false);
    _holdOver();
  }

  /// The pasted text's Enter never went: the text stays in the prompt, as
  /// words the window did not send ([hasDraft]), and says it never went.
  void _enterGivenUp() {
    _drafted();
    _giveUp();
  }

  void _dropTyping() {
    _onDropped = null;
    _onSent = null;
    _alone = false;
    _boundTo = null;
    _told = null;
    _toldPasted = null;
    _typing = null;
    _images = const [];
    _sending = false;
    _entering = false;
    _quiet?.cancel();
    _givingUp?.cancel();
    _busy?.cancel();
  }

  void _resized(int columns, int rows, int pixelWidth, int pixelHeight) =>
      _pty?.resize(columns, rows);

  /// The journal hears the name when it changes, not every frame of the
  /// spinner in front of it. A launch's title is its folder's path, and the
  /// journal never hears it.
  void _titled(String title) {
    if (isLaunching) return;
    final said = consoleTitleName(title) ?? '';
    if (said == _titledName) return;
    _titledName = said;
    _runtime.note('console $name: title $said');
  }

  int? _colourQuery(int code, int? index) =>
      consoleColorQuery(consoleTheme(_runtime.brightness()), code, index);

  TerminalColorScheme _colourScheme() =>
      consoleColorScheme(_runtime.brightness());

  /// Once the viewer has been let go. A pty still read is let go of too:
  /// flutter_pty2 throws away what comes after, and frees its session once
  /// the viewer is gone.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopWatching();
    _promptGone?.cancel();
    _erased?.cancel();
    _asksSettling?.cancel();
    _lately?.cancel();
    _dropKept();
    _ending('console let go', () {
      _giveUp();
      _pastedGone(sent: false);
    });
    unawaited(_output?.cancel());
    controller.dispose();
    terminal.dispose();
    super.dispose();
  }
}

/// The last part of [path] with a name, or [path] itself: `/` stays `/`.
String _lastPart(String path) =>
    path.split('/').where((part) => part.isNotEmpty).lastOrNull ?? path;

/// A text a console keeps to type in its turn ([ConsoleSession._kept]).
final class _KeptWord {
  _KeptWord({
    required this.text,
    required this.images,
    required this.send,
    required this.boundTo,
    required this.waking,
    required this.turn,
    this.gathers = false,
    this.onDropped,
    this.onSent,
    this.onTakenBack,
    this.holds,
  });

  final String text;
  final List<String> images;

  /// Whether Enter follows it.
  final bool send;

  /// Whether a text given `after` joins it: a way put in with no Enter.
  final bool gathers;

  /// Given while the session came up, or behind what was
  /// ([ConsoleSession.queues]).
  final bool waking;

  /// The place of its press among the owner's (`pressTurn`).
  final int turn;

  /// The conversation it was given for; null for a launch's, till its job
  /// is known.
  String? boundTo;

  final void Function()? onDropped;
  final void Function()? onSent;
  final void Function()? onTakenBack;
  final bool Function()? holds;

  /// This one and [next] after it, as one text.
  _KeptWord joinedBy(_KeptWord next) => _KeptWord(
    text: '$text${next.text}',
    images: [...images, ...next.images],
    send: next.send,
    gathers: next.gathers,
    boundTo: boundTo,
    waking: waking || next.waking,
    turn: next.turn,
    // The last first, as they are told apart.
    onDropped: ConsoleSession._both(next.onDropped, onDropped),
    onSent: ConsoleSession._both(onSent, next.onSent),
    onTakenBack: ConsoleSession._both(
      next.onTakenBack ?? next.onDropped,
      onTakenBack ?? onDropped,
    ),
    holds: switch ((holds, next.holds)) {
      (final a?, final b?) => () => a() || b(),
      (final a, final b) => a ?? b,
    },
  );
}

/// What a text to send was told [ConsoleRuntime.sent] as: taken back if
/// it is dropped, moved if the console shows another job before it goes.
final class _Told {
  _Told(
    this._book,
    this.text,
    this._key,
    this._sent,
    this.images, [
    this.pictures = const [],
  ]);

  final SentPrompts _book;

  /// The words, without the marks of the pictures before them.
  String text;

  /// How many pictures went before [text], and the window's copies of
  /// those it knows the files of.
  final int images;
  final List<String> pictures;
  String _key;
  SentPrompt? _sent;

  /// Told the book as [text] in its place: the window knows less of the
  /// line than it did.
  void retell(String text) {
    if (text == this.text || _sent == null) return;
    unsend();
    this.text = text;
    _sent = _book.add(
      _key,
      withImageLabels(text, images),
      images: images,
      pictures: pictures,
    );
  }

  void unsend() {
    if (_sent case final sent?) _book.drop(_key, sent);
    _sent = null;
  }

  void moveTo(String key) {
    if (key == _key || _sent == null) return;
    unsend();
    _key = key;
    _sent = _book.add(
      key,
      withImageLabels(text, images),
      images: images,
      pictures: pictures,
    );
  }
}

/// A place in what goes to the program while a paste is in flight
/// ([ConsoleSession.holdForPaste]): a key's bytes, or the paste itself once
/// it comes.
final class _HeldOutput {
  _HeldOutput({this.key});

  /// The key held, as the terminal sent it; null for any other place.
  final String? key;

  /// What goes in this place; null for a paste that brought nothing.
  void Function()? run;

  /// Whether this place may go: a key's at once, a paste's once it came or
  /// its wait ran out.
  var done = false;
}
