import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../shared/cut_line.dart';
import '../shared/window_measure.dart';
import 'panel_act.dart';
import 'panel_dialog.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';
import 'window_controller.dart';

/// What the menus of a panel call [kind]: as its block does, but for the queues
/// of the project, whose heading names the project and which stand here among
/// the devices' and the other programs'.
String panelBlockName(AppLocalizations words, CompactBlockKind kind) =>
    kind == CompactBlockKind.queues
    ? words.panelQueuesOfProject
    : kind.label(words);

/// The menu of a panel's blocks: a right press on the panel's title or on its
/// empty room and its ⋯ ([PanelMenuButton]) open the six sections of blocks, and
/// a section its blocks, each put on this panel or taken off it by a press; the
/// sections in menus of their own by the owner's word of 2027-01-02, «можем
/// сделать через вложенные меню?»: the six lines hide little of the panel he
/// arranges, and twenty-four hid nearly all of it.
///
/// A right press on a block opens nothing ([NoPanelMenu]), but for the heading
/// of the agents, which is the title of its panel ([PanelMenuPress]): the owner
/// on 2027-01-02, «нажатие на блок не должно вызывать меню панели. меню панели
/// может вызываться только по нажатию на кнопку панели, на её заголовок и
/// на пустое место на панели». The menu stays open from block to block, and goes
/// with a press outside it, on the panel too, Esc, the ⋯ again or another tab.
class PanelBlocksMenu extends StatefulWidget {
  const PanelBlocksMenu({
    super.key,
    required this.panel,
    required this.window,
    required this.idle,
    required this.idleTold,
    this.enabled = true,
    required this.child,
  });

  /// The panel, the left side for null.
  final SidePanel? panel;
  final WindowController window;

  /// Whether a block on the panel has nothing to show now, and what tells that
  /// it may have changed; asked only while the menu is open.
  final bool Function(CompactBlockKind kind) idle;
  final Listenable idleTold;

  /// None over a tab that takes no blocks.
  final bool enabled;
  final Widget child;

  /// The menu of the panel [context] is in; none outside one.
  static PanelBlocksMenuState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PanelMenuScope>()?.menu;

  @override
  State<PanelBlocksMenu> createState() => PanelBlocksMenuState();
}

class PanelBlocksMenuState extends State<PanelBlocksMenu> {
  final _menu = MenuController();
  final _open = ValueNotifier(false);

  /// Whether the menu is open: the cards of the panel stay closed then, for they
  /// stand where its sections open.
  ValueListenable<bool> get open => _open;

  /// Opens the menu at [global]; open already, moves it there.
  void openAt(Offset global) {
    if (!widget.enabled) return;
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    _menu.open(position: box.globalToLocal(global));
  }

  void close() => _menu.close();

  @override
  void didUpdateWidget(PanelBlocksMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.panel == widget.panel && widget.enabled) return;
    // Another tab by its key: the menu is of the one before. Not while the
    // window is built, which a close would build again.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isOpen) _menu.close();
    });
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: widget.enabled
              ? (details) => openAt(details.globalPosition)
              : null,
          child: _PanelMenuScope(menu: this, child: widget.child),
        ),
        // Over the panel and never pressed, not round it: what an anchor holds
        // is inside its menu (`TapRegion`), and a press there leaves the menu
        // open. The owner on 2027-01-02: «меню должно закрываться при нажатии
        // на панели, на блоках и т.д.»
        Positioned.fill(
          child: IgnorePointer(
            child: MenuAnchor(
              controller: _menu,
              style: panelMenuStyle(theme),
              onOpen: () => _open.value = true,
              onClose: () {
                if (mounted) _open.value = false;
              },
              menuChildren: WindowSized.all([
                for (final MapEntry(key: tab, value: blocks)
                    in initialTabBlocks.entries)
                  _section(context, tab, blocks),
                panelMenuDivider(theme),
                ..._ofPanels(context),
              ]),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }

  /// What the owner does to the panels themselves (task 663): to this one, when
  /// it is his own, and a new one.
  List<Widget> _ofPanels(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final style = panelMenuItemStyle(Theme.of(context));
    final window = widget.window;
    return [
      if (widget.panel case final OwnPanel panel) ...[
        MenuItemButton(
          key: const Key('panel-menu-change'),
          style: style,
          onPressed: () => changePanel(this.context, window, panel),
          child: Text(words.panelChange),
        ),
        MenuItemButton(
          key: const Key('panel-menu-delete'),
          style: style,
          onPressed: () => deletePanel(this.context, window, panel),
          child: Text(words.panelDelete),
        ),
      ],
      MenuItemButton(
        key: const Key('panel-menu-new'),
        style: style,
        onPressed: () => makePanel(this.context, window),
        child: Text(words.panelNew),
      ),
    ];
  }

  bool _on(CompactBlockKind kind) =>
      widget.window.layout.standsOn(kind, widget.panel);

  Widget _section(
    BuildContext context,
    PanelTab tab,
    List<CompactBlockKind> blocks,
  ) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final on = blocks.where(_on).length;
    return SubmenuButton(
      key: Key('panel-menu-${tab.name}'),
      style: panelMenuItemStyle(theme),
      menuStyle: panelMenuStyle(theme),
      submenuIcon: WidgetStatePropertyAll(
        Icon(Icons.chevron_right, size: 14, color: _quiet(theme)),
      ),
      trailingIcon: _aside(
        theme,
        words.panelBlocksCount(on, blocks.length),
        shown: on > 0,
      ),
      menuChildren: WindowSized.all([
        for (final kind in blocks) _block(context, kind),
      ]),
      child: Text(tabName(words, tab)),
    );
  }

  Widget _block(BuildContext context, CompactBlockKind kind) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final on = _on(kind);
    return Semantics(
      checked: on,
      child: MenuItemButton(
        key: Key('panel-menu-block-${kind.name}'),
        style: panelMenuItemStyle(theme),
        // Several blocks in one go, and the panel changes beside the menu.
        closeOnActivate: false,
        leadingIcon: SizedBox(
          width: WindowMeasure.of(context)(12),
          child: on
              ? AgentMark(
                  AgentSign.tick,
                  size: 12,
                  color: theme.colorScheme.primary,
                )
              : null,
        ),
        trailingIcon: _mayBeIdle.contains(kind)
            ? ListenableBuilder(
                listenable: widget.idleTold,
                builder: (context, _) => _aside(
                  theme,
                  words.panelBlockIdle,
                  shown: on && widget.idle(kind),
                ),
              )
            : null,
        onPressed: acted(
          Act(
            OwnerAction.blockToggle,
            what: kind,
            place: panelAct(widget.panel),
            on: !on,
          ),
          () => widget.window.setBlockOn(widget.panel, kind, on: !on),
        ),
        child: Text(panelBlockName(words, kind)),
      ),
    );
  }

  /// The blocks that may have nothing to draw though they stand on the panel
  /// (`blockShows`).
  static const _mayBeIdle = {
    CompactBlockKind.mainFiles,
    CompactBlockKind.deviceQueues,
    CompactBlockKind.outsideQueues,
  };

  static Color _quiet(ThemeData theme) =>
      theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);

  /// The quiet words at the end of a line, whose room stands while they are not
  /// [shown]: a press must not change the width of the menu under the pointer.
  static Widget _aside(ThemeData theme, String says, {required bool shown}) =>
      Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Visibility.maintain(
          visible: shown,
          child: ExcludeSemantics(
            excluding: !shown,
            child: Text(
              says,
              style: theme.textTheme.bodySmall?.copyWith(color: _quiet(theme)),
            ),
          ),
        ),
      );
}

