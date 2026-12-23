import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'picture_diff.dart';

/// What of a picture its view shows, in the picture's own points: so it is
/// the same place at the same size in a view of another width.
@immutable
final class PicturePlace {
  const PicturePlace({required this.scale, required this.centre});

  /// How many points of the screen a point of the picture takes.
  final double scale;

  /// The point of the picture in the middle of the view.
  final Offset centre;
}

/// A view [room] large of a picture [field] large, two pictures' common
/// ground, with their upper left corners together: where a point of the
/// picture falls in it under a matrix of an `InteractiveViewer`, whose child
/// is as large as the view and has the whole of the picture in its middle.
@immutable
final class PictureRoom {
  PictureRoom({required this.field, required this.room, required double ratio})
    : fit = [
        1 / ratio,
        if (field.width > 0) room.width / field.width,
        if (field.height > 0) room.height / field.height,
      ].reduce(math.min);

  final Size field, room;

  /// The scale at which the whole of it is seen, and no point of it takes
  /// more than one of the screen's.
  final double fit;

  /// Where the picture lies in the viewer's child.
  Rect get fitted => Alignment.center.inscribe(field * fit, Offset.zero & room);

  /// Where it lies in the view under [matrix].
  Rect under(Matrix4 matrix) => MatrixUtils.transformRect(matrix, fitted);

  /// The matrix that shows [place], or the whole for null.
  Matrix4 matrixOf(PicturePlace? place) {
    if (place == null || fit <= 0) return Matrix4.identity();
    final zoom = place.scale / fit;
    final centre = fitted.topLeft + place.centre * fit;
    final moved = room.center(Offset.zero) - centre * zoom;
    return Matrix4.identity()
      ..translateByDouble(moved.dx, moved.dy, 0, 1)
      ..scaleByDouble(zoom, zoom, zoom, 1);
  }

  /// What [matrix] shows; null for the whole, as none has moved it.
  PicturePlace? placeOf(Matrix4 matrix) {
    if (matrix.isIdentity() || fit <= 0) return null;
    final scale = matrix.getMaxScaleOnAxis() * fit;
    final corner = MatrixUtils.transformPoint(matrix, fitted.topLeft);
    return PicturePlace(
      scale: scale,
      centre: (room.center(Offset.zero) - corner) / scale,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PictureRoom &&
      other.field == field &&
      other.room == room &&
      other.fit == fit;

  @override
  int get hashCode => Object.hash(field, room, fit);
}

/// How the reader left a changed picture, whichever view it is in: what of
/// it they look at, which side, and what was found in it.
final class PictureStand extends ChangeNotifier {
  /// Null while the whole of it is seen. Told to nobody: the view that
  /// moves it is the one that shows it.
  PicturePlace? place;

  /// What was found, and of which picture.
  ({Object picture, PictureDiff diff})? found;

  /// Whether what it was is shown in place of what it is.
  bool get before => _before;
  bool _before = false;

  void turn() {
    _before = !_before;
    notifyListeners();
  }

  /// The curtain's edge, from the left of the view, as a part of its width.
  double get edge => _edge;
  double _edge = 0.5;
  set edge(double edge) {
    _edge = edge.clamp(0, 1);
    notifyListeners();
  }

  /// How much of what it is shows through: 0 for what it was alone.
  double get mix => _mix;
  double _mix = 0.5;
  set mix(double mix) {
    _mix = mix.clamp(0, 1);
    notifyListeners();
  }
}
