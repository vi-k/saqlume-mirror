import 'dart:async';

import 'package:clock/clock.dart';

import '../core/model/agent_session.dart';
import '../core/model/rate_limits.dart';
import '../core/model/window_values.dart';
import 'launch_login.dart';

/// Whose limits are asked for: a login of Claude Code by its folder
/// ([LaunchLogin.storage], empty for the shared one), or codex's one account.
typedef LimitsTarget = ({AgentVendor vendor, String storage});

/// Codex's one account.
const LimitsTarget codexLimits = (vendor: AgentVendor.codex, storage: '');

/// Decides when each login's limits are asked for (task 385): the helper
/// asks the program itself, and the numbers come with the next snapshot.
///
/// Only while the window is in sight, «Пока окно видно» (the owner,
/// 2026-12-22): hidden, it holds no timer. One question at a time. The times
/// are those of `docs/records/2026-12-22-rate-limit-polling-design.md`.
///
/// A login some session waits for the limits of ([awaited], task 642) is asked
/// for in sight or not, and more often: they may reset before they say.
final class LimitsPoller {
  LimitsPoller({
    required this.targets,
    required this.limits,
    required this.ask,
    this.awaited = _nobody,
    this._visible = true,
    this._values = WindowValues.defaults,
  });

  /// Who is to be asked now; null while nobody can be, as with no helper,
  /// which is not the same as nobody: what was asked before is remembered.
  final List<LimitsTarget>? Function() targets;

  /// Whose limits a session waits for, to go on by itself; asked while
  /// [targets] gives any answer.
  final Set<LimitsTarget> Function() awaited;

  static Set<LimitsTarget> _nobody() => const {};

  /// What is known of a target, for the resets of its windows.
  final LoginRateLimits? Function(LimitsTarget target) limits;

  /// Has the target asked: whether numbers came. Throws where the helper
  /// did not answer.
  final Future<bool> Function(LimitsTarget target) ask;

  /// The window's numbers in force, asked each time: [changed] is called when
  /// they change, and counts anew.
  final WindowValues Function() _values;

  /// Until the owner has it another way, before the fifteenth minute the
  /// answer is there.
  Duration get _every => _values().time(WindowNumber.limitsEvery);

  /// The window back in sight or to the front asks again past this.
  Duration get _staleOnReturn => _values().time(WindowNumber.limitsOnReturn);

  /// How long after a window's reset its new number is asked for.
  static const afterReset = Duration(seconds: 5);

  /// How long after a session began to wait its login is first asked for: the
  /// helper believes no number taken sooner after the error.
  static const firstAwaited = Duration(minutes: 1);

  /// How often a login is asked for while a session waits for it.
  static const everyAwaited = Duration(minutes: 5);

