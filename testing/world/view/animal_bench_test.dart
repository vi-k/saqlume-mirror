import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_bench.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';

Widget app({ValueListenable<bool>? visible}) => MaterialApp(
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: AnimalBench(mapScale: .8, onClose: () {}, windowInSight: visible),
);
AnimalBenchPainter painter(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<AnimalBenchPainter>()
    .single;
InteractiveViewer viewer(WidgetTester t) =>
    t.widget(find.byKey(const Key('animal-bench-viewer')));

void main() {
  test('all species have separate tracks without rescaling animals', () {
    for (final width in [240.0, 800.0, 1400.0]) {
      for (final scale in [.4, 1.0, 2.5]) {
        final layout = AnimalBenchLayout(Size(width, 500), scale);
        final centers = [
          for (var i = 0; i < Species.values.length; i++) layout.center(i),
        ];
        expect(centers.toSet().length, 60);
        expect(layout.mapScale, scale);
        for (final center in centers) {
          expect((Offset.zero & layout.size).contains(center), isTrue);
        }
      }
    }
  });

  testWidgets('the moving bench selects walking, trotting and galloping pace', (
    t,
  ) async {
    await t.pumpWidget(app());
    expect(painter(t).pace, 1);
    await t.tap(find.byKey(const Key('animal-bench-trot')));
    await t.pump();
    expect(painter(t).pace, 1.5);
    await t.tap(find.byKey(const Key('animal-bench-gallop')));
    await t.pump();
    expect(painter(t).pace, 2.2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('pause and invisible window freeze the single shared clock', (
    t,
  ) async {
    final visible = ValueNotifier(true);
    await t.pumpWidget(app(visible: visible));
    await t.pump(const Duration(milliseconds: 100));
    final clock = painter(t).time;
    expect(clock.value, greaterThan(0));
    await t.tap(find.byKey(const Key('animal-bench-pause')));
    await t.pump();
    final paused = clock.value;
    await t.pump(const Duration(seconds: 5));
    expect(clock.value, paused);
    await t.tap(find.byKey(const Key('animal-bench-pause')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(clock.value, greaterThan(paused));
    visible.value = false;
    final hidden = clock.value;
    await t.pump(const Duration(seconds: 10));
    expect(clock.value, hidden);
    visible.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(clock.value, closeTo(hidden + .1, .02));
    await t.pumpWidget(const SizedBox());
    visible.dispose();
  });

  testWidgets('zoom reaches four, drag pans, reset returns to origin', (
    t,
  ) async {
    await t.pumpWidget(app());
    final transform = viewer(t).transformationController!;
    expect(transform.value.getMaxScaleOnAxis(), 1);
    expect(viewer(t).minScale, 1);
    expect(viewer(t).maxScale, 4);
    await t.tap(find.byKey(const Key('animal-bench-zoom-4')));
    await t.pump();
    expect(transform.value.getMaxScaleOnAxis(), 4);
    final before = transform.value.clone();
    await t.drag(
      find.byKey(const Key('animal-bench-viewer')),
      const Offset(-100, -70),
    );
    await t.pump();
    expect(transform.value, isNot(before));
    await t.tap(find.byKey(const Key('animal-bench-reset')));
    await t.pump();
    expect(transform.value, Matrix4.identity());
    expect(painter(t).layout.mapScale, .8);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('automatic movement, rest and feeding need no selector', (t) async {
    await t.pumpWidget(app());
    expect(find.byKey(const Key('animal-bench-phase')), findsNothing);
    await t.pump(const Duration(seconds: 8));
    expect(
      AnimalBenchFrame.at(painter(t).time.value).phase,
      AnimalBenchPhase.resting,
    );
    await t.pump(const Duration(seconds: 3));
    expect(AnimalBenchFrame.at(painter(t).time.value).grazing, greaterThan(0));
    await t.pump(const Duration(seconds: 3));
    expect(
      AnimalBenchFrame.at(painter(t).time.value).phase,
      AnimalBenchPhase.walking,
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('resizing a panned board keeps the content in view', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(app());
    final transform = viewer(t).transformationController!;
    transform.value = Matrix4.identity()..setTranslationRaw(0, -1000, 0);
    await t.pump();
    await t.binding.setSurfaceSize(const Size(1400, 600));
    await t.pump();
    await t.pump();
    final board = painter(t).layout.size;
    final viewport = t.getSize(find.byKey(const Key('animal-bench-viewer')));
    expect(
      transform.value.storage[13] + board.height,
      greaterThanOrEqualTo(viewport.height - 24),
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('controls wrap in a narrow window and map stays pannable', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(280, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(app());
    expect(t.takeException(), isNull);
    expect(
      t.getSize(find.byKey(const Key('animal-bench-viewer'))).height,
      greaterThan(100),
    );
    expect(viewer(t).panEnabled, isTrue);
    await t.pumpWidget(const SizedBox());
  });
}
