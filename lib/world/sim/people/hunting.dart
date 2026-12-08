import 'dart:math' as math;

import '../nature/creature.dart';
import '../nature/nature.dart';
import '../nature/nature_tally.dart';
import '../nature/species.dart';
import '../world_random.dart';
import 'drink_map.dart';
import 'fog.dart';
import 'food.dart';
import 'knowledge.dart';
import 'people.dart';
import 'people_map.dart';
import 'person.dart';
import 'threat.dart';
import 'tribe.dart';

/// What came of people and the big animals, counted while the world runs
/// and not written: the cases and the measures read it.
final class HuntTally {
  /// How many times a hunter went at a person.
  var attacks = 0;

  /// The people killed by hunters, by the hunter's kind.
  final killed = <Species, int>{};

  /// How many times people beat a hunter off.
  var beatenOff = 0;

  /// The hunts of big game gone out after each kind, and those that took
  /// one.
  final tried = <Species, int>{}, won = <Species, int>{};

  /// How many hunters a beast they hunted hurt, and how many it killed.
  var hurt = 0, diedHunting = 0;

  /// How many of [killed] died on a cell a fence shelters
  /// ([Hunting.sheltered]): none, as the hunters do not go at people
  /// there.
  var killedInside = 0;

  /// The attacks a fence turned away ([Hunting.sheltered]), as many as
  /// were to be expected: the chance a hunter in reach of a person had to
  /// go at them in each step, summed. Nothing is drawn for them.
  var turnedAway = 0.0;

  /// How many of [killed] died by the camp of their tribe
  /// ([Hunting.atHearth]), and how many of those while its hearth burned
  /// (`Tribe.lit`).
  var killedAtCamp = 0, killedAtLit = 0;

  /// The attacks a burning hearth turned away, as many as were to be
  /// expected, as [turnedAway] counts a fence's.
  var turnedByFire = 0.0;
}

/// The big animals in one step of a tribe: who the hunters go at, where
/// people keep off an animal they know too dangerous, and how a hunt of
/// big game and a fight with a hunter end. Draws on [random] only, the
/// people's.
///
/// The animals near the people are read off nature once, when the step's
/// hunting is made ([Hunting.new]): those of a kind that may hurt people
/// or that people hunt together, round the camp and every person. Every
/// question of the step goes to them.
final class Hunting {
  Hunting({
    required this.tribe,
    required this.map,
    required this.nature,
    required this.fog,
    required this.random,
    required this.year,
    required this.wary,
    required this.tally,
    this.drink,
    this.sheltered = _nowhere,
  }) {
    _readNear();
  }

  final Tribe tribe;
  final PeopleMap map;
  final Nature nature;
  final Fog? fog;
  final WorldRandom random;

  /// The year of the world, for what is learnt.
  final int year;

  /// The pieces of land ([NatureMap.piecesFor] 0) on which each kind fears
  /// people: the people's, kept for the world.
  final Map<Species, Set<int>> wary;

  final HuntTally tally;

  /// The kind of the last animal that killed one of the tribe within
  /// [People.fenceReach] cells of its camp along each axis ([fight]) since
  /// this hunting was made; null where none did.
  Species? lost;

  /// Where people drink: none who must go to drink ([DrinkMap.thirsty]) is
  /// called to a hunt.
  final DrinkMap? drink;

  /// Whether a fence shelters the cell: no hunter goes at a person on it
  /// ([step]).
  final bool Function(int cell) sheltered;

  static bool _nowhere(int cell) => false;

  /// How near a hunter must be to go at a person, in cells; one that
  /// defends itself, nearer.
  static const attackReach = 1.3, defendReach = 1.2;

  /// How often a hunter near a person it may take goes at them, a second:
  /// the crocodile at the water, the lion, one that takes the lone, and
  /// one that defends itself. A hungry lion, and a hungry one that takes
  /// the lone, twice as often.
  static const _crocodileRate = 0.8,
      _lionRate = 0.4,
      _ableRate = 0.3,
      _defendRate = 1.5;

  /// How near another person makes one not alone, and who stands in a
  /// fight, in cells.
  static const together = 2.0;

  /// How much a person counts in a fight against an animal's danger.
  static const _fighter = 1.0;

  /// How many a grown person of a tribe that knaps stone ([Tribe.knowsStone])
  /// counts for against an animal's danger: in a hunt, in a fight and in
  /// keeping off it ([Tribe.strengthAt]).
  static const stoneStrength = 2.0;

