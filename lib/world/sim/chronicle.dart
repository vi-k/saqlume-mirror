import 'dart:collection';

/// What the chronicle can record. Written by case name.
enum ChronicleEvent {
  emptyWater,
  landRose,
  waterCame,
  landGreened,

  /// The first animals came to the land.
  animalsCame,

  /// No animal of a kind, `species`, has been seen for twenty years. No
  /// longer written, since [speciesGone] tells it the year it happens;
  /// worlds written before keep it.
  speciesLongGone,

  /// The last of a kind, `species`, left or died.
  speciesGone,

  /// A kind, `species`, came back over the edge after it was gone.
  speciesBack,

  /// A kind, `species`, is gone, and no way leads to its land.
  speciesNeverBack,

  /// A grove of the start forest is lost for good; `wet` is `yes` for one
  /// by the water.
  groveLost,

  /// A fire went out: `trees` burnt, `animals` died in the flames.
  forestFire,

  /// More of a kind, `species`, lived than the land feeds: `count` died
  /// of sickness in a year.
  crowded,

  /// Hunters of a kind, `species`, short of prey: `count` starved in a
  /// year.
  starved,

  /// No water was left for a kind, `species`, to reach: `count` went off
  /// to look for it in a year.
  leftForWater,

  /// People took all the ground of a kind, `species`: `count` went off in
  /// a year.
  leftForLand,

  /// The forest grew too thick: `trees` sickened and dried in a year.
  forestThick,

  /// A hundred years went by: the forest stands on `forest` percent of the
  /// land, and `animals` live on it.
  century,

  /// The volcano began to smoke: it will erupt in a year or two.
  volcanoSmoke,

  /// The volcano erupted, and its lava stood and the fire it lit went
  /// out: `trees` burnt under the lava and in the fire, `animals` died.
  volcanoErupted,

  /// The ash of an eruption fell on the land.
  ashFell,

  /// The first people came to the land, `count` of them.
  peopleCame,

  /// People were brought after a tribe died out, `count` of them.
  newPeopleCame,

  /// The tribe learnt that a sort, `sort`, of a food, `food`, is poison:
  /// `name` fell ill of it first, a woman when `she` is `true`.
  learnedPoison,

  /// The tribe learnt that a kind of animal, `species`, is dangerous:
  /// `name` was the first to know it and lived, a woman when `she` is
  /// `true`.
  learnedDanger,

  /// The tribe took a kind of animal, `species`, for the first time:
  /// `name` led the hunt, with `others` more.
  firstHunt,

  /// The tribe learnt to knap stone, living by it; no one is named, as
  /// many learnt it.
  learnedStone,

  /// The tribe moved its camp: to other water or far along the same,
  /// before the food round the old one ran out or away from an animal it
  /// keeps off; or anywhere, because the water or the land of the old one
  /// was gone.
  tribeMoved,

  /// The last one of the tribe died; it came in the year `year`.
  tribeDied,

  /// The tribe learnt to make vessels of stomachs and bladders; no one is
  /// named, as many learnt it.
  learnedVessels,

  /// The tribe `tribe` split: `count` of it left for new land and became
  /// the tribe `newTribe`.
  tribeSplit,

  /// The tribe learnt to build dwellings of poles or bone and hides; no
  /// one is named, as many learnt it.
  learnedShelter,

  /// The tribe lived long at its camp in its dwellings, and it became a
  /// settlement.
  settled,

  /// No one lived in the settlement of the tribe `tribe` for long, or the
  /// tribe died: its land is nature's again.
  settlementEmptied,

  /// An animal of kind `species` killed one of the tribe by its camp, and
  /// the tribe learnt to fence its settlements; no one is named.
  learnedFence,

  /// The tribe learnt to make fire, `blaze` `true` if it saw a wildfire
  /// before; no one is named, as many learnt it.
  learnedFire,

  /// The tribe learnt to dig wells; no one is named, as many learnt it.
  learnedWell,

  /// The tribe learnt to tie rafts; no one is named, as many learnt it.
  learnedRaft,

  /// The tribe tied a raft across the `water` (a `Water` by name: `river`,
  /// `lake` or `sea`).
  tiedRaft,

  /// The tribe, a branch sent to tie a raft toward an empty island, went
  /// over on it to live on that island.
  crossedRaft,

  /// The tribe dug a well and found water.
  dugWell,

  /// The tribe dug for a well and found no water; the pit stays dry.
  dryPit,

  /// The tribe learnt to quarry stone; no one is named, as many learnt it.
  learnedQuarry,

  /// The tribe built its first house of stone.
  builtStoneHouse,

  /// The tribe found an ore, `ore` (an `Ore` by name), in a vein of the
  /// rock it quarried.
  foundOre,
}

/// One line of the chronicle: when, what, and the words to fill it in with.
final class ChronicleEntry {
  const ChronicleEntry({
    required this.tick,
    required this.event,
    required this.args,
  });

  factory ChronicleEntry.fromJson(Map<String, Object?> json) {
    return ChronicleEntry(
      tick: json['tick']! as int,
      event: ChronicleEvent.values.byName(json['event']! as String),
      args: Map.unmodifiable({
        for (final e in (json['args']! as Map<String, Object?>).entries)
          e.key: e.value! as String,
      }),
    );
  }

  final int tick;
  final ChronicleEvent event;
  final Map<String, String> args;

  Map<String, Object?> toJson() => {
    'tick': tick,
    'event': event.name,
    'args': args,
  };
}

/// The world's record of what happened, oldest first.
final class Chronicle {
  Chronicle();

  factory Chronicle.fromJson(Map<String, Object?> json) {
    final chronicle = Chronicle();
    for (final e in json['entries']! as List<Object?>) {
      chronicle.add(ChronicleEntry.fromJson(e! as Map<String, Object?>));
    }
    return chronicle;
  }

  final List<ChronicleEntry> _entries = [];

  /// All entries, oldest first; a view that cannot be changed.
  List<ChronicleEntry> get entries => UnmodifiableListView(_entries);

  void add(ChronicleEntry entry) => _entries.add(entry);

  /// The newest [count] entries, oldest of them first; [count] must not be
  /// negative.
  List<ChronicleEntry> latest(int count) {
    RangeError.checkNotNegative(count, 'count');
    final from = _entries.length > count ? _entries.length - count : 0;
    return _entries.sublist(from);
  }

  Map<String, Object?> toJson() => {
    'entries': [for (final e in _entries) e.toJson()],
  };
}
