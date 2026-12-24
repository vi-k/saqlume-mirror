import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/markdown/md_diff.dart';

final _at = DateTime.utc(2026, 12, 23, 12);

String _text(List<String> lines) => lines.map((line) => '$line\n').join();

/// A file's texts by the names of their blobs, and the changes between two.
class _World {
  final texts = <String, String>{};

  String add(String blob, List<String> lines) {
    texts[blob] = _text(lines);
    return blob;
  }

  MdDiff diff(String? old, String? now) =>
      MdDiff.of(texts[old] ?? '', texts[now] ?? '');

  LinePlace put(String? old, String? now, int first, [int? last]) =>
      placeOfLines(
        diff(old, now),
        ChangedFile(
          path: 'a.dart',
          change: FileChange.modified,
          old: old,
          now: now,
        ),
        first: first,
        last: last ?? first,
        at: _at,
      )!;

  FoundPlace? find(
    LinePlace place,
    String? old,
    String? now, {
    bool reached = true,
  }) {
    final own = texts[place.anchor?.blob];
    return findLines(
      place,
      shown: diff(old, now),
      old: old,
      now: now,
      toNow: own == null ? null : MdDiff.of(own, texts[now] ?? ''),
      toOld: own == null ? null : MdDiff.of(own, texts[old] ?? ''),
      reached: reached,
    );
  }

  /// The line of the changes from [old] to [now] a comment stands under.
  String? under(LinePlace place, String? old, String? now) {
    final line = find(place, old, now)?.line;
    return line == null ? null : diff(old, now).lineOf(line);
  }
}

