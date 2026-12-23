import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_diff.dart';

/// The lines of [diff] as `git diff` marks them: ` `, `+` or `-` first.
List<String> marked(MdDiff diff) => [
  for (final (i, line) in lines(diff).indexed)
    '${switch (diff.kinds[i]) {
      MdChange.kept => ' ',
      MdChange.added => '+',
      MdChange.removed => '-',
    }}$line',
];

/// The lines of [diff]'s text, each ended by `\n` there.
List<String> lines(MdDiff diff) => diff.text.isEmpty
    ? const []
    : diff.text.substring(0, diff.text.length - 1).split('\n');

void main() {
  test('two empty texts have no lines and no change', () {
    final diff = MdDiff.of('', '');
    expect(diff.text, '');
    expect(MdDiff.of('a', 'a\n').text, 'a\na\n', reason: 'each line ended');
    expect(diff.kinds, isEmpty);
    expect(diff.changed, isFalse);
    expect(diff.jointOf(0), 0);
    expect(diff.fileOf(0), 0);
  });

  test('a new file is all added, numbered from 1', () {
    final diff = MdDiff.of('', 'a\nb\n');
    expect(marked(diff), ['+a', '+b']);
    expect(diff.numbers, [1, 2]);
    expect(diff.changed, isTrue);
  });

  test('an emptied file is all removed, with no numbers', () {
    final diff = MdDiff.of('a\nb\n', '');
    expect(marked(diff), ['-a', '-b']);
    expect(diff.numbers, [0, 0]);
  });

  test('a line changed in the middle is removed, then added', () {
    final diff = MdDiff.of('one\ntwo\nthree\n', 'one\nTWO\nthree\n');
    expect(marked(diff), [' one', '-two', '+TWO', ' three']);
    expect(diff.numbers, [1, 0, 2, 3]);
  });

  test('the same text is all kept and no change', () {
    final diff = MdDiff.of('a\nb\n', 'a\nb\n');
    expect(marked(diff), [' a', ' b']);
    expect(diff.changed, isFalse);
  });

  test('an empty line removed at the end is shown', () {
    expect(marked(MdDiff.of('a\n\n', 'a\n')), [' a', '-']);
  });

  test('an empty line added at the end is shown', () {
    expect(marked(MdDiff.of('a\n', 'a\n\n')), [' a', '+']);
  });

  test('a newline gone from the end changes the last line', () {
    final diff = MdDiff.of('a\nb\n', 'a\nb');
    expect(marked(diff), [' a', '-b', '+b']);
    expect(diff.changed, isTrue);
  });

  test('lines added and removed in several places', () {
    final diff = MdDiff.of('a\nb\nc\nd\ne\nf\n', 'a\nx\nc\nd\nf\ng\n');
    expect(marked(diff), [' a', '-b', '+x', ' c', ' d', '-e', ' f', '+g']);
  });

  // The mock of task 27 and git diff: a paragraph added after another
  // starts with its empty line, and a block of code keeps its braces.
  test('a run added or removed whole slides to end before an empty line', () {
    expect(marked(MdDiff.of('a\n\nc\n', 'a\n\nb\nb2\n\nc\n')), [
      ' a',
      '+',
      '+b',
      '+b2',
      ' ',
      ' c',
    ]);
    expect(marked(MdDiff.of('a\n\nb\nb2\n\nc\n', 'a\n\nc\n')), [
      ' a',
      '-',
      '-b',
      '-b2',
      ' ',
      ' c',
    ]);
    expect(
      marked(
        MdDiff.of(
          'f() {\n}\n\nh() {\n}\n',
          'f() {\n}\n\ng() {\n}\n\nh() {\n}\n',
        ),
      ),
      [' f() {', ' }', '+', '+g() {', '+}', ' ', ' h() {', ' }'],
    );
    // No empty line after any place: as low as it goes, as git.
    expect(marked(MdDiff.of('x\nx\n', 'x\nx\nx\n')), [' x', ' x', '+x']);
    // A run beside a removed one stays where it was found.
    expect(marked(MdDiff.of('a\nb\n', 'a\nc\n')), [' a', '-b', '+c']);
  });

  test('its changes are the runs of lines added or removed', () {
    final diff = MdDiff.of('a\nb\nc\nd\ne\nf\n', 'a\nx\nc\nd\nf\ng\n');
    expect(
      [for (final line in diff.changes) lines(diff)[line]],
      ['b', 'e', 'g'],
    );
    for (final line in diff.changes) {
      expect(diff.lineAt(diff.startOf(line)), line);
    }
    expect(diff.startOf(-3), 0);
    final none = MdDiff.of('', '');
    expect(none.changes, isEmpty);
    expect((none.startOf(2), none.lineAt(9)), (0, 0));
    expect(MdDiff.of('', 'a\nb\n').changes, [0]);
  });

  test('past the limit, the middle is one edit', () {
    final diff = MdDiff.of(
      'same\na\nb\nc\nd\nend\n',
      'same\n1\n2\n3\n4\nend\n',
      limit: 2,
    );
    expect(marked(diff), [
      ' same',
      '-a',
      '-b',
      '-c',
      '-d',
      '+1',
      '+2',
      '+3',
      '+4',
      ' end',
    ]);
  });

  test('random texts come out as the file and the base, both whole', () {
    final random = Random(27);
    for (var round = 0; round < 300; round++) {
      String text() => [
        for (var i = random.nextInt(12); i > 0; i--) 'abcd'[random.nextInt(4)],
      ].join('\n');
      final base = text(), file = text();
      final diff = MdDiff.of(base, file);
      final fileLines = [
        for (final (i, line) in lines(diff).indexed)
          if (diff.kinds[i] != MdChange.removed) line,
      ];
      final baseLines = [
        for (final (i, line) in lines(diff).indexed)
          if (diff.kinds[i] != MdChange.added) line,
      ];
      expect(fileLines.join('\n'), file, reason: '$base → $file');
      expect(baseLines.join('\n'), base, reason: '$base → $file');
    }
  });

  test('the edits found are the fewest', () {
    // The longest common lines of a and b by the full table: Myers' edits
    // are as few as it allows.
    int fewest(List<String> a, List<String> b) {
      final table = List.generate(
        a.length + 1,
        (_) => List.filled(b.length + 1, 0),
      );
      for (var i = a.length - 1; i >= 0; i--) {
        for (var j = b.length - 1; j >= 0; j--) {
          table[i][j] = a[i] == b[j]
              ? table[i + 1][j + 1] + 1
              : max(table[i + 1][j], table[i][j + 1]);
        }
      }
      return a.length + b.length - 2 * table[0][0];
    }

    final random = Random(9);
    for (var round = 0; round < 300; round++) {
      List<String> lines() => [
        for (var i = random.nextInt(14); i > 0; i--) 'abc'[random.nextInt(3)],
      ];
      final a = lines(), b = lines();
      final diff = MdDiff.of(
        a.map((l) => '$l\n').join(),
        b.map((l) => '$l\n').join(),
      );
      final edits = diff.kinds.where((k) => k != MdChange.kept).length;
      expect(edits, fewest(a, b), reason: '$a → $b');
    }
  });

  group('places', () {
    final diff = MdDiff.of('one\ntwo\nthree\n', 'one\nTWO\nthree\n');
    // The joint text: one, two (removed), TWO, three.
    const file = 'one\nTWO\nthree\n';

    test('a file offset is on the same character of its line', () {
      expect(diff.jointOf(file.indexOf('WO')), diff.text.indexOf('WO'));
      expect(diff.jointOf(file.indexOf('three')), diff.text.indexOf('three'));
      expect(diff.jointOf(0), 0);
    });

    test('the end of the file is the end of the text', () {
      expect(diff.jointOf(file.length), diff.text.length);
    });

    test('a removed line is the start of the file line under it', () {
      expect(diff.fileOf(diff.text.indexOf('two') + 1), file.indexOf('TWO'));
    });

    test('a kept or added line goes back to its own place', () {
      for (final word in ['one', 'WO', 'three']) {
        expect(diff.fileOf(diff.text.indexOf(word)), file.indexOf(word));
      }
    });

    test('a removed tail goes to the end of the file', () {
      final tail = MdDiff.of('a\nb\n', 'a\n');
      expect(tail.fileOf(tail.text.indexOf('b')), 2);
    });
  });

  test('its runs are of lines all added or all removed, to the line after', () {
    final diff = MdDiff.of('a\nb\nc\nd\n', 'a\nX\nY\nc\nd\ne\n');
    expect(diff.text, 'a\nb\nX\nY\nc\nd\ne\n');
    expect(diff.runs, [
      (kind: MdChange.removed, start: 2, next: 4),
      (kind: MdChange.added, start: 4, next: 8),
      (kind: MdChange.added, start: 12, next: null),
    ]);
    expect(MdDiff.of('a\n', 'a\n').runs, isEmpty);
    expect(MdDiff.of('', '').runs, isEmpty);
  });

  test("each line takes its own text's tones", () {
    final diff = MdDiff.of('ab\ncd\n', 'ab\nXY\n');
    // Each unit of the file and the base tells its text and its place.
    final file = Uint8List.fromList([1, 2, 0, 3, 4, 0]);
    final base = Uint8List.fromList([5, 6, 0, 7, 8, 0]);
    expect(diff.text, 'ab\ncd\nXY\n');
    expect(diff.joined(file, base, Uint8List.new), [1, 2, 0, 7, 8, 0, 3, 4, 0]);
    expect(diff.joined(file, null, Uint8List.new), [1, 2, 0, 0, 0, 0, 3, 4, 0]);
  });

  test('away from the window, the same', () async {
    final diff = await mdDiffAway('a\nb\n', 'a\nc\n');
    expect(marked(diff), [' a', '-b', '+c']);
  });
}
