import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/view/animal_signs.dart';
import 'package:saqlume/world/view/world_painter.dart';

const _page = Size(800, 500);

/// [p]'s world from seed 3, once its life has begun.
World _lived(Preset p) {
  final w = World.create(StartConditions.of(p), 3);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// Where on [_page] the land's own point `(x, y)` of [w] is drawn.
Offset _onPage(World w, double x, double y) {
  final rect = WorldPainter.landRect(
    _page,
    w.land,
    pastEdge: WorldPainter.runsPastPage(w.conditions),
  );
  final s = rect.width / (2 * w.land.ra * 12);
  return Offset(rect.center.dx + x * s, rect.center.dy + (y + 4) * s);
}

/// Where on [_page] the middle of cell [i]'s top is drawn.
Offset _topOf(World w, int i, double height) {
  final n = w.land.size;
  final x = i % n, y = i ~/ n;
  return _onPage(w, (x - y) * 12.0, (x + y - (n - 1)) * 6.0 - height * 4);
}

void main() {
  testWidgets('a point picks the cell drawn there, the front one first', (
    t,
  ) async {
    final w = _lived(Preset.highlands);
    final wildlife = w.nature.wildlife;
    wildlife.remove(HashSet<Creature>.identity()..addAll(wildlife.all));
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(w, Brightness.light);
    final n = w.land.size;
    var same = 0, shown = 0;
    for (var i = 0; i < n * n; i++) {
      final height = picture.recordedHeight(i);
      final at = _topOf(w, i, height);
      if (!w.land.inside[i] || !(Offset.zero & _page).contains(at)) continue;
      shown++;
      final got = WorldPainter.pick(w, picture, _page, at);
      expect(got, isNotNull, reason: 'cell $i');
      expect(got!.animal, isNull);
      final j = got.cell;
      if (j == i) {
        same++;
        continue;
      }
      // Hidden behind a higher cell nearer the front.
      expect(j % n + j ~/ n, greaterThan(i % n + i ~/ n), reason: 'cell $i');
      expect(picture.recordedHeight(j), greaterThan(height));
    }
    expect(shown, greaterThan(1000));
    expect(same / shown, greaterThan(0.8));
  });

  testWidgets('a point on an animal picks it and the cell it stands on', (
    t,
  ) async {
    final w = _lived(Preset.broadleaf);
    // The first animals come down from the air: a year on, they stand.
    for (var i = 0; i < World.ticksPerYear; i++) {
      w.step();
    }
    final wildlife = w.nature.wildlife;
    final a = wildlife.all.firstWhere((a) => !a.hidden && a.fall <= 0);
    wildlife.remove(
      HashSet<Creature>.identity()..addAll(wildlife.all.where((b) => b != a)),
    );
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(w, Brightness.light);
    final n = w.land.size;
    final f = w.stepFraction;
    final x = a.px + (a.x - a.px) * f, y = a.py + (a.y - a.py) * f;
    final cell = y.floor() * n + x.floor();
    final feet = (x + y - n) * 6.0 - shownHeight(w, cell) * 4;
    final look = a.species.look;
    final k = AnimalSigns.scale * (a.age < 1 ? 0.6 : 1.0);
    // In the middle of its body.
    final body = _onPage(w, (x - y) * 12, feet - (look.leg + look.h / 2) * k);
    final got = WorldPainter.pick(w, picture, _page, body);
    expect(got?.animal, same(a));
    expect(got?.cell, cell);

    // Well beside it, only the cell.
    final beside = _onPage(w, (x - y) * 12 + 30, feet);
    expect(WorldPainter.pick(w, picture, _page, beside)?.animal, isNull);
  });

  testWidgets('the new deer head is selectable above its former body box', (
    t,
  ) async {
    final w = _lived(Preset.broadleaf);
    final n = w.land.size;
    final cell = List.generate(
      n * n,
      (i) => i,
    ).firstWhere((i) => w.land.inside[i] && shownHeight(w, i) > 0);
    final x = cell % n + 0.5, y = cell ~/ n + 0.5;
    final a = Creature(
      id: 999,
      species: Species.redDeer,
      x: x,
      y: y,
      home: (cell % n, cell ~/ n),
      age: 3,
    );
    w.nature.wildlife.all
      ..clear()
      ..add(a);
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(w, Brightness.light);
    final feet = (x + y - n) * 6 - shownHeight(w, cell) * 4;
    final head = _onPage(w, (x - y) * 12 + 4, feet - 12);
    expect(WorldPainter.pick(w, picture, _page, head)?.animal, same(a));
  });

  testWidgets('nothing is picked before the picture recorded the world', (
    t,
  ) async {
    final w = _lived(Preset.broadleaf);
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    final middle = _page.center(Offset.zero);
    expect(WorldPainter.pick(w, picture, _page, middle), isNull);
    picture.of(w, Brightness.light);
    expect(WorldPainter.pick(w, picture, _page, middle), isNotNull);
    expect(WorldPainter.pick(w, picture, Size.zero, middle), isNull);
  });
}
