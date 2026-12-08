import 'dart:ui' as ui;
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/animal_bench.dart';
import 'package:saqlume/world/view/cell_words.dart';
import 'package:saqlume/world/view/person_bench.dart';
import 'package:saqlume/world/view/start_form.dart';
import 'package:saqlume/world/view/tree_bench.dart';
import 'package:saqlume/world/view/world_page.dart';
import 'package:saqlume/world/view/world_painter.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import '../../../test/support/grow_here.dart';
import '../../../test/support/prepare_preset_images.dart';

/// The broadleaf forest, the middle of the presets.
final _forest = StartConditions.of(Preset.broadleaf);

/// The names of the presets, in their order.
List<String> _presetNames(AppLocalizations w) => [
  w.worldPresetTaiga,
  w.worldPresetJungle,
  w.worldPresetHighlands,
  w.worldPresetMidlands,
  w.worldPresetSteppe,
  w.worldPresetDesert,
  w.worldPresetLakeland,
  w.worldPresetTundra,
  w.worldPresetBroadleaf,
  w.worldPresetSavanna,
  w.worldPresetMarsh,
  w.worldPresetArchipelago,
  w.worldPresetDrySubtropics,
  w.worldPresetDelta,
  w.worldPresetVolcanicIsland,
];

/// Whether the «Create» button can be pressed.
bool _canCreate(WidgetTester t, AppLocalizations words) => t
    .widget<FilledButton>(
      find.ancestor(
        of: find.text(words.worldCreate),
        matching: find.byType(FilledButton),
      ),
    )
    .enabled;

/// A runner on a memory store. It is stopped by [_finish] at the end of the
/// test body: its periodic timers must be gone before the binding checks for
/// pending ones, which happens before the tear-downs run.
WorldRunner _runner() {
  return WorldRunner(
    growWorld: growHere,
    store: MemoryWorldStore(),
    newSeed: () => 3,
  );
}

/// Takes the page off the screen, then stops [runner].
Future<void> _finish(WidgetTester t, WorldRunner runner) async {
  await t.pumpWidget(const SizedBox());
  runner.dispose();
}

/// A widget test with a fresh runner. The page is taken off and the runner
/// stopped even when an expectation fails, so a failure shows as itself and
/// not as a pending timer.
void _test(
  String name,
  Future<void> Function(WidgetTester t, WorldRunner runner) body,
) {
  testWidgets(name, (t) async {
    final runner = _runner();
    try {
      await body(t, runner);
    } finally {
      await _finish(t, runner);
    }
  });
}

/// A surface tall enough for the whole start form.
Future<void> _tall(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

Widget _app(
  WorldRunner runner, {
  Locale locale = const Locale('en'),
  bool debugControls = true,
  Brightness brightness = Brightness.light,
  ValueListenable<bool>? windowInSight,
  double Function(double windowWidth)? newWorldNarrows,
  bool covered = false,
}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness),
    themeAnimationDuration: Duration.zero,
    locale: locale,
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: WorldPage(
        runner: runner,
        windowInSight: windowInSight,
        debugControls: debugControls,
        newWorldNarrows: newWorldNarrows,
        covered: covered,
      ),
    ),
  );
}

/// The debug control [name]: `speed-0` to `speed-100`, `fire`, `erupt`,
/// `plague`, `take`, `fence` or `leave`.
Finder _debug(String name) => find.byKey(Key('world-debug-$name'));

/// Whether the debug control [name] can be pressed.
bool _debugOn(WidgetTester t, String name) =>
    t.widget<ButtonStyleButton>(_debug(name)).enabled;

AppLocalizations _words(WidgetTester t) =>
    AppLocalizations.of(t.element(find.byType(WorldPage)))!;

/// The start form alone on a surface tall enough for all of it; whatever
/// it creates goes into [sent].
Future<AppLocalizations> _form(
  WidgetTester t,
  List<StartConditions> sent,
) async {
  await _tall(t);
  await t.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: StartForm(onCreate: sent.add)),
    ),
  );
  return AppLocalizations.of(t.element(find.byType(StartForm)))!;
}

/// The card of [p] in the form.
Finder _card(Preset p) => find.byKey(Key('preset-${p.name}'));

/// The three-step switch of the setting [name]: `water`, `forest` or
/// `mountains`.
SegmentedButton<Amount> _setting(WidgetTester t, String name) => t.widget(
  find.descendant(
    of: find.byKey(Key('amount-$name')),
    matching: find.byType(SegmentedButton<Amount>),
  ),
);

