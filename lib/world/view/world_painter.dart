import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Brightness;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart';

import '../sim/nature/creature.dart';
import '../sim/nature/fire.dart';
import '../sim/nature/forest.dart';
import '../sim/nature/nature.dart';
import '../sim/nature/trunks.dart';
import '../sim/nature/volcano.dart';
import '../sim/people/dwelling.dart';
import '../sim/people/ferry.dart';
import '../sim/people/hearth.dart';
import '../sim/people/people.dart';
import '../sim/people/person.dart';
import '../sim/people/tribe.dart';
import '../sim/people/well.dart';
import '../sim/preset.dart';
import '../sim/start_conditions.dart';
import '../sim/world.dart';
import '../sim/world_land.dart';
import 'animal_extent.dart';
import 'animal_gaits.dart';
import 'animal_models.dart';
import 'animal_pose.dart';
import 'animal_scale.dart';
import 'animal_signs.dart';
import 'mountain_surface.dart';
import 'person_gait.dart';
import 'person_look.dart';
import 'person_signs.dart';
import 'tree_signs.dart';

/// A cell's top is a diamond [_tw] wide and [_th] tall in the land's own
/// units; each step of height lifts it by [_lh].
const _tw = 24.0;
const _th = 12.0;
const _lh = 4.0;

/// Draws the world's map as the v4 sketch does: the sea, the land rising out
/// of it, the water finding its way and the ground turning green, with snow,
/// mountains, hills, stones and trees. The meadow is the preset's own
/// ([meadowColor]), and every tree species has its sign ([TreeSigns]).
///
/// The trees are nature's ([Nature.forest]), each grown as far as its age
/// says, with dead trunks, burnt ground and the flames of a fire; its
/// animals walk among them ([AnimalSigns]).
///
/// The land is recorded once per [World.revision] and brightness into the
/// [WorldPicture] it is given, pictures for each row of cells: its ground,
/// and what stands on it, one for each spot of a cell a tree stands on
/// ([Trunks.spots]). Every frame puts the rows on the page from the back
/// of the map to the front, scaled to cover the whole of it, as the
/// sketch's `render` does, ground before cover; then the animals and the
/// flames from the back, each with what stands in front of it drawn again
/// over it, within the box it is drawn in: the trees of its row on the
/// spots nearer than its feet, those of the rows in front, and the ground
/// of a row in front only where a cell of it rises above the ground the
/// animal stands on. So a tree hides an animal behind it, in its own cell
/// or a nearer one, an animal walking past a trunk goes in front of it
/// only where it stands nearer than the trunk's foot, and a hill hides
/// it, but the level cell it walks onto does not cut off its legs. In a
/// burning row the animals in front of the middles of its cells, where
/// the flames stand, go over the flames.
///
/// An animal is drawn between where it stood before the last step of
/// nature and where it stands now, as far as the world has gone to the
/// next step ([World.stepFraction]); so the frames of a living world differ
/// while its revision stays, and [repaint] tells when to draw one. Whoever
/// creates the [WorldPicture] disposes of it; the painter only uses it.
///
/// Given [pixelRatio], a frame of a land drawn unchanged before at the
/// same size takes the land from an image ([WorldPicture] keeps it); so a
/// frame of walking animals no longer draws the whole land. While a fire
/// burns or lava glows ([Volcano.heat]), the land is drawn anew every
/// frame, as without [pixelRatio].
///
/// The people of the tribe walk among the animals, drawn in the same order
/// ([PersonSigns]), and their camp lies on the ground of its cell. Once the
/// first people came, the fog lies over the cells they have not seen, a
/// thin veil recorded with the ground of each row: the shore and the
/// mountains show through it, the forest only as the colour of its ground,
/// and no animal, flame or glowing lava is drawn under it. Falling while
/// the map is watched, it creeps in from the land's far edge to the people
/// ([WorldPicture.fogCreepTicks]).
///
/// Over the volcano's crater ([Volcano.crater]) of a world that always has
/// fire a thin smoke rises on every frame of its life, thicker and darker
/// while it is awake, and the crater glows while it erupts; its glowing
/// lava is drawn on every frame as the flames are, cooling to the dark
/// stone the land is recorded with ([Forest.lava]), and the ash it lets
/// fall spreads as a cloud over its band ([Volcano.ashSpreads]), drawn on
/// every frame, and settles as a grey veil on the ground
/// ([Forest.ashfall]).
///
/// With [showFood] the land people ate is tinted brown on every frame, the
/// less of their food left on a cell the deeper, under the camps and all
/// that stands on the land.
final class WorldPainter extends CustomPainter {
  WorldPainter({
    required this.world,
    required this.brightness,
    required this.picture,
    this.showForest = true,
    this.showFood = false,
    this.animateAnimals = true,
    this.pixelRatio,
    super.repaint,
  }) : _revision = world.revision,
       _tick = world.tick;

  final World world;
  final Brightness brightness;

  /// The land recorded for [world]; the painter never disposes of it.
  final WorldPicture picture;

  /// Whether trees and undergrowth are drawn; the simulation is unchanged.
  final bool showForest;

  /// Whether the land people ate is tinted by the food left on it.
  final bool showFood;

  /// Whether walking legs move; fast playback keeps only semantic poses.
  final bool animateAnimals;

  /// The device pixels of the page for each of its logical ones, at which
  /// the land is kept as an image; null keeps no image.
  final double? pixelRatio;

  final int _revision;
  final int _tick;

  /// Where the rectangle of [land] lies on a page of [size]: centred, but
  /// for [keep], as small as covers the whole page, the shape the world was created with
  /// ([WorldLand.aspect]) kept. On a page of another shape the land runs
  /// past its edges above and below, or left and right, so the map's edge
  /// is never seen in the middle of the page.
  ///
  /// The rectangle is the one between the outer cell centres, `2 * ra` by
  /// `2 * rb` in `u = x - y` and `v = x + y - (size - 1)`; a land of more
  /// cells ([WorldLand.size]) is larger in its own units and comes out at a
  /// smaller scale, each cell smaller on the page. [paint] puts the land one
  /// step of height ([_lh], scaled) lower than it, so that the lie of the
  /// land, not its lowest shore, is what sits in the middle. The cells of the
  /// rim beyond the rectangle are drawn too; the page cuts off what passes
  /// its edge.
  ///
  /// With [pastEdge] the land is drawn a little larger still, if it must
  /// be, so that no edge of the map shows on the page, nor the side of a
  /// cell standing on the edge, whatever the land's heights and the page's
  /// shape. The page then reaches no farther than the centres of the
  /// outermost cells drawn at the left, the right and the top; at the
  /// bottom it stops above them as far as the front row may stand on its
  /// sides, [frontHeight] steps of height: not at all where a sea lies
  /// along the bottom edge. The land is drawn just large enough for that,
  /// and put lower than the one step only as far as it must be, to keep
  /// its bottom edge past the page.
  ///
  /// With [keep], a cell of the land, the land is moved off the middle as
  /// little as brings that cell onto the page with [_keepRound] cells round
  /// it, as far as the land runs past the page: no edge shows that would
  /// not show without it. [paint] keeps the tribe's camp so, else a tribe
  /// at a side of a land on a page narrower than the land walks off the
  /// page (owner, 2026-11-04 19:23).
  ///
  /// [alsoKeep] are cells kept so with [keep], the first first, each as
  /// long as it fits on the page with [keep] and those before it. [paint]
  /// keeps the tribe's last camps so: a tribe going to and fro between
  /// camps it knows does not shift the land each time it moves (owner,
  /// 2026-11-04 20:43: "почему он скачет при перемещении людей").
  static Rect landRect(
    Size size,
    WorldLand land, {
    bool pastEdge = false,
    int? keep,
    Iterable<int> alsoKeep = const [],
  }) {
    final whole = _landSize(land);
    var s = math.max(size.width / whole.width, size.height / whole.height);
    // How far the land's middle lies below the page's, in its own units,
    // and how low and high it may: the page's middle lies at -drop.
    var drop = _lh;
    double dropLo, dropHi, side;
    if (pastEdge) {
      final (:across, :down, :front) = _outermost(land);
      // How far the page may reach from the land's middle: across, up, and
      // down.
      side = across * _tw / 2;
      final up = down * _th / 2;
      final below = down * _th / 2 - front * _lh;
      s = math.max(
        s,
        math.max(size.width / 2 / side, size.height / (up + below)),
      );
      final half = size.height / 2 / s;
      dropLo = half - below;
      dropHi = up - half;
      drop = math.min(math.max(_lh, dropLo), dropHi);
    } else {
      side = whole.width / 2;
      final spare = whole.height / 2 - size.height / 2 / s;
      dropLo = _lh - spare;
      dropHi = _lh + spare;
    }
    // Where the page's middle lies across the land, in its own units.
    var middle = 0.0;
    if (keep != null) {
      final n = land.size;
      final halfW = size.width / 2 / s, halfH = size.height / 2 / s;
      final roomX = halfW - math.min(_keepRound * _tw / 2, halfW);
      final roomY = halfH - math.min(_keepRound * _th / 2, halfH);
      // Where the page's middle may lie, across and up, for every cell
      // kept so far; a cell that does not fit with those is let go.
      var loX = -double.infinity, hiX = double.infinity;
      var loY = -double.infinity, hiY = double.infinity;
      for (final c in [keep, ...alsoKeep]) {
        final x = c % n, y = c ~/ n;
        final kx = (x - y) * _tw / 2, ky = (x + y - (n - 1)) * _th / 2;
        if (kx - roomX <= hiX && kx + roomX >= loX) {
          loX = math.max(loX, kx - roomX);
          hiX = math.min(hiX, kx + roomX);
        }
        if (ky - roomY <= hiY && ky + roomY >= loY) {
          loY = math.max(loY, ky - roomY);
          hiY = math.min(hiY, ky + roomY);
        }
      }
      final across = side - halfW;
      middle = middle.clamp(loX, hiX);
      if (across >= 0) middle = middle.clamp(-across, across);
      final pageY = (-drop).clamp(loY, hiY);
      if (dropLo <= dropHi) drop = (-pageY).clamp(dropLo, dropHi);
    }
    return Rect.fromCenter(
      center: size.center(Offset(-middle * s, (drop - _lh) * s)),
      width: whole.width * s,
      height: whole.height * s,
    );
  }

  /// How many cells round the cell [landRect] keeps on the page it keeps
  /// there, as far as the land allows: the tribe's gathering round its camp
  /// and room to come and go.
  static const _keepRound = 8;

  /// [landRect] for [world] on a page of [size], the camp of the [leader]
  /// kept (the biggest tribe where none is given), then the camps of the
  /// other tribes, the biggest first, then the camps the leader left as far
  /// as they fit, the last first, and those the others left in the same
  /// order.
  static Rect _rectOf(Size size, World world, [Tribe? leader]) {
    final tribes = world.people.tribes;
    final first = leader ?? _biggest(tribes);
    final others = [
      for (final t in tribes)
        if (t != first) t,
    ]..sort(_bigger);
    return landRect(
      size,
      world.land,
      pastEdge: runsPastPage(world.conditions),
      keep: first?.camp,
      alsoKeep: [
        for (final t in others) t.camp,
        if (first != null) ...first.lastCamps.reversed,
        for (final t in others) ...t.lastCamps.reversed,
      ],
    );
  }

  /// The order of tribes by their people, the most first, the lower `id`
  /// first where equal.
  static int _bigger(Tribe a, Tribe b) {
    final c = b.people.length.compareTo(a.people.length);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// The tribe with the most people, the lower `id` where equal; null with
  /// none.
  static Tribe? _biggest(List<Tribe> tribes) =>
      tribes.isEmpty ? null : (tribes.toList()..sort(_bigger)).first;

  /// Whether the map of a world of conditions [c] runs past the page on
  /// every side ([landRect] with `pastEdge`): every land but islands, which
  /// stand in a sea that rings the map within the shown rectangle.
  static bool runsPastPage(StartConditions c) =>
      c.spec.water.of(c.water).islands.high == 0;

  /// The most steps of height the front row of [land] is ever shown at:
  /// the cells lowest on the page, whose near sides face off the map. A
  /// cell is shown no higher than its own height, and a mountain the
  /// higher the deeper it lies in its range; the sea at 0. As the cells
  /// only rise during the genesis, that holds from its first tick on.
  @visibleForTesting
  static double frontHeight(WorldLand land) => _outermost(land).front;

  /// The rectangle of [land] in its own units: 528 by 330 for 16:10 on a
  /// land of [WorldLand.baseSize], twice that on one of [WorldLand.newSize].
  static Size _landSize(WorldLand land) =>
      Size(2 * land.ra * _tw / 2, 2 * land.rb * _th / 2);

  /// Pixels per map unit, also used by the animal inspection bench. It is
  /// that of [paint] whichever tribe the page follows: [landRect] picks the
  /// scale before the cells it keeps, which only move the land.
  static double mapScale(Size size, World world) => _scaleOfRect(
    landRect(size, world.land, pastEdge: runsPastPage(world.conditions)),
    world.land,
  );

  static double _scaleOfRect(Rect rect, WorldLand land) =>
      rect.width / _landSize(land).width;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final palette = _Palette.of(brightness);
    final page = Offset.zero & size;
    final rect = _rectOf(size, world, picture.leaderOf(world));
    final s = _scaleOfRect(rect, world.land);
    final rows = picture.of(world, brightness, showForest: showForest);
    // The fog as the rows were recorded with it, the front of its creep
    // where it creeps in.
    final hidden = picture._fogOver(world);
    final animals = _Animals.place(
      world,
      picture._heights,
      animate: animateAnimals,
      gaits: picture._gaits,
      peopleGaits: picture._peopleGaits,
      showForest: showForest,
      fogged: hidden,
    );
    final time = world.tick / World.ticksPerSecond;
    final ratio = pixelRatio;
    final land =
        ratio == null ||
            picture._burning.any((b) => b.isNotEmpty) ||
            picture._hot.any((h) => h.isNotEmpty)
        ? null
        : picture._image(
            rows,
            size,
            rect,
            ratio,
            (canvas) => _paintLand(canvas, page, rect, s, rows, palette),
          );
    canvas
      ..save()
      ..clipRect(page);
    if (land != null) {
      canvas.drawImageRect(
        land,
        Offset.zero & size * ratio!,
        page,
        _imagePaint,
      );
    } else {
      canvas.save();
      _paintLand(canvas, page, rect, s, rows, palette);
      canvas.restore();
    }
    canvas
      ..translate(rect.center.dx, rect.center.dy + _lh * s)
      ..scale(s);
    final heights = picture._heights;
    final n = world.land.size;
    void front(int row, int layer, Rect box, List<(Rect, double)> stands) =>
        _paintFront(
          canvas,
          rows,
          picture._tops,
          heights,
          n,
          row,
          layer,
          box,
          stands,
        );
    // The animals of a row, one after another, are drawn a cluster at a
    // time: those whose boxes touch, drawn from the back with the trees of
    // the row on the spots between them, and what stands in front of them
    // drawn again once over the box round them all ([_clusters]).
    final pending = <_Standing>[];
    void flush() {
      if (pending.isEmpty) return;
      for (final (:box, :members) in _clusters(pending)) {
        final cover = rows.cover[members.first.row];
        var k = members.first.layer;
        for (final a in members) {
          if (cover != null && k < a.layer) {
            canvas
              ..save()
              ..clipRect(box);
            for (; k < a.layer; k++) {
              canvas.drawPicture(cover[k]);
            }
            canvas.restore();
          }
          k = a.layer;
          a.paint(canvas, brightness);
        }
        front(members.first.row, k, box, [
          for (final a in members) (a.box, a.ground),
        ]);
      }
      pending.clear();
    }

    void animal(_Standing a) {
      if (pending.isNotEmpty && a.row != pending.first.row) flush();
      pending.add(a);
    }

    // Flames stand in the middle of their cells, in front of the trees of
    // their row: in a burning row an animal in front of the middles goes
    // over them, as the sketch draws it (R27 in
    // `docs/records/2026-10-27-world-nature-report.md`). Glowing lava
    // lies on the ground, under the animals of its row and all that stands
    // in front of it, and so does the people's camp; the crater's smoke
    // rises over everything. Under the fog no flame burns and no lava
    // glows: the fog lies over them in the land's picture.
    bool fogged(int i) => hidden != null && hidden(i);
    if (showFood) _Eaten.paint(canvas, world, heights, fogged);
    // The camps of every tribe not under the fog, by their rows, and the
    // dwellings, at a camp or where one was, by their cells.
    final camps = <int, List<int>>{};
    for (final t in world.people.tribes) {
      if (!fogged(t.camp)) {
        (camps[t.camp % n + t.camp ~/ n] ??= []).add(t.camp);
      }
    }
    final dwellings = <int, List<Dwelling>>{};
    for (final d in world.people.dwellings) {
      if (!fogged(d.cell)) (dwellings[d.cell] ??= []).add(d);
    }
    final dwelt = <int, List<int>>{};
    for (final i in dwellings.keys) {
      (dwelt[i % n + i ~/ n] ??= []).add(i);
    }
    // The wells and the pits dug for them not under the fog, by their rows.
    final dug = <int, List<Well>>{};
    for (final p in world.people.wells) {
      if (!fogged(p.cell)) (dug[p.cell % n + p.cell ~/ n] ??= []).add(p);
    }
    // The fords where the water has come, which show through the fog as
    // water does, and the rafts not under it, by their rows: a raft tied
    // where it is on its way over, by the row of its back end, for those
    // on it to stand over it; one being tied as poles ashore at its near
    // landing.
    final map = world.people.mapOf(world);
    final crossed = <int, List<int>>{};
    for (var i = 0; i < map.fords.length; i++) {
      if (map.fords[i] && world.wet(i)) {
        (crossed[i % n + i ~/ n] ??= []).add(i);
      }
    }
    final floated = <int, List<(Ferry, int)>>{};
    for (final c in world.people.crossings) {
      final cell = c.ready ? _Crossing.back(c, n, world.stepFraction) : c.near;
      if (!fogged(cell)) (floated[cell % n + cell ~/ n] ??= []).add((c, cell));
    }
    // The quarries begun and the rock worked out not under the fog, by
    // their rows: each cell with whether it is worked out.
    final broken = <int, List<(int, bool)>>{};
    for (final q in world.people.quarries) {
      if (q.begun && !fogged(q.cell)) {
        (broken[q.cell % n + q.cell ~/ n] ??= []).add((q.cell, false));
      }
    }
    for (final i in world.people.worked) {
      if (!fogged(i)) (broken[i % n + i ~/ n] ??= []).add((i, true));
    }
    // The trodden land of the settlements, where no camp lies on it, and
    // no water, lava nor glow: the volcano may change the land under one.
    final settled = <int, List<int>>{};
    final camped = {for (final t in world.people.tribes) t.camp};
    final water = world.land.water, lava = world.nature.forest.lava;
    final heat = world.nature.volcano.heat;
    for (final s in world.people.settlements) {
      for (final i in {s.cell, ...s.land}) {
        if (!fogged(i) &&
            !camped.contains(i) &&
            water[i] == Water.none &&
            !(lava[i] > 0) &&
            !(heat[i] > 0)) {
          (settled[i % n + i ~/ n] ??= []).add(i);
        }
      }
    }
    // The palisades of the fenced settlements, round their fenced land and
    // hearth: a side to a cell of neither, on no water, lava nor glow.
    final fences = <int, List<(int, int)>>{};
    for (final s in world.people.settlements) {
      if (s.fenced.isEmpty) continue;
      final ring = {s.cell, ...s.fenced};
      for (final i in ring) {
        if (fogged(i) || water[i] != Water.none || lava[i] > 0 || heat[i] > 0) {
          continue;
        }
        final x = i % n, y = i ~/ n;
        final sides =
            (x == 0 || !ring.contains(i - 1) ? _Palisade.west : 0) |
            (y == 0 || !ring.contains(i - n) ? _Palisade.north : 0) |
            (x == n - 1 || !ring.contains(i + 1) ? _Palisade.east : 0) |
            (y == n - 1 || !ring.contains(i + n) ? _Palisade.south : 0);
        if (sides != 0) (fences[x + y] ??= []).add((i, sides));
      }
    }
    var next = 0;
    final burning = picture._burning;
    final hot = picture._hot;
    for (var sum = 0; sum < burning.length; sum++) {
      final glowing = hidden == null || hot[sum].isEmpty
          ? hot[sum]
          : [
              for (final i in hot[sum])
                if (!fogged(i)) i,
            ];
      if (glowing.isNotEmpty) {
        while (next < animals.length && animals[next].row < sum) {
          animal(animals[next++]);
        }
        flush();
        final stands = [
          for (final i in glowing) _Lava.paint(canvas, world, heights, i, time),
        ];
        final box = stands.skip(1).fold(stands.first.$1, (b, s) {
          return b.expandToInclude(s.$1);
        });
        front(sum, 0, box, stands);
      }
      final here = camps[sum];
      final roofs = dwelt[sum];
      final trodden = settled[sum];
      final fenced = fences[sum];
      final pits = dug[sum];
      final quarried = broken[sum];
      final forded = crossed[sum];
      final rafted = floated[sum];
      if (forded != null ||
          rafted != null ||
          here != null ||
          roofs != null ||
          trodden != null ||
          fenced != null ||
          pits != null ||
          quarried != null) {
        while (next < animals.length && animals[next].row < sum) {
          animal(animals[next++]);
        }
        flush();
        for (final i in trodden ?? const <int>[]) {
          final stand = _Camp.paint(
            canvas,
            world,
            heights,
            i,
            brightness,
            hearth: world.people.hearthAt(i).$1,
          );
          front(sum, 1, stand.$1, [stand]);
        }
        for (final (i, sides) in fenced ?? const <(int, int)>[]) {
          final stand = _Palisade.paint(
            canvas,
            world,
            heights,
            i,
            sides,
            brightness,
          );
          front(sum, 1, stand.$1, [stand]);
        }
        for (final camp in here ?? const <int>[]) {
          final stand = _Camp.paint(
            canvas,
            world,
            heights,
            camp,
            brightness,
            hearth: world.people.hearthAt(camp).$1,
            time: time,
          );
          // Trodden, the camp's ground lies over the grass of its cell, the
          // first spot's cover; the trees nearer still stand over it.
          front(sum, 1, stand.$1, [stand]);
        }
        // The dwellings stand on the camp's ground, round its hearth; where
        // no camp and no settlement is, round a cold hearth of their own.
        for (final i in roofs ?? const <int>[]) {
          if (!camped.contains(i) && world.people.settlementOn(i) == null) {
            final ground = _Camp.paint(
              canvas,
              world,
              heights,
              i,
              brightness,
              hearth: Hearth.cold,
            );
            front(sum, 1, ground.$1, [ground]);
          }
        }
        // The quarries and the rock worked out lie on the ground, the
        // camp's too, under the wells and the dwellings.
        for (final (i, worked) in quarried ?? const <(int, bool)>[]) {
          final stand = _Quarry.paint(
            canvas,
            world,
            heights,
            i,
            brightness,
            worked: worked,
          );
          front(sum, 1, stand.$1, [stand]);
        }
        // The wells and pits lie on the ground, the camp's too, under the
        // dwellings.
        for (final p in pits ?? const <Well>[]) {
          final stand = _Well.paint(
            canvas,
            world,
            heights,
            p.cell,
            p.state,
            brightness,
          );
          front(sum, 1, stand.$1, [stand]);
        }
        // The stones of a ford and the poles of a raft lie on the water
        // and the shore, under what stands in front of them.
        for (final i in forded ?? const <int>[]) {
          final stand = _Crossing.ford(canvas, world, heights, i, brightness);
          front(sum, 1, stand.$1, [stand]);
        }
        for (final (c, cell) in rafted ?? const <(Ferry, int)>[]) {
          final stand = _Crossing.raft(
            canvas,
            world,
            heights,
            cell,
            c,
            brightness,
          );
          front(sum, 1, stand.$1, [stand]);
        }
        for (final i in roofs ?? const <int>[]) {
          final stand = _Dwelling.paint(
            canvas,
            world,
            heights,
            i,
            dwellings[i]!,
            brightness,
          );
          front(sum, 1, stand.$1, [stand]);
        }
      }
      for (final i in burning[sum]) {
        if (fogged(i)) continue;
        while (next < animals.length &&
            (animals[next].row < sum ||
                animals[next].row == sum && animals[next].depth - sum < 1)) {
          animal(animals[next++]);
        }
        flush();
        _Flames.paint(canvas, world, heights, i, time);
        final box = _Flames.box(world, heights, i);
        front(sum, _layers, box, [(box, heights[i])]);
      }
    }
    while (next < animals.length) {
      animal(animals[next++]);
    }
    flush();
    _Crater.of(world, heights)?.paint(canvas, time);
    canvas.restore();
  }

