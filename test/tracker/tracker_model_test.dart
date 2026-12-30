import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_sessions.dart';

import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';

/// A row of the list as the helper writes one, with the stage keys a task
/// at work has.
Map<String, Object?> _row(int number, {Map<String, Object?> more = const {}}) =>
    {
      'number': number,
      'folder': '$number-pay',
      'is_epic': false,
      'epic': null,
      'title': 'Pay',
      'status': 'review',
      'order': 1024,
      'created': '2026-11-19 10:00',
      'closed': null,
      'entries': 2,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'session': 'claude a1',
      'mode': 'interactive',
      ...more,
    };

void main() {
  // Task 452: a project's folder may have `#` in its name.
  test("the path of a task's changes names the task and no other tab", () {
    final path = trackerChangesTabPath('/dev/c#', 13);
    expect(trackerChangesTabOf(path), (project: '/dev/c#', number: 13));
    expect(isTrackerTab(path), isTrue);
    expect(trackerTabOf(path), isNull);
    expect(trackerNewTabOf(path), isNull);
    final task = trackerTabPath('/dev/c#', TrackerNumber(13));
    for (final other in [
      task,
      '/dev/tracker-changes:x#1',
      'tracker-changes:#1',
      'tracker-changes:/dev#0',
      'tracker-changes:/dev#x',
      'tracker-changes:/dev',
    ]) {
      expect(trackerChangesTabOf(other), isNull, reason: other);
    }
  });

  test('the session that heard lives by its process, when known (task '
      '179)', () {
    final item = TrackerItem.fromJson({
      'number': 5,
      'folder': '5-task',
      'is_epic': false,
      'title': 'Pay',
      'status': 'review',
      'order': 1024,
      'created': '2026-11-19 10:00',
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'session': 'claude a1',
      'session_process': {'pid': 7, 'start_time': 1},
      'heard': 'claude a1',
      'heard_process': {'pid': 9, 'start_time': 2},
    });
    expect(item.heardProcess, const TrackerProcess(pid: 9, startTime: 2));

    // The conversation's row in another process does not keep it live.
    final resumed = fakeSessions(
      inputs: {'claude a1': FakeSessionInput()},
      byProcess: {('claude a1', 7): FakeSessionInput()},
      byProcessOnly: true,
    );
    expect(trackerHeardLive(item, resumed), isFalse);
    final heard = fakeSessions(
      byProcess: {('claude a1', 9): FakeSessionInput()},
      byProcessOnly: true,
    );
    expect(trackerHeardLive(item, heard), isTrue);
  });

  test('the list read on a cold start carries the workflow and where each '
      'item stands, without any session asked', () {
    final list = TrackerList.fromJson({
      'project': '/Users/owner/dev/app',
      'exists': true,
      'revision': 4,
      'items': [
        _row(
          5,
          more: {
            'stage': 'build',
            'entered': ['design', 'build'],
            'skipped': ['requirements'],
            'at_gate': null,
            'marked': true,
            'wait_since': 3,
          },
        ),
      ],
      'aliases': <String, Object?>{},
      'notes': null,
      'workflow': {
        'origin': 'standard',
        'problems': [
          {
            'origin': 'project',
            'path': '/Users/owner/dev/app/.saqlume/tracker/workflow.md',
            'line': 1,
            'message': 'The file has no task cycle.',
          },
        ],
        'cycles': {
          'task': [
            {
              'id': 'requirements',
              'name': 'Requirements',
              'gate': true,
              'optional': true,
              'accept': 'accept requirements',
            },
            {'id': 'build', 'name': 'Build', 'gate': false, 'optional': false},
          ],
          'epic': [
            {'id': 'plan', 'name': 'Plan', 'gate': true, 'optional': false},
          ],
        },
      },
    });

    final item = list.items.single;
    expect(item.stage, 'build');
    expect(item.entered, ['design', 'build']);
    expect(item.skipped, ['requirements']);
    expect(item.atGate, isNull);
    expect(item.marked, isTrue);
    expect(item.waitSince, 3);

    final workflow = list.workflow!;
    expect(workflow.origin, 'standard');
    expect(workflow.problems.single.origin, 'project');
    expect(
      workflow.problems.single.path,
      '/Users/owner/dev/app/.saqlume/tracker/workflow.md',
    );
    expect(workflow.problems.single.line, 1);
    expect(workflow.problems.single.message, 'The file has no task cycle.');
    expect(
      [for (final stage in workflow.cycles.task) stage.id],
      ['requirements', 'build'],
    );
    expect(workflow.cycles.task.first.name, 'Requirements');
    expect(workflow.cycles.task.first.gate, isTrue);
    expect(workflow.cycles.task.first.optional, isTrue);
    expect(workflow.cycles.task.last.gate, isFalse);
    // The phrase that accepts a gate, as the helper says it (task 256).
    expect(workflow.cycles.task.first.accept, 'accept requirements');
    expect(workflow.cycles.task.last.accept, isNull);
    expect(workflow.cycles.epic.single.id, 'plan');
    expect(workflow.cycleOf(item)?.map((stage) => stage.id), [
      'requirements',
      'build',
    ]);
  });

  test('the stage the owner accepted is read, none when the row has none', () {
    final accepted = TrackerItem.fromJson(
      _row(5, more: {'stage': 'acceptance', 'accepted': 'acceptance'}),
    );
    final none = TrackerItem.fromJson(_row(6, more: {'stage': 'acceptance'}));

    expect(accepted.accepted, 'acceptance');
    expect(none.accepted, isNull);
  });

  test('a routine is read with its header and key and is not a task', () {
    final routine = TrackerItem.fromJson(
      _row(
        0,
        more: {
          'key': 'issues',
          'folder': 'routines/issues',
          'status': null,
          'is_routine': true,
          'routine': {
            'status': 'open',
            'rule': 'every 30m',
            'zone': 'Asia/Almaty',
            'next': '2026-12-14T09:30:00+05:00',
            'runner': 'command_then_agent',
            'command': 'tool/issues.sh',
            'agent': 'claude',
            'limit': 600,
            'run': 'issues-12',
            'phase': 'command',
            'run_started': '2026-12-14T09:00:00+05:00',
            'phase_started': '2026-12-14T09:00:00+05:00',
            'runs': 12,
          },
        },
      ),
    );
    final added = TrackerItem.fromJson(
      _row(90, more: {'routine_origin': 'issues'}),
    );
    final list = TrackerList(
      project: '/p',
      exists: true,
      revision: 1,
      items: [added, TrackerItem.fromJson(_row(91))],
      aliases: const {},
      notes: null,
      routines: [routine],
    );

    expect(routine.isRoutine, isTrue);
    expect(routine.isTask, isFalse);
    expect(routine.routineKey, 'issues');
    expect(routine.ref, const TrackerRoutineKey('issues'));
    expect(added.routineOrigin, 'issues');
    final header = routine.routine!;
    expect(header.status, RoutineStatus.open);
    expect(header.runner, RoutineRunner.commandThenAgent);
    expect(header.rule, 'every 30m');
    expect(header.zone, 'Asia/Almaty');
    expect(header.next, DateTime.utc(2026, 12, 14, 4, 30));
    expect(header.command, 'tool/issues.sh');
    expect(header.limit, 600);
    expect(header.run, 'issues-12');
    expect(header.phase, RoutinePhase.command);
    expect(header.runs, 12);
    expect(list.tasksOf(null).map((item) => item.number), [90, 91]);
    expect(list.openCount(), 2, reason: 'a periodic task counts in no list');
    expect(list.routine('issues'), same(routine));
    expect(list.itemOf(const TrackerRoutineKey('issues')), same(routine));
    expect(list.tasksOfRoutine('issues').map((item) => item.number), [90]);
  });

  test('the release fields are read, and default when the row has none', () {
    final release = TrackerItem.fromJson(
      _row(7, more: {'is_release': true, 'next': true}),
    );
    final task = TrackerItem.fromJson(
      _row(8, more: {'release': 7, 'found_in': 3}),
    );
    final plain = TrackerItem.fromJson(_row(9));

    expect(release.isRelease, isTrue);
    expect(release.next, isTrue);
    expect(task.release, 7);
    expect(task.foundIn, 3);
    expect(task.isRelease, isFalse);
    expect(plain.isRelease, isFalse);
    expect(plain.next, isFalse);
    expect(plain.release, isNull);
    expect(plain.foundIn, isNull);
  });

  test(
    'an item without the mark but on a stage is in the cycle, as the '
    'desk takes it; one with neither, or a key of no key\'s shape, is not',
    () {
      const workflow = TrackerWorkflowRef(
        origin: 'standard',
        cycles: (
          task: [TrackerStageMark(id: 'build', name: 'Build')],
          epic: [TrackerStageMark(id: 'plan', name: 'Plan', gate: true)],
        ),
      );
      TrackerItem item(String? stage) => TrackerItem.fromJson(
        _row(5, more: {'stage': stage, 'marked': false}),
      );

      expect(workflow.cycleOf(item('build'))?.single.id, 'build');
      expect(workflow.cycleOf(item(null)), isNull);
      expect(workflow.cycleOf(item('Build Stage')), isNull);
    },
  );

  test('a task goes without the stages its type is not for; an epic and a '
      'task without a type go by them all (task 104)', () {
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'standard',
      'cycles': {
        'task': [
          {
            'id': 'design',
            'name': 'Design',
            'except': ['bug', 'idea'],
          },
          {'id': 'build', 'name': 'Build'},
        ],
        'epic': [
          {
            'id': 'plan',
            'name': 'Plan',
            'except': ['bug'],
          },
        ],
      },
    });
    TrackerItem task(String? type) =>
        TrackerItem.fromJson(_row(5, more: {'stage': 'build', 'type': type}));

    // A type of a project's own in except is kept by its key (task 424).
    expect(workflow.cycles.task.first.except, {
      TrackerTypeKey.bug,
      TrackerTypeKey.fromWire('idea'),
    });
    expect(workflow.cycleOf(task('bug'))?.map((s) => s.id), ['build']);
    expect(workflow.cycleOf(task('idea'))?.map((s) => s.id), ['build']);
    expect(workflow.cycleOf(task('debt'))?.map((s) => s.id), [
      'design',
      'build',
    ]);
    expect(workflow.cycleOf(task(null))?.length, 2);
    final epic = TrackerItem.fromJson(
      _row(6, more: {'is_epic': true, 'stage': 'plan', 'type': 'bug'}),
    );
    expect(workflow.cycleOf(epic)?.single.id, 'plan');
    // A helper from before the types offers the standard ones, and a new
    // task is a feature.
    expect(workflow.types, isNull);
    expect(workflow.offered, TrackerTypeKey.standard);
    expect(workflow.defaultType, TrackerTypeKey.feature);
    expect(workflow.type(TrackerTypeKey.feature), isNull);
  });

  group("a project's types (task 424)", () {
    TrackerItem task(String? type) =>
        TrackerItem.fromJson(_row(5, more: {'stage': 'build', 'type': type}));
    List<String>? ids(List<TrackerStageMark>? cycle) =>
        cycle?.map((stage) => stage.id).toList();
    // The workflow's own `# Задача`: the feature's whole cycle, its except
    // as written.
    final feature = [
      {
        'id': 'design',
        'name': 'Design',
        'except': ['bug'],
      },
      {'id': 'build', 'name': 'Build'},
    ];
    TrackerWorkflowRef summary(
      List<Map<String, Object?>> types, {
      bool taskStages = true,
      Object? defaultType = 'post',
    }) => TrackerWorkflowRef.fromJson({
      'origin': 'project',
      // The helper says none for a `# Задача` of no stages.
      'cycles': {'task': taskStages ? feature : null, 'epic': <Object?>[]},
      'types': types,
      'default_type': defaultType,
    });

    test('a key is any word of a key\'s shape but none', () {
      expect(TrackerTypeKey.fromWire('feature'), TrackerTypeKey.feature);
      expect(TrackerTypeKey.fromWire('post')?.key, 'post');
      expect(TrackerTypeKey.fromWire('long-read2')?.key, 'long-read2');
      expect(TrackerTypeKey.fromWire('9')?.key, '9');
      expect(TrackerTypeKey.fromWire('a' * 40)?.key, 'a' * 40);
      for (final word in [
        'Post!', 'Post', 'none', '', '-post', 'my post', 'a' * 41, 4, null, //
      ]) {
        expect(TrackerTypeKey.fromWire(word), isNull, reason: '$word');
      }
    });

    test('the summary says each type: its name, sign, picture, colour, '
        'whether it is offered, its problem and its cycle', () {
      final workflow = summary([
        trackerTypeJson(
          'post',
          name: 'Пост',
          sign: 'comment',
          colour: 'orange',
          stages: ['draft', 'out'],
        ),
        trackerTypeJson(
          'feature',
          name: 'Фича',
          sign: 'sparkles',
          colour: 'sky',
        ),
        trackerTypeJson(
          'shot',
          sign: 'shot.svg',
          icon: {
            'path': '/dev/app/.saqlume/tracker/types/shot.svg',
            'size': 512,
            'modified': 1765000000.25,
          },
          colour: 'teal',
        ),
        trackerTypeJson(
          'old',
          colour: 'mauve',
          offered: false,
          problem: 'its file extends a type the project has not',
          stages: null,
        ),
        trackerTypeJson('Bad!'),
      ]);

      expect(workflow.types?.map((type) => type.key.key), [
        'post',
        'feature',
        'shot',
        'old',
      ]);
      final post = workflow.type(TrackerTypeKey.fromWire('post')!)!;
      expect(post.name, 'Пост');
      expect(post.sign, 'comment');
      expect(post.icon, isNull);
      expect(post.hue, SectionHue.orange);
      expect(post.offered, isTrue);
      expect(post.problem, isNull);
      expect(ids(post.cycle), ['draft', 'out']);
      expect(post.cycle!.last.gate, isTrue);
      final shot = workflow.type(TrackerTypeKey.fromWire('shot')!)!;
      expect(shot.sign, 'shot.svg');
      expect(
        shot.icon,
        const TrackerTypeIcon(
          path: '/dev/app/.saqlume/tracker/types/shot.svg',
          size: 512,
          modified: 1765000000.25,
        ),
      );
      expect(shot.hue, SectionHue.teal);
      final old = workflow.type(TrackerTypeKey.fromWire('old')!)!;
      expect(old.hue, SectionHue.grey, reason: 'a colour of no name');
      expect(old.offered, isFalse);
      expect(old.problem, 'its file extends a type the project has not');
      expect(old.cycle, isNull);
      expect(workflow.type(TrackerTypeKey.bug), isNull);

      expect(workflow.offered.map((key) => key.key), [
        'post',
        'feature',
        'shot',
      ]);
      expect(workflow.defaultType?.key, 'post');
      expect(summary(const [], defaultType: null).defaultType, isNull);
    });

    // The helper names the level of a type's top file, none when no file
    // gives it: that, and not the words of its problem, makes it missing.
    // A helper of before says no level, and then no type is missing.
    test('a type no file gives is missing by its origin of none, whatever '
        'its problem says', () {
      final workflow = summary([
        trackerTypeJson(
          'lost',
          offered: false,
          origin: null,
          problem: 'Any words at all.',
          stages: null,
        ),
        trackerTypeJson(
          'broken',
          offered: false,
          problem: 'No file gives the type broken.',
          stages: null,
        ),
        trackerTypeJson('mine', origin: 'user'),
        {...trackerTypeJson('before', stages: null)}..remove('origin'),
      ]);
      TrackerTypeInfo type(String key) =>
          workflow.type(TrackerTypeKey.fromWire(key)!)!;

      expect(type('lost').missing, isTrue);
      expect(type('lost').origin, isNull);
      expect(type('broken').missing, isFalse);
      expect(type('broken').origin, 'project');
      expect(type('mine').missing, isFalse);
      expect(type('mine').origin, 'user');
      expect(type('before').missing, isFalse, reason: 'a helper of before');
      expect(type('before').origin, isNull);
    });

    test("a task goes by its type's cycle; one whose type the project has "
        'not, or one that does not apply, by none', () {
      final workflow = summary([
        trackerTypeJson('post', stages: ['draft', 'out']),
        trackerTypeJson('feature', stages: ['build', 'done']),
        trackerTypeJson('old', offered: false, stages: null),
      ]);

      expect(ids(workflow.cycleOf(task('post'))), ['draft', 'out']);
      // The helper took the feature's variant: no except is taken here.
      expect(ids(workflow.cycleOf(task('feature'))), ['build', 'done']);
      expect(workflow.cycleOf(task('old')), isNull);
      expect(workflow.cycleOf(task('bug')), isNull);
      expect(workflow.cycleOf(task('chore')), isNull);
      // The kind the owner pressed, before the helper answers.
      expect(
        ids(
          workflow.cycleOf(
            task('feature'),
            type: TrackerTypeKey.fromWire('post'),
          ),
        ),
        ['draft', 'out'],
      );
      final epic = TrackerItem.fromJson(
        _row(6, more: {'is_epic': true, 'stage': 'build', 'type': 'old'}),
      );
      expect(workflow.cycleOf(epic), isEmpty, reason: "the epic's cycle");
    });

    test('a task of no type goes by the whole cycle of the feature while it '
        'is offered, else by the first type offered', () {
      final both = summary([
        trackerTypeJson('post', stages: ['draft', 'out']),
        trackerTypeJson('feature', stages: ['build']),
      ]);
      expect(ids(both.cycleOf(task(null))), ['design', 'build']);
      expect(both.cycleOf(task(null))!.first.except, {TrackerTypeKey.bug});

      final post = summary([
        trackerTypeJson('post', stages: ['draft', 'out']),
        trackerTypeJson('feature', offered: false),
      ]);
      expect(ids(post.cycleOf(task(null))), ['draft', 'out']);
      // The feature offered with no `# Задача` of stages: the first type.
      final bare = summary([
        trackerTypeJson('post', stages: ['draft', 'out']),
        trackerTypeJson('feature', stages: ['build']),
      ], taskStages: false);
      expect(ids(bare.cycleOf(task(null))), ['draft', 'out']);
      final none = summary([
        trackerTypeJson('post', offered: false, stages: null),
      ], defaultType: null);
      expect(none.cycleOf(task(null)), isNull);
    });
  });

  test('an answer of a helper from before the stages reads as no stages', () {
    final list = TrackerList.fromJson({
      'project': '/Users/owner/dev/app',
      'exists': true,
      'revision': 1,
      'items': [_row(5)],
      'aliases': <String, Object?>{},
      'notes': null,
    });
    final task = TrackerTask.fromJson({
      'item': _row(5),
      'folder': '/Users/owner/dev/app/.saqlume/tracker/5-pay',
      'body': '',
      'entries': <Object?>[],
      'files': <Object?>[],
    });

    expect(list.workflow, isNull);
    final item = list.items.single;
    expect(item.stage, isNull);
    expect(item.entered, isEmpty);
    expect(item.skipped, isEmpty);
    expect(item.atGate, isNull);
    expect(item.marked, isFalse);
    expect(item.waitSince, isNull);
    expect(task.skipReasons, isEmpty);
  });

  test('the answer about one task says why each skipped stage was', () {
    final task = TrackerTask.fromJson({
      'item': _row(
        5,
        more: {
          'skipped': ['b'],
        },
      ),
      'folder': '/Users/owner/dev/app/.saqlume/tracker/5-pay',
      'body': '',
      'entries': <Object?>[],
      'files': <Object?>[],
      'skip_reasons': {'b': 'Not needed at all.', 'c': 7},
      'skip_by': {
        'b': {'by': 'sq-#5', 'at': '2026-12-14T16:02:30+05:00'},
        'c': {'at': '2026-12-14T16:02:30+05:00'},
      },
    });

    expect(task.skipReasons, {'b': 'Not needed at all.'});
    // Who skipped it and when (task 322); one without a name is passed over.
    expect(task.skippers.keys, ['b']);
    expect(task.skippers['b']!.by, 'sq-#5');
    expect(task.skippers['b']!.at, DateTime.parse('2026-12-14T11:02:30Z'));
  });

  // Task 322: the stays of its stages and an epic's rows, as the helper's
  // `visitObject` and `epicTaskRow` write them.
  test('the answer about one task carries the stays of its stages', () {
    final task = TrackerTask.fromJson({
      'item': _row(5),
      'folder': '/Users/owner/dev/app/.saqlume/tracker/5-pay',
      'body': '',
      'entries': <Object?>[],
      'files': <Object?>[],
      'stage_visits': [
        {
          'stage': 'review',
          'entered': '2026-12-14T10:00:00+05:00',
          'left': '2026-12-14T12:10:00+05:00',
          'away': 0,
          'handovers': 1,
          'waited': 2400,
          'waiting_since': null,
          'passed': 'words',
          'outcomes': [
            {'at': '2026-12-14T12:10:00+05:00', 'text': 'Два круга.'},
          ],
          'files': [
            {'at': '2026-12-14T11:00:00+05:00', 'name': 'review-r1.md'},
          ],
          'came_back': {
            'at': '2026-12-14T10:00:00+05:00',
            'from': 'verify',
            'by_owner': true,
            'words': ['переделай'],
          },
          'reworks': <Object?>[],
          'rounds': [
            {
              'at': '2026-12-14T10:30:00+05:00',
              'round': 1,
              'reviewer': 'codex',
              'corrected': false,
              'models': {'reviewer': 'gpt-6.2-sol', 'effort': 'xhigh'},
              'findings': [
                {
                  'title': 'Карточка мигает',
                  'verdict': 'defect',
                  'fate': 'fix',
                  'rule': 'Д1',
                  'severity': 'important',
                  'from_fix': false,
                },
                {
                  'title': 'Старая',
                  'verdict': 'defect',
                  'fate': 'fix',
                  'rule': null,
                  'severity': null,
                  'from_fix': true,
                },
                {
                  'title': 'Серый',
                  'verdict': 'not_defect',
                  'fate': 'none',
                  'rule': 'Н1',
                  'severity': null,
                  'from_fix': false,
                },
                {'title': 'Чужая', 'verdict': 'odd'},
              ],
            },
            {
              'at': '2026-12-14T11:30:00+05:00',
              'no_round': 'мелкая правка',
              'findings': <Object?>[],
            },
          ],
        },
        {'stage': 'verify'},
        {
          'stage': 'verify',
          'entered': '2026-12-14T12:10:00+05:00',
          'left': null,
          'waiting_since': '2026-12-14T12:30:00+05:00',
        },
      ],
      'epic_tasks': [
        {
          'number': 4,
          'title': 'Задача',
          'status': 'working',
          'stage': 'build',
          'archived': false,
          'rounds': 2,
          'returns': 1,
          'critical': 0,
          'important': 1,
          'minor': 1,
          'unrated': 1,
          'not_defect': 1,
          'unconfirmed': 1,
          'from_fix': 1,
        },
        {'title': 'без номера'},
      ],
    });

    expect(task.visits.map((visit) => visit.stage), ['review', 'verify']);
    final review = task.visits.first;
    expect(review.left, DateTime.parse('2026-12-14T07:10:00Z'));
    expect(review.waited, const Duration(minutes: 40));
    expect(review.handovers, 1);
    expect(review.passed, TrackerGatePass.words);
    expect(review.outcomes.single.text, 'Два круга.');
    expect(review.files.single.name, 'review-r1.md');
    expect(review.cameBack?.from, 'verify');
    expect(review.cameBack?.byOwner, isTrue);
    expect(review.cameBack?.words, ['переделай']);
    final round = review.rounds.first;
    expect(round.round, 1);
    expect(round.models, {'reviewer': 'gpt-6.2-sol', 'effort': 'xhigh'});
    // A finding of a verdict this build does not know is passed over.
    expect(round.findings, hasLength(3));
    expect(round.defects(TrackerFindingSeverity.important), 1);
    expect(round.defects(null), 1);
    expect(round.count(TrackerFindingVerdict.notDefect), 1);
    expect(round.fromFix, 1);
    expect(round.findings.first.rule, 'Д1');
    // A helper of the scale before sends p1 and p2 (2026-12-14).
    for (final (old, now) in [
      ('p1', TrackerFindingSeverity.critical),
      ('p2', TrackerFindingSeverity.important),
    ]) {
      final finding = TrackerRoundFinding.tryFromJson({
        'title': 't',
        'verdict': 'defect',
        'fate': 'fix',
        'severity': old,
      });
      expect(finding?.severity, now, reason: old);
    }
    expect(review.rounds.last.noRound, 'мелкая правка');
    expect(review.rounds.last.round, isNull);
    final verify = task.visits.last;
    expect(verify.left, isNull);
    expect(verify.waitingSince, DateTime.parse('2026-12-14T07:30:00Z'));
    expect(verify.passed, isNull);

    final row = task.epicTasks.single;
    expect(row.number, 4);
    expect(row.stage, 'build');
    expect(
      [
        row.rounds,
        row.returns,
        row.critical,
        row.important,
        row.minor,
        row.unrated,
      ],
      [2, 1, 0, 1, 1, 1],
    );
    expect([row.notDefect, row.unconfirmed, row.fromFix], [1, 1, 1]);
  });

  test('an answer without stays has none', () {
    final task = TrackerTask.fromJson({
      'item': _row(5),
      'folder': '',
      'body': '',
      'entries': <Object?>[],
      'files': <Object?>[],
    });
    expect(task.visits, isEmpty);
    expect(task.epicTasks, isEmpty);
  });

  test('the events of a change answer read with what each needs', () {
    final events = TrackerStageEvent.listOf({
      'events': [
        {
          'id': '1-2',
          'number': 1,
          'session': 'claude a1',
          'text': '[event 1-2] Saqlume: go on.',
        },
        // One the window cannot print: no holder, or no text.
        {'id': '1-3', 'number': 1, 'text': '[event 1-3] Saqlume: lost.'},
        {'id': '1-4', 'number': 1, 'session': 'claude a1'},
      ],
    });

    expect(events, hasLength(1));
    expect(events.single.id, '1-2');
    expect(events.single.number, 1);
    expect(events.single.session, 'claude a1');
    expect(events.single.text, '[event 1-2] Saqlume: go on.');
    expect(TrackerStageEvent.listOf({}), isEmpty);
  });

  test('archive row reads kind, tags, cycle and stage fields', () {
    final row = TrackerArchiveRow.fromJson({
      'number': 6,
      'kind': 'task',
      'status': 'done',
      'title': 'Pay',
      'path': '6-pay',
      'commit': 'abc1234',
      'type': 'bug',
      'tags': ['ui', 'pay'],
      'cycle': [
        {'id': 'plan', 'name': 'Plan', 'gate': true},
        {'id': 'requirements', 'name': 'Requirements', 'optional': true},
        {'id': 'build', 'name': 'Build'},
      ],
      'stage': 'build',
      'entered': ['plan', 'build'],
      'skipped': ['requirements'],
    });

    expect(row.type, TrackerTypeKey.bug);
    expect(row.tags, ['ui', 'pay']);
    expect(
      [
        for (final stage in row.cycle!)
          (stage.id, stage.name, stage.gate, stage.optional),
      ],
      [
        ('plan', 'Plan', true, false),
        ('requirements', 'Requirements', false, true),
        ('build', 'Build', false, false),
      ],
    );
    expect(row.stage, 'build');
    expect(row.entered, ['plan', 'build']);
    expect(row.skipped, ['requirements']);
    // The item a view shows of it keeps them.
    final item = row.toItem();
    expect(item.type, TrackerTypeKey.bug);
    expect(item.tags, ['ui', 'pay']);
    expect(item.stage, 'build');
    expect(item.entered, ['plan', 'build']);
    expect(item.skipped, ['requirements']);
  });

  /// Task 182: who held a task when it closed, and who held one and let
  /// go of it; none from a helper from before them.
  test('an archive row and an item read who held them', () {
    final row = TrackerArchiveRow.fromJson({
      'number': 6,
      'kind': 'task',
      'status': 'done',
      'title': 'Pay',
      'path': '6-pay',
      'commit': 'abc1234',
      'held_by': 'claude 7f3a',
    });
    expect(row.heldBy, 'claude 7f3a');
    final old = TrackerArchiveRow.fromJson({
      'number': 7,
      'kind': 'task',
      'status': 'dropped',
      'path': '7-old',
      'commit': 'abc1234',
    });
    expect(old.heldBy, isNull);

    final item = TrackerItem.fromJson({
      'number': 8,
      'folder': '8-x',
      'status': 'done',
      'held_by': 'codex t-1',
      'held_before': ['claude a', 'claude b'],
    });
    expect(item.heldBy, 'codex t-1');
    expect(item.heldBefore, ['claude a', 'claude b']);
    final older = TrackerItem.fromJson({'number': 9, 'folder': '9-y'});
    expect(older.heldBy, isNull);
    expect(older.heldBefore, isEmpty);
    expect(older.closeOrder, isNull);
    expect(old.heldBefore, isEmpty);
    expect(old.closeOrder, isNull);

    // The first review of task 182, findings 2 and 6: who let go of it
    // before its close, and the place of the close.
    final passed = TrackerArchiveRow.fromJson({
      'number': 10,
      'kind': 'task',
      'status': 'done',
      'path': '10-p',
      'commit': 'abc1234',
      'held_by': 'claude b',
      'held_before': ['claude a'],
      'close_order': 4,
    });
    expect(passed.heldBefore, ['claude a']);
    expect(passed.closeOrder, 4);
    expect(
      TrackerItem.fromJson({'number': 11, 'folder': '11-z', 'close_order': 5})
          .closeOrder,
      5,
    );
  });

  test('an old archive row has no cycle', () {
    final old = TrackerArchiveRow.fromJson({
      'number': 7,
      'kind': 'task',
      'status': 'done',
      'title': 'Old',
      'path': '7-old',
      'commit': 'abc1234',
    });
    expect(old.cycle, isNull);
    expect(old.type, isNull);
    expect(old.tags, isEmpty);
    expect(old.stage, isNull);
    expect(old.entered, isEmpty);
    expect(old.skipped, isEmpty);
    // A snapshot the helper could not read: a cycle, empty.
    final unread = TrackerArchiveRow.fromJson({
      'number': 8,
      'kind': 'task',
      'path': '8-lost',
      'commit': 'abc1234',
      'cycle': <Object?>[],
    });
    expect(unread.cycle, isEmpty);
  });

  test(
    'an archive row of a release reads as one, with the release of a task',
    () {
      final release = TrackerArchiveRow.fromJson({
        'number': 5,
        'kind': 'release',
        'status': 'closed',
        'title': 'Hotfix',
        'epic': null,
        'release': null,
        'path': '5-hotfix',
        'created': '2026-12-01 10:00',
        'closed': '2026-12-02 10:00',
        'commit': 'abc1234',
      });
      final task = TrackerArchiveRow.fromJson({
        'number': 6,
        'kind': 'task',
        'status': 'done',
        'title': 'Pay',
        'epic': null,
        'release': 5,
        'path': '6-pay',
        'commit': 'abc1234',
      });
      final old = TrackerArchiveRow.fromJson({
        'number': 7,
        'kind': 'task',
        'status': 'done',
        'title': 'Old',
        'path': '7-old',
        'commit': 'abc1234',
      });

      expect(release.isRelease, isTrue);
      expect(release.isEpic, isFalse);
      expect(release.status, isNull);
      expect(release.toItem().isRelease, isTrue);
      expect(task.isRelease, isFalse);
      expect(task.status, TrackerStatus.done);
      expect(task.release, 5);
      expect(task.toItem().release, 5);
      expect(old.release, isNull);
    },
  );

  test('the workflow gives the release cycle and the releases mode', () {
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'standard',
      'cycles': {
        'task': [
          {'id': 'build', 'name': 'Build'},
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan'},
        ],
        'release': [
          {'id': 'compose', 'name': 'Compose', 'gate': true},
          {'id': 'ship', 'name': 'Ship'},
        ],
      },
      'releases': true,
    });
    final release = TrackerItem.fromJson(
      _row(5, more: {'is_release': true, 'marked': true}),
    );
    final task = TrackerItem.fromJson(_row(6, more: {'marked': true}));
    final off = TrackerWorkflowRef.fromJson({'origin': 'standard'});

    expect(workflow.releasesOn, isTrue);
    expect(workflow.cycle(TrackerCycleKind.release).map((s) => s.id), [
      'compose',
      'ship',
    ]);
    expect(workflow.cycleOf(release)?.map((s) => s.id), ['compose', 'ship']);
    expect(workflow.cycleOf(task)?.single.id, 'build');
    expect(TrackerWorkflowRef.kindOf(release), TrackerCycleKind.release);
    expect(off.releasesOn, isFalse);
    expect(off.releaseCycle, isEmpty);
  });

  test('the open releases come with the next first, then by number', () {
    final list = TrackerList.fromJson({
      'project': '/Users/owner/dev/app',
      'exists': true,
      'revision': 1,
      'items': [
        _row(9, more: {'is_release': true, 'status': null}),
        _row(4, more: {'is_release': true, 'status': null}),
        _row(7, more: {'is_release': true, 'status': null, 'next': true}),
        _row(
          3,
          more: {
            'is_release': true,
            'status': null,
            'closed': '2026-12-02 10:00',
          },
        ),
        _row(11, more: {'release': 4, 'status': 'working'}),
        _row(12, more: {'release': 4, 'status': 'dropped'}),
        _row(10, more: {'release': 4, 'status': 'review'}),
        _row(13, more: {'release': 9}),
        _row(14),
      ],
      'aliases': <String, Object?>{},
      'notes': null,
      // Done tasks are archived: the summary counts them per release.
      'archive': {
        'version': 'v1',
        'writable': true,
        'epics': <String, Object?>{},
        'releases': {'4': 3, 'x': 1},
      },
    });
    final old = TrackerList.fromJson({
      'project': '/Users/owner/dev/app',
      'items': <Object?>[],
      'archive': {'version': 'v1', 'epics': <String, Object?>{}},
    });

    expect(list.releases().map((r) => r.number), [7, 4, 9]);
    expect(list.tasksOfRelease(4).map((t) => t.number), [11, 12, 10]);
    expect(list.releaseCount(4), (done: 3, total: 5));
    expect(old.releaseCount(4), (done: 0, total: 0));
    expect(list.releaseCount(7), (done: 0, total: 0));
    expect(list.tasksOf(null).map((t) => t.number), [11, 12, 10, 13, 14]);
    expect(list.openCount(), 4);
  });

  group('the task type and the deferred status (task 76)', () {
    test('the type reads the three kinds and a key of a project\'s own, '
        'none for a word of no key\'s shape', () {
      expect(TrackerTypeKey.fromWire('feature'), TrackerTypeKey.feature);
      expect(TrackerTypeKey.fromWire('bug'), TrackerTypeKey.bug);
      expect(TrackerTypeKey.fromWire('debt'), TrackerTypeKey.debt);
      expect(TrackerTypeKey.fromWire('idea')?.key, 'idea');
      expect(TrackerTypeKey.fromWire('Idea!'), isNull);
      expect(TrackerTypeKey.fromWire(null), isNull);
      expect(TrackerStatus.fromWire('deferred'), TrackerStatus.deferred);

      final list = TrackerList.fromJson({
        'project': '/Users/owner/dev/app',
        'items': [
          _row(1, more: {'type': 'bug'}),
          _row(2, more: {'type': 'Idea!'}),
          _row(3),
          _row(4, more: {'type': 'idea'}),
        ],
      });
      expect(list.items.map((item) => item.type), [
        TrackerTypeKey.bug,
        null,
        null,
        TrackerTypeKey.fromWire('idea'),
      ]);
    });

    test('an epic counts no deferred task, a release counts it in its total, '
        'and the open count leaves it out', () {
      final list = TrackerList.fromJson({
        'project': '/Users/owner/dev/app',
        'items': [
          _row(1, more: {'is_epic': true, 'status': null}),
          _row(2, more: {'epic': 1, 'status': 'done'}),
          _row(3, more: {'epic': 1, 'status': 'deferred'}),
          _row(4, more: {'epic': 1, 'status': 'open'}),
          _row(5, more: {'is_release': true, 'status': null}),
          _row(6, more: {'release': 5, 'status': 'deferred'}),
          _row(7, more: {'release': 5, 'status': 'done'}),
          _row(8, more: {'status': 'deferred'}),
        ],
      });

      expect(list.epicCount(1), (done: 1, total: 2));
      expect(list.releaseCount(5), (done: 1, total: 2));
      expect(list.openCount(), 1);
      expect(list.deferredCount(), 3);
      expect(list.deferredTasks().map((t) => t.number), [8, 6, 3]);
    });

    test('the wire of a type and a deferred new task', () {
      expect(
        const TrackerSetType(number: 4, type: TrackerTypeKey.debt).toJson(),
        {'kind': 'set_type', 'number': 4, 'type': 'debt'},
      );
      expect(
        const TrackerAddTask(
          title: 'Fix',
          type: TrackerTypeKey.bug,
          deferred: true,
        ).toJson(),
        {'kind': 'add_task', 'title': 'Fix', 'type': 'bug', 'deferred': true},
      );
      expect(const TrackerAddTask(title: 'Fix').toJson(), {
        'kind': 'add_task',
        'title': 'Fix',
      });
      // A project's own type goes by its key (task 424).
      final post = TrackerTypeKey.fromWire('post')!;
      expect(TrackerSetType(number: 4, type: post).toJson(), {
        'kind': 'set_type',
        'number': 4,
        'type': 'post',
      });
      expect(TrackerAddTask(title: 'Out', type: post).toJson(), {
        'kind': 'add_task',
        'title': 'Out',
        'type': 'post',
      });
    });
  });

  test("a holder's process comes with the item and the event (task 179)", () {
    final item = TrackerItem.fromJson({
      'number': 2,
      'folder': '2',
      'session': 'claude a1',
      'session_process': {'pid': 7, 'start_time': 1765000000123456, 'uid': 501},
    });
    final events = TrackerStageEvent.listOf({
      'events': [
        {
          'id': '2-1',
          'number': 2,
          'session': 'claude a1',
          'text': 'x',
          'process': {'pid': 7, 'start_time': 1765000000123456},
        },
        {'id': '2-2', 'number': 2, 'session': 'claude a1', 'text': 'y'},
      ],
    });
    const process = TrackerProcess(pid: 7, startTime: 1765000000123456);

    expect(item.sessionProcess, process);
    expect(events.map((event) => event.process), [process, null]);
    expect(TrackerProcess.fromJson({'pid': 7}), isNull);
    final started = DateTime.fromMicrosecondsSinceEpoch(
      1765000000123000,
      isUtc: true,
    );
    expect(process.isRow(7, started), isTrue, reason: 'to the millisecond');
    expect(process.isRow(8, started), isFalse);
    expect(process.isRow(7, started.add(const Duration(seconds: 1))), isFalse);
  });

  test('a list without fields reads as before (task 425)', () {
    final list = TrackerList.fromJson({
      'project': '/Users/owner/dev/app',
      'items': [_row(4)],
      'workflow': {
        'origin': 'project',
        'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
        'types': [trackerTypeJson('feature')],
        'default_type': 'feature',
      },
      'archive': {'version': 'v1', 'epics': <String, Object?>{}},
    });
    final row = TrackerArchiveRow.fromJson({
      'number': 2,
      'kind': 'task',
      'status': 'done',
      'title': 'Old',
      'path': '2-old',
      'commit': 'c',
    });

    expect(list.items.single.fields, isEmpty);
    expect(list.workflow!.type(TrackerTypeKey.feature)!.fields, isEmpty);
    expect(list.workflow!.fieldsOf(null), isEmpty);
    expect(row.fields, isEmpty);
    expect(row.toItem().fields, isEmpty);
  });
}
