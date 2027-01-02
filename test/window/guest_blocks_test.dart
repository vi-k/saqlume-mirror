import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/where_it_stands.dart';

const _alerts = CompactBlockKind.alerts;
const _charts = CompactBlockKind.charts;
const _processes = CompactBlockKind.processes;
const _devices = CompactBlockKind.devices;
const _loadDesk = CompactBlockKind.loadDesk;
const _worktrees = CompactBlockKind.worktrees;
const _changes = CompactBlockKind.changes;
const _git = CompactBlockKind.git;
const _openFiles = CompactBlockKind.openFiles;
const _mainFiles = CompactBlockKind.mainFiles;
const _files = CompactBlockKind.files;
const _backlog = CompactBlockKind.trackerBacklog;
const _routines = CompactBlockKind.trackerRoutine;

const _own = [
  CompactBlockKind.trackerReleases,
  CompactBlockKind.trackerWorking,
  _backlog,
  CompactBlockKind.trackerDeferred,
  CompactBlockKind.trackerArchive,
];

const _ownRoutines = [
  CompactBlockKind.trackerRoutineManual,
  CompactBlockKind.trackerRoutineOnce,
  _routines,
  CompactBlockKind.trackerRoutineEvent,
  CompactBlockKind.trackerRoutineArchive,
];

const _tracked = '/Users/owner/tracked';
const _bare = '/Users/owner/bare';

