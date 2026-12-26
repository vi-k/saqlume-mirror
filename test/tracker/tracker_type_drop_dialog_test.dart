import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_type_drop_dialog.dart';

import '../support/tracker_workflow_fixture.dart';

final _workflow = TrackerWorkflowRef.fromJson({
  'origin': 'project',
  'problems': <Object?>[],
  'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
  'types': [
    trackerTypeJson('feature', name: 'Feature', listed: true),
    trackerTypeJson('bug', name: 'Bug', listed: true),
    trackerTypeJson('debt', name: 'Debt', listed: true),
    trackerTypeJson(
      'lost',
      name: 'Lost',
      listed: true,
      offered: false,
      origin: null,
      problem: 'No file gives the type lost.',
      stages: null,
    ),
  ],
  'default_type': 'feature',
});

Map<String, Object?> _use({
  int live = 0,
  int closed = 0,
  bool erases = false,
  String? next,
  List<(String, int, int)> targets = const [],
}) => {
  'live': live,
  'closed': closed,
  'erases': erases,
  'next_default': next,
  'targets': [
    for (final (key, stages, fields) in targets)
      {'key': key, 'stages': stages, 'fields': fields},
  ],
};

final _drop = find.byKey(const ValueKey('tracker-type-drop'));
Finder _to(String key) => find.byKey(ValueKey('tracker-type-drop-to-$key'));

/// The dialog that asks whether to take a type away (task 534).
void main() {
  /// Opens it for [type]; each request goes to [asked] and is answered by
  /// [answer].
  Future<List<List<Object?>>> open(
    WidgetTester tester,
    String type,
    Map<String, Object?> Function(String action) answer,
  ) async {
    final asked = <List<Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTrackerTypeDropDialog(
                context,
                workflow: _workflow,
                type: _workflow.type(TrackerTypeKey.fromWire(type)!)!,
                call: (action, fields) async {
                  asked.add([action, fields]);
                  return answer(action);
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return asked;
  }

  bool ready(WidgetTester tester) => tester.widget<FilledButton>(_drop).enabled;

  testWidgets('asks which type the open tasks get, and says what that costs', (
    tester,
  ) async {
    final asked = await open(
      tester,
      'feature',
      (_) => _use(
        live: 28,
        closed: 360,
        next: 'bug',
        targets: [('bug', 0, 0), ('debt', 5, 2)],
      ),
    );
    expect(find.text('Delete the type “Feature”?'), findsOneWidget);
    expect(find.textContaining('Open tasks of this type: 28'), findsOneWidget);
    expect(find.text('New tasks will get “Bug” by default.'), findsOneWidget);
    expect(find.textContaining('Closed tasks (360)'), findsOneWidget);
    expect(find.textContaining('these 28 tasks do not'), findsOneWidget);
    expect(ready(tester), isFalse);

    await tester.tap(_to('bug'));
    await tester.pumpAndSettle();
    expect(find.textContaining('on a stage'), findsNothing);
    await tester.tap(_to('debt'));
    await tester.pumpAndSettle();
    expect(find.textContaining('5 tasks are on a stage'), findsOneWidget);
    expect(find.textContaining('2 tasks have fields'), findsOneWidget);
    await tester.tap(_drop);
    await tester.pumpAndSettle();
    expect(asked, [
      [
        'type_use',
        {'key': 'feature'},
      ],
      [
        'drop_type',
        {'key': 'feature', 'to': 'debt', 'erase': false},
      ],
    ]);
    expect(_drop, findsNothing);
  });

  testWidgets('the only other type is chosen at once', (tester) async {
    await open(tester, 'bug', (_) => _use(live: 1, targets: [('debt', 0, 0)]));
    expect(tester.widget<ChoiceChip>(_to('debt')).selected, isTrue);
    expect(ready(tester), isTrue);
  });

  testWidgets('a type nothing uses goes with its file, and says so', (
    tester,
  ) async {
    final asked = await open(tester, 'bug', (_) => _use(erases: true));
    expect(find.textContaining('types/bug.md'), findsOneWidget);
    expect(find.textContaining('You can return'), findsNothing);
    await tester.tap(_drop);
    await tester.pumpAndSettle();
    expect(asked.last, [
      'drop_type',
      {'key': 'bug', 'to': null, 'erase': true},
    ]);
  });

  testWidgets('a key no file gives is not said to come back', (tester) async {
    await open(tester, 'lost', (_) => _use());
    expect(find.textContaining('You can return'), findsNothing);
    expect(ready(tester), isTrue);
  });

  testWidgets('tasks that came meanwhile are asked about, the refusal kept', (
    tester,
  ) async {
    var uses = 0;
    final asked = await open(tester, 'bug', (action) {
      if (action == 'type_use') {
        return uses++ == 0
            ? _use()
            : _use(live: 2, targets: [('feature', 0, 0), ('debt', 0, 0)]);
      }
      throw const HelperProtocolException('tracker_type_in_use', 'in use');
    });
    await tester.tap(_drop);
    await tester.pumpAndSettle();
    expect(
      [for (final each in asked) each.first],
      ['type_use', 'drop_type', 'type_use'],
    );
    expect(
      find.byKey(const ValueKey('tracker-type-drop-refused')),
      findsOneWidget,
    );
    expect(find.textContaining('Open tasks of this type: 2'), findsOneWidget);
    expect(ready(tester), isFalse);
    await tester.tap(_to('debt'));
    await tester.pumpAndSettle();
    expect(ready(tester), isTrue);
  });

  testWidgets('a refusal of the question leaves nothing to press but the '
      'way out', (tester) async {
    await open(
      tester,
      'bug',
      (_) => throw const HelperProtocolException(
        'tracker_workflow_broken',
        'broken',
      ),
    );
    expect(
      find.byKey(const ValueKey('tracker-type-drop-refused')),
      findsOneWidget,
    );
    expect(ready(tester), isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_drop, findsNothing);
  });
}
