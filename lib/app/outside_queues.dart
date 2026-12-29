import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/model/outside_queue.dart';
import 'outside_queue_answer.dart';
import 'outside_queue_command.dart';

/// Why an outside queue's last asking gave no answer.
sealed class OutsideTrouble {
  const OutsideTrouble();
}

/// It cannot be reached now, and that passes by itself: the command ended with
/// [OutsideQueues.awayCode].
final class OutsideAway extends OutsideTrouble {
  const OutsideAway();
}

/// The command itself went wrong, and somebody has to mend it.
final class OutsideBroken extends OutsideTrouble {
  const OutsideBroken(this.said);

  final OutsideSaid said;
}

/// What it printed is no answer.
final class OutsideMisread extends OutsideTrouble {
  const OutsideMisread(this.fault);

  final OutsideShapeFault fault;
}

/// What is known of one outside queue.
final class OutsideQueueState {
  const OutsideQueueState({
    this.answer,
    this.answeredAt,
    this.trouble,
    this.slow = false,
  });

  /// The last answer there was, [trouble] or none.
  final OutsideAnswer? answer;
  final DateTime? answeredAt;

  /// Of the last asking; null when it was answered.
  final OutsideTrouble? trouble;

  /// The first answer is waited for longer than one would expect.
  final bool slow;
}

