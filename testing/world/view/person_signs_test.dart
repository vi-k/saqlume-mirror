import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/view/person_signs.dart';

void main() {
  /// The rows, top and bottom, of what a person drawn [wading] or not,
  /// a [child] or grown, with the feet or the water at row 40 of a page
  /// 40 wide and 60 high, puts on it, at a scale of 2.
  Future<(int, int)> rows(
    WidgetTester t, {
    required bool wading,
    bool child = false,
  }) async {
    final bytes = await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec)..scale(2);
      PersonSigns.paint(
        c,
        10,
        20,
        0,
        child: child,
        female: true,
        stride: 0.6,
        brightness: Brightness.light,
        wading: wading,
      );
      final image = await rec.endRecording().toImage(40, 60);
      final data = await image.toByteData();
      image.dispose();
      return data!;
    });
    int? top, bottom;
    for (var y = 0; y < 60; y++) {
      for (var x = 0; x < 40; x++) {
        if (bytes!.getUint8((y * 40 + x) * 4 + 3) > 0) {
          top ??= y;
          bottom = y;
        }
      }
    }
    return (top!, bottom!);
  }

  testWidgets('a person wading stands in the water up to the waist', (t) async {
    for (final child in [false, true]) {
      final k = child ? PersonSigns.childScale : 1.0;
      final (standTop, standBottom) = await rows(
        t,
        wading: false,
        child: child,
      );
      final (wadeTop, wadeBottom) = await rows(t, wading: true, child: child);
      // Standing, the feet come down to the cell; wading, nothing shows
      // below the ring round the waist at the water.
      expect(standBottom, greaterThanOrEqualTo(39), reason: 'child $child');
      expect(
        wadeBottom,
        lessThanOrEqualTo(40 + PersonSigns.rippleHeight * k + 1),
        reason: 'child $child',
      );
      // The head is as much lower as the person is deep in the water.
      expect(
        wadeTop - standTop,
        closeTo(2 * PersonSigns.wadingDepth * k, 1.5),
        reason: 'child $child',
      );
    }
  });

  testWidgets('the ring of water goes round a person wading, behind and in '
      'front', (t) async {
    // The far half of the ring lies behind the person, under the figure;
    // the near half in front of the water line, where nothing of the
    // figure is left. So at the top of the ring, in the middle, the figure
    // shows as it does just above the ring.
    for (final dir in [0, 1, 2, 3]) {
      for (final child in [false, true]) {
        const s = 20.0, cx = 10.0, cy = 20.0;
        final bytes = await t.runAsync(() async {
          final rec = ui.PictureRecorder();
          final c = Canvas(rec)..scale(s);
          PersonSigns.paint(
            c,
            cx,
            cy,
            dir,
            child: child,
            female: true,
            stride: 0,
            brightness: Brightness.light,
            wading: true,
          );
          final image = await rec.endRecording().toImage(400, 600);
          final data = await image.toByteData();
          image.dispose();
          return data!;
        });
        final k = child ? PersonSigns.childScale : 1.0;
        List<int> at(double y) {
          final o = ((y * s).round() * 400 + (cx * s).round()) * 4;
          return [for (var i = 0; i < 4; i++) bytes!.getUint8(o + i)];
        }

        final ring = at(cy - PersonSigns.rippleHeight * k / 2);
        final above = at(cy - PersonSigns.rippleHeight * k / 2 - .8);
        expect(above[3], 255, reason: 'dir $dir child $child: the figure');
        // The figure's own shade changes a little down its body; the ring,
        // half white, over it would lighten it by half.
        final lighter = [for (var i = 0; i < 3; i++) ring[i] - above[i]]
            .reduce(math.max);
        expect(
          lighter,
          lessThan(20),
          reason:
              'dir $dir child $child: the far half under the figure, '
              '$ring against $above',
        );
      }
    }
  });
  testWidgets('a builder carries a bundle of poles', (t) async {
    Future<ByteData> drawn({required bool carrying}) async {
      final bytes = await t.runAsync(() async {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)..scale(2);
        PersonSigns.paint(
          c,
          10,
          20,
          1,
          child: false,
          female: false,
          stride: 0.6,
          brightness: Brightness.light,
          carrying: carrying,
        );
        final image = await rec.endRecording().toImage(40, 60);
        final data = await image.toByteData();
        image.dispose();
        return data!;
      });
      return bytes!;
    }

    final plain = await drawn(carrying: false);
    final laden = await drawn(carrying: true);
    var changed = 0;
    for (var k = 0; k < plain.lengthInBytes; k += 4) {
      if (plain.getUint32(k) != laden.getUint32(k)) changed++;
    }
    expect(changed, greaterThan(10));
  });
}
