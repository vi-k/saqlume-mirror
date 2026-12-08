import '../../l10n/app_localizations.dart';
import '../sim/people/dwelling.dart';
import '../sim/people/hearth.dart';
import '../sim/people/people_map.dart';
import '../sim/people/well.dart';
import '../sim/world.dart';
import '../sim/world_land.dart';
import 'world_painter.dart' show MapPoint;

/// The least grass a cell holds for the line to tell of it, of the 0 to 1
/// a cell may carry: less is grazed bare.
const _someGrass = 0.05;

/// The least cold of a cell ([PeopleMap.cold]) the line tells of.
const _someCold = 0.1;

/// The cold from which the line says cold, not mild.
const _coldFrom = 0.35;

/// The cold from which the line says bitter.
const _bitterFrom = 0.7;

/// The line under the pointer on the map ([WorldPainter.pick]) in the
/// language of [words]: what cell [at] of [world] is, what lies and grows
/// on it, the tree standing there, and the animal there if one is; the
/// parts joined by « · », the first with a capital letter.
///
/// The open water and the sea tell their name alone; a bed the water has
/// not reached yet is a dry bed. On land and marsh, what lies over the
/// ground follows: glowing lava, cooled lava, fire, the ash of a fire, the
/// ash of an eruption, snow, grass, berry bushes, and the land people took
/// or fenced. Lava hides the ground it ran over: its cell starts with the
/// lava. A bed lava left dry is a dry bed too, with what lies on it. Snow
/// lies on cooled lava, but glowing lava melts it. A cell people ate from
/// ([FoodStock.left]) tells the share of their food left on it. The
/// dwellings on the cell ([People.dwellings]) follow, counted by their
/// frame and their tribe; those of a tribe that left or died are told as
/// abandoned. Land and marsh tell how cold they are ([PeopleMap.cold]), from mild up; a cell
/// barely cold, or under glowing lava, tells nothing of it.
///
/// Under the people's fog ([People.fog]) the line tells only what shows
/// through it, the ground, the water or the lava's stone, and says the fog
/// lies there: nothing that lies or grows on the cell, and no animal.
String cellLine(World world, MapPoint at, AppLocalizations words) {
  final i = at.cell;
  final land = world.land;
  final forest = world.nature.forest;
  final water = land.water[i];
  final fog = world.people.fog;
  final hidden = fog != null && !fog.isSeen(i);
  final parts = <String>[];
  if (water == Water.sea || world.risen(i) <= 0) {
    parts.add(words.worldCellGround(Water.sea.name));
  } else if (water != Water.none && !world.wet(i)) {
    parts.add(words.worldCellGround('bed'));
  } else if (water != Water.none && water != Water.marsh) {
    parts.add(words.worldCellGround(water.name));
    if (world.people.mapOf(world).fords[i]) parts.add(words.worldCellFord);
  } else {
    final hot = !hidden && world.nature.volcano.heat[i] > 0;
    if (!hot && !(forest.lava[i] > 0)) {
      parts.add(
        words.worldCellGround(
          water == Water.marsh
              ? Water.marsh.name
              : world.nature.volcano.dryBed(i)
              ? 'bed'
              : switch (land.ground[i]) {
                  Ground.mountain || Ground.earthHill => 'mountain',
                  Ground.rock => 'rock',
                  Ground.sand => 'sand',
                  Ground.ash => 'volcanicAsh',
                  Ground.silt => 'silt',
                  Ground.meadow => forest.wooded(i) ? 'forest' : 'meadow',
                },
        ),
      );
    }
    if (hidden) {
      if (forest.lava[i] > 0) parts.add(words.worldCellCover('lavaStone'));
    } else {
      _covers(world, i, parts, words);
      _settlement(world, i, parts, words);
      _dwellings(world, i, parts, words);
      _hearth(world, i, parts, words);
      _well(world, i, parts, words);
      _raft(world, i, parts, words);
      _quarry(world, i, parts, words);
    }
    final cold = PeopleMap.coldAt(world.conditions.preset.cold, land.height[i]);
    if (cold >= _someCold && !hot) {
      parts.add(
        words.worldCellCold(
          cold < _coldFrom
              ? 'mild'
              : cold < _bitterFrom
              ? 'cold'
              : 'bitter',
        ),
      );
    }
  }
  if (hidden) {
    parts.add(words.worldCellCover('fog'));
  } else {
    // Floored, so an eaten cell never reads as whole.
    final left = world.people.food?.left(i) ?? 1;
    if (left < 1) parts.add(words.worldCellFood((left * 100).floor()));
    if (at.animal case final a?) {
      parts.add(words.worldSpeciesOne(a.species.name));
    }
  }
  final line = parts.join(' · ');
  return line.isEmpty ? line : line[0].toUpperCase() + line.substring(1);
}

/// Adds to [parts] in the language of [words] the settlement whose camp
/// or land cell [i] of [world] is ([People.settlementOn]): empty while its
/// tribe camps elsewhere.
void _settlement(
  World world,
  int i,
  List<String> parts,
  AppLocalizations words,
) {
  final s = world.people.settlementOn(i);
  if (s == null) return;
  final home = world.people.tribes.any(
    (t) => t.id == s.tribe && t.camp == s.cell,
  );
  parts.add(
    home
        ? words.worldCellSettlement(s.name)
        : words.worldCellSettlementEmpty(s.name),
  );
}

