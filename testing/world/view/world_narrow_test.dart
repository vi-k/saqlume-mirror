@Tags(['macos'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/start_form.dart';
import 'package:saqlume/world/view/world_page.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import '../../../test/support/grow_here.dart';
import '../../../test/support/prepare_preset_images.dart';

const _frameKey = Key('narrow-world-frame');

Widget _app(WorldRunner runner, {bool debug = true}) => MaterialApp(
  theme: saqlumeTheme.copyWith(
    textTheme: saqlumeTheme.textTheme.apply(fontFamily: 'WorldGolden'),
  ),
  locale: const Locale('ru'),
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: RepaintBoundary(
    key: _frameKey,
    child: Scaffold(
      body: WorldPage(runner: runner, debugControls: debug),
    ),
  ),
);

WorldRunner _runner() => WorldRunner(
  store: MemoryWorldStore(),
  growWorld: growHere,
  newSeed: () => 1,
)..speed = 0;

void _surface(WidgetTester t, double width) {
  t.view.physicalSize = Size(width, width / .6);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> _shot(WidgetTester t, String name) async {
  expect(t.takeException(), isNull);
  await expectLater(
    find.byKey(_frameKey),
    matchesGoldenFile('../../../test/goldens/world-narrow-$name.png'),
  );
}

void main() {
  setUpAll(() => preparePresetImages(pixelRatio: 1));
  setUpAll(() async {
    // Ahem wraps the debug buttons beyond the page. Use the same readable
    // font on macOS and CI, supplied by the Flutter SDK's material assets.
    final config = File('.dart_tool/package_config.json').absolute;
    final packages =
        (jsonDecode(await config.readAsString())
                as Map<String, dynamic>)['packages']
            as List<dynamic>;
    final flutter = packages.cast<Map<String, dynamic>>().singleWhere(
      (package) => package['name'] == 'flutter',
    );
    final sdk = Directory.fromUri(
      config.uri.resolve(flutter['rootUri'] as String),
    ).parent.parent;
    final loader = FontLoader('WorldGolden');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      final font = File(
        '${sdk.path}/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf',
      );
      loader.addFont(font.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  });
  for (final width in [360.0, 480.0]) {
    testWidgets('the start form fits a $width wide page of shape 0.6', (
      t,
    ) async {
      _surface(t, width);
      final runner = _runner();
      try {
        await t.pumpWidget(_app(runner));
        await t.pumpAndSettle();
        for (final preset in Preset.values) {
          final card = t.getRect(find.byKey(Key('preset-${preset.name}')));
          expect(card.left, greaterThanOrEqualTo(0));
          expect(card.right, lessThanOrEqualTo(width));
        }
        await _shot(t, '${width.toInt()}-form');

        final volcano = find.byKey(const Key('preset-volcanicIsland'));
        await t.ensureVisible(volcano);
        await t.pumpAndSettle();
        await t.tap(volcano);
        await t.pumpAndSettle();
        final scroll = t
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(StartForm),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        scroll.jumpTo(scroll.maxScrollExtent);
        await t.pumpAndSettle();
        final frame = Offset.zero & Size(width, width / .6);
        for (final control in [
          find.byKey(const Key('amount-water')),
          find.byKey(const Key('amount-forest')),
          find.byKey(const Key('amount-mountains')),
          find.byKey(const Key('world-fire')),
          find.byType(FilledButton),
        ]) {
          await t.ensureVisible(control);
          await t.pumpAndSettle();
          final box = t.getRect(control);
          expect(frame.contains(box.topLeft), isTrue, reason: '$control');
          expect(frame.contains(box.bottomRight), isTrue, reason: '$control');
        }
        expect(
          t.widget<FilledButton>(find.byType(FilledButton)).enabled,
          isTrue,
        );
        scroll.jumpTo(scroll.maxScrollExtent);
        await t.pumpAndSettle();
        await _shot(t, '${width.toInt()}-settings');
      } finally {
        await t.pumpWidget(const SizedBox());
        runner.dispose();
      }
    });
  }

  testWidgets('the narrow world and its controls stay inside the page', (
    t,
  ) async {
    _surface(t, 360);
    final runner = _runner();
    try {
      await runner.create(
        StartConditions.of(Preset.volcanicIsland),
        aspect: .6,
        size: 52,
      );
      runner.speed = 0;
      while (runner.world!.phase != WorldPhase.life) {
        runner.world!.step();
      }
      await t.pumpWidget(_app(runner));
      await t.pumpAndSettle();
      final tick = runner.world!.tick;
      final frame = Offset.zero & const Size(360, 600);
      for (final button
          in find
              .descendant(
                of: find.byKey(const Key('world-debug')),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              )
              .evaluate()) {
        final box = t.getRect(find.byWidget(button.widget));
        expect(frame.contains(box.topLeft), isTrue);
        expect(frame.contains(box.bottomRight), isTrue);
      }
      await _shot(t, '360-world-debug');
      await t.pumpWidget(_app(runner, debug: false));
      await t.pumpAndSettle();
      await _shot(t, '360-world');
      expect(runner.world!.tick, tick);
    } finally {
      await t.pumpWidget(const SizedBox());
      runner.dispose();
    }
  });
}
