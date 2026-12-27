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

  /// Whether the session is still coming up, its prompt never shown yet:
  /// it takes minutes on a busy Mac, and is waited for till it is up or
  /// failed (the review of task 572, round 1, finding 5). Not one asking
  /// the owner something first: they hear of it once [SleeperWaker.patience]
  /// is over.
  bool get comingUp;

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
/// [patience], its notes are borrowed from the box ([take]) and typed in
/// one text: once they went with Enter the helper is told so ([done]), and
/// lets them go; a console that drops them, or a window that goes first,
/// gives them back ([giveBack]). What did not come up, did not give its
/// prompt or dropped the words sounds the alert and goes to the app's log
/// ([TrackerSessions.missed]); the notes stay in the box, or come back into
/// it.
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
    required this.done,
    required this.giveBack,
    this.patience = const Duration(seconds: 60),
    this.pause = const Duration(milliseconds: 250),
  });

  /// The window's sessions, or null before the window has them.
  final TrackerSessions? Function() sessions;

  final SleeperRouser rouse;

  /// `AppController.trackerNotesTake`.
  final Future<List<TrackerNote>> Function(String holder) take;

  /// `AppController.trackerNotesDone`, by the notes' ids.
  final Future<void> Function(String holder, List<String> ids) done;

  /// `AppController.trackerNotesReturn`, by the notes' ids.
  final Future<void> Function(String holder, List<String> ids) giveBack;

  /// How long a woken session is waited for to take words once it is up
  /// ([SleeperWake.comingUp]), asked again every [pause].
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
  /// still in the boxes stays there, and notes borrowed and not typed go
  /// back.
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
      final List<TrackerNote> notes;
      try {
        notes = await take(holder);
      } on Object catch (error) {
        _fail(holder, 'the helper gave none of its notes: $error');
        return;
      }
      // The woken session's own first call took them first.
      if (notes.isEmpty) return;
      final ids = [for (final note in notes) note.id];
      // The window went while the helper answered: none will be typed.
      if (_closed) {
        await _giveUp(holder, ids, 'the window went');
        return;
      }
      // The answer took a while: the session may have started a turn, or
      // asked the owner, meanwhile.
      final input = _ready(holder);
      final text = [for (final note in notes) note.text].join('\n\n');
      var over = false;
      final took =
          input != null &&
          input.send(
            text.startsWith(trackerToldMark) ? text : '$trackerToldMark$text',
            onDropped: () {
              if (over) return;
              over = true;
              release();
              unawaited(_giveUp(holder, ids, 'its console gave the notes up'));
            },
            onSent: () {
              if (over) return;
              over = true;
              release();
              unawaited(_went(holder, ids));
            },
          );
      if (!took) {
        await _giveUp(
          holder,
          ids,
          'its prompt took no words when the notes came',
        );
        return;
      }
      // Typed at once, by an input that calls neither; else held until the
      // console says the notes went or did not.
      if (!over && !input.typing) {
        over = true;
        unawaited(_went(holder, ids));
      }
      waitsForEnter = !over;
    } finally {
      if (!waitsForEnter) release();
    }
  }

  /// Waits for [holder]'s prompt to take words, up to [patience] once it is
  /// up; false,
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
      if (!wake.comingUp) waited += pause;
    }
    return false;
  }

  /// [holder]'s console when it takes words now and does not ask the owner.
  TrackerSessionInput? _ready(String holder) {
    final input = sessions()?.consoleOf(holder, null);
    if (input == null || !input.ready || input.askingOwner) return null;
    return input;
  }

  /// The notes [ids] went with Enter: the helper lets them go. One that
  /// does not hear it puts them back into the box itself after two
  /// minutes, and they are typed again, which is no loss.
  Future<void> _went(String holder, List<String> ids) async {
    try {
      await done(holder, ids);
    } on Object {
      // As said.
    }
  }

  /// The notes [ids] were not typed, for [why]: they go back into the box,
  /// and the window is told. A helper that does not take them now puts
  /// them back itself after two minutes, and the line says so.
  Future<void> _giveUp(String holder, List<String> ids, String why) async {
    try {
      await giveBack(holder, ids);
    } on Object catch (error) {
      _fail(
        holder,
        '$why, and the helper did not take them back ($error)',
        where: 'they come back into its box by themselves in 2 minutes',
      );
      return;
    }
    _fail(holder, why, where: 'they are back in its box');
  }

  void _fail(
    String holder,
    String why, {
    String where = 'they stay in its box',
  }) {
    if (_closed) return;
    sessions()?.missed(
      'tracker: $holder, asleep, was not woken for its notes: $why; $where',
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
  bool get comingUp => _console.awaitsPrompt && !_console.asksInstead;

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

  /// Codex shows no sign of it.
  @override
  bool get comingUp => false;

  /// A terminal is no console: nothing holds it within a limit.
  @override
  void done() {}
}
