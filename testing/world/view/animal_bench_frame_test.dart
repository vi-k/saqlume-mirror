import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';

void main() {
  test('one full circle, rest and feeding repeat every fourteen seconds', () {
    for (final (time, phase) in [
      (0.0, AnimalBenchPhase.walking),
      (7.999, AnimalBenchPhase.walking),
      (8.0, AnimalBenchPhase.resting),
      (9.999, AnimalBenchPhase.resting),
      (10.0, AnimalBenchPhase.grazing),
      (13.999, AnimalBenchPhase.grazing),
      (14.0, AnimalBenchPhase.walking),
    ]) {
      expect(AnimalBenchFrame.at(time).phase, phase);
      expect(AnimalBenchFrame.at(time + 1400).phase, phase);
    }
    expect(AnimalBenchFrame.at(-1).position, const Offset(22, 0));
  });

  test('walking completes the circle before stopping at its start', () {
    for (final (time, position) in [
      (0.0, const Offset(22, 0)),
      (2.0, const Offset(0, 11)),
      (4.0, const Offset(-22, 0)),
      (6.0, const Offset(0, -11)),
      (8.0, const Offset(22, 0)),
    ]) {
      final frame = AnimalBenchFrame.at(time);
      expect(frame.position.dx, closeTo(position.dx, 1e-9));
      expect(frame.position.dy, closeTo(position.dy, 1e-9));
    }
    for (final (time, dir) in [(1.0, 1), (3.0, 2), (5.0, 3), (7.0, 0)]) {
      expect(AnimalBenchFrame.at(time).dir, dir);
    }
    expect(AnimalBenchFrame.at(.125).stride, closeTo(1, 1e-9));
    expect(AnimalBenchFrame.at(.375).stride, closeTo(-1, 1e-9));
  });

  test('animals stay still for rest and feeding, then lift their heads', () {
    for (var i = 800; i < 1400; i++) {
      final frame = AnimalBenchFrame.at(i / 100);
      expect(frame.position, const Offset(22, 0));
      expect(frame.stride, 0);
    }
    expect(AnimalBenchFrame.at(9).grazing, 0);
    expect(AnimalBenchFrame.at(10).grazing, 0);
    expect(AnimalBenchFrame.at(12).grazing, 1);
    expect(AnimalBenchFrame.at(14 - 1e-6).grazing, closeTo(0, 1e-6));
  });
}
