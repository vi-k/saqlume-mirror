import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/busy_question.dart';
import 'package:saqlume/l10n/app_localizations.dart';

void main() {
  const pairs = [
    (agent: 'format', program: 'flutter'),
    (agent: 'docs', program: 'npm'),
  ];

  test('each busy pair is a point of the list, in the consoles\' order', () {
    expect(busyList(pairs), 'format — flutter, docs — npm');
    expect(busyList(const [(agent: 'docs', program: 'npm')]), 'docs — npm');
  });

  test('nothing running asks nothing', () {
    expect(
      quitQuestion(lookupAppLocalizations(const Locale('ru')), []),
      isNull,
    );
  });

  test('the question is in the owner\'s language', () {
    expect(quitQuestion(lookupAppLocalizations(const Locale('ru')), pairs), {
      'title': 'Выйти из saqlume?',
      'message': 'Идут команды: format — flutter, docs — npm.',
      'cancel': 'Отмена',
      'quit': 'Выйти',
    });
    expect(
      quitQuestion(lookupAppLocalizations(const Locale('ru')), [
        pairs.first,
      ])?['message'],
      'Идёт команда: format — flutter.',
    );
    expect(quitQuestion(lookupAppLocalizations(const Locale('en')), pairs), {
      'title': 'Quit saqlume?',
      'message': 'Commands are running: format — flutter, docs — npm.',
      'cancel': 'Cancel',
      'quit': 'Quit',
    });
  });

  test("codex's windows whose words would be lost are named after the "
      'commands, or alone', () {
    final words = lookupAppLocalizations(const Locale('ru'));
    expect(
      quitQuestion(words, [pairs.first], unsent: ['myфф', 'docs'])?['message'],
      'Идёт команда: format — flutter. '
      'Пропадёт неотправленный текст: myфф, docs.',
    );
    expect(quitQuestion(words, [], unsent: ['myфф']), {
      'title': 'Выйти из saqlume?',
      'message': 'Пропадёт неотправленный текст: myфф.',
      'cancel': 'Отмена',
      'quit': 'Выйти',
    });
    expect(
      quitQuestion(
        lookupAppLocalizations(const Locale('en')),
        [],
        unsent: ['myфф'],
      )?['message'],
      'Unsent text will be lost: myфф.',
    );
  });

  test('two programs of one agent are two points', () {
    expect(
      busyPairs([
        (agent: 'format', programs: ['flutter', 'dart']),
        (agent: 'docs', programs: ['npm']),
      ]),
      [
        (agent: 'format', program: 'flutter'),
        (agent: 'format', program: 'dart'),
        (agent: 'docs', program: 'npm'),
      ],
    );
  });
}
