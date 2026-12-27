import '../core/model/load_desk.dart';
import '../l10n/app_localizations.dart';

/// The owner's presses on one load desk — the heavy runs' (task 151) or a
/// project's queue (task 544): what he pressed is laid over the desk at once,
/// the helper's answer and snapshot confirm it or take it back, and what a
/// press could not do is kept to be said where he pressed.
final class LoadDeskPresses {
  LoadDeskPresses({
    required this._shown,
    required this._ask,
    required this._changed,
    required this._after,
    required this._words,
    required this._describe,
  });

  /// How long an answered press waits for the snapshot that shows it.
  static const snapshotLimit = Duration(seconds: 5);

  /// The desk of the last snapshot.
  final LoadDesk? Function() _shown;

  /// Asks the helper about this desk.
  final Future<Map<String, Object?>> Function(
    String type,
    Map<String, Object?> payload,
  )
  _ask;
  final void Function() _changed;
  final void Function() Function(Duration limit, void Function() end) _after;
  final AppLocalizations Function() _words;
  final String Function(Object error) _describe;

  /// The hold the owner pressed, until the snapshot shows it, the answer says
  /// it changed nothing, it was refused, or [snapshotLimit] passed since
  /// the answer.
  ({bool held, bool answered})? _holdAsked;

  /// The stops the owner pressed, by token. A soft one is taken off by the
  /// snapshot that shows its run stopping or gone; a kill by its answer, the
  /// snapshot having nothing to show of it.
  final Map<String, ({bool kill, bool answered})> _stopsAsked = {};

  /// By a run's token, the pause pressed or the going on (task 152): laid over
  /// the desk until a snapshot shows it.
  final Map<String, ({bool paused, bool answered})> _pausesAsked = {};

  /// What the answered order waits by in [_answered]; no token is
  /// so short.
  static const _orderKey = 'order';

  /// The order of the waiting the owner pressed (task 526), whole, and the
  /// run pressed last: laid over the desk until a snapshot from after it.
  /// Which one is, the count of the orders says ([LoadDesk.orders]), `after`
  /// once the helper answered, and not the order it shows: one from before
  /// the press may show the very order a second press went back to.
  ({List<String> order, String token, int? after})? _orderAsked;

  /// Whether an order is on its way: the next one pressed waits for its
  /// answer, so that no order overtakes a later one.
  var _orderSending = false;

  /// The run whose row says what the last order could not do.
  String? _orderProblem;

  /// What the last press of each key could not do: [loadDeskHoldKey] or a run's
  /// token. It stands until the owner takes it away or presses the same again
  /// — not until its row goes, as a phone's does: «the run has already
  /// ended» comes exactly when the row is gone.
  final Map<String, String> _problems = {};

  /// The answered presses waiting for their snapshot, by key, each with the
  /// way to stop its limit.
  final Map<String, void Function()> _answered = {};

  /// The desk as the screen shows it: the snapshot's, with the owner's
  /// presses laid over it — the hold pressed, the order given to the
  /// waiting, and the runs stopped shown stopping at once. Null when the
  /// helper keeps no desk.
  LoadDesk? get desk {
    final desk = _shown();
    if (desk == null) return null;
    final hold = _holdAsked;
    final held = hold == null ? desk : desk.withHeld(hold.held);
    final order = _orderAsked?.order;
    final shown = order == null ? held : held.ordered(order);
    return shown.stopping(_stopsAsked.keys.toSet()).pausing({
      for (final MapEntry(:key, :value) in _pausesAsked.entries)
        key: value.paused,
    });
  }

  /// Whether the press of [key] — [loadDeskHoldKey] or a run's token — waits for
  /// its answer: its button stands still until then.
  bool underWay(String key) => key == loadDeskHoldKey
      ? _holdAsked?.answered == false
      : _stopsAsked[key]?.answered == false ||
            _pausesAsked[key]?.answered == false;

  /// What the presses on the desk could not do, by key: see [_problems].
  Map<String, String> get problems => Map.unmodifiable(_problems);

  void dismissProblem(String key) {
    if (_problems.remove(key) != null) _changed();
  }

