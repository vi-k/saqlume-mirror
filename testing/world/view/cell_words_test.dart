import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/stream_beds.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/fog.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/quarry.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/view/cell_words.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _ru = lookupAppLocalizations(const Locale('ru'));

/// [p]'s world from seed 3, once its life has begun.
World _lived(Preset p) {
  final w = World.create(StartConditions.of(p), 3);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// The line of cell [i] of [w], with no animal.
String _line(World w, int i, AppLocalizations words) =>
    cellLine(w, (cell: i, animal: null), words);

/// What the line of land cell [i] of [w] says last of its cold, by the
/// thresholds of the design: nothing below 0.1, mild below 0.35, cold
/// below 0.7, bitter above.
String _cold(World w, int i, AppLocalizations words) {
  final c = PeopleMap.coldAt(w.conditions.preset.cold, w.land.height[i]);
  if (c < 0.1) return '';
  return ' · ${words.worldCellCold(c < 0.35
      ? 'mild'
      : c < 0.7
      ? 'cold'
      : 'bitter')}';
}

/// A bare meadow cell of [w]: nothing grows or lies on it, and no animal
/// stands there.
int _bareMeadow(World w) {
  final land = w.land, forest = w.nature.forest;
  final i = [
    for (var i = 0; i < land.size * land.size; i++)
      if (land.inside[i] &&
          land.ground[i] == Ground.meadow &&
          land.water[i] == Water.none &&
          !land.snow[i] &&
          land.tree[i] == null &&
          land.fruit[i] == 0 &&
          forest.tree[i] == null &&
          !forest.wooded(i))
        i,
  ].first;
  forest
    ..dead[i] = 0
    ..ash[i] = 0
    ..burn[i] = 0;
  w.nature.pasture.grass[i] = 0;
  return i;
}

