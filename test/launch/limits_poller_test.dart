import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/rate_limits.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/limits_poller.dart';

import '../support/snapshot_fixtures.dart';

const LimitsTarget _c1 = (vendor: AgentVendor.claude, storage: '/o/.claude-c1');
const LimitsTarget _c2 = (vendor: AgentVendor.claude, storage: '/o/.claude-c2');

final _start = DateTime.utc(2026, 12, 22, 9);

/// A poller over a fake helper that answers a second after it is asked.
final class _Bench {
  _Bench(this.time, {List<LimitsTarget>? targets, bool visible = true})
    : targets = targets ?? [_c1] {
    poller = LimitsPoller(
      values: () => values,
      visible: visible,
      targets: () => this.targets,
      awaited: () => awaited,
      limits: (target) => known[target],
      ask: (target) async {
        expect(_open, isFalse, reason: 'one question at a time');
        _open = true;
        asked.add((target, clock.now().difference(_start)));
        await Future<void>.delayed(const Duration(seconds: 1));
        _open = false;
        if (broken) throw StateError('no helper');
        return answers;
      },
    )..changed();
    time.flushMicrotasks();
  }

  final FakeAsync time;
  WindowValues values = const WindowValues();
  late final LimitsPoller poller;
  List<LimitsTarget>? targets;
  Set<LimitsTarget> awaited = {};
  final known = <LimitsTarget, LoginRateLimits>{};
  final asked = <(LimitsTarget, Duration)>[];
  bool answers = true;
  bool broken = false;
  bool _open = false;

  /// When [target] was asked, from the start.
  List<Duration> times([LimitsTarget target = _c1]) => [
    for (final (who, at) in asked)
      if (who == target) at,
  ];

  void pass(Duration span) => time.elapse(span);

  void close() {
    pass(const Duration(seconds: 2));
    poller.dispose();
    expect(time.pendingTimers, isEmpty);
  }
}

void _run(void Function(FakeAsync time) body) =>
    FakeAsync(initialTime: _start).run(body);

const _second = Duration(seconds: 1);
const _minute = Duration(minutes: 1);