/// Presses [step] of the setting [name].
Future<void> _pick(WidgetTester t, String name, String step) async {
  await t.tap(
    find.descendant(
      of: find.byKey(Key('amount-$name')),
      matching: find.text(step),
    ),
  );
  await t.pump();
}

/// The ore chips the form shows, by label, and whether each is on.
Map<String, bool> _chips(WidgetTester t) => {
  for (final chip in t.widgetList<FilterChip>(find.byType(FilterChip)))
    (chip.label as Text).data!: chip.selected,
};

/// The name of [o] in [w].
String _oreWord(AppLocalizations w, Ore o) => switch (o) {
  Ore.copper => w.worldOreCopper,
  Ore.tin => w.worldOreTin,
  Ore.iron => w.worldOreIron,
  Ore.silver => w.worldOreSilver,
  Ore.gold => w.worldOreGold,
  Ore.salt => w.worldOreSalt,
  Ore.marble => w.worldOreMarble,
  Ore.obsidian => w.worldOreObsidian,
  Ore.sulfur => w.worldOreSulfur,
};

/// Every ore of [p], each chip on.
Map<String, bool> _allOres(AppLocalizations w, Preset p) => {
  for (final o in Ore.values)
    if (StartConditions.of(p).ores.contains(o)) _oreWord(w, o): true,
};

/// The fire switch of the form.
Switch _fire(WidgetTester t) => t.widget(
  find.descendant(
    of: find.byKey(const Key('world-fire')),
    matching: find.byType(Switch),
  ),
);

/// Creates a world on [runner] and steps it to the end of the creation.
Future<void> _grow(WidgetTester t, WorldRunner runner) async {
  await runner.create(_forest);
  final world = runner.world!;
  while (world.phase != WorldPhase.life) {
    world.step();
  }
}

