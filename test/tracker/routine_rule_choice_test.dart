import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/routine_event.dart';
import 'package:saqlume/core/model/routine_task.dart' show RoutineKind;
import 'package:saqlume/tracker/routine_rule_choice.dart';

void main() {
  test('a rule the form can show reads into its parts and back', () {
    for (final rule in [
      'every 30m',
      'every 2h',
      'every 1d',
      'at 09:00 daily',
      'at 10:05 mon,wed',
      'at 23:59 sun',
      'at 09:00 monthly 1',
      'at 00:05 monthly 31',
      'manual',
    ]) {
      expect(RoutineRuleChoice.parse(rule)?.rule, rule, reason: rule);
    }
    // Days come back Monday first, as the helper writes them.
    expect(
      RoutineRuleChoice.parse('at 7:00 fri,mon')?.rule,
      'at 07:00 mon,fri',
    );
    expect(
      RoutineRuleChoice.parse('at 08:00 mon,tue,wed,thu,fri,sat,sun')?.rule,
      'at 08:00 daily',
    );
    expect(
      RoutineRuleChoice.parse('at 7:00 monthly 05')?.rule,
      'at 07:00 monthly 5',
    );
  });

  test('a rule written by hand the form cannot show reads as none, and none '
      'is a new task\'s', () {
    for (final rule in [
      'at 09:00 workdays',
      'every 90s',
      'every 0m',
      'at 25:00 daily',
      'at 25:00 monthly 1',
      'at 09:00 monthly',
      'at 09:00 monthly 0',
      'at 09:00 monthly 32',
      'at 09:00 monthly 1.5',
      'at 09:00 monthly last',
      'at 09:00 monthly 1 15',
      'at 09:00 mon 1',
      'cron 0 9 * * *',
    ]) {
      expect(RoutineRuleChoice.parse(rule), isNull, reason: rule);
    }
    expect(RoutineRuleChoice.parse(null)?.rule, 'every 30m');
    expect(RoutineRuleChoice.parse('  ')?.rule, 'every 30m');
  });

  test('every day is a kind of its own, and all seven days named read as '
      'days of the week (task 393)', () {
    expect(
      RoutineRuleChoice.parse('at 09:00 daily')?.kind,
      RoutineRuleKind.daily,
    );
    final all = RoutineRuleChoice.parse('at 08:00 mon,tue,wed,thu,fri,sat,sun');
    expect(all?.kind, RoutineRuleKind.at);
    expect(all?.copyWith(kind: RoutineRuleKind.daily).rule, 'at 08:00 daily');
    expect(
      const RoutineRuleChoice(kind: RoutineRuleKind.daily, days: {}).complete,
      isTrue,
    );
  });

  test('a time of day on no day and an interval of none are not complete', () {
    const at = RoutineRuleChoice(kind: RoutineRuleKind.at, days: {});
    expect(at.complete, isFalse);
    expect(RoutineRuleChoice.fresh.copyWith(count: 0).complete, isFalse);
    expect(RoutineRuleChoice.fresh.complete, isTrue);
  });

  onceCases();
  eventCases();
}

void eventCases() {
  test('a rule on events reads into its parts and back (task 383)', () {
    for (final rule in [
      'on low_power_mode:began',
      'on low_power_mode:began,ended',
      'on low_disk_space:began,worse,ended apart 1h',
      'on low_disk_space:began limit_low:worse apart 1d',
      'on helper_stalled:happened',
    ]) {
      final choice = RoutineRuleChoice.parse(rule);
      expect(choice?.kind, RoutineRuleKind.event, reason: rule);
      expect(choice?.rule, rule, reason: rule);
      expect(choice?.complete, isTrue, reason: rule);
      expect(RoutineKind.of(rule), RoutineKind.event, reason: rule);
    }
    // The moments come back in their order.
    expect(
      RoutineRuleChoice.parse('on low_power_mode:ended,began')?.rule,
      'on low_power_mode:began,ended',
    );
    for (final rule in [
      'on',
      'on apart 1h',
      'on low_power_mode',
      'on low_power_mode:',
      'on low_power_mode:worse',
      'on low_power_mode:began:ended',
      'on rain:began',
      'on low_power_mode:began apart',
      'on low_power_mode:began apart 0m',
      'on low_power_mode:began apart soon',
    ]) {
      expect(RoutineRuleChoice.parse(rule), isNull, reason: rule);
    }
  });

  test('a rule on no event, or on one at no moment, is not complete', () {
    const none = RoutineRuleChoice(kind: RoutineRuleKind.event);
    expect(none.complete, isFalse);
    expect(
      none
          .copyWith(events: [const RoutineEventChoice('low_disk_space', {})])
          .complete,
      isFalse,
    );
  });
}

void onceCases() {
  test('a rule of one run reads into its parts and back (task 393)', () {
    for (final rule in ['once 2026-12-20 09:00', 'once 2028-02-29 23:59']) {
      final choice = RoutineRuleChoice.parse(rule);
      expect(choice?.kind, RoutineRuleKind.once, reason: rule);
      expect(choice?.rule, rule, reason: rule);
      expect(choice?.complete, isTrue, reason: rule);
    }
    expect(
      RoutineRuleChoice.parse('once 2026-12-20 09:05')?.moment,
      DateTime(2026, 12, 20, 9, 5),
    );
    for (final rule in [
      'once 2026-02-30 09:00',
      'once 2027-02-29 09:00',
      'once 2026-12-20 24:00',
      'once 2026-12-20 9:00',
      'once 2026-12-20',
      'once 2026-12-20 09:00 daily',
      'once tomorrow 09:00',
    ]) {
      expect(RoutineRuleChoice.parse(rule), isNull, reason: rule);
    }
  });

  test('one time chosen starts at the first whole hour an hour on', () {
    expect(
      RoutineRuleChoice.onceAfter(DateTime(2026, 12, 20, 14, 20)).rule,
      'once 2026-12-20 16:00',
    );
    expect(
      RoutineRuleChoice.onceAfter(DateTime(2026, 12, 20, 14)).rule,
      'once 2026-12-20 15:00',
    );
    expect(
      RoutineRuleChoice.onceAfter(DateTime(2026, 12, 31, 23, 30)).rule,
      'once 2027-01-01 01:00',
    );
  });
}
