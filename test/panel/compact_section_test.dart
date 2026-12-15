import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/shared/oklch.dart';

/// A block with one row at its top and a section holding a row and a folded
/// section of its own: the whole shape a section can take, on one screen.
Widget _block(
  ThemeData theme, {
  VoidCallback? onTap,
  void Function(bool inside, Rect heading)? onHover,
  List<Widget> actions = const [],
  Color? colour,
  Color? tint,
  bool folds = true,
  bool faded = false,
  int putAway = 0,
  Color? innerTint,
  bool innerByOwner = false,
}) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: SizedBox(
      width: 246,
      child: CompactBlock(
        title: 'Agents',
        empty: 'none',
        rows: [
          const CompactRow(key: ValueKey('row-top'), label: 'top'),
          CompactSection(
            id: 'folder:~/d/my',
            label: 'my',
            colour: colour,
            tint: tint,
            folds: folds,
            faded: faded,
            putAway: putAway,
            onTap: onTap,
            onHover: onHover,
            actions: actions,
            entries: [
              CompactRow(
                key: const ValueKey('row-a'),
                label: 'a',
                faded: faded,
              ),
              const CompactRow(key: ValueKey('row-b'), label: 'b'),
              CompactSection(
                id: 'folder:~/d/my/solo',
                label: 'solo',
                depth: 1,
                tint: innerTint,
                byOwner: innerByOwner,
                folded: true,
                entries: const [],
              ),
            ],
          ),
        ],
      ),
    ),
  ),
);

/// What a section's ground is painted with.
BoxDecoration _ground(WidgetTester tester, String id) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(
                    of: find.byKey(ValueKey('section-$id')),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            )
            .decoration
        as BoxDecoration;

/// Where the letters of the text [what] finds stand, from the top of the
/// screen.
double _baseline(WidgetTester tester, Finder what) {
  final box = tester.renderObject<RenderBox>(what);
  return box.localToGlobal(Offset.zero).dy +
      box.getDryBaseline(box.constraints, TextBaseline.alphabetic)!;
}

/// How strongly [what] is drawn: the product of every [Opacity] it stands
/// under, and 1 for what stands under none.
double _strength(Finder what) => find
    .ancestor(of: what, matching: find.byType(Opacity))
    .evaluate()
    .map((element) => (element.widget as Opacity).opacity)
    .fold(1, (strength, opacity) => strength * opacity);

/// How far apart two grounds stand: the ratio of their luminances, the lighter
/// over the darker, as WCAG counts it. Read the same way in a light theme,
/// where the steps darken, and a dark one, where they lighten.
double _apart(Color one, Color other) {
  final (a, b) = (one.computeLuminance(), other.computeLuminance());
  return (max(a, b) + 0.05) / (min(a, b) + 0.05);
}

