import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/load_pause.dart';

import '../support/fake_helper.dart';
import '../support/snapshot_fixtures.dart';

/// The beats the controller asked for, in a case's hand: by period, so the
/// five seconds an answered press waits for its snapshot and the half minute
/// the runs' time moves by can be told apart.
final class _HandBeats {
  final List<({Duration period, void Function() tick})> _live = [];

  void Function() call(Duration period, void Function() tick) {
    final beat = (period: period, tick: tick);
    _live.add(beat);
    return () => _live.remove(beat);
  }

  int live(Duration period) =>
      _live.where((beat) => beat.period == period).length;

  void fire(Duration period) {
    for (final beat in [..._live]) {
      if (beat.period == period) beat.tick();
    }
  }
}

const _limit = AppController.leaseSnapshotLimit;
const _halfMinute = AppController.loadDeskBeatPeriod;

/// The owner's presses on the load desk (task 151, R10–R13): the window
/// shows what it expects at once, the helper's answer and snapshot confirm it
/// or take it back, and a refusal is said where he pressed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHelper helper;
  late _HandBeats beats;

  setUp(() {
    helper = FakeHelper();
    beats = _HandBeats();
  });

  Map<String, Object?> holder({
    String token = 't1',
    int place = 1,
    bool stopping = false,
  }) => {
    'token': token,
    'place': place,
    'cwd': '/Users/me/development/my/saqlume',
    'label': 'check.sh',
    'command': ['scripts/check.sh'],
    'since': '2026-08-20T00:00:00Z',
    'held_since': '2026-08-20T00:01:00Z',
    'stopping': stopping,
  };

  Map<String, Object?> desk({
    bool held = false,
    List<Map<String, Object?>> holders = const [],
    List<Map<String, Object?>> waiting = const [],
    List<Map<String, Object?>> standing = const [],
    int? orders = 0,
  }) => {
    'orders': ?orders,
    'held': held,
    'places': 2,
    'share': {'cpus': 7, 'memory_mb': 16384},
    'files': true,
    'holders': holders,
    'waiting': waiting,
    'outside': <Object?>[],
    'standing': standing,
  };

  Future<AppController> connected(
    Map<String, Object?>? shown, {
    bool disposedByTheCase = false,
  }) async {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: beats.call,
    );
    if (!disposedByTheCase) addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshotJson(loadDesk: shown));
    await pumpEventQueue();
    return controller;
  }

  Future<void> show(Map<String, Object?>? shown) async {
    helper.publish(snapshotJson(loadDesk: shown));
    await pumpEventQueue();
  }

  Map<String, Object?> standing({List<String> by = const ['owner']}) => {
    'token': 't1',
    'cwd': '/Users/me/development/my/saqlume',
    'label': 'check.sh',
    'command': ['scripts/check.sh'],
    'since': '2026-08-20T00:00:00Z',
    'stood_at': '2026-08-20T00:05:00Z',
    'by': by,
    'stopping': false,
  };

  group('pausing a run (task 152)', () {
    test('is shown at once, and the snapshot confirms it', () async {
      helper
        ..reply('pause_load_run', {'paused': true})
        ..hold('pause_load_run');
      final controller = await connected(desk(holders: [holder()]));

      final pressed = controller.pauseLoadRun('t1', paused: true);
      expect(controller.loadDesk!.holders.single.pausing, isTrue);
      expect(controller.loadPressUnderWay('t1'), isTrue);
      expect(helper.requests.last.type, 'pause_load_run');
      expect(helper.requests.last.payload, {'token': 't1', 'paused': true});

      helper.letGo('pause_load_run');
      await pressed;
      expect(controller.loadPressUnderWay('t1'), isFalse);
      // Answered, and the snapshot not in yet: still pausing on screen.
      expect(controller.loadDesk!.holders.single.pausing, isTrue);
      expect(beats.live(_limit), 1);

      await show(desk(standing: [standing()]));
      expect(beats.live(_limit), 0);
      expect(controller.loadDesk!.standing.single.by, hasLength(1));
      // Its time moves while it stands alone on the desk.
      expect(beats.live(_halfMinute), 1);
    });

    test('a run let go on waits for a place at once', () async {
      helper.reply('pause_load_run', {'paused': false});
      final controller = await connected(desk(standing: [standing()]));
      await controller.pauseLoadRun('t1', paused: false);
      expect(controller.loadDesk!.standing.single.by, isEmpty);
      // No snapshot showed it: the mark is taken back.
      beats.fire(_limit);
      expect(controller.loadDesk!.standing.single.by, hasLength(1));
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('a refusal takes the mark back and says so', () async {
      helper.refuse('pause_load_run', code: 'cannot_pause', message: 'no');
      final controller = await connected(desk(holders: [holder()]));
      await controller.pauseLoadRun('t1', paused: true);
      expect(controller.loadDesk!.holders.single.pausing, isFalse);
      expect(controller.loadDeskProblems, {
        't1': 'The run can\'t be paused: it goes on',
      });
    });

    test('a stop of a run that stands is shown on it', () async {
      helper.reply('stop_load_run', {
        'kill': false,
        'told': true,
        'signalled': 3,
      });
      final controller = await connected(desk(standing: [standing()]));
      await controller.stopLoadRun('t1', kill: false);
      expect(controller.loadDesk!.standing.single.stopping, isTrue);
      await show(desk());
      expect(controller.loadDesk!.standing, isEmpty);
      expect(beats.live(_limit), 0);
    });
  });

  // The same pause pressed in the task's tab, whose run the helper's summary
  // names (review of the pause of task 152).
  group('pausing a run from its task (task 152)', () {
    Map<String, Object?> shown({
      List<String>? by,
      String run = 'mail-3',
      Map<String, Object?>? loadDesk,
    }) => snapshotJson(loadDesk: loadDesk)
      ..['routine_tasks'] = [
        {
          'project': '/p',
          'key': 'mail',
          'title': 'Mail',
          'status': 'open',
          'runner': 'command',
          'phase': 'command',
          'run': run,
          'pausable': true,
          if (by != null) 'paused': {'by': by, 'since': '2026-08-20T00:05:00Z'},
        },
      ];
    Future<void> publish(Map<String, Object?> snapshot) async {
      helper.publish(snapshot);
      await pumpEventQueue();
    }

    test('is shown at once, and the snapshot confirms it', () async {
      helper
        ..reply('routine_pause_run', {'paused': true})
        ..hold('routine_pause_run');
      final controller = await connected(null);
      await publish(shown());

      final pressed = controller.routinePauseRun(
        '/p',
        'mail',
        'mail-3',
        paused: true,
      );
      expect(controller.routineTasks.single.paused?.by, [LoadPauseBy.owner]);
      // A snapshot taken before the press came through says nothing yet.
      await publish(shown());
      expect(controller.routineTasks.single.paused, isNotNull);

      helper.letGo('routine_pause_run');
      await pressed;
      expect(controller.routineTasks.single.paused, isNotNull);
      expect(beats.live(_limit), 1);

      await publish(shown(by: ['owner']));
      expect(beats.live(_limit), 0);
      // The snapshot speaks for itself now.
      await publish(shown());
      expect(controller.routineTasks.single.paused, isNull);
    });

    test('a refusal takes it back and reaches the caller', () async {
      helper.refuse('routine_pause_run', code: 'cannot_pause', message: 'no');
      final controller = await connected(null);
      await publish(shown());
      await expectLater(
        controller.routinePauseRun('/p', 'mail', 'mail-3', paused: true),
        throwsA(isA<HelperProtocolException>()),
      );
      expect(controller.routineTasks.single.paused, isNull);
    });

    test('let go on, it goes, or waits for a place under the queue', () async {
      helper.reply('routine_pause_run', {'paused': false});
      final controller = await connected(null);
      await publish(shown(by: ['owner']));
      await controller.routinePauseRun('/p', 'mail', 'mail-3', paused: false);
      expect(controller.routineTasks.single.paused, isNull);
      // No snapshot showed it: the mark is taken back.
      beats.fire(_limit);
      expect(controller.routineTasks.single.paused, isNotNull);

      await publish(
        shown(
          by: ['owner'],
          loadDesk: desk(
            standing: [
              {
                ...standing(),
                'routine': {
                  'project': '/p',
                  'key': 'mail',
                  'title': 'Mail',
                  'run': 'mail-3',
                },
              },
            ],
          ),
        ),
      );
      await controller.routinePauseRun('/p', 'mail', 'mail-3', paused: false);
      expect(controller.routineTasks.single.paused?.by, isEmpty);
    });

    test('a run gone takes its mark with it', () async {
      helper.reply('routine_pause_run', {'paused': true});
      final controller = await connected(null);
      await publish(shown());
      await controller.routinePauseRun('/p', 'mail', 'mail-3', paused: true);
      await publish(shown(run: 'mail-4'));
      expect(controller.routineTasks.single.paused, isNull);
      expect(beats.live(_limit), 0);
    });
  });

  group('moving a waiting run (task 526)', () {
    List<Map<String, Object?>> line(String order, {String idle = ''}) => [
      for (final (at, token) in order.split('').indexed)
        {
          'token': token,
          'position': at + 1,
          'cwd': '/w',
          'label': token,
          'command': <Object?>[],
          'since': '2026-08-20T00:00:00Z',
          if (idle.contains(token)) 'class': 'idle',
        },
    ];

    String shown(AppController controller) =>
        controller.loadDesk!.queue.map((waiter) => waiter.token).join();

    List<Object?> sent() => [
      for (final request in helper.requests)
        if (request.type == 'set_load_order')
          (request.payload['order']! as List<Object?>).join(),
    ];

    test('is shown at once, and the snapshot confirms it', () async {
      helper
        ..reply('set_load_order', {'changed': true, 'saved': true, 'orders': 1})
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('abc')));

      final pressed = controller.moveLoadRun('c', up: true);
      expect(shown(controller), 'acb');
      expect(controller.loadDesk!.queue.map((w) => w.position), [1, 2, 3]);
      expect(sent(), ['acb']);
      // The button stands where it is: the next press comes the same way.
      expect(controller.loadPressUnderWay('c'), isFalse);

      helper.letGo('set_load_order');
      await pressed;
      expect(shown(controller), 'acb');
      expect(beats.live(_limit), 1);
      await show(desk(waiting: line('acb'), orders: 1));
      expect(beats.live(_limit), 0);
      // The snapshot speaks for itself now, one that came since and all.
      await show(desk(waiting: line('abcd'), orders: 1));
      expect(shown(controller), 'abcd');
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('of presses made while one is on its way the last is sent', () async {
      helper
        ..reply('set_load_order', {'changed': true, 'saved': true, 'orders': 1})
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('abcde')));

      final pressed = controller.moveLoadRun('e', up: true);
      for (var press = 0; press < 5; press += 1) {
        await controller.moveLoadRun('e', up: true);
      }
      expect(shown(controller), 'eabcd');
      expect(sent(), ['abced']);
      helper.letGo('set_load_order');
      await pressed;
      expect(sent(), ['abced', 'eabcd']);
      expect(shown(controller), 'eabcd');
    });

    test('up and back at once: a snapshot from before does not swallow the '
        'second press', () async {
      helper
        ..reply('set_load_order', {'changed': true, 'saved': true, 'orders': 1})
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('ab')));

      final pressed = controller.moveLoadRun('b', up: true);
      await controller.moveLoadRun('b', up: false);
      expect(shown(controller), 'ab');
      await show(desk(waiting: line('ab')));
      helper.letGo('set_load_order');
      await pressed;
      expect(sent(), ['ba', 'ab']);
    });

    // The review of task 526: the order the answer finds in the last
    // snapshot is one from before both presses.
    test('up and back at once, the snapshots late: the rows do not jump to '
        'the order taken back', () async {
      helper
        ..replyInTurn('set_load_order', [
          {'changed': true, 'saved': true, 'orders': 1},
          {'changed': true, 'saved': true, 'orders': 2},
        ])
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('ab')));

      final pressed = controller.moveLoadRun('b', up: true);
      await controller.moveLoadRun('b', up: false);
      helper.letGo('set_load_order');
      await pressed;
      expect(sent(), ['ba', 'ab']);
      await show(desk(waiting: line('ba'), orders: 1));
      expect(shown(controller), 'ab');
      expect(beats.live(_limit), 1);
      await show(desk(waiting: line('ab'), orders: 2));
      expect(shown(controller), 'ab');
      expect(beats.live(_limit), 0);
    });

    test('up, down and up at once: the second order changes nothing there, '
        'and still waits for its snapshot', () async {
      helper
        ..replyInTurn('set_load_order', [
          {'changed': true, 'saved': true, 'orders': 1},
          {'changed': false, 'saved': true, 'orders': 1},
        ])
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('ab')));

      final pressed = controller.moveLoadRun('b', up: true);
      await controller.moveLoadRun('b', up: false);
      await controller.moveLoadRun('b', up: true);
      helper.letGo('set_load_order');
      await pressed;
      expect(sent(), ['ba', 'ba']);
      expect(shown(controller), 'ba');
      await show(desk(waiting: line('ba'), orders: 1));
      expect(shown(controller), 'ba');
      expect(beats.live(_limit), 0);
    });

    test('the queue moves on under the order', () async {
      helper
        ..reply('set_load_order', {'changed': true, 'saved': true, 'orders': 1})
        ..hold('set_load_order');
      final controller = await connected(desk(waiting: line('abc')));

      final pressed = controller.moveLoadRun('c', up: true);
      // «a» was given its place, «d» came.
      await show(desk(waiting: line('bcd')));
      expect(shown(controller), 'cbd');
      helper.letGo('set_load_order');
      await pressed;
      await show(desk(waiting: line('cbd'), orders: 1));
      expect(beats.live(_limit), 0);
    });

    test('a refusal puts the order back and says so under the run', () async {
      helper.refuse(
        'set_load_order',
        code: 'owner_only',
        message: 'only the owner',
      );
      final controller = await connected(desk(waiting: line('abc')));

      await controller.moveLoadRun('c', up: true);
      expect(shown(controller), 'abc');
      expect(controller.loadDeskProblems.keys, ['c']);

      // The next press takes the sentence away, whosever it is.
      helper
        ..stopRefusing('set_load_order')
        ..reply('set_load_order', {
          'changed': true,
          'saved': true,
          'orders': 1,
        });
      await controller.moveLoadRun('a', up: false);
      expect(controller.loadDeskProblems, isEmpty);
      expect(sent(), ['acb', 'bac']);
    });

    test('an order not written down stands, and says so', () async {
      helper.reply('set_load_order', {
        'changed': true,
        'saved': false,
        'orders': 1,
      });
      final controller = await connected(desk(waiting: line('ab')));
      await controller.moveLoadRun('a', up: false);
      expect(shown(controller), 'ba');
      expect(controller.loadDeskProblems['a'], startsWith('Reordered, but'));
    });

    test('an order that changed nothing there is let go at once', () async {
      // The run was put on pause, or given its place, before it came.
      helper.reply('set_load_order', {
        'changed': false,
        'saved': true,
        'orders': 0,
      });
      final controller = await connected(desk(waiting: line('ab')));
      await controller.moveLoadRun('a', up: false);
      expect(shown(controller), 'ab');
      expect(controller.loadDeskProblems, isEmpty);
      expect(beats.live(_limit), 0);
    });

    test('an answer whose snapshot never comes lets the order go in five '
        'seconds', () async {
      helper.reply('set_load_order', {
        'changed': true,
        'saved': true,
        'orders': 1,
      });
      final controller = await connected(desk(waiting: line('ab')));
      await controller.moveLoadRun('a', up: false);
      expect(shown(controller), 'ba');
      beats.fire(_limit);
      expect(shown(controller), 'ab');
    });

    test('nothing is sent where there is nobody to change with', () async {
      final controller = await connected(
        desk(
          waiting: line('abi', idle: 'i'),
          holders: [holder()],
        ),
      );
      await controller.moveLoadRun('a', up: true);
      await controller.moveLoadRun('b', up: false);
      await controller.moveLoadRun('i', up: true);
      await controller.moveLoadRun('t1', up: true);
      await show(desk(waiting: line('ab'), orders: null));
      await controller.moveLoadRun('b', up: true);
      expect(sent(), isEmpty);
    });
  });

  group('holding the queue', () {
    test('is shown at once, and the snapshot confirms it', () async {
      helper
        ..reply('set_load_hold', {'held': true, 'changed': true, 'saved': true})
        ..hold('set_load_hold');
      final controller = await connected(desk());

      final pressed = controller.setLoadHold(true);
      expect(controller.loadDesk!.held, isTrue);
      expect(controller.loadPressUnderWay('hold'), isTrue);
      expect(helper.requests.last.type, 'set_load_hold');
      expect(helper.requests.last.payload, {'held': true});

      helper.letGo('set_load_hold');
      await pressed;
      expect(controller.loadPressUnderWay('hold'), isFalse);
      // Answered, and the snapshot not in yet: still held on screen.
      expect(controller.loadDesk!.held, isTrue);
      expect(beats.live(_limit), 1);

      await show(desk(held: true));
      expect(controller.loadDesk!.held, isTrue);
      expect(beats.live(_limit), 0);
      // The snapshot speaks for itself now.
      await show(desk());
      expect(controller.loadDesk!.held, isFalse);
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('a refusal takes the mark back at once and says so', () async {
      helper.refuse(
        'set_load_hold',
        code: 'owner_only',
        message: 'only the owner',
      );
      final controller = await connected(desk());

      await controller.setLoadHold(true);
      expect(controller.loadDesk!.held, isFalse);
      expect(controller.loadPressUnderWay('hold'), isFalse);
      expect(controller.loadDeskProblems, {
        'hold':
            'Only saqlume\'s window may change the queue, and the helper did '
            'not recognise this one',
      });

      // The next press takes the sentence away.
      helper.stopRefusing('set_load_hold');
      helper.reply('set_load_hold', {
        'held': true,
        'changed': true,
        'saved': true,
      });
      await controller.setLoadHold(true);
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('a hold not written down is said under the heading', () async {
      helper.reply('set_load_hold', {
        'held': true,
        'changed': true,
        'saved': false,
      });
      final controller = await connected(desk());

      await controller.setLoadHold(true);
      expect(controller.loadDesk!.held, isTrue);
      expect(controller.loadDeskProblems['hold'], startsWith('Held, but not'));
      controller.dismissLoadProblem('hold');
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('letting go not written down says so too', () async {
      helper.reply('set_load_hold', {
        'held': false,
        'changed': true,
        'saved': false,
      });
      final controller = await connected(desk(held: true));

      await controller.setLoadHold(false);
      expect(controller.loadDesk!.held, isFalse);
      expect(
        controller.loadDeskProblems['hold'],
        startsWith('Let go, but not'),
      );
    });

    test('a hold that changed nothing is taken off by the answer', () async {
      // The desk was held already, by a press of an older snapshot: no
      // snapshot will bring a change.
      helper.reply('set_load_hold', {
        'held': true,
        'changed': false,
        'saved': true,
      });
      final controller = await connected(desk());

      await controller.setLoadHold(true);
      expect(beats.live(_limit), 0);
      expect(controller.loadDesk!.held, isFalse);
    });

    test('letting go is shown at once and taken back by a refusal', () async {
      helper
        ..refuse(
          'set_load_hold',
          code: 'runtime_stage_unavailable',
          message: 'no desk',
        )
        ..hold('set_load_hold');
      final controller = await connected(desk(held: true));

      final pressed = controller.setLoadHold(false);
      expect(controller.loadDesk!.held, isFalse);
      helper.letGo('set_load_hold');
      await pressed;
      expect(controller.loadDesk!.held, isTrue);
      expect(controller.loadDeskProblems.keys, ['hold']);
    });

    test('an answer whose snapshot never comes lets the mark go in five '
        'seconds', () async {
      helper.reply('set_load_hold', {
        'held': true,
        'changed': true,
        'saved': true,
      });
      final controller = await connected(desk());

      await controller.setLoadHold(true);
      expect(controller.loadDesk!.held, isTrue);
      beats.fire(_limit);
      expect(controller.loadDesk!.held, isFalse);
      expect(beats.live(_limit), 0);
    });
  });

  group('stopping a run', () {
    test('is stopping at once, and the snapshot confirms it', () async {
      helper
        ..reply('stop_load_run', {'kill': false, 'told': true, 'signalled': 3})
        ..hold('stop_load_run');
      final controller = await connected(desk(holders: [holder()]));

      final pressed = controller.stopLoadRun('t1', kill: false);
      expect(controller.loadDesk!.holders.single.stopping, isTrue);
      expect(controller.loadPressUnderWay('t1'), isTrue);
      expect(helper.requests.last.payload, {'token': 't1'});

      helper.letGo('stop_load_run');
      await pressed;
      expect(controller.loadPressUnderWay('t1'), isFalse);
      expect(controller.loadDesk!.holders.single.stopping, isTrue);

      await show(desk(holders: [holder(stopping: true)]));
      expect(beats.live(_limit), 0);
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('a kill is taken off by its answer', () async {
      helper
        ..reply('stop_load_run', {'kill': true, 'told': true, 'signalled': 2})
        ..hold('stop_load_run');
      final controller = await connected(
        desk(holders: [holder(stopping: true)]),
      );

      final pressed = controller.stopLoadRun('t1', kill: true);
      expect(controller.loadPressUnderWay('t1'), isTrue);
      helper.letGo('stop_load_run');
      await pressed;
      expect(controller.loadPressUnderWay('t1'), isFalse);
      expect(beats.live(_limit), 0);
    });

    test('a run that ended meanwhile is said, and the sentence outlives its '
        'row', () async {
      helper.refuse(
        'stop_load_run',
        code: 'unknown_load_run',
        message: 'no run',
      );
      final controller = await connected(desk(holders: [holder()]));

      await controller.stopLoadRun('t1', kill: false);
      expect(controller.loadDesk!.holders.single.stopping, isFalse);
      expect(controller.loadDeskProblems, {'t1': 'The run has already ended'});

      await show(desk());
      expect(controller.loadDeskProblems, {'t1': 'The run has already ended'});
      controller.dismissLoadProblem('t1');
      expect(controller.loadDeskProblems, isEmpty);
    });

    test('nothing signalled while the run holds its place is said', () async {
      helper.reply('stop_load_run', {
        'kill': false,
        'told': true,
        'signalled': 0,
      });
      final controller = await connected(desk(holders: [holder()]));

      await controller.stopLoadRun('t1', kill: false);
      expect(
        controller.loadDeskProblems['t1'],
        startsWith('No process to signal'),
      );
    });

    test('nothing signalled for a run gone already is not', () async {
      helper
        ..reply('stop_load_run', {'kill': false, 'told': true, 'signalled': 0})
        ..hold('stop_load_run');
      final controller = await connected(desk(holders: [holder()]));

      final pressed = controller.stopLoadRun('t1', kill: false);
      await show(desk());
      helper.letGo('stop_load_run');
      await pressed;
      expect(controller.loadDeskProblems, isEmpty);
      expect(beats.live(_limit), 0);
    });

    test('an answer whose snapshot never comes lets the mark go in five '
        'seconds', () async {
      helper.reply('stop_load_run', {
        'kill': false,
        'told': true,
        'signalled': 1,
      });
      final controller = await connected(desk(holders: [holder()]));

      await controller.stopLoadRun('t1', kill: false);
      expect(controller.loadDesk!.holders.single.stopping, isTrue);
      beats.fire(_limit);
      expect(controller.loadDesk!.holders.single.stopping, isFalse);
    });
  });

  group('the beat', () {
    test('moves while runs hold or wait, with no snapshot', () async {
      final controller = await connected(desk(holders: [holder()]));
      expect(beats.live(_halfMinute), 1);
      final before = controller.loadDeskBeat;
      var told = 0;
      controller.addListener(() => told++);

      beats.fire(_halfMinute);
      expect(controller.loadDeskBeat, before + 1);
      expect(told, 1);

      // Nobody holds or waits: no time to move.
      await show(desk());
      expect(beats.live(_halfMinute), 0);
      await show(null);
      expect(beats.live(_halfMinute), 0);
    });

    test('moves while a session\'s run goes past the queue alone, its time '
        'on the row (task 150)', () async {
      final controller = await connected(desk(), disposedByTheCase: true);
      expect(beats.live(_halfMinute), 0);
      await show({
        ...desk(),
        'cpus': 14,
        'outside': [
          {
            'kind': 'session_run',
            'key': '6000-1',
            'cwd': '/tmp',
            'command': ['flutter', 'test'],
            'since': '2026-08-20T00:00:00Z',
            'noticed_at': '2026-08-20T00:02:00Z',
            'cores': 12.4,
            'why': 'no_wrapper',
            'told': false,
          },
        ],
      });
      expect(controller.loadDesk!.bypassing, 1);
      expect(beats.live(_halfMinute), 1);
      await show(desk());
      expect(beats.live(_halfMinute), 0);
      controller.dispose();
    });

    test('starts with the first run and stops with the window', () async {
      final controller = await connected(desk(), disposedByTheCase: true);
      expect(beats.live(_halfMinute), 0);
      await show(
        desk(
          waiting: [
            {
              'token': 'w1',
              'position': 1,
              'cwd': '/tmp',
              'label': 'tlc',
              'command': ['tlc'],
              'since': '2026-08-20T00:00:00Z',
            },
          ],
        ),
      );
      expect(beats.live(_halfMinute), 1);
      controller.dispose();
      expect(beats.live(_halfMinute), 0);
    });
  });
}
