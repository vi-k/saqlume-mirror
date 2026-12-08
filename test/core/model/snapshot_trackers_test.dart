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
}
