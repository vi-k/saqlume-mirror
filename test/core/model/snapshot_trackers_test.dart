import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The tracker revisions as the snapshot carries them, by the main checkout's
/// path. A helper that predates the tracker sends none.
void main() {
  test('trackers are read as a revision per project', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['trackers'] = [
          {'project': '/Users/owner/dev/app', 'revision': 4},
          {'project': '/Users/owner/dev/other', 'revision': 0},
        ],
    );

    expect(snapshot.trackers, {
      '/Users/owner/dev/app': 4,
      '/Users/owner/dev/other': 0,
    });
  });

  test('a snapshot without trackers reads as none', () {
    expect(Snapshot.fromJson(snapshotJson()).trackers, isEmpty);
  });

  test('a tracker this build cannot read is left out', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['trackers'] = [
          {'project': '/a', 'revision': 'x'},
          {'revision': 2},
          'junk',
          {'project': '/b', 'revision': 2},
        ],
    );

    expect(snapshot.trackers, {'/b': 2});
  });

  // Task 452: how often a task's work was parted, by project.
  test('the count of boundaries is read beside the revision', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['trackers'] = [
          {'project': '/a', 'revision': 4, 'changes': 2},
          {'project': '/b', 'revision': 2},
        ],
    );
    expect(snapshot.taskChanges, {'/a': 2});
    expect(Snapshot.fromJson(snapshotJson()).taskChanges, isEmpty);
  });

  // Task 530: a word for a session moves no revision.
  test('the mark of the words for sessions is read beside the revision', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['trackers'] = [
          {'project': '/a', 'revision': 4, 'words': 1798},
          {'project': '/b', 'revision': 2},
        ],
    );
    expect(snapshot.sessionWords, {'/a': 1798});
    expect(Snapshot.fromJson(snapshotJson()).sessionWords, isEmpty);
  });

  // Task 426: the routines of a number the helper moved apart, by project.
  test('the routines moved apart are read as a key per number', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['trackers'] = [
          {
            'project': '/a',
            'revision': 4,
            'moved_routines': {'319': 'whats-new', 'x': 'junk', '0': 'zero'},
          },
          {'project': '/b', 'revision': 2},
          // A project the window has not asked about: its map alone.
          {
            'project': '/c',
            'moved_routines': {'84': 'mail'},
          },
        ],
    );

    expect(snapshot.trackers, {'/a': 4, '/b': 2});
    expect(snapshot.movedRoutines, {
      '/a': {319: 'whats-new'},
      '/c': {84: 'mail'},
    });
    expect(Snapshot.fromJson(snapshotJson()).movedRoutines, isEmpty);
  });
}
