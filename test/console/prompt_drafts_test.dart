import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/prompt_drafts.dart';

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

    test('saved, it hands over only what changed since', () {
      book.put(id, draft);
      book.saveTo(drafts);
      drafts.drop(id);
      book.saveTo(drafts);
      expect(drafts.of(id), isNull);
    });
  });
}
