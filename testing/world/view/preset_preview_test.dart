import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/view/preset_preview.dart';
import 'package:saqlume/world/view/start_form.dart';

Widget _form(
  PresetPreviews previews, {
  ValueChanged<StartConditions>? create,
}) => MaterialApp(
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(
    body: StartForm(previews: previews, onCreate: create ?? (_) {}),
  ),
);

Iterable<RawImage> _images(WidgetTester t) =>
    t.widgetList<RawImage>(find.byType(RawImage));

void main() {
  late Map<Preset, World> worlds;
  late ui.Image pixel;
  setUpAll(() async {
    final previews = PresetPreviews();
    await previews.prepare();
    worlds = {for (final p in Preset.values) p: previews.worldOf(p)!};
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.white, BlendMode.src);
    final drawing = recorder.endRecording();
    pixel = await drawing.toImage(1, 1);
    drawing.dispose();
    previews.dispose();
  });

  tearDownAll(() => pixel.dispose());

  PresetPreviews testPreviews({Future<Map<Preset, World>> Function()? grow}) {
    final previews = PresetPreviews(
      grow: grow,
      rasterize: (_, _) async => pixel.clone(),
    );
    addTearDown(previews.dispose);
    return previews;
  }

  test('background worlds match the former synchronous previews', () {
    for (final p in Preset.values) {
      final expected = World.create(
        StartConditions.of(p),
        presetPreviewSeed,
        size: WorldLand.baseSize,
      );
      while (expected.phase != WorldPhase.life) {
        expected.step();
      }
      expect(worlds[p]!.toJson(), expected.toJson(), reason: p.name);
    }
  });

  test(
    'concurrent requests share work and completed worlds stay cached',
    () async {
      final pending = Completer<Map<Preset, World>>();
      var calls = 0;
      final previews = PresetPreviews(
        grow: () {
          calls++;
          return pending.future;
        },
      );
      final first = previews.prepare();
      final second = previews.prepare();
      expect(calls, 1);
      expect(identical(first, second), isTrue);
      expect(previews.worldOf(Preset.taiga), isNull);
      pending.complete(worlds);
      await first;
      await previews.prepare();
      expect(calls, 1);
      expect(previews.worldOf(Preset.taiga), same(worlds[Preset.taiga]));
    },
  );

  for (final synchronous in [false, true]) {
    test(
      'a ${synchronous ? 'sync' : 'async'} failure can be retried',
      () async {
        var calls = 0;
        final previews = PresetPreviews(
          grow: () {
            if (++calls == 1) {
              if (synchronous) throw StateError('failed');
              return Future.error(StateError('failed'));
            }
            return Future.value(worlds);
          },
        );
        await expectLater(previews.prepare(), throwsStateError);
        expect(previews.isReady, isFalse);
        await previews.prepare();
        expect(previews.isReady, isTrue);
        expect(calls, 2);
      },
    );
  }

  testWidgets('selection and creation work before the previews finish', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final pending = Completer<Map<Preset, World>>();
    final previews = testPreviews(grow: () => pending.future);
    final sent = <StartConditions>[];
    await t.pumpWidget(_form(previews, create: sent.add));
    expect(_images(t), isEmpty);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(15));
    await t.tap(find.byKey(const Key('preset-taiga')));
    await t.pump();
    await t.ensureVisible(find.byType(FilledButton));
    await t.tap(find.byType(FilledButton));
    expect(sent.single.preset, Preset.taiga);
    pending.complete(worlds);
    await t.pumpAndSettle();
    expect(_images(t).length, 15);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('closing during loading keeps the result for the next form', (
    t,
  ) async {
    final pending = Completer<Map<Preset, World>>();
    var calls = 0;
    final previews = testPreviews(
      grow: () {
        calls++;
        return pending.future;
      },
    );
    await t.pumpWidget(_form(previews));
    await t.pumpWidget(const SizedBox());
    pending.complete(worlds);
    await t.pump();
    expect(t.takeException(), isNull);
    await t.pumpWidget(_form(previews));
    await t.pumpAndSettle();
    expect(_images(t).length, 15);
    expect(calls, 1);
    final firstImages = _images(t).map((p) => p.image).toList();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_form(previews));
    expect(previews.worldOf(Preset.taiga), same(worlds[Preset.taiga]));
    expect(_images(t).first.image, same(firstImages.first));
  });

  testWidgets('a replaced cache ignores the old load failure', (t) async {
    final oldLoad = Completer<Map<Preset, World>>();
    final nextLoad = Completer<Map<Preset, World>>();
    final oldPreviews = testPreviews(grow: () => oldLoad.future);
    final nextPreviews = testPreviews(grow: () => nextLoad.future);
    await t.pumpWidget(_form(oldPreviews));
    await t.pumpWidget(_form(nextPreviews));
    oldLoad.completeError(StateError('old request failed'));
    await t.pump();
    expect(find.text('Retry pictures'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(15));
    nextLoad.complete(worlds);
    await t.pumpAndSettle();
    expect(_images(t).length, 15);
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed load stops waiting and the retry fills the cards', (
    t,
  ) async {
    final pending = Completer<Map<Preset, World>>();
    var calls = 0;
    final previews = testPreviews(
      grow: () => ++calls == 1 ? pending.future : Future.value(worlds),
    );
    await t.pumpWidget(_form(previews));
    pending.completeError(StateError('failed'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await t.tap(find.text('Retry pictures'));
    await t.pumpAndSettle();
    expect(_images(t).length, 15);
    expect(calls, 2);
  });
}