  /// Holds the queue, or lets it go: shown at once, then `set_load_hold`.
  Future<void> setHold(bool held) async {
    _problems.remove(loadDeskHoldKey);
    _answered.remove(loadDeskHoldKey)?.call();
    final asked = (held: held, answered: false);
    _holdAsked = asked;
    _changed();
    final words = _words();
    try {
      final answer = await _ask('set_load_hold', {'held': held});
      if (answer['saved'] == false) {
        _problems[loadDeskHoldKey] = held
            ? words.failureLoadHoldNotSaved
            : words.failureLoadReleaseNotSaved;
      }
      if (identical(_holdAsked, asked)) {
        // The desk was so already: no snapshot will bring a change, and the
        // one that showed it may be in.
        if (answer['changed'] == false || _shown()?.held == held) {
          _holdAsked = null;
        } else {
          _holdAsked = (held: held, answered: true);
          _waitForSnapshot(loadDeskHoldKey);
        }
      }
    } catch (error) {
      if (identical(_holdAsked, asked)) _holdAsked = null;
      _problems[loadDeskHoldKey] = _describe(error);
    }
    _changed();
  }

  /// Stops the run of [token]: shown stopping at once, then `stop_load_run`,
  /// which a second time over sends KILL ([kill]).
  Future<void> stop(String token, {required bool kill}) async {
    _problems.remove(token);
    _answered.remove(token)?.call();
    _pausesAsked.remove(token);
    final asked = (kill: kill, answered: false);
    _stopsAsked[token] = asked;
    _changed();
    try {
      final answer = await _ask('stop_load_run', {'token': token});
      final holds = _holdsAPlace(token);
      // Signals went to nobody while the run holds its place: its processes
      // are out and its wrapper about to let the place go. Said only of a
      // run that is still there; one gone has nothing to explain.
      if (answer['signalled'] == 0 && holds) {
        _problems[token] = _words().failureLoadNothingSignalled;
      }
      if (identical(_stopsAsked[token], asked)) {
        if (kill || answer['kill'] == true || _stopShown(_shown(), token)) {
          _stopsAsked.remove(token);
        } else {
          _stopsAsked[token] = (kill: kill, answered: true);
          _waitForSnapshot(token);
        }
      }
    } catch (error) {
      if (identical(_stopsAsked[token], asked)) {
        _stopsAsked.remove(token);
      }
      _problems[token] = _describe(error);
    }
    _changed();
  }

  /// Pauses the run of [token], or lets it go on (task 152): shown at once,
  /// then `pause_load_run`, which answers once its processes stand.
  Future<void> pause(String token, {required bool paused}) async {
    _problems.remove(token);
    _answered.remove(token)?.call();
    final asked = (paused: paused, answered: false);
    _pausesAsked[token] = asked;
    _changed();
    try {
      await _ask('pause_load_run', {'token': token, 'paused': paused});
      if (identical(_pausesAsked[token], asked)) {
        if (_pauseShown(_shown(), token, paused: paused)) {
          _pausesAsked.remove(token);
        } else {
          _pausesAsked[token] = (paused: paused, answered: true);
          _waitForSnapshot(token);
        }
      }
    } catch (error) {
      if (identical(_pausesAsked[token], asked)) {
        _pausesAsked.remove(token);
      }
      _problems[token] = _describe(error);
    }
    _changed();
  }

  /// Moves the waiting run of [token] one up in the queue, or one down (task
  /// 526): shown at once, then `set_load_order` with the whole order, one at
  /// a time — of presses made while one is on its way the last alone is sent.
  /// Nothing while there is nobody to change places with.
  Future<void> move(String token, {required bool up}) async {
    final desk = this.desk;
    final other = desk?.neighbour(token, up: up)?.token;
    if (desk == null || other == null) return;
    if (_orderProblem case final said?) _problems.remove(said);
    _orderProblem = null;
    _problems.remove(token);
    _answered.remove(_orderKey)?.call();
    _orderAsked = (
      order: [
        for (final waiter in desk.queue)
          switch (waiter.token) {
            final each when each == token => other,
            final each when each == other => token,
            final each => each,
          },
      ],
      token: token,
      after: null,
    );
    _changed();
    if (_orderSending) return;
    _orderSending = true;
    try {
      while (true) {
        final asked = _orderAsked;
        if (asked == null || asked.after != null) break;
        final answer = await _ask('set_load_order', {'order': asked.order});
        if (!identical(_orderAsked, asked)) continue;
        if (answer['saved'] == false) {
          _orderRefused(asked.token, _words().failureLoadOrderNotSaved);
        }
        final after = switch (answer['orders']) {
          final int orders => orders,
          _ => 0,
        };
        if (_orderShown(_shown(), after)) {
          _orderAsked = null;
        } else {
          _orderAsked = (order: asked.order, token: asked.token, after: after);
          _waitForSnapshot(_orderKey);
        }
      }
    } catch (error) {
      _orderRefused(_orderAsked?.token ?? token, _describe(error));
      _orderAsked = null;
    } finally {
      _orderSending = false;
    }
    _changed();
  }

