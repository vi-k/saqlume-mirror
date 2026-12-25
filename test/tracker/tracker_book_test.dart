import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/changes/line_drafts.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_numbers.dart';
import 'package:saqlume/tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/window/window_tracker_sessions.dart';

import '../support/fake_helper.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';

Map<String, Object?> itemJson(
  int number, {
  String title = 'Task',
  String? status = 'open',
  int? epic,
  bool isEpic = false,
  bool isRelease = false,
  Object? session,
  Object? sessionProcess,
  Object? mode,
}) => {
  'number': number,
  'folder': '$number',
  'is_epic': isEpic,
  'is_release': isRelease,
  'epic': epic,
  'title': title,
  'status': status,
  'order': 1024,
  'created': '2026-11-19 10:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'session': ?session,
  'session_process': ?sessionProcess,
  'mode': ?mode,
};

Map<String, Object?> listJson(
  String project, {
  int revision = 1,
  bool exists = true,
  List<Map<String, Object?>> items = const [],
  Map<String, Object?>? archive,
  String? git,
}) => {
  'project': project,
  'exists': exists,
  'revision': revision,
  'items': items,
  'aliases': <String, Object?>{'1-old': '1-new'},
  'notes': null,
  'git': ?git,
  'archive': ?archive,
};

/// The list's word on the archive: its index at [version], and the done
/// and dropped archived tasks of each epic.
Map<String, Object?> archiveJson(
  String? version, {
  bool writable = true,
  Map<int, ({int done, int dropped})> epics = const {},
}) => {
  'version': version,
  'writable': writable,
  'epics': {
    for (final MapEntry(key: epic, value: count) in epics.entries)
      '$epic': {'done': count.done, 'dropped': count.dropped},
  },
};

/// A row of the archive index, with the keys the index file has.
Map<String, Object?> rowJson(
  int number, {
  String title = 'Old',
  String kind = 'task',
  String status = 'done',
  int? epic,
  String? closed = '2026-11-30T14:02:11+05:00',
}) => {
  'number': number,
  'kind': kind,
  'status': status,
  'title': title,
  'epic': epic,
  'path': '$number-old',
  'created': '2026-11-19T12:08:53+05:00',
  'closed': closed,
  'commit': 'c0ffee$number',
};

Map<String, Object?> snapshotWith(Map<String, int> revisions) =>
    snapshotJson()
      ..['trackers'] = [
        for (final entry in revisions.entries)
          {'project': entry.key, 'revision': entry.value},
      ];