void main() {
  setUpAll(preparePresetImages);
  for (final living in [false, true]) {
    _test(
      '${living ? 'the map' : 'preset pictures'} keeps its colours in a dark app',
      (t, runner) async {
        await _tall(t);
        if (living) await _grow(t, runner);
        runner.speed = 0;
        final frames = <List<List<int>>>[];
        for (final brightness in [Brightness.light, Brightness.dark]) {
          await t.pumpWidget(_app(runner, brightness: brightness));
          final pictures = <List<int>>[];
          if (!living) {
            final images = t.widgetList<RawImage>(
              find.descendant(
                of: find.byType(StartForm),
                matching: find.byType(RawImage),
              ),
            );
            expect(images.length, Preset.values.length);
            for (final image in images) {
              final pixels = await t.runAsync(() => image.image!.toByteData());
              pictures.add(pixels!.buffer.asUint8List().toList());
            }
          } else {
            final painters = t
                .widgetList<CustomPaint>(find.byType(CustomPaint))
                .map((w) => w.painter)
                .whereType<WorldPainter>();
            expect(painters.length, 1);
            for (final painter in painters) {
              final pixels = await t.runAsync(() async {
                // Use one vector path for both themes: the page's asynchronous
                // raster cache may still hold an image at its previous size.
                final land = WorldPicture();
                final recorder = ui.PictureRecorder();
                WorldPainter(
                  world: painter.world,
                  brightness: painter.brightness,
                  picture: land,
                  showForest: painter.showForest,
                  animateAnimals: painter.animateAnimals,
                ).paint(Canvas(recorder), const Size(160, 100));
                final picture = recorder.endRecording();
                final image = await picture.toImage(160, 100);
                final bytes = await image.toByteData();
                final result = bytes!.buffer.asUint8List().toList();
                image.dispose();
                picture.dispose();
                land.dispose();
                return result;
              });
              pictures.add(pixels!);
            }
          }
          frames.add(pictures);
        }
        for (var i = 0; i < frames.first.length; i++) {
          expect(
            listEquals(frames.first[i], frames.last[i]),
            isTrue,
            reason: 'app theme must not change the colours of world picture $i',
          );
        }
      },
    );
  }

  _test('without a world the page asks for a preset', (t, runner) async {
    await _tall(t);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    expect(find.text(words.worldCreate), findsOneWidget);
    final names = _presetNames(words);
    expect(names.toSet(), hasLength(Preset.values.length));
    for (final name in names) {
      expect(find.text(name), findsOneWidget);
    }
    // No preset is picked yet, so nothing can be created.
    expect(_canCreate(t, words), isFalse);
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(runner.world, isNull);
  });

  testWidgets('the form says where an unreadable world went', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StartForm(
            onCreate: (_) {},
            unreadableMovedTo: 'world-unreadable-1.json',
          ),
        ),
      ),
    );
    final words = AppLocalizations.of(t.element(find.byType(StartForm)))!;
    expect(
      find.text(words.worldUnreadable('world-unreadable-1.json')),
      findsOneWidget,
    );
  });

  _test('the presets have names in Russian too', (t, runner) async {
    await _tall(t);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    final words = _words(t);
    expect(words.worldPresetTaiga, 'Тайга');
    for (final name in _presetNames(words)) {
      expect(find.text(name), findsOneWidget);
    }
  });

  _test('create makes a world of the picked preset', (t, runner) async {
    await _tall(t);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    await t.tap(find.text(words.worldPresetDesert));
    await t.pump();
    expect(_canCreate(t, words), isTrue);
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(runner.world!.conditions, StartConditions.of(Preset.desert));
  });

  testWidgets('the form offers fifteen pictures and none is chosen', (t) async {
    final words = await _form(t, []);
    for (final p in Preset.values) {
      expect(_card(p), findsOneWidget, reason: '$p');
      expect(
        find.descendant(
          of: _card(p),
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image != null,
          ),
        ),
        findsOneWidget,
        reason: '$p',
      );
    }
    expect(_canCreate(t, words), isFalse);
    expect(find.byType(SegmentedButton<Amount>), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.text(words.worldFire), findsNothing);
  });

  testWidgets('choosing a picture shows its settings and ores', (t) async {
    final words = await _form(t, []);
    await t.tap(_card(Preset.taiga));
    await t.pump();
    for (final title in [
      words.worldWaterTitle,
      words.worldForestTitle,
      words.worldMountainsTitle,
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.byType(SegmentedButton<Amount>), findsNWidgets(3));
    for (final name in ['water', 'forest', 'mountains']) {
      expect(_setting(t, name).selected, {Amount.usual}, reason: name);
    }
    expect(find.text(words.worldAmountUsual), findsNWidgets(3));
    expect(_chips(t), _allOres(words, Preset.taiga));
    expect(_chips(t).keys, [
      words.worldOreCopper,
      words.worldOreIron,
      words.worldOreGold,
    ]);
    expect(_canCreate(t, words), isTrue);
  });

  testWidgets('create sends the preset and its settings', (t) async {
    final sent = <StartConditions>[];
    final words = await _form(t, sent);
    await t.tap(_card(Preset.delta));
    await t.pump();
    await _pick(t, 'water', words.worldAmountMore);
    await _pick(t, 'mountains', words.worldAmountLess);
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(sent, [
      StartConditions(
        preset: Preset.delta,
        water: Amount.more,
        mountains: Amount.less,
        ores: StartConditions.of(Preset.delta).ores,
      ),
    ]);
  });

  testWidgets('an ore laid only with more mountains is off until then', (
    t,
  ) async {
    final words = await _form(t, []);
    await t.tap(_card(Preset.delta));
    await t.pump();
    // Whether each ore chip can be pressed.
    Map<String, bool> enabled() => {
      for (final chip in t.widgetList<FilterChip>(find.byType(FilterChip)))
        (chip.label as Text).data!: chip.onSelected != null,
    };
    final ridge = {words.worldOreCopper, words.worldOreIron};
    for (final (step, more) in [
      (words.worldAmountUsual, false),
      (words.worldAmountMore, true),
      (words.worldAmountLess, false),
      (words.worldAmountMore, true),
    ]) {
      await _pick(t, 'mountains', step);
      for (final ore in ridge) {
        expect(enabled()[ore], more, reason: '$step $ore');
        expect(_chips(t)[ore], more, reason: '$step $ore');
      }
      expect(enabled()[words.worldOreSalt], isTrue, reason: step);
      expect(_chips(t)[words.worldOreSalt], isTrue, reason: step);
    }
  });

  testWidgets('another preset brings its own ores', (t) async {
    final sent = <StartConditions>[];
    final words = await _form(t, sent);
    await t.tap(_card(Preset.taiga));
    await t.pump();
    await t.tap(find.widgetWithText(FilterChip, words.worldOreIron));
    await _pick(t, 'forest', words.worldAmountMore);
    expect(_chips(t)[words.worldOreIron], isFalse);
    await t.tap(_card(Preset.steppe));
    await t.pump();
    expect(_chips(t), _allOres(words, Preset.steppe));
    expect(_chips(t), isNot(contains(words.worldOreIron)));
    expect(_setting(t, 'forest').selected, {Amount.usual});
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(sent, [StartConditions.of(Preset.steppe)]);
  });

  testWidgets('no chosen ore and no fire are sent as chosen', (t) async {
    final sent = <StartConditions>[];
    final words = await _form(t, sent);
    await t.tap(_card(Preset.lakeland));
    await t.pump();
    for (final ore in [words.worldOreCopper, words.worldOreIron]) {
      await t.tap(find.widgetWithText(FilterChip, ore));
      await t.pump();
    }
    expect(_fire(t).value, isTrue);
    await t.tap(find.byKey(const Key('world-fire')));
    await t.pump();
    expect(_fire(t).value, isFalse);
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(sent, [
      const StartConditions(preset: Preset.lakeland, ores: {}, fire: false),
    ]);
  });

  testWidgets('the volcano keeps its fire', (t) async {
    final sent = <StartConditions>[];
    final words = await _form(t, sent);
    await t.tap(_card(Preset.volcanicIsland));
    await t.pump();
    expect(_fire(t).value, isTrue);
    expect(_fire(t).onChanged, isNull);
    await t.tap(find.text(words.worldCreate));
    await t.pump();
    expect(sent.single.hasFire, isTrue);
  });

  testWidgets('the chosen card is outlined in the theme colour', (t) async {
    await _form(t, []);
    final primary = Theme.of(t.element(find.byType(StartForm)))
        .colorScheme
        .primary;
    Color? outline(Preset p) {
      final box = t.widget<DecoratedBox>(
        find
            .descendant(of: _card(p), matching: find.byType(DecoratedBox))
            .first,
      );
      return ((box.decoration as BoxDecoration).border as Border?)?.top.color;
    }

    expect(outline(Preset.desert), isNot(primary));
    await t.tap(_card(Preset.desert));
    await t.pump();
    expect(outline(Preset.desert), primary);
    expect(outline(Preset.taiga), isNot(primary));
  });

  testWidgets('the chosen card reads as a selected button', (t) async {
    final handle = t.ensureSemantics();
    final words = await _form(t, []);
    SemanticsData semantics(Preset p) => t
        .getSemantics(
          find.descendant(
            of: _card(p),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.button == true,
            ),
          ),
        )
        .getSemanticsData();
    expect(
      semantics(Preset.desert).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    await t.tap(_card(Preset.desert));
    await t.pump();
    final chosen = semantics(Preset.desert);
    expect(chosen.flagsCollection.isButton, isTrue);
    expect(chosen.flagsCollection.isSelected, Tristate.isTrue);
    expect(chosen.label, words.worldPresetDesert);
    expect(
      semantics(Preset.taiga).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    handle.dispose();
  });

  _test('a new world takes the shape of the page', (t, runner) async {
    await t.binding.setSurfaceSize(const Size(800, 400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    await t.tap(find.text(words.worldPresetTaiga));
    await t.pump();
    final create = find.text(words.worldCreate);
    await t.scrollUntilVisible(create, 200);
    await t.tap(create);
    await t.pump();
    expect(runner.world!.land.aspect, 2.0);
  });

  _test('a new world takes the shape of the page its panel leaves', (
    t,
    runner,
  ) async {
    // The World's panel opens beside the page as the world comes: the
    // owner's world of 2026-11-04 was made 1.29 wide for a page it then
    // ran past.
    await t.binding.setSurfaceSize(const Size(800, 400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    double? asked;
    await t.pumpWidget(
      _app(
        runner,
        newWorldNarrows: (window) {
          asked = window;
          return 160;
        },
      ),
    );
    final words = _words(t);
    await t.tap(find.text(words.worldPresetTaiga));
    await t.pump();
    final create = find.text(words.worldCreate);
    await t.scrollUntilVisible(create, 200);
    await t.tap(create);
    await t.pump();
    expect(asked, 800);
    expect(runner.world!.land.aspect, 1.6);
  });

  /// The chronicle is the window's right side, `ChroniclePanel`.
  _test('the map carries no chronicle lines', (t, runner) async {
    await t.pumpWidget(_app(runner));
    await _grow(t, runner);
    await t.pump();
    final words = _words(t);
    expect(find.text(words.worldEventWaterCame('rivers')), findsNothing);
    expect(find.text(words.worldEventLandGreened('some')), findsNothing);
    expect(find.text(words.worldEventAnimalsCame), findsNothing);
    expect(find.text(words.worldYear(1)), findsOneWidget);
  });

  _test('the pointer over the map says what is under it', (t, runner) async {
    await t.pumpWidget(_app(runner));
    await _grow(t, runner);
    await t.pump();
    final line = find.byKey(const Key('world-hover'));
    expect(line, findsNothing);
    final page = find.byType(WorldPage);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getTopLeft(page) + const Offset(1, 1));
    addTearDown(mouse.removePointer);
    final at = t.getCenter(page);
    await mouse.moveTo(at);
    await t.pump();
    expect(line, findsOneWidget);

    // The line is the one the map's cell under the pointer reads.
    final world = runner.world!;
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(world, Brightness.light);
    final point = WorldPainter.pick(
      world,
      picture,
      t.getSize(page),
      at - t.getTopLeft(page),
    );
    expect(t.widget<Text>(line).data, cellLine(world, point!, _words(t)));

    await mouse.removePointer();
    await t.pump();
    expect(line, findsNothing);
  });

  _test('the year label counts on in the life phase', (t, runner) async {
    await t.pumpWidget(_app(runner));
    await _grow(t, runner);
    await t.pump();
    final words = _words(t);
    expect(find.text(words.worldYear(1)), findsOneWidget);
    // A year is 2000 ticks, about 16.7 s of the shown beat.
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.text(words.worldYear(1)), findsNothing);
    expect(find.text(words.worldYear(2)), findsOneWidget);
  });

  testWidgets('a world whose step failed says so on the map', (t) async {
    final runner = WorldRunner(
      growWorld: growHere,
      store: MemoryWorldStore(),
      newSeed: () => 3,
      stepWorld: (w) {
        if (w.phase == WorldPhase.life) throw StateError('a broken step');
        w.step();
      },
    );
    try {
      await _tall(t);
      await t.pumpWidget(_app(runner));
      await _grow(t, runner);
      await t.pump();
      final words = _words(t);
      expect(find.text(words.worldStopped), findsNothing);
      await t.pump(const Duration(seconds: 1));
      expect(runner.failed, isTrue);
      expect(find.text(words.worldStopped), findsOneWidget);

      // «Delete world» still works.
      await t.tap(find.text(words.worldDelete));
      await t.pumpAndSettle();
      await t.tap(find.text(words.worldDiscard));
      await t.pumpAndSettle();
      expect(runner.world, isNull);
      expect(runner.failed, isFalse);
      expect(find.text(words.worldCreate), findsOneWidget);
    } finally {
      await _finish(t, runner);
    }
  });

  _test('before life the page says Creation', (t, runner) async {
    await t.pumpWidget(_app(runner));
    await runner.create(_forest);
    await t.pump();
    expect(find.text(_words(t).worldGenesis), findsOneWidget);
  });

  _test('delete world asks before it discards', (t, runner) async {
    await _tall(t);
    await _grow(t, runner);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    await t.tap(find.text(words.worldDelete));
    await t.pumpAndSettle();
    expect(find.text(words.worldDiscardQuestion), findsOneWidget);
    await t.tap(find.text(words.stopCancel));
    await t.pumpAndSettle();
    expect(runner.world, isNotNull);
    await t.tap(find.text(words.worldDelete));
    await t.pumpAndSettle();
    await t.tap(find.text(words.worldDiscard));
    await t.pumpAndSettle();
    expect(runner.world, isNull);
    expect(find.text(words.worldCreate), findsOneWidget);
  });

  _test('the page tells the runner it is shown', (t, runner) async {
    expect(runner.shown, isFalse);
    await t.pumpWidget(_app(runner));
    expect(runner.shown, isTrue);
    await t.pumpWidget(const SizedBox());
    expect(runner.shown, isFalse);
  });

  _test('a hidden window counts as a hidden page', (t, runner) async {
    final binding = t.binding;
    addTearDown(() {
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(_app(runner));
    expect(runner.shown, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(runner.shown, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(runner.shown, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(runner.shown, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(runner.shown, isTrue);
  });

  _test('a window out of sight draws no frame of the world', (t, runner) async {
    await _grow(t, runner);
    final inSight = ValueNotifier(true);
    addTearDown(inSight.dispose);
    var frames = 0;
    void count() => frames++;
    runner.frames.addListener(count);
    await t.pumpWidget(_app(runner, windowInSight: inSight));
    expect(runner.shown, isTrue);
    await t.pump(const Duration(milliseconds: 500));
    expect(frames, greaterThan(10));

    // Covered by another app's window while the app, its panel, is still
    // in sight.
    inSight.value = false;
    expect(runner.shown, isFalse);
    frames = 0;
    await t.pump(const Duration(seconds: 5));
    expect(frames, 0);

    inSight.value = true;
    expect(runner.shown, isTrue);
    await t.pump(const Duration(milliseconds: 500));
    expect(frames, greaterThan(10));

    // The app hidden keeps the page hidden in sight or not.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    addTearDown(() {
      t.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    expect(runner.shown, isFalse);
    inSight.value = false;
    inSight.value = true;
    expect(runner.shown, isFalse);
    runner.frames.removeListener(count);
  });

  /// A file's tab over the page in the centre hides the world as another
  /// app's window does (task 77, review): it is not to step at the beat of
  /// one shown.
  _test('a file over the page draws no frame of the world', (t, runner) async {
    await _grow(t, runner);
    var frames = 0;
    void count() => frames++;
    runner.frames.addListener(count);
    addTearDown(() => runner.frames.removeListener(count));
    await t.pumpWidget(_app(runner, covered: true));
    expect(runner.shown, isFalse);
    await t.pump(const Duration(seconds: 5));
    expect(frames, 0);

    await t.pumpWidget(_app(runner));
    expect(runner.shown, isTrue);
    await t.pump(const Duration(milliseconds: 500));
    expect(frames, greaterThan(10));
  });

  _test('a debug build shows the debug controls', (t, runner) async {
    await _grow(t, runner);
    await t.pumpWidget(_app(runner));
    expect(find.byKey(const Key('world-debug')), findsOneWidget);
    for (final label in [
      'Пауза',
      '×1',
      '×10',
      '×100',
      'Пожар в лесу',
      'Извержение',
      'Мор: половина зверей',
      'Люди берут землю',
      'Люди у всей воды',
      'Люди уходят',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // «Delete world» stays the page's own, and no zoom is offered.
    expect(find.text(_words(t).worldDelete), findsOneWidget);
    expect(find.text('Ближе'), findsNothing);
  });

  _test('animal bench uses the map scale and leaves the world unchanged', (
    t,
    runner,
  ) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner));
    final before = runner.world!.toJson();
    final size = t.getSize(find.byType(WorldPage));
    final scale =
        WorldPainter.landRect(
          size,
          runner.world!.land,
          pastEdge: WorldPainter.runsPastPage(runner.world!.conditions),
        ).width /
        (runner.world!.land.ra * 24);
    await t.tap(find.byKey(const Key('world-debug-animals')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final bench = t.widget<AnimalBench>(find.byType(AnimalBench));
    expect(bench.mapScale, scale);
    expect(runner.shown, isFalse);
    await t.pump(const Duration(seconds: 5));
    expect(runner.world!.toJson(), before);
    expect(runner.speed, 0);
    await t.tap(find.byKey(const Key('animal-bench-close')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(AnimalBench), findsNothing);
    expect(runner.shown, isTrue);
    expect(runner.world!.toJson(), before);
    expect(runner.speed, 0);
  });

  _test('tree bench hides the map and returns without changing its state', (
    t,
    runner,
  ) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner));
    final before = runner.world!.toJson();
    expect(find.byKey(const Key('world-debug-trees')), findsOneWidget);
    await t.tap(find.byKey(const Key('world-debug-trees')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tree-bench')), findsOneWidget);
    expect(
      t.widget<TreeBench>(find.byType(TreeBench)).mapScale,
      WorldPainter.mapScale(t.getSize(find.byType(WorldPage)), runner.world!),
    );
    expect(runner.shown, isFalse);
    await t.pump(const Duration(seconds: 5));
    expect(runner.world!.toJson(), before);
    await t.tap(find.byKey(const Key('tree-bench-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tree-bench')), findsNothing);
    expect(runner.shown, isTrue);
    expect(runner.speed, 0);
    expect(runner.world!.toJson(), before);
  });

  _test('person bench hides the map and returns without changing the world', (
    t,
    runner,
  ) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner));
    final before = runner.world!.toJson();
    await t.tap(find.byKey(const Key('world-debug-people-bench')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(PersonBench), findsOneWidget);
    expect(runner.shown, isFalse);
    await t.pump(const Duration(milliseconds: 200));
    expect(runner.world!.toJson(), before);
    await t.tap(find.byKey(const Key('person-bench-run')));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(PersonBench), findsNothing);
    expect(runner.shown, isTrue);
    expect(runner.world!.toJson(), before);
  });

  for (final bench in ['animals', 'trees']) {
    for (final interaction in ['open', 'controls', 'drag', 'reactivate']) {
      _test('Escape returns from the $bench bench after $interaction', (
        t,
        runner,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          await _grow(t, runner);
          runner.speed = 0;
          await t.pumpWidget(_app(runner));
          final before = runner.world!.toJson();
          await t.tap(
            find.byKey(Key('world-debug-$bench')),
            kind: PointerDeviceKind.mouse,
          );
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          expect(runner.shown, isFalse);
          final prefix = bench == 'animals' ? 'animal' : 'tree';
          if (interaction == 'controls') {
            await t.tap(
              find.byKey(Key('$prefix-bench-zoom-2')),
              kind: PointerDeviceKind.mouse,
            );
            await t.pump();
          } else if (interaction == 'drag') {
            await t.drag(
              find.byType(InteractiveViewer),
              const Offset(-20, -40),
              kind: PointerDeviceKind.mouse,
            );
            await t.pump();
          }
          if (interaction == 'reactivate') {
            t.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            await t.pump();
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await t.pump();
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          expect(find.byType(Dialog), findsNothing);
          expect(runner.shown, isTrue);
          expect(runner.speed, 0);
          expect(runner.world!.toJson(), before);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  _test('forest visibility can be toggled without changing the world', (
    t,
    runner,
  ) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner, debugControls: false));
    final before = runner.world!.toJson();
    bool visible() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<WorldPainter>()
        .single
        .showForest;
    final button = find.byKey(const Key('world-forest'));
    expect(button, findsOneWidget);
    expect(visible(), isTrue);
    expect(find.text(_words(t).worldHideForest), findsOneWidget);
    await t.tap(button);
    await t.pump();
    expect(visible(), isFalse);
    expect(find.text(_words(t).worldShowForest), findsOneWidget);
    expect(runner.world!.toJson(), before);
    await t.tap(button);
    await t.pump();
    expect(visible(), isTrue);
    expect(runner.world!.toJson(), before);
  });

  _test('the land people ate can be shown without changing the world', (
    t,
    runner,
  ) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner, debugControls: false));
    final before = runner.world!.toJson();
    bool shown() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<WorldPainter>()
        .single
        .showFood;
    final button = find.byKey(const Key('world-food'));
    expect(button, findsOneWidget);
    expect(shown(), isFalse);
    expect(find.text(_words(t).worldShowFood), findsOneWidget);
    await t.tap(button);
    await t.pump();
    expect(shown(), isTrue);
    expect(find.text(_words(t).worldHideFood), findsOneWidget);
    expect(runner.world!.toJson(), before);
    await t.tap(button);
    await t.pump();
    expect(shown(), isFalse);
    expect(runner.world!.toJson(), before);
  });

  _test('«Bring people» shows only while people may be brought, and brings '
      'them', (t, runner) async {
    await _grow(t, runner);
    runner.speed = 0;
    await t.pumpWidget(_app(runner, debugControls: false));
    final button = find.byKey(const Key('world-bring-people'));
    final people = runner.world!.people;
    // None came yet.
    expect(people.canBring, isFalse);
    expect(button, findsNothing);
    // The first came and died out.
    runner.act((w) => w.people.comings = 1);
    await t.pump();
    expect(people.canBring, isTrue);
    expect(button, findsOneWidget);
    expect(
      find.descendant(
        of: button,
        matching: find.text(_words(t).worldBringPeople),
      ),
      findsOneWidget,
    );
    await t.tap(button);
    await t.pump();
    expect(people.tribe, isNotNull);
    expect(people.tribe!.people, isNotEmpty);
    expect(people.comings, 2);
    expect(button, findsNothing);
    // A tribe dying out on a step that tells the page nothing brings the
    // button back with the next frame.
    people.tribe = null;
    expect(button, findsNothing);
    runner.speed = 1;
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(button, findsOneWidget);
    runner.speed = 0;
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(find.text('Привести людей'), findsOneWidget);
  });

  _test('without them the page has none', (t, runner) async {
    await _grow(t, runner);
    await t.pumpWidget(_app(runner, debugControls: false));
    expect(find.byKey(const Key('world-debug')), findsNothing);
    expect(find.text(_words(t).worldYear(1)), findsOneWidget);
  });

  _test("the speed buttons set the runner's speed", (t, runner) async {
    await _grow(t, runner);
    await t.pumpWidget(_app(runner));
    expect(t.widget(_debug('speed-1')), isA<FilledButton>());
    for (final s in [0, 10, 100, 1]) {
      await t.tap(_debug('speed-$s'));
      await t.pump();
      expect(runner.speed, s);
      final painter = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<WorldPainter>()
          .single;
      expect(painter.animateAnimals, s <= 1);
      expect(t.widget(_debug('speed-$s')), isA<FilledButton>());
    }
  });

  _test('the tools change the world', (t, runner) async {
    await _grow(t, runner);
    final world = runner.world!;
    // A year of life: the animals have come and the trees stand grown.
    for (var i = 0; i < World.ticksPerYear; i++) {
      world.step();
    }
    await t.pumpWidget(_app(runner));
    runner.speed = 0;
    await t.pump();

    await t.tap(_debug('fire'));
    await t.pump();
    expect(world.nature.fire.burning, isTrue);

    final animals = world.nature.wildlife.all.length;
    await t.tap(_debug('plague'));
    await t.pump();
    expect(world.nature.wildlife.all.length, lessThan(animals));

    expect(_debugOn(t, 'leave'), isFalse);
    await t.tap(_debug('take'));
    await t.pump();
    expect(world.holds, hasLength(1));
    // A field taken: people's land, open to the animals.
    final field = world.holds.last;
    expect(field.every((i) => world.nature.forest.taken[i]), isTrue);
    expect(field.any((i) => world.nature.pasture.closed[i]), isFalse);
    expect(_debugOn(t, 'leave'), isTrue);
    await t.tap(_debug('fence'));
    await t.pump();
    expect(world.holds, hasLength(2));
    // The water fenced: closed to the animals.
    final fence = world.holds.last;
    expect(fence.every((i) => world.nature.pasture.closed[i]), isTrue);
    await t.tap(_debug('leave'));
    await t.pump();
    expect(world.holds, hasLength(1));
    await t.tap(_debug('leave'));
    await t.pump();
    expect(world.holds, isEmpty);
    expect(_debugOn(t, 'leave'), isFalse);
  });

  _test('the eruption waits for a volcano', (t, runner) async {
    await _grow(t, runner);
    await t.pumpWidget(_app(runner));
    runner.speed = 0;
    await t.pump();
    expect(_debug('erupt'), findsOneWidget);
    expect(_debugOn(t, 'erupt'), isFalse);

    await runner.create(StartConditions.of(Preset.volcanicIsland));
    final isle = runner.world!;
    while (isle.phase != WorldPhase.life) {
      isle.step();
    }
    await t.pump();
    expect(_debugOn(t, 'erupt'), isTrue);
    await t.tap(_debug('erupt'));
    await t.pump();
    expect(
      isle.chronicle.entries.map((e) => e.event),
      contains(ChronicleEvent.volcanoSmoke),
    );
  });

  _test('the tools wait for life; the speed does not', (t, runner) async {
    await runner.create(_forest);
    await t.pumpWidget(_app(runner));
    for (final name in ['fire', 'erupt', 'plague', 'take', 'fence', 'leave']) {
      expect(_debugOn(t, name), isFalse, reason: name);
    }
    expect(_debugOn(t, 'speed-10'), isTrue);
  });

  testWidgets('the pace shows where the world falls behind', (t) async {
    // A zero budget runs out on the first tick: the world keeps only to
    // real time, whatever the speed.
    final runner = WorldRunner(
      growWorld: growHere,
      store: MemoryWorldStore(),
      newSeed: () => 3,
      stepBudget: Duration.zero,
    );
    try {
      await _grow(t, runner);
      await t.pumpWidget(_app(runner));
      Text pace() => t.widget(find.byKey(const Key('world-debug-pace')));
      expect(pace().data, isEmpty);
      await t.tap(_debug('speed-100'));
      await t.pump();
      expect(pace().data, isEmpty, reason: 'not measured yet');
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 33));
      }
      expect(pace().data, 'идёт ×1.0');
    } finally {
      await _finish(t, runner);
    }
  });

  _test('a narrow page keeps the debug controls off the year', (
    t,
    runner,
  ) async {
    await t.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _grow(t, runner);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(t.takeException(), isNull);
    final controls = t.getRect(find.byKey(const Key('world-debug')));
    final year = t.getRect(find.text(_words(t).worldYear(1)));
    expect(controls.right, lessThanOrEqualTo(year.left));
    expect(controls.right, lessThanOrEqualTo(320));
  });
}
