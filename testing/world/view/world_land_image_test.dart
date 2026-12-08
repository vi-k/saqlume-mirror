import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/world_painter.dart';

const _page = Size(600, 375);
const _ratio = 2.0;

/// The broadleaf forest from seed 1, alive long enough for its animals to
/// come.
World _lived() {
  final w = World.create(StartConditions.of(Preset.broadleaf), 1);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  for (var k = 0; k < 60 * World.ticksPerSecond; k++) {
    w.step();
  }
  return w;
}

/// A level meadow of [w] three cells by three from the returned corner,
/// toward the middle of the map, with nothing on it or around it, and no
/// animal anywhere.
(int, int) _meadow(World w) {
  final land = w.land;
  final n = land.size;
  for (var y = n ~/ 3; y < n - 10; y++) {
    for (var x = n ~/ 3; x < n - 10; x++) {
      final h = shownHeight(w, y * n + x);
      var level = true;
      for (var k = 0; k < 9 && level; k++) {
        final i = (y + k ~/ 3) * n + x + k % 3;
        level =
            land.inside[i] &&
            land.water[i] == Water.none &&
            land.ground[i] == Ground.meadow &&
            shownHeight(w, i) == h;
      }
      if (!level) continue;
      final f = w.nature.forest;
      for (var dy = -4; dy < 7; dy++) {
        for (var dx = -4; dx < 7; dx++) {
          final i = (y + dy) * n + x + dx;
          f.tree[i] = null;
          f.age[i] = 0;
          f.dead[i] = 0;
        }
      }
      w.nature.wildlife.all.clear();
      return (x, y);
    }
  }
  throw StateError('no level meadow');
}

/// What [painter] paints on [page] at [_ratio], as RGBA bytes.
Future<Uint8List> _paint(
  WidgetTester t,
  WorldPainter painter, {
  Size page = _page,
}) async {
  late Uint8List bytes;
  await t.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder)..scale(_ratio), page);
    final drawn = recorder.endRecording();
    final image = await drawn.toImage(
      (page.width * _ratio).round(),
      (page.height * _ratio).round(),
    );
    bytes = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    drawn.dispose();
  });
  return bytes;
}

/// Whether pixel [p] of [a] and [b] differs in some channel by more than
/// [by].
bool _differs(Uint8List a, Uint8List b, int p, int by) {
  for (var c = 0; c < 3; c++) {
    if ((a[p * 4 + c] - b[p * 4 + c]).abs() > by) return true;
  }
  return false;
}

/// How many pixels of [a] and [b] differ along with all eight around
/// them: a patch, not the fringe of an edge drawn twice.
int _patches(Uint8List a, Uint8List b) {
  final w = (_page.width * _ratio).round();
  final h = (_page.height * _ratio).round();
  var count = 0;
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      var all = true;
      for (var dy = -1; dy <= 1 && all; dy++) {
        for (var dx = -1; dx <= 1 && all; dx++) {
          all = _differs(a, b, (y + dy) * w + x + dx, 16);
        }
      }
      if (all) count++;
    }
  }
  return count;
}

