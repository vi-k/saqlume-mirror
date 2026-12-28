import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/core/model/window_values.dart';

import '../support/task_changes_fakes.dart';

void main() {
  late FakeChanges helper;

  setUp(() => helper = FakeChanges());

  /// A case under a book in sight, its first answer read.
  void bookCase(
    String name,
    void Function(FakeAsync async, TaskChangesBook book) body, {
    ChangesSpot spot = const ChangesSpot(),
    void Function(FakeChanges helper)? before,
  }) => test(name, () {
    fakeAsync((async) {
      before?.call(helper);
      final book = helper.book(spot: spot)..attend();
      async.flushMicrotasks();
      body(async, book);
      book
        ..leave()
        ..dispose();
      async.flushMicrotasks();
      expect(helper.watches.values.every((watch) => !watch.hasListener), true);
    });
  });

  bookCase('shows the whole task, its documents first, the first file at its '
      'first edit', (async, book) {
    expect(book.choice, const ChangesWhole());
    expect(
      [for (final file in book.files!) file.key],
      ['task:design.md', 'lib/a.dart', 'lib/b.dart'],
    );
    expect(book.shown!.file.key, 'task:design.md');
    expect(book.shown!.base, '');
    expect(book.shown!.document!.text, 'text of d2\n');
    expect(book.change!.index, 0);
    expect(helper.asked, ['1-null@0']);
  });

  bookCase(
    'with no copy at work a file is of the main copy of its repository',
    (async, book) {
      expect(book.shown!.document!.path, '/project/design.md');
      book.open(book.files![1]);
      async.flushMicrotasks();
      expect(book.shown!.document!.path, '/repository/lib/a.dart');
    },
    before: (helper) => helper.summary = {...summaryJson(), 'copy': null},
  );

  bookCase(
    'what the helper knew is shown while it works out the answer, '
    'which takes its place',
    (async, book) {
      expect(helper.summaries, 1);
      expect(book.isKept, true);
      expect(book.changes!.stretches, hasLength(1));
      expect(book.shown!.file.key, 'lib/a.dart');
      helper.rows['1-null'] = [
        changedFile('lib/new.dart', now: 'c1'),
        changedFile('lib/a.dart', old: 'a1', now: 'a3'),
      ];
      var told = 0;
      book.addListener(() => told++);
      helper.working!.complete();
      async.flushMicrotasks();
      expect(told, greaterThan(0));
      expect(book.isKept, false);
      expect(book.changes!.stretches, hasLength(greaterThan(1)));
      expect(book.files, hasLength(2));
      // The reader's file stays, as it is now.
      expect(book.shown!.file.key, 'lib/a.dart');
      expect(book.shown!.document!.text, 'text of a3\n');
    },
    before: (helper) {
      helper
        ..working = Completer()
        ..kept = {
          ...summaryJson(),
          'stretches': [(summaryJson()['stretches']! as List<Object?>).first],
        }
        ..rows['1-null'] = [changedFile('lib/a.dart', old: 'a1', now: 'a2')];
    },
  );

  bookCase(
    'what the helper knew is not shown in place of the part the tab '
    'was left at',
    (async, book) {
      expect(book.changes, isNull);
      expect(book.choice, const ChangesStretches(77, 77));
    },
    spot: const ChangesSpot(choice: ChangesStretches(77, 77)),
    before: (helper) {
      helper
        ..working = Completer()
        ..kept = summaryJson();
    },
  );

  bookCase(
    'an answer that failed is said over what the helper knew',
    (async, book) {
      expect(book.problem, isNull);
      helper
        ..failure = StateError('git')
        ..working!.complete();
      async.flushMicrotasks();
      expect(book.isKept, true);
      expect(book.files, isNotEmpty);
      expect(book.problem, isA<StateError>());
    },
    before: (helper) {
      helper
        ..kept = summaryJson()
        ..working = Completer();
    },
  );

  bookCase('a list of several pages is read whole', (async, book) {
    expect(book.files, hasLength(3));
    expect(helper.asked, ['1-null@0', '1-null@2']);
  }, before: (helper) => helper.page = 2);

  bookCase('a stretch chosen, and with Shift the stretches up to another', (
    async,
    book,
  ) {
    book.choose(const ChangesStretches(2, 2));
    async.flushMicrotasks();
    expect(helper.asked.last, '2-3@0');
    book.chooseUpTo(3);
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(2, 3));
    expect(helper.asked.last, '2-null@0');
    book.chooseUpTo(1);
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(1, 3));
    // Between two boundaries kept nothing changes: not asked twice.
    final asked = helper.asked.length;
    book.choose(const ChangesStretches(2, 2));
    async.flushMicrotasks();
    expect(helper.asked, hasLength(asked));
    book.choose(const ChangesUncommitted());
    async.flushMicrotasks();
    expect(helper.asked.last, 'uncommitted@0');
  });

  bookCase('the answer to what was chosen before is dropped', (async, book) {
    final late = Completer<void>();
    helper.holding = late.future;
    book.choose(const ChangesStretches(1, 1));
    async.flushMicrotasks();
    helper.holding = null;
    helper.rows['2-3'] = [changedFile('only')];
    book.choose(const ChangesStretches(2, 2));
    async.flushMicrotasks();
    late.complete();
    async.flushMicrotasks();
    expect([for (final file in book.files!) file.path], ['only']);
  });

  bookCase('the edits go from file to file', (async, book) {
    book.changesSeen(2, 0);
    book.step(forward: true);
    expect(book.change!.index, 1);
    book.changesSeen(2, 1);
    book.step(forward: true);
    async.flushMicrotasks();
    expect(book.shown!.file.key, 'lib/a.dart');
    expect(book.change!.index, 0);
    book.changesSeen(1, 0);
    book.step(forward: false);
    async.flushMicrotasks();
    expect(book.shown!.file.key, 'task:design.md');
    expect(book.change!.index, -1, reason: 'its last');
    book.changesSeen(2, 0);
    expect(book.canStep(forward: false), isFalse);
    book.open(book.files!.last);
    async.flushMicrotasks();
    book.changesSeen(0, -1);
    expect(book.canStep(forward: true), isFalse);
  });

  bookCase('the copy changed is asked of once it settles, and no more often '
      'than it answers', (async, book) {
    final asked = helper.summaries;
    book
      ..changesSeen(2, 1)
      ..placed(7);
    final change = book.change;
    helper.rows['1-null'] = [changedFile('lib/a.dart', now: 'a3')];
    for (var i = 0; i < 5; i++) {
      helper.watches['/copy']!.add('/copy/lib/a.dart');
    }
    async.elapse(const Duration(milliseconds: 900));
    expect(helper.summaries, asked);
    async.elapse(const Duration(seconds: 2));
    expect(helper.summaries, asked + 1);
    // The file open left the list: it stays, and is said to be gone.
    expect(book.gone, isTrue);
    expect(book.shown!.file.key, 'task:design.md');
    expect(book.change, change);
    expect(book.spot.place, 7);
    helper.watches['/copy']!.add('/copy/lib/a.dart');
    // Settled at 3.9 s, but asked at 2 s last: not before 4 s.
    async.elapse(const Duration(milliseconds: 1050));
    expect(helper.summaries, asked + 1);
    async.elapse(const Duration(milliseconds: 100));
    expect(helper.summaries, asked + 2);
  });

  bookCase("git's own files say nothing, its index does", (async, book) {
    final asked = helper.summaries;
    for (final path in [
      '/copy/.git/objects/ab/cd',
      '/copy/.git/index.lock',
      '/copy/.git/worktrees/other/HEAD',
      '/copy/.claude/worktrees/other/lib/a.dart',
    ]) {
      helper.watches['/copy']!.add(path);
    }
    async.elapse(const Duration(seconds: 9));
    expect(helper.summaries, asked);
    helper.watches['/copy']!.add('/copy/.git/index');
    async.elapse(const Duration(seconds: 9));
    expect(helper.summaries, asked + 1);
  });

  bookCase('the file open changed keeps its place and its edit', (async, book) {
    book.open(book.files![1]);
    async.flushMicrotasks();
    book.placed(5);
    final change = book.change;
    helper.rows['1-null'] = [changedFile('lib/a.dart', now: 'a9')];
    helper.moved();
    async.elapse(const Duration(seconds: 5));
    expect(book.shown!.document!.text, 'text of a9\n');
    expect((book.change, book.spot.place, book.gone), (change, 5, false));
  });

  bookCase('a boundary more, told by the snapshot, is asked of; the part '
      'chosen stays by what it is', (async, book) {
    book.choose(const ChangesStretches(3, 3));
    async.flushMicrotasks();
    helper.summary = summaryJson(boundaries: 4);
    helper.moved();
    async.elapse(const Duration(seconds: 5));
    expect(book.changes!.stretches, hasLength(4));
    expect(book.choice, const ChangesStretches(3, 3));
    expect(helper.asked.last, '3-4@0');
  });

  bookCase('the helper gone leaves what was read; back, it is asked at once', (
    async,
    book,
  ) {
    final asked = helper.summaries;
    helper.connection(on: false);
    helper.watches['/copy']!.add('/copy/lib/a.dart');
    async.elapse(const Duration(seconds: 9));
    expect(helper.summaries, asked);
    expect(book.files, isNotEmpty);
    helper.connection(on: true);
    async.flushMicrotasks();
    expect(helper.summaries, asked + 1);
  });

  bookCase('a refusal is said and passes', (async, book) {
    helper.failure = StateError('no');
    helper.moved();
    async.elapse(const Duration(seconds: 5));
    expect(book.problem, isA<StateError>());
    expect(book.files, isNotEmpty);
    helper.failure = null;
    book.retry();
    async.flushMicrotasks();
    expect(book.problem, isNull);
  });

  bookCase(
    'a picture is given by its bytes, a side it is not on none',
    (async, book) {
      ShownChange shown(String path) {
        book.open(book.files!.firstWhere((file) => file.path == path));
        async.flushMicrotasks();
        return book.shown!;
      }

      expect(shown('a.png').picture!.old, [1]);
      expect(shown('a.png').picture!.now, [2, 2]);
      expect(shown('new.JPG').picture!.old, isNull);
      expect(shown('gone.gif').picture!.now, isNull);
      expect(shown('lost.png').gap, ChangeGap.unread);
      expect(shown('lost.png').picture, isNull);
    },
    before: (helper) {
      helper.rows['1-null'] = [
        changedFile('a.png', old: 'a1', now: 'a2')..['binary'] = true,
        changedFile('new.JPG', status: 'added')..['binary'] = true,
        changedFile('gone.gif', status: 'deleted', old: 'a1')..remove('new'),
        changedFile('lost.png', old: 'a1', now: 'lost'),
      ];
      helper.texts.addAll({
        'a1': [1],
        'a2': [2, 2],
        'lost': null,
      });
    },
  );

  test('changes.text_limit: a file too large is read where it stands once the '
      'limit is raised, and one read before is held to a lower one', () {
    fakeAsync((async) {
      const mega = 1024 * 1024;
      helper.rows['1-null'] = [changedFile('big', now: 'big')];
      helper.texts['big'] = List.filled(9 * mega, 0x61);
      final values = ValueNotifier(const WindowValues());
      final book = helper.book(values: values)..attend();
      async.flushMicrotasks();
      expect(book.shown!.gap, ChangeGap.large);

      values.value = WindowValues.fromJson({'changes.text_limit': 10})!;
      async.flushMicrotasks();
      expect(book.shown!.gap, isNull);
      expect(book.shown!.document!.text, hasLength(9 * mega));

      values.value = const WindowValues();
      async.flushMicrotasks();
      expect(book.shown!.gap, isNull, reason: 'open already');
      final other = helper.book(values: values)..attend();
      async.flushMicrotasks();
      expect(other.shown!.gap, ChangeGap.large);
      for (final each in [book, other]) {
        each
          ..leave()
          ..dispose();
      }
      values.dispose();
      async.flushMicrotasks();
    });
  });

  bookCase(
    'what cannot be compared says why',
    (async, book) {
      ChangeGap? gapOf(String path) {
        book.open(book.files!.firstWhere((file) => file.path == path));
        async.flushMicrotasks();
        return book.shown!.gap;
      }

      expect(gapOf('large'), ChangeGap.large);
      expect(gapOf('picture'), ChangeGap.binary);
      expect(gapOf('bytes'), ChangeGap.binary);
      expect(gapOf('lost'), ChangeGap.unread);
      expect(gapOf('gone'), isNull);
      expect(book.shown!.document!.text, '');
    },
    before: (helper) {
      helper.rows['1-null'] = [
        changedFile('large')..['large'] = true,
        changedFile('picture')..['binary'] = true,
        changedFile('bytes', now: 'raw'),
        changedFile('lost', now: 'lost'),
        changedFile('gone', status: 'deleted')..remove('new'),
      ];
      helper.texts['raw'] = [0xff, 0x00, 0xfe];
      helper.texts['lost'] = null;
    },
  );

  bookCase('comes back where it was left', (async, book) {
    expect(book.choice, const ChangesStretches(2, 3));
    expect(book.shown!.file.key, 'lib/b.dart');
    expect(book.change, isNull, reason: 'the place kept is shown');
    expect(book.spot.place, 42);
    expect(ChangesSpot.parse(book.spot.written, place: 42).file, 'lib/b.dart');
  }, spot: ChangesSpot.parse('?part=2-3&file=lib%2Fb.dart', place: 42));

  bookCase('a part no more there gives way to the whole task', (async, book) {
    expect(book.choice, const ChangesWhole());
  }, spot: ChangesSpot.parse('?part=8-9'));

  bookCase('the part after an entry of the feed, a boundary of a moment ago '
      'too', (async, book) {
    book.choose(const ChangesNear.review(stage: 'design', round: 1));
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(2, 2));
    book.choose(
      ChangesNear.rework(edgeTime(3).add(const Duration(seconds: 40))),
    );
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(3, 3));

    helper.summary = summaryJson(boundaries: 4);
    book.choose(ChangesNear.rework(edgeTime(4)));
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(4, 4));
    expect(book.shown, isNotNull);

    // After the owner's comments, by their packet (task 382).
    helper.summary = summaryJson(boundaries: 6);
    book.choose(const ChangesNear.packet(3));
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(6, 6));
  });

  // The finding 6 of the code's review: the owner returned the task, and its
  // rounds are counted from the first again.
  bookCase(
    'of two rounds alike, the one begun before the result',
    (async, book) {
      ChangesChoice after(Duration late, int id) {
        book.choose(
          ChangesNear.review(
            stage: 'design',
            round: 1,
            at: edgeTime(id).add(late),
          ),
        );
        async.flushMicrotasks();
        return book.choice;
      }

      const late = Duration(minutes: 9);
      expect(after(late, 2), const ChangesStretches(2, 2));
      expect(after(late, 4), const ChangesStretches(4, 4));
      // The feed of old keeps minutes: the result seems to come first.
      expect(
        after(const Duration(seconds: -50), 4),
        const ChangesStretches(4, 4),
      );
    },
    before: (helper) {
      helper.summary = summaryJson(boundaries: 4);
      (helper.summary['stretches']! as List<Map<String, Object?>>).last
        ..['kind'] = 'review'
        ..['stage'] = 'design'
        ..['round'] = 1;
    },
  );

  // The finding 3 of the second review: the tab out of sight knows only the
  // round before the return.
  bookCase('a round alike begun while the tab was out of sight', (async, book) {
    book.leave();
    final json = helper.summary = summaryJson(boundaries: 4);
    (json['stretches']! as List<Map<String, Object?>>).last
      ..['kind'] = 'review'
      ..['stage'] = 'design'
      ..['round'] = 1;
    final result = edgeTime(4).add(const Duration(minutes: 9));
    book
      ..choose(ChangesNear.review(stage: 'design', round: 1, at: result))
      ..attend();
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(4, 4));
    expect(book.shown, isNotNull);

    // In sight, and told of a change it did not ask of yet.
    helper
      ..summary = summaryJson(boundaries: 5)
      ..moved();
    ((helper.summary['stretches']! as List<Map<String, Object?>>).last)
      ..['stage'] = 'design'
      ..['round'] = 1;
    final next = edgeTime(5).add(const Duration(minutes: 9));
    book.choose(ChangesNear.review(stage: 'design', round: 1, at: next));
    async.flushMicrotasks();
    expect(book.choice, const ChangesStretches(5, 5));
  });

  // The finding 7 of the code's review.
  bookCase('a file read late is not shown in a part with no edits', (
    async,
    book,
  ) {
    final late = Completer<void>();
    helper.reading = late.future;
    book.open(book.files!.last);
    helper.rows['2-3'] = [];
    book.choose(const ChangesStretches(2, 2));
    async.flushMicrotasks();
    expect(book.shown, isNull);
    late.complete();
    async.flushMicrotasks();
    expect(book.shown, isNull);
  });

  bookCase('while a file is read the one open is not sent to its edit', (
    async,
    book,
  ) {
    final late = Completer<void>();
    helper.reading = late.future;
    book
      ..changesSeen(2, 0)
      ..placed(5)
      ..open(book.files!.last);
    expect(book.change, isNull);
    // The one still in sight says where it is.
    book
      ..changesSeen(2, 1)
      ..placed(70);
    expect(book.at.count, 0);
    expect(book.spot.place, isNull);
    late.complete();
    async.flushMicrotasks();
    expect(book.shown!.file.key, 'lib/b.dart');
    expect(book.change!.index, 0);
  });

  test('what is to be said of a part', () {
    final json = summaryJson();
    for (final (part, note) in [('uncommitted', 'shared'), ('total', 'cut')]) {
      json[part] = {...json[part]! as Map<String, Object?>, note: true};
    }
    final changes = TaskChanges.fromJson(json);
    expect(changes.notesOf(const ChangesUncommitted()), (
      shared: true,
      bare: false,
      joined: false,
      missed: false,
      cut: false,
    ));
    expect(changes.notesOf(const ChangesWhole()), (
      shared: false,
      bare: false,
      joined: false,
      missed: false,
      cut: true,
    ));
    expect(changes.notesOf(const ChangesStretches(3, 3)).cut, isFalse);
  });

  test('git gives a text from the store beside the project', () async {
    final room = Directory.systemTemp.createTempSync('saqlume-blob:');
    addTearDown(() => room.deleteSync(recursive: true));
    Future<String> git(List<String> args, {Map<String, String>? more}) async {
      final run = await Process.run(
        'git',
        args,
        workingDirectory: room.path,
        environment: more,
      );
      expect(run.exitCode, 0, reason: '${run.stderr}');
      return '${run.stdout}'.trim();
    }

    await git(['init', '-q']);
    final store = Directory('${room.path}/store')..createSync();
    final own = File('${room.path}/a')..writeAsStringSync('own\n');
    final kept = await git(
      ['hash-object', '-w', own.path],
      more: {'GIT_OBJECT_DIRECTORY': store.path},
    );
    own.writeAsStringSync("the project's\n");
    final project = await git(['hash-object', '-w', own.path]);
    final where = TaskChanges(
      repository: room.path,
      objects: store.path,
      alternates: '${room.path}/.git/objects',
    );
    expect(utf8.decode((await changesTextOfGit(where, kept))!), 'own\n');
    expect(
      utf8.decode((await changesTextOfGit(where, project))!),
      "the project's\n",
      reason: 'the path of the alternates has a colon',
    );
    expect(await changesTextOfGit(where, '0' * 40), isNull);
  });
}
