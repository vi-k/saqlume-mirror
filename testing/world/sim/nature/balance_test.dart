// The short run of the balance (spec «Приёмка»): one world of two presets
// for a century, in every check. The full acceptance, 8 worlds of 500
// years on each of the fifteen presets, is
// `TZ=UTC flutter test tool/nature_acceptance`.
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';

import '../../../../tool/nature_acceptance/acceptance.dart';

void main() {
  test('broadleaf and desert hold for 100 years', () {
    // A loose smoke of one world, not the gate: the acceptance holds the
    // averages of eight worlds to 2 years absent in 500 (0.4 in 100) and
    // a drift of 15 %; one world of a century strays further than that.
    for (final p in [Preset.broadleaf, Preset.desert]) {
      final r = run(p, 3, years: 100);
      final why = balanceTable([r]);
      expect(r.forestWorst, lessThanOrEqualTo(6), reason: why);
      for (final s in r.kinds) {
        if (r.start(s) < 10) continue;
        expect(r.absent(s), lessThanOrEqualTo(5), reason: '${s.name}\n$why');
        expect(r.drift(s), lessThanOrEqualTo(0.25), reason: '${s.name}\n$why');
      }
    }
  });

  test('a ruling lets through only its own failure', () {
    // The rulings are those of
    // `docs/records/2026-10-27-world-nature-report.md`. R46: the
    // highland yak drifts at all more only.
    expect(
      notAGate(Preset.highlands, Amount.more, 'yak drift 30 %'),
      isNotNull,
    );
    expect(notAGate(Preset.highlands, Amount.usual, 'yak drift 30 %'), isNull);
    expect(notAGate(Preset.highlands, Amount.less, 'yak drift 30 %'), isNull);
    // Its drift, not its absence.
    expect(
      notAGate(Preset.highlands, Amount.more, 'yak absent 3.0 years'),
      isNull,
    );
    // The taiga's wolf starves no more (R40 lifted with
    // `docs/records/2026-10-29-hunter-hunger-report.md`): its hunger
    // gates like any other.
    for (final a in Amount.values) {
      expect(notAGate(Preset.taiga, a, 'wolf starved 1.3'), isNull);
    }
    // R33 is the volcano's forest; another preset's forest gates.
    expect(
      notAGate(Preset.volcanicIsland, Amount.usual, 'forest drift 4.0 > 3'),
      isNotNull,
    );
    expect(
      notAGate(Preset.broadleaf, Amount.usual, 'forest drift 4.0 > 3'),
      isNull,
    );
  });
}