class _PanelMenuScope extends InheritedWidget {
  const _PanelMenuScope({required this.menu, required super.child});

  final PanelBlocksMenuState menu;

  @override
  bool updateShouldNotify(_PanelMenuScope oldWidget) => menu != oldWidget.menu;
}

/// The ⋯ of a panel, which opens its menu under itself and closes it when it is
/// open: at the end of a tab's title and of the agents' heading. Nothing
/// outside a [PanelBlocksMenu].
class PanelMenuButton extends StatefulWidget {
  const PanelMenuButton({super.key});

  @override
  State<PanelMenuButton> createState() => _PanelMenuButtonState();
}

class _PanelMenuButtonState extends State<PanelMenuButton> {
  /// Whether the menu was open as the button went down: the press is outside
  /// the menu and closes it before the button comes up.
  var _wasOpen = false;

  @override
  Widget build(BuildContext context) {
    final menu = PanelBlocksMenu.of(context);
    if (menu == null) return const SizedBox.shrink();
    return Listener(
      onPointerDown: (_) => _wasOpen = menu.open.value,
      child: BlockAction.sign(
        key: const Key('panel-menu'),
        sign: const AgentMark(AgentSign.more, size: 12),
        tooltip: AppLocalizations.of(context)!.panelMenuTooltip,
        act: null,
        onPressed: () {
          final close = _wasOpen || menu.open.value;
          _wasOpen = false;
          if (close) return menu.close();
          final box = context.findRenderObject();
          if (box is! RenderBox) return;
          menu.openAt(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
        },
      ),
    );
  }
}

/// What stands on a panel and is no room of its own, a block or a strip over
/// the blocks: a right press on it opens nothing, unless something in it
/// answers one.
class NoPanelMenu extends StatelessWidget {
  const NoPanelMenu({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onSecondaryTap: () {},
    child: child,
  );
}

/// The title of a panel that stands in a block: a right press on it opens the
/// panel's menu, which the rest of the block does not.
class PanelMenuPress extends StatelessWidget {
  const PanelMenuPress({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final menu = PanelBlocksMenu.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onSecondaryTapUp: menu == null
          ? null
          : (details) => menu.openAt(details.globalPosition),
      child: child,
    );
  }
}

/// The name of a panel over it, as the agents' heading stands over
/// theirs, with the ⋯ of the blocks at its end but where the tab takes none:
/// the owner on 2026-12-28, «предлагаю у панелей сделать заголовок».
class PanelTitle extends StatelessWidget {
  const PanelTitle({super.key, required this.name, required this.menu});

  /// The owner's own may be longer than the panel is wide.
  final String name;
  final bool menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const Key('panel-title'),
      padding: const EdgeInsets.fromLTRB(
        panelSidePadding,
        7,
        panelSidePadding,
        1,
      ),
      child: Row(
        children: [
          Expanded(
            child: CutLine(
              TextSpan(text: name),
              style: quieted(theme, theme.textTheme.labelSmall),
            ),
          ),
          if (menu) const PanelMenuButton(),
        ],
      ),
    );
  }
}
