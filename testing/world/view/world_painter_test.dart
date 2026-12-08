import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/trunks.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/fog.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/quarry.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/animal_gaits.dart';
import 'package:saqlume/world/view/animal_signs.dart';
import 'package:saqlume/world/view/mountain_surface.dart';
import 'package:saqlume/world/view/person_motion.dart';
import 'package:saqlume/world/view/person_signs.dart';
import 'package:saqlume/world/view/tree_signs.dart';
import 'package:saqlume/world/view/world_painter.dart';

/// The broadleaf forest, the middle of the presets.
final _forest = StartConditions.of(Preset.broadleaf);

/// A world on the v4 sketch's map unless [size] says otherwise; the goldens
/// of that map stay as they were drawn.
World _world({double aspect = 1.6, int size = WorldLand.baseSize}) =>
    World.create(_forest, 3, aspect: aspect, size: size);

/// The tick the water is all come and the greening begins, on the v4
/// sketch's map.
int _waterEnd(World w) =>
    World.riseTicks + w.land.waterOrder.length * World.ticksPerWaterTile;

/// [w] on the last tick of its greening, whatever its size.
World _greenedAlmost(World w) {
  while (w.phase != WorldPhase.greening) {
    w.step();
  }
  return _steppedTo(w, w.tick + World.greenTicks - 1);
}

World _steppedTo(World w, int tick) {
  while (w.tick < tick) {
    w.step();
  }
  return w;
}

World grownWorld({int size = WorldLand.baseSize}) {
  final w = _world(size: size);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// [p]'s world from seed 1 on a map [size] cells across, once its life
/// has begun.
World _lived(Preset p, {int size = WorldLand.newSize}) {
  final w = World.create(StartConditions.of(p), 1, size: size);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// The cells beside cell [i] of [land], across its four sides, that the
/// map shows.
Iterable<int> _sides(WorldLand land, int i) sync* {
  final n = land.size;
  final x = i % n;
  final y = i ~/ n;
  for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
    final kx = x + dx;
    final ky = y + dy;
    if (kx < 0 || ky < 0 || kx >= n || ky >= n) continue;
    final k = ky * n + kx;
    if (land.inside[k]) yield k;
  }
}

/// [argb] in CIELAB, D65.
(double, double, double) _lab(int argb) {
  double linear(int shift) {
    final v = ((argb >> shift) & 0xFF) / 255;
    return v <= 0.04045
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = linear(16);
  final g = linear(8);
  final b = linear(0);
  double f(double t) =>
      t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047);
  final y = f(0.2126 * r + 0.7152 * g + 0.0722 * b);
  final z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883);
  return (116 * y - 16, 500 * (x - y), 200 * (y - z));
}

/// How far apart two colours look: their distance in CIELAB (CIE76).
double _deltaE(int a, int b) {
  final (l1, a1, b1) = _lab(a);
  final (l2, a2, b2) = _lab(b);
  return math.sqrt(
    math.pow(l1 - l2, 2) + math.pow(a1 - a2, 2) + math.pow(b1 - b2, 2),
  );
}

/// What the ground of [land] shows at the point [q] of the land's own
/// units, its cells at [height] and laid as the painter lays them: cell
/// `(x, y)` a diamond 24 by 12 centred at `((x - y) * 12, (x + y - (n - 1))
/// * 6)`, lifted 4 for each step of height, its two near sides dropping to
/// the cells beside it, or 4 below the sea where the map ends there. The
/// rows go from the back of the map to the front, so the last thing found
/// is what shows. Null for the page behind the map; true for a side of a
/// cell facing off the map; false for the land.
bool? _groundAt(
  WorldLand land,
  double Function(int) height,
  double highest,
  Offset q,
) {
  final n = land.size;
  final u0 = (q.dx / 12).floor();
  // A cell's ground reaches from its top, lifted, to the foot of its
  // sides, dropped 4 below the sea.
  final v0 = ((q.dy - 6 - 4) / 6).floor() - 1;
  final v1 = ((q.dy + 6 + 4 * highest) / 6).ceil() + 1;
  double at(int x, int y) {
    if (x < 0 || y < 0 || x >= n || y >= n) return -1;
    final k = y * n + x;
    return land.inside[k] ? height(k) : -1;
  }

  bool? shown;
  for (var v = v0; v <= v1; v++) {
    for (var u = u0 - 1; u <= u0 + 2; u++) {
      if ((u + v + n - 1).isOdd) continue;
      final x = (u + v + n - 1) ~/ 2;
      final y = (v - u + n - 1) ~/ 2;
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      if (!land.inside[y * n + x]) continue;
      final h = height(y * n + x);
      final cx = u * 12.0;
      final cy = v * 6.0 - h * 4;
      // The side towards the viewer's left, over the cell at (x, y + 1),
      // and towards the right, over the cell at (x + 1, y).
      for (final (dx, dy, left) in const [(0, 1, true), (1, 0, false)]) {
        final next = at(x + dx, y + dy);
        if (h <= next) continue;
        final t = left ? q.dx - (cx - 12) : q.dx - cx;
        final from = left ? cy + t / 2 : cy + 6 - t / 2;
        final off = next < 0;
        // A side facing off the map counts only where it truly shows.
        final e = off ? 1e-6 : -1e-6;
        if (t >= e && t <= 12 - e && q.dy >= from + e) {
          if (q.dy <= from + 4 * (h - next) - e) shown = off;
        }
      }
      if ((q.dx - cx).abs() / 12 + (q.dy - cy).abs() / 6 <= 1 + 1e-9) {
        shown = false;
      }
    }
  }
  return shown;
}

/// The first point near the edges of a page of [size] where the edge of
/// [land] shows, its cells at [height] and its rectangle at [rect] as the
/// painter puts it, one step of height (4) lower; null where there is none.
String? _edgeOnPage(
  WorldLand land,
  double Function(int) height,
  Size size,
  Rect rect,
) {
  final s = rect.width / (2 * land.ra * 12);
  var highest = 0.0;
  for (var i = 0; i < land.inside.length; i++) {
    if (land.inside[i]) highest = math.max(highest, height(i));
  }
  const band = 40.0;
  for (var py = 0.5; py < size.height; py += 2) {
    final across = py < band || py > size.height - band;
    for (var px = 0.5; px < size.width; px += 2) {
      if (!across && px > band && px < size.width - band) continue;
      final q = Offset(
        (px - rect.center.dx) / s,
        (py - rect.center.dy) / s - 4,
      );
      final shown = _groundAt(land, height, highest, q);
      if (shown != false) {
        return '${shown == null ? 'the page' : 'a side off the map'} at '
            '(${px.toStringAsFixed(1)}, ${py.toStringAsFixed(1)})';
      }
    }
  }
  return null;
}

/// The front row of [land]: the cells lowest on the page, `down` steps of
/// `v` below its middle, whose near sides face off the map.
({List<int> cells, int down}) _frontRow(WorldLand land) {
  final n = land.size;
  int v(int i) => i % n + i ~/ n - (n - 1);
  var down = 0;
  for (var i = 0; i < n * n; i++) {
    if (land.inside[i]) down = math.max(down, v(i).abs());
  }
  return (
    cells: [
      for (var i = 0; i < n * n; i++)
        if (land.inside[i] && v(i) == down) i,
    ],
    down: down,
  );
}

/// The side of `v`, -1 the top or 1 the bottom, that the sea along an edge
/// of [land] lies on: the side with more sea in the middle half across.
int _seaSide(WorldLand land) {
  final n = land.size;
  var top = 0;
  var bottom = 0;
  for (var i = 0; i < n * n; i++) {
    if (!land.inside[i] || land.water[i] != Water.sea) continue;
    if ((i % n - i ~/ n).abs() > land.ra / 2) continue;
    if (i % n + i ~/ n - (n - 1) < 0) {
      top++;
    } else {
      bottom++;
    }
  }
  return top > bottom ? -1 : 1;
}

/// How many steps of `v` of [land], past the outermost cell centres at the
/// top (-1) or the bottom (1), a page of [size] hides, the land at [rect]
/// as the painter puts it, one step of height (4) lower.
double _hiddenRows(WorldLand land, Size size, Rect rect, int side) {
  final s = rect.width / (2 * land.ra * 12);
  final down = _frontRow(land).down * 6.0;
  final top = -rect.center.dy / s - 4;
  final bottom = (size.height - rect.center.dy) / s - 4;
  return (side < 0 ? top + down : down - bottom) / 6;
}

const _mapKey = Key('map');

/// The map as the page shows it, 16:10 unless [size] says otherwise, with
/// [picture] for its land.
Widget _map(
  World world,
  WorldPicture picture, {
  Size size = const Size(800, 500),
  Brightness brightness = Brightness.dark,
}) => Center(
  child: RepaintBoundary(
    key: _mapKey,
    child: CustomPaint(
      size: size,
      painter: WorldPainter(
        world: world,
        brightness: brightness,
        picture: picture,
      ),
    ),
  ),
);

/// Compares the map of [world] on a page of [size] with the golden [name].
Future<void> _shoot(
  WidgetTester t,
  World world,
  String name, {
  Brightness brightness = Brightness.dark,
  Size size = const Size(800, 500),
}) async {
  final picture = WorldPicture();
  addTearDown(picture.dispose);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_map(world, picture, size: size, brightness: brightness));
  await expectLater(
    find.byKey(_mapKey),
    matchesGoldenFile('../../../test/goldens/$name.png'),
  );
}

/// A page large enough to find an animal by its pixels.
const _big = Size(1600, 1000);

/// Where the painter puts the point `(lx, ly)` of [w]'s own units on a
/// page of [size]: the land's rectangle as [WorldPainter.landRect] lays
/// it, the tribe's camp kept, one step of height (4) lower.
Offset _onPage(World w, Size size, double lx, double ly) {
  final rect = WorldPainter.landRect(
    size,
    w.land,
    pastEdge: WorldPainter.runsPastPage(w.conditions),
    keep: w.people.tribe?.camp,
  );
  final s = rect.width / (2 * w.land.ra * 12);
  return rect.center + Offset(lx * s, (ly + 4) * s);
}

/// Where the body of [a] standing on ground [height] steps high is drawn
/// in [w]'s own units: the sketch's animal at one and a half times its
/// size, a cell being 24 wide here and 16 there, its body `leg + 0.4 h`
/// above its feet.
Offset _bodyOf(World w, Creature a, double height) {
  final look = a.species.look;
  return Offset(
    (a.x - a.y) * 12 - (a.species == Species.redDeer ? 1 : 0),
    (a.x + a.y - w.land.size) * 6 -
        height * 4 -
        (a.species == Species.redDeer ? 6.0 : 1.5 * (look.leg + 0.4 * look.h)),
  );
}

/// A ford of [w], the one nearest the middle of the map, and the step to
/// its banks, one cell along an axis to the one bank, the same to the
/// other; the trees round it are felled.
(int, int) _fordSite(World w) {
  final n = w.land.size;
  final map = w.people.mapOf(w);
  double away(int i) => (i % n - n / 2).abs() + (i ~/ n - n / 2).abs();
  final byMiddle = [for (var i = 0; i < n * n; i++) i]
    ..sort((a, b) => away(a).compareTo(away(b)));
  for (final i in byMiddle) {
    if (!map.fords[i]) continue;
    for (final step in [1, n]) {
      if (map.walk[i - step] &&
          !map.fords[i - step] &&
          map.walk[i + step] &&
          !map.fords[i + step]) {
        final f = w.nature.forest;
        for (var dy = -3; dy <= 3; dy++) {
          for (var dx = -3; dx <= 3; dx++) {
            f.tree[i + dy * n + dx] = null;
            f.age[i + dy * n + dx] = 0;
          }
        }
        return (i, step);
      }
    }
  }
  throw StateError('no ford');
}

/// A clearing of [w] whose corner cell `(x, y)` is returned: the cells
/// `x..x+3` by `y..y+3` are dry meadow of one height, with no berries of
/// creation standing alone, and [also] holds of it. The trees, snags, ash and
/// flames of nature within four cells of it are taken away, and so is
/// every animal of the world.
(int, int) _clearing(World w, {bool Function(int x, int y)? also}) {
  final land = w.land;
  final n = land.size;
  bool open(int i) =>
      land.inside[i] &&
      land.water[i] == Water.none &&
      land.ground[i] == Ground.meadow &&
      (land.tree[i] != null || land.fruit[i] == 0);
  for (var y = 6; y < n - 10; y++) {
    for (var x = 6; x < n - 10; x++) {
      final h = shownHeight(w, y * n + x);
      var flat = true;
      for (var dy = 0; dy < 4 && flat; dy++) {
        for (var dx = 0; dx < 4 && flat; dx++) {
          final k = (y + dy) * n + x + dx;
          flat = open(k) && shownHeight(w, k) == h;
        }
      }
      if (!flat || (also != null && !also(x, y))) continue;
      final f = w.nature.forest;
      for (var dy = -4; dy < 8; dy++) {
        for (var dx = -4; dx < 8; dx++) {
          final k = (y + dy) * n + x + dx;
          f.tree[k] = null;
          f.age[k] = 0;
          f.dead[k] = 0;
          f.burn[k] = 0;
          f.ash[k] = 0;
        }
      }
      w.nature.wildlife.all.clear();
      return (x, y);
    }
  }
  throw StateError('no clearing');
}

/// What the painter of [w] paints on a page of [size], as RGBA bytes.
Future<Uint8List> _pixels(
  WidgetTester t,
  World w,
  Size size, {
  Brightness brightness = Brightness.light,
}) async {
  final picture = WorldPicture();
  addTearDown(picture.dispose);
  late Uint8List bytes;
  await t.runAsync(() async {
    final recorder = ui.PictureRecorder();
    WorldPainter(
      world: w,
      brightness: brightness,
      picture: picture,
    ).paint(Canvas(recorder), size);
    final drawn = recorder.endRecording();
    final image = await drawn.toImage(size.width.round(), size.height.round());
    bytes = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    drawn.dispose();
  });
  return bytes;
}

/// What the painter of [w] paints with [picture] on a page of [size], in
/// the light, as RGBA bytes; outside the fake async of a widget case.
Future<Uint8List> _record(
  World w,
  WorldPicture picture,
  Size size, {
  bool showForest = true,
  bool animateAnimals = true,
  double? pixelRatio,
}) async {
  final recorder = ui.PictureRecorder();
  WorldPainter(
    world: w,
    brightness: Brightness.light,
    picture: picture,
    showForest: showForest,
    animateAnimals: animateAnimals,
    pixelRatio: pixelRatio,
  ).paint(Canvas(recorder), size);
  final drawn = recorder.endRecording();
  final image = await drawn.toImage(size.width.round(), size.height.round());
  final bytes = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  drawn.dispose();
  return bytes;
}

/// The colour of [rgba], a page of [size], at the pixel under [at].
int _argbAt(Uint8List rgba, Size size, Offset at) {
  final o = (at.dy.floor() * size.width.round() + at.dx.floor()) * 4;
  return 0xFF000000 | rgba[o] << 16 | rgba[o + 1] << 8 | rgba[o + 2];
}

/// The middle of the pixels of [rgba], a page of [size], that are [argb]
/// exactly; null when none is.
Offset? _middleOf(Uint8List rgba, Size size, int argb) {
  final w = size.width.round();
  var sx = 0.0;
  var sy = 0.0;
  var count = 0;
  for (var o = 0; o < rgba.length; o += 4) {
    final c = 0xFF000000 | rgba[o] << 16 | rgba[o + 1] << 8 | rgba[o + 2];
    if (c != argb || rgba[o + 3] != 0xFF) continue;
    final p = o ~/ 4;
    sx += p % w + 0.5;
    sy += p ~/ w + 0.5;
    count++;
  }
  return count == 0 ? null : Offset(sx / count, sy / count);
}

/// [paint] on a picture of [size] pixels, as RGBA bytes.
Future<Uint8List> _drawn(
  WidgetTester t,
  Size size,
  void Function(Canvas canvas) paint,
) async {
  late Uint8List bytes;
  await t.runAsync(() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final drawn = recorder.endRecording();
    final image = await drawn.toImage(size.width.round(), size.height.round());
    bytes = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    drawn.dispose();
  });
  return bytes;
}

/// A red deer under two years, no antlers, at `(x, y)` facing along x.
Creature _deer(double x, double y) => Creature(
  id: 1,
  species: Species.redDeer,
  x: x,
  y: y,
  home: (x.floor(), y.floor()),
  age: 1.5,
);

/// A grown man of the tribe standing at `(x, y)`, facing along x.
Person _man(double x, double y) =>
    Person(id: 1, name: 'Тор', female: false, age: 30, life: 50, x: x, y: y);

/// A tribe of [people] whose camp is on cell [camp].
Tribe _tribe(List<Person> people, int camp) => Tribe(
  people: people,
  camp: camp,
  arrivedYear: 1,
  arrivedCount: people.length,
);

/// Where the tunic of [p], standing on ground [height] steps high, is drawn
/// in [w]'s own units: six units above their feet.
Offset _tunicOf(World w, Person p, double height) =>
    Offset((p.x - p.y) * 12, (p.x + p.y - w.land.size) * 6 - height * 4 - 6);

/// A grown oak on cell [i] of [w]'s forest.
void _oak(World w, int i) {
  final f = w.nature.forest;
  f.tree[i] = Tree.oak;
  f.age[i] = Tree.oak.growYears * 2.0;
}

/// The colours of an oak's crown and the light on it in [b].
List<int> _crownOf(Brightness b) {
  final f = b == Brightness.dark ? mapDarkShade : 1.0;
  int shade(int argb) {
    int c(int shift) => math.min(255, (((argb >> shift) & 0xFF) * f).round());
    return 0xFF000000 | c(16) << 16 | c(8) << 8 | c(0);
  }

  return [
    shade(0xFF395E3C),
    shade(0xFF527546),
    shade(0xFF62834C),
    shade(0xFF7D975B),
  ];
}

