import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../shared/window_measure.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';
import 'window_controller.dart';
import 'window_layout.dart' show WindowSide;

/// What the menus of a panel call [kind]: as its block does, but for the queues
/// of the project, whose heading names the project and which stand here among
/// the devices' and the other programs'.
String panelBlockName(AppLocalizations words, CompactBlockKind kind) =>
    kind == CompactBlockKind.queues
    ? words.panelQueuesOfProject
    : kind.label(words);

/// The menu of a panel's blocks over the whole of it, its title too: the right
/// press on it and its ⋯ ([PanelMenuButton]) open the six sections of
/// blocks, and a section its blocks, each put on this panel or taken off it by
/// a press. The owner on 2026-12-28: «при нажатии правой кнопкой на любом месте
/// панели меню, в котором все возможные блоки по разделам, и можно их
/// включать/отключать»; the sections in menus of their own by his word of
/// 2027-01-02, «можем сделать через вложенные меню?»: the six lines hide little
/// of the panel he arranges, and twenty-four hid nearly all of it.
///
/// A row that answers a right press itself, and a field, keep theirs: they lie
/// deeper and win it. The heading of a block takes it and does nothing: the
/// owner on 2027-01-02, «правая кнопка на заголовке блоков не должна открывать
/// меню»; but for the agents', which is the title of its panel. The menu stays open from block to block, and goes with a press
/// outside it, on the panel too, Esc, the ⋯ again or another tab.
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
  final PanelTab? panel;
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
              ]),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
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
            place: widget.panel ?? WindowSide.left,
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

/// The name of the tab over its panel, as the agents' heading stands over
/// theirs, with the ⋯ of the blocks at its end but where the tab takes none:
/// the owner on 2026-12-28, «предлагаю у панелей сделать заголовок».
class PanelTitle extends StatelessWidget {
  const PanelTitle({super.key, required this.tab, required this.menu});

  final PanelTab tab;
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
            child: Text(
              tabName(AppLocalizations.of(context)!, tab),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: quieted(theme, theme.textTheme.labelSmall),
            ),
          ),
          if (menu) const PanelMenuButton(),
        ],
      ),
    );
  }
}