/// Asks the commands of the outside queues while the owner can see the block
/// that shows them, and keeps what they said (task 604).
///
/// The window asks and not the helper: the helper's commands have no local
/// network, and with no window there is nobody to show a queue to.
final class OutsideQueues extends ChangeNotifier {
  OutsideQueues({required this._start, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final OutsideAsking Function(String command) _start;
  final DateTime Function() _now;

  /// From an answer to the next asking.
  static const step = Duration(seconds: 10);

  /// The same after a command that hung.
  static const stepAfterLate = Duration(minutes: 1);

  /// How old may be what a window uncovered shows till the next answer.
  static const keptFor = Duration(seconds: 15);

  /// When an answer waited for is spoken of.
  static const slowAfter = Duration(seconds: 2);

  /// `EX_TEMPFAIL`.
  static const awayCode = 75;

  final Map<String, _Asked> _asked = {};
  bool _place = false;
  bool _window = false;
  bool _over = false;

  bool get _seen => _place && _window && !_over;

  /// Nothing yet known is an empty state; null is a queue nobody allowed.
  OutsideQueueState? of(String name) => _asked[name]?.state;

  /// The queues the owner allows now.
  void follow(List<OutsideQueue> queues) {
    final commands = {for (final queue in queues) queue.name: queue.command};
    var changed = false;
    _asked.removeWhere((name, asked) {
      if (commands[name] == asked.command) return false;
      asked.drop();
      return changed = true;
    });
    for (final MapEntry(key: name, value: command) in commands.entries) {
      if (_asked.containsKey(name)) continue;
      changed = true;
      _asked[name] = _Asked(this, command);
    }
    if (!changed) return;
    _askAll();
    notifyListeners();
  }

  /// Whether the [place] where the block stands is on show, and the [window].
  ///
  /// A place shut forgets what was said: opened again it tells of now, not of
  /// an hour ago. A window covered keeps it [keptFor].
  void watch({required bool place, required bool window}) {
    if (place == _place && window == _window) return;
    final was = _seen;
    final shut = _place && !place;
    _place = place;
    _window = window;
    var changed = false;
    if (shut) {
      for (final asked in _asked.values) {
        changed = asked.forget() || changed;
      }
    }
    if (_seen && !was) {
      for (final asked in _asked.values) {
        changed = asked.forgetOld() || changed;
      }
      _askAll();
    }
    if (changed) notifyListeners();
  }

  void _askAll() {
    if (!_seen) return;
    for (final asked in _asked.values) {
      asked.ask();
    }
  }

  /// The application ends: whatever runs is stopped, in less than the host
  /// waits for the window, and nothing is asked again.
  Future<void> stop() async {
    _over = true;
    await [
      for (final asked in _asked.values)
        asked.stop(within: const Duration(milliseconds: 300)),
      for (final left in _left)
        left.stop(within: const Duration(milliseconds: 300)),
    ].wait;
  }

  /// After [stop], when the application goes on all the same.
  void resume() {
    if (!_over) return;
    _over = false;
    _asked.updateAll((_, asked) => _Asked(this, asked.command));
    _askAll();
    notifyListeners();
  }

  /// Askings of queues no longer shown, till they are gone.
  final Set<OutsideAsking> _left = {};

  void _tell() {
    if (!_over) notifyListeners();
  }

  @override
  void dispose() {
    _over = true;
    for (final asked in _asked.values) {
      asked.drop();
    }
    _asked.clear();
    super.dispose();
  }
}

final class _Asked {
  _Asked(this.owner, this.command);

  final OutsideQueues owner;
  final String command;

  OutsideQueueState state = const OutsideQueueState();

  OutsideAsking? _going;

  /// Whether what [_going] says is still wanted.
  bool _wanted = false;
  DateTime? _saidAt;
  Timer? _next;
  Timer? _slow;
  bool _dropped = false;

  void ask() {
    _next?.cancel();
    if (_dropped || !owner._seen) return;
    _slow ??= state.answer == null && state.trouble == null
        ? Timer(OutsideQueues.slowAfter, _tellSlow)
        : null;
    // One at a time: the next goes the moment this one is gone.
    if (_going != null) return;
    final going = _going = owner._start(command);
    _wanted = true;
    unawaited(_follow(going));
  }

  Future<void> _follow(OutsideAsking going) async {
    final said = await going.said;
    var step = OutsideQueues.step;
    final heard = _wanted && !_dropped;
    if (heard) {
      _hear(said);
      if (said is OutsideLate) step = OutsideQueues.stepAfterLate;
      _next?.cancel();
      _next = Timer(step, ask);
      owner._tell();
    }
    await going.gone;
    owner._left.remove(going);
    _going = null;
    // Asked for while it ran, or its time came meanwhile.
    if (!(heard && _wanted) || !(_next?.isActive ?? false)) ask();
  }

  void _hear(OutsideSaid said) {
    _slow?.cancel();
    _slow = null;
    _saidAt = owner._now();
    OutsideTrouble? trouble;
    OutsideAnswer? answer;
    switch (said) {
      case OutsideEnded(code: 0, :final output):
        try {
          answer = OutsideAnswer.read(output);
        } on OutsideShapeFault catch (fault) {
          trouble = OutsideMisread(fault);
        }
      case OutsideEnded(code: OutsideQueues.awayCode):
        trouble = const OutsideAway();
      case OutsideEnded() ||
          OutsideLate() ||
          OutsideTooLong() ||
          OutsideNotStarted():
        trouble = OutsideBroken(said);
    }
    state = OutsideQueueState(
      answer: answer ?? state.answer,
      answeredAt: answer == null ? state.answeredAt : _saidAt,
      trouble: trouble,
    );
  }

  void _tellSlow() {
    _slow = null;
    if (state.answer != null || state.trouble != null) return;
    state = const OutsideQueueState(slow: true);
    owner._tell();
  }

  /// Whether there was anything to forget.
  bool forget() {
    _wanted = false;
    _next?.cancel();
    _slow?.cancel();
    _slow = null;
    final had = state.answer != null || state.trouble != null || state.slow;
    state = const OutsideQueueState();
    _saidAt = null;
    return had;
  }

  bool forgetOld() {
    final said = _saidAt;
    if (said == null ||
        owner._now().difference(said) <= OutsideQueues.keptFor) {
      return false;
    }
    final wanted = _wanted;
    final had = forget();
    _wanted = wanted;
    return had;
  }

  void drop() {
    _dropped = true;
    forget();
    final going = _going;
    if (going == null) return;
    owner._left.add(going);
    unawaited(going.stop());
  }

  Future<void> stop({required Duration within}) async {
    _dropped = true;
    _next?.cancel();
    _slow?.cancel();
    await _going?.stop(within: within);
  }
}
