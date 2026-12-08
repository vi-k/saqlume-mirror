import '../sim/nature/species.dart';

/// Visible gait families; the contact pattern also distinguishes gallop leads.
enum GaitKind { walk, trot, pace, bound, gallop }

/// Contact schedules in fractions of one complete stride.
enum GaitPattern {
  walk,
  runningWalk,
  diagonalWalk,
  trot,
  hippoTrot,
  pace,
  bound,
  hop,
  transverse,
  rotary,
  groundedRotary;

  GaitKind get kind => switch (this) {
    walk || runningWalk || diagonalWalk || hop => GaitKind.walk,
    trot || hippoTrot => GaitKind.trot,
    pace => GaitKind.pace,
    bound => GaitKind.bound,
    transverse || rotary || groundedRotary => GaitKind.gallop,
  };

  double support(bool fore) => switch (this) {
    walk || diagonalWalk => .72,
    runningWalk => .48,
    trot || pace => .48,
    hippoTrot => .425,
    bound => fore ? .24 : .3,
    hop => fore ? .18 : .32,
    transverse || rotary => .32,
    groundedRotary => .4,
  };

  double delay(Species species, bool fore, bool far) => switch (this) {
    diagonalWalk || trot || hippoTrot => fore == far ? 0 : .5,
    pace => far ? .5 : 0,
    bound => fore ? .48 + (far ? .08 : 0) : 0,
    // Keep the existing hare body cycle aligned with its contacts.
    hop => fore ? .52 : .86,
    transverse => (fore ? .36 : 0) + (far ? .12 : 0),
    rotary => (fore ? .48 : 0) + ((fore != far) ? .12 : 0),
    groundedRotary => (fore ? .5 : 0) + ((fore != far) ? .22 : 0),
    walk || runningWalk =>
      (far ? .5 : 0) +
          (fore
              ? switch (species) {
                  Species.monkey => .75,
                  Species.camel || Species.giraffe || Species.hyena => .12,
                  _ => .25,
                }
              : 0),
  };
}

/// Observed gallop families (Biancardi & Minetti, 2012), with separate
/// special locomotion. Family extrapolations are listed in
/// docs/records/2026-10-30-species-gaits-report.md.
enum AnimalGaitProfile {
  transverse,
  rotary,
  variable,
  brownBear,
  polarBear,
  slothBear,
  camel,
  giraffe,
  hippo,
  bounder,
  hopper,
  elephant,
  reptile,
  pinniped;

  static AnimalGaitProfile of(Species s) => switch (s) {
    Species.boar ||
    Species.bison ||
    Species.muskOx ||
    Species.wildHorse ||
    Species.wildAss ||
    Species.ibex ||
    Species.mouflon ||
    Species.argali ||
    Species.hyena ||
    Species.arcticFox ||
    Species.rhinoceros ||
    Species.zebra ||
    Species.warthog ||
    Species.marmot ||
    Species.monkey => transverse,
    Species.tapir ||
    Species.redDeer ||
    Species.roeDeer ||
    Species.aurochs ||
    Species.moose ||
    Species.reindeer ||
    Species.saiga ||
    Species.gazelle ||
    Species.wolverine ||
    Species.cheetah ||
    Species.lynx ||
    Species.tiger ||
    Species.sambar ||
    Species.yak ||
    Species.antelope ||
    Species.fallowDeer ||
    Species.leopard ||
    Species.snowLeopard ||
    Species.lion => rotary,
    Species.wolf ||
    Species.fox ||
    Species.corsac ||
    Species.fennec ||
    Species.jackal ||
    Species.buffalo => variable,
    Species.brownBear => brownBear,
    Species.polarBear => polarBear,
    Species.slothBear => slothBear,
    Species.camel => camel,
    Species.giraffe => giraffe,
    Species.hippopotamus => hippo,
    // The beaver too: both forefeet thrust out together, then both
    // hindfeet slid up under the arched back (Grinnell, Dixon & Linsdale,
    // 1937, pp. 645–646).
    Species.otter || Species.sable || Species.beaver => bounder,
    Species.brownHare ||
    Species.mountainHare ||
    Species.tolaiHare ||
    Species.rabbit ||
    Species.squirrel ||
    Species.capeHare => hopper,
    Species.elephant => elephant,
    Species.crocodile || Species.monitorLizard => reptile,
    Species.seal || Species.walrus => pinniped,
  };

  GaitPattern choose(double pace, GaitPattern previous) {
    final walking =
        previous == GaitPattern.walk || previous == GaitPattern.diagonalWalk;
    final running = pace > (walking ? 1.25 : 1.12);
    if (this == hopper) return GaitPattern.hop;
    if (this == reptile) return GaitPattern.diagonalWalk;
    if (this == pinniped) return GaitPattern.walk;
    if (this == hippo) {
      return pace > (previous == GaitPattern.hippoTrot ? 1.65 : 1.85)
          ? GaitPattern.hippoTrot
          : running
          ? GaitPattern.trot
          : GaitPattern.diagonalWalk;
    }
    if (this == giraffe) {
      return running ? GaitPattern.groundedRotary : GaitPattern.walk;
    }
    if (this == elephant) {
      return running ? GaitPattern.runningWalk : GaitPattern.walk;
    }
    if (this == bounder) {
      return running ? GaitPattern.bound : GaitPattern.walk;
    }
    final galloping = previous.kind == GaitKind.gallop;
    if (pace > (galloping ? 1.65 : 1.85)) {
      return switch (this) {
        rotary || slothBear => GaitPattern.rotary,
        variable || brownBear =>
          pace > (previous == GaitPattern.rotary ? 2.0 : 2.1)
              ? GaitPattern.rotary
              : GaitPattern.transverse,
        _ => GaitPattern.transverse,
      };
    }
    if (!running) return GaitPattern.walk;
    return switch (this) {
      brownBear || polarBear || slothBear => GaitPattern.runningWalk,
      camel => GaitPattern.pace,
      _ => GaitPattern.trot,
    };
  }
}
