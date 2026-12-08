import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_marks.dart';
import 'package:saqlume/todo/todo_text.dart';
import 'package:saqlume/window/window_layout.dart';

void main() {
  final sentAt = DateTime.utc(2026, 11, 9, 12, 4);

  TodoSent sent(String words, int line) =>
      TodoSent(words: words, line: line, session: 's1', name: 'n', at: sentAt);

  /// The owner's file of 2026-11-09, read with no view of it open between
  /// the send and the deletion: two tasks written below the one sent, then
  /// that one deleted. The run replaced at the mark's line starts with a
  /// task of other words, which are no rewrite of its own.
  test('a mark does not take a task of unlike words at its line', () {
    const sentIn =
        '- [ ] сделай строку Промпта тихим цветом сессии\n'
        '- [ ] кнопка копирования id сессии в карточке почему-то круглая. у '
        'нас нигде нет\n'
        '  круглых кнопок\n';
    const full =
        '$sentIn'
        '- [ ] в агентах ripple-effect сейчас выходит за границы выделенного '
        'контура\n'
        '- [ ] отцентрируй значок кол-ва процессов\n';
    final copy = todoItems(full)[1];
    final kept = TodoMarks(text: sentIn, marks: [sent(copy.text, 1)]);

    final deleted = followTodoMarks(kept, removeTodo(full, copy));
    expect(deleted.marks.single.line, isNull);
    expect(deleted.marks.single.words, copy.text);

    final back = followTodoMarks(deleted, full);
    expect(back.marks.single.line, 1);
  });

  test('a mark follows its task with its words mended at its line', () {
    const before = '- [ ] a\n- [ ] fix the panel colours\n';
    final kept = TodoMarks(
      text: before,
      marks: [sent('fix the panel colours', 1)],
    );
    final after = followTodoMarks(
      kept,
      '- [ ] a\n- [ ] fix the panel colours and borders\n',
    );
    expect(after.marks.single.line, 1);
    expect(after.marks.single.words, 'fix the panel colours and borders');
  });
}