void main() {
  testWidgets('a land drawn unchanged comes from an image and looks the '
      'same', (t) async {
    final w = _lived();
    expect(w.nature.wildlife.all.length, greaterThan(20));
    final anew = WorldPicture();
    addTearDown(anew.dispose);
    final drawn = await _paint(
      t,
      WorldPainter(world: w, brightness: Brightness.light, picture: anew),
    );
    expect(anew.keepsImage, isFalse, reason: 'no pixel ratio');

    final kept = WorldPicture();
    addTearDown(kept.dispose);
    WorldPainter painter() => WorldPainter(
      world: w,
      brightness: Brightness.light,
      picture: kept,
      pixelRatio: _ratio,
    );
    final first = await _paint(t, painter());
    expect(kept.keepsImage, isFalse, reason: 'the first frame of the land');
    expect(_patches(first, drawn), 0);
    final second = await _paint(t, painter());
    expect(kept.keepsImage, isTrue);
    // A tree in front of an animal hides it as before: only the fringes
    // of the edges drawn again over the animals may differ.
    expect(_patches(second, drawn), 0);
    kept.dispose();
    expect(kept.keepsImage, isFalse, reason: 'freed');
  });

  testWidgets('a land that changes from frame to frame makes no image', (
    t,
  ) async {
    final w = _lived();
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    WorldPainter painter(Brightness b) => WorldPainter(
      world: w,
      brightness: b,
      picture: picture,
      pixelRatio: _ratio,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    painter(Brightness.light).paint(canvas, _page);
    painter(Brightness.light).paint(canvas, _page * 1.25);
    expect(picture.keepsImage, isFalse, reason: 'a window being resized');
    painter(Brightness.light).paint(canvas, _page * 1.25);
    expect(picture.keepsImage, isTrue, reason: 'the size stayed');
    painter(Brightness.dark).paint(canvas, _page * 1.25);
    expect(picture.keepsImage, isFalse, reason: 'the land drawn anew');
    recorder.endRecording().dispose();
  });

  testWidgets('a burning land is drawn anew every frame', (t) async {
    final w = _lived();
    final f = w.nature.forest;
    final i = f.tree.indexWhere((tree) => tree != null);
    f.burn[i] = 2;
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (var k = 0; k < 3; k++) {
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: picture,
        pixelRatio: _ratio,
      ).paint(canvas, _page);
    }
    expect(picture.keepsImage, isFalse);
    recorder.endRecording().dispose();
  });

  testWidgets('the level cell an animal walks onto leaves its legs whole', (
    t,
  ) async {
    const page = Size(1200, 750);
    final w = _lived();
    final n = w.land.size;
    final (x, y) = _meadow(w);
    final h = shownHeight(w, (y + 1) * n + x + 1);
    final rect = WorldPainter.landRect(
      page,
      w.land,
      pastEdge: WorldPainter.runsPastPage(w.conditions),
    );
    // Device pixels to a unit of the land.
    final s = rect.width / (2 * w.land.ra * 12) * _ratio;
    final width = (page.width * _ratio).round();
    Future<Uint8List> frame() => _paint(
      t,
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: WorldPicture(),
      ),
      page: page,
    );
    final bare = await frame();
    // How many pixels a deer standing that far across its cell toward the
    // next one changes round its feet.
    Future<int> drawn(double along) async {
      final ax = x + 1 + along, ay = y + 1.5;
      w.nature.wildlife.all
        ..clear()
        ..add(
          Creature(
            id: 1,
            species: Species.redDeer,
            x: ax,
            y: ay,
            home: (ax.floor(), ay.floor()),
            age: 3,
          ),
        );
      final with_ = await frame();
      w.nature.wildlife.all.clear();
      final foot =
          rect.center * _ratio +
          Offset((ax - ay) * 12, (ax + ay - n) * 6 - h * 4 + 4) * s;
      var count = 0;
      for (var py = foot.dy - 30 * s; py < foot.dy + 4 * s; py++) {
        for (var px = foot.dx - 14 * s; px < foot.dx + 14 * s; px++) {
          if (_differs(with_, bare, py.round() * width + px.round(), 24)) {
            count++;
          }
        }
      }
      return count;
    }

    final middle = await drawn(0.5);
    expect(middle, greaterThan(100));
    for (final along in const [0.8, 0.9, 0.95]) {
      final count = await drawn(along);
      printOnFailure('$along: $count of $middle');
      expect(count, closeTo(middle, middle * 0.02), reason: '$along across');
    }
  });

  testWidgets('a higher cell in front hides the animal behind it', (t) async {
    const page = Size(1200, 750);
    final w = _lived();
    final land = w.land;
    final n = land.size;
    final rect = WorldPainter.landRect(
      page,
      land,
      pastEdge: WorldPainter.runsPastPage(w.conditions),
    );
    // Device pixels to a unit of the land.
    final s = rect.width / (2 * land.ra * 12) * _ratio;
    Offset foot(double ax, double ay, double h) =>
        rect.center * _ratio +
        Offset((ax - ay) * 12, (ax + ay - n) * 6 - h * 4 + 4) * s;
    // A meadow well within the page with a cell a step higher next in
    // front of it.
    final inner = (Offset.zero & page * _ratio).deflate(60 * s);
    var at = -1;
    for (var i = 0; i < n * n && at < 0; i++) {
      final x = i % n, y = i ~/ n;
      if (x < 4 ||
          y < 4 ||
          x + 5 >= n ||
          y + 5 >= n ||
          !land.inside[i] ||
          !land.inside[i + 1] ||
          land.water[i] != Water.none ||
          land.water[i + 1] != Water.none ||
          land.ground[i] != Ground.meadow ||
          !inner.contains(foot(x + 0.9, y + 0.5, shownHeight(w, i)))) {
        continue;
      }
      if (shownHeight(w, i + 1) == shownHeight(w, i) + 1) at = i;
    }
    expect(at, isNot(-1));
    final x = at % n, y = at ~/ n;
    final f = w.nature.forest;
    for (var dy = -4; dy < 5; dy++) {
      for (var dx = -4; dx < 5; dx++) {
        final i = (y + dy) * n + x + dx;
        f.tree[i] = null;
        f.age[i] = 0;
        f.dead[i] = 0;
      }
    }
    w.nature.wildlife.all.clear();
    final h = shownHeight(w, at);
    final width = (page.width * _ratio).round();
    Future<Uint8List> frame() => _paint(
      t,
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: WorldPicture(),
      ),
      page: page,
    );
    final bare = await frame();
    // How many pixels a deer that far across the cell toward the step
    // changes round its feet.
    Future<int> drawn(double along) async {
      final ax = x + along, ay = y + 0.5;
      w.nature.wildlife.all.add(
        Creature(
          id: 1,
          species: Species.redDeer,
          x: ax,
          y: ay,
          home: (x, y),
          age: 3,
        ),
      );
      final with_ = await frame();
      w.nature.wildlife.all.clear();
      final feet = foot(ax, ay, h);
      var count = 0;
      for (var py = feet.dy - 30 * s; py < feet.dy + 4 * s; py++) {
        for (var px = feet.dx - 14 * s; px < feet.dx + 14 * s; px++) {
          if (_differs(with_, bare, py.round() * width + px.round(), 24)) {
            count++;
          }
        }
      }
      return count;
    }

    // Compare the back of the cell with the very edge of the higher cell.
    // Mid-cell samples depend too much on the chosen model's body length.
    final open = await drawn(0.1);
    final behind = await drawn(0.99);
    printOnFailure('behind the step: $behind of $open');
    expect(open, greaterThan(100));
    expect(behind, lessThan(open * 0.9));
  });

  testWidgets('a hare among trees changes the map only within its extent', (
    t,
  ) async {
    const page = Size(1200, 750);
    final w = _lived();
    final land = w.land;
    final n = land.size;
    final f = w.nature.forest;
    final rect = WorldPainter.landRect(
      page,
      land,
      pastEdge: WorldPainter.runsPastPage(w.conditions),
    );
    // Device pixels to a unit of the land.
    final s = rect.width / (2 * land.ra * 12) * _ratio;
    Offset foot(double ax, double ay, double h) =>
        rect.center * _ratio +
        Offset((ax - ay) * 12, (ax + ay - n) * 6 - h * 4 + 4) * s;
    // A cell well within the page with trees on it and on the three cells
    // in front of it.
    final inner = (Offset.zero & page * _ratio).deflate(60 * s);
    var at = -1;
    for (var i = 0; i < n * n && at < 0; i++) {
      final x = i % n, y = i ~/ n;
      if (x < 2 || y < 2 || x + 3 >= n || y + 3 >= n) continue;
      if (!land.inside[i] || land.water[i] != Water.none) continue;
      if ([i, i + 1, i + n, i + n + 1].any((c) => f.tree[c] == null)) continue;
      if (inner.contains(foot(x + 0.5, y + 0.5, shownHeight(w, i)))) at = i;
    }
    expect(at, isNot(-1));
    final x = at % n, y = at ~/ n;
    w.nature.wildlife.all.clear();
    Future<Uint8List> frame() => _paint(
      t,
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: WorldPicture(),
      ),
      page: page,
    );
    final bare = await frame();
    w.nature.wildlife.all.add(
      Creature(
        id: 1,
        species: Species.brownHare,
        x: x + 0.5,
        y: y + 0.5,
        home: (x, y),
        age: 3,
      ),
    );
    final with_ = await frame();
    final feet = foot(x + 0.5, y + 0.5, shownHeight(w, at));
    final extent = AnimalExtent.of(Species.brownHare, young: false);
    final own = Rect.fromLTRB(
      feet.dx + extent.left * s,
      feet.dy + extent.top * s,
      feet.dx + extent.right * s,
      feet.dy + extent.bottom * s,
    ).inflate(1);
    final width = (page.width * _ratio).round();
    final height = (page.height * _ratio).round();
    var inside = 0, outside = 0;
    for (var py = 0; py < height; py++) {
      for (var px = 0; px < width; px++) {
        if (!_differs(with_, bare, py * width + px, 2)) continue;
        if (own.contains(Offset(px + 0.5, py + 0.5))) {
          inside++;
        } else {
          outside++;
        }
      }
    }
    printOnFailure('inside $inside, outside $outside');
    expect(inside, greaterThan(0));
    // The trees in front are drawn again only over the hare: the edges of
    // those beside it are not drawn twice.
    expect(outside, 0);
  });
}
