import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart' show TrackerTypeMenu;
import 'package:saqlume/tracker/tracker_type_dialog.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';

const _project = '/Users/owner/dev/app';

/// A project's workflow of the [types] given.
TrackerWorkflowRef _workflow(List<Map<String, Object?>> types) =>
    TrackerWorkflowRef.fromJson({
      'origin': 'project',
      'problems': <Object?>[],
      'cycles': {'task': null, 'epic': <Object?>[]},
      'types': types,
      'default_type': types.isEmpty ? null : types.first['key'],
    });

/// A post of its own file, the feature and the standard bug, and a hotfix
/// over the bug; each with the look it would take without its file's tags
/// and the tags its file names itself.
final _typed = _workflow([
  trackerTypeJson(
    'post',
    name: 'Post',
    sign: 'comment',
    colour: 'orange',
    inherited: {'sign': null, 'icon': null, 'colour': 'grey'},
    own: ['sign', 'colour'],
  ),
  trackerTypeJson(
    'feature',
    name: 'Feature',
    sign: 'sparkles',
    colour: 'sky',
    inherited: {'sign': 'sparkles', 'icon': null, 'colour': 'sky'},
    own: [],
  ),
  // The standard bug lies over the feature, and the project has no file
  // of it: «Sign and colour…» would write an addition over the bug itself.
  trackerTypeJson(
    'bug',
    name: 'Bug',
    sign: 'bug',
    colour: 'red',
    base: 'feature',
    inherited: {'sign': 'bug', 'icon': null, 'colour': 'red'},
    own: [],
  ),
  trackerTypeJson(
    'hotfix',
    name: 'Hotfix',
    sign: 'pencil',
    colour: 'orange',
    base: 'bug',
    inherited: {'sign': 'bug', 'icon': null, 'colour': 'red'},
    own: ['sign', 'colour'],
  ),
  // A digest over the post, of its sign and a colour of its own.
  trackerTypeJson(
    'digest',
    name: 'Digest',
    sign: 'comment',
    colour: 'green',
    base: 'post',
    inherited: {'sign': 'comment', 'icon': null, 'colour': 'orange'},
    own: ['colour'],
  ),
  // A brief over the post whose file names the post's sign itself
  // (`# Brief {sign: comment, colour: green}`), and a memo as a helper of
  // before says the same, of no tags of the file.
  trackerTypeJson(
    'brief',
    name: 'Brief',
    sign: 'comment',
    colour: 'green',
    base: 'post',
    inherited: {'sign': 'comment', 'icon': null, 'colour': 'orange'},
    own: ['sign', 'colour'],
  ),
  trackerTypeJson(
    'memo',
    name: 'Memo',
    sign: 'comment',
    colour: 'green',
    base: 'post',
    inherited: {'sign': 'comment', 'icon': null, 'colour': 'orange'},
  ),
  // A key of the list no file gives, as the helper says it: no origin
  // (`TrackerTypeBuild.noFile`).
  trackerTypeJson(
    'lost',
    name: 'Lost',
    offered: false,
    origin: null,
    problem: 'No file gives the type lost.',
    stages: null,
  ),
]);

Finder _key(String key) => find.byKey(ValueKey(key));

/// What the dialog asked the helper, in order.
typedef _Asked = List<(String, Map<String, Object?>)>;

/// [asked] as lists, which `expect` compares by their contents.
List<List<Object?>> _said(_Asked asked) => [
  for (final (action, fields) in asked) [action, fields],
];

