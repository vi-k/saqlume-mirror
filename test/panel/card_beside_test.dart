import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/card_beside.dart';
import 'package:saqlume/window/window_layout.dart';

void main() {
  const window = Size(1200, 800);
  const card = Size(cardWidth, 150);
  final left = Rect.fromLTWH(0, 0, 300, 800);
  final right = Rect.fromLTWH(900, 0, 300, 800);

  test('a card of the left side stands right of it, level with its row', () {
    final row = Rect.fromLTWH(0, 200, 300, 22);
    expect(
      cardOrigin(
        row: row,
        side: left,
        on: WindowSide.left,
        window: window,
        card: card,
      ),
      const Offset(300 + WindowLayout.dividerWidth, 200),
    );
  });

  test('a card of the right side stands left of it', () {
    final row = Rect.fromLTWH(900, 200, 300, 22);
    expect(
      cardOrigin(
        row: row,
        side: right,
        on: WindowSide.right,
        window: window,
        card: card,
      ).dx,
      900 - WindowLayout.dividerWidth - cardWidth,
    );
  });

  test('a card with no room under its row rises just enough to fit', () {
    final row = Rect.fromLTWH(0, 760, 300, 22);
    expect(
      cardOrigin(
        row: row,
        side: left,
        on: WindowSide.left,
        window: window,
        card: card,
      ).dy,
      800 - cardMargin - 150,
    );
  });

  test('a window too narrow for a card beside keeps the card inside it', () {
    final row = Rect.fromLTWH(0, 200, 300, 22);
    final origin = cardOrigin(
      row: row,
      side: left,
      on: WindowSide.left,
      window: const Size(500, 800),
      card: card,
    );
    expect(origin.dx, 500 - cardMargin - cardWidth);
  });

  test('a pointer heading into the card is on its way', () {
    final at = Rect.fromLTWH(305, 100, cardWidth, 150);
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(295, 190),
        card: at,
      ),
      isTrue,
    );
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(400, 120),
        card: at,
      ),
      isTrue,
    );
  });

  test('a pointer going straight down or away is not', () {
    final at = Rect.fromLTWH(305, 100, cardWidth, 150);
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(280, 240),
        card: at,
      ),
      isFalse,
    );
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(260, 200),
        card: at,
      ),
      isFalse,
    );
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(300, 400),
        card: at,
      ),
      isFalse,
    );
  });

  test('a pointer exactly on the border of the triangle is not on its way', () {
    final at = Rect.fromLTWH(305, 100, cardWidth, 150);
    // On the edge from (280, 210) to the card's top-left corner (305, 100).
    expect(
      headsForCard(
        from: const Offset(280, 210),
        to: const Offset(292.5, 155),
        card: at,
      ),
      isFalse,
    );
  });

  test(
    'the layout gives the card its width and the window height less margins',
    () {
      final layout = CardBesideLayout(
        row: Rect.fromLTWH(0, 200, 300, 22),
        side: left,
        on: WindowSide.left,
      );
      final c = layout.getConstraintsForChild(BoxConstraints.tight(window));
      expect(c.minWidth, cardWidth);
      expect(c.maxWidth, cardWidth);
      expect(c.maxHeight, 800 - 2 * cardMargin);
    },
  );

  test(
    'the layout narrows the card for a window narrower than card and margins',
    () {
      final layout = CardBesideLayout(
        row: Rect.fromLTWH(0, 200, 300, 22),
        side: left,
        on: WindowSide.left,
      );
      final c = layout.getConstraintsForChild(
        BoxConstraints.tight(const Size(300, 800)),
      );
      expect(c.maxWidth, 300 - 2 * cardMargin);
    },
  );

  test('the layout relayouts when row, side or edge changes', () {
    final a = CardBesideLayout(
      row: Rect.fromLTWH(0, 200, 300, 22),
      side: left,
      on: WindowSide.left,
    );
    expect(
      a.shouldRelayout(
        CardBesideLayout(
          row: Rect.fromLTWH(0, 200, 300, 22),
          side: left,
          on: WindowSide.left,
        ),
      ),
      isFalse,
    );
    expect(
      a.shouldRelayout(
        CardBesideLayout(
          row: Rect.fromLTWH(0, 210, 300, 22),
          side: left,
          on: WindowSide.left,
        ),
      ),
      isTrue,
    );
    expect(
      a.shouldRelayout(
        CardBesideLayout(
          row: Rect.fromLTWH(0, 200, 300, 22),
          side: left,
          on: WindowSide.right,
        ),
      ),
      isTrue,
    );
  });
}