  /// The land of [rows] alone, no animal and no flame, on [page] as
  /// [paint] puts it: the image [WorldPicture] keeps, or the land of a
  /// frame that draws it anew.
  static void _paintLand(
    Canvas canvas,
    Rect page,
    Rect rect,
    double s,
    WorldRows rows,
    _Palette palette,
  ) {
    canvas
      ..drawRect(page, palette.background)
      ..translate(rect.center.dx, rect.center.dy + _lh * s)
      ..scale(s);
    for (var sum = 0; sum < rows.length; sum++) {
      final ground = rows.ground[sum];
      if (ground != null) canvas.drawPicture(ground);
      for (final p in rows.cover[sum] ?? const <ui.Picture>[]) {
        canvas.drawPicture(p);
      }
    }
  }

  /// Draws anew, within [box], what stands in front of the animals or the
  /// fire on row [row] in front of [layer] of its spots, each standing in
  /// a box of its own on ground so many steps high ([stands]): the cover
  /// of the row on the spots from [layer] on, and every later row that may
  /// reach up into the box, its top no farther below it than [_rise]
  /// ([tops] says how high each row's top stands): its cover, and its
  /// ground over the cells of it that rise higher than the ground one of
  /// them stands on, within that one's box. Only such a cell hides what
  /// stands there behind it; a cell as high or lower lies under its feet,
  /// even where its top is drawn beside them. A cell is drawn within the
  /// width of its top, so each is drawn again alone, clipped to that. The
  /// cells of the land, [n] a side, stand as high as [heights] say.
  static void _paintFront(
    Canvas canvas,
    WorldRows rows,
    Float64List tops,
    Float64List heights,
    int n,
    int row,
    int layer,
    Rect box,
    List<(Rect, double)> stands,
  ) {
    canvas
      ..save()
      ..clipRect(box);
    final cover = rows.cover[row];
    if (cover != null) {
      for (var k = layer; k < _layers; k++) {
        canvas.drawPicture(cover[k]);
      }
    }
    const half = _tw / 2;
    for (var sum = row + 1; sum < rows.length; sum++) {
      if (tops[sum] - _rise > box.bottom) continue;
      final g = rows.ground[sum];
      if (g != null) {
        final last = (box.right / half).ceil() + 1;
        for (var d = (box.left / half).floor() - 1; d <= last; d++) {
          if ((sum + d).isOdd) continue;
          final x = (sum + d) ~/ 2, y = (sum - d) ~/ 2;
          if (x < 0 || y < 0 || x >= n || y >= n) continue;
          final h = heights[y * n + x];
          final strip = Rect.fromLTRB(
            (d - 1) * half,
            box.top,
            (d + 1) * half,
            box.bottom,
          );
          for (final (own, ground) in stands) {
            if (h <= ground || !own.overlaps(strip)) continue;
            canvas
              ..save()
              ..clipRect(own.intersect(strip))
              ..drawPicture(g)
              ..restore();
          }
        }
      }
      for (final p in rows.cover[sum] ?? const <ui.Picture>[]) {
        canvas.drawPicture(p);
      }
    }
    canvas.restore();
  }

  /// The animals of one row, from the back, in clusters that share what
  /// stands in front of them: those whose boxes touch, and the clusters
  /// whose boxes round them touch, each with the box round its own and its
  /// animals from the back. So the boxes of two clusters never meet, and
  /// what one draws again over its box never falls on the other's.
  static List<({Rect box, List<_Standing> members})> _clusters(
    List<_Standing> row,
  ) {
    final boxes = [for (final a in row) a.box];
    final members = [
      for (var i = 0; i < row.length; i++) [i],
    ];
    var merged = true;
    while (merged) {
      merged = false;
      for (var i = 0; i < boxes.length && !merged; i++) {
        for (var j = i + 1; j < boxes.length && !merged; j++) {
          if (!boxes[i].overlaps(boxes[j])) continue;
          boxes[i] = boxes[i].expandToInclude(boxes[j]);
          members[i].addAll(members[j]);
          boxes.removeAt(j);
          members.removeAt(j);
          merged = true;
        }
      }
    }
    return [
      for (var c = 0; c < boxes.length; c++)
        (box: boxes[c], members: [for (final i in members[c]..sort()) row[i]]),
    ];
  }

  /// How far above the centre of its highest top a row reaches at most, in
  /// the land's units: a tree, about 14 tall, on the back spot of a cell
  /// half a cell's height ([_th]) behind its centre, with room to spare.
  static const _rise = 30.0;

  /// The kept image of the land is laid pixel for pixel.
  static final _imagePaint = Paint()..filterQuality = FilterQuality.none;

  @override
  bool shouldRepaint(WorldPainter oldDelegate) =>
      !identical(oldDelegate.world, world) ||
      oldDelegate._revision != _revision ||
      oldDelegate._tick != _tick ||
      oldDelegate.brightness != brightness ||
      oldDelegate.showForest != showForest ||
      oldDelegate.showFood != showFood ||
      oldDelegate.animateAnimals != animateAnimals ||
      oldDelegate.pixelRatio != pixelRatio ||
      !identical(oldDelegate.picture, picture);

  /// What the point [at] of a page of [size] shows of [world]'s map, as
  /// [paint] last drew it with [picture]: the animal drawn there nearest
  /// the front, with the cell it stands on, or else the cell whose top or
  /// raised side is drawn there nearest the front. Null where the page
  /// shows no cell of the map, and before [picture] recorded [world].
  ///
  /// An animal is taken by the box its body and legs stand in, a little
  /// wider, so a small one is not missed. A person drawn there nearer the
  /// front gives the cell they stand on, with no animal.
  static MapPoint? pick(
    World world,
    WorldPicture picture,
    Size size,
    Offset at,
  ) {
    if (size.isEmpty || !identical(picture._world, world)) return null;
    final heights = picture._heights;
    final land = world.land;
    final n = land.size;
    if (heights.length != n * n) return null;
    final rect = WorldPainter._rectOf(size, world, picture.leaderOf(world));
    final s = rect.width / _landSize(land).width;
    // The point in the land's own units, as [paint] draws them.
    final lx = (at.dx - rect.center.dx) / s;
    final ly = (at.dy - rect.center.dy) / s - _lh;
    final groundCell = _groundCellAt(world, heights, lx, ly);
    final f = world.stepFraction;
    // Whether the ground of a cell nearer the front rises over [a] there.
    bool behind(_Standing a) =>
        groundCell != null &&
        groundCell % n + groundCell ~/ n > a.row &&
        heights[groundCell] > a.ground;
    for (final drawn in _Animals.place(
      world,
      heights,
      showForest: picture._showForest,
      fogged: picture._fogOver(world),
    ).reversed) {
      final _Animal a;
      switch (drawn) {
        case _Person(:final p):
          // A person is taken by their box and shows the cell they stand
          // on, hiding what is behind them.
          if (!drawn.box.contains(Offset(lx, ly)) || behind(drawn)) continue;
          final x = p.px + (p.x - p.px) * f;
          final y = p.py + (p.y - p.py) * f;
          return (cell: y.floor() * n + x.floor(), animal: null);
        case _Animal():
          a = drawn;
      }
      final look = a.a.species.look;
      final k = AnimalSigns.scale * (a.a.age < 1 ? 0.6 : 1.0);
      final custom = AnimalModels.supports(a.a.species);
      final half = custom
          ? 12 * (a.a.age < 1 ? 0.6 : 1) * animalModelScale(a.a.species) + 1
          : look.len * k * 0.6 + 1;
      final feet = a.cy - a.fall;
      if ((lx - a.cx).abs() <= half &&
          ly <= feet + 1 &&
          ly >=
              feet -
                  (custom
                      ? 19 *
                            (a.a.age < 1 ? 0.6 : 1) *
                            animalModelScale(a.a.species)
                      : (look.leg + look.h * 1.4) * k) -
                  1) {
        if (behind(a)) continue;
        final x = a.a.px + (a.a.x - a.a.px) * f;
        final y = a.a.py + (a.a.y - a.a.py) * f;
        return (cell: y.floor() * n + x.floor(), animal: a.a);
      }
    }
    return groundCell == null ? null : (cell: groundCell, animal: null);
  }
}

bool _triangleContains(Offset p, Offset a, Offset b, Offset c) {
  double cross(Offset a, Offset b, Offset c) =>
      (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
  if (cross(a, b, c).abs() < 1e-9) return false;
  final ab = cross(a, b, p), bc = cross(b, c, p), ca = cross(c, a, p);
  return (ab >= -1e-8 && bc >= -1e-8 && ca >= -1e-8) ||
      (ab <= 1e-8 && bc <= 1e-8 && ca <= 1e-8);
}

bool _quadContains(Offset p, Offset a, Offset b, Offset c, Offset d) =>
    _triangleContains(p, a, b, c) || _triangleContains(p, a, c, d);

/// The nearest recorded plateau or vertical face.
int? _groundCellAt(World world, Float64List heights, double lx, double ly) {
  final land = world.land,
      n = land.size,
      u = lx / (_tw / 2),
      q = Offset(lx, ly);
  for (var sum = 2 * n - 2; sum >= 0; sum--) {
    for (var d = u.floor() - 1; d <= u.ceil() + 1; d++) {
      if ((sum + d).isOdd) continue;
      final x = (sum + d) ~/ 2, y = (sum - d) ~/ 2;
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      final i = y * n + x, h = heights[i];
      if (h < 0 || (lx - d * _tw / 2).abs() > _tw / 2) continue;
      final cx = d * _tw / 2, base = (sum - (n - 1)) * _th / 2;
      final left = y + 1 < n ? heights[i + n] : -1.0;
      final right = x + 1 < n ? heights[i + 1] : -1.0;
      final cy = base - h * _lh;
      final north = Offset(cx, cy - _th / 2),
          east = Offset(cx + _tw / 2, cy),
          south = Offset(cx, cy + _th / 2),
          west = Offset(cx - _tw / 2, cy);
      if (_quadContains(q, north, east, south, west)) return i;
      if (h > left &&
          _quadContains(
            q,
            west,
            south,
            Offset(cx, base + _th / 2 - left * _lh),
            Offset(cx - _tw / 2, base - left * _lh),
          )) {
        return i;
      }
      if (h > right &&
          _quadContains(
            q,
            south,
            east,
            Offset(cx + _tw / 2, base - right * _lh),
            Offset(cx, base + _th / 2 - right * _lh),
          )) {
        return i;
      }
    }
  }
  return null;
}

/// What a point of the page shows of the map ([WorldPainter.pick]): the
/// [cell] drawn there, and the animal there, if one is.
typedef MapPoint = ({int cell, Creature? animal});

/// The land of a world recorded as pictures, row by row ([WorldRows]): the
/// ground of each row and its cover spot by spot, kept while the world's
/// [World.revision] and the brightness stay the same.
///
/// A new revision records anew only the rows of the cells it changed, where
/// the world tells them ([World.changedSince]), as the steps of a fire do;
/// else, as for a new brightness, another world or the people's fog
/// falling over it, it records new pictures of every row. Pictures recorded anew dispose of those they replace. The
/// owner of this object — the page that shows the map — calls [dispose]
/// when it goes.
///
/// The fog that falls while the map is watched creeps in ([fogCreepTicks]):
/// from the unseen cell farthest from the people's camp to the nearest, so
/// that a cell not yet come to by its front is drawn as it was, with its
/// forest, its animals and its fire. The front moves in [fogCreepSteps]
/// steps, each recording anew only the rows of the cells it came over.
/// The world knows nothing of it: its fog lay whole from the first. A
/// world first drawn under its fog, one read back or a page opened anew,
/// shows it whole at once, and so does a fog fallen while no frame was
/// drawn for longer than the creep takes. A second coming lays no fog.
///
/// It keeps, too, the land of the rows as an image of a page
/// ([WorldPainter.pixelRatio]): made on a frame that draws the same rows
/// at the same size as the frame before it, so a land that changes on
/// every frame, rising out of the sea or under a window being resized,
/// makes none.
final class WorldPicture {
  /// The gait of each animal walking, by its number ([Creature.id]): the
  /// world's new nature on a land changed ([World.nature]) has new objects
  /// of the same animals.
  final _gaits = <int, AnimalGait>{};
  final _peopleGaits = <int, PersonGait>{};
  WorldRows? _rows;

  /// Whether [_rows] were recorded under the people's fog (`People.fog`):
  /// the fog falling over a world seen whole records every row anew.
  bool _fogged = false;

  /// The fog creeping in over [_world] as [_rows] were recorded; null while
  /// it lies whole, or none lies.
  _Creep? _creep;

  /// The world's tick on the last frame asked for: a fog not there then
  /// fell after it.
  int _lastTick = -1;

  /// How many ticks of the world the fog takes to creep in: 3 seconds of
  /// it. It goes with the world: it stands while the world stands, and
  /// goes the faster the faster the world goes.
  static const fogCreepTicks = 3 * World.ticksPerSecond;

  /// How many steps the front of the creeping fog moves in.
  static const fogCreepSteps = 10;

  var _recordings = 0;

  /// The id of the tribe the page follows; none before any tribe is seen.
  int? _leader;

  /// The tribe the page follows in [world]: the one with the most people,
  /// the lower `id` where equal. The leader before holds while it lives,
  /// until another tribe is more than a quarter bigger. Null with no
  /// tribe. The choice lives here, not in the world, and is not saved.
  Tribe? leaderOf(World world) {
    final tribes = world.people.tribes;
    final best = WorldPainter._biggest(tribes);
    if (best == null) {
      _leader = null;
      return null;
    }
    final held = tribes.where((t) => t.id == _leader).firstOrNull;
    final leader =
        held != null && best.people.length * 4 <= held.people.length * 5
        ? held
        : best;
    _leader = leader.id;
    return leader;
  }

  /// How many times this picture recorded rows of the land, all of them or
  /// only those a new revision changed.
  @visibleForTesting
  int get recordings => _recordings;

  /// The land as an image, and the rows, page size, place of the land on
  /// the page and pixel ratio it was made for, or the last frame asked for.
  ui.Image? _land;
  WorldRows? _landRows;
  Size _landSize = Size.zero;
  Rect _landRect = Rect.zero;
  double _landRatio = 0;

  /// How high the top of each row stands at most, in the land's units, as
  /// [_rows] are shown.
  Float64List _tops = Float64List(0);

  /// Recorded height for ordinary ground, highest surface vertex for a
  /// mountain, and -1 outside the map.
  Float64List _heights = Float64List(0);

  /// The actual recorded plateau height, or -1 off the map.
  @visibleForTesting
  double recordedHeight(int cell) => _heights[cell];

  /// The gait [a] walks in on the frames drawn; null while it walks none.
  @visibleForTesting
  AnimalGait? gaitOf(Creature a) => _gaits[a.id];

  /// The renderer-owned locomotion of a person visible in the last frame.
  PersonGait? personGaitOf(Person p) => _peopleGaits[p.id];

  /// Whether the fog lies over [cell] on the frames drawn: one the people
  /// have not seen, come to by the front of the fog where it creeps in.
  @visibleForTesting
  bool fogLiesOver(int cell) {
    final world = _world;
    return world != null && (_fogOver(world)?.call(cell) ?? false);
  }

  /// Which cells of [world], drawn with these rows, lie under the fog;
  /// null where no fog lies.
  bool Function(int cell)? _fogOver(World world) {
    final fog = world.people.fog;
    if (fog == null) return null;
    final creep = _creep;
    if (creep == null) return (i) => !fog.isSeen(i);
    return (i) => !fog.isSeen(i) && creep.covers(i);
  }

  /// The cells of each row burning when [_rows] were recorded.
  List<List<int>> _burning = const [];

  /// The cells of each row whose lava glowed when [_rows] were recorded.
  List<List<int>> _hot = const [];

  World? _world;
  int _revision = -1;
  Brightness? _brightness;
  bool _showForest = true;
  bool _disposed = false;

  /// The land of [world] as it is now, in its own units, row by row (see
  /// [WorldRows]).
  ///
  /// The pictures stay owned by this object; callers must not dispose of
  /// them, and they are disposed of on the next call that records new ones.
  /// The same rows come back while nothing is recorded anew: also for a
  /// new revision that changed no cell ([World.changedSince]).
  WorldRows of(World world, Brightness brightness, {bool showForest = true}) {
    if (_disposed) throw StateError('WorldPicture used after dispose');
    final kept = _rows;
    final fogged = world.people.fog != null;
    final lastTick = _lastTick;
    _lastTick = world.tick;
    final same = kept != null && identical(world, _world);
    if (!same || !fogged) {
      _creep = null;
    } else if (!_fogged) {
      // The fog fell since the last frame, on the owner's eyes.
      _creep = _Creep.after(world, lastTick, leaderOf(world));
    }
    // The rows the front of the creeping fog came over since the last
    // frame; once it came to the nearest cell, the fog lies whole.
    final crept = _creep?.advance(world.tick) ?? const <int>{};
    if (_creep?.whole ?? false) _creep = null;
    if (same &&
        brightness == _brightness &&
        showForest == _showForest &&
        fogged == _fogged) {
      if (world.revision == _revision && crept.isEmpty) return kept;
      final cells = world.changedSince(_revision);
      // A revision that changed no cell, as each step of a volcano that
      // smokes: the rows, and the image of them, stay as they are.
      if (cells != null && cells.isEmpty && crept.isEmpty) {
        _revision = world.revision;
        return kept;
      }
      if (cells != null) {
        _revision = world.revision;
        _recordings++;
        final n = world.land.size;
        final only = {for (final i in cells) i % n + i ~/ n, ...crept};
        // The fog of a cell thins by the fog of the cells it shares a
        // corner with (`_LandRecorder._fogAt`), two rows off either way:
        // a cell changed, theirs is drawn anew too.
        final near = !fogged
            ? only
            : {
                for (final r in only)
                  for (var d = -2; d <= 2; d++)
                    if (r + d >= 0 && r + d <= 2 * n - 2) r + d,
              };
        final (:rows, :heights, :burning, :hot) = _LandRecorder.record(
          world,
          brightness,
          showForest: showForest,
          fogged: _fogOver(world),
          over: (rows: kept, burning: _burning, hot: _hot, only: near),
        );
        _heights = heights;
        _tops = _rowTops(n, heights);
        _burning = burning;
        _hot = hot;
        return _rows = rows;
      }
    }
    if (!identical(_world, world)) {
      _gaits.clear();
      _peopleGaits.clear();
    }
    _free();
    _world = world;
    _revision = world.revision;
    _brightness = brightness;
    _showForest = showForest;
    _fogged = fogged;
    _recordings++;
    final (:rows, :heights, :burning, :hot) = _LandRecorder.record(
      world,
      brightness,
      showForest: showForest,
      fogged: _fogOver(world),
    );
    _heights = heights;
    _tops = _rowTops(world.land.size, heights);
    _burning = burning;
    _hot = hot;
    return _rows = rows;
  }

  /// Whether it keeps the land as an image.
  @visibleForTesting
  bool get keepsImage => _land != null;

  /// The land of [rows] as an image of a page of [size], the land at [rect]
  /// on it ([WorldPainter.landRect]), at [ratio] device pixels to a logical
  /// one, [paint] drawing it in logical pixels; null unless the last call
  /// asked for the same, the call before it making it.
  ui.Image? _image(
    WorldRows rows,
    Size size,
    Rect rect,
    double ratio,
    void Function(Canvas canvas) paint,
  ) {
    final same =
        identical(rows, _landRows) &&
        size == _landSize &&
        rect == _landRect &&
        ratio == _landRatio;
    if (same && _land != null) return _land;
    _land?.dispose();
    _land = null;
    _landRows = rows;
    _landSize = size;
    _landRect = rect;
    _landRatio = ratio;
    if (!same) return null;
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder)..scale(ratio));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (size.width * ratio).ceil(),
      (size.height * ratio).ceil(),
    );
    picture.dispose();
    return _land = image;
  }

  /// How high the top of each row of a land [n] cells a side stands at
  /// most, its cells as high as [heights] say.
  static Float64List _rowTops(int n, Float64List heights) {
    final tops = Float64List(2 * n - 1)..fillRange(0, 2 * n - 1, 1e9);
    for (var i = 0; i < n * n; i++) {
      final sum = i % n + i ~/ n;
      final y = (sum - (n - 1)) * _th / 2 - heights[i] * _lh;
      if (y < tops[sum]) tops[sum] = y;
    }
    return tops;
  }

  void _free() {
    for (final p in _rows?.pictures ?? const <ui.Picture>[]) {
      p.dispose();
    }
    _rows = null;
    _land?.dispose();
    _land = null;
    _landRows = null;
  }

  /// Frees the pictures. The object cannot be used after.
  void dispose() {
    _gaits.clear();
    _peopleGaits.clear();
    _creep = null;
    _free();
    _burning = const [];
    _hot = const [];
    _world = null;
    _disposed = true;
  }
}

