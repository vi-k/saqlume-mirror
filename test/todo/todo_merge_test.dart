import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_merge.dart';

void main() {
  group('a text past the table\'s 4M cells', () {
    // 2100 × 2100 lines between the shared ends: 4.41M cells.
    final base = [for (var i = 0; i < 2100; i++) 'line $i', ''].join('\n');
    final mine = base
        .replaceFirst('line 0\n', 'mine 0\n')
        .replaceFirst('line 2099\n', 'mine 2099\n');
    final theirs = base.replaceFirst('line 1000\n', 'theirs 1000\n');

    test('merges its middle as one change: another change in it conflicts', () {
      expect(mergeTodo(base: base, mine: mine, theirs: theirs), isNull);
    });

    test('loses neither side when written with both', () {
      final both = markTodoConflicts(
        base: base,
        mine: mine,
        theirs: theirs,
        mineLabel: 'Saqlume',
        theirsLabel: 'TODO.md',
      );
      expect(both, contains('mine 0\n'));
      expect(both, contains('mine 2099\n'));
      expect(both, contains('theirs 1000\n'));
    });

    test('takes a change above the shared start, as before', () {
      // The middle from line 5: 2095 × 2095 lines, past the cells still.
      final low = base
          .replaceFirst('line 5\n', 'mine 5\n')
          .replaceFirst('line 2099\n', 'mine 2099\n');
      final high = base.replaceFirst('line 1\n', 'theirs 1\n');
      expect(
        mergeTodo(base: base, mine: low, theirs: high),
        low.replaceFirst('line 1\n', 'theirs 1\n'),
      );
    });
  });

  test('edits on different lines both land', () {
    expect(
      mergeTodo(
        base: 'a\nb\nc\n',
        mine: 'a\n- [x] b\nc\n',
        theirs: 'a\nb\nc\nd\n',
      ),
      'a\n- [x] b\nc\nd\n',
    );
  });

  test('the same line changed twice is a conflict', () {
    expect(mergeTodo(base: 'a\n', mine: 'b\n', theirs: 'c\n'), isNull);
  });

  test('the same change on both sides is no conflict', () {
    expect(mergeTodo(base: 'a\n', mine: 'b\n', theirs: 'b\n'), 'b\n');
  });

  test('one side deletes a line the other leaves', () {
    expect(
      mergeTodo(base: 'a\nb\nc\n', mine: 'a\nc\n', theirs: 'a\nb\nc\nz\n'),
      'a\nc\nz\n',
    );
  });

  test('inserts at the same place conflict', () {
    expect(mergeTodo(base: 'a\n', mine: 'a\nx\n', theirs: 'a\ny\n'), isNull);
  });

  test('nothing changed on one side gives the other', () {
    expect(mergeTodo(base: 'a\n', mine: 'a\n', theirs: 'q\n'), 'q\n');
    expect(mergeTodo(base: 'a\n', mine: 'q\n', theirs: 'a\n'), 'q\n');
  });

  test('changes on neighbouring lines conflict', () {
    expect(mergeTodo(base: 'a\nb\n', mine: 'x\nb\n', theirs: 'a\ny\n'), isNull);
    expect(mergeTodo(base: 'a\nb\n', mine: 'a\ny\n', theirs: 'x\nb\n'), isNull);
  });

  test('a line apart is enough', () {
    expect(
      mergeTodo(base: 'a\nb\nc\n', mine: 'x\nb\nc\n', theirs: 'a\nb\ny\n'),
      'x\nb\ny\n',
    );
  });

  test('a last line without a line feed merges like the others', () {
    // Theirs appends after a last line that had no feed; mine edits the first.
    expect(
      mergeTodo(base: 'a\nb\nc', mine: 'x\nb\nc', theirs: 'a\nb\nc\n- [ ] d\n'),
      'x\nb\nc\n- [ ] d\n',
    );
    // The missing feed stays missing when nobody adds it.
    expect(
      mergeTodo(base: 'a\nb\nc', mine: 'x\nb\nc', theirs: 'a\nb\ny'),
      'x\nb\ny',
    );
  });

  test('carriage returns stay part of their lines', () {
    expect(
      mergeTodo(
        base: 'a\r\nb\r\nc\n',
        mine: 'x\r\nb\r\nc\n',
        theirs: 'a\r\nb\r\nz\n',
      ),
      'x\r\nb\r\nz\n',
    );
  });

  test('an empty base takes the one side that wrote', () {
    expect(mergeTodo(base: '', mine: '- [ ] a\n', theirs: ''), '- [ ] a\n');
    expect(mergeTodo(base: '', mine: '- [ ] a\n', theirs: '- [ ] b\n'), isNull);
  });

  test('many edits far apart in a long list all land', () {
    final base = [for (var i = 0; i < 300; i++) '- [ ] task $i'];
    final mine = [...base]
      ..[10] = '- [x] task 10'
      ..[200] = '- [x] task 200';
    final theirs = [...base]
      ..[100] = '- [x] task 100'
      ..removeAt(250)
      ..add('- [ ] task new');
    final merged = [...base]
      ..[10] = '- [x] task 10'
      ..[100] = '- [x] task 100'
      ..[200] = '- [x] task 200'
      ..removeAt(250)
      ..add('- [ ] task new');
    String text(List<String> lines) => '${lines.join('\n')}\n';
    expect(
      mergeTodo(base: text(base), mine: text(mine), theirs: text(theirs)),
      text(merged),
    );
  });

  test('both sides deleting the same line agree', () {
    expect(
      mergeTodo(
        base: 'a\nb\nc\nd\n',
        mine: 'a\nc\nd\n',
        theirs: 'a\nc\nd\ne\n',
      ),
      'a\nc\nd\ne\n',
    );
  });

  String marked(String base, String mine, String theirs) => markTodoConflicts(
    base: base,
    mine: mine,
    theirs: theirs,
    mineLabel: 'Saqlume',
    theirsLabel: 'TODO.md',
  );

  test('a conflict is marked and the clean merge around it stays plain', () {
    expect(
      marked('a\nb\nc\nd\ne\n', 'A\nb\nc\nM\ne\n', 'a\nb\nc\nT\ne\nf\n'),
      'A\nb\nc\n'
      '<<<<<<< Saqlume\nM\n=======\nT\n>>>>>>> TODO.md\n'
      'e\nf\n',
    );
  });

  test('a conflict at the end keeps a final line feed', () {
    expect(
      marked('a\n', 'b\n', 'c\n'),
      '<<<<<<< Saqlume\nb\n=======\nc\n>>>>>>> TODO.md\n',
    );
    expect(
      marked('a\n', 'b\n', 'c'),
      '<<<<<<< Saqlume\nb\n=======\nc\n>>>>>>> TODO.md\n',
    );
    expect(
      marked('a', 'b', 'c'),
      '<<<<<<< Saqlume\nb\n=======\nc\n>>>>>>> TODO.md',
    );
  });

  test('conflicts on neighbouring lines are one run, a line apart two', () {
    expect(
      marked('a\nb\nc\n', 'A\nB\nc\n', 'x\ny\nc\n'),
      '<<<<<<< Saqlume\nA\nB\n=======\nx\ny\n>>>>>>> TODO.md\nc\n',
    );
    expect(
      marked('a\nb\nc\n', 'A\nb\nC\n', 'x\nb\nz\n'),
      '<<<<<<< Saqlume\nA\n=======\nx\n>>>>>>> TODO.md\n'
      'b\n'
      '<<<<<<< Saqlume\nC\n=======\nz\n>>>>>>> TODO.md\n',
    );
  });

  test('a side that deleted what the other changed stands empty', () {
    expect(
      marked('a\nb\nc\n', 'a\nc\n', 'a\nB\nc\n'),
      'a\n<<<<<<< Saqlume\n=======\nB\n>>>>>>> TODO.md\nc\n',
    );
    expect(
      marked('a\nb\nc\n', 'a\nB\nc\n', 'a\nc\n'),
      'a\n<<<<<<< Saqlume\nB\n=======\n>>>>>>> TODO.md\nc\n',
    );
    expect(
      marked('a\n', '', 'b\n'),
      '<<<<<<< Saqlume\n=======\nb\n>>>>>>> TODO.md\n',
    );
  });

  test('without a conflict the marked merge is the merge', () {
    expect(
      marked('a\nb\nc\n', 'a\n- [x] b\nc\n', 'a\nb\nc\nd\n'),
      'a\n- [x] b\nc\nd\n',
    );
  });

  test('a line is found after the lines above it moved', () {
    const before = 'a\nb\nc\n';
    expect(todoLineAfter(before, before, 1), 1);
    expect(todoLineAfter(before, 'a\nx\ny\nb\nc\n', 1), 3, reason: 'put in');
    expect(todoLineAfter(before, 'b\nc\n', 1), 0, reason: 'taken out');
    expect(todoLineAfter(before, 'a\nc\n', 1), isNull, reason: 'it went');
    expect(todoLineAfter(before, 'a\nB\nc\n', 1), 1, reason: 'its words');
    expect(todoLineAfter(before, 'a\nB\nc\n', 2), 2, reason: 'under a change');
    expect(
      todoLineAfter(before, 'a\nb\nc\n', 9),
      isNull,
      reason: 'past the end',
    );
    expect(todoLineAfter(before, 'a\nb\nc\n', -1), isNull);
  });
}
