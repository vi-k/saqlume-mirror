import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/picker_questions.dart';

/// The marks the helper puts around each question of a picker answer:
/// «в истории и сводке в строке после пикера сделай вопрос со стрелкой
/// другим цветом» (the owner, 2026-11-13).
void main() {
  const open = pickerQuestionStart, close = pickerQuestionEnd;

  test('the marks go, and each question with its arrow is where it stood', () {
    final said = unmarkQuestions(
      '$openИмя блока →$close Worktree; $openЦвет →$close Серый',
    );
    expect(said.text, 'Имя блока → Worktree; Цвет → Серый');
    expect(
      [for (final q in said.questions) said.text.substring(q.start, q.end)],
      ['Имя блока →', 'Цвет →'],
    );
  });

  test('a message without marks is itself, with no question', () {
    final said = unmarkQuestions('Настройки → Хуки');
    expect(said.text, 'Настройки → Хуки');
    expect(said.questions, isEmpty);
  });

  test('a question cut at either end reaches to the edge', () {
    // Glued from the start, the helper dropped the first open.
    final front = unmarkQuestions('…блока →$close Worktree; $openЦвет →');
    expect(front.text, '…блока → Worktree; Цвет →');
    expect(
      [for (final q in front.questions) front.text.substring(q.start, q.end)],
      ['…блока →', 'Цвет →'],
    );

    // A close after a close is no question's.
    final stray = unmarkQuestions('${open}A →$close x$close y');
    expect(stray.text, 'A → x y');
    expect(
      [for (final q in stray.questions) stray.text.substring(q.start, q.end)],
      ['A →'],
    );
  });

  // «а если написать ответы на своих местах? т.е. сразу после вопроса.
  // соответственно, без "Следующее →"» (the owner's task 75, 2026-12-03).
  test('a picker answer is each question\'s name and the way picked', () {
    expect(
      pickerAnswers(
        '$openИмя блока →$close Worktree; $openЦвет →$close Серый; синий',
      ),
      [
        (name: 'Имя блока', answer: 'Worktree'),
        (name: 'Цвет', answer: 'Серый; синий'),
      ],
    );
    // No marks, or cut at either end: no answer to place.
    expect(pickerAnswers('Настройки → Хуки'), isNull);
    expect(pickerAnswers('…блока →$close Worktree'), isNull);
    expect(pickerAnswers('$openИмя →$close Копия; $openЦвет →'), isNull);
    expect(pickerAnswers('$openИмя$close Копия'), isNull);
  });

  // «в Промпте сводки ответ пикера записан так: «краткий вопрос: ответ»»
  // (the owner's task 209, 2026-12-08); the helper keeps the arrow.
  test('pickerColons names each question «name:», where the helper names '
      'it «name →»', () {
    expect(
      pickerColons('$openЦвет →$close Серый; $openВес →$close Обычный'),
      '$openЦвет:$close Серый; $openВес:$close Обычный',
    );
    // Its arrow cut with its start, still a name.
    expect(pickerColons('…ет →$close Серый'), '…ет:$close Серый');
    // No marks: the message is itself, its arrows too.
    expect(pickerColons('Настройки → Хуки'), 'Настройки → Хуки');
    // An arrow in the answer, outside the marks, stays.
    expect(
      pickerColons('$openКлавиши →$close ← → вкладки'),
      '$openКлавиши:$close ← → вкладки',
    );
    // What pickerAnswers reads is the helper's, not the shown.
    expect(pickerAnswers('$openЦвет →$close Серый'), [
      (name: 'Цвет', answer: 'Серый'),
    ]);
  });
}
