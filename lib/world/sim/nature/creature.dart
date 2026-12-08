import 'species.dart';

/// The axis of the world an animal walks along: animals go along the axes
/// only, one leg after the other.
enum StepAxis {
  x,
  y;

  /// The other axis.
  StepAxis get other => this == x ? y : x;
}

/// One animal, as the sketch's animal object: where it is and where it
/// goes, how it rests, ages, thirsts and hungers, and the group it follows.
///
/// Places are in cells: `x` 2.5 stands in the middle of the third column.
/// Time is in seconds of the sketch, `Nature.secondsPerYear` to a year.
/// The animal is plain state: `moves.dart` and `Wildlife` change it.
final class Creature {
  Creature({
    required this.id,
    required this.species,
    required this.x,
    required this.y,
    required this.home,
    double? tx,
    double? ty,
    double? px,
    double? py,
    this.rest = 0,
    this.feeding = 0,
    this.mousing,
    this.waterForaging,
    this.age = 1,
    double? life,
    this.lead,
    this.leaving = false,
    this.dir = 0,
    this.axis = StepAxis.x,
    this.hidden = false,
    this.drop = false,
    this.fall = 0,
    this.female = false,
    this.hunger = 0,
    this.thirst = 0,
    this.thirstAt = 0,
    this.hurry = false,
    this.scared = 0,
    this.fleeing = false,
    this.hunting = false,
    this.drinking = false,
    this.head,
    this.gone = false,
    this.crossing,
  }) : tx = tx ?? x,
       ty = ty ?? y,
       px = px ?? x,
       py = py ?? y,
       life = life ?? species.life;

  /// Reads an animal written by [toJson], all but its [lead]: that one is
  /// another animal, linked by [readAll].
  factory Creature.fromJson(Map<String, Object?> json) {
    double d(String key) => (json[key]! as num).toDouble();
    final home = json['home']! as List<Object?>;
    return Creature(
      id: json['id']! as int,
      species: Species.values.byName(json['species']! as String),
      x: d('x'),
      y: d('y'),
      px: d('px'),
      py: d('py'),
      tx: d('tx'),
      ty: d('ty'),
      home: (home[0]! as int, home[1]! as int),
      rest: d('rest'),
      feeding: (json['feeding'] as num?)?.toDouble() ?? 0,
      mousing: (json['mousing'] as num?)?.toDouble(),
      waterForaging: (json['waterForaging'] as num?)?.toDouble(),
      age: d('age'),
      life: d('life'),
      leaving: json['leaving']! as bool,
      dir: json['dir']! as int,
      axis: StepAxis.values.byName(json['axis']! as String),
      hidden: json['hidden']! as bool,
      drop: json['drop']! as bool,
      fall: d('fall'),
      female: json['female']! as bool,
      hunger: d('hunger'),
      thirst: d('thirst'),
      thirstAt: d('thirstAt'),
      hurry: json['hurry']! as bool,
      scared: d('scared'),
      fleeing: json['fleeing']! as bool,
      hunting: json['hunting']! as bool,
      drinking: json['drinking']! as bool,
      head: (json['head'] as num?)?.toDouble(),
      gone: json['gone']! as bool,
      crossing: switch (json['crossing']) {
        final List<Object?> c => Crossing.fromJson(c),
        _ => null,
      },
    );
  }

  /// Reads animals written by [toJson], in their order, and links each to
  /// its [lead] by [leadId]; throws [FormatException] on a lead that is not
  /// among them.
  static List<Creature> readAll(List<Object?> json) {
    final maps = [for (final v in json) v! as Map<String, Object?>];
    final all = [for (final m in maps) Creature.fromJson(m)];
    final byId = {for (final a in all) a.id: a};
    for (var k = 0; k < all.length; k++) {
      final id = maps[k]['leadId'] as int?;
      if (id == null) continue;
      all[k].lead = byId[id] ?? (throw FormatException('no lead $id', id));
    }
    return all;
  }

  /// The animal's number, unique in its world and growing with every new
  /// animal: animals stand in their world's list in the order of [id].
  final int id;

  final Species species;

  /// Where it stands.
  double x, y;

  /// Where it stood before the last step: the picture draws it between.
  double px, py;

  /// Where it is going.
  double tx, ty;

  /// Seconds it rests before it chooses where to go next; grazers graze
  /// while they rest.
  double rest;

