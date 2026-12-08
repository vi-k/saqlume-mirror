@Tags(['macos'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/view/tree_bench.dart';
import 'package:saqlume/world/view/tree_signs.dart';

Widget app({VoidCallback? onClose}) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: TreeBench(mapScale: .8, onClose: onClose ?? () {}),
);
TreeBenchPainter painter(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<TreeBenchPainter>()
    .single;
InteractiveViewer viewer(WidgetTester t) =>
    t.widget(find.byKey(const Key('tree-bench-viewer')));

void main() {
  test('all trees fit their tiles at the original map scale', () {
    for (final width in [240.0, 800.0, 1400.0]) {
      for (final scale in [.4, 1.0, 2.5]) {
        final layout = TreeBenchLayout(Size(width, 500), scale);
        final feet = [
          for (var i = 0; i < Tree.values.length; i++) layout.foot(i),
        ];
        expect(feet.toSet().length, Tree.values.length);
        expect(layout.mapScale, scale);
        for (var i = 0; i < feet.length; i++) {
          final origin = layout.origin(i);
          final crown = Rect.fromLTRB(
            feet[i].dx - 8 * scale,
            feet[i].dy - 15 * scale,
            feet[i].dx + 8 * scale,
            feet[i].dy + scale,
          );
          final tile =
              origin & Size(layout.cell.width - 6, layout.cell.height - 6);
          expect(tile.contains(crown.topLeft), isTrue);
          expect(tile.contains(crown.bottomRight), isTrue);
          expect(crown.top, greaterThanOrEqualTo(origin.dy + 36));
          expect(crown.bottom, lessThan(origin.dy + layout.cell.height - 22));
        }
      }
    }
    expect(TreeSigns.redesigned, Tree.values.toSet());
  });

  testWidgets('catalogue has every name and is idle after painting', (t) async {
    var closed = false;
    await t.pumpWidget(app(onClose: () => closed = true));
    await t.pumpAndSettle();
    final words = AppLocalizations.of(t.element(find.byType(TreeBench)))!;
    expect(painter(t).names, [
      for (final tree in Tree.values) words.worldTree(tree.name),
    ]);
    expect(t.binding.hasScheduledFrame, isFalse);
    await t.pump(const Duration(seconds: 5));
    expect(t.binding.hasScheduledFrame, isFalse);
    await t.tap(find.byKey(const Key('tree-bench-close')));
    expect(closed, isTrue);
  });

  testWidgets('zoom, pan and reset preserve the map scale', (t) async {
    await t.pumpWidget(app());
    final transform = viewer(t).transformationController!;
    expect(viewer(t).minScale, 1);
    expect(viewer(t).maxScale, 4);
    await t.tap(find.byKey(const Key('tree-bench-zoom-4')));
    await t.pump();
    expect(transform.value.getMaxScaleOnAxis(), 4);
    final before = transform.value.clone();
    await t.drag(
      find.byKey(const Key('tree-bench-viewer')),
      const Offset(-100, -70),
    );
    await t.pump();
    expect(transform.value, isNot(before));
    await t.tap(find.byKey(const Key('tree-bench-zoom-2')));
    await t.pump();
    expect(transform.value.getMaxScaleOnAxis(), 2);
    await t.tap(find.byKey(const Key('tree-bench-reset')));
    await t.pump();
    expect(transform.value, Matrix4.identity());
    expect(painter(t).layout.mapScale, .8);
  });

  testWidgets(
    'narrow controls wrap and resizing keeps the catalogue reachable',
    (t) async {
      await t.binding.setSurfaceSize(const Size(280, 600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(app());
      expect(t.takeException(), isNull);
      expect(
        t.getSize(find.byKey(const Key('tree-bench-viewer'))).height,
        greaterThan(100),
      );
      final transform = viewer(t).transformationController!;
      transform.value = Matrix4.identity()..setTranslationRaw(0, -2000, 0);
      await t.binding.setSurfaceSize(const Size(1400, 600));
      await t.pump();
      await t.pump();
      final board = painter(t).layout.size;
      final viewport = t.getSize(find.byKey(const Key('tree-bench-viewer')));
      expect(
        transform.value.storage[13] + board.height,
        greaterThanOrEqualTo(viewport.height - 24),
      );
      expect(t.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('all tree models in ${brightness.name} theme', (t) async {
      await t.pumpWidget(app());
      final names = painter(t).names;
      final image = await t.runAsync(() async {
        var dir = File(Platform.resolvedExecutable).parent;
        while (!File('${dir.path}/material_fonts/Roboto-Regular.ttf')
            .existsSync()) {
          if (dir.path == dir.parent.path) {
            throw StateError('Flutter font not found');
          }
          dir = dir.parent;
        }
        final bytes = File('${dir.path}/material_fonts/Roboto-Regular.ttf')
            .readAsBytesSync();
        await (FontLoader(
          'TreeLabels',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        final layout = TreeBenchLayout(const Size(1050, 600), 2);
        final r = ui.PictureRecorder();
        TreeBenchPainter(
          layout: layout,
          names: names,
          brightness: brightness,
          fontFamily: 'TreeLabels',
        ).paint(Canvas(r), layout.size);
        final p = r.endRecording();
        final image = await p.toImage(
          layout.size.width.ceil(),
          layout.size.height.ceil(),
        );
        p.dispose();
        return image;
      });
      await expectLater(
        image!,
        matchesGoldenFile('../../../test/goldens/tree-catalog-${brightness.name}.png'),
      );
      image.dispose();
    });
  }
}