/// The people's fog creeping in over a world as [WorldPicture] draws it,
/// from the cell the people have not seen farthest from their camp to the
/// nearest: a cell unseen lies under it once the front has come to it.
///
/// Its distances are measured on the map, in cells, from the camp the
/// people stood at on the first frame of the fog. The front reaches the
/// nearest unseen cell [WorldPicture.fogCreepTicks] ticks of the world
/// after the last frame drawn without the fog, in
/// [WorldPicture.fogCreepSteps] steps, the first of them on that first
/// frame.
final class _Creep {
  _Creep._(this._from, this._x, this._y, this._n, this._near, this._far);

  /// The creep of the fog that lies over [world] and did not on the frame
  /// drawn at tick [since]; null where it fell longer ago than the creep
  /// takes, there is no camp to creep towards or no cell left unseen.
  static _Creep? after(World world, int since, Tribe? leader) {
    final fog = world.people.fog;
    final camp = leader?.camp;
    if (fog == null || camp == null || since < 0) return null;
    final land = world.land;
    final n = land.size;
    final x = camp % n;
    final y = camp ~/ n;
    var near = double.infinity;
    var far = double.negativeInfinity;
    for (var i = 0; i < n * n; i++) {
      if (!land.inside[i] || fog.isSeen(i)) continue;
      final d = _distance(i % n - x, i ~/ n - y);
      near = math.min(near, d);
      far = math.max(far, d);
    }
    if (near > far) return null;
    final creep = _Creep._(since, x, y, n, near, far)..advance(world.tick);
    return creep.whole ? null : creep;
  }

  /// The tick of the last frame drawn without the fog: the creep's start.
  final int _from;

  /// The camp's cell, `(x, y)`, on a map [_n] cells a side.
  final int _x, _y, _n;

  /// How far from the camp the nearest and the farthest cell unseen lay
  /// when the fog fell.
  final double _near, _far;

  /// How many steps the front has made: 0 until the first [advance], then
  /// 1 to [WorldPicture.fogCreepSteps].
  int _step = 0;

  static const _steps = WorldPicture.fogCreepSteps;

  /// Whether the front came to the nearest cell: the fog lies whole.
  bool get whole => _step >= _steps;

  static double _distance(int dx, int dy) =>
      math.sqrt((dx * dx + dy * dy).toDouble());

  /// How far from the camp the front lies after [step] steps: a cell as
  /// far or farther lies under the fog. On the last step every cell does.
  double _frontAt(int step) => step >= _steps
      ? double.negativeInfinity
      : _far - (_far - _near) * step / _steps;

  /// Whether the front has come to cell [i].
  bool covers(int i) => _distance(i % _n - _x, i ~/ _n - _y) >= _frontAt(_step);

  /// Moves the front on to where it is at [tick]; returns the rows, by
  /// their `x + y`, of the cells it came over.
  Set<int> advance(int tick) {
    final step = ((tick - _from) * _steps / WorldPicture.fogCreepTicks)
        .ceil()
        .clamp(1, _steps);
    if (step <= _step) return const {};
    final was = _frontAt(_step);
    final now = _frontAt(step);
    _step = step;
    final rows = <int>{};
    for (var i = 0; i < _n * _n; i++) {
      final d = _distance(i % _n - _x, i ~/ _n - _y);
      if (d >= now && d < was) rows.add(i % _n + i ~/ _n);
    }
    return rows;
  }
}

/// The land of a world as [WorldPicture] records it: for each row of cells,
/// whose `x + y` is the index into the lists, the [ground] of its cells and
/// the [cover] standing on them, stones, trees, bushes and dead trunks, in
/// a picture for each spot of a cell ([Trunks.spots]) from the back, the
/// stones and berries with the first; null for a row with no cell of the
/// map. Cell `(x, y)` stands centred at
/// `((x - y) * 12, (x + y - (size - 1)) * 6)`, lifted 4 for each step of
/// height; laid from the first row to the last, ground before cover, the
/// pictures show the land as it is.
final class WorldRows {
  WorldRows._(List<ui.Picture?> ground, List<List<ui.Picture>?> cover)
    : ground = List.unmodifiable(ground),
      cover = List.unmodifiable(cover);

  final List<ui.Picture?> ground;
  final List<List<ui.Picture>?> cover;

  /// How many rows there are: one for each sum of `x` and `y`.
  int get length => ground.length;

  /// Every picture of the rows.
  Iterable<ui.Picture> get pictures =>
      [...ground, for (final c in cover) ...?c].nonNulls;
}

/// The pictures of a row's cover: one for each spot of a cell.
const _layers = 3;

/// Rows recorded before, with the cells of each that burn and whose lava
/// glows, over which [_LandRecorder.record] records anew [only] the rows it
/// names.
typedef _Over = ({
  WorldRows rows,
  List<List<int>> burning,
  List<List<int>> hot,
  Set<int> only,
});

/// The flames and the smoke of a burning cell, as the nature sketch's
/// `drawFlame` draws them: three tongues of fire flickering as time goes,
/// and a puff of smoke rising and fading. They are drawn on every frame,
/// not recorded with the land, so they flicker while the land stays.
abstract final class _Flames {
  static const _k = AnimalSigns.scale;
  static const _outer = Color(0xE6F2662B);
  static const _inner = Color(0xE6FFD23F);
  static final _fill = Paint();
  static final _path = Path();

  /// The box the fire on cell [i] of [world], whose cells stand [heights]
  /// high, is drawn within, its smoke too, with room to spare.
  static Rect box(World world, Float64List heights, int i) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    return Rect.fromLTRB(cx - 14, cy - 32 * _k, cx + 14, cy + 4);
  }

  /// Draws the fire on cell [i] of [world], whose cells stand [heights]
  /// high, at [time] seconds of the world.
  static void paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    double time,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    for (var k = 0; k < 3; k++) {
      final ph = time * 7 + i * 1.7 + k * 2.1;
      final h = (6 + 3 * math.sin(ph)) * _k;
      final ox = (k - 1) * 2.4 * _k;
      _path
        ..reset()
        ..moveTo(cx + ox - 1.8 * _k, cy - _k)
        ..quadraticBezierTo(
          cx + ox + math.sin(ph) * 1.2 * _k,
          cy - h * 1.2,
          cx + ox + 1.8 * _k,
          cy - _k,
        );
      _fill.color = k == 1 ? _inner : _outer;
      canvas.drawPath(_path, _fill);
    }
    final rise = (time * 0.8 + i * 0.37) % 1;
    _fill.color = Color.fromRGBO(70, 70, 70, 0.35 * (1 - rise));
    canvas.drawCircle(
      Offset(cx + math.sin(time + i) * 2 * _k, cy - (10 + rise * 14) * _k),
      (2.5 + rise * 3) * _k,
      _fill,
    );
  }
}

/// The glowing lava of a cell ([Volcano.heat]): its top aglow, the
/// brighter the hotter it still is, with two yellow pools drifting on it,
/// all flickering as time goes; cooling, it darkens into the stone the land
/// is recorded with. Drawn on every frame, not recorded with the land, as
/// the flames are.
abstract final class _Lava {
  static const _hot = Color(0xFFFF7A1F);
  static const _cooled = Color(0xFF5A1A0C);
  static const _seam = Color(0xFFFFD24A);
  static final _fill = Paint();
  static final _path = Path();

  /// Draws the lava on cell [i] of [world], whose cells stand [heights]
  /// high, at [time] seconds of the world. Returns the box it is drawn
  /// within and the height of its ground, for what stands in front of it
  /// to be drawn again over it.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    double time,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    final hot = (world.nature.volcano.heat[i] / Nature.secondsPerYear).clamp(
      0.0,
      1.0,
    );
    final flicker = 0.85 + 0.15 * math.sin(time * 3.1 + i * 1.7);
    _diamond(cx, cy);
    _fill.color = Color.lerp(
      _cooled,
      _hot,
      hot,
    )!.withValues(alpha: math.sqrt(hot) * flicker);
    canvas.drawPath(_path, _fill);
    for (var k = 0; k < 2; k++) {
      final a = math.sin(i * 2.7 + k * 4.1 + time * 0.5);
      final b = math.cos(i * 1.9 + k * 2.3 + time * 0.4);
      _fill.color = _seam.withValues(alpha: hot * flicker * (1 - k * 0.3));
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx + a * 3.5, cy + b * 1.5),
          width: 7 - k * 2.5,
          height: 3.0 - k,
        ),
        _fill,
      );
    }
    return (
      Rect.fromLTRB(cx - _tw / 2, cy - _th / 2, cx + _tw / 2, cy + _th / 2),
      heights[i],
    );
  }

  /// Sets [_path] to the top of a cell centred at `(cx, cy)`.
  static void _diamond(double cx, double cy) {
    const w = _tw / 2, h = _th / 2;
    _path
      ..reset()
      ..moveTo(cx - w, cy)
      ..lineTo(cx, cy - h)
      ..lineTo(cx + w, cy)
      ..lineTo(cx, cy + h)
      ..close();
  }
}

/// The land people ate ([FoodStock.eatenCells]), when [WorldPainter.showFood]
/// asks for it: the top of each eaten cell out of the fog tinted brown, the
/// less food left on it ([FoodStock.left]) the deeper.
abstract final class _Eaten {
  static const _tint = Color(0xFF7A3B12);

  /// The deepest tint, over a cell with nothing left.
  static const _deepest = 0.6;

  /// The tints are drawn in this many steps of depth, a path each.
  static const _steps = 10;
  static final _fill = Paint();

  /// Draws the eaten cells of [world], whose cells stand [heights] high,
  /// but those [fogged].
  static void paint(
    Canvas canvas,
    World world,
    Float64List heights,
    bool Function(int) fogged,
  ) {
    final food = world.people.food;
    if (food == null) return;
    final n = world.land.size;
    final paths = List<Path?>.filled(_steps + 1, null);
    for (final i in food.eatenCells) {
      if (fogged(i)) continue;
      final step = ((1 - food.left(i)) * _steps).ceil();
      if (step <= 0) continue;
      final x = i % n, y = i ~/ n;
      final cx = (x - y) * _tw / 2;
      final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
      const w = _tw / 2, h = _th / 2;
      (paths[step] ??= Path())
        ..moveTo(cx - w, cy)
        ..lineTo(cx, cy - h)
        ..lineTo(cx + w, cy)
        ..lineTo(cx, cy + h)
        ..close();
    }
    for (var step = 1; step <= _steps; step++) {
      final path = paths[step];
      if (path == null) continue;
      _fill.color = _tint.withValues(alpha: _deepest * step / _steps);
      canvas.drawPath(path, _fill);
    }
  }
}

/// The people's camp (`Tribe.camp`): a patch of trodden earth on the
/// ground of its cell, with its hearth (`People.hearthAt`): none, a ring
/// of stones round a dark fireplace, or the ring with fire in it
/// ([paintHearthFire]); the land of a settlement (`People.settlements`)
/// the patch alone. Drawn on every frame, as the lava is, so the camp
/// moves without a new picture of the land.
abstract final class _Camp {
  static const _earth = 0xD98A6A48;
  static const _ash = 0xFF3E3329;
  static const _stone = 0xFF9C958C;
  static final _fill = Paint();

  /// Draws the camp on cell [i] of [world], whose cells stand [heights]
  /// high, in [brightness], with [hearth], its fire at [time] seconds of
  /// the world. Returns the box it is drawn within and the height of its
  /// ground, for what stands in front of it to be drawn again over it.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    Brightness brightness, {
    Hearth hearth = Hearth.cold,
    double time = 0,
  }) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    _fill.color = tint(_earth);
    final patch = Rect.fromCenter(
      center: Offset(cx, cy),
      width: _tw * 0.75,
      height: _th * 0.75,
    );
    canvas.drawOval(patch, _fill);
    if (hearth == Hearth.none) return (patch.inflate(1), heights[i]);
    _fill.color = tint(_ash);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy), width: 4, height: 2),
      _fill,
    );
    _fill.color = tint(_stone);
    for (var k = 0; k < 6; k++) {
      final a = k * math.pi / 3;
      canvas.drawCircle(
        Offset(cx + math.cos(a) * 3.2, cy + math.sin(a) * 1.6),
        0.7,
        _fill,
      );
    }
    if (hearth == Hearth.lit) {
      paintHearthFire(canvas, Offset(cx, cy), time + i * 0.61, dim);
      return (
        patch
            .inflate(1)
            .expandToInclude(
              Rect.fromLTRB(cx - 3, cy - _hearthHigh, cx + 3, cy),
            ),
        heights[i],
      );
    }
    return (patch.inflate(1), heights[i]);
  }
}

/// A quarry (`People.quarries`), or rock worked out (`People.worked`): a
/// light scar of broken stone, a third lighter than the rock, over half
/// its cell; a quarry has dark ledges stepped down it, rock worked out
/// lies smooth. At a camp, a settlement or a dwelling it is smaller and
/// stands aside from the hearth. Drawn on every frame, as the camp is.
abstract final class _Quarry {
  static const _scar = 0xFFBDB8B2;
  static const _ledge = 0xFF6E6862;
  static final _fill = Paint();
  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = .7;

  /// Draws the quarry on cell [i] of [world], or the rock [worked] out
  /// there, whose cells stand [heights] high, in [brightness]. Returns the
  /// box it is drawn within and the height of its ground, for what stands
  /// in front of it to be drawn again over it.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    Brightness brightness, {
    required bool worked,
  }) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final people = world.people;
    final aside =
        people.tribes.any((t) => t.camp == i) ||
        people.settlementOn(i) != null ||
        people.dwellingsAt(i).isNotEmpty;
    final cx = (x - y) * _tw / 2 - (aside ? _tw * 0.22 : 0);
    final cy =
        (x + y - (n - 1)) * _th / 2 - heights[i] * _lh + (aside ? 1.5 : 0);
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    final hw = _tw * (aside ? .16 : .3), hh = _th * (aside ? .16 : .3);
    _fill.color = tint(_scar);
    canvas.drawPath(
      Path()
        ..moveTo(cx, cy - hh)
        ..lineTo(cx + hw, cy)
        ..lineTo(cx, cy + hh)
        ..lineTo(cx - hw, cy)
        ..close(),
      _fill,
    );
    if (!worked) {
      // Ledges stepped down the scar, along its far side.
      _line.color = tint(_ledge);
      for (final f in const [-.35, .05, .45]) {
        canvas.drawLine(
          Offset(cx - hw * .55 + f * hw * .5, cy + f * hh - hh * .25),
          Offset(cx + hw * .35 + f * hw * .5, cy + f * hh - hh * .7),
          _line,
        );
      }
    }
    return (
      Rect.fromLTRB(cx - hw, cy - hh, cx + hw, cy + hh).inflate(1),
      heights[i],
    );
  }
}

/// Whether a person on cell [i] of [world] wades: where an animal swims, but
/// not in a marsh, and not on the water of a ready raft, which they ride
/// over.
@visibleForTesting
bool personWades(World world, int i) {
  final water = world.land.water[i];
  return water != Water.none &&
      water != Water.marsh &&
      !world.people.mapOf(world).afloat[i];
}

