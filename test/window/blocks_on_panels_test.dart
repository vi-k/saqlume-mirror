import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/kept_queues.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_blocks.dart';
import 'package:saqlume/window/window_layout.dart';

const _charts = CompactBlockKind.charts;
const _processes = CompactBlockKind.processes;
const _git = CompactBlockKind.git;
const _openFiles = CompactBlockKind.openFiles;
const _mainFiles = CompactBlockKind.mainFiles;
const _files = CompactBlockKind.files;
const _backlog = CompactBlockKind.trackerBacklog;
const _archive = CompactBlockKind.trackerArchive;
const _deferred = CompactBlockKind.trackerDeferred;
const _queues = CompactBlockKind.queues;
const _outside = CompactBlockKind.outsideQueues;

const _health = PanelTab.health;
const _tracker = PanelTab.tracker;
const _source = PanelTab.source;
const _explorer = PanelTab.explorer;
const _queuesTab = PanelTab.queues;

/// Task 662: a block stands on any number of panels, or on none, and each panel
/// has folds of its own.
void main() {
  final fresh = WindowLayout.initial.atPlace('/a');

  /// Written and read as a restart does, at the same place.
  WindowLayout again(WindowLayout layout) => WindowLayout.decode(
    layout.encode(),
  )!.atPlace(layout.place, blocks: layout.blocksPlace, missing: layout.missing);

  WindowLayout bare(WindowLayout layout) =>
      layout.atPlace('/bare', missing: {TabNeed.tracker, TabNeed.routines});

  WindowLayout nothing(WindowLayout layout) =>
      layout.atPlace('/none', missing: {...TabNeed.values});

  /// [kind] off every panel but those of [panels].
  WindowLayout only(
    WindowLayout layout,
    CompactBlockKind kind,
    List<PanelTab?> panels,
  ) {
    for (final panel in [null, ...PanelTab.values]) {
      layout = panels.contains(panel)
          ? layout.withBlockOn(panel, kind)
          : layout.withBlockOff(panel, kind);
    }
    return layout;
  }

  List<PanelTab?> placesOf(WindowLayout layout, CompactBlockKind kind) => [
    for (final panel in [null, ...PanelTab.values])
      if (layout.standsOn(kind, panel)) panel,
  ];

  group('a layout read', () {
    Map<String, Object?> stored(
      int version, {
      List<CompactBlockKind> left = const [],
      required Map<PanelTab, List<CompactBlockKind>> tabs,
      Object? off,
    }) => {
      'version': version,
      'left': [for (final kind in left) kind.name],
      'tabs': [
        for (final MapEntry(key: tab, value: blocks) in tabs.entries)
          {
            'id': tab.name,
            'blocks': [for (final kind in blocks) kind.name],
          },
      ],
      'off': ?off,
    };

    test('has a block on every panel that names it', () {
      final read = WindowLayout.fromJson(
        stored(
          6,
          left: [_processes],
          tabs: {
            ...initialTabBlocks,
            _tracker: [_processes, _backlog],
          },
        ),
      )!;
      expect(placesOf(read, _processes), [null, _health, _tracker]);
      expect(read.off, isEmpty);
    });

    test('keeps what was taken off every panel away, and puts a block it '
        'does not know of in its home tab', () {
      final tabs = {
        for (final MapEntry(key: tab, value: blocks)
            in initialTabBlocks.entries)
          tab: [
            for (final kind in blocks)
              if (kind != _git && kind != _deferred && kind != _outside) kind,
          ],
      };
      final read = WindowLayout.fromJson(
        stored(6, tabs: tabs, off: ['git', 'trackerDeferred', 'unknown', 7]),
      )!;
      expect(read.off, {_git, _deferred});
      expect(placesOf(read, _outside), [_queuesTab]);
    });

    test('the Deferred taken off is no sign of a layout from before them: '
        'the tracker\'s blocks keep their order', () {
      const order = [
        CompactBlockKind.trackerWorking,
        _backlog,
        CompactBlockKind.trackerReleases,
        _archive,
      ];
      final read = WindowLayout.fromJson(
        stored(
          6,
          tabs: {...initialTabBlocks, _tracker: order},
          off: ['trackerDeferred'],
        ),
      )!;
      expect(read.blocksOf(_tracker), order);
    });

    test('before version 6 has each block once, the first that is named, '
        'and the queues at home whatever it says', () {
      final tabs = {
        ...initialTabBlocks,
        _tracker: [_queues, _processes, _backlog],
      };
      final old = WindowLayout.fromJson(
        stored(5, left: [_git, _git], tabs: tabs, off: ['charts']),
      )!;
      expect(placesOf(old, _git), [null]);
      expect(placesOf(old, _processes), [_health]);
      expect(placesOf(old, _queues), [_queuesTab]);
      expect(old.off, isEmpty);
      expect(
        WindowLayout.fromJson(stored(6, tabs: tabs))!.blocksOf(_tracker).first,
        _queues,
      );
    });

    test('with every block off, the queues too, stays so', () {
      var layout = fresh;
      for (final panel in [null, ...PanelTab.values]) {
        for (final kind in panelBlocks) {
          layout = layout.withBlockOff(panel, kind);
        }
      }
      expect(layout.off, {...panelBlocks});
      expect(again(layout).off, {...panelBlocks});
      expect(layout.toJson()['off'], contains('queues'));
    });
  });

  group('a block put on a panel', () {
    test('goes last, over the project\'s queues', () {
      expect(fresh.withBlockOn(null, _charts).blocksOn(null), [_charts]);
      expect(
        fresh.withBlockOn(_tracker, _charts).blocksOf(_tracker).last,
        _charts,
      );
      final queues = fresh.withBlockOn(_queuesTab, _charts);
      expect(queues.blocksOf(_queuesTab).reversed.take(2), [_queues, _charts]);
      final late = fresh
          .withBlockOn(_tracker, _queues)
          .withBlockOn(_tracker, _charts);
      expect(late.blocksOf(_tracker).reversed.take(2), [_queues, _charts]);
      final under = late
          .carried(_charts, from: _tracker, to: _tracker)
          .withBlockOn(_tracker, _processes);
      expect(under.blocksOf(_tracker).reversed.take(3), [
        _processes,
        _charts,
        _queues,
      ]);
    });

    test('goes where a fresh layout has it in its home tab', () {
      for (final MapEntry(key: tab, value: blocks)
          in initialTabBlocks.entries) {
        for (final kind in blocks) {
          final back = fresh.withBlockOff(tab, kind).withBlockOn(tab, kind);
          expect(back.blocksOf(tab), blocks, reason: '$kind');
        }
      }
      // Under the last of those before it, however the others stand.
      final moved = fresh
          .withBlockOff(_tracker, _archive)
          .carried(_deferred, from: _tracker, to: _tracker, beside: null)
          .carried(
            _charts,
            from: _health,
            to: _tracker,
            beside: _deferred,
            before: true,
          )
          .withBlockOn(_tracker, _archive);
      expect(moved.blocksOf(_tracker).last, _archive);
    });

    test('goes beside its partner: the main checkout\'s files over', () {
      final files = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(null, _files)
          .withBlockOn(null, _processes);
      expect(files.withBlockOn(null, _mainFiles).blocksOn(null), [
        _charts,
        _mainFiles,
        _files,
        _processes,
      ]);
      final main = fresh
          .withBlockOn(null, _mainFiles)
          .withBlockOn(null, _processes);
      expect(main.withBlockOn(null, _files).blocksOn(null), [
        _mainFiles,
        _files,
        _processes,
      ]);
    });

    test('stands on the others as it stood, and off one of them it stays on '
        'the rest', () {
      final two = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(_source, _charts);
      expect(placesOf(two, _charts), [null, _health, _source]);
      expect(two.blocksOf(_health), fresh.blocksOf(_health));
      final off = two.withBlockOff(_health, _charts);
      expect(placesOf(off, _charts), [null, _source]);
      expect(placesOf(again(off), _charts), [null, _source]);
    });

    test('where it stands, or off where it does not, changes nothing', () {
      expect(fresh.withBlockOn(_health, _charts), same(fresh));
      expect(fresh.withBlockOff(null, _charts), same(fresh));
      expect(fresh.withBlockOn(PanelTab.changes, _charts), same(fresh));
      final shut = bare(fresh);
      expect(shut.withBlockOn(_tracker, _charts), same(shut));
      expect(fresh.withBlockOn(null, CompactBlockKind.agents), same(fresh));
    });

    test('takes the whole height back from the block that has it', () {
      for (final kind in [_charts, _queues]) {
        final put = fresh
            .withTall(_tracker, _backlog)
            .withBlockOn(_tracker, kind);
        expect(put.tallOn(_tracker), isNull, reason: '$kind');
      }
      final tall = fresh.withTall(_health, _charts);
      expect(tall.withBlockOff(_health, _charts).tallOn(_health), isNull);
      expect(tall.withBlockOn(null, _charts).tallOn(_health), _charts);
    });
  });

  group('a block carried', () {
    test('leaves the panel it is taken from, and no third one', () {
      final three = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(_source, _charts);
      final carried = three.carried(
        _charts,
        from: _source,
        to: _tracker,
        beside: _backlog,
        before: true,
      );
      expect(placesOf(carried, _charts), [null, _health, _tracker]);
      final at = carried.blocksOf(_tracker);
      expect(at.indexOf(_charts), at.indexOf(_backlog) - 1);
      expect(carried.blocksOf(_health), three.blocksOf(_health));
    });

    test('to a panel it stands on already stands there once, where it is '
        'put down', () {
      final two = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(null, _processes)
          .withBlockOn(null, _git);
      final carried = two.carried(
        _charts,
        from: _health,
        to: null,
        beside: _git,
      );
      expect(carried.blocksOn(null), [_processes, _git, _charts]);
      expect(carried.standsOn(_charts, _health), isFalse);
    });

    test('onto itself there takes the place of that one, with its fold', () {
      final two = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(null, _processes)
          .withBlockOn(null, _git)
          .withBlockShut(_processes, _health, shut: true);
      for (final before in [true, false]) {
        final put = two.carried(
          _processes,
          from: _health,
          to: null,
          beside: _processes,
          before: before,
        );
        expect(put.blocksOn(null), [_charts, _processes, _git]);
        expect(put.standsOn(_processes, _health), isFalse);
        expect(put.blockShut(_processes, null, const []), isTrue);
      }
      expect(
        two.carried(_processes, from: null, to: null, beside: _processes),
        same(two),
      );

      final pairs = fresh.withBlockOn(null, _charts).withBlockOn(null, _files);
      final both = pairs
          .withBlockOn(null, _mainFiles)
          .withBlockOn(null, _git)
          .carried(_files, from: _explorer, to: null, beside: _files);
      expect(both.blocksOn(null), [_charts, _mainFiles, _files, _git]);
      expect(both.blocksOf(_explorer), [_openFiles]);
    });

    test('takes its partner from either of the two panels', () {
      final there = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(null, _mainFiles)
          .withBlockOff(_explorer, _mainFiles);
      final met = there.carried(
        _files,
        from: _explorer,
        to: null,
        beside: _charts,
        before: true,
      );
      expect(met.blocksOn(null), [_mainFiles, _files, _charts]);
      expect(met.blocksOf(_explorer), [_openFiles]);

      final apart = fresh
          .withBlockOn(null, _mainFiles)
          .withBlockOff(_explorer, _mainFiles)
          .withBlockOn(_health, _files);
      final alone = apart.carried(_files, from: _health, to: _source);
      expect(alone.standsOn(_mainFiles, null), isTrue);
      expect(alone.standsOn(_mainFiles, _source), isFalse);
    });

    test('over or under its partner only changes their order', () {
      final turned = fresh.carried(
        _files,
        from: _explorer,
        to: _explorer,
        beside: _mainFiles,
        before: true,
      );
      expect(turned.blocksOf(_explorer), [_openFiles, _files, _mainFiles]);
      expect(
        fresh.carried(
          _files,
          from: _explorer,
          to: _explorer,
          beside: _mainFiles,
        ),
        same(fresh),
      );
    });

    test('is refused from a panel it does not stand on, and the queues '
        'always', () {
      expect(fresh.carried(_charts, from: null, to: _source), same(fresh));
      expect(fresh.carried(_queues, from: _queuesTab, to: null), same(fresh));
    });
  });

  group('the panel a press elsewhere opens', () {
    test('is the open tab, the left, the home tab, the first', () {
      var layout = fresh
          .withBlockOn(null, _charts)
          .withBlockOn(_source, _charts)
          .withBlockOn(_queuesTab, _charts);
      expect(layout.shownTab(_queuesTab).panelToOpen(_charts), (
        panel: _queuesTab,
      ));
      expect(layout.shownTab(_tracker).panelToOpen(_charts), (panel: null));
      layout = layout.withBlockOff(null, _charts).shownTab(_tracker);
      expect(layout.panelToOpen(_charts), (panel: _health));
      layout = layout.withBlockOff(_health, _charts);
      expect(layout.panelToOpen(_charts), (panel: _source));
      layout = only(layout, _charts, []);
      expect(layout.panelToOpen(_charts), isNull);
    });

    test('of a folded right side is not its tab', () {
      final layout = fresh.withBlockOn(null, _charts).shownTab(_health);
      expect(layout.panelToOpen(_charts), (panel: _health));
      expect(layout.placeShown(_charts), isTrue);
      final folded = layout.toggledTab(_health);
      expect(folded.rightShut, isTrue);
      expect(folded.panelToOpen(_charts), (panel: null));
      expect(folded.placeShown(_charts), isTrue);
      expect(folded.withBlockOff(null, _charts).placeShown(_charts), isFalse);
    });
  });

  group('the folds of a panel', () {
    const none = <String>[];
    const shared = ['block:trackerBacklog', 'block:charts'];

    test('are its own, and go by the older ones till it is touched', () {
      final layout = fresh.withBlockOn(null, _charts);
      expect(layout.blockShut(_charts, _health, shared), isTrue);
      expect(
        layout.blockShut(_charts, null, shared),
        isFalse,
        reason: 'put there by the menu, it is open',
      );
      final folded = again(layout.withBlockShut(_charts, null, shut: true))
          .atPlace('/b');
      expect(folded.blockShut(_charts, null, none), isTrue);
      expect(folded.blockShut(_charts, _health, none), isFalse);
    });

    test('a project\'s own fold from before is read, and the panel\'s over '
        'it', () {
      final old = WindowLayout.fromJson({
        ...WindowLayout.initial.toJson(),
        'version': 5,
        'kept_blocks': {
          'projects': {
            '/a': {
              'folded': {'trackerBacklog': true},
            },
          },
        },
      })!.atPlace('/a');
      expect(old.keptBlocks.at('/a').folded, {_backlog: true});
      expect(old.blockShut(_backlog, _tracker, none), isTrue);
      final put = old.withBlockOn(null, _backlog);
      expect(put.blockShut(_backlog, null, none), isFalse);
      final opened = put.withBlockShut(_backlog, _tracker, shut: false);
      expect(again(opened).blockShut(_backlog, _tracker, none), isFalse);
      expect(
        opened.atPlace('/b').blockShut(_backlog, _tracker, shared),
        isTrue,
      );
    });

    test('put on a panel again a block is open in every project', () {
      final folded = fresh
          .withBlockShut(_backlog, _tracker, shut: true)
          .atPlace('/b')
          .withBlockShut(_backlog, _tracker, shut: true);
      final back = folded
          .withBlockOff(_tracker, _backlog)
          .withBlockOn(_tracker, _backlog);
      for (final place in ['/a', '/b', '/c']) {
        expect(
          back.atPlace(place).blockShut(_backlog, _tracker, shared),
          isFalse,
          reason: place,
        );
      }
    });

    test('go with a block carried, and so does their absence', () {
      final layout = fresh
          .withBlockOn(null, _charts)
          .withBlockShut(_charts, null, shut: true);
      // Not touched on Health: it stands on the left as it stood there.
      final untouched = layout.carried(_charts, from: _health, to: null);
      expect(untouched.blockShut(_charts, null, none), isFalse);
      expect(untouched.blockShut(_charts, null, shared), isTrue);
      final carried = layout.carried(_charts, from: null, to: _source);
      expect(carried.blockShut(_charts, _source, none), isTrue);
      expect(carried.blockShut(_charts, _health, none), isFalse);
      expect(
        carried.withBlockOn(null, _charts).blockShut(_charts, null, none),
        isFalse,
      );

      final project = fresh
          .withBlockShut(_backlog, _tracker, shut: true)
          .carried(_backlog, from: _tracker, to: _health);
      expect(project.blockShut(_backlog, _health, none), isTrue);
      expect(project.atPlace('/b').blockShut(_backlog, _health, none), isFalse);
    });

    test('of a guest are those of the tab it is a guest from', () {
      final layout = only(fresh, _charts, [_tracker]);
      final guest = bare(layout);
      expect(placesOf(guest, _charts), [_health]);
      final folded = guest.withBlockShut(_charts, _health, shut: true);
      expect(folded.blockShut(_charts, _health, none), isTrue);
      expect(folded.atPlace('/a').blockShut(_charts, _tracker, none), isTrue);
      final carried = folded.carried(_charts, from: _health, to: _source);
      expect(carried.blockShut(_charts, _source, none), isTrue);
    });

    test(
      'of the queues, guests, are those of the tab they are guests from',
      () {
        const name = 'deploy';
        Set<String> on(WindowLayout layout, PanelTab? panel) =>
            layout.queuesFoldedOn('/a', panel);
        final guest = bare(only(fresh, _queues, [_tracker]));
        expect(placesOf(guest, _queues), [_queuesTab]);
        final folded = guest.withQueueFolded(
          '/a',
          name,
          panel: _queuesTab,
          folded: true,
        );
        expect(on(folded, _queuesTab), {name});
        final there = folded.atPlace('/a');
        expect(placesOf(there, _queues), [_tracker]);
        expect(on(there, _tracker), {name});
        // Taken off the tab it is a guest in, it stands on the Tracker still,
        // folded there as it was (task 663).
        final off = folded.withBlockOff(_queuesTab, _queues);
        expect(placesOf(off, _queues), isEmpty);
        expect(on(off.atPlace('/a'), _tracker), {name});
      },
    );

    test('of the project\'s queues are each panel\'s', () {
      const name = 'deploy';
      Set<String> on(WindowLayout layout, PanelTab? panel) =>
          layout.keptQueues.at('/a').foldedOn(panel);
      final layout = again(
        fresh
            .withBlockOn(null, _queues)
            .withQueueFolded('/a', name, panel: null, folded: true)
            .withQueueFolded('/b', name, panel: _queuesTab, folded: true),
      );
      expect(on(layout, null), {name});
      expect(on(layout, _queuesTab), isEmpty);
      expect(layout.keptQueues.at('/b').folded, {name});
      final off = layout.withBlockOff(null, _queues);
      expect(on(off, null), isEmpty);
      expect(on(off.withBlockOn(null, _queues), null), isEmpty);
      expect(off.keptQueues.at('/b').folded, {name});
      expect(off.keptQueues.projects.keys, ['/b']);
      expect(const ProjectQueues().isEmpty, isTrue);
    });
  });

  group('a guest', () {
    test('is none while it stands on the left or in a tab on show', () {
      final left = only(fresh, _charts, [null, _tracker]);
      expect(placesOf(bare(left), _charts), [null]);
      final tab = only(fresh, _charts, [_source, _tracker]);
      expect(placesOf(bare(tab), _charts), [_source]);
      expect(placesOf(nothing(tab), _charts), [_health]);
    });

    test('of two shut tabs stands once, and carried away stays on both', () {
      final two = only(fresh, _charts, [_source, _tracker]);
      final guest = nothing(two);
      expect(guest.blocksOf(_health).where((kind) => kind == _charts), [
        _charts,
      ]);
      final away = guest.carried(_charts, from: _health, to: null);
      expect(placesOf(away, _charts), [null]);
      expect(placesOf(away.atPlace('/a'), _charts), [null, _source, _tracker]);
    });

    test('put on one more panel stays in the tab it is a guest from', () {
      final guest = bare(only(fresh, _charts, [_tracker]));
      final put = guest.withBlockOn(null, _charts);
      expect(placesOf(put, _charts), [null]);
      expect(placesOf(put.atPlace('/a'), _charts), [null, _tracker]);
    });

    test('taken off its home tab comes back to it in no project, and the '
        'shut tabs keep it', () {
      final two = only(fresh, _charts, [_source, _tracker]);
      final home = bare(only(fresh, _charts, [_health, _tracker]));
      for (final (layout, kept) in [
        (nothing(two), [_source, _tracker]),
        (home, [_tracker]),
      ]) {
        final off = again(layout.withBlockOff(_health, _charts));
        expect(placesOf(nothing(off), _charts), isEmpty);
        expect(placesOf(bare(off.atPlace('/b')), _charts), [
          if (kept.contains(_source)) _source,
        ]);
        expect(placesOf(off.atPlace('/a'), _charts), kept);
        expect(off.off, isEmpty);

        final back = nothing(off).withBlockOn(_health, _charts);
        expect(back.notAtHome, isEmpty);
        expect(placesOf(back, _charts), [_health]);
      }
    });

    test('off its home tab while it stands elsewhere stays in the shut '
        'one', () {
      final layout = bare(only(fresh, _charts, [null, _health, _tracker]));
      final off = layout.withBlockOff(_health, _charts);
      expect(placesOf(off.atPlace('/a'), _charts), [null, _tracker]);
    });

    test('stands by its partner whatever was under it', () {
      var layout = only(fresh, _files, [_tracker]);
      layout = bare(only(layout, _mainFiles, []));
      layout = layout.carried(
        _files,
        from: _explorer,
        to: _explorer,
        beside: _openFiles,
        before: true,
      );
      expect(layout.blocksOf(_explorer), [_files, _openFiles]);
      final met = bare(
        layout
            .atPlace('/a')
            .withBlockOn(_explorer, _mainFiles)
            .carried(
              _mainFiles,
              from: _explorer,
              to: _explorer,
              beside: _openFiles,
            ),
      );
      final shown = met.blocksOf(_explorer);
      expect(
        (shown.indexOf(_files) - shown.indexOf(_mainFiles)).abs(),
        1,
        reason: '$shown',
      );
    });
  });

  /// Whatever the owner does, at whatever project: what holds on every panel.
  test('any run of changes leaves every panel in order', () {
    final needs = [
      for (var bits = 0; bits < 8; bits++)
        {
          for (final (at, need) in TabNeed.values.indexed)
            if (bits & 1 << at != 0) need,
        },
    ];
    final panels = [
      null,
      for (final tab in PanelTab.values)
        if (tab.holdsBlocks) tab,
    ];

    void inOrder(WindowLayout layout, String told) {
      for (final panel in panels) {
        final lists = [
          layout.blocksOn(panel),
          panel == null ? layout.left : layout.tabs[panel]!,
        ];
        for (final blocks in lists) {
          expect({...blocks}, hasLength(blocks.length), reason: told);
          if (blocks.contains(_files) && blocks.contains(_mainFiles)) {
            expect(
              (blocks.indexOf(_files) - blocks.indexOf(_mainFiles)).abs(),
              1,
              reason: told,
            );
          }
        }
        if (panel != null && !layout.takesBlocks(panel)) {
          expect(layout.blocksOf(panel), isEmpty, reason: told);
        }
      }
    }

    for (var seed = 0; seed < 400; seed++) {
      final random = Random(seed);
      T any<T>(List<T> of) => of[random.nextInt(of.length)];
      var layout = WindowLayout.initial;
      final told = <String>['seed $seed'];
      for (var step = 0; step < 40; step++) {
        final before = layout;
        final kind = any(panelBlocks);
        final panel = any(panels);
        switch (random.nextInt(8)) {
          case 0:
            final missing = any(needs);
            told.add('at $missing');
            layout = layout.atPlace('/p${missing.length}', missing: missing);
          case 1 || 2:
            told.add('on $panel $kind');
            layout = layout.withBlockOn(panel, kind);
            if (panel == null || layout.takesBlocks(panel)) {
              expect(
                layout.standsOn(kind, panel),
                isTrue,
                reason: told.join('\n'),
              );
            }
          case 3 || 4:
            told.add('off $panel $kind');
            layout = layout.withBlockOff(panel, kind);
            expect(
              layout.standsOn(kind, panel),
              isFalse,
              reason: told.join('\n'),
            );
          case 5:
            told.add('fold $panel $kind');
            if (layout.standsOn(kind, panel)) {
              layout = layout.withBlockShut(kind, panel, shut: true);
              expect(
                layout.blockShut(kind, panel, const []),
                isTrue,
                reason: told.join('\n'),
              );
            }
          default:
            final from = any(panels);
            final beside = any([null, ...panelBlocks]);
            final over = random.nextBool();
            told.add('carry $kind $from -> $panel by $beside over $over');
            layout = layout.carried(
              kind,
              from: from,
              to: panel,
              beside: beside,
              before: over,
            );
            if (!identical(layout, before)) {
              expect(
                layout.standsOn(kind, panel),
                isTrue,
                reason: told.join('\n'),
              );
              for (final other in panels) {
                if (other == panel) continue;
                if (other == from) {
                  expect(
                    layout.standsOn(kind, from),
                    isFalse,
                    reason: told.join('\n'),
                  );
                  continue;
                }
                expect(
                  layout.blocksOn(other),
                  before.blocksOn(other),
                  reason: told.join('\n'),
                );
              }
            }
        }
        inOrder(layout, told.join('\n'));
        final read = again(layout);
        for (final panel in panels) {
          expect(
            read.blocksOn(panel),
            layout.blocksOn(panel),
            reason: told.join('\n'),
          );
        }
        expect(read.off, layout.off, reason: told.join('\n'));
      }
    }
  });
}
