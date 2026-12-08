import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/hover_card.dart';

void main() {
  /// Both ends of a path answer something — the tail says which `node` this is,
  /// the head says where it lives — so what a card too narrow for it drops is
  /// the middle, from whichever side is longer. Measured here with a rule of the
  /// case's own, because the real one is a font in a window.
  group('a path cut to the room there is', () {
    /// Nothing is cut while it fits.
    test('is left alone when it fits', () {
      expect(
        elidedPath('/System/Library/Resources/WindowServer', (_) => true),
        '/System/Library/Resources/WindowServer',
      );
    });

    test('loses its middle, and keeps both of its ends', () {
      const path =
          '/System/Library/PrivateFrameworks/SkyLight.framework/Resources/'
          'WindowServer';

      final shown = elidedPath(path, (candidate) => candidate.length <= 46);

      expect(shown, '/System/Library/…/Resources/WindowServer');
    });

    /// The sides are given up evenly rather than the head first: a path cut only
    /// from the front reads as `/…/Resources/WindowServer`, and the owner is
    /// left asking where that is.
    test('gives up the longer side first', () {
      const path = '/a/b/c/d/e/f/g/h/name';

      expect(
        elidedPath(path, (candidate) => candidate.length <= 15),
        '/a/b/…/g/h/name',
      );
    });

    /// A last component too long for the room is left as it is: the widget cuts
    /// it, and there is nothing better to do with it here.
    test('hands back the name alone when even that will not fit', () {
      expect(
        elidedPath('/opt/homebrew/var/a-very-long-name', (_) => false),
        'a-very-long-name',
      );
    });
  });

  /// The prefix every session on screen shares, so the card can quiet it and
  /// leave the telling part to read. Cut at a separator: half a directory name
  /// is not a prefix anybody recognises.
  group('the common root of the directories on screen', () {
    test('is the shared path, ending at a separator', () {
      expect(
        commonDirectoryRoot([
          '~/development/my/saqlume',
          '~/development/tez/taxi',
        ]),
        '~/development/',
      );
    });

    test('stops at a separator rather than in the middle of a name', () {
      expect(
        commonDirectoryRoot(['~/work/saqlume', '~/work/saqlume-tools']),
        '~/work/',
        reason: '`~/work/saqlume` is a prefix of the other, and not a root',
      );
    });

    /// One session shares a root with nobody, and two that share nothing have
    /// none either.
    test('is nothing when there is nothing to share', () {
      expect(commonDirectoryRoot(['~/development/my']), '');
      expect(
        commonDirectoryRoot(['~/development/my', '/opt/homebrew/var']),
        '',
      );
      expect(commonDirectoryRoot(const []), '');
    });

    /// A helper too old to send the whole path sends nothing, and a session
    /// without one must not drag the root of the others down to empty.
    test('ignores the sessions that carry no path', () {
      expect(
        commonDirectoryRoot(['~/development/my', '', '~/development/tez']),
        '~/development/',
      );
    });
  });

  /// The rows a card stands over do not show through it, by the owner's word
  /// 2026-09-29: its ground is the theme's own colour, alpha and all.
  testWidgets('a card is opaque', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HoverCardSurface(children: [Text('card')])),
    );

    final ground = tester.widget<Material>(
      find.descendant(
        of: find.byType(HoverCardSurface),
        matching: find.byType(Material),
      ),
    );

    expect(ground.color!.a, 1);
  });

  /// The buttons stand along the card's edge that faces the side, by the
  /// owner's word 2026-10-19: under the facts they were far from the hand that
  /// came from the row.
  group('the buttons of a card', () {
    Future<void> card(
      WidgetTester tester, {
      required bool atLeft,
      List<Widget> facts = const [Text('fact')],
      double buttonsHeight = 26,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 320,
            child: HoverCardButtons(
              atLeft: atLeft,
              buttons: SizedBox(
                key: const Key('buttons'),
                width: 26,
                height: buttonsHeight,
              ),
              child: HoverCardSurface(children: facts),
            ),
          ),
        ),
      ),
    );

    final divider = find.byKey(const ValueKey('card-buttons-divider'));

    testWidgets('stand along the left edge of a card left of the facts', (
      tester,
    ) async {
      await card(tester, atLeft: true);

      final buttons = tester.getRect(find.byKey(const Key('buttons')));
      final surface = tester.getRect(find.byType(HoverCardSurface));
      expect(buttons.right, lessThan(tester.getRect(find.text('fact')).left));
      expect(buttons.left - surface.left, lessThan(12));
      expect(buttons.top - surface.top, lessThan(12));
    });

    testWidgets('stand along the right edge of a card right of the facts', (
      tester,
    ) async {
      await card(tester, atLeft: false);

      final buttons = tester.getRect(find.byKey(const Key('buttons')));
      final surface = tester.getRect(find.byType(HoverCardSurface));
      expect(
        buttons.left,
        greaterThan(tester.getRect(find.text('fact')).right),
      );
      expect(surface.right - buttons.right, lessThan(12));
    });

    /// By the owner's word of 2026-10-19: «расстояние между текстом и
    /// кнопками сократить, но поставить разделитель на всю высоту карточки».
    for (final atLeft in [true, false]) {
      testWidgets(
        'are parted from the facts by a line the whole height of the card '
        '(${atLeft ? 'left' : 'right'})',
        (tester) async {
          await card(
            tester,
            atLeft: atLeft,
            facts: [for (var line = 0; line < 8; line++) Text('fact $line')],
          );

          final surface = tester.getRect(find.byType(HoverCardSurface));
          final line = tester.getRect(divider);
          final buttons = tester.getRect(find.byKey(const Key('buttons')));
          final fact = tester.getRect(find.text('fact 0'));
          expect(line.top, surface.top);
          expect(line.bottom, surface.bottom);
          expect(line.width, 1);
          if (atLeft) {
            expect(line.left, greaterThanOrEqualTo(buttons.right));
            expect(line.right, lessThanOrEqualTo(fact.left));
            expect(fact.left - buttons.right, lessThan(18));
          } else {
            expect(line.right, lessThanOrEqualTo(buttons.left));
            expect(line.left, greaterThanOrEqualTo(fact.right));
          }
        },
      );
    }

    testWidgets('a column taller than the facts makes the card as tall', (
      tester,
    ) async {
      await card(tester, atLeft: true, buttonsHeight: 200);

      final surface = tester.getRect(find.byType(HoverCardSurface));
      expect(surface.height, greaterThanOrEqualTo(200));
      expect(tester.getRect(divider).height, surface.height);
    });

    /// «линию чуть ярче», the owner's word of 2026-10-19: past the theme's
    /// divider, short of its outline, in both themes.
    for (final brightness in Brightness.values) {
      testWidgets('the line stands a little brighter than a divider '
          '(${brightness.name})', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: const Center(
              child: SizedBox(
                width: 320,
                child: HoverCardButtons(
                  atLeft: true,
                  buttons: SizedBox(width: 26, height: 26),
                  child: HoverCardSurface(children: [Text('fact')]),
                ),
              ),
            ),
          ),
        );

        final scheme = Theme.of(tester.element(divider)).colorScheme;
        final ground = scheme.surfaceContainerHighest.computeLuminance();
        double contrast(Color colour) =>
            (colour.computeLuminance() - ground).abs();
        final line = tester.widget<ColoredBox>(divider).color;
        expect(line, panelRule(Theme.of(tester.element(divider))));
        expect(contrast(line), greaterThan(contrast(scheme.outlineVariant)));
        expect(contrast(line), lessThan(contrast(scheme.outline)));
      });
    }

    testWidgets('no buttons, no line', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SizedBox(
              width: 320,
              child: HoverCardButtons(
                atLeft: true,
                buttons: SizedBox.shrink(),
                child: HoverCardSurface(children: [Text('fact')]),
              ),
            ),
          ),
        ),
      );

      expect(tester.getSize(divider).width, 0);
    });
  });
}
