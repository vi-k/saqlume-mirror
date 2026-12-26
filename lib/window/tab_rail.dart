import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_carry.dart';
import '../panel/compact_block.dart' show panelSidePadding, quieted;
import '../shared/app_buttons.dart' show PlainPress;
import 'panel_tab.dart';

/// The column of buttons at the window's right edge, one per tab of the
/// right panel, top to bottom: the owner's word of 2026-11-06, «сделать как
/// в vscode: панель справа одна, есть колонка кнопок, включающих вкладки».
///
/// The open tab is drawn as a tab rather than as a button pressed, his word
/// of 22:39, «пусть активная будет похожа на вкладку»: filled with the
/// panel's colour as far as the column's left line, which stops against it,
/// its outer corners round, so that it grows out of the panel. The others
/// are their sign on the column's darker ground. See the mockup `layout-v2`
/// in `docs/records/2026-11-06-right-panel-tabs-design.md`.
///
/// A press on a tab says which; what it opens or folds is the window's.
///
/// A block carried by the mouse onto the button of a tab that holds blocks
/// lights it, and let go there goes last in that tab ([onDropBlock]); held
/// there for [springDelay] it opens the tab ([onSpring]), so that it can be
/// put down where it goes among the tab's blocks. The design of 2026-11-06,
/// «Перенос блоков», and the owner's word of 23:48, «открывает, если
/// подождать». The World's button takes no block: the World holds none.
class TabRail extends StatelessWidget {
  const TabRail({
    super.key,
    required this.tabs,
    required this.open,
    required this.onPress,
    this.counts = const {},
    required this.panelColour,
    this.onDropBlock,
    this.takesBlock,
    this.onSpring,
  });

  /// How wide the column stands, at every width of the window: the
  /// layout's [tabRailWidth].
  static const width = tabRailWidth;

  /// How long a carried block is held over a button before its tab opens:
  /// about the half second Finder's folders take to spring open, so that a
  /// hand passing by does not turn the panel under itself.
  static const springDelay = Duration(milliseconds: 600);

  /// The buttons, top to bottom: the World's only while a world exists.
  final List<PanelTab> tabs;

  /// The tab the panel shows; null while the panel is folded away.
  final PanelTab? open;

  final ValueChanged<PanelTab> onPress;

  /// What each button counts: the changes of the console's checkout on
  /// Source Control, the open tasks on To Do.
  final Map<PanelTab, int> counts;

  /// The right panel's ground, which the open tab is filled with.
  final Color panelColour;

  /// A carried block of [kind] let go over [tab]'s button, which [takesBlock].
  final void Function(CompactBlockKind kind, PanelTab tab)? onDropBlock;

  /// Whether [kind] let go over [tab]'s button would stand anywhere else
  /// than it stands: where it would not, the button neither lights nor takes
  /// it. With none, every tab that holds blocks takes every block.
  final bool Function(CompactBlockKind kind, PanelTab tab)? takesBlock;

  /// A carried block was held over [tab]'s button for [springDelay].
  final ValueChanged<PanelTab>? onSpring;

  static const _top = 6.0;
  static const _height = 32.0;
  static const _gap = 4.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final words = AppLocalizations.of(context)!;
    final line = BorderSide(color: scheme.outlineVariant);
    // The line is the ground's, so the open tab, drawn over it, breaks it.
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceDim,
          border: Border(left: line),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: _top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (at, tab) in tabs.indexed) ...[
                if (at > 0) const SizedBox(height: _gap),
                _button(tab, words, line),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(PanelTab tab, AppLocalizations words, BorderSide line) {
    final button = _TabButton(
      key: Key('tab-${tab.name}'),
      tab: tab,
      name: tabName(words, tab),
      open: tab == open,
      line: line,
      fill: panelColour,
      count: counts[tab] ?? 0,
      onPress: () => onPress(tab),
    );
    if (!tab.holdsBlocks || (onDropBlock == null && onSpring == null)) {
      return button;
    }
    return _TabDrop(
      // Keyed by its tab, so that a button come or gone above it — the
      // World's — leaves it the carry it is under and the time it counts.
      key: ValueKey(('tab-drop', tab)),
      tab: tab,
      takes: (kind) =>
          onDropBlock != null && (takesBlock?.call(kind, tab) ?? true),
      onDrop: (kind) {
        act(Act(OwnerAction.blockMove, by: ActBy.drag, what: kind, to: tab));
        onDropBlock?.call(kind, tab);
      },
      onSpring: onSpring == null ? null : () => onSpring!(tab),
      child: button,
    );
  }
}

/// A button that takes a block carried onto it: lit while one it [takes] is
/// over it, and, held there for [TabRail.springDelay], it tells [onSpring].
/// The time is counted from the carry coming over the button, and dropped
/// when it leaves or is let go.
class _TabDrop extends StatefulWidget {
  const _TabDrop({
    super.key,
    required this.tab,
    required this.takes,
    required this.onDrop,
    required this.onSpring,
    required this.child,
  });