  /// Seconds left eating a successful hunt or aquatic catch during natural rests.
  /// Hunters keep their meal while walking; aquatic feeders eat at the bank.
  double feeding;

  /// Duration of the visible mouse hunt, within an existing natural rest.
  static const mousingDuration = 2.4;

  /// Elapsed mouse-hunt seconds, or null outside that scene. A completed
  /// scene stays at [mousingDuration] until the rest ends, preventing a loop.
  double? mousing;

  /// Seconds spent finding aquatic food before the two-second meal.
  static const waterSearchDuration = 1.0;

  /// Search and meal together, without extending the animal's natural rest.
  static const waterForagingDuration = waterSearchDuration + 2;

  /// Elapsed aquatic search and meal, or null outside that scene. Completion
  /// stays marked until the rest ends, so a long rest does not repeat a catch.
  double? waterForaging;

  /// Years lived, and years it will live.
  double age, life;

  /// The animal whose group it walks with, its herd's leader or its
  /// mother; null for one who leads or lives alone.
  Creature? lead;

  /// Going off over the edge of the map, never to come back.
  bool leaving;

  /// Which way it faces: 0 along x, 1 along y, 2 back along x, 3 back
  /// along y.
  int dir;

  /// The axis it walks along now.
  StepAxis axis;

  /// The cell its place is round: its herd's pasture, its hunting ground.
  (int, int) home;

  /// Not yet come: still in the air or beyond the edge.
  bool hidden;

  /// One of the first animals, dropping from the air when its [rest] is
  /// out.
  bool drop;

  /// How high above the ground it still is, falling.
  double fall;

  bool female;

  /// Seconds of hunger, for hunters: three years of it kill.
  double hunger;

  /// Seconds since it last drank.
  double thirst;

  /// [thirst] at which it goes to drink; 0 until first drawn.
  double thirstAt;

  /// Hurrying: rests barely at all on arriving.
  bool hurry;

  /// Seconds it still runs scared of a hunter or a rival.
  double scared;

  /// Fleeing a fire.
  bool fleeing;

  /// Running at prey.
  bool hunting;

  /// Drinking, or walking with a leader who drinks.
  bool drinking;

  /// The heading a grazer keeps, in radians, turning slowly; null until it
  /// first grazes.
  double? head;

  /// Lost to the land: leaving with no way off it.
  bool gone;

  /// Swimming over to a piece of land its kind died out on; null for one
  /// that stays on its own.
  Crossing? crossing;

  /// The [id] of [lead].
  int? get leadId => lead?.id;

  /// Everything about the animal, [lead] by its [id].
  Map<String, Object?> toJson() => {
    'id': id,
    'species': species.name,
    'x': x,
    'y': y,
    'px': px,
    'py': py,
    'tx': tx,
    'ty': ty,
    'home': [home.$1, home.$2],
    'rest': rest,
    if (feeding > 0) 'feeding': feeding,
    if (mousing != null) 'mousing': mousing,
    if (waterForaging != null) 'waterForaging': waterForaging,
    'age': age,
    'life': life,
    'leadId': leadId,
    'leaving': leaving,
    'dir': dir,
    'axis': axis.name,
    'hidden': hidden,
    'drop': drop,
    'fall': fall,
    'female': female,
    'hunger': hunger,
    'thirst': thirst,
    'thirstAt': thirstAt,
    'hurry': hurry,
    'scared': scared,
    'fleeing': fleeing,
    'hunting': hunting,
    'drinking': drinking,
    'head': head,
    'gone': gone,
    if (crossing case final c?) 'crossing': c.toJson(),
  };
}

/// The way of an animal that swims over to a cut-off piece of land its
/// kind died out on: over its own land to the shore [from], across the
/// water straight to the cell [to] of the other piece, by the end of year
/// [until] or never.
final class Crossing {
  const Crossing({required this.from, required this.to, required this.until});

  /// Reads a way written by [toJson].
  factory Crossing.fromJson(List<Object?> json) {
    int at(int k) => json[k]! as int;
    return Crossing(from: (at(0), at(1)), to: (at(2), at(3)), until: at(4));
  }

  /// The cell of its own land it sets out from, and the cell of the other
  /// piece it lands on: in a line along one axis, only water between.
  final (int, int) from, to;

  /// The year at whose end it gives up its way and stays where it is, if
  /// it is on land then; in the water it swims on.
  final int until;

  List<Object?> toJson() => [from.$1, from.$2, to.$1, to.$2, until];
}
