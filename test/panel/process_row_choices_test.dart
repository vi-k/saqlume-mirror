import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/blocks/consumers_block.dart';

/// Which lengths the panel offers for its list of processes.
///
/// The panel's business, not the helper's: the helper stores whatever length it
/// is given and bounds it against the machine — see
/// `test/core/model/compact_process_rows_setting_test.dart` and the Swift cases
/// beside it. What is decided here is what the owner is offered; the ⋯ of the
/// block offers each, see `test/panel/compact_panel_test.dart`.
void main() {
  /// «переключатель: 5/7/10/15/20» (the owner, 2026-11-11).
  test('the owner is offered five, seven, ten, fifteen and twenty', () {
    expect(processRowChoices, [5, 7, 10, 15, 20]);
  });

  /// The helper composes twenty rows every cycle so that a press is answered with
  /// the rows themselves; a step longer than that would wait for the next cycle,
  /// which is exactly what the owner read as a control that does not work
  /// (2026-09-22). Adding a longer step means teaching
  /// `LiveHelperDaemon.readyConsumerCount` about it first.
  test('the longest step is as long as the helper keeps ready', () {
    expect(processRowChoices.last, 20);
    expect(processRowChoices.last, processRowChoices.reduce(max));
  });
}
