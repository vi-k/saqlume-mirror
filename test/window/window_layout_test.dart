import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/console/console_link.dart' show linuxPagesInTabs;
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/held_sends.dart' show heldSendDelay;
import 'package:saqlume/console/offers_place.dart';
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/section_colours.dart' show SectionHue;
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show
        TrackerDatePeriod,
        TrackerNumber,
        TrackerRoutineKey,
        TrackerTypeKey,
        trackerChangesTabPath,
        trackerTabPath;
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_blocks.dart';
import 'package:saqlume/window/tab_rail.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/right_fold.dart';
import '../support/where_it_stands.dart';

const charts = CompactBlockKind.charts;
const alerts = CompactBlockKind.alerts;
const processes = CompactBlockKind.processes;
const devices = CompactBlockKind.devices;
const loadDesk = CompactBlockKind.loadDesk;
const machineLoad = CompactBlockKind.machineLoad;
const queues = CompactBlockKind.queues;
const deviceQueues = CompactBlockKind.deviceQueues;
const outside = CompactBlockKind.outsideQueues;
const queueBlocks = [machineLoad, loadDesk, deviceQueues, outside, queues];
const agents = CompactBlockKind.agents;
const backlog = CompactBlockKind.trackerBacklog;
const trackerWorking = CompactBlockKind.trackerWorking;
const trackerRoutine = CompactBlockKind.trackerRoutine;
const trackerRoutineManual = CompactBlockKind.trackerRoutineManual;
const trackerRoutineOnce = CompactBlockKind.trackerRoutineOnce;
const trackerRoutineEvent = CompactBlockKind.trackerRoutineEvent;
const trackerRoutineArchive = CompactBlockKind.trackerRoutineArchive;

/// The Routines tab's blocks before the owner moves any (task 522).
const routineBlocks = [
  trackerRoutineManual,
  trackerRoutineOnce,
  trackerRoutine,
  trackerRoutineEvent,
  trackerRoutineArchive,
];
const trackerReleases = CompactBlockKind.trackerReleases;
const trackerDeferred = CompactBlockKind.trackerDeferred;
const trackerArchive = CompactBlockKind.trackerArchive;
const worktrees = CompactBlockKind.worktrees;
const changes = CompactBlockKind.changes;
const git = CompactBlockKind.git;
const files = CompactBlockKind.files;
const openFiles = CompactBlockKind.openFiles;
const mainFiles = CompactBlockKind.mainFiles;

WindowLayout layout({
  List<CompactBlockKind> left = const [],
  double leftWidth = 300,
  double rightWidth = 300,
  bool rightFolded = false,
}) => WindowLayout(
  left: left,
  chartRows: WindowLayout.initial.chartRows,
  leftWidth: leftWidth,
  rightWidth: rightWidth,
  // The fold the window draws is the tab memory's: the panel's at the
  // centre with no project.
  tabMemory: {
    if (rightFolded) noProjectPlace: (tab: PanelTab.health, folded: true),
  },
  // The first layout's tabs but for what stands on the left.
  tabs: {
    for (final MapEntry(key: tab, value: blocks)
        in WindowLayout.initial.tabs.entries)
      tab: [
        for (final kind in blocks)
          if (!left.contains(kind)) kind,
      ],
  },
);