/// The crossings of the people: the stones of a ford across its river cell,
/// and a raft ([Ferry]), tied of poles laid side by side along the way over
/// the water, where it is on its way between the last step and this one,
/// or, while it is being tied, a few poles lying loose at its near landing.
/// Drawn on every frame, as the camp is.
abstract final class _Crossing {
  static const _pole = 0xFF5E4630;
  static const _lashing = 0xFF3A2C1E;
  static final _fill = Paint();
  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  static const _wake = 0x99D6E6EE;

  /// The screen vector of [a] cells along the map's x and [b] along its y.
  static Offset _along(double a, double b) =>
      Offset((a - b) * _tw / 2, (a + b) * _th / 2);

  /// Where the tied raft [ferry] is on a map [n] across, [f] of the way
  /// from where it was before the last step to where it is now.
  static (double, double) _middle(Ferry ferry, int n, double f) =>
      ferry.middle(n, on: ferry.was + (ferry.at - ferry.was) * f);

  /// The cell of the back end of the tied raft [ferry], the one drawn
  /// first, on a map [n] across, [f] of the way through the step.
  static int back(Ferry ferry, int n, double f) {
    final (x, y) = _middle(ferry, n, f);
    final (dx, dy) = ferry.way(n);
    // Just inside its ends, for an end against a bank to lie on the water.
    final end = (dx + dy > 0 ? -1 : 1) * (Ferry.length / 2 - 0.01);
    return (y + dy * end).floor() * n + (x + dx * end).floor();
  }

  /// Draws the stones of the ford on river cell [i] of [world], whose cells
  /// stand [heights] high, in [brightness]: in a row from bank to bank,
  /// along the axis its banks lie on. Returns the box it is drawn within
  /// and the height of its ground.
  static (Rect, double) ford(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    Brightness brightness,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final walk = world.people.mapOf(world).walk;
    final along = x > 0 && x < n - 1 && walk[i - 1] && walk[i + 1];
    final c = Offset(
      (x - y) * _tw / 2,
      (x + y - (n - 1)) * _th / 2 - heights[i] * _lh,
    );
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    var box = Rect.fromCircle(center: c, radius: 0);
    for (var k = 0; k < 5; k++) {
      final t = (k - 2) * 0.17;
      final side = k.isEven ? 0.05 : -0.05;
      final at = c + (along ? _along(t, side) : _along(side, t));
      final stone = Rect.fromCenter(center: at, width: 3.4, height: 2.2);
      _fill.color = tint(_Camp._ash);
      canvas.drawOval(stone.translate(0, 0.7), _fill);
      _fill.color = tint(_Camp._stone);
      canvas.drawOval(stone, _fill);
      box = box.expandToInclude(stone.inflate(1).translate(0, 0.7));
    }
    return (box, heights[i]);
  }

  /// Draws the raft [ferry] on cell [i] of [world], whose cells stand
  /// [heights] high, in [brightness]: tied, five poles laid side by side
  /// along the way over the water where it is on it ([Ferry.middle]),
  /// bound by two lashings across them, and going over in this step (from
  /// [Ferry.was] to [Ferry.at], as it is drawn), two light streaks of its
  /// wake behind it; not tied yet, three poles lying loose at the
  /// landing [i]. Returns the box it is drawn within and the height of its
  /// ground.
  static (Rect, double) raft(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    Ferry ferry,
    Brightness brightness,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final (wx, wy) = ferry.way(n);
    final dx = wx.toDouble(), dy = wy.toDouble();
    final (mx, my) = ferry.ready
        ? _middle(ferry, n, world.stepFraction)
        : (x + 0.5, y + 0.5);
    final c = Offset(
      (mx - my) * _tw / 2,
      (mx + my - n) * _th / 2 - heights[i] * _lh,
    );
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    var box = Rect.fromCircle(center: c, radius: 0);
    void pole(Offset from, Offset to, double width) {
      _line
        ..strokeWidth = width
        ..color = tint(_pole);
      canvas.drawLine(from, to, _line);
      box = box.expandToInclude(Rect.fromPoints(from, to).inflate(width + 1));
    }

    if (ferry.ready) {
      // In map steps of a cell, along the way and across it.
      Offset at(double along, double side) =>
          c + _along(dx * along - dy * side, dy * along + dx * side);
      // Where it goes on the picture, not where it is set to: set to go,
      // it still lies by the landing for the step, and come over, it lies
      // by the other only once the step ends.
      final going = (ferry.at - ferry.was).sign;
      if (going != 0) {
        final back = -going * (Ferry.length / 2 + 0.04);
        _line
          ..strokeWidth = 0.8
          ..color = tint(_wake);
        for (final side in [-0.2, 0.2]) {
          final from = at(back, side), to = at(back * 1.6, side * 1.5);
          canvas.drawLine(from, to, _line);
          box = box.expandToInclude(Rect.fromPoints(from, to).inflate(2));
        }
      }
      const half = Ferry.length / 2;
      for (var k = 0; k < 5; k++) {
        final side = (k - 2) * 0.13;
        pole(at(-half, side), at(half, side), 1.5);
      }
      for (final along in [-half / 2, half / 2]) {
        _line
          ..strokeWidth = 0.9
          ..color = tint(_lashing);
        canvas.drawLine(at(along, -0.3), at(along, 0.3), _line);
      }
      return (box.inflate(1), heights[i]);
    }
    // Loose poles on the ground, at slants, at the landing.
    pole(c + const Offset(-4.5, 0.4), c + const Offset(2.5, -1.8), 1.4);
    pole(c + const Offset(-3.5, 1.9), c + const Offset(4.0, 0.2), 1.4);
    pole(c + const Offset(-2.0, -1.2), c + const Offset(3.0, 2.2), 1.4);
    return (box.inflate(1), heights[i]);
  }
}

/// A pit dug for a well (`People.wells`), about a third of its cell: a
/// well with water a low ring of stones round dark water; a pit being dug
/// a ring of dug earth round a dark hole, its earth heaped beside; a dry
/// pit the ring and the hole alone. At a camp, a settlement or a
/// dwelling it stands aside from the hearth. Drawn on every frame, as the
/// camp is.
abstract final class _Well {
  static const _earth = 0xFF7A5A3C;
  static const _heap = 0xFF8C6B47;
  static const _hole = 0xFF2B2119;
  static const _stones = 0xFF77716A;
  static const _water = 0xFF15253A;
  static const _shine = 0xFF3B5B7E;
  static final _fill = Paint();

  /// Draws the pit [pit] on cell [i] of [world], whose cells stand
  /// [heights] high, in [brightness]. Returns the box it is drawn within
  /// and the height of its ground, for what stands in front of it to be
  /// drawn again over it.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    Pit pit,
    Brightness brightness,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final people = world.people;
    final aside =
        people.tribes.any((t) => t.camp == i) ||
        people.settlementOn(i) != null ||
        people.dwellingsAt(i).isNotEmpty;
    final cx = (x - y) * _tw / 2 + (aside ? _tw * 0.2 : 0);
    final cy =
        (x + y - (n - 1)) * _th / 2 - heights[i] * _lh + (aside ? 1.5 : 0);
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    final ring = Rect.fromCenter(
      center: Offset(cx, cy),
      width: _tw / 3,
      height: _th / 3,
    );
    final inner = Rect.fromCenter(
      center: Offset(cx, cy),
      width: _tw / 3 - 3,
      height: _th / 3 - 1.5,
    );
    var box = ring.inflate(1);
    if (pit == Pit.water) {
      _fill.color = tint(_Camp._stone);
      canvas.drawOval(ring.translate(0, -0.6), _fill);
      canvas.drawOval(ring, _fill);
      _fill.color = tint(_stones);
      for (var k = 0; k < 10; k++) {
        final a = k * math.pi / 5 + 0.3;
        canvas.drawCircle(
          Offset(
            cx + math.cos(a) * (_tw / 6 - 0.8),
            cy - 0.6 + math.sin(a) * (_th / 6 - 0.4),
          ),
          0.55,
          _fill,
        );
      }
      _fill.color = tint(_water);
      canvas.drawOval(inner.translate(0, -0.6), _fill);
      _fill.color = tint(_shine);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx - 0.8, cy - 0.9),
          width: 1.6,
          height: 0.6,
        ),
        _fill,
      );
      return (box.translate(0, -0.6).expandToInclude(box), heights[i]);
    }
    _fill.color = tint(_earth);
    canvas.drawOval(ring, _fill);
    _fill.color = tint(_hole);
    canvas.drawOval(inner, _fill);
    if (pit == Pit.digging) {
      final heap = Rect.fromCenter(
        center: Offset(cx + _tw / 6 + 1.2, cy - 0.6),
        width: 3.6,
        height: 2.6,
      );
      _fill.color = tint(_heap);
      canvas.drawOval(heap, _fill);
      box = box.expandToInclude(heap.inflate(1));
    }
    return (box, heights[i]);
  }
}

/// How high over its fireplace the fire of a hearth and its smoke reach,
/// in the painter's units: the room [paintHearthFire] takes.
const _hearthHigh = 13.0;

const _hearthOuter = Color(0xE6F2662B);
const _hearthInner = Color(0xE6FFD23F);
final _hearthFill = Paint();
final _hearthPath = Path();

/// Draws the fire of a burning hearth whose fireplace is at [at], at
/// [time] seconds, in the light [dim] gives the land: three tongues of
/// flame about three units high, orange round yellow, swaying and
/// flickering with the time, and a thin wisp of grey smoke over them,
/// rising some eight units and melting away. The flame gives its own
/// light, and is not dimmed.
@visibleForTesting
void paintHearthFire(Canvas canvas, Offset at, double time, double dim) {
  for (var k = 0; k < 3; k++) {
    final ph = time * 9 + k * 2.1;
    final h = (k == 1 ? 3.2 : 2.3) + 0.8 * math.sin(ph);
    final ox = (k - 1) * 0.9;
    final sway = math.sin(ph * 0.7) * 0.5;
    _hearthPath
      ..reset()
      ..moveTo(at.dx + ox - 0.8, at.dy)
      ..quadraticBezierTo(
        at.dx + ox - 0.5,
        at.dy - h * 0.6,
        at.dx + ox + sway,
        at.dy - h,
      )
      ..quadraticBezierTo(
        at.dx + ox + 0.5,
        at.dy - h * 0.6,
        at.dx + ox + 0.8,
        at.dy,
      )
      ..close();
    _hearthFill.color = k == 1 ? _hearthInner : _hearthOuter;
    canvas.drawPath(_hearthPath, _hearthFill);
  }
  final grey = _shade(0xFF8C8C8C, dim);
  for (var j = 0; j < 5; j++) {
    final up = (j + (time * 0.9) % 1) / 5;
    final alpha = (0x8C * (1 - up)).round();
    _hearthFill.color = Color(grey & 0x00FFFFFF | alpha << 24);
    canvas.drawCircle(
      Offset(
        at.dx + math.sin(time * 1.3 + up * 4) * 1.2 * up,
        at.dy - 4 - up * 8,
      ),
      0.5 + 0.6 * up,
      _hearthFill,
    );
  }
}

/// The palisade of a fenced settlement (`Settlement.fenced`): a row of
/// stakes, a third as high as a hut, along each side of a cell of it that
/// looks out of the fence. Drawn on every frame, as the camp is.
abstract final class _Palisade {
  /// The sides of a cell, by the neighbour beyond: x less, y less, x
  /// more, y more.
  static const west = 1, north = 2, east = 4, south = 8;

  static const _pole = 0xFF5E4630;
  static const _high = 2.2, _stakes = 6;
  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  /// Draws the palisade along [sides] of cell [i] of [world], whose cells
  /// stand [heights] high, in [brightness]. Returns the box it is drawn
  /// within and the height of its ground.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    int sides,
    Brightness brightness,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    final dim = _dim(brightness);
    _line
      ..color = Color(_shade(_pole, dim))
      ..strokeWidth = .6;
    // The corners of the cell: the stakes stand on its edge, so the sides
    // of neighbours meet.
    final top = Offset(cx, cy - _th / 2);
    final right = Offset(cx + _tw / 2, cy);
    final bottom = Offset(cx, cy + _th / 2);
    final left = Offset(cx - _tw / 2, cy);
    // The far sides first.
    for (final (side, a, b) in [
      (west, left, top),
      (north, top, right),
      (south, left, bottom),
      (east, bottom, right),
    ]) {
      if (sides & side == 0) continue;
      for (var k = 0; k <= _stakes; k++) {
        final at = Offset.lerp(a, b, k / _stakes)!;
        canvas.drawLine(at, at.translate(0, -_high), _line);
      }
      canvas.drawLine(
        a.translate(0, -_high * .7),
        b.translate(0, -_high * .7),
        _line,
      );
    }
    return (
      Rect.fromLTRB(
        left.dx - 1,
        top.dy - _high - 1,
        right.dx + 1,
        bottom.dy + 1,
      ),
      heights[i],
    );
  }
}

/// The dwellings on a cell ([People.dwellings]), round the middle where
/// the camp's hearth is: a hut a cone of poles under a hide, no higher
/// than a quarter of a cell; a dwelling of bone a low dome of arcs under
/// hides, wider and lower. One being built is its frame alone; one left
/// falls apart, the hut's poles splayed with no hide, the bone one a ring
/// of bones. Drawn on every frame, as the camp is.
abstract final class _Dwelling {
  static const _hide = 0xFFA9835A;
  static const _darkHide = 0xFF8A6744;
  static const _pole = 0xFF5E4630;
  static const _bone = 0xFFE6DDC8;
  static const _wall = 0xFF8E877E;
  static const _wallLight = 0xFFB0A99F;
  static const _thatch = 0xFFC9B27C;
  static const _darkThatch = 0xFFA48B57;
  static final _fill = Paint();
  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  /// Draws [dwellings], all on cell [i] of [world], whose cells stand
  /// [heights] high, in [brightness]. Returns the box they are drawn
  /// within and the height of their ground.
  static (Rect, double) paint(
    Canvas canvas,
    World world,
    Float64List heights,
    int i,
    List<Dwelling> dwellings,
    Brightness brightness,
  ) {
    final n = world.land.size;
    final x = i % n;
    final y = i ~/ n;
    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (n - 1)) * _th / 2 - heights[i] * _lh;
    final dim = _dim(brightness);
    Color tint(int argb) => Color(_shade(argb, dim)).withAlpha(argb >>> 24);
    // Round the hearth, the far ones first.
    final spots = [
      for (var k = 0; k < dwellings.length; k++)
        (
          dwellings[k],
          Offset(
            cx + math.cos(_turn(k, dwellings.length)) * _tw * .27,
            cy + math.sin(_turn(k, dwellings.length)) * _th * .27,
          ),
        ),
    ]..sort((a, b) => a.$2.dy.compareTo(b.$2.dy));
    var box = Rect.fromCenter(center: Offset(cx, cy), width: 1, height: 1);
    for (final (d, at) in spots) {
      final drawn = switch (d.frame) {
        Frame.poles => _hut(canvas, at, d, tint),
        Frame.bones => _boneDwelling(canvas, at, d, tint),
        Frame.stone => _stoneHouse(canvas, at, d, tint),
      };
      box = box.expandToInclude(drawn);
    }
    return (box.inflate(1), heights[i]);
  }

  /// The angle of the [k]th of [count] round the hearth, the first behind.
  static double _turn(int k, int count) =>
      -math.pi / 2 + k * 2 * math.pi / count;

  /// A hut standing on [at]; its box.
  static Rect _hut(
    Canvas canvas,
    Offset at,
    Dwelling d,
    Color Function(int argb) tint,
  ) {
    const w = 5.0, h = 6.0;
    final top = at.translate(0, -h);
    _line
      ..color = tint(_pole)
      ..strokeWidth = .6;
    if (d.leftYear != null) {
      // Fallen apart: poles splayed on the ground.
      for (var k = -2; k <= 2; k++) {
        canvas.drawLine(
          at.translate(k * 1.2, 0),
          at.translate(k * 2.2, -h * .45),
          _line,
        );
      }
      return Rect.fromCenter(
        center: at.translate(0, -h * .25),
        width: 10,
        height: h,
      );
    }
    if (d.standing) {
      _fill.color = tint(_hide);
      canvas.drawPath(
        Path()
          ..moveTo(at.dx - w / 2, at.dy)
          ..lineTo(top.dx, top.dy)
          ..lineTo(at.dx + w / 2, at.dy)
          ..close(),
        _fill,
      );
      _fill.color = tint(_darkHide);
      canvas.drawPath(
        Path()
          ..moveTo(at.dx - .7, at.dy)
          ..lineTo(at.dx, at.dy - h * .4)
          ..lineTo(at.dx + .7, at.dy)
          ..close(),
        _fill,
      );
    }
    // The poles, crossed over the top; only some of them while it is built.
    final poles = d.standing ? 4 : math.max(1, (d.done * 4).ceil());
    for (var k = 0; k < poles; k++) {
      final f = (k / 3) - .5;
      canvas.drawLine(
        at.translate(f * w, 0),
        top.translate(-f * 2, -1.2),
        _line,
      );
    }
    return Rect.fromLTRB(
      at.dx - w / 2 - 1,
      top.dy - 1.5,
      at.dx + w / 2 + 1,
      at.dy,
    );
  }

  /// A house of stone standing on [at], lower than a hut: a low oval wall
  /// of grey stones under a dome of hides, or under a low cone of poles
  /// thatched with dry grass ([Dwelling.poleRoof]); left, the wall alone;
  /// being built, some of its stones, then, under poles, the wall and some
  /// of its poles. Its box.
  static Rect _stoneHouse(
    Canvas canvas,
    Offset at,
    Dwelling d,
    Color Function(int argb) tint,
  ) {
    const w = 8.0, wall = 2.0, roof = 2.5, cone = 4.0;
    const stones = 8;
    // Under poles the walls are the first part of the work.
    const share =
        People.stoneTrips / (People.stoneTrips + People.stoneRoofTrips);
    final walls = d.poleRoof ? math.min(1.0, d.done / share + 1e-9) : d.done;
    final up = d.standing || walls >= 1;
    final laid = up ? stones : math.max(1, (walls * stones).ceil());
    final top = at.translate(0, -wall - cone);
    if (d.poleRoof && up && d.leftYear == null) {
      final roofed = (d.done - share) / (1 - share);
      if (d.standing) {
        _fill.color = tint(_thatch);
        canvas.drawPath(
          Path()
            ..moveTo(at.dx - w / 2 + .3, at.dy - wall)
            ..lineTo(top.dx, top.dy)
            ..lineTo(at.dx + w / 2 - .3, at.dy - wall)
            ..close(),
          _fill,
        );
        _fill.color = tint(_darkThatch);
        canvas.drawPath(
          Path()
            ..moveTo(at.dx, at.dy - wall)
            ..lineTo(top.dx, top.dy)
            ..lineTo(at.dx + w / 2 - .3, at.dy - wall)
            ..close(),
          _fill,
        );
      }
      // The poles, crossed over the top; only some while they go up.
      const all = 4;
      final poles = d.standing
          ? all
          : math.max(0, (roofed * all - 1e-9).ceil());
      _line
        ..color = tint(_pole)
        ..strokeWidth = .6;
      for (var k = 0; k < poles; k++) {
        final f = (k / (all - 1)) - .5;
        canvas.drawLine(
          at.translate(f * (w - 1), -wall),
          top.translate(-f * 2, -1),
          _line,
        );
      }
    } else if (d.standing && d.leftYear == null) {
      _fill.color = tint(_hide);
      canvas.drawArc(
        Rect.fromLTRB(
          at.dx - w / 2 + .6,
          at.dy - wall - roof,
          at.dx + w / 2 - .6,
          at.dy - wall + roof,
        ),
        math.pi,
        math.pi,
        true,
        _fill,
      );
    }
    if (up) {
      _fill.color = tint(_wall);
      canvas.drawRect(
        Rect.fromLTRB(at.dx - w / 2, at.dy - wall, at.dx + w / 2, at.dy),
        _fill,
      );
      _fill.color = tint(_darkHide);
      canvas.drawRect(
        Rect.fromLTRB(at.dx - .8, at.dy - wall + .2, at.dx + .8, at.dy),
        _fill,
      );
    }
    // The stones of the wall, along its front, as many as are laid.
    _fill.color = tint(_wallLight);
    for (var k = 0; k < laid; k++) {
      final f = k / (stones - 1) - .5;
      canvas.drawCircle(
        at.translate(f * (w - 1), -(k.isEven ? .5 : 1.4)),
        .55,
        _fill,
      );
    }
    return Rect.fromLTRB(
      at.dx - w / 2 - 1,
      at.dy - wall - (d.poleRoof ? cone + 1 : roof) - 1,
      at.dx + w / 2 + 1,
      at.dy,
    );
  }

  /// A dwelling of bone standing on [at]; its box.
  static Rect _boneDwelling(
    Canvas canvas,
    Offset at,
    Dwelling d,
    Color Function(int argb) tint,
  ) {
    const w = 8.0, h = 4.0;
    final dome = Rect.fromLTRB(
      at.dx - w / 2,
      at.dy - h,
      at.dx + w / 2,
      at.dy + h,
    );
    if (d.leftYear != null) {
      // Fallen apart: a ring of bones.
      _fill.color = tint(_bone);
      for (var k = 0; k < 7; k++) {
        final a = k * 2 * math.pi / 7;
        canvas.drawCircle(
          at.translate(math.cos(a) * w / 2, math.sin(a) * h / 3),
          .6,
          _fill,
        );
      }
      return Rect.fromCenter(center: at, width: w + 2, height: h);
    }
    if (d.standing) {
      _fill.color = tint(_hide);
      canvas.drawArc(dome, math.pi, math.pi, true, _fill);
      _fill.color = tint(_darkHide);
      canvas.drawRect(
        Rect.fromLTRB(at.dx - .9, at.dy - 1.6, at.dx + .9, at.dy),
        _fill,
      );
    }
    // The arcs of bone, more of them as it is built.
    _line
      ..color = tint(_bone)
      ..strokeWidth = .6;
    final arcs = d.standing ? 3 : math.max(1, (d.done * 3).ceil());
    for (var k = 0; k < arcs; k++) {
      final f = 1 - k * .3;
      canvas.drawArc(
        Rect.fromCenter(center: at, width: w * f, height: 2 * h),
        math.pi,
        math.pi,
        false,
        _line,
      );
    }
    return Rect.fromLTRB(
      at.dx - w / 2 - 1,
      at.dy - h - 1,
      at.dx + w / 2 + 1,
      at.dy,
    );
  }
}

