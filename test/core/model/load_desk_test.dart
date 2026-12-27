import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/load_pause.dart';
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

  Map<String, Object?> sessionRun({
    String key = '6000-1',
    Object? why = 'no_wrapper',
    Object? cores = 12.4,
  }) => {
    'kind': 'session_run',
    'key': key,
    'session': 'claude-1',
    'session_name': 'saqlume-150',
    'cwd': '/Users/me/development/my/saqlume',
    'command': ['flutter', 'test'],
    'since': '2026-08-20T00:00:00Z',
    'noticed_at': '2026-08-20T00:02:00Z',
    'cores': ?cores,
    'why': ?why,
    'told': true,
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

  test('why a free place is kept and who went beyond are read (task 570)', () {
    final plain = read(desk())!;
    expect(plain.busy, isNull);
    expect(plain.extra, 0);
    final got = read({
      ...desk(
        holders: [
          holder(),
          holder(token: 't3', place: 3)..['extra'] = true,
        ],
      ),
      'busy': {'cores': 9, 'of': 14},
    })!;
    expect(got.extra, 1);
    expect(got.holders.last.extra, isTrue);
    expect(
      got.busy,
      isA<LoadBusyCores>()
          .having((busy) => busy.cores, 'cores', 9)
          .having((busy) => busy.of, 'of', 14),
    );
    // The owner's hold is why no place is given then.
    expect(got.withHeld(true).busy, isNull);
    LoadBusy? busy(Object? json) => read({...desk(), 'busy': json})!.busy;
    expect(busy({'memory': true}), isA<LoadBusyMemory>());
    for (final odd in [
      {'heat': true},
      {'cores': 9},
      <String, Object?>{},
      7,
    ]) {
      expect(busy(odd), isNull, reason: '$odd');
    }
  });

  test('the runs that stand are read, and a press is laid over them '
      '(task 152)', () {
    final got = read({
      ...desk(holders: [holder()..['pausable'] = true]),
      'standing': [
        {
          'token': 's1',
          'cwd': '/p',
          'label': 'models',
          'command': ['scripts/models.sh'],
          'since': '2026-08-20T00:00:00Z',
          'stood_at': '2026-08-20T00:05:00Z',
          'by': ['on_battery', 'owner'],
          'stopping': false,
          'class': 'idle',
          'memory_mb': 4300,
        },
        {'token': 's2', 'by': <Object?>[]},
      ],
    })!;
    final run = got.standing.single;
    expect(run.key, 'run:s1');
    expect(run.by, [LoadPauseBy.owner, LoadPauseBy.onBattery]);
    expect(run.stoodAt, DateTime.utc(2026, 8, 20, 0, 5));
    expect(run.memoryMb, 4300);
    expect(run.idle, isTrue);
    expect(run.position, isNull);
    // It takes no place.
    expect(got.taken, 1);

    final pressed = got.pausing({'t1': true, 's1': false});
    expect(pressed.holders.single.pausing, isTrue);
    expect(pressed.standing.single.by, isEmpty);
    expect(pressed == got, isFalse);
    expect(pressed.pausing({'s1': true}).standing.single.by, [
      LoadPauseBy.owner,
    ]);
    expect(got.stopping({'s1'}).standing.single.stopping, isTrue);
    expect(got.withHeld(true).standing, got.standing);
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

  test('a session\'s run past the queue is read beside the places and '
      'takes none of them (task 150)', () {
    final got = read({
      ...desk(
        places: 3,
        holders: [
          {...holder(), 'cores': 6.9},
          holder(token: 't2', place: 2),
        ],
        outside: [
          {'place': 3},
          sessionRun(),
          sessionRun(key: '6100-1', why: 'sandbox', cores: 3),
          sessionRun(key: '6200-1', why: 'a_newer_reason'),
          sessionRun(key: '6300-1', why: null),
          sessionRun(key: '6400-1', cores: null),
          {...sessionRun(key: '6500-1'), 'command': 'flutter test'},
        ],
      ),
      'cpus': 14,
    })!;
    expect(got.cpus, 14);
    expect(got.holders.map((each) => each.cores), [6.9, null]);
    final runs = got.outside.whereType<LoadSessionRun>().toList();
    expect(runs.map((each) => each.key), [
      'session_run:6000-1',
      'session_run:6100-1',
      'session_run:6200-1',
    ]);
    expect(runs.map((each) => each.why), [
      LoadRunWhy.noWrapper,
      LoadRunWhy.sandbox,
      LoadRunWhy.notQueued,
    ]);
    final first = runs.first;
    expect(first.runKey, '6000-1');
    expect(first.place, isNull);
    expect(first.session, 'claude-1');
    expect(first.sessionName, 'saqlume-150');
    expect(first.cwd, '/Users/me/development/my/saqlume');
    expect(first.command, ['flutter', 'test']);
    expect(first.since, DateTime.utc(2026, 8, 20));
    expect(first.noticedAt, DateTime.utc(2026, 8, 20, 0, 2));
    expect(first.cores, 12.4);
    expect(first.told, isTrue);
    expect(runs[1].cores, 3.0);
    expect(got.bypassing, 3);
    expect(got.taken, 3, reason: 'two holders and one place');
    expect(got.free, 0);
  });

  test('a desk of an older helper has no cores and no runs past it', () {
    final got = read(desk())!;
    expect(got.cpus, isNull);
    expect(got.holders.single.cores, isNull);
    expect(got.bypassing, 0);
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
    expect(one, isNot(read({...desk(), 'cpus': 14})));
    expect(
      one,
      isNot(
        read(
          desk(
            holders: [
              {...holder(), 'cores': 1.5},
            ],
          ),
        ),
      ),
    );
    expect(
      read(desk(outside: [sessionRun()])),
      read(desk(outside: [sessionRun()])),
    );
    expect(
      read(desk(outside: [sessionRun()])),
      isNot(read(desk(outside: [sessionRun(cores: 2)]))),
    );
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
    final measured = read({
      ...desk(
        holders: [
          {...holder(), 'cores': 6.9},
        ],
        outside: [sessionRun()],
      ),
      'cpus': 14,
    })!;
    expect(measured.withHeld(true).cpus, 14);
    expect(measured.withHeld(true).outside, measured.outside);
    expect(measured.stopping({'t1'}).cpus, 14);
    expect(measured.stopping({'t1'}).holders.single.cores, 6.9);
    final stopping = one.stopping({'t1'});
    expect(stopping.holders.single.stopping, isTrue);
    expect(stopping.holders.single.token, 't1');
    expect(stopping.waiting, one.waiting);
  });

  test('a press on the order or a stop keeps why no place is given, and who '
      'went beyond', () {
    final one = read({
      ...desk(holders: [holder()..['extra'] = true]),
      'busy': {'cores': 9, 'of': 14},
    })!;
    for (final pressed in [
      one.ordered(['w1']),
      one.stopping({'t1'}),
      one.pausing({'t1': true}),
    ]) {
      expect(pressed.busy, const LoadBusyCores(9, 14));
      expect(pressed.extra, 1);
    }
    expect(one.withHeld(false).busy, isNotNull);
  });

  test('desks that differ in why no place is given, who went beyond or whose '
      'session it is are not equal', () {
    Map<String, Object?> busy(int cores) => {
      ...desk(),
      'busy': {'cores': cores, 'of': 14},
    };
    expect(read(busy(9)), read(busy(9)));
    expect(read(busy(9)), isNot(read(busy(10))));
    expect(read(busy(9)), isNot(read(desk())));
    expect(
      read(desk(holders: [holder()])),
      isNot(read(desk(holders: [holder()..['extra'] = true]))),
    );
    final foreign = read(
      desk(
        holders: [holder()..['foreign'] = true],
        waiting: [waiter()..['foreign'] = true],
      ),
    )!;
    expect(foreign.holders.single.foreign, isTrue);
    expect(foreign.stopping({'t1'}).holders.single.foreign, isTrue);
    expect(foreign.ordered(['w1']).waiting.single.foreign, isTrue);
    expect(foreign, isNot(read(desk(waiting: [waiter()..['foreign'] = true]))));
    expect(foreign, isNot(read(desk(holders: [holder()..['foreign'] = true]))));
  });

  group('the order of the waiting (task 526)', () {
    /// A letter a run: small may go and are of the default class, capital
    /// are idle, and after «|» stand those passed by.
    LoadDesk line(String order, {bool reorders = true}) {
      final (free, passed) = switch (order.split('|')) {
        [final free, final passed] => (free, passed),
        _ => (order, ''),
      };
      return read({
        ...desk(
          waiting: [
            for (final (at, token) in (free + passed).split('').indexed)
              {
                ...waiter(token: token, position: at + 1),
                if (token != token.toLowerCase()) 'class': 'idle',
                if (at >= free.length) 'passed_by': true,
              },
          ],
        ),
        if (reorders) 'orders': 0,
      })!;
    }

    String tokens(LoadDesk desk) => desk.queue.map((w) => w.token).join();

    test('those named deal their places among themselves', () {
      final one = line('abcd');
      expect(tokens(one.ordered(['c', 'gone', 'a'])), 'cbad');
      expect(one.ordered(['c', 'a']).holders, one.holders);
      expect(one.ordered(['c', 'a']).orders, 0);
      expect(one.ordered(['a', 'b', 'd']), same(one));
      expect(one.ordered(const []), same(one));
    });

    test('nobody passes from one group into another', () {
      expect(
        tokens(line('abIJ|cK').ordered(['K', 'c', 'J', 'I', 'b', 'a'])),
        'baJIcK',
      );
    });

    test('a neighbour is the next of the same group', () {
      final one = line('abI|c');
      expect(one.neighbour('b', up: true)!.token, 'a');
      expect(one.neighbour('a', up: false)!.token, 'b');
      expect(one.neighbour('a', up: true), isNull);
      expect(one.neighbour('b', up: false), isNull);
      expect(one.neighbour('I', up: true), isNull);
      expect(one.neighbour('c', up: true), isNull);
      expect(one.neighbour('t1', up: true), isNull);
      expect(
        line('ab', reorders: false).neighbour('b', up: true),
        isNull,
        reason: 'a helper before the task takes no order',
      );
    });

    test('desks that differ in it are not equal', () {
      expect(line('ab'), isNot(line('ab', reorders: false)));
      expect(line('ab'), isNot(line('a|b')));
      expect(line('a|b'), line('a|b'));
      expect(line('a|b').hashCode, line('a|b').hashCode);
    });
  });
}
