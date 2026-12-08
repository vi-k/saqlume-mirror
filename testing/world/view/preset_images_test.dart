import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/preset_preview.dart';
import 'package:saqlume/world/view/start_form.dart';
import 'package:saqlume/world/view/world_painter.dart';

void main() {
  late Map<Preset, World> worlds;
  late ui.Image pixel;
  setUpAll(() async {
    final source = PresetPreviews();
    await source.prepare();
    worlds = {for (final p in Preset.values) p: source.worldOf(p)!};
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.white, BlendMode.src);
    final drawing = recorder.endRecording();
    pixel = await drawing.toImage(1, 1);
    drawing.dispose();
    source.dispose();
  });
  tearDownAll(() => pixel.dispose());

  PresetPreviews cache({Future<ui.Image> Function(World, double)? rasterize}) =>
      PresetPreviews(
        grow: () async => worlds,
        rasterize: rasterize ?? (_, _) async => pixel.clone(),
      );

  test('forms share an image set and the last set survives closing', () async {
    var calls = 0;
    final source = cache(
      rasterize: (_, _) async {
        calls++;
        return pixel.clone();
      },
    );
    final a = source.acquireImages(1);
    final b = source.acquireImages(1);
    expect(b, same(a));
    final first = a.prepare();
    expect(b.prepare(), same(first));
    await first;
    final image = a.imageOf(Preset.taiga)!;
    a.release();
    b.release();
    expect(image.debugDisposed, isFalse);
    final again = source.acquireImages(1);
    expect(again.imageOf(Preset.taiga), same(image));
    await again.prepare();
    expect(calls, 15);
    again.release();
    source.dispose();
    expect(image.debugDisposed, isTrue);
  });

  test('an old scale lives until its last form releases it', () async {
    final source = cache();
    final old = source.acquireImages(1);
    await old.prepare();
    final image = old.imageOf(Preset.taiga)!;
    final next = source.acquireImages(2);
    await next.prepare();
    expect(image.debugDisposed, isFalse);
    expect(next.imageOf(Preset.taiga), isNot(same(image)));
    old.release();
    expect(image.debugDisposed, isTrue);
    final kept = next.imageOf(Preset.taiga)!;
    next.release();
    expect(kept.debugDisposed, isFalse);
    source.dispose();
    expect(kept.debugDisposed, isTrue);
  });

  test('an evicted in-flight render disposes its late image', () async {
    final pending = Completer<ui.Image>();
    var oldCalls = 0;
    final source = cache(
      rasterize: (_, ratio) async {
        if (ratio == 1) {
          oldCalls++;
          return pending.future;
        }
        return pixel.clone();
      },
    );
    final old = source.acquireImages(1);
    final waiting = old.prepare();
    await pumpEventQueue();
    expect(oldCalls, 1);
    final next = source.acquireImages(2);
    old.release();
    final lateImage = pixel.clone();
    pending.complete(lateImage);
    await waiting;
    expect(lateImage.debugDisposed, isTrue);
    expect(oldCalls, 1);
    await next.prepare();
    expect(next.isReady, isTrue);
    next.release();
    source.dispose();
  });

  test('retry preserves completed images and fills the rest', () async {
    var calls = 0;
    final source = cache(
      rasterize: (_, _) async {
        if (++calls == 4) throw StateError('raster failed');
        return pixel.clone();
      },
    );
    final images = source.acquireImages(1);
    await expectLater(images.prepare(), throwsStateError);
    final first = images.imageOf(Preset.taiga);
    expect(first, isNotNull);
    expect(images.isReady, isFalse);
    await images.prepare();
    expect(images.imageOf(Preset.taiga), same(first));
    expect(images.isReady, isTrue);
    expect(calls, 16);
    images.release();
    source.dispose();
  });

  test('disposing the cache during rendering frees the late result', () async {
    final pending = Completer<ui.Image>();
    final started = Completer<void>();
    final source = cache(
      rasterize: (_, _) {
        started.complete();
        return pending.future;
      },
    );
    final images = source.acquireImages(1);
    final waiting = images.prepare();
    await started.future;
    source.dispose();
    final lateImage = pixel.clone();
    pending.complete(lateImage);
    await waiting;
    expect(lateImage.debugDisposed, isTrue);
    images.release();
    expect(() => source.acquireImages(1), throwsStateError);
  });

  for (final ratio in [1.0, 2.0]) {
    test('all raster previews match the former painter at ${ratio}x', () async {
      final source = PresetPreviews(grow: () async => worlds);
      final images = source.acquireImages(ratio);
      await images.prepare();
      for (final preset in Preset.values) {
        final land = WorldPicture();
        final recorder = ui.PictureRecorder();
        WorldPainter(
          world: worlds[preset]!,
          brightness: Brightness.light,
          picture: land,
        ).paint(
          Canvas(recorder)
            ..scale(ratio)
            ..clipRRect(
              RRect.fromRectAndRadius(
                const Rect.fromLTWH(0, 0, 160, 100),
                const Radius.circular(8),
              ),
            ),
          const Size(160, 100),
        );
        final drawing = recorder.endRecording();
        final expected = await drawing.toImage(
          (160 * ratio).round(),
          (100 * ratio).round(),
        );
        final actual = images.imageOf(preset)!;
        expect(actual.width, expected.width);
        expect(actual.height, expected.height);
        expect(
          (await actual.toByteData())!.buffer.asUint8List(),
          (await expected.toByteData())!.buffer.asUint8List(),
          reason: preset.name,
        );
        expected.dispose();
        drawing.dispose();
        land.dispose();
      }
      images.release();
      source.dispose();
    });
  }

  testWidgets('two forms clear an error after either one retries', (t) async {
    var calls = 0;
    final source = cache(
      rasterize: (_, _) async {
        if (++calls == 1) throw StateError('raster failed');
        return pixel.clone();
      },
    );
    try {
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Row(
              children: [
                for (var i = 0; i < 2; i++)
                  Expanded(
                    child: StartForm(
                      key: ValueKey(i),
                      previews: source,
                      onCreate: (_) {},
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Retry pictures'), findsNWidgets(2));
      await t.tap(find.text('Retry pictures').last);
      await t.pumpAndSettle();
      expect(find.byType(RawImage), findsNWidgets(30));
      expect(find.text('Retry pictures'), findsNothing);
      expect(calls, 16);
    } finally {
      await t.pumpWidget(const SizedBox());
      source.dispose();
    }
  });

  testWidgets(
    'visible preparation yields frames and replaces the screen scale',
    (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      final ratios = <double>[];
      final source = cache(
        rasterize: (_, ratio) async {
          ratios.add(ratio);
          return pixel.clone();
        },
      );
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StartForm(previews: source, onCreate: (_) {}),
          ),
        ),
      );
      for (var i = 0; i < 20 && ratios.length < 15; i++) {
        final before = ratios.length;
        await t.pump(const Duration(milliseconds: 16));
        expect(ratios.length - before, lessThanOrEqualTo(1));
      }
      await t.pumpAndSettle();
      expect(ratios, List.filled(15, 1.0));
      final old = t.widgetList<RawImage>(find.byType(RawImage)).first.image!;
      t.view.devicePixelRatio = 2;
      await t.pumpAndSettle();
      expect(ratios, [...List.filled(15, 1.0), ...List.filled(15, 2.0)]);
      expect(old.debugDisposed, isTrue);
      expect(find.byType(RawImage), findsNWidgets(15));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      source.dispose();
    },
  );
}
