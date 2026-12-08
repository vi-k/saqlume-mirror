import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Brightness;

import 'package:flutter/rendering.dart';

import '../sim/nature/species.dart';
import 'animal_signs.dart';
import 'hare_motion.dart';
import 'person_gait.dart';
import 'person_look.dart';
import 'person_signs.dart';

/// Where an animal standing on the map is drawn about its feet, in the
/// land's units ([AnimalSigns.paint] at `(0, 0)`): the smallest rectangle
/// that holds it facing any way, in any pose, grazing, striding or
/// swimming, with a unit to spare round it. A young one, under a year old,
/// is drawn smaller and has an extent of its own.
///
/// It is found from the drawing itself, once for each species and age:
/// the animal is drawn in all its poses on a canvas that only sums up the
/// bounds of the shapes ([_ExtentCanvas]). So a new model or a changed one
/// needs no table to be kept up to date. A shape that canvas does not know
/// leaves the extent at [whole], the box with room for the largest animal.
abstract final class AnimalExtent {
  /// The box with room for any animal: what every one had before the
  /// extents were measured.
  static const whole = Rect.fromLTRB(-20, -36, 20, 6);

  static final _found = <(Species, bool), Rect>{};

  /// The extent of [species], [young] or grown.
  static Rect of(Species species, {required bool young}) =>
      _found.putIfAbsent((species, young), () => _measure(species, young));

  static final _people = <bool, Rect>{};

  /// The extent of a person of the tribe ([PersonSigns.paint]), a [child]
  /// or grown, measured as an animal's is: a man or a woman, facing any
  /// way, at any stride, walking or running away, and wading.
  static Rect person({required bool child}) =>
      _people.putIfAbsent(child, () => _measurePerson(child));

  static Rect _measurePerson(bool child) {
    final canvas = _ExtentCanvas();
    for (var dir = 0; dir < 4; dir++) {
      for (final female in const [false, true]) {
        for (final fleeing in const [false, true]) {
          for (final climate in PersonClimate.values) {
            for (var frame = 0; frame < 16; frame++) {
              final gait = PersonGait(frame / 16).at(
                map: Offset.zero,
                ground: Offset.zero,
                seconds: 0,
                dir: dir,
                child: child,
                running: fleeing,
              );
              PersonSigns.paint(
                canvas,
                0,
                0,
                dir,
                child: child,
                female: female,
                stride: 0,
                brightness: Brightness.light,
                fleeing: fleeing,
                wading: frame == 0,
                gait: gait,
                look: PersonLook(climate: climate, hairStyle: frame % 3),
              );
            }
          }
        }
      }
    }
    final bounds = canvas.bounds;
    if (canvas.unknown || bounds == null) return whole;
    return bounds.inflate(1);
  }

  /// How many steps each pose is tried at between its ends: a head turning
  /// down may reach farther halfway than at either end.
  static const _steps = 4;

  static Rect _measure(Species species, bool young) {
    final canvas = _ExtentCanvas();
    void paint(
      int dir, {
      double grazing = 0,
      double stride = 0,
      double? hopPhase,
      double? gaitPhase,
      double? mousing,
      bool swim = false,
    }) => AnimalSigns.paint(
      canvas,
      species,
      0,
      0,
      dir,
      Brightness.light,
      age: young ? 0.5 : 3,
      grazing: grazing,
      stride: stride,
      hopPhase: hopPhase,
      gaitPhase: gaitPhase,
      mousing: mousing,
      swim: swim,
    );
    for (var dir = 0; dir < 4; dir++) {
      for (var g = 0; g <= _steps; g++) {
        for (var st = -_steps; st <= _steps; st++) {
          paint(dir, grazing: g / _steps, stride: st / _steps);
        }
      }
      if ((HareMotion.supports(species) || species == Species.squirrel)) {
        for (var phase = 0; phase < 64; phase++) {
          paint(dir, hopPhase: phase / 64);
        }
      }
      for (var phase = 0; phase < 64; phase++) {
        paint(dir, gaitPhase: phase / 64);
      }
      if (species == Species.fox) {
        for (var phase = 0; phase <= 100; phase++) {
          paint(dir, mousing: phase / 100);
        }
      }
      paint(dir, swim: true);
    }
    final bounds = canvas.bounds;
    if (canvas.unknown || bounds == null) return whole;
    return bounds.inflate(1);
  }
}