  /// How many times the meat of big game ([meatOf]) feeds a tribe that
  /// knaps stone, cutting it up with stone. Small game is caught by hand.
  static const stoneMeat = 1.5;

  /// How many times more a big beast feeds, cooked at a burning hearth
  /// ([Tribe.lit]), than raw.
  static const cookedMeat = 1.25;

  /// How near an animal people know too dangerous a goal of theirs may be,
  /// in cells along each axis.
  static const keepOff = 3.0;

  /// How near the hunters must come to big game to strike, and who of them
  /// stands in the strike, in cells along each axis.
  static const _strike = 1.0, _inStrike = 2.0;

  /// How near the one who sets out the others must be to go too, in cells
  /// along each axis: no farther than people go for food.
  static const _call = Feeding.reach * 1.0;

  /// The hunger past which a hunter gives the hunt up, in seconds: hungry
  /// ([Feeding.hungry]) and as long again as the way out to the farthest
  /// game ([Feeding.reach]). A party that waits on one who cannot come up,
  /// or chases a beast it never catches, does not starve at it.
  static const giveUp = Feeding.desperate;

  /// How many hunters of a kind, the one hunted among them, must stand
  /// near the camp for a party to go after one for the thrill.
  static const thrillKin = 3;

  /// How many parties the tribe has out after big game at most, each after
  /// its own animal.
  static const parties = 2;

  /// How far round the camp, and round each person, the animals of the
  /// step are read, in cells along each axis.
  static const _roundCamp = 2 * Feeding.reach + 2, _roundPerson = 4;

  /// The share of hunters a beast that fights back kills rather than hurts;
  /// how long it hurts one, at least and at most, in seconds.
  static const _huntDeath = 0.3;
  static const _hurtFrom = 2.0, _hurtTo = 4.0;

  /// How long a hunter beaten off runs scared, in seconds.
  static const _scared = 2.0;

  /// How much skill a kind's hunt gains with each animal taken.
  static const skillGain = 0.1;

  /// Whether [s] is big game: an animal people hunt together, a grazer of
  /// more meat than small game or a hunter that may hurt them.
  static bool bigGame(Species s) =>
      s.hunter ? threatOf(s) != Threat.harmless : s.meat >= 2;

  /// The helpings of meat ([Species.meat]) an animal of [s] gives people:
  /// a hunter, which nature gives none, two.
  static double meatOf(Species s) => s.meat > 0 ? s.meat : 2;

  /// The animals near the people, of the kinds this hunting is about, in
  /// the order of [Wildlife.all]; and those of them taken this step.
  final _near = <Creature>[];
  final _taken = <Creature>{};

  /// The hunters of [_near] people know are too dangerous to go near
  /// alone, those that fear them too: people know the kind, not the
  /// animal's fear. A grazer that fought back is dangerous only to those
  /// who hunt it: people gather by it as before.
  final _dangers = <Creature>[];

  void _readNear() {
    final size = map.size;
    final camp = tribe.camp;
    var x0 = camp % size - _roundCamp, x1 = camp % size + _roundCamp;
    var y0 = camp ~/ size - _roundCamp, y1 = camp ~/ size + _roundCamp;
    for (final p in tribe.people) {
      x0 = math.min(x0, p.x.floor() - _roundPerson);
      x1 = math.max(x1, p.x.floor() + _roundPerson);
      y0 = math.min(y0, p.y.floor() - _roundPerson);
      y1 = math.max(y1, p.y.floor() + _roundPerson);
    }
    // Off the cells x0 to x1 and y0 to y1: the cheapest asked first.
    final left = x0.toDouble(), right = x1 + 1.0;
    final top = y0.toDouble(), bottom = y1 + 1.0;
    for (final a in nature.wildlife.all) {
      if (a.x < left || a.x >= right || a.y < top || a.y >= bottom) continue;
      if (a.hidden || a.leaving || !bigGame(a.species)) continue;
      _near.add(a);
      final s = a.species;
      if (s.hunter &&
          tribe.knowledge.knows(Knowing.dangerous, species: s) &&
          _fighter * tribe.strengthAt(s) < dangerOf(s)) {
        _dangers.add(a);
      }
    }
  }

  /// The cell at [x], [y]: of an animal off the map, as one at its edge
  /// may stand a little, the cell of the edge nearest, as nature reads it.
  int _cellOf(double x, double y) => cellAt(x, y, map.size);

