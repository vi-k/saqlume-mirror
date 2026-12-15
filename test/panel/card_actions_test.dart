import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/compact_block.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Material(child: Center(child: child)),
  );

  RowAction seen(VoidCallback? onPressed) => RowAction.sign(
    act: null,
    key: const Key('seen'),
    sign: const Icon(Icons.check),
    tooltip: 'Mark as seen',
    onPressed: onPressed,
  );

  testWidgets('a button in a card is a sign with a tooltip and no word', (
    tester,
  ) async {
    await tester.pumpWidget(host(CardActions(children: [seen(() {})])));

    expect(find.text('Mark as seen'), findsNothing);
    final tip = tester.widget<Tooltip>(
      find.descendant(
        of: find.byKey(const Key('seen')),
        matching: find.byType(Tooltip),
      ),
    );
    expect(tip.message, 'Mark as seen');
  });

  testWidgets('a button in a card is unframed and heard as a button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(host(CardActions(children: [seen(() {})])));

    final button = find.descendant(
      of: find.byKey(const Key('seen')),
      matching: find.byType(IconButton),
    );
    expect(button, findsOneWidget);
    // No frame, by the owner's word of 2026-10-19: the line between the
    // column and the facts says what the column is.
    final style = tester.widget<IconButton>(button).style;
    expect(style?.side?.resolve(const {}), isNull);
    expect(
      tester.getSemantics(button),
      isSemantics(isButton: true, isEnabled: true),
    );
    semantics.dispose();
  });

  /// «в карточках сделаем кнопки ближе друг к другу. можно, думаю, вообще
  /// убрать расстояние между ними».
  testWidgets('the buttons of a card stand in one column, one right under '
      'the other', (tester) async {
    await tester.pumpWidget(
      host(
        CardActions(
          children: [
            seen(() {}),
            RowAction.sign(
              act: null,
              key: const Key('bin'),
              sign: const Icon(Icons.delete),
              tooltip: 'Forget the phone',
              onPressed: () {},
            ),
          ],
        ),
      ),
    );

    final first = tester.getRect(find.byKey(const Key('seen')));
    final second = tester.getRect(find.byKey(const Key('bin')));
    expect(second.left, first.left);
    expect(second.top, first.bottom);
  });

  testWidgets('a button on a row stays a sign with a tooltip', (tester) async {
    await tester.pumpWidget(host(seen(() {})));

    expect(find.text('Mark as seen'), findsNothing);
    final tip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tip.message, 'Mark as seen');
  });

  testWidgets('a button in a card answers a press at its key', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(
      host(CardActions(children: [seen(() => pressed++)])),
    );

    await tester.tap(find.byKey(const Key('seen')));

    expect(pressed, 1);
  });

  testWidgets('a button with nothing to do does nothing', (tester) async {
    await tester.pumpWidget(host(CardActions(children: [seen(null)])));

    await tester.tap(find.byKey(const Key('seen')), warnIfMissed: false);

    final inkWell = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const Key('seen')),
        matching: find.byType(InkWell),
      ),
    );
    expect(inkWell.onTap, isNull);
  });

  /// How strongly the sign of the button keyed [key] is drawn: the product
  /// of the opacities between the button and its sign.
  double strength(WidgetTester tester, Key key, Finder sign) => tester
      .widgetList<Opacity>(
        find.ancestor(
          of: sign,
          matching: find.descendant(
            of: find.byKey(key),
            matching: find.byType(Opacity),
          ),
        ),
      )
      .fold(1.0, (strength, opacity) => strength * opacity.opacity);

  testWidgets('a dead button in a card reads dead whatever its own colour', (
    tester,
  ) async {
    // A sign that brings its own colour, as the red bin does.
    RowAction bin(VoidCallback? onPressed) => RowAction.sign(
      act: null,
      key: const Key('bin'),
      sign: const Icon(Icons.delete, color: Color(0xFFE53935)),
      tooltip: 'Forget the phone',
      onPressed: onPressed,
    );
    final sign = find.byIcon(Icons.delete);

    await tester.pumpWidget(host(CardActions(children: [bin(null)])));
    expect(strength(tester, const Key('bin'), sign), lessThan(0.5));

    await tester.pumpWidget(host(CardActions(children: [bin(() {})])));
    expect(strength(tester, const Key('bin'), sign), 1.0);
  });

  testWidgets('a button with nothing to do is dead on a row too', (
    tester,
  ) async {
    await tester.pumpWidget(host(seen(null)));

    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });

  Future<void> block(WidgetTester tester, {required bool lit}) =>
      tester.pumpWidget(
        host(
          SizedBox(
            width: 300,
            child: CompactBlock(
              title: 'b',
              empty: '',
              rows: [CompactRow(key: const Key('r'), label: 'row', lit: lit)],
            ),
          ),
        ),
      );

  Finder groundOf(WidgetTester tester) {
    final ground = Theme.of(tester.element(find.byKey(const Key('r'))))
        .hoverColor;
    return find.descendant(
      of: find.byKey(const Key('r')),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == ground,
      ),
    );
  }

  testWidgets('a lit row wears the hover ground', (tester) async {
    await block(tester, lit: true);

    expect(groundOf(tester), findsOneWidget);
  });

  testWidgets('a lit row the owner is working in shows it is lit', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 300,
          child: CompactBlock(
            title: 'b',
            empty: '',
            rows: [
              CompactRow(
                key: const Key('r'),
                label: 'row',
                lit: true,
                here: true,
              ),
            ],
          ),
        ),
      ),
    );
    final theme = Theme.of(tester.element(find.byKey(const Key('r'))));

    // Laid over the ground of the row he works in, not under it, where that
    // ground hid it.
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is HereRowGround && w.frame == hereFrame(theme),
        ),
        matching: groundOf(tester),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a row that is not lit wears no ground', (tester) async {
    await block(tester, lit: false);

    expect(groundOf(tester), findsNothing);
  });
}
