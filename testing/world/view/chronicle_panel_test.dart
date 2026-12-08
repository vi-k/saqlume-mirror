import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/chronicle_panel.dart';
import 'package:saqlume/world/view/knowledge_list.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import '../../../test/support/grow_here.dart';

/// A widget test with a runner on a memory store, stopped at the end even
/// when an expectation fails.
void _test(
  String name,
  Future<void> Function(WidgetTester t, WorldRunner runner) body,
) {
  testWidgets(name, (t) async {
    final runner = WorldRunner(
      growWorld: growHere,
      store: MemoryWorldStore(),
      newSeed: () => 3,
    );
    try {
      await body(t, runner);
    } finally {
      await t.pumpWidget(const SizedBox());
      runner.dispose();
    }
  });
}

/// The panel as narrow as the window's right side may be.
Widget _app(WorldRunner runner, {Locale locale = const Locale('en')}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 260,
          height: 600,
          child: ChroniclePanel(runner: runner),
        ),
      ),
    );

AppLocalizations _words(WidgetTester t) =>
    AppLocalizations.of(t.element(find.byType(ChroniclePanel)))!;

/// Creates a broadleaf world on [runner] and steps it to the end of the
/// creation: its chronicle holds the lines of creation and of year 1.
Future<void> _grow(WorldRunner runner) async {
  await runner.create(StartConditions.of(Preset.broadleaf));
  final world = runner.world!;
  while (world.phase != WorldPhase.life) {
    world.step();
  }
}