  /// Whether people keep off cell [i]: within [keepOff] cells of an animal
  /// they know is too dangerous for one alone.
  bool shuns(int i) {
    if (_dangers.isEmpty) return false;
    final size = map.size;
    final x = i % size + 0.5, y = i ~/ size + 0.5;
    for (final a in _dangers) {
      if (_taken.contains(a)) continue;
      if ((a.x - x).abs() <= keepOff && (a.y - y).abs() <= keepOff) {
        return true;
      }
    }
    return false;
  }

  /// Those going out to gather or scout whose goal people now keep off
  /// ([shuns]), the animal having come near it, turn home; but one hungry
  /// past [Feeding.desperate], who goes for food there rather than starve.
  void keepAway(Feeding f) {
    if (_dangers.isEmpty) return;
    for (final p in tribe.people) {
      if (p.task != Task.gather && p.task != Task.scout) continue;
      if (p.rest > 0 || p.sick > 0) continue;
      if (p.task == Task.gather && p.hunger > Feeding.desperate) continue;
      final goal = _cellOf(p.tx, p.ty);
      if (goal == tribe.camp || !shuns(goal)) continue;
      f.home(p);
    }
  }

  /// How many of [s] not taken stand on the camp's [piece] within twice
  /// [Feeding.reach] steps of it, by [ways].
  int _kin(Species s, List<int> ways, int piece) {
    var n = 0;
    for (final a in _near) {
      if (a.species != s || _taken.contains(a)) continue;
      final i = _cellOf(a.x, a.y);
      if (!map.walk[i] || map.pieces.id[i] != piece) continue;
      if (ways[i] <= 2 * Feeding.reach) n++;
    }
    return n;
  }

  /// The big game the tribe's parties are out after, by [Creature.id]: no
  /// more than [parties] at a time.
  Set<int> get _out => {
    for (final q in tribe.people)
      if (q.task == Task.hunt && q.prey != null)
        if (nature.wildlife.byId(q.prey!) case final a?)
          if (!Feeding.smallGame(a.species)) a.id,
  };

  /// Sends [p], hungry, with the grown people near them ([_call]) at the
  /// camp, on the way to it or gathering (called off it) after big game
  /// near it, if the tribe has fewer than [parties] out already: the
  /// animal no party is out after whose meat, shared by the party, is
  /// worth most for the way to it, more than [worth], the worth of the
  /// food [p] would go for otherwise. The party is as many as need be to
  /// take it at two to one, two at least; the tribe tries a kind only when
  /// as many as it has to send, times its strength ([Tribe.strengthAt]),
  /// are no less than the kind's danger. The animal is one people walk to,
  /// on the camp's piece, seen, and no more than [Feeding.reach] steps from
  /// the camp. None hungry past [giveUp] goes, who would give the hunt up
  /// at once. Whether they went.
  ///
  /// [craving]: [p], sated, wants meat ([Feeding.meatWant]) rather than
  /// food. Any big game is worth going for, only the sated go along, and a
  /// hunter goes ahead of any grazer, for the thrill, but only of a kind of
  /// which no fewer than [thrillKin] stand near the camp ([_kin]): the
  /// thrill does not hunt a kind out.
  ///
  /// A thirsty caller is guarded at the call sites.
  bool setOut(Person p, double worth, {bool craving = false}) {
    if (p.child || p.hunger > giveUp) return false;
    final out = _out;
    if (out.length >= parties) return false;
    // For want of meat only the sated go along.
    final hungerMost = craving ? Feeding.hungry : giveUp;
    final drink = this.drink;
    final campWays = map.waysTo(tribe.camp);
    final free = [
      p,
      for (final q in tribe.people)
        if (!identical(q, p) &&
            !q.child &&
            _within(q, p.x, p.y, _call) &&
            (q.task == Task.rest ||
                q.task == Task.home ||
                q.task == Task.gather) &&
            q.sick <= 0 &&
            q.hurt <= 0 &&
            q.hunger <= hungerMost &&
            (drink == null ||
                !drink.thirsty(
                  q,
                  tribe.drinksAtCamp(drink.drinks) ? campWays : null,
                  vessels: tribe.knowsVessels,
                )))
          q,
    ];
    if (free.length < 2) return false;
    final piece = map.pieces.id[tribe.camp];
    final seen = fog;
    Creature? best;
    var most = craving ? 0.0 : worth, thrilled = false;
    var party = 0;
    for (final a in _near) {
      if (_taken.contains(a) || out.contains(a.id)) continue;
      final i = _cellOf(a.x, a.y);
      if (!map.walk[i] || map.pieces.id[i] != piece) continue;
      if (campWays[i] > Feeding.reach) continue;
      if (seen != null && !seen.isSeen(i)) continue;
      final s = a.species;
      final strength = tribe.strengthAt(s), danger = dangerOf(s);
      final k = math.min(
        free.length,
        math.max(2, (2 * danger / strength).ceil()),
      );
      if (k * strength < danger) continue;
      // For want of meat a hunter is the thrill's, and the thrill spares a
      // kind of which fewer than [thrillKin] stand near the camp.
      final thrill = craving && s.hunter;
      if (thrill && _kin(s, campWays, piece) < thrillKin) continue;
      // The party weighs the meat as its own: what each of [k] would eat.
      final v = meatOf(s) * Nature.secondsPerYear / k / (1 + campWays[i]);
      if (thrill != thrilled ? thrill : v > most) {
        most = v;
        thrilled = thrill;
        best = a;
        party = k;
      }
    }
    if (best == null) return false;
    for (final q in free.take(party)) {
      // Out for a hunt, the water turned to on the way is forgotten.
      q
        ..lastWater = -1
        ..task = Task.hunt
        ..prey = best.id
        ..tx = best.x
        ..ty = best.y
        ..rest = 0;
    }
    tally.tried[best.species] = (tally.tried[best.species] ?? 0) + 1;
    return true;
  }