void main() {
  group('the first layout', () {
    test('puts every block in its home tab, the incidents first, and none '
        'under the agents', () {
      final first = WindowLayout.initial;
      expect(first.left, isEmpty);
      expect(first.blocksOf(PanelTab.health), [
        alerts,
        charts,
        processes,
        devices,
      ]);
      expect(first.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(first.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(first.blocksOf(PanelTab.routines), routineBlocks);
      expect(first.blocksOf(PanelTab.queues), queueBlocks);
      expect(first.arranged, isFalse);
      expect(first.centre, DashboardSection.overview);
      expect(first.leftWidth, 300);
      expect(first.rightWidth, 300);
    });

    test('has the six chart rows the panel had, the first three on', () {
      final rows = WindowLayout.initial.chartRows;
      expect(
        [for (final row in rows) row.id],
        ['charts1', 'charts2', 'charts3', 'charts4', 'charts5', 'charts6'],
      );
      expect(
        [for (final row in rows) row.shown],
        [true, true, true, false, false, false],
      );
    });

    test('the agents and the queues are not blocks a side can hold', () {
      expect(WindowLayout.movable, isNot(contains(agents)));
      expect(WindowLayout.movable.toSet(), {
        alerts,
        charts,
        processes,
        devices,
        backlog,
        worktrees,
        changes,
        git,
        files,
        openFiles,
        mainFiles,
        ...routineBlocks,
        trackerWorking,
        trackerReleases,
        trackerDeferred,
        trackerArchive,
        machineLoad,
        loadDesk,
        deviceQueues,
        outside,
      });
      expect(WindowLayout.movable, isNot(contains(queues)));
    });
  });

  group('moving a block', () {
    test('to the left it lands at the bottom there, and back in a tab', () {
      final there = layout(left: [devices]).carriedToLeft(backlog);
      expect(there.left, [devices, backlog]);
      expect(there.tabOf(backlog), isNull);
      expect(there.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        trackerDeferred,
        trackerArchive,
      ]);
      final back = there.carriedToTab(devices, PanelTab.health);
      expect(back.left, [backlog]);
      expect(back.blocksOf(PanelTab.health), [
        alerts,
        charts,
        processes,
        devices,
      ]);
      final source = back.carriedToTab(charts, PanelTab.source);
      expect(source.blocksOf(PanelTab.health), [alerts, processes, devices]);
      expect(source.blocksOf(PanelTab.source), [
        worktrees,
        changes,
        git,
        charts,
      ]);
      expect(source.tabOf(charts), PanelTab.source);
      final out = source.carriedToLeft(charts);
      expect(out.left, [backlog, charts]);
      expect(out.blocksOf(PanelTab.source), [worktrees, changes, git]);
    });

    test('onto the place it stands last in it stays where it is', () {
      final first = layout(left: [devices]);
      expect(identical(first.carriedToLeft(devices), first), isTrue);
      expect(
        identical(first.carriedToTab(processes, PanelTab.health), first),
        isTrue,
        reason: 'the processes stand last in Health with the devices away',
      );
    });

    /// The owner's word of 2026-11-02, «левую панель предлагаю сделать
    /// постоянной (не прятать)». Nothing in a layout folds it: only the
    /// right panel's tab memory has a fold.
    test('the left side never folds, and one written folded shows again', () {
      final first = layout();
      expect(first.toJson().containsKey('left_folded'), isFalse);
      final before = WindowLayout.decode(
        jsonEncode({...first.toJson(), 'left_folded': true}),
      )!;
      expect(before.fittedWidths(3000).left, 300);
      expect(before.minimumWindowWidth(), first.minimumWindowWidth());
    });

    test('the agents never move', () {
      final first = layout();
      expect(identical(first.carriedToLeft(agents), first), isTrue);
      for (final tab in PanelTab.values) {
        expect(identical(first.carriedToTab(agents, tab), first), isTrue);
      }
    });

    test('every change to the blocks counts as arranged by the owner', () {
      final first = layout();
      expect(first.carriedToLeft(processes).arranged, isTrue);
      expect(first.carriedToTab(processes, PanelTab.tracker).arranged, isTrue);
      expect(first.withChartRows(first.chartRows).arranged, isTrue);
    });

    test('widths, folds and the centre do not count as arranging', () {
      final first = layout();
      expect(
        first.resized(WindowSide.left, 400, windowWidth: 2000).arranged,
        isFalse,
      );
      expect(first.foldedRight().arranged, isFalse);
      expect(first.showing(DashboardSection.alerts).arranged, isFalse);
    });
  });

  group('widths', () {
    test('a side is held inside its own limits', () {
      final first = layout();
      expect(
        first.resized(WindowSide.left, 100, windowWidth: 3000).leftWidth,
        220,
      );
      expect(
        first.resized(WindowSide.left, 900, windowWidth: 3000).leftWidth,
        480,
      );
      expect(
        first.resized(WindowSide.right, 100, windowWidth: 3000).rightWidth,
        260,
      );
      expect(
        first.resized(WindowSide.right, 900, windowWidth: 3000).rightWidth,
        560,
      );
    });

    /// The owner's task of 2026-11-11: «можем сделать изменение ширины панелей
    /// кратным ширине символов в консоли?». A console fills the centre with
    /// no padding, so what is not a whole column stood empty at its right.
    test('a dragged side leaves the centre whole columns of the console', () {
      const column = 7.8;
      final first = layout();
      for (final side in WindowSide.values) {
        final (minimum, maximum) = WindowLayout.initial.limitsOf(side);
        for (final asked in [minimum, minimum + 1, 303.0, 333.5, maximum - 1]) {
          final next = first.resized(
            side,
            asked,
            windowWidth: 1600,
            column: column,
          );
          final width = side == WindowSide.left
              ? next.leftWidth
              : next.rightWidth;
          final centre = next.centreWidth(1600);
          final reason = '$side asked $asked, got $width, centre $centre';
          expect(
            centre - (centre / column).floor() * column,
            lessThan(1),
            reason: reason,
          );
          // A whole point, or the divider's line is drawn blurred.
          expect(width, width.roundToDouble(), reason: reason);
          expect((width - asked).abs(), lessThanOrEqualTo(column));
          expect(width, inInclusiveRange(minimum, maximum), reason: reason);
        }
      }
      // No console font said: the side goes where the pointer is.
      expect(
        first.resized(WindowSide.left, 303, windowWidth: 1200).leftWidth,
        303,
      );
    });

    test('a side never takes the centre below its minimum', () {
      // 1150 wide: the centre keeps 480, the two dividers 2, the column of
      // tab buttons 36, the right 300.
      final first = layout();
      expect(
        first.resized(WindowSide.left, 400, windowWidth: 1150).leftWidth,
        332,
      );
      // No room at all: the side keeps its own minimum, the centre gives way.
      expect(
        first.resized(WindowSide.left, 400, windowWidth: 900).leftWidth,
        220,
      );
    });

    test('the right side gives way first when the window is too narrow', () {
      // 300 + 300 + 2 + 36 + 480 = 1118 wanted, 1036 there: 82 short. The
      // right gives 40 down to its minimum, the left the other 42.
      expect(layout().fittedWidths(1036), (left: 258.0, right: 260.0));
      expect(layout().fittedWidths(1124), (left: 300.0, right: 300.0));
      // Narrower than every minimum: both at their minimums, the centre less.
      expect(layout().fittedWidths(600), (left: 220.0, right: 260.0));
    });

    /// The sizes the settings file gives (task 564).
    group('of the owner', () {
      WindowLayout sized(Map<String, Object?> said) =>
          layout().withValues(WindowValues.fromJson(said)!);

      test('move a side inside them, and it stays where it came', () {
        final wide = sized({
          'window.left_least': 350,
          'window.right_most': 280,
        });
        expect((wide.leftWidth, wide.rightWidth), (350, 280));
        final back = wide.withValues(const WindowValues());
        expect((back.leftWidth, back.rightWidth), (350, 280));
        expect(
          sized({'window.left_least': 180})
              .resized(WindowSide.left, 100, windowWidth: 3000)
              .leftWidth,
          180,
        );
        expect(
          sized({'window.right_most': 900})
              .resized(WindowSide.right, 1000, windowWidth: 3000)
              .rightWidth,
          900,
        );
      });

      test('are the narrowest window, the centre\'s too', () {
        expect(
          sized({
            'window.left_least': 200,
            'window.right_least': 300,
            'window.centre_least': 700,
          }).minimumWindowWidth(),
          700 + 200 + 300 + 2 * WindowLayout.dividerWidth + TabRail.width,
        );
        expect(
          sized({'window.centre_least': 700})
              .resized(WindowSide.left, 400, windowWidth: 1370)
              .leftWidth,
          332,
        );
      });

      test('give way in a window that has no room for them: the right, the '
          'left, the centre, each down to the default', () {
        final large = sized({
          'window.left_least': 480,
          'window.right_least': 560,
          'window.centre_least': 900,
        });
        const between = 2 * WindowLayout.dividerWidth + TabRail.width;
        expect(large.fittedWidths(1940 + between), (left: 480.0, right: 560.0));
        expect(large.fittedWidths(1700 + between), (left: 480.0, right: 320.0));
        expect(large.fittedWidths(1500 + between), (left: 340.0, right: 260.0));
        expect(large.fittedWidths(1000 + between), (left: 220.0, right: 260.0));
        expect(large.leastDrawnWidth(), 960 + between);
        expect(large.centreWidth(1000 + between), 520);
        // One below the default is kept to the end.
        expect(sized({'window.left_least': 180}).fittedWidths(600).left, 180);
      });

      test('are kept with the window', () {
        final kept = WindowLayout.decode(
          sized({'window.left_most': 700}).encode(),
        )!;
        expect(kept.values[WindowNumber.leftMost], 700);
        final wide = kept.resized(WindowSide.left, 700, windowWidth: 3000);
        expect(WindowLayout.decode(wide.encode())!.leftWidth, 700);
        expect(layout().toJson().containsKey('window_values'), isFalse);
      });

      test('with the least over the most still open a window', () {
        final crossed = layout().toJson()
          ..['window_values'] = {
            'window.left_least': 900,
            'window.right_least': 1000,
          };
        final kept = WindowLayout.decode(jsonEncode(crossed))!;
        expect((kept.leftWidth, kept.rightWidth), (900, 1000));
      });
    });

    test('a folded side takes no room', () {
      expect(layout(rightFolded: true).fittedWidths(1000), (
        left: 300.0,
        right: 0.0,
      ));
    });

    test('the narrowest window is the sum of the visible minimums and the '
        'column of tab buttons', () {
      expect(
        layout().minimumWindowWidth(),
        480 + 220 + 260 + 2 * WindowLayout.dividerWidth + TabRail.width,
      );
      expect(
        layout(rightFolded: true).minimumWindowWidth(),
        480 + 220 + WindowLayout.dividerWidth + TabRail.width,
      );
    });
  });

  /// The list of the changes the centre shows is a tab of the right panel
  /// that is there only over them (task 483).
  /// Task 647: a remark made on a file goes to the item it was opened from.
  group('the item a file was opened from', () {
    const row = 'job:0123abcd', a = '/p/a.md', b = '/p/b.png';
    final item = trackerTabPath('/p', TrackerNumber(7));
    Map<String, String>? asked(WindowLayout layout) =>
        layout.fileTabs[row]?.askedBy;
    final opened = WindowLayout.initial
        .withFileOpened(row, a, from: item)
        .withFileOpened(row, b);

    test('stays while other tabs open, move and show', () {
      expect(asked(opened), {a: item});
      expect(
        asked(
          opened
              .withFileShown(row, a)
              .withFileMoved(row, a, 1)
              .withFileLook(row, a, MdLook.source)
              .withFilePlace(row, a, 12)
              .withTasksHeld({
                row: [item],
              }),
        ),
        {a: item},
      );
    });

    test('is what the last opening says', () {
      expect(asked(opened.withFileOpened(row, a)), isEmpty);
      expect(asked(opened.withFileOpened(row, b, from: item)), {
        a: item,
        b: item,
      });
    });

    test('goes with the tab, and not to another file in its place', () {
      expect(asked(opened.withFileClosed(row, a)), isEmpty);
      expect(asked(opened.withFileRenamed(row, a, '/p/c.md')), {
        '/p/c.md': item,
      });
      expect(
        asked(opened.withFileRenamed(row, a, '/p/c.md', same: false)),
        isEmpty,
      );
    });

    test("follows a routine's tab to its key", () {
      final to = trackerTabPath('/p', const TrackerRoutineKey('mail'));
      expect(asked(opened.withTrackerTabsRenamed({item: to})), {a: to});
    });

    test('survives a restart, but for what is no item or no open file', () {
      expect(asked(WindowLayout.decode(opened.encode())!), {a: item});
      final json = opened.toJson();
      final read = WindowLayout.decode(
        jsonEncode({
          ...json,
          'file_tabs': {
            row: {
              'files': [a, b],
              'askedBy': {a: '/p/x.md', b: 7, '/p/gone.md': item},
            },
          },
        }),
      )!;
      expect(asked(read), isEmpty);
    });
  });

  group('over the changes in the centre', () {
    final path = trackerChangesTabPath('/p', 13);
    final other = trackerChangesTabPath('/p', 14);
    const row = 'job:975e0f1b';
    WindowLayout over(WindowLayout layout, String path) =>
        layout.withChangesOpened(row, path).atChanges((row: row, path: path));
    const listed = (tab: PanelTab.changes, folded: false);
    const folded = (tab: PanelTab.changes, folded: true);

    test('their list is open whatever the project had, whose own panel is '
        'as it was after them', () {
      for (final before in [
        WindowLayout.initial.atPlace('/p').shownTab(PanelTab.tracker),
        WindowLayout.initial.atPlace('/p').foldedRight(),
        WindowLayout.initial.atPlace('/q'),
      ]) {
        final was = before.memoryHere;
        final now = over(before, path);
        expect(now.memoryHere, listed);
        expect(now.showsChangesList, isTrue);
        final pressed = now
            .toggledTab(PanelTab.source)
            .toggledTab(PanelTab.source);
        expect(pressed.memoryHere, (tab: PanelTab.source, folded: true));
        expect(pressed.atChanges(null).memoryHere, was);
        expect(pressed.tabMemory, before.tabMemory);
      }
    });

    test('each of their tabs keeps its own panel, and one opened anew lists '
        'them again', () {
      final first = over(
        WindowLayout.initial,
        path,
      ).toggledTab(PanelTab.changes);
      expect(first.memoryHere, folded);
      final second = over(first, other);
      expect(second.memoryHere, listed);
      final back = second.withFileShown(row, path).atChanges((
        row: row,
        path: path,
      ));
      expect(back.memoryHere, folded);
      expect(over(back, path).memoryHere, listed);
    });

    test('what they kept survives a restart, goes with the tab and follows '
        'its new name', () {
      final kept = over(
        WindowLayout.initial,
        path,
      ).toggledTab(PanelTab.tracker);
      final read = WindowLayout.decode(kept.encode())!;
      expect(read.changesAt, isNull, reason: 'the window says it');
      expect(read.fileTabs[row]!.panels, {
        path: (tab: PanelTab.tracker, folded: false),
      });
      expect(kept.withFileClosed(row, path).fileTabs[row]?.panels ?? {}, {});
      expect(kept.withFileRenamed(row, path, other).fileTabs[row]!.panels, {
        other: (tab: PanelTab.tracker, folded: false),
      });
    });

    test('a file that is no tab of changes keeps no panel, and the project '
        'no changes', () {
      final layout = over(WindowLayout.initial, path);
      final json = layout.toJson();
      final read = WindowLayout.decode(
        jsonEncode({
          ...json,
          'tab_memory': {
            '/p': {'tab': 'changes', 'folded': false},
          },
          'file_tabs': {
            row: {
              'files': ['/p/a.dart', path],
              'shown': path,
              'panels': {
                '/p/a.dart': {'tab': 'todo', 'folded': false},
                path: {'tab': 'gone', 'folded': true},
              },
            },
          },
        }),
      )!;
      expect(read.tabMemory, isEmpty);
      expect(read.fileTabs[row]!.panels, isEmpty);
    });

    test('elsewhere their tab does not open', () {
      final layout = WindowLayout.initial.atPlace('/p');
      expect(identical(layout.toggledTab(PanelTab.changes), layout), isTrue);
      expect(identical(layout.shownTab(PanelTab.changes), layout), isTrue);
    });

    test('the list has a width of its own, 200 to 1200, and leaves the '
        'centre its least', () {
      final layout = over(WindowLayout.initial, path);
      double drag(double width, {double window = 2400}) => layout
          .resized(WindowSide.right, width, windowWidth: window, column: 7.8)
          .changesWidth;
      expect(drag(433), 433);
      expect(drag(100), 200);
      expect(drag(1500), 1200);
      expect(drag(1500, window: 1400), 1400 - 300 - 2 - TabRail.width - 480);
      final wide = layout.resized(WindowSide.right, 700, windowWidth: 2400);
      expect(wide.rightWidth, layout.rightWidth);
      expect(wide.fittedWidths(2400), (left: 300.0, right: 700.0));
      expect(wide.atChanges(null).fittedWidths(2400).right, 300);
      // Over the changes with another tab open the panel is the usual one.
      final tasks = wide.toggledTab(PanelTab.tracker);
      expect(tasks.fittedWidths(2400).right, 300);
      expect(
        tasks.resized(WindowSide.right, 400, windowWidth: 2400).changesWidth,
        700,
      );
      // It gives way before the Agents.
      expect(wide.fittedWidths(1036), (left: 300.0, right: 218.0));
      expect(
        wide.minimumWindowWidth(),
        480 + 220 + 200 + 2 * WindowLayout.dividerWidth + TabRail.width,
      );
    });

    test('the console under them keeps the width it has without them', () {
      final before = WindowLayout.initial.atPlace('/p');
      final width = before.centreWidth(1600);
      var layout = over(before, path);
      expect(layout.centreWidth(1600), isNot(width));
      expect(layout.consoleWidth(1600), width);
      layout = layout.resized(WindowSide.right, 700, windowWidth: 1600);
      expect(layout.consoleWidth(1600), width);
      layout = layout.toggledTab(PanelTab.changes);
      expect(layout.consoleWidth(1600), width);
      final shut = over(before.foldedRight(), path);
      expect(shut.consoleWidth(1600), width + 300 + WindowLayout.dividerWidth);
    });
  });

  group('the seed from the panel', () {
    List<CompactBlockChoice> panel(List<(String, bool)> rows) => [
      for (final (id, shown) in rows) CompactBlockChoice(id: id, shown: shown),
    ];

    test('puts every block the panel had in its home tab, in its order', () {
      final seeded = layout().seeded(
        panel([
          ('agents', true),
          ('processes', true),
          ('sleep', true),
          ('charts', true),
          ('alerts', true),
          ('devices', true),
        ]),
      );
      expect(seeded.left, isEmpty);
      // The Sleep line is not taken over: it is no block any more, gone
      // from the panel to the status bar. The incidents are, in their order.
      expect(seeded.blocksOf(PanelTab.health), [
        processes,
        charts,
        alerts,
        devices,
      ]);
      expect(seeded.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(seeded.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(seeded.arranged, isTrue);
    });

    test('what was hidden in the panel stands last in its tab', () {
      final seeded = layout().seeded(
        panel([('devices', false), ('charts', true), ('sleep', false)]),
      );
      expect(seeded.blocksOf(PanelTab.health).last, devices);
    });

    test('agents hidden in the panel do not fold the left side', () {
      final seeded = layout().seeded(panel([('agents', false)]));
      expect(seeded.left, isEmpty);
      expect(seeded.fittedWidths(3000).left, 300);
    });

    test('keeps the chart rows of the panel', () {
      final seeded = layout().seeded([
        const CompactBlockChoice(
          id: 'charts2',
          shown: false,
          charts: CompactChartChoice(left: 'memory'),
        ),
      ]);
      final row = seeded.chartRows.firstWhere((row) => row.id == 'charts2');
      expect(row.shown, isFalse);
      expect(row.charts, const CompactChartChoice(left: 'memory'));
    });

    test('keeps the widths, the folds and the centre', () {
      final before = layout(
        leftWidth: 400,
        rightFolded: true,
      ).showing(DashboardSection.settings);
      final seeded = before.seeded(panel([('alerts', true)]));
      expect(seeded.leftWidth, 400);
      expect(seeded.rightShut, isTrue);
      expect(seeded.centre, DashboardSection.settings);
    });

    test('with nothing to seed from it only settles the layout', () {
      final seeded = layout().seeded(null);
      expect(seeded.tabs, layout().tabs);
      expect(seeded.arranged, isTrue);
    });
  });

  group('memory', () {
    /// The old keys are read once, into the tabs and their memory, and never
    /// written again: see «Перенос раскладки владельца» in
    /// `docs/records/2026-11-06-right-panel-tabs-design.md`.
    test('a layout written by this build has no right, console, hidden or '
        'world folds', () {
      final read = WindowLayout.fromJson({
        ..._beforeTabs,
        'right_folded': true,
        'world_width': 400,
        'world_folded_elsewhere': false,
        'world_page_right_folded': false,
        'world_page_world_folded': true,
        'todo_width_right': 420,
      })!;
      for (final written in [
        read,
        WindowLayout.initial,
        read.carriedToTab(charts, PanelTab.tracker).atPlace('/q'),
      ]) {
        final json = written.toJson();
        for (final old in [
          'right',
          'console',
          'hidden',
          'right_folded',
          'world_width',
          'world_folded_elsewhere',
          'world_page_right_folded',
          'world_page_world_folded',
          'todo_width_right',
        ]) {
          expect(json, isNot(contains(old)), reason: old);
        }
        expect(json, contains('tabs'));
        expect(json, contains('tab_memory'));
      }
      // What the old keys said is in the tabs and their memory.
      final again = WindowLayout.decode(read.encode())!;
      expect(again.left, [devices]);
      expect(again.blocksOf(PanelTab.health), [charts, alerts, processes]);
      expect(again.tabMemory, {
        noProjectPlace: (tab: PanelTab.health, folded: true),
      });
    });

    test('what is written is what is read', () {
      final written = layout(left: [devices])
          .carriedToTab(
            processes,
            PanelTab.tracker,
            beside: backlog,
            before: true,
          )
          .resized(WindowSide.right, 333, windowWidth: 3000)
          .foldedRight()
          .showing(DashboardSection.alerts);
      final read = WindowLayout.decode(written.encode())!;
      expect(read.encode(), written.encode());
      expect(read.left, [devices]);
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        processes,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(read.rightWidth, 333);
      expect(read.rightShut, isTrue);
      expect(read.centre, DashboardSection.alerts);
      expect(read.arranged, isTrue);
    });

    test('the Explorer\'s open folders are kept by root', () {
      final open = layout()
          .withExplorerOpen('/dev/a', {'lib', '', 'docs'})
          .withExplorerOpen('/dev/b', {''});
      expect(open.explorerOpen, {
        '/dev/a': ['', 'docs', 'lib'],
        '/dev/b': [''],
      });
      expect(
        identical(open.withExplorerOpen('/dev/a', {'docs', 'lib', ''}), open),
        isTrue,
      );
      final read = WindowLayout.decode(open.encode())!;
      expect(read.explorerOpen, open.explorerOpen);
      expect(layout().toJson(), isNot(contains('explorer_open')));
      // A root not from the root of the disk is not read.
      final odd = WindowLayout.decode(
        jsonEncode({
          ...layout().toJson(),
          'explorer_open': {
            'here': [''],
            '/dev/c': ['lib', 3],
          },
        }),
      )!;
      expect(odd.explorerOpen, {
        '/dev/c': ['lib'],
      });
    });

    test('how changed pictures are shown is kept', () {
      expect(layout().pictureView, PictureView.diff);
      expect(layout().toJson(), isNot(contains('picture_view')));
      final read = WindowLayout.decode(
        layout().copyWith(pictureView: PictureView.curtain).encode(),
      )!;
      expect(read.pictureView, PictureView.curtain);
      // One of a later Saqlume.
      final odd = WindowLayout.decode(
        jsonEncode({...layout().toJson(), 'picture_view': 'hologram'}),
      )!;
      expect(odd.pictureView, PictureView.diff);
    });

    test("the width of a tab of changes' files is kept", () {
      expect(layout().toJson(), isNot(contains('changes_width')));
      final read = WindowLayout.decode(
        layout().copyWith(changesWidth: 412).withExplorerOpen('/dev/a', {
          'lib',
        }).encode(),
      )!;
      expect(read.changesWidth, 412);
      double of(Object? written) => WindowLayout.decode(
        jsonEncode({...layout().toJson(), 'changes_width': written}),
      )!.changesWidth;
      expect(of(5), WindowLayout.minChangesWidth);
      expect(of('wide'), WindowLayout.defaultChangesWidth);
    });

    test('the folded epics of each tracker are kept by project', () {
      final folded = layout()
          .withTrackerFolded('/dev/a', 3, folded: true)
          .withTrackerFolded('/dev/a', 1, folded: true)
          .withTrackerFolded('/dev/b', 2, folded: true);
      expect(folded.trackerFolded, {
        '/dev/a': {1, 3},
        '/dev/b': {2},
      });
      expect(folded.toJson()['tracker_folded'], {
        '/dev/a': [1, 3],
        '/dev/b': [2],
      });
      final read = WindowLayout.decode(folded.encode())!;
      expect(read.trackerFolded, folded.trackerFolded);
      expect(
        identical(folded.withTrackerFolded('/dev/a', 1, folded: true), folded),
        isTrue,
      );
      final opened = read
          .withTrackerFolded('/dev/b', 2, folded: false)
          .withTrackerFolded('/dev/a', 3, folded: false);
      expect(opened.trackerFolded, {
        '/dev/a': {1},
      });
      expect(layout().toJson(), isNot(contains('tracker_folded')));
      // What is not a number is not read.
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_folded': {
            '/dev/a': ['x', 4],
            '/dev/b': 'no',
          },
        }),
      )!;
      expect(odd.trackerFolded, {
        '/dev/a': {4},
      });
    });

    // An epic's «Closed · N», folded unless opened (task 168).
    test('the epics whose closed tasks are shown are kept by block', () {
      final shown = layout()
          .withTrackerGroupShown('/dev/a', 3, shown: true)
          .withTrackerGroupShown('/dev/a', 1, shown: true)
          .withTrackerGroupShown('/dev/a@archive', 2, shown: true);
      expect(shown.trackerGroupsShown, {
        '/dev/a': {1, 3},
        '/dev/a@archive': {2},
      });
      expect(shown.toJson()['tracker_closed_shown'], {
        '/dev/a': [1, 3],
        '/dev/a@archive': [2],
      });
      final read = WindowLayout.decode(shown.encode())!;
      expect(read.trackerGroupsShown, shown.trackerGroupsShown);
      expect(
        identical(shown.withTrackerGroupShown('/dev/a', 1, shown: true), shown),
        isTrue,
      );
      final hidden = read
          .withTrackerGroupShown('/dev/a@archive', 2, shown: false)
          .withTrackerGroupShown('/dev/a', 3, shown: false);
      expect(hidden.trackerGroupsShown, {
        '/dev/a': {1},
      });
      expect(
        hidden.trackerFolded,
        isEmpty,
        reason: 'the epics\' own folds apart',
      );
      expect(layout().toJson(), isNot(contains('tracker_closed_shown')));
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_closed_shown': {
            '/dev/a': ['x', 4],
            '/dev/b': 'no',
          },
        }),
      )!;
      expect(odd.trackerGroupsShown, {
        '/dev/a': {4},
      });
    });

    // An epic's «In progress · N», «Pending · N» and «Done · N», folded
    // unless opened (task 525); the last kept where it was.
    test('the groups of an epic shown are kept by block and group', () {
      WindowLayout turned(
        WindowLayout from,
        TrackerEpicGroup group,
        int epic, {
        required bool folded,
      }) => from.withTrackerGroupFolded('/dev/a', group, epic, folded: folded);

      var kept = layout();
      for (final epic in [3, 1]) {
        kept = turned(kept, TrackerEpicGroup.working, epic, folded: false);
      }
      kept = turned(kept, TrackerEpicGroup.pending, 3, folded: false);
      kept = turned(kept, TrackerEpicGroup.closed, 5, folded: false);
      expect(kept.trackerGroupsShown, {
        '/dev/a|working': {1, 3},
        '/dev/a|pending': {3},
        '/dev/a': {5},
      }, reason: 'the closed ones where they were kept before the groups');
      expect(kept.toJson()['tracker_closed_shown'], {
        '/dev/a|working': [1, 3],
        '/dev/a|pending': [3],
        '/dev/a': [5],
      });
      expect(
        WindowLayout.decode(kept.encode())!.trackerGroupsShown,
        kept.trackerGroupsShown,
      );
      expect(
        identical(
          turned(kept, TrackerEpicGroup.working, 1, folded: false),
          kept,
        ),
        isTrue,
      );
      final back = turned(
        turned(kept, TrackerEpicGroup.pending, 3, folded: true),
        TrackerEpicGroup.working,
        3,
        folded: true,
      );
      expect(back.trackerGroupsShown, {
        '/dev/a|working': {1},
        '/dev/a': {5},
      });
      // A file of before task 525: what it folded is folded all the same.
      final old = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_closed_shown': {
            '/dev/a': [4],
          },
          'tracker_groups_folded': {
            '/dev/a|open': [4],
          },
        }),
      )!;
      expect(old.trackerGroupsShown, {
        '/dev/a': {4},
      });
      expect(old.toJson(), isNot(contains('tracker_groups_folded')));
    });

    // The tabs of an epic's page (task 539): the ones left on the
    // conversation kept over a restart, the tasks, the first, not written.
    test('the epics left on their conversation are kept by project', () {
      expect(layout().trackerEpicTalkOf('/dev/a', 7), isFalse);
      final left = layout()
          .withTrackerEpicTalk('/dev/a', 7, talk: true)
          .withTrackerEpicTalk('/dev/a', 3, talk: true)
          .withTrackerEpicTalk('/dev/b', 7, talk: true);
      expect(left.trackerEpicTalkOf('/dev/a', 7), isTrue);
      expect(left.trackerEpicTalkOf('/dev/b', 3), isFalse);
      expect(left.toJson()['tracker_epic_talks'], {
        '/dev/a': [3, 7],
        '/dev/b': [7],
      });
      final read = WindowLayout.decode(left.encode())!;
      expect(read.trackerEpicTalks, left.trackerEpicTalks);
      expect(
        identical(read.withTrackerEpicTalk('/dev/a', 7, talk: true), read),
        isTrue,
      );
      final back = read
          .withTrackerEpicTalk('/dev/a', 7, talk: false)
          .withTrackerEpicTalk('/dev/a', 3, talk: false);
      expect(back.trackerEpicTalks, {
        '/dev/b': {7},
      });
      expect(layout().toJson(), isNot(contains('tracker_epic_talks')));
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_epic_talks': {
            '/dev/a': ['x', 4],
            '/dev/b': 'no',
          },
          // What the builds before kept: each epic's own view.
          'tracker_epic_views': {
            '/dev/a': {'4': 'line'},
          },
        }),
      )!;
      expect(odd.trackerEpicTalks, {
        '/dev/a': {4},
      });
      expect(odd.toJson(), isNot(contains('tracker_epic_views')));
    });

    // Till task 619 one `view` stood for «In progress» and the epics, and
    // `full` alone was written.
    test('a view of the builds before and one not known are none chosen', () {
      for (final view in ['line', 'odd', 'compact', null]) {
        final read = ProjectPageLayout.fromJson({'view': ?view});
        expect(read.isDefault, isTrue, reason: '$view');
        // In a Conversation «compact» and «line» are the owner's own turns.
        if (view == 'compact' || view == 'line') continue;
        final panes = SessionPanes.fromJson({'held_view': ?view});
        expect(panes.toJson(), isNot(contains('held_view')), reason: '$view');
        expect(panes.isDefault, isTrue, reason: '$view');
      }
      expect(
        ProjectPageLayout.fromJson(const {
          'working_view': 'odd',
          'epic_view': 'line',
          'epic_views': {'7': 'odd', 'x': 'line', '8': 3},
        }).isDefault,
        isTrue,
      );
      expect(
        ProjectPageLayout.fromJson(const {'epic_views': 'line'}).isDefault,
        isTrue,
      );
    });

    // No epic takes it: the settings would say nothing of any of them then.
    test('the one view of the builds before is chosen on «In progress», till '
        'chosen anew', () {
      final read = ProjectPageLayout.fromJson(const {'view': 'full'});
      expect(read.workingView, HeldView.full);
      expect(read.epicViews, isEmpty);
      expect(read.toJson(), {'working_view': 'full'});
      final chosen = ProjectPageLayout.fromJson(const {
        'view': 'full',
        'working_view': 'line',
      });
      expect(chosen.workingView, HeldView.line);
      expect(chosen.epicViews, isEmpty);
    });

    // «давай у эпиков запоминать для каждого» (the owner, 2026-12-29).
    test('each epic keeps the view chosen on it, the others the settings', () {
      final values = WindowValues.fromJson(const {
        'tracker.view_in_epic': 'full',
      })!;
      final page = const ProjectPageLayout()
          .withEpicView(12, HeldView.line)
          .withEpicView(7, HeldView.compact)
          .withEpicView(12, HeldView.full)
          .withEpicView(12, HeldView.line);
      expect(page.epicViewIn(values, 12), HeldView.line);
      expect(page.epicViewIn(values, 7), HeldView.compact);
      expect(page.epicViewIn(values, 8), HeldView.full);
      expect(page.workingView, isNull);
      expect(page.toJson(), {
        'epic_views': {'7': 'compact', '12': 'line'},
      });
      final read = ProjectPageLayout.fromJson(page.toJson());
      expect(read, page);
      expect(read.hashCode, page.hashCode);
      expect(page, isNot(page.withEpicView(7, HeldView.line)));
      expect(page, isNot(page.withEpicView(8, HeldView.full)));
    });

    test('a view chosen holds over the settings, and stays chosen where it is '
        'the same', () {
      final values = WindowValues.fromJson(const {
        'tracker.view_in_progress': 'line',
        'tracker.view_in_epic': 'full',
      })!;
      const start = ProjectPageLayout();
      expect(start.workingViewIn(const WindowValues()), HeldView.compact);
      expect(start.epicViewIn(const WindowValues(), 7), HeldView.compact);
      expect(start.workingViewIn(values), HeldView.line);
      expect(start.epicViewIn(values, 7), HeldView.full);
      final chosen = start.copyWith(workingView: HeldView.compact);
      expect(chosen.isDefault, isFalse);
      expect(ProjectPageLayout.fromJson(chosen.toJson()), chosen);
      expect(chosen.workingViewIn(values), HeldView.compact);
      expect(chosen.epicViewIn(values, 7), HeldView.full);
    });

    test('the page of each project is kept as it was left (task 532)', () {
      const working = ProjectPageLayout(
        tab: ProjectPageTab.working,
        workingView: HeldView.full,
        epicViews: {7: HeldView.line, 3: HeldView.full},
        doneFolded: true,
      );
      final left = layout()
          .withProjectPage(
            '/dev/a',
            working
                .withFolded(TrackerEpicGroup.pending, 7, folded: true)
                .withFolded(TrackerEpicGroup.pending, 3, folded: true)
                .withFolded(TrackerEpicGroup.working, 3, folded: true)
                .withFolded(TrackerEpicGroup.closed, 7, folded: true),
          )
          .withProjectPage(
            '/dev/b',
            const ProjectPageLayout(tab: ProjectPageTab.analytics),
          );
      expect(left.toJson()['project_pages'], {
        '/dev/a': {
          'tab': 'working',
          'working_view': 'full',
          'epic_views': {'3': 'full', '7': 'line'},
          'folded': {
            'working': [3],
            'pending': [3, 7],
            'closed': [7],
          },
          'done_folded': true,
        },
        '/dev/b': {'tab': 'analytics'},
      });
      final read = WindowLayout.decode(left.encode())!;
      expect(read.projectPages, left.projectPages);
      expect(read.projectPageOf('/dev/c'), const ProjectPageLayout());
      final page = read.projectPageOf('/dev/a');
      expect(page.isFolded(TrackerEpicGroup.working, 3), isTrue);
      expect(page.isFolded(TrackerEpicGroup.working, 7), isFalse);
      expect(page.isFolded(TrackerEpicGroup.pending, 3), isTrue);
      expect(page.isFolded(TrackerEpicGroup.closed, 3), isFalse);
      expect(identical(read.withProjectPage('/dev/a', page), read), isTrue);
    });

    test('a page as it starts is not written', () {
      final back = layout()
          .withProjectPage(
            '/dev/a',
            const ProjectPageLayout(tab: ProjectPageTab.working),
          )
          .withProjectPage('/dev/a', const ProjectPageLayout());
      expect(back.toJson(), isNot(contains('project_pages')));
      const start = ProjectPageLayout();
      expect(
        start
            .withFolded(TrackerEpicGroup.closed, 7, folded: true)
            .withFolded(TrackerEpicGroup.closed, 7, folded: false)
            .isDefault,
        isTrue,
      );
    });

    test('of a page only what this build knows is read', () {
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'project_pages': {
            '/dev/a': {
              'tab': 'later',
              'view': 'odd',
              'folded': {
                'working': [1],
                'pending': ['x', 4],
                'closed': 'no',
                'later': [2],
              },
            },
            '/dev/b': 'no',
            '/dev/c': {'tab': 'later'},
          },
        }),
      )!;
      expect(odd.projectPages, {
        '/dev/a': const ProjectPageLayout(
          folded: {
            TrackerEpicGroup.working: {1},
            TrackerEpicGroup.pending: {4},
          },
        ),
      });
    });

    test('the kinds each tracker hides are kept by project (task 76)', () {
      final hidden = layout()
          .withTrackerTypeHidden('/dev/a', TrackerTypeKey.debt, hidden: true)
          .withTrackerTypeHidden('/dev/a', TrackerTypeKey.bug, hidden: true)
          .withTrackerTypeHidden(
            '/dev/b',
            TrackerTypeKey.feature,
            hidden: true,
          );
      expect(hidden.trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug, TrackerTypeKey.debt},
        '/dev/b': {TrackerTypeKey.feature},
      });
      expect(hidden.toJson()['tracker_hidden_types'], {
        '/dev/a': ['bug', 'debt'],
        '/dev/b': ['feature'],
      });
      final read = WindowLayout.decode(hidden.encode())!;
      expect(read.trackerHiddenTypes, hidden.trackerHiddenTypes);
      expect(
        identical(
          hidden.withTrackerTypeHidden(
            '/dev/a',
            TrackerTypeKey.bug,
            hidden: true,
          ),
          hidden,
        ),
        isTrue,
      );
      final shown = read
          .withTrackerTypeHidden(
            '/dev/b',
            TrackerTypeKey.feature,
            hidden: false,
          )
          .withTrackerTypeHidden('/dev/a', TrackerTypeKey.debt, hidden: false);
      expect(shown.trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug},
      });
      expect(layout().toJson(), isNot(contains('tracker_hidden_types')));
      // A kind of no key's shape is not read.
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_hidden_types': {
            '/dev/a': ['Idea!', 'bug', 4],
            '/dev/b': 'no',
            '/dev/c': ['Idea!'],
          },
        }),
      )!;
      expect(odd.trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug},
      });
    });

    test("a hidden type of a project's own outlives its write and its read, "
        'whether the project has it now or not (task 424)', () {
      final post = TrackerTypeKey.fromWire('post')!;
      final shot = TrackerTypeKey.fromWire('shot')!;
      final hidden = layout()
          .withTrackerTypeHidden('/dev/a', shot, hidden: true)
          .withTrackerTypeHidden('/dev/a', null, hidden: true)
          .withTrackerTypeHidden('/dev/a', post, hidden: true)
          .withTrackerTypeHidden('/dev/a', TrackerTypeKey.debt, hidden: true)
          .withTrackerTypeHidden(
            '/dev/a',
            TrackerTypeKey.feature,
            hidden: true,
          );
      // The standard ones in their order, a project's own by their keys.
      expect(hidden.toJson()['tracker_hidden_types'], {
        '/dev/a': ['feature', 'debt', 'post', 'shot', 'none'],
      });
      final read = WindowLayout.decode(hidden.encode())!;
      expect(read.trackerHiddenTypes, {
        '/dev/a': {
          TrackerTypeKey.feature,
          TrackerTypeKey.debt,
          post,
          shot,
          null,
        },
      });
      expect(
        read
            .withTrackerTypeHidden('/dev/a', post, hidden: false)
            .trackerHiddenTypes['/dev/a'],
        {TrackerTypeKey.feature, TrackerTypeKey.debt, shot, null},
      );
      final odd = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_hidden_types': {
            '/dev/a': ['post', 'Post!', 'none'],
            '/dev/b': ['Post!'],
          },
        }),
      )!;
      expect(odd.trackerHiddenTypes, {
        '/dev/a': {post, null},
      });
    });

    test('each block keeps its kinds by its key (tasks 82 and 125)', () {
      final deferred = TrackerShelf.deferred.keyOf('/dev/a');
      final chosen = layout()
          .withTrackerTypeHidden('/dev/a', null, hidden: true)
          .withTrackerTypeHidden('/dev/a', TrackerTypeKey.bug, hidden: true)
          .withTrackerTypeHidden(deferred, TrackerTypeKey.debt, hidden: true);
      expect(chosen.trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug, null},
        '/dev/a@deferred': {TrackerTypeKey.debt},
      });
      expect(chosen.toJson()['tracker_hidden_types'], {
        '/dev/a': ['bug', 'none'],
        '/dev/a@deferred': ['debt'],
      });
      final read = WindowLayout.decode(chosen.encode())!;
      expect(read.trackerHiddenTypes, chosen.trackerHiddenTypes);
      // The cross of one block clears that block only.
      expect(read.withTrackerFilterUsual(deferred).trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug, null},
      });
    });

    // The periods each block hides by a date field (task 425).
    test('hidden periods survive a write and a read', () {
      const before = TrackerDatePeriod.before;
      const none = TrackerDatePeriod.none;
      const later = TrackerDatePeriod.later;
      final deferred = TrackerShelf.deferred.keyOf('/dev/a');
      expect(layout().trackerHiddenPeriods, isEmpty);
      expect(layout().toJson(), isNot(contains('tracker_hidden_periods')));
      final chosen = layout()
          .withTrackerPeriodHidden('/dev/a', 'day', none, hidden: true)
          .withTrackerPeriodHidden('/dev/a', 'day', before, hidden: true)
          .withTrackerPeriodHidden(
            '/dev/a',
            'linkedin-day',
            later,
            hidden: true,
          )
          .withTrackerPeriodHidden(deferred, 'day', later, hidden: true);
      expect(chosen.trackerHiddenPeriods, {
        '/dev/a': {
          'day': {before, none},
          'linkedin-day': {later},
        },
        '/dev/a@deferred': {
          'day': {later},
        },
      });
      expect(chosen.toJson()['tracker_hidden_periods'], {
        '/dev/a': {
          'day': ['before', 'none'],
          'linkedin-day': ['later'],
        },
        '/dev/a@deferred': {
          'day': ['later'],
        },
      }, reason: 'in their order');
      final read = WindowLayout.decode(chosen.encode())!;
      expect(read.trackerHiddenPeriods, chosen.trackerHiddenPeriods);
      expect(
        read
            .withTrackerPeriodHidden(
              '/dev/a',
              'linkedin-day',
              later,
              hidden: false,
            )
            .trackerHiddenPeriods['/dev/a'],
        {
          'day': {before, none},
        },
        reason: 'a field with none hidden is dropped',
      );
      expect(
        identical(
          read.withTrackerPeriodHidden('/dev/a', 'day', none, hidden: true),
          read,
        ),
        isTrue,
        reason: 'hidden already',
      );
      // The cross of one block clears its kinds and its periods.
      final usual = read
          .withTrackerTypeHidden(deferred, TrackerTypeKey.bug, hidden: true)
          .withTrackerFilterUsual(deferred);
      expect(usual.trackerHiddenPeriods, {
        '/dev/a': {
          'day': {before, none},
          'linkedin-day': {later},
        },
      });
      expect(usual.trackerHiddenTypes, isEmpty);
      expect(
        WindowLayout.decode(
          jsonEncode({
            'left': [],
            'tracker_hidden_periods': {
              '/dev/a': {
                'day': ['before', 'someday', 4],
                'Day!': ['later'],
                'empty': <Object?>[],
              },
              '/dev/b': ['before'],
            },
          }),
        )!.trackerHiddenPeriods,
        {
          '/dev/a': {
            'day': {before},
          },
        },
        reason: 'a word or a key of another shape is not read',
      );
    });

    test("an old layout's hidden kinds read as before, its statuses dropped "
        '(tasks 82 and 125)', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_hidden_types': {
            '/dev/a': ['bug', 'debt'],
          },
          'tracker_shown_statuses': {
            '/dev/a': ['open', 'archived'],
          },
        }),
      )!;
      expect(read.trackerHiddenTypes, {
        '/dev/a': {TrackerTypeKey.bug, TrackerTypeKey.debt},
      });
      expect(read.toJson(), isNot(contains('tracker_shown_statuses')));
    });

    // The panel shows only open work (task 14 of the tracker archive's
    // plan): the switch of the closed tasks went, and what it kept is read
    // and dropped.
    test('the old switch of the closed tasks is read and dropped', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'tracker_closed_shown': ['/a'],
          'tracker_folded': {
            '/a': [3],
          },
        }),
      )!;
      expect(read.trackerFolded, {
        '/a': {3},
      });
      expect(read.toJson(), isNot(contains('tracker_closed_shown')));
    });

    /// «View → Animation», by the owner's word of 2026-10-24: on until he
    /// turns it off, and off from then on, whatever else changes.
    test('the signs move until stilled, and stay as they were left', () {
      expect(layout().signsMove, isTrue);
      final still = layout().withSignsMove(false);
      expect(still.signsMove, isFalse);
      expect(still.arranged, layout().arranged);
      expect(WindowLayout.decode(still.encode())!.signsMove, isFalse);
      expect(WindowLayout.decode(layout().encode())!.signsMove, isTrue);
      // A layout written before the item had none to say.
      expect(WindowLayout.decode(jsonEncode({'left': []}))!.signsMove, isTrue);
      final changed = still
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .seeded(null);
      expect(changed.signsMove, isFalse);
    });

    test('the states of requests show until turned off, and stay as they '
        'were left', () {
      expect(layout().reviewsShown, isTrue);
      final off = layout().withReviewsShown(false);
      expect(WindowLayout.decode(off.encode())!.reviewsShown, isFalse);
      expect(WindowLayout.decode(layout().encode())!.reviewsShown, isTrue);
      expect(
        WindowLayout.decode(jsonEncode({'left': []}))!.reviewsShown,
        isTrue,
      );
      expect(off.foldedRight().seeded(null).reviewsShown, isFalse);
    });

    test('the sign style survives a round trip, and an unknown one reads as '
        'robots', () {
      expect(layout().signStyle, SignStyle.robots);
      final cups = layout().withSignStyle(SignStyle.cups);
      expect(WindowLayout.decode(cups.encode())!.signStyle, SignStyle.cups);
      expect(cups.toJson()['sign_style'], 'cups');
      expect(
        WindowLayout.decode(jsonEncode({'left': []}))!.signStyle,
        SignStyle.robots,
      );
      final odd = WindowLayout.decode(
        jsonEncode({
          ...layout().toJson(),
          'sign_style': 'teapots',
          'right_width': 333,
        }),
      )!;
      expect(odd.signStyle, SignStyle.robots);
      expect(odd.rightWidth, 333);
      final changed = cups
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .withSignsMove(false)
          .withCodeEditor('vscode')
          .seeded(null);
      expect(changed.signStyle, SignStyle.cups);
    });

    /// «сразу, через 1, 2, 3 сек» (the owner's task 317): three seconds
    /// until he chooses, his choice kept through a launch and every other
    /// change, a time no build offers read as three.
    test('the send delay survives a round trip, and an odd one reads as '
        'three seconds', () {
      expect(layout().sendDelay, heldSendDelay);
      final now = layout().withSendDelay(Duration.zero);
      expect(WindowLayout.decode(now.encode())!.sendDelay, Duration.zero);
      expect(now.toJson()['send_delay_ms'], 0);
      expect(
        WindowLayout.decode(jsonEncode({'left': []}))!.sendDelay,
        heldSendDelay,
      );
      for (final odd in [-1, 10001, '1000', 1.5]) {
        final read = WindowLayout.decode(
          jsonEncode({
            ...layout().toJson(),
            'send_delay_ms': odd,
            'right_width': 333,
          }),
        )!;
        expect(read.sendDelay, heldSendDelay, reason: '$odd');
        expect(read.rightWidth, 333, reason: '$odd');
      }
      final changed = layout()
          .withSendDelay(const Duration(seconds: 1))
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .withSignStyle(SignStyle.cups)
          .withCodeEditor('vscode')
          .seeded(null);
      expect(changed.sendDelay, const Duration(seconds: 1));
    });

    /// Task 355: kept from the start, a layout of before it too; turned
    /// off, off through a launch and every other change.
    test("the journal of the owner's actions is on until turned off, and "
        'stays off', () {
      expect(layout().actionLog, isTrue);
      expect(WindowLayout.decode(jsonEncode({'left': []}))!.actionLog, isTrue);
      final off = layout().withActionLog(false);
      expect(WindowLayout.decode(off.encode())!.actionLog, isFalse);
      final changed = off
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .withSignStyle(SignStyle.cups)
          .withCodeEditor('vscode')
          .withConsoleFont('Menlo')
          .withConsoleWeight(500)
          .withConsoleBold(800)
          .seeded(null);
      expect(changed.actionLog, isFalse);
      expect(changed.withActionLog(true).actionLog, isTrue);
    });

    /// The heading over a session's words as the owner set it in the
    /// settings, on 2026-11-07: «нужны настройки этой линии со всеми
    /// возможными параметрами». It stays whatever else changes.
    test('the session heading survives a round trip and every other '
        'change', () {
      expect(layout().sessionHeading.shown, SessionHeadingPart.values);
      final set = layout().withSessionHeading(
        SessionHeading.initial
            .withShown(SessionHeadingPart.process, false)
            .moved(3, up: true)
            .withExactTimes(true)
            .withLimitPace(false),
      );
      final read = WindowLayout.decode(set.encode())!.sessionHeading;
      expect(read.parts, set.sessionHeading.parts);
      expect(read.exactTimes, isTrue);
      expect(read.limitPace, isFalse);
      expect(
        WindowLayout.decode(jsonEncode({'left': []}))!.sessionHeading.shown,
        SessionHeadingPart.values,
      );
      final changed = set
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .withSignsMove(false)
          .withCodeEditor('vscode')
          .seeded(null);
      expect(changed.sessionHeading.parts, set.sessionHeading.parts);
      expect(changed.sessionHeading.exactTimes, isTrue);
      expect(changed.sessionHeading.limitPace, isFalse);
    });

    /// «настройки сделай сразу в контекстном меню (только показать/убрать)»
    /// (the owner, 2026-11-11): every item at the status bar's end is shown
    /// until the owner takes it off, a store written before them included,
    /// and each keeps the rest of the line as it was. The processor and the
    /// heat a store of the first wave hid stay hidden.
    test('the status bar\'s items stay as the owner set them', () {
      final before = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'session_heading': {'parts': [], 'exact_times': true},
        }),
      )!.sessionHeading;
      for (final item in StatusBarItem.values) {
        expect(before.shows(item), isTrue, reason: item.name);
      }
      expect(before.exactTimes, isTrue);
      expect(before.limitPace, isTrue, reason: 'a store from before it');

      final first = WindowLayout.decode(
        jsonEncode({
          'left': [],
          'session_heading': {'parts': [], 'processor': false, 'heat': false},
        }),
      )!.sessionHeading;
      expect(first.shows(StatusBarItem.processor), isFalse);
      expect(first.shows(StatusBarItem.heat), isFalse);
      expect(first.shows(StatusBarItem.memory), isTrue);

      final hidden = SessionHeading.initial
          .withShown(SessionHeadingPart.folder, false)
          .withItem(StatusBarItem.processor, false)
          .withItem(StatusBarItem.incidents, false);
      expect(hidden.shows(StatusBarItem.heat), isTrue);
      expect(hidden.shown, isNot(contains(SessionHeadingPart.folder)));
      final read = WindowLayout.decode(
        layout()
            .withSessionHeading(hidden.withItem(StatusBarItem.heat, false))
            .encode(),
      )!.sessionHeading;
      expect(read.shownItems, [
        for (final item in StatusBarItem.values)
          if (item != StatusBarItem.processor &&
              item != StatusBarItem.incidents &&
              item != StatusBarItem.heat)
            item,
      ]);
      expect(read.parts, hidden.parts);
      expect(read.withItem(StatusBarItem.heat, true).items, hidden.items);
      // The other changes keep the items as they were.
      final moved = read.moved(0, up: false).withExactTimes(true);
      expect(moved.items, read.items);
      expect(
        moved.withShown(SessionHeadingPart.state, false).items,
        read.items,
      );
    });

    /// Task 565: they stand in the order the owner asked for, one it does not
    /// name at its own place, and a store from before there was an order as
    /// they stood then.
    test('the status bar\'s items keep the owner\'s order', () {
      SessionHeading stored(Map<String, Object?> heading) =>
          WindowLayout.decode(
            jsonEncode({'left': [], 'session_heading': heading}),
          )!.sessionHeading;
      expect(
        stored({
          'hidden_items': ['sleep', 'helper', 'of_a_later_build'],
        }).items,
        [
          for (final item in StatusBarItem.values)
            (
              item: item,
              shown:
                  item != StatusBarItem.sleep && item != StatusBarItem.helper,
            ),
        ],
      );
      final asked = stored({
        'items': [
          {'item': 'memory', 'shown': true},
          {'item': 'of_a_later_build', 'shown': true},
          {'item': 'trackerSaving', 'shown': false},
          {'item': 'memory', 'shown': false},
        ],
      });
      expect(asked.items.take(3), [
        (item: StatusBarItem.memory, shown: true),
        (item: StatusBarItem.limits, shown: true),
        (item: StatusBarItem.codexLimits, shown: true),
      ]);
      expect(asked.items, hasLength(StatusBarItem.values.length));
      expect(asked.shows(StatusBarItem.trackerSaving), isFalse);
      expect(
        WindowLayout.decode(layout().withSessionHeading(asked).encode())!
            .sessionHeading
            .items,
        asked.items,
      );
    });

    /// The logins taken off are kept, so a new one stands.
    test('a login\'s limits are off by its name, the shared one apart from '
        '.claude-shared', () {
      final hidden = SessionHeading.initial
          .withAccount(null, false)
          .withAccount('c1', false)
          .withAccount('c1', false);
      expect(hidden.hiddenAccounts, ['/shared', 'c1']);
      expect(hidden.showsAccount(null), isFalse);
      expect(hidden.showsAccount('shared'), isTrue);
      expect(hidden.showsAccount('c9'), isTrue);
      final read = WindowLayout.decode(
        layout().withSessionHeading(hidden).encode(),
      )!.sessionHeading;
      expect(read.hiddenAccounts, hidden.hiddenAccounts);
      expect(read.withExactTimes(true).hiddenAccounts, hidden.hiddenAccounts);
      expect(read.withAccount('c1', true).hiddenAccounts, ['/shared']);
    });

    /// `docs/records/2026-10-24-open-in-editor-design.md`: the editor
    /// «Remember the choice» picked stays whatever else changes, and is taken
    /// back by Settings.
    test('the console weight stays until taken back', () {
      expect(layout().consoleWeight, isNull);
      final chosen = layout().withConsoleWeight(300);
      expect(chosen.consoleWeight, 300);
      expect(chosen.withConsoleFont('Menlo').consoleWeight, 300);
      expect(chosen.withSignsMove(false).consoleWeight, 300);
      expect(WindowLayout.decode(chosen.encode())!.consoleWeight, 300);
      expect(jsonEncode(layout().toJson()), isNot(contains('console_weight')));
      expect(chosen.withConsoleWeight(null).consoleWeight, isNull);
      for (final odd in [250, 0, 1000, 'bold']) {
        expect(
          WindowLayout.decode(jsonEncode({'left': [], 'console_weight': odd}))!
              .consoleWeight,
          isNull,
        );
      }
    });

    test('the bold weight stays until taken back', () {
      expect(layout().consoleBold, isNull);
      final chosen = layout().withConsoleBold(800);
      expect(chosen.consoleBold, 800);
      expect(chosen.withConsoleFont('Menlo').consoleBold, 800);
      expect(chosen.withConsoleWeight(300).consoleBold, 800);
      expect(
        chosen.withConsoleBold(800).withConsoleWeight(300).consoleWeight,
        300,
      );
      expect(chosen.withSignsMove(false).consoleBold, 800);
      expect(WindowLayout.decode(chosen.encode())!.consoleBold, 800);
      expect(jsonEncode(layout().toJson()), isNot(contains('console_bold')));
      expect(chosen.withConsoleBold(null).consoleBold, isNull);
      for (final odd in [250, 0, 1000, 'bold']) {
        expect(
          WindowLayout.decode(jsonEncode({'left': [], 'console_bold': odd}))!
              .consoleBold,
          isNull,
        );
      }
    });

    test('the console font stays until taken back', () {
      expect(layout().consoleFont, isNull);
      final chosen = layout().withConsoleFont('JetBrains Mono');
      expect(chosen.consoleFont, 'JetBrains Mono');
      expect(chosen.withCodeEditor('cursor').consoleFont, 'JetBrains Mono');
      expect(chosen.withSignsMove(false).consoleFont, 'JetBrains Mono');
      expect(
        WindowLayout.decode(chosen.encode())!.consoleFont,
        'JetBrains Mono',
      );
      expect(jsonEncode(layout().toJson()), isNot(contains('console_font')));
      expect(chosen.withConsoleFont(null).consoleFont, isNull);
      expect(
        WindowLayout.decode(jsonEncode({'left': [], 'console_font': 7}))!
            .consoleFont,
        isNull,
      );
    });

    test('the remembered code editor stays until taken back', () {
      expect(layout().codeEditor, isNull);
      final chosen = layout().withCodeEditor('cursor');
      expect(chosen.codeEditor, 'cursor');
      expect(chosen.arranged, layout().arranged);
      expect(WindowLayout.decode(chosen.encode())!.codeEditor, 'cursor');
      expect(WindowLayout.decode(layout().encode())!.codeEditor, isNull);
      expect(
        WindowLayout.decode(jsonEncode({'left': [], 'code_editor': 7}))!
            .codeEditor,
        isNull,
      );
      final changed = chosen
          .withSignsMove(false)
          .foldedRight()
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .seeded(null);
      expect(changed.codeEditor, 'cursor');
      expect(changed.withCodeEditor(null).codeEditor, isNull);
    });

    test('todo choices survive a round trip', () {
      final layout = WindowLayout.decode(
        '{"todo_files":{"/p":"/p/todo.md","/q":null}}',
      )!;
      final back = WindowLayout.decode(layout.encode())!;
      expect(back.todoFiles, {'/p': '/p/todo.md', '/q': null});
    });

    test('a layout of before reads as no files', () {
      expect(WindowLayout.decode('{}')!.todoFiles, isEmpty);
    });

    /// The owner's word of 2026-11-02, «почему-то меняется ширина Проекта»,
    /// and of 2026-10-31, «блок ToDo в консоли снизу убери»: the tasks'
    /// places, shares and widths of before are gone with the console's
    /// panel, and the Tracker tab is as wide as the panel.
    test('the tasks\' old place, shares and width are not written again', () {
      final written = WindowLayout.decode(
        jsonEncode({
          'todo_place': 'bottom',
          'todo_share_bottom': 0.5,
          'todo_share_right': 0.4,
          'todo_width_right': 400,
        }),
      )!.toJson();
      for (final old in [
        'todo_place',
        'todo_share_bottom',
        'todo_share_right',
        'todo_width_right',
      ]) {
        expect(written, isNot(contains(old)), reason: old);
      }
    });

    test('malformed stored todo choices fall back to the defaults', () {
      for (final json in [
        '{"todo_files":5,"todo_place":7,"todo_share_bottom":"x",'
            '"todo_width_right":null,"todo_done_open":"yes"}',
        '{"todo_files":[1],"todo_place":"sideways","todo_share_bottom":[]}',
        '{"todo_files":{"/p":3,"/q":null},"todo_width_right":{}}',
      ]) {
        final back = WindowLayout.decode(json)!;
        expect(back.todoFiles.containsKey('/p'), isFalse, reason: json);
      }
    });

    test('the todo files cannot be changed from outside', () {
      final layout = WindowLayout.decode('{"todo_files":{"/p":"/p/t.md"}}')!;
      expect(() => layout.todoFiles['/x'] = null, throwsUnsupportedError);
      expect(
        () => WindowLayout.decode(layout.encode())!.todoFiles['/x'] = null,
        throwsUnsupportedError,
      );
    });

    test('another change keeps the todo choices', () {
      final layout = WindowLayout.decode('{"todo_files":{"/p":"/p/t.md"}}')!;
      final changed = layout
          .withSignsMove(false)
          .withCodeEditor('x')
          .showing(DashboardSection.alerts)
          .withTerminals(const [
            (id: 'a1b2c3d4', folder: '/tmp', routine: null),
          ])
          .foldedRight()
          .seeded(null);
      expect(changed.todoFiles, {'/p': '/p/t.md'});
    });

    test('a stored layout without the block gets it in its home tab', () {
      final read = WindowLayout.decode('{"right":["charts"]}')!;
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(read.blocksOf(PanelTab.health), [
        alerts,
        charts,
        processes,
        devices,
      ]);
    });

    test('a layout written before the console had a panel moves the tasks '
        'to their tab from wherever they stood, hidden or not', () {
      for (final json in [
        '{"left":["todo"],"right":["charts"]}',
        '{"right":["charts","todo","alerts"],"hidden":["todo"]}',
      ]) {
        final read = WindowLayout.decode(json)!;
        expect(read.tabOf(backlog), PanelTab.tracker, reason: json);
        expect(read.left, isNot(contains(backlog)), reason: json);
      }
    });

    test('the console\'s panel of a stored layout is spread over the tabs, '
        'and the left keeps what it held', () {
      final read = WindowLayout.decode(
        '{"left":["todo"],"right":["charts"],"console":["devices"]}',
      )!;
      expect(read.left, [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(read.blocksOf(PanelTab.health), [
        alerts,
        charts,
        devices,
        processes,
      ]);
      expect(read.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(read.blocksOf(PanelTab.tracker), isEmpty);
      expect(WindowLayout.decode(read.encode())!.encode(), read.encode());
      final empty = WindowLayout.decode(
        '{"right":["charts","todo"],"console":[]}',
      )!;
      expect(empty.blocksOf(PanelTab.health), [
        alerts,
        charts,
        processes,
        devices,
      ]);
      expect(empty.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(empty.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    // «состояние окон История и Сводка сохранять для каждой сессии
    // отдельно» (TODO.md, the owner's, 2026-11-17).
    group('each row keeps its own History', () {
      const a = 'job:975e0f1b';
      const b = 'terminal:t0000abcd';

      test('a row with none has its tab not shown', () {
        final layout = WindowLayout.initial.withHistoryDrawer(
          const HistoryDrawerPlace(full: true),
        );
        expect(layout.historyDrawerOf(a).full, isFalse);
        expect(layout.historyDrawerOf(null).full, isTrue);
      });

      // The summary has no fold of its own: «сводка отдельно не прячется!
      // при показе беседы она есть всегда» (the owner, 2026-11-28). A fold
      // written before is read as none and not written again, and a row
      // that had nothing else is not kept.
      test('a fold of the summary written before is let go', () {
        final read = WindowLayout.decode(
          '{"summary_folded": false, "session_panes": '
          '{"$a": {"history_full": true, "summary_folded": true}, '
          '"$b": {"summary_folded": true}}}',
        )!;
        expect(read.sessionPanes, {a: const SessionPanes(historyFull: true)});
        expect(read.encode(), isNot(contains('summary_folded')));
      });

      test("one row's tab leaves the others' alone", () {
        final layout = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true),
        );
        expect(layout.historyDrawerOf(a).full, isTrue);
        expect(layout.historyDrawerOf(b).full, isFalse);
        expect(layout.historyDrawer.full, isFalse);
      });

      // «высоту Истории и фильтр тоже храни для каждой сессии» (the owner,
      // 2026-11-17).
      test("each row's History has its own tab and filter", () {
        final first = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        );
        // As History sends it: b's own, filtered.
        final layout = first.withHistoryDrawerOf(
          b,
          first.historyDrawerOf(b).copyWith(filter: HistoryFilter.prompts),
        );
        final (ofA, ofB) = (
          layout.historyDrawerOf(a),
          layout.historyDrawerOf(b),
        );
        expect((ofA.full, ofA.filter), (true, HistoryFilter.tasks));
        expect((ofB.full, ofB.filter), (false, HistoryFilter.prompts));
      });

      // «новая сессия пусть берёт высоту и фильтр по умолчанию, а не
      // последние» (the owner, 2026-11-17).
      test('a row with no History of its own starts at the defaults', () {
        final layout = WindowLayout.initial
            .withHistoryDrawer(
              const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
            )
            .withHistoryDrawerOf(
              a,
              const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
            );
        final fresh = layout.historyDrawerOf(b);
        expect((fresh.full, fresh.filter), (false, HistoryFilter.all));
        // Nor does a row's change reach the window's own.
        expect(layout.historyDrawerOf(null).filter, HistoryFilter.tasks);
        expect(layout.sessionPanes.keys, [a]);
      });

      // «Всё» is what a row with none reads, and is written as none. Its
      // console the owner went back to is kept: another setting would open it
      // on its Conversation (task 565).
      test('a row back on its console is kept, one back on «All» is not', () {
        final shown = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        );
        final back = shown.withHistoryDrawerOf(
          a,
          shown
              .historyDrawerOf(a)
              .copyWith(full: false, filter: HistoryFilter.all),
        );
        expect(back.sessionPanes, {a: const SessionPanes(historyFull: false)});
        final read = WindowLayout.decode(back.encode())!;
        expect(read.sessionPanes, back.sessionPanes);
        final prompts = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(filter: HistoryFilter.prompts),
        );
        expect(prompts.sessionPanes[a]!.historyFull, isNull);
        expect(
          prompts
              .withHistoryDrawerOf(a, const HistoryDrawerPlace())
              .sessionPanes,
          isEmpty,
        );
        // Its tab shown on «Всё» is kept, «Всё» written as none.
        final onAll = back.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true),
        );
        expect(onAll.sessionPanes, {a: const SessionPanes(historyFull: true)});
      });

      test('they survive every change and a write', () {
        final kept = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        );
        for (final next in [
          kept,
          kept.showing(DashboardSection.alerts),
          kept.withTerminals(const []),
          kept.withCodeEditor('x'),
          kept.seeded(null),
        ]) {
          final read = WindowLayout.decode(next.encode())!;
          expect(read.sessionPanes, {
            a: const SessionPanes(
              historyFull: true,
              historyFilter: HistoryFilter.tasks,
            ),
          });
        }
      });

      // «убери Беседу из Консоли» (the owner, 2026-12-04): a build before
      // kept History's drawer under the console, open or not, at its share
      // or its lines, the summary alone, put away from over the whole
      // agent. Read as nothing, and not written again; a row that had
      // nothing else is not kept. So when the owner was last told what
      // History is, and whether to tell again, till «Беседу хранить всегда
      // на диске» (the owner's task 296, 2026-12-13).
      test('what a build before wrote of the drawer under the console is '
          'read as nothing', () {
        final read = WindowLayout.decode(
          '{"history_drawer": {"open": true, "share": 0.5, "lines": 12, '
          '"bare": true, "kept_full": true, "full": true, '
          '"asked_at": "2026-11-12T10:00:00.000Z", '
          '"ask_no_more": true}, "session_panes": '
          '{"$a": {"history_open": true, "history_share": 0.4, '
          '"history_lines": 17, "history_bare": true, '
          '"history_kept_full": true, "history_filter": "tasks"}, '
          '"$b": {"history_open": true, "history_share": 0.3}}}',
        )!;
        expect(read.sessionPanes, {
          a: const SessionPanes(historyFilter: HistoryFilter.tasks),
        });
        expect(read.historyDrawer, const HistoryDrawerPlace(full: true));
        final written = read.encode();
        for (final gone in ['open', 'share', 'lines', 'bare', 'kept_full']) {
          expect(written, isNot(contains('"$gone"')), reason: gone);
          expect(written, isNot(contains('"history_$gone"')), reason: gone);
        }
        for (final gone in ['asked_at', 'ask_no_more']) {
          expect(written, isNot(contains('"$gone"')), reason: gone);
        }
      });

      // «Сводка» a build before 2026-11-28 wrote as a row's filter.
      test('the filter «Сводка» written before is «Всё»', () {
        final read = WindowLayout.decode(
          '{"session_panes": {"$a": {"history_full": true, '
          '"history_filter": "summary"}}}',
        )!;
        expect(read.sessionPanes, {a: const SessionPanes(historyFull: true)});
        expect(read.historyDrawerOf(a).filter, HistoryFilter.all);
        expect(read.encode(), isNot(contains('"summary"')));
      });

      // «автоматических переключений не надо» (the owner's task 74,
      // 2026-12-03): when a way took a row down from over the whole agent,
      // which a build before kept to go back there, is read as nothing.
      test('a return over the whole agent a build before kept is let go', () {
        final layout = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true),
        );
        final written = layout.encode().replaceFirst(
          '"history_full":true',
          '"history_full":true,'
              '"history_full_after":"2026-11-27T18:00:00.000Z"',
        );
        expect(written, contains('history_full_after'));
        final read = WindowLayout.decode(written)!;
        expect(read.historyDrawerOf(a), const HistoryDrawerPlace(full: true));
        expect(read.encode(), isNot(contains('full_after')));
      });

      test('what is read wrong is dropped', () {
        final read = WindowLayout.decode(
          '{"session_panes": {"nonsense": {"history_full": true}, '
          '"job:975e0f1b": {}, "terminal:t0000abcd": 3, '
          '"job:cccccccc": {"history_full": "yes", '
          '"history_filter": "nonsense"}, '
          '"thread:019a0000-0000-7000-8000-000000000000": '
          '{"summary_folded": false, "history_full": true, '
          '"history_filter": "nonsense"}}}',
        )!;
        expect(read.sessionPanes, {
          'thread:019a0000-0000-7000-8000-000000000000': const SessionPanes(
            historyFull: true,
          ),
        });
      });

      test('the rows that are gone take theirs with them', () {
        final layout = WindowLayout.initial
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true))
            .withHistoryDrawerOf(
              b,
              const HistoryDrawerPlace(filter: HistoryFilter.tasks),
            );
        expect(layout.withSessionPanesKept((_) => true), same(layout));
        expect(
          layout.withSessionPanesKept((key) => key == b).sessionPanes.keys,
          [b],
        );
      });
    });

    // How the tasks a session holds are drawn at the top of its
    // Conversation, kept for each row as its History is (task 237); one the
    // owner did not turn has none, and what it holds says it (task 539).
    group('each row keeps the view of the tasks it holds', () {
      const a = 'job:975e0f1b';
      const b = 'terminal:t0000abcd';

      test('a new row, and one of a layout written before the views, has '
          'none', () {
        expect(WindowLayout.initial.heldViewOf(a), isNull);
        final before = WindowLayout.decode(
          '{"session_panes": {"$a": {"history_full": true}}}',
        )!;
        expect(before.sessionPanes, {a: const SessionPanes(historyFull: true)});
        expect(before.heldViewOf(a), isNull);
        expect(before.heldViewOf(b), isNull);
      });

      test('each view chosen survives a write and a read', () {
        for (final view in HeldView.values) {
          final chosen = WindowLayout.initial.withHeldViewOf(a, view);
          final written = chosen.encode();
          expect(written, contains('"held_view":"${view.name}"'));
          final read = WindowLayout.decode(written)!;
          expect(read.heldViewOf(a), view);
          expect(read.heldViewOf(b), isNull);
          expect(read.sessionPanes, chosen.sessionPanes);
        }
      });

      test('the view and History of a row keep each other', () {
        final layout = WindowLayout.initial.withHistoryDrawerOf(
          a,
          const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
        );
        expect(layout.heldViewOf(a), isNull);
        final again = layout.withHeldViewOf(a, HeldView.full);
        expect(again.historyDrawerOf(a).full, isTrue);
        expect(again.historyDrawerOf(a).filter, HistoryFilter.tasks);
        expect(
          WindowLayout.decode(again.encode())!.sessionPanes[a],
          const SessionPanes(
            historyFull: true,
            historyFilter: HistoryFilter.tasks,
            heldView: HeldView.full,
          ),
        );
      });

      // Task 629: the line under the plates, dragged.
      test("the height of a row's header stays through all else told of it, "
          'a write and a read', () {
        final layout = WindowLayout.initial
            .withHeaderLinesOf(a, 12)
            .withHeldViewOf(a, HeldView.line)
            .withHistoryDrawerOf(
              a,
              const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
            )
            .withOffersOf(a, const OffersPlace(open: true))
            .withHeldDoneFolded(a, folded: true);
        expect(layout.headerLinesOf(a), 12);
        expect(layout.headerLinesOf(b), isNull);
        final read = WindowLayout.decode(layout.encode())!;
        expect(read.sessionPanes, layout.sessionPanes);
        expect(read.headerLinesOf(a), 12);

        final again = read.withHeaderLinesOf(a, null);
        expect(again.headerLinesOf(a), isNull);
        expect(again.heldViewOf(a), HeldView.line);
        expect(again.historyDrawerOf(a).full, isTrue);
        expect(again.offersOf(a).open, isTrue);
        expect(again.isHeldDoneFolded(a), isTrue);
        expect(
          WindowLayout.initial
              .withHeaderLinesOf(a, 12)
              .withHeaderLinesOf(a, null)
              .sessionPanes,
          isEmpty,
        );
      });

      test('a height that is no count of rows is none', () {
        for (final said in <Object>[0, -3, 'high', 2.5]) {
          expect(
            SessionPanes.fromJson({'header_lines': said}).headerLines,
            isNull,
          );
        }
      });

      test('a view this build does not know is none', () {
        final read = WindowLayout.decode(
          '{"session_panes": {"$a": {"held_view": "folded"}, '
          '"$b": {"held_view": 2, "history_full": true}}}',
        )!;
        expect(read.sessionPanes, {b: const SessionPanes(historyFull: true)});
        expect(read.heldViewOf(a), isNull);
        expect(
          SessionPanes.fromJson(const {'held_view': 'folded'}).heldView,
          isNull,
        );
      });

      test('a row that is gone forgets its view', () {
        final layout = WindowLayout.initial
            .withHeldViewOf(a, HeldView.full)
            .withHeldViewOf(b, HeldView.full);
        final kept = layout.withSessionPanesKept((key) => key == b);
        expect(kept.sessionPanes.keys, [b]);
        expect(kept.heldViewOf(a), isNull);
        expect(kept.heldViewOf(b), HeldView.full);
      });
    });

    // The groups of an epic's tasks the owner opened at the top of a
    // session's Conversation (task 567): folded until opened, each session
    // and each epic by itself.
    group('each row keeps the groups of its epics open', () {
      const a = 'job:975e0f1b';
      const b = 'terminal:t0000abcd';
      final epic = trackerTabPath('/dev/app', const TrackerNumber(30));
      final other = trackerTabPath('/dev/site', const TrackerNumber(30));

      test('folded until opened, by the row, the group and the epic', () {
        final layout = WindowLayout.initial.withHeldEpicShown(
          a,
          TrackerEpicGroup.pending,
          epic,
          shown: true,
        );
        for (final (key, group, path, shown) in [
          (a, TrackerEpicGroup.pending, epic, true),
          (a, TrackerEpicGroup.closed, epic, false),
          (a, TrackerEpicGroup.pending, other, false),
          (b, TrackerEpicGroup.pending, epic, false),
        ]) {
          expect(layout.isHeldEpicShown(key, group, path), shown);
        }
        final read = WindowLayout.decode(layout.encode())!;
        expect(read.sessionPanes, layout.sessionPanes);
        final back = read.withHeldEpicShown(
          a,
          TrackerEpicGroup.pending,
          epic,
          shown: false,
        );
        expect(back.sessionPanes, isEmpty);
        expect(back.encode(), isNot(contains('epics_shown')));
      });

      test('they and the rest of the row keep each other', () {
        final layout = WindowLayout.initial
            .withHeldEpicShown(a, TrackerEpicGroup.closed, epic, shown: true)
            .withHeldEpicShown(a, TrackerEpicGroup.pending, other, shown: true)
            .withHeldViewOf(a, HeldView.full)
            .withOffersOf(a, const OffersPlace(open: true))
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true));
        expect(layout.sessionPanes[a]!.epicsShown, {
          TrackerEpicGroup.closed: {epic},
          TrackerEpicGroup.pending: {other},
        });
        final again = layout.withHeldEpicShown(
          a,
          TrackerEpicGroup.closed,
          epic,
          shown: false,
        );
        expect(again.heldViewOf(a), HeldView.full);
        expect(again.offersOf(a).open, isTrue);
        expect(again.historyDrawerOf(a).full, isTrue);
      });

      // Those at work are open until folded, unlike the other groups.
      test('those at work are open until folded, and keep with the rest', () {
        const working = TrackerEpicGroup.working;
        expect(WindowLayout.initial.isHeldEpicShown(a, working, epic), isTrue);
        final layout = WindowLayout.initial
            .withHeldEpicShown(a, working, epic, shown: false)
            .withHeldViewOf(a, HeldView.full)
            .withHeldEpicShown(a, TrackerEpicGroup.closed, epic, shown: true)
            .withOffersOf(a, const OffersPlace(open: true))
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true));
        final read = WindowLayout.decode(layout.encode())!;
        expect(read.sessionPanes, layout.sessionPanes);
        expect(read.isHeldEpicShown(a, working, epic), isFalse);
        expect(read.isHeldEpicShown(a, working, other), isTrue);
        expect(read.isHeldEpicShown(b, working, epic), isTrue);
        final open = WindowLayout.initial
            .withHeldEpicShown(a, working, epic, shown: false)
            .withHeldEpicShown(a, working, epic, shown: true);
        expect(open.sessionPanes, isEmpty);
        expect(open.encode(), isNot(contains('working_folded')));
        expect(
          SessionPanes.fromJson({
            'working_folded': [epic, 7],
          }).workingFolded,
          {epic},
        );
        expect(
          SessionPanes.fromJson({'working_folded': 'all'}).workingFolded,
          isEmpty,
        );
      });

      // «в Беседе выполненные сразу раскрыты» (the owner, 2026-12-26).
      test('what it closed is open until folded, and keeps with the rest', () {
        expect(WindowLayout.initial.isHeldDoneFolded(a), isFalse);
        final layout = WindowLayout.initial
            .withHeldDoneFolded(a, folded: true)
            .withHeldViewOf(a, HeldView.full)
            .withHeldEpicShown(a, TrackerEpicGroup.closed, epic, shown: true)
            .withOffersOf(a, const OffersPlace(open: true))
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true));
        final read = WindowLayout.decode(layout.encode())!;
        expect(read.sessionPanes, layout.sessionPanes);
        expect(read.isHeldDoneFolded(a), isTrue);
        expect(read.isHeldDoneFolded(b), isFalse);
        final open = WindowLayout.initial
            .withHeldDoneFolded(a, folded: true)
            .withHeldDoneFolded(a, folded: false);
        expect(open.sessionPanes, isEmpty);
        expect(open.encode(), isNot(contains('done_folded')));
      });

      // What a session closed stands on its board with no term, so its
      // project is read after a restart with no session at work there.
      test('the project of an item let go is kept, with the rest', () {
        final held = WindowLayout.initial.withTasksHeld({
          a: [epic, other],
        });
        expect(held.sessionPanes, isEmpty);
        final let = held.withTasksHeld({
          a: [epic],
        });
        expect(let.sessionPanes[a]!.leftProjects, {'/dev/site'});
        final all = let
            .withHeldViewOf(a, HeldView.full)
            .withOffersOf(a, const OffersPlace(open: true))
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true))
            .withTasksHeld(const {});
        final read = WindowLayout.decode(all.encode())!;
        expect(read.sessionPanes[a]!.leftProjects, {'/dev/app', '/dev/site'});
        expect(identical(all.withTasksHeld(const {}), all), isTrue);
      });

      test('what this build does not know opens nothing', () {
        final panes = SessionPanes.fromJson({
          'epics_shown': {
            'pending': [epic, 7],
            'closed': 'all',
            'folded': [epic],
          },
        });
        expect(panes.epicsShown, {
          TrackerEpicGroup.pending: {epic},
        });
        expect(SessionPanes.fromJson({'epics_shown': 3}).epicsShown, isEmpty);
        final odd = SessionPanes.fromJson({
          'done_folded': 'yes',
          'left_projects': ['/dev/app', 7],
        });
        expect(odd.doneFolded, isFalse);
        expect(odd.leftProjects, {'/dev/app'});
      });
    });

    // Whether the offers under the prompt of a session's Conversation are
    // open, and the offer whose tab they show, kept for each row as its
    // History is (task 219): a new session starts folded.
    group('each row keeps its offers open or folded, and their tab', () {
      const a = 'job:975e0f1b';
      const b = 'terminal:t0000abcd';
      const shown = (
        project: '/Users/owner/dev/app',
        item: TrackerNumber(209),
        offer: 2,
      );

      test('a new row, and one of a layout written before them, is folded '
          'on the first tab', () {
        expect(WindowLayout.initial.offersOf(a), const OffersPlace());
        final before = WindowLayout.decode(
          '{"session_panes": {"$a": {"history_full": true}}}',
        )!;
        expect(before.offersOf(a), const OffersPlace());
        expect(before.offersOf(b), const OffersPlace());
      });

      test('open and the tab shown survive a write and a read; folded on '
          'the first tab is not written', () {
        final layout = WindowLayout.initial.withOffersOf(
          a,
          const OffersPlace(open: true, shown: shown),
        );
        final written = layout.encode();
        expect(written, contains('"offers_open":true'));
        expect(
          written,
          contains(
            '"offers_shown":{"project":"/Users/owner/dev/app",'
            '"item":209,"offer":2}',
          ),
        );
        final read = WindowLayout.decode(written)!;
        expect(read.offersOf(a), const OffersPlace(open: true, shown: shown));
        expect(read.offersOf(b), const OffersPlace());
        final back = read.withOffersOf(a, const OffersPlace());
        expect(back.sessionPanes, isEmpty);
        expect(back.encode(), isNot(contains('offers_')));
      });

      test('the offers, the view and History of a row keep each other', () {
        final layout = WindowLayout.initial
            .withOffersOf(a, const OffersPlace(open: true, shown: shown))
            .withHeldViewOf(a, HeldView.full)
            .withHistoryDrawerOf(
              a,
              const HistoryDrawerPlace(full: true, filter: HistoryFilter.tasks),
            );
        expect(layout.offersOf(a), const OffersPlace(open: true, shown: shown));
        final again = layout.withOffersOf(a, const OffersPlace(open: true));
        expect(again.heldViewOf(a), HeldView.full);
        expect(again.historyDrawerOf(a).full, isTrue);
        expect(
          WindowLayout.decode(again.encode())!.sessionPanes[a],
          const SessionPanes(
            historyFull: true,
            historyFilter: HistoryFilter.tasks,
            heldView: HeldView.full,
            offersOpen: true,
          ),
        );
      });

      // Task 283: the offer the owner chose, gone for a moment, while its
      // neighbour stands in, with the stage of an acceptance.
      test('the one chosen and its stage survive a write and a read, '
          'beside the view and History', () {
        const chosen = (
          project: '/Users/owner/dev/app',
          item: TrackerNumber(213),
          offer: 0,
        );
        const place = OffersPlace(
          open: true,
          shown: shown,
          chosen: chosen,
          chosenStage: 'design',
        );
        final layout = WindowLayout.initial
            .withOffersOf(a, place)
            .withHeldViewOf(a, HeldView.full)
            .withHistoryDrawerOf(a, const HistoryDrawerPlace(full: true));
        expect(layout.offersOf(a), place);
        final written = layout.encode();
        expect(
          written,
          contains(
            '"offers_chosen":{"project":"/Users/owner/dev/app",'
            '"item":213,"offer":0,"stage":"design"}',
          ),
        );
        expect(WindowLayout.decode(written)!.offersOf(a), place);
        final finding = WindowLayout.initial.withOffersOf(
          a,
          const OffersPlace(chosen: chosen),
        );
        expect(finding.encode(), isNot(contains('"stage"')));
        expect(
          WindowLayout.decode(finding.encode())!.offersOf(a),
          const OffersPlace(chosen: chosen),
        );
        expect(
          finding.withOffersOf(a, const OffersPlace()).sessionPanes,
          isEmpty,
        );
      });

      test('a tab this build cannot read is none', () {
        final read = WindowLayout.decode(
          '{"session_panes": {"$a": {"offers_open": true, '
          '"offers_shown": {"project": "/p", "item": "209"}}, '
          '"$b": {"offers_shown": 3}}}',
        )!;
        expect(read.offersOf(a), const OffersPlace(open: true));
        expect(read.sessionPanes.keys, [a]);
      });

      test('a row that is gone forgets its offers', () {
        final layout = WindowLayout.initial
            .withOffersOf(a, const OffersPlace(open: true))
            .withOffersOf(b, const OffersPlace(shown: shown));
        final kept = layout.withSessionPanesKept((key) => key == b);
        expect(kept.offersOf(a), const OffersPlace());
        expect(kept.offersOf(b), const OffersPlace(shown: shown));
      });
    });

    test("what To Do kept of its files' rows is dropped, and the rest of the "
        'layout read', () {
      final read = WindowLayout.decode(
        '{"todo_folded":{"/p/TODO.md":["Work"]},'
        '"todo_sent":{"/p/TODO.md":{"x":{"at":"2026-11-03T08:40:00.000Z"}}},'
        '"todo_marks":{"/p/TODO.md":{"text":"t","marks":[]}},'
        '"todo_done_open":true,"todo_files":{"/p":"/p/TODO.md"},'
        '"tracker_waiting_only":true}',
      )!;
      expect(read.todoFiles, {'/p': '/p/TODO.md'});
      expect(read.trackerWaitingOnly, isTrue);
      final written = read.toJson();
      for (final gone in [
        'todo_folded',
        'todo_sent',
        'todo_marks',
        'todo_done_open',
      ]) {
        expect(written, isNot(contains(gone)), reason: gone);
      }
    });

    test('a stored layout that is not ours reads as nothing', () {
      expect(WindowLayout.decode(null), isNull);
      expect(WindowLayout.decode(''), isNull);
      expect(WindowLayout.decode('not json'), isNull);
      expect(WindowLayout.decode('[1, 2]'), isNull);
      expect(WindowLayout.decode('"left"'), isNull);
    });

    test('unknown and repeated names are dropped, missing blocks go last in '
        'their home tab', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'left': ['devices', 'telescope', 'devices', 'agents', 3],
          'right': ['alerts', 'sleep'],
          'hidden': ['sleep'],
        }),
      )!;
      expect(read.left, [devices]);
      // A stored Sleep line, a block no more, is dropped, and so are the
      // incidents, which stand over the agents now.
      expect(read.blocksOf(PanelTab.health), [alerts, charts, processes]);
      expect(read.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    test('widths out of their limits are brought inside them', () {
      final read = WindowLayout.decode(
        jsonEncode({'left_width': 10, 'right_width': 99999}),
      )!;
      expect(read.leftWidth, 220);
      expect(read.rightWidth, 560);
      final wrong = WindowLayout.decode(jsonEncode({'left_width': 'wide'}))!;
      expect(wrong.leftWidth, 300);
    });

    test('an unknown centre opens the overview', () {
      final read = WindowLayout.decode(jsonEncode({'centre': 'console'}))!;
      expect(read.centre, DashboardSection.overview);
    });

    test('a console in the centre is remembered over its page', () {
      final written = layout().showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      );
      final read = WindowLayout.decode(written.encode())!;
      expect(read.encode(), written.encode());
      expect(read.centreJob, '975e0f1b');
      expect(read.centre, DashboardSection.alerts);

      final page = read.showing(DashboardSection.settings);
      expect(page.centreJob, isNull);
      expect(jsonDecode(page.encode()), isNot(contains('centre_job')));
    });

    /// Decision 12 of `2026-10-17-new-session-dialog-plan.md`: the page
    /// is gone, and a layout that kept it opens the overview, with the job
    /// a launch found over it.
    test('the new session page a layout kept opens the overview', () {
      final page = WindowLayout.decode(jsonEncode({'centre': 'newSession'}))!;
      expect(page.centre, DashboardSection.overview);
      expect(page.centreJob, isNull);

      final launched = WindowLayout.decode(
        jsonEncode({'centre': 'newSession', 'centre_job': 'ab12cd34'}),
      )!;
      expect(launched.centre, DashboardSection.overview);
      expect(launched.centreJob, 'ab12cd34');
    });

    /// Review focus 3: the layout is a file anyone can write, and the job
    /// in it becomes a command line at the next launch.
    test('a stored centre job of the wrong shape opens the overview', () {
      for (final wrong in <Object>[
        '975E0F1B',
        '975e0f1',
        '975e0f1b0',
        '975e0f1b\n',
        '../../etc',
        '975e0f1b; rm -rf ~',
        42,
        true,
        <Object>[],
      ]) {
        final read = WindowLayout.decode(
          jsonEncode({'centre': 'alerts', 'centre_job': wrong}),
        )!;
        expect(read.centreJob, isNull, reason: '$wrong');
        expect(read.centre, DashboardSection.overview, reason: '$wrong');
      }
      final page = WindowLayout.decode(jsonEncode({'centre': 'alerts'}))!;
      expect(page.centre, DashboardSection.alerts);
    });

    test('a job of the wrong shape is never written', () {
      final shown = layout().showing(
        DashboardSection.overview,
        job: '975e0f1b; rm -rf ~',
      );
      expect(shown.centreJob, isNull);
      expect(jsonDecode(shown.encode()), isNot(contains('centre_job')));
    });

    test('a change elsewhere keeps the console in the centre', () {
      final shown = layout().showing(
        DashboardSection.overview,
        job: '975e0f1b',
      );
      expect(shown.foldedRight().centreJob, '975e0f1b');
      expect(
        shown.resized(WindowSide.right, 333, windowWidth: 3000).centreJob,
        '975e0f1b',
      );
    });

    test('a newer layout keeps what this build understands', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'version': 7,
          'left': ['devices'],
          'right_folded': true,
          'tabs': ['what a later build keeps'],
        }),
      )!;
      expect(read.left, [devices]);
      expect(read.rightShut, isTrue);
    });

    test('a stored layout with no flag was never arranged', () {
      expect(WindowLayout.decode('{}')!.arranged, isFalse);
    });
  });

  /// The page an item of the tracker had of its own (the owner's task 125)
  /// is a tab of its project's page since task 623: what an earlier build
  /// stored of it is read so.
  group("an item's own page stored before task 623", () {
    const home = '/Users/owner';
    const project = '$home/dev/app';
    const page = 'project-page:~/dev/app';
    const a = '$project/a.md', b = '$project/b.md';
    final item = trackerTabPath(project, TrackerNumber(13));
    final other = trackerTabPath(project, TrackerNumber(9));
    String own(String item) => item.replaceFirst('tracker:', 'tracker-page:');
    WindowLayout read(Map<String, Object?> stored) => WindowLayout.decode(
      jsonEncode({...layout().toJson(), ...stored}),
      home: home,
    )!;

    test('in the centre: its project there, on its tab', () {
      final layout = read({'centre': 'alerts', 'centre_item': item});
      expect(layout.centreProject, '~/dev/app');
      expect(layout.centre, DashboardSection.alerts);
      expect(layout.fileTabs, {
        page: FileTabs(files: [item], shown: item),
      });
      // Written, it is a layout of this build.
      expect(layout.encode(), isNot(contains('centre_item')));
      expect(layout.encode(), isNot(contains('tracker-page:')));
      final again = WindowLayout.decode(layout.encode(), home: home)!;
      expect(again.encode(), layout.encode());
    });

    test('a file read on it is read still, the item beside it', () {
      final layout = read({
        'centre_item': item,
        'file_tabs': {
          page: {
            'files': [b],
            'shown': b,
          },
          own(item): {
            'files': [a, b],
            'shown': a,
          },
        },
      });
      expect(layout.fileTabs, {
        page: FileTabs(files: [b, item, a], shown: a),
      });
    });

    test('pages left for elsewhere: tabs of the project, what it showed '
        'kept', () {
      final layout = read({
        'centre_job': '975e0f1b',
        'file_tabs': {
          page: {
            'files': [b],
            'shown': b,
          },
          own(item): {
            'files': [a],
            'shown': a,
          },
          own(other): {
            'files': [a],
          },
        },
      });
      expect(layout.centreJob, '975e0f1b');
      expect(layout.centreProject, isNull);
      expect(layout.fileTabs, {
        page: FileTabs(files: [b, item, a, other], shown: b),
      });
    });

    test('a file open on both is read as where it was read', () {
      Map<String, Object?> tabs(int place, {bool source = false}) => {
        'files': [a],
        'shown': a,
        'places': {a: place},
        if (source) 'sources': [a],
      };
      final stored = {page: tabs(3), own(item): tabs(7, source: true)};
      final onItem = read({'centre_item': item, 'file_tabs': stored})
          .fileTabs[page]!;
      expect(onItem.places, {a: 7});
      expect(onItem.sources, {a});
      final elsewhere = read({'file_tabs': stored}).fileTabs[page]!;
      expect(elsewhere.places, {a: 3});
      expect(elsewhere.sources, isEmpty);
    });

    test('a routine by its key is carried over as a task is', () {
      const routine = 'tracker:$project@mail';
      final layout = read({
        'centre_item': routine,
        'file_tabs': {
          own(routine): {
            'files': [a],
          },
        },
      });
      expect(layout.centreProject, '~/dev/app');
      expect(
        layout.fileTabs[page],
        const FileTabs(files: [routine, a], shown: routine),
      );
    });

    test('a path of another shape, or one under a console, is no centre', () {
      expect(read({'centre_item': '/etc/passwd'}).centreProject, isNull);
      expect(
        read({'centre_job': '975e0f1b', 'centre_item': item}).centreProject,
        isNull,
      );
      expect(
        read({
          'file_tabs': {
            'tracker-page:/etc/passwd': {
              'files': [a],
            },
          },
        }).fileTabs,
        isEmpty,
      );
    });
  });

  // Task 452: an earlier build lets go of a tab it does not know.
  test("a tab of a task's changes comes back where it stood", () {
    final changes = trackerChangesTabPath('/Users/owner/dev/app', 13);
    const spot = '?part=2-3&file=lib%2Fa.dart';
    final written = layout()
        .withFileOpened('job:975e0f1b', changes)
        .withFilePlace('job:975e0f1b', changes, 42, anchor: spot);
    final tabs = WindowLayout.decode(written.encode())!
        .fileTabs['job:975e0f1b']!;
    expect(tabs.files, [changes]);
    expect(tabs.shown, changes);
    expect((tabs.places[changes], tabs.anchors[changes]), (42, spot));
  });

  /// Task 41: a project's page in the centre, kept through a restart.
  group("a project's page in the centre", () {
    const folder = '~/dev/app';

    test('is remembered', () {
      final written = layout().showing(
        DashboardSection.alerts,
        project: folder,
      );
      final read = WindowLayout.decode(written.encode())!;
      expect(read.centreProject, folder);
      expect(read.centre, DashboardSection.alerts);
      expect(read.encode(), written.encode());
    });

    test('a console, a terminal or a page takes its place', () {
      final shown = layout()
          .withTerminals(const [(id: 't0000000a', folder: '/a', routine: null)])
          .showing(DashboardSection.overview, project: folder);
      expect(shown.showing(DashboardSection.alerts).centreProject, isNull);
      for (final over in [
        shown.showing(
          DashboardSection.overview,
          job: '975e0f1b',
          project: folder,
        ),
        shown.showing(
          DashboardSection.overview,
          terminal: 't0000000a',
          project: folder,
        ),
      ]) {
        expect(over.centreProject, isNull);
      }
      expect(shown.foldedRight().centreProject, folder);
    });

    test('read under anything else, it is not the centre', () {
      for (final stored in [
        {'centre_job': '975e0f1b', 'centre_project': folder},
        {'centre_project': ''},
      ]) {
        expect(
          WindowLayout.decode(jsonEncode(stored))!.centreProject,
          isNull,
          reason: '$stored',
        );
      }
    });
  });

  group('the terminals of the window', () {
    const kept = [
      (id: 't0000000a', folder: '/a/saqlume', routine: null),
      (id: 't0000000b', folder: '/Users/owner', routine: null),
    ];

    test('are remembered in their order, with the one in the centre', () {
      final written = layout()
          .withTerminals(kept)
          .showing(DashboardSection.overview, terminal: 't0000000b');
      final read = WindowLayout.decode(written.encode())!;
      expect(read.terminals, kept);
      expect(read.centreTerminal, 't0000000b');
      expect(read.encode(), written.encode());
    });

    // Task 522: after the window's restart a routine goes to its terminal of
    // before.
    test('keep the routine each was opened for', () {
      const routine = (project: '/a/saqlume', key: 'watch');
      final written = layout().withTerminals(const [
        (id: 't0000000a', folder: '/elsewhere', routine: routine),
        (id: 't0000000b', folder: '/b', routine: null),
      ]);
      final read = WindowLayout.decode(written.encode())!;
      expect(read.terminals, written.terminals);
      expect(read.terminals.first.routine, routine);

      for (final wrong in [
        {'routine': 'watch'},
        {'routine_project': '/a'},
        {'routine_project': 'relative', 'routine': 'watch'},
        {'routine_project': '/a', 'routine': ''},
        {'routine_project': 1, 'routine': 2},
      ]) {
        final read = WindowLayout.decode(
          jsonEncode({
            'terminals': [
              {'id': 't0000000a', 'folder': '/a', ...wrong},
            ],
          }),
        )!;
        expect(read.terminals, [
          (id: 't0000000a', folder: '/a', routine: null),
        ], reason: '$wrong');
      }
    });

    test('a layout with none writes nothing of them', () {
      final stored = jsonDecode(layout().encode()) as Map;
      expect(stored, isNot(contains('terminals')));
      expect(stored, isNot(contains('centre_terminal')));
    });

    test('a page or a console in the centre takes the terminal off it', () {
      final shown = layout()
          .withTerminals(kept)
          .showing(DashboardSection.overview, terminal: 't0000000a');
      expect(shown.showing(DashboardSection.alerts).centreTerminal, isNull);
      final console = shown.showing(
        DashboardSection.overview,
        job: '975e0f1b',
        terminal: 't0000000a',
      );
      expect(console.centreTerminal, isNull);
      expect(console.centreJob, '975e0f1b');
      expect(console.terminals, kept);
    });

    test('a terminal it does not keep is never the centre', () {
      final shown = layout()
          .withTerminals(kept)
          .showing(DashboardSection.overview, terminal: 't0000000c');
      expect(shown.centreTerminal, isNull);
    });

    test('a closed terminal leaves the centre with its row', () {
      final shown = layout()
          .withTerminals(kept)
          .showing(DashboardSection.overview, terminal: 't0000000a');
      final closed = shown.withTerminals([kept.last]);
      expect(closed.terminals, [kept.last]);
      expect(closed.centreTerminal, isNull);
    });

    test('a change elsewhere keeps them', () {
      final shown = layout()
          .withTerminals(kept)
          .showing(DashboardSection.overview, terminal: 't0000000a');
      final folded = shown.foldedRight();
      expect(folded.terminals, kept);
      expect(folded.centreTerminal, 't0000000a');
    });

    /// The id names a directory of the app's and the folder is where a
    /// shell starts: the layout is a file anyone can write.
    test('one of the wrong shape, or said twice, is dropped', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'terminals': [
            {'id': 't0000000a', 'folder': '/a'},
            {'id': '../../etc', 'folder': '/b'},
            {'id': 'T0000000B', 'folder': '/b'},
            {'id': 't0000000c', 'folder': 'relative'},
            {'id': 't0000000d', 'folder': 42},
            {'id': 't0000000a', 'folder': '/again'},
            't0000000e',
            {'id': 't0000000f', 'folder': '/f'},
          ],
          'centre_terminal': '../../etc',
        }),
      )!;
      expect(read.terminals, [
        (id: 't0000000a', folder: '/a', routine: null),
        (id: 't0000000f', folder: '/f', routine: null),
      ]);
      expect(read.centreTerminal, isNull);
    });

    test('a console in the centre wins over a terminal stored with it', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'centre_job': '975e0f1b',
          'centre_terminal': 't0000000a',
          'terminals': [
            {'id': 't0000000a', 'folder': '/a'},
          ],
        }),
      )!;
      expect(read.centreJob, '975e0f1b');
      expect(read.centreTerminal, isNull);
    });
  });

  group('the launches not marked yet', () {
    test('are remembered in their order until each is marked', () {
      final written = layout()
          .withUnmarkedLaunch('ab12cd34', unmarked: true)
          .withUnmarkedLaunch('975e0f1b', unmarked: true);
      final read = WindowLayout.decode(written.encode())!;
      expect(read.unmarkedLaunches, ['ab12cd34', '975e0f1b']);
      expect(read.encode(), written.encode());

      final marked = read.withUnmarkedLaunch('ab12cd34', unmarked: false);
      expect(marked.unmarkedLaunches, ['975e0f1b']);
    });

    test('one remembered again stays where it was', () {
      final written = layout()
          .withUnmarkedLaunch('ab12cd34', unmarked: true)
          .withUnmarkedLaunch('975e0f1b', unmarked: true);
      expect(
        written.withUnmarkedLaunch('ab12cd34', unmarked: true),
        same(written),
      );
    });

    test('a layout with none writes nothing of them', () {
      final stored = jsonDecode(layout().encode()) as Map;
      expect(stored, isNot(contains('unmarked_launches')));
    });

    test('every other change keeps them', () {
      final written = layout().withUnmarkedLaunch('ab12cd34', unmarked: true);
      for (final changed in [
        written.showing(DashboardSection.alerts, job: '975e0f1b'),
        written.withTerminals(const [
          (id: 't0000000a', folder: '/a', routine: null),
        ]),
        written.withCodeEditor('vscode'),
        written.foldedRight(),
        written.carriedToLeft(git),
      ]) {
        expect(changed.unmarkedLaunches, ['ab12cd34']);
      }
    });

    test('only the newest are kept', () {
      var written = layout();
      for (var i = 0; i < WindowLayout.unmarkedLaunchesKept + 2; i++) {
        written = written.withUnmarkedLaunch('ab12cd3$i', unmarked: true);
      }
      expect(written.unmarkedLaunches, hasLength(8));
      expect(written.unmarkedLaunches.first, 'ab12cd32');
      expect(written.unmarkedLaunches.last, 'ab12cd39');
    });

    /// A job reaches a command line: the layout is a file anyone can write.
    test('one of the wrong shape, or said twice, is dropped', () {
      final read = WindowLayout.decode(
        jsonEncode({
          'unmarked_launches': [
            'ab12cd34',
            '../../etc',
            42,
            'ab12cd34',
            '975e0f1b',
          ],
        }),
      )!;
      expect(read.unmarkedLaunches, ['ab12cd34', '975e0f1b']);
    });
  });

  /// The owner's word of 2026-10-23 on codex's windows at quit: «их можно
  /// безопасно закрыть и позже восстановить».
  group('the codex conversation in the centre', () {
    const kept = [(id: 't0000000a', folder: '/a/saqlume', routine: null)];
    const thread = (
      folder: '/Users/owner/work/kj',
      thread: '01a163dc-9f7e-7c63-b187-b82275ddc239',
    );

    /// As the window reports it: its terminals, then the centre.
    WindowLayout showingCodex() => layout()
        .withTerminals(kept, centreThread: thread)
        .showing(DashboardSection.overview, terminal: 't0000000c');

    test('is remembered with no terminal of its own', () {
      final written = showingCodex();
      final read = WindowLayout.decode(written.encode())!;
      expect(read.centreThread, thread);
      expect(read.centreTerminal, isNull);
      expect(read.terminals, kept);
      expect(read.encode(), written.encode());
    });

    test('a page, a console or a kept terminal in the centre forgets it', () {
      expect(
        showingCodex().showing(DashboardSection.alerts).centreThread,
        isNull,
      );
      expect(
        showingCodex()
            .showing(DashboardSection.overview, job: '975e0f1b')
            .centreThread,
        isNull,
      );
      expect(
        showingCodex()
            .showing(DashboardSection.overview, terminal: 't0000000a')
            .centreThread,
        isNull,
      );
      expect(showingCodex().withTerminals(kept).centreThread, isNull);
    });

    test('a change elsewhere keeps it', () {
      expect(showingCodex().foldedRight().centreThread, thread);
    });

    /// The thread reaches a command line: the layout is a file anyone can
    /// write.
    test('one of the wrong shape, or stored with a console or a terminal, '
        'is dropped', () {
      WindowLayout read(Map<String, Object?> stored) =>
          WindowLayout.decode(jsonEncode(stored))!;
      final good = {'folder': thread.folder, 'thread': thread.thread};
      expect(read({'centre_thread': good}).centreThread, thread);
      for (final bad in [
        {'folder': 'relative', 'thread': thread.thread},
        {'folder': thread.folder, 'thread': '\$(rm -rf ~)'},
        {'folder': thread.folder},
        thread.thread,
      ]) {
        expect(
          read({'centre_thread': bad}).centreThread,
          isNull,
          reason: '$bad',
        );
      }
      expect(
        read({'centre_thread': good, 'centre_job': '975e0f1b'}).centreThread,
        isNull,
      );
      expect(
        read({
          'centre_thread': good,
          'centre_terminal': 't0000000a',
          'terminals': [
            {'id': 't0000000a', 'folder': '/a'},
          ],
        }).centreThread,
        isNull,
      );
    });
  });

  group('a block carried by the mouse', () {
    const charts = CompactBlockKind.charts;
    const backlog = CompactBlockKind.trackerBacklog;

    test('goes over or under the block it is put down on', () {
      final layout = WindowLayout.initial;
      expect(
        layout
            .carriedToTab(
              backlog,
              PanelTab.health,
              beside: charts,
              before: true,
            )
            .blocksOf(PanelTab.health)
            .take(3),
        [alerts, backlog, charts],
      );
      expect(
        layout
            .carriedToTab(backlog, PanelTab.health, beside: charts)
            .blocksOf(PanelTab.health)
            .take(3),
        [alerts, charts, backlog],
      );
      final left = layout.carriedToLeft(devices);
      expect(left.carriedToLeft(charts, beside: devices, before: true).left, [
        charts,
        devices,
      ]);
      expect(left.carriedToLeft(charts, beside: devices).left, [
        devices,
        charts,
      ]);
    });

    test('goes to the left, last with no block named', () {
      final moved = WindowLayout.initial
          .carriedToLeft(git)
          .carriedToLeft(devices);
      expect(moved.left, [git, devices]);
      expect(moved.tabOf(devices), isNull);
      expect(moved.blocksOf(PanelTab.health), [alerts, charts, processes]);
      expect(moved.arranged, isTrue);
    });

    test('is the same layout where it stands already', () {
      final layout = WindowLayout.initial;
      expect(
        identical(
          layout.carriedToTab(processes, PanelTab.health, beside: charts),
          layout,
        ),
        isTrue,
      );
      expect(
        // Last with no block named, and git stands last there.
        identical(layout.carriedToTab(git, PanelTab.source), layout),
        isTrue,
      );
      final left = layout.carriedToLeft(git);
      expect(identical(left.carriedToLeft(git), left), isTrue);
      expect(
        identical(layout.carriedToLeft(CompactBlockKind.agents), layout),
        isTrue,
        reason: 'the agents are not carried',
      );
      // The incidents are carried as any block since 2026-11-11.
      expect(layout.carriedToLeft(alerts).left, [alerts]);
    });
  });

  group('the tabs', () {
    test(
      'a layout stored before the tabs spreads its blocks over the tabs',
      () {
        final layout = WindowLayout.fromJson({
          'version': 1,
          'left': ['devices'],
          'right': ['charts', 'alerts', 'processes', 'todo'],
          'console': ['git', 'worktrees'],
          'hidden': ['processes'],
          'chart_rows': [],
        })!;
        expect(layout.left, [devices]);
        expect(layout.blocksOf(PanelTab.health), [charts, alerts, processes]);
        // The Changes, new to it, over the Git block: see [arrangedBlocks].
        expect(layout.blocksOf(PanelTab.source), [changes, git, worktrees]);
        expect(layout.blocksOf(PanelTab.tracker), [
          trackerReleases,
          trackerWorking,
          backlog,
          trackerDeferred,
          trackerArchive,
        ]);
        expect(layout.tabOf(alerts), PanelTab.health);
        expect(layout.left.contains(alerts), isFalse);
      },
    );

    test('a block hidden in a stored layout stands last in its tab, the '
        'hidden ones in their old order', () {
      final layout = WindowLayout.fromJson({
        'left': ['alerts'],
        'right': ['processes', 'charts', 'devices'],
        'console': ['todo', 'git', 'worktrees'],
        'hidden': ['git', 'processes', 'alerts'],
      })!;
      expect(layout.left, isEmpty);
      expect(layout.blocksOf(PanelTab.health), [
        charts,
        devices,
        alerts,
        processes,
      ]);
      expect(layout.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(layout.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    test('a block hidden on the left of a stored layout stands last in its '
        'tab', () {
      final layout = WindowLayout.fromJson({
        'left': ['git', 'processes', 'charts'],
        'right': ['devices'],
        'console': ['todo', 'worktrees'],
        'hidden': ['charts', 'git'],
      })!;
      expect(layout.left, [processes]);
      expect(layout.blocksOf(PanelTab.health), [alerts, devices, charts]);
      expect(layout.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(layout.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      // Once in tabs, the left is read as written.
      final read = WindowLayout.decode(layout.encode())!;
      expect(read.left, [processes]);
      expect(read.tabs, layout.tabs);
    });

    test('every movable block stands exactly once', () {
      for (final (name, layout) in [
        ('initial', WindowLayout.initial),
        ('stored before the tabs', WindowLayout.fromJson(_beforeTabs)!),
        ('empty', WindowLayout.fromJson({})!),
        ('tabs said wrong', WindowLayout.fromJson(_tabsSaidWrong)!),
        (
          'carried about',
          WindowLayout.initial
              .carriedToLeft(git)
              .carriedToTab(charts, PanelTab.tracker)
              .carriedToTab(git, PanelTab.health)
              .carriedToLeft(devices),
        ),
      ]) {
        final standing = [
          ...layout.left,
          for (final tab in PanelTab.values) ...layout.blocksOf(tab),
        ];
        expect(standing.length, standing.toSet().length, reason: name);
        expect(standing.toSet(), {
          ...WindowLayout.movable,
          projectQueues,
        }, reason: name);
        // In the order they were written in, which is that of the buttons
        // (task 663).
        expect(
          layout.tabs.keys,
          unorderedEquals([
            for (final tab in PanelTab.values)
              if (tab.holdsBlocks) tab,
          ]),
          reason: name,
        );
      }
    });

    test('a stored tab keeps its blocks in their order, and a block it '
        'misses stands last in its home', () {
      final read = WindowLayout.fromJson(_tabsSaidWrong)!;
      expect(read.left, [git]);
      expect(read.blocksOf(PanelTab.health), [
        charts,
        alerts,
        processes,
        devices,
      ]);
      expect(read.blocksOf(PanelTab.source), [worktrees, changes]);
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(read.blocksOf(PanelTab.changes), isEmpty);
    });

    /// Over the Git block, whose commits have no end: a block under them
    /// is one the owner would never scroll to.
    test('a block a stored layout misses stands last in its home tab, but '
        'over the Git block', () {
      final read = WindowLayout.fromJson({
        'tabs': [
          {
            'id': 'health',
            'blocks': ['devices'],
          },
          {
            'id': 'source',
            'blocks': ['git'],
          },
        ],
      })!;
      expect(read.left, isEmpty);
      expect(read.blocksOf(PanelTab.health), [
        alerts,
        devices,
        charts,
        processes,
      ]);
      expect(read.blocksOf(PanelTab.source), [worktrees, changes, git]);
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    test('tabs of which none can be read are no tabs: the old keys are read '
        'instead', () {
      for (final tabs in [
        <Object?>[],
        [
          'what a later build keeps',
          {
            'id': 'mystery',
            'blocks': ['charts'],
          },
          {
            'id': 'world',
            'blocks': ['processes'],
          },
          {'id': 'health'},
        ],
      ]) {
        final read = WindowLayout.fromJson({
          'right': ['devices', 'charts', 'git'],
          'hidden': ['charts'],
          'tabs': tabs,
        })!;
        expect(read.blocksOf(PanelTab.health), [
          alerts,
          devices,
          charts,
          processes,
        ], reason: '$tabs');
        expect(read.blocksOf(PanelTab.source), [worktrees, changes, git]);
      }
    });

    // «Три блока во вкладке To Do» of
    // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
    test('an old layout gets the block above the tracker', () {
      final made = WindowLayout(
        chartRows: WindowLayout.initial.chartRows,
        left: [backlog],
        tabs: {
          PanelTab.tracker: [alerts],
        },
      );
      expect(made.left, [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(made.blocksOf(PanelTab.tracker), [alerts]);
      expect(PanelTab.homeOf(trackerWorking), PanelTab.tracker);
      expect(PanelTab.homeOf(trackerReleases), PanelTab.tracker);
      expect(WindowLayout.initial.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    test(
      'an old layout gets the block above the tracker, below In progress',
      () {
        final made = WindowLayout(
          chartRows: WindowLayout.initial.chartRows,
          tabs: {
            PanelTab.health: [trackerWorking, alerts],
            PanelTab.tracker: [devices, backlog],
          },
        );
        expect(made.blocksOf(PanelTab.health).take(2), [
          trackerWorking,
          alerts,
        ]);
        expect(made.blocksOf(PanelTab.tracker), [
          devices,
          trackerReleases,
          backlog,
          trackerDeferred,
          trackerArchive,
        ]);
        final both = WindowLayout(
          chartRows: WindowLayout.initial.chartRows,
          tabs: {
            PanelTab.tracker: [backlog],
          },
        );
        expect(both.blocksOf(PanelTab.tracker), [
          trackerReleases,
          trackerWorking,
          backlog,
          trackerDeferred,
          trackerArchive,
        ]);
      },
    );

    // «порядок блоков: Выпуски, В работе, Бэклог, Отложенные, Архив» (the
    // owner's task 125): once, for a layout written before the Deferred.
    test('an old layout takes the order of task 125 once', () {
      final old = WindowLayout.fromJson({
        'version': 5,
        'tabs': [
          {
            'id': 'tracker',
            'blocks': [
              for (final kind in [
                trackerWorking,
                devices,
                trackerReleases,
                backlog,
              ])
                kind.name,
            ],
          },
        ],
      })!;
      expect(old.blocksOf(PanelTab.tracker), [
        devices,
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ]);
      // The owner's own order after it stands.
      final own = old.carriedToTab(
        trackerWorking,
        PanelTab.tracker,
        beside: backlog,
      );
      expect(WindowLayout.decode(own.encode())!.blocksOf(PanelTab.tracker), [
        devices,
        trackerReleases,
        backlog,
        trackerWorking,
        trackerDeferred,
        trackerArchive,
      ]);
      // Apart, the blocks stay where the owner put them.
      final apart = WindowLayout(
        chartRows: WindowLayout.initial.chartRows,
        left: [trackerWorking],
        tabs: {
          PanelTab.tracker: [backlog, trackerReleases],
        },
      );
      expect(apart.left, [trackerWorking]);
      expect(apart.blocksOf(PanelTab.tracker), [
        backlog,
        trackerDeferred,
        trackerArchive,
        trackerReleases,
      ]);
    });

    // Task 547: «Переезжает на вкладку «Очереди»».
    group('the runs go to the Queues tab once', () {
      WindowLayout read({
        Object? version = 4,
        List<CompactBlockKind> left = const [],
        required Map<PanelTab, List<CompactBlockKind>> tabs,
      }) => WindowLayout.fromJson({
        'version': ?version,
        'left': [for (final kind in left) kind.name],
        'tabs': [
          for (final MapEntry(key: tab, value: blocks) in tabs.entries)
            {
              'id': tab.name,
              'blocks': [for (final kind in blocks) kind.name],
            },
        ],
      })!;

      test('out of Health, wherever in it they stood', () {
        const health = [alerts, charts, processes, devices];
        for (final version in [4, 3, 2, null]) {
          for (var at = 0; at <= health.length; at++) {
            final layout = read(
              version: version,
              tabs: {
                PanelTab.health: [...health]..insert(at, loadDesk),
                PanelTab.queues: [queues],
              },
            );
            final reason = '$version $at';
            expect(layout.blocksOf(PanelTab.health), health, reason: reason);
            expect(
              layout.blocksOf(PanelTab.queues),
              queueBlocks,
              reason: reason,
            );
          }
        }
      });

      test('put on the left or in another tab, they stay, the load over '
          'them', () {
        final left = read(
          left: [loadDesk, git],
          tabs: {
            PanelTab.health: [charts],
          },
        );
        expect(left.left, [machineLoad, loadDesk, git]);
        final source = read(
          tabs: {
            PanelTab.source: [loadDesk, git],
          },
        );
        expect(source.tabOf(loadDesk), PanelTab.source);
        for (final layout in [left, source]) {
          expect(layout.blocksOf(PanelTab.queues), [
            deviceQueues,
            outside,
            queues,
          ]);
        }
      });

      test('put back into Health by the owner, they stay there', () {
        final back = read(
          tabs: {
            PanelTab.health: [loadDesk, charts],
          },
        ).carriedToTab(loadDesk, PanelTab.health, beside: charts);
        final again = WindowLayout.decode(back.encode())!;
        expect(again.tabOf(loadDesk), PanelTab.health);
        expect(again.blocksOf(PanelTab.health), back.blocksOf(PanelTab.health));
      });

      test('a layout from before the tabs has them over the queues', () {
        final layout = WindowLayout.decode('{"right":["loadDesk","charts"]}')!;
        expect(layout.blocksOf(PanelTab.queues), queueBlocks);
        expect(layout.tabOf(charts), PanelTab.health);
      });
    });

    // Task 598: «общие очереди машины надо наверх», «перемещать очереди на
    // другую вкладку не надо».
    group('the queues of the project', () {
      WindowLayout read({
        List<CompactBlockKind> left = const [],
        required Map<PanelTab, List<CompactBlockKind>> tabs,
      }) => WindowLayout.fromJson({
        'version': 5,
        'left': [for (final kind in left) kind.name],
        'tabs': [
          for (final MapEntry(key: tab, value: blocks) in tabs.entries)
            {
              'id': tab.name,
              'blocks': [for (final kind in blocks) kind.name],
            },
        ],
      })!;

      test('stand last in their tab, wherever a layout before had them', () {
        final written = {
          'first': (
            read(
              tabs: {
                PanelTab.queues: [queues, loadDesk, deviceQueues],
              },
            ),
            queueBlocks,
          ),
          'the machine\'s in the owner\'s order': (
            read(
              tabs: {
                PanelTab.queues: [deviceQueues, queues, loadDesk],
              },
            ),
            [deviceQueues, machineLoad, loadDesk, outside, queues],
          ),
          'with a block of another tab under them': (
            read(
              tabs: {
                PanelTab.queues: [queues, loadDesk, deviceQueues, git],
              },
            ),
            [machineLoad, loadDesk, deviceQueues, outside, git, queues],
          ),
          'on the left': (
            read(
              left: [queues],
              tabs: {
                PanelTab.queues: [loadDesk, deviceQueues],
              },
            ),
            queueBlocks,
          ),
          'in another tab': (
            read(
              tabs: {
                PanelTab.source: [queues, git],
                PanelTab.queues: [loadDesk, deviceQueues],
              },
            ),
            queueBlocks,
          ),
          'before the machine\'s came': (
            read(
              tabs: {
                PanelTab.queues: [queues],
              },
            ),
            queueBlocks,
          ),
        };
        for (final MapEntry(key: name, value: (layout, expected))
            in written.entries) {
          expect(layout.blocksOf(PanelTab.queues), expected, reason: name);
          expect(layout.left, isNot(contains(queues)), reason: name);
          expect(layout.tabOf(queues), PanelTab.queues, reason: name);
          final again = WindowLayout.decode(layout.encode())!;
          expect(again.blocksOf(PanelTab.queues), expected, reason: name);
        }
      });

      // The owner on 2027-01-02: «почему-то нельзя перенести блок ниже
      // очередей проекта».
      test('take a block under them, and over them', () {
        const machine = [machineLoad, loadDesk, deviceQueues, outside];
        List<CompactBlockKind> tab(WindowLayout layout) {
          final again = WindowLayout.decode(layout.encode())!;
          expect(
            again.blocksOf(PanelTab.queues),
            layout.blocksOf(PanelTab.queues),
          );
          return layout.blocksOf(PanelTab.queues);
        }

        final last = WindowLayout.initial.carriedToTab(git, PanelTab.queues);
        expect(tab(last), [...machine, queues, git]);
        final under = WindowLayout.initial.carriedToTab(
          git,
          PanelTab.queues,
          beside: queues,
        );
        expect(tab(under), tab(last));
        // Standing there already, it goes nowhere: no copy of it shows.
        expect(last.carriedToTab(git, PanelTab.queues), same(last));
        final over = last.carriedToTab(
          git,
          PanelTab.queues,
          beside: queues,
          before: true,
        );
        expect(tab(over), [...machine, git, queues]);
      });

      test('let a block sent to their tab over them, but under what the owner '
          'put under them', () {
        WindowLayout sent(WindowLayout layout, CompactBlockKind kind) =>
            layout.sent(kind, from: layout.tabOf(kind), to: PanelTab.queues);
        final over = sent(WindowLayout.initial, git);
        expect(over.blocksOf(PanelTab.queues).reversed.take(2), [queues, git]);
        final under = WindowLayout.initial.carriedToTab(git, PanelTab.queues);
        expect(
          sent(under, processes).blocksOf(PanelTab.queues).reversed.take(3),
          [processes, git, queues],
        );
      });

      test('they are carried nowhere', () {
        final layout = WindowLayout.initial;
        expect(
          identical(layout.carriedToTab(queues, PanelTab.source), layout),
          isTrue,
        );
        expect(identical(layout.carriedToLeft(queues), layout), isTrue);
      });

      test('tall in a layout before, they are not now', () {
        final layout = WindowLayout.fromJson({
          'version': 5,
          'kept_blocks': {
            'projects': {
              WindowLayout.initial.blocksPlace: {
                'tall': {'queues': 'queues'},
              },
            },
          },
        })!;
        expect(layout.tallOn(PanelTab.queues), isNull);
      });
    });

    // Task 522: «сделай отдельную вкладку для сценариев».
    group('the routines go to their tab once', () {
      String stored({
        Object? version = 3,
        List<CompactBlockKind> left = const [],
        List<CompactBlockKind> health = const [],
        required List<CompactBlockKind> tasks,
      }) => jsonEncode({
        'version': ?version,
        'left': [for (final kind in left) kind.name],
        'tabs': [
          {
            'id': PanelTab.health.name,
            'blocks': [for (final kind in health) kind.name],
          },
          {
            'id': PanelTab.tracker.name,
            'blocks': [for (final kind in tasks) kind.name],
          },
        ],
      });
      const tasks = [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
      ];

      test('out of Tracker, wherever in it they stood', () {
        for (final version in [3, 2, null]) {
          for (var at = 0; at <= tasks.length; at++) {
            final read = WindowLayout.decode(
              stored(
                version: version,
                tasks: [...tasks]..insert(at, trackerRoutine),
              ),
            )!;
            expect(
              read.blocksOf(PanelTab.tracker),
              tasks,
              reason: '$version $at',
            );
            expect(read.blocksOf(PanelTab.routines), routineBlocks);
          }
        }
      });

      test('a layout of 0.5.0, which knew no routines, gets them in their '
          'tab', () {
        final read = WindowLayout.decode(stored(version: 2, tasks: tasks))!;
        expect(read.blocksOf(PanelTab.tracker), tasks);
        expect(read.blocksOf(PanelTab.routines), routineBlocks);
      });

      test('one from before the queues gets them in their tab', () {
        final read = WindowLayout.decode(stored(tasks: tasks))!;
        expect(read.blocksOf(PanelTab.queues), queueBlocks);
      });

      test('put on the left or in another tab, they stay, the new ones '
          'around them', () {
        final left = WindowLayout.decode(
          stored(left: [devices, trackerRoutine, git], tasks: tasks),
        )!;
        expect(left.left, [devices, ...routineBlocks, git]);
        expect(left.blocksOf(PanelTab.routines), isEmpty);
        final health = WindowLayout.decode(
          stored(health: [charts, trackerRoutine], tasks: tasks),
        )!;
        expect(health.tabOf(trackerRoutine), PanelTab.health);
        expect(
          health.blocksOf(PanelTab.health).where(routineBlocks.contains),
          routineBlocks,
        );
      });

      test('put back into Tracker by the owner, they stay there', () {
        final moved = WindowLayout.decode(
          stored(tasks: [trackerRoutine, ...tasks]),
        )!;
        expect(moved.toJson()['version'], WindowLayout.version);
        final back = moved.carriedToTab(
          trackerRoutine,
          PanelTab.tracker,
          beside: backlog,
        );
        final read = WindowLayout.decode(back.encode())!;
        expect(read.blocksOf(PanelTab.tracker), [
          trackerReleases,
          trackerWorking,
          backlog,
          trackerRoutine,
          trackerDeferred,
          trackerArchive,
        ]);
        expect(read.blocksOf(PanelTab.routines), [
          trackerRoutineManual,
          trackerRoutineOnce,
          trackerRoutineEvent,
          trackerRoutineArchive,
        ]);
      });

      test('a layout from before those on events has them under the periodic '
          'ones, wherever these stand (task 383)', () {
        Map<String, Object?> before(WindowLayout layout) {
          final json = jsonDecode(layout.encode()) as Map<String, Object?>;
          return jsonDecode(
            jsonEncode(json).replaceAll(',"trackerRoutineEvent"', ''),
          ) as Map<String, Object?>;
        }

        final own = WindowLayout(chartRows: const []);
        expect(
          WindowLayout.decode(jsonEncode(before(own)))!
              .blocksOf(PanelTab.routines),
          routineBlocks,
        );
        final moved = WindowLayout.decode(
          jsonEncode(
            before(
              own.carriedToTab(
                trackerRoutine,
                PanelTab.tracker,
                beside: backlog,
              ),
            ),
          ),
        )!;
        final tracker = moved.blocksOf(PanelTab.tracker);
        expect(
          tracker[tracker.indexOf(trackerRoutine) + 1],
          trackerRoutineEvent,
        );
      });
    });

    test(
      'all releases is chosen for a project and survives a saved layout',
      () {
        expect(WindowLayout.decode('{}')!.trackerAllReleases, isEmpty);
        final all = WindowLayout.initial
            .withTrackerAllReleases('/a', true)
            .withTrackerAllReleases('/b', true);
        expect(all.trackerAllReleases, {'/a', '/b'});
        expect(all.withTrackerAllReleases('/a', false).trackerAllReleases, {
          '/b',
        });
        for (final next in [
          all,
          all.showing(DashboardSection.alerts),
          all.withTrackerWaitingOnly(true),
          all.seeded(null),
        ]) {
          expect(WindowLayout.decode(next.encode())!.trackerAllReleases, {
            '/a',
            '/b',
          });
        }
        expect(
          WindowLayout.initial.toJson().containsKey('tracker_all_releases'),
          isFalse,
        );
      },
    );

    test('the Archive by number is chosen for a project and survives a '
        'saved layout', () {
      expect(WindowLayout.decode('{}')!.trackerArchiveByNumber, isEmpty);
      final byNumber = WindowLayout.initial
          .withTrackerArchiveByNumber('/a', true)
          .withTrackerArchiveByNumber('/b', true);
      expect(byNumber.trackerArchiveByNumber, {'/a', '/b'});
      expect(
        byNumber.withTrackerArchiveByNumber('/a', false).trackerArchiveByNumber,
        {'/b'},
      );
      for (final next in [
        byNumber,
        byNumber.showing(DashboardSection.alerts),
        byNumber.withTrackerWaitingOnly(true),
        byNumber.withTrackerAllReleases('/a', true),
        byNumber.seeded(null),
      ]) {
        expect(WindowLayout.decode(next.encode())!.trackerArchiveByNumber, {
          '/a',
          '/b',
        });
      }
      expect(
        WindowLayout.initial.toJson().containsKey('tracker_archive_by_number'),
        isFalse,
        reason: 'by the time closed, the default, writes no key',
      );
    });

    // The order of a block by a date field (task 425), by the block's key.
    test('row order survives a write and a read', () {
      expect(WindowLayout.decode('{}')!.trackerRowOrder, isEmpty);
      final byDay = WindowLayout.initial
          .withTrackerRowOrder('/a', 'day')
          .withTrackerRowOrder('/a@archive', 'linkedin-day')
          .withTrackerRowOrder('/a@working', 'linkedin-day')
          .withTrackerRowOrder('/b', 'day');
      expect(byDay.trackerRowOrder, {
        '/a': 'day',
        '/a@archive': 'linkedin-day',
        '/a@working': 'linkedin-day',
        '/b': 'day',
      });
      expect(byDay.withTrackerRowOrder('/b', null).trackerRowOrder, {
        '/a': 'day',
        '/a@archive': 'linkedin-day',
        '/a@working': 'linkedin-day',
      });
      for (final next in [
        byDay,
        byDay.showing(DashboardSection.alerts),
        byDay.withTerminals(const []),
        byDay.withConsoleFont('Menlo'),
        byDay.withConsoleWeight(500),
        byDay.withConsoleBold(700),
        byDay.withCodeEditor('vscode'),
        byDay.withTrackerWaitingOnly(true),
        byDay.withTrackerArchiveByNumber('/a', true),
        byDay.seeded(null),
      ]) {
        expect(WindowLayout.decode(next.encode())!.trackerRowOrder, {
          '/a': 'day',
          '/a@archive': 'linkedin-day',
          '/a@working': 'linkedin-day',
          '/b': 'day',
        });
      }
      expect(
        WindowLayout.initial.toJson().containsKey('tracker_row_order'),
        isFalse,
        reason: 'by number, the default, writes no key',
      );
      final read = WindowLayout.fromJson({
        'version': WindowLayout.version,
        'tracker_row_order': {'/a': 'day', '/b': 'Day!', '/c': 4},
      });
      expect(read!.trackerRowOrder, {'/a': 'day'});
    });

    test('a key no type has stays chosen', () {
      final chosen = WindowLayout.initial.withTrackerRowOrder('/a', 'gone');
      expect(WindowLayout.decode(chosen.encode())!.trackerRowOrder, {
        '/a': 'gone',
      }, reason: 'the layout knows no types: the menu keeps the key');
    });

    test('the routines on pause a build before kept unfolded stay so, and '
        'are written under their own name (task 393)', () {
      final read = WindowLayout.fromJson({
        'version': WindowLayout.version,
        'tracker_periodic_paused_shown': ['/a'],
        'tabs': [
          {
            'id': 'todo',
            'blocks': ['trackerWorking', 'trackerPeriodic'],
          },
        ],
      })!;
      expect(read.trackerRoutinePausedShown, {'/a'});
      expect(read.blocksOf(PanelTab.tracker).take(2), [
        CompactBlockKind.trackerWorking,
        // Of a layout this build wrote, the owner's own place for it, the
        // new ones over it.
        CompactBlockKind.trackerRoutineManual,
      ]);
      expect(read.tabOf(trackerRoutine), PanelTab.tracker);
      final written = read.toJson();
      expect(written['tracker_routine_paused_shown'], ['/a']);
      expect(written.containsKey('tracker_periodic_paused_shown'), isFalse);
      expect(jsonEncode(written), isNot(contains('trackerPeriodic')));
    });

    /// The Tracker tab and its Backlog were To Do before task 584: nothing the
    /// owner arranged is lost, and the old names are written no more.
    test('a layout with the Tracker tab and block keeps all it said, under the '
        'new names', () {
      final path = trackerChangesTabPath('/a', 7);
      final read = WindowLayout.fromJson({
        'version': WindowLayout.version,
        'tabs': [
          {
            'id': 'health',
            'blocks': ['charts', 'trackerArchive'],
          },
          {
            'id': 'todo',
            'blocks': ['git', 'todo', 'trackerWorking'],
          },
        ],
        'tab_memory': {
          '/a': {'tab': 'todo', 'folded': true},
        },
        'file_tabs': {
          'job:0123abcd': {
            'files': [path],
            'shown': path,
            'panels': {
              path: {'tab': 'todo', 'folded': false},
            },
          },
        },
        'block_colours': {'todo': 'sky'},
        'kept_blocks': {
          'projects': {
            '/a': {
              'folded': {'todo': true},
              'tall': {'todo': 'todo'},
            },
          },
        },
        'todo_files': {'/a': '/a/TODO.md', '/b': null},
      })!;
      expect(
        read.blocksOf(PanelTab.tracker),
        containsAllInOrder([git, backlog]),
      );
      expect(read.tabOf(trackerArchive), PanelTab.health);
      expect(read.tabMemory, {'/a': (tab: PanelTab.tracker, folded: true)});
      expect(read.fileTabs['job:0123abcd']!.panels, {
        path: (tab: PanelTab.tracker, folded: false),
      });
      expect(read.blockColours, {
        backlog: const DrawerColour.hue(SectionHue.sky),
      });
      final here = read.atPlace('/a');
      expect(here.shutThere(backlog, const []), isTrue);
      expect(here.tallOn(PanelTab.tracker), backlog);
      expect(read.todoFiles, {'/a': '/a/TODO.md', '/b': null});

      final written = jsonEncode(read.toJson()..remove('todo_files'));
      expect(written, isNot(contains('"todo"')));
      final again = WindowLayout.decode(read.encode())!;
      expect(again.tabs, read.tabs);
      expect(again.tabMemory, read.tabMemory);
      expect(again.keptBlocks.toJson(), read.keptBlocks.toJson());
    });

    test('the periodic tasks on pause stand unfolded for a project and '
        'survive a saved layout (task 325)', () {
      expect(WindowLayout.decode('{}')!.trackerRoutinePausedShown, isEmpty);
      final shown = WindowLayout.initial
          .withTrackerRoutinePausedShown('/a', true)
          .withTrackerRoutinePausedShown('/b', true);
      expect(shown.trackerRoutinePausedShown, {'/a', '/b'});
      expect(
        shown
            .withTrackerRoutinePausedShown('/a', false)
            .trackerRoutinePausedShown,
        {'/b'},
      );
      for (final next in [
        shown,
        shown.showing(DashboardSection.alerts),
        shown.withTerminals(const []),
        shown.withConsoleFont('Menlo'),
        shown.withConsoleWeight(500),
        shown.withConsoleBold(700),
        shown.withCodeEditor('vscode'),
        shown.withTrackerArchiveByNumber('/a', true),
        shown.seeded(null),
      ]) {
        expect(WindowLayout.decode(next.encode())!.trackerRoutinePausedShown, {
          '/a',
          '/b',
        });
      }
      expect(
        WindowLayout.initial.toJson().containsKey(
          'tracker_periodic_paused_shown',
        ),
        isFalse,
        reason: 'folded, the default, writes no key',
      );
    });

    test('the toggle survives a saved layout', () {
      expect(WindowLayout.decode('{}')!.trackerWaitingOnly, isFalse);
      final only = WindowLayout.initial.withTrackerWaitingOnly(true);
      for (final next in [
        only,
        only.showing(DashboardSection.alerts),
        only.seeded(null),
      ]) {
        expect(WindowLayout.decode(next.encode())!.trackerWaitingOnly, isTrue);
      }
      expect(
        WindowLayout.initial.toJson().containsKey('tracker_waiting_only'),
        isFalse,
      );
    });

    // The owner, 2026-11-29: «добавь во вкладку файлов блок открытых
    // файлов. первым блоком».
    test('the open files, new to a layout, come first in the Explorer', () {
      final made = WindowLayout(
        chartRows: WindowLayout.initial.chartRows,
        tabs: {
          PanelTab.explorer: [files],
        },
      );
      expect(made.blocksOf(PanelTab.explorer), [openFiles, mainFiles, files]);
    });

    // The owner, 2026-11-30: «при перемещении на другую вкладку любого из
    // них перемещаются всегда оба. но можно поменять порядок между ними».
    test('the main checkout\'s files, new to a layout, stand over the '
        'session\'s wherever they are', () {
      final made = WindowLayout(
        chartRows: WindowLayout.initial.chartRows,
        left: [files],
        tabs: {
          PanelTab.explorer: [openFiles],
        },
      );
      expect(made.left, [mainFiles, files]);
      expect(made.blocksOf(PanelTab.explorer), [openFiles]);
    });

    test('a pair parted in a layout from before task 662 is put together '
        'again, and stands apart in a later one', () {
      Map<String, Object?> parted(int version) => {
        'version': version,
        'left': ['mainFiles'],
        'tabs': [
          {
            'id': 'explorer',
            'blocks': ['files', 'openFiles'],
          },
        ],
      };
      final before = WindowLayout.fromJson(parted(5))!;
      expect(before.left, [mainFiles, files]);
      expect(before.blocksOf(PanelTab.explorer), [openFiles]);
      final now = WindowLayout.fromJson(parted(6))!;
      expect(now.left, [mainFiles]);
      expect(now.blocksOf(PanelTab.explorer), [files, openFiles]);
    });

    test('either of the pair carried takes the other with it, in their '
        'order', () {
      final initial = WindowLayout.initial;
      for (final kind in [files, mainFiles]) {
        final moved = initial.carriedToTab(
          kind,
          PanelTab.source,
          beside: worktrees,
        );
        expect(moved.blocksOf(PanelTab.source).take(3), [
          worktrees,
          mainFiles,
          files,
        ], reason: '$kind');
        expect(moved.blocksOf(PanelTab.explorer), [openFiles], reason: '$kind');
        final left = initial.carriedToLeft(kind);
        expect(left.left, [mainFiles, files], reason: '$kind');
      }
    });

    test('the pair change places put over or under each other', () {
      final swapped = WindowLayout.initial.carriedToTab(
        mainFiles,
        PanelTab.explorer,
        beside: files,
      );
      expect(swapped.blocksOf(PanelTab.explorer), [
        openFiles,
        files,
        mainFiles,
      ]);
      expect(
        swapped
            .carriedToTab(files, PanelTab.source, beside: worktrees)
            .blocksOf(PanelTab.source)
            .take(3),
        [worktrees, files, mainFiles],
      );
    });

    test('a block put down between the pair goes over or under it whole', () {
      final initial = WindowLayout.initial;
      expect(
        initial
            .carriedToTab(backlog, PanelTab.explorer, beside: mainFiles)
            .blocksOf(PanelTab.explorer),
        [openFiles, mainFiles, files, backlog],
      );
      expect(
        initial
            .carriedToTab(
              backlog,
              PanelTab.explorer,
              beside: files,
              before: true,
            )
            .blocksOf(PanelTab.explorer),
        [openFiles, backlog, mainFiles, files],
      );
    });

    test('a layout made with tabs holds them as one read would', () {
      final made = WindowLayout(
        chartRows: WindowLayout.initial.chartRows,
        left: [git, agents, git],
        tabs: {
          PanelTab.changes: [charts],
          PanelTab.tracker: [backlog, backlog, git, alerts],
          PanelTab.health: [devices],
        },
      );
      expect(made.left, [git]);
      // In the order given, each tab it lacks after the one before it in a
      // fresh layout.
      expect(made.tabs.keys, [
        PanelTab.tracker,
        PanelTab.routines,
        PanelTab.queues,
        PanelTab.health,
        PanelTab.explorer,
        PanelTab.source,
      ]);
      expect(made.blocksOf(PanelTab.explorer), [openFiles, mainFiles, files]);
      expect(made.blocksOf(PanelTab.health), [devices, charts, processes]);
      expect(made.blocksOf(PanelTab.source), [worktrees, changes]);
      expect(made.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
        git,
        alerts,
      ]);
      expect(() => made.left.add(devices), throwsUnsupportedError);
      expect(
        () => made.blocksOf(PanelTab.tracker).add(devices),
        throwsUnsupportedError,
      );
      expect(WindowLayout.decode(made.encode())!.encode(), made.encode());
    });

    test('tabs and their memory survive a write and a read', () {
      final chosen = WindowLayout.initial
          .carriedToTab(backlog, PanelTab.health, beside: charts, before: true)
          .carriedToTab(git, PanelTab.source, beside: worktrees, before: true)
          .atPlace('/p')
          .toggledTab(PanelTab.source)
          .toggledTab(PanelTab.source)
          .atPlace('/q')
          .toggledTab(PanelTab.health)
          .toggledTab(PanelTab.tracker);
      expect(chosen.tabMemory, {
        '/p': (tab: PanelTab.source, folded: true),
        '/q': (tab: PanelTab.tracker, folded: false),
      });
      final read = WindowLayout.decode(chosen.encode())!;
      expect(read.tabs, chosen.tabs);
      expect(read.blocksOf(PanelTab.health), [
        alerts,
        backlog,
        charts,
        processes,
        devices,
      ]);
      expect(read.blocksOf(PanelTab.source), [git, worktrees, changes]);
      expect(read.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        trackerDeferred,
        trackerArchive,
      ]);
      expect(read.tabMemory, chosen.tabMemory);
      // The place is the window's to say: never written.
      expect(read.place, noProjectPlace);
      expect(read.atPlace('/q').encode(), chosen.encode());
      expect(chosen.encode(), isNot(contains('"place"')));
    });

    test('the tabs survive every layout copy', () {
      final chosen = WindowLayout.initial
          .carriedToTab(devices, PanelTab.tracker)
          .atPlace('/p')
          .toggledTab(PanelTab.tracker);
      for (final next in [
        chosen.showing(DashboardSection.alerts),
        chosen.withTerminals(const []),
        chosen.withCodeEditor('vscode'),
        chosen.resized(WindowSide.right, 400, windowWidth: 3000),
      ]) {
        expect(next.tabs, chosen.tabs);
        expect(next.tabMemory, chosen.tabMemory);
        expect(next.place, '/p');
      }
    });

    test('a stored fold of the right side is the fold of the centre with no '
        'project', () {
      final folded = WindowLayout.fromJson({'right_folded': true})!;
      expect(folded.tabMemory, {'': (tab: PanelTab.health, folded: true)});
      expect(folded.memoryHere, (tab: PanelTab.health, folded: true));
      expect(WindowLayout.fromJson({'right_folded': false})!.tabMemory, {});
      // Once the memory is written, the old fold says nothing more.
      final read = WindowLayout.fromJson({
        'right_folded': true,
        'tab_memory': <String, Object?>{},
      })!;
      expect(read.tabMemory, isEmpty);
    });

    test('a stored memory of a tab this build does not know is dropped', () {
      final read = WindowLayout.fromJson({
        'tab_memory': {
          '/a': {'tab': 'source', 'folded': true},
          '/b': {'tab': 'mystery', 'folded': true},
          '/c': 'source',
          '/d': {'tab': 'todo'},
        },
      })!;
      expect(read.tabMemory, {
        '/a': (tab: PanelTab.source, folded: true),
        '/d': (tab: PanelTab.tracker, folded: false),
      });
    });

    /// The World left for an app of its own (task 557): what a build with it
    /// wrote is read without it, and nothing beside it is lost.
    test('a layout left on the World\'s page and tab opens Overview and '
        'Health', () {
      final written = WindowLayout.initial
          .carriedToTab(devices, PanelTab.tracker)
          .atPlace('/a')
          .toggledTab(PanelTab.source)
          .toJson();
      final read = WindowLayout.decode(
        jsonEncode({
          ...written,
          'centre': 'world',
          'tabs': [
            ...written['tabs']! as List,
            {'id': 'world', 'blocks': <String>[]},
          ],
          'tab_memory': {
            ...written['tab_memory']! as Map,
            'world': {'tab': 'world', 'folded': false},
            '/b': {'tab': 'world', 'folded': false},
          },
        }),
      )!;
      expect(read.centre, DashboardSection.overview);
      expect(read.tabMemory, {'/a': (tab: PanelTab.source, folded: false)});
      expect(read.atPlace('/b').memoryHere.tab, PanelTab.health);
      expect(read.blocksOf(PanelTab.tracker), contains(devices));
      expect(jsonDecode(read.encode()), written);
    });

    test('a place never seen opens Health', () {
      final layout = WindowLayout.initial;
      expect(layout.place, noProjectPlace);
      expect(layout.memoryHere, (tab: PanelTab.health, folded: false));
      expect(layout.atPlace('/never').memoryHere, (
        tab: PanelTab.health,
        folded: false,
      ));
      expect(identical(layout.atPlace(noProjectPlace), layout), isTrue);
    });

    test('the tab shown pressed again folds the panel, another opens it', () {
      final first = WindowLayout.initial.atPlace('/p');
      final folded = first.toggledTab(PanelTab.health);
      expect(folded.memoryHere, (tab: PanelTab.health, folded: true));
      expect(folded.toggledTab(PanelTab.health).memoryHere, (
        tab: PanelTab.health,
        folded: false,
      ));
      final other = folded.toggledTab(PanelTab.source);
      expect(other.memoryHere, (tab: PanelTab.source, folded: false));
      // Each place keeps its own.
      expect(other.atPlace('/q').memoryHere, (
        tab: PanelTab.health,
        folded: false,
      ));
      expect(other.atPlace('/q').atPlace('/p').memoryHere, (
        tab: PanelTab.source,
        folded: false,
      ));
      // The memory is not the arrangement.
      expect(other.arranged, isFalse);
    });

    test('a tab shown opens it and never folds the panel', () {
      final folded = WindowLayout.initial.toggledTab(PanelTab.health);
      expect(folded.shownTab(PanelTab.health).memoryHere, (
        tab: PanelTab.health,
        folded: false,
      ));
      expect(folded.shownTab(PanelTab.tracker).memoryHere, (
        tab: PanelTab.tracker,
        folded: false,
      ));
      final open = WindowLayout.initial.shownTab(PanelTab.source);
      expect(identical(open.shownTab(PanelTab.source), open), isTrue);
    });

    test('a block carried onto the tab it stands last in changes nothing', () {
      final layout = WindowLayout.initial;
      expect(
        identical(layout.carriedToTab(devices, PanelTab.health), layout),
        isTrue,
      );
      expect(
        identical(
          layout.carriedToTab(processes, PanelTab.health, beside: charts),
          layout,
        ),
        isTrue,
      );
      expect(
        layout
            .carriedToTab(alerts, PanelTab.tracker)
            .blocksOf(PanelTab.tracker),
        [
          trackerReleases,
          trackerWorking,
          backlog,
          trackerDeferred,
          trackerArchive,
          alerts,
        ],
        reason: 'the incidents are carried as any block',
      );
      expect(
        identical(layout.carriedToTab(agents, PanelTab.tracker), layout),
        isTrue,
        reason: 'the agents are not carried',
      );
    });

    test('a block carried onto another tab leaves its own', () {
      final layout = WindowLayout.initial;
      final last = layout.carriedToTab(charts, PanelTab.tracker);
      expect(last.blocksOf(PanelTab.health), [alerts, processes, devices]);
      expect(last.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        trackerDeferred,
        trackerArchive,
        charts,
      ]);
      expect(last.tabOf(charts), PanelTab.tracker);
      expect(last.arranged, isTrue);
      final over = layout.carriedToTab(
        devices,
        PanelTab.source,
        beside: git,
        before: true,
      );
      expect(over.blocksOf(PanelTab.source), [
        worktrees,
        changes,
        devices,
        git,
      ]);
      final under = layout.carriedToTab(
        devices,
        PanelTab.source,
        beside: worktrees,
      );
      expect(under.blocksOf(PanelTab.source), [
        worktrees,
        devices,
        changes,
        git,
      ]);
    });

    test('the changes take no blocks', () {
      final layout = WindowLayout.initial;
      expect(PanelTab.changes.holdsBlocks, isFalse);
      expect(layout.tabs.containsKey(PanelTab.changes), isFalse);
      expect(layout.blocksOf(PanelTab.changes), isEmpty);
      expect(
        identical(layout.carriedToTab(charts, PanelTab.changes), layout),
        isTrue,
      );
    });

    test('a block carried to the left leaves its tab', () {
      final layout = WindowLayout.initial;
      final moved = layout.carriedToLeft(git);
      expect(moved.left, [git]);
      expect(moved.tabOf(git), isNull);
      expect(moved.blocksOf(PanelTab.source), [worktrees, changes]);
      final back = moved.carriedToTab(git, PanelTab.tracker, beside: backlog);
      expect(back.left, isEmpty);
      expect(back.blocksOf(PanelTab.tracker), [
        trackerReleases,
        trackerWorking,
        backlog,
        git,
        trackerDeferred,
        trackerArchive,
      ]);
    });

    test('each block has its home tab', () {
      expect(PanelTab.values, [
        PanelTab.health,
        PanelTab.explorer,
        PanelTab.source,
        PanelTab.tracker,
        PanelTab.routines,
        PanelTab.queues,
        PanelTab.changes,
      ]);
      expect(PanelTab.homeOf(charts), PanelTab.health);
      expect(PanelTab.homeOf(processes), PanelTab.health);
      expect(PanelTab.homeOf(devices), PanelTab.health);
      expect(PanelTab.homeOf(worktrees), PanelTab.source);
      expect(PanelTab.homeOf(git), PanelTab.source);
      expect(PanelTab.homeOf(backlog), PanelTab.tracker);
      for (final kind in routineBlocks) {
        expect(PanelTab.homeOf(kind), PanelTab.routines);
      }
      expect(PanelTab.homeOf(files), PanelTab.explorer);
      expect(PanelTab.homeOf(openFiles), PanelTab.explorer);
      expect(PanelTab.homeOf(mainFiles), PanelTab.explorer);
      expect(PanelTab.homeOf(alerts), PanelTab.health);
      expect(WindowLayout.movable, contains(alerts));
    });
  });

  group('file tabs', () {
    const job = 'job:0123abcd';
    const other = 'terminal:t89abcdef';
    const a = '/p/docs/a.md';
    const b = '/p/docs/b.md';

    test('a file opens once and is shown', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, a);
      expect(opened.fileTabs[job]!.files, [a]);
      expect(opened.fileTabs[job]!.shown, a);
    });

    test('a file opened again is shown without moving', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileShown(job, null)
          .withFileOpened(job, a);
      expect(opened.fileTabs[job]!.files, [a, b]);
      expect(opened.fileTabs[job]!.shown, a);
    });

    test('the console is shown by null, a file not open is not shown', () {
      final opened = WindowLayout.initial.withFileOpened(job, a);
      expect(opened.withFileShown(job, null).fileTabs[job]!.shown, isNull);
      expect(identical(opened.withFileShown(job, b), opened), isTrue);
    });

    test('closing the shown file shows the one on its left, the console '
        'after the first', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b);
      expect(opened.withFileClosed(job, b).fileTabs[job]!.shown, a);
      final first = opened.withFileShown(job, a).withFileClosed(job, a);
      expect(first.fileTabs[job]!.files, [b]);
      expect(first.fileTabs[job]!.shown, isNull);
      expect(
        opened.withFileClosed(job, b).withFileClosed(job, a).fileTabs,
        isEmpty,
      );
    });

    test('a file carried to another place keeps what it had', () {
      const c = '/p/docs/c.md';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileOpened(job, c)
          .withFileLook(job, a, MdLook.source)
          .withFilePlace(job, a, 9);
      final moved = opened.withFileMoved(job, a, 2);
      expect(moved.fileTabs[job]!.files, [b, c, a]);
      expect(moved.fileTabs[job]!.shown, c);
      expect(moved.fileTabs[job]!.sources, {a});
      expect(moved.fileTabs[job]!.places, {a: 9});
      expect(moved.withFileMoved(job, a, 0).fileTabs[job]!.files, [a, b, c]);
      expect(identical(opened.withFileMoved(job, a, 0), opened), isTrue);
      expect(
        identical(opened.withFileMoved(job, '/p/x.md', 1), opened),
        isTrue,
      );
      expect(identical(opened.withFileMoved(other, a, 1), opened), isTrue);
      expect(opened.withFileMoved(job, a, 7).fileTabs[job]!.files, [b, c, a]);
    });

    test('a file renamed keeps its place, its look and where it was read', () {
      const c = '/p/docs/c.md';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileLook(job, a, MdLook.source)
          .withFilePlace(job, a, 9)
          .withFileShown(job, a);
      final renamed = opened.withFileRenamed(job, a, c);
      expect(renamed.fileTabs[job]!.files, [c, b]);
      expect(renamed.fileTabs[job]!.shown, c);
      expect(renamed.fileTabs[job]!.sources, {c});
      expect(renamed.fileTabs[job]!.places, {c: 9});
      // One open at the new path already keeps its own, and the old one
      // closes, the new shown in its stead.
      final onto = opened.withFileRenamed(job, a, b).fileTabs[job]!;
      expect(onto.files, [b]);
      expect(onto.shown, b);
      expect(onto.sources, isEmpty);
      expect(onto.places, isEmpty);
      expect(identical(opened.withFileRenamed(job, c, a), opened), isTrue);
      expect(identical(opened.withFileRenamed(other, a, c), opened), isTrue);
    });

    // Task 426: a routine moved apart from the tasks.
    test("a routine's tabs go from its number to its key in every row", () {
      const from = 'tracker:/p#84', to = 'tracker:/p@mail';
      final opened = WindowLayout.initial
          .withFileOpened(job, from)
          .withFileOpened(job, b)
          .withFileShown(job, from)
          .withFileOpened(other, from);
      final renamed = opened.withTrackerTabsRenamed({from: to});
      expect(renamed.fileTabs[job]!.files, [to, b]);
      expect(renamed.fileTabs[job]!.shown, to);
      expect(renamed.fileTabs[other]!.files, [to]);
      expect(
        renamed.withTrackerTabsRenamed({from: to}).fileTabs,
        renamed.fileTabs,
        reason: 'told again, nothing more moves',
      );
    });

    // The first review of task 426, finding 6; on its project's page since
    // task 623.
    test("a routine's tab on its project's page goes to its key where it "
        'stands, shown as it was', () {
      const from = 'tracker:/p#84', to = 'tracker:/p@mail';
      const page = 'project-page:/p';
      final opened = WindowLayout.initial
          .withFileOpened(page, a)
          .withFileOpened(page, from)
          .withFileOpened(page, b)
          .withFileShown(page, from)
          .showing(DashboardSection.overview, project: '/p');
      final renamed = opened.withTrackerTabsRenamed({from: to});
      expect(
        renamed.fileTabs[page],
        const FileTabs(files: [a, to, b], shown: to),
      );
      expect(renamed.centreProject, '/p');
    });

    test('closing a file not shown keeps what is shown', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b);
      expect(opened.withFileClosed(job, a).fileTabs[job]!.shown, b);
    });

    test('tabs survive encode and decode', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileShown(job, a)
          .withFileOpened(other, b)
          .withFileShown(other, null);
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs, opened.fileTabs);
      expect(read.fileTabs[other]!.shown, isNull);
    });

    test('a tab remembers its look across a restart', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileLook(job, a, MdLook.source);
      expect(opened.fileTabs[job]!.sources, {a});
      expect(opened.fileTabs[job]!.shown, b);
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs, opened.fileTabs);
      expect(read.fileTabs[job]!.sources, {a});
      expect(
        opened.withFileLook(job, a, MdLook.text).fileTabs[job]!.sources,
        isEmpty,
      );
      expect(opened.withFileShown(job, a).fileTabs[job]!.sources, {a});
      expect(opened.withFileClosed(job, a).fileTabs[job]!.sources, isEmpty);
      expect(
        identical(opened.withFileLook(job, '/p/c.md', MdLook.source), opened),
        isTrue,
      );
      // A tab opens as text and writes no look.
      final fresh = WindowLayout.initial.withFileOpened(job, a);
      expect(jsonEncode(fresh.toJson()), isNot(contains('sources')));
    });

    test("a tab remembers the look of changes across a restart, and the "
        'look under it', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFileLook(job, a, MdLook.source)
          .withFileLook(job, a, MdLook.changes);
      expect(opened.fileTabs[job]!.changes, {a});
      // The changes gone, the tab is its source again.
      expect(opened.fileTabs[job]!.sources, {a});
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs, opened.fileTabs);
      expect(read.fileTabs[job]!.changes, {a});
      final text = opened.withFileLook(job, a, MdLook.text).fileTabs[job]!;
      expect(text.changes, isEmpty);
      expect(text.sources, isEmpty);
      expect(
        opened.withFileLook(job, a, MdLook.source).fileTabs[job]!.changes,
        isEmpty,
      );
      expect(opened.withFileClosed(job, a).fileTabs[job]!.changes, isEmpty);
      expect(opened.withFileShown(job, a).fileTabs[job]!.changes, {a});
      expect(opened.withFilePlace(job, a, 4).fileTabs[job]!.changes, {a});
      expect(
        identical(opened.withFileLook(job, a, MdLook.changes), opened),
        isTrue,
      );
      // A tab without it writes none, and a build before task 27 reads the
      // layout as ever.
      final fresh = WindowLayout.initial.withFileOpened(job, a);
      expect(
        (fresh.toJson()['file_tabs'] as Map)[job] as Map,
        isNot(contains('changes')),
      );
    });

    test('a file renamed keeps the look of changes; a fleeting tab gone on '
        'to another file leaves it behind', () {
      // The owner on 2026-12-14: «Обычный: «Изменения» ставит только блок
      // «Изменения»».
      const c = '/p/docs/c.md';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileLook(job, a, MdLook.changes);
      expect(opened.withFileRenamed(job, a, c).fileTabs[job]!.changes, {c});
      final on = opened.withFileRenamed(job, a, c, same: false).fileTabs[job]!;
      expect(on.files, [c]);
      expect(on.changes, isEmpty);
    });

    // Task 394, review: the next page pressed in the Explorer opened at the
    // slide the one before was left at.
    test('a fleeting tab gone on to another file leaves the place behind', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const one = '/p/one.html';
      const two = '/p/two.html';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFilePlace(job, a, 9)
          .withFileOpened(job, one)
          .withFilePlace(job, one, 640, anchor: '#/3');
      final on = opened
          .withFileRenamed(job, one, two, same: false)
          .fileTabs[job]!;
      expect(on.files, [a, two]);
      expect(on.places, {a: 9});
      expect(on.anchors, isEmpty);
    });

    // Task 410: on Linux a page's tab is kept across a restart while the
    // window may show pages, and let go once it may not.
    test("on Linux a page's tab is read back while pages may be shown", () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final was = linuxPagesInTabs;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        linuxPagesInTabs = was;
      });
      const page = '/p/one.html';
      var may = true;
      linuxPagesInTabs = () => may;
      final stored = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, page)
          .encode();
      expect(WindowLayout.decode(stored)!.fileTabs[job]!.files, [a, page]);
      may = false;
      expect(WindowLayout.decode(stored)!.fileTabs[job]!.files, [a]);
    });

    test('a tab remembers where it was read across a restart', () {
      // The owner's word of 2026-11-11: «да, помни через рестарт».
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, b)
          .withFilePlace(job, a, 120)
          .withFilePlace(job, b, 7);
      expect(opened.fileTabs[job]!.places, {a: 120, b: 7});
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs, opened.fileTabs);
      expect(read.fileTabs[job]!.places, {a: 120, b: 7});
      expect(
        opened
            .withFileShown(job, a)
            .withFileLook(job, a, MdLook.source)
            .fileTabs[job]!
            .places,
        {a: 120, b: 7},
      );
      expect(opened.withFileOpened(job, a).fileTabs[job]!.places[a], 120);
      expect(opened.withFileClosed(job, a).fileTabs[job]!.places, {b: 7});
      expect(
        identical(opened.withFilePlace(job, '/p/c.md', 3), opened),
        isTrue,
      );
      expect(identical(opened.withFilePlace(job, a, 120), opened), isTrue);
      expect(identical(opened.withFilePlace(job, a, -1), opened), isTrue);
      final fresh = WindowLayout.initial.withFileOpened(job, a);
      expect(jsonEncode(fresh.toJson()), isNot(contains('places')));
    });

    // Task 394: an html page's place is its scroll and its anchor.
    test("a page remembers its scroll and its anchor across a restart", () {
      // A page has a tab of its own on macOS alone.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const page = '/p/deck.html';
      const c = '/p/docs/deck.html';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, page)
          .withFilePlace(job, page, 640, anchor: '#/3')
          .withFilePlace(job, a, 9);
      expect(opened.fileTabs[job]!.places, {page: 640, a: 9});
      expect(opened.fileTabs[job]!.anchors, {page: '#/3'});
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs, opened.fileTabs);
      expect(read.fileTabs[job]!.anchors, {page: '#/3'});
      expect(
        identical(opened.withFilePlace(job, page, 640, anchor: '#/3'), opened),
        isTrue,
      );
      // A new anchor, or none, replaces it.
      expect(
        opened
            .withFilePlace(job, page, 640, anchor: '#/4')
            .fileTabs[job]!
            .anchors,
        {page: '#/4'},
      );
      for (final none in [null, '', '#', 'two']) {
        expect(
          opened
              .withFilePlace(job, page, 640, anchor: none)
              .fileTabs[job]!
              .anchors,
          isEmpty,
          reason: '$none',
        );
      }
      // It goes where the tab goes, and with it.
      expect(opened.withFileRenamed(job, page, c).fileTabs[job]!.anchors, {
        c: '#/3',
      });
      expect(opened.withFileMoved(job, page, 0).fileTabs[job]!.anchors, {
        page: '#/3',
      });
      expect(opened.withFileShown(job, a).fileTabs[job]!.anchors, {
        page: '#/3',
      });
      expect(opened.withFileClosed(job, page).fileTabs[job]!.anchors, isEmpty);
      expect(
        jsonEncode(opened.withFilePlace(job, page, 0).toJson()),
        isNot(contains('anchors')),
      );
    });

    // Task 406: the place is the page's parameters too, `?…#…`, as a link
    // to it names them; read back after a restart (the review of its
    // design, finding 1).
    test("a page's parameters live with its section across a restart", () {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const page = '/p/deck.html';
      final base = WindowLayout.initial.withFileOpened(job, page);
      for (final place in ['?lang=ru', '?lang=ru#/3', '#/3', '?a=1&b=2']) {
        final opened = base.withFilePlace(job, page, 0, anchor: place);
        expect(opened.fileTabs[job]!.anchors, {page: place}, reason: place);
        final read = WindowLayout.decode(opened.encode())!;
        expect(read.fileTabs[job]!.anchors, {page: place}, reason: place);
      }
      for (final none in ['?', '#', 'lang=ru']) {
        expect(
          base.withFilePlace(job, page, 0, anchor: none).fileTabs[job]!.anchors,
          isEmpty,
          reason: none,
        );
      }
      expect(isPagePlace('?x'), isTrue);
      expect(isPagePlace('#x'), isTrue);
      expect(isPagePlace('?'), isFalse);
      expect(isPagePlace('x#y'), isFalse);
    });

    test('a stored anchor of no open file, or no anchor, is let go', () {
      final stored = WindowLayout.initial.withFileOpened(job, a).toJson();
      (stored['file_tabs'] as Map)[job] = {
        'files': [a],
        'anchors': {a: '#top', b: '#x', 'odd': '#y'},
      };
      expect(WindowLayout.decode(jsonEncode(stored))!.fileTabs[job]!.anchors, {
        a: '#top',
      });
      for (final odd in ['top', '#', 3, null]) {
        (stored['file_tabs'] as Map)[job] = {
          'files': [a],
          'anchors': {a: odd},
        };
        expect(
          WindowLayout.decode(jsonEncode(stored))!.fileTabs[job]!.anchors,
          isEmpty,
          reason: '$odd',
        );
      }
    });

    test('a stored place of no open file, or no offset, is let go', () {
      final stored = WindowLayout.initial.withFileOpened(job, a).toJson();
      (stored['file_tabs'] as Map)[job] = {
        'files': [a],
        'places': {a: 5, b: 9, '/p/c.md': 'x', 'odd': -2},
      };
      expect(WindowLayout.decode(jsonEncode(stored))!.fileTabs[job]!.places, {
        a: 5,
      });
      (stored['file_tabs'] as Map)[job] = {
        'files': [a],
        'places': {a: -1},
      };
      expect(
        WindowLayout.decode(jsonEncode(stored))!.fileTabs[job]!.places,
        isEmpty,
      );
      (stored['file_tabs'] as Map)[job] = {
        'files': [a],
        'places': [a],
      };
      expect(
        WindowLayout.decode(jsonEncode(stored))!.fileTabs[job]!.places,
        isEmpty,
      );
    });

    test('the looks the builds before wrote are let go: every tab text', () {
      final stored = WindowLayout.initial.withFileOpened(job, a).toJson();
      (stored['file_tabs'] as Map)[job] = {
        'files': [a],
        'texts': [a],
      };
      final read = WindowLayout.decode(jsonEncode(stored))!;
      expect(read.fileTabs[job], const FileTabs(files: [a]));
    });

    test("a tracker task's tab is kept with the files", () {
      const task = 'tracker:/p#13';
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(job, task);
      final read = WindowLayout.decode(jsonEncode(opened.toJson()))!;
      expect(read.fileTabs[job], const FileTabs(files: [a, task], shown: task));
    });

    // The tracker block took them over (task 82, «Вкладки „Отложенные“ и
    // „Архив“» of
    // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`).
    test('a saved layout with the archive and deferred tabs opens without '
        'them', () {
      const archive = 'tracker-archive:/p';
      const deferred = 'tracker-deferred:/p';
      WindowLayout read(List<String> files, String shown) =>
          WindowLayout.decode(
            jsonEncode({
              'file_tabs': {
                job: {'files': files, 'shown': shown},
              },
            }),
          )!;
      // The one shown gives way to the tab before it.
      expect(
        read([a, archive, deferred, b], archive).fileTabs[job],
        const FileTabs(files: [a, b], shown: a),
      );
      // None before it: the one after it.
      expect(
        read([deferred, archive, b], deferred).fileTabs[job],
        const FileTabs(files: [b], shown: b),
      );
      // One not shown goes, the one shown stays.
      expect(
        read([a, deferred, b], b).fileTabs[job],
        const FileTabs(files: [a, b], shown: b),
      );
      // Nothing left: no row.
      expect(read([archive, deferred], archive).fileTabs, isEmpty);
    });

    // Its draft waits on the disk over the quit (task 336): the tab is kept
    // over a restart, where it stood, and the window lets go of one whose
    // draft is gone.
    test("a new tracker item's tab is kept over a restart, and goes when "
        'its draft is gone', () {
      const made = 'tracker-new:/p#d1';
      const epic = 'tracker-new:/p#d2@epic';
      final opened = WindowLayout.initial
          .withFileOpened(job, made)
          .withFileOpened(job, a)
          .withFileOpened(job, epic);
      final read = WindowLayout.decode(jsonEncode(opened.toJson()))!;
      expect(
        read.fileTabs[job],
        const FileTabs(files: [made, a, epic], shown: epic),
      );

      expect(identical(read.withNewItemTabsKept((_) => true), read), isTrue);
      // On the bar both stand before the file.
      expect(
        read.withNewItemTabsKept((path) => path == made).fileTabs[job],
        const FileTabs(files: [made, a], shown: made),
      );
      expect(read.withNewItemTabsKept((_) => false).fileTabs[job]?.files, [a]);
    });

    test('no tabs, no key written', () {
      expect(WindowLayout.initial.toJson().containsKey('file_tabs'), isFalse);
    });

    test('a stored tab of another shape is dropped', () {
      final stored = {
        ...WindowLayout.initial.toJson(),
        'file_tabs': {
          'evil:x': {
            'files': [a],
          },
          'job:nothex!': {
            'files': [a],
          },
          job: {
            'files': [a, 'docs/b.md', '/p/c.csv', a, b],
            'shown': '/p/elsewhere.md',
          },
          other: {'files': <String>[]},
          'thread:0123abcd-0123-4567-89ab-0123456789ab': {
            'files': ['/p/UP.MD'],
            'shown': '/p/UP.MD',
          },
        },
      };
      final read = WindowLayout.fromJson(jsonDecode(jsonEncode(stored)))!;
      expect(read.fileTabs.keys, [
        job,
        'thread:0123abcd-0123-4567-89ab-0123456789ab',
      ]);
      expect(read.fileTabs[job], const FileTabs(files: [a, b]));
      expect(
        read.fileTabs['thread:0123abcd-0123-4567-89ab-0123456789ab']!.shown,
        '/p/UP.MD',
      );
    });

    test('a picture\'s tab survives a restart', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, '/p/shot.PNG')
          .withFileOpened(job, '/p/b.webp')
          .withFileOpened(job, '/p/c.tiff');
      final read = WindowLayout.decode(opened.encode())!;
      expect(read.fileTabs[job]!.files, ['/p/shot.PNG', '/p/b.webp']);
    });

    test('tabs of rows gone are dropped, the rest kept', () {
      final opened = WindowLayout.initial
          .withFileOpened(job, a)
          .withFileOpened(other, b);
      final kept = opened.withFileTabsKept((key) => key == job);
      expect(kept.fileTabs.keys, [job]);
      expect(identical(opened.withFileTabsKept((_) => true), opened), isTrue);
    });

    test('other changes keep the tabs', () {
      final opened = WindowLayout.initial.withFileOpened(job, a);
      expect(
        opened.showing(DashboardSection.settings).fileTabs,
        opened.fileTabs,
      );
      expect(opened.withTerminals(const []).fileTabs, opened.fileTabs);
      expect(opened.seeded(null).fileTabs, opened.fileTabs);
      expect(opened.withCodeEditor('x').fileTabs, opened.fileTabs);
      expect(opened.withSignsMove(false).fileTabs, opened.fileTabs);
    });

    group('tasks held', () {
      // Task 62 of the tracker: «если задач несколько, то все в порядке
      // взятия в работу»; one let go no longer stays (task 125). One taken
      // opens no tab: «сейчас когда сессия береёт эпик/задачи, их вкладки
      // открываются. пусть не открываются» (the owner, 2026-12-27, task 576).
      const t13 = 'tracker:/p#13';
      const t9 = 'tracker:/p#9';
      const t4 = 'tracker:/q#4';

      /// Each of [paths] the row [key] holds opened by the owner, what was
      /// shown there shown again.
      WindowLayout opens(WindowLayout layout, String key, List<String> paths) {
        final shown = layout.fileTabs[key]?.shown;
        return paths
            .fold(layout, (layout, path) => layout.withFileOpened(key, path))
            .withFileShown(key, shown);
      }

      test('a task taken is held and opens no tab', () {
        final opened = WindowLayout.initial.withFileOpened(job, a);
        final held = opened.withTasksHeld({
          job: [t13],
        });
        expect(
          held.fileTabs[job],
          const FileTabs(files: [a], shown: a, held: [t13]),
        );
        expect(
          WindowLayout.initial.withTasksHeld({
            other: [t13],
          }).fileTabs[other],
          const FileTabs(files: [], held: [t13]),
        );
        // Opened by the owner, it stands first, right of the console.
        expect(
          held.withFileOpened(job, t13).fileTabs[job],
          const FileTabs(files: [t13, a], shown: t13, held: [t13]),
        );
      });

      test('one more task taken leaves the tabs open as they are', () {
        final one = opens(
          WindowLayout.initial.withFileOpened(job, a).withTasksHeld({
            job: [t13],
          }),
          job,
          [t13],
        );
        expect(
          one.withTasksHeld({
            job: [t13, t9],
          }).fileTabs[job],
          const FileTabs(files: [t13, a], shown: a, held: [t13, t9]),
        );
      });

      // Task 576, requirement 3: what is open stays open.
      test("the item read on its project's page opens beside the console of "
          'the session that took it, the files stay', () {
        const page = 'project-page:/q';
        final centre = WindowLayout.initial
            .showing(DashboardSection.overview, project: '/q')
            .withFileOpened(page, b)
            .withFileOpened(page, t4);
        WindowLayout taken({bool stays = false}) => centre.withTasksHeld(
          {
            job: [t4],
          },
          read: (key: page, path: t4, stays: stays),
        );
        final held = taken();
        expect(held.fileTabs[job], const FileTabs(files: [t4], held: [t4]));
        expect(held.fileTabs[page]?.files, [b]);
        // Its session has no console here: it is read on (task 623).
        final stays = taken(stays: true);
        expect(stays.fileTabs[job], const FileTabs(files: [], held: [t4]));
        expect(stays.fileTabs[page], centre.fileTabs[page]);
      });

      test("an item on its project's page, not read, opens no tab", () {
        const page = 'project-page:/p';
        final held = WindowLayout.initial
            .withFileOpened(page, t13)
            .showing(DashboardSection.settings)
            .withTasksHeld({
              job: [t13],
            });
        expect(held.fileTabs[job], const FileTabs(files: [], held: [t13]));
      });

      test('a tab like any beside another console stays there, none opens '
          "beside its holder's", () {
        final held = WindowLayout.initial
            .withFileOpened(other, t13)
            .withTasksHeld({
              job: [t13],
            });
        expect(held.fileTabs[other], const FileTabs(files: [t13], shown: t13));
        expect(held.fileTabs[job], const FileTabs(files: [], held: [t13]));
      });

      test('tasks stand in the order taken, not by their numbers', () {
        final first = WindowLayout.initial.withTasksHeld({
          job: [t13],
        });
        final both = first.withTasksHeld({
          job: [t9, t13],
        });
        expect(both.fileTabs[job]!.held, [t13, t9]);
        // Opened in another order, they stand in that one.
        expect(opens(both, job, [t9, t13]).fileTabs[job]!.files, [t13, t9]);
        // Those that come in one list keep its order.
        expect(
          WindowLayout.initial
              .withTasksHeld({
                job: [t9, t13],
              })
              .fileTabs[job]!
              .held,
          [t9, t13],
        );
      });

      // «Сессия отпускает пункт» of
      // `docs/records/2026-12-05-tracker-tab-rework-design.md` (task 125).
      test('a task let go leaves the row; shown, the console is', () {
        final held = opens(
          WindowLayout.initial.withFileOpened(job, a).withTasksHeld({
            job: [t13, t9],
          }),
          job,
          [t13, t9],
        );
        expect(held.fileTabs[job]!.files, [t13, t9, a]);
        final let = held.withTasksHeld({
          job: [t9],
        });
        expect(
          let.fileTabs[job],
          const FileTabs(files: [t9, a], shown: a, held: [t9]),
        );
        final shown = let.withFileShown(job, t9).withTasksHeld(const {});
        expect(shown.fileTabs[job], const FileTabs(files: [a]));
        // A row with nothing else open has no tabs left.
        expect(
          WindowLayout.initial
              .withTasksHeld({
                job: [t13],
              })
              .withTasksHeld(const {})
              .fileTabs[job],
          isNull,
        );
      });

      test("a task's tab moves to its project's page, not shown", () {
        const to = 'project-page:/p';
        final opened = WindowLayout.initial
            .withFileOpened(job, t13)
            .withFileOpened(job, t9)
            .withFileOpened(to, a);
        final moved = opened.withTrackerTabMoved(job, t13, to);
        expect(moved.fileTabs[job], const FileTabs(files: [t9], shown: t9));
        expect(moved.fileTabs[to], FileTabs(files: [a, t13], shown: a));
        expect(
          identical(moved.withTrackerTabMoved(job, t13, to), moved),
          isTrue,
        );
      });

      test('a task open already as a tab goes among those held', () {
        final opened = WindowLayout.initial
            .withFileOpened(job, a)
            .withFileOpened(job, t13)
            .withFileLook(job, a, MdLook.source)
            .withFilePlace(job, a, 5);
        final held = opened.withTasksHeld({
          job: [t13],
        });
        expect(
          held.fileTabs[job],
          const FileTabs(
            files: [t13, a],
            shown: t13,
            held: [t13],
            sources: {a},
            places: {a: 5},
          ),
        );
      });

      // So does a conversation of codex gone from the window's terminal to
      // codex's server: its row's key changes (task 576).
      test('a task taken by another session moves to its row, open as it '
          'was', () {
        const terminal = 'terminal:t1';
        const thread = 'thread:0123';
        for (final (from, to) in [
          (job, other),
          (other, job),
          (terminal, thread),
          (thread, terminal),
        ]) {
          final held = opens(
            WindowLayout.initial.withTasksHeld({
              from: [t13],
            }),
            from,
            [t13],
          );
          final moved = held.withTasksHeld({
            to: [t13],
          });
          expect(moved.fileTabs[from], isNull);
          expect(
            moved.fileTabs[to],
            const FileTabs(files: [t13], held: [t13]),
            reason: '$from to $to',
          );
        }
      });

      test('a task whose holder cannot be judged keeps its place', () {
        final held = WindowLayout.initial.withTasksHeld({
          job: [t13, t4],
        });
        final kept = held.withTasksHeld(
          {
            job: [t13],
          },
          unsure: {t4},
        );
        expect(identical(kept, held), isTrue);
        // Kept, it does not go behind a task taken since.
        final later = held.withTasksHeld(
          {
            job: [t9],
          },
          unsure: {t13, t4},
        );
        expect(later.fileTabs[job]!.held, [t13, t4, t9]);
      });

      test('nothing new, the same layout', () {
        final held = WindowLayout.initial.withFileOpened(job, a).withTasksHeld({
          job: [t13],
        });
        expect(
          identical(
            held.withTasksHeld({
              job: [t13],
            }),
            held,
          ),
          isTrue,
        );
        final opened = WindowLayout.initial.withFileOpened(job, a);
        expect(identical(opened.withTasksHeld(const {}), opened), isTrue);
      });

      test('a tab held is not carried, and none is carried among them', () {
        final held = WindowLayout.initial
            .withFileOpened(job, a)
            .withFileOpened(job, b)
            .withTasksHeld({
              job: [t13, t9],
            })
            .withFileOpened(job, t13)
            .withFileOpened(job, t9);
        expect(held.fileTabs[job]!.files, [t13, t9, a, b]);
        expect(identical(held.withFileMoved(job, t13, 3), held), isTrue);
        expect(held.withFileMoved(job, b, 0).fileTabs[job]!.files, [
          t13,
          t9,
          b,
          a,
        ]);
        expect(held.withFileMoved(job, b, 2).fileTabs[job]!.files, [
          t13,
          t9,
          b,
          a,
        ]);
      });

      test('a tab held renamed keeps the held ones in order', () {
        final held = opens(
          WindowLayout.initial.withFileOpened(job, a).withTasksHeld({
            job: [t13, t9],
          }),
          job,
          [t13, t9],
        );
        expect(
          held.withFileRenamed(job, t9, t4).fileTabs[job],
          const FileTabs(files: [t13, t4, a], shown: a, held: [t13, t4]),
        );
      });

      // Task 507: left of the first tab of the owner's own stand those held,
      // and past them the console.
      test('closing the first tab after the held ones shows the console', () {
        final held = WindowLayout.initial
            .withFileOpened(job, a)
            .withFileOpened(job, b)
            .withTasksHeld({
              job: [t13, t9],
            })
            .withFileOpened(job, t13)
            .withFileOpened(job, t9);
        final closed = held.withFileShown(job, a).withFileClosed(job, a);
        expect(closed.fileTabs[job]!.files, [t13, t9, b]);
        expect(closed.fileTabs[job]!.shown, isNull);
        // The only one of his own goes the same way.
        expect(
          closed
              .withFileShown(job, b)
              .withFileClosed(job, b)
              .fileTabs[job]!
              .shown,
          isNull,
        );
        // The next ones show the tab on their left, and one held as before.
        expect(
          held
              .withFileShown(job, b)
              .withFileClosed(job, b)
              .fileTabs[job]!
              .shown,
          a,
        );
        expect(
          held
              .withFileShown(job, t9)
              .withFileClosed(job, t9)
              .fileTabs[job]!
              .shown,
          t13,
        );
        // Closed while another is shown, it changes nothing in sight.
        expect(
          held
              .withFileShown(job, t9)
              .withFileClosed(job, a)
              .fileTabs[job]!
              .shown,
          t9,
        );
      });

      // Task 238, requirement 8: «Пока сессия держит пункт, закрытая
      // вкладка сама не возвращается».
      group('closed while held', () {
        final held = opens(
          WindowLayout.initial.withFileOpened(job, a).withTasksHeld({
            job: [t13, t9],
          }),
          job,
          [t13, t9],
        );

        test('the same tasks held do not bring a closed tab back', () {
          final closed = held.withFileClosed(job, t13);
          final again = closed.withTasksHeld({
            job: [t13, t9],
          });
          expect(again.fileTabs[job]!.files, [t9, a]);
          expect(again.fileTabs[job]!.held, [t13, t9]);
        });

        test('a tab closed stays held, open no longer', () {
          final closed = held.withFileClosed(job, t13);
          expect(
            closed.fileTabs[job],
            const FileTabs(files: [t9, a], shown: a, held: [t13, t9]),
          );
          expect(closed.fileTabs[job]!.heldOpen, [t9]);
          expect(held.fileTabs[job]!.heldOpen, [t13, t9]);
        });

        test('a row with its held tabs all closed keeps them held', () {
          final only = WindowLayout.initial.withTasksHeld({
            job: [t13],
          });
          final closed = only.withFileOpened(job, t13).withFileClosed(job, t13);
          expect(closed.fileTabs[job], const FileTabs(files: [], held: [t13]));
          expect(
            identical(
              closed.withTasksHeld({
                job: [t13],
              }),
              closed,
            ),
            isTrue,
          );
        });

        // Open or closed before, taken again it opens no tab (task 576).
        test('let go, its tab goes; taken again, it opens none', () {
          final let = held.withTasksHeld({
            job: [t9],
          });
          expect(
            let.fileTabs[job],
            const FileTabs(files: [t9, a], shown: a, held: [t9]),
          );
          final again = let.withTasksHeld({
            job: [t9, t13],
          });
          expect(again.fileTabs[job]!.files, [t9, a]);
          expect(again.fileTabs[job]!.held, [t9, t13]);
        });

        test('taken by another session, it stays closed there', () {
          final closed = held.withFileClosed(job, t13);
          final moved = closed.withTasksHeld({
            job: [t9],
            other: [t13],
          });
          expect(moved.fileTabs[job]!.held, [t9]);
          expect(moved.fileTabs[other], const FileTabs(files: [], held: [t13]));
        });

        test('one whose holder cannot be judged stays closed', () {
          final closed = held.withFileClosed(job, t13);
          final kept = closed.withTasksHeld(
            {
              job: [t9],
            },
            unsure: {t13},
          );
          expect(identical(kept, closed), isTrue);
        });

        test('opened again, it stands among those held, in their order', () {
          final closed = held.withFileClosed(job, t13);
          final opened = closed.withFileOpened(job, t13);
          expect(
            opened.fileTabs[job],
            const FileTabs(files: [t13, t9, a], shown: t13, held: [t13, t9]),
          );
          final second = held
              .withFileClosed(job, t9)
              .withFileOpened(job, b)
              .withFileOpened(job, t9);
          expect(second.fileTabs[job]!.files, [t13, t9, a, b]);
        });

        test('a file carried stops after the held ones open', () {
          final closed = held.withFileOpened(job, b).withFileClosed(job, t13);
          expect(closed.fileTabs[job]!.files, [t9, a, b]);
          expect(closed.withFileMoved(job, b, 0).fileTabs[job]!.files, [
            t9,
            b,
            a,
          ]);
          expect(identical(closed.withFileMoved(job, t9, 2), closed), isTrue);
        });

        // The review of task 623: the order they were opened in is not the
        // order they stand in.
        test('a tab shown and closed gives way to the one on its left on the '
            'bar', () {
          const c = 'tracker:/p#5', d = 'tracker:/p#6';
          final tabs = held
              .withFileOpened(job, c)
              .withFileOpened(job, b)
              .withFileOpened(job, d);
          expect(tabs.fileTabs[job]!.barOrder, [t13, t9, c, d, a, b]);
          String? left(String path) => tabs
              .withFileShown(job, path)
              .withFileClosed(job, path)
              .fileTabs[job]!
              .shown;
          expect(left(d), c);
          expect(left(a), d);
          expect(left(b), a);
          expect(left(c), isNull, reason: 'the first after those held');
          expect(left(t9), t13);
          expect(left(t13), isNull);
        });

        test('a row with its held tabs closed survives a restart', () {
          final closed = WindowLayout.initial
              .withTasksHeld({
                job: [t13, t9],
              })
              .withFileOpened(job, t13)
              .withFileClosed(job, t13);
          final read = WindowLayout.decode(closed.encode())!;
          expect(
            read.fileTabs[job],
            const FileTabs(files: [], held: [t13, t9]),
          );
          final some = held.withFileClosed(job, t13);
          expect(WindowLayout.decode(some.encode())!.fileTabs, some.fileTabs);
        });
      });

      test('the tasks held and their order survive a restart', () {
        final held = WindowLayout.initial
            .withFileOpened(job, a)
            .withTasksHeld({
              job: [t13],
            })
            .withTasksHeld({
              job: [t13, t9],
            });
        final read = WindowLayout.decode(held.encode())!;
        expect(read.fileTabs, held.fileTabs);
        expect(read.fileTabs[job]!.held, [t13, t9]);
        final none = WindowLayout.initial.withFileOpened(job, a);
        expect(jsonEncode(none.toJson()), isNot(contains('held')));
      });

      test('a stored held tab must be a task, and stands first open', () {
        final stored = WindowLayout.initial.withFileOpened(job, a).toJson();
        (stored['file_tabs'] as Map)[job] = {
          'files': [a, t9, t13],
          'held': [t13, a, t13, t4, 'x'],
        };
        final read = WindowLayout.decode(jsonEncode(stored))!;
        // Closed while held (task 238): [t4] held, its tab not open.
        expect(
          read.fileTabs[job],
          const FileTabs(files: [t13, a, t9], held: [t13, t4]),
        );
      });

      // A layout of the builds before task 238, whose tabs held were all
      // open, reads as it did.
      test('a layout written before task 238 reads as it did', () {
        final stored = {
          ...WindowLayout.initial.toJson(),
          'file_tabs': {
            job: {
              'files': [a, t9, t13],
              'shown': t9,
              'held': [t13, t9],
              'sources': [a],
              'places': {a: 3},
            },
            other: {
              'files': [b],
            },
          },
        };
        final read = WindowLayout.decode(jsonEncode(stored))!;
        expect(
          read.fileTabs[job],
          const FileTabs(
            files: [t13, t9, a],
            shown: t9,
            held: [t13, t9],
            sources: {a},
            places: {a: 3},
          ),
        );
        expect(read.fileTabs[other], const FileTabs(files: [b]));
      });
    });

    test('a key names a job, a thread or a terminal of the right shape', () {
      expect(isFileTabsKey(job), isTrue);
      expect(isFileTabsKey(other), isTrue);
      expect(
        isFileTabsKey('thread:0123abcd-0123-4567-89ab-0123456789ab'),
        isTrue,
      );
      expect(isFileTabsKey('job:t89abcdef'), isFalse);
      expect(isFileTabsKey('terminal:0123abcd'), isFalse);
      expect(isFileTabsKey('0123abcd'), isFalse);
      // A page of the centre (task 77), by its section's name.
      for (final section in DashboardSection.values) {
        expect(isFileTabsKey('page:${section.name}'), isTrue);
      }
      expect(isFileTabsKey('page:mystery'), isFalse);
    });

    /// The files open over a page outlive a restart, as a row's do (task 77,
    /// review): Settings showed the standard, and after a restart it did not.
    test("a page's tabs are read back", () {
      const settings = 'page:settings';
      const a = '/Users/owner/Library/Application Support/Saqlume/workflow.md';
      final written = WindowLayout.initial.withFileOpened(settings, a);
      final read = WindowLayout.decode(written.encode())!;
      expect(read.fileTabs[settings], const FileTabs(files: [a], shown: a));
    });
  });
}

const _beforeTabs = {
  'version': 1,
  'left': ['devices'],
  'right': ['charts', 'alerts', 'processes', 'todo'],
  'console': ['git', 'worktrees'],
  'hidden': ['processes'],
  'chart_rows': [],
};

/// Tabs a build wrote that this one reads in part: a block said twice, one
/// no tab holds, the World given a block, a tab and blocks it does not know.
const _tabsSaidWrong = {
  'left': ['git'],
  'tabs': [
    {
      'id': 'health',
      'blocks': ['charts', 'git', 'alerts', 'sleep'],
    },
    {
      'id': 'world',
      'blocks': ['processes'],
    },
    {
      'id': 'mystery',
      'blocks': ['devices'],
    },
    {
      'id': 'todo',
      'blocks': ['todo', 'charts', 'nonsense'],
    },
  ],
};
