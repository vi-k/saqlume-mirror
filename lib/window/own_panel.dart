import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';

/// The signs an owner's panel may have (task 663): none is a tab's own, and the
/// first is that of a panel whose sign this build does not know. [symbol] is the
/// one macOS draws beside its item in «View → Panels».
enum PanelSign {
  dashboard(Icons.dashboard_outlined, 'rectangle.3.group'),
  gauge(Icons.speed_outlined, 'gauge'),
  insights(Icons.insights_outlined, 'chart.line.uptrend.xyaxis'),
  chip(Icons.memory_outlined, 'cpu'),
  storage(Icons.storage_outlined, 'externaldrive'),
  cloud(Icons.cloud_outlined, 'cloud'),
  terminal(Icons.terminal_outlined, 'terminal'),
  code(Icons.code_outlined, 'chevron.left.forwardslash.chevron.right'),
  bug(Icons.bug_report_outlined, 'ant'),
  flask(Icons.science_outlined, 'testtube.2'),
  wrench(Icons.build_outlined, 'wrench'),
  rocket(Icons.rocket_launch_outlined, 'paperplane'),
  flag(Icons.flag_outlined, 'flag'),
  star(Icons.star_outline, 'star'),
  bookmark(Icons.bookmark_outline, 'bookmark'),
  bolt(Icons.bolt_outlined, 'bolt'),
  clock(Icons.schedule_outlined, 'clock'),
  calendar(Icons.event_outlined, 'calendar'),
  bell(Icons.notifications_outlined, 'bell'),
  phone(Icons.smartphone_outlined, 'iphone'),
  palette(Icons.palette_outlined, 'paintpalette'),
  book(Icons.menu_book_outlined, 'book'),
  bulb(Icons.lightbulb_outline, 'lightbulb'),
  cup(Icons.coffee_outlined, 'cup.and.saucer');

  const PanelSign(this.icon, this.symbol);

  final IconData icon;
  final String symbol;
}

/// How an owner's panel is called and which sign its button has.
@immutable
final class PanelLook {
  PanelLook({required this.name, required PanelSign sign})
    : signName = sign.name;

  const PanelLook._(this.name, this.signName);

  /// The same called [name], its sign as it is written.
  PanelLook named(String name) => PanelLook._(name, signName);

  /// At most this many characters.
  static const longestName = 40;

  final String name;

  /// As it is written: that of a later build stays, though this one draws
  /// another.
  final String signName;

  PanelSign get sign =>
      PanelSign.values.asNameMap()[signName] ?? PanelSign.dashboard;

  @override
  bool operator ==(Object other) =>
      other is PanelLook && other.name == name && other.signName == signName;

  @override
  int get hashCode => Object.hash(name, signName);
}

/// In which projects a panel is seen: in every one but [except], or in those
/// of [except] alone. A project is its main checkout, [noProjectPlace] for a
/// centre with none.
@immutable
final class PanelScope {
  const PanelScope({this.everywhere = true, this.except = const {}});

  static const all = PanelScope();

  final bool everywhere;
  final Set<String> except;

  bool shows(String project) => everywhere != except.contains(project);

  /// Whether it is seen in no project at all.
  bool get isNowhere => !everywhere && except.isEmpty;

  PanelScope withShown(String project, {required bool shown}) =>
      shows(project) == shown
      ? this
      : PanelScope(
          everywhere: everywhere,
          except: Set.unmodifiable(
            except.contains(project)
                ? except.difference({project})
                : {...except, project},
          ),
        );

  @override
  bool operator ==(Object other) =>
      other is PanelScope &&
      other.everywhere == everywhere &&
      setEquals(other.except, except);

  @override
  int get hashCode => Object.hash(everywhere, Object.hashAllUnordered(except));
}