void main() {
  group('lines commented are found', () {
    test('in the text they were taken in, at the same lines', () {
      final random = Random(3);
      for (var turn = 0; turn < 300; turn++) {
        final world = _World();
        List<String> some() => [
          for (var i = random.nextInt(14); i >= 0; i--)
            'line ${random.nextInt(6)}',
        ];
        world
          ..add('a', some())
          ..add('b', some());
        final diff = world.diff('a', 'b');
        final first = random.nextInt(diff.kinds.length);
        final last = first + random.nextInt(diff.kinds.length - first);
        final place = world.put('a', 'b', first, last);
        expect(world.find(place, 'a', 'b'), (line: last, changed: false));
        expect(place.code, hasLength(last - first + 1));
        expect(
          LinePlace.tryFromJson(jsonDecode(jsonEncode(place.toJson()))),
          LinePlace(
            file: place.file,
            old: place.old,
            now: place.now,
            code: place.code,
            at: _at.toLocal(),
          ),
        );
      }
    });

    test('where they are kept, under the same words', () {
      final random = Random(11);
      var kept = 0;
      for (var turn = 0; turn < 400; turn++) {
        final world = _World();
        // Lines all of their own: what is under them can be told by words.
        var made = 0;
        final lines = [for (var i = 0; i < 12; i++) 'line ${made++}'];
        List<String> written(List<String> from) {
          final to = [...from];
          for (var edits = random.nextInt(5); edits > 0; edits--) {
            if (to.isNotEmpty && random.nextBool()) {
              to.removeAt(random.nextInt(to.length));
            } else {
              to.insert(random.nextInt(to.length + 1), 'line ${made++}');
            }
          }
          return to;
        }

        final second = written(lines), third = written(second);
        world
          ..add('a', lines)
          ..add('b', second)
          ..add('c', third);
        final first = random.nextInt(world.diff('a', 'b').kinds.length);
        final place = world.put('a', 'b', first);
        final words = place.anchorCode.single;
        for (final (old, now) in [('b', 'c'), ('a', 'c')]) {
          final found = world.find(place, old, now)!;
          final there =
              world.texts[old]!.contains('$words\n') ||
              world.texts[now]!.contains('$words\n');
          expect(found.changed, !there);
          if (!there) continue;
          kept++;
          expect(world.under(place, old, now), words);
        }
      }
      expect(kept, greaterThan(300));
    });

    test('among lines alike, by their own', () {
      final world = _World()
        ..add('a', ['a(', ']', 'b(', ']', 'c(', ']'])
        ..add('b', ['new', 'a(', ']', 'b(', ']', 'c(', ']']);
      // The second of the three brackets.
      final place = world.put('a', 'a', 3);
      final found = world.find(place, 'a', 'b')!;
      expect(found, (line: 4, changed: false));
      expect(world.diff('a', 'b').lineOf(found.line! - 1), 'b(');
    });
  });

  group('lines commented and then', () {
    final world = _World()
      ..add('base', ['one', 'two', 'three', 'four'])
      ..add('put', ['one', 'two', 'mine', 'three', 'four'])
      ..add('anew', ['one', 'two', 'theirs', 'three', 'four'])
      ..add('gone', ['one', 'two', 'three', 'four'])
      ..add('part', ['one', 'two', 'mine', 'three!', 'four']);
    final place = world.put('base', 'put', 2);

    test('written anew stand red in the part that did it', () {
      expect(world.under(place, 'put', 'anew'), 'mine');
      expect(world.find(place, 'put', 'anew')!.changed, isFalse);
    });

    test('written anew are said to be, over the part that hides it', () {
      expect(world.find(place, 'base', 'anew'), (line: 1, changed: true));
      expect(world.under(place, 'base', 'anew'), 'two');
    });

    test('removed, and put back, are there again', () {
      expect(world.find(place, 'gone', 'gone')!.changed, isTrue);
      expect(world.find(place, 'gone', 'put'), (line: 2, changed: false));
    });

    test('changed in part stand under the last one left', () {
      final both = world.put('base', 'put', 2, 3);
      expect(both.anchorCode, ['mine', 'three']);
      expect(world.under(both, 'base', 'part'), 'mine');
      expect(world.find(both, 'base', 'part')!.changed, isTrue);
    });

    test('are not there in a part before them', () {
      expect(world.find(place, 'base', 'gone', reached: false), isNull);
    });

    test('of a deleted file stand under what was deleted', () {
      expect(world.under(place, 'put', null), 'mine');
      expect(world.find(place, null, null), (line: null, changed: true));
    });
  });

  group('lines removed', () {
    final world = _World()
      ..add('a', ['one', 'old', 'two'])
      ..add('b', ['one', 'two']);

    test('alone are the old side\'s', () {
      final place = world.put('a', 'b', 1);
      expect(place.now, isNull);
      expect(place.old, (blob: 'a', from: 2, to: 2));
      expect(place.code, ['-old']);
      expect(world.under(place, 'a', 'b'), 'old');
    });

    test('taken last keep the comment under them', () {
      final place = world.put('a', 'b', 0, 1);
      expect(place.now, (blob: 'b', from: 1, to: 1));
      expect(world.find(place, 'a', 'b'), (line: 1, changed: false));
    });
  });

  // Found writing the tab of them (task 382): a file with no text before
  // threw.
  test('a line of a new file is found', () {
    final world = _World()..add('b', ['one', 'two']);
    final place = world.put(null, 'b', 1);
    expect(place.old, isNull);
    expect(world.find(place, null, 'b'), (line: 1, changed: false));
  });

  group('many lines or long ones', () {
    test('are cut to what the helper takes, and stand all the same', () {
      final world = _World()
        ..add('a', [for (var i = 0; i < 200; i++) 'line $i']);
      final place = world.put(null, 'a', 0, 199);
      expect(place.code, hasLength(61));
      expect(place.code[39], '+line 39');
      expect(place.code[40], '… 140 lines …');
      expect(place.code[41], '+line 180');
      expect(world.find(place, null, 'a'), (line: 199, changed: false));
      // One over: the line saying so would be as long as what it stands for.
      expect(world.put(null, 'a', 0, 60).code, hasLength(61));
      expect(world.put(null, 'a', 0, 60).code.last, '+line 60');
    });

    test('a long line is cut between letters', () {
      final long = '${'x' * 399}🙂 and more';
      final world = _World()..add('a', [long]);
      final place = world.put(null, 'a', 0);
      expect(place.code.single, '+${'x' * 399}…');
    });

    test('cut, they are not looked for by their words', () {
      final world = _World()
        ..add('a', [for (var i = 0; i < 200; i++) 'line $i']);
      final put = world.put(null, 'a', 0, 199);
      final lost = LinePlace(
        file: put.file,
        now: (blob: 'lost', from: 1, to: 200),
        code: put.code,
        at: _at,
      );
      expect(world.find(lost, null, 'a')!.changed, isTrue);
    });
  });

  group('with the text they were taken in gone', () {
    final world = _World()
      ..add('a', ['one', 'two', 'two', 'three'])
      ..add('b', ['zero', 'one', 'two', 'two', 'three']);
    LinePlace lost(int line) {
      final put = world.put('a', 'a', line);
      return LinePlace(
        file: put.file,
        now: (blob: 'lost', from: put.now!.from, to: put.now!.to),
        code: put.code,
        at: _at,
      );
    }

    test('are found by their words, when they are there once', () {
      expect(world.under(lost(0), 'a', 'b'), 'one');
      expect(world.find(lost(0), 'a', 'b')!.changed, isFalse);
    });

    test('are said to have changed when the words are there twice', () {
      expect(world.find(lost(1), 'a', 'b'), (line: 1, changed: true));
    });
  });

  group('the file commented', () {
    DateTime at(int minute) => DateTime.utc(2026, 12, 23, 10, minute);
    final bounds = [
      (id: 1, at: at(0)),
      (id: 2, at: at(10)),
      (id: 3, at: at(20)),
    ];
    const renames = [
      (from: 1, to: 2, was: 'a.dart', now: 'b.dart'),
      (from: 2, to: 3, was: 'b.dart', now: 'c.dart'),
      (from: 3, to: null, was: 'c.dart', now: 'd.dart'),
    ];
    LinePlace put(String file, {int? to, int minute = 30}) =>
        LinePlace(file: file, at: at(minute), from: 1, to: to);

    String name(LinePlace place, int? to) =>
        fileOfPlace(place, bounds, renames, to: to);

    test('is followed as it is renamed, there and back', () {
      expect(name(put('a.dart', to: 1), null), 'd.dart');
      expect(name(put('b.dart', to: 2), 3), 'c.dart');
      expect(name(put('b.dart', to: 2), 2), 'b.dart');
      expect(name(put('d.dart'), 1), 'a.dart');
      expect(name(put('d.dart'), null), 'd.dart');
    });

    test('is followed from between two boundaries by its name then', () {
      // Before the rename of that stretch, and after it.
      expect(name(put('b.dart', minute: 15), 3), 'c.dart');
      expect(name(put('c.dart', minute: 15), 3), 'c.dart');
      expect(name(put('c.dart', minute: 15), 1), 'a.dart');
    });

    test('changed for another\'s name goes to it once', () {
      const swapped = [
        (from: 1, to: 2, was: 'a.dart', now: 'b.dart'),
        (from: 1, to: 2, was: 'b.dart', now: 'a.dart'),
      ];
      expect(
        fileOfPlace(put('a.dart', to: 1), bounds, swapped, to: 2),
        'b.dart',
      );
      expect(
        fileOfPlace(put('a.dart', to: 2), bounds, swapped, to: 1),
        'b.dart',
      );
    });

    test('is reached by the parts that end no earlier', () {
      bool reached(LinePlace place, int? to) =>
          placeReached(place, bounds, to: to);
      expect(reached(put('a', to: 2), 1), isFalse);
      expect(reached(put('a', to: 2), 2), isTrue);
      expect(reached(put('a', minute: 15), 2), isFalse);
      expect(reached(put('a', minute: 15), 3), isTrue);
      expect(reached(put('a'), 3), isFalse);
      expect(reached(put('a'), null), isTrue);
    });
  });
}
