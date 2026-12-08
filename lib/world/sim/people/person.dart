import '../nature/creature.dart';
import '../world_random.dart';
import 'knowledge.dart';

/// What a person is at: the cases are written to disk by name.
///
/// Walking gives [rest], [gather] (out and back), [home] and [move]; the
/// rest are named for the tasks that fill them in.
enum Task {
  /// Stands at the camp, then goes out.
  rest,

  /// Goes out from the camp to gather, and comes back.
  gather,

  /// Goes after an animal, [Person.prey], and comes back.
  hunt,
  scout,

  /// Comes back to the camp.
  home,
  flee,

  /// Goes to a camp the tribe moves to.
  move,

  /// Goes to drink at the nearest place for it, and comes back.
  drink,

  /// Builds a dwelling: walks to the wood near the camp for poles and
  /// carries them home, or works bone at the camp (`Building`).
  build,

  /// Digs a well: walks to the pit the tribe digs, works at it a while at
  /// a time, and comes back (`Digging`).
  dig,

  /// Quarries stone: walks to the quarry by the camp, breaks stone there a
  /// while at a time, and comes back (`Quarrying`).
  quarry,

  /// Ties a raft: walks to the wood by the landing for poles, carries them
  /// to the landing, works there a while and goes back for more
  /// (`Rafting`).
  raft,
}

/// One person: who they are, where they stand and go, how they age, hunger,
/// thirst and rest.
///
/// A person is not a [Creature]: no kind of animal, not counted with the
/// animals. They move as animals do, though, so they keep the same places:
/// in cells, `x` 2.5 standing in the middle of the third column, drawn
/// between [px], [py] and [x], [y]. Time is in seconds of the sketch,
/// `Nature.secondsPerYear` to a year, but [age] and [life] are in years.
final class Person {
  Person({
    required this.id,
    required this.name,
    required this.female,
    required this.age,
    required this.life,
    required this.x,
    required this.y,
    double? px,
    double? py,
    double? tx,
    double? ty,
    this.dir = 0,
    this.axis = StepAxis.x,
    this.hunger = 0,
    this.pack = 0,
    this.meatless = 0,
    this.thirst = 0,
    this.lastWater = -1,
    this.lookedFor = -1,
    this.rest = 0,
    this.fleeing = false,
    this.task = Task.rest,
    this.sick = 0,
    this.hurt = 0,
    this.prey,
    List<Known>? news,
  }) : news = news ?? [],
       px = px ?? x,
       py = py ?? y,
       tx = tx ?? x,
       ty = ty ?? y;

  /// Reads a person written by [toJson].
  factory Person.fromJson(Map<String, Object?> json) {
    double d(String key) => (json[key]! as num).toDouble();
    return Person(
      id: json['id']! as int,
      name: json['name']! as String,
      female: json['female']! as bool,
      age: d('age'),
      life: d('life'),
      x: d('x'),
      y: d('y'),
      px: d('px'),
      py: d('py'),
      tx: d('tx'),
      ty: d('ty'),
      dir: json['dir']! as int,
      axis: StepAxis.values.byName(json['axis']! as String),
      hunger: d('hunger'),
      pack: (json['pack'] as num?)?.toDouble() ?? 0,
      meatless: (json['meatless'] as num?)?.toDouble() ?? 0,
      thirst: d('thirst'),
      lastWater: json['lastWater'] as int? ?? -1,
      lookedFor: json['lookedFor'] as int? ?? -1,
      rest: d('rest'),
      fleeing: json['fleeing']! as bool,
      task: switch (json['task']) {
        final String name => Task.values.byName(name),
        _ => Task.rest,
      },
      sick: (json['sick'] as num?)?.toDouble() ?? 0,
      hurt: (json['hurt'] as num?)?.toDouble() ?? 0,
      prey: json['prey'] as int?,
      news: [
        for (final k in json['news'] as List<Object?>? ?? const [])
          ?Known.fromJson(k! as Map<String, Object?>),
      ],
    );
  }

  /// How far a person walks in a second of the sketch, in cells; running
  /// they go [runFactor] times as fast.
  static const speed = 0.5;
  static const runFactor = 2.2;

  /// Age under which a person is a child: no hunter, and weaker.
  static const childUntil = 14.0;

  /// The person's number, unique in its world and growing with every new
  /// person: people stand in their tribe in the order of [id].
  final int id;

  /// The name the chronicle calls them by, in Russian.
  final String name;

  final bool female;

  /// Years lived.
  double age;

  /// Years they live, unless something ends them sooner.
  final double life;

  /// Where they stand.
  double x, y;

  /// Where they stood before the last step: the picture draws them between.
  double px, py;

  /// Where they are going.
  double tx, ty;

  /// The way they face: 0 along x, 1 along y, 2 back along x, 3 back
  /// along y, as an animal's `dir`.
  int dir;

  /// The axis they walk along now.
  StepAxis axis;

  /// Seconds since they last ate.
  double hunger;

  /// Seconds of being fed they carry, taken from the camp the tribe left:
  /// eaten when hungry, before anything else.
  double pack;

  /// Seconds since they last ate meat, big game or small: one long without
  /// it wants it, hungry or not.
  double meatless;

  /// Seconds since they last drank: at water, in a wood, or at the camp
  /// of a tribe with vessels, where water is carried. One past their limit
  /// dies of thirst.
  double thirst;

  /// The place to drink they last turned to on the way, thirsty: walking
  /// to the camp, as a mover or going home, they do not turn to it again
  /// before they stand at the camp. -1 since then, and since they last set
  /// out for food or a hunt or the tribe moved its camp.
  int lastWater;

  /// The camp they last looked for water on the way to, its way past
  /// their water, since they last stood where they drink: on dry land
  /// they look once for it. -1 since then, and so on each step they stand
  /// where they drink.
  int lookedFor;

  /// Seconds they rest before they choose where to go next.
  double rest;

  /// Whether they run from fire or lava.
  bool fleeing;

  /// What they are at.
  Task task;

  /// Seconds they are still sick for, poisoned: they stand where they are.
  double sick;

  /// Seconds they are still hurt for, by an animal they hunted: they go
  /// home and stay at the camp.
  double hurt;

  /// The [Creature.id] of the animal they hunt, while [Task.hunt].
  int? prey;

  /// What they saw and the tribe does not know yet, the first seen first:
  /// the tribe learns it when they come to the camp.
  final List<Known> news;

  bool get child => age < childUntil;

  /// Sets out for a place inside [cell] of a map [size] across, [task]
  /// being what they set out for. Draws two numbers from [r].
  void goTo(int cell, int size, Task task, WorldRandom r) {
    this.task = task;
    tx = cell % size + 0.2 + r.next() * 0.6;
    ty = cell ~/ size + 0.2 + r.next() * 0.6;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'female': female,
    'age': age,
    'life': life,
    'x': x,
    'y': y,
    'px': px,
    'py': py,
    'tx': tx,
    'ty': ty,
    'dir': dir,
    'axis': axis.name,
    'hunger': hunger,
    if (pack != 0) 'pack': pack,
    if (meatless != 0) 'meatless': meatless,
    'thirst': thirst,
    if (lastWater >= 0) 'lastWater': lastWater,
    if (lookedFor >= 0) 'lookedFor': lookedFor,
    'rest': rest,
    'fleeing': fleeing,
    'task': task.name,
    if (sick != 0) 'sick': sick,
    if (hurt != 0) 'hurt': hurt,
    'prey': ?prey,
    if (news.isNotEmpty) 'news': [for (final k in news) k.toJson()],
  };
}
