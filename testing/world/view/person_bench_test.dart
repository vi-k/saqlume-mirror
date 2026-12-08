import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/view/person_bench.dart';
import 'package:saqlume/world/view/person_gait.dart';
import 'package:saqlume/world/view/person_motion.dart';

void main() {
  testWidgets('a ninety degree turn is immediate and leaves the map fixed', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(home: PersonBench(mapScale: 2, onClose: () {})),
    );
    PersonBenchPainter painter() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PersonBenchPainter>()
        .single;
    await t.pump(const Duration(milliseconds: 100));
    final distance = painter().time.value.distance;
    final view = painter().dir;
    await t.tap(find.byKey(const Key('person-bench-right90')));
    await t.pump();
    var sawTurn = false;
    PersonFrame? frame;
    for (var i = 0; i < 80; i++) {
      await t.pump(const Duration(milliseconds: 25));
      final p = painter();
      final moment = p.time.value;
      final map = PersonBenchPainter.pathPoint(distance, 0);
      frame = p.gaits[0]!.at(
        map: map,
        ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
        seconds: moment.seconds,
        moving: false,
        dir: 1,
        heading: p.facingHeading,
      );
      sawTurn |= frame.motion!.state == PersonMotionState.turn;
      expect(moment.distance, distance);
      expect(p.dir, view);
      expect(frame.motion!.heading, closeTo(1.5707963267948966, 1e-8));
    }
    expect(sawTurn, isFalse);
    expect(frame!.motion!.heading, closeTo(1.5707963267948966, .02));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('turning the view on pause preserves the sampled motion frame', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(home: PersonBench(mapScale: 2, onClose: () {})),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byKey(const Key('person-bench-pause')));
    await t.pump();
    PersonBenchPainter painter() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PersonBenchPainter>()
        .single;
    PersonFrame sample() {
      final p = painter();
      final moment = p.time.value;
      final map = PersonBenchPainter.pathPoint(moment.distance, 0);
      return p.gaits[0]!.at(
        map: map,
        ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
        seconds: moment.seconds,
      );
    }

    final before = sample();
    await t.tap(find.byKey(const Key('person-bench-turn')));
    await t.pump();
    expect(sample(), same(before));
    await t.pumpWidget(const SizedBox());
  });
  test('the inspection path turns without reversing velocity in one frame', () {
    for (var dir = 0; dir < 4; dir++) {
      final a = PersonBenchPainter.pathPoint(1.99, dir);
      final b = PersonBenchPainter.pathPoint(2, dir);
      final c = PersonBenchPainter.pathPoint(2.01, dir);
      final incoming = (b - a) / (b - a).distance;
      final outgoing = (c - b) / (c - b).distance;
      expect(
        incoming.dx * outgoing.dx + incoming.dy * outgoing.dy,
        greaterThan(.95),
      );
    }
  });
  test('phase captions describe actual contacts during a mode transition', () {
    final gait = PersonGait(.4);
    gait.at(map: Offset.zero, ground: Offset.zero, seconds: 0, running: true);
    final changed = gait.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    expect(changed.feet.every((f) => !f.planted), isTrue);
    expect(
      PersonBenchPainter.phaseLabel(changed, PersonBenchMode.walk),
      'Полёт',
    );
    expect(
      PersonBenchPainter.phaseLabel(changed, PersonBenchMode.stand),
      'Завершение шага',
    );
  });

  testWidgets('bench pauses, respects hidden windows and exits with Escape', (
    t,
  ) async {
    final visible = ValueNotifier(true);
    var closed = 0;
    await t.pumpWidget(
      MaterialApp(
        home: PersonBench(
          mapScale: 2,
          windowInSight: visible,
          onClose: () => closed++,
        ),
      ),
    );
    PersonBenchPainter painter() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PersonBenchPainter>()
        .single;
    await t.pump(const Duration(milliseconds: 100));
    final moving = painter().time.value;
    await t.pump(const Duration(milliseconds: 100));
    expect(painter().time.value.distance, greaterThan(moving.distance));
    await t.tap(find.byKey(const Key('person-bench-pause')));
    await t.pump();
    final paused = painter().time.value;
    await t.pump(const Duration(seconds: 1));
    expect(painter().time.value, same(paused));
    await t.tap(find.byKey(const Key('person-bench-pause')));
    await t.pump();
    visible.value = false;
    final hidden = painter().time.value;
    await t.pump(const Duration(seconds: 1));
    expect(painter().time.value, same(hidden));
    visible.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(painter().time.value.seconds, greaterThan(hidden.seconds));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(closed, 1);
    await t.pumpWidget(const SizedBox());
    visible.dispose();
  });

  testWidgets('frame advance freezes the board and exposes the skeleton', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(home: PersonBench(mapScale: 2, onClose: () {})),
    );
    PersonBenchPainter painter() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PersonBenchPainter>()
        .single;
    await t.pump(const Duration(milliseconds: 100));
    final before = painter().time.value;
    await t.tap(find.byKey(const Key('person-bench-frame')));
    await t.pump();
    expect(
      painter().time.value.seconds,
      closeTo(before.seconds + 1 / 30, 1e-8),
    );
    expect(painter().time.value.distance, greaterThan(before.distance));
    final frozen = painter().time.value;
    await t.pump(const Duration(seconds: 1));
    expect(painter().time.value, same(frozen));
    await t.tap(find.byKey(const Key('person-bench-skeleton')));
    await t.pump();
    expect(painter().skeleton, isTrue);
    expect(painter().time.value, same(frozen));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('controls fit a narrow window and stopping keeps the location', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(home: PersonBench(mapScale: 2, onClose: () {})),
    );
    await t.pump(const Duration(milliseconds: 100));
    PersonBenchPainter painter() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PersonBenchPainter>()
        .single;
    await t.tap(find.byKey(const Key('person-bench-stand')));
    await t.pump();
    final stopped = painter().time.value.distance;
    await t.pump(const Duration(milliseconds: 200));
    expect(painter().time.value.distance, stopped);
    await t.tap(find.byKey(const Key('person-bench-run')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(painter().time.value.distance, greaterThan(stopped));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
