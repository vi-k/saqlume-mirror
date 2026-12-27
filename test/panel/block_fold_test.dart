import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/compact_block.dart';

final _fold = find.byKey(const ValueKey('block-fold'));

/// The owner's word of 2026-11-06: «надо сделать все блоки в правых панелях
/// сворачиваемыми. знак сворачивания впереди … это будет касаться и всех
/// новых блоков».
void main() {
  late List<bool> asked;

  setUp(() => asked = []);

  Widget app(Widget child) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Material(
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 300, child: child),
      ),
    ),
  );

  Widget folding(Widget block, {bool folded = false}) => BlockFold(
    folded: folded,
    onFold: ({required folded}) => asked.add(folded),
    child: block,
  );

  const rows = CompactBlock(
    title: 'Processes',
    empty: 'Nothing',
    rows: [CompactRow(label: 'dart')],
  );

  /// The owner's word of 2026-11-09: «значок вынеси вправо».
  testWidgets('a block its side folds wears the mark at the right end of its '
      'band', (tester) async {
    await tester.pumpWidget(app(folding(rows)));

    expect(_fold, findsOneWidget);
    final band = tester.getRect(find.byKey(const ValueKey('block-band')));
    final mark = tester.getRect(_fold);
    expect(
      mark.left,
      greaterThanOrEqualTo(tester.getRect(find.text('Processes')).right),
    );
    expect(band.right - mark.right, 4);
    expect(mark.center.dy, band.center.dy);
    expect(find.text('dart'), findsOneWidget);

    await tester.tap(_fold);
    expect(asked, [true]);
  });

  testWidgets('folded, the heading stays and nothing under it', (tester) async {
    await tester.pumpWidget(app(folding(rows, folded: true)));

    expect(find.text('Processes'), findsOneWidget);
    expect(find.text('dart'), findsNothing);

    await tester.tap(_fold);
    expect(asked, [false]);
  });

  testWidgets('folded, a block of its own body keeps only its heading', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        folding(
          const CompactBlock.body(title: 'Backlog', body: Text('a task')),
          folded: true,
        ),
      ),
    );
    expect(find.text('Backlog'), findsOneWidget);
    expect(find.text('a task'), findsNothing);
  });

  testWidgets('folded, an empty block does not say it is empty', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        folding(
          const CompactBlock(title: 'Alerts', empty: 'Quiet', rows: []),
          folded: true,
        ),
      ),
    );
    expect(find.text('Quiet'), findsNothing);
  });

  testWidgets('the heading of a block with no section behind it folds it', (
    tester,
  ) async {
    await tester.pumpWidget(app(folding(rows)));
    await tester.tap(find.text('Processes'));
    expect(asked, [true]);
  });

  testWidgets('the heading of a block with a section opens it, and the '
      'mark folds', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      app(SectionOpener(open: () => opened++, child: folding(rows))),
    );
    await tester.tap(find.text('Processes'));
    expect(opened, 1);
    expect(asked, isEmpty);

    await tester.tap(_fold);
    expect(asked, [true]);
    expect(opened, 1);
  });

  /// The owner's word of 2026-11-09: «панель происшествий при наведении пусть
  /// охватывает всю строку, а не только название». A heading with its body
  /// in line lights the whole line, its count too, and the count opens the
  /// section as the name does.
  testWidgets('a heading in line with its body lights the whole line', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      app(
        SectionOpener(
          open: () => opened++,
          child: const CompactBlock.body(
            title: 'Alerts',
            inline: true,
            body: SizedBox.shrink(),
            titleAction: Text('0', key: ValueKey('count')),
          ),
        ),
      ),
    );
    final ink = tester.getRect(
      find.ancestor(of: find.text('Alerts'), matching: find.byType(InkWell)),
    );
    final count = tester.getRect(find.byKey(const ValueKey('count')));
    expect(ink.right, greaterThanOrEqualTo(count.right));

    await tester.tap(find.byKey(const ValueKey('count')));
    expect(opened, 1);
  });

  testWidgets('a block its side does not fold has no mark', (tester) async {
    await tester.pumpWidget(app(rows));
    expect(_fold, findsNothing);
  });

  testWidgets('a block inside the block does not fold as well', (tester) async {
    await tester.pumpWidget(
      app(
        folding(
          const CompactBlock.body(
            title: 'Outer',
            body: CompactBlock(title: 'Inner', empty: '', rows: []),
          ),
        ),
      ),
    );
    expect(_fold, findsOneWidget);
  });

  /// The owner's word of 2026-11-09: «сделать как в vscode: закрытый блок -
  /// >, открытый - стрелка вниз; стрелку расположить так, чтобы левый край
  /// стрелки был ровно над левым краем текста внутри блока; попорот стрелки -
  /// анимированный (если включена анимация)».
  group('the mark turns as VS Code\'s does', () {
    test('folded it points right, open down, its ink at the left edge at '
        'every step of the turn', () {
      final right = blockFoldInk(turn: 0);
      final down = blockFoldInk(turn: 1);
      expect(right.height, greaterThan(right.width));
      expect(down.width, greaterThan(down.height));
      for (final turn in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final ink = blockFoldInk(turn: turn);
        expect(ink.left, moreOrLessEquals(0), reason: 'turn $turn');
        expect(ink.center.dy, moreOrLessEquals(6), reason: 'turn $turn');
        expect(ink.right, lessThanOrEqualTo(12), reason: 'turn $turn');
      }
    });

    /// The owner's word of 2026-11-09: «в Агентах тоже поменяй значки
    /// раскрытия/сворачивания». At the end of a section's heading, with no
    /// text under it to keep an edge with.
    test('centred, the ink stands in the middle of the cell at every step', () {
      for (final turn in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final ink = blockFoldInk(turn: turn, centred: true);
        expect(ink.center.dx, moreOrLessEquals(6), reason: 'turn $turn');
        expect(ink.center.dy, moreOrLessEquals(6), reason: 'turn $turn');
      }
    });

    testWidgets('at the band\'s end its ink stands in the middle of its '
        'cell', (tester) async {
      await tester.pumpWidget(app(folding(rows)));
      expect(
        tester.widget<BlockFoldMark>(find.byType(BlockFoldMark)).centred,
        isTrue,
      );
    });

    testWidgets('the turn moves while signs may move, and is done at once '
        'while they may not', (tester) async {
      // How far the chevron has turned toward pointing down.
      double turn() =>
          (tester
                          .widget<CustomPaint>(
                            find.descendant(
                              of: find.byType(BlockFoldMark),
                              matching: find.byType(CustomPaint),
                            ),
                          )
                          .painter!
                      as dynamic)
                  .turn
              as double;
      final half = BlockFoldMark.turnTime ~/ 2;

      await tester.pumpWidget(app(folding(rows)));
      expect(turn(), 1);
      await tester.pumpWidget(app(folding(rows, folded: true)));
      await tester.pump(half);
      expect(turn(), 0);

      await tester.pumpWidget(app(SignMotion(child: folding(rows))));
      await tester.pumpAndSettle();
      expect(turn(), 1);
      await tester.pumpWidget(
        app(SignMotion(child: folding(rows, folded: true))),
      );
      await tester.pump(half);
      expect(turn(), allOf(greaterThan(0), lessThan(1)));
      await tester.pumpAndSettle();
      expect(turn(), 0);
    });
  });

  /// The owner's word of 2026-11-09: «давай блоки сделаем как разделы
  /// серого цвета». A section of the agents: a band sixteen points tall a
  /// point under the ground's top, its name as far in as the rows' marks,
  /// the rows on the ground with their own grounds reaching its edges.
  testWidgets('the block stands on a ground as a section does: the band at '
      'its top, the name over the rows, the rows reaching its edges', (
    tester,
  ) async {
    await tester.pumpWidget(app(folding(rows)));
    final ground = tester.getRect(find.byKey(const ValueKey('block-ground')));
    final band = tester.getRect(find.byKey(const ValueKey('block-band')));
    final heading = tester.getRect(find.byKey(const ValueKey('block-heading')));
    // Four in from the block's edge, three under its top: the air between
    // two blocks is six.
    expect(ground.left, 4);
    expect(ground.right, 300 - 4);
    expect(ground.top, 3);
    expect(band.top, ground.top);
    expect(band.left, ground.left);
    expect(band.right, ground.right);
    // The heading is the whole band, so the ink of a press reaches its top
    // edge; its words stand a point in, the name sixteen tall.
    expect(heading, band);
    final words = tester.getRect(find.text('Processes'));
    expect(words.center.dy, moreOrLessEquals(band.center.dy, epsilon: 1));
    // The ink under the pointer keeps to the ground's corners by the clip
    // round the ground, not by a shape of its own.
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('block-heading')))
          .borderRadius,
      isNull,
    );
    expect(tester.getTopLeft(find.text('Processes')).dx - ground.left, 4);
    // The name stands where a row's mark does.
    expect(
      tester.getTopLeft(find.text('dart')).dx -
          tester.getTopLeft(find.text('Processes')).dx,
      20,
    );
    expect(tester.getTopLeft(find.text('dart')).dy, greaterThan(band.bottom));
  });

  /// The owner's word of 2026-11-09: «при нажатии на заголовок сейчас
  /// ripple effect выходит за рамки заголовка (углы становятся
  /// квадратными)». A splash is painted on the [Material] nearest its
  /// [InkWell]; inside the ground's clip, the clip rounds it.
  testWidgets('the ink of a press on the heading keeps to the ground\'s '
      'corners, open or folded', (tester) async {
    for (final folded in [false, true]) {
      await tester.pumpWidget(app(folding(rows, folded: folded)));
      final heading = find.byKey(const ValueKey('block-heading'));
      final canvas = find
          .ancestor(of: heading, matching: find.byType(Material))
          .first;
      expect(
        tester.widget<Material>(canvas).key,
        const ValueKey('block-ink'),
        reason: 'folded: $folded',
      );
      expect(
        find.ancestor(of: canvas, matching: find.byType(ClipRRect)),
        findsWidgets,
      );
      final clip = find
          .ancestor(of: canvas, matching: find.byType(ClipRRect))
          .first;
      expect(
        tester.widget<ClipRRect>(clip).borderRadius,
        BorderRadius.circular(6),
      );
      expect(
        tester.getRect(clip),
        tester.getRect(find.byKey(const ValueKey('block-ground'))),
      );
    }
  });

  testWidgets('folded, the block is its band and the air round it', (
    tester,
  ) async {
    // In a column, so the block is as tall as it needs.
    await tester.pumpWidget(
      app(Column(children: [folding(rows, folded: true)])),
    );
    expect(tester.getSize(find.byType(CompactBlock)).height, 3 + 18 + 3);
  });
}