  /// The end of the walk of the step: a hunter hungry past [giveUp] gives
  /// the hunt up, and the party with too few left for its animal all give
  /// it up; the party that came near its animal strikes ([_hunt]) when all
  /// of it it needs ([_need]) came up; then the hunters near people go at them
  /// by their kind ([Threat]), but a kind that fears people on its land
  /// ([wary]).
  ///
  /// One that takes people preys on them: a crocodile on a person at the
  /// water, a lion on anyone. One that takes the lone goes at a person with
  /// no other within [together] cells, or at a child. One that defends
  /// itself goes at one nearer than [defendReach]. Each goes at one person
  /// at most a step, at the odds of its kind ([fight]); none at a person on
  /// a cell a fence shelters ([sheltered]), nor by the camp while the
  /// tribe's hearth burns (`Tribe.lit`, [atHearth]).
  void step(Feeding f, double dt) {
    final parties = <int, List<Person>>{};
    for (final q in tribe.people) {
      if (q.task != Task.hunt || f.isDead(q)) continue;
      final id = q.prey;
      if (id == null) continue;
      (parties[id] ??= []).add(q);
    }
    for (final MapEntry(key: id, value: party) in parties.entries) {
      final a = nature.wildlife.byId(id);
      if (a == null || a.hidden || Feeding.smallGame(a.species)) continue;
      for (final q in party) {
        if (q.hunger > giveUp) _leave(f, q);
      }
      final able = [
        for (final q in party)
          if (q.task == Task.hunt && q.sick <= 0 && q.hurt <= 0) q,
      ];
      final need = _need(a.species);
      if (able.length < need) {
        // Too few are left for it: the rest give it up too.
        for (final q in party) {
          if (q.task == Task.hunt) _leave(f, q);
        }
        continue;
      }
      if (able.any((q) => _within(q, a.x, a.y, _strike)) &&
          able.where((q) => _within(q, a.x, a.y, _inStrike)).length >= need) {
        _hunt(f, party, a);
      }
    }
    for (final a in _near) {
      if (_taken.contains(a) || !a.species.hunter) continue;
      final t = threatOf(a.species);
      if (t == Threat.harmless || fears(a)) continue;
      final hungry = a.hunger > hunterHungry;
      if (!hungry && goesHungryOnly(a.species)) continue;
      final rate = switch (t) {
        Threat.preysOnPeople when a.species.ambush => _crocodileRate,
        Threat.preysOnPeople => _lionRate * (hungry ? 2 : 1),
        Threat.whenAble => _ableRate * (hungry ? 2 : 1),
        _ => _defendRate,
      };
      for (final q in tribe.people) {
        if (f.isDead(q)) continue;
        final d = _apart(q.x, q.y, a);
        if (t == Threat.defends ? d >= defendReach : d > attackReach) {
          continue;
        }
        final cell = _cellOf(q.x, q.y);
        if (a.species.ambush && map.nature.waterSteps[cell] > 1) continue;
        if (t == Threat.whenAble && !q.child && !_alone(f, q)) continue;
        if (sheltered(cell)) {
          tally.turnedAway += rate * dt;
          continue;
        }
        // Driven off by the fire, not taught: no [wary] is set.
        if (tribe.lit && atHearth(q.x, q.y)) {
          tally.turnedByFire += rate * dt;
          continue;
        }
        if (random.next() >= rate * dt) continue;
        fight(f, q, a);
        break;
      }
    }
  }

