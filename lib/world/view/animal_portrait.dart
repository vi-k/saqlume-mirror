import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../sim/nature/species.dart';
import 'animal_scale.dart';
import 'animal_signs.dart';

/// A map animal on the population panel's grass tile.
class AnimalPortrait extends CustomPainter {
  const AnimalPortrait(this.species, this.brightness);

  final Species species;
  final Brightness brightness;

  // Neutral adults facing direction 0, including the models' isometric shear.
  // Keep these close to the visible silhouette: antlers and tails count too.
  static final _bounds = <Species, Rect>{
    Species.tiger: const Rect.fromLTRB(-12.25, -9.375, 8.5, 1),
    Species.lion: const Rect.fromLTRB(-12.5, -9.75, 8.5, 1),
    Species.leopard: const Rect.fromLTRB(-12.25, -9.375, 8.5, 1),
    Species.snowLeopard: const Rect.fromLTRB(-12.75, -9.375, 8.5, 1),
    Species.polarBear: const Rect.fromLTRB(-6.625, -9.125, 10.125, 1),
    Species.arcticFox: const Rect.fromLTRB(-8.625, -7, 6.875, .75),
    Species.wolverine: const Rect.fromLTRB(-6.5, -6.875, 6.5, .75),
    Species.mountainHare: const Rect.fromLTRB(-4.625, -11.125, 4.625, .625),
    Species.redDeer: const Rect.fromLTRB(-6, -17.125, 7, .875),
    Species.boar: const Rect.fromLTRB(-6.125, -7.25, 7, .875),
    Species.wildHorse: const Rect.fromLTRB(-6.5, -13.75, 7, .875),
    Species.brownHare: const Rect.fromLTRB(-3.75, -8.375, 3.5, .5),
    Species.squirrel: const Rect.fromLTRB(-5.875, -9.625, 3.5, .5),
    Species.wolf: const Rect.fromLTRB(-6.25, -8.25, 7, .75),
    Species.fox: const Rect.fromLTRB(-8, -8.25, 7, .75),
    Species.roeDeer: const Rect.fromLTRB(-4.125, -13.875, 6.125, .875),
    Species.beaver: const Rect.fromLTRB(-8.125, -5.75, 4.5, .75),
    Species.brownBear: const Rect.fromLTRB(-5.75, -8.875, 6.75, 1),
    Species.bison: const Rect.fromLTRB(-6.5, -11.25, 7.125, 1),
    Species.moose: const Rect.fromLTRB(-4.9375, -18.6875, 9.125, .875),
    Species.aurochs: const Rect.fromLTRB(-6.5, -13.4375, 9.0625, 1),
    Species.reindeer: const Rect.fromLTRB(-4.9375, -16.6875, 7.6875, .875),
    Species.muskOx: const Rect.fromLTRB(-8.8125, -10.4375, 9.5625, 1.4375),
    Species.saiga: const Rect.fromLTRB(-6.8125, -12.5625, 7.875, 1.0),
    Species.camel: const Rect.fromLTRB(-9.3125, -15.6875, 12.0, 1.5625),
    Species.gazelle: const Rect.fromLTRB(-6.8125, -12.3125, 7.0625, 1.0),
    Species.wildAss: const Rect.fromLTRB(-7.0625, -13.3125, 8.0, 1.0),
    Species.ibex: const Rect.fromLTRB(-6.8125, -14.625, 7.0625, 1.0),
    Species.mouflon: const Rect.fromLTRB(-6.8125, -11.1875, 7.0625, 1.0),
    Species.tolaiHare: const Rect.fromLTRB(-4.25, -8.1875, 4.0625, 0.25),
    Species.rabbit: const Rect.fromLTRB(-3.3125, -6.125, 3.125, 0.0),
    Species.marmot: const Rect.fromLTRB(-4.6875, -5.5625, 3.5, 0.375),
    Species.seal: const Rect.fromLTRB(-8.4375, -6.375, 7.1875, 1.75),
    Species.corsac: const Rect.fromLTRB(-6.9375, -7.1875, 6.125, 0.125),
    Species.fennec: const Rect.fromLTRB(-6.125, -7.3125, 5.375, 0.0),
    Species.jackal: const Rect.fromLTRB(-8.625, -8.375, 7.5625, 0.4375),
    Species.cheetah: const Rect.fromLTRB(-12.625, -10.9375, 8.8125, 1.0625),
    Species.hyena: const Rect.fromLTRB(-7.6875, -9.9375, 8.8125, 0.75),
    Species.lynx: const Rect.fromLTRB(-8.125, -10.75, 8.5625, 1.0),
    Species.sambar: const Rect.fromLTRB(-6.8125, -14.9375, 7.0625, 1.0),
    Species.tapir: const Rect.fromLTRB(-5.75, -9.0625, 7.0625, 0.875),
    Species.monkey: const Rect.fromLTRB(-8.5625, -9.3125, 4.5, 0.6875),
    Species.elephant: const Rect.fromLTRB(-8.375, -13.5, 11.3125, 1.5625),
    Species.rhinoceros: const Rect.fromLTRB(-8.1875, -10.1875, 11.0, 1.3125),
    Species.argali: const Rect.fromLTRB(-6.8125, -11.8125, 7.0625, 1.0),
    Species.yak: const Rect.fromLTRB(-9.25, -10.4375, 9.5625, 1.4375),
    Species.otter: const Rect.fromLTRB(-10.0, -5.5, 7.125, 0.875),
    Species.walrus: const Rect.fromLTRB(-9.8125, -7.75, 7.4375, 1.3125),
    Species.antelope: const Rect.fromLTRB(-6.8125, -13.875, 7.0625, 1.0),
    Species.zebra: const Rect.fromLTRB(-7.0625, -11.625, 8.0, 1.0),
    Species.buffalo: const Rect.fromLTRB(-9.0625, -10.4375, 9.75, 1.4375),
    Species.warthog: const Rect.fromLTRB(-6.0, -11.3125, 7.9375, 0.8125),
    Species.giraffe: const Rect.fromLTRB(-7.9375, -20.6875, 8.875, 1.125),
    Species.capeHare: const Rect.fromLTRB(-4.25, -8.6875, 4.0625, 0.25),
    Species.hippopotamus: const Rect.fromLTRB(-8.625, -9.9375, 10.9375, 1.3125),
    Species.fallowDeer: const Rect.fromLTRB(-6.8125, -15.3125, 7.0625, 1.0),
    Species.sable: const Rect.fromLTRB(-6.0, -4.8125, 4.5625, 0.375),
    Species.slothBear: const Rect.fromLTRB(-7.375, -10.5, 9.875, 1.1875),
    Species.crocodile: const Rect.fromLTRB(-12.0, -4.8125, 10.625, 1.8125),
    Species.monitorLizard: const Rect.fromLTRB(-9.5, -4.8125, 6.625, 1.4375),
  };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 1, size.width, size.height - 2),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xffcdd9b0),
    );
    final bounds = _bounds.putIfAbsent(species, () => _sketchBounds(species));
    final scale = math.min(
      (size.width - 4) / bounds.width,
      (size.height - 6) / bounds.height,
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    final modelScale = animalModelScale(species);
    canvas.scale(scale / modelScale);
    canvas.translate(
      -bounds.center.dx * modelScale,
      -bounds.center.dy * modelScale,
    );
    AnimalSigns.paint(canvas, species, 0, 0, 0, brightness, age: 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(AnimalPortrait oldDelegate) =>
      species != oldDelegate.species || brightness != oldDelegate.brightness;
}

/// Extents of the sketch's neutral adult: body, feet, head, tail and horns.
Rect _sketchBounds(Species species) {
  final look = species.look;
  const k = AnimalSigns.scale;
  const ux = .894, uy = .447, vx = -.894, vy = .447;
  final bx = ux * look.len * k * .4;
  final by = uy * look.len * k * .4;
  final h = look.h * k;
  final bodyY = -look.leg * k - h * .4;
  var bounds = Rect.fromLTRB(-bx, bodyY - by, bx, bodyY + by).inflate(h / 2);
  void line(double x1, double y1, double x2, double y2, double width) {
    bounds = bounds.expandToInclude(
      Rect.fromPoints(Offset(x1, y1), Offset(x2, y2)).inflate(width / 2),
    );
  }

  for (final end in const [-.75, .75]) {
    for (final side in const [-1, 1]) {
      final x = bx * end + vx * .45 * k * side;
      final y = by * end + vy * .45 * k * side;
      line(x, bodyY + y, x, y, .6 * k);
    }
  }
  if (look.tail) {
    line(
      -bx * 1.5,
      bodyY - by * 1.5,
      -bx * 1.5 - ux * 1.6 * k,
      bodyY - by * 1.5 - uy * 1.6 * k + h * .6,
      .9 * k,
    );
  }
  final hx = bx * 1.45;
  final hy = bodyY + by * 1.45 - h * .4;
  final hr = math.max(.7 * k, h * .38);
  bounds = bounds.expandToInclude(
    Rect.fromCircle(center: Offset(hx, hy), radius: hr),
  );
  for (final side in const [-1, 1]) {
    if (look.antler) {
      line(
        hx + side * vx * .4 * k,
        hy - .5 * k,
        hx + side * vx * 1.3 * k - ux * .5 * k,
        hy - (side == -1 ? 2.6 : 2.4) * k,
        .6 * k,
      );
    } else if (look.horns) {
      line(
        hx + side * vx * .7 * k,
        hy - .4 * k,
        hx + side * vx * 1.4 * k,
        hy - 1.6 * k,
        .6 * k,
      );
    }
  }
  return bounds;
}
