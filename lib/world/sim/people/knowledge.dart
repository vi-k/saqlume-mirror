import 'dart:collection';

import '../nature/species.dart';
import '../start_conditions.dart';
import 'food.dart';

/// What a tribe can know of the world. Written by case name.
enum Knowing {
  /// A kind of animal, `species`, kills people.
  dangerous,

  /// The tribe can hunt a kind of animal, `species`.
  canHunt,

  /// A sort `sort` of a food, `food`, makes people sick.
  poisonous,

  /// A sort `sort` of a food, `food`, is safe to eat: the tribe ate it
  /// and none fell ill.
  edible,

  /// The tribe knaps stone: its grown lived by rock or pebbles long
  /// enough (`People.stoneNeed`). Of no kind of animal and no food, and
  /// learnt by no one person.
  stone,

  /// The tribe makes vessels of stomachs and bladders, and carries water
  /// in them: its grown gutted enough big game while it knapped stone
  /// (`People.vesselNeed`). Of no kind of animal and no food, and learnt
  /// by no one person.
  vessels,

  /// The tribe builds dwellings, huts of poles or of bone, under hides:
  /// it lived in the cold long enough (`People.shelterNeed`) with hides
  /// enough (`People.shelterHides`). Of no kind of animal and no food, and
  /// learnt by no one person.
  shelter,

  /// The tribe fences its settlements with poles: an animal killed one of
  /// it within `People.fenceReach` cells of its camp, with wood by the
  /// camp to fence with. Of no kind of animal and no food, the kind told
  /// in the chronicle alone, and learnt by no one person.
  fence,

  /// The tribe makes fire, by wood on wood or a spark of stone on stone:
  /// it knapped stone, had fuel by its camp and lived by it in need long
  /// enough, or saw a wildfire (`People.fireNeed`). Of no kind of animal
  /// and no food, and learnt by no one person.
  fire,

  /// The tribe digs wells with sticks sharpened on stone: it knapped
  /// stone, carried water in vessels, and its grown stood far from a drink
  /// long enough (`People.wellNeed`). Of no kind of animal and no food,
  /// and learnt by no one person.
  well,

  /// The tribe breaks stone from the rock by its camp and builds houses of
  /// it: it knapped stone, built dwellings and lived in its own by the
  /// rock long enough (`People.quarryNeed`). Of no kind of animal and no
  /// food, and learnt by no one person.
  quarry,

  /// The tribe found an ore, `ore`, in a vein of the rock it quarried. Of
  /// no kind of animal and no food, learnt by no one person, and not sent
  /// to other tribes: it is the rock by this camp that holds it.
  ore,

  /// The tribe ties rafts to cross a strait: it knapped stone and took up
  /// a first raft site, either after living long enough on a wooded shore
  /// facing seen land of another piece (`People.raftNeed`), crowded
  /// where no branch could leave it by land, toward an empty island first
  /// (`People._raftWhenCrowded`), sent as a branch of such a tribe to a
  /// landing toward one (`People._raftBranch`), or leaving its camp for
  /// food on such land, to a camp by a landing toward an empty island
  /// (`People._landingCamp`), and saw that raft ready. It also comes by
  /// news from another tribe. Of no kind of animal and no food, and learnt
  /// by no one person.
  raft,
}

/// One thing a tribe knows: [what], of which kind of animal [species],
/// sort [sort] of [food] or [ore], learnt in [year], first by the person
/// named [by], a woman when [she], with [others] more.
final class Known {
  const Known(
    this.what, {
    this.species,
    this.food,
    this.sort,
    this.ore,
    required this.year,
    this.by,
    this.she,
    this.others,
  });

