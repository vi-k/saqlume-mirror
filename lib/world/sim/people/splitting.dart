import 'dart:math' as math;

import '../nature/nature.dart';
import 'food.dart';
import 'people.dart';
import 'people_map.dart';
import 'person.dart';
import 'tribe.dart';

/// The fewest of a tribe who leave it when it splits, and the fewest who
/// stay: as many as come at first.
const _fewest = 6;

/// Who of [t] leave it when it splits, in the order of the tribe: a third
/// of all, `round(n / 3)`, but no fewer than six, and no fewer than six
/// left to stay; none where that cannot be.
///
/// They are taken from those free to go, of the grown women, the grown men
/// and the children alike: from each a third of it, rounded down, then one
/// more at a time from the women, the men and the children in turn, past
/// those with none free left. Of each the people are taken by age, evenly
/// over it, so that the young and the old go. At least a woman and a man
/// go: a child does not go without the grown. None leave where so many
/// are not free, or no woman or no man is.
///
/// Free to go is one who is not out hunting ([Task.hunt]) or scouting
/// ([Task.scout]), nor hurt, sick or running from fire or lava, nor
/// [dead]: died this step, to be buried as it ends. Nothing is drawn.
List<Person> leavers(Tribe t, {bool Function(Person p)? dead}) {
  final n = t.people.length;
  final count = (n / 3).round() < _fewest ? _fewest : (n / 3).round();
  if (n - count < _fewest) return const [];
  bool free(Person p) =>
      p.task != Task.hunt &&
      p.task != Task.scout &&
      p.hurt <= 0 &&
      p.sick <= 0 &&
      !p.fleeing &&
      !(dead?.call(p) ?? false);
  final groups = [
    for (final of in [
      (Person p) => p.female && !p.child,
      (Person p) => !p.female && !p.child,
      (Person p) => p.child,
    ])
      [
        for (final p in t.people)
          if (free(p) && of(p)) p,
      ]..sort((a, b) {
        final by = a.age.compareTo(b.age);
        return by != 0 ? by : a.id.compareTo(b.id);
      }),
  ];
  final take = [for (final g in groups) g.length ~/ 3];
  var left = count - take.fold(0, (a, b) => a + b);
  while (left > 0) {
    var any = false;
    for (var k = 0; k < groups.length && left > 0; k++) {
      if (take[k] >= groups[k].length) continue;
      take[k]++;
      left--;
      any = true;
    }
    if (!any) return const [];
  }
  if (take[0] == 0 || take[1] == 0) return const [];
  final out = <Person>{
    for (var k = 0; k < groups.length; k++)
      for (var j = 0; j < take[k]; j++)
        groups[k][((2 * j + 1) * groups[k].length) ~/ (2 * take[k])],
  };
  return [
    for (final p in t.people)
      if (out.contains(p)) p,
  ];
}

/// Whether the piece of land of [camp] on [m] ([PeopleMap.pieces]) feeds
/// one more tribe than the living ones of [tribes] whose camps are on it:
/// by its cells ([cellsFeedAnother]), or because it has an island with no
/// tribe on it and none going to it ([emptyIsles]). No piece is of a camp
/// off the land, and it feeds none. Nothing is drawn.
bool landFeedsAnother(
  PeopleMap m,
  int camp,
  Iterable<Tribe> tribes, {
  int perTribe = People.landPerTribe,
}) =>
    cellsFeedAnother(m, camp, tribes, perTribe: perTribe) ||
    emptyIsles(m, camp, tribes).isNotEmpty;

/// Whether the piece of land of [camp] on [m] ([PeopleMap.pieces]) has
/// cells enough to feed one more tribe than the living ones of [tribes]
/// whose camps are on it: it feeds one for each [perTribe] cells of it,
/// [People.landPerTribe] unless told, and one at least. No piece is of a
/// camp off the land, and it feeds none. Nothing is drawn.
bool cellsFeedAnother(
  PeopleMap m,
  int camp,
  Iterable<Tribe> tribes, {
  int perTribe = People.landPerTribe,
}) {
  final id = m.pieces.id, piece = id[camp];
  if (piece < 0) return false;
  final most = math.max(1, m.pieces.cells[piece] ~/ perTribe);
  var on = 0;
  for (final o in tribes) {
    if (o.people.isNotEmpty && id[o.camp] == piece) on++;
  }
  return on < most;
}

/// The islands ([PeopleMap.isles]) of the piece of land of [camp] on [m]
/// that are not the island of [camp] and have on them neither the camp
/// nor the goal of the way ([Tribe.route]) of any living tribe of
/// [tribes]; their numbers. None where [camp] is off the islands, or the
/// piece is one island. Nothing is drawn.
Set<int> emptyIsles(PeopleMap m, int camp, Iterable<Tribe> tribes) {
  final isles = m.isles, own = isles.id[camp];
  if (own < 0 || isles.cells.length == m.pieces.cells.length) return const {};
  final piece = m.pieces.id[camp];
  final empty = <int>{};
  for (var i = 0; i < isles.id.length; i++) {
    final k = isles.id[i];
    if (k >= 0 && k != own && m.pieces.id[i] == piece) empty.add(k);
  }
  if (empty.isEmpty) return empty;
  return empty..removeAll(takenIsles(m, tribes));
}

/// The islands ([PeopleMap.isles]) of [m] that have on them the camp or
/// the goal of the way ([Tribe.route]) of a living tribe of [tribes]; their
/// numbers; -1, off the islands, may be among them. Nothing is drawn.
Set<int> takenIsles(PeopleMap m, Iterable<Tribe> tribes) {
  final isles = m.isles, taken = <int>{};
  for (final o in tribes) {
    if (o.people.isEmpty) continue;
    taken.add(isles.id[o.camp]);
    if (o.onRoute) taken.add(isles.id[o.route.last]);
  }
  return taken;
}

/// Whether [t] is grown and crowded at its camp on [m]: of
/// [People.splitFrom] or more, with less food it may eat round the camp
/// ([Tribe.foodAround] of [food], on the cells [open] takes) than it eats
/// in [People.crowdYears] years. The eggs count as [FoodStock.spring]
/// holds them: the caller sets it for the time asked of. Nothing is drawn.
bool crowded(
  Tribe t,
  PeopleMap m,
  FoodStock food,
  bool Function(int cell) open,
) {
  final n = t.people.length;
  if (n < People.splitFrom) return false;
  final need = n * Nature.secondsPerYear * People.crowdYears;
  return t.foodAround(t.camp, m, food, seen: open, enough: need) < need;
}
