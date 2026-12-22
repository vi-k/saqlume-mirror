import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart' show trackerEpicWaits;
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/tracker/tracker_stage_actions.dart';

import '../support/tracker_sessions_fakes.dart';

/// The standard task cycle in short: two gates that may be skipped, the
/// build, the review and the acceptance, a gate and the last.
const _task = [
  TrackerStageMark(
    id: 'requirements',
    name: 'Requirements',
    gate: true,
    optional: true,
    accept: 'accept requirements',
  ),
  TrackerStageMark(
    id: 'design',
    name: 'Design',
    gate: true,
    optional: true,
    accept: 'accept design',
  ),
  TrackerStageMark(id: 'build', name: 'Build'),
  TrackerStageMark(id: 'review', name: 'Review'),
  TrackerStageMark(
    id: 'acceptance',
    name: 'Acceptance',
    gate: true,
    accept: 'accept task',
  ),
];

const _epic = [
  TrackerStageMark(id: 'plan', name: 'Plan', gate: true, accept: 'accept plan'),
  TrackerStageMark(id: 'work', name: 'Work'),
  TrackerStageMark(
    id: 'summary',
    name: 'Summary',
    gate: true,
    accept: 'accept epic',
  ),
];

const _ref = TrackerWorkflowRef(
  origin: 'standard',
  cycles: (task: _task, epic: _epic),
);

TrackerItem _item({
  int number = 7,
  int? epic,
  bool isEpic = false,
  TrackerStatus? status = TrackerStatus.review,
  String? stage = 'design',
  List<String> entered = const ['requirements', 'design'],
  List<String> skipped = const [],
  String? atGate,
  String? accepted,
  String? heard,
  String? session,
  bool marked = true,
  int? waitSince = 3,
  String? closed,
  bool duplicate = false,
  bool headerBroken = false,
}) => TrackerItem(
  number: number,
  folder: '$number-task',
  isEpic: isEpic,
  epic: epic,
  title: 'Task',
  status: isEpic ? null : status,
  order: 0,
  created: null,
  closed: closed,
  entries: 0,
  images: 0,
  headerBroken: headerBroken,
  duplicate: duplicate,
  stage: stage,
  entered: entered,
  skipped: skipped,
  atGate: atGate,
  accepted: accepted,
  heard: heard,
  session: session,
  marked: marked,
  waitSince: waitSince,
);

