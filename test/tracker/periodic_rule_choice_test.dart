import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/periodic_rule_choice.dart';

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
    ]) {
      expect(PeriodicRuleChoice.parse(rule)?.rule, rule, reason: rule);
    }
    // Days come back Monday first, as the helper writes them.
    expect(
      PeriodicRuleChoice.parse('at 7:00 fri,mon')?.rule,
      'at 07:00 mon,fri',
    );
    expect(
      PeriodicRuleChoice.parse('at 08:00 mon,tue,wed,thu,fri,sat,sun')?.rule,
      'at 08:00 daily',
    );
    expect(
      PeriodicRuleChoice.parse('at 7:00 monthly 05')?.rule,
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
      expect(PeriodicRuleChoice.parse(rule), isNull, reason: rule);
    }
    expect(PeriodicRuleChoice.parse(null)?.rule, 'every 30m');
    expect(PeriodicRuleChoice.parse('  ')?.rule, 'every 30m');
  });

  test('a time of day on no day and an interval of none are not complete', () {
    const at = PeriodicRuleChoice(kind: PeriodicRuleKind.at, days: {});
    expect(at.complete, isFalse);
    expect(PeriodicRuleChoice.fresh.copyWith(count: 0).complete, isFalse);
    expect(PeriodicRuleChoice.fresh.complete, isTrue);
  });
}
