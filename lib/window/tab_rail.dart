import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/model/shortcut.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_carry.dart';
import '../panel/compact_block.dart' show carriedFade;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/window_measure.dart';
import 'own_panel.dart';
import 'panel_act.dart';
import 'panel_tab.dart';

/// The column of buttons at the window's right edge, one per panel of the right
/// side, the app's tabs and the owner's own, top to bottom: the owner's word of 2026-11-06, «сделать как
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
/// there for [WindowNumber.tabWait] it opens the tab ([onSpring]), so that it can be
/// put down where it goes among the tab's blocks. The design of 2026-11-06,
/// «Перенос блоков», and the owner's word of 23:48, «открывает, если
/// подождать». The changes' button takes none, their tab holding no blocks,
/// nor does that of a tab that is [shut] to them: it neither lights nor
/// opens.
class TabRail extends StatefulWidget {
  const TabRail({
    super.key,
    required this.tabs,
    this.own = const {},
    required this.open,
    required this.onPress,
    this.counts = const {},
    required this.panelColour,
    this.shut = const {},
    this.onDropBlock,
    this.takesBlock,
    this.onSpring,
    this.onMove,
    this.onMenu,
  });

  /// How wide the column stands, at every width of the window: the
  /// layout's [tabRailWidth].
  static const width = tabRailWidth;

  /// The buttons, top to bottom: the changes' only while the centre shows
  /// them, and last.
  final List<SidePanel> tabs;

  /// The looks of the owner's panels among [tabs].
  final Map<OwnPanel, PanelLook> own;

  /// The tab the panel shows; null while the panel is folded away.
  final SidePanel? open;

  final ValueChanged<SidePanel> onPress;

  /// What each button counts: the changes of the console's checkout on
  /// Source Control, the open tasks on Tracker.
  final Map<PanelTab, int> counts;

  /// The right panel's ground, which the open tab is filled with.
  final Color panelColour;

  /// The tabs that take no blocks now, though they hold them otherwise: the
  /// Tracker, for a project with no tracker (task 588).
  final Set<SidePanel> shut;

  /// A [carried] block let go over [tab]'s button, which [takesBlock].
  final void Function(CarriedBlock carried, SidePanel tab)? onDropBlock;

  /// Whether [carried] let go over [tab]'s button would stand anywhere else
  /// than it stands: where it would not, the button neither lights nor takes
  /// it. With none, every tab that holds blocks takes every block.
  final bool Function(CarriedBlock carried, SidePanel tab)? takesBlock;

  /// A carried block was held over [tab]'s button for
  /// [WindowNumber.tabWait].
  final ValueChanged<SidePanel>? onSpring;

  /// The button of a panel was put over or under that of [beside] by the mouse
  /// (task 663). The changes' stays last and is never one of the two. With none
  /// the buttons stand where they are.
  final void Function(
    SidePanel panel, {
    required SidePanel beside,
    required bool before,
  })?
  onMove;

  /// The right press on the button of a panel, and where it was.
  final void Function(SidePanel panel, Offset global)? onMenu;

  static const _top = 6.0;
  static const _height = 32.0;
  static const _gap = 4.0;

  @override
  State<TabRail> createState() => _TabRailState();
}

class _TabRailState extends State<TabRail> {
  /// The buttons in their scroll, which the pointer is measured against.
  final _column = GlobalKey();

  /// The button held by the mouse, where the pointer took it, and the gap it
  /// would go to, by the number of buttons over it: null while the pointer went
  /// no further than a press may.
  SidePanel? _held;
  Offset _from = Offset.zero;
  int? _gap;

  /// How far a press may slide and still be one: the button opens its panel
  /// then, though the gesture was a drag to Flutter, which starts one at a
  /// point.
  static const _slide = 4.0;

  /// How far from the column the pointer still says a place in it: farther off
  /// the button goes back where it was.
  static const _reach = 80.0;

  List<SidePanel> get _movable => [
    for (final tab in widget.tabs)
      if (tab.holdsBlocks) tab,
  ];

