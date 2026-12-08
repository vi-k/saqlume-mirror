import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import '../window/window_layout.dart';

/// How wide a hover card stands, whatever the width of the side it belongs to.
const cardWidth = 320.0;

/// The gap kept between a hover card and the edge of the window.
const cardMargin = 8.0;

/// Where the top-left corner of a card of size [card] stands: beside [side]
/// (past the divider, on the window's inner side), level with [row], and
/// pushed back inside the window by [cardMargin] when it would stick out.
///
/// With [top], the card's top stays there instead, whatever its height: the
/// pointer is on the card, and a card that slid to fit would move from under
/// it. Sticking out at the bottom is the lesser evil.
Offset cardOrigin({
  required Rect row,
  required Rect side,
  required WindowSide on,
  required Size window,
  required Size card,
  double? top,
}) {
  final x = switch (on) {
    WindowSide.left => side.right + WindowLayout.dividerWidth,
    WindowSide.right => side.left - WindowLayout.dividerWidth - card.width,
  };
  return Offset(
    _within(x, window.width - card.width),
    top ?? _within(row.top, window.height - card.height),
  );
}

double _within(double value, double farEdge) {
  final high = farEdge - cardMargin;
  if (high < cardMargin) return cardMargin;
  return math.min(math.max(value, cardMargin), high);
}

/// Whether the pointer moving from [from] to [to] is on its way into [card]:
/// it is already there, or it sits strictly inside the triangle from [from] to
/// the two corners of the card's edge nearest to it. A point on the triangle's
/// border is not on its way.
bool headsForCard({
  required Offset from,
  required Offset to,
  required Rect card,
}) {
  if (card.contains(to)) return true;
  final x = card.left >= from.dx ? card.left : card.right;
  final a = Offset(x, card.top);
  final b = Offset(x, card.bottom);
  final d1 = _cross(from, a, to);
  final d2 = _cross(a, b, to);
  final d3 = _cross(b, from, to);
  return (d1 > 0 && d2 > 0 && d3 > 0) || (d1 < 0 && d2 < 0 && d3 < 0);
}

double _cross(Offset p, Offset q, Offset r) =>
    (q.dx - p.dx) * (r.dy - p.dy) - (q.dy - p.dy) * (r.dx - p.dx);

/// Lays a hover card out beside its side, level with [row]. [row] and [side]
/// are in the coordinates of the overlay the card is laid out in, whose size
/// is the window's.
class CardBesideLayout extends SingleChildLayoutDelegate {
  const CardBesideLayout({
    required this.row,
    required this.side,
    required this.on,
    this.top,
    this.fitted = false,
  });

  final Rect row;
  final Rect side;
  final WindowSide on;

  /// Whether the card is as wide as what it says, up to [cardWidth], rather
  /// than [cardWidth] whatever it says: the card of a block's heading, by the
  /// owner's word of 2026-11-09, «пусть размер меню-карточки не будет идти
  /// вслед за карточками. пусть будет размер под текст».
  final bool fitted;

  /// Where the card's top stays while the pointer is on it; null lets it
  /// stand level with [row]. See [cardOrigin].
  final double? top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final window = constraints.biggest;
    final width = math.max(
      0.0,
      math.min(cardWidth, window.width - 2 * cardMargin),
    );
    return BoxConstraints(
      minWidth: fitted ? 0 : width,
      maxWidth: width,
      maxHeight: math.max(0.0, window.height - 2 * cardMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => cardOrigin(
    row: row,
    side: side,
    on: on,
    window: size,
    card: childSize,
    top: top,
  );

  @override
  bool shouldRelayout(CardBesideLayout oldDelegate) =>
      row != oldDelegate.row ||
      side != oldDelegate.side ||
      on != oldDelegate.on ||
      top != oldDelegate.top ||
      fitted != oldDelegate.fitted;
}
