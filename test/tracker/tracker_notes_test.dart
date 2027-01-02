import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/app/formatting.dart' show formatDayAndTime;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_edits.dart';
import 'package:saqlume/tracker/tracker_offers.dart';
import 'package:saqlume/tracker/tracker_page.dart';
import 'package:saqlume/tracker/tracker_questions.dart';

/// Every note the helper writes into a feed, said by the window (task 361).
///
/// `protocol/fixtures/tracker-notes.json` holds a sample of each kind of
/// note, as `TrackerNoteTests` on the Swift side keeps it: a kind added there
/// and not here fails the first case below.
void main() {
  setUpAll(initializeDateFormatting);
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));
  final written = (jsonDecode(
    File('protocol/fixtures/tracker-notes.json').readAsStringSync(),
  ) as List<Object?>).cast<Map<String, Object?>>();
  // What Linux writes instead stands beside the sample as its own (task 421).
  final samples = [
    for (final sample in written) ...[
      sample,
      if (sample['text_linux'] case final String linux)
        {...sample, 'text': linux},
    ],
  ];

  String said(
    AppLocalizations words,
    String text, {
    String on = 'task',
    String? by,
  }) => by == 'owner'
      ? trackerNextRunOnceSaid(words, text, (at) => '17:00') ?? text
      : trackerNoted(
          words,
          text,
          epic: on == 'epic',
          release: on == 'release',
          stageName: (key) => key == 'review'
              ? identical(words, ru)
                    ? 'Ревью'
                    : 'Review'
              : null,
        );

  // Names the window says in either language, a file's name, an exit code as
  // it came, and the system's own word quoted (task 421).
  final names = RegExp(
    r'saqlume|9\.(?:png|html|md)|macOS|Mac|Codex|Claude Code|helper|\((?:exit|signal) \d+\)'
    r'|«Operation not permitted»'
    // The key of a field, as the project's type file names it (task 425).
    r'|«(?:day|channels)»'
    r'|: (?:exit|signal) \d+$',
  );
  final latin = RegExp(r'[A-Za-z]{2,}');

  test('every note of the helper is said in Russian in a Russian window', () {
    expect(samples, isNotEmpty);
    final missed = <String>[];
    for (final sample in samples) {
      final kind = sample['note']! as String;
      final text = sample['text']! as String;
      // A card of its own, not a line.
      if (trackerOfferOf(text) != null || trackerQuestionOf(text) != null) {
        continue;
      }
      final inRussian = said(
        ru,
        text,
        on: sample['on']! as String,
        by: sample['by'] as String?,
      );
      // The project's own words, for nobody to translate.
      if (kind == 'workflowText') {
        expect(inRussian, text);
        continue;
      }
      if (latin.hasMatch(inRussian.replaceAll(names, '')) ||
          inRussian == text) {
        missed.add('$kind: $text -> $inRussian');
      }
    }
    expect(missed, isEmpty, reason: 'a note the Russian window does not know');
  });

  test('every note is said in plain English in an English window', () {
    final missed = <String>[];
    for (final sample in samples) {
      final text = sample['text']! as String;
      if (sample['note'] == 'workflowText' ||
          trackerOfferOf(text) != null ||
          trackerQuestionOf(text) != null) {
        continue;
      }
      // A run's note is plain English as the file has it.
      if (sample['note'] == 'run') continue;
      final shown = said(
        en,
        text,
        on: sample['on']! as String,
        by: sample['by'] as String?,
      );
      if (shown == text) missed.add('${sample['note']}: $text');
    }
    expect(missed, isEmpty, reason: 'a note shown as the file keeps it');
  });

  // Task 449: the helper's side names the part of each kind with no default,
  // and the window has to read the same out of the text.
  test('every note is of the part of the feed its sample says', () {
    final wrong = [
      for (final sample in samples)
        if (sample['by'] != 'owner')
          if (trackerNotePart(sample['text']! as String).name != sample['feed'])
            '${sample['feed']}: ${sample['text']}',
    ];
    expect(wrong, isEmpty, reason: 'folded or shown against its sample');
  });

  test('a note this build does not know stays on show', () {
    for (final text in [
      'Задачу закрыли: убери за собой.',
      'taken away by the wind and by Оля',
      'stage review sealed by Оля',
      'reviewed by Оля',
      '',
    ]) {
      expect(trackerNotePart(text), TrackerNotePart.shown, reason: text);
    }
  });

  test('closing, dropping and bringing back', () {
    for (final (text, on, russian, english) in [
      (
        'closed by the owner',
        'task',
        'владелец закрыл задачу',
        'the owner closed the task',
      ),
      (
        'closed by the owner',
        'epic',
        'владелец закрыл эпик',
        'the owner closed the epic',
      ),
      (
        'dropped by the owner',
        'task',
        'владелец снял задачу',
        'the owner dropped the task',
      ),
      (
        'reopened by the owner',
        'task',
        'владелец вернул задачу в открытые',
        'the owner reopened the task',
      ),
      (
        'reopened by the owner',
        'epic',
        'владелец вернул эпик в открытые',
        'the owner reopened the epic',
      ),
      (
        'closed with epic 5',
        'task',
        'задача закрыта вместе с эпиком #5',
        'the task closed with epic #5',
      ),
      (
        'closed by claude 1',
        'release',
        'сессия claude 1 закрыла выпуск',
        'session claude 1 closed the release',
      ),
      (
        'done by claude 1',
        'epic',
        'сессия claude 1 закрыла эпик',
        'session claude 1 closed the epic',
      ),
      (
        'led by claude 1',
        'release',
        'сессия claude 1 ведёт выпуск',
        'session claude 1 leads the release',
      ),
      ('created', 'epic', 'эпик заведён', 'epic created'),
      (
        'added by claude 1',
        'epic',
        'эпик завела сессия claude 1',
        'session claude 1 added the epic',
      ),
    ]) {
      expect(said(ru, text, on: on), russian);
      expect(said(en, text, on: on), english);
    }
  });

  test('moves between the epics', () {
    expect(
      said(ru, 'moved into epic 5 by claude 1'),
      'сессия claude 1 перенесла задачу в эпик #5',
    );
    expect(
      said(ru, 'moved out of epic 5 by claude 1'),
      'сессия claude 1 вынесла задачу из эпика #5',
    );
    expect(
      said(ru, 'moved from epic 5 into epic 6 by claude 1'),
      'сессия claude 1 перенесла задачу из эпика #5 в эпик #6',
    );
    expect(
      said(en, 'moved from epic 5 into epic 6 by claude 1'),
      'session claude 1 moved the task from epic #5 into epic #6',
    );
    expect(
      said(
        ru,
        'Moved from 7-pay to 5-shop/7-pay. Something already took the old '
        'name, so no link to the new folder was left there.',
      ),
      'папка переехала из 7-pay в 5-shop/7-pay. Прежнее имя уже занято, '
      'поэтому ссылки на новую папку там нет',
    );
  });

  test('releases', () {
    for (final (text, on, russian) in [
      ('next by saqlume', 'release', 'saqlume завёл следующий выпуск'),
      (
        'next taken off: #9 is next',
        'release',
        'это больше не следующий выпуск: следующий — #9',
      ),
      (
        'next taken off: started',
        'release',
        'это больше не следующий выпуск: он начат',
      ),
      ('release 9 by saqlume', 'task', 'saqlume включил задачу в выпуск #9'),
      ('release 9 by owner', 'task', 'владелец перенёс задачу в выпуск #9'),
      (
        'out of release 9 by owner',
        'task',
        'владелец вынул задачу из выпуска #9',
      ),
      ('title 1.2 by owner', 'release', 'владелец назвал выпуск «1.2»'),
      (
        'title 1.2 by claude 1',
        'release',
        'сессия claude 1 назвала выпуск «1.2»',
      ),
      (
        'at gate review by claude 1\ncomposition: #14, #15',
        'release',
        'сессия claude 1 ждёт тебя у ворот «Ревью». В выпуске: #14, #15',
      ),
      (
        'at gate review by claude 1\ncomposition:',
        'release',
        'сессия claude 1 ждёт тебя у ворот «Ревью». В выпуске нет задач',
      ),
      (
        'acceptance withdrawn: #14 moved',
        'release',
        'принятие выпуска отозвано: задачу #14 перенесли в него или '
            'из него',
      ),
      (
        'acceptance withdrawn: #14 reopened',
        'release',
        'принятие выпуска отозвано: задачу #14 вернули в открытые',
      ),
      (
        'handing stale: #14 dropped',
        'release',
        'выпуск надо сдать заново: задачу #14 сняли',
      ),
      (
        'handing stale: #14 forgotten',
        'release',
        'выпуск надо сдать заново: задачу #14 удалили из архива',
      ),
      // Deleted on its own or with its epic (task 443).
      (
        'handing stale: #14 deleted',
        'release',
        'выпуск надо сдать заново: задачу #14 удалили',
      ),
      (
        'acceptance withdrawn: #14 deleted',
        'release',
        'принятие выпуска отозвано: задачу #14 удалили',
      ),
    ]) {
      expect(said(ru, text, on: on), russian);
    }
    expect(
      said(en, 'acceptance withdrawn: #14 moved', on: 'release'),
      'the acceptance of the release is withdrawn: task #14 was moved into it '
      'or out of it',
    );
    expect(
      said(en, 'handing stale: #14 deleted', on: 'release'),
      'the release has to be handed over again: task #14 was deleted',
    );
  });

  test('the limits of a stage', () {
    for (final (text, russian) in [
      (
        'stage review time limit 4h reached',
        'время этапа «Ревью» вышло: предел 4 ч',
      ),
      (
        'stopped at the stage limit by owner',
        'владелец остановил задачу: время этапа вышло',
      ),
      ('stage review goes on by owner', 'владелец продолжил этап «Ревью»'),
      (
        'stage review half an hour more by owner',
        'владелец дал этапу «Ревью» ещё 30 минут',
      ),
      (
        'stage review 45 minutes more by owner',
        'владелец дал этапу «Ревью» ещё 45 минут',
      ),
      (
        'stage review one more round by owner',
        'владелец дал этапу «Ревью» ещё один круг',
      ),
      (
        'stage review limits anew by owner (was 3 of 3 rounds, 20m of 1h)',
        'владелец начал счёт этапа «Ревью» заново (было: круг 3 из 3, '
            '20 мин из 1 ч)',
      ),
      (
        'stage review limits anew by owner',
        'владелец начал счёт этапа «Ревью» заново',
      ),
      (
        "stage review one more round by claude 1 on the owner's word "
            '(was 3 of 3 rounds): продолжай',
        'сессия claude 1 взяла ещё один круг этапа «Ревью» по словам '
            'владельца: «продолжай» (было: круг 3 из 3)',
      ),
      (
        "stage review goes on by claude 1 on the owner's word: продолжай",
        'сессия claude 1 продолжила этап «Ревью» по словам владельца: '
            '«продолжай»',
      ),
      // As files from before task 288 have it: no code writes it now.
      (
        "stage review counted anew by claude 1 on the owner's word: продолжай",
        'сессия claude 1 начала счёт этапа «Ревью» заново по словам '
            'владельца: «продолжай»',
      ),
      (
        'stage review ended past its time',
        'этап «Ревью» закончился позже своего предела времени',
      ),
      (
        'ready for review by claude 1: stage review reached its limit of '
            '3 rounds',
        'сессия claude 1 ждёт тебя: круги этапа «Ревью» кончились, предел 3',
      ),
      (
        'ready for review by claude 1: нужен ответ: да или нет\nвторая',
        'сессия claude 1 зовёт тебя: нужен ответ: да или нет\nвторая',
      ),
      (
        'ready for review by claude 1',
        'сессия claude 1 сдала задачу на проверку',
      ),
    ]) {
      expect(said(ru, text), russian);
    }
    expect(
      said(
        en,
        "stage review one more round by claude 1 on the owner's word "
        '(was 3 of 3 rounds): go on',
      ),
      'session claude 1 took one more round of stage “Review” on the '
      'owner\'s words: “go on” (before: round 3 of 3)',
    );
  });

  test('the end of a periodic task\'s run', () {
    for (final (text, russian) in [
      ('run 84-3 found: 2 письма', 'запуск 84-3 нашёл: 2 письма'),
      // A run's id after its routine's key since task 426.
      ('run mail-3 found: 2 письма', 'запуск mail-3 нашёл: 2 письма'),
      (
        'run whats-new-12 stopped: всё пришло',
        'запуск whats-new-12 закончил задачу, её условие выполнено: всё пришло',
      ),
      (
        'run 84-3 stopped: всё пришло',
        'запуск 84-3 закончил задачу, её условие выполнено: всё пришло',
      ),
      (
        'run 84-3 failed: timeout',
        'запуск 84-3 не удался: вышел предел времени',
      ),
      (
        'run 84-3 failed: 2 письма (session gone)',
        'запуск 84-3 не удался: 2 письма (сессия пропала)',
      ),
      (
        'run 84-3 failed: 2 письма (login failed)',
        'запуск 84-3 не удался: 2 письма (сессия не вошла в аккаунт; '
            'проверь вход в настройках сценария)',
      ),
      // A report that ends in brackets of its own.
      (
        'run 84-3 found: 2 письма (timeout)',
        'запуск 84-3 нашёл: 2 письма (timeout)',
      ),
      ('run 84-3 found:', 'запуск 84-3 нашёл: отчёта нет'),
      (
        'run 84-3 failed: folder not trusted',
        'запуск 84-3 не удался: Claude Code ещё не доверяет папке проекта; '
            'запусти в ней сессию из окна один раз',
      ),
      (
        'run 84-3 failed: строка\nвторая (timeout)\n'
            'macOS refused the command something: a command of the helper has '
            'no local network and no protected folders\n'
            'the next run the command asked for had passed; the rule counts '
            'from the end\n'
            "the Codex turn is not stopped: stop it in its thread's console",
        'запуск 84-3 не удался: строка\nвторая (вышел предел времени)\n'
            'macOS не пустила команду: у команд helper нет доступа к '
            'локальной сети и защищённым папкам\n'
            'время следующего запуска, о котором просила команда, уже прошло: '
            'срок посчитан по правилу\n'
            'ход Codex не остановлен: останови его в консоли его беседы',
      ),
      // On Linux the system's word, not macOS's (task 421).
      (
        'the system refused the command something: «Operation not permitted» '
            'is in its output',
        'система не пустила команду: в её выводе «Operation not permitted»',
      ),
      // A run of a routine of one run that asked to run again (the review
      // of task 393).
      (
        'run 84-3 found: PR открыт\n'
            'the run asked to run again at 2026-12-20T18:00:00Z: ждёт ревью',
        'запуск 84-3 нашёл: PR открыт\n'
            'запуск просил повтор ${formatDayAndTime(ru, DateTime.utc(2026, 12, 20, 18))}: '
            'ждёт ревью; разовый сценарий сам его не назначает — нужен «Новый '
            'срок»',
      ),
      (
        'the run asked to run again at 2026-12-20T18:00:00Z',
        'запуск просил повтор ${formatDayAndTime(ru, DateTime.utc(2026, 12, 20, 18))}; '
            'разовый сценарий сам его не назначает — нужен «Новый срок»',
      ),
    ]) {
      expect(said(ru, text, on: 'periodic'), russian);
    }
    expect(
      said(en, 'run 84-3 failed: timeout', on: 'periodic'),
      'run 84-3 failed: the time limit ran out',
    );
  });

  test('a cycle\'s text and a known phrase inside a sentence stay', () {
    for (final text in [
      'Задачу закрыли: убери за собой.',
      'it was closed by the owner',
      'closed by the owner, said claude',
      'moved into epic five by claude 1',
      'stage review time limit soon reached',
      'run away found: nothing',
    ]) {
      expect(said(ru, text), text);
    }
  });

  // The review of task 425, finding 9: a field's key may start with a digit,
  // as a stage's may.
  test('a field whose key starts with a digit', () {
    expect(
      said(ru, 'field 3d set by Оля: 2026-12-24'),
      'сессия Оля записала в поле «3d» 2026-12-24',
    );
    expect(
      said(ru, 'field 3d removed by Оля'),
      'сессия Оля очистила поле «3d»',
    );
  });

  // The review of task 361, findings 2 and 6: the part of a name after its
  // own «: » read as a reason, and hid the owner's words.
  test('a colon in a session\'s name is no reason', () {
    final feed = [
      for (final sample in samples)
        if ((sample['text']! as String).contains('чат'))
          said(ru, sample['text']! as String),
    ];
    expect(feed, [
      'сессия Оля - чат сдала задачу на проверку',
      'сессия Оля - чат зовёт тебя: нужен ответ',
      'сессия Оля - чат пропустила этап «Ревью»: правка: мелкая',
      'сессия Оля - чат пропустила этап «Ревью» по словам владельца: '
          '«продолжай: так и надо»',
      'сессия Оля - чат отложила задачу: ждёт #4: рано',
      'сессия Оля - чат сняла ожидание: #4: не нужна',
    ]);
  });

  test('the cards of the feed are read from what the helper writes', () {
    String sample(String kind) =>
        samples.firstWhere((sample) => sample['note'] == kind)['text']!
            as String;
    expect(trackerOfferOf(sample('offer'))?.title, 'Мигает');
    expect(trackerQuestionOf(sample('question'))?.title, 'Какой цвет?');
    expect(trackerRoutineEditOf(sample('edit'))?.number, 2);
  });
}
