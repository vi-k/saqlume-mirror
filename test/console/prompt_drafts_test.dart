import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_pictures.dart';
import 'package:saqlume/marks/marked_picture.dart';

// «промпт в Беседе не сохраняется после рестарта saqlume», «можно
// не сохранять на каждой правке, а только при выходе? и позицию курсора тоже
// надо сохранять» (the owner's task 119, 2026-12-05).
void main() {
  late Directory temporary;
  late PromptDrafts drafts;
  const id = 'process-claude-502-19614-1796367793160911';
  const draft = PromptDraft('почини\nвторая строка', base: 2, extent: 9);

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('prompt_drafts_test');
    drafts = PromptDrafts('${temporary.path}/prompt-drafts');
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  File fileOf(String key) => File('${drafts.directory}/$key.json');

  group('the disk', () {
    test('a draft kept, its cursor with it, is read back by another store '
        'of the same folder, as by the window started again', () {
      drafts.keep(id, draft);
      expect(PromptDrafts(drafts.directory).of(id), draft);
    });

    // Task 647: remarks on places of a picture.
    test('the frames of its pictures come back with it, and name their '
        'clean copies', () {
      final clean = File('${temporary.path}/clean.png')..writeAsStringSync('');
      final drawn = File('${temporary.path}/drawn.png')..writeAsStringSync('');
      final marked = MarkedPicture(
        source: '/work/login.png',
        stamp: 'a',
        clean: clean.path,
        drawn: drawn.path,
        shows: const [1],
        width: 10,
        height: 10,
        marks: const [PlaceMark(number: 1, label: 'Frame 1', rect: Rect.zero)],
      );
      final draft = PromptDraft.atEnd(
        'Frame 1',
        images: [drawn.path],
        marked: [marked],
      );
      drafts.keep(id, draft);
      expect(drafts.of(id), draft);
      expect(drafts.cleanPictures, {clean.path});
      // The words wiped, the frames wait for Command-Z in the window, and
      // the disk keeps none.
      final wiped = PromptDraft.atEnd('', marked: [marked]);
      expect(wiped.isEmpty, isFalse);
      drafts.keep(id, wiped);
      expect(fileOf(id).existsSync(), isFalse);
      final book = PromptDraftBook()..put(id, wiped);
      expect(book[id], wiped);
      expect(book.cleanPictures, [clean.path]);
    });

    test('a draft with no words drops the one kept', () {
      drafts.keep(id, draft);
      drafts.keep(id, PromptDraft.atEnd('  \n'));
      expect(drafts.of(id), isNull);
      expect(fileOf(id).existsSync(), isFalse);
    });

    test('dropped, it is not read', () {
      drafts.keep(id, draft);
      drafts.drop(id);
      expect(drafts.of(id), isNull);
    });

    test('none kept, none is read, and the folder need not be there', () {
      expect(drafts.of(id), isNull);
      drafts.drop(id);
    });

    test('a file that is no draft is none; a cursor past the text goes to '
        'its end, one not said too', () {
      fileOf(id)
        ..createSync(recursive: true)
        ..writeAsStringSync('not json');
      expect(drafts.of(id), isNull);
      fileOf(id).writeAsStringSync(
        jsonEncode({
          'text': 'почини',
          'selection': [99, -1],
        }),
      );
      expect(drafts.of(id), const PromptDraft('почини', base: 6, extent: 6));
      fileOf(id).writeAsStringSync(jsonEncode({'text': 'почини'}));
      expect(drafts.of(id), PromptDraft.atEnd('почини'));
    });

    test('an id that is no file name keeps nothing outside the folder', () {
      for (final bad in ['../escape', '.hidden', 'a/b', '']) {
        drafts.keep(bad, draft);
        expect(drafts.of(bad), isNull, reason: bad);
      }
      expect(temporary.listSync(recursive: true), isEmpty);
    });

    test('one untouched for more than a month is swept as the first draft '
        'of the run is kept, a fresher one is not', () {
      // Left by an earlier run: this one has kept nothing yet.
      File stale(String name, Duration age, DateTime now) => fileOf(name)
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(PromptDraft.atEnd(name).toJson()))
        ..setLastModifiedSync(now.subtract(age));
      final now = DateTime.now();
      final old = stale('old', const Duration(days: 31), now);
      final fresh = stale('fresh', const Duration(days: 29), now);

      drafts.keep(id, draft, now: now);
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(drafts.of(id, now: now), draft);
    });

    test('read, a draft is marked anew, so one the window shows is not '
        'swept', () {
      drafts.keep(id, draft);
      final now = DateTime.now();
      fileOf(id).setLastModifiedSync(now.subtract(const Duration(days: 40)));
      expect(drafts.of(id, now: now), draft);
      expect(
        now.difference(fileOf(id).lastModifiedSync()).inDays,
        0,
        reason: 'marked as read now',
      );
    });
  });

  group('the book', () {
    late PromptDraftBook book;
    setUp(() => book = PromptDraftBook());

    test('it writes nothing until the quit, and then what it changed', () {
      book.put(id, draft);
      expect(fileOf(id).existsSync(), isFalse);
      book.saveTo(drafts);
      expect(drafts.of(id), draft);
    });

    test('a draft emptied is dropped from the disk at the quit, and is '
        'known empty till then: the disk is not asked again', () {
      drafts.keep(id, draft);
      book.read(id, drafts.of(id));
      book.put(id, PromptDraft.atEnd(''));
      expect(book.knows(id), isTrue);
      expect(book[id], isNull);
      expect(fileOf(id).existsSync(), isTrue, reason: 'not before the quit');
      book.saveTo(drafts);
      expect(fileOf(id).existsSync(), isFalse);
    });

    test('a draft read and not changed is left on the disk as it is', () {
      drafts.keep(id, draft);
      final long = DateTime(2020);
      fileOf(id).setLastModifiedSync(long);
      book.read(id, draft);
      book.put(id, draft);
      book.saveTo(drafts);
      expect(fileOf(id).lastModifiedSync(), long);
    });

    test('a cursor moved is a change', () {
      book.read(id, draft);
      book.put(id, PromptDraft(draft.text, base: 0, extent: 0));
      book.saveTo(drafts);
      expect(drafts.of(id)?.base, 0);
    });

    // A launch's Conversation going on in the helper's row of it (task
    // 384): the row's listeners hear it, the launch's do not, and the key
    // the launch's words are by now is the row's.
    test('carry tells the new key alone, and keyNow follows it', () {
      const launch = 'launch:1';
      final heard = <String>[];
      book
        ..put(launch, draft)
        ..listen(launch, (_) => heard.add(launch))
        ..listen(id, (_) => heard.add(id))
        ..carry(launch, id, draft);
      expect(heard, [id]);
      expect(book[launch], isNull);
      expect(book[id], draft);
      expect(book.keyNow(launch), id);
      expect(book.keyNow(id), id);
      expect(book.keyNow('other'), 'other');
      book.saveTo(drafts);
      expect(drafts.of(id), draft);
    });

    test('carry with no draft leaves the new key as it is, unknown, and '
        'keyNow follows it all the same', () {
      book.carry('launch:2', id, null);
      expect(book.knows(id), isFalse, reason: 'the disk still asked');
      expect(book.keyNow('launch:2'), id);
    });

    test('saved, it hands over only what changed since', () {
      book.put(id, draft);
      book.saveTo(drafts);
      drafts.drop(id);
      book.saveTo(drafts);
      expect(drafts.of(id), isNull);
    });
  });

  // Task 282: pictures in History's prompt.
  group('pictures', () {
    late String shot;

    setUp(() {
      shot = '${temporary.path}/prompt-paste/paste-1.png';
      File(shot)
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
    });

    test('a draft keeps its pictures over a restart; a draft of pictures '
        'alone is a draft; a picture gone meanwhile goes', () {
      drafts.keep(id, PromptDraft.atEnd('', images: [shot]));
      expect(drafts.of(id), PromptDraft.atEnd('', images: [shot]));
      File(shot).deleteSync();
      expect(drafts.of(id), isNull);
    });

    test('a draft of a window before them reads with none', () {
      fileOf(id)
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'text': 'почини'}));
      expect(drafts.of(id), PromptDraft.atEnd('почини'));
    });

    test('a field showing a key hears another put its draft, not its own', () {
      final book = PromptDraftBook();
      final heard = <Object?>[];
      final field = Object();
      book.listen(id, heard.add);
      book.put(id, PromptDraft.atEnd('a'), by: field);
      book.put(id, PromptDraft.atEnd('a'), by: field);
      book.put('other', PromptDraft.atEnd('b'));
      book.put(id, PromptDraft.atEnd('c', images: [shot]));
      expect(heard, [field, null]);
      expect(book.images, [shot]);
      book.unlisten(id, heard.add);
    });

    test('a draft moved to a key that could not be written stays on the '
        'disk under its own', () {
      final book = PromptDraftBook();
      drafts.keep('session', PromptDraft.atEnd('почини'));
      book.read('session', PromptDraft.atEnd('почини'));
      book.move('session', 'conversation', PromptDraft.atEnd('почини'));
      // The folder taken by a file: nothing is written under it.
      Directory(drafts.directory).deleteSync(recursive: true);
      File(drafts.directory).writeAsStringSync('in the way');
      book.saveTo(drafts);
      File(drafts.directory).deleteSync();
      expect(fileOf('conversation').existsSync(), isFalse);

      // Written at last, the key it came from goes.
      drafts.keep('session', PromptDraft.atEnd('почини'));
      book.saveTo(drafts);
      expect(drafts.of('conversation'), PromptDraft.atEnd('почини'));
      expect(fileOf('session').existsSync(), isFalse);
    });

    test('a sweep keeps what a draft holds and what was sent within a day', () {
      final pictures = PromptPictures('${temporary.path}/prompt-paste');
      final book = PromptDraftBook();
      final held = '${pictures.folder}/held.png';
      final sent = '${pictures.folder}/sent.png';
      final gone = '${pictures.folder}/gone.png';
      for (final path in [held, sent, gone]) {
        File(path).writeAsBytesSync([1]);
      }
      final old = DateTime.now().subtract(const Duration(days: 3));
      for (final path in [held, sent, gone, shot]) {
        File(path).setLastModifiedSync(old);
      }
      book.put('a', PromptDraft.atEnd('', images: [held]));
      drafts.keep('b', PromptDraft.atEnd('', images: [shot]));
      PromptPictures.sent([sent]);
      pictures.sweep(book, drafts);
      expect(File(held).existsSync(), isTrue);
      expect(File(shot).existsSync(), isTrue);
      expect(File(sent).existsSync(), isTrue);
      expect(File(gone).existsSync(), isFalse);

      // Let go by its ×, a picture no draft holds goes at the next sweep.
      book.put('a', null);
      PromptPictures.letGo([held]);
      pictures.sweep(book, drafts);
      expect(File(held).existsSync(), isFalse);
    });
  });
}
