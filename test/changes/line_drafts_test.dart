import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/changes/line_comments.dart';
import 'package:saqlume/changes/line_drafts.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/tracker/tracker_drafts.dart';
import 'package:saqlume/tracker/tracker_model.dart';

final _place = LinePlace(
  file: 'a.dart',
  now: (blob: 'n1', from: 3, to: 4),
  code: const ['+one', '+two'],
  at: DateTime(2026, 12, 23, 12),
);

void main() {
  late Directory dir;
  late TrackerDrafts store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('line-drafts');
    store = TrackerDrafts('${dir.path}/tracker-drafts');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  LineDrafts open() => LineDrafts(store.lines('/project', 13));

  test('what is saved, and what is left in a field, is there after a '
      'restart', () {
    final drafts = open();
    final saved = drafts.begin(place: _place).id;
    drafts
      ..type(saved, '  Why two?\n')
      ..accept(saved)
      ..type(saved, 'Why two at once');
    final left = drafts.begin(comment: 7).id;
    drafts
      ..type(left, 'half a word')
      ..leave(left)
      ..save();

    final again = open();
    expect(again[saved]!.text, 'Why two?');
    expect(again[saved]!.inField, 'Why two at once');
    expect(again[saved]!.place, _place);
    expect(again.moreTo(7)!.ready, isFalse);
    expect(again.moreTo(7)!.inField, 'half a word');
    expect([for (final draft in again.ready) draft.id], [saved]);
    expect(LineDrafts(store.lines('/project', 14)).all, isEmpty);
  });

  test('they are written a moment after a change, with no word from the '
      'window', () {
    fakeAsync((async) {
      final drafts = open();
      final id = drafts.begin(place: _place).id;
      drafts
        ..type(id, 'typed')
        ..accept(id);
      expect(open().all, isEmpty);
      async.elapse(const Duration(milliseconds: 300));
      expect(open()[id]!.text, 'typed');
    });
  });

  test('one with no words goes as its field closes; one saved keeps its '
      'words', () {
    final drafts = open();
    final empty = drafts.begin(place: _place).id;
    drafts
      ..type(empty, ' \n')
      ..leave(empty);
    expect(drafts.all, isEmpty);
    final saved = drafts.begin(place: _place).id;
    drafts
      ..type(saved, 'words')
      ..accept(saved)
      ..type(saved, '')
      ..accept(saved);
    expect(drafts[saved]!.text, 'words');
    expect(drafts[saved]!.typed, isNull);
  });

  test('words longer than the helper takes are not saved, and are not '
      'lost', () {
    final drafts = open();
    final id = drafts.begin(place: _place).id;
    drafts.type(id, 'x' * (LineDrafts.longestWords + 1));
    expect(drafts.accept(id), isFalse);
    expect(drafts[id]!.ready, isFalse);
    expect(drafts[id]!.inField, hasLength(LineDrafts.longestWords + 1));
    drafts.type(id, 'x' * LineDrafts.longestWords);
    expect(drafts.accept(id), isTrue);
  });

  test('with none left their file goes', () {
    final drafts = open();
    final id = drafts.begin(place: _place).id;
    drafts
      ..type(id, 'words')
      ..accept(id)
      ..save();
    expect(Directory(store.directory).listSync(), hasLength(1));
    drafts
      ..remove(id)
      ..save();
    expect(Directory(store.directory).listSync(), isEmpty);
  });

  test('the sweep of old drafts leaves them, however old', () {
    final drafts = open();
    final id = drafts.begin(place: _place).id;
    drafts
      ..type(id, 'words')
      ..accept(id)
      ..save();
    store.keep('/project', TrackerNumber(1), const TrackerDraft(text: 'old'));
    final long = DateTime(2020);
    for (final file in Directory(store.directory).listSync()) {
      (file as File).setLastModifiedSync(long);
    }
    // The first draft kept in a run sweeps.
    TrackerDrafts.forgetSwept();
    TrackerDrafts(store.directory)
        .keep('/project', TrackerNumber(2), const TrackerDraft(text: 'new'));
    expect(store.of('/project', TrackerNumber(1)), isNull);
    expect(open()[id]!.text, 'words');
  });

  group('on the changes of a session (task 453)', () {
    LineDrafts written(
      String session,
      String record, {
      String of = '/project',
    }) {
      final drafts = LineDrafts(store.sessionLines(of, session, record));
      addTearDown(drafts.dispose);
      final id = drafts.begin(place: _place).id;
      return drafts
        ..type(id, 'words')
        ..accept(id)
        ..save();
    }

    test('they are found by their project, whatever became of the session', () {
      written('claude-s2', 'b2');
      written('codex-s1', 'a1');
      written('claude-s3', 'c3', of: '/other');
      open().begin(place: _place);
      expect(store.sessionsLines('/project'), [
        (session: 'codex-s1', record: 'a1'),
        (session: 'claude-s2', record: 'b2'),
      ]);
      expect(TrackerDrafts('${store.directory}/none').sessionsLines('/a'), []);
    });

    test('those untouched for thirty days go, and reading them is a touch', () {
      written('claude-s1', 'a1');
      written('claude-s2', 'b2');
      final now = DateTime.now();
      for (final file in Directory(store.directory).listSync()) {
        (file as File).setLastModifiedSync(now.subtract(TrackerDrafts.kept));
      }
      store.sessionLines('/project', 'claude-s2', 'b2').read();
      TrackerDrafts.forgetSwept();
      expect(
        store.sessionsLines('/project', now: now.add(const Duration(hours: 1))),
        [(session: 'claude-s2', record: 'b2')],
      );
      expect(Directory(store.directory).listSync(), hasLength(1));
    });

    test('the file of another session or project is not read as its own', () {
      written('claude-s1', 'a1');
      expect(store.sessionLines('/project', 'claude-s9', 'a1').read(), isNull);
      expect(store.sessionLines('/other', 'claude-s1', 'a1').read(), isNull);
      expect(
        store.sessionLines('/project', 'claude-s1', 'a1').read(),
        isNotNull,
      );
    });
  });

  group('a packet', () {
    late LineDrafts drafts;
    late String first, second;
    setUp(() {
      drafts = open();
      first = drafts.begin(place: _place).id;
      second = drafts.begin(comment: 7).id;
      drafts
        ..type(first, 'Why?')
        ..accept(first)
        ..type(second, 'More.')
        ..accept(second)
        ..words = 'All of them.';
    });

    LineComments sent(LinePack pack, {int number = 9}) => LineComments(
      packets: [LinePacket(number: 1, id: pack.id, at: DateTime(2026))],
      comments: [
        LineComment(
          number: number,
          id: first,
          place: _place,
          thread: const [LineSaid(packet: 1, text: 'Why?')],
        ),
      ],
    );

    test('is on the disk before it goes, and is the same after a restart', () {
      final pack = drafts.pack([first, second], returning: 'build');
      final again = open();
      expect(again.words, 'All of them.');
      expect(again.pending!.id, pack.id);
      expect(again.pack([first, second], returning: 'build').id, pack.id);
      expect(again.pack([first, second]).id, isNot(pack.id));
    });

    test('that got there takes its drafts and its words, and no others', () {
      final third = drafts.begin(place: _place).id;
      drafts
        ..type(third, 'And this?')
        ..accept(third);
      drafts.arrived(drafts.pack([first, second]));
      expect([for (final draft in drafts.all) draft.id], [third]);
      expect(drafts.words, isEmpty);
      drafts.save();
      expect(open().pending, isNull);
    });

    test('that went while its words changed leaves the new ones as more to '
        'the comment', () {
      final pack = drafts.pack([first, second]);
      drafts
        ..type(first, 'Why at all?')
        ..accept(first)
        ..words = 'Another word.'
        ..arrived(pack);
      expect(drafts[first]!.place, _place);
      expect(drafts.pending!.id, pack.id);

      drafts.reconcile(sent(pack), {1});
      expect(drafts.all.single.comment, 9);
      expect(drafts.all.single.text, 'Why at all?');
      expect(drafts.words, 'Another word.');
      expect(drafts.pending, isNull);
    });

    test('is looked for by its number in the feed too', () {
      final pack = drafts.pack([first, second]);
      drafts.reconcile(sent(pack), {});
      expect(drafts.all, hasLength(2));
      drafts.reconcile(sent(pack), {1});
      expect(drafts.all, isEmpty);
    });

    test('sent by a window that did not write so down is known by its '
        'comments', () {
      drafts.reconcile(
        LineComments(
          comments: sent(LinePack.tryFromJson({'id': 'x'})!).comments,
        ),
        {1},
      );
      expect([for (final draft in drafts.all) draft.id], [second]);
    });
  });
}
