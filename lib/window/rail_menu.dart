import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/run_place.dart' show folderName;
import '../shared/window_measure.dart';
import 'own_panel.dart';
import 'panel_act.dart';
import 'panel_dialog.dart';
import 'panel_tab.dart';
import 'window_controller.dart';
import 'window_layout.dart';

/// The menu of the column of buttons (task 663), by a right press anywhere on
/// it: which panels are seen in the project of the centre, and in every one, and
/// a new one of the owner's. Over the button of one of his, the menu changes and
/// deletes it too.
///
/// It opens leftward from the column, which it must not cover: a press on a
/// panel leaves the menu open and changes the buttons beside it. It goes with a
/// press outside it, Esc, or another project in the centre.
class RailMenu extends StatefulWidget {
  const RailMenu({super.key, required this.window, required this.builder});

  final WindowController window;

  /// The column, which tells the right press on a button: whose it was and
  /// where.
  final Widget Function(void Function(SidePanel panel, Offset global) onMenu)
  builder;

  @override
  State<RailMenu> createState() => _RailMenuState();
}

class _RailMenuState extends State<RailMenu> {
  final _menu = MenuController();

  /// Where the menu is opened, from the top of the column, over whose button,
  /// and at which place of the centre.
  double _at = 0;
  SidePanel? _over;
  late String _place = widget.window.layout.blocksPlace;

  WindowLayout get _layout => widget.window.layout;

