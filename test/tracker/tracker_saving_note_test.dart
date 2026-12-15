import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_saving_note.dart';

final _t0 = DateTime.utc(2026, 12, 15, 10);

TrackerPushMark _push(String commit, int minutes) => TrackerPushMark(
  commit: commit,
  time: _t0.add(Duration(minutes: minutes)),
);

TrackerSavedShape _shape(
  TrackerSavingNote note, {
  TrackerPushMark? push,
  String head = 'h1',
  DateTime? firstUnsaved,
  DateTime? now,
}) => trackerSavedShape(
  trackerSavedMark(note, push: push),
  head: head,
  firstUnsaved: firstUnsaved,
  now: now ?? _t0.add(const Duration(hours: 1)),
);

void main() {
  final a = trackerSavingTarget(['git@github.com:me/t.git'], 'main');
  final b = trackerSavingTarget(['git@github.com:me/other.git'], 'main');

  test('the target is a hash: no address, no token in it', () {
    final withToken = trackerSavingTarget([
      'https://me:ghp_secret@github.com/me/t.git',
    ], 'main');
    expect(withToken, hasLength(64));
    expect(withToken, isNot(contains('ghp_secret')));
    expect(withToken, isNot(contains('github')));
    expect(a, isNot(b));
    expect(trackerSavingTarget(['git@github.com:me/t.git'], 'other'), isNot(a));
  });

  test('a push from a terminal before the window ever looked counts', () {
    final note = TrackerSavingNote.lookingAt(
      null,
      target: a,
      push: _push('h1', 0),
    );
    expect(note.seen, isNull);
    expect(_shape(note, push: _push('h1', 0)), TrackerSavedShape.saved);
    expect(
      _shape(note, push: _push('h1', 0), head: 'h2'),
      TrackerSavedShape.fresh,
    );
  });

  test('nothing pushed and nothing saved is never', () {
    final note = TrackerSavingNote.lookingAt(null, target: a, push: null);
    expect(_shape(note), TrackerSavedShape.never);
  });

  test('a changed address drops every mark, until a push to the new one', () {
    final old = TrackerSavingNote(target: a).saved(_push('h1', 0));
    final before = _push('h1', 0);
    final note = TrackerSavingNote.lookingAt(old, target: b, push: before);
    expect(note.own, isNull);
    expect(note.seen, before);
    expect(_shape(note, push: before), TrackerSavedShape.never);
    // A session pushes to the new address.
    expect(_shape(note, push: _push('h1', 30)), TrackerSavedShape.saved);
  });

  test('the same address keeps the note as it is', () {
    final note = TrackerSavingNote(target: a).saved(_push('h1', 0));
    expect(
      TrackerSavingNote.lookingAt(note, target: a, push: _push('h0', -5)),
      same(note),
    );
  });

  test('a refusal outlives a restart, and a later push lifts it', () {
    final seen = _push('h0', -10);
    final refused = TrackerSavingNote(target: a)
        .saved(_push('h0', -10), seen: null)
        .refusedAt(seen: seen);
    expect(_shape(refused, push: seen), TrackerSavedShape.foreign);
    // As read back after the window was restarted.
    final reread = TrackerSavingNote.fromJson(refused.toJson())!;
    expect(reread, refused);
    expect(_shape(reread, push: seen), TrackerSavedShape.foreign);
    // A push from a terminal after the refusal.
    expect(_shape(reread, push: _push('h1', 5)), TrackerSavedShape.saved);
  });

  test(
    'an edit on the server over our history: the old save is not trusted',
    () {
      final saved = TrackerSavingNote(target: a).saved(_push('h1', 0));
      expect(_shape(saved), TrackerSavedShape.saved);
      // The fetch of the edit is no push: the reflog's last push is unchanged.
      final refused = saved.refusedAt(seen: null);
      expect(_shape(refused, head: 'h2'), TrackerSavedShape.foreign);
    },
  );

  test('a terminal that overtook a push of the window wins', () {
    final atStart = _push('h0', -10);
    // The terminal pushed h2 while the window pushed h1: the remote refused
    // the window's as no fast-forward.
    final refused = TrackerSavingNote(target: a).refusedAt(seen: atStart);
    expect(
      _shape(refused, push: _push('h2', 3), head: 'h2'),
      TrackerSavedShape.saved,
    );
    // The window's push went first and the terminal's after it.
    final saved = TrackerSavingNote(target: a)
        .saved(_push('h1', 2), seen: atStart);
    expect(
      _shape(saved, push: _push('h2', 3), head: 'h2'),
      TrackerSavedShape.saved,
    );
  });

  test('a push the window accounted for does not hide its own later mark', () {
    final atStart = _push('h0', -10);
    final saved = TrackerSavingNote(target: a)
        .saved(_push('h1', 2), seen: atStart);
    expect(_shape(saved, push: atStart), TrackerSavedShape.saved);
  });

  test('a fresh clone says never until a press saves', () {
    // A clone leaves no reflog of the remote branch.
    final note = TrackerSavingNote.lookingAt(null, target: a, push: null);
    expect(_shape(note), TrackerSavedShape.never);
    expect(_shape(note.saved(_push('h1', 1))), TrackerSavedShape.saved);
  });

  test('something new turns stale after a day, not on it', () {
    final note = TrackerSavingNote(target: a).saved(_push('h1', 0));
    final first = _t0.add(const Duration(minutes: 5));
    expect(
      _shape(
        note,
        head: 'h2',
        firstUnsaved: first,
        now: first.add(const Duration(days: 1)),
      ),
      TrackerSavedShape.fresh,
    );
    expect(
      _shape(
        note,
        head: 'h2',
        firstUnsaved: first,
        now: first.add(const Duration(days: 1, seconds: 1)),
      ),
      TrackerSavedShape.stale,
    );
    // An old save with nothing new since is no reminder.
    expect(
      _shape(note, now: _t0.add(const Duration(days: 9))),
      TrackerSavedShape.saved,
    );
  });

  group('the file', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('note'));
    tearDown(() => folder.deleteSync(recursive: true));

    test('is written whole and read back', () async {
      final file = File('${folder.path}/saqlume-saved.json');
      final note = TrackerSavingNote(target: a)
          .saved(_push('h1', 0), seen: _push('h0', -3));
      await note.write(file);
      expect(await TrackerSavingNote.read(file), note);
      expect(folder.listSync(), hasLength(1));
    });

    test('keeps the fields the design names', () {
      final note = TrackerSavingNote(target: a)
          .saved(_push('h1', 0), seen: _push('h0', -3));
      expect(note.toJson(), {
        'to': a,
        'seen': {'commit': 'h0', 'time': '2026-12-15T09:57:00.000Z'},
        'commit': 'h1',
        'time': '2026-12-15T10:00:00.000Z',
      });
      expect(TrackerSavingNote(target: a).refusedAt().toJson(), {
        'to': a,
        'refused': true,
      });
    });

    test('missing or broken reads as none', () async {
      final file = File('${folder.path}/saqlume-saved.json');
      expect(await TrackerSavingNote.read(file), isNull);
      file.writeAsStringSync('{"target": ');
      expect(await TrackerSavingNote.read(file), isNull);
      file.writeAsStringSync('[1]');
      expect(await TrackerSavingNote.read(file), isNull);
    });
  });
}