double _top(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

void main() {
  _test('without a world the chronicle says nothing happened', (
    t,
    runner,
  ) async {
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    // The panel's tab names it: it has no heading of its own.
    expect(find.text('Chronicle'), findsNothing);
    expect(find.text(words.worldChronicleEmpty), findsOneWidget);
  });

  _test('animal total is above the chronicle and updates after removal', (
    t,
    runner,
  ) async {
    await _grow(runner);
    await t.pumpWidget(_app(runner));
    final count = runner.world!.nature.wildlife.all.length;
    expect(count, greaterThan(0));
    expect(find.text('Animals: $count'), findsOneWidget);
    expect(
      _top(t, 'Animals: $count'),
      lessThan(_top(t, _words(t).worldYear(1))),
    );
    runner.act((w) => w.nature.wildlife.all.removeLast());
    await t.pump();
    expect(find.text('Animals: ${count - 1}'), findsOneWidget);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(find.text('Животных: ${count - 1}'), findsOneWidget);
    await runner.discard();
    await t.pump();
    expect(find.byKey(const Key('world-animal-count')), findsNothing);
  });

  _test('the people count shows once people came, down to 0', (
    t,
    runner,
  ) async {
    await _grow(runner);
    await t.pumpWidget(_app(runner));
    final line = find.byKey(const Key('world-people-count'));
    expect(line, findsNothing, reason: 'before people came');
    late bool came;
    runner.act((w) {
      w.people.comings = 1;
      came = w.bringPeople();
    });
    expect(came, isTrue);
    await t.pump();
    final tribe = runner.world!.people.tribe!;
    final people = tribe.people;
    final row = 'Tribe ${tribe.name}: ${people.length}';
    expect(people, isNotEmpty);
    expect(find.text(row), findsOneWidget);
    final animals = 'Animals: ${runner.world!.nature.wildlife.all.length}';
    expect(_top(t, row), greaterThan(_top(t, animals)));
    expect(_top(t, row), lessThan(_top(t, _words(t).worldYear(1))));
    runner.act((w) => w.people.tribe!.people.removeLast());
    await t.pump();
    expect(find.text('Tribe ${tribe.name}: ${people.length}'), findsOneWidget);
    runner.act((w) => w.people.tribe = null);
    await t.pump();
    expect(find.text('People: 0'), findsOneWidget);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(find.text('Людей: 0'), findsOneWidget);
    await runner.discard();
    await t.pump();
    expect(line, findsNothing);
  });

  _test('one row for each tribe, the larger first', (t, runner) async {
    await _grow(runner);
    Tribe tribe(int id, int n) => Tribe(
      id: id,
      people: [
        for (var k = 0; k < n; k++)
          Person(
            id: id * 100 + k,
            name: 'p',
            female: true,
            age: 20,
            life: 50,
            x: 0,
            y: 0,
          ),
      ],
      camp: 0,
      arrivedYear: 1,
      arrivedCount: n,
    );
    runner.act((w) {
      w.people.comings = 1;
      w.people.tribes
        ..clear()
        ..addAll([tribe(0, 3), tribe(1, 5), tribe(2, 3)]);
    });
    await t.pumpWidget(_app(runner));
    final tribes = runner.world!.people.tribes.toList();
    Finder row(int i) => find.byKey(Key('world-tribe-${tribes[i].id}'));
    expect(find.byKey(const Key('world-people-count')), findsNothing);
    expect(find.text('Tribe ${tribes[1].name}: 5'), findsOneWidget);
    expect(
      _top(t, 'Tribe ${tribes[1].name}: 5'),
      lessThan(_top(t, 'Tribe ${tribes[0].name}: 3')),
    );
    expect(
      _top(t, 'Tribe ${tribes[0].name}: 3'),
      lessThan(_top(t, 'Tribe ${tribes[2].name}: 3')),
    );
    expect(row(0), findsOneWidget);
    runner.act((w) => w.people.tribes.removeAt(1));
    await t.pump();
    expect(row(1), findsNothing);
    expect(row(2), findsOneWidget);
    expect(find.text('Tribe ${tribes[0].name}: 3'), findsOneWidget);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(find.text('Племя ${tribes[0].name}: 3'), findsOneWidget);
  });

  _test('a thing known by one of two tribes says so, with the first year', (
    t,
    runner,
  ) async {
    await _grow(runner);
    Tribe tribe(int id, List<Known> known) {
      final made = Tribe(
        id: id,
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
      );
      for (final k in known) {
        made.knowledge.add(k);
      }
      return made;
    }

    const lion3 = Known(Knowing.dangerous, species: Species.lion, year: 3);
    const lion9 = Known(Knowing.dangerous, species: Species.lion, year: 9);
    const boar5 = Known(Knowing.canHunt, species: Species.boar, year: 5);
    runner.act((w) {
      w.people.comings = 1;
      w.people.tribes
        ..clear()
        ..addAll([
          tribe(0, [lion9, boar5]),
          tribe(1, [lion3]),
        ]);
    });
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    Finder row(String text) => find.ancestor(
      of: find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      ),
      matching: find.byType(Row),
    );
    Finder in_(String text, String what) =>
        find.descendant(of: row(what), matching: find.text(text));
    final lion = words.worldSpeciesMany('lion');
    final boar = words.worldSpeciesMany('boar');
    expect(in_(words.worldYear(3), lion), findsOneWidget);
    expect(in_(words.worldKnowledgeKnownBy(1, 2), lion), findsNothing);
    expect(in_(words.worldKnowledgeKnownBy(1, 2), boar), findsOneWidget);
    expect(in_(words.worldYear(5), boar), findsOneWidget);
    expect(words.worldKnowledgeKnownBy(1, 2), '1 of 2 know');
    runner.act((w) => w.people.tribes.last.knowledge.add(boar5));
    await t.pump();
    expect(find.text(words.worldKnowledgeKnownBy(1, 2)), findsNothing);
    runner.act(
      (w) => w.people.tribes.last.knowledge.add(
        const Known(Knowing.stone, year: 12),
      ),
    );
    await t.pump();
    expect(find.text(words.worldKnowledgeKnownBy(1, 2)), findsOneWidget);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    expect(find.text('знают 1 из 2'), findsOneWidget);
  });

  _test('species rows show their population and follow removal', (
    t,
    runner,
  ) async {
    await _grow(runner);
    final animals = runner.world!.nature.wildlife.all;
    final species = animals.first.species;
    int count() => animals.where((a) => a.species == species).length;
    await t.pumpWidget(_app(runner));
    final row = find.byKey(ValueKey(species));
    expect(
      find.descendant(of: row, matching: find.text('${count()}')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byType(CustomPaint)),
      findsOneWidget,
    );
    expect(find.text(_words(t).worldSpeciesMany(species.name)), findsOneWidget);
    runner.act(
      (w) => w.nature.wildlife.all.removeWhere((a) => a.species == species),
    );
    await t.pump();
    expect(row, findsNothing);
    await t.pumpWidget(_app(runner, locale: const Locale('ru')));
    for (final s in Species.values.where(
      (s) => animals.any((a) => a.species == s),
    )) {
      expect(find.text(_words(t).worldSpeciesMany(s.name)), findsOneWidget);
    }
    expect(t.takeException(), isNull);
  });

  _test('the knowledge list shows the four groups of a tribe', (
    t,
    runner,
  ) async {
    await _grow(runner);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    expect(find.text(words.worldKnowledgeDangerous), findsNothing);
    expect(find.byType(KnowledgeList), findsOneWidget);
    expect(t.getSize(find.byType(KnowledgeList)).height, 0);
    final tribe = Tribe(people: [], camp: 0, arrivedYear: 1, arrivedCount: 0);
    runner.act((w) => w.people.tribe = tribe);
    await t.pump();
    expect(find.text(words.worldKnowledgeDangerous), findsNothing);
    tribe.knowledge
      ..add(const Known(Knowing.dangerous, species: Species.lion, year: 34))
      ..add(const Known(Knowing.canHunt, species: Species.boar, year: 35))
      ..add(
        const Known(Knowing.poisonous, food: Food.berries, sort: 1, year: 36),
      )
      ..add(
        const Known(Knowing.edible, food: Food.mushrooms, sort: 0, year: 37),
      );
    runner.act((w) {});
    await t.pump();
    for (final title in [
      words.worldKnowledgeDangerous,
      words.worldKnowledgeCanHunt,
      words.worldKnowledgePoisonous,
      words.worldKnowledgeEdible,
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(
      find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(words.worldSpeciesMany('lion')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(words.worldSpeciesMany('boar')),
      ),
      findsOneWidget,
    );
    expect(find.text(words.worldFoodSortBerries('black')), findsOneWidget);
    expect(find.text(words.worldFoodSortMushrooms('redCap')), findsOneWidget);
    expect(find.text(words.worldYear(34)), findsOneWidget);
    expect(find.text(words.worldYear(37)), findsOneWidget);
    expect(
      _top(t, words.worldKnowledgeDangerous),
      lessThan(_top(t, words.worldYear(1))),
    );
    expect(
      _top(t, words.worldKnowledgeDangerous),
      greaterThan(
        _top(t, 'Animals: ${runner.world!.nature.wildlife.all.length}'),
      ),
    );
    runner.act((w) => w.people.tribe = null);
    await t.pump();
    expect(find.text(words.worldKnowledgeDangerous), findsNothing);
  });

  _test('a tribe that knaps stone shows its tools after the safe food', (
    t,
    runner,
  ) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.stone, year: 42))
          ..add(const Known(Knowing.vessels, year: 44))
          ..add(const Known(Knowing.fire, year: 46))
          ..add(const Known(Knowing.well, year: 48))
          ..add(const Known(Knowing.raft, year: 50))
          ..add(
            const Known(
              Knowing.edible,
              food: Food.mushrooms,
              sort: 0,
              year: 43,
            ),
          ),
      ),
    );
    for (final (locale, tools, stone, vessels, fire, well, raft) in const [
      (
        Locale('en'),
        'Tools',
        'Knapped stone',
        'Stomach and bladder vessels',
        'Making fire',
        'Digging wells',
        'Tying rafts',
      ),
      (
        Locale('ru'),
        'Орудия',
        'Оббитый камень',
        'Сосуды из желудков и пузырей',
        'Добывать огонь',
        'Копать колодцы',
        'Вязать плоты',
      ),
    ]) {
      await t.pumpWidget(_app(runner, locale: locale));
      final words = _words(t);
      Finder known(String text) => find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      );
      expect(known(tools), findsOneWidget);
      expect(known(stone), findsOneWidget);
      expect(known(words.worldYear(42)), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: known(stone), matching: find.byType(Row)),
          matching: find.text(words.worldYear(42)),
        ),
        findsOneWidget,
        reason: 'the year on the row of the stone',
      );
      expect(
        _top(t, tools),
        greaterThan(_top(t, words.worldKnowledgeEdible)),
        reason: 'the tools after the safe food',
      );
      expect(_top(t, stone), greaterThan(_top(t, tools)));
      expect(known(vessels), findsOneWidget);
      expect(known(words.worldYear(44)), findsOneWidget);
      expect(_top(t, vessels), greaterThan(_top(t, stone)));
      expect(known(fire), findsOneWidget);
      expect(known(words.worldYear(46)), findsOneWidget);
      expect(_top(t, fire), greaterThan(_top(t, vessels)));
      expect(known(well), findsOneWidget);
      expect(known(words.worldYear(48)), findsOneWidget);
      expect(_top(t, well), greaterThan(_top(t, fire)));
      expect(known(raft), findsOneWidget);
      expect(known(words.worldYear(50)), findsOneWidget);
      expect(_top(t, raft), greaterThan(_top(t, well)));
      expect(find.text(tools), findsOneWidget, reason: 'one group of tools');
    }
    expect(t.takeException(), isNull);
  });

  _test('a tribe that builds dwellings shows them after its tools', (
    t,
    runner,
  ) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.stone, year: 42))
          ..add(const Known(Knowing.shelter, year: 57)),
      ),
    );
    for (final (locale, tools, dwelling, shelter) in const [
      (Locale('en'), 'Tools', 'Dwelling', 'Huts of poles or bone and hides'),
      (Locale('ru'), 'Орудия', 'Жилище', 'Шалаши из жердей или костей и шкур'),
    ]) {
      await t.pumpWidget(_app(runner, locale: locale));
      final words = _words(t);
      Finder known(String text) => find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      );
      expect(known(dwelling), findsOneWidget);
      expect(known(shelter), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: known(shelter), matching: find.byType(Row)),
          matching: find.text(words.worldYear(57)),
        ),
        findsOneWidget,
        reason: 'the year on the row of the dwelling',
      );
      expect(_top(t, dwelling), greaterThan(_top(t, tools)));
      expect(_top(t, shelter), greaterThan(_top(t, dwelling)));
    }
    expect(t.takeException(), isNull);
  });

  _test('a tribe that quarries shows it under its dwelling', (t, runner) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.stone, year: 42))
          ..add(const Known(Knowing.shelter, year: 57))
          ..add(const Known(Knowing.quarry, year: 81)),
      ),
    );
    for (final (locale, dwelling, shelter, quarry) in const [
      (
        Locale('en'),
        'Dwelling',
        'Huts of poles or bone and hides',
        'Quarrying stone',
      ),
      (
        Locale('ru'),
        'Жилище',
        'Шалаши из жердей или костей и шкур',
        'Ломать камень',
      ),
    ]) {
      await t.pumpWidget(_app(runner, locale: locale));
      final words = _words(t);
      Finder known(String text) => find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      );
      expect(known(quarry), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: known(quarry), matching: find.byType(Row)),
          matching: find.text(words.worldYear(81)),
        ),
        findsOneWidget,
        reason: 'the year on the row of the quarry',
      );
      expect(_top(t, quarry), greaterThan(_top(t, shelter)));
      expect(_top(t, shelter), greaterThan(_top(t, dwelling)));
    }
    expect(t.takeException(), isNull);
  });

  _test('a tribe that found ore shows it last, under ores', (t, runner) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.stone, year: 42))
          ..add(const Known(Knowing.quarry, year: 81))
          ..add(const Known(Knowing.ore, ore: Ore.copper, year: 90)),
      ),
    );
    for (final (locale, ores, quarry, copper) in const [
      (Locale('en'), 'Ores', 'Quarrying stone', 'Copper'),
      (Locale('ru'), 'Сырьё', 'Ломать камень', 'Медь'),
    ]) {
      await t.pumpWidget(_app(runner, locale: locale));
      final words = _words(t);
      Finder known(String text) => find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      );
      expect(known(copper), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: known(copper), matching: find.byType(Row)),
          matching: find.text(words.worldYear(90)),
        ),
        findsOneWidget,
        reason: 'the year on the row of the ore',
      );
      expect(_top(t, copper), greaterThan(_top(t, ores)));
      expect(_top(t, ores), greaterThan(_top(t, quarry)));
    }
    expect(t.takeException(), isNull);
  });

  _test('a tribe that fences shows the fence under its dwelling', (
    t,
    runner,
  ) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.shelter, year: 57))
          ..add(const Known(Knowing.fence, year: 80)),
      ),
    );
    for (final (locale, dwelling, shelter, fence) in const [
      (
        Locale('en'),
        'Dwelling',
        'Huts of poles or bone and hides',
        'A fence of poles round a settlement',
      ),
      (
        Locale('ru'),
        'Жилище',
        'Шалаши из жердей или костей и шкур',
        'Ограда из жердей вокруг поселения',
      ),
    ]) {
      await t.pumpWidget(_app(runner, locale: locale));
      Finder known(String text) => find.descendant(
        of: find.byType(KnowledgeList),
        matching: find.text(text),
      );
      expect(known(dwelling), findsOneWidget);
      expect(known(fence), findsOneWidget);
      expect(_top(t, fence), greaterThan(_top(t, shelter)));
    }
    expect(t.takeException(), isNull);
  });

  _test('a tribe in the place of one knowing as much is read anew', (
    t,
    runner,
  ) async {
    await _grow(runner);
    Tribe knowing(Known k) => Tribe(
      people: [],
      camp: 0,
      arrivedYear: 1,
      arrivedCount: 0,
      knowledge: Knowledge()..add(k),
    );
    runner.act(
      (w) => w.people.tribe = knowing(
        const Known(Knowing.dangerous, species: Species.lion, year: 3),
      ),
    );
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    Finder known(String text) => find.descendant(
      of: find.byType(KnowledgeList),
      matching: find.text(text),
    );
    expect(known(words.worldSpeciesMany('lion')), findsOneWidget);
    runner.act(
      (w) => w.people.tribe = knowing(
        const Known(Knowing.canHunt, species: Species.boar, year: 4),
      ),
    );
    await t.pump();
    expect(known(words.worldSpeciesMany('lion')), findsNothing);
    expect(known(words.worldSpeciesMany('boar')), findsOneWidget);
    expect(find.text(words.worldKnowledgeCanHunt), findsOneWidget);
  });

  _test('a group with nothing in it is not shown', (t, runner) async {
    await _grow(runner);
    runner.act(
      (w) => w.people.tribe = Tribe(
        people: [],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: 0,
        knowledge: Knowledge()
          ..add(const Known(Knowing.canHunt, species: Species.boar, year: 5)),
      ),
    );
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    expect(find.text(words.worldKnowledgeCanHunt), findsOneWidget);
    expect(find.text(words.worldKnowledgeDangerous), findsNothing);
    expect(find.text(words.worldKnowledgeEdible), findsNothing);
  });

  _test('every line, the newest first, under its year', (t, runner) async {
    await _grow(runner);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    final lines = [
      words.worldEventAnimalsCame,
      words.worldEventLandGreened('some'),
      words.worldEventWaterCame('rivers'),
      words.worldEventLandRose,
      words.worldEventEmptyWater,
    ];
    for (final line in lines) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    // Life begins on the tick the land turns green: year 1 heads that line
    // and the animals', Creation the lines before them.
    final order = [
      words.worldYear(1),
      ...lines.take(2),
      words.worldGenesis,
      ...lines.skip(2),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        _top(t, order[i]),
        greaterThan(_top(t, order[i - 1])),
        reason: '${order[i]} under ${order[i - 1]}',
      );
    }
    expect(find.text(words.worldChronicleEmpty), findsNothing);
    expect(t.takeException(), isNull);
  });

  _test('the chronicle follows the language', (t, runner) async {
    await _grow(runner);
    final seen = <String>{};
    for (final locale in const [Locale('en'), Locale('ru')]) {
      await t.pumpWidget(_app(runner, locale: locale));
      final words = _words(t);
      expect(find.text(words.worldEventAnimalsCame), findsOneWidget);
      seen.add(words.worldEventAnimalsCame);
    }
    expect(seen, hasLength(2));
  });

  _test('a world deleted empties the chronicle', (t, runner) async {
    await _grow(runner);
    await t.pumpWidget(_app(runner));
    final words = _words(t);
    expect(find.text(words.worldEventAnimalsCame), findsOneWidget);
    await runner.discard();
    await t.pump();
    expect(find.text(words.worldEventAnimalsCame), findsNothing);
    expect(find.text(words.worldChronicleEmpty), findsOneWidget);
  });
}
