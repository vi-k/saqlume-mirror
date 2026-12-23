import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/app_dialog.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/shared/app_buttons.dart';
import 'package:saqlume/tracker/tracker_acts.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerSetFields, TrackerTypeKey;

import '../support/action_log_heard.dart';
import '../support/snapshot_fixtures.dart';
import '../support/widget_calls.dart';

/// What no line of the journal may hold (the requirements of task 356).
const _conversation = '7bf3895b-e015-4724-af20-a6c2b541054f';
const _row = 'process-claude-501-3744-1797175468642510';

void main() {
  AgentSession session() => AgentSession.fromJson({
    ...agentSessionJson(id: _row, vendor: 'claude'),
    'name': 'secret name',
    'cwd': '/Users/ann/secret folder',
    'conversation_id': _conversation,
  });

  group('a line of an action', () {
    late List<Map<String, Object?>> said;

    setUp(() => said = actionsHeard());

    Future<Map<String, Object?>> only() async {
      await actionLog.flush();
      return said.single..remove('timestamp');
    }

    test('has the session by its ids, with no name and no folder', () async {
      act(Act(OwnerAction.sessionStop, session: session()));
      expect(await only(), {
        'event': 'session_stop',
        'agent': 'claude',
        'session_id': _conversation,
        'row_id': _row,
      });
    });

    test('has every field it was given, and no other', () async {
      act(
        const Act(
          OwnerAction.itemEdit,
          by: ActBy.key,
          place: ActOf.card,
          what: ActOf.stageRule,
          to: ActOf.toNew,
          row: 'tbb0b8993',
          item: 356,
          file: '/Users/ann/secret/plan.MD',
          option: 2,
          count: 3,
          on: false,
        ),
      );
      expect(await only(), {
        'event': 'item_edit',
        'by': 'key',
        'place': 'card',
        'what': 'stage_rule',
        'to': 'to_new',
        'row_id': 'tbb0b8993',
        'item': 356,
        'file': 'md',
        'option': 2,
        'count': 3,
        'on': false,
      });
    });

    test('has the type of a task by its key, a project\'s own as well as a '
        'standard one (task 424)', () async {
      act(
        Act(
          OwnerAction.itemEdit,
          item: 12,
          what: ActOf.type,
          toType: TrackerTypeKey.fromWire('post'),
        ),
      );
      expect(await only(), {
        'event': 'item_edit',
        'what': 'type',
        'to': 'post',
        'item': 12,
      });
      act(
        const Act(
          OwnerAction.trackerView,
          what: ActOf.filterType,
          toType: TrackerTypeKey.debt,
          on: true,
        ),
      );
      await actionLog.flush();
      expect(said.last..remove('timestamp'), {
        'event': 'tracker_view',
        'what': 'filter_type',
        'to': 'debt',
        'on': true,
      });
    });

    test('has the field of a task by its key (task 425)', () async {
      act(
        trackerAct(
          const TrackerSetFields(
            number: 12,
            fields: {'day': null},
            expected: {'day': '2026-12-23'},
          ),
        )!,
      );
      expect(await only(), {
        'event': 'item_edit',
        'what': 'field',
        'to': 'day',
        'item': 12,
        'on': false,
      });
    });

    test('has what the centre shows under it', () async {
      addTearDown(() => actionLog.scene = null);
      actionLog.scene = () => const ActScene(
        centre: ActOf.console,
        row: 'bb0b8993',
        tab: ActOf.file,
        item: 12,
        file: '/Users/ann/notes/secret.txt',
      );
      act(const Act(OwnerAction.quit));
      expect(await only(), {
        'event': 'quit',
        'centre': 'console',
        'centre_row': 'bb0b8993',
        'centre_tab': 'file',
        'centre_item': 12,
        'centre_file': 'txt',
      });
    });

    test('a scene that cannot be told leaves the line without it', () async {
      addTearDown(() => actionLog.scene = null);
      actionLog.scene = () => throw StateError('the window is going');
      act(const Act(OwnerAction.quit));
      expect(await only(), {'event': 'quit'});
    });
  });

  test('an id is one only in the shapes the app gives them', () {
    const ids = [
      _conversation,
      _row,
      'job-claude-501-bb0b8993',
      'thread-codex-501-$_conversation',
      'viewer-claude-501-60-100',
      'bb0b8993',
      'tbb0b8993',
      // A terminal's, its eight random digits all letters: one in 2557.
      'tdeadbeef',
    ];
    for (final id in ids) {
      expect(loggedId(id), id);
    }
    for (final words in [
      null, '', 'saqlume', 'saqlume#356', 'plan2', 'release-12', '2026', //
      '/Users/ann', 'ann@example.com', '192.168.0.12', 'deadbeef', //
      'почини 12', 'bb0b8993 secret', 'job-claude-501-secret', '$_row\n',
    ]) {
      expect(loggedId(words), isNull, reason: '$words');
    }
  });

  test('a file is told by a usual extension, never by a part of its name', () {
    const kinds = {
      '/a/b.dart': 'dart',
      '/a/B.MD': 'md',
      '/a/archive.tar.zip': 'zip',
      '/a/letter to.ann': 'other',
      '/a/v1.secret': 'other',
      '/a/Makefile': 'none',
      '/a.folder/Makefile': 'none',
      '/a/.zshrc': 'none',
      '/a/name.': 'other',
    };
    for (final MapEntry(key: path, value: kind) in kinds.entries) {
      expect(loggedFileKind(path), kind, reason: path);
    }
    expect(loggedFileKind(null), isNull);
  });

  group('a line for the file the user sends', () {
    String line(Map<String, Object?> fields) => jsonEncode({
      'timestamp': '2026-12-15T13:05:09.123Z',
      'event': 'suggestion_pressed',
      ...fields,
    });

    test('goes without the words and the name', () {
      expect(
        actionLine(
          line({
            'place': 'strip',
            'how': 'sent',
            'offered_by': 'session',
            'agent': 'claude',
            'session_id': _conversation,
            'row_id': _row,
            'session_name': 'secret name',
            'text': 'secret words',
          }),
        ),
        {
          'source': 'actions',
          'timestamp': '2026-12-15T13:05:09.123Z',
          'event': 'suggestion_pressed',
          'place': 'strip',
          'how': 'sent',
          'offered_by': 'session',
          'agent': 'claude',
          'session_id': _conversation,
          'row_id': _row,
        },
      );
    });

    test('a key of nobody and words under a known one are left out', () {
      final kept = actionLine(
        line({
          'title': 'secret',
          'source': 'secret',
          'what': 'secret words',
          'to': 'Secret',
          'place': '/Users/ann',
          'session_id': 'secret',
          'file': 'secret',
          'item': 'secret',
          'on': 'secret',
          'count': 1.5,
          'option': ['secret'],
        }),
      );
      expect(kept!.keys, ['source', 'timestamp', 'event']);
      expect(kept['source'], 'actions');
    });

    // Task 424: the name of a type of a project's own is its owner's word,
    // as a file's name is; the journal on the Mac keeps it.
    test('a type of a project\'s own goes as custom, a standard one as it '
        'is', () {
      for (final (what, to, sent) in [
        ('type', 'post', 'custom'),
        ('filter_type', 'secret-plan', 'custom'),
        ('type', 'bug', 'bug'),
        ('filter_type', 'debt', 'debt'),
        ('type', 'feature', 'feature'),
        // Another act's word is a word of the app's own.
        ('mode', 'auto', 'auto'),
      ]) {
        expect(
          actionLine(line({'what': what, 'to': to}))?['to'],
          sent,
          reason: '$what $to',
        );
      }
      expect(
        wordsIn(line({'event': 'item_edit', 'what': 'type', 'to': 'post'})),
        isEmpty,
        reason: 'the key kept back is no word let through',
      );
    });

    test('what is no action is no line', () {
      for (final broken in [
        '', '{"timestamp":"2026-12-', '[]', '1', '{"event":"quit"}', //
        '{"timestamp":"secret","event":"quit"}',
        '{"timestamp":"2026-12-15T13:05:09.123Z","event":"secret words"}',
      ]) {
        expect(actionLine(broken), isNull, reason: broken);
      }
    });
  });

  test('the cases hear of a line with a field of its own or with words', () {
    String line(Map<String, Object?> fields) => jsonEncode({
      'timestamp': '2026-12-15T13:05:09.123Z',
      'event': 'session_stop',
      ...fields,
    });
    expect(wordsIn(line({'what': 'stage_rule', 'item': 356})), isEmpty);
    expect(wordsIn(line({'title': 'fix'})), ['title']);
    expect(wordsIn(line({'what': 'fix it'})), ['what']);
    expect(wordsIn(line({'row_id': 'saqlume'})), ['row_id']);
    expect(wordsIn(line({'file': 'plan'})), ['file']);
  });

  group('a press', () {
    late List<Map<String, Object?>> said;

    setUp(() => said = actionsHeard());

    Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(
        home: Material(child: Center(child: child)),
      ),
    );

    testWidgets('is written once, before what it does', (tester) async {
      final order = <String>[];
      actionLog.writeTo((line) => order.add('written'));
      await show(
        tester,
        PlainPress(
          act: const Act(OwnerAction.copyPress, what: ActOf.card),
          onPressed: () => order.add('done'),
          child: const Text('copy'),
        ),
      );
      await tester.tap(find.text('copy'));
      await tester.pump();
      expect(order, ['written', 'done']);
    });

    testWidgets('twice quickly is two, as the button takes it', (tester) async {
      var pressed = 0;
      await show(
        tester,
        PlainPress(
          act: const Act(OwnerAction.copyPress, what: ActOf.card),
          onPressed: () => pressed++,
          child: const Text('copy'),
        ),
      );
      await tester.tap(find.text('copy'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('copy'));
      await tester.pump(const Duration(seconds: 1));
      expect(said, hasLength(pressed));
      expect(pressed, 2);
    });

    testWidgets('on a button that is off is none', (tester) async {
      await show(
        tester,
        const PlainPress(
          act: Act(OwnerAction.copyPress, what: ActOf.card),
          onPressed: null,
          child: Text('copy'),
        ),
      );
      await tester.tap(find.text('copy'), warnIfMissed: false);
      await tester.pump();
      expect(said, isEmpty);
      expect(acted(const Act(OwnerAction.quit), null), isNull);
      expect(actedOn<bool>((on) => Act(OwnerAction.quit, on: on), null), null);
    });

    testWidgets('that opens a dialog is followed by its answer; one put away '
        'has no yes or no', (tester) async {
      late BuildContext at;
      await show(
        tester,
        Builder(
          builder: (context) {
            at = context;
            return const SizedBox();
          },
        ),
      );
      for (final answer in [true, false, null]) {
        final asked = showAppDialog<bool>(
          dialog: ActOf.sessionStop,
          context: at,
          builder: (_) => const Text('sure?'),
        );
        await tester.pumpAndSettle();
        Navigator.of(at).pop(answer);
        await tester.pumpAndSettle();
        expect(await asked, answer);
      }
      expect(
        [for (final each in said) (each['what'], each['on'])],
        [
          ('session_stop', true),
          ('session_stop', false),
          ('session_stop', null),
        ],
      );
      expect({for (final each in said) each['event']}, {'dialog_answer'});
    });
  });

  // The guards: a new button, dialog or event that tells the journal nothing
  // fails here, where what its line is to say is decided.
  group('the sources', () {
    final sources = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path: file.readAsStringSync(),
    };

    test('every event has a line that says what it is, and a place that '
        'writes it', () {
      final list = sources['lib/app/owner_action.dart']!;
      final elsewhere = [
        for (final MapEntry(:key, :value) in sources.entries)
          if (key != 'lib/app/owner_action.dart') value,
      ].join('\n');
      for (final event in OwnerAction.values) {
        expect(
          RegExp('///[^\n]*\n  ${event.name}[,;]').hasMatch(list),
          isTrue,
          reason: '${event.name} has no line over it',
        );
        expect(
          RegExp('OwnerAction\\.${event.name}\\b').hasMatch(elsewhere),
          isTrue,
          reason: '${event.name} is written nowhere',
        );
      }
      for (final word in ActOf.values) {
        expect(
          RegExp('ActOf\\.${word.name}\\b').hasMatch(elsewhere),
          isTrue,
          reason: 'ActOf.${word.name} is said nowhere',
        );
      }
    });

    test('every dialog is shown by showAppDialog, which writes the answer', () {
      for (final MapEntry(:key, :value) in sources.entries) {
        if (key == 'lib/app/app_dialog.dart') continue;
        expect(
          RegExp(r'\bshow(General)?Dialog\b').hasMatch(value),
          isFalse,
          reason: key,
        );
      }
    });

    test('the journal takes no loose words: only the press on a suggestion '
        'gives it any', () {
      for (final MapEntry(:key, :value) in sources.entries) {
        if (key == 'lib/app/action_log.dart') continue;
        expect(value, isNot(contains('actionLog.record(')), reason: key);
        if (key == 'lib/console/chosen_ways.dart') continue;
        expect(value, isNot(contains('suggestionPressed(')), reason: key);
      }
    });

    test('a press that writes nothing is found, and no other', () {
      const source = '''
        TextButton(onPressed: acted(const Act(x), () => go('(')), child: a),
        TextButton(onPressed: () => go(a, b), child: const Text('}')),
        SmallButton(act: Act(x, on: !on), onPressed: go),
        // TextButton(onPressed: go)
        SmallButton(act: null, onPressed: stay),
        TextButton(onPressed: null, child: a),
        TextButton(onPressed: () => Navigator.of(context).pop(true)),
        menu(onTap: go),
        InkWell.round(child: b, onTap: ready ? go : null),
      ''';
      expect(silentPresses(source), [
        'TextButton.onPressed: () => go(a, b)',
        'SmallButton.onPressed: stay',
        'InkWell.round.onTap: ready ? go : null',
      ]);
    });

    test('every button that writes nothing itself is known', () {
      final silent = {
        for (final MapEntry(:key, :value) in sources.entries)
          // The World is in no release, and has no line of its own.
          if (!key.startsWith('lib/world/'))
            if (silentPresses(value) case final found when found.isNotEmpty)
              key: found,
      };
      final known = {
        for (final MapEntry(:key, :value)
            in (jsonDecode(File(_known).readAsStringSync()) as Map).entries)
          '$key': [for (final each in value as List) '$each'],
      };
      for (final path in {...silent.keys, ...known.keys}) {
        expect(
          silent[path] ?? const <String>[],
          known[path] ?? const <String>[],
          reason:
              '$path: wrap a new press in `acted`, or, when what it calls '
              'writes it down or it is none of the owner\'s actions, put it '
              'into $_known',
        );
      }
    });
  });
}

/// The presses of `lib` that write nothing where they stand: what they call
/// writes it down, or they are no action — a menu opened, a choice in a form
/// told by its own button, a field given the keys.
const _known = 'test/app/silent_presses.json';
