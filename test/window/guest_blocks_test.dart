import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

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

const _tracked = '/Users/owner/tracked';
const _bare = '/Users/owner/bare';

/// The panels of a project with no tracker (task 588): the Tracker tab holds
/// nothing and takes nothing, and the blocks carried to it from elsewhere are
/// guests in their home tabs, «показать на родных вкладках» (the owner,
/// 2026-12-27).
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
      layout.atPlace(_bare, trackerAway: true);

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
    expect(written(bare(WindowLayout.initial)).trackerAway, isFalse);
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
      final away = bare(withGuests([_git, _devices, _routines, _alerts]));
      expect(away.blocksOf(PanelTab.source), [_worktrees, _changes, _git]);
      expect(away.blocksOf(PanelTab.health), [
        _alerts,
        _charts,
        _processes,
        _devices,
        _loadDesk,
      ]);
      expect(away.blocksOf(PanelTab.routines), [
        CompactBlockKind.trackerRoutineManual,
        CompactBlockKind.trackerRoutineOnce,
        _routines,
        CompactBlockKind.trackerRoutineArchive,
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

    test('carried away from its home tab leaves the Tracker', () {
      final guests = withGuests([_git, _devices]);
      for (final moved in [
        bare(guests).carriedToLeft(_git),
        bare(guests).carriedToTab(_git, PanelTab.health),
      ]) {
        expect(moved.blocksOf(PanelTab.source), [_worktrees, _changes]);
        expect(tracked(moved).blocksOf(PanelTab.tracker), [..._own, _devices]);
        expect(tracked(moved).tabOf(_git), moved.tabOf(_git));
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
      expect(tracked(off).tallOn(PanelTab.tracker), isNull);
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
