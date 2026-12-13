import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The sleeping holders of tracker items and those owed a wake, as the
/// snapshot carries them (task 277). A helper that predates them sends
/// neither, and the window does as it did.
void main() {
  test('sleeping sessions are read in lower case, as the live ones', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['sleeping_sessions'] = ['claude Conv-A', 7, 'codex thread-b'],
    );

    expect(snapshot.sleepingSessions, {'claude conv-a', 'codex thread-b'});
  });

  test('the holders owed a wake are read, an odd entry left out', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson()
        ..['tracker_owed'] = [
          {
            'holder': 'claude conv-a',
            'serial': 3,
            'job_id': 'bb0b8993',
            'cwd': '~/development/my/app',
          },
          {'holder': 'codex thread-b', 'serial': 1, 'thread_id': 'thread-b'},
          {'holder': 'claude conv-c'},
          {'holder': '', 'serial': 2},
          {'serial': 2},
          'junk',
        ],
    );

    expect(snapshot.trackerOwed, const [
      TrackerOwed(
        holder: 'claude conv-a',
        serial: 3,
        jobId: 'bb0b8993',
        cwd: '~/development/my/app',
      ),
      TrackerOwed(holder: 'codex thread-b', serial: 1, threadId: 'thread-b'),
    ]);
  });

  test('a snapshot without them has none', () {
    final snapshot = Snapshot.fromJson(snapshotJson());

    expect(snapshot.sleepingSessions, isEmpty);
    expect(snapshot.trackerOwed, isEmpty);
  });
}