/// Adds to [parts] in the language of [words] the dwellings on cell [i]
/// of [world], as [cellLine] tells them: huts before dwellings of bone,
/// each tribe's in the order they were begun, the abandoned after.
void _dwellings(
  World world,
  int i,
  List<String> parts,
  AppLocalizations words,
) {
  final counts = <(Frame, String?), int>{};
  for (final d in world.people.dwellingsAt(i)) {
    final t = world.people.tribes.where((t) => t.id == d.tribe).firstOrNull;
    final owner = d.leftYear == null ? t?.name : null;
    counts.update((d.frame, owner), (k) => k + 1, ifAbsent: () => 1);
  }
  for (final left in [false, true]) {
    for (final frame in Frame.values) {
      for (final MapEntry(key: (f, owner), value: count) in counts.entries) {
        if (f != frame || (owner == null) != left) continue;
        final single = count == 1 ? 'yes' : 'no';
        parts.add(switch ((frame, owner)) {
          (Frame.poles, final String tribe) => words.worldCellHut(
            single,
            count,
            tribe,
          ),
          (Frame.bones, final String tribe) => words.worldCellBoneDwelling(
            single,
            count,
            tribe,
          ),
          (Frame.stone, final String tribe) => words.worldCellStoneHouse(
            single,
            count,
            tribe,
          ),
          (Frame.poles, null) => words.worldCellHutLeft(single, count),
          (Frame.bones, null) => words.worldCellBoneDwellingLeft(single, count),
          (Frame.stone, null) => words.worldCellStoneHouseLeft(single, count),
        });
      }
    }
  }
}

/// Adds to [parts] in the language of [words] the hearth on cell [i] of
/// [world] ([People.hearthAt]): a burning one with its tribe, a cold one
/// alone, none where there is none.
void _hearth(World world, int i, List<String> parts, AppLocalizations words) {
  switch (world.people.hearthAt(i)) {
    case (Hearth.lit, final t?):
      parts.add(words.worldCellHearth(t.name));
    case (Hearth.lit || Hearth.cold, _):
      parts.add(words.worldCellHearthCold);
    case (Hearth.none, _):
      break;
  }
}

/// Adds to [parts] in the language of [words] the pit dug for a well on
/// cell [i] of [world] ([People.wellAt]): a well, one being dug, or a dry
/// one.
void _well(World world, int i, List<String> parts, AppLocalizations words) {
  if (world.people.wellAt(i) case final pit?) {
    parts.add(switch (pit.state) {
      Pit.water => words.worldCellWell,
      Pit.digging => words.worldCellPit,
      Pit.dry => words.worldCellDryPit,
    });
  }
}

/// Adds to [parts] in the language of [words] the raft tied from cell [i]
/// of [world] ([People.crossingAt]): one tied, with its tribe if that
/// still lives, or one being tied.
void _raft(World world, int i, List<String> parts, AppLocalizations words) {
  final ferry = world.people.crossingAt(i);
  if (ferry == null) return;
  if (!ferry.ready) {
    parts.add(words.worldCellRaftTying);
    return;
  }
  final tribe = world.people.tribes
      .where((t) => t.id == ferry.tribe)
      .firstOrNull;
  parts.add(
    tribe == null ? words.worldCellRaftLeft : words.worldCellRaft(tribe.name),
  );
}

/// Adds to [parts] in the language of [words] the quarry begun on cell
/// [i] of [world] ([People.quarryAt], [Quarry.begun]), or the rock worked
/// out there ([People.worked]).
void _quarry(World world, int i, List<String> parts, AppLocalizations words) {
  if (world.people.quarryAt(i)?.begun ?? false) {
    parts.add(words.worldCellQuarry);
  } else if (world.people.worked.contains(i)) {
    parts.add(words.worldCellWorked);
  }
}

/// Adds to [parts] in the language of [words] what lies on land or marsh
/// cell [i] of [world] and grows there, as [cellLine] tells it.
void _covers(World world, int i, List<String> parts, AppLocalizations words) {
  final land = world.land;
  final forest = world.nature.forest;
  final pasture = world.nature.pasture;
  final hot = world.nature.volcano.heat[i] > 0;
  final tree = forest.tree[i];
  final dead = tree == null && forest.dead[i] > 0 ? forest.deadKind[i] : null;
  for (final (kind, lies) in [
    ('lava', hot),
    ('lavaStone', forest.lava[i] > 0 && !hot),
    ('fire', forest.burn[i] > 0),
    ('ash', forest.ash[i] > 0),
    ('ashfall', forest.ashfall[i] > 0),
    ('snow', land.snow[i] && !hot),
    ('grass', pasture.grass[i] >= _someGrass),
    (
      'berries',
      tree == null && dead == null && land.tree[i] == null && land.fruit[i] > 0,
    ),
    ('field', forest.taken[i]),
    ('fenced', pasture.closed[i]),
  ]) {
    if (lies) parts.add(words.worldCellCover(kind));
  }
  if (tree != null) parts.add(words.worldTree(tree.name));
  if (dead != null) {
    parts.add(words.worldCellDeadTree(words.worldTree(dead.name)));
  }
}