/// [words] as the book types them into a session: after the mark that
/// keeps them out of the epic's feed.
String told(String words) => '$trackerToldMark$words';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const project = '/Users/owner/dev/app';
  late FakeHelper helper;

  setUp(() => helper = FakeHelper());

  /// [disposes] when the case closes the book itself.
  Future<(AppController, TrackerBook)> connected({
    bool disposes = false,
  }) async {
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    final book = TrackerBook(controller);
    if (!disposes) addTearDown(book.dispose);
    return (controller, book);
  }

  // Task 496: the project's own name for its sessions.
  group('the name of a new session', () {
    final list = {...listJson(project), 'session_base': 'tez'};

    test(
      'is the watched project\'s list\'s, and none in a folder of it',
      () async {
        helper.reply('tracker_list', list);
        final (_, book) = await connected();
        await book.watch(project);
        final asked = helper.requests.length;

        expect(await book.sessionBaseOf(project), 'tez');
        expect(await book.sessionBaseOf('$project/'), 'tez');
        expect(helper.requests, hasLength(asked), reason: 'the list is there');
      },
    );

    test('of a project not watched is asked, where it has a tracker', () async {
      final root = Directory.systemTemp.createTempSync('saqlume-base-');
      addTearDown(() => root.deleteSync(recursive: true));
      final folder = root.resolveSymbolicLinksSync();
      Directory('$folder/.git').createSync();
      helper.reply('tracker_list', list);
      final (_, book) = await connected();
      final asked = helper.requests.length;

      expect(await book.sessionBaseOf(folder), isNull);
      expect(helper.requests, hasLength(asked), reason: 'no tracker');

      Directory('$folder/.tracker').createSync();
      expect(await book.sessionBaseOf(folder), 'tez');
      Directory('$folder/lib').createSync();
      expect(await book.sessionBaseOf('$folder/lib'), isNull);

      helper.hold('tracker_list');
      expect(
        await book.sessionBaseOf(folder, patience: Duration.zero),
        isNull,
        reason: 'the dialog does not wait for a helper that is silent',
      );
    });
  });

  int listRequests() =>
      helper.requests.where((request) => request.type == 'tracker_list').length;

  test(
    'list is read once and again when the snapshot revision changes',
    () async {
      helper.reply('tracker_list', listJson(project, items: [itemJson(1)]));
      final (_, book) = await connected();

      await book.watch(project);
      expect(listRequests(), 1);
      expect(book.list(project)!.items.single.number, 1);
      expect(book.list(project)!.aliases, {'1-old': '1-new'});

      helper.publish(snapshotWith({project: 1}));
      await pumpEventQueue();
      expect(listRequests(), 1);

      helper.reply(
        'tracker_list',
        listJson(project, revision: 2, items: [itemJson(1), itemJson(2)]),
      );
      helper.publish(snapshotWith({project: 2}));
      await pumpEventQueue();
      expect(listRequests(), 2);
      expect(book.list(project)!.items.length, 2);
    },
  );

  test('a lower revision after a helper restart is read again', () async {
    helper.reply(
      'tracker_list',
      listJson(project, revision: 7, items: [itemJson(1)]),
    );
    final (_, book) = await connected();
    await book.watch(project);

    helper.reply(
      'tracker_list',
      listJson(project, revision: 0, items: [itemJson(1), itemJson(2)]),
    );
    helper.publish(snapshotWith({project: 0}));
    await pumpEventQueue();

    expect(listRequests(), 2);
    expect(book.list(project)!.revision, 0);
    expect(book.list(project)!.items.length, 2);
  });

  test('a reconnect asks again for every watched project', () async {
    helper.reply('tracker_list', listJson(project));
    final (_, book) = await connected();
    await book.watch(project);
    helper.publish(snapshotWith({project: 1}));
    await pumpEventQueue();
    expect(listRequests(), 1);

    await helper.breakConnection();
    await pumpEventQueue();
    helper.acceptsConnections = true;
    helper.allowReconnect();
    await pumpEventQueue();

    expect(listRequests(), 2);
  });

  // Task 527: the projects whose tasks a page links.
  test('the directory is read by its mark, and again from a helper that '
      'came back', () async {
    int asked() =>
        helper.requests.where((r) => r.type == 'tracker_directory').length;
    void say(int last) => helper.reply('tracker_directory', {
      'mark': 1,
      'projects': [
        {
          'project': '/w/tez',
          'names': ['tez'],
          'numbers': [
            [1, last],
          ],
          'routines': <String>[],
        },
      ],
    });
    Future<void> publish(int mark) async {
      helper.publish({...snapshotJson(), 'tracker_directory_mark': mark});
      await pumpEventQueue();
    }

    say(4);
    final (_, book) = await connected();
    var told = 0;
    book.addListener(() => told++);
    helper.publish(snapshotJson());
    await pumpEventQueue();
    expect(asked(), 0, reason: 'a helper that has none');
    expect(book.directory, isNull);

    await publish(1);
    expect(asked(), 1);
    expect(told, 1);
    expect(book.knowsProject('/w/tez'), isTrue);
    expect(book.knowsProject('/w/evil'), isFalse);
    await publish(1);
    expect(asked(), 1);

    say(5);
    await publish(2);
    expect(asked(), 2);
    expect(book.directory!.of('/w/tez')!.knows(5), isTrue);

    // Its marks begin again: the same one says nothing.
    say(6);
    await helper.breakConnection();
    await pumpEventQueue();
    helper.acceptsConnections = true;
    helper.allowReconnect();
    await pumpEventQueue();
    await publish(2);
    expect(book.directory!.of('/w/tez')!.knows(6), isTrue);

    // One this window cannot read leaves what was read, and is not asked
    // for again until the next mark.
    helper.reply('tracker_directory', {'mark': 3});
    final before = asked();
    await publish(3);
    await publish(3);
    expect(asked(), before + 1);
    expect(book.directory!.of('/w/tez')!.knows(6), isTrue);
  });

  test('the book tells when the helper goes and comes back', () async {
    final (_, book) = await connected();
    expect(book.connected, isTrue);
    final told = <bool>[];
    book.addListener(() => told.add(book.connected));

    await helper.breakConnection();
    await pumpEventQueue();
    expect(book.connected, isFalse);
    helper.acceptsConnections = true;
    helper.allowReconnect();
    await pumpEventQueue();

    expect(book.connected, isTrue);
    expect(told, [false, true], reason: 'with no project watched');
  });

  test('a project that vanishes from the snapshot is asked again', () async {
    helper.reply('tracker_list', listJson(project));
    final (_, book) = await connected();
    await book.watch(project);
    helper.publish(snapshotWith({project: 1}));
    await pumpEventQueue();
    expect(listRequests(), 1);

    helper.publish(snapshotWith({}));
    await pumpEventQueue();

    expect(listRequests(), 2);
  });

  test('a snapshot without trackers reads nothing again', () async {
    helper.reply('tracker_list', listJson(project));
    final (_, book) = await connected();
    await book.watch(project);

    helper.publish(snapshotJson());
    await pumpEventQueue();

    expect(listRequests(), 1);
  });

  test(
    'a failed read is tried again when the snapshot names the project',
    () async {
      helper.refuse(
        'tracker_list',
        code: 'tracker_busy',
        message: 'Try again in a moment.',
      );
      final (_, book) = await connected();
      await book.watch(project);
      expect(book.problem(project), isNotNull);
      expect(listRequests(), 1);

      helper.stopRefusing('tracker_list');
      helper.reply('tracker_list', listJson(project, revision: 1));
      helper.publish(snapshotWith({project: 1}));
      await pumpEventQueue();

      expect(listRequests(), 2);
      expect(book.problem(project), isNull);
      expect(book.list(project)!.revision, 1);
    },
  );

  // Outside git the folder keeps its own; the home folder and the root
  // keep none, as the helper refuses them.
  test('a tracker may be kept outside git, not at home or the root', () async {
    final root = Directory.systemTemp.createTempSync('tracker-book-');
    addTearDown(() => root.deleteSync(recursive: true));
    final (_, book) = await connected();

    expect(book.canKeep(root.path), isTrue);
    expect(book.canKeep('/'), isFalse);
    expect(book.canKeep(Platform.environment['HOME']!), isFalse);
  });

  test('hasFolder is kept until a refresh trigger', () async {
    final root = Directory.systemTemp.createTempSync('tracker-book-');
    addTearDown(() => root.deleteSync(recursive: true));
    final main = '${root.path}/app';
    Directory('$main/.git').createSync(recursive: true);
    Directory('$main/.tracker').createSync();
    helper.reply('tracker_list', listJson(main, exists: false));
    final (_, book) = await connected();

    expect(book.hasFolder(main), isTrue);
    Directory('$main/.tracker').deleteSync();
    expect(book.hasFolder(main), isTrue);

    await book.watch(main);
    expect(book.hasFolder(main), isFalse);

    Directory('$main/.tracker').createSync();
    helper.reply('tracker_list', listJson(main, revision: 1));
    helper.publish(snapshotWith({main: 0}));
    await pumpEventQueue();
    helper.publish(snapshotWith({main: 1}));
    await pumpEventQueue();
    expect(book.hasFolder(main), isTrue);
  });

  test('a create makes the folder known at once and watches it', () async {
    final root = Directory.systemTemp.createTempSync('tracker-book-');
    addTearDown(() => root.deleteSync(recursive: true));
    final main = '${root.path}/app';
    Directory('$main/.git').createSync(recursive: true);
    // The helper's answer says nothing of the folder; the book still knows it.
    helper.reply('tracker_change', listJson(main, exists: false));
    final (_, book) = await connected();
    expect(book.hasFolder(main), isFalse);
    var notified = 0;
    book.addListener(() => notified++);

    await book.change(main, const TrackerCreate());

    expect(book.hasFolder(main), isTrue);
    expect(notified, greaterThan(0));
    helper.reply('tracker_list', listJson(main, revision: 5));
    helper.publish(snapshotWith({main: 5}));
    await pumpEventQueue();
    expect(book.list(main)!.revision, 5, reason: 'watched after the create');
  });

  test('a change sends its kind and payload', () async {
    helper.reply('tracker_change', listJson(project, revision: 3));
    final (_, book) = await connected();
    var notified = 0;
    book.addListener(() => notified += 1);

    await book.change(
      project,
      const TrackerSetStatus(number: 14, status: TrackerStatus.review),
    );

    final request = helper.requests.lastWhere(
      (request) => request.type == 'tracker_change',
    );
    expect(request.payload, {
      'project': project,
      'change': {'kind': 'set_status', 'number': 14, 'status': 'review'},
    });
    expect(book.list(project)!.revision, 3);
    expect(notified, 1);
  });

  // A comment typed in a tracker tab and not sent when the app quits
  // waits on the disk, nothing goes: «недописанное само не уходит: ни при
  // уходе с вкладки, ни по ⌘Q» (the owner's task 209), where «отправляй»
  // (2026-11-20) sent it.
  group('drafts on the disk', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('tracker-drafts-');
      TrackerDrafts.forgetSwept();
    });
    tearDown(() => dir.deleteSync(recursive: true));

    List<Object?> sent() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_change') request.payload['change'],
    ];

    const entry = TrackerEntryName(
      entry: 2,
      at: '2026-11-19 17:00',
      author: 'owner',
    );

    test('saved as the window quits, they come back whole in the next, '
        'and none goes', () async {
      final store = TrackerDrafts('${dir.path}/tracker-drafts');
      final (controller, book) = await connected();
      final picture = '${dir.path}/paste-1.png';
      File(picture).writeAsBytesSync([1]);
      final commented = trackerTabPath(project, TrackerNumber(13));
      final edited = trackerTabPath(project, TrackerNumber(14));
      final draft = TrackerDraft(
        text: 'see this',
        pictures: [picture],
        files: const ['/notes.txt'],
        base: 4,
        extent: 8,
        replying: const TrackerDraftReply(entry: entry, line: 'Which?'),
      );
      final editing = TrackerDraft(
        text: 'the comment waits',
        edit: TrackerDraftEdit(
          entry: entry,
          base: 'Old words.',
          kept: const ['img-1.png'],
          title: 'Edit',
          line: 'Old words.',
          text: 'New words.',
          selectionBase: 3,
          selectionExtent: 3,
        ),
      );
      final kept = TrackerBook(controller, drafts: store);
      kept.putDraft(commented, draft);
      kept.putDraft(edited, editing);
      kept.keepDraft(trackerTabPath(project, TrackerNumber(15)), text: '');

      kept.saveDrafts();
      kept.dispose();

      expect(sent(), isEmpty);
      expect(File(picture).existsSync(), isTrue, reason: 'it waits too');
      final again = TrackerBook(controller, drafts: store);
      addTearDown(again.dispose);
      expect(again.draft(commented), draft);
      expect(again.draft(edited), editing);
      expect(again.draft(trackerTabPath(project, TrackerNumber(15))), isNull);
      // A book with no disk is the run's alone.
      expect(book.draft(commented), isNull);
    });

    test('what is open in a feed goes with its tab (task 449)', () async {
      final (controller, _) = await connected();
      final book = TrackerBook(controller);
      addTearDown(book.dispose);
      const row = ('2026-12-23 10:00', 'stage build by a');
      book
        ..toggleOpened('a', row)
        ..toggleOpened('b', row)
        ..toggleOpened('c', row)
        ..toggleOpened('c', row);
      expect(book.opened('a'), {row});
      expect(book.opened('c'), isEmpty);

      // One read elsewhere keeps it, as it keeps its place.
      book.keepDraftsOf((_) => false, read: (tab) => tab == 'b');
      expect(book.opened('a'), isEmpty);
      expect(book.opened('b'), {row});
    });

    test('a closed tab\'s draft goes to the disk, not away; emptied, it '
        'leaves the disk', () async {
      final store = TrackerDrafts('${dir.path}/tracker-drafts');
      final (controller, _) = await connected();
      final book = TrackerBook(controller, drafts: store);
      addTearDown(book.dispose);
      final picture = '${dir.path}/paste-1.png';
      File(picture).writeAsBytesSync([1]);
      final tab = trackerTabPath(project, TrackerNumber(13));
      book.keepDraft(tab, text: 'half', pictures: [picture]);

      book.keepDraftsOf((_) => false);

      expect(File(picture).existsSync(), isTrue);
      expect(book.draft(tab)?.text, 'half');
      expect(TrackerBook(controller, drafts: store).draft(tab)?.text, 'half');

      book.keepDraft(tab, text: '');
      book.saveDraft(tab);
      expect(TrackerBook(controller, drafts: store).draft(tab), isNull);
      expect(Directory('${dir.path}/tracker-drafts').listSync(), isEmpty);
    });

    // A new task, epic or periodic task written in its tab and not made
    // waits on the disk over the quit too, whole, consoles or none (the
    // owner's task 336, requirement 1, after task 209); made or thrown
    // away, it leaves the disk (requirement 3).
    test("a new item's draft saved as the window quits comes back whole in "
        'the next; made or thrown away, it leaves the disk', () async {
      final store = TrackerDrafts('${dir.path}/tracker-drafts');
      final (controller, _) = await connected();
      final kept = TrackerBook(controller, drafts: store);
      final task = trackerNewTabPath(project, kept.newDraftId(), epic: 7);
      final epic = trackerNewTabPath(project, kept.newDraftId(), isEpic: true);
      final routine = trackerNewTabPath(
        project,
        kept.newDraftId(),
        routine: true,
      );
      final empty = trackerNewTabPath(project, kept.newDraftId());
      const settings = (
        runner: RoutineRunner.commandThenAgent,
        agent: 'codex',
        rule: 'every day at 9:00',
        command: 'make check',
        login: 'work',
        model: 'gpt-5',
        limit: '30',
        away: true,
        onReturn: AwayReturn.lower,
      );
      kept
        ..keepNewDraft(
          task,
          title: 'Payments',
          body: 'Пусть платят\nкартой',
          folder: 'pay',
          tags: 'money, ui',
          type: TrackerTypeKey.bug,
          deferred: true,
          epic: null,
          release: 3,
          foundIn: 2,
        )
        ..keepNewDraft(epic, title: 'Billing', body: '')
        ..keepNewDraft(routine, title: 'Nightly', body: '', routine: settings)
        ..keepNewDraft(empty, title: '', body: '');

      kept.saveDrafts();
      kept.dispose();

      final again = TrackerBook(controller, drafts: store);
      addTearDown(again.dispose);
      expect(again.newDraft(task), (
        title: 'Payments',
        body: 'Пусть платят\nкартой',
        folder: 'pay',
        tags: 'money, ui',
        type: TrackerTypeKey.bug,
        deferred: true,
        epic: null,
        release: 3,
        foundIn: 2,
        routine: null,
      ));
      expect(again.newDraft(epic)?.title, 'Billing');
      expect(again.newDraft(routine)?.routine, settings);
      expect(again.newDraft(empty), isNull);
      // The ids of this run go past those waiting: a new tab is not one
      // of theirs.
      expect(
        [for (var i = 0; i < 3; i++) again.newDraftId()],
        everyElement(
          isNot(
            anyOf(
              [task, epic, routine].map(trackerNewTabOf).map((tab) => tab!.id),
            ),
          ),
        ),
      );

      // Made, and thrown away: gone from the disk at once, not at the
      // next quit.
      again
        ..dropNewDraft(task)
        ..dropNewDraft(epic);
      final third = TrackerBook(controller, drafts: store);
      addTearDown(third.dispose);
      expect(third.newDraft(task), isNull);
      expect(third.newDraft(epic), isNull);
      expect(third.newDraft(routine)?.title, 'Nightly');

      // Emptied, it leaves the disk at the quit.
      third
        ..keepNewDraft(routine, title: '', body: '')
        ..saveDrafts();
      expect(TrackerBook(controller, drafts: store).newDraft(routine), isNull);
      expect(Directory('${dir.path}/tracker-drafts').listSync(), isEmpty);
    });

    test("a new task's draft of its project's default type, or of none "
        'chosen, is none; of another type it is kept (task 424)', () async {
      final post = TrackerTypeKey.fromWire('post')!;
      helper.reply('tracker_list', {
        ...listJson(project),
        'workflow': {
          'origin': 'project',
          'cycles': {'task': null, 'epic': <Object?>[]},
          'types': [trackerTypeJson('post'), trackerTypeJson('feature')],
          'default_type': 'post',
        },
      });
      final (_, book) = await connected();
      final before = trackerNewTabPath(project, book.newDraftId());
      // Till the list is read, the default is a feature, as before.
      book.keepNewDraft(before, title: '', body: '', type: post);
      expect(book.newDraft(before)?.type, post);
      book.keepNewDraft(
        before,
        title: '',
        body: '',
        type: TrackerTypeKey.feature,
      );
      expect(book.newDraft(before), isNull);

      await book.watch(project);
      final path = trackerNewTabPath(project, book.newDraftId());
      book.keepNewDraft(path, title: '', body: '', type: post);
      expect(book.newDraft(path), isNull);
      book.keepNewDraft(path, title: '', body: '');
      expect(book.newDraft(path), isNull);
      book.keepNewDraft(
        path,
        title: '',
        body: '',
        type: TrackerTypeKey.feature,
      );
      expect(book.newDraft(path)?.type, TrackerTypeKey.feature);
    });

    test("a routine's draft a build before task 393 kept, under its tab of "
        'a periodic task, comes back', () async {
      final store = TrackerDrafts('${dir.path}/tracker-drafts');
      final (controller, _) = await connected();
      final kept = TrackerBook(controller, drafts: store);
      final tab = 'tracker-new:$project#${kept.newDraftId()}@periodic';
      const settings = (
        runner: RoutineRunner.command,
        agent: '',
        rule: 'every 1h',
        command: 'make check',
        login: '',
        model: '',
        limit: '',
        away: false,
        onReturn: null,
      );
      kept
        ..keepNewDraft(tab, title: 'Nightly', body: '', routine: settings)
        ..saveDrafts()
        ..dispose();
      // As the build before wrote it: its settings under `periodic`.
      final file = Directory('${dir.path}/tracker-drafts')
          .listSync()
          .whereType<File>()
          .single;
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      file.writeAsStringSync(
        jsonEncode({
          for (final MapEntry(:key, :value) in json.entries)
            key == 'routine' ? 'periodic' : key: value,
        }),
      );
      expect(file.readAsStringSync(), contains('"periodic":{'));

      final again = TrackerBook(controller, drafts: store);
      addTearDown(again.dispose);
      expect(again.newDraft(tab)?.title, 'Nightly');
      expect(again.newDraft(tab)?.routine, settings);
    });

    // Task 426: a routine the helper moved apart from the tasks.
    test("a routine moved apart takes its drafts and tabs to its key, once, "
        "a project's no tab is open in too", () async {
      final store = TrackerDrafts('${dir.path}/tracker-drafts');
      const other = '/Users/owner/dev/other';
      store.keep(other, TrackerNumber(84), const TrackerDraft(text: 'there'));
      store.keep(project, TrackerNumber(93), const TrackerDraft(text: 'kept'));
      store.keep(
        project,
        TrackerRoutineKey('pochta'),
        const TrackerDraft(text: 'its own'),
      );
      final (controller, _) = await connected();
      final book = TrackerBook(controller, drafts: store);
      addTearDown(book.dispose);
      final moves = <Map<String, String>>[];
      book.onRoutinesMoved = moves.add;
      final tab = trackerTabPath(project, TrackerNumber(84));
      book.keepDraft(tab, text: 'half');

      Map<String, Object?> moved() => snapshotJson()
        ..['trackers'] = [
          {
            'project': project,
            'revision': 1,
            'moved_routines': {'84': 'mail', '93': 'pochta'},
          },
          {
            'project': other,
            'revision': 1,
            'moved_routines': {'84': 'news'},
          },
        ];
      helper.publish(moved());
      await pumpEventQueue();

      final mail = trackerTabPath(project, const TrackerRoutineKey('mail'));
      expect(moves, [
        {
          tab: mail,
          trackerTabPath(project, TrackerNumber(93)): trackerTabPath(
            project,
            const TrackerRoutineKey('pochta'),
          ),
          trackerTabPath(other, TrackerNumber(84)): trackerTabPath(
            other,
            const TrackerRoutineKey('news'),
          ),
        },
      ]);
      expect(book.draft(tab), isNull);
      expect(book.draft(mail)?.text, 'half');
      expect(store.of(other, TrackerNumber(84)), isNull);
      expect(store.of(other, const TrackerRoutineKey('news'))?.text, 'there');
      expect(store.of(project, TrackerNumber(93)), isNull);
      expect(
        store.of(project, const TrackerRoutineKey('pochta'))?.text,
        'its own',
        reason: 'a draft the key has stays',
      );

      helper.publish(moved());
      await pumpEventQueue();
      expect(moves, hasLength(1), reason: 'a move told again moves nothing');
    });

    // The first review of task 426, finding 7: the old draft goes only once
    // the new one is written.
    test('a draft the move could not write at the key stays at its number', () {
      final store = TrackerDrafts(dir.path);
      const project = '/Users/owner/dev/mail';
      store.keep(project, TrackerNumber(84), const TrackerDraft(text: 'half'));
      final at = store.of(project, TrackerNumber(84));
      expect(at?.text, 'half');
      // Where the draft at the key would go stands a folder with a file in
      // it: no rename lands there, as on a full disk.
      final name = dir.listSync().single.uri.pathSegments.last.replaceFirst(
        '-84.json',
        '-@mail.json',
      );
      Directory('${dir.path}/$name').createSync();
      File('${dir.path}/$name/in').writeAsStringSync('x');

      store.move(project, TrackerNumber(84), const TrackerRoutineKey('mail'));
      expect(store.of(project, TrackerNumber(84))?.text, 'half');
      expect(store.of(project, const TrackerRoutineKey('mail')), isNull);
    });

    test('the file names the project, and holds it: a draft read is its '
        'own', () {
      final store = TrackerDrafts(dir.path);
      store.keep(
        '/Users/me/my project',
        TrackerNumber(7),
        const TrackerDraft(text: 'a'),
      );
      store.keep(
        '/Users/me/other/my project',
        TrackerNumber(7),
        const TrackerDraft(text: 'b'),
      );
      final names = [
        for (final file in dir.listSync()) file.uri.pathSegments.last,
      ]..sort();
      expect(names, hasLength(2));
      for (final name in names) {
        expect(name, matches(RegExp(r'^my_project-[0-9a-f]{8}-7\.json$')));
      }
      expect(store.of('/Users/me/my project', TrackerNumber(7))?.text, 'a');
      expect(
        store.of('/Users/me/other/my project', TrackerNumber(7))?.text,
        'b',
      );
      expect(store.of('/Users/me/my project', TrackerNumber(8)), isNull);
      // A file of another form is none.
      File('${dir.path}/${names.first}').writeAsStringSync('[1]');
      expect(store.of('/Users/me/my project', TrackerNumber(7)), isNull);
    });

    test('a draft and a pasted picture a month untouched are swept as the '
        'first draft of a run is kept; one a draft names stays', () {
      final paste = Directory('${dir.path}/tracker-paste')..createSync();
      final store = TrackerDrafts(
        '${dir.path}/tracker-drafts',
        pasteFolder: paste.path,
      );
      final now = DateTime(2026, 12, 10);
      final old = now.subtract(const Duration(days: 31));
      final named = File('${paste.path}/paste-named.png')
        ..writeAsBytesSync([1]);
      final orphan = File('${paste.path}/paste-orphan.png')
        ..writeAsBytesSync([1]);
      final fresh = File('${paste.path}/paste-fresh.png')
        ..writeAsBytesSync([1]);
      // Written by a run before, read by none since.
      store
        ..keep(
          '/p',
          TrackerNumber(1),
          TrackerDraft(text: 'kept', pictures: [named.path]),
        )
        ..keep('/p', TrackerNumber(2), const TrackerDraft(text: 'gone'));
      final stale = Directory(store.directory)
          .listSync()
          .whereType<File>()
          .firstWhere((file) => file.path.endsWith('-2.json'));
      for (final file in [named, orphan, stale]) {
        file.setLastModifiedSync(old);
      }
      TrackerDrafts.forgetSwept();

      store.keep(
        '/p',
        TrackerNumber(3),
        const TrackerDraft(text: 'new'),
        now: now,
      );

      expect(store.of('/p', TrackerNumber(1))?.text, 'kept');
      expect(store.of('/p', TrackerNumber(2)), isNull);
      expect(named.existsSync(), isTrue);
      expect(orphan.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });
  });

  /// «Доставка» of `docs/records/2026-11-21-tracker-sessions-design.md`:
  /// the owner's word goes into the console of the session that is to
  /// hear it, once the helper took the change, or to the helper's note.
  group('delivery', () {
    final en = lookupAppLocalizations(const Locale('en'));

    Map<String, Object?> lastChange() =>
        (helper.requests
                    .lastWhere((request) => request.type == 'tracker_change')
                    .payload['change']!
                as Map)
            .cast<String, Object?>();

    /// The session the last change named to type into (`typing`).
    Object? lastTyping() => helper.requests
        .lastWhere((request) => request.type == 'tracker_change')
        .payload['typing'];

    /// The book over [items], told of the window's sessions.
    // Not a wait of a set length: a busy machine outlasted 40 ms.
    Future<void> until(bool Function() done) async {
      final limit = Stopwatch()..start();
      while (!done() && limit.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Future<TrackerBook> over(
      List<Map<String, Object?>> items,
      TrackerSessions sessions, {
      List<Map<String, Object?>>? after,
      bool disposes = false,
    }) async {
      helper
        ..reply('tracker_list', listJson(project, items: items))
        ..reply(
          'tracker_change',
          listJson(project, revision: 2, items: after ?? items),
        );
      final (_, book) = await connected(disposes: disposes);
      book.sessions = sessions;
      await book.watch(project);
      return book;
    }

    // The codex review of task 181, round 5: the box would not take the
    // note for the task's holder, and the window, seeing only the epic's
    // lead, typed the holder's work into the lead's console.
    for (final shown in [true, false]) {
      test('a decision whose note the box refused goes to the holder the '
          'helper chose, its console shown: $shown', () async {
        final lead = FakeSessionInput();
        final holder = FakeSessionInput();
        final missed = <String>[];
        final items = [
          itemJson(1, title: 'Payments', isEpic: true, session: 'claude a1'),
          itemJson(2, title: 'Refunds', epic: 1, session: 'claude b2'),
        ];
        // The window sees only the lead when the owner presses: it asks to
        // type into the lead, and the holder's console, when shown, comes
        // up meanwhile (round 6).
        final inputs = {'claude a1': lead};
        final book = await over(
          items,
          fakeSessions(inputs: inputs, missed: missed),
        );
        Object? typing;
        helper.replyBy('tracker_change', (payload) {
          typing = payload['typing'];
          if (shown) inputs['claude b2'] = holder;
          return {
            ...listJson(project, revision: 2, items: items),
            'noted': false,
            'note_for': 'claude b2',
          };
        });

        await book.change(
          project,
          const TrackerDecideOffer(
            number: 2,
            offer: 1,
            decision: TrackerOfferDecision.fix,
          ),
          words: en,
        );

        expect(typing, 'claude a1');
        expect(lead.sent, isEmpty);
        if (shown) {
          expect(holder.sent, [
            told(en.trackerToldOfferFix('task', 1, 2, 'Refunds')),
          ]);
          expect(missed, isEmpty);
        } else {
          expect(missed.single, contains('not typed into claude b2'));
        }
      });
    }

    test(
      'the console typed into is named with its process (task 179)',
      () async {
        final own = FakeSessionInput();
        final item = itemJson(2, title: 'Refunds', session: 'claude b2')
          ..['session_process'] = {'pid': 7, 'start_time': 1};
        final book = await over(
          [item],
          fakeSessions(
            byProcess: {('claude b2', 7): own},
            byProcessOnly: true,
            live: {'claude b2'},
          ),
        );

        await book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Refunds first.'),
          words: en,
        );

        final payload = helper.requests
            .lastWhere((request) => request.type == 'tracker_change')
            .payload;
        expect(payload['typing'], 'claude b2');
        expect(payload['typing_process'], {'pid': 7, 'start_time': 1});
        expect(own.sent, hasLength(1));
      },
    );

    test('a decision another process took under the same id meanwhile goes '
        'into that process\'s console (task 179)', () async {
      final before = FakeSessionInput();
      final now = FakeSessionInput();
      Map<String, Object?> held(int pid) =>
          itemJson(2, title: 'Refunds', session: 'claude b2')
            ..['session_process'] = {'pid': pid, 'start_time': pid};
      final book = await over(
        [held(7)],
        fakeSessions(
          byProcess: {('claude b2', 7): before, ('claude b2', 9): now},
          byProcessOnly: true,
          live: {'claude b2'},
        ),
      );
      helper.replyBy(
        'tracker_change',
        (payload) => {
          ...listJson(project, revision: 2, items: [held(9)]),
          'noted': false,
          'note_for': 'claude b2',
        },
      );

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.fix,
        ),
        words: en,
      );

      expect(before.sent, isEmpty);
      expect(now.sent, [told(en.trackerToldOfferFix('task', 1, 2, 'Refunds'))]);
    });

    // The codex review of task 181, round 4: a press in a task's card
    // before the project's first list was read.
    test('a decision before the list is read, the helper leaving no note, '
        'is typed into the holder the answer shows', () async {
      final console = FakeSessionInput();
      helper.reply('tracker_change', {
        ...listJson(
          project,
          items: [itemJson(2, title: 'Pay', session: 'claude a1')],
        ),
        'noted': false,
      });
      final (_, book) = await connected();
      book.sessions = fakeSessions(inputs: {'claude a1': console});

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.fix,
        ),
        words: en,
      );

      expect(lastChange()['delivered'], isFalse);
      expect(console.sent, [told(en.trackerToldOfferFix('task', 1, 2, 'Pay'))]);
    });

    // The codex review of task 181, round 4: sent not typed with the
    // holder's console ready, the decision got both the note and the
    // console's line.
    test('a decision the helper left its note of is typed nowhere', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));
      helper.reply('tracker_change', {
        ...listJson(
          project,
          revision: 2,
          items: [itemJson(2, title: 'Pay', session: 'claude a1')],
        ),
        'noted': true,
      });

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.fix,
          delivered: false,
        ),
        words: en,
      );

      expect(console.sent, isEmpty);
    });

    test('a change before the list is read is left to the helper', () async {
      final console = FakeSessionInput();
      helper.reply(
        'tracker_change',
        listJson(project, items: [itemJson(2, session: 'claude a1')]),
      );
      final (_, book) = await connected();
      book.sessions = fakeSessions(inputs: {'claude a1': console});

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );

      expect(lastChange()['delivered'], isFalse);
      expect(console.sent, isEmpty);
    });

    test('a comment goes into the holder\'s console once the helper took '
        'it, and the helper leaves no note', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: '  Look at it '),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'comment',
        'number': 2,
        'text': '  Look at it ',
      });
      expect(lastTyping(), 'claude a1');
      expect(console.sent, [told(en.trackerToldComment('task', 2, 'Pay'))]);
    });

    // Task 167: a fix decided under an offer is the holder's work, and a
    // note alone reached a session waiting only at its next tool call.
    test('fix it here goes into the holder\'s console, and the helper '
        'leaves no note', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.fix,
        ),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'decide_offer',
        'number': 2,
        'offer': 1,
        'decision': 'fix',
      });
      expect(lastTyping(), 'claude a1');
      expect(console.sent, [told(en.trackerToldOfferFix('task', 1, 2, 'Pay'))]);
    });

    // Task 181: a session heard only of a fix, and told the owner a task
    // whose offer was decided could not close.
    test('a drop goes into the holder\'s console', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 2,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'decide_offer',
        'number': 2,
        'offer': 2,
        'decision': 'drop',
      });
      expect(lastTyping(), 'claude a1');
      expect(console.sent, [
        told(
          'The owner decided offer 2 of task 2 “Pay”: dropped. Nothing to do '
          'here: it no longer holds the task open.',
        ),
      ]);
    });

    // The codex review of task 181: the window still showed the holder,
    // which had let go of the task, and typed the decision into it.
    test('a decision on a task its holder let go of meanwhile is typed '
        'into no console', () async {
      final console = FakeSessionInput();
      final book = await over(
        [itemJson(2, title: 'Pay', session: 'claude a1')],
        fakeSessions(inputs: {'claude a1': console}),
        after: [itemJson(2, title: 'Pay')],
      );

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );

      expect(lastTyping(), 'claude a1');
      expect(console.sent, isEmpty);
    });

    // The codex review of task 181, round 2: a session took the task the
    // window still showed free of the old holder, and the helper, not yet
    // knowing the new one, left nobody a note.
    test('a decision on a task another session took meanwhile is typed '
        'into its console', () async {
      final old = FakeSessionInput();
      final fresh = FakeSessionInput();
      final book = await over(
        [itemJson(2, title: 'Pay', session: 'claude a1')],
        fakeSessions(inputs: {'claude a1': old, 'claude b2': fresh}),
        after: [itemJson(2, title: 'Pay', session: 'claude b2')],
      );

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );

      expect(lastTyping(), 'claude a1');
      expect(old.sent, isEmpty);
      expect(
        fresh.sent,
        contains(told(en.trackerToldOfferDrop('task', 1, 2, 'Pay'))),
      );
    });

    test('a decision on a task another session took meanwhile, its console '
        'not ready, is typed into no console and said missed', () async {
      final old = FakeSessionInput();
      final fresh = FakeSessionInput(ready: false);
      final missed = <String>[];
      final book = await over(
        [itemJson(2, title: 'Pay', session: 'claude a1')],
        fakeSessions(
          inputs: {'claude a1': old, 'claude b2': fresh},
          missed: missed,
        ),
        after: [itemJson(2, title: 'Pay', session: 'claude b2')],
      );

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );

      expect(old.sent, isEmpty);
      expect(fresh.sent, isEmpty);
      expect(missed.single, contains('not typed into claude b2'));
    });

    // The codex review of task 181, round 3: the window sent a decision on
    // a free task untyped, a session the helper did not know yet took it,
    // and the helper, knowing nobody, left no note.
    for (final noted in [false, null, true]) {
      test('a decision sent untyped, the helper saying it left a note: '
          '$noted', () async {
        final fresh = FakeSessionInput();
        final book = await over([
          itemJson(2, title: 'Pay'),
        ], fakeSessions(inputs: {'claude b2': fresh}));
        helper.reply('tracker_change', {
          ...listJson(
            project,
            revision: 2,
            items: [itemJson(2, title: 'Pay', session: 'claude b2')],
          ),
          'noted': ?noted,
        });

        await book.change(
          project,
          const TrackerDecideOffer(
            number: 2,
            offer: 1,
            decision: TrackerOfferDecision.drop,
          ),
          words: en,
        );

        expect(lastTyping(), isNull);
        // Typed only when the helper says it left none: a helper from
        // before the answer said it is taken at its note.
        expect(
          fresh.sent,
          noted == false
              ? [told(en.trackerToldOfferDrop('task', 1, 2, 'Pay'))]
              : isEmpty,
        );
      });
    }

    // The codex review of task 181, rounds 3 and 4: the console a decision
    // went to instead is the book's while it types, and the owner's word
    // to that session meanwhile is left to the helper.
    test('a decision typed into a holder that took the task meanwhile keeps '
        'its console from other words', () async {
      final old = FakeSessionInput();
      final fresh = FakeSessionInput()..takes = false;
      final book = await over(
        [
          itemJson(2, title: 'Pay', session: 'claude a1'),
          itemJson(3, title: 'Ship', session: 'claude b2'),
        ],
        fakeSessions(inputs: {'claude a1': old, 'claude b2': fresh}),
        after: [
          itemJson(2, title: 'Pay', session: 'claude b2'),
          itemJson(3, title: 'Ship', session: 'claude b2'),
        ],
      );

      final deciding = book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );
      while (fresh.tries == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(3), text: 'Look'),
        words: en,
      );
      await deciding;

      expect(lastTyping(), isNull);
      expect(lastChange()['delivered'], isFalse);
      expect(fresh.putIn, [told(en.trackerToldOfferDrop('task', 1, 2, 'Pay'))]);
    });

    // The codex review of task 181, round 3: a decision the helper left
    // its own recipient a note of is typed into no other console.
    test('a decision the helper names a recipient of is typed into no '
        'console', () async {
      final old = FakeSessionInput();
      final fresh = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': old, 'claude b2': fresh}));
      helper.reply('tracker_change', {
        ...listJson(
          project,
          revision: 2,
          items: [itemJson(2, title: 'Pay', session: 'claude b2')],
        ),
        'recipient': 'claude c3',
      });

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.drop,
        ),
        words: en,
      );

      expect(old.sent, isEmpty);
      expect(fresh.sent, isEmpty);
    });

    test('a task for later goes into the holder\'s console with the task '
        'the helper made, and another project\'s folder', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));
      helper.reply('tracker_change', {
        ...listJson(
          project,
          revision: 2,
          items: [itemJson(2, title: 'Pay', session: 'claude a1')],
        ),
        'task': 7,
      });

      final made = await book.decideOffer(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 1,
          decision: TrackerOfferDecision.task,
        ),
        words: en,
      );

      expect(made, (task: 7, project: null));
      expect(lastTyping(), 'claude a1');
      expect(console.sent, [
        told(
          'The owner decided offer 1 of task 2 “Pay”: a task for later, #7. '
          'Nothing to do here: it no longer holds the task open.',
        ),
      ]);

      helper.reply('tracker_change', {
        ...listJson(
          project,
          revision: 3,
          items: [itemJson(2, title: 'Pay', session: 'claude a1')],
        ),
        'task': 4,
        'task_project': '/Users/owner/dev/lib',
      });
      await book.decideOffer(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 2,
          decision: TrackerOfferDecision.task,
        ),
        words: en,
      );

      expect(
        console.sent.last,
        told(
          'The owner decided offer 2 of task 2 “Pay”: a task for later, #4 in '
          '/Users/owner/dev/lib. Nothing to do here: it no longer holds the '
          'task open.',
        ),
      );

      // This project's own path is no other project: the codex review of
      // task 181 found the window's own projects unguarded.
      helper.reply('tracker_change', {
        ...listJson(
          project,
          revision: 4,
          items: [itemJson(2, title: 'Pay', session: 'claude a1')],
        ),
        'task': 8,
        'task_project': project,
      });
      await book.decideOffer(
        project,
        const TrackerDecideOffer(
          number: 2,
          offer: 3,
          decision: TrackerOfferDecision.task,
        ),
        words: en,
      );

      expect(
        console.sent.last,
        told(en.trackerToldOfferTask('task', 3, 2, 'Pay', 8)),
      );
    });

    // The review of task 167, round 2, P3-1: an epic's own offer was said
    // an offer of a task.
    test('fix it here under an epic\'s own offer says the epic', () async {
      final ru = lookupAppLocalizations(const Locale('ru'));
      final console = FakeSessionInput();
      final book = await over([
        itemJson(1, title: 'Consoles', isEpic: true, session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerDecideOffer(
          number: 1,
          offer: 2,
          decision: TrackerOfferDecision.fix,
        ),
        words: en,
      );

      expect(console.sent, [
        told(
          'The owner decided offer 2 of epic 1 “Consoles”: fix it in this '
          'epic before you hand it over.',
        ),
      ]);
      expect(
        ru.trackerToldOfferFix('epic', 2, 1, 'Консоли'),
        'Владелец решил находку 2 эпика 1 «Консоли»: исправить в этом '
        'эпике, прежде чем сдавать эпик.',
      );
      expect(
        ru.trackerToldOfferFix('task', 2, 1, 'Оплата'),
        'Владелец решил находку 2 задачи 1 «Оплата»: исправить в этой '
        'задаче, прежде чем сдавать задачу.',
      );
      // Task 181: the other decisions, of an epic's offer and of a task's.
      expect(
        ru.trackerToldOfferDrop('epic', 2, 1, 'Консоли'),
        'Владелец решил находку 2 эпика 1 «Консоли»: снята. Здесь делать '
        'нечего: эпик она больше не держит.',
      );
      expect(
        ru.trackerToldOfferTask('task', 2, 1, 'Оплата', 7),
        'Владелец решил находку 2 задачи 1 «Оплата»: задача на потом, #7. '
        'Здесь делать нечего: задачу она больше не держит.',
      );
      expect(
        ru.trackerToldOfferTaskThere('task', 2, 1, 'Оплата', 4, '/p/lib'),
        'Владелец решил находку 2 задачи 1 «Оплата»: задача на потом, #4 '
        'в /p/lib. Здесь делать нечего: задачу она больше не держит.',
      );
      expect(
        en.trackerToldOfferTask('epic', 2, 1, 'Consoles', 7),
        'The owner decided offer 2 of epic 1 “Consoles”: a task for later, '
        '#7. Nothing to do here: it no longer holds the epic open.',
      );
    });

    test(
      'words the window would type into the lead are not typed when the '
      'helper names the holder it knows live: the note is the holder\'s',
      () async {
        final lead = FakeSessionInput();
        final items = [
          itemJson(
            1,
            title: 'Icons',
            isEpic: true,
            status: null,
            session: 'codex l1',
          ),
          itemJson(2, title: 'Tray', epic: 1, session: 'claude h1'),
        ];
        final book = await over(
          items,
          fakeSessions(inputs: {'codex l1': lead}),
        );
        helper.reply('tracker_change', {
          ...listJson(project, revision: 2, items: items),
          'recipient': 'claude h1',
        });

        await book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        );

        expect(lastChange(), isNot(contains('delivered')));
        expect(lastTyping(), 'codex l1');
        expect(lead.sent, isEmpty);
      },
    );

    test('a change the window types nothing of names no session to type '
        'into', () async {
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(live: {'claude a1'}));

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );

      expect(lastChange(), containsPair('delivered', false));
      expect(lastTyping(), isNull);
    });

    // Task 411: before it, the helper left a note, which waited for the
    // session's next call, and a session the owner left at its question sat
    // with it.
    test('a console asking the owner is not typed into while it asks: the '
        'words wait for its answer, and no note', () async {
      final console = FakeSessionInput(askingOwner: true);
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(lastChange(), isNot(contains('delivered')));
      expect(lastTyping(), 'claude a1');
      expect(console.sent, isEmpty);

      console.askingOwner = false;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(console.sent, [told(en.trackerToldComment('task', 2, 'Pay'))]);
    });

    test('a codex with no composer is not typed into either', () async {
      final codex = FakeSessionInput(ready: false);
      final book = await over([
        itemJson(2, title: 'Pay', session: 'codex t1'),
      ], fakeSessions(inputs: {'codex t1': codex}));

      await book.change(
        project,
        const TrackerSetStatus(number: 2, status: TrackerStatus.done),
        words: en,
      );

      expect(lastChange(), containsPair('delivered', false));
      expect(codex.sent, isEmpty);
    });

    /// The answer to a change, with [events] for the window to print.
    Map<String, Object?> withEvents(
      List<Map<String, Object?>> items,
      List<Map<String, Object?>> events,
    ) => {...listJson(project, revision: 2, items: items), 'events': events};

    Map<String, Object?> eventJson(String id, String session, String text) => {
      'id': id,
      'number': int.parse(id.split('-').first),
      'session': session,
      'text': '[event $id] Saqlume: $text',
    };

    List<Object?> seenIds() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_events_seen') ...[
          request.payload['project'],
          ...(request.payload['ids']! as List),
        ],
    ];

    test('an event of the change is printed into its holder\'s console as '
        'the helper wrote it, and the helper is told it was', () async {
      final console = FakeSessionInput();
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-2', 'claude a1', 'the owner accepted stage "Design".'),
        ]),
      );

      await book.change(
        project,
        const TrackerAcceptStage(number: 1, stage: 'design', since: 3),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'accept_stage',
        'number': 1,
        'stage': 'design',
        'since': 3,
      });
      expect(console.sent, [
        '[event 1-2] Saqlume: the owner accepted stage "Design".',
      ]);
      expect(seenIds(), [project, '1-2']);
    });

    // Task 411.
    test('an event for a console asking a question of its own waits for it, '
        'the helper asked to hold it, and is printed once it goes', () async {
      final console = FakeSessionInput(ready: false)..asksInstead = true;
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-2', 'claude a1', 'the owner accepted stage "Design".'),
        ]),
      );

      await book
          .change(
            project,
            const TrackerAcceptStage(number: 1, stage: 'design', since: 3),
            words: en,
          )
          .timeout(const Duration(seconds: 1));
      List<Object?> idsOf(String type) => [
        for (final request in helper.requests)
          if (request.type == type) ...(request.payload['ids']! as List),
      ];
      await until(() => idsOf('tracker_events_wait').contains('1-2'));

      expect(console.sent, isEmpty);
      expect(idsOf('tracker_events_missed'), isEmpty);
      expect(idsOf('tracker_events_wait'), contains('1-2'));

      console
        ..asksInstead = false
        ..ready = true;
      await until(() => seenIds().length > 1);

      expect(console.sent, [
        '[event 1-2] Saqlume: the owner accepted stage "Design".',
      ]);
      expect(seenIds(), [project, '1-2']);
      expect(idsOf('tracker_events_missed'), isEmpty);
    });

    // Codex review of task 411, round 1, finding 4: a prompt of the
    // owner's the console kept for the question is typed the moment it
    // goes, and the event, finding the console not ready, went as a note.
    test('an event kept for a question waits for the console to take words '
        'once it went: a prompt of the owner\'s typed first', () async {
      final console = FakeSessionInput(ready: false)..asksInstead = true;
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-2', 'claude a1', 'the owner accepted stage "Design".'),
        ]),
      );
      await book
          .change(
            project,
            const TrackerAcceptStage(number: 1, stage: 'design', since: 3),
            words: en,
          )
          .timeout(const Duration(seconds: 1));
      List<Object?> idsOf(String type) => [
        for (final request in helper.requests)
          if (request.type == type) ...(request.payload['ids']! as List),
      ];

      // The question goes; the console types the owner's prompt a while.
      console.asksInstead = false;
      await Future<void>.delayed(const Duration(milliseconds: 12));
      expect(console.sent, isEmpty);
      expect(idsOf('tracker_events_missed'), isEmpty);

      console.ready = true;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(console.sent, [
        '[event 1-2] Saqlume: the owner accepted stage "Design".',
      ]);
      expect(seenIds(), [project, '1-2']);
      expect(idsOf('tracker_events_missed'), isEmpty);
    });

    // Codex review of task 411, round 2, finding 7: the helper told the
    // event as a note while the window waited for the console to take
    // words; printed after, it was heard twice.
    test('an event the helper told meanwhile is printed nowhere once the '
        'console takes words', () async {
      final console = FakeSessionInput(ready: false)..asksInstead = true;
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-2', 'claude a1', 'the owner accepted stage "Design".'),
        ]),
      );
      await book
          .change(
            project,
            const TrackerAcceptStage(number: 1, stage: 'design', since: 3),
            words: en,
          )
          .timeout(const Duration(seconds: 1));
      console.asksInstead = false;
      await Future<void>.delayed(const Duration(milliseconds: 8));
      helper.reply('tracker_events_wait', {
        'gone': ['1-2'],
      });
      console.ready = true;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(console.sent, isEmpty);
      expect(seenIds(), isEmpty);
    });

    test('the events of one holder go in one text, in their order', () async {
      final console = FakeSessionInput();
      final items = [
        itemJson(1, isEpic: true, status: null, session: 'claude a1'),
        itemJson(2, epic: 1, status: 'review', session: 'claude a1'),
        itemJson(3, epic: 1, status: 'review'),
      ];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('2-1', 'claude a1', 'go on with task 2.'),
          eventJson('3-4', 'claude a1', 'go on with task 3.'),
        ]),
      );

      await book.change(
        project,
        const TrackerSetMode(number: 1, mode: TrackerMode.auto),
      );

      expect(console.sent, [
        '[event 2-1] Saqlume: go on with task 2.\n\n'
            '[event 3-4] Saqlume: go on with task 3.',
      ]);
      expect(seenIds(), [project, '2-1', '3-4']);
    });

    test('the holder of an event hears it alone, not the window\'s own word '
        'of the change besides', () async {
      final console = FakeSessionInput();
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-1', 'claude a1', 'gate "Plan" no longer waits.'),
        ]),
      );

      await book.change(
        project,
        const TrackerSetMode(number: 1, mode: TrackerMode.auto),
        words: en,
      );

      // Typed by the window, as the helper was told: no note of its own.
      expect(lastChange(), isNot(contains('delivered')));
      expect(console.sent, [
        '[event 1-1] Saqlume: gate "Plan" no longer waits.',
      ]);
      expect(seenIds(), [project, '1-1']);
    });

    test('an event of another item leaves the holder the window\'s word of '
        'the change itself', () async {
      final console = FakeSessionInput();
      final items = [
        itemJson(1, isEpic: true, status: null, session: 'claude a1'),
        itemJson(2, epic: 1, status: 'review', session: 'claude a1'),
      ];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [eventJson('2-1', 'claude a1', 'go on with 2.')]),
      );

      await book.change(
        project,
        const TrackerSetMode(number: 1, mode: TrackerMode.auto),
        words: en,
      );

      expect(console.sent, [
        '[event 2-1] Saqlume: go on with 2.',
        told(en.trackerToldMode('epic', 1, 'Task', 'auto')),
      ]);
      expect(seenIds(), [project, '2-1']);
    });

    test('a window closed while the helper hears of one holder\'s events '
        'prints no other\'s', () async {
      final first = FakeSessionInput();
      final second = FakeSessionInput();
      final items = [
        itemJson(1, status: 'review', session: 'claude a1'),
        itemJson(2, status: 'review', session: 'claude b2'),
      ];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': first, 'claude b2': second}),
        disposes: true,
      );
      helper
        ..reply(
          'tracker_change',
          withEvents(items, [
            eventJson('1-1', 'claude a1', 'one.'),
            eventJson('2-1', 'claude b2', 'two.'),
          ]),
        )
        ..hold('tracker_events_seen');

      final changing = book.change(
        project,
        const TrackerReturnToStage(number: 1, stage: 'plan'),
      );
      await pumpEventQueue();
      expect(first.sent, ['[event 1-1] Saqlume: one.']);
      book.dispose();
      helper.letGo('tracker_events_seen');
      await changing;

      expect(second.sent, isEmpty);
      expect(seenIds(), [project, '1-1']);
    });

    test('an event whose holder has no console here, or one not taking '
        'words, is left to the helper', () async {
      final busy = FakeSessionInput(ready: false);
      final asking = FakeSessionInput(askingOwner: true);
      final items = [
        itemJson(1, status: 'review', session: 'claude a1'),
        itemJson(2, status: 'review', session: 'claude b2'),
        itemJson(3, status: 'review', session: 'claude c3'),
      ];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude b2': busy, 'claude c3': asking}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [
          eventJson('1-1', 'claude a1', 'one.'),
          eventJson('2-1', 'claude b2', 'two.'),
          eventJson('3-1', 'claude c3', 'three.'),
        ]),
      );

      await book.change(
        project,
        const TrackerReturnToStage(number: 1, stage: 'plan'),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'return_to_stage',
        'number': 1,
        'stage': 'plan',
      });
      expect(busy.sent, isEmpty);
      expect(asking.sent, isEmpty);
      expect(seenIds(), isEmpty);
    });

    // Task 277: a holder asleep is live and has no console. The book types
    // nothing into it, nor into its epic's lead in its place: the owner's
    // word goes as not typed and the events as missed, into the helper's
    // box the window wakes it for (`SleeperWaker`), with no alert.
    test("a sleeping holder's word and events go to the helper, not to the "
        "epic's lead", () async {
      final lead = FakeSessionInput();
      final missed = <String>[];
      final items = [
        itemJson(
          1,
          title: 'Icons',
          isEpic: true,
          status: null,
          session: 'claude l1',
        ),
        itemJson(
          2,
          title: 'Pay',
          epic: 1,
          status: 'review',
          session: 'claude s2',
        ),
      ];
      final book = await over(
        items,
        fakeSessions(
          inputs: {'claude l1': lead},
          asleep: {'claude s2'},
          missed: missed,
        ),
      );

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );
      expect(lastChange(), containsPair('delivered', false));

      helper.reply(
        'tracker_change',
        withEvents(items, [eventJson('2-1', 'claude s2', 'two.')]),
      );
      await book.change(
        project,
        const TrackerReturnToStage(number: 2, stage: 'plan'),
        words: en,
      );
      await pumpEventQueue();

      expect(lead.sent, isEmpty);
      expect(seenIds(), isEmpty);
      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'tracker_events_missed') request.payload['ids'],
        ],
        [
          ['2-1'],
        ],
      );
      expect(missed, isEmpty, reason: 'no alert: the box holds them');
    });

    test('an event a console waits to send is said printed once it went '
        'with Enter', () async {
      final console = FakeSessionInput()..typing = true;
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [eventJson('1-1', 'claude a1', 'one.')]),
      );

      await book.change(
        project,
        const TrackerReturnToStage(number: 1, stage: 'plan'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(console.sent, ['[event 1-1] Saqlume: one.']);
      expect(seenIds(), isEmpty);

      // Pasted, its Enter not gone yet: not printed (task 178).
      console.typing = false;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(seenIds(), isEmpty);

      console.sendAll();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(seenIds(), [project, '1-1']);
    });

    test('an event a console closed before pasting is never said printed: '
        'the helper leaves it to the holder as a note', () async {
      // A console let go of keeps typing for good, and no word of a drop
      // comes (`ConsoleSession.dispose`).
      final console = FakeSessionInput()..typing = true;
      final missed = <String>[];
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}, missed: missed),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [eventJson('1-1', 'claude a1', 'one.')]),
      );

      await book.change(
        project,
        const TrackerReturnToStage(number: 1, stage: 'plan'),
      );
      // Past twice the patience (20 ms here) the book stops waiting.
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(console.sent, ['[event 1-1] Saqlume: one.']);
      expect(seenIds(), isEmpty);
      expect(missed, isEmpty);
    });

    test('an event a console gives up on is not said printed: the helper '
        'leaves it to the holder as a note', () async {
      final console = FakeSessionInput()..typing = true;
      final missed = <String>[];
      final items = [itemJson(1, status: 'review', session: 'claude a1')];
      final book = await over(
        items,
        fakeSessions(inputs: {'claude a1': console}, missed: missed),
      );
      helper.reply(
        'tracker_change',
        withEvents(items, [eventJson('1-1', 'claude a1', 'one.')]),
      );

      await book.change(
        project,
        const TrackerReturnToStage(number: 1, stage: 'plan'),
      );
      await pumpEventQueue();
      console.dropAll();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(seenIds(), isEmpty);
      expect(missed, [
        'tracker $project: events 1-1 were not typed into claude a1; '
            'the helper leaves them to it as a note',
      ]);
    });

    test('a status the window does not type keeps the tasks the owner was '
        'asked about', () async {
      final book = await over([
        itemJson(3, isEpic: true, status: null, session: 'claude a1'),
      ], fakeSessions());

      await book.change(
        project,
        const TrackerSetStatus(
          number: 3,
          status: TrackerStatus.done,
          seen: [14],
        ),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'set_status',
        'number': 3,
        'status': 'done',
        'seen': [14],
        'delivered': false,
      });
    });

    test(
      'a console that gives up on a printed event tells the window',
      () async {
        final console = FakeSessionInput();
        final missed = <String>[];
        final items = [itemJson(1, status: 'review', session: 'claude a1')];
        final book = await over(
          items,
          fakeSessions(inputs: {'claude a1': console}, missed: missed),
        );
        helper.reply(
          'tracker_change',
          withEvents(items, [eventJson('1-2', 'claude a1', 'go on.')]),
        );

        await book.change(
          project,
          const TrackerReturnToStage(number: 1, stage: 'plan', text: 'Why?'),
        );
        console.dropAll();

        expect(missed, hasLength(1));
        expect(missed.single, contains('1-2'));
        expect(missed.single, contains('claude a1'));
      },
    );

    test('a refused change types nothing', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));
      helper.refuse(
        'tracker_change',
        code: 'tracker_header_broken',
        message: 'The header of item 2 cannot be read.',
      );

      await expectLater(
        book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        ),
        throwsA(isA<HelperProtocolException>()),
      );
      expect(console.sent, isEmpty);
    });

    test('a holder live outside the window gets the helper\'s note', () async {
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(live: {'claude a1'}));

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );

      expect(lastChange(), containsPair('delivered', false));
    });

    test(
      'a change with no words to type leaves the note to the helper',
      () async {
        final console = FakeSessionInput();
        final book = await over([
          itemJson(2, title: 'Pay', session: 'claude a1'),
        ], fakeSessions(inputs: {'claude a1': console}));

        await book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        );

        expect(lastChange(), containsPair('delivered', false));
        expect(console.sent, isEmpty);
      },
    );

    test('an item the list shows no holder of goes as not typed: the list '
        'may lag the helper\'s, which notes only a live holder', () async {
      final book = await over([itemJson(2)], fakeSessions());

      await book.change(
        project,
        const TrackerSetStatus(number: 2, status: TrackerStatus.done),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'set_status',
        'number': 2,
        'status': 'done',
        'delivered': false,
      });
    });

    test('a reopen is never typed: the helper, which knows where the item '
        'comes back, leaves the note', () async {
      final lead = FakeSessionInput();
      final book = await over([
        itemJson(
          1,
          title: 'Icons',
          isEpic: true,
          status: null,
          session: 'claude l1',
        ),
      ], fakeSessions(inputs: {'claude l1': lead}));

      await book.change(
        project,
        const TrackerReopen(ref: TrackerNumber(2)),
        words: en,
      );

      expect(lastChange(), {'kind': 'reopen', 'number': 2, 'delivered': false});
      expect(lead.sent, isEmpty);
    });

    test('a task of an epic with no live holder is told to the epic\'s '
        'lead', () async {
      final lead = FakeSessionInput();
      final book = await over([
        itemJson(
          1,
          title: 'Icons',
          isEpic: true,
          status: null,
          session: 'claude l1',
        ),
        itemJson(2, title: 'Pay', epic: 1, session: 'claude gone'),
      ], fakeSessions(inputs: {'claude l1': lead}));

      await book.change(
        project,
        const TrackerSetStatus(number: 2, status: TrackerStatus.dropped),
        words: en,
      );

      expect(lastChange(), isNot(contains('delivered')));
      expect(lead.sent, [told(en.trackerToldTaskStatus('dropped', 2, 'Pay'))]);
    });

    test('a deferred task put back in the plan is told so, not taken '
        'back (task 76)', () async {
      final lead = FakeSessionInput();
      final book = await over([
        itemJson(
          1,
          title: 'Icons',
          isEpic: true,
          status: null,
          session: 'claude l1',
        ),
        itemJson(2, title: 'Pay', epic: 1, status: 'deferred'),
        itemJson(3, title: 'Card', epic: 1, status: 'review'),
      ], fakeSessions(inputs: {'claude l1': lead}));

      for (final number in [2, 3]) {
        await book.change(
          project,
          TrackerSetStatus(number: number, status: TrackerStatus.open),
          words: en,
        );
      }

      expect(lead.sent, [
        told(en.trackerToldTaskPlanned(2, 'Pay')),
        told(en.trackerToldTaskStatus('open', 3, 'Card')),
      ]);
      expect(
        en.trackerToldTaskPlanned(2, 'Pay'),
        'The owner put task 2 “Pay” back in the plan.',
      );
    });

    test('the owner deferring a task is told to its holder, and goes as not '
        'typed when the window types nothing (task 76)', () async {
      final holder = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', status: 'working', session: 'claude h1'),
        itemJson(3, title: 'Card', status: 'working', session: 'claude gone'),
      ], fakeSessions(inputs: {'claude h1': holder}));

      await book.change(
        project,
        const TrackerSetStatus(number: 2, status: TrackerStatus.deferred),
        words: en,
      );
      expect(lastChange(), isNot(contains('delivered')));
      expect(holder.sent, [
        told(en.trackerToldTaskStatus('deferred', 2, 'Pay')),
      ]);
      expect(
        en.trackerToldTaskStatus('deferred', 2, 'Pay'),
        'The owner deferred task 2 “Pay”.',
      );

      await book.change(
        project,
        const TrackerSetStatus(number: 3, status: TrackerStatus.deferred),
        words: en,
      );
      expect(lastChange(), containsPair('delivered', false));
    });

    test(
      'a task held live outside the window is not typed to the lead',
      () async {
        final lead = FakeSessionInput();
        final book = await over([
          itemJson(
            1,
            title: 'Icons',
            isEpic: true,
            status: null,
            session: 'claude l1',
          ),
          itemJson(2, title: 'Pay', epic: 1, session: 'codex t9'),
        ], fakeSessions(inputs: {'claude l1': lead}, live: {'codex t9'}));

        await book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        );

        expect(lastChange(), containsPair('delivered', false));
        expect(lead.sent, isEmpty);
      },
    );

    test('a removal is told to the session the item had', () async {
      final holder = FakeSessionInput();
      final book = await over(
        [
          itemJson(1, title: 'Icons', isEpic: true, status: null),
          itemJson(2, title: 'Login', epic: 1, session: 'claude t1'),
        ],
        fakeSessions(inputs: {'claude t1': holder}),
        after: [itemJson(1, title: 'Icons', isEpic: true, status: null)],
      );

      await book.change(
        project,
        const TrackerRemove(ref: TrackerNumber(2)),
        words: en,
      );

      expect(lastChange(), {'kind': 'remove', 'number': 2});
      expect(holder.sent, [told(en.trackerToldRemoved('task', 2, 'Login'))]);
    });

    test('the comments not sent on a task go with it, and with its epic when '
        'its tasks go too', () async {
      final epic = [
        itemJson(1, title: 'Icons', isEpic: true, status: null),
        itemJson(2, title: 'Login', epic: 1),
      ];
      for (final (change, gone) in [
        (const TrackerRemove(ref: TrackerNumber(2)), true),
        (const TrackerRemove(ref: TrackerNumber(1), withTasks: true), true),
        (const TrackerRemove(ref: TrackerNumber(1)), false),
      ]) {
        final book = await over(epic, fakeSessions(), after: []);
        final drafts = book.lineDrafts(project, 2);
        final id = drafts.begin(comment: 5).id;
        drafts
          ..type(id, 'Why?')
          ..accept(id);
        await book.change(project, change);
        expect(book.lineDrafts(project, 2).all, gone ? isEmpty : isNotEmpty);
      }
    });

    group("the owner's comments on the changes (task 382)", () {
      final place = LinePlace(
        file: 'a.dart',
        now: (blob: 'n1', from: 3, to: 4),
        code: const ['+one', '+two'],
        at: DateTime(2026, 12, 23, 12),
      );
      final items = [itemJson(2, title: 'Login', session: 'claude t1')];
      late FakeSessionInput holder;
      late TrackerBook book;

      setUp(() async {
        holder = FakeSessionInput();
        book = await over(items, fakeSessions(inputs: {'claude t1': holder}));
        final drafts = book.lineDrafts(project, 2);
        final first = drafts.begin(place: place).id;
        final more = drafts.begin(comment: 5).id;
        drafts
          ..type(first, 'Why two?')
          ..accept(first)
          ..type(more, 'Still so.')
          ..accept(more)
          ..words = ' In all the files. ';
      });

      List<Map<String, Object?>> packets() => [
        for (final request in helper.requests)
          if (request.type == 'tracker_change')
            ((request.payload['change']! as Map)['packet']! as Map)
                .cast<String, Object?>(),
      ];

      /// The task's folder as it is once the last packet is in it; with
      /// [told] false its entry in the feed is not there yet.
      void there({bool told = true}) => helper.replyBy(
        'tracker_task',
        (_) => {
          'item': items.single,
          'folder': '/tmp/2',
          'body': '',
          'entries': [
            if (told)
              {
                'at': '2026-12-23 12:01',
                'author': 'owner',
                'text': 'Comments.',
                'packet': 1,
              },
          ],
          'files': <Object?>[],
          'line_comments': {
            'packets': [
              {'number': 1, 'id': packets().last['id'], 'at': 1},
            ],
            'comments': <Object?>[],
          },
        },
      );

      void refuse() => helper.refuse(
        'tracker_change',
        code: 'tracker_write_failed',
        message: 'The disk is full.',
      );

      Future<void> send({List<String>? only, String? returning}) =>
          book.sendLineComments(
            project,
            2,
            only: only,
            returning: returning,
            words: en,
          );

      test('they go in one packet, and the session is told once', () async {
        final drafts = book.lineDrafts(project, 2);
        final first = drafts.all.first.id;
        await send();
        expect(lastChange(), {
          'kind': 'line_comments',
          'number': 2,
          'packet': {
            'id': packets().single['id'],
            'words': 'In all the files.',
            'comments': [
              {'id': first, 'place': place.toJson(), 'text': 'Why two?'},
              {'comment': 5, 'text': 'Still so.'},
            ],
          },
        });
        expect(holder.sent, [told(en.trackerToldLineComments(2, 2, 'Login'))]);
        expect(drafts.all, isEmpty);
        expect(drafts.words, isEmpty);
        expect(drafts.pending, isNull);
      });

      test(
        'with no console to tell them in, the helper leaves the note',
        () async {
          book.sessions = fakeSessions(live: {'claude t1'});
          await send();
          expect(lastChange(), containsPair('delivered', false));
          expect(holder.sent, isEmpty);
        },
      );

      test('only those asked for go; the rest wait', () async {
        final drafts = book.lineDrafts(project, 2);
        final [first, more] = [for (final draft in drafts.all) draft.id];
        await send(only: [first]);
        expect([for (final draft in drafts.all) draft.id], [more]);
      });

      test('a return with them is told by its event alone', () async {
        await send(returning: 'build');
        expect(lastChange(), containsPair('returning', 'build'));
        expect(holder.sent, isEmpty);
      });

      // The refusal stands for an answer lost: the packet is there.
      test('one that got there though its answer did not is sent', () async {
        refuse();
        there();
        await send();
        expect(book.lineDrafts(project, 2).all, isEmpty);
        expect(packets(), hasLength(1));
      });

      test('a refused one leaves the drafts, and goes again as the same '
          'packet, or as another once it says something else', () async {
        final drafts = book.lineDrafts(project, 2);
        refuse();
        helper.reply('tracker_task', {
          'item': items.single,
          'folder': '/tmp/2',
          'body': '',
          'entries': <Object?>[],
          'files': <Object?>[],
        });
        await expectLater(send(), throwsA(isA<HelperProtocolException>()));
        expect(drafts.ready, hasLength(2));
        await expectLater(send(), throwsA(isA<HelperProtocolException>()));
        drafts.words = '';
        await expectLater(send(), throwsA(isA<HelperProtocolException>()));
        final ids = [for (final packet in packets()) packet['id']];
        expect(ids[1], ids[0]);
        expect(ids[2], isNot(ids[0]));
        expect(holder.sent, isEmpty);

        helper.stopRefusing('tracker_change');
        await send();
        expect(packets().last['id'], ids[2]);
        expect(drafts.all, isEmpty);
      });

      test('one known to have got there since is not sent again', () async {
        final drafts = book.lineDrafts(project, 2);
        refuse();
        helper.reply('tracker_task', <String, Object?>{});
        await expectLater(send(), throwsA(anything));
        helper.stopRefusing('tracker_change');
        there();
        await send();
        expect(packets(), hasLength(1));
        expect(drafts.all, isEmpty);
      });

      test('one written halfway goes again', () async {
        refuse();
        helper.reply('tracker_task', <String, Object?>{});
        await expectLater(send(), throwsA(anything));
        helper.stopRefusing('tracker_change');
        there(told: false);
        await send();
        final sent = packets();
        expect(sent, hasLength(2));
        expect(sent.last['id'], sent.first['id']);
      });
    });

    group("the owner's comments on what a session changed (task 453)", () {
      final place = LinePlace(
        file: 'a.dart',
        now: (blob: 'n1', from: 3, to: 4),
        code: const ['+one', '+two'],
        at: DateTime(2026, 12, 24, 12),
      );
      const process = TrackerProcess(pid: 7, startTime: 1);
      late FakeSessionInput console;
      late TrackerBook book;

      List<Map<String, Object?>> packets() => [
        for (final request in helper.requests)
          if (request.type == 'session_comments_send') request.payload,
      ];

      List<Object?> idsOf(String type) => [
        for (final request in helper.requests)
          if (request.type == type) ...(request.payload['ids']! as List),
      ];

      /// What the helper keeps once the last packet is there.
      void there() => helper.replyBy(
        'session_comments',
        (_) => {
          'line_comments': {
            'packets': [
              {
                'number': 1,
                'id': (packets().last['packet']! as Map)['id'],
                'at': 1,
              },
            ],
            'comments': <Object?>[],
          },
        },
      );

      setUp(() async {
        console = FakeSessionInput();
        book = await over([], fakeSessions(inputs: {'claude s1': console}));
        final drafts = book.sessionLineDrafts(project, 'claude-s1', 'k3f9');
        final id = drafts.begin(place: place).id;
        drafts
          ..type(id, 'Why two?')
          ..accept(id)
          ..words = 'All.';
        helper
          ..replyBy(
            'session_comments_send',
            (payload) => {
              'record': 'k3f9',
              'packet': 1,
              if (payload['typed'] == true) ...{
                'text': 'Saqlume: the owner sent 1 comment.',
                'word': {'id': 'changes-k3f9-1', 'session': 'claude s1'},
              },
            },
          )
          ..replyBy('tracker_events_wait', (payload) => {'gone': <Object?>[]});
      });

      LineDrafts drafts() =>
          book.sessionLineDrafts(project, 'claude-s1', 'k3f9');

      Future<void> send() => book.sendSessionComments(
        project,
        'claude-s1',
        'k3f9',
        process: process,
      );

      test('go in one packet, printed once and told as heard', () async {
        final id = drafts().all.single.id;
        await send();
        await pumpEventQueue();
        final sent = packets().single;
        expect(sent, {
          'session': 'claude-s1',
          'record': 'k3f9',
          'typed': true,
          'packet': {
            'id': (sent['packet']! as Map)['id'],
            'words': 'All.',
            'comments': [
              {'id': id, 'place': place.toJson(), 'text': 'Why two?'},
            ],
          },
          'process': process.toJson(),
        });
        expect(console.sent, ['Saqlume: the owner sent 1 comment.']);
        expect(idsOf('tracker_events_seen'), ['changes-k3f9-1']);
        expect(drafts().all, isEmpty);
        expect(drafts().words, isEmpty);
      });

      test('with no console, or one the window never types into, the helper '
          'leaves the note', () async {
        console.types = false;
        await send();
        expect(packets().single['typed'], isFalse);
        expect(console.sent, isEmpty);

        book.sessions = fakeSessions(live: {'claude s1'});
        final id = drafts().begin(place: place).id;
        drafts()
          ..type(id, 'And?')
          ..accept(id);
        await send();
        expect(packets().last['typed'], isFalse);
      });

      test('a console that takes no words yet is waited for', () async {
        console.ready = false;
        await send();
        await pumpEventQueue();
        expect(drafts().all, isEmpty, reason: 'they went');
        expect(console.sent, isEmpty);
        console.ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), ['changes-k3f9-1']);
      });

      test('a console with a question gets them once it goes', () async {
        console
          ..ready = false
          ..asksInstead = true;
        await send();
        await pumpEventQueue();
        expect(console.sent, isEmpty);
        console
          ..asksInstead = false
          ..ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(console.sent, hasLength(1));
      });

      test('an answer lost: they got there, and do not go twice', () async {
        helper.refuse(
          'session_comments_send',
          code: 'internal_error',
          message: 'Lost.',
        );
        there();
        await send();
        expect(drafts().all, isEmpty);
        expect(packets(), hasLength(1));
      });

      test(
        'on changes kept no more they stay, and are found as lost',
        () async {
          for (final route in ['session_comments_send', 'session_comments']) {
            helper.refuse(
              route,
              code: 'session_changes_gone',
              message: 'Gone.',
            );
          }
          await expectLater(send(), throwsA(isA<HelperProtocolException>()));
          expect(drafts().ready, hasLength(1));
          expect(
            trackerRefusalSaid(
              en,
              const HelperProtocolException('session_changes_gone', 'Gone.'),
            ),
            en.sessionChangesGone,
          );
        },
      );

      test('those never sent whose changes are gone are found after a '
          'restart, by their project', () async {
        final dir = Directory.systemTemp.createTempSync('lost-comments-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final (controller, _) = await connected();
        final store = TrackerDrafts(dir.path);
        final before = TrackerBook(controller, drafts: store);
        for (final record in ['gone', 'kept', 'half', 'none']) {
          final drafts = before.sessionLineDrafts(project, 'claude-s1', record);
          final id = drafts.begin(place: place).id;
          drafts.type(id, record == 'none' ? ' ' : 'On $record');
          if (record != 'half') drafts.accept(id);
        }
        before
          ..saveDrafts()
          ..dispose();
        helper
          ..reply('session_comments', {
            'line_comments': {'packets': <Object?>[], 'comments': <Object?>[]},
          })
          ..refuseIf(
            'session_comments',
            (payload) => payload['record'] != 'kept',
            code: 'session_changes_gone',
            message: 'Gone.',
          );
        final long = DateTime.now().subtract(const Duration(days: 20));
        for (final file in dir.listSync().whereType<File>()) {
          file.setLastModifiedSync(long);
        }
        final after = TrackerBook(controller, drafts: store);
        addTearDown(after.dispose);
        final lost = await after.lostComments(project);
        expect(
          [
            for (final drafts in lost)
              for (final one in drafts.written) one.text,
          ],
          ['On gone', 'On half'],
        );
        expect(await after.lostComments('/other'), isEmpty);
        // Looking for them at every start does not put off their end.
        for (final file in dir.listSync().whereType<File>()) {
          expect(
            DateTime.now().difference(file.lastModifiedSync()).inDays,
            20,
            reason: file.path,
          );
        }
        lost.first.forget();
        expect(await after.lostComments(project), hasLength(1));
        expect(store.sessionsLines(project), hasLength(2));
      });
    });

    test('a removal its console gave up on is told as kept nowhere', () async {
      final missed = <String>[];
      final holder = FakeSessionInput();
      final book = await over(
        [itemJson(2, title: 'Login', session: 'claude t1')],
        fakeSessions(inputs: {'claude t1': holder}, missed: missed),
        after: [],
      );

      await book.change(
        project,
        const TrackerRemove(ref: TrackerNumber(2)),
        words: en,
      );
      holder.dropAll();

      expect(missed.single, contains('no feed keeps it'));
    });

    test('a removed epic is told to its lead as it was removed', () async {
      for (final (withTasks, what) in [(false, 'heading'), (true, 'epic')]) {
        final lead = FakeSessionInput();
        final book = await over(
          [
            itemJson(
              1,
              title: 'Icons',
              isEpic: true,
              status: null,
              session: 'claude l1',
            ),
          ],
          fakeSessions(inputs: {'claude l1': lead}),
          after: [],
        );

        await book.change(
          project,
          TrackerRemove(ref: TrackerNumber(1), withTasks: withTasks),
          words: en,
        );

        expect(lead.sent, [told(en.trackerToldRemoved(what, 1, 'Icons'))]);
      }
    });

    test('a removed release is told as a release', () async {
      final lead = FakeSessionInput();
      final book = await over(
        [
          itemJson(
            7,
            title: '1.4',
            isRelease: true,
            status: null,
            session: 'claude l1',
          ),
        ],
        fakeSessions(inputs: {'claude l1': lead}),
        after: [],
      );

      await book.change(
        project,
        const TrackerRemove(ref: TrackerNumber(7)),
        words: en,
      );

      expect(lead.sent, [told(en.trackerToldRemoved('release', 7, '1.4'))]);
      expect(lead.sent.single, contains('release 7 “1.4”: stop working on it'));
    });

    test('a release is told to the lead the epic had before', () async {
      final lead = FakeSessionInput();
      final book = await over(
        [
          itemJson(
            1,
            title: 'Icons',
            isEpic: true,
            status: null,
            session: 'claude l1',
          ),
        ],
        fakeSessions(inputs: {'claude l1': lead}),
        after: [itemJson(1, title: 'Icons', isEpic: true, status: null)],
      );

      await book.change(project, const TrackerLetGo(epic: 1), words: en);

      expect(lastChange(), {'kind': 'release', 'epic': 1});
      expect(lead.sent, [told(en.trackerToldRelease(1, 'Icons'))]);
    });

    group('the lead of a closed epic', () {
      // The owner's word of 2026-11-23: «да, выгружай ведущую при закрытии
      // эпика / но и сделай возможность закрыть сессию из меню эпика».
      Map<String, Object?> epic({bool closed = false}) => itemJson(
        1,
        title: 'Icons',
        isEpic: true,
        status: null,
        session: 'claude l1',
      )..['closed'] = closed ? '2026-11-23 12:00' : null;

      final finished = <String>[];
      setUp(finished.clear);

      Future<TrackerBook> closing(FakeSessionInput lead) => over(
        [epic(), itemJson(2, epic: 1, status: 'review', session: 'claude l1')],
        fakeSessions(inputs: {'claude l1': lead}, finished: finished),
        after: [
          epic(closed: true),
          itemJson(2, epic: 1, status: 'done'),
        ],
      );

      // The owner's word of 2026-11-27: «как сделать так, чтобы сессия
      // чистила за собой в конце?», then «делай завершение с уборкой», and
      // «да, делай сигнал от сессии, и удаляй после него».
      test('idle, is told to wrap up, and removed once it says it has and '
          'its turn is over; the helper leaves its note', () async {
        final lead = FakeSessionInput();
        final book = await closing(lead);

        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );

        expect(lastChange()['delivered'], isFalse);
        expect(lead.sent, [told(en.trackerToldEnd('closed', 1, 'Icons'))]);
        expect(book.wrappingUp(project, 1), isTrue);

        // At work on it, and says it has wrapped up before its turn is over.
        lead.atWork = true;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        lead.readyToEndAt = DateTime.now();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 0, reason: 'its turn goes on');

        lead.atWork = false;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 1);
        expect(finished, ['claude l1'], reason: 'out of the queues (task 480)');
        expect(lead.ended, 0, reason: 'removed, not unloaded');
        expect(lead.sent, hasLength(1));
        expect(book.wrappingUp(project, 1), isFalse);

        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 1);
      });

      // Task 233, requirement 6: «Закрытие эпика, кто бы его ни закрыл,
      // заканчивает работу лида: уборка, затем выход сессии». The lead
      // closes its epic itself on the owner's verdict (`set_task done`):
      // the window sees it in the list it reads at the snapshot, the epic
      // gone into the archive.
      group('closed by the lead itself', () {
        Future<(TrackerBook, FakeSessionInput)> closedByLead({
          required bool archived,
        }) async {
          final lead = FakeSessionInput();
          final book = await over([
            epic(),
            itemJson(2, epic: 1, status: 'review'),
          ], fakeSessions(inputs: {'claude l1': lead}));
          helper
            ..reply(
              'tracker_list',
              listJson(project, revision: 2, archive: archiveJson('v2')),
            )
            ..replyBy(
              'tracker_archive',
              (_) => {
                'version': 'v2',
                'rows': [
                  if (archived) rowJson(1, title: 'Icons', kind: 'epic'),
                  rowJson(2, epic: 1),
                ],
                'next': null,
              },
            );
          helper.publish(snapshotWith({project: 2}));
          await pumpEventQueue();
          return (book, lead);
        }

        test('is told to wrap up, and removed once it says it has and its '
            'turn is over', () async {
          final (book, lead) = await closedByLead(archived: true);

          expect(lead.sent, [
            told(en.trackerToldEnd('led', 1, 'Icons')),
          ], reason: 'the window tells it to wrap up');
          expect(lead.removed, 0);

          lead.readyToEndAt = DateTime.now();
          helper.publish(snapshotWith({project: 2}));
          await pumpEventQueue();
          expect(lead.removed, 1);
          expect(lead.ended, 0, reason: 'removed, not unloaded');
          expect(lead.sent, hasLength(1));
          expect(book.wrappingUp(project, 1), isFalse);
        });

        // The first review of task 233: the list the answer to another
        // change of the owner's brings is the first to show the epic gone.
        test(
          'seen first in the answer to another change, is told once',
          () async {
            final lead = FakeSessionInput();
            final book = await over([
              epic(),
              itemJson(2, epic: 1, status: 'review'),
              itemJson(4, title: 'Other'),
            ], fakeSessions(inputs: {'claude l1': lead}));
            final gone = listJson(
              project,
              revision: 2,
              items: [itemJson(4, title: 'Other')],
              archive: archiveJson('v2'),
            );
            helper
              ..reply('tracker_list', gone)
              ..reply('tracker_change', gone)
              ..replyBy(
                'tracker_archive',
                (_) => {
                  'version': 'v2',
                  'rows': [
                    rowJson(1, title: 'Icons', kind: 'epic'),
                    rowJson(2, epic: 1),
                  ],
                  'next': null,
                },
              );

            await book.change(
              project,
              const TrackerComment(ref: TrackerNumber(4), text: 'Later.'),
              words: en,
            );
            await pumpEventQueue();
            helper.publish(snapshotWith({project: 2}));
            await pumpEventQueue();

            expect(lead.sent, [told(en.trackerToldEnd('led', 1, 'Icons'))]);
          },
        );

        // The owner's close read back in a list before its own answer comes
        // is the owner's: told once, as the owner's close tells it.
        test('the owner closing it is not taken for its close', () async {
          final lead = FakeSessionInput();
          final book = await over([
            epic(),
            itemJson(2, epic: 1, status: 'review'),
          ], fakeSessions(inputs: {'claude l1': lead}));
          final gone = listJson(
            project,
            revision: 2,
            archive: archiveJson('v2'),
          );
          helper
            ..reply('tracker_list', gone)
            ..reply('tracker_change', {
              ...gone,
              'archived': [1, 2],
            })
            ..replyBy(
              'tracker_archive',
              (_) => {
                'version': 'v2',
                'rows': [
                  rowJson(1, title: 'Icons', kind: 'epic'),
                  rowJson(2, epic: 1),
                ],
                'next': null,
              },
            )
            ..hold('tracker_change');
          final closing = book.change(
            project,
            const TrackerSetStatus(number: 1, status: TrackerStatus.done),
            words: en,
          );
          await pumpEventQueue();
          helper.publish(snapshotWith({project: 2}));
          await pumpEventQueue();
          helper.letGo('tracker_change');
          await closing;
          await pumpEventQueue();

          expect(lead.sent, [told(en.trackerToldEnd('closed', 1, 'Icons'))]);
        });

        // Out of the list and not in the archive: taken away by other
        // means (deleted, deferred), not closed, and its lead goes on.
        test('an epic gone but not into the archive leaves it going', () async {
          final (_, lead) = await closedByLead(archived: false);

          lead.readyToEndAt = DateTime.now();
          helper.publish(snapshotWith({project: 2}));
          await pumpEventQueue();
          expect(lead.sent, isEmpty);
          expect(lead.removed, 0);
          expect(lead.ended, 0);
        });
      });

      // The tracker's probe of 2026-11-27: the snapshot `ready_to_end` went
      // out in still had the row of the turn before the window's words, a
      // turn over, and the lead was removed 0.6 s after its word, before it
      // had said a line.
      test('a row the helper has not heard the session in since its word '
          'is the turn before, and leaves it going', () async {
        final lead = FakeSessionInput();
        final book = await closing(lead);
        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );
        expect(lead.sent, hasLength(1));

        final word = DateTime.now();
        lead.readyToEndAt = word;
        lead.heardAt = word.subtract(const Duration(seconds: 4));
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 0, reason: 'the stop before the words');

        lead.heardAt = word.add(const Duration(seconds: 2));
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 1);
      });

      test('a turn over without its word leaves it going', () async {
        final lead = FakeSessionInput(
          // Said before it was told: of another ending, not this one.
          readyToEndAt: DateTime.now().subtract(const Duration(hours: 1)),
        );
        final book = await closing(lead);
        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );

        lead.atWork = true;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        lead.atWork = false;
        helper.publish(snapshotJson());
        await pumpEventQueue();

        expect(lead.removed, 0);
        expect(lead.ended, 0);
        expect(book.wrappingUp(project, 1), isTrue);
      });

      test('at work, is told once its turn is over', () async {
        final lead = FakeSessionInput(atWork: true);
        final book = await closing(lead);

        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.sent, isEmpty);
        expect(lead.ended, 0);

        lead.atWork = false;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.sent, [told(en.trackerToldEnd('closed', 1, 'Icons'))]);
        expect(lead.ended, 0);
        expect(lead.removed, 0);
      });

      test('words its console gave up on leave it going, and the window '
          'hears of it', () async {
        final missed = <String>[];
        final lead = FakeSessionInput();
        final book = await over(
          [
            epic(),
            itemJson(2, epic: 1, status: 'review', session: 'claude l1'),
          ],
          fakeSessions(inputs: {'claude l1': lead}, missed: missed),
          after: [
            epic(closed: true),
            itemJson(2, epic: 1, status: 'done'),
          ],
        );
        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );

        lead.dropAll();
        lead.atWork = true;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        lead.atWork = false;
        lead.readyToEndAt = DateTime.now();
        helper.publish(snapshotJson());
        await pumpEventQueue();

        expect(lead.ended, 0);
        expect(lead.removed, 0);
        expect(missed.single, contains('claude l1'));
      });

      test(
        'without words, is ended when its turn is over, as before',
        () async {
          final lead = FakeSessionInput(atWork: true);
          final book = await closing(lead);

          await book.change(
            project,
            const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          );
          helper.publish(snapshotJson());
          await pumpEventQueue();
          expect(lead.ended, 0);

          lead.atWork = false;
          helper.publish(snapshotJson());
          await pumpEventQueue();
          expect(lead.sent, isEmpty);
          expect(lead.ended, 1);
          expect(finished, ['claude l1']);
          expect(lead.removed, 0, reason: 'its conversation kept');
        },
      );

      test('at work, is kept when the owner opens the epic again', () async {
        final lead = FakeSessionInput(atWork: true);
        final book = await closing(lead);
        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );

        helper.reply('tracker_change', listJson(project, items: [epic()]));
        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.open),
          words: en,
        );
        lead.atWork = false;
        lead.readyToEndAt = DateTime.now();
        helper.publish(snapshotJson());
        await pumpEventQueue();

        expect(lead.ended, 0);
        expect(lead.removed, 0);
      });

      test('the window cannot end hears of the close as before', () async {
        final lead = FakeSessionInput(canEnd: false);
        final book = await closing(lead);

        await book.change(
          project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.done),
          words: en,
        );

        expect(lastChange()['delivered'], isNull);
        expect(lead.sent, [told(en.trackerToldEpicStatus('done', 1, 'Icons'))]);
        expect(lead.ended, 0);
      });

      // A close sends the epic into the archive: the list the helper
      // answers no longer has it, nor its holder.
      test(
        'closing an epic ends its lead even though it left the list',
        () async {
          final lead = FakeSessionInput();
          final book = await closing(lead);
          helper.reply(
            'tracker_change',
            listJson(project, revision: 2)..['archived'] = [1, 2],
          );

          await book.change(
            project,
            const TrackerSetStatus(number: 1, status: TrackerStatus.done),
            words: en,
          );

          expect(lastChange()['delivered'], isFalse);
          expect(lead.sent, [told(en.trackerToldEnd('closed', 1, 'Icons'))]);

          lead.readyToEndAt = DateTime.now();
          helper.publish(snapshotJson());
          await pumpEventQueue();
          expect(lead.removed, 1);
          expect(lead.ended, 0);
        },
      );

      test('End the session tells it to wrap up after its turn, then '
          'removes it once it says it has; the epic stays open', () async {
        final lead = FakeSessionInput(atWork: true);
        final book = await over([
          epic(),
          itemJson(3, isEpic: true, status: null),
        ], fakeSessions(inputs: {'claude l1': lead}));

        expect(book.canEnd(project, 1), isTrue);
        expect(book.canEnd(project, 3), isFalse, reason: 'no lead');
        expect(book.wrappingUp(project, 1), isFalse);
        book.endSession(project, 1, words: en);
        expect(book.wrappingUp(project, 1), isTrue);
        expect(lead.sent, isEmpty, reason: 'its turn goes on');

        lead.atWork = false;
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.sent, [told(en.trackerToldEnd('asked', 1, 'Icons'))]);

        lead.readyToEndAt = DateTime.now();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 1);
        expect(lead.ended, 0);
        expect(lead.sent, hasLength(1));
      });

      test('End the session ends the console of the epic\'s process, not '
          'another row of its conversation (task 179)', () async {
        final resumed = FakeSessionInput();
        final own = FakeSessionInput();
        Map<String, Object?> led() =>
            epic()..['session_process'] = {'pid': 7, 'start_time': 1};

        final away = await over([
          led(),
        ], fakeSessions(inputs: {'claude l1': resumed}, byProcessOnly: true));
        expect(
          away.canEnd(project, 1),
          isFalse,
          reason: 'its process has no row',
        );
        away.endSession(project, 1, words: en);
        expect(resumed.sent, isEmpty);

        final book = await over(
          [led()],
          fakeSessions(
            inputs: {'claude l1': resumed},
            byProcess: {('claude l1', 7): own},
            byProcessOnly: true,
          ),
        );
        expect(book.canEnd(project, 1), isTrue);
        book.endSession(project, 1, words: en);
        expect(own.sent, [told(en.trackerToldEnd('asked', 1, 'Icons'))]);
        expect(resumed.sent, isEmpty);
      });

      test('the lead of another process under the same id is no lead '
          'wrapping up: End the session asks it, and cuts no turn of it '
          '(the fifth review of task 179)', () async {
        final first = FakeSessionInput();
        final second = FakeSessionInput(atWork: true);
        Map<String, Object?> led(int pid) =>
            epic()..['session_process'] = {'pid': pid, 'start_time': 1};
        final book = await over(
          [led(7)],
          fakeSessions(
            byProcess: {('claude l1', 7): first, ('claude l1', 8): second},
            byProcessOnly: true,
          ),
        );
        book.endSession(project, 1, words: en);
        expect(first.sent, hasLength(1));

        helper.reply(
          'tracker_list',
          listJson(project, revision: 2, items: [led(8)]),
        );
        await book.watch(project);
        final wrapping = book.wrappingUp(project, 1);
        book.endSession(project, 1, words: en);

        expect(wrapping, isFalse);
        expect(second.ended, 0);
        expect(book.wrappingUp(project, 1), isTrue);
      });

      test('an epic naming no process: the lead asked is its row\'s, and '
          'another process taking the epic is no lead wrapping up (the sixth '
          'review of task 179)', () async {
        final first = FakeSessionInput();
        final second = FakeSessionInput(atWork: true);
        final book = await over(
          [epic()],
          fakeSessions(
            inputs: {'claude l1': first},
            byProcess: {('claude l1', 8): second},
            holderPids: {'claude l1': 7},
          ),
        );
        book.endSession(project, 1, words: en);
        expect(first.sent, hasLength(1));

        helper.reply(
          'tracker_list',
          listJson(
            project,
            revision: 2,
            items: [
              epic()..['session_process'] = {'pid': 8, 'start_time': 1},
            ],
          ),
        );
        await book.watch(project);
        final wrapping = book.wrappingUp(project, 1);
        book.endSession(project, 1, words: en);

        expect(wrapping, isFalse);
        expect(second.ended, 0);
      });

      test('an epic naming no process: its lead asked goes on with /clear '
          'and the conversation is opened again in another process, which is '
          'neither asked to wrap up nor ended (the seventh review of task '
          '179)', () async {
        final first = FakeSessionInput(atWork: true);
        final second = FakeSessionInput();
        final pids = {'claude l1': 7};
        final book = await over(
          [epic()],
          fakeSessions(
            inputs: {'claude l1': second},
            byProcess: {('claude l1', 7): first, ('claude l1', 8): second},
            holderPids: pids,
          ),
        );
        book.endSession(project, 1, words: en);
        expect(first.sent, isEmpty);

        pids['claude l1'] = 8;
        first.atWork = false;
        helper.reply(
          'tracker_list',
          listJson(project, revision: 2, items: [epic()]),
        );
        await book.watch(project);
        // A snapshot asks the leads again, P1's turn over.
        helper.publish(snapshotWith({project: 2}));
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final wrapping = book.wrappingUp(project, 1);
        book.endSession(project, 1, words: en);

        expect(first.sent, isEmpty);
        expect(wrapping, isFalse);
        expect(second.ended, 0);
        expect(first.ended, 0);
      });

      test('End the session pressed again while it wraps up ends it at '
          'once', () async {
        final lead = FakeSessionInput();
        final book = await over([
          epic(),
        ], fakeSessions(inputs: {'claude l1': lead}));

        book.endSession(project, 1, words: en);
        expect(lead.sent, [told(en.trackerToldEnd('asked', 1, 'Icons'))]);
        lead.atWork = true;
        book.endSession(project, 1, words: en);
        expect(lead.ended, 1, reason: 'a turn going cut off');
        expect(book.wrappingUp(project, 1), isFalse);

        lead.atWork = false;
        lead.readyToEndAt = DateTime.now();
        helper.publish(snapshotJson());
        await pumpEventQueue();
        expect(lead.removed, 0, reason: 'forgotten once ended');
        expect(lead.sent, hasLength(1));
      });

      test('End the session without words ends it at once', () async {
        final lead = FakeSessionInput(atWork: true);
        final finished = <String>[];
        final book = await over([
          epic(),
        ], fakeSessions(inputs: {'claude l1': lead}, finished: finished));

        book.endSession(project, 1);
        expect(lead.ended, 1);
        expect(finished, ['claude l1']);

        lead.canEnd = false;
        expect(book.canEnd(project, 1), isFalse);
        book.endSession(project, 1);
        expect(lead.ended, 1);
      });
    });

    test('a mode and a task added are told to the lead', () async {
      final lead = FakeSessionInput();
      final epic = itemJson(
        1,
        title: 'Icons',
        isEpic: true,
        status: null,
        session: 'codex l1',
      );
      final book = await over(
        [epic],
        fakeSessions(inputs: {'codex l1': lead}),
        after: [
          epic,
          itemJson(7, title: 'Tray', epic: 1),
        ],
      );

      await book.change(
        project,
        const TrackerAddTask(epic: 1, title: 'Tray'),
        words: en,
      );
      await book.change(
        project,
        const TrackerSetMode(number: 1, mode: TrackerMode.auto),
        words: en,
      );

      expect(lead.sent, [
        told(en.trackerToldAdded(7, 'Tray', 1)),
        told(en.trackerToldMode('epic', 1, 'Icons', 'auto')),
      ]);
    });

    test('a deferred task added is told to the lead as deferred: its to know '
        'of, not to take (task 76)', () async {
      final lead = FakeSessionInput();
      final epic = itemJson(
        1,
        title: 'Icons',
        isEpic: true,
        status: null,
        session: 'codex l1',
      );
      final book = await over(
        [epic],
        fakeSessions(inputs: {'codex l1': lead}),
        after: [
          epic,
          itemJson(7, title: 'Tray', epic: 1, status: 'deferred'),
        ],
      );

      await book.change(
        project,
        const TrackerAddTask(epic: 1, title: 'Tray', deferred: true),
        words: en,
      );

      expect(lead.sent, [told(en.trackerToldAddedDeferred(7, 'Tray', 1))]);
      expect(
        en.trackerToldAddedDeferred(7, 'Tray', 1),
        'The owner added deferred task 7 “Tray” to epic 1.',
      );
    });

    test('a task added to an epic with no live lead keeps its kind and its '
        'deferral as it goes not typed (task 76)', () async {
      final book = await over([
        itemJson(1, title: 'Icons', isEpic: true, status: null),
      ], fakeSessions());

      await book.change(
        project,
        const TrackerAddTask(
          epic: 1,
          title: 'Tray',
          tags: ['ui'],
          type: TrackerTypeKey.bug,
          deferred: true,
        ),
        words: en,
      );

      expect(lastChange(), {
        'kind': 'add_task',
        'epic': 1,
        'title': 'Tray',
        'tags': ['ui'],
        'type': 'bug',
        'deferred': true,
        'delivered': false,
      });
    });

    test('an epic set open is told to its lead as opened again, not taken '
        'back', () async {
      final lead = FakeSessionInput();
      final closed = itemJson(
        1,
        title: 'Icons',
        isEpic: true,
        status: null,
        session: 'claude l1',
      )..['closed'] = '2026-11-21 10:00';
      final book = await over(
        [closed],
        fakeSessions(inputs: {'claude l1': lead}),
        after: [
          itemJson(
            1,
            title: 'Icons',
            isEpic: true,
            status: null,
            session: 'claude l1',
          ),
        ],
      );

      await book.change(
        project,
        const TrackerSetStatus(number: 1, status: TrackerStatus.open),
        words: en,
      );

      expect(lastChange(), isNot(contains('delivered')));
      expect(lead.sent, [told(en.trackerToldEpicStatus('open', 1, 'Icons'))]);
      expect(
        lead.sent.single,
        'Saqlume: The owner opened again epic 1 “Icons”.',
      );
    });

    test("a task's mode is told as a task's", () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerSetMode(number: 2, mode: TrackerMode.auto),
        words: en,
      );

      expect(console.sent, [
        told(en.trackerToldMode('task', 2, 'Pay', 'auto')),
      ]);
      expect(console.sent.single, startsWith('Saqlume: The owner set task 2 '));
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        ru.trackerToldMode('task', 2, 'Pay', 'auto'),
        startsWith('Владелец перевёл задачу 2 '),
      );
    });

    test("a release's mode and comment are told as a release's", () async {
      final console = FakeSessionInput();
      final release = {
        ...itemJson(4, title: '0.6', status: null, session: 'claude a1'),
        'is_release': true,
      };
      final book = await over([
        release,
      ], fakeSessions(inputs: {'claude a1': console}));

      await book.change(
        project,
        const TrackerSetMode(number: 4, mode: TrackerMode.auto),
        words: en,
      );

      expect(console.sent, [
        told(en.trackerToldMode('release', 4, '0.6', 'auto')),
      ]);
      expect(
        console.sent.single,
        startsWith('Saqlume: The owner set release 4 '),
      );
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        ru.trackerToldMode('release', 4, '0.6', 'auto'),
        startsWith('Владелец перевёл выпуск 4 '),
      );
      expect(
        en.trackerToldComment('release', 4, '0.6'),
        'The owner wrote to you from the feed of release 4 “0.6”. Read it '
        'with describe_tracker, release 4, and answer in that feed with '
        'post_task.',
      );
    });

    test('a changed comment is told to the session that has it to answer, '
        'typed or left to the helper (task 447)', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));
      TrackerEditEntry edit({required bool sent}) => TrackerEditEntry(
        ref: const TrackerNumber(2),
        entry: 3,
        at: '2026-12-22 17:20',
        author: 'owner',
        text: 'On Thursday',
        sent: sent,
      );

      await book.change(project, edit(sent: false), words: en);
      expect(console.sent, isEmpty, reason: 'nobody waits to answer it');
      expect(lastChange(), isNot(contains('delivered')));
      await book.change(project, edit(sent: true), words: en);
      expect(console.sent, [
        told(en.trackerToldCommentChanged('task', 2, 'Pay')),
      ]);
      expect(lastChange(), isNot(contains('delivered')));
      // Not typed, the helper is told to leave its note.
      await book.change(project, edit(sent: true));
      expect(lastChange()['delivered'], isFalse);
    });

    test('a second change to a holder whose words are not typed yet goes as '
        'not typed: a console takes one text at a time', () async {
      final console = FakeSessionInput();
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}));

      final first = book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'One'),
        words: en,
      );
      final second = book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Two'),
        words: en,
      );
      await first;
      await second;

      final changes = [
        for (final request in helper.requests)
          if (request.type == 'tracker_change') request.payload['change'],
      ];
      expect(changes, [
        {'kind': 'comment', 'number': 2, 'text': 'One'},
        {'kind': 'comment', 'number': 2, 'text': 'Two', 'delivered': false},
      ]);
      expect(console.sent, [told(en.trackerToldComment('task', 2, 'Pay'))]);

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Three'),
        words: en,
      );
      expect(console.sent, hasLength(2), reason: 'the first one went');
    });

    test('a console now asking the owner is never typed into while it '
        'asks: the words wait for its answer (task 411)', () async {
      final console = FakeSessionInput();
      final missed = <String>[];
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}, missed: missed));

      final going = book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );
      console.askingOwner = true;
      await going;
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(lastChange(), isNot(contains('delivered')), reason: 'decided');
      expect(console.sent, isEmpty);
      expect(console.putIn, isEmpty);
      expect(missed, isEmpty);

      console.askingOwner = false;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(console.sent, hasLength(1));
      expect(missed, isEmpty);
    });

    test('words a console took and later gave up on are told to the '
        'window', () async {
      final console = FakeSessionInput();
      final missed = <String>[];
      final book = await over([
        itemJson(2, title: 'Pay', session: 'claude a1'),
      ], fakeSessions(inputs: {'claude a1': console}, missed: missed));

      await book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );
      expect(lastChange(), isNot(contains('delivered')));
      expect(missed, isEmpty);

      console.dropAll();
      expect(missed.single, contains('item 2'));
      expect(missed.single, contains('claude a1'));
    });

    test('a change sent as typed that has nothing to type is told to the '
        'window', () async {
      final lead = FakeSessionInput();
      final missed = <String>[];
      final epic = itemJson(
        1,
        title: 'Icons',
        isEpic: true,
        status: null,
        session: 'claude l1',
      );
      // The answer has no new number: the task cannot be named.
      final book = await over(
        [epic],
        fakeSessions(inputs: {'claude l1': lead}, missed: missed),
        after: [epic],
      );

      await book.change(
        project,
        const TrackerAddTask(epic: 1, title: 'Tray'),
        words: en,
      );

      expect(lastChange(), isNot(contains('delivered')));
      expect(lead.sent, isEmpty);
      expect(missed.single, contains('item 1'));
      expect(missed.single, contains('claude l1'));
    });

    test(
      'a console gone busy is waited for, then put into, then told of',
      () async {
        final missed = <String>[];
        final console = FakeSessionInput();
        final book = await over([
          itemJson(2, title: 'Pay', session: 'codex t1'),
        ], fakeSessions(inputs: {'codex t1': console}, missed: missed));
        final words = told(en.trackerToldComment('task', 2, 'Pay'));

        // Busy for a moment: typed once it takes words again.
        var going = book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        );
        console.ready = false;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        console.ready = true;
        await going;
        expect(console.sent, [words]);

        // Never again: put into its prompt, Enter left to the owner.
        going = book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        );
        console.ready = false;
        await going;
        expect(console.sent, hasLength(1));
        expect(console.putIn, [words]);
        expect(missed, isEmpty);

        // Nor put: the window is told.
        console.ready = true;
        going = book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
          words: en,
        );
        console
          ..ready = false
          ..puts = false;
        await going;
        expect(console.putIn, hasLength(1));
        expect(missed, hasLength(1));
      },
    );

    test(
      'a comment with pictures is told as any other: the session reads it',
      () async {
        final console = FakeSessionInput();
        final book = await over([
          itemJson(2, title: 'Pay', session: 'claude a1'),
        ], fakeSessions(inputs: {'claude a1': console}));

        await book.change(
          project,
          const TrackerComment(
            ref: TrackerNumber(2),
            text: 'Like this',
            images: ['/tmp/a.png'],
          ),
          words: en,
        );

        expect(console.sent, [told(en.trackerToldComment('task', 2, 'Pay'))]);
        expect(console.sent.single, isNot(contains('Like this')));
        expect(console.sent.single, contains('describe_tracker, task 2'));
      },
    );

    // Tasks 178 and 180: the helper holds the note of the owner's words the
    // window types, until the window says they went with Enter or did not
    // (tool/delivery_model, `held`).
    group('a word the helper holds', () {
      List<Object?> idsOf(String type) => [
        for (final request in helper.requests)
          if (request.type == type) ...[
            request.payload['project'],
            ...(request.payload['ids']! as List),
          ],
      ];

      /// The book over task 2 "Pay" held by `claude a1`, its console
      /// [console]; the helper answers a change with a held word.
      Future<TrackerBook> holding(
        FakeSessionInput console, {
        List<String>? missed,
      }) async {
        final items = [itemJson(2, title: 'Pay', session: 'claude a1')];
        final book = await over(
          items,
          fakeSessions(inputs: {'claude a1': console}, missed: missed),
        );
        helper.reply('tracker_change', {
          ...listJson(project, revision: 2, items: items),
          'word': {'id': '0-5', 'session': 'claude a1'},
        });
        return book;
      }

      Future<void> comment(TrackerBook book) => book.change(
        project,
        const TrackerComment(ref: TrackerNumber(2), text: 'Look'),
        words: en,
      );

      test('is said gone once the console sent it with Enter, not '
          'before', () async {
        final console = FakeSessionInput()..typing = true;
        final book = await holding(console);

        await comment(book);
        await pumpEventQueue();
        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), isEmpty);

        console.sendAll();
        await pumpEventQueue();
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
        expect(idsOf('tracker_events_missed'), isEmpty);
      });

      test('is said missed at once when the console drops it', () async {
        final console = FakeSessionInput()..typing = true;
        final missed = <String>[];
        final book = await holding(console, missed: missed);

        await comment(book);
        console.dropAll();
        await pumpEventQueue();

        expect(idsOf('tracker_events_missed'), [project, '0-5']);
        expect(idsOf('tracker_events_seen'), isEmpty);
        expect(missed.single, contains('item 2'));
      });

      // Task 411: a console asking the owner something keeps the words
      // waiting for its prompt, not a note that waits for the session's next
      // call.
      test('waits while the console starts asking the owner before it is '
          'typed, the helper asked to hold it, and is typed once it '
          'answered', () async {
        final console = FakeSessionInput();
        final book = await holding(console);

        final going = comment(book);
        console.askingOwner = true;
        await going;
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);
        expect(
          idsOf('tracker_events_wait'),
          containsAllInOrder([project, '0-5']),
        );

        console.askingOwner = false;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
        expect(idsOf('tracker_events_missed'), isEmpty);
      });

      test('a console with a question of its own where its prompt was at the '
          'press is the one typed into once the question goes: no note, the '
          'press let go of while it asks', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final book = await holding(console);
        var heard = 0;
        book.addListener(() => heard++);
        bool mine(String holder) => holder == 'claude a1';

        expect(book.waitsAtQuestion(mine), isFalse);
        await comment(book).timeout(const Duration(seconds: 1));
        expect(lastChange(), isNot(contains('delivered')));
        expect(lastTyping(), 'claude a1');
        expect(book.waitsAtQuestion(mine), isTrue);
        expect(book.waitsAtQuestion((holder) => false), isFalse);
        expect(heard, greaterThan(0));
        heard = 0;
        // Asking far longer than the typing patience.
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await until(() => idsOf('tracker_events_wait').length ~/ 2 > 2);
        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);
        expect(idsOf('tracker_events_wait').length ~/ 2, greaterThan(2));

        console
          ..asksInstead = false
          ..ready = true;
        await until(
          () =>
              idsOf('tracker_events_seen').isNotEmpty &&
              !book.waitsAtQuestion(mine),
        );

        expect(console.sent, [told(en.trackerToldComment('task', 2, 'Pay'))]);
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
        expect(idsOf('tracker_events_missed'), isEmpty);
        expect(book.waitsAtQuestion(mine), isFalse);
        expect(heard, greaterThan(0));
        // Gone, it is held no longer.
        final renewals = idsOf('tracker_events_wait').length;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(idsOf('tracker_events_wait').length, renewals);
      });

      test('the owner\'s answer to a question, pressed while the console asks '
          'its own, reaches the session once it answered', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final book = await holding(console);

        await book
            .answerQuestion(
              project,
              const TrackerAnswerQuestion(
                number: 2,
                offer: 16,
                option: 1,
                said: 'Fix it now',
              ),
              words: en,
            )
            .timeout(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(console.sent, isEmpty);

        console
          ..asksInstead = false
          ..ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(console.sent, hasLength(1));
        expect(console.sent.single, contains('Fix it now'));
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
        expect(idsOf('tracker_events_missed'), isEmpty);
      });

      test('a console gone while it asks is told to the window, and the '
          'helper leaves the note at once', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final inputs = {'claude a1': console};
        final missed = <String>[];
        final items = [itemJson(2, title: 'Pay', session: 'claude a1')];
        final book = await over(
          items,
          fakeSessions(inputs: inputs, missed: missed),
        );
        helper.reply('tracker_change', {
          ...listJson(project, revision: 2, items: items),
          'word': {'id': '0-5', 'session': 'claude a1'},
        });

        await comment(book);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        inputs.remove('claude a1');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), [project, '0-5']);
        expect(missed.single, contains('item 2'));
      });

      // Codex review of task 411, round 1, finding 2: two decisions of one
      // session pressed while its console asks were one typed, one a note
      // that waited for the session's next call.
      test('other words for a console whose question keeps the first wait '
          'behind it, and go after it, one text at a time', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final book = await holding(console);

        await comment(book);
        helper.reply('tracker_change', {
          ...listJson(
            project,
            revision: 3,
            items: [itemJson(2, title: 'Pay', session: 'claude a1')],
          ),
          'word': {'id': '0-6', 'session': 'claude a1'},
        });
        await book.change(
          project,
          const TrackerComment(ref: TrackerNumber(2), text: 'And this'),
          words: en,
        );
        expect(lastChange(), isNot(contains('delivered')));
        expect(lastTyping(), 'claude a1');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);

        console
          ..asksInstead = false
          ..ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(console.sent, hasLength(2));
        expect(idsOf('tracker_events_seen'), [project, '0-5', project, '0-6']);
        expect(idsOf('tracker_events_missed'), isEmpty);
      });

      // Codex review of task 411, round 1, finding 1: Claude Code compacts
      // once the owner chose it in its question as it resumes, and drops
      // what is typed meanwhile, while the window said it typed.
      test('waits after the question went while the session compacts, and '
          'is typed once it ended', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final book = await holding(console);

        await comment(book);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        // The row says the compaction began while the console still counts
        // as asking, a moment after its question (round 2, finding 1).
        console.compacting = true;
        console
          ..asksInstead = false
          ..ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);

        console.compacting = false;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
      });

      // Codex review of task 411, round 2, finding 2: a decision pressed
      // while the console asked, released after the owner chose to compact
      // in it, was typed into the compaction.
      test('waits while the session compacts though its console takes '
          'words, and is typed once it ended', () async {
        final console = FakeSessionInput()..compacting = true;
        final book = await holding(console);

        await comment(book).timeout(const Duration(seconds: 1));
        expect(lastChange(), isNot(contains('delivered')));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);

        console.compacting = false;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
      });

      // Codex review of task 411, round 1, finding 3: the Mac slept past
      // the helper's patience, which told the word as a note; typed after,
      // it was heard twice.
      test('a word the helper told as a note meanwhile is typed nowhere once '
          'the question goes', () async {
        final console = FakeSessionInput(ready: false)..asksInstead = true;
        final missed = <String>[];
        final book = await holding(console, missed: missed);

        await comment(book);
        helper.reply('tracker_events_wait', {
          'gone': ['0-5'],
        });
        console
          ..asksInstead = false
          ..ready = true;
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), isEmpty);
        expect(idsOf('tracker_events_seen'), isEmpty);
        expect(missed, isEmpty);
        expect(book.waitsAtQuestion((holder) => true), isFalse);
      });

      test("is said missed at once, nothing put, when the owner's words "
          'stand in the prompt by the time the helper answers', () async {
        final console = FakeSessionInput();
        final missed = <String>[];
        final book = await holding(console, missed: missed);

        final going = comment(book);
        console.drafting = true;
        await going;
        await pumpEventQueue();

        expect(console.sent, isEmpty);
        expect(console.putIn, isEmpty);
        expect(idsOf('tracker_events_missed'), [project, '0-5']);
        expect(missed.single, contains('item 2'));
      });

      test('is said gone at once by an input that types at once', () async {
        final console = FakeSessionInput();
        final book = await holding(console);

        await comment(book);
        await pumpEventQueue();

        expect(console.sent, hasLength(1));
        expect(idsOf('tracker_events_seen'), [project, '0-5']);
      });

      // Task 179: the holder's process `/clear`ed and another `/resume`d its
      // old conversation; both rows carry it for a while. The owner's words
      // and the events go into the console of the holder's process.
      test("the owner's words and the events go into the console of the "
          "holder's process, not of another row of its conversation", () async {
        final own = FakeSessionInput();
        final resumed = FakeSessionInput();
        final items = [
          itemJson(
            2,
            title: 'Pay',
            session: 'claude a1',
            sessionProcess: {'pid': 7, 'start_time': 1},
          ),
        ];
        final book = await over(
          items,
          fakeSessions(
            inputs: {'claude a1': resumed},
            byProcess: {('claude a1', 7): own},
          ),
        );
        helper.reply('tracker_change', {
          ...listJson(project, revision: 2, items: items),
          'events': [
            {
              'id': '2-1',
              'number': 2,
              'session': 'claude a1',
              'text': '[event 2-1] Saqlume: one.',
              'process': {'pid': 7, 'start_time': 1},
            },
          ],
        });
        await book.change(
          project,
          const TrackerReturnToStage(number: 2, stage: 'plan'),
        );
        await pumpEventQueue();
        helper.reply('tracker_change', {
          ...listJson(project, revision: 3, items: items),
          'word': {'id': '0-5', 'session': 'claude a1'},
        });
        await comment(book);
        await pumpEventQueue();

        expect(own.sent, hasLength(2));
        expect(own.sent.first, contains('[event 2-1]'));
        expect(own.sent.last, contains('wrote to you from the feed of task 2'));
        expect(resumed.sent, isEmpty);
        expect(resumed.putIn, isEmpty);
      });

      test('events for a console not taking words are said missed at '
          'once', () async {
        final console = FakeSessionInput(ready: false);
        final items = [itemJson(1, status: 'review', session: 'claude a1')];
        final book = await over(
          items,
          fakeSessions(inputs: {'claude a1': console}),
        );
        helper.reply('tracker_change', {
          ...listJson(project, revision: 2, items: items),
          'events': [
            {
              'id': '1-1',
              'number': 1,
              'session': 'claude a1',
              'text': '[event 1-1] Saqlume: one.',
            },
          ],
        });

        await book.change(
          project,
          const TrackerReturnToStage(number: 1, stage: 'plan'),
        );
        await pumpEventQueue();

        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), [project, '1-1']);
        expect(idsOf('tracker_events_seen'), isEmpty);
      });

      // Task 252: the note of another session's entry comes in the list the
      // window reads after it, not in an answer of a change of its own.
      test('a note of another session\'s entry in a list is printed once '
          'into the console of the session at work', () async {
        final console = FakeSessionInput();
        final items = [itemJson(2, title: 'Pay', session: 'claude a1')];
        await over(items, fakeSessions(inputs: {'claude a1': console}));
        final word = {
          'id': '0-9',
          'number': 0,
          'session': 'claude a1',
          'text': 'Saqlume: session b wrote in task 2 "Pay".',
        };
        helper.reply('tracker_list', {
          ...listJson(project, revision: 3, items: items),
          'words': [word],
        });
        helper.publish(snapshotWith({project: 3}));
        await pumpEventQueue();

        expect(console.sent, ['Saqlume: session b wrote in task 2 "Pay".']);
        expect(idsOf('tracker_events_seen'), [project, '0-9']);

        // A list read before the helper took the word carries it again:
        // it is not printed twice.
        helper.reply('tracker_list', {
          ...listJson(project, revision: 4, items: items),
          'words': [word],
        });
        helper.publish(snapshotWith({project: 4}));
        await pumpEventQueue();
        expect(console.sent, hasLength(1));
      });

      test('a note of another session\'s entry for a console not taking '
          'words is said missed', () async {
        final console = FakeSessionInput(ready: false);
        final items = [itemJson(2, title: 'Pay', session: 'claude a1')];
        await over(items, fakeSessions(inputs: {'claude a1': console}));
        helper.reply('tracker_list', {
          ...listJson(project, revision: 3, items: items),
          'words': [
            {
              'id': '0-9',
              'number': 0,
              'session': 'claude a1',
              'text': 'Saqlume: session b wrote in task 2 "Pay".',
            },
          ],
        });
        helper.publish(snapshotWith({project: 3}));
        await pumpEventQueue();

        expect(console.sent, isEmpty);
        expect(idsOf('tracker_events_missed'), [project, '0-9']);
      });
    });
  });

  test('a refusal reaches the caller with its code', () async {
    helper.refuse(
      'tracker_change',
      code: 'tracker_header_broken',
      message: 'The header of item 14 cannot be read.',
    );
    final (_, book) = await connected();

    await expectLater(
      book.change(
        project,
        const TrackerEdit(ref: TrackerNumber(14), title: 'x'),
      ),
      throwsA(
        isA<HelperProtocolException>().having(
          (error) => error.code,
          'code',
          'tracker_header_broken',
        ),
      ),
    );
  });

  test('a refused list is a problem, not a throw', () async {
    helper.refuse(
      'tracker_list',
      code: 'invalid_request',
      message: 'The path is not inside a git project.',
    );
    final (_, book) = await connected();

    await book.watch(project);

    expect(book.list(project), isNull);
    expect(
      book.problem(project),
      _saying('The path is not inside a git project.'),
    );
  });

  test('a task is read with its feed and files', () async {
    helper.reply('tracker_task', {
      'item': itemJson(14, title: 'Fix it'),
      'folder': '$project/.tracker/14-fix-it',
      'body': 'It breaks.',
      'entries': [
        {'at': '2026-11-19 10:05', 'author': 'owner', 'text': 'Still.'},
      ],
      'files': ['img-1.png'],
    });
    final (_, book) = await connected();

    final task = await book.task(project, TrackerNumber(14));

    expect(task.item.title, 'Fix it');
    expect(task.body, 'It breaks.');
    expect(task.entries.single.author, 'owner');
    expect(task.files, ['img-1.png']);
    expect(helper.requests.lastWhere((r) => r.type == 'tracker_task').payload, {
      'project': project,
      'number': 14,
    });
  });

  group('the archive', () {
    List<Map<String, Object?>> archiveAsked() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_archive') request.payload,
    ];

    /// The index at [version] as [pages], answered by the cursor a request
    /// gives: the next page's is its place in [pages].
    void pagesOf(String version, List<List<Map<String, Object?>>> pages) =>
        helper.replyBy('tracker_archive', (payload) {
          final at = int.parse(payload['cursor'] as String? ?? '0');
          return {
            'version': version,
            'rows': pages[at],
            'next': at + 1 < pages.length ? '${at + 1}' : null,
          };
        });

    List<int> numbers(TrackerArchiveRows rows) => [
      for (final row in rows.rows) row.number,
    ];

    // The first review of task 182, finding 4: the helper answers a
    // snapshot by number, with the row it has now; a task reopened and
    // closed again since the rows were read gave the older row the newer
    // close's folder.
    test("a snapshot's folder is the row's whose commit the helper "
        'answered; another close reads the list again', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(118)],
      ]);
      final newer = {...rowJson(118), 'commit': 'feed118'};
      helper.replyBy(
        'tracker_archived_task',
        (_) => {
          'archived': true,
          'row': newer,
          'item': itemJson(118),
          'folder': '/cache/118-feed118',
          'body': '',
          'entries': <Object?>[],
        },
      );
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final older = book.archived(project, 118)!;
      expect(older.commit, 'c0ffee118');
      int lists() =>
          helper.requests.where((r) => r.type == 'tracker_list').length;
      final listed = lists();
      helper.reply(
        'tracker_list',
        listJson(project, revision: 2, archive: archiveJson('v2')),
      );
      pagesOf('v2', [
        [newer],
      ]);

      expect(book.archivedFolder(project, older), isNull);
      await pumpEventQueue();

      expect(
        book.archivedFolder(project, older),
        isNull,
        reason: 'the folder of another close',
      );
      expect(lists(), greaterThan(listed));
      final now = book.archived(project, 118)!;
      expect(now.commit, 'feed118');
      expect(book.archivedFolder(project, now), '/cache/118-feed118');
    });

    // The third review of task 182, finding 5: the answer for another close
    // read the list again, but not the archive's pages it named, and the
    // wait ended while the book still had the older row: a Command-click
    // went on to the session's file of the name.
    test('the answer for another close is awaited until the archive has '
        'its row', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(118)],
      ]);
      final newer = {...rowJson(118), 'commit': 'feed118'};
      helper.replyBy(
        'tracker_archived_task',
        (_) => {
          'archived': true,
          'row': newer,
          'item': itemJson(118),
          'folder': '/cache/118-feed118',
          'body': '',
          'entries': <Object?>[],
        },
      );
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final older = book.archived(project, 118)!;
      helper
        ..reply(
          'tracker_list',
          listJson(project, revision: 2, archive: archiveJson('v2')),
        )
        ..hold('tracker_archive');
      pagesOf('v2', [
        [newer],
      ]);

      expect(book.archivedFolder(project, older), isNull);
      final asked = book.archivedFolderAsked(project, older)!;
      var answered = false;
      unawaited(asked.then((_) => answered = true));
      await pumpEventQueue();
      expect(book.archived(project, 118)!.commit, 'c0ffee118');
      expect(answered, isFalse, reason: "the archive's page is out");

      helper.letGo('tracker_archive');
      await pumpEventQueue();
      expect(answered, isTrue);
      final now = book.archived(project, 118)!;
      expect(now.commit, 'feed118');
      expect(book.archivedFolder(project, now), '/cache/118-feed118');
    });

    test('the answer for another close is awaited no longer than a failed '
        'page', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(118)],
      ]);
      helper.replyBy(
        'tracker_archived_task',
        (_) => {
          'archived': true,
          'row': {...rowJson(118), 'commit': 'feed118'},
          'item': itemJson(118),
          'folder': '/cache/118-feed118',
          'body': '',
          'entries': <Object?>[],
        },
      );
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final older = book.archived(project, 118)!;
      helper
        ..reply(
          'tracker_list',
          listJson(project, revision: 2, archive: archiveJson('v2')),
        )
        ..refuse(
          'tracker_archive',
          code: 'tracker_unavailable',
          message: 'The tracker is not there.',
        );

      expect(book.archivedFolder(project, older), isNull);
      await book.archivedFolderAsked(project, older);
      expect(book.archiveProblem(project), isNotNull);
      expect(book.archivedFolderAsked(project, older), isNull);
    });

    // The second review of task 182, finding 1: a Command-click waits for
    // the snapshot asked for, which the first one did not, and opened
    // another file of the name.
    test('a snapshot asked for is awaited until the helper answered, its '
        'folder told by then', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(118)],
      ]);
      helper
        ..reply('tracker_archived_task', {
          'archived': true,
          'row': rowJson(118),
          'item': itemJson(118),
          'folder': '/cache/118-c0ffee118',
          'body': '',
          'entries': <Object?>[],
        })
        ..hold('tracker_archived_task');
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final row = book.archived(project, 118)!;
      expect(book.archivedFolderAsked(project, row), isNull, reason: 'unasked');

      expect(book.archivedFolder(project, row), isNull);
      final asked = book.archivedFolderAsked(project, row);
      expect(asked, isNotNull);
      var answered = false;
      unawaited(asked!.then((_) => answered = true));
      await pumpEventQueue();
      expect(answered, isFalse, reason: 'the helper holds its answer');

      helper.letGo('tracker_archived_task');
      await pumpEventQueue();
      expect(answered, isTrue);
      expect(book.archivedFolder(project, row), '/cache/118-c0ffee118');
      expect(book.archivedFolderAsked(project, row), isNull);
    });

    test('a refused snapshot is awaited no longer', () async {
      helper
        ..reply('tracker_list', listJson(project, archive: archiveJson('v1')))
        ..refuse(
          'tracker_archived_task',
          code: 'tracker_no_item',
          message: 'No such item.',
        );
      pagesOf('v1', [
        [rowJson(118)],
      ]);
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final row = book.archived(project, 118)!;

      expect(book.archivedFolder(project, row), isNull);
      final asked = book.archivedFolderAsked(project, row)!;
      await asked;
      expect(book.archivedFolder(project, row), isNull);
      expect(book.archivedFolderAsked(project, row), isNull);
    });

    test('archive rows are read in pages after the version changes', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(12, epic: 8), rowJson(11, status: 'dropped')],
        [rowJson(8, kind: 'epic', status: 'closed', title: 'Pay')],
      ]);
      final (_, book) = await connected();

      await book.watch(project);
      await pumpEventQueue();

      final first = book.archive(project)!;
      expect(first.version, 'v1');
      expect(first.complete, isTrue);
      expect(numbers(first), [12, 11, 8]);
      expect(archiveAsked(), [
        {'project': project, 'version': 'v1'},
        // The version goes with the cursor: the helper tells a stale
        // page only by it.
        {'project': project, 'version': 'v1', 'cursor': '1'},
      ]);
      final task = first.rows.first;
      expect(task.isEpic, isFalse);
      expect(task.status, TrackerStatus.done);
      expect(task.epic, 8);
      expect(task.title, 'Old');
      expect(task.path, '12-old');
      expect(task.created, '2026-11-19T12:08:53+05:00');
      expect(task.closed, '2026-11-30T14:02:11+05:00');
      expect(task.commit, 'c0ffee12');
      expect(first.rows[1].status, TrackerStatus.dropped);
      final epic = first.rows.last;
      expect(epic.isEpic, isTrue);
      expect(epic.status, isNull);

      // The same version again reads nothing.
      helper.reply(
        'tracker_list',
        listJson(project, revision: 2, archive: archiveJson('v1')),
      );
      helper.publish(snapshotWith({project: 2}));
      await pumpEventQueue();
      expect(archiveAsked(), hasLength(2));

      // A new version: the rows read before stay while the new are read.
      helper
        ..reply(
          'tracker_list',
          listJson(project, revision: 3, archive: archiveJson('v2')),
        )
        ..hold('tracker_archive');
      pagesOf('v2', [
        [rowJson(13)],
        [rowJson(12, epic: 8)],
      ]);
      helper.publish(snapshotWith({project: 3}));
      await pumpEventQueue();
      expect(book.archive(project)!.version, 'v1');
      expect(numbers(book.archive(project)!), [12, 11, 8]);

      helper
        ..letGo('tracker_archive')
        ..hold('tracker_archive');
      await pumpEventQueue();
      final reading = book.archive(project)!;
      expect(reading.version, 'v2');
      expect(reading.complete, isFalse);
      expect(numbers(reading), [13, 12, 11, 8]);

      helper.letGo('tracker_archive');
      await pumpEventQueue();
      final read = book.archive(project)!;
      expect(read.complete, isTrue);
      expect(numbers(read), [13, 12]);
      expect(archiveAsked().skip(2), [
        {'project': project, 'version': 'v2'},
        {'project': project, 'version': 'v2', 'cursor': '1'},
      ]);
    });

    test('a stale page restarts the reading', () async {
      helper
        ..reply('tracker_list', listJson(project, archive: archiveJson('v1')))
        ..replyBy('tracker_archive', (payload) {
          if (payload['version'] == 'v2') {
            return {
              'version': 'v2',
              'rows': [rowJson(2), rowJson(1)],
              'next': null,
            };
          }
          if (payload['cursor'] == null) {
            return {
              'version': 'v1',
              'rows': [rowJson(1)],
              'next': '1',
            };
          }
          return {
            'version': 'v2',
            'rows': <Object?>[],
            'next': null,
            'stale': true,
          };
        });
      final (_, book) = await connected();

      await book.watch(project);
      await pumpEventQueue();

      expect(archiveAsked(), [
        {'project': project, 'version': 'v1'},
        {'project': project, 'version': 'v1', 'cursor': '1'},
        {'project': project, 'version': 'v2'},
      ]);
      final read = book.archive(project)!;
      expect(read.version, 'v2');
      expect(read.complete, isTrue);
      expect(numbers(read), [2, 1]);
    });

    // A stale page with no version: the helper has no index now. The
    // version the list named is forgotten with the rows, and the next list
    // naming it, the index put back as it was, reads it from the first page.
    test('a stale page with no version reads the same version again with '
        'the next list', () async {
      helper
        ..reply('tracker_list', listJson(project, archive: archiveJson('v1')))
        ..reply('tracker_archive', {
          'version': null,
          'stale': true,
          'rows': <Object?>[],
          'next': null,
        });
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      expect(archiveAsked(), hasLength(1));
      expect(book.archive(project), isNull);

      pagesOf('v1', [
        [rowJson(12)],
      ]);
      helper.reply(
        'tracker_list',
        listJson(project, revision: 2, archive: archiveJson('v1')),
      );
      helper.publish(snapshotWith({project: 2}));
      await pumpEventQueue();

      expect(book.list(project)?.revision, 2);
      expect(archiveAsked().skip(1), [
        {'project': project, 'version': 'v1'},
      ]);
      expect(numbers(book.archive(project)!), [12]);
      expect(book.archived(project, 12)?.number, 12);
    });

    test('a refused page keeps the rows, says why, and the next list reads '
        'again', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(11)],
      ]);
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      expect(book.archive(project)!.complete, isTrue);

      helper
        ..reply(
          'tracker_list',
          listJson(project, revision: 2, archive: archiveJson('v2')),
        )
        ..hold('tracker_archive');
      pagesOf('v2', [
        [rowJson(13)],
        [rowJson(12)],
      ]);
      helper.publish(snapshotWith({project: 2}));
      await pumpEventQueue();
      helper
        ..letGo('tracker_archive')
        ..refuse(
          'tracker_archive',
          code: 'tracker_archive_broken',
          message: 'The archive index cannot be read.',
        );
      await pumpEventQueue();

      final kept = book.archive(project)!;
      expect(kept.version, 'v2');
      expect(kept.complete, isFalse);
      expect(numbers(kept), [13, 11]);
      expect(
        book.archiveProblem(project),
        _saying('The archive index cannot be read.'),
      );

      helper
        ..stopRefusing('tracker_archive')
        ..reply(
          'tracker_list',
          listJson(project, revision: 3, archive: archiveJson('v2')),
        );
      helper.publish(snapshotWith({project: 3}));
      await pumpEventQueue();

      final read = book.archive(project)!;
      expect(read.complete, isTrue);
      expect(numbers(read), [13, 12]);
      expect(book.archiveProblem(project), isNull);
    });

    // A row this window cannot read fails the reading as a refused page
    // does: it is said, and it does not stand as read forever.
    test('a malformed row fails the reading', () async {
      helper.reply(
        'tracker_list',
        listJson(project, archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [
          {...rowJson(12), 'number': '12'},
        ],
      ]);
      final (_, book) = await connected();

      await book.watch(project);
      await pumpEventQueue();

      expect(book.archiveReading(project), isFalse);
      expect(book.archiveProblem(project), isNotNull);

      pagesOf('v1', [
        [rowJson(12)],
      ]);
      helper.reply(
        'tracker_list',
        listJson(project, revision: 2, archive: archiveJson('v1')),
      );
      helper.publish(snapshotWith({project: 2}));
      await pumpEventQueue();
      expect(numbers(book.archive(project)!), [12]);
      expect(book.archiveProblem(project), isNull);
    });

    test('titleOf finds archived numbers', () async {
      helper.reply(
        'tracker_list',
        listJson(
          project,
          items: [itemJson(5, title: 'Live')],
          archive: archiveJson('v1'),
        ),
      );
      pagesOf('v1', [
        [rowJson(12, title: 'Gone')],
      ]);
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();

      expect(book.titleOf(project, TrackerNumber(5)), 'Live');
      expect(book.titleOf(project, TrackerNumber(12)), 'Gone');
      expect(book.titleOf(project, TrackerNumber(99)), isNull);
      expect(book.archived(project, 12)!.title, 'Gone');
      expect(book.archived(project, 5), isNull);
    });

    // A page of linked numbers is made anew when a number comes or goes,
    // not when a title changes: the title is not shown (codex's review of
    // task 159, finding 3).
    test('the numbers known change with a number, not with a title', () async {
      TrackerList list(List<Map<String, Object?>> items) =>
          TrackerList.fromJson(listJson(project, items: items));
      helper.reply(
        'tracker_list',
        listJson(project, items: [itemJson(5)], archive: archiveJson('v1')),
      );
      pagesOf('v1', [
        [rowJson(12, title: 'Gone')],
      ]);
      final (_, book) = await connected();
      await book.watch(project);
      await pumpEventQueue();
      final archive = book.archive(project);

      final known = TrackerKnownNumbers(list([itemJson(5)]), archive);
      expect(known.numbers, [5, 12]);
      expect(
        TrackerKnownNumbers(list([itemJson(5, title: 'Renamed')]), archive),
        known,
      );
      expect(
        TrackerKnownNumbers(
          list([itemJson(5, title: 'Renamed')]),
          archive,
        ).hashCode,
        known.hashCode,
      );
      expect(
        TrackerKnownNumbers(list([itemJson(5), itemJson(6)]), archive),
        isNot(known),
      );
      // Before the archive is read: its numbers are not known yet.
      expect(TrackerKnownNumbers(list([itemJson(5)]), null), isNot(known));
    });

    test('an archived item is read with its row, a lost one with the row '
        'alone', () async {
      helper.reply('tracker_archived_task', {
        'item': itemJson(8, title: 'Pay', isEpic: true, status: null),
        'folder': '/cache/8-c0ffee8/8-pay',
        'body': 'Cards.',
        'entries': <Object?>[],
        'files': <Object?>[],
        'archived': true,
        'row': rowJson(8, kind: 'epic', status: 'closed', title: 'Pay'),
        'tasks': [rowJson(12, epic: 8)],
      });
      final (_, book) = await connected();

      final epic = await book.archivedTask(project, TrackerNumber(8));

      expect(
        helper.requests
            .lastWhere((r) => r.type == 'tracker_archived_task')
            .payload,
        {'project': project, 'number': 8},
      );
      expect(epic.archived, isTrue);
      expect(epic.lost, isFalse);
      expect(epic.row!.commit, 'c0ffee8');
      expect(epic.folder, '/cache/8-c0ffee8/8-pay');
      expect(epic.tasks.single.number, 12);

      helper.reply('tracker_archived_task', {
        'archived': true,
        'row': rowJson(12, title: 'Gone', epic: 8),
        'lost': true,
      });
      final lost = await book.archivedTask(project, TrackerNumber(12));
      expect(lost.lost, isTrue);
      expect(lost.item.number, 12);
      expect(lost.item.title, 'Gone');
      expect(lost.item.status, TrackerStatus.done);
      expect(lost.item.epic, 8);
      expect(lost.entries, isEmpty);
    });
  });

  group('the filter (task 82)', () {
    test(
      'pressing a tag ticks only it and pressing it again clears it',
      () async {
        final (_, book) = await connected();
        var told = 0;
        book.addListener(() => told++);
        int changes(void Function() change) {
          final before = told;
          change();
          return told - before;
        }

        expect(book.tags(project), isEmpty);
        expect(changes(() => book.pressTag(project, 'ui')), 1);
        expect(book.tags(project), {'ui'});
        expect(changes(() => book.setTags(project, {'ui', 'db'})), 1);
        expect(changes(() => book.pressTag(project, 'db')), 1);
        expect(book.tags(project), {'db'}, reason: 'only the pressed one');
        expect(changes(() => book.pressTag(project, 'DB')), 1);
        expect(book.tags(project), isEmpty, reason: 'the only one, any case');
        expect(changes(() => book.setTags(project, const {})), 0);
      },
    );

    test('tags and search live per project till the window quits', () async {
      final (_, book) = await connected();
      const other = '/Users/owner/dev/web';
      expect(book.search(project), '');
      book.setTags(project, {'ui'});
      book.setSearch(project, 'login');
      expect(book.tags(other), isEmpty);
      expect(book.search(other), '');
      book.setSearch(other, '#12');
      expect(book.search(project), 'login');
      expect(book.search(other), '#12');
      var told = 0;
      book.addListener(() => told++);
      book.setSearch(project, 'login');
      expect(told, 0, reason: 'the same words');
      book.setSearch(project, '');
      expect(told, 1);
      expect(book.search(project), '');
      final (_, again) = await connected();
      expect(again.tags(project), isEmpty, reason: 'not kept past the run');
      expect(again.search(other), '');
    });
  });

  test('epicCount counts archived done and skips dropped', () {
    final list = TrackerList.fromJson(
      listJson(
        project,
        git: 'ok',
        items: [
          itemJson(8, isEpic: true, status: null),
          itemJson(9, epic: 8),
          itemJson(10, epic: 8, status: 'review'),
          itemJson(11, epic: 8, status: 'dropped'),
          itemJson(12, status: 'done'),
        ],
        archive: archiveJson(
          'v1',
          writable: false,
          epics: {8: (done: 2, dropped: 1)},
        ),
      ),
    );

    expect(list.epicCount(8), (done: 2, total: 4));
    expect(list.archivedCounts, {8: (done: 2, dropped: 1)});
    expect(list.archiveVersion, 'v1');
    expect(list.archiveWritable, isFalse);
    expect(list.git, TrackerGitState.ok);
    expect(
      TrackerList.fromJson(listJson(project, git: 'in_project_git')).git,
      TrackerGitState.inProjectGit,
    );
    expect(
      TrackerList.fromJson(listJson(project, git: 'missing')).git,
      TrackerGitState.missing,
    );
  });

  test('epicCount of only dropped is zero', () {
    final list = TrackerList.fromJson(
      listJson(
        project,
        items: [
          itemJson(8, isEpic: true, status: null),
          itemJson(9, epic: 8, status: 'dropped'),
        ],
        archive: archiveJson('v1', epics: {8: (done: 0, dropped: 3)}),
      ),
    );

    expect(list.epicCount(8), (done: 0, total: 0));
    expect(list.epicCount(5), (done: 0, total: 0));
  });

  test('add answers the made number', () async {
    helper.reply(
      'tracker_change',
      listJson(project, revision: 4)..['made'] = 15,
    );
    final (_, book) = await connected();

    final made = await book.add(
      project,
      const TrackerAddEpic(title: 'Payments', body: 'Cards and refunds.'),
    );

    expect(made, 15);
    expect(book.list(project)!.revision, 4);
    expect(
      helper.requests.lastWhere((r) => r.type == 'tracker_change').payload,
      {
        'project': project,
        'change': {
          'kind': 'add_epic',
          'title': 'Payments',
          'body': 'Cards and refunds.',
        },
      },
    );
  });

  test('hasFolder sees the main copy for a worktree folder', () async {
    final root = Directory.systemTemp.createTempSync('tracker-book-');
    addTearDown(() => root.deleteSync(recursive: true));
    final main = '${root.path}/app';
    Directory('$main/.git/worktrees/x').createSync(recursive: true);
    File('$main/.git/worktrees/x/commondir').writeAsStringSync('../..\n');
    final worktree = '$main/.claude/worktrees/x';
    Directory(worktree).createSync(recursive: true);
    File('$worktree/.git')
        .writeAsStringSync('gitdir: $main/.git/worktrees/x\n');
    final (_, book) = await connected();

    expect(book.hasFolder(worktree), isFalse);
    Directory('$main/.tracker').createSync();
    final (_, fresh) = await connected();
    expect(fresh.hasFolder(worktree), isTrue);
    expect(fresh.hasFolder(main), isTrue);
  });

  test('every change encodes to its fixture line', () {
    final lines = File('protocol/fixtures/requests/tracker_change.jsonl')
        .readAsLinesSync()
        .where((line) => line.trim().isNotEmpty)
        .map((line) => jsonDecode(line) as Map<String, Object?>);
    final fixtures = [
      for (final line in lines) (line['payload']! as Map)['change'],
    ];

    const changes = <TrackerChange>[
      TrackerCreate(),
      TrackerAddTask(
        epic: 3,
        title: 'Fix the login form',
        body: 'It forgets the email.',
        after: 12,
      ),
      TrackerAddEpic(title: 'Payments', body: 'Cards and refunds.', after: 3),
      TrackerAddTask(
        title: 'Fix the login form',
        slug: 'login-form',
        tags: ['auth', 'ios'],
      ),
      TrackerAddEpic(title: 'Payments', slug: 'cards'),
      TrackerEdit(
        ref: TrackerNumber(14),
        title: 'Fix the login form on iOS',
        body: 'It forgets the email on iOS.',
      ),
      TrackerSetStatus(number: 14, status: TrackerStatus.review),
      TrackerComment(
        ref: TrackerNumber(14),
        text: 'Still there after the update.',
        images: ['/private/var/folders/xy/T/saqlume-paste-1.png'],
        files: ['/Users/owner/Desktop/notes.md'],
      ),
      TrackerPlace(number: 14, after: 2),
      TrackerRenameFolder(number: 14, slug: 'login-form'),
      TrackerImportTodo(
        epics: [
          TrackerImportEpic(
            title: 'Payments',
            tasks: [
              TrackerImportTask(
                title: 'Refunds',
                body: "From the bank's side.",
              ),
              TrackerImportTask(title: 'Receipts'),
            ],
          ),
        ],
        tasks: [TrackerImportTask(title: 'Update the README')],
      ),
      TrackerDeleteEntry(
        ref: TrackerNumber(14),
        entry: 2,
        at: '2026-11-20 12:30',
        author: 'owner',
      ),
      TrackerDeleteFile(ref: TrackerNumber(14), name: 'plan.md'),
      TrackerComment(
        ref: TrackerNumber(14),
        text: 'Yes, that one.',
        reply: TrackerEntryName(
          entry: 1,
          at: '2026-11-20 12:30',
          author: 'session app',
        ),
      ),
      TrackerEditEntry(
        ref: TrackerNumber(14),
        entry: 2,
        at: '2026-11-20 12:30',
        author: 'owner',
        text: 'Fixed the typo.',
        keep: ['img-1.png'],
        images: ['/Users/owner/Desktop/shot.png'],
        files: ['/Users/owner/Desktop/log.txt'],
      ),
      TrackerRemove(ref: TrackerNumber(14)),
      TrackerRemove(ref: TrackerNumber(3), withTasks: true),
      TrackerSetTags(number: 14, tags: ['ui', 'login']),
      // The owner's fields of a task, each over the value the tab saw
      // (task 425): a list of keys for `choices`, null taking one away.
      TrackerSetFields(
        number: 14,
        fields: {'day': '2026-12-24'},
        expected: {'day': '2026-12-23'},
      ),
      TrackerSetFields(
        number: 14,
        fields: {
          'channels': ['ru', 'en'],
          'day': null,
        },
        expected: {
          'channels': ['ru'],
          'day': '2026-12-24',
        },
      ),
      TrackerSetType(number: 14, type: TrackerTypeKey.bug),
      TrackerSetStatus(number: 14, status: TrackerStatus.deferred),
      TrackerAddTask(
        epic: 3,
        title: 'Tidy the parser',
        tags: ['parser'],
        type: TrackerTypeKey.debt,
        deferred: true,
      ),
      TrackerReopen(ref: TrackerNumber(12)),
      TrackerForget(ref: TrackerNumber(8), withTasks: true),
      TrackerSetMode(number: 3, mode: TrackerMode.auto, delivered: false),
      TrackerLetGo(epic: 3),
      TrackerReleaseHolder(holder: 'claude 4b1f9a2c-0000'),
      TrackerComment(
        ref: TrackerNumber(3),
        text: 'Start with the refunds.',
        delivered: false,
      ),
      TrackerAcceptStage(number: 14, stage: 'design', since: 3),
      TrackerReturnToStage(
        number: 14,
        stage: 'requirements',
        text: 'Ask the owner first.',
      ),
      TrackerSetStatus(number: 3, status: TrackerStatus.done, seen: [14, 15]),
      TrackerNewRelease(title: 'Hotfix 0.5.1'),
      TrackerMoveToRelease(number: 14, release: 5),
      TrackerMoveToRelease(number: 14, release: 'next'),
      TrackerMoveToRelease(number: 14, release: null),
      // Beside its releases, and out of one of them (task 420).
      TrackerMoveToRelease(number: 14, release: 7, add: true),
      TrackerMoveToRelease(number: 14, release: 'next', from: 5),
      TrackerMoveToRelease(number: 14, release: null, from: 5),
      TrackerSetFoundIn(number: 14, release: 5),
      TrackerSetFoundIn(number: 14, release: null),
      TrackerAcceptStage(
        number: 5,
        stage: 'acceptance',
        since: 2,
        composition: [12, 15],
      ),
      TrackerRetitleRelease(number: 5, title: '0.6.0'),
      TrackerSetWaits(number: 11, waits: [10]),
      TrackerLookedAt(number: 11),
      TrackerDecideOffer(
        number: 167,
        offer: 1,
        decision: TrackerOfferDecision.task,
      ),
      TrackerDecideOffer(
        number: 167,
        offer: 2,
        decision: TrackerOfferDecision.fix,
      ),
      TrackerDecideOffer(
        number: 167,
        offer: 3,
        decision: TrackerOfferDecision.drop,
      ),
      // A session's edit of a periodic task decided (task 334).
      TrackerDecideEdit(
        ref: TrackerRoutineKey('mail'),
        edit: 2,
        decision: TrackerEditDecision.accept,
        base: '9f2c41d07ab3e5c6',
      ),
      TrackerDecideEdit(
        ref: TrackerRoutineKey('mail'),
        edit: 3,
        decision: TrackerEditDecision.accept,
        base: '9f2c41d07ab3e5c6',
        scriptPrint: '5d0e8a1fc3b7',
      ),
      TrackerDecideEdit(
        ref: TrackerRoutineKey('mail'),
        edit: 4,
        decision: TrackerEditDecision.reject,
        base: '9f2c41d07ab3e5c6',
      ),
      // A routine's own changes by its key (task 426).
      TrackerComment(
        ref: TrackerRoutineKey('mail'),
        text: 'Twice a day is enough.',
      ),
      TrackerEdit(
        ref: TrackerRoutineKey('mail'),
        title: 'Mail',
        body: 'Check the mail.',
      ),
      TrackerDeleteEntry(
        ref: TrackerRoutineKey('mail'),
        entry: 2,
        at: '2026-11-20 12:30',
        author: 'owner',
      ),
      TrackerDeleteFile(ref: TrackerRoutineKey('mail'), name: 'plan.md'),
      TrackerEditEntry(
        ref: TrackerRoutineKey('mail'),
        entry: 2,
        at: '2026-11-20 12:30',
        author: 'owner',
        text: 'Fixed the typo.',
      ),
      TrackerRemove(ref: TrackerRoutineKey('mail')),
      TrackerReopen(ref: TrackerRoutineKey('mail')),
      TrackerForget(ref: TrackerRoutineKey('mail')),
      TrackerAnswerQuestion(number: 267, offer: 2, option: 1, said: 'Tabs'),
      TrackerAnswerQuestion(
        number: 267,
        offer: 3,
        said: 'Tabs, but the acceptance last.',
      ),
      TrackerAcceptStage(number: 14, stage: 'design', since: 3, skip: 'plan'),
      // The line names the session the window types into, beside the
      // change (`typing`).
      TrackerComment(ref: TrackerNumber(14), text: 'Refunds first.'),
      // A periodic task's (task 84).
      TrackerAddRoutine(
        key: 'mail',
        title: 'Почта',
        body: 'Проверить почту.',
        settings: RoutineSettingsDraft(
          rule: 'every 30m',
          runner: RoutineRunner.command,
          command: 'tool/mail.sh',
          limit: 600,
        ),
      ),
      TrackerRoutineSettings(
        key: 'mail',
        settings: RoutineSettingsDraft(
          rule: 'at 03:00 daily',
          zone: 'Asia/Yekaterinburg',
          runner: RoutineRunner.agent,
          agent: 'claude',
          login: '/Users/owner/.claude-work',
          model: 'opus',
        ),
      ),
      TrackerRoutinePause(key: 'mail'),
      TrackerRoutineResume(key: 'mail'),
      TrackerRoutineClose(key: 'mail', status: RoutineStatus.done),
      TrackerRoutineOnceAt(
        key: 'mail',
        rule: 'once 2026-12-20 09:00',
        zone: 'Asia/Yekaterinburg',
      ),
    ];

    final comments = [
      TrackerLineComments(
        number: 14,
        id: '5d0e8a1f-c3b7',
        words: 'The names first.',
        returning: 'build',
        comments: [
          NewLineComment(
            id: '9f2c41d0-7ab3',
            place: LinePlace(
              file: 'lib/cart.dart',
              old: (blob: '1f' * 20, from: 40, to: 40),
              now: (blob: '2e' * 20, from: 40, to: 41),
              code: const ['-  final int from;', '+  final int first;', ' }'],
              at: DateTime.fromMillisecondsSinceEpoch(1766500000 * 1000),
              from: 2,
              to: 3,
            ),
            text: 'Why first?',
          ),
          const MoreToLineComment(comment: 4, text: 'Still so.'),
        ],
      ),
      TrackerLineComments(
        number: 14,
        id: '5d0e8a1f-c3b8',
        comments: [
          NewLineComment(
            id: '9f2c41d0-7ab4',
            place: LinePlace(
              file: 'task:design.md',
              at: DateTime.fromMillisecondsSinceEpoch(1766500000 * 1000),
              uncommitted: true,
            ),
            text: 'Too long.',
          ),
        ],
      ),
      const TrackerCloseLineComment(number: 14, comment: 4, closed: true),
    ];

    // The next run once is written in the Mac's zone: its line is the
    // same moment.
    final next = TrackerRoutineNextOnce(
      key: 'mail',
      next: DateTime.parse('2026-12-14T09:00:00+05:00'),
      reason: 'after the release',
    ).toJson();
    final nextLine = fixtures.whereType<Map<String, Object?>>().singleWhere(
      (line) => line['action'] == 'next_once',
    );
    expect(
      DateTime.parse(next['next']! as String)
          .isAtSameMomentAs(DateTime.parse(nextLine['next']! as String)),
      isTrue,
    );
    expect(
      next['next'],
      matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$')),
    );
    expect({...next, 'next': nextLine['next']}, nextLine);

    expect(fixtures.length, changes.length + comments.length + 1);
    for (final change in [...changes, ...comments]) {
      final json = change.toJson();
      expect(fixtures, contains(equals(json)), reason: '${json['kind']}');
    }
    expect(
      const TrackerPlace(number: 1).toJson(),
      containsPair('epic', null),
      reason: 'epic is always sent',
    );
    expect(
      const TrackerForget(ref: TrackerNumber(8)).toJson(),
      isNot(contains('with_tasks')),
      reason: 'with_tasks is sent only when true',
    );
  });

  test('delivered is written only when false', () {
    expect(
      const TrackerComment(ref: TrackerNumber(1), text: 'a').toJson(),
      isNot(contains('delivered')),
    );
    expect(
      const TrackerComment(
        ref: TrackerNumber(1),
        text: 'a',
        delivered: false,
      ).toJson(),
      containsPair('delivered', false),
    );
    expect(
      const TrackerSetStatus(
        number: 1,
        status: TrackerStatus.done,
        delivered: false,
      ).toJson(),
      containsPair('delivered', false),
    );
    expect(
      const TrackerSetStatus(number: 1, status: TrackerStatus.done).toJson(),
      isNot(contains('delivered')),
    );
    expect(
      const TrackerAddTask(title: 't', delivered: false).toJson(),
      containsPair('delivered', false),
    );
    expect(
      const TrackerAddTask(title: 't').toJson(),
      isNot(contains('delivered')),
    );
    expect(
      const TrackerSetMode(number: 3, mode: TrackerMode.interactive).toJson(),
      {'kind': 'set_mode', 'number': 3, 'mode': 'interactive'},
    );
    expect(const TrackerLetGo(epic: 3, delivered: false).toJson(), {
      'kind': 'release',
      'epic': 3,
      'delivered': false,
    });
    expect(
      const TrackerRemove(ref: TrackerNumber(3), delivered: false).toJson(),
      {'kind': 'remove', 'number': 3, 'delivered': false},
    );
  });

  test('an item tells its holder session and its mode', () {
    final held = TrackerItem.fromJson(
      itemJson(3, isEpic: true, session: 'claude abc', mode: 'auto'),
    );
    expect(held.session, 'claude abc');
    expect(held.mode, TrackerMode.auto);

    final bare = TrackerItem.fromJson(itemJson(4));
    expect(bare.session, isNull);
    expect(bare.mode, TrackerMode.interactive);

    expect(
      TrackerItem.fromJson(itemJson(5, mode: 'sideways')).mode,
      TrackerMode.interactive,
    );
    expect(
      TrackerItem.fromJson(itemJson(6, mode: 7)).mode,
      TrackerMode.interactive,
    );
  });

  test('the list tells epics, their tasks and what is open', () {
    final list = TrackerList.fromJson(
      listJson(
        project,
        items: [
          itemJson(1, isEpic: true, status: null),
          itemJson(2, epic: 1),
          itemJson(3, epic: 1, status: 'done'),
          itemJson(4, status: 'review'),
          itemJson(5, status: 'dropped'),
        ],
      ),
    );

    expect(list.epics().map((item) => item.number), [1]);
    expect(list.tasksOf(1).map((item) => item.number), [2, 3]);
    expect(list.tasksOf(null).map((item) => item.number), [4, 5]);
    expect(list.openCount(), 2);
    expect(TrackerStatus.fromWire('returned'), TrackerStatus.returned);
    expect(TrackerStatus.fromWire('nonsense'), isNull);
  });

  // Task 193: the questions that take a session away name what it holds,
  // and «Удалить» lets that go once the session is gone.
  group('the trackers the panel asks', () {
    late Directory home;
    late String folder;
    setUp(() {
      home = Directory.systemTemp.createTempSync('tracker-holding-');
      folder = '${home.path}/app';
      // A repository of its own: a temporary folder inside another
      // repository would make that one the project.
      Directory('$folder/.tracker').createSync(recursive: true);
      Directory('$folder/.git').createSync();
    });
    tearDown(() => home.deleteSync(recursive: true));

    AgentSession row({
      String vendor = 'claude',
      String? conversation = 'c1',
      String? thread,
    }) => AgentSession.fromJson(
      agentSessionJson(
        id: 'r',
        vendor: vendor,
        conversationId: conversation,
        threadId: thread,
        // As the helper writes it: the owner's home is `~`.
        cwd: '~/app',
        jobId: 'j',
      ),
    );

    /// Each change the helper was asked for: its project, kind and holder.
    List<String> changes() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_change')
          if (request.payload['change'] case {
            'kind': final kind,
            'holder': final holder,
          })
            '${request.payload['project']} $kind $holder',
    ];

    test(
      "reads the tracker of a row's folder once, the home read for `~`",
      () async {
        helper.reply(
          'tracker_list',
          listJson(
            folder,
            items: [
              itemJson(1, isEpic: true, session: 'claude c1'),
              itemJson(2, epic: 1, status: 'working', session: 'claude c1'),
              itemJson(3, status: 'working', session: 'claude c2'),
            ],
          ),
        );
        final (_, book) = await connected();
        final holding = BookTrackerHolding(book, home: home.path);

        expect(holding.heldBy(row()), isEmpty, reason: 'not read yet');
        expect(
          [
            for (final request in helper.requests)
              if (request.type == 'tracker_list') request.payload['project'],
          ],
          [folder],
        );
        await pumpEventQueue();
        expect([for (final item in holding.heldBy(row())) item.number], [1, 2]);
        holding.heldBy(row());
        // Nor a second holding on the same book: another part of the window
        // watching it reads it already.
        BookTrackerHolding(book, home: home.path).heldBy(row());
        expect(listRequests(), 1, reason: 'asked once');
      },
    );

    test('a folder with no tracker is not read', () async {
      final (_, book) = await connected();
      final holding = BookTrackerHolding(book, home: home.path);
      Directory('$folder/.tracker').deleteSync();

      expect(holding.heldBy(row()), isEmpty);
      expect(listRequests(), 0);
    });

    test("lets a removed session's items go in its folder's tracker and in "
        'each other the window saw it hold in', () async {
      final other = '${home.path}/lib';
      Directory('$other/.tracker').createSync(recursive: true);
      Directory('$other/.git').createSync();
      helper.replyBy(
        'tracker_list',
        (payload) => listJson(
          payload['project']! as String,
          items: [
            itemJson(1, isEpic: true, session: 'claude C1'),
            itemJson(3, status: 'working', session: 'claude c2'),
          ],
        ),
      );
      final (_, book) = await connected();
      final holding = BookTrackerHolding(book, home: home.path);
      await book.watch(other);
      helper.reply('tracker_change', listJson(folder, revision: 2));

      await holding.release([row()]);

      // By the row's own id: the helper finds `claude C1` by it too.
      expect(changes(), [
        '$folder release_holder claude c1',
        '$other release_holder claude c1',
      ]);
    });

    test('lets go before the tracker was read, and by both ids of codex, '
        'and of the session after a /clear', () async {
      helper.reply('tracker_change', listJson(folder, revision: 2));
      final (_, book) = await connected();
      final holding = BookTrackerHolding(book, home: home.path);

      await holding.release([
        row(vendor: 'codex', conversation: 'k1', thread: 't1'),
        row(vendor: 'codex', conversation: 'k2', thread: 't1'),
      ]);

      expect(changes(), [
        '$folder release_holder codex t1',
        '$folder release_holder codex k1',
        '$folder release_holder codex k2',
      ]);
    });

    test('lets go of a codex window after /new by the thread it left too '
        '(task 308)', () async {
      helper.reply('tracker_change', listJson(folder, revision: 2));
      final (_, book) = await connected();
      final holding = BookTrackerHolding(book, home: home.path);

      await holding.release([
        AgentSession.fromJson({
          ...agentSessionJson(
            id: 'r',
            vendor: 'codex',
            conversationId: 'thread-b',
            cwd: '~/app',
          ),
          'previous_thread_id': 'thread-a',
        }),
      ]);

      expect(changes(), [
        '$folder release_holder codex thread-b',
        '$folder release_holder codex thread-a',
      ]);
    });

    test('lets go with the row\'s process: what another process holds '
        'under its id stays (task 179)', () async {
      helper.reply('tracker_change', listJson(folder, revision: 2));
      final (_, book) = await connected();
      final holding = BookTrackerHolding(book, home: home.path);
      const started = '2026-08-24T08:00:00.123Z';

      await holding.release([
        AgentSession.fromJson(
          agentSessionJson(
            id: 'r',
            vendor: 'claude',
            conversationId: 'c1',
            cwd: '~/app',
            jobId: 'j',
            pid: 4242,
            startedAt: started,
          ),
        ),
      ]);

      final change = helper.requests
          .lastWhere((request) => request.type == 'tracker_change')
          .payload['change'];
      expect(change, {
        'kind': 'release_holder',
        'holder': 'claude c1',
        'process': {
          'pid': 4242,
          'start_time': DateTime.parse(started).microsecondsSinceEpoch,
        },
      });
    });

    test(
      'a refusal stays said though a later change of the project went',
      () async {
        helper
          ..refuseIf(
            'tracker_change',
            (payload) => switch (payload['change']) {
              {'holder': 'codex t1'} => true,
              _ => false,
            },
            code: 'tracker_busy',
            message: 'the folder is locked',
          )
          ..reply('tracker_change', listJson(folder, revision: 2));
        final (_, book) = await connected();
        final holding = BookTrackerHolding(book, home: home.path);

        await holding.release([
          row(vendor: 'codex', conversation: 'k1', thread: 't1'),
        ]);

        expect(changes(), [
          '$folder release_holder codex t1',
          '$folder release_holder codex k1',
        ]);
        expect(book.problem(folder), _saying('the folder is locked'));
      },
    );
  });

  // `routine_end` of the helper: by the session alone, its project open
  // in the window or not (task 84).
  group("a periodic run's session", () {
    // A run that found nothing leaves nothing for the owner: its row is
    // removed, not left grey in the list run after run (task 391).
    test('that found nothing is removed once its turn is over', () async {
      final (_, book) = await connected();
      final session = FakeSessionInput(atWork: true);
      final finished = <String>[];
      book.sessions = fakeSessions(
        inputs: {'claude r1': session},
        finished: finished,
      );

      expect(book.endRunSession('claude r1', null, idle: true), isTrue);
      expect(session.removed, 0, reason: 'its turn goes on');
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 0);
      expect(finished, isEmpty);

      session.atWork = false;
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 1);
      expect(finished, ['claude r1'], reason: 'out of the queues (task 480)');
      expect(session.ended, 0, reason: 'removed, not unloaded');
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 1, reason: 'once');
    });

    // Its words seen once, it is the owner's: an Enter clears the prompt
    // before the helper's next snapshot shows the turn it began (the first
    // review of task 391).
    test("that found nothing is the owner's once their words were seen in "
        'its prompt', () async {
      final (_, book) = await connected();
      final session = FakeSessionInput()..drafting = true;
      book.sessions = fakeSessions(inputs: {'claude r1': session});

      expect(book.endRunSession('claude r1', null, idle: true), isTrue);
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 0, reason: "the owner's words would go");

      session.drafting = false;
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 0, reason: 'sent, its row not yet at work');
      expect(session.ended, 0);
    });

    test("that found nothing is the owner's once their words stand in its "
        'History', () async {
      final (_, book) = await connected();
      final session = FakeSessionInput()..historyWords = true;
      book.sessions = fakeSessions(inputs: {'claude r1': session});

      expect(book.endRunSession('claude r1', null, idle: true), isTrue);
      helper.publish(snapshotJson());
      await pumpEventQueue();
      session.historyWords = false;
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(session.removed, 0);
      expect(session.ended, 0);
    });

    test('that failed is ended at once, a turn cut off', () async {
      final (_, book) = await connected();
      final session = FakeSessionInput(atWork: true);
      final finished = <String>[];
      book.sessions = fakeSessions(
        inputs: {'codex t1': session},
        finished: finished,
      );
      const process = TrackerProcess(pid: 7, startTime: 1);
      expect(book.endRunSession('codex t1', process, idle: false), isTrue);
      expect(session.ended, 1);
      expect(finished, ['codex t1 7']);
    });

    test('the window cannot end is the helper\'s, and one gone is '
        'forgotten', () async {
      final (_, book) = await connected();
      final away = FakeSessionInput(canEnd: false);
      final going = FakeSessionInput(atWork: true);
      final inputs = {'claude away': away, 'claude going': going};
      book.sessions = fakeSessions(inputs: inputs);
      expect(book.endRunSession('claude away', null, idle: true), isFalse);
      expect(book.endRunSession('claude none', null, idle: true), isFalse);
      expect(book.endRunSession('claude going', null, idle: true), isTrue);

      // Gone before its turn was over: nothing to end when one of that
      // name comes again.
      book.sessions = fakeSessions();
      helper.publish(snapshotJson());
      await pumpEventQueue();
      going.atWork = false;
      book.sessions = fakeSessions(inputs: inputs);
      helper.publish(snapshotJson());
      await pumpEventQueue();
      expect(going.removed, 0);
      expect(going.ended, 0);
      expect(away.ended, 0);
    });
  });
}

/// A refusal of the helper's as the book keeps it, its words [message].
Matcher _saying(String message) => isA<HelperProtocolException>().having(
  (error) => error.message,
  'message',
  message,
);