void main() {
  for (final (name, theme) in [
    ('light', saqlumeTheme),
    ('dark', saqlumeDarkTheme),
  ]) {
    group('in the $name theme', () {
      testWidgets('a section stands on a ground of its own', (tester) async {
        await tester.pumpWidget(_block(theme));

        expect(
          _ground(tester, 'folder:~/d/my').color,
          theme.colorScheme.surfaceContainer,
        );
      });

      /// And no line around it: the owner's word of 2026-10-21, «без рамки
      /// лучше» and then «убери её вообще». Until then a thin grey line framed
      /// every section, from his word of 2026-10-13.
      testWidgets('a section has no line around it', (tester) async {
        await tester.pumpWidget(_block(theme));

        expect(_ground(tester, 'folder:~/d/my').border, isNull);
      });

      /// The owner's word of 2026-10-21, «раздел my перегружен из-за
      /// внутренних разделов. попробуй внутренние сделай только одним контуром
      /// без фона, в том числе без фона заголовка», and then of 2026-10-23,
      /// «у внутренних разделов пусть будет собственный фон, а не
      /// прозрачный», on the grey of one at the top: «отсветлять фон
      /// в зависимости от уровня вложенности не надо». No band.
      testWidgets('a section inside another is a line round a ground of its '
          'own', (tester) async {
        await tester.pumpWidget(_block(theme));

        final inner = _ground(tester, 'folder:~/d/my/solo');
        expect(inner.color, sectionGround(theme, 0));
        expect(inner.border, Border.all(color: panelRule(theme)));
        final band =
            tester
                    .widget<DecoratedBox>(
                      find.byKey(
                        const ValueKey('section-band-folder:~/d/my/solo'),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        expect(band.color, isNull);
      });

      /// Every ground is seen, and a deeper one is never nearer the panel's own
      /// than the one around it. Measured as contrast to the panel, so that it
      /// reads the same in a light theme, where the steps darken, and a dark
      /// one, where they lighten.
      test('every ground stands a step off the one around it', () {
        final scheme = theme.colorScheme;
        double fromSurface(Color color) => _apart(color, scheme.surface);

        var around = 1.0;
        for (final depth in [0, 1, 2]) {
          final ground = fromSurface(sectionGround(theme, depth));
          expect(ground, greaterThan(1), reason: 'depth $depth is seen');
          expect(ground, greaterThanOrEqualTo(around), reason: 'depth $depth');
          around = ground;
        }
      });

      /// The row of the owner's own terminal stands out on whatever ground it
      /// stands: the panel's, a section's, a section's inside another. His word
      /// of 2026-10-13, «активный (выделенный) агент теперь не видно - серый
      /// на сером»: the grey it stood on was 1.06 from a section inside
      /// another.
      test('his own row stands out on every ground', () {
        final grounds = {
          'the panel': theme.colorScheme.surface,
          for (final depth in [0, 1, 2])
            'depth $depth': sectionGround(theme, depth),
        };
        for (final MapEntry(key: where, value: ground) in grounds.entries) {
          expect(
            _apart(Color.alphaBlend(hereGround(theme), ground), ground),
            greaterThanOrEqualTo(1.2),
            reason: where,
          );
        }
      });
    });
  }

  /// His word of 2026-10-12 19:50, looking at the dark panel: «вложенный можно
  /// чуть поярче». The step of the scheme stood 1.07 from the section around
  /// it, the quietest of all the grounds.
  test('in the dark theme a section inside another stands out from it', () {
    expect(
      _apart(
        sectionGround(saqlumeDarkTheme, 1),
        sectionGround(saqlumeDarkTheme, 0),
      ),
      greaterThanOrEqualTo(1.1),
    );
  });

  testWidgets('each section is drawn once, under keys of its own', (
    tester,
  ) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    for (final id in ['folder:~/d/my', 'folder:~/d/my/solo']) {
      expect(find.byKey(ValueKey('section-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('section-heading-$id')), findsOneWidget);
      expect(find.byKey(Key('section-mark-$id')), findsOneWidget);
    }
    expect(
      tester
          .widget<BlockFoldMark>(
            find.byKey(const Key('section-mark-folder:~/d/my')),
          )
          .folded,
      isFalse,
      reason: 'open, and the press folds it',
    );
    expect(
      tester
          .widget<BlockFoldMark>(
            find.byKey(const Key('section-mark-folder:~/d/my/solo')),
          )
          .folded,
      isTrue,
      reason: 'folded, and the press opens it',
    );
    // The chevron VS Code marks a folder by, at the heading's end: the
    // owner's word of 2026-11-09, «в Агентах тоже поменяй значки
    // раскрытия/сворачивания».
    expect(
      tester
          .widget<BlockFoldMark>(
            find.byKey(const Key('section-mark-folder:~/d/my')),
          )
          .centred,
      isTrue,
    );
  });

  /// The heading comes first and the rows stand on the section's ground under
  /// it, in from the block's edge by no more than the ground's own margin: the
  /// ground says the row is inside, and a step of nesting on top of it would be
  /// paid for twice out of a name.
  /// The ground of the row he works in and the hatching of a session not
  /// Saqlume's ran square to the edges, and a row last in its section showed
  /// its corners past the section's rounded ones — the owner's word of
  /// 2026-10-21, «углами заходят за границы раздела».
  testWidgets('what stands in a section keeps to its rounded corners', (
    tester,
  ) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    final clip = find.byKey(const ValueKey('section-clip-folder:~/d/my'));
    expect(
      find.descendant(of: clip, matching: find.byKey(const ValueKey('row-b'))),
      findsOneWidget,
    );
    expect(
      tester.widget<ClipRRect>(clip).borderRadius,
      _ground(tester, 'folder:~/d/my').borderRadius,
    );
    expect(
      tester.getRect(clip),
      tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('section-folder:~/d/my')),
              matching: find.byType(DecoratedBox),
            )
            .first,
      ),
    );
  });

  /// The owner's word of 2026-11-09: «в разделах Агентов тоже углы
  /// квадратные при нажатии». A splash is painted on the [Material] nearest
  /// its [InkWell]; inside the section's clip, the clip rounds it.
  testWidgets('the ink of a press on the heading keeps to the section\'s '
      'corners', (tester) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    final canvas = find
        .ancestor(
          of: find.byKey(const ValueKey('section-heading-folder:~/d/my')),
          matching: find.byType(Material),
        )
        .first;
    expect(
      tester.widget<Material>(canvas).key,
      const ValueKey('section-ink-folder:~/d/my'),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('section-clip-folder:~/d/my')),
        matching: canvas,
      ),
      findsOneWidget,
    );
  });

  testWidgets('the rows stand under the heading, barely in from the edge', (
    tester,
  ) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    final heading = tester.getRect(find.text('my'));
    final inside = tester.getRect(find.text('a'));
    final outside = tester.getRect(find.text('top'));
    expect(inside.top, greaterThanOrEqualTo(heading.bottom));
    expect(outside.bottom, lessThanOrEqualTo(heading.top));
    expect(inside.left - outside.left, inInclusiveRange(1, 4));
    // The section under it comes after its rows, never before them.
    expect(
      tester.getRect(find.text('solo')).top,
      greaterThanOrEqualTo(inside.bottom),
    );
  });

  /// By the owner's word of 2026-10-13: «можешь только дочерним разделам снизу
  /// дать пространство, чтобы расстояние было таким же как с боков». A section
  /// that ends in a section of its own keeps the room it keeps at its sides
  /// under it too; one that ends in its heading or a row keeps what it had.
  testWidgets('a section inside another stands as far from its bottom as '
      'from its sides', (tester) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    final outer = tester.getRect(
      find.byKey(const ValueKey('section-folder:~/d/my')),
    );
    final inner = tester.getRect(
      find.byKey(const ValueKey('section-folder:~/d/my/solo')),
    );
    expect(inner.left - outer.left, greaterThan(0));
    expect(outer.bottom - inner.bottom, inner.left - outer.left);
    expect(outer.right - inner.right, inner.left - outer.left);

    final heading = tester.getRect(
      find.byKey(const ValueKey('section-heading-folder:~/d/my/solo')),
    );
    // One under the heading's band, which the heading fills: two under the
    // band before the owner's word of 2026-10-21, «можешь нижнюю границу
    // раздела поднять выше на 1pt?», for one in a line round it.
    expect(inner.bottom - heading.bottom, 1);
  });

  /// A row right under a section stands a point off its ground: the hatched
  /// rows stand after the sections of their place, and a row flush with the
  /// frame read as the section's own. The owner's word of 2026-10-20: «дай
  /// воздух в 1p между разделом и сессиями».
  testWidgets('a row under a section stands a point off it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeDarkTheme,
        home: const Scaffold(
          body: SizedBox(
            width: 246,
            child: CompactBlock(
              title: 'Agents',
              empty: 'none',
              rows: [
                CompactSection(
                  id: 'folder:~/d/my',
                  label: 'my',
                  entries: [CompactRow(key: ValueKey('row-a'), label: 'a')],
                ),
                CompactRow(key: ValueKey('row-under'), label: 'under'),
              ],
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getTopLeft(find.byKey(const ValueKey('row-under'))).dy -
          tester
              .getBottomLeft(
                find.byKey(const ValueKey('section-folder:~/d/my')),
              )
              .dy,
      1,
    );
  });

  /// A section's bottom stands a point under its last row: two until the
  /// owner's word of 2026-10-21, «и верхним разделам тоже подними низ на 1pt».
  testWidgets('a section ends a point under its last row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeDarkTheme,
        home: const Scaffold(
          body: SizedBox(
            width: 246,
            child: CompactBlock(
              title: 'Agents',
              empty: 'none',
              rows: [
                CompactSection(
                  id: 'folder:~/d/my',
                  label: 'my',
                  entries: [CompactRow(key: ValueKey('row-a'), label: 'a')],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(
      tester
              .getBottomLeft(
                find.byKey(const ValueKey('section-folder:~/d/my')),
              )
              .dy -
          tester.getBottomLeft(find.byKey(const ValueKey('row-a'))).dy,
      1,
    );
  });

  /// The rows put away are written after the name, smaller and in the colour
  /// of the quiet words of its rows; the rows in sight are not counted at all.
  /// The owner's word of 2026-10-20: «показывай только кол-во скрытых в виде
  /// +3 мелким шрифтом», and of 2026-10-21, «кол-во скрытых сессий таким же
  /// цветом».
  testWidgets('a heading counts only the rows put away, in smaller type', (
    tester,
  ) async {
    const given = Color(0xFF509BDC);
    await tester.pumpWidget(_block(saqlumeDarkTheme, colour: given));
    expect(
      find.byKey(const ValueKey('section-put-away-folder:~/d/my')),
      findsNothing,
      reason: 'nothing is put away',
    );

    await tester.pumpWidget(
      _block(saqlumeDarkTheme, colour: given, tint: given, putAway: 3),
    );
    final name = tester.widget<Text>(find.text('my')).style!;
    final count = find.byKey(const ValueKey('section-put-away-folder:~/d/my'));
    final style = tester.widget<Text>(count).style!;
    expect(tester.widget<Text>(count).data, '+3');
    expect(style.fontSize, lessThan(name.fontSize!));
    expect(
      style.color,
      quietIn(
        saqlumeDarkTheme,
        saqlumeDarkTheme.textTheme.bodySmall,
        given,
        lean: countTint,
      )?.color,
    );
    expect(
      tester.getTopLeft(count).dx,
      greaterThan(tester.getTopRight(find.text('my')).dx),
      reason: 'it follows the name, not the far end of the heading',
    );
    expect(
      tester.getTopLeft(count).dx,
      lessThan(tester.getTopRight(find.text('my')).dx + 8),
    );
    // On the name's line, by his word «кол-во прижми к низу»: lower than the
    // middle of the name, on the line its letters stand on.
    expect(
      tester.getCenter(count).dy,
      greaterThan(tester.getCenter(find.text('my')).dy),
    );
    expect(
      _baseline(tester, count),
      closeTo(_baseline(tester, find.text('my')), 0.01),
    );
  });

  /// The block says what kind of section a heading names by the colour of its
  /// words, and the controls on it wear the same: the owner's word of
  /// 2026-10-21, «кнопки в заголовке раздела такого же цвета, как текст
  /// заголовка». A heading given no colour is named the way the controls are
  /// drawn.
  testWidgets('a heading and its controls are written in the colour it is '
      'given', (tester) async {
    const given = Color(0xFF509BDC);
    await tester.pumpWidget(
      _block(
        saqlumeDarkTheme,
        colour: given,
        actions: [
          BlockAction.sign(
            act: null,
            key: const Key('up'),
            sign: const AgentMark(AgentSign.up, size: 12),
            tooltip: 'up',
            onPressed: () {},
          ),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.text('my')));
    final quiet = quieted(theme, theme.textTheme.bodySmall)?.color;
    expect(tester.widget<Text>(find.text('my')).style?.color, given);
    expect(
      tester.widget<Text>(find.text('solo')).style?.color,
      quiet,
      reason: 'a section given none is named quietly',
    );
    expect(
      tester
          .widget<BlockFoldMark>(
            find.byKey(const Key('section-mark-folder:~/d/my')),
          )
          .color,
      given,
    );
    expect(
      IconTheme.of(tester.element(find.byType(AgentMark).first)).color,
      given,
    );
    expect(
      tester
          .widget<BlockFoldMark>(
            find.byKey(const Key('section-mark-folder:~/d/my/solo')),
          )
          .color,
      quiet,
      reason: 'a section given none keeps the controls\' colour',
    );
  });

  group('a section in its colour', () {
    const tint = Color(0xFF45AFC0);

    for (final (name, theme) in [
      ('light', saqlumeTheme),
      ('dark', saqlumeDarkTheme),
    ]) {
      testWidgets('in the $name theme its ground, frame, band and name take '
          'the colour', (tester) async {
        await tester.pumpWidget(_block(theme, tint: tint));

        final ground = _ground(tester, 'folder:~/d/my');
        expect(ground.color, tintedGround(theme, tint));
        expect(ground.border, isNull);
        final band = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('section-band-folder:~/d/my')),
        );
        expect(
          (band.decoration as BoxDecoration).color,
          headingBand(theme, tint),
        );
        expect(tester.widget<Text>(find.text('my')).style?.color, tint);
      });

      /// «сейчас цвет фона оранжевого раздела не похож на оранжевый», then
      /// «сделай фоны разделов в OKLCH с одинаковой насыщенностью» and
      /// «бери четвёртую колонку (×1,6 и светлота по тону)» (the owner,
      /// 2026-11-13): every hue of the palette as strong as the next, in
      /// its own hue, and orange no darker than blue. The muted row lies in
      /// [mutedChroma] of that chroma: «второй ряд — приглушённые» (task 54,
      /// the owner, 2026-12-03), and a section in muted red is not red's.
      test('in the $name theme every hue of a row lies in one chroma and its '
          'own hue', () {
        final brightness = theme.brightness;
        for (final hue in SectionHue.values.skip(1)) {
          final colour = sectionHueColour(hue, brightness);
          final ground = toOklch(tintedGround(theme, colour));
          final band = toOklch(headingBand(theme, colour));
          final own = toOklch(colour).hue;
          double off(double h) =>
              ((h - own + 3 * pi) % (2 * pi) - pi).abs() * 180 / pi;
          expect(off(band.hue), lessThan(1), reason: '${hue.name} band hue');
          expect(off(ground.hue), lessThan(3), reason: '${hue.name} ground');
          final share = hue.muted ? mutedChroma : 1;
          final bands =
              (brightness == Brightness.dark ? 0.0874 : 0.0710) * share;
          final grounds =
              (brightness == Brightness.dark ? 0.0242 : 0.0189) * share;
          // Less only where the screen cannot show that much of the hue.
          expect(
            band.chroma,
            inSrgb(band.lightness, bands, own)
                ? closeTo(bands, 0.002)
                : lessThan(bands),
            reason: hue.name,
          );
          expect(
            ground.chroma,
            closeTo(grounds, 0.002),
            reason: '${hue.name} ground chroma',
          );
        }
        if (brightness == Brightness.dark) {
          double band(SectionHue hue) =>
              toOklch(headingBand(theme, sectionHueColour(hue, brightness)))
                  .lightness;
          expect(band(SectionHue.orange), greaterThan(band(SectionHue.blue)));
        }
      });

      /// A section nested in its parent's colour stands a step further from
      /// the panel than its parent, «иначе вложенный сливается с родителем»
      /// (the owner, 2026-10-23), however deep, the grey too. One in a colour
      /// lies in it stronger than at the top rather than going grey: five
      /// deep on the dark ground the bright row's colour had less chroma than
      /// the grey's threshold, its ground was laid as the grey's and stood
      /// darker than its parent's, «почини заодно и яркие на пятом уровне
      /// вложенности» (the owner, 2026-12-03).
      test('in the $name theme a nested section in its parent\'s colour '
          'stands a step on for eight deep, in its colour in either row', () {
        final brightness = theme.brightness;
        for (final hue in SectionHue.values) {
          Color tint(int depth) => SectionPaint(
            hue: hue,
            step: depth,
            byOwner: false,
          ).colour(brightness);
          Oklch at(int depth) =>
              toOklch(tintedGround(theme, tint(depth), depth: depth));
          final top = at(0);
          for (var depth = 1; depth < 8; depth++) {
            final here = at(depth);
            final parent = at(depth - 1).lightness;
            expect(
              brightness == Brightness.dark
                  ? here.lightness - parent
                  : parent - here.lightness,
              greaterThan(0.01),
              reason: '${hue.name} at $depth',
            );
            if (hue == SectionHue.grey) continue;
            expect(
              here.chroma,
              greaterThan(top.chroma),
              reason: '${hue.name} chroma at $depth',
            );
          }
        }
      });
    }

    test('a grey section keeps its grey', () {
      final grey = sectionHueColour(SectionHue.grey, Brightness.dark);
      expect(
        tintedGround(saqlumeDarkTheme, grey),
        Color.alphaBlend(
          grey.withValues(alpha: 0.07),
          sectionGround(saqlumeDarkTheme, 0),
        ),
      );
      expect(
        headingBand(saqlumeDarkTheme, grey),
        Color.alphaBlend(
          grey.withValues(alpha: 0.22),
          tintedGround(saqlumeDarkTheme, grey),
        ),
      );
    });

    testWidgets('the band runs from edge to edge, over the heading', (
      tester,
    ) async {
      await tester.pumpWidget(_block(saqlumeDarkTheme, tint: tint));

      final section = tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('section-folder:~/d/my')),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final band = tester.getRect(
        find.byKey(const ValueKey('section-band-folder:~/d/my')),
      );
      final heading = tester.getRect(
        find.byKey(const ValueKey('section-heading-folder:~/d/my')),
      );
      expect(band.left, section.left);
      expect(band.right, section.right);
      expect(band.top, section.top);
      // The heading is the whole band, so the ink of a press reaches its
      // top edge: the owner's word of 2026-11-09, «почему ripple effect
      // ниже на 1pt верхней кромки блоков?». Its words stand a point under
      // the top and a point over the bottom, by his word of 2026-10-21,
      // «текст и значок заголовка раздела низко. можешь поднять на 1pt?».
      expect(heading, band);
      final words = tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('section-heading-folder:~/d/my')),
              matching: find.byType(Row),
            )
            .first,
      );
      expect(words.top, band.top + 1);
      expect(words.bottom, band.bottom - 1);
    });

    /// His word of 2026-10-23: «если у внутренней карточки свой цвет, то и
    /// заголовок пусть будет с фоном как у разделов первого уровня. если,
    /// цвет не установлен, то цвет фона заголовка остаётся как сейчас»,
    /// and the same morning: «у разделов с собственным цветом убери контур.
    /// контур остаётся только у разделов без своего цвета».
    for (final (chosen, band, line) in [
      (true, headingBand(saqlumeDarkTheme, tint, depth: 1), null),
      (false, null, Border.all(color: tint.withValues(alpha: 0.5))),
    ]) {
      testWidgets(
        'a section inside another wears a band and no line only in '
        'a colour of its own: ${chosen ? 'chosen' : 'taken from around it'}',
        (tester) async {
          await tester.pumpWidget(
            _block(
              saqlumeDarkTheme,
              tint: tint,
              innerTint: tint,
              innerByOwner: chosen,
            ),
          );

          final decoration =
              tester
                      .widget<DecoratedBox>(
                        find.byKey(
                          const ValueKey('section-band-folder:~/d/my/solo'),
                        ),
                      )
                      .decoration
                  as BoxDecoration;
          expect(decoration.color, band);
          expect(_ground(tester, 'folder:~/d/my/solo').border, line);
        },
      );
    }

    /// His word of 2026-10-23: «нужно делать чуть ярче цвет вложенных
    /// разделов - сейчас они сливаются с родительским», and then
    /// «отсветлять в зависимости от уровня надо».
    testWidgets('a section inside another lies stronger in its colour than '
        'the one around it', (tester) async {
      await tester.pumpWidget(
        _block(saqlumeDarkTheme, tint: tint, innerTint: tint),
      );

      final outer = _ground(tester, 'folder:~/d/my').color;
      final inner = _ground(tester, 'folder:~/d/my/solo').color;
      expect(outer, tintedGround(saqlumeDarkTheme, tint));
      expect(inner, tintedGround(saqlumeDarkTheme, tint, depth: 1));
      expect(inner, isNot(outer));
    });

    for (final (name, theme) in [
      ('light', saqlumeTheme),
      ('dark', saqlumeDarkTheme),
    ]) {
      test('in the $name theme every depth stands a step off the one around '
          'it', () {
        var around = theme.colorScheme.surface;
        for (final depth in [0, 1, 2, 3]) {
          final ground = tintedGround(theme, tint, depth: depth);
          expect(
            _apart(ground, around),
            greaterThan(1.02),
            reason: 'depth $depth',
          );
          around = ground;
        }
      });
    }

    testWidgets('a section given none is drawn as before', (tester) async {
      await tester.pumpWidget(_block(saqlumeDarkTheme));

      final ground = _ground(tester, 'folder:~/d/my');
      expect(ground.color, sectionGround(saqlumeDarkTheme, 0));
      expect(ground.border, isNull);
      final band = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('section-band-folder:~/d/my')),
      );
      expect((band.decoration as BoxDecoration).color, isNull);
    });
  });

  /// The ground of his own row stays the blue it was when the headings were
  /// blue: the headings take their section's colour now.
  test('his own row is on the blue of its frame', () {
    expect(hereGround(saqlumeDarkTheme), const Color(0xFF5AB4FF));
    expect(hereGround(saqlumeTheme), const Color(0xFF0078D7));
  });

  testWidgets('a press on the heading is the section\'s own', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(_block(saqlumeDarkTheme, onTap: () => pressed++));

    await tester.tap(find.text('my'));
    await tester.pumpAndSettle();

    expect(pressed, 1);
  });

  /// A section in sight for what calls in it — one the owner hid, or one of
  /// his inside a folded folder — is a name over those rows and nothing that
  /// folds: the fold keeping the rest away is not its own.
  testWidgets('a section that does not fold has no arrow and takes no press', (
    tester,
  ) async {
    var pressed = 0;
    await tester.pumpWidget(
      _block(saqlumeDarkTheme, onTap: () => pressed++, folds: false),
    );

    expect(find.byKey(const Key('section-mark-folder:~/d/my')), findsNothing);
    expect(
      find.byKey(const Key('section-mark-folder:~/d/my/solo')),
      findsOneWidget,
      reason: 'the one inside it folds as ever',
    );

    await tester.tap(find.text('my'));
    await tester.pumpAndSettle();

    expect(pressed, 0);
    expect(tester.takeException(), isNull);
  });

  /// What the owner hid stands faded while it is in sight: its name, its
  /// arrow and the rows the block says are faded. The buttons on its heading
  /// are what he came to it for and stay whole, and so does a row the block
  /// did not fade — the one that calls.
  testWidgets('a faded section fades its name and arrow, and not its buttons', (
    tester,
  ) async {
    await tester.pumpWidget(
      _block(
        saqlumeDarkTheme,
        faded: true,
        actions: [
          BlockAction(
            act: null,
            key: const Key('back'),
            icon: Icons.visibility_outlined,
            tooltip: 'Back',
            onPressed: () {},
          ),
        ],
      ),
    );

    expect(_strength(find.text('my')), fadedStrength);
    expect(
      _strength(find.byKey(const Key('section-mark-folder:~/d/my'))),
      fadedStrength,
    );
    expect(_strength(find.text('a')), fadedStrength);
    expect(_strength(find.byKey(const Key('back'))), 1);
    expect(_strength(find.text('b')), 1, reason: 'the block did not fade it');
    expect(_strength(find.text('solo')), 1, reason: 'nor this heading');
    expect(_strength(find.text('top')), 1);
  });

  testWidgets('nothing is faded that the block did not fade', (tester) async {
    await tester.pumpWidget(_block(saqlumeDarkTheme));

    for (final word in ['my', 'a', 'b', 'solo', 'top']) {
      expect(_strength(find.text(word)), 1, reason: word);
    }
    expect(fadedStrength, inExclusiveRange(0.3, 0.8));
  });

  /// The block puts its buttons for a section on the heading under the
  /// pointer, so the heading says when the pointer is on it; and they stand in
  /// the room the heading already has, before its arrow, which stays where the
  /// eye knows it.
  testWidgets('the heading tells the pointer and holds its buttons before '
      'the arrow', (tester) async {
    final told = <bool>[];
    final at = <Rect>[];
    var heading = 0;
    var button = 0;
    await tester.pumpWidget(
      _block(
        saqlumeDarkTheme,
        onTap: () => heading++,
        onHover: (inside, heading) {
          told.add(inside);
          at.add(heading);
        },
        actions: [
          BlockAction(
            act: null,
            key: const Key('up'),
            icon: Icons.arrow_upward,
            tooltip: 'Up',
            onPressed: () => button++,
          ),
        ],
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('my')));
    await tester.pump();
    expect(told, [true]);
    expect(
      at.single,
      tester.getRect(
        find.byKey(const ValueKey('section-heading-folder:~/d/my')),
      ),
      reason: 'where the card goes beside it',
    );
    await mouse.moveTo(tester.getCenter(find.text('top')));
    await tester.pump();
    expect(told, [true, false]);

    expect(
      tester.getRect(find.byKey(const Key('up'))).right,
      lessThanOrEqualTo(
        tester
            .getRect(find.byKey(const Key('section-mark-folder:~/d/my')))
            .left,
      ),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('section-heading-folder:~/d/my')))
          .height,
      tester
          .getSize(
            find.byKey(const ValueKey('section-heading-folder:~/d/my/solo')),
          )
          .height,
      reason: 'a heading with buttons is as tall as one without',
    );

    await tester.tap(find.byKey(const Key('up')));
    await tester.pumpAndSettle();
    expect(button, 1);
    expect(heading, 0, reason: 'a press on a button is not on the heading');
  });
}
