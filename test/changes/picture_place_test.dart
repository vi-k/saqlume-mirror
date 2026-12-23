import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/changes/picture_place.dart';

void main() {
  PictureRoom room(double width, double height, {Size? field}) => PictureRoom(
    field: field ?? const Size(1000, 500),
    room: Size(width, height),
    ratio: 2,
  );
  Offset close(Offset offset) => Offset(
    (offset.dx * 1000).roundToDouble() / 1000,
    (offset.dy * 1000).roundToDouble() / 1000,
  );

  test('the whole is seen, and no larger than it is', () {
    expect(room(400, 400).fit, 0.4);
    expect(room(400, 400).fitted, const Rect.fromLTWH(0, 100, 400, 200));
    // Two points of the screen in one of the window's.
    expect(room(900, 900).fit, 0.5);
    expect(room(900, 900).matrixOf(null), Matrix4.identity());
    expect(room(900, 900).placeOf(Matrix4.identity()), isNull);
  });

  test('a place is the same in every room, there and back', () {
    const place = PicturePlace(scale: 3, centre: Offset(700, 120));
    for (final at in [room(400, 400), room(190, 400), room(1200, 90)]) {
      final matrix = at.matrixOf(place);
      final read = at.placeOf(matrix)!;
      expect(read.scale, closeTo(3, 1e-9));
      expect(close(read.centre), place.centre);
      // The point named stands in the middle, at the scale named.
      final under = at.under(matrix);
      expect(under.width, closeTo(3000, 1e-6));
      expect(
        close(under.topLeft + place.centre * 3),
        close(at.room.center(Offset.zero)),
      );
    }
  });

  test('a picture grown keeps the place looked at', () {
    const place = PicturePlace(scale: 2, centre: Offset(10, 20));
    final before = room(400, 400);
    final after = room(400, 400, field: const Size(1000, 900));
    expect(
      close(before.under(before.matrixOf(place)).topLeft),
      close(after.under(after.matrixOf(place)).topLeft),
    );
  });

  test('a view with no room, and a picture of nothing, throw nothing', () {
    const place = PicturePlace(scale: 2, centre: Offset(10, 20));
    for (final at in [room(0, 0), room(100, 100, field: Size.zero)]) {
      expect(at.under(at.matrixOf(place)).isFinite, isTrue);
      expect(at.under(at.matrixOf(null)).isFinite, isTrue);
    }
  });
}
