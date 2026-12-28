import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/helper_numbers.dart';
import 'package:saqlume/core/model/settings_problems.dart';
import 'package:saqlume/core/model/snapshot.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/l10n/app_localizations_en.dart';
import 'package:saqlume/l10n/app_localizations_ru.dart';
import 'package:saqlume/tracker/tracker_offers.dart';

import '../support/snapshot_fixtures.dart';

/// The helper's numbers in the window's words (task 562).
void main() {
  final en = AppLocalizationsEn();
  final ru = AppLocalizationsRu();

  test('the keys and the defaults are the helper’s', () {
    expect(
      {for (final number in HelperNumber.values) number.key: number.byDefault},
      jsonDecode(
        File('protocol/fixtures/helper-number-defaults.json')
            .readAsStringSync(),
      ),
    );
  });

  test('a snapshot says them, and an older helper’s says none', () {
    final said = Snapshot.fromJson({
      ...snapshotJson(),
      'helper_values': {'tracker.more_time': 45, 'history.days': 'x'},
    }).helperNumbers;
    expect(HelperNumber.moreTimeMinutes.of(said), 45);
    expect(HelperNumber.historyDays.of(said), 30);
    expect(HelperNumber.lidReleaseCharge.of(said), 20);
    final older = Snapshot.fromJson(snapshotJson());
    expect(older.helperNumbers, isNull);
    expect(HelperNumber.moreTimeMinutes.of(older.helperNumbers), 30);
  });

  test('the lid’s chart promises no pace that is a setting', () {
    for (final words in [ru, en]) {
      for (final said in [
        words.machineRowLidExplanation,
        words.machineRowLidExplanationLinux,
      ]) {
        expect(said, isNot(contains(RegExp('[0-9]'))));
      }
    }
  });

  test('Russian minutes and days agree with their number', () {
    expect([1, 2, 5, 21, 30, 45].map(ru.trackerLimitMoreTime), [
      'Ещё 1 минуту',
      'Ещё 2 минуты',
      'Ещё 5 минут',
      'Ещё 21 минуту',
      'Ещё 30 минут',
      'Ещё 45 минут',
    ]);
    expect(ru.trackerLimitByWordGives('minutes', 41), ' — ещё 41 минуту');
    expect(ru.lineCommentsLostBody(1, 30), contains('в ней 1 день не было'));
    expect(ru.lineCommentsLostBody(3, 30), contains('в ней 3 дня не было'));
    expect(ru.lineCommentsLostBody(7, 30), contains('в ней 7 дней не было'));
    expect(ru.lineCommentsLostBody(7, 1), contains('уйдут через 1 день'));
    expect(ru.lineCommentsLostBody(7, 3), contains('уйдут через 3 дня'));
    expect(ru.lineCommentsLostBody(7, 30), contains('уйдут через 30 дней'));
    expect(
      ru.rowActionHandOverLease(7),
      'Попросить отдать, через 7 мин забрать',
    );
    expect(
      ru.rowActionHandOverToQueue(7),
      'Попросить отдать, через 7 мин — следующему',
    );
  });

  test('each phrase says the number it is given', () {
    for (final words in <AppLocalizations>[en, ru]) {
      expect(words.settingsLidHoldExplanation(35), contains('35%'));
      expect(words.settingsLidHoldExplanationLinux(35), contains('35%'));
      expect(words.trackerRoutineLimitDefault('3 h'), contains('3 h'));
      expect(
        words.trackerReviewRunOut('Codex', 'silent'),
        isNot(contains('90')),
      );
    }
    expect(en.trackerLimitMoreTime(1), '1 more minute');
    expect(en.lineCommentsLostBody(1, 30), contains('silent for a day.'));
    expect(
      en.trackerNoteStageMore('minutes', 45, 'Review'),
      'the owner gave stage “Review” another 45 minutes',
    );
  });

  /// The refusal carries the number it refused by: the setting may have
  /// changed since.
  test('a rule too close is refused with the interval of the refusal', () {
    String said(AppLocalizations words, String message) => trackerRefusalSaid(
      words,
      HelperProtocolException('routine_rule_too_often', message),
    );
    const told =
        'Runs of a routine are at least 60 minutes apart '
        '(the setting routines.min_interval).';
    expect(said(ru, told), 'Запуски — не чаще раза в 60 минут.');
    expect(said(en, told), 'Runs are at least 60 minutes apart.');
    expect(said(en, 'an older helper’s words'), contains('5 minutes'));
  });

  test('two settings that do not agree: both, and what stays', () {
    SettingsProblems problem(String side) => SettingsProblems.tryFromJson({
      'id': 'one',
      'kind': 'against',
      'line': 12,
      'key': 'devices.default_term',
      'found': '180',
      'kept': '240',
      'other': 'devices.longest_term',
      'other_found': '60',
      'other_kept': '1440',
      'side': side,
    })!;
    expect(
      problem('at_most').body(ru),
      'settings.conf, строка 12: devices.default_term — 180, а должно быть '
      'не больше devices.longest_term — 60. Действуют прежние: 240 и 1440.',
    );
    expect(problem('below').body(ru), contains('должно быть меньше'));
    expect(problem('above').body(en), contains('has to be above'));
    expect(problem('at_least').body(en), contains('has to be at least'));
    expect(problem('at_most').title(ru), isNotEmpty);
  });

  testWidgets('a widget says the default with none above, and hears a change', (
    tester,
  ) async {
    Widget reader() => Directionality(
      textDirection: TextDirection.ltr,
      child: Builder(
        builder: (context) =>
            Text('${HelperNumbers.of(context, HelperNumber.handoverMinutes)}'),
      ),
    );
    await tester.pumpWidget(reader());
    expect(find.text('5'), findsOneWidget);
    final child = reader();
    await tester.pumpWidget(
      HelperNumbers(said: const {'devices.handover_time': 9}, child: child),
    );
    expect(find.text('9'), findsOneWidget);
    await tester.pumpWidget(HelperNumbers(said: null, child: child));
    expect(find.text('5'), findsOneWidget);
  });
}
