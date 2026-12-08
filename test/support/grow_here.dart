import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';

/// Grows a new world on the case's own isolate, for a runner's
/// `growWorld`: a fake clock never sees an isolate's answer, so a case that
/// steps time by hand cannot wait for `WorldRunner.growApart`.
Future<World> growHere(
  StartConditions c,
  int seed, {
  required double aspect,
  required int size,
}) async => World.create(c, seed, aspect: aspect, size: size);
