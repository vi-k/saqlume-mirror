import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/limit_pace.dart';
import 'package:saqlume/core/model/rate_limits.dart';

/// On the case's clock, `TZ=UTC`: a day below is the day as it is written.
void main() {
  const five = RateLimitWindowKind.fiveHour;
  const week = RateLimitWindowKind.sevenDay;

  /// Five hours from ten in the morning to three in the afternoon.
  final noon = DateTime.utc(2027, 1, 2, 12);
  final three = DateTime.utc(2027, 1, 2, 15);

  /// A week from Monday the 4th at noon to Monday the 11th.
  final begun = DateTime.utc(2027, 1, 4, 12);
  final over = DateTime.utc(2027, 1, 11, 12);

  LimitPace? pace(
    double used,
    RateLimitWindowKind kind, {
    required DateTime? resets,
    required DateTime readAt,
    DateTime? now,
  }) => limitPace(
    RateLimitWindow(usedPercentage: used, resetsAt: resets),
    kind,
    readAt: readAt,
    now: now ?? readAt,
  );

  /// The five hours read at noon, two of them passed.
  LimitPace? atNoon(double used, {DateTime? now}) =>
      pace(used, five, resets: three, readAt: noon, now: now);

  test('says when the rest goes at the pace of the window so far', () {
    // 80% in two hours: the last 20 in half an hour.
    expect(
      atNoon(80),
      LimitRunsOut(
        at: DateTime.utc(2027, 1, 2, 12, 30),
        named: DateTime.utc(2027, 1, 2, 12, 30),
      ),
    );
    // 50% in two days: the other half in two more.
    final out = pace(
      50,
      week,
      resets: over,
      readAt: begun.add(const Duration(days: 2)),
    );
    expect(out, isA<LimitRunsOut>());
    expect((out! as LimitRunsOut).at, DateTime.utc(2027, 1, 8, 12));
    expect((out as LimitRunsOut).byDay, isTrue);
  });

  test('says how much is used by the reset when it lasts', () {
    // 20% in two hours of five.
    expect(atNoon(20), const LimitLasts(50));
    // At the very reset it lasts: 40% in two hours are 100 in five, which is
    // never said of a limit that lasts.
    expect(atNoon(40), const LimitLasts(99));
  });

  test('goes by the moment the number was read, not by now', () {
    expect(atNoon(80, now: noon.add(const Duration(minutes: 20))), atNoon(80));
  });

  test('says nothing with nothing used or nothing left', () {
    expect(atNoon(0), isNull);
    expect(atNoon(0.4), isNull, reason: 'said as 0%');
    expect(atNoon(100), isNull);
    expect(atNoon(99.6), isNull, reason: 'said as 100%');
    LimitPace? ofWeek(double used) => pace(
      used,
      week,
      resets: over,
      readAt: begun.add(const Duration(days: 2)),
    );
    expect(ofWeek(0.4), isNull);
    expect(ofWeek(0.5), isNotNull);
    expect(ofWeek(99.4), isNotNull);
    expect(ofWeek(99.5), isNull);
  });

  test('says nothing of a window not begun, or past its reset', () {
    expect(pace(50, five, resets: null, readAt: noon), isNull);
    expect(pace(50, five, resets: three, readAt: three), isNull);
    expect(atNoon(20, now: three), isNull);
    expect(
      atNoon(20, now: three.subtract(const Duration(seconds: 1))),
      isNotNull,
    );
  });

  test('waits for an hour of the five and a day of the week', () {
    LimitPace? after(Duration passed, RateLimitWindowKind kind) =>
        switch (kind) {
          RateLimitWindowKind.fiveHour => pace(
            10,
            kind,
            resets: three,
            readAt: DateTime.utc(2027, 1, 2, 10).add(passed),
          ),
          RateLimitWindowKind.sevenDay => pace(
            10,
            kind,
            resets: over,
            readAt: begun.add(passed),
          ),
        };
    expect(after(const Duration(minutes: 59), five), isNull);
    expect(after(const Duration(hours: 1), five), isNotNull);
    expect(after(const Duration(hours: 23), week), isNull);
    expect(after(const Duration(days: 1), week), isNotNull);
  });

  test('names five hours to five minutes, and goes at the earlier of the '
      'named and the true moment', () {
    // 70% in two hours: 30 in 51 minutes 26 seconds, said as 12:50.
    final down = atNoon(70)! as LimitRunsOut;
    expect(down.named, DateTime.utc(2027, 1, 2, 12, 50));
    expect(down.goesAt, down.named);
    expect(atNoon(70, now: down.goesAt), isNull);
    expect(
      atNoon(70, now: down.goesAt.subtract(const Duration(seconds: 1))),
      down,
    );
    // 72%: 46 minutes 40 seconds, 12:45; 71%: 49 minutes, 12:50.
    final up = atNoon(71)! as LimitRunsOut;
    expect(up.named, DateTime.utc(2027, 1, 2, 12, 50));
    expect(up.goesAt, up.at, reason: 'the true one is before it');
    expect(atNoon(71, now: up.at), isNull);
  });

  test('says nothing of an end said as the reset itself', () {
    // 40.2% in two hours: the rest in 2:58:30, 14:58:30, said as 15:00.
    expect(atNoon(40.2), isNull);
    expect(atNoon(41), isA<LimitRunsOut>());
    // A week's end on the day of its reset, before its hour.
    final readAt = begun.add(const Duration(days: 5));
    expect(pace(72, week, resets: over, readAt: readAt), isNull);
    expect(pace(80, week, resets: over, readAt: readAt), isA<LimitRunsOut>());
  });

  test('a week\'s end stands through its day till the moment itself', () {
    final readAt = begun.add(const Duration(days: 2));
    final at = DateTime.utc(2027, 1, 8, 12);
    LimitPace? on(DateTime now) =>
        pace(50, week, resets: over, readAt: readAt, now: now);
    expect(on(at.subtract(const Duration(minutes: 1))), isNotNull);
    expect(on(at), isNull);
  });
}
