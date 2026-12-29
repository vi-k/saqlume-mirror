import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/conversation_pins.dart';
import 'package:saqlume/core/model/conversation.dart';

/// What the header over the Conversation's page holds and how the next
/// entry pushes it out (task 614).
void main() {
  const task = ConversationEntryKind.task;
  const step = ConversationEntryKind.now;
  const prompt = ConversationEntryKind.prompt;
  const answer = ConversationEntryKind.answer;

  /// Entries said a minute apart, each its kind and its words.
  List<ConversationEntry> talk(List<(ConversationEntryKind, String)> said) => [
    for (final (index, (kind, text)) in said.indexed)
      ConversationEntry(
        kind: kind,
        text: text,
        at: DateTime.utc(2026, 12, 29, 10, index),
      ),
  ];

  /// The words of the header at the last of [entries].
  List<String> last(
    List<ConversationEntry> entries, {
    Set<int> answered = const {},
  }) => [
    for (final row in ConversationSections.of(
      entries,
      answered: answered.contains,
    ).at(entries.length - 1).rows)
      entries[row].text,
  ];

  group('the rows of a header', () {
    test('stand in the order they came, one task, one step, three prompts and '
        'three answers at most', () {
      expect(
        last(
          talk([
            (task, 'задача'),
            (prompt, 'вопрос 1'),
            (prompt, 'вопрос 2'),
            (step, 'шаг 1'),
            (prompt, 'вопрос 3'),
            (prompt, 'вопрос 4'),
            (step, 'шаг 2'),
            for (var i = 1; i < 6; i++) (answer, 'ответ $i'),
          ]),
        ),
        [
          'задача',
          'вопрос 2',
          'вопрос 3',
          'вопрос 4',
          'шаг 2',
          'ответ 3',
          'ответ 4',
          'ответ 5',
        ],
      );
    });

    test('a prompt after an answer starts it anew, the task in force '
        'staying', () {
      final said = talk([
        (task, 'задача'),
        (step, 'шаг'),
        (prompt, 'вопрос'),
        (answer, 'ответ'),
        (prompt, 'дальше'),
      ]);
      expect(last(said), ['задача', 'дальше']);
      expect(last(said.take(4).toList()), ['задача', 'шаг', 'вопрос', 'ответ']);
    });

    test('a task takes the one before it and its step out, the first prompt '
        'after it the prompts before', () {
      final said = talk([
        (task, 'задача 1'),
        (step, 'шаг'),
        (prompt, 'вопрос 1'),
        (task, 'задача 2'),
        (prompt, 'вопрос 2'),
        (prompt, 'вопрос 3'),
      ]);
      expect(last(said.take(4).toList()), ['вопрос 1', 'задача 2']);
      expect(last(said.take(5).toList()), ['задача 2', 'вопрос 2']);
      expect(last(said), ['задача 2', 'вопрос 2', 'вопрос 3']);
    });

    test("codex's message amid a turn is an answer", () {
      expect(
        last(
          talk([
            (prompt, 'вопрос'),
            (ConversationEntryKind.message, 'сообщение'),
            (prompt, 'дальше'),
          ]),
        ),
        ['дальше'],
      );
    });

    test('the grey words on the way neither stick nor start it anew', () {
      expect(
        last(
          talk([
            (prompt, 'вопрос'),
            (ConversationEntryKind.aside, 'Читаю…'),
            (prompt, 'дальше'),
          ]),
        ),
        ['вопрос', 'дальше'],
      );
    });

    // «промпты окна и не надо писать в сводку» (the owner, 2026-12-16).
    test("the window's lines and commands neither stick nor start it "
        'anew', () {
      expect(
        last(
          talk([
            (prompt, 'вопрос'),
            (answer, 'ответ'),
            (prompt, 'Saqlume: the owner accepted it'),
            (prompt, '!pwd'),
          ]),
        ),
        ['вопрос', 'ответ'],
      );
    });

    test("a picker's question neither sticks nor is an answer; the owner's "
        'answers to one picker are one prompt', () {
      final at = DateTime.utc(2026, 12, 29, 10);
      final said = [
        ConversationEntry(kind: prompt, text: 'вопрос', at: at),
        for (final (index, text) in ['раз', 'два'].indexed) ...[
          ConversationEntry(
            kind: ConversationEntryKind.question,
            text: '**Имя $index**\nчто?',
            at: at.add(const Duration(minutes: 1)),
          ),
          ConversationEntry(
            kind: prompt,
            text: text,
            at: at.add(const Duration(minutes: 2)),
          ),
        ],
      ];
      expect(last(said, answered: {2, 4}), ['вопрос', 'раз']);
      final sections = ConversationSections.of(said, answered: {2, 4}.contains);
      expect(sections.runs, {
        2: [2, 4],
      });
      expect(
        conversationPicked(said, [2, 4]),
        '\u001CИмя 0:\u001D раз; \u001CИмя 1:\u001D два',
      );
    });

    test('an answer to a picker that begins as a command sticks', () {
      expect(last(talk([(prompt, '!pwd')]), answered: {0}), ['!pwd']);
    });

    test('an error and a turn cut short do not stick, the prompt after them '
        'starts it anew', () {
      for (final kind in [
        ConversationEntryKind.failure,
        ConversationEntryKind.cut,
      ]) {
        final said = talk([
          (task, 'задача'),
          (prompt, 'вопрос'),
          (kind, 'обрыв'),
          (prompt, 'ещё раз'),
        ]);
        expect(last(said.take(3).toList()), ['задача', 'вопрос']);
        expect(last(said), ['задача', 'ещё раз'], reason: '$kind');
      }
    });

    test('there is none before the first of them, nor out of the '
        'conversation', () {
      final sections = ConversationSections.of(
        talk([(ConversationEntryKind.aside, 'Читаю…'), (prompt, 'вопрос')]),
        answered: (_) => false,
      );
      expect(sections.at(0), ConversationStuck.none);
      expect(sections.at(-1), ConversationStuck.none);
      expect(sections.at(2), ConversationStuck.none);
      expect(sections.at(1).rows, [1]);
    });
  });

  test('three lines go to the prompts: one each, the rest to the latest as '
      'far as it needs them', () {
    Map<int, int> share(Map<int, int> lines, {int most = 3}) =>
        conversationPromptShare(
          lines.keys.toList(),
          (prompt) => lines[prompt]!,
          most: most,
        );
    expect(share({1: 9}), {1: 3});
    expect(share({1: 1}), {1: 1});
    expect(share({1: 9, 2: 9}), {1: 1, 2: 2});
    expect(share({1: 9, 2: 1}), {1: 2, 2: 1});
    expect(share({1: 9, 2: 9, 3: 9}), {1: 1, 2: 1, 3: 1});
    expect(share({1: 9, 2: 9}, most: 1), {1: 1, 2: 1}, reason: 'one at least');
  });

  group('the header on the page', () {
    const line = 10.0;
    final said = talk([
      (task, 'задача'), // 0
      (prompt, 'вопрос'), // 1
      (answer, 'ответ'), // 2
      (prompt, 'дальше'), // 3
      (answer, 'второй'), // 4
    ]);
    final sections = ConversationSections.of(said, answered: (_) => false);
    // Each entry ten lines tall, a page of thirty.
    ({ConversationStuck stuck, List<ConversationPinned> rows}) at(
      double scroll, {
      double? end,
    }) => conversationStuck(
      count: said.length,
      held: sections.at,
      top: (entry) => entry * 100 - scroll,
      lastAbove: (y) {
        final entry = ((scroll + y) / 100).ceil() - 1;
        return entry < 0 ? null : entry.clamp(0, said.length - 1);
      },
      heights: (stuck) => {for (final row in stuck.rows) row: line},
      reach: 300,
      end: end,
    );
    List<(int, double)> rows(double scroll, {double? end}) => [
      for (final row in at(scroll, end: end).rows) (row.row, row.left),
    ];

    test('there is none till an entry is above its top', () {
      expect(rows(0), isEmpty);
      expect(rows(0.4), isEmpty, reason: 'just at it');
      expect(rows(1), [(0, line)]);
    });

    test('takes an entry in as it comes under the rows it keeps', () {
      // The prompt under the task's row, not in the header yet.
      expect(rows(90), [(0, line)]);
      expect(rows(91), [(0, line), (1, line)]);
      expect(rows(181), [(0, line), (1, line), (2, line)]);
    });

    test('the prompt that starts it anew pushes the rows that go out, from '
        'the lowest, as far as it comes', () {
      // Its top 30 points down: the three rows whole.
      expect(rows(270), [(0, 10), (1, 10), (2, 10)]);
      expect(rows(274), [(0, 10), (1, 10), (2, 6)]);
      expect(rows(284), [(0, 10), (1, 6), (2, 0)]);
      expect(at(284).rows.map((row) => row.goes), [false, true, true]);
      // The task stays, and the prompt is its own row next.
      expect(rows(290), [(0, 10), (1, 0), (2, 0)]);
      expect(rows(291), [(0, 10), (3, 10)]);
    });

    test('the end of the words pushes all of it out, the task too', () {
      expect(rows(450, end: 300), [(0, 10), (3, 10), (4, 10)]);
      expect(rows(450, end: 24), [(0, 10), (3, 10), (4, 4)]);
      expect(rows(450, end: 4), [(0, 4), (3, 0), (4, 0)]);
      expect(rows(450, end: 0), isEmpty, reason: 'and its rule with it');
    });
  });

  group('the words of its rows', () {
    const cell = Size(10, 20);
    const style = TextStyle(fontSize: 10, height: 2);
    ConversationPinWords words(
      List<ConversationEntry> said, {
      double most = 1000,
      double width = 400,
    }) => ConversationPinWords(
      entries: said,
      sections: ConversationSections.of(said, answered: (_) => false),
      picture: 'картинка',
      quiet: (_) => false,
      time: (_) => '10:00',
      day: DateTime(2026, 12, 29),
      locale: 'ru',
      style: style,
      scaler: TextScaler.noScaling,
      cell: cell,
      width: width,
      most: most,
    );
    ConversationStuck all(List<ConversationEntry> said) =>
        ConversationSections.of(
          said,
          answered: (_) => false,
        ).at(said.length - 1);

    test('a prompt of up to three lines stands as written; one of more goes '
        'on one line, its lines apart by « / »', () {
      final short = talk([(prompt, 'раз\nдва\nтри')]);
      final stuck = all(short);
      expect(words(short).wordsOf(stuck, 0).text, 'раз\nдва\nтри');
      expect(words(short).heights(stuck), {0: 60});
      final long = talk([(prompt, 'раз\nдва\nтри\nчетыре')]);
      expect(words(long).wordsOf(stuck, 0).text, 'раз / два / три / четыре');
      expect(words(long).heights(stuck), {0: 20});
    });

    test('a task, a step and an answer stand on a line each', () {
      final said = talk([
        (task, 'за\nда\nча'),
        (step, 'ш\nаг'),
        (answer, 'от\n\nвет'),
      ]);
      final stuck = all(said);
      final of = words(said);
      expect(
        [for (final row in stuck.rows) of.wordsOf(stuck, row).text],
        ['за / да / ча', 'ш / аг', 'от / вет'],
      );
      expect(of.heights(stuck), {0: 20, 1: 20, 2: 20});
    });

    test('of a page with room for few lines the earliest rows go, the task '
        'last', () {
      final said = talk([
        (task, 'задача'),
        (prompt, 'вопрос 1'),
        (prompt, 'вопрос 2'),
        (answer, 'ответ 1'),
        (answer, 'ответ 2'),
      ]);
      final stuck = all(said);
      // A line is 20 points, the rule one.
      List<int> fit(double most) => words(said, most: most).fit(stuck).rows;
      expect(fit(101), [0, 1, 2, 3, 4]);
      expect(fit(100), [0, 2, 3, 4]);
      expect(fit(61), [0, 3, 4]);
      expect(fit(41), [0, 4]);
      expect(fit(21), [0]);
      expect(fit(20), isEmpty);
    });

    test('a long prompt gives its lines up before the last rows go', () {
      final said = talk([(task, 'задача'), (prompt, 'слово ' * 60)]);
      final stuck = all(said);
      Map<int, double> tall(double most) {
        final of = words(said, most: most);
        return of.heights(of.fit(stuck));
      }

      expect(tall(81), {0: 20, 1: 60});
      expect(tall(61), {0: 20, 1: 40});
      expect(tall(41), {0: 20, 1: 20});
    });

    test('says no time on a page too narrow for its words', () {
      final said = talk([(prompt, 'вопрос')]);
      expect(words(said).timeOf(0), '10:00');
      expect(words(said, width: 100).timeOf(0), isEmpty);
    });

    test('a prompt of pictures alone is named', () {
      final said = [
        ConversationEntry(
          kind: prompt,
          text: '',
          at: DateTime.utc(2026, 12, 29),
          pictures: const ['/tmp/a.png'],
        ),
      ];
      expect(
        words(said).wordsOf(const ConversationStuck([0]), 0).text,
        'картинка',
      );
    });
  });
}