/// How the volcano's smoke looks in one [VolcanoPhase]: so many [puffs],
/// each rising [rise] (in the sketch's units, [AnimalSigns.scale] to the
/// land's) in `1 / speed` seconds, drifting [lean] aside, swelling from
/// [least] to [widest] across and fading, of the colour [rgb] at [alpha].
typedef _SmokeLook = ({
  int puffs,
  double speed,
  double rise,
  double lean,
  double least,
  double widest,
  int rgb,
  double alpha,
});

/// The volcano's crater on a frame of a living world that always has fire:
/// a thin smoke rising out of it, thicker and darker while it is
/// awake, the crater aglow while it erupts, and the cloud of its ash
/// ([_AshCloud]) while that spreads. Drawn on every frame, not recorded
/// with the land, as the flames are, and over all of it: nothing stands
/// higher than the crater's rim, and what lies behind the mountain lies
/// behind its smoke too.
final class _Crater {
  _Crater._(
    this.look,
    this.glows,
    this.cx,
    this.cy,
    this.rx,
    this.rim,
    this.drift,
    this.cloud,
  );

  static const _k = AnimalSigns.scale;
  static final _fill = Paint();

  /// The smoke of the volcano asleep, of the precursor, and of an
  /// eruption.
  static const _SmokeLook _quiet = (
    puffs: 8,
    speed: 0.1,
    rise: 30,
    lean: 6,
    least: 1.8,
    widest: 5,
    rgb: 0x858585,
    alpha: 0.45,
  );
  static const _SmokeLook _smoking = (
    puffs: 12,
    speed: 0.15,
    rise: 42,
    lean: 9,
    least: 3,
    widest: 12,
    rgb: 0x403C3A,
    alpha: 0.7,
  );
  static const _SmokeLook _erupting = (
    puffs: 14,
    speed: 0.2,
    rise: 50,
    lean: 11,
    least: 4,
    widest: 13,
    rgb: 0x37322F,
    alpha: 0.7,
  );

  /// The colour the glow lights the low smoke of an eruption with.
  static const _lit = 0xD2692D;

  /// How far past the crater's edge its glow reaches, as a share of half
  /// its width.
  static const _glowReach = 1.5;

  final _SmokeLook look;

  /// Whether the crater glows: while the volcano erupts.
  final bool glows;

  /// The middle of the crater on its ground, in the land's units, and half
  /// the width of the crater there.
  final double cx, cy, rx;

  /// How far above [cy] the highest cell of the crater's rim stands.
  final double rim;

  /// Which way the smoke leans, on the land as drawn, of length 1: aside,
  /// and while it erupts the way its ash spreads ([Volcano.ashWay]).
  final Offset drift;

  /// The cloud of ash while it spreads; null at other times.
  final _AshCloud? cloud;

  /// How far up to the rim the smoke starts from: out of the crater, not
  /// over the rim's near side.
  static const _from = 0.6;

  /// The crater of [world], its cells as high as [heights] say; null where
  /// no smoke rises: before life, on a preset that never wakes its volcano
  /// ([PresetSpec.alwaysFire]), and on a land with no crater.
  static _Crater? of(World world, Float64List heights) {
    if (world.phase != WorldPhase.life || !world.conditions.spec.alwaysFire) {
      return null;
    }
    final v = world.nature.volcano;
    final n = world.land.size;
    if (v.crater.isEmpty || heights.length != n * n) return null;
    var ground = 0.0, rim = 0.0;
    var left = n, right = -n;
    for (final i in v.crater) {
      final x = i % n, y = i ~/ n;
      ground = math.max(ground, heights[i]);
      left = math.min(left, x - y);
      right = math.max(right, x - y);
      for (var yy = math.max(0, y - 1); yy <= math.min(n - 1, y + 1); yy++) {
        for (var xx = math.max(0, x - 1); xx <= math.min(n - 1, x + 1); xx++) {
          rim = math.max(rim, heights[yy * n + xx]);
        }
      }
    }
    final (:x, :y) = v.middle;
    var drift = const Offset(1, 0);
    final way = v.ashWay;
    if (v.phase == VolcanoPhase.erupting && way != null) {
      final on = _AshCloud._along(way);
      drift = on / on.distance;
    }
    return _Crater._(
      switch (v.phase) {
        VolcanoPhase.quiet => _quiet,
        VolcanoPhase.smoking => _smoking,
        VolcanoPhase.erupting => _erupting,
      },
      v.phase == VolcanoPhase.erupting,
      (x - y) * _tw / 2,
      (x + y - (n - 1)) * _th / 2 - ground * _lh,
      ((right - left) / 2 + 1) * _tw / 2,
      (rim - ground) * _lh,
      drift,
      _AshCloud.of(world, heights),
    );
  }

  /// Draws the glow, if the crater glows, the cloud of ash, if it spreads,
  /// and the smoke at [time] seconds of the world.
  void paint(Canvas canvas, double time) {
    if (glows) {
      final pulse = 0.8 + 0.2 * math.sin(time * 2.3);
      final r = rx * _glowReach;
      _fill
        ..color = const Color(0xFFFFFFFF)
        ..shader = ui.Gradient.radial(
          Offset.zero,
          r,
          [
            Color.fromRGBO(255, 190, 80, 0.85 * pulse),
            Color.fromRGBO(255, 110, 30, 0.55 * pulse),
            const Color.fromRGBO(255, 70, 10, 0),
          ],
          const [0, 0.45, 1],
        );
      canvas
        ..save()
        ..translate(cx, cy)
        ..scale(1, 0.5)
        ..drawCircle(Offset.zero, r, _fill)
        ..restore();
      _fill.shader = null;
    }
    cloud?.paint(canvas, time);
    final l = look;
    final base = cy - rim * _from;
    for (var k = 0; k < l.puffs; k++) {
      final rise = (time * l.speed + k / l.puffs) % 1;
      var rgb = l.rgb;
      if (glows && rise < 0.35) rgb = _mix(_lit, rgb, rise / 0.35);
      _fill.color = Color(0xFF000000 | rgb)
          .withValues(alpha: l.alpha * (1 - rise) * math.min(1, rise * 8));
      final sway = math.sin(time * 0.9 + k * 2.3) * 2.5 * rise;
      canvas.drawCircle(
        Offset(
          cx + (rise * l.lean * drift.dx + sway) * _k,
          base + (rise * l.lean * drift.dy - rise * l.rise) * _k,
        ),
        (l.least + (l.widest - l.least) * rise) * _k,
        _fill,
      );
    }
  }
}

/// The cloud of an eruption's ash on a frame while it spreads
/// ([Volcano.ashSpreads]): translucent grey puffs over the band, from near
/// the crater out a little past its front, thickest at the front and thin
/// behind it, where the ash has settled; they drift outward and churn
/// slowly. Out of it, ash falls onto the cells at and just behind the
/// front. Drawn on every frame, as the smoke is, each puff over the ground
/// of the place on the land it hangs above.
final class _AshCloud {
  _AshCloud._(
    this.n,
    this.heights,
    this.mx,
    this.my,
    this.way,
    this.front,
    this.fade,
  );

  static const _k = AnimalSigns.scale;
  static final _fill = Paint();

  /// A puff: of [_grey], soft to its edge, a circle of radius 1 about the
  /// origin, as thick as the paint's alpha says.
  static final _puff = Paint()
    ..shader = ui.Gradient.radial(
      Offset.zero,
      1,
      const [
        Color(0xFF000000 | _grey),
        Color(0xB3000000 | _grey),
        Color(0x00000000 | _grey),
      ],
      const [0, 0.55, 1],
    );

  /// How many puffs the cloud is drawn with.
  static const _puffs = 36;

  /// How far ahead of the front the cloud's soft leading edge reaches, in
  /// cells.
  static const _lead = 2.5;

  /// How much of the way out a puff drifts on its own in a second, beyond
  /// how far the front takes it.
  static const _churn = 0.03;

  /// How high above the ground the cloud hangs, the least and the most, in
  /// the land's units.
  static const _lowest = 12.0, _highest = 20.0;

  /// How wide a puff is: the half width, in the land's units, at the crater
  /// and for each cell out from it.
  static const _width = 12.0, _widthPerCell = 2.6;

  /// The grey of the cloud and how thick it is at its thickest.
  static const _grey = 0x77716B;
  static const _alpha = 0.8;

  /// How far behind the front the ash falls, in cells; how many flakes of
  /// ash fall at once; how many seconds each takes to fall; how wide one
  /// is, in the sketch's units.
  static const _behind = 2.5;
  static const _flakes = 48;
  static const _fallSeconds = 2.5;
  static const _flakeSize = 0.55;

  /// The grey of a falling flake of ash.
  static const _flake = 0x8E8983;

  /// The cells across the land, [n] a side, and how high each stands.
  final int n;
  final Float64List heights;

  /// The middle of the crater, in cells, the way the cloud spreads and how
  /// far its front has come by this frame, in cells.
  final double mx, my, way, front;

  /// How thick the cloud still is, 0 to 1: it thins over the last
  /// [_fadeCells] before its front reaches the farthest of its band, so the
  /// cloud still hangs over the shore as the ash settles there.
  final double fade;

  /// Over how many cells, before the farthest of its band, the cloud thins
  /// away.
  static const _fadeCells = 2.0;

  /// The cloud of [world]'s volcano, its cells as high as [heights] say;
  /// null unless it spreads. Its front comes on between the steps of nature
  /// as far as the world has gone to the next ([World.stepFraction]).
  static _AshCloud? of(World world, Float64List heights) {
    final v = world.nature.volcano;
    final way = v.ashWay;
    if (!v.ashSpreads || way == null) return null;
    final reach = v.ashReach;
    final front = math.min(
      reach,
      v.ashFront + Volcano.ashSpeed * Nature.stepSeconds * world.stepFraction,
    );
    final (:x, :y) = v.middle;
    return _AshCloud._(
      world.land.size,
      heights,
      x,
      y,
      way,
      front,
      ((reach - front) / _fadeCells).clamp(0.0, 1.0),
    );
  }

  /// One cell out from the crater the [way] the ash spreads, on the land as
  /// drawn, in the land's units.
  static Offset _along(double way) {
    final dx = math.cos(way), dy = math.sin(way);
    return Offset((dx - dy) * _tw / 2, (dx + dy) * _th / 2);
  }

  /// How high the ground stands at the place `(x, y)` of the cells, between
  /// the heights of the four cells round it; the sea and off the map at 0.
  double _groundAt(double x, double y) {
    final x0 = x.floor(), y0 = y.floor();
    final fx = x - x0, fy = y - y0;
    double at(int cx, int cy) {
      if (cx < 0 || cy < 0 || cx >= n || cy >= n) return 0;
      return math.max(0, heights[cy * n + cx]);
    }

    final top = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * fx;
    final bottom = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * fx;
    return top + (bottom - top) * fy;
  }

  /// Where the ground lies, on the land as drawn, [d] cells out from the
  /// crater at [angle].
  Offset _groundOf(double d, double angle) {
    final x = mx + d * math.cos(angle), y = my + d * math.sin(angle);
    return Offset(
      (x - y) * _tw / 2,
      (x + y - (n - 1)) * _th / 2 - _groundAt(x, y) * _lh,
    );
  }

  /// Draws the ash falling and the cloud over it at [time] seconds of the
  /// world.
  void paint(Canvas canvas, double time) {
    const half = Volcano.ashHalfAngle;
    // The ash falls out of the cloud onto the cells at and just behind its
    // front.
    for (var k = 0; k < _flakes; k++) {
      final t = (time / _fallSeconds + _hash(k, 181)) % 1;
      final d = math.max(0.0, front - _hash(k, 182) * _behind);
      final angle = way + (2 * _hash(k, 183) - 1) * half * 0.9;
      final ground = _groundOf(d, angle);
      final lift = _lowest + (_highest - _lowest) * _hash(k, 184);
      final at = ground.translate(
        math.sin(time * 1.7 + k * 1.3) * 1.2 * _k,
        -lift * (1 - t),
      );
      _fill.color = Color(0xFF000000 | _flake)
          .withValues(alpha: 0.85 * fade * math.sin(math.pi * t));
      canvas.drawCircle(at, _flakeSize * _k, _fill);
    }
    final edge = front + _lead;
    for (var k = 0; k < _puffs; k++) {
      // Out along the cloud, more of them the farther out, as the band
      // widens; drifting outward, and back near the crater when past the
      // edge, where a puff is clear.
      final p = (_hash(k, 190) + time * _churn) % 1;
      final d = edge * math.sqrt(p);
      final thick = d <= front
          ? 0.2 + 0.8 * math.pow(d / math.max(front, 1e-9), 2)
          : 1 - _smooth((d - front) / _lead);
      final alpha = _alpha * fade * thick * math.min(1, p * 10);
      if (alpha <= 0) continue;
      final angle =
          way +
          (2 * _hash(k, 191) - 1) * half * 0.85 +
          0.06 * math.sin(time * 0.3 + k * 1.9);
      final lift =
          _lowest +
          (_highest - _lowest) *
              (0.5 + 0.5 * math.sin(time * 0.4 + _hash(k, 192) * 6.3));
      final w =
          (_width + _widthPerCell * d) *
          (0.75 + 0.5 * _hash(k, 193)) *
          (1 + 0.08 * math.sin(time * 0.5 + k));
      final at = _groundOf(d, angle).translate(0, -lift);
      _puff.color = Color.fromRGBO(0, 0, 0, alpha);
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..scale(w, 0.6 * w)
        ..drawCircle(Offset.zero, 1, _puff)
        ..restore();
    }
  }

  /// 0 at 0, 1 at 1 and past it, easing in and out between.
  static double _smooth(double t) {
    final c = t.clamp(0.0, 1.0);
    return c * c * (3 - 2 * c);
  }
}

/// What stands on the map in a frame among the trees, an animal or a
/// person: where it is drawn and on which row, drawn in the one order of
/// [_Animals.place].
sealed class _Standing {
  _Standing(this.row, this.depth, this.cx, this.cy, this.ground)
    : layer = _layerOf(depth - row);

  /// The row of cells, `x + y`, it stands on: it is drawn with that row.
  final int row;

  /// How far back it stands, in cells: the ones behind are drawn first.
  final double depth;

  /// How many of the spots of its cells ([Trunks.spots]) it stands in front
  /// of, 0 to 3: it is drawn after the trees of its row on those spots,
  /// before the others.
  final int layer;

  /// Where its feet are in the land's units.
  final double cx, cy;

  /// How many steps high the ground it stands on is: as high as it has
  /// risen between its cells, or its cell's, if that is higher.
  final double ground;

  /// Of two standing as far back on one row, the animal is drawn first,
  /// then each by its own number: an animal's and a person's may be the
  /// same.
  int get kind;
  int get id;

  /// The box it is drawn within, in the land's units, about its feet: what
  /// stands in front of it is drawn again only over that.
  Rect get box;

  void paint(Canvas canvas, Brightness brightness);

  /// How many spots stand behind a place [deep] into its cell, `x + y` of
  /// it less the row's: those whose feet lie no deeper.
  static int _layerOf(double deep) {
    var k = 0;
    while (k < _layers && deep >= Trunks.spots[k].x + Trunks.spots[k].y) {
      k++;
    }
    return k;
  }
}

/// A person of the tribe in a frame ([PersonSigns]).
final class _Person extends _Standing {
  _Person(
    this.p,
    super.row,
    super.depth,
    super.cx,
    super.cy,
    super.ground, {
    required this.gait,
    required this.look,
    required this.wading,
    this.carrying = false,
  });

  final Person p;

  /// Whether they carry poles home for a hut being built.
  final bool carrying;

  final PersonFrame? gait;
  final PersonLook look;

  /// Whether they stand in water an animal would swim in: a ring of it lies
  /// round their feet.
  final bool wading;

  @override
  int get kind => 1;

  @override
  int get id => p.id;

  @override
  Rect get box {
    final e = AnimalExtent.person(child: p.child);
    var box = Rect.fromLTRB(
      cx + e.left,
      cy + e.top,
      cx + e.right,
      cy + e.bottom,
    );
    final frame = gait;
    if (frame?.motion case final motion? when !wading) {
      final scale = p.child ? PersonSigns.childScale : 1.0;
      for (final joint in motion.joints) {
        box = box.expandToInclude(
          Rect.fromCircle(
            center: Offset(cx, cy) + joint.project(0) * scale,
            radius: 2 * scale,
          ),
        );
      }
    }
    if (frame != null && !wading) {
      for (final foot in frame.feet) {
        final point =
            Offset(cx, cy) + foot.point - frame.ground - Offset(0, foot.lift);
        box = box.expandToInclude(Rect.fromCircle(center: point, radius: 1.5));
      }
    }
    return box;
  }

  @override
  void paint(Canvas canvas, Brightness brightness) => PersonSigns.paint(
    canvas,
    cx,
    cy,
    p.dir,
    child: p.child,
    female: p.female,
    stride: 0,
    gait: gait,
    look: look,
    brightness: brightness,
    fleeing: p.fleeing,
    wading: wading,
    carrying: carrying,
  );
}

/// An animal of a frame.
final class _Animal extends _Standing {
  _Animal(
    this.a,
    int row,
    double depth,
    double cx,
    double cy,
    this.fall,
    this.swim,
    this.pose,
    double ground,
  ) : super(row, depth, cx, cy, ground);

  final Creature a;

  @override
  int get kind => 0;

  @override
  int get id => a.id;

  /// How high above its feet it still hangs, falling.
  final double fall;
  final bool swim;
  final AnimalPose pose;

  /// The box it is drawn within, in the land's units: its own extent
  /// ([AnimalExtent]) about its feet, so that what stands in front of a
  /// hare is drawn again only over the hare. One still falling hangs over
  /// its shadow and keeps the box with room for any animal, as high again
  /// as it hangs.
  @override
  Rect get box {
    if (fall > 0) {
      const w = AnimalExtent.whole;
      return Rect.fromLTRB(
        cx + w.left,
        cy - fall + w.top,
        cx + w.right,
        cy + w.bottom,
      );
    }
    final e = AnimalExtent.of(a.species, young: a.age < 1);
    return Rect.fromLTRB(cx + e.left, cy + e.top, cx + e.right, cy + e.bottom);
  }