  /// Reads a thing known written by [toJson]; null for one of a kind of
  /// knowing, a kind of animal, a food or an ore not known now, which is
  /// let go as a tribe's skill at such a kind is.
  static Known? fromJson(Map<String, Object?> json) {
    final what = Knowing.values.asNameMap()[json['what']! as String];
    final species = switch (json['species']) {
      final String s => Species.values.asNameMap()[s],
      _ => null,
    };
    final food = switch (json['food']) {
      final String f => Food.values.asNameMap()[f],
      _ => null,
    };
    final ore = switch (json['ore']) {
      final String o => Ore.values.asNameMap()[o],
      _ => null,
    };
    if (what == null ||
        (json['species'] != null && species == null) ||
        (json['food'] != null && food == null) ||
        (json['ore'] != null && ore == null)) {
      return null;
    }
    return Known(
      what,
      species: species,
      food: food,
      sort: json['sort'] as int?,
      ore: ore,
      year: json['year']! as int,
      by: json['by'] as String?,
      she: json['she'] as bool?,
      others: json['others'] as int?,
    );
  }

  final Knowing what;

  /// The kind of animal it is about, if it is about one.
  final Species? species;

  /// The food it is about, if it is about one.
  final Food? food;

  /// The sort of [food] it is about, if it is about one: an index into
  /// [Food.sorts].
  final int? sort;

  /// The ore it is about, if it is about one.
  final Ore? ore;

  /// The year of the world it was learnt in.
  final int year;

  /// The name of the person who learnt it first, if one did.
  final String? by;

  /// Whether the one who learnt it first is a woman, if one did.
  final bool? she;

  /// How many more learnt it with the first, for a hunt: those who hunted
  /// with them.
  final int? others;

  /// Whether this is [what] of exactly [species], [food], [sort] and
  /// [ore].
  bool same(
    Knowing what, {
    Species? species,
    Food? food,
    int? sort,
    Ore? ore,
  }) =>
      this.what == what &&
      this.species == species &&
      this.food == food &&
      this.sort == sort &&
      this.ore == ore;

  Map<String, Object?> toJson() => {
    'what': what.name,
    if (species case final s?) 'species': s.name,
    if (food case final f?) 'food': f.name,
    'sort': ?sort,
    if (ore case final o?) 'ore': o.name,
    'year': year,
    'by': ?by,
    'she': ?she,
    'others': ?others,
  };
}

/// Everything a tribe knows, in the order it learnt it. A new tribe knows
/// nothing: what a tribe gone knew is gone with it.
final class Knowledge {
  Knowledge();

  /// Reads knowledge written by [toJson].
  factory Knowledge.fromJson(Map<String, Object?> json) {
    final k = Knowledge();
    for (final e in json['entries']! as List<Object?>) {
      if (Known.fromJson(e! as Map<String, Object?>) case final known?) {
        k._entries.add(known);
      }
    }
    return k;
  }

  /// A new knowledge with the same things known, in the same order: what a
  /// tribe that leaves its mother knows on the day it leaves.
  Knowledge copy() => Knowledge().._entries.addAll(_entries);

  final List<Known> _entries = [];

  /// What the tribe knows, first learnt first; a view that cannot be
  /// changed.
  List<Known> get entries => UnmodifiableListView(_entries);

  /// Whether the tribe knows [what] of exactly [species], [food], [sort]
  /// and [ore]: a thing known of no kind of animal is not known of every
  /// kind.
  bool knows(
    Knowing what, {
    Species? species,
    Food? food,
    int? sort,
    Ore? ore,
  }) => _entries.any(
    (k) => k.same(what, species: species, food: food, sort: sort, ore: ore),
  );

  /// Learns [k]; true when the tribe did not know it yet, false, and
  /// nothing changes, when it did.
  bool add(Known k) {
    if (knows(
      k.what,
      species: k.species,
      food: k.food,
      sort: k.sort,
      ore: k.ore,
    )) {
      return false;
    }
    _entries.add(k);
    return true;
  }

  Map<String, Object?> toJson() => {
    'entries': [for (final k in _entries) k.toJson()],
  };
}
