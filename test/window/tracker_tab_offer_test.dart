import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/todo_file.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/tracker_tab_offer.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/real_io.dart';
import '../support/snapshot_fixtures.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _start = find.byKey(const Key('tracker-tab-start'));
final _refused = find.byKey(const Key('tracker-tab-refused'));

/// The words of the Tracker tab with no tracker (task 588).
void main() {
  late String project;
  late ShownProject shown;
  late FakeHelper helper;
  late AppController controller;
  late TrackerBook tracker;

  setUp(() {
    final root = Directory.systemTemp.createTempSync('tracker_tab_offer');
    addTearDown(() => root.deleteSync(recursive: true));
    project = root.resolveSymbolicLinksSync();
    shown = ShownProject();
    addTearDown(shown.dispose);
    helper = FakeHelper();
    controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    tracker = TrackerBook(controller);
    addTearDown(tracker.dispose);
  });

  Future<void> connect(WidgetTester tester) => tester.runAsync(() async {
    await controller.start();
    await pumpEventQueue();
  });

  Future<void> pump(
    WidgetTester tester, {
    TodoImport found = (file: null, missing: null),
    TodoImportFinder? find,
  }) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Center(
            child: SizedBox(
              width: 260,
              height: 500,
              child: TrackerTabOffer(
                shown: shown,
                window: window,
                tracker: tracker,
                findImport: find ?? (_, _) async => found,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool takesPress(WidgetTester tester) =>
      tester.widget<ButtonStyleButton>(_start).enabled;

  testWidgets('with no console in the centre says so alone', (tester) async {
    await pump(tester);
    expect(find.text(_en.blockNoConsole), findsOneWidget);
    expect(find.text(_en.trackerWorkingNoTracker), findsNothing);
    expect(_start, findsNothing);
  });

  testWidgets('says why the home folder and the root of the disk have no '
      'tracker, with no button', (tester) async {
    await pump(tester);
    for (final (folder, says) in [
      (Platform.environment['HOME']!, _en.trackerNotAtHome),
      ('/', _en.trackerNotAtRoot),
    ]) {
      shown.show(folder);
      await tester.pumpAndSettle();
      expect(find.text(_en.trackerWorkingNoTracker), findsOneWidget);
      expect(find.text(says), findsOneWidget, reason: folder);
      expect(_start, findsNothing, reason: folder);
    }
  });

  testWidgets('without the helper the button takes no press and says why, '
      'and with it starts an empty tracker', (tester) async {
    shown.show(project);
    await pump(tester);
    expect(find.text(_en.trackerWorkingNoTracker), findsOneWidget);
    expect(find.text(_en.projectPageTrackerNone), findsOneWidget);
    expect(find.text('Start a tracker'), findsOneWidget);
    expect(takesPress(tester), isFalse);
    expect(find.text(_en.trackerNeedsHelper), findsOneWidget);

    await connect(tester);
    await tester.pumpAndSettle();
    expect(takesPress(tester), isTrue);
    expect(find.text(_en.trackerNeedsHelper), findsNothing);
  });

  testWidgets('names the file whose tasks move, and one that is gone', (
    tester,
  ) async {
    await connect(tester);
    shown.show(project);
    await pump(
      tester,
      found: (file: '$project/todo.md', missing: '$project/docs/todo.md'),
    );
    expect(find.text('Move to a tracker'), findsOneWidget);
    expect(find.textContaining('tasks of todo.md move'), findsOneWidget);
    expect(find.text('File not found: docs/todo.md'), findsOneWidget);
  });

  testWidgets('waits for the search of the file', (tester) async {
    await connect(tester);
    shown.show(project);
    final search = Completer<TodoImport>();
    await pump(tester, find: (_, _) => search.future);
    expect(takesPress(tester), isFalse);
    search.complete((file: null, missing: null));
    await tester.pumpAndSettle();
    expect(takesPress(tester), isTrue);
  });

  testWidgets('a refusal stands under the button, which does not move, till '
      'the next press, and is not another project\'s', (tester) async {
    await connect(tester);
    helper.refuse(
      'tracker_change',
      code: 'tracker_write_failed',
      message: 'The disk is full.',
    );
    shown.show(project);
    await pump(tester);
    final stood = tester.getRect(_start);
    await tester.tap(_start);
    await settleIo(tester, () => _refused.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(tester.getRect(_start), stood);
    expect(tester.getTopLeft(_refused).dy, greaterThanOrEqualTo(stood.bottom));
    expect(takesPress(tester), isTrue);

    helper.hold('tracker_change');
    await tester.tap(_start);
    await tester.pump();
    expect(_refused, findsNothing);
    helper.letGo('tracker_change');
    await settleIo(tester, () => _refused.evaluate().isNotEmpty);

    final other = Directory('$project/other/.git')..createSync(recursive: true);
    shown.show(other.parent.path);
    await tester.pumpAndSettle();
    expect(_start, findsOneWidget);
    expect(_refused, findsNothing);
  });

  testWidgets('in a low tab the words scroll and none is cut', (tester) async {
    await connect(tester);
    tester.view.physicalSize = const Size(260, 120);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    shown.show(project);
    await pump(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(_start);
    await tester.pumpAndSettle();
    expect(_start.hitTestable(), findsOneWidget);
  });
}