void main() {
  test('on review at an intermediate gate: accept stage and return to the '
      'current, past and skipped stages', () {
    final actions = trackerStageActions(
      _item(skipped: const ['requirements'], entered: const ['design']),
      _ref,
    );
    expect(actions.acceptStage, isTrue);
    expect(actions.byWord, isTrue, reason: 'the owner may write it too');
    expect(actions.accept, isFalse);
    expect(actions.returnTo, ['requirements', 'design']);
    // The press carries what the row it is drawn from says.
    expect(actions.stage, 'design');
    expect(actions.since, 3);
  });

  test('on review at the last stage: accept, not accept stage', () {
    final actions = trackerStageActions(
      _item(
        stage: 'acceptance',
        entered: const ['requirements', 'design', 'build', 'review'],
      ),
      _ref,
    );
    expect(actions.accept, isTrue);
    expect(actions.acceptStage, isFalse);
    // Task 256: the owner's words close it too, the phrase naming the task.
    expect(actions.byWord, isTrue, reason: 'the owner may write it too');
    expect(actions.phrase, 'accept task');
    expect(
      trackerStageByWordLine(
        lookupAppLocalizations(const Locale('en')),
        actions,
      ),
      'or write “accept task”',
    );
    expect(actions.returnTo, [
      'requirements',
      'design',
      'build',
      'review',
      'acceptance',
    ]);
    expect(actions.stage, 'acceptance');
  });

  test('a task accepted on its last stage: no second accept, return still', () {
    final actions = trackerStageActions(
      _item(
        stage: 'acceptance',
        entered: const ['requirements', 'design', 'build', 'review'],
        accepted: 'acceptance',
      ),
      _ref,
    );
    expect(actions.accept, isFalse);
    expect(actions.acceptStage, isFalse);
    expect(actions.acceptedLast, isTrue);
    expect(actions.returnTo, [
      'requirements',
      'design',
      'build',
      'review',
      'acceptance',
    ]);
  });

  test('accepted on its last stage with the session that heard it gone: '
      'accept again, for the one left to hear or the task to close', () {
    final actions = trackerStageActions(
      _item(
        stage: 'acceptance',
        entered: const ['requirements', 'design', 'build', 'review'],
        accepted: 'acceptance',
      ),
      _ref,
      heardLive: false,
    );
    expect(actions.accept, isTrue);
    expect(actions.acceptedLast, isFalse);
  });

  test('the one that heard an acceptance is live as the window\'s sessions '
      'say: heard, else the holder; none is none, and with no sessions to '
      'ask, it is taken as live', () {
    final held = _item(session: 'claude a1');
    expect(trackerHeardLive(held, null), isTrue);
    expect(
      trackerHeardLive(held, fakeSessions(live: const {'claude a1'})),
      isTrue,
    );
    expect(trackerHeardLive(held, fakeSessions()), isFalse);
    expect(
      trackerHeardLive(_item(), fakeSessions(live: const {'claude a1'})),
      isFalse,
    );
    // The holder is gone and the epic's lead heard it: the lead is asked.
    final toLead = _item(session: 'claude a1', heard: 'claude lead');
    expect(
      trackerHeardLive(toLead, fakeSessions(live: const {'claude lead'})),
      isTrue,
    );
    expect(
      trackerHeardLive(toLead, fakeSessions(live: const {'claude a1'})),
      isFalse,
      reason: 'the holder lives, but the lead heard it',
    );
  });

  test('a stage accepted earlier is no word on the last one', () {
    final actions = trackerStageActions(
      _item(
        stage: 'acceptance',
        entered: const ['requirements', 'design', 'build', 'review'],
        accepted: 'design',
      ),
      _ref,
    );
    expect(actions.accept, isTrue);
    expect(actions.acceptedLast, isFalse);
  });

  test('accepted on its last stage: a task on review the owner accepted '
      'there, while its holder lives', () {
    const passed = ['requirements', 'design', 'build', 'review'];
    final last = _item(
      stage: 'acceptance',
      entered: passed,
      accepted: 'acceptance',
    );
    expect(trackerAcceptedLast(last, _ref), isTrue);
    expect(trackerAcceptedLast(last, _ref, heardLive: false), isFalse);
    expect(trackerAcceptedLast(last, null), isFalse, reason: 'no stages');
    expect(
      trackerAcceptedLast(
        _item(stage: 'acceptance', entered: passed, accepted: 'design'),
        _ref,
      ),
      isFalse,
      reason: 'an earlier stage accepted',
    );
    expect(
      trackerAcceptedLast(
        _item(
          status: TrackerStatus.working,
          stage: 'acceptance',
          entered: passed,
          accepted: 'acceptance',
        ),
        _ref,
      ),
      isFalse,
      reason: 'not on review',
    );
    expect(
      trackerAcceptedLast(
        _item(
          isEpic: true,
          stage: 'summary',
          entered: const ['plan', 'work', 'summary'],
          atGate: 'summary',
          accepted: 'summary',
        ),
        _ref,
      ),
      isFalse,
      reason: 'an epic is no task',
    );
  });

  test('an epic accepted on its last gate still offers accept stage', () {
    final actions = trackerStageActions(
      _item(
        isEpic: true,
        stage: 'summary',
        entered: const ['plan', 'work', 'summary'],
        atGate: 'summary',
        accepted: 'summary',
      ),
      _ref,
    );
    expect(actions.acceptStage, isTrue);
    expect(actions.acceptedLast, isFalse);
  });

  test('an epic at a gate: accept stage and return, the gate its key', () {
    final actions = trackerStageActions(
      _item(
        isEpic: true,
        stage: 'summary',
        entered: const ['plan', 'work', 'summary'],
        atGate: 'summary',
        waitSince: 2,
      ),
      _ref,
    );
    expect(actions.acceptStage, isTrue);
    expect(
      actions.byWord,
      isTrue,
      reason:
          'on its last stage the owner\'s words are their verdict too, '
          'and its lead closes the epic on them (task 233)',
    );
    expect(actions.phrase, 'accept epic');
    expect(actions.accept, isFalse, reason: 'an epic has no acceptance');
    expect(actions.returnTo, ['plan', 'work', 'summary']);
    expect(actions.stage, 'summary');
    expect(actions.since, 2);
  });

  test('an epic at a gate before its last: the owner may write it too', () {
    // Task 213: the helper reads the owner's words in the epic's feed.
    final actions = trackerStageActions(
      _item(
        isEpic: true,
        stage: 'plan',
        entered: const ['plan'],
        atGate: 'plan',
        waitSince: 1,
      ),
      _ref,
    );
    expect(actions.acceptStage, isTrue);
    expect(actions.byWord, isTrue);
  });

  test('words naming no item may go to another as well: the line under '
      '«Accept stage» asks for them with the number', () {
    // The review of task 213, Minor-3: the helper says words naming none to
    // neither an epic at a gate before its last stage nor a task of it on
    // review, and words naming none accept nothing then.
    final epic = _item(
      isEpic: true,
      stage: 'plan',
      entered: const ['plan'],
      atGate: 'plan',
      waitSince: 1,
    );
    final task = _item(number: 8, epic: 7);
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    final atGate = trackerStageActions(epic, _ref, around: [epic, task]);
    expect(atGate.byWord, isTrue);
    expect(atGate.byNumber, isTrue);
    // The phrase names the gate, as the helper says it (task 256).
    expect(trackerStageByWordLine(en, atGate), 'or write “#7 accept plan”');
    expect(
      trackerStageByWordLine(ru, atGate),
      'или напиши «#7 accept plan»',
      reason: 'the phrase is the helper\'s, the line the window\'s',
    );
    final onReview = trackerStageActions(task, _ref, around: [epic, task]);
    expect(onReview.byWord, isTrue);
    expect(onReview.byNumber, isTrue);
    expect(trackerStageByWordLine(en, onReview), 'or write “#8 accept design”');

    // Alone, the phrase without the number does it.
    final alone = trackerStageActions(epic, _ref, around: [epic]);
    expect(alone.byNumber, isFalse);
    expect(trackerStageByWordLine(en, alone), 'or write “accept plan”');
    // The epic on its last stage takes words too since task 233: beside
    // it the task's phrase asks for the number, and so does the epic's.
    final last = _item(
      isEpic: true,
      stage: 'summary',
      entered: const ['plan', 'work', 'summary'],
      atGate: 'summary',
      waitSince: 2,
    );
    expect(trackerEpicWaitsOnWords(last, _ref), isTrue);
    final beside = trackerStageActions(task, _ref, around: [last, task]);
    expect(beside.byNumber, isTrue);
    expect(trackerStageByWordLine(en, beside), 'or write “#8 accept design”');
    final summary = trackerStageActions(last, _ref, around: [last, task]);
    expect(summary.byNumber, isTrue);
    expect(trackerStageByWordLine(en, summary), 'or write “#7 accept epic”');
    expect(
      trackerStageByWordLine(en, trackerStageActions(last, _ref)),
      'or write “accept epic”',
    );
    // Another epic's task, or one closed, is no rival.
    final other = _item(number: 9, epic: 5);
    final closed = _item(number: 10, epic: 7, closed: '2026-12-09');
    expect(
      trackerStageActions(epic, _ref, around: [epic, other, closed]).byNumber,
      isFalse,
    );
  });

  test('an epic on a gate it does not wait at offers nothing', () {
    final actions = trackerStageActions(
      _item(isEpic: true, stage: 'plan', entered: const ['plan']),
      _ref,
    );
    expect(actions.isEmpty, isTrue);
  });

  test('an epic handed in at a gate the file then made no gate still waits: '
      'accept stage lets its lead go on (owner, 2026-12-03)', () {
    final epic = _item(
      isEpic: true,
      stage: 'work',
      entered: const ['plan', 'work'],
      atGate: 'work',
      waitSince: 2,
    );
    expect(trackerEpicWaits(epic), isTrue);
    final actions = trackerStageActions(epic, _ref);
    expect(actions.acceptStage, isTrue);
    expect(actions.stage, 'work');
    expect(actions.since, 2);
    expect(actions.returnTo, ['plan', 'work']);
  });

  test('a key the file no longer has: a task is accepted as at a gate '
      'before its last, and returned to any stage of the new cycle', () {
    // Review of task 104, finding 1: the helper takes the acceptance.
    final actions = trackerStageActions(_item(stage: 'old-design'), _ref);
    expect(actions.accept, isFalse);
    expect(actions.acceptStage, isTrue);
    expect(
      actions.byWord,
      isFalse,
      reason: 'the helper reads words at a gate of the cycle only',
    );
    expect(actions.stage, 'old-design');
    expect(
      trackerStageActions(
        _item(stage: 'old-design', waitSince: null),
        _ref,
      ).acceptStage,
      isFalse,
    );
    final epic = trackerStageActions(
      _item(isEpic: true, atGate: 'old-plan', stage: 'old-plan'),
      _ref,
    );
    expect(epic.acceptStage, isFalse);
    expect(actions.returnTo, [
      'requirements',
      'design',
      'build',
      'review',
      'acceptance',
    ]);
  });

  test('an old task, from before the stages, offers nothing new', () {
    expect(
      trackerStageActions(
        _item(marked: false, stage: null, entered: const []),
        _ref,
      ).isEmpty,
      isTrue,
    );
  });

  test('nothing while it does not wait, has no stage, is closed, or cannot '
      'be written, nor from a helper from before the stages', () {
    for (final item in [
      _item(status: TrackerStatus.working, waitSince: null),
      _item(status: TrackerStatus.returned, waitSince: null),
      _item(stage: null, entered: const []),
      _item(status: TrackerStatus.done, waitSince: null),
      _item(duplicate: true),
      _item(headerBroken: true),
      _item(
        isEpic: true,
        atGate: 'plan',
        stage: 'plan',
        closed: '2026-12-01T10:00:00Z',
      ),
    ]) {
      expect(trackerStageActions(item, _ref).isEmpty, isTrue);
    }
    expect(trackerStageActions(_item(), null).isEmpty, isTrue);
  });

  test('no wait number: return, but no accept', () {
    final actions = trackerStageActions(_item(waitSince: null), _ref);
    expect(actions.acceptStage, isFalse);
    expect(actions.returnTo, ['requirements', 'design']);
  });

  test('the stage said: its name, its key for one the file lacks, none '
      'before the first', () {
    expect(trackerStageName(_item(), _ref), 'Design');
    expect(trackerStageName(_item(stage: 'old'), _ref), 'old');
    expect(trackerStageName(_item(stage: null), _ref), isNull);
    expect(trackerStageName(_item(), null), 'design');
  });

  // Coupling note 15: the desk and the helper take a key of another shape
  // for no stage at all (`isKey`).
  test('a key of no key\'s shape is no stage, everywhere', () {
    for (final key in ['Design', 'old design', '-design', 'a' * 41, '']) {
      expect(trackerStageKey(key), isNull, reason: key);
      final item = _item(stage: key);
      expect(trackerStageOf(item), isNull);
      expect(trackerStageActions(item, _ref).isEmpty, isTrue, reason: key);
      expect(trackerStageName(item, _ref), isNull);
      expect(trackerStageGone(item, _ref), isFalse);
      expect(trackerClosesOffLast(item, _ref), isFalse);
    }
    expect(trackerStageKey('a' * 40), 'a' * 40);
    expect(trackerStageKey('old-design-2'), 'old-design-2');
    expect(
      trackerStageActions(
        _item(isEpic: true, stage: 'plan', atGate: 'Plan'),
        _ref,
      ).isEmpty,
      isTrue,
      reason: "an epic's gate is read the same way",
    );
  });

  test('a return carries the owner\'s words, trimmed, and none when blank', () {
    final actions = trackerStageActions(_item(), _ref);
    expect(actions.returned('design', text: '  Again  ').toJson(), {
      'kind': 'return_to_stage',
      'number': 7,
      'stage': 'design',
      'text': 'Again',
    });
    expect(
      actions.returned('design', text: '  ').toJson().containsKey('text'),
      isFalse,
    );
    expect(actions.returned('design').toJson().containsKey('text'), isFalse);
  });

  test('closing off the last stage: a marked task anywhere but there', () {
    expect(trackerClosesOffLast(_item(), _ref), isTrue);
    expect(trackerClosesOffLast(_item(stage: 'old'), _ref), isTrue);
    expect(trackerClosesOffLast(_item(stage: 'acceptance'), _ref), isFalse);
    expect(
      trackerClosesOffLast(_item(marked: false, stage: null), _ref),
      isFalse,
    );
    expect(trackerClosesOffLast(_item(stage: null), _ref), isFalse);
    expect(trackerClosesOffLast(_item(), null), isFalse);
    expect(
      trackerClosesOffLast(_item(isEpic: true, atGate: 'plan'), _ref),
      isFalse,
    );
  });

  group('a release', () {
    /// The standard release cycle in short: its acceptance is the gate before
    /// the last stage, where the owner accepts the composition.
    const cycle = [
      TrackerStageMark(id: 'changes', name: 'Changes'),
      TrackerStageMark(id: 'check', name: 'Check', gate: true),
      TrackerStageMark(id: 'build', name: 'Build'),
      TrackerStageMark(id: 'acceptance', name: 'Acceptance', gate: true),
      TrackerStageMark(id: 'publish', name: 'Publishing'),
    ];
    const on = TrackerWorkflowRef(
      origin: 'standard',
      cycles: (task: _task, epic: _epic),
      releaseCycle: cycle,
      releasesOn: true,
    );
    const off = TrackerWorkflowRef(
      origin: 'standard',
      cycles: (task: _task, epic: _epic),
      releaseCycle: cycle,
    );

    TrackerItem release({String gate = 'acceptance', String? closed}) =>
        TrackerItem(
          number: 9,
          folder: '9-release',
          isEpic: false,
          isRelease: true,
          epic: null,
          title: '0.6',
          status: null,
          order: 0,
          created: null,
          closed: closed,
          entries: 0,
          images: 0,
          headerBroken: false,
          duplicate: false,
          stage: gate,
          entered: const ['changes', 'check', 'build', 'acceptance'],
          atGate: gate,
          marked: true,
          waitSince: 2,
        );

    test('at its acceptance, accept stage carries the composition the owner '
        'sees', () {
      final actions = trackerStageActions(
        release(),
        on,
        composition: const [3, 5],
      );
      expect(actions.acceptStage, isTrue);
      expect(actions.accept, isFalse, reason: 'not its last stage');
      expect(actions.publishes, isTrue);
      expect(actions.returnTo, ['changes', 'check', 'build', 'acceptance']);
      expect(actions.accepted!.toJson(), {
        'kind': 'accept_stage',
        'number': 9,
        'stage': 'acceptance',
        'since': 2,
        'composition': [3, 5],
      });
    });

    test('at another gate, accept stage carries no composition', () {
      final actions = trackerStageActions(
        release(gate: 'check'),
        on,
        composition: const [3, 5],
      );
      expect(actions.publishes, isFalse);
      expect(actions.accepted!.toJson(), {
        'kind': 'accept_stage',
        'number': 9,
        'stage': 'check',
        'since': 2,
      });
    });

    test('its composition unknown, the archive not read whole: no accept '
        'stage, return still', () {
      final actions = trackerStageActions(release(), on);
      expect(actions.acceptStage, isFalse);
      expect(actions.accepted, isNull);
      expect(actions.heldBack, isTrue);
      expect(actions.returnTo, isNotEmpty);
    });

    test('a task not done hides accept stage and offers to move the '
        'unfinished to the next, in number order', () {
      final actions = trackerStageActions(
        release(),
        on,
        composition: const [3, 4, 6],
        unfinished: const [6, 4],
      );
      expect(actions.acceptStage, isFalse);
      expect(actions.heldBack, isTrue);
      expect(actions.unfinished, [4, 6]);
      expect(
        [for (final move in actions.moves) move.toJson()],
        [
          {
            'kind': 'move_to_release',
            'number': 4,
            'release': 'next',
            'from': 9,
          },
          {
            'kind': 'move_to_release',
            'number': 6,
            'release': 'next',
            'from': 9,
          },
        ],
      );
      expect(actions.isEmpty, isFalse);
    });

    // Task 290: at its gate before publishing the owner's words accept a
    // release too, and the quiet line names the phrase with its number
    // always; at another gate of its own only the press passes it.
    test('at its acceptance the phrase with its number; at another gate '
        'none', () {
      const phrased = [
        TrackerStageMark(id: 'changes', name: 'Changes'),
        TrackerStageMark(
          id: 'check',
          name: 'Check',
          gate: true,
          accept: 'accept release',
        ),
        TrackerStageMark(id: 'build', name: 'Build'),
        TrackerStageMark(
          id: 'acceptance',
          name: 'Acceptance',
          gate: true,
          accept: 'accept release',
        ),
        TrackerStageMark(id: 'publish', name: 'Publishing'),
      ];
      const ref = TrackerWorkflowRef(
        origin: 'standard',
        cycles: (task: _task, epic: _epic),
        releaseCycle: phrased,
        releasesOn: true,
      );
      final atAcceptance = trackerStageActions(
        release(),
        ref,
        composition: const [3, 5],
      );
      expect(atAcceptance.byWord, isTrue);
      expect(atAcceptance.byNumber, isTrue, reason: 'with no one around');
      expect(atAcceptance.phrase, 'accept release');
      final en = lookupAppLocalizations(const Locale('en'));
      expect(
        trackerStageByWordLine(en, atAcceptance),
        en.trackerStageAcceptByPhrase('#9 accept release'),
      );
      final atCheck = trackerStageActions(release(gate: 'check'), ref);
      expect(atCheck.byWord, isFalse);
      expect(trackerStageByWordLine(en, atCheck), isNull);
    });

    test('releases off: nothing to press', () {
      expect(
        trackerStageActions(
          release(),
          off,
          composition: const [3],
          unfinished: const [4],
        ).isEmpty,
        isTrue,
      );
    });

    test('closed: nothing to press', () {
      expect(
        trackerStageActions(
          release(closed: '2026-12-01 10:00'),
          on,
          composition: const [3],
        ).isEmpty,
        isTrue,
      );
    });

    TrackerItem task(int number, {TrackerStatus? status, int? release}) =>
        TrackerItem(
          number: number,
          folder: '$number-task',
          isEpic: false,
          epic: null,
          title: 'Task $number',
          status: status,
          order: number,
          created: null,
          closed: null,
          entries: 0,
          images: 0,
          headerBroken: false,
          duplicate: false,
          release: release,
        );

    TrackerArchiveRow archived(int number, {int? release, bool epic = false}) =>
        TrackerArchiveRow(
          number: number,
          isEpic: epic,
          status: epic ? null : TrackerStatus.done,
          title: 'Archived $number',
          epic: null,
          path: '$number-task',
          created: null,
          closed: null,
          commit: 'abc1234',
          release: release,
        );

    final list = TrackerList(
      project: '/p',
      exists: true,
      revision: 1,
      items: [
        release(),
        task(7, status: TrackerStatus.open, release: 9),
        task(3, status: TrackerStatus.done, release: 9),
        task(4, status: TrackerStatus.open, release: 8),
        task(5, status: TrackerStatus.working),
      ],
      aliases: const {},
      notes: null,
      archiveVersion: 'v2',
    );

    test('the composition: live tasks of it and archived ones, by number, '
        'once the archive is read whole at the version the list names', () {
      final whole = TrackerArchiveRows(
        version: 'v2',
        rows: [archived(2, release: 9), archived(1, release: 8)],
        complete: true,
      );
      expect(
        [
          for (final task in trackerReleaseComposition(list, 9, whole)!)
            (task.number, task.title),
        ],
        [(2, 'Archived 2'), (3, 'Task 3'), (7, 'Task 7')],
      );
      expect(trackerReleaseUnfinished(list, 9), [7]);
      for (final unread in [
        null,
        TrackerArchiveRows(version: 'v2', rows: const [], complete: false),
        TrackerArchiveRows(version: 'v1', rows: const [], complete: true),
      ]) {
        expect(trackerReleaseComposition(list, 9, unread), isNull);
      }
    });

    test(
      'with no archive at all, the live tasks are the whole composition',
      () {
        final none = TrackerList(
          project: '/p',
          exists: true,
          revision: 1,
          items: list.items,
          aliases: const {},
          notes: null,
        );
        expect(
          [
            for (final task in trackerReleaseComposition(none, 9, null)!)
              task.number,
          ],
          [3, 7],
        );
      },
    );
  });
}
