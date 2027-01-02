import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/marks/marked_picture.dart';

PlaceMark mark(
  int number, {
  String word = 'Рамка',
  String? selector,
  Rect? part,
}) => PlaceMark(
  number: number,
  label: '$word $number',
  rect: Rect.fromLTWH(number * 10, 5, 40, 20),
  selector: selector,
  part: part,
);

MarkedPicture picture(
  List<int> numbers, {
  String source = '/notes/login.png',
  String stamp = 'a',
  String clean = '/marks/clean.png',
  String? drawn,
  List<int> shows = const [],
}) => MarkedPicture(
  source: source,
  stamp: stamp,
  clean: clean,
  drawn: drawn,
  shows: shows,
  width: 100,
  height: 80,
  marks: [for (final number in numbers) mark(number)],
);

List<int> numbers(MarkedPicture of, String text) => [
  for (final mark in of.living(text)) mark.number,
];

void main() {
  group('a frame lives while the words have its line', () {
    final one = picture([1, 2, 12]);

    test('as a link, as plain words, after spaces', () {
      expect(numbers(one, '[Рамка 1, login.png](/notes/login.png)\nшире'), [1]);
      expect(numbers(one, 'Рамка 2: шире'), [2]);
      expect(numbers(one, 'и ещё\n  [Рамка 2, a](b)'), [2]);
    });

    test('«Рамка 1» is not «Рамка 12»', () {
      expect(numbers(one, '[Рамка 12, login.png](x)'), [12]);
    });

    test('not in the middle of a line, nor quoted', () {
      expect(numbers(one, 'как Рамка 1'), isEmpty);
      expect(numbers(one, '> [Рамка 1, login.png](x)'), isEmpty);
    });

    test('gone with its line and back with it', () {
      final drawn = one.withDrawn('/paste/1.png', const [1]);
      expect(drawn.staleIn('[Рамка 1, a](b)'), isFalse);
      expect(drawn.staleIn(''), isTrue);
      expect(drawn.staleIn('[Рамка 1, a](b)\n[Рамка 2, a](b)'), isTrue);
    });
  });

  test('the next number is past every frame, a dead one too', () {
    expect(nextMarkNumber(const []), 1);
    expect(
      nextMarkNumber([
        picture([1, 4]),
        picture([2]),
      ]),
      5,
    );
  });

  group('on the disk', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('marks'));
    tearDown(() => folder.deleteSync(recursive: true));

    String file(String name) =>
        (File('${folder.path}/$name')..writeAsStringSync('x')).path;

    List<MarkedPicture> read(MarkedPicture kept) =>
        MarkedPicture.listOf(jsonDecode(jsonEncode([kept.toJson()])));

    test('comes back as it was', () {
      final kept = MarkedPicture(
        source: '/notes/a.html',
        clean: file('clean.png'),
        drawn: file('drawn.png'),
        shows: const [1],
        width: 480,
        height: 320,
        marks: [
          const PlaceMark(
            number: 1,
            label: 'Mark 1',
            rect: Rect.fromLTWH(1.5, 2, 3, 4),
            selector: '#save',
            trace: 'ab12',
            pictures: {'phone.png': 'cd34', '/a/b.png': ''},
          ),
        ],
      );
      expect(read(kept), [kept]);
    });

    test('its clean copy gone, it is a picture as any', () {
      expect(read(picture([1], clean: '${folder.path}/none.png')), isEmpty);
    });

    test('its drawn picture gone, it is to be drawn anew', () {
      final back = read(
        picture(
          [1],
          clean: file('clean.png'),
          drawn: '${folder.path}/none.png',
          shows: const [1],
        ),
      ).single;
      expect(back.drawn, isNull);
      expect(back.staleIn('[Рамка 1, a](b)'), isTrue);
    });

    test('a draft of an older window has none', () {
      expect(MarkedPicture.listOf(null), isEmpty);
      expect(MarkedPicture.listOf([1, {}, 'x']), isEmpty);
    });
  });

  group('two drafts made one', () {
    test('the second is numbered on, its lines too, each once', () {
      final joined = joinMarked(
        [
          picture([1, 2]),
        ],
        [
          picture([1, 2, 3], source: '/notes/b.png', stamp: 'b'),
        ],
        '[Рамка 1, b.png](x)\nкак Рамка 1\n\n[Рамка 3, b.png](x)\nниже',
      );
      expect(
        joined.then,
        '[Рамка 3, b.png](x)\nкак Рамка 1\n\n[Рамка 5, b.png](x)\nниже',
      );
      expect(
        [
          for (final picture in joined.marked)
            [for (final mark in picture.marks) mark.label],
        ],
        [
          ['Рамка 1', 'Рамка 2'],
          ['Рамка 3', 'Рамка 4', 'Рамка 5'],
        ],
      );
      expect(joined.gone, isEmpty);
    });

    test('frames of one picture go on that picture, drawn anew', () {
      final joined = joinMarked(
        [
          picture([1], drawn: '/paste/1.png', shows: const [1]),
        ],
        [
          picture([1], drawn: '/paste/2.png', shows: const [1]),
        ],
        '[Рамка 1, login.png](x)',
      );
      expect(joined.marked, hasLength(1));
      expect(joined.gone, {'/paste/2.png'});
      expect(
        joined.marked.single.staleIn('[Рамка 1, a](x)\n${joined.then}'),
        isTrue,
      );
    });

    test('each shot of a page stays a picture of its own', () {
      final joined = joinMarked(
        [
          picture([1], stamp: ''),
        ],
        [
          picture([1], stamp: ''),
        ],
        '',
      );
      expect(joined.marked, hasLength(2));
    });

    test('with no frames on one side nothing is renumbered', () {
      const text = '[Рамка 1, login.png](x)';
      expect(
        joinMarked(const [], [
          picture([1]),
        ], text).then,
        text,
      );
      expect(
        joinMarked(
          [
            picture([1]),
          ],
          const [],
          text,
        ).then,
        text,
      );
    });
  });

  test('the × takes the lines of its picture and leaves the words', () {
    expect(
      withoutMarkLines(
        '[Рамка 1, a](b)\nшире\n\n[Рамка 2, a](b)\nниже',
        picture([1]),
      ),
      'шире\n\n[Рамка 2, a](b)\nниже',
    );
  });

  test('a part of an element is kept, and by a frame numbered anew', () {
    const part = Rect.fromLTRB(0.125, 0.25, 0.5, 0.75);
    final one = mark(1, selector: '#pic', part: part);
    expect(PlaceMark.fromJson(jsonDecode(jsonEncode(one.toJson()))), one);
    expect(one, isNot(mark(1, selector: '#pic')));
    expect(PlaceMark.fromJson(mark(1).toJson())!.part, isNull);
    final first = picture([1]);
    final joined = joinMarked(
      [first],
      [
        picture([1], source: '/n/a.html', stamp: '').withMarks([one]),
      ],
      '[Рамка 1, a](b)',
    );
    expect(joined.marked.last.marks.single.number, 2);
    expect(joined.marked.last.marks.single.part, part);
  });

  group('the line', () {
    String line(String source, {String? element, String? said}) => markLine(
      label: 'Рамка 3',
      source: source,
      element: element,
      said: said,
      quoted: (said) => '«$said»',
    );

    test('is a link to the file, whole path', () {
      expect(line('/n/login.png'), '[Рамка 3, login.png](/n/login.png)');
      expect(line('/n o/a (1).png'), '[Рамка 3, a (1).png](</n o/a (1).png>)');
    });

    test('names the element and its text', () {
      expect(
        line('/n/a.html', element: 'button.save', said: ' Сохранить\n всё '),
        '[Рамка 3, a.html](/n/a.html) `button.save` «Сохранить всё»',
      );
      expect(
        line('/n/a.html', said: 'ы' * 90),
        '[Рамка 3, a.html](/n/a.html) «${'ы' * 80}…»',
      );
    });

    test('says a frame is on a part of the element', () {
      expect(
        markLine(
          label: 'Рамка 3',
          source: '/n/a.html',
          element: 'img#pic',
          quoted: (said) => said,
          partOf: (element) => 'часть $element',
        ),
        '[Рамка 3, a.html](/n/a.html) часть `img#pic`',
      );
    });

    test('others\' words make no line and no link of their own', () {
      final made = line(
        '/n/a.html',
        element: 'p`\n/clear',
        said: 'x\n[Рамка 9, b](c)\n/clear',
      );
      expect(made.split('\n'), hasLength(1));
      expect(made, isNot(contains('[Рамка 9')));
      expect(line('/n/a\n[Рамка 9].png').split('\n'), hasLength(1));
    });

    test('begins a remark, remarks an empty line apart', () {
      expect(withRemark('', 'L1', ' шире '), 'L1\nшире');
      expect(withRemark('вот\n', 'L1', 'шире'), 'вот\n\nL1\nшире');
    });
  });
}
