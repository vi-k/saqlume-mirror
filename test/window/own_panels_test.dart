import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/own_panel.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_blocks.dart' show panelBlocks, projectQueues;
import 'package:saqlume/window/window_layout.dart';

const _health = PanelTab.health;
const _explorer = PanelTab.explorer;
const _source = PanelTab.source;
const _tracker = PanelTab.tracker;
const _queuesTab = PanelTab.queues;

const _charts = CompactBlockKind.charts;
const _processes = CompactBlockKind.processes;

const _one = OwnPanel('own:00000001');
const _two = OwnPanel('own:00000002');

PanelLook _called(String name) => PanelLook(name: name, sign: PanelSign.gauge);

/// What [layout] is read as once written.
WindowLayout _again(WindowLayout layout) => WindowLayout.fromJson(
  jsonDecode(jsonEncode(layout.toJson())),
)!.atPlace(layout.place, blocks: layout.blocksPlace, missing: layout.missing);

List<SidePanel?> _placesOf(WindowLayout layout, CompactBlockKind kind) => [
  for (final panel in [null, ...layout.panelsHere])
    if (layout.standsOn(kind, panel)) panel,
];

/// The panels of a layout nobody touched.
final _tabs = [
  for (final tab in PanelTab.values)
    if (tab.holdsBlocks) tab,
];