  final PanelTab tab;
  final bool Function(CompactBlockKind kind) takes;
  final ValueChanged<CompactBlockKind> onDrop;
  final VoidCallback? onSpring;
  final Widget child;

  @override
  State<_TabDrop> createState() => _TabDropState();
}

class _TabDropState extends State<_TabDrop> {
  Timer? _spring;

  void _stop() {
    _spring?.cancel();
    _spring = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<CarriedBlock>(
      onWillAcceptWithDetails: (details) {
        // Every block springs the tab open, the one it stands in too: what
        // the hand is after is a place among the tab's blocks.
        _stop();
        if (widget.onSpring case final spring?) {
          _spring = Timer(TabRail.springDelay, () {
            _spring = null;
            if (mounted) spring();
          });
        }
        return widget.takes(details.data.kind);
      },
      onLeave: (_) => _stop(),
      onAcceptWithDetails: (details) {
        _stop();
        widget.onDrop(details.data.kind);
      },
      builder: (context, carried, _) => Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (carried.isNotEmpty)
            Positioned.fill(
              key: Key('tab-${widget.tab.name}-aimed'),
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.22),
                    border: Border.all(color: scheme.primary),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The right panel's title over the World's chronicle: the name of the [tab]
/// it shows. The design of 2026-11-06 put it over every tab; the owner's word
/// of 2026-11-09 left it to the chronicle alone, «достаточно названия
/// блоков». In the quiet small type a block names itself in and the
/// chronicle heads its lines with, at the panel's side padding, on the
/// panel's ground.
class TabHeading extends StatelessWidget {
  const TabHeading({super.key, required this.tab});

  final PanelTab tab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          panelSidePadding,
          8,
          panelSidePadding,
          0,
        ),
        child: Text(
          tabName(AppLocalizations.of(context)!, tab),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: quieted(theme, theme.textTheme.labelSmall),
        ),
      ),
    );
  }
}

/// The sign of [tab]'s button. VS Code's own column was the model: a heart
/// for the machine's health, a fork for the checkouts and their history, a
/// list of ticks for the tasks, the globe the World's panel wore.
IconData tabSign(PanelTab tab) => switch (tab) {
  PanelTab.explorer => Icons.folder_copy_outlined,
  PanelTab.health => Icons.monitor_heart_outlined,
  PanelTab.source => Icons.call_split,
  PanelTab.todo => Icons.checklist,
  PanelTab.routines => Icons.play_circle_outline,
  PanelTab.world => Icons.public,
  PanelTab.changes => Icons.difference_outlined,
};

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.tab,
    required this.name,
    required this.open,
    required this.line,
    required this.fill,
    required this.count,
    required this.onPress,
  });

  final PanelTab tab;
  final String name;
  final bool open;
  final BorderSide line;
  final Color fill;

  /// The number drawn in the button's corner; zero draws nothing.
  final int count;
  final VoidCallback onPress;

  static const _corner = Radius.circular(6);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sign = Icon(
      tabSign(tab),
      size: 18,
      color: open ? scheme.onSurface : scheme.onSurfaceVariant,
    );
    return Semantics(
      button: true,
      selected: open,
      // The name and the key of the menu's item, the design of 2026-11-06,
      // «Колонка кнопок».
      child: Tooltip(
        message: '$name ${tab.menuKey}',
        child: PlainPress(
          act: Act(OwnerAction.panelTabPress, what: tab, on: !open),
          onPressed: onPress,
          child: SizedBox(
            height: TabRail._height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: open
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: fill,
                            border: Border(
                              top: line,
                              right: line,
                              bottom: line,
                            ),
                            borderRadius: const BorderRadius.horizontal(
                              right: _corner,
                            ),
                          ),
                          child: Center(child: sign),
                        )
                      : Center(child: sign),
                ),
                // Under the sign's lower right corner, inside the line
                // the open tab draws at the column's edge: the owner's
                // word of 2026-11-07 «плашку с кол-вом на вкладке меньше
                // размером. и перемести сверху вниз».
                if (count > 0)
                  Positioned(
                    bottom: 2,
                    right: 3,
                    child: _CountBadge(
                      key: Key('tab-${tab.name}-count'),
                      count: count,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small number in a rounded plate in the accent colour, in a button's
/// lower corner. Past 99 it says `99+`, to stay within the column.
class _CountBadge extends StatelessWidget {
  const _CountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.primary,
          borderRadius: BorderRadius.circular(5.5),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 11, minHeight: 11),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Center(
              widthFactor: 1,
              child: Text(
                count > 99 ? '99+' : '$count',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 7.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