void main() {
  test('a meadow tells what lies and grows on it', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final forest = w.nature.forest;
    expect(_line(w, i, _en), 'Meadow${_cold(w, i, _en)}');
    expect(_line(w, i, _ru), 'Луг${_cold(w, i, _ru)}');

    w.nature.pasture.grass[i] = 0.5;
    forest.tree[i] = Tree.oak;
    forest.age[i] = 1;
    expect(_line(w, i, _en), 'Meadow · grass · oak${_cold(w, i, _en)}');
    expect(_line(w, i, _ru), 'Луг · трава · дуб${_cold(w, i, _ru)}');

    forest.tree[i] = null;
    forest
      ..dead[i] = 3
      ..deadKind[i] = Tree.spruce
      ..ash[i] = 2
      ..burn[i] = 0.5;
    w.nature.pasture.grass[i] = 0;
    expect(
      _line(w, i, _en),
      'Meadow · fire · ash · dead spruce${_cold(w, i, _en)}',
    );
    expect(
      _line(w, i, _ru),
      'Луг · огонь · пепел · сухое дерево: ель${_cold(w, i, _ru)}',
    );
  });

  test('lava, cooled lava and the ash of an eruption are told', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final forest = w.nature.forest;
    // The lava hides the ground it ran over.
    forest.lava[i] = 5;
    expect(_line(w, i, _en), 'Cooled lava${_cold(w, i, _en)}');
    expect(_line(w, i, _ru), 'Застывшая лава${_cold(w, i, _ru)}');

    w.nature.volcano.heat[i] = 0.5;
    expect(_line(w, i, _en), 'Lava');
    expect(_line(w, i, _ru), 'Лава');

    // What lies on the lava still follows it.
    w.nature.volcano.heat[i] = 0;
    forest.ashfall[i] = 3;
    expect(
      _line(w, i, _ru),
      'Застывшая лава · пепел извержения${_cold(w, i, _ru)}',
    );

    forest.lava[i] = 0;
    expect(_line(w, i, _en), 'Meadow · ash of the eruption${_cold(w, i, _en)}');
    expect(_line(w, i, _ru), 'Луг · пепел извержения${_cold(w, i, _ru)}');
  });

  test('forest, the water, the sea and the mountains have their names', () {
    final w = _lived(Preset.highlands);
    final land = w.land, forest = w.nature.forest;
    int first(bool Function(int i) test) => [
      for (var i = 0; i < land.size * land.size; i++)
        if (land.inside[i] && test(i)) i,
    ].first;
    final wood = first(forest.wooded);
    expect(_line(w, wood, _ru), startsWith('Лес · '));
    expect(
      _line(w, wood, _ru),
      contains(_ru.worldTree(forest.tree[wood]!.name)),
    );
    final river = first((i) => land.water[i] == Water.river);
    expect(_line(w, river, _en), 'River');
    expect(_line(w, river, _ru), 'Река');
    final mountain = first(
      (i) => land.ground[i] == Ground.mountain && land.water[i] == Water.none,
    );
    expect(_line(w, mountain, _ru), startsWith('Гора'));

    final sea = _lived(Preset.archipelago);
    final open = [
      for (var i = 0; i < sea.land.size * sea.land.size; i++)
        if (sea.land.inside[i] && sea.land.water[i] == Water.sea) i,
    ].first;
    expect(_line(sea, open, _en), 'Sea');
    expect(_line(sea, open, _ru), 'Море');
  });

  test('the animal and the land people took are told', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final a = w.nature.wildlife.all.first;
    expect(
      cellLine(w, (cell: i, animal: a), _ru),
      'Луг${_cold(w, i, _ru)} · ${_ru.worldSpeciesOne(a.species.name)}',
    );
    w.nature.takeLand([i]);
    expect(_line(w, i, _en), "Meadow · people's field${_cold(w, i, _en)}");
  });

  test('a bed lava dried is a dry bed', () {
    // The first island whose eruption buries a stream.
    for (var seed = 1; seed <= 10; seed++) {
      final w = World.create(StartConditions.of(Preset.volcanicIsland), seed);
      while (w.phase != WorldPhase.life) {
        w.step();
      }
      w.erupt();
      for (
        var k = 0;
        w.nature.volcano.phase != VolcanoPhase.quiet || w.nature.fire.burning;
        k++
      ) {
        expect(k, lessThan(3 * World.ticksPerYear));
        w.step();
      }
      final first = StreamBeds.of(World.create(w.conditions, seed).land);
      final buried = [
        for (final i in first.cells)
          if (w.nature.forest.lava[i] > 0) i,
      ];
      if (buried.length < 2) continue;
      final [a, b, ...] = buried;
      final forest = w.nature.forest;
      // Under stone it is the stone; its stone gone, a dry bed.
      for (final i in [a, b]) {
        forest
          ..ash[i] = 0
          ..ashfall[i] = 0;
        w.nature.pasture.grass[i] = 0;
        w.nature.volcano.heat[i] = 0;
      }
      expect(_line(w, a, _en), 'Cooled lava${_cold(w, a, _en)}');
      forest.lava[a] = 0;
      expect(_line(w, a, _en), 'Dry bed${_cold(w, a, _en)}');
      expect(_line(w, a, _ru), 'Сухое русло${_cold(w, a, _ru)}');
      // People's field on it.
      w.nature.takeLand([b]);
      expect(_line(w, b, _en), "Dry bed · people's field${_cold(w, b, _en)}");
      expect(_line(w, b, _ru), 'Сухое русло · поле людей${_cold(w, b, _ru)}');
      return;
    }
    fail('no eruption buried a stream');
  });

  test('snow lies on cooled lava, not on glowing lava', () {
    final w = _lived(Preset.highlands);
    final land = w.land, forest = w.nature.forest;
    final i = [
      for (var i = 0; i < land.size * land.size; i++)
        if (land.inside[i] && land.snow[i] && land.water[i] == Water.none) i,
    ].first;
    forest
      ..tree[i] = null
      ..dead[i] = 0
      ..ash[i] = 0
      ..burn[i] = 0
      ..lava[i] = 5;
    w.nature.pasture.grass[i] = 0;
    expect(_line(w, i, _ru), 'Застывшая лава · снег${_cold(w, i, _ru)}');
    w.nature.volcano.heat[i] = 0.5;
    expect(_line(w, i, _ru), 'Лава');
    expect(_line(w, i, _en), 'Lava');
  });

  test('the fog shows the ground and hides what lies and grows on it', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final forest = w.nature.forest;
    w.nature.pasture.grass[i] = 0.5;
    forest
      ..tree[i] = Tree.oak
      ..age[i] = 1
      ..burn[i] = 0.5;
    w.nature.volcano.heat[i] = 0.5;
    final a = w.nature.wildlife.all.first;
    final fog = w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _en), 'Meadow${_cold(w, i, _en)} · under the fog');
    expect(_line(w, i, _ru), 'Луг${_cold(w, i, _ru)} · под туманом');
    expect(
      cellLine(w, (cell: i, animal: a), _ru),
      'Луг${_cold(w, i, _ru)} · под туманом',
      reason: 'no animal is told under the fog',
    );

    final water = [
      for (var j = 0; j < w.land.size * w.land.size; j++)
        if (w.land.inside[j] &&
            w.land.water[j] != Water.none &&
            w.land.water[j] != Water.marsh)
          j,
    ].first;
    fog.seen[water] = 1;
    final open = _line(w, water, _ru);
    fog.seen[water] = 0;
    expect(_line(w, water, _ru), '$open · под туманом');

    fog.seen[i] = 1;
    expect(_line(w, i, _ru), startsWith('Лава · огонь · трава · дуб'));
  });

  test('an eaten cell tells the share of food left to people', () {
    final w = World.create(StartConditions.of(Preset.broadleaf), 1);
    while (w.people.tribe == null && (w.year ?? 0) <= People.arriveYear + 1) {
      w.step();
    }
    final food = w.people.food!;
    final fog = w.people.fog!;
    final land = w.land;
    final i = [
      for (var i = 0; i < land.size * land.size; i++)
        if (land.inside[i] &&
            land.water[i] == Water.none &&
            food.most(Food.roots, i) > 0 &&
            food.most(Food.insects, i) > 0 &&
            !food.eatenCells.contains(i))
          i,
    ].first;
    fog.seen[i] = 1;
    final en = _line(w, i, _en), ru = _line(w, i, _ru);
    expect(ru, isNot(contains('еды')), reason: 'a cell not eaten says nothing');

    food.take(Food.roots, i, 1e9);
    final share = (food.left(i) * 100).floor();
    expect(share, inExclusiveRange(0, 100));
    expect(_line(w, i, _en), '$en · food for people $share%');
    expect(_line(w, i, _ru), '$ru · еды людям — $share %');

    food.take(Food.insects, i, 1e9);
    for (final f in Food.values) {
      if (f.stocked) food.take(f, i, 1e9);
    }
    expect(_line(w, i, _ru), '$ru · еды людям — 0 %');

    fog.seen[i] = 0;
    expect(_line(w, i, _ru), isNot(contains('еды')), reason: 'under the fog');
  });

  test('every tree and every kind has a name of its own', () {
    for (final words in [_en, _ru]) {
      final noTree = words.worldTree('no such tree');
      for (final t in Tree.values) {
        expect(words.worldTree(t.name), isNot(noTree), reason: t.name);
      }
      final noKind = words.worldSpeciesOne('no such kind');
      for (final s in Species.values) {
        expect(words.worldSpeciesOne(s.name), isNot(noKind), reason: s.name);
      }
    }
  });

  test('land tells its cold, a warm land none', () {
    final tundra = _lived(Preset.tundra);
    final t = _bareMeadow(tundra);
    expect(_line(tundra, t, _en), endsWith(' · bitter cold'));
    expect(_line(tundra, t, _ru), endsWith(' · стужа'));

    final jungle = _lived(Preset.jungle);
    final j = _bareMeadow(jungle);
    expect(_line(jungle, j, _en), isNot(contains('cold')));
    expect(
      _line(jungle, j, _ru),
      isNot(matches(RegExp('прохладно|холодно|стужа'))),
    );
  });
  test('a settlement is told with its tribe, empty while the tribe is '
      'away', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final t = Tribe(
      people: [],
      camp: i,
      arrivedYear: 1,
      arrivedCount: 0,
      id: 4,
      name: 'Аба',
    );
    w.people.tribes.add(t);
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    final s = Settlement(
      cell: i,
      tribe: 4,
      name: 'Аба',
      founded: 1,
      lived: 1,
      land: [i + 1],
    );
    w.people.settlements.add(s);
    expect(_line(w, i, _en), 'Meadow · settlement of the Аба tribe$cold');
    expect(_line(w, i, _ru), 'Луг · поселение племени Аба$coldRu');
    expect(_line(w, i + 1, _ru), contains('поселение племени Аба'));
    t.camp = i + 5;
    expect(
      _line(w, i, _en),
      'Meadow · empty settlement of the Аба tribe · cold hearth$cold',
    );
    expect(
      _line(w, i, _ru),
      'Луг · опустевшее поселение племени Аба · остывший очаг$coldRu',
    );
    w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _ru), isNot(contains('поселение')), reason: 'fog');
  });

  test('dwellings are told with their tribe, left ones as abandoned', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final t = Tribe(
      people: [],
      camp: i,
      arrivedYear: 1,
      arrivedCount: 0,
      id: 4,
      name: 'Аба',
    );
    w.people.tribes.add(t);
    Dwelling of(Frame frame, {int tribe = 4, int? left}) => Dwelling(
      cell: i,
      tribe: tribe,
      frame: frame,
      done: 1,
      builtYear: 1,
      leftYear: left,
    );
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    w.people.dwellings.add(of(Frame.poles));
    expect(_line(w, i, _en), 'Meadow · hut of the Аба tribe$cold');
    expect(_line(w, i, _ru), 'Луг · шалаш племени Аба$coldRu');
    w.people.dwellings.add(of(Frame.poles));
    w.people.dwellings.add(of(Frame.bones));
    expect(
      _line(w, i, _en),
      'Meadow · 2 huts of the Аба tribe · bone dwelling of the Аба tribe$cold',
    );
    expect(
      _line(w, i, _ru),
      'Луг · 2 шалаша племени Аба · жилище из костей племени Аба$coldRu',
    );
    w.people.dwellings
      ..clear()
      ..add(of(Frame.poles, left: 3))
      ..add(of(Frame.bones, tribe: 9));
    expect(
      _line(w, i, _en),
      'Meadow · abandoned hut · abandoned bone dwelling$cold',
    );
    expect(
      _line(w, i, _ru),
      'Луг · брошенный шалаш · брошенное жилище из костей$coldRu',
    );
    w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _ru), isNot(contains('шалаш')), reason: 'fog');
  });

  test('the hearth of a tribe is told while it burns', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final t = Tribe(
      people: [],
      camp: i,
      arrivedYear: 1,
      arrivedCount: 0,
      id: 4,
      name: 'Аба',
    );
    w.people.tribes.add(t);
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    expect(_line(w, i, _en), 'Meadow$cold', reason: 'no fire');
    t.knowledge.add(const Known(Knowing.fire, year: 1));
    expect(_line(w, i, _en), 'Meadow · cold hearth$cold');
    t.lit = true;
    expect(_line(w, i, _en), 'Meadow · hearth of the Аба tribe$cold');
    expect(_line(w, i, _ru), 'Луг · очаг племени Аба$coldRu');
    w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _ru), isNot(contains('очаг')), reason: 'fog');
  });

  test('a quarry and worked-out rock are told, not under the fog', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    final q = Quarry(cell: i);
    w.people.quarries.add(q);
    expect(_line(w, i, _en), 'Meadow$cold', reason: 'nothing broken yet');
    q.work = People.quarryBout;
    expect(_line(w, i, _en), 'Meadow · quarry$cold');
    expect(_line(w, i, _ru), 'Луг · каменоломня$coldRu');
    w.people.quarries.clear();
    w.people.worked.add(i);
    expect(_line(w, i, _en), 'Meadow · worked-out rock$cold');
    expect(_line(w, i, _ru), 'Луг · выработка$coldRu');
    w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _ru), isNot(contains('выработка')), reason: 'fog');
  });

  test('houses of stone are told with their tribe, left ones as abandoned', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    w.people.tribes.add(
      Tribe(
        people: [],
        camp: i,
        arrivedYear: 1,
        arrivedCount: 0,
        id: 4,
        name: 'Аба',
      ),
    );
    Dwelling of({int tribe = 4, int? left}) => Dwelling(
      cell: i,
      tribe: tribe,
      frame: Frame.stone,
      done: 1,
      builtYear: 1,
      leftYear: left,
    );
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    w.people.dwellings.add(of());
    expect(_line(w, i, _en), 'Meadow · stone house of the Аба tribe$cold');
    expect(_line(w, i, _ru), 'Луг · каменный дом племени Аба$coldRu');
    w.people.dwellings.add(of());
    expect(_line(w, i, _en), 'Meadow · 2 stone houses of the Аба tribe$cold');
    expect(_line(w, i, _ru), 'Луг · 2 каменных дома племени Аба$coldRu');
    w.people.dwellings
      ..clear()
      ..addAll([for (var k = 0; k < 5; k++) of(tribe: 9)]);
    expect(_line(w, i, _en), 'Meadow · 5 abandoned stone houses$cold');
    expect(_line(w, i, _ru), 'Луг · 5 брошенных каменных домов$coldRu');
    w.people.dwellings
      ..clear()
      ..add(of(left: 3));
    expect(_line(w, i, _en), 'Meadow · abandoned stone house$cold');
    expect(_line(w, i, _ru), 'Луг · брошенный каменный дом$coldRu');
  });

  test('a well, a pit being dug and a dry pit are told, not under the fog', () {
    final w = _lived(Preset.broadleaf);
    final i = _bareMeadow(w);
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    final well = Well(cell: i, tribe: 0);
    w.people.wells.add(well);
    expect(_line(w, i, _en), 'Meadow · pit being dug for a well$cold');
    expect(_line(w, i, _ru), 'Луг · яма под колодец$coldRu');
    well.state = Pit.dry;
    expect(_line(w, i, _en), 'Meadow · dry pit$cold');
    expect(_line(w, i, _ru), 'Луг · сухая яма$coldRu');
    well.state = Pit.water;
    expect(_line(w, i, _en), 'Meadow · well$cold');
    expect(_line(w, i, _ru), 'Луг · колодец$coldRu');
    w.people.fog = Fog.covered(w.land.size * w.land.size);
    expect(_line(w, i, _ru), isNot(contains('колодец')), reason: 'fog');
  });

  test('a ford is told, and a raft at its near landing by its tribe', () {
    final w = _lived(Preset.broadleaf);
    final n = w.land.size;
    final map = w.people.mapOf(w);
    final ford = map.fords.indexOf(true);
    expect(_line(w, ford, _en), contains('River · ford'));
    expect(_line(w, ford, _ru), contains('Река · брод'));

    w.people.tribes.clear();
    final i = _bareMeadow(w);
    final cold = _cold(w, i, _en), coldRu = _cold(w, i, _ru);
    final ferry = Ferry(near: i, far: i + 2, tribe: 4);
    w.people.crossings.add(ferry);
    expect(_line(w, i, _en), 'Meadow · raft being tied$cold');
    expect(_line(w, i, _ru), 'Луг · недовязанный плот$coldRu');
    ferry.ready = true;
    expect(_line(w, i, _en), 'Meadow · raft$cold', reason: 'no tribe left');
    expect(_line(w, i, _ru), 'Луг · плот$coldRu');
    w.people.tribes.add(
      Tribe(
        people: [],
        camp: i + n,
        arrivedYear: 1,
        arrivedCount: 0,
        id: 4,
        name: 'Аба',
      ),
    );
    expect(_line(w, i, _en), 'Meadow · raft of the Аба$cold');
    expect(_line(w, i, _ru), 'Луг · плот племени Аба$coldRu');
    w.people.fog = Fog.covered(n * n);
    expect(_line(w, i, _ru), isNot(contains('плот')), reason: 'fog');
  });
}