  void _orderRefused(String token, String said) {
    _problems[token] = said;
    _orderProblem = token;
  }

  /// Whether [desk] is from after the order the helper counted as [after].
  static bool _orderShown(LoadDesk? desk, int after) =>
      desk == null || (desk.orders ?? after) >= after;

  /// Whether [desk] shows the run of [token] stopping, or has it no more.
  static bool _stopShown(LoadDesk? desk, String token) => desk == null
      ? true
      : desk.holders.every((run) => run.token != token || run.stopping) &&
            desk.standing.every((run) => run.token != token || run.stopping);

  /// Whether [desk] shows the run of [token] [paused] or let go on, or has it
  /// no more.
  static bool _pauseShown(
    LoadDesk? desk,
    String token, {
    required bool paused,
  }) => desk == null
      ? true
      : paused
      ? desk.holders.every((run) => run.token != token || run.pausing) &&
            desk.standing.every(
              (run) => run.token != token || run.by.isNotEmpty,
            )
      : desk.standing.every((run) => run.token != token || run.by.isEmpty);

  bool _holdsAPlace(String token) =>
      _shown()?.holders.any((holder) => holder.token == token) ?? false;

  /// An answered press waits [snapshotLimit] for the snapshot that
  /// shows it, as a lease's does: a helper gone between the answer and the
  /// publishing must not leave the mark standing for good.
  void _waitForSnapshot(String key) {
    _answered.remove(key)?.call();
    _answered[key] = _after(snapshotLimit, () => _endWait(key));
  }

  void _endWait(String key) {
    _answered.remove(key)?.call();
    if (key == loadDeskHoldKey) {
      if (_holdAsked?.answered ?? false) _holdAsked = null;
    } else if (key == _orderKey) {
      if (_orderAsked?.after != null) _orderAsked = null;
    } else {
      if (_stopsAsked[key]?.answered ?? false) _stopsAsked.remove(key);
      if (_pausesAsked[key]?.answered ?? false) {
        _pausesAsked.remove(key);
      }
    }
    _changed();
  }

  /// Takes off the marks [desk], the snapshot's, shows, or that cannot be
  /// shown any more.
  void accept(LoadDesk? desk) {
    if (_holdAsked case (:final held, answered: _)
        when desk == null || desk.held == held) {
      _holdAsked = null;
      _answered.remove(loadDeskHoldKey)?.call();
    }
    if (_orderAsked?.after case final after? when _orderShown(desk, after)) {
      _orderAsked = null;
      _answered.remove(_orderKey)?.call();
    }
    _stopsAsked.removeWhere((token, asked) {
      // A kill has nothing to show until the run is gone.
      final gone =
          desk == null ||
          (desk.holders.every((run) => run.token != token) &&
              desk.standing.every((run) => run.token != token));
      final done = gone || (!asked.kill && _stopShown(desk, token));
      if (done) _answered.remove(token)?.call();
      return done;
    });
    _pausesAsked.removeWhere((token, asked) {
      final done = _pauseShown(desk, token, paused: asked.paused);
      if (done) _answered.remove(token)?.call();
      return done;
    });
  }

  /// Waits for no snapshot any more: the window closes, or the queue is gone.
  void dispose() {
    for (final stop in _answered.values) {
      stop();
    }
    _answered.clear();
  }
}
