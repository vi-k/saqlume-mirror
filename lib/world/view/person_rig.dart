import 'dart:math' as math;
import 'dart:ui';

/// Anatomical space: forward, left/right, up. Projection happens only at paint.
final class PersonJoint {
  const PersonJoint(this.x, this.y, this.z);
  final double x, y, z;
  PersonJoint operator +(PersonJoint v) =>
      PersonJoint(x + v.x, y + v.y, z + v.z);
  PersonJoint operator -(PersonJoint v) =>
      PersonJoint(x - v.x, y - v.y, z - v.z);
  PersonJoint operator *(double k) => PersonJoint(x * k, y * k, z * k);
  double dot(PersonJoint v) => x * v.x + y * v.y + z * v.z;
  double get length => math.sqrt(dot(this));
  PersonJoint get unit =>
      length < 1e-9 ? const PersonJoint(1, 0, 0) : this * (1 / length);
  PersonJoint yaw(double a) => PersonJoint(
    x * math.cos(a) - y * math.sin(a),
    x * math.sin(a) + y * math.cos(a),
    z,
  );
  static Offset _forward(int dir) => const [
    Offset(12, 6),
    Offset(-12, 6),
    Offset(-12, -6),
    Offset(12, -6),
  ][dir & 3];

  Offset project(int dir) {
    final forward = _forward(dir) / math.sqrt(180);
    final side = _forward(dir + 1) / math.sqrt(180);
    return forward * x + side * y - Offset(0, z);
  }

  static PersonJoint ground(Offset point, int dir) {
    final f = _forward(dir) / math.sqrt(180);
    final s = _forward(dir + 1) / math.sqrt(180);
    final determinant = f.dx * s.dy - f.dy * s.dx;
    return PersonJoint(
      (point.dx * s.dy - point.dy * s.dx) / determinant,
      (f.dx * point.dy - f.dy * point.dx) / determinant,
      0,
    );
  }
}

final class PersonLeg {
  const PersonLeg(this.hip, this.knee, this.ankle, this.heel, this.toe);
  final PersonJoint hip, knee, ankle, heel, toe;
}

final class PersonArm {
  const PersonArm(this.shoulder, this.elbow, this.hand);
  final PersonJoint shoulder, elbow, hand;
}
