import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import 'md_grid_helpers.dart';

/// Task 445: a table wider than the view follows the fingers on the
/// trackpad sideways, one axis a gesture, coasts after them, and stays where
/// it was scrolled when a new text comes.
void main() {
  final grid = find.byType(MdGridView);
  final links = ConsoleLinks(
    opener: const _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );

  String table({int columns = 40, int rows = 3, String first = 'c0'}) => [
    '| $first | ${[for (var i = 1; i < columns; i++) 'c$i'].join(' | ')} |',
    '|${List.filled(columns, '---').join('|')}|',
    for (var r = 0; r < rows; r++)
      '| ${[for (var i = 0; i < columns; i++) 'v$i'].join(' | ')} |',
  ].join('\n');
  final below = [for (var i = 0; i < 80; i++) 'line $i'].join('\n\n');

  /// Not in the window's corner: an event's localPan has the view's place in
  /// it there alone (task 442).
  Future<void> show(
    WidgetTester tester,
    String text, {
    List<MdFrame> frames = const [],
    int Function(int source)? moved,
    bool followEnd = false,
    MdLook look = MdLook.text,
    double width = 600,
  }) async {
    tester.view
      ..physicalSize = const Size(1000, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Padding(
            padding: const EdgeInsets.only(left: 150, top: 90),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 400,
                child: MdGridView(
                  text: text,
                  look: look,
                  links: links,
                  frames: frames,
                  moved: moved,
                  followEnd: followEnd,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ScrollPosition page(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)),
      )
      .position;
  double at(WidgetTester tester, [int node = 0]) =>
      mdGridUnder(tester, grid).sidewaysOf(node);
  double most(WidgetTester tester, [int node = 0]) {
    final render = mdGridUnder(tester, grid);
    return render.widthOf(node) - render.textWidth;
  }

  /// Over the first lines of the grid.
  Offset over(WidgetTester tester) =>
      tester.getTopLeft(grid) + const Offset(200, 30);

  var time = Duration.zero;
  setUp(() => time = Duration.zero);

  /// Moves the fingers [way] from where they came down, 8 ms later.
  Future<void> move(WidgetTester tester, TestGesture pad, Offset way) =>
      pad.panZoomUpdate(
        over(tester),
        pan: way,
        timeStamp: time += const Duration(milliseconds: 8),
      );

  /// Fingers down and moved by [steps], each the way since they came down,
  /// 8 ms and a frame apart.
  Future<TestGesture> pan(WidgetTester tester, List<Offset> steps) async {
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(over(tester), timeStamp: time);
    for (final step in steps) {
      await move(tester, pad, step);
      await tester.pump(const Duration(milliseconds: 8));
    }
    return pad;
  }

  testWidgets('goes level with the fingers, the page still', (tester) async {
    await show(tester, '${table()}\n\n$below');
    final pad = await pan(tester, const [Offset(-10, 4), Offset(-30, 8)]);
    expect(at(tester), 30, reason: 'all the way since the fingers came down');
    await move(tester, pad, const Offset(-35, 60));
    await tester.pump();
    expect(at(tester), 35, reason: 'the axis is chosen once');
    await move(tester, pad, const Offset(-15, 60));
    await tester.pump();
    expect(at(tester), 15, reason: 'and back');
    expect(page(tester).pixels, 0);
    await pad.panZoomEnd(timeStamp: time);
  });

  // Each step was counted from what the last frame drew.
  testWidgets('two steps between two frames add up', (tester) async {
    await show(tester, table());
    final pad = await pan(tester, const [Offset(-30, 0)]);
    await move(tester, pad, const Offset(-40, 0));
    await move(tester, pad, const Offset(-50, 0));
    await tester.pump();
    expect(at(tester), 50);
    await pad.panZoomEnd(timeStamp: time);
  });

  testWidgets('a gesture up scrolls the page alone, as far as over plain '
      'text', (tester) async {
    final went = <double>[];
    for (final text in [below, '${table()}\n\n$below']) {
      await tester.pumpWidget(const SizedBox());
      await show(tester, text);
      final pad = await pan(tester, const [Offset(-13, -11)]);
      if (text != below) {
        expect(page(tester).pixels, 0, reason: 'leans sideways');
      }
      for (final y in [-25.0, -45.0, -65.0]) {
        await move(tester, pad, Offset(-13, y));
        await tester.pump();
      }
      went.add(page(tester).pixels);
      await move(tester, pad, const Offset(-90, -66));
      await tester.pump();
      if (text != below) {
        expect(at(tester), 0, reason: 'the axis is chosen once');
      }
      await pad.panZoomEnd(timeStamp: time);
      await tester.pumpAndSettle();
    }
    expect(went.first, greaterThan(50));
    expect(went.last, went.first);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('flicked', () {
    Future<void> flick(WidgetTester tester, {double by = -12}) async {
      final pad = await pan(tester, [
        for (var i = 1; i <= 8; i++) Offset(by * i, by.abs() * i / 3),
      ]);
      await pad.panZoomEnd(timeStamp: time += const Duration(milliseconds: 8));
      await tester.pump();
    }

    testWidgets('coasts and comes to rest, the page not flung', (tester) async {
      await show(tester, '${table(columns: 400)}\n\n$below');
      await flick(tester);
      final left = at(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(at(tester), greaterThan(left + 20));
      await tester.pumpAndSettle();
      expect(at(tester), lessThan(most(tester)));
      expect(page(tester).pixels, 0);
      // The page is let go after it: the next gesture down is its own.
      final pad = await pan(tester, const [Offset(0, -30), Offset(0, -60)]);
      expect(page(tester).pixels, greaterThan(50));
      await pad.panZoomEnd(timeStamp: time);
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("stops at the table's end", (tester) async {
      await show(tester, table(columns: 90));
      for (var i = 0; i < 4; i++) {
        await flick(tester, by: -60);
        await tester.pumpAndSettle();
      }
      expect(at(tester), most(tester));
      await flick(tester, by: 60);
      await tester.pump(const Duration(milliseconds: 16));
      expect(at(tester), lessThan(most(tester)), reason: 'and back');
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    for (final (name, stop) in <(String, Future<void> Function(WidgetTester))>[
      (
        'a press',
        (tester) async {
          final press = await tester.startGesture(
            over(tester),
            kind: PointerDeviceKind.mouse,
          );
          await press.up();
        },
      ),
      (
        'fingers put on the trackpad',
        (tester) async => tester.binding.handlePointerEvent(
          PointerScrollInertiaCancelEvent(position: over(tester)),
        ),
      ),
      (
        'a gesture',
        (tester) async {
          final pad = await pan(tester, const []);
          await pad.panZoomEnd(timeStamp: time);
        },
      ),
    ]) {
      testWidgets('$name stops it', (tester) async {
        await show(tester, table(columns: 400));
        await flick(tester);
        await tester.pump(const Duration(milliseconds: 50));
        await stop(tester);
        await tester.pump();
        final held = at(tester);
        expect(held, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 100));
        expect(at(tester), held);
        await tester.pumpAndSettle();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets('coasts on in a new text', (tester) async {
      final wide = table(columns: 400);
      await show(tester, wide);
      await flick(tester);
      await show(tester, '$wide\n\nan entry more');
      final before = at(tester);
      expect(before, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 50));
      expect(at(tester), greaterThan(before));
      await show(tester, 'no table');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('a new text', () {
    Future<void> slide(WidgetTester tester) async {
      final pad = await pan(tester, const [Offset(-50, 0)]);
      await pad.panZoomEnd(timeStamp: time);
      await tester.pumpAndSettle();
      expect(at(tester), 50);
    }

    testWidgets('keeps the table where it is, written on or with more under '
        'it', (tester) async {
      await show(tester, table());
      await slide(tester);
      await show(tester, table(rows: 4));
      expect(at(tester), 50, reason: 'a row more');
      await show(tester, '${table(rows: 4)}\n\nmore');
      expect(at(tester), 50, reason: 'an entry more');
    });

    testWidgets('keeps it where the text over it grew, and lets another go', (
      tester,
    ) async {
      final text = table();
      await show(tester, text);
      await slide(tester);
      await show(tester, 'over\n\n$text', moved: (source) => source + 6);
      expect(at(tester, 1), 50);
      await show(
        tester,
        'over\n\n${table(first: 'other')}',
        moved: (source) => source,
      );
      expect(at(tester, 1), 0);
    });

    testWidgets('goes on under the fingers', (tester) async {
      await show(tester, table());
      final pad = await pan(tester, const [Offset(-30, 0)]);
      await show(tester, '${table()}\n\nmore');
      await move(tester, pad, const Offset(-45, 0));
      await tester.pump();
      expect(at(tester), 45);
      await pad.panZoomEnd(timeStamp: time);
    });

    // Asked about, the table was measured before its frame's aside was
    // counted for, and all the text up to it was counted at each new entry.
    testWidgets('counts no more of a long text for a table far up it', (
      tester,
    ) async {
      // Its long cell is a third of what the aside leaves of the view.
      final entries = [
        table(first: 'word ' * 30),
        for (var i = 0; i < 300; i++) 'entry $i ${'word ' * 20}',
      ];
      (String, List<MdFrame>) of(List<String> entries) {
        final frames = <MdFrame>[];
        var at = 0;
        for (final entry in entries) {
          frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
          at += entry.length + 2;
        }
        return (entries.join('\n\n'), frames);
      }

      final (text, frames) = of(entries);
      await show(tester, text, frames: frames, followEnd: true);
      Future<void> countAll() async {
        final layout = mdGridUnder(tester, grid).mdLayout!;
        for (var i = 0; i < 2000 && !layout.complete; i++) {
          await tester.pump(Duration.zero);
        }
        await tester.pump();
        expect(layout.complete, isTrue);
      }

      await countAll();
      List<String> drawn() {
        final layout = mdGridUnder(tester, grid).mdLayout!;
        return [
          for (var i = 0; i < layout.firstLineOf(1); i++) layout.line(i).text,
        ];
      }

      final before = drawn();
      page(tester).jumpTo(0);
      await tester.pump();
      await slide(tester);
      page(tester).jumpTo(page(tester).maxScrollExtent);
      await tester.pump();

      final (next, more) = of([...entries, 'one more']);
      await show(tester, next, frames: more, followEnd: true);
      expect(mdGridUnder(tester, grid).mdLayout!.countedAt(0), isFalse);
      await countAll();
      expect(at(tester), 50, reason: 'where it was, once counted');
      expect(drawn(), before);
    });
  });

  // Its first lines are the picture's place, no wider than the view.
  testWidgets("a table under its entry's picture goes to its end", (
    tester,
  ) async {
    await show(
      tester,
      table(),
      frames: const [MdFrame(start: 0, mark: '⏺', aside: '10:00', room: 4)],
    );
    expect(most(tester), greaterThan(100));
    final pad = await pan(tester, const [Offset(-90, 0), Offset(-9000, 0)]);
    expect(at(tester), most(tester));
    await pad.panZoomEnd(timeStamp: time);
  });

  for (final (where, frames) in [
    ('', <MdFrame>[]),
    (
      ' of an entry',
      const [MdFrame(start: 0, mark: '⏺', aside: '10:00', room: 4)],
    ),
  ]) {
    testWidgets('a strip under a table$where goes from its left frame to its '
        'right one', (tester) async {
      await show(tester, '${table(rows: 1)}\n\nmore', frames: frames);
      final render = mdGridUnder(tester, grid);
      final layout = render.mdLayout!;
      const node = 0;
      final row = [
        for (var i = 0; i < layout.firstLineOf(node + 1); i++)
          if (layout.line(i).text.contains('└')) i,
      ].single;
      final line = layout.line(row);
      final cell = render.cellSize;
      double corner(String glyph) =>
          render.left -
          render.sidewaysOf(node) +
          (line.columns[line.text.indexOf(glyph)] + 0.5) * cell.width;
      final strip = _strips(render).single;
      expect(strip.left, moreOrLessEquals(corner('└'), epsilon: 0.51));
      expect(strip.height, 4);
      expect(strip.bottom, moreOrLessEquals((row + 1) * cell.height - 1));
      final way = most(tester, node);
      final pad = await pan(tester, const [Offset(-90, 0), Offset(-9000, 0)]);
      expect(at(tester, node), way);
      final end = _strips(render).single;
      expect(end.right, moreOrLessEquals(corner('┘'), epsilon: 0.51));
      // As much of its way as the view shows of the table.
      expect(
        end.width / (end.right - strip.left),
        moreOrLessEquals(render.textWidth / render.widthOf(node)),
      );
      await pad.panZoomEnd(timeStamp: time);
    });
  }

  testWidgets('no strip under a table that fits, nor in the source', (
    tester,
  ) async {
    await show(tester, table(columns: 3));
    final render = mdGridUnder(tester, grid);
    expect(_strips(render), isEmpty, reason: 'the table fits');
    await show(tester, table(), look: MdLook.source);
    expect(render.mdLayout!.sideways(0), isTrue);
    expect(_strips(render), isEmpty, reason: 'the source');
  });
}

/// The strips [render] paints.
List<Rect> _strips(RenderMdGrid render) {
  final found = <Rect>[];
  expect(
    render,
    paints..everything((method, arguments) {
      if (method == #drawRRect) {
        found.add((arguments.first as RRect).outerRect);
      }
      return true;
    }),
  );
  return found;
}

class _Opener implements LinkOpener {
  const _Opener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