  @override
  void paint(Canvas canvas, Brightness brightness) => AnimalSigns.paint(
    canvas,
    a.species,
    cx,
    cy,
    a.dir,
    brightness,
    age: a.age,
    fall: fall,
    swim: swim,
    grazing: pose.grazing,
    stride: pose.stride,
    hopPhase: pose.hopPhase,
    gaitPhase: pose.gaitPhase,
    mousing: pose.mousing,
    gait: pose.gait,
    leaving: a.leaving,
  );
}

abstract final class _Animals {
  /// How fast a falling animal comes down, in the sketch's units a second:
  /// `moves.dart` lowers its [Creature.fall] by as much on each step.
  static const _fallSpeed = 40.0;

  /// How high up an animal that lives in the trees stands when a tree is on
  /// its cell: in the crown, the sketch's 4 units up.
  static const _perch = 4 * AnimalSigns.scale;

  /// The animals and the people of [world] in the order they are drawn: by
  /// row, then from the back, then the animals before the people, then by
  /// number. Each stands between where it stood before the last step and
  /// where it stands now, as far as [World.stepFraction] says, on ground as
  /// high as [heights] say there. Animals not yet come, off the shown map
  /// or on a cell under the people's fog as it is drawn ([fogged]) are left
  /// out.
  static List<_Standing> place(
    World world,
    Float64List heights, {
    bool animate = true,
    Map<int, AnimalGait>? gaits,
    Map<int, PersonGait>? peopleGaits,
    bool showForest = true,
    required bool Function(int cell)? fogged,
  }) {
    final land = world.land;
    final n = land.size;
    final f = world.stepFraction;
    final forest = world.nature.forest;
    final placed = <_Standing>[];
    if (gaits != null) {
      final w = world.nature.wildlife;
      gaits.removeWhere((id, _) => w.byId(id)?.hidden ?? true);
    }
    if (!animate) gaits?.clear();
    final people = [for (final t in world.people.tribes) ...t.people];
    final campOf = {
      for (final t in world.people.tribes)
        for (final p in t.people) p.id: t.camp,
    };
    final peopleIds = {for (final p in people) p.id};
    peopleGaits?.removeWhere((id, _) => !peopleIds.contains(id));
    if (!animate) peopleGaits?.clear();
    for (final a in world.nature.wildlife.all) {
      if (a.hidden) continue;
      final x = a.px + (a.x - a.px) * f;
      final y = a.py + (a.y - a.py) * f;
      final cx = x.floor();
      final cy = y.floor();
      if (cx < 0 || cy < 0 || cx >= n || cy >= n) continue;
      final i = cy * n + cx;
      if (!land.inside[i] || (fogged != null && fogged(i))) continue;
      // The ground rises or falls as evenly as the animal goes.
      final to = _heightAt(heights, a.x, a.y, n, heights[i]);
      final from = _heightAt(heights, a.px, a.py, n, to);
      final height = from + (to - from) * f;
      var gy = (x + y - n) * _th / 2 - height * _lh;
      if (showForest && a.species.trees && forest.tree[i] != null) gy -= _perch;
      final water = land.water[i];
      // A falling animal comes down as nature will bring it down on the
      // next step: a step ahead, so the step it lands on goes on from
      // where the frame before left it.
      final fall =
          math.max(0.0, a.fall - _fallSpeed * Nature.stepSeconds * f) *
          AnimalSigns.scale;
      final swimming = water != Water.none && water != Water.marsh;
      GaitFrame? gait;
      if (gaits != null &&
          animate &&
          !swimming &&
          !a.drop &&
          a.fall <= 0 &&
          a.rest <= 0) {
        gait = gaits
            .putIfAbsent(a.id, () => AnimalGait(a.species, (a.id * .38197) % 1))
            .at(
              map: Offset(x, y),
              ground: Offset((x - y) * _tw / 2, gy),
              seconds: world.tick / World.ticksPerSecond,
              dir: a.dir,
              age: a.age,
            );
      } else {
        gaits?.remove(a.id);
      }
      placed.add(
        _Animal(
          a,
          cx + cy,
          x + y,
          (x - y) * _tw / 2,
          gy,
          fall,
          water != Water.none && water != Water.marsh,
          AnimalPose.of(
            a,
            f,
            gait: gait,
            animate: animate,
            time: world.tick / World.ticksPerSecond,
            swim: water != Water.none && water != Water.marsh,
          ),
          math.max(height, heights[i]),
        ),
      );
    }
    final seconds = world.tick / World.ticksPerSecond;
    // Who rides a raft stands on it as it goes.
    final riding = {for (final c in world.people.crossings) ...c.riders};
    for (final p in people) {
      final x = p.px + (p.x - p.px) * f;
      final y = p.py + (p.y - p.py) * f;
      final cx = x.floor();
      final cy = y.floor();
      if (cx < 0 || cy < 0 || cx >= n || cy >= n) continue;
      final i = cy * n + cx;
      if (!land.inside[i]) continue;
      final to = _heightAt(heights, p.x, p.y, n, heights[i]);
      final from = _heightAt(heights, p.px, p.py, n, to);
      final height = from + (to - from) * f;
      final dx = p.x - p.px;
      final dy = p.y - p.py;
      final ground = Offset(
        (x - y) * _tw / 2,
        (x + y - n) * _th / 2 - height * _lh,
      );
      final gait = animate && peopleGaits != null
          ? peopleGaits
                .putIfAbsent(p.id, () => PersonGait.world((p.id * .38197) % 1))
                .at(
                  map: Offset(x, y),
                  ground: ground,
                  seconds: seconds,
                  dir: p.dir,
                  child: p.child,
                  moving: dx * dx + dy * dy > .000001 && !riding.contains(p.id),
                  running: p.fleeing,
                  left: (p.tx - x).abs() + (p.ty - y).abs(),
                )
          : null;
      placed.add(
        _Person(
          p,
          cx + cy,
          x + y,
          (x - y) * _tw / 2,
          (x + y - n) * _th / 2 - height * _lh,
          math.max(height, heights[i]),
          gait: gait,
          look: PersonLook.forPreset(world.conditions.preset, p.id),
          // Where an animal swims, a person wades; not in a marsh.
          wading: personWades(world, i),
          // Bound for the camp from the wood, not at work at it.
          carrying:
              p.task == Task.build &&
              i != campOf[p.id] &&
              p.ty.floor() * n + p.tx.floor() == campOf[p.id],
        ),
      );
    }
    placed.sort((p, q) {
      final byRow = p.row.compareTo(q.row);
      if (byRow != 0) return byRow;
      final byDepth = p.depth.compareTo(q.depth);
      if (byDepth != 0) return byDepth;
      final byKind = p.kind.compareTo(q.kind);
      return byKind != 0 ? byKind : p.id.compareTo(q.id);
    });
    return placed;
  }

  /// The height in [heights], of a map [n] across, of the cell the place
  /// `(x, y)` lies in, or [otherwise] for a place off the map.
  static double _heightAt(
    Float64List heights,
    double x,
    double y,
    int n,
    double otherwise,
  ) {
    final cx = x.floor();
    final cy = y.floor();
    if (cx < 0 || cy < 0 || cx >= n || cy >= n) return otherwise;
    final h = heights[cy * n + cx];
    return h < 0 ? otherwise : h;
  }
}

/// The colours of the map that every preset shares: those of the v4 sketch
/// in spring, as ARGB. The meadow is the preset's own ([meadowColor]).
///
/// The dark palette is the light one dimmed by [mapDarkShade], so the map
/// sits in a dark page without glaring and keeps every colour's place
/// against the others.
final class _Palette {
  _Palette._(double f)
    : sea = _shade(0xFF2F6F9E, f),
      lake = _shade(0xFF3F86B6, f),
      river = _shade(0xFF4F9DCB, f),
      stream = _shade(0xFF5AA6D0, f),
      spring = _shade(0xFF6DB8DE, f),
      hotSpring = _shade(0xFF9ED6EC, f),
      waterDeep = _shade(0xFF246C88, f),
      waterShallow = _shade(0xFF80C6B8, f),
      shore = Color(_shade(0xFFB7D7BC, f)),
      ripple = Paint()
        ..color = Color(_shade(0xFF8EBEBE, f))
        ..strokeWidth = .6
        ..strokeCap = StrokeCap.round,
      ash = _shade(0xFF5E5C5A, f),
      burnt = _shade(0xFF5E544B, f),
      stone = _shade(0xFF24211F, f),
      ashfall = _shade(0xFFC9C5BE, f),
      silt = _shade(0xFF6B5340, f),
      earth = _shade(0xFF9C8660, f),
      bed = _shade(0xFF9C8660, f * 0.85),
      rock = _shade(0xFF9C958C, f),
      snow = _shade(0xFFE9EEF0, f),
      mountain = [
        for (final c in const [0xFF7D7468, 0xFF867C70, 0xFF9A9289])
          _shade(c, f),
      ],
      hill = [
        for (final c in const [0xFF7F6A4C, 0xFF887252, 0xFF927B58])
          _shade(c, f),
      ],
      sideDirt = _shade(0xFF76604A, f),
      sideRock = _shade(0xFF6A645E, f),
      sideWater = _shade(0xFF2A5F86, f),
      leaves = Color(_shade(0xFF4F7F3C, f)),
      hummock = Color(_shade(0xFF5C6A3C, f)),
      berry = Color(_shade(0xFFC0304A, f)),
      stoneDark = Color(_shade(0xFF8A847C, f * 0.9)),
      stoneLight = Color(_shade(0xFFA7A199, f)),
      flakeDark = Color(_shade(0xFF77726C, f)),
      flakeLight = Color(_shade(0xFFE4E1DC, f)),
      snag = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..color = Color(_shade(0xFF8A7F72, f)),
      background = Paint()..color = Color(_shade(0xFF2F6F9E, f)),
      fogThin = _shade(0xFFC9D0D8, f),
      fogThick = _shade(0xFFE8ECF0, f);

  static final _light = _Palette._(1);
  static final _dark = _Palette._(mapDarkShade);

  static _Palette of(Brightness b) => switch (b) {
    Brightness.light => _light,
    Brightness.dark => _dark,
  };

  final int sea, lake, river, stream, spring, hotSpring;
  final int waterDeep, waterShallow;

  /// The fog over the cells the people have not seen, where it lies thin
  /// and where it lies thick: never so thick that the shore, the mountains
  /// and the forest do not show through it (`_LandRecorder._fog`).
  final int fogThin, fogThick;
  final Color shore;
  final Paint ripple;

  /// The volcano's ash ground, and the ground a fire burnt, as the nature
  /// sketch shows it.
  final int ash, burnt;

  /// The stone the volcano's lava cools to ([Forest.lava]), and the ash
  /// an eruption lets fall ([Forest.ashfall]).
  final int stone, ashfall;
  final int silt;
  final int earth, bed, rock, snow;

  /// Mountains and earth hills by height: 4, 5, 6 and up.
  final List<int> mountain, hill;
  final int sideDirt, sideRock, sideWater;
  final Color leaves, hummock, berry, stoneDark, stoneLight;

  /// The flakes that fleck the ash of an eruption on the ground.
  final Color flakeDark, flakeLight;

  /// The bare grey wood of a dead tree, as the nature sketch's `drawDead`.
  final Paint snag;
  final Paint background;
}

int _shade(int argb, double f) {
  int c(int shift) => math.min(255, (((argb >> shift) & 0xFF) * f).round());
  return 0xFF000000 | c(16) << 16 | c(8) << 8 | c(0);
}

int _mix(int a, int b, double t) {
  int c(int shift) {
    final x = (a >> shift) & 0xFF;
    final y = (b >> shift) & 0xFF;
    return (x + (y - x) * t).round();
  }

  return 0xFF000000 | c(16) << 16 | c(8) << 8 | c(0);
}

/// The elevation used to build cell [i] of [w], in steps of height.
/// MountainSurface derives the plateau heights from these elevations.
///
/// Dry land stands at its height, a mountain higher the deeper it lies
/// inside its range, so that a range reads as a hill rather than a table.
/// Water lies lower: a lake level at its height, a marsh at the height of
/// its ground, rivers and streams at 40% of their ground height, a spring
/// 0.6 steps below its ground; no water stands higher than adjacent dry
/// land. The sea lies at 0, and while the land rises every cell comes
/// up with it.
@visibleForTesting
double shownHeight(World w, int i) {
  final land = w.land;
  final water = land.water[i];
  if (water == Water.none) return _dryHeight(w, i);
  if (water == Water.sea) return 0;
  final risen = w.risen(i);
  if (risen <= 0) return 0;
  final h = land.height[i].toDouble();
  var level =
      risen *
      switch (water) {
        Water.lake || Water.marsh || Water.sea || Water.none => h,
        Water.river || Water.stream => h * 0.4,
        Water.spring || Water.hotSpring => math.max(0.0, h - _sunk),
      };
  final n = land.size;
  final x = i % n;
  final y = i ~/ n;
  for (final k in [
    if (x > 0) i - 1,
    if (x + 1 < n) i + 1,
    if (y > 0) i - n,
    if (y + 1 < n) i + n,
  ]) {
    if (land.inside[k] && land.water[k] == Water.none) {
      level = math.min(level, _dryHeight(w, k));
    }
  }
  return level;
}

/// How far a stream on ground one step high lies below it, and a spring
/// below its own ground.
const _sunk = 0.6;

/// How far the cells of [land] reach from its middle: the most steps of
/// `u` and of `v` an inside cell's centre lies from it, and the most steps
/// of height a cell of the front row, `down` steps below the middle, is
/// ever shown at (see [WorldPainter.frontHeight]). The cells cover the
/// rectangle between those centres whole. Worked out once for each land.
({int across, int down, double front}) _outermost(WorldLand land) =>
    _outermosts[land] ??= () {
      final n = land.size;
      var across = 0;
      var down = 0;
      for (var i = 0; i < n * n; i++) {
        if (!land.inside[i]) continue;
        final x = i % n;
        final y = i ~/ n;
        across = math.max(across, (x - y).abs());
        down = math.max(down, (x + y - (n - 1)).abs());
      }
      var front = 0.0;
      for (var i = 0; i < n * n; i++) {
        if (!land.inside[i] || i % n + i ~/ n - (n - 1) != down) continue;
        front = math.max(front, _highest(land, i));
      }
      return (across: across, down: down, front: front);
    }();

final _outermosts = Expando<({int across, int down, double front})>(
  'outermost cells',
);

/// The most steps of height cell [i] of [land] is ever shown at (see
/// [shownHeight]): the sea at 0, other water at most its own height, dry
/// land at its height, a mountain higher the deeper it lies in its range.
double _highest(WorldLand land, int i) {
  var h = _cellHighest(land, i);
  if (!_mountain(land, i)) return h;
  final n = land.size, x = i % land.size, y = i ~/ land.size;
  for (var yy = math.max(0, y - 1); yy <= math.min(n - 1, y + 1); yy++) {
    for (var xx = math.max(0, x - 1); xx <= math.min(n - 1, x + 1); xx++) {
      final k = yy * n + xx;
      if (land.inside[k]) h = math.max(h, _cellHighest(land, k));
    }
  }
  return h + (land.height[i] == 4 ? _lowShoulders(land)[i] : 0);
}

double _cellHighest(WorldLand land, int i) {
  final h = land.height[i].toDouble();
  return switch (land.water[i]) {
    Water.sea => 0,
    Water.none when h >= WorldLand.mountainFrom =>
      h +
          (math.min(_inward(land)[i], _crestSteps) - 1) * _crest +
          _shoulders(land)[i],
    _ => h,
  };
}

/// How much a mountain stands higher for each step it lies inside its
/// range, up to [_crestSteps] steps in: a range rises to a dome.
const _crest = 0.9;
const _crestSteps = 12;

/// How high dry cell [i] of [w] stands as shown now; see [shownHeight].
double _dryHeight(World w, int i) {
  final risen = w.risen(i);
  if (risen <= 0) return 0;
  final land = w.land;
  final h = land.height[i];
  if (h < WorldLand.mountainFrom) return h * risen;
  final inward = math.min(_inward(land)[i], _crestSteps) - 1;
  return (h + inward * _crest + _shoulders(land)[i]) * risen;
}

/// Whether cell [i] of [land] is a mountain the map shows: dry land from
/// [WorldLand.mountainFrom] up.
bool _mountain(WorldLand land, int i) =>
    land.inside[i] &&
    land.water[i] == Water.none &&
    land.height[i] >= WorldLand.mountainFrom;

/// Local high points for stepped summits; the hash breaks broad, level ridges
/// into individual summits without changing the world's terrain or random state.
final _peakCells = Expando<Uint8List>('mountain summits');
Uint8List _summits(WorldLand land) => _peakCells[land] ??= (() {
  final n = land.size, depth = _inward(land);
  final peaks = Uint8List(n * n);
  double score(int i) =>
      land.height[i] * 1000 +
      depth[i] * 10 +
      ((i * 1103515245 + 12345) & 0xffff) / 65536;
  for (var i = 0; i < peaks.length; i++) {
    if (!_mountain(land, i) ||
        land.height[i] == 5 ||
        (land.height[i] == 4 && depth[i] < 2)) {
      continue;
    }
    final x = i % n, y = i ~/ n, own = score(i);
    // Low summits need both a broad base and more room between peaks.
    final reach = land.height[i] == 4 ? 2 : 1;
    var highest = true;
    for (
      var yy = math.max(0, y - reach);
      yy <= math.min(n - 1, y + reach);
      yy++
    ) {
      for (
        var xx = math.max(0, x - reach);
        xx <= math.min(n - 1, x + reach);
        xx++
      ) {
        final other = yy * n + xx;
        if (other != i && _mountain(land, other) && score(other) > own) {
          highest = false;
        }
      }
    }
    if (highest) peaks[i] = 1;
  }
  return peaks;
})();

/// Three narrowing steps lift each summit out of its ridge, instead of
/// flattening the ridge into a broad table. Only mountain cells receive them.
final _peakShoulders = Expando<Float64List>('mountain shoulders');
Float64List _shoulders(WorldLand land) =>
    _peakShoulders[land] ??= _measureShoulders(land, low: false);

// Low shoulders are applied after smoothing, so their small crowns do not
// spread into flat tables. Keep the existing high-peak surface separate.
final _lowPeakShoulders = Expando<Float64List>('low mountain shoulders');
Float64List _lowShoulders(WorldLand land) =>
    _lowPeakShoulders[land] ??= _measureShoulders(land, low: true);

Float64List _measureShoulders(WorldLand land, {required bool low}) {
  final n = land.size, peaks = _summits(land);
  final shoulders = Float64List(n * n);
  for (var i = 0; i < peaks.length; i++) {
    if (peaks[i] <= 0 || (land.height[i] == 4) != low) continue;
    final x = i % n, y = i ~/ n;
    for (var yy = math.max(0, y - 2); yy <= math.min(n - 1, y + 2); yy++) {
      for (var xx = math.max(0, x - 2); xx <= math.min(n - 1, x + 2); xx++) {
        final k = yy * n + xx;
        if (!_mountain(land, k) || (low && land.height[k] != 4)) continue;
        final distance = math.max((xx - x).abs(), (yy - y).abs());
        shoulders[k] = math.max(
          shoulders[k],
          low ? 1.8 * (1 - distance / 3) : 4.5 - distance * 1.5,
        );
      }
    }
  }
  return shoulders;
}

/// For each cell of a land, how many steps inside the mountains it lies:
/// 1 on the edge of a range, 0 off the mountains. Worked out once for
/// each land, which never changes.
final _inwards = Expando<Uint8List>('mountain depth');

Uint8List _inward(WorldLand land) => _inwards[land] ??= _measureInward(land);

