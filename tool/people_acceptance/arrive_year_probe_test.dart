// Measures in which year of a world's life nature has settled, so that
// people can arrive then (`People.arriveYear`, plan
// `docs/records/2026-11-03-world-people-plan.md`, «Замеры»):
//
//   TZ=UTC flutter test tool/people_acceptance/arrive_year_probe_test.dart
//
// The year counts as [World.year] does: 1 is the first year of life, from
// the end of the greening, which is also when the animals arrive.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';

import '../nature_acceptance/acceptance.dart';

/// Years each world lives, and the length of the settled stretch.
const _years = 80, _window = 10;

/// The seeds of the worlds of a preset and mode.
const _seeds = [1, 2, 3, 4];

/// The first year `Y` from which [window] years in a row hold the total
/// within 10 % of the mean over `Y..Y+window`; [years] if none does.
int settledYear(List<int> total, {int window = _window}) {
  // total[0] is year 1.
  for (var y = 1; y + window <= total.length; y++) {
    final span = total.sublist(y - 1, y + window);
    final mean = span.fold<int>(0, (a, b) => a + b) / span.length;
    if (mean > 0 && span.every((n) => (n - mean).abs() <= 0.1 * mean)) {
      return y;
    }
  }
  return total.length;
}

int _median(List<int> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : ((s[m - 1] + s[m]) / 2).round();
}

void main() {
  test('the year nature settles, by preset and amount of water', () {
    final table = StringBuffer();
    final medians = <Preset, int>{};
    final modes = Amount.values;
    table.writeln(
      'preset'.padRight(16) + modes.map((a) => a.name.padLeft(8)).join(),
    );
    for (final p in Preset.values) {
      final row = StringBuffer(p.name.padRight(16));
      var worst = 0;
      for (final a in modes) {
        final ys = <int>[];
        for (final seed in _seeds) {
          final total = <int>[];
          run(
            p,
            seed,
            settings: a,
            years: _years,
            each: (r, y) => total.add(r.world.nature.wildlife.all.length),
          );
          ys.add(settledYear(total));
          if (seed == 1 && a == Amount.usual) {
            // ignore: avoid_print
            print(
              '${p.name} totals, years 1..80 step 5: '
              '${[for (var i = 0; i < total.length; i += 5) total[i]]}',
            );
          }
        }
        final m = _median(ys);
        worst = math.max(worst, m);
        row.write('$m'.padLeft(8));
        // ignore: avoid_print
        print('${p.name} ${a.name}: $ys');
      }
      medians[p] = worst;
      table.writeln(row);
    }
    final top = medians.values.fold(0, math.max);
    final arrive = ((top + 4) ~/ 5) * 5;
    // ignore: avoid_print
    print(
      '$table\nmax of medians $top, arriveYear $arrive '
      '(clamped to ${arrive.clamp(20, 40)})',
    );
    expect(top, greaterThan(0));
  }, timeout: Timeout.none);
}