/// Compares a part of the map of [world] in [brightness] with the golden
/// [name]: the map drawn [zoom] times as large as on a page of 800 by 500,
/// a window of that size round the place `(x, y)` of its cells.
Future<void> _shootPart(
  WidgetTester t,
  World world,
  String name,
  double x,
  double y, {
  required double zoom,
  Brightness brightness = Brightness.dark,
}) async {
  const window = Size(800, 500);
  final page = window * zoom;
  final n = world.land.size;
  final at = _onPage(
    world,
    page,
    (x - y) * 12,
    (x + y - n) * 6 - shownHeight(world, y.floor() * n + x.floor()) * 4,
  );
  final corner = Offset(
    (at.dx - window.width / 2).clamp(0, page.width - window.width),
    (at.dy - window.height / 2).clamp(0, page.height - window.height),
  );
  final picture = WorldPicture();
  addTearDown(picture.dispose);
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    Center(
      child: RepaintBoundary(
        key: _mapKey,
        child: SizedBox.fromSize(
          size: window,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: Transform.translate(
                offset: -corner,
                child: CustomPaint(
                  size: page,
                  painter: WorldPainter(
                    world: world,
                    brightness: brightness,
                    picture: picture,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await expectLater(
    find.byKey(_mapKey),
    matchesGoldenFile('../../../test/goldens/$name.png'),
  );
}

/// The volcanic island from seed 1, a few ticks into its life, the
/// volcano asleep and cold.
World _island() {
  final w = _lived(Preset.volcanicIsland);
  return _steppedTo(w, w.tick + 12);
}

/// [w] stepped on until [done] holds, at most [ticks] ticks.
World _until(World w, bool Function() done, {int ticks = 4000}) {
  for (var k = 0; !done(); k++) {
    if (k >= ticks) throw StateError('never came');
    w.step();
  }
  return w;
}

/// The middle of the crater of [w] and of the cells [on] holds of, in
/// cells.
(double, double) _middleWith(World w, bool Function(int i) on) {
  final v = w.nature.volcano;
  final n = w.land.size;
  var (sx, sy, count) = (v.middle.x + 0.5, v.middle.y + 0.5, 1);
  for (var i = 0; i < n * n; i++) {
    if (!on(i)) continue;
    sx += i % n + 0.5;
    sy += i ~/ n + 0.5;
    count++;
  }
  return (sx / count, sy / count);
}

void main() {
  testWidgets('a quiet volcano draws its smoke', (t) async {
    // Two moments of the island's life, the volcano asleep and no animal
    // about: the land stays as it is, kept as an image, and the two frames
    // differ only in the smoke above the crater. A land with no volcano
    // draws the same frame at both.
    const size = Size(800, 500);
    Future<(Uint8List, bool)> frame(World w, WorldPicture kept) async {
      w.nature.wildlife.all.clear();
      late Uint8List bytes;
      await t.runAsync(() async {
        await _record(w, kept, size, pixelRatio: 1);
        bytes = await _record(w, kept, size, pixelRatio: 1);
      });
      return (bytes, kept.keepsImage);
    }

    final w = _island();
    final v = w.nature.volcano;
    expect(v.phase, VolcanoPhase.quiet);
    expect(v.active, isFalse);
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    final (before, keptBefore) = await frame(w, kept);
    final revision = w.revision;
    _steppedTo(w, w.tick + 2 * World.ticksPerSecond);
    expect(w.revision, revision, reason: 'the land is as it was');
    final (after, keptAfter) = await frame(w, kept);
    expect(keptBefore, isTrue);
    expect(keptAfter, isTrue);

    final n = w.land.size;
    final rect = WorldPainter.landRect(
      size,
      w.land,
      pastEdge: WorldPainter.runsPastPage(w.conditions),
      keep: w.people.tribe?.camp,
    );
    final s = rect.width / (2 * w.land.ra * 12);
    final (:x, :y) = v.middle;
    final crater = _onPage(
      w,
      size,
      (x - y) * 12,
      (x + y - (n - 1)) * 6 - shownHeight(w, v.crater.first) * 4,
    );
    var changed = 0;
    for (var o = 0; o < before.length; o += 4) {
      if (before[o] == after[o] &&
          before[o + 1] == after[o + 1] &&
          before[o + 2] == after[o + 2]) {
        continue;
      }
      changed++;
      final at = Offset(
        (o ~/ 4) % size.width.round() + 0.5,
        (o ~/ 4) ~/ size.width.round() + 0.5,
      );
      // The smoke rises out of the crater some 45 of the land's units up
      // and drifts a little to the right.
      final off = (at - crater) / s;
      expect(off.dx, inInclusiveRange(-15, 30), reason: '$at');
      expect(off.dy, inInclusiveRange(-80, 6), reason: '$at');
    }
    expect(changed, greaterThan(20), reason: 'the smoke moved');

    final plain = _lived(Preset.broadleaf);
    final keptPlain = WorldPicture();
    addTearDown(keptPlain.dispose);
    final (plainBefore, _) = await frame(plain, keptPlain);
    _steppedTo(plain, plain.tick + 2 * World.ticksPerSecond);
    final (plainAfter, _) = await frame(plain, keptPlain);
    expect(listEquals(plainBefore, plainAfter), isTrue);
  });

  testWidgets('a smoking volcano keeps the land as it was', (t) async {
    // The precursor steps the world's revision on every step of nature,
    // telling no cell: the land is not recorded anew, and its image stays.
    final w = _island();
    final v = w.nature.volcano;
    v.wake(w.nature.wildlife, w.nature.pasture, WorldRandom(1));
    w.nature.wildlife.all.clear();
    expect(v.phase, VolcanoPhase.smoking);
    const size = Size(800, 500);
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    await t.runAsync(() async {
      await _record(w, kept, size, pixelRatio: 1);
      await _record(w, kept, size, pixelRatio: 1);
    });
    expect(kept.keepsImage, isTrue);
    final rows = kept.of(w, Brightness.light);
    for (var step = 0; step < 6; step++) {
      final revision = w.revision;
      _steppedTo(w, w.tick + Nature.ticksPerStep);
      w.nature.wildlife.all.clear();
      expect(w.revision, greaterThan(revision), reason: 'step $step');
      expect(v.phase, VolcanoPhase.smoking, reason: 'step $step');
      expect(v.heat.any((h) => h > 0), isFalse, reason: 'step $step');
      await t.runAsync(() => _record(w, kept, size, pixelRatio: 1));
      expect(kept.keepsImage, isTrue, reason: 'step $step');
      expect(identical(kept.of(w, Brightness.light), rows), isTrue);
    }
  });

  testWidgets('a step of an eruption records anew only its rows, and its '
      'lava draws the land anew on every frame until it cools', (t) async {
    final w = _island();
    w.erupt();
    // The nature is read anew where lava builds land: asked each time.
    Volcano v() => w.nature.volcano;
    const size = Size(800, 500);
    // Compare land caches without independently initialized foot contacts.
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    kept.of(w, Brightness.light);
    var steps = 0;
    var glowed = false;
    while (steps == 0 || v().active) {
      expect(steps, lessThan(4 * World.ticksPerYear ~/ Nature.ticksPerStep));
      for (var k = 0; k < Nature.ticksPerStep; k++) {
        w.step();
      }
      late Uint8List drawn, whole;
      late bool image;
      await t.runAsync(() async {
        await _record(w, kept, size, pixelRatio: 1, animateAnimals: false);
        await _record(w, kept, size, pixelRatio: 1, animateAnimals: false);
        image = kept.keepsImage;
        // The rows kept, drawn as they are, not from the image: an image
        // laid on the page may differ from the land drawn by a pixel's
        // shade at its edge.
        drawn = await _record(w, kept, size, animateAnimals: false);
        final fresh = WorldPicture();
        whole = await _record(w, fresh, size, animateAnimals: false);
        fresh.dispose();
      });
      final hot = v().heat.any((h) => h > 0);
      glowed |= hot;
      expect(image, !hot, reason: 'step $steps');
      expect(drawn, whole, reason: 'step $steps');
      steps++;
    }
    expect(glowed, isTrue);
    expect(v().heat.any((h) => h > 0), isFalse, reason: 'the lava cooled');
    expect(kept.keepsImage, isTrue, reason: 'the image is back');
  });

  testWidgets('a world drawn after its land changed is drawn as the one read '
      'back', (t) async {
    final w = _island();
    w.erupt();
    const size = Size(800, 500);
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    kept.of(w, Brightness.light);
    var land = w.land;
    var changes = 0;
    var steps = 0;
    while (steps == 0 || w.nature.volcano.active) {
      expect(steps, lessThan(4 * World.ticksPerYear ~/ Nature.ticksPerStep));
      for (var k = 0; k < Nature.ticksPerStep; k++) {
        w.step();
      }
      steps++;
      if (identical(w.land, land)) continue;
      land = w.land;
      changes++;
      late Uint8List drawn, whole;
      await t.runAsync(() async {
        // The picture drawn over the one of the land as it was.
        drawn = await _record(w, kept, size, animateAnimals: false);
        final back = World.fromJson(
          jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
        );
        final fresh = WorldPicture();
        whole = await _record(back, fresh, size, animateAnimals: false);
        fresh.dispose();
      });
      expect(drawn, whole, reason: 'land change $changes, step $steps');
    }
    expect(changes, greaterThan(0), reason: 'the eruption changed the land');
  });

  testWidgets('an animal walks on in its gait over a land changed', (t) async {
    final w = _island();
    const size = Size(800, 500);
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    void draw() => WorldPainter(
      world: w,
      brightness: Brightness.light,
      picture: kept,
    ).paint(Canvas(ui.PictureRecorder()), size);
    Map<int, AnimalGait> walking() => {
      for (final a in w.nature.wildlife.all) a.id: ?kept.gaitOf(a),
    };
    // Until some walk, done with resting from their coming.
    bool walks(Creature a) =>
        !a.hidden && !a.drop && a.rest <= 0 && a.fall <= 0;
    _until(w, () => w.nature.wildlife.all.where(walks).length >= 3);
    draw();
    final before = walking();
    expect(before, isNotEmpty, reason: 'no animal walks');
    // The same land, a new object: the world reads its nature anew on it.
    final land = w.land;
    w.nature.volcano.landChanged(land.changed());
    _until(w, () => !identical(w.land, land));
    draw();
    var kept0 = 0;
    for (final MapEntry(key: id, value: g) in before.entries) {
      final a = w.nature.wildlife.byId(id);
      if (a == null) continue;
      final now = kept.gaitOf(a);
      if (now == null) continue;
      expect(identical(now, g), isTrue, reason: 'animal $id');
      kept0++;
    }
    expect(kept0, greaterThan(0), reason: 'none walked on');
  });

  testWidgets('the ash cloud is drawn only while it spreads, out over its '
      'band', (t) async {
    // The island half way through the cloud's spread, and the same world
    // read back as one whose cloud has settled: the way of its ash kept,
    // so the smoke leans alike. The two frames differ in the cloud and the
    // ash falling out of it, out from the crater the way it spreads.
    final w = _island()..erupt();
    final v = w.nature.volcano;
    _until(w, () => v.ashSpreads && v.ashFront >= v.ashReach / 2);
    w.nature.wildlife.all.clear();
    final json = w.toJson();
    final nature = (json['nature']! as Map).cast<String, Object?>();
    nature['volcano'] = (nature['volcano']! as Map).cast<String, Object?>()
      ..remove('ashFront');
    json['nature'] = nature;
    final settled = World.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    final u = settled.nature.volcano;
    expect(u.ashSpreads, isFalse);
    expect(u.ashWay, v.ashWay);
    expect(u.phase, VolcanoPhase.erupting);

    const size = Size(800, 500);
    late Uint8List cloud, none;
    await t.runAsync(() async {
      final a = WorldPicture(), b = WorldPicture();
      cloud = await _record(w, a, size);
      none = await _record(settled, b, size);
      a.dispose();
      b.dispose();
    });
    final n = w.land.size;
    final rect = WorldPainter.landRect(
      size,
      w.land,
      pastEdge: WorldPainter.runsPastPage(w.conditions),
      keep: w.people.tribe?.camp,
    );
    final s = rect.width / (2 * w.land.ra * 12);
    final (:x, :y) = v.middle;
    final crater = _onPage(
      w,
      size,
      (x - y) * 12,
      (x + y - (n - 1)) * 6 - shownHeight(w, v.crater.first) * 4,
    );
    final way = v.ashWay!;
    final dx = math.cos(way), dy = math.sin(way);
    final along = Offset((dx - dy) * 12, (dx + dy) * 6);
    final toward = along / along.distance;
    var changed = 0;
    var sum = Offset.zero;
    for (var o = 0; o < cloud.length; o += 4) {
      if (cloud[o] == none[o] &&
          cloud[o + 1] == none[o + 1] &&
          cloud[o + 2] == none[o + 2]) {
        continue;
      }
      changed++;
      final at = Offset(
        (o ~/ 4) % size.width.round() + 0.5,
        (o ~/ 4) ~/ size.width.round() + 0.5,
      );
      sum += (at - crater) / s;
    }
    // A cloud, not a wisp: over many cells of the band.
    expect(changed, greaterThan(4000), reason: 'the cloud');
    // Its middle lies out from the crater the way it spreads, as far as
    // a good part of the way it has come.
    final middle = sum / changed.toDouble();
    final out = middle.dx * toward.dx + middle.dy * toward.dy;
    expect(out, greaterThan(0.5 * middle.distance), reason: '$middle');
    expect(out, greaterThan(v.ashFront * 0.25 * along.distance));
  });

  testWidgets('a tree in front hides an animal behind it', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    // The tree stands on the cell beside the animal's towards the viewer's
    // right, a row nearer. The tree at the back of that cell is drawn: of
    // two trees, the spot left out is the index of the cell modulo three,
    // and that is not the back one.
    final (x, y) = _clearing(w, also: (x, y) => (y * n + x + 1) % 3 != 0);
    final deer = _deer(x + 0.9, y + 0.6);
    final body = _bodyOf(w, deer, shownHeight(w, y * n + x));
    final at = _onPage(w, _big, body.dx, body.dy);
    w.nature.wildlife.all.add(deer);
    final open = await _pixels(t, w, _big);
    expect(_argbAt(open, _big, at), 0xffad7949, reason: 'open');

    _oak(w, y * n + x + 1);
    for (final (page, b) in [
      (_big, Brightness.light),
      (_big, Brightness.dark),
      (_big * 2, Brightness.light),
      (_big / 2, Brightness.light),
    ]) {
      final at = _onPage(w, page, body.dx, body.dy);
      w.nature.wildlife.all.remove(deer);
      final tree = await _pixels(t, w, page, brightness: b);
      w.nature.wildlife.all.add(deer);
      final rgba = await _pixels(t, w, page, brightness: b);
      // Allow the crown's antialiased edge over a different background.
      expect(
        _deltaE(_argbAt(rgba, page, at), _argbAt(tree, page, at)),
        lessThan(8),
        reason: '$page $b hidden body (below the visible-difference threshold)',
      );
    }
  });

  testWidgets(
    'hiding forest invalidates cached land and restores the same world',
    (t) async {
      final w = grownWorld();
      final before = w.toJson();
      final kept = WorldPicture();
      final fresh = WorldPicture();
      addTearDown(kept.dispose);
      addTearDown(fresh.dispose);
      const size = Size(800, 500);
      await t.runAsync(() async {
        await _record(w, kept, size, pixelRatio: 1);
        final visible = await _record(w, kept, size, pixelRatio: 1);
        expect(kept.keepsImage, isTrue);
        final hidden = await _record(
          w,
          kept,
          size,
          showForest: false,
          pixelRatio: 1,
        );
        expect(kept.keepsImage, isFalse);
        expect(listEquals(visible, hidden), isFalse);
        expect(hidden, await _record(w, fresh, size, showForest: false));
        await _record(w, kept, size, showForest: false, pixelRatio: 1);
        expect(kept.keepsImage, isTrue);
        await _record(w, kept, size, pixelRatio: 1);
        expect(await _record(w, kept, size, pixelRatio: 1), visible);
      });
      expect(w.toJson(), before);
    },
  );

  testWidgets('a tree of its own cell hides an animal behind it', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    // The tree at the front of the cell is drawn: the spot left out is
    // the index of the cell modulo three.
    final (x, y) = _clearing(w, also: (x, y) => (y * n + x) % 3 != 2);
    _oak(w, y * n + x);
    final deer = _deer(x + 0.25, y + 0.25);
    w.nature.wildlife.all.add(deer);
    final body = _bodyOf(w, deer, shownHeight(w, y * n + x));
    final rgba = await _pixels(t, w, _big);
    expect(
      _argbAt(rgba, _big, _onPage(w, _big, body.dx, body.dy)),
      isIn(_crownOf(Brightness.light)),
    );
  });

  testWidgets('an animal stays behind a tree as it crosses into its row', (
    t,
  ) async {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w, also: (x, y) => (y * n + x + 1) % 3 != 0);
    _oak(w, y * n + x + 1);
    // Just before the edge of the cells and just past it, into the row of
    // the tree.
    for (final dx in const [0.95, 1.05]) {
      final deer = _deer(x + dx, y + 0.6);
      w.nature.wildlife.all
        ..clear()
        ..add(deer);
      final body = _bodyOf(w, deer, shownHeight(w, y * n + x));
      final rgba = await _pixels(t, w, _big);
      expect(
        _argbAt(rgba, _big, _onPage(w, _big, body.dx, body.dy)),
        isIn(_crownOf(Brightness.light)),
        reason: 'at x + $dx',
      );
    }
  });

  testWidgets('an animal walking past a trunk comes out from behind it', (
    t,
  ) async {
    final w = grownWorld();
    final n = w.land.size;
    // The tree at the front of the cell is drawn: the spot left out is the
    // index of the cell modulo three.
    final (x, y) = _clearing(w, also: (x, y) => (y * n + x) % 3 != 2);
    _oak(w, y * n + x);
    final color = 0xffad7949;
    Future<int> shown(double dx, double dy) async {
      w.nature.wildlife.all
        ..clear()
        ..add(_deer(x + dx, y + dy)..dir = 1);
      final rgba = await _pixels(t, w, _big);
      var count = 0;
      for (var o = 0; o < rgba.length; o += 4) {
        final c = 0xFF000000 | rgba[o] << 16 | rgba[o + 1] << 8 | rgba[o + 2];
        if (c == color) count++;
      }
      return count;
    }

    // Down the middle of the cell, past the trees at its back and its
    // front; and along the side of the room the front one keeps.
    final front = Trunks.spots[2];
    final side = front.x - Trunks.clearance(Species.redDeer) - 0.01;
    for (final along in [0.5, side]) {
      final counts = [
        for (var k = 0; k <= 22; k++) await shown(along, 0.2 + k * 0.05),
      ];
      final open = counts.last;
      expect(open, greaterThan(200), reason: 'in the open');
      expect(
        counts.first,
        lessThan(open ~/ 3),
        reason: 'most of the taller animal is behind the trees',
      );
      // It comes out bit by bit as it walks, the crown's edge passing
      // over it: never half of it at once, as when the whole row's trees
      // went behind it the moment it passed the middle of the cell.
      for (var k = 1; k < counts.length; k++) {
        expect(
          (counts[k] - counts[k - 1]).abs(),
          lessThan(open ~/ 2),
          reason: 'at x + $along: $counts',
        );
      }
    }
  });

  testWidgets('a hill hides an animal', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    final land = w.land;
    // A cell of meadow at the foot of a hill: the cell right in front of
    // it stands two steps higher.
    int? foot;
    for (var i = 0; i < n * n && foot == null; i++) {
      final x = i % n;
      final y = i ~/ n;
      if (x + 1 >= n || y + 1 >= n) continue;
      if (!land.inside[i] ||
          land.water[i] != Water.none ||
          land.ground[i] != Ground.meadow) {
        continue;
      }
      final h = shownHeight(w, i);
      bool above(int k, double by) =>
          land.inside[k] && shownHeight(w, k) >= h + by;
      if (above(i + n + 1, 2)) foot = i;
    }
    expect(foot, isNotNull, reason: 'a foot of a hill');
    final i = foot!;
    final f = w.nature.forest;
    for (var dy = -3; dy <= 3; dy++) {
      for (var dx = -3; dx <= 3; dx++) {
        final k = i + dy * n + dx;
        if (k < 0 || k >= n * n) continue;
        f.tree[k] = null;
        f.dead[k] = 0;
        f.burn[k] = 0;
      }
    }
    // At the front corner of its cell, right behind the hill.
    final deer = _deer(i % n + 0.95, i ~/ n + 0.95);
    w.nature.wildlife.all
      ..clear()
      ..add(deer);
    final body = _bodyOf(w, deer, shownHeight(w, i));
    final at = _onPage(w, _big, body.dx, body.dy);
    final rgba = await _pixels(t, w, _big);
    expect(
      _argbAt(rgba, _big, at),
      isNot(0xffad7949),
      reason: 'the hill hides it',
    );
  });

  testWidgets('burnt ground is darker and fades as its ash runs out', (
    t,
  ) async {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w);
    final i = (y + 1) * n + x + 1;
    final at = _onPage(
      w,
      _big,
      (x - y) * 12.0,
      (x + y + 2 - (n - 1)) * 6.0 - shownHeight(w, i) * 4,
    );
    Future<double> lightness(double ash) async {
      w.nature.forest.ash[i] = ash;
      return _lab(_argbAt(await _pixels(t, w, _big), _big, at)).$1;
    }

    final meadow = await lightness(0);
    // Fresh ash is as dark however many years it has.
    final fresh = [
      for (var a = Fire.ashLeast; a <= Fire.ashMost; a++)
        await lightness(a.toDouble()),
    ];
    expect(fresh.toSet(), hasLength(1), reason: '$fresh');
    // Its last year lighter, and nearly gone nearly the meadow.
    final last = await lightness(1);
    final end = await lightness(0.02);
    expect(fresh.first, lessThan(last - 5));
    expect(last, lessThan(meadow - 5));
    expect(end, closeTo(meadow, 1));
  });

  testWidgets('a falling animal comes down without a jump', (t) async {
    final w = grownWorld();
    expect(w.stepFraction, 0);
    final (x, y) = _clearing(w);
    // Not as high as a step of nature brings it down: it lands on the
    // next one.
    final deer = _deer(x + 1.5, y + 1.5)..fall = 8;
    w.nature.wildlife.all.add(deer);
    final color = 0xffad7949;
    Future<Offset> drawn() async {
      w.nature.wildlife.all.removeWhere((a) => !identical(a, deer));
      return _middleOf(await _pixels(t, w, _big), _big, color)!;
    }

    final up = await drawn();
    _steppedTo(w, w.tick + Nature.ticksPerStep - 1);
    final before = await drawn();
    _steppedTo(w, w.tick + 1);
    expect(deer.fall, 0, reason: 'landed');
    final after = await drawn();
    // On the page the fall is eight units of the sketch, twelve of the map,
    // some thirty pixels.
    expect(up.dy, lessThan(after.dy - 20));
    expect((after - before).distance, lessThan(2), reason: '$before $after');
  });

  testWidgets('animals face the four axes', (t) async {
    // The way along +x, +y, -x and -y on the page.
    const axes = [
      Offset(0.894, 0.447),
      Offset(-0.894, 0.447),
      Offset(-0.894, -0.447),
      Offset(0.894, -0.447),
    ];
    const size = Size(256, 256);
    final middles = <Offset>[];
    for (var dir = 0; dir < 4; dir++) {
      // A red deer under two years: no tail nor antlers to outweigh its
      // head.
      final rgba = await _drawn(t, size, (canvas) {
        canvas.scale(8);
        AnimalSigns.paint(
          canvas,
          Species.redDeer,
          16,
          23,
          dir,
          Brightness.light,
          age: 1.5,
        );
      });
      var sx = 0.0;
      var sy = 0.0;
      var ink = 0.0;
      for (var o = 0; o < rgba.length; o += 4) {
        final a = rgba[o + 3] / 255;
        sx += (o ~/ 4 % 256) * a;
        sy += (o ~/ 4 ~/ 256) * a;
        ink += a;
      }
      expect(ink, greaterThan(100), reason: 'dir $dir drawn');
      middles.add(Offset(sx / ink, sy / ink));
    }
    // The head goes before the body: what tells two opposite ways apart
    // lies along the axis, ahead.
    for (var d = 0; d < 4; d++) {
      final way = middles[d] - middles[(d + 2) % 4];
      final along = (way.dx * axes[d].dx + way.dy * axes[d].dy) / way.distance;
      expect(along, greaterThan(0.95), reason: 'dir $d: $way');
    }
  });

  testWidgets('a burning tree shows flames', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w);
    final i = (y + 1) * n + x + 1;
    final f = w.nature.forest;
    f.tree[i] = Tree.oak;
    f.age[i] = Tree.oak.growYears * 2.0;
    final foot = _onPage(
      w,
      _big,
      (x - y) * 12.0,
      (x + y + 2 - (n - 1)) * 6.0 - shownHeight(w, i) * 4,
    );
    // Flame-coloured pixels over the cell: red and yellow, no blue.
    int flames(Uint8List rgba) {
      var count = 0;
      for (var py = foot.dy - 80; py < foot.dy + 10; py++) {
        for (var px = foot.dx - 40; px < foot.dx + 40; px++) {
          final o = (py.floor() * _big.width.round() + px.floor()) * 4;
          if (rgba[o] > 200 && rgba[o + 2] < 100) count++;
        }
      }
      return count;
    }

    expect(flames(await _pixels(t, w, _big)), 0, reason: 'not burning');
    f.burn[i] = 2;
    expect(flames(await _pixels(t, w, _big)), greaterThan(30));
  });

  testWidgets('an animal in front of the flames goes over them', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w);
    final i = (y + 1) * n + x + 1;
    for (final (deep, over) in const [(0.3, false), (0.65, true)]) {
      final deer = _deer(x + 1 + deep, y + 1 + deep);
      w.nature.wildlife.all
        ..clear()
        ..add(deer);
      w.nature.forest.burn[i] = 0;
      final bare = await _pixels(t, w, _big);
      w.nature.forest.burn[i] = 2;
      final lit = await _pixels(t, w, _big);
      var lost = 0, body = 0;
      final width = _big.width.round();
      bool isBody(int o) =>
          bare[o] == 0xad && bare[o + 1] == 0x79 && bare[o + 2] == 0x49;
      for (var py = 1; py < _big.height - 1; py++) {
        for (var px = 1; px < width - 1; px++) {
          final o = (py * width + px) * 4;
          // A solid body patch, not an antialiased edge whose colour can
          // change with the background behind it.
          if (!isBody(o) ||
              !isBody(o - 4) ||
              !isBody(o + 4) ||
              !isBody(o - width * 4) ||
              !isBody(o + width * 4)) {
            continue;
          }
          body++;
          if (lit[o] != bare[o] ||
              lit[o + 1] != bare[o + 1] ||
              lit[o + 2] != bare[o + 2]) {
            lost++;
          }
        }
      }
      expect(body, greaterThan(20), reason: 'visible body at depth $deep');
      expect(lost, over ? 0 : greaterThan(0), reason: 'depth $deep');
    }
  });

  test('dead trees stand bare', () {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w);
    final i = y * n + x;
    final f = w.nature.forest;
    final canvas = TestRecordingCanvas();
    List<Paint> paints() {
      canvas.invocations.clear();
      paintCover(canvas, w, i, Brightness.light);
      return [
        for (final c in canvas.invocations)
          if ('${c.invocation.memberName}'.contains('"draw'))
            c.invocation.positionalArguments.last as Paint,
      ];
    }

    expect(paints(), isEmpty, reason: 'nothing stands');
    f
      ..tree[i] = Tree.oak
      ..age[i] = Tree.oak.growYears * 2.0;
    expect(
      paints().where((p) => p.style == PaintingStyle.fill),
      isNotEmpty,
      reason: 'a living oak has leaves',
    );
    f
      ..tree[i] = null
      ..age[i] = 0
      ..dead[i] = 4
      ..deadKind[i] = Tree.oak;
    final bare = paints();
    expect(bare, isNotEmpty, reason: 'the dead oak stands');
    expect(bare.every((p) => p.style == PaintingStyle.stroke), isTrue);
  });

  testWidgets('a step of a fire records anew only its rows, and the map '
      'is drawn as one recorded whole', (t) async {
    final w = grownWorld();
    for (var k = 0; k < World.ticksPerYear; k++) {
      w.step();
    }
    w.lightFire();
    expect(w.nature.fire.burning, isTrue);
    const size = Size(800, 500);
    // Compare land caches without independently initialized foot contacts.
    final kept = WorldPicture();
    addTearDown(kept.dispose);
    final n = w.land.size;
    var rows = kept.of(w, Brightness.light);
    var steps = 0;
    var someKept = false;
    while (w.nature.fire.burning && steps < 200) {
      final before = w.revision;
      final old = [...rows.ground];
      for (var k = 0; k < Nature.ticksPerStep; k++) {
        w.step();
      }
      final anew = {for (final i in w.changedSince(before)!) i % n + i ~/ n};
      rows = kept.of(w, Brightness.light);
      for (var sum = 0; sum < rows.length; sum++) {
        if (old[sum] == null) continue;
        expect(
          identical(rows.ground[sum], old[sum]),
          !anew.contains(sum),
          reason: 'row $sum, step $steps',
        );
        if (!anew.contains(sum)) someKept = true;
      }
      late Uint8List drawn, whole;
      await t.runAsync(() async {
        drawn = await _record(w, kept, size, animateAnimals: false);
        final fresh = WorldPicture();
        whole = await _record(w, fresh, size, animateAnimals: false);
        fresh.dispose();
      });
      expect(drawn, whole, reason: 'step $steps');
      steps++;
    }
    expect(w.nature.fire.burning, isFalse, reason: 'the fire went out');
    expect(w.nature.fire.burnt, greaterThan(1), reason: 'trees burnt out');
    expect(someKept, isTrue);
  });

  test('the map draws its trees where the animals walk round trunks', () {
    final w = grownWorld();
    // A year of life and a fire on: grown, young, dead and burning trees.
    for (var k = 0; k < World.ticksPerYear; k++) {
      w.step();
    }
    w.nature.strike(WorldRandom(1));
    for (var k = 0; k < 4 * Nature.ticksPerStep; k++) {
      w.step();
    }
    final f = w.nature.forest;
    var living = 0, dead = 0, burning = 0, seedlings = 0;
    for (var i = 0; i < f.tree.length; i++) {
      final drawn = drawnSpots(w, i);
      if (f.tree[i] != null && f.age[i] == 0) {
        // A seedling of this year is drawn at no size, and keeps no room.
        expect(f.trunks(i), 0, reason: 'cell $i');
        seedlings++;
        continue;
      }
      expect(drawn, f.trunks(i), reason: 'cell $i');
      if (drawn == 0) continue;
      if (f.burn[i] > 0) {
        burning++;
      } else if (f.tree[i] != null) {
        living++;
      } else {
        dead++;
      }
    }
    expect(
      [living, dead, burning, seedlings],
      everyElement(greaterThan(0)),
      reason:
          'living $living, dead $dead, burning $burning, '
          'seedlings $seedlings',
    );
  });

  testWidgets('young trees are smaller', (t) async {
    final w = grownWorld();
    final n = w.land.size;
    final (x, y) = _clearing(w);
    final i = y * n + x;
    final f = w.nature.forest;
    final cx = (x - y) * 12.0;
    final cy = (x + y - (n - 1)) * 6.0 - shownHeight(w, i) * 4;
    const size = Size(128, 128);
    Future<int> inked(double age) async {
      f
        ..tree[i] = Tree.oak
        ..age[i] = age;
      final rgba = await _drawn(t, size, (canvas) {
        canvas
          ..translate(64, 100)
          ..scale(4)
          ..translate(-cx, -cy);
        paintCover(canvas, w, i, Brightness.light);
      });
      var count = 0;
      for (var o = 3; o < rgba.length; o += 4) {
        if (rgba[o] > 0) count++;
      }
      return count;
    }

    final grown = Tree.oak.growYears.toDouble();
    final full = await inked(grown);
    expect(await inked(grown * 3), full, reason: 'grown is full size');
    final young = await inked(grown * 0.3);
    expect(young, greaterThan(0));
    expect(young, lessThan(full * 0.3));
    expect(await inked(grown * 0.6), inExclusiveRange(young, full));
  });

  testWidgets('an animal is drawn between its last two places', (t) async {
    final w = grownWorld();
    // Twelve ticks into a step of nature of twenty-five: about half way.
    _steppedTo(w, w.tick + 12);
    expect(w.stepFraction, closeTo(0.5, 0.03));
    final (x, y) = _clearing(w);
    final deer = Creature(
      id: 1,
      species: Species.redDeer,
      x: x + 0.5,
      y: y + 0.5,
      home: (x, y),
      age: 1.5,
    );
    w.nature.wildlife.all.add(deer);
    final color = 0xffad7949;
    Future<Offset> drawnFrom(Offset from, Offset to) async {
      deer
        ..px = from.dx
        ..py = from.dy
        ..x = to.dx
        ..y = to.dy;
      return _middleOf(await _pixels(t, w, _big), _big, color)!;
    }

    final p = Offset(x + 0.5, y + 0.5);
    final q = Offset(x + 2.5, y + 1.5);
    final atP = await drawnFrom(p, p);
    final atQ = await drawnFrom(q, q);
    final between = await drawnFrom(p, q);
    expect((atQ - atP).distance, greaterThan(30));
    final expected = Offset.lerp(atP, atQ, w.stepFraction)!;
    expect((between - expected).distance, lessThan(1), reason: '$between');
  });

  test(
    'low summits rise with the land and their raised tops are selectable',
    () {
      final complete = _lived(Preset.broadleaf);
      final finalPicture = WorldPicture();
      addTearDown(finalPicture.dispose);
      finalPicture.of(complete, Brightness.light, showForest: false);
      final land = complete.land;
      final baseline = MountainSurface(
        land,
        Float64List.fromList([
          for (var i = 0; i < land.height.length; i++) shownHeight(complete, i),
        ]),
      );
      final lifts = <int, double>{};
      for (var i = 0; i < land.height.length; i++) {
        if (baseline[i] == null || land.height[i] != 4) continue;
        final lift = finalPicture.recordedHeight(i) - baseline[i]!.highest;
        expect(lift, inInclusiveRange(-1e-9, 1.8 + 1e-9));
        if (lift > 1e-9) lifts[i] = lift;
      }
      expect(lifts.values.where((h) => (h - 1.8).abs() < 1e-9), hasLength(4));
      var partial = 0, picked = 0;
      for (final tick in [0, 225, 450, 675, World.riseTicks]) {
        final json = complete.toJson()..['tick'] = tick;
        final world = World.fromJson(json);
        world.nature.wildlife.all.clear();
        final before = jsonEncode(world.toJson());
        final picture = WorldPicture();
        addTearDown(picture.dispose);
        picture.of(world, Brightness.light, showForest: false);
        final surface = MountainSurface(
          world.land,
          Float64List.fromList([
            for (var i = 0; i < land.height.length; i++) shownHeight(world, i),
          ]),
          rise: Float64List.fromList([
            for (var i = 0; i < land.height.length; i++) world.risen(i),
          ]),
        );
        for (final entry in lifts.entries) {
          final i = entry.key, rise = world.risen(i);
          final height = picture.recordedHeight(i);
          expect(
            height,
            closeTo(surface[i]!.highest + entry.value * rise, 1e-9),
          );
          if (rise > 0 && rise < 1) partial++;
          if (rise == 1 && entry.value > 1.79) {
            const size = Size(800, 500);
            final x = i % land.size, y = i ~/ land.size;
            final top = _onPage(
              world,
              size,
              (x - y) * 12.0,
              (x + y - (land.size - 1)) * 6.0 - height * 4,
            );
            expect(WorldPainter.pick(world, picture, size, top)?.cell, i);
            picked++;
          }
        }
        expect(jsonEncode(world.toJson()), before);
      }
      expect(partial, greaterThan(0));
      expect(picked, greaterThanOrEqualTo(4));
    },
  );

  test('isolated low mountains and thin ridges gain no summit', () {
    final json = grownWorld().toJson();
    final data = json['land']! as Map<String, Object?>;
    final heights = List<Object?>.of(data['height']! as List<Object?>);
    data['height'] = heights;
    final water = data['water']! as List<Object?>;
    for (var i = 0; i < heights.length; i++) {
      heights[i] = 1;
      water[i] = 'none';
    }
    final n = (data['size'] as int?) ?? WorldLand.baseSize;
    final center = n ~/ 2;
    heights[(center - 5) * n + center] = 4;
    for (var x = center - 3; x <= center + 3; x++) {
      heights[center * n + x] = 4;
    }
    final world = World.fromJson(json);
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(world, Brightness.light, showForest: false);
    final surface = MountainSurface(
      world.land,
      Float64List.fromList([
        for (var i = 0; i < heights.length; i++) shownHeight(world, i),
      ]),
    );
    for (var i = 0; i < heights.length; i++) {
      if (surface[i] != null) {
        expect(picture.recordedHeight(i), surface[i]!.highest);
      }
    }
  });

  test('a stepped summit has no cone and hides animals behind its wall', () {
    final json = grownWorld().toJson();
    final data = json['land']! as Map<String, Object?>;
    final heights = List<Object?>.of(data['height']! as List<Object?>);
    data['height'] = heights;
    final water = data['water']! as List<Object?>;
    final ground = data['ground']! as List<Object?>;
    for (var i = 0; i < heights.length; i++) {
      heights[i] = 1;
      water[i] = 'none';
      ground[i] = 'meadow';
    }
    final n = (data['size'] as int?) ?? WorldLand.baseSize;
    final x = n ~/ 2, y = n ~/ 2;
    final hill = y * n + x;
    heights[hill] = 6;
    ground[hill] = 'mountain';
    final world = World.fromJson(json);
    world.nature.wildlife.all.clear();
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    picture.of(world, Brightness.light, showForest: false);
    const size = Size(800, 500);
    final base = (x + y - (n - 1)) * 6.0;
    final above = WorldPainter.pick(
      world,
      picture,
      size,
      _onPage(world, size, 0, base - 55),
    );
    expect(
      above?.cell,
      isNot(hill),
      reason: 'the former cone above the terrain is empty',
    );
    final plateau = WorldPainter.pick(
      world,
      picture,
      size,
      _onPage(world, size, 0, base - 41),
    );
    expect(
      plateau?.cell,
      hill,
      reason: 'the raised terrain summit is selectable',
    );
    final plateauEdge = WorldPainter.pick(
      world,
      picture,
      size,
      _onPage(world, size, 8, base - 42),
    );
    expect(
      plateauEdge?.cell,
      hill,
      reason: 'the summit has a flat terrain top, not a cone',
    );
    expect(world.land.walkable(hill), isFalse);
    // A hare behind the near wall must not win the pointer hit just
    // because its broad body box reaches through the mountain.
    world.nature.wildlife.all.add(
      Creature(
        id: 123,
        species: Species.brownHare,
        x: x + .5,
        y: y - .1,
        home: (x, y - 1),
        age: 2,
      ),
    );
    final hidden = WorldPainter.pick(
      world,
      picture,
      size,
      _onPage(world, size, 4, base - 8),
    );
    expect(hidden?.cell, hill);
    expect(hidden?.animal, isNull);
  });

  testWidgets('paints marsh, hot springs, ash and silt without throwing', (
    t,
  ) async {
    final base = grownWorld();
    final json = base.toJson();
    final land = json['land']! as Map<String, Object?>;
    final water = land['water']! as List<Object?>;
    final ground = land['ground']! as List<Object?>;
    final dry = [
      for (var i = 0; i < water.length; i++)
        if (water[i] == 'none' && ground[i] == 'meadow') i,
    ];
    water[dry[0]] = 'marsh';
    water[dry[1]] = 'hotSpring';
    ground[dry[2]] = 'ash';
    ground[dry[3]] = 'silt';
    final world = World.fromJson(json);
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.binding.setSurfaceSize(const Size(800, 500));
    await t.pumpWidget(_map(world, picture));
    expect(t.takeException(), isNull);
  });

  testWidgets('paints at narrow and wide sizes without throwing', (t) async {
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    addTearDown(() => t.binding.setSurfaceSize(null));
    // A map of one size after another: the recorder's buffers follow.
    for (final cells in [
      WorldLand.baseSize,
      WorldLand.newSize,
      WorldLand.baseSize,
    ]) {
      final world = grownWorld(size: cells);
      for (final size in [const Size(320, 240), const Size(1600, 900)]) {
        await t.binding.setSurfaceSize(size);
        await t.pumpWidget(_map(world, picture, size: size));
        expect(t.takeException(), isNull, reason: '$cells $size');
      }
    }
  });

  test('the land covers the whole page, its shape kept', () {
    for (final aspect in [0.6, 1.0, 1.6, 2.5, 3.0]) {
      final land = _world(aspect: aspect).land;
      for (final size in const [
        Size(1000, 500),
        Size(800, 500),
        Size(320, 600),
        Size(500, 500),
        Size(1, 1),
      ]) {
        final r = WorldPainter.landRect(size, land);
        final why = '$aspect $size';
        expect(r.width / r.height, closeTo(aspect, 1e-9), reason: why);
        expect(r.left, lessThanOrEqualTo(1e-9), reason: why);
        expect(r.top, lessThanOrEqualTo(1e-9), reason: why);
        expect(r.right, greaterThanOrEqualTo(size.width - 1e-9), reason: why);
        expect(r.bottom, greaterThanOrEqualTo(size.height - 1e-9), reason: why);
        // One side always matches the page.
        expect(
          math.min(r.width / size.width, r.height / size.height),
          closeTo(1, 1e-9),
          reason: why,
        );
      }
    }
  });

  test('a land twice as wide takes the same place on the page', () {
    for (final aspect in [0.6, 1.6, 3.0]) {
      final small = _world(aspect: aspect).land;
      final large = _world(aspect: aspect, size: WorldLand.newSize).land;
      expect((large.ra, large.rb), (2 * small.ra, 2 * small.rb));
      for (final size in const [Size(800, 500), Size(320, 600)]) {
        expect(
          WorldPainter.landRect(size, large),
          WorldPainter.landRect(size, small),
          reason: '$aspect $size',
        );
      }
    }
  });

  test('a page wider than the land cuts the land off above and below', () {
    final land = _world().land;
    final r = WorldPainter.landRect(const Size(1000, 500), land);
    expect(r.width, closeTo(1000, 1e-9));
    expect(r.height, closeTo(625, 1e-9));
    expect(r.left, closeTo(0, 1e-9));
    expect(r.top, closeTo(-62.5, 1e-9));
    expect(r.center, offsetMoreOrLessEquals(const Offset(500, 250)));
  });

  test('a page taller than the land cuts the land off left and right', () {
    final land = _world(aspect: 2.5).land;
    final r = WorldPainter.landRect(const Size(500, 400), land);
    expect(r.width, closeTo(1000, 1e-9));
    expect(r.height, closeTo(400, 1e-9));
    expect(r.left, closeTo(-250, 1e-9));
    expect(r.top, closeTo(0, 1e-9));
    expect(r.center, offsetMoreOrLessEquals(const Offset(250, 200)));
  });

  test('the page keeps the camp in view, as far as the land runs past it', () {
    // The owner's tribe of 2026-11-04 stood at the right side of a land of
    // 1.29 shown on a narrower page, off it.
    for (final aspect in [0.6, 1.29, 3.0]) {
      final land = _world(aspect: aspect).land;
      final n = land.size;
      int u(int i) => i % n - i ~/ n;
      int v(int i) => i % n + i ~/ n - (n - 1);
      final inside = [
        for (var i = 0; i < n * n; i++)
          if (land.inside[i]) i,
      ];
      int most(int Function(int i) key) =>
          inside.reduce((a, b) => key(a) >= key(b) ? a : b);
      final middle = most((i) => -(u(i).abs() + v(i).abs()));
      final sides = [most(u), most((i) => -u(i)), most(v), most((i) => -v(i))];
      for (final size in const [
        Size(600, 600),
        Size(320, 600),
        Size(1200, 300),
      ]) {
        for (final past in [false, true]) {
          final base = WorldPainter.landRect(size, land, pastEdge: past);
          final why = '$aspect $size $past';
          // A camp in the middle moves nothing where the page shows room
          // round it; a page a few rows high moves for a camp a row off.
          if (size == const Size(600, 600)) {
            expect(
              WorldPainter.landRect(size, land, pastEdge: past, keep: middle),
              base,
              reason: why,
            );
          }
          for (final c in sides) {
            final r = WorldPainter.landRect(
              size,
              land,
              pastEdge: past,
              keep: c,
            );
            expect(r.width, closeTo(base.width, 1e-9), reason: '$why $c');
            expect(r.height, closeTo(base.height, 1e-9), reason: '$why $c');
            final s = r.width / (2 * land.ra * 12);
            final at = r.center + Offset(u(c) * 12 * s, (v(c) * 6 + 4) * s);
            // The cell's centre, at height 0, a front cell as high as the
            // painter allows over it; a cell of the rim beyond the
            // rectangle may stand half a cell past it.
            final low = (1 + WorldPainter.frontHeight(land)) * 4 * s;
            final rim = 12 * s;
            expect(
              at.dx,
              inInclusiveRange(-rim, size.width + rim),
              reason: '$why $c',
            );
            expect(
              at.dy,
              inInclusiveRange(-rim / 2, size.height + low + rim / 2),
              reason: '$why $c',
            );
            if (past) continue;
            // No edge shows that would not show without it.
            expect(r.left, lessThanOrEqualTo(1e-9), reason: '$why $c');
            expect(r.top, lessThanOrEqualTo(1e-9), reason: '$why $c');
            expect(
              r.right,
              greaterThanOrEqualTo(size.width - 1e-9),
              reason: '$why $c',
            );
            expect(
              r.bottom,
              greaterThanOrEqualTo(size.height - 1e-9),
              reason: '$why $c',
            );
          }
        }
      }
    }
    // The owner's case: a camp at the right side of a land of 1.29 on a
    // square page takes the land as far left as it runs past the page.
    final land = _world(aspect: 1.29).land;
    final n = land.size;
    final right = [
      for (var i = 0; i < n * n; i++)
        if (land.inside[i]) i,
    ].reduce((a, b) => a % n - a ~/ n >= b % n - b ~/ n ? a : b);
    final r = WorldPainter.landRect(const Size(600, 600), land, keep: right);
    expect(r.right, closeTo(600, 1e-9));
  });

  test('a tribe going to and fro between its camps leaves the land still', () {
    // The owner's fourth world, 2026-11-04 20:43: a land of 1.0 on its
    // own page, a tribe going between two camps near the left side, the
    // land shifting at each move while only the camp was kept.
    const size = Size(1000, 1000);
    final land = _world(aspect: 1.0).land;
    final n = land.size;
    int u(int i) => i % n - i ~/ n;
    int v(int i) => i % n + i ~/ n - (n - 1);
    int at(int wantU) => [
      for (var i = 0; i < n * n; i++)
        if (land.inside[i] && u(i) == wantU) i,
    ].reduce((a, b) => v(a).abs() <= v(b).abs() ? a : b);
    final uMost = [
      for (var i = 0; i < n * n; i++)
        if (land.inside[i]) -u(i),
    ].reduce(math.max);
    final outer = at(-uMost + 4), inner = at(-uMost + 12);
    Rect rect(int keep, [List<int> also = const []]) => WorldPainter.landRect(
      size,
      land,
      pastEdge: true,
      keep: keep,
      alsoKeep: also,
    );
    // Kept alone, each camp has the land where the other has it not.
    expect(rect(outer), isNot(rect(inner)));
    // Kept with the camp it came from, the land stays where it was.
    expect(rect(inner, [outer]), rect(outer, [inner]));
    expect(rect(inner, [outer]), rect(outer));
    // A camp that does not fit on the page with the one kept is let go.
    final far = at(uMost - 4);
    expect(rect(outer, [far]), rect(outer));
    expect(rect(outer, [far, inner]), rect(outer, [inner]));
  });

  test('every land runs past the page but the islands in their sea', () {
    // The islands stand in a sea that takes the outermost cells at the
    // left and the right; every other land reaches them.
    for (final p in Preset.values) {
      for (final water in Amount.values) {
        final c = StartConditions(
          preset: p,
          water: water,
          ores: StartConditions.of(p).ores,
        );
        final land = World.create(c, 1).land;
        final n = land.size;
        var across = 0;
        for (var i = 0; i < n * n; i++) {
          if (land.inside[i]) across = math.max(across, (i % n - i ~/ n).abs());
        }
        final reaches = [
          for (var i = 0; i < n * n; i++)
            if (land.inside[i] &&
                (i % n - i ~/ n).abs() == across &&
                land.water[i] != Water.sea)
              i,
        ].isNotEmpty;
        final why = '${p.name} ${water.name}';
        expect(WorldPainter.runsPastPage(c), reaches, reason: why);
        expect(
          reaches,
          !{Preset.archipelago, Preset.volcanicIsland}.contains(p),
          reason: why,
        );
      }
    }
  });

  test('a land running past the page is a little larger, its shape kept', () {
    for (final cells in [WorldLand.baseSize, WorldLand.newSize]) {
      for (final aspect in [0.6, 1.6, 3.0]) {
        final land = _world(aspect: aspect, size: cells).land;
        for (final size in const [
          Size(800, 500),
          Size(500, 500),
          Size(320, 900),
          Size(1200, 300),
        ]) {
          final cover = WorldPainter.landRect(size, land);
          final past = WorldPainter.landRect(size, land, pastEdge: true);
          final why = '$cells $aspect $size';
          expect(past.width / past.height, closeTo(aspect, 1e-9), reason: why);
          expect(past.width, greaterThanOrEqualTo(cover.width), reason: why);
          // A little: under a seventh larger, on the smallest map.
          expect(past.width, lessThan(cover.width * 1.15), reason: why);
          // Low summits may shift the frame down by up to a cell and a half.
          final cell = 12 * past.width / (2 * land.ra * 12);
          final lower = past.center - cover.center;
          expect(lower.dx, closeTo(0, 1e-9), reason: why);
          expect(lower.dy, inInclusiveRange(-1e-9, 1.5 * cell), reason: why);
        }
      }
    }
  });

  test('the front row stands no higher than the painter allows for', () {
    // Through the whole genesis: the cells only ever rise.
    for (final p in Preset.values) {
      final w = World.create(StartConditions.of(p), 1, size: WorldLand.newSize);
      final front = _frontRow(w.land).cells;
      final allowed = WorldPainter.frontHeight(w.land);
      var highest = 0.0;
      while (true) {
        for (final i in front) {
          highest = math.max(highest, shownHeight(w, i));
        }
        expect(
          highest,
          lessThanOrEqualTo(allowed),
          reason: '${p.name} ${w.tick}',
        );
        if (w.phase == WorldPhase.life) break;
        for (var k = 0; k < 97 && w.phase != WorldPhase.life; k++) {
          w.step();
        }
      }
    }
  });

  test('the front bound includes low summits after surface smoothing', () {
    for (final aspect in [0.6, 1.6, 3.0]) {
      final world = _world(aspect: aspect);
      while (world.phase != WorldPhase.life) {
        world.step();
      }
      final json = world.toJson();
      final data = json['land']! as Map<String, Object?>;
      final heights = List.filled(world.land.height.length, 4);
      heights[(world.land.size ~/ 2) * (world.land.size + 1)] = 1;
      data['height'] = heights;
      data['water'] = List.filled(world.land.height.length, 'none');
      final plateau = World.fromJson(json);
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      picture.of(plateau, Brightness.light, showForest: false);
      final allowed = WorldPainter.frontHeight(plateau.land);
      final front = _frontRow(plateau.land).cells;
      expect(
        front.any((i) => picture.recordedHeight(i) > shownHeight(plateau, i)),
        isTrue,
      );
      for (final i in front) {
        expect(picture.recordedHeight(i), lessThanOrEqualTo(allowed + 1e-9));
      }
    }
  });

  test('a sea along the bottom edge shows as much as one along the top', () {
    // The page hides no more of a sea along an edge than it does of a land
    // that keeps within the page, below as above, but where that would show
    // the map's edge: the painter holds back only as much as the front row
    // stands high, and the sea is flat.
    final sides = <int>{};
    final bad = <String>[];
    for (final p in [Preset.delta, Preset.tundra, Preset.drySubtropics]) {
      for (final cells in [WorldLand.baseSize, WorldLand.newSize]) {
        for (final aspect in [0.6, 1.0, 1.6, 3.0]) {
          for (final seed in [1, 2]) {
            final c = StartConditions.of(p);
            final land = World.create(
              c,
              seed,
              aspect: aspect,
              size: cells,
            ).land;
            final side = _seaSide(land);
            sides.add(side);
            for (final size in [
              Size(800, 800 / aspect),
              const Size(500, 500),
            ]) {
              final rect = WorldPainter.landRect(
                size,
                land,
                pastEdge: WorldPainter.runsPastPage(c),
              );
              final within = WorldPainter.landRect(size, land);
              final rows = _hiddenRows(land, size, rect, side);
              final most = math.max(0.0, _hiddenRows(land, size, within, side));
              if (rows > most + 1e-9) {
                bad.add(
                  '${p.name} $cells $aspect $seed $size '
                  '${side < 0 ? 'top' : 'bottom'}: '
                  '${rows.toStringAsFixed(2)} > ${most.toStringAsFixed(2)}',
                );
              }
            }
          }
        }
      }
    }
    expect(sides, {-1, 1});
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test("a land's edge lies past the page, cliffs and all", () {
    // Every point near the edges of the page shows the top of a cell or a
    // side between two cells of the map, never the page behind the map
    // nor a side of a cell facing off the map: at the map's every shape,
    // on a page of that shape and of others, on the map of a new world and
    // on the smaller one of the cards, of a land of mountains and of a
    // delta with its sea at the bottom. The cells stand flat, as they rise,
    // as the land grew them, all as high as the front row stands at the
    // end, or the top half flat and the bottom half that high, so the
    // sides at the bottom stand as tall as they can. Shapes between those
    // tried follow from the same reckoning of the painter.
    final bad = <String>[];
    for (final (preset, seed) in [(Preset.highlands, 1), (Preset.delta, 2)]) {
      for (final cells in [WorldLand.newSize, WorldLand.baseSize]) {
        for (final aspect in [0.6, 1.0, 1.6, 3.0]) {
          final w = World.create(
            StartConditions.of(preset),
            seed,
            aspect: aspect,
            size: cells,
          );
          final land = w.land;
          final n = land.size;
          if (preset == Preset.delta) expect(_seaSide(land), 1);
          while (w.tick < World.riseTicks ~/ 2) {
            w.step();
          }
          final rising = [
            for (var i = 0; i < n * n; i++)
              land.inside[i] ? shownHeight(w, i) : 0.0,
          ];
          while (w.phase != WorldPhase.life) {
            w.step();
          }
          var front = 0.0;
          for (final i in _frontRow(land).cells) {
            front = math.max(front, shownHeight(w, i));
          }
          final fields = <String, double Function(int)>{
            'flat': (_) => 0,
            'rising': (i) => rising[i],
            'grown': (i) => shownHeight(w, i),
            'high': (_) => front,
            'high below': (i) => i % n + i ~/ n > n - 1 ? front : 0,
          };
          final width = 800.0;
          for (final size in [
            Size(width, width / aspect),
            const Size(500, 500),
            aspect < 1 ? const Size(1200, 300) : const Size(320, 900),
          ]) {
            // The land in the middle, and moved as far as it goes to keep
            // a camp at each side.
            int u(int i) => i % n - i ~/ n;
            int v(int i) => i % n + i ~/ n;
            int most(int Function(int i) key) => [
              for (var i = 0; i < n * n; i++)
                if (land.inside[i]) i,
            ].reduce((a, b) => key(a) >= key(b) ? a : b);
            for (final keep in [
              null,
              most(u),
              most((i) => -u(i)),
              most(v),
              most((i) => -v(i)),
            ]) {
              final rect = WorldPainter.landRect(
                size,
                land,
                pastEdge: WorldPainter.runsPastPage(w.conditions),
                keep: keep,
              );
              for (final MapEntry(key: name, value: height) in fields.entries) {
                final miss = _edgeOnPage(land, height, size, rect);
                if (miss != null) {
                  bad.add(
                    '${preset.name} $cells $aspect $size $keep $name: $miss',
                  );
                }
              }
            }
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('repaints when the world changes and only then', () {
    final picture = WorldPicture();
    addTearDown(picture.dispose);
    final w = _world();
    WorldPainter painter({Brightness b = Brightness.dark}) =>
        WorldPainter(world: w, brightness: b, picture: picture);

    final first = painter();
    expect(painter().shouldRepaint(first), isFalse);
    expect(painter(b: Brightness.light).shouldRepaint(first), isTrue);
    w.step();
    expect(painter().shouldRepaint(first), isTrue);

    final grown = grownWorld();
    final lifePainter = WorldPainter(
      world: grown,
      brightness: Brightness.dark,
      picture: picture,
    );
    expect(lifePainter.shouldRepaint(first), isTrue, reason: 'another world');
    grown.step();
    final later = WorldPainter(
      world: grown,
      brightness: Brightness.dark,
      picture: picture,
    );
    // In life the land stays, but the animals walk on every tick.
    expect(later.shouldRepaint(lifePainter), isTrue, reason: 'life');
    final still = WorldPainter(
      world: grown,
      brightness: Brightness.dark,
      picture: picture,
    );
    expect(still.shouldRepaint(later), isFalse, reason: 'the same tick');
  });

  test('the picture is kept for one revision and freed when replaced', () {
    bool freed(WorldRows rows) => rows.pictures.every((p) => p.debugDisposed);
    final cache = WorldPicture();
    final w = _world();
    final first = cache.of(w, Brightness.dark);
    // A row for every sum of x and y; the corners of the map hold no cell
    // of the land.
    expect(first.length, 2 * w.land.size - 1);
    expect(first.ground, hasLength(first.length));
    expect(first.cover, hasLength(first.length));
    expect(first.ground.nonNulls, isNotEmpty);
    expect(cache.of(w, Brightness.dark), same(first));

    w.step();
    final second = cache.of(w, Brightness.dark);
    expect(second, isNot(same(first)));
    expect(freed(first), isTrue);

    final light = cache.of(w, Brightness.light);
    expect(light, isNot(same(second)));
    expect(freed(second), isTrue);

    // Another world at the same revision is another picture.
    final other = World.create(_forest, 4)..step();
    expect(other.revision, w.revision);
    final third = cache.of(other, Brightness.light);
    expect(third, isNot(same(light)));
    expect(freed(light), isTrue);

    // A living world keeps its rows while the animals walk.
    final grown = grownWorld();
    final rows = cache.of(grown, Brightness.light);
    for (var k = 0; k < 3 * Nature.ticksPerStep; k++) {
      grown.step();
    }
    expect(cache.of(grown, Brightness.light), same(rows));

    cache.dispose();
    expect(freed(rows), isTrue);
    expect(() => cache.of(w, Brightness.dark), throwsStateError);
  });

  testWidgets('grounded movement repeats a frame and resets with the world', (
    t,
  ) async {
    final w = grownWorld();
    final picture = WorldPicture();
    final fresh = WorldPicture();
    addTearDown(picture.dispose);
    addTearDown(fresh.dispose);
    const size = Size(640, 480);
    await t.runAsync(() async {
      for (var frame = 0; frame < 30; frame++) {
        w.step();
        await _record(w, picture, size);
      }
      final saved = jsonEncode(w.toJson());
      final first = await _record(w, picture, size);
      expect(await _record(w, picture, size), first);
      expect(jsonEncode(w.toJson()), saved);

      // Returning from another world starts new contacts, like a fresh view.
      await _record(grownWorld(), picture, size);
      expect(await _record(w, picture, size), await _record(w, fresh, size));
      expect(jsonEncode(w.toJson()), saved);
    });
  });

  test('water never stands above the land beside it', () {
    final high = <String>[];
    var hotSprings = 0;
    var craterLake = 0;
    for (final p in Preset.values) {
      final w = _lived(p);
      final land = w.land;
      for (var i = 0; i < land.water.length; i++) {
        final water = land.water[i];
        if (!land.inside[i] || water == Water.none) continue;
        for (final k in _sides(land, i)) {
          if (land.water[k] != Water.none) continue;
          if (water == Water.hotSpring) hotSprings++;
          if (p == Preset.volcanicIsland &&
              water == Water.lake &&
              land.height[i] > 0) {
            craterLake++;
          }
          final h = shownHeight(w, i);
          final bank = shownHeight(w, k);
          if (h > bank + 1e-9) {
            high.add('${p.name}: ${water.name} $i at $h beside $k at $bank');
          }
        }
      }
    }
    expect(high, isEmpty, reason: '${high.length} cells');
    expect(hotSprings, greaterThan(0), reason: 'hot springs checked');
    expect(craterLake, greaterThan(0), reason: 'the crater lake checked');
  });

  for (final (preset, ground, snow, darker) in [
    (Preset.midlands, Ground.meadow, false, true),
    (Preset.taiga, Ground.meadow, false, false),
    (Preset.midlands, Ground.meadow, true, false),
    (Preset.midlands, Ground.rock, false, false),
    (Preset.midlands, Ground.sand, false, false),
  ]) {
    testWidgets('height shades ${preset.name} ${ground.name} snow=$snow', (
      t,
    ) async {
      final original = _lived(preset, size: WorldLand.baseSize);
      final levels = <double>[];
      for (final height in [1, 2, 3]) {
        final json =
            jsonDecode(jsonEncode(original.toJson())) as Map<String, Object?>;
        final data = json['land']! as Map<String, Object?>;
        final count = original.land.height.length;
        data['height'] = List.filled(count, height);
        data['ground'] = List.filled(count, ground.name);
        data['water'] = List.filled(count, Water.none.name);
        data['snow'] = List.filled(count, snow);
        data['tree'] = List<Object?>.filled(count, null);
        data['fruit'] = List.filled(count, 0.0);
        final world = World.fromJson(json);
        world.nature.forest.tree.fillRange(0, count, null);
        final picture = WorldPicture();
        try {
          final rows = picture.of(world, Brightness.light);
          final center = world.land.size ~/ 2;
          final cy = (center * 2 - (world.land.size - 1)) * 6 - height * 4;
          const size = Size(48, 24);
          final pixels = await _drawn(t, size, (canvas) {
            canvas.translate(24, 12 - cy.toDouble());
            for (final row in rows.ground.nonNulls) {
              canvas.drawPicture(row);
            }
          });
          levels.add(_lab(_argbAt(pixels, size, const Offset(24, 12))).$1);
        } finally {
          picture.dispose();
        }
      }
      for (var i = 1; i < levels.length; i++) {
        expect(
          levels[i],
          darker ? lessThan(levels[i - 1]) : greaterThan(levels[i - 1]),
          reason: 'surface lightness from steps 1 to 3: $levels',
        );
      }
    });
  }

  test('every preset has its own meadow', () {
    for (final b in Brightness.values) {
      final colors = {for (final p in Preset.values) p: meadowColor(p, b)};
      expect(colors.values.toSet(), hasLength(Preset.values.length));
      var nearest = double.infinity;
      for (final p in Preset.values) {
        for (final q in Preset.values.skip(p.index + 1)) {
          final d = _deltaE(colors[p]!, colors[q]!);
          expect(d, greaterThan(10), reason: '${b.name} ${p.name} ${q.name}');
          nearest = math.min(nearest, d);
        }
      }
      // ignore: avoid_print
      print('nearest meadows, ${b.name}: ΔE ${nearest.toStringAsFixed(1)}');
    }
  });

  testWidgets('every kind of tree has a sign of its own', (t) async {
    final signs = <Tree, List<int>>{};
    await t.runAsync(() async {
      for (final tree in Tree.values) {
        final recorder = ui.PictureRecorder();
        paintTreeSign(
          Canvas(recorder),
          tree,
          const Offset(16, 24),
          Brightness.light,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(32, 32);
        final bytes = await image.toByteData();
        signs[tree] = bytes!.buffer.asUint8List().toList();
        image.dispose();
        picture.dispose();
      }
    });
    for (final a in Tree.values) {
      expect(signs[a]!.any((v) => v != 0), isTrue, reason: '${a.name} blank');
      for (final b in Tree.values.skip(a.index + 1)) {
        expect(
          listEquals(signs[a], signs[b]),
          isFalse,
          reason: '${a.name} looks like ${b.name}',
        );
      }
    }
  });

  test('trees stand on the hummocks of a marsh', () {
    final w = _lived(Preset.marsh, size: WorldLand.baseSize);
    final land = w.land;
    final canvas = TestRecordingCanvas();
    var marshTrees = 0;
    for (var i = 0; i < land.inside.length; i++) {
      if (!land.inside[i] || land.water[i] != Water.marsh) continue;
      // A seed of this year is not seen yet.
      if (w.nature.forest.tree[i] == null || w.nature.forest.age[i] == 0) {
        continue;
      }
      marshTrees++;
      canvas.invocations.clear();
      paintCover(canvas, w, i, Brightness.light);
      expect(canvas.invocations, isNotEmpty, reason: 'marsh cell $i');
    }
    expect(marshTrees, greaterThan(0));
  });

  test('no cell takes more than 30 draw commands', () {
    final canvas = TestRecordingCanvas();
    var most = 0;
    for (final p in Preset.values) {
      final w = _lived(p);
      for (var i = 0; i < w.land.inside.length; i++) {
        if (!w.land.inside[i]) continue;
        canvas.invocations.clear();
        paintCover(canvas, w, i, Brightness.light);
        final draws = canvas.invocations
            .where((c) => '${c.invocation.memberName}'.contains('"draw'))
            .length;
        expect(draws, lessThanOrEqualTo(30), reason: '${p.name} cell $i');
        most = math.max(most, draws);
      }
    }
    // ignore: avoid_print
    print('most draw commands on one cell: $most');
  });

  testWidgets('the land people ate is tinted only when asked, the less '
      'food left the deeper', (t) async {
    final w = World.create(StartConditions.of(Preset.broadleaf), 1);
    while (w.people.tribe == null && (w.year ?? 0) <= People.arriveYear + 1) {
      w.step();
    }
    final food = w.people.food!, fog = w.people.fog!;
    final camps = {for (final tribe in w.people.tribes) tribe.camp};
    final n = w.land.size;
    final open = [
      for (var i = 0; i < n * n; i++)
        if (w.land.inside[i] &&
            fog.isSeen(i) &&
            !camps.contains(i) &&
            food.most(Food.roots, i) > 0 &&
            !food.eatenCells.contains(i))
          i,
    ];
    // The nearest such cell to the camp the map keeps on the page.
    final camp = w.people.tribe!.camp;
    int far(int k) => (k % n - camp % n).abs() + (k ~/ n - camp ~/ n).abs();
    final i = open.reduce((a, b) => far(a) <= far(b) ? a : b);
    const size = Size(800, 500);
    Future<Uint8List> draw({required bool showFood}) async {
      final picture = WorldPicture();
      final recorder = ui.PictureRecorder();
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: picture,
        showFood: showFood,
        animateAnimals: false,
      ).paint(Canvas(recorder), size);
      final drawn = recorder.endRecording();
      final image = await drawn.toImage(800, 500);
      final bytes = (await image.toByteData())!.buffer.asUint8List();
      image.dispose();
      drawn.dispose();
      picture.dispose();
      return bytes;
    }

    late Uint8List plain, whole, half, bare, hiddenBare;
    await t.runAsync(() async {
      plain = await draw(showFood: false);
      whole = await draw(showFood: true);
      food.take(Food.roots, i, food.most(Food.roots, i) / 2);
      half = await draw(showFood: true);
      for (final f in Food.values) {
        if (f.stocked) food.take(f, i, 1e9);
      }
      bare = await draw(showFood: true);
      expect(await draw(showFood: false), plain, reason: 'asked not to');
      fog.seen[i] = 0;
      hiddenBare = await draw(showFood: true);
    });
    final x = i % n, y = i ~/ n;
    final middle = _onPage(
      w,
      size,
      (x - y) * 12.0,
      (x + y - (n - 1)) * 6.0 - shownHeight(w, i) * 4,
    );
    // Over the middle of the cell, the deeper the browner: less blue.
    int blue(Uint8List rgba) => _argbAt(rgba, size, middle) & 0xFF;
    expect(blue(half), lessThan(blue(whole)));
    expect(blue(bare), lessThan(blue(half)));
    expect(hiddenBare, isNot(bare), reason: 'under the fog it is not drawn');
    // Only the cell changed.
    for (var o = 0; o < bare.length; o += 4) {
      if (bare[o] == whole[o] && bare[o + 2] == whole[o + 2]) continue;
      final at = Offset((o ~/ 4) % 800 + 0.5, (o ~/ 4) ~/ 800 + 0.5);
      expect((at - middle).distance, lessThan(30), reason: '$at');
    }
  });

  group('people', () {
    test('people face the new direction immediately without a turn clip', () {
      final w = grownWorld();
      final (x, y) = _clearing(w);
      final p = _man(x + .5, y + .5);
      final tribe = _tribe([p], y * w.land.size + x);
      w.people.tribe = tribe;
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      void draw() {
        final rec = ui.PictureRecorder();
        WorldPainter(
          world: w,
          brightness: Brightness.light,
          picture: picture,
        ).paint(Canvas(rec), _big);
        rec.endRecording().dispose();
      }

      draw();
      final gait = picture.personGaitOf(p)!;
      final headings = <double>[];
      var turning = false;
      for (var i = 1; i <= 90; i++) {
        w.people.tribe = null;
        w.step();
        w.step();
        // Isolate the rendering of a turn from decisions of the tribe.
        w.people.tribe = tribe;
        p.x = p.px = x + .5;
        p.y = p.py = y + .5;
        p.dir = 1;
        draw();
        headings.add(gait.heading);
        final pose = gait
            .at(
              map: Offset(p.x, p.y),
              ground: Offset.zero,
              seconds: w.tick / World.ticksPerSecond,
              moving: false,
              dir: p.dir,
            )
            .motion!;
        turning |= pose.state == PersonMotionState.turn;
      }
      expect(turning, isFalse);
      expect(headings, everyElement(closeTo(math.pi / 2, 1e-8)));
    });

    test('person gait belongs to the picture, not to the saved world', () {
      final w = grownWorld();
      final (x, y) = _clearing(w);
      final p = _man(x + .5, y + .5);
      w.people.tribe = _tribe([p], y * w.land.size + x);
      final picture = WorldPicture();
      void draw(World world) {
        final rec = ui.PictureRecorder();
        WorldPainter(
          world: world,
          brightness: Brightness.light,
          picture: picture,
        ).paint(Canvas(rec), _big);
        rec.endRecording().dispose();
      }

      final before = jsonEncode(w.toJson());
      draw(w);
      final gait = picture.personGaitOf(p);
      expect(gait, isNotNull);
      draw(w);
      expect(picture.personGaitOf(p), same(gait));
      expect(jsonEncode(w.toJson()), before);
      w.people.tribe!.people.clear();
      draw(w);
      expect(picture.personGaitOf(p), isNull);
      w.people.tribe!.people.add(p);
      draw(w);
      expect(picture.personGaitOf(p), isNot(same(gait)));
      final restored = World.fromJson(
        jsonDecode(before) as Map<String, Object?>,
      );
      final replacement = picture.personGaitOf(p);
      draw(restored);
      expect(picture.personGaitOf(p), isNot(same(replacement)));
      picture.dispose();
      expect(picture.personGaitOf(p), isNull);
    });

    test(
      'a grown person is taller than a roe deer and smaller than a red deer',
      () {
        final deer = AnimalExtent.of(Species.roeDeer, young: false);
        final grown = AnimalExtent.person(child: false);
        expect(grown.top, lessThan(deer.top));
        expect(
          grown.top,
          greaterThan(AnimalExtent.of(Species.redDeer, young: false).top),
        );
        expect(AnimalExtent.person(child: true).top, greaterThan(grown.top));
        expect(grown, isNot(AnimalExtent.whole));
      },
    );

    testWidgets('a patch of grass lies under the feet of a person on it', (
      t,
    ) async {
      // The patch lies flat on the ground: drawn over all that stood
      // behind its cell's middle, it hid the legs of a person there.
      double hash(int i, int salt) {
        var h = (i * 0x9E3779B1 + salt * 0x85EBCA6B) & 0xFFFFFFFF;
        h = ((h ^ (h >> 16)) * 0x7FEB352D) & 0xFFFFFFFF;
        h = ((h ^ (h >> 15)) * 0x846CA68B) & 0xFFFFFFFF;
        h ^= h >> 16;
        return h / 0x100000000;
      }

      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 6) * n + x0 + 6;
      w.people.tribe = _tribe([], camp);
      final empty = await _pixels(t, w, _big);
      // The pixels the person changes, standing a little behind the
      // middle of cell (x, y).
      Future<int> shown(int x, int y) async {
        w.people.tribe = _tribe([_man(x + .35, y + .35)], camp);
        final a = await _pixels(t, w, _big);
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - empty[k]).abs() +
                  (a[k + 1] - empty[k + 1]).abs() +
                  (a[k + 2] - empty[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      // The patch's draw is the cell's own (`_meadowDetail`); the cells
      // nearest the camp, which the tribe sees.
      (int, int)? patch, plain;
      for (var d = 6; d >= 1 && (patch == null || plain == null); d--) {
        for (var dx = 0; dx <= d; dx++) {
          final x = x0 + dx, y = y0 + d - dx;
          if (dx > 3 || d - dx > 3) continue;
          final s = hash(y * n + x, 91);
          if (s < .18) patch ??= (x, y);
          if (s > .2 && s < .76) plain ??= (x, y);
        }
      }
      expect(patch, isNotNull);
      expect(plain, isNotNull);
      final open = await shown(plain!.$1, plain.$2);
      final onPatch = await shown(patch!.$1, patch.$2);
      expect(open, greaterThan(300));
      expect(
        onPatch,
        greaterThan(open - 6),
        reason: 'on the patch $onPatch pixels, on plain meadow $open',
      );
    });

    testWidgets('dwellings stand at the camp and where one was, not under '
        'the fog', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      final left = (y0 + 3) * n + x0 + 3;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      Dwelling dwelling(int cell, Frame frame, {int tribe = 0}) => Dwelling(
        cell: cell,
        tribe: tribe,
        frame: frame,
        done: 1,
        builtYear: 1,
      );
      final bare = await _pixels(t, w, _big);
      w.people.dwellings.addAll([
        dwelling(camp, Frame.poles),
        dwelling(camp, Frame.poles),
        dwelling(camp, Frame.bones),
      ]);
      final housed = await _pixels(t, w, _big);
      expect(changed(housed, bare), greaterThan(100), reason: 'at the camp');

      w.people.dwellings.add(
        dwelling(left, Frame.poles, tribe: 7)..leftYear = 3,
      );
      final abandoned = await _pixels(t, w, _big);
      expect(
        changed(abandoned, housed),
        greaterThan(20),
        reason: 'one left where no camp is',
      );

      final fog = Fog.covered(n * n);
      w.people.fog = fog;
      final fogged = await _pixels(t, w, _big);
      w.people.dwellings.removeLast();
      final foggedBare = await _pixels(t, w, _big);
      expect(changed(fogged, foggedBare), 0, reason: 'under the fog');
    });

    testWidgets('a settlement lies trodden on its land, not under the fog', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      // The tribe away: the settlement's own cell has no camp on it.
      w.people.tribe = _tribe([], (y0 + 4) * n + x0 + 4);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final bare = await _pixels(t, w, _big);
      final s = Settlement(
        cell: camp,
        tribe: 0,
        name: 'Аба',
        founded: 1,
        lived: 1,
      );
      w.people.settlements.add(s);
      final home = await _pixels(t, w, _big);
      final one = changed(home, bare);
      expect(one, greaterThan(40), reason: 'its own cell');
      s.land.addAll([camp + 1, camp + n]);
      final grown = await _pixels(t, w, _big);
      expect(
        changed(grown, home),
        greaterThan(one),
        reason: 'two cells of its land',
      );

      w.people.fog = Fog.covered(n * n);
      final fogged = await _pixels(t, w, _big);
      w.people.settlements.clear();
      final foggedBare = await _pixels(t, w, _big);
      expect(changed(fogged, foggedBare), 0, reason: 'under the fog');
    });

    testWidgets('a settlement lies trodden on no water and no lava', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      w.people.tribe = _tribe([], (y0 + 4) * n + x0 + 4);
      final wet = [
        for (var i = 0; i < n * n; i++)
          if (w.land.water[i] != Water.none) i,
      ];
      expect(wet, isNotEmpty);
      final lava = (y0 + 1) * n + x0 + 1;
      w.nature.forest.lava[lava] = 1;
      final bare = await _pixels(t, w, _big);
      w.people.settlements.add(
        Settlement(
          cell: wet.first,
          tribe: 0,
          name: 'Аба',
          founded: 1,
          lived: 1,
          land: [lava],
        ),
      );
      final settled = await _pixels(t, w, _big);
      var changed = 0;
      for (var k = 0; k < bare.length; k += 4) {
        if ((bare[k] - settled[k]).abs() +
                (bare[k + 1] - settled[k + 1]).abs() +
                (bare[k + 2] - settled[k + 2]).abs() >
            12) {
          changed++;
        }
      }
      expect(changed, 0);
    });

    testWidgets('a fenced settlement stands in a palisade along its edge', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      w.people.tribe = _tribe([], (y0 + 4) * n + x0 + 4);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final s = Settlement(
        cell: camp,
        tribe: 0,
        name: 'Аба',
        founded: 1,
        lived: 1,
        land: [camp + 1, camp + n],
      );
      w.people.settlements.add(s);
      final open = await _pixels(t, w, _big);
      s.fenced.addAll(s.land);
      final fenced = await _pixels(t, w, _big);
      expect(changed(fenced, open), greaterThan(30), reason: 'the palisade');

      w.people.fog = Fog.covered(n * n);
      final fogged = await _pixels(t, w, _big);
      s.fenced.clear();
      final foggedOpen = await _pixels(t, w, _big);
      expect(changed(fogged, foggedOpen), 0, reason: 'under the fog');
    });

    testWidgets('no palisade stands on water or lava', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      w.people.tribe = _tribe([], (y0 + 4) * n + x0 + 4);
      final wet = [
        for (var i = 0; i < n * n; i++)
          if (w.land.water[i] != Water.none) i,
      ];
      expect(wet, isNotEmpty);
      final lava = (y0 + 1) * n + x0 + 1;
      w.nature.forest.lava[lava] = 1;
      final s = Settlement(
        cell: wet.first,
        tribe: 0,
        name: 'Аба',
        founded: 1,
        lived: 1,
        land: [lava, wet.last],
      );
      w.people.settlements.add(s);
      final open = await _pixels(t, w, _big);
      s.fenced.addAll(s.land);
      final fenced = await _pixels(t, w, _big);
      var changed = 0;
      for (var k = 0; k < open.length; k += 4) {
        if ((open[k] - fenced[k]).abs() +
                (open[k + 1] - fenced[k + 1]).abs() +
                (open[k + 2] - fenced[k + 2]).abs() >
            12) {
          changed++;
        }
      }
      expect(changed, 0);
    });

    testWidgets('a well, a pit and a dry pit show apart, at a camp too, and '
        'not under the fog', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      final at = (y0 + 3) * n + x0 + 3;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final bare = await _pixels(t, w, _big);
      final shown = <Pit, Uint8List>{};
      for (final pit in Pit.values) {
        w.people.wells
          ..clear()
          ..add(Well(cell: at, tribe: 0, state: pit, work: 5));
        shown[pit] = await _pixels(t, w, _big);
        expect(changed(shown[pit]!, bare), greaterThan(10), reason: '$pit');
      }
      expect(changed(shown[Pit.water]!, shown[Pit.digging]!), greaterThan(3));
      expect(changed(shown[Pit.water]!, shown[Pit.dry]!), greaterThan(3));
      expect(changed(shown[Pit.digging]!, shown[Pit.dry]!), greaterThan(3));

      w.people.wells
        ..clear()
        ..add(Well(cell: camp, tribe: 0, state: Pit.water));
      final atCamp = await _pixels(t, w, _big);
      expect(changed(atCamp, bare), greaterThan(10), reason: 'at the camp');

      w.people.wells
        ..clear()
        ..add(Well(cell: at, tribe: 0, state: Pit.water));
      w.people.fog = Fog.covered(n * n);
      final fogged = await _pixels(t, w, _big);
      w.people.wells.clear();
      final foggedBare = await _pixels(t, w, _big);
      expect(changed(fogged, foggedBare), 0, reason: 'under the fog');
    });

    testWidgets('a ford shows across its river cell, a ready raft on the '
        'water at its near landing, an unready one as poles ashore, and the '
        'raft not under the fog', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (ford, step) = _fordSite(w);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      // Under the fog nothing of the land shows but the fords, as water
      // does: their stones are the only grey of the page.
      final bare = await _pixels(t, w, _big);
      w.people.fog = Fog.covered(n * n);
      final foggedBare = await _pixels(t, w, _big);
      int stones(Uint8List a) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if (a[k] == 0x9C && a[k + 1] == 0x95 && a[k + 2] == 0x8C) c++;
        }
        return c;
      }

      expect(stones(foggedBare), greaterThan(5), reason: 'a ford');
      expect(stones(bare), greaterThan(5), reason: 'a ford in the open');
      w.people.fog = null;

      Future<Uint8List> raft(bool ready) async {
        w.people.crossings
          ..clear()
          ..add(
            Ferry(near: ford - step, far: ford + step, tribe: 0, ready: ready),
          );
        w.people.crossingsChanged();
        return _pixels(t, w, _big);
      }

      final tied = await raft(true);
      final poles = await raft(false);
      expect(changed(tied, bare), greaterThan(10), reason: 'a ready raft');
      expect(changed(poles, bare), greaterThan(10), reason: 'poles');
      expect(changed(tied, poles), greaterThan(10), reason: 'apart');
      for (final ready in [true, false]) {
        await raft(ready);
        w.people.fog = Fog.covered(n * n);
        final under = await _pixels(t, w, _big);
        w.people.crossings.clear();
        w.people.crossingsChanged();
        final none = await _pixels(t, w, _big);
        expect(changed(under, none), 0, reason: 'fog, ready $ready');
        w.people.fog = null;
      }
    });

    testWidgets('a raft going over leaves a wake, one lying by a landing '
        'none, whichever way it is set to go', (t) async {
      final w = grownWorld();
      final (ford, step) = _fordSite(w);
      // Drawn where it was before the step.
      expect(w.stepFraction, 0);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      Future<Uint8List> raft(double was, double at, int heading) {
        w.people.crossings
          ..clear()
          ..add(
            Ferry(
              near: ford - step,
              far: ford + step,
              tribe: 0,
              ready: true,
              at: at,
              heading: heading,
            )..was = was,
          );
        w.people.crossingsChanged();
        return _pixels(t, w, _big);
      }

      final lying = await raft(0, 0, 0);
      // Set to go over on the next step, it lies still on this one.
      expect(changed(await raft(0, 0, 1), lying), 0, reason: 'set to go');
      // Going, drawn where it lay: the wake is all that differs.
      expect(changed(await raft(0, 0.4, 1), lying), greaterThan(3));
      // Come to the far landing on this step, lying by it once it ends:
      // on the picture it is still on its way.
      final still = await raft(0.6, 0.6, 0);
      expect(changed(await raft(0.6, 1, 0), still), greaterThan(3));
      // Back to the near landing, the wake on the other side of it.
      final back = await raft(0.6, 0.2, -1);
      final over = await raft(0.6, 1, 1);
      expect(changed(back, still), greaterThan(3));
      expect(changed(back, over), greaterThan(3), reason: 'behind it');
    });

    test('a person wades in a river and at a ford, not on a ready raft', () {
      final w = grownWorld();
      final (ford, step) = _fordSite(w);
      expect(personWades(w, ford), isTrue, reason: 'a ford');
      expect(personWades(w, ford - step), isFalse, reason: 'the bank');
      w.people.crossings.add(
        Ferry(near: ford - step, far: ford + step, tribe: 0),
      );
      w.people.crossingsChanged();
      expect(personWades(w, ford), isTrue, reason: 'poles ashore');
      w.people.crossings.single.ready = true;
      w.people.crossingsChanged();
      expect(personWades(w, ford), isFalse, reason: 'a ready raft');
    });

    testWidgets('a quarry and worked-out rock show apart, not as the bare '
        'ground, and not under the fog', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      final at = (y0 + 3) * n + x0 + 3;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final bare = await _pixels(t, w, _big);
      w.people.quarries.add(Quarry(cell: at, taken: 3));
      final quarry = await _pixels(t, w, _big);
      expect(changed(quarry, bare), greaterThan(10), reason: 'a quarry');
      w.people.quarries.clear();
      w.people.worked.add(at);
      final worked = await _pixels(t, w, _big);
      expect(changed(worked, bare), greaterThan(10), reason: 'worked out');
      expect(changed(quarry, worked), greaterThan(3));

      // A quarry nobody broke stone at yet is a place chosen, not a scar.
      w.people.worked.clear();
      w.people.quarries.add(Quarry(cell: at));
      final chosen = await _pixels(t, w, _big);
      expect(changed(chosen, bare), 0, reason: 'nothing broken yet');
      w.people.quarries.clear();

      w.people.quarries.add(Quarry(cell: at, work: People.quarryBout));
      w.people.worked.add(at - 1);
      w.people.fog = Fog.covered(n * n);
      final fogged = await _pixels(t, w, _big);
      w.people.quarries.clear();
      w.people.worked.clear();
      final foggedBare = await _pixels(t, w, _big);
      expect(changed(fogged, foggedBare), 0, reason: 'under the fog');
    });

    testWidgets('a quarry at a camp lies aside, its hearth in sight', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 2) * n + x0 + 2;
      final tribe = _tribe([], camp)
        ..knowledge.add(const Known(Knowing.fire, year: 1));
      w.people.tribe = tribe;
      final x = camp % n, y = camp ~/ n;
      final hearth = _onPage(
        w,
        _big,
        (x - y) * 12,
        (x + y + 1 - n) * 6 - shownHeight(w, camp) * 4,
      );
      final cold = await _pixels(t, w, _big);
      w.people.quarries.add(Quarry(cell: camp, taken: 1));
      final quarried = await _pixels(t, w, _big);
      var changed = 0;
      for (var k = 0; k < cold.length; k += 4) {
        if ((cold[k] - quarried[k]).abs() +
                (cold[k + 1] - quarried[k + 1]).abs() +
                (cold[k + 2] - quarried[k + 2]).abs() >
            12) {
          changed++;
        }
      }
      expect(changed, greaterThan(10), reason: 'the quarry is drawn');
      expect(
        _deltaE(_argbAt(quarried, _big, hearth), _argbAt(cold, _big, hearth)),
        lessThan(8),
        reason: 'the ash of the hearth',
      );
    });

    testWidgets('a house of stone shows apart from a hut and from bone', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final shown = <Frame, Uint8List>{};
      for (final frame in Frame.values) {
        w.people.dwellings
          ..clear()
          ..add(
            Dwelling(cell: camp, tribe: 0, frame: frame, done: 1, builtYear: 1),
          );
        shown[frame] = await _pixels(t, w, _big);
      }
      expect(
        changed(shown[Frame.stone]!, shown[Frame.poles]!),
        greaterThan(10),
      );
      expect(
        changed(shown[Frame.stone]!, shown[Frame.bones]!),
        greaterThan(10),
      );
      w.people.dwellings.single.leftYear = 1;
      final left = await _pixels(t, w, _big);
      expect(
        changed(left, shown[Frame.stone]!),
        greaterThan(3),
        reason: 'left',
      );
    });

    testWidgets('a house of stone roofed with poles shows apart from one '
        'under a hide and from a hut; its walls rise before its poles', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      Future<Uint8List> shown(
        Frame frame, {
        double done = 1,
        bool poles = false,
      }) {
        w.people.dwellings
          ..clear()
          ..add(
            Dwelling(
              cell: camp,
              tribe: 0,
              frame: frame,
              done: done,
              builtYear: 1,
              poleRoof: poles,
            ),
          );
        return _pixels(t, w, _big);
      }

      final poles = await shown(Frame.stone, poles: true);
      final hide = await shown(Frame.stone);
      final hut = await shown(Frame.poles);
      expect(changed(poles, hide), greaterThan(10), reason: 'hide');
      expect(changed(poles, hut), greaterThan(10), reason: 'hut');
      // Built: half the walls, the walls whole, the poles going up.
      const walls =
          People.stoneTrips / (People.stoneTrips + People.stoneRoofTrips);
      final half = await shown(Frame.stone, done: walls / 2, poles: true);
      final up = await shown(Frame.stone, done: walls, poles: true);
      final roofing = await shown(
        Frame.stone,
        done: (1 + walls) / 2,
        poles: true,
      );
      expect(changed(up, half), greaterThan(3), reason: 'the wall whole');
      expect(changed(roofing, up), greaterThan(3), reason: 'poles going up');
      expect(changed(poles, roofing), greaterThan(3), reason: 'thatched');
      // Left, the wall alone, as a house under a hide left.
      w.people.dwellings.single
        ..done = 1
        ..leftYear = 1;
      final left = await _pixels(t, w, _big);
      w.people.dwellings.single.poleRoof = false;
      expect(changed(left, await _pixels(t, w, _big)), 0, reason: 'left');
    });

    testWidgets('a tree in front of a well stands over it', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final at = (y0 + 1) * n + x0 + 1;
      w.people.tribe = _tribe([], (y0 + 4) * n + x0 + 4);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      Future<int> shows() async {
        final without = await _pixels(t, w, _big);
        w.people.wells.add(Well(cell: at, tribe: 0, state: Pit.water));
        final withIt = await _pixels(t, w, _big);
        w.people.wells.clear();
        return changed(withIt, without);
      }

      final open = await shows();
      _oak(w, (y0 + 2) * n + x0 + 2);
      final behind = await shows();
      expect(open, greaterThan(10));
      expect(behind, lessThan(open), reason: 'the oak hides some of it');
    });

    testWidgets('a tree in front of a dwelling stands over it', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      w.people.tribe = _tribe([], camp);
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      // Three round the hearth: two of them stand in front of it.
      final huts = [
        for (var k = 0; k < 3; k++)
          Dwelling(
            cell: camp,
            tribe: 0,
            frame: Frame.bones,
            done: 1,
            builtYear: 1,
          ),
      ];
      Future<int> shows() async {
        final without = await _pixels(t, w, _big);
        w.people.dwellings.addAll(huts);
        final withIt = await _pixels(t, w, _big);
        w.people.dwellings.clear();
        return changed(withIt, without);
      }

      final open = await shows();
      _oak(w, (y0 + 2) * n + x0 + 2);
      final behind = await shows();
      expect(open, greaterThan(40));
      expect(behind, lessThan(open), reason: 'the oak hides some of it');
    });

    testWidgets('a builder walking home carries the poles', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x0, y0) = _clearing(w);
      final camp = (y0 + 1) * n + x0 + 1;
      final man = _man(x0 + 3.5, y0 + 3.5)
        ..task = Task.build
        ..tx = x0 + 1.5
        ..ty = y0 + 1.5;
      w.people.tribe = _tribe([man], camp);
      final laden = await _pixels(t, w, _big);
      man.task = Task.home;
      final plain = await _pixels(t, w, _big);
      var changed = 0;
      for (var k = 0; k < laden.length; k += 4) {
        if (laden[k] != plain[k] ||
            laden[k + 1] != plain[k + 1] ||
            laden[k + 2] != plain[k + 2]) {
          changed++;
        }
      }
      expect(changed, greaterThan(10));
    });

    testWidgets('a person stands where the tribe is, and a tree in front '
        'hides them', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      // As for the deer: the tree on the cell beside, a row nearer.
      final (x, y) = _clearing(w, also: (x, y) => (y * n + x + 1) % 3 != 0);
      final man = _man(x + 0.9, y + 0.6);
      final tribe = _tribe([man], (y + 3) * n + x + 3);
      final body = _tunicOf(w, man, shownHeight(w, y * n + x));
      w.people.tribe = _tribe([], tribe.camp);
      final empty = await _pixels(t, w, _big);
      w.people.tribe = tribe;
      final open = await _pixels(t, w, _big);
      final bodyOnPage = _onPage(w, _big, body.dx, body.dy);
      expect(
        _deltaE(
          _argbAt(open, _big, bodyOnPage),
          _argbAt(empty, _big, bodyOnPage),
        ),
        greaterThan(20),
        reason: 'open',
      );

      _oak(w, y * n + x + 1);
      for (final (page, b) in [
        (_big, Brightness.light),
        (_big, Brightness.dark),
        (_big * 2, Brightness.light),
      ]) {
        final at = _onPage(w, page, body.dx, body.dy);
        // The same camp, no one at it: the page keeps it as it does.
        w.people.tribe = _tribe([], tribe.camp);
        final tree = await _pixels(t, w, page, brightness: b);
        w.people.tribe = tribe;
        final rgba = await _pixels(t, w, page, brightness: b);
        expect(
          _deltaE(_argbAt(rgba, page, at), _argbAt(tree, page, at)),
          lessThan(8),
          reason: '$page $b hidden body',
        );
      }
    });

    testWidgets('the shore lies under a person wading by it', (t) async {
      // The light edge of the water along a dry bank lies flat on it:
      // drawn over all that stood behind its cell's middle, it crossed a
      // person wading there.
      final w = _lived(Preset.marsh, size: WorldLand.baseSize);
      final land = w.land;
      final n = land.size;
      w.nature.wildlife.all.clear();
      bool lake(int i) =>
          land.inside[i] &&
          (land.water[i] == Water.lake || land.water[i] == Water.river);
      bool dry(int i) => land.inside[i] && land.water[i] == Water.none;
      final h = [for (var i = 0; i < n * n; i++) shownHeight(w, i)];
      // A lake cell no cell in front of which rises over it, with the
      // bank behind it dry ([bank]) or none of its four sides dry.
      bool fits(int i, {required bool bank}) {
        final x = i % n, y = i ~/ n;
        if (x < 3 || y < 3 || x > n - 4 || y > n - 4 || !lake(i)) {
          return false;
        }
        if ([i + 1, i + n, i + n + 1].any((k) => h[k] > h[i])) return false;
        final sides = [i - n, i + 1, i + n, i - 1];
        bool wet(int k) => land.inside[k] && !dry(k);
        return bank ? dry(i - n) && sides.skip(1).every(wet) : sides.every(wet);
      }

      final page = (Offset.zero & _big).deflate(60);
      Offset feetOn(int i) => _onPage(
        w,
        _big,
        (i % n - i ~/ n) * 12,
        (i % n + i ~/ n + 1 - n) * 6 - h[i] * 4,
      );
      final cells = [
        for (final bank in [true, false])
          [
            for (var i = 0; i < n * n; i++)
              if (fits(i, bank: bank) && page.contains(feetOn(i))) i,
          ].first,
      ];
      final f = w.nature.forest;
      for (final cell in cells) {
        for (var dy = -3; dy <= 3; dy++) {
          for (var dx = -3; dx <= 3; dx++) {
            final k = cell + dy * n + dx;
            f.tree[k] = null;
            f.dead[k] = 0;
            f.burn[k] = 0;
          }
        }
      }
      // The camp far from both, as near the middle as may be.
      int off(int i) =>
          (i % n - i ~/ n).abs() + (i % n + i ~/ n - (n - 1)).abs();
      final camp = [
        for (var i = 0; i < n * n; i++)
          if (land.inside[i] &&
              cells.every(
                (c) => (i % n - c % n).abs() + (i ~/ n - c ~/ n).abs() > 12,
              ))
            i,
      ].reduce((a, b) => off(b) < off(a) ? b : a);
      w.people.tribe = _tribe([], camp);
      final empty = await _pixels(t, w, _big);
      // The pixels a man changes, wading a little behind the middle of
      // [cell].
      Future<int> shown(int cell) async {
        w.people.tribe = _tribe([_man(cell % n + .3, cell ~/ n + .3)], camp);
        final a = await _pixels(t, w, _big);
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - empty[k]).abs() +
                  (a[k + 1] - empty[k + 1]).abs() +
                  (a[k + 2] - empty[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final byBank = await shown(cells[0]);
      final open = await shown(cells[1]);
      expect(open, greaterThan(150));
      // Of 368 in open water, the shore over him left 358 by the bank, and
      // the shore under him 362–363, as his standing feet fall.
      expect(
        byBank,
        greaterThan(open - 8),
        reason: 'by the bank $byBank pixels, in open water $open',
      );
    });

    testWidgets('a person in water wades in a ring of it, on land and in a '
        'marsh in none', (t) async {
      final w = _lived(Preset.marsh, size: WorldLand.baseSize);
      final land = w.land;
      final n = land.size;
      w.nature.wildlife.all.clear();
      // Where the man standing in the middle of cell [i] has his feet.
      Offset feetOn(int i) => Offset(
        (i % n - i ~/ n) * 12,
        (i % n + i ~/ n + 1 - n) * 6 - shownHeight(w, i) * 4,
      );
      // The near end of the ring's side on the page, away from the figure.
      Offset sideOf(int i) => _onPage(
        w,
        _big,
        feetOn(i).dx + PersonSigns.rippleWidth / 2 - 0.2,
        feetOn(i).dy,
      );
      // The cells in front of [i], which might rise over the feet.
      bool clear(int i) => [
        i + 1,
        i + n,
        i + n + 1,
      ].every((k) => land.inside[k] && shownHeight(w, k) <= shownHeight(w, i));
      final page = (Offset.zero & _big).deflate(40);
      w.people.tribe = null;
      // How far the pixel at the near end of the ring's side, away from
      // the figure, changes as a man comes to stand in the middle of a
      // cell of [water], no cell in front of it higher, no tree round it.
      Future<double> ringed(Water water) async {
        final cell = [
          for (var i = n; i < n * n - n - 1; i++)
            if (land.inside[i] &&
                land.water[i] == water &&
                clear(i) &&
                page.contains(sideOf(i)))
              i,
        ].first;
        final f = w.nature.forest;
        for (var dy = -3; dy <= 3; dy++) {
          for (var dx = -3; dx <= 3; dx++) {
            final k = cell + dy * n + dx;
            if (k < 0 || k >= n * n) continue;
            f.tree[k] = null;
            f.dead[k] = 0;
            f.burn[k] = 0;
          }
        }
        final man = _man(cell % n + 0.5, cell ~/ n + 0.5);
        // The camp far away, where it changes nothing near the feet, and
        // as near the middle as may be, where the page has it in view as
        // it lies; the page keeps it in both frames alike.
        int off(int i) =>
            (i % n - i ~/ n).abs() + (i % n + i ~/ n - (n - 1)).abs();
        final camp = [
          for (var i = 0; i < n * n; i++)
            if (land.inside[i] &&
                (i % n - cell % n).abs() + (i ~/ n - cell ~/ n).abs() > 12)
              i,
        ].reduce((a, b) => off(b) < off(a) ? b : a);
        w.people.tribe = _tribe([], camp);
        final side = sideOf(cell);
        final bare = await _pixels(t, w, _big);
        w.people.tribe = _tribe([man], camp);
        final drawn = await _pixels(t, w, _big);
        return _deltaE(_argbAt(drawn, _big, side), _argbAt(bare, _big, side));
      }

      for (final water in [Water.lake, Water.river]) {
        expect(await ringed(water), greaterThan(10), reason: '$water');
      }
      expect(await ringed(Water.none), lessThan(1), reason: 'land');
      expect(await ringed(Water.marsh), lessThan(1), reason: 'marsh');
    });

    group('every tribe', () {
      /// [k] grown men of the tribe [id] standing on cell [at], ids from
      /// [first] on.
      Tribe tribeOf(int n, int id, int first, int k, int camp, int at) {
        final x = at % n + 0.9, y = at ~/ n + 0.6;
        return Tribe(
          id: id,
          people: [
            for (var j = 0; j < k; j++)
              Person(
                id: first + j,
                name: 'Man $first',
                female: false,
                age: 30,
                life: 50,
                x: x,
                y: y,
              ),
          ],
          camp: camp,
          arrivedYear: 1,
          arrivedCount: k,
          // Making fire, so its hearth has a fireplace to find.
          knowledge: Knowledge()..add(const Known(Knowing.fire, year: 1)),
        );
      }

      /// Where the fireplace of the camp on cell [c] of [w] is drawn on a
      /// page of [size] that keeps [keep].
      Offset fireplace(World w, Size size, int c, int keep) {
        final n = w.land.size;
        final rect = WorldPainter.landRect(
          size,
          w.land,
          pastEdge: WorldPainter.runsPastPage(w.conditions),
          keep: keep,
        );
        final s = rect.width / (2 * w.land.ra * 12);
        final lx = (c % n - c ~/ n) * 12.0;
        final ly = (c % n + c ~/ n - (n - 1)) * 6.0 - shownHeight(w, c) * 4;
        return rect.center + Offset(lx * s, (ly + 4) * s);
      }

      testWidgets('every camp is drawn', (t) async {
        final w = grownWorld();
        final n = w.land.size;
        final (x1, y1) = _clearing(w);
        final (x2, y2) = _clearing(w, also: (x, y) => (x - x1).abs() >= 8);
        final one = (y1 + 1) * n + x1 + 1, two = (y2 + 1) * n + x2 + 1;
        // Both making fire, so their hearths have fireplaces to find.
        w.people.tribe = _tribe([], one)
          ..knowledge.add(const Known(Knowing.fire, year: 1));
        final bare = await _pixels(t, w, _big);
        w.people.tribes.add(
          Tribe(
            id: 1,
            people: [],
            camp: two,
            arrivedYear: 1,
            arrivedCount: 0,
            knowledge: Knowledge()..add(const Known(Knowing.fire, year: 1)),
          ),
        );
        final rgba = await _pixels(t, w, _big);
        for (final c in [one, two]) {
          final at = fireplace(w, _big, c, one);
          expect(_argbAt(rgba, _big, at), 0xFF3E3329, reason: 'camp $c');
        }
        final at = fireplace(w, _big, two, one);
        expect(_argbAt(bare, _big, at), isNot(0xFF3E3329));
      });

      testWidgets('the page keeps the biggest camp first', (t) async {
        final w = grownWorld();
        final n = w.land.size;
        final (x1, y1) = _clearing(w);
        final (x2, y2) = _clearing(
          w,
          also: (x, y) => ((x - y) - (x1 - y1)).abs() >= 20,
        );
        final small = (y1 + 1) * n + x1 + 1, big = (y2 + 1) * n + x2 + 1;
        w.people.tribes
          ..clear()
          ..add(tribeOf(n, 0, 1, 1, small, y1 * n + x1))
          ..add(tribeOf(n, 1, 10, 3, big, y2 * n + x2));
        const page = Size(320, 600);
        final rgba = await _pixels(t, w, page);
        final at = fireplace(w, page, big, big);
        expect(_argbAt(rgba, page, at), 0xFF3E3329);
        // The two do not fit the page together: kept first, the small one
        // would put the land elsewhere.
        expect(
          fireplace(w, page, big, small),
          isNot(offsetMoreOrLessEquals(at, epsilon: 1)),
        );
      });
    });

    test('people of every tribe are drawn', () {
      final w = grownWorld();
      final n = w.land.size;
      final (x1, y1) = _clearing(w);
      final (x2, y2) = _clearing(w, also: (x, y) => (x - x1).abs() >= 8);
      final a = _man(x1 + .5, y1 + .5);
      final b = Person(
        id: 2,
        name: 'Лук',
        female: false,
        age: 30,
        life: 50,
        x: x2 + .5,
        y: y2 + .5,
      );
      w.people.tribes
        ..clear()
        ..add(_tribe([a], y1 * n + x1))
        ..add(
          Tribe(
            id: 1,
            people: [b],
            camp: y2 * n + x2,
            arrivedYear: 1,
            arrivedCount: 1,
          ),
        );
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      final rec = ui.PictureRecorder();
      WorldPainter(
        world: w,
        brightness: Brightness.light,
        picture: picture,
      ).paint(Canvas(rec), _big);
      rec.endRecording().dispose();
      expect(picture.personGaitOf(a), isNotNull);
      expect(picture.personGaitOf(b), isNotNull);
    });

    test('the leader holds until another is a quarter bigger', () {
      final w = _world();
      var next = 1;
      Tribe tribe(int id, int k) => Tribe(
        id: id,
        people: [
          for (var j = 0; j < k; j++)
            Person(
              id: next++,
              name: 'Man',
              female: false,
              age: 30,
              life: 50,
              x: 1,
              y: 1,
            ),
        ],
        camp: 0,
        arrivedYear: 1,
        arrivedCount: k,
      );
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      expect(picture.leaderOf(w), isNull);
      final a = tribe(0, 20), b = tribe(1, 20);
      w.people.tribes
        ..clear()
        ..addAll([a, b]);
      expect(picture.leaderOf(w), same(a), reason: 'a tie: the lower id');
      b.people.addAll(tribe(1, 4).people);
      expect(picture.leaderOf(w), same(a), reason: '24 against 20');
      b.people.addAll(tribe(1, 2).people);
      expect(picture.leaderOf(w), same(b), reason: '26 against 20');
      a.people.addAll(tribe(0, 5).people);
      expect(picture.leaderOf(w), same(b), reason: 'holds at 26 against 25');
      w.people.tribes.remove(b);
      expect(picture.leaderOf(w), same(a), reason: 'the leader died');
    });

    testWidgets('a burning hearth shows flames over its ring, not under '
        'the fog', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x, y) = _clearing(w);
      final camp = (y + 1) * n + x + 1;
      w.people.tribe = _tribe([], camp)
        ..knowledge.add(const Known(Knowing.fire, year: 1));
      int changed(Uint8List a, Uint8List b) {
        var c = 0;
        for (var k = 0; k < a.length; k += 4) {
          if ((a[k] - b[k]).abs() +
                  (a[k + 1] - b[k + 1]).abs() +
                  (a[k + 2] - b[k + 2]).abs() >
              12) {
            c++;
          }
        }
        return c;
      }

      final cold = await _pixels(t, w, _big);
      w.people.tribe!.lit = true;
      final lit = await _pixels(t, w, _big);
      expect(changed(lit, cold), greaterThan(8), reason: 'flames and smoke');

      w.people.fog = Fog.covered(n * n);
      final foggedLit = await _pixels(t, w, _big);
      w.people.tribe!.lit = false;
      final foggedCold = await _pixels(t, w, _big);
      expect(changed(foggedLit, foggedCold), 0, reason: 'under the fog');
    });

    testWidgets('the flames of a hearth flicker with the time', (t) async {
      const size = Size(40, 40);
      Future<Uint8List> at(double time) => _drawn(
        t,
        size,
        (c) => paintHearthFire(c, const Offset(20, 30), time, 1),
      );
      final a = await at(0), b = await at(0.37), again = await at(0);
      expect(a, isNot(b));
      expect(a, again);
    });

    testWidgets('an empty settlement and a left dwelling keep a cold hearth', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x, y) = _clearing(w);
      final home = (y + 1) * n + x + 1;
      final left = (y + 3) * n + x + 3;
      // The tribe away from both.
      w.people.tribe = _tribe([], (y + 4) * n + x + 1);
      Offset middle(int i) {
        final cx = i % n, cy = i ~/ n;
        return _onPage(
          w,
          _big,
          (cx - cy) * 12.0,
          (cx + cy - (n - 1)) * 6.0 - shownHeight(w, i) * 4,
        );
      }

      w.people.settlements.add(
        Settlement(cell: home, tribe: 0, name: 'Аба', founded: 1, lived: 1),
      );
      w.people.dwellings.add(
        Dwelling(
          cell: left,
          tribe: 7,
          frame: Frame.poles,
          done: 1,
          builtYear: 1,
          leftYear: 3,
        ),
      );
      final rgba = await _pixels(t, w, _big);
      expect(_argbAt(rgba, _big, middle(home)), 0xFF3E3329, reason: 'home');
      expect(_argbAt(rgba, _big, middle(left)), 0xFF3E3329, reason: 'left');
    });

    testWidgets('the camp shows on the ground of its cell', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x, y) = _clearing(w);
      final camp = (y + 1) * n + x + 1;
      final h = shownHeight(w, camp);
      final middle = Offset(
        (x - y) * 12.0,
        (x + y + 2 - (n - 1)) * 6.0 - h * 4,
      );
      final bare = await _pixels(t, w, _big);
      w.people.tribe = _tribe([], camp);
      final at = _onPage(w, _big, middle.dx, middle.dy);
      final unlit = await _pixels(t, w, _big);
      expect(
        _argbAt(unlit, _big, at),
        isNot(0xFF3E3329),
        reason: 'no fireplace without fire',
      );
      w.people.tribe!.knowledge.add(const Known(Knowing.fire, year: 1));
      final rgba = await _pixels(t, w, _big);
      // The dark fireplace in the middle, the trodden earth round it.
      expect(_argbAt(rgba, _big, at), 0xFF3E3329);
      final earth = _onPage(w, _big, middle.dx + 6, middle.dy);
      expect(
        _deltaE(_argbAt(rgba, _big, earth), _argbAt(bare, _big, earth)),
        greaterThan(10),
      );
    });

    testWidgets('no animal is drawn under the fog, and none lies over the '
        'land seen', (t) async {
      final w = grownWorld();
      final n = w.land.size;
      final (x, y) = _clearing(w);
      final deer = _deer(x + 0.9, y + 0.6);
      final body = _bodyOf(w, deer, shownHeight(w, y * n + x));
      final at = _onPage(w, _big, body.dx, body.dy);
      final ground = _onPage(
        w,
        _big,
        (x - y) * 12.0,
        (x + y + 4 - (n - 1)) * 6.0 - shownHeight(w, (y + 2) * n + x + 2) * 4,
      );
      final bare = await _pixels(t, w, _big);
      w.nature.wildlife.all.add(deer);
      final open = await _pixels(t, w, _big);
      expect(_argbAt(open, _big, at), 0xffad7949, reason: 'open');

      final fog = Fog.covered(n * n);
      w.people.fog = fog;
      final fogged = await _pixels(t, w, _big);
      w.nature.wildlife.all.remove(deer);
      final foggedBare = await _pixels(t, w, _big);
      w.nature.wildlife.all.add(deer);
      expect(_argbAt(fogged, _big, at), _argbAt(foggedBare, _big, at));
      expect(
        _deltaE(_argbAt(fogged, _big, ground), _argbAt(bare, _big, ground)),
        greaterThan(10),
        reason: 'the fog lies over the ground',
      );
      expect(
        _deltaE(_argbAt(fogged, _big, ground), _argbAt(bare, _big, ground)),
        lessThan(60),
        reason: 'the ground shows through the fog',
      );

      // The clearing seen, the deer on it is drawn and no fog lies there.
      for (var dy = -1; dy < 5; dy++) {
        for (var dx = -1; dx < 5; dx++) {
          fog.seen[(y + dy) * n + x + dx] = 1;
        }
      }
      final seen = await _pixels(t, w, _big);
      expect(_argbAt(seen, _big, at), 0xffad7949);
      expect(_argbAt(seen, _big, ground), _argbAt(bare, _big, ground));

      fog.seen.fillRange(0, n * n, 1);
      expect(listEquals(await _pixels(t, w, _big), open), isTrue);
    });

    testWidgets('the fog goes into the rows at most once a step of nature', (
      t,
    ) async {
      final w = grownWorld();
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      const size = Size(800, 500);
      final n = w.land.size;
      late Uint8List before;
      await t.runAsync(() async {
        before = await _record(w, picture, size);
      });
      w.people.comings = 1;
      expect(w.bringPeople(), isTrue);
      final fog = w.people.fog!;
      final hidden = [
        for (var i = 0; i < n * n; i++)
          if (w.land.inside[i] && !fog.isSeen(i)) i,
      ];
      expect(hidden, isNotEmpty);
      final recorded = picture.recordings;
      late Uint8List after;
      await t.runAsync(() async {
        after = await _record(w, picture, size);
      });
      expect(picture.recordings, recorded + 1);
      expect(listEquals(before, after), isFalse, reason: 'the fog fell');
      // The fog creeps in first ([WorldPicture.fogCreepTicks]); from then
      // on, only the people's sight records rows anew.
      for (var k = 0; k < WorldPicture.fogCreepTicks; k++) {
        w.step();
        picture.of(w, Brightness.light);
      }

      final people = w.people.tribe!.people;
      final stood = [for (final p in people) (p.x, p.y)];
      final revision = w.revision;
      var anew = 0;
      for (var k = 0; k < 40 * Nature.ticksPerStep; k++) {
        final was = picture.recordings;
        w.step();
        picture.of(w, Brightness.light);
        final grew = picture.recordings - was;
        expect(
          grew,
          lessThanOrEqualTo(w.stepFraction == 0 ? 1 : 0),
          reason: 'tick ${w.tick}',
        );
        anew += grew;
      }
      expect([for (final p in people) (p.x, p.y)], isNot(stood));
      expect(w.revision, greaterThan(revision));
      expect(anew, greaterThan(0), reason: 'the people saw more');
    });

    testWidgets('the fog falling creeps in from the far edge to the people, '
        'in a few records of rows', (t) async {
      final w = grownWorld();
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      const size = Size(800, 500);
      final n = w.land.size;
      await t.runAsync(() => _record(w, picture, size, animateAnimals: false));
      w.people.comings = 1;
      expect(w.bringPeople(), isTrue);
      final fog = w.people.fog!;
      final camp = w.people.tribe!.camp;
      double away(int i) => math.sqrt(
        math.pow(i % n - camp % n, 2) + math.pow(i ~/ n - camp ~/ n, 2),
      );
      List<int> unseen() => [
        for (var i = 0; i < n * n; i++)
          if (w.land.inside[i] && !fog.isSeen(i)) i,
      ];
      final hidden = unseen()..sort((a, b) => away(b).compareTo(away(a)));
      final recorded = picture.recordings;
      late Uint8List first, whole;
      await t.runAsync(() async {
        first = await _record(w, picture, size, animateAnimals: false);
        final fresh = WorldPicture();
        whole = await _record(w, fresh, size, animateAnimals: false);
        fresh.dispose();
      });
      expect(picture.fogLiesOver(hidden.first), isTrue, reason: 'farthest');
      expect(picture.fogLiesOver(hidden.last), isFalse, reason: 'nearest');
      expect(listEquals(first, whole), isFalse, reason: 'not whole yet');

      // An animal on a cell the front has not come to is still there to
      // point at.
      final bare = [
        for (final i in hidden.reversed)
          if (!picture.fogLiesOver(i)) i,
      ];
      final deer = _deer(0, 0);
      w.nature.wildlife.all.add(deer);
      var pointed = false;
      for (final i in bare.take(40)) {
        deer
          ..x = deer.px = i % n + 0.5
          ..y = deer.py = i ~/ n + 0.5;
        final feet = Offset(
          (deer.x - deer.y) * 12,
          (deer.x + deer.y - n) * 6 - picture.recordedHeight(i) * 4,
        );
        final at = _onPage(w, size, feet.dx, feet.dy - 8);
        if (!(Offset.zero & size).contains(at)) continue;
        final point = WorldPainter.pick(w, picture, size, at);
        if (identical(point?.animal, deer)) {
          pointed = true;
          break;
        }
      }
      w.nature.wildlife.all.remove(deer);
      expect(pointed, isTrue, reason: 'an animal in front of the fog');

      var steps = 0;
      for (var k = 0; k < WorldPicture.fogCreepTicks; k++) {
        w.step();
        if (w.stepFraction == 0) steps++;
        picture.of(w, Brightness.light);
      }
      // The first record, one for each step of the front after it, and one
      // for each step of nature, which a step of the front may share.
      expect(
        picture.recordings - recorded,
        lessThanOrEqualTo(WorldPicture.fogCreepSteps + steps),
      );
      expect(unseen().every(picture.fogLiesOver), isTrue, reason: 'whole');
      late Uint8List crept, fallen;
      await t.runAsync(() async {
        crept = await _record(w, picture, size, animateAnimals: false);
        final fresh = WorldPicture();
        fallen = await _record(w, fresh, size, animateAnimals: false);
        fresh.dispose();
      });
      expect(listEquals(crept, fallen), isTrue, reason: 'as the fog fallen');
    });

    testWidgets('a fog not seen falling lies whole from the first frame', (
      t,
    ) async {
      final w = grownWorld();
      final n = w.land.size;
      final clear = jsonEncode(w.toJson());
      bool whole(WorldPicture picture, World w) {
        final fog = w.people.fog!;
        return [
          for (var i = 0; i < n * n; i++)
            if (w.land.inside[i] && !fog.isSeen(i)) i,
        ].every(picture.fogLiesOver);
      }

      World read(String json) =>
          World.fromJson(jsonDecode(json) as Map<String, Object?>);
      final picture = WorldPicture();
      addTearDown(picture.dispose);
      picture.of(w, Brightness.light);
      w.people.comings = 1;
      expect(w.bringPeople(), isTrue);

      // The world read back, as when the app opens again.
      final back = read(jsonEncode(w.toJson()));
      picture.of(back, Brightness.light);
      expect(whole(picture, back), isTrue, reason: 'read back');

      // A page opened anew.
      final page = WorldPicture();
      addTearDown(page.dispose);
      page.of(w, Brightness.light);
      expect(whole(page, w), isTrue, reason: 'a page opened anew');

      // People brought again: the fog stays as it lay, and creeps not.
      final fog = w.people.fog;
      w.people.tribe = null;
      expect(w.bringPeople(), isTrue);
      expect(identical(w.people.fog, fog), isTrue);
      page.of(w, Brightness.light);
      expect(whole(page, w), isTrue, reason: 'brought again');

      // Fallen while no frame was drawn for longer than the creep takes.
      final away = read(clear);
      final hidden = WorldPicture();
      addTearDown(hidden.dispose);
      hidden.of(away, Brightness.light);
      away.people.comings = 1;
      expect(away.bringPeople(), isTrue);
      for (var k = 0; k < WorldPicture.fogCreepTicks; k++) {
        away.step();
      }
      hidden.of(away, Brightness.light);
      expect(whole(hidden, away), isTrue, reason: 'fallen out of sight');
    });
  });

  group('world preset goldens', () {
    for (final p in Preset.values) {
      // The picture of the preset's card: seed 1, 52 across, at the end
      // of the greening.
      testWidgets(p.name, (t) async {
        final w = _greenedAlmost(
          World.create(StartConditions.of(p), 1, size: WorldLand.baseSize),
        );
        expect(w.phase, WorldPhase.greening);
        await _shoot(
          t,
          w,
          'world-preset-${p.name}',
          brightness: Brightness.light,
          size: const Size(400, 250),
        );
      }, tags: 'macos');
    }
  });

  group('bottom sea goldens', () {
    for (final preset in [Preset.tundra, Preset.drySubtropics, Preset.delta]) {
      testWidgets(preset.name, (t) async {
        final world = _greenedAlmost(
          World.create(StartConditions.of(preset), 2, size: WorldLand.newSize),
        );
        final land = world.land;
        final n = land.size;
        final top = <Water>[];
        final bottom = <Water>[];
        for (var i = 0; i < n * n; i++) {
          if (!land.inside[i] || (i % n - i ~/ n).abs() > land.ra / 2) continue;
          final v = i % n + i ~/ n - (n - 1);
          if (v < -(land.rb - 4)) top.add(land.water[i]);
          if (v > land.rb - 4) bottom.add(land.water[i]);
        }
        // Check the geometry, not just the seed: a changed generator must
        // not silently turn this into another picture of the upper sea.
        expect(top, isNotEmpty);
        expect(bottom, isNotEmpty);
        expect(
          top.where((w) => w == Water.sea).length / top.length,
          lessThanOrEqualTo(0.1),
        );
        expect(
          bottom.where((w) => w == Water.sea).length / bottom.length,
          greaterThanOrEqualTo(0.9),
        );
        await _shoot(
          t,
          world,
          'world-bottom-sea-${preset.name}',
          brightness: Brightness.light,
          size: const Size(640, 400),
        );
      }, tags: 'macos');
    }
  });

  testWidgets('the compact volcano on a narrow page, light', (t) async {
    final world = World.create(
      StartConditions.of(Preset.volcanicIsland),
      1,
      aspect: 0.6,
      size: WorldLand.newSize,
    );
    while (world.phase != WorldPhase.life) {
      world.step();
    }
    await _shoot(
      t,
      world,
      'world-volcano-narrow',
      brightness: Brightness.light,
      size: const Size(360, 600),
    );
  }, tags: 'macos');

  group('genesis goldens', () {
    testWidgets('halfway through the rising', (t) async {
      final w = _steppedTo(_world(), World.riseTicks ~/ 2);
      expect(w.phase, WorldPhase.rising);
      await _shoot(t, w, 'world-genesis-rising');
    }, tags: 'macos');

    testWidgets('halfway through the water', (t) async {
      final w = _world();
      _steppedTo(w, (World.riseTicks + _waterEnd(w)) ~/ 2);
      expect(w.phase, WorldPhase.watering);
      await _shoot(t, w, 'world-genesis-watering');
    }, tags: 'macos');

    // The last tick of the greening: every cell all but fully green.
    testWidgets('at the end of the greening', (t) async {
      final w = _world();
      _steppedTo(w, _waterEnd(w) + World.greenTicks - 1);
      expect(w.phase, WorldPhase.greening);
      await _shoot(t, w, 'world-genesis-greening');
    }, tags: 'macos');

    testWidgets('at the end of the greening, light', (t) async {
      final w = _world();
      _steppedTo(w, _waterEnd(w) + World.greenTicks - 1);
      await _shoot(
        t,
        w,
        'world-genesis-greening-light',
        brightness: Brightness.light,
      );
    }, tags: 'macos');

    // A world created on a square page, shown on one: all of it, no margin.
    testWidgets('a square world at the end of the greening', (t) async {
      final w = _world(aspect: 1);
      _steppedTo(w, _waterEnd(w) + World.greenTicks - 1);
      await _shoot(t, w, 'world-genesis-square', size: const Size(600, 600));
    }, tags: 'macos');

    // A new world, twice as wide: the same page, every cell half as large.
    testWidgets('a new world at the end of the greening', (t) async {
      final w = _greenedAlmost(_world(size: WorldLand.newSize));
      expect(w.phase, WorldPhase.greening);
      await _shoot(t, w, 'world-genesis-large');
    }, tags: 'macos');
  });

  group('life goldens', () {
    // A new broadleaf world from seed 3 in the middle of its third year,
    // twelve ticks into a step: the animals between their places.
    testWidgets('broadleaf', (t) async {
      final w = _world(size: WorldLand.newSize);
      while (w.phase != WorldPhase.life) {
        w.step();
      }
      _steppedTo(w, w.tick + 5 * World.ticksPerYear ~/ 2 + 12);
      expect(w.year, 3);
      expect(w.nature.wildlife.all.where((a) => !a.hidden), isNotEmpty);
      await _shoot(t, w, 'world-life-broadleaf');
    }, tags: 'macos');

    // The same world close up, five times as large: the herd with the
    // most of its kin about it among trees.
    testWidgets('a herd among trees', (t) async {
      final w = _world(size: WorldLand.newSize);
      while (w.phase != WorldPhase.life) {
        w.step();
      }
      _steppedTo(w, w.tick + 5 * World.ticksPerYear ~/ 2 + 12);
      final n = w.land.size;
      final forest = w.nature.forest;
      final shown = [
        for (final a in w.nature.wildlife.all)
          if (!a.hidden && a.species.look.len >= 3) a,
      ];
      Creature? best;
      var most = 0;
      for (final a in shown) {
        var trees = 0;
        for (var dy = -3; dy <= 3; dy++) {
          for (var dx = -3; dx <= 3; dx++) {
            final x = a.x.floor() + dx;
            final y = a.y.floor() + dy;
            if (x < 0 || y < 0 || x >= n || y >= n) continue;
            if (forest.tree[y * n + x] != null) trees++;
          }
        }
        if (trees < 12) continue;
        final kin = shown
            .where(
              (b) =>
                  b.species == a.species &&
                  (b.x - a.x).abs() < 3 &&
                  (b.y - a.y).abs() < 3,
            )
            .length;
        if (kin > most) {
          most = kin;
          best = a;
        }
      }
      expect(most, greaterThan(3), reason: 'a herd among trees');
      await _shootPart(t, w, 'world-life-herd', best!.x, best.y, zoom: 5);
    }, tags: 'macos');

    // A fire a few steps after lightning struck the same world: flames,
    // burnt ground and dead trees, four times as large.
    testWidgets('a fire', (t) async {
      final w = _world(size: WorldLand.newSize);
      while (w.phase != WorldPhase.life) {
        w.step();
      }
      _steppedTo(w, w.tick + 5 * World.ticksPerYear ~/ 2);
      w.nature.strike(WorldRandom(1));
      _steppedTo(w, w.tick + 16 * Nature.ticksPerStep + 12);
      final burn = w.nature.forest.burn;
      final n = w.land.size;
      var sx = 0.0;
      var sy = 0.0;
      var lit = 0;
      for (var i = 0; i < burn.length; i++) {
        if (burn[i] <= 0) continue;
        sx += i % n + 0.5;
        sy += i ~/ n + 0.5;
        lit++;
      }
      expect(lit, greaterThan(3), reason: 'burning');
      await _shootPart(t, w, 'world-life-fire', sx / lit, sy / lit, zoom: 4);
    }, tags: 'macos');

    // The volcanic island the moment its volcano wakes: the precursor's
    // thick dark smoke over the crater, four times as large.
    testWidgets('the volcano smokes', (t) async {
      final w = _island()..erupt();
      final v = w.nature.volcano;
      expect(v.phase, VolcanoPhase.smoking);
      _steppedTo(w, w.tick + 12);
      expect(v.phase, VolcanoPhase.smoking);
      final (:x, :y) = v.middle;
      await _shootPart(
        t,
        w,
        'world-life-volcano-smoke',
        x + 0.5,
        y + 0.5,
        zoom: 4,
      );
    }, tags: 'macos');

    // The same island erupting: the crater aglow, tongues of lava running
    // down from it and the fire they lit, four times as large; in both
    // themes.
    for (final b in Brightness.values) {
      testWidgets('lava runs, ${b.name}', (t) async {
        final w = _island()..erupt();
        final v = w.nature.volcano;
        _until(
          w,
          () =>
              v.phase == VolcanoPhase.erupting &&
              v.heat.where((h) => h > 0).length >= 16,
        );
        _steppedTo(w, w.tick + 12);
        expect(v.phase, VolcanoPhase.erupting);
        final (x, y) = _middleWith(w, (i) => v.heat[i] > 0);
        await _shootPart(
          t,
          w,
          b == Brightness.dark
              ? 'world-life-volcano-lava'
              : 'world-life-volcano-lava-light',
          x,
          y,
          zoom: 4,
          brightness: b,
        );
      }, tags: 'macos');
    }

    // The same island half way through the spread of its ash: the cloud
    // over the band, thickest at its front, the ash falling out of it and
    // settled on the land behind it, twice as large.
    testWidgets('the ash cloud spreads', (t) async {
      final w = _island()..erupt();
      final v = w.nature.volcano;
      _until(w, () => v.ashSpreads && v.ashFront >= v.ashReach / 2);
      _steppedTo(w, w.tick + 12);
      expect(v.ashSpreads, isTrue);
      final (:x, :y) = v.middle;
      final way = v.ashWay!, half = v.ashFront / 2;
      await _shootPart(
        t,
        w,
        'world-life-volcano-cloud',
        x + 0.5 + half * math.cos(way),
        y + 0.5 + half * math.sin(way),
        zoom: 2,
      );
    }, tags: 'macos');

    // Two years after: the lava gone cold, black stone fading back to the
    // ground, the last of the eruption's ash grey on the land, four times
    // as large.
    testWidgets('stone and ash years later', (t) async {
      final w = _island()..erupt();
      // The nature is read anew where lava builds land: asked each time.
      Volcano v() => w.nature.volcano;
      final year = w.year!;
      _until(w, () => w.year == year + 2, ticks: 3 * World.ticksPerYear);
      _steppedTo(w, w.tick + World.ticksPerYear ~/ 2);
      final f = w.nature.forest;
      expect(v().active, isFalse);
      expect(f.lava.any((l) => l > 0), isTrue, reason: 'stone');
      expect(f.ashfall.any((a) => a > 0), isTrue, reason: 'ash');
      // On the stone, the subject of the picture: of the tongue that ran
      // farthest, the cells nearer its end than the crater, down on the
      // land.
      final n = w.land.size, mid = v().middle;
      double away(int i, double x, double y) =>
          (i % n - x) * (i % n - x) + (i ~/ n - y) * (i ~/ n - y);
      final stone = [
        for (var i = 0; i < n * n; i++)
          if (f.lava[i] > 0) i,
      ];
      final end = stone.reduce(
        (a, b) => away(b, mid.x, mid.y) > away(a, mid.x, mid.y) ? b : a,
      );
      final tongue = [
        for (final i in stone)
          if (away(i, (end % n).toDouble(), (end ~/ n).toDouble()) <
              away(i, mid.x, mid.y))
            i,
      ];
      final x = tongue.fold(0.0, (s, i) => s + i % n + 0.5) / tongue.length;
      final y = tongue.fold(0.0, (s, i) => s + i ~/ n + 0.5) / tongue.length;
      await _shootPart(t, w, 'world-life-volcano-stone', x, y, zoom: 4);
    }, tags: 'macos');
  });
}
