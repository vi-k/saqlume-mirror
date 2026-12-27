import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/project/git_presence.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/source_tab_offer.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/real_io.dart';
import '../support/snapshot_fixtures.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _start = find.byKey(const Key('source-tab-start'));
final _refused = find.byKey(const Key('source-tab-refused'));
final _comments = find.byKey(const Key('source-tab-lost-comments'));

/// The words of the Git tab with no repository (task 593).
void main() {
  late String project;
  late ShownProject shown;
  late FakeHelper helper;
  late AppController controller;
  late TrackerBook tracker;
  late GitPresence repository;
  late List<String> runs;

  /// What `git init` comes to, by its turn; made by default.
  late Future<ProcessResult> Function(String folder) init;

  void made(String folder) {
    Directory('$folder/.git/objects').createSync(recursive: true);
    Directory('$folder/.git/refs').createSync();
    File('$folder/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
  }

  setUp(() {
    final root = Directory.systemTemp.createTempSync('source_tab_offer');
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
    repository = GitPresence(watch: (_) => const Stream<FolderEvent>.empty())
      ..follow({project});
    addTearDown(repository.dispose);
    runs = [];
    init = (folder) async {
      made(folder);
      return ProcessResult(0, 0, '', '');
    };
  });

  Future<void> pump(
    WidgetTester tester, {
    String? Function()? git,
    TrackerBook? book,
  }) async {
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
              child: SourceTabOffer(
                shown: shown,
                controller: controller,
                tracker: book ?? tracker,
                repository: repository,
                findGit: git ?? () => '/usr/bin/git',
                runner: (git) => (arguments, {required folder}) {
                  runs.add('$folder ${arguments.join(' ')}');
                  return init(folder);
                },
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
    expect(find.text(_en.repositoryNone), findsNothing);
    expect(_start, findsNothing);
  });

  testWidgets('says why the home folder and the root of the disk have none, '
      'with no button', (tester) async {
    await pump(tester);
    for (final (folder, says) in [
      (Platform.environment['HOME']!, _en.repositoryNotAtHome),
      ('/', _en.repositoryNotAtRoot),
    ]) {
      shown.show(folder);
      await tester.pumpAndSettle();
      expect(find.text(_en.repositoryNone), findsOneWidget);
      expect(find.text(says), findsOneWidget, reason: folder);
      expect(_start, findsNothing, reason: folder);
    }
  });

  testWidgets('the button makes a repository in the project and says so, a '
      'press meanwhile makes no other', (tester) async {
    shown.show(project);
    final ends = Completer<void>();
    init = (folder) async {
      await ends.future;
      made(folder);
      return ProcessResult(0, 0, '', '');
    };
    var told = 0;
    repository.addListener(() => told++);
    await pump(tester);
    expect(find.text(_en.repositoryNoneWhat), findsOneWidget);
    expect(find.text('Start a repository'), findsOneWidget);
    await tester.tap(_start);
    await tester.pump();
    expect(takesPress(tester), isFalse);
    await tester.tap(_start, warnIfMissed: false);
    ends.complete();
    await tester.pumpAndSettle();
    expect(runs, ['$project init']);
    expect(told, 1);
    expect(repository.found, isTrue);
    expect(_refused, findsNothing);
  });

  testWidgets('left while git is at work, it still says the repository is '
      'made', (tester) async {
    shown.show(project);
    final ends = Completer<void>();
    init = (folder) async {
      await ends.future;
      made(folder);
      return ProcessResult(0, 0, '', '');
    };
    await pump(tester);
    await tester.tap(_start);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    ends.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(repository.found, isTrue);
  });

  testWidgets('a refusal stands under the button, which does not move, till '
      'the next press, and is not another project\'s', (tester) async {
    shown.show(project);
    init = (_) async =>
        ProcessResult(0, 1, '', 'hint: a\nfatal: Permission denied\n');
    await pump(tester);
    final stood = tester.getRect(_start);
    await tester.tap(_start);
    await tester.pumpAndSettle();
    expect(tester.getRect(_start), stood);
    expect(
      find.text(_en.repositoryStartFailed('Permission denied')),
      findsOneWidget,
    );
    expect(takesPress(tester), isTrue);

    final ends = Completer<ProcessResult>();
    init = (_) => ends.future;
    await tester.tap(_start);
    await tester.pump();
    expect(_refused, findsNothing);
    ends.complete(ProcessResult(0, 1, '', 'fatal: again\n'));
    await tester.pumpAndSettle();
    expect(_refused, findsOneWidget);

    final other = Directory('$project/other')..createSync();
    shown.show(other.path);
    await tester.pumpAndSettle();
    expect(_start, findsOneWidget);
    expect(_refused, findsNothing);
  });

  testWidgets('a project whose folder is gone says so', (tester) async {
    shown.show('$project/gone');
    await pump(tester);
    await tester.tap(_start);
    await tester.pumpAndSettle();
    expect(
      find.text(_en.repositoryStartFailed(_en.repositoryNoFolder)),
      findsOneWidget,
    );
    expect(runs, isEmpty);
  });

  testWidgets('with no git the button takes no press and says why, till the '
      'tab is opened again', (tester) async {
    shown.show(project);
    await pump(tester, git: () => null);
    expect(takesPress(tester), isFalse);
    expect(find.text(_en.repositoryNoGit), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(takesPress(tester), isTrue);
    expect(find.text(_en.repositoryNoGit), findsNothing);
  });

  // The Changes block alone led to them, and it does not stand here.
  testWidgets('leads to the comments never sent whose changes are gone, at '
      'the root of the disk too', (tester) async {
    final kept = Directory.systemTemp.createTempSync('source_tab_drafts');
    addTearDown(() => kept.deleteSync(recursive: true));
    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
    });
    final book = TrackerBook(controller, drafts: TrackerDrafts(kept.path));
    addTearDown(book.dispose);
    for (final (folder, record) in [(project, 'one'), ('/', 'two')]) {
      final drafts = book.sessionLineDrafts(folder, 'claude-s1', record);
      final id = drafts
          .begin(
            place: LinePlace(
              file: 'a.dart',
              now: (blob: 'n1', from: 3, to: 3),
              code: const ['+one'],
              at: DateTime(2026, 12, 24, 12),
            ),
          )
          .id;
      drafts
        ..type(id, 'On $folder')
        ..accept(id);
    }
    book.saveDrafts();
    helper.refuse(
      'session_comments',
      code: 'session_changes_gone',
      message: 'Gone.',
    );
    for (final folder in [project, '/']) {
      shown.show(folder);
      await pump(tester, book: book);
      await settleIo(tester, () => _comments.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text(_en.lineCommentsLost(1)), findsOneWidget);
      await tester.tap(_comments);
      await tester.pumpAndSettle();
      expect(find.textContaining('On $folder'), findsOneWidget);
      await tester.tap(find.text(_en.stopClose));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('in a low tab the words scroll and none is cut', (tester) async {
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