  void _open(SidePanel? over, Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    setState(() {
      _over = over;
      _at = box.globalToLocal(global).dy;
      _place = _layout.blocksPlace;
    });
    // The anchor stands there from the next frame.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menu.open();
    });
  }

  @override
  void didUpdateWidget(RailMenu old) {
    super.didUpdateWidget(old);
    if (_layout.blocksPlace == _place) return;
    // Not while the window is built, which a close would build again.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isOpen) _menu.close();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: (details) => _open(null, details.globalPosition),
          child: widget.builder(_open),
        ),
        // The anchor is a point of the column's left edge, and the menu goes
        // from it to the left, as in a right-to-left language: `MenuAnchor`
        // keeps its menus within the window alone, and would lay one opened at
        // the pointer over the column. The items read as the window does.
        Positioned(
          left: 0,
          top: _at,
          width: 0,
          height: 0,
          child: IgnorePointer(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: MenuAnchor(
                controller: _menu,
                style: panelMenuStyle(theme),
                menuChildren: _leftToRight(_items(context)),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static List<Widget> _leftToRight(List<Widget> items) => [
    for (final item in WindowSized.all(items))
      Directionality(textDirection: TextDirection.ltr, child: item),
  ];

  List<Widget> _items(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final layout = _layout;
    final style = panelMenuItemStyle(theme);
    final place = layout.blocksPlace;
    final others = [
      for (final panel in layout.tabs.keys)
        if (layout.scopeOf(panel) case final scope
            when !layout.panelsHere.contains(panel) &&
                !scope.everywhere &&
                scope.except.isNotEmpty)
          panel,
    ];
    final over = switch (_over) {
      final OwnPanel panel when layout.own.containsKey(panel) => panel,
      _ => null,
    };
    return [
      if (over != null) ...[
        MenuItemButton(
          key: const Key('rail-menu-change'),
          style: style,
          onPressed: () => changePanel(this.context, widget.window, over),
          child: Text(words.panelChangeNamed(layout.own[over]!.name)),
        ),
        MenuItemButton(
          key: const Key('rail-menu-delete'),
          style: style,
          onPressed: () => deletePanel(this.context, widget.window, over),
          child: Text(words.panelDeleteNamed(layout.own[over]!.name)),
        ),
        panelMenuDivider(theme),
      ],
      _says(
        theme,
        place == noProjectPlace
            ? words.railWithNoProject
            : words.railInProject(folderName(place)),
      ),
      for (final panel in layout.tabs.keys)
        if (!others.contains(panel)) _here(context, panel),
      if (others.isNotEmpty) ...[
        panelMenuDivider(theme),
        _says(theme, words.railOfOthers),
        for (final panel in others) _here(context, panel, of: true),
      ],
      panelMenuDivider(theme),
      SubmenuButton(
        key: const Key('rail-menu-everywhere'),
        style: style,
        menuStyle: panelMenuStyle(theme),
        submenuIcon: WidgetStatePropertyAll(
          Icon(Icons.chevron_right, size: 14, color: _quiet(theme)),
        ),
        menuChildren: WindowSized.all([
          for (final panel in layout.tabs.keys) _everywhere(context, panel),
        ]),
        child: Text(words.railEverywhere),
      ),
      MenuItemButton(
        key: const Key('rail-menu-new'),
        style: style,
        onPressed: () => makePanel(this.context, widget.window),
        child: Text(words.panelNew),
      ),
    ];
  }

  /// [panel] with a tick when it is seen here; [of], with the projects it is
  /// seen in at the end.
  Widget _here(BuildContext context, SidePanel panel, {bool of = false}) {
    final layout = _layout;
    final on = layout.panelsHere.contains(panel);
    return _panel(
      context,
      panel,
      key: Key('rail-menu-here-${panel.id}'),
      on: on,
      dead: layout.isLastHere(panel),
      aside: of ? _projects(context, layout.scopeOf(panel)) : null,
      act: Act(
        OwnerAction.panelShow,
        what: panelAct(panel),
        place: ActOf.project,
        on: !on,
      ),
      onPressed: () => widget.window.setPanelShown(panel, shown: !on),
    );
  }

  /// [panel] with a tick when it is seen in every project, a dash when only in
  /// some.
  Widget _everywhere(BuildContext context, SidePanel panel) {
    final layout = _layout;
    final scope = layout.scopeOf(panel);
    final all = scope == PanelScope.all;
    return _panel(
      context,
      panel,
      key: Key('rail-menu-everywhere-${panel.id}'),
      on: all
          ? true
          : scope.isNowhere
          ? false
          : null,
      dead: all && layout.isLastHere(panel),
      act: Act(
        OwnerAction.panelShow,
        what: panelAct(panel),
        place: ActOf.allProjects,
        on: !all,
      ),
      onPressed: () => widget.window.setPanelEverywhere(panel, shown: !all),
    );
  }

  Widget _panel(
    BuildContext context,
    SidePanel panel, {
    required Key key,
    required bool? on,
    required bool dead,
    required Act act,
    required VoidCallback onPressed,
    String? aside,
  }) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final ink = theme.colorScheme.primary;
    final size = WindowMeasure.of(context)(12);
    return Semantics(
      checked: on ?? false,
      mixed: on == null,
      child: MenuItemButton(
        key: key,
        style: panelMenuItemStyle(theme),
        // Several panels in one go, and the column changes beside the menu.
        closeOnActivate: false,
        leadingIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size,
              child: switch (on) {
                true => AgentMark(AgentSign.tick, size: 12, color: ink),
                null => Center(
                  child: SizedBox(
                    width: 8,
                    height: 1.5,
                    child: ColoredBox(color: ink),
                  ),
                ),
                false => null,
              },
            ),
            const SizedBox(width: 8),
            Icon(panelIcon(panel, _layout.own), size: 14),
          ],
        ),
        trailingIcon: aside == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Text(
                  aside,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _quiet(theme),
                  ),
                ),
              ),
        onPressed: dead ? null : acted(act, onPressed),
        child: Text(panelName(words, panel, _layout.own)),
      ),
    );
  }

  String _projects(BuildContext context, PanelScope scope) {
    final words = AppLocalizations.of(context)!;
    final names = [
      for (final place in scope.except)
        place == noProjectPlace ? words.railWithNoProject : folderName(place),
    ]..sort();
    return names.length == 1
        ? names.single
        : words.railMoreProjects(names.first, names.length - 1);
  }

  /// Over the items at their left: the menu lays what is narrower than itself
  /// at its right, being one of a right-to-left anchor.
  static Widget _says(ThemeData theme, String text) => Align(
    alignment: Alignment.centerLeft,
    heightFactor: 1,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(color: _quiet(theme)),
      ),
    ),
  );

  static Color _quiet(ThemeData theme) =>
      theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);
}
