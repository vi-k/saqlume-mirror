import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

/// The frames' colour, and the white around it: one pair for a light picture
/// and a dark one.
const markColour = Color(0xFFE5484D);
const _around = Color(0xFFFFFFFF);

/// How tall a frame's number stands on a picture of [size] pixels: 22 as an
/// agent sees it, which gets a large one made smaller to about 1568 pixels
/// on its longer side; on a small one no more than about a third of its
/// shorter side.
double markUnit(Size size) => math.min(
  math.max(22, size.longestSide / 1568 * 22),
  size.shortestSide * 0.35,
);

/// Draws the frames [marks], each with its number [unit] tall, on a picture
/// of [size]: over the frame's upper left corner, and kept on the picture.
void paintMarks(
  Canvas canvas,
  Iterable<({int number, Rect rect})> marks, {
  required Size size,
  required double unit,
}) {
  Paint line(Color colour, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..color = colour;
  for (final (number: _, :rect) in marks) {
    final frame = RRect.fromRectAndRadius(rect, Radius.circular(unit * 0.2));
    canvas
      ..drawRRect(frame, line(_around, unit * 0.22))
      ..drawRRect(frame, line(markColour, unit * 0.12));
  }
  // Over every frame: one drawn later does not cross out a number.
  final taken = <Rect>[];
  for (final (:number, :rect) in marks) {
    final words = TextPainter(
      text: TextSpan(
        text: '$number',
        style: TextStyle(
          fontSize: unit * 0.66,
          height: 1,
          fontWeight: FontWeight.w700,
          color: _around,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final box = markNumberBox(
      rect,
      words.width,
      size: size,
      unit: unit,
      taken: taken,
    );
    taken.add(box);
    final badge = RRect.fromRectAndRadius(box, Radius.circular(unit / 2));
    canvas
      ..drawRRect(badge.inflate(unit * 0.06), Paint()..color = _around)
      ..drawRRect(badge, Paint()..color = markColour);
    words
      ..paint(canvas, box.center - Offset(words.width / 2, words.height / 2))
      ..dispose();
  }
}

/// Where the number of the frame [rect] stands, its digits [digits] wide:
/// over the corner and most of it above, what is marked left seen; moved as
/// little as keeps it on a picture of [size], its white edge too. Where a
/// number drawn before stands, one of [taken], it goes on to the right, and
/// with no room there, below: of two frames begun in one corner both numbers
/// are read.
@visibleForTesting
Rect markNumberBox(
  Rect rect,
  double digits, {
  required Size size,
  required double unit,
  List<Rect> taken = const [],
}) {
  final width = math.max(unit, digits + unit * 0.5);
  final edge = unit * 0.06;
  double kept(double at, double length, double room) =>
      at.clamp(edge, math.max(edge, room - length - edge)).toDouble();
  final first = Rect.fromLTWH(
    kept(rect.left - unit * 0.3, width, size.width),
    kept(rect.top - unit * 0.7, unit, size.height),
    width,
    unit,
  );
  final apart = edge * 2;
  for (
    var row = first;
    row == first || row.bottom + edge <= size.height;
    row = row.translate(0, unit + apart)
  ) {
    for (var box = row; box == row || box.right + edge <= size.width;) {
      final there = taken.where(box.inflate(edge).overlaps).firstOrNull;
      if (there == null) return box;
      box = Rect.fromLTWH(there.right + apart, row.top, width, unit);
    }
  }
  // No room for one more: over the others.
  return first;
}