  double get _step => WindowMeasure.of(context)(TabRail._height) + TabRail._gap;

  void _moved(Offset global) {
    final box = _column.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    if (_gap == null && (global - _from).distance < _slide) return;
    final at = box.globalToLocal(global);
    final own = _movable.indexOf(_held!);
    final inReach = at.dx > -_reach && at.dx < TabRail.width + _reach;
    // The gap whose middle the pointer is nearest to.
    final gap = inReach
        ? ((at.dy - TabRail._top + TabRail._gap / 2) / _step).round().clamp(
            0,
            _movable.length,
          )
        : own;
    if (gap != _gap) setState(() => _gap = gap);
  }

  /// Whether the held button put down at [gap] would stand elsewhere.
  bool _moves(int gap) {
    final own = _movable.indexOf(_held!);
    return own >= 0 && gap != own && gap != own + 1;
  }

  void _letGo({required bool put}) {
    final held = _held, gap = _gap;
    if (held == null) return;
    if (put && gap == null) {
      widget.onPress(held);
    } else if (put && gap != null && _moves(gap)) {
      // Next to the button it went past last: one hidden here keeps to its
      // neighbour.
      final up = gap < _movable.indexOf(held);
      final beside = _movable[up ? gap : gap - 1];
      act(
        Act(
          OwnerAction.panelMove,
          by: ActBy.drag,
          what: panelAct(held),
          to: panelAct(beside),
        ),
      );
      widget.onMove?.call(held, beside: beside, before: up);
    }
    setState(() {
      _held = null;
      _gap = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final words = AppLocalizations.of(context)!;
    final line = BorderSide(color: scheme.outlineVariant);
    final held = _held;
    final mark = switch (_gap) {
      final gap? when held != null && _moves(gap) => gap,
      _ => null,
    };
    // The line is the ground's, so the open tab, drawn over it, breaks it.
    return SizedBox(
      width: TabRail.width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceDim,
          border: Border(left: line),
        ),
        // More buttons than a low window holds: the column scrolls, with no
        // bar, which would lie over the signs.
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            child: Stack(
              key: _column,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: TabRail._top),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (at, tab) in widget.tabs.indexed) ...[
                        if (at > 0) const SizedBox(height: TabRail._gap),
                        _ShownWhenOpen(
                          key: ValueKey(('tab-shown', tab)),
                          open: tab == widget.open,
                          child: _movedBy(
                            tab,
                            Opacity(
                              opacity: tab == held && _gap != null
                                  ? carriedFade
                                  : 1,
                              child: _button(tab, words, line),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (mark != null)
                  Positioned(
                    key: const Key('tab-move-mark'),
                    top:
                        TabRail._top +
                        mark * _step -
                        (mark == 0 ? 2 : TabRail._gap / 2 + 1),
                    left: 2,
                    right: 2,
                    height: 2,
                    child: ColoredBox(color: scheme.primary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// [button] of [tab], which the mouse takes to another place. Not the
  /// trackpad's two fingers: they scroll the column.
  Widget _movedBy(SidePanel tab, Widget child) {
    final button = switch (widget.onMenu) {
      null => child,
      final onMenu => GestureDetector(
        onSecondaryTapUp: (details) => onMenu(tab, details.globalPosition),
        child: child,
      ),
    };
    return widget.onMove == null || !tab.holdsBlocks
        ? button
        : GestureDetector(
            supportedDevices: const {
              PointerDeviceKind.mouse,
              PointerDeviceKind.stylus,
              PointerDeviceKind.touch,
            },
            onVerticalDragStart: (details) {
              _held = tab;
              _from = details.globalPosition;
            },
            onVerticalDragUpdate: (details) => _moved(details.globalPosition),
            onVerticalDragEnd: (_) => _letGo(put: true),
            onVerticalDragCancel: () => _letGo(put: false),
            child: button,
          );
  }

  Widget _button(SidePanel tab, AppLocalizations words, BorderSide line) {
    final button = _TabButton(
      key: Key('tab-${tab.id}'),
      tab: tab,
      name: panelName(words, tab, widget.own),
      sign: panelIcon(tab, widget.own),
      open: tab == widget.open,
      line: line,
      fill: widget.panelColour,
      count: widget.counts[tab] ?? 0,
      onPress: () => widget.onPress(tab),
    );
    final onDropBlock = widget.onDropBlock, onSpring = widget.onSpring;
    if (!tab.holdsBlocks ||
        widget.shut.contains(tab) ||
        (onDropBlock == null && onSpring == null)) {
      return button;
    }
    return _TabDrop(
      // Keyed by its tab, so that a button come or gone beside it leaves it
      // the carry it is under and the time it counts.
      key: ValueKey(('tab-drop', tab)),
      tab: tab,
      takes: (carried) =>
          onDropBlock != null &&
          (widget.takesBlock?.call(carried, tab) ?? true),
      onDrop: (carried) {
        act(
          Act(
            OwnerAction.blockMove,
            by: ActBy.drag,
            what: carried.kind,
            to: panelAct(tab),
          ),
        );
        onDropBlock?.call(carried, tab);
      },
      onSpring: onSpring == null ? null : () => onSpring(tab),
      child: button,
    );
  }
}

/// A button brought into sight as its panel opens: by a key or a menu, the
/// column may be scrolled away from it.
class _ShownWhenOpen extends StatefulWidget {
  const _ShownWhenOpen({super.key, required this.open, required this.child});

  final bool open;
  final Widget child;

  @override
  State<_ShownWhenOpen> createState() => _ShownWhenOpenState();
}

class _ShownWhenOpenState extends State<_ShownWhenOpen> {
  @override
  void initState() {
    super.initState();
    if (widget.open) _bring();
  }

  @override
  void didUpdateWidget(_ShownWhenOpen old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) _bring();
  }

  void _bring() => SchedulerBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    for (final policy in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(Scrollable.ensureVisible(context, alignmentPolicy: policy));
    }
  });

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A button that takes a block carried onto it: lit while one it [takes] is
/// over it, and, held there for [WindowNumber.tabWait], it tells [onSpring].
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

  final SidePanel tab;
  final bool Function(CarriedBlock carried) takes;
  final ValueChanged<CarriedBlock> onDrop;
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
          // About the half second Finder's folders take to spring open, so
          // that a hand passing by does not turn the panel under itself.
          final wait = WindowValues.now(context).time(WindowNumber.tabWait);
          _spring = Timer(wait, () {
            _spring = null;
            if (mounted) spring();
          });
        }
        return widget.takes(details.data);
      },
      onLeave: (_) => _stop(),
      onAcceptWithDetails: (details) {
        _stop();
        widget.onDrop(details.data);
      },
      builder: (context, carried, _) => Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (carried.isNotEmpty)
            Positioned.fill(
              key: Key('tab-${widget.tab.id}-aimed'),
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

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.tab,
    required this.name,
    required this.sign,
    required this.open,
    required this.line,
    required this.fill,
    required this.count,
    required this.onPress,
  });

  final SidePanel tab;
  final String name;
  final IconData sign;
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
    final icon = Icon(
      sign,
      size: 18,
      color: open ? scheme.onSurface : scheme.onSurfaceVariant,
    );
    return Semantics(
      button: true,
      selected: open,
      // The name and the key of the menu's item, the design of 2026-11-06,
      // «Колонка кнопок».
      child: Tooltip(
        // A panel of the owner's has no key.
        message: switch (tab) {
          final PanelTab tab => withKeys(
            name,
            WindowValues.of(context).keys(tab.action),
          ),
          OwnPanel() => name,
        },
        child: PlainPress(
          act: Act(OwnerAction.panelTabPress, what: panelAct(tab), on: !open),
          onPressed: onPress,
          child: SizedBox(
            height: WindowMeasure.of(context)(TabRail._height),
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
                          child: Center(child: icon),
                        )
                      : Center(child: icon),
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
                      key: Key('tab-${tab.id}-count'),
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