/// The panels of a project with no tracker: the Tracker tab (task 588) and
/// the Routines tab (task 591) hold nothing and take nothing, and the blocks
/// carried to them from elsewhere are guests in their home tabs, «показать на
/// родных вкладках» (the owner, 2026-12-27).
void main() {
  /// A fresh layout with [guests] carried to the Tracker, at a project with
  /// one.
  WindowLayout withGuests(List<CompactBlockKind> guests) {
    var layout = WindowLayout.initial.atPlace(_tracked);
    for (final kind in guests) {
      layout = layout.carriedToTab(kind, PanelTab.tracker);
    }
    return layout;
  }

  WindowLayout bare(WindowLayout layout) =>
      layout.atPlace(_bare, missing: {TabNeed.tracker, TabNeed.routines});

  WindowLayout tracked(WindowLayout layout) => layout.atPlace(_tracked);

  WindowLayout written(WindowLayout layout) => WindowLayout.fromJson(
    jsonDecode(jsonEncode(layout.toJson())) as Map<String, Object?>,
  )!;

  test('with no tracker its tab holds no block, and with one again they '
      'stand as they stood', () {
    final layout = WindowLayout.initial.carriedToTab(
      _backlog,
      PanelTab.tracker,
      beside: CompactBlockKind.trackerReleases,
      before: true,
    );
    final stood = layout.blocksOf(PanelTab.tracker);
    expect(stood.first, _backlog);

    final away = bare(layout);
    expect(away.blocksOf(PanelTab.tracker), isEmpty);
    expect(away.tabOf(_backlog), PanelTab.tracker);
    expect(away.toJson(), layout.atPlace(_bare).toJson());

    expect(tracked(away).blocksOf(PanelTab.tracker), stood);
  });

  test('a layout read comes up as with a tracker', () {
    expect(written(bare(WindowLayout.initial)).missing, isEmpty);
  });

  test('its tab takes no block, its own neither', () {
    final away = bare(WindowLayout.initial.carriedToLeft(_backlog));
    expect(away.takesBlocks(PanelTab.tracker), isFalse);
    expect(away.takesBlocks(PanelTab.health), isTrue);
    expect(away.takesBlocks(PanelTab.changes), isFalse);
    for (final kind in [_git, _backlog]) {
      expect(
        identical(away.carriedToTab(kind, PanelTab.tracker), away),
        isTrue,
        reason: '$kind',
      );
    }
    expect(tracked(away).takesBlocks(PanelTab.tracker), isTrue);
  });

  group('a block carried to the Tracker', () {
    test('is a guest where a fresh layout has it', () {
      final away = bare(withGuests([_git, _devices, _alerts]));
      expect(away.blocksOf(PanelTab.source), [_worktrees, _changes, _git]);
      expect(away.blocksOf(PanelTab.health), [
        _alerts,
        _charts,
        _processes,
        _devices,
      ]);
      expect(away.tabOf(_git), PanelTab.source);
      expect(away.blocksOf(PanelTab.tracker), isEmpty);
    });

    test('is back in its place with a tracker', () {
      final layout = withGuests([_git, _devices]);
      expect(tracked(bare(layout)).toJson(), layout.toJson());
      expect(tracked(bare(layout)).blocksOf(PanelTab.tracker), [
        ..._own,
        _git,
        _devices,
      ]);
    });

    test('stands in a home tab every other block left', () {
      final away = bare(
        withGuests([_git]).carriedToLeft(_worktrees).carriedToLeft(_changes),
      );
      expect(away.blocksOf(PanelTab.source), [_git]);
    });

    test('carried away from its home tab stays on the Tracker too', () {
      final guests = withGuests([_git, _devices]);
      for (final moved in [
        bare(guests).carriedToLeft(_git),
        bare(guests).carriedToTab(_git, PanelTab.health),
      ]) {
        expect(moved.blocksOf(PanelTab.source), [_worktrees, _changes]);
        expect(tracked(moved).blocksOf(PanelTab.tracker), [
          ..._own,
          _git,
          _devices,
        ]);
        expect(tracked(moved).standsOn(_git, moved.tabOf(_git)), isTrue);
      }
    });

    test('moved in its home tab stays the Tracker\'s', () {
      final moved = bare(
        withGuests([_git]),
      ).carriedToTab(_git, PanelTab.source, beside: _worktrees, before: true);
      expect(moved.blocksOf(PanelTab.source), [_git, _worktrees, _changes]);
      expect(tracked(moved).blocksOf(PanelTab.source), [_worktrees, _changes]);
      expect(tracked(moved).blocksOf(PanelTab.tracker), [..._own, _git]);
      expect(bare(tracked(moved)).blocksOf(PanelTab.source).first, _git);
    });

    test('has a block put over it and one put under it stay there', () {
      final away = bare(withGuests([_git]));
      for (final before in [true, false]) {
        final put = away.carriedToTab(
          _charts,
          PanelTab.source,
          beside: _git,
          before: before,
        );
        final shown = [
          _worktrees,
          _changes,
          if (before) _charts,
          _git,
          if (!before) _charts,
        ];
        expect(put.blocksOf(PanelTab.source), shown, reason: '$before');
        expect(
          bare(written(put)).blocksOf(PanelTab.source),
          shown,
          reason: '$before, written and read',
        );
        expect(tracked(put).blocksOf(PanelTab.source), [
          _worktrees,
          _changes,
          _charts,
        ]);
      }
    });

    // Task 662: a block goes under the project's queues, guests too.
    test('put down last in the Queues tab stands under the project\'s', () {
      const queues = CompactBlockKind.queues;
      const deviceQueues = CompactBlockKind.deviceQueues;
      const outside = CompactBlockKind.outsideQueues;
      const load = CompactBlockKind.machineLoad;
      final away = bare(withGuests([_loadDesk]));
      expect(away.blocksOf(PanelTab.queues), [
        load,
        _loadDesk,
        deviceQueues,
        outside,
        queues,
      ]);
      final put = away.carriedToTab(_loadDesk, PanelTab.queues);
      const last = [load, deviceQueues, outside, queues, _loadDesk];
      expect(put.blocksOf(PanelTab.queues), last);
      expect(bare(written(put)).blocksOf(PanelTab.queues), last);
      expect(put.guestUnder, {_loadDesk: queues});
    });

    test('put back where a fresh layout has it once its neighbour is gone', () {
      final moved = bare(withGuests([_git]))
          .carriedToTab(_git, PanelTab.source, beside: _worktrees)
          .carriedToLeft(_changes);
      final gone = tracked(moved).carriedToLeft(_worktrees);
      expect(bare(gone).blocksOf(PanelTab.source), [_git]);
    });

    test('carried off the Tracker, its place as a guest is forgotten', () {
      final moved = bare(withGuests([_git]))
          .carriedToTab(_git, PanelTab.source, beside: _worktrees);
      expect(moved.guestUnder, {_git: _worktrees});
      expect(moved.toJson()['guest_under'], {'git': 'worktrees'});
      final off = tracked(moved).carriedToTab(_git, PanelTab.health);
      expect(off.guestUnder, isEmpty);
      expect(off.toJson(), isNot(contains('guest_under')));
    });

    test('tall there and in its home tab is so after a carry', () {
      final layout = bare(withGuests([_git]).withTall(PanelTab.tracker, _git))
          .withTall(PanelTab.source, _git);
      final carried = layout.carriedToLeft(_charts);
      expect(carried.tallOn(PanelTab.source), _git);
      expect(tracked(carried).tallOn(PanelTab.tracker), _git);
      final off = carried.carriedToLeft(_git);
      expect(off.tallOn(PanelTab.source), isNull);
      // It stands on the Tracker still, tall as it was (task 663).
      expect(tracked(off).tallOn(PanelTab.tracker), _git);
    });
  });

  group('the pair of files on the Tracker', () {
    test('stands together, in the order it is stored in', () {
      final layout = withGuests([_files]);
      expect(bare(layout).blocksOf(PanelTab.explorer), [
        _openFiles,
        _mainFiles,
        _files,
      ]);
      final swapped = layout.carriedToTab(
        _files,
        PanelTab.tracker,
        beside: _mainFiles,
        before: true,
      );
      expect(bare(swapped).blocksOf(PanelTab.explorer), [
        _openFiles,
        _files,
        _mainFiles,
      ]);
    });

    test('that changed places as guests stays so', () {
      final swapped = bare(withGuests([_files])).carriedToTab(
        _files,
        PanelTab.explorer,
        beside: _mainFiles,
        before: true,
      );
      const shown = [_openFiles, _files, _mainFiles];
      expect(swapped.blocksOf(PanelTab.explorer), shown);
      expect(bare(tracked(swapped)).blocksOf(PanelTab.explorer), shown);
      expect(bare(written(swapped)).blocksOf(PanelTab.explorer), shown);
      expect(tracked(swapped).blocksOf(PanelTab.tracker), [
        ..._own,
        _mainFiles,
        _files,
      ]);
    });

    // The review of 2026-12-27: the pair went back to the order it is stored
    // in once the block over it was gone.
    test('that changed places stays so once the block over it is gone', () {
      final swapped = bare(withGuests([_files])).carriedToTab(
        _files,
        PanelTab.explorer,
        beside: _mainFiles,
        before: true,
      );
      expect(swapped.guestUnder, {_files: _openFiles, _mainFiles: _files});
      final gone = bare(tracked(swapped).carriedToLeft(_openFiles));
      expect(gone.blocksOf(PanelTab.explorer), [_files, _mainFiles]);
    });
  });

  // «для неё надо сделать тоже самое» (the owner, task 591).
  group('the Routines tab', () {
    // «сценарии разреши без трекера» (the owner, 2026-12-30, task 616).
    test('of a project with a routine and no tracker has its blocks, and the '
        'Tracker has none', () {
      final layout = WindowLayout.initial.atPlace(
        _bare,
        missing: {TabNeed.tracker},
      );
      expect(layout.blocksOf(PanelTab.routines), _ownRoutines);
      expect(layout.takesBlocks(PanelTab.routines), isTrue);
      expect(layout.blocksOf(PanelTab.tracker), isEmpty);
    });

    test('holds no block and takes none, and with a tracker again they stand '
        'as they stood', () {
      final layout = WindowLayout.initial.carriedToTab(
        _routines,
        PanelTab.routines,
        beside: CompactBlockKind.trackerRoutineManual,
        before: true,
      );
      final stood = layout.blocksOf(PanelTab.routines);
      expect(stood.first, _routines);

      final away = bare(layout.carriedToLeft(_ownRoutines.last));
      expect(away.blocksOf(PanelTab.routines), isEmpty);
      expect(away.tabOf(_routines), PanelTab.routines);
      expect(away.left, [_ownRoutines.last]);
      expect(away.takesBlocks(PanelTab.routines), isFalse);
      for (final kind in [_git, _ownRoutines.last]) {
        expect(
          identical(away.carriedToTab(kind, PanelTab.routines), away),
          isTrue,
          reason: '$kind',
        );
      }
      expect(tracked(bare(layout)).blocksOf(PanelTab.routines), stood);
      expect(tracked(away).takesBlocks(PanelTab.routines), isTrue);
    });

    test('has its guests in their home tabs beside the Tracker\'s, each back '
        'in its own', () {
      final layout = withGuests([_git])
          .carriedToTab(_worktrees, PanelTab.routines)
          .carriedToTab(_devices, PanelTab.routines);
      final away = bare(layout);
      expect(away.blocksOf(PanelTab.source), [_worktrees, _changes, _git]);
      expect(away.blocksOf(PanelTab.health), [
        _alerts,
        _charts,
        _processes,
        _devices,
      ]);

      final moved = away.carriedToTab(
        _worktrees,
        PanelTab.source,
        beside: _git,
      );
      const shown = [_changes, _git, _worktrees];
      expect(moved.blocksOf(PanelTab.source), shown);
      expect(bare(written(moved)).blocksOf(PanelTab.source), shown);
      expect(tracked(moved).blocksOf(PanelTab.tracker), [..._own, _git]);
      expect(tracked(moved).blocksOf(PanelTab.routines), [
        ..._ownRoutines,
        _worktrees,
        _devices,
      ]);

      final off = moved.carriedToLeft(_worktrees);
      expect(off.guestUnder.keys, isNot(contains(_worktrees)));
      expect(tracked(off).blocksOf(PanelTab.routines), [
        ..._ownRoutines,
        _worktrees,
        _devices,
      ]);
    });

    test('and the Tracker show nothing of each other, and keep it', () {
      final layout = withGuests([_routines])
          .carriedToTab(_backlog, PanelTab.routines)
          .withTall(PanelTab.tracker, _routines);
      final away = bare(layout);
      for (final tab in PanelTab.values) {
        expect(away.blocksOf(tab), isNot(contains(_routines)), reason: '$tab');
        expect(away.blocksOf(tab), isNot(contains(_backlog)), reason: '$tab');
      }
      final carried = tracked(away.carriedToLeft(_charts));
      expect(carried.tabOf(_routines), PanelTab.tracker);
      expect(carried.tabOf(_backlog), PanelTab.routines);
      expect(carried.tallOn(PanelTab.tracker), _routines);
    });

    test('keeps a guest tall there and in its home tab after a carry', () {
      final layout = bare(
        WindowLayout.initial
            .atPlace(_tracked)
            .carriedToTab(_git, PanelTab.routines)
            .withTall(PanelTab.routines, _git),
      ).withTall(PanelTab.source, _git);
      final carried = layout.carriedToLeft(_charts);
      expect(carried.tallOn(PanelTab.source), _git);
      expect(tracked(carried).tallOn(PanelTab.routines), _git);
    });
  });

  // «тоже самое надо сделать с вкладкой Git» (the owner, task 593).
  group('the Git tab with no repository', () {
    const every = {TabNeed.tracker, TabNeed.repository};

    WindowLayout outside(WindowLayout layout) =>
        layout.atPlace(_bare, missing: {TabNeed.repository});

    WindowLayout neither(WindowLayout layout) =>
        layout.atPlace(_bare, missing: every);

    test('holds no block and takes none, and with one again they stand as '
        'they stood', () {
      final layout = WindowLayout.initial
          .atPlace(_tracked)
          .carriedToTab(_git, PanelTab.source, beside: _worktrees, before: true)
          .carriedToTab(_devices, PanelTab.source);
      final stood = layout.blocksOf(PanelTab.source);
      final away = outside(layout);
      expect(away.blocksOf(PanelTab.source), isEmpty);
      expect(away.takesBlocks(PanelTab.source), isFalse);
      expect(away.takesBlocks(PanelTab.tracker), isTrue);
      expect(
        identical(away.carriedToTab(_charts, PanelTab.source), away),
        isTrue,
      );
      expect(away.blocksOf(PanelTab.health), contains(_devices));
      expect(away.tabOf(_git), PanelTab.source);
      expect(away.toJson(), layout.atPlace(_bare).toJson());
      expect(tracked(away).blocksOf(PanelTab.source), stood);
    });

    test('its own blocks the owner put elsewhere stand there', () {
      final layout = WindowLayout.initial
          .atPlace(_tracked)
          .carriedToLeft(_changes)
          .carriedToTab(_git, PanelTab.health);
      final away = outside(layout);
      expect(away.left, layout.left);
      expect(away.blocksOf(PanelTab.health).last, _git);
    });

    test('a block of its own on the Tracker, and one of the Tracker\'s on it, '
        'by what the project has', () {
      final layout = withGuests([_git]).carriedToTab(_backlog, PanelTab.source);
      final (both, noTracker, noRepository, none) = (
        tracked(layout),
        bare(layout),
        outside(layout),
        neither(layout),
      );
      expect(both.tabOf(_git), PanelTab.tracker);
      expect(both.blocksOf(PanelTab.source), [_worktrees, _changes, _backlog]);
      // Without a tracker the one goes home, and the other stands where it
      // was put.
      expect(noTracker.blocksOf(PanelTab.source), [
        _worktrees,
        _changes,
        _git,
        _backlog,
      ]);
      expect(noTracker.blocksOf(PanelTab.tracker), isEmpty);
      // Without a repository the other way about.
      expect(noRepository.blocksOf(PanelTab.source), isEmpty);
      expect(noRepository.blocksOf(PanelTab.tracker), [..._own, _git]);
      // With neither no tab has them.
      for (final tab in PanelTab.values) {
        expect(none.blocksOf(tab), isNot(contains(_git)), reason: '$tab');
        expect(none.blocksOf(tab), isNot(contains(_backlog)), reason: '$tab');
      }
      for (final each in [noTracker, noRepository, none]) {
        expect(tracked(each).toJson(), both.toJson());
      }
    });

    test('a carry with neither keeps what stands nowhere, and the places of '
        'the guests of other projects', () {
      final placed = bare(withGuests([_git, _devices]))
          .carriedToTab(_git, PanelTab.source, beside: _worktrees)
          .carriedToTab(_devices, PanelTab.health, beside: _alerts);
      expect(placed.guestUnder, {_git: _worktrees, _devices: _alerts});
      final carried = neither(placed).carriedToLeft(_loadDesk);
      expect(carried.guestUnder, placed.guestUnder);
      expect(bare(carried).blocksOf(PanelTab.source), [
        _worktrees,
        _git,
        _changes,
      ]);
      expect(tracked(carried).blocksOf(PanelTab.tracker), [
        ..._own,
        _git,
        _devices,
      ]);
    });

    // The review of the design: a carry of another block wrote the guest's
    // place anew by who is there now, and its own neighbour was forgotten.
    test('a guest under a block that is not here now keeps its place when '
        'another is carried beside', () {
      final layout = withGuests([_devices])
          .carriedToTab(_charts, PanelTab.source);
      // Both are guests of the Health tab with neither, one under the other.
      final placed = neither(layout)
          .carriedToTab(_devices, PanelTab.health, beside: _charts);
      expect(placed.guestUnder[_devices], _charts);
      // With a repository alone the charts are on the Git tab.
      final carried = bare(placed)
          .carriedToTab(_processes, PanelTab.health, beside: _alerts);
      expect(carried.guestUnder[_devices], _charts);
      final again = neither(carried).blocksOf(PanelTab.health);
      expect(again.indexOf(_devices), again.indexOf(_charts) + 1);

      // Moved itself, it is written by where it stands.
      final moved = bare(placed)
          .carriedToTab(_devices, PanelTab.health, beside: _alerts);
      expect(moved.guestUnder[_devices], _alerts);
    });

    // The review of 2026-12-27: the guest kept its place under a block that is
    // not here, and went under the one put below it.
    test('a block put under such a guest, or one over it carried down, stands '
        'where it was put', () {
      final placed = neither(
        withGuests([_charts])
            .carriedToTab(_loadDesk, PanelTab.health)
            .carriedToTab(_devices, PanelTab.source),
      ).carriedToTab(_devices, PanelTab.health, beside: _charts);
      expect(placed.guestUnder[_devices], _charts);

      final under = outside(placed)
          .carriedToTab(_alerts, PanelTab.health, beside: _devices);
      expect(under.blocksOf(PanelTab.health), [
        _processes,
        _devices,
        _alerts,
        _loadDesk,
      ]);
      final down = outside(placed)
          .carriedToTab(_alerts, PanelTab.health, beside: _loadDesk);
      expect(down.blocksOf(PanelTab.health), [
        _processes,
        _devices,
        _loadDesk,
        _alerts,
      ]);
    });

    test('whatever is carried where, and in whichever project, stands beside '
        'the block it was put to, the others in their order', () {
      final random = Random(593);
      for (var round = 0; round < 200; round++) {
        var layout = WindowLayout.initial.atPlace(_tracked);
        final path = <String>[];
        for (var step = 0; step < 25; step++) {
          final missing = {
            for (final need in TabNeed.values)
              if (random.nextBool()) need,
          };
          layout = layout.atPlace('$_bare$missing', missing: missing);
          final open = [
            for (final tab in PanelTab.values)
              if (layout.takesBlocks(tab)) tab,
          ];
          final all = [
            for (final tab in open)
              for (final kind in layout.blocksOf(tab))
                if (!blockIsPinned(kind)) kind,
          ];
          final kind = all[random.nextInt(all.length)];
          final tab = open[random.nextInt(open.length)];
          // The pair of files goes together, by cases of its own.
          if (blockPartner(kind) != null) continue;
          final there = [
            for (final each in layout.blocksOf(tab))
              if (each != kind) each,
          ];
          if (there.isEmpty) continue;
          final beside = there[random.nextInt(there.length)];
          if (blockPartner(beside) != null) continue;
          // Under the block that is always the last nothing goes.
          final before = blockIsPinned(beside) || random.nextBool();
          final want = [...there]
            ..insert(there.indexOf(beside) + (before ? 0 : 1), kind);
          path.add('$missing $kind ${before ? 'over' : 'under'} $beside');
          layout = layout.carriedToTab(
            kind,
            tab,
            beside: beside,
            before: before,
          );
          expect(layout.blocksOf(tab), want, reason: path.join('\n'));
        }
      }
    });
  });

  test('places written by hand that name each other, or no block, are as '
      'none', () {
    final json = withGuests([_files, _git]).toJson()
      ..['guest_under'] = {
        'files': 'mainFiles',
        'mainFiles': 'files',
        'git': 'gone',
        'gone': null,
        'devices': 7,
      };
    final read = bare(WindowLayout.fromJson(json)!);
    expect(read.blocksOf(PanelTab.explorer), [_openFiles, _mainFiles, _files]);
    expect(read.blocksOf(PanelTab.source), [_worktrees, _changes, _git]);
  });
}
