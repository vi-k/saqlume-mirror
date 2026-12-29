import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/project_queue.dart';

import '../support/fake_helper.dart';
import '../support/snapshot_fixtures.dart';

/// The owner's presses on the projects' queues (task 544): on a queue's desk
/// they go as on the runs' (`load_desk_presses_test.dart`), with the queue's
/// address; removing one and answering a proposal wait for the helper.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const address = {'project': '/p/app', 'name': 'landing'};

  late FakeHelper helper;
  late List<Duration> beats;

  setUp(() {
    helper = FakeHelper();
    beats = [];
  });

  Map<String, Object?> waiter(String token, int position) => {
    'token': token,
    'position': position,
    'cwd': '/p/app',
    'label': token,
    'command': ['scripts/land.sh'],
    'since': fixedCapturedAt,
  };

  Map<String, Object?> holder() => {
    'token': 't1',
    'place': 1,
    'cwd': '/p/app',
    'label': 'land',
    'command': ['scripts/land.sh'],
    'since': fixedCapturedAt,
    'held_since': fixedCapturedAt,
    'stopping': false,
  };

  Future<void> show({
    List<Object?>? queues,
    List<Object?>? proposals,
    Map<String, Object?>? loadDesk,
    List<Object?>? outside,
  }) async {
    helper.publish(
      snapshotJson(
        queues: queues,
        queueProposals: proposals,
        loadDesk: loadDesk,
        outsideQueues: outside,
      ),
    );
    await pumpEventQueue();
  }

  Future<AppController> connected({
    List<Object?>? queues,
    List<Object?>? proposals,
    Map<String, Object?>? loadDesk,
    List<Object?>? outside,
  }) async {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: (period, tick) {
        beats.add(period);
        return () => beats.remove(period);
      },
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    await show(
      queues: queues,
      proposals: proposals,
      loadDesk: loadDesk,
      outside: outside,
    );
    return controller;
  }

  ProjectQueue named(AppController controller, String name) =>
      controller.projectQueues!.singleWhere((queue) => queue.name == name);

  group('on a queue\'s desk', () {
    test('a hold goes to that queue and shows on it alone', () async {
      helper
        ..reply('set_load_hold', {'held': true, 'changed': true, 'saved': true})
        ..hold('set_load_hold');
      final controller = await connected(
        queues: [
          queueJson(),
          queueJson(name: 'stand'),
        ],
        loadDesk: queueJson()['desk']! as Map<String, Object?>,
      );
      final pressed = controller
          .queuePresses(named(controller, 'landing'))
          .setHold(true);
      expect(named(controller, 'landing').desk.held, isTrue);
      expect(named(controller, 'stand').desk.held, isFalse);
      expect(controller.loadDesk!.held, isFalse);
      expect(helper.requests.last.type, 'set_load_hold');
      expect(helper.requests.last.payload, {'held': true, 'queue': address});
      helper.letGo('set_load_hold');
      await pressed;
    });

    test('a stop and an order carry the queue too', () async {
      helper
        ..reply('stop_load_run', {'signalled': 1, 'holds': true})
        ..reply('set_load_order', {
          'changed': true,
          'saved': true,
          'orders': 1,
        });
      final controller = await connected(
        queues: [
          queueJson(
            holders: [holder()],
            waiting: [waiter('w1', 1), waiter('w2', 2)],
          ),
        ],
      );
      final presses = controller.queuePresses(named(controller, 'landing'));
      await presses.stop('t1', kill: false);
      expect(helper.requests.last.payload, containsPair('queue', address));
      expect(named(controller, 'landing').desk.holders.single.stopping, isTrue);
      await presses.move('w2', up: true);
      expect(helper.requests.last.type, 'set_load_order');
      expect(helper.requests.last.payload, containsPair('queue', address));
      expect(
        named(
          controller,
          'landing',
        ).desk.waiting.where((each) => each.position == 1).single.token,
        'w2',
      );
    });

    test('the runs\' desk carries none', () async {
      helper.reply('set_load_hold', {
        'held': true,
        'changed': true,
        'saved': true,
      });
      final controller = await connected(
        loadDesk: queueJson()['desk']! as Map<String, Object?>,
      );
      await controller.setLoadHold(true);
      expect(helper.requests.last.payload, {'held': true});
    });

    test('a refusal speaks of commands', () async {
      helper.refuse('stop_load_run', code: 'unknown_load_run', message: 'gone');
      final controller = await connected(
        queues: [
          queueJson(holders: [holder()]),
        ],
      );
      final presses = controller.queuePresses(named(controller, 'landing'));
      await presses.stop('t1', kill: false);
      expect(presses.problems['t1'], 'The command has already ended');
    });

    test('one that is gone and made again starts with no presses', () async {
      helper
        ..reply('set_load_hold', {'held': true, 'changed': true, 'saved': true})
        ..hold('set_load_hold');
      final controller = await connected(queues: [queueJson()]);
      final before = controller.queuePresses(named(controller, 'landing'));
      final pressed = before.setHold(true);
      await show(queues: []);
      await show(queues: [queueJson()]);
      expect(named(controller, 'landing').desk.held, isFalse);
      helper.letGo('set_load_hold');
      await pressed;
      expect(named(controller, 'landing').desk.held, isFalse);
      expect(beats, isEmpty);
    });
  });

  test('the beat moves while somebody stands in a queue alone', () async {
    final controller = await connected(
      queues: [
        queueJson(waiting: [waiter('w1', 1)]),
      ],
    );
    expect(beats, [AppController.loadDeskBeatPeriod]);
    await show(queues: [queueJson()]);
    expect(beats, isEmpty);
    expect(controller.projectQueues, hasLength(1));
  });

  test('a helper that shows no queues has none here', () async {
    final controller = await connected();
    expect(controller.projectQueues, isNull);
  });

  group('removing a queue', () {
    test('waits for its answer, and a second press sends nothing', () async {
      helper
        ..reply('remove_queue', address)
        ..hold('remove_queue');
      final controller = await connected(queues: [queueJson()]);
      final queue = named(controller, 'landing');
      final pressed = controller.removeQueue(queue);
      await controller.removeQueue(queue);
      expect(controller.queueLeaving(queue.id), isTrue);
      expect(
        helper.requests.where((asked) => asked.type == 'remove_queue'),
        hasLength(1),
      );
      expect(helper.requests.last.payload, address);
      helper.letGo('remove_queue');
      await pressed;
      expect(controller.queueLeaving(queue.id), isFalse);
      expect(controller.queueProblems, isEmpty);
    });

    test('a refusal says whose queue it is and what stands in it', () async {
      helper.refuse('remove_queue', code: 'queue_busy', message: 'busy');
      final controller = await connected(queues: [queueJson()]);
      final queue = named(controller, 'landing');
      await controller.removeQueue(queue);
      expect(controller.queueProblems[queue.id], (
        project: '/p/app',
        said: 'A command stands in queue landing or holds its place',
      ));
      controller.dismissQueueProblem(queue.id);
      expect(controller.queueProblems, isEmpty);
    });
  });

  group('a queue of another program', () {
    test('is asked for by the name alone, once', () async {
      helper
        ..reply('remove_outside_queue', {'name': 'cluster'})
        ..hold('remove_outside_queue');
      final controller = await connected(outside: [outsideQueueJson()]);
      expect(controller.outsideQueues.single.command, 'cluster list --json');
      expect(controller.outsideQueuesShown, isTrue);
      final id = queueId('', 'cluster');
      final pressed = controller.removeOutsideQueue('cluster');
      await controller.removeOutsideQueue('cluster');
      expect(controller.queueLeaving(id), isTrue);
      expect(helper.requests.last.payload, {'name': 'cluster'});
      expect(
        helper.requests.where((sent) => sent.type == 'remove_outside_queue'),
        hasLength(1),
      );
      helper.letGo('remove_outside_queue');
      await pressed;
      expect(controller.queueLeaving(id), isFalse);
      await show();
      expect(controller.outsideQueuesShown, isFalse);
    });

    test('what a press could not do is told with the queue gone', () async {
      helper.refuse(
        'remove_outside_queue',
        code: 'queue_unknown',
        message: 'gone',
      );
      final controller = await connected();
      await controller.removeOutsideQueue('cluster');
      final id = queueId('', 'cluster');
      expect(controller.queueProblems[id], (
        project: '',
        said: 'There is no queue cluster any more',
      ));
      expect(controller.outsideQueuesShown, isTrue);
      controller.dismissQueueProblem(id);
      expect(controller.outsideQueuesShown, isFalse);
    });

    test('one asked for shows the block', () async {
      final controller = await connected(
        proposals: [
          queueProposalJson(
            project: '',
            name: 'cluster',
            places: null,
            purpose: null,
            outside: 'cluster list --json',
          ),
        ],
      );
      expect(controller.queueProposals.single.ofOutside, isTrue);
      expect(controller.outsideQueuesShown, isTrue);
    });
  });

  test('a refusal about landings does not call them a queue', () async {
    helper.refuse('remove_queue', code: 'queue_busy', message: 'busy');
    final controller = await connected(
      queues: [queueJson(name: '@main', landing: landingJson())],
    );
    final queue = named(controller, '@main');
    await controller.removeQueue(queue);
    expect(helper.requests.last.payload, {
      'project': '/p/app',
      'name': '@main',
    });
    expect(
      controller.queueProblems[queue.id]!.said,
      'Someone lands a branch or waits to',
    );
    helper.refuse('remove_queue', code: 'queue_unknown', message: 'gone');
    await controller.removeQueue(queue);
    expect(
      controller.queueProblems[queue.id]!.said,
      'There is no queue main any more',
    );
  });

  group('answering a proposal', () {
    test('is answered once, and its mark goes with it', () async {
      helper
        ..reply('answer_queue_proposal', {'allowed': true})
        ..hold('answer_queue_proposal');
      final controller = await connected(
        queues: [],
        proposals: [queueProposalJson()],
      );
      final asked = controller.queueProposals.single;
      final pressed = controller.answerQueueProposal(asked, allow: true);
      await controller.answerQueueProposal(asked, allow: false);
      expect(controller.queueProposalAnswered('ask-1'), isTrue);
      expect(helper.requests.last.payload, {'id': 'ask-1', 'allow': true});
      expect(
        helper.requests.where((sent) => sent.type == 'answer_queue_proposal'),
        hasLength(1),
      );
      helper.letGo('answer_queue_proposal');
      await pressed;
      // The snapshot has it still: the buttons do not come back to life.
      expect(controller.queueProposalAnswered('ask-1'), isTrue);
      await show(queues: [queueJson()]);
      expect(controller.queueProposals, isEmpty);
      expect(controller.queueProposalAnswered('ask-1'), isFalse);
    });

    test('a refusal gives the buttons back and is said', () async {
      helper.refuse(
        'answer_queue_proposal',
        code: 'queue_busy',
        message: 'busy',
      );
      final controller = await connected(
        queues: [queueJson()],
        proposals: [queueProposalJson(kind: 'change', places: 2, placesWas: 1)],
      );
      await controller.answerQueueProposal(
        controller.queueProposals.single,
        allow: true,
      );
      expect(controller.queueProposalAnswered('ask-1'), isFalse);
      expect(
        controller.queueProblems['ask-1']!.said,
        'A command stands in queue landing or holds its place',
      );
    });

    test('«no longer stands» outlives the proposal', () async {
      helper
        ..refuse(
          'answer_queue_proposal',
          code: 'queue_proposal_gone',
          message: 'gone',
        )
        ..hold('answer_queue_proposal');
      final controller = await connected(
        queues: [],
        proposals: [queueProposalJson()],
      );
      final pressed = controller.answerQueueProposal(
        controller.queueProposals.single,
        allow: true,
      );
      await show(queues: []);
      helper.letGo('answer_queue_proposal');
      await pressed;
      expect(
        controller.queueProblems['ask-1']!.said,
        'What was proposed for queue landing no longer stands: '
        'nothing has changed',
      );
    });
  });
}