  /// How long to wait after each failure in a row; the last for every next.
  static const patience = [
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 4),
    Duration(minutes: 8),
    Duration(minutes: 15),
    Duration(minutes: 30),
  ];

  final _asked = <LimitsTarget, _Asked>{};

  /// Since when each of [awaited] is.
  final _awaitedSince = <LimitsTarget, DateTime>{};
  Timer? _timer;
  bool _visible;
  bool _asking = false;
  bool _disposed = false;

  /// Reads anew all it goes by: call it once anything of that changed.
  void changed() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    final targets = this.targets();
    if (targets == null) return;
    final now = clock.now();
    final awaited = this.awaited();
    _awaitedSince.removeWhere((target, _) => !awaited.contains(target));
    for (final target in awaited) {
      _awaitedSince.putIfAbsent(target, () => now);
    }
    // One that left and comes back is asked at once.
    _asked.removeWhere(
      (target, _) => !targets.contains(target) && !awaited.contains(target),
    );
    if (_asking) return;
    ({LimitsTarget target, DateTime due})? next;
    for (final target in {if (_visible) ...targets, ...awaited}) {
      final shown = _visible && targets.contains(target);
      final due = _due(target, now, shown: shown);
      if (next == null || due.isBefore(next.due)) {
        next = (target: target, due: due);
      }
    }
    if (next == null) return;
    if (next.due.isAfter(now)) {
      _timer = Timer(next.due.difference(now), changed);
    } else {
      unawaited(_askNow(next.target, now));
    }
  }

  /// The window is in sight or no more.
  set visible(bool visible) {
    if (visible == _visible) return;
    _visible = visible;
    visible ? returned() : changed();
  }

  /// The owner came back to the window, in sight already or not.
  void returned() {
    final now = clock.now();
    final stale = _staleOnReturn;
    for (final asked in _asked.values) {
      if (now.difference(asked.at) > stale) asked.wanted = true;
    }
    changed();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }

  DateTime _due(LimitsTarget target, DateTime now, {required bool shown}) {
    final asked = _asked[target];
    final first = _awaitedSince[target]?.add(firstAwaited);
    if (asked == null) return shown ? now : first!;
    // A failure's wait gives way to nothing: it may be the server that asked
    // to wait.
    if (asked.failures > 0) {
      final index = asked.failures.clamp(1, patience.length) - 1;
      return asked.endedAt.add(patience[index]);
    }
    if (shown && asked.wanted) return now;
    var due = asked.at.add(_every);
    if (first != null) {
      final awaited = asked.at.isBefore(first)
          ? first
          : asked.at.add(everyAwaited);
      if (!shown || awaited.isBefore(due)) due = awaited;
    }
    final known = limits(target);
    for (final window in [
      ...?known?.windows.values,
      for (final model in known?.polled?.models ?? const <ModelLimit>[])
        model.limit,
    ]) {
      final after = window.resetsAt?.add(afterReset);
      // One asked for since is asked for no more.
      if (after != null && after.isAfter(asked.at) && after.isBefore(due)) {
        due = after;
      }
    }
    return due;
  }

  Future<void> _askNow(LimitsTarget target, DateTime now) async {
    _asking = true;
    final asked = _asked.putIfAbsent(target, _Asked.new)
      ..at = now
      ..wanted = false;
    var answered = false;
    try {
      answered = await ask(target);
    } catch (_) {
      // No helper, or one that knows no such question: asked again later.
    }
    asked
      ..endedAt = clock.now()
      ..failures = answered ? 0 : asked.failures + 1;
    _asking = false;
    changed();
  }
}

/// When a target was last asked, and how that went.
final class _Asked {
  DateTime at = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime endedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int failures = 0;

  /// The owner came back, and the numbers are old enough to ask at once.
  bool wanted = false;
}

/// Who is to be asked of [logins], the ones the owner keeps shown, when the
/// status bar shows Claude's limits ([claude]) and codex's ([codex]).
List<LimitsTarget> limitsTargets({
  required List<LaunchLogin> logins,
  required bool claude,
  required bool codex,
}) => [
  if (claude)
    for (final login in logins)
      (vendor: AgentVendor.claude, storage: login.storage),
  if (codex) codexLimits,
];

/// Whose limits the sessions of [rows] wait for ([SessionResuming]), by the
/// login each is under; one under a login that is not among [logins] is asked
/// for nowhere.
Set<LimitsTarget> awaitedLimits({
  required Iterable<AgentSession> rows,
  required List<LaunchLogin> logins,
}) => {
  for (final row in rows)
    if (row.resuming?.reason == ResumeReason.limit)
      if (row.vendor == AgentVendor.codex)
        codexLimits
      else if (row.vendor == AgentVendor.claude)
        for (final login
            in logins.where((login) => login.word == row.accountSlot).take(1))
          (vendor: AgentVendor.claude, storage: login.storage),
};

/// What the snapshot's books say of [target].
LoginRateLimits? limitsOf(
  LimitsTarget target, {
  required List<LoginRateLimits> claude,
  required LoginRateLimits? codex,
}) {
  if (target.vendor == AgentVendor.codex) return codex;
  final slot = target.storage.isEmpty ? null : loginWord(target.storage);
  for (final login in claude) {
    if (login.accountSlot == slot) return login;
  }
  return null;
}