/// A canvas that draws nothing and keeps the bounds of everything drawn on
/// it, as the transforms it was given place it and within the rectangles
/// it was clipped to: the bounds of a path's points, which hold its curves,
/// widened by a stroke's width. A swimmer's body is clipped at the water.
/// Anything else marks it [unknown].
final class _ExtentCanvas implements Canvas {
  final _stack = [Matrix4.identity()];

  /// What each saved state is clipped to, as placed; null for none.
  final _clips = <Rect?>[null];

  Rect? bounds;
  var unknown = false;

  Matrix4 get _matrix => _stack.last;

  void _add(Rect local, Paint paint) {
    var r = local;
    if (paint.style == PaintingStyle.stroke) {
      r = r.inflate(_reach(paint));
    }
    var placed = MatrixUtils.transformRect(_matrix, r);
    final clip = _clips.last;
    if (clip != null) {
      if (!clip.overlaps(placed)) return;
      placed = placed.intersect(clip);
    }
    bounds = bounds?.expandToInclude(placed) ?? placed;
  }

  /// How far past its path a stroke of [paint] may reach: half its width,
  /// and at a mitred corner no sharper than 60° twice that. The animals
  /// have no sharper one; the test that draws them all holds it.
  static double _reach(Paint paint) {
    final half = paint.strokeWidth / 2;
    return paint.strokeJoin == StrokeJoin.miter ? half * 2 : half;
  }

  @override
  void save() {
    _stack.add(_matrix.clone());
    _clips.add(_clips.last);
  }

  @override
  void restore() {
    if (_stack.length < 2) return;
    _stack.removeLast();
    _clips.removeLast();
  }

  @override
  int getSaveCount() => _stack.length;

  @override
  void translate(double dx, double dy) =>
      _matrix.multiply(Matrix4.translationValues(dx, dy, 0));

  @override
  void scale(double sx, [double? sy]) =>
      _matrix.multiply(Matrix4.diagonal3Values(sx, sy ?? sx, 1));

  @override
  void rotate(double radians) => _matrix.multiply(Matrix4.rotationZ(radians));

  @override
  void skew(double sx, double sy) => _matrix.multiply(
    Matrix4.identity()
      ..setEntry(0, 1, sx)
      ..setEntry(1, 0, sy),
  );

  @override
  void transform(Float64List matrix4) =>
      _matrix.multiply(Matrix4.fromFloat64List(matrix4));

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) {
    if (clipOp == ui.ClipOp.difference) return;
    final placed = MatrixUtils.transformRect(_matrix, rect);
    final clip = _clips.last;
    _clips.last = clip == null ? placed : clip.intersect(placed);
  }

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      clipRect(path.getBounds());

  @override
  void drawPath(Path path, Paint paint) => _add(path.getBounds(), paint);

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) =>
      _add(Rect.fromPoints(p1, p2).inflate(paint.strokeWidth / 2), paint);

  @override
  void drawOval(Rect rect, Paint paint) => _add(rect, paint);

  /// The whole oval of an arc: no smaller than the arc, and the rings of
  /// water drawn in halves make up the whole oval between them.
  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) => _add(rect, paint);

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      _add(Rect.fromCircle(center: c, radius: radius), paint);

  @override
  void drawRect(Rect rect, Paint paint) => _add(rect, paint);

  @override
  void drawRRect(RRect rrect, Paint paint) => _add(rrect.outerRect, paint);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unknown = true;
    return null;
  }
}
