import 'dart:async';

import '../console/bottom_terminal.dart';
import '../console/console_conductor.dart';
import '../console/console_session.dart';
import '../core/model/snapshot.dart';
import '../tracker/tracker_book.dart' show trackerToldMark;
import '../tracker/tracker_sessions.dart';

/// A sleeping holder being brought back unseen: what [SleeperWaker] holds
/// while it waits for the session's prompt.
abstract interface class SleeperWake {
  /// Why the session cannot come back now, as a line for the journal; null
  /// while it still may.
  String? get failure;

  /// The waker is done with it: the console it held may go as any other.
  void done();
}

/// Brings the session [owed] names back unseen, or says why it cannot.
typedef SleeperRouser = ({SleeperWake? wake, String? why}) Function(
  TrackerOwed owed,
);

/// Wakes the sleeping holders of tracker items the helper has notes for,
/// and types the notes in (task 277).
///
/// A session that holds a task and was unloaded — by the owner, by Claude
/// Code, by codex's server — hears nothing while it sleeps: the helper
/// keeps what was said to it in its box, which only the session's next
/// tool call takes. The helper names such a holder in every snapshot
/// (`Snapshot.trackerOwed`) until its notes are taken, and the window,
/// the only one with a terminal, brings it back the way a press on its row
/// does — Claude Code's console on its job, codex's terminal with `codex
/// resume` — but unseen: the centre stays where it is and the keys where
/// they are ([rouse]). Once the session's prompt takes words, within
/// [patience], its notes are taken out of the box ([take]) and typed in
/// one text; a console that drops them gives them back ([giveBack]). What
/// did not come up, did not give its prompt or dropped the words sounds the
/// alert and goes to the app's log ([TrackerSessions.missed]); the notes
/// stay in the box.
///
/// Every holder named is woken at once, none waiting for another. One is
/// woken for a serial once in a window's run: the helper names it again
/// only for a note that came after, and itself keeps «once until read».
/// See «Окно» of task 277's design.
final class SleeperWaker {
  SleeperWaker({
    required this.sessions,
    required this.rouse,
    required this.take,
    required this.giveBack,
    this.patience = const Duration(seconds: 60),
    this.pause = const Duration(milliseconds: 250),
  });

  /// The window's sessions, or null before the window has them.
  final TrackerSessions? Function() sessions;

  final SleeperRouser rouse;

  /// `AppController.trackerNotesTake`.
  final Future<List<String>> Function(String holder) take;

  /// `AppController.trackerNotesReturn`.
  final Future<void> Function(String holder, List<String> notes) giveBack;

  /// How long a woken session is waited for to take words, asked again
  /// every [pause].
  final Duration patience;
  final Duration pause;

  /// The last serial each holder was woken for, by the holder in lower
  /// case, for this run of the window.
  final _woken = <String, int>{};

  /// The holders being woken now.
  final _waking = <String>{};

  var _closed = false;

  /// Wakes each holder of [owed] not woken for its serial yet whose row
  /// stands asleep in the window: the conversation unloaded and Saqlume's.
  /// One whose row does not, or not yet, is left for a later snapshot.
  void follow(List<TrackerOwed> owed) {
    if (_closed) return;
    final sessions = this.sessions();
    if (sessions == null) return;
    for (final entry in owed) {
      final key = entry.holder.toLowerCase();
      if (_waking.contains(key)) continue;
      if (_woken[key] case final last? when entry.serial <= last) continue;
      if (!sessions.asleep(entry.holder, null)) continue;
      _woken[key] = entry.serial;
      _waking.add(key);
      unawaited(_wake(entry).whenComplete(() => _waking.remove(key)));
    }
  }

  /// Stops waiting on every session being woken: the window goes. What is
  /// still in the boxes stays there.
  void close() => _closed = true;

