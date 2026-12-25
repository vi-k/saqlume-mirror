import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/kept_blocks.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

/// The owner's words of 2026-12-25 (task 521): «чтобы у каждого проекта было
/// своё состояние блоков ToDo, Git и Explorer», and a block over the whole
/// height of its side.
void main() {
  const todo = CompactBlockKind.todo;
  const git = CompactBlockKind.git;
  const archive = CompactBlockKind.trackerArchive;
  const charts = CompactBlockKind.charts;
  const mainFiles = CompactBlockKind.mainFiles;
  const none = <String>[];

  WindowLayout again(WindowLayout layout) =>
      WindowLayout.decode(layout.encode())!;

  group('folds', () {
    test('a project not touched stands as the shared folds have it', () {
      final here = WindowLayout.initial.atPlace('/a');
      expect(here.blockShut(todo, none), isFalse);
      expect(here.blockShut(todo, ['block:todo']), isTrue);
      expect(here.blockShut(mainFiles, none), isTrue);
      expect(here.blockShut(mainFiles, ['block:mainFiles.open']), isFalse);
    });

    test('a fold stays in its project, and through a restart', () {
      final layout = again(
        WindowLayout.initial
            .atPlace('/a')
            .withBlockShut(todo, shut: true)
            .withBlockShut(mainFiles, shut: false)
            .atPlace('/b')
            .withBlockShut(todo, shut: false),
      );
      final a = layout.atPlace('/a');
      expect(a.blockShut(todo, none), isTrue);
      expect(a.blockShut(mainFiles, none), isFalse);
      expect(a.blockShut(git, none), isFalse);
      final b = layout.atPlace('/b');
      expect(b.blockShut(todo, ['block:todo']), isFalse);
      expect(b.blockShut(mainFiles, none), isTrue);
      final c = layout.atPlace('/c');
      expect(c.blockShut(todo, none), isFalse);
    });

    test('a block of the machine goes by the shared folds alone', () {
      final layout = WindowLayout.initial
          .atPlace('/a')
          .withBlockShut(charts, shut: true);
      expect(layout.blockShut(charts, none), isFalse);
      expect(layout.blockShut(charts, ['block:charts']), isTrue);
    });

    test('a page of the project on another folder shows the same', () {
      final layout = WindowLayout.initial
          .atPlace('/a')
          .withBlockShut(todo, shut: true)
          .shownTab(PanelTab.todo);
      final page = layout.atPlace('/a/.worktrees/x', blocks: '/a');
      expect(page.blockShut(todo, none), isTrue);
      expect(page.memoryAt(world: false).tab, PanelTab.health);
      expect(page.atPlace('/a/.worktrees/x', blocks: '/a'), same(page));
    });
  });

  test('«Done» and «waiting for me» are each project\'s own', () {
    // What a build before task 521 wrote stands where nothing was chosen.
    final before = WindowLayout.decode(
      jsonEncode({'todo_done_open': true, 'tracker_waiting_only': true}),
    )!;
    final layout = again(
      before
          .atPlace('/a')
          .withTodoDoneOpen(false)
          .withTrackerWaitingOnly(false),
    );
    final a = layout.atPlace('/a');
    expect((a.todoDoneOpen, a.trackerWaitingOnly), (false, false));
    final b = layout.atPlace('/b');
    expect((b.todoDoneOpen, b.trackerWaitingOnly), (true, true));
  });

  group('the tall block', () {
    test('is each project\'s on its tabs, the window\'s elsewhere', () {
      final layout = again(
        WindowLayout.initial
            .atPlace('/a')
            .withTall(PanelTab.todo, archive)
            .withTall(PanelTab.health, charts)
            .carriedToLeft(git)
            .withTall(null, git),
      );
      final a = layout.atPlace('/a');
      final b = layout.atPlace('/b');
      expect(a.tallOn(PanelTab.todo), archive);
      expect(b.tallOn(PanelTab.todo), isNull);
      expect(a.tallOn(PanelTab.source), isNull);
      expect(b.tallOn(PanelTab.health), charts);
      expect(b.tallOn(null), git);
      expect(
        again(a.withTall(PanelTab.todo, null)).keptBlocks.projects,
        isEmpty,
        reason: 'a project with nothing of its own writes nothing',
      );
    });

    test('is no more tall once carried away, in any project', () {
      final layout = WindowLayout.initial
          .atPlace('/a')
          .withTall(PanelTab.todo, archive)
          .atPlace('/b')
          .withTall(PanelTab.todo, archive)
          .withTall(PanelTab.source, git)
          .carriedToTab(archive, PanelTab.source)
          .carriedToTab(archive, PanelTab.todo);
      expect(layout.tallOn(PanelTab.todo), isNull);
      expect(layout.tallOn(PanelTab.source), git);
      expect(layout.atPlace('/a').tallOn(PanelTab.todo), isNull);
    });

    test('gives way to a block the window opens, and not to itself', () {
      final layout = WindowLayout.initial.withTall(PanelTab.health, charts);
      expect(layout.withRoomFor(charts), same(layout));
      final room = layout.withRoomFor(CompactBlockKind.alerts);
      expect(room.tallOn(PanelTab.health), isNull);
    });
  });

  test('blocks and tabs this build does not know are left out', () {
    final read = KeptBlocks.fromJson({
      'left': 'someday',
      'health': 'charts',
      'projects': {
        '/a': {
          'folded': {'someday': true, 'todo': 'yes', 'git': true},
          'tall': {'someday': 'todo', 'todo': 'someday', 'source': 'git'},
          'done_open': 1,
        },
        '/b': {'folded': <String, Object?>{}},
        '/c': 3,
      },
    });
    expect(read.left, isNull);
    expect(read.health, charts);
    expect(read.projects.keys, ['/a']);
    expect(read.at('/a').folded, {git: true});
    expect(read.at('/a').tall, {PanelTab.source: git});
    expect(read.at('/a').doneOpen, isNull);
    expect(KeptBlocks.fromJson('x').projects, isEmpty);
  });
}