Uint8List _measureInward(WorldLand land) {
  final n = land.size;
  bool mountain(int k) => _mountain(land, k);
  final depth = Uint8List(n * n);
  var ring = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (!mountain(i)) continue;
    final x = i % n;
    final y = i ~/ n;
    // The edge of a range: beside a cell of the map that is no mountain.
    final edge =
        (x > 0 && land.inside[i - 1] && !mountain(i - 1)) ||
        (x + 1 < n && land.inside[i + 1] && !mountain(i + 1)) ||
        (y > 0 && land.inside[i - n] && !mountain(i - n)) ||
        (y + 1 < n && land.inside[i + n] && !mountain(i + n));
    if (edge) {
      depth[i] = 1;
      ring.add(i);
    }
  }
  for (var d = 2; ring.isNotEmpty && d < 255; d++) {
    final next = <int>[];
    for (final i in ring) {
      final x = i % n;
      final y = i ~/ n;
      for (final k in [
        if (x > 0) i - 1,
        if (x + 1 < n) i + 1,
        if (y > 0) i - n,
        if (y + 1 < n) i + n,
      ]) {
        if (depth[k] == 0 && mountain(k)) {
          depth[k] = d;
          next.add(k);
        }
      }
    }
    ring = next;
  }
  // A range with no edge on the map stands flat.
  for (var i = 0; i < n * n; i++) {
    if (depth[i] == 0 && mountain(i)) depth[i] = 1;
  }
  return depth;
}

/// The spots of [Trunks.spots] the map draws a tree on, as bits, on cell [i]
/// of [world]: nature's tree or dead trunk standing there, as many as
/// [Trunks.of] gives for it; 0 where none stands. Where the map draws
/// a trunk the animals walk round it ([Forest.trunks]).
@visibleForTesting
int drawnSpots(World world, int i) {
  final forest = world.nature.forest;
  final tree = forest.tree[i];
  final standing = tree ?? (forest.dead[i] > 0 ? forest.deadKind[i] : null);
  if (standing == null) return 0;
  final land = world.land;
  return Trunks.of(standing, land.tree[i], land.timber[i], i);
}

/// The colour of [p]'s meadow in [b], as ARGB, by the words of the presets
/// design: the dark green of the taiga, the yellow grass of the savanna.
/// Its forest floor is the colour half turned to brown litter, so that
/// the dark crowns of a wood show on it. Rock and snow are the same in
/// every preset, and so is the sand but for the shade of the archipelago's
/// white beaches and the volcano's black ones.
@visibleForTesting
int meadowColor(Preset p, Brightness b) => _shade(switch (p) {
  Preset.taiga => 0xFF5F7F45,
  Preset.jungle => 0xFF3F8F3A,
  Preset.highlands => 0xFF93A88A,
  Preset.midlands => 0xFF6E9E4C,
  Preset.steppe => 0xFFB5BE62,
  Preset.desert => 0xFFC2B98A,
  Preset.lakeland => 0xFF5E9E6E,
  Preset.tundra => 0xFF8C8460,
  Preset.broadleaf => 0xFF93C062,
  Preset.savanna => 0xFFD2B653,
  Preset.marsh => 0xFF55755A,
  Preset.archipelago => 0xFFB0D88E,
  Preset.drySubtropics => 0xFFA09A5C,
  Preset.delta => 0xFF6CC23C,
  Preset.volcanicIsland => 0xFF2E6A44,
}, _dim(b));

/// How much [b] dims the colours of the map.
double _dim(Brightness b) => b == Brightness.dark ? mapDarkShade : 1;

/// What breaks [p]'s meadow, in the light theme: the colour of its patches
/// and the share of the meadow they take; null where the meadow is even.
/// The taiga's brown moss, the tundra's grey-green, the marsh's brown
/// spots, the dry subtropics' rusty bald patches, the steppe burnt.
(int, double)? _patchesOf(Preset p) => switch (p) {
  Preset.taiga => (0xFF7A6842, 0.25),
  Preset.tundra => (0xFF8E9C7C, 0.35),
  Preset.marsh => (0xFF7A6446, 0.25),
  Preset.drySubtropics => (0xFFB97A48, 0.18),
  Preset.steppe => (0xFFCDB772, 0.25),
  _ => null,
};

/// A number from 0 to 1 that cell [i] draws for the purpose [salt], the
/// same on every machine and with no pattern across the map.
double _hash(int i, int salt) {
  var h = (i * 0x9E3779B1 + salt * 0x85EBCA6B) & 0xFFFFFFFF;
  h = ((h ^ (h >> 16)) * 0x7FEB352D) & 0xFFFFFFFF;
  h = ((h ^ (h >> 15)) * 0x846CA68B) & 0xFFFFFFFF;
  h ^= h >> 16;
  return h / 0x100000000;
}

/// The sand of [p] in the light theme: the same sand everywhere but the
/// white beaches of the archipelago and the black ones of the volcano.
int _sandOf(Preset p) => switch (p) {
  Preset.archipelago => 0xFFEDE7D3,
  Preset.volcanicIsland => 0xFF57524C,
  _ => 0xFFD9C792,
};

/// The brown of the needles and leaves on a forest floor, in the light
/// theme.
const _litter = 0xFF7A6842;

/// The colours of one preset's land in one brightness, as ARGB.
final class _Land {
  _Land(Preset p, Brightness b)
    : dryEdges = p == Preset.steppe,
      dryGrass = _shade(0xFFCDB772, _dim(b)),
      meadow = meadowColor(p, b),
      lightPatch = _shade(0xFFB6BC77, _dim(b)),
      darkPatch = _shade(0xFF506D38, _dim(b)),
      grassPatch = _shade(0xFF4C7137, _dim(b)),
      forest = _mix(meadowColor(p, b), _shade(_litter, _dim(b)), 0.5),
      bush = _shade(meadowColor(p, b), 0.88),
      marsh = _mix(_Palette.of(b).lake, meadowColor(p, b), 0.5),
      sand = _shade(_sandOf(p), _dim(b)),
      patch = switch (_patchesOf(p)) {
        null => null,
        (final c, final share) => (
          _mix(meadowColor(p, b), _shade(c, _dim(b)), 0.55),
          share,
        ),
      };

  final bool dryEdges;
  final int dryGrass;
  final int meadow, forest, bush, marsh, sand;
  final int lightPatch, darkPatch, grassPatch;
  final (int, double)? patch;

  /// The side of a raised cell of sand.
  int get sideSand => _shade(sand, 0.82);

  /// The meadow of cell [i], with patches and sun-dried steppe edges.
  int meadowAt(int i, WorldLand land) {
    final p = patch;
    var base = p == null ? meadow : (_hash(i, 0) < p.$2 ? p.$1 : meadow);
    if (dryEdges) {
      // Normalized map coordinates keep the dry border at every map shape.
      // A broad bend breaks its outline; smoothstep leaves no hard band.
      final x = i % land.size, y = i ~/ land.size;
      final u = (x - y) / land.ra, v = (x + y - (land.size - 1)) / land.rb;
      final edge = math.max(u.abs(), v.abs());
      final bend =
          .08 * (math.sin(5 * u + 2 * v) + .75 * math.cos(3 * u - 6 * v));
      final t = ((edge + bend - .55) / .4).clamp(0.0, 1.0);
      base = _mix(base, dryGrass, .80 * t * t * (3 - 2 * t));
    }
    final wave = _meadowWaves(land)[i];
    return _mix(base, wave > 0 ? lightPatch : darkPatch, wave.abs() * .20);
  }
}

/// Broad colour variation is fixed to the land, not recomputed per frame.
final _waves = Expando<Float32List>('meadow tones');
Float32List _meadowWaves(WorldLand land) => _waves[land] ??= (() {
  final n = land.size, waves = Float32List(land.size * land.size);
  for (var y = 0; y < n; y++) {
    final phase = math.sin(y * .24), amplitude = math.cos(y * .38);
    for (var x = 0; x < n; x++) {
      waves[y * n + x] = math.sin(x * .49 + phase) * amplitude;
    }
  }
  return waves;
})();

/// Draws what stands on cell [i] of [w] in [brightness] — stones, trees,
/// bushes, reeds — where the map puts it, in the land's own units.
@visibleForTesting
void paintCover(Canvas canvas, World w, int i, Brightness brightness) {
  final n = w.land.size;
  final x = i % n;
  final y = i ~/ n;
  _LandRecorder._cover(
    [for (var k = 0; k < _layers; k++) canvas],
    w,
    _Palette.of(brightness),
    TreeSigns.of(brightness),
    _Land(w.conditions.preset, brightness),
    i,
    (x - y) * _tw / 2,
    (x + y - (n - 1)) * _th / 2 - shownHeight(w, i) * _lh,
  );
}

/// Records the land, row by row from the back of the map to the front, so
/// that what stands nearer covers what stands behind.
///
/// The ground of a row — tops and the sides of raised cells — goes in as one
/// set of triangles; the trees and stones of the row into pictures of
/// their own, one for each spot of a cell. Mountains use flat plateaus
/// at their highest calculated elevation, with vertical walls between cells.
/// The buffers are shared and reused: recording happens on every tick of creation. They are
/// made anew only when a land of another size comes.
abstract final class _LandRecorder {
  /// Cells along each side of the land the buffers are made for.
  static var _n = 0;

  /// Most cells in one row, with room for the top and two vertical sides.
  static var _positions = Float32List(0);
  static var _colors = Int32List(0);
  static var _heights = Float64List(0);
  static final _fill = Paint();
  static final _vertexPaint = Paint();

  /// Records [world] in [brightness]: the pictures of each row of cells;
  /// with how high each cell stands as shown, -1 off the map, and the cells
  /// of each row that burn and whose lava glows ([Volcano.heat]).
  ///
  /// [over] records anew [_Over.only] the rows it names, by their `x + y`,
  /// over rows recorded before of the same world and brightness: the rest
  /// it keeps as they were, with their burning and glowing cells, and the
  /// pictures of the rows it records anew it disposes of.
  ///
  /// The people's fog lies over the cells [fogged] holds of: those they
  /// have not seen, or of them only those its front came to while it
  /// creeps in ([WorldPicture]); null where no fog lies.
  static ({
    WorldRows rows,
    Float64List heights,
    List<List<int>> burning,
    List<List<int>> hot,
  })
  record(
    World world,
    Brightness brightness, {
    _Over? over,
    bool showForest = true,
    required bool Function(int cell)? fogged,
  }) {
    final p = _Palette.of(brightness);
    final signs = TreeSigns.of(brightness);
    final own = _Land(world.conditions.preset, brightness);
    final land = world.land;
    final burn = world.nature.forest.burn;
    final heat = world.nature.volcano.heat;
    if (land.size != _n) {
      _n = land.size;
      _positions = Float32List(_n * 24 * 2);
      _colors = Int32List(_n * 24);
      _heights = Float64List(_n * _n);
    }
    for (var i = 0; i < _n * _n; i++) {
      _heights[i] = land.inside[i] ? shownHeight(world, i) : -1;
    }
    final surface = MountainSurface(
      land,
      _heights,
      rise: Float64List.fromList([
        for (var i = 0; i < _n * _n; i++) world.risen(i),
      ]),
    );
    for (var i = 0; i < _n * _n; i++) {
      final patch = surface[i];
      if (patch != null && world.risen(i) > 0) {
        // High peaks retain their own elevation instead of borrowing a
        // neighbour's maximum, which would spread summits into plateaus.
        if (land.height[i] < 6) {
          _heights[i] = patch.highest;
          if (land.height[i] == 4) {
            _heights[i] += _lowShoulders(land)[i] * world.risen(i);
          }
        }
      }
    }
    final ground = List<ui.Picture?>.filled(2 * _n - 1, null);
    final cover = List<List<ui.Picture>?>.filled(2 * _n - 1, null);
    final burning = List<List<int>>.filled(2 * _n - 1, const []);
    final hot = List<List<int>>.filled(2 * _n - 1, const []);
    for (var sum = 0; sum <= 2 * (_n - 1); sum++) {
      if (over != null) {
        final old = over.rows;
        if (!over.only.contains(sum)) {
          ground[sum] = old.ground[sum];
          cover[sum] = old.cover[sum];
          burning[sum] = over.burning[sum];
          hot[sum] = over.hot[sum];
          continue;
        }
        for (final p in [old.ground[sum], ...?old.cover[sum]].nonNulls) {
          p.dispose();
        }
      }
      final from = math.max(0, sum - _n + 1);
      final to = math.min(_n - 1, sum);
      var cells = 0;
      final lit = <int>[];
      final glowing = <int>[];
      for (var x = from; x <= to; x++) {
        final i = (sum - x) * _n + x;
        if (!land.inside[i]) continue;
        cells++;
        if (burn[i] > 0) lit.add(i);
        if (heat[i] > 0) glowing.add(i);
      }
      if (cells == 0) continue;
      if (lit.isNotEmpty) burning[sum] = lit;
      if (glowing.isNotEmpty) hot[sum] = glowing;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      var corners = 0;
      for (var x = from; x <= to; x++) {
        final i = (sum - x) * _n + x;
        if (land.inside[i]) {
          corners = _ground(world, p, own, x, sum - x, corners);
        }
      }
      if (corners > 0) {
        final vertices = ui.Vertices.raw(
          VertexMode.triangles,
          Float32List.sublistView(_positions, 0, corners * 2),
          colors: Int32List.sublistView(_colors, 0, corners),
        );
        canvas.drawVertices(vertices, BlendMode.dst, _vertexPaint);
        vertices.dispose();
      }
      void covers(List<Canvas> layers) {
        for (var x = from; x <= to; x++) {
          final i = (sum - x) * _n + x;
          // What stands on a cell under the fog is not drawn: the forest
          // shows through it only as the colour of its ground.
          if (!land.inside[i] || (fogged != null && fogged(i))) continue;
          final y = sum - x;
          _cover(
            layers,
            world,
            p,
            signs,
            own,
            i,
            (x - y) * _tw / 2,
            (x + y - (_n - 1)) * _th / 2 - _heights[i] * _lh,
            flat: canvas,
            showForest: showForest,
          );
        }
      }

      final covering = [for (var k = 0; k < _layers; k++) ui.PictureRecorder()];
      covers([for (final r in covering) Canvas(r)]);
      cover[sum] = [for (final r in covering) r.endRecording()];
      // The fog lies over the grass that lies flat on the ground, too.
      if (fogged != null) {
        _fog(canvas, p, land, fogged, world.seed, from, to, sum);
      }
      ground[sum] = recorder.endRecording();
    }
    return (
      rows: WorldRows._(ground, cover),
      heights: Float64List.fromList(_heights),
      burning: burning,
      hot: hot,
    );
  }

  /// Lays the fog over the cells of row [sum], `x` from [from] to [to],
  /// that are [fogged]: over the top of each and its raised sides, as
  /// [_ground] put them, in one set of triangles so that no two cells
  /// darken each other where they meet.
  ///
  /// The fog is not even: each corner of the cells takes its own
  /// thickness ([_fogAt]) and the triangles blend it between them, so it
  /// lies in banks and thins out between them, and thins at its edge
  /// towards the land seen.
  static void _fog(
    Canvas canvas,
    _Palette p,
    WorldLand land,
    bool Function(int) fogged,
    int seed,
    int from,
    int to,
    int sum,
  ) {
    var k = 0;
    void corner(double x, double y, int color) {
      _positions[k * 2] = x;
      _positions[k * 2 + 1] = y;
      _colors[k++] = color;
    }

    void quad(
      double ax,
      double ay,
      int a,
      double bx,
      double by,
      int b,
      double cx,
      double cy,
      int c,
      double dx,
      double dy,
      int d,
    ) {
      corner(ax, ay, a);
      corner(bx, by, b);
      corner(cx, cy, c);
      corner(ax, ay, a);
      corner(cx, cy, c);
      corner(dx, dy, d);
    }

    for (var x = from; x <= to; x++) {
      final y = sum - x;
      final i = y * _n + x;
      if (!land.inside[i] || !fogged(i)) continue;
      final ht = _heights[i];
      final cx = (x - y) * _tw / 2;
      final cy = (x + y - (_n - 1)) * _th / 2 - ht * _lh;
      final left = y + 1 < _n ? _heights[i + _n] : -1.0;
      final right = x + 1 < _n ? _heights[i + 1] : -1.0;
      // The corners of the top: the far one is the cells' corner (x, y),
      // and the rest round it the same way.
      final top = _fogAt(p, land, fogged, seed, x, y);
      final east = _fogAt(p, land, fogged, seed, x + 1, y);
      final near = _fogAt(p, land, fogged, seed, x + 1, y + 1);
      final west = _fogAt(p, land, fogged, seed, x, y + 1);
      quad(
        cx,
        cy - _th / 2,
        top,
        cx + _tw / 2,
        cy,
        east,
        cx,
        cy + _th / 2,
        near,
        cx - _tw / 2,
        cy,
        west,
      );
      if (ht > left) {
        final d = (ht - left) * _lh;
        quad(
          cx - _tw / 2,
          cy,
          west,
          cx,
          cy + _th / 2,
          near,
          cx,
          cy + _th / 2 + d,
          near,
          cx - _tw / 2,
          cy + d,
          west,
        );
      }
      if (ht > right) {
        final d = (ht - right) * _lh;
        quad(
          cx,
          cy + _th / 2,
          near,
          cx + _tw / 2,
          cy,
          east,
          cx + _tw / 2,
          cy + d,
          east,
          cx,
          cy + _th / 2 + d,
          near,
        );
      }
    }
    if (k == 0) return;
    final vertices = ui.Vertices.raw(
      VertexMode.triangles,
      Float32List.sublistView(_positions, 0, k * 2),
      colors: Int32List.sublistView(_colors, 0, k),
    );
    canvas.drawVertices(vertices, BlendMode.dst, _vertexPaint);
    vertices.dispose();
  }

  /// The least and the most of the fog's cover where it lies whole: the
  /// banks are 0xD8 of 0xFF, the thin between them 0x70.
  static const _fogLeast = 0x70, _fogMost = 0xD8;

  /// The colour of the fog at the corner (X, Y) of the cells, where four
  /// cells meet: its thickness is a smooth noise of [seed] in two sizes,
  /// banks of some seven cells and wisps of two or three, times the share
  /// of the cells round the corner that are [fogged], so that the fog
  /// fades out where the land seen begins. The thick fog is whiter.
  static int _fogAt(
    _Palette p,
    WorldLand land,
    bool Function(int) fogged,
    int seed,
    int x,
    int y,
  ) {
    var inside = 0, under = 0;
    for (var dy = -1; dy <= 0; dy++) {
      for (var dx = -1; dx <= 0; dx++) {
        final cx = x + dx, cy = y + dy;
        if (cx < 0 || cy < 0 || cx >= _n || cy >= _n) continue;
        final i = cy * _n + cx;
        if (!land.inside[i]) continue;
        inside++;
        if (fogged(i)) under++;
      }
    }
    final share = inside == 0 ? 1.0 : under / inside;
    final thick =
        0.65 * _noise(seed, x / 7, y / 7) +
        0.35 * _noise(seed ^ 0x5bd1e995, x / 2.5, y / 2.5);
    final alpha = (share * (_fogLeast + (_fogMost - _fogLeast) * thick))
        .round();
    return _mix(p.fogThin, p.fogThick, thick) & 0xFFFFFF | alpha << 24;
  }

