import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/kept_blocks.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/where_it_stands.dart';

/// The owner's words of 2026-12-25 (task 521): «чтобы у каждого проекта было
/// своё состояние блоков ToDo, Git и Explorer», and a block over the whole
/// height of its side.
void main() {
  const backlog = CompactBlockKind.trackerBacklog;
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
      expect(here.shutThere(backlog, none), isFalse);
      expect(here.shutThere(backlog, ['block:trackerBacklog']), isTrue);
      expect(here.shutThere(mainFiles, none), isTrue);
      expect(here.shutThere(mainFiles, ['block:mainFiles.open']), isFalse);
    });

    test('a fold stays in its project, and through a restart', () {
      final layout = again(
        WindowLayout.initial
            .atPlace('/a')
            .withShutThere(backlog, shut: true)
            .withShutThere(mainFiles, shut: false)
            .atPlace('/b')
            .withShutThere(backlog, shut: false),
      );
      final a = layout.atPlace('/a');
      expect(a.shutThere(backlog, none), isTrue);
      expect(a.shutThere(mainFiles, none), isFalse);
      expect(a.shutThere(git, none), isFalse);
      final b = layout.atPlace('/b');
      expect(b.shutThere(backlog, ['block:trackerBacklog']), isFalse);
      expect(b.shutThere(mainFiles, none), isTrue);
      final c = layout.atPlace('/c');
      expect(c.shutThere(backlog, none), isFalse);
    });

    test('a block of the machine is folded for every project, and goes by '
        'the shared folds till it is pressed', () {
      final before = WindowLayout.initial.atPlace('/a');
      expect(before.shutThere(charts, none), isFalse);
      expect(before.shutThere(charts, ['block:charts']), isTrue);
      final layout = again(before.withShutThere(charts, shut: true));
      expect(layout.atPlace('/a').shutThere(charts, none), isTrue);
      expect(layout.atPlace('/b').shutThere(charts, none), isTrue);
      final open = layout.withShutThere(charts, shut: false);
      expect(open.shutThere(charts, ['block:charts']), isFalse);
    });

    test('a page of the project on another folder shows the same', () {
      final layout = WindowLayout.initial
          .atPlace('/a')
          .withShutThere(backlog, shut: true)
          .shownTab(PanelTab.tracker);
      final page = layout.atPlace('/a/.worktrees/x', blocks: '/a');
      expect(page.shutThere(backlog, none), isTrue);
      expect(page.memoryHere.tab, PanelTab.health);
      expect(page.atPlace('/a/.worktrees/x', blocks: '/a'), same(page));
    });
  });

  test('«waiting for me» is each project\'s own', () {
    // What a build before task 521 wrote stands where nothing was chosen.
    final before = WindowLayout.decode(
      jsonEncode({'tracker_waiting_only': true}),
    )!;
    final layout = again(before.atPlace('/a').withTrackerWaitingOnly(false));
    expect(layout.atPlace('/a').trackerWaitingOnly, isFalse);
    expect(layout.atPlace('/b').trackerWaitingOnly, isTrue);
  });

  group('the tall block', () {
    test('is each project\'s on its tabs, the window\'s elsewhere', () {
      final layout = again(
        WindowLayout.initial
            .atPlace('/a')
            .withTall(PanelTab.tracker, archive)
            .withTall(PanelTab.health, charts)
            .carriedToLeft(git)
            .withTall(null, git),
      );
      final a = layout.atPlace('/a');
      final b = layout.atPlace('/b');
      expect(a.tallOn(PanelTab.tracker), archive);
      expect(b.tallOn(PanelTab.tracker), isNull);
      expect(a.tallOn(PanelTab.source), isNull);
      expect(b.tallOn(PanelTab.health), charts);
      expect(b.tallOn(null), git);
      expect(
        again(a.withTall(PanelTab.tracker, null)).keptBlocks.projects,
        isEmpty,
        reason: 'a project with nothing of its own writes nothing',
      );
    });

    test('is no more tall once carried away, in any project', () {
      final layout = WindowLayout.initial
          .atPlace('/a')
          .withTall(PanelTab.tracker, archive)
          .atPlace('/b')
          .withTall(PanelTab.tracker, archive)
          .withTall(PanelTab.health, charts)
          .carriedToTab(archive, PanelTab.health)
          .carriedToTab(archive, PanelTab.tracker);
      expect(layout.tallOn(PanelTab.tracker), isNull);
      expect(layout.tallOn(PanelTab.health), charts);
      expect(layout.atPlace('/a').tallOn(PanelTab.tracker), isNull);
    });

    test('gives way to a block the window opens, and not to itself', () {
      final layout = WindowLayout.initial.withTall(PanelTab.health, charts);
      expect(layout.withRoomFor(charts, PanelTab.health), same(layout));
      final room = layout.withRoomFor(CompactBlockKind.alerts, PanelTab.health);
      expect(room.tallOn(PanelTab.health), isNull);
    });
  });

  test('blocks and tabs this build does not know are left out', () {
    final read = KeptBlocks.fromJson({
      'left': 'someday',
      'health': 'charts',
      'projects': {
        '/a': {
          'folded': {'someday': true, 'trackerBacklog': 'yes', 'git': true},
          'tall': {
            'someday': 'trackerBacklog',
            'tracker': 'someday',
            'source': 'git',
          },
          'done_open': true,
          'waiting_only': 1,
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
    expect(read.at('/a').waitingOnly, isNull);
    expect(jsonEncode(read.toJson()), isNot(contains('done_open')));
    expect(KeptBlocks.fromJson('x').projects, isEmpty);
  });
}