  /// Whether ([x], [y]) is on the camp of the tribe or a cell beside it:
  /// at most [People.fireReach] cells off along each axis.
  bool atHearth(double x, double y) {
    final size = map.size, camp = tribe.camp;
    return (x.floor() - camp % size).abs() <= People.fireReach &&
        (y.floor() - camp ~/ size).abs() <= People.fireReach;
  }

  /// Whether [a] fears people where it stands: its kind learnt it on its
  /// piece of land.
  bool fears(Creature a) {
    final pieces = wary[a.species];
    if (pieces == null) return false;
    return pieces.contains(map.nature.piecesFor(0).id[_cellOf(a.x, a.y)]);
  }

  /// Whether no other living person stands within [together] cells of [q].
  bool _alone(Feeding f, Person q) {
    for (final o in tribe.people) {
      if (identical(o, q) || f.isDead(o)) continue;
      if (math.sqrt(_sq(o.x - q.x) + _sq(o.y - q.y)) <= together) {
        return false;
      }
    }
    return true;
  }

  /// [a] goes at [q]: the people within [together] cells of [a], each
  /// counting one and, where the tribe knaps stone, a grown one
  /// [stoneStrength], against its danger ([dangerOf]); they beat it off at
  /// the odds of them to them and it. Beaten off, it runs scared and its
  /// kind fears people on its piece of land for good ([wary]); [q] goes
  /// home and, with all who saw it, knows the kind dangerous. Not beaten
  /// off, [q] dies and [a] is fed; those who saw it know the kind
  /// dangerous, the first of them by id telling it as theirs. [beaten]
  /// decides it for tests.
  void fight(Feeding f, Person q, Creature a, {bool? beaten}) {
    tally.attacks++;
    final s = a.species;
    final grown = _fighter * (tribe.knowsStone ? stoneStrength : 1);
    var people = 0.0;
    for (final o in tribe.people) {
      if (!f.isDead(o) && _apart(o.x, o.y, a) <= together) {
        people += o.child ? _fighter : grown;
      }
    }
    final odds = people / (people + dangerOf(s));
    if (beaten ?? random.next() < odds) {
      tally.beatenOff++;
      a
        ..scared = _scared
        ..hunting = false
        ..tx = a.x
        ..ty = a.y
        // It chooses anew on nature's next step, keeping off people.
        ..rest = 0.01;
      final piece = map.nature.piecesFor(0).id[_cellOf(a.x, a.y)];
      if (piece >= 0) (wary[s] ??= {}).add(piece);
      _witness(f, q, s, by: q);
      if (q.task != Task.hunt) f.home(q);
      return;
    }
    f.die(q);
    tally.killed[s] = (tally.killed[s] ?? 0) + 1;
    if (sheltered(_cellOf(q.x, q.y))) tally.killedInside++;
    if (atHearth(q.x, q.y)) {
      tally.killedAtCamp++;
      if (tribe.lit) tally.killedAtLit++;
    }
    final size = map.size, camp = tribe.camp;
    if ((q.x.floor() - camp % size).abs() <= People.fenceReach &&
        (q.y.floor() - camp ~/ size).abs() <= People.fenceReach) {
      lost = s;
    }
    a.hunger = 0;
    _witness(f, q, s);
  }

  /// Those living who saw what happened to [q], and [q] if alive, learn
  /// that [s] is dangerous, as told first by [by] or by the first of them
  /// by id; none saw it, none learns it.
  void _witness(Feeding f, Person q, Species s, {Person? by}) {
    final saw = [
      for (final o in tribe.people)
        if (!f.isDead(o) && (identical(o, q) || f.sees(o, q))) o,
    ];
    final first = by ?? (saw.isEmpty ? null : saw.first);
    if (first == null) return;
    final k = Known(
      Knowing.dangerous,
      species: s,
      year: year,
      by: first.name,
      she: first.female,
    );
    for (final o in saw) {
      f.tell(o, k);
    }
  }

