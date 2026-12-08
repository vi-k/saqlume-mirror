import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/view/tree_signs.dart';

void main() {
  test('every tree stays within eight mask-compatible draw commands', () {
    for (final brightness in Brightness.values) {
      for (final tree in Tree.values) {
        final canvas = TestRecordingCanvas();
        TreeSigns.of(brightness).paint(canvas, tree, 15, 23, .6);
        final calls = canvas.invocations
            .map((c) => c.invocation.memberName)
            .toList();
        expect(calls, isNotEmpty, reason: tree.name);
        expect(calls.length, lessThanOrEqualTo(8), reason: tree.name);
        expect(
          calls.every(
            const {#drawPath, #drawLine, #drawOval, #drawCircle}.contains,
          ),
          isTrue,
          reason: tree.name,
        );
      }
    }
  });

  testWidgets('all growth stages fit the map culling and bench bounds', (
    t,
  ) async {
    await t.runAsync(() async {
      for (final brightness in Brightness.values) {
        for (final tree in Tree.values) {
          for (final growth in [.25, .6, 1.0]) {
            final r = ui.PictureRecorder();
            final c = Canvas(r)
              ..translate(128, 224)
              ..scale(12);
            TreeSigns.of(brightness).paint(c, tree, 0, 0, growth);
            final p = r.endRecording();
            final image = await p.toImage(256, 256);
            p.dispose();
            final pixels = (await image.toByteData())!.buffer.asUint8List();
            image.dispose();
            var painted = 0;
            final bounds = Rect.fromLTRB(
              -8 * growth,
              -15 * growth,
              8 * growth,
              growth,
            ).inflate(.1);
            for (var y = 0; y < 256; y++) {
              for (var x = 0; x < 256; x++) {
                if (pixels[(y * 256 + x) * 4 + 3] < 128) continue;
                painted++;
                expect(
                  bounds.contains(
                    Offset((x + .5 - 128) / 12, (y + .5 - 224) / 12),
                  ),
                  isTrue,
                  reason: '${tree.name} $brightness growth=$growth ($x,$y)',
                );
              }
            }
            expect(
              painted,
              greaterThan(0),
              reason: '${tree.name} growth=$growth',
            );
          }
        }
      }
    });
  });
}
