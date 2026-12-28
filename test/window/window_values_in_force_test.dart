import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_pictures.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/tracker/tracker_drafts.dart';
import 'package:saqlume/tracker/tracker_model.dart';

import '../support/fake_console_pty.dart';

/// Each number of the settings file does something where it is used, and one
/// changed meanwhile is in force at the next use (task 564).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var values = const WindowValues();
  void says(Map<String, Object?> said) => values = WindowValues.fromJson(said)!;

  late Directory place;
  setUp(() {
    values = const WindowValues();
    place = Directory.systemTemp.createTempSync('saqlume_values');
  });
  tearDown(() => place.deleteSync(recursive: true));

  test('console.scrollback: a terminal opened after it keeps that many', () {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    BottomTerminal opened(String job) {
      final terminal = BottomTerminal(job: job, runtime: world.runtime());
      addTearDown(terminal.dispose);
      return terminal;
    }

    expect(opened('aaaaaaaa').terminal.maxLines, 10000);
    world.values = WindowValues.fromJson({'console.scrollback': 2000})!;
    expect(opened('bbbbbbbb').terminal.maxLines, 2000);
  });

  test('console.history_commands: less takes the rest from the disk', () {
    final book = HistoryBook(root: '${place.path}/shell', values: () => values);
    final project = '${place.path}/p';
    Directory(project).createSync();
    for (var i = 1; i <= 300; i++) {
      book.record(project, 'command $i');
    }
    expect(book.read(project), hasLength(300));

    says({'console.history_commands': 100});
    expect(book.countOf(project), 100);
    expect(book.read(project).first.command, 'command 201');

    // Gone for good: more kept again does not bring them back.
    says({});
    expect(book.read(project), hasLength(100));
  });

  test('conversation.drafts_kept: a draft older than that is swept', () {
    final old = DateTime.now().subtract(const Duration(days: 5));
    bool survives(String name) {
      final drafts = PromptDrafts('${place.path}/$name', values: () => values)
        ..keep('old', PromptDraft.atEnd('старое'));
      final file = File('${place.path}/$name/old.json')
        ..setLastModifiedSync(old);
      // The first draft of a run sweeps: a folder new to the run is one.
      final moved = '${place.path}/$name-again';
      Directory('${place.path}/$name').renameSync(moved);
      PromptDrafts(
        moved,
        values: () => values,
      ).keep('new', PromptDraft.atEnd('новое'));
      expect(drafts.of('old'), isNull);
      return File('$moved/${file.path.split('/').last}').existsSync();
    }

    expect(survives('month'), isTrue);
    says({'conversation.drafts_kept': 3});
    expect(survives('days'), isFalse);
  });

  test('tracker.drafts_kept: a draft older than that is swept', () {
    final old = DateTime.now().subtract(const Duration(days: 5));
    const task = TrackerNumber(7);
    bool survives(String name) {
      TrackerDrafts(
        '${place.path}/$name',
        values: () => values,
      ).keep('/p', task, const TrackerDraft(text: 'старое'));
      final moved = '${place.path}/$name-again';
      Directory('${place.path}/$name').renameSync(moved);
      for (final file in Directory(moved).listSync().whereType<File>()) {
        file.setLastModifiedSync(old);
      }
      final drafts = TrackerDrafts(moved, values: () => values)
        ..keep('/p', const TrackerNumber(8), const TrackerDraft(text: 'новое'));
      return drafts.of('/p', task) != null;
    }

    expect(survives('month'), isTrue);
    says({'tracker.drafts_kept': 3});
    expect(survives('days'), isFalse);
  });

  test('conversation.pictures_kept: a picture sent is there as long', () {
    final drafts = PromptDrafts('${place.path}/drafts', values: () => values);
    final folder = Directory('${place.path}/paste')..createSync();
    final pictures = PromptPictures(folder.path);
    final sent = File('${folder.path}/sent.png')..writeAsBytesSync([1]);
    final now = DateTime.now();
    sent.setLastModifiedSync(now.subtract(const Duration(days: 3)));

    says({'conversation.pictures_kept': 5});
    pictures.sweep(PromptDraftBook(), drafts, now: now);
    expect(sent.existsSync(), isTrue);
    says({});
    pictures.sweep(PromptDraftBook(), drafts, now: now);
    expect(sent.existsSync(), isFalse);

    // One let go goes at the next sweep, however long the sent are kept.
    final gone = File('${folder.path}/gone.png')..writeAsBytesSync([1]);
    says({'conversation.pictures_kept': 30});
    PromptPictures.letGo([gone.path]);
    pictures.sweep(PromptDraftBook(), drafts);
    expect(gone.existsSync(), isFalse);
  });

  test('agents.asks_of_session and agents.asks_of_all: past them a run is '
      'refused', () async {
    says({'agents.asks_of_session': 1, 'agents.asks_of_all': 2});
    final book = RunBook(
      journal: await RunJournal.open(place, values: () => values),
      consent: Consent(() => AgentRunPolicy.ask),
      spawn: (_, _, {required workingDirectory, required environment}) =>
          throw UnimplementedError(),
      environment: SynchronousFuture(const {}),
      values: () => values,
    );
    addTearDown(book.dispose);
    Future<RunRecord> ask(String session, String word) => book.ask(
      RunAsk(
        sessionId: session,
        sessionName: session,
        sessionCwd: '/p',
        argv: ['echo', word],
        cwd: '/p',
        reason: 'why',
      ),
    );
    final refused = throwsA(isA<RunRefusal>());
    await ask('one', 'a');
    await expectLater(ask('one', 'b'), refused);
    await ask('two', 'c');
    await expectLater(ask('three', 'd'), refused);
    says({'agents.asks_of_session': 1, 'agents.asks_of_all': 3});
    await ask('three', 'd');
    expect(book.pending, hasLength(3));
    await book.settled;
  });

  test('agents.picture_wait: the owner is waited for that long', () {
    fakeAsync((time) {
      final book = CaptureBook(values: () => values);
      says({'agents.picture_wait': 30});
      CaptureAnswer? answer;
      unawaited(
        book
            .ask(const CaptureOutsider(), const ScreenSubject())
            .then((said) => answer = said),
      );
      time.elapse(const Duration(seconds: 29));
      expect(answer, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(answer, CaptureAnswer.unanswered);
      book.dispose();
    });
  });
}