  /// Smooth noise in 0..1 at (x, y): the values of [seed] at the whole
  /// points ([_lattice]) blended between them with a smooth step.
  static double _noise(int seed, double x, double y) {
    final x0 = x.floor(), y0 = y.floor();
    double ease(double t) => t * t * (3 - 2 * t);
    final u = ease(x - x0), v = ease(y - y0);
    final a = _lattice(seed, x0, y0), b = _lattice(seed, x0 + 1, y0);
    final c = _lattice(seed, x0, y0 + 1), d = _lattice(seed, x0 + 1, y0 + 1);
    return (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v;
  }

  /// A value in 0..1 for the whole point (x, y) under [seed], the same
  /// each time it is asked.
  static double _lattice(int seed, int x, int y) {
    var h = (seed * 0x27d4eb2d + x * 0x165667b1 + y * 0x61c88647) & 0xFFFFFFFF;
    h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xFFFFFFFF;
    h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xFFFFFFFF;
    h ^= h >> 15;
    return (h & 0xFFFF) / 0xFFFF;
  }

  /// Whether cell [i] lies under the sea: a sea cell, or one that has not
  /// begun to rise out of it.
  static bool _underSea(World world, int i) =>
      world.land.water[i] == Water.sea || world.risen(i) <= 0;

  /// Puts the top and the raised sides of cell `(x, y)` into the buffers
  /// after [at] corners; returns the corners filled so far.
  static int _ground(World world, _Palette p, _Land own, int x, int y, int at) {
    final land = world.land;
    final i = y * _n + x;
    final ht = _heights[i];
    final water = land.water[i];
    final ground = land.ground[i];
    int top;
    var side = p.sideDirt;

    if (_underSea(world, i)) {
      top = p.sea;
      side = p.sideWater;
    } else if (water != Water.none && world.wet(i)) {
      top = switch (water) {
        Water.lake || Water.sea || Water.none => p.lake,
        Water.river => p.river,
        Water.stream => p.stream,
        Water.spring => p.spring,
        Water.marsh => own.marsh,
        Water.hotSpring => p.hotSpring,
      };
      side = p.sideWater;
    } else if (water != Water.none) {
      top = p.bed;
    } else if (ground == Ground.mountain || ground == Ground.earthHill) {
      final step = (land.height[i] - 4).clamp(0, 2);
      final stone = ground == Ground.mountain;
      // The heart of a range, standing higher, is lit a little brighter.
      final inward = math.min(_inward(land)[i], _crestSteps) - 1;
      top = _shade(
        land.snow[i]
            ? p.snow
            : stone
            ? p.mountain[step]
            : p.hill[step],
        0.94 + inward * 0.03,
      );
      if (stone) side = p.sideRock;
    } else {
      final green = world.green(i);
      final int dressed;
      if (ground == Ground.rock) {
        dressed = p.rock;
        side = p.sideRock;
      } else {
        final forest = world.nature.forest;
        final tree = forest.tree[i];
        var target = land.snow[i]
            ? p.snow
            : ground == Ground.sand
            ? own.sand
            : ground == Ground.ash
            ? p.ash
            : ground == Ground.silt
            ? p.silt
            : tree != null &&
                  forest.age[i] >= tree.growYears * Forest.woodedFrom
            ? switch (tree.kind) {
                TreeKind.building || TreeKind.fruit => own.forest,
                TreeKind.shrub || TreeKind.reed || TreeKind.fuel => own.bush,
              }
            : land.tree[i] == null && land.fruit[i] > 0
            ? own.bush
            : own.meadowAt(i, land);
        // Burnt ground darkens, all of it alike while the fewest years of
        // ash a cell may have are left, then less each year, to nothing
        // as its ash runs out: each cell on its own year.
        final ash = forest.ash[i];
        if (ash > 0) {
          target = _mix(
            target,
            p.burnt,
            _burntMost * math.min(1, ash / Fire.ashLeast),
          );
        }
        dressed = _mix(p.earth, target, green);
        if (ground == Ground.sand && green >= 1) side = own.sideSand;
      }
      // Green uplands of the midlands darken gently with elevation.
      // Snow, bare stone and other presets keep their usual lighting.
      final shade =
          world.conditions.preset == Preset.midlands &&
              ground == Ground.meadow &&
              !land.snow[i]
          ? 0.95 - (ht - 1).clamp(0.0, 4.0) * 0.025
          : 0.92 + ht * 0.03;
      top = _shade(dressed, shade);
    }

    // The volcano's stone, nearly black while the fewest years a cell's
    // may lie are left, then less each year, to the ground's own colour as
    // it runs out; the ash of an eruption a grey veil over it, going the
    // same way. Only dry land is ever under them.
    if (water == Water.none && !_underSea(world, i)) {
      final forest = world.nature.forest;
      final shade = 0.92 + ht * 0.03;
      final stone = forest.lava[i];
      if (stone > 0) {
        final t = _stoneMost * math.min(1, stone / Volcano.stoneLeast);
        top = _mix(top, _shade(p.stone, shade), t);
        side = _mix(side, p.stone, t * 0.6);
      }
      if (forest.ashfall[i] > 0) {
        final t = _ashfallMost * _ashLeft(world, i);
        top = _mix(top, _shade(p.ashfall, shade), t);
      }
    }

    if (water != Water.none &&
        water != Water.marsh &&
        (water == Water.sea || world.wet(i))) {
      final near = _waterDistance(world, i);
      final deep = water == Water.sea ? p.sea : _mix(top, p.waterDeep, .6);
      top = _mix(
        deep,
        p.waterShallow,
        near == 1
            ? .55
            : near == 2
            ? .22
            : 0,
      );
    }

    final cx = (x - y) * _tw / 2;
    final cy = (x + y - (_n - 1)) * _th / 2 - ht * _lh;
    var k = at;
    // The side towards the viewer's left: the cell at (x, y + 1).
    final left = y + 1 < _n ? _heights[i + _n] : -1.0;
    if (ht > left) {
      final d = (ht - left) * _lh;
      k = _quad(
        k,
        cx - _tw / 2,
        cy,
        cx,
        cy + _th / 2,
        cx,
        cy + _th / 2 + d,
        cx - _tw / 2,
        cy + d,
        _shade(side, 0.82),
      );
    }
    // The side towards the viewer's right: the cell at (x + 1, y).
    final right = x + 1 < _n ? _heights[i + 1] : -1.0;
    if (ht > right) {
      final d = (ht - right) * _lh;
      k = _quad(
        k,
        cx,
        cy + _th / 2,
        cx + _tw / 2,
        cy,
        cx + _tw / 2,
        cy + d,
        cx,
        cy + _th / 2 + d,
        _shade(side, 0.64),
      );
    }
    return _quad(
      k,
      cx,
      cy - _th / 2,
      cx + _tw / 2,
      cy,
      cx,
      cy + _th / 2,
      cx - _tw / 2,
      cy,
      top,
    );
  }

  /// Puts the quad `a b c d` of one [color] into the buffers as two
  /// triangles from corner [k]; returns the corner after them.
  static int _quad(
    int k,
    double ax,
    double ay,
    double bx,
    double by,
    double cx,
    double cy,
    double dx,
    double dy,
    int color,
  ) {
    _corner(k, ax, ay, color);
    _corner(k + 1, bx, by, color);
    _corner(k + 2, cx, cy, color);
    _corner(k + 3, ax, ay, color);
    _corner(k + 4, cx, cy, color);
    _corner(k + 5, dx, dy, color);
    return k + 6;
  }

  static void _corner(int k, double x, double y, int color) {
    _positions[k * 2] = x;
    _positions[k * 2 + 1] = y;
    _colors[k] = color;
  }

  static bool _dryBank(World world, int x, int y) {
    final land = world.land, n = land.size;
    if (x < 0 || y < 0 || x >= n || y >= n) return false;
    final i = y * n + x;
    return land.inside[i] && land.water[i] == Water.none && world.risen(i) > 0;
  }

  // Only already emerged land forms a shore while the world is rising.
  static int _waterDistance(World world, int i) {
    final n = world.land.size, x = i % n, y = i ~/ n;
    for (var r = 1; r <= 2; r++) {
      for (var dx = -r; dx <= r; dx++) {
        final dy = r - dx.abs();
        if (_dryBank(world, x + dx, y + dy) ||
            (dy != 0 && _dryBank(world, x + dx, y - dy))) {
          return r;
        }
      }
    }
    return 3;
  }

  static const _waterCorners = [
    Offset(0, -_th / 2),
    Offset(_tw / 2, 0),
    Offset(0, _th / 2),
    Offset(-_tw / 2, 0),
  ];
  static const _bankOffsets = [(0, -1), (1, 0), (0, 1), (-1, 0)];

  static void _waterDetail(
    Canvas canvas,
    World world,
    _Palette p,
    int i,
    double cx,
    double cy,
  ) {
    final n = world.land.size, x = i % n, y = i ~/ n;
    for (var edge = 0; edge < 4; edge++) {
      final (dx, dy) = _bankOffsets[edge];
      if (!_dryBank(world, x + dx, y + dy)) continue;
      final a = _waterCorners[edge], b = _waterCorners[(edge + 1) % 4];
      _path
        ..reset()
        ..moveTo(cx + a.dx, cy + a.dy)
        ..lineTo(cx + b.dx, cy + b.dy)
        ..lineTo(cx + b.dx * .78, cy + b.dy * .78)
        ..lineTo(cx + a.dx * .78, cy + a.dy * .78)
        ..close();
      canvas.drawPath(_path, _detailPaint..color = p.shore);
    }
    if (_hash(i, 71) < .10) {
      final dx = (_hash(i, 72) - .5) * 7, dy = (_hash(i, 73) - .5) * 3;
      canvas.drawLine(
        Offset(cx + dx - 2, cy + dy),
        Offset(cx + dx + 2, cy + dy),
        p.ripple,
      );
    }
  }

  /// Draws what stands on cell [i], its top centred at `(cx, cy)`: stones on
  /// rock, and once the cell greens, nature's tree, bush or reeds grown as
  /// far as their age says, or the bare trunk of a dead one; the trees of a
  /// marsh on hummocks.
  ///
  /// The trees stand on the spots of [Trunks.of], where the animals walk
  /// round them, each drawn on the canvas of [layers] of its spot; stones
  /// and berries on the first. What lies flat — the shore and ripples of
  /// the water, flakes of ash, a patch of grass — goes on [flat], with the
  /// ground, under all that stands on the cell.
  static void _cover(
    List<Canvas> layers,
    World world,
    _Palette p,
    TreeSigns signs,
    _Land own,
    int i,
    double cx,
    double cy, {
    Canvas? flat,
    bool showForest = true,
  }) {
    final land = world.land;
    final water = land.water[i];
    if (water != Water.none && water != Water.marsh) {
      if (water == Water.sea || world.wet(i)) {
        _waterDetail(flat ?? layers[0], world, p, i, cx, cy);
      }
      return;
    }
    if (_underSea(world, i)) return;
    final ground = land.ground[i];
    final canvas = layers[0];
    final forest = world.nature.forest;
    if (forest.ashfall[i] > 0 && !(forest.lava[i] > 0)) {
      _flakes(flat ?? canvas, p, world, i, cx, cy);
    }
    if (_mountain(land, i)) return;
    if (ground == Ground.rock) {
      _oval(canvas, p.stoneDark, cx + 3, cy, 3.5, 2);
      _oval(canvas, p.stoneLight, cx - 4, cy + 1.5, 2.4, 1.4);
      return;
    }
    if (ground == Ground.mountain || ground == Ground.earthHill) return;
    final green = world.green(i);
    final tree = forest.tree[i];
    final dead = tree == null && forest.dead[i] > 0 ? forest.deadKind[i] : null;
    final standing = tree ?? dead;
    // Decorative ground cover, recorded with the row rather than animated.
    if (green > .9 &&
        water == Water.none &&
        ground == Ground.meadow &&
        !land.snow[i] &&
        forest.ash[i] == 0 &&
        (tree == null || !showForest)) {
      _meadowDetail(
        flat ?? canvas,
        canvas,
        own,
        i,
        cx,
        cy,
        wooded: tree != null,
      );
    }
    if (standing == null) {
      if (land.tree[i] == null && land.fruit[i] > 0) {
        _berries(canvas, p, cx, cy, land.fruit[i], green);
      }
      return;
    }
    if (!showForest) return;
    // Trees come up first, the low growth after them.
    final from = switch (standing.kind) {
      TreeKind.building || TreeKind.fruit => 0.35,
      TreeKind.shrub || TreeKind.reed || TreeKind.fuel => 0.6,
    };
    if (green <= from) return;
    final grow = (green - from) / (1 - from);
    if (grow <= 0) return;
    final spots = drawnSpots(world, i);
    final hummocks = water == Water.marsh && standing.kind != TreeKind.reed;
    final dust = forest.ashfall[i] > 0 ? _dustMost * _ashLeft(world, i) : 0.0;
    for (var k = 0; k < Trunks.spots.length; k++) {
      if (spots & 1 << k == 0) continue;
      final canvas = layers[k];
      final spot = Trunks.spots[k];
      final dx = spot.across * _tw / 2;
      final dy = spot.deep * _th / 2;
      if (hummocks) {
        _oval(canvas, p.hummock, cx + dx, cy + dy, 3.4 * grow, 1.5 * grow);
      }
      // Trees of one age do not grow as one: each on its spot has its
      // own pace, up to the years its species takes, and its own size
      // grown.
      final own = i * Trunks.spots.length + k;
      final size = 1 - _sizeSpread * _hash(own, 3);
      if (tree != null) {
        final years = tree.growYears * (1 - _paceSpread * _hash(own, 2));
        final g = grow * size * math.min(1, forest.age[i] / years);
        if (g > 0) {
          signs.paint(canvas, tree, cx + dx, cy + dy, g, dust: dust);
        }
      } else if (dead != null) {
        _path.reset();
        _snag(dead, cx + dx, cy + dy, grow * size);
        canvas.drawPath(_path, p.snag..strokeWidth = _snagWidth * grow * size);
      }
    }
  }

  /// Flecks the ash of an eruption on cell [i], whose middle is at
  /// `(cx, cy)`: a few dark and pale flakes, fewer as the ash runs out, so
  /// the grey reads as ash and not as bare stone.
  static void _flakes(
    Canvas canvas,
    _Palette p,
    World world,
    int i,
    double cx,
    double cy,
  ) {
    final left = _ashLeft(world, i);
    final count = (7 * left).ceil();
    for (var k = 0; k < count; k++) {
      // Within the cell's diamond: across and deep, each -1..1, kept
      // inside by their sum.
      var a = _hash(i, 120 + k) * 2 - 1, d = _hash(i, 140 + k) * 2 - 1;
      final over = a.abs() + d.abs();
      if (over > 0.85) {
        a *= 0.85 / over;
        d *= 0.85 / over;
      }
      final r = 0.5 + 0.5 * _hash(i, 160 + k);
      _oval(
        canvas,
        k.isEven ? p.flakeDark : p.flakeLight,
        cx + a * _tw / 2,
        cy + d * _th / 2,
        r,
        r * 0.6,
      );
    }
  }

  /// A patch of grass on cell [i], lying flat on [flat], or a tuft
  /// standing up from it on [canvas].
  static void _meadowDetail(
    Canvas flat,
    Canvas canvas,
    _Land own,
    int i,
    double cx,
    double cy, {
    required bool wooded,
  }) {
    final seed = _hash(i, 91);
    final color = wooded ? own.forest : own.meadow;
    if (seed < .18) {
      final dx = (_hash(i, 92) - .5) * 4;
      final dy = (_hash(i, 93) - .5) * 2;
      _path
        ..reset()
        ..moveTo(cx - 7 + dx, cy + dy)
        ..lineTo(cx - 2 + dx, cy - 2.8 + dy)
        ..lineTo(cx + 5 + dx, cy - 1.6 + dy)
        ..lineTo(cx + 7 + dx, cy + .2 + dy)
        ..lineTo(cx + 1 + dx, cy + 2.7 + dy)
        ..lineTo(cx - 5 + dx, cy + 1.4 + dy)
        ..close();
      flat.drawPath(
        _path,
        _detailPaint..color = Color(_mix(color, own.grassPatch, .21)),
      );
    } else if (seed > .78) {
      final dx = (_hash(i, 94) - .5) * 10, dy = (_hash(i, 95) - .5) * 3;
      _path
        ..reset()
        ..moveTo(cx + dx - 1.8, cy + dy)
        ..lineTo(cx + dx - 2.5, cy + dy - 2.4)
        ..lineTo(cx + dx - .5, cy + dy - .5)
        ..lineTo(cx + dx, cy + dy - 3.3)
        ..lineTo(cx + dx + 1, cy + dy - .5)
        ..lineTo(cx + dx + 2.8, cy + dy - 2)
        ..lineTo(cx + dx + 1.7, cy + dy + .4)
        ..close();
      canvas.drawPath(_path, _detailPaint..color = Color(_shade(color, .70)));
    }
  }

  static final _detailPaint = Paint();

  static final _path = Path();

  /// How much sooner than its species' years a tree may be grown, as a
  /// share of them, and how much smaller than its sign it may stay.
  static const _paceSpread = 0.4;
  static const _sizeSpread = 0.15;

  /// How thick the wood of a dead tree is drawn.
  static const _snagWidth = 1.0;

  /// How far burnt ground goes toward the colour of a burn while its ash
  /// is fresh: as far as it went before.
  static const _burntMost = 0.75;

  /// How far a cell under the volcano's stone goes toward its colour while
  /// the stone is fresh, and one under the ash of an eruption toward the
  /// ash's: the stone all but hides the ground, the ash all but whitens
  /// it, flecked with flakes ([_flakes]).
  static const _stoneMost = 0.9;
  static const _ashfallMost = 0.85;

  /// How far the crowns of the trees under the ash of an eruption go
  /// toward its grey while it is fresh.
  static const _dustMost = 0.55;

  /// How much of the ash of an eruption is left on cell [i] of [world], from
  /// 1 while it is fresh to nothing as it runs out.
  static double _ashLeft(World world, int i) =>
      math.min(1, world.nature.forest.ashfall[i] / Volcano.ashfallLeast);

  /// Adds to [_path] the bare trunk of a dead [tree] whose foot stands at
  /// `(x, y)`, grown to [grow], as the sketch's `drawDead`: a bush leaves
  /// two bare stems, a tree a trunk with two broken boughs, as large as
  /// the species' [_radius] says.
  static void _snag(Tree tree, double x, double y, double grow) {
    final r = _radius(tree) * grow;
    if (_bushy(tree)) {
      _path
        ..moveTo(x - r, y)
        ..lineTo(x - r * 0.3, y - r)
        ..moveTo(x + r, y)
        ..lineTo(x + r * 0.3, y - r);
      return;
    }
    _path
      ..moveTo(x, y)
      ..lineTo(x, y - r * 2.2)
      ..moveTo(x, y - r * 1.2)
      ..lineTo(x - r * 0.8, y - r * 2)
      ..moveTo(x, y - r * 1.5)
      ..lineTo(x + r * 0.7, y - r * 2.3);
  }

  /// The size of [tree] its dead trunk is drawn by: the `r` of the sketch's
  /// trees, whose signs stand about as tall as the map's. A species the
  /// sketch has not is given that of its nearest kin there, or, a tree,
  /// its sign's height over 2.5, as tall as a round crown of the sketch
  /// stands over its `r`.
  static double _radius(Tree tree) => switch (tree) {
    Tree.oak => 4.3,
    Tree.linden => 3.8,
    Tree.beech => 4.0,
    Tree.wildApple || Tree.alder || Tree.larch || Tree.birch => 3.2,
    Tree.willow || Tree.olive => 3.2,
    Tree.hazel => 3.0,
    Tree.spruce || Tree.pine || Tree.fig => 3.4,
    Tree.datePalm || Tree.coconutPalm => 3.6,
    Tree.acacia => 4.2,
    Tree.cypress || Tree.dwarfBirch || Tree.shrub => 2.6,
    // Not in the sketch: kin, or the sign's height over 2.5.
    Tree.fir => 3.4,
    Tree.reed => 2.6,
    Tree.banana => 3.0,
    Tree.mango || Tree.breadfruit => 4.0,
    Tree.kapok => 4.6,
    Tree.bamboo => 3.4,
    Tree.baobab => 4.4,
    Tree.wildGrape => 3.0,
    Tree.mangrove => 3.8,
  };

  /// Whether [tree] is a bush, as nature counts one: its dead stems stand
  /// low and not long.
  static bool _bushy(Tree tree) =>
      tree.kind == TreeKind.shrub ||
      tree.kind == TreeKind.reed ||
      tree == Tree.hazel ||
      tree == Tree.dwarfBirch;

  /// Berry bushes on a cell with no tree, bearing [fruit].
  static void _berries(
    Canvas canvas,
    _Palette p,
    double cx,
    double cy,
    double fruit,
    double green,
  ) {
    if (green <= 0.6) return;
    final grow = (green - 0.6) / 0.4;
    for (final (dx, dy) in const [(-3.0, 0.0), (3.0, 1.0)]) {
      _oval(
        canvas,
        p.leaves,
        cx + dx,
        cy + dy - 1.5 * grow,
        3.2 * grow,
        2.4 * grow,
      );
    }
    _fill.color = p.berry;
    final berries = math.min(5, fruit.round());
    for (var k = 0; k < berries; k++) {
      canvas.drawCircle(
        Offset(cx - 4 * grow + k * 2 * grow, cy - (2 - k % 2) * grow),
        0.8 * grow,
        _fill,
      );
    }
  }

  static void _oval(
    Canvas canvas,
    Color color,
    double x,
    double y,
    double rx,
    double ry,
  ) {
    _fill.color = color;
    canvas.drawOval(Rect.fromLTRB(x - rx, y - ry, x + rx, y + ry), _fill);
  }
}
