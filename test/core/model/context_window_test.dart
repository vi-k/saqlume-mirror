import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/context_window.dart';

void main() {
  ContextWindow context(double percent, int tokens, {int window = 1000000}) =>
      ContextWindow(
        usedPercentage: percent,
        totalInputTokens: tokens,
        contextWindowSize: window,
      );

  /// The window before the compaction, read off the percent and the
  /// tokens as Claude Code's status line said them on 2026-12-08.
  test('the compaction window is the roundest count the numbers allow', () {
    // A 400K window: 169K at 42% reads 402K, said 400K.
    expect(context(42, 169059).compactionWindow, 400000);
    expect(context(68, 273056).compactionWindow, 400000);
    // A 300K window (`autoCompactWindow: 300000`).
    expect(context(88, 263221).compactionWindow, 300000);
    // 98K at 10% of a 400K window would be 25%: this 10% is of the
    // whole million, and nothing is said.
    expect(context(10, 98432).compactionWindow, isNull);
    expect(context(28, 275288).compactionWindow, isNull);
    // No round count fits: the nearest thousand.
    expect(context(90, 150000, window: 200000).compactionWindow, 167000);
  });

  /// Under 10% a point of rounding is more than a tenth of the window:
  /// the window is not said, though the share is of it.
  test('a small percent tells no window', () {
    final early = context(9, 36000);
    expect(early.ofTheCompaction, isTrue);
    expect(early.compactionWindow, isNull);
    expect(context(10, 40000).compactionWindow, 400000);
  });
}
