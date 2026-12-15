import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/compact_block.dart';

/// The signs that move: they move under [SignMotion] and only there, and the
/// system's ask for less motion stills them. Each is drawn round the whole of
/// its cycle, so that every moment of it is painted at least once.
void main() {
  const moving = [
    AgentSign.cup,
    AgentSign.windowed,
    AgentSign.ringing,
    AgentSign.windowedRinging,
    AgentSign.waiting,
    AgentSign.stuck,
    AgentSign.asleep,
  ];

  /// The one cycle every sign moves in.
  const cycle = Duration(seconds: 4);

  Widget signs(
    List<AgentSign> signs, {
    bool motion = true,
    bool less = false,
    Color? accent,
    Brightness brightness = Brightness.light,
  }) {
    final row = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          for (final (index, sign) in signs.indexed)
            AgentMark(sign, key: ValueKey(index), accent: accent),
        ],
      ),
    );
    return Theme(
      data: ThemeData(brightness: brightness),
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: less),
        child: motion ? SignMotion(child: row) : row,
      ),
    );
  }

  /// Whether anything asked for a frame over [time], none being drawn.
  Future<bool> asksForFrames(WidgetTester tester, Duration time) async {
    await tester.binding.delayed(time);
    return tester.binding.hasScheduledFrame;
  }

  /// Waits for the start of the next cycle of [period], which the wall clock
  /// sets for every sign alike.
  Future<void> toCycleStart(WidgetTester tester, Duration period) async {
    final cycle = period.inMicroseconds;
    final into = clock.now().microsecondsSinceEpoch % cycle;
    await tester.binding.delayed(Duration(microseconds: cycle - into));
  }

  /// How many frames the signs ask for over [time], each drawn when asked.
  Future<int> framesOver(WidgetTester tester, Duration time) async {
    var frames = 0;
    for (var ms = 0; ms < time.inMilliseconds; ms++) {
      if (await asksForFrames(tester, const Duration(milliseconds: 1))) {
        frames++;
        await tester.pump();
      }
    }
    return frames;
  }

  testWidgets('a sign that moves runs round its cycle', (tester) async {
    for (final sign in moving) {
      await tester.pumpWidget(signs([sign]));
      var asked = false;
      for (var step = 0; step < 50; step++) {
        asked |= await asksForFrames(tester, cycle ~/ 50);
        await tester.pump();
      }
      expect(asked, isTrue, reason: '$sign');
      expect(tester.takeException(), isNull, reason: '$sign');
    }
  });

  /// By the owner's word of 2026-10-19, «теперь почини анимацию»: the window
  /// held 58% of a core while a robot asked for a frame at every refresh, and
  /// it changes for a quarter of a second in six. Between its moves a sign
  /// asks for nothing. And by his word of the same morning, «сейчас ждущие
  /// двигаются очень редко. сделай один цикл на все значки. допустим раз в 4
  /// сек»: every sign moves at the start of the same four seconds.
  testWidgets('every sign moves at the start of the cycle, and only then', (
    tester,
  ) async {
    for (final sign in moving) {
      await toCycleStart(tester, cycle);
      await tester.pumpWidget(signs([sign]));
      final moved = await framesOver(
        tester,
        const Duration(milliseconds: 1500),
      );
      expect(moved, greaterThan(0), reason: '$sign');
      expect(
        await asksForFrames(tester, const Duration(milliseconds: 2450)),
        isFalse,
        reason: '$sign',
      );
      expect(
        await asksForFrames(tester, const Duration(milliseconds: 100)),
        isTrue,
        reason: '$sign',
      );
    }
  });

  /// By the owner's word of 2026-10-19, «ждущий: антенна перекидывается
  /// в одну сторону вместе со всеми. в другую сторону - на следующем цикле»:
  /// the waiting robot swings over at one beat and back at the next, each a
  /// short swing, and holds between.
  testWidgets('the waiting robot swings once at every beat', (tester) async {
    await toCycleStart(tester, cycle * 2);
    await tester.pumpWidget(signs([AgentSign.waiting]));
    for (var beat = 0; beat < 2; beat++) {
      final swung = await framesOver(tester, const Duration(milliseconds: 700));
      expect(swung, greaterThan(5), reason: 'beat $beat');
      expect(
        await asksForFrames(tester, const Duration(milliseconds: 3250)),
        isFalse,
        reason: 'beat $beat',
      );
      await framesOver(tester, const Duration(milliseconds: 50));
    }
  });

  /// The waiting robot's antenna swings over at one beat and back at the
  /// next, an eight-second cycle; the waiting cup's drop falls at every beat
  /// of four (`periodOf`).
  testWidgets('the waiting cup drips once at every beat', (tester) async {
    await toCycleStart(tester, cycle);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SignStyleScope(
          style: SignStyle.cups,
          child: SignMotion(child: const AgentMark(AgentSign.waiting)),
        ),
      ),
    );
    for (var beat = 0; beat < 2; beat++) {
      // The drop's window is 0.32 of the beat: 1.28 s.
      final dripped = await framesOver(
        tester,
        const Duration(milliseconds: 1350),
      );
      expect(dripped, greaterThan(5), reason: 'beat $beat');
      expect(
        await asksForFrames(tester, const Duration(milliseconds: 2550)),
        isFalse,
        reason: 'beat $beat',
      );
      await framesOver(tester, const Duration(milliseconds: 100));
    }
  });

  /// By the owner's word of 2026-10-19, «я вижу, что ждущие двигаются не
  /// одновременно ... давай сделаем, чтобы движение у всех значков было
  /// в одно время»: each row had a phase of its own, and each sign counted its
  /// cycle from when it came. A sign that comes later joins the others' beat,
  /// and two move in the frames of one.
  testWidgets('signs of a kind move at once', (tester) async {
    await toCycleStart(tester, cycle);
    await tester.pumpWidget(signs([AgentSign.waiting]));
    final one = await framesOver(tester, cycle);

    await tester.binding.delayed(const Duration(milliseconds: 1700));
    await tester.pumpWidget(signs([AgentSign.waiting, AgentSign.waiting]));
    final two = await framesOver(tester, cycle);

    expect(one, greaterThan(10));
    expect(two, inInclusiveRange(one - 2, one + 2));
  });

  /// «сделай один цикл на все значки»: the signs of every kind move in the
  /// frames of the one that moves longest.
  testWidgets('signs of every kind move at once', (tester) async {
    await toCycleStart(tester, cycle);
    await tester.pumpWidget(signs([AgentSign.ringing]));
    final one = await framesOver(tester, cycle);

    await tester.pumpWidget(signs(moving));
    final all = await framesOver(tester, cycle);

    expect(one, greaterThan(20));
    expect(all, inInclusiveRange(one - 2, one + 2));
  });

  /// By the owner's word of 2026-10-19, «верни волны призывающему значку,
  /// когда он в покое»: the rings of a call stand lit between the beats and
  /// dim twice at the start of each. That morning he had them gone at rest,
  /// «у призывающего в спокойном режиме убери волны», and took it back.
  testWidgets('the rings of a call stay lit at rest and dim as they flash', (
    tester,
  ) async {
    const accent = Color(0xFF3D8BFD);
    RenderObject robot() => tester.renderObject(
      find.descendant(
        of: find.byType(AgentMark),
        matching: find.byType(CustomPaint),
      ),
    );
    Widget ringing({bool motion = true}) =>
        signs([AgentSign.ringing], motion: motion, accent: accent);

    await tester.pumpWidget(ringing(motion: false));
    expect(robot(), paints..arc(color: accent));

    await toCycleStart(tester, cycle);
    await tester.pumpWidget(ringing());
    // A fifth of a second in, both rings in their first dimming: the clock
    // ticks on fifty milliseconds, so the last frame drawn is at 200.
    await framesOver(tester, const Duration(milliseconds: 230));
    expect(robot(), isNot(paints..arc(color: accent)));
    expect(robot(), paints..arc());

    await framesOver(tester, const Duration(milliseconds: 1800));
    expect(
      robot(),
      paints
        ..arc(color: accent)
        ..arc(color: accent),
    );
  });

  /// By the owner's word of 2026-10-24, «резко открывает один глаз
  /// и медленно его закрывает - проснулся и уходит снова в сон»: a moment
  /// into the beat the sleeping robot's left eye stands open, its right one
  /// shut, and a second and a half into it both are shut again.
  for (final ground in Brightness.values) {
    testWidgets('the sleeping robot opens one eye and lets it shut, '
        'on a ${ground.name} ground', (tester) async {
      RenderObject sign() => tester.renderObject(
        find.descendant(
          of: find.byType(AgentMark),
          matching: find.byType(CustomPaint),
        ),
      );
      // Above each shut eye's slit, where an open eye is: a hole in the solid
      // head on a dark ground, and on a light one a solid eye in the outlined
      // head.
      const left = Offset(113, 128), right = Offset(167, 128);
      final opened = ground == Brightness.dark
          ? (paints..path(includes: [right], excludes: [left]))
          : (paints..path(includes: [left], excludes: [right]));
      final shut = ground == Brightness.dark
          ? (paints..path(includes: [left, right]))
          : (paints..path(excludes: [left, right]));

      await toCycleStart(tester, cycle);
      await tester.pumpWidget(signs([AgentSign.asleep], brightness: ground));
      await framesOver(tester, const Duration(milliseconds: 200));
      expect(sign(), opened);

      await framesOver(tester, const Duration(milliseconds: 1100));
      expect(sign(), shut);
    });
  }

  test('a sign rests until the next of its moves', () {
    expect(signRest(AgentSign.cup, 0.03), 0);
    expect(signRest(AgentSign.cup, 0.5), closeTo(0.5, 1e-9));
    expect(signRest(AgentSign.ringing, 0.2), 0);
    expect(signRest(AgentSign.ringing, 0.5), closeTo(0.5, 1e-9));
    expect(signRest(AgentSign.windowedRinging, 0.6), closeTo(0.4, 1e-9));
    expect(signRest(AgentSign.waiting, 0.05), 0);
    expect(signRest(AgentSign.waiting, 0.1), closeTo(0.4, 1e-9));
    expect(signRest(AgentSign.waiting, 0.55), 0);
    expect(signRest(AgentSign.waiting, 0.75), closeTo(0.25, 1e-9));
    expect(signRest(AgentSign.stuck, 0.3), closeTo(0.7, 1e-9));
    expect(signRest(AgentSign.cup, 0.1), 0);
    expect(signRest(AgentSign.cup, 0.15), closeTo(0.85, 1e-9));
    expect(signRest(AgentSign.cup, 0.2), closeTo(0.8, 1e-9));
    expect(signRest(AgentSign.asleep, 0.2), 0);
    expect(signRest(AgentSign.asleep, 0.4), closeTo(0.6, 1e-9));
  });

  testWidgets('a sign at rest has no clock', (tester) async {
    await tester.pumpWidget(
      signs([AgentSign.shell, AgentSign.ended, AgentSign.plus]),
    );
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);
  });

  /// The cups stand still where the robots do, and the Sleep block's cups
  /// stand still where its robots do not: the ended cup upside down and the
  /// block's modes have no move of their own.
  testWidgets('the ended cup and the Sleep block\'s cups have no clock', (
    tester,
  ) async {
    await tester.pumpWidget(
      SignStyleScope(
        style: SignStyle.cups,
        child: signs([
          AgentSign.ended,
          AgentSign.unwatched,
          AgentSign.robot,
          AgentSign.robotAsleep,
          AgentSign.robotStaring,
          AgentSign.lid,
        ]),
      ),
    );
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);

    // The same row with a cup at work does ask: the case can see a clock.
    await tester.pumpWidget(
      SignStyleScope(
        style: SignStyle.cups,
        child: signs([AgentSign.ended, AgentSign.cup]),
      ),
    );
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 5)), isTrue);
  });

  testWidgets('nothing moves outside SignMotion', (tester) async {
    await tester.pumpWidget(signs(moving, motion: false));
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);
  });

  testWidgets('nothing moves when the system asks for less', (tester) async {
    await tester.pumpWidget(signs(moving, less: true));
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);
  });

  /// By the owner's word of 2026-10-20, «значок робота в карточке агента
  /// анимируется. это не нужно»: a button says what a press does, and a
  /// blinking one in the card only drew the eye from the words.
  testWidgets('nothing moves on a card\'s buttons', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SignMotion(
          child: Material(
            child: CardActions(
              children: [
                for (final sign in moving)
                  RowAction.sign(
                    act: null,
                    sign: AgentMark(sign),
                    tooltip: '$sign',
                    onPressed: () {},
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);
  });

  testWidgets('a hidden sign asks for nothing', (tester) async {
    await tester.pumpWidget(
      TickerMode(enabled: false, child: signs([AgentSign.ringing])),
    );
    await tester.pump();
    expect(await asksForFrames(tester, const Duration(seconds: 30)), isFalse);
  });

  /// By the owner's word of 2026-10-18, on the panel's warning that saqlume
  /// held 57% of a core for three hours: a sign's clock repaints it at every
  /// frame, and with no boundary of its own it took everything around it
  /// along — the whole window, the console in it too.
  testWidgets('a sign that moves repaints itself alone', (tester) async {
    final beside = _CountingPainter();
    await toCycleStart(tester, cycle);
    await tester.pumpWidget(
      SignMotion(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              CustomPaint(size: const Size.square(16), painter: beside),
              const AgentMark(AgentSign.cup),
            ],
          ),
        ),
      ),
    );
    final painted = beside.paints;

    // Through the robot's blink.
    for (var step = 0; step < 10; step++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(beside.paints, painted);
  });

  test('a cup moves in the windows of the motion the owner was shown', () {
    expect(signRest(AgentSign.cup, 0.25, style: SignStyle.cups), 0);
    expect(signRest(AgentSign.cup, 0.25), greaterThan(0)); // the robot rests
    expect(signRest(AgentSign.waiting, 0.3, style: SignStyle.cups), 0);
    expect(signRest(AgentSign.asleep, 0.29, style: SignStyle.cups), 0);
    // The job's cup steams as the cup at work does, past the robot's window.
    expect(signRest(AgentSign.windowed, 0.25, style: SignStyle.cups), 0);
    expect(signRest(AgentSign.windowed, 0.25), greaterThan(0));
    expect(signRest(AgentSign.windowedRinging, 0.25, style: SignStyle.cups), 0);
    // The stuck cup breaks up when the stuck robot does, and rests with it.
    for (final moment in [0.0, 0.1, 0.24, 0.25, 0.3, 0.6, 0.99]) {
      expect(
        signRest(AgentSign.stuck, moment, style: SignStyle.cups),
        signRest(AgentSign.stuck, moment),
        reason: '$moment',
      );
    }
    expect(signRest(AgentSign.stuck, 0.1, style: SignStyle.cups), 0);
    expect(signRest(AgentSign.stuck, 0.3, style: SignStyle.cups), 0.7);
  });

  testWidgets('a still card keeps the cup, and its steam', (tester) async {
    const steam = Color(0xFF7FB3FF);
    RenderObject mark() => tester.renderObject(
      find.descendant(
        of: find.byType(AgentMark),
        matching: find.byType(CustomPaint),
      ),
    );
    Widget card(SignStyle style) => Directionality(
      textDirection: TextDirection.ltr,
      child: SignStyleScope(
        style: style,
        child: SignMotion.still(
          child: const AgentMark(AgentSign.cup, steam: steam),
        ),
      ),
    );
    await tester.pumpWidget(card(SignStyle.cups));
    // The cursor is cut out first; the steam is the line after it.
    expect(
      mark(),
      paints
        ..line()
        ..line(color: steam),
    );
    await tester.pumpWidget(card(SignStyle.robots));
    // The robot itself, its antenna, knob and face, where a mark that drew
    // nothing would pass a bare «no steam»; the cup draws no circle.
    expect(
      mark(),
      paints
        ..line()
        ..circle()
        ..path(),
    );
    expect(
      mark(),
      isNot(
        paints..something(
          (_, arguments) => arguments.any(
            (part) =>
                part is Paint && part.color.toARGB32() == steam.toARGB32(),
          ),
        ),
      ),
    );
  });

  /// The moving cup is painted by a sign of its own, which hands the steam on
  /// again; the rows of the panel in tests stand still and do not see it.
  testWidgets('a moving cup keeps its steam', (tester) async {
    const steam = Color(0xFF7FB3FF);
    await toCycleStart(tester, cycle);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SignStyleScope(
          style: SignStyle.cups,
          child: SignMotion(
            child: const AgentMark(AgentSign.cup, steam: steam),
          ),
        ),
      ),
    );
    // Halfway through the beat the steam is down and whole.
    await tester.binding.delayed(cycle ~/ 2);
    await tester.pump();
    expect(
      tester.renderObject(
        find.descendant(
          of: find.byType(AgentMark),
          matching: find.byType(CustomPaint),
        ),
      ),
      paints
        ..line()
        ..line(color: steam),
    );
  });

  // The owner, 2026-10-29: «у stuck сделай серым пар как у cup».
  testWidgets('the stuck cup steams in the steam colour', (tester) async {
    const steam = Color(0xFF7FB3FF);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SignStyleScope(
          style: SignStyle.cups,
          child: SignMotion.still(
            child: const AgentMark(AgentSign.stuck, steam: steam),
          ),
        ),
      ),
    );
    expect(
      tester.renderObject(
        find.descendant(
          of: find.byType(AgentMark),
          matching: find.byType(CustomPaint),
        ),
      ),
      paints
        ..line(color: steam)
        ..line(color: steam),
    );
  });

  // The owner, 2026-10-29: «чашка выгруженной сессии - пусть будет такая же,
  // как ждущая, только тусклая». The dull colours come from the row.
  testWidgets('the unloaded cup is the waiting one, its drop and all', (
    tester,
  ) async {
    const drop = Color(0xFF7FB3FF);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SignStyleScope(
          style: SignStyle.cups,
          child: SignMotion.still(
            child: const AgentMark(AgentSign.asleep, accent: drop),
          ),
        ),
      ),
    );
    expect(
      tester.renderObject(
        find.descendant(
          of: find.byType(AgentMark),
          matching: find.byType(CustomPaint),
        ),
      ),
      // The body, the handle and the prompt, then the drop.
      paints
        ..path()
        ..path()
        ..path()
        ..path(color: drop),
    );
    // The drop's window, 0.32 of the beat, as the waiting cup's.
    expect(signRest(AgentSign.asleep, 0.31, style: SignStyle.cups), 0);
  });
}

class _CountingPainter extends CustomPainter {
  var paints = 0;

  @override
  void paint(Canvas canvas, Size size) => paints++;

  @override
  bool shouldRepaint(_CountingPainter old) => false;
}