void main() {
  test('asks each at once, one after the other, then every fourteen '
      'minutes', () {
    _run((time) {
      final bench = _Bench(time, targets: [_c1, _c2, codexLimits]);
      bench.pass(_minute * 30);
      expect(bench.asked.take(6), [
        (_c1, Duration.zero),
        (_c2, _second),
        (codexLimits, _second * 2),
        (_c1, _minute * 14),
        (_c2, _minute * 14 + _second),
        (codexLimits, _minute * 14 + _second * 2),
      ]);
      bench.close();
    });
  });

  test('limits.every: the next question comes by the one in force, changed '
      'while it waits', () {
    _run((time) {
      final bench = _Bench(time)..pass(_minute * 3);
      bench
        ..values = WindowValues.fromJson({'limits.every': 5})!
        ..poller.changed()
        ..pass(_minute * 8);
      expect(bench.times(), [Duration.zero, _minute * 5, _minute * 10]);
      bench.close();
    });
  });

  test('limits.on_return: the window back asks past that long', () {
    _run((time) {
      final bench = _Bench(time)..pass(_minute * 6);
      bench
        ..values = WindowValues.fromJson({'limits.on_return': 8})!
        ..poller.returned()
        ..pass(_second);
      expect(bench.times(), [Duration.zero]);
      bench
        ..pass(_minute * 3)
        ..poller.returned()
        ..pass(_second);
      expect(bench.times(), hasLength(2));
      bench.close();
    });
  });

  test('a snapshot every five seconds asks for nothing more', () {
    _run((time) {
      final bench = _Bench(time);
      for (var tick = 0; tick < 160; tick++) {
        bench.pass(_second * 5);
        bench.poller.changed();
      }
      expect(bench.times(), [Duration.zero]);
      bench.close();
    });
  });

  /// «Пока окно видно» (the owner, 2026-12-22).
  test('out of sight it asks for nothing and holds no timer', () {
    _run((time) {
      final bench = _Bench(time)..pass(_second * 2);
      bench.poller.visible = false;
      expect(time.pendingTimers, isEmpty);
      for (var hour = 0; hour < 24; hour++) {
        bench.pass(const Duration(hours: 1));
        bench.poller.changed();
      }
      expect(bench.times(), [Duration.zero]);

      bench.poller.visible = true;
      expect(bench.times(), [
        Duration.zero,
        const Duration(days: 1, seconds: 2),
      ]);
      bench.close();
    });
  });

  test('hidden while a question is out, it asks no next one', () {
    _run((time) {
      final bench = _Bench(time, targets: [_c1, _c2]);
      bench.poller.visible = false;
      bench.pass(_minute);
      expect(bench.asked, [(_c1, Duration.zero)]);
      bench.close();
    });
  });

  test('back in sight or to the front, it asks past five minutes only', () {
    _run((time) {
      final bench = _Bench(time)..pass(_minute * 4);
      bench.poller.returned();
      bench.poller
        ..visible = false
        ..visible = true;
      expect(bench.times(), [Duration.zero]);
      bench.pass(_minute * 2);
      bench.poller.returned();
      expect(bench.times(), [Duration.zero, _minute * 6]);
      bench.pass(_second * 2);
      bench.poller.returned();
      bench.pass(_minute * 13);
      expect(bench.times(), hasLength(2));
      bench.close();
    });
  });

  test('asks five seconds after a reset, a model\'s too, once', () {
    _run((time) {
      final bench = _Bench(time);
      bench.known[_c1] = LoginRateLimits(
        accountSlot: 'c1',
        windows: {
          RateLimitWindowKind.fiveHour: RateLimitWindow(
            usedPercentage: 90,
            resetsAt: _start.add(_minute * 3),
          ),
          RateLimitWindowKind.sevenDay: const RateLimitWindow(
            usedPercentage: 0,
            resetsAt: null,
          ),
        },
        receivedAt: _start,
        polled: PolledLimits(
          at: _start,
          models: [
            ModelLimit(
              name: 'Fable',
              limit: RateLimitWindow(
                usedPercentage: 1,
                resetsAt: _start.add(_minute * 8),
              ),
            ),
          ],
        ),
      );
      bench.pass(_minute * 12);
      expect(bench.times(), [
        Duration.zero,
        _minute * 3 + _second * 5,
        _minute * 8 + _second * 5,
      ]);
      bench.close();
    });
  });

  for (final broken in [false, true]) {
    test('${broken ? 'an error' : 'no numbers'}: waits longer each time, and '
        'the owner\'s return does not shorten it', () {
      _run((time) {
        final bench = _Bench(time)
          ..answers = false
          ..broken = broken;
        for (var minute = 0; minute < 100; minute++) {
          bench.pass(_minute);
          bench.poller.returned();
        }
        final times = bench.times();
        expect(
          [
            for (var index = 1; index < times.length; index++)
              (times[index] - times[index - 1] - _second).inMinutes,
          ],
          [1, 2, 4, 8, 15, 30, 30],
        );
        bench
          ..answers = true
          ..broken = false
          ..pass(_minute * 40);
        final after = bench.times();
        expect(after.last - after[after.length - 2], _minute * 14);
        bench.close();
      });
    });
  }

  test('one taken off is not asked, and is at once when it is back', () {
    _run((time) {
      final bench = _Bench(time, targets: [_c1, _c2])..pass(_minute);
      bench.targets = [_c1];
      bench.poller.changed();
      bench.pass(_minute * 20);
      expect(bench.times(_c2), [_second]);
      bench.targets = [_c1, _c2];
      bench.poller.changed();
      expect(bench.times(_c2), [_second, _minute * 21]);
      bench.close();
    });
  });

  group('a login a session waits for the limits of (task 642)', () {
    test('is asked a minute later, then every five, out of sight and not '
        'shown; the others are not', () {
      _run((time) {
        final bench = _Bench(time, visible: false)..pass(_minute);
        bench
          ..awaited = {_c2}
          ..poller.changed();
        for (var tick = 0; tick < 12 * 12; tick++) {
          bench.pass(_second * 5);
          bench.poller.changed();
        }
        expect(bench.asked, [
          (_c2, _minute * 2),
          (_c2, _minute * 7),
          (_c2, _minute * 12),
        ]);
        bench
          ..awaited = {}
          ..poller.changed();
        expect(time.pendingTimers, isEmpty);
        bench.pass(_minute * 30);
        expect(bench.asked, hasLength(3));
        bench.close();
      });
    });

    test('is asked so in sight too, and goes back to its usual time', () {
      _run((time) {
        final bench = _Bench(time)..pass(_minute * 3);
        bench
          ..awaited = {_c1}
          ..poller.changed()
          ..pass(_minute * 7);
        expect(bench.times(), [Duration.zero, _minute * 4, _minute * 9]);
        bench
          ..awaited = {}
          ..poller.changed()
          ..pass(_minute * 14);
        expect(bench.times().skip(3), [_minute * 23]);
        bench.close();
      });
    });

    test('that does not answer is asked by the same patience', () {
      _run((time) {
        final bench = _Bench(time, targets: [], visible: false)
          ..answers = false
          ..awaited = {_c1}
          ..poller.changed()
          ..pass(_minute * 9);
        expect(bench.times(), [
          _minute,
          _minute * 2 + _second,
          _minute * 4 + _second * 2,
          _minute * 8 + _second * 3,
        ]);
        bench.close();
      });
    });

    test('is the one the session is under', () {
      AgentSession row(String vendor, String? slot, {String why = 'limit'}) =>
          AgentSession.fromJson({
            ...agentSessionJson(vendor: vendor, state: 'waitingInput'),
            'account_slot': slot,
            'resuming': {'episode': 'e1', 'why': why},
          });
      const c1 = LaunchLogin(directory: '/o/.claude-c1', hidden: true);
      Set<LimitsTarget> of(List<AgentSession> rows) =>
          awaitedLimits(rows: rows, logins: [c1, LaunchLogin.shared]);
      expect(of([row('claude', 'c1'), row('claude', 'c1')]), {_c1});
      expect(of([row('claude', null)]), {
        (vendor: AgentVendor.claude, storage: ''),
      });
      expect(of([row('codex', null)]), {codexLimits});
      expect(of([row('claude', 'c9')]), isEmpty);
      expect(of([row('claude', 'c1', why: 'connection')]), isEmpty);
    });
  });

  test('with no helper nobody is asked, and nothing is forgotten', () {
    _run((time) {
      final bench = _Bench(time)..pass(_minute);
      bench.targets = null;
      bench.poller.changed();
      expect(time.pendingTimers, isEmpty);
      bench.pass(_minute);
      bench.targets = [_c1];
      bench.poller.changed();
      expect(bench.times(), [Duration.zero]);
      bench.pass(_minute * 12);
      expect(bench.times(), [Duration.zero, _minute * 14]);
      bench.close();
    });
  });

  test('the targets are the shown logins and what the bar shows', () {
    const c1 = LaunchLogin(directory: '/o/.claude-c1');
    List<LimitsTarget> of({bool claude = true, bool codex = true}) =>
        limitsTargets(
          logins: [c1, LaunchLogin.shared],
          claude: claude,
          codex: codex,
        );
    const LimitsTarget shared = (vendor: AgentVendor.claude, storage: '');
    expect(of(), [_c1, shared, codexLimits]);
    expect(of(claude: false), [codexLimits]);
    expect(of(codex: false), [_c1, shared]);
  });

  test('a target\'s limits are its login\'s in the snapshot', () {
    LoginRateLimits login(String? slot) => LoginRateLimits(
      accountSlot: slot,
      windows: const {},
      receivedAt: _start,
    );
    final shared = login(null);
    final c1 = login(loginWord(_c1.storage));
    final codex = login(null);
    LoginRateLimits? of(LimitsTarget target) =>
        limitsOf(target, claude: [shared, c1], codex: codex);
    expect(of(_c1), same(c1));
    expect(of((vendor: AgentVendor.claude, storage: '')), same(shared));
    expect(of(codexLimits), same(codex));
    expect(of(_c2), isNull);
  });
}
