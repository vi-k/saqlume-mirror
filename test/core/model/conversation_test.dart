import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';

import '../../support/snapshot_fixtures.dart';

/// The session's own conversation: «сделать свою собственную историю
/// переписки … ответы и промпты друг за другом. по умолчанию только
/// в памяти, но можно включить сохранение» (the owner, 2026-11-12), and
/// «на время отладки история по умолчанию сохраняется».
void main() {
  test('the row names its conversation and how long it is', () {
    final row = AgentSession.fromJson({
      ...agentSessionJson(),
      'conversation': {'key': 'claude:abc', 'length': 3},
    });

    expect(
      row.conversation,
      const ConversationMark(key: 'claude:abc', length: 3),
    );
    expect(AgentSession.fromJson(agentSessionJson()).conversation, isNull);
    expect(
      AgentSession.fromJson({
        ...agentSessionJson(),
        'conversation': {'key': 'claude:abc'},
      }).conversation,
      isNull,
      reason: 'a mark without its length is none',
    );
    // A conversation kept at the helper's most: as long after one more
    // entry, the window reads it again by how many went past it.
    final full = AgentSession.fromJson({
      ...agentSessionJson(),
      'conversation': {'key': 'claude:abc', 'length': 1000, 'dropped': 4},
    }).conversation;
    expect(
      full,
      const ConversationMark(key: 'claude:abc', length: 1000, dropped: 4),
    );
    expect(
      full,
      isNot(
        const ConversationMark(key: 'claude:abc', length: 1000, dropped: 3),
      ),
    );
  });

  test('an entry is a prompt or an answer, its words and its moment', () {
    final entries = conversationEntriesFromJson({
      'key': 'claude:abc',
      'entries': [
        {'kind': 'prompt', 'text': 'почини', 'at': '2026-11-12T10:00:00Z'},
        {'kind': 'answer', 'text': 'Починил.', 'at': '2026-11-12T10:01:00Z'},
        {
          'kind': 'thought',
          'text': 'later build',
          'at': '2026-11-12T10:02:00Z',
        },
        {'kind': 'prompt', 'at': '2026-11-12T10:03:00Z'},
      ],
    });

    expect(entries, [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'почини',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'Починил.',
        at: DateTime.utc(2026, 11, 12, 10, 1),
      ),
    ]);
  });

  // Task 344: the helper keeps who cut the turn, the window says it.
  test('a turn Claude Code cut is read with who cut it', () {
    final entries = conversationEntriesFromJson({
      'key': 'claude:abc',
      'entries': [
        {'kind': 'prompt', 'text': 'почини', 'at': '2026-11-12T10:00:00Z'},
        {
          'kind': 'cut',
          'text': 'interrupt.permission_denied',
          'at': '2026-11-12T10:01:00Z',
        },
      ],
    });

    expect(entries.map((entry) => (entry.kind.name, entry.text)), [
      ('prompt', 'почини'),
      ('cut', 'interrupt.permission_denied'),
    ]);
  });

  test('the settings keep no switch of the conversations on disk', () {
    // «Беседу хранить всегда на диске» (the owner's task 296): the helper
    // keeps them so always, and a key an older window wrote is not read.
    final read = Settings.fromJson(const {
      'sleep_mode': 'off',
      'keep_conversations': true,
    });
    expect(read.toJson().containsKey('keep_conversations'), isFalse);
    expect(read, Settings.fromJson(const {'sleep_mode': 'off'}));
  });

  // «последний всегда белый. если перед ним ответ больше его по длине, то
  // тоже белый» (the owner on the trial of task 340, 2026-12-14): of each
  // turn's texts the answer and the one right before it when longer are
  // shown as answers, the rest quiet; a text before the answer that says
  // the same is shown once; a turn at work has its texts all quiet.
  test("a turn's last text is white, the one before it too when longer", () {
    DateTime at(int second) => DateTime.utc(2026, 12, 14, 18, 0, second);
    ConversationEntry entry(ConversationEntryKind kind, String text, int s) =>
        ConversationEntry(kind: kind, text: text, at: at(s));
    const long = 'Сделал оба варианта и сравнил: второй вдвое быстрее.';
    final read = [
      entry(ConversationEntryKind.prompt, 'сравни', 0),
      entry(ConversationEntryKind.aside, 'Читаю код.', 1),
      entry(ConversationEntryKind.aside, long, 2),
      entry(ConversationEntryKind.now, 'жду', 3),
      entry(ConversationEntryKind.answer, 'Жду решения.', 4),
      entry(ConversationEntryKind.suggestions, 'да', 4),
      entry(ConversationEntryKind.prompt, 'дальше', 5),
      // A day's book: longer, it was written as an answer.
      entry(ConversationEntryKind.interim, long, 6),
      entry(ConversationEntryKind.aside, 'Правлю.', 7),
      entry(ConversationEntryKind.answer, 'Поправил первый файл.', 8),
      entry(ConversationEntryKind.prompt, 'итог?', 9),
      entry(ConversationEntryKind.aside, long, 10),
      entry(ConversationEntryKind.answer, long, 11),
      entry(ConversationEntryKind.prompt, 'ещё', 12),
      entry(ConversationEntryKind.aside, long, 13),
      entry(ConversationEntryKind.question, 'Как?', 14),
      entry(ConversationEntryKind.answer, 'Ок.', 15),
      entry(ConversationEntryKind.prompt, 'и ещё', 16),
      entry(ConversationEntryKind.aside, long, 17),
    ];
    final shown = turnTextsInPlace(read);
    expect(
      [for (final each in shown) (each.kind, each.at.second)],
      [
        (ConversationEntryKind.prompt, 0),
        (ConversationEntryKind.aside, 1),
        (ConversationEntryKind.interim, 2),
        (ConversationEntryKind.now, 3),
        (ConversationEntryKind.answer, 4),
        (ConversationEntryKind.suggestions, 4),
        (ConversationEntryKind.prompt, 5),
        (ConversationEntryKind.aside, 6),
        (ConversationEntryKind.aside, 7),
        (ConversationEntryKind.answer, 8),
        (ConversationEntryKind.prompt, 9),
        (ConversationEntryKind.answer, 11),
        (ConversationEntryKind.prompt, 12),
        (ConversationEntryKind.aside, 13),
        (ConversationEntryKind.question, 14),
        (ConversationEntryKind.answer, 15),
        (ConversationEntryKind.prompt, 16),
        (ConversationEntryKind.aside, 17),
      ],
    );
    expect(shown[2].text, long);
    expect(ConversationShow.answers.indexIn(shown.sublist(0, 6)), 2);
    final plain = [read[0], read[1], read[4]];
    expect(identical(turnTextsInPlace(plain), plain), isTrue);
  });

  // What codex sends the owner while its turn goes on (task 400): shown as
  // an answer is, and no end of a turn: the texts round it stay quiet, the
  // answers of the summary do not start at it, and the owner's prompts are
  // shown without it.
  test('a message sent mid-turn looks as an answer and ends no turn', () {
    ConversationEntry entry(ConversationEntryKind kind, String text, int s) =>
        ConversationEntry(
          kind: kind,
          text: text,
          at: DateTime.utc(2026, 12, 17, 10, 0, s),
        );
    const long = 'Проверил обе сборки, теперь сравниваю их размеры.';
    const asked = 'Какой вид взять?\n- Короткий\n- Полный';
    expect(
      conversationEntriesFromJson(const {
        'entries': [
          {'kind': 'message', 'text': asked, 'at': '2026-12-17T10:00:02Z'},
        ],
      }),
      [entry(ConversationEntryKind.message, asked, 2)],
    );
    final read = [
      entry(ConversationEntryKind.prompt, 'собери', 0),
      entry(ConversationEntryKind.aside, long, 1),
      entry(ConversationEntryKind.message, asked, 2),
      entry(ConversationEntryKind.answer, 'Готово.', 3),
    ];
    expect(turnTextsInPlace(read), read);
    expect(ConversationShow.answers.indexIn(read), 3);
    expect(HistoryFilter.all.shows(ConversationEntryKind.message), isTrue);
    expect(HistoryFilter.prompts.shows(ConversationEntryKind.message), isFalse);
    expect(HistoryFilter.tasks.shows(ConversationEntryKind.message), isFalse);

    ({String text, List<MdFrame> frames}) page(ConversationEntryKind kind) =>
        conversationPage([entry(kind, asked, 2)], time: (at) => '${at.second}');
    final message = page(ConversationEntryKind.message);
    final answer = page(ConversationEntryKind.answer);
    expect(message.text, answer.text);
    expect(message.frames, answer.frames);
  });

  test("a packet of the owner's comments on what the session changed is one "
      'line, known by its first line alone', () {
    const line =
        'Saqlume: the owner sent 3 comments on your changes k3f9x2ab, '
        'packet 2. Answer each with answer_comments.';
    ConversationEntry of(String text, [ConversationEntryKind? kind]) =>
        ConversationEntry(
          kind: kind ?? ConversationEntryKind.prompt,
          text: text,
          at: DateTime.utc(2026, 12, 24, 18, 7),
        );
    final packet = of('$line\n\n1. a.dart, line 2\nWhy two?');
    expect(packet.commentsPacket, (count: 3, record: 'k3f9x2ab', number: 2));
    expect(
      of(
        'Saqlume: the owner sent 1 comment on your changes k3, packet 1. '
        'Answer it with answer_comments.',
      ).commentsPacket,
      (count: 1, record: 'k3', number: 1),
    );
    expect(of('look: $line').commentsPacket, isNull);
    expect(of(line, ConversationEntryKind.answer).commentsPacket, isNull);
    final page = conversationPage(
      [packet, of('and this')],
      time: (_) => '',
      packet: (count) => '$count comments',
    );
    expect(page.text, contains('3 comments'));
    expect(page.text, isNot(contains('Why two?')));
    expect(page.text, contains('and this'));
  });

  // «время у серых ставь» (the owner on the trial of task 340): a quiet
  // text has its time, as an answer has.
  test('a quiet text of a turn has its time', () {
    final page = conversationPage([
      ConversationEntry(
        kind: ConversationEntryKind.aside,
        text: 'Читаю код.',
        at: DateTime.utc(2026, 12, 14, 18, 7),
      ),
    ], time: (at) => '${at.minute}');
    expect(page.frames.single.aside, '7');
    expect(page.frames.single.mark, '⏺');
  });

  /// One page of markdown, each entry in a frame of its own: the owner's
  /// words behind Claude Code's pointer on no ground, his lines
  /// as he wrote them; the answer behind its dot, a fence it left open
  /// closed; the task and «Сейчас» in yellow, the task under «Задача:» in
  /// bold; the time on the right of each. The owner's word of 2026-11-12.
  test('the page is the entries one after another, each in its frame', () {
    DateTime at(int minute) => DateTime.utc(2026, 11, 12, 10, minute);
    final page = conversationPage([
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'почини\nпанель',
        at: at(0),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'Починил:\n\n```\nкод\nещё',
        at: at(1),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.task,
        text: 'Чиню панель',
        at: at(2),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.now,
        text: 'читаю тесты',
        at: at(3),
      ),
    ], time: (at) => '${at.minute}');

    expect(
      page.text,
      'почини  \nпанель\n\n'
      'Починил:\n\n```\nкод\nещё\n```\n\n'
      'Чиню панель\n\n'
      'читаю тесты',
    );
    expect(page.frames, [
      // On the summary's ground: «промптам добавь фон как у сводки» (the
      // owner, 2026-11-29).
      const MdFrame(
        start: 0,
        mark: '❯',
        ink: MdInk.said,
        ground: MdGround.said,
        aside: '0',
      ),
      MdFrame(start: page.text.indexOf('Починил'), mark: '⏺', aside: '1'),
      // The owner's word of 2026-11-12: the first pair of marks, «без
      // слова "Задача"»; on «История 2»'s bands and in its colours, not
      // bold: «убери жирный. добавь цвета фона. сделай цвета как в Истории
      // 2» (2026-11-23).
      MdFrame(
        start: page.text.indexOf('Чиню'),
        mark: '◆',
        ink: MdInk.accent,
        aside: '2',
      ),
      MdFrame(
        start: page.text.indexOf('читаю'),
        mark: '◇',
        // In its own colour: «не пойму, почему Задача и Сейчас одного
        // цвета» (the owner, 2026-11-27).
        ink: MdInk.accent | MdInk.step,
        aside: '3',
        // Right under its task: «строки "Сейчас" прижми друг к другу
        // и своей Задаче» (the owner, 2026-11-16).
        close: true,
      ),
    ]);
  });

  /// «в истории и сводке в строке после пикера сделай вопрос со стрелкой
  /// другим цветом» (the owner, 2026-11-13).
  test('a picker answer keeps its questions inked, without their marks', () {
    final page = conversationPage([
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'Спрошу.',
        at: DateTime.utc(2026, 11, 13, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: '\u001CЦвет →\u001D Серый; \u001CВес →\u001D Обычный',
        at: DateTime.utc(2026, 11, 13, 10, 1),
      ),
    ], time: (at) => '${at.minute}');

    // A line a question: «в обычной истории данные пикера как и в Истории 2
    // - несколько строк» (the owner, 2026-11-23).
    // «краткий вопрос: ответ» (the owner's task 209, 2026-12-08).
    expect(page.text, 'Спрошу.\n\nЦвет: Серый  \nВес: Обычный');
    final start = page.text.indexOf('Цвет');
    final frame = page.frames.last;
    expect(frame.spans, [
      (start: start, end: start + 'Цвет:'.length, ink: MdInk.question),
      (
        start: page.text.indexOf('Вес'),
        end: page.text.indexOf('Вес') + 'Вес:'.length,
        ink: MdInk.question,
      ),
    ]);

    // Laid out, the question's units wear the ink and the answer's do not.
    final layout = MdLayout(
      MdDoc.parse(page.text, frames: page.frames),
      look: MdLook.text,
      columns: 80,
    );
    final lines = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
    int inkOf(String word) {
      final line = lines.firstWhere((line) => line.text.contains(word));
      return line.inks[line.text.indexOf(word)];
    }

    expect(
      lines.indexWhere((line) => line.text.contains('Вес')),
      greaterThan(lines.indexWhere((line) => line.text.contains('Цвет'))),
    );
    expect(inkOf('Цвет') & MdInk.question, MdInk.question);
    expect(inkOf(':') & MdInk.question, MdInk.question);
    expect(inkOf('Серый') & MdInk.question, 0);
    expect(inkOf('Обычный') & MdInk.question, 0);
  });

  // «сейчас в беседе мы показываем только ответы. нужен вопрос» (the
  // owner's task 75, 2026-12-03), and on its trial «нужно вопросы
  // перенести и в фильтр промптов. без вопросов ответы непонятны».
  test('a picker\'s question is shown with the prompts, not the tasks', () {
    const asked = '**Имя**\nКак назвать блок?\n- Копия';
    final entries = conversationEntriesFromJson({
      'key': 'claude:abc',
      'entries': [
        {'kind': 'question', 'text': asked, 'at': '2026-12-03T10:00:00Z'},
      ],
    });
    expect(entries, [
      ConversationEntry(
        kind: ConversationEntryKind.question,
        text: asked,
        at: DateTime.utc(2026, 12, 3, 10),
      ),
    ]);
    expect(
      [
        for (final filter in HistoryFilter.values)
          filter.shows(ConversationEntryKind.question),
      ],
      [true, false, true],
    );
  });

  // The question of permission the session waits on is the window's own
  // entry, from the row (the owner's task 195): shown with the prompts,
  // not with the tasks, and never read from the helper's book.
  test('a question of permission is the window\'s, shown with the prompts', () {
    for (final kind in [
      ConversationEntryKind.permission,
      ConversationEntryKind.permissionAnswers,
    ]) {
      expect(
        [for (final filter in HistoryFilter.values) filter.shows(kind)],
        [true, false, true],
      );
    }
    expect(
      conversationEntriesFromJson({
        'key': 'claude:abc',
        'entries': [
          {'kind': 'permission', 'text': 'Bash', 'at': '2026-12-09T10:00:00Z'},
          {
            'kind': 'permissionAnswers',
            'text': 'Да',
            'at': '2026-12-09T10:00:00Z',
          },
          {'kind': 'answer', 'text': 'ok', 'at': '2026-12-09T10:00:01Z'},
        ],
      }).map((entry) => entry.kind),
      [ConversationEntryKind.answer],
    );
  });

  // «а если написать ответы на своих местах? т.е. сразу после вопроса.
  // соответственно, без "Следующее →"» (the owner's task 75, 2026-12-03).
  group('a picker\'s answers in place', () {
    final at = DateTime.utc(2026, 12, 3, 13, 33);
    ConversationEntry asked(String text) => ConversationEntry(
      kind: ConversationEntryKind.question,
      text: text,
      at: at,
    );
    ConversationEntry said(String text) => ConversationEntry(
      kind: ConversationEntryKind.prompt,
      text: text,
      at: at,
    );
    final before = ConversationEntry(
      kind: ConversationEntryKind.prompt,
      text: 'покажи пикер',
      at: DateTime.utc(2026, 12, 3, 13, 32),
    );
    final question = asked(
      '**Следующее**\nКакой пункт взять?\n- Пикер — в беседе\n- Решу позже'
      '\n\nКакие журналы удалить?\n- Первый\n- Второй',
    );

    test('each answer stands under its question, without its name', () {
      final placed = pickerAnswersInPlace([
        before,
        question,
        said(
          '\u001CСледующее →\u001D Решу позже; '
          '\u001CКакие журналы удалить? →\u001D Первый, Второй',
        ),
      ]);
      expect(placed, [
        before,
        asked(
          '**Следующее**\nКакой пункт взять?\n- Пикер — в беседе\n'
          '- Решу позже',
        ),
        said('Решу позже'),
        asked('Какие журналы удалить?\n- Первый\n- Второй'),
        said('Первый, Второй'),
      ]);

      // A question the owner left with no answer has the window's word
      // in its answer's place.
      expect(
        pickerAnswersInPlace([question, said('\u001CСледующее →\u001D Да')]),
        [
          asked(
            '**Следующее**\nКакой пункт взять?\n- Пикер — в беседе\n'
            '- Решу позже',
          ),
          said('Да'),
          asked('Какие журналы удалить?\n- Первый\n- Второй'),
          ConversationEntry(
            kind: ConversationEntryKind.unanswered,
            text: '',
            at: at,
          ),
        ],
      );

      // Nothing to place: the very list.
      final plain = [before, said('дальше')];
      expect(identical(pickerAnswersInPlace(plain), plain), isTrue);
    });

    // As Claude Code's record of 2026-12-10 has the trial of task 209:
    // «Your questions have been answered: "Проба #209, вопрос 1: на этот
    // ответьте — какой вариант выбираете?"="Первый".», and «The user did
    // not answer the questions.», `answers` empty, the helper's book
    // keeping the questions then with no prompt after them. «сейчас в
    // ленте во втором вопросе непонятно, что я не ответил. ответа нет, но
    // это не сразу видно. нужно что-то явно написать» (the owner,
    // 2026-12-10).
    group('a question sent with no answer', () {
      final sent = DateTime.utc(2026, 12, 10, 13, 20);
      // The questions as `HookSanitizer.pickerQuestions` writes those of
      // the record.
      final probe = ConversationEntry(
        kind: ConversationEntryKind.question,
        text:
            '**Вопрос 1**\n'
            'Проба #209, вопрос 1: на этот ответьте — какой вариант '
            'выбираете?\n'
            '- Первый — Пробный вариант А\n'
            '- Второй — Пробный вариант Б\n\n'
            '**Вопрос 2**\n'
            'Проба #209, вопрос 2: этот оставьте без ответа и нажмите '
            '«Отправить».\n'
            '- Красный — Пробный вариант\n'
            '- Синий — Пробный вариант',
        at: sent,
      );
      ConversationEntry entry(ConversationEntryKind kind, String text) =>
          ConversationEntry(kind: kind, text: text, at: sent);
      final first = entry(
        ConversationEntryKind.question,
        '**Вопрос 1**\n'
        'Проба #209, вопрос 1: на этот ответьте — какой вариант выбираете?\n'
        '- Первый — Пробный вариант А\n'
        '- Второй — Пробный вариант Б',
      );
      final second = entry(
        ConversationEntryKind.question,
        '**Вопрос 2**\n'
        'Проба #209, вопрос 2: этот оставьте без ответа и нажмите '
        '«Отправить».\n'
        '- Красный — Пробный вариант\n'
        '- Синий — Пробный вариант',
      );
      final none = entry(ConversationEntryKind.unanswered, '');
      final agent = ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'Ответа нет.',
        at: DateTime.utc(2026, 12, 10, 13, 21),
      );

      test('answered in part, the one left has the word under it', () {
        expect(
          pickerAnswersInPlace([
            probe,
            entry(
              ConversationEntryKind.prompt,
              '\u001CВопрос 1 →\u001D Первый',
            ),
            agent,
          ]),
          [
            first,
            entry(ConversationEntryKind.prompt, 'Первый'),
            second,
            none,
            agent,
          ],
        );
      });

      test('sent with none answered, each question has it', () {
        expect(pickerAnswersInPlace([probe, agent]), [
          first,
          none,
          second,
          none,
          agent,
        ]);
        // Sent just now, the agent not yet on.
        expect(pickerAnswersInPlace([probe]), [first, none, second, none]);
      });

      test('answered whole, none has it', () {
        expect(
          pickerAnswersInPlace([
            probe,
            entry(
              ConversationEntryKind.prompt,
              '\u001CВопрос 1 →\u001D Первый; \u001CВопрос 2 →\u001D Синий',
            ),
          ]).map((each) => each.kind),
          isNot(contains(ConversationEntryKind.unanswered)),
        );
      });

      test('the page writes the word behind the answer\'s sign, quiet and '
          'in italics, under its question with no time', () {
        final page = conversationPage(
          pickerAnswersInPlace([
            probe,
            entry(
              ConversationEntryKind.prompt,
              '\u001CВопрос 1 →\u001D Первый',
            ),
          ]),
          time: (at) => '${at.minute}',
          unanswered: 'нет ответа',
        );
        expect(page.frames.map((frame) => frame.mark), ['?', '❯', '?', '❯']);
        expect(page.frames.map((frame) => frame.aside), [
          '20',
          null,
          null,
          null,
        ]);
        expect(page.frames.map((frame) => frame.close), [
          false,
          true,
          false,
          true,
        ]);
        final answered = page.frames[1];
        expect((answered.ink, answered.ground), (MdInk.said, MdGround.said));
        final unanswered = page.frames[3];
        expect(
          (unanswered.ink, unanswered.ground),
          (MdInk.said | MdInk.quiet, MdGround.said),
        );
        final words = page.text.indexOf('нет ответа');
        expect(words, unanswered.start);
        expect(unanswered.spans, [
          (start: words, end: words + 'нет ответа'.length, ink: MdInk.italic),
        ]);

        final layout = MdLayout(
          MdDoc.parse(page.text, frames: page.frames),
          look: MdLook.text,
          columns: 40,
        );
        final lines = [
          for (var i = 0; i < layout.lineCount; i++)
            layout.line(i).text.trimRight(),
        ];
        // Right under the second question's last way, as the first's
        // answer stands under its own.
        expect(lines.where((line) => line.startsWith('❯')), [
          '❯ Первый',
          '❯ нет ответа',
        ]);
        expect(lines.sublist(lines.length - 2), [
          '  - Синий — Пробный вариант',
          '❯ нет ответа',
        ]);
      });

      test('it is the window\'s, shown with the prompts, not the tasks', () {
        expect(
          [
            for (final filter in HistoryFilter.values)
              filter.shows(ConversationEntryKind.unanswered),
          ],
          [true, false, true],
        );
        expect(
          conversationEntriesFromJson({
            'key': 'claude:abc',
            'entries': [
              {'kind': 'unanswered', 'text': '', 'at': '2026-12-10T13:20:00Z'},
            ],
          }),
          isEmpty,
        );
      });
    });

    test('an answer finding no question of its own, or cut, leaves the pair '
        'as it was', () {
      for (final answer in [
        '\u001CДругое →\u001D Да',
        '…ющее →\u001D Решу позже',
        '\u001CСледующее →\u001D Да; \u001CКакие журн',
        '\u001CСледующее →\u001D Да; \u001CСледующее →\u001D Нет',
      ]) {
        final pair = [question, said(answer)];
        expect(pickerAnswersInPlace(pair), same(pair), reason: answer);
      }
      // Cut in an answer: the questions after it lost theirs.
      final cut = [question, said('\u001CСледующее →\u001D Решу поз…')];
      expect(pickerAnswersInPlace(cut), same(cut));
      // Two questions of one name and one answer: whose it is, nobody
      // knows.
      final twins = asked('**Имя**\nКак?\n- А\n\n**Имя**\nГде?\n- Б');
      final one = [twins, said('\u001CИмя →\u001D Б')];
      expect(pickerAnswersInPlace(one), same(one));
      expect(
        pickerAnswersInPlace([
          twins,
          said('\u001CИмя →\u001D А; \u001CИмя →\u001D Б'),
        ]),
        [
          asked('**Имя**\nКак?\n- А'),
          said('А'),
          asked('**Имя**\nГде?\n- Б'),
          said('Б'),
        ],
      );
    });
  });

  test('a picker\'s answers stand under their questions as the owner\'s '
      'words, the ways a list, the time once', () {
    final picked = DateTime.utc(2026, 12, 3, 10, 1);
    final page = conversationPage(
      pickerAnswersInPlace([
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: 'назови блок',
          at: DateTime.utc(2026, 12, 3, 10),
        ),
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text:
              '**Имя блока**\nКак назвать блок?\n'
              '- Worktree — как у git, слово из его команд\n'
              '- Копия\n\n'
              'Какие цвета у копий?\n- Серый',
          at: picked,
        ),
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text:
              '\u001CИмя блока →\u001D Копия; '
              '\u001CКакие цвета у копий? →\u001D !Серый',
          at: picked,
        ),
        // The owner's own words after it, with no answer between, as on
        // the Prompts: not under the picker's answer, «обычные промпты
        // к ответам не приклеивай» (the owner, 2026-12-03).
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: 'дальше',
          at: DateTime.utc(2026, 12, 3, 10, 2),
        ),
      ]),
      time: (at) => '${at.minute}',
    );

    // An answer with a `!` before it is no command run.
    expect(page.frames.map((frame) => frame.mark), [
      '❯',
      '?',
      '❯',
      '?',
      '❯',
      '❯',
    ]);
    expect(page.frames.map((frame) => frame.aside), [
      '0',
      '1',
      null,
      null,
      null,
      '2',
    ]);
    expect(page.frames.map((frame) => frame.close), [
      false,
      false,
      true,
      false,
      true,
      false,
    ]);
    final asked = page.frames[1];
    expect((asked.ink, asked.ground), (0, MdGround.none));
    final answer = page.frames[2];
    expect((answer.ink, answer.ground), (MdInk.said, MdGround.said));

    List<String> lines(({String text, List<MdFrame> frames}) page) {
      final layout = MdLayout(
        MdDoc.parse(page.text, frames: page.frames),
        look: MdLook.text,
        columns: 32,
      );
      return [
        for (var i = 0; i < layout.lineCount; i++)
          layout.line(i).text.trimRight(),
      ];
    }

    final all = lines(page);
    expect(all.sublist(all.indexWhere((line) => line.startsWith('?'))), [
      '? Имя блока                    1',
      '  Как назвать блок?',
      '  - Worktree — как у git, слово',
      '    из его команд',
      '  - Копия',
      '❯ Копия',
      '',
      '? Какие цвета у копий?',
      '  - Серый',
      '❯ !Серый',
      '',
      '❯ дальше                       2',
    ]);

    // An answer kept with no question, from before the questions were
    // kept, stands apart from the owner's prompts around it too.
    ConversationEntry prompt(String text) => ConversationEntry(
      kind: ConversationEntryKind.prompt,
      text: text,
      at: picked,
    );
    final kept = conversationPage(
      pickerAnswersInPlace([
        prompt('раз'),
        prompt('\u001CИмя блока →\u001D Копия'),
        prompt('два'),
        prompt('три'),
      ]),
      time: (at) => '${at.minute}',
    );
    expect(kept.frames.map((frame) => frame.close), [
      false,
      false,
      false,
      true,
    ]);

    // An answer cut by the helper stays marked under its question, the
    // prompt after it apart.
    final cut = conversationPage(
      pickerAnswersInPlace([
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text: 'Первый?\n- Да\n\nВторой?\n- Нет',
          at: picked,
        ),
        prompt('\u001CПервый? →\u001D Д…'),
        prompt('дальше'),
      ]),
      time: (at) => '${at.minute}',
    );
    expect(cut.frames.map((frame) => frame.mark), ['?', '❯', '❯']);
    expect(cut.frames.map((frame) => frame.close), [false, true, false]);

    // A question left with no answer, the word in its answer's place,
    // gives the time to none after it.
    final unanswered = conversationPage(
      pickerAnswersInPlace([
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text: 'Первый?\n- Да\n\nВторой?\n- Нет',
          at: picked,
        ),
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: '\u001CВторой? →\u001D Нет',
          at: picked,
        ),
      ]),
      time: (at) => '${at.minute}',
    );
    expect(unanswered.frames.map((frame) => frame.mark), ['?', '❯', '?', '❯']);
    expect(unanswered.frames.map((frame) => frame.aside), [
      '1',
      null,
      null,
      null,
    ]);

    // With the prompts the questions keep no ways: «но тут без вариантов
    // ответов. только название, вопрос и мой ответ».
    final prompts = lines(
      conversationPage(
        pickerAnswersInPlace([
          ConversationEntry(
            kind: ConversationEntryKind.question,
            text: '**Имя блока**\nКак назвать блок?\n- Копия\n\nЦвет?\n- Серый',
            at: picked,
          ),
          ConversationEntry(
            kind: ConversationEntryKind.prompt,
            text: '\u001CИмя блока →\u001D Копия; \u001CЦвет? →\u001D Серый',
            at: picked,
          ),
        ]),
        time: (_) => '',
        ways: false,
      ),
    );
    expect(prompts, [
      '? Имя блока',
      '  Как назвать блок?',
      '❯ Копия',
      '',
      '? Цвет?',
      '❯ Серый',
    ]);
  });

  // «после вставки в промпт в истории появляется <\pasted_content
  // id="8897">» (the owner, 2026-11-26).
  test('a prompt\'s pasted text stands without the marks round it', () {
    List<String> texts(String kind, String text) => [
      for (final entry in conversationEntriesFromJson({
        'entries': [
          {'kind': kind, 'text': text, 'at': '2026-11-12T10:00:00Z'},
        ],
      }))
        entry.text,
    ];
    // As Claude Code writes it, the paste alone and after words of the
    // owner's.
    expect(
      texts(
        'prompt',
        '<pasted_content id="8897">\nне пишу\n\nтехлид\n'
            '</pasted_content id="8897">',
      ),
      ['не пишу\n\nтехлид'],
    );
    expect(
      texts(
        'prompt',
        'первый пост:\n\n<pasted_content id="12">\nдо июня\n'
            '</pasted_content id="12">\nкак тебе?',
      ),
      ['первый пост:\n\nдо июня\nкак тебе?'],
    );
    // An answer saying them keeps them: they are its words.
    expect(texts('answer', '<pasted_content id="1">'), [
      '<pasted_content id="1">',
    ]);
  });

  test('a summary line is a task or what the session does now', () {
    expect(
      conversationEntriesFromJson({
        'entries': [
          {'kind': 'task', 'text': 'Чиню', 'at': '2026-11-12T10:00:00Z'},
          {'kind': 'now', 'text': 'читаю', 'at': '2026-11-12T10:01:00Z'},
        ],
      }).map((entry) => entry.kind),
      [ConversationEntryKind.task, ConversationEntryKind.now],
    );
  });
}
