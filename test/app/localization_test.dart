import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/busy_question.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// The language is a setting of the application, not of the notifications alone.
/// It reached Telegram a wave ago; this is the wave where the panel follows.
void main() {
  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> open(WidgetTester tester, {required String language}) async {
    await openWindow(
      tester,
      helper,
      size: const Size(1400, 1400),
      snapshot: snapshotJson(settings: settingsJson(language: language)),
    );
  }

  testWidgets('the chosen language reaches the interface', (tester) async {
    await open(tester, language: 'ru');
    expect(find.text('Агенты'), findsWidgets);
    expect(host.calls, isNotEmpty);
  });

  testWidgets('English is what an explicit English asks for', (tester) async {
    await open(tester, language: 'en');
    expect(find.text('Agents'), findsWidgets);
  });

  /// The panel resolves `system` from the locale it sees itself. The helper
  /// resolves its own for Telegram; both read the same preference from the same
  /// system, and a route asking one to tell the other would only add a way for
  /// them to disagree.
  testWidgets('system follows the machine', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('ru');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await open(tester, language: 'system');

    expect(find.text('Агенты'), findsWidgets);
  });

  testWidgets('a language we have no words for reads as English', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('ja');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await open(tester, language: 'system');

    expect(find.text('Agents'), findsWidgets);
  });

  /// A forgotten translation must fail here rather than show the owner an English
  /// line in the middle of a Russian page.
  /// Russian's «one» is 1, 21, 31 and on; one command running is 1 only.
  test('one command running is said of one, not of 21', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    List<({String agent, String program})> running(int count) => [
      for (var index = 0; index < count; index++)
        (agent: 'a$index', program: 'zsh'),
    ];
    expect(busyMessage(ru, running(1)), 'Идёт команда: a0 — zsh.');
    for (final count in [2, 5, 21, 31, 101]) {
      expect(busyMessage(ru, running(count)), startsWith('Идут команды: '));
    }
  });

  test('every key exists in both catalogues', () {
    String keys(String path) {
      final map =
          jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      final names = map.keys.where((key) => !key.startsWith('@')).toList()
        ..sort();
      return names.join(',');
    }

    expect(keys('lib/l10n/app_ru.arb'), keys('lib/l10n/app_en.arb'));
  });

  /// A card is one thing said in several lines, not several headings. Half of
  /// what it says opened with a capital and half did not, and the owner asked
  /// for one way, 2026-09-12: every word a card says of its own starts
  /// lower-case, in every language. Names are not words a card says — a vendor,
  /// a model, a session, a program keep whatever case they came in.
  test('a card opens none of its own words with a capital', () {
    const said = [
      'agentStateWorking',
      'agentStateWaitingPermission',
      'agentStateWaitingInput',
      'agentStateRunningSubagents',
      'agentStateBackgroundJob',
      'agentStateActive',
      'agentStateIdle',
      'agentStateEnded',
      'agentStatePossiblyStuck',
      'agentStateUnloaded',
      'agentStateViewer',
      'viewerInConversation',
      'unloadedFor',
      'unloadedTurnDone',
      'unloadedTurnBlocked',
      'unloadedTurnFailed',
      'unloadedTurnWorking',
      'originYours',
      'originSystem',
      'modelSourceReported',
      'modelSourceConfigured',
      'processEnded',
      'sessionModel',
      'startedByProgram',
      'startedFromSession',
      'startedFrom',
      'inSession',
      'fromSessionThatIsGone',
      'runningFor',
      'ofACore',
      'pidLabel',
    ];

    final offenders = <String>[];
    for (final language in ['en', 'ru']) {
      final map = jsonDecode(
        File('lib/l10n/app_$language.arb').readAsStringSync(),
      ) as Map<String, Object?>;
      for (final key in said) {
        final phrase = map[key]! as String;
        // A phrase that opens with the value it is about says nothing about
        // case: what stands there is a name, and a name wears its own.
        if (phrase.startsWith('{')) continue;
        if (phrase[0] != phrase[0].toLowerCase()) {
          offenders.add('$language.$key: $phrase');
        }
      }
    }

    expect(offenders, isEmpty);
  });

  // docs/conventions.md: the Russian window says «ты», and never in a past
  // tense that would tell a man from a woman (the review of task 361,
  // findings 13 and 14).
  test('the Russian window says «ты» and no gender of the owner', () {
    const word = '[а-яё]';
    final polite = RegExp(
      '(?<!$word)(?:вы|вас|вам|вами|ваш$word*|'
      '(?!коммите(?!$word))$word{2,}(?:й|ь|и)те(?:сь)?)(?!$word)',
      caseSensitive: false,
    );
    final gendered = RegExp(
      '(?<!$word)ты(?: (?:сам|не|уже|ещё))* $word+(?:л|лся|ла|лась)(?!$word)|'
      '(?<!$word)$word+(?:л|лся|ла|лась) ты(?!$word)',
      caseSensitive: false,
    );
    final map = jsonDecode(
      File('lib/l10n/app_ru.arb').readAsStringSync(),
    ) as Map<String, Object?>;
    expect([
      for (final MapEntry(:key, :value) in map.entries)
        if (value case final String phrase when !key.startsWith('@'))
          for (final found in [
            ...polite.allMatches(phrase),
            ...gendered.allMatches(phrase),
          ])
            '$key: ${found[0]}',
    ], isEmpty);
  });
}