  Future<void> _wake(TrackerOwed owed) async {
    final holder = owed.holder;
    final (:wake, :why) = rouse(owed);
    if (wake == null) {
      _fail(holder, why ?? 'nothing brings it back');
      return;
    }
    // Released once the notes went or were given up on: until then the
    // console is not let go for another.
    var released = false;
    void release() {
      if (released) return;
      released = true;
      wake.done();
    }

    // The notes wait in the console for its Enter: the console says when
    // they went or did not, and is held till then.
    var waitsForEnter = false;

    try {
      if (!await _prompt(holder, wake)) return;
      final List<String> notes;
      try {
        notes = await take(holder);
      } on Object catch (error) {
        _fail(holder, 'the helper gave none of its notes: $error');
        return;
      }
      // The woken session's own first call took them first.
      if (notes.isEmpty || _closed) {
        if (notes.isNotEmpty) await _back(holder, notes);
        return;
      }
      // The answer took a while: the session may have started a turn, or
      // asked the owner, meanwhile.
      final input = _ready(holder);
      final text = notes.join('\n\n');
      var over = false;
      final took =
          input != null &&
          input.send(
            text.startsWith(trackerToldMark) ? text : '$trackerToldMark$text',
            onDropped: () {
              over = true;
              release();
              unawaited(_back(holder, notes));
              _fail(holder, 'its console gave the notes up');
            },
            onSent: () {
              over = true;
              release();
            },
          );
      if (!took) {
        await _back(holder, notes);
        _fail(holder, 'its prompt took no words when the notes came');
        return;
      }
      // Typed at once, as codex's composer takes words; else held until
      // the console says the notes went or did not.
      waitsForEnter = !over && input.typing;
    } finally {
      if (!waitsForEnter) release();
    }
  }

  /// Waits for [holder]'s prompt to take words, up to [patience]; false,
  /// the window told, when it did not come.
  Future<bool> _prompt(String holder, SleeperWake wake) async {
    var waited = Duration.zero;
    while (!_closed) {
      if (_ready(holder) != null) return true;
      if (wake.failure case final why?) {
        _fail(holder, why);
        return false;
      }
      if (waited >= patience) {
        _fail(holder, 'its prompt did not come in ${patience.inSeconds} s');
        return false;
      }
      await Future<void>.delayed(pause);
      waited += pause;
    }
    return false;
  }

  /// [holder]'s console when it takes words now and does not ask the owner.
  TrackerSessionInput? _ready(String holder) {
    final input = sessions()?.consoleOf(holder, null);
    if (input == null || !input.ready || input.askingOwner) return null;
    return input;
  }

  Future<void> _back(String holder, List<String> notes) async {
    try {
      await giveBack(holder, notes);
    } on Object {
      // A helper that does not take them back has them no more: the feed
      // keeps what the owner and the sessions wrote.
    }
  }

  void _fail(String holder, String why) {
    if (_closed) return;
    sessions()?.missed(
      'tracker: $holder, asleep, was not woken for its notes: $why; '
      'they stay in its box',
    );
  }
}

/// Brings a sleeping holder back the way a press on its row does, unseen:
/// Claude Code's job in a console of [consoles] ([ConsoleConductor.wake]),
/// codex's thread in a terminal of the window with `codex resume`
/// ([ConsoleConductor.wakeTerminal]).
({SleeperWake? wake, String? why}) wakeInConsoles(
  ConsoleConductor consoles,
  TrackerOwed owed,
) {
  final vendor = trackerHolderOf(owed.holder)?.vendor;
  switch (vendor) {
    case 'claude':
      final job = owed.jobId;
      if (job == null) return (wake: null, why: 'the helper named no job');
      return (wake: _ConsoleWake(consoles, consoles.wake(job)), why: null);
    case 'codex':
      final thread = owed.threadId;
      if (thread == null) {
        return (wake: null, why: 'the helper named no thread');
      }
      final terminal = consoles.wakeTerminal(owed.cwd ?? '~', thread);
      if (terminal == null) {
        return (wake: null, why: 'no terminal opens on $thread');
      }
      return (wake: _TerminalWake(consoles, terminal.id), why: null);
    default:
      return (wake: null, why: 'a holder of no vendor the window wakes');
  }
}

/// Claude Code's console brought up unseen on a job, held by [consoles]
/// until [done].
final class _ConsoleWake implements SleeperWake {
  _ConsoleWake(this._consoles, this._console);

  final ConsoleConductor _consoles;
  final ConsoleSession _console;

  @override
  String? get failure => switch (_console.state) {
    ConsoleStarting() || ConsoleLive() => null,
    ConsoleAttachFailed(:final code) => '`claude attach` ended with $code',
    ConsoleFailed(:final why) => 'its console failed: ${why.name}',
    ConsoleClosed() => 'its viewer left',
    ConsoleLaunchFailed() => 'its launch failed',
  };

  @override
  void done() => _consoles.letWakeGo(_console);
}

/// Codex's terminal opened unseen with `codex resume`.
final class _TerminalWake implements SleeperWake {
  _TerminalWake(this._consoles, this._id);

  final ConsoleConductor _consoles;
  final String _id;

  @override
  String? get failure => switch (_consoles.terminal(_id)?.shell.state) {
    null => 'its terminal closed',
    BottomFailed() => 'its shell did not start',
    _ => null,
  };

  /// A terminal is no console: nothing holds it within a limit.
  @override
  void done() {}
}
