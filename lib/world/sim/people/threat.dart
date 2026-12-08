import '../nature/nature.dart';
import '../nature/species.dart';

/// How a kind of animal is with people, after the design's table of
/// predators and people (`docs/records/2026-11-03-predators-and-people-report.md`).
/// Written by case name.
enum Threat {
  /// Hunts people as it hunts its prey: the crocodile at the water, the
  /// lion when hungry ([goesHungryOnly]).
  preysOnPeople,

  /// Takes a person alone or a child, more often when hungry; the wolf and
  /// the polar bear only when hungry ([goesHungryOnly]).
  whenAble,

  /// Strikes one who comes too near, or who hunts it.
  defends,

  /// Does people no harm.
  harmless,
}

/// The kinds of grazers that fight back when hunted: the design's aurochs,
/// bison, boar, moose and buffalo, and the like of them, the elephant, the
/// rhinoceros and the hippopotamus most of all.
const _fightBack = {
  Species.boar,
  Species.bison,
  Species.aurochs,
  Species.moose,
  Species.muskOx,
  Species.yak,
  Species.buffalo,
  Species.walrus,
  Species.elephant,
  Species.rhinoceros,
  Species.hippopotamus,
};

/// How the kind [s] is with people: the design's table for the hunters,
/// [Threat.defends] for the big grazers that fight back when hunted,
/// [Threat.harmless] for the rest.
Threat threatOf(Species s) => switch (s) {
  Species.crocodile || Species.lion => Threat.preysOnPeople,
  Species.hyena ||
  Species.leopard ||
  Species.polarBear ||
  Species.tiger ||
  Species.wolf ||
  Species.monitorLizard => Threat.whenAble,
  Species.brownBear || Species.slothBear => Threat.defends,
  _ when _fightBack.contains(s) => Threat.defends,
  _ => Threat.harmless,
};

/// How dangerous an animal of kind [s] is to people: what a fight with it
/// and a hunt of it are weighed against, a grown person counting 1.
///
/// A grazer's danger grows with its meat ([Species.meat]), the more for
/// one that fights back; a hunter has no meat to tell its size by, and its
/// danger grows with its length ([SpeciesLook.len]) from a floor of its
/// [Threat]. So a harmless hunter is less than small game, small game than
/// a deer, a deer than a boar, a boar than a bear and a bear than a lion.
double dangerOf(Species s) {
  final t = threatOf(s);
  if (s.hunter) {
    return switch (t) {
      Threat.harmless => 0.5,
      Threat.whenAble => 1 + 0.5 * s.look.len,
      Threat.defends => 1.5 + 0.5 * s.look.len,
      Threat.preysOnPeople => 2.5 + 0.5 * s.look.len,
    };
  }
  return t == Threat.defends ? 1.5 + 0.3 * s.meat : 0.5 + 0.25 * s.meat;
}

/// Whether a hunter of kind [s] goes at people only past [hunterHungry],
/// as the design's table has it: the wolf and the polar bear hungry, and
/// the lion where there is little other prey. A lion's hunger stands for
/// that: it grows hungry where it catches little.
bool goesHungryOnly(Species s) =>
    s == Species.wolf || s == Species.polarBear || s == Species.lion;

/// Seconds of hunger past which a hunter is hungry and hunts: the one of
/// nature's moves, about a catch a year.
const hunterHungry = Nature.secondsPerYear * 1.0;