/// The sign of [tab]'s button. VS Code's own column was the model: a heart
/// for the machine's health, a fork for the checkouts and their history, a
/// list of ticks for the tasks.
IconData tabSign(PanelTab tab) => switch (tab) {
  PanelTab.explorer => Icons.folder_copy_outlined,
  PanelTab.health => Icons.monitor_heart_outlined,
  PanelTab.source => Icons.call_split,
  PanelTab.tracker => Icons.checklist,
  PanelTab.routines => Icons.play_circle_outline,
  PanelTab.queues => Icons.format_list_numbered,
  PanelTab.changes => Icons.difference_outlined,
};

/// The name of [panel], one of [own] or a tab: in its button's tooltip, over
/// the panel, in the menus and where a block can go.
String panelName(
  AppLocalizations words,
  SidePanel panel,
  Map<OwnPanel, PanelLook> own,
) => switch (panel) {
  final PanelTab tab => tabName(words, tab),
  final OwnPanel panel => own[panel]?.name ?? '',
};

/// The sign of [panel], one of [own] or a tab.
IconData panelIcon(SidePanel panel, Map<OwnPanel, PanelLook> own) =>
    switch (panel) {
      final PanelTab tab => tabSign(tab),
      final OwnPanel panel => (own[panel]?.sign ?? PanelSign.dashboard).icon,
    };

/// What a layout wrote of its panels, in the order of the column.
typedef StoredPanels = ({
  List<MapEntry<SidePanel, List<CompactBlockKind>>> blocks,
  Map<OwnPanel, PanelLook> own,
  Map<SidePanel, PanelScope> scopes,
});

/// The panels as a build wrote them, one or a block this build does not know
/// dropped, and an owner's panel with no name, or said again; null for a layout
/// written before the tabs, or one whose tabs this build can read none of. A tab
/// said twice has its blocks read as one list ([arrangedBlocks]).
StoredPanels? panelsFromJson(Object? stored) {
  if (stored is! List) return null;
  final blocks = <MapEntry<SidePanel, List<CompactBlockKind>>>[];
  final own = <OwnPanel, PanelLook>{};
  final scopes = <SidePanel, PanelScope>{};
  for (final entry in stored) {
    if (entry is! Map) continue;
    final names = entry['blocks'];
    final panel = sidePanelNamed(entry['id']);
    if (panel == null || !panel.holdsBlocks || names is! List) continue;
    if (panel is OwnPanel) {
      final name = entry['name'];
      if (name is! String || name.trim().isEmpty || own.containsKey(panel)) {
        continue;
      }
      own[panel] = PanelLook._(name.trim(), switch (entry['sign']) {
        final String sign => sign,
        _ => PanelSign.dashboard.name,
      });
    }
    final scope = PanelScope(
      everywhere: entry['shown'] != false,
      except: Set.unmodifiable({
        if (entry['except'] case final List places)
          ...places.whereType<String>(),
      }),
    );
    if (scope != PanelScope.all) scopes.putIfAbsent(panel, () => scope);
    blocks.add(
      MapEntry(panel, [for (final name in names) ?panelBlockNamed(name)]),
    );
  }
  return blocks.any((entry) => entry.key is PanelTab)
      ? (
          blocks: blocks,
          own: Map.unmodifiable(own),
          scopes: Map.unmodifiable(scopes),
        )
      : null;
}

List<Map<String, Object?>> panelsToJson(
  Map<SidePanel, List<CompactBlockKind>> blocks, {
  required Map<OwnPanel, PanelLook> own,
  required Map<SidePanel, PanelScope> scopes,
}) => [
  for (final MapEntry(key: panel, value: its) in blocks.entries)
    {
      'id': panel.id,
      if (own[panel] case final look?) ...{
        'name': look.name,
        'sign': look.signName,
      },
      if (scopes[panel] case final scope?) ...{
        if (!scope.everywhere) 'shown': false,
        if (scope.except.isNotEmpty) 'except': [...scope.except]..sort(),
      },
      'blocks': [for (final kind in its) kind.name],
    },
];