void main() {
  final fresh = WindowLayout.initial.atPlace('/a');

  group('a layout', () {
    test('of a build without own panels keeps its column and blocks', () {
      final json = WindowLayout.initial.toJson();
      expect(jsonEncode(json), isNot(contains('own:')));
      for (final row in json['tabs']! as List) {
        expect((row as Map).keys, ['id', 'blocks']);
      }
      expect(fresh.panelsHere, _tabs);
      expect(_again(fresh).tabs, fresh.tabs);
    });

    test('keeps the order, the names, the signs and where each is seen', () {
      final layout = fresh
          .withPanelMade(_one, _called('One'))
          .withPanelMade(_two, _called('Two'), onlyIn: '/a')
          .withBlockOn(_two, _charts)
          .withPanelMoved(_one, beside: _source, before: true)
          .withPanelShown(_health, shown: false);
      final read = _again(layout);
      expect(read.tabs.keys, layout.tabs.keys);
      expect(read.tabs, layout.tabs);
      expect(read.own, layout.own);
      expect(read.scopes, layout.scopes);
      expect(read.panelsHere, layout.panelsHere);
      expect(read.memoryHere.tab, _two);
    });

    test('drops a row with no name and one said again, and its blocks go '
        'home', () {
      final json = fresh.withPanelMade(_one, _called('One')).toJson();
      final rows = [
        for (final row in json['tabs']! as List)
          if ((row as Map)['id'] == _health.name)
            {
              ...row,
              'blocks': [
                for (final name in row['blocks'] as List)
                  if (name != _charts.name) name,
              ],
            }
          else
            row,
        {'id': _one.id, 'name': 'Again', 'sign': 'flag', 'blocks': <String>[]},
        {
          'id': _two.id,
          'name': '  ',
          'blocks': [_charts.name],
        },
        {'id': 'own:what', 'name': 'What', 'blocks': <String>[]},
      ];
      final read = WindowLayout.fromJson(
        jsonDecode(jsonEncode({...json, 'tabs': rows})),
      )!;
      expect(read.own, {_one: _called('One')});
      expect(read.tabs.keys, [..._tabs, _one]);
      expect(read.standsOn(_charts, _health), isTrue);
    });

    test('puts a tab it does not name after the one before it', () {
      final json = fresh
          .withPanelMoved(_queuesTab, beside: _health, before: true)
          .toJson();
      final read = WindowLayout.fromJson(
        jsonDecode(
          jsonEncode({
            ...json,
            'tabs': [
              for (final row in json['tabs']! as List)
                if ((row as Map)['id'] != _source.name) row,
            ],
          }),
        ),
      )!;
      final order = [...read.tabs.keys];
      final before = _tabs[_tabs.indexOf(_source) - 1];
      expect(order.indexOf(_source), order.indexOf(before) + 1);
    });

    test('keeps a sign of a later build and draws the common one', () {
      final json = jsonDecode(
        jsonEncode(fresh.withPanelMade(_one, _called('One')).toJson())
            .replaceAll('"gauge"', '"hologram"'),
      ) as Map<String, Object?>;
      final read = WindowLayout.fromJson(json)!;
      expect(read.own[_one]!.sign, PanelSign.dashboard);
      expect(jsonEncode(read.toJson()), contains('"hologram"'));
      final renamed = read.withPanelLook(_one, read.own[_one]!.named('Uno'));
      expect(jsonEncode(renamed.toJson()), contains('"hologram"'));
    });
  });

  group('a panel', () {
    test('made is the last, empty and open; only in its project', () {
      final all = fresh.withPanelMade(_one, _called('One'));
      expect(all.panelsHere, [..._tabs, _one]);
      expect(all.memoryHere, (tab: _one, folded: false));
      expect(all.blocksOf(_one), isEmpty);
      expect(all.takesBlocks(_one), isTrue);
      expect(all.atPlace('/b').panelsHere, contains(_one));
      expect(all.atPlace('/b').memoryHere.tab, _health);

      final here = fresh.withPanelMade(_one, _called('One'), onlyIn: '/a');
      expect(here.panelsHere, contains(_one));
      expect(here.atPlace('/b').panelsHere, _tabs);
      expect(here.atPlace(noProjectPlace).panelsHere, _tabs);
      // A working copy and a page of the project show what its sessions do.
      expect(
        here.atPlace('/a/worktrees/x', blocks: '/a').panelsHere,
        contains(_one),
      );
    });

    test('is hidden and shown in one project or in all', () {
      final hidden = fresh.withPanelShown(_tracker, shown: false);
      expect(hidden.panelsHere, isNot(contains(_tracker)));
      expect(hidden.atPlace('/b').panelsHere, _tabs);
      expect(hidden.withPanelShown(_tracker, shown: true).panelsHere, _tabs);

      final own = fresh.withPanelMade(_one, _called('One'), onlyIn: '/a');
      final there = own.atPlace('/b').withPanelShown(_one, shown: true);
      expect(there.panelsHere, contains(_one));
      expect(there.atPlace('/a').panelsHere, contains(_one));
      expect(there.atPlace('/c').panelsHere, _tabs);

      final none = there.withPanelEverywhere(_one, shown: false);
      expect(none.atPlace('/a').panelsHere, _tabs);
      final every = hidden.withPanelEverywhere(_tracker, shown: true);
      expect(every.scopes, isEmpty);
    });

    test('that is the last here is hidden by nothing', () {
      var layout = fresh;
      for (final tab in _tabs) {
        if (tab != _source) layout = layout.withPanelShown(tab, shown: false);
      }
      expect(layout.panelsHere, [_source]);
      expect(layout.isLastHere(_source), isTrue);
      expect(layout.withPanelShown(_source, shown: false), same(layout));
      expect(layout.withPanelEverywhere(_source, shown: false), same(layout));
      // Hidden from a project that sees others too, Health stands in for it.
      final gone = layout
          .atPlace('/b')
          .withPanelEverywhere(_source, shown: false)
          .atPlace('/a');
      expect(gone.panelsHere, [_health]);
      expect(gone.blocksOf(_health), isNotEmpty);
    });
  });

  group('the open panel', () {
    final own = fresh.withPanelMade(_one, _called('One'));

    test('hidden or deleted gives way to the one beside it', () {
      // The last of the column: to the one over it.
      for (final gone in [
        own.withPanelShown(_one, shown: false),
        own.withPanelRemoved(_one),
      ]) {
        expect(gone.memoryHere, (tab: _tabs.last, folded: false));
      }
      final folded = fresh
          .toggledTab(_source)
          .toggledTab(_source)
          .withPanelShown(_source, shown: false);
      expect(folded.memoryHere, (
        tab: _tabs[_tabs.indexOf(_source) + 1],
        folded: true,
      ));
    });

    test('of another project gives way to the first, and comes back', () {
      final there = own.atPlace('/b').shownTab(_one).atPlace('/a');
      final hidden = there.withPanelEverywhere(_one, shown: false);
      expect(hidden.atPlace('/b').memoryHere.tab, _tabs.first);
      final back = hidden.withPanelEverywhere(_one, shown: true);
      expect(back.atPlace('/b').memoryHere.tab, _one);
      expect(
        there.withPanelRemoved(_one).atPlace('/b').memoryHere.tab,
        _tabs.first,
      );
    });

    test('of a new project is Health, or the first when it is hidden', () {
      expect(fresh.memoryHere.tab, _health);
      final hidden = fresh
          .withPanelMoved(_health, beside: _explorer, before: true)
          .withPanelEverywhere(_health, shown: false);
      expect(hidden.atPlace('/new').memoryHere.tab, hidden.panelsHere.first);
    });

    test('under the changes is their list until another was pressed', () {
      const at = (row: 'r', path: '/a/x.dart');
      final changes = fresh.withChangesOpened('r', '/a/x.dart').atChanges(at);
      expect(changes.memoryHere.tab, PanelTab.changes);
      expect(changes.panelsHere, isNot(contains(PanelTab.changes)));
      final source = changes.toggledTab(_source);
      expect(source.memoryHere.tab, _source);
      expect(
        source.withPanelShown(_source, shown: false).memoryHere.tab,
        isNot(anyOf(_source, PanelTab.changes)),
      );
    });

    test('by the key of a hidden one is that one, shown again', () {
      final hidden = fresh.withPanelShown(_tracker, shown: false);
      final back = hidden.toggledTab(_tracker);
      expect(back.panelsHere, _tabs);
      expect(back.memoryHere, (tab: _tracker, folded: false));
      // Only the app's own have a key: one of the owner's stays hidden.
      final own = fresh
          .withPanelMade(_one, _called('One'))
          .withPanelShown(_one, shown: false);
      expect(own.toggledTab(_one), same(own));
      expect(own.shownTab(_one), same(own));
    });
  });

  group('a block', () {
    final own = fresh
        .withPanelMade(_one, _called('One'), onlyIn: '/a')
        .carried(_charts, from: _health, to: _one);

    test('only on a panel not seen here is a guest in its home tab', () {
      expect(_placesOf(own, _charts), [_one]);
      expect(_placesOf(own.atPlace('/b'), _charts), [_health]);
      final bare = own.atPlace('/b').withPanelShown(_health, shown: false);
      expect(_placesOf(bare, _charts), isEmpty);
      expect(bare.off, isEmpty);
      // Nor does a press elsewhere open a panel nobody sees.
      expect(bare.panelToOpen(_charts), isNull);
    });

    test('carried or taken off elsewhere leaves the shut panel as it is', () {
      final both = own.withBlockOn(_health, _charts);
      for (final (layout, why) in [
        (own.atPlace('/b').carried(_charts, from: _health, to: _source), 'on'),
        (own.atPlace('/b').withBlockOff(_health, _charts), 'off as a guest'),
        (both.atPlace('/b').withBlockOff(_health, _charts), 'off itself'),
      ]) {
        final there = _again(layout).atPlace('/a');
        expect(there.standsOn(_charts, _one), isTrue, reason: why);
        expect(there.tabs[_one], own.tabs[_one], reason: why);
        expect(layout.standsOn(_charts, _health), isFalse, reason: why);
        expect(
          _again(layout).atPlace('/c').standsOn(_charts, _health),
          isFalse,
          reason: why,
        );
      }
    });

    test('on a deleted panel goes home when it stands nowhere else', () {
      final layout = own
          .carried(_processes, from: _health, to: _one)
          .withBlockOn(_source, _processes)
          .withBlockOn(_one, projectQueues)
          .withBlockOff(_queuesTab, projectQueues)
          .withBlockShut(_charts, _one, shut: true)
          .withQueueFolded('/a', 'deploy', panel: _one, folded: true);
      expect(layout.blocksOnlyOn(_one), [_charts, projectQueues]);
      final gone = layout.withPanelRemoved(_one);
      expect(_placesOf(gone, _charts), [_health]);
      expect(_placesOf(gone, _processes), [_source]);
      expect(_placesOf(gone, projectQueues), [_queuesTab]);
      expect(gone.off, isEmpty);
      expect(jsonEncode(gone.toJson()['own']), 'null');
      final json = {...gone.toJson()}..remove('tab_memory');
      expect(
        jsonEncode({...json, 'project_tabs': null}),
        isNot(contains('"${_one.id}"')),
      );
    });
  });

  group('the order', () {
    test('changes over and under a button, with the hidden ones kept', () {
      final layout = fresh
          .withPanelMade(_one, _called('One'))
          .withPanelShown(_explorer, shown: false);
      final down = layout.withPanelMoved(_health, beside: _one, before: false);
      expect(down.tabs.keys.last, _health);
      expect(down.atPlace('/b').panelsHere, down.tabs.keys);
      final up = down.withPanelMoved(
        _health,
        beside: _tabs.first == _health ? down.panelsHere.first : _tabs.first,
        before: true,
      );
      expect(up.panelsHere, contains(_health));
      expect(
        layout.withPanelMoved(_one, beside: _tabs.last, before: false),
        same(layout),
      );
    });

    test('is not changed by a carried block', () {
      final layout = fresh.withPanelMoved(
        _queuesTab,
        beside: _tabs.first,
        before: true,
      );
      final carried = layout.carried(_charts, from: _health, to: _source);
      expect(carried.tabs.keys, layout.tabs.keys);
      expect(_again(carried).tabs.keys, layout.tabs.keys);
    });
  });

  test('any run of changes keeps what other projects have', () {
    const places = [noProjectPlace, '/a', '/b'];
    const needs = [
      <TabNeed>{},
      {TabNeed.tracker, TabNeed.routines},
      {TabNeed.tracker, TabNeed.routines, TabNeed.repository},
    ];
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      T any<T>(List<T> of) => of[random.nextInt(of.length)];
      var layout = fresh;
      var made = 0;
      final told = <String>['seed $seed'];
      for (var step = 0; step < 40; step++) {
        final before = layout;
        final panel = any([...layout.tabs.keys]);
        final kind = any(panelBlocks);
        var removed = false, moved = false;
        switch (random.nextInt(10)) {
          case 0 when layout.own.length < 4:
            final own = OwnPanel('own:${(++made).toString().padLeft(8, '0')}');
            final only = random.nextBool() ? layout.blocksPlace : null;
            told.add('make $own only in $only');
            layout = layout.withPanelMade(own, _called('$made'), onlyIn: only);
            expect(layout.memoryHere.tab, own, reason: told.join('\n'));
          case 1 when panel is OwnPanel:
            told.add('remove $panel');
            removed = true;
            final back = layout.blocksOnlyOn(panel);
            layout = layout.withPanelRemoved(panel);
            expect(layout.off, before.off, reason: told.join('\n'));
            for (final kind in back) {
              expect(
                layout.tabs[PanelTab.homeOf(kind)],
                contains(kind),
                reason: told.join('\n'),
              );
            }
          case 2:
            final shown = random.nextBool();
            told.add('show $panel $shown');
            layout = layout.withPanelShown(panel, shown: shown);
          case 3:
            final shown = random.nextBool();
            told.add('everywhere $panel $shown');
            layout = layout.withPanelEverywhere(panel, shown: shown);
          case 4:
            final beside = any([...layout.tabs.keys]);
            told.add('move $panel by $beside');
            moved = true;
            layout = layout.withPanelMoved(
              panel,
              beside: beside,
              before: random.nextBool(),
            );
          case 5:
            final place = any(places), missing = any(needs);
            told.add('at $place without $missing');
            layout = layout.atPlace(place, missing: missing);
          case 6:
            told.add('on $panel $kind');
            layout = layout.withBlockOn(panel, kind);
          case 7:
            told.add('off $panel $kind');
            layout = layout.withBlockOff(panel, kind);
            expect(
              layout.standsOn(kind, panel),
              isFalse,
              reason: told.join('\n'),
            );
          default:
            final to = any([null, ...layout.tabs.keys]);
            told.add('carry $kind $panel -> $to');
            layout = layout.carried(kind, from: panel, to: to);
        }
        final reason = told.join('\n');
        if (!removed) {
          for (final shut in before.shut) {
            expect(layout.tabs[shut], before.tabs[shut], reason: reason);
          }
        }
        if (!moved) {
          expect(
            [
              for (final panel in layout.tabs.keys)
                if (before.tabs.containsKey(panel)) panel,
            ],
            [
              for (final panel in before.tabs.keys)
                if (layout.tabs.containsKey(panel)) panel,
            ],
            reason: reason,
          );
        }
        expect(layout.panelsHere, isNotEmpty, reason: reason);
        expect(
          [...layout.panelsHere, PanelTab.changes],
          contains(layout.memoryHere.tab),
          reason: reason,
        );
        for (final blocks in [
          layout.left,
          ...layout.tabs.values,
          for (final panel in layout.tabs.keys) layout.blocksOf(panel),
        ]) {
          expect({...blocks}, hasLength(blocks.length), reason: reason);
        }
        for (final place in places) {
          final there = layout.atPlace(place);
          for (final kind in panelBlocks) {
            if (layout.off.contains(kind)) continue;
            final home = PanelTab.homeOf(kind);
            final holds = [
              for (final panel in there.tabs.keys)
                if (there.tabs[panel]!.contains(kind) &&
                    there.takesBlocks(panel))
                  panel,
            ];
            final seen = layout.left.contains(kind) || holds.isNotEmpty;
            final guest =
                !seen &&
                there.takesBlocks(home) &&
                !layout.notAtHome.contains(kind);
            expect(
              _placesOf(there, kind).isNotEmpty,
              seen || guest,
              reason: '$reason\n$kind at $place',
            );
          }
        }
        final read = _again(layout);
        expect(read.tabs, layout.tabs, reason: reason);
        expect([...read.tabs.keys], [...layout.tabs.keys], reason: reason);
        expect(read.scopes, layout.scopes, reason: reason);
        expect(read.notAtHome, layout.notAtHome, reason: reason);
        for (final panel in [null, ...layout.tabs.keys]) {
          expect(read.blocksOn(panel), layout.blocksOn(panel), reason: reason);
        }
      }
    }
  });
}