void main() {
  final words = lookupAppLocalizations(const Locale('en'));

  /// A button that opens «New type…» over [workflow]; what it asks goes
  /// into [asked], answered by [answer] or the file of a post.
  Future<void> pumpNew(
    WidgetTester tester, {
    required TrackerWorkflowRef? workflow,
    required _Asked asked,
    Future<TrackerWorkflowState> Function()? answer,
    Future<String?> Function(String startingAt)? chooseFile,
    List<String>? edited,
  }) async {
    final access = TrackerTypeAccess(
      call: (action, fields) {
        asked.add((action, fields));
        return answer?.call() ??
            Future.value(
              const TrackerWorkflowState(
                origin: 'project',
                path: '$_project/.saqlume/tracker/types/post.md',
              ),
            );
      },
      chooseFile: chooseFile,
      startingAt: _project,
      editFile: edited == null ? null : (path) async => edited.add(path),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open'),
              onPressed: () => showTrackerNewTypeDialog(
                context,
                workflow: workflow,
                access: access,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(_key('open'));
    await tester.pumpAndSettle();
  }

  /// Taps [key] once it is scrolled into the dialog's view.
  Future<void> press(WidgetTester tester, String key) async {
    await tester.ensureVisible(_key(key));
    await tester.pumpAndSettle();
    await tester.tap(_key(key));
    await tester.pumpAndSettle();
  }

  bool chosen(WidgetTester tester, String key) =>
      tester.widget<TrackerTypeChoiceCell>(_key(key)).chosen;

  VoidCallback? save(WidgetTester tester) =>
      tester.widget<FilledButton>(_key('tracker-type-save')).onPressed;

  testWidgets('the key shows under the name before anything is written, '
      'Cyrillic transliterated', (tester) async {
    final asked = <(String, Map<String, Object?>)>[];
    await pumpNew(tester, workflow: _typed, asked: asked);
    expect(_key('tracker-type-key'), findsNothing);

    await tester.enterText(_key('tracker-type-name'), 'Пост в блог');
    await tester.pump();

    expect(
      tester.widget<Text>(_key('tracker-type-key')).data,
      words.trackerTypeKeyLine('post-v-blog'),
    );
    expect(save(tester), isNotNull);
    expect(asked, isEmpty);
  });

  testWidgets('signs and colours stand side by side, each as wide as its '
      'sign, and the base is named once', (tester) async {
    await pumpNew(tester, workflow: _typed, asked: []);

    final comment = tester.getRect(_key('tracker-type-sign-comment'));
    final pencil = tester.getRect(_key('tracker-type-sign-pencil'));
    expect(comment.width, lessThan(40), reason: 'a cell is not the whole row');
    expect(pencil.top, comment.top, reason: 'neighbours share a row');
    expect(
      find.text(words.trackerTypeBaseOf(words.trackerTypeBaseNone)),
      findsOneWidget,
    );
    expect(find.text('Base'), findsNothing, reason: 'no label over it');
  });

  testWidgets('a key the project has and a name that gives no key turn the '
      'button off', (tester) async {
    final asked = <(String, Map<String, Object?>)>[];
    await pumpNew(tester, workflow: _typed, asked: asked);
    expect(save(tester), isNull, reason: 'no name yet');

    await tester.enterText(_key('tracker-type-name'), 'Post');
    await tester.pump();
    expect(
      tester.widget<Text>(_key('tracker-type-key')).data,
      words.trackerTypeTaken('post'),
    );
    expect(save(tester), isNull);

    // A key of the list no file gives is free: the helper makes its file
    // (review 8 of task 424).
    await tester.enterText(_key('tracker-type-name'), 'Lost');
    await tester.pump();
    expect(
      tester.widget<Text>(_key('tracker-type-key')).data,
      words.trackerTypeKeyLine('lost'),
    );
    expect(save(tester), isNotNull);

    for (final name in ['!!!', 'none', 'A {b}']) {
      await tester.enterText(_key('tracker-type-name'), name);
      await tester.pump();
      expect(
        tester.widget<Text>(_key('tracker-type-key')).data,
        words.trackerTypeBadName,
        reason: name,
      );
      expect(save(tester), isNull, reason: name);
    }

    await tester.enterText(_key('tracker-type-name'), '   ');
    await tester.pump();
    expect(save(tester), isNull);
    await tester.tap(_key('tracker-type-save'), warnIfMissed: false);
    await tester.pump();
    expect(asked, isEmpty);
  });

  testWidgets('a new type is asked with its name, base, sign and colour, '
      'and its file opens', (tester) async {
    final asked = <(String, Map<String, Object?>)>[];
    final edited = <String>[];
    await pumpNew(tester, workflow: _typed, asked: asked, edited: edited);

    await tester.enterText(_key('tracker-type-name'), 'Срочное');
    await tester.tap(_key('tracker-type-base'));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-type-base-bug'));
    await tester.pumpAndSettle();
    await press(tester, 'tracker-type-sign-pin');
    await press(tester, 'tracker-type-colour-orange');
    await tester.pump();
    expect(chosen(tester, 'tracker-type-sign-pin'), isTrue);
    expect(chosen(tester, 'tracker-type-colour-orange'), isTrue);
    expect(chosen(tester, 'tracker-type-colour-grey'), isFalse);

    await press(tester, 'tracker-type-save');
    await tester.pumpAndSettle();

    expect(_said(asked), [
      [
        'new_type',
        {'name': 'Срочное', 'base': 'bug', 'sign': 'pin', 'colour': 'orange'},
      ],
    ]);
    expect(edited, ['$_project/.saqlume/tracker/types/post.md']);
    expect(find.byType(TrackerTypeDialog), findsNothing);
  });

  testWidgets('from scratch a new type is grey by default; an own icon goes '
      'by its path in place of a sign', (tester) async {
    final folder = Directory.systemTemp.createTempSync('type-icon-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final icon = File('${folder.path}/megaphone.svg')
      ..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg"/>');
    final asked = <(String, Map<String, Object?>)>[];
    final starts = <String>[];
    await pumpNew(
      tester,
      workflow: _typed,
      asked: asked,
      chooseFile: (startingAt) async {
        starts.add(startingAt);
        return icon.path;
      },
    );
    expect(chosen(tester, 'tracker-type-colour-grey'), isTrue);
    expect(chosen(tester, 'tracker-type-sign-default'), isTrue);
    expect(_key('tracker-type-sign-base'), findsNothing);
    expect(_key('tracker-type-colour-base'), findsNothing);

    await tester.enterText(_key('tracker-type-name'), 'Megaphone');
    await press(tester, 'tracker-type-sign-comment');
    await press(tester, 'tracker-type-icon');
    await tester.pumpAndSettle();
    expect(starts, [_project]);
    expect(chosen(tester, 'tracker-type-sign-own'), isTrue);
    expect(chosen(tester, 'tracker-type-sign-comment'), isFalse);

    await press(tester, 'tracker-type-save');
    await tester.pumpAndSettle();

    expect(_said(asked), [
      [
        'new_type',
        {'name': 'Megaphone', 'icon': icon.path, 'colour': 'grey'},
      ],
    ]);
  });

  testWidgets('a refused icon is said in words, and the dialog stays open', (
    tester,
  ) async {
    final asked = <(String, Map<String, Object?>)>[];
    await pumpNew(
      tester,
      workflow: _typed,
      asked: asked,
      answer: () => Future.error(
        const HelperProtocolException(
          'tracker_bad_icon',
          'The icon "photo.png" has no transparency, and it would be drawn '
              'as a solid square: save it as a PNG with an alpha channel. '
              'Nothing was written: pick an SVG, or a PNG with transparency, '
              'of up to 262144 bytes.',
        ),
      ),
    );
    await tester.enterText(_key('tracker-type-name'), 'Photo');
    await tester.pump();

    await press(tester, 'tracker-type-save');
    await tester.pumpAndSettle();

    expect(asked, hasLength(1));
    expect(find.byType(TrackerTypeDialog), findsOneWidget);
    expect(
      tester.widget<Text>(_key('tracker-type-refused')).data,
      words.trackerRefused('tracker_bad_icon'),
    );
    expect(save(tester), isNotNull, reason: 'another file may be tried');
  });

  group('«Sign and colour…» of «Type ▾»', () {
    /// «Type ▾» of a task of [type] in [workflow]'s project, with the
    /// dialog's requests going into [asked] when [look].
    Future<void> pumpMenu(
      WidgetTester tester,
      TrackerTypeKey type, {
      required _Asked asked,
      bool look = true,
    }) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: TrackerTypeMenu(
              type: type,
              workflow: _typed,
              keyPrefix: 'choice',
              onChoose: (_) {},
              look: look
                  ? TrackerTypeAccess(
                      call: (action, fields) async {
                        asked.add((action, fields));
                        return const TrackerWorkflowState(origin: 'project');
                      },
                    )
                  : null,
            ),
          ),
        ),
      ),
    );

    Future<void> openLook(WidgetTester tester) async {
      await tester.tap(_key('choice-type'));
      await tester.pumpAndSettle();
      await tester.tap(_key('choice-type-look'));
      await tester.pumpAndSettle();
    }

    testWidgets('opens on the type\'s sign and colour; a full file has no '
        '«as the base\'s»', (tester) async {
      final asked = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.fromWire('post')!, asked: asked);

      await openLook(tester);

      expect(find.text(words.trackerTypeLookTitle('Post')), findsOneWidget);
      expect(_key('tracker-type-name'), findsNothing);
      expect(chosen(tester, 'tracker-type-sign-comment'), isTrue);
      expect(chosen(tester, 'tracker-type-colour-orange'), isTrue);
      expect(chosen(tester, 'tracker-type-sign-default'), isFalse);
      expect(_key('tracker-type-sign-base'), findsNothing);
      expect(_key('tracker-type-colour-base'), findsNothing);

      await press(tester, 'tracker-type-colour-violet');
      await press(tester, 'tracker-type-save');
      await tester.pumpAndSettle();
      expect(_said(asked), [
        [
          'type_look',
          {'key': 'post', 'sign': 'comment', 'colour': 'violet'},
        ],
      ]);
      expect(find.byType(TrackerTypeDialog), findsNothing);
    });

    testWidgets('«as the base\'s» of an addition sends no sign nor colour', (
      tester,
    ) async {
      final asked = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.fromWire('hotfix')!, asked: asked);

      await openLook(tester);
      expect(chosen(tester, 'tracker-type-sign-pencil'), isTrue);
      expect(chosen(tester, 'tracker-type-colour-orange'), isTrue);

      await press(tester, 'tracker-type-sign-base');
      await press(tester, 'tracker-type-colour-base');
      await tester.pump();
      expect(chosen(tester, 'tracker-type-sign-base'), isTrue);
      expect(chosen(tester, 'tracker-type-colour-base'), isTrue);
      await press(tester, 'tracker-type-save');
      await tester.pumpAndSettle();

      expect(_said(asked), [
        [
          'type_look',
          {'key': 'hotfix'},
        ],
      ]);
    });

    // A sign or colour the type takes from below is left out of its file:
    // a change of the other one does not write it in, so the base's later
    // change still reaches the type (review 12 of task 424).
    testWidgets('a change of one sends that one alone, the inherited other '
        'left out', (tester) async {
      final digest = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.fromWire('digest')!, asked: digest);
      await openLook(tester);
      expect(chosen(tester, 'tracker-type-sign-base'), isTrue);
      expect(chosen(tester, 'tracker-type-sign-comment'), isFalse);
      expect(chosen(tester, 'tracker-type-colour-green'), isTrue);
      await press(tester, 'tracker-type-colour-violet');
      await press(tester, 'tracker-type-save');
      expect(_said(digest), [
        [
          'type_look',
          {'key': 'digest', 'colour': 'violet'},
        ],
      ]);

      // The feature the project has no file of: its look is all its own
      // from below, and no «as the base's» stands.
      final feature = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.feature, asked: feature);
      await openLook(tester);
      expect(chosen(tester, 'tracker-type-sign-default'), isTrue);
      expect(chosen(tester, 'tracker-type-colour-sky'), isTrue);
      await press(tester, 'tracker-type-sign-pencil');
      await press(tester, 'tracker-type-save');
      expect(_said(feature), [
        [
          'type_look',
          {'key': 'feature', 'sign': 'pencil'},
        ],
      ]);
    });

    // A sign the type's file names itself stays in it, though it is its
    // base's too: a change of the colour sends it, and the base's later
    // change does not reach the type. A helper of before says no tags of
    // the file: the sign that is the base's is left out then (review of
    // task 424, round 2, finding 4).
    testWidgets('a sign of the file that is the base\'s too is sent with a '
        'change of the colour', (tester) async {
      final brief = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.fromWire('brief')!, asked: brief);
      await openLook(tester);
      expect(chosen(tester, 'tracker-type-sign-comment'), isTrue);
      expect(chosen(tester, 'tracker-type-sign-base'), isFalse);
      expect(chosen(tester, 'tracker-type-colour-green'), isTrue);
      await press(tester, 'tracker-type-colour-violet');
      await press(tester, 'tracker-type-save');
      expect(_said(brief), [
        [
          'type_look',
          {'key': 'brief', 'sign': 'comment', 'colour': 'violet'},
        ],
      ]);

      final memo = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.fromWire('memo')!, asked: memo);
      await openLook(tester);
      expect(chosen(tester, 'tracker-type-sign-base'), isTrue);
      await press(tester, 'tracker-type-colour-violet');
      await press(tester, 'tracker-type-save');
      expect(_said(memo), [
        [
          'type_look',
          {'key': 'memo', 'colour': 'violet'},
        ],
      ]);
    });

    // The standard bug of no file of the project lies over the feature,
    // but «as the base's» writes an addition over the bug itself: the
    // preview draws the look the helper says the type would take
    // (`inherited`), the bug's, not the feature's.
    testWidgets('«as the base\'s» of the standard bug draws the bug\'s look', (
      tester,
    ) async {
      final asked = <(String, Map<String, Object?>)>[];
      await pumpMenu(tester, TrackerTypeKey.bug, asked: asked);

      await openLook(tester);
      await press(tester, 'tracker-type-sign-base');
      await press(tester, 'tracker-type-colour-base');

      final mark = tester.widget<AgentMark>(
        find.descendant(
          of: _key('tracker-type-preview'),
          matching: find.byType(AgentMark),
        ),
      );
      expect(mark.sign, AgentSign.bug);
      expect(mark.color, sectionHueColour(SectionHue.red, Brightness.light));
    });

    testWidgets('stands only where the look may change, for a type the '
        'project has', (tester) async {
      final asked = <(String, Map<String, Object?>)>[];
      await pumpMenu(
        tester,
        TrackerTypeKey.fromWire('post')!,
        asked: asked,
        look: false,
      );
      await tester.tap(_key('choice-type'));
      await tester.pumpAndSettle();
      expect(_key('choice-type-to-feature'), findsOneWidget);
      expect(_key('choice-type-look'), findsNothing);

      // A key the list has not, and one of the list no file gives.
      for (final key in ['gone', 'lost']) {
        await pumpMenu(tester, TrackerTypeKey.fromWire(key)!, asked: asked);
        await tester.pumpAndSettle();
        await tester.tap(_key('choice-type'));
        await tester.pumpAndSettle();
        expect(_key('choice-type-look'), findsNothing, reason: key);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }
    });
  });

  // The fields reach the helper as `tracker_workflow` of the project, in a
  // shape its decoding reads (protocol/fixtures/requests).
  testWidgets('a project\'s book asks the helper `new_type` with the fields', (
    tester,
  ) async {
    final helper = FakeHelper()
      ..reply('tracker_list', {
        'project': _project,
        'exists': true,
        'revision': 1,
        'items': <Object?>[],
        'aliases': <String, Object?>{},
        'notes': null,
      })
      ..reply('tracker_workflow', {
        'origin': 'project',
        'files': <Object?>[],
        'path': '$_project/.saqlume/tracker/types/post.md',
        'key': 'post',
      });
    refuseWorkflowShapesTheHelperRefuses(helper);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(controller);
    addTearDown(book.dispose);
    final access = TrackerTypeAccess.of(book, _project);

    final state = await tester.runAsync(() async {
      await controller.start();
      await book.watch(_project);
      await pumpEventQueue();
      return access.call('new_type', {
        'name': 'Пост',
        'base': 'feature',
        'sign': 'comment',
        'colour': 'orange',
      });
    });

    expect(state?.path, '$_project/.saqlume/tracker/types/post.md');
    expect(
      helper.requests.lastWhere((r) => r.type == 'tracker_workflow').payload,
      {
        'project': _project,
        'action': 'new_type',
        'name': 'Пост',
        'base': 'feature',
        'sign': 'comment',
        'colour': 'orange',
      },
    );
  });
}
