import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The snapshot's load desk as the window reads it (task 151, R1, R19): a
/// soft reading, as `device_leases` has — a record this build cannot read is
/// left out and the rest of the desk stands.
void main() {
  Map<String, Object?> holder({
    String token = 't1',
    int place = 1,
    Object? heldSince = '2026-08-20T00:05:00Z',
  }) => {
    'token': token,
    'place': place,
    'session': 'claude-1',
    'session_name': 'saqlume-149',
    'cwd': '/Users/me/development/my/saqlume',
    'label': 'check.sh --fast',
    'command': ['scripts/check.sh', '--fast'],
    'since': '2026-08-20T00:00:00Z',
    'held_since': ?heldSince,
    'stopping': false,
  };

  Map<String, Object?> waiter({String token = 'w1', int position = 1}) => {
    'token': token,
    'position': position,
    'cwd': '/Users/me/development/my/denary',
    'label': 'tlc Queue',
    'command': ['tlc', 'Queue'],
    'since': '2026-08-20T00:10:00Z',
  };

  Map<String, Object?> desk({
    Object? held = false,
    Object? places = 2,
    List<Object?>? holders,
    List<Object?>? waiting,
    List<Object?> outside = const [],
  }) => {
    'held': ?held,
    'places': ?places,
    'share': {'cpus': 7, 'memory_mb': 16384},
    'files': true,
    'holders': holders ?? [holder()],
    'waiting': waiting ?? [waiter()],
    'outside': outside,
  };

  LoadDesk? read(Object? json) => LoadDesk.tryFromJson(json);

  test('a snapshot without the desk has none', () {
    final snapshot = Snapshot.fromJson(snapshotJson());
    expect(snapshot.loadDesk, isNull);
  });

  test('the snapshot reads its desk', () {
    final snapshot = Snapshot.fromJson(snapshotJson(loadDesk: desk()));
    final got = snapshot.loadDesk!;
    expect(got.held, isFalse);
    expect(got.places, 2);
    expect(got.share, const LoadShare(cpus: 7, memoryMb: 16384));
    expect(got.files, isTrue);
    final first = got.holders.single;
    expect(first.token, 't1');
    expect(first.key, 'run:t1');
    expect(first.place, 1);
    expect(first.session, 'claude-1');
    expect(first.sessionName, 'saqlume-149');
    expect(first.command, ['scripts/check.sh', '--fast']);
    expect(first.since, DateTime.utc(2026, 8, 20));
    expect(first.heldSince, DateTime.utc(2026, 8, 20, 0, 5));
    expect(first.stopping, isFalse);
    final next = got.waiting.single;
    expect(next.key, 'run:w1');
    expect(next.position, 1);
    expect(next.session, isNull);
    expect(next.sessionName, isNull);
    expect(got.taken, 1);
    expect(got.free, 1);
  });

  test('a desk without held or places is no desk', () {
    expect(read(desk(held: null)), isNull);
    expect(read(desk(places: null)), isNull);
    expect(read(desk(places: 0)), isNull);
    expect(read(desk(held: 'yes')), isNull);
    expect(read('desk'), isNull);
  });

  test('a record that cannot be read is left out, the rest stands', () {
    final got = read(
      desk(
        holders: [
          holder(token: 't1'),
          {'token': 't2', 'place': 'two'},
          'not a holder',
          holder(token: 't3', place: 2, heldSince: null),
        ],
        waiting: [
          {'position': 1},
          waiter(token: 'w2', position: 2),
        ],
      ),
    )!;
    expect(got.holders.map((each) => each.token), ['t1', 't3']);
    expect(got.holders.last.heldSince, isNull);
    expect(got.waiting.map((each) => each.token), ['w2']);
  });

  test('an outside place without a kind is a place; an unknown kind is '
      'left out', () {
    final got = read(
      desk(
        outside: [
          {'place': 2, 'label': 'hisbible check.sh'},
          {'place': 3},
          {'kind': 'tree', 'session': 'claude-1', 'cpus': 3},
          {'place': 'four'},
        ],
      ),
    )!;
    expect(got.outside, const [
      LoadTakenPlace(place: 2, label: 'hisbible check.sh'),
      LoadTakenPlace(place: 3),
    ]);
    expect(got.outside.first.key, 'outside:2');
    expect(got.taken, 3);
    expect(got.free, 0);
  });

  test('a field this build does not know is no hindrance', () {
    final got = read({
      ...desk(
        holders: [
          {...holder(), 'future_field': 7},
        ],
      ),
      'future_field': {'a': 1},
    })!;
    expect(got.holders.single.token, 't1');
  });

  test('a share that cannot be read is none, and the desk stands', () {
    final got = read({...desk(), 'share': 'half'})!;
    expect(got.share, isNull);
    expect(got.holders, hasLength(1));
  });

  test('equal desks are equal and hash alike', () {
    final one = read(desk())!;
    final two = read(desk())!;
    expect(one, two);
    expect(one.hashCode, two.hashCode);
    expect(one, isNot(read(desk(held: true))));
    expect(one, isNot(read(desk(holders: [holder(token: 'other')]))));
    expect(one, isNot(read(desk(waiting: []))));
    expect(
      one,
      isNot(
        read(
          desk(
            outside: [
              {'place': 2},
            ],
          ),
        ),
      ),
    );
  });

  test('the overlay of a hold and a stop keeps the rest', () {
    final one = read(desk())!;
    final held = one.withHeld(true);
    expect(held.held, isTrue);
    expect(held.holders, one.holders);
    final stopping = one.stopping({'t1'});
    expect(stopping.holders.single.stopping, isTrue);
    expect(stopping.holders.single.token, 't1');
    expect(stopping.waiting, one.waiting);
  });
}
