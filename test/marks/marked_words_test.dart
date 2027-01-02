import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/marks/mark_pictures.dart';
import 'package:saqlume/marks/marked_words.dart';

import '../support/mark_fixtures.dart';

// The owner's task 647, 2027-01-02: a remark on a place of a mock-up goes
// into the field as its line and words, its frame on the picture.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory room;
  late Map<String, MarkedWords> book;
  late List<String> letGo;
  late MarkedDrafts<String> drafts;
  late Uint8List picture;
  final line = (
    label: (int number) => 'Frame $number',
    quoted: (String said) => '“$said”',
    partOf: (String element) => 'part of $element',
  );

  MarkedDrafts<String> draftsOf({int? largest}) => MarkedDrafts(
    pictures: largest == null
        ? MarkPictures('${room.path}/marks')
        : MarkPictures('${room.path}/marks', largest: largest),
    into: '${room.path}/paste',
    most: 2,
    of: (key) => book[key],
    put: (key, words) => book[key] = words,
    letGo: letGo.add,
  );

  setUp(() async {
    room = Directory.systemTemp.createTempSync('saqlume-words-');
    book = {};
    letGo = [];
    drafts = draftsOf();
    picture = await pictureOf(100, 80);
  });
  tearDown(() => room.deleteSync(recursive: true));

  Future<MarkRefusal?> add(MarkRemark remark) => drafts.add('k', remark, line);
  void write(String text) => book['k'] = MarkedWords(
    text: text,
    images: book['k']!.images,
    marked: book['k']!.marked,
  );

  test('two remarks on a picture are two frames on one copy of it', () async {
    book['k'] = const MarkedWords(text: 'Look:', images: ['/p/own.png']);
    expect(await add(remarkOn(picture)), isNull);
    final one = book['k']!;
    expect(one.text, 'Look:\n\n[Frame 1, login.png](/work/login.png)\nbigger');
    expect(one.images, ['/p/own.png', one.marked.single.drawn]);
    expect(one.isStale, isFalse);

    expect(await add(remarkOn(picture, words: 'red')), isNull);
    final two = book['k']!;
    expect(
      two.text,
      endsWith('\n\n[Frame 2, login.png](/work/login.png)\nred'),
    );
    expect(two.marked.single.shows, [1, 2]);
    expect(two.images, ['/p/own.png', two.marked.single.drawn]);
    expect(letGo, [one.marked.single.drawn]);
  });

  test('the file written anew and each shot of a page are pictures of their '
      'own, and a full field takes no more', () async {
    expect(await add(remarkOn(picture, page: true)), isNull);
    expect(drafts.isFull('k'), isFalse);
    expect(await add(remarkOn(picture, page: true)), isNull);
    expect(book['k']!.images, hasLength(2));
    final full = book['k'];
    expect(drafts.isFull('k'), isTrue);
    expect(await add(remarkOn(picture)), MarkRefusal.pictures);
    expect(book['k'], full);

    book.clear();
    await add(remarkOn(picture));
    await add(remarkOn(await pictureOf(50, 50)));
    expect(book['k']!.images, hasLength(2));
    // One more frame on a picture there is no new picture.
    expect(drafts.isFull('k', source: '/work/login.png'), isFalse);
    expect(drafts.isFull('k', source: '/work/other.png'), isTrue);
    expect(await add(remarkOn(picture)), isNull);
    expect(book['k']!.images, hasLength(2));
  });

  test('a line wiped takes its frame, and brings it back', () async {
    await add(remarkOn(picture));
    await add(remarkOn(picture, words: 'red'));
    final both = book['k']!;
    write(both.text.split('\n').skip(3).join('\n'));
    await drafts.refresh('k');
    expect(book['k']!.marked.single.shows, [2]);
    write('');
    await drafts.refresh('k');
    expect(book['k']!.images, isEmpty);
    write(both.text);
    await drafts.refresh('k');
    expect(book['k']!.marked.single.shows, [1, 2]);
    expect(book['k']!.images, [book['k']!.marked.single.drawn]);
    // Numbers are not given twice.
    write('');
    await add(remarkOn(picture, words: 'new'));
    expect(book['k']!.text, startsWith('[Frame 3, '));
  });

  test('what is written while a picture is drawn is not lost', () async {
    await add(remarkOn(picture));
    final second = add(remarkOn(picture, words: 'red'));
    write('${book['k']!.text}\nmuch');
    expect(await second, isNull);
    expect(book['k']!.text, contains('bigger\nmuch\n\n[Frame 2'));
    expect(book['k']!.marked.single.shows, [1, 2]);

    final text = book['k']!.text;
    write('');
    final drawn = drafts.refresh('k');
    write(text.replaceFirst('[Frame 1', '[Frame one'));
    await drawn;
    expect(book['k']!.marked.single.shows, [2]);
  });

  test('a remark on its way is known of until it is there', () async {
    expect(drafts.coming('k'), isNull);
    final first = add(remarkOn(picture));
    final second = add(remarkOn(picture, words: 'red'));
    expect(drafts.coming('other'), isNull);
    await drafts.coming('k');
    expect(book['k']!.marked.single.shows, unorderedEquals([1, 2]));
    expect([await first, await second], [null, null]);
    expect(drafts.coming('k'), isNull);
    // One refused is no more on its way either.
    unawaited(add(remarkOn(Uint8List.fromList([1, 2]))));
    await drafts.coming('k');
    expect(drafts.coming('k'), isNull);
  });

  test('a command begun while the picture is drawn takes no remark', () async {
    await add(remarkOn(picture));
    final before = book['k']!.images;
    letGo.clear();
    final added = drafts.add(
      'k',
      remarkOn(picture, words: 'red'),
      line,
      refusal: () =>
          book['k']!.text.startsWith('/') ? MarkRefusal.command : null,
    );
    write('/compact');
    expect(await added, MarkRefusal.command);
    expect(book['k']!.text, '/compact');
    expect(book['k']!.images, before);
    expect(letGo, hasLength(1));
  });

  test('a line come back brings no picture past the most', () async {
    await add(remarkOn(picture));
    final text = book['k']!.text;
    write('');
    await drafts.refresh('k');
    book['k'] = MarkedWords(
      text: text,
      images: const ['/p/a.png', '/p/b.png'],
      marked: book['k']!.marked,
    );
    await drafts.refresh('k');
    expect(book['k']!.images, ['/p/a.png', '/p/b.png']);
    final settled = await drafts.settle(book['k']!);
    expect(settled.refusal, MarkRefusal.pictures);
    expect(settled.words, book['k']);
    // With room again, it comes.
    book['k'] = MarkedWords(
      text: text,
      images: const ['/p/a.png'],
      marked: book['k']!.marked,
    );
    await drafts.refresh('k');
    expect(book['k']!.images, hasLength(2));
  });

  test('a draft sent while its picture is drawn gets none', () async {
    await add(remarkOn(picture));
    await add(remarkOn(picture, words: 'red'));
    write(book['k']!.text.split('\n').skip(3).join('\n'));
    letGo.clear();
    final drawn = drafts.refresh('k');
    book.remove('k');
    await drawn;
    expect(book, isEmpty);
    expect(letGo, hasLength(1));
  });

  test('words taken to be sent get their frames, or say why not', () async {
    await add(remarkOn(picture));
    await add(remarkOn(picture, words: 'red'));
    write(book['k']!.text.split('\n').skip(3).join('\n'));
    final sent = book.remove('k')!;
    final settled = await drafts.settle(sent);
    expect(settled.refusal, isNull);
    expect(settled.words.marked.single.shows, [2]);
    expect(settled.words.images, [settled.words.marked.single.drawn]);
    expect(
      (await draftsOf(largest: 10).settle(sent)).refusal,
      MarkRefusal.tooLarge,
    );
    File(sent.marked.single.clean).deleteSync();
    final failed = await drafts.settle(sent);
    expect(failed.refusal, MarkRefusal.unwritten);
    expect(failed.words, sent);
  });

  test('a remark that cannot be drawn leaves the draft as it was', () async {
    drafts = draftsOf(largest: 10);
    expect(await add(remarkOn(picture)), MarkRefusal.tooLarge);
    expect(
      await add(remarkOn(Uint8List.fromList([1, 2]))),
      MarkRefusal.unwritten,
    );
    expect(book, isEmpty);
  });

  test('the × of a picture takes the lines of its frames', () async {
    await add(remarkOn(picture));
    await add(remarkOn(picture, source: '/work/b.png', words: 'red'));
    final both = book['k']!;
    final left = both.without(both.marked.first.drawn!);
    expect(left.text, 'bigger\n\n[Frame 2, b.png](/work/b.png)\nred');
    expect(left.images, [both.marked.last.drawn]);
    expect(left.isStale, isFalse);
    expect(both.without('/none'), both);
  });

  test('two drafts put together number their frames on', () async {
    await add(remarkOn(picture));
    final first = book.remove('k')!;
    await add(remarkOn(picture, words: 'red'));
    final joined = first.before(book['k']!, (a, b) => '$a\n$b');
    expect(joined.text, contains('bigger\n[Frame 2, '));
    expect(joined.images, [first.marked.single.drawn]);
    book['k'] = joined;
    await drafts.refresh('k');
    expect(book['k']!.marked.single.shows, [1, 2]);
  });
}