  /// The [party] near [a] strikes: those of it still on the hunt, well and
  /// standing within [_inStrike] cells, take it at the odds of their number
  /// times the tribe's strength ([Tribe.strengthAt]) to its danger,
  /// `n / (n + 1)` of that. Taken, it is gone from nature, the land round
  /// it is hunted, its meat is shared by the tribe, half as much again
  /// where it knaps stone ([stoneMeat]), the skill grows by [skillGain], a
  /// hunter's kind fears people on its land, and the hunters know they can
  /// hunt it, the first of them leading. Not taken, a beast that fights
  /// back ([threatOf] not harmless) kills one of them at [_huntDeath] or
  /// hurts them a while, and they know it dangerous. Either way they go
  /// home.
  void _hunt(Feeding f, List<Person> party, Creature a) {
    final s = a.species;
    final strike = [
      for (final q in party)
        if (q.task == Task.hunt &&
            q.sick <= 0 &&
            q.hurt <= 0 &&
            _within(q, a.x, a.y, _inStrike))
          q,
    ];
    final skill = tribe.skillAt(s);
    final ratio = strike.length * tribe.strengthAt(s) / dangerOf(s);
    if (strike.isNotEmpty && random.next() < ratio / (1 + ratio)) {
      final at = _cellOf(a.x, a.y);
      nature.wildlife.remove({a});
      nature.pasture.markHunted(at);
      NatureTally.count(nature.tally.byPeople, s);
      _taken.add(a);
      if (s.hunter) {
        final piece = map.nature.piecesFor(0).id[at];
        if (piece >= 0) (wary[s] ??= {}).add(piece);
      }
      final living = [
        for (final q in tribe.people)
          if (!f.isDead(q)) q,
      ];
      final share =
          meatOf(s) *
          (tribe.knowsStone ? stoneMeat : 1) *
          (tribe.lit ? cookedMeat : 1) *
          Nature.secondsPerYear /
          living.length;
      for (final q in living) {
        final fed = math.min(q.hunger, share);
        q.hunger -= fed;
        q.meatless = 0;
        f.tally.eaten[Food.game] = (f.tally.eaten[Food.game] ?? 0) + fed;
      }
      if (tribe.knowsStone && !tribe.knowsVessels) {
        tribe.gutted++;
      }
      tribe.hides++;
      tribe.taken++;
      tribe.skill[s] = skill + skillGain;
      tally.won[s] = (tally.won[s] ?? 0) + 1;
      final lead = strike.first;
      final k = Known(
        Knowing.canHunt,
        species: s,
        year: year,
        by: lead.name,
        she: lead.female,
        others: strike.length - 1,
      );
      for (final q in strike) {
        f.tell(q, k);
      }
    } else if (threatOf(s) != Threat.harmless && strike.isNotEmpty) {
      final victim = strike[random.nextInt(strike.length)];
      if (random.next() < _huntDeath) {
        f.die(victim);
        tally.diedHunting++;
        _witness(f, victim, s);
      } else {
        victim.hurt = _hurtFrom + random.next() * (_hurtTo - _hurtFrom);
        tally.hurt++;
        _witness(f, victim, s, by: victim);
      }
    }
    for (final q in party) {
      q.prey = null;
      if (!f.isDead(q)) f.home(q);
    }
  }

  /// Whether [p] is within [d] of ([x], [y]) along each axis.
  static bool _within(Person p, double x, double y, double d) =>
      (p.x - x).abs() <= d && (p.y - y).abs() <= d;

  /// How many hunters an animal of [s] takes: as many as, times the
  /// tribe's strength ([Tribe.strengthAt]), are no less than its danger,
  /// two at least.
  int _need(Species s) =>
      math.max(2, (dangerOf(s) / tribe.strengthAt(s) - 1e-9).ceil());

  /// [q] gives the hunt up and goes home, to look for food on the way.
  static void _leave(Feeding f, Person q) {
    q.prey = null;
    f.home(q);
  }

  static double _apart(double x, double y, Creature a) =>
      math.sqrt(_sq(x - a.x) + _sq(y - a.y));

  static double _sq(double v) => v * v;
}
