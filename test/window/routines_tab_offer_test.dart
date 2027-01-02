import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/routines_tab_offer.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/tab_offer.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/rebuilds.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart' show NoLinkOpener;

final _en = lookupAppLocalizations(const Locale('en'));
final _new = find.byKey(const Key('routines-tab-new'));

/// The words of the Routines tab with no routine and no tracker (task 616).
void main() {
  late String project;
  late ShownProject shown;
  late FakeHelper helper;
  late AppController controller;
  late TrackerBook tracker;
  late List<String> tabs;
  late ConsoleLinks links;

  setUp(() {
    final root = Directory.systemTemp.createTempSync('routines_tab_offer');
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
    tabs = [];
    links =
        ConsoleLinks(
            opener: NoLinkOpener(),
            home: project,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..tab = (path, {line, at, from}) {
            tabs.add(path);
            return true;
          };
  });

  Future<void> pump(WidgetTester tester) async {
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
              child: RoutinesTabOffer(
                shown: shown,
                tracker: tracker,
                links: links,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('with no console in the centre says so alone', (tester) async {
    await pump(tester);
    expect(find.text(_en.blockNoConsole), findsOneWidget);
    expect(find.text(_en.trackerRoutineNone), findsNothing);
    expect(_new, findsNothing);
  });

  testWidgets('says why the home folder and the root of the disk have no '
      'routines, with no button', (tester) async {
    await pump(tester);
    for (final (folder, says) in [
      (Platform.environment['HOME']!, _en.routinesNotAtHome),
      ('/', _en.routinesNotAtRoot),
    ]) {
      shown.show(folder);
      await tester.pumpAndSettle();
      expect(find.text(_en.trackerRoutineNone), findsOneWidget);
      expect(find.text(says), findsOneWidget, reason: folder);
      expect(_new, findsNothing, reason: folder);
    }
  });

  testWidgets('without the helper the button takes no press and says why', (
    tester,
  ) async {
    shown.show(project);
    await pump(tester);
    bool takesPress() => tester.widget<ButtonStyleButton>(_new).enabled;
    expect(find.text(_en.routinesTabSays), findsOneWidget);
    expect(takesPress(), isFalse);
    expect(find.text(_en.routinesNeedHelper), findsOneWidget);

    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(takesPress(), isTrue);
    expect(find.text(_en.routinesNeedHelper), findsNothing);

    // Its rebuilds: none at a word that is not its own.
    final builds = Rebuilds.watch();
    helper.publish(
      snapshotJson()
        ..['trackers'] = [
          {'project': '/elsewhere', 'revision': 3},
        ],
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(builds[TabOfferSaid], 0);

    await tester.tap(_new);
    final tab = trackerNewTabOf(tabs.single)!;
    expect(tab.project, project);
    expect(tab.routine, RoutineKind.manual);
  });
}
